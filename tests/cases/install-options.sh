#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Installer option, login-shell, dotfile, Polkit and gpg-agent rollback cases, Cases 42-55 (sourced right after uninstall.sh).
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
if [[ $status -eq 1 && "$output" == "=> Missing argument for --de "*". See $CMD_INSTALL --help" && -z "$log_content" ]]; then
  pass "main --de without id names the missing id and exits 1"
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
ln -s "$STUB_BIN/X" "$startup_bin/X"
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
      expected_preview_text=" $expected_startup_package "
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
for startup_template_case in last-exec missing-session no-exec comment-only expression \
  path missing-path builtin nonexec local-bin; do
  missing_command=""
  startup_refusal=""
  case "$startup_template_case" in
    last-exec) startup_template=$'exec lightxdm-missing-session\nexec startxfce4 --example' ;;
    missing-session)
      startup_template=$'exec startxfce4\nexec lightxdm-missing-session --example'
      missing_command=lightxdm-missing-session
      ;;
    no-exec) startup_template='startxfce4 --example' ;;
    comment-only)
      startup_template=$'#!/bin/bash\n \t\n  # No exec line'
      startup_refusal="No session command in $startup_home/.config/lightxdm/.xinitrc-xfce."
      ;;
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
  if [[ -n "$missing_command" ]]; then
    startup_refusal="Missing command: $missing_command. Install your session"
  fi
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
  if [[ -z "$startup_refusal" && $status -eq 0 && "$log_content" == $'sudo -v\ncopy_dotfiles xfce\nconfigure_pam xfce\ndisable_display_managers' &&
      "$output" == *"lightXDM install complete!"* ]] ||
    [[ "$startup_template_case" == comment-only && $status -eq 1 && "$log_content" == "sudo -v" &&
      "$output" == *"$startup_refusal"* && "$output" != *"Install stopped during"* ]] ||
    [[ -n "$startup_refusal" && $status -eq 1 && "$log_content" == "sudo -v" && "$output" == *"$startup_refusal"* &&
      "$startup_template_case" != comment-only &&
      "$output" == *"Install stopped during check_session_commands; already done: none"* ]]; then
    pass "main checks the selected template's session command ($startup_template_case)"
  else
    fail "main selected template ($startup_template_case, status=$status, log=$log_content, output=$output)"
  fi
done

startup_packages_home="$TMP_DIR/startup_packages_home"
startup_packages_template="$startup_packages_home/.config/lightxdm/.xinitrc-xfce"
mkdir -p "${startup_packages_template%/*}"
printf '#!/bin/bash\n\n  # No session command\n' >"$startup_packages_template"
for startup_mode in dry-run live; do
  startup_args=(--de xfce)
  expected_startup_log="sudo -v"
  if [[ "$startup_mode" == dry-run ]]; then
    startup_args+=(--dry-run)
    expected_startup_log=""
  fi
  : >"$STUB_LOG"
  status=0
  output="$(HOME="$startup_packages_home" run_main_with_stubs "$sudo_pw_dir" "${startup_args[@]}" 2>&1)" || status=$?
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 1 && "$output" == *"No session command in $startup_packages_template."* &&
    "$log_content" == "$expected_startup_log" && ! -e "$startup_packages_home/.local/state/lightxdm/install-pending" ]]; then
    pass "main refuses a comment-only template before packages or pending state ($startup_mode)"
  else
    fail "main comment-only template with packages enabled ($startup_mode, status=$status, log=$log_content, output=$output)"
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
  for syntax_shebang in '' '#!/bin/sh' '#!/usr/bin/env sh' '#!/bin/bash' '#!/usr/bin/bash' '#!/usr/bin/env bash' '#!/bin/bash   ' \
    '#!/bin/bash -l' '#!/usr/bin/env -S bash -e' $'#!\t/usr/bin/env -S bash -e' '#! /bin/bash'; do
    printf '%s\n' ${syntax_shebang:+"$syntax_shebang"} "$syntax_template_body" >"$syntax_template"
    set +e
    # shellcheck disable=SC2016  # expand inside the child shell
    output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)"
    status=$?
    set -e
    syntax_shell=Bash
    [[ -z "$syntax_shebang" || "$syntax_shebang" == *bash* ]] || syntax_shell="sh"
    if [[ $status -eq 1 && "$output" == *"Invalid $syntax_shell syntax in $syntax_template:"* &&
      "$output" == *"syntax error: unexpected end of file"* && "$output" != *$'\n'* &&
      ! -e "$syntax_home/template-executed" ]]; then
      pass "check_template_syntax refuses malformed $syntax_session_type Bash syntax (${syntax_shebang:-no shebang})"
    else
      fail "malformed $syntax_session_type template (${syntax_shebang:-no shebang}, status=$status, output=$output)"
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

  printf 'if true; then' >"$syntax_template"
  if ! output="$(check_template_syntax "$syntax_template" 2>&1)" &&
    [[ "$output" == *"Invalid Bash syntax in $syntax_template:"* ]]; then
    pass "check_template_syntax checks a one-line $syntax_session_type template without a final newline"
  else
    fail "unterminated one-line $syntax_session_type template ($output)"
  fi

  # Other interpreters skip Bash parsing even with the same malformed body.
  printf '%s\n' '#!/bin/dash' "$syntax_template_body" >"$syntax_template"
  set +e
  # shellcheck disable=SC2016  # expand inside the child shell
  output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && -z "$output" && ! -e "$syntax_home/template-executed" ]]; then
    pass "check_template_syntax skips Bash parsing for a non-Bash $syntax_session_type template"
  else
    fail "non-Bash $syntax_session_type template (status=$status, output=$output)"
  fi

  printf '\177ELF\0if true; then\n' >"$syntax_template"
  if output="$(check_template_syntax "$syntax_template" 2>&1)" && [[ -z "$output" ]]; then
    pass "check_template_syntax skips a binary $syntax_session_type launcher"
  else
    fail "binary $syntax_session_type launcher ($output)"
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

  # Extended globs are valid once the template enables them, so parsing must not reject them; sh has none before.
  syntax_results=""
  for syntax_case in '#!/bin/bash|shopt -s extglob' '#!/bin/sh|shopt -s extglob' '|shopt -s extglob' '#!/bin/sh|:'; do
    syntax_shebang="${syntax_case%%|*}"
    # shellcheck disable=SC2016  # expand inside the child shell
    printf '%s\n' ${syntax_shebang:+"$syntax_shebang"} 'printf executed > "$HOME/template-executed"' "${syntax_case#*|}" \
      'case "$XDG_SESSION_TYPE" in @(x11|wayland)) : ;; esac' 'exec dwm' >"$syntax_template"
    status=0
    # shellcheck disable=SC2016  # expand inside the child shell
    output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)" || status=$?
    syntax_results+="$status ${output%%:*};"
  done
  if [[ "$syntax_results" == "0 ;0 ;0 ;1 => Invalid sh syntax in $syntax_template;" && ! -e "$syntax_home/template-executed" ]]; then
    pass "check_template_syntax accepts a valid $syntax_session_type template that uses extended globs"
  else
    fail "extglob $syntax_session_type template ($syntax_results)"
  fi

  # A shell runs plain text without a shebang and without extended globs, which would misread this negated subshell.
  # The BASH_ENV of the caller has such globs and is none of the template's business.
  printf '%s\n' 'if !(case x in y) false ;; esac); then :; fi' 'exec dwm' >"$syntax_template"
  printf '%s\n' 'shopt -s extglob' 'case x in @(x)) ;; esac' >"$syntax_home/bash-env"
  if output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; BASH_ENV="$HOME/bash-env" check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)"; then
    pass "check_template_syntax accepts a negated subshell in a $syntax_session_type template without a shebang"
  else
    fail "negated subshell in a $syntax_session_type template without a shebang ($output)"
  fi

  # Extended globs can come from a file that the template sources, so nothing in the template names them.
  printf '%s\n' '. ~/.config/shell/options' 'case x11 in @(x11|wayland)) : ;; esac' 'exec dwm' >"$syntax_template"
  if output="$(HOME="$syntax_home" bash -c 'source "$1/install.sh"; check_template_syntax "$2"' bash "$REPO_ROOT" "$syntax_template" 2>&1)"; then
    pass "check_template_syntax accepts extended globs in a $syntax_session_type template without a shebang"
  else
    fail "extended globs in a $syntax_session_type template without a shebang ($output)"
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

