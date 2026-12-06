#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# TTY1 handover, installer options, and uninstall rollback of services and home files.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Check the unit-file state and the query status independently on each handover path.
tty1_bin="$TMP_DIR/tty1_bin"
tty1_home="$TMP_DIR/tty1_home"
mkdir -p "$tty1_bin" "$tty1_home"
cat >"$tty1_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == 'is-enabled getty@tty1.service' ]]; then
  printf '%s\n' "$*" >>"$TTY1_CHECK_LOG"
  printf '%s\n' "$STUB_TTY1_STATE"
  exit "$STUB_TTY1_RC"
fi
echo "systemctl $*" >>"$STUB_LOG"
case "${1:-}" in
  list-unit-files) exit 0 ;;
  is-enabled) echo disabled; exit 1 ;;
  daemon-reload) exit 0 ;;
  *) exit 1 ;;
esac
EOF
cat >"$tty1_bin/getent" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == passwd ]] || exit 2
printf '%s:x:1000:1000::%s:/bin/bash\n' "$2" "$HOME"
EOF
chmod +x "$tty1_bin/systemctl" "$tty1_bin/getent"
# Exercise the real autologin write path in the fixture even when unshare -r is unavailable.
sim_autologin="$tty1_bin/enable-autologin.sh"
sed 's/EUID -ne 0/EUID -lt 0/g' "$REPO_ROOT/enable-autologin.sh" >"$sim_autologin"
ln -s "$REPO_ROOT/lib" "$tty1_bin/lib"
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
    ! grep -Eq '^(sudo |pacman |systemctl (disable|enable|daemon-reload))' "$STUB_LOG" &&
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
  run_main_with_stubs "$sudo_pw_dir" --de gnome --no-keyring --autologin 2>&1)"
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
  rm -- "$choices_file"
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
  STUB_FAIL_STEP=enable_autologin STUB_FAIL_STATUS=23 run_main_with_stubs "$sudo_pw_dir" --de i3 --no-keyring --autologin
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
  "$output" != *"Install stopped during"* && "$output" != *"rerunning install.sh is safe"* ]]; then
  pass "main succeeds when sudo requires a password (-n fails, -v succeeds)"
else
  fail "main with password sudo (status=$status, log=$log_content, output=$output)"
fi

# A failure at any install step reports only completed steps and preserves status.
completed_install_steps=()
recovery_hint="After fixing the error, rerunning install.sh is safe; uninstall.sh reverts configuration changes (installed packages stay)."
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
sudo_fail_dir="$TMP_DIR/sudo_fail"
mkdir -p "$sudo_fail_dir"
cat >"$sudo_fail_dir/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-v" || "${1:-}" == "-n" ]]; then
  exit 1
fi
exec "$@"
EOF
chmod +x "$sudo_fail_dir/sudo"

: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$sudo_fail_dir" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"ERROR: Failed to authenticate with sudo. Exiting."* &&
  "$output" == *"uncomment %wheel ALL=(ALL:ALL) ALL"* && -z "$log_content" &&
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
if [[ $status -eq 1 && "$output" == *"No desktop environment was chosen. Pass --de <id> to select one (plasma, gnome, budgie, xfce, lxqt, lxde, mate, cinnamon, i3). Exiting."* && "$log_content" == "sudo -v" ]]; then
  pass "main exits 1 with a message on desktop menu EOF"
else
  fail "main desktop menu EOF (status=$status, output=$output, log=$log_content)"
fi

# Case 10b: a missing session template stops main before any installation step
missing_template_dir="$TMP_DIR/missing_template"
mkdir -p "$missing_template_dir"
cp -r "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$missing_template_dir/"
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
for wayland_de in gnome budgie; do
  for wayland_mode in detected explicit skip-options; do
    wayland_args=()
    expected_wayland_log=$'sudo -v\ndetect_de'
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
  printf '%s:x:1000:1000::/home/%s:/usr/bin/zsh\n' "$2" "$2"
  exit 0
fi
command -p getent "$@"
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
for status_case in disabled missing enabled enabled-equals enabled-short legacy both foreign foreign-equals foreign-short foreign-reset bare-flag later kwallet gnome commented reset keyring-disabled foreign-keyring reset-legacy; do
  rm -rf "$status_dir"
  mkdir -p "$status_dir/getty.d"
  printf '# PAM login\n' >"$status_dir/login"
  expected_status="disabled"
  case "$status_case" in
    enabled|both|later|kwallet|gnome|commented|reset|reset-legacy)
      # shellcheck disable=SC2016  # $TERM is literal systemd syntax
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$status_dir/getty.d/lightxdm-autologin.conf"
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
  esac
  : >"$STUB_LOG"
  status_before="$(find "$status_dir" -printf '%P %y %m %s %T@ %C@ %l\n' -type f -exec sha256sum {} \; | LC_ALL=C sort)"
  set +e
  output="$(env OVERRIDE_DIR="$status_dir/getty.d" LOGIN_FILE="$status_dir/login" bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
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
        "$output" == *"run 'sudo $CMD_UNINSTALL --keyring-only'."* ]]; then
        status_warnings_ok=1
      fi
      ;;
    *)
      if [[ "$output" != *"Warning:"* ]]; then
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

# Case 12: enable-autologin.sh requires exactly one argument
real_test_user="$(command -p id -un)"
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
  if [[ $status_zero -ne 0 && "$output_zero" == *"Usage:"* && $status_two -ne 0 && "$output_two" == *"Usage:"* && ! -e "$autologin_dir/lightxdm-autologin.conf" ]]; then
    pass "enable-autologin.sh requires exactly one argument"
  else
    fail "enable-autologin.sh argument count (status_zero=$status_zero, out_zero=$output_zero, status_two=$status_two, out_two=$output_two)"
  fi
fi

# Case 12b: no argument shows the usage text before any root check
set +e
output="$(bash "$REPO_ROOT/enable-autologin.sh" 2>&1)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == *"Usage:"* && "$output" != *"Please run as root"* ]]; then
  pass "enable-autologin.sh checks its arguments before asking for root"
else
  fail "enable-autologin.sh no-argument usage as normal user (status=$status, output=$output)"
fi

# Case 12c: a mistyped option is named before any root check
set +e
output="$(bash "$REPO_ROOT/enable-autologin.sh" --disble 2>&1)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == *"Invalid username: '--disble'"* && "$output" == *"Usage:"* && "$output" != *"Please run as root"* ]]; then
  pass "enable-autologin.sh names a rejected option before asking for root"
else
  fail "enable-autologin.sh --disble as normal user (status=$status, output=$output)"
fi

# Case 12d: a name systemd would expand in ExecStart is rejected before any root check
set +e
output="$(bash "$REPO_ROOT/enable-autologin.sh" 'bob%i' 2>&1)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == *"Invalid username: 'bob%i'"* && "$output" == *"Usage:"* && "$output" != *"Please run as root"* ]]; then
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
      expected_msg="Invalid username"
    fi
    rm -rf "$autologin_dir"
    : >"$STUB_LOG"
    set +e
    output="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$bad_user" 2>&1)"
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
  output="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" root 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -ne 0 && "$output" == *"Refusing to enable autologin for root"* && ! -e "$autologin_dir/lightxdm-autologin.conf" && -z "$log_content" ]]; then
    pass "enable-autologin.sh rejects disallowed account 'root'"
  else
    fail "enable-autologin.sh should reject 'root' (status=$status, output=$output, log=$log_content)"
  fi

  nologin_user="nobody"
  if ! getent passwd "$nologin_user" 2>/dev/null | grep -Ev '^[^:]*:[^:]*:0:' | grep -Eq ':(.*nologin|.*false)$'; then
    nologin_user="$(getent passwd | grep -E ':(.*nologin|.*false)$' | grep -Ev '^[^:]*:[^:]*:0:|^-' | sed -n '1s/:.*//p' || true)"
  fi
  if [[ -z "$nologin_user" ]]; then
    fail "enable-autologin.sh nologin test requires a non-empty nologin user"
  else
    rm -rf "$autologin_dir"
    : >"$STUB_LOG"
    set +e
    output="$(OVERRIDE_DIR="$autologin_dir" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$nologin_user" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -ne 0 && "$output" == *"non-interactive shell"* && ! -e "$autologin_dir/lightxdm-autologin.conf" && -z "$log_content" ]]; then
      pass "enable-autologin.sh rejects disallowed account '$nologin_user'"
    else
      fail "enable-autologin.sh should reject '$nologin_user' (status=$status, output=$output, log=$log_content)"
    fi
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
auto_en_out="$(env OVERRIDE_DIR="$auto_json_dir/getty.d" LOGIN_FILE="$auto_json_dir/login_keyring" \
  bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/err")"
auto_en_rc=$?
auto_bin_out="$(cd / && env LIGHTXDM_DIR="$REPO_ROOT" OVERRIDE_DIR="$auto_json_dir/getty.d" LOGIN_FILE="$auto_json_dir/login_plain" \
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
auto_weird_out="$(env OVERRIDE_DIR="$auto_json_dir/weird \"dir" LOGIN_FILE="$auto_json_dir/login_plain" \
  bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/weird.err")"
if [[ -s "$auto_json_dir/weird.err" ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["state"] == "enabled" and d["user"] == "short_user" and d["override_dir"] == sys.argv[2], d
' "$auto_weird_out" "$auto_json_dir/weird \"dir"; then
  auto_json_report+=" [weird-path: err=$(cat "$auto_json_dir/weird.err") out=$auto_weird_out]"
fi

# 3) Unreadable OVERRIDE_DIR, drop-in, and unsearchable LOGIN_FILE -> unknown-needs-root / null keyring, empty stderr
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$auto_json_dir/priv_pamd" "$auto_json_dir/priv_dropin"
  printf '#%s\nauth optional pam_gnome_keyring.so\n' 'PAM-1.0' >"$auto_json_dir/priv_pamd/login"
  # shellcheck disable=SC2016
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I $TERM\n' >"$auto_json_dir/priv_dropin/lightxdm-autologin.conf"
  chmod 000 "$auto_json_dir/priv_dropin/lightxdm-autologin.conf" "$auto_json_dir/priv_pamd"

  set +e
  unr_dropin_json="$(env OVERRIDE_DIR="$auto_json_dir/priv_dropin" LOGIN_FILE="$auto_json_dir/priv_pamd/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/unr1.err")"
  unr_dropin_rc=$?
  chmod 000 "$auto_json_dir/priv_dropin"
  unr_dir_json="$(env OVERRIDE_DIR="$auto_json_dir/priv_dropin" LOGIN_FILE="$auto_json_dir/priv_pamd/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status --json 2>"$auto_json_dir/unr2.err")"
  unr_dir_rc=$?
  chmod 755 "$auto_json_dir/priv_dropin"
  chmod 644 "$auto_json_dir/priv_dropin/lightxdm-autologin.conf"
  unr_login_json="$(env OVERRIDE_DIR="$auto_json_dir/priv_dropin" LOGIN_FILE="$auto_json_dir/priv_pamd/login" \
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
  "--status --status" "--json --json" "--status --help" "--help --status" "--help --json" "--json --help"; do
  read -r -a bad_auto_argv <<<"$bad_auto_js"
  set +e
  bad_auto_out="$(env OVERRIDE_DIR="$auto_json_dir/missing.d" bash "$REPO_ROOT/enable-autologin.sh" "${bad_auto_argv[@]}" 2>&1)"
  bad_auto_rc=$?
  set -e
  if [[ $bad_auto_rc -ne 1 || "$bad_auto_out" != *"Usage:"* || "$bad_auto_out" == *"Please run as root"* ]]; then
    auto_json_report+=" [bad combo '$bad_auto_js': rc=$bad_auto_rc out=$bad_auto_out]"
  fi
done

if [[ -z "$auto_json_report" ]]; then
  pass "enable-autologin.sh --status --json emits valid JSON with unknown-needs-root and empty stderr"
else
  fail "enable-autologin.sh --status --json:$auto_json_report"
fi

# Case 15b: only later drop-ins with an active ExecStart setting warn about overriding autologin
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh warns about later ExecStart drop-ins (unshare -r unavailable)"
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
        pass "enable-autologin.sh does not warn for earlier or commented ExecStart settings"
      else
        fail "enable-autologin.sh unexpected override warning (status=$status, output=$output)"
      fi
    elif [[ $status -eq 0 && "$output" == *"Warning: $warning_dir/override.conf overrides autologin"* && "$output" != *"Warning: $warning_dir/00-earlier.conf"* ]]; then
      pass "enable-autologin.sh warns by name when a later drop-in overrides autologin"
    else
      fail "enable-autologin.sh missing override warning (status=$status, output=$output)"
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

  for mode in match-standard match-short match-login-opts fail-password fail-dot-user fail-unreadable offline; do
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
    elif [[ "$mode" == offline ]]; then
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
      offline)
        out="$(env PATH="$bin:$PATH" OVERRIDE_DIR="$dropins" LOGIN_FILE="$case_dir/login" SYSTEMD_RUN_DIR="$case_dir/no-run" \
          AUTO_SYSCTL_LOG="$log" AUTO_RELOAD_RC=1 AUTO_SHOW_RC=1 \
          bash "$sim_autologin" test.user 2>&1)" || rc=$?
        [[ $rc -eq 0 && -f "$dropins/lightxdm-autologin.conf" && ! -e "$dropins/override.conf" &&
          "$(cat "$log")" == $'is-enabled getty@tty1.service\ndaemon-reload' &&
          "$out" == *"Warning: $dropins/zz-later.conf overrides autologin"* &&
          "$out" == *"$dropins/lightxdm-autologin.conf"* &&
          "$out" == *"systemd is not running"* &&
          "$out" == *"written to disk"* &&
          "$out" == *"not verified"* &&
          "$out" != *"on tty1. Change will take effect at the next login or reboot."* ]] || { echo "$mode: rc=$rc log=$(cat "$log") out=$out"; return 1; }
        ;;
    esac
  done
)
if output="$(auto_live_case 2>&1)"; then
  pass "standalone enable-autologin.sh verifies live effective account with rollback and describes offline disk writes"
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
# keyring lines alone deny every TTY login, and points at the backup
cp -p "$LOGIN_FILE" "$TMP_DIR/case16b_login"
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
  pam_edits='# auth       optional   pam_kwallet5.so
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
  printf '%s\n' /bye 'updatestartuptty /bye' >>"$gpg_home/expected-calls"
  # shellcheck disable=SC2016  # Expand $1 in the child shell.
  env -u SSH_AUTH_SOCK -u GPG_TTY -u GNUPGHOME HOME="$gpg_home" XDG_RUNTIME_DIR="$gpg_runtime" \
    PATH="$STUB_BIN:$PATH" "$@" bash -c '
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

  if cmp -s "$STUB_LOG" "$gpg_home/expected-calls"; then
    pass "$gpg_dotfile starts the agent and refreshes its tty in order for all configurations"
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
mkdir -p "$gpg_spec_bin" "$gpg_spec_home/.gnupg" "$gpg_spec_runtime/gcr"

cat >"$gpg_spec_bin/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
printf 'gpg-connect-agent %s\n' "$*" >>"$GPG_SPEC_LOG"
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
printf 'startxfce4|SSH_AUTH_SOCK=%s|GPG_TTY=%s\n' "${SSH_AUTH_SOCK-<unset>}" "${GPG_TTY-<unset>}" >>"$GPG_LAUNCH_LOG"
EOF
cat >"$gpg_spec_bin/startplasma-stub" <<'EOF'
#!/usr/bin/env bash
printf 'startplasma|SSH_AUTH_SOCK=%s|GPG_TTY=%s\n' "${SSH_AUTH_SOCK-<unset>}" "${GPG_TTY-<unset>}" >>"$GPG_LAUNCH_LOG"
EOF
chmod +x "$gpg_spec_bin/gpg-connect-agent" "$gpg_spec_bin/gpgconf" "$gpg_spec_bin/startxfce4" "$gpg_spec_bin/startplasma-stub"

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
  timeout 5 env -u SSH_AUTH_SOCK -u GPG_TTY -u GNUPGHOME HOME="$gpg_spec_home" \
    XDG_RUNTIME_DIR="$gpg_spec_runtime" GPG_SPEC_LOG="$gpg_spec_log" \
    PATH="$gpg_spec_bin:$PATH" "$@" bash -c '
      source "$1"
      printf "%s|%s|%s\n" "${SSH_AUTH_SOCK-<unset>}" "${GPG_TTY-<unset>}" "${!_lightxdm_*}"
    ' _ "$REPO_ROOT/dotfiles/.gpg-agent-gnome"
}

run_gpg_spec_x11_launcher() {
  timeout 5 env -u SSH_AUTH_SOCK -u GPG_TTY -u GNUPGHOME HOME="$gpg_spec_home" \
    XDG_RUNTIME_DIR="$gpg_spec_runtime" GPG_SPEC_LOG="$gpg_spec_log" GPG_LAUNCH_LOG="$gpg_launch_log" \
    SYS_XRESOURCES=/nonexistent SYS_XMODMAP=/nonexistent SYS_XPROFILE=/nonexistent \
    XINITRC_D=/nonexistent POLKIT_GNOME_AGENT=/nonexistent \
    PATH="$gpg_spec_bin:$PATH" "$@" bash "$REPO_ROOT/dotfiles/.xinitrc-xfce"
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
    SSH_AUTH_SOCK="$gpg_spec_existing" PATH="$gpg_spec_bin:$PATH" bash "$gpg_spec_wl"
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

# Absent config, regular config, and symlink to a regular config still start gpg-agent and refresh its TTY.
rm -rf "$gpg_spec_conf"
: >"$gpg_spec_log"
set +e
absent_spec_out="$(run_gpg_spec_helper)"
absent_spec_rc=$?
set -e
absent_spec_gpg="$(cat "$gpg_spec_log")"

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

expected_absent_gpg=$'gpg-connect-agent /bye\ngpg-connect-agent updatestartuptty /bye'
expected_reg_gpg=$'gpg-connect-agent /bye\ngpgconf --list-dirs agent-ssh-socket\ngpg-connect-agent updatestartuptty /bye'
if [[ $absent_spec_rc -eq 0 && "$absent_spec_out" == "$gpg_spec_openssh|<unset>|" &&
  "$absent_spec_gpg" == "$expected_absent_gpg" &&
  $reg_x11_rc -eq 0 && "$reg_x11_launch" == "startxfce4|SSH_AUTH_SOCK=$gpg_spec_gpg_sock|GPG_TTY=<unset>" &&
  "$reg_x11_gpg" == "$expected_reg_gpg" &&
  $reglink_rc -eq 0 && "$reglink_out" == "$gpg_spec_gpg_sock|<unset>|" &&
  "$reglink_gpg" == "$expected_reg_gpg" ]]; then
  pass ".gpg-agent-gnome preserves normal GPG startup for absent, regular, and regular-symlink configs"
else
  fail ".gpg-agent-gnome absent/regular startup (absent=$absent_spec_rc:$absent_spec_out:$absent_spec_gpg | reg=$reg_x11_rc:$reg_x11_launch:$reg_x11_gpg | reglink=$reglink_rc:$reglink_out:$reglink_gpg)"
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
  case "${3:-}" in
    budgie-desktop | i3-wm | nemo) exit 0 ;;
    *) echo "$3"; exit 127 ;;
  esac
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
  case "${3:-}" in
    nemo) exit 0 ;;
    *) echo "$3"; exit 127 ;;
  esac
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

# Case 25: copy_dotfiles writes dotfiles to HOME without invoking sudo
no_sudo_home="$TMP_DIR/home_no_sudo"
mkdir -p "$no_sudo_home"
sudo_hard_fail_dir="$TMP_DIR/sudo_hard_fail"
mkdir -p "$sudo_hard_fail_dir"
cat >"$sudo_hard_fail_dir/sudo" <<'EOF'
#!/usr/bin/env bash
echo "unexpected sudo $*" >>"${STUB_LOG:-/dev/null}"
exit 1
EOF
chmod +x "$sudo_hard_fail_dir/sudo"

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
no_sudo_path="$TMP_DIR/no_sudo_path"
mkdir -p "$no_sudo_path"
grep_bin="$(command -v grep)"
bash_bin="$(command -v bash)"
ln -sf "$STUB_BIN/stat" "$no_sudo_path/stat"
ln -sf "$STUB_BIN/id" "$no_sudo_path/id"
ln -sf "$(command -v flock)" "$no_sudo_path/flock"
ln -sf "$grep_bin" "$no_sudo_path/grep"
ln -sf "$bash_bin" "$no_sudo_path/bash"
ln -sf "$STUB_BIN/systemctl" "$no_sudo_path/systemctl"

: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  export PATH="$no_sudo_path"
  export USER="${USER:-testuser}"
  main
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
  set +e
  output="$(unshare -r bash "$REPO_ROOT/install.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 1 && "$output" == *"Do not run this script as root. Please run as a regular user."* && -z "$log_content" &&
    "$output" != *"Install stopped during"* ]]; then
    pass "main rejects running as root via check_root"
  else
    fail "main root check (status=$status, output=$output, log=$log_content)"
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
  main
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
  grep -Eq '^auth[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so$' "$LOGIN_FILE" &&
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
if grep -Eq '^auth[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so$' <<<"$gnome_commented_content" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so auto_start$' <<<"$gnome_commented_content" &&
  ! grep -Eq '^[[:space:]]*-?(auth|session)[[:space:]].*pam_gnome_keyring\.so' "$LOGIN_FILE" &&
  grep -Eq '^auth[[:space:]]+optional[[:space:]]+pam_kwallet5\.so$' "$LOGIN_FILE" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_kwallet5\.so force_run$' "$LOGIN_FILE"; then
  pass "configure_pam appends active rules when only commented module lines exist"
else
  fail "configure_pam with commented module lines (content=$commented_content)"
fi

# Zero-padded menu numbers are read as decimal, not octal
for padded in "05:cinnamon" "06:i3"; do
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
help_home="$TMP_DIR/help_home"
mkdir -p "$help_home"
echo "# untouched bash_profile" >"$help_home/.bash_profile"
echo "# backup bash_profile" >"$help_home/.bash_profile.lightxdm.bak"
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
    "$output" != *"Install stopped during"* && "$output" != *"rerunning install.sh is safe"* ]] &&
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
if [[ $status -eq 1 && "$output" == *"Unknown option: --unknown"* && "$output" == *"Usage:"* && -z "$log_content" ]] &&
  [[ "$(cat "$help_home/.bash_profile")" == "# untouched bash_profile" ]] &&
  [[ "$(cat "$LOGIN_FILE")" == "# untouched login" ]]; then
  pass "install.sh rejects unknown argument with usage and exits 1"
else
  fail "install.sh --unknown (status=$status, output=$output, log=$log_content)"
fi

uninstall_runner=(bash "$REPO_ROOT/uninstall.sh")
if [[ $can_unshare -eq 1 ]]; then
  uninstall_runner=(unshare -r bash "$REPO_ROOT/uninstall.sh")
fi

for flag in --help -h; do
  : >"$STUB_LOG"
  set +e
  output="$(TARGET_HOME="$help_home" OVERRIDE_DIR="$help_dir" POLKIT_RULE="$help_polkit" "${uninstall_runner[@]}" "$flag" 2>&1)"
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
if [[ $status -eq 1 && "$output" == *"Unknown option: --unknown"* && "$output" == *"Usage:"* && -z "$log_content" ]] &&
  [[ -f "${LOGIN_FILE}.lightxdm.bak" && "$(cat "$LOGIN_FILE")" == "# untouched login" ]] &&
  [[ -f "$help_autologin" && -f "$help_override" && -f "$help_polkit" ]] &&
  [[ -f "$help_home/.bash_profile.lightxdm.bak" && "$(cat "$help_home/.bash_profile")" == "# untouched bash_profile" ]]; then
  pass "uninstall.sh rejects unknown argument with usage and exits 1"
else
  fail "uninstall.sh --unknown (status=$status, output=$output, log=$log_content)"
fi

# Case 32: enable-autologin.sh warns when LOGIN_FILE has active keyring PAM lines and stays quiet otherwise
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh keyring PAM warning check (unshare -r unavailable)"
else
  rm -rf "$autologin_dir"
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  echo "# auth       optional   pam_kwallet5.so" >>"$LOGIN_FILE"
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
  if [[ $status -eq 0 && "$output" == "xfce" ]]; then
    pass "prompt_de_selection maps '$spaced' to xfce"
  else
    fail "prompt_de_selection '$spaced' (status=$status, output=$output)"
  fi
done

# Case 38: configure_pam appends only the missing line when only auth or only session is present
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
echo "auth       optional   pam_gnome_keyring.so" >>"$LOGIN_FILE"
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
  grep -Eq '^auth[[:space:]]+optional[[:space:]]+pam_kwallet5\.so$' "$LOGIN_FILE" &&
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
  export PATH="$dm_stub_dir:$PATH"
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
    [[ "$(cat "$DM_STATE_FILE")" == $'sddm.service\ngreetd.service' ]] &&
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
  [[ "$(cat "$DM_STATE_FILE")" == $'sddm.service\ngreetd.service' ]] &&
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
  output="$(env PATH="$dm_rerun_stub_dir:$PATH" STUB_DM_ACTIVE="$dm_active" DM_STATE_FILE="$TMP_DIR/dm_rerun_state" \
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
  output="$(env PATH="$dm_protected_stub_dir:$dm_rerun_stub_dir:$PATH" STUB_DM_ACTIVE=1 DM_STATE_FILE="$dm_protected_dir/state" \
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
    [[ "$output" == *"Uninstall complete. Reboot to return to gdm.service: they are enabled for the next boot, not started now."* ]]; then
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
      [[ "$output" == *"Reboot to return to ${dm_alias_enabled//$'\n'/ }:"* ]] &&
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
    [[ "$output" == *"Reboot to return to gdm.service:"* ]] &&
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
      if [[ $dm_alias_fix_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" && "$output" == *"Reboot to return to sddm.service:"* ]]; then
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
    [[ "$output" == *"Warning: gdm.service is masked; unmask it to use it again."* && "$output" == *"Reboot to return to sddm.service:"* ]] &&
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
    if [[ $dm_alias_preview_status -eq 0 && $status -eq 0 && ! -e "$dm_alias_dir/state" && "$output" == *"Reboot to return to lightdm.service:"* ]] &&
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
    [[ "$output" == *"Reboot to return to gdm.service:"* ]] &&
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
        dm_alias_back='["sddm.service"]' dm_alias_after="$dm_alias_dir/sddm.service" dm_alias_done="Reboot to return to sddm.service:"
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
      [[ "$output" == *"Reboot to return to sddm.service:"* ]] || dm_alias_live_ok=0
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
      [[ "$dm_alias_rerun" == *"Reboot to return to sddm.service:"* && "$dm_alias_text$output$dm_alias_rerun" != *"was moved aside"* ]]; then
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
        [[ $dm_alias_rerun_status -eq 0 && ! -e "$dm_alias_dir/state" && "$dm_alias_rerun" == *"Reboot to return to gdm.service:"* ]] &&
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
  printf '%s\n' sddm.service >"$DM_STATE_FILE"

  : >"$STUB_LOG"
  set +e
  output="$(env TARGET_HOME="$dm_home" LOGIN_FILE="$TMP_DIR/dm_login" OVERRIDE_DIR="$TMP_DIR/dm_getty.d" POLKIT_RULE="$TMP_DIR/dm_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && ! -e "$DM_STATE_FILE" && "$log_content" == 'systemctl enable sddm.service' &&
    "$output" == *"Uninstall complete. Reboot to return to sddm.service: they are enabled for the next boot, not started now."* &&
    "$output" != *"Changes will take effect at the next login or reboot."* ]]; then
    pass "uninstall.sh enables only recorded display managers and removes state"
  else
    fail "uninstall.sh display manager restore (status=$status, log=$log_content, output=$output)"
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

# Case 42: main --de <id> overrides detect_de/prompt_de_selection and rejects invalid or missing ids
: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=xfce run_main_with_stubs "$sudo_pw_dir" --de i3 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == *"install_packages i3"* && "$log_content" == *"copy_dotfiles i3"* && "$log_content" == *"configure_pam i3"* ]] &&
  [[ "$log_content" != *"detect_de"* && "$log_content" != *"prompt_de_selection"* && "$log_content" != *"xfce"* ]]; then
  pass "main --de i3 configures i3 and skips detect_de even when xfce would be detected"
else
  fail "main --de i3 override (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$sudo_pw_dir" --de bogus 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"plasma gnome xfce lxqt lxde mate cinnamon budgie i3"* && -z "$log_content" ]]; then
  pass "main --de bogus prints valid ids and exits 1"
else
  fail "main --de bogus (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$sudo_pw_dir" --de 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"Usage:"* && -z "$log_content" ]]; then
  pass "main --de without id prints usage and exits 1"
else
  fail "main --de missing arg (status=$status, log=$log_content, output=$output)"
fi

# Case 43: main --no-packages skips packages and runs every other setup step, with or without --de
for de_id in "" i3; do
  no_packages_args=(--no-packages)
  if [[ -n "$de_id" ]]; then
    no_packages_args+=(--de "$de_id")
  fi
  : >"$STUB_LOG"
  set +e
  output="$(run_main_with_stubs "$sudo_pw_dir" "${no_packages_args[@]}" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && "$output" == *"Skipping package installation (--no-packages)."* &&
    "$log_content" != *"install_packages"* && "$log_content" == *"sudo -v"* &&
    "$log_content" == *"copy_dotfiles i3"* && "$log_content" == *"configure_pam i3"* &&
    "$log_content" == *"disable_display_managers"* ]]; then
    pass "main ${no_packages_args[*]} skips packages and runs all other setup steps"
  else
    fail "main ${no_packages_args[*]} (status=$status, log=$log_content, output=$output)"
  fi
