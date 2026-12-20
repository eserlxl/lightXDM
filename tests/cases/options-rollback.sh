#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Installer options and later uninstall rollback cases (sourced right after uninstall.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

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
cp -R "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$custom_template_dir/"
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

# A custom shell hook record the state directory cannot take names that directory and its remedy, as the other state
# writers do: --setup-shell zsh (apply_shell_hook, run as the standalone option does after its home check) keeps the
# hook and warns, and --setup-shell remove refuses before touching the hook. A directory that is fine keeps the plain
# warning, and $XDG_STATE_HOME at / (owned by root) gets the XDG_STATE_HOME advice instead of a chmod of /. The
# --setup-shell paths only write files, so zsh need not be installed.
if [[ $EUID -ne 0 ]]; then
  shrec_dir="$TMP_DIR/shell_hook_record_dir"
  shrec_home="$shrec_dir/home"
  shrec_state="$shrec_dir/state"
  shrec_file="$shrec_state/lightxdm/installed-shell-hooks"
  shrec_hook="$shrec_home/zsh/.zprofile"
  shrec_report=""
  rm -rf -- "$shrec_dir"
  mkdir -p -- "$shrec_home/zsh" "$shrec_state/lightxdm"
  printf -v shrec_fix 'chmod u+rwx -- %q' "$shrec_state/lightxdm"
  shrec_want="Cannot search or write $shrec_state/lightxdm for $shrec_file; fix permissions on $shrec_state/lightxdm ($shrec_fix) and re-run."
  shrec_run() {
    (
      exec 2>&1
      export HOME="$shrec_home" XDG_STATE_HOME="$1" ZDOTDIR="$shrec_home/zsh"
      apply_shell_hook "$2"
    )
  }

  # Read-only state directory: the hook lands, the record does not, and the warning gives the chmod.
  chmod 500 -- "$shrec_state/lightxdm"
  shrec_rc=0
  shrec_out="$(shrec_run "$shrec_state" zsh)" || shrec_rc=$?
  chmod 700 -- "$shrec_state/lightxdm"
  if [[ $shrec_rc -ne 0 || ! -f "$shrec_hook" || -e "$shrec_file" ||
    "$shrec_out" != *"=> WARNING: Could not save custom shell hook path in $shrec_file: $shrec_want"* ]]; then
    shrec_report+=" [setup-ro rc=$shrec_rc out=$shrec_out]"
  fi

  # Writable state directory: the success path records the hook path alone and warns about nothing.
  shrec_rc=0
  shrec_out="$(shrec_run "$shrec_state" zsh)" || shrec_rc=$?
  if [[ $shrec_rc -ne 0 || "$shrec_out" == *"WARNING:"* ]] || ! cmp -s -- "$shrec_file" <(printf 'zsh/.zprofile\n'); then
    shrec_report+=" [setup-ok rc=$shrec_rc out=$shrec_out]"
  fi

  # Unreadable record in a writable directory: the directory is fine, so the warning stays the generic one.
  chmod 000 -- "$shrec_file"
  shrec_rc=0
  shrec_out="$(shrec_run "$shrec_state" zsh)" || shrec_rc=$?
  chmod 644 -- "$shrec_file"
  if [[ $shrec_rc -ne 0 || "$shrec_out" != *"=> WARNING: Could not save custom shell hook path in $shrec_file."* ||
    "$shrec_out" == *"Cannot search or write"* ]]; then
    shrec_report+=" [setup-unreadable rc=$shrec_rc out=$shrec_out]"
  fi

  # --setup-shell remove with the hook recorded and a read-only state directory refuses with the same remedy.
  shrec_hook_sum="$(sha256sum <"$shrec_hook")"
  chmod 500 -- "$shrec_state/lightxdm"
  shrec_rc=0
  shrec_out="$(shrec_run "$shrec_state" remove)" || shrec_rc=$?
  chmod 700 -- "$shrec_state/lightxdm"
  if [[ $shrec_rc -ne 1 || "$shrec_out" != *"=> $shrec_want"* || "$(sha256sum <"$shrec_hook")" != "$shrec_hook_sum" ]] ||
    ! cmp -s -- "$shrec_file" <(printf 'zsh/.zprofile\n'); then
    shrec_report+=" [remove-ro rc=$shrec_rc out=$shrec_out]"
  fi

  # Writable again: remove drops the hook and its now-empty record.
  shrec_rc=0
  shrec_out="$(shrec_run "$shrec_state" remove)" || shrec_rc=$?
  if [[ $shrec_rc -ne 0 || -e "$shrec_file" ]] || grep -Fq -- "lightXDM TTY1 auto-start" "$shrec_hook" 2>/dev/null; then
    shrec_report+=" [remove-ok rc=$shrec_rc out=$shrec_out]"
  fi

  # A user namespace that maps / to the test user would let perm_fix offer a chmod, so that host skips this row.
  if [[ ! -w / && ! -O / && ! -e /lightxdm && ! -L /lightxdm ]]; then
    rm -f -- "$shrec_hook"
    shrec_rc=0
    shrec_out="$(shrec_run / zsh)" || shrec_rc=$?
    if [[ $shrec_rc -ne 0 || "$shrec_out" == *"fix permissions on /"* ||
      "$shrec_out" != *"=> WARNING: Could not save custom shell hook path in //lightxdm/installed-shell-hooks: Cannot search or write / (owned by root) for //lightxdm/installed-shell-hooks; point XDG_STATE_HOME at a directory you can write, then re-run."* ]]; then
      shrec_report+=" [setup-root-state rc=$shrec_rc out=$shrec_out]"
    fi
  fi
  rm -rf -- "$shrec_dir"

  if [[ -z "$shrec_report" ]]; then
    pass "--setup-shell zsh and remove name the state directory and its remedy when the shell hook record cannot be written"
  else
    fail "--setup-shell shell hook record directory remedy:$shrec_report"
  fi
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
    cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$snippet_dir/snippet.printed"
  else
    bash "$REPO_ROOT/install.sh" --shell-snippet "$snippet_shell" >"$snippet_dir/snippet.printed"
  fi
  # The rows below and the zsh crash-loop rows source this copy, which reads an empty fixture command line.
  if ! copy_without_host_cmdline "$snippet_dir/snippet.printed" "$snippet_dir/snippet"; then
    fail "$snippet_shell TTY1 snippet copy does not read only the fixture command line"
    continue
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
  cat >"$snippet_dir/wrapper-stub" <<'EOF'
#!/bin/sh
printf 'wrapper|%s\n' "$*" >>"$HOME/wrapper.log"
exec "$@"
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

  for snippet_case in wayland relative-state paused startx_missing startx_nonexecutable fifo symlink dangling-link linked-dir hardlink read-only publish-failure return-to-shell wrapper wrapper-noexec crash-window; do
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
      return-to-shell)
        mkdir -p "$case_home/.config/lightxdm"
        : >"$case_home/.config/lightxdm/return-to-shell"
        printf '#!/bin/sh\nexit 4\n' >"$case_home/.wayland-session"
        chmod 755 "$case_home/.wayland-session"
        ;;
      wrapper|wrapper-noexec)
        mkdir -p "$case_home/.config/lightxdm"
        cp "$snippet_home/.wayland-session" "$case_home/.wayland-session"
        snippet_wrapper="$case_home/.config/lightxdm/session-wrapper"
        cp "$snippet_dir/wrapper-stub" "$snippet_wrapper"
        if [[ "$snippet_case" == wrapper ]]; then
          chmod 755 "$snippet_wrapper"
        else
          chmod 644 "$snippet_wrapper"
        fi
        ;;
      crash-window)
        mkdir -p "$case_home/.config/lightxdm"
        printf -v snippet_now '%(%s)T' -1
        printf '%s\n' "$((snippet_now - 45))" "$((snippet_now - 30))" "$((snippet_now - 15))" >"$attempts"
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
        snippet_hint_cmd="install.sh"
        if PATH="$snippet_dir/bin:/usr/bin:/bin" command -v lightxdm-install >/dev/null 2>&1; then
          snippet_hint_cmd="lightxdm-install"
        fi
        if [[ $snippet_status -eq 0 && -f "$case_home/after-source" &&
          ! -e "$case_home/session-started" && ! -e "$case_home/startx-started" && ! -e "$attempts" ]] &&
          grep -Fxq "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $snippet_hint_cmd --doctor; restore and resume: $snippet_hint_cmd --recover; read the crash log: $snippet_hint_cmd --session-log; resume without restoring dotfiles: $snippet_hint_cmd --resume-autostart" \
            "$case_home/err"; then
          pass "$snippet_title"
        else
          fail "$snippet_title (status=$snippet_status, err=$(<"$case_home/err"))"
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
      return-to-shell)
        snippet_title="$snippet_shell TTY1 snippet reports the desktop exit status and keeps the shell with return-to-shell"
        if [[ $snippet_status -eq 0 && -f "$case_home/after-source" && -f "$attempts" &&
          "$(wc -l <"$attempts")" -eq 1 ]] &&
          grep -Fxq 'Desktop session ended (status 4); this shell stays logged in on TTY1. Type exit to log out.' \
            "$case_home/out" &&
          ! grep -Fq 'session wrapper ignored' "$case_home/err"; then
          pass "$snippet_title"
        else
          fail "$snippet_title (status=$snippet_status, out=$(<"$case_home/out"), err=$(<"$case_home/err"))"
        fi
        ;;
      wrapper)
        # First the exec path, then the same wrapper as a child of the shell with return-to-shell.
        snippet_wrap_ok=1
        if [[ $snippet_status -ne 0 || ! -f "$case_home/session-started" || -e "$case_home/after-source" ||
          "$(<"$case_home/wrapper.log")" != "wrapper|$case_home/.wayland-session" ]] ||
          grep -Fq 'session wrapper ignored' "$case_home/err"; then
          snippet_wrap_ok=0
        fi
        rm -f "$case_home/session-started"
        : >"$case_home/.config/lightxdm/return-to-shell"
        run_tty1_snippet
        if [[ $snippet_status -ne 0 || ! -f "$case_home/session-started" || ! -f "$case_home/after-source" ||
          "$(<"$case_home/wrapper.log")" != "wrapper|$case_home/.wayland-session"$'\n'"wrapper|$case_home/.wayland-session" ||
          "$(wc -l <"$attempts")" -ne 2 ]] ||
          ! grep -Fxq 'Desktop session ended (status 0); this shell stays logged in on TTY1. Type exit to log out.' \
            "$case_home/out" ||
          grep -Fq 'session wrapper ignored' "$case_home/err"; then
          snippet_wrap_ok=0
        fi
        snippet_title="$snippet_shell TTY1 snippet runs ~/.config/lightxdm/session-wrapper in front of the session (exec and return-to-shell)"
        if [[ $snippet_wrap_ok -eq 1 ]]; then
          pass "$snippet_title"
        else
          fail "$snippet_title (status=$snippet_status, log=$(cat "$case_home/wrapper.log" 2>/dev/null), out=$(<"$case_home/out"), err=$(<"$case_home/err"))"
        fi
        ;;
      wrapper-noexec)
        snippet_title="$snippet_shell TTY1 snippet warns about a non-executable session wrapper and starts the session directly"
        if [[ $snippet_status -eq 0 && -f "$case_home/session-started" && ! -e "$case_home/after-source" &&
          ! -e "$case_home/wrapper.log" ]] &&
          grep -Fxq "TTY1 session wrapper ignored: $case_home/.config/lightxdm/session-wrapper must be a regular executable file you own." \
            "$case_home/err"; then
          pass "$snippet_title"
        else
          fail "$snippet_title (status=$snippet_status, err=$(<"$case_home/err"))"
        fi
        ;;
      crash-window)
        snippet_cw_ok=1
        snippet_cw_detail=""
        if [[ $snippet_status -ne 0 || ! -f "$case_home/startx-started" || -e "$case_home/after-source" ||
          -e "$case_home/.config/lightxdm/no-autostart" ]] ||
          grep -Fq 'TTY1 crash window ignored' "$case_home/err"; then
          snippet_cw_ok=0
          snippet_cw_detail+=" [default status=$snippet_status out=$(<"$case_home/out") err=$(<"$case_home/err")]"
        fi
        rm -f "$case_home/startx-started" "$case_home/after-source" "$case_home/.config/lightxdm/no-autostart"
        printf '60\n' >"$case_home/.config/lightxdm/crash-window"
        printf -v snippet_now '%(%s)T' -1
        printf '%s\n' "$((snippet_now - 45))" "$((snippet_now - 30))" "$((snippet_now - 15))" >"$attempts"
        run_tty1_snippet
        if [[ $snippet_status -ne 0 || -e "$case_home/startx-started" || ! -f "$case_home/after-source" ||
          ! -f "$case_home/.config/lightxdm/no-autostart" || -s "$attempts" ]] ||
          grep -Fq 'TTY1 crash window ignored' "$case_home/err" ||
          ! grep -Fq '3 times within 60s' "$case_home/out"; then
          snippet_cw_ok=0
          snippet_cw_detail+=" [60s status=$snippet_status out=$(<"$case_home/out") err=$(<"$case_home/err")]"
        fi
        rm -f "$case_home/startx-started" "$case_home/after-source" "$case_home/.config/lightxdm/no-autostart"
        printf '29\n' >"$case_home/.config/lightxdm/crash-window"
        printf -v snippet_now '%(%s)T' -1
        printf '%s\n' "$((snippet_now - 45))" "$((snippet_now - 30))" "$((snippet_now - 15))" >"$attempts"
        run_tty1_snippet
        if [[ $snippet_status -ne 0 || ! -f "$case_home/startx-started" || -e "$case_home/after-source" ||
          -e "$case_home/.config/lightxdm/no-autostart" ]] ||
          ! grep -Fxq "TTY1 crash window ignored: $case_home/.config/lightxdm/crash-window must be a regular file whose first line is 30 to 300 seconds; using 30s." \
            "$case_home/err"; then
          snippet_cw_ok=0
          snippet_cw_detail+=" [invalid status=$snippet_status out=$(<"$case_home/out") err=$(<"$case_home/err")]"
        fi
        snippet_title="$snippet_shell TTY1 snippet honors crash-window 60 for 15s crash cycles and falls back to 30s when absent or invalid"
        if [[ $snippet_cw_ok -eq 1 ]]; then
          pass "$snippet_title"
        else
          fail "$snippet_title:$snippet_cw_detail"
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
    # $4: file fed to stdin (default /dev/null). $5: snippet copy to source (default $zsh_snippet).
    local custom_state="${1:-}" run_path="${2:-$zsh_bin:/usr/bin:/bin}" pre_source="${3:-}"
    local stdin_file="${4:-/dev/null}" snippet_file="${5:-$zsh_snippet}"
    local err_file="$zsh_home/zsh.err"
    : >"$zsh_home/zsh.log"
    rm -f "$err_file" "$zsh_home/after-source"
    zsh_status=0
    if [[ -n "$custom_state" ]]; then
      # shellcheck disable=SC2016  # expand inside child zsh
      zsh_out="$(timeout 20 env -i HOME="$zsh_home" PATH="$run_path" TERM=dumb XDG_STATE_HOME="$custom_state" \
        "$zsh_path" -f -o interactive -o NO_UNSET -o NO_CLOBBER -o SH_WORD_SPLIT +m \
        -c 'exec 2>|"$HOME/zsh.err"; '"$pre_source"' source "$1"; print -r -- "after|${(j:,:)${(k)parameters[(I)_lightxdm_*]}}"' zsh "$snippet_file" <"$stdin_file")" || zsh_status=$?
    else
      # shellcheck disable=SC2016  # expand inside child zsh
      zsh_out="$(timeout 20 env -i HOME="$zsh_home" PATH="$run_path" TERM=dumb \
        "$zsh_path" -f -o interactive -o NO_UNSET -o NO_CLOBBER -o SH_WORD_SPLIT +m \
        -c 'exec 2>|"$HOME/zsh.err"; '"$pre_source"' source "$1"; print -r -- "after|${(j:,:)${(k)parameters[(I)_lightxdm_*]}}"' zsh "$snippet_file" <"$stdin_file")" || zsh_status=$?
    fi
    zsh_log="$(cat "$zsh_home/zsh.log")"
    zsh_err="$(cat "$err_file" 2>/dev/null || true)"
  }

  zsh_host_cmd="install.sh"
  if PATH="$zsh_bin:/usr/bin:/bin" command -v lightxdm-install >/dev/null 2>&1; then
    zsh_host_cmd="lightxdm-install"
  fi
  zsh_pause_msg="TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $zsh_host_cmd --doctor; read the crash log: $zsh_host_cmd --session-log; resume without restoring dotfiles: $zsh_host_cmd --resume-autostart"
  zsh_attempts="$zsh_home/.local/state/lightxdm/startx-attempts"
  mkdir -p "${zsh_attempts%/*}"
  printf -v zsh_now '%(%s)T' -1
  printf '%s\n' "$((zsh_now - 25))" "$((zsh_now - 10))" "$((zsh_now - 1))" >"$zsh_attempts"
  run_zsh_tty1
  if [[ $zsh_status -eq 0 && -z "$zsh_log" && -z "$zsh_err" ]] &&
    [[ -f "$zsh_home/.config/lightxdm/no-autostart" && ! -s "$zsh_attempts" ]] &&
    [[ "$zsh_out" == *"$zsh_pause_msg"* ]] &&
    [[ "$zsh_out" == *$'\n'"after|" ]]; then
    pass "zsh TTY1 snippet pauses after three recent attempts, clears attempts, and unsets helpers"
  else
    fail "zsh TTY1 snippet pause on three recent attempts (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi

  zsh_pause_msg_60="TTY1 auto-start paused: the session was started 3 times within 60s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $zsh_host_cmd --doctor; read the crash log: $zsh_host_cmd --session-log; resume without restoring dotfiles: $zsh_host_cmd --resume-autostart"
  rm -f "$zsh_home/.config/lightxdm/no-autostart"
  mkdir -p "$zsh_home/.config/lightxdm"
  printf '60\n' >"$zsh_home/.config/lightxdm/crash-window"
  printf -v zsh_now '%(%s)T' -1
  printf '%s\n' "$((zsh_now - 45))" "$((zsh_now - 30))" "$((zsh_now - 15))" >"$zsh_attempts"
  run_zsh_tty1
  rm -f "$zsh_home/.config/lightxdm/crash-window"
  if [[ $zsh_status -eq 0 && -z "$zsh_log" && -z "$zsh_err" ]] &&
    [[ -f "$zsh_home/.config/lightxdm/no-autostart" && ! -s "$zsh_attempts" ]] &&
    [[ "$zsh_out" == *"$zsh_pause_msg_60"* ]] &&
    [[ "$zsh_out" == *$'\n'"after|" ]]; then
    pass "zsh TTY1 snippet pauses on stamps at now-45/-30/-15 with crash-window 60 and prints within 60s"
  else
    fail "zsh TTY1 snippet crash-window 60 pause (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi

  # A user's redirection options must not change the crash guard's decision.
  for zsh_nullcmd_setup in 'setopt SH_NULLCMD;' 'NULLCMD=:;' 'setopt CSH_NULLCMD;'; do
    rm -f "$zsh_home/.config/lightxdm/no-autostart"
    printf -v zsh_now '%(%s)T' -1
    printf '%s\n' "$((zsh_now - 25))" "$((zsh_now - 10))" "$((zsh_now - 1))" >"$zsh_attempts"
    run_zsh_tty1 "" "" "$zsh_nullcmd_setup"
    if [[ $zsh_status -eq 0 && -z "$zsh_log" && -z "$zsh_err" ]] &&
      [[ -f "$zsh_home/.config/lightxdm/no-autostart" && ! -s "$zsh_attempts" ]] &&
      [[ "$zsh_out" == *"$zsh_pause_msg"* ]]; then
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

  # With return-to-shell the session runs as a child; its exit status is reported and the shell continues.
  cat >"$zsh_home/.wayland-session" <<'EOF'
#!/bin/sh
printf 'wayland-session|%s\n' "$PATH" >>"$HOME/zsh.log"
exit 4
EOF
  chmod 755 "$zsh_home/.wayland-session"
  : >"$zsh_home/.config/lightxdm/return-to-shell"
  for zsh_rts_case in plain journal; do
    rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_attempts"
    zsh_rts_log="wayland-session|"
    if [[ $zsh_rts_case == journal ]]; then
      : >"$zsh_home/.config/lightxdm/session-journal"
      zsh_rts_log="systemd-cat|-t lightxdm $zsh_home/.wayland-session"$'\n'"$zsh_rts_log"
    fi
    run_zsh_tty1
    rm -f "$zsh_home/.config/lightxdm/session-journal"
    if [[ $zsh_status -eq 0 && "$zsh_log" == "$zsh_rts_log"* && -z "$zsh_err" && -s "$zsh_attempts" &&
      "$zsh_out" == "Desktop session ended (status 4); this shell stays logged in on TTY1. Type exit to log out."$'\n'"after|" ]]; then
      pass "zsh TTY1 snippet returns to the shell after the desktop exits with return-to-shell ($zsh_rts_case)"
    else
      fail "zsh TTY1 snippet return-to-shell $zsh_rts_case (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
    fi
  done
  rm -f "$zsh_home/.config/lightxdm/return-to-shell" "$zsh_home/.wayland-session"

  # A usable session wrapper runs in front of startx, inside journal capture and with return-to-shell; an unsafe one
  # is ignored with a warning and startx runs directly.
  zsh_wrapper="$zsh_home/.config/lightxdm/session-wrapper"
  cat >"$zsh_suite/wrapper-stub" <<'EOF'
#!/bin/sh
printf 'wrapper|%s\n' "$*" >>"$HOME/zsh.log"
exec "$@"
EOF
  for zsh_wrap_case in plain journal return-to-shell noexec; do
    rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_attempts"
    cp "$zsh_suite/wrapper-stub" "$zsh_wrapper"
    chmod 755 "$zsh_wrapper"
    zsh_wrap_log="wrapper|startx"$'\n'"startx|"
    zsh_wrap_out=""
    zsh_wrap_err=""
    case "$zsh_wrap_case" in
      journal)
        : >"$zsh_home/.config/lightxdm/session-journal"
        zsh_wrap_log="systemd-cat|-t lightxdm $zsh_wrapper startx"$'\n'"$zsh_wrap_log"
        ;;
      return-to-shell)
        : >"$zsh_home/.config/lightxdm/return-to-shell"
        zsh_wrap_out="Desktop session ended (status 0); this shell stays logged in on TTY1. Type exit to log out."$'\n'"after|"
        ;;
      noexec)
        chmod 644 "$zsh_wrapper"
        zsh_wrap_log="startx|"
        zsh_wrap_err="TTY1 session wrapper ignored: $zsh_wrapper must be a regular executable file you own."
        ;;
    esac
    run_zsh_tty1
    rm -f "$zsh_home/.config/lightxdm/session-journal" "$zsh_home/.config/lightxdm/return-to-shell"
    if [[ $zsh_status -eq 0 && "$zsh_log" == "$zsh_wrap_log"* && "$zsh_out" == "$zsh_wrap_out" &&
      "$zsh_err" == "$zsh_wrap_err" && -s "$zsh_attempts" ]]; then
      pass "zsh TTY1 snippet honors ~/.config/lightxdm/session-wrapper ($zsh_wrap_case)"
    else
      fail "zsh TTY1 snippet session-wrapper $zsh_wrap_case (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
    fi
  done
  rm -f "$zsh_wrapper"

  # A key waits on stdin. lightxdm.autostart=0 skips before the autostart-delay window opens; without the word the
  # window reads the key and skips the launch.
  zsh_delay_file="$zsh_home/.config/lightxdm/autostart-delay"
  zsh_key="$zsh_suite/key"
  zsh_cmdline_fixture="$zsh_suite/cmdline"
  zsh_cmdline_snippet="$zsh_suite/snippet.cmdline"
  zsh_cmdline_skip="TTY1 auto-start skipped for this boot: lightxdm.autostart=0 is on the kernel command line."
  printf 'x\n' >"$zsh_key"
  printf '%s\n' 'rw lightxdm.autostart=0 quiet' >"$zsh_cmdline_fixture"
  if ! copy_without_host_cmdline "$TMP_DIR/snippet_zsh/snippet.printed" "$zsh_cmdline_snippet" "$zsh_cmdline_fixture"; then
    fail "zsh TTY1 snippet kernel command line copy does not read only its fixture"
  else
    for zsh_cmdline_case in word word-delay; do
      rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_attempts" "$zsh_delay_file"
      [[ $zsh_cmdline_case == word ]] || printf '30\n' >"$zsh_delay_file"
      run_zsh_tty1 "" "" "" "$zsh_key" "$zsh_cmdline_snippet"
      if [[ $zsh_status -eq 0 && -z "$zsh_log" && "$zsh_out" == "after|" && "$zsh_err" == "$zsh_cmdline_skip" &&
        ! -e "$zsh_attempts" && ! -e "$zsh_home/.config/lightxdm/no-autostart" ]]; then
        pass "zsh TTY1 snippet skips auto-start for lightxdm.autostart=0 and records no attempt ($zsh_cmdline_case)"
      else
        fail "zsh TTY1 snippet lightxdm.autostart=0 $zsh_cmdline_case (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
      fi
    done
  fi
  rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_attempts"
  printf '30\n' >"$zsh_delay_file"
  run_zsh_tty1 "" "" "" "$zsh_key"
  rm -f "$zsh_delay_file" "$zsh_key"
  if [[ $zsh_status -eq 0 && -z "$zsh_log" && "$zsh_err" == "TTY1 auto-start skipped: key pressed." &&
    "$zsh_out" == $'Starting the desktop in 30 s; press any key for a shell.\nafter|' &&
    ! -e "$zsh_attempts" && ! -e "$zsh_home/.config/lightxdm/no-autostart" ]]; then
    pass "zsh TTY1 snippet autostart-delay with a key on stdin skips the launch and records no attempt"
  else
    fail "zsh TTY1 snippet autostart-delay key press (status=$zsh_status, log=$zsh_log, out=$zsh_out, err=$zsh_err)"
  fi

  # Paused-marker and no-launcher hints go to stderr on interactive TTY1 without DISPLAY/WAYLAND_DISPLAY,
  # name lightxdm-install when on PATH (else install.sh), never run a launcher or record an attempt, and stay
  # quiet off TTY1, under DISPLAY/WAYLAND_DISPLAY, or in non-interactive shells.
  zsh_hint_bin="$zsh_suite/bin_hint"
  mkdir -p "$zsh_hint_bin"
  cat >"$zsh_hint_bin/tty" <<'EOF'
#!/bin/sh
IFS= read -r device <"$HOME/tty"
printf '%s\n' "$device"
EOF
  chmod +x "$zsh_hint_bin/tty"

  run_zsh_hint_probe() {
    local probe_tty="$1" probe_disp="$2" probe_wl="$3" probe_interactive="$4"
    local -a probe_opts=(-f -o NO_UNSET -o NO_CLOBBER -o SH_WORD_SPLIT +m)
    [[ "$probe_interactive" != 1 ]] || probe_opts+=(-o interactive)
    local err_file="$zsh_home/zsh.err"
    printf '%s\n' "$probe_tty" >"$zsh_home/tty"
    : >"$zsh_home/zsh.log"
    rm -f "$err_file"
    zsh_status=0
    # shellcheck disable=SC2016  # expand inside child zsh
    zsh_out="$(timeout 20 env -i HOME="$zsh_home" PATH="$zsh_hint_bin" TERM=dumb \
      DISPLAY="$probe_disp" WAYLAND_DISPLAY="$probe_wl" \
      "$zsh_path" "${probe_opts[@]}" \
      -c 'exec 2>|"$HOME/zsh.err"; source "$1"; print -r -- "after|${(j:,:)${(k)parameters[(I)_lightxdm_*]}}"' zsh "$zsh_snippet" </dev/null)" || zsh_status=$?
    zsh_log="$(cat "$zsh_home/zsh.log")"
    zsh_err="$(cat "$err_file" 2>/dev/null || true)"
  }

  # (a) Marker present
  cat >"$zsh_home/.wayland-session" <<'EOF'
#!/bin/sh
printf 'wayland-session|%s\n' "$PATH" >>"$HOME/zsh.log"
EOF
  chmod 755 "$zsh_home/.wayland-session"
  mkdir -p "$zsh_home/.config/lightxdm"
  : >"$zsh_home/.config/lightxdm/no-autostart"
  rm -f "$zsh_attempts" "$zsh_hint_bin/lightxdm-install"
  zsh_paused_ok=1
  zsh_paused_detail=""
  for zsh_paused_cmd in install.sh lightxdm-install; do
    if [[ "$zsh_paused_cmd" == lightxdm-install ]]; then
      printf '#!/bin/sh\nexit 0\n' >"$zsh_hint_bin/lightxdm-install"
      chmod 755 "$zsh_hint_bin/lightxdm-install"
    fi
    run_zsh_hint_probe /dev/tty1 "" "" 1
    zsh_paused_want="TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $zsh_paused_cmd --doctor; restore and resume: $zsh_paused_cmd --recover; read the crash log: $zsh_paused_cmd --session-log; resume without restoring dotfiles: $zsh_paused_cmd --resume-autostart"
    if [[ $zsh_status -ne 0 || -n "$zsh_log" || "$zsh_out" != "after|" || -e "$zsh_attempts" ||
      "$zsh_err" != "$zsh_paused_want" || "$(wc -l <"$zsh_home/zsh.err")" -ne 1 ]]; then
      zsh_paused_ok=0
      zsh_paused_detail+=" [$zsh_paused_cmd status=$zsh_status log=$zsh_log out=$zsh_out err=$zsh_err]"
    fi
  done
  rm -f "$zsh_hint_bin/lightxdm-install"
  for zsh_paused_quiet in "tty2|/dev/tty2|||1" "display|/dev/tty1|:0||1" "wayland|/dev/tty1||wayland-0|1" "non-interactive|/dev/tty1|||0"; do
    IFS='|' read -r zpq_name zpq_tty zpq_disp zpq_wl zpq_int <<<"$zsh_paused_quiet"
    run_zsh_hint_probe "$zpq_tty" "$zpq_disp" "$zpq_wl" "$zpq_int"
    if [[ $zsh_status -ne 0 || -n "$zsh_log" || "$zsh_out" != "after|" || -n "$zsh_err" || -e "$zsh_attempts" ]]; then
      zsh_paused_ok=0
      zsh_paused_detail+=" [$zpq_name status=$zsh_status log=$zsh_log out=$zsh_out err=$zsh_err]"
    fi
  done
  rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_home/.wayland-session"
  if [[ $zsh_paused_ok -eq 1 ]]; then
    pass "zsh TTY1 snippet prints a one-line stderr hint naming --doctor, --recover, --session-log and --resume-autostart when paused on TTY1 and stays quiet elsewhere"
  else
    fail "zsh TTY1 snippet paused-marker stderr hint:$zsh_paused_detail"
  fi

  # (b) No launcher
  rm -f "$zsh_home/.config/lightxdm/no-autostart" "$zsh_home/.wayland-session" "$zsh_attempts" "$zsh_hint_bin/lightxdm-install"
  zsh_nolaunch_ok=1
  zsh_nolaunch_detail=""
  for zsh_nolaunch_cmd in install.sh lightxdm-install; do
    if [[ "$zsh_nolaunch_cmd" == lightxdm-install ]]; then
      printf '#!/bin/sh\nexit 0\n' >"$zsh_hint_bin/lightxdm-install"
      chmod 755 "$zsh_hint_bin/lightxdm-install"
    fi
    run_zsh_hint_probe /dev/tty1 "" "" 1
    zsh_nolaunch_want="TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $zsh_nolaunch_cmd --doctor"
    if [[ $zsh_status -ne 0 || -n "$zsh_log" || "$zsh_out" != "after|" || -e "$zsh_attempts" ||
      "$zsh_err" != "$zsh_nolaunch_want" || "$(wc -l <"$zsh_home/zsh.err")" -ne 1 ]]; then
      zsh_nolaunch_ok=0
      zsh_nolaunch_detail+=" [$zsh_nolaunch_cmd status=$zsh_status log=$zsh_log out=$zsh_out err=$zsh_err]"
    fi
  done
  rm -f "$zsh_hint_bin/lightxdm-install"
  for zsh_nolaunch_quiet in "tty2|/dev/tty2|||1" "display|/dev/tty1|:0||1" "wayland|/dev/tty1||wayland-0|1" "non-interactive|/dev/tty1|||0"; do
    IFS='|' read -r znq_name znq_tty znq_disp znq_wl znq_int <<<"$zsh_nolaunch_quiet"
    run_zsh_hint_probe "$znq_tty" "$znq_disp" "$znq_wl" "$znq_int"
    if [[ $zsh_status -ne 0 || -n "$zsh_log" || "$zsh_out" != "after|" || -n "$zsh_err" || -e "$zsh_attempts" ]]; then
      zsh_nolaunch_ok=0
      zsh_nolaunch_detail+=" [$znq_name status=$zsh_status log=$zsh_log out=$zsh_out err=$zsh_err]"
    fi
  done
  if [[ $zsh_nolaunch_ok -eq 1 ]]; then
    pass "zsh TTY1 snippet prints a one-line stderr hint naming --doctor with no launcher on TTY1, records no attempt, and stays quiet elsewhere"
  else
    fail "zsh TTY1 snippet no-launcher stderr hint:$zsh_nolaunch_detail"
  fi