# Case 43a: custom session templates work with --no-packages in either option order, and without it
for custom_order in packages-first de-first implied; do
  custom_args=(--no-packages --de dwm)
  if [[ "$custom_order" == "de-first" ]]; then
    custom_args=(--de dwm --no-packages)
  elif [[ "$custom_order" == "implied" ]]; then
    custom_args=(--de dwm)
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

# Case 43b: custom ids require a template and the allowed characters
cp "$custom_template_dir/dotfiles/.xinitrc-dwm" "$custom_template_dir/dotfiles/.xinitrc-Dwm"
for custom_rejection in missing-template invalid-id empty-id; do
  custom_args=(--no-packages --de dwm)
  case "$custom_rejection" in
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
output="$(HOME="$custom_wayland_home" run_main_with_stubs "$custom_wayland_bin:$sudo_pw_dir" --dry-run --de sway 2>&1)"
status=$?
set -e
if [[ $status -eq 0 && "$output" == *"Packages: skipped (--no-packages)"* &&
  "$(cat "$STUB_LOG")" != *install_packages* && "$(cat "$STUB_LOG")" != *sudo* &&
  ! -e "$custom_wayland_home/.bash_profile" && ! -e "$custom_wayland_home/.wayland-session" ]]; then
  pass "a preview of a custom Wayland session implies --no-packages"
else
  fail "custom Wayland preview without --no-packages (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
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
    no-exec) wayland_command_content='lightxdm-local-session' ;;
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
echo "# post-install bash edit 3" >"$reinstall_edit_home/.bash_profile"
echo "# post-install xinit edit 3" >"$reinstall_edit_home/.xinitrc"
# Uninstall and reinstall must both keep the two edits already saved.
third_edit_home="$TMP_DIR/home_uninstall_third_edit"
cp -a -- "$reinstall_edit_home" "$third_edit_home"
if TARGET_HOME="$third_edit_home" bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles' _ "$REPO_ROOT" >/dev/null &&
  [[ "$(<"$third_edit_home/.bash_profile")" == "# skel bash_profile" &&
    "$(<"$third_edit_home/.bash_profile.lightxdm-edited")" == "$expected_bash_edit1" &&
    "$(<"$third_edit_home/.bash_profile.lightxdm-edited.1")" == "# post-install bash edit 2" &&
    "$(<"$third_edit_home/.bash_profile.lightxdm-edited.2")" == "# post-install bash edit 3" ]]; then
  pass "uninstall restores .bash_profile and keeps all three saved edits"
else
  fail "uninstall restores .bash_profile and keeps all three saved edits"
fi
(
  export HOME="$reinstall_edit_home"
  export USER="${USER:-testuser}"
  copy_dotfiles "lxqt" 2>/dev/null
)
if [[ "$(cat "$reinstall_edit_home/.bash_profile.lightxdm.bak")" == "# skel bash_profile" ]] &&
  [[ "$(cat "$reinstall_edit_home/.xinitrc.lightxdm.bak")" == "# orig xinitrc" ]] &&
  [[ -f "$reinstall_edit_home/.bash_profile.lightxdm-edited" && "$(cat "$reinstall_edit_home/.bash_profile.lightxdm-edited")" == "$expected_bash_edit1" ]] &&
  [[ -f "$reinstall_edit_home/.xinitrc.lightxdm-edited" && "$(cat "$reinstall_edit_home/.xinitrc.lightxdm-edited")" == "$expected_xinit_edit1" ]] &&
  [[ $no_dup_after_bak_match -eq 1 ]] &&
  [[ -f "$reinstall_edit_home/.bash_profile.lightxdm-edited.1" && "$(cat "$reinstall_edit_home/.bash_profile.lightxdm-edited.1")" == "# post-install bash edit 2" ]] &&
  [[ -f "$reinstall_edit_home/.xinitrc.lightxdm-edited.1" && "$(cat "$reinstall_edit_home/.xinitrc.lightxdm-edited.1")" == "# post-install xinit edit 2" ]] &&
  [[ -f "$reinstall_edit_home/.bash_profile.lightxdm-edited.2" && "$(cat "$reinstall_edit_home/.bash_profile.lightxdm-edited.2")" == "# post-install bash edit 3" ]] &&
  [[ -f "$reinstall_edit_home/.xinitrc.lightxdm-edited.2" && "$(cat "$reinstall_edit_home/.xinitrc.lightxdm-edited.2")" == "# post-install xinit edit 3" ]] &&
  [[ "$(sha256sum < "$reinstall_edit_home/.bash_profile")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.bash_profile")" ]] &&
  [[ "$(sha256sum < "$reinstall_edit_home/.xinitrc")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-lxqt")" ]]; then
  pass "copy_dotfiles saves post-install edits to .lightxdm-edited without clobbering backups or prior saved edits"
else
  fail "copy_dotfiles post-install edits preservation"
fi

# The rollback paths of tests/cases/uninstall.sh Case 17, which also builds what they hold.
uninstall_dir="$TMP_DIR/uninstall"
uninstall_polkit="$uninstall_dir/49-nopasswd.rules"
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
  ln -sfT "$restore_victim" "\$last"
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

# sudo -n cannot ask for the password, so --non-interactive names sudo -v before the wheel advice; $output is the run without it.
set +e
unattended_out="$(run_main_with_stubs "$id_wheel_dev_dir:$sudo_fail_dir" --no-packages --non-interactive --de i3 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" != *"--non-interactive"* && ! -s "$STUB_LOG" &&
  "$unattended_out" == *"Failed to authenticate with sudo."*"--non-interactive never asks for a password: run 'sudo -v' first"*"is not in the 'wheel' group"*"uncomment %wheel"* ]]; then
  pass "main names sudo -v when --non-interactive cannot authenticate, and not without the option"
else
  fail "main --non-interactive sudo advice (status=$status, log=$(<"$STUB_LOG"), without=$output, with=$unattended_out)"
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

# A folder name printed by cd would become the first line of the template list.
cdpath_list="$(cd "$TMP_DIR" && CDPATH=. bash relrepo/tests/template-history.sh --help 2>&1)" || true
if [[ "$cdpath_list" == "Usage: "* ]]; then
  pass "tests/template-history.sh prints no folder name with CDPATH=."
else
  fail "CDPATH=. with tests/template-history.sh (output=$cdpath_list)"
fi

# Case 47: main warns when login shell is not bash (zsh, fish) and leaves bash output unchanged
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
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$HOME/.bash_profile"