done

# Missing startup commands stop before any configuration, even after package installation.
startup_bin="$TMP_DIR/startup_bin"
startup_preview_home="$TMP_DIR/startup_preview_home"
mkdir -p "$startup_bin" "$startup_preview_home"
for startup_tool in bash id tr grep getent cut cat stat flock awk dirname; do
  ln -s "$(command -v "$startup_tool")" "$startup_bin/$startup_tool"
done
ln -s "$STUB_BIN/systemctl" "$startup_bin/systemctl"
for missing_startup_command in startx startxfce4; do
  for startup_command in startx startxfce4; do
    rm -f "$startup_bin/$startup_command"
    if [[ "$startup_command" != "$missing_startup_command" ]]; then
      ln -s "$STUB_BIN/$startup_command" "$startup_bin/$startup_command"
    fi
  done
  expected_startup_package="xorg-xinit"
  if [[ "$missing_startup_command" == "startxfce4" ]]; then
    expected_startup_package="xfce4-session"
  fi
  startup_blocker="Missing command: $missing_startup_command (normally provided by $expected_startup_package)."
  for startup_mode in no-packages packages; do
    startup_args=(--de xfce)
    expected_startup_log="sudo -v"
    expected_startup_done="none"
    if [[ "$startup_mode" == "no-packages" ]]; then
      startup_args+=(--no-packages)
      expected_preview_status=1
      expected_preview_text="$startup_blocker"
    else
      expected_startup_log+=$'\ninstall_packages xfce'
      expected_startup_done="install_packages"
      expected_preview_status=0
      expected_preview_text=$'\n'"$expected_startup_package"$'\n'
    fi
    : >"$STUB_LOG"
    status=0
    output="$(HOME="$startup_preview_home" PATH="$startup_bin" STUB_REAL_COPY_DOTFILES=1 \
      run_main_with_stubs "$sudo_hard_fail_dir" --dry-run "${startup_args[@]}" 2>&1)" || status=$?
    if [[ $status -eq $expected_preview_status && "$output" == *"$expected_preview_text"* &&
      -z "$(find "$startup_preview_home" -mindepth 1 -print -quit)" ]] && ! grep -q '^unexpected sudo ' "$STUB_LOG"; then
      pass "XFCE preview without $missing_startup_command respects $startup_mode without sudo or home writes"
    else
      fail "XFCE preview without $missing_startup_command ($startup_mode, status=$status, log=$(cat "$STUB_LOG"), output=$output)"
    fi
    : >"$STUB_LOG"
    set +e
    output="$(
      exec 2>&1
      export PATH="$startup_bin"
      run_main_with_stubs "$sudo_pw_dir" "${startup_args[@]}"
    )"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -eq 1 && "$log_content" == "$expected_startup_log" &&
      "$output" == *"$startup_blocker"* &&
      "$output" == *"Install stopped during check_session_commands; already done: $expected_startup_done"* &&
      "$output" != *"lightXDM install complete!"* ]]; then
      pass "main stops before configuration when $missing_startup_command is missing ($startup_mode)"
    else
      fail "main missing $missing_startup_command ($startup_mode, status=$status, log=$log_content, output=$output)"
    fi
  done
done

# Check the selected user template's last exec line without evaluating shell expressions.
startup_home="$TMP_DIR/startup_home"
mkdir -p "$startup_home/.config/lightxdm"
for startup_template_case in last-exec missing-session no-exec expression path missing-path builtin nonexec local-bin; do
  missing_command=""
  case "$startup_template_case" in
    last-exec) startup_template=$'exec lightxdm-missing-session\nexec startxfce4 --example' ;;
    missing-session)
      startup_template=$'exec startxfce4\nexec lightxdm-missing-session --example'
      missing_command=lightxdm-missing-session
      ;;
    no-exec) startup_template='# No exec line' ;;
    expression)
      # shellcheck disable=SC2016  # a literal shell expression in the template, not expanded here
      startup_template='exec "$SESSION"'
      ;;
    path) startup_template='exec /usr/bin/gnome-session --example' ;;
    missing-path)
      startup_template='exec /custom/missing,session\ launcher --example'
      missing_command='/custom/missing,session launcher'
      ;;
    builtin)
      startup_template='exec mapfile'
      missing_command=mapfile
      ;;
    nonexec)
      mkdir -p "$startup_home/.local/bin"
      touch "$startup_home/.local/bin/lightxdm-data"
      chmod 644 "$startup_home/.local/bin/lightxdm-data"
      startup_template='exec lightxdm-data'
      missing_command=lightxdm-data
      ;;
    local-bin)
      # The login PATH supplies an external program even when its name is also a builtin.
      mkdir -p "$startup_home/.local/bin"
      cp "$STUB_BIN/dwm" "$startup_home/.local/bin/mapfile"
      startup_template='exec mapfile'
      ;;
  esac
  printf '%s' "$startup_template" >"$startup_home/.config/lightxdm/.xinitrc-xfce"
  : >"$STUB_LOG"
  set +e
  output="$(
    exec 2>&1
    HOME="$startup_home" run_main_with_stubs "$sudo_pw_dir" --no-packages --de xfce
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ -z "$missing_command" && $status -eq 0 && "$log_content" == $'sudo -v\ncopy_dotfiles xfce\nconfigure_pam xfce\ndisable_display_managers' &&
      "$output" == *"lightXDM install complete!"* ]] ||
    [[ -n "$missing_command" && $status -eq 1 && "$log_content" == "sudo -v" &&
      "$output" == *"Missing command: $missing_command. Install your session"* &&
      "$output" == *"Install stopped during check_session_commands; already done: none"* ]]; then
    pass "main checks the selected template's session command ($startup_template_case)"
  else
    fail "main selected template ($startup_template_case, status=$status, log=$log_content, output=$output)"
  fi
done

# Bash syntax errors stop both session types before configuration, without running the template.
for syntax_session_type in x11 wayland; do
  syntax_home="$TMP_DIR/syntax_${syntax_session_type}_home"
  mkdir -p "$syntax_home/.config/lightxdm"
  syntax_id=dwm
  syntax_template="$syntax_home/.config/lightxdm/.xinitrc-$syntax_id"
  if [[ "$syntax_session_type" == wayland ]]; then
    syntax_id=sway
    syntax_template="$syntax_home/.config/lightxdm/.wayland-session-$syntax_id"
  fi
  # shellcheck disable=SC2016  # expand inside the child shell
  syntax_template_body=$'printf executed > "$HOME/template-executed"\nif true; then\nexec dwm'
  for syntax_shebang in '#!/bin/bash' '#!/usr/bin/bash' '#!/usr/bin/env bash' '#!/bin/bash   '; do
    printf '%s\n' "$syntax_shebang" "$syntax_template_body" >"$syntax_template"
    set +e
    # shellcheck disable=SC2016  # expand inside the child shell
    output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)"
    status=$?
    set -e
    if [[ $status -eq 1 && "$output" == *"Invalid Bash syntax in $syntax_template:"* &&
      "$output" == *"syntax error: unexpected end of file"* && "$output" != *$'\n'* &&
      ! -e "$syntax_home/template-executed" ]]; then
      pass "check_template_syntax refuses malformed $syntax_session_type Bash syntax ($syntax_shebang)"
    else
      fail "malformed $syntax_session_type template ($syntax_shebang, status=$status, output=$output)"
    fi
  done
  syntax_refusal="$output"

  printf 'existing profile\n' >"$syntax_home/.bash_profile"
  : >"$STUB_LOG"
  set +e
  output="$(
    HOME="$syntax_home" STUB_REAL_COPY_DOTFILES=1 STUB_RECORD_GNOME_STEP=1 \
      run_main_with_stubs "$sudo_pw_dir" --no-packages --no-keyring --de "$syntax_id" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 1 && "$log_content" == "sudo -v" &&
    "$output" == *"Invalid Bash syntax in $syntax_template:"* &&
    "$output" == *"syntax error: unexpected end of file"* &&
    "$output" != *"Skipping package installation"* &&
    "$output" != *"lightXDM install complete!"* &&
    "$(cat "$syntax_home/.bash_profile")" == 'existing profile' &&
    ! -e "$syntax_home/.bash_profile.lightxdm.bak" && ! -e "$syntax_home/.xinitrc" &&
    ! -e "$syntax_home/.wayland-session" && ! -e "$syntax_home/.gpg-agent-gnome" &&
    ! -e "$syntax_home/.config/autostart/lightxdm-gpg-agent-tty.desktop" &&
    ! -e "$syntax_home/template-executed" ]]; then
    pass "main refuses malformed $syntax_session_type Bash syntax before dotfile, PAM or display-manager changes"
  else
    fail "main malformed $syntax_session_type template (status=$status, log=$log_content, output=$output)"
  fi

  : >"$STUB_LOG"
  set +e
  output="$(env -u SHELLOPTS -u SUDO_USER HOME="$syntax_home" \
    bash "$REPO_ROOT/install.sh" --dry-run --no-packages --de "$syntax_id" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == "$syntax_refusal" && ! -s "$STUB_LOG" &&
    "$(cat "$syntax_home/.bash_profile")" == 'existing profile' &&
    ! -e "$syntax_home/.bash_profile.lightxdm.bak" && ! -e "$syntax_home/.xinitrc" &&
    ! -e "$syntax_home/.wayland-session" && ! -e "$syntax_home/.gpg-agent-gnome" &&
    ! -e "$syntax_home/.config/autostart/lightxdm-gpg-agent-tty.desktop" &&
    ! -e "$syntax_home/template-executed" ]]; then
    pass "--dry-run reports the same malformed $syntax_session_type Bash syntax refusal without changes"
  else
    fail "--dry-run malformed $syntax_session_type template (status=$status, output=$output, log=$(cat "$STUB_LOG"))"
  fi

  # Other interpreters skip Bash parsing even with the same malformed body.
  printf '%s\n' '#!/bin/sh' "$syntax_template_body" >"$syntax_template"
  set +e
  # shellcheck disable=SC2016  # expand inside the child shell
  output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)"
  status=$?
  set -e
  if [[ "$output" != *"Invalid Bash syntax"* && "$output" != *"syntax error"* &&
    ! -e "$syntax_home/template-executed" ]]; then
    pass "check_template_syntax skips Bash parsing for a non-Bash $syntax_session_type template"
  else
    fail "non-Bash $syntax_session_type template (status=$status, output=$output)"
  fi

  # A valid Bash template also stays unexecuted during preflight.
  # shellcheck disable=SC2016  # expand inside the child shell
  printf '%s\n' '#!/bin/bash' 'printf executed > "$HOME/template-executed"' 'exec dwm' >"$syntax_template"
  set +e
  # shellcheck disable=SC2016  # expand inside the child shell
  output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && -z "$output" && ! -e "$syntax_home/template-executed" ]]; then
    pass "check_template_syntax accepts valid $syntax_session_type Bash syntax without executing it"
  else
    fail "valid $syntax_session_type template (status=$status, output=$output)"
  fi

  # Extended globs are valid once the template enables them, so parsing must not reject them.
  # shellcheck disable=SC2016  # expand inside the child shell
  printf '%s\n' '#!/bin/bash' 'printf executed > "$HOME/template-executed"' 'shopt -s extglob' \
    'case "$XDG_SESSION_TYPE" in @(x11|wayland)) : ;; esac' 'exec dwm' >"$syntax_template"
  set +e
  # shellcheck disable=SC2016  # expand inside the child shell
  output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && -z "$output" && ! -e "$syntax_home/template-executed" ]]; then
    pass "check_template_syntax accepts a valid $syntax_session_type template that uses extended globs"
  else
    fail "extglob $syntax_session_type template (status=$status, output=$output)"
  fi
done

# A malformed built-in override must also stop before the real package helper reaches pacman.
syntax_packages_home="$TMP_DIR/syntax_packages_home"
mkdir -p "$syntax_packages_home/.config/lightxdm"
syntax_packages_template="$syntax_packages_home/.config/lightxdm/.xinitrc-xfce"
printf '%s\n' '#!/bin/bash' "$syntax_template_body" >"$syntax_packages_template"
printf 'existing profile\n' >"$syntax_packages_home/.bash_profile"
: >"$STUB_LOG"
set +e
output="$(
  HOME="$syntax_packages_home" STUB_REAL_INSTALL_PACKAGES=1 STUB_REAL_COPY_DOTFILES=1 STUB_RECORD_GNOME_STEP=1 \
    run_main_with_stubs "$sudo_pw_dir" --de xfce 2>&1
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$log_content" == "sudo -v" &&
  "$output" == *"Invalid Bash syntax in $syntax_packages_template:"* &&
  "$output" == *"syntax error: unexpected end of file"* &&
  "$output" != *"lightXDM install complete!"* &&
  "$(cat "$syntax_packages_home/.bash_profile")" == 'existing profile' &&
  ! -e "$syntax_packages_home/.bash_profile.lightxdm.bak" && ! -e "$syntax_packages_home/.xinitrc" &&
  ! -e "$syntax_packages_home/.gpg-agent-gnome" &&
  ! -e "$syntax_packages_home/.config/autostart/lightxdm-gpg-agent-tty.desktop" &&
  ! -e "$syntax_packages_home/template-executed" ]]; then
  pass "main refuses malformed built-in Bash syntax before pacman, dotfile, PAM or display-manager changes"
else
  fail "main malformed built-in template with packages enabled (status=$status, log=$log_content, output=$output)"
fi

# An unreadable custom template must stop before changing session dotfiles.
if [[ $EUID -eq 0 ]]; then
  skip "main stops before changing dotfiles when a custom template is unreadable"
else
  unreadable_home="$TMP_DIR/unreadable_template_home"
  unreadable_bin="$TMP_DIR/unreadable_template_bin"
  mkdir -p "$unreadable_home/.config/lightxdm" "$unreadable_bin"
  unreadable_template="$unreadable_home/.config/lightxdm/.xinitrc-dwm"
  sed 's/^exec i3$/exec lightxdm-test-session/' "$REPO_ROOT/dotfiles/.xinitrc-i3" >"$unreadable_template"
  cp "$STUB_BIN/chown" "$unreadable_bin/lightxdm-test-session"
  printf 'existing profile\n' >"$unreadable_home/.bash_profile"
  cp "$unreadable_home/.bash_profile" "$TMP_DIR/unreadable_profile_original"
  chmod 000 "$unreadable_template"
  set +e
  output="$(HOME="$unreadable_home" run_main_with_stubs "$unreadable_bin:$sudo_pw_dir" --no-packages --de dwm 2>&1)"
  status=$?
  set -e
  chmod 600 "$unreadable_template"
  if [[ $status -ne 0 && "$output" == *"Cannot read $unreadable_template; fix its permissions and re-run."* &&
    ! -e "$unreadable_home/.bash_profile.lightxdm.bak" && ! -e "$unreadable_home/.gpg-agent-gnome" ]] &&
    cmp -s "$unreadable_home/.bash_profile" "$TMP_DIR/unreadable_profile_original"; then
    pass "main stops before changing dotfiles when a custom template is unreadable"
  else
    fail "main unreadable custom template (status=$status, output=$output)"
  fi
fi

# Case 43a: custom session templates work with --no-packages in either option order
custom_template_dir="$TMP_DIR/custom_template"
mkdir -p "$custom_template_dir"
cp -r "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$custom_template_dir/"
cp "$custom_template_dir/dotfiles/.xinitrc-i3" "$custom_template_dir/dotfiles/.xinitrc-dwm"
for custom_order in packages-first de-first; do
  custom_args=(--no-packages --de dwm)
  if [[ "$custom_order" == "de-first" ]]; then
    custom_args=(--de dwm --no-packages)
  fi
  : >"$STUB_LOG"
  set +e
  output="$(
    # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
    SCRIPT_DIR="$custom_template_dir"
    run_main_with_stubs "$sudo_pw_dir" "${custom_args[@]}" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && "$log_content" == *"copy_dotfiles dwm"* &&
    "$log_content" == *"configure_pam dwm"* && "$log_content" != *"install_packages"* &&
    "$log_content" != *"detect_de"* && "$log_content" != *"prompt_de_selection"* ]]; then
    pass "main accepts a custom session template ($custom_order)"
  else
    fail "main custom session ($custom_order, status=$status, log=$log_content, output=$output)"
  fi
done

# Case 43b: custom ids require --no-packages, a template, and the allowed characters
cp "$custom_template_dir/dotfiles/.xinitrc-dwm" "$custom_template_dir/dotfiles/.xinitrc-Dwm"
for custom_rejection in packages missing-template invalid-id empty-id; do
  custom_args=(--no-packages --de dwm)
  case "$custom_rejection" in
    packages) custom_args=(--de dwm) ;;
    missing-template) rm "$custom_template_dir/dotfiles/.xinitrc-dwm" ;;
    invalid-id) custom_args=(--no-packages --de Dwm) ;;
    empty-id) custom_args=(--no-packages --de "") ;;
  esac
  : >"$STUB_LOG"
  set +e
  output="$(
    # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
    SCRIPT_DIR="$custom_template_dir"
    run_main_with_stubs "$sudo_pw_dir" "${custom_args[@]}" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 1 && "$output" == *"Unsupported desktop environment:"* && -z "$log_content" ]]; then
    pass "main rejects a custom session ($custom_rejection)"
  else
    fail "main custom session rejection ($custom_rejection, status=$status, log=$log_content, output=$output)"
  fi
done

# Custom Wayland sessions select the user template and install it through main.
custom_wayland_home="$TMP_DIR/custom_wayland_home"
custom_wayland_bin="$TMP_DIR/custom_wayland_bin"
mkdir -p "$custom_wayland_home/.config/lightxdm" "$custom_wayland_bin"
custom_wayland_template="$custom_wayland_home/.config/lightxdm/.wayland-session-sway"
printf '#!/bin/bash\nexec sway\n' >"$custom_wayland_template"
cp "$STUB_BIN/chown" "$custom_wayland_bin/sway"
resolved_custom_wayland="$(HOME="$custom_wayland_home" xinitrc_template sway)"
if [[ "$resolved_custom_wayland" == "$custom_wayland_template" ]]; then
  pass "xinitrc_template selects a user's custom Wayland template"
else
  fail "xinitrc_template custom Wayland (resolved=$resolved_custom_wayland)"
fi

: >"$STUB_LOG"
set +e
output="$(HOME="$custom_wayland_home" run_main_with_stubs "$sudo_pw_dir" --de sway 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"Custom sessions need --no-packages"* &&
  ! -s "$STUB_LOG" && ! -e "$custom_wayland_home/.bash_profile" && ! -e "$custom_wayland_home/.wayland-session" ]]; then
  pass "custom Wayland sessions require --no-packages before any installation step"
else
  fail "custom Wayland without --no-packages (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(
  HOME="$custom_wayland_home" PATH="$custom_wayland_bin:$PATH" STUB_REAL_COPY_DOTFILES=1 \
    run_main_with_stubs "$sudo_pw_dir" --no-packages --de sway 2>&1
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$output" == *"lightXDM install complete!"* &&
  "$log_content" == $'sudo -v\nconfigure_pam sway\ndisable_display_managers' &&
  -f "$custom_wayland_home/.wayland-session" && ! -L "$custom_wayland_home/.wayland-session" &&
  "$(stat -c '%a' "$custom_wayland_home/.wayland-session")" == 755 &&
  ! -e "$custom_wayland_home/.xinitrc" && -f "$custom_wayland_home/.gpg-agent-gnome" ]] &&
  cmp -s "$custom_wayland_template" "$custom_wayland_home/.wayland-session"; then
  pass "main --no-packages --de sway installs ~/.wayland-session and the GNOME helper without ~/.xinitrc"
else
  fail "main custom Wayland install (status=$status, log=$log_content, output=$output)"
fi

# With an isolated PATH, a missing sway must stop before dotfiles or other configuration.
missing_sway_home="$TMP_DIR/missing_sway_home"
mkdir -p "$missing_sway_home/.config/lightxdm"
cp "$custom_wayland_template" "$missing_sway_home/.config/lightxdm/.wayland-session-sway"
: >"$STUB_LOG"
set +e
output="$(
  HOME="$missing_sway_home" PATH="$startup_bin" STUB_REAL_COPY_DOTFILES=1 \
    run_main_with_stubs "$sudo_pw_dir" --no-packages --de sway 2>&1
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$log_content" == "sudo -v" &&
  "$output" == *"Missing command: sway. Install your session and ensure its command is on PATH"* &&
  "$output" == *"Install stopped during check_session_commands; already done: none"* &&
  "$output" != *"lightXDM install complete!"* &&
  ! -e "$missing_sway_home/.bash_profile" && ! -e "$missing_sway_home/.wayland-session" &&
  ! -e "$missing_sway_home/.xinitrc" && ! -e "$missing_sway_home/.gpg-agent-gnome" ]]; then
  pass "main stops before configuration when a custom Wayland command is missing"
else
  fail "main missing sway (status=$status, log=$log_content, output=$output)"
fi

# Refuse ambiguity before sudo or any install step, preserving both templates and existing files.
conflict_wayland_home="$TMP_DIR/conflict_wayland_home"
mkdir -p "$conflict_wayland_home/.config/lightxdm"
conflict_wayland_template="$conflict_wayland_home/.config/lightxdm/.wayland-session-sway"
conflict_x11_template="$conflict_wayland_home/.config/lightxdm/.xinitrc-sway"
cp "$custom_wayland_template" "$conflict_wayland_template"
printf '#!/bin/bash\nexec dwm\n' >"$conflict_x11_template"
printf '# original profile\n' >"$conflict_wayland_home/.bash_profile"
conflict_before="$(
  sha256sum "$conflict_wayland_template" "$conflict_x11_template" "$conflict_wayland_home/.bash_profile"
)"
for conflict_args in with-no-packages without-no-packages; do
  custom_args=(--de sway)
  if [[ "$conflict_args" == with-no-packages ]]; then
    custom_args+=(--no-packages)
  fi
  : >"$STUB_LOG"
  set +e
  output="$(HOME="$conflict_wayland_home" STUB_REAL_COPY_DOTFILES=1 run_main_with_stubs "$sudo_pw_dir" "${custom_args[@]}" 2>&1)"
  status=$?
  set -e
  conflict_after="$(
    sha256sum "$conflict_wayland_template" "$conflict_x11_template" "$conflict_wayland_home/.bash_profile"
  )"
  if [[ $status -eq 1 && ! -s "$STUB_LOG" && "$conflict_before" == "$conflict_after" &&
    "$output" == *"$conflict_wayland_template"* && "$output" == *"$conflict_x11_template"* &&
    "$output" == *"keep only one session template"* &&
    ! -e "$conflict_wayland_home/.wayland-session" && ! -e "$conflict_wayland_home/.xinitrc" &&
    ! -e "$conflict_wayland_home/.gpg-agent-gnome" && ! -e "$conflict_wayland_home/.bash_profile.lightxdm.bak" ]]; then
    pass "main refuses both custom session templates without changes ($conflict_args)"
  else
    fail "main custom template conflict ($conflict_args, status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
done

# Wayland checks the last literal exec command and includes ~/.local/bin on PATH.
wayland_command_home="$TMP_DIR/wayland_command_home"
mkdir -p "$wayland_command_home/.local/bin"
cp "$STUB_BIN/chown" "$wayland_command_home/.local/bin/lightxdm-local-session"
wayland_command_template="$wayland_command_home/.wayland-session-custom"
for wayland_command_case in last-exec missing-command local-bin no-exec expression; do
  expected_wayland_status=0
  wayland_command_path="$PATH"
  case "$wayland_command_case" in
    last-exec) wayland_command_content=$'exec lightxdm-missing-session\nexec dwm --example' ;;
    missing-command)
      wayland_command_content=$'exec dwm\nexec lightxdm-missing-session --example'
      expected_wayland_status=1
      ;;
    local-bin)
      wayland_command_content='exec lightxdm-local-session'
      # No startx on this PATH; the compositor is found only through ~/.local/bin.
      wayland_command_path="$custom_wayland_bin"
      ;;
    no-exec) wayland_command_content='# No exec line' ;;
    expression)
      # shellcheck disable=SC2016  # literal shell expression, never evaluated
      wayland_command_content='exec "$SESSION"'
      ;;
  esac
  printf '%s' "$wayland_command_content" >"$wayland_command_template"
  set +e
  output="$(HOME="$wayland_command_home" PATH="$wayland_command_path" check_session_commands "$wayland_command_template" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq $expected_wayland_status ]] && {
    [[ $status -eq 0 && -z "$output" ]] ||
    [[ $status -eq 1 && "$output" == *"Missing command: lightxdm-missing-session. Install your session"* ]];
  }; then
    pass "check_session_commands checks a custom Wayland template ($wayland_command_case)"
  else
    fail "custom Wayland command ($wayland_command_case, status=$status, output=$output)"
  fi
done

# Case 44: copy_dotfiles and uninstall.sh preserve post-install user edits in <file>.lightxdm-edited without overwriting existing ones
reinstall_edit_home="$TMP_DIR/home_reinstall_edited"
mkdir -p "$reinstall_edit_home"
echo "# skel bash_profile" >"$reinstall_edit_home/.bash_profile"
echo "# orig xinitrc" >"$reinstall_edit_home/.xinitrc"
(
  export HOME="$reinstall_edit_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "lxqt" 2>/dev/null
)
echo "# post-install bash edit 1" >>"$reinstall_edit_home/.bash_profile"
echo "# post-install xinit edit 1" >>"$reinstall_edit_home/.xinitrc"
expected_bash_edit1="$(cat "$reinstall_edit_home/.bash_profile")"
expected_xinit_edit1="$(cat "$reinstall_edit_home/.xinitrc")"
(
  export HOME="$reinstall_edit_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "xfce" 2>/dev/null
)
# Also verify matching the backup does not create a spurious .lightxdm-edited copy, while a new edit does without clobbering the first
cp "$reinstall_edit_home/.bash_profile.lightxdm.bak" "$reinstall_edit_home/.bash_profile"
(
  export HOME="$reinstall_edit_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "gnome" 2>/dev/null
)
no_dup_after_bak_match=0
if [[ ! -e "$reinstall_edit_home/.bash_profile.lightxdm-edited.1" ]]; then
  no_dup_after_bak_match=1