fi

zsh_snippet_check="$TMP_DIR/zsh_snippet_check"
bash "$REPO_ROOT/install.sh" --shell-snippet zsh >"$zsh_snippet_check"
# shellcheck disable=SC2016  # literal guard text, not expanded
if grep -Fq '{ read -r cmdline </proc/cmdline; } 2>/dev/null || :' "$zsh_snippet_check" &&
  grep -Fq 'if [[ " $cmdline " == *" lightxdm.autostart=0 "* ]]; then' "$zsh_snippet_check" &&
  grep -Fq 'local delay_file="$HOME/.config/lightxdm/autostart-delay" delay=""' "$zsh_snippet_check" &&
  grep -Fq 'local window=30 window_file="$HOME/.config/lightxdm/crash-window" window_raw=""' "$zsh_snippet_check" &&
  grep -Fq 'if read -rsn1 -t "$((10#$delay))"; then' "$zsh_snippet_check" &&
  grep -Fq 'TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $_lightxdm_cmd --doctor' "$zsh_snippet_check" &&
  grep -Fq 'elif [[ -o interactive && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && -e $HOME/.config/lightxdm/no-autostart ]]; then' "$zsh_snippet_check" &&
  grep -Fq 'TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart' "$zsh_snippet_check" &&
  grep -Fq 'Diagnose: $cmd --doctor; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart' "$zsh_snippet_check"; then
  pass "zsh TTY1 snippet includes the lightxdm.autostart=0 check, autostart-delay keypress window, and paused/no-launcher recovery hints"
else
  fail "zsh TTY1 snippet lightxdm.autostart=0 / autostart-delay / paused or no-launcher hints contract"
fi

# Compare the full zsh TTY1 launch dispatch in lib/shell-hooks.sh against dotfiles/.bash_profile
# so wrapper, return-to-shell, journal, or hint changes cannot drift on hosts without zsh.
zsh_dispatch_bash="$TMP_DIR/zsh_dispatch_bash.norm"
zsh_dispatch_zsh="$TMP_DIR/zsh_dispatch_zsh.norm"
zsh_dispatch_sed=(
  -e 's/^[[:blank:]]*//'
  -e '/^#/d'
  -e 's/\[\[ [$]- == \*i\* &&/[[ -o interactive \&\&/'
  -e '/^export PATH="[$]HOME\/\.local\/bin:[$]PATH"$/d'
  -e 's/^elif _lightxdm_record_attempt; then$/elif @record@; then/'
  -e 's/^elif XDG_STATE_HOME="[$]{XDG_STATE_HOME:-}" XDG_RUNTIME_DIR="[$]{XDG_RUNTIME_DIR:-}" @record_attempt@; then$/elif @record@; then/'
)
LC_ALL=C awk 'index($0, "if [[ $- == *i* ") == 1 { emit = 1 } emit { print; if ($0 == "fi") exit }' \
  "$REPO_ROOT/dotfiles/.bash_profile" | LC_ALL=C sed "${zsh_dispatch_sed[@]}" >"$zsh_dispatch_bash"
LC_ALL=C awk -v heredoc="<<'EOF'" '
  $0 == "    zsh)" { in_zsh = 1; next }
  in_zsh && !emit {
    if (index($0, heredoc) > 0) { emit = 1; next }
    if ($0 ~ /^[ \t]*;;/) { in_zsh = 0 }
    next
  }
  emit { if ($0 == "EOF") exit; print }
' "$REPO_ROOT/lib/shell-hooks.sh" | LC_ALL=C sed "${zsh_dispatch_sed[@]}" >"$zsh_dispatch_zsh"
zsh_dispatch_bash_lines="$(wc -l <"$zsh_dispatch_bash")"
zsh_dispatch_zsh_lines="$(wc -l <"$zsh_dispatch_zsh")"
if (( zsh_dispatch_bash_lines >= 30 && zsh_dispatch_zsh_lines >= 30 )) &&
  cmp -s -- "$zsh_dispatch_bash" "$zsh_dispatch_zsh"; then
  pass "zsh TTY1 launch dispatch matches .bash_profile after normalizing known shell differences"
else
  zsh_dispatch_diff="$(diff -u -- "$zsh_dispatch_bash" "$zsh_dispatch_zsh" 2>&1 || true)"
  zsh_dispatch_msg="zsh TTY1 launch dispatch matches .bash_profile (bash_lines=$zsh_dispatch_bash_lines, zsh_lines=$zsh_dispatch_zsh_lines)"
  if [[ -n "$zsh_dispatch_diff" ]]; then
    zsh_dispatch_msg+=$'\n'"$zsh_dispatch_diff"
  fi
  fail "$zsh_dispatch_msg"
fi

fish_snippet_check="$TMP_DIR/fish_snippet_check"
bash "$REPO_ROOT/install.sh" --shell-snippet fish >"$fish_snippet_check"
# shellcheck disable=SC2016  # literal guard text, not expanded
if grep -Fq 'startx-attempts' "$fish_snippet_check" &&
  grep -Fq '{ read -r cmdline </proc/cmdline; } 2>/dev/null || :' "$fish_snippet_check" &&
  grep -Fq 'if [[ " $cmdline " == *" lightxdm.autostart=0 "* ]]; then' "$fish_snippet_check" &&
  grep -Fq 'local delay_file="$HOME/.config/lightxdm/autostart-delay" delay=""' "$fish_snippet_check" &&
  grep -Fq 'local window=30 window_file="$HOME/.config/lightxdm/crash-window" window_raw=""' "$fish_snippet_check" &&
  grep -Fq 'if read -rsn1 -t "$((10#$delay))"; then' "$fish_snippet_check" &&
  grep -Fq 'no-autostart' "$fish_snippet_check" &&
  grep -Fq 'TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $_lightxdm_cmd --doctor' "$fish_snippet_check" &&
  grep -Fq 'else if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and test -e "$HOME/.config/lightxdm/no-autostart"' "$fish_snippet_check" &&
  grep -Fq 'TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart' "$fish_snippet_check" &&
  grep -Fq 'Diagnose: $cmd --doctor; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart' "$fish_snippet_check" &&
  grep -Fq 'session-journal' "$fish_snippet_check" &&
  grep -Fq 'systemd-cat -t lightxdm' "$fish_snippet_check" &&
  grep -Fq 'XDG_STATE_HOME' "$fish_snippet_check" &&
  grep -Fq 'set -l _lightxdm_launcher' "$fish_snippet_check" &&
  grep -Fq 'XDG_RUNTIME_DIR' "$fish_snippet_check" &&
  grep -Fq 'if test -e "$HOME/.config/lightxdm/return-to-shell"' "$fish_snippet_check" &&
  grep -Fq 'printf "Desktop session ended (status %d); this shell stays logged in on TTY1. Type exit to log out.\n" $status' "$fish_snippet_check" &&
  grep -Fq 'set -l _lightxdm_wrapper "$HOME/.config/lightxdm/session-wrapper"' "$fish_snippet_check" &&
  grep -Fq 'if test -f "$_lightxdm_wrapper"; and test -x "$_lightxdm_wrapper"; and test -O "$_lightxdm_wrapper"; and not test -L "$_lightxdm_wrapper"' "$fish_snippet_check" &&
  grep -Fq 'set _lightxdm_command $_lightxdm_wrapper $_lightxdm_launcher' "$fish_snippet_check" &&
  grep -Fq 'exec systemd-cat -t lightxdm $_lightxdm_command' "$fish_snippet_check" &&
  grep -Fxq '      exec $_lightxdm_command' "$fish_snippet_check"; then
  pass "fish TTY1 snippet includes crash-loop auto-pause, lightxdm.autostart=0, autostart-delay, paused/no-launcher hints, session-journal, return-to-shell and session wrapper"
else
  fail "fish TTY1 snippet crash-loop/lightxdm.autostart=0/autostart-delay/hints/session-journal/return-to-shell/session-wrapper contract"
fi
if fish_path="$(command -v fish)"; then
  if "$fish_path" --no-config -n "$fish_snippet_check"; then
    pass "fish TTY1 snippet passes fish -n syntax check"
  else
    fail "fish TTY1 snippet passes fish -n syntax check"
  fi
else
  skip "fish TTY1 snippet passes fish -n syntax check (fish missing)"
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
  sed -e 's/if \[\[ \$keyring_only -eq 1 || "\$MACHINE_OWNER_UID" == unknown \]\] || machine_owner_matches "\$EUID"; then/if false; then/' \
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
  local case_dir="$1" directory="${2:-}" name
  for name in gnome-session-type.conf pam-keyring pam-login-base; do
    if [[ "$name" == "$directory" ]]; then
      [[ -d "$case_dir/$name" && ! -L "$case_dir/$name" ]] || return 1
    else
      [[ -f "$case_dir/$name" ]] || return 1
    fi
  done
  cmp -s -- "$case_dir/login" "$case_dir/login.before" &&
    cmp -s -- "$case_dir/login.lightxdm.bak" "$case_dir/login.bak.before" &&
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

# Case 56a: A directory at a planned PAM removal stops the owner's rollback before login changes.
for pam_blk_kind in pam-keyring pam-login-base gnome-session-type.conf keyring-only; do
  pam_blk_case="$dm_blk_dir/$pam_blk_kind"
  dm_blk_setup_case "$pam_blk_case"
  pam_blk_name="$pam_blk_kind"
  pam_blk_args=()
  if [[ "$pam_blk_kind" == keyring-only ]]; then
    pam_blk_name=pam-keyring
    pam_blk_args=(--keyring-only)
  elif [[ "$pam_blk_kind" == gnome-session-type.conf ]]; then
    pam_blk_block="$(gnome_session_type_block testuser)"
    printf '%s\n' "${pam_blk_block%"$GNOME_SESSION_TYPE_DEST"}$pam_blk_case/$pam_blk_name" >>"$pam_blk_case/login"
    cp -- "$pam_blk_case/login" "$pam_blk_case/login.before"
  fi
  pam_blk_path="$pam_blk_case/$pam_blk_name"
  rm -- "$pam_blk_path"
  mkdir -- "$pam_blk_path"
  printf 'sddm.service\n' >"$pam_blk_case/dm-state"
  pam_blk_cmd=(dm_blk_run "$pam_blk_case" "$pam_blk_case/dm-state" "${pam_blk_args[@]}")
  : >"$STUB_LOG"
  pam_blk_json="" pam_blk_live=""
  if pam_blk_text="$("${pam_blk_cmd[@]}" --dry-run)" &&
    pam_blk_json="$("${pam_blk_cmd[@]}" --dry-run --json)" &&
    ! pam_blk_live="$("${pam_blk_cmd[@]}")" &&
    [[ "$pam_blk_live" == *"Error: $pam_blk_path is a directory"* &&
      "$pam_blk_text" == *"Warning: $pam_blk_path is a directory"*"Review"* && "$pam_blk_text" != *"Would "* &&
      ! -s "$STUB_LOG" && "$(<"$pam_blk_case/dm-state")" == sddm.service ]] &&
    dm_blk_unchanged "$pam_blk_case" "$pam_blk_name" &&
    python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
pam = d["pam"]
assert pam["status"] == "needs-review" and pam["keep_backup"], pam
assert pam["gnome_lines_to_remove"] == pam["lightxdm_lines_to_remove"] == 0, pam
assert any(sys.argv[2] in w and "is a directory" in w and "Review" in w for w in d["warnings"]), d["warnings"]
assert d["pam_keyring_state"]["status"] == "kept" and not d["needs_root"], d
kept = "kept-keyring-only" if d["keyring_only"] else "kept"
for key in ("gnome_session_type", "pam_login_base_state", "autologin", "polkit", "display_managers", "state_files"):
    assert d[key]["status"] == kept, d[key]
assert not (d["actions"] or d["dotfiles"] or d["shell_hooks"] or d["state_files"]["files"]), d
' "$pam_blk_json" "$pam_blk_path"; then
    pass "uninstall and both previews stop before changing login ($pam_blk_kind)"
  else
    fail "PAM cleanup directory $pam_blk_kind (live=$pam_blk_live preview=$pam_blk_text json=$pam_blk_json)"
  fi
done

# Only the keyring symlink is scheduled for removal. Its target directory must survive.
pam_ko_case="$dm_blk_dir/pam_ko"
dm_blk_setup_case "$pam_ko_case"
rm -- "$pam_ko_case/pam-keyring" "$pam_ko_case/pam-login-base" "$pam_ko_case/gnome-session-type.conf"
mkdir -- "$pam_ko_case/pam-login-base" "$pam_ko_case/gnome-session-type.conf"
ln -s "$pam_ko_case/pam-login-base" "$pam_ko_case/pam-keyring"
pam_ko_cmd=(dm_blk_run "$pam_ko_case" "$pam_ko_case/dm-state" --keyring-only)
if pam_ko_text="$("${pam_ko_cmd[@]}" --dry-run)" &&
  [[ "$pam_ko_text" == *"Would remove $pam_ko_case/pam-keyring."* ]] &&
  "${pam_ko_cmd[@]}" >/dev/null && cmp -s -- "$pam_ko_case/login" "$pam_ko_case/login.bak.before" &&
  [[ ! -L "$pam_ko_case/pam-keyring" && -d "$pam_ko_case/pam-login-base" && -d "$pam_ko_case/gnome-session-type.conf" ]]; then
  pass "keyring-only unlinks a symlink and ignores directories used only by full rollback"
else
  fail "keyring-only with unrelated PAM directories (preview=$pam_ko_text)"
fi

# A standalone pam_env rule survives the rollback, so its config is outside the removal plan.
pam_ref_case="$dm_blk_dir/pam_referenced"
dm_blk_setup_case "$pam_ref_case"
pam_ref_config="$pam_ref_case/gnome-session-type.conf"
rm -- "$pam_ref_config"
mkdir -- "$pam_ref_config"
pam_ref_rule="${GNOME_PAM_ENV_LINE%"$GNOME_SESSION_TYPE_DEST"}$pam_ref_config"
printf '%s\n' "$pam_ref_rule" >>"$pam_ref_case/login"
pam_ref_cmd=(dm_blk_run "$pam_ref_case" "$pam_ref_case/dm-state")
if pam_ref_text="$("${pam_ref_cmd[@]}" --dry-run)" &&
  [[ "$pam_ref_text" == *"Would keep $pam_ref_config because"* ]] &&
  "${pam_ref_cmd[@]}" >/dev/null && grep -Fxq -- "$pam_ref_rule" "$pam_ref_case/login" &&
  [[ -d "$pam_ref_config" && ! -e "$pam_ref_case/pam-keyring" && ! -e "$pam_ref_case/owner/owner-uid" ]]; then
  pass "uninstall skips the directory check for a GNOME config still referenced by login"
else
  fail "PAM cleanup with a surviving GNOME config reference (preview=$pam_ref_text)"
fi

# Case 56b: The selective-lib uninstall.sh sims below ($unr_bak_sim, $upw_sim, $uos_sim, $uop_sim, $uod_sim, $bth_sim,
# $uopm_sim) provide exactly the lib/ modules uninstall.sh sources, the $EUID helpers their sed patches must reach
# (autologin_hint_user, path_needs_sudo) stay in uninstall.sh, and no sourced module other than lib/common.sh and
# lib/uninstall-home.sh mentions EUID. Checked from the text, so a forgotten sim link or a moved $EUID helper fails on
# every host, not only on non-root hosts without unshare -r that take the sim branches.
sim_guard_report=""
sim_guard_sources="$(LC_ALL=C sed -nE 's#^[[:space:]]*(\.|source) .*/(lib/[A-Za-z0-9_-]+\.sh)"$#\2#p' \
  "$REPO_ROOT/uninstall.sh" | LC_ALL=C sort -u)"
[[ -n "$sim_guard_sources" ]] || sim_guard_report+=" [no lib/ source lines found in uninstall.sh]"
for sim_guard_var in unr_bak_sim upw_sim uos_sim uop_sim uod_sim bth_sim uopm_sim; do
  # The last word of each line that builds a sim's lib/ file is its destination: >"$<sim>/lib/<area>.sh" for a sed
  # patch, "$<sim>/lib/<area>.sh" for a link.
  sim_guard_libs="$(LC_ALL=C awk -v want="\"\$$sim_guard_var/lib/" '{
    n = $NF
    sub(/^>/, "", n)
    if (index(n, want) != 1) next
    n = substr(n, length(want) - 3)
    sub(/"$/, "", n)
    if (n ~ /^lib\/[A-Za-z0-9_-]+\.sh$/) print n
  }' "$REPO_ROOT/tests/cases/options-rollback.sh" | LC_ALL=C sort -u)"
  if [[ "$sim_guard_libs" != "$sim_guard_sources" ]]; then
    sim_guard_report+=" [\$$sim_guard_var provides {${sim_guard_libs//$'\n'/ }}, uninstall.sh sources {${sim_guard_sources//$'\n'/ }}]"
  fi
done
for sim_guard_fn in autologin_hint_user path_needs_sudo; do
  if ! LC_ALL=C grep -qE "^$sim_guard_fn\(\) \{" "$REPO_ROOT/uninstall.sh"; then
    sim_guard_report+=" [$sim_guard_fn() is not defined in uninstall.sh]"
  fi
done
while IFS= read -r sim_guard_mod; do
  case "$sim_guard_mod" in
    "" | lib/common.sh | lib/uninstall-home.sh) continue ;;
  esac
  sim_guard_rc=0
  LC_ALL=C grep -q EUID "$REPO_ROOT/$sim_guard_mod" || sim_guard_rc=$?
  if [[ $sim_guard_rc -ne 1 ]]; then
    sim_guard_report+=" [$sim_guard_mod mentions EUID or cannot be read (grep rc=$sim_guard_rc)]"
  fi
done <<<"$sim_guard_sources"

if [[ -z "$sim_guard_report" ]]; then
  pass "selective-lib uninstall.sh sims provide every sourced module and the \$EUID helpers stay patchable in uninstall.sh"
else
  fail "selective-lib uninstall.sh sim guard:$sim_guard_report"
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
  mkdir -p "$unr_bak_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/uninstall.sh" >"$unr_bak_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/lib/uninstall-home.sh" >"$unr_bak_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/common.sh" "$unr_bak_sim/lib/common.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$unr_bak_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$unr_bak_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$unr_bak_sim/lib/uninstall-preview.sh"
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

    if [[ "$inacc_case" == state-dir && "$inacc_helper_out" != "1|true|unknown-needs-root|false|4" ]]; then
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
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/uninstall-home.sh" >"$uop_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$uop_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$uop_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$uop_sim/lib/uninstall-preview.sh"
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

# Case 60: Root uninstall (preview and live) stops before home cleanup when legacy override.conf,
# managed Polkit state, or a non-regular shared state entry exists without a valid owner record,
# while clean machines and foreign-only files still uninstall home files normally.
uod_dir="$TMP_DIR/root_unowned_detect"
rm -rf -- "$uod_dir"
mkdir -p "$uod_dir/owner"
chmod 755 -- "$uod_dir/owner"

uod_root_runner=()
uod_root_script="$REPO_ROOT/uninstall.sh"
uod_path="$STUB_BIN:$PATH"
if [[ $EUID -eq 0 ]]; then
  uod_root_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  uod_root_runner=(unshare -r bash)
else
  uod_sim="$uod_dir/sim"
  mkdir -p "$uod_sim/lib" "$uod_sim/bin"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/uninstall.sh" >"$uod_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/common.sh" >"$uod_sim/lib/common.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/uninstall-home.sh" >"$uod_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$uod_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$uod_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$uod_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$uod_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$uod_sim/enable-autologin.sh"
  cat >"$uod_sim/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && -n "${UOD_SIM_UID:-}" && "${2:-}" == "$UOD_SIM_UID" && -n "${TARGET_HOME:-}" ]]; then
  printf 'testuser:x:%s:1001::%s:/bin/bash\n' "$UOD_SIM_UID" "$TARGET_HOME"
  exit 0
fi
exec "$UOD_ORIG_STUB_BIN/getent" "$@"
EOF
  chmod +x "$uod_sim/bin/getent"
  uod_path="$uod_sim/bin:$uod_path"
  uod_root_runner=(bash)
  uod_root_script="$uod_sim/uninstall.sh"
fi
if [[ $can_unshare -eq 0 ]]; then
  mkdir -p "$uod_dir/bin"
  cat >"$uod_dir/bin/setpriv" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $3 $5 $6 $7" == "--reuid --regid --init-groups --reset-env --" ]] || exit 1
exec env -i "${@:8}"
EOF
  chmod +x "$uod_dir/bin/setpriv"
  uod_path="$uod_dir/bin:$uod_path"
fi
printf -v uod_cmd_install 'bash %q' "${uod_root_script%/*}/install.sh"
uod_owner_file="$uod_dir/owner/owner-uid"

uod_setup_case() {
  local case_dir="$1"
  rm -rf -- "$case_dir"
  mkdir -p "$case_dir/home/.local/state/lightxdm" "$case_dir/shared/getty.d"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$case_dir/home/.bash_profile"
  cat >"$case_dir/home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
  printf 'de=i3\nno_packages=1\n' >"$case_dir/home/.local/state/lightxdm/install-choices"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$case_dir/shared/login"
}

uod_run_root() {
  local case_dir="$1" err_file="$2"
  shift 2
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$case_dir/home" TARGET_HOME="$case_dir/home" \
    MACHINE_OWNER_FILE="$uod_owner_file" \
    UOD_SIM_UID="$EUID" UOD_ORIG_STUB_BIN="$STUB_BIN" \
    PATH="$uod_path" \
    LOGIN_FILE="$case_dir/shared/login" \
    GNOME_SESSION_TYPE_DEST="$case_dir/shared/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$case_dir/shared/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$case_dir/shared/pam-login-base" \
    DM_STATE_FILE="$case_dir/shared/dm-state" \
    DISPLAY_MANAGER_LINK="$case_dir/shared/no-link" \
    OVERRIDE_DIR="$case_dir/shared/getty.d" \
    POLKIT_RULE="$case_dir/shared/49-nopasswd.rules" \
    "${uod_root_runner[@]}" "$uod_root_script" "$@" 2>"$err_file"
}

uod_want_warn="Warning: Shared login settings are still installed without a valid owner record at $uod_owner_file. Uninstall would stop before making changes."
uod_want_err="Error: Shared login settings are still installed without a valid owner record at $uod_owner_file."
uod_want_note="Machine login owner: unassigned."
uod_want_guidance="sudo $uod_cmd_install --set-owner <user>."
uod_report=""