set +e
out_zsh="$(USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --de i3 --setup-shell none 2>&1)"
status_zsh=$?
out_fish="$(USER=testuser run_main_with_stubs "$fish_stub_dir:$sudo_pw_dir" --no-packages --de i3 --setup-shell none 2>&1)"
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
  pass "main --setup-shell none warns for non-bash login shells (zsh, fish) and keeps bash closing message unchanged"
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
out_zsh_in="$(HOME="$TMP_DIR/nonbash_zsh_in" ZDOTDIR="$TMP_DIR/nonbash_zsh_in/.config/zsh" USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --de i3 --setup-shell none 2>&1)"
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
  "$out_sh_other" == *"Add the TTY1 auto-start block to ~/.profile (see \"Other login shells\" in $REPO_ROOT/docs/startx-autologin.md)"* ]]; then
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
touch "$zsh_hook_home/.xinitrc" "$fish_hook_home/.xinitrc"
cat >"$zsh_hook_home/.zprofile" <<'EOF'
[[ -z ${DISPLAY:-} && ${XDG_VTNR:-} -eq 1 ]] && exec startx
EOF
cat >"$fish_hook_home/.config/fish/config.fish" <<'EOF'
if status is-login; and test -z "$DISPLAY"; exec startx; end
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
HOME="$zsh_nohook_home" USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --de i3 --setup-shell none >/dev/null 2>&1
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
  "$out_zsh_upd_hook" == *"Nothing changed."* &&
  $status_fish_upd_hook -eq 0 && "$out_fish_upd_hook" != *"WARNING:"* && "$out_fish_upd_hook" != *"--setup-shell"* &&
  "$out_fish_upd_hook" == *"Nothing changed."* &&
  $status_zsh_upd_nohook -eq 0 && "$out_zsh_upd_nohook" == *"WARNING:"* && "$out_zsh_upd_nohook" == *"--setup-shell zsh"* &&
  "$out_zsh_upd_nohook" != *"will auto-start on TTY1"* ]]; then
  pass "reinstall and --update suppress bogus warnings when zsh/fish TTY1 hooks exist while keeping missing-hook warnings"
else
  fail "existing zsh/fish hook reinstall/--update check (zsh=$status_zsh_hook fish=$status_fish_hook upd_zsh=$status_zsh_upd_hook upd_fish=$status_fish_upd_hook upd_nohook=$status_zsh_upd_nohook | $out_zsh_hook | $out_fish_hook | $out_zsh_upd_hook | $out_fish_upd_hook | $out_zsh_upd_nohook)"
fi

# lightXDM leaves a start block of the user's own as it is, also with --setup-shell. When that block never runs what starts the
# chosen desktop, the end of the install says so and how to get lightXDM's block, and promises no start. It judges no ~/.zprofile
# where a zshenv file sets ZDOTDIR: zsh reads another one then, and the end of the install says how lightXDM finds it.
own_block_report=""
mkdir -p "$TMP_DIR/own_block_zdot" "$TMP_DIR/new_block_zdot"
printf 'exec startx\n' >"$TMP_DIR/own_block_zdot/.zprofile"
printf 'ZDOTDIR=~/.config/zsh\n' | tee "$TMP_DIR/own_block_zdot/.zshenv" >"$TMP_DIR/new_block_zdot/.zshenv"
printf 'if status is-login; exec ~/.wayland-session; end\n' >"$fish_hook_home/.config/fish/config.fish"
for own_block_row in "$zsh_stub_dir|$zsh_hook_home|gnome||~/.wayland-session|zsh" \
  "$zsh_stub_dir|$zsh_hook_home|gnome|--setup-shell zsh|~/.wayland-session|zsh" "$fish_stub_dir|$fish_hook_home|i3||startx|fish" \
  "$zsh_stub_dir|$TMP_DIR/own_block_zdot|gnome|||zsh" "$zsh_stub_dir|$TMP_DIR/new_block_zdot|gnome|--setup-shell zsh||zsh"; do
  IFS='|' read -r own_block_stub own_block_home own_block_de own_block_args own_block_runs own_block_shell <<<"$own_block_row"
  read -ra own_block_argv <<<"$own_block_args"
  own_block_rc=0
  own_block_out="$(HOME="$own_block_home" USER=testuser run_main_with_stubs "$own_block_stub:$sudo_pw_dir" \
    --no-packages --de "$own_block_de" "${own_block_argv[@]}" 2>&1)" || own_block_rc=$?
  own_block_note="(your own start block there never runs $own_block_runs, which starts $own_block_de; remove that block, then run '$CMD_INSTALL --setup-shell $own_block_shell')"
  if [[ -z "$own_block_runs" ]]; then
    own_block_note="$own_block_home/.zshenv sets ZDOTDIR, so zsh reads another .zprofile than ~/.zprofile — export ZDOTDIR in that file, log in again, then run: $CMD_INSTALL --setup-shell zsh"
    [[ $own_block_rc -eq 0 && "$own_block_out" != *"your own start block there"* && "$own_block_out" != *"will auto-start on TTY1"* &&
      "$own_block_out" == *"- Add the TTY1 auto-start block to \$ZDOTDIR/.zprofile ($own_block_note), then reboot"* ]] ||
      own_block_report+=" [$own_block_row rc=$own_block_rc out=$own_block_out]"
    continue
  fi
  [[ $own_block_rc -eq 0 && "$own_block_out" == *"WARNING: Login shell for testuser is "*"$own_block_note."* &&
    "$own_block_out" == *"- Add the TTY1 auto-start block to "*"$own_block_note, then reboot"* &&
    "$own_block_out" != *"will auto-start on TTY1"* ]] || own_block_report+=" [$own_block_row rc=$own_block_rc out=$own_block_out]"
done
if [[ -z "$own_block_report" ]]; then
  pass "an install names a zsh or fish start block of the user's own that never runs what starts the chosen desktop"
else
  fail "own start block that never runs the chosen desktop:$own_block_report"
fi

# The start block of v1.1.0 ignores the start delay and crash window. Setting one still works but says so.
# The update summary reports changes and the settings commands explain how to use them.
old_block_home="$TMP_DIR/old_block_home"
old_block_note="Note: ~/.bash_profile does not read ~/.config/lightxdm/"
old_block_report=""
mkdir -p "$old_block_home"
old_block_set() {
  env -u SUDO_USER HOME="$old_block_home" USER=testuser PATH="$1:$sudo_hard_fail_dir:$PATH" \
    bash "$REPO_ROOT/install.sh" "${@:2}" 2>&1 </dev/null
}
write_v110_bash_profile "$old_block_home/v110"
printf 'export EDITOR=vim\n' >>"$old_block_home/v110"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$old_block_home/current"
cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$old_block_home/.xinitrc"
for old_block_case in "note|$bash_stub_dir|v110" "quiet|$bash_stub_dir|current" "quiet|$zsh_stub_dir|v110" "quiet|$fish_stub_dir|v110"; do
  IFS='|' read -r old_block_want old_block_stub old_block_file <<<"$old_block_case"
  cp -- "$old_block_home/$old_block_file" "$old_block_home/.bash_profile"
  for old_block_row in "autostart-delay|5|off" "crash-window|60|default"; do
    IFS='|' read -r old_block_name old_block_value old_block_reset <<<"$old_block_row"
    for old_block_args in "$old_block_value --dry-run" "$old_block_value" "$old_block_reset"; do
      read -ra old_block_argv <<<"$old_block_args"
      old_block_rc=0
      old_block_out="$(old_block_set "$old_block_stub" "--$old_block_name" "${old_block_argv[@]}")" || old_block_rc=$?
      old_block_got=quiet
      [[ "$old_block_out" != *"$old_block_note"* ]] || old_block_got=note
      old_block_expect=quiet
      if [[ "$old_block_args" == "$old_block_value" ]]; then
        old_block_expect="$old_block_want"
        [[ "$(cat "$old_block_home/.config/lightxdm/$old_block_name")" == "$old_block_value" ]] || old_block_rc="unset"
      fi
      if [[ $old_block_rc != 0 || $old_block_got != "$old_block_expect" ]] ||
        [[ $old_block_got == note && ( "$old_block_out" != *"$old_block_note$old_block_name yet"*"$CMD_INSTALL --update ("*"$CMD_INSTALL --dotfile-updates interactive"*"--recover --de <id>; <id> is the installed desktop)"* ||
          "$old_block_out" == *"--dotfile-updates accept"* ) ]]; then
        old_block_report+=" [$old_block_case --$old_block_name $old_block_args: rc=$old_block_rc out=$old_block_out]"
      fi
    done
  done