fi
echo "# post-install bash edit 2" >"$reinstall_edit_home/.bash_profile"
echo "# post-install xinit edit 2" >"$reinstall_edit_home/.xinitrc"
(
  export HOME="$reinstall_edit_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "i3" 2>/dev/null
)
if [[ "$(cat "$reinstall_edit_home/.bash_profile.lightxdm.bak")" == "# skel bash_profile" ]] &&
  [[ "$(cat "$reinstall_edit_home/.xinitrc.lightxdm.bak")" == "# orig xinitrc" ]] &&
  [[ -f "$reinstall_edit_home/.bash_profile.lightxdm-edited" && "$(cat "$reinstall_edit_home/.bash_profile.lightxdm-edited")" == "$expected_bash_edit1" ]] &&
  [[ -f "$reinstall_edit_home/.xinitrc.lightxdm-edited" && "$(cat "$reinstall_edit_home/.xinitrc.lightxdm-edited")" == "$expected_xinit_edit1" ]] &&
  [[ $no_dup_after_bak_match -eq 1 ]] &&
  [[ -f "$reinstall_edit_home/.bash_profile.lightxdm-edited.1" && "$(cat "$reinstall_edit_home/.bash_profile.lightxdm-edited.1")" == "# post-install bash edit 2" ]] &&
  [[ -f "$reinstall_edit_home/.xinitrc.lightxdm-edited.1" && "$(cat "$reinstall_edit_home/.xinitrc.lightxdm-edited.1")" == "# post-install xinit edit 2" ]] &&
  [[ "$(sha256sum < "$reinstall_edit_home/.bash_profile")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.bash_profile")" ]] &&
  [[ "$(sha256sum < "$reinstall_edit_home/.xinitrc")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-i3")" ]]; then
  pass "copy_dotfiles saves post-install edits to .lightxdm-edited without clobbering backups or prior saved edits"
else
  fail "copy_dotfiles post-install edits preservation"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh saves post-install edits to .lightxdm-edited before restoring backup (unshare -r unavailable)"
else
  uninstall_edit_home="$TMP_DIR/home_uninstall_edited"
  mkdir -p "$uninstall_edit_home"
  echo "# skel bash_profile" >"$uninstall_edit_home/.bash_profile"
  echo "# orig xinitrc" >"$uninstall_edit_home/.xinitrc"
  (
    export HOME="$uninstall_edit_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "lxqt" 2>/dev/null
  )
  echo "# uninstall bash edit 1" >>"$uninstall_edit_home/.bash_profile"
  echo "# uninstall xinit edit 1" >>"$uninstall_edit_home/.xinitrc"
  u_bash_edit1="$(cat "$uninstall_edit_home/.bash_profile")"
  u_xinit_edit1="$(cat "$uninstall_edit_home/.xinitrc")"
  set +e
  out_u_edit1="$(TARGET_HOME="$uninstall_edit_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status_u_edit1=$?
  set -e

  (
    export HOME="$uninstall_edit_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "xfce" 2>/dev/null
  )
  echo "# uninstall bash edit 2" >"$uninstall_edit_home/.bash_profile"
  echo "# uninstall xinit edit 2" >"$uninstall_edit_home/.xinitrc"
  set +e
  out_u_edit2="$(TARGET_HOME="$uninstall_edit_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status_u_edit2=$?
  set -e

  if [[ $status_u_edit1 -eq 0 && $status_u_edit2 -eq 0 ]] &&
    [[ "$out_u_edit1" == *"$uninstall_edit_home/.bash_profile.lightxdm-edited"* ]] &&
    [[ "$out_u_edit1" == *"$uninstall_edit_home/.xinitrc.lightxdm-edited"* ]] &&
    [[ "$out_u_edit2" == *"$uninstall_edit_home/.bash_profile.lightxdm-edited.1"* ]] &&
    [[ "$out_u_edit2" == *"$uninstall_edit_home/.xinitrc.lightxdm-edited.1"* ]] &&
    [[ "$(cat "$uninstall_edit_home/.bash_profile")" == "# skel bash_profile" ]] &&
    [[ "$(cat "$uninstall_edit_home/.xinitrc")" == "# orig xinitrc" ]] &&
    [[ ! -e "$uninstall_edit_home/.bash_profile.lightxdm.bak" && ! -e "$uninstall_edit_home/.xinitrc.lightxdm.bak" ]] &&
    [[ -f "$uninstall_edit_home/.bash_profile.lightxdm-edited" && "$(cat "$uninstall_edit_home/.bash_profile.lightxdm-edited")" == "$u_bash_edit1" ]] &&
    [[ -f "$uninstall_edit_home/.xinitrc.lightxdm-edited" && "$(cat "$uninstall_edit_home/.xinitrc.lightxdm-edited")" == "$u_xinit_edit1" ]] &&
    [[ -f "$uninstall_edit_home/.bash_profile.lightxdm-edited.1" && "$(cat "$uninstall_edit_home/.bash_profile.lightxdm-edited.1")" == "# uninstall bash edit 2" ]] &&
    [[ -f "$uninstall_edit_home/.xinitrc.lightxdm-edited.1" && "$(cat "$uninstall_edit_home/.xinitrc.lightxdm-edited.1")" == "# uninstall xinit edit 2" ]]; then
    pass "uninstall.sh saves post-install edits to .lightxdm-edited without overwriting existing ones before restoring backup"
  else
    fail "uninstall.sh post-install edits preservation (s1=$status_u_edit1:$out_u_edit1 | s2=$status_u_edit2:$out_u_edit2)"
  fi
fi

# Case 44b: uninstall.sh replaces a symlink planted at the .lightxdm-edited name instead of moving the dotfile into its target
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh does not follow a symlink planted at the .lightxdm-edited name (unshare -r unavailable)"
else
  race_dir="$TMP_DIR/uninstall_edited_race"
  race_home="$race_dir/home"
  race_victim="$race_dir/victim"
  race_real_mv="$(command -v mv)"
  mkdir -p "$race_home" "$race_victim" "$race_dir/shim" "$race_dir/override"
  echo "# user profile" >"$race_home/.bash_profile"
  : >"$race_home/.bash_profile.lightxdm.absent"
  # The shim plants the symlink right before the real mv runs, like a racing home owner.
  cat >"$race_dir/shim/mv" <<SHIM
#!/bin/bash
last="\${!#}"
if [[ "\$last" == *.lightxdm-edited ]]; then
  ln -s "$race_victim" "\$last"
fi
exec "$race_real_mv" "\$@"
SHIM
  chmod +x "$race_dir/shim/mv"
  set +e
  out_race="$(env PATH="$race_dir/shim:$PATH" TARGET_HOME="$race_home" OVERRIDE_DIR="$race_dir/override" POLKIT_RULE="$race_dir/polkit.rules" \
    LOGIN_FILE="$race_dir/login" DM_STATE_FILE="$race_dir/dm-state" GNOME_SESSION_TYPE_DEST="$race_dir/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$race_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$race_dir/pam-login-base" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status_race=$?
  set -e
  if [[ $status_race -eq 0 && ! -e "$race_victim/.bash_profile" ]] &&
    [[ -f "$race_home/.bash_profile.lightxdm-edited" && ! -L "$race_home/.bash_profile.lightxdm-edited" ]] &&
    [[ "$(cat "$race_home/.bash_profile.lightxdm-edited")" == "# user profile" ]]; then
    pass "uninstall.sh replaces a symlink planted at the .lightxdm-edited name instead of following it"
  else
    fail "uninstall.sh followed a planted .lightxdm-edited symlink (status=$status_race, output=$out_race)"
  fi
  rm -rf "$race_dir"
fi

# Case 44c: uninstall.sh restores the dotfile backup with mv -T, so a directory/symlink planted at the dotfile name is replaced, not entered
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh does not follow a symlink planted at the dotfile name during backup restore (unshare -r unavailable)"
else
  restore_dir="$TMP_DIR/uninstall_restore_race"
  restore_home="$restore_dir/home"
  restore_victim="$restore_dir/victim"
  restore_real_mv="$(command -v mv)"
  mkdir -p "$restore_home" "$restore_victim" "$restore_dir/shim" "$restore_dir/override"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$restore_home/.bash_profile"
  echo "# original" >"$restore_home/.bash_profile.lightxdm.bak"
  # The shim plants the symlink at the dotfile name right before the real mv restores the backup.
  cat >"$restore_dir/shim/mv" <<SHIM
#!/bin/bash
last="\${!#}"
if [[ "\$last" == */.bash_profile ]]; then
  ln -s "$restore_victim" "\$last"
fi
exec "$restore_real_mv" "\$@"
SHIM
  chmod +x "$restore_dir/shim/mv"
  set +e
  out_restore="$(env PATH="$restore_dir/shim:$PATH" TARGET_HOME="$restore_home" OVERRIDE_DIR="$restore_dir/override" POLKIT_RULE="$restore_dir/polkit.rules" \
    LOGIN_FILE="$restore_dir/login" DM_STATE_FILE="$restore_dir/dm-state" GNOME_SESSION_TYPE_DEST="$restore_dir/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$restore_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$restore_dir/pam-login-base" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status_restore=$?
  set -e
  if [[ $status_restore -eq 0 && ! -e "$restore_victim/.bash_profile.lightxdm.bak" ]] &&
    [[ -f "$restore_home/.bash_profile" && ! -L "$restore_home/.bash_profile" ]] &&
    [[ "$(cat "$restore_home/.bash_profile")" == "# original" ]]; then
    pass "uninstall.sh restores the dotfile backup over a planted symlink instead of moving it into the target"
  else
    fail "uninstall.sh followed a planted dotfile symlink during restore (status=$status_restore, output=$out_restore)"
  fi
  rm -rf "$restore_dir"
fi

# Case 45: the wheel hint after a failed sudo -v needs exact wheel membership (wheel-dev is not wheel), and main works with USER unset
id_wheel_dev_dir="$TMP_DIR/id_wheel_dev"
mkdir -p "$id_wheel_dev_dir"
cat >"$id_wheel_dev_dir/id" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-un" ]]; then
  echo "devuser"
elif [[ "${1:-}" == "-nG" ]]; then
  echo "users wheel-dev adm"
else
  echo "1000"
fi
EOF
chmod +x "$id_wheel_dev_dir/id"

: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$id_wheel_dev_dir:$sudo_fail_dir" --no-packages --de i3 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$output" == *"ERROR: Failed to authenticate with sudo."* && "$output" == *"is not in the 'wheel' group"* && -z "$log_content" ]]; then
  pass "main gives the wheel hint for non-exact wheel-dev group membership when sudo -v fails"
else
  fail "main wheel-dev group hint (status=$status, log=$log_content, output=$output)"
fi

id_unset_user_dir="$TMP_DIR/id_unset_user"
mkdir -p "$id_unset_user_dir"
cat >"$id_unset_user_dir/id" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-un" ]]; then
  echo "wheeluser"
elif [[ "${1:-}" == "-nG" ]]; then
  if [[ "${2:-}" == "wheeluser" ]]; then
    echo "users wheel"
    exit 0
  fi
  exit 1
else
  echo "1000"
fi
EOF
chmod +x "$id_unset_user_dir/id"

: >"$STUB_LOG"
set +e
output="$(
  exec 2>&1
  export PATH="$id_unset_user_dir:$sudo_pw_dir:$PATH"
  unset USER SUDO_USER
  # shellcheck disable=SC2317,SC2329
  copy_dotfiles() { echo "copy_dotfiles $1" >>"$STUB_LOG"; }
  # shellcheck disable=SC2317,SC2329
  configure_pam() { echo "configure_pam $1" >>"$STUB_LOG"; }
  # shellcheck disable=SC2317,SC2329
  disable_display_managers() { echo "disable_display_managers" >>"$STUB_LOG"; }
  main --no-packages --de i3
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == *"sudo -v"* && "$log_content" == *"copy_dotfiles i3"* && "$output" == *"for wheeluser"* ]]; then
  pass "main succeeds with USER unset when id -un resolves a wheel member"
else
  fail "main with USER unset (status=$status, log=$log_content, output=$output)"
fi

# Case 46: CDPATH=. yields a single-line SCRIPT_DIR when sourcing install.sh and running uninstall.sh
ln -s "$REPO_ROOT" "$TMP_DIR/relrepo"
cdpath_home="$TMP_DIR/home_cdpath"
mkdir -p "$cdpath_home"
set +e
cdpath_script_dir="$(
  cd "$TMP_DIR"
  export CDPATH=.
  export HOME="$cdpath_home"
  # shellcheck disable=SC2016
  bash -c 'source relrepo/install.sh && copy_dotfiles i3 2>/dev/null && printf "%s" "$SCRIPT_DIR"'
)"
cdpath_status=$?
set -e
if [[ $cdpath_status -eq 0 && "$cdpath_script_dir" == "$TMP_DIR/relrepo" && "$cdpath_script_dir" != *$'\n'* ]] &&
  [[ -f "$cdpath_home/.bash_profile" && -f "$cdpath_home/.xinitrc" ]]; then
  pass "CDPATH=. yields single-line SCRIPT_DIR and working copy_dotfiles when sourcing install.sh"
else
  fail "CDPATH=. with install.sh (status=$cdpath_status, SCRIPT_DIR=$cdpath_script_dir)"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh ignores CDPATH=. when resolving SCRIPT_DIR (unshare -r unavailable)"
else
  set +e
  cdpath_u_out="$(
    cd "$TMP_DIR"
    export CDPATH=.
    TARGET_HOME="$cdpath_home" OVERRIDE_DIR="$uninstall_dir" POLKIT_RULE="$uninstall_polkit" unshare -r bash relrepo/uninstall.sh 2>&1
  )"
  cdpath_u_status=$?
  set -e
  if [[ $cdpath_u_status -eq 0 && ! -e "$cdpath_home/.bash_profile" && ! -e "$cdpath_home/.xinitrc" ]]; then
    pass "uninstall.sh ignores CDPATH=. when resolving SCRIPT_DIR"
  else
    fail "CDPATH=. with uninstall.sh (status=$cdpath_u_status, output=$cdpath_u_out)"
  fi
fi

# Case 47: main warns when login shell is not bash (zsh, fish) and leaves bash output unchanged
zsh_stub_dir="$TMP_DIR/getent_zsh"
mkdir -p "$zsh_stub_dir"
cat >"$zsh_stub_dir/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && "${2:-}" == "testuser" ]]; then
  echo "testuser:x:1000:1000::/home/testuser:/usr/bin/zsh"
  exit 0
fi
exit 2
EOF
chmod +x "$zsh_stub_dir/getent"

fish_stub_dir="$TMP_DIR/getent_fish"
mkdir -p "$fish_stub_dir"
cat >"$fish_stub_dir/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && "${2:-}" == "testuser" ]]; then
  echo "testuser:x:1000:1000::/home/testuser:/usr/bin/fish"
  exit 0
fi
exit 2
EOF
chmod +x "$fish_stub_dir/getent"

bash_stub_dir="$TMP_DIR/getent_bash"
mkdir -p "$bash_stub_dir"
cat >"$bash_stub_dir/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && "${2:-}" == "testuser" ]]; then
  echo "testuser:x:1000:1000::/home/testuser:/usr/bin/bash"
  exit 0
fi
exit 2
EOF
chmod +x "$bash_stub_dir/getent"

set +e
out_zsh="$(USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_zsh=$?
out_fish="$(USER=testuser run_main_with_stubs "$fish_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_fish=$?
out_bash="$(USER=testuser run_main_with_stubs "$bash_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_bash=$?
set -e

if [[ $status_zsh -eq 0 && "$out_zsh" == *"WARNING:"* && "$out_zsh" == *'~/.zprofile'* &&
  "$out_zsh" != *'~/~/'* &&
  "$out_zsh" == *'auto-start requires ~/.zprofile)'* &&
  "$out_zsh" == *'Add the TTY1 auto-start block to ~/.zprofile ('* &&
  "$out_zsh" == *'add the auto-start block to ~/.zprofile ('* &&
  "$out_zsh" == *"--shell-snippet zsh"* &&
  "$out_zsh" != *"will auto-start on TTY1"* && "$out_zsh" != *"No need to run 'startx'"* &&
  $status_fish -eq 0 && "$out_fish" == *"WARNING:"* && "$out_fish" == *'~/.config/fish/config.fish'* &&
  "$out_fish" != *'~/~/'* &&
  "$out_fish" == *'auto-start requires ~/.config/fish/config.fish)'* &&
  "$out_fish" == *'Add the TTY1 auto-start block to ~/.config/fish/config.fish ('* &&
  "$out_fish" == *'add the auto-start block to ~/.config/fish/config.fish ('* &&
  "$out_fish" == *"--shell-snippet fish"* &&
  "$out_fish" != *"will auto-start on TTY1"* && "$out_fish" != *"No need to run 'startx'"* &&
  $status_bash -eq 0 && "$out_bash" != *"WARNING:"* &&
  "$out_bash" == *"- i3 will auto-start on TTY1 for testuser"* && "$out_bash" == *"No need to run 'startx'."* ]]; then
  pass "main warns for non-bash login shells (zsh, fish) and keeps bash closing message unchanged"
else
  fail "main login shell check (zsh=$status_zsh:$out_zsh | fish=$status_fish:$out_fish | bash=$status_bash:$out_bash)"
fi

sh_stub_dir="$TMP_DIR/getent_sh"
mkdir -p "$sh_stub_dir" "$TMP_DIR/nonbash_zsh_in" "$TMP_DIR/nonbash_zsh_out" "$TMP_DIR/nonbash_fish_out" "$TMP_DIR/nonbash_sh"
cat >"$sh_stub_dir/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && "${2:-}" == "testuser" ]]; then
  echo "testuser:x:1000:1000::/home/testuser:/bin/sh"
  exit 0
fi
exit 2
EOF
chmod +x "$sh_stub_dir/getent"

set +e
out_zsh_in="$(HOME="$TMP_DIR/nonbash_zsh_in" ZDOTDIR="$TMP_DIR/nonbash_zsh_in/.config/zsh" USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_zsh_in=$?
out_zsh_out="$(HOME="$TMP_DIR/nonbash_zsh_out" ZDOTDIR="$TMP_DIR/outside_zsh" USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_zsh_out=$?
out_fish_out="$(HOME="$TMP_DIR/nonbash_fish_out" XDG_CONFIG_HOME="$TMP_DIR/outside_cfg" USER=testuser run_main_with_stubs "$fish_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_fish_out=$?
out_sh_other="$(HOME="$TMP_DIR/nonbash_sh" USER=testuser run_main_with_stubs "$sh_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_sh_other=$?
set -e

if [[ $status_zsh_in -eq 0 && "$out_zsh_in" != *'~/~/'* &&
  "$out_zsh_in" == *'auto-start requires ~/.config/zsh/.zprofile)'* &&
  "$out_zsh_in" == *'Add the TTY1 auto-start block to ~/.config/zsh/.zprofile ('* &&
  $status_zsh_out -eq 0 && "$out_zsh_out" != *'~/~/'* &&
  "$out_zsh_out" == *"outside \$HOME"* &&
  "$out_zsh_out" == *"auto-start requires \$ZDOTDIR/.zprofile)"* &&
  "$out_zsh_out" == *"Add the TTY1 auto-start block to \$ZDOTDIR/.zprofile ("* &&
  "$out_zsh_out" != *'~/.zprofile'* &&
  $status_fish_out -eq 0 && "$out_fish_out" != *'~/~/'* &&
  "$out_fish_out" == *"outside \$HOME"* &&
  "$out_fish_out" == *"auto-start requires \$XDG_CONFIG_HOME/fish/config.fish)"* &&
  "$out_fish_out" == *"Add the TTY1 auto-start block to \$XDG_CONFIG_HOME/fish/config.fish ("* &&
  "$out_fish_out" != *'~/.config/fish/config.fish'* &&
  $status_sh_other -eq 0 && "$out_sh_other" != *'~/~/'* &&
  "$out_sh_other" == *"Add the TTY1 auto-start block to ~/.profile (see $REPO_ROOT/docs/startx-autologin.md)"* ]]; then
  pass "main non-bash missing-hook summary renders custom in-home, out-of-home, and ~/.profile paths without ~/~/ duplication"
else
  fail "main non-bash summary env paths (zsh_in=$status_zsh_in:$out_zsh_in | zsh_out=$status_zsh_out:$out_zsh_out | fish_out=$status_fish_out:$out_fish_out | sh=$status_sh_other:$out_sh_other)"
fi

zsh_hook_home="$TMP_DIR/zsh_hook_home"
fish_hook_home="$TMP_DIR/fish_hook_home"
zsh_nohook_home="$TMP_DIR/zsh_nohook_home"
hook_upd_login="$TMP_DIR/hook_upd_login"
hook_upd_kr="$TMP_DIR/hook_upd_kr"
hook_upd_base="$TMP_DIR/hook_upd_base"
mkdir -p "$zsh_hook_home" "$fish_hook_home/.config/fish" "$zsh_nohook_home"
cat >"$zsh_hook_home/.zprofile" <<'EOF'
[[ -z ${DISPLAY:-} && ${XDG_VTNR:-} -eq 1 ]] && exec startx
EOF
cat >"$fish_hook_home/.config/fish/config.fish" <<'EOF'
if status is-login; and test -z "$WAYLAND_DISPLAY"; exec ~/.wayland-session; end
EOF
printf '%s\n' '# stock login' >"$hook_upd_login"

# Child shell runs before install.sh marks LOGIN_FILE and PAM_* readonly.
# shellcheck disable=SC2016 # inner shell variables expand in the child bash process
run_hook_upd_with_stubs() {
  local stub_path="$1" hook_home="$2"
  shift 2
  env -u SUDO_USER HOME="$hook_home" USER=testuser \
    LOGIN_FILE="$hook_upd_login" \
    PAM_KEYRING_STATE="$hook_upd_kr" \
    PAM_LOGIN_BASE_STATE="$hook_upd_base" \
    GNOME_SESSION_TYPE_DEST="$TMP_DIR/hook_upd_gnome" \
    DM_STATE_FILE="$TMP_DIR/hook_upd_dm" \
    PATH="$stub_path:$PATH" \
    bash -c '
      source "$1"
      shift
      check_tty1_getty() { :; }
      copy_dotfiles() { echo "copy_dotfiles $1" >>"$STUB_LOG"; }
      configure_pam() { echo "configure_pam $1" >>"$STUB_LOG"; }
      configure_gnome_session_type() { :; }
      disable_display_managers() { display_manager_disabled=0; }
      main "$@"
    ' _ "$REPO_ROOT/install.sh" "$@" </dev/null
}

set +e
out_zsh_hook="$(HOME="$zsh_hook_home" USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_zsh_hook=$?
out_fish_hook="$(HOME="$fish_hook_home" USER=testuser run_main_with_stubs "$fish_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_fish_hook=$?
out_zsh_upd_hook="$(run_hook_upd_with_stubs "$zsh_stub_dir:$sudo_pw_dir" "$zsh_hook_home" --update 2>&1)"
status_zsh_upd_hook=$?
out_fish_upd_hook="$(run_hook_upd_with_stubs "$fish_stub_dir:$sudo_pw_dir" "$fish_hook_home" --update 2>&1)"
status_fish_upd_hook=$?
HOME="$zsh_nohook_home" USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --de i3 >/dev/null 2>&1
out_zsh_upd_nohook="$(run_hook_upd_with_stubs "$zsh_stub_dir:$sudo_pw_dir" "$zsh_nohook_home" --update 2>&1)"
status_zsh_upd_nohook=$?
set -e

if [[ $status_zsh_hook -eq 0 && "$out_zsh_hook" != *"WARNING:"* && "$out_zsh_hook" != *"--setup-shell"* &&
  "$out_zsh_hook" != *"auto-start requires"* && "$out_zsh_hook" == *"- i3 will auto-start on TTY1 for testuser"* &&
  "$out_zsh_hook" == *"No need to run 'startx'."* &&
  $status_fish_hook -eq 0 && "$out_fish_hook" != *"WARNING:"* && "$out_fish_hook" != *"--setup-shell"* &&
  "$out_fish_hook" != *"auto-start requires"* && "$out_fish_hook" == *"- i3 will auto-start on TTY1 for testuser"* &&
  "$out_fish_hook" == *"No need to run 'startx'."* &&
  $status_zsh_upd_hook -eq 0 && "$out_zsh_upd_hook" != *"WARNING:"* && "$out_zsh_upd_hook" != *"--setup-shell"* &&
  "$out_zsh_upd_hook" == *"- i3 will auto-start on TTY1 for testuser"* &&
  $status_fish_upd_hook -eq 0 && "$out_fish_upd_hook" != *"WARNING:"* && "$out_fish_upd_hook" != *"--setup-shell"* &&
  "$out_fish_upd_hook" == *"- i3 will auto-start on TTY1 for testuser"* &&
  $status_zsh_upd_nohook -eq 0 && "$out_zsh_upd_nohook" == *"WARNING:"* && "$out_zsh_upd_nohook" == *"--setup-shell zsh"* &&
  "$out_zsh_upd_nohook" != *"will auto-start on TTY1"* ]]; then
  pass "reinstall and --update suppress bogus warnings when zsh/fish TTY1 hooks exist while keeping missing-hook warnings"
else
  fail "existing zsh/fish hook reinstall/--update check (zsh=$status_zsh_hook fish=$status_fish_hook upd_zsh=$status_zsh_upd_hook upd_fish=$status_fish_upd_hook upd_nohook=$status_zsh_upd_nohook | $out_zsh_hook | $out_fish_hook | $out_zsh_upd_hook | $out_fish_upd_hook | $out_zsh_upd_nohook)"
fi

for snippet_shell in bash zsh fish; do
  if ! snippet_shell_path="$(command -v "$snippet_shell")"; then
    skip "$snippet_shell TTY1 snippet starts a session from ~/.local/bin (shell missing)"
    continue
  fi
  snippet_dir="$TMP_DIR/snippet_$snippet_shell"
  snippet_home="$snippet_dir/home"
  mkdir -p "$snippet_home/.local/bin" "$snippet_dir/bin"
  if [[ "$snippet_shell" == bash ]]; then
    cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$snippet_dir/snippet"
  else
    bash "$REPO_ROOT/install.sh" --shell-snippet "$snippet_shell" >"$snippet_dir/snippet"
  fi
  cat >"$snippet_home/.local/bin/lightxdm-test-session" <<'EOF'
#!/bin/sh
touch "$HOME/session-started"
EOF
  cat >"$snippet_home/.wayland-session" <<'EOF'
#!/bin/sh
exec lightxdm-test-session
EOF
  cat >"$snippet_dir/bin/tty" <<'EOF'
#!/bin/sh
echo /dev/tty1
EOF
  chmod +x "$snippet_home/.local/bin/lightxdm-test-session" "$snippet_home/.wayland-session" "$snippet_dir/bin/tty"
  # Keep timeout's job control off when a tty is attached. Reaching after-source proves the login shell survived.
  # shellcheck disable=SC2016  # expand inside the child shell
  case "$snippet_shell" in
    bash) snippet_args=(--noprofile --norc -i +m -c 'source "$1"; : > "$HOME/after-source"' bash) ;;
    zsh) snippet_args=(-f -o interactive +m -c 'source "$1"; : > "$HOME/after-source"' zsh) ;;
    fish) snippet_args=(--no-config -l -i -c 'source $argv[1]; touch $HOME/after-source') ;;
  esac
  run_tty1_snippet() {
    snippet_status=0
    timeout 5 env -i -C "$case_home" HOME="$case_home" PATH="$snippet_dir/bin:/usr/bin:/bin" TERM=dumb \
      XDG_STATE_HOME="$snippet_state" XDG_RUNTIME_DIR="$case_home/runtime" \
      "$snippet_shell_path" "${snippet_args[@]}" "$snippet_dir/snippet" </dev/null \
      >"$case_home/out" 2>"$case_home/err" || snippet_status=$?
  }

  for snippet_case in wayland relative-state paused startx_missing startx_nonexecutable fifo symlink dangling-link linked-dir hardlink read-only publish-failure; do
    case_home="$snippet_dir/$snippet_case/home"
    snippet_state="$case_home/state"
    attempts="$case_home/state/lightxdm/startx-attempts"
    fallback="$case_home/runtime/lightxdm-startx-attempts"
    mkdir -p "$case_home/.local/bin" "${attempts%/*}"
    cp "$snippet_home/.local/bin/lightxdm-test-session" "$case_home/.local/bin/"
    cat >"$case_home/.local/bin/startx" <<'EOF'
#!/bin/sh
touch "$HOME/startx-started"
EOF
    chmod +x "$case_home/.local/bin/startx"
    case "$snippet_case" in
      wayland|paused)
        cp "$snippet_home/.wayland-session" "$case_home/.wayland-session"
        ;;
      relative-state) snippet_state=relative ;;
      startx_nonexecutable)
        cp "$snippet_home/.wayland-session" "$case_home/.wayland-session"
        chmod -x "$case_home/.wayland-session"
        ;;
      fifo)
        mkfifo "$attempts"
        # A shared runtime directory cannot hold a trusted fallback.
        mkdir -m 777 "$case_home/runtime"
        ;;
      symlink|hardlink)
        printf 'keep\n' >"$case_home/original"
        if [[ "$snippet_case" == symlink ]]; then
          ln -s "$case_home/original" "$attempts"
        else
          ln "$case_home/original" "$attempts"
        fi
        ;;
      linked-dir)
        mv "$case_home/state" "$case_home/elsewhere"
        ln -s "$case_home/elsewhere" "$case_home/state"
        ;;
      dangling-link) ln -s "$case_home/absent" "$attempts" ;;
      read-only)
        mkdir -m 700 "$case_home/runtime"
        chmod 555 "${attempts%/*}"
        if [[ -w "${attempts%/*}" ]]; then
          chmod 755 "${attempts%/*}"
          skip "$snippet_shell read-only counter fallback (directory remains writable)"
          continue
        fi
        ;;
      publish-failure)
        mkdir -m 700 "$case_home/runtime"
        printf 'keep\n' >"$attempts"
        # Both temporary writes can succeed. Neither counter can be published.
        ln -s /bin/false "$case_home/.local/bin/mv"
        cp "$snippet_home/.wayland-session" "$case_home/.wayland-session"
        ;;
    esac
    if [[ "$snippet_case" == paused ]]; then
      mkdir -p "$case_home/.config/lightxdm"
      : >"$case_home/.config/lightxdm/no-autostart"
    fi
    run_tty1_snippet
    case "$snippet_case" in
      wayland)
        snippet_title="$snippet_shell TTY1 snippet execs a Wayland session from ~/.local/bin"
        if [[ $snippet_status -eq 0 && -f "$case_home/session-started" && ! -e "$case_home/after-source" ]]; then
          pass "$snippet_title"
        else
          fail "$snippet_title (status=$snippet_status)"
        fi
        ;;
      relative-state)
        if [[ $snippet_status -eq 0 && -f "$case_home/startx-started" &&
          -s "$case_home/.local/state/lightxdm/startx-attempts" && ! -e "$case_home/relative" ]]; then
          pass "$snippet_shell TTY1 hook records in the home default with a relative XDG_STATE_HOME"
        else
          fail "$snippet_shell TTY1 hook with a relative XDG_STATE_HOME (status=$snippet_status)"
        fi
        ;;
      paused)
        snippet_title="$snippet_shell TTY1 snippet respects no-autostart"
        if [[ $snippet_status -eq 0 && ! -e "$case_home/session-started" && ! -e "$case_home/startx-started" ]]; then
          pass "$snippet_title"
        else
          fail "$snippet_title (status=$snippet_status)"
        fi
        ;;
      startx_*)
        snippet_title="$snippet_shell TTY1 snippet execs startx with $snippet_case Wayland session"
        if [[ $snippet_status -eq 0 && -f "$case_home/startx-started" && ! -e "$case_home/after-source" ]]; then
          pass "$snippet_title"
        else
          fail "$snippet_title (status=$snippet_status)"
        fi
        ;;
      hardlink)
        if [[ $snippet_status -eq 0 && -f "$case_home/startx-started" && ! -e "$case_home/after-source" &&
          "$(<"$case_home/original")" == keep && ! "$attempts" -ef "$case_home/original" &&
          "$(<"$attempts")" =~ ^[0-9]+$ ]]; then
          pass "$snippet_shell publishes a new regular counter without changing its former hard link"
        else
          fail "$snippet_shell atomic counter replacement (status=$snippet_status)"
        fi
        ;;
      read-only)
        if [[ $snippet_status -eq 0 && -f "$case_home/startx-started" && ! -e "$case_home/after-source" &&
          ! -e "$attempts" && -f "$fallback" && ! -L "$fallback" && "$(<"$fallback")" =~ ^[0-9]+$ ]]; then
          pass "$snippet_shell records in the private runtime directory before launching with read-only state"
        else
          fail "$snippet_shell read-only counter fallback (status=$snippet_status)"
        fi
        # Restore persistent storage. The runtime launch still counts toward the same three attempts.
        chmod 755 "${attempts%/*}"
        for attempt_num in 1 2; do
          rm -f "$case_home/startx-started"
          run_tty1_snippet
          if [[ $snippet_status -ne 0 || ! -f "$case_home/startx-started" || -e "$case_home/after-source" ||
            ! -f "$attempts" || "$(wc -l <"$attempts")" -ne $attempt_num ]]; then
            fail "$snippet_shell launch $attempt_num after restoring writable state (status=$snippet_status)"
          fi
        done
        rm -f "$case_home/startx-started"
        run_tty1_snippet
        if [[ $snippet_status -eq 0 && ! -e "$case_home/startx-started" && -f "$case_home/after-source" &&
          -f "$case_home/.config/lightxdm/no-autostart" && ! -s "$attempts" && ! -s "$fallback" ]] &&
          grep -Fq '3 times within 30s' "$case_home/out"; then
          pass "$snippet_shell pauses the fourth launch across runtime and persistent counters"
        else
          fail "$snippet_shell pause after changing counter location (status=$snippet_status)"
        fi
        ;;
      fifo|symlink|dangling-link|linked-dir|publish-failure)
        if [[ $snippet_status -ne 0 || ! -f "$case_home/after-source" || -e "$case_home/startx-started" ||
          -e "$case_home/session-started" || -e "$fallback" ]] ||
          ! grep -Fq 'could not record a launch attempt' "$case_home/err" ||
          compgen -G "${attempts%/*}/.startx-attempts.*" >/dev/null ||
          compgen -G "$case_home/runtime/.startx-attempts.*" >/dev/null; then
          fail "$snippet_shell $snippet_case counter failure (status=$snippet_status, err=$(<"$case_home/err"))"
        elif [[ "$snippet_case" == fifo && ! -p "$attempts" ]] ||
          [[ "$snippet_case" == symlink && ( ! -L "$attempts" || "$(<"$case_home/original")" != keep ) ]] ||
          [[ "$snippet_case" == dangling-link && ( ! -L "$attempts" || -e "$case_home/absent" ) ]] ||
          [[ "$snippet_case" == linked-dir && -e "$case_home/elsewhere/lightxdm/startx-attempts" ]] ||
          [[ "$snippet_case" == publish-failure && "$(<"$attempts")" != keep ]]; then
          fail "$snippet_shell changed the $snippet_case counter on recording failure"
        else
          pass "$snippet_shell diagnoses $snippet_case counter failure and continues the login shell"
        fi
        ;;
    esac
  done
