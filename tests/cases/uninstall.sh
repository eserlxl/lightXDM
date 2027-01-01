#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# TTY1 handover and uninstall rollback of services and home files.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Check the unit-file state and the query status independently on each handover path.
tty1_home="$TMP_DIR/tty1_home"
mkdir -p "$tty1_home"
while IFS='|' read -r tty1_state tty1_rc tty1_problem tty1_advice; do
  tty1_case="${tty1_state:-empty}, exit $tty1_rc"
  tty1_env=(STUB_TTY1_STATE="$tty1_state" STUB_TTY1_RC="$tty1_rc" TTY1_CHECK_LOG="$TMP_DIR/tty1-check.log"
    HOME="$tty1_home" PATH="$tty1_bin:$PATH")
  : >"$STUB_LOG"
  : >"$TMP_DIR/tty1-check.log"
  status=0
  output="$(HOME="$tty1_home" STUB_REAL_TTY1_CHECK=1 STUB_RECORD_GNOME_STEP=1 \
    STUB_TTY1_STATE="$tty1_state" STUB_TTY1_RC="$tty1_rc" TTY1_CHECK_LOG="$TMP_DIR/tty1-check.log" \
    run_main_with_stubs "$tty1_bin:$sudo_pw_dir" --de i3 2>&1)" || status=$?
  log_content="$(cat "$STUB_LOG")"
  tty1_expected_log="sudo -v"
  if [[ -z "$tty1_problem" ]]; then
    tty1_expected_log+=$'\ninstall_packages i3\ncopy_dotfiles i3\nconfigure_pam i3\nconfigure_gnome_session_type i3 '"${USER:-testuser}"$'\ndisable_display_managers'
  fi
  if [[ "$(cat "$TMP_DIR/tty1-check.log")" == 'is-enabled getty@tty1.service' &&
    "$log_content" == "$tty1_expected_log" ]] &&
    { [[ -n "$tty1_problem" && $status -eq 1 && "$output" == *"$tty1_problem"* && "$output" == *"$tty1_advice"* &&
         "$output" != *'lightXDM install complete!'* ]] ||
      [[ -z "$tty1_problem" && $status -eq 0 && "$output" == *'lightXDM install complete!'* ]]; }; then
    pass "install checks TTY1 before disabling display managers ($tty1_case)"
  else
    fail "main TTY1 getty check ($tty1_case, status=$status, log=$log_content, output=$output)"
  fi

  : >"$STUB_LOG"
  : >"$TMP_DIR/tty1-check.log"
  status=0
  output="$(env -u SHELLOPTS -u SUDO_USER "${tty1_env[@]}" bash "$REPO_ROOT/install.sh" --dry-run --de i3 2>&1)" || status=$?
  if [[ "$(cat "$TMP_DIR/tty1-check.log")" == 'is-enabled getty@tty1.service' ]] &&
    ! grep -Eq '^(sudo |pacman -[^QT]|systemctl (disable|enable|daemon-reload))' "$STUB_LOG" &&
    { [[ -n "$tty1_problem" && $status -eq 1 && ! -s "$STUB_LOG" && "$output" == *"$tty1_problem"* &&
         "$output" == *"$tty1_advice"* && "$output" != *'Desktop:'* ]] ||
      [[ -z "$tty1_problem" && $status -eq 0 && "$output" == *'Desktop: i3'* ]]; }; then
    pass "--dry-run checks TTY1 before previewing handover ($tty1_case)"
  else
    fail "--dry-run TTY1 getty check ($tty1_case, status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi

  status=0
  output="$(env "${tty1_env[@]}" bash "$REPO_ROOT/install.sh" --preflight 2>&1)" || status=$?
  if [[ -n "$tty1_problem" && $status -eq 1 && "$output" == *"getty@tty1.service: FAIL ("*"$tty1_advice"* &&
        "$output" == *'Preflight: FAIL'* ]] ||
    [[ -z "$tty1_problem" && $status -eq 0 && "$output" == *"getty@tty1.service: ok ($tty1_state)"* ]]; then
    pass "--preflight reports TTY1 readiness ($tty1_case)"
  else
    fail "--preflight TTY1 getty check ($tty1_case, status=$status, output=$output)"
  fi

  : >"$STUB_LOG"
  tty1_dropin="$tty1_home/${tty1_state:-empty}-$tty1_rc.d"
  status=0
  output="$(env "${tty1_env[@]}" OVERRIDE_DIR="$tty1_dropin" bash "$sim_autologin" testuser 2>&1)" || status=$?
  if [[ -n "$tty1_problem" && $status -eq 1 && "$output" == *"$tty1_problem"* && ! -e "$tty1_dropin" && ! -s "$STUB_LOG" ]] ||
    [[ -z "$tty1_problem" && $status -eq 0 && -f "$tty1_dropin/lightxdm-autologin.conf" &&
       "$(cat "$STUB_LOG")" == 'systemctl daemon-reload' ]]; then
    pass "enable-autologin.sh checks TTY1 before writing the override ($tty1_case)"
  else
    fail "enable-autologin.sh TTY1 getty check ($tty1_case, status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
done <<'EOF'
masked|1|getty@tty1.service is masked; the next boot would have no TTY1 login|sudo systemctl unmask getty@tty1.service
disabled|1|getty@tty1.service is disabled; the next boot would have no TTY1 login|sudo systemctl enable getty@tty1.service
not-found|4|unit file is missing|unit file is missing
|4|unit file is missing|unit file is missing
|1|cannot verify next-boot state|systemctl is-enabled returned no state
|0|cannot verify next-boot state|systemctl is-enabled returned no state
enabled|1|cannot verify next-boot state|systemctl is-enabled returned enabled, exit 1
unexpected|0|cannot verify next-boot state|systemctl is-enabled returned unexpected
enabled-runtime|0|enabled only for this boot|enabled only for this boot
masked-runtime|1
enabled|0
static|0
EOF

# Non-interactive installs never allow sudo to prompt.
ni_bin="$TMP_DIR/non_interactive_bin"
ni_home="$TMP_DIR/non_interactive_home"
mkdir -p "$ni_bin" "$ni_home"
cat >"$ni_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NI_SUDO_LOG"
[[ "${NI_REJECT:-0}" != 1 ]]
EOF
chmod +x "$ni_bin/sudo"
export NI_SUDO_LOG="$TMP_DIR/non_interactive_sudo.log"
printf 'unchanged\n' >"$ni_home/sentinel"
: >"$NI_SUDO_LOG"
: >"$STUB_LOG"
set +e
ni_output="$(HOME="$ni_home" STUB_CHECK_SUDO=1 run_main_with_stubs "$ni_bin" --non-interactive --de i3 2>&1)"
ni_status=$?
set -e
if [[ $ni_status -eq 0 && $(wc -l <"$NI_SUDO_LOG") -gt 1 ]] && ! grep -Evq -- '^-n( |$)' "$NI_SUDO_LOG"; then
  pass "--non-interactive passes -n to every sudo call, including in subshells"
else
  fail "--non-interactive sudo arguments (status=$ni_status, output=$ni_output)"
fi
# The finished install saved its choices for --update; the checks below expect a home with only the sentinel.
rm -rf -- "$ni_home/.local"
: >"$NI_SUDO_LOG"
: >"$STUB_LOG"
set +e
ni_missing="$(HOME="$ni_home" run_main_with_stubs "$ni_bin" --non-interactive 2>&1)"
ni_missing_status=$?
ni_conflict="$(HOME="$ni_home" run_main_with_stubs "$ni_bin" --init-template --non-interactive --de i3 2>&1)"
ni_conflict_status=$?
set -e
if [[ $ni_missing_status -ne 0 && "$ni_missing" == *'--non-interactive requires --de'* &&
  $ni_conflict_status -ne 0 && "$ni_conflict" == *'--init-template takes only'* &&
  ! -s "$NI_SUDO_LOG" && ! -s "$STUB_LOG" && $(cat "$ni_home/sentinel") == unchanged &&
  $(find "$ni_home" -type f | wc -l) -eq 1 ]]; then
  pass "--non-interactive requires --de and is refused by --init-template before changes"
else
  fail "--non-interactive argument validation (missing=$ni_missing, conflict=$ni_conflict)"
fi
: >"$NI_SUDO_LOG"
: >"$STUB_LOG"
set +e
ni_denied="$(HOME="$ni_home" NI_REJECT=1 STUB_REAL_COPY_DOTFILES=1 run_main_with_stubs "$ni_bin" --non-interactive --de i3 2>&1)"
ni_denied_status=$?
set -e
if [[ $ni_denied_status -ne 0 && "$ni_denied" == *'Failed to authenticate with sudo'* &&
  $(cat "$NI_SUDO_LOG") == '-n -v' && ! -s "$STUB_LOG" &&
  $(cat "$ni_home/sentinel") == unchanged && $(find "$ni_home" -type f | wc -l) -eq 1 ]]; then
  pass "--non-interactive stops before changes when sudo credentials are unavailable"
else
  fail "--non-interactive sudo rejection (status=$ni_denied_status, output=$ni_denied)"
fi

# --autologin needs --no-keyring, and then enables autologin for the user after the display managers
: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$sudo_pw_dir" --de i3 --autologin 2>&1)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == *"--autologin requires --no-keyring"* && ! -s "$STUB_LOG" ]]; then
  pass "install.sh refuses --autologin without --no-keyring before changing anything"
else
  fail "install.sh --autologin without --no-keyring (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
fi
: >"$STUB_LOG"
set +e
output="$(USER=otheruser STUB_ID_USER=testuser STUB_RECORD_GNOME_STEP=1 \
  run_main_with_stubs "$tty1_bin:$sudo_pw_dir" --de gnome --no-keyring --autologin 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == *$'configure_gnome_session_type gnome testuser\ndisable_display_managers\nenable_autologin testuser' &&
  "$output" == *"TTY1 autologin is enabled"* ]]; then
  pass "install.sh configures GNOME PAM and enables autologin for the effective user with a different USER"
else
  fail "install.sh --no-keyring --autologin (status=$status, log=$log_content, output=$output)"
fi
for account_args in '--de gnome --no-keyring --autologin' '--login-mode password --de gnome'; do
  read -r -a args <<<"$account_args"
  : >"$STUB_LOG"
  status=0
  output="$(USER=otheruser STUB_ID_USER='' run_main_with_stubs "$sudo_pw_dir" "${args[@]}" 2>&1)" || status=$?
  if [[ $status -ne 0 && "$output" == *"effective UID $EUID"* && ! -s "$STUB_LOG" ]]; then
    pass "install.sh $account_args stops before sudo or install steps when the effective UID has no account"
  else
    fail "install.sh $account_args with an unmapped effective UID (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
done
: >"$STUB_LOG"
output="$(run_main_with_stubs "$sudo_pw_dir" --de i3 --no-keyring 2>&1)"
if [[ "$(cat "$STUB_LOG")" != *enable_autologin* && "$output" != *"TTY1 autologin is enabled"* ]]; then
  pass "install.sh keeps the current login mode when no login option is given"
else
  fail "install.sh without --autologin ran enable_autologin (log=$(cat "$STUB_LOG"))"
fi

# Exercise the final rename through each command that saves choices.
choices_state="$TMP_DIR/install_completion/state"
choices_file="$choices_state/lightxdm/install-choices"
mkdir -p "$choices_state/lightxdm"
printf 'de=i3\nno_packages=1\npackages=i3 xterm\n' >"$choices_state/before"
# shellcheck disable=SC2317,SC2329  # overrides are called through main
run_choices_failure() (
  export HOME="${choices_state%/*}" XDG_STATE_HOME="$choices_state"
  mv() { [[ "${!#}" != "$XDG_STATE_HOME/lightxdm/install-choices" ]] && command mv "$@"; }
  _login_mode_sudo_script() { :; }
  run_main_with_stubs "$tty1_bin:$sudo_pw_dir" "$@"
)
for choices_command in '--de xfce' '--update' '--pam-only --de i3' '--login-mode password --de i3' '--login-mode autologin'; do
  read -r -a choices_args <<<"$choices_command"
  mkdir "$choices_file"
  : >"$STUB_LOG"
  status=0
  output="$(run_choices_failure "${choices_args[@]}" 2>&1)" || status=$?
  if [[ $status -ne 0 && "$output" == *"$choices_file is not a regular file"* && ! -s "$STUB_LOG" ]]; then
    pass "$choices_command refuses an unusable install-choices path before making changes"
  else
    fail "$choices_command with a directory at install-choices (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
  rmdir "$choices_file"
  cp -- "$choices_state/before" "$choices_file"
  status=0
  output="$(run_choices_failure "${choices_args[@]}" 2>&1)" || status=$?
  if [[ $status -ne 0 && "$output" == *"ERROR: Could not save the install choices for --update in $choices_file"* &&
    "$output" != *"lightXDM install complete!"* && "$output" != *"Done (--pam-only)"* && "$output" != *"Login mode switched"* ]] &&
    cmp -s -- "$choices_state/before" "$choices_file"; then
    pass "$choices_command preserves the prior choices and reports failure when the final rename fails"
  else
    fail "$choices_command after a failed install-choices rename (status=$status, output=$output)"
  fi
  rm -f -- "$choices_file" "$choices_state/lightxdm/install-pending"
done

if [[ $EUID -ne 0 ]]; then
  cp -- "$choices_state/before" "$choices_file"
  chmod 555 "$choices_state/lightxdm"
  for choices_command in '--update' '--pam-only --de i3'; do
    read -r -a choices_args <<<"$choices_command"
    : >"$STUB_LOG"
    status=0
    output="$(run_choices_failure "${choices_args[@]}" 2>&1)" || status=$?
    if [[ $status -ne 0 && "$output" == *"Cannot search or write $choices_state/lightxdm"* &&
      "$output" != *"Updating with the saved choices"* && ! -s "$STUB_LOG" ]]; then
      pass "$choices_command detects a read-only choices directory before setup"
    else
      fail "$choices_command with read-only choices directory (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
    fi
  done
  if output="$(run_choices_failure --pam-only --de xfce 2>&1)" && [[ "$output" == *"leaving saved install choices"* ]] &&
    cmp -s -- "$choices_state/before" "$choices_file"; then
    pass "--pam-only for another desktop works with a read-only choices directory"
  else
    fail "--pam-only for another desktop with read-only choices directory (output=$output)"
  fi
  chmod 755 "$choices_state/lightxdm"
fi

# A failed enable_autologin step reports the steps already done and keeps its status
: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  set -e
  STUB_FAIL_STEP=enable_autologin STUB_FAIL_STATUS=23 run_main_with_stubs "$tty1_bin:$sudo_pw_dir" --de i3 --no-keyring --autologin
)"
status=$?
set -e
if [[ $status -eq 23 && "$output" == *"Install stopped during enable_autologin; already done: install_packages copy_dotfiles configure_gnome_session_type disable_display_managers"* &&
  "$output" != *"lightXDM install complete!"* ]]; then
  pass "install.sh reports a failed enable_autologin step and keeps its exit status"
else
  fail "install.sh failed enable_autologin step (status=$status, output=$output)"
fi

# enable_autologin runs the bundled enable-autologin.sh through sudo for the given user
autologin_call_dir="$TMP_DIR/autologin_call"
mkdir -p "$autologin_call_dir"
cat >"$autologin_call_dir/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"
EOF
chmod +x "$autologin_call_dir/sudo"
: >"$STUB_LOG"
# shellcheck disable=SC2016  # expand inside the child shell
env -u SHELLOPTS PATH="$autologin_call_dir:$PATH" bash -c 'source "$1/install.sh"; enable_autologin someone' bash "$REPO_ROOT" >/dev/null 2>&1 || true
if [[ "$(<"$STUB_LOG")" == "sudo env MACHINE_OWNER_FILE=$MACHINE_OWNER_FILE "*" bash $REPO_ROOT/enable-autologin.sh someone" ]]; then
  pass "enable_autologin calls enable-autologin.sh through sudo for the user"
else
  fail "enable_autologin call (log=$(cat "$STUB_LOG"))"
fi

: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$sudo_pw_dir" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == *"sudo -v"* && "$log_content" == *"install_packages i3"* &&
  "$output" != *"Install stopped during"* && "$output" != *"$recovery_hint"* ]]; then
  pass "main succeeds when sudo requires a password (-n fails, -v succeeds)"
else
  fail "main with password sudo (status=$status, log=$log_content, output=$output)"
fi

# A failure at any install step reports only completed steps and preserves status.
completed_install_steps=()
for failed_install_step in install_packages copy_dotfiles configure_pam configure_gnome_session_type disable_display_managers; do
  for failed_install_status in 1 23; do
    : >"$STUB_LOG"
    set +e
    # exec 2>&1: main's EXIT trap runs after a per-call redirection is undone.
    output="$(
      exec 2>&1
      set -e
      STUB_FAIL_STEP="$failed_install_step" STUB_FAIL_STATUS="$failed_install_status" \
        run_main_with_stubs "$sudo_pw_dir" --de i3
    )"
    status=$?
    set -e
    expected_stopped="=> Install stopped during $failed_install_step; already done: ${completed_install_steps[*]:-none}"
    if [[ $status -eq $failed_install_status && "$output" == *"$recovery_hint"* &&
      "$output" != *"lightXDM install complete!"* ]] &&
      grep -Fxq -- "$expected_stopped" <<<"$output"; then
      pass "main reports $failed_install_step failure and completed steps (status=$status)"
    else
      fail "main step failure ($failed_install_step, status=$status, output=$output)"
    fi
  done
  completed_install_steps+=("$failed_install_step")
done

# Skipped steps must not appear in the completed list.
: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  set -e
  STUB_FAIL_STEP=disable_display_managers run_main_with_stubs "$sudo_pw_dir" \
    --de i3 --no-packages --no-keyring --no-polkit-rule
)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"$recovery_hint"* &&
  "$output" != *"lightXDM install complete!"* ]] &&
  grep -Fxq '=> Install stopped during disable_display_managers; already done: copy_dotfiles configure_gnome_session_type' <<<"$output"; then
  pass "main excludes skipped steps from failure report"
else
  fail "main skipped steps failure report (status=$status, output=$output)"
fi

# Case 10: main fails with clear error when sudo -v fails. The stub id puts the user in wheel, so
# only the visudo hint applies: the usermod hint is for users outside wheel.
: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$sudo_fail_dir" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"ERROR: Failed to authenticate with sudo. Exiting."* &&
  "$output" == *"uncomment %wheel ALL=(ALL:ALL) ALL"* && "$log_content" == detect_de &&
  "$output" != *"Install stopped during"* && "$output" != *"'wheel' group"* ]]; then
  pass "main exits 1 when sudo -v fails, with no wheel hint for a wheel member"
else
  fail "main when sudo -v fails (status=$status, log=$log_content, output=$output)"
fi

# Case 10a: main fails with a message when the desktop menu reaches EOF
: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  export PATH="$sudo_pw_dir:$PATH"
  export USER="${USER:-testuser}"
  # shellcheck disable=SC2317,SC2329  # override is called indirectly through main
  detect_de() { echo "unknown"; }
  main </dev/null
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"No desktop environment was chosen. Pass --de <id> to select one (plasma, gnome, budgie, xfce, lxqt, lxde, mate, cinnamon, i3). Exiting."* && -z "$log_content" ]]; then
  pass "main exits 1 with a message on desktop menu EOF, before sudo"
else
  fail "main desktop menu EOF (status=$status, output=$output, log=$log_content)"
fi

# Case 10a2: the answer in the desktop menu comes before the password: after q nothing is changed.
quit_owner="$TMP_DIR/quit_owner/owner-uid"
mkdir -p "${quit_owner%/*}"
cp "$MACHINE_OWNER_FILE" "$quit_owner"
quit_report=""
for quit_row in "q||0" "quit||0" "10||0" $'99\nq||0' "4|sudo -v|0"; do
  IFS='|' read -r -d '' quit_answer quit_sudo quit_rc <<<"$quit_row" || true
  : >"$STUB_LOG"
  rm -f "${quit_owner%/*}/lock"
  set +e
  output="$(MACHINE_OWNER_FILE="$quit_owner" STUB_DETECTED_DE=unknown STUB_REAL_PROMPT=1 \
    run_main_with_stubs "$sudo_pw_dir" <<<"$quit_answer" 2>&1)"
  status=$?
  set -e
  if [[ $status -ne ${quit_rc%$'\n'} || "$(grep -Fx 'sudo -v' "$STUB_LOG" || true)" != "$quit_sudo" ||
    ( -z "$quit_sudo" && "$(<"$STUB_LOG")" != detect_de ) ]]; then
    quit_report+=" [$quit_answer: status=$status, log=$(<"$STUB_LOG"), output=$output]"
  fi
done
if [[ -z "$quit_report" ]]; then
  pass "main asks for the desktop before the password: q ends there with nothing changed, an id goes on"
else
  fail "main desktop menu before the password:$quit_report"
fi

# What stops the install without a password is said before the menu, so that nobody chooses a desktop for nothing.
quit_report=""
for quit_row in "check_root||" "check_autologin_account||--no-keyring --autologin" "check_display_manager_unit_file||" \
  "check_dm_record_handover||" "check_tty1_getty|fresh|" "The requested login change requires|other|--password-login" "none||"; do
  IFS='|' read -r quit_answer quit_kind quit_args <<<"$quit_row"
  read -r -a quit_args <<<"$quit_args"
  : >"$STUB_LOG"
  rm -f -- "${quit_owner%/*}/lock" "$quit_owner"
  case "$quit_kind" in
    fresh) ;;
    other) printf '%s\n' "$(($(<"$MACHINE_OWNER_FILE") + 1))" >"$quit_owner" ;;
    *) cp "$MACHINE_OWNER_FILE" "$quit_owner" ;;
  esac
  set +e
  output="$(
    exec 2>&1 </dev/null
    export MACHINE_OWNER_FILE="$quit_owner" STUB_DETECTED_DE=unknown STUB_REAL_TTY1_CHECK=1
    [[ "$quit_answer" != check_* ]] || eval "$quit_answer() { echo '$quit_answer stops'; exit 1; }"
    # shellcheck disable=SC2317,SC2329  # overrides are called indirectly through main
    machine_login_is_fresh() { return 0; }
    run_main_with_stubs "$sudo_pw_dir" "${quit_args[@]}"
  )"
  status=$?
  set -e
  case "$quit_answer" in
    none) [[ $status -eq 1 && "$(<"$STUB_LOG")" == $'detect_de\nprompt_de_selection' ]] ;;
    *) [[ $status -eq 1 && "$output" == *"$quit_answer "* && -z "$(<"$STUB_LOG")" ]] ;;
  esac || quit_report+=" [$quit_row: status=$status, log=$(<"$STUB_LOG"), output=$output]"
done
if [[ -z "$quit_report" ]]; then
  pass "main says what stops the install before it asks for the desktop"
else
  fail "main with a blocker and no --de:$quit_report"
fi

# Case 10a3: a desktop that was taken without a question is detected again under the lock
: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  export PATH="$sudo_pw_dir:$PATH"
  export USER="${USER:-testuser}"
  # shellcheck disable=SC2317,SC2329  # overrides are called indirectly through main
  detect_de() { if grep -qx 'sudo -v' "$STUB_LOG"; then echo xfce; else echo i3; fi; }
  # shellcheck disable=SC2317,SC2329  # overrides are called indirectly through main
  check_tty1_getty() { echo "the install went on"; exit 9; }
  main
)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"The installed desktops changed after i3 was detected"* ]]; then
  pass "main stops when the detected desktop changed before the lock"
else
  fail "main with a changed desktop (status=$status, log=$(<"$STUB_LOG"), output=$output)"
fi

# Case 10b: a missing session template stops main before any installation step
missing_template_dir="$TMP_DIR/missing_template"
mkdir -p "$missing_template_dir"
cp -R "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$missing_template_dir/"
rm "$missing_template_dir/dotfiles/.xinitrc-i3"
for missing_template_mode in packages no-packages; do
  missing_template_args=(--de i3)
  if [[ "$missing_template_mode" == "no-packages" ]]; then
    missing_template_args+=(--no-packages)
  fi
  : >"$STUB_LOG"
  set +e
  output="$(
    # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
    SCRIPT_DIR="$missing_template_dir"
    run_main_with_stubs "$sudo_pw_dir" "${missing_template_args[@]}" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 1 && "$output" == *"No .xinitrc template for i3: $missing_template_dir/dotfiles/.xinitrc-i3"* && "$log_content" == "sudo -v" ]]; then
    pass "main stops before installation when the session template is missing ($missing_template_mode)"
  else
    fail "main with missing session template ($missing_template_mode, status=$status, log=$log_content, output=$output)"
  fi
done

# Case 10c: GNOME and Budgie run on Wayland when detected or explicitly selected
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$HOME/.bash_profile"
for wayland_de in gnome budgie; do
  for wayland_mode in detected explicit skip-options; do
    wayland_args=()
    expected_wayland_log=$'detect_de\nsudo -v\ndetect_de'
    if [[ "$wayland_mode" != "detected" ]]; then
      wayland_args=(--de "$wayland_de")
      expected_wayland_log="sudo -v"
    fi
    if [[ "$wayland_mode" == "skip-options" ]]; then
      wayland_args+=(--no-packages --no-keyring --no-polkit-rule)
      expected_wayland_log+=$'\ncopy_dotfiles '"$wayland_de"$'\ndisable_display_managers'
    else
      expected_wayland_log+=$'\ninstall_packages '"$wayland_de"$'\ncopy_dotfiles '"$wayland_de"$'\nconfigure_pam '"$wayland_de"$'\ndisable_display_managers'
    fi
    : >"$STUB_LOG"
    set +e
    output="$(STUB_DETECTED_DE="$wayland_de" run_main_with_stubs "$sudo_pw_dir" "${wayland_args[@]}" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -eq 0 && "$log_content" == "$expected_wayland_log" &&
      "$output" == *"lightXDM install complete!"* && "$output" == *"- $wayland_de will auto-start on TTY1"* &&
      "$output" != *"startx"* && "$output" != *"Install stopped during"* ]]; then
      pass "main configures $wayland_de on Wayland ($wayland_mode)"
    else
      fail "main $wayland_de Wayland ($wayland_mode, status=$status, log=$log_content, output=$output)"
    fi
  done
done

# Simulate a host account whose login shell is zsh: the fake getent below is the harness stub's
# host answer (STUB_GETENT_HOST), and it also sits behind the stub in PATH so that losing the stub
# fails this check too. The stub must still report bash for the harness user, so main's closing
# summary keeps Case 10c's verdict.
zsh_host_bin="$TMP_DIR/zsh_host_bin"
mkdir -p "$zsh_host_bin"
cat >"$zsh_host_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && -n "${2:-}" ]]; then
  printf '%s:x:%s:1000::/home/%s:/usr/bin/zsh\n' "$2" "$UID" "$2"
  exit 0
fi
exit 2
EOF
chmod +x "$zsh_host_bin/getent"
: >"$STUB_LOG"
set +e
output="$(STUB_GETENT_HOST="$zsh_host_bin/getent" PATH="$STUB_BIN:$zsh_host_bin:$PATH" run_main_with_stubs "$sudo_pw_dir" --de gnome 2>&1)"
status=$?
set -e
if [[ $status -eq 0 && "$output" == *"- gnome will auto-start on TTY1"* && "$output" != *"startx"* ]]; then
  pass "main's closing summary does not depend on the host login shell (zsh behind the harness getent)"
else
  fail "main gnome with a zsh host login shell (status=$status, output=$output)"
fi

# Case 10d: all three Wayland and all six X11 desktops run every installation step
for supported_de in plasma gnome xfce lxqt lxde mate cinnamon budgie i3; do
  : >"$STUB_LOG"
  set +e
  output="$(STUB_DETECTED_DE="$supported_de" run_main_with_stubs "$sudo_pw_dir" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && "$log_content" == *"install_packages $supported_de"* &&
    "$log_content" == *"copy_dotfiles $supported_de"* && "$log_content" == *"configure_pam $supported_de"* &&
    "$log_content" == *"disable_display_managers"* ]]; then
    pass "main still configures $supported_de"
  else
    fail "main with $supported_de (status=$status, log=$log_content, output=$output)"
  fi
done

: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$sudo_pw_dir" --de plasma 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == $'sudo -v\ninstall_packages plasma\ncopy_dotfiles plasma\nconfigure_pam plasma\ndisable_display_managers' &&
  "$output" == *"lightXDM install complete!"* && "$output" != *"startx"* ]]; then
  pass "main --de plasma proceeds through all installation steps without startx"
else
  fail "main --de plasma (status=$status, log=$log_content, output=$output)"
fi

plasma_dotfiles_home="$TMP_DIR/home_plasma_wayland"
mkdir -p "$plasma_dotfiles_home"
(
  export HOME="$plasma_dotfiles_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma" 2>/dev/null
)
if [[ -f "$plasma_dotfiles_home/.wayland-session" && ! -L "$plasma_dotfiles_home/.wayland-session" &&
  "$(stat -c '%a' "$plasma_dotfiles_home/.wayland-session")" == "755" &&
  "$(sha256sum < "$plasma_dotfiles_home/.wayland-session")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.wayland-session-plasma")" &&
  -f "$plasma_dotfiles_home/.gpg-agent-kwallet" && ! -e "$plasma_dotfiles_home/.gpg-agent-gnome" &&
  ! -e "$plasma_dotfiles_home/.xinitrc" && ! -L "$plasma_dotfiles_home/.xinitrc" ]]; then
  pass "copy_dotfiles plasma installs ~/.wayland-session (mode 755) and ~/.gpg-agent-kwallet without creating ~/.xinitrc"
else
  fail "copy_dotfiles plasma Wayland files"
fi

for wl_copy_de in gnome budgie; do
  wl_copy_home="$TMP_DIR/home_${wl_copy_de}_wayland"
  mkdir -p "$wl_copy_home"
  (
    export HOME="$wl_copy_home"
    copy_dotfiles "$wl_copy_de" 2>/dev/null
  )
  if [[ -f "$wl_copy_home/.wayland-session" && ! -L "$wl_copy_home/.wayland-session" &&
    "$(stat -c '%a' "$wl_copy_home/.wayland-session")" == 755 &&
    "$(sha256sum < "$wl_copy_home/.wayland-session")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.wayland-session-$wl_copy_de")" &&
    -f "$wl_copy_home/.gpg-agent-gnome" && ! -e "$wl_copy_home/.gpg-agent-kwallet" &&
    ! -e "$wl_copy_home/.xinitrc" && ! -L "$wl_copy_home/.xinitrc" ]] &&
    cmp -s "$wl_copy_home/.gpg-agent-gnome" "$REPO_ROOT/dotfiles/.gpg-agent-gnome"; then
    pass "copy_dotfiles $wl_copy_de installs ~/.wayland-session (755) and ~/.gpg-agent-gnome without ~/.xinitrc"
  else
    fail "copy_dotfiles $wl_copy_de Wayland files"
  fi

  printf '# existing user xinitrc\nexec i3\n' >"$wl_copy_home/.xinitrc"
  wl_copy_xinit_hash="$(sha256sum < "$wl_copy_home/.xinitrc")"
  (
    export HOME="$wl_copy_home"
    copy_dotfiles "$wl_copy_de" 2>/dev/null
  )
  if [[ "$(sha256sum < "$wl_copy_home/.xinitrc")" == "$wl_copy_xinit_hash" &&
    ! -e "$wl_copy_home/.xinitrc.lightxdm.bak" && ! -e "$wl_copy_home/.xinitrc.lightxdm.absent" &&
    ! -e "$wl_copy_home/.wayland-session.lightxdm.bak" && ! -e "$wl_copy_home/.wayland-session.lightxdm-edited" ]]; then
    pass "copy_dotfiles $wl_copy_de preserves ~/.xinitrc and recognizes its own Wayland template on reinstall"
  else
    fail "copy_dotfiles $wl_copy_de reinstall preservation"
  fi
done

plasma_keep_xinit_home="$TMP_DIR/home_plasma_keep_xinit"
mkdir -p "$plasma_keep_xinit_home"
printf '# existing user xinitrc\nexec i3\n' >"$plasma_keep_xinit_home/.xinitrc"
plasma_keep_xinit_hash="$(sha256sum < "$plasma_keep_xinit_home/.xinitrc")"
(
  export HOME="$plasma_keep_xinit_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma" 2>/dev/null
)
if [[ -f "$plasma_keep_xinit_home/.xinitrc" &&
  "$(sha256sum < "$plasma_keep_xinit_home/.xinitrc")" == "$plasma_keep_xinit_hash" &&
  ! -e "$plasma_keep_xinit_home/.xinitrc.lightxdm.bak" &&
  ! -e "$plasma_keep_xinit_home/.xinitrc.lightxdm.absent" ]]; then
  pass "copy_dotfiles plasma leaves an existing ~/.xinitrc untouched"
else
  fail "copy_dotfiles plasma touched existing ~/.xinitrc"
fi

# Case 11: enable-autologin.sh --help and -h print usage and write nothing
autologin_dir="$TMP_DIR/autologin"
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh --help/-h prints usage and writes nothing (unshare -r unavailable)"
else
  for help_flag in --help -h; do
    rm -rf "$autologin_dir"
    : >"$STUB_LOG"
    set +e
    output="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$help_flag" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -eq 0 && "$output" == *"Usage:"* && "$output" == *"--status"* && ! -e "$autologin_dir/lightxdm-autologin.conf" && -z "$log_content" ]]; then
      pass "enable-autologin.sh $help_flag prints help, exits 0 and writes nothing"
    else
      fail "enable-autologin.sh $help_flag (status=$status, output=$output, log=$log_content)"
    fi
  done
fi

# Status runs directly, without unshare -r, so normal users exercise the read-only path.
status_dir="$TMP_DIR/autologin_status"
status_getent_bin="$TMP_DIR/autologin_status_bin"
mkdir -p "$status_getent_bin"
cat >"$status_getent_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  if [[ "${2:-}" == 1000 && -n "${TARGET_HOME:-}" ]]; then
    printf 'testuser:x:1000:1001::%s:/bin/bash\n' "$TARGET_HOME"
    exit 0
  fi
  case "${STUB_AUTOLOGIN_GETENT:-valid}" in
    valid) printf '%s:x:1000:1000::/home/%s:/bin/bash\n' "$2" "$2"; exit 0 ;;
    missing) exit 2 ;;
    renamed) printf 'renamed_other:x:1000:1000::/home/renamed_other:/bin/bash\n'; exit 0 ;;
    nologin) printf '%s:x:1000:1000::/home/%s:/usr/bin/nologin\n' "$2" "$2"; exit 0 ;;
    uid0) printf '%s:x:0:0::/root:/bin/bash\n' "$2"; exit 0 ;;
    rc3) exit 3 ;;
  esac
fi
exit 2
EOF
chmod +x "$status_getent_bin/getent"
for status_case in disabled missing enabled enabled-no-newline enabled-equals enabled-short legacy both foreign \
  foreign-equals foreign-short foreign-reset bare-flag later kwallet gnome commented reset keyring-disabled \
  foreign-keyring reset-legacy account-missing account-renamed account-nologin account-uid0 account-rc3; do
  rm -rf "$status_dir"
  mkdir -p "$status_dir/getty.d"
  printf '# PAM login\n' >"$status_dir/login"
  expected_status="disabled"
  status_getent_mode="valid"
  case "$status_case" in
    enabled|enabled-no-newline|both|later|kwallet|gnome|commented|reset|reset-legacy|account-*)
      # shellcheck disable=SC2016  # $TERM is literal systemd syntax
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM' \
        >"$status_dir/getty.d/lightxdm-autologin.conf"
      [[ "$status_case" == enabled-no-newline ]] || printf '\n' >>"$status_dir/getty.d/lightxdm-autologin.conf"
      expected_status="enabled for testuser ($status_dir/getty.d/lightxdm-autologin.conf)"
      ;;
    enabled-equals)
      # shellcheck disable=SC2016
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin=eq_user --noclear %%I $TERM\n' >"$status_dir/getty.d/lightxdm-autologin.conf"
      expected_status="enabled for eq_user ($status_dir/getty.d/lightxdm-autologin.conf)"
      ;;
    enabled-short)
      # shellcheck disable=SC2016
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty -a short_user --noclear %%I $TERM\n' >"$status_dir/getty.d/lightxdm-autologin.conf"
      expected_status="enabled for short_user ($status_dir/getty.d/lightxdm-autologin.conf)"
      ;;
  esac
  case "$status_case" in
    missing)
      rmdir "$status_dir/getty.d"
      ;;
    legacy|both)
      # shellcheck disable=SC2016
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin legacyuser --noclear %%I $TERM\n' >"$status_dir/getty.d/override.conf"
      expected_status="enabled for legacyuser ($status_dir/getty.d/override.conf)"
      ;;
    foreign)
      printf '[Service]\n  ExecStart = /usr/bin/agetty --autologin foreignuser tty1\n' >"$status_dir/getty.d/00-foreign.conf"
      cp "$status_dir/getty.d/00-foreign.conf" "$status_dir/getty.d/override.conf"
      ;;
    foreign-equals)
      printf '[Service]\nExecStart=/usr/bin/agetty --autologin=foreignuser tty1\n' >"$status_dir/getty.d/00-foreign.conf"
      ;;
    foreign-short)
      printf '[Service]\nExecStart=/usr/bin/agetty -a foreignuser tty1\n' >"$status_dir/getty.d/00-foreign.conf"
      ;;
    foreign-reset)
      printf '[Service]\nExecStart=/usr/bin/agetty --autologin foreignuser tty1\nExecStart=\nExecStart=/usr/bin/agetty tty1\n' >"$status_dir/getty.d/00-foreign.conf"
      ;;
    bare-flag)
      printf '[Service]\nExecStart=/usr/bin/agetty --autologin --noclear tty1\nExecStart=/usr/bin/agetty --autologin= --noclear tty1\n' >"$status_dir/getty.d/lightxdm-autologin.conf"
      printf '[Service]\nExecStart=/usr/bin/agetty -a --noclear tty1\nExecStart=/usr/bin/agetty --autologin\n' >"$status_dir/getty.d/00-foreign.conf"
      ;;
    later)
      printf '[Service]\nExecStart=/usr/bin/agetty tty1\n' >"$status_dir/getty.d/zz-later.conf"
      ;;
    kwallet)
      printf 'auth optional pam_kwallet5.so\n' >"$status_dir/login"
      ;;
    gnome)
      printf '%s\n' '-session optional pam_gnome_keyring.so auto_start' >"$status_dir/login"
      ;;
    foreign-keyring)
      printf '[Service]\nExecStart=\nExecStart=/usr/bin/agetty --autologin foreignuser tty1\n' >"$status_dir/getty.d/00-foreign.conf"
      printf 'auth optional pam_gnome_keyring.so\n' >"$status_dir/login"
      ;;
    reset-legacy)
      # shellcheck disable=SC2016
      printf 'ExecStart=\nExecStart=-/usr/bin/agetty --noclear %%I $TERM\n' >>"$status_dir/getty.d/lightxdm-autologin.conf"
      # shellcheck disable=SC2016
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin legacyuser --noclear %%I $TERM\n' >"$status_dir/getty.d/override.conf"
      expected_status="enabled for legacyuser ($status_dir/getty.d/override.conf)"
      ;;
    keyring-disabled)
      printf 'auth optional pam_gnome_keyring.so\n' >"$status_dir/login"
      ;;
    reset)
      # shellcheck disable=SC2016
      printf 'ExecStart=\nExecStart=-/usr/bin/agetty --noclear %%I $TERM\n' >>"$status_dir/getty.d/lightxdm-autologin.conf"
      expected_status="disabled"
      ;;
    commented)
      printf '# auth optional pam_kwallet5.so\nsession optional pam_other.so # pam_gnome_keyring.so\n' >"$status_dir/login"
      printf '%s\n' 'auth optional pam_kwallet5.so.disabled' 'session optional pam_exec.so /bin/check pam_gnome_keyring.so' >>"$status_dir/login"
      printf '[Service]\nExecStart=/usr/bin/agetty tty1\n' >"$status_dir/getty.d/00-earlier.conf"
      printf '# ExecStart=/usr/bin/agetty --autologin ignored tty1\n' >"$status_dir/getty.d/zz-commented.conf"
      ;;
    account-*)
      status_getent_mode="${status_case#account-}"
      ;;
  esac
  : >"$STUB_LOG"
  status_before="$(find "$status_dir" -printf '%P %y %m %s %T@ %C@ %l\n' -type f -exec sha256sum {} \; | LC_ALL=C sort)"
  set +e
  output="$(env PATH="$status_getent_bin:$PATH" STUB_AUTOLOGIN_GETENT="$status_getent_mode" \
    OVERRIDE_DIR="$status_dir/getty.d" LOGIN_FILE="$status_dir/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
  status=$?
  set -e
  status_after="$(find "$status_dir" -printf '%P %y %m %s %T@ %C@ %l\n' -type f -exec sha256sum {} \; | LC_ALL=C sort)"
  log_content="$(cat "$STUB_LOG")"
  status_warnings_ok=0
  case "$status_case" in
    both)
      if [[ "$output" == *"Warning: $status_dir/getty.d/lightxdm-autologin.conf still enables autologin."* ]]; then
        status_warnings_ok=1
      fi
      ;;
    foreign)
      if [[ "$output" == *"Warning: $status_dir/getty.d/00-foreign.conf still enables autologin."* &&
        "$output" == *"Warning: $status_dir/getty.d/override.conf still enables autologin."* &&
        "$output" != *"overrides autologin with a later ExecStart="* ]]; then
        status_warnings_ok=1
      fi
      ;;
    foreign-equals|foreign-short)
      if [[ "$output" == *"Warning: $status_dir/getty.d/00-foreign.conf still enables autologin."* ]]; then
        status_warnings_ok=1
      fi
      ;;
    later)
      if [[ "$output" == *"Warning: $status_dir/getty.d/zz-later.conf overrides autologin with a later ExecStart="* ]]; then
        status_warnings_ok=1
      fi
      ;;
    foreign-keyring)
      if [[ "$output" == *"Warning: $status_dir/getty.d/00-foreign.conf still enables autologin."* &&
        "$output" == *"Warning: PAM keyring unlock is configured in $status_dir/login"* ]]; then
        status_warnings_ok=1
      fi
      ;;
    kwallet|gnome)
      if [[ "$output" == *"Warning: PAM keyring unlock is configured in $status_dir/login; the keyring will not unlock automatically with autologin"* &&
        "$output" == *"run '$CMD_UNINSTALL --keyring-only'."* ]]; then
        status_warnings_ok=1
      fi
      ;;
    account-missing)
      if [[ "$output" == *"Warning: autologin account 'testuser' does not exist; TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable"* &&
        "$output" != *"Note:"* ]]; then
        status_warnings_ok=1
      fi
      ;;
    account-renamed)
      if [[ "$output" == *"Warning: autologin account 'testuser' does not match passwd entry 'renamed_other'; TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable"* &&
        "$output" != *"Note:"* ]]; then
        status_warnings_ok=1
      fi
      ;;
    account-nologin)
      if [[ "$output" == *"Warning: autologin account 'testuser' has non-interactive shell '/usr/bin/nologin'; TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable"* &&
        "$output" != *"Note:"* ]]; then
        status_warnings_ok=1
      fi
      ;;
    account-uid0)
      if [[ "$output" == *"Warning: autologin account 'testuser' is root (UID 0); TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable"* &&
        "$output" != *"Note:"* ]]; then
        status_warnings_ok=1
      fi
      ;;
    account-rc3)
      if [[ "$output" != *"Warning:"* &&
        "$output" == *"Note: could not verify autologin account 'testuser' (getent exited 3)."* ]]; then
        status_warnings_ok=1
      fi
      ;;
    *)
      if [[ "$output" != *"Warning:"* && "$output" != *"Note:"* ]]; then
        status_warnings_ok=1
      fi
      ;;
  esac
  if [[ $status -eq 0 && "${output%%$'\n'*}" == "$expected_status" && $status_warnings_ok -eq 1 &&
    "$status_before" == "$status_after" && -z "$log_content" ]]; then
    pass "enable-autologin.sh --status reports $status_case without changing files or calling systemctl"
  else
    fail "enable-autologin.sh --status $status_case (status=$status, output=$output, log=$log_content, unchanged=$([[ "$status_before" == "$status_after" ]] && echo yes || echo no))"
  fi
done

# Direct boundary checks for the shared dropin_enables_autologin parser in lib/common.sh.
dropin_parser_case() (
  local dir="$TMP_DIR/dropin_parser" report=""
  rm -rf -- "$dir"
  mkdir -p -- "$dir/subdir" || return 1
  trap 'chmod -R u+rwx -- "$dir" 2>/dev/null || true' EXIT

  unset -f dropin_enables_autologin
  unset AUTOLOGIN_EXEC_RE
  SCRIPT_DIR="$REPO_ROOT"
  # shellcheck source=lib/common.sh disable=SC1091
  source "$SCRIPT_DIR/lib/common.sh" || return 1

  expect_rc() {
    local want="$1" label="$2" path="$3" got=0
    dropin_enables_autologin "$path" || got=$?
    if [[ "$got" -ne "$want" ]]; then
      report+=" [$label: want=$want got=$got]"
    fi
  }

  expect_rc 1 missing "$dir/missing.conf"
  expect_rc 1 directory "$dir/subdir"

  if [[ $EUID -ne 0 ]]; then
    printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice tty1\n' >"$dir/unreadable.conf" || return 1
    expect_rc 0 readable-before-chmod "$dir/unreadable.conf"
    chmod 000 -- "$dir/unreadable.conf" || return 1
    expect_rc 1 unreadable "$dir/unreadable.conf"
    chmod 644 -- "$dir/unreadable.conf" || return 1
  fi

  : >"$dir/empty.conf" || return 1
  expect_rc 1 empty "$dir/empty.conf"

  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice' >"$dir/no-nl-long.conf" || return 1
  expect_rc 0 no-nl-long "$dir/no-nl-long.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin=bob' >"$dir/no-nl-equals.conf" || return 1
  expect_rc 0 no-nl-equals "$dir/no-nl-equals.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty -a carol' >"$dir/no-nl-short.conf" || return 1
  expect_rc 0 no-nl-short "$dir/no-nl-short.conf"

  printf '[Service]\n \t ExecStart \t = \t -/usr/bin/agetty --autologin\talice tty1\n' >"$dir/ws-enable.conf" || return 1
  expect_rc 0 ws-enable "$dir/ws-enable.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice tty1\n \t ExecStart \t = \t\n' >"$dir/ws-reset.conf" || return 1
  expect_rc 1 ws-reset "$dir/ws-reset.conf"

  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin alice tty1\n' >"$dir/reset-then-autologin.conf" || return 1
  expect_rc 0 reset-then-autologin "$dir/reset-then-autologin.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin first tty1\nExecStart=\nExecStart=-/usr/bin/agetty --autologin second tty1\n' >"$dir/re-enabled-after-reset.conf" || return 1
  expect_rc 0 re-enabled-after-reset "$dir/re-enabled-after-reset.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice tty1\nExecStart=\n' >"$dir/autologin-then-reset.conf" || return 1
  expect_rc 1 autologin-then-reset "$dir/autologin-then-reset.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice tty1\nExecStart=' >"$dir/autologin-then-reset-no-nl.conf" || return 1
  expect_rc 1 autologin-then-reset-no-nl "$dir/autologin-then-reset-no-nl.conf"

  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin\n' >"$dir/no-user-long-eol.conf" || return 1
  expect_rc 1 no-user-long-eol "$dir/no-user-long-eol.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin --noclear tty1\n' >"$dir/no-user-long-flag.conf" || return 1
  expect_rc 1 no-user-long-flag "$dir/no-user-long-flag.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin=\n' >"$dir/no-user-equals-eol.conf" || return 1
  expect_rc 1 no-user-equals-eol "$dir/no-user-equals-eol.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin= --noclear tty1\n' >"$dir/no-user-equals-flag.conf" || return 1
  expect_rc 1 no-user-equals-flag "$dir/no-user-equals-flag.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty -a\n' >"$dir/no-user-short-eol.conf" || return 1
  expect_rc 1 no-user-short-eol "$dir/no-user-short-eol.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty -a --noclear tty1\n' >"$dir/no-user-short-flag.conf" || return 1
  expect_rc 1 no-user-short-flag "$dir/no-user-short-flag.conf"

  printf '[Service]\n# ExecStart=-/usr/bin/agetty --autologin alice tty1\n' >"$dir/comment-hash.conf" || return 1
  expect_rc 1 comment-hash "$dir/comment-hash.conf"
  printf '[Service]\n  # ExecStart=-/usr/bin/agetty --autologin alice tty1\n' >"$dir/comment-indented.conf" || return 1
  expect_rc 1 comment-indented "$dir/comment-indented.conf"
  printf '[Service]\n; ExecStart=-/usr/bin/agetty --autologin alice tty1\n' >"$dir/comment-semicolon.conf" || return 1
  expect_rc 1 comment-semicolon "$dir/comment-semicolon.conf"

  [[ -z "$report" ]] || { printf '%s\n' "$report"; return 1; }
)
if output="$(dropin_parser_case 2>&1)"; then
  pass "dropin_enables_autologin handles missing, unreadable, whitespace, reset, no-user, commented, and no-newline drop-ins"
else
  fail "dropin_enables_autologin boundary cases:$output"
fi

# Case 12: enable-autologin.sh requires exactly one argument
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh requires exactly one argument (unshare -r unavailable)"
else
  rm -rf "$autologin_dir"
  set +e
  output_zero="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" 2>&1)"
  status_zero=$?
  output_two="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" extra 2>&1)"
  status_two=$?
  set -e
  if [[ $status_zero -ne 0 && "$output_zero" == *"Give one user name"* && $status_two -ne 0 && "$output_two" == *"Give one user name"* && ! -e "$autologin_dir/lightxdm-autologin.conf" ]]; then
    pass "enable-autologin.sh requires exactly one argument"
  else
    fail "enable-autologin.sh argument count (status_zero=$status_zero, out_zero=$output_zero, status_two=$status_two, out_two=$output_two)"
  fi
fi

# Case 12b: no argument is refused before any root check
set +e
output="$(bash "$REPO_ROOT/enable-autologin.sh" 2>&1)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == "=> Give one user name or an option. See $CMD_AUTOLOGIN --help" ]]; then
  pass "enable-autologin.sh checks its arguments before asking for root"
else
  fail "enable-autologin.sh no-argument usage as normal user (status=$status, output=$output)"
fi

# Case 12c: a mistyped option is named before any root check
set +e
output="$(bash "$REPO_ROOT/enable-autologin.sh" --disble 2>&1)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == "=> Unknown option: --disble. See $CMD_AUTOLOGIN --help" ]]; then
  pass "enable-autologin.sh names a rejected option before asking for root"
else
  fail "enable-autologin.sh --disble as normal user (status=$status, output=$output)"
fi

# Case 12d: a name systemd would expand in ExecStart is rejected before any root check
set +e
output="$(bash "$REPO_ROOT/enable-autologin.sh" 'bob%i' 2>&1)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == "=> Invalid username: 'bob%i'. See $CMD_AUTOLOGIN --help" ]]; then
  pass "enable-autologin.sh rejects a user name with systemd specifier characters"
else
  fail "enable-autologin.sh 'bob%i' as normal user (status=$status, output=$output)"
fi

# Case 13: enable-autologin.sh rejects dash-prefixed and unknown usernames
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh rejects dash-prefixed and unknown usernames (unshare -r unavailable)"
else
  for bad_user in -u --bad-flag nonexistent_autologin_user_99999; do
    expected_msg="does not exist"
    if [[ "$bad_user" == -* ]]; then
      expected_msg="Unknown option: $bad_user"
    fi
    rm -rf "$autologin_dir"
    : >"$STUB_LOG"
    set +e
    output="$(PATH="$status_getent_bin:$PATH" STUB_AUTOLOGIN_GETENT=missing OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$bad_user" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -ne 0 && "$output" == *"$expected_msg"* && ! -e "$autologin_dir/lightxdm-autologin.conf" && -z "$log_content" ]]; then
      pass "enable-autologin.sh rejects invalid user '$bad_user'"
    else
      fail "enable-autologin.sh should reject '$bad_user' (status=$status, output=$output, log=$log_content)"
    fi
  done
fi

# Case 14: enable-autologin.sh rejects root (UID 0) and nologin/false shell accounts
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh rejects root and nologin/false accounts (unshare -r unavailable)"
else
  rm -rf "$autologin_dir"
  : >"$STUB_LOG"
  set +e
  output="$(PATH="$status_getent_bin:$PATH" STUB_AUTOLOGIN_GETENT=uid0 OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" root 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -ne 0 && "$output" == *"Refusing to enable autologin for root"* && ! -e "$autologin_dir/lightxdm-autologin.conf" && -z "$log_content" ]]; then
    pass "enable-autologin.sh rejects disallowed account 'root'"
  else
    fail "enable-autologin.sh should reject 'root' (status=$status, output=$output, log=$log_content)"
  fi

  nologin_user="nologinuser"
  rm -rf "$autologin_dir"
  : >"$STUB_LOG"
  set +e
  output="$(PATH="$status_getent_bin:$PATH" STUB_AUTOLOGIN_GETENT=nologin OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$nologin_user" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -ne 0 && "$output" == *"non-interactive shell"* && ! -e "$autologin_dir/lightxdm-autologin.conf" && -z "$log_content" ]]; then
    pass "enable-autologin.sh rejects disallowed account '$nologin_user'"
  else
    fail "enable-autologin.sh should reject '$nologin_user' (status=$status, output=$output, log=$log_content)"
  fi
fi

# Case 15: enable-autologin.sh writes lightxdm-autologin.conf with literal $TERM for valid user
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh writes literal \$TERM for $real_test_user (unshare -r unavailable)"
else
  rm -rf "$autologin_dir"
  : >"$STUB_LOG"
  set +e
  output="$(umask 077; OVERRIDE_DIR="$autologin_dir" TERM="xterm-kitty" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  expected_exec="ExecStart=-/usr/bin/agetty --autologin $real_test_user --noclear %I \$TERM"
  if [[ $status -eq 0 && -f "$autologin_dir/lightxdm-autologin.conf" && ! -e "$autologin_dir/override.conf" ]] &&
    [[ "$(stat -c '%a' "$autologin_dir")" == 755 && "$(stat -c '%a' "$autologin_dir/lightxdm-autologin.conf")" == 644 ]] &&
    grep -Fqx -- "[Service]" "$autologin_dir/lightxdm-autologin.conf" &&
    grep -Fqx -- "ExecStart=" "$autologin_dir/lightxdm-autologin.conf" &&
    grep -Fqx -- "$expected_exec" "$autologin_dir/lightxdm-autologin.conf" &&
    ! grep -Fq -- "xterm-kitty" "$autologin_dir/lightxdm-autologin.conf" &&
    [[ "$log_content" == *"systemctl daemon-reload"* ]]; then
    pass "enable-autologin.sh creates a 0755 directory and a 0644 drop-in with literal \$TERM for $real_test_user"
  else
    override_content=""
    if [[ -f "$autologin_dir/lightxdm-autologin.conf" ]]; then
      override_content="$(cat "$autologin_dir/lightxdm-autologin.conf")"
    fi
    fail "enable-autologin.sh valid user (status=$status, output=$output, content=$override_content, log=$log_content)"
  fi
fi

# Case 15a: the drop-in is a readable regular file even under a strict umask or a symlink at its path
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh writes a readable regular drop-in (unshare -r unavailable)"
else
  perm_dir="$TMP_DIR/autologin_perm"
  mkdir -p "$perm_dir/getty.d"
  perm_target="$perm_dir/elsewhere.conf"
  : >"$perm_target"
  ln -s "$perm_target" "$perm_dir/getty.d/lightxdm-autologin.conf"
  chmod 700 "$perm_dir/getty.d"
  set +e
  output="$(umask 077; env OVERRIDE_DIR="$perm_dir/getty.d" LOGIN_FILE="$perm_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" 2>&1)"
  status=$?
  set -e
  perm_dropin="$perm_dir/getty.d/lightxdm-autologin.conf"
  if [[ $status -eq 0 && -f "$perm_dropin" && ! -L "$perm_dropin" && ! -s "$perm_target" ]] &&
    [[ "$(stat -c '%a' "$perm_dropin")" == 644 && "$(stat -c '%a' "$perm_dir/getty.d")" == 700 ]] &&
    grep -q -- "--autologin $real_test_user" "$perm_dropin"; then
    pass "enable-autologin.sh preserves a 0700 directory and replaces a symlinked drop-in with a 0644 regular file under umask 077"
  else
    fail "enable-autologin.sh drop-in mode/symlink (status=$status, dir_mode=$(stat -c '%a' "$perm_dir/getty.d"), mode=$(stat -c '%a' "$perm_dropin" 2>/dev/null), link=$([[ -L "$perm_dropin" ]] && echo yes || echo no), output=$output)"
  fi
fi

# --status skips an unreadable drop-in with a note instead of failing
unread_dir="$TMP_DIR/autologin_unreadable"
mkdir -p "$unread_dir/getty.d"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I $TERM\n' >"$unread_dir/getty.d/lightxdm-autologin.conf"
chmod 000 "$unread_dir/getty.d/lightxdm-autologin.conf"
set +e
output="$(env OVERRIDE_DIR="$unread_dir/getty.d" LOGIN_FILE="$unread_dir/login" bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
status=$?
set -e
chmod 644 "$unread_dir/getty.d/lightxdm-autologin.conf"
if [[ $EUID -eq 0 ]]; then
  skip "enable-autologin.sh --status with an unreadable drop-in (running as root)"
elif [[ $status -eq 0 && "$output" == *"cannot read $unread_dir/getty.d/lightxdm-autologin.conf"* && "$output" != *"Permission denied"* ]] &&
  [[ $(printf '%s\n' "$output" | grep -Fc "Note: cannot read $unread_dir/getty.d/lightxdm-autologin.conf;") -eq 1 ]]; then
  pass "enable-autologin.sh --status notes an unreadable drop-in and exits 0"
else
  fail "enable-autologin.sh --status unreadable drop-in (status=$status, output=$output)"
fi

# --status notes an unreadable foreign drop-in while reporting the readable one
printf '[Service]\nExecStart=/usr/bin/agetty tty1\n' >"$unread_dir/getty.d/zz-local.conf"
chmod 000 "$unread_dir/getty.d/zz-local.conf"
set +e
output="$(env OVERRIDE_DIR="$unread_dir/getty.d" LOGIN_FILE="$unread_dir/login" bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
status=$?
set -e
chmod 644 "$unread_dir/getty.d/zz-local.conf"
if [[ $EUID -eq 0 ]]; then
  skip "enable-autologin.sh --status with an unreadable foreign drop-in (running as root)"
elif [[ $status -eq 0 && "$output" == *"enabled for someone"* && "$output" == *"cannot read $unread_dir/getty.d/zz-local.conf"* ]] &&
  [[ $(printf '%s\n' "$output" | grep -Fc "Note: cannot read $unread_dir/getty.d/zz-local.conf;") -eq 1 ]]; then
  pass "enable-autologin.sh --status notes an unreadable foreign drop-in once"
else
  fail "enable-autologin.sh --status unreadable foreign drop-in (status=$status, output=$output)"
fi

# --status notes an unreadable drop-in directory instead of silently reporting disabled
chmod 700 "$unread_dir/getty.d"
chmod 000 "$unread_dir/getty.d"
set +e
output="$(env OVERRIDE_DIR="$unread_dir/getty.d" LOGIN_FILE="$unread_dir/login" bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
status=$?
set -e
chmod 755 "$unread_dir/getty.d"
if [[ $EUID -eq 0 ]]; then
  skip "enable-autologin.sh --status with an unreadable drop-in directory (running as root)"
elif [[ $status -eq 0 && "$output" == *"cannot read $unread_dir/getty.d;"* ]]; then
  pass "enable-autologin.sh --status notes an unreadable drop-in directory"
else
  fail "enable-autologin.sh --status unreadable drop-in directory (status=$status, output=$output)"
fi

# enable-autologin.sh --status --json emits structured JSON cleanly without sudo or stderr leaks
auto_json_dir="$TMP_DIR/autologin_json"
rm -rf "$auto_json_dir"
mkdir -p "$auto_json_dir/getty.d" "$auto_json_dir/weird \"dir"
auto_json_report=""

auto_help_out="$(bash "$REPO_ROOT/enable-autologin.sh" --help 2>&1)"
if [[ "$auto_help_out" != *"--status [--json]"* || "$auto_help_out" != *"--json"* ]]; then
  auto_json_report+=" [missing --json in --help]"
fi

# 1) Disabled across --status --json and --json --status, both missing OVERRIDE_DIR and readable keyring LOGIN_FILE
printf '#%s\nauth optional pam_gnome_keyring.so\n' 'PAM-1.0' >"$auto_json_dir/login_keyring"
printf '# PAM login\n' >"$auto_json_dir/login_plain"
for auto_js_flags in "--status --json" "--json --status"; do
  read -r -a auto_js_argv <<<"$auto_js_flags"
  : >"$STUB_LOG"
  set +e
  auto_js_out="$(env OVERRIDE_DIR="$auto_json_dir/missing.d" LOGIN_FILE="$auto_json_dir/login_keyring" \
    bash "$REPO_ROOT/enable-autologin.sh" "${auto_js_argv[@]}" 2>"$auto_json_dir/err")"
  auto_js_rc=$?
  set -e
  if [[ $auto_js_rc -ne 0 || -s "$auto_json_dir/err" || -s "$STUB_LOG" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d == {
    "mode": "autologin-status",
    "state": "disabled",
    "user": None,
    "file": None,
    "preset_user": None,
    "override_dir": sys.argv[2],
    "login_file": sys.argv[3],
    "keyring_configured": True,
    "dropin_files": [],
    "warnings": [],
    "notes": [],
}, d
' "$auto_js_out" "$auto_json_dir/missing.d" "$auto_json_dir/login_keyring"; then
    auto_json_report+=" [disabled-keyring '$auto_js_flags': rc=$auto_js_rc err=$(cat "$auto_json_dir/err") out=$auto_js_out]"
  fi
done

# 2) Enabled with foreign autologin, later ExecStart= override, PAM keyring warning, and special characters in path
cat >"$auto_json_dir/getty.d/00-foreign.conf" <<'EOF'
[Service]
ExecStart=/usr/bin/agetty --autologin foreignuser tty1
EOF
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin=eq_user --noclear %%I $TERM\n' >"$auto_json_dir/getty.d/lightxdm-autologin.conf"
cat >"$auto_json_dir/getty.d/zz-later.conf" <<'EOF'
[Service]
ExecStart=/usr/bin/agetty tty1
EOF
set +e
auto_en_out="$(env PATH="$status_getent_bin:$PATH" OVERRIDE_DIR="$auto_json_dir/getty.d" LOGIN_FILE="$auto_json_dir/login_keyring" \
  bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/err")"
auto_en_rc=$?
auto_bin_out="$(cd / && env PATH="$status_getent_bin:$PATH" LIGHTXDM_DIR="$REPO_ROOT" OVERRIDE_DIR="$auto_json_dir/getty.d" LOGIN_FILE="$auto_json_dir/login_plain" \
  "$REPO_ROOT/bin/lightxdm-autologin" --status --json 2>"$auto_json_dir/bin.err")"
auto_bin_rc=$?
set -e
if [[ $auto_en_rc -ne 0 || -s "$auto_json_dir/err" ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
gd = sys.argv[2]
assert d["mode"] == "autologin-status", d
assert d["state"] == "enabled", d
assert d["user"] == "eq_user", d
assert d["file"] == f"{gd}/lightxdm-autologin.conf", d
assert d["keyring_configured"] is True, d
assert d["dropin_files"] == [f"{gd}/00-foreign.conf", f"{gd}/lightxdm-autologin.conf", f"{gd}/zz-later.conf"], d
assert any("00-foreign.conf still enables autologin." in w for w in d["warnings"]), d
assert any("zz-later.conf overrides autologin" in w for w in d["warnings"]), d
assert any("PAM keyring unlock is configured" in w for w in d["warnings"]), d
assert not any("autologin account" in w for w in d["warnings"]), d
assert d["notes"] == [], d
' "$auto_en_out" "$auto_json_dir/getty.d"; then
  auto_json_report+=" [enabled-warnings: rc=$auto_en_rc err=$(cat "$auto_json_dir/err") out=$auto_en_out]"
fi
if [[ $auto_bin_rc -ne 0 || -s "$auto_json_dir/bin.err" ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["state"] == "enabled" and d["user"] == "eq_user" and d["keyring_configured"] is False, d
' "$auto_bin_out"; then
  auto_json_report+=" [bin-launcher: rc=$auto_bin_rc err=$(cat "$auto_json_dir/bin.err") out=$auto_bin_out]"
fi

# Special characters in OVERRIDE_DIR / LOGIN_FILE paths escape cleanly
cat >"$auto_json_dir/weird \"dir/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=-/usr/bin/agetty -a short_user tty1
EOF
auto_weird_out="$(env PATH="$status_getent_bin:$PATH" OVERRIDE_DIR="$auto_json_dir/weird \"dir" LOGIN_FILE="$auto_json_dir/login_plain" \
  bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/weird.err")"
if [[ -s "$auto_json_dir/weird.err" ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["state"] == "enabled" and d["user"] == "short_user" and d["override_dir"] == sys.argv[2], d
assert d["warnings"] == [] and d["notes"] == [], d
' "$auto_weird_out" "$auto_json_dir/weird \"dir"; then
  auto_json_report+=" [weird-path: err=$(cat "$auto_json_dir/weird.err") out=$auto_weird_out]"
fi

# 2b) Account recheck in --status --json: missing (rc 2), renamed, nologin, uid 0 warn; rc 3 adds a Note only
mkdir -p "$auto_json_dir/account.d" "$auto_json_dir/preset.d"
cat >"$auto_json_dir/preset.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --skip-login -o '-- checkuser' --noclear %I $TERM
EOF
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin checkuser --noclear %%I $TERM\n' >"$auto_json_dir/account.d/lightxdm-autologin.conf"
for auto_acct_spec in \
  "valid|none|" \
  "missing|warn|Warning: autologin account 'checkuser' does not exist; TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable" \
  "renamed|warn|Warning: autologin account 'checkuser' does not match passwd entry 'renamed_other'; TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable" \
  "nologin|warn|Warning: autologin account 'checkuser' has non-interactive shell '/usr/bin/nologin'; TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable" \
  "uid0|warn|Warning: autologin account 'checkuser' is root (UID 0); TTY1 cannot log in — disable with: $CMD_AUTOLOGIN --disable" \
  "rc3|note|Note: could not verify autologin account 'checkuser' (getent exited 3)."; do
  IFS='|' read -r auto_acct_mode auto_acct_kind auto_acct_msg <<<"$auto_acct_spec"
  set +e
  auto_acct_out="$(env PATH="$status_getent_bin:$PATH" STUB_AUTOLOGIN_GETENT="$auto_acct_mode" \
    OVERRIDE_DIR="$auto_json_dir/account.d" LOGIN_FILE="$auto_json_dir/login_plain" \
    bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/acct.err")"
  auto_acct_rc=$?
  set -e
  if [[ $auto_acct_rc -ne 0 || -s "$auto_json_dir/acct.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
kind, msg = sys.argv[2], sys.argv[3]
assert d["mode"] == "autologin-status", d
assert d["state"] == "enabled" and d["user"] == "checkuser", d
if kind == "none":
    assert d["warnings"] == [] and d["notes"] == [], d
elif kind == "warn":
    assert d["warnings"] == [msg] and d["notes"] == [], d
elif kind == "note":
    assert d["warnings"] == [] and d["notes"] == [msg], d
else:
    raise AssertionError(f"unexpected kind: {kind}")
' "$auto_acct_out" "$auto_acct_kind" "$auto_acct_msg"; then
    auto_json_report+=" [account-$auto_acct_mode: rc=$auto_acct_rc err=$(cat "$auto_json_dir/acct.err") out=$auto_acct_out]"
  fi

  preset_msg="${auto_acct_msg/autologin account/preset user}"
  if [[ "$auto_acct_kind" == warn ]]; then
    preset_msg="${preset_msg%%;*}, so TTY1 cannot log it in; repair the account or switch the preset user on again with: $CMD_AUTOLOGIN --preset-user <username>"
  fi
  for preset_script in enable-autologin.sh install.sh; do
    preset_cmd=(env PATH="$status_getent_bin:$PATH" STUB_AUTOLOGIN_GETENT="$auto_acct_mode"
      OVERRIDE_DIR="$auto_json_dir/preset.d" AUTOLOGIN_DROPIN_DIR="$auto_json_dir/preset.d"
      LOGIN_FILE="$auto_json_dir/login_plain" bash "$REPO_ROOT/$preset_script" --status)
    if preset_out="$("${preset_cmd[@]}" 2>&1)" && preset_json="$("${preset_cmd[@]}" --json)" &&
      [[ "$preset_out" == *"preset user checkuser ("*"$preset_msg"* ]] &&
      python3 -B - "$preset_json" "$auto_acct_kind" "$preset_msg" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
auto = d.get("autologin", d)
assert auto["state"] == "disabled" and auto["user"] is None and auto["preset_user"] == "checkuser", auto
assert auto["warnings"] == ([sys.argv[3]] if sys.argv[2] == "warn" else []), auto
assert auto["notes"] == ([sys.argv[3]] if sys.argv[2] == "note" else []), auto
PY
    then
      pass "$preset_script --status checks the preset user in text and JSON ($auto_acct_mode)"
    else
      fail "$preset_script --status preset user ($auto_acct_mode, out=$preset_out, json=${preset_json:-})"
    fi
  done
done

# 3) Unreadable OVERRIDE_DIR, drop-in, and unsearchable LOGIN_FILE -> unknown-needs-root / null keyring, empty stderr
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$auto_json_dir/priv_pamd" "$auto_json_dir/priv_dropin"
  printf '#%s\nauth optional pam_gnome_keyring.so\n' 'PAM-1.0' >"$auto_json_dir/priv_pamd/login"
  # shellcheck disable=SC2016
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I $TERM\n' >"$auto_json_dir/priv_dropin/lightxdm-autologin.conf"
  chmod 000 "$auto_json_dir/priv_dropin/lightxdm-autologin.conf" "$auto_json_dir/priv_pamd"

  set +e
  unr_dropin_json="$(env PATH="$status_getent_bin:$PATH" OVERRIDE_DIR="$auto_json_dir/priv_dropin" LOGIN_FILE="$auto_json_dir/priv_pamd/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/unr1.err")"
  unr_dropin_rc=$?
  chmod 000 "$auto_json_dir/priv_dropin"
  unr_dir_json="$(env PATH="$status_getent_bin:$PATH" OVERRIDE_DIR="$auto_json_dir/priv_dropin" LOGIN_FILE="$auto_json_dir/priv_pamd/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/unr2.err")"
  unr_dir_rc=$?
  chmod 755 "$auto_json_dir/priv_dropin"
  chmod 644 "$auto_json_dir/priv_dropin/lightxdm-autologin.conf"
  unr_login_json="$(env PATH="$status_getent_bin:$PATH" OVERRIDE_DIR="$auto_json_dir/priv_dropin" LOGIN_FILE="$auto_json_dir/priv_pamd/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/unr3.err")"
  unr_login_rc=$?
  set -e
  chmod 755 "$auto_json_dir/priv_pamd"

  if [[ $unr_dropin_rc -ne 0 || -s "$auto_json_dir/unr1.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["state"] == "unknown-needs-root", d
assert d["user"] is None and d["file"] is None, d
assert d["keyring_configured"] is None, d
assert any("lightxdm-autologin.conf" in n for n in d["notes"]), d
' "$unr_dropin_json"; then
    auto_json_report+=" [unr-dropin: rc=$unr_dropin_rc err=$(cat "$auto_json_dir/unr1.err") out=$unr_dropin_json]"
  fi
  if [[ $unr_dir_rc -ne 0 || -s "$auto_json_dir/unr2.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["state"] == "unknown-needs-root", d
assert any("cannot read " in n and sys.argv[2] in n for n in d["notes"]), d
' "$unr_dir_json" "$auto_json_dir/priv_dropin"; then
    auto_json_report+=" [unr-dir: rc=$unr_dir_rc err=$(cat "$auto_json_dir/unr2.err") out=$unr_dir_json]"
  fi
  if [[ $unr_login_rc -ne 0 || -s "$auto_json_dir/unr3.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["state"] == "enabled" and d["user"] == "someone", d
assert d["keyring_configured"] is None, d
assert any("cannot read " in n and sys.argv[2] in n for n in d["notes"]), d
' "$unr_login_json" "$auto_json_dir/priv_pamd/login"; then
    auto_json_report+=" [unr-login: rc=$unr_login_rc err=$(cat "$auto_json_dir/unr3.err") out=$unr_login_json]"
  fi
fi

# 4) Reject invalid --json combinations cleanly before root checks
for bad_auto_js in "--json" "--disable --json" "testuser --json" "--json testuser" "--status --json --extra" \
  "--json --json" "--bogus --help"; do
  read -r -a bad_auto_argv <<<"$bad_auto_js"
  set +e
  bad_auto_out="$(env OVERRIDE_DIR="$auto_json_dir/missing.d" bash "$REPO_ROOT/enable-autologin.sh" "${bad_auto_argv[@]}" 2>&1)"
  bad_auto_rc=$?
  set -e
  if [[ $bad_auto_rc -ne 1 || "$bad_auto_out" != "=> "*". See $CMD_AUTOLOGIN --help" || "$bad_auto_out" == *$'\n'* ]]; then
    auto_json_report+=" [bad combo '$bad_auto_js': rc=$bad_auto_rc out=$bad_auto_out]"
  fi
done
# --help wins at every position, and a repeated option counts once: "<arguments>|<the same as>"
for bad_auto_js in "--status --help|--help" "--help --status|--help" "--json -h|--help" "--preset-user testuser --help|--help" \
  "--status --status|--status" "--json --status --json|--status --json" "--disable --require-password --disable|--disable"; do
  read -r -a bad_auto_argv <<<"${bad_auto_js%|*}"
  read -r -a same_auto_argv <<<"${bad_auto_js#*|}"
  set +e
  bad_auto_out="$(env OVERRIDE_DIR="$auto_json_dir/missing.d" bash "$REPO_ROOT/enable-autologin.sh" "${bad_auto_argv[@]}" 2>&1; echo "rc=$?")"
  same_auto_out="$(env OVERRIDE_DIR="$auto_json_dir/missing.d" bash "$REPO_ROOT/enable-autologin.sh" "${same_auto_argv[@]}" 2>&1; echo "rc=$?")"
  set -e
  [[ "$bad_auto_out" == "$same_auto_out" && "$bad_auto_out" != *" --help"$'\n'"rc=1" ]] ||
    auto_json_report+=" [$bad_auto_js: out=$bad_auto_out]"
done

if [[ -z "$auto_json_report" ]]; then
  pass "enable-autologin.sh --status --json emits valid JSON with unknown-needs-root and empty stderr"
else
  fail "enable-autologin.sh --status --json:$auto_json_report"
fi

# Case 15b: before the first boot only a later drop-in with an active ExecStart setting stops autologin
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh stops at a later ExecStart drop-in before the first boot (unshare -r unavailable)"
else
  warning_dir="$TMP_DIR/autologin_warning"
  mkdir -p "$warning_dir"
  printf '[Service]\nExecStart=/usr/bin/agetty tty1\n' >"$warning_dir/00-earlier.conf"
  for override_setting in '# ExecStart=/usr/bin/agetty tty1' '  ExecStart = /usr/bin/agetty tty1'; do
    printf '[Service]\nTTYVTDisallocate=no\n%s\n' "$override_setting" >"$warning_dir/override.conf"
    set +e
    output="$(env OVERRIDE_DIR="$warning_dir" LOGIN_FILE="$warning_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" 2>&1)"
    status=$?
    set -e
    if [[ "$override_setting" == '#'* ]]; then
      if [[ $status -eq 0 && "$output" != *"Warning:"* ]]; then
        pass "enable-autologin.sh accepts earlier or commented ExecStart settings before the first boot"
      else
        fail "enable-autologin.sh unexpected override warning (status=$status, output=$output)"
      fi
    elif [[ $status -eq 1 && "$output" == *"Error: Cannot verify TTY1 autologin for $real_test_user"*"$warning_dir/override.conf"* ]]; then
      pass "enable-autologin.sh stops before the first boot when a later drop-in overrides autologin"
    else
      fail "enable-autologin.sh with a later drop-in before the first boot (status=$status, output=$output)"
    fi
  done
fi

# Case 15c: standalone enable-autologin.sh verifies the loaded account when systemd is running,
# rolls back managed files on mismatch or manager failure, and describes disk writes when offline.
auto_live_case() (
  local root="$TMP_DIR/autologin_verify" bin="$TMP_DIR/autologin_verify/bin"
  local case_dir="" dropins="" log="" out="" rc=0 mode="" exec_cmd=""
  local owner_uid="$((EUID == 0 ? 1000 : EUID))"
  rm -rf "$root"
  mkdir -p "$bin" "$root/run"
  cat >"$bin/getent" <<EOF
#!/usr/bin/env bash
[[ "\$1" == passwd && "\$2" == test.user ]] || exit 2
printf 'test.user:x:%s:%s::%s:/bin/bash\n' "$owner_uid" "$owner_uid" "\$HOME"
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$AUTO_SYSCTL_LOG"
case "${1:-}" in
  is-enabled)
    echo enabled
    exit 0
    ;;
  daemon-reload)
    exit "${AUTO_RELOAD_RC:-0}"
    ;;
  show)
    if [[ -n "${AUTO_SHOW_RAW+x}" ]]; then
      printf '%s' "$AUTO_SHOW_RAW"
      exit "${AUTO_SHOW_RC:-0}"
    fi
    printf 'LoadState=%s\nFragmentPath=%s/getty@.service\nDropInPaths=%s\n' \
      "${AUTO_LOAD_STATE:-loaded}" "$SYSTEMD_RUN_DIR" "${AUTO_DROPINS:-}"
    if [[ -n "${AUTO_EXEC:-}" ]]; then
      printf 'ExecStart={ path=%s ; argv[]=%s ; ignore_errors=yes ; start_time=[n/a] ; stop_time=[n/a] ; pid=0 ; code=(null) ; status=0/0 }\n' \
        "${AUTO_EXEC%% *}" "$AUTO_EXEC"
    else
      echo 'ExecStart='
    fi
    exit "${AUTO_SHOW_RC:-0}"
    ;;
  cat)
    [[ -n "${AUTO_CAT:-}" && -f "$AUTO_CAT" ]] && cat -- "$AUTO_CAT"
    exit 0
    ;;
esac
exit 1
EOF
  chmod +x "$bin/getent" "$bin/systemctl"

  for mode in match-standard match-short match-login-opts fail-password fail-dot-user fail-unreadable offline fail-offline; do
    case_dir="$root/$mode"
    dropins="$case_dir/getty.d"
    log="$case_dir/systemctl.log"
    mkdir -p "$case_dir"
    : >"$log"
    printf '#%%PAM-1.0\n' >"$case_dir/login"
    if [[ "$mode" != fail-dot-user ]]; then
      mkdir -p "$dropins"
      # shellcheck disable=SC2016  # systemd expands $TERM.
      printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin legacy --noclear %I $TERM' >"$dropins/override.conf"
    fi
    if [[ "$mode" == fail-password ]]; then
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin olduser tty1\n' >"$dropins/lightxdm-autologin.conf"
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --noreset --noclear - linux\n' >"$dropins/zz-password.conf"
      {
        printf '# %s\n' "$dropins/zz-password.conf"
        cat -- "$dropins/zz-password.conf"
      } >"$case_dir/getty.cat"
    elif [[ "$mode" == fail-offline ]]; then
      printf '[Service]\nExecStart=/usr/bin/agetty tty1\n' >"$dropins/zz-later.conf"
    fi
    if [[ -d "$dropins" ]]; then
      cp -a -- "$dropins" "$case_dir/getty.before"
    fi
    rc=0
    case "$mode" in
      match-standard)
        # shellcheck disable=SC2016  # systemd expands $TERM.
        exec_cmd='/usr/bin/agetty --autologin test.user --noclear tty1 $TERM'
        out="$(env PATH="$bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$case_dir/login" SYSTEMD_RUN_DIR="$root/run" \
          AUTO_SYSCTL_LOG="$log" AUTO_EXEC="$exec_cmd" AUTO_DROPINS="$dropins/lightxdm-autologin.conf" \
          bash "$sim_autologin" test.user 2>&1)" || rc=$?
        [[ $rc -eq 0 && -f "$dropins/lightxdm-autologin.conf" && ! -e "$dropins/override.conf" &&
          "$out" == *"Autologin enabled for user test.user on tty1. Change will take effect at the next login or reboot."* ]] || { echo "$mode: rc=$rc out=$out"; return 1; }
        ;;
      match-short)
        # shellcheck disable=SC2016  # systemd expands $TERM.
        exec_cmd='/sbin/agetty -a test.user --noclear %I $TERM'
        out="$(env PATH="$bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$case_dir/login" SYSTEMD_RUN_DIR="$root/run" \
          AUTO_SYSCTL_LOG="$log" AUTO_EXEC="$exec_cmd" AUTO_DROPINS="$dropins/lightxdm-autologin.conf" \
          bash "$sim_autologin" test.user 2>&1)" || rc=$?
        [[ $rc -eq 0 && "$out" == *"Autologin enabled for user test.user on tty1."* ]] || { echo "$mode: rc=$rc out=$out"; return 1; }
        ;;
      match-login-opts)
        # shellcheck disable=SC2016  # systemd argv contains literal \u and ${TERM}.
        exec_cmd='/sbin/agetty -o -p -f -- \u --noclear --autologin=test.user - ${TERM}'
        out="$(env PATH="$bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$case_dir/login" SYSTEMD_RUN_DIR="$root/run" \
          AUTO_SYSCTL_LOG="$log" AUTO_EXEC="$exec_cmd" AUTO_DROPINS="$dropins/lightxdm-autologin.conf" \
          bash "$sim_autologin" test.user 2>&1)" || rc=$?
        [[ $rc -eq 0 && "$out" == *"Autologin enabled for user test.user on tty1."* ]] || { echo "$mode: rc=$rc out=$out"; return 1; }
        ;;
      fail-password)
        cp -- "$dropins/lightxdm-autologin.conf" "$case_dir/getty.before/lightxdm-autologin.conf.lightxdm-edited"
        out="$(env PATH="$bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$case_dir/login" SYSTEMD_RUN_DIR="$root/run" \
          AUTO_SYSCTL_LOG="$log" AUTO_EXEC='/usr/bin/agetty --noreset --noclear - linux' \
          AUTO_DROPINS="$dropins/zz-password.conf" AUTO_CAT="$case_dir/getty.cat" \
          bash "$sim_autologin" test.user 2>&1)" || rc=$?
        if ! { [[ $rc -ne 0 && "$out" == *"still requests a password instead of autologin for test.user"* &&
          "$out" == *"ExecStart is set in $dropins/zz-password.conf"* &&
          "$out" != *"Autologin enabled for"* &&
          "$(<"$log")" == *$'daemon-reload\nshow'*$'daemon-reload'* ]] &&
          diff -r --no-dereference -- "$case_dir/getty.before" "$dropins"; }; then
          echo "$mode: rc=$rc log=$(<"$log") out=$out"
          return 1
        fi
        ;;
      fail-dot-user)
        # Literal comparison must reject testXuser when the target user is test.user, and remove the created directory.
        # shellcheck disable=SC2016  # systemd expands $TERM.
        exec_cmd='/usr/bin/agetty --autologin testXuser --noclear tty1 $TERM'
        out="$(env PATH="$bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$case_dir/login" SYSTEMD_RUN_DIR="$root/run" \
          AUTO_SYSCTL_LOG="$log" AUTO_EXEC="$exec_cmd" \
          bash "$sim_autologin" test.user 2>&1)" || rc=$?
        if [[ $rc -eq 0 || -e "$dropins" ||
          "$out" != *"enables autologin for testXuser instead of test.user"* ||
          "$out" == *"Autologin enabled for"* ]]; then
          echo "$mode: rc=$rc out=$out"
          return 1
        fi
        ;;
      fail-unreadable)
        out="$(env PATH="$bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$case_dir/login" SYSTEMD_RUN_DIR="$root/run" \
          AUTO_SYSCTL_LOG="$log" AUTO_SHOW_RAW=$'Access denied\n' AUTO_SHOW_RC=1 \
          bash "$sim_autologin" test.user 2>&1)" || rc=$?
        if ! { [[ $rc -ne 0 && "$out" == *"Cannot verify TTY1 autologin for test.user because systemctl could not inspect getty@tty1.service"* &&
          "$out" != *"Autologin enabled for"* ]] &&
          diff -r --no-dereference -- "$case_dir/getty.before" "$dropins"; }; then
          echo "$mode: rc=$rc out=$out"
          return 1
        fi
        ;;
      offline | fail-offline)
        out="$(env PATH="$bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$case_dir/login" SYSTEMD_RUN_DIR="$case_dir/no-run" \
          AUTO_SYSCTL_LOG="$log" AUTO_RELOAD_RC=1 AUTO_SHOW_RC=1 \
          bash "$sim_autologin" test.user 2>&1)" || rc=$?
        if [[ "$mode" == offline ]]; then
          [[ $rc -eq 0 && -f "$dropins/lightxdm-autologin.conf" && ! -e "$dropins/override.conf" &&
            "$(cat "$log")" == $'is-enabled getty@tty1.service\ndaemon-reload' && "$out" == *"Autologin enabled for user test.user on tty1."* ]]
        else
          [[ $rc -ne 0 && "$out" == *"Cannot verify TTY1 autologin for test.user"*"$dropins/zz-later.conf"* ]] &&
            diff -r --no-dereference -- "$case_dir/getty.before" "$dropins"
        fi || { echo "$mode: rc=$rc log=$(cat "$log") out=$out"; return 1; }
        ;;
    esac
  done
)
if output="$(auto_live_case 2>&1)"; then
  pass "standalone enable-autologin.sh verifies the effective account with rollback, the loaded one and before the first boot that of the disk"
else
  fail "standalone enable-autologin.sh live/offline verification: $output"
fi

# Case 16: configure_pam creates LOGIN_FILE.lightxdm.bak once and preserves it across reruns
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
stock_login="$(cat "$LOGIN_FILE")"
for bad_backup in directory unreadable; do
  if [[ "$bad_backup" == directory ]]; then
    mkdir -- "${LOGIN_FILE}.lightxdm.bak"
  elif [[ $EUID -eq 0 ]]; then
    skip "configure_pam rejects an unreadable PAM backup (running as root)"
    continue
  else
    # The suite's sudo stub runs as the fixture owner, so even sudo cannot read this backup.
    cp -- "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
    chmod 000 -- "${LOGIN_FILE}.lightxdm.bak"
  fi
  status=0
  output="$(configure_pam plasma 2>&1)" || status=$?
  if [[ $status -ne 0 && "$output" == *"${LOGIN_FILE}.lightxdm.bak"* && -e "${LOGIN_FILE}.lightxdm.bak" ]] &&
    cmp -s -- "$LOGIN_FILE" <(printf '%s\n' "$stock_login"); then
    pass "configure_pam leaves LOGIN_FILE intact on backup validation failure ($bad_backup)"
  else
    fail "configure_pam backup validation ($bad_backup, status=$status, output=$output)"
  fi
  if [[ "$bad_backup" == directory ]]; then
    rmdir -- "${LOGIN_FILE}.lightxdm.bak"
  else
    rm -f -- "${LOGIN_FILE}.lightxdm.bak"
  fi
  write_stock_login
done

# Another writer can publish a backup between the existence check and the rename.
pam_race_bin="$TMP_DIR/pam_race_bin"
mkdir -p "$pam_race_bin"
cat >"$pam_race_bin/mv" <<'EOF'
#!/usr/bin/env bash
if [[ "${!#}" == "$LOGIN_FILE.lightxdm.bak" ]]; then
  printf '# earlier login\n' >"${!#}"
fi
exec /usr/bin/mv "$@"
EOF
chmod +x "$pam_race_bin/mv"
status=0
output="$(PATH="$pam_race_bin:$PATH" configure_pam plasma 2>&1)" || status=$?
if [[ $status -ne 0 ]] && cmp -s "$LOGIN_FILE.lightxdm.bak" - <<<"# earlier login" &&
  cmp -s "$LOGIN_FILE" - <<<"$stock_login"; then
  pass "configure_pam keeps a competing backup and leaves login unchanged"
else
  fail "configure_pam competing backup (status=$status, output=$output)"
fi
rm -f -- "$LOGIN_FILE.lightxdm.bak"
write_stock_login
configure_pam "plasma" 2>/dev/null
configure_pam "plasma" 2>/dev/null
configure_pam "gnome" 2>/dev/null
backup_content=""
if [[ -f "${LOGIN_FILE}.lightxdm.bak" ]]; then
  backup_content="$(cat "${LOGIN_FILE}.lightxdm.bak")"
fi
if [[ -f "${LOGIN_FILE}.lightxdm.bak" && "$backup_content" == "$stock_login" ]] &&
  ! grep -q 'pam_kwallet5\.so' "$LOGIN_FILE" &&
  grep -q 'pam_gnome_keyring\.so' "$LOGIN_FILE" &&
  ! compgen -G "${LOGIN_FILE}.lightxde.bak*" >/dev/null; then
  pass "configure_pam creates login.lightxdm.bak once and keeps pristine backup on reruns"
else
  fail "configure_pam backup-once (backup=$backup_content)"
fi

# Case 16b: configure_pam refuses an empty LOGIN_FILE (a failed rewrite leaves one), since the optional
# keyring lines alone deny every TTY login, and points at the backup only when it is a regular non-symlink file
cp -p "$LOGIN_FILE" "$TMP_DIR/case16b_login"
cp -p "${LOGIN_FILE}.lightxdm.bak" "$TMP_DIR/case16b_bak"
: >"$LOGIN_FILE"
set +e
output="$(configure_pam "xfce" 2>&1)"
status=$?
preview_output="$(configure_pam "xfce" 1 2>&1)"
preview_status=$?
set -e
if [[ $status -eq 1 && ! -s "$LOGIN_FILE" && "$output" == *"ERROR: $LOGIN_FILE is empty; lightXDM will not add lines to it."* &&
  "$output" == *"Restore it from the backup first: sudo cp ${LOGIN_FILE}.lightxdm.bak $LOGIN_FILE"* &&
  $preview_status -eq 0 && "$preview_output" == *"  empty (installation would stop)"* ]]; then
  pass "configure_pam refuses an empty login file and points at its backup"
else
  fail "configure_pam empty login file (status=$status, output=$output, preview=$preview_status:$preview_output, login=$(cat "$LOGIN_FILE"))"
fi
for case16b_bak in dir symlink; do
  rm -rf -- "${LOGIN_FILE}.lightxdm.bak"
  if [[ "$case16b_bak" == dir ]]; then
    mkdir -p -- "${LOGIN_FILE}.lightxdm.bak"
  else
    ln -s -- "$TMP_DIR/case16b_bak" "${LOGIN_FILE}.lightxdm.bak"
  fi
  set +e
  output="$(configure_pam "xfce" 2>&1)"
  status=$?
  preview_output="$(configure_pam "xfce" 1 2>&1)"
  preview_status=$?
  set -e
  if [[ $status -eq 1 && ! -s "$LOGIN_FILE" && "$output" == *"ERROR: $LOGIN_FILE is empty; lightXDM will not add lines to it."* &&
    "$output" != *"sudo cp"* &&
    $preview_status -eq 0 && "$preview_output" == *"  empty (installation would stop)"* ]]; then
    pass "configure_pam refuses an empty login file without naming a $case16b_bak backup"
  else
    fail "configure_pam empty login file ($case16b_bak backup, status=$status, output=$output, preview=$preview_status:$preview_output)"
  fi
done
rm -rf -- "${LOGIN_FILE}.lightxdm.bak"
cp -p "$TMP_DIR/case16b_bak" "${LOGIN_FILE}.lightxdm.bak"
cp -p "$TMP_DIR/case16b_login" "$LOGIN_FILE"

# Case 17: uninstall.sh exits 1 with a message when run without root
uninstall_dir="$TMP_DIR/uninstall"
rm -rf "$uninstall_dir"
mkdir -p "$uninstall_dir"
uninstall_home="$uninstall_dir/home"
mkdir -p "$uninstall_home"
uninstall_autologin="$uninstall_dir/lightxdm-autologin.conf"
uninstall_override="$uninstall_dir/override.conf"
uninstall_polkit="$uninstall_dir/49-nopasswd.rules"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$uninstall_autologin"
cp "$uninstall_autologin" "$uninstall_override"
echo "// rule" >"$uninstall_polkit"
: >"$STUB_LOG"
set +e
output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" bash "$REPO_ROOT/uninstall.sh" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"Please run as root"* && -f "${LOGIN_FILE}.lightxdm.bak" && -f "$uninstall_autologin" && -f "$uninstall_override" && -f "$uninstall_polkit" && -z "$log_content" ]]; then
  pass "uninstall.sh exits 1 with message when run without root"
else
  fail "uninstall.sh non-root check (status=$status, output=$output, log=$log_content)"
fi

# Case 18: install then uninstall restores LOGIN_FILE to pre-install content and removes backup, autologin drop-in, legacy override, and polkit rule
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh restores pre-install PAM login and removes backup, autologin drop-in, legacy override, and polkit rule (unshare -r unavailable)"
else
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  stock_login="$(cat "$LOGIN_FILE")"
  stock_login_hash="$(sha256sum < "$LOGIN_FILE")"
  configure_pam "plasma" 2>/dev/null
  configure_pam "gnome" 2>/dev/null
  cp "$POLKIT_RULE_SRC" "$uninstall_polkit"
  : >"$STUB_LOG"
  set +e
  output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  restored_login="$(cat "$LOGIN_FILE")"
  if [[ $status -eq 0 && "$(sha256sum < "$LOGIN_FILE")" == "$stock_login_hash" && ! -e "${LOGIN_FILE}.lightxdm.bak" && ! -e "$uninstall_autologin" && ! -e "$uninstall_override" && ! -e "$uninstall_polkit" && "$log_content" == *"systemctl daemon-reload"* ]]; then
    pass "uninstall.sh restores pre-install PAM login and removes backup, autologin drop-in, legacy override, and polkit rule"
  else
    fail "uninstall.sh restore (status=$status, output=$output, restored=$restored_login, log=$log_content)"
  fi
fi

# Case 18b: uninstall restores exact PAM bytes for unusual original file endings
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh restores PAM bytes with unusual endings (unshare -r unavailable)"
else
  # An empty original is refused (Case 16b), so it never gets a backup to restore.
  for pam_original in "$stock_login" "$stock_login"$'\n\n'; do
    printf '%s' "$pam_original" >"$LOGIN_FILE"
    original_hash="$(sha256sum < "$LOGIN_FILE")"
    configure_pam "gnome" 2>/dev/null
    set +e
    output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    if [[ $status -eq 0 && "$(sha256sum < "$LOGIN_FILE")" == "$original_hash" && ! -e "${LOGIN_FILE}.lightxdm.bak" ]]; then
      pass "uninstall.sh restores exact PAM bytes (original size=${#pam_original})"
    else
      fail "uninstall.sh PAM byte restoration (status=$status, output=$output)"
    fi
  done
fi

# Case 18c: later PAM edits survive, including near matches and a missing final newline
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh keeps later PAM edits and backup for review (unshare -r unavailable)"
else
  write_stock_login
  original_hash="$(sha256sum < "$LOGIN_FILE")"
  pam_edits='# auth       [default=ignore]   pam_kwallet5.so
auth       optional   pam_kwallet5.so custom_option
session    optional   pam_kwallet5.so force_run custom_option
auth       optional   pam_gnome_keyring.so custom_option
session    optional   pam_gnome_keyring.so auto_start custom_option
auth required pam_u2f.so'
  edited_hash="$( { cat "$LOGIN_FILE"; printf '%s' "$pam_edits"; } | sha256sum)"
  configure_pam "plasma" 2>/dev/null
  configure_pam "gnome" 2>/dev/null
  printf '%s' "$pam_edits" >>"$LOGIN_FILE"
  set +e
  dry_output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
  output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$(sha256sum < "$LOGIN_FILE")" == "$edited_hash" &&
    -f "${LOGIN_FILE}.lightxdm.bak" && "$(sha256sum < "${LOGIN_FILE}.lightxdm.bak")" == "$original_hash" &&
    "$output" == *"backup kept for review"* ]]; then
    pass "uninstall.sh removes only exact PAM lines, keeping later edits and backup for review"
  else
    fail "uninstall.sh PAM edit preservation (status=$status, output=$output)"
  fi
  # Both runs name the command that removes the kept backup; only then does the next install set up the login again.
  pam_review_bak="${LOGIN_FILE}.lightxdm.bak"
  printf -v pam_review_hint 'While %s exists, a new install leaves the shared login settings alone: compare it with %s, then remove it with: sudo rm -- %q' \
    "$pam_review_bak" "$LOGIN_FILE" "$pam_review_bak"
  pam_review_fresh() {
    # shellcheck disable=SC2016  # the bash -c body expands in the child shell
    env HOME="$uninstall_home" AUTOLOGIN_DROPIN_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" \
      bash -c 'source "$1/install.sh"; machine_login_is_fresh 0' _ "$REPO_ROOT"
  }
  cp -- "$pam_review_bak" "$TMP_DIR/pam_review_bak"
  kept_rc=0 fresh_rc=0 status=0
  pam_review_fresh || kept_rc=$?
  unshare -r rm -- "$pam_review_bak"
  pam_review_fresh || fresh_rc=$?
  again_output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)" || status=$?
  if [[ $'\n'"$output"$'\n' == *$'\n'"$pam_review_hint"$'\n'* && $'\n'"$dry_output"$'\n' == *$'\n'"$pam_review_hint"$'\n'* &&
    $kept_rc -eq 1 && $fresh_rc -eq 0 && $status -eq 0 && "$again_output" != *"a new install leaves"* ]]; then
    pass "uninstall.sh and its preview name the command that removes the kept backup, and a fresh install or uninstall works after it"
  else
    fail "uninstall.sh kept backup hint (kept=$kept_rc fresh=$fresh_rc status=$status, dry=$dry_output, output=$output, again=$again_output)"
  fi
  cp -- "$TMP_DIR/pam_review_bak" "$pam_review_bak"
  cp "${LOGIN_FILE}.lightxdm.bak" "$LOGIN_FILE"
  rm -f "${LOGIN_FILE}.lightxdm.bak"
fi

# Case 18d: no lightXDM lines left (removed by hand) but the file differs from the backup: say so, keep the backup
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh reports no lightXDM PAM lines to remove (unshare -r unavailable)"
else
  write_stock_login
  cp "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  printf 'auth required pam_u2f.so\n' >>"$LOGIN_FILE"
  edited_hash="$(sha256sum < "$LOGIN_FILE")"
  set +e
  dry_output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
  output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$(sha256sum < "$LOGIN_FILE")" == "$edited_hash" && -f "${LOGIN_FILE}.lightxdm.bak" &&
    "$dry_output" == *"No lightXDM PAM lines in $LOGIN_FILE to remove; backup would be kept for review"* &&
    "$dry_output" != *"Would remove 0"* &&
    "$output" == *"No lightXDM PAM lines in $LOGIN_FILE to remove; backup kept for review"* &&
    "$output" != *"Removed lightXDM PAM lines"* ]]; then
    pass "uninstall.sh reports no lightXDM PAM lines to remove and keeps the backup"
  else
    fail "uninstall.sh zero-line PAM report (status=$status, dry=$dry_output, output=$output)"
  fi
  cp "${LOGIN_FILE}.lightxdm.bak" "$LOGIN_FILE"
  rm -f "${LOGIN_FILE}.lightxdm.bak"
fi

# Case 19: uninstall.sh succeeds cleanly when backup, override, and polkit rule are absent
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh skips missing files cleanly (unshare -r unavailable)"
else
  : >"$STUB_LOG"
  set +e
  output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  restored_login="$(cat "$LOGIN_FILE")"
  if [[ $status -eq 0 && "$restored_login" == "$stock_login" && -z "$log_content" ]]; then
    pass "uninstall.sh skips missing files cleanly"
  else
    fail "uninstall.sh idempotent rerun (status=$status, output=$output, restored=$restored_login, log=$log_content)"
  fi
fi

# Case 19b: uninstall removes a marker-less rule byte-identical to the 2025 lightXDM version, keeps a foreign one
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes an older lightXDM Polkit rule (unshare -r unavailable)"
else
  cat >"$uninstall_polkit" <<'OLD_RULE'
// /etc/polkit-1/rules.d/49-nopasswd.rules for lightXDE
polkit.addRule(function(action, subject) {
  if (subject.isInGroup("wheel")) {
    if (action.id.match(/^org\.freedesktop\.udisks2\./) ||
        action.id.match(/^org\.freedesktop\.upower\./) ||
        action.id.match(/^org\.freedesktop\.login1\./)) {
      return polkit.Result.YES;
    }
  }
}); 
OLD_RULE
  if [[ "$(sha256sum < "$uninstall_polkit")" != "d7e2e00acab61ca5c7d081f86705d699fa81b4da85c6d4e8bdfc88cda1234fc2  -" ]]; then
    fail "older Polkit rule fixture bytes differ from 23dfd12"
  fi
  set +e
  output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Removing Polkit rule..."* && ! -e "$uninstall_polkit" ]]; then
    pass "uninstall.sh removes a marker-less Polkit rule byte-identical to an older lightXDM version"
  else
    fail "uninstall.sh older Polkit rule (status=$status, output=$output)"
  fi
  printf '// foreign polkit policy\n' >"$uninstall_polkit"
  set +e
  output="$(TARGET_HOME="$uninstall_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Keeping $uninstall_polkit"* && -f "$uninstall_polkit" ]]; then
    pass "uninstall.sh keeps a marker-less Polkit rule that matches no lightXDM version"
  else
    fail "uninstall.sh foreign Polkit rule (status=$status, output=$output)"
  fi
  rm -f "$uninstall_polkit"
fi

# Case 20: copy_dotfiles backs up pre-existing .bash_profile and .xinitrc once, and uninstall.sh restores them and removes gpg-agent files
temp_home="$TMP_DIR/home_with_dotfiles"
mkdir -p "$temp_home"
echo "# user original bash_profile" >"$temp_home/.bash_profile"
echo "# user original xinitrc" >"$temp_home/.xinitrc"
(
  export HOME="$temp_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "xfce" 2>/dev/null
  copy_dotfiles "plasma" 2>/dev/null
  copy_dotfiles "gnome" 2>/dev/null
)
bash_bak=""
xinit_bak=""
if [[ -f "$temp_home/.bash_profile.lightxdm.bak" ]]; then
  bash_bak="$(cat "$temp_home/.bash_profile.lightxdm.bak")"
fi
if [[ -f "$temp_home/.xinitrc.lightxdm.bak" ]]; then
  xinit_bak="$(cat "$temp_home/.xinitrc.lightxdm.bak")"
fi
if [[ "$bash_bak" == "# user original bash_profile" && "$xinit_bak" == "# user original xinitrc" ]] &&
  [[ -f "$temp_home/.gpg-agent-kwallet" && -f "$temp_home/.gpg-agent-gnome" ]] &&
  ! grep -Fq "# user original bash_profile" "$temp_home/.bash_profile"; then
  pass "copy_dotfiles backs up existing .bash_profile and .xinitrc once without overwriting on second install"
else
  fail "copy_dotfiles backup once (bash_bak=$bash_bak, xinit_bak=$xinit_bak)"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh restores .bash_profile and .xinitrc from backup and removes gpg-agent files (unshare -r unavailable)"
else
  set +e
  output="$(TARGET_HOME="$temp_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  restored_bash="$(cat "$temp_home/.bash_profile")"
  restored_xinit="$(cat "$temp_home/.xinitrc")"
  if [[ $status -eq 0 && "$restored_bash" == "# user original bash_profile" && "$restored_xinit" == "# user original xinitrc" ]] &&
    [[ ! -e "$temp_home/.bash_profile.lightxdm.bak" && ! -e "$temp_home/.xinitrc.lightxdm.bak" ]] &&
    [[ ! -e "$temp_home/.gpg-agent-kwallet" && ! -e "$temp_home/.gpg-agent-gnome" ]]; then
    pass "uninstall.sh restores .bash_profile and .xinitrc from backup and removes gpg-agent files"
  else
    fail "uninstall.sh dotfile restore (status=$status, output=$output, bash=$restored_bash, xinit=$restored_xinit)"
  fi
fi

# Case 20b: original profiles and post-install edits keep their metadata under a restrictive umask
metadata_home="$TMP_DIR/home_dotfile_metadata"
mkdir -p "$metadata_home"
(
  export HOME="$metadata_home"
  cd "$HOME"
  umask 077
  printf '# original profile\n\n' >original
  chmod 640 original
  touch -d @1000000000.123456789 original
  cp -p original .bash_profile
  ln -s ./missing-xinitrc .xinitrc
  copy_dotfiles xfce 2>/dev/null

  printf '# edited profile\n' >edited
  chmod 750 edited
  touch -d @1100000000.987654321 edited
  cp -p edited .bash_profile
  copy_dotfiles xfce 2>/dev/null
  TARGET_HOME="$HOME" bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles' _ "$REPO_ROOT" >/dev/null
)
if (
  cd "$metadata_home" &&
    cmp -s original .bash_profile && cmp -s edited .bash_profile.lightxdm-edited &&
    [[ "$(stat -c '%a %y' .bash_profile)" == "$(stat -c '%a %y' original)" &&
      "$(stat -c '%a %y' .bash_profile.lightxdm-edited)" == "$(stat -c '%a %y' edited)" &&
      "$(readlink .xinitrc)" == ./missing-xinitrc ]]
); then
  pass "restored profile and saved edit retain bytes, mode and mtime under umask 077, and the symlink retains its link text"
else
  fail "profile metadata or symlink text changed across install, reinstall and uninstall under umask 077"
fi

# Case 20c: a failed backup rename leaves both versions in place
restore_fail_home="$TMP_DIR/home_restore_fail"
mkdir -p "$restore_fail_home"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$restore_fail_home/.bash_profile"
printf '# original profile\n' >"$restore_fail_home/.bash_profile.lightxdm.bak"
# shellcheck disable=SC2016  # expand inside the child shell
restore_fail_script='
  source "$1/uninstall.sh"
  dest="$HOME/$2"
  mv() {
    if [[ "${!#}" == "$dest" ]]; then
      echo "mv: simulated rename failure at $dest" >&2
      return 1
    fi
    command mv "$@"
  }
  cleanup_home_dotfiles 0 --with-state
'
restore_fail_rc=0
restore_fail_out="$(HOME="$restore_fail_home" TARGET_HOME="$restore_fail_home" \
  bash -ec "$restore_fail_script" _ "$REPO_ROOT" .bash_profile 2>&1)" || restore_fail_rc=$?
if [[ $restore_fail_rc -eq 1 && "$restore_fail_out" == *"mv: simulated rename failure"* &&
  -f "$restore_fail_home/.bash_profile.lightxdm.bak" &&
  "$(<"$restore_fail_home/.bash_profile.lightxdm.bak")" == "# original profile" ]] &&
  cmp -s -- "$REPO_ROOT/dotfiles/.bash_profile" "$restore_fail_home/.bash_profile"; then
  pass "uninstall keeps the installed profile and its backup when the restore rename fails"
else
  fail "uninstall failed-rename preservation (status=$restore_fail_rc, files=$(ls -A "$restore_fail_home"), output=$restore_fail_out)"
fi

restore_state="$restore_fail_home/.local/state/lightxdm"
mkdir -p "$restore_state"
printf 'de=i3\n' >"$restore_state/install-choices"
printf '# edited profile\n' >"$restore_fail_home/.bash_profile"
restore_fail_rc=0
restore_fail_out="$(HOME="$restore_fail_home" TARGET_HOME="$restore_fail_home" \
  bash -ec "$restore_fail_script" _ "$REPO_ROOT" .bash_profile.lightxdm-edited 2>&1)" || restore_fail_rc=$?
if [[ $restore_fail_rc -eq 1 && "$restore_fail_out" == *"mv: simulated rename failure"* &&
  "$restore_fail_out" != *"Restoring $restore_fail_home/.bash_profile"* ]] &&
  cmp -s "$restore_fail_home/.bash_profile" - <<<"# edited profile" &&
  cmp -s "$restore_fail_home/.bash_profile.lightxdm.bak" - <<<"# original profile" &&
  cmp -s "$restore_state/install-choices" - <<<"de=i3"; then
  pass "uninstall keeps both profiles and state if saving the edited profile fails"
else
  fail "uninstall failed to save edited profile (status=$restore_fail_rc, output=$restore_fail_out)"
fi

# Case 21: uninstall.sh removes lightXDM dotfiles when no prior backup existed
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes installed dotfiles when no backup exists (unshare -r unavailable)"
else
  temp_home_fresh="$TMP_DIR/home_fresh"
  mkdir -p "$temp_home_fresh"
  (
    export HOME="$temp_home_fresh"
    export USER="${USER:-testuser}"
    copy_dotfiles "plasma" 2>/dev/null
  )
  set +e
  output="$(TARGET_HOME="$temp_home_fresh" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$temp_home_fresh/.bash_profile" && ! -e "$temp_home_fresh/.wayland-session" && ! -e "$temp_home_fresh/.xinitrc" && ! -e "$temp_home_fresh/.gpg-agent-kwallet" ]] &&
    [[ ! -e "$temp_home_fresh/.bash_profile.lightxdm-removed" && ! -e "$temp_home_fresh/.wayland-session.lightxdm-removed" && ! -e "$temp_home_fresh/.xinitrc.lightxdm-removed" ]]; then
    pass "uninstall.sh removes installed dotfiles when no backup exists"
  else
    fail "uninstall.sh fresh dotfile removal (status=$status, output=$output)"
  fi
fi

# Case 22: gpg-agent dotfiles respect SSH_AUTH_SOCK priority and never export GPG_TTY
cat >"$STUB_BIN/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB_LOG"
exit 0
EOF

cat >"$STUB_BIN/gpgconf" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--list-dirs" && "${2:-}" == "agent-ssh-socket" ]]; then
  printf '%s\n' "$XDG_RUNTIME_DIR/S.gpg-agent.ssh"
  exit "${STUB_GPGCONF_EXIT:-0}"
fi
EOF
chmod +x "$STUB_BIN/gpg-connect-agent" "$STUB_BIN/gpgconf"

run_gpg_session() {
  # shellcheck disable=SC2016  # Expand $1 in the child shell.
  env -u SSH_AUTH_SOCK -u SSH_AGENT_PID -u XDG_CURRENT_DESKTOP -u GPG_TTY -u GNUPGHOME HOME="$gpg_home" XDG_RUNTIME_DIR="$gpg_runtime" \
    ENVIRONMENT_D_GENERATOR=/nonexistent PATH="$STUB_BIN:$PATH" "$@" bash -c '
      source "$1"
      printf "%s|%s\n" "${SSH_AUTH_SOCK-<unset>}" "${GPG_TTY-<unset>}"
    ' _ "$REPO_ROOT/dotfiles/$gpg_dotfile"
}

# shellcheck disable=SC2043  # one helper ships; the loop keeps the body unchanged
for gpg_dotfile in .gpg-agent-gnome; do
  gpg_home="$TMP_DIR/gpg_home_${gpg_dotfile#.}"
  rm -rf "$gpg_home"
  gpg_runtime="$gpg_home/runtime"
  gpg_conf="$gpg_home/.gnupg/gpg-agent.conf"
  gpg_socket="$gpg_runtime/S.gpg-agent.ssh"
  existing_socket="$gpg_runtime/existing.sock"
  mkdir -p "$gpg_home/.gnupg" "$gpg_runtime/gcr"
  python3 - "$gpg_runtime/gcr/ssh" "$gpg_socket" "$existing_socket" <<'PY'
import socket
import sys

for path in sys.argv[1:]:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as agent:
        agent.bind(path)
PY
  : >"$STUB_LOG"

  gcr_out="$(run_gpg_session)"
  without_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket")"

  echo "enable-ssh-support" >"$gpg_conf"
  with_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket")"
  failed_lookup_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket" STUB_GPGCONF_EXIT=1)"

  printf '  enable-ssh-support\t\r\n' >"$gpg_conf"
  indented_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket")"

  for malformed in 'enable-ssh-support extra' 'enable-ssh-support # comment' 'enable-ssh-support#comment'; do
    printf '%s\n' enable-ssh-support "$malformed" >"$gpg_conf"
    malformed_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket")"
    if [[ "$malformed_out" == "$existing_socket|<unset>" ]]; then
      pass "$gpg_dotfile preserves the existing agent when '$malformed' accompanies a valid option"
    else
      fail "$gpg_dotfile selected $malformed_out with '$malformed' in gpg-agent.conf"
    fi
  done

  rm -f "$gpg_conf"
  mkdir -p "$gpg_home/custom-gnupg"
  echo "enable-ssh-support" >"$gpg_home/custom-gnupg/gpg-agent.conf"
  gnupghome_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket" GNUPGHOME="$gpg_home/custom-gnupg")"

  echo "enable-ssh-support" >"$gpg_conf"
  rm -f "$gpg_socket"
  missing_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket")"
  : >"$gpg_socket"
  regular_file_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket")"
  rm -f "$gpg_socket"

  python3 - "$gpg_runtime/ssh-agent.socket" <<'PY'
import socket
import sys

with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as agent:
    agent.bind(sys.argv[1])
PY
  both_sockets_out="$(run_gpg_session)"
  preset_openssh_out="$(run_gpg_session SSH_AUTH_SOCK="$existing_socket")"

  rm -f "$gpg_runtime/gcr/ssh"
  openssh_out="$(run_gpg_session)"

  rm -f "$gpg_runtime/ssh-agent.socket" "$existing_socket"
  no_socket_out="$(run_gpg_session)"

  expected_gpg_out="$gpg_socket|<unset>"
  expected_preset_out="$existing_socket|<unset>"
  if [[ "$without_out" == "$expected_preset_out" &&
    "$with_out" == "$expected_gpg_out" &&
    "$indented_out" == "$expected_gpg_out" &&
    "$gnupghome_out" == "$expected_gpg_out" ]]; then
    pass "$gpg_dotfile respects enable-ssh-support (including indented and custom GNUPGHOME) and does not export GPG_TTY"
  else
    fail "$gpg_dotfile (without=$without_out, with=$with_out, indented=$indented_out, gnupghome=$gnupghome_out)"
  fi

  if [[ "$failed_lookup_out" == "$expected_preset_out" && "$missing_out" == "$expected_preset_out" &&
    "$regular_file_out" == "$expected_preset_out" ]]; then
    pass "$gpg_dotfile preserves the existing agent after a failed lookup or when the GPG path is missing or a regular file"
  else
    fail "$gpg_dotfile replaced the existing agent (failed lookup=$failed_lookup_out, missing=$missing_out, regular file=$regular_file_out)"
  fi

  if [[ "$gcr_out" == "$gpg_runtime/gcr/ssh|<unset>" && "$no_socket_out" == "<unset>|<unset>" ]]; then
    pass "$gpg_dotfile uses the GCR socket when SSH_AUTH_SOCK is unset and leaves it unset without a socket"
  else
    fail "$gpg_dotfile GCR fallback (socket=$gcr_out, no_socket=$no_socket_out)"
  fi

  if [[ "$both_sockets_out" == "$gpg_runtime/ssh-agent.socket|<unset>" && "$openssh_out" == "$gpg_runtime/ssh-agent.socket|<unset>" &&
    "$preset_openssh_out" == "$expected_preset_out" ]]; then
    pass "$gpg_dotfile prefers the OpenSSH agent socket over the GCR socket when SSH_AUTH_SOCK is unset"
  else
    fail "$gpg_dotfile OpenSSH fallback (both=$both_sockets_out, openssh=$openssh_out, preset=$preset_openssh_out)"
  fi

  # In the order above: with_out, failed_lookup_out, indented_out, gnupghome_out, then six runs without gpg-agent's socket.
  {
    printf '%s\n' 'updatestartuptty /bye' /bye 'updatestartuptty /bye' 'updatestartuptty /bye' 'updatestartuptty /bye'
    for _ in {1..6}; do printf '%s\n' /bye 'updatestartuptty /bye'; done
  } >"$gpg_home/expected-calls"
  if cmp -s "$STUB_LOG" "$gpg_home/expected-calls"; then
    pass "$gpg_dotfile refreshes the agent only with SSH support and starts it first only without its socket"
  else
    fail "$gpg_dotfile gpg-connect-agent calls (log=$(cat "$STUB_LOG"))"
  fi
done

# Case 22b: a non-regular gpg-agent.conf (such as a FIFO) does not block desktop startup or GPG helper sourcing
gpg_spec_dir="$TMP_DIR/gpg_special_conf"
gpg_spec_bin="$gpg_spec_dir/bin"
gpg_spec_home="$gpg_spec_dir/home"
gpg_spec_runtime="$gpg_spec_dir/runtime"
gpg_spec_log="$gpg_spec_dir/gpg-calls.log"
gpg_launch_log="$gpg_spec_dir/launcher.log"
gpg_spec_dbus_log="$gpg_spec_dir/dbus-update.log"
mkdir -p "$gpg_spec_bin" "$gpg_spec_home/.gnupg" "$gpg_spec_runtime/gcr"

cat >"$gpg_spec_bin/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
printf 'gpg-connect-agent %s\n' "$*" >>"$GPG_SPEC_LOG"
[[ "$*" != "${STUB_GPG_HANG:-}" ]] || exec sleep 60
# Without socket units the agent makes its socket when it starts.
[[ "$*" != /bye || -z "${STUB_GPG_SOCKET:-}" ]] || mv -- "$STUB_GPG_SOCKET" "$XDG_RUNTIME_DIR/S.gpg-agent.ssh"
conf="${GNUPGHOME:-$HOME/.gnupg}/gpg-agent.conf"
if [[ -e "$conf" ]]; then
  # Model gpg-agent opening its configuration file on startup; blocks on a FIFO with no writer.
  cat -- "$conf" >/dev/null
fi
exit 0
EOF
cat >"$gpg_spec_bin/gpgconf" <<'EOF'
#!/usr/bin/env bash
printf 'gpgconf %s\n' "$*" >>"$GPG_SPEC_LOG"
if [[ "${1:-}" == "--list-dirs" && "${2:-}" == "agent-ssh-socket" ]]; then
  printf '%s\n' "$XDG_RUNTIME_DIR/S.gpg-agent.ssh"
  exit 0
fi
EOF
cat >"$gpg_spec_bin/startxfce4" <<'EOF'
#!/usr/bin/env bash
# exec keeps the launcher's PID, so this shell's children are the ones the launcher started.
read -r children <"/proc/$$/task/$$/children"
printf '%s|SSH_AUTH_SOCK=%s|GPG_TTY=%s\n' "${0##*/}" "${SSH_AUTH_SOCK-<unset>}" "${GPG_TTY-<unset>}" >>"$GPG_LAUNCH_LOG"
[[ -z "$children" ]] || printf '%s\n' $children >>"$GPG_LAUNCH_LOG.children"
child_state=""
if [[ -n "$children" && -z "${STUB_SETPRIV_GATE:-}" ]]; then
  # The child becomes sleep a moment after the launcher forks it.
  for _ in {1..80}; do
    child_comm=""
    read -r child_comm 2>/dev/null <"/proc/${children%% *}/comm"
    [[ "$child_comm" != sleep ]] || break
    sleep 0.05
  done
  child_state="$child_comm $(readlink "/proc/${children%% *}/fd/"{0,1,2} | tr '\n' ' ')"
fi
printf 'SSH_AGENT_PID=%s|children=%s|%s\n' "${SSH_AGENT_PID-<unset>}" "$children" "$child_state" >"$GPG_LAUNCH_LOG.agent"
EOF
ln -s startxfce4 "$gpg_spec_bin/startlxqt"
# The shared setpriv stub only knows the privilege drop. STUB_SETPRIV_GATE holds the real one back until that file exists.
cat >"$gpg_spec_bin/setpriv" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${STUB_SETPRIV_GATE:-}" ]]; then
  for _ in {1..200}; do
    [[ ! -e "$STUB_SETPRIV_GATE" ]] || break
    sleep 0.05
  done
fi
exec "$(command -pv setpriv)" "$@"
EOF
cat >"$gpg_spec_bin/startplasma-stub" <<'EOF'
#!/usr/bin/env bash
printf 'startplasma|SSH_AUTH_SOCK=%s|GPG_TTY=%s\n' "${SSH_AUTH_SOCK-<unset>}" "${GPG_TTY-<unset>}" >>"$GPG_LAUNCH_LOG"
EOF
chmod +x "$gpg_spec_bin/gpg-connect-agent" "$gpg_spec_bin/gpgconf" "$gpg_spec_bin/startxfce4" "$gpg_spec_bin/setpriv" \
  "$gpg_spec_bin/startplasma-stub"

gpg_spec_existing="$gpg_spec_runtime/existing.sock"
gpg_spec_gpg_sock="$gpg_spec_runtime/S.gpg-agent.ssh"
gpg_spec_openssh="$gpg_spec_runtime/ssh-agent.socket"
gpg_spec_gcr="$gpg_spec_runtime/gcr/ssh"
make_gpg_spec_sockets() {
  python3 - "$@" <<'PY'
import os
import socket
import sys

for path in sys.argv[1:]:
    if os.path.lexists(path):
        os.unlink(path)
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as agent:
        agent.bind(path)
PY
}
make_gpg_spec_sockets "$gpg_spec_existing" "$gpg_spec_gpg_sock" "$gpg_spec_openssh" "$gpg_spec_gcr"

cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$gpg_spec_home/.gpg-agent-gnome"
cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$gpg_spec_home/.gpg-agent-kwallet"

gpg_spec_wl="$gpg_spec_dir/.wayland-session-plasma"
sed "s|^exec /usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland\$|exec $gpg_spec_bin/startplasma-stub|" \
  "$REPO_ROOT/dotfiles/.wayland-session-plasma" >"$gpg_spec_wl"
chmod 755 "$gpg_spec_wl"
gpg_spec_wl_swapped=0
if grep -Fqx "exec $gpg_spec_bin/startplasma-stub" "$gpg_spec_wl"; then
  gpg_spec_wl_swapped=1
fi

run_gpg_spec_helper() {
  # shellcheck disable=SC2016  # Expand inside the child shell.
  timeout 5 env -u SSH_AUTH_SOCK -u SSH_AGENT_PID -u XDG_CURRENT_DESKTOP -u GPG_TTY -u GNUPGHOME HOME="$gpg_spec_home" \
    XDG_RUNTIME_DIR="$gpg_spec_runtime" GPG_SPEC_LOG="$gpg_spec_log" GPG_LAUNCH_LOG="$gpg_launch_log" \
    ENVIRONMENT_D_GENERATOR=/nonexistent PATH="$gpg_spec_bin:$PATH" "$@" bash -c '
      source "$1"
      [[ -z "${SSH_AGENT_PID:-}" ]] || printf "%s\n" "$SSH_AGENT_PID" >>"$GPG_LAUNCH_LOG.children"
      printf "%s|%s|%s\n" "${SSH_AUTH_SOCK-<unset>}" "${GPG_TTY-<unset>}" "${!_lightxdm_*}"
    ' _ "$REPO_ROOT/dotfiles/.gpg-agent-gnome"
}

gpg_spec_limit=5
: >"$gpg_launch_log.children"
gpg_spec_x11=("$REPO_ROOT/dotfiles/.xinitrc-xfce")
run_gpg_spec_x11_launcher() {
  # The host's environment.d could put its own PATH before the stubs.
  timeout -k 2 "$gpg_spec_limit" env -u SSH_AUTH_SOCK -u SSH_AGENT_PID -u GPG_TTY -u GNUPGHOME -u DBUS_SESSION_BUS_ADDRESS \
    HOME="$gpg_spec_home" ENVIRONMENT_D_GENERATOR=/nonexistent \
    XDG_RUNTIME_DIR="$gpg_spec_runtime" GPG_SPEC_LOG="$gpg_spec_log" GPG_LAUNCH_LOG="$gpg_launch_log" \
    SYS_XRESOURCES=/nonexistent SYS_XMODMAP=/nonexistent SYS_XPROFILE=/nonexistent \
    XINITRC_D=/nonexistent POLKIT_GNOME_AGENT=/nonexistent DBUS_UPDATE_LOG="$gpg_spec_dbus_log" \
    PATH="$gpg_spec_bin:$PATH" "$@" bash "${gpg_spec_x11[@]}"
}

gpg_spec_conf="$gpg_spec_home/.gnupg/gpg-agent.conf"
mkfifo "$gpg_spec_conf"

: >"$gpg_spec_log"
: >"$gpg_launch_log"
set +e
run_gpg_spec_x11_launcher SSH_AUTH_SOCK="$gpg_spec_existing"
fifo_x11_inh_rc=$?
set -e
fifo_x11_inh_launch="$(cat "$gpg_launch_log")"
fifo_x11_inh_gpg="$(cat "$gpg_spec_log")"

: >"$gpg_spec_log"
: >"$gpg_launch_log"
set +e
run_gpg_spec_x11_launcher
fifo_x11_ssh_rc=$?
set -e
fifo_x11_ssh_launch="$(cat "$gpg_launch_log")"
fifo_x11_ssh_gpg="$(cat "$gpg_spec_log")"

: >"$gpg_spec_log"
: >"$gpg_launch_log"
set +e
if [[ $gpg_spec_wl_swapped -eq 1 ]]; then
  timeout 5 env -u SSH_AUTH_SOCK -u GPG_TTY -u GNUPGHOME HOME="$gpg_spec_home" \
    XDG_RUNTIME_DIR="$gpg_spec_runtime" GPG_SPEC_LOG="$gpg_spec_log" GPG_LAUNCH_LOG="$gpg_launch_log" \
    ENVIRONMENT_D_GENERATOR=/nonexistent SSH_AUTH_SOCK="$gpg_spec_existing" PATH="$gpg_spec_bin:$PATH" bash "$gpg_spec_wl"
  fifo_wl_rc=$?
else
  fifo_wl_rc=1
fi
set -e
fifo_wl_launch="$(cat "$gpg_launch_log")"
fifo_wl_gpg="$(cat "$gpg_spec_log")"

if [[ $fifo_x11_inh_rc -eq 0 &&
  "$fifo_x11_inh_launch" == "startxfce4|SSH_AUTH_SOCK=$gpg_spec_existing|GPG_TTY=<unset>" &&
  -z "$fifo_x11_inh_gpg" &&
  $fifo_x11_ssh_rc -eq 0 &&
  "$fifo_x11_ssh_launch" == "startxfce4|SSH_AUTH_SOCK=$gpg_spec_openssh|GPG_TTY=<unset>" &&
  -z "$fifo_x11_ssh_gpg" &&
  $fifo_wl_rc -eq 0 &&
  "$fifo_wl_launch" == "startplasma|SSH_AUTH_SOCK=$gpg_spec_existing|GPG_TTY=<unset>" &&
  -z "$fifo_wl_gpg" ]]; then
  pass "bundled launchers reach their desktop command with a FIFO gpg-agent.conf and preserve SSH_AUTH_SOCK"
else
  fail "FIFO gpg-agent.conf launcher startup (x11_inh=$fifo_x11_inh_rc:$fifo_x11_inh_launch:$fifo_x11_inh_gpg | x11_ssh=$fifo_x11_ssh_rc:$fifo_x11_ssh_launch:$fifo_x11_ssh_gpg | wl=$fifo_wl_rc:$fifo_wl_launch:$fifo_wl_gpg)"
fi

# With a FIFO gpg-agent.conf, OpenSSH/GCR fallback still runs independently without starting gpg-agent.
: >"$gpg_spec_log"
set +e
fifo_openssh_out="$(run_gpg_spec_helper)"
fifo_openssh_rc=$?
rm -f "$gpg_spec_openssh"
fifo_gcr_out="$(run_gpg_spec_helper)"
fifo_gcr_rc=$?
rm -f "$gpg_spec_gcr"
fifo_none_out="$(run_gpg_spec_helper)"
fifo_none_rc=$?
set -e
fifo_fallback_gpg="$(cat "$gpg_spec_log")"
if [[ $fifo_openssh_rc -eq 0 && "$fifo_openssh_out" == "$gpg_spec_openssh|<unset>|" &&
  $fifo_gcr_rc -eq 0 && "$fifo_gcr_out" == "$gpg_spec_gcr|<unset>|" &&
  $fifo_none_rc -eq 0 && "$fifo_none_out" == "<unset>|<unset>|" &&
  -z "$fifo_fallback_gpg" ]]; then
  pass ".gpg-agent-gnome preserves OpenSSH and GCR socket fallback when skipping a FIFO gpg-agent.conf"
else
  fail ".gpg-agent-gnome FIFO fallback (openssh=$fifo_openssh_rc:$fifo_openssh_out | gcr=$fifo_gcr_rc:$fifo_gcr_out | none=$fifo_none_rc:$fifo_none_out | gpg=$fifo_fallback_gpg)"
fi

make_gpg_spec_sockets "$gpg_spec_openssh" "$gpg_spec_gcr"

# Symlink to FIFO, directory, broken symlink, and FIFO under custom GNUPGHOME all skip GPG setup cleanly.
gpg_spec_nonreg_ok=1
gpg_spec_nonreg_diag=""
mkfifo "$gpg_spec_dir/target.fifo"
mkdir -p "$gpg_spec_dir/custom-fifo-gnupg"
mkfifo "$gpg_spec_dir/custom-fifo-gnupg/gpg-agent.conf"
for gpg_nonreg_kind in fifo-symlink directory broken-symlink custom-gnupghome-fifo; do
  rm -rf "$gpg_spec_conf"
  gpg_nonreg_env=()
  case "$gpg_nonreg_kind" in
    fifo-symlink) ln -s "$gpg_spec_dir/target.fifo" "$gpg_spec_conf" ;;
    directory) mkdir "$gpg_spec_conf" ;;
    broken-symlink) ln -s "$gpg_spec_dir/missing.conf" "$gpg_spec_conf" ;;
    custom-gnupghome-fifo)
      printf 'enable-ssh-support\n' >"$gpg_spec_conf"
      gpg_nonreg_env=(GNUPGHOME="$gpg_spec_dir/custom-fifo-gnupg")
      ;;
  esac
  : >"$gpg_spec_log"
  set +e
  gpg_nonreg_inh="$(run_gpg_spec_helper "${gpg_nonreg_env[@]}" SSH_AUTH_SOCK="$gpg_spec_existing")"
  gpg_nonreg_inh_rc=$?
  gpg_nonreg_ssh="$(run_gpg_spec_helper "${gpg_nonreg_env[@]}")"
  gpg_nonreg_ssh_rc=$?
  set -e
  gpg_nonreg_calls="$(cat "$gpg_spec_log")"
  if [[ $gpg_nonreg_inh_rc -ne 0 || "$gpg_nonreg_inh" != "$gpg_spec_existing|<unset>|" ||
    $gpg_nonreg_ssh_rc -ne 0 || "$gpg_nonreg_ssh" != "$gpg_spec_openssh|<unset>|" ||
    -n "$gpg_nonreg_calls" ]]; then
    gpg_spec_nonreg_ok=0
    gpg_spec_nonreg_diag+=" [$gpg_nonreg_kind inh=$gpg_nonreg_inh_rc:$gpg_nonreg_inh ssh=$gpg_nonreg_ssh_rc:$gpg_nonreg_ssh calls=$gpg_nonreg_calls]"
  fi
done
if [[ $gpg_spec_nonreg_ok -eq 1 ]]; then
  pass ".gpg-agent-gnome skips GPG setup for symlinked FIFOs, directories, broken symlinks, and custom GNUPGHOME FIFOs"
else
  fail ".gpg-agent-gnome non-regular configs:$gpg_spec_nonreg_diag"
fi

# An absent config or one without SSH support starts no program of GPG. A regular config with it, or a symlink to one,
# refreshes the agent's TTY.
rm -rf "$gpg_spec_conf"
: >"$gpg_spec_log"
set +e
absent_spec_out="$(run_gpg_spec_helper)"
absent_spec_rc=$?
printf 'default-cache-ttl 600\n#enable-ssh-support\n' >"$gpg_spec_conf"
nossh_spec_out="$(run_gpg_spec_helper)"
nossh_spec_rc=$?
set -e
nogpg_spec_gpg="$(cat "$gpg_spec_log")"

printf 'enable-ssh-support\n' >"$gpg_spec_conf"
: >"$gpg_spec_log"
: >"$gpg_launch_log"
set +e
run_gpg_spec_x11_launcher SSH_AUTH_SOCK="$gpg_spec_existing"
reg_x11_rc=$?
set -e
reg_x11_launch="$(cat "$gpg_launch_log")"
reg_x11_gpg="$(cat "$gpg_spec_log")"

printf 'enable-ssh-support\n' >"$gpg_spec_dir/real-gpg-agent.conf"
rm -f "$gpg_spec_conf"
ln -s "$gpg_spec_dir/real-gpg-agent.conf" "$gpg_spec_conf"
: >"$gpg_spec_log"
set +e
reglink_out="$(run_gpg_spec_helper SSH_AUTH_SOCK="$gpg_spec_existing")"
reglink_rc=$?
set -e
reglink_gpg="$(cat "$gpg_spec_log")"

expected_reg_gpg=$'gpgconf --list-dirs agent-ssh-socket\ngpg-connect-agent updatestartuptty /bye'
expected_start_gpg=$'gpgconf --list-dirs agent-ssh-socket\ngpg-connect-agent /bye\ngpg-connect-agent updatestartuptty /bye'
if [[ $absent_spec_rc -eq 0 && "$absent_spec_out" == "$gpg_spec_openssh|<unset>|" &&
  $nossh_spec_rc -eq 0 && "$nossh_spec_out" == "$gpg_spec_openssh|<unset>|" && -z "$nogpg_spec_gpg" ]]; then
  pass ".gpg-agent-gnome starts no program of GPG without gpg-agent.conf or without SSH support in it"
else
  fail ".gpg-agent-gnome without SSH support (absent=$absent_spec_rc:$absent_spec_out | nossh=$nossh_spec_rc:$nossh_spec_out | gpg=$nogpg_spec_gpg)"
fi
if [[ $reg_x11_rc -eq 0 && "$reg_x11_launch" == "startxfce4|SSH_AUTH_SOCK=$gpg_spec_gpg_sock|GPG_TTY=<unset>" &&
  "$reg_x11_gpg" == "$expected_reg_gpg" &&
  $reglink_rc -eq 0 && "$reglink_out" == "$gpg_spec_gpg_sock|<unset>|" &&
  "$reglink_gpg" == "$expected_reg_gpg" ]]; then
  pass ".gpg-agent-gnome selects and refreshes the agent for regular and regular-symlink configs with SSH support"
else
  fail ".gpg-agent-gnome regular startup (reg=$reg_x11_rc:$reg_x11_launch:$reg_x11_gpg | reglink=$reglink_rc:$reglink_out:$reglink_gpg)"
fi

# Without a socket unit the agent has to run before its socket can be chosen.
mv -- "$gpg_spec_gpg_sock" "$gpg_spec_dir/agent.sock"
: >"$gpg_spec_log"
nosock_rc=0
nosock_out="$(run_gpg_spec_helper SSH_AUTH_SOCK="$gpg_spec_existing" STUB_GPG_SOCKET="$gpg_spec_dir/agent.sock")" || nosock_rc=$?
if [[ $nosock_rc -eq 0 && "$nosock_out" == "$gpg_spec_gpg_sock|<unset>|" && "$(cat "$gpg_spec_log")" == "$expected_start_gpg" ]]; then
  pass ".gpg-agent-gnome starts the agent when its SSH socket is not there, then chooses the socket"
else
  fail ".gpg-agent-gnome without gpg-agent's socket ($nosock_rc:$nosock_out:$(cat "$gpg_spec_log"))"
fi

# Plasma, GNOME and uwsm launchers leave environment.d to the desktop, so the helper asks for GNUPGHOME itself.
gpg_spec_envd="$gpg_spec_dir/envd"
gpg_spec_envd_home="$gpg_spec_dir/gnupg \$x \"q\""
mkdir -p "$gpg_spec_envd" "$gpg_spec_envd_home"
mv -- "$gpg_spec_conf" "$gpg_spec_envd_home/gpg-agent.conf"
cat >"$gpg_spec_envd/generator" <<'EOF'
#!/usr/bin/env bash
[[ -z "${STUB_GENERATOR_HANG:-}" ]] || exec sleep 60
printf '%s\n' 'PATH=/nonexistent' 'LIGHTXDM_T=1' "GNUPGHOME=$STUB_GNUPGHOME"
EOF
# Ends the helper's five seconds after one.
printf '%s\n' '#!/usr/bin/env bash' "exec \"\$(command -pv timeout)\" 1 \"\${@:2}\"" >"$gpg_spec_envd/timeout"
chmod +x "$gpg_spec_envd/generator" "$gpg_spec_envd/timeout"
# Usage: run_gpg_spec_envd [VAR=value...]: prints SSH_AUTH_SOCK, the exported GNUPGHOME and what else stayed behind.
run_gpg_spec_envd() {
  # shellcheck disable=SC2016  # Expand inside the child shell; the generator quotes $ and " like systemd's.
  timeout 20 env -u SSH_AGENT_PID -u XDG_CURRENT_DESKTOP -u XDG_SESSION_TYPE -u GNUPGHOME HOME="$gpg_spec_home" \
    SSH_AUTH_SOCK="$gpg_spec_existing" XDG_RUNTIME_DIR="$gpg_spec_runtime" GPG_SPEC_LOG="$gpg_spec_log" \
    ENVIRONMENT_D_GENERATOR="$gpg_spec_envd/generator" \
    STUB_GNUPGHOME="\"$gpg_spec_dir/gnupg \\\$x \\\"q\\\"\"" PATH="$gpg_spec_envd:$gpg_spec_bin:$PATH" "$@" bash -euc '
      source "$1"
      printf "%s|%s|%s\n" "$SSH_AUTH_SOCK" "$(printenv GNUPGHOME || echo "<unset>")" "${LIGHTXDM_T-}${!_lightxdm_*}"
    ' _ "$REPO_ROOT/dotfiles/.gpg-agent-gnome" 2>&1 || :
}
envd_out="$(run_gpg_spec_envd)"
envd_set_out="$(run_gpg_spec_envd GNUPGHOME="$gpg_spec_dir/other")"
envd_none_out="$(run_gpg_spec_envd STUB_GNUPGHOME=)"
envd_hang_out="$(run_gpg_spec_envd STUB_GENERATOR_HANG=1)"
# The other launchers have loaded environment.d already, and ~/.xprofile can have unset the variable since.
envd_x11_out="$(run_gpg_spec_envd XDG_SESSION_TYPE=x11)"
envd_loaded_out="$(run_gpg_spec_envd XDG_SESSION_TYPE=wayland lightxdm_envgen=/generator)"
if [[ "$envd_out" == "$gpg_spec_gpg_sock|$gpg_spec_envd_home|" && "$envd_set_out" == "$gpg_spec_existing|$gpg_spec_dir/other|" &&
  "$envd_none_out" == "$gpg_spec_existing|<unset>|" && "$envd_hang_out" == "$gpg_spec_existing|<unset>|" &&
  "$envd_x11_out|$envd_loaded_out" == "$gpg_spec_existing|<unset>||$gpg_spec_existing|<unset>|" ]]; then
  pass ".gpg-agent-gnome takes only an unset GNUPGHOME from environment.d and does not wait for a generator that hangs"
else
  fail ".gpg-agent-gnome GNUPGHOME from environment.d (envd=$envd_out | set=$envd_set_out | none=$envd_none_out | hang=$envd_hang_out | x11=$envd_x11_out | loaded=$envd_loaded_out)"
fi
mv -- "$gpg_spec_envd_home/gpg-agent.conf" "$gpg_spec_conf"

# The autostart entry leaves gpg-agent alone unless it is the session's SSH agent, and never counts as a failed unit.
mapfile -d '' -t gpg_entry_cmd < <(python3 -B - "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" <<'PY'
import shlex
import sys

with open(sys.argv[1], encoding="utf-8") as entry:
    command = next(line[5:] for line in entry if line.startswith("Exec="))
sys.stdout.write("".join(f"{word}\0" for word in shlex.split(command)))
PY
)
gpg_entry_diag=""
for gpg_entry_sock in "$gpg_spec_gpg_sock" "$gpg_spec_existing" "$gpg_spec_gpg_sock.other" ""; do
  gpg_entry_expected="gpgconf --list-dirs agent-ssh-socket"
  [[ "$gpg_entry_sock" != "$gpg_spec_gpg_sock" ]] || gpg_entry_expected="$expected_reg_gpg"
  gpg_entry_env=(-u SSH_AUTH_SOCK)
  [[ -z "$gpg_entry_sock" ]] || gpg_entry_env+=(SSH_AUTH_SOCK="$gpg_entry_sock")
  : >"$gpg_spec_log"
  gpg_entry_rc=0
  env -u GNUPGHOME "${gpg_entry_env[@]}" HOME="$gpg_spec_home" XDG_RUNTIME_DIR="$gpg_spec_runtime" GPG_SPEC_LOG="$gpg_spec_log" \
    PATH="$gpg_spec_bin:$PATH" "${gpg_entry_cmd[@]}" || gpg_entry_rc=$?
  if [[ $gpg_entry_rc -ne 0 || "$(cat "$gpg_spec_log")" != "$gpg_entry_expected" ]]; then
    gpg_entry_diag+=" [$gpg_entry_sock rc=$gpg_entry_rc calls=$(cat "$gpg_spec_log")]"
  fi
done
if [[ -z "$gpg_entry_diag" ]]; then
  pass "the GPG autostart entry refreshes gpg-agent only when SSH_AUTH_SOCK is its socket"
else
  fail "GPG autostart entry (command=${gpg_entry_cmd[*]}):$gpg_entry_diag"
fi

# Case 22c: XFCE keeps the chosen SSH agent, because SSH_AGENT_PID names a live process that ends with the session
# Usage: run_xfce_agent [VAR=value...]; sets xfce_agent_rc, _launch, _agent, _dbus and _pid (the launcher's child).
run_xfce_agent() {
  : >"$gpg_launch_log"
  : >"$gpg_launch_log.agent"
  : >"$gpg_spec_dbus_log"
  xfce_agent_rc=0
  run_gpg_spec_x11_launcher "$@" >"$gpg_spec_dir/xfce.out" 2>&1 || xfce_agent_rc=$?
  xfce_agent_launch="$(cat "$gpg_launch_log")"
  xfce_agent_agent="$(cat "$gpg_launch_log.agent")"
  xfce_agent_dbus="$(cat "$gpg_spec_dbus_log")"
  xfce_agent_pid="${xfce_agent_agent#*|children=}"
  xfce_agent_pid="${xfce_agent_pid%%[ |]*}"
}

# Usage: xfce_agent_kept <socket>: that session started with <socket> and one idle child named by SSH_AGENT_PID.
xfce_agent_kept() {
  [[ $xfce_agent_rc -eq 0 && "$xfce_agent_launch" == "startxfce4|SSH_AUTH_SOCK=$1|GPG_TTY=<unset>" &&
    -n "$xfce_agent_pid" &&
    "$xfce_agent_agent" == "SSH_AGENT_PID=$xfce_agent_pid|children=$xfce_agent_pid|sleep /dev/null /dev/null /dev/null " ]]
}
xfce_agent_diag() {
  printf 'rc=%s launch=%s agent=%s dbus=%s out=%s' "$xfce_agent_rc" "$xfce_agent_launch" "$xfce_agent_agent" \
    "$xfce_agent_dbus" "$(cat "$gpg_spec_dir/xfce.out")"
}

# Waits until every stand-in started so far has ended; stops the ones that stay and names them in xfce_agents_left.
xfce_agents_end() {
  local pid
  for _ in {1..100}; do
    xfce_agents_left=""
    while read -r pid; do
      # A zombie has no environment left, and a reused PID has another one.
      if grep -Fqxz "GPG_LAUNCH_LOG=$gpg_launch_log" "/proc/$pid/environ" 2>/dev/null; then xfce_agents_left+="$pid "; fi
    done <"$gpg_launch_log.children"
    [[ -n "$xfce_agents_left" ]] || break
    sleep 0.05
  done
  : >"$gpg_launch_log.children"
  [[ -n "$xfce_agents_left" ]] || return 0
  # shellcheck disable=SC2086  # Several PIDs.
  kill -KILL $xfce_agents_left 2>/dev/null || :
  return 1
}

# gpg_spec_conf still enables SSH support, so gpg-agent's socket wins here.
run_xfce_agent env --ignore-signal=TERM
if xfce_agent_kept "$gpg_spec_gpg_sock"; then
  pass "XFCE starts with gpg-agent's SSH socket and an SSH_AGENT_PID that names a live process"
else
  fail "XFCE SSH agent stand-in ($(xfce_agent_diag))"
fi
if [[ "$xfce_agent_dbus" == "--systemd SSH_AUTH_SOCK|SSH_AUTH_SOCK=$gpg_spec_gpg_sock" ]]; then
  pass "XFCE passes the chosen SSH_AUTH_SOCK to D-Bus activation once"
else
  fail "XFCE D-Bus activation update ($(xfce_agent_diag))"
fi

if xfce_agents_end && [[ -n "$xfce_agent_pid" ]]; then
  pass "XFCE's SSH agent stand-in ends with the session, even when the session ignores SIGTERM"
else
  fail "XFCE's SSH agent stand-in never started or outlived the session (pid=$xfce_agent_pid left=$xfce_agents_left)"
fi

# The gate opens after the launcher is gone: a session command that is missing or fails at once can be that fast.
run_xfce_agent STUB_SETPRIV_GATE="$gpg_spec_dir/setpriv.gate"
xfce_agent_waited=0
[[ -z "$xfce_agent_pid" || ! -e "/proc/$xfce_agent_pid/exe" ]] || xfce_agent_waited=1
: >"$gpg_spec_dir/setpriv.gate"
if xfce_agents_end && [[ $xfce_agent_waited -eq 1 ]]; then
  pass "XFCE's SSH agent stand-in ends when the session is over before it starts"
else
  fail "XFCE's SSH agent stand-in stayed after a session that ended at once (waited=$xfce_agent_waited left=$xfce_agents_left)"
fi

rm -f "$gpg_spec_conf"
run_xfce_agent
if xfce_agent_kept "$gpg_spec_openssh"; then
  pass "XFCE keeps the OpenSSH agent socket the helper falls back to"
else
  fail "XFCE with the OpenSSH fallback socket ($(xfce_agent_diag))"
fi
# An imported session can name more desktops after XFCE. One more line in the log: the stand-in started.
xfce_children="$(wc -l <"$gpg_launch_log.children")"
xfce_helper_out="$(run_gpg_spec_helper XDG_CURRENT_DESKTOP=XFCE:Other SSH_AUTH_SOCK="$gpg_spec_existing")" || :
if [[ "$xfce_helper_out" == "$gpg_spec_existing|<unset>|" && "$(wc -l <"$gpg_launch_log.children")" -eq $((xfce_children + 1)) ]]; then
  pass ".gpg-agent-gnome leaves no variable of its own behind on XFCE"
else
  fail ".gpg-agent-gnome variables on XFCE ($xfce_helper_out)"
fi

printf 'SSH_AUTH_SOCK=%q\n' "$gpg_spec_existing" >"$gpg_spec_home/.xprofile"
run_xfce_agent SSH_AGENT_PID=
if xfce_agent_kept "$gpg_spec_existing" && [[ "$xfce_agent_dbus" == "--systemd SSH_AUTH_SOCK|SSH_AUTH_SOCK=$gpg_spec_existing" ]]; then
  pass "XFCE keeps a socket ~/.xprofile sets without export, with an empty SSH_AGENT_PID"
else
  fail "XFCE with an unexported socket and an empty SSH_AGENT_PID ($(xfce_agent_diag))"
fi
rm -f "$gpg_spec_home/.xprofile"

# Usage: xfce_agent_idle <label> <launch line> <SSH_AGENT_PID>: nothing was started, exported or called.
xfce_agent_idle_diag=""
xfce_agent_idle() {
  if [[ $xfce_agent_rc -ne 0 || "$xfce_agent_launch" != "$2|GPG_TTY=<unset>" ||
    "$xfce_agent_agent" != "SSH_AGENT_PID=$3|children=|" || -n "$xfce_agent_dbus" ]]; then
    xfce_agent_idle_diag+=" [$1: $(xfce_agent_diag)]"
  fi
}
run_xfce_agent SSH_AUTH_SOCK="$gpg_spec_existing" SSH_AGENT_PID=$$
xfce_agent_idle preset-pid "startxfce4|SSH_AUTH_SOCK=$gpg_spec_existing" $$
run_xfce_agent SSH_AUTH_SOCK="$gpg_spec_dir/missing.sock"
xfce_agent_idle stale-socket "startxfce4|SSH_AUTH_SOCK=$gpg_spec_dir/missing.sock" "<unset>"
run_xfce_agent SSH_AUTH_SOCK="$gpg_launch_log"
xfce_agent_idle regular-file "startxfce4|SSH_AUTH_SOCK=$gpg_launch_log" "<unset>"
gpg_spec_x11=("$REPO_ROOT/dotfiles/.xinitrc-lxqt")
run_xfce_agent SSH_AUTH_SOCK="$gpg_spec_existing"
xfce_agent_idle lxqt "startlxqt|SSH_AUTH_SOCK=$gpg_spec_existing" "<unset>"
gpg_spec_x11=("$REPO_ROOT/dotfiles/.xinitrc-xfce")
rm -f "$gpg_spec_openssh" "$gpg_spec_gcr"
run_xfce_agent
xfce_agent_idle no-socket "startxfce4|SSH_AUTH_SOCK=<unset>" "<unset>"
if [[ -z "$xfce_agent_idle_diag" ]]; then
  pass "no SSH agent stand-in without a socket, with SSH_AGENT_PID already set, or on LXQt"
else
  fail "unwanted SSH agent stand-in:$xfce_agent_idle_diag"
fi

# -eu: the launcher itself sets neither, but the helper must not end a stricter one.
gpg_spec_x11=(-eu "$REPO_ROOT/dotfiles/.xinitrc-xfce")
gpg_spec_min="$gpg_spec_dir/min"
mkdir -p "$gpg_spec_min"
for gpg_spec_tool in awk bash cat env readlink sleep timeout tr; do
  ln -s "$(command -pv "$gpg_spec_tool")" "$gpg_spec_min/$gpg_spec_tool"
done
run_xfce_agent SSH_AUTH_SOCK="$gpg_spec_existing" PATH="$gpg_spec_bin:$gpg_spec_min"
if xfce_agent_kept "$gpg_spec_existing" && [[ -z "$xfce_agent_dbus" && ! -s "$gpg_spec_dir/xfce.out" ]]; then
  pass "XFCE starts quietly without dbus-update-activation-environment"
else
  fail "XFCE without dbus-update-activation-environment ($(xfce_agent_diag))"
fi
run_xfce_agent SSH_AUTH_SOCK="$gpg_spec_existing" STUB_DBUS_UPDATE_EXIT=1
if xfce_agent_kept "$gpg_spec_existing" && [[ -n "$xfce_agent_dbus" ]]; then
  pass "XFCE starts when dbus-update-activation-environment fails"
else
  fail "XFCE with a failing dbus-update-activation-environment ($(xfce_agent_diag))"
fi
gpg_spec_limit=30
run_xfce_agent SSH_AUTH_SOCK="$gpg_spec_existing" STUB_DBUS_UPDATE_HANG=1
gpg_spec_limit=5
if xfce_agent_kept "$gpg_spec_existing" && [[ -n "$xfce_agent_dbus" ]]; then
  pass "XFCE starts when dbus-update-activation-environment hangs"
else
  fail "XFCE with a hanging dbus-update-activation-environment ($(xfce_agent_diag))"
fi
# The timeout stand-in ends the helper's ten seconds after one and runs nothing under another limit.
gpg_spec_short="$gpg_spec_dir/short"
mkdir -p "$gpg_spec_short"
cat >"$gpg_spec_short/timeout" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == 10 ]] || exit 125
exec "$(command -pv timeout)" 1 "${@:2}"
EOF
chmod +x "$gpg_spec_short/timeout"
gpg_spec_limit=30
# Both calls run only with SSH support and without the agent's socket.
printf 'enable-ssh-support\n' >"$gpg_spec_conf"
rm -f "$gpg_spec_gpg_sock"
for gpg_spec_hang in "/bye" "updatestartuptty /bye"; do
  : >"$gpg_spec_log"
  run_xfce_agent SSH_AUTH_SOCK="$gpg_spec_existing" STUB_GPG_HANG="$gpg_spec_hang" PATH="$gpg_spec_short:$gpg_spec_bin:$PATH"
  if xfce_agent_kept "$gpg_spec_existing" && [[ "$(cat "$gpg_spec_log")" == "$expected_start_gpg" ]]; then
    pass "XFCE starts when gpg-connect-agent $gpg_spec_hang hangs"
  else
    fail "XFCE with a hanging gpg-connect-agent $gpg_spec_hang ($(xfce_agent_diag) calls=$(cat "$gpg_spec_log"))"
  fi
done
make_gpg_spec_sockets "$gpg_spec_gpg_sock"
gpg_spec_limit=5
if xfce_agents_end; then
  pass "no XFCE session leaves its SSH agent stand-in behind"
else
  fail "SSH agent stand-ins outlived their XFCE sessions (left=$xfce_agents_left)"
fi

# Case 22d: GNOME keeps the chosen SSH agent, because GCR's socket unit already runs when gnome-session wants it
gpg_spec_ctl_log="$gpg_spec_dir/systemctl.log"
cat >"$gpg_spec_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s|SSH_AUTH_SOCK=%s\n' "$*" "${SSH_AUTH_SOCK-<unset>}" >>"$GPG_SPEC_CTL_LOG"
echo "systemctl stdout"
echo "systemctl stderr" >&2
[[ -z "${STUB_SYSTEMCTL_HANG:-}" ]] || exec sleep 60
exit "${STUB_SYSTEMCTL_EXIT:-0}"
EOF
chmod +x "$gpg_spec_bin/systemctl"

# Usage: run_gnome_agent [VAR=value...]; sets gnome_agent_rc, _out (what a child of the session gets) and _calls.
# PLAIN_SOCK becomes SSH_AUTH_SOCK without export. -eu: the helper must not end a stricter launcher.
run_gnome_agent() {
  : >"$gpg_spec_ctl_log"
  gnome_agent_rc=0
  # shellcheck disable=SC2016  # Expand inside the child shell.
  gnome_agent_out="$(timeout -k 2 30 env -u SSH_AUTH_SOCK -u SSH_AGENT_PID -u GPG_TTY -u GNUPGHOME HOME="$gpg_spec_home" \
    XDG_RUNTIME_DIR="$gpg_spec_runtime" GPG_SPEC_LOG="$gpg_spec_log" GPG_SPEC_CTL_LOG="$gpg_spec_ctl_log" \
    ENVIRONMENT_D_GENERATOR=/nonexistent XDG_CURRENT_DESKTOP=GNOME PATH="$gpg_spec_bin:$PATH" "$@" bash -euc '
      [[ -z "${PLAIN_SOCK:-}" ]] || SSH_AUTH_SOCK="$PLAIN_SOCK"
      source "$1"
      printf "%s|%s\n" "$(printenv SSH_AUTH_SOCK || echo "<unset>")" "${!_lightxdm_*}"
    ' _ "$REPO_ROOT/dotfiles/.gpg-agent-gnome" 2>&1)" || gnome_agent_rc=$?
  gnome_agent_calls="$(cat "$gpg_spec_ctl_log")"
}

# Usage: gnome_agent_kept <socket>: both calls ran in order with <socket>, nothing was printed, no variable stayed.
gnome_agent_kept() {
  [[ $gnome_agent_rc -eq 0 && "$gnome_agent_out" == "$1|" &&
    "$gnome_agent_calls" == "--user start gcr-ssh-agent.socket|SSH_AUTH_SOCK=$1"$'\n'"--user import-environment SSH_AUTH_SOCK|SSH_AUTH_SOCK=$1" ]]
}
gnome_agent_diag() {
  printf 'rc=%s out=%s calls=%s' "$gnome_agent_rc" "$gnome_agent_out" "$gnome_agent_calls"
}

printf 'enable-ssh-support\n' >"$gpg_spec_conf"
run_gnome_agent SSH_AUTH_SOCK="$gpg_spec_existing"
if gnome_agent_kept "$gpg_spec_gpg_sock"; then
  pass "GNOME gets gpg-agent's SSH socket: GCR's unit starts first, then the socket is imported"
else
  fail "GNOME with gpg-agent's SSH socket ($(gnome_agent_diag))"
fi
rm -f "$gpg_spec_conf"
run_gnome_agent PLAIN_SOCK="$gpg_spec_existing"
if gnome_agent_kept "$gpg_spec_existing"; then
  pass "GNOME keeps a socket that was set without export"
else
  fail "GNOME with an unexported socket ($(gnome_agent_diag))"
fi
run_gnome_agent XDG_CURRENT_DESKTOP=GNOME-Classic SSH_AUTH_SOCK="$gpg_spec_existing"
if gnome_agent_kept "$gpg_spec_existing"; then
  pass "GNOME Classic keeps the chosen SSH socket"
else
  fail "GNOME Classic SSH socket ($(gnome_agent_diag))"
fi
# The helper's own fallback counts as chosen, too.
make_gpg_spec_sockets "$gpg_spec_openssh"
run_gnome_agent
if gnome_agent_kept "$gpg_spec_openssh"; then
  pass "GNOME keeps the OpenSSH agent socket the helper falls back to"
else
  fail "GNOME with the OpenSSH fallback socket ($(gnome_agent_diag))"
fi
rm -f "$gpg_spec_openssh"

# Usage: gnome_agent_idle <label> <SSH_AUTH_SOCK>: the value is as it was and systemctl was not called.
gnome_agent_idle_diag=""
gnome_agent_idle() {
  if [[ $gnome_agent_rc -ne 0 || "$gnome_agent_out" != "$2|" || -n "$gnome_agent_calls" ]]; then
    gnome_agent_idle_diag+=" [$1: $(gnome_agent_diag)]"
  fi
}
run_gnome_agent
gnome_agent_idle no-socket "<unset>"
make_gpg_spec_sockets "$gpg_spec_gcr"
run_gnome_agent
gnome_agent_idle gcr-socket "$gpg_spec_gcr"
rm -f "$gpg_spec_gcr"
run_gnome_agent SSH_AUTH_SOCK="$gpg_spec_dir/missing.sock"
gnome_agent_idle stale-socket "$gpg_spec_dir/missing.sock"
run_gnome_agent SSH_AUTH_SOCK="$gpg_launch_log"
gnome_agent_idle regular-file "$gpg_launch_log"
for gpg_spec_desktop in "" KDE Budgie Budgie:GNOME; do
  run_gnome_agent XDG_CURRENT_DESKTOP="$gpg_spec_desktop" SSH_AUTH_SOCK="$gpg_spec_existing"
  gnome_agent_idle "desktop '$gpg_spec_desktop'" "$gpg_spec_existing"
done
if [[ -z "$gnome_agent_idle_diag" ]]; then
  pass "no systemctl call for GCR's unit without a socket, with GCR's own socket or on a desktop other than GNOME"
else
  fail "unwanted systemctl call for GCR's unit:$gnome_agent_idle_diag"
fi

run_gnome_agent SSH_AUTH_SOCK="$gpg_spec_existing" STUB_SYSTEMCTL_EXIT=1
if gnome_agent_kept "$gpg_spec_existing"; then
  pass "GNOME starts with the chosen SSH socket when systemctl fails"
else
  fail "GNOME with a failing systemctl ($(gnome_agent_diag))"
fi
run_gnome_agent SSH_AUTH_SOCK="$gpg_spec_existing" STUB_SYSTEMCTL_HANG=1
if gnome_agent_kept "$gpg_spec_existing"; then
  pass "GNOME starts with the chosen SSH socket when systemctl hangs"
else
  fail "GNOME with a hanging systemctl ($(gnome_agent_diag))"
fi

# Case 23: budgie-desktop-git provides Budgie, i3-wm is installed by name, and nemo only mentions Cinnamon.
detect_stub_dir="$TMP_DIR/pacman_i3_nemo"
mkdir -p "$detect_stub_dir"
cat >"$detect_stub_dir/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-Qq" ]]; then
  case "${2:-}" in
    budgie-desktop-git | i3-wm | nemo)
      echo "$2"
      exit 0
      ;;
    *)
      exit 1
      ;;
  esac
elif [[ "${1:-}" == "-T" ]]; then
  rc=0
  for name in "${@:3}"; do
    [[ "$name" == @(budgie-desktop|i3-wm|nemo) ]] || { echo "$name"; rc=127; }
  done
  exit $rc
elif [[ "${1:-}" == "-Qs" ]]; then
  case "${2:-}" in
    *cinnamon* | *nemo* | *i3*)
      echo "local/nemo 6.0.0"
      echo "    Cinnamon file manager"
      exit 0
      ;;
    *)
      exit 1
      ;;
  esac
fi
exit 1
EOF
chmod +x "$detect_stub_dir/pacman"

set +e
output="$(
  set -e
  export PATH="$detect_stub_dir:$PATH"
  detect_de
)"
status=$?
set -e
if [[ $status -eq 0 && "$output" == $'budgie\ni3' ]]; then
  pass "detect_de detects Budgie from budgie-desktop-git and i3 from i3-wm with nemo installed"
else
  fail "detect_de with budgie-desktop-git, i3-wm and nemo (status=$status, output=$output)"
fi

# Case 24: detect_de returns unknown when only unrelated packages (nemo) are installed
nemo_stub_dir="$TMP_DIR/pacman_nemo_only"
mkdir -p "$nemo_stub_dir"
cat >"$nemo_stub_dir/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-T" ]]; then
  rc=0
  for name in "${@:3}"; do
    [[ "$name" == nemo ]] || { echo "$name"; rc=127; }
  done
  exit $rc
elif [[ "${1:-}" == "-Qs" ]]; then
  case "${2:-}" in
    *cinnamon* | *nemo*)
      echo "local/nemo 6.0.0"
      echo "    Cinnamon file manager"
      exit 0
      ;;
    *)
      exit 1
      ;;
  esac
fi
exit 1
EOF
chmod +x "$nemo_stub_dir/pacman"

set +e
output="$(
  set -e
  export PATH="$nemo_stub_dir:$PATH"
  detect_de
)"
status=$?
set -e
if [[ $status -eq 0 && "$output" == "unknown" ]]; then
  pass "detect_de returns unknown when only nemo is installed"
else
  fail "detect_de with only nemo (status=$status, output=$output)"
fi

# "<exit status>|<names that pacman prints>|<answer>": pacman is asked once, and only 0, or 127 with names, tells what is installed.
detect_once_case() {
  local item="" rc="" names="" want="" got="" bin="$TMP_DIR/pacman_once"
  local all="plasma-desktop gnome-shell xfce4-session lxqt-session lxde-common mate-session-manager cinnamon budgie-desktop i3-wm"
  mkdir -p "$bin"
  # shellcheck disable=SC2016  # Expand inside the stand-in.
  printf '#!/bin/bash\necho "$*" >>"$PACMAN_CALLS"\n[[ -z "$NAMES" ]] || printf "%%s\\n" $NAMES\necho "error: database" >&2\nexit "$RC"\n' >"$bin/pacman"
  chmod +x "$bin/pacman"
  for item in "0||plasma gnome xfce lxqt lxde mate cinnamon budgie i3" "127|$all|unknown" "127|${all/ xfce4-session/}|xfce" \
    "1||unknown" "255|$all|unknown" "255|cinnamon|unknown" "127||unknown"; do
    IFS='|' read -r rc names want <<<"$item"
    : >"$bin/calls"
    got="$(PATH="$bin:$PATH" PACMAN_CALLS="$bin/calls" RC="$rc" NAMES="$names" detect_de 2>&1)" || { echo "[$item]: status $?"; return 1; }
    [[ "${got//$'\n'/ }" == "$want" && "$(<"$bin/calls")" == "-T -- $all" ]] || { echo "[$item]: $got; calls: $(<"$bin/calls")"; return 1; }
  done
  got="$(PATH="$bin/none" detect_de 2>&1)" && [[ "$got" == unknown ]] || { echo "[no pacman]: $got"; return 1; }
}
if output="$(detect_once_case)"; then
  pass "detect_de asks pacman once and finds no desktop without pacman or with a broken database"
else
  fail "detect_de with one question (output=$output)"
fi

# Case 25: copy_dotfiles writes dotfiles to HOME without invoking sudo
no_sudo_home="$TMP_DIR/home_no_sudo"
mkdir -p "$no_sudo_home"

: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  set -e
  export PATH="$sudo_hard_fail_dir:$PATH"
  export HOME="$no_sudo_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma"
  copy_dotfiles "gnome"
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && -f "$no_sudo_home/.bash_profile" && -O "$no_sudo_home/.bash_profile" && -f "$no_sudo_home/.gpg-agent-kwallet" && -f "$no_sudo_home/.gpg-agent-gnome" && -x "$no_sudo_home/.wayland-session" && ! -e "$no_sudo_home/.xinitrc" && -z "$log_content" ]]; then
  pass "copy_dotfiles writes dotfiles to HOME without sudo"
else
  fail "copy_dotfiles without sudo (status=$status, log=$log_content, output=$output)"
fi

# Case 26: main prints check_root message when sudo is not installed
: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  export PATH="$no_sudo_path"
  export USER="${USER:-testuser}"
  main --de i3
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"sudo is required but not installed. Please install sudo and re-run."* &&
  "$output" == *"su -c 'pacman -S sudo'"* && "$output" != *"command not found"* && -z "$log_content" &&
  "$output" != *"Install stopped during"* ]]; then
  pass "main prints check_root message when sudo is not installed"
else
  fail "main without sudo installed (status=$status, output=$output, log=$log_content)"
fi

# Case 27: main rejects root via check_root and names the effective user in the wheel hint after a failed sudo -v
if [[ $can_unshare -eq 0 ]]; then
  skip "main rejects running as root via check_root (unshare -r unavailable)"
else
  : >"$STUB_LOG"
  root_run_dir="$TMP_DIR/root_run"
  root_run_report=""
  mkdir -p "$root_run_dir"
  for root_run_args in "" "--de i3"; do
    read -r -a root_run_args <<<"$root_run_args"
    printf '1000\n' >"$root_run_dir/owner-uid"
    set +e
    output="$(MACHINE_OWNER_FILE="$root_run_dir/owner-uid" unshare -r bash "$REPO_ROOT/install.sh" "${root_run_args[@]}" 2>&1)"
    status=$?
    set -e
    # A lock file of root would keep the owner out.
    [[ $status -eq 1 && "$output" == *"Do not run this script as root. Please run as a regular user."* && ! -s "$STUB_LOG" &&
      "$output" != *"Install stopped during"* && ! -e "$root_run_dir/lock" ]] ||
      root_run_report+=" [${root_run_args[*]}: status=$status, lock=$(ls "$root_run_dir"), log=$(<"$STUB_LOG"), output=$output]"
  done
  if [[ -z "$root_run_report" ]]; then
    pass "main rejects running as root via check_root, before it touches the owner's lock"
  else
    fail "main root check:$root_run_report"
  fi
fi

id_user_check_dir="$TMP_DIR/id_user_check"
mkdir -p "$id_user_check_dir"
cat >"$id_user_check_dir/id" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-un" ]]; then
  echo "plainuser"
elif [[ "${1:-}" == "-nG" ]]; then
  if [[ "${2:-}" == "wheeluser" ]]; then
    echo "users wheel"
  else
    echo "users"
  fi
else
  echo "1000"
fi
EOF
chmod +x "$id_user_check_dir/id"

: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  export PATH="$id_user_check_dir:$sudo_fail_dir:$STUB_BIN:$PATH"
  export USER="wheeluser"
  export SUDO_USER="wheeluser"
  main --de i3
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"ERROR: Failed to authenticate with sudo."* &&
  "$output" == *"User 'plainuser' is not in the 'wheel' group."* && "$output" == *"uncomment %wheel ALL=(ALL:ALL) ALL"* &&
  "$output" == *"su -c 'usermod -aG wheel plainuser'"* && "$output" != *"sudo usermod"* && -z "$log_content" &&
  "$output" != *"Install stopped during"* ]]; then
  pass "main names the effective user in the wheel hint when sudo -v fails"
else
  fail "main wheel hint with SUDO_USER set (status=$status, output=$output, log=$log_content)"
fi

# A user outside wheel installs when sudoers grants sudo another way: sudo -v decides, not the group.
: >"$STUB_LOG"
set +e
output="$(USER=plainuser run_main_with_stubs "$id_user_check_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == *"sudo -v"* && "$log_content" == *"copy_dotfiles i3"* && "$output" != *"'wheel' group"* ]]; then
  pass "main installs for a user outside wheel when sudo -v succeeds"
else
  fail "main outside wheel with working sudo (status=$status, log=$log_content, output=$output)"
fi

# Case 28: configure_pam preserves every original line when LOGIN_FILE lacks a trailing newline
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
printf '%s' '#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
session    include      system-local-login
password   include      system-local-login' >"$LOGIN_FILE"
configure_pam "gnome" 2>/dev/null
no_nl_content="$(cat "$LOGIN_FILE")"
if grep -Fqx "#%PAM-1.0" "$LOGIN_FILE" &&
  grep -Fqx "auth       requisite    pam_nologin.so" "$LOGIN_FILE" &&
  grep -Fqx "auth       include      system-local-login" "$LOGIN_FILE" &&
  grep -Fqx "account    include      system-local-login" "$LOGIN_FILE" &&
  grep -Fqx "session    include      system-local-login" "$LOGIN_FILE" &&
  grep -Fqx "password   include      system-local-login" "$LOGIN_FILE" &&
  grep -Eq '^auth[[:space:]]+\[default=ignore\][[:space:]]+pam_gnome_keyring\.so$' "$LOGIN_FILE" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so auto_start$' "$LOGIN_FILE"; then
  pass "configure_pam preserves every original line when LOGIN_FILE has no trailing newline"
else
  fail "configure_pam without trailing newline (content=$no_nl_content)"
fi

# Case 29: configure_pam appends active rules even when commented module lines exist
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
echo "# auth optional pam_gnome_keyring.so" >>"$LOGIN_FILE"
echo "# session optional pam_kwallet5.so force_run" >>"$LOGIN_FILE"
configure_pam "gnome" 2>/dev/null
gnome_commented_content="$(cat "$LOGIN_FILE")"
configure_pam "plasma" 2>/dev/null
commented_content="$(cat "$LOGIN_FILE")"
if grep -Eq '^auth[[:space:]]+\[default=ignore\][[:space:]]+pam_gnome_keyring\.so$' <<<"$gnome_commented_content" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so auto_start$' <<<"$gnome_commented_content" &&
  ! grep -Eq '^[[:space:]]*-?(auth|session)[[:space:]].*pam_gnome_keyring\.so' "$LOGIN_FILE" &&
  grep -Eq '^auth[[:space:]]+\[default=ignore\][[:space:]]+pam_kwallet5\.so$' "$LOGIN_FILE" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_kwallet5\.so force_run$' "$LOGIN_FILE"; then
  pass "configure_pam appends active rules when only commented module lines exist"
else
  fail "configure_pam with commented module lines (content=$commented_content)"
fi

# Zero-padded menu numbers are read as decimal, not octal
for padded in "05:lxqt" "08:cinnamon"; do
  set +e
  output="$(prompt_de_selection <<<"${padded%%:*}" 2>/dev/null)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == "${padded#*:}" ]]; then
    pass "prompt_de_selection maps ${padded%%:*} to ${padded#*:}"
  else
    fail "prompt_de_selection ${padded%%:*} (status=$status, output=$output)"
  fi
done

# Case 30: uninstall.sh preserves restored originals on second run, keeps edited/foreign dotfiles, and never overwrites .lightxdm-removed
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh preserves restored/edited dotfiles and existing .lightxdm-removed (unshare -r unavailable)"
else
  twice_home="$TMP_DIR/home_uninstall_twice"
  mkdir -p "$twice_home"
  echo "# user original bash_profile" >"$twice_home/.bash_profile"
  echo "# user original xinitrc" >"$twice_home/.xinitrc"
  (
    export HOME="$twice_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "xfce" 2>/dev/null
  )
  set +e
  output1="$(TARGET_HOME="$twice_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status1=$?
  output2="$(TARGET_HOME="$twice_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status2=$?
  set -e
  twice_bash=""
  twice_xinit=""
  if [[ -f "$twice_home/.bash_profile" ]]; then
    twice_bash="$(cat "$twice_home/.bash_profile")"
  fi
  if [[ -f "$twice_home/.xinitrc" ]]; then
    twice_xinit="$(cat "$twice_home/.xinitrc")"
  fi
  if [[ $status1 -eq 0 && $status2 -eq 0 ]] &&
    [[ "$twice_bash" == "# user original bash_profile" && "$twice_xinit" == "# user original xinitrc" ]] &&
    [[ ! -e "$twice_home/.bash_profile.lightxdm-removed" && ! -e "$twice_home/.xinitrc.lightxdm-removed" ]] &&
    [[ "$output2" == *"Keeping $twice_home/.bash_profile"* && "$output2" == *"Keeping $twice_home/.xinitrc"* ]]; then
    pass "uninstall.sh leaves restored .bash_profile and .xinitrc in place on second run"
  else
    fail "uninstall.sh second run (s1=$status1, s2=$status2, bash=$twice_bash, xinit=$twice_xinit, out1=$output1, out2=$output2)"
  fi

  edited_home="$TMP_DIR/home_edited_dotfiles"
  mkdir -p "$edited_home"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$edited_home/.bash_profile"
  echo "# user customization" >>"$edited_home/.bash_profile"
  echo "exec openbox-session" >"$edited_home/.xinitrc"
  expected_edited_bash="$(cat "$edited_home/.bash_profile")"
  set +e
  output="$(TARGET_HOME="$edited_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  actual_edited_bash=""
  actual_foreign_xinit=""
  if [[ -f "$edited_home/.bash_profile" ]]; then
    actual_edited_bash="$(cat "$edited_home/.bash_profile")"
  fi
  if [[ -f "$edited_home/.xinitrc" ]]; then
    actual_foreign_xinit="$(cat "$edited_home/.xinitrc")"
  fi
  if [[ $status -eq 0 && "$actual_edited_bash" == "$expected_edited_bash" && "$actual_foreign_xinit" == "exec openbox-session" ]] &&
    [[ ! -e "$edited_home/.bash_profile.lightxdm-removed" && ! -e "$edited_home/.xinitrc.lightxdm-removed" ]] &&
    [[ "$output" == *"Keeping $edited_home/.bash_profile"* && "$output" == *"Keeping $edited_home/.xinitrc"* ]]; then
    pass "uninstall.sh never moves user-edited or foreign dotfiles"
  else
    fail "uninstall.sh edited/foreign dotfiles (status=$status, output=$output)"
  fi

  removed_home="$TMP_DIR/home_existing_removed"
  mkdir -p "$removed_home"
  echo "# previous removed bash_profile" >"$removed_home/.bash_profile.lightxdm-removed"
  echo "# previous removed xinitrc" >"$removed_home/.xinitrc.lightxdm-removed"
  (
    export HOME="$removed_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "xfce" 2>/dev/null
  )
  set +e
  output="$(TARGET_HOME="$removed_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  prev_bash=""
  prev_xinit=""
  if [[ -f "$removed_home/.bash_profile.lightxdm-removed" ]]; then
    prev_bash="$(cat "$removed_home/.bash_profile.lightxdm-removed")"
  fi
  if [[ -f "$removed_home/.xinitrc.lightxdm-removed" ]]; then
    prev_xinit="$(cat "$removed_home/.xinitrc.lightxdm-removed")"
  fi
  if [[ $status -eq 0 && ! -e "$removed_home/.bash_profile" && ! -e "$removed_home/.xinitrc" && "$prev_bash" == "# previous removed bash_profile" && "$prev_xinit" == "# previous removed xinitrc" ]]; then
    pass "uninstall.sh never overwrites existing .lightxdm-removed files"
  else
    fail "uninstall.sh existing .lightxdm-removed (status=$status, bash=$prev_bash, xinit=$prev_xinit, output=$output)"
  fi
fi

# Case 31: install.sh and uninstall.sh handle -h/--help (exit 0) and unknown args (exit 1) with no side effects
echo "# untouched login" >"$LOGIN_FILE"
echo "# backup login" >"${LOGIN_FILE}.lightxdm.bak"
help_dir="$TMP_DIR/help_getty.d"
mkdir -p "$help_dir"
help_autologin="$help_dir/lightxdm-autologin.conf"
echo "[Service]" >"$help_autologin"
help_override="$help_dir/override.conf"
echo "[Service]" >"$help_override"
help_polkit="$TMP_DIR/help_polkit.rules"
echo "// rule" >"$help_polkit"

for flag in --help -h; do
  : >"$STUB_LOG"
  set +e
  output="$(HOME="$help_home" bash "$REPO_ROOT/install.sh" "$flag" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  help_options_ok=1
  for help_word in --de --list-packages --no-packages --no-keyring --from-session --update /etc/pam.d/login "display managers" uninstall.sh; do
    [[ "$output" == *"$help_word"*"$help_word"* || ( "$help_word" != --* && "$output" == *"$help_word"* ) ]] || help_options_ok=0
  done
  if [[ $status -eq 0 && "$output" == *"Usage:"* && $help_options_ok -eq 1 && -z "$log_content" &&
    "$output" != *"Install stopped during"* && "$output" != *"$recovery_hint"* ]] &&
    [[ "$(cat "$help_home/.bash_profile")" == "# untouched bash_profile" ]] &&
    [[ "$(cat "$LOGIN_FILE")" == "# untouched login" ]]; then
    pass "install.sh $flag prints usage and the effect of every option, exits 0, and changes nothing"
  else
    fail "install.sh $flag (status=$status, output=$output, log=$log_content)"
  fi
done

: >"$STUB_LOG"
set +e
output="$(HOME="$help_home" bash "$REPO_ROOT/install.sh" --unknown 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == "=> Unknown option: --unknown. See $CMD_INSTALL --help" && -z "$log_content" ]] &&
  [[ "$(cat "$help_home/.bash_profile")" == "# untouched bash_profile" ]] &&
  [[ "$(cat "$LOGIN_FILE")" == "# untouched login" ]]; then
  pass "install.sh rejects unknown argument in one line and exits 1"
else
  fail "install.sh --unknown (status=$status, output=$output, log=$log_content)"
fi

for flag in --help -h "--help --dry-run" "--keyring-only --json -h"; do
  read -r -a help_argv <<<"$flag"
  : >"$STUB_LOG"
  set +e
  output="$(TARGET_HOME="$help_home" OVERRIDE_DIR="$help_dir" POLKIT_RULE="$help_polkit" "${uninstall_runner[@]}" "${help_argv[@]}" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && "$output" == *"Usage:"* && -z "$log_content" ]] &&
    [[ -f "${LOGIN_FILE}.lightxdm.bak" && "$(cat "$LOGIN_FILE")" == "# untouched login" ]] &&
    [[ -f "$help_autologin" && -f "$help_override" && -f "$help_polkit" ]] &&
    [[ -f "$help_home/.bash_profile.lightxdm.bak" && "$(cat "$help_home/.bash_profile")" == "# untouched bash_profile" ]]; then
    pass "uninstall.sh $flag prints usage, exits 0, and changes nothing"
  else
    fail "uninstall.sh $flag (status=$status, output=$output, log=$log_content)"
  fi
done

: >"$STUB_LOG"
set +e
output="$(TARGET_HOME="$help_home" OVERRIDE_DIR="$help_dir" POLKIT_RULE="$help_polkit" "${uninstall_runner[@]}" --unknown 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == "=> Unknown option: --unknown. See $CMD_UNINSTALL --help" && -z "$log_content" ]] &&
  [[ -f "${LOGIN_FILE}.lightxdm.bak" && "$(cat "$LOGIN_FILE")" == "# untouched login" ]] &&
  [[ -f "$help_autologin" && -f "$help_override" && -f "$help_polkit" ]] &&
  [[ -f "$help_home/.bash_profile.lightxdm.bak" && "$(cat "$help_home/.bash_profile")" == "# untouched bash_profile" ]]; then
  pass "uninstall.sh rejects unknown argument in one line and exits 1"
else
  fail "uninstall.sh --unknown (status=$status, output=$output, log=$log_content)"
fi

# uninstall.sh refuses an unknown option and --json without --dry-run before touching anything.
guard_io="$TMP_DIR/uninstall_guard_io"
mkdir -p "$guard_io"
guard_fingerprint() {
  find "$TMP_DIR" -path "$guard_io" -prune -o -printf '%P %y %s %m %T@ %l\n' | LC_ALL=C sort
}
guard_cases=(
  "--json requires --dry-run.|--json"
  "Unknown option: --keyring-ony.|--dry-run --keyring-ony"
  "Unknown option: --bogus.|--bogus --help"
)
for guard_case in "${guard_cases[@]}"; do
  guard_message="${guard_case%%|*}"
  read -r -a guard_args <<<"${guard_case#*|}"
  : >"$STUB_LOG"
  guard_before="$(guard_fingerprint)"
  set +e
  TARGET_HOME="$help_home" OVERRIDE_DIR="$help_dir" POLKIT_RULE="$help_polkit" \
    "${uninstall_runner[@]}" "${guard_args[@]}" >"$guard_io/stdout" 2>"$guard_io/stderr"
  status=$?
  set -e
  guard_after="$(guard_fingerprint)"
  guard_stdout="$(cat "$guard_io/stdout")"
  guard_stderr="$(cat "$guard_io/stderr")"
  log_content="$(cat "$STUB_LOG")"
  guard_changed=no
  [[ "$guard_after" == "$guard_before" ]] || guard_changed=yes
  if [[ $status -eq 1 && -z "$guard_stdout" && "$guard_stderr" == "=> $guard_message See $CMD_UNINSTALL --help" &&
    -z "$log_content" && $guard_changed == no ]]; then
    pass "uninstall.sh ${guard_args[*]} refuses with '$guard_message', exits 1, and changes nothing"
  else
    fail "uninstall.sh ${guard_args[*]} (status=$status, stdout=$guard_stdout, stderr=$guard_stderr, log=$log_content, changed=$guard_changed)"
  fi
done
rm -rf "$guard_io"
# A repeated option without a value counts once.
guard_once="$(TARGET_HOME="$help_home" OVERRIDE_DIR="$help_dir" POLKIT_RULE="$help_polkit" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run --keyring-only --json 2>&1)" || guard_once="rc=$?"
guard_twice="$(TARGET_HOME="$help_home" OVERRIDE_DIR="$help_dir" POLKIT_RULE="$help_polkit" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run --keyring-only --json --json --keyring-only --dry-run 2>&1)" || guard_twice="rc=$?"
if [[ "$guard_once" == "{"* && "$guard_twice" == "$guard_once" ]]; then
  pass "uninstall.sh accepts a repeated option"
else
  fail "uninstall.sh with repeated options (once=$guard_once, twice=$guard_twice)"
fi

# Case 32: enable-autologin.sh warns when LOGIN_FILE has active keyring PAM lines and stays quiet otherwise
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh keyring PAM warning check (unshare -r unavailable)"
else
  rm -rf "$autologin_dir"
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  echo "# auth       [default=ignore]   pam_kwallet5.so" >>"$LOGIN_FILE"
  echo "# session    optional   pam_gnome_keyring.so auto_start" >>"$LOGIN_FILE"
  set +e
  out_no_keyring="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" 2>&1)"
  status_no_keyring=$?
  set -e

  rm -rf "$autologin_dir"
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  configure_pam "plasma" 2>/dev/null
  set +e
  out_kwallet="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" 2>&1)"
  status_kwallet=$?
  set -e

  rm -rf "$autologin_dir"
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  configure_pam "gnome" 2>/dev/null
  set +e
  out_gkr="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" 2>&1)"
  status_gkr=$?
  set -e

  if [[ $status_no_keyring -eq 0 && "$out_no_keyring" != *"Warning:"* && "$out_no_keyring" != *"will not unlock"* ]] &&
    [[ $status_kwallet -eq 0 && "$out_kwallet" == *"Warning:"* && "$out_kwallet" == *"will not unlock automatically with autologin"* && "$out_kwallet" == *"empty"* ]] &&
    [[ $status_gkr -eq 0 && "$out_gkr" == *"Warning:"* && "$out_gkr" == *"will not unlock automatically with autologin"* && "$out_gkr" == *"empty"* ]]; then
    pass "enable-autologin.sh warns only when active PAM keyring lines are present"
  else
    fail "enable-autologin.sh keyring warning (no_kr=$status_no_keyring:$out_no_keyring | kw=$status_kwallet:$out_kwallet | gkr=$status_gkr:$out_gkr)"
  fi
fi

# Case 33: uninstall.sh removes unmodified lightXDM dotfiles when cmp is absent from PATH
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes unmodified dotfiles without cmp in PATH (unshare -r unavailable)"
else
  no_cmp_bin="$TMP_DIR/no_cmp_bin"
  mkdir -p "$no_cmp_bin"
  for tool in bash dirname cp rm mv sha256sum sed tail cat grep mktemp readlink tee stat flock getent setpriv env rmdir; do
    ln -sf "$(command -v "$tool")" "$no_cmp_bin/$tool"
  done
  ln -sf "$STUB_BIN/systemctl" "$no_cmp_bin/systemctl"

  no_cmp_home="$TMP_DIR/home_no_cmp"
  mkdir -p "$no_cmp_home"
  (
    export HOME="$no_cmp_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "xfce" 2>/dev/null
    copy_dotfiles "plasma" 2>/dev/null
  )
  unshare_bin="$(command -v unshare)"
  set +e
  output="$(PATH="$no_cmp_bin" TARGET_HOME="$no_cmp_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" "$unshare_bin" -r "$no_cmp_bin/bash" "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$no_cmp_home/.bash_profile" && ! -e "$no_cmp_home/.xinitrc" && ! -e "$no_cmp_home/.wayland-session" ]] &&
    [[ ! -e "$no_cmp_home/.bash_profile.lightxdm-removed" && ! -e "$no_cmp_home/.xinitrc.lightxdm-removed" && ! -e "$no_cmp_home/.wayland-session.lightxdm-removed" ]] &&
    [[ "$output" != *"command not found"* ]]; then
    pass "uninstall.sh removes unmodified dotfiles without cmp in PATH"
  else
    fail "uninstall.sh without cmp (status=$status, output=$output)"
  fi
fi

# Case 34: uninstall.sh refuses early when no target user can be resolved, leaving PAM, override, and Polkit rule untouched, and succeeds via SUDO_USER
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh refuses when target user is unknown and leaves PAM, override, and rule untouched (unshare -r unavailable)"
else
  refuse_dir="$TMP_DIR/refuse_uninstall"
  mkdir -p "$refuse_dir"
  refuse_autologin="$refuse_dir/lightxdm-autologin.conf"
  refuse_override="$refuse_dir/override.conf"
  refuse_polkit="$refuse_dir/49-nopasswd.rules"
  refuse_legacy_content="[Service]"$'\n'"ExecStart="$'\n'"ExecStart=-/usr/bin/agetty --autologin stubuser --noclear %I \$TERM"
  echo "$refuse_legacy_content" >"$refuse_autologin"
  echo "$refuse_legacy_content" >"$refuse_override"
  echo "// rule" >"$refuse_polkit"

  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  stock_login="$(cat "$LOGIN_FILE")"
  configure_pam "plasma" 2>/dev/null
  configured_login="$(cat "$LOGIN_FILE")"

  : >"$STUB_LOG"
  set +e
  output_unset="$(
    unset TARGET_HOME SUDO_USER
    OVERRIDE_DIR="$refuse_dir" POLKIT_RULE="$refuse_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status_unset=$?
  output_bad_user="$(
    unset TARGET_HOME
    SUDO_USER="nonexistent_lightxdm_user_99999" OVERRIDE_DIR="$refuse_dir" POLKIT_RULE="$refuse_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status_bad_user=$?
  output_dash_user="$(
    unset TARGET_HOME
    SUDO_USER="-V" OVERRIDE_DIR="$refuse_dir" POLKIT_RULE="$refuse_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status_dash_user=$?
  set -e
  log_content="$(cat "$STUB_LOG")"

  if [[ $status_unset -eq 1 && "$output_unset" == *"sudo"* && "$output_unset" == *"TARGET_HOME"* ]] &&
    [[ $status_bad_user -eq 1 && "$output_bad_user" == *"sudo"* && "$output_bad_user" == *"TARGET_HOME"* ]] &&
    [[ $status_dash_user -eq 1 && "$output_dash_user" == *"sudo"* && "$output_dash_user" == *"TARGET_HOME"* ]] &&
    [[ -f "${LOGIN_FILE}.lightxdm.bak" && "$(cat "${LOGIN_FILE}.lightxdm.bak")" == "$stock_login" ]] &&
    [[ "$(cat "$LOGIN_FILE")" == "$configured_login" ]] &&
    [[ -f "$refuse_autologin" && "$(cat "$refuse_autologin")" == "$refuse_legacy_content" ]] &&
    [[ -f "$refuse_override" && "$(cat "$refuse_override")" == "$refuse_legacy_content" ]] &&
    [[ -f "$refuse_polkit" && "$(cat "$refuse_polkit")" == "// rule" ]] &&
    [[ -z "$log_content" ]]; then
    pass "uninstall.sh exits 1 without changes when target user cannot be resolved"
  else
    fail "uninstall.sh early refusal (s_unset=$status_unset:$output_unset | s_bad=$status_bad_user:$output_bad_user | s_dash=$status_dash_user:$output_dash_user | log=$log_content)"
  fi

  sudo_user_home="$refuse_dir/sudo_home"
  mkdir -p "$sudo_user_home"
  echo "# original bash_profile" >"$sudo_user_home/.bash_profile"
  (
    export HOME="$sudo_user_home"
    export USER="stubuser"
    copy_dotfiles "plasma" 2>/dev/null
  )
  getent_stub_dir="$refuse_dir/bin"
  mkdir -p "$getent_stub_dir"
  cat >"$getent_stub_dir/getent" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "passwd" && ( "\${2:-}" == "stubuser" || "\${2:-}" == "root" ) ]]; then
  uid=1000
  [[ "\$2" != "root" ]] || uid=0
  echo "\$2:x:\$uid:1000::${sudo_user_home}:/bin/bash"
  exit 0
fi
exit 2
EOF
  chmod +x "$getent_stub_dir/getent"

  refuse_files=("$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$refuse_autologin" "$refuse_override" "$refuse_polkit"
    "$sudo_user_home/.bash_profile" "$sudo_user_home/.bash_profile.lightxdm.bak"
    "$sudo_user_home/.wayland-session" "$sudo_user_home/.gpg-agent-kwallet")
  before_refusal="$(sha256sum "${refuse_files[@]}")"
  for bad_target in missing_home root; do
    : >"$STUB_LOG"
    expected_message="Target home directory does not exist"
    set +e
    if [[ "$bad_target" == "missing_home" ]]; then
      output="$(TARGET_HOME="$refuse_dir/missing_home" OVERRIDE_DIR="$refuse_dir" POLKIT_RULE="$refuse_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
      status=$?
    else
      expected_message="Refusing to uninstall for root"
      output="$(
        unset TARGET_HOME
        PATH="$getent_stub_dir:$PATH" SUDO_USER=root OVERRIDE_DIR="$refuse_dir" POLKIT_RULE="$refuse_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
      )"
      status=$?
    fi
    set -e
    after_refusal="$(sha256sum "${refuse_files[@]}" 2>/dev/null || true)"
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -eq 1 && "$output" == *"$expected_message"* && "$after_refusal" == "$before_refusal" ]] &&
      [[ ! -e "$refuse_dir/missing_home" && -z "$log_content" ]]; then
      pass "uninstall.sh refuses $bad_target without changing any files"
    else
      fail "uninstall.sh refuses $bad_target (status=$status, output=$output, log=$log_content)"
    fi
  done

  : >"$STUB_LOG"
  set +e
  output_sudo="$(
    unset TARGET_HOME
    PATH="$getent_stub_dir:$PATH" SUDO_USER="stubuser" OVERRIDE_DIR="$refuse_dir" POLKIT_RULE="$refuse_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status_sudo=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status_sudo -eq 0 && "$(cat "$LOGIN_FILE")" == "$stock_login" && ! -e "${LOGIN_FILE}.lightxdm.bak" ]] &&
    [[ ! -e "$refuse_autologin" && ! -e "$refuse_override" && "$log_content" == *"systemctl daemon-reload"* ]] &&
    [[ -f "$refuse_polkit" && "$(cat "$refuse_polkit")" == "// rule" && "$output_sudo" == *"Keeping $refuse_polkit"* ]] &&
    [[ "$(cat "$sudo_user_home/.bash_profile")" == "# original bash_profile" && ! -e "$sudo_user_home/.bash_profile.lightxdm.bak" ]] &&
    [[ ! -e "$sudo_user_home/.wayland-session" && ! -e "$sudo_user_home/.wayland-session.lightxdm-removed" && ! -e "$sudo_user_home/.gpg-agent-kwallet" ]]; then
    pass "uninstall.sh resolves TARGET_HOME from SUDO_USER and completes full uninstall"
  else
    fail "uninstall.sh SUDO_USER resolution (status=$status_sudo, output=$output_sudo, log=$log_content)"
  fi
fi

# Case 34a: the harness getent never hands out the home folder of the person who runs the suite, so a root-like
# uninstall inside the suite cannot reach it. A second folder of the suite stands for that home and the account has a
# name the host does not know: whatever the stub does wrong, no lookup by that name gives a folder outside the suite.
acct_dir="$TMP_DIR/suite_account"
acct_home="$acct_dir/home"
acct_real="$acct_dir/real"
acct_name=lightxdm_suite_owner
mkdir -p "$acct_home" "$acct_real"
ln -s real "$acct_dir/link"
acct_other="lightxdm_suite_other:x:$((UID + 1)):100::/nonexistent/other:/usr/bin/fish"
cat >"$acct_dir/getent" <<EOF
#!/usr/bin/env bash
[[ "\$1" == passwd ]] || exit 2
shift
[[ \$# -gt 0 ]] || set -- lightxdm_suite_other $acct_name
rc=0
for key do
  case "\$key" in
    $acct_name | $UID) echo '$acct_name:x:$UID:100:Suite Owner:$acct_real:/usr/bin/zsh' ;;
    lightxdm_suite_other) echo '$acct_other' ;;
    *) rc=2 ;;
  esac
done
exit "\$rc"
EOF
chmod +x "$acct_dir/getent"
acct_lookup() {
  env -u TARGET_HOME "$1" STUB_GETENT_HOST="$acct_dir/getent" "$STUB_BIN/getent" passwd "${@:2}"
}
while IFS='|' read -r acct_label acct_keys acct_env acct_want acct_want_rc; do
  read -r -a acct_args <<<"$acct_keys"
  acct_want="$acct_name:x:$UID:100:Suite Owner:$acct_want:/bin/bash"
  [[ ${#acct_args[@]} -eq 1 ]] || acct_want="$acct_other"$'\n'"$acct_want"
  acct_rc=0
  acct_out="$(acct_lookup "$acct_env" "${acct_args[@]}")" || acct_rc=$?
  if [[ "$acct_out" == "$acct_want" && $acct_rc -eq $acct_want_rc ]]; then
    pass "harness getent hides the home of the account that runs the suite ($acct_label)"
  else
    fail "harness getent $acct_label (rc=$acct_rc, out=$acct_out, want=$acct_want)"
  fi
done <<EOF
by name|$acct_name|HOME=$acct_home|$acct_home|0
by UID|$UID|HOME=$acct_home|$acct_home|0
whole list||HOME=$acct_home|$acct_home|0
several keys, one unknown|lightxdm_suite_other $acct_name lightxdm_suite_none|HOME=$acct_home|$acct_home|2
HOME unset|$acct_name|-uHOME|/nonexistent|0
HOME empty|$acct_name|HOME=|/nonexistent|0
HOME is that home|$acct_name|HOME=$acct_real|/nonexistent|0
HOME is a link to that home|$acct_name|HOME=$acct_dir/link|/nonexistent|0
EOF

if [[ $can_unshare -eq 0 || $EUID -eq 0 ]]; then
  skip "a root-like uninstall for the account that runs the suite cleans the test home only (needs unshare -r as a regular user)"
else
  for acct_folder in "$acct_home" "$acct_real"; do
    echo "# original bash_profile" >"$acct_folder/.bash_profile"
    echo marker >"$acct_folder/marker"
    (
      export HOME="$acct_folder"
      copy_dotfiles plasma 2>/dev/null
    )
  done
  acct_real_state() {
    find "$acct_real" -printf '%P %y %m %s %T@ %l\n' -type f -exec sha256sum {} \; | LC_ALL=C sort
  }
  acct_before="$(acct_real_state)"
  acct_rc=0
  acct_out="not run: the harness getent names a home outside $acct_dir"
  # Run nothing as root while an answer about this account points anywhere else.
  if [[ "$(acct_lookup HOME="$acct_home" "$acct_name" | cut -d: -f6)" == "$acct_dir"/* &&
    "$(acct_lookup HOME="$acct_home" "$UID" | cut -d: -f6)" == "$acct_dir"/* ]]; then
    acct_out="$(env -u TARGET_HOME HOME="$acct_home" USER="$acct_name" SUDO_USER="$acct_name" PATH="$STUB_BIN:$PATH" \
      STUB_GETENT_HOST="$acct_dir/getent" OVERRIDE_DIR="$acct_dir/getty.d" POLKIT_RULE="$acct_dir/polkit.rules" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)" || acct_rc=$?
  fi
  if [[ $acct_rc -eq 0 && "$(acct_real_state)" == "$acct_before" && -f "$acct_real/marker" && -f "$acct_real/.wayland-session" &&
    ! -e "$acct_home/.wayland-session" && "$(<"$acct_home/.bash_profile")" == "# original bash_profile" ]]; then
    pass "a root-like uninstall for the account that runs the suite cleans the test home only"
  else
    fail "root-like uninstall for the account that runs the suite (rc=$acct_rc, real home before=$acct_before after=$(acct_real_state), output=$acct_out)"
  fi
fi

# Case 34b: record the effective UID and GID of mutations on each side of the uninstall privilege change.
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh runs home cleanup as the target and system restoration as root (unshare -r unavailable)"
else
  identity_dir="$TMP_DIR/uninstall_identity"
  identity_home="$identity_dir/user home"
  identity_state="$identity_home/.local/state/lightxdm"
  mkdir -p "$identity_dir/bin" "$identity_dir/etc"
  cat >"$identity_dir/bin/getent" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == passwd ]] || exit 2
case "$2" in
  desktop | 1000) printf 'desktop:x:1000:%s::%s/user home:/bin/bash\n' "${STUB_DESKTOP_GID:-2001}" "${0%/bin/*}" ;;
  invoker) printf 'invoker:x:3000:3000::%s:/bin/bash\n' "${0%/bin/*}/invoker" ;;
  0) printf 'root:x:0:0::/root:/bin/bash\n' ;;
  *) exit 2 ;;
esac
EOF
  cat >"$identity_dir/bin/record" <<'EOF'
#!/usr/bin/env bash
dir="${0%/bin/*}"
tool="${0##*/}"
scope=system
for arg do
  [[ "$arg" != *"$dir/user home/"* ]] || scope=home
done
# Keep one line per call: an inline awk program as the last argument spans several lines.
printf '%s %s:%s %s %s\n' "$scope" "$EUID" "$(command -p id -g)" "$tool" "${!#%%$'\n'*}" >>"$dir/ids"
[[ "$tool ${!#}" != "$(<"$dir/fail-on")" ]] || exit 42
PATH="${PATH#"${0%/*}:"}"
exec "$tool" "$@"
EOF
  chmod +x "$identity_dir/bin/"{getent,record}
  for tool in awk mktemp chmod chown cp mv rm rmdir systemctl; do
    ln -s record "$identity_dir/bin/$tool"
  done
  for identity_case in explicit sudo unknown root root-group unreadable-hook hook dotfile state; do
    rm -rf -- "$identity_home"
    mkdir -p "$identity_home/zsh" "$identity_state"
    printf '%s\n' '# keep' '# >>> lightXDM TTY1 auto-start >>>' 'managed' '# <<< lightXDM TTY1 auto-start <<<' >"$identity_home/zsh/.zprofile"
    printf 'edited\n' >"$identity_home/.bash_profile"
    printf 'original\n' >"$identity_home/.bash_profile.lightxdm.bak"
    : >"$identity_home/.bash_profile.lightxdm-new"
    printf 'zsh/.zprofile\n' >"$identity_state/installed-shell-hooks"
    printf 'auth include system-local-login\n' >"$identity_dir/etc/login.lightxdm.bak"
    printf 'stock Polkit\n' >"$identity_dir/etc/polkit.lightxdm.bak"
    printf 'sddm.service\n' >"$identity_dir/etc/dm"
    : >"$identity_dir/ids"
    : >"$STUB_LOG"
    failed_operation=""
    identity_target=(TARGET_HOME="$identity_home" SUDO_USER=invoker)
    case "$identity_case" in
      sudo) identity_target=(-u TARGET_HOME SUDO_USER=desktop) ;;
      unknown) identity_target+=(STUB_HOME_UID=98765) ;;
      root) identity_target+=(STUB_HOME_UID=0) ;;
      root-group) identity_target+=(STUB_DESKTOP_GID=0) ;;
      unreadable-hook) chmod 000 "$identity_home/zsh/.zprofile" ;;
      hook) failed_operation="mv $identity_home/zsh/.zprofile" ;;
      dotfile) failed_operation="rm $identity_home/.bash_profile.lightxdm-new" ;;
      state) failed_operation="rmdir $identity_state" ;;
    esac
    printf '%s\n' "$failed_operation" >"$identity_dir/fail-on"
    rc=0
    output="$(env "${identity_target[@]}" PATH="$identity_dir/bin:$PATH" OVERRIDE_DIR="$identity_dir/etc/getty.d" \
      LOGIN_FILE="$identity_dir/etc/login" POLKIT_RULE="$identity_dir/etc/polkit" DM_STATE_FILE="$identity_dir/etc/dm" \
      GNOME_SESSION_TYPE_DEST="$identity_dir/etc/gnome" PAM_LOGIN_BASE_STATE="$identity_dir/etc/base" PAM_KEYRING_STATE="$identity_dir/etc/keyring" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)" || rc=$?
    ids="$(cat "$identity_dir/ids")"
    case "$identity_case" in
      explicit | sudo)
        if [[ $rc -eq 0 && "$ids" == *"home 1000:2001 mktemp "* && "$ids" == *"home 1000:2001 mv $identity_home/.bash_profile.lightxdm-edited"* &&
          "$ids" == *"home 1000:2001 rmdir $identity_state"* && "$ids" == *"system 0:0 mv $identity_dir/etc/login"* &&
          "$ids" == *"system 0:0 mv $identity_dir/etc/polkit"* && "$ids" == *"system 0:0 systemctl sddm.service"* &&
          "$(<"$identity_home/zsh/.zprofile")" == '# keep' && "$(<"$identity_home/.bash_profile")" == original &&
          "$(<"$identity_home/.bash_profile.lightxdm-edited")" == edited && ! -e "$identity_state" ]] &&
          ! grep -Evq '^(home 1000:2001|system 0:0) ' "$identity_dir/ids"; then
          pass "uninstall.sh uses the $identity_case target UID and primary GID for every home mutation and root for system restoration"
        else
          fail "uninstall.sh $identity_case target identity (rc=$rc, ids=$ids, output=$output)"
        fi ;;
      unknown | root | root-group)
        if [[ $rc -ne 0 && -z "$ids" && "$output" == *"Could not resolve"* && -f "$identity_home/.bash_profile.lightxdm.bak" && -f "$identity_state/installed-shell-hooks" ]]; then
          pass "uninstall.sh refuses the $identity_case account before making changes"
        else
          fail "uninstall.sh $identity_case account (rc=$rc, ids=$ids, output=$output)"
        fi ;;
      unreadable-hook)
        if [[ $rc -eq 1 && ! -e "$identity_dir/etc/dm" && -f "$identity_state/installed-shell-hooks" &&
          "$output" == *"Cannot read $identity_home/zsh/.zprofile"*"Home cleanup did not finish"*"run the uninstall again"* &&
          "$output" != *"Uninstall complete."* ]] &&
          grep -Fxq 'systemctl enable sddm.service' "$STUB_LOG"; then
          pass "uninstall.sh re-enables the recorded display manager when a managed shell hook is unreadable"
        else
          fail "uninstall.sh unreadable shell hook (rc=$rc, log=$(cat "$STUB_LOG"), output=$output)"
        fi ;;
      *)
        expected_rc=42
        [[ "$identity_case" != hook ]] || expected_rc=1
        if [[ $rc -eq $expected_rc && -e "${failed_operation#* }" && ! -e "$identity_dir/etc/dm" && "$ids" == *"home 1000:2001 $failed_operation"* ]]; then
          pass "uninstall.sh propagates a $identity_case cleanup failure"
        else
          fail "uninstall.sh $identity_case (rc=$rc, ids=$ids, output=$output)"
        fi ;;
    esac
  done
fi

# Case 35: install_packages for gnome and lxde installs minimal session packages without gdm, lxdm, or bare group names
: >"$STUB_LOG"
set +e
out_gnome="$(install_packages "gnome" 2>&1)"
status_gnome=$?
out_lxde="$(install_packages "lxde" 2>&1)"
status_lxde=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status_gnome -eq 0 && $status_lxde -eq 0 ]] &&
  [[ "$log_content" == *"gnome-shell gnome-session gnome-control-center nautilus gnome-terminal gnome-keyring"* ]] &&
  [[ "$log_content" == *"lxde-common lxsession lxpanel openbox pcmanfm lxterminal gnome-keyring"* ]] &&
  ! grep -Eq '(^|[[:space:]])(gdm|lxdm|gnome|lxde)([[:space:]]|$)' "$STUB_LOG"; then
  pass "install_packages for gnome and lxde avoids display managers and bare group names"
else
  fail "install_packages gnome/lxde minimal packages (s_gnome=$status_gnome:$out_gnome | s_lxde=$status_lxde:$out_lxde | log=$log_content)"
fi

# Case 36: symlinked and dangling-symlink dotfiles survive copy_dotfiles and uninstall.sh as the same links
symlink_home="$TMP_DIR/home_symlink_dotfiles"
mkdir -p "$symlink_home/dotfiles"
echo "# stow managed bash_profile" >"$symlink_home/dotfiles/bash_profile"
ln -s "$symlink_home/dotfiles/bash_profile" "$symlink_home/.bash_profile"
ln -s "$symlink_home/dotfiles/missing_xinitrc" "$symlink_home/.xinitrc"
(
  export HOME="$symlink_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "xfce" 2>/dev/null
  copy_dotfiles "gnome" 2>/dev/null
)
if [[ -L "$symlink_home/.bash_profile.lightxdm.bak" && "$(readlink "$symlink_home/.bash_profile.lightxdm.bak")" == "$symlink_home/dotfiles/bash_profile" ]] &&
  [[ -L "$symlink_home/.xinitrc.lightxdm.bak" && "$(readlink "$symlink_home/.xinitrc.lightxdm.bak")" == "$symlink_home/dotfiles/missing_xinitrc" ]] &&
  [[ -f "$symlink_home/.bash_profile" && ! -L "$symlink_home/.bash_profile" ]] &&
  [[ -f "$symlink_home/.xinitrc" && ! -L "$symlink_home/.xinitrc" ]] &&
  [[ "$(cat "$symlink_home/dotfiles/bash_profile")" == "# stow managed bash_profile" ]] &&
  [[ ! -e "$symlink_home/dotfiles/missing_xinitrc" ]]; then
  pass "copy_dotfiles backs up symlinked and dangling-symlink dotfiles as links without clobbering targets"
else
  fail "copy_dotfiles symlink backup"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh restores symlinked and dangling-symlink dotfiles (unshare -r unavailable)"
else
  set +e
  output="$(TARGET_HOME="$symlink_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 ]] &&
    [[ -L "$symlink_home/.bash_profile" && "$(readlink "$symlink_home/.bash_profile")" == "$symlink_home/dotfiles/bash_profile" ]] &&
    [[ "$(cat "$symlink_home/.bash_profile")" == "# stow managed bash_profile" ]] &&
    [[ -L "$symlink_home/.xinitrc" && ! -e "$symlink_home/.xinitrc" && "$(readlink "$symlink_home/.xinitrc")" == "$symlink_home/dotfiles/missing_xinitrc" ]] &&
    [[ ! -e "$symlink_home/.bash_profile.lightxdm.bak" && ! -L "$symlink_home/.bash_profile.lightxdm.bak" ]] &&
    [[ ! -e "$symlink_home/.xinitrc.lightxdm.bak" && ! -L "$symlink_home/.xinitrc.lightxdm.bak" ]]; then
    pass "uninstall.sh restores symlinked and dangling-symlink dotfiles with their original targets"
  else
    fail "uninstall.sh symlink dotfile restore (status=$status, output=$output)"
  fi
fi

# Case 37: repeated install/uninstall cycles on an empty home leave no lightXDM dotfiles behind
repeat_install_home="$TMP_DIR/home_repeat_install"
mkdir -p "$repeat_install_home"
(
  export HOME="$repeat_install_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma" 2>/dev/null
  copy_dotfiles "plasma" 2>/dev/null
  copy_dotfiles "xfce" 2>/dev/null
  copy_dotfiles "gnome" 2>/dev/null
)
if [[ ! -e "$repeat_install_home/.bash_profile.lightxdm.bak" && ! -L "$repeat_install_home/.bash_profile.lightxdm.bak" ]] &&
  [[ ! -e "$repeat_install_home/.wayland-session.lightxdm.bak" && ! -L "$repeat_install_home/.wayland-session.lightxdm.bak" ]] &&
  [[ ! -e "$repeat_install_home/.xinitrc.lightxdm.bak" && ! -L "$repeat_install_home/.xinitrc.lightxdm.bak" ]]; then
  pass "copy_dotfiles skips backing up unmodified lightXDM templates on repeated installs"
else
  fail "copy_dotfiles backed up its own template on repeated installs"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "repeated install/uninstall cycles leave no ~/.bash_profile or ~/.xinitrc (unshare -r unavailable)"
else
  set +e
  output="$(TARGET_HOME="$repeat_install_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 ]] &&
    [[ ! -e "$repeat_install_home/.bash_profile" && ! -L "$repeat_install_home/.bash_profile" ]] &&
    [[ ! -e "$repeat_install_home/.wayland-session" && ! -L "$repeat_install_home/.wayland-session" ]] &&
    [[ ! -e "$repeat_install_home/.xinitrc" && ! -L "$repeat_install_home/.xinitrc" ]] &&
    [[ ! -e "$repeat_install_home/.bash_profile.lightxdm.bak" && ! -e "$repeat_install_home/.wayland-session.lightxdm.bak" && ! -e "$repeat_install_home/.xinitrc.lightxdm.bak" ]] &&
    [[ ! -e "$repeat_install_home/.bash_profile.lightxdm-removed" && ! -e "$repeat_install_home/.wayland-session.lightxdm-removed" && ! -e "$repeat_install_home/.xinitrc.lightxdm-removed" ]] &&
    [[ ! -e "$repeat_install_home/.gpg-agent-kwallet" && ! -e "$repeat_install_home/.gpg-agent-gnome" ]]; then
    pass "install twice then uninstall on empty home leaves no ~/.bash_profile or ~/.xinitrc"
  else
    fail "install twice then uninstall (status=$status, output=$output)"
  fi

  cycle_home="$TMP_DIR/home_install_uninstall_twice"
  mkdir -p "$cycle_home"
  (
    export HOME="$cycle_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "plasma" 2>/dev/null
  )
  set +e
  out_u1="$(TARGET_HOME="$cycle_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status_u1=$?
  set -e
  (
    export HOME="$cycle_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "plasma" 2>/dev/null
  )
  set +e
  out_u2="$(TARGET_HOME="$cycle_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status_u2=$?
  set -e
  if [[ $status_u1 -eq 0 && $status_u2 -eq 0 ]] &&
    [[ ! -e "$cycle_home/.bash_profile" && ! -L "$cycle_home/.bash_profile" ]] &&
    [[ ! -e "$cycle_home/.wayland-session" && ! -L "$cycle_home/.wayland-session" ]] &&
    [[ ! -e "$cycle_home/.xinitrc" && ! -L "$cycle_home/.xinitrc" ]] &&
    [[ ! -e "$cycle_home/.bash_profile.lightxdm.bak" && ! -e "$cycle_home/.wayland-session.lightxdm.bak" && ! -e "$cycle_home/.xinitrc.lightxdm.bak" ]] &&
    [[ ! -e "$cycle_home/.bash_profile.lightxdm-removed" && ! -e "$cycle_home/.wayland-session.lightxdm-removed" && ! -e "$cycle_home/.xinitrc.lightxdm-removed" ]] &&
    [[ ! -e "$cycle_home/.gpg-agent-kwallet" && ! -e "$cycle_home/.gpg-agent-gnome" ]]; then
    pass "install, uninstall, install, uninstall on empty home leaves no ~/.bash_profile or ~/.xinitrc"
  else
    fail "install/uninstall twice cycle (s1=$status_u1:$out_u1 | s2=$status_u2:$out_u2)"
  fi
fi

# select accepts " 1" and "+1" as item 1
for spaced in " 1" "+1"; do
  set +e
  output="$(prompt_de_selection <<<"$spaced" 2>/dev/null)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == "plasma" ]]; then
    pass "prompt_de_selection maps '$spaced' to plasma"
  else
    fail "prompt_de_selection '$spaced' (status=$status, output=$output)"
  fi
done

# Case 38: configure_pam appends only the missing line when only auth or only session is present
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
echo "auth       [default=ignore]   pam_gnome_keyring.so" >>"$LOGIN_FILE"
auth_only_before="$(cat "$LOGIN_FILE")"
configure_pam "gnome" 2>/dev/null
auth_only_after="$(cat "$LOGIN_FILE")"
if [[ -f "${LOGIN_FILE}.lightxdm.bak" && "$(cat "${LOGIN_FILE}.lightxdm.bak")" == "$auth_only_before" ]] &&
  [[ "$(grep -Ec '^[[:space:]]*-?auth[[:space:]].*pam_gnome_keyring\.so' "$LOGIN_FILE")" -eq 1 ]] &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so auto_start$' "$LOGIN_FILE" &&
  [[ "$(grep -c 'pam_gnome_keyring\.so' "$LOGIN_FILE")" -eq 2 ]]; then
  pass "configure_pam adds only session line when auth line already exists"
else
  fail "configure_pam auth-only file (content=$auth_only_after)"
fi

rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
echo "session    optional   pam_kwallet5.so force_run" >>"$LOGIN_FILE"
session_only_before="$(cat "$LOGIN_FILE")"
configure_pam "plasma" 2>/dev/null
session_only_after="$(cat "$LOGIN_FILE")"
if [[ -f "${LOGIN_FILE}.lightxdm.bak" && "$(cat "${LOGIN_FILE}.lightxdm.bak")" == "$session_only_before" ]] &&
  grep -Eq '^auth[[:space:]]+\[default=ignore\][[:space:]]+pam_kwallet5\.so$' "$LOGIN_FILE" &&
  [[ "$(grep -Ec '^[[:space:]]*-?session[[:space:]].*pam_kwallet5\.so' "$LOGIN_FILE")" -eq 1 ]] &&
  [[ "$(grep -c 'pam_kwallet5\.so' "$LOGIN_FILE")" -eq 2 ]]; then
  pass "configure_pam adds only auth line when session line already exists"
else
  fail "configure_pam session-only file (content=$session_only_after)"
fi

# Case 39: configure_pam recognizes prefixed rules with bracketed controls, continuations and absolute paths
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
cat >>"$LOGIN_FILE" <<'EOF'
-auth      [success=ok default=ignore] \
           /usr/lib/security/pam_gnome_keyring.so
-session   optional     /usr/lib/security/pam_gnome_keyring.so auto_start
EOF
dash_before="$(cat "$LOGIN_FILE")"
configure_pam "gnome" 2>/dev/null
dash_after="$(cat "$LOGIN_FILE")"
if [[ "$dash_after" == "$dash_before" && ! -e "${LOGIN_FILE}.lightxdm.bak" ]]; then
  pass "configure_pam adds nothing when -auth and -session lines already exist"
else
  fail "configure_pam -auth/-session file (content=$dash_after)"
fi

# Case 40: only an exact module field can satisfy either keyring rule
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
cat >"$LOGIN_FILE" <<'EOF'
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login # pam_gnome_keyring.so
auth       optional     /usr/lib/security/pam_gnome_keyring.so.disabled
account    include      system-local-login
session    include      system-local-login # pam_gnome_keyring.so auto_start
session    optional     pam_exec.so /bin/check pam_gnome_keyring.so
session    substack     pam_gnome_keyring.so
password   include      system-local-login
EOF
configure_pam "gnome" 2>/dev/null
if grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$LOGIN_FILE"; then
  pass "configure_pam adds both rules despite a filename suffix and keyring names in arguments, includes and comments"
else
  fail "configure_pam matched outside the module field (content=$(cat "$LOGIN_FILE"))"
fi

# Case 41: record enabled DMs from the known list and display-manager.service
dm_stub_dir="$TMP_DIR/dm_bin"
mkdir -p "$dm_stub_dir"
: >"$TMP_DIR/greetd.service"
ln -s "$TMP_DIR/greetd.service" "$DISPLAY_MANAGER_LINK"
cat >"$dm_stub_dir/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"$STUB_LOG"
case "$1" in
  list-unit-files)
    if [[ "${STUB_DM_ALIAS_ONLY:-0}" != 1 ]]; then
      printf '%s\n' "sddm.service enabled" "lightdm.service disabled" "gdm.service indirect" "lxdm.service static" "greetd.service enabled"
    fi
    ;;
  is-enabled)
    case "${3:-$2}" in
      greetd.service | sddm.service | getty@tty1.service) echo enabled ;;
      gdm.service | ly@.service) echo indirect ;;
      lxdm.service | static-dm.service) echo static ;;
      *) echo disabled; exit 1 ;;
    esac
    ;;
  disable) exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$dm_stub_dir/systemctl"
: >"$STUB_LOG"
set +e
output="$(
  export PATH="$dm_stub_dir:$PATH" SYSTEMD_RUN_DIR="$TMP_DIR"
  display_manager_disabled=0
  disable_display_managers 2>&1
  # main reads this flag to tell the user to reboot rather than log out.
  echo "display_manager_disabled=$display_manager_disabled"
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && -f "$DM_STATE_FILE" && "$output" == *"display_manager_disabled=1"* ]] &&
  [[ "$(cat "$DM_STATE_FILE")" == $'sddm.service\ngreetd.service' ]] &&
  grep -Fxq 'systemctl disable greetd.service' "$STUB_LOG" &&
  grep -Fxq 'systemctl disable sddm.service' "$STUB_LOG" &&
  ! grep -Fxq 'systemctl disable lightdm.service' "$STUB_LOG" &&
  ! grep -Fxq 'systemctl disable gdm.service' "$STUB_LOG" &&
  ! grep -Fxq 'systemctl disable lxdm.service' "$STUB_LOG" &&
  [[ "$output" == *"Disabled display manager(s): sddm greetd"* ]]; then
  pass "disable_display_managers records only disabled sddm and greetd units"
else
  fail "disable_display_managers alias (status=$status, log=$log_content, output=$output)"
fi
# --update disables no display manager: each enabled one stays, with a note and the command that
# disables it; the preview marks it and writes no state file line.
dm_state_before="$(cat "$DM_STATE_FILE" 2>/dev/null)"
: >"$STUB_LOG"
set +e
output="$(
  export PATH="$dm_stub_dir:$PATH"
  # shellcheck disable=SC2034  # read by the sourced install.sh functions
  UPDATE_RUN=1
  display_manager_disabled=0
  disable_display_managers 2>&1
  echo "display_manager_disabled=$display_manager_disabled"
  disable_display_managers 1 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && "$output" == *"display_manager_disabled=0"* && "$(cat "$DM_STATE_FILE" 2>/dev/null)" == "$dm_state_before" ]] &&
  ! grep -q '^systemctl disable' "$STUB_LOG" &&
  [[ "$output" == *"sddm.service is enabled, so --update leaves it alone"*"To use lightXDM's login again, run: sudo systemctl disable sddm.service"* ]] &&
  [[ "$output" == *"greetd.service is enabled, so --update leaves it alone"* ]] &&
  [[ "$output" == *"Display manager: sddm.service (stays enabled: --update)"* && "$output" != *"Display-manager state file:"* ]] &&
  [[ "$output" != *"Disabled display manager"* ]]; then
  pass "--update disables no display manager and names each enabled one with the command that disables it"
else
  fail "--update display managers (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
fi
# The disable of a unit file linked in from outside the unit path (systemctl enable /path for a WantedBy= unit, with no
# display-manager.service) deletes it: --update names the link-back that keeps it, so uninstall.sh can restore it once
# the install or --fix has recorded the unit.
dm_update_dir="$TMP_DIR/dm_update_linked"
mkdir -p "$dm_update_dir/units" "$dm_update_dir/opt"
printf '[Service]\nExecStart=/usr/bin/sddm --patched\n[Install]\nWantedBy=graphical.target\n' >"$dm_update_dir/opt/sddm.service"
ln -s -- "$dm_update_dir/opt/sddm.service" "$dm_update_dir/units/sddm.service"
: >"$STUB_LOG"
set +e
# shellcheck disable=SC2016  # expand inside the child shell
output="$(env PATH="$dm_stub_dir:$PATH" DISPLAY_MANAGER_LINK="$TMP_DIR/no-dm-link" DM_STATE_FILE="$dm_update_dir/state" \
  SYSTEMD_UNIT_DIRS="$dm_update_dir/units" UPDATE_RUN=1 bash -c 'source "$1/install.sh"; disable_display_managers' bash "$REPO_ROOT" 2>&1)"
status=$?
set -e
if [[ $status -eq 0 && ! -e "$dm_update_dir/state" ]] && ! grep -qE '^systemctl (disable|link)' "$STUB_LOG" &&
  [[ "$output" == *"sddm.service is enabled, so --update leaves it alone"*"To use lightXDM's login again, run: sudo systemctl disable sddm.service && sudo systemctl link -- $dm_update_dir/opt/sddm.service"* ]]; then
  pass "--update names the disable and the link-back that keep a display manager's unit file linked in from outside the unit path"
else
  fail "--update with a linked unit file (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
fi
# A linked unit file systemctl link cannot put back (opt/sddm.service is itself a link to opt-1.2/sddm.service): --update
# names the link to fix before disabling the unit.
mkdir -p "$dm_update_dir/opt-1.2"
mv -- "$dm_update_dir/opt/sddm.service" "$dm_update_dir/opt-1.2/sddm.service"
ln -s -- "$dm_update_dir/opt-1.2/sddm.service" "$dm_update_dir/opt/sddm.service"
: >"$STUB_LOG"
set +e
# shellcheck disable=SC2016  # expand inside the child shell
output="$(env PATH="$dm_stub_dir:$PATH" DISPLAY_MANAGER_LINK="$TMP_DIR/no-dm-link" DM_STATE_FILE="$dm_update_dir/state" \
  SYSTEMD_UNIT_DIRS="$dm_update_dir/units" UPDATE_RUN=1 bash -c 'source "$1/install.sh"; disable_display_managers' bash "$REPO_ROOT" 2>&1)"
status=$?
set -e
dm_update_line="$(grep -F 'sddm.service is enabled, so --update leaves it alone' <<<"$output" || true)"
if [[ $status -eq 0 && ! -e "$dm_update_dir/state" ]] && ! grep -qE '^systemctl (disable|link)' "$STUB_LOG" &&
  [[ "$dm_update_line" == *"systemctl link cannot restore $dm_update_dir/units/sddm.service -> $dm_update_dir/opt/sddm.service"* &&
    "$dm_update_line" != *"sudo systemctl disable"* ]]; then
  pass "--update identifies the link to fix before disabling a linked unit file systemctl link cannot restore"
else
  fail "--update with a linked unit file systemctl link cannot restore (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
fi

# disable_display_managers also skips an indirect or static unit behind display-manager.service. The install stops
# before it when systemd would start such a unit (check_display_manager_unit_file); these are empty, which systemd
# takes for a mask.
for dm_unit in ly@.service static-dm.service; do
  : >"$TMP_DIR/$dm_unit"
  ln -sf "$TMP_DIR/$dm_unit" "$DISPLAY_MANAGER_LINK"
  : >"$STUB_LOG"
  set +e
  output="$(PATH="$dm_stub_dir:$PATH" disable_display_managers 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && -f "$DM_STATE_FILE" ]] &&
    [[ "$(cat "$DM_STATE_FILE")" == $'greetd.service\nsddm.service' ]] &&
    ! grep -Fxq "systemctl disable $dm_unit" "$STUB_LOG"; then
    pass "disable_display_managers skips $dm_unit behind display-manager.service"
  else
    fail "disable_display_managers non-enabled alias (unit=$dm_unit, status=$status, output=$output)"
  fi
done

# A large unit listing must still find its first entry under pipefail.
dm_pipefail_dir="$TMP_DIR/dm_pipefail_bin"
dm_pipefail_state="$TMP_DIR/dm_pipefail_state"
mkdir -p "$dm_pipefail_dir"
cat >"$dm_pipefail_dir/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  list-unit-files)
    printf 'sddm.service enabled\n'
    for ((i = 0; i < 10000; i++)); do
      printf 'other-unit-%05d.service disabled\n' "$i" 2>/dev/null || exit 1
    done
    ;;
  is-enabled) [[ "${2:-}" == sddm.service ]] && echo enabled ;;
  disable) exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$dm_pipefail_dir/systemctl"
set +e
# shellcheck disable=SC2016  # expand inside the child shell
output="$(env PATH="$dm_pipefail_dir:$PATH" DM_STATE_FILE="$dm_pipefail_state" DISPLAY_MANAGER_LINK="$TMP_DIR/no-dm-link" \
  bash -c 'set -o pipefail; source "$1/install.sh"; disable_display_managers' bash "$REPO_ROOT" 2>&1)"
status=$?
set -e
if [[ $status -eq 0 && -f "$dm_pipefail_state" ]] &&
  [[ "$(cat "$dm_pipefail_state")" == sddm.service ]]; then
  pass "disable_display_managers finds a unit at the start of a large listing under pipefail"
else
  fail "disable_display_managers large listing under pipefail (status=$status, output=$output)"
fi

# Case 41a: rerunning install and finding sddm through both paths adds no duplicates
ln -sf "$TMP_DIR/sddm.service" "$DISPLAY_MANAGER_LINK"
: >"$TMP_DIR/sddm.service"
: >"$STUB_LOG"
set +e
output="$(PATH="$dm_stub_dir:$PATH" disable_display_managers 2>&1)"
status=$?
set -e
if [[ $status -eq 0 && -f "$DM_STATE_FILE" ]] &&
  [[ "$(cat "$DM_STATE_FILE")" == $'greetd.service\nsddm.service' ]] &&
  [[ "$(grep -Fxc 'systemctl disable sddm.service' "$STUB_LOG")" == 1 ]]; then
  pass "disable_display_managers keeps unique state across reruns and alias overlap"
else
  fail "disable_display_managers duplicate state (status=$status, output=$output)"
fi

# A previously disabled display manager can still be running on an install rerun.
dm_rerun_stub_dir="$TMP_DIR/dm_rerun_bin"
mkdir -p "$dm_rerun_stub_dir"
cat >"$dm_rerun_stub_dir/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  is-enabled) echo disabled; exit 1 ;;
  is-active) [[ "${3:-}" == sddm.service && "${STUB_DM_ACTIVE:-0}" == 1 ]] ;;
  *) exit 0 ;;
esac
EOF
chmod +x "$dm_rerun_stub_dir/systemctl"
printf '%s\n' sddm.service >"$TMP_DIR/dm_rerun_state"
for dm_active in 1 0; do
  set +e
  # DM_STATE_FILE is readonly once install.sh is sourced, so pass it to a child shell.
  # shellcheck disable=SC2016  # expand inside the child shell
  output="$(env PATH="$dm_rerun_stub_dir:$PATH" SYSTEMD_RUN_DIR="$TMP_DIR" STUB_DM_ACTIVE="$dm_active" DM_STATE_FILE="$TMP_DIR/dm_rerun_state" \
    bash -c 'source "$1/install.sh" && display_manager_disabled=0 && disable_display_managers 2>&1 &&
      echo "display_manager_disabled=$display_manager_disabled"' bash "$REPO_ROOT")"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"display_manager_disabled=$dm_active"* &&
    "$(cat "$TMP_DIR/dm_rerun_state")" == sddm.service ]]; then
    pass "disable_display_managers detects recorded display manager active=$dm_active"
  else
    fail "disable_display_managers recorded display manager active=$dm_active (status=$status, output=$output)"
  fi
done

# A recorded unit remains detectable when only sudo can read the state file.
if [[ $EUID -eq 0 ]]; then
  skip "disable_display_managers reads a protected state file (running as root)"
elif [[ $can_unshare -eq 0 ]]; then
  skip "disable_display_managers reads a protected state file (unshare -r unavailable)"
else
  dm_protected_dir="$TMP_DIR/dm_protected"
  dm_protected_stub_dir="$TMP_DIR/dm_protected_bin"
  mkdir -p "$dm_protected_dir" "$dm_protected_stub_dir"
  printf '%s\n' sddm.service >"$dm_protected_dir/state"
  chmod 000 "$dm_protected_dir/state"
  cat >"$dm_protected_stub_dir/sudo" <<'EOF'
#!/usr/bin/env bash
exec unshare -r "$@"
EOF
  chmod +x "$dm_protected_stub_dir/sudo"
  set +e
  # shellcheck disable=SC2016  # expand inside the child shell
  output="$(env PATH="$dm_protected_stub_dir:$dm_rerun_stub_dir:$PATH" SYSTEMD_RUN_DIR="$TMP_DIR" STUB_DM_ACTIVE=1 DM_STATE_FILE="$dm_protected_dir/state" \
    bash -c 'source "$1/install.sh" && display_manager_disabled=0 && disable_display_managers 2>&1 &&
      echo "display_manager_disabled=$display_manager_disabled"' bash "$REPO_ROOT")"
  status=$?
  set -e
  chmod 600 "$dm_protected_dir/state"
  if [[ $status -eq 0 && "$output" == *"display_manager_disabled=1"* ]]; then
    pass "disable_display_managers reads a protected state file"
  else
    fail "disable_display_managers protected state file (status=$status, output=$output)"
  fi
fi

# State write failures must prevent disabling units through either path.
dm_readonly_dir="$TMP_DIR/dm_readonly"
mkdir -p "$dm_readonly_dir"
chmod 555 "$dm_readonly_dir"
if [[ -w "$dm_readonly_dir" ]]; then
  skip "disable_display_managers state write failure (directory remains writable)"
else
  ln -sf "$TMP_DIR/greetd.service" "$DISPLAY_MANAGER_LINK"
  for dm_alias_only in 0 1; do
    : >"$STUB_LOG"
    set +e
    # shellcheck disable=SC2016 # Expand arguments and exit status in the child shell.
    output="$(env PATH="$dm_stub_dir:$sudo_pw_dir:$PATH" DM_STATE_FILE="$dm_readonly_dir/state" STUB_DM_ALIAS_ONLY="$dm_alias_only" bash -c '
      source "$1"
      check_root() { :; }
      install_packages() { :; }
      copy_dotfiles() { :; }
      configure_pam() { :; }
      main --de i3
    ' bash "$REPO_ROOT/install.sh" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -ne 0 && ! -e "$dm_readonly_dir/state" &&
      "$output" == *"$recovery_hint"* && "$output" != *"lightXDM install complete!"* ]] &&
      grep -Fxq '=> Install stopped during disable_display_managers; already done: install_packages copy_dotfiles configure_pam configure_gnome_session_type' <<<"$output" &&
      grep -Fq 'systemctl is-enabled' "$STUB_LOG" &&
      ! grep -Fq 'systemctl disable' "$STUB_LOG"; then
      pass "disable_display_managers stops before disabling when state write fails (alias_only=$dm_alias_only)"
    else
      fail "disable_display_managers state write failure (alias_only=$dm_alias_only, status=$status, log=$log_content, output=$output)"
    fi
  done
fi
chmod 755 "$dm_readonly_dir"

# Case 41b: uninstall preserves state on failure, then restores exactly its units
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh restores recorded display managers (unshare -r unavailable)"
else
  dm_home="$TMP_DIR/dm_home"
  mkdir -p "$dm_home"
  set +e
  output="$(env STUB_SYSTEMCTL_EXIT=1 TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login" OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -ne 0 && -f "$DM_STATE_FILE" ]]; then
    pass "uninstall.sh keeps display manager state when enabling fails"
  else
    fail "uninstall.sh failed enable (status=$status, output=$output)"
  fi

  # Case 41c: a newest unit that fails to enable does not prevent restoring an older one, and once one is
  # back the failure is a warning (only one display manager can be enabled), so the uninstall finishes
  # (systemctl is-enabled reports an installed, unmasked unit that failed to enable as disabled)
  dm_partial_state="$TMP_DIR/dm_partial_state"
  printf '%s\n' greetd.service sddm.service >"$dm_partial_state"
  : >"$STUB_LOG"
  set +e
  output="$(env DM_STATE_FILE="$dm_partial_state" STUB_SYSTEMCTL_FAIL_UNIT=sddm.service STUB_SYSTEMCTL_STATE=disabled TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login" OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && ! -e "$dm_partial_state" ]] &&
    [[ "$log_content" == $'systemctl enable sddm.service\nsystemctl is-enabled sddm.service\nsystemctl enable greetd.service' ]] &&
    [[ "$output" == *"Warning: sddm.service not re-enabled: only one display manager can be enabled; kept greetd.service."* ]] &&
    [[ "$output" != *"Failed to re-enable"* ]]; then
    pass "uninstall.sh restores an older display manager when the newest fails and finishes with a warning"
  else
    fail "uninstall.sh partial display manager restore (status=$status, log=$log_content, output=$output)"
  fi

  # When two display managers were recorded at different times, the most recently disabled one
  # is re-enabled first; an older one failing because display-manager.service is taken warns and is skipped.
  dm_conflict_state="$TMP_DIR/dm_conflict_state"
  printf 'sddm.service\ngdm.service\n' >"$dm_conflict_state"
  : >"$STUB_LOG"
  set +e
  output="$(env DM_STATE_FILE="$dm_conflict_state" STUB_SYSTEMCTL_FAIL_UNIT=sddm.service STUB_SYSTEMCTL_STATE=disabled TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login" OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && ! -e "$dm_conflict_state" ]] &&
    [[ "$log_content" == $'systemctl enable gdm.service\nsystemctl enable sddm.service\nsystemctl is-enabled sddm.service' ]] &&
    [[ "$output" == *"Warning: sddm.service not re-enabled: only one display manager can be enabled; kept gdm.service."* ]] &&
    [[ "$output" == *"Uninstall complete. Reboot to return to gdm.service (enabled for the next boot, not started now)."* ]]; then
    pass "uninstall.sh re-enables newest display manager first and skips older conflicting unit"
  else
    fail "uninstall.sh newest display manager conflict (status=$status, log=$log_content, output=$output)"
  fi

  # A single recorded unit whose enable fails (is-enabled reports disabled) still exits 1 and keeps the record.
  # No display-manager.service link, so the alias lookup adds no systemctl call to the exact log.
  dm_single_fail_state="$TMP_DIR/dm_single_fail_state"
  printf 'sddm.service\n' >"$dm_single_fail_state"
  : >"$STUB_LOG"
  set +e
  output="$(env DM_STATE_FILE="$dm_single_fail_state" DISPLAY_MANAGER_LINK="$TMP_DIR/no-dm-link" STUB_SYSTEMCTL_FAIL_UNIT=sddm.service STUB_SYSTEMCTL_STATE=disabled TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login" OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 1 && -f "$dm_single_fail_state" ]] &&
    [[ "$(cat "$dm_single_fail_state")" == 'sddm.service' ]] &&
    [[ "$log_content" == $'systemctl enable sddm.service\nsystemctl is-enabled sddm.service' ]] &&
    [[ "$output" == *"Failed to re-enable display manager(s): sddm.service"* ]]; then
    pass "uninstall.sh exits 1 and keeps record when a single recorded display manager fails to enable"
  else
    fail "uninstall.sh single display manager enable failure (status=$status, log=$log_content, output=$output)"
  fi

  # display-manager.service already pointing at an enabled unit that is not recorded (one the user enabled
  # since install) counts as the display manager kept: a recorded unit that cannot be enabled next to it is a
  # warning, the record goes and the uninstall finishes; the preview predicts it and lists no unit to re-enable.
  dm_alias_dir="$TMP_DIR/dm_alias"
  mkdir -p "$dm_alias_dir/bin"
  : >"$dm_alias_dir/gdm.service"
  ln -s "$dm_alias_dir/gdm.service" "$dm_alias_dir/display-manager.service"
  cat >"$dm_alias_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"$STUB_LOG"
case "$1" in
  # As systemd 262 does, enabling a unit other than a template instance writes display-manager.service when nothing is
  # there, keeps an existing link that is the unit's own file (the same inode, followed through links) or whose raw
  # target, named after the unit, lies in the unit path (the link's directory, as the systemd-analyze stub says), keeps a
  # dangling link named after the unit inside the unit path, replaces any other dangling link, and fails on a loop, a
  # path through a regular file, any other link (to another unit, to a file outside the unit path, to /dev/null), or a
  # file of any kind there. shortcut: the alias points into the link's directory, where only gdm.service exists, so
  # another unit's alias dangles; give that unit a file there if a later enable meets it.
  enable)
    [[ "${2:-}" != "${STUB_SYSTEMCTL_FAIL_UNIT:-}" ]] || exit 1
    [[ "${2:-}" != *@* ]] || exit 0
    dm_dir="${DISPLAY_MANAGER_LINK%/*}"
    if [[ ! -e "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" ]]; then
      ln -s "$dm_dir/$2" "$DISPLAY_MANAGER_LINK"
    elif [[ -e "$DISPLAY_MANAGER_LINK" ]]; then
      dm_target="$(readlink -- "$DISPLAY_MANAGER_LINK")" || exit 1
      [[ "$dm_target" == /* ]] || dm_target="$dm_dir/$dm_target"
      [[ "$DISPLAY_MANAGER_LINK" -ef "$dm_dir/$2" || ( "${dm_target##*/}" == "$2" && "$dm_target" == "$dm_dir"/* ) ]]
    else
      dm_target="$(readlink -- "$DISPLAY_MANAGER_LINK")"
      [[ "$(find "$DISPLAY_MANAGER_LINK" -maxdepth 0 -printf %Y)" != L && ! -f "${dm_target%/*}" ]] || exit 1
      [[ "${dm_target##*/}" == "$2" && "$dm_target" == "$dm_dir"/* ]] || ln -sfn "$dm_dir/$2" "$DISPLAY_MANAGER_LINK"
    fi
    ;;
  # As systemd 262 does, a unit reports enabled when display-manager.service's raw target is named after it, once it is
  # installed (here: has a file in the link's directory); gdm.service reports STUB_GDM_STATE.
  is-enabled)
    dm_state=disabled
    dm_target="$(readlink -- "$DISPLAY_MANAGER_LINK" 2>/dev/null)" || dm_target=""
    [[ -z "${2:-}" || "${dm_target##*/}" != "$2" || ! -e "${DISPLAY_MANAGER_LINK%/*}/$2" ]] || dm_state=enabled
    [[ "${2:-}" != gdm.service ]] || dm_state="${STUB_GDM_STATE:-enabled}"
    echo "$dm_state"
    [[ "$dm_state" == enabled ]]
    ;;
  *) exit 0 ;;
esac
EOF
  # The unit path is the directory display-manager.service is in, as /etc/systemd/system is.
  cat >"$dm_alias_dir/bin/systemd-analyze" <<'EOF'
#!/usr/bin/env bash
[[ "$*" != unit-paths ]] || printf '%s\n' "${DISPLAY_MANAGER_LINK%/*}"
EOF
  chmod +x "$dm_alias_dir/bin/systemctl" "$dm_alias_dir/bin/systemd-analyze"
  dm_alias_env=(PATH="$dm_alias_dir/bin:$PATH" DISPLAY_MANAGER_LINK="$dm_alias_dir/display-manager.service"
    DM_STATE_FILE="$dm_alias_dir/state" TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login"
    OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit")
  printf 'sddm.service\n' >"$dm_alias_dir/state"
  : >"$STUB_LOG"
  set +e
  output="$(env "${dm_alias_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
    [[ "$log_content" == $'systemctl enable sddm.service\nsystemctl is-enabled sddm.service\nsystemctl is-enabled gdm.service' ]] &&
    [[ "$output" == *"Warning: sddm.service not re-enabled: only one display manager can be enabled; kept gdm.service."* ]] &&
    [[ "$output" != *"Failed to re-enable"* ]]; then
    pass "uninstall.sh finishes with a warning when display-manager.service already points at another enabled unit"
  else
    fail "uninstall.sh display-manager.service held by another unit (status=$status, log=$log_content, output=$output)"
  fi

  printf 'sddm.service\n' >"$dm_alias_dir/state"
  : >"$STUB_LOG"
  set +e
  output="$(env -u SUDO_USER "${dm_alias_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && "$(cat "$dm_alias_dir/state")" == sddm.service ]] &&
    [[ "$log_content" == $'systemctl is-enabled sddm.service\nsystemctl is-enabled gdm.service' ]] &&
    python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="skip-only" and m["reenable"]==[] and m["skip"]==["sddm.service"] and "Warning: sddm.service would not be re-enabled if it cannot be enabled next to gdm.service: only one display manager can be enabled." in d["warnings"] else 1)' <<<"$output"; then
    pass "uninstall.sh --dry-run --json skips a recorded unit when display-manager.service points at another enabled unit"
  else
    fail "uninstall.sh --dry-run --json display-manager.service held by another unit (status=$status, log=$log_content, output=$output)"
  fi

  # A template instance such as ly@tty1 never takes display-manager.service, so gdm.service there does not stop
  # its re-enable (the live run enables it), alone or after a newer recorded unit skipped for gdm.service.
  for dm_alias_case in 'ly@tty1.service|[]' $'ly@tty1.service\nsddm.service|["sddm.service"]'; do
    printf '%s\n' "${dm_alias_case%|*}" >"$dm_alias_dir/state"
    set +e
    output="$(env -u SUDO_USER "${dm_alias_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
    status=$?
    set -e
    if [[ $status -eq 0 ]] &&
      python3 -c 'import json,sys; m=json.load(sys.stdin)["display_managers"]; sys.exit(0 if m["status"]=="reenable" and m["reenable"]==["ly@tty1.service"] and m["skip"]==json.loads(sys.argv[1]) else 1)' "${dm_alias_case#*|}" <<<"$output"; then
      pass "uninstall.sh --dry-run --json still re-enables ly@tty1.service when display-manager.service points at another enabled unit (skip ${dm_alias_case#*|})"
    else
      fail "uninstall.sh --dry-run --json template instance next to display-manager.service held by another unit (state=${dm_alias_case%|*}, status=$status, output=$output)"
    fi
  done

  # The alias pointing at a recorded enabled unit is no other display manager: the preview still re-enables it.
  printf 'sddm.service\ngdm.service\n' >"$dm_alias_dir/state"
  set +e
  output="$(env -u SUDO_USER "${dm_alias_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Would re-enable display manager: gdm.service (current state: enabled)."* &&
    "$output" == *"Warning: sddm.service would not be re-enabled if it cannot be enabled next to gdm.service: only one display manager can be enabled."* &&
    "$output" != *"Warning: gdm.service would not be re-enabled"* ]]; then
    pass "uninstall.sh --dry-run still re-enables a recorded unit that display-manager.service points at"
  else
    fail "uninstall.sh --dry-run display-manager.service at a recorded unit (status=$status, output=$output)"
  fi

  # An alias target that is not enabled (here masked) keeps nothing: the failure still exits 1 and keeps the record.
  printf 'sddm.service\n' >"$dm_alias_dir/state"
  : >"$STUB_LOG"
  set +e
  output="$(env "${dm_alias_env[@]}" STUB_GDM_STATE=masked unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 1 && "$(cat "$dm_alias_dir/state" 2>/dev/null)" == sddm.service ]] &&
    [[ "$log_content" == $'systemctl enable sddm.service\nsystemctl is-enabled sddm.service\nsystemctl is-enabled gdm.service' ]] &&
    [[ "$output" == *"Failed to re-enable display manager(s): sddm.service"* && "$output" != *"kept gdm.service"* ]]; then
    pass "uninstall.sh exits 1 and keeps the record when display-manager.service points at a unit that is not enabled"
  else
    fail "uninstall.sh display-manager.service at a masked unit (status=$status, log=$log_content, output=$output)"
  fi

  # A template instance is never the display manager kept and never skipped: with no link, the preview
  # re-enables every unit the live run enables, in its order, and predicts the record removal.
  for dm_alias_case in $'gdm.service\nly@tty1.service' $'ly@tty1.service\ngdm.service'; do
    printf '%s\n' "$dm_alias_case" >"$dm_alias_dir/state"
    set +e
    dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/no-link" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
    dm_alias_preview_status=$?
    : >"$STUB_LOG"
    output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/no-link" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    # gdm.service's enable wrote the alias; the next case starts with no link again.
    rm -f -- "$dm_alias_dir/no-link"
    dm_alias_enabled="$(sed -n 's/^systemctl enable //p' "$STUB_LOG")"
    if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
      [[ "$output" == *"Reboot to return to ${dm_alias_enabled//$'\n'/ } ("* ]] &&
      python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="reenable" and m["reenable"]==sys.argv[1].split() and m["skip"]==[] and "Would remove %s." % m["state_file"] in d["actions"] else 1)' "$dm_alias_enabled" <<<"$dm_alias_preview"; then
      pass "uninstall.sh --dry-run --json re-enables every unit the live run enables next to a template instance (${dm_alias_case//$'\n'/,})"
    else
      fail "uninstall.sh --dry-run --json template instance with no display-manager.service link (state=${dm_alias_case//$'\n'/,}, preview_status=$dm_alias_preview_status, status=$status, enabled=$dm_alias_enabled, preview=$dm_alias_preview, output=$output)"
    fi
  done

  # ly@tty1 coming back keeps no display manager: sddm.service failing next to a masked alias target still exits 1
  # and stays recorded.
  printf 'sddm.service\nly@tty1.service\n' >"$dm_alias_dir/state"
  : >"$STUB_LOG"
  set +e
  output="$(env "${dm_alias_env[@]}" STUB_GDM_STATE=masked unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 1 && "$(cat "$dm_alias_dir/state" 2>/dev/null)" == sddm.service ]] &&
    [[ "$log_content" == $'systemctl enable ly@tty1.service\nsystemctl enable sddm.service\nsystemctl is-enabled sddm.service\nsystemctl is-enabled gdm.service' ]] &&
    [[ "$output" == *"Failed to re-enable display manager(s): sddm.service"* && "$output" != *"kept ly@tty1.service"* ]]; then
    pass "uninstall.sh exits 1 and keeps sddm.service recorded when only ly@tty1.service came back and display-manager.service points at a masked unit"
  else
    fail "uninstall.sh template instance kept as the display manager (status=$status, state=$(cat "$dm_alias_dir/state" 2>/dev/null || true), log=$log_content, output=$output)"
  fi

  # The alias at an enabled recorded unit listed before another: the live run keeps gdm.service and skips
  # sddm.service, and the preview predicts both.
  printf 'gdm.service\nsddm.service\n' >"$dm_alias_dir/state"
  set +e
  dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
  dm_alias_preview_status=$?
  output="$(env "${dm_alias_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
    [[ "$output" == *"Warning: sddm.service not re-enabled: only one display manager can be enabled; kept gdm.service."* ]] &&
    [[ "$output" == *"Reboot to return to gdm.service ("* ]] &&
    python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="reenable" and m["reenable"]==["gdm.service"] and m["skip"]==["sddm.service"] and "Would remove %s." % m["state_file"] in d["actions"] else 1)' <<<"$dm_alias_preview"; then
    pass "uninstall.sh --dry-run --json predicts the live run when display-manager.service points at a recorded unit listed first"
  else
    fail "uninstall.sh --dry-run --json display-manager.service at the first recorded unit (preview_status=$dm_alias_preview_status, status=$status, preview=$dm_alias_preview, output=$output)"
  fi

  # The alias at a recorded unit that is not enabled but not masked (indirect): the live run re-enables it and keeps
  # it, so the newer sddm.service is a warning and the record goes, as the preview predicts.
  printf 'gdm.service\nsddm.service\n' >"$dm_alias_dir/state"
  set +e
  dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" STUB_GDM_STATE=indirect bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
  dm_alias_preview_status=$?
  output="$(env "${dm_alias_env[@]}" STUB_GDM_STATE=indirect unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
    [[ "$output" == *"Warning: sddm.service not re-enabled: only one display manager can be enabled; kept gdm.service."* ]] &&
    python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="reenable" and m["reenable"]==["gdm.service"] and m["skip"]==["sddm.service"] and m["fail"]==[] and "Would remove %s." % m["state_file"] in d["actions"] else 1)' <<<"$dm_alias_preview"; then
    pass "uninstall.sh --dry-run --json keeps a recorded unit that display-manager.service points at when it is indirect"
  else
    fail "uninstall.sh --dry-run --json display-manager.service at an indirect recorded unit (preview_status=$dm_alias_preview_status, status=$status, preview=$dm_alias_preview, output=$output)"
  fi

  # The same alias when gdm.service's own enable fails although it is not masked: nothing is kept, so sddm.service
  # fails next to it, the record stays, and the live failure names removing the alias (the preview cannot foresee
  # gdm.service's failure). Once that fix has run (only when it is exactly the expected command; sudo is stubbed), a
  # rerun re-enables sddm.service, warns about gdm.service and removes the record; the alias is linked again after.
  printf -v dm_alias_rm 'sudo rm -- %q' "$dm_alias_dir/display-manager.service"
  printf 'gdm.service\nsddm.service\n' >"$dm_alias_dir/state"
  set +e
  output="$(env "${dm_alias_env[@]}" STUB_SYSTEMCTL_FAIL_UNIT=gdm.service STUB_GDM_STATE=indirect unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  dm_alias_state="$(cat "$dm_alias_dir/state" 2>/dev/null)"
  [[ "$output" == *"display-manager.service points at gdm.service, which blocks the re-enable: run '$dm_alias_rm', then run the uninstall again."* ]] && env "${dm_alias_env[@]}" bash -c "$dm_alias_rm"
  dm_alias_fix_status=$?
  dm_alias_rerun="$(env "${dm_alias_env[@]}" STUB_SYSTEMCTL_FAIL_UNIT=gdm.service STUB_GDM_STATE=indirect unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  dm_alias_rerun_status=$?
  set -e
  ln -sf "$dm_alias_dir/gdm.service" "$dm_alias_dir/display-manager.service"
  if [[ $status -eq 1 && "$dm_alias_state" == $'gdm.service\nsddm.service' && $dm_alias_fix_status -eq 0 ]] &&
    [[ "$output" == *"Failed to re-enable display manager(s): gdm.service sddm.service"* ]] &&
    [[ $dm_alias_rerun_status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
    [[ "$dm_alias_rerun" == *"Warning: gdm.service not re-enabled: only one display manager can be enabled; kept sddm.service."* ]]; then
    pass "uninstall.sh names removing display-manager.service when it points at a recorded unit that failed to re-enable, and finishes once that fix has run"
  else
    fail "uninstall.sh display-manager.service at a recorded unit that failed to re-enable (status=$status, state=$dm_alias_state, fix_status=$dm_alias_fix_status, rerun_status=$dm_alias_rerun_status, output=$output, rerun=$dm_alias_rerun)"
  fi

  # The alias at an existing unit that is not enabled (gdm.service masked in /etc or at runtime) makes systemctl enable
  # refuse sddm.service: the preview predicts the live failure (status fail, the record kept) and names the fix, removing
  # the alias, which the live failure names too, after which the live run re-enables sddm.service; ly@tty1 still comes
  # back. The printed fix runs only when it is exactly that command (sudo is stubbed), and the alias is linked again for
  # the next case.
  dm_alias_warn="Warning: sddm.service cannot be re-enabled while display-manager.service points at gdm.service: uninstall would keep it recorded and exit with an error (run '$dm_alias_rm' first)."
  for dm_alias_gdm_state in masked masked-runtime; do
    for dm_alias_case in 'sddm.service|[]' $'sddm.service\nly@tty1.service|["ly@tty1.service"]' $'ly@tty1.service\nsddm.service|["ly@tty1.service"]'; do
      printf '%s\n' "${dm_alias_case%|*}" >"$dm_alias_dir/state"
      set +e
      dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" STUB_GDM_STATE="$dm_alias_gdm_state" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
      dm_alias_preview_status=$?
      dm_alias_text="$(env -u SUDO_USER "${dm_alias_env[@]}" STUB_GDM_STATE="$dm_alias_gdm_state" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
      dm_alias_text_status=$?
      output="$(env "${dm_alias_env[@]}" STUB_GDM_STATE="$dm_alias_gdm_state" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
      status=$?
      set -e
      if [[ $dm_alias_preview_status -eq 0 && $dm_alias_text_status -eq 0 && $status -eq 1 ]] &&
        [[ "$(cat "$dm_alias_dir/state" 2>/dev/null)" == sddm.service && "$output" == *"Failed to re-enable display manager(s): sddm.service"* ]] &&
        [[ "$output" == *"display-manager.service points at gdm.service, which blocks the re-enable: run '$dm_alias_rm', then run the uninstall again."* ]] &&
        [[ "$dm_alias_text" == *"$dm_alias_warn"* && "$dm_alias_text" != *"Would remove $dm_alias_dir/state."* ]] &&
        python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="fail" and m["fail"]==["sddm.service"] and m["reenable"]==json.loads(sys.argv[2]) and m["skip"]==[] and sys.argv[1] in d["warnings"] and "Would remove %s." % m["state_file"] not in d["actions"] else 1)' "$dm_alias_warn" "${dm_alias_case#*|}" <<<"$dm_alias_preview"; then
        pass "uninstall.sh --dry-run predicts the failed re-enable and the kept record, and the live run names the same fix, when display-manager.service points at a $dm_alias_gdm_state unit (${dm_alias_case//$'\n'/,})"
      else
        fail "uninstall.sh --dry-run display-manager.service at a $dm_alias_gdm_state unit (state=${dm_alias_case//$'\n'/,}, preview_status=$dm_alias_preview_status, text_status=$dm_alias_text_status, status=$status, preview=$dm_alias_preview, text=$dm_alias_text, output=$output)"
      fi
      dm_alias_fix="${dm_alias_text#*"(run '"}"
      dm_alias_fix="${dm_alias_fix%%"' first)"*}"
      set +e
      [[ "$dm_alias_fix" == "$dm_alias_rm" ]] && env "${dm_alias_env[@]}" bash -c "$dm_alias_fix"
      dm_alias_fix_status=$?
      output="$(env "${dm_alias_env[@]}" STUB_GDM_STATE="$dm_alias_gdm_state" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
      status=$?
      set -e
      ln -sf "$dm_alias_dir/gdm.service" "$dm_alias_dir/display-manager.service"
      if [[ $dm_alias_fix_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" && "$output" == *"Reboot to return to sddm.service ("* ]]; then
        pass "uninstall.sh re-enables sddm.service once the fix the preview names for display-manager.service at a $dm_alias_gdm_state unit has run (${dm_alias_case//$'\n'/,})"
      else
        fail "uninstall.sh after the preview's fix for display-manager.service at a $dm_alias_gdm_state unit (state=${dm_alias_case//$'\n'/,}, fix=$dm_alias_fix, fix_status=$dm_alias_fix_status, status=$status, output=$output)"
      fi
    done
  done

  # With sddm.service and then a masked gdm.service recorded, the printed fix (run before the live run, so the record
  # still holds gdm.service, and only when it is exactly the expected command) removes only the alias: gdm.service stays
  # masked and is not re-enabled, sddm.service is.
  ln -s "$dm_alias_dir/gdm.service" "$dm_alias_dir/order.service"
  dm_alias_order_env=("${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/order.service" STUB_SYSTEMCTL_FAIL_UNIT=gdm.service STUB_GDM_STATE=masked)
  printf -v dm_alias_rm 'sudo rm -- %q' "$dm_alias_dir/order.service"
  printf 'sddm.service\ngdm.service\n' >"$dm_alias_dir/state"
  set +e
  dm_alias_preview="$(env -u SUDO_USER "${dm_alias_order_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
  dm_alias_preview_status=$?
  dm_alias_text="$(env -u SUDO_USER "${dm_alias_order_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
  dm_alias_fix="${dm_alias_text#*"(run '"}"
  dm_alias_fix="${dm_alias_fix%%"' first)"*}"
  : >"$STUB_LOG"
  [[ "$dm_alias_fix" == "$dm_alias_rm" ]] && env "${dm_alias_order_env[@]}" bash -c "$dm_alias_fix"
  dm_alias_fix_status=$?
  output="$(env "${dm_alias_order_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $dm_alias_preview_status -eq 0 && $dm_alias_fix_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
    [[ "$output" == *"Warning: gdm.service is masked; unmask it to use it again."* && "$output" == *"Reboot to return to sddm.service ("* ]] &&
    [[ "$log_content" != *"systemctl unmask"* ]] &&
    python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="fail" and m["fail"]==["sddm.service"] and m["skip"]==["gdm.service"] and m["reenable"]==[] else 1)' <<<"$dm_alias_preview"; then
    pass "uninstall.sh re-enables sddm.service, not a masked gdm.service recorded after it, once the fix the preview names has run"
  else
    fail "uninstall.sh preview fix with a masked gdm.service recorded after sddm.service (preview_status=$dm_alias_preview_status, fix=$dm_alias_fix, fix_status=$dm_alias_fix_status, status=$status, log=$log_content, preview=$dm_alias_preview, output=$output)"
  fi

  # The alias at a recorded unit the live run cannot re-enable (masked or gone) keeps nothing: the live run skips
  # it with a warning and sddm.service fails next to it, so the preview predicts the failure and the kept record.
  # Only the warning's claim is checked here; the fix it names is pinned above.
  for dm_alias_gdm_state in masked masked-runtime not-found; do
    printf 'gdm.service\nsddm.service\n' >"$dm_alias_dir/state"
    set +e
    dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" STUB_SYSTEMCTL_FAIL_UNIT=gdm.service STUB_GDM_STATE="$dm_alias_gdm_state" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
    dm_alias_preview_status=$?
    output="$(env "${dm_alias_env[@]}" STUB_SYSTEMCTL_FAIL_UNIT=gdm.service STUB_GDM_STATE="$dm_alias_gdm_state" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    if [[ $dm_alias_preview_status -eq 0 && $status -eq 1 && "$(cat "$dm_alias_dir/state" 2>/dev/null)" == sddm.service ]] &&
      [[ "$output" == *"Failed to re-enable display manager(s): sddm.service"* ]] &&
      python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="fail" and m["fail"]==["sddm.service"] and m["skip"]==["gdm.service"] and m["reenable"]==[] and any(w.startswith(sys.argv[1]) for w in d["warnings"]) and "Would remove %s." % m["state_file"] not in d["actions"] else 1)' "Warning: sddm.service cannot be re-enabled while display-manager.service points at gdm.service: uninstall would keep it recorded" <<<"$dm_alias_preview"; then
      pass "uninstall.sh --dry-run --json predicts the failed re-enable when display-manager.service points at a $dm_alias_gdm_state recorded unit"
    else
      fail "uninstall.sh --dry-run --json display-manager.service at a $dm_alias_gdm_state recorded unit (preview_status=$dm_alias_preview_status, status=$status, preview=$dm_alias_preview, output=$output)"
    fi
  done

  # A dangling alias blocks nothing, since systemctl enable replaces it (the stub links lightdm.service there, so the link
  # is made again for each state), whatever the unit name it points at reports: the preview still predicts the re-enable.
  mkdir -p "$dm_alias_dir/gone"
  for dm_alias_gdm_state in enabled masked not-found; do
    ln -sfn "$dm_alias_dir/gone/gdm.service" "$dm_alias_dir/dangling.service"
    printf 'lightdm.service\n' >"$dm_alias_dir/state"
    set +e
    dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/dangling.service" STUB_GDM_STATE="$dm_alias_gdm_state" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
    dm_alias_preview_status=$?
    output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/dangling.service" STUB_GDM_STATE="$dm_alias_gdm_state" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" && "$output" == *"Reboot to return to lightdm.service ("* ]] &&
      python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="reenable" and m["reenable"]==["lightdm.service"] and m["fail"]==[] and "Would remove %s." % m["state_file"] in d["actions"] else 1)' <<<"$dm_alias_preview"; then
      pass "uninstall.sh --dry-run --json still re-enables a unit next to a dangling display-manager.service ($dm_alias_gdm_state target)"
    else
      fail "uninstall.sh --dry-run --json dangling display-manager.service (target=$dm_alias_gdm_state, preview_status=$dm_alias_preview_status, status=$status, preview=$dm_alias_preview, output=$output)"
    fi
  done

  # A dangling alias named after a recorded unit and lying in the unit path is the one systemctl enable keeps (as the
  # stub does), so the live run removes it before re-enabling that unit: with gdm.service the newest recorded unit,
  # gdm.service takes the alias back and sddm.service is skipped next to it, as the preview predicts, and the record goes.
  ln -sfn "$dm_alias_dir/gone/gdm.service" "$dm_alias_dir/dangling.service"
  printf 'sddm.service\ngdm.service\n' >"$dm_alias_dir/state"
  set +e
  dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/dangling.service" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
  dm_alias_preview_status=$?
  output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/dangling.service" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
    [[ "$(readlink -- "$dm_alias_dir/dangling.service")" == "$dm_alias_dir/gdm.service" ]] &&
    [[ "$output" == *"Warning: sddm.service not re-enabled: only one display manager can be enabled; kept gdm.service."* ]] &&
    [[ "$output" == *"Reboot to return to gdm.service ("* ]] &&
    python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="reenable" and m["reenable"]==["gdm.service"] and m["skip"]==["sddm.service"] and m["fail"]==[] and "Would remove %s." % m["state_file"] in d["actions"] else 1)' <<<"$dm_alias_preview"; then
    pass "uninstall.sh re-enables gdm.service, as --dry-run --json predicts, when a dangling display-manager.service in the unit path is named after it"
  else
    fail "uninstall.sh dangling display-manager.service named after the newest recorded unit (preview_status=$dm_alias_preview_status, status=$status, link=$(readlink -- "$dm_alias_dir/dangling.service" || true), preview=$dm_alias_preview, output=$output)"
  fi

  # With gdm.service masked or not installed, the live run does not re-enable it, so it removes nothing: recorded alone,
  # gdm.service is skipped and the link is left as it was; recorded after sddm.service, it is skipped and sddm.service's
  # own enable replaces the link. The preview predicts both.
  for dm_alias_gdm_state in masked masked-runtime not-found; do
    for dm_alias_record in gdm.service $'sddm.service\ngdm.service'; do
      dm_alias_back='[]' dm_alias_after="$dm_alias_dir/gone/gdm.service"
      dm_alias_done="Uninstall complete. Changes will take effect at the next login or reboot."
      if [[ "$dm_alias_record" == sddm.service* ]]; then
        dm_alias_back='["sddm.service"]' dm_alias_after="$dm_alias_dir/sddm.service" dm_alias_done="Reboot to return to sddm.service ("
      fi
      ln -sfn "$dm_alias_dir/gone/gdm.service" "$dm_alias_dir/dangling.service"
      printf '%s\n' "$dm_alias_record" >"$dm_alias_dir/state"
      set +e
      dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/dangling.service" STUB_GDM_STATE="$dm_alias_gdm_state" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
      dm_alias_preview_status=$?
      output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/dangling.service" STUB_GDM_STATE="$dm_alias_gdm_state" STUB_SYSTEMCTL_FAIL_UNIT=gdm.service unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
      status=$?
      set -e
      if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" && "$output" == *"$dm_alias_done"* ]] &&
        [[ "$(readlink -- "$dm_alias_dir/dangling.service")" == "$dm_alias_after" ]] &&
        python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; back=json.loads(sys.argv[1]); sys.exit(0 if m["status"]==("reenable" if back else "skip-only") and m["reenable"]==back and m["skip"]==["gdm.service"] and m["fail"]==[] and "Would remove %s." % m["state_file"] in d["actions"] else 1)' "$dm_alias_back" <<<"$dm_alias_preview"; then
        pass "uninstall.sh leaves a dangling display-manager.service named after a $dm_alias_gdm_state gdm.service to systemctl, as --dry-run --json predicts (${dm_alias_record//$'\n'/,})"
      else
        fail "uninstall.sh dangling display-manager.service named after a $dm_alias_gdm_state gdm.service (state=${dm_alias_record//$'\n'/,}, preview_status=$dm_alias_preview_status, status=$status, link=$(readlink -- "$dm_alias_dir/dangling.service" || true), preview=$dm_alias_preview, output=$output)"
      fi
    done
  done

  # The live run removes only the dangling link systemctl enable keeps: one it replaces (named after gdm.service but
  # outside the unit path, or in the unit path but named after another unit, which systemd reads as that unit's alias)
  # is left to it, so when gdm.service (indirect: neither masked nor gone) fails to enable, the run exits 1 and keeps
  # the record and the link as they were.
  for dm_alias_to in "$TMP_DIR/outside/gdm.service" "$dm_alias_dir/gone/sddm.service"; do
    ln -sfn "$dm_alias_to" "$dm_alias_dir/dangling.service"
    printf 'gdm.service\n' >"$dm_alias_dir/state"
    set +e
    output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/dangling.service" STUB_GDM_STATE=indirect STUB_SYSTEMCTL_FAIL_UNIT=gdm.service unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    if [[ $status -eq 1 && "$(cat "$dm_alias_dir/state" 2>/dev/null)" == gdm.service ]] &&
      [[ "$(readlink -- "$dm_alias_dir/dangling.service")" == "$dm_alias_to" ]] &&
      [[ "$output" == *"Failed to re-enable display manager(s): gdm.service"* ]]; then
      pass "uninstall.sh does not remove a dangling display-manager.service that systemctl enable replaces (${dm_alias_to#"$TMP_DIR"/})"
    else
      fail "uninstall.sh dangling display-manager.service that systemctl enable replaces (${dm_alias_to#"$TMP_DIR"/}, status=$status, state=$(cat "$dm_alias_dir/state" 2>/dev/null || true), link=$(readlink -- "$dm_alias_dir/dangling.service" || true), output=$output)"
    fi
  done

  # display-manager.service masked (a link to /dev/null) blocks the re-enable too, and unmasking it is the fix, which the
  # live failure names as well.
  ln -s /dev/null "$dm_alias_dir/null.service"
  printf 'sddm.service\n' >"$dm_alias_dir/state"
  set +e
  dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/null.service" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
  dm_alias_preview_status=$?
  output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/null.service" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $dm_alias_preview_status -eq 0 && $status -eq 1 && "$(cat "$dm_alias_dir/state" 2>/dev/null)" == sddm.service ]] &&
    [[ "$output" == *"Failed to re-enable display manager(s): sddm.service"* ]] &&
    [[ "$output" == *"display-manager.service points at /dev/null, which blocks the re-enable: run 'sudo systemctl unmask display-manager.service', then run the uninstall again."* ]] &&
    python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="fail" and m["fail"]==["sddm.service"] and sys.argv[1] in d["warnings"] and "Would remove %s." % m["state_file"] not in d["actions"] else 1)' "Warning: sddm.service cannot be re-enabled while display-manager.service points at /dev/null: uninstall would keep it recorded and exit with an error (run 'sudo systemctl unmask display-manager.service' first)." <<<"$dm_alias_preview"; then
    pass "uninstall.sh --dry-run --json predicts the failed re-enable when display-manager.service is masked and names its unmask"
  else
    fail "uninstall.sh --dry-run --json masked display-manager.service (preview_status=$dm_alias_preview_status, status=$status, preview=$dm_alias_preview, output=$output)"
  fi

  # An empty regular file at display-manager.service is systemd's mask as well: it blocks the re-enable, and unmasking
  # display-manager.service is the fix, which the live failure names as well.
  : >"$dm_alias_dir/empty.service"
  printf 'sddm.service\n' >"$dm_alias_dir/state"
  set +e
  dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/empty.service" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
  dm_alias_preview_status=$?
  output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/empty.service" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $dm_alias_preview_status -eq 0 && $status -eq 1 && "$(cat "$dm_alias_dir/state" 2>/dev/null)" == sddm.service ]] &&
    [[ "$output" == *"Failed to re-enable display manager(s): sddm.service"* ]] &&
    [[ "$output" == *"display-manager.service is masked by an empty file, which blocks the re-enable: run 'sudo systemctl unmask display-manager.service', then run the uninstall again."* ]] &&
    python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="fail" and m["fail"]==["sddm.service"] and m["skip"]==[] and sys.argv[1] in d["warnings"] and "Would remove %s." % m["state_file"] not in d["actions"] else 1)' "Warning: sddm.service cannot be re-enabled while display-manager.service is masked by an empty file: uninstall would keep it recorded and exit with an error (run 'sudo systemctl unmask display-manager.service' first)." <<<"$dm_alias_preview"; then
    pass "uninstall.sh --dry-run --json predicts the failed re-enable when display-manager.service is an empty file and names its unmask"
  else
    fail "uninstall.sh --dry-run --json empty display-manager.service (preview_status=$dm_alias_preview_status, status=$status, preview=$dm_alias_preview, output=$output)"
  fi

  # A non-empty regular file there is a unit of its own that graphical.target starts: systemctl enable still refuses
  # sddm.service next to it, so the live run keeps it as the display manager and finishes, as the preview predicts.
  printf '[Service]\nExecStart=/usr/bin/true\n' >"$dm_alias_dir/unit.service"
  printf 'sddm.service\n' >"$dm_alias_dir/state"
  set +e
  dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/unit.service" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
  dm_alias_preview_status=$?
  output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/unit.service" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
    [[ "$output" == *"Warning: sddm.service not re-enabled: only one display manager can be enabled; kept display-manager.service."* && "$output" != *"Failed to re-enable"* ]] &&
    python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="skip-only" and m["skip"]==["sddm.service"] and m["reenable"]==[] and m["fail"]==[] and "Warning: sddm.service would not be re-enabled if it cannot be enabled next to display-manager.service: only one display manager can be enabled." in d["warnings"] and "Would remove %s." % m["state_file"] in d["actions"] else 1)' <<<"$dm_alias_preview"; then
    pass "uninstall.sh keeps a non-empty display-manager.service unit as the display manager and finishes, as --dry-run --json predicts"
  else
    fail "uninstall.sh non-empty display-manager.service unit (preview_status=$dm_alias_preview_status, status=$status, preview=$dm_alias_preview, output=$output)"
  fi

  # A link to a non-empty unit file outside the unit path is a unit file of its own as well, even when named after the
  # recorded unit (a patched sddm.service next to the stock one): systemd 262 reports sddm.service enabled by the link's
  # name and refuses to replace the link, so with sddm.service recorded alone or with gdm.service the live run keeps it as
  # the display manager, leaves it as it is and finishes, as the preview predicts. A link that is the unit's own file
  # through a path outside the unit path (a /lib-style directory link, a link back to the stock file), and a relative one
  # to a same-named file inside it, are the unit's alias, which its enable accepts: sddm.service is re-enabled as before.
  # systemd reads the target with the directories on its way resolved, so a relative link out of the unit path (as ln -sr
  # writes) or one through a directory link out of it ($dm_alias_dir/custom) is kept the same way, also when it is named
  # after a recorded gdm.service that is masked or gone: the live run skips gdm.service for that and keeps the link, as
  # the preview, which judges sddm.service alone, predicts. A relative link out of the unit path whose raw target lies in
  # it and is named after the enabled sddm.service is that unit's alias, which its enable accepts, as with systemd 262.
  # The link's own target, with only its last component kept, decides: one out of the unit path that links back into it
  # to another unit's file (cage-back.service to cage.service, not enabled) is kept as a unit file of its own too.
  mkdir -p "$TMP_DIR/dm_outside" "$dm_alias_dir/sub"
  printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$dm_alias_dir/sddm.service"
  cp -- "$dm_alias_dir/sddm.service" "$TMP_DIR/dm_outside/sddm.service"
  cp -- "$dm_alias_dir/sddm.service" "$TMP_DIR/dm_outside/kiosk.service"
  cp -- "$dm_alias_dir/sddm.service" "$TMP_DIR/dm_outside/gdm.service"
  cp -- "$dm_alias_dir/sddm.service" "$dm_alias_dir/sub/sddm.service"
  printf '[Service]\nExecStart=/usr/bin/cage -- foot\n' >"$dm_alias_dir/cage.service"
  ln -sfn -- "$dm_alias_dir" "$TMP_DIR/dm_libstyle"
  ln -sfn -- "$TMP_DIR/dm_outside" "$dm_alias_dir/custom"
  ln -sfn -- "$dm_alias_dir/sddm.service" "$TMP_DIR/dm_outside/sddm-back.service"
  ln -sfn -- "$dm_alias_dir/cage.service" "$TMP_DIR/dm_outside/cage-back.service"
  for dm_alias_row in "$TMP_DIR/dm_outside/sddm.service|sddm.service|keep" \
    "$TMP_DIR/dm_outside/sddm.service|gdm.service sddm.service|keep" "$TMP_DIR/dm_libstyle/sddm.service|sddm.service|reenable" \
    "$TMP_DIR/dm_outside/sddm-back.service|sddm.service|reenable" "$TMP_DIR/dm_outside/cage-back.service|sddm.service|keep" \
    "sub/sddm.service|sddm.service|reenable" \
    "../dm_outside/kiosk.service|sddm.service|keep" "custom/kiosk.service|sddm.service|keep" \
    "../dm_outside/sddm.service|sddm.service|reenable" "../dm_outside/gdm.service|gdm.service sddm.service|keep|masked" \
    "../dm_outside/gdm.service|gdm.service sddm.service|keep|not-found"; do
    IFS='|' read -r dm_alias_to dm_alias_record dm_alias_want dm_alias_gdm_state <<<"$dm_alias_row"
    read -r -a dm_alias_units <<<"$dm_alias_record"
    dm_alias_row_env=()
    [[ -z "$dm_alias_gdm_state" ]] || dm_alias_row_env=(STUB_SYSTEMCTL_FAIL_UNIT=gdm.service STUB_GDM_STATE="$dm_alias_gdm_state")
    ln -sfn -- "$dm_alias_to" "$dm_alias_dir/outside.service"
    printf '%s\n' "${dm_alias_units[@]}" >"$dm_alias_dir/state"
    set +e
    dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" "${dm_alias_row_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/outside.service" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
    dm_alias_preview_status=$?
    output="$(env "${dm_alias_env[@]}" "${dm_alias_row_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/outside.service" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    dm_alias_live_ok=1
    if [[ "$dm_alias_want" == keep ]]; then
      for dm_alias_unit in "${dm_alias_units[@]}"; do
        # A masked or gone gdm.service is skipped for that, not for the link kept.
        [[ -n "$dm_alias_gdm_state" && "$dm_alias_unit" == gdm.service ]] ||
          [[ "$output" == *"Warning: $dm_alias_unit not re-enabled: only one display manager can be enabled; kept display-manager.service."* ]] ||
          dm_alias_live_ok=0
      done
      [[ "$output" != *"Failed to re-enable"* && "$(readlink -- "$dm_alias_dir/outside.service")" == "$dm_alias_to" ]] || dm_alias_live_ok=0
    else
      [[ "$output" == *"Reboot to return to sddm.service ("* ]] || dm_alias_live_ok=0
    fi
    if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" && $dm_alias_live_ok -eq 1 ]] &&
      python3 -c '
import json, sys
d = json.load(sys.stdin)
m = d["display_managers"]
units = sys.argv[1].split()[::-1]
kept = [u for u in units if not (sys.argv[3] and u == "gdm.service")]
if sys.argv[2] == "keep":
    ok = m["status"] == "skip-only" and m["reenable"] == [] and m["skip"] == units and all(
        "Warning: %s would not be re-enabled if it cannot be enabled next to display-manager.service: only one display manager can be enabled." % u
        in d["warnings"] for u in kept)
else:
    ok = m["status"] == "reenable" and m["reenable"] == units and m["skip"] == []
sys.exit(0 if ok and m["fail"] == [] and "Would remove %s." % m["state_file"] in d["actions"] else 1)' "$dm_alias_record" "$dm_alias_want" "$dm_alias_gdm_state" <<<"$dm_alias_preview"; then
      pass "uninstall.sh and --dry-run --json agree on a display-manager.service link to ${dm_alias_to#"$TMP_DIR"/} with $dm_alias_record recorded ($dm_alias_want${dm_alias_gdm_state:+, gdm.service $dm_alias_gdm_state})"
    else
      fail "uninstall.sh display-manager.service link to ${dm_alias_to#"$TMP_DIR"/} with $dm_alias_record recorded (want=$dm_alias_want, gdm=${dm_alias_gdm_state:-enabled}, preview_status=$dm_alias_preview_status, status=$status, preview=$dm_alias_preview, output=$output)"
    fi
  done
  rm -rf -- "$dm_alias_dir/outside.service" "$dm_alias_dir/sddm.service" "$dm_alias_dir/sub" "$dm_alias_dir/custom" "$TMP_DIR/dm_outside" "$TMP_DIR/dm_libstyle" \
    "$dm_alias_dir/cage.service"

  # A display-manager.service moved aside on install.sh's advice (here a link to a non-empty unit file) is named with the
  # command that moves it back while nothing takes its place: with no record, or only ly@tty1.service recorded (a
  # template instance never takes display-manager.service), the preview, text and JSON alike, and the live run print it;
  # with sddm.service recorded and re-enabled, neither does. It changes no JSON status.
  dm_alias_moved="$dm_alias_dir/moved.service"
  printf '[Service]\nExecStart=/usr/bin/cage -- foot\n' >"$dm_alias_dir/kiosk.service"
  ln -sfn -- "$dm_alias_dir/kiosk.service" "$dm_alias_moved.lightxdm-moved"
  printf -v dm_alias_back 'Warning: display-manager.service was moved aside to %s; move it back with: sudo mv -T -- %q %q && sudo systemctl daemon-reload' \
    "$dm_alias_moved.lightxdm-moved" "$dm_alias_moved.lightxdm-moved" "$dm_alias_moved"
  for dm_alias_case in none:absent ly@tty1.service:reenable sddm.service:reenable; do
    IFS=: read -r dm_alias_record dm_alias_want <<<"$dm_alias_case"
    rm -f -- "$dm_alias_moved" "$dm_alias_dir/state"
    [[ "$dm_alias_record" == none ]] || printf '%s\n' "$dm_alias_record" >"$dm_alias_dir/state"
    set +e
    dm_alias_text="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_moved" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
    dm_alias_text_status=$?
    dm_alias_preview="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_moved" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
    dm_alias_preview_status=$?
    output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_moved" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    dm_alias_hinted=1
    [[ "$dm_alias_record" != sddm.service ]] || dm_alias_hinted=0
    if [[ $dm_alias_text_status -eq 0 && $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
      [[ $(grep -cFx -- "$dm_alias_back" <<<"$dm_alias_text") -eq $dm_alias_hinted && $(grep -cFx -- "$dm_alias_back" <<<"$output") -eq $dm_alias_hinted ]] &&
      python3 -c 'import json,sys; d=json.load(sys.stdin); sys.exit(0 if d["display_managers"]["status"]==sys.argv[1] and (sys.argv[2] in d["warnings"])==(sys.argv[3]=="1") else 1)' \
        "$dm_alias_want" "$dm_alias_back" "$dm_alias_hinted" <<<"$dm_alias_preview"; then
      pass "uninstall.sh and --dry-run name moving back a display-manager.service moved aside only while nothing takes its place (record: $dm_alias_record)"
    else
      fail "uninstall.sh display-manager.service moved aside (record: $dm_alias_record, text_status=$dm_alias_text_status, preview_status=$dm_alias_preview_status, status=$status, text=$dm_alias_text, preview=$dm_alias_preview, output=$output)"
    fi
  done
  # With nothing recorded to take display-manager.service, neither names it for what is no unit install.sh moved aside
  # (a directory dm_block_fix moved, an empty file, a dangling link), nor while display-manager.service is there.
  for dm_alias_case in directory:none empty:ly@tty1.service dangling:none present:none; do
    IFS=: read -r dm_alias_kind dm_alias_record <<<"$dm_alias_case"
    rm -rf -- "$dm_alias_moved" "$dm_alias_moved.lightxdm-moved" "$dm_alias_dir/state"
    [[ "$dm_alias_record" == none ]] || printf '%s\n' "$dm_alias_record" >"$dm_alias_dir/state"
    dm_alias_what="a $dm_alias_kind .lightxdm-moved"
    case "$dm_alias_kind" in
      directory) mkdir -- "$dm_alias_moved.lightxdm-moved" ;;
      empty) : >"$dm_alias_moved.lightxdm-moved" && dm_alias_what="an empty .lightxdm-moved" ;;
      dangling) ln -s -- "$dm_alias_dir/gone.service" "$dm_alias_moved.lightxdm-moved" ;;
      present)
        cp -- "$dm_alias_dir/kiosk.service" "$dm_alias_moved.lightxdm-moved" && cp -- "$dm_alias_dir/kiosk.service" "$dm_alias_moved"
        dm_alias_what="a unit moved aside while display-manager.service is there"
        ;;
    esac
    set +e
    dm_alias_text="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_moved" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
    dm_alias_text_status=$?
    output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_moved" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    if [[ $dm_alias_text_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" && "$dm_alias_text$output" != *"was moved aside"* ]]; then
      pass "uninstall.sh and --dry-run name no move back for $dm_alias_what (record: $dm_alias_record)"
    else
      fail "uninstall.sh with $dm_alias_what (record: $dm_alias_record, text_status=$dm_alias_text_status, status=$status, text=$dm_alias_text, output=$output)"
    fi
  done
  rm -rf -- "$dm_alias_moved" "$dm_alias_moved.lightxdm-moved" "$dm_alias_dir/kiosk.service"

  # A directory there, or a FIFO, socket or device node, is neither a link nor a unit file, and systemctl enable refuses
  # sddm.service next to it: the preview predicts the failure (the record kept) and names moving it aside, the live run
  # exits 1 naming the same fix and keeps the record, and once that fix has run (only when it is exactly the expected
  # command; sudo is stubbed) a rerun re-enables sddm.service and removes the record. No run names moving it back.
  for dm_alias_odd in 'directory|is a directory, not a unit file or link' 'fifo|is not a unit file or link'; do
    dm_alias_path="$dm_alias_dir/${dm_alias_odd%%|*}.service"
    if [[ "${dm_alias_odd%%|*}" == directory ]]; then
      mkdir "$dm_alias_path"
    else
      mkfifo "$dm_alias_path"
    fi
    printf -v dm_alias_mv 'sudo mv -T --backup=numbered -- %q %q' "$dm_alias_path" "$dm_alias_path.lightxdm-moved"
    printf 'sddm.service\n' >"$dm_alias_dir/state"
    set +e
    dm_alias_text="$(env -u SUDO_USER "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_path" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
    dm_alias_text_status=$?
    output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_path" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    dm_alias_state="$(cat "$dm_alias_dir/state" 2>/dev/null)"
    dm_alias_fix="${dm_alias_text#*"(run '"}"
    dm_alias_fix="${dm_alias_fix%%"' first)"*}"
    [[ "$dm_alias_fix" == "$dm_alias_mv" ]] && env "${dm_alias_env[@]}" bash -c "$dm_alias_fix"
    dm_alias_fix_status=$?
    dm_alias_rerun="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_path" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    dm_alias_rerun_status=$?
    set -e
    if [[ $dm_alias_text_status -eq 0 && "$dm_alias_text" != *"Would remove $dm_alias_dir/state."* ]] &&
      [[ "$dm_alias_text" == *"Warning: sddm.service cannot be re-enabled while display-manager.service ${dm_alias_odd#*|}: uninstall would keep it recorded and exit with an error (run '$dm_alias_mv' first)."* ]] &&
      [[ $status -eq 1 && "$dm_alias_state" == sddm.service && "$output" == *"Failed to re-enable display manager(s): sddm.service"* ]] &&
      [[ "$output" == *"display-manager.service ${dm_alias_odd#*|}, which blocks the re-enable: run '$dm_alias_mv', then run the uninstall again."* ]] &&
      [[ $dm_alias_fix_status -eq 0 && ! -e "$dm_alias_path" && $dm_alias_rerun_status -eq 0 && ! -e "$dm_alias_dir/state" ]] &&
      [[ "$dm_alias_rerun" == *"Reboot to return to sddm.service ("* && "$dm_alias_text$output$dm_alias_rerun" != *"was moved aside"* ]]; then
      pass "uninstall.sh predicts and names moving aside a ${dm_alias_odd%%|*} at display-manager.service, and re-enables sddm.service once the fix has run"
    else
      fail "uninstall.sh ${dm_alias_odd%%|*} at display-manager.service (text_status=$dm_alias_text_status, status=$status, state=$dm_alias_state, fix=$dm_alias_fix, fix_status=$dm_alias_fix_status, rerun_status=$dm_alias_rerun_status, text=$dm_alias_text, output=$output, rerun=$dm_alias_rerun)"
    fi
  done

  # A link there that loops (to itself, or through a second link named after gdm.service) or whose path passes through a
  # regular file (ending in gdm.service too) makes systemctl enable fail, and the live run does not take it for a dangling
  # link to remove: the preview predicts the failure and names removing the link, the live run exits 1 naming the same
  # fix and keeps the record, and once that fix has run (only when it is exactly the expected command; sudo is stubbed) a
  # rerun re-enables gdm.service and removes the record. The verdict does not depend on the locale: with tr_TR.UTF-8
  # installed, the rows run under it too.
  mkdir -p "$dm_alias_dir/loop"
  dm_alias_locales=(C)
  if grep -qi '^tr_TR\.utf-\?8$' <<<"$(locale -a 2>/dev/null)"; then
    dm_alias_locales+=(tr_TR.UTF-8)
  else
    skip "uninstall.sh looping or broken display-manager.service under tr_TR.UTF-8 (locale not installed)"
  fi
  for dm_alias_locale in "${dm_alias_locales[@]}"; do
    for dm_alias_odd in 'self|is a symbolic link loop' 'loop|is a symbolic link loop' 'notdir|points through a non-directory'; do
      dm_alias_path="$dm_alias_dir/${dm_alias_odd%%|*}.service"
      case "${dm_alias_odd%%|*}" in
        self) ln -sfn "$dm_alias_path" "$dm_alias_path" ;;
        loop) ln -sfn "$dm_alias_dir/loop/gdm.service" "$dm_alias_path" && ln -sfn "$dm_alias_path" "$dm_alias_dir/loop/gdm.service" ;;
        notdir) ln -sfn "$dm_alias_dir/gdm.service/gdm.service" "$dm_alias_path" ;;
      esac
      dm_alias_loop_env=("${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_path" LANG="$dm_alias_locale" LC_ALL="$dm_alias_locale")
      printf -v dm_alias_rm 'sudo rm -- %q' "$dm_alias_path"
      dm_alias_warn="cannot be re-enabled while display-manager.service ${dm_alias_odd#*|}: uninstall would keep it recorded and exit with an error (run '$dm_alias_rm' first)."
      printf 'sddm.service\ngdm.service\n' >"$dm_alias_dir/state"
      set +e
      dm_alias_preview="$(env -u SUDO_USER "${dm_alias_loop_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
      dm_alias_preview_status=$?
      output="$(env "${dm_alias_loop_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
      status=$?
      dm_alias_state="$(cat "$dm_alias_dir/state" 2>/dev/null)"
      [[ "$output" == *"display-manager.service ${dm_alias_odd#*|}, which blocks the re-enable: run '$dm_alias_rm', then run the uninstall again."* ]] &&
        env "${dm_alias_loop_env[@]}" bash -c "$dm_alias_rm"
      dm_alias_fix_status=$?
      dm_alias_rerun="$(env "${dm_alias_loop_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
      dm_alias_rerun_status=$?
      set -e
      if [[ $dm_alias_preview_status -eq 0 && $status -eq 1 && "$dm_alias_state" == $'sddm.service\ngdm.service' ]] &&
        [[ "$output" == *"Failed to re-enable display manager(s): sddm.service gdm.service"* && $dm_alias_fix_status -eq 0 ]] &&
        [[ $dm_alias_rerun_status -eq 0 && ! -e "$dm_alias_dir/state" && "$dm_alias_rerun" == *"Reboot to return to gdm.service ("* ]] &&
        python3 -c 'import json,sys; d=json.load(sys.stdin); m=d["display_managers"]; sys.exit(0 if m["status"]=="fail" and m["fail"]==["gdm.service","sddm.service"] and m["reenable"]==[] and m["skip"]==[] and all("Warning: " + u + " " + sys.argv[1] in d["warnings"] for u in m["fail"]) and "Would remove %s." % m["state_file"] not in d["actions"] else 1)' "$dm_alias_warn" <<<"$dm_alias_preview"; then
        pass "uninstall.sh predicts and names removing display-manager.service when it ${dm_alias_odd#*|} (${dm_alias_odd%%|*}, $dm_alias_locale), and re-enables gdm.service once the fix has run"
      else
        fail "uninstall.sh display-manager.service that ${dm_alias_odd#*|} (${dm_alias_odd%%|*}, $dm_alias_locale, preview_status=$dm_alias_preview_status, status=$status, state=$dm_alias_state, fix_status=$dm_alias_fix_status, rerun_status=$dm_alias_rerun_status, preview=$dm_alias_preview, output=$output, rerun=$dm_alias_rerun)"
      fi
    done
  done

  # A template instance's own failed enable is never a warning: the run exits 1 and keeps it recorded, after
  # gdm.service came back (no link) and when the alias points at an enabled unit (no alias lookup then).
  for dm_alias_link in no-link display-manager.service; do
    if [[ "$dm_alias_link" == no-link ]]; then
      printf 'ly@tty1.service\ngdm.service\n' >"$dm_alias_dir/state"
      dm_alias_log=$'systemctl enable gdm.service\nsystemctl enable ly@tty1.service\nsystemctl is-enabled ly@tty1.service'
    else
      printf 'ly@tty1.service\n' >"$dm_alias_dir/state"
      dm_alias_log=$'systemctl enable ly@tty1.service\nsystemctl is-enabled ly@tty1.service'
    fi
    : >"$STUB_LOG"
    set +e
    output="$(env "${dm_alias_env[@]}" DISPLAY_MANAGER_LINK="$dm_alias_dir/$dm_alias_link" STUB_SYSTEMCTL_FAIL_UNIT=ly@tty1.service unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -eq 1 && "$(cat "$dm_alias_dir/state" 2>/dev/null)" == ly@tty1.service && "$log_content" == "$dm_alias_log" ]] &&
      [[ "$output" == *"Failed to re-enable display manager(s): ly@tty1.service"* && "$output" != *"Warning: ly@tty1.service not re-enabled"* ]]; then
      pass "uninstall.sh exits 1 and keeps ly@tty1.service recorded when its own enable fails ($dm_alias_link)"
    else
      fail "uninstall.sh failed template instance enable (link=$dm_alias_link, status=$status, state=$(cat "$dm_alias_dir/state" 2>/dev/null || true), log=$log_content, output=$output)"
    fi
  done

  # A recorded unit that was removed or masked since install is skipped, not kept forever.
  for dm_gone_state in not-found masked masked-runtime; do
    mkdir -p "$(dirname -- "$DM_STATE_FILE")"
    printf '%s\n' sddm.service greetd.service >"$DM_STATE_FILE"
    : >"$STUB_LOG"
    set +e
    output="$(env STUB_SYSTEMCTL_FAIL_UNIT=sddm.service STUB_SYSTEMCTL_STATE="$dm_gone_state" TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login" OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -eq 0 && ! -e "$DM_STATE_FILE" && "$output" == *"Warning: sddm.service is"* &&
      "$log_content" == *"systemctl enable greetd.service"* ]]; then
      pass "uninstall.sh skips a $dm_gone_state display manager and finishes"
    else
      fail "uninstall.sh with $dm_gone_state display manager (status=$status, log=$log_content, output=$output)"
    fi
  done
  mkdir -p "$(dirname -- "$DM_STATE_FILE")"
  printf '%s' sddm.service >"$DM_STATE_FILE"

  : >"$STUB_LOG"
  set +e
  output="$(env TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login" OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && ! -e "$DM_STATE_FILE" && "$log_content" == 'systemctl enable sddm.service' &&
    "$output" == *"Uninstall complete. Reboot to return to sddm.service (enabled for the next boot, not started now)."* &&
    "$output" != *"Changes will take effect at the next login or reboot."* ]]; then
    pass "uninstall.sh enables only recorded display managers and removes state"
  else
    fail "uninstall.sh sddm.service without a final newline (status=$status, log=$log_content, output=$output)"
  fi

  : >"$STUB_LOG"
  set +e
  output="$(env TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login" OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -s "$STUB_LOG" &&
    "$output" == *"Uninstall complete. Changes will take effect at the next login or reboot."* &&
    "$output" != *"Reboot to return to"* ]]; then
    pass "uninstall.sh enables nothing when display manager state is absent"
  else
    fail "uninstall.sh missing display manager state (status=$status, output=$output)"
  fi
fi

# Non-root live uninstall refuses when the machine login owner record or its directory cannot be read,
# keeping --dry-run unchanged and still letting a non-owner remove their own home when the record is readable.
uninstall_unreadable_owner_case() (
  local root="$TMP_DIR/uninstall_unreadable_owner"
  local owner_dir="$root/etc/lightxdm" owner_file="$root/etc/lightxdm/owner-uid"
  local shared_dir="$root/shared" home="$root/home"
  local other_uid="$((EUID + 1))"
  local out_f="$root/stdout" err_f="$root/stderr" out="" err="" rc=0
  local home_before="" shared_before="" owner_before=""
  local -a home_files=(
    "$home/.bash_profile"
    "$home/.xinitrc"
    "$home/.zprofile"
    "$home/.local/state/lightxdm/install-choices"
  )
  local -a shared_files=(
    "$shared_dir/login"
    "$shared_dir/login.lightxdm.bak"
    "$shared_dir/pam-keyring"
    "$shared_dir/dm-state"
    "$shared_dir/getty.d/lightxdm-autologin.conf"
    "$shared_dir/49-nopasswd.rules"
  )

  rm -rf -- "$root"
  mkdir -p "$owner_dir" "$shared_dir/getty.d" "$home/.local/state/lightxdm" || return 1
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT
  chmod 755 -- "$owner_dir" || return 1

  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile" || return 1
  cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc" || return 1
  cat >"$home/.zprofile" <<'EOF' || return 1
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
  printf 'de=i3\nno_packages=1\n' >"$home/.local/state/lightxdm/install-choices" || return 1

  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' >"$shared_dir/login.lightxdm.bak" || return 1
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'auth       [default=ignore]   pam_gnome_keyring.so' \
    >"$shared_dir/login" || return 1
  printf 'gnome\n' >"$shared_dir/pam-keyring" || return 1
  printf 'sddm.service\n' >"$shared_dir/dm-state" || return 1
  cat >"$shared_dir/getty.d/lightxdm-autologin.conf" <<'EOF' || return 1
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM
EOF
  cp -- "$POLKIT_RULE_SRC" "$shared_dir/49-nopasswd.rules" || return 1

  home_before="$(sha256sum -- "${home_files[@]}")" || return 1
  shared_before="$(sha256sum -- "${shared_files[@]}")" || return 1

  run_uown() {
    : >"$STUB_LOG"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u TARGET_HOME -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$home" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$shared_dir/login" \
      GNOME_SESSION_TYPE_DEST="$shared_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$shared_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$shared_dir/pam-login-base" \
      DM_STATE_FILE="$shared_dir/dm-state" \
      DISPLAY_MANAGER_LINK="$shared_dir/display-manager.service" \
      OVERRIDE_DIR="$shared_dir/getty.d" \
      POLKIT_RULE="$shared_dir/49-nopasswd.rules" \
      bash "$REPO_ROOT/uninstall.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
  }

  # 1. Mode-0600 owner-uid (modeled via 000 for non-root): live uninstall refuses and leaves home untouched; --dry-run stays unchanged.
  printf '%s\n' "$EUID" >"$owner_file" || return 1
  chmod 000 -- "$owner_file" || return 1

  run_uown
  if [[ $rc -ne 1 || "$err" != *"Please run as root (with sudo)."* ||
    "$out" == *"Home uninstall complete."* || "$out" == *"Removing"* ||
    "$err" != *"Machine login owner: unknown (needs root to inspect $owner_file)."* ||
    "$err" == *"Permission denied"* || -s "$STUB_LOG" ]] ||
    [[ "$(sha256sum -- "${home_files[@]}" 2>/dev/null)" != "$home_before" ]] ||
    [[ "$(sha256sum -- "${shared_files[@]}" 2>/dev/null)" != "$shared_before" ]]; then
    echo "mode-0600 owner-uid live: rc=$rc out=$out err=$err log=$(<"$STUB_LOG")"
    return 1
  fi

  run_uown --dry-run
  if [[ $rc -ne 0 || -n "$err" ||
    "$out" != *"Machine login owner: unknown (needs root to inspect $owner_file)."* ||
    "$out" != *"Dry run complete: no files or systemd units were modified."* ||
    "$out" == *"Please run as root (with sudo)."* || -s "$STUB_LOG" ]] ||
    [[ "$(sha256sum -- "${home_files[@]}" 2>/dev/null)" != "$home_before" ]]; then
    echo "mode-0600 owner-uid dry-run: rc=$rc out=$out err=$err"
    return 1
  fi

  run_uown --dry-run --json
  if [[ $rc -ne 0 || -n "$err" || -s "$STUB_LOG" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
owner = sys.argv[2]
assert d["mode"] == "uninstall-dry-run" and d["needs_root"] is True and d["machine_owner_uid"] is None, d
assert any(f"Machine login owner: unknown (needs root to inspect {owner})." in n for n in d["notes"]), d["notes"]
' "$out" "$owner_file"; }; then
    echo "mode-0600 owner-uid dry-run json: rc=$rc out=$out err=$err"
    return 1
  fi

  # 2. Mode-0700 owner directory (modeled via 000 for non-root): live uninstall refuses and leaves home untouched; --dry-run stays unchanged.
  chmod 644 -- "$owner_file" || return 1
  chmod 000 -- "$owner_dir" || return 1

  run_uown
  if [[ $rc -ne 1 || "$err" != *"Please run as root (with sudo)."* ||
    "$out" == *"Home uninstall complete."* || "$out" == *"Removing"* ||
    "$err" != *"Machine login owner: unknown (needs root to inspect $owner_file)."* ||
    "$err" == *"Permission denied"* || -s "$STUB_LOG" ]] ||
    [[ "$(sha256sum -- "${home_files[@]}" 2>/dev/null)" != "$home_before" ]] ||
    [[ "$(sha256sum -- "${shared_files[@]}" 2>/dev/null)" != "$shared_before" ]]; then
    chmod 755 -- "$owner_dir"
    echo "mode-0700 owner dir live: rc=$rc out=$out err=$err log=$(<"$STUB_LOG")"
    return 1
  fi

  run_uown --dry-run
  chmod 755 -- "$owner_dir" || return 1
  if [[ $rc -ne 0 || -n "$err" ||
    "$out" != *"Machine login owner: unknown (needs root to inspect $owner_file)."* ||
    "$out" != *"Dry run complete: no files or systemd units were modified."* ||
    "$out" == *"Please run as root (with sudo)."* || -s "$STUB_LOG" ]] ||
    [[ "$(sha256sum -- "${home_files[@]}" 2>/dev/null)" != "$home_before" ]]; then
    echo "mode-0700 owner dir dry-run: rc=$rc out=$out err=$err"
    return 1
  fi

  # 3. Readable owner-uid naming another UID still lets a non-owner remove their own home configuration.
  printf '%s\n' "$other_uid" >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  owner_before="$(sha256sum -- "$owner_file")" || return 1

  run_uown
  if [[ $rc -ne 0 || "$out" != *"Home uninstall complete."* ||
    "$err" == *"Please run as root (with sudo)."* ||
    "$err" != *"Machine login owner: UID $other_uid"* ||
    "$err" != *"Skipping shared rollback for target UID $EUID (invoking UID $EUID)."* ||
    -e "$home/.bash_profile" || -e "$home/.xinitrc" || -e "$home/.local/state/lightxdm/install-choices" ||
    ! -f "$home/.zprofile" || -s "$STUB_LOG" ]] ||
    ! grep -Fq '# user zsh config' "$home/.zprofile" ||
    grep -Fq 'lightXDM TTY1 auto-start' "$home/.zprofile" ||
    [[ "$(sha256sum -- "${shared_files[@]}" 2>/dev/null)" != "$shared_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "readable non-owner live: rc=$rc out=$out err=$err log=$(<"$STUB_LOG")"
    return 1
  fi
)
if [[ $EUID -eq 0 ]]; then
  skip "non-root live uninstall refuses an unreadable owner record or directory (running as root)"
elif output="$(uninstall_unreadable_owner_case 2>&1)"; then
  pass "non-root live uninstall refuses a mode-0600 owner-uid or mode-0700 owner directory without touching home while keeping --dry-run and non-owner home removal working"
else
  fail "non-root live uninstall unreadable owner handling (output=$output)"
fi

# Without an owner, only definite evidence of shared settings stops a non-root home uninstall.
uninstall_nonroot_guards_case() (
  local root="$TMP_DIR/uninstall_nonroot_guards"
  local owner_dir="$root/etc/lightxdm" owner_file="$root/etc/lightxdm/owner-uid"
  local shared_dir="$root/shared" home="" other_home="$root/other_home"
  local other_uid="$((EUID + 1))"
  local out_f="$root/stdout" err_f="$root/stderr" out="" err="" rc=0
  local home_before="" other_before="" shared_before="" owner_before=""
  local ko_state="" note=""
  local -a home_files=() other_files=() shared_files=(
    "$shared_dir/login"
    "$shared_dir/login.lightxdm.bak"
    "$shared_dir/pam-keyring"
    "$shared_dir/dm-state"
    "$shared_dir/getty.d/lightxdm-autologin.conf"
    "$shared_dir/49-nopasswd.rules"
  )

  rm -rf -- "$root"
  mkdir -p "$owner_dir" "$shared_dir/getty.d" || return 1
  chmod 755 -- "$owner_dir" || return 1

  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' >"$shared_dir/login.lightxdm.bak" || return 1
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'auth       [default=ignore]   pam_gnome_keyring.so' \
    >"$shared_dir/login" || return 1
  printf 'gnome\n' >"$shared_dir/pam-keyring" || return 1
  printf 'sddm.service\n' >"$shared_dir/dm-state" || return 1
  cat >"$shared_dir/getty.d/lightxdm-autologin.conf" <<'EOF' || return 1
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM
EOF
  cp -- "$POLKIT_RULE_SRC" "$shared_dir/49-nopasswd.rules" || return 1
  shared_before="$(sha256sum -- "${shared_files[@]}")" || return 1

  populate_home() {
    local target="$1"
    rm -rf -- "$target"
    mkdir -p "$target/.local/state/lightxdm" || return 1
    cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$target/.bash_profile" || return 1
    cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$target/.xinitrc" || return 1
    cat >"$target/.zprofile" <<'EOF' || return 1
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
    printf 'de=i3\nno_packages=1\n' >"$target/.local/state/lightxdm/install-choices" || return 1
  }

  run_unr() {
    local run_home="$1" run_target="$2"
    shift 2
    local -a target_env=(-u TARGET_HOME)
    if [[ -n "$run_target" ]]; then
      target_env=(TARGET_HOME="$run_target")
    fi
    : >"$STUB_LOG"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      "${target_env[@]}" \
      HOME="$run_home" PATH="$sudo_hard_fail_dir:$PATH" INITCPIO_ROOT="$root" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$shared_dir/login" \
      GNOME_SESSION_TYPE_DEST="$shared_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$shared_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$shared_dir/pam-login-base" \
      DM_STATE_FILE="$shared_dir/dm-state" \
      DISPLAY_MANAGER_LINK="$shared_dir/display-manager.service" \
      OVERRIDE_DIR="$shared_dir/getty.d" \
      POLKIT_RULE="$shared_dir/49-nopasswd.rules" \
      bash "$REPO_ROOT/uninstall.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
  }

  # 1. Non-root live --keyring-only refuses with "Please run as root (with sudo)." even when
  # MACHINE_OWNER_FILE names another user, is absent (none), or is corrupt ("").
  home="$root/home_keyring_only"
  populate_home "$home" || return 1
  home_files=(
    "$home/.bash_profile"
    "$home/.xinitrc"
    "$home/.zprofile"
    "$home/.local/state/lightxdm/install-choices"
  )
  home_before="$(sha256sum -- "${home_files[@]}")" || return 1

  for ko_state in other absent corrupt; do
    case "$ko_state" in
      other)
        printf '%s\n' "$other_uid" >"$owner_file" || return 1
        chmod 644 -- "$owner_file" || return 1
        owner_before="$(sha256sum -- "$owner_file")" || return 1
        ;;
      absent)
        rm -f -- "$owner_file"
        owner_before=""
        note="Machine login owner: unassigned. To adopt the shared configuration, run sudo $CMD_INSTALL --set-owner <user>."
        ;;
      corrupt)
        printf 'corrupt\n' >"$owner_file" || return 1
        chmod 644 -- "$owner_file" || return 1
        owner_before="$(sha256sum -- "$owner_file")" || return 1
        note="Cannot read a single non-root UID from $owner_file. After correcting the owner record, run sudo $CMD_INSTALL --set-owner <user>."
        ;;
    esac
    run_unr "$home" "" --keyring-only
    if [[ $rc -ne 1 || -n "$out" || "$err" != "Please run as root (with sudo)." || -s "$STUB_LOG" ]] ||
      [[ "$(sha256sum -- "${home_files[@]}" 2>/dev/null)" != "$home_before" ]] ||
      [[ "$(sha256sum -- "${shared_files[@]}" 2>/dev/null)" != "$shared_before" ]] ||
      { [[ "$ko_state" == absent ]] && [[ -e "$owner_file" ]]; } ||
      { [[ "$ko_state" != absent ]] && [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; }; then
      echo "non-root --keyring-only ($ko_state): rc=$rc out=$out err=$err log=$(<"$STUB_LOG")"
      return 1
    fi
    [[ "$ko_state" != other ]] || continue
    run_unr "$home" ""
    if [[ $rc -ne 1 || -n "$out" || -s "$STUB_LOG" ||
      "$err" != "=> Error: Shared login settings are still installed without a valid owner record at $owner_file.
=> $note Then run the uninstall again from the owner's account." ]] ||
      [[ "$(sha256sum -- "${home_files[@]}" 2>/dev/null)" != "$home_before" ]] ||
      [[ "$(sha256sum -- "${shared_files[@]}" 2>/dev/null)" != "$shared_before" ]] ||
      { [[ "$ko_state" == absent ]] && [[ -e "$owner_file" ]]; } ||
      { [[ "$ko_state" == corrupt ]] && [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; }; then
      echo "non-root unowned ($ko_state): rc=$rc out=$out err=$err log=$(<"$STUB_LOG")"
      return 1
    fi
  done

  # 2. Non-root live uninstall refuses TARGET_HOME != HOME before touching either home or shared files.
  printf '%s\n' "$other_uid" >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  owner_before="$(sha256sum -- "$owner_file")" || return 1
  home="$root/home_target_guard"
  populate_home "$home" || return 1
  populate_home "$other_home" || return 1
  home_files=(
    "$home/.bash_profile"
    "$home/.xinitrc"
    "$home/.zprofile"
    "$home/.local/state/lightxdm/install-choices"
  )
  other_files=(
    "$other_home/.bash_profile"
    "$other_home/.xinitrc"
    "$other_home/.zprofile"
    "$other_home/.local/state/lightxdm/install-choices"
  )
  home_before="$(sha256sum -- "${home_files[@]}")" || return 1
  other_before="$(sha256sum -- "${other_files[@]}")" || return 1

  run_unr "$home" "$other_home"
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != "=> Run without TARGET_HOME to remove your own home configuration." || -s "$STUB_LOG" ]] ||
    [[ "$(sha256sum -- "${home_files[@]}" 2>/dev/null)" != "$home_before" ]] ||
    [[ "$(sha256sum -- "${other_files[@]}" 2>/dev/null)" != "$other_before" ]] ||
    [[ "$(sha256sum -- "${shared_files[@]}" 2>/dev/null)" != "$shared_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "non-root TARGET_HOME != HOME: rc=$rc out=$out err=$err log=$(<"$STUB_LOG")"
    return 1
  fi

  # 3a. A clean machine needs no owner to remove home files.
  shared_dir="$root/clean"
  mkdir -p "$shared_dir" || return 1
  write_stock_login "$shared_dir/login" || return 1
  shared_files=("$shared_dir/login")
  shared_before="$(sha256sum -- "${shared_files[@]}")" || return 1
  rm -f -- "$owner_file"
  home="$root/home_absent_owner"
  populate_home "$home" || return 1
  run_unr "$home" ""
  if [[ $rc -ne 0 || "$out" != *"Home uninstall complete."* ||
    "$err" == *"Please run as root (with sudo)."* || "$out" == *"Uninstall complete."* ||
    "$err" != *"Machine login owner: unassigned. To adopt the shared configuration, run sudo $CMD_INSTALL --set-owner <user>."* ||
    "$err" != *"Skipping shared rollback for target UID $EUID (invoking UID $EUID)."* ||
    -e "$home/.bash_profile" || -e "$home/.xinitrc" || -e "$home/.local/state/lightxdm/install-choices" ||
    ! -f "$home/.zprofile" || -e "$owner_file" || -s "$STUB_LOG" ]] ||
    ! grep -Fq '# user zsh config' "$home/.zprofile" ||
    grep -Fq 'lightXDM TTY1 auto-start' "$home/.zprofile" ||
    [[ "$(sha256sum -- "${shared_files[@]}" 2>/dev/null)" != "$shared_before" ]]; then
    echo "non-root absent owner-uid: rc=$rc out=$out err=$err log=$(<"$STUB_LOG")"
    return 1
  fi

  # 3b. An unreadable login file gives no definite answer. Home cleanup still needs no sudo.
  chmod 000 -- "$shared_dir/login" || return 1
  printf 'corrupt\n' >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  owner_before="$(sha256sum -- "$owner_file")" || return 1
  home="$root/home_corrupt_owner"
  populate_home "$home" || return 1
  run_unr "$home" ""
  chmod 644 -- "$shared_dir/login" || return 1
  if [[ $rc -ne 0 || "$out" != *"Home uninstall complete."* ||
    "$err" == *"Please run as root (with sudo)."* || "$out" == *"Uninstall complete."* ||
    "$err" != *"Cannot read a single non-root UID from $owner_file."* ||
    "$err" != *"Skipping shared rollback for target UID $EUID (invoking UID $EUID)."* ||
    -e "$home/.bash_profile" || -e "$home/.xinitrc" || -e "$home/.local/state/lightxdm/install-choices" ||
    ! -f "$home/.zprofile" || -s "$STUB_LOG" ]] ||
    ! grep -Fq '# user zsh config' "$home/.zprofile" ||
    grep -Fq 'lightXDM TTY1 auto-start' "$home/.zprofile" ||
    [[ "$(sha256sum -- "${shared_files[@]}" 2>/dev/null)" != "$shared_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "non-root corrupt owner-uid: rc=$rc out=$out err=$err log=$(<"$STUB_LOG")"
    return 1
  fi
)
if [[ $EUID -eq 0 ]]; then
  skip "non-root live uninstall guards (--keyring-only, TARGET_HOME != HOME, absent/corrupt owner-uid) (running as root)"
elif output="$(uninstall_nonroot_guards_case 2>&1)"; then
  pass "non-root live uninstall with missing or corrupt owner-uid stops only for confirmed shared settings and keeps the keyring and target guards"
else
  fail "non-root live uninstall guards (output=$output)"
fi

# On a terminal uninstall.sh and enable-autologin.sh start themselves again through sudo, after every check that needs no
# root. A copy of the scripts has its default paths below the fixture, because an exported path variable, as the other
# cases use, is one of the reasons against the restart. The sudo stand-in only writes down what it was asked to run.
restart_with_sudo_case() (
  local root="$TMP_DIR/restart_with_sudo" tree="$TMP_DIR/restart_with_sudo/tree" home="$TMP_DIR/restart_with_sudo/home"
  local bin="$TMP_DIR/restart_with_sudo/bin" bare="$TMP_DIR/restart_with_sudo/no-sudo" etc="$TMP_DIR/restart_with_sudo/etc"
  local tool out rc extra=() redirect=() start="=> This needs root, so it starts again through sudo."
  local root_text="Please run as root (with sudo)."
  mkdir -p "$tree" "$home" "$bin" "$bare" "$etc"/{lightxdm,pam.d,systemd/system} "$root/other" || return 1
  cp -R -- "$REPO_ROOT"/{lib,dotfiles,uninstall.sh,enable-autologin.sh} "$tree" || return 1
  sed -i "s|/etc/|$etc/|g" "$tree"/*.sh "$tree"/lib/*.sh || return 1
  write_stock_login "$etc/pam.d/login"
  printf '%s\n' "$EUID" >"$etc/lightxdm/owner-uid"
  chmod 755 "$etc/lightxdm" && chmod 644 "$etc/lightxdm/owner-uid" || return 1
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >"%s"\nexit 7\n' "$root/sudo.args" >"$bin/sudo"
  # The fixture owner stands in for root on the record of the machine login owner.
  cat >"$bin/stat" <<EOF
#!/usr/bin/env bash
if [[ "\$1 \$2" == "-c %u %a" && "\${!#}" == "$etc/lightxdm"* ]]; then
  echo "0 \$(command -p stat -c %a -- "\${!#}")"
else
  command -p stat "\$@"
fi
EOF
  cat >"$bin/getent" <<EOF
#!/usr/bin/env bash
[[ "\$1" == passwd && ( "\$2" == $EUID || "\$2" == testuser ) ]] || exit 2
echo "testuser:x:$EUID:1000::\${PASSWD_HOME:-$home}:/bin/bash"
EOF
  chmod +x "$bin"/*
  for tool in bash cat dirname env grep id readlink sed sha256sum; do
    ln -s "$(command -v "$tool")" "$bare/$tool" || return 1
  done
  ln -s "$bin/stat" "$bin/getent" "$STUB_BIN/systemctl" "$bare/" || return 1

  # Run script $4 with the options $5... on a terminal and compare its status, what sudo got and a part of the output.
  ask() {
    local want_rc="$1" want_sudo="$2" want_text="$3" script="$4" got=""
    shift 4
    rm -f -- "$root/sudo.args"
    rc=0
    out="$(
      PYTHONDONTWRITEBYTECODE=1 timeout -k 5 60 python3 -B - "${redirect[@]}" env -u SHELLOPTS -u SUDO_USER -u SUDO_UID \
        -u TARGET_HOME -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u MACHINE_OWNER_FILE -u LOGIN_FILE -u OVERRIDE_DIR \
        -u PAM_KEYRING_STATE -u PAM_LOGIN_BASE_STATE -u GNOME_SESSION_TYPE_DEST -u DM_STATE_FILE -u DISPLAY_MANAGER_LINK \
        -u POLKIT_RULE -u SYSTEMD_UNIT_DIRS -u SYSTEMD_RUN_DIR -u INITCPIO_ROOT -u DISK_PASSWORD_RESULT_FILE \
        HOME="$home" USER=testuser PATH="$bin:$STUB_BIN:$PATH" "${extra[@]}" bash "$tree/$script" "$@" <<'PY'
import os
import pty
import sys

pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[1], sys.argv[1:])
out = b""
while True:
    try:
        data = os.read(fd, 65536)
    except OSError:  # how Linux reports that the other side is closed
        break
    out += data
sys.stdout.write(out.replace(b"\r\n", b"\n").decode())
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
    )" || rc=$?
    [[ ! -e "$root/sudo.args" ]] || got="$(<"$root/sudo.args")"
    # The line that says what happens is there exactly when sudo runs.
    if [[ $rc -ne $want_rc || "$got" != "${want_sudo:+-- bash $tree/$want_sudo}" || "$out" != *"$want_text"* ]] ||
      { [[ -n "$want_sudo" ]] && [[ "$out" != *"$start"* || "$out" == *"$root_text"* ]]; } ||
      { [[ -z "$want_sudo" ]] && [[ "$out" == *"$start"* ]]; }; then
      echo "$script $* (${extra[*]} ${redirect[*]}): rc=$rc sudo=[$got] out=$out"
      return 1
    fi
  }

  # The same script and arguments. The status is that of the run as root.
  ask 7 "uninstall.sh" "" uninstall.sh &&
    ask 7 "uninstall.sh --keyring-only" "" uninstall.sh --keyring-only &&
    ask 7 "enable-autologin.sh testuser" "" enable-autologin.sh testuser &&
    ask 7 "enable-autologin.sh --picture tux --preset-user testuser" "" enable-autologin.sh --picture tux --preset-user testuser &&
    ask 7 "enable-autologin.sh --disable --require-password" "" enable-autologin.sh --disable --require-password || return 1

  # Nothing that works without root asks for a password.
  ask 0 "" "Usage: bash $tree/uninstall.sh" uninstall.sh --help &&
    ask 0 "" "Dry run complete" uninstall.sh --dry-run &&
    ask 0 "" "Usage: bash $tree/enable-autologin.sh" enable-autologin.sh --help &&
    ask 0 "" "disabled" enable-autologin.sh --status || return 1

  # What can be refused without root is refused first.
  ask 1 "" "=> Unknown option: --bogus." uninstall.sh --bogus &&
    ask 1 "" "=> --json requires --dry-run." uninstall.sh --json &&
    ask 1 "" "=> Unknown option: --bogus." enable-autologin.sh --bogus &&
    ask 1 "" "=> Invalid username: 'a b'." enable-autologin.sh "a b" &&
    ask 1 "" "User 'ghost' does not exist." enable-autologin.sh ghost || return 1
  mkdir -p "$etc/systemd/system/getty@tty1.service.d/lightxdm-autologin.conf"
  ask 1 "" "lightxdm-autologin.conf is a directory" enable-autologin.sh testuser &&
    ask 1 "" "lightxdm-autologin.conf is a directory" enable-autologin.sh --disable || return 1
  rm -r -- "$etc/systemd/system/getty@tty1.service.d"
  printf 'not a unit\n' >"$etc/lightxdm/disabled-display-managers"
  ask 1 "" "Error: Invalid display manager unit name" uninstall.sh || return 1
  rm -- "$etc/lightxdm/disabled-display-managers"
  ln -s "$home" "$root/linked-home"
  extra=(HOME="$root/linked-home" PASSWD_HOME="$root/linked-home")
  ask 1 "" "Error: Refusing symlinked target home directory" uninstall.sh || return 1

  # Without a terminal, without sudo, below sudo, or with another target the message of a run without root stays.
  local reason
  for reason in stdin stderr no-sudo below-sudo TARGET_HOME="$home" LOGIN_FILE="$etc/pam.d/login" \
    MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" OVERRIDE_DIR="$etc/systemd/system/getty@tty1.service.d" \
    INITCPIO_ROOT="$root/other"; do
    redirect=() extra=()
    # shellcheck disable=SC2016  # the inner bash expands them
    case "$reason" in
      stdin) redirect=(bash -c '"$@" </dev/null' _) ;;
      stderr) redirect=(bash -c '"$@" 2>"$0"; rc=$?; cat -- "$0"; exit "$rc"' "$root/stderr") ;;
      no-sudo) extra=(PATH="$bare") ;;
      below-sudo) extra=(SUDO_USER=someone) ;;
      *) extra=("$reason") ;;
    esac
    ask 1 "" "$root_text" uninstall.sh && ask 1 "" "$root_text" enable-autologin.sh testuser || return 1
  done
  redirect=()
  # As root the script takes the home folder from the account, and no XDG_STATE_HOME: only a recorded one is found.
  extra=(PASSWD_HOME="$root/other")
  ask 1 "" "$root_text" uninstall.sh && ask 7 "uninstall.sh --keyring-only" "" uninstall.sh --keyring-only || return 1
  extra=(XDG_STATE_HOME="$root/state")
  ask 1 "" "$root_text" uninstall.sh || return 1
  printf '%s\n' "$root/state" >"$home/.lightxdm-state-home"
  ask 7 "uninstall.sh" "" uninstall.sh || return 1
  rm -- "$home/.lightxdm-state-home"
  # ZDOTDIR and XDG_CONFIG_HOME lead to a start block that no record names. With their usual values nothing is lost.
  mkdir -p "$home/.config" "$home/zsh"
  for reason in ZDOTDIR="$home/zsh" XDG_CONFIG_HOME="$home/zsh"; do
    extra=("$reason")
    ask 1 "" "$root_text" uninstall.sh && ask 7 "uninstall.sh --keyring-only" "" uninstall.sh --keyring-only || return 1
  done
  extra=(ZDOTDIR="$home" XDG_CONFIG_HOME="$home/.config")
  ask 7 "uninstall.sh" "" uninstall.sh || return 1
  extra=()

  # Only root can tell whose computer it is.
  chmod 000 "$etc/lightxdm/owner-uid"
  ask 7 "uninstall.sh" "Machine login owner: unknown" uninstall.sh && ask 7 "enable-autologin.sh --disable" "" enable-autologin.sh --disable || return 1
  chmod 644 "$etc/lightxdm/owner-uid"
  # Another account than the owner gets its refusal, and removes its own home configuration, without a password.
  printf '%s\n' "$((EUID + 1))" >"$etc/lightxdm/owner-uid"
  cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
  ask 1 "" "Skipping shared rollback for target UID $EUID" uninstall.sh --keyring-only &&
    ask 1 "" "Shared login changes require the owner." enable-autologin.sh testuser &&
    ask 1 "" "Shared login changes require the owner." enable-autologin.sh --disable &&
    ask 0 "" "Home uninstall complete." uninstall.sh || return 1
  [[ ! -e "$home/.xinitrc" ]] || { echo "the home configuration is still there"; return 1; }

  # The package starts its own command, because it installs the scripts without the executable bit.
  # shellcheck disable=SC2016  # the inner bash expands them
  out="$(PATH="$bin:$PATH" bash -c 'SCRIPT_DIR="$1"; source "$1/lib/common.sh"; packaged_cmd() { echo "command-of-$1"; }
    restart_with_sudo uninstall.sh --keyring-only' _ "$tree" 2>&1)" || true
  [[ "$out" == "$start" && "$(<"$root/sudo.args")" == "-- command-of-uninstall.sh --keyring-only" ]] ||
    { echo "packaged: out=$out sudo=$(<"$root/sudo.args")"; return 1; }
)
if [[ $EUID -eq 0 ]] || ! command -v python3 >/dev/null 2>&1; then
  skip "uninstall.sh and enable-autologin.sh start again through sudo on a terminal (needs python3 and a run without root)"
elif output="$(restart_with_sudo_case 2>&1)"; then
  pass "uninstall.sh and enable-autologin.sh start again through sudo on a terminal, after the checks that need no root"
else
  fail "uninstall.sh and enable-autologin.sh start again through sudo on a terminal ($output)"
fi

# Display-manager rollback runs under set -e: failing to remove DM_STATE_FILE or a kept dangling
# display-manager.service alias aborts before deleting the machine owner record or completing.
uninstall_dm_rm_fail_case() (
  local root="$TMP_DIR/uninstall_dm_rm_fail"
  local state_dir="$root/state" home="$root/home" units_dir="$root/units"
  local dm_bin="$root/dm_rm_bin" link_bin="$root/link_rm_bin"
  local owner_file="$state_dir/owner-uid"
  local dm_state="$state_dir/disabled-display-managers"
  local dm_link="$units_dir/display-manager.service"
  local real_rm="" out="" rc=0 log_content=""
  local dm_link_state="" dm_state_present="" owner_present=""

  real_rm="$(command -p -v rm)" || return 1
  rm -rf -- "$root"
  mkdir -p "$state_dir" "$home" "$units_dir" "$root/getty.d" "$dm_bin" "$link_bin" || return 1
  chmod 755 -- "$state_dir" || return 1
  printf '%s\n' '#%PAM-1.0' >"$state_dir/login" || return 1

  write_rm_stub() {
    local stub_path="$1" fail_target="$2"
    {
      printf '#!/usr/bin/env bash\n'
      printf 'fail_target=%q\n' "$fail_target"
      printf 'real_rm=%q\n' "$real_rm"
      cat <<'EOF'
for arg in "$@"; do
  if [[ "$arg" == "$fail_target" ]]; then
    exit 1
  fi
done
exec "$real_rm" "$@"
EOF
    } >"$stub_path" || return 1
    chmod +x "$stub_path" || return 1
  }

  write_rm_stub "$dm_bin/rm" "$dm_state" || return 1
  write_rm_stub "$link_bin/rm" "$dm_link" || return 1
  cat >"$link_bin/systemd-analyze" <<'EOF' || return 1
#!/usr/bin/env bash
[[ "$*" != unit-paths ]] || printf '%s\n' "${DISPLAY_MANAGER_LINK%/*}"
EOF
  chmod +x "$link_bin/systemd-analyze" || return 1

  # 1. Failing rm on DM_STATE_FILE after both recorded units re-enable stops before deleting owner-uid.
  printf '1000\n' >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  printf 'sddm.service\ngreetd.service\n' >"$dm_state" || return 1
  : >"$STUB_LOG"
  rc=0
  out="$(
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      -u STUB_SYSTEMCTL_EXIT -u STUB_SYSTEMCTL_FAIL_UNIT -u STUB_SYSTEMCTL_FAIL_LINK -u STUB_SYSTEMCTL_STATE \
      PATH="$dm_bin:$PATH" \
      TARGET_HOME="$home" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$state_dir/login" \
      GNOME_SESSION_TYPE_DEST="$state_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$state_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$state_dir/pam-login-base" \
      DM_STATE_FILE="$dm_state" \
      DISPLAY_MANAGER_LINK="$root/no-dm-link" \
      OVERRIDE_DIR="$root/getty.d" \
      POLKIT_RULE="$state_dir/49-nopasswd.rules" \
      "${uninstall_runner[@]}" 2>&1
  )" || rc=$?
  log_content="$(<"$STUB_LOG")"
  if [[ $rc -eq 0 || "$out" == *"Uninstall complete"* || ! -f "$dm_state" || ! -f "$owner_file" ]] ||
    [[ "$log_content" != $'systemctl enable greetd.service\nsystemctl enable sddm.service' ]]; then
    dm_state_present=missing
    [[ ! -f "$dm_state" ]] || dm_state_present=present
    owner_present=missing
    [[ ! -f "$owner_file" ]] || owner_present=present
    echo "dm_state rm fail: rc=$rc dm_state=$dm_state_present owner=$owner_present log=$log_content out=$out"
    return 1
  fi

  # 2. Failing rm on a kept dangling display-manager.service alias inside remove_kept_dangling_alias
  # aborts under set -e instead of returning 0, removing DM_STATE_FILE and owner-uid, and completing.
  printf '1000\n' >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  printf 'sddm.service\ngreetd.service\n' >"$dm_state" || return 1
  ln -sfn -- "$units_dir/greetd.service" "$dm_link" || return 1
  : >"$STUB_LOG"
  rc=0
  out="$(
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      -u STUB_SYSTEMCTL_EXIT -u STUB_SYSTEMCTL_FAIL_UNIT -u STUB_SYSTEMCTL_FAIL_LINK \
      STUB_SYSTEMCTL_STATE=disabled \
      PATH="$link_bin:$PATH" \
      TARGET_HOME="$home" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$state_dir/login" \
      GNOME_SESSION_TYPE_DEST="$state_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$state_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$state_dir/pam-login-base" \
      DM_STATE_FILE="$dm_state" \
      DISPLAY_MANAGER_LINK="$dm_link" \
      OVERRIDE_DIR="$root/getty.d" \
      POLKIT_RULE="$state_dir/49-nopasswd.rules" \
      "${uninstall_runner[@]}" 2>&1
  )" || rc=$?
  log_content="$(<"$STUB_LOG")"
  if [[ $rc -eq 0 || "$out" == *"Uninstall complete"* || ! -L "$dm_link" || ! -f "$dm_state" || ! -f "$owner_file" ]] ||
    [[ "$log_content" == *"systemctl enable "* ]]; then
    dm_link_state=missing
    [[ ! -L "$dm_link" ]] || dm_link_state=present
    dm_state_present=missing
    [[ ! -f "$dm_state" ]] || dm_state_present=present
    owner_present=missing
    [[ ! -f "$owner_file" ]] || owner_present=present
    echo "dangling alias rm fail: rc=$rc dm_link=$dm_link_state dm_state=$dm_state_present owner=$owner_present log=$log_content out=$out"
    return 1
  fi
)
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh stops before removing owner record when display-manager rollback rm fails (unshare -r unavailable)"
elif output="$(uninstall_dm_rm_fail_case 2>&1)"; then
  pass "uninstall.sh exits non-zero and preserves DM_STATE_FILE and owner-uid when display-manager rollback rm fails"
else
  fail "uninstall.sh display-manager rollback rm failure (output=$output)"
fi

# A start block left in a linked login file keeps the owner record, so the owner can finish the uninstall later.
uninstall_left_block_owner_case() (
  local root="$TMP_DIR/uninstall_left_block"
  local home="$root/home" state_dir="$root/state" owner_file="$root/state/owner-uid" out="" rc=0
  mkdir -p "$home" "$state_dir" "$root/getty.d" || return 1
  chmod 755 -- "$state_dir" || return 1
  printf '%s\n' '#%PAM-1.0' >"$state_dir/login" || return 1
  printf '1000\n' >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  printf '%s\n' '# keep' '# >>> lightXDM TTY1 auto-start >>>' managed '# <<< lightXDM TTY1 auto-start <<<' >"$root/dots" || return 1
  ln -s "$root/dots" "$home/.zprofile" || return 1

  run_left_un() {
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      TARGET_HOME="$home" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$state_dir/login" \
      GNOME_SESSION_TYPE_DEST="$state_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$state_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$state_dir/pam-login-base" \
      DM_STATE_FILE="$state_dir/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$root/no-dm-link" \
      OVERRIDE_DIR="$root/getty.d" \
      POLKIT_RULE="$state_dir/49-nopasswd.rules" \
      "${uninstall_runner[@]}" "$@" 2>&1
  }

  out="$(run_left_un --dry-run)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"$home/.zprofile: the file still holds lightXDM's start block."* ||
    "$out" == *"Would release machine login ownership"* ]]; then
    echo "preview: rc=$rc out=$out"
    return 1
  fi
  out="$(run_left_un)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"$home/.zprofile: the file still holds lightXDM's start block."*"Home cleanup did not finish"* ||
    "$out" == *"Uninstall complete"* || ! -f "$owner_file" || ! -L "$home/.zprofile" ]]; then
    echo "live: rc=$rc out=$out"
    return 1
  fi
  cp --remove-destination "$root/dots" "$home/.zprofile" || return 1
  rc=0
  out="$(run_left_un --dry-run)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Would release machine login ownership"* ]]; then
    echo "preview after the repair: rc=$rc out=$out"
    return 1
  fi
  out="$(run_left_un)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Uninstall complete"* || -e "$owner_file" || "$(<"$home/.zprofile")" != '# keep' ]]; then
    echo "after the repair: rc=$rc out=$out"
    return 1
  fi
)
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh keeps the owner record while a linked login file holds the start block (unshare -r unavailable)"
elif output="$(uninstall_left_block_owner_case 2>&1)"; then
  pass "uninstall.sh keeps the owner record while a linked login file holds the start block, and finishes after the repair"
else
  fail "uninstall.sh owner record with a start block left behind (output=$output)"
fi

# uninstall.sh preview lists install-pending in state_files and live uninstall removes it.
uninstall_install_pending_case() (
  local root="$TMP_DIR/uninstall_install_pending"
  local home="$root/home" state="$root/state" owner_file="$root/owner-uid"
  local pending="$state/lightxdm/install-pending" preview_out preview_err="$root/preview.err" rc out
  mkdir -p "$home" "$state/lightxdm"
  printf '%s\n' "$((EUID + 2000))" >"$owner_file"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  printf '%s\n' "$state" >"$home/.lightxdm-state-home"

  # 1. --dry-run --json lists install-pending in state_files with status remove and leaves it on disk.
  rc=0
  preview_out="$(
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
      HOME="$home" TARGET_HOME="$home" MACHINE_OWNER_FILE="$owner_file" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$preview_err"
  )" || rc=$?
  if [[ $rc -ne 0 || -s "$preview_err" || ! -f "$pending" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PREVIEW_JSON="$preview_out" PENDING_PATH="$pending" STATE_DIR="$state/lightxdm" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["PREVIEW_JSON"])
sf = d["state_files"]
assert sf["dir"] == os.environ["STATE_DIR"], sf
assert sf["status"] == "remove" and sf["remove_dir_if_empty"] is True, sf
files = {f["name"]: f for f in sf["files"]}
assert files["install-pending"] == {
    "name": "install-pending",
    "path": os.environ["PENDING_PATH"],
    "status": "remove",
}, files
assert f"Would remove {os.environ['PENDING_PATH']}." in d["actions"], d["actions"]
PY
    }; then
    echo "dry-run --json failed (rc=$rc, err=$(cat "$preview_err"), out=$preview_out)"
    return 1
  fi

  # 2. Live uninstall removes install-pending, the now-empty state dir, and the locator.
  rc=0
  out="$(
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
      HOME="$home" TARGET_HOME="$home" MACHINE_OWNER_FILE="$owner_file" \
      bash "$REPO_ROOT/uninstall.sh" 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || -e "$pending" || -e "$state/lightxdm" || -e "$home/.lightxdm-state-home" ]]; then
    echo "live uninstall did not remove install-pending (rc=$rc, out=$out)"
    return 1
  fi

  # 3. Symlinked install-pending is not removed and preview reports it absent.
  mkdir -p "$home/.local/state/lightxdm"
  printf 'keep\n' >"$root/outside_pending"
  ln -s "$root/outside_pending" "$home/.local/state/lightxdm/install-pending"
  rc=0
  preview_out="$(
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
      HOME="$home" TARGET_HOME="$home" MACHINE_OWNER_FILE="$owner_file" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$preview_err"
  )" || rc=$?
  if [[ $rc -ne 0 || -s "$preview_err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PREVIEW_JSON="$preview_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["PREVIEW_JSON"])
files = {f["name"]: f["status"] for f in d["state_files"]["files"]}
assert files["install-pending"] == "absent", files
PY
    }; then
    echo "symlinked install-pending preview failed (rc=$rc, out=$preview_out)"
    return 1
  fi
  rc=0
  out="$(
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
      HOME="$home" TARGET_HOME="$home" MACHINE_OWNER_FILE="$owner_file" \
      bash "$REPO_ROOT/uninstall.sh" 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || ! -L "$home/.local/state/lightxdm/install-pending" || "$(<"$root/outside_pending")" != keep ]]; then
    echo "symlinked install-pending was unexpectedly touched (rc=$rc, out=$out)"
    return 1
  fi
)
if uip_un_out="$(uninstall_install_pending_case 2>&1)"; then
  pass "uninstall.sh lists install-pending in --dry-run --json state_files, removes it on live uninstall, and skips symlinks"
else
  fail "uninstall.sh install-pending cleanup: $uip_un_out"
fi
rm -rf "$TMP_DIR/uninstall_install_pending"

# uninstall.sh --dry-run and --dry-run --json skip autologin account warnings and
# unverifiable-account notes because uninstall removes the lightXDM drop-in anyway.
uninstall_dry_run_autologin_account_case() (
  local mode="$1"
  local root="$TMP_DIR/uninstall_dry_run_autologin_account_$mode"
  local owner_dir="$root/owner" owner_file="$root/owner/owner-uid"
  local home="$root/home" getty_dir="$root/getty.d"
  local dropin="$getty_dir/lightxdm-autologin.conf"
  local txt_out="" json_out="" err_f="$root/json.err" rc=0
  local -a target_env=(-u TARGET_HOME)
  [[ $EUID -ne 0 ]] || target_env=(TARGET_HOME="$home")

  rm -rf -- "$root"
  mkdir -p "$owner_dir" "$home" "$getty_dir" || return 1
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT
  chmod 755 -- "$owner_dir" || return 1
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  printf '%s\n' '#%PAM-1.0' >"$root/login" || return 1
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$dropin" || return 1

  run_un_acct_dry() {
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      "${target_env[@]}" \
      HOME="$home" \
      PATH="$status_getent_bin:$PATH" \
      STUB_AUTOLOGIN_GETENT="$mode" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$root/login" \
      GNOME_SESSION_TYPE_DEST="$root/missing-gnome" \
      PAM_KEYRING_STATE="$root/missing-keyring" \
      PAM_LOGIN_BASE_STATE="$root/missing-base" \
      DM_STATE_FILE="$root/missing-dm" \
      DISPLAY_MANAGER_LINK="$root/missing-dm-link" \
      OVERRIDE_DIR="$getty_dir" \
      POLKIT_RULE="$root/missing-polkit" \
      bash "$REPO_ROOT/uninstall.sh" "$@"
  }

  rc=0
  txt_out="$(run_un_acct_dry --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$txt_out" != *"Would disable TTY1 autologin (remove $dropin)."* ||
    "$txt_out" == *"autologin account"* ]]; then
    echo "dry-run ($mode) failed: rc=$rc out=$txt_out"
    return 1
  fi

  rc=0
  json_out="$(run_un_acct_dry --dry-run --json 2>"$err_f")" || rc=$?
  if [[ $rc -ne 0 || -s "$err_f" || "$json_out" != *"Would disable TTY1 autologin"* ||
    "$json_out" == *"autologin account"* ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
dropin = sys.argv[2]
assert d["mode"] == "uninstall-dry-run", d
assert d["needs_root"] is False, d
assert d["autologin"]["status"] == "disable", d["autologin"]
assert d["autologin"]["remove_files"] == [dropin], d["autologin"]
assert any("Would disable TTY1 autologin" in a for a in d["actions"]), d["actions"]
assert d["warnings"] == [], d["warnings"]
assert not any("autologin account" in w for w in d["warnings"]), d["warnings"]
assert not any("autologin account" in n for n in d["notes"]), d["notes"]
assert not any(n.startswith("Note:") for n in d["notes"]), d["notes"]
' "$json_out" "$dropin"; then
    echo "dry-run --json ($mode) failed: rc=$rc err=$(cat "$err_f") out=$json_out"
    return 1
  fi

  # Other autologin probe notes (such as an unreadable foreign drop-in) still pass through to dry_note.
  if [[ "$mode" == rc3 && $EUID -ne 0 ]]; then
    local unread_dropin="$getty_dir/00-unreadable.conf"
    printf '[Service]\n' >"$unread_dropin" || return 1
    chmod 000 -- "$unread_dropin" || return 1

    rc=0
    txt_out="$(run_un_acct_dry --dry-run 2>&1)" || rc=$?
    if [[ $rc -ne 0 || "$txt_out" != *"Would disable TTY1 autologin (remove $dropin)."* ||
      "$txt_out" != *"Note: cannot read $unread_dropin;"* ||
      "$txt_out" == *"autologin account"* ]]; then
      echo "dry-run ($mode + unreadable) failed: rc=$rc out=$txt_out"
      return 1
    fi

    rc=0
    json_out="$(run_un_acct_dry --dry-run --json 2>"$err_f")" || rc=$?
    if [[ $rc -ne 0 || -s "$err_f" || "$json_out" == *"autologin account"* ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
unread = sys.argv[2]
assert d["needs_root"] is True, d
assert any("Would disable TTY1 autologin" in a for a in d["actions"]), d["actions"]
assert not any("autologin account" in w for w in d["warnings"]), d["warnings"]
assert not any("autologin account" in n for n in d["notes"]), d["notes"]
assert any(f"Note: cannot read {unread};" in n for n in d["notes"]), d["notes"]
' "$json_out" "$unread_dropin"; then
      echo "dry-run --json ($mode + unreadable) failed: rc=$rc err=$(cat "$err_f") out=$json_out"
      return 1
    fi
  fi
  printf "ExecStart=-/usr/bin/agetty --skip-login -o '-- testuser' --noclear %%I\n" >"$dropin"
  txt_out="$(run_un_acct_dry --dry-run 2>&1)" || return 1
  [[ "$txt_out" == *"Would make TTY1 ask for the user name again"* && "$txt_out" != *"preset user"* ]] ||
    { echo "dry-run with preset user ($mode): $txt_out"; return 1; }
)
for un_acct_mode in missing rc3; do
  if un_acct_out="$(uninstall_dry_run_autologin_account_case "$un_acct_mode" 2>&1)"; then
    pass "uninstall.sh --dry-run and --dry-run --json disable TTY1 autologin without account messages ($un_acct_mode)"
  else
    fail "uninstall.sh --dry-run autologin account ($un_acct_mode): $un_acct_out"
  fi
  rm -rf "$TMP_DIR/uninstall_dry_run_autologin_account_$un_acct_mode"
done

# A waiting *.lightxdm-new that the user merged own text into stays and is named; one that is empty or holds a lightXDM
# script or a session template of the user is removed as before.
un_wait_dir="$TMP_DIR/uninstall_waiting_files"
un_wait_home="$un_wait_dir/home"
un_wait_new="$un_wait_home/.bash_profile.lightxdm-new"
un_wait_report=""
mkdir -p "$un_wait_home/.config/lightxdm"
for un_wait_dot in .bash_profile .xinitrc .wayland-session; do
  printf '# my edit\n' >"$un_wait_home/$un_wait_dot"
done
printf '# my merge\n' >"$un_wait_new"
printf '#!/bin/sh\nexec my-session\n' >"$un_wait_home/.config/lightxdm/.xinitrc-mine"
cp -- "$un_wait_home/.config/lightxdm/.xinitrc-mine" "$un_wait_home/.xinitrc.lightxdm-new"
cp -- "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$un_wait_home/.wayland-session.lightxdm-new"
: >"$un_wait_home/.gpg-agent-gnome.lightxdm-new"
un_wait_env=(TARGET_HOME="$un_wait_home" LOGIN_FILE="$un_wait_dir/login" DM_STATE_FILE="$un_wait_dir/dm" OVERRIDE_DIR="$un_wait_dir/getty.d"
  GNOME_SESSION_TYPE_DEST="$un_wait_dir/gnome" POLKIT_RULE="$un_wait_dir/polkit" PAM_KEYRING_STATE="$un_wait_dir/keyring"
  PAM_LOGIN_BASE_STATE="$un_wait_dir/base" DISPLAY_MANAGER_LINK="$un_wait_dir/no-link")
output="$(env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME "${un_wait_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" ||
  un_wait_report+=" [--dry-run failed]"
grep -Fqx -- "Would keep $un_wait_new (it holds your own changes)." <<<"$output" || un_wait_report+=" [--dry-run names no kept file: $output]"
for un_wait_dot in .xinitrc .wayland-session .gpg-agent-gnome; do
  grep -Fqx -- "Would remove $un_wait_home/$un_wait_dot.lightxdm-new." <<<"$output" || un_wait_report+=" [--dry-run keeps $un_wait_dot.lightxdm-new: $output]"
done
output="$(env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME "${un_wait_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>&1)" ||
  un_wait_report+=" [--json failed]"
[[ "$output" == *"\"path\": \"$un_wait_home/.bash_profile\", \"action\": \"keep\", \"remove_pending_update\": false,"* &&
  "$output" == *"\"path\": \"$un_wait_home/.xinitrc\", \"action\": \"keep\", \"remove_pending_update\": true,"* ]] ||
  un_wait_report+=" [--json: $output]"
# shellcheck disable=SC2016  # expand inside the child shell
output="$(env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME "${un_wait_env[@]}" \
  bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles' _ "$REPO_ROOT" 2>&1)" || un_wait_report+=" [cleanup failed]"
grep -Fqx -- "Keeping $un_wait_new (it holds your own changes)." <<<"$output" || un_wait_report+=" [names no kept file: $output]"
[[ "$(cat "$un_wait_new" 2>&1)" == '# my merge' && "$(find "$un_wait_home" -name '*.lightxdm-new*')" == "$un_wait_new" ]] ||
  un_wait_report+=" [files: $(ls -A "$un_wait_home")]"
if [[ -z "$un_wait_report" ]]; then
  pass "uninstall.sh keeps a waiting *.lightxdm-new with the user's own text and removes the others, live and in both previews"
else
  fail "uninstall.sh waiting *.lightxdm-new:$un_wait_report"
fi