done
# Without saved install choices the command in the note, with the desktop filled in, gives a file that reads the setting.
old_block_rec="$TMP_DIR/old_block_recover"
mkdir -p "$old_block_rec"
cp -- "$old_block_home/v110" "$old_block_rec/.bash_profile"
old_block_out="$(old_block_home="$old_block_rec" old_block_set "$bash_stub_dir" --autostart-delay 5)" || old_block_report+=" [setting before --recover failed]"
old_block_cmd="${old_block_out##*run instead: }"
old_block_cmd="${old_block_cmd%%; <id> is*}"
old_block_rc=0
old_block_out="$(env -u SUDO_USER HOME="$old_block_rec" USER=testuser PATH="$bash_stub_dir:$sudo_hard_fail_dir:$PATH" \
  bash -c "${old_block_cmd//<id>/i3}" 2>&1 </dev/null)" || old_block_rc=$?
if [[ $old_block_rc -ne 0 || "$old_block_cmd" != *" --recover --de <id>" ]] || ! grep -Fq autostart-delay "$old_block_rec/.bash_profile"; then
  old_block_report+=" [printed command: $old_block_cmd: rc=$old_block_rc out=$old_block_out]"
fi
set +e
HOME="$old_block_home" USER=testuser run_main_with_stubs "$bash_stub_dir:$sudo_pw_dir" --no-packages --de i3 >/dev/null 2>&1
set -e
mkdir -p "$old_block_home/.config/lightxdm"
printf '5\n' >"$old_block_home/.config/lightxdm/autostart-delay"
printf '%s\n' "$((EUID + 2000))" >"$TMP_DIR/old_block_owner"
chmod 644 "$TMP_DIR/old_block_owner"
printf 'export EDITOR=vim\n' >>"$old_block_home/current"
for old_block_case in "v110|$MACHINE_OWNER_FILE" "current|$MACHINE_OWNER_FILE" \
  "v110|$TMP_DIR/old_block_owner" "current|$TMP_DIR/old_block_owner"; do
  IFS='|' read -r old_block_file old_block_owner <<<"$old_block_case"
  cp -- "$old_block_home/$old_block_file" "$old_block_home/.bash_profile"
  old_block_rc=0
  old_block_out="$(MACHINE_OWNER_FILE="$old_block_owner" run_hook_upd_with_stubs "$bash_stub_dir:$sudo_pw_dir" "$old_block_home" --update 2>&1)" || old_block_rc=$?
  if [[ $old_block_rc -ne 0 || "$old_block_out" != *"Nothing changed."* ||
    "$old_block_out" == *"TTY1 auto-start waits 5 s for a key press"* ||
    "$old_block_out" == *"${old_block_note}autostart-delay yet"* ]]; then
    old_block_report+=" [update $old_block_case: rc=$old_block_rc out=$old_block_out]"
  fi
done
for old_block_owner in "$MACHINE_OWNER_FILE" "$TMP_DIR/old_block_owner"; do
  rm -f "$old_block_home/.bash_profile"
  for old_block_state in missing "missing TTY1 trigger" "symlink to a file" symlink; do
    case "$old_block_state" in
      "missing TTY1 trigger") printf 'export EDITOR=vim\n' >"$old_block_home/.bash_profile" ;;
      symlink*)
        old_block_path="$old_block_home/.bash_profile"
        printf 'export EDITOR=vim\n' >"$old_block_home/mine"
        ln -sf missing "$old_block_path"
        [[ "$old_block_state" == symlink ]] || ln -sf mine "$old_block_path"
        ;;
    esac
    if old_block_out="$(MACHINE_OWNER_FILE="$old_block_owner" run_hook_upd_with_stubs "$bash_stub_dir:$sudo_pw_dir" \
      "$old_block_home" --update 2>&1)" &&
      [[ "$old_block_out" == *"Nothing changed."*"Checking the setup ("*"$CMD_INSTALL --recover"* &&
        "$old_block_out" != *"will auto-start on TTY1"* && "$old_block_out" != *"start automatically on TTY1"* &&
        "$old_block_out" != *"key press"* && "$old_block_out" != *"autostart-delay"* ]]; then
      pass "the update's doctor checks suggest --recover for Bash ($old_block_state, owner record $old_block_owner)"
    else
      fail "the update's doctor checks suggest --recover for Bash ($old_block_state, owner record $old_block_owner, out=$old_block_out)"
    fi
  done
done
if old_block_out="$(old_block_set "$bash_stub_dir" --recover)" && [[ ! -L "$old_block_home/.bash_profile" ]] &&
  cmp -s "$REPO_ROOT/dotfiles/.bash_profile" "$old_block_home/.bash_profile"; then
  pass "--recover replaces a dangling Bash profile link with the shipped file"
else
  fail "--recover on a dangling Bash profile link (out=$old_block_out)"
fi
ln -sf v110 "$old_block_home/.bash_profile"
cp "$old_block_home/current" "$old_block_home/.bash_profile.lightxdm-new"
if old_block_out="$(run_hook_upd_with_stubs "$bash_stub_dir:$sudo_pw_dir" "$old_block_home" --update 2>&1)" &&
  [[ "$old_block_out" == *"Nothing changed."*"Pending dotfile updates"*"for links, compare and merge by hand"* &&
    "$old_block_out" != *"--dotfile-updates accept"* && "$old_block_out" != *"or accept/dismiss/interactive"* ]]; then
  pass "--update suggests a manual merge for a linked Bash profile"
else
  fail "--update advice for a linked Bash profile (out=$old_block_out)"
fi
rm -f "$old_block_home/.bash_profile" "$old_block_home/.bash_profile.lightxdm-new"
# A ~/.bash_profile that never reads the session journal gets the note too, but not in a preview: an install may replace it.
printf 'export EDITOR=vim\n' >"$old_block_home/.bash_profile"
for old_block_args in "on --dry-run" "on"; do
  read -ra old_block_argv <<<"$old_block_args"
  old_block_rc=0
  old_block_out="$(old_block_set "$bash_stub_dir" --session-journal "${old_block_argv[@]}")" || old_block_rc=$?
  old_block_got=quiet
  [[ "$old_block_out" != *"$old_block_note"* ]] || old_block_got=note
  old_block_expect=note
  [[ "$old_block_args" != *--dry-run ]] || old_block_expect=quiet
  if [[ $old_block_rc -ne 0 || $old_block_got != "$old_block_expect" ]]; then
    old_block_report+=" [--session-journal $old_block_args: rc=$old_block_rc out=$old_block_out]"
  fi
done
if [[ -z "$old_block_report" ]]; then
  pass "settings commands warn about an older Bash profile and the update reports changes"