done

if zsh_path="$(command -v zsh)"; then
  zsh_snippet="$TMP_DIR/snippet_zsh/snippet"
  zsh_suite="$TMP_DIR/zsh_crash_journal"
  zsh_bin="$zsh_suite/bin"
  zsh_home="$zsh_suite/home"
  mkdir -p "$zsh_bin" "$zsh_home/.local/bin"
  cat >"$zsh_bin/tty" <<'EOF'
#!/bin/sh
echo /dev/tty1
EOF
  cat >"$zsh_bin/startx" <<'EOF'
#!/bin/sh
printf 'startx|%s\n' "$PATH" >>"$HOME/zsh.log"
EOF
  cat >"$zsh_bin/systemd-cat" <<'EOF'
#!/bin/sh
printf 'systemd-cat|%s\n' "$*" >>"$HOME/zsh.log"
if [ "${1:-}" = "-t" ]; then
  shift 2
fi
exec "$@"
EOF
  chmod +x "$zsh_bin/tty" "$zsh_bin/startx" "$zsh_bin/systemd-cat"

  run_zsh_tty1() {
    # $3: zsh code run before the snippet is sourced, as a user's earlier startup files would.
    local custom_state="${1:-}" run_path="${2:-$zsh_bin:/usr/bin:/bin}" pre_source="${3:-}"
    local err_file="$zsh_home/zsh.err"
    : >"$zsh_home/zsh.log"
    rm -f "$err_file" "$zsh_home/after-source"
    zsh_status=0
    if [[ -n "$custom_state" ]]; then
      # shellcheck disable=SC2016  # expand inside child zsh
      zsh_out="$(timeout 20 env -i HOME="$zsh_home" PATH="$run_path" TERM=dumb XDG_STATE_HOME="$custom_state" \
        "$zsh_path" -f -o interactive -o NO_UNSET -o NO_CLOBBER -o SH_WORD_SPLIT +m \
        -c 'exec 2>|"$HOME/zsh.err"; '"$pre_source"' source "$1"; print -r -- "after|${(j:,:)${(k)parameters[(I)_lightxdm_*]}}"' zsh "$zsh_snippet" </dev/null)" || zsh_status=$?
    else
      # shellcheck disable=SC2016  # expand inside child zsh
      zsh_out="$(timeout 20 env -i HOME="$zsh_home" PATH="$run_path" TERM=dumb \
        "$zsh_path" -f -o interactive -o NO_UNSET -o NO_CLOBBER -o SH_WORD_SPLIT +m \
        -c 'exec 2>|"$HOME/zsh.err"; '"$pre_source"' source "$1"; print -r -- "after|${(j:,:)${(k)parameters[(I)_lightxdm_*]}}"' zsh "$zsh_snippet" </dev/null)" || zsh_status=$?
    fi
    zsh_log="$(cat "$zsh_home/zsh.log")"
    zsh_err="$(cat "$err_file" 2>/dev/null || true)"
  }

  zsh_attempts="$zsh_home/.local/state/lightxdm/startx-attempts"
  mkdir -p "${zsh_attempts%/*}"
  printf -v zsh_now '%(%s)T' -1
  printf '%s\n' "$((zsh_now - 25))" "$((zsh_now - 10))" "$((zsh_now - 1))" >"$zsh_attempts"
  run_zsh_tty1
  if [[ $zsh_status -eq 0 && -z "$zsh_log" && -z "$zsh_err" ]] &&
    [[ -f "$zsh_home/.config/lightxdm/no-autostart" && ! -s "$zsh_attempts" ]] &&
    [[ "$zsh_out" == *"TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume."* ]] &&
    [[ "$zsh_out" == *$'\n'"after|" ]]; then
    pass "zsh TTY1 snippet pauses after three recent attempts, clears attempts, and unsets helpers"
  else
    fail "zsh TTY1 snippet pause on three recent attempts (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi

  # A user's redirection options must not change the crash guard's decision.
  for zsh_nullcmd_setup in 'setopt SH_NULLCMD;' 'NULLCMD=:;' 'setopt CSH_NULLCMD;'; do
    rm -f "$zsh_home/.config/lightxdm/no-autostart"
    printf -v zsh_now '%(%s)T' -1
    printf '%s\n' "$((zsh_now - 25))" "$((zsh_now - 10))" "$((zsh_now - 1))" >"$zsh_attempts"
    run_zsh_tty1 "" "" "$zsh_nullcmd_setup"
    if [[ $zsh_status -eq 0 && -z "$zsh_log" && -z "$zsh_err" ]] &&
      [[ -f "$zsh_home/.config/lightxdm/no-autostart" && ! -s "$zsh_attempts" ]] &&
      [[ "$zsh_out" == *"TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume."* ]]; then
      pass "zsh TTY1 snippet pauses after three recent attempts with '${zsh_nullcmd_setup%;}' set before it"
    else
      fail "zsh TTY1 snippet pause under '${zsh_nullcmd_setup%;}' (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
    fi
  done

  rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_attempts"
  zsh_rapid_ok=1
  for attempt_num in 1 2 3; do
    run_zsh_tty1
    zsh_lines=()
    if [[ -f "$zsh_attempts" ]]; then
      mapfile -t zsh_lines <"$zsh_attempts"
    fi
    if [[ $zsh_status -ne 0 || "$zsh_log" != "startx|"* || -n "$zsh_out" || -n "$zsh_err" ||
      -e "$zsh_home/.config/lightxdm/no-autostart" || ${#zsh_lines[@]} -ne $attempt_num ]]; then
      zsh_rapid_ok=0
    fi
  done
  run_zsh_tty1
  if [[ $zsh_rapid_ok -eq 1 && $zsh_status -eq 0 && -z "$zsh_log" && -z "$zsh_err" ]] &&
    [[ -f "$zsh_home/.config/lightxdm/no-autostart" && ! -s "$zsh_attempts" && "$zsh_out" == *$'\n'"after|" ]]; then
    pass "zsh TTY1 snippet launches startx three times then pauses on the fourth login"
  else
    fail "zsh TTY1 snippet four rapid logins (rapid_ok=$zsh_rapid_ok, status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi

  rm -f "$zsh_home/.config/lightxdm/no-autostart"
  printf -v zsh_now '%(%s)T' -1
  printf '%s\n' "abc" "99999999999999999999999999" "$((zsh_now - 60))" "$((zsh_now + 600))" "$((zsh_now - 4))" >"$zsh_attempts"
  run_zsh_tty1
  zsh_lines=()
  if [[ -f "$zsh_attempts" ]]; then
    mapfile -t zsh_lines <"$zsh_attempts"
  fi
  if [[ $zsh_status -eq 0 && "$zsh_log" == "startx|"* && -z "$zsh_out" && -z "$zsh_err" ]] &&
    [[ ! -e "$zsh_home/.config/lightxdm/no-autostart" && ${#zsh_lines[@]} -eq 2 ]]; then
    pass "zsh TTY1 snippet ignores corrupt, overflow, stale, and future attempt entries"
  else
    fail "zsh TTY1 snippet attempt pruning (status=$zsh_status, log=$zsh_log, count=${#zsh_lines[@]}, out=$zsh_out, err=$zsh_err)"
  fi

  zsh_xdg_state="$zsh_suite/xdg_state"
  mkdir -p "$zsh_xdg_state/lightxdm"
  rm -rf "$zsh_home/.local/state" "$zsh_home/.config/lightxdm/no-autostart"
  printf -v zsh_now '%(%s)T' -1
  printf '%s\n' "$((zsh_now - 5))" "$((zsh_now - 2))" "$((zsh_now - 1))" >"$zsh_xdg_state/lightxdm/startx-attempts"
  run_zsh_tty1 "$zsh_xdg_state"
  if [[ $zsh_status -eq 0 && -z "$zsh_log" && -z "$zsh_err" && -f "$zsh_home/.config/lightxdm/no-autostart" &&
    ! -s "$zsh_xdg_state/lightxdm/startx-attempts" && ! -e "$zsh_home/.local/state" ]]; then
    pass "zsh TTY1 snippet honors XDG_STATE_HOME under NO_CLOBBER/NO_UNSET/SH_WORD_SPLIT"
  else
    fail "zsh TTY1 snippet XDG_STATE_HOME (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi

  zsh_ro_state="$zsh_suite/ro_state"
  rm -f "$zsh_home/.config/lightxdm/no-autostart"
  mkdir -p "$zsh_ro_state/lightxdm"
  chmod 555 "$zsh_ro_state" "$zsh_ro_state/lightxdm"
  if [[ -w "$zsh_ro_state/lightxdm" ]]; then
    chmod 755 "$zsh_ro_state" "$zsh_ro_state/lightxdm"
    skip "zsh TTY1 snippet handles read-only state without a runtime directory (dir remains writable)"
  else
    run_zsh_tty1 "$zsh_ro_state"
    chmod 755 "$zsh_ro_state" "$zsh_ro_state/lightxdm"
    if [[ $zsh_status -eq 0 && -z "$zsh_log" && "$zsh_out" == "after|" && "$zsh_err" == *"could not record a launch attempt"* ]]; then
      pass "zsh TTY1 snippet returns to the shell when state is read-only and no runtime directory is available"
    else
      fail "zsh TTY1 snippet unwritable state directory (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
    fi
  fi

  mkdir -p "$zsh_home/.config/lightxdm"
  : >"$zsh_home/.config/lightxdm/session-journal"
  rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_attempts"
  run_zsh_tty1
  if [[ $zsh_status -eq 0 && "$zsh_log" == "systemd-cat|-t lightxdm startx"$'\n'"startx|"* &&
    -z "$zsh_out" && -z "$zsh_err" ]]; then
    pass "zsh TTY1 snippet wraps startx with systemd-cat when session-journal exists"
  else
    fail "zsh TTY1 snippet startx session-journal (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi

  cat >"$zsh_home/.wayland-session" <<'EOF'
#!/bin/sh
printf 'wayland-session|%s\n' "$PATH" >>"$HOME/zsh.log"
EOF
  chmod 755 "$zsh_home/.wayland-session"
  rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_attempts"
  run_zsh_tty1
  if [[ $zsh_status -eq 0 && "$zsh_log" == "systemd-cat|-t lightxdm $zsh_home/.wayland-session"$'\n'"wayland-session|"* &&
    -z "$zsh_out" && -z "$zsh_err" ]]; then
    pass "zsh TTY1 snippet wraps ~/.wayland-session with systemd-cat when session-journal exists"
  else
    fail "zsh TTY1 snippet wayland-session journal (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi

  zsh_nocat_bin="$zsh_suite/bin_nocat"
  mkdir -p "$zsh_nocat_bin"
  ln -sf "$zsh_bin/tty" "$zsh_bin/startx" "$zsh_nocat_bin/"
  for utility in mkdir stat flock mktemp mv; do
    ln -s "$(command -p -v "$utility")" "$zsh_nocat_bin/"
  done
  rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_attempts" "$zsh_home/.wayland-session"
  run_zsh_tty1 "" "$zsh_nocat_bin"
  rm -f "$zsh_home/.config/lightxdm/session-journal"
  if [[ $zsh_status -eq 0 && "$zsh_log" == "startx|"* && -z "$zsh_out" && -z "$zsh_err" ]]; then
    pass "zsh TTY1 snippet falls back cleanly when systemd-cat is missing"
  else
    fail "zsh TTY1 snippet systemd-cat fallback (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi
fi

fish_snippet_check="$TMP_DIR/fish_snippet_check"
bash "$REPO_ROOT/install.sh" --shell-snippet fish >"$fish_snippet_check"
if grep -Fq 'startx-attempts' "$fish_snippet_check" &&
  grep -Fq 'no-autostart' "$fish_snippet_check" &&
  grep -Fq 'session-journal' "$fish_snippet_check" &&
  grep -Fq 'systemd-cat -t lightxdm' "$fish_snippet_check" &&
  grep -Fq 'XDG_STATE_HOME' "$fish_snippet_check" &&
  grep -Fq 'set -l _lightxdm_launcher' "$fish_snippet_check" &&
  grep -Fq 'XDG_RUNTIME_DIR' "$fish_snippet_check"; then
  pass "fish TTY1 snippet includes crash-loop auto-pause and session-journal wiring"
else
  fail "fish TTY1 snippet crash-loop/session-journal contract"
fi
if fish_path="$(command -v fish)"; then
  if "$fish_path" --no-config -n "$fish_snippet_check"; then
    pass "fish TTY1 snippet passes fish -n syntax check"
  else
    fail "fish TTY1 snippet passes fish -n syntax check"
  fi
else
  skip "fish TTY1 snippet live crash-loop/session-journal execution (fish missing)"
fi

for summary_shell in bash zsh fish; do
  summary_stub_dir="$TMP_DIR/getent_$summary_shell"
  for summary_dm in 0 1; do
    summary_output="$(USER=testuser STUB_DM_DISABLED="$summary_dm" run_main_with_stubs "$summary_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
    summary_output_lower="$(LC_ALL=C; printf '%s' "${summary_output,,}")"
    if [[ $summary_dm -eq 1 ]]; then
      if [[ "$summary_output_lower" == *"reboot to test (the disabled display manager keeps running until then, so logging out returns to it)"* &&
        "$summary_output" != *"log out to test"* ]]; then
        pass "main requires reboot after disabling a display manager ($summary_shell)"
      else
        fail "main reboot guidance after disabling a display manager ($summary_shell): $summary_output"
      fi
    elif [[ "$summary_output_lower" == *"reboot or log out to test"* ]]; then
      pass "main retains logout guidance without a disabled display manager ($summary_shell)"
    else
      fail "main logout guidance without a disabled display manager ($summary_shell): $summary_output"
    fi
  done
done

# Read all of locale -a first: under pipefail, grep -q exiting on an early match would turn
# locale's SIGPIPE into a false "not installed".
tr_locale_available() {
  grep -qi '^tr_TR\.utf-\?8$' <<<"$(locale -a 2>/dev/null)"
}
# The stub prints 220 KB after the match, more than two 64 KiB pipe buffers, so a pipe-fed grep -q
# leaves it names to write even when grep starts reading late.
tr_locale_bin="$TMP_DIR/tr_locale_bin"
mkdir -p "$tr_locale_bin"
cat >"$tr_locale_bin/locale" <<'EOF'
#!/usr/bin/env bash
echo tr_TR.utf8
for ((i = 0; i < 20000; i++)); do echo xx_XX.utf8; done
EOF
chmod +x "$tr_locale_bin/locale"
if PATH="$tr_locale_bin:$PATH" tr_locale_available; then
  pass "the tr_TR locale guard finds tr_TR.utf8 ahead of 220 KB of other locale -a names"
else
  fail "the tr_TR locale guard missed tr_TR.utf8 ahead of 220 KB of other locale -a names"
fi

if tr_locale_available; then
  tr_case_input="REBOOT TO TEST (THE DISABLED DISPLAY MANAGER KEEPS RUNNING UNTIL THEN, SO LOGGING OUT RETURNS TO IT) / I3"
  tr_case_expected="reboot to test (the disabled display manager keeps running until then, so logging out returns to it) / i3"
  tr_case_scoped="$(export LC_ALL=tr_TR.UTF-8; (LC_ALL=C; printf '%s' "${tr_case_input,,}"))"
  tr_case_helper="$(export LC_ALL=tr_TR.UTF-8; lowercase_ascii "$tr_case_input")"
  if [[ "$tr_case_scoped" == "$tr_case_expected" &&
    "$tr_case_helper" == "$tr_case_expected" ]]; then
    pass "LC_ALL=C guards lowercase parameter expansion against Turkish-locale I folding"
  else
    fail "Turkish-locale case folding guard (scoped=$tr_case_scoped, helper=$tr_case_helper)"
  fi
else
  skip "Turkish-locale case folding guard (tr_TR.UTF-8 locale not installed)"
fi

# gnome-keyring serves many desktops: an unknown desktop gets --de gnome only when GNOME's session-type conf exists.
prh_dir="$TMP_DIR/pam_restore_hint"
mkdir -p "$prh_dir"
: >"$prh_dir/gnome-session-type.conf"
# shellcheck disable=SC2016  # the bash -c bodies expand in the child shell
prh_none="$(env GNOME_SESSION_TYPE_DEST="$prh_dir/missing.conf" bash -c 'source "$1/install.sh"; pam_restore_hint "" gnome' _ "$REPO_ROOT")"
# shellcheck disable=SC2016
prh_gnome="$(env GNOME_SESSION_TYPE_DEST="$prh_dir/gnome-session-type.conf" bash -c 'source "$1/install.sh"; pam_restore_hint "" gnome' _ "$REPO_ROOT")"
# shellcheck disable=SC2016
prh_gnome_nk="$(env GNOME_SESSION_TYPE_DEST="$prh_dir/gnome-session-type.conf" bash -c 'source "$1/install.sh"; pam_restore_hint "" ""' _ "$REPO_ROOT")"
if [[ "$prh_none" == "--pam-only --de <id>" && "$prh_gnome" == "--pam-only --de gnome" &&
  "$prh_gnome_nk" == "--pam-only --de gnome --no-keyring" ]]; then
  pass "pam_restore_hint picks --de gnome for an unknown desktop only with GNOME's session-type conf"
else
  fail "pam_restore_hint unknown desktop (none=$prh_none, gnome=$prh_gnome, gnome-no-keyring=$prh_gnome_nk)"
fi

# sudo -u alice leaves the invoker in SUDO_USER; only a root run under sudo acts on SUDO_USER.
# shellcheck disable=SC2016  # the bash -c bodies expand in the child shell
if [[ $EUID -eq 0 ]]; then
  skip "desktop_user ignores SUDO_USER when not root (suite runs as root)"
elif [[ "$(STUB_ID_USER=alice SUDO_USER=bob USER=bob desktop_user)" == alice &&
  "$(env -u SUDO_USER STUB_ID_USER=alice USER=bob bash -c 'source "$1/install.sh"; desktop_user' _ "$REPO_ROOT")" == alice ]]; then
  pass "desktop_user resolves the effective account with either USER or SUDO_USER naming another user"
  if [[ "$(SUDO_USER=bob USER=alice bash -c 'source "$1/uninstall.sh"; autologin_hint_user' _ "$REPO_ROOT")" == alice &&
    "$(USER=root bash -c 'source "$1/uninstall.sh"; autologin_hint_user' _ "$REPO_ROOT")" == "<user>" ]]; then
    pass "uninstall.sh autologin hint names the effective user, never root"
  else
    fail "uninstall.sh autologin hint user as a non-root caller"
  fi
else
  fail "desktop_user with SUDO_USER as a non-root caller: $(STUB_ID_USER=alice SUDO_USER=bob USER=bob desktop_user)"
fi

paused_home="$TMP_DIR/paused_home"
mkdir -p "$paused_home/.config/lightxdm"
: >"$paused_home/.config/lightxdm/no-autostart"
set +e
out_paused="$(HOME="$paused_home" USER=testuser run_main_with_stubs "$bash_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_paused=$?
out_paused_dm="$(HOME="$paused_home" USER=testuser STUB_DM_DISABLED=1 run_main_with_stubs "$bash_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)"
status_paused_dm=$?
set -e
if [[ $status_paused -eq 0 && "$out_paused" == *"auto-start on TTY1 stays paused"* &&
  "$out_paused" == *"rm ~/.config/lightxdm/no-autostart"*"then reboot or log out to test"* &&
  "$out_paused" != *"will auto-start on TTY1"* &&
  $status_paused_dm -eq 0 && "$out_paused_dm" == *"auto-start on TTY1 stays paused"* &&
  "$out_paused_dm" == *"rm ~/.config/lightxdm/no-autostart"*"then reboot to test"* &&
  -e "$paused_home/.config/lightxdm/no-autostart" ]]; then
  pass "main reports paused auto-start and keeps the no-autostart marker"
else
  fail "main with no-autostart marker (status=$status_paused, output=$out_paused | disabled DM status=$status_paused_dm, output=$out_paused_dm)"
fi
# ...and for a marker rm cannot delete it names the remedy --doctor gives: a directory is moved aside (quoted for the
# space in the home), and a read-only ~/.config/lightxdm gets its permission fix first (root can write it)
paused_odd_home="$TMP_DIR/paused odd home"
paused_odd_marker="$paused_odd_home/.config/lightxdm/no-autostart"
paused_odd_report=""
for paused_odd_case in dir read-only; do
  [[ $paused_odd_case == dir || $EUID -ne 0 ]] || continue
  rm -rf "$paused_odd_home"
  mkdir -p "${paused_odd_marker%/*}"
  if [[ $paused_odd_case == dir ]]; then
    mkdir "$paused_odd_marker"
    printf -v paused_odd_want "Run 'mv -- %q %q' to start i3" "$paused_odd_marker" "$paused_odd_marker.lightxdm-moved"
  else
    : >"$paused_odd_marker"
    chmod 555 "${paused_odd_marker%/*}"
    printf -v paused_odd_want "First fix permissions on %s (chmod u+rwx -- %q), then run 'rm ~/.config/lightxdm/no-autostart' to start i3" \
      "${paused_odd_marker%/*}" "${paused_odd_marker%/*}"
  fi
  paused_odd_rc=0
  paused_odd_out="$(HOME="$paused_odd_home" USER=testuser run_main_with_stubs "$bash_stub_dir:$sudo_pw_dir" --no-packages --de i3 2>&1)" || paused_odd_rc=$?
  chmod 755 "${paused_odd_marker%/*}"
  if [[ $paused_odd_rc -ne 0 || "$paused_odd_out" != *"$paused_odd_want"* || ! -e "$paused_odd_marker" ]]; then
    paused_odd_report+=" [$paused_odd_case rc=$paused_odd_rc out=$paused_odd_out]"
  fi
done
rm -rf "$paused_odd_home"
if [[ -z "$paused_odd_report" ]]; then
  pass "main's paused summary moves a directory marker aside and fixes a read-only ~/.config/lightxdm first"
else
  fail "main's paused summary for a marker rm cannot delete:$paused_odd_report"
fi

# A PAM line that existed before install survives uninstall
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh keeps a PAM line that existed before install (unshare -r unavailable)"
else
  pre_dir="$TMP_DIR/pam_pre"
  mkdir -p "$pre_dir/home"
  rm -f "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  printf '%s\n' "$PAM_KWALLET_AUTH" >>"$LOGIN_FILE"
  configure_pam plasma 2>/dev/null
  set +e
  output="$(env OVERRIDE_DIR="$pre_dir/getty.d" POLKIT_RULE="$pre_dir/p" DM_STATE_FILE="$pre_dir/s" TARGET_HOME="$pre_dir/home" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 ]] && grep -qx 'auth       optional   pam_kwallet5.so' "$LOGIN_FILE" &&
    ! grep -q 'force_run' "$LOGIN_FILE"; then
    pass "uninstall.sh keeps a PAM line that existed before install"
  else
    fail "uninstall.sh pre-existing PAM line (status=$status, output=$output, content=$(cat "$LOGIN_FILE"))"
  fi
fi

# Case 49: foreign getty override.conf survives enable-autologin.sh (--disable) and uninstall.sh, while legacy lightXDM override.conf is cleaned up
if [[ $can_unshare -eq 0 ]]; then
  skip "foreign override.conf preservation and legacy override.conf cleanup (unshare -r unavailable)"
else
  dropin_test_dir="$TMP_DIR/dropin_isolation"
  mkdir -p "$dropin_test_dir/home" "$dropin_test_dir/getty.d"
  foreign_override="$dropin_test_dir/getty.d/override.conf"
  dedicated_dropin="$dropin_test_dir/getty.d/lightxdm-autologin.conf"
  cat >"$foreign_override" <<'EOF'
[Service]
TTYVTDisallocate=no
EOF
  foreign_hash="$(sha256sum < "$foreign_override")"

  set +e
  out_en="$(env OVERRIDE_DIR="$dropin_test_dir/getty.d" LOGIN_FILE="$dropin_test_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" 2>&1)"
  st_en=$?
  set -e
  en_foreign_ok=0
  if [[ $st_en -eq 0 && -f "$dedicated_dropin" && -f "$foreign_override" && "$(sha256sum < "$foreign_override")" == "$foreign_hash" ]]; then
    en_foreign_ok=1
  fi

  set +e
  out_dis="$(env OVERRIDE_DIR="$dropin_test_dir/getty.d" LOGIN_FILE="$dropin_test_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable 2>&1)"
  st_dis=$?
  set -e
  if [[ $en_foreign_ok -eq 1 && $st_dis -eq 0 && ! -e "$dedicated_dropin" && -f "$foreign_override" && "$(sha256sum < "$foreign_override")" == "$foreign_hash" ]]; then
    pass "enable-autologin.sh creates and removes lightxdm-autologin.conf without touching foreign override.conf"
  else
    fail "enable-autologin.sh foreign override.conf preservation (en=$st_en:$out_en | dis=$st_dis:$out_dis)"
  fi

  : >"$STUB_LOG"
  set +e
  out_u_foreign="$(env OVERRIDE_DIR="$dropin_test_dir/getty.d" POLKIT_RULE="$dropin_test_dir/polkit" LOGIN_FILE="$dropin_test_dir/login" DM_STATE_FILE="$dropin_test_dir/dm" TARGET_HOME="$dropin_test_dir/home" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_u_foreign=$?
  set -e
  log_u_foreign="$(cat "$STUB_LOG")"

  # Also test when lightxdm-autologin.conf and a customized/near-match override.conf both exist
  cat >"$foreign_override" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin customuser --noclear %I $TERM
TTYVTDisallocate=no
EOF
  mixed_hash="$(sha256sum < "$foreign_override")"
  env OVERRIDE_DIR="$dropin_test_dir/getty.d" LOGIN_FILE="$dropin_test_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" >/dev/null 2>&1
  : >"$STUB_LOG"
  set +e
  out_u_both="$(env OVERRIDE_DIR="$dropin_test_dir/getty.d" POLKIT_RULE="$dropin_test_dir/polkit" LOGIN_FILE="$dropin_test_dir/login" DM_STATE_FILE="$dropin_test_dir/dm" TARGET_HOME="$dropin_test_dir/home" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_u_both=$?
  set -e
  log_u_both="$(cat "$STUB_LOG")"

  if [[ $st_u_foreign -eq 0 && -f "$foreign_override" && "$out_u_foreign" == *"$foreign_override"* && -z "$log_u_foreign" ]] &&
    [[ $st_u_both -eq 0 && ! -e "$dedicated_dropin" && -f "$foreign_override" && "$(sha256sum < "$foreign_override")" == "$mixed_hash" ]] &&
    [[ "$out_u_both" == *"$foreign_override"* && "$log_u_both" == *"systemctl daemon-reload"* ]]; then
    pass "uninstall.sh keeps foreign override.conf (with message) while removing lightxdm-autologin.conf"
  else
    fail "uninstall.sh foreign override.conf survival (s1=$st_u_foreign:$out_u_foreign [$log_u_foreign] | s2=$st_u_both:$out_u_both [$log_u_both])"
  fi

  cat >"$foreign_override" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin legacyuser --noclear %I $TERM
EOF
  : >"$STUB_LOG"
  set +e
  out_u_legacy="$(env OVERRIDE_DIR="$dropin_test_dir/getty.d" POLKIT_RULE="$dropin_test_dir/polkit" LOGIN_FILE="$dropin_test_dir/login" DM_STATE_FILE="$dropin_test_dir/dm" TARGET_HOME="$dropin_test_dir/home" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_u_legacy=$?
  set -e
  log_u_legacy="$(cat "$STUB_LOG")"
  if [[ $st_u_legacy -eq 0 && ! -e "$foreign_override" && "$log_u_legacy" == *"systemctl daemon-reload"* ]]; then
    pass "uninstall.sh removes legacy lightXDM-written override.conf"
  else
    fail "uninstall.sh legacy override.conf cleanup (status=$st_u_legacy, output=$out_u_legacy, log=$log_u_legacy)"
  fi
fi

# Case 50: uninstall restores a foreign Polkit rule from .lightxdm.bak and saves edits
polkit_test_dir="$TMP_DIR/polkit_uninstall"
mkdir -p "$polkit_test_dir/home"
rm -f "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent" "${POLKIT_RULE_DEST}.lightxdm-edited"*
printf '// administrator rule\n' >"${POLKIT_RULE_DEST}.lightxdm.bak"
polkit_original_hash="$(sha256sum < "${POLKIT_RULE_DEST}.lightxdm.bak")"
printf '// later administrator edit\n' >"${POLKIT_RULE_DEST}.lightxdm-edited"
polkit_edit_hash="$(sha256sum < "${POLKIT_RULE_DEST}.lightxdm-edited")"
printf '// second administrator edit\n' >"${POLKIT_RULE_DEST}.lightxdm-edited.1"
polkit_second_edit_hash="$(sha256sum < "${POLKIT_RULE_DEST}.lightxdm-edited.1")"
cp "$POLKIT_RULE_SRC" "$POLKIT_RULE_DEST"
printf '// administrator edit before uninstall\n' >>"$POLKIT_RULE_DEST"
polkit_uninstall_edit_hash="$(sha256sum < "$POLKIT_RULE_DEST")"
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh restores the original Polkit rule (unshare -r unavailable)"
else
  for polkit_run in 1 2; do
    set +e
    output="$(env TARGET_HOME="$polkit_test_dir/home" LOGIN_FILE="$polkit_test_dir/login" OVERRIDE_DIR="$polkit_test_dir/getty.d" DM_STATE_FILE="$polkit_test_dir/state" POLKIT_RULE="$POLKIT_RULE_DEST" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    if [[ $status -eq 0 && -f "$POLKIT_RULE_DEST" && ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" ]] &&
      [[ "$(sha256sum < "$POLKIT_RULE_DEST")" == "$polkit_original_hash" ]] &&
      [[ "$(sha256sum < "${POLKIT_RULE_DEST}.lightxdm-edited")" == "$polkit_edit_hash" ]] &&
      [[ "$(sha256sum < "${POLKIT_RULE_DEST}.lightxdm-edited.1")" == "$polkit_second_edit_hash" ]] &&
      [[ -f "${POLKIT_RULE_DEST}.lightxdm-edited.2" && "$(sha256sum < "${POLKIT_RULE_DEST}.lightxdm-edited.2")" == "$polkit_uninstall_edit_hash" ]] &&
      [[ ! -e "${POLKIT_RULE_DEST}.lightxdm-edited.3" ]] &&
      [[ $polkit_run -eq 1 || "$output" == *"Keeping $POLKIT_RULE_DEST"* ]]; then
      pass "uninstall.sh preserves edits and keeps the original Polkit rule after run $polkit_run"
    else
      fail "uninstall.sh Polkit restore (run=$polkit_run, status=$status, output=$output)"
    fi
  done
fi

# Case 51: without a prior Polkit rule, uninstall removes the unmodified rule and absent marker
rm -f "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent" "${POLKIT_RULE_DEST}.lightxdm-edited"*
cp "$POLKIT_RULE_SRC" "$POLKIT_RULE_DEST"
: >"${POLKIT_RULE_DEST}.lightxdm.absent"
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes Polkit rule without a prior rule (unshare -r unavailable)"
else
  set +e
  output="$(env TARGET_HOME="$polkit_test_dir/home" LOGIN_FILE="$polkit_test_dir/login" OVERRIDE_DIR="$polkit_test_dir/getty.d" DM_STATE_FILE="$polkit_test_dir/state" POLKIT_RULE="$POLKIT_RULE_DEST" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$POLKIT_RULE_DEST" && ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" && ! -e "${POLKIT_RULE_DEST}.lightxdm.absent" ]]; then
    pass "uninstall.sh removes Polkit rule without a prior rule"
  else
    fail "uninstall.sh fresh Polkit removal (status=$status, output=$output)"
  fi
fi

# Case 51b: a foreign Polkit symlink in .lightxdm.bak survives uninstall and a repeated uninstall
rm -f "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent" "${POLKIT_RULE_DEST}.lightxdm-edited"*
printf '// administrator symlink rule\n' >"$polkit_test_dir/original.rules"
polkit_link_hash="$(sha256sum < "$polkit_test_dir/original.rules")"
ln -s "$polkit_test_dir/original.rules" "${POLKIT_RULE_DEST}.lightxdm.bak"
cp "$POLKIT_RULE_SRC" "$POLKIT_RULE_DEST"
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh restores a foreign Polkit symlink (unshare -r unavailable)"
else
  for polkit_run in 1 2; do
    set +e
    output="$(env TARGET_HOME="$polkit_test_dir/home" LOGIN_FILE="$polkit_test_dir/login" OVERRIDE_DIR="$polkit_test_dir/getty.d" DM_STATE_FILE="$polkit_test_dir/state" POLKIT_RULE="$POLKIT_RULE_DEST" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    if [[ $status -eq 0 && -L "$POLKIT_RULE_DEST" && ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" && ! -L "${POLKIT_RULE_DEST}.lightxdm.bak" ]] &&
      [[ "$(readlink "$POLKIT_RULE_DEST")" == "$polkit_test_dir/original.rules" ]] &&
      [[ "$(sha256sum < "$POLKIT_RULE_DEST")" == "$polkit_link_hash" ]]; then
      pass "uninstall.sh keeps the original Polkit symlink after run $polkit_run"
    else
      fail "uninstall.sh Polkit symlink restore (run=$polkit_run, status=$status, output=$output)"
    fi
  done