for uod_case in legacy-override legacy-override-expanded polkit-rule polkit-bak polkit-absent state-dir-dm state-dir-keyring state-fifo-base; do
  uod_case_dir="$uod_dir/$uod_case"
  uod_setup_case "$uod_case_dir"
  uod_check_path=""
  uod_check_kind="file"
  case "$uod_case" in
    legacy-override)
      uod_check_path="$uod_case_dir/shared/getty.d/override.conf"
      # shellcheck disable=SC2016  # $TERM is literal systemd syntax
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
        >"$uod_check_path"
      ;;
    legacy-override-expanded)
      uod_check_path="$uod_case_dir/shared/getty.d/override.conf"
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I linux\n' \
        >"$uod_check_path"
      ;;
    polkit-rule)
      uod_check_path="$uod_case_dir/shared/49-nopasswd.rules"
      cp -- "$POLKIT_RULE_SRC" "$uod_check_path"
      ;;
    polkit-bak)
      uod_check_path="$uod_case_dir/shared/49-nopasswd.rules.lightxdm.bak"
      printf '// original polkit rule\n' >"$uod_check_path"
      ;;
    polkit-absent)
      uod_check_path="$uod_case_dir/shared/49-nopasswd.rules.lightxdm.absent"
      : >"$uod_check_path"
      printf '// user-edited polkit rule\n' >"$uod_case_dir/shared/49-nopasswd.rules"
      ;;
    state-dir-dm)
      uod_check_path="$uod_case_dir/shared/dm-state"
      uod_check_kind=dir
      mkdir -p "$uod_check_path"
      ;;
    state-dir-keyring)
      uod_check_path="$uod_case_dir/shared/pam-keyring"
      uod_check_kind=dir
      mkdir -p "$uod_check_path"
      ;;
    state-fifo-base)
      uod_check_path="$uod_case_dir/shared/pam-login-base"
      uod_check_kind=fifo
      mkfifo "$uod_check_path"
      ;;
  esac

  uod_home_files=(
    "$uod_case_dir/home/.bash_profile"
    "$uod_case_dir/home/.zprofile"
    "$uod_case_dir/home/.local/state/lightxdm/install-choices"
  )
  uod_home_before="$(sha256sum -- "${uod_home_files[@]}")"
  uod_file_before=""
  if [[ "$uod_check_kind" == file ]]; then
    uod_file_before="$(sha256sum -- "$uod_check_path")"
  fi

  : >"$STUB_LOG"
  set +e
  uod_dry_out="$(uod_run_root "$uod_case_dir" "$uod_case_dir/dry.err" --dry-run)"
  uod_dry_rc=$?
  uod_json_out="$(uod_run_root "$uod_case_dir" "$uod_case_dir/json.err" --dry-run --json)"
  uod_json_rc=$?
  uod_live_out="$(uod_run_root "$uod_case_dir" "$uod_case_dir/live.err")"
  uod_live_rc=$?
  set -e
  uod_dry_err="$(cat "$uod_case_dir/dry.err")"
  uod_live_err="$(cat "$uod_case_dir/live.err")"

  if [[ $uod_dry_rc -ne 0 ]] ||
    [[ "$uod_dry_err" != *"$uod_want_warn"* ]] ||
    [[ "$uod_dry_out" != *"$uod_want_note"* || "$uod_dry_out" != *"$uod_want_guidance"* ||
      "$uod_dry_out" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uod_dry_out" == *"Would remove"* || "$uod_dry_out" == *"Skipping shared rollback"* ||
      "$uod_dry_out" == *".bash_profile"* || "$uod_dry_out" == *".zprofile"* ||
      "$uod_dry_out" == *"install-choices"* ]]; then
    uod_report+=" [$uod_case-dry: rc=$uod_dry_rc err=$uod_dry_err out=$uod_dry_out]"
  fi

  if [[ $uod_json_rc -ne 0 || -s "$uod_case_dir/json.err" ]] ||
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
assert want_note in note and want_guidance in note and "Then run the uninstall again from the owner\x27s account." in note, note
assert "Skipping shared rollback" not in note, note
' "$uod_json_out" "$uod_case_dir/home" "$uod_want_warn" "$uod_want_note" "$uod_want_guidance"; }; then
    uod_report+=" [$uod_case-json: rc=$uod_json_rc err=$(cat "$uod_case_dir/json.err") out=$uod_json_out]"
  fi

  if [[ $uod_live_rc -eq 0 ]] ||
    [[ "$uod_live_err" != *"$uod_want_err"* || "$uod_live_err" != *"$uod_want_note"* ||
      "$uod_live_err" != *"$uod_want_guidance"* ||
      "$uod_live_err" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uod_live_out" == *"Home uninstall complete."* || "$uod_live_out" == *"Removing"* ]] ||
    [[ "$(sha256sum -- "${uod_home_files[@]}" 2>/dev/null)" != "$uod_home_before" ]] ||
    { [[ "$uod_check_kind" == file ]] && [[ "$(sha256sum -- "$uod_check_path" 2>/dev/null)" != "$uod_file_before" ]]; } ||
    { [[ "$uod_check_kind" == dir ]] && [[ ! -d "$uod_check_path" ]]; } ||
    { [[ "$uod_check_kind" == fifo ]] && [[ ! -p "$uod_check_path" ]]; } ||
    [[ -s "$STUB_LOG" ]]; then
    uod_report+=" [$uod_case-live: rc=$uod_live_rc err=$uod_live_err out=$uod_live_out log=$(cat "$STUB_LOG")]"
  fi
done

# Controls: clean machine and foreign-only override.conf + foreign-only Polkit rule still uninstall home files normally.
for uod_ctrl in clean foreign-only; do
  uod_ctrl_dir="$uod_dir/ctrl_$uod_ctrl"
  uod_setup_case "$uod_ctrl_dir"
  if [[ "$uod_ctrl" == foreign-only ]]; then
    printf '[Service]\nEnvironment=CUSTOM=1\n' >"$uod_ctrl_dir/shared/getty.d/override.conf"
    printf '// foreign admin polkit rule\n' >"$uod_ctrl_dir/shared/49-nopasswd.rules"
  fi

  : >"$STUB_LOG"
  set +e
  uod_ctrl_dry="$(uod_run_root "$uod_ctrl_dir" "$uod_ctrl_dir/dry.err" --dry-run)"
  uod_ctrl_dry_rc=$?
  uod_ctrl_json="$(uod_run_root "$uod_ctrl_dir" "$uod_ctrl_dir/json.err" --dry-run --json)"
  uod_ctrl_json_rc=$?
  uod_ctrl_live="$(uod_run_root "$uod_ctrl_dir" "$uod_ctrl_dir/live.err")"
  uod_ctrl_live_rc=$?
  set -e
  uod_ctrl_live_err="$(cat "$uod_ctrl_dir/live.err")"

  if [[ $uod_ctrl_dry_rc -ne 0 || -s "$uod_ctrl_dir/dry.err" ]] ||
    [[ "$uod_ctrl_dry" != *"Skipping shared rollback"* ]] ||
    [[ "$uod_ctrl_dry" != *"Would remove $uod_ctrl_dir/home/.bash_profile."* ]] ||
    [[ "$uod_ctrl_dry" != *"Would remove $uod_ctrl_dir/home/.local/state/lightxdm/install-choices."* ]]; then
    uod_report+=" [ctrl-$uod_ctrl-dry: rc=$uod_ctrl_dry_rc err=$(cat "$uod_ctrl_dir/dry.err") out=$uod_ctrl_dry]"
  fi

  if [[ $uod_ctrl_json_rc -ne 0 || -s "$uod_ctrl_dir/json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove" and d["state_files"]["remove_dir_if_empty"] is True, d["state_files"]
' "$uod_ctrl_json" "$uod_ctrl_dir/home"; }; then
    uod_report+=" [ctrl-$uod_ctrl-json: rc=$uod_ctrl_json_rc err=$(cat "$uod_ctrl_dir/json.err") out=$uod_ctrl_json]"
  fi

  if [[ $uod_ctrl_live_rc -ne 0 || -s "$STUB_LOG" ]] ||
    [[ "$uod_ctrl_live_err" != *"Skipping shared rollback"* || "$uod_ctrl_live_err" == *"Shared login settings are still installed"* ]] ||
    [[ "$uod_ctrl_live" != *"Home uninstall complete."* ]] ||
    [[ -e "$uod_ctrl_dir/home/.bash_profile" || -e "$uod_ctrl_dir/home/.local/state/lightxdm/install-choices" ]] ||
    [[ ! -f "$uod_ctrl_dir/home/.zprofile" ]] ||
    grep -Fq "lightXDM TTY1 auto-start" "$uod_ctrl_dir/home/.zprofile" ||
    ! grep -Fq "# user zsh config" "$uod_ctrl_dir/home/.zprofile" ||
    { [[ "$uod_ctrl" == foreign-only ]] &&
      { [[ "$(<"$uod_ctrl_dir/shared/getty.d/override.conf")" != $'[Service]\nEnvironment=CUSTOM=1' ]] ||
        [[ "$(<"$uod_ctrl_dir/shared/49-nopasswd.rules")" != "// foreign admin polkit rule" ]]; }; }; then
    uod_report+=" [ctrl-$uod_ctrl-live: rc=$uod_ctrl_live_rc err=$uod_ctrl_live_err out=$uod_ctrl_live log=$(cat "$STUB_LOG")]"
  fi
done

if [[ -z "$uod_report" ]]; then
  pass "root uninstall blocks unowned legacy override.conf, Polkit state, and non-regular state entries while preserving clean-machine home cleanup"
else
  fail "root uninstall unowned shared state detection:$uod_report"
fi

# Case 61: uninstall.sh --dry-run [--json] rejects TARGET_HOME owned by UID 0, an unmapped UID,
# or an account with GID 0 (matching live mode) without emitting a shared rollback or home cleanup
# plan, while keeping valid user TARGET_HOME previews and direct-root --keyring-only --dry-run.
bth_dir="$TMP_DIR/dry_bad_target_home"
rm -rf -- "$bth_dir"
mkdir -p "$bth_dir/home/.local/state/lightxdm" "$bth_dir/owner" "$bth_dir/shared/getty.d" "$bth_dir/bin"
chmod 755 -- "$bth_dir/owner"

cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$bth_dir/home/.bash_profile"
printf '# original bash_profile\n' >"$bth_dir/home/.bash_profile.lightxdm.bak"
cat >"$bth_dir/home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
printf 'de=i3\nno_packages=1\n' >"$bth_dir/home/.local/state/lightxdm/install-choices"

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
  >"$bth_dir/shared/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
  'auth       optional   pam_gnome_keyring.so' \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$bth_dir/shared/login"
printf 'gnome\n' >"$bth_dir/shared/pam-keyring"
printf 'sddm.service\n' >"$bth_dir/shared/dm-state"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
  >"$bth_dir/shared/getty.d/lightxdm-autologin.conf"
cp -- "$POLKIT_RULE_SRC" "$bth_dir/shared/49-nopasswd.rules"

cat >"$bth_dir/bin/stat" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${BTH_STAT_UID:-}" && $# -eq 4 && "$1 $2 $3" == "-c %u --" && "$4" == "${TARGET_HOME:-}" ]]; then
  printf '%s\n' "$BTH_STAT_UID"
  exit 0
fi
exec "$BTH_ORIG_STUB_BIN/stat" "$@"
EOF
cat >"$bth_dir/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  case "${2:-}" in
    0)
      printf 'root:x:0:0:root:/root:/bin/bash\n'
      exit 0
      ;;
    98765)
      exit 2
      ;;
    "${BTH_VALID_UID:-}")
      if [[ -n "${BTH_VALID_UID:-}" && -n "${TARGET_HOME:-}" ]]; then
        printf 'testuser:x:%s:%s::%s:/bin/bash\n' "$BTH_VALID_UID" "${BTH_VALID_GID:-1001}" "$TARGET_HOME"
        exit 0
      fi
      ;;
  esac
fi
exec "$BTH_ORIG_STUB_BIN/getent" "$@"
EOF
chmod +x "$bth_dir/bin/stat" "$bth_dir/bin/getent"

bth_root_uid=1000
bth_root_real_uid0=1
bth_root_runner=()
bth_root_script="$REPO_ROOT/uninstall.sh"
if [[ $EUID -eq 0 ]]; then
  bth_root_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  bth_root_runner=(unshare -r bash)
else
  bth_sim="$bth_dir/sim"
  mkdir -p "$bth_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/uninstall.sh" >"$bth_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/common.sh" >"$bth_sim/lib/common.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/uninstall-home.sh" >"$bth_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$bth_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$bth_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$bth_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$bth_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$bth_sim/enable-autologin.sh"
  bth_root_runner=(bash)
  bth_root_script="$bth_sim/uninstall.sh"
  bth_root_uid="$EUID"
  bth_root_real_uid0=0
fi

bth_root_owner_file="$bth_dir/owner/root-owner-uid"
printf '%s\n' "$bth_root_uid" >"$bth_root_owner_file"
chmod 644 -- "$bth_root_owner_file"
bth_nonroot_owner_file="$bth_dir/owner/nonroot-owner-uid"
if [[ $EUID -ne 0 ]]; then
  printf '%s\n' "$EUID" >"$bth_nonroot_owner_file"
  chmod 644 -- "$bth_nonroot_owner_file"
fi

bth_run() {
  local mode="$1" target_home="$2" stat_uid="$3" valid_gid="$4" err_file="$5"
  shift 5
  local -a runner=(bash) env_args=(-u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID -u BTH_STAT_UID)
  local script="$REPO_ROOT/uninstall.sh" owner_file="$bth_nonroot_owner_file" valid_uid="$EUID"
  if [[ "$mode" == root ]]; then
    runner=("${bth_root_runner[@]}")
    script="$bth_root_script"
    owner_file="$bth_root_owner_file"
    valid_uid="$bth_root_uid"
  fi
  if [[ -n "$target_home" ]]; then
    env_args+=(TARGET_HOME="$target_home")
  else
    env_args+=(-u TARGET_HOME)
  fi
  if [[ -n "$stat_uid" ]]; then
    if [[ "$mode" == root && $bth_root_real_uid0 -eq 1 ]]; then
      env_args+=(STUB_HOME_UID="$stat_uid")
    else
      env_args+=(BTH_STAT_UID="$stat_uid")
    fi
  fi
  env "${env_args[@]}" \
    HOME="$bth_dir/home" \
    MACHINE_OWNER_FILE="$owner_file" \
    BTH_ORIG_STUB_BIN="$STUB_BIN" \
    BTH_VALID_UID="$valid_uid" \
    BTH_VALID_GID="$valid_gid" \
    PATH="$bth_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$bth_dir/shared/login" \
    GNOME_SESSION_TYPE_DEST="$bth_dir/shared/missing-gnome" \
    PAM_KEYRING_STATE="$bth_dir/shared/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$bth_dir/shared/missing-base" \
    DM_STATE_FILE="$bth_dir/shared/dm-state" \
    DISPLAY_MANAGER_LINK="$bth_dir/shared/no-link" \
    OVERRIDE_DIR="$bth_dir/shared/getty.d" \
    POLKIT_RULE="$bth_dir/shared/49-nopasswd.rules" \
    "${runner[@]}" "$script" "$@" 2>"$err_file"
}

bth_tracked_files=(
  "$bth_dir/home/.bash_profile"
  "$bth_dir/home/.bash_profile.lightxdm.bak"
  "$bth_dir/home/.zprofile"
  "$bth_dir/home/.local/state/lightxdm/install-choices"
  "$bth_dir/shared/login"
  "$bth_dir/shared/login.lightxdm.bak"
  "$bth_dir/shared/pam-keyring"
  "$bth_dir/shared/dm-state"
  "$bth_dir/shared/getty.d/lightxdm-autologin.conf"
  "$bth_dir/shared/49-nopasswd.rules"
)
bth_hashes_before="$(sha256sum -- "${bth_tracked_files[@]}")"
bth_report=""

bth_modes=(root)
if [[ $EUID -ne 0 ]]; then
  bth_modes=(nonroot root)
fi

for bth_mode in "${bth_modes[@]}"; do
  for bth_case in uid0 unmapped gid0; do
    bth_stat_uid=""
    bth_gid="1001"
    bth_want_err="Error: Could not resolve a non-root UID and GID for $bth_dir/home."
    case "$bth_case" in
      uid0) bth_stat_uid="0" ;;
      unmapped)
        bth_stat_uid="98765"
        bth_want_err="Error: Could not resolve the account owning $bth_dir/home."
        ;;
      gid0) bth_gid="0" ;;
    esac
    for bth_fmt in dry json; do
      bth_args=(--dry-run)
      [[ "$bth_fmt" != json ]] || bth_args+=(--json)
      bth_err_file="$bth_dir/${bth_mode}-${bth_case}-${bth_fmt}.err"
      : >"$STUB_LOG"
      set +e
      bth_out="$(bth_run "$bth_mode" "$bth_dir/home" "$bth_stat_uid" "$bth_gid" "$bth_err_file" "${bth_args[@]}")"
      bth_rc=$?
      set -e
      bth_err="$(cat -- "$bth_err_file")"
      if [[ $bth_rc -eq 0 || -n "$bth_out" || -s "$STUB_LOG" ]] ||
        [[ "$bth_err" != *"$bth_want_err"* ]] ||
        [[ "$bth_err" == *"Dry run:"* || "$bth_err" == *"Would restore"* ||
          "$bth_err" == *"Would remove"* || "$bth_err" == *"Would disable"* ||
          "$bth_err" == *"Would re-enable"* || "$bth_err" == *"Would release"* ]]; then
        bth_report+=" [$bth_mode-$bth_case-$bth_fmt: rc=$bth_rc err=$bth_err out=$bth_out log=$(cat "$STUB_LOG")]"
      fi
    done
  done

  # Control: a valid user TARGET_HOME still previews shared rollback and home cleanup cleanly.
  bth_valid_uid="$bth_root_uid"
  [[ "$bth_mode" != nonroot ]] || bth_valid_uid="$EUID"
  : >"$STUB_LOG"
  set +e
  bth_ok_dry="$(bth_run "$bth_mode" "$bth_dir/home" "" "1001" "$bth_dir/${bth_mode}-ok-dry.err" --dry-run)"
  bth_ok_dry_rc=$?
  bth_ok_json="$(bth_run "$bth_mode" "$bth_dir/home" "" "1001" "$bth_dir/${bth_mode}-ok-json.err" --dry-run --json)"
  bth_ok_json_rc=$?
  set -e
  if [[ $bth_ok_dry_rc -ne 0 || -s "$bth_dir/${bth_mode}-ok-dry.err" ]] ||
    grep -Eq '^systemctl (enable|disable|link|daemon-reload)' "$STUB_LOG" ||
    [[ "$bth_ok_dry" != *"Dry run: no files or systemd units will be modified."* ||
      "$bth_ok_dry" != *"Would restore $bth_dir/shared/login from backup"* ||
      "$bth_ok_dry" != *"Would restore $bth_dir/home/.bash_profile from backup."* ||
      "$bth_ok_dry" != *"Would remove managed lightXDM TTY1 auto-start hook from $bth_dir/home/.zprofile"* ||
      "$bth_ok_dry" != *"Would remove $bth_dir/home/.local/state/lightxdm/install-choices."* ||
      "$bth_ok_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
    bth_report+=" [$bth_mode-valid-dry: rc=$bth_ok_dry_rc err=$(cat "$bth_dir/${bth_mode}-ok-dry.err") out=$bth_ok_dry]"
  fi
  if [[ $bth_ok_json_rc -ne 0 || -s "$bth_dir/${bth_mode}-ok-json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, owner_uid = sys.argv[2], int(sys.argv[3])
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is False, d
assert d["target_home"] == home and d["machine_owner_uid"] == owner_uid, d
assert d["warnings"] == [], d["warnings"]
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["polkit"]["status"] == "remove", d["polkit"]
assert d["autologin"]["status"] == "disable", d["autologin"]
assert d["display_managers"]["status"] == "reenable", d["display_managers"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove", d["state_files"]
assert any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$bth_ok_json" "$bth_dir/home" "$bth_valid_uid"; }; then
    bth_report+=" [$bth_mode-valid-json: rc=$bth_ok_json_rc err=$(cat "$bth_dir/${bth_mode}-ok-json.err") out=$bth_ok_json]"
  fi
done

# Control: direct-root --keyring-only --dry-run [--json] inspects no TARGET_HOME and keeps existing output.
: >"$STUB_LOG"
set +e
bth_ko_dry="$(bth_run root "" "" "1001" "$bth_dir/root-ko-dry.err" --keyring-only --dry-run)"
bth_ko_dry_rc=$?
bth_ko_json="$(bth_run root "" "" "1001" "$bth_dir/root-ko-json.err" --keyring-only --dry-run --json)"
bth_ko_json_rc=$?
set -e
if [[ $bth_ko_dry_rc -ne 0 || -s "$bth_dir/root-ko-dry.err" || -s "$STUB_LOG" ]] ||
  [[ "$bth_ko_dry" != *"Would restore $bth_dir/shared/login from backup"* ||
    "$bth_ko_dry" != *"Would remove $bth_dir/shared/pam-keyring."* ||
    "$bth_ko_dry" != *"Dry run (--keyring-only): dotfiles, autologin, the Polkit rule and display managers would stay unchanged."* ||
    "$bth_ko_dry" == *".bash_profile"* || "$bth_ko_dry" == *"sddm.service"* ]]; then
  bth_report+=" [root-ko-dry: rc=$bth_ko_dry_rc err=$(cat "$bth_dir/root-ko-dry.err") out=$bth_ko_dry log=$(cat "$STUB_LOG")]"
fi
if [[ $bth_ko_json_rc -ne 0 || -s "$bth_dir/root-ko-json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
owner_uid = int(sys.argv[2])
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is True, d
assert d["target_home"] is None and d["machine_owner_uid"] == owner_uid, d
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["pam_keyring_state"]["status"] == "remove", d["pam_keyring_state"]
assert d["polkit"]["status"] == "kept-keyring-only", d["polkit"]
assert d["autologin"]["status"] == "kept-keyring-only", d["autologin"]
assert d["display_managers"]["status"] == "kept-keyring-only", d["display_managers"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [], d
assert d["state_files"]["dir"] is None and d["state_files"]["status"] == "kept-keyring-only", d["state_files"]
' "$bth_ko_json" "$bth_root_uid"; }; then
  bth_report+=" [root-ko-json: rc=$bth_ko_json_rc err=$(cat "$bth_dir/root-ko-json.err") out=$bth_ko_json]"
fi

if [[ "$(sha256sum -- "${bth_tracked_files[@]}")" != "$bth_hashes_before" ]]; then
  bth_report+=" [files-modified]"
fi

if [[ -z "$bth_report" ]]; then
  pass "uninstall --dry-run rejects UID 0, unmapped UID, and GID 0 TARGET_HOME while preserving valid and direct-root --keyring-only previews"
else
  fail "uninstall --dry-run target-home account validation:$bth_report"
fi

# Case 62: Under real root (unshare -r), uninstall.sh --dry-run and --dry-run --json drop
# privileges to target_uid:target_gid via setpriv just like live uninstall_home, so mode-000
# home dotfiles, backups, config directories, and state directories report comparison/access
# failure with needs_root=false, withhold ownership release, and match live uninstall_home,
# while accessible homes still preview and complete full rollback cleanly.
if [[ $can_unshare -eq 0 ]]; then
  skip "root uninstall --dry-run drops privileges to target_uid to match live uninstall_home (unshare -r unavailable)"
else
  rhp_dir="$TMP_DIR/root_home_preview"
  rm -rf -- "$rhp_dir"
  mkdir -p "$rhp_dir"
  rhp_runner=(unshare -r bash)
  [[ $EUID -ne 0 ]] || rhp_runner=(bash)

  rhp_orig=$'# original user bash_profile\nexport RHP_ORIG=1\n'
  rhp_edited=$'# edited user bash_profile\nexport RHP_EDITED=1\n'
  printf '%s' "$rhp_orig" >"$rhp_dir/expected.orig"
  printf '%s' "$rhp_edited" >"$rhp_dir/expected.edited"

  rhp_setup_case() {
    local case_dir="$1"
    rm -rf -- "$case_dir"
    mkdir -p "$case_dir/home" "$case_dir/state/lightxdm" "$case_dir/owner" "$case_dir/shared/getty.d"
    chmod 755 -- "$case_dir/owner"
    printf '1000\n' >"$case_dir/owner/owner-uid"
    chmod 644 -- "$case_dir/owner/owner-uid"
    printf '%s\n' "$case_dir/state" >"$case_dir/home/.lightxdm-state-home"
    printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
      >"$case_dir/shared/login.lightxdm.bak"
    printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
      'auth       optional   pam_gnome_keyring.so' \
      'session    include      system-local-login' \
      'session    optional   pam_gnome_keyring.so auto_start' >"$case_dir/shared/login"
    printf 'gnome\n' >"$case_dir/shared/pam-keyring"
    # shellcheck disable=SC2016  # $TERM is literal systemd syntax
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
      >"$case_dir/shared/getty.d/lightxdm-autologin.conf"
    cp -- "$POLKIT_RULE_SRC" "$case_dir/shared/49-nopasswd.rules"
  }

  rhp_run() {
    local case_dir="$1" err_file="$2"
    shift 2
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
      HOME="$case_dir/home" TARGET_HOME="$case_dir/home" \
      MACHINE_OWNER_FILE="$case_dir/owner/owner-uid" \
      PATH="$STUB_BIN:$PATH" \
      LOGIN_FILE="$case_dir/shared/login" \
      GNOME_SESSION_TYPE_DEST="$case_dir/shared/missing-gnome" \
      PAM_KEYRING_STATE="$case_dir/shared/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$case_dir/shared/missing-base" \
      DM_STATE_FILE="$case_dir/shared/missing-dm" \
      DISPLAY_MANAGER_LINK="$case_dir/shared/no-link" \
      OVERRIDE_DIR="$case_dir/shared/getty.d" \
      POLKIT_RULE="$case_dir/shared/49-nopasswd.rules" \
      "${rhp_runner[@]}" "$REPO_ROOT/uninstall.sh" "$@" 2>"$err_file"
  }

  rhp_report=""

  for rhp_case in dotfile-with-bak dotfile-absent-and-bare backup-mode000 config-dir-mode000 state-dir-mode000 accessible-control; do
    rhp_case_dir="$rhp_dir/$rhp_case"
    rhp_home="$rhp_case_dir/home"
    rhp_state="$rhp_case_dir/state"
    rhp_setup_case "$rhp_case_dir"
    rhp_restore_paths=()
    rhp_restore_modes=()

    case "$rhp_case" in
      dotfile-with-bak)
        printf '%s' "$rhp_edited" >"$rhp_home/.bash_profile"
        printf '%s' "$rhp_orig" >"$rhp_home/.bash_profile.lightxdm.bak"
        printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        chmod 000 -- "$rhp_home/.bash_profile"
        rhp_restore_paths=("$rhp_home/.bash_profile")
        rhp_restore_modes=(600)
        ;;
      dotfile-absent-and-bare)
        cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$rhp_home/.xinitrc"
        : >"$rhp_home/.xinitrc.lightxdm.absent"
        cp -- "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$rhp_home/.wayland-session"
        cat >"$rhp_home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
        printf '0000000000000000000000000000000000000000000000000000000000000000  .xinitrc\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        chmod 000 -- "$rhp_home/.xinitrc" "$rhp_home/.wayland-session" "$rhp_home/.zprofile"
        rhp_restore_paths=("$rhp_home/.xinitrc" "$rhp_home/.wayland-session" "$rhp_home/.zprofile")
        rhp_restore_modes=(600 600 600)
        ;;
      backup-mode000)
        cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$rhp_home/.bash_profile"
        printf '%s' "$rhp_orig" >"$rhp_home/.bash_profile.lightxdm.bak"
        printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        chmod 000 -- "$rhp_home/.bash_profile.lightxdm.bak"
        rhp_restore_paths=("$rhp_home/.bash_profile.lightxdm.bak")
        rhp_restore_modes=(600)
        ;;
      config-dir-mode000)
        mkdir -p "$rhp_home/.config/autostart" "$rhp_home/.config/fish"
        cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" \
          "$rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
        cat >"$rhp_home/.config/fish/config.fish" <<'EOF'
# user fish config
# >>> lightXDM TTY1 auto-start >>>
echo fish
# <<< lightXDM TTY1 auto-start <<<
EOF
        printf '0000000000000000000000000000000000000000000000000000000000000000  .config/autostart/lightxdm-gpg-agent-tty.desktop\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        chmod 000 -- "$rhp_home/.config"
        rhp_restore_paths=("$rhp_home/.config")
        rhp_restore_modes=(755)
        ;;
      state-dir-mode000)
        printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        printf '.config/custom/hook.zsh\n' >"$rhp_state/lightxdm/installed-shell-hooks"
        printf 'de=i3\nno_packages=1\n' >"$rhp_state/lightxdm/install-choices"
        chmod 000 -- "$rhp_state/lightxdm"
        rhp_restore_paths=("$rhp_state/lightxdm")
        rhp_restore_modes=(755)
        ;;
      accessible-control)
        cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$rhp_home/.bash_profile"
        printf '%s' "$rhp_orig" >"$rhp_home/.bash_profile.lightxdm.bak"
        cat >"$rhp_home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
        printf 'de=i3\nno_packages=1\n' >"$rhp_state/lightxdm/install-choices"
        printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        ;;
    esac

    set +e
    rhp_dry_out="$(rhp_run "$rhp_case_dir" "$rhp_case_dir/dry.err" --dry-run)"
    rhp_dry_rc=$?
    rhp_json_out="$(rhp_run "$rhp_case_dir" "$rhp_case_dir/json.err" --dry-run --json)"
    rhp_json_rc=$?
    rhp_live_out="$(rhp_run "$rhp_case_dir" "$rhp_case_dir/live.err")"
    rhp_live_rc=$?
    set -e

    rhp_modes_after=()
    for ((rhp_i = 0; rhp_i < ${#rhp_restore_paths[@]}; rhp_i++)); do
      rhp_modes_after+=("$(stat -c '%a' -- "${rhp_restore_paths[$rhp_i]}" 2>/dev/null || true)")
      chmod "${rhp_restore_modes[$rhp_i]}" -- "${rhp_restore_paths[$rhp_i]}" 2>/dev/null || true
    done
    rhp_dry_err="$(cat -- "$rhp_case_dir/dry.err")"
    rhp_live_err="$(cat -- "$rhp_case_dir/live.err")"

    case "$rhp_case" in
      dotfile-with-bak)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot compare $rhp_home/.bash_profile against lightXDM templates; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched."* ]] ||
          [[ "$rhp_dry_out" != *"Skipped check on $rhp_home/.bash_profile (comparison failed; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched)."* ]] ||
          [[ "$rhp_dry_out" != *"Would keep $rhp_state/lightxdm/installed-dotfiles for retry."* ]] ||
          [[ "$rhp_dry_out" == *"Would restore $rhp_home/.bash_profile"* || "$rhp_dry_out" == *"Would save edited"* ||
            "$rhp_dry_out" == *"without root"* || "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
assert d["machine_owner_uid"] == 1000, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
bp = dots[".bash_profile"]
assert bp["action"] == "unknown-compare-failed", bp
assert bp["edited_backup"] is None, bp
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "keep" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "keep" and sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert any(f"Cannot compare {home}/.bash_profile" in w for w in d["warnings"]), d["warnings"]
assert not any(f"Would restore {home}/.bash_profile" in a or "Would save edited" in a or "without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[0]}" != "0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot compare $rhp_home/.bash_profile against lightXDM templates; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          ! cmp -s -- "$rhp_home/.bash_profile" "$rhp_dir/expected.edited" ||
          ! cmp -s -- "$rhp_home/.bash_profile.lightxdm.bak" "$rhp_dir/expected.orig" ||
          compgen -G "$rhp_home/.bash_profile.lightxdm-edited*" >/dev/null ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc mode=${rhp_modes_after[0]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      dotfile-absent-and-bare)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_home/.zprofile; skipping shell hook cleanup."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot compare $rhp_home/.xinitrc against lightXDM templates; leaving $rhp_home/.xinitrc untouched."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot compare $rhp_home/.wayland-session against lightXDM templates; leaving $rhp_home/.wayland-session untouched."* ]] ||
          [[ "$rhp_dry_out" != *"Would keep $rhp_state/lightxdm/installed-dotfiles for retry."* ]] ||
          [[ "$rhp_dry_out" == *"Would remove $rhp_home/.xinitrc."* || "$rhp_dry_out" == *"Would remove $rhp_home/.xinitrc.lightxdm.absent."* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.wayland-session."* ||
            "$rhp_dry_out" == *"Would remove managed lightXDM TTY1 auto-start hook from $rhp_home/.zprofile"* ||
            "$rhp_dry_out" == *"without root"* || "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".xinitrc"]["action"] == "unknown-compare-failed" and dots[".xinitrc"]["remove_absent_marker"] is False, dots[".xinitrc"]
assert dots[".wayland-session"]["action"] == "unknown-compare-failed", dots[".wayland-session"]
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "unknown-access-failed", hooks
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "keep" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "keep" and sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert not any("without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[*]}" != "0 0 0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot read $rhp_home/.zprofile; skipping shell hook cleanup."* ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot compare $rhp_home/.xinitrc against lightXDM templates; leaving $rhp_home/.xinitrc untouched."* ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot compare $rhp_home/.wayland-session against lightXDM templates; leaving $rhp_home/.wayland-session untouched."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          ! cmp -s -- "$rhp_home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-i3" ||
          [[ ! -f "$rhp_home/.xinitrc.lightxdm.absent" ]] ||
          ! cmp -s -- "$rhp_home/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-plasma" ||
          ! grep -Fq "lightXDM TTY1 auto-start" "$rhp_home/.zprofile" ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc modes=${rhp_modes_after[*]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      backup-mode000)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot compare $rhp_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched."* ]] ||
          [[ "$rhp_dry_out" != *"Skipped check on $rhp_home/.bash_profile.lightxdm.bak (comparison failed; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched)."* ]] ||
          [[ "$rhp_dry_out" != *"Would keep $rhp_state/lightxdm/installed-dotfiles for retry."* ]] ||
          [[ "$rhp_dry_out" == *"Would restore $rhp_home/.bash_profile"* || "$rhp_dry_out" == *"without root"* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
bp = dots[".bash_profile"]
assert bp["action"] == "unknown-compare-failed" and bp["remove_past_backup"] is False, bp
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "keep" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "keep" and sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert not any(f"Would restore {home}/.bash_profile" in a or "without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[0]}" != "0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot compare $rhp_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          ! cmp -s -- "$rhp_home/.bash_profile" "$REPO_ROOT/dotfiles/.bash_profile" ||
          ! cmp -s -- "$rhp_home/.bash_profile.lightxdm.bak" "$rhp_dir/expected.orig" ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc mode=${rhp_modes_after[0]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      config-dir-mode000)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_home/.config/fish/config.fish; skipping shell hook cleanup."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot access parent directory of $rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop; skipping dotfile cleanup."* ]] ||
          [[ "$rhp_dry_out" != *"Skipped check on $rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop (parent directory unsearchable)."* ]] ||
          [[ "$rhp_dry_out" != *"Would keep $rhp_state/lightxdm/installed-dotfiles for retry."* ]] ||
          [[ "$rhp_dry_out" == *"without root"* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop."* ||
            "$rhp_dry_out" == *"Would remove managed lightXDM TTY1 auto-start hook from $rhp_home/.config/fish/config.fish"* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".config/autostart/lightxdm-gpg-agent-tty.desktop"]["action"] == "unknown-access-failed", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.config/fish/config.fish"] == "unknown-access-failed", hooks
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "keep" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "keep" and sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert not any("without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[0]}" != "0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot read $rhp_home/.config/fish/config.fish; skipping shell hook cleanup."* ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot access parent directory of $rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop; skipping dotfile cleanup."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          ! cmp -s -- "$rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop" "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" ||
          ! grep -Fq "lightXDM TTY1 auto-start" "$rhp_home/.config/fish/config.fish" ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc mode=${rhp_modes_after[0]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      state-dir-mode000)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_state/lightxdm/installed-dotfiles to locate installed GPG autostart entries."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_state/lightxdm/installed-shell-hooks; skipping custom shell hook lookup."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_state/lightxdm; skipping state file lookup."* ]] ||
          [[ "$rhp_dry_out" == *"without root"* || "$rhp_dry_out" == *"Would remove $rhp_state/lightxdm"* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
state = sys.argv[2]
assert d["needs_root"] is False, d
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "unknown-access-failed" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
for name in ("installed-shell-hooks", "startx-attempts", "install-choices", "installed-dotfiles"):
    assert sfiles[name] == "unknown-access-failed", sfiles
assert sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert not any("without root" in a or f"Would remove {state}/lightxdm" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[0]}" != "0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot read $rhp_state/lightxdm/installed-dotfiles to locate installed GPG autostart entries."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_state/lightxdm/installed-shell-hooks" || ! -f "$rhp_state/lightxdm/install-choices" ]] ||
          [[ ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc mode=${rhp_modes_after[0]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      accessible-control)
        if [[ $rhp_dry_rc -ne 0 || -s "$rhp_case_dir/dry.err" ]] ||
          [[ "$rhp_dry_out" != *"Would restore $rhp_home/.bash_profile from backup."* ]] ||
          [[ "$rhp_dry_out" != *"Would remove managed lightXDM TTY1 auto-start hook from $rhp_home/.zprofile"* ]] ||
          [[ "$rhp_dry_out" != *"Would remove $rhp_state/lightxdm/install-choices."* ]] ||
          [[ "$rhp_dry_out" != *"Would remove $rhp_state/lightxdm/installed-dotfiles."* ]] ||
          [[ "$rhp_dry_out" != *"Would remove $rhp_state/lightxdm if empty."* ]] ||
          [[ "$rhp_dry_out" != *"Would remove $rhp_home/.lightxdm-state-home."* ]] ||
          [[ "$rhp_dry_out" != *"Would release machine login ownership after a successful uninstall."* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "remove" and sf["remove_dir_if_empty"] is True, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["install-choices"] == "remove" and sfiles["installed-dotfiles"] == "remove" and sfiles[".lightxdm-state-home"] == "remove", sfiles
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -ne 0 ]] ||
          ! cmp -s -- "$rhp_home/.bash_profile" "$rhp_dir/expected.orig" ||
          [[ -e "$rhp_home/.bash_profile.lightxdm.bak" || ! -f "$rhp_home/.zprofile" ]] ||
          grep -Fq "lightXDM TTY1 auto-start" "$rhp_home/.zprofile" ||
          ! grep -Fxq "# user zsh config" "$rhp_home/.zprofile" ||
          [[ -e "$rhp_state/lightxdm" || -e "$rhp_home/.lightxdm-state-home" || -e "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
    esac
  done

  if [[ -z "$rhp_report" ]]; then
    pass "root uninstall --dry-run drops privileges to target_uid to match live uninstall_home on inaccessible home files, backups and state directories"
  else
    fail "root uninstall --dry-run privilege drop:$rhp_report"
  fi
fi

# Case 63: Non-root dry-run emits consistent warnings and unknown-needs-root across backup,
# past-backup, absent-marker, and unmarked unreadable dotfiles (while simulated root reports
# unknown-compare-failed with needs_root=false), and preview_uninstall omits ownership release
# whenever PAM or DM state is unknown-needs-root while preserving it when all state is readable.
upw_dir="$TMP_DIR/unreadable_preview_warnings"
rm -rf -- "$upw_dir"
mkdir -p "$upw_dir/owner"
chmod 755 -- "$upw_dir/owner"
upw_owner_file="$upw_dir/owner/owner-uid"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$upw_owner_file"
chmod 644 -- "$upw_owner_file"

upw_run_dry() {
  local script="$1" home="$2" login_file="$3" dm_file="$4" err_file="$5"
  shift 5
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
    HOME="$home" TARGET_HOME="$home" \
    MACHINE_OWNER_FILE="$upw_owner_file" \
    PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$login_file" \
    GNOME_SESSION_TYPE_DEST="$upw_dir/missing-gnome" \
    PAM_KEYRING_STATE="$upw_dir/missing-kr" \
    PAM_LOGIN_BASE_STATE="$upw_dir/missing-base" \
    DM_STATE_FILE="$dm_file" \
    DISPLAY_MANAGER_LINK="$upw_dir/no-link" \
    OVERRIDE_DIR="$upw_dir/missing-getty" \
    POLKIT_RULE="$upw_dir/missing-polkit" \
    bash "$script" "$@" 2>"$err_file"
}

upw_report=""

if [[ $EUID -ne 0 ]]; then
  upw_sim="$upw_dir/sim_root"
  mkdir -p "$upw_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/uninstall.sh" >"$upw_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/lib/uninstall-home.sh" >"$upw_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/common.sh" "$upw_sim/lib/common.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$upw_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$upw_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$upw_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$upw_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$upw_sim/enable-autologin.sh"

  # 1) Unreadable dotfiles across backup, past-backup, absent-marker, and unmarked branches
  upw_df_home="$upw_dir/df_home"
  upw_df_state="$upw_dir/df_state"
  mkdir -p "$upw_df_home" "$upw_df_state/lightxdm"
  printf '%s\n' "$upw_df_state" >"$upw_df_home/.lightxdm-state-home"
  printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
    >"$upw_df_state/lightxdm/installed-dotfiles"
  printf '# edited bash_profile\n' >"$upw_df_home/.bash_profile"
  printf '# original bash_profile\n' >"$upw_df_home/.bash_profile.lightxdm.bak"
  cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$upw_df_home/.gpg-agent-gnome"
  cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$upw_df_home/.gpg-agent-gnome.lightxdm.bak"
  cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$upw_df_home/.xinitrc"
  : >"$upw_df_home/.xinitrc.lightxdm.absent"
  cp -- "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$upw_df_home/.wayland-session"
  chmod 000 -- "$upw_df_home/.bash_profile" "$upw_df_home/.gpg-agent-gnome" \
    "$upw_df_home/.xinitrc" "$upw_df_home/.wayland-session"

  set +e
  upw_df_dry="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_df_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/df.dry.err" --dry-run)"
  upw_df_dry_rc=$?
  upw_df_json="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_df_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/df.json.err" --dry-run --json)"
  upw_df_json_rc=$?
  upw_sim_dry="$(upw_run_dry "$upw_sim/uninstall.sh" "$upw_df_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/sim.dry.err" --dry-run)"
  upw_sim_dry_rc=$?
  upw_sim_json="$(upw_run_dry "$upw_sim/uninstall.sh" "$upw_df_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/sim.json.err" --dry-run --json)"
  upw_sim_json_rc=$?
  set -e

  chmod 600 -- "$upw_df_home/.bash_profile" "$upw_df_home/.gpg-agent-gnome" \
    "$upw_df_home/.xinitrc" "$upw_df_home/.wayland-session"
  upw_df_dry_err="$(cat -- "$upw_dir/df.dry.err")"
  upw_sim_dry_err="$(cat -- "$upw_dir/sim.dry.err")"

  if [[ $upw_df_dry_rc -ne 0 ]] ||
    [[ "$upw_df_dry_err" != *"Warning: Cannot read $upw_df_home/.bash_profile to compare against lightXDM templates; leaving $upw_df_home/.bash_profile and $upw_df_home/.bash_profile.lightxdm.bak untouched."* ]] ||
    [[ "$upw_df_dry_err" != *"Warning: Cannot read $upw_df_home/.gpg-agent-gnome to compare against lightXDM templates; leaving $upw_df_home/.gpg-agent-gnome and $upw_df_home/.gpg-agent-gnome.lightxdm.bak untouched."* ]] ||
    [[ "$upw_df_dry_err" != *"Warning: Cannot read $upw_df_home/.xinitrc to compare against lightXDM templates; leaving $upw_df_home/.xinitrc untouched."* ]] ||
    [[ "$upw_df_dry_err" != *"Warning: Cannot read $upw_df_home/.wayland-session to compare against lightXDM templates; leaving $upw_df_home/.wayland-session untouched."* ]] ||
    [[ "$upw_df_dry" != *"Skipped check on $upw_df_home/.bash_profile (unreadable without root)."* ]] ||
    [[ "$upw_df_dry" != *"Skipped check on $upw_df_home/.gpg-agent-gnome (unreadable without root)."* ]] ||
    [[ "$upw_df_dry" != *"Skipped check on $upw_df_home/.xinitrc (unreadable without root)."* ]] ||
    [[ "$upw_df_dry" != *"Skipped check on $upw_df_home/.wayland-session (unreadable without root)."* ]] ||
    [[ "$upw_df_dry" == *"Would restore $upw_df_home/.bash_profile"* ||
      "$upw_df_dry" == *"Would remove $upw_df_home/.gpg-agent-gnome"* ||
      "$upw_df_dry" == *"Would remove $upw_df_home/.xinitrc"* ||
      "$upw_df_dry" == *"Would remove $upw_df_home/.wayland-session"* ||
      "$upw_df_dry" == *"Would keep $upw_df_home/.wayland-session"* ||
      "$upw_df_dry" == *"Would release machine login ownership"* ]]; then
    upw_report+=" [nonroot-df-dry: rc=$upw_df_dry_rc err=$upw_df_dry_err out=$upw_df_dry]"
  fi

  if [[ $upw_df_json_rc -ne 0 || -s "$upw_dir/df.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["needs_root"] is True, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
for name in (".bash_profile", ".gpg-agent-gnome", ".xinitrc", ".wayland-session"):
    entry = dots[name]
    assert entry["action"] == "unknown-needs-root", (name, entry)
    assert entry["remove_past_backup"] is False, (name, entry)
    assert entry["remove_absent_marker"] is False, (name, entry)
    assert entry["edited_backup"] is None, (name, entry)
want_warnings = [
    f"Warning: Cannot read {home}/.bash_profile to compare against lightXDM templates; leaving {home}/.bash_profile and {home}/.bash_profile.lightxdm.bak untouched.",
    f"Warning: Cannot read {home}/.gpg-agent-gnome to compare against lightXDM templates; leaving {home}/.gpg-agent-gnome and {home}/.gpg-agent-gnome.lightxdm.bak untouched.",
    f"Warning: Cannot read {home}/.xinitrc to compare against lightXDM templates; leaving {home}/.xinitrc untouched.",
    f"Warning: Cannot read {home}/.wayland-session to compare against lightXDM templates; leaving {home}/.wayland-session untouched.",
]
for w in want_warnings:
    assert w in d["warnings"], (w, d["warnings"])
assert d["state_files"]["status"] == "keep", d["state_files"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$upw_df_json" "$upw_df_home"; }; then
    upw_report+=" [nonroot-df-json: rc=$upw_df_json_rc err=$(cat -- "$upw_dir/df.json.err") out=$upw_df_json]"
  fi

  if [[ $upw_sim_dry_rc -ne 0 ]] ||
    [[ "$upw_sim_dry_err" != *"Warning: Cannot compare $upw_df_home/.bash_profile against lightXDM templates; leaving $upw_df_home/.bash_profile and $upw_df_home/.bash_profile.lightxdm.bak untouched."* ]] ||
    [[ "$upw_sim_dry_err" != *"Warning: Cannot compare $upw_df_home/.gpg-agent-gnome against lightXDM templates; leaving $upw_df_home/.gpg-agent-gnome and $upw_df_home/.gpg-agent-gnome.lightxdm.bak untouched."* ]] ||
    [[ "$upw_sim_dry_err" != *"Warning: Cannot compare $upw_df_home/.xinitrc against lightXDM templates; leaving $upw_df_home/.xinitrc untouched."* ]] ||
    [[ "$upw_sim_dry_err" != *"Warning: Cannot compare $upw_df_home/.wayland-session against lightXDM templates; leaving $upw_df_home/.wayland-session untouched."* ]] ||
    [[ "$upw_sim_dry" == *"without root"* || "$upw_sim_dry" == *"Would release machine login ownership"* ]]; then
    upw_report+=" [simroot-df-dry: rc=$upw_sim_dry_rc err=$upw_sim_dry_err out=$upw_sim_dry]"
  fi

  if [[ $upw_sim_json_rc -ne 0 || -s "$upw_dir/sim.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
for name in (".bash_profile", ".gpg-agent-gnome", ".xinitrc", ".wayland-session"):
    entry = dots[name]
    assert entry["action"] == "unknown-compare-failed", (name, entry)
    assert entry["remove_past_backup"] is False, (name, entry)
    assert entry["remove_absent_marker"] is False, (name, entry)
    assert entry["edited_backup"] is None, (name, entry)
want_warnings = [
    f"Warning: Cannot compare {home}/.bash_profile against lightXDM templates; leaving {home}/.bash_profile and {home}/.bash_profile.lightxdm.bak untouched.",
    f"Warning: Cannot compare {home}/.gpg-agent-gnome against lightXDM templates; leaving {home}/.gpg-agent-gnome and {home}/.gpg-agent-gnome.lightxdm.bak untouched.",
    f"Warning: Cannot compare {home}/.xinitrc against lightXDM templates; leaving {home}/.xinitrc untouched.",
    f"Warning: Cannot compare {home}/.wayland-session against lightXDM templates; leaving {home}/.wayland-session untouched.",
]
for w in want_warnings:
    assert w in d["warnings"], (w, d["warnings"])
assert d["state_files"]["status"] == "keep", d["state_files"]
assert not any("without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$upw_sim_json" "$upw_df_home"; }; then
    upw_report+=" [simroot-df-json: rc=$upw_sim_json_rc err=$(cat -- "$upw_dir/sim.json.err") out=$upw_sim_json]"
  fi

  # 2) Non-root dry-run with accessible home and unreadable LOGIN_FILE, LOGIN_FILE.lightxdm.bak, or DM_STATE_FILE
  #    must omit machine login ownership release.
  upw_own_home="$upw_dir/own_home"
  mkdir -p "$upw_own_home/.local/state/lightxdm" "$upw_dir/shared"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$upw_own_home/.bash_profile"
  printf '# original bash_profile\n' >"$upw_own_home/.bash_profile.lightxdm.bak"
  printf 'de=i3\nno_packages=1\n' >"$upw_own_home/.local/state/lightxdm/install-choices"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$upw_dir/shared/login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
    'auth       optional   pam_gnome_keyring.so' \
    'session    include      system-local-login' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$upw_dir/shared/login"
  printf 'sddm.service\n' >"$upw_dir/shared/dm-state"

  for upw_case in unreadable-login unreadable-login-bak unreadable-dm; do
    case "$upw_case" in
      unreadable-login)
        upw_target="$upw_dir/shared/login"
        upw_want_pam="unknown-needs-root"
        upw_want_dm="reenable"
        upw_want_action="PAM ($upw_dir/shared/login): unknown (needs root"
        ;;
      unreadable-login-bak)
        upw_target="$upw_dir/shared/login.lightxdm.bak"
        upw_want_pam="unknown-needs-root"
        upw_want_dm="reenable"
        upw_want_action="PAM ($upw_dir/shared/login): unknown (needs root"
        ;;
      unreadable-dm)
        upw_target="$upw_dir/shared/dm-state"
        upw_want_pam="restore-from-backup"
        upw_want_dm="unknown-needs-root"
        upw_want_action="Disabled display managers ($upw_dir/shared/dm-state): unknown (needs root)."
        ;;
    esac
    chmod 000 -- "$upw_target"
    set +e
    upw_dry_out="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_own_home" "$upw_dir/shared/login" "$upw_dir/shared/dm-state" "$upw_dir/${upw_case}.dry.err" --dry-run)"
    upw_dry_rc=$?
    upw_json_out="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_own_home" "$upw_dir/shared/login" "$upw_dir/shared/dm-state" "$upw_dir/${upw_case}.json.err" --dry-run --json)"
    upw_json_rc=$?
    set -e
    chmod 600 -- "$upw_target"

    if [[ $upw_dry_rc -ne 0 || -s "$upw_dir/${upw_case}.dry.err" ]] ||
      [[ "$upw_dry_out" != *"$upw_want_action"* ]] ||
      [[ "$upw_dry_out" != *"Would restore $upw_own_home/.bash_profile from backup."* ]] ||
      [[ "$upw_dry_out" == *"Would release machine login ownership"* ]]; then
      upw_report+=" [$upw_case-dry: rc=$upw_dry_rc err=$(cat -- "$upw_dir/${upw_case}.dry.err") out=$upw_dry_out]"
    fi

    if [[ $upw_json_rc -ne 0 || -s "$upw_dir/${upw_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_pam, want_dm = sys.argv[2], sys.argv[3]
assert d["needs_root"] is True, d
assert d["pam"]["status"] == want_pam, d["pam"]
assert d["display_managers"]["status"] == want_dm, d["display_managers"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
assert d["state_files"]["status"] == "remove", d["state_files"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$upw_json_out" "$upw_want_pam" "$upw_want_dm"; }; then
      upw_report+=" [$upw_case-json: rc=$upw_json_rc err=$(cat -- "$upw_dir/${upw_case}.json.err") out=$upw_json_out]"
    fi
  done

  # 3) Non-regular unreadable entries (mode-000 directories) at managed dotfile paths fall through
  #    to the compare path: non-root dry-run reports keep/save-edited with needs_root=false,
  #    matching simulated root and live cleanup, while unreadable regular files still need root.
  upw_nr_home="$upw_dir/nonreg_home"
  upw_nr_state="$upw_dir/nonreg_state"
  mkdir -p "$upw_nr_home/.bash_profile" "$upw_nr_home/.gpg-agent-gnome" \
    "$upw_nr_home/.xinitrc" "$upw_nr_home/.wayland-session" "$upw_nr_state/lightxdm"
  printf '%s\n' "$upw_nr_state" >"$upw_nr_home/.lightxdm-state-home"
  printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
    >"$upw_nr_state/lightxdm/installed-dotfiles"
  printf '# original bash_profile\n' >"$upw_nr_home/.bash_profile.lightxdm.bak"
  cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$upw_nr_home/.gpg-agent-gnome.lightxdm.bak"
  : >"$upw_nr_home/.wayland-session.lightxdm.absent"
  chmod 000 -- "$upw_nr_home/.bash_profile" "$upw_nr_home/.gpg-agent-gnome" \
    "$upw_nr_home/.xinitrc" "$upw_nr_home/.wayland-session"

  set +e
  upw_nr_dry="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_nr_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/nr.dry.err" --dry-run)"
  upw_nr_dry_rc=$?
  upw_nr_json="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_nr_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/nr.json.err" --dry-run --json)"
  upw_nr_json_rc=$?
  upw_nr_sim_json="$(upw_run_dry "$upw_sim/uninstall.sh" "$upw_nr_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/nr.sim.json.err" --dry-run --json)"
  upw_nr_sim_json_rc=$?
  set -e

  cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$upw_nr_home/.gpg-agent-kwallet"
  chmod 000 -- "$upw_nr_home/.gpg-agent-kwallet"
  set +e
  upw_nr_mix_json="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_nr_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/nr.mix.json.err" --dry-run --json)"
  upw_nr_mix_json_rc=$?
  set -e
  chmod 600 -- "$upw_nr_home/.gpg-agent-kwallet"
  rm -f -- "$upw_nr_home/.gpg-agent-kwallet"

  set +e
  # shellcheck disable=SC2016  # expand inside the child shell
  upw_nr_live="$(
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$upw_nr_home" TARGET_HOME="$upw_nr_home" \
      bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" \
      2>"$upw_dir/nr.live.err"
  )"
  upw_nr_live_rc=$?
  set -e

  upw_nr_xinit_mode="$(stat -c '%a' -- "$upw_nr_home/.xinitrc" 2>/dev/null || true)"
  for upw_nr_p in \
    "$upw_nr_home/.xinitrc" \
    "$upw_nr_home/.bash_profile" "$upw_nr_home/.bash_profile.lightxdm-edited" \
    "$upw_nr_home/.gpg-agent-gnome" "$upw_nr_home/.gpg-agent-gnome.lightxdm-edited" \
    "$upw_nr_home/.wayland-session" "$upw_nr_home/.wayland-session.lightxdm-edited"; do
    if [[ -d "$upw_nr_p" && ! -L "$upw_nr_p" ]]; then
      chmod 700 -- "$upw_nr_p"
    fi
  done

  if [[ $upw_nr_dry_rc -ne 0 || -s "$upw_dir/nr.dry.err" ]] ||
    [[ "$upw_nr_dry" != *"Would keep $upw_nr_home/.xinitrc (not an unmodified lightXDM template)."* ]] ||
    [[ "$upw_nr_dry" != *"Would save edited $upw_nr_home/.bash_profile to $upw_nr_home/.bash_profile.lightxdm-edited."* ]] ||
    [[ "$upw_nr_dry" != *"Would restore $upw_nr_home/.bash_profile from backup."* ]] ||
    [[ "$upw_nr_dry" != *"Would remove $upw_nr_home/.gpg-agent-gnome.lightxdm.bak (a file from an earlier lightXDM version)."* ]] ||
    [[ "$upw_nr_dry" != *"Would save edited $upw_nr_home/.gpg-agent-gnome to $upw_nr_home/.gpg-agent-gnome.lightxdm-edited."* ]] ||
    [[ "$upw_nr_dry" != *"Would save edited $upw_nr_home/.wayland-session to $upw_nr_home/.wayland-session.lightxdm-edited."* ]] ||
    [[ "$upw_nr_dry" != *"Would remove $upw_nr_home/.wayland-session.lightxdm.absent."* ]] ||
    [[ "$upw_nr_dry" != *"Would release machine login ownership after a successful uninstall."* ]] ||
    [[ "$upw_nr_dry" == *"without root"* || "$upw_nr_dry" == *"Skipped check"* ]]; then
    upw_report+=" [nonreg-dir-dry: rc=$upw_nr_dry_rc err=$(cat -- "$upw_dir/nr.dry.err") out=$upw_nr_dry]"
  fi

  if [[ $upw_nr_json_rc -ne 0 || -s "$upw_dir/nr.json.err" || $upw_nr_sim_json_rc -ne 0 || -s "$upw_dir/nr.sim.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
nonroot = json.loads(sys.argv[1])
simroot = json.loads(sys.argv[2])
home = sys.argv[3]
for label, d in (("nonroot", nonroot), ("simroot", simroot)):
    assert d["needs_root"] is False, (label, d)
    assert d["warnings"] == [], (label, d["warnings"])
    dots = {x["dotfile"]: x for x in d["dotfiles"]}
    assert dots[".xinitrc"]["action"] == "keep" and dots[".xinitrc"]["edited_backup"] is None, (label, dots[".xinitrc"])
    bp = dots[".bash_profile"]
    assert bp["action"] == "save-edited-and-restore-from-backup" and bp["edited_backup"] == f"{home}/.bash_profile.lightxdm-edited", (label, bp)
    gpg = dots[".gpg-agent-gnome"]
    assert gpg["action"] == "save-edited" and gpg["remove_past_backup"] is True and gpg["edited_backup"] == f"{home}/.gpg-agent-gnome.lightxdm-edited", (label, gpg)
    wl = dots[".wayland-session"]
    assert wl["action"] == "save-edited" and wl["remove_absent_marker"] is True and wl["edited_backup"] == f"{home}/.wayland-session.lightxdm-edited", (label, wl)
    assert d["state_files"]["status"] == "remove", (label, d["state_files"])
    assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), (label, d["actions"])
assert nonroot["dotfiles"] == simroot["dotfiles"], (nonroot["dotfiles"], simroot["dotfiles"])
' "$upw_nr_json" "$upw_nr_sim_json" "$upw_nr_home"; }; then
    upw_report+=" [nonreg-dir-json: rc=$upw_nr_json_rc sim_rc=$upw_nr_sim_json_rc err=$(cat -- "$upw_dir/nr.json.err") sim_err=$(cat -- "$upw_dir/nr.sim.json.err") out=$upw_nr_json sim_out=$upw_nr_sim_json]"
  fi

  if [[ $upw_nr_mix_json_rc -ne 0 || -s "$upw_dir/nr.mix.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is True, d
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".gpg-agent-kwallet"] == "unknown-needs-root", dots
assert dots[".xinitrc"] == "keep", dots
assert dots[".bash_profile"] == "save-edited-and-restore-from-backup", dots
assert dots[".gpg-agent-gnome"] == "save-edited", dots
assert dots[".wayland-session"] == "save-edited", dots
' "$upw_nr_mix_json"; }; then
    upw_report+=" [nonreg-dir-mix-json: rc=$upw_nr_mix_json_rc err=$(cat -- "$upw_dir/nr.mix.json.err") out=$upw_nr_mix_json]"
  fi

  if [[ $upw_nr_live_rc -ne 0 || -s "$upw_dir/nr.live.err" || "$upw_nr_xinit_mode" != "0" ]] ||
    [[ "$upw_nr_live" != *"Keeping $upw_nr_home/.xinitrc (not an unmodified lightXDM template)."* ]] ||
    [[ ! -d "$upw_nr_home/.xinitrc" || -L "$upw_nr_home/.xinitrc" ]] ||
    [[ ! -d "$upw_nr_home/.bash_profile.lightxdm-edited" || ! -f "$upw_nr_home/.bash_profile" || -e "$upw_nr_home/.bash_profile.lightxdm.bak" ]] ||
    [[ "$(cat -- "$upw_nr_home/.bash_profile")" != "# original bash_profile" ]] ||
    [[ ! -d "$upw_nr_home/.gpg-agent-gnome.lightxdm-edited" || -e "$upw_nr_home/.gpg-agent-gnome" || -e "$upw_nr_home/.gpg-agent-gnome.lightxdm.bak" ]] ||
    [[ ! -d "$upw_nr_home/.wayland-session.lightxdm-edited" || -e "$upw_nr_home/.wayland-session" || -e "$upw_nr_home/.wayland-session.lightxdm.absent" ]] ||
    [[ -e "$upw_nr_state/lightxdm" || -e "$upw_nr_home/.lightxdm-state-home" ]]; then
    upw_report+=" [nonreg-dir-live: rc=$upw_nr_live_rc xinit_mode=$upw_nr_xinit_mode err=$(cat -- "$upw_dir/nr.live.err") out=$upw_nr_live]"
  fi
fi

# Control: readable LOGIN_FILE, DM_STATE_FILE, and home dotfiles still emit ownership release.
upw_ctrl_home="$upw_dir/ctrl_home"
mkdir -p "$upw_ctrl_home/.local/state/lightxdm" "$upw_dir/ctrl_shared"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$upw_ctrl_home/.bash_profile"
printf '# original bash_profile\n' >"$upw_ctrl_home/.bash_profile.lightxdm.bak"
printf 'de=i3\nno_packages=1\n' >"$upw_ctrl_home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
  >"$upw_dir/ctrl_shared/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
  'auth       optional   pam_gnome_keyring.so' \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$upw_dir/ctrl_shared/login"
printf 'sddm.service\n' >"$upw_dir/ctrl_shared/dm-state"

set +e
upw_ctrl_dry="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_ctrl_home" "$upw_dir/ctrl_shared/login" "$upw_dir/ctrl_shared/dm-state" "$upw_dir/ctrl.dry.err" --dry-run)"
upw_ctrl_dry_rc=$?
upw_ctrl_json="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_ctrl_home" "$upw_dir/ctrl_shared/login" "$upw_dir/ctrl_shared/dm-state" "$upw_dir/ctrl.json.err" --dry-run --json)"
upw_ctrl_json_rc=$?
set -e

if [[ $upw_ctrl_dry_rc -ne 0 || -s "$upw_dir/ctrl.dry.err" ]] ||
  [[ "$upw_ctrl_dry" != *"Would restore $upw_dir/ctrl_shared/login from backup"* ]] ||
  [[ "$upw_ctrl_dry" != *"Would re-enable display manager: sddm.service"* ]] ||
  [[ "$upw_ctrl_dry" != *"Would restore $upw_ctrl_home/.bash_profile from backup."* ]] ||
  [[ "$upw_ctrl_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
  upw_report+=" [ctrl-dry: rc=$upw_ctrl_dry_rc err=$(cat -- "$upw_dir/ctrl.dry.err") out=$upw_ctrl_dry]"
fi

if [[ $upw_ctrl_json_rc -ne 0 || -s "$upw_dir/ctrl.json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is False, d
assert d["warnings"] == [], d["warnings"]
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["display_managers"]["status"] == "reenable", d["display_managers"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$upw_ctrl_json"; }; then
  upw_report+=" [ctrl-json: rc=$upw_ctrl_json_rc err=$(cat -- "$upw_dir/ctrl.json.err") out=$upw_ctrl_json]"
fi

if [[ -z "$upw_report" ]]; then
  pass "uninstall --dry-run warns consistently on unreadable dotfiles and omits ownership release when PAM or DM state is unknown-needs-root"
else
  fail "uninstall --dry-run unreadable dotfile warnings and unknown-state ownership:$upw_report"
fi

# Case 64: uninstall.sh --dry-run [--json] withholds machine login ownership release when
# autologin, Polkit, GNOME session-type, PAM login base, or PAM keyring state is unknown
# (unknown-needs-root or restore-from-backup-unreadable), while readable previews stay unchanged.
uos_dir="$TMP_DIR/unknown_shared_ownership"
rm -rf -- "$uos_dir"
mkdir -p "$uos_dir/home/.local/state/lightxdm" "$uos_dir/owner" "$uos_dir/shared/getty.d"
chmod 755 -- "$uos_dir/owner"
uos_owner_file="$uos_dir/owner/owner-uid"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$uos_owner_file"
chmod 644 -- "$uos_owner_file"

cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$uos_dir/home/.bash_profile"
printf '# original bash_profile\n' >"$uos_dir/home/.bash_profile.lightxdm.bak"
printf 'de=i3\nno_packages=1\n' >"$uos_dir/home/.local/state/lightxdm/install-choices"

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
  >"$uos_dir/shared/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
  'auth       optional   pam_gnome_keyring.so' \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$uos_dir/shared/login"
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$uos_dir/shared/gnome-session-type.conf"
printf '1.0-1\n' >"$uos_dir/shared/pam-login-base"
printf 'gnome\n' >"$uos_dir/shared/pam-keyring"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
  >"$uos_dir/shared/getty.d/lightxdm-autologin.conf"
cp -- "$POLKIT_RULE_SRC" "$uos_dir/shared/49-nopasswd.rules"
printf '// original polkit rule\n' >"$uos_dir/shared/49-nopasswd.rules.lightxdm.bak"

uos_run_dry() {
  local script="$1" err_file="$2"
  shift 2
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
    HOME="$uos_dir/home" TARGET_HOME="$uos_dir/home" \
    MACHINE_OWNER_FILE="$uos_owner_file" \
    PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$uos_dir/shared/login" \
    GNOME_SESSION_TYPE_DEST="$uos_dir/shared/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$uos_dir/shared/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$uos_dir/shared/pam-login-base" \
    DM_STATE_FILE="$uos_dir/shared/missing-dm" \
    DISPLAY_MANAGER_LINK="$uos_dir/shared/no-link" \
    OVERRIDE_DIR="$uos_dir/shared/getty.d" \
    POLKIT_RULE="$uos_dir/shared/49-nopasswd.rules" \
    bash "$script" "$@" 2>"$err_file"
}

uos_report=""

if [[ $EUID -ne 0 ]]; then
  for uos_case in unreadable-autologin unreadable-polkit-bak unreadable-gnome-session unreadable-pam-login-base \
    unreadable-pam-keyring unreadable-pam-keyring-dir; do
    case "$uos_case" in
      unreadable-autologin)
        uos_target="$uos_dir/shared/getty.d/lightxdm-autologin.conf"
        uos_json_key="autologin"
        uos_want_action="TTY1 autologin ($uos_dir/shared/getty.d): unknown (needs root)."
        ;;
      unreadable-polkit-bak)
        uos_target="$uos_dir/shared/49-nopasswd.rules.lightxdm.bak"
        uos_json_key="polkit"
        uos_want_action="Polkit rule ($uos_dir/shared/49-nopasswd.rules): unknown (needs root)."
        ;;
      unreadable-gnome-session)
        uos_target="$uos_dir/shared/gnome-session-type.conf"
        uos_json_key="gnome_session_type"
        uos_want_action="GNOME session-type config ($uos_dir/shared/gnome-session-type.conf): unknown (needs root)."
        ;;
      unreadable-pam-login-base)
        uos_target="$uos_dir/shared/pam-login-base"
        uos_json_key="pam_login_base_state"
        uos_want_action="PAM login base state ($uos_dir/shared/pam-login-base): unknown (needs root)."
        ;;
      unreadable-pam-keyring | unreadable-pam-keyring-dir)
        uos_target="$uos_dir/shared/pam-keyring"
        uos_json_key="pam_keyring_state"
        uos_want_action="PAM keyring state ($uos_dir/shared/pam-keyring): unknown (needs root)."
        ;;
    esac
    if [[ "$uos_case" == unreadable-pam-keyring-dir ]]; then
      mv -- "$uos_target" "$uos_target.saved"
      mkdir -- "$uos_target"
    fi
    chmod 000 -- "$uos_target"
    set +e
    uos_dry_out="$(uos_run_dry "$REPO_ROOT/uninstall.sh" "$uos_dir/${uos_case}.dry.err" --dry-run)"
    uos_dry_rc=$?
    uos_json_out="$(uos_run_dry "$REPO_ROOT/uninstall.sh" "$uos_dir/${uos_case}.json.err" --dry-run --json)"
    uos_json_rc=$?
    set -e
    chmod 600 -- "$uos_target"
    if [[ "$uos_case" == unreadable-pam-keyring-dir ]]; then
      rmdir -- "$uos_target"
      mv -- "$uos_target.saved" "$uos_target"
    fi

    if [[ $uos_dry_rc -ne 0 || -s "$uos_dir/${uos_case}.dry.err" ]] ||
      [[ "$uos_dry_out" != *"$uos_want_action"* ]] ||
      [[ "$uos_dry_out" != *"Would restore $uos_dir/home/.bash_profile from backup."* ]] ||
      [[ "$uos_dry_out" == *"Would release machine login ownership"* ]]; then
      uos_report+=" [$uos_case-dry: rc=$uos_dry_rc err=$(cat -- "$uos_dir/${uos_case}.dry.err") out=$uos_dry_out]"
    fi

    if [[ $uos_json_rc -ne 0 || -s "$uos_dir/${uos_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
key = sys.argv[2]
assert d["needs_root"] is True, d
assert d[key]["status"] == "unknown-needs-root", (key, d[key])
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
assert d["state_files"]["status"] == "remove", d["state_files"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$uos_json_out" "$uos_json_key"; }; then
      uos_report+=" [$uos_case-json: rc=$uos_json_rc err=$(cat -- "$uos_dir/${uos_case}.json.err") out=$uos_json_out]"
    fi
  done

  # Also verify Polkit restore-from-backup-unreadable withholds ownership release.
  uos_sim="$uos_dir/sim_root"
  mkdir -p "$uos_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/uninstall.sh" >"$uos_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/lib/uninstall-home.sh" >"$uos_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/common.sh" "$uos_sim/lib/common.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$uos_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$uos_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$uos_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$uos_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$uos_sim/enable-autologin.sh"

  chmod 000 -- "$uos_dir/shared/49-nopasswd.rules"
  set +e
  uos_pr_dry="$(uos_run_dry "$uos_sim/uninstall.sh" "$uos_dir/polkit-unreadable.dry.err" --dry-run)"
  uos_pr_dry_rc=$?
  uos_pr_json="$(uos_run_dry "$uos_sim/uninstall.sh" "$uos_dir/polkit-unreadable.json.err" --dry-run --json)"
  uos_pr_json_rc=$?
  set -e
  chmod 600 -- "$uos_dir/shared/49-nopasswd.rules"

  if [[ $uos_pr_dry_rc -ne 0 || -s "$uos_dir/polkit-unreadable.dry.err" ]] ||
    [[ "$uos_pr_dry" != *"Would restore $uos_dir/shared/49-nopasswd.rules from backup (existing rule unreadable without root to check edits)."* ]] ||
    [[ "$uos_pr_dry" == *"Would release machine login ownership"* ]]; then
    uos_report+=" [polkit-restore-unreadable-dry: rc=$uos_pr_dry_rc err=$(cat -- "$uos_dir/polkit-unreadable.dry.err") out=$uos_pr_dry]"
  fi
  if [[ $uos_pr_json_rc -ne 0 || -s "$uos_dir/polkit-unreadable.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is True, d
assert d["polkit"]["status"] == "restore-from-backup-unreadable", d["polkit"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$uos_pr_json"; }; then
    uos_report+=" [polkit-restore-unreadable-json: rc=$uos_pr_json_rc err=$(cat -- "$uos_dir/polkit-unreadable.json.err") out=$uos_pr_json]"
  fi
fi

# Control: when every shared record and the target home are readable, ownership release still appears.
set +e
uos_ctrl_dry="$(uos_run_dry "$REPO_ROOT/uninstall.sh" "$uos_dir/ctrl.dry.err" --dry-run)"
uos_ctrl_dry_rc=$?
uos_ctrl_json="$(uos_run_dry "$REPO_ROOT/uninstall.sh" "$uos_dir/ctrl.json.err" --dry-run --json)"
uos_ctrl_json_rc=$?
set -e

if [[ $uos_ctrl_dry_rc -ne 0 || -s "$uos_dir/ctrl.dry.err" ]] ||
  [[ "$uos_ctrl_dry" != *"Would disable TTY1 autologin (remove $uos_dir/shared/getty.d/lightxdm-autologin.conf)."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would restore $uos_dir/shared/49-nopasswd.rules from backup ($uos_dir/shared/49-nopasswd.rules.lightxdm.bak)."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would remove $uos_dir/shared/gnome-session-type.conf."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would remove $uos_dir/shared/pam-login-base."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would remove $uos_dir/shared/pam-keyring."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
  uos_report+=" [ctrl-dry: rc=$uos_ctrl_dry_rc err=$(cat -- "$uos_dir/ctrl.dry.err") out=$uos_ctrl_dry]"
fi

if [[ $uos_ctrl_json_rc -ne 0 || -s "$uos_dir/ctrl.json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is False, d
assert d["warnings"] == [], d["warnings"]
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["gnome_session_type"]["status"] == "remove", d["gnome_session_type"]
assert d["pam_login_base_state"]["status"] == "remove", d["pam_login_base_state"]
assert d["pam_keyring_state"]["status"] == "remove", d["pam_keyring_state"]
assert d["autologin"]["status"] == "disable", d["autologin"]
assert d["polkit"]["status"] == "restore-from-backup", d["polkit"]
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$uos_ctrl_json"; }; then
  uos_report+=" [ctrl-json: rc=$uos_ctrl_json_rc err=$(cat -- "$uos_dir/ctrl.json.err") out=$uos_ctrl_json]"
fi

if [[ -z "$uos_report" ]]; then
  pass "uninstall --dry-run withholds ownership release on every unknown shared status and preserves readable previews"
else
  fail "uninstall --dry-run unknown shared status ownership release:$uos_report"
fi

# Case 64b: Under real root (unshare -r), when the dropped-privilege target-home preview
# helper fails before writing its completion record (setpriv failure, silent zero-exit helper,
# or source failure under the existing setpriv stub), uninstall.sh --dry-run and
# --dry-run --json emit the target-home warning and withhold machine login ownership release.
if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "root uninstall --dry-run warns and withholds ownership release when target-home helper fails (unshare -r unavailable)"
else
  hf_dir="$TMP_DIR/root_preview_helper_fail"
  rm -rf -- "$hf_dir"
  mkdir -p "$hf_dir/home/.local/state/lightxdm" "$hf_dir/owner" "$hf_dir/shared/getty.d" \
    "$hf_dir/bin_fail" "$hf_dir/bin_zero" "$hf_dir/unreadable_repo"
  chmod 755 -- "$hf_dir/owner"
  hf_owner_file="$hf_dir/owner/owner-uid"
  printf '1000\n' >"$hf_owner_file"
  chmod 644 -- "$hf_owner_file"

  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$hf_dir/home/.bash_profile"
  printf '# original bash_profile\n' >"$hf_dir/home/.bash_profile.lightxdm.bak"
  printf 'de=i3\nno_packages=1\n' >"$hf_dir/home/.local/state/lightxdm/install-choices"

  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$hf_dir/shared/login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
    'auth       optional   pam_gnome_keyring.so' \
    'session    include      system-local-login' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$hf_dir/shared/login"
  printf 'gnome\n' >"$hf_dir/shared/pam-keyring"
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$hf_dir/shared/getty.d/lightxdm-autologin.conf"
  cp -- "$POLKIT_RULE_SRC" "$hf_dir/shared/49-nopasswd.rules"

  cat >"$hf_dir/bin_fail/setpriv" <<'EOF'
#!/usr/bin/env bash
echo "setpriv: simulated privilege-drop failure" >&2
exit 1
EOF
  cat >"$hf_dir/bin_zero/setpriv" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$hf_dir/bin_fail/setpriv" "$hf_dir/bin_zero/setpriv"

  cp -- "$REPO_ROOT/uninstall.sh" "$hf_dir/unreadable_repo/uninstall.sh"
  ln -s "$REPO_ROOT/lib" "$hf_dir/unreadable_repo/lib"
  ln -s "$REPO_ROOT/dotfiles" "$hf_dir/unreadable_repo/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$hf_dir/unreadable_repo/enable-autologin.sh"

  hf_runner=(unshare -r bash)
  [[ $EUID -ne 0 ]] || hf_runner=(bash)

  hf_run() {
    local run_path="$1" script="$2" err_file="$3"
    shift 3
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
      HOME="$hf_dir/home" TARGET_HOME="$hf_dir/home" \
      MACHINE_OWNER_FILE="$hf_owner_file" \
      PATH="$run_path" \
      LOGIN_FILE="$hf_dir/shared/login" \
      GNOME_SESSION_TYPE_DEST="$hf_dir/shared/missing-gnome" \
      PAM_KEYRING_STATE="$hf_dir/shared/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$hf_dir/shared/missing-base" \
      DM_STATE_FILE="$hf_dir/shared/missing-dm" \
      DISPLAY_MANAGER_LINK="$hf_dir/shared/no-link" \
      OVERRIDE_DIR="$hf_dir/shared/getty.d" \
      POLKIT_RULE="$hf_dir/shared/49-nopasswd.rules" \
      "${hf_runner[@]}" "$script" "$@" 2>"$err_file"
  }

  hf_report=""
  hf_want_warn="Warning: Could not preview the target home as UID 1000."
  hf_cases=(setpriv-fail setpriv-zero)
  if [[ $can_unshare -eq 1 ]]; then
    hf_cases+=(source-fail)
  fi

  for hf_case in "${hf_cases[@]}"; do
    hf_path="$STUB_BIN:$PATH"
    hf_script="$REPO_ROOT/uninstall.sh"
    case "$hf_case" in
      setpriv-fail) hf_path="$hf_dir/bin_fail:$STUB_BIN:$PATH" ;;
      setpriv-zero) hf_path="$hf_dir/bin_zero:$STUB_BIN:$PATH" ;;
      source-fail)
        hf_script="$hf_dir/unreadable_repo/uninstall.sh"
        chmod 000 -- "$hf_script"
        ;;
    esac
    set +e
    hf_dry_out="$(hf_run "$hf_path" "$hf_script" "$hf_dir/${hf_case}.dry.err" --dry-run)"
    hf_dry_rc=$?
    hf_json_out="$(hf_run "$hf_path" "$hf_script" "$hf_dir/${hf_case}.json.err" --dry-run --json)"
    hf_json_rc=$?
    set -e
    if [[ "$hf_case" == source-fail ]]; then
      chmod 600 -- "$hf_script"
    fi
    hf_dry_err="$(cat -- "$hf_dir/${hf_case}.dry.err")"

    if [[ $hf_dry_rc -ne 0 ]] ||
      [[ "$hf_dry_err" != *"$hf_want_warn"* ]] ||
      [[ "$hf_dry_out" != *"Would restore $hf_dir/shared/login from backup"* ]] ||
      [[ "$hf_dry_out" == *"Would restore $hf_dir/home/.bash_profile"* ||
        "$hf_dry_out" == *"Would release machine login ownership"* ]]; then
      hf_report+=" [$hf_case-dry: rc=$hf_dry_rc err=$hf_dry_err out=$hf_dry_out]"
    fi

    if [[ $hf_json_rc -ne 0 || -s "$hf_dir/${hf_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_warn = sys.argv[2]
assert d["mode"] == "uninstall-dry-run", d
assert d["machine_owner_uid"] == 1000, d
assert want_warn in d["warnings"], d["warnings"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
assert any("Would restore" in a and "login" in a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$hf_json_out" "$hf_want_warn"; }; then
      hf_report+=" [$hf_case-json: rc=$hf_json_rc err=$(cat -- "$hf_dir/${hf_case}.json.err") out=$hf_json_out]"
    fi
  done

  # Control: with working setpriv and readable repo, root preview emits no warning and keeps ownership release.
  if [[ $can_unshare -eq 1 ]]; then
    set +e
    hf_ok_dry="$(hf_run "$STUB_BIN:$PATH" "$REPO_ROOT/uninstall.sh" "$hf_dir/ok.dry.err" --dry-run)"
    hf_ok_dry_rc=$?
    hf_ok_json="$(hf_run "$STUB_BIN:$PATH" "$REPO_ROOT/uninstall.sh" "$hf_dir/ok.json.err" --dry-run --json)"
    hf_ok_json_rc=$?
    set -e
    if [[ $hf_ok_dry_rc -ne 0 || -s "$hf_dir/ok.dry.err" ]] ||
      [[ "$hf_ok_dry" != *"Would restore $hf_dir/home/.bash_profile from backup."* ]] ||
      [[ "$hf_ok_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
      hf_report+=" [ok-dry: rc=$hf_ok_dry_rc err=$(cat -- "$hf_dir/ok.dry.err") out=$hf_ok_dry]"
    fi
    if [[ $hf_ok_json_rc -ne 0 || -s "$hf_dir/ok.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$hf_ok_json"; }; then
      hf_report+=" [ok-json: rc=$hf_ok_json_rc err=$(cat -- "$hf_dir/ok.json.err") out=$hf_ok_json]"
    fi
  fi

  if [[ -z "$hf_report" ]]; then
    pass "root uninstall --dry-run warns and withholds ownership release when the target-home helper fails before reporting"
  else
    fail "root uninstall --dry-run target-home helper failure:$hf_report"
  fi
fi

# Case 65: Unowned root uninstall (preview and live) blocks with the owner hint when $LOGIN_FILE
# still carries managed PAM lines (GNOME_PAM_MARKER or LIGHTXDM_KEYRING_LINES) even without a PAM
# backup or other shared state, stops with a PAM review diagnosis when the managed-line probe fails
# or $LOGIN_FILE is unreadable, and lets stock/foreign-only login files and owned machines proceed.
uopm_dir="$TMP_DIR/root_unowned_pam_lines"
rm -rf -- "$uopm_dir"
mkdir -p "$uopm_dir/owner"
chmod 755 -- "$uopm_dir/owner"

uopm_root_runner=()
uopm_root_script="$REPO_ROOT/uninstall.sh"
uopm_path="$STUB_BIN:$PATH"
uopm_owner_uid=1000
if [[ $EUID -eq 0 ]]; then
  uopm_root_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  uopm_root_runner=(unshare -r bash)
else
  uopm_sim="$uopm_dir/sim"
  mkdir -p "$uopm_sim/lib" "$uopm_sim/bin"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/uninstall.sh" >"$uopm_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/common.sh" >"$uopm_sim/lib/common.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/uninstall-home.sh" >"$uopm_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$uopm_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$uopm_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$uopm_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$uopm_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$uopm_sim/enable-autologin.sh"
  cat >"$uopm_sim/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && -n "${UOPM_SIM_UID:-}" && "${2:-}" == "$UOPM_SIM_UID" && -n "${TARGET_HOME:-}" ]]; then
  printf 'testuser:x:%s:1001::%s:/bin/bash\n' "$UOPM_SIM_UID" "$TARGET_HOME"
  exit 0
fi
exec "$UOPM_ORIG_STUB_BIN/getent" "$@"
EOF
  chmod +x "$uopm_sim/bin/getent"
  uopm_path="$uopm_sim/bin:$uopm_path"
  uopm_root_runner=(bash)
  uopm_root_script="$uopm_sim/uninstall.sh"
  uopm_owner_uid="$EUID"
fi
if [[ $can_unshare -eq 0 ]]; then
  mkdir -p "$uopm_dir/bin"
  cat >"$uopm_dir/bin/setpriv" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $3 $5 $6 $7" == "--reuid --regid --init-groups --reset-env --" ]] || exit 1
exec env -i "${@:8}"
EOF
  chmod +x "$uopm_dir/bin/setpriv"
  uopm_path="$uopm_dir/bin:$uopm_path"
fi
printf -v uopm_cmd_install 'bash %q' "${uopm_root_script%/*}/install.sh"
uopm_owner_file="$uopm_dir/owner/owner-uid"

uopm_setup_case() {
  local case_dir="$1"
  rm -rf -- "$case_dir"
  mkdir -p "$case_dir/home/.local/state/lightxdm" "$case_dir/shared/getty.d"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$case_dir/home/.bash_profile"
  cat >"$case_dir/home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
  printf 'de=i3\nno_packages=1\n' >"$case_dir/home/.local/state/lightxdm/install-choices"
  printf '%s\n' '#%PAM-1.0' '' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$case_dir/shared/login"
}

uopm_run_root() {
  local case_dir="$1" owner_file="$2" target_home="$3" err_file="$4"
  shift 4
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
    HOME="$case_dir/home" TARGET_HOME="$target_home" \
    MACHINE_OWNER_FILE="$owner_file" \
    UOPM_SIM_UID="$EUID" UOPM_ORIG_STUB_BIN="$STUB_BIN" UOPM_OWNER_UID="$uopm_owner_uid" \
    UOPM_FAIL_LOGIN="${UOPM_FAIL_LOGIN:-}" \
    PATH="${UOPM_EXTRA_BIN:+$UOPM_EXTRA_BIN:}$uopm_path" \
    LOGIN_FILE="$case_dir/shared/login" \
    GNOME_SESSION_TYPE_DEST="$case_dir/shared/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$case_dir/shared/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$case_dir/shared/pam-login-base" \
    DM_STATE_FILE="$case_dir/shared/dm-state" \
    DISPLAY_MANAGER_LINK="$case_dir/shared/no-link" \
    OVERRIDE_DIR="$case_dir/shared/getty.d" \
    POLKIT_RULE="$case_dir/shared/49-nopasswd.rules" \
    SYSTEMD_RUN_DIR="$case_dir/no-systemd" \
    "${uopm_root_runner[@]}" "$uopm_root_script" "$@" 2>"$err_file"
}

uopm_want_warn="Warning: Shared login settings are still installed without a valid owner record at $uopm_owner_file. Uninstall would stop before making changes."
uopm_want_err="Error: Shared login settings are still installed without a valid owner record at $uopm_owner_file."
uopm_want_note="Machine login owner: unassigned."
uopm_want_guidance="sudo $uopm_cmd_install --set-owner <user>."
uopm_report=""

for uopm_case in keyring-gnome keyring-gnome-legacy keyring-kwallet gnome-marker symlink-login; do
  uopm_case_dir="$uopm_dir/$uopm_case"
  uopm_setup_case "$uopm_case_dir"
  case "$uopm_case" in
    keyring-gnome)
      printf '%s\n' \
        'auth       optional   pam_gnome_keyring.so' \
        'session    optional   pam_gnome_keyring.so auto_start' >>"$uopm_case_dir/shared/login"
      ;;
    keyring-gnome-legacy)
      printf '%s\n' 'auth       optional   pam_gnome_keyring.so auto_start' >>"$uopm_case_dir/shared/login"
      ;;
    keyring-kwallet)
      printf '%s\n' \
        'auth       optional   pam_kwallet5.so' \
        'session    optional   pam_kwallet5.so force_run' >>"$uopm_case_dir/shared/login"
      ;;
    gnome-marker)
      printf '%s\n' '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' \
        >>"$uopm_case_dir/shared/login"
      ;;
    symlink-login)
      mv -- "$uopm_case_dir/shared/login" "$uopm_case_dir/shared/login-target"
      printf '%s\n' 'auth       optional   pam_gnome_keyring.so' >>"$uopm_case_dir/shared/login-target"
      ln -s "$uopm_case_dir/shared/login-target" "$uopm_case_dir/shared/login"
      ;;
  esac

  uopm_tracked_files=(
    "$uopm_case_dir/home/.bash_profile"
    "$uopm_case_dir/home/.zprofile"
    "$uopm_case_dir/home/.local/state/lightxdm/install-choices"
    "$uopm_case_dir/shared/login"
  )
  uopm_before="$(sha256sum -- "${uopm_tracked_files[@]}")"

  : >"$STUB_LOG"
  set +e
  uopm_dry_out="$(uopm_run_root "$uopm_case_dir" "$uopm_owner_file" "$uopm_case_dir/home" "$uopm_case_dir/dry.err" --dry-run)"
  uopm_dry_rc=$?
  uopm_json_out="$(uopm_run_root "$uopm_case_dir" "$uopm_owner_file" "$uopm_case_dir/home" "$uopm_case_dir/json.err" --dry-run --json)"
  uopm_json_rc=$?
  uopm_live_out="$(uopm_run_root "$uopm_case_dir" "$uopm_owner_file" "$uopm_case_dir/home" "$uopm_case_dir/live.err")"
  uopm_live_rc=$?
  set -e
  uopm_dry_err="$(cat -- "$uopm_case_dir/dry.err")"
  uopm_live_err="$(cat -- "$uopm_case_dir/live.err")"

  if [[ $uopm_dry_rc -ne 0 ]] ||
    [[ "$uopm_dry_err" != *"$uopm_want_warn"* ]] ||
    [[ "$uopm_dry_out" != *"$uopm_want_note"* || "$uopm_dry_out" != *"$uopm_want_guidance"* ||
      "$uopm_dry_out" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uopm_dry_out" == *"Would remove"* || "$uopm_dry_out" == *"Skipping shared rollback"* ||
      "$uopm_dry_out" == *".bash_profile"* || "$uopm_dry_out" == *".zprofile"* ||
      "$uopm_dry_out" == *"install-choices"* ]]; then
    uopm_report+=" [$uopm_case-dry: rc=$uopm_dry_rc err=$uopm_dry_err out=$uopm_dry_out]"
  fi

  if [[ $uopm_json_rc -ne 0 || -s "$uopm_case_dir/json.err" ]] ||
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
assert want_note in note and want_guidance in note and "Then run the uninstall again from the owner\x27s account." in note, note
assert "Skipping shared rollback" not in note, note
' "$uopm_json_out" "$uopm_case_dir/home" "$uopm_want_warn" "$uopm_want_note" "$uopm_want_guidance"; }; then
    uopm_report+=" [$uopm_case-json: rc=$uopm_json_rc err=$(cat -- "$uopm_case_dir/json.err") out=$uopm_json_out]"
  fi

  if [[ $uopm_live_rc -eq 0 ]] ||
    [[ "$uopm_live_err" != *"$uopm_want_err"* || "$uopm_live_err" != *"$uopm_want_note"* ||
      "$uopm_live_err" != *"$uopm_want_guidance"* ||
      "$uopm_live_err" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uopm_live_out" == *"Home uninstall complete."* || "$uopm_live_out" == *"Removing"* ]] ||
    [[ "$(sha256sum -- "${uopm_tracked_files[@]}" 2>/dev/null)" != "$uopm_before" ]] ||
    [[ -s "$STUB_LOG" ]]; then
    uopm_report+=" [$uopm_case-live: rc=$uopm_live_rc err=$uopm_live_err out=$uopm_live_out log=$(cat -- "$STUB_LOG")]"
  fi

  if [[ "$uopm_case" == keyring-gnome ]]; then
    set +e
    uopm_ko_out="$(uopm_run_root "$uopm_case_dir" "$uopm_owner_file" "" "$uopm_case_dir/ko.err" --keyring-only)"
    uopm_ko_rc=$?
    set -e
    uopm_ko_err="$(cat -- "$uopm_case_dir/ko.err")"
    if [[ $uopm_ko_rc -eq 0 ]] ||
      [[ "$uopm_ko_err" != *"$uopm_want_err"* || "$uopm_ko_err" != *"$uopm_want_note"* ||
        "$uopm_ko_err" != *"$uopm_want_guidance"* ||
        "$uopm_ko_err" != *"Then run the uninstall again from the owner's account."* ]] ||
      [[ "$(sha256sum -- "${uopm_tracked_files[@]}" 2>/dev/null)" != "$uopm_before" ]]; then
      uopm_report+=" [keyring-gnome-ko-live: rc=$uopm_ko_rc err=$uopm_ko_err out=$uopm_ko_out]"
    fi
  fi
done

# Failed PAM probe: targeted grep status 2 on a present regular LOGIN_FILE must stop live root
# uninstall and report PAM needs-review in prose/JSON previews without falling through to Polkit
# or cleaning up home files.
uopm_fail_bin="$uopm_dir/fail_bin"
mkdir -p "$uopm_fail_bin"
uopm_real_grep="$(command -v grep)"
cat >"$uopm_fail_bin/grep" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ -n "\${UOPM_FAIL_LOGIN:-}" && "\$arg" == "\$UOPM_FAIL_LOGIN" ]]; then
    echo "grep: simulated PAM probe failure" >&2
    exit 2
  fi
done
exec "$uopm_real_grep" "\$@"
EOF
cat >"$uopm_fail_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called" >&2
exit 99
EOF
cat >"$uopm_fail_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && "${2:-}" == "${UOPM_OWNER_UID:-1000}" && -n "${TARGET_HOME:-}" ]]; then
  printf 'testuser:x:%s:1001::%s:/bin/bash\n' "$2" "$TARGET_HOME"
  exit 0
fi
exit 2
EOF
cat >"$uopm_fail_bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -u) echo "${UOPM_OWNER_UID:-1000}" ;;
  -un) echo testuser ;;
  -gn) echo users ;;
  -nG) echo "users wheel" ;;
  *) echo "${UOPM_OWNER_UID:-1000}" ;;
esac
EOF
chmod +x "$uopm_fail_bin/grep" "$uopm_fail_bin/sudo" "$uopm_fail_bin/getent" "$uopm_fail_bin/id"

for uopm_fail_kind in grep-fail-clean grep-fail-symlink grep-fail-with-polkit; do
  uopm_fail_dir="$uopm_dir/$uopm_fail_kind"
  uopm_setup_case "$uopm_fail_dir"
  uopm_fail_tracked=(
    "$uopm_fail_dir/home/.bash_profile"
    "$uopm_fail_dir/home/.zprofile"
    "$uopm_fail_dir/home/.local/state/lightxdm/install-choices"
    "$uopm_fail_dir/shared/login"
  )
  case "$uopm_fail_kind" in
    grep-fail-symlink)
      mv -- "$uopm_fail_dir/shared/login" "$uopm_fail_dir/shared/login-target"
      ln -s "$uopm_fail_dir/shared/login-target" "$uopm_fail_dir/shared/login"
      ;;
    grep-fail-with-polkit)
      cp -- "$POLKIT_RULE_SRC" "$uopm_fail_dir/shared/49-nopasswd.rules"
      uopm_fail_tracked+=("$uopm_fail_dir/shared/49-nopasswd.rules")
      ;;
  esac
  uopm_fail_before="$(sha256sum -- "${uopm_fail_tracked[@]}")"
  uopm_fail_issue="Cannot check $uopm_fail_dir/shared/login for lightXDM PAM lines to verify whether shared login settings are installed without a valid owner record at $uopm_owner_file. Review $uopm_fail_dir/shared/login before uninstalling."
  uopm_fail_warn="Warning: $uopm_fail_issue Uninstall would stop before making changes."
  uopm_fail_err_expect="Error: $uopm_fail_issue"

  : >"$STUB_LOG"
  set +e
  uopm_fail_dry="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
    uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "$uopm_fail_dir/home" "$uopm_fail_dir/dry.err" --dry-run)"
  uopm_fail_dry_rc=$?
  uopm_fail_json="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
    uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "$uopm_fail_dir/home" "$uopm_fail_dir/json.err" --dry-run --json)"
  uopm_fail_json_rc=$?
  uopm_fail_live="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
    uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "$uopm_fail_dir/home" "$uopm_fail_dir/live.err")"
  uopm_fail_live_rc=$?
  set -e
  uopm_fail_dry_err="$(cat -- "$uopm_fail_dir/dry.err")"
  uopm_fail_live_err="$(cat -- "$uopm_fail_dir/live.err")"

  if [[ $uopm_fail_dry_rc -ne 0 ]] ||
    [[ "$uopm_fail_dry_err" != *"$uopm_fail_warn"* || "$uopm_fail_dry_err" == *"Polkit"* ]] ||
    [[ "$uopm_fail_dry" != *"$uopm_want_note"* ]] ||
    [[ "$uopm_fail_dry" == *"Would remove"* || "$uopm_fail_dry" == *"Would release"* ||
      "$uopm_fail_dry" == *"Skipping shared rollback"* ||
      "$uopm_fail_dry" == *".bash_profile"* || "$uopm_fail_dry" == *".zprofile"* ||
      "$uopm_fail_dry" == *"install-choices"* ]]; then
    uopm_report+=" [$uopm_fail_kind-dry: rc=$uopm_fail_dry_rc err=$uopm_fail_dry_err out=$uopm_fail_dry]"
  fi

  if [[ $uopm_fail_json_rc -ne 0 || -s "$uopm_fail_dir/json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, want_warn, want_note = sys.argv[2], sys.argv[3], sys.argv[4]
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is False, d
assert d["machine_owner_uid"] is None and d["needs_root"] is False, d
pam = d["pam"]
assert pam["status"] == "needs-review" and pam["keep_backup"] is False, pam
assert pam["gnome_lines_to_remove"] == 0 and pam["lightxdm_lines_to_remove"] == 0 and pam["residual_keyring_warning"] is False, pam
assert d["polkit"]["status"] == "kept" and d["polkit"]["edited_backup"] is None, d["polkit"]
for key in ("gnome_session_type", "pam_keyring_state", "pam_login_base_state", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
sf = d["state_files"]
assert sf["dir"] == f"{home}/.local/state/lightxdm", sf
assert sf["status"] == "kept" and sf["remove_dir_if_empty"] is False and sf["files"] == [], sf
assert d["actions"] == [], d["actions"]
assert d["warnings"] == [want_warn], d["warnings"]
assert len(d["notes"]) == 1 and want_note in d["notes"][0] and "Skipping shared rollback" not in d["notes"][0], d["notes"]
' "$uopm_fail_json" "$uopm_fail_dir/home" "$uopm_fail_warn" "$uopm_want_note"; }; then
    uopm_report+=" [$uopm_fail_kind-json: rc=$uopm_fail_json_rc err=$(cat -- "$uopm_fail_dir/json.err") out=$uopm_fail_json]"
  fi

  if [[ $uopm_fail_live_rc -eq 0 ]] ||
    [[ "$uopm_fail_live_err" != *"$uopm_fail_err_expect"* || "$uopm_fail_live_err" != *"$uopm_want_note"* ||
      "$uopm_fail_live_err" == *"Polkit"* || "$uopm_fail_live_err" == *"Skipping shared rollback"* ]] ||
    [[ "$uopm_fail_live" == *"Home uninstall complete."* || "$uopm_fail_live" == *"Removing"* ||
      "$uopm_fail_live" == *"Uninstall complete."* ]] ||
    [[ "$(sha256sum -- "${uopm_fail_tracked[@]}" 2>/dev/null)" != "$uopm_fail_before" ]] ||
    [[ -s "$STUB_LOG" ]]; then
    uopm_report+=" [$uopm_fail_kind-live: rc=$uopm_fail_live_rc err=$uopm_fail_live_err out=$uopm_fail_live log=$(cat -- "$STUB_LOG")]"
  fi

  if [[ "$uopm_fail_kind" == grep-fail-clean ]]; then
    set +e
    uopm_fail_ko_json="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
      uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "" "$uopm_fail_dir/ko.json.err" --keyring-only --dry-run --json)"
    uopm_fail_ko_json_rc=$?
    uopm_fail_ko_live="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
      uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "" "$uopm_fail_dir/ko.live.err" --keyring-only)"
    uopm_fail_ko_live_rc=$?
    set -e
    uopm_fail_ko_live_err="$(cat -- "$uopm_fail_dir/ko.live.err")"
    if [[ $uopm_fail_ko_json_rc -ne 0 || -s "$uopm_fail_dir/ko.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_warn = sys.argv[2]
assert d["keyring_only"] is True and d["pam"]["status"] == "needs-review" and d["polkit"]["status"] == "kept", d
assert d["state_files"]["status"] == "kept-keyring-only" and d["actions"] == [], d
assert d["warnings"] == [want_warn], d["warnings"]
' "$uopm_fail_ko_json" "$uopm_fail_warn"; }; then
      uopm_report+=" [grep-fail-clean-ko-json: rc=$uopm_fail_ko_json_rc err=$(cat -- "$uopm_fail_dir/ko.json.err") out=$uopm_fail_ko_json]"
    fi
    if [[ $uopm_fail_ko_live_rc -eq 0 ]] ||
      [[ "$uopm_fail_ko_live_err" != *"$uopm_fail_err_expect"* || "$uopm_fail_ko_live_err" != *"$uopm_want_note"* ]] ||
      [[ "$(sha256sum -- "${uopm_fail_tracked[@]}" 2>/dev/null)" != "$uopm_fail_before" ]]; then
      uopm_report+=" [grep-fail-clean-ko-live: rc=$uopm_fail_ko_live_rc err=$uopm_fail_ko_live_err out=$uopm_fail_ko_live]"
    fi
  fi
done

# Unreadable regular LOGIN_FILE must also fail closed as an inconclusive PAM probe (status 2, reason=pam).
if [[ $EUID -ne 0 ]]; then
  uopm_unr_dir="$uopm_dir/unreadable_login"
  uopm_setup_case "$uopm_unr_dir"
  chmod 000 -- "$uopm_unr_dir/shared/login"
  set +e
  uopm_unr_res="$(
    bash -e -s "$REPO_ROOT" "$uopm_unr_dir" <<'EOF'
source "$1/uninstall.sh"
LOGIN_FILE="$2/shared/login"
OVERRIDE_DIR="$2/shared/getty.d"
POLKIT_RULE="$2/shared/49-nopasswd.rules"
unowned_probe_reason=""
rc=0
shared_login_state_present "$2/shared/pam-keyring" "$2/shared/pam-login-base" "$2/shared/gnome-session-type.conf" "$2/shared/dm-state" || rc=$?
printf '%s:%s\n' "$rc" "$unowned_probe_reason"
EOF
  )"
  uopm_unr_rc=$?
  set -e
  chmod 600 -- "$uopm_unr_dir/shared/login"
  if [[ $uopm_unr_rc -ne 0 || "$uopm_unr_res" != "2:pam" ]]; then
    uopm_report+=" [unreadable-login: rc=$uopm_unr_rc res=$uopm_unr_res]"
  fi
fi

# Controls: stock login file and foreign-only PAM lines still allow unowned home cleanup.
for uopm_ctrl in stock foreign-pam; do
  uopm_ctrl_dir="$uopm_dir/ctrl_$uopm_ctrl"
  uopm_setup_case "$uopm_ctrl_dir"
  if [[ "$uopm_ctrl" == foreign-pam ]]; then
    printf '%s\n' \
      '# auth       optional   pam_gnome_keyring.so' \
      'auth optional pam_gnome_keyring.so' \
      'auth       optional   pam_gnome_keyring.so use_first_pass' \
      '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this) custom' \
      >>"$uopm_ctrl_dir/shared/login"
  fi
  uopm_ctrl_login_before="$(sha256sum -- "$uopm_ctrl_dir/shared/login")"

  : >"$STUB_LOG"
  set +e
  uopm_ctrl_dry="$(uopm_run_root "$uopm_ctrl_dir" "$uopm_owner_file" "$uopm_ctrl_dir/home" "$uopm_ctrl_dir/dry.err" --dry-run)"
  uopm_ctrl_dry_rc=$?
  uopm_ctrl_json="$(uopm_run_root "$uopm_ctrl_dir" "$uopm_owner_file" "$uopm_ctrl_dir/home" "$uopm_ctrl_dir/json.err" --dry-run --json)"
  uopm_ctrl_json_rc=$?
  uopm_ctrl_live="$(uopm_run_root "$uopm_ctrl_dir" "$uopm_owner_file" "$uopm_ctrl_dir/home" "$uopm_ctrl_dir/live.err")"
  uopm_ctrl_live_rc=$?
  set -e
  uopm_ctrl_live_err="$(cat -- "$uopm_ctrl_dir/live.err")"

  if [[ $uopm_ctrl_dry_rc -ne 0 || -s "$uopm_ctrl_dir/dry.err" ]] ||
    [[ "$uopm_ctrl_dry" != *"Skipping shared rollback"* ]] ||
    [[ "$uopm_ctrl_dry" != *"Would remove $uopm_ctrl_dir/home/.bash_profile."* ]] ||
    [[ "$uopm_ctrl_dry" != *"Would remove $uopm_ctrl_dir/home/.local/state/lightxdm/install-choices."* ]]; then
    uopm_report+=" [ctrl-$uopm_ctrl-dry: rc=$uopm_ctrl_dry_rc err=$(cat -- "$uopm_ctrl_dir/dry.err") out=$uopm_ctrl_dry]"
  fi

  if [[ $uopm_ctrl_json_rc -ne 0 || -s "$uopm_ctrl_dir/json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove" and d["state_files"]["remove_dir_if_empty"] is True, d["state_files"]
' "$uopm_ctrl_json" "$uopm_ctrl_dir/home"; }; then
    uopm_report+=" [ctrl-$uopm_ctrl-json: rc=$uopm_ctrl_json_rc err=$(cat -- "$uopm_ctrl_dir/json.err") out=$uopm_ctrl_json]"
  fi

  if [[ $uopm_ctrl_live_rc -ne 0 || -s "$STUB_LOG" ]] ||
    [[ "$uopm_ctrl_live_err" != *"Skipping shared rollback"* || "$uopm_ctrl_live_err" == *"Shared login settings are still installed"* ]] ||
    [[ "$uopm_ctrl_live" != *"Home uninstall complete."* ]] ||
    [[ -e "$uopm_ctrl_dir/home/.bash_profile" || -e "$uopm_ctrl_dir/home/.local/state/lightxdm/install-choices" ]] ||
    [[ ! -f "$uopm_ctrl_dir/home/.zprofile" ]] ||
    grep -Fq "lightXDM TTY1 auto-start" "$uopm_ctrl_dir/home/.zprofile" ||
    ! grep -Fq "# user zsh config" "$uopm_ctrl_dir/home/.zprofile" ||
    [[ "$(sha256sum -- "$uopm_ctrl_dir/shared/login" 2>/dev/null)" != "$uopm_ctrl_login_before" ]]; then
    uopm_report+=" [ctrl-$uopm_ctrl-live: rc=$uopm_ctrl_live_rc err=$uopm_ctrl_live_err out=$uopm_ctrl_live log=$(cat -- "$STUB_LOG")]"
  fi
done

# Control: owned machine with managed keyring lines and no backup completes uninstall as before.
uopm_owned_dir="$uopm_dir/ctrl_owned"
uopm_setup_case "$uopm_owned_dir"
mkdir -p "$uopm_owned_dir/owner"
chmod 755 -- "$uopm_owned_dir/owner"
uopm_owned_file="$uopm_owned_dir/owner/owner-uid"
printf '%s\n' "$uopm_owner_uid" >"$uopm_owned_file"
chmod 644 -- "$uopm_owned_file"
printf '%s\n' \
  'auth       optional   pam_gnome_keyring.so' \
  'session    optional   pam_gnome_keyring.so auto_start' >>"$uopm_owned_dir/shared/login"
uopm_owned_login_before="$(sha256sum -- "$uopm_owned_dir/shared/login")"

: >"$STUB_LOG"
set +e
uopm_owned_live="$(uopm_run_root "$uopm_owned_dir" "$uopm_owned_file" "$uopm_owned_dir/home" "$uopm_owned_dir/live.err")"
uopm_owned_live_rc=$?
set -e
uopm_owned_live_err="$(cat -- "$uopm_owned_dir/live.err")"
if [[ $uopm_owned_live_rc -ne 0 || -s "$STUB_LOG" ]] ||
  [[ "$uopm_owned_live_err" == *"Shared login settings are still installed"* ]] ||
  [[ "$uopm_owned_live" != *"No $uopm_owned_dir/shared/login.lightxdm.bak found; skipping PAM restore."* ]] ||
  [[ "$uopm_owned_live" != *"Uninstall complete."* ]] ||
  [[ -e "$uopm_owned_file" || -e "$uopm_owned_dir/home/.bash_profile" ||
    -e "$uopm_owned_dir/home/.local/state/lightxdm/install-choices" ]] ||
  [[ ! -f "$uopm_owned_dir/home/.zprofile" ]] ||
  grep -Fq "lightXDM TTY1 auto-start" "$uopm_owned_dir/home/.zprofile" ||
  ! grep -Fq "# user zsh config" "$uopm_owned_dir/home/.zprofile" ||
  [[ "$(sha256sum -- "$uopm_owned_dir/shared/login" 2>/dev/null)" != "$uopm_owned_login_before" ]]; then
  uopm_report+=" [ctrl-owned-live: rc=$uopm_owned_live_rc err=$uopm_owned_live_err out=$uopm_owned_live log=$(cat -- "$STUB_LOG")]"
fi

if [[ -z "$uopm_report" ]]; then
  pass "unowned root uninstall blocks on managed PAM lines or failed PAM probes while stock, foreign-only and owned logins proceed"
else
  fail "unowned root uninstall managed PAM line detection:$uopm_report"
fi

# Case 66a: write_dry_home_state / read_dry_home_state require a complete trailing complete\0true\0 record.
dry_home_state_stream_case() (
  local stream_file="$TMP_DIR/dry_home_state.stream"
  bash -e -s "$REPO_ROOT" "$stream_file" <<'EOF'
source "$1/uninstall.sh"
stream="$2"

# 1. Full write_dry_home_state round-trip ends with complete\0true\0 and sets dry_home_state_complete=1.
DRY_NEEDS_ROOT=true
DRY_STATE_DIR="/tmp/state-test"
DRY_STATE_DIR_STATUS="remove"
DRY_STATE_DIR_REMOVE=true
DRY_ACTIONS=("Would remove a." "Would remove b.")
DRY_WARNINGS=("Warn one")
DRY_NOTES=("Note one")
DRY_DOTFILE_JSON=('{"dotfile": ".bash_profile"}')
DRY_SHELL_HOOK_JSON=('{"path": "/tmp/.zprofile"}')
DRY_STATE_FILE_JSON=('{"file": "install-choices"}')
write_dry_home_state >"$stream"

DRY_NEEDS_ROOT=false
DRY_STATE_DIR=""
DRY_STATE_DIR_STATUS="absent"
DRY_STATE_DIR_REMOVE=false
DRY_ACTIONS=()
DRY_WARNINGS=()
DRY_NOTES=()
DRY_DOTFILE_JSON=()
DRY_SHELL_HOOK_JSON=()
DRY_STATE_FILE_JSON=()
dry_home_state_complete=0
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 1 || "$DRY_NEEDS_ROOT" != true ||
  "$DRY_STATE_DIR" != "/tmp/state-test" || "$DRY_STATE_DIR_STATUS" != remove ||
  "$DRY_STATE_DIR_REMOVE" != true || ${#DRY_ACTIONS[@]} -ne 2 ||
  "${DRY_ACTIONS[0]}" != "Would remove a." || "${DRY_ACTIONS[1]}" != "Would remove b." ||
  "${DRY_WARNINGS[*]}" != "Warn one" || "${DRY_NOTES[*]}" != "Note one" ||
  "${DRY_DOTFILE_JSON[0]}" != '{"dotfile": ".bash_profile"}' ||
  "${DRY_SHELL_HOOK_JSON[0]}" != '{"path": "/tmp/.zprofile"}' ||
  "${DRY_STATE_FILE_JSON[0]}" != '{"file": "install-choices"}' ]]; then
  echo "round-trip mismatch (complete=$dry_home_state_complete)" >&2
  exit 1
fi

# 2. Partial valid records without trailing complete\0true\0 leave dry_home_state_complete=0.
DRY_ACTIONS=()
dry_home_state_complete=1
printf 'state_dir\0/tmp/s\0action\0Would remove a.\0' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 || ${#DRY_ACTIONS[@]} -ne 1 || "${DRY_ACTIONS[0]}" != "Would remove a." ]]; then
  echo "missing complete record: complete=$dry_home_state_complete actions=${#DRY_ACTIONS[@]}" >&2
  exit 1
fi

# 3. Truncated complete value (no NUL), missing value after complete\0, and complete\0false\0 stay incomplete.
dry_home_state_complete=1
printf 'state_dir\0/tmp/s\0complete\0tru' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 ]]; then
  echo "truncated complete value: complete=$dry_home_state_complete" >&2
  exit 1
fi

dry_home_state_complete=1
printf 'state_dir\0/tmp/s\0complete\0' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 ]]; then
  echo "missing complete value: complete=$dry_home_state_complete" >&2
  exit 1
fi

dry_home_state_complete=1
printf 'state_dir\0/tmp/s\0complete\0false\0' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 ]]; then
  echo "complete=false: complete=$dry_home_state_complete" >&2
  exit 1
fi

# 4. An unterminated trailing value is ignored and leaves the stream incomplete.
DRY_ACTIONS=()
dry_home_state_complete=1
printf 'action\0kept-ok\0action\0unterminated' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 || ${#DRY_ACTIONS[@]} -ne 1 || "${DRY_ACTIONS[0]}" != "kept-ok" ]]; then
  echo "unterminated value: complete=$dry_home_state_complete actions=(${DRY_ACTIONS[*]})" >&2
  exit 1
fi
EOF
)
if output="$(dry_home_state_stream_case 2>&1)"; then
  pass "read_dry_home_state accepts complete write_dry_home_state streams and marks partial/truncated streams incomplete"
else
  fail "write_dry_home_state / read_dry_home_state partial stream handling (output=$output)"
fi

# Case 66b: Under root (unshare -r), a zero-exit target-home preview helper that writes a partial
# fd-3 state stream without trailing complete\0true\0 still emits the target-home warning and
# withholds machine login ownership release in both --dry-run and --dry-run --json.
if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "root uninstall --dry-run warns and withholds ownership release on partial fd-3 state stream (unshare -r unavailable)"
else
  pfd_dir="$TMP_DIR/root_preview_partial_fd3"
  rm -rf -- "$pfd_dir"
  mkdir -p "$pfd_dir/home/.local/state/lightxdm" "$pfd_dir/owner" "$pfd_dir/shared/getty.d" "$pfd_dir/bin"
  chmod 755 -- "$pfd_dir/owner"
  pfd_owner_file="$pfd_dir/owner/owner-uid"
  printf '1000\n' >"$pfd_owner_file"
  chmod 644 -- "$pfd_owner_file"

  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$pfd_dir/home/.bash_profile"
  printf '# original bash_profile\n' >"$pfd_dir/home/.bash_profile.lightxdm.bak"
  printf 'de=i3\nno_packages=1\n' >"$pfd_dir/home/.local/state/lightxdm/install-choices"

  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$pfd_dir/shared/login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
    'auth       optional   pam_gnome_keyring.so' \
    'session    include      system-local-login' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$pfd_dir/shared/login"
  printf 'gnome\n' >"$pfd_dir/shared/pam-keyring"
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$pfd_dir/shared/getty.d/lightxdm-autologin.conf"
  cp -- "$POLKIT_RULE_SRC" "$pfd_dir/shared/49-nopasswd.rules"

  pfd_tracked_files=(
    "$pfd_owner_file"
    "$pfd_dir/home/.bash_profile"
    "$pfd_dir/home/.bash_profile.lightxdm.bak"
    "$pfd_dir/home/.local/state/lightxdm/install-choices"
    "$pfd_dir/shared/login"
    "$pfd_dir/shared/login.lightxdm.bak"
    "$pfd_dir/shared/pam-keyring"
    "$pfd_dir/shared/getty.d/lightxdm-autologin.conf"
    "$pfd_dir/shared/49-nopasswd.rules"
  )
  pfd_before="$(sha256sum -- "${pfd_tracked_files[@]}")"

  cat >"$pfd_dir/bin/setpriv" <<'EOF'
#!/usr/bin/env bash
case "${PFD_MODE:-}" in
  partial-records)
    printf 'state_dir\0/home/partial/.local/state/lightxdm\0state_dir_status\0remove\0state_dir_remove\0true\0action\0Would remove /home/partial/.bash_profile.\0dotfile_json\0{"dotfile": ".bash_profile", "path": "/home/partial/.bash_profile", "action": "remove"}\0' >&3
    exit 0
    ;;
  truncated-complete)
    printf 'state_dir\0/home/partial/.local/state/lightxdm\0action\0Would remove /home/partial/.bash_profile.\0complete\0tru' >&3
    exit 0
    ;;
  complete-false)
    printf 'state_dir\0/home/partial/.local/state/lightxdm\0action\0Would remove /home/partial/.bash_profile.\0complete\0false\0' >&3
    exit 0
    ;;
  truncated-value)
    printf 'state_dir\0/home/partial/.local/state/lightxdm\0action\0Would remove /home/partial/.bash_profile.\0dotfile_json\0{"dotfile": ".xinitrc"' >&3
    exit 0
    ;;
  complete-true)
    printf 'needs_root\0false\0state_dir\0/home/partial/.local/state/lightxdm\0state_dir_status\0remove\0state_dir_remove\0true\0action\0Would remove /home/partial/.bash_profile.\0dotfile_json\0{"dotfile": ".bash_profile", "path": "/home/partial/.bash_profile", "action": "remove"}\0complete\0true\0' >&3
    exit 0
    ;;
  *)
    exit 99
    ;;
esac
EOF
  chmod +x "$pfd_dir/bin/setpriv"

  pfd_runner=(unshare -r bash)
  [[ $EUID -ne 0 ]] || pfd_runner=(bash)

  pfd_run() {
    local mode="$1" err_file="$2"
    shift 2
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
      HOME="$pfd_dir/home" TARGET_HOME="$pfd_dir/home" \
      MACHINE_OWNER_FILE="$pfd_owner_file" \
      PATH="$pfd_dir/bin:$STUB_BIN:$PATH" \
      PFD_MODE="$mode" \
      LOGIN_FILE="$pfd_dir/shared/login" \
      GNOME_SESSION_TYPE_DEST="$pfd_dir/shared/missing-gnome" \
      PAM_KEYRING_STATE="$pfd_dir/shared/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$pfd_dir/shared/missing-base" \
      DM_STATE_FILE="$pfd_dir/shared/missing-dm" \
      DISPLAY_MANAGER_LINK="$pfd_dir/shared/no-link" \
      OVERRIDE_DIR="$pfd_dir/shared/getty.d" \
      POLKIT_RULE="$pfd_dir/shared/49-nopasswd.rules" \
      "${pfd_runner[@]}" "$REPO_ROOT/uninstall.sh" "$@" 2>"$err_file"
  }

  pfd_report=""
  pfd_want_warn="Warning: Could not preview the target home as UID 1000."
  for pfd_mode in partial-records truncated-complete complete-false truncated-value; do
    set +e
    pfd_dry_out="$(pfd_run "$pfd_mode" "$pfd_dir/${pfd_mode}.dry.err" --dry-run)"
    pfd_dry_rc=$?
    pfd_json_out="$(pfd_run "$pfd_mode" "$pfd_dir/${pfd_mode}.json.err" --dry-run --json)"
    pfd_json_rc=$?
    set -e
    pfd_dry_err="$(cat -- "$pfd_dir/${pfd_mode}.dry.err")"

    if [[ $pfd_dry_rc -ne 0 || "$pfd_dry_err" != *"$pfd_want_warn"* ||
      "$pfd_dry_out" != *"Would restore $pfd_dir/shared/login from backup"* ||
      "$pfd_dry_out" == *"Would release machine login ownership"* ]] ||
      [[ "$(sha256sum -- "${pfd_tracked_files[@]}" 2>/dev/null)" != "$pfd_before" ]]; then
      pfd_report+=" [$pfd_mode-dry: rc=$pfd_dry_rc err=$pfd_dry_err out=$pfd_dry_out]"
    fi

    if [[ $pfd_json_rc -ne 0 || -s "$pfd_dir/${pfd_mode}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_warn = sys.argv[2]
assert d["mode"] == "uninstall-dry-run", d
assert d["machine_owner_uid"] == 1000, d
assert want_warn in d["warnings"], d["warnings"]
assert any("Would restore" in a and "login" in a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$pfd_json_out" "$pfd_want_warn"; }; then
      pfd_report+=" [$pfd_mode-json: rc=$pfd_json_rc err=$(cat -- "$pfd_dir/${pfd_mode}.json.err") out=$pfd_json_out]"
    fi
  done

  # Control: the same fd-3 stream with trailing complete\0true\0 emits no warning and keeps ownership release.
  set +e
  pfd_ok_dry="$(pfd_run complete-true "$pfd_dir/ok.dry.err" --dry-run)"
  pfd_ok_dry_rc=$?
  pfd_ok_json="$(pfd_run complete-true "$pfd_dir/ok.json.err" --dry-run --json)"
  pfd_ok_json_rc=$?
  set -e
  if [[ $pfd_ok_dry_rc -ne 0 || -s "$pfd_dir/ok.dry.err" ||
    "$pfd_ok_dry" == *"Warning: Could not preview the target home"* ||
    "$pfd_ok_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
    pfd_report+=" [complete-true-dry: rc=$pfd_ok_dry_rc err=$(cat -- "$pfd_dir/ok.dry.err") out=$pfd_ok_dry]"
  fi
  if [[ $pfd_ok_json_rc -ne 0 || -s "$pfd_dir/ok.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["warnings"] == [], d["warnings"]
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
assert any(a == "Would remove /home/partial/.bash_profile." for a in d["actions"]), d["actions"]
assert d["dotfiles"] == [{"dotfile": ".bash_profile", "path": "/home/partial/.bash_profile", "action": "remove"}], d["dotfiles"]
' "$pfd_ok_json"; }; then
    pfd_report+=" [complete-true-json: rc=$pfd_ok_json_rc err=$(cat -- "$pfd_dir/ok.json.err") out=$pfd_ok_json]"
  fi

  if [[ -z "$pfd_report" ]]; then
    pass "root uninstall --dry-run warns and withholds ownership release on partial/truncated fd-3 state streams without trailing complete=true"
  else
    fail "root uninstall --dry-run partial fd-3 state stream handling:$pfd_report"
  fi
fi

# --- Exclusive modes and standalone pairings refuse --session-journal without sudo or home writes ---
session_journal_exclusive_refusal_case() (
  local root="$TMP_DIR/session_journal_excl"
  local home="$root/home"
  local state="$root/state"
  local etc="$root/etc"
  local bin="$root/bin"
  local sudo_log="$root/sudo.log"
  local journal_file="$home/.config/lightxdm/session-journal"
  local row="" combo="" expected="" rc=0 out=""

  rm -rf -- "$root"
  mkdir -p "$home" "$state" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" "$bin"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SJX_SUDO_LOG:?}"
exit 99
EOF
  cat >"$bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >>"${SJX_SUDO_LOG:?}"
exit 99
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"${SJX_SUDO_LOG:?}"
exit 99
EOF
  chmod +x "$bin/sudo" "$bin/pacman" "$bin/systemctl"

  for row in \
    "--status --session-journal on|--status cannot be combined" \
    "--list-sessions --session-journal on|--list-sessions cannot be combined" \
    "--shell-snippet zsh --session-journal on|--shell-snippet cannot be combined" \
    "--preflight --session-journal on|--preflight cannot be combined" \
    "--doctor --session-journal on|--doctor cannot be combined" \
    "--update --session-journal on|--update reuses the saved choices" \
    "--recover --session-journal on|--recover takes only" \
    "--fix --session-journal on|--fix takes only" \
    "--check-keyring gnome --session-journal on|--check-keyring cannot be combined" \
    "--verify-session --session-journal on|--verify-session cannot be combined" \
    "--guided --session-journal on|--guided takes only" \
    "--login-mode password --session-journal on|--login-mode takes only" \
    "--dotfile-updates diff --session-journal on|--dotfile-updates takes only" \
    "--pam-only --de i3 --session-journal on|--pam-only changes only $etc/pam.d/login and cannot be combined with --autologin, --password-login, --list-packages, --init-template, --setup-shell, --setup-gpg, --autostart-delay, --crash-window, --session-journal or --install-session." \
    "--init-template --de i3 --session-journal on|--init-template takes only" \
    "--list-packages --de i3 --session-journal on|--list-packages cannot be combined with --session-journal." \
    "--list-packages --session-journal on|Standalone --session-journal takes only" \
    "--set-owner testuser --session-journal on|--set-owner takes only" \
    "--no-packages --session-journal on|Standalone --session-journal takes only" \
    "--setup-shell zsh --session-journal on|Standalone --setup-shell takes only" \
    "--setup-gpg auto --session-journal on|Standalone --setup-gpg takes only" \
    "--autostart-delay 5 --session-journal on|Standalone --autostart-delay takes only" \
    "--json --session-journal on|--json requires" \
    "--status --session-journal off|--status cannot be combined"; do
    combo="${row%%|*}"
    expected="${row#*|}"
    local -a argv=()
    read -r -a argv <<<"$combo"
    : >"$sudo_log"
    rc=0
    out="$(
      env -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
        HOME="$home" \
        USER="testuser" \
        SJX_SUDO_LOG="$sudo_log" \
        XDG_STATE_HOME="$state" \
        MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
        LOGIN_FILE="$etc/pam.d/login" \
        GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
        DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
        DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
        AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
        PATH="$bin:$STUB_BIN:/usr/bin:/bin" \
        bash "$REPO_ROOT/install.sh" "${argv[@]}" 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || -s "$sudo_log" || -e "$journal_file" || -e "$home/.config" || "$out" != *"$expected"* ]]; then
      echo "combo ($combo) failed: rc=$rc expect=[$expected] sudo=$(<"$sudo_log") out=[$out]"
      return 1
    fi
  done
)
if sj_excl_out="$(session_journal_exclusive_refusal_case 2>&1)"; then
  pass "install.sh refuses --session-journal in every exclusive mode and invalid standalone combination without sudo or home writes"
else
  fail "install.sh --session-journal exclusive-mode refusal: $sj_excl_out"
fi
rm -rf "$TMP_DIR/session_journal_excl"

# --- print_shell_snippet refuses when the crash guard cannot be cut from dotfiles/.bash_profile ---
snip_guard_dir="$TMP_DIR/shell_snippet_guard_refusal"
rm -rf -- "$snip_guard_dir"
mkdir -p "$snip_guard_dir/hdr/dotfiles" "$snip_guard_dir/close/dotfiles"
snip_guard_hdr="$snip_guard_dir/hdr/dotfiles/.bash_profile"
snip_guard_close="$snip_guard_dir/close/dotfiles/.bash_profile"
snip_guard_setup_ok=1
if ! awk '{ if ($0 == "_lightxdm_record_attempt() (") { $0 = "_lightxdm_record_attempt_v2() ("; changed++ } print } END { exit (changed == 1 ? 0 : 1) }' \
  "$REPO_ROOT/dotfiles/.bash_profile" >"$snip_guard_hdr" ||
  ! awk '!dropped && $0 == ")" { dropped = 1; next } { print } END { exit (dropped == 1 ? 0 : 1) }' \
    "$REPO_ROOT/dotfiles/.bash_profile" >"$snip_guard_close"; then
  snip_guard_setup_ok=0
  fail "print_shell_snippet crash-guard refusal fixture setup (could not mutate bundled .bash_profile)"
fi
if [[ $snip_guard_setup_ok -eq 1 ]]; then
  for snip_guard_variant in hdr close; do
    snip_guard_tree="$snip_guard_dir/$snip_guard_variant"
    for snip_guard_sh in zsh fish; do
      snip_guard_home="$snip_guard_dir/home_${snip_guard_variant}_${snip_guard_sh}"
      snip_guard_out="$snip_guard_dir/${snip_guard_variant}_${snip_guard_sh}.out"
      snip_guard_err="$snip_guard_dir/${snip_guard_variant}_${snip_guard_sh}.err"
      mkdir -p "$snip_guard_home"
      snip_guard_rc=0
      (
        export HOME="$snip_guard_home"
        unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_RUNTIME_DIR ZDOTDIR
        # shellcheck disable=SC2034  # print_shell_snippet reads SCRIPT_DIR from the sourced installer
        SCRIPT_DIR="$snip_guard_tree"
        print_shell_snippet "$snip_guard_sh"
      ) >"$snip_guard_out" 2>"$snip_guard_err" || snip_guard_rc=$?
      snip_guard_err_text="$(<"$snip_guard_err")"
      snip_guard_home_entries="$(find "$snip_guard_home" -mindepth 1 -print -quit)"
      if [[ $snip_guard_rc -eq 1 && ! -s "$snip_guard_out" &&
        "$snip_guard_err_text" == *"Could not read the TTY1 crash guard from the bundled .bash_profile."* &&
        -z "$snip_guard_home_entries" ]]; then
        pass "print_shell_snippet refuses $snip_guard_sh when bundled .bash_profile crash guard cannot be cut ($snip_guard_variant)"
      else
        fail "print_shell_snippet crash-guard refusal ($snip_guard_variant $snip_guard_sh: rc=$snip_guard_rc, out_bytes=$(wc -c <"$snip_guard_out"), err=$snip_guard_err_text, home=$snip_guard_home_entries)"
      fi
    done
  done
fi
rm -rf -- "$snip_guard_dir"

# --- Shared checked PAM rollback plan: probe/comparison failures stop live uninstall and previews without mutating state ---
pam_rollback_probe_failure_case() (
  local root="$TMP_DIR/pam_probe_failure"
  local runner_script="$REPO_ROOT/uninstall.sh"
  local owner_uid=1000
  local -a runner=()
  local real_grep="" real_sed=""
  local mode="" kind="" case_dir="" bin_dir="" fail_expect=""
  local dry_out="" dry_rc=0 json_out="" json_rc=0 live_out="" live_rc=0
  local ctrl_dir="" leg_dir="" leg_backup="" leg_json="" leg_json_rc=0 leg_live_out="" leg_live_rc=0
  local -a mode_args=()

  rm -rf -- "$root"
  mkdir -p "$root"
  real_grep="$(PATH="/usr/bin:/bin" command -v grep)"
  real_sed="$(PATH="/usr/bin:/bin" command -v sed)"

  if [[ $EUID -eq 0 ]]; then
    runner=(bash)
  elif [[ $can_unshare -eq 1 ]]; then
    runner=(unshare -r bash)
  else
    mkdir -p "$root/fake-root"
    # shellcheck disable=SC2016  # literal bash text matched in sed
    sed -e 's/if \[\[ \$keyring_only -eq 1 || "\$MACHINE_OWNER_UID" == unknown \]\] || machine_owner_matches "\$EUID"; then/if false; then/' \
      -e 's/if \[\[ \$EUID -ne 0 \]\]; then/if false; then/' \
      "$REPO_ROOT/uninstall.sh" >"$root/fake-root/uninstall.sh"
    ln -s "$REPO_ROOT/lib" "$root/fake-root/lib"
    ln -s "$REPO_ROOT/dotfiles" "$root/fake-root/dotfiles"
    ln -s "$REPO_ROOT/enable-autologin.sh" "$root/fake-root/enable-autologin.sh"
    runner=(bash)
    runner_script="$root/fake-root/uninstall.sh"
    owner_uid="$EUID"
  fi

  setup_case() {
    local d="$1" gnome_block=""
    rm -rf -- "$d"
    mkdir -p "$d/owner" "$d/home/.local/state/lightxdm" "$d/getty.d" "$d/bin"
    chmod 755 "$d/owner"
    printf '%s\n' "$owner_uid" >"$d/owner/owner-uid"
    chmod 644 "$d/owner/owner-uid"
    printf '%s\n' \
      '#%PAM-1.0' \
      'auth       include      system-local-login' \
      "$PAM_KWALLET_AUTH" \
      'session    include      system-local-login' >"$d/login.lightxdm.bak"
    gnome_block="$(gnome_session_type_block testuser)"
    printf '%s\n%s\n%s\n' \
      "$(cat -- "$d/login.lightxdm.bak")" \
      "$PAM_KWALLET_SESSION" \
      "${gnome_block%"$GNOME_SESSION_TYPE_DEST"}$d/gnome-session-type.conf" >"$d/login"
    cp -- "$d/login" "$d/login.before"
    cp -- "$d/login.lightxdm.bak" "$d/login.bak.before"
    printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$d/gnome-session-type.conf"
    printf 'kwallet\n' >"$d/pam-keyring"
    printf 'base-ok\n' >"$d/pam-login-base"
    # shellcheck disable=SC2016  # $TERM is literal systemd syntax
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
      >"$d/getty.d/lightxdm-autologin.conf"
    cp -- "$POLKIT_RULE_SRC" "$d/49-nopasswd.rules"
    printf 'sddm.service\n' >"$d/dm-state"
    cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$d/home/.bash_profile"
    printf '# original user bash_profile\n' >"$d/home/.bash_profile.lightxdm.bak"
    cp -- "$d/home/.bash_profile" "$d/bash_profile.before"
    printf 'de=gnome\nno_packages=1\n' >"$d/home/.local/state/lightxdm/install-choices"
    cat >"$d/bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called" >&2
exit 99
EOF
    chmod +x "$d/bin/sudo"
  }

  state_unchanged() {
    local d="$1"
    cmp -s -- "$d/login" "$d/login.before" &&
      grep -Fxq -- "$PAM_KWALLET_AUTH" "$d/login" &&
      cmp -s -- "$d/login.lightxdm.bak" "$d/login.bak.before" &&
      [[ -f "$d/gnome-session-type.conf" && -f "$d/pam-keyring" && "$(<"$d/pam-keyring")" == "kwallet" &&
        -f "$d/pam-login-base" && -f "$d/getty.d/lightxdm-autologin.conf" && -f "$d/49-nopasswd.rules" &&
        -f "$d/dm-state" && "$(<"$d/dm-state")" == "sddm.service" ]] &&
      cmp -s -- "$d/home/.bash_profile" "$d/bash_profile.before" &&
      [[ -f "$d/home/.bash_profile.lightxdm.bak" && -f "$d/home/.local/state/lightxdm/install-choices" &&
        -f "$d/owner/owner-uid" && "$(<"$d/owner/owner-uid")" == "$owner_uid" ]]
  }

  run_case() {
    local d="$1" path_prefix="$2" err_file="$3"
    shift 3
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$d/home" TARGET_HOME="$d/home" \
      PATH="$path_prefix:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$d/owner/owner-uid" \
      LOGIN_FILE="$d/login" \
      GNOME_SESSION_TYPE_DEST="$d/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$d/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$d/pam-login-base" \
      OVERRIDE_DIR="$d/getty.d" \
      POLKIT_RULE="$d/49-nopasswd.rules" \
      DM_STATE_FILE="$d/dm-state" \
      DISPLAY_MANAGER_LINK="$d/no-dm-link" \
      "${runner[@]}" "$runner_script" "$@" 2>"$err_file"
  }

  for kind in backup-grep login-grep sha256sum sed-producer; do
    for mode in full keyring-only; do
      case_dir="$root/${kind}_${mode}"
      setup_case "$case_dir"
      bin_dir="$case_dir/bin"
      mode_args=()
      [[ "$mode" == full ]] || mode_args=(--keyring-only)
      case "$kind" in
        backup-grep)
          cat >"$bin_dir/grep" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login.lightxdm.bak" ]]; then
    exit 2
  fi
done
exec "$real_grep" "\$@"
EOF
          chmod +x "$bin_dir/grep"
          fail_expect="Cannot check $case_dir/login.lightxdm.bak for lightXDM keyring PAM lines"
          ;;
        login-grep)
          cat >"$bin_dir/grep" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login" ]]; then
    exit 2
  fi
done
exec "$real_grep" "\$@"
EOF
          chmod +x "$bin_dir/grep"
          fail_expect="Cannot check $case_dir/login for lightXDM keyring PAM lines"
          ;;
        sha256sum)
          cat >"$bin_dir/sha256sum" <<'EOF'
#!/usr/bin/env bash
exit 2
EOF
          chmod +x "$bin_dir/sha256sum"
          fail_expect="Cannot compare $case_dir/login against $case_dir/login.lightxdm.bak"
          ;;
        sed-producer)
          cat >"$bin_dir/sed" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login" ]]; then
    exit 1
  fi
done
exec "$real_sed" "\$@"
EOF
          chmod +x "$bin_dir/sed"
          fail_expect="Cannot read $case_dir/login to compare against $case_dir/login.lightxdm.bak"
          ;;
      esac

      : >"$STUB_LOG"
      dry_rc=0
      dry_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/dry.err" "${mode_args[@]}" --dry-run)" || dry_rc=$?
      json_rc=0
      json_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/json.err" "${mode_args[@]}" --dry-run --json)" || json_rc=$?
      live_rc=0
      live_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/live.err" "${mode_args[@]}")" || live_rc=$?

      if [[ $dry_rc -ne 0 || "$(<"$case_dir/dry.err")" != *"Warning: $fail_expect"*"Review"* || "$dry_out" == *"Would "* ]]; then
        printf '%s/%s prose preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$mode" "$dry_rc" "$(<"$case_dir/dry.err")" "$dry_out"
        return 1
      fi
      if [[ $json_rc -ne 0 || -s "$case_dir/json.err" ]] ||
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
assert d["state_files"]["files"] == [], d["state_files"]
assert any(expect in w and "Review" in w for w in d["warnings"]), d["warnings"]
kept = "kept-keyring-only" if d["keyring_only"] else "kept"
for key in ("gnome_session_type", "pam_login_base_state", "autologin", "polkit", "display_managers", "state_files"):
    assert d[key]["status"] == kept, (key, d[key])
' "$json_out" "$fail_expect"; then
        printf '%s/%s json preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$mode" "$json_rc" "$(<"$case_dir/json.err")" "$json_out"
        return 1
      fi
      if [[ $live_rc -eq 0 || -s "$STUB_LOG" ]] || ! state_unchanged "$case_dir"; then
        printf '%s/%s live failed: rc=%d log=[%s] err=[%s] out=[%s]\n' "$kind" "$mode" "$live_rc" "$(<"$STUB_LOG")" "$(<"$case_dir/live.err")" "$live_out"
        return 1
      fi
      if [[ "$kind" != sed-producer && "$(<"$case_dir/live.err")" != *"Error: $fail_expect"* ]]; then
        printf '%s/%s live stderr missing diagnostic: err=[%s]\n' "$kind" "$mode" "$(<"$case_dir/live.err")"
        return 1
      fi
    done
  done

  # A --keyring-only preview whose second read of the edited login stream (the residual keyring check) fails
  # stops for review instead of dropping the residual warning.
  case_dir="$root/residual-sed_keyring-only"
  setup_case "$case_dir"
  bin_dir="$case_dir/bin"
  cat >"$bin_dir/sed" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login" ]]; then
    if [[ -e "$case_dir/sed.seen" ]]; then
      exit 1
    fi
    : >"$case_dir/sed.seen"
  fi
done
exec "$real_sed" "\$@"
EOF
  chmod +x "$bin_dir/sed"
  fail_expect="Cannot check $case_dir/login for remaining PAM keyring rules"
  rm -f -- "$case_dir/sed.seen"
  dry_rc=0
  dry_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/dry.err" --keyring-only --dry-run)" || dry_rc=$?
  rm -f -- "$case_dir/sed.seen"
  json_rc=0
  json_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/json.err" --keyring-only --dry-run --json)" || json_rc=$?
  if [[ $dry_rc -ne 0 || "$(<"$case_dir/dry.err")" != *"Warning: $fail_expect"*"Review"* || "$dry_out" == *"Would "* ]] ||
    [[ $json_rc -ne 0 ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "needs-review", d["pam"]
assert any(sys.argv[2] in w for w in d["warnings"]), d["warnings"]
' "$json_out" "$fail_expect" || ! state_unchanged "$case_dir"; then
    printf 'residual-sed/keyring-only preview failed: rc=%d/%d err=[%s] out=[%s] json=[%s]\n' "$dry_rc" "$json_rc" \
      "$(<"$case_dir/dry.err")" "$dry_out" "$json_out"
    return 1
  fi

  # Normal control 1: full uninstall with GNOME + original kwallet auth rule preserves the original rule and finishes cleanly.
  ctrl_dir="$root/ctrl_full"
  setup_case "$ctrl_dir"
  : >"$STUB_LOG"
  live_rc=0
  live_out="$(run_case "$ctrl_dir" "$ctrl_dir/bin" "$ctrl_dir/live.err")" || live_rc=$?
  if [[ $live_rc -ne 0 ]] || ! cmp -s -- "$ctrl_dir/login" "$ctrl_dir/login.bak.before" ||
    ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$ctrl_dir/login" ||
    grep -Fq -- "$PAM_KWALLET_SESSION" "$ctrl_dir/login" ||
    [[ -e "$ctrl_dir/login.lightxdm.bak" || -e "$ctrl_dir/gnome-session-type.conf" ||
      -e "$ctrl_dir/pam-keyring" || -e "$ctrl_dir/pam-login-base" || -e "$ctrl_dir/owner/owner-uid" ]]; then
    printf 'ctrl_full failed: rc=%d err=[%s] out=[%s]\n' "$live_rc" "$(<"$ctrl_dir/live.err")" "$live_out"
    return 1
  fi

  # Normal control 2: --keyring-only with legacy backup missing final newline preserves original rule, restores backup and warns on residual keyring.
  leg_dir="$root/ctrl_legacy_nonl"
  setup_case "$leg_dir"
  rm -f -- "$leg_dir/login.lightxdm.bak"
  leg_backup="$leg_dir/login.lightxde.bak.1751000000"
  printf '%s\n%s\n%s\n%s' \
    '#%PAM-1.0' \
    'auth       include      system-local-login' \
    "$PAM_KWALLET_AUTH" \
    'session    include      system-local-login' >"$leg_backup"
  cp -- "$leg_backup" "$leg_dir/legacy.before"
  printf '%s\n%s\n' "$(cat -- "$leg_backup")" "$PAM_KWALLET_SESSION" >"$leg_dir/login"
  leg_json_rc=0
  leg_json="$(run_case "$leg_dir" "$leg_dir/bin" "$leg_dir/json.err" --keyring-only --dry-run --json)" || leg_json_rc=$?
  if [[ $leg_json_rc -ne 0 || -s "$leg_dir/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "restore-from-backup", d
assert d["pam"]["backup_file"] == sys.argv[2], d
assert d["pam"]["keep_backup"] is False, d
assert d["pam"]["lightxdm_lines_to_remove"] == 1, d
assert d["pam"]["residual_keyring_warning"] is True, d
assert d["pam_keyring_state"]["status"] == "remove", d
' "$leg_json" "$leg_backup"; then
    printf 'ctrl_legacy_nonl preview failed: rc=%d err=[%s] out=[%s]\n' "$leg_json_rc" "$(<"$leg_dir/json.err")" "$leg_json"
    return 1
  fi
  leg_live_rc=0
  leg_live_out="$(run_case "$leg_dir" "$leg_dir/bin" "$leg_dir/live.err" --keyring-only)" || leg_live_rc=$?
  if [[ $leg_live_rc -ne 0 ]] || ! cmp -s -- "$leg_dir/login" "$leg_dir/legacy.before" ||
    [[ -e "$leg_backup" || -e "$leg_dir/pam-keyring" || ! -f "$leg_dir/owner/owner-uid" ]] ||
    [[ "$(<"$leg_dir/live.err")" != *"still configures PAM keyring unlock"* ]]; then
    printf 'ctrl_legacy_nonl live failed: rc=%d err=[%s] out=[%s]\n' "$leg_live_rc" "$(<"$leg_dir/live.err")" "$leg_live_out"
    return 1
  fi
)
if pam_probe_out="$(pam_rollback_probe_failure_case 2>&1)"; then
  pass "uninstall stops live rollback and previews on PAM exact-line probe, producer, and checksum failures while keeping normal rollback"
else
  fail "uninstall PAM probe/comparison failure handling: $pam_probe_out"
fi
rm -rf -- "$TMP_DIR/pam_probe_failure"

# --- Legacy Polkit comparison failure: stop live rollback and previews without losing owner state or breaking normal rules ---
polkit_comparison_failure_case() (
  local root="$TMP_DIR/polkit_cmp_failure"
  local fail_bin="$root/fail_bin" sudo_bin="$root/sudo_bin" unowned_owner_dir="$root/unowned_owner"
  local unowned_owner_file="$unowned_owner_dir/owner-uid"
  local kind="" case_dir="" fail_expect="" marker_path="" polkit_before=""
  local dry_out="" dry_rc=0 json_out="" json_rc=0 live_out="" live_rc=0
  local dir_case="" dir_target="" pam_prec_case="" ko_dir_case="" inacc_case="" inacc_kind=""
  local lock_case="" lock_out="" lock_rc=0
  local ko_case="" ko_json="" ko_json_rc=0 ko_live="" ko_live_rc=0
  local uo_case="" uo_expect="" uo_home_before="" uo_rule_before=""
  local nr_case="" nr_json="" nr_json_rc=0 nr_live="" nr_live_rc=0
  local ctrl_kind="" ctrl_case="" ctrl_bin="" ctrl_want_status="" ctrl_want_edited="False"
  local uo_foreign=""

  rm -rf -- "$root"
  mkdir -p "$fail_bin" "$sudo_bin" "$unowned_owner_dir"
  chmod 755 "$unowned_owner_dir"

  cat >"$sudo_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called" >&2
exit 99
EOF
  chmod +x "$sudo_bin/sudo"
  cp -- "$sudo_bin/sudo" "$fail_bin/sudo"

  cat >"$fail_bin/sha256sum" <<EOF
#!/usr/bin/env bash
if [[ \$# -gt 0 ]]; then
  command -p sha256sum "\$@"
  exit \$?
fi
tmp="\$(mktemp)"
trap 'rm -f -- "\$tmp"' EXIT
cat >"\$tmp"
if cmp -s -- "\$tmp" "$POLKIT_RULE_SRC"; then
  echo "sha256sum: simulated polkit comparison failure" >&2
  exit 1
fi
command -p sha256sum <"\$tmp"
EOF
  chmod +x "$fail_bin/sha256sum"

  run_owner_case() {
    local d="$1" dm_path="$2" path_prefix="$3" err_file="$4"
    shift 4
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$d/home" TARGET_HOME="$d/home" \
      PATH="$path_prefix:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$d/owner/owner-uid" \
      LOGIN_FILE="$d/login" \
      GNOME_SESSION_TYPE_DEST="$d/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$d/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$d/pam-login-base" \
      OVERRIDE_DIR="$d/getty.d" \
      POLKIT_RULE="$d/49-nopasswd.rules" \
      DM_STATE_FILE="$dm_path" \
      DISPLAY_MANAGER_LINK="$d/no-dm-link" \
      SYSTEMD_UNIT_DIRS="$d/etc-units:$d/usr-units" \
      "${dm_blk_runner[@]}" "$dm_blk_script" "$@" 2>"$err_file"
  }

  run_unowned_root() {
    local d="$1" path_prefix="$2" err_file="$3"
    shift 3
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$d/home" TARGET_HOME="$d/home" \
      MACHINE_OWNER_FILE="$unowned_owner_file" \
      UOD_SIM_UID="$EUID" UOD_ORIG_STUB_BIN="$STUB_BIN" \
      PATH="$path_prefix:$uod_path" \
      LOGIN_FILE="$d/shared/login" \
      GNOME_SESSION_TYPE_DEST="$d/shared/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$d/shared/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$d/shared/pam-login-base" \
      DM_STATE_FILE="$d/shared/dm-state" \
      DISPLAY_MANAGER_LINK="$d/shared/no-link" \
      OVERRIDE_DIR="$d/shared/getty.d" \
      POLKIT_RULE="$d/shared/49-nopasswd.rules" \
      "${uod_root_runner[@]}" "$uod_root_script" "$@" 2>"$err_file"
  }

  # 1) Full owner rollback (live and both previews) stops before PAM mutation on Polkit comparison failure
  #    across marker-less legacy rules, backup markers, and absent markers without renaming/removing or releasing ownership.
  for kind in unmarked backup absent-marker; do
    case_dir="$root/owner_${kind}"
    dm_blk_setup_case "$case_dir"
    printf 'sddm.service\n' >"$case_dir/dm-state"
    marker_path=""
    case "$kind" in
      backup)
        marker_path="$case_dir/49-nopasswd.rules.lightxdm.bak"
        printf '// original admin polkit rule\n' >"$marker_path"
        ;;
      absent-marker)
        marker_path="$case_dir/49-nopasswd.rules.lightxdm.absent"
        : >"$marker_path"
        ;;
    esac
    polkit_before="$(sha256sum -- "$case_dir/49-nopasswd.rules")"
    fail_expect="Cannot compare $case_dir/49-nopasswd.rules against lightXDM Polkit rules. Review $case_dir/49-nopasswd.rules before uninstalling."

    : >"$STUB_LOG"
    dry_rc=0
    dry_out="$(run_owner_case "$case_dir" "$case_dir/dm-state" "$fail_bin" "$case_dir/dry.err" --dry-run)" || dry_rc=$?
    json_rc=0
    json_out="$(run_owner_case "$case_dir" "$case_dir/dm-state" "$fail_bin" "$case_dir/json.err" --dry-run --json)" || json_rc=$?
    live_rc=0
    live_out="$(run_owner_case "$case_dir" "$case_dir/dm-state" "$fail_bin" "$case_dir/live.err")" || live_rc=$?

    if [[ $dry_rc -ne 0 || "$(<"$case_dir/dry.err")" != *"Warning: $fail_expect Uninstall would stop before making changes."* || "$dry_out" == *"Would "* ]]; then
      printf 'owner/%s prose preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$dry_rc" "$(<"$case_dir/dry.err")" "$dry_out"
      return 1
    fi
    if [[ $json_rc -ne 0 || -s "$case_dir/json.err" ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
expect = sys.argv[2]
assert d["needs_root"] is False, d
assert d["polkit"]["status"] == "needs-review" and d["polkit"]["edited_backup"] is None, d["polkit"]
pam = d["pam"]
assert pam["status"] == "kept" and pam["keep_backup"] is True, pam
assert pam["gnome_lines_to_remove"] == 0 and pam["lightxdm_lines_to_remove"] == 0 and pam["residual_keyring_warning"] is False, pam
for key in ("gnome_session_type", "pam_keyring_state", "pam_login_base_state", "autologin", "display_managers", "state_files"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["actions"] == [], d["actions"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [] and d["state_files"]["files"] == [], d
assert any(expect in w and "Uninstall would stop before making changes." in w for w in d["warnings"]), d["warnings"]
' "$json_out" "$fail_expect"; then
      printf 'owner/%s json preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$json_rc" "$(<"$case_dir/json.err")" "$json_out"
      return 1
    fi
    if [[ $live_rc -eq 0 || "$(<"$case_dir/live.err")" != *"Error: $fail_expect"* || -s "$STUB_LOG" ]] ||
      ! dm_blk_unchanged "$case_dir" ||
      [[ "$(sha256sum -- "$case_dir/49-nopasswd.rules" 2>/dev/null)" != "$polkit_before" ]] ||
      [[ "$(<"$case_dir/dm-state")" != "sddm.service" ]] ||
      compgen -G "$case_dir/49-nopasswd.rules.lightxdm-edited*" >/dev/null ||
      { [[ -n "$marker_path" ]] && [[ ! -f "$marker_path" ]]; }; then
      printf 'owner/%s live failed: rc=%d log=[%s] err=[%s] out=[%s]\n' "$kind" "$live_rc" "$(<"$STUB_LOG")" "$(<"$case_dir/live.err")" "$live_out"
      return 1
    fi
  done

  # 1b) A real directory at the selected Polkit backup or absence-marker path stops full owner rollback
  #     (live, prose preview and JSON preview) before PAM/autologin mutation, including when the active
  #     rule is missing, while preserving PAM error precedence, backup precedence, link semantics,
  #     inaccessible-path handling and --keyring-only independence.
  for kind in bak-present absent-present bak-missing absent-missing; do
    dir_case="$root/owner_dir_${kind}"
    dm_blk_setup_case "$dir_case"
    printf 'sddm.service\n' >"$dir_case/dm-state"
    case "$kind" in
      bak-*)
        marker_path="$dir_case/49-nopasswd.rules.lightxdm.bak"
        ;;
      absent-*)
        marker_path="$dir_case/49-nopasswd.rules.lightxdm.absent"
        ;;
    esac
    mkdir -- "$marker_path"
    printf 'sentinel\n' >"$marker_path/keep"
    if [[ "$kind" == *-missing ]]; then
      rm -f -- "$dir_case/49-nopasswd.rules"
      polkit_before=""
    else
      polkit_before="$(sha256sum -- "$dir_case/49-nopasswd.rules")"
    fi
    fail_expect="$marker_path is a directory. Review this path before uninstalling."

    : >"$STUB_LOG"
    dry_rc=0
    dry_out="$(run_owner_case "$dir_case" "$dir_case/dm-state" "$sudo_bin" "$dir_case/dry.err" --dry-run)" || dry_rc=$?
    json_rc=0
    json_out="$(run_owner_case "$dir_case" "$dir_case/dm-state" "$sudo_bin" "$dir_case/json.err" --dry-run --json)" || json_rc=$?
    live_rc=0
    live_out="$(run_owner_case "$dir_case" "$dir_case/dm-state" "$sudo_bin" "$dir_case/live.err")" || live_rc=$?

    if [[ $dry_rc -ne 0 || "$(<"$dir_case/dry.err")" != *"Warning: $fail_expect Uninstall would stop before making changes."* || "$dry_out" == *"Would "* ]]; then
      printf 'owner-dir/%s prose preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$dry_rc" "$(<"$dir_case/dry.err")" "$dry_out"
      return 1
    fi
    if [[ $json_rc -ne 0 || -s "$dir_case/json.err" ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
expect = sys.argv[2]
assert d["needs_root"] is False, d
assert d["polkit"]["status"] == "needs-review" and d["polkit"]["edited_backup"] is None, d["polkit"]
pam = d["pam"]
assert pam["status"] == "kept" and pam["keep_backup"] is True, pam
assert pam["gnome_lines_to_remove"] == 0 and pam["lightxdm_lines_to_remove"] == 0 and pam["residual_keyring_warning"] is False, pam
for key in ("gnome_session_type", "pam_keyring_state", "pam_login_base_state", "autologin", "display_managers", "state_files"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["actions"] == [], d["actions"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [] and d["state_files"]["files"] == [], d
assert any(expect in w and "Uninstall would stop before making changes." in w for w in d["warnings"]), d["warnings"]
' "$json_out" "$fail_expect"; then
      printf 'owner-dir/%s json preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$json_rc" "$(<"$dir_case/json.err")" "$json_out"
      return 1
    fi
    if [[ $live_rc -eq 0 || "$(<"$dir_case/live.err")" != *"Error: $fail_expect"* || -s "$STUB_LOG" ]] ||
      [[ "$(<"$dir_case/dm-state")" != "sddm.service" ]] ||
      compgen -G "$dir_case/49-nopasswd.rules.lightxdm-edited*" >/dev/null ||
      [[ ! -d "$marker_path" || -L "$marker_path" || "$(<"$marker_path/keep")" != "sentinel" ]]; then
      printf 'owner-dir/%s live failed: rc=%d log=[%s] err=[%s] out=[%s]\n' "$kind" "$live_rc" "$(<"$STUB_LOG")" "$(<"$dir_case/live.err")" "$live_out"
      return 1
    fi
    if [[ "$kind" == *-missing ]]; then
      if [[ -e "$dir_case/49-nopasswd.rules" || -L "$dir_case/49-nopasswd.rules" ]] ||
        ! cmp -s -- "$dir_case/login" "$dir_case/login.before" ||
        ! cmp -s -- "$dir_case/login.lightxdm.bak" "$dir_case/login.bak.before" ||
        [[ ! -f "$dir_case/gnome-session-type.conf" || ! -f "$dir_case/pam-keyring" || ! -f "$dir_case/pam-login-base" ||
          ! -f "$dir_case/getty.d/lightxdm-autologin.conf" || ! -f "$dir_case/home/.bash_profile.lightxdm.bak" ||
          ! -f "$dir_case/home/.local/state/lightxdm/install-choices" ||
          ! -f "$dir_case/owner/owner-uid" || "$(<"$dir_case/owner/owner-uid")" != "$dm_blk_owner_uid" ]] ||
        ! cmp -s -- "$dir_case/home/.bash_profile" "$dir_case/bash_profile.before"; then
        printf 'owner-dir/%s missing-rule post-state changed: rc=%d err=[%s] out=[%s]\n' "$kind" "$live_rc" "$(<"$dir_case/live.err")" "$live_out"
        return 1
      fi
    else
      if ! dm_blk_unchanged "$dir_case" ||
        [[ "$(sha256sum -- "$dir_case/49-nopasswd.rules" 2>/dev/null)" != "$polkit_before" ]]; then
        printf 'owner-dir/%s present-rule post-state changed: rc=%d err=[%s] out=[%s]\n' "$kind" "$live_rc" "$(<"$dir_case/live.err")" "$live_out"
        return 1
      fi
    fi
  done

  # PAM error precedence: an earlier PAM failure still reports before a Polkit metadata directory.
  pam_prec_case="$root/owner_dir_pam_precedence"
  dm_blk_setup_case "$pam_prec_case"
  printf 'sddm.service\n' >"$pam_prec_case/dm-state"
  rm -- "$pam_prec_case/pam-keyring"
  mkdir -- "$pam_prec_case/pam-keyring" "$pam_prec_case/49-nopasswd.rules.lightxdm.bak"
  : >"$STUB_LOG"
  dry_rc=0
  dry_out="$(run_owner_case "$pam_prec_case" "$pam_prec_case/dm-state" "$sudo_bin" "$pam_prec_case/dry.err" --dry-run)" || dry_rc=$?
  json_rc=0
  json_out="$(run_owner_case "$pam_prec_case" "$pam_prec_case/dm-state" "$sudo_bin" "$pam_prec_case/json.err" --dry-run --json)" || json_rc=$?
  live_rc=0
  live_out="$(run_owner_case "$pam_prec_case" "$pam_prec_case/dm-state" "$sudo_bin" "$pam_prec_case/live.err")" || live_rc=$?
  if [[ $dry_rc -ne 0 || "$(<"$pam_prec_case/dry.err")" != *"Warning: $pam_prec_case/pam-keyring is a directory"* ||
    "$(<"$pam_prec_case/dry.err")" == *"49-nopasswd.rules.lightxdm.bak"* || "$dry_out" == *"Would "* ]] ||
    [[ $json_rc -ne 0 || -s "$pam_prec_case/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "needs-review" and d["polkit"]["status"] == "kept", d
assert d["actions"] == [], d["actions"]
assert any(sys.argv[2] in w and "is a directory" in w for w in d["warnings"]), d["warnings"]
assert all("49-nopasswd.rules.lightxdm.bak" not in w for w in d["warnings"]), d["warnings"]
' "$json_out" "$pam_prec_case/pam-keyring" ||
    [[ $live_rc -eq 0 || "$(<"$pam_prec_case/live.err")" != *"Error: $pam_prec_case/pam-keyring is a directory"* ||
      "$(<"$pam_prec_case/live.err")" == *"49-nopasswd.rules.lightxdm.bak"* || -s "$STUB_LOG" ]] ||
    ! dm_blk_unchanged "$pam_prec_case" pam-keyring ||
    [[ ! -d "$pam_prec_case/49-nopasswd.rules.lightxdm.bak" || -L "$pam_prec_case/49-nopasswd.rules.lightxdm.bak" ]]; then
    printf 'owner-dir/pam-precedence failed: dry_rc=%d json_rc=%d live_rc=%d err=[%s] json=[%s]\n' \
      "$dry_rc" "$json_rc" "$live_rc" "$(<"$pam_prec_case/live.err")" "$json_out"
    return 1
  fi

  # --keyring-only stays independent of a Polkit metadata directory.
  ko_dir_case="$root/owner_dir_keyring_only"
  dm_blk_setup_case "$ko_dir_case"
  printf 'sddm.service\n' >"$ko_dir_case/dm-state"
  mkdir -- "$ko_dir_case/49-nopasswd.rules.lightxdm.bak"
  : >"$STUB_LOG"
  ko_json_rc=0
  ko_json="$(run_owner_case "$ko_dir_case" "$ko_dir_case/dm-state" "$sudo_bin" "$ko_dir_case/json.err" --keyring-only --dry-run --json)" || ko_json_rc=$?
  ko_live_rc=0
  ko_live="$(run_owner_case "$ko_dir_case" "$ko_dir_case/dm-state" "$sudo_bin" "$ko_dir_case/live.err" --keyring-only)" || ko_live_rc=$?
  if [[ $ko_json_rc -ne 0 || -s "$ko_dir_case/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["keyring_only"] is True and d["warnings"] == [], d
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["polkit"]["status"] == "kept-keyring-only", d["polkit"]
' "$ko_json" ||
    [[ $ko_live_rc -ne 0 || -s "$STUB_LOG" || -e "$ko_dir_case/pam-keyring" ]] ||
    ! cmp -s -- "$ko_dir_case/login" "$ko_dir_case/login.bak.before" ||
    [[ ! -f "$ko_dir_case/49-nopasswd.rules" || ! -d "$ko_dir_case/49-nopasswd.rules.lightxdm.bak" ||
      -L "$ko_dir_case/49-nopasswd.rules.lightxdm.bak" || ! -f "$ko_dir_case/getty.d/lightxdm-autologin.conf" ||
      ! -f "$ko_dir_case/owner/owner-uid" || "$(<"$ko_dir_case/dm-state")" != "sddm.service" ]] ||
    ! cmp -s -- "$ko_dir_case/home/.bash_profile" "$ko_dir_case/bash_profile.before"; then
    printf 'owner-dir/keyring-only failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
      "$ko_json_rc" "$ko_live_rc" "$(<"$ko_dir_case/live.err")" "$ko_live" "$ko_json"
    return 1
  fi

  # Backup precedence and symlink-to-directory link semantics stay intact.
  for kind in bak-precedence symlink-dir-bak symlink-dir-absent; do
    dir_case="$root/owner_dir_ctrl_${kind}"
    dm_blk_setup_case "$dir_case"
    dir_target="$dir_case/target-dir"
    mkdir -- "$dir_target"
    printf 'keep\n' >"$dir_target/sentinel"
    case "$kind" in
      bak-precedence)
        printf '// backup wins over absent dir\n' >"$dir_case/49-nopasswd.rules.lightxdm.bak"
        mkdir -- "$dir_case/49-nopasswd.rules.lightxdm.absent"
        printf 'keep\n' >"$dir_case/49-nopasswd.rules.lightxdm.absent/sentinel"
        ctrl_want_status="restore-from-backup"
        ;;
      symlink-dir-bak)
        ln -s "$dir_target" "$dir_case/49-nopasswd.rules.lightxdm.bak"
        ctrl_want_status="restore-from-backup"
        ;;
      symlink-dir-absent)
        ln -s "$dir_target" "$dir_case/49-nopasswd.rules.lightxdm.absent"
        ctrl_want_status="remove"
        ;;
    esac
    json_rc=0
    json_out="$(run_owner_case "$dir_case" "$dir_case/missing-dm" "$sudo_bin" "$dir_case/json.err" --dry-run --json)" || json_rc=$?
    live_rc=0
    live_out="$(run_owner_case "$dir_case" "$dir_case/missing-dm" "$sudo_bin" "$dir_case/live.err")" || live_rc=$?
    if [[ $json_rc -ne 0 || -s "$dir_case/json.err" || $live_rc -ne 0 ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["warnings"] == [] and d["needs_root"] is False, d
assert d["polkit"]["status"] == sys.argv[2] and d["polkit"]["edited_backup"] is None, d["polkit"]
assert any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$json_out" "$ctrl_want_status" ||
      [[ -e "$dir_case/owner/owner-uid" ]] ||
      ! cmp -s -- "$dir_case/login" "$dir_case/login.bak.before" ||
      [[ ! -d "$dir_target" || "$(<"$dir_target/sentinel")" != "keep" ]]; then
      printf 'owner-dir-ctrl/%s failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
        "$kind" "$json_rc" "$live_rc" "$(<"$dir_case/live.err")" "$live_out" "$json_out"
      return 1
    fi
    case "$kind" in
      bak-precedence)
        if [[ ! -f "$dir_case/49-nopasswd.rules" || -L "$dir_case/49-nopasswd.rules" ||
          "$(<"$dir_case/49-nopasswd.rules")" != "// backup wins over absent dir" ||
          -e "$dir_case/49-nopasswd.rules.lightxdm.bak" || -L "$dir_case/49-nopasswd.rules.lightxdm.bak" ||
          ! -d "$dir_case/49-nopasswd.rules.lightxdm.absent" ||
          "$(<"$dir_case/49-nopasswd.rules.lightxdm.absent/sentinel")" != "keep" ]]; then
          printf 'owner-dir-ctrl/bak-precedence post-state mismatch\n'
          return 1
        fi
        ;;
      symlink-dir-bak)
        if [[ ! -L "$dir_case/49-nopasswd.rules" || "$(readlink -- "$dir_case/49-nopasswd.rules")" != "$dir_target" ||
          -e "$dir_case/49-nopasswd.rules.lightxdm.bak" || -L "$dir_case/49-nopasswd.rules.lightxdm.bak" ]]; then
          printf 'owner-dir-ctrl/symlink-dir-bak post-state mismatch\n'
          return 1
        fi
        ;;
      symlink-dir-absent)
        if [[ -e "$dir_case/49-nopasswd.rules" || -L "$dir_case/49-nopasswd.rules" ||
          -e "$dir_case/49-nopasswd.rules.lightxdm.absent" || -L "$dir_case/49-nopasswd.rules.lightxdm.absent" ]]; then
          printf 'owner-dir-ctrl/symlink-dir-absent post-state mismatch\n'
          return 1
        fi
        ;;
    esac
  done

  # Non-root dry-run preserves inaccessible-path handling (unknown-needs-root) for unreadable metadata directories.
  if [[ $EUID -ne 0 ]]; then
    for inacc_kind in bak absent; do
      inacc_case="$root/owner_dir_inacc_${inacc_kind}"
      dm_blk_setup_case "$inacc_case"
      printf '%s\n' "$EUID" >"$inacc_case/owner/owner-uid"
      marker_path="$inacc_case/49-nopasswd.rules.lightxdm.${inacc_kind}"
      mkdir -- "$marker_path"
      chmod 000 -- "$marker_path"
      dry_rc=0
      dry_out="$(
        env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
          HOME="$inacc_case/home" TARGET_HOME="$inacc_case/home" \
          PATH="$sudo_bin:$STUB_BIN:$PATH" \
          MACHINE_OWNER_FILE="$inacc_case/owner/owner-uid" \
          LOGIN_FILE="$inacc_case/login" \
          GNOME_SESSION_TYPE_DEST="$inacc_case/gnome-session-type.conf" \
          PAM_KEYRING_STATE="$inacc_case/pam-keyring" \
          PAM_LOGIN_BASE_STATE="$inacc_case/pam-login-base" \
          OVERRIDE_DIR="$inacc_case/getty.d" \
          POLKIT_RULE="$inacc_case/49-nopasswd.rules" \
          DM_STATE_FILE="$inacc_case/missing-dm" \
          DISPLAY_MANAGER_LINK="$inacc_case/no-dm-link" \
          SYSTEMD_UNIT_DIRS="$inacc_case/etc-units:$inacc_case/usr-units" \
          bash "$REPO_ROOT/uninstall.sh" --dry-run 2>"$inacc_case/dry.err"
      )" || dry_rc=$?
      json_rc=0
      json_out="$(
        env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
          HOME="$inacc_case/home" TARGET_HOME="$inacc_case/home" \
          PATH="$sudo_bin:$STUB_BIN:$PATH" \
          MACHINE_OWNER_FILE="$inacc_case/owner/owner-uid" \
          LOGIN_FILE="$inacc_case/login" \
          GNOME_SESSION_TYPE_DEST="$inacc_case/gnome-session-type.conf" \
          PAM_KEYRING_STATE="$inacc_case/pam-keyring" \
          PAM_LOGIN_BASE_STATE="$inacc_case/pam-login-base" \
          OVERRIDE_DIR="$inacc_case/getty.d" \
          POLKIT_RULE="$inacc_case/49-nopasswd.rules" \
          DM_STATE_FILE="$inacc_case/missing-dm" \
          DISPLAY_MANAGER_LINK="$inacc_case/no-dm-link" \
          SYSTEMD_UNIT_DIRS="$inacc_case/etc-units:$inacc_case/usr-units" \
          bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$inacc_case/json.err"
      )" || json_rc=$?
      chmod 700 -- "$marker_path"
      if [[ $dry_rc -ne 0 || -s "$inacc_case/dry.err" ||
        "$dry_out" != *"Polkit rule ($inacc_case/49-nopasswd.rules): unknown (needs root)."* ||
        "$dry_out" == *"Would release machine login ownership"* ]] ||
        [[ $json_rc -ne 0 || -s "$inacc_case/json.err" ]] ||
        ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is True and d["warnings"] == [], d
assert d["polkit"]["status"] == "unknown-needs-root", d["polkit"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$json_out"; then
        printf 'owner-dir/inaccessible-%s failed: dry_rc=%d json_rc=%d err=[%s] out=[%s] json=[%s]\n' \
          "$inacc_kind" "$dry_rc" "$json_rc" "$(<"$inacc_case/dry.err")" "$dry_out" "$json_out"
        return 1
      fi
    done
  fi

  # 2) Classification happens under the owner lock, so a busy lock fails before Polkit comparison.
  lock_case="$root/owner_lock_order"
  dm_blk_setup_case "$lock_case"
  : >"$STUB_LOG"
  lock_rc=0
  lock_out="$(
    flock -x "$lock_case/owner" \
      env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$lock_case/home" TARGET_HOME="$lock_case/home" \
        PATH="$fail_bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$lock_case/owner/owner-uid" \
        LOGIN_FILE="$lock_case/login" \
        GNOME_SESSION_TYPE_DEST="$lock_case/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$lock_case/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$lock_case/pam-login-base" \
        OVERRIDE_DIR="$lock_case/getty.d" \
        POLKIT_RULE="$lock_case/49-nopasswd.rules" \
        DM_STATE_FILE="$lock_case/missing-dm" \
        DISPLAY_MANAGER_LINK="$lock_case/no-dm-link" \
        SYSTEMD_UNIT_DIRS="$lock_case/etc-units:$lock_case/usr-units" \
        "${dm_blk_runner[@]}" "$dm_blk_script" 2>&1
  )" || lock_rc=$?
  if [[ $lock_rc -eq 0 || "$lock_out" != *"Machine login configuration is busy."* ||
    "$lock_out" == *"Cannot compare"* || -s "$STUB_LOG" ]] || ! dm_blk_unchanged "$lock_case"; then
    printf 'lock-order failed: rc=%d log=[%s] out=[%s]\n' "$lock_rc" "$(<"$STUB_LOG")" "$lock_out"
    return 1
  fi

  # 3) Owner-authorized --keyring-only stays independent of Polkit comparison failures.
  ko_case="$root/owner_keyring_only"
  dm_blk_setup_case "$ko_case"
  printf 'sddm.service\n' >"$ko_case/dm-state"
  : >"$STUB_LOG"
  ko_json_rc=0
  ko_json="$(run_owner_case "$ko_case" "$ko_case/dm-state" "$fail_bin" "$ko_case/json.err" --keyring-only --dry-run --json)" || ko_json_rc=$?
  ko_live_rc=0
  ko_live="$(run_owner_case "$ko_case" "$ko_case/dm-state" "$fail_bin" "$ko_case/live.err" --keyring-only)" || ko_live_rc=$?
  if [[ $ko_json_rc -ne 0 || -s "$ko_case/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["keyring_only"] is True and d["warnings"] == [], d
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["polkit"]["status"] == "kept-keyring-only", d["polkit"]
' "$ko_json" ||
    [[ $ko_live_rc -ne 0 || -s "$STUB_LOG" || -e "$ko_case/pam-keyring" ]] ||
    ! cmp -s -- "$ko_case/login" "$ko_case/login.bak.before" ||
    [[ ! -f "$ko_case/49-nopasswd.rules" || ! -f "$ko_case/getty.d/lightxdm-autologin.conf" ||
      ! -f "$ko_case/owner/owner-uid" || "$(<"$ko_case/dm-state")" != "sddm.service" ]] ||
    ! cmp -s -- "$ko_case/home/.bash_profile" "$ko_case/bash_profile.before"; then
    printf 'keyring-only failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
      "$ko_json_rc" "$ko_live_rc" "$(<"$ko_case/live.err")" "$ko_live" "$ko_json"
    return 1
  fi

  # 4) Unowned root run with only an inconclusive Polkit rule stops before home cleanup (live and both previews).
  uo_case="$root/unowned_root_inconclusive"
  uod_setup_case "$uo_case"
  cp -- "$POLKIT_RULE_SRC" "$uo_case/shared/49-nopasswd.rules"
  uo_home_before="$(sha256sum -- "$uo_case/home/.bash_profile" "$uo_case/home/.zprofile" "$uo_case/home/.local/state/lightxdm/install-choices")"
  uo_rule_before="$(sha256sum -- "$uo_case/shared/49-nopasswd.rules")"
  uo_expect="Cannot compare $uo_case/shared/49-nopasswd.rules against lightXDM Polkit rules to verify whether shared login settings are installed without a valid owner record at $unowned_owner_file. Review $uo_case/shared/49-nopasswd.rules before uninstalling."

  : >"$STUB_LOG"
  dry_rc=0
  dry_out="$(run_unowned_root "$uo_case" "$fail_bin" "$uo_case/dry.err" --dry-run)" || dry_rc=$?
  json_rc=0
  json_out="$(run_unowned_root "$uo_case" "$fail_bin" "$uo_case/json.err" --dry-run --json)" || json_rc=$?
  live_rc=0
  live_out="$(run_unowned_root "$uo_case" "$fail_bin" "$uo_case/live.err")" || live_rc=$?

  if [[ $dry_rc -ne 0 || "$(<"$uo_case/dry.err")" != *"Warning: $uo_expect Uninstall would stop before making changes."* ]] ||
    [[ "$dry_out" == *"Skipping shared rollback"* || "$dry_out" == *"Would remove"* ||
      "$dry_out" == *".bash_profile"* || "$dry_out" == *".zprofile"* || "$dry_out" == *"install-choices"* ]]; then
    printf 'unowned-root prose preview failed: rc=%d err=[%s] out=[%s]\n' "$dry_rc" "$(<"$uo_case/dry.err")" "$dry_out"
    return 1
  fi
  if [[ $json_rc -ne 0 || -s "$uo_case/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
expect = sys.argv[2]
assert d["machine_owner_uid"] is None and d["needs_root"] is False, d
assert d["polkit"]["status"] == "needs-review" and d["polkit"]["edited_backup"] is None, d["polkit"]
assert d["pam"]["status"] == "kept" and d["pam"]["keep_backup"] is False, d["pam"]
for key in ("gnome_session_type", "pam_keyring_state", "pam_login_base_state", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["dotfiles"] == [] and d["shell_hooks"] == [] and d["actions"] == [], d
assert d["state_files"]["status"] == "kept" and d["state_files"]["files"] == [], d["state_files"]
assert any(expect in w and "Uninstall would stop before making changes." in w for w in d["warnings"]), d["warnings"]
assert all("Skipping shared rollback" not in n for n in d["notes"]), d["notes"]
' "$json_out" "$uo_expect"; then
    printf 'unowned-root json preview failed: rc=%d err=[%s] out=[%s]\n' "$json_rc" "$(<"$uo_case/json.err")" "$json_out"
    return 1
  fi
  if [[ $live_rc -eq 0 || "$(<"$uo_case/live.err")" != *"Error: $uo_expect"* || -s "$STUB_LOG" ]] ||
    [[ "$live_out" == *"Home uninstall complete."* || "$live_out" == *"Removing"* ]] ||
    [[ "$(sha256sum -- "$uo_case/home/.bash_profile" "$uo_case/home/.zprofile" "$uo_case/home/.local/state/lightxdm/install-choices" 2>/dev/null)" != "$uo_home_before" ]] ||
    [[ "$(sha256sum -- "$uo_case/shared/49-nopasswd.rules" 2>/dev/null)" != "$uo_rule_before" ]]; then
    printf 'unowned-root live failed: rc=%d log=[%s] err=[%s] out=[%s]\n' "$live_rc" "$(<"$STUB_LOG")" "$(<"$uo_case/live.err")" "$live_out"
    return 1
  fi

  # 5) Non-root unowned run keeps the legacy Polkit probe scoped to root and still cleans up home files.
  if [[ $EUID -ne 0 ]]; then
    nr_case="$root/unowned_nonroot"
    uod_setup_case "$nr_case"
    cp -- "$POLKIT_RULE_SRC" "$nr_case/shared/49-nopasswd.rules"
    uo_rule_before="$(sha256sum -- "$nr_case/shared/49-nopasswd.rules")"
    nr_json_rc=0
    nr_json="$(
      env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$nr_case/home" TARGET_HOME="$nr_case/home" \
        MACHINE_OWNER_FILE="$unowned_owner_file" \
        PATH="$fail_bin:$STUB_BIN:$PATH" \
        LOGIN_FILE="$nr_case/shared/login" \
        GNOME_SESSION_TYPE_DEST="$nr_case/shared/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$nr_case/shared/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$nr_case/shared/pam-login-base" \
        DM_STATE_FILE="$nr_case/shared/dm-state" \
        DISPLAY_MANAGER_LINK="$nr_case/shared/no-link" \
        OVERRIDE_DIR="$nr_case/shared/getty.d" \
        POLKIT_RULE="$nr_case/shared/49-nopasswd.rules" \
        bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$nr_case/json.err"
    )" || nr_json_rc=$?
    nr_live_rc=0
    nr_live="$(
      env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$nr_case/home" TARGET_HOME="$nr_case/home" \
        MACHINE_OWNER_FILE="$unowned_owner_file" \
        PATH="$fail_bin:$STUB_BIN:$PATH" \
        LOGIN_FILE="$nr_case/shared/login" \
        GNOME_SESSION_TYPE_DEST="$nr_case/shared/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$nr_case/shared/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$nr_case/shared/pam-login-base" \
        DM_STATE_FILE="$nr_case/shared/dm-state" \
        DISPLAY_MANAGER_LINK="$nr_case/shared/no-link" \
        OVERRIDE_DIR="$nr_case/shared/getty.d" \
        POLKIT_RULE="$nr_case/shared/49-nopasswd.rules" \
        bash "$REPO_ROOT/uninstall.sh" 2>"$nr_case/live.err"
    )" || nr_live_rc=$?
    if [[ $nr_json_rc -ne 0 || -s "$nr_case/json.err" || $nr_live_rc -ne 0 ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["warnings"] == [] and d["polkit"]["status"] == "kept", d
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
assert d["state_files"]["status"] == "remove", d["state_files"]
' "$nr_json" ||
      [[ "$nr_live" != *"Home uninstall complete."* || -e "$nr_case/home/.bash_profile" ||
        -e "$nr_case/home/.local/state/lightxdm/install-choices" ]] ||
      [[ "$(sha256sum -- "$nr_case/shared/49-nopasswd.rules" 2>/dev/null)" != "$uo_rule_before" ]]; then
      printf 'unowned-nonroot failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
        "$nr_json_rc" "$nr_live_rc" "$(<"$nr_case/live.err")" "$nr_live" "$nr_json"
      return 1
    fi
  fi

  # 6) Positive controls: confirmed legacy rules, foreign rules, backups, absent markers, symlinks,
  #    and unowned foreign rules retain their preview and live behavior.
  for ctrl_kind in confirmed-legacy foreign backup-edited absent-unmodified symlink-backup symlink-unmarked; do
    ctrl_case="$root/ctrl_${ctrl_kind}"
    dm_blk_setup_case "$ctrl_case"
    ctrl_bin="$fail_bin"
    ctrl_want_edited="False"
    case "$ctrl_kind" in
      confirmed-legacy)
        ctrl_bin="$sudo_bin"
        ctrl_want_status="remove"
        ;;
      foreign)
        printf '// foreign administrator polkit rule\n' >"$ctrl_case/49-nopasswd.rules"
        ctrl_want_status="keep"
        ;;
      backup-edited)
        printf '// original administrator polkit rule\n' >"$ctrl_case/49-nopasswd.rules.lightxdm.bak"
        printf '// administrator edit\n' >>"$ctrl_case/49-nopasswd.rules"
        ctrl_want_status="restore-from-backup"
        ctrl_want_edited="True"
        ;;
      absent-unmodified)
        ctrl_bin="$sudo_bin"
        : >"$ctrl_case/49-nopasswd.rules.lightxdm.absent"
        ctrl_want_status="remove"
        ;;
      symlink-backup)
        rm -f -- "$ctrl_case/49-nopasswd.rules"
        ln -s "$POLKIT_RULE_SRC" "$ctrl_case/49-nopasswd.rules"
        printf '// original symlink backup rule\n' >"$ctrl_case/49-nopasswd.rules.lightxdm.bak"
        ctrl_want_status="restore-from-backup"
        ctrl_want_edited="True"
        ;;
      symlink-unmarked)
        rm -f -- "$ctrl_case/49-nopasswd.rules"
        ln -s "$POLKIT_RULE_SRC" "$ctrl_case/49-nopasswd.rules"
        ctrl_want_status="keep"
        ;;
    esac

    json_rc=0
    json_out="$(run_owner_case "$ctrl_case" "$ctrl_case/missing-dm" "$ctrl_bin" "$ctrl_case/json.err" --dry-run --json)" || json_rc=$?
    live_rc=0
    live_out="$(run_owner_case "$ctrl_case" "$ctrl_case/missing-dm" "$ctrl_bin" "$ctrl_case/live.err")" || live_rc=$?

    if [[ $json_rc -ne 0 || -s "$ctrl_case/json.err" || $live_rc -ne 0 ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_status, want_edited = sys.argv[2], sys.argv[3] == "True"
assert d["warnings"] == [] and d["needs_root"] is False, d
assert d["polkit"]["status"] == want_status, d["polkit"]
assert (d["polkit"]["edited_backup"] is not None) is want_edited, d["polkit"]
assert any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$json_out" "$ctrl_want_status" "$ctrl_want_edited" ||
      [[ -e "$ctrl_case/owner/owner-uid" ]] ||
      ! cmp -s -- "$ctrl_case/login" "$ctrl_case/login.bak.before"; then
      printf 'ctrl/%s failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
        "$ctrl_kind" "$json_rc" "$live_rc" "$(<"$ctrl_case/live.err")" "$live_out" "$json_out"
      return 1
    fi
    case "$ctrl_kind" in
      confirmed-legacy)
        [[ ! -e "$ctrl_case/49-nopasswd.rules" && ! -L "$ctrl_case/49-nopasswd.rules" ]] || { printf 'ctrl/confirmed-legacy rule survived\n'; return 1; }
        ;;
      foreign)
        [[ -f "$ctrl_case/49-nopasswd.rules" && "$(<"$ctrl_case/49-nopasswd.rules")" == "// foreign administrator polkit rule" ]] || { printf 'ctrl/foreign rule changed\n'; return 1; }
        ;;
      backup-edited)
        [[ -f "$ctrl_case/49-nopasswd.rules" && "$(<"$ctrl_case/49-nopasswd.rules")" == "// original administrator polkit rule" &&
          ! -e "$ctrl_case/49-nopasswd.rules.lightxdm.bak" && -f "$ctrl_case/49-nopasswd.rules.lightxdm-edited" ]] || { printf 'ctrl/backup-edited post-state mismatch\n'; return 1; }
        ;;
      absent-unmodified)
        [[ ! -e "$ctrl_case/49-nopasswd.rules" && ! -e "$ctrl_case/49-nopasswd.rules.lightxdm.absent" ]] || { printf 'ctrl/absent-unmodified post-state mismatch\n'; return 1; }
        ;;
      symlink-backup)
        [[ -f "$ctrl_case/49-nopasswd.rules" && ! -L "$ctrl_case/49-nopasswd.rules" &&
          "$(<"$ctrl_case/49-nopasswd.rules")" == "// original symlink backup rule" &&
          ! -e "$ctrl_case/49-nopasswd.rules.lightxdm.bak" && -L "$ctrl_case/49-nopasswd.rules.lightxdm-edited" &&
          "$(readlink -- "$ctrl_case/49-nopasswd.rules.lightxdm-edited")" == "$POLKIT_RULE_SRC" ]] || { printf 'ctrl/symlink-backup post-state mismatch\n'; return 1; }
        ;;
      symlink-unmarked)
        [[ -L "$ctrl_case/49-nopasswd.rules" && "$(readlink -- "$ctrl_case/49-nopasswd.rules")" == "$POLKIT_RULE_SRC" ]] || { printf 'ctrl/symlink-unmarked changed\n'; return 1; }
        ;;
    esac
  done

  # Unowned root control with foreign rule (failing stub targets only legacy rule): home cleanup still completes.
  uo_foreign="$root/ctrl_unowned_foreign"
  uod_setup_case "$uo_foreign"
  printf '// foreign admin polkit rule\n' >"$uo_foreign/shared/49-nopasswd.rules"
  live_rc=0
  live_out="$(run_unowned_root "$uo_foreign" "$fail_bin" "$uo_foreign/live.err")" || live_rc=$?
  if [[ $live_rc -ne 0 || "$live_out" != *"Home uninstall complete."* ||
    -e "$uo_foreign/home/.bash_profile" || -e "$uo_foreign/home/.local/state/lightxdm/install-choices" ||
    "$(<"$uo_foreign/shared/49-nopasswd.rules")" != "// foreign admin polkit rule" ]]; then
    printf 'ctrl/unowned-foreign failed: rc=%d err=[%s] out=[%s]\n' "$live_rc" "$(<"$uo_foreign/live.err")" "$live_out"
    return 1
  fi
)
if polkit_cmp_out="$(polkit_comparison_failure_case 2>&1)"; then
  pass "uninstall stops on legacy Polkit comparison failures and metadata directories across owner rollback, previews and unowned root probes while keeping normal rules, symlinks and --keyring-only"
else
  fail "uninstall Polkit comparison/metadata failure handling: $polkit_cmp_out"
fi
rm -rf -- "$TMP_DIR/polkit_cmp_failure"

# Multiline absolute-path resolver and home-cleanup contract across install.sh and lib/uninstall-home.sh.
multiline_path_resolver_case() (
  local root="$TMP_DIR/multiline_path_resolvers"
  local home="$root/home"
  local out="" err="" bad="" rc=0
  rm -rf -- "$root"
  mkdir -p "$home"

  # 1. _normalize_abs_dir_path: ordinary paths and trailing slashes succeed; relative, '..' and newlines fail quietly.
  [[ "$(_normalize_abs_dir_path "/a/b" 2>"$root/err")" == "/a/b" && ! -s "$root/err" ]] || { echo "norm basic failed"; return 1; }
  [[ "$(_normalize_abs_dir_path "/a/b/" 2>"$root/err")" == "/a/b" && ! -s "$root/err" ]] || { echo "norm trailing slash failed"; return 1; }
  [[ "$(_normalize_abs_dir_path "/a/./b//c/" 2>"$root/err")" == "/a/b/c" && ! -s "$root/err" ]] || { echo "norm dot/double-slash failed"; return 1; }
  [[ "$(_normalize_abs_dir_path "/" 2>"$root/err")" == "/" && ! -s "$root/err" ]] || { echo "norm root failed"; return 1; }
  [[ "$(_normalize_abs_dir_path "///" 2>"$root/err")" == "/" && ! -s "$root/err" ]] || { echo "norm multi-slash root failed"; return 1; }
  for bad in "" "rel/path" "/a/../b" "/.." "$home/.cfg"$'\n'"extra" "$home/.cfg"$'\n' "/"$'\n'"extra" "$home/.cfg/"$'\n'"extra"; do
    rc=0
    out="$(_normalize_abs_dir_path "$bad" 2>"$root/err")" || rc=$?
    if [[ $rc -eq 0 || -n "$out" || -s "$root/err" ]]; then
      echo "norm bad failed: rc=$rc out=[$out] err=[$(<"$root/err")]"
      return 1
    fi
  done

  # 2. _resolve_env_shell_hook_relpath: strict diagnostics stay accurate, quiet lookups stay quiet,
  # and ordinary overrides, trailing slashes, relative fallback and containment refusals are unchanged.
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$home/.cfg/zsh/" "ZDOTDIR" ".zprofile" ".zprofile" 1 2>"$root/err")" || { echo "resolve slash failed"; return 1; }
  [[ "$out" == ".cfg/zsh/.zprofile" && ! -s "$root/err" ]] || { echo "resolve slash out=[$out] err=[$(<"$root/err")]"; return 1; }
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "relative/xdg" "XDG_CONFIG_HOME" ".config/fish/config.fish" "fish/config.fish" 1 2>"$root/err")" || { echo "resolve rel failed"; return 1; }
  [[ "$out" == ".config/fish/config.fish" && ! -s "$root/err" ]] || { echo "resolve rel out=[$out] err=[$(<"$root/err")]"; return 1; }

  rc=0
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$home/.cfg/zsh"$'\n'"extra" "ZDOTDIR" ".zprofile" ".zprofile" 1 2>"$root/err")" || rc=$?
  err="$(<"$root/err")"
  if [[ $rc -eq 0 || -n "$out" || "$err" != *"Refusing unsafe ZDOTDIR path: newlines are not allowed."* || "$err" == *"'..' segments"* ]]; then
    echo "resolve strict newline failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi
  rc=0
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$home/.cfg/zsh"$'\n'"extra" "ZDOTDIR" ".zprofile" ".zprofile" 0 2>"$root/err")" || rc=$?
  if [[ $rc -eq 0 || -n "$out" || -s "$root/err" ]]; then
    echo "resolve quiet newline failed: rc=$rc out=[$out] err=[$(<"$root/err")]"
    return 1
  fi
  rc=0
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$home/.cfg/../escape" "XDG_CONFIG_HOME" ".config/fish/config.fish" "fish/config.fish" 1 2>"$root/err")" || rc=$?
  err="$(<"$root/err")"
  if [[ $rc -eq 0 || -n "$out" || "$err" != *"Refusing unsafe XDG_CONFIG_HOME path ($home/.cfg/../escape): '..' segments are not allowed."* ]]; then
    echo "resolve strict dotdot failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi
  rc=0
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$root/outside" "GNUPGHOME" ".gnupg/gpg-agent.conf" "gpg-agent.conf" 1 2>"$root/err")" || rc=$?
  err="$(<"$root/err")"
  if [[ $rc -eq 0 || -n "$out" || "$err" != *"Refusing GNUPGHOME outside HOME ($home): $root/outside"* ]]; then
    echo "resolve strict outside failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi
  rc=0
  out="$(HOME="$home"$'\n'"extra" _resolve_env_shell_hook_relpath "$home/.cfg" "ZDOTDIR" ".zprofile" ".zprofile" 1 2>"$root/err")" || rc=$?
  err="$(<"$root/err")"
  if [[ $rc -eq 0 || -n "$out" || "$err" != *"Refusing unsafe HOME path"* ]]; then
    echo "resolve strict multiline HOME failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi
  rc=0
  out="$(HOME="$home"$'\n'"extra" _resolve_env_shell_hook_relpath "$home/.cfg" "ZDOTDIR" ".zprofile" ".zprofile" 0 2>"$root/err")" || rc=$?
  if [[ $rc -eq 0 || -n "$out" || -s "$root/err" ]]; then
    echo "resolve quiet multiline HOME failed: rc=$rc out=[$out] err=[$(<"$root/err")]"
    return 1
  fi

  # 3. resolve_home_subpath and cleanup_home_dotfiles in lib/uninstall-home.sh:
  # reject newlines quietly before splitting while keeping trailing slashes, containment, and recorded/default cleanup.
  # shellcheck disable=SC2016 # inner shell expands variables
  bash -e -c '
    source "$1/uninstall.sh"
    home="$2"
    root="$3"
    nl="$4"
    [[ "$(resolve_home_subpath "$home" "$home/.cfg/zsh/" 2>"$root/uerr")" == ".cfg/zsh" && ! -s "$root/uerr" ]]
    [[ "$(resolve_home_subpath "$home" "$home" 2>"$root/uerr")" == "" && ! -s "$root/uerr" ]]
    [[ "$(resolve_home_subpath "/" "/var/state/" 2>"$root/uerr")" == "var/state" && ! -s "$root/uerr" ]]
    for bad in "" "rel/path" "$home/.cfg/../escape" "$root/outside" "${home}2/.cfg" \
      "$home/.cfg/zsh${nl}extra" "$home/.cfg/zsh${nl}" "$home${nl}extra" "/${nl}extra"; do
      rc=0
      out="$(resolve_home_subpath "$home" "$bad" 2>"$root/uerr")" || rc=$?
      [[ $rc -ne 0 && -z "$out" && ! -s "$root/uerr" ]]
    done
    rc=0
    out="$(resolve_home_subpath "/" "$home/.state${nl}extra" 2>"$root/uerr")" || rc=$?
    [[ $rc -ne 0 && -z "$out" && ! -s "$root/uerr" ]]
  ' _ "$REPO_ROOT" "$home" "$root" $'\n' || { echo "resolve_home_subpath checks failed"; return 1; }

  # 4. Direct cleanup_home_dotfiles with multiline ZDOTDIR, XDG_CONFIG_HOME and XDG_STATE_HOME ignores
  # every truncated prefix while removing default and independently recorded hooks, dotfiles and default state.
  mkdir -p "$home/.z-ml" "$home/.x-ml/fish" "$home/.x-ml/autostart" "$home/.st-ml/lightxdm" \
    "$home/.z-rec" "$home/.config/fish" "$home/.config/autostart" "$home/.local/state/lightxdm"
  printf '# distinct prefix zsh\n# >>> lightXDM TTY1 auto-start >>>\necho keep\n# <<< lightXDM TTY1 auto-start <<<\n' >"$home/.z-ml/.zprofile"
  printf '# distinct prefix fish\n# >>> lightXDM TTY1 auto-start >>>\necho keep\n# <<< lightXDM TTY1 auto-start <<<\n' >"$home/.x-ml/fish/config.fish"
  cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.x-ml/autostart/lightxdm-gpg-agent-tty.desktop"
  printf 'de=i3\n' >"$home/.st-ml/lightxdm/install-choices"
  printf '# >>> lightXDM TTY1 auto-start >>>\necho drop-rec\n# <<< lightXDM TTY1 auto-start <<<\n' >"$home/.z-rec/.zprofile"
  printf '# >>> lightXDM TTY1 auto-start >>>\necho drop-def\n# <<< lightXDM TTY1 auto-start <<<\n' >"$home/.config/fish/config.fish"
  cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  printf '.z-rec/.zprofile\n' >"$home/.local/state/lightxdm/installed-shell-hooks"
  printf 'de=i3\n' >"$home/.local/state/lightxdm/install-choices"
  local z_sha f_sha a_sha s_sha
  z_sha="$(sha256sum <"$home/.z-ml/.zprofile")"
  f_sha="$(sha256sum <"$home/.x-ml/fish/config.fish")"
  a_sha="$(sha256sum <"$home/.x-ml/autostart/lightxdm-gpg-agent-tty.desktop")"
  s_sha="$(sha256sum <"$home/.st-ml/lightxdm/install-choices")"

  # shellcheck disable=SC2016 # inner shell expands variables
  env \
    TARGET_HOME="$home" \
    ZDOTDIR="$home/.z-ml"$'\n'"extra" \
    XDG_CONFIG_HOME="$home/.x-ml"$'\n'"extra" \
    XDG_STATE_HOME="$home/.st-ml"$'\n'"extra" \
    bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" >"$root/cleanup.out" 2>"$root/cleanup.err" || {
    echo "cleanup_home_dotfiles failed: out=[$(<"$root/cleanup.out")] err=[$(<"$root/cleanup.err")]"
    return 1
  }
  if [[ -e "$home/.z-rec/.zprofile" || -e "$home/.config/fish/config.fish" ||
    -e "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop" || -e "$home/.local/state/lightxdm" ||
    "$(sha256sum <"$home/.z-ml/.zprofile")" != "$z_sha" ||
    "$(sha256sum <"$home/.x-ml/fish/config.fish")" != "$f_sha" ||
    "$(sha256sum <"$home/.x-ml/autostart/lightxdm-gpg-agent-tty.desktop")" != "$a_sha" ||
    "$(sha256sum <"$home/.st-ml/lightxdm/install-choices")" != "$s_sha" ]]; then
    echo "cleanup_home_dotfiles post-state mismatch: out=[$(<"$root/cleanup.out")] err=[$(<"$root/cleanup.err")]"
    return 1
  fi
)
if ml_res_out="$(multiline_path_resolver_case 2>&1)"; then
  pass "absolute-path resolvers and home cleanup reject embedded newlines quietly while keeping strict diagnostics, ordinary overrides and recorded/default cleanup"
else
  fail "multiline path resolver and cleanup checks: $ml_res_out"
fi
rm -rf -- "$TMP_DIR/multiline_path_resolvers"