else
  fail "settings that an old ~/.bash_profile does not read:$old_block_report"
fi

# With two waiting copies the Bash remedy lets the user adopt only the new start block.
cp -- "$old_block_home/v110" "$old_block_home/.bash_profile"
printf '# my launcher edit\n' >>"$old_block_home/.xinitrc"
cp -- "$old_block_home/.xinitrc" "$old_block_home/launcher"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$old_block_home/.bash_profile.lightxdm-new"
cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$old_block_home/.xinitrc.lightxdm-new"
if old_block_out="$(old_block_set "$bash_stub_dir" --autostart-delay 5)" &&
  [[ "$old_block_out" == *"${old_block_note}autostart-delay yet"*"$CMD_INSTALL --dotfile-updates interactive"*"adopt only ~/.bash_profile"* &&
    "$old_block_out" != *"--dotfile-updates accept"* ]] &&
  HOME="$old_block_home" run_dotfile_updates interactive <<< $'a\ns' >/dev/null 2>&1 &&
  cmp -s "$REPO_ROOT/dotfiles/.bash_profile" "$old_block_home/.bash_profile" &&
  cmp -s "$old_block_home/launcher" "$old_block_home/.xinitrc" &&
  [[ -f "$old_block_home/.xinitrc.lightxdm-new" ]]; then
  pass "the old Bash block remedy lets the user adopt only ~/.bash_profile and skip a waiting launcher"
else
  fail "old Bash block remedy with a waiting launcher (out=$old_block_out)"
fi

# The same for the zsh and fish start blocks of the v1.1.0 guide and for a start of the user's own. The note names the file and
# the way on, which leads to a hook that reads the setting; a file that reads it or starts nothing gets no note.
old_hook_home="$TMP_DIR/old_hook_home"
old_hook_report=""
mkdir -p "$old_hook_home/blocks" "$old_hook_home/.config/fish"
cat >"$old_hook_home/blocks/zsh.guide" <<'EOF'
if [[ -o interactive && -z $DISPLAY && -z $WAYLAND_DISPLAY && $(tty) == /dev/tty1 && ! -e ~/.config/lightxdm/no-autostart ]]; then
  export PATH="$HOME/.local/bin:$PATH"
  if [[ -f ~/.wayland-session && -x ~/.wayland-session ]]; then
    exec ~/.wayland-session
  elif command -v startx >/dev/null 2>&1; then
    exec startx
  fi
fi
EOF
cat >"$old_hook_home/blocks/fish.guide" <<'EOF'
if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and not test -e ~/.config/lightxdm/no-autostart
  set -gx PATH $HOME/.local/bin $PATH
  if test -f ~/.wayland-session; and test -x ~/.wayland-session
    exec ~/.wayland-session
  else if command -q startx
    exec startx
  end
end
EOF
old_hook_run() {
  run_hook_upd_with_stubs "$old_hook_stub:$sudo_pw_dir" "$old_hook_home" "$@" 2>&1
}
for old_hook_shell in zsh fish; do
  if [[ "$old_hook_shell" == zsh ]]; then
    old_hook_stub="$zsh_stub_dir" old_hook_file=.zprofile
  else
    old_hook_stub="$fish_stub_dir" old_hook_file=.config/fish/config.fish
  fi
  printf 'exec startx\n' >"$old_hook_home/blocks/$old_hook_shell.own"
  printf 'echo hello\n' >"$old_hook_home/blocks/$old_hook_shell.none"
  bash "$REPO_ROOT/install.sh" --shell-snippet "$old_hook_shell" >"$old_hook_home/blocks/$old_hook_shell.snippet"
  for old_hook_case in guide own none snippet managed; do
    rm -rf "$old_hook_home/.config/lightxdm"
    if [[ "$old_hook_case" == managed ]]; then
      # --setup-shell replaces its own old block, but refuses one that has lost its end.
      for old_hook_end in "" "$SHELL_HOOK_END"; do
        printf '%s\n' "$SHELL_HOOK_BEGIN" 'exec startx' ${old_hook_end:+"$old_hook_end"} >"$old_hook_home/$old_hook_file"
        old_hook_note="run: $CMD_INSTALL --setup-shell $old_hook_shell"
        [[ -n "$old_hook_end" ]] || old_hook_note="remove the start block there, then $old_hook_note"
        # The name of a variable of the program in the environment changes nothing.
        if ! old_hook_out="$(preview_setup_shell="$old_hook_shell" old_hook_run --crash-window 60 --dry-run)" ||
          [[ "$old_hook_out" != *"To get the current start block, $old_hook_note"* ]]; then
          old_hook_report+=" [$old_hook_shell old managed block, end '$old_hook_end': $old_hook_out]"
        fi
      done
      # An install renews the block first, so neither its preview nor the run says that the file lacks the setting.
      for old_hook_row in "--dry-run --setup-shell none|note" "--dry-run|would update managed block in" "|Updated lightXDM shell hook"; do
        read -r -a old_hook_args <<<"${old_hook_row%%|*}"
        old_hook_rc=0
        old_hook_out="$(HOME="$old_hook_home" USER=testuser run_main_with_stubs "$old_hook_stub:$sudo_pw_dir" --no-packages --de i3 \
          --crash-window 60 "${old_hook_args[@]}" 2>&1)" || old_hook_rc=$?
        if [[ "$old_hook_row" == *"|note" ]]; then
          [[ "$old_hook_out" == *"does not read ~/.config/lightxdm/crash-window yet"* ]] || old_hook_rc="no note"
        else
          [[ "$old_hook_out" == *"${old_hook_row#*|}"* && "$old_hook_out" != *"does not read"* ]] || old_hook_rc="note"
        fi
        [[ "$old_hook_rc" == 0 ]] || old_hook_report+=" [$old_hook_shell old managed block, install $old_hook_row: rc=$old_hook_rc out=$old_hook_out]"
      done
      rm -f -- "$old_hook_home/.config/lightxdm/crash-window"
      old_hook_run --setup-shell "$old_hook_shell" >/dev/null || old_hook_report+=" [$old_hook_shell --setup-shell failed]"
    else
      cp -- "$old_hook_home/blocks/$old_hook_shell.$old_hook_case" "$old_hook_home/$old_hook_file"
    fi
    for old_hook_row in "autostart-delay|5|--dry-run" "autostart-delay|5" "crash-window|60|--dry-run" "crash-window|60" "session-journal|on|--dry-run" "session-journal|on" "session-journal|off"; do
      IFS='|' read -r old_hook_name old_hook_value old_hook_preview <<<"$old_hook_row"
      old_hook_note="Note: ~/$old_hook_file does not read ~/.config/lightxdm/$old_hook_name yet, so TTY1 logins ignore this setting. To get the current start block, remove the start block there, then run: $CMD_INSTALL --setup-shell $old_hook_shell"
      old_hook_rc=0
      old_hook_out="$(old_hook_run "--$old_hook_name" "$old_hook_value" ${old_hook_preview:+"$old_hook_preview"})" || old_hook_rc=$?
      case "$old_hook_case-$old_hook_value" in
        guide-off | own-off) [[ "$old_hook_out" != *"does not read"* ]] || old_hook_rc="note" ;;
        guide-* | own-*) [[ "$old_hook_out" == *"$old_hook_note"* ]] || old_hook_rc="no note" ;;
        *) [[ "$old_hook_out" != *"does not read"* ]] || old_hook_rc="note" ;;
      esac
      case "$old_hook_value$old_hook_preview" in
        *--dry-run | off) [[ ! -e "$old_hook_home/.config/lightxdm/$old_hook_name" ]] || old_hook_rc="set" ;;
        on) [[ -f "$old_hook_home/.config/lightxdm/$old_hook_name" ]] || old_hook_rc="unset" ;;
        *) [[ "$(cat "$old_hook_home/.config/lightxdm/$old_hook_name")" == "$old_hook_value" ]] || old_hook_rc="unset" ;;
      esac
      [[ "$old_hook_rc" == 0 ]] || old_hook_report+=" [$old_hook_shell $old_hook_case --$old_hook_row: rc=$old_hook_rc out=$old_hook_out]"
    done
    # --setup-shell keeps a start that is not the managed block and names the step that brings that one.
    cp -- "$old_hook_home/$old_hook_file" "$old_hook_home/blocks/before"
    for old_hook_preview in --dry-run ""; do
      # Without its shell the old block cannot be told from other code: that refusal has its own row.
      [[ "$old_hook_case" != guide ]] || command -v "$old_hook_shell" >/dev/null 2>&1 || continue
      old_hook_note="leaving untouched. It is not lightXDM's managed block. To let lightXDM start the desktop, remove your own TTY1 start block there, then run --setup-shell again."
      [[ -z "$old_hook_preview" ]] || old_hook_note="${old_hook_note/leaving untouched/(leaving untouched)}"
      old_hook_rc=0
      old_hook_out="$(old_hook_run --setup-shell auto ${old_hook_preview:+"$old_hook_preview"})" || old_hook_rc=$?
      case "$old_hook_case" in
        none) [[ "$old_hook_out" != *"not lightXDM's managed block"* ]] || old_hook_rc="note" ;;
        managed) [[ "$old_hook_out" == *"already up to date in "* && "$old_hook_out" != *"not lightXDM's managed block"* ]] || old_hook_rc="note" ;;
        *) [[ "$old_hook_out" == *"$old_hook_note"* ]] || old_hook_rc="no step" ;;
      esac
      [[ "$old_hook_case$old_hook_preview" == none ]] || cmp -s -- "$old_hook_home/$old_hook_file" "$old_hook_home/blocks/before" || old_hook_rc="changed"
      [[ "$old_hook_rc" == 0 ]] || old_hook_report+=" [$old_hook_shell $old_hook_case --setup-shell $old_hook_preview: rc=$old_hook_rc out=$old_hook_out]"
    done
    cp -- "$old_hook_home/blocks/before" "$old_hook_home/$old_hook_file"
    # An install leaves a start of the user's own alone, so its preview keeps the note.
    if [[ "$old_hook_case" == @(guide|own) ]]; then
      old_hook_rc=0
      old_hook_out="$(HOME="$old_hook_home" USER=testuser run_main_with_stubs "$old_hook_stub:$sudo_pw_dir" --no-packages --de i3 \
        --crash-window 60 --setup-shell "$old_hook_shell" --dry-run 2>&1)" || old_hook_rc=$?
      [[ $old_hook_rc -eq 0 && "$old_hook_out" == *"Note: ~/$old_hook_file does not read ~/.config/lightxdm/crash-window yet"* ]] ||
        old_hook_report+=" [$old_hook_shell $old_hook_case install preview: rc=$old_hook_rc out=$old_hook_out]"
    fi
    old_hook_rc=0
    old_hook_out="$(HOME="$old_hook_home" USER=testuser run_main_with_stubs "$old_hook_stub:$sudo_pw_dir" --no-packages --de i3 2>&1)" || old_hook_rc=$?
    old_hook_got=neither
    [[ "$old_hook_out" != *"TTY1 auto-start waits 5 s for a key press"* ]] || old_hook_got=waits
    [[ "$old_hook_out" != *"Note: ~/$old_hook_file does not read ~/.config/lightxdm/autostart-delay yet"* ]] || old_hook_got="note${old_hook_got#neither}"
    old_hook_expect=waits
    [[ "$old_hook_case" != @(guide|own) ]] || old_hook_expect=note
    if [[ $old_hook_rc -ne 0 || "$old_hook_got" != "$old_hook_expect" ]]; then
      old_hook_report+=" [$old_hook_shell $old_hook_case summary: rc=$old_hook_rc got=$old_hook_got out=$old_hook_out]"
    fi
  done