fi

# Case 51c: template-identical and dangling Polkit symlinks in .lightxdm.bak round-trip with later symlink edits
for polkit_link_target in "$POLKIT_RULE_SRC" "$polkit_test_dir/missing.rules"; do
  rm -f "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent" "${POLKIT_RULE_DEST}.lightxdm-edited" "${POLKIT_RULE_DEST}.lightxdm-edited.1" "${POLKIT_RULE_DEST}.lightxdm-edited.2"
  ln -s "$polkit_link_target" "${POLKIT_RULE_DEST}.lightxdm.bak"
  ln -s "$polkit_test_dir/reinstall-missing.rules" "${POLKIT_RULE_DEST}.lightxdm-edited"
  if [[ $can_unshare -eq 0 ]]; then
    skip "uninstall.sh restores Polkit symlink ($polkit_link_target; unshare -r unavailable)"
  else
    ln -s "$POLKIT_RULE_SRC" "$POLKIT_RULE_DEST"
    for polkit_run in 1 2; do
      set +e
      output="$(env TARGET_HOME="$polkit_test_dir/home" LOGIN_FILE="$polkit_test_dir/login" OVERRIDE_DIR="$polkit_test_dir/getty.d" DM_STATE_FILE="$polkit_test_dir/state" POLKIT_RULE="$POLKIT_RULE_DEST" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
      status=$?
      set -e
      if [[ $status -eq 0 && -L "$POLKIT_RULE_DEST" && "$(readlink "$POLKIT_RULE_DEST")" == "$polkit_link_target" ]] &&
        [[ ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" && ! -L "${POLKIT_RULE_DEST}.lightxdm.bak" ]] &&
        [[ -L "${POLKIT_RULE_DEST}.lightxdm-edited" && "$(readlink "${POLKIT_RULE_DEST}.lightxdm-edited")" == "$polkit_test_dir/reinstall-missing.rules" ]] &&
        [[ -L "${POLKIT_RULE_DEST}.lightxdm-edited.1" && "$(readlink "${POLKIT_RULE_DEST}.lightxdm-edited.1")" == "$POLKIT_RULE_SRC" ]] &&
        [[ ! -e "${POLKIT_RULE_DEST}.lightxdm-edited.2" && ! -L "${POLKIT_RULE_DEST}.lightxdm-edited.2" ]]; then
        pass "uninstall.sh preserves edited and original Polkit symlinks after run $polkit_run ($polkit_link_target)"
      else
        fail "uninstall.sh Polkit symlink round-trip (target=$polkit_link_target, run=$polkit_run, status=$status, output=$output)"
      fi
    done
  fi
done

# Case 51d: a fresh Polkit rule edited before uninstall or saved on an older reinstall is saved and removed
for polkit_reinstall in 0 1; do
  rm -f "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent" "${POLKIT_RULE_DEST}.lightxdm-edited" "${POLKIT_RULE_DEST}.lightxdm-edited.1" "${POLKIT_RULE_DEST}.lightxdm-edited.2"
  cp "$POLKIT_RULE_SRC" "$POLKIT_RULE_DEST"
  : >"${POLKIT_RULE_DEST}.lightxdm.absent"
  printf '// fresh install user edit\n' >>"$POLKIT_RULE_DEST"
  polkit_fresh_edit_hash="$(sha256sum < "$POLKIT_RULE_DEST")"
  if [[ $polkit_reinstall -eq 1 ]]; then
    cp "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm-edited"
    cp "$POLKIT_RULE_SRC" "$POLKIT_RULE_DEST"
  fi

  if [[ $EUID -eq 0 ]]; then
    polkit_uninstall_runner=(bash)
  elif [[ $can_unshare -eq 1 ]]; then
    polkit_uninstall_runner=(unshare -r bash)
  else
    skip "uninstall.sh saves fresh Polkit edits (reinstall=$polkit_reinstall; unshare -r unavailable)"
    continue
  fi
  set +e
  output="$(env TARGET_HOME="$polkit_test_dir/home" LOGIN_FILE="$polkit_test_dir/login" OVERRIDE_DIR="$polkit_test_dir/getty.d" DM_STATE_FILE="$polkit_test_dir/state" POLKIT_RULE="$POLKIT_RULE_DEST" "${polkit_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$POLKIT_RULE_DEST" && ! -L "$POLKIT_RULE_DEST" ]] &&
    [[ ! -e "${POLKIT_RULE_DEST}.lightxdm.absent" && ! -L "${POLKIT_RULE_DEST}.lightxdm.absent" ]] &&
    [[ ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" && ! -L "${POLKIT_RULE_DEST}.lightxdm.bak" ]] &&
    [[ -f "${POLKIT_RULE_DEST}.lightxdm-edited" && ! -e "${POLKIT_RULE_DEST}.lightxdm-edited.1" ]] &&
    [[ "$(sha256sum < "${POLKIT_RULE_DEST}.lightxdm-edited")" == "$polkit_fresh_edit_hash" ]]; then
    pass "uninstall.sh removes the fresh Polkit rule and saves edits (reinstall=$polkit_reinstall)"
  else
    fail "uninstall.sh fresh Polkit edits (reinstall=$polkit_reinstall, status=$status, output=$output)"
  fi
done

# Case 52: gpg-agent helper edits survive reinstall and uninstall without overwriting saved copies
gpg_reinstall_home="$TMP_DIR/home_gpg_reinstall"
mkdir -p "$gpg_reinstall_home"
echo "# pre-existing gnome helper" >"$gpg_reinstall_home/.gpg-agent-gnome"
(
  export HOME="$gpg_reinstall_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma" 2>/dev/null
  copy_dotfiles "plasma" 2>/dev/null
  copy_dotfiles "gnome" 2>/dev/null
  copy_dotfiles "gnome" 2>/dev/null
)
unmodified_kwallet_clean=0
if [[ ! -e "$gpg_reinstall_home/.gpg-agent-kwallet.lightxdm.bak" && ! -e "$gpg_reinstall_home/.gpg-agent-kwallet.lightxdm-edited" ]]; then
  unmodified_kwallet_clean=1
fi
echo "# kwallet edit 1" >>"$gpg_reinstall_home/.gpg-agent-kwallet"
echo "# gnome edit 1" >>"$gpg_reinstall_home/.gpg-agent-gnome"
expected_kw_edit1="$(cat "$gpg_reinstall_home/.gpg-agent-kwallet")"
expected_gn_edit1="$(cat "$gpg_reinstall_home/.gpg-agent-gnome")"
(
  export HOME="$gpg_reinstall_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma" 2>/dev/null
  copy_dotfiles "gnome" 2>/dev/null
)
echo "# kwallet edit 2" >"$gpg_reinstall_home/.gpg-agent-kwallet"
echo "# gnome edit 2" >"$gpg_reinstall_home/.gpg-agent-gnome"
(
  export HOME="$gpg_reinstall_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma" 2>/dev/null
  copy_dotfiles "gnome" 2>/dev/null
)
if [[ $unmodified_kwallet_clean -eq 1 ]] &&
  [[ ! -e "$gpg_reinstall_home/.gpg-agent-kwallet.lightxdm.bak" && -f "$gpg_reinstall_home/.gpg-agent-kwallet.lightxdm.absent" ]] &&
  [[ -f "$gpg_reinstall_home/.gpg-agent-kwallet.lightxdm-edited" && "$(cat "$gpg_reinstall_home/.gpg-agent-kwallet.lightxdm-edited")" == "$expected_kw_edit1" ]] &&
  [[ -f "$gpg_reinstall_home/.gpg-agent-kwallet.lightxdm-edited.1" && "$(cat "$gpg_reinstall_home/.gpg-agent-kwallet.lightxdm-edited.1")" == "# kwallet edit 2" ]] &&
  [[ -f "$gpg_reinstall_home/.gpg-agent-gnome.lightxdm.bak" && "$(cat "$gpg_reinstall_home/.gpg-agent-gnome.lightxdm.bak")" == "# pre-existing gnome helper" ]] &&
  [[ -f "$gpg_reinstall_home/.gpg-agent-gnome.lightxdm-edited" && "$(cat "$gpg_reinstall_home/.gpg-agent-gnome.lightxdm-edited")" == "$expected_gn_edit1" ]] &&
  [[ -f "$gpg_reinstall_home/.gpg-agent-gnome.lightxdm-edited.1" && "$(cat "$gpg_reinstall_home/.gpg-agent-gnome.lightxdm-edited.1")" == "# gnome edit 2" ]] &&
  [[ "$(sha256sum < "$REPO_ROOT/dotfiles/.gpg-agent-gnome")" == "$(sha256sum < "$gpg_reinstall_home/.gpg-agent-kwallet")" ]] &&
  [[ "$(sha256sum < "$REPO_ROOT/dotfiles/.gpg-agent-gnome")" == "$(sha256sum < "$gpg_reinstall_home/.gpg-agent-gnome")" ]]; then
  pass "copy_dotfiles preserves edited gpg-agent helpers across reinstalls without overwriting backups or prior edits"
else
  fail "copy_dotfiles edited gpg-agent helper preservation"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh preserves edited gpg-agent helpers and restores .lightxdm.bak (unshare -r unavailable)"
else
  gpg_uninstall_dir="$TMP_DIR/gpg_uninstall"
  gpg_u_home="$gpg_uninstall_dir/home_edited"
  gpg_bak_home="$gpg_uninstall_dir/home_bak"
  mkdir -p "$gpg_u_home" "$gpg_bak_home"

  (
    export HOME="$gpg_u_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "plasma" 2>/dev/null
  )
  cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$gpg_u_home/.gpg-agent-gnome"
  echo "# gnome uninstall edit 1" >>"$gpg_u_home/.gpg-agent-gnome"
  expected_u_gn1="$(cat "$gpg_u_home/.gpg-agent-gnome")"
  set +e
  out_gpg_u1="$(env TARGET_HOME="$gpg_u_home" LOGIN_FILE="$gpg_uninstall_dir/login" OVERRIDE_DIR="$gpg_uninstall_dir/getty.d" DM_STATE_FILE="$gpg_uninstall_dir/state" POLKIT_RULE="$gpg_uninstall_dir/polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_gpg_u1=$?
  set -e
  if [[ $st_gpg_u1 -eq 0 && -f "$gpg_u_home/.gpg-agent-gnome" ]] &&
    [[ "$(cat "$gpg_u_home/.gpg-agent-gnome")" == "$expected_u_gn1" ]] &&
    [[ ! -e "$gpg_u_home/.gpg-agent-gnome.lightxdm-edited" ]] &&
    [[ "$out_gpg_u1" == *"Keeping $gpg_u_home/.gpg-agent-gnome"* ]]; then
    pass "uninstall.sh keeps an edited helper without a backup in place"
  else
    fail "uninstall.sh helper without backup (status=$st_gpg_u1, output=$out_gpg_u1)"
  fi

  (
    export HOME="$gpg_u_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "gnome" 2>/dev/null
  )
  echo "# gnome uninstall edit 2" >"$gpg_u_home/.gpg-agent-gnome"
  set +e
  out_gpg_u2="$(env TARGET_HOME="$gpg_u_home" LOGIN_FILE="$gpg_uninstall_dir/login" OVERRIDE_DIR="$gpg_uninstall_dir/getty.d" DM_STATE_FILE="$gpg_uninstall_dir/state" POLKIT_RULE="$gpg_uninstall_dir/polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_gpg_u2=$?
  set -e

  echo "# orig kwallet helper" >"$gpg_bak_home/.gpg-agent-kwallet"
  echo "# orig gnome helper" >"$gpg_bak_home/.gpg-agent-gnome"
  (
    export HOME="$gpg_bak_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "plasma" 2>/dev/null
    copy_dotfiles "gnome" 2>/dev/null
  )
  echo "# post-install kwallet edit" >"$gpg_bak_home/.gpg-agent-kwallet"
  set +e
  out_gpg_bak="$(env TARGET_HOME="$gpg_bak_home" LOGIN_FILE="$gpg_uninstall_dir/login" OVERRIDE_DIR="$gpg_uninstall_dir/getty.d" DM_STATE_FILE="$gpg_uninstall_dir/state" POLKIT_RULE="$gpg_uninstall_dir/polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_gpg_bak=$?
  out_gpg_bak_twice="$(env TARGET_HOME="$gpg_bak_home" LOGIN_FILE="$gpg_uninstall_dir/login" OVERRIDE_DIR="$gpg_uninstall_dir/getty.d" DM_STATE_FILE="$gpg_uninstall_dir/state" POLKIT_RULE="$gpg_uninstall_dir/polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_gpg_bak_twice=$?
  set -e

  if [[ $st_gpg_u1 -eq 0 && $st_gpg_u2 -eq 0 && $st_gpg_bak -eq 0 && $st_gpg_bak_twice -eq 0 ]] &&
    [[ ! -e "$gpg_u_home/.gpg-agent-kwallet" && ! -e "$gpg_u_home/.gpg-agent-kwallet.lightxdm-edited" ]] &&
    [[ -f "$gpg_u_home/.gpg-agent-gnome" && "$(cat "$gpg_u_home/.gpg-agent-gnome")" == "$expected_u_gn1" ]] &&
    [[ -f "$gpg_u_home/.gpg-agent-gnome.lightxdm-edited" && "$(cat "$gpg_u_home/.gpg-agent-gnome.lightxdm-edited")" == "# gnome uninstall edit 2" ]] &&
    [[ ! -e "$gpg_u_home/.gpg-agent-gnome.lightxdm-edited.1" ]] &&
    [[ "$out_gpg_u2" == *"$gpg_u_home/.gpg-agent-gnome.lightxdm-edited"* ]] &&
    [[ "$(cat "$gpg_bak_home/.gpg-agent-kwallet")" == "# orig kwallet helper" ]] &&
    [[ "$(cat "$gpg_bak_home/.gpg-agent-gnome")" == "# orig gnome helper" ]] &&
    [[ ! -e "$gpg_bak_home/.gpg-agent-kwallet.lightxdm.bak" && ! -e "$gpg_bak_home/.gpg-agent-gnome.lightxdm.bak" ]] &&
    [[ -f "$gpg_bak_home/.gpg-agent-kwallet.lightxdm-edited" && "$(cat "$gpg_bak_home/.gpg-agent-kwallet.lightxdm-edited")" == "# post-install kwallet edit" ]] &&
    [[ ! -e "$gpg_bak_home/.gpg-agent-kwallet.lightxdm-edited.1" ]] &&
    [[ ! -e "$gpg_bak_home/.gpg-agent-gnome.lightxdm-edited" ]] &&
    [[ "$out_gpg_bak" == *"$gpg_bak_home/.gpg-agent-kwallet.lightxdm-edited"* ]] &&
    [[ "$out_gpg_bak_twice" == *"Keeping $gpg_bak_home/.gpg-agent-kwallet"* && "$out_gpg_bak_twice" == *"Keeping $gpg_bak_home/.gpg-agent-gnome"* ]]; then
    pass "uninstall.sh saves helper edits before restoring backups and keeps restored helpers after two runs"
  else
    fail "uninstall.sh edited gpg-agent helper preservation (u1=$st_gpg_u1:$out_gpg_u1 | u2=$st_gpg_u2:$out_gpg_u2 | bak=$st_gpg_bak:$out_gpg_bak | twice=$st_gpg_bak_twice:$out_gpg_bak_twice)"
  fi
fi

# Case 52b: the gpg-agent autostart entry installs on every desktop, reinstalls cleanly, and uninstall removes or saves it
gpg_tty_entry=".config/autostart/lightxdm-gpg-agent-tty.desktop"
gpg_tty_dir="$TMP_DIR/gpg_tty_entry"
for gpg_tty_de in xfce plasma; do
  gpg_tty_home="$gpg_tty_dir/home_$gpg_tty_de"
  mkdir -p "$gpg_tty_home"
  (
    export HOME="$gpg_tty_home"
    export USER="${USER:-testuser}"
    copy_dotfiles "$gpg_tty_de" 2>/dev/null
    copy_dotfiles "$gpg_tty_de" 2>/dev/null
  )
  if [[ -f "$gpg_tty_home/$gpg_tty_entry" && ! -L "$gpg_tty_home/$gpg_tty_entry" ]] &&
    [[ "$(stat -c '%a' "$gpg_tty_home/$gpg_tty_entry")" == "644" ]] &&
    cmp -s "$gpg_tty_home/$gpg_tty_entry" "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" &&
    [[ -f "$gpg_tty_home/$gpg_tty_entry.lightxdm.absent" ]] &&
    [[ ! -e "$gpg_tty_home/$gpg_tty_entry.lightxdm.bak" && ! -e "$gpg_tty_home/$gpg_tty_entry.lightxdm-edited" ]]; then
    pass "copy_dotfiles $gpg_tty_de installs ~/$gpg_tty_entry (mode 644) and reinstalls it without a backup or edited copy"
  else
    fail "copy_dotfiles $gpg_tty_de gpg-agent autostart entry"
  fi
done

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes an unmodified gpg-agent autostart entry and saves an edited one (unshare -r unavailable)"
else
  gpg_tty_clean_home="$gpg_tty_dir/home_xfce"
  gpg_tty_edit_home="$gpg_tty_dir/home_plasma"
  echo "X-Edited=true" >>"$gpg_tty_edit_home/$gpg_tty_entry"
  gpg_tty_edit_content="$(cat "$gpg_tty_edit_home/$gpg_tty_entry")"
  set +e
  out_gpg_tty_clean="$(env TARGET_HOME="$gpg_tty_clean_home" LOGIN_FILE="$gpg_tty_dir/login" OVERRIDE_DIR="$gpg_tty_dir/getty.d" DM_STATE_FILE="$gpg_tty_dir/state" POLKIT_RULE="$gpg_tty_dir/polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_gpg_tty_clean=$?
  out_gpg_tty_edit="$(env TARGET_HOME="$gpg_tty_edit_home" LOGIN_FILE="$gpg_tty_dir/login" OVERRIDE_DIR="$gpg_tty_dir/getty.d" DM_STATE_FILE="$gpg_tty_dir/state" POLKIT_RULE="$gpg_tty_dir/polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_gpg_tty_edit=$?
  set -e
  if [[ $st_gpg_tty_clean -eq 0 && $st_gpg_tty_edit -eq 0 ]] &&
    [[ ! -e "$gpg_tty_clean_home/$gpg_tty_entry" && ! -e "$gpg_tty_clean_home/$gpg_tty_entry.lightxdm.absent" ]] &&
    [[ ! -e "$gpg_tty_clean_home/$gpg_tty_entry.lightxdm-edited" && -d "$gpg_tty_clean_home/.config/autostart" ]] &&
    [[ "$out_gpg_tty_clean" == *"Removing $gpg_tty_clean_home/$gpg_tty_entry..."* ]] &&
    [[ ! -e "$gpg_tty_edit_home/$gpg_tty_entry" && ! -e "$gpg_tty_edit_home/$gpg_tty_entry.lightxdm.absent" ]] &&
    [[ -f "$gpg_tty_edit_home/$gpg_tty_entry.lightxdm-edited" && "$(cat "$gpg_tty_edit_home/$gpg_tty_entry.lightxdm-edited")" == "$gpg_tty_edit_content" ]] &&
    [[ "$out_gpg_tty_edit" == *"Saving edited $gpg_tty_edit_home/$gpg_tty_entry to $gpg_tty_edit_home/$gpg_tty_entry.lightxdm-edited..."* ]]; then
    pass "uninstall.sh removes an unmodified gpg-agent autostart entry, saves an edited one as .lightxdm-edited and keeps ~/.config/autostart"
  else
    fail "uninstall.sh gpg-agent autostart entry (clean=$st_gpg_tty_clean:$out_gpg_tty_clean | edited=$st_gpg_tty_edit:$out_gpg_tty_edit)"
  fi
fi

# The record locates custom entries even after sudo clears the config root.
for gpg_location in home external; do
  if (
    export HOME="$gpg_tty_dir/$gpg_location/home"
    export XDG_CONFIG_HOME="$HOME/nested/custom config"
    [[ "$gpg_location" == home ]] || export XDG_CONFIG_HOME="$gpg_tty_dir/external/config"
    key="autostart/lightxdm-gpg-agent-tty.desktop"
    entry="$XDG_CONFIG_HOME/$key"
    record_key="${entry#"$HOME/"}"
    export XDG_STATE_HOME="$HOME/.local/state"
    [[ "$gpg_location" == home ]] || export XDG_STATE_HOME="$gpg_tty_dir/external/state"
    mkdir -p "$HOME" "${entry%/*}"
    printf '# original\n' >"$entry"
    copy_dotfiles xfce >/dev/null 2>&1 || exit 1
    sum="$(sha256sum <"$REPO_ROOT/dotfiles/${key##*/}")"
    grep -Fqx -- "${sum%% *}  $record_key" "$XDG_STATE_HOME/lightxdm/installed-dotfiles" &&
      cmp -s "$entry" "$REPO_ROOT/dotfiles/${key##*/}" && [[ ! -e "$HOME/$gpg_tty_entry" ]] || exit 1
    printf '# user edit\n' >>"$entry"
    UPDATE_RUN=1 copy_dotfiles xfce >/dev/null 2>&1 || exit 1
    # Keep a pre-XDG installation with its own pending update.
    install -Dm644 "$REPO_ROOT/dotfiles/${key##*/}" "$HOME/$gpg_tty_entry"
    cp "$HOME/$gpg_tty_entry" "$HOME/$gpg_tty_entry.lightxdm-new"
    pending="$(run_dotfile_updates diff)" || exit 1
    [[ "$pending" == *"$entry.lightxdm-new"* && "$pending" == *"$HOME/$gpg_tty_entry.lightxdm-new"* ]] || exit 1
    if [[ "$gpg_location" == external && $EUID -ne 0 ]]; then
      # Uninstall must also recognize an accepted version by its recorded hash.
      printf '# accepted template version\n' >>"$entry.lightxdm-new"
      run_dotfile_updates accept >/dev/null 2>&1 && grep -Fxq '# accepted template version' "$entry" || exit 1
    fi
    unset XDG_CONFIG_HOME
    TARGET_HOME="$HOME" bash -c 'source "$1/uninstall.sh"; target_uid=$EUID; target_gid=$(id -g); uninstall_home' _ "$REPO_ROOT" >/dev/null || exit 1
    [[ "$(cat "$entry")" == '# original' && ! -e "$entry.lightxdm-new" && ! -e "$entry.lightxdm.bak" &&
      ! -e "$entry.lightxdm-edited.1" && ! -e "$HOME/$gpg_tty_entry" && ! -e "$HOME/$gpg_tty_entry.lightxdm-new" ]] &&
      grep -Fxq '# user edit' "$entry.lightxdm-edited"
  ); then
    pass "GPG autostart installs and queues updates in a custom $gpg_location config directory and uninstalls from its record"
  else
    fail "GPG autostart install, pending update and recorded uninstall ($gpg_location config)"
  fi
done

# The external config root has a symlink above it. Copy and pending updates must skip that path.
if (
  export HOME="$gpg_tty_dir/linked-home" XDG_CONFIG_HOME="$gpg_tty_dir/linked-parent/config"
  mkdir -p "$HOME" "$gpg_tty_dir/real-parent/config/autostart"
  ln -s "$gpg_tty_dir/real-parent" "$gpg_tty_dir/linked-parent"
  entry="$gpg_tty_dir/real-parent/config/autostart/lightxdm-gpg-agent-tty.desktop"
  : >"$entry.lightxdm-new"
  copy_dotfiles xfce >/dev/null 2>&1 && ! run_dotfile_updates dismiss 1 >/dev/null 2>&1 &&
    [[ ! -e "$entry" && ! -e "$entry.lightxdm.absent" && -f "$entry.lightxdm-new" ]] || exit 1
  XDG_CONFIG_HOME=relative copy_dotfiles xfce >/dev/null 2>&1 && [[ -f "$HOME/$gpg_tty_entry" ]]
); then
  pass "GPG autostart skips symlinked custom config parents and uses the default for a relative config root"
else
  fail "GPG autostart custom config path checks"
fi

# Case 53: fresh home -> install -> edit -> reinstall -> uninstall leaves no dotfiles and saves edits
absent_dir="$TMP_DIR/absent_dotfile"
absent_home1="$absent_dir/home_reinstall"
absent_home2="$absent_dir/home_edit_before_uninstall"
mkdir -p "$absent_home1" "$absent_home2"

(
  export HOME="$absent_home1"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma" 2>/dev/null
)
absent_markers_ok=0
if [[ -f "$absent_home1/.bash_profile.lightxdm.absent" && ! -s "$absent_home1/.bash_profile.lightxdm.absent" ]] &&
  [[ -f "$absent_home1/.wayland-session.lightxdm.absent" && ! -s "$absent_home1/.wayland-session.lightxdm.absent" ]] &&
  [[ -f "$absent_home1/.gpg-agent-kwallet.lightxdm.absent" && ! -s "$absent_home1/.gpg-agent-kwallet.lightxdm.absent" ]]; then
  absent_markers_ok=1
fi
echo "# fresh home bash edit" >>"$absent_home1/.bash_profile"
echo "# fresh home wayland edit" >>"$absent_home1/.wayland-session"
expected_absent_bash="$(cat "$absent_home1/.bash_profile")"
expected_absent_wayland="$(cat "$absent_home1/.wayland-session")"
(
  export HOME="$absent_home1"
  export USER="${USER:-testuser}"
  copy_dotfiles "plasma" 2>/dev/null
)
if [[ $absent_markers_ok -eq 1 ]] &&
  [[ ! -e "$absent_home1/.bash_profile.lightxdm.bak" && ! -e "$absent_home1/.wayland-session.lightxdm.bak" ]] &&
  [[ -f "$absent_home1/.bash_profile.lightxdm.absent" && -f "$absent_home1/.wayland-session.lightxdm.absent" ]] &&
  [[ -f "$absent_home1/.bash_profile.lightxdm-edited" && "$(cat "$absent_home1/.bash_profile.lightxdm-edited")" == "$expected_absent_bash" ]] &&
  [[ -f "$absent_home1/.wayland-session.lightxdm-edited" && "$(cat "$absent_home1/.wayland-session.lightxdm-edited")" == "$expected_absent_wayland" ]]; then
  pass "copy_dotfiles records .lightxdm.absent on fresh home and saves edits to .lightxdm-edited on reinstall"
else
  fail "copy_dotfiles .lightxdm.absent reinstall handling"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes fresh-home dotfiles and saves edits when .lightxdm.absent exists (unshare -r unavailable)"
else
  set +e
  out_abs1="$(env TARGET_HOME="$absent_home1" LOGIN_FILE="$absent_dir/login" OVERRIDE_DIR="$absent_dir/getty.d" DM_STATE_FILE="$absent_dir/state" POLKIT_RULE="$absent_dir/polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_abs1=$?
  set -e

  (
    export HOME="$absent_home2"
    export USER="${USER:-testuser}"
    copy_dotfiles "i3" 2>/dev/null
  )
  echo "# edit before reinstall" >>"$absent_home2/.bash_profile"
  expected_abs2_edit1="$(cat "$absent_home2/.bash_profile")"
  (
    export HOME="$absent_home2"
    export USER="${USER:-testuser}"
    copy_dotfiles "i3" 2>/dev/null
  )
  echo "# edit after reinstall" >>"$absent_home2/.bash_profile"
  echo "# xinit edit without reinstall" >>"$absent_home2/.xinitrc"
  echo "# gnome helper edit without reinstall" >>"$absent_home2/.gpg-agent-gnome"
  expected_abs2_edit2="$(cat "$absent_home2/.bash_profile")"
  expected_abs2_xinit="$(cat "$absent_home2/.xinitrc")"
  expected_abs2_gn="$(cat "$absent_home2/.gpg-agent-gnome")"
  set +e
  out_abs2="$(env TARGET_HOME="$absent_home2" LOGIN_FILE="$absent_dir/login" OVERRIDE_DIR="$absent_dir/getty.d" DM_STATE_FILE="$absent_dir/state" POLKIT_RULE="$absent_dir/polkit" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  st_abs2=$?
  set -e

  if [[ $st_abs1 -eq 0 && $st_abs2 -eq 0 ]] &&
    [[ ! -e "$absent_home1/.bash_profile" && ! -L "$absent_home1/.bash_profile" ]] &&
    [[ ! -e "$absent_home1/.wayland-session" && ! -L "$absent_home1/.wayland-session" ]] &&
    [[ ! -e "$absent_home1/.gpg-agent-kwallet" && ! -L "$absent_home1/.gpg-agent-kwallet" ]] &&
    [[ ! -e "$absent_home1/.bash_profile.lightxdm.absent" && ! -e "$absent_home1/.wayland-session.lightxdm.absent" && ! -e "$absent_home1/.gpg-agent-kwallet.lightxdm.absent" ]] &&
    [[ -f "$absent_home1/.bash_profile.lightxdm-edited" && "$(cat "$absent_home1/.bash_profile.lightxdm-edited")" == "$expected_absent_bash" ]] &&
    [[ -f "$absent_home1/.wayland-session.lightxdm-edited" && "$(cat "$absent_home1/.wayland-session.lightxdm-edited")" == "$expected_absent_wayland" ]] &&
    [[ ! -e "$absent_home2/.bash_profile" && ! -e "$absent_home2/.xinitrc" && ! -e "$absent_home2/.gpg-agent-gnome" ]] &&
    [[ ! -e "$absent_home2/.bash_profile.lightxdm.absent" && ! -e "$absent_home2/.xinitrc.lightxdm.absent" && ! -e "$absent_home2/.gpg-agent-gnome.lightxdm.absent" ]] &&
    [[ -f "$absent_home2/.bash_profile.lightxdm-edited" && "$(cat "$absent_home2/.bash_profile.lightxdm-edited")" == "$expected_abs2_edit1" ]] &&
    [[ -f "$absent_home2/.bash_profile.lightxdm-edited.1" && "$(cat "$absent_home2/.bash_profile.lightxdm-edited.1")" == "$expected_abs2_edit2" ]] &&
    [[ -f "$absent_home2/.xinitrc.lightxdm-edited" && "$(cat "$absent_home2/.xinitrc.lightxdm-edited")" == "$expected_abs2_xinit" ]] &&
    [[ -f "$absent_home2/.gpg-agent-gnome.lightxdm-edited" && "$(cat "$absent_home2/.gpg-agent-gnome.lightxdm-edited")" == "$expected_abs2_gn" ]]; then
    pass "fresh home -> install -> edit -> reinstall -> uninstall leaves no dotfiles and saves edits"
  else
    fail "uninstall.sh .lightxdm.absent handling (s1=$st_abs1:$out_abs1 | s2=$st_abs2:$out_abs2)"
  fi
fi

# Case 54: enable-autologin.sh --disable removes legacy lightXDM override.conf and keeps foreign override.conf with a message
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh --disable legacy vs foreign override.conf handling (unshare -r unavailable)"
else
  dis_legacy_dir="$TMP_DIR/disable_legacy_override"
  mkdir -p "$dis_legacy_dir/getty.d"
  dis_override="$dis_legacy_dir/getty.d/override.conf"
  dis_dropin="$dis_legacy_dir/getty.d/lightxdm-autologin.conf"

  cat >"$dis_override" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin legacyuser --noclear %I $TERM
EOF
  : >"$STUB_LOG"
  set +e
  out_dis_legacy="$(env OVERRIDE_DIR="$dis_legacy_dir/getty.d" LOGIN_FILE="$dis_legacy_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable 2>&1)"
  st_dis_legacy=$?
  set -e
  log_dis_legacy="$(cat "$STUB_LOG")"
  # Record now: the enable step below also removes a legacy override.conf.
  dis_legacy_gone=0
  [[ -e "$dis_override" ]] || dis_legacy_gone=1

  cat >"$dis_override" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin legacyuser --noclear %I $TERM
EOF
  env OVERRIDE_DIR="$dis_legacy_dir/getty.d" LOGIN_FILE="$dis_legacy_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" >/dev/null 2>&1
  : >"$STUB_LOG"
  set +e
  out_dis_both_legacy="$(env OVERRIDE_DIR="$dis_legacy_dir/getty.d" LOGIN_FILE="$dis_legacy_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable 2>&1)"
  st_dis_both_legacy=$?
  set -e
  log_dis_both_legacy="$(cat "$STUB_LOG")"

  if [[ $st_dis_legacy -eq 0 && $dis_legacy_gone -eq 1 && "$out_dis_legacy" != *"Keeping"* && "$log_dis_legacy" == *"systemctl daemon-reload"* ]] &&
    [[ $st_dis_both_legacy -eq 0 && ! -e "$dis_dropin" && ! -e "$dis_override" && "$log_dis_both_legacy" == *"systemctl daemon-reload"* ]]; then
    pass "enable-autologin.sh --disable removes legacy lightXDM override.conf"
  else
    fail "enable-autologin.sh --disable legacy override.conf (solo=$st_dis_legacy:$out_dis_legacy [$log_dis_legacy] | both=$st_dis_both_legacy:$out_dis_both_legacy [$log_dis_both_legacy])"
  fi

  # Releases before 1.0 wrote $TERM expanded (one word, or nothing); an agetty flag after %I is a hand edit.
  dis_expanded_report=""
  for dis_term in xterm-256color '' -x; do
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin legacyuser --noclear %%I %s\n' "$dis_term" >"$dis_override"
    set +e
    out_dis_expanded="$(env OVERRIDE_DIR="$dis_legacy_dir/getty.d" LOGIN_FILE="$dis_legacy_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable 2>&1)"
    st_dis_expanded=$?
    set -e
    if [[ "$dis_term" == -x ]]; then
      [[ $st_dis_expanded -eq 0 && -f "$dis_override" && "$out_dis_expanded" == *"Keeping $dis_override (not written by lightXDM)."* ]] ||
        dis_expanded_report+=" [%I $dis_term: $st_dis_expanded:$out_dis_expanded]"
    else
      [[ $st_dis_expanded -eq 0 && ! -e "$dis_override" && "$out_dis_expanded" == *"Removing legacy autologin override..."* ]] ||
        dis_expanded_report+=" [%I $dis_term: $st_dis_expanded:$out_dis_expanded]"
    fi
  done
  rm -f "$dis_override"
  if [[ -z "$dis_expanded_report" ]]; then
    pass "enable-autologin.sh --disable removes a pre-1.0 override.conf with \$TERM expanded and keeps an edited one"
  else
    fail "enable-autologin.sh --disable expanded-\$TERM override.conf:$dis_expanded_report"
  fi

  cat >"$dis_override" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin customuser --noclear %I $TERM
TTYVTDisallocate=no
EOF
  near_hash="$(sha256sum < "$dis_override")"
  env OVERRIDE_DIR="$dis_legacy_dir/getty.d" LOGIN_FILE="$dis_legacy_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" >/dev/null 2>&1
  : >"$STUB_LOG"
  set +e
  out_dis_near="$(env OVERRIDE_DIR="$dis_legacy_dir/getty.d" LOGIN_FILE="$dis_legacy_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable 2>&1)"
  st_dis_near=$?
  set -e
  log_dis_near="$(cat "$STUB_LOG")"
  near_kept=0
  if [[ ! -e "$dis_dropin" && -f "$dis_override" && ! -L "$dis_override" && "$(sha256sum < "$dis_override")" == "$near_hash" ]]; then
    near_kept=1
  fi

  rm -f "$dis_override"
  cat >"$dis_legacy_dir/linked-legacy.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin legacyuser --noclear %I $TERM
EOF
  link_target_hash="$(sha256sum < "$dis_legacy_dir/linked-legacy.conf")"
  ln -s "$dis_legacy_dir/linked-legacy.conf" "$dis_override"
  set +e
  out_dis_link="$(env OVERRIDE_DIR="$dis_legacy_dir/getty.d" LOGIN_FILE="$dis_legacy_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable 2>&1)"
  st_dis_link=$?
  set -e

  if [[ $st_dis_near -eq 0 && $near_kept -eq 1 ]] &&
    [[ "$out_dis_near" == *"Keeping $dis_override"* && "$log_dis_near" == *"systemctl daemon-reload"* ]] &&
    [[ $st_dis_link -eq 0 && -L "$dis_override" && "$(sha256sum < "$dis_legacy_dir/linked-legacy.conf")" == "$link_target_hash" ]] &&
    [[ "$out_dis_link" == *"Keeping $dis_override"* ]]; then
    pass "enable-autologin.sh --disable keeps foreign override.conf untouched and reports it"
  else
    fail "enable-autologin.sh --disable foreign override.conf (near=$st_dis_near:$out_dis_near [$log_dis_near] | link=$st_dis_link:$out_dis_link)"
  fi
fi

# Case 55: Home-file matching distinguishes equality, difference, and comparison failure;
# a failing comparison preserves edited home files and their original backups and reports uncertainty in preview.
cmp_fail_dir="$TMP_DIR/home_compare_fail"
cmp_fail_bin="$cmp_fail_dir/fail_bin"
cmp_fail_home="$cmp_fail_dir/home"
cmp_fail_owner_dir="$cmp_fail_dir/owner"
cmp_fail_owner_file="$cmp_fail_owner_dir/owner-uid"
rm -rf -- "$cmp_fail_dir"
mkdir -p "$cmp_fail_bin" "$cmp_fail_home/.local/state/lightxdm" "$cmp_fail_owner_dir"
chmod 755 "$cmp_fail_owner_dir"
printf '999999\n' >"$cmp_fail_owner_file"
chmod 644 "$cmp_fail_owner_file"
cat >"$cmp_fail_bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
echo "sha256sum: simulated read failure" >&2
exit 1
EOF
chmod +x "$cmp_fail_bin/sha256sum"

cmp_fail_edited=$'# edited user bash profile\nexport USER_CUSTOM=1\n'
cmp_fail_orig=$'# original user bash profile\nexport USER_ORIG=1\n'
cmp_fail_xinit=$'# edited user xinitrc\nexec awesome\n'
cmp_fail_wl=$'# custom user wayland session\nexec sway\n'
printf '%s' "$cmp_fail_edited" >"$cmp_fail_dir/expected.edited"
printf '%s' "$cmp_fail_orig" >"$cmp_fail_dir/expected.orig"
printf '%s' "$cmp_fail_xinit" >"$cmp_fail_dir/expected.xinit"
printf '%s' "$cmp_fail_wl" >"$cmp_fail_dir/expected.wl"

cmp_fail_report=""

# 1) Direct tri-state checks on files_match and matches_lightxdm_template
printf '%s' "$cmp_fail_edited" >"$cmp_fail_home/.bash_profile"
printf '%s' "$cmp_fail_orig" >"$cmp_fail_home/other_profile"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$cmp_fail_home/stock_profile"
cmp_fail_helper_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env TARGET_HOME="$cmp_fail_home" CMP_FAIL_BIN="$cmp_fail_bin" bash -c '
    source "$1/uninstall.sh"
    set +e
    files_match "$TARGET_HOME/stock_profile" "$1/dotfiles/.bash_profile"; rc_eq=$?
    files_match "$TARGET_HOME/.bash_profile" "$1/dotfiles/.bash_profile"; rc_neq=$?
    PATH="$CMP_FAIL_BIN:$PATH" files_match "$TARGET_HOME/.bash_profile" "$1/dotfiles/.bash_profile"; rc_fail=$?
    matches_lightxdm_template ".bash_profile"; rc_m_neq=$?
    PATH="$CMP_FAIL_BIN:$PATH" matches_lightxdm_template ".bash_profile"; rc_m_fail=$?
    cp -- "$1/dotfiles/.bash_profile" "$TARGET_HOME/.bash_profile"
    matches_lightxdm_template ".bash_profile"; rc_m_eq=$?
    printf "%d %d %d %d %d %d\n" "$rc_eq" "$rc_neq" "$rc_fail" "$rc_m_eq" "$rc_m_neq" "$rc_m_fail"
  ' _ "$REPO_ROOT" 2>&1
)" || true
if [[ "$cmp_fail_helper_out" != "0 1 2 0 1 2" ]]; then
  cmp_fail_report+=" [tri-state=$cmp_fail_helper_out]"
fi
if [[ $EUID -ne 0 ]]; then
  chmod 000 "$cmp_fail_home/.bash_profile"
  cmp_fail_unr_out="$(
    # shellcheck disable=SC2016  # expand inside the child shell
    env TARGET_HOME="$cmp_fail_home" bash -c '
      source "$1/uninstall.sh"
      set +e
      files_match "$TARGET_HOME/.bash_profile" "$1/dotfiles/.bash_profile"; rc_f=$?
      matches_lightxdm_template ".bash_profile"; rc_m=$?
      printf "%d %d\n" "$rc_f" "$rc_m"
    ' _ "$REPO_ROOT" 2>&1
  )" || true
  chmod 600 "$cmp_fail_home/.bash_profile"
  if [[ "$cmp_fail_unr_out" != "2 2" ]]; then
    cmp_fail_report+=" [unreadable=$cmp_fail_unr_out]"
  fi
fi
rm -f -- "$cmp_fail_home/other_profile" "$cmp_fail_home/stock_profile"

# 2) Failing comparison: preview reports uncertainty (prose and JSON), live cleanup preserves candidate and backup
printf '%s' "$cmp_fail_edited" >"$cmp_fail_home/.bash_profile"
printf '%s' "$cmp_fail_orig" >"$cmp_fail_home/.bash_profile.lightxdm.bak"
printf '%s' "$cmp_fail_xinit" >"$cmp_fail_home/.xinitrc"
: >"$cmp_fail_home/.xinitrc.lightxdm.absent"
printf '%s' "$cmp_fail_wl" >"$cmp_fail_home/.wayland-session"
printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
  >"$cmp_fail_home/.local/state/lightxdm/installed-dotfiles"

set +e
cmp_fail_dry_out="$(
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$cmp_fail_home" TARGET_HOME="$cmp_fail_home" \
    PATH="$cmp_fail_bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$cmp_fail_dir/missing-login" \
    GNOME_SESSION_TYPE_DEST="$cmp_fail_dir/missing-gnome" \
    PAM_KEYRING_STATE="$cmp_fail_dir/missing-kr" \
    PAM_LOGIN_BASE_STATE="$cmp_fail_dir/missing-base" \
    DM_STATE_FILE="$cmp_fail_dir/missing-dm" \
    OVERRIDE_DIR="$cmp_fail_dir/missing-getty" \
    POLKIT_RULE="$cmp_fail_dir/missing-polkit" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
)"
cmp_fail_dry_rc=$?
cmp_fail_json_out="$(
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$cmp_fail_home" TARGET_HOME="$cmp_fail_home" \
    PATH="$cmp_fail_bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$cmp_fail_dir/missing-login" \
    GNOME_SESSION_TYPE_DEST="$cmp_fail_dir/missing-gnome" \
    PAM_KEYRING_STATE="$cmp_fail_dir/missing-kr" \
    PAM_LOGIN_BASE_STATE="$cmp_fail_dir/missing-base" \
    DM_STATE_FILE="$cmp_fail_dir/missing-dm" \
    OVERRIDE_DIR="$cmp_fail_dir/missing-getty" \
    POLKIT_RULE="$cmp_fail_dir/missing-polkit" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$cmp_fail_dir/json.err"
)"
cmp_fail_json_rc=$?
set -e

if [[ $cmp_fail_dry_rc -ne 0 ]] ||
  [[ "$cmp_fail_dry_out" != *"Warning: Cannot compare $cmp_fail_home/.bash_profile against lightXDM templates; leaving $cmp_fail_home/.bash_profile and $cmp_fail_home/.bash_profile.lightxdm.bak untouched."* ]] ||
  [[ "$cmp_fail_dry_out" != *"Skipped check on $cmp_fail_home/.bash_profile (comparison failed"* ]] ||
  [[ "$cmp_fail_dry_out" == *"Would restore $cmp_fail_home/.bash_profile from backup."* ]] ||
  [[ "$cmp_fail_dry_out" == *"Would remove $cmp_fail_home/.xinitrc."* ]] ||
  [[ "$cmp_fail_dry_out" == *"Would remove $cmp_fail_home/.xinitrc.lightxdm.absent."* ]] ||
  [[ "$cmp_fail_dry_out" == *"Would remove $cmp_fail_home/.wayland-session."* ]] ||
  [[ "$cmp_fail_dry_out" == *"Would release machine login ownership"* ]]; then
  cmp_fail_report+=" [dry-prose: rc=$cmp_fail_dry_rc out=$cmp_fail_dry_out]"
fi