done
# --setup-shell refuses a link, so for a start behind one the note names what works there.
for old_hook_shell in zsh fish; do
  old_hook_stub="$zsh_stub_dir" old_hook_file=.zprofile
  [[ "$old_hook_shell" == zsh ]] || old_hook_stub="$fish_stub_dir" old_hook_file=.config/fish/config.fish
  rm -f -- "$old_hook_home/$old_hook_file"
  ln -s "$old_hook_home/blocks/linked" "$old_hook_home/$old_hook_file"
  for old_hook_case in own none snippet; do
    cp -- "$old_hook_home/blocks/$old_hook_shell.$old_hook_case" "$old_hook_home/blocks/linked"
    for old_hook_row in "autostart-delay|5|--dry-run" "autostart-delay|5" "crash-window|60" "session-journal|on"; do
      IFS='|' read -r old_hook_name old_hook_value old_hook_preview <<<"$old_hook_row"
      old_hook_note="Note: ~/$old_hook_file does not read ~/.config/lightxdm/$old_hook_name yet, so TTY1 logins ignore this setting. To get the current start block, remove any TTY1 start block of your own from the file behind the link, then add the output of '$CMD_INSTALL --shell-snippet $old_hook_shell' there (or replace the link with a real file or folder and run '$CMD_INSTALL --setup-shell $old_hook_shell')"
      old_hook_rc=0
      old_hook_out="$(old_hook_run "--$old_hook_name" "$old_hook_value" ${old_hook_preview:+"$old_hook_preview"})" || old_hook_rc=$?
      if [[ "$old_hook_case" == own ]]; then
        [[ "$old_hook_out" == *"$old_hook_note"* ]] || old_hook_rc="no note"
      else
        [[ "$old_hook_out" != *"does not read"* ]] || old_hook_rc="note"
      fi
      [[ "$old_hook_rc" == 0 ]] || old_hook_report+=" [linked $old_hook_shell $old_hook_case --$old_hook_row: rc=$old_hook_rc out=$old_hook_out]"
    done
  done
  rm -f -- "$old_hook_home/$old_hook_file"
done
# --setup-shell cannot help with a file outside the home folder.
mkdir -p "$TMP_DIR/old_hook_zdot"
printf 'exec startx\n' | tee "$TMP_DIR/old_hook_zdot/.zprofile" >"$old_hook_home/.zprofile"
old_hook_stub="$zsh_stub_dir"
old_hook_out="$(ZDOTDIR="$TMP_DIR/old_hook_zdot" old_hook_run --autostart-delay 5)" || old_hook_report+=" [outside home failed]"
[[ "$old_hook_out" != *"does not read"* ]] || old_hook_report+=" [outside home: out=$old_hook_out]"
if [[ -z "$old_hook_report" ]]; then
  pass "--autostart-delay, --crash-window, --session-journal and the install summary say when a zsh or fish start block does not read the setting, and --setup-shell names the step"
else
  fail "settings that a zsh or fish start block does not read:$old_hook_report"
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
  ln -s "$READY_LOGINCTL" "$snippet_dir/bin/"
  # Reaching after-source proves the login shell survived. With a terminal attached, an interactive shell stops itself for
  # good outside the foreground process group, where timeout puts it without --foreground, and it ignores SIGTERM.
  # shellcheck disable=SC2016  # expand inside the child shell
  case "$snippet_shell" in
    bash) snippet_args=(--noprofile --norc -i +m -c 'source "$1"; : > "$HOME/after-source"' bash) ;;
    zsh) snippet_args=(-f -o interactive +m -c 'source "$1"; : > "$HOME/after-source"' zsh) ;;
    fish) snippet_args=(--no-config -l -i -c 'source $argv[1]; touch $HOME/after-source') ;;
  esac
  run_tty1_snippet() {
    snippet_status=0
    timeout --foreground -k 1 5 env -i -C "$case_home" HOME="$case_home" PATH="${1:-$snippet_dir/bin:/usr/bin:/bin}" TERM=dumb \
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
        snippet_hint_cmd="bash install.sh" snippet_hint_note=" (type install.sh commands in the lightXDM folder)"
        if PATH="$snippet_dir/bin:/usr/bin:/bin" command -v lightxdm-install >/dev/null 2>&1; then
          snippet_hint_cmd="lightxdm-install" snippet_hint_note=""
        fi
        if [[ $snippet_status -eq 0 && -f "$case_home/after-source" &&
          ! -e "$case_home/session-started" && ! -e "$case_home/startx-started" && ! -e "$attempts" ]] &&
          grep -Fxq "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $snippet_hint_cmd --doctor; restore and resume: $snippet_hint_cmd --recover; read the crash log: $snippet_hint_cmd --session-log; resume without restoring dotfiles: $snippet_hint_cmd --resume-autostart$snippet_hint_note" \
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

  # Without lightxdm-install on PATH every hint names commands that run as printed in the lightXDM folder. One home goes
  # through all three hints. The folder on PATH holds no startx and no lightxdm-install of the host.
  snippet_hint_bin="$snippet_dir/hint-bin"
  mkdir -p "$snippet_hint_bin"
  cp "$snippet_dir/bin/tty" "$snippet_hint_bin/"
  for utility in flock mkdir mktemp mv rm stat touch; do
    ln -s "$(command -p -v "$utility")" "$snippet_hint_bin/"
  done
  snippet_hint_detail=""
  for snippet_hint_cmd in "bash install.sh" lightxdm-install; do
    snippet_hint_note=" (type install.sh commands in the lightXDM folder)"
    if [[ "$snippet_hint_cmd" == lightxdm-install ]]; then
      snippet_hint_note=""
      printf '#!/bin/sh\nexit 0\n' >"$snippet_hint_bin/lightxdm-install"
      chmod 755 "$snippet_hint_bin/lightxdm-install"
    fi
    case_home="$snippet_dir/hint-${snippet_hint_cmd##* }/home"
    snippet_state="$case_home/state"
    attempts="$case_home/state/lightxdm/startx-attempts"
    mkdir -p "$case_home/.local/bin" "${attempts%/*}"
    snippet_hint_all="Diagnose: $snippet_hint_cmd --doctor; restore and resume: $snippet_hint_cmd --recover; read the crash log: $snippet_hint_cmd --session-log; resume without restoring dotfiles: $snippet_hint_cmd --resume-autostart$snippet_hint_note"
    for snippet_case in no-launcher third-crash paused; do
      case "$snippet_case" in
        no-launcher) snippet_hint_want="TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $snippet_hint_cmd --doctor$snippet_hint_note" ;;
        third-crash)
          snippet_hint_want="TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume. $snippet_hint_all"
          printf '#!/bin/sh\nexit 1\n' >"$case_home/.local/bin/startx"
          chmod 755 "$case_home/.local/bin/startx"
          printf -v snippet_now '%(%s)T' -1
          printf '%s\n' "$((snippet_now - 3))" "$((snippet_now - 2))" "$((snippet_now - 1))" >"$attempts"
          ;;
        paused) snippet_hint_want="TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). $snippet_hint_all" ;;
      esac
      rm -f "$case_home/after-source"
      run_tty1_snippet "$snippet_hint_bin"
      snippet_hint_got="$(grep -h 'TTY1 auto-start' "$case_home/out" "$case_home/err" || true)"
      if [[ $snippet_status -ne 0 || ! -f "$case_home/after-source" || "$snippet_hint_got" != "$snippet_hint_want" ]]; then
        snippet_hint_detail+=" [$snippet_hint_cmd $snippet_case status=$snippet_status out=$(<"$case_home/out") err=$(<"$case_home/err")]"
      fi
    done
  done
  snippet_title="$snippet_shell TTY1 hints name commands that run as printed, from a clone and from the package"
  if [[ -z "$snippet_hint_detail" ]]; then
    pass "$snippet_title"
  else
    fail "$snippet_title:$snippet_hint_detail"
  fi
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
  ln -s "$READY_LOGINCTL" "$zsh_bin/"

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

  zsh_clone_note=" (type install.sh commands in the lightXDM folder)"
  zsh_host_cmd="bash install.sh" zsh_host_note="$zsh_clone_note"
  if PATH="$zsh_bin:/usr/bin:/bin" command -v lightxdm-install >/dev/null 2>&1; then
    zsh_host_cmd="lightxdm-install" zsh_host_note=""
  fi
  zsh_pause_msg="TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $zsh_host_cmd --doctor; restore and resume: $zsh_host_cmd --recover; read the crash log: $zsh_host_cmd --session-log; resume without restoring dotfiles: $zsh_host_cmd --resume-autostart$zsh_host_note"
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

  zsh_pause_msg_60="TTY1 auto-start paused: the session was started 3 times within 60s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $zsh_host_cmd --doctor; restore and resume: $zsh_host_cmd --recover; read the crash log: $zsh_host_cmd --session-log; resume without restoring dotfiles: $zsh_host_cmd --resume-autostart$zsh_host_note"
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
  for zsh_paused_cmd in "bash install.sh" lightxdm-install; do
    zsh_paused_note="$zsh_clone_note"
    if [[ "$zsh_paused_cmd" == lightxdm-install ]]; then
      zsh_paused_note=""
      printf '#!/bin/sh\nexit 0\n' >"$zsh_hint_bin/lightxdm-install"
      chmod 755 "$zsh_hint_bin/lightxdm-install"
    fi
    run_zsh_hint_probe /dev/tty1 "" "" 1
    zsh_paused_want="TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $zsh_paused_cmd --doctor; restore and resume: $zsh_paused_cmd --recover; read the crash log: $zsh_paused_cmd --session-log; resume without restoring dotfiles: $zsh_paused_cmd --resume-autostart$zsh_paused_note"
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
  for zsh_nolaunch_cmd in "bash install.sh" lightxdm-install; do
    zsh_nolaunch_note="$zsh_clone_note"
    if [[ "$zsh_nolaunch_cmd" == lightxdm-install ]]; then
      zsh_nolaunch_note=""
      printf '#!/bin/sh\nexit 0\n' >"$zsh_hint_bin/lightxdm-install"
      chmod 755 "$zsh_hint_bin/lightxdm-install"
    fi
    run_zsh_hint_probe /dev/tty1 "" "" 1
    zsh_nolaunch_want="TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $zsh_nolaunch_cmd --doctor$zsh_nolaunch_note"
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
  grep -Fq 'Diagnose: $cmd --doctor; restore and resume: $cmd --recover; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart' "$zsh_snippet_check"; then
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
  grep -Fq 'Diagnose: $cmd --doctor; restore and resume: $cmd --recover; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart' "$fish_snippet_check" &&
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
# The fish block says what .bash_profile says. Its helper runs in bash -c '...', where \n is \\n and a quote is '\'';
# a message is the quoted text after the "%s\n" of a printf call, or the format itself.
hook_messages() {
  sed -n -e "s/'\\\\''/'/g" -e 's/\\\\n/\\n/g' -e 's/^[[:blank:]]*printf \("%s\\n" \)\{0,1\}"\([^"]*\)".*/\2/p' -- "$1" | LC_ALL=C sort
}
hook_messages "$REPO_ROOT/dotfiles/.bash_profile" >"$TMP_DIR/messages_bash"
hook_messages "$fish_snippet_check" >"$TMP_DIR/messages_fish"
messages_bash_count="$(wc -l <"$TMP_DIR/messages_bash")"
messages_fish_count="$(wc -l <"$TMP_DIR/messages_fish")"
if ((messages_bash_count >= 4 && messages_fish_count >= 4)) && cmp -s -- "$TMP_DIR/messages_bash" "$TMP_DIR/messages_fish"; then
  pass "the fish TTY1 start block prints the messages of .bash_profile"