if [[ $cmp_fail_json_rc -ne 0 || -s "$cmp_fail_dir/json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".bash_profile"]["action"] == "unknown-compare-failed", dots[".bash_profile"]
assert dots[".bash_profile"]["edited_backup"] is None, dots[".bash_profile"]
assert dots[".bash_profile"]["remove_past_backup"] is False, dots[".bash_profile"]
assert dots[".bash_profile"]["remove_absent_marker"] is False, dots[".bash_profile"]
assert dots[".xinitrc"]["action"] == "unknown-compare-failed", dots[".xinitrc"]
assert dots[".xinitrc"]["remove_absent_marker"] is False, dots[".xinitrc"]
assert dots[".wayland-session"]["action"] == "unknown-compare-failed", dots[".wayland-session"]
assert any(f"{home}/.bash_profile" in w and "Cannot compare" in w for w in d["warnings"]), d["warnings"]
assert any(f"{home}/.xinitrc" in w and "Cannot compare" in w for w in d["warnings"]), d["warnings"]
assert any(f"{home}/.wayland-session" in w and "Cannot compare" in w for w in d["warnings"]), d["warnings"]
assert not any(f"Would restore {home}/.bash_profile" in a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
assert d["state_files"]["status"] == "keep", d["state_files"]
sfiles = {x["name"]: x["status"] for x in d["state_files"]["files"]}
assert sfiles["installed-dotfiles"] == "keep", sfiles
' "$cmp_fail_json_out" "$cmp_fail_home"; }; then
  cmp_fail_report+=" [dry-json: rc=$cmp_fail_json_rc err=$(cat "$cmp_fail_dir/json.err") out=$cmp_fail_json_out]"
fi

set +e
# shellcheck disable=SC2016  # expand inside the child shell
cmp_fail_live_out="$(
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$cmp_fail_home" TARGET_HOME="$cmp_fail_home" \
    PATH="$cmp_fail_bin:$STUB_BIN:$PATH" \
    bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1
)"
cmp_fail_live_rc=$?
set -e
if [[ $cmp_fail_live_rc -eq 0 ]] ||
  [[ "$cmp_fail_live_out" != *"Warning: Cannot compare $cmp_fail_home/.bash_profile against lightXDM templates; leaving $cmp_fail_home/.bash_profile and $cmp_fail_home/.bash_profile.lightxdm.bak untouched."* ]] ||
  ! cmp -s -- "$cmp_fail_home/.bash_profile" "$cmp_fail_dir/expected.edited" ||
  ! cmp -s -- "$cmp_fail_home/.bash_profile.lightxdm.bak" "$cmp_fail_dir/expected.orig" ||
  compgen -G "$cmp_fail_home/.bash_profile.lightxdm-edited*" >/dev/null ||
  ! cmp -s -- "$cmp_fail_home/.xinitrc" "$cmp_fail_dir/expected.xinit" ||
  [[ ! -f "$cmp_fail_home/.xinitrc.lightxdm.absent" ]] ||
  ! cmp -s -- "$cmp_fail_home/.wayland-session" "$cmp_fail_dir/expected.wl" ||
  [[ ! -f "$cmp_fail_home/.local/state/lightxdm/installed-dotfiles" ]]; then
  cmp_fail_report+=" [live-helper: rc=$cmp_fail_live_rc out=$cmp_fail_live_out]"
fi

if [[ $EUID -ne 0 ]]; then
  set +e
  cmp_fail_cli_out="$(
    env -u TARGET_HOME -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$cmp_fail_home" \
      PATH="$cmp_fail_bin:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$cmp_fail_owner_file" \
      bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  cmp_fail_cli_rc=$?
  set -e
  if [[ $cmp_fail_cli_rc -eq 0 || "$cmp_fail_cli_out" == *"Home uninstall complete."* ]] ||
    [[ "$cmp_fail_cli_out" != *"Warning: Cannot compare $cmp_fail_home/.bash_profile"* ]] ||
    ! cmp -s -- "$cmp_fail_home/.bash_profile" "$cmp_fail_dir/expected.edited" ||
    ! cmp -s -- "$cmp_fail_home/.bash_profile.lightxdm.bak" "$cmp_fail_dir/expected.orig" ||
    compgen -G "$cmp_fail_home/.bash_profile.lightxdm-edited*" >/dev/null; then
    cmp_fail_report+=" [live-cli: rc=$cmp_fail_cli_rc out=$cmp_fail_cli_out]"
  fi
fi

# 3) Successful equal and unequal comparisons retain their existing rollback behavior
cmp_eq_home="$cmp_fail_dir/home_equal"
cmp_neq_home="$cmp_fail_dir/home_unequal"
mkdir -p "$cmp_eq_home" "$cmp_neq_home"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$cmp_eq_home/.bash_profile"
printf '%s' "$cmp_fail_orig" >"$cmp_eq_home/.bash_profile.lightxdm.bak"
printf '%s' "$cmp_fail_edited" >"$cmp_neq_home/.bash_profile"
printf '%s' "$cmp_fail_orig" >"$cmp_neq_home/.bash_profile.lightxdm.bak"

set +e
cmp_eq_dry="$(env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$cmp_eq_home" TARGET_HOME="$cmp_eq_home" \
  LOGIN_FILE="$cmp_fail_dir/missing-login" GNOME_SESSION_TYPE_DEST="$cmp_fail_dir/missing-gnome" \
  PAM_KEYRING_STATE="$cmp_fail_dir/missing-kr" PAM_LOGIN_BASE_STATE="$cmp_fail_dir/missing-base" \
  DM_STATE_FILE="$cmp_fail_dir/missing-dm" OVERRIDE_DIR="$cmp_fail_dir/missing-getty" POLKIT_RULE="$cmp_fail_dir/missing-polkit" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
cmp_eq_dry_rc=$?
# shellcheck disable=SC2016  # expand inside the child shell
cmp_eq_live="$(env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$cmp_eq_home" TARGET_HOME="$cmp_eq_home" \
  bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1)"
cmp_eq_live_rc=$?

cmp_neq_dry="$(env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$cmp_neq_home" TARGET_HOME="$cmp_neq_home" \
  LOGIN_FILE="$cmp_fail_dir/missing-login" GNOME_SESSION_TYPE_DEST="$cmp_fail_dir/missing-gnome" \
  PAM_KEYRING_STATE="$cmp_fail_dir/missing-kr" PAM_LOGIN_BASE_STATE="$cmp_fail_dir/missing-base" \
  DM_STATE_FILE="$cmp_fail_dir/missing-dm" OVERRIDE_DIR="$cmp_fail_dir/missing-getty" POLKIT_RULE="$cmp_fail_dir/missing-polkit" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
cmp_neq_dry_rc=$?
# shellcheck disable=SC2016  # expand inside the child shell
cmp_neq_live="$(env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME HOME="$cmp_neq_home" TARGET_HOME="$cmp_neq_home" \
  bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1)"
cmp_neq_live_rc=$?
set -e

if [[ $cmp_eq_dry_rc -ne 0 || $cmp_eq_live_rc -ne 0 ]] ||
  [[ "$cmp_eq_dry" != *"Would restore $cmp_eq_home/.bash_profile from backup."* ]] ||
  [[ "$cmp_eq_dry" == *"Would save edited"* ]] ||
  ! cmp -s -- "$cmp_eq_home/.bash_profile" "$cmp_fail_dir/expected.orig" ||
  [[ -e "$cmp_eq_home/.bash_profile.lightxdm.bak" ]] ||
  compgen -G "$cmp_eq_home/.bash_profile.lightxdm-edited*" >/dev/null; then
  cmp_fail_report+=" [equal: dry_rc=$cmp_eq_dry_rc live_rc=$cmp_eq_live_rc dry=$cmp_eq_dry live=$cmp_eq_live]"
fi

if [[ $cmp_neq_dry_rc -ne 0 || $cmp_neq_live_rc -ne 0 ]] ||
  [[ "$cmp_neq_dry" != *"Would save edited $cmp_neq_home/.bash_profile to $cmp_neq_home/.bash_profile.lightxdm-edited."* ]] ||
  [[ "$cmp_neq_dry" != *"Would restore $cmp_neq_home/.bash_profile from backup."* ]] ||
  ! cmp -s -- "$cmp_neq_home/.bash_profile" "$cmp_fail_dir/expected.orig" ||
  ! cmp -s -- "$cmp_neq_home/.bash_profile.lightxdm-edited" "$cmp_fail_dir/expected.edited" ||
  [[ -e "$cmp_neq_home/.bash_profile.lightxdm.bak" ]]; then
  cmp_fail_report+=" [unequal: dry_rc=$cmp_neq_dry_rc live_rc=$cmp_neq_live_rc dry=$cmp_neq_dry live=$cmp_neq_live]"
fi

if [[ -z "$cmp_fail_report" ]]; then
  pass "uninstall preserves edited home files and backups when comparison fails and keeps equal/unequal rollback behavior"
else
  fail "uninstall home-file comparison failure handling:$cmp_fail_report"
fi

# Case 56: Full owner rollback validates DM_STATE_FILE under the owner lock before mutating PAM,
# home files or ownership, while keeping valid linked-unit records, symlink unlinking and --keyring-only.
dm_blk_dir="$TMP_DIR/dm_record_blocker"
rm -rf -- "$dm_blk_dir"
mkdir -p "$dm_blk_dir"
dm_blk_runner=()
dm_blk_script="$REPO_ROOT/uninstall.sh"
dm_blk_owner_uid=1000
if [[ $EUID -eq 0 ]]; then
  dm_blk_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  dm_blk_runner=(unshare -r bash)
else
  # Exercise the live rollback flow when unshare -r is unavailable, as sim_autologin does.
  dm_blk_sim="$dm_blk_dir/sim"
  mkdir -p "$dm_blk_sim"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/if \[\[ \$keyring_only -eq 1 \]\] || machine_owner_matches "\$EUID"; then/if false; then/' \
    -e 's/if \[\[ \$EUID -ne 0 \]\]; then/if false; then/' \
    "$REPO_ROOT/uninstall.sh" >"$dm_blk_sim/uninstall.sh"
  ln -s "$REPO_ROOT/lib" "$dm_blk_sim/lib"
  ln -s "$REPO_ROOT/dotfiles" "$dm_blk_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$dm_blk_sim/enable-autologin.sh"
  dm_blk_runner=(bash)
  dm_blk_script="$dm_blk_sim/uninstall.sh"
  dm_blk_owner_uid="$EUID"
fi

dm_blk_setup_case() {
  local case_dir="$1"
  rm -rf -- "$case_dir"
  mkdir -p "$case_dir/owner" "$case_dir/home/.local/state/lightxdm" "$case_dir/getty.d" \
    "$case_dir/etc-units" "$case_dir/usr-units" "$case_dir/opt"
  chmod 755 "$case_dir/owner"
  printf '%s\n' "$dm_blk_owner_uid" >"$case_dir/owner/owner-uid"
  chmod 644 "$case_dir/owner/owner-uid"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$case_dir/login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
    'auth       optional   pam_gnome_keyring.so' \
    'session    include      system-local-login' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$case_dir/login"
  cp -- "$case_dir/login" "$case_dir/login.before"
  cp -- "$case_dir/login.lightxdm.bak" "$case_dir/login.bak.before"
  printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$case_dir/gnome-session-type.conf"
  printf 'gnome\n' >"$case_dir/pam-keyring"
  printf 'base-ok\n' >"$case_dir/pam-login-base"
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$case_dir/getty.d/lightxdm-autologin.conf"
  cp -- "$POLKIT_RULE_SRC" "$case_dir/49-nopasswd.rules"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$case_dir/home/.bash_profile"
  printf '# original user bash_profile\n' >"$case_dir/home/.bash_profile.lightxdm.bak"
  cp -- "$case_dir/home/.bash_profile" "$case_dir/bash_profile.before"
  printf 'de=i3\nno_packages=1\n' >"$case_dir/home/.local/state/lightxdm/install-choices"
}

dm_blk_unchanged() {
  local case_dir="$1"
  cmp -s -- "$case_dir/login" "$case_dir/login.before" &&
    cmp -s -- "$case_dir/login.lightxdm.bak" "$case_dir/login.bak.before" &&
    [[ -f "$case_dir/gnome-session-type.conf" && -f "$case_dir/pam-keyring" && -f "$case_dir/pam-login-base" ]] &&
    [[ -f "$case_dir/getty.d/lightxdm-autologin.conf" && -f "$case_dir/49-nopasswd.rules" ]] &&
    cmp -s -- "$case_dir/home/.bash_profile" "$case_dir/bash_profile.before" &&
    [[ -f "$case_dir/home/.bash_profile.lightxdm.bak" && -f "$case_dir/home/.local/state/lightxdm/install-choices" ]] &&
    [[ -f "$case_dir/owner/owner-uid" && "$(<"$case_dir/owner/owner-uid")" == "$dm_blk_owner_uid" ]]
}

dm_blk_run() {
  local case_dir="$1" dm_path="$2"
  shift 2
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$case_dir/home" TARGET_HOME="$case_dir/home" \
    MACHINE_OWNER_FILE="$case_dir/owner/owner-uid" \
    LOGIN_FILE="$case_dir/login" \
    GNOME_SESSION_TYPE_DEST="$case_dir/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$case_dir/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$case_dir/pam-login-base" \
    OVERRIDE_DIR="$case_dir/getty.d" \
    POLKIT_RULE="$case_dir/49-nopasswd.rules" \
    DM_STATE_FILE="$dm_path" \
    DISPLAY_MANAGER_LINK="$case_dir/no-dm-link" \
    SYSTEMD_UNIT_DIRS="$case_dir/etc-units:$case_dir/usr-units" \
    "${dm_blk_runner[@]}" "$dm_blk_script" "$@" 2>&1
}

dm_blk_report=""

# 1) Directory or malformed unit record aborts before PAM, autologin, Polkit, home files or ownership change
for dm_blk_kind in dir malformed; do
  dm_blk_case="$dm_blk_dir/live_$dm_blk_kind"
  dm_blk_setup_case "$dm_blk_case"
  if [[ "$dm_blk_kind" == dir ]]; then
    dm_blk_path="$dm_blk_case/dm-dir"
    mkdir -p "$dm_blk_path"
    dm_blk_want="Error: $dm_blk_path is a directory;"
  else
    dm_blk_path="$dm_blk_case/dm-bad"
    printf 'sddm.service\nnot-a-unit\n' >"$dm_blk_path"
    dm_blk_want="Error: Invalid display manager unit name in $dm_blk_path."
  fi
  : >"$STUB_LOG"
  dm_blk_rc=0
  dm_blk_out="$(dm_blk_run "$dm_blk_case" "$dm_blk_path")" || dm_blk_rc=$?
  if [[ $dm_blk_rc -eq 0 || "$dm_blk_out" != *"$dm_blk_want"* || -s "$STUB_LOG" ]] ||
    ! dm_blk_unchanged "$dm_blk_case" ||
    [[ "$dm_blk_kind" == dir && ! -d "$dm_blk_path" ]] ||
    [[ "$dm_blk_kind" == malformed && "$(cat -- "$dm_blk_path")" != $'sddm.service\nnot-a-unit' ]]; then
    dm_blk_report+=" [$dm_blk_kind: rc=$dm_blk_rc log=$(cat "$STUB_LOG") out=$dm_blk_out]"
  fi
done

# 2) Validation happens under the existing owner lock, so a busy lock fails before reading DM_STATE_FILE
dm_blk_lock_case="$dm_blk_dir/live_lock"
dm_blk_setup_case "$dm_blk_lock_case"
printf 'not-a-unit\n' >"$dm_blk_lock_case/dm-bad"
: >"$STUB_LOG"
dm_blk_lock_rc=0
dm_blk_lock_out="$(
  flock -x "$dm_blk_lock_case/owner" \
    env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$dm_blk_lock_case/home" TARGET_HOME="$dm_blk_lock_case/home" \
      MACHINE_OWNER_FILE="$dm_blk_lock_case/owner/owner-uid" \
      LOGIN_FILE="$dm_blk_lock_case/login" \
      GNOME_SESSION_TYPE_DEST="$dm_blk_lock_case/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$dm_blk_lock_case/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$dm_blk_lock_case/pam-login-base" \
      OVERRIDE_DIR="$dm_blk_lock_case/getty.d" \
      POLKIT_RULE="$dm_blk_lock_case/49-nopasswd.rules" \
      DM_STATE_FILE="$dm_blk_lock_case/dm-bad" \
      DISPLAY_MANAGER_LINK="$dm_blk_lock_case/no-dm-link" \
      SYSTEMD_UNIT_DIRS="$dm_blk_lock_case/etc-units:$dm_blk_lock_case/usr-units" \
      "${dm_blk_runner[@]}" "$dm_blk_script" 2>&1
)" || dm_blk_lock_rc=$?
if [[ $dm_blk_lock_rc -eq 0 || "$dm_blk_lock_out" != *"Machine login configuration is busy."* ||
  "$dm_blk_lock_out" == *"Invalid display manager unit name"* || -s "$STUB_LOG" ]] ||
  ! dm_blk_unchanged "$dm_blk_lock_case"; then
  dm_blk_report+=" [lock-order: rc=$dm_blk_lock_rc log=$(cat "$STUB_LOG") out=$dm_blk_lock_out]"
fi

# 3) Valid linked-unit records retain preview and live rollback behavior
dm_blk_link_case="$dm_blk_dir/live_linked"
dm_blk_setup_case "$dm_blk_link_case"
printf '[Service]\nExecStart=/usr/bin/sddm\n' >"$dm_blk_link_case/opt/sddm.service"
printf 'sddm.service\t%s\n' "$dm_blk_link_case/opt/sddm.service" >"$dm_blk_link_case/dm-linked"
dm_blk_link_dry_rc=0
dm_blk_link_dry="$(
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$dm_blk_link_case/home" TARGET_HOME="$dm_blk_link_case/home" \
    MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" \
    LOGIN_FILE="$dm_blk_link_case/login" \
    GNOME_SESSION_TYPE_DEST="$dm_blk_link_case/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$dm_blk_link_case/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$dm_blk_link_case/pam-login-base" \
    OVERRIDE_DIR="$dm_blk_link_case/getty.d" \
    POLKIT_RULE="$dm_blk_link_case/49-nopasswd.rules" \
    DM_STATE_FILE="$dm_blk_link_case/dm-linked" \
    DISPLAY_MANAGER_LINK="$dm_blk_link_case/no-dm-link" \
    SYSTEMD_UNIT_DIRS="$dm_blk_link_case/etc-units:$dm_blk_link_case/usr-units" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
)" || dm_blk_link_dry_rc=$?
: >"$STUB_LOG"
dm_blk_link_rc=0
dm_blk_link_out="$(dm_blk_run "$dm_blk_link_case" "$dm_blk_link_case/dm-linked")" || dm_blk_link_rc=$?
if [[ $dm_blk_link_dry_rc -ne 0 || $dm_blk_link_rc -ne 0 ]] ||
  [[ "$dm_blk_link_dry" != *"Would link sddm.service to $dm_blk_link_case/opt/sddm.service before re-enabling it."* ||
    "$dm_blk_link_dry" != *"Would re-enable display manager: sddm.service"* ||
    "$dm_blk_link_dry" != *"Would release machine login ownership"* ]] ||
  ! grep -Fxq -- "systemctl link -- $dm_blk_link_case/opt/sddm.service" "$STUB_LOG" ||
  ! grep -Fxq -- "systemctl enable sddm.service" "$STUB_LOG" ||
  [[ -e "$dm_blk_link_case/dm-linked" || -e "$dm_blk_link_case/owner/owner-uid" ]] ||
  ! cmp -s -- "$dm_blk_link_case/login" "$dm_blk_link_case/login.bak.before" ||
  [[ "$(<"$dm_blk_link_case/home/.bash_profile")" != "# original user bash_profile" ]]; then
  dm_blk_report+=" [linked: dry_rc=$dm_blk_link_dry_rc rc=$dm_blk_link_rc log=$(cat "$STUB_LOG") dry=$dm_blk_link_dry out=$dm_blk_link_out]"
fi

# 4) Symlinked DM_STATE_FILE is still unlinked without reading its target (even if malformed)
dm_blk_sym_case="$dm_blk_dir/live_symlink"
dm_blk_setup_case "$dm_blk_sym_case"
printf 'not-a-unit\n' >"$dm_blk_sym_case/target-bad"
ln -s "$dm_blk_sym_case/target-bad" "$dm_blk_sym_case/dm-symlink"
: >"$STUB_LOG"
dm_blk_sym_rc=0
dm_blk_sym_out="$(dm_blk_run "$dm_blk_sym_case" "$dm_blk_sym_case/dm-symlink")" || dm_blk_sym_rc=$?
if [[ $dm_blk_sym_rc -ne 0 || -e "$dm_blk_sym_case/dm-symlink" || -L "$dm_blk_sym_case/dm-symlink" ]] ||
  [[ "$(<"$dm_blk_sym_case/target-bad")" != "not-a-unit" || -e "$dm_blk_sym_case/owner/owner-uid" ]] ||
  grep -Eq '^systemctl (enable|link) ' "$STUB_LOG" ||
  ! cmp -s -- "$dm_blk_sym_case/login" "$dm_blk_sym_case/login.bak.before" ||
  [[ "$(<"$dm_blk_sym_case/home/.bash_profile")" != "# original user bash_profile" ]]; then
  dm_blk_report+=" [symlink: rc=$dm_blk_sym_rc log=$(cat "$STUB_LOG") out=$dm_blk_sym_out]"
fi

# 5) --keyring-only ignores directory or malformed DM_STATE_FILE and leaves non-PAM files and ownership untouched
for dm_blk_ko_kind in dir malformed; do
  dm_blk_ko_case="$dm_blk_dir/live_ko_$dm_blk_ko_kind"
  dm_blk_setup_case "$dm_blk_ko_case"
  if [[ "$dm_blk_ko_kind" == dir ]]; then
    dm_blk_ko_path="$dm_blk_ko_case/dm-dir"
    mkdir -p "$dm_blk_ko_path"
  else
    dm_blk_ko_path="$dm_blk_ko_case/dm-bad"
    printf 'not-a-unit\n' >"$dm_blk_ko_path"
  fi
  : >"$STUB_LOG"
  dm_blk_ko_rc=0
  dm_blk_ko_out="$(dm_blk_run "$dm_blk_ko_case" "$dm_blk_ko_path" --keyring-only)" || dm_blk_ko_rc=$?
  if [[ $dm_blk_ko_rc -ne 0 || -s "$STUB_LOG" || -e "$dm_blk_ko_case/pam-keyring" ]] ||
    ! cmp -s -- "$dm_blk_ko_case/login" "$dm_blk_ko_case/login.bak.before" ||
    [[ ! -f "$dm_blk_ko_case/getty.d/lightxdm-autologin.conf" || ! -f "$dm_blk_ko_case/49-nopasswd.rules" ]] ||
    ! cmp -s -- "$dm_blk_ko_case/home/.bash_profile" "$dm_blk_ko_case/bash_profile.before" ||
    [[ ! -f "$dm_blk_ko_case/home/.bash_profile.lightxdm.bak" || ! -f "$dm_blk_ko_case/owner/owner-uid" ]] ||
    [[ "$dm_blk_ko_kind" == dir && ! -d "$dm_blk_ko_path" ]] ||
    [[ "$dm_blk_ko_kind" == malformed && "$(<"$dm_blk_ko_path")" != "not-a-unit" ]]; then
    dm_blk_report+=" [keyring-only-$dm_blk_ko_kind: rc=$dm_blk_ko_rc log=$(cat "$STUB_LOG") out=$dm_blk_ko_out]"
  fi
done

if [[ -z "$dm_blk_report" ]]; then
  pass "uninstall validates DM_STATE_FILE under the owner lock before mutation while keeping linked-unit, symlink and --keyring-only behavior"
else
  fail "uninstall DM_STATE_FILE pre-mutation validation:$dm_blk_report"
fi

# Case 57: Unreadable regular dotfile backups are never restored without verifying template history;
# non-root --dry-run reports unknown-needs-root (unknown-compare-failed as root or on hash failure),
# live runs preserve the dotfile, backup, installed-dotfiles and .lightxdm-state-home, and readable
# backups preserve restore and past-template removal behavior.
unr_bak_dir="$TMP_DIR/unreadable_dotfile_bak"
unr_bak_owner_dir="$unr_bak_dir/owner"
unr_bak_owner_file="$unr_bak_owner_dir/owner-uid"
unr_bak_self_owner_dir="$unr_bak_dir/self_owner"
unr_bak_self_owner_file="$unr_bak_self_owner_dir/owner-uid"
unr_bak_fail_bin="$unr_bak_dir/bak_fail_bin"
rm -rf -- "$unr_bak_dir"
mkdir -p "$unr_bak_owner_dir" "$unr_bak_self_owner_dir" "$unr_bak_fail_bin"
chmod 755 "$unr_bak_owner_dir" "$unr_bak_self_owner_dir"
printf '999999\n' >"$unr_bak_owner_file"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$unr_bak_self_owner_file"
chmod 644 "$unr_bak_owner_file" "$unr_bak_self_owner_file"
cat >"$unr_bak_fail_bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
tmp="$(mktemp)"
trap 'rm -f -- "$tmp"' EXIT
cat >"$tmp"
if grep -Fq "LIGHTXDM_FAIL_BAK_HASH" "$tmp"; then
  echo "sha256sum: simulated backup read failure" >&2
  exit 1
fi
command -p sha256sum <"$tmp"
EOF
chmod +x "$unr_bak_fail_bin/sha256sum"

unr_bak_orig=$'# original user bash_profile\nexport ORIG_BAK=1\n'
unr_bak_edited=$'# edited user bash_profile\nexport EDITED_BAK=1\n'
unr_bak_hashfail=$'# LIGHTXDM_FAIL_BAK_HASH\nexport FAIL_HASH=1\n'
printf '%s' "$unr_bak_orig" >"$unr_bak_dir/expected.orig"
printf '%s' "$unr_bak_edited" >"$unr_bak_dir/expected.edited"
printf '%s' "$unr_bak_hashfail" >"$unr_bak_dir/expected.hashfail"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$unr_bak_dir/expected.stock"

unr_bak_run_dry() {
  local script="$1" home="$2" extra_path="$3" err_file="$4"
  shift 4
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$home" TARGET_HOME="$home" \
    MACHINE_OWNER_FILE="$unr_bak_self_owner_file" \
    PATH="${extra_path:+$extra_path:}$STUB_BIN:$PATH" \
    LOGIN_FILE="$unr_bak_dir/missing-login" \
    GNOME_SESSION_TYPE_DEST="$unr_bak_dir/missing-gnome" \
    PAM_KEYRING_STATE="$unr_bak_dir/missing-kr" \
    PAM_LOGIN_BASE_STATE="$unr_bak_dir/missing-base" \
    DM_STATE_FILE="$unr_bak_dir/missing-dm" \
    OVERRIDE_DIR="$unr_bak_dir/missing-getty" \
    POLKIT_RULE="$unr_bak_dir/missing-polkit" \
    bash "$script" "$@" 2>"$err_file"
}

unr_bak_report=""