else
  fail "the messages of the fish TTY1 start block ($messages_fish_count) and of .bash_profile ($messages_bash_count) differ:"$'\n'"$(
    diff -- "$TMP_DIR/messages_bash" "$TMP_DIR/messages_fish" 2>&1)"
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
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$paused_home/.bash_profile"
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
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$paused_odd_home/.bash_profile"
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

# The install that moves the password prompt to TTY1 warns once when the console keymap does not fit the desktop. No warning
# for a keymap that fits, for --update, for an account that does not own the login, and for a TTY1 without a password prompt.
keymap_dir="$TMP_DIR/summary keymap"
mkdir -p "$keymap_dir/home/.config/lightxdm" "$AUTOLOGIN_DROPIN_DIR"
printf 'KEYMAP=us\n' >"$keymap_dir/us.conf"
printf 'KEYMAP=de-latin1\n' >"$keymap_dir/de.conf"
printf 'Section "InputClass"\n  Option "XkbLayout" "de"\nEndSection\n' >"$keymap_dir/x11.conf"
printf '[Layout]\nLayoutList=de\n' >"$keymap_dir/kxkbrc"
printf '#!/bin/sh\nexec true\n' >"$keymap_dir/home/.config/lightxdm/.wayland-session-mywl"
printf '%s\n' "$((EUID + 2000))" >"$keymap_dir/other-owner"
keymap_want="=> WARNING: You type the password on TTY1 with the console keymap: console keymap 'us' differs from desktop layout 'de'"
keymap_want+=" — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"
keymap_report=""
# <warnings>|<console keymap>|<autologin on?>|<owner file>|<options>; the last run updates what the ones before it installed.
for keymap_case in "1|us|off||--de i3" "1|us|off||--de plasma --no-keyring" "0|de|off||--de i3" \
  "0|us|off||--de mywl" "0|us|off|other-owner|--de i3" "0|us|off||--no-keyring --autologin --de i3" \
  "0|us|on||--de i3" "0|us|on||--no-keyring --de i3" "0|us|off||--update"; do
  IFS='|' read -r keymap_warns keymap_console keymap_autologin keymap_owner keymap_options <<<"$keymap_case"
  read -ra keymap_args <<<"$keymap_options"
  [[ "$keymap_options" == --update ]] || keymap_args+=(--no-packages)
  [[ $keymap_autologin == off ]] ||
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I xterm\n' >"$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"
  keymap_rc=0
  keymap_out="$(HOME="$keymap_dir/home" USER=testuser VCONSOLE_CONF="$keymap_dir/$keymap_console.conf" \
    X11_KEYBOARD_CONF="$keymap_dir/x11.conf" KXKB_CONF="$keymap_dir/kxkbrc" \
    MACHINE_OWNER_FILE="${keymap_owner:+$keymap_dir/}${keymap_owner:-$MACHINE_OWNER_FILE}" \
    run_main_with_stubs "$bash_stub_dir:$sudo_pw_dir" "${keymap_args[@]}" 2>&1)" || keymap_rc=$?
  rm -f -- "$AUTOLOGIN_DROPIN_DIR/lightxdm-autologin.conf"
  # The --doctor rows at the end of an update do name the keymap.
  keymap_out="${keymap_out%%$'\n=> Checking the setup ('*}"
  if [[ $keymap_rc -ne 0 || "$(grep -cFx -- "$keymap_want" <<<"$keymap_out")" -ne $keymap_warns ||
    "$(grep -c 'console keymap' <<<"$keymap_out")" -ne $keymap_warns ]]; then
    keymap_report+=" [$keymap_case rc=$keymap_rc out=$keymap_out]"
  fi
done
rm -rf "$keymap_dir"
rmdir -- "$AUTOLOGIN_DROPIN_DIR"
if [[ -z "$keymap_report" ]]; then
  pass "main warns once when the console keymap of the new TTY1 password prompt does not fit the desktop"
else
  fail "main's console keymap warning:$keymap_report"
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
  if [[ $status -eq 0 ]] && grep -Fqx 'auth       [default=ignore]   pam_kwallet5.so' "$LOGIN_FILE" &&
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
  env OVERRIDE_DIR="$dropin_test_dir/getty.d" LOGIN_FILE="$dropin_test_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" >/dev/null 2>&1
  cat >"$foreign_override" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin customuser --noclear %I $TERM
TTYVTDisallocate=no
EOF
  mixed_hash="$(sha256sum < "$foreign_override")"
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
    printf '# older release\n' >>"$entry"
    record_dotfile "$entry" || exit 1
    printf '# user edit\n' >>"$entry"
    UPDATE_RUN=1 copy_dotfiles xfce >/dev/null 2>&1 || exit 1
    # Keep a pre-XDG installation with its own pending update.
    install -Dm644 "$REPO_ROOT/dotfiles/${key##*/}" "$HOME/$gpg_tty_entry"
    cp "$HOME/$gpg_tty_entry" "$HOME/$gpg_tty_entry.lightxdm-new"
    pending="$(run_dotfile_updates diff)" || exit 1
    merged=0
    [[ "$pending" == *"$entry.lightxdm-new"* && "$pending" == *"$HOME/$gpg_tty_entry.lightxdm-new"* ]] || exit 1
    if [[ "$gpg_location" == external && $EUID -ne 0 ]]; then
      # Uninstall must also find an accepted version with own lines through the older record, and save it.
      merged=1
      printf '# accepted template version\n' >>"$entry.lightxdm-new"
      run_dotfile_updates accept >/dev/null 2>&1 && grep -Fxq '# accepted template version' "$entry" || exit 1
    fi
    unset XDG_CONFIG_HOME
    TARGET_HOME="$HOME" bash -c 'source "$1/uninstall.sh"; target_uid=$EUID; target_gid=$(id -g); uninstall_home' _ "$REPO_ROOT" >/dev/null || exit 1
    [[ "$(cat "$entry")" == '# original' && ! -e "$entry.lightxdm-new" && ! -e "$entry.lightxdm.bak" &&
      ! -e "$HOME/$gpg_tty_entry" && ! -e "$HOME/$gpg_tty_entry.lightxdm-new" ]] &&
      { [[ $merged -eq 0 && ! -e "$entry.lightxdm-edited.1" ]] || grep -Fxq '# accepted template version' "$entry.lightxdm-edited.1"; } &&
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

  env OVERRIDE_DIR="$dis_legacy_dir/getty.d" LOGIN_FILE="$dis_legacy_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" >/dev/null 2>&1
  cat >"$dis_override" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin customuser --noclear %I $TERM
TTYVTDisallocate=no
EOF
  near_hash="$(sha256sum < "$dis_override")"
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