# 1) Mode-000 regular .lightxdm.bak with $path present (stock and edited) and $path absent
if [[ $EUID -ne 0 ]]; then
  unr_bak_sim="$unr_bak_dir/sim_root"
  mkdir -p "$unr_bak_sim"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/uninstall.sh" >"$unr_bak_sim/uninstall.sh"
  ln -s "$REPO_ROOT/lib" "$unr_bak_sim/lib"
  ln -s "$REPO_ROOT/dotfiles" "$unr_bak_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$unr_bak_sim/enable-autologin.sh"

  for unr_bak_case in present-stock present-edited absent; do
    ub_home="$unr_bak_dir/mode000_${unr_bak_case}_home"
    ub_state="$unr_bak_dir/mode000_${unr_bak_case}_state"
    mkdir -p "$ub_home" "$ub_state/lightxdm"
    printf '%s\n' "$ub_state" >"$ub_home/.lightxdm-state-home"
    printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
      >"$ub_state/lightxdm/installed-dotfiles"
    if [[ "$unr_bak_case" == present-stock ]]; then
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_home/.bash_profile"
      ub_expected="$unr_bak_dir/expected.stock"
      ub_left="$ub_home/.bash_profile and $ub_home/.bash_profile.lightxdm.bak"
    elif [[ "$unr_bak_case" == present-edited ]]; then
      printf '%s' "$unr_bak_edited" >"$ub_home/.bash_profile"
      ub_expected="$unr_bak_dir/expected.edited"
      ub_left="$ub_home/.bash_profile and $ub_home/.bash_profile.lightxdm.bak"
    else
      ub_expected=""
      ub_left="$ub_home/.bash_profile.lightxdm.bak"
    fi
    printf '%s' "$unr_bak_orig" >"$ub_home/.bash_profile.lightxdm.bak"
    chmod 000 -- "$ub_home/.bash_profile.lightxdm.bak"

    set +e
    ub_dry_out="$(unr_bak_run_dry "$REPO_ROOT/uninstall.sh" "$ub_home" "" "$unr_bak_dir/${unr_bak_case}.dry.err" --dry-run)"
    ub_dry_rc=$?
    ub_json_out="$(unr_bak_run_dry "$REPO_ROOT/uninstall.sh" "$ub_home" "" "$unr_bak_dir/${unr_bak_case}.json.err" --dry-run --json)"
    ub_json_rc=$?
    ub_root_json_out="$(unr_bak_run_dry "$unr_bak_sim/uninstall.sh" "$ub_home" "" "$unr_bak_dir/${unr_bak_case}.root.err" --dry-run --json)"
    ub_root_json_rc=$?
    set -e
    ub_dry_err="$(cat "$unr_bak_dir/${unr_bak_case}.dry.err")"
    if [[ $ub_dry_rc -ne 0 ]] ||
      [[ "$ub_dry_err" != *"Warning: Cannot read $ub_home/.bash_profile.lightxdm.bak to compare against lightXDM templates; leaving $ub_left untouched."* ]] ||
      [[ "$ub_dry_out" != *"Skipped check on $ub_home/.bash_profile.lightxdm.bak (unreadable without root)."* ]] ||
      [[ "$ub_dry_out" == *"Would restore $ub_home/.bash_profile from backup."* ]] ||
      [[ "$ub_dry_out" == *"Would remove $ub_home/.lightxdm-state-home."* ]] ||
      [[ "$ub_dry_out" == *"Would release machine login ownership"* ]]; then
      unr_bak_report+=" [$unr_bak_case-dry: rc=$ub_dry_rc err=$ub_dry_err out=$ub_dry_out]"
    fi

    if [[ $ub_json_rc -ne 0 || -s "$unr_bak_dir/${unr_bak_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, left = sys.argv[2], sys.argv[3]
assert d["needs_root"] is True, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
bp = dots[".bash_profile"]
assert bp["action"] == "unknown-needs-root", bp
assert bp["remove_past_backup"] is False, bp
assert bp["remove_absent_marker"] is False, bp
assert bp["edited_backup"] is None, bp
assert any(f"{home}/.bash_profile.lightxdm.bak" in w and f"leaving {left} untouched" in w for w in d["warnings"]), d["warnings"]
assert not any(f"Would restore {home}/.bash_profile" in a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
assert d["state_files"]["status"] == "keep", d["state_files"]
sfiles = {x["name"]: x["status"] for x in d["state_files"]["files"]}
assert sfiles["installed-dotfiles"] == "keep", sfiles
assert sfiles.get(".lightxdm-state-home") != "remove", sfiles
' "$ub_json_out" "$ub_home" "$ub_left"; }; then
      unr_bak_report+=" [$unr_bak_case-json: rc=$ub_json_rc err=$(cat "$unr_bak_dir/${unr_bak_case}.json.err") out=$ub_json_out]"
    fi

    if [[ $ub_root_json_rc -ne 0 || -s "$unr_bak_dir/${unr_bak_case}.root.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".bash_profile"]["action"] == "unknown-compare-failed", dots[".bash_profile"]
assert not any(f"Would restore {home}/.bash_profile" in a for a in d["actions"]), d["actions"]
' "$ub_root_json_out" "$ub_home"; }; then
      unr_bak_report+=" [$unr_bak_case-root-json: rc=$ub_root_json_rc err=$(cat "$unr_bak_dir/${unr_bak_case}.root.err") out=$ub_root_json_out]"
    fi

    set +e
    # shellcheck disable=SC2016  # expand inside the child shell
    ub_live_out="$(
      env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$ub_home" TARGET_HOME="$ub_home" \
        bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" \
        2>"$unr_bak_dir/${unr_bak_case}.live.err"
    )"
    ub_live_rc=$?
    ub_cli_out="$(
      env -u TARGET_HOME -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$ub_home" \
        MACHINE_OWNER_FILE="$unr_bak_owner_file" \
        bash "$REPO_ROOT/uninstall.sh" 2>"$unr_bak_dir/${unr_bak_case}.cli.err"
    )"
    ub_cli_rc=$?
    set -e
    ub_live_err="$(cat "$unr_bak_dir/${unr_bak_case}.live.err")"
    ub_cli_err="$(cat "$unr_bak_dir/${unr_bak_case}.cli.err")"
    ub_bak_mode="$(stat -c '%a' -- "$ub_home/.bash_profile.lightxdm.bak" 2>/dev/null || true)"
    chmod 600 -- "$ub_home/.bash_profile.lightxdm.bak" 2>/dev/null || true

    if [[ $ub_live_rc -eq 0 || $ub_cli_rc -eq 0 ]] ||
      [[ "$ub_live_err" != *"Warning: Cannot compare $ub_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $ub_left untouched."* ]] ||
      [[ "$ub_cli_err" != *"Warning: Cannot compare $ub_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $ub_left untouched."* ]] ||
      [[ "$ub_cli_out" == *"Home uninstall complete."* ]] ||
      [[ "$ub_bak_mode" != "0" ]] ||
      ! cmp -s -- "$ub_home/.bash_profile.lightxdm.bak" "$unr_bak_dir/expected.orig" ||
      compgen -G "$ub_home/.bash_profile.lightxdm-edited*" >/dev/null ||
      [[ ! -f "$ub_state/lightxdm/installed-dotfiles" || ! -f "$ub_home/.lightxdm-state-home" ]] ||
      { [[ -n "$ub_expected" ]] && ! cmp -s -- "$ub_home/.bash_profile" "$ub_expected"; } ||
      { [[ -z "$ub_expected" ]] && { [[ -e "$ub_home/.bash_profile" || -L "$ub_home/.bash_profile" ]]; }; }; then
      unr_bak_report+=" [$unr_bak_case-live: live_rc=$ub_live_rc cli_rc=$ub_cli_rc mode=$ub_bak_mode live_err=$ub_live_err cli_err=$ub_cli_err live_out=$ub_live_out cli_out=$ub_cli_out]"
    fi
  done
fi

# 2) Hash failure on a readable regular .lightxdm.bak reports unknown-compare-failed (not needs-root) and leaves files untouched
for unr_bak_hf_case in present absent; do
  ub_hf_home="$unr_bak_dir/hashfail_${unr_bak_hf_case}_home"
  ub_hf_state="$unr_bak_dir/hashfail_${unr_bak_hf_case}_state"
  mkdir -p "$ub_hf_home" "$ub_hf_state/lightxdm"
  printf '%s\n' "$ub_hf_state" >"$ub_hf_home/.lightxdm-state-home"
  printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
    >"$ub_hf_state/lightxdm/installed-dotfiles"
  if [[ "$unr_bak_hf_case" == present ]]; then
    cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_hf_home/.bash_profile"
    ub_hf_left="$ub_hf_home/.bash_profile and $ub_hf_home/.bash_profile.lightxdm.bak"
  else
    ub_hf_left="$ub_hf_home/.bash_profile.lightxdm.bak"
  fi
  printf '%s' "$unr_bak_hashfail" >"$ub_hf_home/.bash_profile.lightxdm.bak"

  set +e
  ub_hf_json="$(unr_bak_run_dry "$REPO_ROOT/uninstall.sh" "$ub_hf_home" "$unr_bak_fail_bin" "$unr_bak_dir/hf_${unr_bak_hf_case}.json.err" --dry-run --json)"
  ub_hf_json_rc=$?
  # shellcheck disable=SC2016  # expand inside the child shell
  ub_hf_live_out="$(
    env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$ub_hf_home" TARGET_HOME="$ub_hf_home" \
      PATH="$unr_bak_fail_bin:$STUB_BIN:$PATH" \
      bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" \
      2>"$unr_bak_dir/hf_${unr_bak_hf_case}.live.err"
  )"
  ub_hf_live_rc=$?
  set -e
  ub_hf_live_err="$(cat "$unr_bak_dir/hf_${unr_bak_hf_case}.live.err")"

  if [[ $ub_hf_json_rc -ne 0 || -s "$unr_bak_dir/hf_${unr_bak_hf_case}.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".bash_profile"]["action"] == "unknown-compare-failed", dots[".bash_profile"]
assert not any(f"Would restore {home}/.bash_profile" in a for a in d["actions"]), d["actions"]
assert d["state_files"]["status"] == "keep", d["state_files"]
' "$ub_hf_json" "$ub_hf_home"; } ||
    [[ $ub_hf_live_rc -eq 0 ]] ||
    [[ "$ub_hf_live_err" != *"Warning: Cannot compare $ub_hf_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $ub_hf_left untouched."* ]] ||
    ! cmp -s -- "$ub_hf_home/.bash_profile.lightxdm.bak" "$unr_bak_dir/expected.hashfail" ||
    [[ ! -f "$ub_hf_state/lightxdm/installed-dotfiles" || ! -f "$ub_hf_home/.lightxdm-state-home" ]] ||
    { [[ "$unr_bak_hf_case" == present ]] && ! cmp -s -- "$ub_hf_home/.bash_profile" "$unr_bak_dir/expected.stock"; } ||
    { [[ "$unr_bak_hf_case" == absent ]] && { [[ -e "$ub_hf_home/.bash_profile" || -L "$ub_hf_home/.bash_profile" ]]; }; }; then
    unr_bak_report+=" [hashfail-$unr_bak_hf_case: json_rc=$ub_hf_json_rc live_rc=$ub_hf_live_rc err=$ub_hf_live_err out=$ub_hf_live_out json=$ub_hf_json]"
  fi
done

# 3) Readable backups keep existing restore and past-template removal behavior (present and absent)
for unr_bak_ok_case in restore-present restore-absent past-present past-absent; do
  ub_ok_home="$unr_bak_dir/ok_${unr_bak_ok_case}_home"
  ub_ok_state="$unr_bak_dir/ok_${unr_bak_ok_case}_state"
  mkdir -p "$ub_ok_home" "$ub_ok_state/lightxdm"
  printf '%s\n' "$ub_ok_state" >"$ub_ok_home/.lightxdm-state-home"
  printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
    >"$ub_ok_state/lightxdm/installed-dotfiles"
  case "$unr_bak_ok_case" in
    restore-present)
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_ok_home/.bash_profile"
      printf '%s' "$unr_bak_orig" >"$ub_ok_home/.bash_profile.lightxdm.bak"
      ub_ok_want_action="restore-from-backup"
      ub_ok_want_rm_past="False"
      ;;
    restore-absent)
      printf '%s' "$unr_bak_orig" >"$ub_ok_home/.bash_profile.lightxdm.bak"
      ub_ok_want_action="restore-from-backup"
      ub_ok_want_rm_past="False"
      ;;
    past-present)
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_ok_home/.bash_profile"
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_ok_home/.bash_profile.lightxdm.bak"
      ub_ok_want_action="remove"
      ub_ok_want_rm_past="True"
      ;;
    past-absent)
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_ok_home/.bash_profile.lightxdm.bak"
      ub_ok_want_action="remove-markers"
      ub_ok_want_rm_past="True"
      ;;
  esac

  set +e
  ub_ok_json="$(unr_bak_run_dry "$REPO_ROOT/uninstall.sh" "$ub_ok_home" "" "$unr_bak_dir/ok_${unr_bak_ok_case}.json.err" --dry-run --json)"
  ub_ok_json_rc=$?
  # shellcheck disable=SC2016  # expand inside the child shell
  ub_ok_live="$(
    env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$ub_ok_home" TARGET_HOME="$ub_ok_home" \
      bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1
  )"
  ub_ok_live_rc=$?
  set -e

  if [[ $ub_ok_json_rc -ne 0 || -s "$unr_bak_dir/ok_${unr_bak_ok_case}.json.err" || $ub_ok_live_rc -ne 0 ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_action, want_rm_past = sys.argv[2], sys.argv[3] == "True"
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
bp = dots[".bash_profile"]
assert bp["action"] == want_action, bp
assert bp["remove_past_backup"] is want_rm_past, bp
' "$ub_ok_json" "$ub_ok_want_action" "$ub_ok_want_rm_past"; } ||
    [[ -e "$ub_ok_home/.bash_profile.lightxdm.bak" || -e "$ub_ok_state/lightxdm/installed-dotfiles" || -e "$ub_ok_home/.lightxdm-state-home" ]] ||
    { [[ "$unr_bak_ok_case" == restore-* ]] && ! cmp -s -- "$ub_ok_home/.bash_profile" "$unr_bak_dir/expected.orig"; } ||
    { [[ "$unr_bak_ok_case" == past-* ]] && { [[ -e "$ub_ok_home/.bash_profile" || -L "$ub_ok_home/.bash_profile" ]]; }; }; then
    unr_bak_report+=" [ok-$unr_bak_ok_case: json_rc=$ub_ok_json_rc live_rc=$ub_ok_live_rc live=$ub_ok_live json=$ub_ok_json]"
  fi
done

if [[ -z "$unr_bak_report" ]]; then
  pass "uninstall refuses restoring unreadable dotfile backups while preserving readable restore and past-template removal"
else
  fail "uninstall unreadable dotfile backup handling:$unr_bak_report"
fi

# Case 58: Dry-run previews propagate home access failures (unsearchable ~/.config or
# ~/.config/autostart, unreadable installed-dotfiles, and unsearchable state_dir) so
# installed-dotfiles, .lightxdm-state-home and machine login ownership stay preserved,
# while accessible homes keep existing preview output and JSON schemas unchanged.
inacc_dir="$TMP_DIR/dry_inaccessible_home"
inacc_owner_dir="$inacc_dir/owner"
inacc_owner_file="$inacc_owner_dir/owner-uid"
rm -rf -- "$inacc_dir"
mkdir -p "$inacc_owner_dir"
chmod 755 "$inacc_owner_dir"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$inacc_owner_file"
chmod 644 "$inacc_owner_file"

inacc_run_dry() {
  local home="$1" err_file="$2"
  shift 2
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$home" TARGET_HOME="$home" \
    MACHINE_OWNER_FILE="$inacc_owner_file" \
    PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$inacc_dir/missing-login" \
    GNOME_SESSION_TYPE_DEST="$inacc_dir/missing-gnome" \
    PAM_KEYRING_STATE="$inacc_dir/missing-kr" \
    PAM_LOGIN_BASE_STATE="$inacc_dir/missing-base" \
    DM_STATE_FILE="$inacc_dir/missing-dm" \
    OVERRIDE_DIR="$inacc_dir/missing-getty" \
    POLKIT_RULE="$inacc_dir/missing-polkit" \
    bash "$REPO_ROOT/uninstall.sh" "$@" 2>"$err_file"
}

inacc_report=""

if [[ $EUID -ne 0 ]]; then
  for inacc_case in config-dir autostart-dir installed-dotfiles state-dir; do
    inacc_home="$inacc_dir/${inacc_case}_home"
    inacc_state="$inacc_dir/${inacc_case}_state"
    mkdir -p "$inacc_home/.config/autostart" "$inacc_state/lightxdm"
    printf '%s\n' "$inacc_state" >"$inacc_home/.lightxdm-state-home"
    printf '0000000000000000000000000000000000000000000000000000000000000000  .config/autostart/lightxdm-gpg-agent-tty.desktop\n' \
      >"$inacc_state/lightxdm/installed-dotfiles"
    cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" \
      "$inacc_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"

    case "$inacc_case" in
      config-dir)
        inacc_restore_path="$inacc_home/.config"
        inacc_restore_mode=755
        inacc_want_state_status=keep
        inacc_want_record_status=keep
        inacc_want_dotfile_action=unknown-needs-root
        ;;
      autostart-dir)
        inacc_restore_path="$inacc_home/.config/autostart"
        inacc_restore_mode=755
        inacc_want_state_status=keep
        inacc_want_record_status=keep
        inacc_want_dotfile_action=unknown-needs-root
        ;;
      installed-dotfiles)
        inacc_restore_path="$inacc_state/lightxdm/installed-dotfiles"
        inacc_restore_mode=600
        inacc_want_state_status=keep
        inacc_want_record_status=keep
        inacc_want_dotfile_action=remove
        ;;
      state-dir)
        inacc_restore_path="$inacc_state/lightxdm"
        inacc_restore_mode=755
        inacc_want_state_status=unknown-needs-root
        inacc_want_record_status=unknown-needs-root
        inacc_want_dotfile_action=remove
        ;;
    esac
    chmod 000 -- "$inacc_restore_path"

    set +e
    inacc_dry_out="$(inacc_run_dry "$inacc_home" "$inacc_dir/${inacc_case}.dry.err" --dry-run)"
    inacc_dry_rc=$?
    inacc_json_out="$(inacc_run_dry "$inacc_home" "$inacc_dir/${inacc_case}.json.err" --dry-run --json)"
    inacc_json_rc=$?
    # shellcheck disable=SC2016  # expand inside the child shell
    inacc_live_out="$(
      env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$inacc_home" TARGET_HOME="$inacc_home" \
        bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1
    )"
    inacc_live_rc=$?
    inacc_helper_out=""
    if [[ "$inacc_case" == state-dir ]]; then
      # shellcheck disable=SC2016  # expand inside the child shell
      inacc_helper_out="$(
        env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
          HOME="$inacc_home" TARGET_HOME="$inacc_home" \
          bash -c '
            source "$1/uninstall.sh"
            DRY_RUN_JSON=1
            DRY_NEEDS_ROOT=false
            DRY_STATE_FILE_JSON=()
            set +e
            cleanup_home_state_dir 1 absent "$2" 0
            rc=$?
            printf "%d|%s|%s|%s|%d\n" "$rc" "$DRY_NEEDS_ROOT" "$DRY_STATE_DIR_STATUS" "$DRY_STATE_DIR_REMOVE" "${#DRY_STATE_FILE_JSON[@]}"
          ' _ "$REPO_ROOT" "$inacc_state/lightxdm" 2>/dev/null
      )"
    fi
    set -e
    chmod "$inacc_restore_mode" -- "$inacc_restore_path"
    inacc_dry_err="$(cat "$inacc_dir/${inacc_case}.dry.err")"

    if [[ $inacc_dry_rc -ne 0 ]] ||
      [[ "$inacc_dry_out" == *"Would remove $inacc_state/lightxdm/installed-dotfiles."* ]] ||
      [[ "$inacc_dry_out" == *"Would remove $inacc_home/.lightxdm-state-home."* ]] ||
      [[ "$inacc_dry_out" == *"Would release machine login ownership after a successful uninstall."* ]] ||
      { [[ "$inacc_want_record_status" == keep ]] &&
        [[ "$inacc_dry_out" != *"Would keep $inacc_state/lightxdm/installed-dotfiles for retry."* ]]; } ||
      { [[ "$inacc_case" == config-dir || "$inacc_case" == autostart-dir ]] &&
        [[ "$inacc_dry_out" != *"Skipped check on $inacc_home/.config/autostart/lightxdm-gpg-agent-tty.desktop (parent directory unsearchable without root)."* ]]; } ||
      { [[ "$inacc_case" == installed-dotfiles ]] &&
        [[ "$inacc_dry_err" != *"Warning: Cannot read $inacc_state/lightxdm/installed-dotfiles to locate installed GPG autostart entries."* ]]; } ||
      { [[ "$inacc_case" == state-dir ]] &&
        [[ "$inacc_dry_err" != *"Warning: Cannot read $inacc_state/lightxdm; skipping state file lookup."* ]]; }; then
      inacc_report+=" [$inacc_case-dry: rc=$inacc_dry_rc err=$inacc_dry_err out=$inacc_dry_out]"
    fi

    if [[ $inacc_json_rc -ne 0 || -s "$inacc_dir/${inacc_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state, case_name = sys.argv[2], sys.argv[3], sys.argv[4]
want_state, want_rec, want_df = sys.argv[5], sys.argv[6], sys.argv[7]
assert d["needs_root"] is True, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".config/autostart/lightxdm-gpg-agent-tty.desktop"]["action"] == want_df, dots
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm", sf
assert sf["status"] == want_state, sf
assert sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == want_rec, sfiles
assert sfiles.get(".lightxdm-state-home") != "remove", sfiles
if case_name == "state-dir":
    for name in ("installed-shell-hooks", "startx-attempts", "install-choices", "installed-dotfiles"):
        assert sfiles[name] == "unknown-needs-root", sfiles
assert not any(f"Would remove {state}/lightxdm/installed-dotfiles." == a for a in d["actions"]), d["actions"]
assert not any(f"Would remove {home}/.lightxdm-state-home." == a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$inacc_json_out" "$inacc_home" "$inacc_state" "$inacc_case" \
        "$inacc_want_state_status" "$inacc_want_record_status" "$inacc_want_dotfile_action"; }; then
      inacc_report+=" [$inacc_case-json: rc=$inacc_json_rc err=$(cat "$inacc_dir/${inacc_case}.json.err") out=$inacc_json_out]"
    fi

    if [[ "$inacc_case" == state-dir && "$inacc_helper_out" != "1|true|unknown-needs-root|false|3" ]]; then
      inacc_report+=" [state-dir-helper: out=$inacc_helper_out]"
    fi

    if [[ $inacc_live_rc -eq 0 ]] ||
      [[ ! -f "$inacc_state/lightxdm/installed-dotfiles" || ! -f "$inacc_home/.lightxdm-state-home" ]]; then
      inacc_report+=" [$inacc_case-live: rc=$inacc_live_rc out=$inacc_live_out]"
    fi
  done
fi

# Accessible home control case: preview output and JSON schema remain unchanged.
inacc_ok_home="$inacc_dir/accessible_home"
inacc_ok_state="$inacc_dir/accessible_state"
mkdir -p "$inacc_ok_home/.config/autostart" "$inacc_ok_state/lightxdm"
printf '%s\n' "$inacc_ok_state" >"$inacc_ok_home/.lightxdm-state-home"
printf '0000000000000000000000000000000000000000000000000000000000000000  .config/autostart/lightxdm-gpg-agent-tty.desktop\n' \
  >"$inacc_ok_state/lightxdm/installed-dotfiles"
cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" \
  "$inacc_ok_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"

set +e
inacc_ok_dry_out="$(inacc_run_dry "$inacc_ok_home" "$inacc_dir/ok.dry.err" --dry-run)"
inacc_ok_dry_rc=$?
inacc_ok_json_out="$(inacc_run_dry "$inacc_ok_home" "$inacc_dir/ok.json.err" --dry-run --json)"
inacc_ok_json_rc=$?
set -e

if [[ $inacc_ok_dry_rc -ne 0 || -s "$inacc_dir/ok.dry.err" ]] ||
  [[ "$inacc_ok_dry_out" != *"Would remove $inacc_ok_home/.config/autostart/lightxdm-gpg-agent-tty.desktop."* ]] ||
  [[ "$inacc_ok_dry_out" != *"Would remove $inacc_ok_state/lightxdm/installed-dotfiles."* ]] ||
  [[ "$inacc_ok_dry_out" != *"Would remove $inacc_ok_state/lightxdm if empty."* ]] ||
  [[ "$inacc_ok_dry_out" != *"Would remove $inacc_ok_home/.lightxdm-state-home."* ]] ||
  [[ "$inacc_ok_dry_out" != *"Would release machine login ownership after a successful uninstall."* ]]; then
  inacc_report+=" [accessible-dry: rc=$inacc_ok_dry_rc err=$(cat "$inacc_dir/ok.dry.err") out=$inacc_ok_dry_out]"
fi

if [[ $inacc_ok_json_rc -ne 0 || -s "$inacc_dir/ok.json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
state = sys.argv[2]
assert d["mode"] == "uninstall-dry-run", d
assert d["needs_root"] is False, d
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".config/autostart/lightxdm-gpg-agent-tty.desktop"]["action"] == "remove", dots
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm", sf
assert sf["status"] == "remove", sf
assert sf["remove_dir_if_empty"] is True, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "remove", sfiles
assert sfiles[".lightxdm-state-home"] == "remove", sfiles
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$inacc_ok_json_out" "$inacc_ok_state"; }; then
  inacc_report+=" [accessible-json: rc=$inacc_ok_json_rc err=$(cat "$inacc_dir/ok.json.err") out=$inacc_ok_json_out]"
fi

if [[ -z "$inacc_report" ]]; then
  pass "uninstall --dry-run keeps state records and ownership when home paths are inaccessible and preserves accessible preview output"
else
  fail "uninstall --dry-run inaccessible home path handling:$inacc_report"
fi

# Case 59: Root --dry-run [--json] stops before home cleanup when shared login state is present
# without a valid owner record, matching live root uninstall while preserving non-root and
# clean-machine root previews.
uop_dir="$TMP_DIR/root_unowned_preview"
rm -rf -- "$uop_dir"
mkdir -p "$uop_dir/home/.local/state/lightxdm" "$uop_dir/owner" "$uop_dir/shared/getty.d" "$uop_dir/empty/getty.d"
chmod 755 -- "$uop_dir/owner"

cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$uop_dir/home/.bash_profile"
cat >"$uop_dir/home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
printf 'de=i3\nno_packages=1\n' >"$uop_dir/home/.local/state/lightxdm/install-choices"

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
  >"$uop_dir/shared/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
  'auth       optional   pam_gnome_keyring.so' \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$uop_dir/shared/login"
printf 'gnome\n' >"$uop_dir/shared/pam-keyring"
printf 'sddm.service\n' >"$uop_dir/shared/dm-state"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
  >"$uop_dir/shared/getty.d/lightxdm-autologin.conf"
cp -- "$POLKIT_RULE_SRC" "$uop_dir/shared/49-nopasswd.rules"
cp -- "$uop_dir/shared/login.lightxdm.bak" "$uop_dir/empty/login"

uop_root_runner=()
uop_root_script="$REPO_ROOT/uninstall.sh"
if [[ $EUID -eq 0 ]]; then
  uop_root_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  uop_root_runner=(unshare -r bash)
else
  # Exercise the root dry-run owner guard when unshare -r is unavailable, as Case 56 does.
  uop_sim="$uop_dir/sim"
  mkdir -p "$uop_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/uninstall.sh" >"$uop_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/common.sh" >"$uop_sim/lib/common.sh"
  ln -s "$REPO_ROOT/dotfiles" "$uop_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$uop_sim/enable-autologin.sh"
  uop_root_runner=(bash)
  uop_root_script="$uop_sim/uninstall.sh"
fi
printf -v uop_cmd_install 'bash %q' "${uop_root_script%/*}/install.sh"

uop_run() {
  local mode="$1" state_root="$2" owner_file="$3" err_file="$4" target_home="$5"
  shift 5
  local -a runner=(bash)
  local script="$REPO_ROOT/uninstall.sh"
  if [[ "$mode" == root ]]; then
    runner=("${uop_root_runner[@]}")
    script="$uop_root_script"
  fi
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$uop_dir/home" TARGET_HOME="$target_home" \
    MACHINE_OWNER_FILE="$owner_file" \
    PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$state_root/login" \
    GNOME_SESSION_TYPE_DEST="$state_root/missing-gnome" \
    PAM_KEYRING_STATE="$state_root/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$state_root/missing-base" \
    DM_STATE_FILE="$state_root/dm-state" \
    DISPLAY_MANAGER_LINK="$state_root/no-link" \
    OVERRIDE_DIR="$state_root/getty.d" \
    POLKIT_RULE="$state_root/49-nopasswd.rules" \
    "${runner[@]}" "$script" "$@" 2>"$err_file"
}

uop_tracked_files=(
  "$uop_dir/home/.bash_profile"
  "$uop_dir/home/.zprofile"
  "$uop_dir/home/.local/state/lightxdm/install-choices"
  "$uop_dir/shared/login"
  "$uop_dir/shared/login.lightxdm.bak"
  "$uop_dir/shared/pam-keyring"
  "$uop_dir/shared/dm-state"
  "$uop_dir/shared/getty.d/lightxdm-autologin.conf"
  "$uop_dir/shared/49-nopasswd.rules"
)
uop_hashes_before="$(sha256sum -- "${uop_tracked_files[@]}")"
uop_owner_file="$uop_dir/owner/owner-uid"
uop_report=""

for uop_case in missing corrupt unsafe-mode symlink; do
  rm -f -- "$uop_owner_file" "$uop_dir/owner/target"
  case "$uop_case" in
    missing)
      uop_want_note="Machine login owner: unassigned."
      uop_want_guidance="sudo $uop_cmd_install --set-owner <user>."
      ;;
    corrupt)
      printf 'not-a-uid\n' >"$uop_owner_file"
      chmod 644 -- "$uop_owner_file"
      uop_want_note="Cannot read a single non-root UID from $uop_owner_file."
      uop_want_guidance="After correcting the owner record, run sudo $uop_cmd_install --set-owner <user>."
      ;;
    unsafe-mode)
      printf '1000\n' >"$uop_owner_file"
      chmod 666 -- "$uop_owner_file"
      uop_want_note="Unsafe machine login owner record $uop_owner_file."
      uop_want_guidance="After correcting the owner record, run sudo $uop_cmd_install --set-owner <user>."
      ;;
    symlink)
      printf '1000\n' >"$uop_dir/owner/target"
      chmod 644 -- "$uop_dir/owner/target"
      ln -s "$uop_dir/owner/target" "$uop_owner_file"
      uop_want_note="Unsafe machine login owner record $uop_owner_file."
      uop_want_guidance="After correcting the owner record, run sudo $uop_cmd_install --set-owner <user>."
      ;;
  esac

  set +e
  uop_dry_out="$(uop_run root "$uop_dir/shared" "$uop_owner_file" "$uop_dir/${uop_case}.dry.err" "$uop_dir/home" --dry-run)"
  uop_dry_rc=$?
  uop_json_out="$(uop_run root "$uop_dir/shared" "$uop_owner_file" "$uop_dir/${uop_case}.json.err" "$uop_dir/home" --dry-run --json)"
  uop_json_rc=$?
  set -e
  uop_dry_err="$(cat "$uop_dir/${uop_case}.dry.err")"
  uop_want_warn="Warning: Shared login settings are still installed without a valid owner record at $uop_owner_file. Uninstall would stop before making changes."

  if [[ $uop_dry_rc -ne 0 ]] ||
    [[ "$uop_dry_err" != *"$uop_want_warn"* ]] ||
    [[ "$uop_dry_out" != *"$uop_want_note"* || "$uop_dry_out" != *"$uop_want_guidance"* ||
      "$uop_dry_out" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uop_dry_out" == *"Would remove"* || "$uop_dry_out" == *"Skipping shared rollback"* ||
      "$uop_dry_out" == *".bash_profile"* || "$uop_dry_out" == *".zprofile"* ||
      "$uop_dry_out" == *"install-choices"* ]]; then
    uop_report+=" [root-$uop_case-dry: rc=$uop_dry_rc err=$uop_dry_err out=$uop_dry_out]"
  fi

  if [[ $uop_json_rc -ne 0 || -s "$uop_dir/${uop_case}.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, want_warn, want_note, want_guidance = sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is False, d
assert d["machine_owner_uid"] is None and d["needs_root"] is False, d
for key in ("pam", "gnome_session_type", "pam_keyring_state", "pam_login_base_state", "polkit", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
sf = d["state_files"]
assert sf["dir"] == f"{home}/.local/state/lightxdm", sf
assert sf["status"] == "kept" and sf["remove_dir_if_empty"] is False and sf["files"] == [], sf
assert d["actions"] == [], d["actions"]
assert d["warnings"] == [want_warn], d["warnings"]
assert len(d["notes"]) == 1, d["notes"]
note = d["notes"][0]
assert want_note in note and want_guidance in note and "--set-owner <user>" in note, note
assert "Then run the uninstall again from the owner\x27s account." in note, note
assert "Skipping shared rollback" not in note, note
' "$uop_json_out" "$uop_dir/home" "$uop_want_warn" "$uop_want_note" "$uop_want_guidance"; }; then
    uop_report+=" [root-$uop_case-json: rc=$uop_json_rc err=$(cat "$uop_dir/${uop_case}.json.err") out=$uop_json_out]"
  fi

  if [[ "$uop_case" == missing ]]; then
    set +e
    uop_ko_json="$(uop_run root "$uop_dir/shared" "$uop_owner_file" "$uop_dir/ko.json.err" "" --keyring-only --dry-run --json)"
    uop_ko_rc=$?
    set -e
    if [[ $uop_ko_rc -ne 0 || -s "$uop_dir/ko.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_warn, want_guidance = sys.argv[2], sys.argv[3]
assert d["keyring_only"] is True and d["target_home"] is None, d
assert d["state_files"]["dir"] is None and d["state_files"]["status"] == "kept-keyring-only", d["state_files"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [] and d["actions"] == [], d
assert d["warnings"] == [want_warn], d["warnings"]
assert len(d["notes"]) == 1 and want_guidance in d["notes"][0], d["notes"]
' "$uop_ko_json" "$uop_want_warn" "$uop_want_guidance"; }; then
      uop_report+=" [root-missing-ko-json: rc=$uop_ko_rc err=$(cat "$uop_dir/ko.json.err") out=$uop_ko_json]"
    fi
  fi
done

# Root control with no shared login state present: home cleanup preview is preserved.
rm -f -- "$uop_owner_file"
set +e
uop_empty_dry="$(uop_run root "$uop_dir/empty" "$uop_owner_file" "$uop_dir/empty.dry.err" "$uop_dir/home" --dry-run)"
uop_empty_dry_rc=$?
uop_empty_json="$(uop_run root "$uop_dir/empty" "$uop_owner_file" "$uop_dir/empty.json.err" "$uop_dir/home" --dry-run --json)"
uop_empty_json_rc=$?
set -e
if [[ $uop_empty_dry_rc -ne 0 || -s "$uop_dir/empty.dry.err" ]] ||
  [[ "$uop_empty_dry" != *"Skipping shared rollback"* ]] ||
  [[ "$uop_empty_dry" != *"Would remove $uop_dir/home/.bash_profile."* ]] ||
  [[ "$uop_empty_dry" != *"Would remove managed lightXDM TTY1 auto-start hook from $uop_dir/home/.zprofile"* ]] ||
  [[ "$uop_empty_dry" != *"Would remove $uop_dir/home/.local/state/lightxdm/install-choices."* ]]; then
  uop_report+=" [root-no-shared-dry: rc=$uop_empty_dry_rc err=$(cat "$uop_dir/empty.dry.err") out=$uop_empty_dry]"
fi
if [[ $uop_empty_json_rc -ne 0 || -s "$uop_dir/empty.json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["warnings"] == [], d["warnings"]
for key in ("pam", "gnome_session_type", "pam_keyring_state", "pam_login_base_state", "polkit", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove" and d["state_files"]["remove_dir_if_empty"] is True, d["state_files"]
' "$uop_empty_json" "$uop_dir/home"; }; then
  uop_report+=" [root-no-shared-json: rc=$uop_empty_json_rc err=$(cat "$uop_dir/empty.json.err") out=$uop_empty_json]"
fi

# Non-root control with shared login state present: home cleanup preview is preserved.
if [[ $EUID -ne 0 ]]; then
  for uop_nr_case in missing corrupt; do
    rm -f -- "$uop_owner_file"
    if [[ "$uop_nr_case" == corrupt ]]; then
      printf 'not-a-uid\n' >"$uop_owner_file"
      chmod 644 -- "$uop_owner_file"
    fi
    set +e
    uop_nr_dry="$(uop_run nonroot "$uop_dir/shared" "$uop_owner_file" "$uop_dir/nr-${uop_nr_case}.dry.err" "$uop_dir/home" --dry-run)"
    uop_nr_dry_rc=$?
    uop_nr_json="$(uop_run nonroot "$uop_dir/shared" "$uop_owner_file" "$uop_dir/nr-${uop_nr_case}.json.err" "$uop_dir/home" --dry-run --json)"
    uop_nr_json_rc=$?
    set -e
    if [[ $uop_nr_dry_rc -ne 0 || -s "$uop_dir/nr-${uop_nr_case}.dry.err" ]] ||
      [[ "$uop_nr_dry" != *"Skipping shared rollback"* ]] ||
      [[ "$uop_nr_dry" != *"Would remove $uop_dir/home/.bash_profile."* ]] ||
      [[ "$uop_nr_dry" != *"Would remove $uop_dir/home/.local/state/lightxdm/install-choices."* ]]; then
      uop_report+=" [nonroot-$uop_nr_case-dry: rc=$uop_nr_dry_rc err=$(cat "$uop_dir/nr-${uop_nr_case}.dry.err") out=$uop_nr_dry]"
    fi
    if [[ $uop_nr_json_rc -ne 0 || -s "$uop_dir/nr-${uop_nr_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["warnings"] == [], d["warnings"]
for key in ("pam", "gnome_session_type", "pam_keyring_state", "pam_login_base_state", "polkit", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove" and d["state_files"]["remove_dir_if_empty"] is True, d["state_files"]
' "$uop_nr_json" "$uop_dir/home"; }; then
      uop_report+=" [nonroot-$uop_nr_case-json: rc=$uop_nr_json_rc err=$(cat "$uop_dir/nr-${uop_nr_case}.json.err") out=$uop_nr_json]"
    fi
  done
fi

if [[ "$(sha256sum -- "${uop_tracked_files[@]}")" != "$uop_hashes_before" ]]; then
  uop_report+=" [files-modified]"
fi

if [[ -z "$uop_report" ]]; then
  pass "root uninstall --dry-run stops before home cleanup when shared login lacks a valid owner while preserving non-root and clean-machine previews"
else
  fail "root uninstall --dry-run unowned shared login handling:$uop_report"
fi
