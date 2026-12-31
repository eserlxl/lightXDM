#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Shell hooks, session templates, home repairs, and the PAM checks they use.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# --- install.sh --setup-shell and uninstall.sh hook cleanup ---
setup_shell_dir="$TMP_DIR/setup_shell_test"
setup_shell_home="$setup_shell_dir/home"
setup_shell_state="$setup_shell_dir/state"
setup_shell_etc="$setup_shell_dir/etc"
setup_shell_bin="$setup_shell_dir/bin"
setup_shell_sudo_log="$setup_shell_dir/sudo.log"
mkdir -p "$setup_shell_home" "$setup_shell_state" "$setup_shell_etc/pam.d" "$setup_shell_etc/lightxdm" "$setup_shell_etc/systemd/system" "$setup_shell_etc/getty@tty1.service.d" "$setup_shell_bin"

setup_shell_owner_uid="$((EUID == 0 ? 1000 : EUID))"
cat >"$setup_shell_bin/id" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "$setup_shell_owner_uid" ;;
esac
EOF
cat >"$setup_shell_bin/getent" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == passwd ]]; then
  if [[ "\${FAKE_SHELL:-}" == "__UNKNOWN__" ]]; then
    exit 2
  fi
  uid="\$EUID"
  [[ \$uid -ne 0 ]] || uid="\${SUDO_UID:-$setup_shell_owner_uid}"
  [[ "\$uid" =~ ^[1-9][0-9]*\$ ]] || uid="$setup_shell_owner_uid"
  printf '%s:x:%s:%s::%s:%s\n' "\${2:-testuser}" "\$uid" "\$uid" "\${HOME:-/tmp}" "\${FAKE_SHELL:-/bin/bash}"
  exit 0
fi
exit 2
EOF
cat >"$setup_shell_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SETUP_SHELL_SUDO_LOG:?}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    -p) shift 2 ;;
    --)
      shift
      break
      ;;
    -*) shift ;;
    *) break ;;
  esac
done
if [[ $# -eq 0 ]]; then
  exit 0
fi
"$@"
EOF
cat >"$setup_shell_bin/systemctl" <<'EOF'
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
  is-active)
    exit 1
    ;;
  *)
    exit 0
    ;;
esac
EOF
cat >"$setup_shell_bin/pacman" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
cat >"$setup_shell_bin/startx" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$setup_shell_bin/i3" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$setup_shell_bin/"{id,getent,sudo,systemctl,pacman,startx,i3}
cp "$STUB_BIN/"{X,homectl,stat,setpriv} "$setup_shell_bin/"

run_setup_shell_cmd() {
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
    HOME="$setup_shell_home" \
    USER="testuser" \
    XDG_STATE_HOME="${SETUP_SHELL_STATE:-$setup_shell_state}" \
    LOGIN_FILE="$setup_shell_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$setup_shell_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$setup_shell_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$setup_shell_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$setup_shell_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$setup_shell_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$setup_shell_etc/getty@tty1.service.d" \
    SETUP_SHELL_SUDO_LOG="$setup_shell_sudo_log" \
    PATH="${SETUP_SHELL_PATH:-$setup_shell_bin:/usr/bin:/bin}" \
    bash "$REPO_ROOT/install.sh" "$@"
}

reset_setup_shell_fixture() {
  rm -rf "$setup_shell_home" "$setup_shell_state" "$setup_shell_etc"
  mkdir -p "$setup_shell_home" "$setup_shell_state" "$setup_shell_etc/pam.d" "$setup_shell_etc/lightxdm" "$setup_shell_etc/systemd/system" "$setup_shell_etc/getty@tty1.service.d"
  printf '#%%PAM-1.0\nauth include system-local-login\n' >"$setup_shell_etc/pam.d/login"
  : >"$setup_shell_sudo_log"
}

ss_ok=1
ss_report=""

# 1. Dry-run and standalone create / idempotent / update / trailing-newline / mode preservation for zsh
reset_setup_shell_fixture
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh --dry-run 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || -e "$setup_shell_home/.zprofile" || -s "$setup_shell_sudo_log" || "$ss_out" != *"would create"*".zprofile"* ]]; then
  ss_ok=0
  ss_report+=" zsh-dry-create rc=$ss_rc out=[$ss_out];"
fi

ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
zsh_snip="$(bash "$REPO_ROOT/install.sh" --shell-snippet zsh)"
ss_block_note="# lightXDM rewrites this block; keep your own lines outside it."
printf -v zsh_block '%s\n%s\n%s\n%s' "# >>> lightXDM TTY1 auto-start >>>" "$ss_block_note" "$zsh_snip" "# <<< lightXDM TTY1 auto-start <<<"
zprof_mode="$(stat -c '%a' "$setup_shell_home/.zprofile" 2>/dev/null || true)"
if [[ $ss_rc -ne 0 || ! -f "$setup_shell_home/.zprofile" || -s "$setup_shell_sudo_log" || "$zprof_mode" != "644" ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$setup_shell_home/.zprofile" ||
  ! grep -Fxq "# <<< lightXDM TTY1 auto-start <<<" "$setup_shell_home/.zprofile" ||
  [[ "$(cat "$setup_shell_home/.zprofile")" != *"$zsh_snip"* ]]; then
  ss_ok=0
  ss_report+=" zsh-create rc=$ss_rc mode=$zprof_mode out=[$ss_out];"
fi

# Idempotent rerun
zprof_before="$(cat "$setup_shell_home/.zprofile")"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_out" != *"already up to date"* || "$(cat "$setup_shell_home/.zprofile")" != "$zprof_before" ]]; then
  ss_ok=0
  ss_report+=" zsh-idem rc=$ss_rc out=[$ss_out];"
fi

# The block says that it is replaced as a whole; one written before it said so is brought up to date once.
printf '%s\n' "$zsh_block" | grep -Fxv -- "$ss_block_note" >"$setup_shell_home/.zprofile"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
ss_again_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_out" != *"Updated lightXDM shell hook (zsh)"* || "$ss_again_out" != *"already up to date"* ||
  "$zprof_before" != "$zsh_block" || "$(cat "$setup_shell_home/.zprofile")" != "$zsh_block" || "$zsh_snip" == *"$ss_block_note"* ]]; then
  ss_ok=0
  ss_report+=" zsh-block-note rc=$ss_rc out=[$ss_out] again=[$ss_again_out] file=[$(cat "$setup_shell_home/.zprofile")];"
fi

# Append to file without trailing newline while preserving mode and surrounding lines
printf 'export CUSTOM_VAR=1' >"$setup_shell_home/.zprofile"
chmod 600 "$setup_shell_home/.zprofile"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
zprof_mode="$(stat -c '%a' "$setup_shell_home/.zprofile" 2>/dev/null || true)"
if [[ $ss_rc -ne 0 || "$zprof_mode" != "600" ]] ||
  [[ "$(head -n 1 "$setup_shell_home/.zprofile")" != "export CUSTOM_VAR=1" ]] ||
  [[ "$(sed -n '2p' "$setup_shell_home/.zprofile")" != "# >>> lightXDM TTY1 auto-start >>>" ]]; then
  ss_ok=0
  ss_report+=" zsh-no-nl rc=$ss_rc mode=$zprof_mode content=[$(cat "$setup_shell_home/.zprofile")];"
fi

# Outdated fenced block is updated cleanly without dropping surrounding user lines
cat >"$setup_shell_home/.zprofile" <<'EOF'
# top comment
# >>> lightXDM TTY1 auto-start >>>
echo old hook
# <<< lightXDM TTY1 auto-start <<<
# bottom comment
EOF
chmod 640 "$setup_shell_home/.zprofile"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh --dry-run 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_out" != *"would update managed block"* ]] || ! grep -Fq "echo old hook" "$setup_shell_home/.zprofile"; then
  ss_ok=0
  ss_report+=" zsh-update-dry rc=$ss_rc out=[$ss_out];"
fi
cp "$setup_shell_home/.zprofile" "$setup_shell_dir/before"
if (
  # shellcheck disable=SC2329  # called by the block writer in the child shell
  cat() {
    if [[ ${FUNCNAME[1]:-} == _write_managed_fenced_block ]]; then
      printf '%s\n' "$SHELL_HOOK_BEGIN"
      return 1
    fi
    command cat "$@"
  }
  export -f cat
  run_setup_shell_cmd --setup-shell zsh
) >/dev/null 2>&1 || ! cmp -s "$setup_shell_dir/before" "$setup_shell_home/.zprofile"; then
  ss_ok=0
  ss_report+=" zsh-update after a short read of the new block;"
fi
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
zprof_mode="$(stat -c '%a' "$setup_shell_home/.zprofile" 2>/dev/null || true)"
if [[ $ss_rc -ne 0 || "$zprof_mode" != "640" ]] ||
  grep -Fq "echo old hook" "$setup_shell_home/.zprofile" ||
  ! grep -Fxq "# top comment" "$setup_shell_home/.zprofile" ||
  ! grep -Fxq "# bottom comment" "$setup_shell_home/.zprofile" ||
  [[ "$(cat "$setup_shell_home/.zprofile")" != *"$zsh_snip"* ]]; then
  ss_ok=0
  ss_report+=" zsh-update rc=$ss_rc mode=$zprof_mode out=[$ss_out];"
fi

# Managed hook updates and idempotency work when cmp (diffutils) is absent from PATH
no_cmp_ss_bin="$setup_shell_dir/no_cmp_bin"
mkdir -p "$no_cmp_ss_bin"
for tool in bash dirname awk mktemp cat chmod mv rm mkdir grep tail wc sha256sum env; do
  ln -sf "$(command -v "$tool")" "$no_cmp_ss_bin/$tool"
done
for tool in id getent sudo systemctl pacman startx i3; do
  ln -sf "$setup_shell_bin/$tool" "$no_cmp_ss_bin/$tool"
done
cat >"$setup_shell_home/.zprofile" <<'EOF'
# top comment
# >>> lightXDM TTY1 auto-start >>>
echo old hook
# <<< lightXDM TTY1 auto-start <<<
# bottom comment
EOF
ss_rc=0
ss_out="$(SETUP_SHELL_PATH="$no_cmp_ss_bin" run_setup_shell_cmd --setup-shell zsh --dry-run 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_out" != *"would update managed block"* || "$ss_out" == *"command not found"* ]] ||
  ! grep -Fq "echo old hook" "$setup_shell_home/.zprofile"; then
  ss_ok=0
  ss_report+=" zsh-nocmp-dry-update rc=$ss_rc out=[$ss_out];"
fi
ss_rc=0
ss_out="$(SETUP_SHELL_PATH="$no_cmp_ss_bin" run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_out" != *"Updated lightXDM shell hook (zsh)"* || "$ss_out" == *"command not found"* ]] ||
  grep -Fq "echo old hook" "$setup_shell_home/.zprofile" ||
  ! grep -Fxq "# top comment" "$setup_shell_home/.zprofile" ||
  ! grep -Fxq "# bottom comment" "$setup_shell_home/.zprofile" ||
  [[ "$(cat "$setup_shell_home/.zprofile")" != *"$zsh_snip"* ]]; then
  ss_ok=0
  ss_report+=" zsh-nocmp-update rc=$ss_rc out=[$ss_out];"
fi
zprof_nocmp_before="$(cat "$setup_shell_home/.zprofile")"
ss_rc=0
ss_out="$(SETUP_SHELL_PATH="$no_cmp_ss_bin" run_setup_shell_cmd --setup-shell zsh --dry-run 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_out" != *"already up to date"* || "$ss_out" == *"would update"* || "$ss_out" == *"command not found"* ]]; then
  ss_ok=0
  ss_report+=" zsh-nocmp-dry-idem rc=$ss_rc out=[$ss_out];"
fi
ss_rc=0
ss_out="$(SETUP_SHELL_PATH="$no_cmp_ss_bin" run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_out" != *"already up to date"* || "$ss_out" == *"Updated lightXDM shell hook"* || "$ss_out" == *"command not found"* ||
  "$(cat "$setup_shell_home/.zprofile")" != "$zprof_nocmp_before" ]]; then
  ss_ok=0
  ss_report+=" zsh-nocmp-idem rc=$ss_rc out=[$ss_out];"
fi

# A conditional, unfenced launcher stays untouched (no duplicate block).
cat >"$setup_shell_home/.zprofile" <<'EOF'
# manual snippet
[[ -z $DISPLAY ]] && XDG_SESSION_TYPE=x11 exec xinit -- :1
EOF
zprof_manual_before="$(cat "$setup_shell_home/.zprofile")"
ss_rc=0
ss_status="$(FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd --status 2>&1)" || ss_rc=$?
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_status" != *"custom (~/.zprofile)"* || "$ss_out" != *"leaving untouched"* ||
  "$(cat "$setup_shell_home/.zprofile")" != "$zprof_manual_before" ]]; then
  ss_ok=0
  ss_report+=" zsh-unmanaged rc=$ss_rc out=[$ss_out];"
fi

# Printed instructions and comments leave room for the managed hook. Never source the profile.
cat >"$setup_shell_home/.zprofile" <<'EOF'
# I sometimes run startx
echo "Type startx to launch your desktop"
printf '%s\n' 'On TTY1: test -x ~/.wayland-session && exec ~/.wayland-session; otherwise try xinit'
echo then startx # or exec xinit
touch "$HOME/profile-was-sourced"
EOF
ss_instructions="$(cat "$setup_shell_home/.zprofile")"
ss_rc=0
ss_status="$(FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd --status 2>&1)" || ss_rc=$?
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || -e "$setup_shell_home/profile-was-sourced" ||
  "$ss_status" != *"missing TTY1 trigger (~/.zprofile)"* ||
  "$(cat "$setup_shell_home/.zprofile")" != "$ss_instructions"$'\n'"$zsh_block" ]]; then
  ss_ok=0
  ss_report+=" zsh-printed-startx rc=$ss_rc status=[$ss_status] out=[$ss_out];"
fi

# Indirect launchers and here-documents need inspection before setup can change the file.
for ss_ambiguous in 'eval "exec startx"' \
  $'launch_desktop() {\n  exec xinit\n}' $'cat <<EOF\nexec startx\nEOF'; do
  printf '%s\n' "$ss_ambiguous" >"$setup_shell_home/.zprofile"
  ss_rc=0
  ss_status="$(FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd --status)" || ss_ok=0
  ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
  if [[ $ss_rc -eq 0 || "$ss_status" != *"Login shell: /usr/bin/zsh — ambiguous"* || "$ss_out" != *"remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file"* ||
    "$(cat "$setup_shell_home/.zprofile")" != "$ss_ambiguous" ]]; then
    ss_ok=0
    ss_report+=" zsh-ambiguous ($ss_ambiguous) rc=$ss_rc out=[$ss_out];"
  fi
done

ss_rc=0
ss_out="$(run_setup_shell_cmd --de i3 --no-packages --setup-shell zsh --non-interactive 2>&1)" || ss_rc=$?
if [[ $ss_rc -eq 0 || "$ss_out" != *"remove your own TTY1 start block"* || -s "$setup_shell_sudo_log" ||
  -e "$setup_shell_home/.bash_profile" || "$(cat "$setup_shell_home/.zprofile")" != "$ss_ambiguous" ]]; then
  ss_ok=0
  ss_report+=" zsh-ambiguous combined install rc=$ss_rc out=[$ss_out];"
fi

# A line that evaluates text without naming a launcher starts no desktop: setup adds its block and leaves the line alone.
# shellcheck disable=SC2016  # The profile holds literal shell text.
ss_agent_line='eval "$(ssh-agent -s)"'
printf '%s\n' "$ss_agent_line" >"$setup_shell_home/.zprofile"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 ||
  "$(cat "$setup_shell_home/.zprofile")" != "$ss_agent_line"$'\n'"$zsh_block" ]]; then
  ss_ok=0
  ss_report+=" zsh-ssh-agent rc=$ss_rc out=[$ss_out];"
fi

# A ~/.zshenv that sets ZDOTDIR without export: setup warns that zsh reads another .zprofile and goes on.
reset_setup_shell_fixture
printf 'ZDOTDIR=~/.config/zsh\n' >"$setup_shell_home/.zshenv"
ss_zdotdir_note="WARNING: $setup_shell_home/.zshenv sets ZDOTDIR, so zsh reads another .zprofile than ~/.zprofile — export ZDOTDIR in that file, log in again, then run: "
ss_rc=0
ss_dry_out="$(run_setup_shell_cmd --setup-shell zsh --dry-run 2>&1)" || ss_rc=$?
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
ss_seen_out="$(ZDOTDIR="$setup_shell_home/.config/zsh" run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_dry_out" != *"$ss_zdotdir_note"*"--setup-shell zsh"* || "$ss_out" != *"$ss_zdotdir_note"*"--setup-shell zsh"* ||
  "$ss_out" != *"Installed lightXDM shell hook (zsh) in $setup_shell_home/.zprofile."* || "$ss_seen_out" == *"WARNING"* ||
  "$ss_seen_out" != *"Installed lightXDM shell hook (zsh) in $setup_shell_home/.config/zsh/.zprofile."* ]]; then
  ss_ok=0
  ss_report+=" zshenv-zdotdir rc=$ss_rc dry=[$ss_dry_out] out=[$ss_out] seen=[$ss_seen_out];"
fi

# A fish abbreviation only expands at an interactive prompt.
reset_setup_shell_fixture
mkdir -p "$setup_shell_home/.config/fish"
cat >"$setup_shell_home/.config/fish/config.fish" <<'EOF'
abbr -a sx startx
printf '%s\n' 'Try this from a TTY: \'test -t 0; exec startx\''
EOF
ss_rc=0
ss_status="$(FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --status 2>&1)" || ss_rc=$?
ss_out="$(FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --setup-shell fish 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_status" != *"Login shell: /usr/bin/fish — missing TTY1 trigger (~/.config/fish/config.fish)"* ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$setup_shell_home/.config/fish/config.fish"; then
  ss_ok=0
  ss_report+=" fish-abbr-startx rc=$ss_rc status=[$ss_status] out=[$ss_out];"
fi

# The fish block of the v1.1.0 guide, verbatim, starts the desktop, so setup leaves it alone and --doctor and --fix accept it.
# With no fish to check the file, setup names the way on and works once the block is removed.
ss_fish_config="$setup_shell_home/.config/fish/config.fish"
cat >"$ss_fish_config" <<'EOF'
if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and not test -e ~/.config/lightxdm/no-autostart
  set -gx PATH $HOME/.local/bin $PATH
  if test -f ~/.wayland-session; and test -x ~/.wayland-session
    exec ~/.wayland-session
  else if command -q startx
    exec startx
  end
end
EOF
cp -- "$ss_fish_config" "$setup_shell_dir/v110.fish"
if command -v fish >/dev/null 2>&1; then
  ss_rc=0
  ss_out="$(FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --setup-shell fish 2>&1)" || ss_rc=$?
  printf 'exec i3\n' >"$setup_shell_home/.xinitrc" # --doctor checks a login only once something is installed
  ss_doctor="$(FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --doctor 2>&1)" || :
  ss_fix_rc=0
  ss_fix="$(FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --fix --de i3 --dry-run 2>&1)" || ss_fix_rc=$?
  rm -f "$setup_shell_home/.xinitrc"
  if [[ $ss_rc -ne 0 || "$ss_out" != *"leaving untouched"* ||
    "$ss_doctor" != *"Login shell auto-start: ok (/usr/bin/fish via ~/.config/fish/config.fish)"* ||
    $ss_fix_rc -ne 0 || "$ss_fix" == *mbiguous* ]] || ! cmp -s -- "$ss_fish_config" "$setup_shell_dir/v110.fish"; then
    ss_ok=0
    ss_report+=" fish-v110-custom rc=$ss_rc out=[$ss_out] doctor=[$ss_doctor] fix_rc=$ss_fix_rc fix=[$ss_fix];"
  fi
else
  skip "install.sh --setup-shell fish beside the block of the v1.1.0 guide (fish missing)"
fi
for ss_flag in --dry-run ""; do
  ss_rc=0
  ss_out="$(SETUP_SHELL_PATH="$no_cmp_ss_bin" FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --setup-shell fish ${ss_flag:+"$ss_flag"} 2>&1)" || ss_rc=$?
  if [[ $ss_rc -ne 1 || "$ss_out" != *"Ambiguous TTY1 trigger in $ss_fish_config. To let lightXDM start the desktop, remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file, then run --setup-shell again."* ]] ||
    ! cmp -s -- "$ss_fish_config" "$setup_shell_dir/v110.fish"; then
    ss_ok=0
    ss_report+=" fish-v110-block ($ss_flag) rc=$ss_rc out=[$ss_out];"
  fi
done
# This version's block of --shell-snippet counts as a start without fish too.
run_setup_shell_cmd --shell-snippet fish >"$ss_fish_config"
ss_rc=0
ss_out="$(SETUP_SHELL_PATH="$no_cmp_ss_bin" FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --setup-shell fish 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || "$ss_out" != *"leaving untouched"* ]]; then
  ss_ok=0
  ss_report+=" fish-snippet-no-fish rc=$ss_rc out=[$ss_out];"
fi
: >"$ss_fish_config"
ss_rc=0
ss_out="$(FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --setup-shell fish 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 ]] || ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$ss_fish_config"; then
  ss_ok=0
  ss_report+=" fish-v110-removed rc=$ss_rc out=[$ss_out];"
fi

# A failed copy of the existing file while appending fails the run and leaves the file byte-identical
ss_cat_fail_bin="$setup_shell_dir/cat_fail_bin"
ss_real_cat="$(command -v cat)"
mkdir -p "$ss_cat_fail_bin"
cat >"$ss_cat_fail_bin/cat" <<SHIM
#!/bin/bash
[[ "\${1:-}" != "$setup_shell_home/.zprofile" ]] || exit 1
exec "$ss_real_cat" "\$@"
SHIM
chmod +x "$ss_cat_fail_bin/cat"
printf 'export KEEP=1\n' >"$setup_shell_home/.zprofile"
zprof_keep_sha="$(sha256sum <"$setup_shell_home/.zprofile")"
ss_rc=0
ss_out="$(SETUP_SHELL_PATH="$ss_cat_fail_bin:$setup_shell_bin:/usr/bin:/bin" run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -eq 0 || "$ss_out" != *"Failed writing shell hook to $setup_shell_home/.zprofile"* ||
  "$(sha256sum <"$setup_shell_home/.zprofile")" != "$zprof_keep_sha" ]]; then
  ss_ok=0
  ss_report+=" zsh-append-copy-fail rc=$ss_rc out=[$ss_out] content=[$(cat "$setup_shell_home/.zprofile")];"
fi

# 2. Fish hook create + auto resolution (zsh, fish, bash no-op, unknown fail)
reset_setup_shell_fixture
ss_rc=0
ss_out="$(FAKE_SHELL=/usr/bin/fish run_setup_shell_cmd --setup-shell auto 2>&1)" || ss_rc=$?
fish_snip="$(bash "$REPO_ROOT/install.sh" --shell-snippet fish)"
if [[ $ss_rc -ne 0 || ! -f "$setup_shell_home/.config/fish/config.fish" || -s "$setup_shell_sudo_log" ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$setup_shell_home/.config/fish/config.fish" ||
  [[ "$(cat "$setup_shell_home/.config/fish/config.fish")" != *"$fish_snip"* ]]; then
  ss_ok=0
  ss_report+=" fish-auto rc=$ss_rc out=[$ss_out];"
fi

reset_setup_shell_fixture
ss_rc=0
ss_out="$(FAKE_SHELL=/usr/bin/bash run_setup_shell_cmd --setup-shell auto 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || -e "$setup_shell_home/.zprofile" || -e "$setup_shell_home/.config" ]]; then
  ss_ok=0
  ss_report+=" bash-auto rc=$ss_rc out=[$ss_out];"
fi

ss_rc=0
ss_out="$(FAKE_SHELL=__UNKNOWN__ run_setup_shell_cmd --setup-shell auto 2>&1)" || ss_rc=$?
if [[ $ss_rc -eq 0 ]]; then
  ss_ok=0
  ss_report+=" unknown-auto unexpectedly passed out=[$ss_out];"
fi

# 3. Symlink safety, malformed markers, bad arguments & disallowed combos
reset_setup_shell_fixture
ln -s "$setup_shell_dir/elsewhere" "$setup_shell_home/.zprofile"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -eq 0 || -e "$setup_shell_dir/elsewhere" || "$ss_out" != *"Refusing symlinked"* ]]; then
  ss_ok=0
  ss_report+=" sym-zprofile rc=$ss_rc out=[$ss_out];"
fi

reset_setup_shell_fixture
mkdir -p "$setup_shell_dir/real_fish_dir"
ln -s "$setup_shell_dir/real_fish_dir" "$setup_shell_home/.config"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell fish 2>&1)" || ss_rc=$?
if [[ $ss_rc -eq 0 || -e "$setup_shell_dir/real_fish_dir/fish" || "$ss_out" != *"Refusing symlinked"* ]]; then
  ss_ok=0
  ss_report+=" sym-dotconfig rc=$ss_rc out=[$ss_out];"
fi

reset_setup_shell_fixture
printf '# >>> lightXDM TTY1 auto-start >>>\n' >"$setup_shell_home/.zprofile"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -eq 0 || "$ss_out" != *"incomplete lightXDM hook markers"* ]]; then
  ss_ok=0
  ss_report+=" malformed-markers rc=$ss_rc out=[$ss_out];"
fi

# A duplicate marker on the file's last line must still print the marker message.
reset_setup_shell_fixture
printf '# >>> lightXDM TTY1 auto-start >>>\n# <<< lightXDM TTY1 auto-start <<<\n# <<< lightXDM TTY1 auto-start <<<\n' >"$setup_shell_home/.zprofile"
ss_rc=0
ss_out="$(run_setup_shell_cmd --setup-shell zsh 2>&1)" || ss_rc=$?
if [[ $ss_rc -eq 0 || "$ss_out" != *"incomplete lightXDM hook markers"* ]]; then
  ss_ok=0
  ss_report+=" duplicate-last-marker rc=$ss_rc out=[$ss_out];"
fi

for bad_ss in \
  "--setup-shell" \
  "--setup-shell bash" \
  "--status --setup-shell zsh" \
  "--list-sessions --setup-shell zsh" \
  "--shell-snippet zsh --setup-shell zsh" \
  "--preflight --setup-shell zsh" \
  "--doctor --setup-shell zsh" \
  "--update --setup-shell zsh" \
  "--init-template --de i3 --setup-shell zsh" \
  "--pam-only --de i3 --setup-shell zsh" \
  "--list-packages --de i3 --setup-shell zsh" \
  "--setup-shell zsh --no-packages"; do
  ss_rc=0
  read -r -a ss_bad_args <<<"$bad_ss"
  run_setup_shell_cmd "${ss_bad_args[@]}" >/dev/null 2>&1 || ss_rc=$?
  if [[ $ss_rc -ne 1 ]]; then
    ss_ok=0
    ss_report+=" bad-combo($bad_ss) rc=$ss_rc;"
  fi
done

reset_setup_shell_fixture
if [[ $can_unshare -eq 1 ]]; then
  ss_rc=0
  HOME="$setup_shell_home" PATH="$setup_shell_bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --setup-shell zsh >/dev/null 2>&1 || ss_rc=$?
  if [[ $ss_rc -ne 1 || -e "$setup_shell_home/.zprofile" ]]; then
    ss_ok=0
    ss_report+=" root-standalone rc=$ss_rc;"
  fi
fi

# 4. Composed --dry-run, live install (--setup-shell auto), and --recover --setup-shell
reset_setup_shell_fixture
ss_rc=0
ss_out="$(FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd --de i3 --no-packages --setup-shell auto --dry-run 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || -s "$setup_shell_sudo_log" || -e "$setup_shell_home/.zprofile" || "$ss_out" != *"Desktop: i3"* || "$ss_out" != *"would create"*".zprofile"* ]]; then
  ss_ok=0
  ss_report+=" install-dry rc=$ss_rc out=[$ss_out];"
fi

ss_rc=0
ss_out="$(FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd --de i3 --no-packages --setup-shell auto 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || ! -f "$setup_shell_home/.zprofile" || "$ss_out" == *"WARNING: Login shell"* || "$ss_out" != *"- i3 will auto-start on TTY1 for testuser"* ]]; then
  ss_ok=0
  ss_report+=" install-live-zsh rc=$ss_rc out=[$ss_out];"
fi

# Recover + --setup-shell
rm -f "$setup_shell_home/.zprofile" "$setup_shell_home/.xinitrc"
mkdir -p "$setup_shell_home/.config/lightxdm"
: >"$setup_shell_home/.config/lightxdm/no-autostart"
: >"$setup_shell_sudo_log"
ss_rc=0
ss_out="$(FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd --recover --setup-shell auto 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 0 || -s "$setup_shell_sudo_log" || -e "$setup_shell_home/.config/lightxdm/no-autostart" || ! -f "$setup_shell_home/.xinitrc" || ! -f "$setup_shell_home/.zprofile" || "$ss_out" == *"Note: Login shell"* ]]; then
  ss_ok=0
  ss_report+=" recover-auto rc=$ss_rc out=[$ss_out];"
fi

ss_mv_bin="$setup_shell_dir/mv_fail_bin"
mkdir -p "$ss_mv_bin"
cat >"$ss_mv_bin/mv" <<'EOF'
#!/usr/bin/env bash
[[ "${!#}" != "$HOME/.zprofile" ]] || exit 1
exec /usr/bin/mv "$@"
EOF
chmod +x "$ss_mv_bin/mv"
rm -f "$setup_shell_home/.zprofile" "$setup_shell_home/.xinitrc"
ss_rc=0
ss_out="$(SETUP_SHELL_PATH="$ss_mv_bin:$setup_shell_bin:/usr/bin:/bin" FAKE_SHELL=/usr/bin/zsh \
  run_setup_shell_cmd --recover --setup-shell auto 2>&1)" || ss_rc=$?
if [[ $ss_rc -ne 1 || -e "$setup_shell_home/.zprofile" || "$ss_out" == *"Home recovery complete"* ||
  "$ss_out" != *"Failed writing shell hook to $setup_shell_home/.zprofile"* ]] ||
  ! cmp -s "$setup_shell_home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-i3"; then
  ss_ok=0
  ss_report+=" recover-auto zsh write failure rc=$ss_rc out=[$ss_out];"
fi

# 5. uninstall.sh --dry-run and real uninstall clean ONLY managed hook blocks
cat >"$setup_shell_home/.zprofile" <<'EOF'
# keep line 1
# >>> lightXDM TTY1 auto-start >>>
if true; then echo lightxdm; fi
# <<< lightXDM TTY1 auto-start <<<
# keep line 2
EOF
chmod 600 "$setup_shell_home/.zprofile"
mkdir -p "$setup_shell_home/.config/fish"
run_setup_shell_cmd --setup-shell fish >/dev/null

un_dry_rc=0
un_dry_out="$(env \
  TARGET_HOME="$setup_shell_home" \
  LOGIN_FILE="$setup_shell_etc/pam.d/login" \
  GNOME_SESSION_TYPE_DEST="$setup_shell_etc/lightxdm/gnome-session-type.conf" \
  PAM_KEYRING_STATE="$setup_shell_etc/lightxdm/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$setup_shell_etc/lightxdm/pam-login-base" \
  DM_STATE_FILE="$setup_shell_etc/lightxdm/disabled-display-managers" \
  OVERRIDE_DIR="$setup_shell_etc/getty@tty1.service.d" \
  POLKIT_RULE="$setup_shell_etc/49-nopasswd.rules" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || un_dry_rc=$?
if [[ $un_dry_rc -ne 0 || "$un_dry_out" != *"Would remove managed lightXDM TTY1 auto-start hook from $setup_shell_home/.zprofile"* ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$setup_shell_home/.zprofile" ||
  [[ ! -f "$setup_shell_home/.config/fish/config.fish" ]]; then
  ss_ok=0
  ss_report+=" uninstall-dry rc=$un_dry_rc out=[$un_dry_out];"
fi

un_rc=0
if [[ $can_unshare -eq 1 ]]; then
  un_out="$(env \
    TARGET_HOME="$setup_shell_home" \
    LOGIN_FILE="$setup_shell_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$setup_shell_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$setup_shell_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$setup_shell_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$setup_shell_etc/lightxdm/disabled-display-managers" \
    OVERRIDE_DIR="$setup_shell_etc/getty@tty1.service.d" \
    POLKIT_RULE="$setup_shell_etc/49-nopasswd.rules" \
    PATH="$setup_shell_bin:/usr/bin:/bin" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)" || un_rc=$?
else
  # shellcheck disable=SC2016 # $1 is intentionally evaluated by the inner bash -c process
  un_out="$(env \
    TARGET_HOME="$setup_shell_home" \
    bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles' _ "$REPO_ROOT" 2>&1)" || un_rc=$?
fi
zprof_mode_after="$(stat -c '%a' "$setup_shell_home/.zprofile" 2>/dev/null || true)"
if [[ $un_rc -ne 0 || -e "$setup_shell_home/.config/fish/config.fish" || ! -f "$setup_shell_home/.zprofile" || "$zprof_mode_after" != "600" ]] ||
  grep -Fq "lightXDM TTY1 auto-start" "$setup_shell_home/.zprofile" ||
  ! grep -Fxq "# keep line 1" "$setup_shell_home/.zprofile" ||
  ! grep -Fxq "# keep line 2" "$setup_shell_home/.zprofile"; then
  ss_ok=0
  ss_report+=" uninstall-live rc=$un_rc mode=$zprof_mode_after out=[$un_out];"
fi

# Unmatched hook markers leave the shell config byte-identical: stripping a lone
# BEGIN would drop every line after it, and an emptied file would be deleted.
for un_bad_shape in begin-only end-first double-begin; do
  case "$un_bad_shape" in
    begin-only) printf '%s\n' '# keep' '# >>> lightXDM TTY1 auto-start >>>' 'export KEEP=1' ;;
    end-first) printf '%s\n' '# keep' '# <<< lightXDM TTY1 auto-start <<<' 'x' '# >>> lightXDM TTY1 auto-start >>>' 'y' ;;
    double-begin) printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'user' '# >>> lightXDM TTY1 auto-start >>>' 'hook' '# <<< lightXDM TTY1 auto-start <<<' ;;
  esac >"$setup_shell_home/.zprofile"
  cp "$setup_shell_home/.zprofile" "$setup_shell_dir/zprofile.orig"
  un_bad_rc=0
  if [[ $can_unshare -eq 1 ]]; then
    un_bad_out="$(env -u ZDOTDIR -u XDG_CONFIG_HOME \
      TARGET_HOME="$setup_shell_home" \
      LOGIN_FILE="$setup_shell_etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$setup_shell_etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$setup_shell_etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$setup_shell_etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$setup_shell_etc/lightxdm/disabled-display-managers" \
      OVERRIDE_DIR="$setup_shell_etc/getty@tty1.service.d" \
      POLKIT_RULE="$setup_shell_etc/49-nopasswd.rules" \
      PATH="$setup_shell_bin:/usr/bin:/bin" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)" || un_bad_rc=$?
  else
    # shellcheck disable=SC2016 # $1 is intentionally evaluated by the inner bash -c process
    un_bad_out="$(env -u ZDOTDIR -u XDG_CONFIG_HOME \
      TARGET_HOME="$setup_shell_home" \
      bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles' _ "$REPO_ROOT" 2>&1)" || un_bad_rc=$?
  fi
  if ! cmp -s "$setup_shell_dir/zprofile.orig" "$setup_shell_home/.zprofile" ||
    [[ "$un_bad_out" != *"Malformed lightXDM hook markers in $setup_shell_home/.zprofile"* ]]; then
    ss_ok=0
    ss_report+=" uninstall-malformed-$un_bad_shape rc=$un_bad_rc out=[$un_bad_out];"
  fi
done

# Unmanaged manual trigger and symlinked rc targets stay untouched on uninstall.sh
printf 'exec startx\n' >"$setup_shell_home/.zprofile"
ln -sf "$setup_shell_dir/outside_fish" "$setup_shell_home/.config/fish/config.fish"
printf 'keep me\n' >"$setup_shell_dir/outside_fish"
un_safe_out="$(env \
  TARGET_HOME="$setup_shell_home" \
  LOGIN_FILE="$setup_shell_etc/pam.d/login" \
  GNOME_SESSION_TYPE_DEST="$setup_shell_etc/lightxdm/gnome-session-type.conf" \
  PAM_KEYRING_STATE="$setup_shell_etc/lightxdm/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$setup_shell_etc/lightxdm/pam-login-base" \
  DM_STATE_FILE="$setup_shell_etc/lightxdm/disabled-display-managers" \
  OVERRIDE_DIR="$setup_shell_etc/getty@tty1.service.d" \
  POLKIT_RULE="$setup_shell_etc/49-nopasswd.rules" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || true
if [[ "$un_safe_out" == *"Would remove managed lightXDM"* ]] ||
  [[ "$un_safe_out" != *"Refusing symlinked shell config"* ]] ||
  [[ "$(cat "$setup_shell_home/.zprofile")" != "exec startx" ]] ||
  [[ "$(cat "$setup_shell_dir/outside_fish")" != "keep me" ]]; then
  ss_ok=0
  ss_report+=" uninstall-safe out=[$un_safe_out];"
fi

if [[ $ss_ok -eq 1 ]]; then
  pass "install.sh --setup-shell and uninstall.sh manage and clean non-bash TTY1 hooks safely and idempotently"
else
  fail "install.sh --setup-shell / uninstall hook cleanup:$ss_report"
fi

# A start block the uninstall may not take out of a linked or damaged login file still starts a desktop at the next
# login: preview and live run name the file and the way out, and the live run fails until the file is repaired.
uninstall_left_block_case() (
  root="$setup_shell_dir/left-block"
  begin='# >>> lightXDM TTY1 auto-start >>>'
  end='# <<< lightXDM TTY1 auto-start <<<'
  link_file="Refusing symlinked shell config"
  link_dir="Refusing symlinked directory along"
  run_un() {
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
      HOME="$home" TARGET_HOME="$home" MACHINE_OWNER_FILE="$root/owner-uid" bash "$REPO_ROOT/uninstall.sh" "$@" 2>&1
  }
  mkdir -p "$root"
  printf '%s\n' "$((EUID + 2000))" >"$root/owner-uid"
  shapes=(link-zsh link-fish link-fish-dir link-recorded damaged plain plain-dir dangling dangling-recorded other-login-file)
  [[ $EUID -eq 0 ]] || shapes+=(unreadable locked locked-dir)
  for shape in "${shapes[@]}"; do
    home="$root/$shape"
    dots="$home/dots"
    file="$home/.zprofile"
    record="$home/.local/state/lightxdm/installed-shell-hooks"
    want_rc=1
    issue="$link_file"
    mkdir -p "$home/.config/fish" "$dots"
    printf '%s\n' '# keep' "$begin" managed "$end" >"$dots/config.fish"
    if [[ "$shape" == *-recorded ]]; then
      file="$home/.config/zsh/.zprofile"
      mkdir -p "${file%/*}" "${record%/*}"
      printf '%s\n' .config/zsh/.zprofile >"$record"
    fi
    case "$shape" in
      link-zsh | link-recorded) ln -s "$dots/config.fish" "$file" ;;
      link-fish)
        file="$home/.config/fish/config.fish"
        ln -s "$dots/config.fish" "$file"
        ;;
      link-fish-dir | locked-dir)
        file="$home/.config/fish/config.fish"
        issue="$link_dir"
        rmdir "$home/.config/fish"
        ln -s "$dots" "$home/.config/fish"
        ;;
      damaged)
        issue="Malformed lightXDM hook markers in"
        printf '%s\n' '# keep' "$begin" managed >"$file"
        ;;
      plain | plain-dir)
        want_rc=0
        printf '# keep\n' >"$dots/config.fish"
        if [[ "$shape" == plain ]]; then
          ln -s "$dots/config.fish" "$file"
        else
          file="$home/.config/fish/config.fish"
          issue="$link_dir"
          rmdir "$home/.config/fish"
          ln -s "$dots" "$home/.config/fish"
        fi
        ;;
      dangling*)
        want_rc=0
        ln -s "$dots/missing" "$file"
        ;;
      # The other file's own turn removes the block, so nothing is left behind.
      other-login-file)
        want_rc=0
        cp "$dots/config.fish" "$home/.config/fish/config.fish"
        ln -s .config/fish/config.fish "$file"
        ;;
      unreadable | locked) ln -s "$dots/config.fish" "$file" ;;
    esac
    [[ "$shape" == other-login-file ]] || cp -L "$file" "$root/before" 2>/dev/null || : >"$root/before"
    case "$shape" in
      unreadable) chmod 000 "$dots/config.fish" ;;
      locked | locked-dir) chmod 000 "$dots" ;;
    esac
    case "$shape" in
      unreadable | locked*) want="Warning: Cannot read $file; skipping shell hook cleanup." ;;
      damaged) want="Warning: $issue $file; leaving untouched. *'$begin'*'$end'*by hand, then run the uninstall again." ;;
      link-*) want="Warning: $issue $file: the file still holds lightXDM's start block. *'$begin'*'$end'*by hand, or replace the link with *, then run the uninstall again." ;;
      *) want="Warning: $issue $file." ;;
    esac
    preview="$(run_un --dry-run)" || { echo "$shape: preview failed: $preview"; return 1; }
    rc=0
    out="$(run_un)" || rc=$?
    chmod 755 "$dots"
    chmod 644 "$dots/config.fish"
    warnings="$(grep '^Warning: .*\(hook\|shell\|symlinked\)' <<<"$out")"
    # shellcheck disable=SC2053  # want is a pattern
    if [[ $rc -ne $want_rc || "$warnings" != $want || "$(grep '^Warning: .*\(hook\|shell\|symlinked\)' <<<"$preview")" != "$warnings" ]]; then
      echo "$shape: rc=$rc want=[$want] out=[$out] preview=[$preview]"
      return 1
    fi
    if [[ "$shape" == other-login-file ]]; then
      [[ -L "$file" && "$(<"$file")" == '# keep' ]] || { echo "$shape: block left in $file: $out"; return 1; }
      continue
    fi
    [[ "$shape" == dangling* ]] || cmp -s "$root/before" "$file" || { echo "$shape: $file changed: $out"; return 1; }
    if [[ $want_rc -eq 0 ]]; then
      [[ ! -e "$record" ]] || { echo "$shape: settled path still recorded: $out"; return 1; }
      continue
    fi
    # The way out the warning names: a file of its own, or the lines taken out by hand.
    case "$shape" in
      damaged | link-recorded) printf '# keep\n' >"$file" ;;
      *dir)
        rm "$home/.config/fish"
        mkdir "$home/.config/fish"
        cp "$dots/config.fish" "$file"
        ;;
      *) cp --remove-destination "$dots/config.fish" "$file" ;;
    esac
    out="$(run_un)" || { echo "$shape: second run failed: $out"; return 1; }
    [[ "$(<"$file")" == '# keep' && ! -e "$record" ]] || { echo "$shape: second run left the block or the record: $out"; return 1; }
  done
)
if left_out="$(uninstall_left_block_case)"; then
  pass "uninstall.sh fails and names the way out while a start block stays in a linked, unreadable or damaged login file"
else
  fail "uninstall.sh start block left in a login file: $left_out"
fi

# --- install.sh --setup-shell remove: standalone removal, --dry-run, record cleanup, safety, and unmanaged preservation ---
ss_rm_ok=1
ss_rm_report=""

# 1. No-op when no managed shell hooks exist (dry-run and live, no sudo)
reset_setup_shell_fixture
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove --dry-run 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -ne 0 || -s "$setup_shell_sudo_log" || -e "$setup_shell_home/.zprofile" || -e "$setup_shell_home/.config" ||
  "$ss_rm_out" != *"no managed lightXDM blocks found"* ]]; then
  ss_rm_ok=0
  ss_rm_report+=" noop-dry rc=$ss_rm_rc out=[$ss_rm_out];"
fi

ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -ne 0 || -s "$setup_shell_sudo_log" || -e "$setup_shell_home/.zprofile" || -e "$setup_shell_home/.config" ||
  "$ss_rm_out" != *"No managed lightXDM shell hooks found"* ]]; then
  ss_rm_ok=0
  ss_rm_report+=" noop-live rc=$ss_rm_rc out=[$ss_rm_out];"
fi

# An interrupted read must not turn the user's profile into an empty file.
ss_locales=(C)
! tr_locale_available || ss_locales+=(tr_TR.UTF-8)
for ss_locale in "${ss_locales[@]}"; do
  reset_setup_shell_fixture
  printf '# ş €\n%s\nexport AFTER=1' "$zsh_block" >"$setup_shell_home/.zprofile"
  cp "$setup_shell_home/.zprofile" "$setup_shell_dir/before"
  if (
    # shellcheck disable=SC2162,SC2329  # called by the tested function, which passes its own options
    read() {
      [[ ${FUNCNAME[1]:-} != _write_managed_fenced_block ]] || return 1
      builtin read "$@"
    }
    export -f read
    LC_ALL="$ss_locale" run_setup_shell_cmd --setup-shell remove
  ) >/dev/null 2>&1 || ! cmp -s "$setup_shell_dir/before" "$setup_shell_home/.zprofile"; then
    fail "--setup-shell remove preserves the profile after a short read ($ss_locale)"
  elif LC_ALL="$ss_locale" run_setup_shell_cmd --setup-shell remove >/dev/null 2>&1 &&
    cmp -s <(printf '# ş €\nexport AFTER=1') "$setup_shell_home/.zprofile"; then
    pass "--setup-shell remove checks every byte of the profile ($ss_locale)"
  else
    fail "--setup-shell remove changed the surrounding text ($ss_locale)"
  fi
done

# 2. Remove managed zsh, fish, and recorded custom ZDOTDIR/XDG_CONFIG_HOME blocks; --dry-run makes no changes; rest of file stays byte-identical
reset_setup_shell_fixture
printf '# keep before  \n\nexport SPECIAL=%s\n' "'a\\nb%s'" >"$setup_shell_home/.zprofile"
chmod 600 "$setup_shell_home/.zprofile"
run_setup_shell_cmd --setup-shell zsh >/dev/null 2>&1 || ss_rm_ok=0
printf 'export AFTER=1' >>"$setup_shell_home/.zprofile"
zprof_expected_file="$setup_shell_dir/zprof_expected"
printf '# keep before  \n\nexport SPECIAL=%s\nexport AFTER=1' "'a\\nb%s'" >"$zprof_expected_file"
zprof_expected_sha="$(sha256sum <"$zprof_expected_file")"

run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0

mkdir -p "$setup_shell_home/.config/zsh" "$setup_shell_home/.xdg-cfg/fish"
printf '# keep custom zsh\n' >"$setup_shell_home/.config/zsh/.zprofile"
chmod 640 "$setup_shell_home/.config/zsh/.zprofile"
XDG_CONFIG_HOME="$setup_shell_home/.xdg-cfg" run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0
ZDOTDIR="$setup_shell_home/.config/zsh" run_setup_shell_cmd --setup-shell zsh >/dev/null 2>&1 || ss_rm_ok=0
ss_rm_hooks_rec="$setup_shell_state/lightxdm/installed-shell-hooks"

zprof_pre_dry_sha="$(sha256sum <"$setup_shell_home/.zprofile")"
fish_pre_dry_sha="$(sha256sum <"$setup_shell_home/.config/fish/config.fish")"
czsh_pre_dry_sha="$(sha256sum <"$setup_shell_home/.config/zsh/.zprofile")"
cfish_pre_dry_sha="$(sha256sum <"$setup_shell_home/.xdg-cfg/fish/config.fish")"
rec_pre_dry_sha="$(sha256sum <"$ss_rm_hooks_rec")"

: >"$setup_shell_sudo_log"
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove --dry-run 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -ne 0 || -s "$setup_shell_sudo_log" ||
  "$ss_rm_out" != *"would remove managed lightXDM block from $setup_shell_home/.zprofile"* ||
  "$ss_rm_out" != *"would remove $setup_shell_home/.config/fish/config.fish (only managed lightXDM block present)"* ||
  "$ss_rm_out" != *"would remove managed lightXDM block from $setup_shell_home/.config/zsh/.zprofile"* ||
  "$ss_rm_out" != *"would remove $setup_shell_home/.xdg-cfg/fish/config.fish (only managed lightXDM block present)"* ||
  "$ss_rm_out" != *"would drop removed entries from $ss_rm_hooks_rec"* ||
  "$(sha256sum <"$setup_shell_home/.zprofile")" != "$zprof_pre_dry_sha" ||
  "$(sha256sum <"$setup_shell_home/.config/fish/config.fish")" != "$fish_pre_dry_sha" ||
  "$(sha256sum <"$setup_shell_home/.config/zsh/.zprofile")" != "$czsh_pre_dry_sha" ||
  "$(sha256sum <"$setup_shell_home/.xdg-cfg/fish/config.fish")" != "$cfish_pre_dry_sha" ||
  "$(sha256sum <"$ss_rm_hooks_rec")" != "$rec_pre_dry_sha" ]]; then
  ss_rm_ok=0
  ss_rm_report+=" dry-all rc=$ss_rm_rc out=[$ss_rm_out];"
fi

# A hand-edited record can end at the last character of the custom zsh path.
printf '%s' "$(<"$ss_rm_hooks_rec")" >"$ss_rm_hooks_rec"
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
zprof_rm_mode="$(stat -c '%a' "$setup_shell_home/.zprofile" 2>/dev/null || true)"
czsh_rm_mode="$(stat -c '%a' "$setup_shell_home/.config/zsh/.zprofile" 2>/dev/null || true)"
if [[ $ss_rm_rc -ne 0 || -s "$setup_shell_sudo_log" ||
  ! -f "$setup_shell_home/.zprofile" || "$zprof_rm_mode" != "600" ||
  "$(sha256sum <"$setup_shell_home/.zprofile")" != "$zprof_expected_sha" ||
  -e "$setup_shell_home/.config/fish/config.fish" ||
  ! -f "$setup_shell_home/.config/zsh/.zprofile" || "$czsh_rm_mode" != "640" ||
  "$(cat "$setup_shell_home/.config/zsh/.zprofile")" != "# keep custom zsh" ||
  -e "$setup_shell_home/.xdg-cfg/fish/config.fish" ||
  -e "$ss_rm_hooks_rec" ]]; then
  ss_rm_ok=0
  ss_rm_report+=" custom zsh record without final newline rc=$ss_rm_rc modes=$zprof_rm_mode/$czsh_rm_mode out=[$ss_rm_out];"
fi

# 3. Fish file with surrounding user lines stays byte-identical, while unmanaged zsh trigger is left untouched
reset_setup_shell_fixture
cat >"$setup_shell_home/.zprofile" <<'EOF'
# manual user TTY1 trigger
if [[ -z "${DISPLAY:-}" && $(tty) == /dev/tty1 ]]; then
  exec startx
fi
EOF
chmod 600 "$setup_shell_home/.zprofile"
zprof_unm_sha="$(sha256sum <"$setup_shell_home/.zprofile")"

mkdir -p "$setup_shell_home/.config/fish"
printf '# fish user config\nset -gx EDITOR nvim\n' >"$setup_shell_home/.config/fish/config.fish"
chmod 640 "$setup_shell_home/.config/fish/config.fish"
fish_orig_sha="$(sha256sum <"$setup_shell_home/.config/fish/config.fish")"
run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0

ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove --dry-run 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -ne 0 || "$ss_rm_out" != *"would remove managed lightXDM block from $setup_shell_home/.config/fish/config.fish"* ||
  "$ss_rm_out" == *".zprofile"* ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$setup_shell_home/.config/fish/config.fish"; then
  ss_rm_ok=0
  ss_rm_report+=" fish-dry-unm rc=$ss_rm_rc out=[$ss_rm_out];"
fi

# Moving the default fish folder leaves no recorded path to the new location.
ss_moved_config="$setup_shell_home/.xdg-cfg"
mkdir -p "$ss_moved_config"
mv -- "$setup_shell_home/.config/fish" "$ss_moved_config/"
ss_rm_rc=0
ss_rm_out="$(XDG_CONFIG_HOME="$ss_moved_config" run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
fish_rm_mode="$(stat -c '%a' "$ss_moved_config/fish/config.fish" 2>/dev/null || true)"
if [[ $ss_rm_rc -ne 0 || -s "$setup_shell_sudo_log" ||
  ! -f "$ss_moved_config/fish/config.fish" || "$fish_rm_mode" != "640" ||
  "$(sha256sum <"$ss_moved_config/fish/config.fish")" != "$fish_orig_sha" ||
  "$(sha256sum <"$setup_shell_home/.zprofile")" != "$zprof_unm_sha" ||
  "$(stat -c '%a' "$setup_shell_home/.zprofile" 2>/dev/null || true)" != "600" ]]; then
  ss_rm_ok=0
  ss_rm_report+=" moved fish config rc=$ss_rm_rc fmode=$fish_rm_mode out=[$ss_rm_out];"
fi

# Rerunning when only unmanaged trigger remains is a clean no-op
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -ne 0 || "$ss_rm_out" != *"No managed lightXDM shell hooks found"* ||
  "$(sha256sum <"$setup_shell_home/.zprofile")" != "$zprof_unm_sha" ]]; then
  ss_rm_ok=0
  ss_rm_report+=" unm-only rc=$ss_rm_rc out=[$ss_rm_out];"
fi

# 4. Partial record cleanup drops only removed paths and ignores unsafe record entries
reset_setup_shell_fixture
mkdir -p "$setup_shell_home/.config/zsh" "$setup_shell_home/.config/other" "$setup_shell_state/lightxdm"
# Once the old record is gone, removal depends on repeat setup recording the unchanged hook.
SETUP_SHELL_STATE="$setup_shell_home/.local/state" ZDOTDIR="$setup_shell_home/.config/zsh" \
  run_setup_shell_cmd --setup-shell zsh >/dev/null 2>&1 || ss_rm_ok=0
ZDOTDIR="$setup_shell_home/.config/zsh" run_setup_shell_cmd --setup-shell zsh >/dev/null 2>&1 || ss_rm_ok=0
rm -f -- "$setup_shell_home/.local/state/lightxdm/installed-shell-hooks"
printf 'exec startx\n' >"$setup_shell_home/.config/other/unmanaged.zsh"
printf 'sentinel\n' >"$setup_shell_dir/escape_rm"
printf '.config/other/unmanaged.zsh\n../escape_rm\n' >>"$ss_rm_hooks_rec"
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -ne 0 || -e "$setup_shell_home/.config/zsh/.zprofile" ||
  "$(cat "$setup_shell_home/.config/other/unmanaged.zsh")" != "exec startx" ||
  "$(cat "$setup_shell_dir/escape_rm")" != "sentinel" ||
  ! -f "$ss_rm_hooks_rec" ]] ||
  grep -Fxq ".config/zsh/.zprofile" "$ss_rm_hooks_rec" ||
  ! grep -Fxq ".config/other/unmanaged.zsh" "$ss_rm_hooks_rec"; then
  ss_rm_ok=0
  ss_rm_report+=" repeated zsh setup in a new state folder rc=$ss_rm_rc out=[$ss_rm_out];"
fi

# 5. Safety: symlinked file/parent/record, malformed markers abort before writes, bad combos, root check, --help
reset_setup_shell_fixture
printf '# >>> lightXDM TTY1 auto-start >>>\necho x\n# <<< lightXDM TTY1 auto-start <<<\n' >"$setup_shell_dir/sym_rm_target"
ln -s "$setup_shell_dir/sym_rm_target" "$setup_shell_home/.zprofile"
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -eq 0 || "$ss_rm_out" != *"Refusing symlinked"* ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$setup_shell_dir/sym_rm_target"; then
  ss_rm_ok=0
  ss_rm_report+=" sym-file rc=$ss_rm_rc out=[$ss_rm_out];"
fi

# A symlinked candidate without lightXDM markers is skipped instead of aborting the removal of other hooks
reset_setup_shell_fixture
run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0
printf 'export A=1\n' >"$setup_shell_dir/zprof_target"
ln -s "$setup_shell_dir/zprof_target" "$setup_shell_home/.zprofile"
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -ne 0 || -e "$setup_shell_home/.config/fish/config.fish" || ! -L "$setup_shell_home/.zprofile" ||
  "$(cat "$setup_shell_dir/zprof_target")" != "export A=1" ]]; then
  ss_rm_ok=0
  ss_rm_report+=" sym-markerless-skip rc=$ss_rm_rc out=[$ss_rm_out];"
fi

# A candidate that holds no file behind a symlinked or non-directory ~/.config is skipped, as the remove loop skips it
mkdir -p "$setup_shell_dir/empty_cfg"
for ss_rm_cfg in symlink file; do
  reset_setup_shell_fixture
  printf 'export A=1\n' >"$setup_shell_home/.zprofile"
  run_setup_shell_cmd --setup-shell zsh >/dev/null 2>&1 || ss_rm_ok=0
  if [[ "$ss_rm_cfg" == "symlink" ]]; then
    ln -s "$setup_shell_dir/empty_cfg" "$setup_shell_home/.config"
  else
    printf 'not a directory\n' >"$setup_shell_home/.config"
    chmod 644 "$setup_shell_home/.config"
  fi
  ss_rm_pre_sha="$(sha256sum <"$setup_shell_home/.zprofile")"
  ss_rm_rc=0
  ss_rm_out="$(run_setup_shell_cmd --setup-shell remove --dry-run 2>&1)" || ss_rm_rc=$?
  if [[ $ss_rm_rc -ne 0 || "$ss_rm_out" != *"would remove managed lightXDM block from $setup_shell_home/.zprofile"* ||
    "$(sha256sum <"$setup_shell_home/.zprofile")" != "$ss_rm_pre_sha" ]]; then
    ss_rm_ok=0
    ss_rm_report+=" absent-cfg-$ss_rm_cfg-dry rc=$ss_rm_rc out=[$ss_rm_out];"
  fi
  ss_rm_rc=0
  ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
  if [[ $ss_rm_rc -ne 0 || "$(cat "$setup_shell_home/.zprofile")" != "export A=1" ]]; then
    ss_rm_ok=0
    ss_rm_report+=" absent-cfg-$ss_rm_cfg-live rc=$ss_rm_rc out=[$ss_rm_out];"
  fi
done

# A dangling symlink or a directory at a candidate path holds no file either, so it is skipped and left as it is
for ss_rm_zp in dangling dir; do
  reset_setup_shell_fixture
  run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0
  if [[ "$ss_rm_zp" == "dangling" ]]; then
    ln -s "$setup_shell_dir/no_such_zprofile" "$setup_shell_home/.zprofile"
  else
    mkdir "$setup_shell_home/.zprofile"
  fi
  ss_rm_zp_type="$(stat -c %F "$setup_shell_home/.zprofile")"
  ss_rm_rc=0
  ss_rm_out="$(run_setup_shell_cmd --setup-shell remove --dry-run 2>&1)" || ss_rm_rc=$?
  ss_rm_live_rc=0
  ss_rm_live_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_live_rc=$?
  if [[ $ss_rm_rc -ne 0 || "$ss_rm_out" != *"would remove $setup_shell_home/.config/fish/config.fish"* ||
    $ss_rm_live_rc -ne 0 || -e "$setup_shell_home/.config/fish/config.fish" ||
    "$(stat -c %F "$setup_shell_home/.zprofile" 2>/dev/null)" != "$ss_rm_zp_type" ]]; then
    ss_rm_ok=0
    ss_rm_report+=" $ss_rm_zp-zprofile rc=$ss_rm_rc/$ss_rm_live_rc out=[$ss_rm_out | $ss_rm_live_out];"
  fi
done

# An unsearchable directory, also above a symlink's target, can hide a marked file, so the removal still refuses
if [[ $EUID -ne 0 ]]; then
  reset_setup_shell_fixture
  run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0
  chmod 000 "$setup_shell_home/.config/fish"
  ss_rm_rc=0
  ss_rm_out="$(run_setup_shell_cmd --setup-shell remove --dry-run 2>&1)" || ss_rm_rc=$?
  ss_rm_live_rc=0
  ss_rm_live_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_live_rc=$?
  chmod 755 "$setup_shell_home/.config/fish"
  if [[ $ss_rm_rc -ne 1 || "$ss_rm_out" != *"Cannot search directory"* ||
    $ss_rm_live_rc -ne 1 || "$ss_rm_live_out" != *"Cannot search directory"* ]] ||
    ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$setup_shell_home/.config/fish/config.fish"; then
    ss_rm_ok=0
    ss_rm_report+=" unsearchable-fish rc=$ss_rm_rc/$ss_rm_live_rc out=[$ss_rm_out | $ss_rm_live_out];"
  fi

  mkdir -p "$setup_shell_dir/locked_rm"
  chmod 000 "$setup_shell_dir/locked_rm"
  for ss_rm_lock in ".zprofile fish" ".config zsh"; do
    read -r ss_rm_lock_link ss_rm_lock_kind <<<"$ss_rm_lock"
    reset_setup_shell_fixture
    run_setup_shell_cmd --setup-shell "$ss_rm_lock_kind" >/dev/null 2>&1 || ss_rm_ok=0
    ln -s "$setup_shell_dir/locked_rm/x" "$setup_shell_home/$ss_rm_lock_link"
    ss_rm_rc=0
    ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
    if [[ $ss_rm_rc -ne 1 || "$ss_rm_out" != *"Refusing symlinked"* ]]; then
      ss_rm_ok=0
      ss_rm_report+=" locked-link($ss_rm_lock_link) rc=$ss_rm_rc out=[$ss_rm_out];"
    fi
  done
  chmod 755 "$setup_shell_dir/locked_rm"
fi

reset_setup_shell_fixture
mkdir -p "$setup_shell_dir/sym_cfg/fish"
printf '# >>> lightXDM TTY1 auto-start >>>\necho x\n# <<< lightXDM TTY1 auto-start <<<\n' >"$setup_shell_dir/sym_cfg/fish/config.fish"
ln -s "$setup_shell_dir/sym_cfg" "$setup_shell_home/.config"
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -eq 0 || "$ss_rm_out" != *"Refusing symlinked"* ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$setup_shell_dir/sym_cfg/fish/config.fish"; then
  ss_rm_ok=0
  ss_rm_report+=" sym-dir rc=$ss_rm_rc out=[$ss_rm_out];"
fi

reset_setup_shell_fixture
mkdir -p "$setup_shell_state/lightxdm"
printf '.config/zsh/.zprofile\n' >"$setup_shell_dir/sym_hooks_rec"
ln -s "$setup_shell_dir/sym_hooks_rec" "$ss_rm_hooks_rec"
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -eq 0 || "$ss_rm_out" != *"Refusing symlinked"* ]]; then
  ss_rm_ok=0
  ss_rm_report+=" sym-rec rc=$ss_rm_rc out=[$ss_rm_out];"
fi

# A state path lightXDM cannot use for the record names the path at fault and its remedy, removing nothing
ss_rm_state_cases=(
  "sym-local-state|$setup_shell_home/.local/state|=> $setup_shell_home/.local/state is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run."
  "file-local-state|$setup_shell_home/.local/state|=> $setup_shell_home/.local/state is not a directory; make it a real directory, then re-run."
  "sym-out-of-home-parent|$setup_shell_dir/state_link/state|=> $setup_shell_dir/state_link is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks, then re-run."
)
if [[ $EUID -ne 0 ]]; then
  printf -v ss_rm_perm_fix 'chmod u+rwx -- %q' "$setup_shell_state"
  ss_rm_state_cases+=("unsearchable-state|$setup_shell_state|=> Cannot search or write $setup_shell_state for $ss_rm_hooks_rec; fix permissions on $setup_shell_state ($ss_rm_perm_fix) and re-run.")
fi
for ss_rm_state_case in "${ss_rm_state_cases[@]}"; do
  IFS='|' read -r ss_rm_state_name ss_rm_state_home ss_rm_state_want <<<"$ss_rm_state_case"
  reset_setup_shell_fixture
  rm -rf "$setup_shell_dir/state_link" "$setup_shell_dir/state_real"
  run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0
  ss_rm_fish_sha="$(sha256sum <"$setup_shell_home/.config/fish/config.fish")"
  case "$ss_rm_state_name" in
    sym-local-state)
      mkdir -p "$setup_shell_home/.local" "$setup_shell_dir/state_real"
      ln -s "$setup_shell_dir/state_real" "$setup_shell_home/.local/state"
      ;;
    file-local-state)
      mkdir -p "$setup_shell_home/.local"
      printf 'not a directory\n' >"$setup_shell_home/.local/state"
      ;;
    sym-out-of-home-parent)
      mkdir -p "$setup_shell_dir/state_real/state"
      ln -s "$setup_shell_dir/state_real" "$setup_shell_dir/state_link"
      ;;
    unsearchable-state) chmod 000 "$setup_shell_state" ;;
  esac
  ss_rm_rc=0
  ss_rm_out="$(SETUP_SHELL_STATE="$ss_rm_state_home" run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
  [[ "$ss_rm_state_name" != unsearchable-state ]] || chmod 755 "$setup_shell_state"
  if [[ $ss_rm_rc -ne 1 || "$ss_rm_out" != *"$ss_rm_state_want"* ||
    "$(sha256sum <"$setup_shell_home/.config/fish/config.fish")" != "$ss_rm_fish_sha" ]]; then
    ss_rm_ok=0
    ss_rm_report+=" $ss_rm_state_name rc=$ss_rm_rc out=[$ss_rm_out];"
  fi
done
rm -rf "$setup_shell_dir/state_link" "$setup_shell_dir/state_real"

reset_setup_shell_fixture
printf '# >>> lightXDM TTY1 auto-start >>>\n' >"$setup_shell_home/.zprofile"
run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0
ss_rm_rc=0
ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
if [[ $ss_rm_rc -eq 0 || "$ss_rm_out" != *"incomplete lightXDM hook markers"* ||
  ! -f "$setup_shell_home/.config/fish/config.fish" ]]; then
  ss_rm_ok=0
  ss_rm_report+=" malformed-abort rc=$ss_rm_rc out=[$ss_rm_out];"
fi

if [[ $EUID -ne 0 ]]; then
  reset_setup_shell_fixture
  run_setup_shell_cmd --setup-shell fish >/dev/null 2>&1 || ss_rm_ok=0
  chmod 555 "$setup_shell_home/.config/fish"
  ss_rm_rc=0
  ss_rm_out="$(run_setup_shell_cmd --setup-shell remove --dry-run 2>&1)" || ss_rm_rc=$?
  if [[ $ss_rm_rc -ne 0 || "$ss_rm_out" != *"would remove"*".config/fish/config.fish"* ]]; then
    ss_rm_ok=0
    ss_rm_report+=" ro-dir-dry rc=$ss_rm_rc out=[$ss_rm_out];"
  fi
  ss_rm_rc=0
  ss_rm_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_rm_rc=$?
  chmod 755 "$setup_shell_home/.config/fish"
  if [[ $ss_rm_rc -eq 0 || "$ss_rm_out" != *"Cannot write directory for shell hook"* ||
    ! -f "$setup_shell_home/.config/fish/config.fish" ]]; then
    ss_rm_ok=0
    ss_rm_report+=" ro-dir-live rc=$ss_rm_rc out=[$ss_rm_out];"
  fi
fi

for bad_ss_rm in \
  "--de i3 --setup-shell remove" \
  "--de i3 --no-packages --setup-shell remove --dry-run" \
  "--recover --setup-shell remove" \
  "--setup-shell remove --no-packages" \
  "--setup-shell remove --setup-gpg remove" \
  "--status --setup-shell remove" \
  "--doctor --setup-shell remove" \
  "--update --setup-shell remove" \
  "--fix --setup-shell remove"; do
  ss_rm_rc=0
  read -r -a ss_rm_bad_args <<<"$bad_ss_rm"
  run_setup_shell_cmd "${ss_rm_bad_args[@]}" >/dev/null 2>&1 || ss_rm_rc=$?
  if [[ $ss_rm_rc -ne 1 ]]; then
    ss_rm_ok=0
    ss_rm_report+=" bad-combo($bad_ss_rm) rc=$ss_rm_rc;"
  fi
done

reset_setup_shell_fixture
run_setup_shell_cmd --setup-shell zsh >/dev/null 2>&1 || ss_rm_ok=0
if [[ $can_unshare -eq 1 ]]; then
  ss_rm_rc=0
  HOME="$setup_shell_home" XDG_STATE_HOME="$setup_shell_state" PATH="$setup_shell_bin:/usr/bin:/bin" \
    unshare -r bash "$REPO_ROOT/install.sh" --setup-shell remove >/dev/null 2>&1 || ss_rm_rc=$?
  if [[ $ss_rm_rc -ne 1 || ! -f "$setup_shell_home/.zprofile" ]]; then
    ss_rm_ok=0
    ss_rm_report+=" root-remove rc=$ss_rm_rc;"
  fi
  ss_rm_rc=0
  HOME="$setup_shell_home" XDG_STATE_HOME="$setup_shell_state" PATH="$setup_shell_bin:/usr/bin:/bin" \
    unshare -r bash "$REPO_ROOT/install.sh" --setup-shell remove --dry-run >/dev/null 2>&1 || ss_rm_rc=$?
  if [[ $ss_rm_rc -ne 0 || ! -f "$setup_shell_home/.zprofile" ]]; then
    ss_rm_ok=0
    ss_rm_report+=" root-remove-dry rc=$ss_rm_rc;"
  fi
fi

ss_rm_help="$(run_setup_shell_cmd --help 2>&1 || true)"
if [[ "$ss_rm_help" != *"--setup-shell <zsh|fish|auto|none|remove>"* ]]; then
  ss_rm_ok=0
  ss_rm_report+=" missing-help;"
fi

if [[ $ss_rm_ok -eq 1 ]]; then
  pass "install.sh --setup-shell remove strips managed zsh/fish and recorded hooks safely with --dry-run"
else
  fail "install.sh --setup-shell remove:$ss_rm_report"
fi

# An install writes the start block of a zsh or fish login shell itself where the guided setup would ask for it. A file that it
# leaves alone gets the note of the summary, and the preview names the same file and gives the same warning.
ss_ty_run() (
  unset ZDOTDIR XDG_CONFIG_HOME
  [[ "$ss_ty_kind" != outside ]] || export ZDOTDIR="$ss_ty_out" XDG_CONFIG_HOME="$ss_ty_out"
  FAKE_SHELL="/usr/bin/$ss_ty_shell" run_setup_shell_cmd "$@" 2>&1
)
ss_typed_install() { ss_ty_run --de i3 --no-packages --no-keyring "$@"; }
ss_ty_print() { stat -c '%F %i %s %.Y' "$ss_ty_file" 2>/dev/null || echo none; }
ss_ty_out="$setup_shell_dir/typed_outside"
for ss_ty_row in zsh:{missing,own-lines,custom,ambiguous,broken,readonly,link,outside,zshenv,none} fish:{missing,own-lines,custom,broken,link,outside,none} bash:missing; do
  ss_ty_shell="${ss_ty_row%%:*}" ss_ty_kind="${ss_ty_row#*:}" ss_ty_args=()
  ss_ty_report="" ss_ty_writes=0 ss_ty_note="WARNING: Login shell for testuser is /usr/bin/$ss_ty_shell, "
  reset_setup_shell_fixture
  rm -rf -- "$ss_ty_out"
  mkdir -p "$ss_ty_out/fish" "$setup_shell_home/.config/fish"
  ss_ty_file="$setup_shell_home/.zprofile"
  [[ "$ss_ty_shell" != fish ]] || ss_ty_file="$setup_shell_home/.config/fish/config.fish"
  case "$ss_ty_kind" in
    missing) ss_ty_writes=1 ss_ty_verb="would create" ;;
    own-lines) ss_ty_writes=1 ss_ty_verb="would append" ; printf '# my line\n' >"$ss_ty_file" ;;
    custom) ss_ty_note="" ; printf 'exec startx\n' >"$ss_ty_file" ;;
    ambiguous) ss_ty_note="/usr/bin/zsh — ambiguous TTY1 trigger " ; printf 'eval "exec startx"\n' >"$ss_ty_file" ;;
    broken) printf '# >>> lightXDM TTY1 auto-start >>>\n' >"$ss_ty_file" ;;
    readonly) printf '# my line\n' >"$ss_ty_file"; chmod 444 "$ss_ty_file" ;;
    link) printf '# my line\n' >"$setup_shell_home/real"; ln -s "$setup_shell_home/real" "$ss_ty_file" ;;
    zshenv) printf 'ZDOTDIR=~/.config/zsh\n' >"$setup_shell_home/.zshenv" ;;
    none) ss_ty_args=(--setup-shell none) ;;
  esac
  [[ "$ss_ty_shell" != bash ]] || ss_ty_writes=0 ss_ty_note=""
  ss_ty_before="$(ss_ty_print)"
  ss_ty_rc=0
  ss_ty_dry="$(ss_typed_install "${ss_ty_args[@]}" --dry-run)" || ss_ty_rc=$?
  [[ $ss_ty_rc -eq 0 && "$(ss_ty_print)" == "$ss_ty_before" ]] || ss_ty_report+=" [preview rc=$ss_ty_rc out=$ss_ty_dry]"
  ss_ty_live="$(ss_typed_install "${ss_ty_args[@]}")" || ss_ty_report+=" [install failed: $ss_ty_live]"
  # Both runs give the same warning, or both give none.
  [[ "$(grep -F 'WARNING:' <<<"$ss_ty_dry")" == "$(grep -F 'WARNING:' <<<"$ss_ty_live")" ]] ||
    ss_ty_report+=" [preview and install warn differently: $ss_ty_dry | $ss_ty_live]"
  if [[ $ss_ty_writes -eq 1 ]]; then
    [[ "$ss_ty_dry" == *"Shell hook ($ss_ty_shell): $ss_ty_verb "*"$ss_ty_file"* && "$ss_ty_dry$ss_ty_live" != *"WARNING:"* &&
      "$ss_ty_live" == *"Installed lightXDM shell hook ($ss_ty_shell) in $ss_ty_file."*"i3 will auto-start on TTY1"* ]] ||
      ss_ty_report+=" [block not announced: $ss_ty_dry | $ss_ty_live]"
    [[ "$ss_ty_kind" != own-lines ]] || [[ "$(head -n 1 "$ss_ty_file")" == '# my line' ]] || ss_ty_report+=" [own line lost]"
    ss_ty_before="$(ss_ty_print)"
    ss_ty_live="$(ss_typed_install)" || ss_ty_report+=" [second install failed]"
    [[ "$(ss_ty_print)" == "$ss_ty_before" && "$ss_ty_live" != *"shell hook"* && "$(grep -Fc '>>> lightXDM' "$ss_ty_file")" == 1 ]] ||
      ss_ty_report+=" [second install: $ss_ty_live]"
  else
    [[ "$(ss_ty_print)" == "$ss_ty_before" && "$ss_ty_dry$ss_ty_live" != *"hell hook ("* &&
      -z "$(find "$ss_ty_out" -name .zprofile -o -name config.fish)" ]] || ss_ty_report+=" [file not left alone: $ss_ty_live]"
    if [[ "$ss_ty_kind" == ambiguous ]]; then
      # The summary of the install names this file without a warning.
      [[ "$ss_ty_live" == *"$ss_ty_note"*"(~/.zprofile)"* && "$ss_ty_dry" == *"$ss_ty_note"*"(~/.zprofile)"* ]] ||
        ss_ty_report+=" [not named: $ss_ty_dry | $ss_ty_live]"
    elif [[ -n "$ss_ty_note" ]]; then
      [[ "$ss_ty_live" == *"$ss_ty_note"*"- Add the TTY1 auto-start block to "* ]] || ss_ty_report+=" [no way on: $ss_ty_live]"
    else
      [[ "$ss_ty_live" != *"WARNING:"* ]] || ss_ty_report+=" [warned: $ss_ty_live]"
    fi
  fi
  # The reproduce command must not add a block that this account does not have. --recover adds it, as --fix does.
  ss_ty_live="$(ss_ty_run --status)" || :
  case "$ss_ty_writes:$ss_ty_kind" in
    1:*) ss_ty_want=" --setup-shell $ss_ty_shell" ;;
    0:none) ss_ty_want=" --setup-shell none" ;;
    *) ss_ty_want="" ;;
  esac
  [[ "$ss_ty_live" == *"Reproduce with: "*" --de i3 --no-packages --no-keyring --password-login$ss_ty_want"$'\n'* ]] || ss_ty_report+=" [reproduce: $ss_ty_live]"
  if [[ "$ss_ty_kind" == none ]]; then
    ss_ty_dry="$(ss_ty_run --recover --dry-run)" || ss_ty_report+=" [recover preview failed]"
    [[ "$ss_ty_dry" == *"Shell hook ($ss_ty_shell): would create $ss_ty_file"* && ! -e "$ss_ty_file" ]] ||
      ss_ty_report+=" [recover preview: $ss_ty_dry]"
    ss_ty_live="$(ss_ty_run --recover)" || ss_ty_report+=" [recover failed]"
    [[ "$ss_ty_live" == *"Installed lightXDM shell hook ($ss_ty_shell) in $ss_ty_file."* && -f "$ss_ty_file" &&
      "$ss_ty_dry$ss_ty_live" != *"Note: Login shell"* ]] || ss_ty_report+=" [recover: $ss_ty_live]"
  elif [[ "$ss_ty_kind" == zshenv ]]; then
    ss_ty_live="$(ss_ty_run --recover)" || ss_ty_report+=" [recover failed]"
    [[ "$ss_ty_live" == *"Note: $setup_shell_home/.zshenv sets ZDOTDIR, "* && ! -e "$ss_ty_file" ]] || ss_ty_report+=" [recover: $ss_ty_live]"
  fi
  if [[ -z "$ss_ty_report" ]]; then
    pass "an install without --setup-shell sets up the login shell ($ss_ty_row)"
  else
    fail "an install without --setup-shell ($ss_ty_row):$ss_ty_report"
  fi
done

# The preview judges the user's own start line by the desktop that it previews.
reset_setup_shell_fixture
printf 'exec startx\n' >"$setup_shell_home/.zprofile"
ss_ty_dry="$(FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd --de gnome --no-packages --dry-run 2>&1)" || ss_ty_dry+=" failed"
if [[ "$ss_ty_dry" == *"WARNING: Login shell for testuser is "*"never runs ~/.wayland-session, which starts gnome"* && "$ss_ty_dry" != *" failed" ]]; then
  pass "the preview of an install names an own start line that never runs the chosen desktop"
else
  fail "preview with an own start line for another desktop (out=$ss_ty_dry)"
fi

# A stopped install names the block among the steps that are done.
reset_setup_shell_fixture
mkdir -p "$setup_shell_dir/no_pam_bin"
# shellcheck disable=SC2016  # The stand-in holds literal shell text.
printf '%s\n' '#!/usr/bin/env bash' '[[ "$*" != *pam.d/login* || ! -e "$HOME/.zprofile" ]] || exit 1' "exec '$setup_shell_bin/sudo' \"\$@\"" \
  >"$setup_shell_dir/no_pam_bin/sudo"
chmod +x "$setup_shell_dir/no_pam_bin/sudo"
ss_ty_rc=0
ss_ty_live="$(SETUP_SHELL_PATH="$setup_shell_dir/no_pam_bin:$setup_shell_bin:/usr/bin:/bin" FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd --de i3 --no-packages 2>&1)" || ss_ty_rc=$?
if [[ $ss_ty_rc -ne 0 && "$ss_ty_live" == *"Install stopped during configure_pam; already done: copy_dotfiles apply_shell_hook"$'\n'* ]] &&
  grep -Fq '>>> lightXDM' "$setup_shell_home/.zprofile"; then
  pass "a stopped install names the start block that it wrote among the steps that are done"
else
  fail "stopped install with a start block (rc=$ss_ty_rc out=$ss_ty_live)"
fi

# --setup-shell none only answers the question of an install.
ss_ty_report=""
for ss_ty_row in "--setup-shell none" "--setup-shell none --dry-run" "--recover --setup-shell none"; do
  read -r -a ss_ty_args <<<"$ss_ty_row"
  ss_ty_rc=0
  ss_ty_live="$(FAKE_SHELL=/usr/bin/zsh run_setup_shell_cmd "${ss_ty_args[@]}" 2>&1)" || ss_ty_rc=$?
  [[ $ss_ty_rc -eq 1 && "$ss_ty_live" == "=> --setup-shell none goes only with an install "*"--help" && "$ss_ty_live" != *$'\n'* ]] ||
    ss_ty_report+=" [$ss_ty_row rc=$ss_ty_rc out=$ss_ty_live]"
done
if [[ -z "$ss_ty_report" ]]; then
  pass "install.sh refuses --setup-shell none alone and with --recover"
else
  fail "--setup-shell none without an install:$ss_ty_report"
fi

# What an install changes without a question gets one line, the same in the preview: the end of a login without a password, and
# a saved choice that the command leaves out. A command that changes neither says nothing.
reset_setup_shell_fixture
ss_ty_report=""
mkdir -p "$setup_shell_dir/sddm.conf.d" "$setup_shell_dir/sddm_bin"
# shellcheck disable=SC2016  # The stand-in holds literal shell text.
sed -e 's/^    if .*getty@tty1.*/    [[ "${2:-}" != "${FAKE_DM:-}" ]] || { echo enabled; exit 0; }\n&/' \
  -e 's/^  list-unit-files)$/&\n    echo "${FAKE_DM:-} enabled"/' "$setup_shell_bin/systemctl" >"$setup_shell_dir/sddm_bin/systemctl"
chmod +x "$setup_shell_dir/sddm_bin/systemctl"
ss_ty_pwless="Note: sddm logs testuser in without a password today, but TTY1 will ask for it. To keep the login without a password, install with: --no-keyring --autologin (the keyring will not unlock by itself)"
ss_ty_gpg=", and write --setup-gpg gnome or --setup-gpg kwallet instead of --setup-gpg auto"
ss_ty_dropped() { printf 'Note: the last install of %s used %s. This command does not, so that saved choice is dropped. To keep it, add: %s' "$1" "$2" "$2"; }
while IFS='|' read -r ss_ty_user ss_ty_dm ss_ty_saved ss_ty_row ss_ty_want ss_ty_login; do
  reset_setup_shell_fixture
  mkdir -p "$setup_shell_state/lightxdm" "$setup_shell_home/.config/lightxdm"
  printf 'exec i3\n' >"$setup_shell_home/.config/lightxdm/.xinitrc-mywm"
  [[ -z "$ss_ty_saved" ]] || printf '%b' "$ss_ty_saved" >"$setup_shell_state/lightxdm/install-choices"
  printf '[Autologin]\nUser=%s\n' "$ss_ty_user" >"$setup_shell_dir/sddm.conf.d/a.conf"
  # A machine with an autologin file and no owner would leave the shared login alone, and so give no note anyway.
  [[ -z "$ss_ty_login" ]] || printf '%s\n' "$setup_shell_owner_uid" >"$setup_shell_etc/lightxdm/owner-uid"
  case "$ss_ty_login" in
    tty1-autologin) printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' \
      >"$setup_shell_etc/getty@tty1.service.d/lightxdm-autologin.conf" ;;
    other-owner) printf '%s\n' "$((setup_shell_owner_uid + 1))" >"$setup_shell_etc/lightxdm/owner-uid" ;;
  esac
  read -r -a ss_ty_args <<<"$ss_ty_row"
  for ss_ty_kind in "--dry-run" ""; do
    # Live, a login change needs the real root, a missing --no-packages the real pacman and Plasma its programs.
    # --setup-gpg would reload the real gpg-agent.
    [[ -n "$ss_ty_kind" || ( "$ss_ty_row" != @(*login*|*gpg*) && "$ss_ty_row" == *--no-packages* && "$ss_ty_row" != *plasma* ) ||
      "$ss_ty_row" == --update* ]] || continue
    ss_ty_rc=0
    ss_ty_live="$(MACHINE_OWNER_FILE="$setup_shell_etc/lightxdm/owner-uid" FAKE_DM="$ss_ty_dm" SDDM_CONF_DIRS="$setup_shell_dir/sddm.conf.d" SDDM_CONF="$setup_shell_dir/no.conf" \
      SETUP_SHELL_PATH="$setup_shell_dir/sddm_bin:$setup_shell_bin:/usr/bin:/bin" \
      run_setup_shell_cmd "${ss_ty_args[@]}" ${ss_ty_kind:+"$ss_ty_kind"} 2>&1)" || ss_ty_rc=$?
    ss_ty_notes="$(grep -E '^=> Note: (sddm logs|the last install)' <<<"$ss_ty_live")" || :
    case "$ss_ty_want" in
      "") [[ $ss_ty_rc -eq 0 && -z "$ss_ty_notes" ]] ;;
      login*)
        ss_ty_end=""
        [[ "$ss_ty_want" != *-keyring* ]] || ss_ty_end=", and leave out --keyring kwallet"
        [[ "$ss_ty_want" != *-gpg ]] || ss_ty_end+="$ss_ty_gpg"
        [[ $ss_ty_rc -eq 0 && "$ss_ty_notes" == "=> $ss_ty_pwless$ss_ty_end" ]]
        ;;
      *-gpg) [[ $ss_ty_rc -eq 0 && "$ss_ty_notes" == "=> $(ss_ty_dropped "${ss_ty_args[1]}" "${ss_ty_want%-gpg}")$ss_ty_gpg" ]] ;;
      *) [[ $ss_ty_rc -eq 0 && "$ss_ty_notes" == "=> $(ss_ty_dropped "${ss_ty_args[1]}" "$ss_ty_want")" ]] ;;
    esac || ss_ty_report+=" [$ss_ty_user|$ss_ty_dm|$ss_ty_saved|$ss_ty_row $ss_ty_kind rc=$ss_ty_rc notes=$ss_ty_notes out=$ss_ty_live]"
  done
done <<'EOF'
testuser|sddm.service||--de i3 --no-packages|login
testuser|||--de i3 --no-packages|
other|sddm.service||--de i3 --no-packages|
testuser|sddm.service||--de i3 --no-packages --password-login|
testuser|sddm.service||--de i3 --no-packages --no-keyring --autologin|
testuser|sddm.service||--de i3 --no-packages||tty1-autologin
testuser|sddm.service||--de i3 --no-packages||other-owner
testuser|sddm.service|de=i3\nno_packages=1\n|--update --non-interactive||owner
other||de=i3\nno_packages=1\nno_keyring=1\n|--de i3 --no-packages|--no-keyring
other||de=i3\nno_packages=1\nno_keyring=1\n|--de i3 --no-packages --no-keyring|
other||de=i3\nno_packages=1\nno_keyring=1\n|--de i3|--no-packages --no-keyring
other||de=mywm\nno_packages=1\nkeyring=kwallet\n|--de mywm --no-packages|--keyring kwallet
other||de=mywm\nno_packages=1\nkeyring=kwallet\n|--de mywm --no-packages --keyring gnome|
other||de=mywm\nno_packages=1\nkeyring=gnome\n|--de mywm --no-packages|
other||de=plasma\nno_packages=1\nkeyring=kwallet\n|--de plasma --no-packages|
other||de=xfce\nno_packages=0\nno_keyring=1\n|--de i3 --no-packages|
other||de=i3\nno_packages=0\nno_keyring=0\n|--de i3 --no-packages|
testuser|sddm.service||--de i3 --no-packages --setup-gpg auto|login-gpg
testuser|sddm.service||--de mywm --no-packages --keyring kwallet|login-keyring
testuser|sddm.service||--de mywm --no-packages --keyring kwallet --setup-gpg auto|login-keyring-gpg
other||de=i3\nno_packages=1\nno_keyring=1\n|--de i3 --no-packages --setup-gpg auto|--no-keyring-gpg
other||de=i3\nno_packages=1\nno_keyring=1\n|--de i3 --no-packages --setup-gpg gnome|--no-keyring
other||de=i3\nno_packages=1\n|--de i3 --setup-gpg auto|--no-packages
EOF
if [[ -z "$ss_ty_report" ]]; then
  pass "an install says that a login without a password ends and that a saved choice is dropped, and says nothing otherwise"
else
  fail "notes on what an install changes without a question:$ss_ty_report"
fi

# A hook written before XDG_STATE_HOME was set stands only in the default folder's record: --update refreshes it, and
# remove strips it together with that entry.
reset_setup_shell_fixture
ss_def_report=""
ss_def_state="$setup_shell_home/.local/state"
ss_def_rec="$ss_def_state/lightxdm/installed-shell-hooks"
ss_def_zsh="$setup_shell_home/.config/zsh/.zprofile"
mkdir -p "${ss_def_zsh%/*}"
printf '# keep custom zsh\n' >"$ss_def_zsh"
SETUP_SHELL_STATE="$ss_def_state" ZDOTDIR="${ss_def_zsh%/*}" run_setup_shell_cmd --setup-shell zsh >/dev/null 2>&1 ||
  ss_def_report+=" setup;"
printf '%s\n' other/config.fish ../escape >>"$ss_def_rec"
cp -- "$ss_def_zsh" "$setup_shell_dir/def_zsh.current"
grep -Fxv -- "$ss_block_note" "$setup_shell_dir/def_zsh.current" >"$ss_def_zsh" || ss_def_report+=" no-note;"
cp -- "$ss_def_zsh" "$setup_shell_dir/def_zsh.old"
ss_def_update() (
  export HOME="$setup_shell_home" XDG_STATE_HOME="$setup_shell_state" PATH="$setup_shell_bin:/usr/bin:/bin"
  unset ZDOTDIR XDG_CONFIG_HOME SUDO_USER
  refresh_managed_shell_hooks_on_update "$1" 2>&1
)
ss_def_out="$(ss_def_update 1)" || ss_def_report+=" update-dry-rc;"
[[ "$ss_def_out" == *"Shell hook (zsh): would update managed block in $ss_def_zsh"* &&
  "$ss_def_out" == *"WARNING: Ignoring unsafe shell hook record entry in $ss_def_rec: ../escape"* ]] &&
  cmp -s -- "$ss_def_zsh" "$setup_shell_dir/def_zsh.old" || ss_def_report+=" update-dry out=[$ss_def_out];"
ss_def_out="$(ss_def_update 0)" || ss_def_report+=" update-rc;"
[[ "$ss_def_out" == *"Updated lightXDM shell hook (zsh) in $ss_def_zsh."* ]] &&
  cmp -s -- "$ss_def_zsh" "$setup_shell_dir/def_zsh.current" || ss_def_report+=" update out=[$ss_def_out];"
grep -Fxq -- '.config/zsh/.zprofile' "$setup_shell_state/lightxdm/installed-shell-hooks" 2>/dev/null ||
  ss_def_report+=" refreshed zsh hook missing from the selected state folder;"
if [[ -z "$ss_def_report" ]]; then
  pass "--update refreshes a shell hook that only the default state folder recorded"
else
  fail "--update with a shell hook in the default state folder's record:$ss_def_report"
fi

# The refresh recorded the hook in the selected folder too: take that away for the case without an update.
rm -f -- "$setup_shell_state/lightxdm/installed-shell-hooks"
ss_def_report=""
ss_def_sums="$(sha256sum -- "$ss_def_zsh" "$ss_def_rec")"
ss_def_rc=0
ss_def_out="$(run_setup_shell_cmd --setup-shell remove --dry-run 2>&1)" || ss_def_rc=$?
[[ $ss_def_rc -eq 0 && "$ss_def_out" == *"would remove managed lightXDM block from $ss_def_zsh"* &&
  "$ss_def_out" == *"would drop removed entries from $ss_def_rec"* &&
  "$(sha256sum -- "$ss_def_zsh" "$ss_def_rec")" == "$ss_def_sums" ]] || ss_def_report+=" dry rc=$ss_def_rc out=[$ss_def_out];"
# A record there that cannot be trusted stops the removal, as one in the selected folder does.
mv -- "$ss_def_rec" "$setup_shell_dir/def_rec"
ln -s -- "$setup_shell_dir/def_rec" "$ss_def_rec"
ss_def_rc=0
ss_def_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_def_rc=$?
[[ $ss_def_rc -eq 1 && "$ss_def_out" == *"Refusing symlinked shell hook record: $ss_def_rec"* ]] &&
  cmp -s -- "$ss_def_zsh" "$setup_shell_dir/def_zsh.current" || ss_def_report+=" sym-rec rc=$ss_def_rc out=[$ss_def_out];"
mv -Tf -- "$setup_shell_dir/def_rec" "$ss_def_rec"
if [[ $EUID -ne 0 ]]; then
  chmod 555 "${ss_def_rec%/*}"
  ss_def_rc=0
  ss_def_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_def_rc=$?
  chmod 755 "${ss_def_rec%/*}"
  [[ $ss_def_rc -eq 1 && "$ss_def_out" == *"Cannot search or write ${ss_def_rec%/*} for $ss_def_rec"* ]] &&
    cmp -s -- "$ss_def_zsh" "$setup_shell_dir/def_zsh.current" || ss_def_report+=" ro-rec rc=$ss_def_rc out=[$ss_def_out];"
fi
ss_def_rc=0
ss_def_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_def_rc=$?
[[ $ss_def_rc -eq 0 && "$(cat -- "$ss_def_zsh")" == '# keep custom zsh' &&
  "$(cat -- "$ss_def_rec")" == $'other/config.fish\n../escape' ]] || ss_def_report+=" live rc=$ss_def_rc out=[$ss_def_out];"
# Without a record behind it, a symlinked default folder is only the reason for setting XDG_STATE_HOME.
rm -r -- "$ss_def_state"
mkdir -p "$setup_shell_dir/def_state"
ln -s -- "$setup_shell_dir/def_state" "$ss_def_state"
run_setup_shell_cmd --setup-shell zsh >/dev/null 2>&1 || ss_def_report+=" setup-default;"
ss_def_rc=0
ss_def_out="$(run_setup_shell_cmd --setup-shell remove 2>&1)" || ss_def_rc=$?
[[ $ss_def_rc -eq 0 && ! -e "$setup_shell_home/.zprofile" && "$ss_def_out" != *symlink* ]] ||
  ss_def_report+=" sym-state rc=$ss_def_rc out=[$ss_def_out];"
if [[ -z "$ss_def_report" ]]; then
  pass "install.sh --setup-shell remove finds a hook that only the default state folder recorded and drops that entry"
else
  fail "install.sh --setup-shell remove with the default state folder's record:$ss_def_report"
fi

# Unsearchable (000) and read-only (555) parent directories are caught before sudo or file edits
if [[ $EUID -ne 0 ]]; then
  ss_perm_home="$TMP_DIR/ss_perm_home"
  ss_perm_etc="$TMP_DIR/ss_perm_etc"
  mkdir -p "$ss_perm_home/.config/fish" "$ss_perm_home/.local/state/lightxdm" "$ss_perm_etc"
  printf 'de=i3\nno_packages=1\n' >"$ss_perm_home/.local/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$ss_perm_home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$ss_perm_home/.xinitrc"
  cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$ss_perm_home/.gpg-agent-gnome"
  mkdir -p "$ss_perm_home/.config/autostart"
  cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$ss_perm_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  chmod +x "$ss_perm_home/.xinitrc" "$ss_perm_home/.gpg-agent-gnome"
  printf '# existing fish\n' >"$ss_perm_home/.config/fish/config.fish"
  printf '#%%PAM-1.0\n' >"$ss_perm_etc/login"

  chmod 000 "$ss_perm_home/.config"
  : >"$setup_shell_sudo_log"
  set +e
  ss_unsearch_dry="$(env HOME="$ss_perm_home" XDG_STATE_HOME="$ss_perm_home/.local/state" PATH="$setup_shell_bin:/usr/bin:/bin" SETUP_SHELL_SUDO_LOG="$setup_shell_sudo_log" bash "$REPO_ROOT/install.sh" --setup-shell fish --dry-run 2>&1)"
  ss_unsearch_dry_rc=$?
  ss_unsearch_fix="$(env FAKE_SHELL=/usr/bin/fish HOME="$ss_perm_home" XDG_STATE_HOME="$ss_perm_home/.local/state" LOGIN_FILE="$ss_perm_etc/login" PATH="$setup_shell_bin:/usr/bin:/bin" SETUP_SHELL_SUDO_LOG="$setup_shell_sudo_log" bash "$REPO_ROOT/install.sh" --fix 2>&1)"
  ss_unsearch_fix_rc=$?
  set -e

  chmod 755 "$ss_perm_home/.config"
  chmod 555 "$ss_perm_home/.config/fish"
  set +e
  ss_ro_dry="$(env HOME="$ss_perm_home" XDG_STATE_HOME="$ss_perm_home/.local/state" PATH="$setup_shell_bin:/usr/bin:/bin" SETUP_SHELL_SUDO_LOG="$setup_shell_sudo_log" bash "$REPO_ROOT/install.sh" --setup-shell fish --dry-run 2>&1)"
  ss_ro_dry_rc=$?
  ss_ro_live="$(env HOME="$ss_perm_home" XDG_STATE_HOME="$ss_perm_home/.local/state" PATH="$setup_shell_bin:/usr/bin:/bin" SETUP_SHELL_SUDO_LOG="$setup_shell_sudo_log" bash "$REPO_ROOT/install.sh" --setup-shell fish 2>&1)"
  ss_ro_live_rc=$?
  ss_ro_fix="$(env FAKE_SHELL=/usr/bin/fish HOME="$ss_perm_home" XDG_STATE_HOME="$ss_perm_home/.local/state" LOGIN_FILE="$ss_perm_etc/login" PATH="$setup_shell_bin:/usr/bin:/bin" SETUP_SHELL_SUDO_LOG="$setup_shell_sudo_log" bash "$REPO_ROOT/install.sh" --fix 2>&1)"
  ss_ro_fix_rc=$?
  set -e
  chmod 755 "$ss_perm_home/.config/fish"

  if [[ $ss_unsearch_dry_rc -ne 0 && "$ss_unsearch_dry" == *"Cannot search directory for shell hook"* &&
    $ss_unsearch_fix_rc -ne 0 && "$ss_unsearch_fix" == *"Cannot search directory for shell hook"* &&
    $ss_ro_dry_rc -eq 0 && "$ss_ro_dry" == *"would append managed block"* &&
    $ss_ro_live_rc -ne 0 && "$ss_ro_live" == *"Cannot write directory for shell hook"* &&
    $ss_ro_fix_rc -ne 0 && "$ss_ro_fix" == *"Cannot write directory for shell hook"* &&
    ! -s "$setup_shell_sudo_log" ]]; then
    pass "install.sh check_shell_hook_path_safe catches unsearchable and read-only parent dirs before sudo or writes"
  else
    fail "check_shell_hook_path_safe perms (unsearch_dry=$ss_unsearch_dry_rc:$ss_unsearch_dry | unsearch_fix=$ss_unsearch_fix_rc:$ss_unsearch_fix | ro_dry=$ss_ro_dry_rc:$ss_ro_dry | ro_live=$ss_ro_live_rc:$ss_ro_live | ro_fix=$ss_ro_fix_rc:$ss_ro_fix | sudo=$(cat "$setup_shell_sudo_log"))"
  fi
fi

# --- Custom $ZDOTDIR and $XDG_CONFIG_HOME shell hook integration ---
xdg_ss_dir="$TMP_DIR/xdg_shell_hook_test"
xdg_ss_home="$xdg_ss_dir/home"
xdg_ss_etc="$xdg_ss_dir/etc"
xdg_ss_ok=1
xdg_ss_report=""
mkdir -p "$xdg_ss_home/.config/zsh" "$xdg_ss_home/.xdg-cfg/fish" "$xdg_ss_etc/pam.d" "$xdg_ss_etc/lightxdm" "$xdg_ss_etc/systemd/system" "$xdg_ss_etc/getty@tty1.service.d"
printf '#%%PAM-1.0\nauth include system-local-login\n' >"$xdg_ss_etc/pam.d/login"
: >"$setup_shell_sudo_log"
# Stands in for the host's homectl ahead of /usr/bin: any call means a run got past the $setup_shell_bin stub.
mkdir -p "$xdg_ss_dir/host-bin"
cat >"$xdg_ss_dir/host-bin/homectl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$xdg_ss_dir/host-homectl.log"
EOF
chmod +x "$xdg_ss_dir/host-bin/homectl"

run_xdg_ss_cmd() {
  env \
    -u XDG_STATE_HOME \
    HOME="$xdg_ss_home" \
    USER=testuser \
    LOGIN_FILE="$xdg_ss_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$xdg_ss_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$xdg_ss_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$xdg_ss_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$xdg_ss_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$xdg_ss_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$xdg_ss_etc/getty@tty1.service.d" \
    SETUP_SHELL_SUDO_LOG="$setup_shell_sudo_log" \
    PATH="$setup_shell_bin:$xdg_ss_dir/host-bin:/usr/bin:/bin" \
    "$@"
}

# 1. Custom ZDOTDIR inside HOME: preflight missing -> --setup-shell zsh -> preflight ok -> doctor ok
pf_zdot_miss="$(FAKE_SHELL=/usr/bin/zsh ZDOTDIR="$xdg_ss_home/.config/zsh/" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --preflight 2>&1)" || true
if [[ "$pf_zdot_miss" != *"--shell-snippet zsh >> ~/.config/zsh/.zprofile"* ]]; then
  xdg_ss_ok=0
  xdg_ss_report+=" zdotdir-preflight-miss=[$pf_zdot_miss];"
fi

printf '# keep zsh user line\n' >"$xdg_ss_home/.config/zsh/.zprofile"
ss_zdot_rc=0
ss_zdot_dry="$(ZDOTDIR="$xdg_ss_home/.config/zsh/" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh --dry-run 2>&1)" || ss_zdot_rc=$?
if [[ $ss_zdot_rc -ne 0 || "$ss_zdot_dry" != *"would append managed block to $xdg_ss_home/.config/zsh/.zprofile"* ]] ||
  grep -Fq "lightXDM TTY1 auto-start" "$xdg_ss_home/.config/zsh/.zprofile"; then
  xdg_ss_ok=0
  xdg_ss_report+=" zdotdir-dry rc=$ss_zdot_rc out=[$ss_zdot_dry];"
fi

ss_zdot_rc=0
ss_zdot_out="$(ZDOTDIR="$xdg_ss_home/.config/zsh/" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh 2>&1)" || ss_zdot_rc=$?
# Run again to verify idempotency and deduplicated installed-shell-hooks entry
ZDOTDIR="$xdg_ss_home/.config/zsh" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh >/dev/null 2>&1 || ss_zdot_rc=$?
hooks_rec="$xdg_ss_home/.local/state/lightxdm/installed-shell-hooks"
if [[ $ss_zdot_rc -ne 0 || ! -f "$hooks_rec" ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$xdg_ss_home/.config/zsh/.zprofile" ||
  [[ "$(grep -Fxc '.config/zsh/.zprofile' "$hooks_rec" 2>/dev/null || echo 0)" != "1" ]]; then
  xdg_ss_ok=0
  xdg_ss_report+=" zdotdir-apply rc=$ss_zdot_rc out=[$ss_zdot_out];"
fi

pf_zdot_ok_rc=0
pf_zdot_ok="$(FAKE_SHELL=/usr/bin/zsh ZDOTDIR="$xdg_ss_home/.config/zsh" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_zdot_ok_rc=$?
if [[ $pf_zdot_ok_rc -ne 0 || "$pf_zdot_ok" != *"TTY1 hook present in ~/.config/zsh/.zprofile"* ]]; then
  xdg_ss_ok=0
  xdg_ss_report+=" zdotdir-preflight-ok rc=$pf_zdot_ok_rc out=[$pf_zdot_ok];"
fi

# 2. Custom XDG_CONFIG_HOME inside HOME: setup-shell fish, preflight + doctor report ~/.xdg-cfg/fish/config.fish
ss_fish_rc=0
ss_fish_out="$(XDG_CONFIG_HOME="$xdg_ss_home/.xdg-cfg" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell fish 2>&1)" || ss_fish_rc=$?
if [[ $ss_fish_rc -ne 0 || ! -f "$xdg_ss_home/.xdg-cfg/fish/config.fish" ]] ||
  ! grep -Fxq "# >>> lightXDM TTY1 auto-start >>>" "$xdg_ss_home/.xdg-cfg/fish/config.fish" ||
  ! grep -Fxq ".xdg-cfg/fish/config.fish" "$hooks_rec"; then
  xdg_ss_ok=0
  xdg_ss_report+=" xdg-fish rc=$ss_fish_rc out=[$ss_fish_out];"
fi

# Check --doctor with installed dotfiles and custom XDG_CONFIG_HOME
FAKE_SHELL=/usr/bin/fish XDG_CONFIG_HOME="$xdg_ss_home/.xdg-cfg" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --de i3 --no-packages >/dev/null 2>&1 || true
doc_xdg_rc=0
doc_xdg_out="$(FAKE_SHELL=/usr/bin/fish XDG_CONFIG_HOME="$xdg_ss_home/.xdg-cfg" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || doc_xdg_rc=$?
if [[ "$doc_xdg_out" != *"/usr/bin/fish via ~/.xdg-cfg/fish/config.fish"* ]]; then
  xdg_ss_ok=0
  xdg_ss_report+=" xdg-doctor rc=$doc_xdg_rc out=[$doc_xdg_out];"
fi

# 3. Relative overrides fall back to default; out-of-home, '..' traversal, and symlinked overrides refuse
ss_rel_rc=0
ZDOTDIR="relative/zsh" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh --dry-run >/dev/null 2>&1 || ss_rel_rc=$?
if [[ $ss_rel_rc -ne 0 || -e "$xdg_ss_home/relative" ]]; then
  xdg_ss_ok=0
  xdg_ss_report+=" relative-zdotdir rc=$ss_rel_rc;"
fi

for bad_override in "ZDOTDIR=$xdg_ss_dir/outside" "ZDOTDIR=$xdg_ss_home/.config/../outside" "XDG_CONFIG_HOME=$xdg_ss_dir/outside_cfg" "XDG_CONFIG_HOME=$xdg_ss_home/.config/../outside_cfg"; do
  bad_var="${bad_override%%=*}"
  bad_val="${bad_override#*=}"
  bad_shell="zsh"
  [[ "$bad_var" == "XDG_CONFIG_HOME" ]] && bad_shell="fish"
  bad_rc=0
  bad_out="$(run_xdg_ss_cmd env "$bad_var=$bad_val" bash "$REPO_ROOT/install.sh" --setup-shell "$bad_shell" 2>&1)" || bad_rc=$?
  if [[ $bad_rc -eq 0 || -e "$bad_val" ]] ||
    [[ "$bad_out" != *"Refusing $bad_var outside HOME"* && "$bad_out" != *"'..' segments"* ]]; then
    xdg_ss_ok=0
    xdg_ss_report+=" bad-$bad_var($bad_val) rc=$bad_rc out=[$bad_out];"
  fi
done

ln -s "$xdg_ss_dir/outside_sym" "$xdg_ss_home/.symzsh"
sym_zdot_rc=0
sym_zdot_out="$(ZDOTDIR="$xdg_ss_home/.symzsh" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh 2>&1)" || sym_zdot_rc=$?
if [[ $sym_zdot_rc -eq 0 || -e "$xdg_ss_dir/outside_sym" || "$sym_zdot_out" != *"Refusing symlinked directory"* ]]; then
  xdg_ss_ok=0
  xdg_ss_report+=" sym-zdotdir rc=$sym_zdot_rc out=[$sym_zdot_out];"
fi

# 4. uninstall.sh --dry-run --json and live cleanup honor recorded hooks EVEN with ZDOTDIR/XDG_CONFIG_HOME unset,
# reject malicious entries in installed-shell-hooks, and remove installed-shell-hooks cleanly
printf '/etc/passwd\n../escape\n' >>"$hooks_rec"
printf 'sentinel\n' >"$xdg_ss_dir/escape"
un_xdg_dry_rc=0
un_xdg_dry_out="$(env -u ZDOTDIR -u XDG_CONFIG_HOME \
  TARGET_HOME="$xdg_ss_home" \
  LOGIN_FILE="$xdg_ss_etc/pam.d/login" \
  GNOME_SESSION_TYPE_DEST="$xdg_ss_etc/lightxdm/gnome-session-type.conf" \
  PAM_KEYRING_STATE="$xdg_ss_etc/lightxdm/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$xdg_ss_etc/lightxdm/pam-login-base" \
  DM_STATE_FILE="$xdg_ss_etc/lightxdm/disabled-display-managers" \
  OVERRIDE_DIR="$xdg_ss_etc/getty@tty1.service.d" \
  POLKIT_RULE="$xdg_ss_etc/49-nopasswd.rules" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$xdg_ss_dir/dry.err")" || un_xdg_dry_rc=$?
if [[ $un_xdg_dry_rc -ne 0 || -s "$xdg_ss_dir/dry.err" ]] ||
  ! python3 - "$un_xdg_dry_out" "$xdg_ss_home" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks.get(f"{home}/.config/zsh/.zprofile") == "remove", hooks
assert hooks.get(f"{home}/.xdg-cfg/fish/config.fish") == "remove", hooks
assert all("passwd" not in p and "escape" not in p for p in hooks), hooks
sfiles = {x["name"]: x["status"] for x in d["state_files"]["files"]}
assert sfiles.get("installed-shell-hooks") == "remove", sfiles
PY
then
  xdg_ss_ok=0
  xdg_ss_report+=" un-dry-json rc=$un_xdg_dry_rc err=$(cat "$xdg_ss_dir/dry.err") out=[$un_xdg_dry_out];"
fi

un_xdg_rc=0
if [[ $can_unshare -eq 1 ]]; then
  un_xdg_out="$(env -u ZDOTDIR -u XDG_CONFIG_HOME \
    TARGET_HOME="$xdg_ss_home" \
    LOGIN_FILE="$xdg_ss_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$xdg_ss_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$xdg_ss_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$xdg_ss_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$xdg_ss_etc/lightxdm/disabled-display-managers" \
    OVERRIDE_DIR="$xdg_ss_etc/getty@tty1.service.d" \
    POLKIT_RULE="$xdg_ss_etc/49-nopasswd.rules" \
    PATH="$setup_shell_bin:/usr/bin:/bin" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)" || un_xdg_rc=$?
else
  # shellcheck disable=SC2016 # $1 is intentionally evaluated by the inner bash -c process
  un_xdg_out="$(env -u ZDOTDIR -u XDG_CONFIG_HOME \
    TARGET_HOME="$xdg_ss_home" \
    bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1)" || un_xdg_rc=$?
fi
if [[ $un_xdg_rc -ne 0 || -e "$xdg_ss_home/.xdg-cfg/fish/config.fish" || ! -f "$xdg_ss_home/.config/zsh/.zprofile" ||
  -e "$hooks_rec" || ! -f "$xdg_ss_dir/escape" ]] ||
  grep -Fq "lightXDM TTY1 auto-start" "$xdg_ss_home/.config/zsh/.zprofile" ||
  ! grep -Fxq "# keep zsh user line" "$xdg_ss_home/.config/zsh/.zprofile"; then
  xdg_ss_ok=0
  xdg_ss_report+=" un-live rc=$un_xdg_rc out=[$un_xdg_out];"
fi

if [[ -s "$xdg_ss_dir/host-homectl.log" ]]; then
  xdg_ss_ok=0
  xdg_ss_report+=" host-homectl=[$(<"$xdg_ss_dir/host-homectl.log")];"
fi

if [[ $xdg_ss_ok -eq 1 ]]; then
  pass "install.sh and uninstall.sh honor in-home \$ZDOTDIR and \$XDG_CONFIG_HOME shell hooks safely"
else
  fail "custom ZDOTDIR/XDG_CONFIG_HOME shell hook integration:$xdg_ss_report"
fi

# Multiline ZDOTDIR and XDG_CONFIG_HOME overrides with a valid nondefault in-home prefix must never
# create, edit, propose, or remove configurations selected only by the truncated first line, while
# preserving ordinary overrides, relative XDG fallback, and independently recorded/default cleanup.
ml_ss_ok=1
ml_ss_report=""
rm -rf -- "$xdg_ss_home"
mkdir -p \
  "$xdg_ss_home/.config/zsh-ml" \
  "$xdg_ss_home/.xdg-ml/fish" \
  "$xdg_ss_home/.xdg-ml/autostart" \
  "$xdg_ss_home/.config/zsh-rec" \
  "$xdg_ss_home/.xdg-rec/fish" \
  "$xdg_ss_home/.xdg-rec/autostart" \
  "$xdg_ss_home/.config/fish" \
  "$xdg_ss_home/.config/autostart"
ml_zdot_prefix="$xdg_ss_home/.config/zsh-ml"
ml_zdot_file="$ml_zdot_prefix/.zprofile"
ml_zdot_env="$ml_zdot_prefix"$'\n'"extra"
ml_xdg_prefix="$xdg_ss_home/.xdg-ml"
ml_xdg_fish="$ml_xdg_prefix/fish/config.fish"
ml_xdg_autostart="$ml_xdg_prefix/autostart/lightxdm-gpg-agent-tty.desktop"
ml_xdg_env="$ml_xdg_prefix"$'\n'"extra"
ml_zdot_new="$xdg_ss_home/.config/zsh-ml-new"
ml_xdg_new="$xdg_ss_home/.xdg-ml-new"
printf '# distinct multiline zsh prefix\n# >>> lightXDM TTY1 auto-start >>>\necho old-zsh\n# <<< lightXDM TTY1 auto-start <<<\n' >"$ml_zdot_file"
printf '# distinct multiline fish prefix\n# >>> lightXDM TTY1 auto-start >>>\necho old-fish\n# <<< lightXDM TTY1 auto-start <<<\n' >"$ml_xdg_fish"
cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$ml_xdg_autostart"
ml_zdot_sha="$(sha256sum <"$ml_zdot_file")"
ml_xdg_fish_sha="$(sha256sum <"$ml_xdg_fish")"
ml_xdg_auto_sha="$(sha256sum <"$ml_xdg_autostart")"

# Relative XDG fallback and trailing slash on an ordinary XDG_CONFIG_HOME override stay unchanged
ml_rel_xdg_rc=0
ml_rel_xdg_out="$(XDG_CONFIG_HOME="relative/cfg" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell fish --dry-run 2>&1)" || ml_rel_xdg_rc=$?
ml_slash_xdg_rc=0
ml_slash_xdg_out="$(XDG_CONFIG_HOME="$xdg_ss_home/.xdg-rec/" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell fish --dry-run 2>&1)" || ml_slash_xdg_rc=$?
if [[ $ml_rel_xdg_rc -ne 0 || "$ml_rel_xdg_out" != *"$xdg_ss_home/.config/fish/config.fish"* || -e "$xdg_ss_home/relative" ||
  $ml_slash_xdg_rc -ne 0 || "$ml_slash_xdg_out" != *"$xdg_ss_home/.xdg-rec/fish/config.fish"* ]]; then
  ml_ss_ok=0
  ml_ss_report+=" rel-or-slash rel_rc=$ml_rel_xdg_rc slash_rc=$ml_slash_xdg_rc rel_out=[$ml_rel_xdg_out] slash_out=[$ml_slash_xdg_out];"
fi

# Standalone --setup-shell (dry-run and live) refuses multiline ZDOTDIR/XDG_CONFIG_HOME without editing or creating prefixes
for ml_mode in "--dry-run" ""; do
  ml_extra_args=()
  if [[ -n "$ml_mode" ]]; then
    ml_extra_args+=("$ml_mode")
  fi
  for ml_pair in \
    "ZDOTDIR:zsh:$ml_zdot_env" \
    "ZDOTDIR:zsh:$ml_zdot_new"$'\n'"extra" \
    "XDG_CONFIG_HOME:fish:$ml_xdg_env" \
    "XDG_CONFIG_HOME:fish:$ml_xdg_new"$'\n'"extra"; do
    ml_var="${ml_pair%%:*}"
    ml_rest="${ml_pair#*:}"
    ml_shell="${ml_rest%%:*}"
    ml_val="${ml_rest#*:}"
    ml_rc=0
    ml_out="$(run_xdg_ss_cmd env "$ml_var=$ml_val" bash "$REPO_ROOT/install.sh" --setup-shell "$ml_shell" "${ml_extra_args[@]}" 2>&1)" || ml_rc=$?
    if [[ $ml_rc -eq 0 || "$ml_out" != *"Refusing unsafe $ml_var path: newlines are not allowed."* ||
      "$ml_out" == *"'..' segments"* || "$ml_out" == *"would "* ]]; then
      ml_ss_ok=0
      ml_ss_report+=" setup-$ml_var-$ml_shell($ml_mode) rc=$ml_rc out=[$ml_out];"
    fi
  done
done
if [[ "$(sha256sum <"$ml_zdot_file")" != "$ml_zdot_sha" || "$(sha256sum <"$ml_xdg_fish")" != "$ml_xdg_fish_sha" ||
  -e "$ml_zdot_new" || -e "$ml_xdg_new" ]]; then
  ml_ss_ok=0
  ml_ss_report+=" setup-mutated-prefix;"
fi

# Quiet lookups (--status --json, --preflight --json, --doctor --json) stay silent on stderr and never inspect truncated prefixes
for ml_q_kind in zsh fish; do
  if [[ "$ml_q_kind" == "zsh" ]]; then
    ml_q_shell="/usr/bin/zsh"
    ml_q_var="ZDOTDIR"
    ml_q_val="$ml_zdot_env"
    ml_q_prefix="$ml_zdot_prefix"
  else
    ml_q_shell="/usr/bin/fish"
    ml_q_var="XDG_CONFIG_HOME"
    ml_q_val="$ml_xdg_env"
    ml_q_prefix="$ml_xdg_prefix"
  fi
  ml_st_rc=0
  ml_st_out="$(run_xdg_ss_cmd env FAKE_SHELL="$ml_q_shell" "$ml_q_var=$ml_q_val" \
    bash "$REPO_ROOT/install.sh" --status --json 2>"$xdg_ss_dir/ml_${ml_q_kind}_st.err")" || ml_st_rc=$?
  ml_pf_rc=0
  ml_pf_out="$(run_xdg_ss_cmd env FAKE_SHELL="$ml_q_shell" "$ml_q_var=$ml_q_val" \
    bash "$REPO_ROOT/install.sh" --preflight --json 2>"$xdg_ss_dir/ml_${ml_q_kind}_pf.err")" || ml_pf_rc=$?
  ml_doc_rc=0
  ml_doc_out="$(run_xdg_ss_cmd env FAKE_SHELL="$ml_q_shell" "$ml_q_var=$ml_q_val" \
    bash "$REPO_ROOT/install.sh" --doctor --json 2>"$xdg_ss_dir/ml_${ml_q_kind}_doc.err")" || ml_doc_rc=$?
  if [[ $ml_st_rc -ne 0 || $ml_pf_rc -ne 0 ||
    -s "$xdg_ss_dir/ml_${ml_q_kind}_st.err" || -s "$xdg_ss_dir/ml_${ml_q_kind}_pf.err" || -s "$xdg_ss_dir/ml_${ml_q_kind}_doc.err" ]] ||
    ! ST="$ml_st_out" PF="$ml_pf_out" DOC="$ml_doc_out" PREFIX="$ml_q_prefix" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
prefix = os.environ["PREFIX"]
st = json.loads(os.environ["ST"])["shell_hook"]
assert st["state"] == "outside-home" and st["path"] is None, st
pf = {c["name"]: c for c in json.loads(os.environ["PF"])["checks"]}["Login shell"]
assert pf["status"] == "warn" and "outside HOME" in pf["detail"] and "--setup-shell" not in pf["detail"], pf
assert f"{prefix}/.zprofile" not in pf["detail"] and f"{prefix}/fish/config.fish" not in pf["detail"], pf
doc = {c["name"]: c for c in json.loads(os.environ["DOC"])["checks"]}
if "Login shell auto-start" in doc:
    assert doc["Login shell auto-start"]["status"] == "fail" and "outside HOME" in doc["Login shell auto-start"]["detail"], doc
PY
  then
    ml_ss_ok=0
    ml_ss_report+=" quiet-$ml_q_kind st_rc=$ml_st_rc pf_rc=$ml_pf_rc doc_rc=$ml_doc_rc st_err=$(cat "$xdg_ss_dir/ml_${ml_q_kind}_st.err") pf_err=$(cat "$xdg_ss_dir/ml_${ml_q_kind}_pf.err") doc_err=$(cat "$xdg_ss_dir/ml_${ml_q_kind}_doc.err");"
  fi
done

# Install legitimate default and independently recorded custom hooks, then verify --setup-shell remove
# (preview and live) ignores multiline env candidates while removing recorded and default hooks.
run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh >/dev/null 2>&1 || ml_ss_ok=0
run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell fish >/dev/null 2>&1 || ml_ss_ok=0
ZDOTDIR="$xdg_ss_home/.config/zsh-rec" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh >/dev/null 2>&1 || ml_ss_ok=0
XDG_CONFIG_HOME="$xdg_ss_home/.xdg-rec" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell fish >/dev/null 2>&1 || ml_ss_ok=0
ml_hooks_rec="$xdg_ss_home/.local/state/lightxdm/installed-shell-hooks"

ml_rm_dry_rc=0
ml_rm_dry_out="$(ZDOTDIR="$ml_zdot_env" XDG_CONFIG_HOME="$ml_xdg_env" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell remove --dry-run 2>&1)" || ml_rm_dry_rc=$?
if [[ $ml_rm_dry_rc -ne 0 ||
  "$ml_rm_dry_out" != *"Ignoring unsafe or out-of-HOME ZDOTDIR"* ||
  "$ml_rm_dry_out" != *"Ignoring unsafe or out-of-HOME XDG_CONFIG_HOME"* ||
  "$ml_rm_dry_out" != *"would remove $xdg_ss_home/.zprofile"* ||
  "$ml_rm_dry_out" != *"would remove $xdg_ss_home/.config/fish/config.fish"* ||
  "$ml_rm_dry_out" != *"would remove $xdg_ss_home/.config/zsh-rec/.zprofile"* ||
  "$ml_rm_dry_out" != *"would remove $xdg_ss_home/.xdg-rec/fish/config.fish"* ||
  "$ml_rm_dry_out" == *"$ml_zdot_file"* || "$ml_rm_dry_out" == *"$ml_xdg_fish"* ||
  "$(sha256sum <"$ml_zdot_file")" != "$ml_zdot_sha" || "$(sha256sum <"$ml_xdg_fish")" != "$ml_xdg_fish_sha" ]]; then
  ml_ss_ok=0
  ml_ss_report+=" rm-dry rc=$ml_rm_dry_rc out=[$ml_rm_dry_out];"
fi

ml_rm_rc=0
ml_rm_out="$(ZDOTDIR="$ml_zdot_env" XDG_CONFIG_HOME="$ml_xdg_env" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell remove 2>&1)" || ml_rm_rc=$?
if [[ $ml_rm_rc -ne 0 ||
  -e "$xdg_ss_home/.zprofile" || -e "$xdg_ss_home/.config/fish/config.fish" ||
  -e "$xdg_ss_home/.config/zsh-rec/.zprofile" || -e "$xdg_ss_home/.xdg-rec/fish/config.fish" ||
  -e "$ml_hooks_rec" ||
  "$(sha256sum <"$ml_zdot_file")" != "$ml_zdot_sha" || "$(sha256sum <"$ml_xdg_fish")" != "$ml_xdg_fish_sha" ]]; then
  ml_ss_ok=0
  ml_ss_report+=" rm-live rc=$ml_rm_rc out=[$ml_rm_out];"
fi

# Re-install default + independently recorded hooks and GPG autostart entries; verify uninstall.sh
# (--dry-run --json and live) ignores malformed multiline env candidates while retaining recorded and default cleanup.
run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh >/dev/null 2>&1 || ml_ss_ok=0
run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell fish >/dev/null 2>&1 || ml_ss_ok=0
ZDOTDIR="$xdg_ss_home/.config/zsh-rec" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell zsh >/dev/null 2>&1 || ml_ss_ok=0
XDG_CONFIG_HOME="$xdg_ss_home/.xdg-rec" run_xdg_ss_cmd bash "$REPO_ROOT/install.sh" --setup-shell fish >/dev/null 2>&1 || ml_ss_ok=0
cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$xdg_ss_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$xdg_ss_home/.xdg-rec/autostart/lightxdm-gpg-agent-tty.desktop"
ml_auto_sum="$(sha256sum <"$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop")"
printf '%s  .xdg-rec/autostart/lightxdm-gpg-agent-tty.desktop\n' "${ml_auto_sum%% *}" >"$xdg_ss_home/.local/state/lightxdm/installed-dotfiles"

ml_un_dry_rc=0
ml_un_dry_out="$(env \
  ZDOTDIR="$ml_zdot_env" \
  XDG_CONFIG_HOME="$ml_xdg_env" \
  TARGET_HOME="$xdg_ss_home" \
  LOGIN_FILE="$xdg_ss_etc/pam.d/login" \
  GNOME_SESSION_TYPE_DEST="$xdg_ss_etc/lightxdm/gnome-session-type.conf" \
  PAM_KEYRING_STATE="$xdg_ss_etc/lightxdm/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$xdg_ss_etc/lightxdm/pam-login-base" \
  DM_STATE_FILE="$xdg_ss_etc/lightxdm/disabled-display-managers" \
  OVERRIDE_DIR="$xdg_ss_etc/getty@tty1.service.d" \
  POLKIT_RULE="$xdg_ss_etc/49-nopasswd.rules" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$xdg_ss_dir/ml_un_dry.err")" || ml_un_dry_rc=$?
if [[ $ml_un_dry_rc -ne 0 || -s "$xdg_ss_dir/ml_un_dry.err" ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B - "$ml_un_dry_out" "$xdg_ss_home" "$ml_zdot_file" "$ml_xdg_fish" "$ml_xdg_autostart" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
home, ml_zdot, ml_fish, ml_auto = sys.argv[2:6]
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks.get(f"{home}/.zprofile") == "remove", hooks
assert hooks.get(f"{home}/.config/fish/config.fish") == "remove", hooks
assert hooks.get(f"{home}/.config/zsh-rec/.zprofile") == "remove", hooks
assert hooks.get(f"{home}/.xdg-rec/fish/config.fish") == "remove", hooks
assert ml_zdot not in hooks and ml_fish not in hooks, hooks
dotfiles = {x["path"]: x["action"] for x in d["dotfiles"]}
assert dotfiles.get(f"{home}/.config/autostart/lightxdm-gpg-agent-tty.desktop") == "remove", dotfiles
assert dotfiles.get(f"{home}/.xdg-rec/autostart/lightxdm-gpg-agent-tty.desktop") == "remove", dotfiles
assert ml_auto not in dotfiles, dotfiles
assert all(ml_zdot not in a and ml_fish not in a and ml_auto not in a for a in d["actions"]), d["actions"]
PY
then
  ml_ss_ok=0
  ml_ss_report+=" un-dry rc=$ml_un_dry_rc err=$(cat "$xdg_ss_dir/ml_un_dry.err") out=[$ml_un_dry_out];"
fi

ml_un_rc=0
if [[ $can_unshare -eq 1 ]]; then
  ml_un_out="$(env \
    ZDOTDIR="$ml_zdot_env" \
    XDG_CONFIG_HOME="$ml_xdg_env" \
    TARGET_HOME="$xdg_ss_home" \
    LOGIN_FILE="$xdg_ss_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$xdg_ss_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$xdg_ss_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$xdg_ss_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$xdg_ss_etc/lightxdm/disabled-display-managers" \
    OVERRIDE_DIR="$xdg_ss_etc/getty@tty1.service.d" \
    POLKIT_RULE="$xdg_ss_etc/49-nopasswd.rules" \
    PATH="$setup_shell_bin:/usr/bin:/bin" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)" || ml_un_rc=$?
else
  # shellcheck disable=SC2016 # $1 is intentionally evaluated by the inner bash -c process
  ml_un_out="$(env \
    ZDOTDIR="$ml_zdot_env" \
    XDG_CONFIG_HOME="$ml_xdg_env" \
    TARGET_HOME="$xdg_ss_home" \
    bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1)" || ml_un_rc=$?
fi
if [[ $ml_un_rc -ne 0 ||
  -e "$xdg_ss_home/.zprofile" || -e "$xdg_ss_home/.config/fish/config.fish" ||
  -e "$xdg_ss_home/.config/zsh-rec/.zprofile" || -e "$xdg_ss_home/.xdg-rec/fish/config.fish" ||
  -e "$xdg_ss_home/.config/autostart/lightxdm-gpg-agent-tty.desktop" ||
  -e "$xdg_ss_home/.xdg-rec/autostart/lightxdm-gpg-agent-tty.desktop" ||
  -e "$ml_hooks_rec" ||
  "$(sha256sum <"$ml_zdot_file")" != "$ml_zdot_sha" ||
  "$(sha256sum <"$ml_xdg_fish")" != "$ml_xdg_fish_sha" ||
  "$(sha256sum <"$ml_xdg_autostart")" != "$ml_xdg_auto_sha" ]]; then
  ml_ss_ok=0
  ml_ss_report+=" un-live rc=$ml_un_rc out=[$ml_un_out];"
fi

if [[ $ml_ss_ok -eq 1 ]]; then
  pass "install.sh and uninstall.sh reject multiline \$ZDOTDIR and \$XDG_CONFIG_HOME overrides without touching truncated prefixes"
else
  fail "multiline ZDOTDIR/XDG_CONFIG_HOME safety:$ml_ss_report"
fi

# A failed rename and an unmatched marker leave only those two custom paths for the next uninstall.
if (
  export HOME="$xdg_ss_dir/retry-home" TARGET_HOME="$xdg_ss_dir/retry-home"
  export MACHINE_OWNER_FILE="$xdg_ss_dir/other-owner" PATH="$setup_shell_bin:/usr/bin:/bin"
  export ZDOTDIR="$HOME/custom zsh" XDG_CONFIG_HOME="$HOME/custom fish" XDG_STATE_HOME="$xdg_ss_dir/retry state"
  record="$XDG_STATE_HOME/lightxdm/installed-shell-hooks"
  zsh="$ZDOTDIR/.zprofile" fish="$XDG_CONFIG_HOME/fish/config.fish"
  begin='# >>> lightXDM TTY1 auto-start >>>' end='# <<< lightXDM TTY1 auto-start <<<'
  mkdir -p "${record%/*}" "$ZDOTDIR" "${fish%/*}" "$xdg_ss_dir/retry-bin"
  printf '%s\n' "$((EUID + 2000))" >"$MACHINE_OWNER_FILE"
  printf '%s\n' '# keep zsh' "$begin" managed "$end" >"$zsh"
  printf '%s\n' '# keep fish' "$begin" managed >"$fish"
  cp -- "$fish" "$xdg_ss_dir/malformed.orig"
  printf '%s\n' "$begin" managed "$end" >"$HOME/old.zsh"
  printf '# user profile\n' >"$HOME/user.zsh"
  printf '%s\n' 'custom zsh/.zprofile' 'custom fish/fish/config.fish' >"$xdg_ss_dir/pending"
  cp -- "$xdg_ss_dir/pending" "$record"
  save_install_choices i3 1 || exit 1
  unset XDG_STATE_HOME
  printf '%s\n' old.zsh missing/.zprofile user.zsh ../escape 'custom zsh/.zprofile' >>"$record"
  ln -- "$record" "$xdg_ss_dir/original-record"
  cat >"$xdg_ss_dir/retry-bin/mv" <<'EOF'
#!/usr/bin/env bash
[[ "${!#}" != "$HOME/custom zsh/.zprofile" ]] || exit 1
exec /usr/bin/mv "$@"
EOF
  chmod +x "$xdg_ss_dir/retry-bin/mv"

  bash "$REPO_ROOT/uninstall.sh" --dry-run --json >"$xdg_ss_dir/retry-preview" || exit 1
  python3 - "$xdg_ss_dir/retry-preview" "$record" "$fish" <<'PY' || exit 1
import json, sys
with open(sys.argv[1]) as preview:
    plan = json.load(preview)
state = plan["state_files"]
assert any(f["path"] == sys.argv[2] and f["status"] == "keep" for f in state["files"]), state
assert not state["remove_dir_if_empty"] and f"Would remove {sys.argv[2]}." not in plan["actions"], state
assert any(h["path"] == sys.argv[3] and h["status"] == "malformed-markers" for h in plan["shell_hooks"])
assert any("custom fish/fish/config.fish" in a and sys.argv[2] in a for a in plan["actions"])
PY
  [[ "$record" -ef "$xdg_ss_dir/original-record" && -f "$HOME/old.zsh" ]] || exit 1
  rc=0
  PATH="$xdg_ss_dir/retry-bin:$PATH" bash "$REPO_ROOT/uninstall.sh" >"$xdg_ss_dir/retry.log" 2>&1 || rc=$?
  grep -Fq "Failed updating $zsh" "$xdg_ss_dir/retry.log" || exit 1
  [[ $rc -eq 1 && ! -e "${record%/*}/install-choices" && ! -e "$HOME/old.zsh" && "$(<"$HOME/user.zsh")" == '# user profile' &&
    ! "$record" -ef "$xdg_ss_dir/original-record" ]] && cmp -s "$record" "$xdg_ss_dir/pending" &&
    cmp -s "$fish" "$xdg_ss_dir/malformed.orig" && grep -Fxq "$begin" "$zsh" || exit 1

  rc=0
  unset ZDOTDIR XDG_CONFIG_HOME
  bash "$REPO_ROOT/uninstall.sh" >>"$xdg_ss_dir/retry.log" 2>&1 || rc=$?
  [[ $rc -eq 1 && "$(<"$zsh")" == '# keep zsh' && "$(<"$record")" == 'custom fish/fish/config.fish' ]] &&
    cmp -s "$fish" "$xdg_ss_dir/malformed.orig" || exit 1
  printf '%s\n' "$end" >>"$fish"
  bash "$REPO_ROOT/uninstall.sh" >>"$xdg_ss_dir/retry.log" 2>&1 &&
    [[ "$(<"$zsh")" == '# keep zsh' && "$(<"$fish")" == '# keep fish' && ! -e "${record%/*}" ]]
); then
  pass "uninstall.sh retains unresolved custom hooks and their state location for retry without shell or state overrides"
else
  fail "uninstall.sh partial custom hook cleanup ($(cat "$xdg_ss_dir/retry.log" 2>/dev/null || true))"
fi

# --update (dry-run & live) refreshes outdated managed zsh/fish shell hooks including installed-shell-hooks
# while keeping surrounding lines, file modes, and custom unmarked triggers untouched, and warns safely
# on symlinks/incomplete markers; main, --recover, and --guided use inspect_shell_hook_status parity.
upd_ss_ok=1
upd_ss_report=""
upd_ss_dir="$TMP_DIR/update_shell_hook_test"
upd_ss_home="$upd_ss_dir/home"
upd_ss_etc="$upd_ss_dir/etc"
mkdir -p "$upd_ss_home/.local/state/lightxdm" "$upd_ss_home/.config/custom" \
  "$upd_ss_home/.config/fish" "$upd_ss_etc/pam.d" "$upd_ss_etc/lightxdm" "$upd_ss_etc/getty@tty1.service.d" \
  "$upd_ss_dir/empty_sess"
printf 'de=i3\nno_packages=1\n' >"$upd_ss_home/.local/state/lightxdm/install-choices"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$upd_ss_etc/pam.d/login"
cat >"$upd_ss_home/.zprofile" <<'EOF'
# keep before zsh line
# >>> lightXDM TTY1 auto-start >>>
[[ -z "${DISPLAY:-}" ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
# keep after zsh line
EOF
chmod 640 "$upd_ss_home/.zprofile"
cat >"$upd_ss_home/.config/custom/hook.fish" <<'EOF'
# keep before fish line
# >>> lightXDM TTY1 auto-start >>>
if status is-login
  exec startx
end
# <<< lightXDM TTY1 auto-start <<<
# keep after fish line
EOF
chmod 600 "$upd_ss_home/.config/custom/hook.fish"
printf '.config/custom/hook.fish\n' >"$upd_ss_home/.local/state/lightxdm/installed-shell-hooks"
cat >"$upd_ss_home/.config/fish/config.fish" <<'EOF'
# user-managed fish trigger stays untouched
if status is-login; and test -z "$DISPLAY"; exec startx; end
EOF

run_upd_ss_cmd() {
  env -u SHELLOPTS -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$upd_ss_home" USER=testuser \
    PATH="$setup_shell_bin:$PATH" \
    LOGIN_FILE="$upd_ss_etc/pam.d/login" \
    PAM_KEYRING_STATE="$upd_ss_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$upd_ss_etc/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$upd_ss_etc/lightxdm/gnome-session-type.conf" \
    DM_STATE_FILE="$upd_ss_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$upd_ss_etc/dm.link" \
    AUTOLOGIN_DROPIN_DIR="$upd_ss_etc/getty@tty1.service.d" \
    SETUP_SHELL_SUDO_LOG="$upd_ss_dir/sudo.log" \
    SESSION_ROOT="$upd_ss_dir/empty_sess" \
    bash "$REPO_ROOT/install.sh" "$@"
}

# 1) main, --recover, and --guided detect outdated managed zsh hook
upd_rec_rc=0
upd_rec_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --recover --dry-run 2>&1)" || upd_rec_rc=$?
if [[ $upd_rec_rc -ne 0 || "$upd_rec_out" != *"Shell hook (zsh): would update managed block in $upd_ss_home/.zprofile"* ||
  "$upd_rec_out" == *"--setup-shell zsh"* ]]; then
  upd_ss_ok=0
  upd_ss_report+=" recover-stale rc=$upd_rec_rc out=[$upd_rec_out];"
fi
# A dry run writes nothing, so a read-only hook file must not stop --recover --dry-run --setup-shell.
if [[ $EUID -ne 0 && -f "$upd_ss_home/.zprofile" ]]; then
  upd_ro_mode="$(stat -c '%a' "$upd_ss_home/.zprofile")"
  chmod 444 "$upd_ss_home/.zprofile"
  upd_ro_rc=0
  upd_ro_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --recover --dry-run --setup-shell zsh 2>&1)" || upd_ro_rc=$?
  chmod 555 "$upd_ss_home/.config/custom"
  upd_ro_dry="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --dry-run 2>&1)" || upd_ss_ok=0
  chmod 755 "$upd_ss_home/.config/custom"
  chmod "$upd_ro_mode" "$upd_ss_home/.zprofile"
  if [[ "$upd_ro_dry" != *"Shell hook: $upd_ss_home/.zprofile (stays: not writable; --update)"* ||
    "$upd_ro_dry" != *"Shell hook: $upd_ss_home/.config/custom/hook.fish (stays: not writable; --update)"* ||
    "$upd_ro_dry" == *"would update managed block in"* ]]; then
    upd_ss_ok=0
    upd_ss_report+=" update-dry-readonly-hook out=[$upd_ro_dry];"
  fi
  if [[ $upd_ro_rc -ne 0 || "$upd_ro_out" == *"Cannot write"* ]]; then
    upd_ss_ok=0
    upd_ss_report+=" recover-dry-readonly-hook rc=$upd_ro_rc out=[$upd_ro_out];"
  fi
fi
upd_main_rc=0
upd_main_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --de i3 --no-packages --no-keyring --setup-shell none --non-interactive 2>&1)" || upd_main_rc=$?
if [[ $upd_main_rc -ne 0 || "$upd_main_out" != *"older lightXDM TTY1 auto-start block"* || "$upd_main_out" != *"--setup-shell zsh"* ]]; then
  upd_ss_ok=0
  upd_ss_report+=" main-stale rc=$upd_main_rc out=[$upd_main_out];"
fi
upd_g_rc=0
upd_g_out="$(printf '9\n1\nn\n' | env -u SHELLOPTS -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
  HOME="$upd_ss_home" USER=testuser FAKE_SHELL=/usr/bin/zsh \
  PATH="$setup_shell_bin:$PATH" \
  LOGIN_FILE="$upd_ss_etc/pam.d/login" \
  PAM_KEYRING_STATE="$upd_ss_etc/lightxdm/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$upd_ss_etc/lightxdm/pam-login-base" \
  GNOME_SESSION_TYPE_DEST="$upd_ss_etc/lightxdm/gnome-session-type.conf" \
  DM_STATE_FILE="$upd_ss_etc/lightxdm/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$upd_ss_etc/dm.link" \
  AUTOLOGIN_DROPIN_DIR="$upd_ss_etc/getty@tty1.service.d" \
  SETUP_SHELL_SUDO_LOG="$upd_ss_dir/sudo.log" \
  SESSION_ROOT="$upd_ss_dir/empty_sess" \
  bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || upd_g_rc=$?
if [[ $upd_g_rc -ne 0 || "$upd_g_out" != *"Update older auto-start hook in ~/.zprofile (--setup-shell zsh)?"* ||
  "$upd_g_out" != *"Equivalent command: "*" --setup-shell none"$'\n'* || "$upd_g_out" == *"would update managed block"* ]]; then
  upd_ss_ok=0
  upd_ss_report+=" guided-stale rc=$upd_g_rc out=[$upd_g_out];"
fi

# A zshenv file that sets ZDOTDIR: the wizard says so and offers no block for a ~/.zprofile that zsh does not read.
printf 'ZDOTDIR=~/.config/zsh\n' >"$upd_ss_home/.zshenv"
upd_g_rc=0
upd_g_out="$(printf '9\n1\n' | FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --guided --dry-run 2>&1)" || upd_g_rc=$?
if [[ $upd_g_rc -ne 0 || "$upd_g_out" != *$'\n'"Note: $upd_ss_home/.zshenv sets ZDOTDIR, so zsh reads another .zprofile than ~/.zprofile — "*"Equivalent command: "* ||
  "$upd_g_out" == *"auto-start hook in"* ]]; then
  upd_ss_ok=0
  upd_ss_report+=" guided-zdotdir rc=$upd_g_rc out=[$upd_g_out];"
fi
rm -f -- "$upd_ss_home/.zshenv"

# A start block of the user's own: the wizard names one way on, not the snippet that would stand beside it.
cp -p -- "$upd_ss_home/.zprofile" "$upd_ss_dir/zprofile.stale"
printf 'eval "exec startx"\n' >"$upd_ss_home/.zprofile"
upd_g_rc=0
upd_g_out="$(printf '9\n1\n' | FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --guided --dry-run 2>&1)" || upd_g_rc=$?
if [[ "$upd_g_out" != *"Ambiguous TTY1 trigger in $upd_ss_home/.zprofile. "*"remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file, then run --setup-shell again."* ||
  "$upd_g_out" == *"cannot auto-configure"* || "$upd_g_out" == *"--shell-snippet"* ]]; then
  upd_ss_ok=0
  upd_ss_report+=" guided-ambiguous rc=$upd_g_rc out=[$upd_g_out];"
fi
cp -p -- "$upd_ss_dir/zprofile.stale" "$upd_ss_home/.zprofile"

# 2) --update --dry-run previews updating stale .zprofile & recorded custom fish hook without modifying files
upd_dry_rc=0
upd_dry_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --dry-run 2>&1)" || upd_dry_rc=$?
if [[ $upd_dry_rc -ne 0 ||
  "$upd_dry_out" != *"Shell hook (zsh): would update managed block in $upd_ss_home/.zprofile"* ||
  "$upd_dry_out" != *"Shell hook (fish): would update managed block in $upd_ss_home/.config/custom/hook.fish"* ||
  "$upd_dry_out" == *"older lightXDM TTY1 auto-start block"* ]] ||
  grep -Fq 'startx-attempts' "$upd_ss_home/.zprofile" ||
  grep -Fq 'startx-attempts' "$upd_ss_home/.config/custom/hook.fish"; then
  upd_ss_ok=0
  upd_ss_report+=" update-dry rc=$upd_dry_rc out=[$upd_dry_out];"
fi

# Failing to publish the zsh block leaves it intact and does not stop the recorded fish update.
upd_fish="$upd_ss_home/.config/custom/hook.fish"
cp -p -- "$upd_fish" "$upd_ss_dir/fish.stale"
mkdir -p "$upd_ss_dir/tmp"
upd_live_rc=0
upd_live_out="$(PATH="$ss_mv_bin:$PATH" TMPDIR="$upd_ss_dir/tmp" FAKE_SHELL=/usr/bin/zsh \
  run_upd_ss_cmd --update --non-interactive 2>&1)" || upd_live_rc=$?
if [[ $upd_live_rc -ne 0 || "$(stat -c '%a' "$upd_ss_home/.zprofile")" != 640 ||
  "$upd_live_out" != *"WARNING: Failed updating managed shell hook in $upd_ss_home/.zprofile"* ||
  -n "$(ls -A "$upd_ss_dir/tmp")" ]] || compgen -G "$upd_ss_home/..zprofile.lightxdm.*" >/dev/null ||
  ! cmp -s "$upd_ss_dir/zprofile.stale" "$upd_ss_home/.zprofile" ||
  ! grep -Fq 'startx-attempts' "$upd_fish"; then
  upd_ss_ok=0
  upd_ss_report+=" update after zsh rename failure rc=$upd_live_rc out=[$upd_live_out];"
fi
cp -p -- "$upd_ss_dir/fish.stale" "$upd_fish"

# 3) live --update refreshes outdated managed blocks, keeps custom file, modes & surrounding lines, then --doctor PASSes
upd_live_rc=0
upd_live_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --non-interactive 2>&1)" || upd_live_rc=$?
upd_doc_rc=0
upd_doc_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --doctor 2>&1)" || upd_doc_rc=$?
if [[ $upd_live_rc -ne 0 || $upd_doc_rc -ne 0 ||
  "$upd_live_out" != *"Updated lightXDM shell hook (zsh) in $upd_ss_home/.zprofile"* ||
  "$upd_live_out" != *"Updated lightXDM shell hook (fish) in $upd_ss_home/.config/custom/hook.fish"* ||
  "$upd_doc_out" != *"Doctor: PASS"* ||
  "$(stat -c '%a' "$upd_ss_home/.zprofile")" != "640" ||
  "$(stat -c '%a' "$upd_ss_home/.config/custom/hook.fish")" != "600" ]] ||
  ! grep -Fxq '# keep before zsh line' "$upd_ss_home/.zprofile" ||
  ! grep -Fxq '# keep after zsh line' "$upd_ss_home/.zprofile" ||
  ! grep -Fq 'startx-attempts' "$upd_ss_home/.zprofile" ||
  ! grep -Fq 'session-journal' "$upd_ss_home/.zprofile" ||
  ! grep -Fxq '# keep before fish line' "$upd_ss_home/.config/custom/hook.fish" ||
  ! grep -Fxq '# keep after fish line' "$upd_ss_home/.config/custom/hook.fish" ||
  ! grep -Fq 'startx-attempts' "$upd_ss_home/.config/custom/hook.fish" ||
  grep -Fq 'lightXDM TTY1 auto-start' "$upd_ss_home/.config/fish/config.fish"; then
  upd_ss_ok=0
  upd_ss_report+=" update-live rc=$upd_live_rc doc_rc=$upd_doc_rc doc=[$upd_doc_out] out=[$upd_live_out];"
fi

# The same block without its note counts as outdated, for zsh and for the recorded fish file.
for upd_note_file in "$upd_ss_home/.zprofile" "$upd_ss_home/.config/custom/hook.fish"; do
  cp -p -- "$upd_note_file" "$upd_ss_dir/hook.current"
  grep -Fxv -- "$ss_block_note" "$upd_ss_dir/hook.current" >"$upd_note_file" || upd_ss_ok=0
  upd_note_rc=0
  upd_note_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --non-interactive 2>&1)" || upd_note_rc=$?
  if [[ $upd_note_rc -ne 0 || "$upd_note_out" != *"Updated lightXDM shell hook"*"in $upd_note_file."* ]] ||
    ! grep -A1 -Fx '# >>> lightXDM TTY1 auto-start >>>' "$upd_note_file" | grep -Fxq -- "$ss_block_note" ||
    ! cmp -s -- "$upd_note_file" "$upd_ss_dir/hook.current"; then
    upd_ss_ok=0
    upd_ss_report+=" update-note $upd_note_file rc=$upd_note_rc out=[$upd_note_out];"
  fi
done

# 4) subsequent --update --dry-run is a clean no-op when hooks are current, and incomplete markers / symlinks warn without aborting update
upd_noop_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --dry-run 2>&1)" || upd_ss_ok=0
if [[ "$upd_noop_out" == *"would update managed block"* ]]; then
  upd_ss_ok=0
  upd_ss_report+=" update-noop out=[$upd_noop_out];"
fi
printf '# >>> lightXDM TTY1 auto-start >>>\nexec startx\n' >"$upd_ss_home/.zprofile"
upd_mal_dry_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --dry-run 2>&1)" || upd_ss_ok=0
upd_mal_live_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --non-interactive 2>&1)" || upd_ss_ok=0
if [[ "$upd_mal_dry_out" != *"incomplete lightXDM hook markers"* ||
  "$upd_mal_live_out" != *"WARNING: Found incomplete lightXDM hook markers"* ||
  "$upd_mal_live_out" != *"Nothing changed."* ]]; then
  upd_ss_ok=0
  upd_ss_report+=" update-malformed dry=[$upd_mal_dry_out] live=[$upd_mal_live_out];"
fi
rm -f "$upd_ss_home/.zprofile"
ln -s "$upd_ss_dir/missing_target" "$upd_ss_home/.zprofile"
upd_sym_live_out="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --non-interactive 2>&1)" || upd_ss_ok=0
if [[ "$upd_sym_live_out" != *"WARNING: Refusing symlinked shell hook file"* ||
  "$upd_sym_live_out" != *"cannot be trusted or read (symlink)"* ]]; then
  upd_ss_ok=0
  upd_ss_report+=" update-symlink live=[$upd_sym_live_out];"
fi

# 5) unreadable non-explicit secondary shell config stays silent during --update while explicit unreadable hook still reports
if [[ $(id -u) -ne 0 ]]; then
  printf '# untouched zsh profile\n' >"$upd_ss_home/.zprofile.reg"
  rm -f "$upd_ss_home/.zprofile"
  mv "$upd_ss_home/.zprofile.reg" "$upd_ss_home/.zprofile"
  chmod 000 "$upd_ss_home/.config/fish/config.fish"
  upd_nonexp_dry="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --dry-run 2>&1)" || upd_ss_ok=0
  upd_nonexp_live="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --non-interactive 2>&1)" || upd_ss_ok=0
  chmod 644 "$upd_ss_home/.config/fish/config.fish"
  if [[ "$upd_nonexp_dry" == *"config.fish"* || "$upd_nonexp_live" == *"config.fish"* ]]; then
    upd_ss_ok=0
    upd_ss_report+=" update-nonexplicit-unreadable dry=[$upd_nonexp_dry] live=[$upd_nonexp_live];"
  fi
  chmod 000 "$upd_ss_home/.zprofile"
  upd_exp_dry="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --dry-run 2>&1)" || upd_ss_ok=0
  upd_exp_live="$(FAKE_SHELL=/usr/bin/zsh run_upd_ss_cmd --update --non-interactive 2>&1)" || upd_ss_ok=0
  chmod 644 "$upd_ss_home/.zprofile"
  if [[ "$upd_exp_dry" != *"stays: unreadable; --update"* ||
    "$upd_exp_live" != *"WARNING: Cannot read shell hook $upd_ss_home/.zprofile during --update"* ]]; then
    upd_ss_ok=0
    upd_ss_report+=" update-explicit-unreadable dry=[$upd_exp_dry] live=[$upd_exp_live];"
  fi
fi

if [[ $upd_ss_ok -eq 1 ]]; then
  pass "install.sh --update refreshes outdated managed zsh/fish shell hooks safely while unifying hook diagnostics across main, --recover, and --guided"
else
  fail "install.sh --update shell hook refresh:$upd_ss_report"
fi

# --- install.sh --install-session ---
isess_dir="$TMP_DIR/install_session_test"
isess_home="$isess_dir/home"
isess_state="$isess_dir/state"
isess_etc="$isess_dir/etc"
isess_bin="$isess_dir/bin"
isess_xsess="$isess_dir/share/xsessions"
isess_wl="$isess_dir/share/wayland-sessions"
isess_custom="$isess_dir/custom"
isess_sudo_log="$isess_dir/sudo.log"
mkdir -p "$isess_home" "$isess_state" "$isess_etc/pam.d" "$isess_etc/lightxdm" "$isess_etc/systemd/system" \
  "$isess_etc/getty@tty1.service.d" "$isess_bin" "$isess_xsess" "$isess_wl" "$isess_custom"

cp "$setup_shell_bin/"{id,getent,homectl,systemctl,pacman,startx,X,stat} "$isess_bin/"
cat >"$isess_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${ISESS_SUDO_LOG:?}"
has_n=0
for a in "$@"; do
  [[ "$a" == "-n" ]] && has_n=1
done
if [[ "${FAKE_SUDO_FAIL_N:-0}" == "1" && $has_n -eq 1 ]]; then
  exit 1
fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    -p) shift 2 ;;
    --)
      shift
      break
      ;;
    -*) shift ;;
    *) break ;;
  esac
done
if [[ $# -eq 0 ]]; then
  exit 0
fi
"$@"
EOF
cat >"$isess_bin/sway" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$isess_bin/openbox" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$isess_bin/waybox" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$isess_bin/"{sudo,sway,openbox,waybox}

cat >"$isess_wl/sway.desktop" <<'EOF'
[Desktop Entry]
Name=Sway
Exec=sway --unsupported-gpu
DesktopNames=sway
Type=Application
EOF
cat >"$isess_xsess/openbox.desktop" <<'EOF'
[Desktop Entry]
Name=Openbox
Exec=openbox --sm-disable
DesktopNames=OPENBOX
Type=Application
EOF
cat >"$isess_custom/waybox.desktop" <<'EOF'
[Desktop Entry]
Name=Waybox
Exec=waybox
DesktopNames=Waybox
Type=Application
EOF
cat >"$isess_wl/bad-cmd.desktop" <<'EOF'
[Desktop Entry]
Name=BadCmd
Exec=mapfile
Type=Application
EOF
cat >"$isess_wl/bad-try.desktop" <<'EOF'
[Desktop Entry]
Name=BadTry
TryExec=mapfile
Exec=sway
Type=Application
EOF

run_isess_cmd() {
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
    HOME="$isess_home" \
    USER="testuser" \
    XDG_STATE_HOME="$isess_state" \
    XSESSIONS_DIR="$isess_xsess" \
    WAYLAND_SESSIONS_DIR="$isess_wl" \
    LOGIN_FILE="$isess_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$isess_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$isess_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$isess_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$isess_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$isess_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$isess_etc/getty@tty1.service.d" \
    ISESS_SUDO_LOG="$isess_sudo_log" \
    PATH="${ISESS_PATH:-$isess_bin:/usr/bin:/bin}" \
    bash "$REPO_ROOT/install.sh" "$@"
}

reset_isess_fixture() {
  rm -rf "$isess_home" "$isess_state" "$isess_etc"
  mkdir -p "$isess_home" "$isess_state" "$isess_etc/pam.d" "$isess_etc/lightxdm" "$isess_etc/systemd/system" "$isess_etc/getty@tty1.service.d"
  printf '#%%PAM-1.0\nauth include system-local-login\n' >"$isess_etc/pam.d/login"
  : >"$isess_sudo_log"
}

check_session_import_collision() (
  local isess_xsess="$isess_dir/collision/xsessions" isess_wl="$isess_dir/collision/wayland-sessions"
  local first="$isess_xsess/lab.wm.desktop" second="$isess_xsess/lab+wm.desktop"
  local template="$isess_home/.config/lightxdm/.xinitrc-lab-wm" launcher="$isess_home/.xinitrc" message listing
  reset_isess_fixture
  mkdir -p "$isess_xsess"
  cd "$isess_xsess" || return 1
  printf '[Desktop Entry]\nExec=openbox\n' >"$first"
  printf '[Desktop Entry]\nExec=waybox\n' >"$second"
  run_isess_cmd --install-session ./lab.wm.desktop --no-keyring || return 1
  sed -i 's/^exec openbox$/exec openbox --edited/' "$template" || return 1

  : >"$isess_sudo_log"
  if message="$(run_isess_cmd --install-session "$second" --no-keyring 2>&1)" ||
    [[ "$message" != *"$first"* || "$message" != *"$second"* || "$message" != *"--de"* || -s "$isess_sudo_log" ]]; then
    printf 'Conflicting import: %s\n' "$message"
    return 1
  fi
  grep -Fxq "# lightXDM source entry: $(LC_ALL=C printf '%q' "$first")" "$template" || return 1
  listing="$(run_isess_cmd --list-sessions)" || return 1
  [[ "$listing" == *"($first) — ready"* && "$listing" == *"($second) — unavailable"* &&
    "$listing" != *"--install-session $second"* ]] || { echo "$listing"; return 1; }
  listing="$(run_isess_cmd --preflight --json)" || return 1
  [[ "$listing" == *"\"detected_custom_sessions\": [\"$first\"]"* ]] || { echo "$listing"; return 1; }

  run_isess_cmd --install-session "$second" --de lab-plus --no-keyring || return 1
  grep -Fxq 'exec waybox' "$launcher" && cmp -s "$isess_home/.config/lightxdm/.xinitrc-lab-plus" "$launcher" || return 1
  run_isess_cmd --install-session "$first" --no-keyring || return 1
  grep -Fxq 'exec openbox --edited' "$launcher" && cmp -s "$template" "$launcher" || return 1

  # Older templates have no source comment. Reuse the user's launcher and explain the ambiguity.
  printf '#!/bin/bash\nexec openbox --legacy\n' >"$template"
  message="$(run_isess_cmd --install-session "$second" --no-keyring 2>&1)" || { echo "$message"; return 1; }
  [[ "$message" == *"collision"* && "$message" == *"$template"* ]] &&
    cmp -s "$template" <(printf '#!/bin/bash\nexec openbox --legacy\n') && cmp -s "$template" "$launcher"
)
if is_collision_out="$(check_session_import_collision 2>&1)"; then
  pass "session imports detect ID collisions, accept a distinct --de, preserve edits and warn on legacy reuse"
else
  fail "session import collision: $is_collision_out"
fi

# A live install must detect unusable system destinations before its first home write.
for isess_failure in missing-login invalid-auth gnome-import missing-session backup read-only-pam keyring-state \
  autologin autologin-dropin autologin-dir-symlink password-login password-empty password-comments password-keyring-only; do
  reset_isess_fixture
  printf 'original profile\n' >"$isess_home/.bash_profile"
  isess_bad_path="$isess_etc/pam.d/login"
  isess_auth_problem=""
  isess_dry_login_blocker=0
  isess_args=(--install-session "$isess_wl/sway.desktop")
  case "$isess_failure" in
    missing-login)
      rm -- "$isess_bad_path"
      isess_args=(--de gnome --no-packages --no-keyring)
      ;;
    invalid-auth) printf 'session include system-local-login\n' >"$isess_bad_path" ;;
    gnome-import | missing-session)
      [[ "$isess_failure" != gnome-import ]] || rm -- "$isess_bad_path"
      printf '[Desktop Entry]\nExec=sway\nDesktopNames=GNOME-Classic;GNOME;\n' >"$isess_custom/classic.desktop"
      isess_args=(--install-session "$isess_custom/classic.desktop" --wayland --no-keyring)
      ;;
    backup)
      isess_bad_path+=".lightxdm.bak"
      mkdir -- "$isess_bad_path"
      ;;
    read-only-pam)
      isess_bad_path="$isess_etc/pam.d"
      chmod 555 -- "$isess_bad_path"
      ;;
    keyring-state)
      isess_bad_path="$isess_etc/lightxdm/pam-keyring"
      mkdir -- "$isess_bad_path"
      ;;
    autologin | autologin-dropin | autologin-dir-symlink | password-login)
      isess_dry_login_blocker=1
      case "$isess_failure" in
        autologin)
          isess_bad_path="$isess_etc/getty@tty1.service.d/override.conf"
          mkdir -- "$isess_bad_path"
          isess_args+=(--no-keyring --autologin)
          ;;
        autologin-dropin)
          isess_bad_path="$isess_etc/getty@tty1.service.d/lightxdm-autologin.conf"
          mkdir -- "$isess_bad_path"
          isess_args+=(--no-keyring --autologin)
          ;;
        autologin-dir-symlink)
          isess_bad_path="$isess_etc/getty@tty1.service.d"
          rmdir -- "$isess_bad_path"
          mkdir -p -- "$isess_dir/dropin-link-target"
          ln -s -- "$isess_dir/dropin-link-target" "$isess_bad_path"
          isess_args+=(--no-keyring --autologin)
          ;;
        password-login)
          isess_bad_path="$isess_etc/getty@tty1.service.d/lightxdm-autologin.conf"
          mkdir -- "$isess_bad_path"
          isess_args+=(--no-keyring --password-login)
          ;;
      esac
      ;;
    password-empty | password-comments | password-keyring-only)
      isess_auth_problem='missing an active authentication rule'
      case "$isess_failure" in
        password-empty) : >"$isess_bad_path"; isess_auth_problem=empty ;;
        password-comments) printf '#%%PAM-1.0\n' >"$isess_bad_path" ;;
        password-keyring-only) printf '%s\n' "$PAM_KWALLET_AUTH" >"$isess_bad_path" ;;
      esac
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' \
        >"$isess_etc/getty@tty1.service.d/lightxdm-autologin.conf"
      mkdir -p "$isess_state/lightxdm"
      printf 'de=xfce\nno_packages=1\n' >"$isess_state/lightxdm/install-choices"
      isess_args+=(--no-keyring --password-login)
      ;;
  esac
  cp -a -- "$isess_etc" "$isess_dir/before-$isess_failure"
  cp -a -- "$isess_state" "$isess_dir/state-before-$isess_failure"
  if [[ $isess_dry_login_blocker -eq 1 ]]; then
    is_dry_rc=0
    is_dry_out="$(run_isess_cmd "${isess_args[@]}" --dry-run 2>&1)" || is_dry_rc=$?
    if [[ $is_dry_rc -eq 0 || -s "$isess_sudo_log" ||
      "$is_dry_out" != *"$isess_bad_path"* ||
      "$is_dry_out" == *"TTY1 autologin: enable"* ||
      "$is_dry_out" == *"TTY1 autologin: disable"* ||
      "$(find "$isess_home" -mindepth 1 -printf '%P\n')" != .bash_profile ]] ||
      ! cmp -s "$isess_home/.bash_profile" <(printf 'original profile\n') ||
      ! diff -qr --no-dereference -- "$isess_dir/state-before-$isess_failure" "$isess_state" >/dev/null ||
      ! diff -qr --no-dereference -- "$isess_dir/before-$isess_failure" "$isess_etc" >/dev/null; then
      fail "login destination preview ($isess_failure, status=$is_dry_rc, sudo=$(cat "$isess_sudo_log" 2>/dev/null), output=$is_dry_out)"
    fi
    if [[ "$isess_failure" == autologin* ]]; then
      is_de_dry_rc=0
      is_de_dry_out="$(run_isess_cmd --de plasma --no-packages --no-keyring --autologin --dry-run 2>&1)" || is_de_dry_rc=$?
      if [[ $is_de_dry_rc -eq 0 || -s "$isess_sudo_log" ||
        "$is_de_dry_out" != *"$isess_bad_path"* ||
        "$is_de_dry_out" == *"TTY1 autologin: enable"* ||
        "$(find "$isess_home" -mindepth 1 -printf '%P\n')" != .bash_profile ]] ||
        ! cmp -s "$isess_home/.bash_profile" <(printf 'original profile\n') ||
        ! diff -qr --no-dereference -- "$isess_dir/state-before-$isess_failure" "$isess_state" >/dev/null ||
        ! diff -qr --no-dereference -- "$isess_dir/before-$isess_failure" "$isess_etc" >/dev/null; then
        fail "full autologin preview ($isess_failure, status=$is_de_dry_rc, sudo=$(cat "$isess_sudo_log" 2>/dev/null), output=$is_de_dry_out)"
      fi
    fi
  fi
  if [[ -n "$isess_auth_problem" ]]; then
    if ! is_out="$(run_isess_cmd "${isess_args[@]}" --dry-run 2>&1)" ||
      [[ -s "$isess_sudo_log" || "$is_out" != *"$isess_auth_problem (installation would stop)"* ]]; then
      fail "password install preview ($isess_failure, output=$is_out)"
    fi
  fi
  is_rc=0
  is_out="$(run_isess_cmd "${isess_args[@]}" 2>&1)" || is_rc=$?
  if [[ $is_rc -ne 0 && "$is_out" == *"$isess_bad_path"* &&
    "$is_out" == *"$isess_auth_problem"* &&
    "$(find "$isess_home" -mindepth 1 -printf '%P\n')" == .bash_profile ]] &&
    cmp -s "$isess_home/.bash_profile" <(printf 'original profile\n') &&
    diff -qr --no-dereference -- "$isess_dir/state-before-$isess_failure" "$isess_state" >/dev/null &&
    diff -qr --no-dereference -- "$isess_dir/before-$isess_failure" "$isess_etc" >/dev/null; then
    pass "install detects $isess_failure before creating a template or changing the home"
  else
    fail "install destination check ($isess_failure, status=$is_rc, output=$is_out)"
  fi
  if [[ "$isess_failure" == read-only-pam ]]; then
    chmod 755 -- "$isess_bad_path" "$isess_dir/before-$isess_failure/pam.d"
  fi
done

for isess_policy in no-keyring non-owner; do
  reset_isess_fixture
  rm -- "$isess_etc/pam.d/login"
  mkdir -- "$isess_etc/pam.d/login.lightxdm.bak" "$isess_etc/getty@tty1.service.d/lightxdm-autologin.conf"
  isess_owner="$MACHINE_OWNER_FILE"
  isess_args=(--install-session "$isess_wl/sway.desktop")
  if [[ "$isess_policy" == non-owner ]]; then
    isess_owner="$isess_etc/lightxdm/owner-uid"
    printf '%s\n' "$((EUID + 1))" >"$isess_owner"
  else
    isess_args+=(--no-keyring)
  fi
  if is_out="$(MACHINE_OWNER_FILE="$isess_owner" run_isess_cmd "${isess_args[@]}" 2>&1)" &&
    [[ -x "$isess_home/.wayland-session" && ! -e "$isess_etc/pam.d/login" ]]; then
    pass "$isess_policy install succeeds with unused PAM and autologin destinations"
  else
    fail "$isess_policy install with unused destinations (output=$is_out)"
  fi
done

reset_isess_fixture
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$isess_etc/pam.d/login"
chmod 555 -- "$isess_etc/pam.d"
if is_out="$(run_isess_cmd --install-session "$isess_wl/sway.desktop" 2>&1)" &&
  [[ -x "$isess_home/.wayland-session" && ! -e "$isess_etc/pam.d/login.lightxdm.bak" ]]; then
  pass "install reuses configured keyring rules in a read-only PAM directory"
else
  fail "install with unchanged read-only PAM (output=$is_out)"
fi
chmod 755 -- "$isess_etc/pam.d"

check_gnome_session_import() (
  local isess_wl="$isess_dir/gnome/wayland-sessions" login="$isess_etc/pam.d/login"
  local conf="$isess_etc/lightxdm/gnome-session-type.conf" choices="$isess_state/lightxdm/install-choices"
  local entry="$isess_wl/gnome.desktop" expected="$isess_dir/gnome-login" template="$isess_home/.config/lightxdm/.wayland-session-work"
  local launch='env GNOME_SHELL_SESSION_MODE=classic /usr/bin/gnome-session --session=gnome-classic'
  reset_isess_fixture
  mkdir -p "$isess_wl"
  printf 'session include system-local-login\n' >>"$login"
  # Without DesktopNames, the session command alone has to identify GNOME.
  local env_out
  printf '[Desktop Entry]\nExec=env -- GNOME_SHELL_SESSION_MODE=classic /usr/bin/gnome-session\n' >"$entry"
  if ! env_out="$(run_isess_cmd --install-session gnome --de work --no-keyring 2>&1)" ||
    ! grep -Fxq "$gnome_marker" "$login" || ! grep -Fq 'pam_succeed_if.so quiet user != testuser' "$login" ||
    ! cmp -s "$conf" "$REPO_ROOT/pam/gnome-session-type.conf" ||
    ! grep -Fxq 'de=work' "$choices" || ! grep -Fxq 'gnome_session_type=1' "$choices"; then
    echo "env -- without DesktopNames did not register the GNOME session type: $env_out"
    return 1
  fi

  reset_isess_fixture
  printf 'session include system-local-login\n' >>"$login"
  printf '[Desktop Entry]\nExec=/usr/bin/gnome-session\nDesktopNames=GNOME\n' >"$entry"
  run_isess_cmd --install-session gnome --no-keyring || return 1
  grep -Fxq 'de=gnome' "$choices" && grep -Fxq "$gnome_marker" "$login" &&
    grep -Fq 'pam_succeed_if.so quiet user != testuser' "$login" &&
    ! grep -Fq 'pam_gnome_keyring.so' "$login" && cmp -s "$conf" "$REPO_ROOT/pam/gnome-session-type.conf" || return 1
  cp "$login" "$expected"

  # Even a variant named gnome.desktop needs its own Exec. Both import routes accept an unrelated custom id.
  printf '[Desktop Entry]\nExec=%s\nDesktopNames=GNOME-Classic;GNOME;\n' "$launch" >"$entry"
  local listing preview
  listing="$(run_isess_cmd --list-sessions)" && [[ "$listing" == *"--install-session $entry --wayland"* ]] || return 1
  run_isess_cmd --install-session gnome || return 1
  grep -Fxq 'de=gnome-custom' "$choices" && grep -Fxq "exec $launch" "$isess_home/.wayland-session" &&
    grep -Fxq 'export XDG_CURRENT_DESKTOP=GNOME-Classic:GNOME' "$isess_home/.wayland-session" &&
    grep -Fxq "$gnome_marker" "$login" && grep -Fxq "$PAM_GNOME_KEYRING_SESSION" "$login" || return 1

  reset_isess_fixture
  printf 'session include system-local-login\n' >>"$login"
  preview="$(run_isess_cmd --install-session gnome --de work --no-keyring --dry-run)" &&
    [[ "$preview" == *"$gnome_marker"* && ! -e "$template" ]] || return 1
  run_isess_cmd --init-template --from-session gnome --de work || return 1
  run_isess_cmd --de work --no-packages --no-keyring || return 1
  grep -Fxq "exec $launch" "$isess_home/.wayland-session" && grep -Fxq 'de=work' "$choices" &&
    grep -Fxq 'no_keyring=1' "$choices" && cmp -s "$expected" "$login" || return 1

  # A local wrapper now starts the same desktop. Maintenance must remember the import without its entry.
  rm "$entry"
  printf '#!/bin/bash\nexec waybox\n' >"$template"
  run_isess_cmd --update || return 1
  cmp -s "$expected" "$login" && cmp -s "$conf" "$REPO_ROOT/pam/gnome-session-type.conf" || return 1
  cp "$login.lightxdm.bak" "$login"
  rm "$conf"
  run_isess_cmd --fix || return 1
  cmp -s "$expected" "$login" && cmp -s "$conf" "$REPO_ROOT/pam/gnome-session-type.conf" || return 1

  # A fresh install of the same id uses the current template, clearing its former requirement.
  run_isess_cmd --de work --no-packages --no-keyring || return 1
  cmp -s "$login" "$login.lightxdm.bak" && [[ ! -e "$conf" ]] || return 1

  printf '%s\n' '#!/bin/bash' 'export XDG_CURRENT_DESKTOP="GNOME"' 'exec waybox' >"$template"
  run_isess_cmd --de work --no-packages || return 1
  if ! grep -Fxq "$gnome_marker" "$login" || ! grep -Fxq 'gnome_session_type=1' "$choices"; then
    echo "quoted GNOME desktop lost its PAM registration"
    return 1
  fi
  local line
  for line in 'exec "/usr/bin/gnome-session"' "exec 'env' \"A=1\" 'gnome-session'" \
    'MOZ_ENABLE_WAYLAND=1 exec gnome-session --no-reexec' \
    'MOZ_ENABLE_WAYLAND=1 QT_QPA_PLATFORM="wayland" exec gnome-session --no-reexec' \
    "NOTE='two words' exec gnome-session" 'QT_QPA_PLATFORM="wayland;xcb" exec gnome-session' \
    "NOTE='\$5 (a|b) \\' exec gnome-session" \
    $'exec\t/usr/bin/gnome-session' $'exec env \\\n  FOO=1 \\\n  /usr/bin/gnome-session' \
    $'exec 3>&1 # log \\\nexec /usr/bin/gnome-session' "exec gnome-session>>\"\$HOME/log\" 2>&1" \
    $'export XDG_CURRENT_DESKTOP=sway\nexport XDG_CURRENT_DESKTOP="GNOME"' 'export XDG_CURRENT_DESKTOP=GNOME XDG_SESSION_TYPE=x' \
    $'export XDG_CURRENT_DESKTOP=GNOME\nexport XDG_CURRENT_DESKTOP="$XDG_CURRENT_DESKTOP:GTK"' \
    "export XDG_CURRENT_DESKTOP=GNOME:\$XDG_CURRENT_DESKTOP" "export XDG_CURRENT_DESKTOP=GNOME\${EXTRA:+:\$EXTRA}" \
    $'export XDG_CURRENT_DESKTOP=GNOME\nexport XDG_CURRENT_DESKTOP="${EXTRA:+$EXTRA:}$XDG_CURRENT_DESKTOP"' \
    "exec >>\"\${STATE:-\${HOME}/state}/log\" gnome-session"; do
    printf '%s' "$line" >"$template"
    installing_template="$template" needs_gnome_session_type work || { echo "missed $line"; return 1; }
  done
  for line in 'export XDG_CURRENT_DESKTOP="GNOMEX"' "export XDG_CURRENT_DESKTOP=\$GNOME" \
    'NAME=value gnome-session' "NOTE='exec gnome-session'" 'NAME=value PATH=/other exec gnome-session' \
    "NAME=\$value exec gnome-session" "NAME=\"\$value\" exec gnome-session" ' NAME=value exec gnome-session' \
    "exec sway -c 'gnome-session'" $'exec sway \\\n  gnome-session-x' \
    $'export XDG_CURRENT_DESKTOP="GNOME"\nexport XDG_CURRENT_DESKTOP=sway HOME="$HOME"\nexec sway'; do
    printf '%s\n' "$line" >"$template"
    if installing_template="$template" needs_gnome_session_type work; then echo "matched $line"; return 1; fi
  done

  # A different machine login owner makes the variant a home-only import, including on update.
  reset_isess_fixture
  printf 'session include system-local-login\n' >>"$login"
  cp "$login" "$expected"
  printf '[Desktop Entry]\nExec=%s\n' "$launch" >"$entry"
  local MACHINE_OWNER_FILE="$isess_etc/lightxdm/owner-uid"
  export MACHINE_OWNER_FILE
  printf '%s\n' "$((EUID + 1))" >"$MACHINE_OWNER_FILE"
  run_isess_cmd --install-session gnome --de work --no-keyring && run_isess_cmd --update || return 1
  local fix_preview_rc=0
  preview="$(run_isess_cmd --fix --dry-run 2>&1)" || fix_preview_rc=$?
  [[ $fix_preview_rc -eq 1 && "$preview" == *"PAM GNOME session type: FAIL"* && "$preview" != *"$gnome_marker"* ]] || return 1
  grep -Fxq "exec $launch" "$isess_home/.wayland-session" && grep -Fxq 'gnome_session_type=1' "$choices" &&
    cmp -s "$expected" "$login" &&
    [[ ! -e "$conf" && ! -s "$isess_sudo_log" ]]
)
if is_gnome_out="$(check_gnome_session_import 2>&1)"; then
  pass "GNOME imports preserve the variant command and owner-only Wayland PAM registration across update and repair without a keyring"
else
  fail "GNOME session import: $is_gnome_out"
fi

# Only the first desktop name decides. Exec=sway leaves the PAM requirement to the names: a live import reads
# the entry's and stops at the missing login file before it writes a template, later runs read the template's.
check_gnome_desktop_names() (
  local isess_wl="$isess_dir/gnome-names/wayland-sessions" row names exported gnome out login="$isess_etc/pam.d/login"
  local entry="$isess_wl/gnome.desktop" template="$isess_home/.config/lightxdm/.wayland-session-work"
  mkdir -p "$isess_wl"
  printf '[Desktop Entry]\nExec=gnome-session\nDesktopNames=GNOME;Other;\n' >"$entry"
  out="$(run_isess_cmd --list-sessions)" &&
    [[ "$out"$'\n' == *"; built-in: --de gnome; desktop: GNOME:Other"$'\n'* ]] || { echo "built-in id: $out"; return 1; }
  for row in 'GNOME-Classic;GNOME;|GNOME-Classic:GNOME|1' 'GNOME;Other|GNOME:Other|1' 'GNOME-Classic;|GNOME-Classic|1' \
    'Other;GNOME;|Other:GNOME|0' 'GNOME-Classics;GNOME;|GNOME-Classics:GNOME|0' \
    $'GNOME;a\tb;'"|\$'GNOME:a\\tb'|1"; do
    IFS='|' read -r names exported gnome <<<"$row"
    reset_isess_fixture
    rm "$login"
    printf '[Desktop Entry]\nExec=sway\nDesktopNames=%s\n' "$names" >"$entry"
    if [[ $gnome -eq 1 ]]; then
      ! out="$(run_isess_cmd --install-session "$entry" --de work --no-keyring 2>&1)" &&
        [[ "$out" == *"$login"* && ! -e "$template" ]] && run_isess_cmd --init-template --from-session "$entry" --de work
    else
      out="$(run_isess_cmd --install-session "$entry" --de work --no-keyring 2>&1)"
    fi || { echo "$names, entry: $out"; return 1; }
    grep -Fxq "export XDG_CURRENT_DESKTOP=$exported" "$template" || { echo "$names: $(<"$template")"; return 1; }
    printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$login"
    out="$(run_isess_cmd --de work --no-packages --no-keyring --dry-run)" &&
      [[ "$(grep -Fc "$gnome_marker" <<<"$out")" == "$gnome" ]] || { echo "$names, template: $out"; return 1; }
  done
)
if is_names_out="$(check_gnome_desktop_names 2>&1)"; then
  pass "a custom session exports every DesktopNames entry, and only the first one decides the built-in GNOME id and PAM registration"
else
  fail "session desktop names: $is_names_out"
fi

# A custom id for a session of a desktop that lightXDM knows gets the keyring of that desktop, unless the command names one.
check_known_session_keyring() (
  local isess_wl="$isess_dir/known/wayland-sessions" choices="$isess_state/lightxdm/install-choices" name args want out
  mkdir -p "$isess_wl"
  # What the entry starts counts: a file named after Plasma can start something else, and Plasma can have any name.
  printf '[Desktop Entry]\nExec=waybox\n' | tee "$isess_wl/plasma.desktop" >"$isess_wl/waybox.desktop"
  printf '[Desktop Entry]\nExec=waybox /usr/bin/startplasma-wayland\nDesktopNames=KDE\n' >"$isess_wl/work-desk.desktop"
  cp "$isess_bin/waybox" "$isess_bin/startplasma-x11"
  printf '[Desktop Entry]\nExec=startplasma-x11\n' >"$isess_wl/plasmax11.desktop"
  while IFS='|' read -r name args want; do
    reset_isess_fixture
    # shellcheck disable=SC2086  # the options of the row
    if ! out="$(run_isess_cmd --install-session "$name" $args 2>&1)" || ! grep -Fxq "keyring=$want" "$choices" ||
      ! grep -Fq "pam_${want/%kwallet/kwallet5}" "$isess_etc/pam.d/login"; then
      echo "$name $args: $out"
      return 1
    fi
  done <<'EOF'
work-desk||kwallet
work-desk|--de work|kwallet
work-desk|--keyring gnome|gnome
plasmax11||kwallet
plasma||gnome
waybox||gnome
EOF
  # A template that is there already is what the install uses, so its own command counts and not that of the entry.
  reset_isess_fixture
  if ! run_isess_cmd --init-template --from-session work-desk --de work ||
    ! sed -i 's/^exec .*/exec waybox/' "$isess_home/.config/lightxdm/.wayland-session-work" ||
    ! out="$(run_isess_cmd --install-session work-desk --de work 2>&1)" || ! grep -Fxq keyring=gnome "$choices"; then
    echo "edited template: $out"
    return 1
  fi
  # The printed init: command leads to the same keyring, and an update keeps the choice of the last install.
  reset_isess_fixture
  run_isess_cmd --init-template --from-session work-desk --de work && run_isess_cmd --de work --no-packages --keyring gnome &&
    out="$(run_isess_cmd --update 2>&1)" && grep -Fxq keyring=gnome "$choices" && [[ "$out" != *"saved choice is dropped"* ]] ||
    { echo "chosen keyring: $out"; return 1; }
  out="$(run_isess_cmd --de work --no-packages 2>&1)" && grep -Fxq keyring=kwallet "$choices" &&
    [[ "$out" == *"the last install of work used --keyring gnome. This command does not, so that saved choice is dropped."* ]] ||
    { echo "imported template: $out"; return 1; }
  out="$(run_isess_cmd --de work --no-packages 2>&1)" && [[ "$out" != *"saved choice is dropped"* ]] || { echo "repeated: $out"; return 1; }
  # The keyring comes from the session here, so the way to keep --no-keyring names no --keyring to leave out.
  run_isess_cmd --de work --no-packages --no-keyring >/dev/null 2>&1 && out="$(run_isess_cmd --de work --no-packages 2>&1)" &&
    [[ "$out"$'\n' == *"To keep it, add: --no-keyring"$'\n'* ]] || { echo "dropped --no-keyring: $out"; return 1; }
)
if is_known_out="$(check_known_session_keyring 2>&1)"; then
  pass "a custom session that starts Plasma gets KWallet whatever its name is, and a named keyring wins"
else
  fail "keyring of a custom Plasma session: $is_known_out"
fi

# The X server that only a display manager brought is kept for a custom X11 desktop too: the owner's install marks it once,
# another account gets the command, and a Wayland session needs none.
check_custom_x_server() (
  local bin="$isess_dir/x_server_bin" mark="pacman -D --asexplicit -- xorg-server" out kind
  local ISESS_PATH="$bin:$isess_bin:/usr/bin:/bin" MACHINE_OWNER_FILE="$isess_etc/lightxdm/owner-uid"
  export MACHINE_OWNER_FILE
  mkdir -p "$bin"
  cat >"$bin/pacman" <<EOF
#!/usr/bin/env bash
case "\$*" in
  "-Qdq -- xorg-server") [[ ! -e "$bin/marked" ]] && echo xorg-server ;;
  "-D --asexplicit -- xorg-server") : >"$bin/marked" ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$bin/pacman"
  reset_isess_fixture
  out="$(run_isess_cmd --install-session openbox --dry-run 2>&1)" && [[ ! -s "$isess_sudo_log" &&
    "$out" == *"Would mark xorg-server as explicitly installed"* ]] || { echo "preview: $out"; return 1; }
  out="$(run_isess_cmd --install-session sway 2>&1)" && [[ "$out" != *xorg-server* && ! -e "$bin/marked" ]] || { echo "Wayland: $out"; return 1; }
  # An install that stops at a missing program changes no package either.
  mkdir -p "$isess_home/.config/lightxdm"
  printf '#!/bin/bash\nexec no-such-program\n' >"$isess_home/.config/lightxdm/.xinitrc-broken"
  out="$(run_isess_cmd --de broken 2>&1)" && { echo "missing program: $out"; return 1; }
  [[ "$out" == *no-such-program* && ! -e "$bin/marked" ]] || { echo "missing program: $out"; return 1; }
  reset_isess_fixture
  if ! out="$(run_isess_cmd --install-session openbox 2>&1)" || ! grep -Fxq -- "$mark" "$isess_sudo_log"; then
    echo "install: $out"
    return 1
  fi
  : >"$isess_sudo_log"
  if ! out="$(run_isess_cmd --update 2>&1)" || [[ "$out" == *xorg-server* ]] || grep -Fq pacman "$isess_sudo_log"; then
    echo "update: $out"
    return 1
  fi

  rm -- "$bin/marked"
  reset_isess_fixture
  printf '%s\n' "$((EUID + 1))" >"$MACHINE_OWNER_FILE"
  for kind in --dry-run ""; do
    out="$(run_isess_cmd --install-session openbox ${kind:+"$kind"} 2>&1)" && [[ ! -s "$isess_sudo_log" && ! -e "$bin/marked" &&
      "$out" == *"To keep it, run: sudo pacman -D --asexplicit xorg-server"* ]] || { echo "other account $kind: $out"; return 1; }
  done
  out="$(run_isess_cmd --update 2>&1)" && [[ "$out" != *xorg-server* ]] || { echo "update of the other account: $out"; return 1; }
)
if is_x_server_out="$(check_custom_x_server 2>&1)"; then
  pass "a custom X11 desktop keeps the X server: marked by the owner's install, named for another account"
else
  fail "the X server of a custom X11 desktop: $is_x_server_out"
fi

is_ok=1
is_report=""

# 1. Wayland --install-session --dry-run + live create + --keyring kwallet + idempotent custom edit preservation
reset_isess_fixture
is_rc=0
is_out="$(run_isess_cmd --install-session "$isess_wl/sway.desktop" --keyring kwallet --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -e "$isess_home/.config" || -s "$isess_sudo_log" ||
  "$is_out" != *"Session entry: $isess_wl/sway.desktop (de=sway, mode=wayland, template=create $isess_home/.config/lightxdm/.wayland-session-sway)"* ||
  "$is_out" != *"Template: $isess_home/.config/lightxdm/.wayland-session-sway (would create from $isess_wl/sway.desktop)"* ||
  "$is_out" != *"Packages: skipped (--no-packages)"* ]]; then
  is_ok=0
  is_report+=" wl-dry rc=$is_rc out=[$is_out];"
fi
# Through a home symlink root alone controls (the seam makes $isess_dir stand in for /), it names the real home.
chmod 755 "$isess_dir"
ln -s "$isess_home" "$isess_dir/home_link"
isess_real="$(readlink -f "$isess_home")"
is_rc=0
is_out="$(LIGHTXDM_TRUSTED_ROOT="$isess_dir" isess_home="$isess_dir/home_link" \
  run_isess_cmd --install-session "$isess_wl/sway.desktop" --keyring kwallet --dry-run 2>&1)" || is_rc=$?
rm -f "$isess_dir/home_link"
if [[ $is_rc -ne 0 || -e "$isess_home/.config" || -s "$isess_sudo_log" ||
  "$is_out" != *"Session entry: $isess_wl/sway.desktop (de=sway, mode=wayland, template=create $isess_real/.config/lightxdm/.wayland-session-sway)"* ]]; then
  is_ok=0
  is_report+=" wl-dry-home-link rc=$is_rc out=[$is_out];"
fi

is_rc=0
is_out="$(run_isess_cmd --install-session "$isess_wl/sway.desktop" --keyring kwallet 2>&1)" || is_rc=$?
# The run installs right away, so it names the new template but no "then run:" command.
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.wayland-session-sway" || ! -x "$isess_home/.wayland-session" ||
  "$is_out" == *"then run:"* ||
  "$is_out" != *"Created session template $isess_home/.config/lightxdm/.wayland-session-sway from $isess_wl/sway.desktop."* ]] ||
  ! grep -Fq 'exec sway --unsupported-gpu' "$isess_home/.wayland-session" ||
  ! grep -Fq 'pam_kwallet5.so' "$isess_etc/pam.d/login" ||
  ! grep -Fxq 'de=sway' "$isess_state/lightxdm/install-choices" ||
  ! grep -Fxq 'no_packages=1' "$isess_state/lightxdm/install-choices"; then
  is_ok=0
  is_report+=" wl-live rc=$is_rc out=[$is_out];"
fi

# Customize user template and verify idempotent dry-run + live rerun preserves it
printf '# user-custom-sway\n' >>"$isess_home/.config/lightxdm/.wayland-session-sway"
is_rc=0
is_out="$(run_isess_cmd --install-session "$isess_wl/sway.desktop" --keyring kwallet --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || "$is_out" != *"template=reuse $isess_home/.config/lightxdm/.wayland-session-sway"* ]]; then
  is_ok=0
  is_report+=" wl-reuse-dry rc=$is_rc out=[$is_out];"
fi
is_rc=0
is_out="$(run_isess_cmd --install-session "$isess_wl/sway.desktop" --keyring kwallet 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 ]] || ! grep -Fxq '# user-custom-sway' "$isess_home/.config/lightxdm/.wayland-session-sway" ||
  ! grep -Fxq '# user-custom-sway' "$isess_home/.wayland-session"; then
  is_ok=0
  is_report+=" wl-reuse-live rc=$is_rc out=[$is_out];"
fi

# 2. X11 .desktop with custom --de, --non-interactive, and --setup-shell; plus --wayland override outside wayland-sessions/
reset_isess_fixture
is_rc=0
is_out="$(FAKE_SHELL=/usr/bin/zsh run_isess_cmd --install-session "$isess_xsess/openbox.desktop" --de myopenbox --non-interactive --setup-shell zsh 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.xinitrc-myopenbox" || ! -x "$isess_home/.xinitrc" || ! -f "$isess_home/.zprofile" ]] ||
  ! grep -Fq 'exec openbox --sm-disable' "$isess_home/.xinitrc" ||
  ! grep -Fq 'export XDG_CURRENT_DESKTOP=OPENBOX' "$isess_home/.xinitrc" ||
  ! grep -Fxq '# >>> lightXDM TTY1 auto-start >>>' "$isess_home/.zprofile" ||
  ! grep -Fxq 'de=myopenbox' "$isess_state/lightxdm/install-choices"; then
  is_ok=0
  is_report+=" x11-live rc=$is_rc out=[$is_out];"
fi

reset_isess_fixture
is_rc=0
is_out="$(run_isess_cmd --install-session "$isess_custom/waybox.desktop" --wayland --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -s "$isess_sudo_log" || -e "$isess_home/.config" ||
  "$is_out" != *"de=waybox, mode=wayland, template=create $isess_home/.config/lightxdm/.wayland-session-waybox"* ]]; then
  is_ok=0
  is_report+=" wayland-override-dry rc=$is_rc out=[$is_out];"
fi

is_rc=0
is_out="$(USER_WAYLAND_SESSIONS_DIR="$isess_custom///" run_isess_cmd --install-session "$isess_custom/waybox.desktop" --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -s "$isess_sudo_log" || -e "$isess_home/.config" ||
  "$is_out" != *"de=waybox, mode=wayland, template=create $isess_home/.config/lightxdm/.wayland-session-waybox"* ]]; then
  is_ok=0
  is_report+=" user-wayland-dir-dry rc=$is_rc out=[$is_out];"
fi

# 3. Fail-fast validation before sudo / $HOME writes and disallowed flag combinations
reset_isess_fixture
is_rc=0
is_out="$(FAKE_SUDO_FAIL_N=1 run_isess_cmd --install-session "$isess_wl/sway.desktop" --non-interactive 2>&1)" || is_rc=$?
if [[ $is_rc -eq 0 || -e "$isess_home/.config" ]]; then
  is_ok=0
  is_report+=" sudo-n-wrote-home rc=$is_rc out=[$is_out];"
fi

reset_isess_fixture
for bad_is in \
  "--install-session" \
  "--install-session $isess_wl/missing.desktop" \
  "--install-session $isess_wl/bad-cmd.desktop" \
  "--install-session $isess_wl/bad-try.desktop" \
  "--install-session $isess_wl/sway.desktop --de i3" \
  "--install-session $isess_wl/sway.desktop --init-template" \
  "--install-session $isess_wl/sway.desktop --from-session $isess_xsess/openbox.desktop" \
  "--install-session $isess_wl/sway.desktop --pam-only" \
  "--install-session $isess_wl/sway.desktop --list-packages" \
  "--install-session $isess_wl/sway.desktop --status" \
  "--install-session $isess_wl/sway.desktop --recover" \
  "--install-session $isess_wl/sway.desktop --update"; do
  is_rc=0
  read -r -a is_bad_args <<<"$bad_is"
  run_isess_cmd "${is_bad_args[@]}" >/dev/null 2>&1 || is_rc=$?
  if [[ $is_rc -ne 1 ]]; then
    is_ok=0
    is_report+=" bad($bad_is) rc=$is_rc;"
  fi
done
if [[ -s "$isess_sudo_log" || -e "$isess_home/.config" ]]; then
  is_ok=0
  is_report+=" bad-touched-sudo-or-home;"
fi

# Sibling conflict and symlinked template path stop before sudo
mkdir -p "$isess_home/.config/lightxdm"
: >"$isess_home/.config/lightxdm/.xinitrc-sway"
is_rc=0
run_isess_cmd --install-session "$isess_wl/sway.desktop" >/dev/null 2>&1 || is_rc=$?
if [[ $is_rc -ne 1 || -s "$isess_sudo_log" ]]; then
  is_ok=0
  is_report+=" sibling-conflict rc=$is_rc;"
fi

rm -f "$isess_home/.config/lightxdm/.xinitrc-sway"
ln -s "$isess_dir/elsewhere" "$isess_home/.config/lightxdm/.wayland-session-sway"
is_rc=0
run_isess_cmd --install-session "$isess_wl/sway.desktop" >/dev/null 2>&1 || is_rc=$?
if [[ $is_rc -ne 1 || -s "$isess_sudo_log" || -e "$isess_dir/elsewhere" ]]; then
  is_ok=0
  is_report+=" sym-template rc=$is_rc;"
fi

# A missing X11 starter or wrapped Wayland program must stop before sudo and home writes.
reset_isess_fixture
isess_nostartx_bin="$isess_dir/nostartx_bin"
mkdir -p "$isess_nostartx_bin"
cp "$isess_bin/"{sudo,openbox,id,getent,systemctl,pacman} "$isess_nostartx_bin/"
for is_tool in bash dirname tr readlink cat date rm mkdir grep cut stat flock; do
  if is_tool_path="$(command -v "$is_tool" 2>/dev/null)"; then
    ln -sf "$is_tool_path" "$isess_nostartx_bin/$is_tool"
  fi
done
is_rc=0
is_out="$(
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY -u SESSION_ROOT \
    HOME="$isess_home" USER="testuser" XDG_STATE_HOME="$isess_state" \
    XSESSIONS_DIR="$isess_xsess" WAYLAND_SESSIONS_DIR="$isess_wl" \
    LOGIN_FILE="$isess_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$isess_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$isess_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$isess_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$isess_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$isess_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$isess_etc/getty@tty1.service.d" \
    ISESS_SUDO_LOG="$isess_sudo_log" \
    PATH="$isess_nostartx_bin" \
    bash "$REPO_ROOT/install.sh" --install-session "$isess_xsess/openbox.desktop" 2>&1
)" || is_rc=$?
if [[ $is_rc -ne 1 || -s "$isess_sudo_log" || -e "$isess_home/.config" ||
  "$is_out" != *"Missing command: startx"* ]]; then
  is_ok=0
  is_report+=" missing-startx rc=$is_rc out=[$is_out];"
fi

# startx alone is not enough: the X server is another package, and a --no-packages install does not add it.
isess_nox_bin="$isess_dir/nox_bin"
mkdir -p "$isess_nox_bin"
cp -P "$isess_nostartx_bin/"* "$isess_nox_bin/"
cp "$isess_bin/"{startx,sway} "$isess_nox_bin/"
cp "$isess_bin/openbox" "$isess_nox_bin/i3"
printf '[Desktop Entry]\nName=i3\nExec=i3\n' >"$isess_xsess/i3.desktop"
for is_args in "--install-session $isess_xsess/openbox.desktop" "--de i3 --no-packages --dry-run"; do
  reset_isess_fixture
  is_rc=0
  # shellcheck disable=SC2086
  is_out="$(ISESS_PATH="$isess_nox_bin" run_isess_cmd $is_args 2>&1)" || is_rc=$?
  if [[ $is_rc -ne 1 || -s "$isess_sudo_log" || -n "$(find "$isess_home" "$isess_state" -mindepth 1 -print -quit)" ||
    "$is_out" != *"X server not found (normally provided by xorg-server). Install xorg-server and re-run."* ]]; then
    is_ok=0
    is_report+=" missing-x-server [$is_args] rc=$is_rc out=[$is_out];"
  fi
done
is_rc=0
is_list="$(ISESS_PATH="$isess_nox_bin" run_isess_cmd --list-sessions 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || "$is_list" != *"($isess_xsess/openbox.desktop) — unavailable (missing command: X (xorg-server))"* ||
  "$is_list" != *"($isess_xsess/i3.desktop) — unavailable (missing command: X (xorg-server)); built-in: --de i3"$'\n'"  install: "*" --de i3"* ||
  "$is_list" != *"($isess_wl/sway.desktop) — ready"* ]]; then
  is_ok=0
  is_report+=" missing-x-server-list rc=$is_rc list=[$is_list];"
fi
rm "$isess_xsess/i3.desktop"

cat >"$isess_wl/scripted.desktop" <<EOF
[Desktop Entry]
Name=Scripted Session
Exec=bash "$isess_dir/session script" --flag /missing-argument
EOF
printf 'touch %q\n' "$isess_home/script-ran" >"$isess_dir/session script"
chmod 644 "$isess_dir/session script"
reset_isess_fixture
mkdir -p "$isess_home/.local/bin"
cp "$isess_bin/"{startx,X} "$isess_home/.local/bin/"
is_rc=0
is_list="$(ISESS_PATH="$isess_nostartx_bin" run_isess_cmd --list-sessions 2>&1)" || is_rc=$?
is_out="$(SESSION_ROOT="" run_isess_cmd --install-session "$isess_wl/scripted.desktop" --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -s "$isess_sudo_log" || -e "$isess_home/.config" || -e "$isess_home/script-ran" ||
  "$is_list" != *"($isess_wl/scripted.desktop) — ready"* ||
  "$is_list" != *"($isess_xsess/openbox.desktop) — ready"* ||
  "$is_list" != *"($isess_wl/bad-cmd.desktop) — unavailable (missing command: mapfile)"* ||
  "$is_list" != *"($isess_wl/bad-try.desktop) — unavailable (missing TryExec: mapfile)"* ||
  "$is_out" != *"mode=wayland, template=create"* ]]; then
  is_ok=0
  is_report+=" interpreter-or-builtin rc=$is_rc list=[$is_list] out=[$is_out];"
fi
cat >"$isess_wl/wrapped-sway.desktop" <<'EOF'
[Desktop Entry]
Name=Wrapped Sway
Exec=/usr/lib/plasma-dbus-run-session-if-needed /usr/bin/missing-helper --flag
EOF
reset_isess_fixture
is_rc=0
is_out="$(run_isess_cmd --install-session "$isess_wl/wrapped-sway.desktop" 2>&1)" || is_rc=$?
if [[ $is_rc -ne 1 || -s "$isess_sudo_log" || -e "$isess_home/.config" ||
  "$is_out" != *"Missing command: /usr/bin/missing-helper"* ]]; then
  is_ok=0
  is_report+=" missing-plasma-target rc=$is_rc out=[$is_out];"
fi

# 4. Session names without a slash resolve through the --list-sessions directories.
# Run from $isess_dir (no *.desktop there) so a stray file in the caller's cwd cannot count as a literal path.
reset_isess_fixture
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --install-session sway --keyring kwallet --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -e "$isess_home/.config" || -s "$isess_sudo_log" ||
  "$is_out" != *"Session entry: $isess_wl/sway.desktop (de=sway, mode=wayland, template=create $isess_home/.config/lightxdm/.wayland-session-sway)"* ]]; then
  is_ok=0
  is_report+=" name-unique-wl rc=$is_rc out=[$is_out];"
fi
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --install-session openbox.desktop --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -e "$isess_home/.config" || -s "$isess_sudo_log" ||
  "$is_out" != *"Session entry: $isess_xsess/openbox.desktop (de=openbox, mode=x11, template=create $isess_home/.config/lightxdm/.xinitrc-openbox)"* ]]; then
  is_ok=0
  is_report+=" name-unique-x11 rc=$is_rc out=[$is_out];"
fi
is_rc=0
is_out="$(cd "$isess_dir" && USER_WAYLAND_SESSIONS_DIR="$isess_custom" run_isess_cmd --install-session waybox --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -e "$isess_home/.config" || -s "$isess_sudo_log" ||
  "$is_out" != *"Session entry: $isess_custom/waybox.desktop (de=waybox, mode=wayland, "* ]]; then
  is_ok=0
  is_report+=" name-user-wl rc=$is_rc out=[$is_out];"
fi
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --init-template --de x --from-session sway 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.wayland-session-x" || -e "$isess_home/.config/lightxdm/.xinitrc-x" || -s "$isess_sudo_log" ]] ||
  ! grep -Fxq 'exec sway --unsupported-gpu' "$isess_home/.config/lightxdm/.wayland-session-x" ||
  ! grep -Fxq 'export XDG_CURRENT_DESKTOP=sway' "$isess_home/.config/lightxdm/.wayland-session-x" ||
  ! grep -Fxq 'export XDG_SESSION_TYPE=wayland' "$isess_home/.config/lightxdm/.wayland-session-x"; then
  is_ok=0
  is_report+=" name-from-session-wl rc=$is_rc out=[$is_out];"
fi
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --init-template --from-session sway 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.wayland-session-sway" || -e "$isess_home/.config/lightxdm/.xinitrc-sway" || -s "$isess_sudo_log" ]] ||
  ! grep -Fxq 'exec sway --unsupported-gpu' "$isess_home/.config/lightxdm/.wayland-session-sway" ||
  ! grep -Fxq 'export DESKTOP_SESSION=sway' "$isess_home/.config/lightxdm/.wayland-session-sway" ||
  ! grep -Fxq 'export XDG_CURRENT_DESKTOP=sway' "$isess_home/.config/lightxdm/.wayland-session-sway" ||
  ! grep -Fxq 'export XDG_SESSION_TYPE=wayland' "$isess_home/.config/lightxdm/.wayland-session-sway"; then
  is_ok=0
  is_report+=" name-from-session-wl-derived-de rc=$is_rc out=[$is_out];"
fi
rm -f "$isess_home/.config/lightxdm/.wayland-session-sway"
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --install-session sway --de x --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -s "$isess_sudo_log" ||
  "$is_out" != *"template=reuse $isess_home/.config/lightxdm/.wayland-session-x"* ]]; then
  is_ok=0
  is_report+=" name-from-session-wl-reuse rc=$is_rc out=[$is_out];"
fi
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --init-template --de ob --from-session openbox 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.xinitrc-ob" || -e "$isess_home/.config/lightxdm/.wayland-session-ob" || -s "$isess_sudo_log" ]] ||
  ! grep -Fxq 'exec openbox --sm-disable' "$isess_home/.config/lightxdm/.xinitrc-ob" ||
  ! grep -Fxq 'export XDG_CURRENT_DESKTOP=OPENBOX' "$isess_home/.config/lightxdm/.xinitrc-ob" ||
  ! grep -Fxq 'export XDG_SESSION_TYPE=x11' "$isess_home/.config/lightxdm/.xinitrc-ob"; then
  is_ok=0
  is_report+=" name-from-session-x11 rc=$is_rc out=[$is_out];"
fi
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --init-template --from-session openbox 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.xinitrc-openbox" || -e "$isess_home/.config/lightxdm/.wayland-session-openbox" || -s "$isess_sudo_log" ]] ||
  ! grep -Fxq 'exec openbox --sm-disable' "$isess_home/.config/lightxdm/.xinitrc-openbox" ||
  ! grep -Fxq 'export DESKTOP_SESSION=openbox' "$isess_home/.config/lightxdm/.xinitrc-openbox" ||
  ! grep -Fxq 'export XDG_CURRENT_DESKTOP=OPENBOX' "$isess_home/.config/lightxdm/.xinitrc-openbox" ||
  ! grep -Fxq 'export XDG_SESSION_TYPE=x11' "$isess_home/.config/lightxdm/.xinitrc-openbox"; then
  is_ok=0
  is_report+=" name-from-session-x11-derived-de rc=$is_rc out=[$is_out];"
fi
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --init-template --wayland --de wb --from-session "$isess_custom/waybox.desktop" 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.wayland-session-wb" || -e "$isess_home/.config/lightxdm/.xinitrc-wb" || -s "$isess_sudo_log" ]] ||
  ! grep -Fxq 'exec waybox' "$isess_home/.config/lightxdm/.wayland-session-wb" ||
  ! grep -Fxq 'export XDG_SESSION_TYPE=wayland' "$isess_home/.config/lightxdm/.wayland-session-wb"; then
  is_ok=0
  is_report+=" explicit-wayland-from-session rc=$is_rc out=[$is_out];"
fi
# A slash-less *.desktop file in the current directory stays a literal path.
reset_isess_fixture
is_rc=0
is_out="$(cd "$isess_custom" && run_isess_cmd --install-session waybox.desktop --wayland --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || -e "$isess_home/.config" || -s "$isess_sudo_log" ||
  "$is_out" != *"Session entry: waybox.desktop (de=waybox, mode=wayland, "* ]]; then
  is_ok=0
  is_report+=" name-cwd-literal rc=$is_rc out=[$is_out];"
fi
# It never replaces an installed session of the same name, unless the current directory is the one the session is installed in.
# Nor does a link to the installed entry: whoever made it can change it while the sudo prompt waits.
mkdir -p "$isess_dir/shared" "$isess_dir/linked"
sed 's/^Exec=.*/Exec=not-openbox/' "$isess_xsess/openbox.desktop" >"$isess_dir/shared/openbox.desktop"
ln -s "$isess_xsess/openbox.desktop" "$isess_dir/linked/openbox.desktop"
for is_cwd in shared linked; do
  for is_name_args in "--install-session openbox.desktop" "--install-session openbox.desktop --dry-run" \
    "--init-template --from-session openbox.desktop"; do
    is_rc=0
    read -r -a is_name_argv <<<"$is_name_args"
    is_out="$(cd "$isess_dir/$is_cwd" && run_isess_cmd "${is_name_argv[@]}" 2>&1)" || is_rc=$?
    if [[ $is_rc -ne 1 || -e "$isess_home/.config" || -s "$isess_sudo_log" || "$is_out" != *"also an installed session"* ||
      "$is_out" != *"  ./openbox.desktop"* || "$is_out" != *"  $isess_xsess/openbox.desktop"* ]]; then
      is_ok=0
      is_report+=" name-cwd-and-installed [$is_cwd $is_name_args] rc=$is_rc out=[$is_out];"
    fi
  done
done
is_rc=0
is_out="$(cd "$isess_xsess" && run_isess_cmd --install-session openbox.desktop --dry-run 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || "$is_out" != *"Session entry: openbox.desktop (de=openbox, mode=x11, "* ]]; then
  is_ok=0
  is_report+=" name-cwd-is-session-dir rc=$is_rc out=[$is_out];"
fi

# Ambiguous (X11 and Wayland) and unknown names are refused before any change, listing paths.
cat >"$isess_xsess/dual.desktop" <<'EOF'
[Desktop Entry]
Name=Dual X11
Exec=openbox
Type=Application
EOF
cat >"$isess_wl/dual.desktop" <<'EOF'
[Desktop Entry]
Name=Dual Wayland
Exec=sway
Type=Application
EOF
reset_isess_fixture
for is_name_args in \
  "--install-session dual" \
  "--install-session dual.desktop --dry-run" \
  "--init-template --de dualx --from-session dual" \
  "--init-template --from-session dual"; do
  is_rc=0
  read -r -a is_name_argv <<<"$is_name_args"
  is_out="$(cd "$isess_dir" && run_isess_cmd "${is_name_argv[@]}" 2>&1)" || is_rc=$?
  if [[ $is_rc -ne 1 || "$is_out" != *"matches both an X11 and a Wayland session"* ||
    "$is_out" != *"$isess_xsess/dual.desktop"* || "$is_out" != *"$isess_wl/dual.desktop"* ]]; then
    is_ok=0
    is_report+=" name-ambiguous($is_name_args) rc=$is_rc out=[$is_out];"
  fi
done
for is_name_args in \
  "--install-session no-such-session" \
  "--install-session no-such-session.desktop --dry-run" \
  "--init-template --de nosuch --from-session no-such-session"; do
  is_rc=0
  read -r -a is_name_argv <<<"$is_name_args"
  is_out="$(cd "$isess_dir" && run_isess_cmd "${is_name_argv[@]}" 2>&1)" || is_rc=$?
  if [[ $is_rc -ne 1 || "$is_out" != *"No session entry named no-such-session.desktop"* ||
    "$is_out" != *"$isess_xsess"* || "$is_out" != *"$isess_wl"* ]]; then
    is_ok=0
    is_report+=" name-unknown($is_name_args) rc=$is_rc out=[$is_out];"
  fi
done
if [[ -s "$isess_sudo_log" || -e "$isess_home/.config" ]]; then
  is_ok=0
  is_report+=" name-refusal-touched-sudo-or-home;"
fi
# When --wayland or --uwsm is passed, a dual (X11 + Wayland) session name resolves to the Wayland entry.
printf '#!/usr/bin/env bash\nexit 0\n' >"$isess_bin/uwsm"
chmod +x "$isess_bin/uwsm"
for is_name_args in \
  "--install-session dual --wayland --dry-run" \
  "--install-session dual.desktop --wayland --dry-run" \
  "--install-session dual --uwsm --dry-run"; do
  is_rc=0
  read -r -a is_name_argv <<<"$is_name_args"
  is_out="$(cd "$isess_dir" && run_isess_cmd "${is_name_argv[@]}" 2>&1)" || is_rc=$?
  if [[ $is_rc -ne 0 || -e "$isess_home/.config" || -s "$isess_sudo_log" ||
    "$is_out" != *"Session entry: $isess_wl/dual.desktop (de=dual, mode=wayland, template=create $isess_home/.config/lightxdm/.wayland-session-dual)"* ]]; then
    is_ok=0
    is_report+=" name-dual-wl-install($is_name_args) rc=$is_rc out=[$is_out];"
  fi
done
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --init-template --wayland --de dualw --from-session dual 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.wayland-session-dualw" || -e "$isess_home/.config/lightxdm/.xinitrc-dualw" || -s "$isess_sudo_log" ]] ||
  ! grep -Fxq 'exec sway' "$isess_home/.config/lightxdm/.wayland-session-dualw" ||
  ! grep -Fxq 'export XDG_SESSION_TYPE=wayland' "$isess_home/.config/lightxdm/.wayland-session-dualw"; then
  is_ok=0
  is_report+=" name-dual-wl-init rc=$is_rc out=[$is_out];"
fi
reset_isess_fixture
is_rc=0
is_out="$(cd "$isess_dir" && run_isess_cmd --init-template --from-session dual --uwsm 2>&1)" || is_rc=$?
if [[ $is_rc -ne 0 || ! -f "$isess_home/.config/lightxdm/.wayland-session-dual" || -e "$isess_home/.config/lightxdm/.xinitrc-dual" || -s "$isess_sudo_log" ]] ||
  ! grep -Fxq 'exec uwsm start -- sway' "$isess_home/.config/lightxdm/.wayland-session-dual" ||
  ! grep -Fxq 'export XDG_SESSION_TYPE=wayland' "$isess_home/.config/lightxdm/.wayland-session-dual"; then
  is_ok=0
  is_report+=" name-dual-uwsm-init rc=$is_rc out=[$is_out];"
fi
# The X11 entry can reuse its template. That same template blocks the Wayland entry from the ready count.
reset_isess_fixture
mkdir -p "$isess_home/.config/lightxdm"
printf '#!/bin/bash\nexec openbox\n' >"$isess_home/.config/lightxdm/.xinitrc-dual"
is_rc=0
is_out="$(run_isess_cmd --list-sessions 2>&1)" || is_rc=$?
is_js_rc=0
is_js="$(run_isess_cmd --list-sessions --json 2>&1)" || is_js_rc=$?
is_dual_wl="$(grep -A1 -F -- "[wayland] Dual Wayland ($isess_wl/dual.desktop)" <<<"$is_out" || true)"
is_dual_x11="$(grep -A1 -F -- "[x11] Dual X11 ($isess_xsess/dual.desktop)" <<<"$is_out" || true)"
is_dual_wl_js="$(grep -F -- "\"file\": \"$isess_wl/dual.desktop\"" <<<"$is_js" || true)"
is_ready_entries="$(grep -Fc '"ready": true' <<<"$is_js" || true)"
if [[ $is_rc -ne 0 || $is_js_rc -ne 0 ||
  "$is_dual_wl" != *"— unavailable (other template exists: $isess_home/.config/lightxdm/.xinitrc-dual)"* ||
  "$is_dual_wl" == *"  init: "* || "$is_dual_wl" == *"  install: "* ||
  "$is_dual_x11" != *"— ready; template exists: $isess_home/.config/lightxdm/.xinitrc-dual"$'\n'"  install: "*"--install-session $isess_xsess/dual.desktop" ||
  "$is_js" != *"\"ready_count\": $is_ready_entries,"* ||
  "$is_dual_wl_js" != *"\"ready\": false, \"status\": \"unavailable\", \"error\": \"other template exists: $isess_home/.config/lightxdm/.xinitrc-dual\""* ||
  "$is_dual_wl_js" != *"\"other_template_path\": \"$isess_home/.config/lightxdm/.xinitrc-dual\""* ||
  "$is_dual_wl_js" != *'"suggested_init_command": null, "suggested_install_command": null'* ]]; then
  is_ok=0
  is_report+=" list-other-template rc=$is_rc/$is_js_rc out=[$is_out] json=[$is_js];"
fi
rm -f "$isess_bin/uwsm" "$isess_xsess/dual.desktop" "$isess_wl/dual.desktop"
reset_isess_fixture

if [[ $is_ok -eq 1 ]]; then
  pass "install.sh --install-session provisions custom X11/Wayland sessions idempotently with pre-sudo validation"
else
  fail "install.sh --install-session:$is_report"
fi

# --- install.sh --uwsm: custom Wayland templates start the compositor through uwsm ---
uw_ok=1
uw_report=""
uw_tmpl="$isess_home/.config/lightxdm/.wayland-session-sway"
uw_exec_line='exec uwsm start -- sway --unsupported-gpu'
cat >"$isess_bin/uwsm" <<'EOF'
#!/bin/bash
printf '<%s>' "$SSH_AUTH_SOCK" "$DESKTOP_SESSION" "$XDG_CURRENT_DESKTOP" "$XDG_SESSION_TYPE" "$@"
EOF
chmod +x "$isess_bin/uwsm"

# Without uwsm on hermetic PATH (even when uwsm exists in shadowed $isess_bin, /usr/bin, or /bin):
# --init-template warns but writes; --install-session refuses before any change.
isess_nouwsm_bin="$isess_dir/nouwsm_bin"
mkdir -p "$isess_nouwsm_bin"
cp "$isess_bin/"{sudo,sway,openbox,waybox,id,getent,systemctl,pacman,startx,X,stat} "$isess_nouwsm_bin/"
for is_tool in bash dirname tr readlink cat date rm mkdir grep cut mktemp chmod cp mv sha256sum awk flock; do
  if is_tool_path="$(PATH="/usr/bin:/bin" command -v "$is_tool" 2>/dev/null)"; then
    ln -sf "$is_tool_path" "$isess_nouwsm_bin/$is_tool"
  fi
done
rm -f "$isess_nouwsm_bin/uwsm"

reset_isess_fixture
uw_rc=0
uw_out="$(cd "$isess_dir" && ISESS_PATH="$isess_nouwsm_bin" run_isess_cmd --init-template --wayland --de sway --from-session sway --uwsm 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 || -s "$isess_sudo_log" || "$uw_out" != *"Warning: uwsm is not on PATH"* ]] ||
  ! grep -Fxq "$uw_exec_line" "$uw_tmpl"; then
  uw_ok=0
  uw_report+=" init-no-uwsm rc=$uw_rc out=[$uw_out];"
fi
reset_isess_fixture
uw_rc=0
uw_out="$(cd "$isess_dir" && ISESS_PATH="$isess_nouwsm_bin" run_isess_cmd --install-session sway --uwsm --dry-run 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 1 || -s "$isess_sudo_log" || -e "$isess_home/.config" || "$uw_out" != *"Missing command: uwsm"* ||
  "$uw_out" != *"Install uwsm and re-run, or rerun with --wayland instead of --uwsm."* ]]; then
  uw_ok=0
  uw_report+=" install-no-uwsm rc=$uw_rc out=[$uw_out];"
fi

# Mutation check: if a uwsm stub is present in the isolated PATH, the negative checks above must fail.
cp "$isess_bin/uwsm" "$isess_nouwsm_bin/uwsm"
reset_isess_fixture
uw_mut_init_neg=0
uw_mut_init_rc=0
uw_mut_init_out="$(cd "$isess_dir" && ISESS_PATH="$isess_nouwsm_bin" run_isess_cmd --init-template --wayland --de sway --from-session sway --uwsm 2>&1)" || uw_mut_init_rc=$?
if [[ $uw_mut_init_rc -eq 0 && ! -s "$isess_sudo_log" && "$uw_mut_init_out" == *"Warning: uwsm is not on PATH"* ]] &&
  grep -Fxq "$uw_exec_line" "$uw_tmpl"; then
  uw_mut_init_neg=1
fi
reset_isess_fixture
uw_mut_install_neg=0
uw_mut_install_rc=0
uw_mut_install_out="$(cd "$isess_dir" && ISESS_PATH="$isess_nouwsm_bin" run_isess_cmd --install-session sway --uwsm --dry-run 2>&1)" || uw_mut_install_rc=$?
if [[ $uw_mut_install_rc -eq 1 && ! -s "$isess_sudo_log" && ! -e "$isess_home/.config" && "$uw_mut_install_out" == *"Missing command: uwsm"* ]]; then
  uw_mut_install_neg=1
fi
rm -f "$isess_nouwsm_bin/uwsm"
if [[ $uw_mut_init_neg -ne 0 || $uw_mut_install_neg -ne 0 || $uw_mut_init_rc -ne 0 || $uw_mut_install_rc -ne 0 ]]; then
  uw_ok=0
  uw_report+=" mutation-stub-in-isolated-path init_neg=$uw_mut_init_neg(rc=$uw_mut_init_rc) install_neg=$uw_mut_install_neg(rc=$uw_mut_install_rc);"
fi

# --init-template [--wayland] [--de <id>] --from-session --uwsm wraps the imported command and keeps the rest of the template.
for uw_init_args in \
  "--init-template --wayland --de sway --from-session sway --uwsm" \
  "--init-template --de sway --from-session sway --uwsm" \
  "--init-template --from-session sway --uwsm"; do
  reset_isess_fixture
  uw_rc=0
  read -r -a uw_init_argv <<<"$uw_init_args"
  uw_out="$(cd "$isess_dir" && run_isess_cmd "${uw_init_argv[@]}" 2>&1)" || uw_rc=$?
  uw_syntax_rc=0
  bash -n "$uw_tmpl" 2>/dev/null || uw_syntax_rc=$?
  if [[ $uw_rc -ne 0 || $uw_syntax_rc -ne 0 || -s "$isess_sudo_log" || "$uw_out" == *"Warning: uwsm"* ||
    "$(stat -c '%a' "$uw_tmpl" 2>/dev/null)" != 755 ]] ||
    ! grep -Fxq "$uw_exec_line" "$uw_tmpl" ||
    [[ "$(grep -c '^exec ' "$uw_tmpl")" != 1 ]] ||
    ! grep -Fxq 'export DESKTOP_SESSION=sway' "$uw_tmpl" ||
    ! grep -Fxq 'export XDG_CURRENT_DESKTOP=sway' "$uw_tmpl" ||
    ! grep -Fxq 'export XDG_SESSION_TYPE=wayland' "$uw_tmpl" ||
    grep -Fq '30-systemd-environment-d-generator' "$uw_tmpl"; then
    uw_ok=0
    uw_report+=" init($uw_init_args) rc=$uw_rc syntax=$uw_syntax_rc out=[$uw_out];"
  fi
done
# The install preflight checks uwsm and the wrapped command or .desktop entry of such a template.
uw_rc=0
uw_out="$(HOME="$isess_home" PATH="$isess_bin:/usr/bin:/bin" bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$uw_tmpl" 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 ]]; then
  uw_ok=0
  uw_report+=" preflight-ok rc=$uw_rc out=[$uw_out];"
fi
mkdir -p "$isess_home/.config/lightxdm"
printf '%s\n' 'exec uwsm start -- definitely-missing-compositor' >"$isess_home/.config/lightxdm/.wayland-session-uwmissing"
uw_rc=0
uw_out="$(HOME="$isess_home" PATH="$isess_bin:/usr/bin:/bin" bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$isess_home/.config/lightxdm/.wayland-session-uwmissing" 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 1 || "$uw_out" != *"Missing command: definitely-missing-compositor"* ]]; then
  uw_ok=0
  uw_report+=" preflight-wrapped-missing rc=$uw_rc out=[$uw_out];"
fi
mkdir -p "$isess_home/.config/lightxdm"
printf '%s\n' 'exec uwsm start -- hyprland.desktop' >"$isess_home/.config/lightxdm/.wayland-session-uwhd"
uw_rc=0
uw_out="$(HOME="$isess_home" WAYLAND_SESSIONS_DIR="$isess_wl" XSESSIONS_DIR="$isess_xsess" PATH="$isess_bin:/usr/bin:/bin" bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$isess_home/.config/lightxdm/.wayland-session-uwhd" 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 1 || "$uw_out" != *"missing session entry: hyprland.desktop"* ]]; then
  uw_ok=0
  uw_report+=" preflight-missing-desktop-id rc=$uw_rc out=[$uw_out];"
fi
printf '%s\n' 'exec uwsm start -- sway.desktop' >"$isess_home/.config/lightxdm/.wayland-session-uwsway"
uw_rc=0
uw_out="$(HOME="$isess_home" WAYLAND_SESSIONS_DIR="$isess_wl" XSESSIONS_DIR="$isess_xsess" PATH="$isess_bin:/usr/bin:/bin" bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$isess_home/.config/lightxdm/.wayland-session-uwsway" 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 ]]; then
  uw_ok=0
  uw_report+=" preflight-working-desktop-id rc=$uw_rc out=[$uw_out];"
fi

# --install-session --uwsm previews, then installs, the wrapped session command.
reset_isess_fixture
uw_rc=0
uw_out="$(cd "$isess_dir" && run_isess_cmd --install-session sway --uwsm --dry-run 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 || -s "$isess_sudo_log" || -e "$isess_home/.config" ||
  "$uw_out" != *"mode=wayland, template=create $uw_tmpl"* ]]; then
  uw_ok=0
  uw_report+=" install-dry rc=$uw_rc out=[$uw_out];"
fi
uw_rc=0
uw_out="$(cd "$isess_dir" && run_isess_cmd --install-session sway --uwsm 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 || ! -x "$isess_home/.wayland-session" ]] ||
  ! grep -Fxq "$uw_exec_line" "$uw_tmpl" ||
  ! grep -Fxq "$uw_exec_line" "$isess_home/.wayland-session"; then
  uw_ok=0
  uw_report+=" install-live rc=$uw_rc out=[$uw_out];"
fi
printf 'export SSH_AUTH_SOCK=/fixture/uwsm-agent.sock\n' >"$isess_home/.gpg-agent-gnome"
uw_rc=0
uw_out="$(env -i HOME="$isess_home" PATH="$isess_bin" "$isess_home/.wayland-session" 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 || "$uw_out" != '</fixture/uwsm-agent.sock><sway><sway><wayland><start><--><sway><--unsupported-gpu>' ]]; then
  uw_ok=0
  uw_report+=" uwsm launcher agent and arguments rc=$uw_rc out=[$uw_out];"
fi
# An existing template is never reshaped: --uwsm refuses it instead of being silently ignored.
uw_before="$({ sha256sum <"$uw_tmpl"; } 2>/dev/null || true)"
: >"$isess_sudo_log"
uw_rc=0
uw_out="$(cd "$isess_dir" && run_isess_cmd --install-session sway --uwsm 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 1 || -s "$isess_sudo_log" || "$(sha256sum <"$uw_tmpl")" != "$uw_before" ||
  "$uw_out" != *"--uwsm only shapes a new template"* || "$uw_out" != *"rerun with --wayland instead of --uwsm to use it as it is"* ]]; then
  uw_ok=0
  uw_report+=" install-existing rc=$uw_rc out=[$uw_out];"
fi
# The rerun the refusal names keeps the template and its uwsm exec line.
uw_rc=0
uw_out="$(cd "$isess_dir" && run_isess_cmd --install-session sway --wayland 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 || "$(sha256sum <"$uw_tmpl")" != "$uw_before" ]] ||
  ! grep -Fxq "$uw_exec_line" "$uw_tmpl" ||
  ! grep -Fxq "$uw_exec_line" "$isess_home/.wayland-session"; then
  uw_ok=0
  uw_report+=" install-existing-rerun rc=$uw_rc out=[$uw_out];"
fi

# X11 sessions, built-in ids and other modes refuse --uwsm before any change.
reset_isess_fixture
mkdir -p "$isess_wl"
cat >"$isess_wl/hyprland-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland (uwsm)
Exec=uwsm start -- hyprland.desktop
DesktopNames=Hyprland
Type=Application
EOF
for uw_bad in \
  "--install-session hyprland-uwsm --uwsm|already starts uwsm: $isess_wl/hyprland-uwsm.desktop (rerun with --wayland instead of --uwsm)" \
  "--init-template --wayland --de hyprland --from-session hyprland-uwsm --uwsm|already starts uwsm: $isess_wl/hyprland-uwsm.desktop (rerun with --wayland instead of --uwsm)" \
  "--init-template --from-session hyprland-uwsm --uwsm|already starts uwsm: $isess_wl/hyprland-uwsm.desktop (rerun with --wayland instead of --uwsm)" \
  "--uwsm --no-packages --de sway|--uwsm requires --init-template --wayland" \
  "--init-template --de sway --uwsm|--uwsm with --init-template requires --wayland or a wayland-sessions entry" \
  "--init-template --de sway --from-session openbox --uwsm|--uwsm with --init-template requires --wayland or a wayland-sessions entry" \
  "--init-template --from-session openbox --uwsm|--uwsm with --init-template requires --wayland or a wayland-sessions entry" \
  "--init-template --wayland --de i3 --uwsm|only for custom ids" \
  "--init-template --wayland --de plasma --uwsm|only for custom ids" \
  "--install-session openbox --uwsm|--uwsm is only for Wayland sessions" \
  "--install-session sway --de i3 --uwsm|only for custom ids" \
  "--install-session sway --uwsm --pam-only|--pam-only" \
  "--uwsm --status|--status cannot be combined" \
  "--uwsm --list-sessions|--list-sessions cannot be combined" \
  "--uwsm --doctor|--doctor cannot be combined" \
  "--uwsm --update|--update reuses the saved choices"; do
  uw_args="${uw_bad%%|*}"
  uw_expect="${uw_bad#*|}"
  read -r -a uw_argv <<<"$uw_args"
  uw_rc=0
  uw_out="$(cd "$isess_dir" && run_isess_cmd "${uw_argv[@]}" 2>&1)" || uw_rc=$?
  if [[ $uw_rc -ne 1 || "$uw_out" != *"$uw_expect"* ]]; then
    uw_ok=0
    uw_report+=" bad($uw_args) rc=$uw_rc out=[$uw_out];"
  fi
done
if [[ -s "$isess_sudo_log" || -e "$isess_home/.config" ]]; then
  uw_ok=0
  uw_report+=" bad-touched-sudo-or-home;"
fi
# A session name in both session dirs picks its Wayland entry only with --wayland or --uwsm, so leaving --uwsm
# out would be refused as ambiguous; the advised --wayland rerun passes the gate (the wrapped target exists).
printf '[Desktop Entry]\nName=Dual X11\nExec=openbox\nType=Application\n' >"$isess_xsess/dual.desktop"
printf '[Desktop Entry]\nName=Dual Wayland\nExec=uwsm start -- sway\nType=Application\n' >"$isess_wl/dual.desktop"
uw_dual_refusal="already starts uwsm: $isess_wl/dual.desktop (rerun with --wayland instead of --uwsm)"
uw_rc=0
uw_out="$(cd "$isess_dir" && run_isess_cmd --install-session dual --uwsm --dry-run 2>&1)" || uw_rc=$?
uw_re_rc=0
uw_re_out="$(cd "$isess_dir" && run_isess_cmd --install-session dual --wayland --dry-run 2>&1)" || uw_re_rc=$?
if [[ $uw_rc -ne 1 || "$uw_out" != *"$uw_dual_refusal"* || $uw_re_rc -ne 0 ||
  "$uw_re_out" != *"Session entry: $isess_wl/dual.desktop (de=dual, mode=wayland, template=create $isess_home/.config/lightxdm/.wayland-session-dual)"* ||
  -s "$isess_sudo_log" || -e "$isess_home/.config" ]]; then
  uw_ok=0
  uw_report+=" dual-install-rerun rc=$uw_rc/$uw_re_rc out=[$uw_out] rerun=[$uw_re_out];"
fi
uw_rc=0
uw_out="$(cd "$isess_dir" && run_isess_cmd --init-template --from-session dual --uwsm 2>&1)" || uw_rc=$?
uw_re_rc=0
uw_re_out="$(cd "$isess_dir" && run_isess_cmd --init-template --from-session dual --wayland 2>&1)" || uw_re_rc=$?
if [[ $uw_rc -ne 1 || "$uw_out" != *"$uw_dual_refusal"* || $uw_re_rc -ne 0 || -s "$isess_sudo_log" ]] ||
  ! grep -Fxq 'exec uwsm start -- sway' "$isess_home/.config/lightxdm/.wayland-session-dual"; then
  uw_ok=0
  uw_report+=" dual-init-rerun rc=$uw_rc/$uw_re_rc out=[$uw_out] rerun=[$uw_re_out];"
fi
rm -f "$isess_bin/uwsm" "$isess_wl/hyprland-uwsm.desktop" "$isess_xsess/dual.desktop" "$isess_wl/dual.desktop"
reset_isess_fixture

if [[ $uw_ok -eq 1 ]]; then
  pass "install.sh --uwsm wraps custom Wayland templates in uwsm start and refuses X11, built-in and conflicting combinations"
else
  fail "install.sh --uwsm:$uw_report"
fi

# --- Native uwsm start entries: unwrap wrapped target in readiness checks and omit env generator ---
uw_wrap_ok=1
uw_wrap_report=""
uw_wrap_dir="$TMP_DIR/uwsm_unwrap"
uw_wrap_home="$uw_wrap_dir/home"
uw_wrap_root="$uw_wrap_dir/root"
uw_wrap_wl="$uw_wrap_root/usr/share/wayland-sessions"
uw_wrap_x11="$uw_wrap_root/usr/share/xsessions"
uw_wrap_bin="$uw_wrap_dir/bin"
uw_wrap_etc="$uw_wrap_dir/etc"
uw_wrap_state="$uw_wrap_dir/state"
mkdir -p "$uw_wrap_home" "$uw_wrap_wl" "$uw_wrap_x11" "$uw_wrap_root/usr/bin" "$uw_wrap_bin" \
  "$uw_wrap_etc/pam.d" "$uw_wrap_etc/lightxdm" "$uw_wrap_etc/systemd/system" "$uw_wrap_etc/getty@tty1.service.d" "$uw_wrap_state"
printf '#%%PAM-1.0\nauth include system-local-login\n' >"$uw_wrap_etc/pam.d/login"
cp "$isess_bin/"{sudo,id,getent,systemctl,pacman,startx,X,stat} "$uw_wrap_bin/"
for uw_tool in bash dirname basename env tr readlink cat date rm mkdir grep cut mktemp chmod cp mv sha256sum awk install sed head tail tee flock touch wc sort find uname locale; do
  if uw_tool_path="$(PATH="/usr/bin:/bin" command -v "$uw_tool" 2>/dev/null)"; then
    ln -sf "$uw_tool_path" "$uw_wrap_bin/$uw_tool"
  fi
done
printf '#!/usr/bin/env bash\nexit 0\n' >"$uw_wrap_bin/uwsm"
printf '#!/usr/bin/env bash\nexit 0\n' >"$uw_wrap_root/usr/bin/uwsm"
chmod +x "$uw_wrap_bin/uwsm" "$uw_wrap_root/usr/bin/uwsm"

run_uw_wrap_cmd() {
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
    HOME="$uw_wrap_home" \
    USER="testuser" \
    XDG_STATE_HOME="$uw_wrap_state" \
    SESSION_ROOT="$uw_wrap_root" \
    XSESSIONS_DIR="" \
    WAYLAND_SESSIONS_DIR="" \
    LOGIN_FILE="$uw_wrap_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$uw_wrap_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$uw_wrap_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$uw_wrap_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$uw_wrap_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$uw_wrap_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$uw_wrap_etc/getty@tty1.service.d" \
    ISESS_SUDO_LOG="$uw_wrap_dir/sudo.log" \
    PATH="$uw_wrap_bin" \
    bash "$REPO_ROOT/install.sh" "$@"
}
: >"$uw_wrap_dir/sudo.log"

cat >"$uw_wrap_wl/hyprland-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland (uwsm)
Exec=uwsm start -- hyprland.desktop
DesktopNames=Hyprland
Type=Application
EOF
cat >"$uw_wrap_wl/hyprland-action-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland Action (uwsm)
Exec=uwsm start -D Hyprland -- hyprland.desktop:safe
DesktopNames=Hyprland
Type=Application
EOF
cat >"$uw_wrap_wl/direct-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Direct (uwsm)
Exec=uwsm start -D Direct -- /usr/bin/fake-direct-wm
DesktopNames=Direct
Type=Application
EOF
cat >"$uw_wrap_wl/direct-flag-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Direct Flag (uwsm)
Exec=uwsm start -F missing-direct-flag-wm
DesktopNames=DirectFlag
Type=Application
EOF

# 1. Missing wrapped .desktop entry and missing direct executables report unavailable across list/preflight/guided/install-session
uw_rc=0
uw_ls_miss="$(run_uw_wrap_cmd --list-sessions 2>&1)" || uw_rc=$?
uw_pf_miss="$(run_uw_wrap_cmd --preflight --json 2>&1)" || uw_rc=$?
uw_gd_miss_rc=0
uw_gd_miss="$(printf 'q\n' | run_uw_wrap_cmd --guided --dry-run 2>&1)" || uw_gd_miss_rc=$?
uw_is_miss_rc=0
uw_is_miss="$(run_uw_wrap_cmd --install-session hyprland-uwsm --dry-run 2>&1)" || uw_is_miss_rc=$?
uw_is_dir_rc=0
uw_is_dir="$(run_uw_wrap_cmd --install-session direct-uwsm --dry-run 2>&1)" || uw_is_dir_rc=$?
uw_is_flg_rc=0
uw_is_flg="$(run_uw_wrap_cmd --install-session direct-flag-uwsm --dry-run 2>&1)" || uw_is_flg_rc=$?
if [[ $uw_rc -ne 0 || $uw_gd_miss_rc -ne 0 ||
  "$uw_ls_miss" != *"[wayland] Hyprland (uwsm) ($uw_wrap_wl/hyprland-uwsm.desktop) — unavailable (missing session entry: hyprland.desktop)"* ||
  "$uw_ls_miss" != *"[wayland] Hyprland Action (uwsm) ($uw_wrap_wl/hyprland-action-uwsm.desktop) — unavailable (missing session entry: hyprland.desktop)"* ||
  "$uw_ls_miss" != *"[wayland] Direct (uwsm) ($uw_wrap_wl/direct-uwsm.desktop) — unavailable (missing command: /usr/bin/fake-direct-wm)"* ||
  "$uw_ls_miss" != *"[wayland] Direct Flag (uwsm) ($uw_wrap_wl/direct-flag-uwsm.desktop) — unavailable (missing command: missing-direct-flag-wm)"* ||
  "$uw_pf_miss" == *"hyprland-uwsm.desktop"* ||
  "$uw_pf_miss" == *"direct-uwsm.desktop"* ||
  "$uw_gd_miss" == *"hyprland-uwsm.desktop"* ||
  "$uw_gd_miss" == *"direct-uwsm.desktop"* ||
  $uw_is_miss_rc -ne 1 || "$uw_is_miss" != *"missing session entry: hyprland.desktop"* ||
  $uw_is_dir_rc -ne 1 || "$uw_is_dir" != *"not found: /usr/bin/fake-direct-wm"* ||
  $uw_is_flg_rc -ne 1 || "$uw_is_flg" != *"not found: missing-direct-flag-wm"* ||
  -s "$uw_wrap_dir/sudo.log" || -e "$uw_wrap_home/.config" ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" missing-entry(rc=$uw_rc gd=$uw_gd_miss_rc is=$uw_is_miss_rc dir=$uw_is_dir_rc flg=$uw_is_flg_rc ls=$uw_ls_miss);"
fi

# --preflight and --guided leave out a custom entry that --install-session refuses: one whose other-type template
# exists (a custom id uses one session template), as a dangling link for a Wayland entry (sway) and as a regular
# file for an X11 one (ox), and one whose own template fails the gate's checks (ob). No other custom entry is
# ready here, so the Next step names neither --install-session nor any of these entries.
printf '#!/usr/bin/env bash\nexit 0\n' >"$uw_wrap_bin/fake-wm"
chmod +x "$uw_wrap_bin/fake-wm"
printf '[Desktop Entry]\nName=Sway\nExec=fake-wm\nType=Application\n' >"$uw_wrap_wl/sway.desktop"
printf '[Desktop Entry]\nName=Openbox\nExec=fake-wm\nType=Application\n' >"$uw_wrap_x11/ob.desktop"
printf '[Desktop Entry]\nName=Ox\nExec=fake-wm\nType=Application\n' >"$uw_wrap_x11/ox.desktop"
pf_skip_rc=0
pf_skip_ready="$(run_uw_wrap_cmd --preflight --json 2>&1)" || pf_skip_rc=$?
mkdir -p "$uw_wrap_home/.config/lightxdm"
ln -s "$uw_wrap_dir/nowhere" "$uw_wrap_home/.config/lightxdm/.xinitrc-sway"
printf '#!/bin/bash\nexec fake-wm\n' >"$uw_wrap_home/.config/lightxdm/.wayland-session-ox"
printf '#!/bin/bash\nexec missing-x11-wm\n' >"$uw_wrap_home/.config/lightxdm/.xinitrc-ob"
pf_skip_js="$(run_uw_wrap_cmd --preflight --json 2>&1)" || pf_skip_rc=$?
pf_skip_gd="$(printf 'q\n' | run_uw_wrap_cmd --guided --dry-run 2>&1)" || pf_skip_rc=$?
pf_skip_sway_rc=0
pf_skip_sway="$(run_uw_wrap_cmd --install-session sway --dry-run 2>&1)" || pf_skip_sway_rc=$?
pf_skip_ox_rc=0
pf_skip_ox="$(run_uw_wrap_cmd --install-session ox --dry-run 2>&1)" || pf_skip_ox_rc=$?
pf_skip_ob_rc=0
pf_skip_ob="$(run_uw_wrap_cmd --install-session ob --dry-run 2>&1)" || pf_skip_ob_rc=$?
rm -rf "$uw_wrap_home/.config"
# The gate refuses a symlinked ~/.config/lightxdm (a stow layout) before it looks for a template, so all three
# are left out with no template at all.
mkdir -p "$uw_wrap_home/.config" "$uw_wrap_dir/stow-lightxdm"
ln -s "$uw_wrap_dir/stow-lightxdm" "$uw_wrap_home/.config/lightxdm"
pf_link_js="$(run_uw_wrap_cmd --preflight --json 2>&1)" || pf_skip_rc=$?
rm -rf "$uw_wrap_home/.config" "$uw_wrap_dir/stow-lightxdm"
rm -f "$uw_wrap_bin/fake-wm" "$uw_wrap_wl/sway.desktop" "$uw_wrap_x11/ob.desktop" "$uw_wrap_x11/ox.desktop"
if [[ $pf_skip_rc -ne 0 || -s "$uw_wrap_dir/sudo.log" ||
  "$pf_skip_ready" != *"\"detected_custom_sessions\": [\"$uw_wrap_x11/ob.desktop\", \"$uw_wrap_x11/ox.desktop\", \"$uw_wrap_wl/sway.desktop\"]"* ||
  "$pf_skip_js" != *'"detected_custom_sessions": []'* || "$pf_skip_js" != *'"next_step": "'* ||
  "$pf_link_js" != *'"detected_custom_sessions": []'* || "$pf_link_js" != *'"next_step": "'* ||
  "$pf_link_js" == *"--install-session"* ||
  "$pf_skip_gd" != *"Next step: "* || "$pf_skip_gd" != *"Cancelled by user; no changes were made."* ||
  "$pf_skip_js$pf_skip_gd" == *"$uw_wrap_wl/sway.desktop"* || "$pf_skip_js$pf_skip_gd" == *"$uw_wrap_x11/ob.desktop"* ||
  "$pf_skip_js$pf_skip_gd" == *"$uw_wrap_x11/ox.desktop"* || "$pf_skip_js$pf_skip_gd" == *"--install-session"* ||
  $pf_skip_sway_rc -ne 1 || "$pf_skip_sway" != *"a custom id uses one session template"* ||
  $pf_skip_ox_rc -ne 1 || "$pf_skip_ox" != *"a custom id uses one session template"* ||
  $pf_skip_ob_rc -ne 1 || "$pf_skip_ob" != *"Missing command: missing-x11-wm"* ]]; then
  fail "install.sh --preflight/--guided offer a custom session --install-session refuses: rc=$pf_skip_rc/$pf_skip_sway_rc/$pf_skip_ox_rc/$pf_skip_ob_rc ready=[$pf_skip_ready] json=[$pf_skip_js] guided=[$pf_skip_gd] sway=[$pf_skip_sway] ox=[$pf_skip_ox] ob=[$pf_skip_ob] link=[$pf_link_js]"
else
  pass "install.sh --preflight and --guided leave out custom sessions whose other-type template exists, whose template fails the --install-session checks, or whose template directory the gate refuses"
fi

# 2. The default command is missing, but the declared safe action has its own executable.
cp "$uw_wrap_bin/uwsm" "$uw_wrap_root/usr/bin/safe compositor"
cat >"$uw_wrap_wl/hyprland.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland
Exec=fake-hyprland-unwrap
DesktopNames=Hyprland
Type=Application
Actions=other;safe;
[Desktop Action safe]
Name=Safe mode
Exec="/usr/bin/safe compositor" --safe
[Desktop Action other]
Exec=fake-hyprland-unwrap
EOF
uw_rc=0
uw_ls_exec_miss="$(run_uw_wrap_cmd --list-sessions 2>&1)" || uw_rc=$?
uw_is_exec_rc=0
uw_is_exec="$(run_uw_wrap_cmd --install-session hyprland-uwsm --dry-run 2>&1)" || uw_is_exec_rc=$?
uw_is_action="$(run_uw_wrap_cmd --install-session hyprland-action-uwsm --dry-run 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 ||
  "$uw_ls_exec_miss" != *"[wayland] Hyprland (uwsm) ($uw_wrap_wl/hyprland-uwsm.desktop) — unavailable (missing command: fake-hyprland-unwrap)"* ||
  "$uw_ls_exec_miss" != *"[wayland] Hyprland Action (uwsm) ($uw_wrap_wl/hyprland-action-uwsm.desktop) — ready; desktop: Hyprland"* ||
  "$uw_is_action" != *"de=hyprland-action-uwsm, mode=wayland, template=create"* ||
  $uw_is_exec_rc -ne 1 || "$uw_is_exec" != *"not found: fake-hyprland-unwrap"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" missing-wrapped-exec(rc=$uw_rc is=$uw_is_exec_rc ls=$uw_ls_exec_miss out=$uw_is_exec action=$uw_is_action);"
fi

# 3. Wrapped .desktop entry's Exec exists, but its TryExec is missing
printf '#!/usr/bin/env bash\nexit 0\n' >"$uw_wrap_bin/fake-hyprland-unwrap"
chmod +x "$uw_wrap_bin/fake-hyprland-unwrap"
cat >"$uw_wrap_wl/hyprland.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland
TryExec=missing-hypr-tryexec
Exec=fake-hyprland-unwrap
DesktopNames=Hyprland
Type=Application
EOF
uw_rc=0
uw_ls_try_miss="$(run_uw_wrap_cmd --list-sessions 2>&1)" || uw_rc=$?
uw_is_try_rc=0
uw_is_try="$(run_uw_wrap_cmd --install-session hyprland-uwsm --dry-run 2>&1)" || uw_is_try_rc=$?
if [[ $uw_rc -ne 0 ||
  "$uw_ls_try_miss" != *"[wayland] Hyprland (uwsm) ($uw_wrap_wl/hyprland-uwsm.desktop) — unavailable (missing TryExec: missing-hypr-tryexec)"* ||
  $uw_is_try_rc -ne 1 || "$uw_is_try" != *"TryExec executable not found: missing-hypr-tryexec"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" missing-wrapped-tryexec(rc=$uw_rc is=$uw_is_try_rc ls=$uw_ls_try_miss out=$uw_is_try);"
fi

# 4. Installed wrapped compositors report ready and generate templates with no generator and one uwsm
cat >"$uw_wrap_wl/hyprland.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland
TryExec=fake-hyprland-unwrap
Exec=fake-hyprland-unwrap
DesktopNames=Hyprland
Type=Application
Actions=safer;other\;safe;empty;missing;broken;relative;
[Desktop Action safe]
Name=Safe mode
Exec="/usr/bin/safe compositor" --safe
[Desktop Action empty]
Name=No command
[Desktop Action missing]
Exec="/usr/bin/missing action compositor" --safe
[Desktop Action broken]
Exec=plasma-dbus-run-session-if-needed "/usr/bin/missing action compositor"
[Desktop Action relative]
Exec=./relative-action
EOF
cp "$uw_wrap_bin/uwsm" "$uw_wrap_bin/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$uw_wrap_root/usr/bin/fake-direct-wm"
chmod +x "$uw_wrap_root/usr/bin/fake-direct-wm"
cat >"$uw_wrap_wl/abs-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland (abs uwsm)
Exec=/usr/bin/uwsm start -- hyprland.desktop
DesktopNames=Hyprland
Type=Application
EOF

uw_rc=0
uw_ls_ok="$(run_uw_wrap_cmd --list-sessions 2>&1)" || uw_rc=$?
uw_pf_ok="$(run_uw_wrap_cmd --preflight --json 2>&1)" || uw_rc=$?
uw_is_ok_rc=0
uw_is_ok="$(run_uw_wrap_cmd --install-session hyprland-uwsm --dry-run 2>&1)" || uw_is_ok_rc=$?
uw_is_dir_ok_rc=0
uw_is_dir_ok="$(run_uw_wrap_cmd --install-session direct-uwsm --dry-run 2>&1)" || uw_is_dir_ok_rc=$?
if [[ $uw_rc -ne 0 ||
  "$uw_ls_ok" != *"[wayland] Hyprland (uwsm) ($uw_wrap_wl/hyprland-uwsm.desktop) — ready; desktop: Hyprland"* ||
  "$uw_ls_ok" != *"[wayland] Hyprland Action (uwsm) ($uw_wrap_wl/hyprland-action-uwsm.desktop) — unavailable ("* ||
  "$uw_ls_ok" != *"[wayland] Direct (uwsm) ($uw_wrap_wl/direct-uwsm.desktop) — ready; desktop: Direct"* ||
  "$uw_ls_ok" != *"[wayland] Hyprland (abs uwsm) ($uw_wrap_wl/abs-uwsm.desktop) — ready; desktop: Hyprland"* ||
  "$uw_pf_ok" != *"hyprland-uwsm.desktop"* ||
  "$uw_pf_ok" == *"hyprland-action-uwsm.desktop"* ||
  "$uw_pf_ok" != *"direct-uwsm.desktop"* ||
  $uw_is_ok_rc -ne 0 || "$uw_is_ok" != *"de=hyprland-uwsm, mode=wayland, template=create"* ||
  $uw_is_dir_ok_rc -ne 0 || "$uw_is_dir_ok" != *"de=direct-uwsm, mode=wayland, template=create"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" ready-installed(rc=$uw_rc is=$uw_is_ok_rc dir=$uw_is_dir_ok_rc ls=$uw_ls_ok);"
fi

# A working default cannot satisfy a broken action in discovery, a new import, or a repair template.
uw_action_entry="$uw_wrap_wl/hyprland-action-uwsm.desktop"
uw_action_template="$uw_wrap_home/.config/lightxdm/.wayland-session-action-repair"
mkdir -p "${uw_action_template%/*}"
for uw_action in safe safer empty missing broken relative; do
  case "$uw_action" in
    safe | safer | empty) uw_reason="[Desktop Action $uw_action]" ;;
    missing | broken) uw_reason="/usr/bin/missing action compositor" ;;
    relative) uw_reason="./relative-action" ;;
  esac
  uw_action_exec="uwsm start -- hyprland.desktop:$uw_action"
  printf '[Desktop Entry]\nExec=%s\n' "$uw_action_exec" >"$uw_action_entry"
  printf '#!/bin/bash\nexec %s\n' "$uw_action_exec" >"$uw_action_template"
  uw_rc=0 uw_is_rc=0 uw_fix_rc=0
  uw_ls="$(run_uw_wrap_cmd --list-sessions 2>&1)" || uw_rc=$?
  uw_is="$(run_uw_wrap_cmd --install-session hyprland-action-uwsm --dry-run 2>&1)" || uw_is_rc=$?
  uw_fix="$(run_uw_wrap_cmd --fix --dry-run --de action-repair 2>&1)" || uw_fix_rc=$?
  if [[ $uw_rc -ne 0 || "$uw_ls" != *"($uw_action_entry) — unavailable ("* ||
    $uw_is_rc -ne 1 || "$uw_is" != *"$uw_reason"* || $uw_fix_rc -ne 1 || "$uw_fix" != *"$uw_reason"* ]]; then
    uw_wrap_ok=0
    uw_wrap_report+=" action=$uw_action(list=$uw_rc:$uw_ls import=$uw_is_rc:$uw_is repair=$uw_fix_rc:$uw_fix);"
  fi
done

# 5. Generated templates for native uwsm entries omit 30-systemd-environment-d-generator and run one uwsm
uw_tmpl_native="$uw_wrap_home/.config/lightxdm/.wayland-session-hyprland-uwsm"
uw_tmpl_abs="$uw_wrap_home/.config/lightxdm/.wayland-session-abs-uwsm"
uw_init_rc=0
uw_init_out="$(run_uw_wrap_cmd --init-template --from-session hyprland-uwsm 2>&1)" || uw_init_rc=$?
uw_init_abs_rc=0
uw_init_abs_out="$(run_uw_wrap_cmd --init-template --from-session abs-uwsm 2>&1)" || uw_init_abs_rc=$?
uw_syn1=0
bash -n "$uw_tmpl_native" 2>/dev/null || uw_syn1=$?
uw_syn2=0
bash -n "$uw_tmpl_abs" 2>/dev/null || uw_syn2=$?
if [[ $uw_init_rc -ne 0 || $uw_init_abs_rc -ne 0 || $uw_syn1 -ne 0 || $uw_syn2 -ne 0 ]] ||
  grep -Fq '30-systemd-environment-d-generator' "$uw_tmpl_native" ||
  grep -Fq '30-systemd-environment-d-generator' "$uw_tmpl_abs" ||
  ! grep -Fxq 'exec uwsm start -- hyprland.desktop' "$uw_tmpl_native" ||
  ! grep -Fxq 'exec /usr/bin/uwsm start -- hyprland.desktop' "$uw_tmpl_abs" ||
  [[ "$(grep -c '^exec ' "$uw_tmpl_native")" -ne 1 || "$(grep -c 'uwsm start' "$uw_tmpl_native")" -ne 1 ||
     "$(grep -c '^exec ' "$uw_tmpl_abs")" -ne 1 || "$(grep -c 'uwsm start' "$uw_tmpl_abs")" -ne 1 ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" init-template(rc=$uw_init_rc/$uw_init_abs_rc syn=$uw_syn1/$uw_syn2 out1=$uw_init_out out2=$uw_init_abs_out);"
fi

# Live --install-session on a native uwsm entry also writes no generator and one uwsm
mkdir -p "$uw_wrap_root/usr/lib/security"
touch "$uw_wrap_root/usr/lib/security/"{pam_gnome_keyring.so,pam_unix.so}
rm -rf "$uw_wrap_home"
mkdir -p "$uw_wrap_home"
: >"$uw_wrap_dir/sudo.log"
uw_live_rc=0
uw_live_out="$(run_uw_wrap_cmd --install-session hyprland-uwsm 2>&1)" || uw_live_rc=$?
if [[ $uw_live_rc -ne 0 || ! -x "$uw_wrap_home/.wayland-session" ]] ||
  grep -Fq '30-systemd-environment-d-generator' "$uw_wrap_home/.wayland-session" ||
  ! grep -Fxq 'exec uwsm start -- hyprland.desktop' "$uw_wrap_home/.wayland-session" ||
  [[ "$(grep -c 'uwsm start' "$uw_wrap_home/.wayland-session")" -ne 1 ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" live-install(rc=$uw_live_rc out=$uw_live_out);"
fi

# 6. --doctor, --recover, --fix, --no-packages --de <id> and reused --install-session validate existing uwsm templates
uw_doc_ok_rc=0
uw_doc_ok="$(run_uw_wrap_cmd --doctor 2>&1)" || uw_doc_ok_rc=$?
if [[ $uw_doc_ok_rc -ne 0 || "$uw_doc_ok" != *"Session checks: ok"* || "$uw_doc_ok" != *"Doctor: PASS"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" doctor-working(rc=$uw_doc_ok_rc out=$uw_doc_ok);"
fi

# Wrapped .desktop entry's TryExec/Exec binary removed: --doctor and repair flows fail
rm -f "$uw_wrap_bin/fake-hyprland-unwrap"
uw_doc_try_rc=0
uw_doc_try="$(run_uw_wrap_cmd --doctor 2>&1)" || uw_doc_try_rc=$?
if [[ $uw_doc_try_rc -ne 1 ||
  "$uw_doc_try" != *"Session command: FAIL"*"missing TryExec: fake-hyprland-unwrap"* ||
  "$uw_doc_try" != *"Session template: FAIL"*"missing TryExec: fake-hyprland-unwrap"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" doctor-missing-tryexec(rc=$uw_doc_try_rc out=$uw_doc_try);"
fi

cat >"$uw_wrap_wl/hyprland.desktop" <<'EOF'
[Desktop Entry]
Name=Hyprland
Exec=fake-hyprland-unwrap
DesktopNames=Hyprland
Type=Application
EOF
uw_doc_cmd_rc=0
uw_doc_cmd="$(run_uw_wrap_cmd --doctor 2>&1)" || uw_doc_cmd_rc=$?
uw_np_cmd_rc=0
uw_np_cmd="$(run_uw_wrap_cmd --no-packages --de hyprland-uwsm 2>&1)" || uw_np_cmd_rc=$?
uw_rec_cmd_rc=0
uw_rec_cmd="$(run_uw_wrap_cmd --recover 2>&1)" || uw_rec_cmd_rc=$?
uw_fix_cmd_rc=0
uw_fix_cmd="$(run_uw_wrap_cmd --fix --dry-run 2>&1)" || uw_fix_cmd_rc=$?
if [[ $uw_doc_cmd_rc -ne 1 ||
  "$uw_doc_cmd" != *"Session command: FAIL"*"Missing command: fake-hyprland-unwrap"* ||
  "$uw_doc_cmd" != *"Session template: FAIL"*"Missing command: fake-hyprland-unwrap"* ||
  $uw_np_cmd_rc -ne 1 || "$uw_np_cmd" != *"Missing command: fake-hyprland-unwrap"* ||
  $uw_rec_cmd_rc -ne 1 || "$uw_rec_cmd" != *"Missing command: fake-hyprland-unwrap"* ||
  $uw_fix_cmd_rc -ne 1 || "$uw_fix_cmd" != *"Missing command: fake-hyprland-unwrap"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" doctor-missing-wrapped-cmd(doc=$uw_doc_cmd_rc np=$uw_np_cmd_rc rec=$uw_rec_cmd_rc fix=$uw_fix_cmd_rc out=$uw_doc_cmd);"
fi

# Wrapped .desktop entry itself removed: --doctor, repair flows, and reused --install-session template fail
rm -f "$uw_wrap_wl/hyprland.desktop"
cp "$uw_wrap_home/.config/lightxdm/.wayland-session-hyprland-uwsm" "$uw_wrap_home/.config/lightxdm/.wayland-session-direct-uwsm"
uw_doc_ent_rc=0
uw_doc_ent="$(run_uw_wrap_cmd --doctor 2>&1)" || uw_doc_ent_rc=$?
uw_np_ent_rc=0
uw_np_ent="$(run_uw_wrap_cmd --no-packages --de hyprland-uwsm 2>&1)" || uw_np_ent_rc=$?
uw_rec_ent_rc=0
uw_rec_ent="$(run_uw_wrap_cmd --recover 2>&1)" || uw_rec_ent_rc=$?
uw_fix_ent_rc=0
uw_fix_ent="$(run_uw_wrap_cmd --fix --dry-run 2>&1)" || uw_fix_ent_rc=$?
uw_reuse_ent_rc=0
uw_reuse_ent="$(run_uw_wrap_cmd --install-session direct-uwsm --dry-run 2>&1)" || uw_reuse_ent_rc=$?
rm -f "$uw_wrap_home/.config/lightxdm/.wayland-session-direct-uwsm"
if [[ $uw_doc_ent_rc -ne 1 ||
  "$uw_doc_ent" != *"Session command: FAIL"*"missing session entry: hyprland.desktop"* ||
  "$uw_doc_ent" != *"Session template: FAIL"*"missing session entry: hyprland.desktop"* ||
  $uw_np_ent_rc -ne 1 || "$uw_np_ent" != *"missing session entry: hyprland.desktop"* ||
  $uw_rec_ent_rc -ne 1 || "$uw_rec_ent" != *"missing session entry: hyprland.desktop"* ||
  $uw_fix_ent_rc -ne 1 || "$uw_fix_ent" != *"missing session entry: hyprland.desktop"* ||
  $uw_reuse_ent_rc -ne 1 || "$uw_reuse_ent" != *"missing session entry: hyprland.desktop"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" doctor-missing-entry(doc=$uw_doc_ent_rc np=$uw_np_ent_rc rec=$uw_rec_ent_rc fix=$uw_fix_ent_rc reuse=$uw_reuse_ent_rc out=$uw_doc_ent);"
fi

# The refused --no-packages installs above leave the install-pending marker; --doctor reports it until a clean run.
if ! grep -Fxq 'de=hyprland-uwsm' "$uw_wrap_state/lightxdm/install-pending" ||
  [[ "$(run_uw_wrap_cmd --doctor 2>&1)" != *"Install state: FAIL (an install for de=hyprland-uwsm did not finish — re-run: $CMD_INSTALL --no-packages --de hyprland-uwsm $pending_note)"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" install-pending-after-refusal;"
fi
rm -f "$uw_wrap_state/lightxdm/install-pending"

# Direct uwsm start template: working direct command passes --doctor; missing direct command fails --doctor
printf '%s\n' '#!/bin/bash' 'exec uwsm start -D Direct -- /usr/bin/fake-direct-wm' >"$uw_wrap_home/.config/lightxdm/.wayland-session-hyprland-uwsm"
cp "$uw_wrap_home/.config/lightxdm/.wayland-session-hyprland-uwsm" "$uw_wrap_home/.wayland-session"
chmod +x "$uw_wrap_home/.config/lightxdm/.wayland-session-hyprland-uwsm" "$uw_wrap_home/.wayland-session"
uw_doc_dirok_rc=0
uw_doc_dirok="$(run_uw_wrap_cmd --doctor 2>&1)" || uw_doc_dirok_rc=$?
rm -f "$uw_wrap_root/usr/bin/fake-direct-wm"
uw_doc_dirmiss_rc=0
uw_doc_dirmiss="$(run_uw_wrap_cmd --doctor 2>&1)" || uw_doc_dirmiss_rc=$?
printf '%s\n' '#!/bin/bash' 'exec uwsm start -F missing-direct-flag-wm' >"$uw_wrap_home/.config/lightxdm/.wayland-session-hyprland-uwsm"
cp "$uw_wrap_home/.config/lightxdm/.wayland-session-hyprland-uwsm" "$uw_wrap_home/.wayland-session"
uw_doc_flgmiss_rc=0
uw_doc_flgmiss="$(run_uw_wrap_cmd --doctor 2>&1)" || uw_doc_flgmiss_rc=$?
if [[ $uw_doc_dirok_rc -ne 0 || "$uw_doc_dirok" != *"Session checks: ok"* || "$uw_doc_dirok" != *"Doctor: PASS"* ||
  $uw_doc_dirmiss_rc -ne 1 || "$uw_doc_dirmiss" != *"Session command: FAIL"*"Missing command: /usr/bin/fake-direct-wm"* ||
  $uw_doc_flgmiss_rc -ne 1 || "$uw_doc_flgmiss" != *"Session command: FAIL"*"Missing command: missing-direct-flag-wm"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" doctor-direct(ok=$uw_doc_dirok_rc miss=$uw_doc_dirmiss_rc flg=$uw_doc_flgmiss_rc out=$uw_doc_dirmiss);"
fi

# uwsm picks the session itself for "default"/"select"; -G takes a value; a quoted target is the same word.
mkdir -p "$uw_wrap_dir/tmpl"
printf '%s\n' '#!/bin/bash' 'exec uwsm start default' >"$uw_wrap_dir/tmpl/.wayland-session-uwdefault"
printf '%s\n' '#!/bin/bash' 'exec uwsm start -G Compositor -- bash' >"$uw_wrap_dir/tmpl/.wayland-session-uwgeneric"
printf '%s\n' '#!/bin/bash' 'exec uwsm start -- "missing-quoted.desktop"' >"$uw_wrap_dir/tmpl/.wayland-session-uwquoted"
printf '%s\n' '#!/bin/bash' 'exec "/usr/bin/uwsm" start -- "missing-compositor"' >"$uw_wrap_dir/tmpl/.wayland-session-uwqcmd"
# A quoted option value stays one word, and a quote closed inside a word opens nothing.
printf '%s\n' '#!/bin/bash' 'exec uwsm start -N "My Session" -- missing-wm' >"$uw_wrap_dir/tmpl/.wayland-session-uwqname"
printf '%s\n' '#!/bin/bash' 'exec uwsm start --name="My Session" -- missing-wm' >"$uw_wrap_dir/tmpl/.wayland-session-uwqlong"
printf '%s\n' '#!/bin/bash' 'exec uwsm start -N "My"Session -- bash' >"$uw_wrap_dir/tmpl/.wayland-session-uwqjoin"
uw_csc() {
  # The C locale, as in --doctor and --fix.
  # shellcheck disable=SC2016  # expands in the child shell
  LC_ALL=C HOME="$uw_wrap_home" SESSION_ROOT="$uw_wrap_root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" PATH="$uw_wrap_bin" \
    bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$1" 2>&1
}
uw_def_rc=0; uw_def_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwdefault")" || uw_def_rc=$?
uw_gen_rc=0; uw_gen_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwgeneric")" || uw_gen_rc=$?
uw_quo_rc=0; uw_quo_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwquoted")" || uw_quo_rc=$?
uw_qcmd_rc=0; uw_qcmd_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwqcmd")" || uw_qcmd_rc=$?
uw_qname_rc=0; uw_qname_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwqname")" || uw_qname_rc=$?
uw_qlong_rc=0; uw_qlong_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwqlong")" || uw_qlong_rc=$?
uw_qjoin_rc=0; uw_qjoin_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwqjoin")" || uw_qjoin_rc=$?
cp "$uw_wrap_dir/tmpl/.wayland-session-uwqname" "$uw_wrap_home/.config/lightxdm/.wayland-session-uwqname"
uw_np_qname_rc=0; uw_np_qname="$(run_uw_wrap_cmd --no-packages --de uwqname 2>&1)" || uw_np_qname_rc=$?
rm -f "$uw_wrap_home/.config/lightxdm/.wayland-session-uwqname"
if [[ $uw_def_rc -ne 0 || $uw_gen_rc -ne 0 || $uw_quo_rc -ne 1 || "$uw_quo_out" != *"missing session entry: missing-quoted.desktop"* ||
  $uw_qcmd_rc -ne 1 || "$uw_qcmd_out" != *"Missing command: missing-compositor."* ||
  $uw_qname_rc -ne 1 || "$uw_qname_out" != *"Missing command: missing-wm."* || $uw_qjoin_rc -ne 0 ||
  $uw_qlong_rc -ne 1 || "$uw_qlong_out" != *"Missing command: missing-wm."* ||
  $uw_np_qname_rc -ne 1 || "$uw_np_qname" != *"Missing command: missing-wm."* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" default-generic-quoted(def=$uw_def_rc:$uw_def_out gen=$uw_gen_rc:$uw_gen_out quo=$uw_quo_rc:$uw_quo_out qcmd=$uw_qcmd_rc:$uw_qcmd_out qname=$uw_qname_rc:$uw_qname_out qlong=$uw_qlong_rc:$uw_qlong_out qjoin=$uw_qjoin_rc:$uw_qjoin_out np-qname=$uw_np_qname_rc:$uw_np_qname);"
fi

# Each option of uwsm start that takes a value keeps it from being read as the target: arguments, then the missing command.
# A variable as the target is the user's own choice, on one line or two; a missing program behind it cannot be named.
# shellcheck disable=SC2016  # the start script expands them
for uw_opt_case in '-g 60 -- bash|' '-g 60 -e -D Hyprland bash|' '-U run bash|' '-eD Name bash|' '-aetTFonC Note bash|' '-DSwayN bash|' \
  '-- "$session"|' '"${session}.desktop"|' $'-- \\\n  $session|' '-- `cat my-wm`|' \
  '-g 60 -- missing-wm|missing-wm' '-tFg -1 missing-wm|missing-wm' $'-- \\\n  missing-wm|missing-wm' \
  '-- bash>>log 2>&1|' '-- missing-wm>>"$log" 2>&1|missing-wm' '-D Hyprland>>"$HOME/a b" -- bash|' \
  '-D Hyprland >>log 2>&1 -- missing-wm;true|missing-wm' '-N $NAME -g "${NAME}$@" -- missing-wm>>log|missing-wm' \
  '-N ${NAME:-a|b} -- missing-wm>>log|missing-wm' '-N "${NAME:-"a;b"}" -- bash|' '-g $((1<2?60:30)) -- bash|' '-N `true;true` -- missing-wm>>log|missing-wm' \
  "-N \$'a\\'b;c' -- bash|" '-D $(cat</dev/null) -- missing-wm|missing-wm' '--name=<(true) -- bash|' \
  '>>"$(echo ")")" -- bash|' '-D @(Hyprland|Sway) -- bash|' '-g 60&>log bash|' '&>>"$(echo ")")" -- bash|' '-- İşYok|İşYok'; do
  printf '%s\n' '#!/bin/bash' "exec uwsm start ${uw_opt_case%|*}" >"$uw_wrap_dir/tmpl/.wayland-session-uwopt"
  uw_rc=0
  uw_opt_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwopt")" || uw_rc=$?
  uw_opt_want="${uw_opt_case##*|}"
  if [[ -z "$uw_opt_want" && $uw_rc -ne 0 ]] ||
    [[ -n "$uw_opt_want" && ( $uw_rc -ne 1 || "$uw_opt_out" != *"Missing command: $uw_opt_want."* ) ]]; then
    uw_wrap_ok=0
    uw_wrap_report+=" option-value(${uw_opt_case%|*}) rc=$uw_rc out=$uw_opt_out;"
  fi
done

# An operator ends the word before it without a blank, but not inside quotes. A redirect can also stand before the program.
# shellcheck disable=SC2016  # the start script expands them
for uw_opt_case in 'missing-wm>>"$HOME/log.$$" 2>&1|missing-wm' '"missing;wm"&>log|missing;wm' 'missing\;wm&|missing;wm' \
  '2>>log missing-wm|missing-wm' '2>>log|' '>>"$HOME/log-$(date "+%d %b %Y")" 2>&1|' \
  '>>"$HOME/log-$(date "+%d %B")" missing-wm|missing-wm' '>>"$(basename "a b $(pwd)")" missing-wm|missing-wm' ">>\$'a\\'b' missing-wm|missing-wm" \
  '</dev/null uwsm start &>> "${STATE:-${HOME}/state}/log" -- missing-wm|missing-wm'; do
  printf '%s\n' '#!/bin/bash' "exec ${uw_opt_case%|*}" >"$uw_wrap_dir/tmpl/.wayland-session-uwopt"
  uw_rc=0
  uw_opt_out="$(uw_csc "$uw_wrap_dir/tmpl/.wayland-session-uwopt")" || uw_rc=$?
  uw_opt_want="${uw_opt_case##*|}"
  if [[ $uw_rc -ne ${uw_opt_want:+1} || "$uw_opt_out" != *"${uw_opt_want:+Missing command: $uw_opt_want.}"* ]]; then
    uw_wrap_ok=0
    uw_wrap_report+=" operator(${uw_opt_case%|*}) rc=$uw_rc out=$uw_opt_out;"
  fi
done

# A targetless uwsm start and a target that starts uwsm again never reach a compositor. A target's name can hold any letter.
cat >"$uw_wrap_wl/targetless-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Targetless (uwsm)
Exec=uwsm start --
Type=Application
EOF
cat >"$uw_wrap_wl/loop-uwsm.desktop" <<'EOF'
[Desktop Entry]
Name=Loop (uwsm)
Exec=uwsm start -- loop-uwsm.desktop
Type=Application
EOF
for uw_name in İş Özel; do
  printf '%s\n' '[Desktop Entry]' "Name=$uw_name (uwsm)" "Exec=uwsm start -- $uw_name.desktop" >"$uw_wrap_wl/$uw_name-uwsm.desktop"
done
printf '%s\n' '[Desktop Entry]' 'Name=Own' 'Exec=bash' >"$uw_wrap_wl/Özel.desktop"
uw_rc=0
uw_ls_loop="$(run_uw_wrap_cmd --list-sessions 2>&1)" || uw_rc=$?
if [[ $uw_rc -ne 0 ||
  "$uw_ls_loop" != *"($uw_wrap_wl/İş-uwsm.desktop) — unavailable (missing session entry: İş.desktop)"* ||
  "$uw_ls_loop" != *"($uw_wrap_wl/Özel-uwsm.desktop) — ready"* ||
  "$uw_ls_loop" != *"($uw_wrap_wl/targetless-uwsm.desktop) — unavailable (uwsm start has no target)"* ||
  "$uw_ls_loop" != *"($uw_wrap_wl/loop-uwsm.desktop) — unavailable (uwsm start target loop-uwsm.desktop starts uwsm again: $uw_wrap_wl/loop-uwsm.desktop)"* ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" targetless-or-loop(rc=$uw_rc ls=$uw_ls_loop);"
fi
rm -f "$uw_wrap_wl/targetless-uwsm.desktop" "$uw_wrap_wl/loop-uwsm.desktop" "$uw_wrap_wl/"{İş-uwsm,Özel-uwsm,Özel}.desktop
# An entry reads the same in every locale, also with a path that is no valid UTF-8.
printf '[Desktop Entry]\nName=Own\nExec="/opt/caf\351/wm"\n' >"$uw_wrap_dir/latin1.desktop"
# shellcheck disable=SC2016  # expands in the child shell
uw_latin1="$(LC_ALL=C.UTF-8 bash -c 'source "$1/install.sh"; parse_desktop_session_entry "$2"; echo "$SESSION_ENTRY_EXEC_CMD$SESSION_ENTRY_ERROR"' \
  bash "$REPO_ROOT" "$uw_wrap_dir/latin1.desktop" 2>&1)" || :
if [[ "$uw_latin1" != $'/opt/caf\351/wm' ]]; then
  uw_wrap_ok=0
  uw_wrap_report+=" latin1($uw_latin1);"
fi

if [[ $uw_wrap_ok -eq 1 ]]; then
  pass "native uwsm start entries unwrap wrapped targets in readiness checks and omit the environment.d generator in templates"
else
  fail "native uwsm start unwrapping:$uw_wrap_report"
fi

# uwsm looks an entry up in the wayland-sessions folders of the XDG data folders alone and starts the first match, the
# user's own folder before the system ones. lightXDM has to judge the entry that uwsm starts, so an X11 entry of the same
# name never comes before a Wayland one. Which X11 folder comes first is not known to matter to uwsm: not checked here.
uwsm_order_case() (
  local dir="$TMP_DIR/uwsm_order" folder
  local _UWSM_WRAPPED_ENTRY="" _UWSM_WRAPPED_TRY_EXEC="" _UWSM_WRAPPED_CMD="" _UWSM_WRAPPED_EXEC_LINE=""
  local _UWSM_WRAPPED_MISSING_CMD="" _UWSM_WRAPPED_MISSING_REASON=""
  unset SESSION_ROOT
  WAYLAND_SESSIONS_DIR="$dir/wayland" USER_WAYLAND_SESSIONS_DIR="$dir/user-wayland"
  XSESSIONS_DIR="$dir/x11" USER_XSESSIONS_DIR="$dir/user-x11"
  for folder in wayland user-wayland x11 user-x11; do
    mkdir -p "$dir/$folder"
    printf '[Desktop Entry]\nType=Application\nName=Foo\nExec=true\n' >"$dir/$folder/foo.desktop"
  done
  for folder in user-wayland wayland; do
    unwrap_uwsm_start_exec "uwsm start foo.desktop" || echo "refused"
    [[ "$_UWSM_WRAPPED_ENTRY" == "$dir/$folder/foo.desktop" ]] || echo "want $folder, got $_UWSM_WRAPPED_ENTRY"
    rm -- "$dir/$folder/foo.desktop"
  done
)
uwsm_order_out="$(uwsm_order_case 2>&1)" || uwsm_order_out+=" (rc=$?)"
if [[ -z "$uwsm_order_out" ]]; then
  pass "uwsm start <name>.desktop takes the user's own Wayland entry, then the system one, before any X11 entry"
else
  fail "uwsm start <name>.desktop with the name in several folders: $uwsm_order_out"
fi

# Read-only ~/.config/lightxdm makes template creation fail non-zero without logging "Created"
if [[ $EUID -eq 0 ]]; then
  skip "install.sh --install-session and --init-template fail on unwritable template dir without logging Created (running as root)"
else
  reset_isess_fixture
  mkdir -p "$isess_home/.config/lightxdm"
  chmod 555 "$isess_home/.config/lightxdm"
  ro_tmpl_ok=1
  ro_tmpl_report=""
  for ro_cmd in \
    "--install-session $isess_wl/sway.desktop" \
    "--install-session $isess_xsess/openbox.desktop" \
    "--init-template --de plasma" \
    "--init-template --de xfce" \
    "--init-template --de dwm" \
    "--init-template --wayland --de sway"; do
    ro_rc=0
    read -r -a ro_args <<<"$ro_cmd"
    ro_out="$(run_isess_cmd "${ro_args[@]}" 2>&1)" || ro_rc=$?
    if [[ $ro_rc -eq 0 || "$ro_out" == *"Created "* || "$ro_out" == *"lightXDM install complete!"* ]]; then
      ro_tmpl_ok=0
      ro_tmpl_report+=" cmd($ro_cmd) rc=$ro_rc out=[$ro_out];"
    fi
  done
  chmod 755 "$isess_home/.config/lightxdm"
  if [[ -n "$(ls -A "$isess_home/.config/lightxdm")" || -e "$isess_home/.wayland-session" || -e "$isess_home/.xinitrc" ]]; then
    ro_tmpl_ok=0
    ro_tmpl_report+=" leftover-files;"
  fi
  if [[ $ro_tmpl_ok -eq 1 ]]; then
    pass "install.sh --install-session and --init-template exit non-zero without logging Created when template write fails"
  else
    fail "install.sh read-only template directory:$ro_tmpl_report"
  fi
fi

# A writer killed mid-template leaves neither a partial template nor a staging file, and a rerun creates it.
# The cp and cat stubs write one line into a file under ~/.config/lightxdm, then kill their parent shell.
iw_bin="$isess_dir/interrupted-writer-bin"
mkdir -p "$iw_bin"
cat >"$iw_bin/cp" <<'EOF'
#!/usr/bin/env bash
out="$(readlink -f -- "${!#}" 2>/dev/null)" || out=""
dir="$(readlink -f -- "$HOME/.config/lightxdm" 2>/dev/null)" || dir=""
if [[ "${ISESS_KILL:-0}" == 1 && $# -ge 2 && -n "$dir" && "$out" == "$dir"/* ]]; then
  IFS= read -r line <"${@: -2:1}"
  printf '%s\n' "$line" >"${!#}"
  kill -TERM "$PPID"
  exit 143
fi
PATH="${PATH#*:}" exec cp "$@"
EOF
cat >"$iw_bin/cat" <<'EOF'
#!/usr/bin/env bash
out="$(readlink -f -- "/proc/$$/fd/1" 2>/dev/null)" || out=""
dir="$(readlink -f -- "$HOME/.config/lightxdm" 2>/dev/null)" || dir=""
if [[ "${ISESS_KILL:-0}" == 1 && -n "$dir" && "$out" == "$dir"/* ]]; then
  src=-
  for arg in "$@"; do
    [[ "$arg" == -- ]] || src="$arg"
  done
  if [[ "$src" == - ]]; then
    IFS= read -r line
  else
    IFS= read -r line <"$src"
  fi
  printf '%s\n' "$line"
  kill -TERM "$PPID"
  exit 143
fi
PATH="${PATH#*:}" exec cat "$@"
EOF
chmod +x "$iw_bin/cp" "$iw_bin/cat"
iw_ok=1
iw_report=""
reset_isess_fixture
for iw_id in xfce dwm sway; do
  iw_args=(--init-template --de "$iw_id")
  iw_file="$isess_home/.config/lightxdm/.xinitrc-$iw_id"
  if [[ "$iw_id" == sway ]]; then
    iw_args=(--init-template --wayland --de sway)
    iw_file="$isess_home/.config/lightxdm/.wayland-session-sway"
  fi
  iw_cmd="${iw_args[*]}"
  iw_rc=0
  iw_out="$(ISESS_KILL=1 ISESS_PATH="$iw_bin:$isess_bin:/usr/bin:/bin" run_isess_cmd "${iw_args[@]}" 2>&1)" || iw_rc=$?
  iw_staged="$(find "$isess_home/.config/lightxdm" -maxdepth 1 -name '.lightxdm-template.*' 2>/dev/null)"
  if [[ $iw_rc -eq 0 || -e "$iw_file" || -L "$iw_file" || -n "$iw_staged" ]]; then
    iw_ok=0
    iw_report+=" killed($iw_cmd) rc=$iw_rc exists=$([[ -e "$iw_file" ]] && echo 1 || echo 0) staged=[$iw_staged] out=[$iw_out];"
    rm -f -- "$iw_file"
  fi
  iw_rc=0
  iw_out="$(ISESS_PATH="$iw_bin:$isess_bin:/usr/bin:/bin" run_isess_cmd "${iw_args[@]}" 2>&1)" || iw_rc=$?
  iw_mode="$(stat -c '%a' -- "$iw_file" 2>/dev/null || true)"
  iw_last="$(tail -n 1 -- "$iw_file" 2>/dev/null || true)"
  iw_complete=0
  case "$iw_id" in
    xfce) cmp -s -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$iw_file" && iw_complete=1 ;;
    dwm) [[ "$iw_last" == "exec dwm" ]] && iw_complete=1 ;;
    *) [[ "$iw_last" == "exec sway" ]] && iw_complete=1 ;;
  esac
  iw_staged="$(find "$isess_home/.config/lightxdm" -maxdepth 1 -name '.lightxdm-template.*' 2>/dev/null)"
  if [[ $iw_rc -ne 0 || "$iw_mode" != 755 || $iw_complete -ne 1 || -n "$iw_staged" ]]; then
    iw_ok=0
    iw_report+=" rerun($iw_cmd) rc=$iw_rc mode=$iw_mode last=[$iw_last] staged=[$iw_staged] out=[$iw_out];"
  fi
done
reset_isess_fixture
if [[ $iw_ok -eq 1 ]]; then
  pass "install.sh --init-template leaves no partial template or staging file when its writer is killed, and a rerun creates it"
else
  fail "install.sh --init-template interrupted writer:$iw_report"
fi

# write_user_template publishes with mv -n, so a template another writer created first stays as it was.
wut_dir="$TMP_DIR/write_user_template_test"
mkdir -p "$wut_dir/home"
printf 'old\n' >"$wut_dir/home/.xinitrc-old"
wut_rc=0
wut_out="$(HOME="$wut_dir/home" bash -c 'source "$1/install.sh" && write_user_template "$2" printf "new\n"' \
  _ "$REPO_ROOT" "$wut_dir/home/.xinitrc-old" 2>&1)" || wut_rc=$?
wut_new_rc=0
wut_new_out="$(HOME="$wut_dir/home" bash -c 'source "$1/install.sh" && write_user_template "$2" printf "new\n"' \
  _ "$REPO_ROOT" "$wut_dir/home/.xinitrc-new" 2>&1)" || wut_new_rc=$?
wut_staged="$(find "$wut_dir/home" -maxdepth 1 -name '.lightxdm-template.*')"
if [[ $wut_rc -ne 0 && "$(<"$wut_dir/home/.xinitrc-old")" == old && -z "$wut_staged" &&
  $wut_new_rc -eq 0 && "$(cat -- "$wut_dir/home/.xinitrc-new" 2>/dev/null)" == new &&
  "$(stat -c '%a' -- "$wut_dir/home/.xinitrc-new" 2>/dev/null)" == 755 ]]; then
  pass "write_user_template never replaces a template another writer published first"
else
  fail "write_user_template existing destination: rc=$wut_rc old=[$(cat -- "$wut_dir/home/.xinitrc-old")] staged=[$wut_staged] out=[$wut_out] new_rc=$wut_new_rc new_out=[$wut_new_out]"
fi

# ~/.lightxdm-state-home keeps mktemp's 0600 whatever the umask.
sth_ok=1
sth_report=""
for sth_umask in 022 077; do
  sth_home="$TMP_DIR/state_home_record_mode/$sth_umask/home"
  sth_root="$TMP_DIR/state_home_record_mode/$sth_umask/custom-state"
  mkdir -p "$sth_home"
  sth_rc=0
  sth_out="$(HOME="$sth_home" bash -c 'source "$1/install.sh" && umask "$2" && remember_state_home "$3"' \
    _ "$REPO_ROOT" "$sth_umask" "$sth_root/lightxdm" 2>&1)" || sth_rc=$?
  sth_mode="$(stat -c '%a' -- "$sth_home/.lightxdm-state-home" 2>/dev/null || true)"
  sth_content="$(cat -- "$sth_home/.lightxdm-state-home" 2>/dev/null || true)"
  if [[ $sth_rc -ne 0 || "$sth_mode" != 600 || "$sth_content" != "$sth_root" ]]; then
    sth_ok=0
    sth_report+=" umask=$sth_umask rc=$sth_rc mode=$sth_mode content=[$sth_content] out=[$sth_out];"
  fi
done
# shellcheck disable=SC2088 # the literal tilde is part of the row name
if [[ $sth_ok -eq 1 ]]; then
  pass "~/.lightxdm-state-home is written mode 0600 under umask 022 and 077"
else
  fail "~/.lightxdm-state-home mode:$sth_report"
fi

# --- install.sh --fix ---
fix_dir="$TMP_DIR/fix_test"
fix_home="$fix_dir/home"
fix_state="$fix_dir/state"
fix_etc="$fix_dir/etc"
fix_root="$fix_dir/root"
fix_bin="$fix_dir/bin"
fix_sudo_log="$fix_dir/sudo.log"
fix_getty_file="$fix_dir/getty_state"
fix_sddm_file="$fix_dir/sddm_enabled"
mkdir -p "$fix_home" "$fix_state" "$fix_etc/pam.d" "$fix_etc/lightxdm" "$fix_etc/systemd/system" \
  "$fix_etc/getty@tty1.service.d" "$fix_root/usr/lib/security" "$fix_root/usr/bin" "$fix_bin"

cp "$setup_shell_bin/"{id,pacman,startx,X,stat} "$fix_bin/"
touch "$fix_root/usr/lib/security/"{pam_gnome_keyring.so,pam_kwallet5.so,pam_unix.so}
cat >"$fix_root/usr/bin/gnome-session" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$fix_bin/i3" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$fix_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" ]]; then
  printf 'testuser:x:1000:1000:Test User:/tmp:%s\n' "${FAKE_SHELL:-/usr/bin/bash}"
  exit 0
fi
exit 2
EOF
cat >"$fix_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  list-unit-files)
    printf 'getty@tty1.service %s\n' "$(cat "${FIX_GETTY_FILE:?}")"
    if [[ "$(cat "${FIX_SDDM_FILE:?}")" == "1" ]]; then
      printf 'sddm.service enabled\n'
    else
      printf 'sddm.service disabled\n'
    fi
    exit 0
    ;;
  is-enabled)
    case "${2:-}" in
      getty@tty1.service)
        st="$(cat "${FIX_GETTY_FILE:?}")"
        printf '%s\n' "$st"
        [[ "$st" == "enabled" ]] && exit 0
        exit 1
        ;;
      sddm.service)
        if [[ "$(cat "${FIX_SDDM_FILE:?}")" == "1" ]]; then
          printf 'enabled\n'
          exit 0
        fi
        printf 'disabled\n'
        exit 1
        ;;
      *)
        printf 'disabled\n'
        exit 1
        ;;
    esac
    ;;
  is-active)
    exit 1
    ;;
  unmask)
    if [[ "${2:-}" == "getty@tty1.service" ]]; then
      printf '%s\n' "${FIX_UNMASK_RESULT:-enabled}" >"${FIX_GETTY_FILE:?}"
      exit 0
    fi
    exit 1
    ;;
  enable)
    if [[ "${2:-}" == "getty@tty1.service" ]]; then
      printf 'enabled\n' >"${FIX_GETTY_FILE:?}"
      exit 0
    fi
    exit 1
    ;;
  disable)
    if [[ "${2:-}" == "sddm.service" ]]; then
      printf '0\n' >"${FIX_SDDM_FILE:?}"
      exit 0
    fi
    exit 1
    ;;
esac
exit 1
EOF
cat >"$fix_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FIX_SUDO_LOG:?}"
case "${1:-}:${FIX_XAUTH_UPDATE:-}" in
  -v:replace) mv -T -- "$HOME/next-lock" "$HOME/.Xauthority-l" || exit 1 ;;
  -v:refresh) touch -- "$HOME/.Xauthority-l" || exit 1 ;;
  -v:release) rm -f -- "$HOME/.Xauthority-c" || exit 1 ;;
  -v:lock-home) chmod 555 -- "$HOME" || exit 1 ;;
  -v:mask-getty) printf 'masked\n' >"${FIX_GETTY_FILE:?}" ;;
esac
has_n=0
for a in "$@"; do
  [[ "$a" == "-n" ]] && has_n=1
done
if [[ "${FAKE_SUDO_FAIL_N:-0}" == "1" && $has_n -eq 1 ]]; then
  exit 1
fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    -p) shift 2 ;;
    --)
      shift
      break
      ;;
    -*) shift ;;
    *) break ;;
  esac
done
if [[ $# -eq 0 ]]; then
  exit 0
fi
"$@"
EOF
chmod +x "$fix_root/usr/bin/gnome-session" "$fix_bin/"{i3,getent,systemctl,sudo}

run_fix_cmd() {
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY ${FIX_SESSION:+"$FIX_SESSION"} \
    HOME="$fix_home" \
    USER="testuser" \
    XDG_STATE_HOME="$fix_state" \
    SESSION_ROOT="$fix_root" \
    LOGIN_FILE="$fix_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$fix_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$fix_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$fix_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="${FIX_DM_STATE_FILE:-$fix_etc/lightxdm/disabled-display-managers}" \
    DISPLAY_MANAGER_LINK="$fix_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$fix_etc/getty@tty1.service.d" \
    XAUTHORITY_FILE="${FIX_XAUTHORITY_FILE:-}" \
    FIX_SUDO_LOG="$fix_sudo_log" \
    FIX_GETTY_FILE="$fix_getty_file" \
    FIX_SDDM_FILE="$fix_sddm_file" \
    PATH="${FIX_PATH_PREFIX:+$FIX_PATH_PREFIX:}$fix_bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" "$@"
}

reset_fix_fixture() {
  local target_de="${1:-i3}"
  rm -rf "$fix_home" "$fix_state" "$fix_etc"
  mkdir -p "$fix_home" "$fix_state" "$fix_etc/pam.d" "$fix_etc/lightxdm" "$fix_etc/systemd/system" "$fix_etc/getty@tty1.service.d"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fix_etc/pam.d/login"
  printf 'enabled\n' >"$fix_getty_file"
  printf '0\n' >"$fix_sddm_file"
  : >"$fix_sudo_log"
  run_fix_cmd --de "$target_de" --no-packages --non-interactive >/dev/null 2>&1
  : >"$fix_sudo_log"
}

fix_ok=1
fix_report=""

# 1. Healthy system no-op (--dry-run and live) never calls sudo
reset_fix_fixture i3
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"Nothing to fix"* ]]; then
  fix_ok=0
  fix_report+=" healthy-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"Doctor: PASS"* ]]; then
  fix_ok=0
  fix_report+=" healthy-live rc=$fx_rc out=[$fx_out];"
fi

# An interrupted install can leave a healthy launcher and no automatic repair.
reset_fix_fixture i3
printf 'de=xfce\nupdate=0\nstarted=1700000000\n' >"$fix_state/lightxdm/install-pending"
fx_dry_rc=0 fx_live_rc=0
fx_dry_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_dry_rc=$?
fx_live_out="$(run_fix_cmd --fix 2>&1)" || fx_live_rc=$?
if [[ $fx_dry_rc -eq 1 && $fx_live_rc -eq 1 && ! -s "$fix_sudo_log" &&
  "$fx_dry_out" == *"Doctor: FAIL"* && "$fx_live_out" == *"Doctor: FAIL"* &&
  "$fx_dry_out" != *"Nothing to fix"* && -f "$fix_state/lightxdm/install-pending" ]]; then
  pass "fix preview reports the doctor's unfinished-install failure when it has no repair"
else
  fail "fix preview of unfinished install (rc=$fx_dry_rc/$fx_live_rc, dry=$fx_dry_out, live=$fx_live_out)"
fi
rm -f "$fix_state/lightxdm/install-pending"

# A launcher with the template's text that is only not executable: --fix gives the permission back in place, and --update
# takes it for the user's switch and has nothing to offer beside it.
for fx_mode_op in --fix --update; do
  reset_fix_fixture gnome
  fx_launcher="$fix_home/.wayland-session"
  chmod 644 "$fx_launcher"
  rm -f -- "$fix_state/lightxdm/installed-dotfiles"
  fx_inode="$(stat -c %i -- "$fx_launcher")"
  fx_dry_rc=0 fx_live_rc=0
  fx_dry_out="$(run_fix_cmd "$fx_mode_op" --dry-run 2>&1)" || fx_dry_rc=$?
  fx_dry_mode="$(stat -c %a -- "$fx_launcher")"
  fx_live_out="$(run_fix_cmd "$fx_mode_op" --non-interactive 2>&1)" || fx_live_rc=$?
  fx_want_mode=755 fx_want="Make executable: $fx_launcher"
  [[ "$fx_mode_op" == --fix ]] || fx_want_mode=644 fx_want="Dotfile: $fx_launcher (stays: your own edits; no newer template)"
  if [[ $fx_dry_rc -eq 0 && $fx_live_rc -eq 0 && "$fx_dry_mode" == 644 &&
    "$fx_dry_out" == *"$fx_want"* && "$fx_dry_out$fx_live_out" != *"Recovering lightXDM home session"* &&
    "$(stat -c '%i %a' -- "$fx_launcher")" == "$fx_inode $fx_want_mode" && ! -e "$fx_launcher.lightxdm-new" ]] &&
    cmp -s -- "$fx_launcher" "$REPO_ROOT/dotfiles/.wayland-session-gnome"; then
    pass "$fx_mode_op of an unchanged Wayland launcher without execute permission leaves it at $fx_want_mode"
  else
    fail "$fx_mode_op Wayland mode (rc=$fx_dry_rc/$fx_live_rc, dry=$fx_dry_out, live=$fx_live_out)"
  fi
done
# A second name of the same file keeps its mode: --fix writes a new launcher then.
reset_fix_fixture gnome
chmod 644 "$fix_home/.wayland-session"
ln "$fix_home/.wayland-session" "$fix_home/launcher-copy"
fx_live_rc=0
fx_live_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_live_rc=$?
if [[ $fx_live_rc -eq 0 && "$(stat -c '%h %a' -- "$fix_home/launcher-copy")" == "1 644" && -x "$fix_home/.wayland-session" ]] &&
  cmp -s -- "$fix_home/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-gnome"; then
  pass "--fix leaves the mode of a hard link to the Wayland launcher alone"
else
  fail "--fix of a hard-linked launcher (rc=$fx_live_rc, copy=$(stat -c '%h %a' -- "$fix_home/launcher-copy"), out=$fx_live_out)"
fi
rm -f -- "$fix_home/launcher-copy"
# A waiting copy beside the launcher goes with the repair, as in an update.
reset_fix_fixture gnome
chmod 644 "$fix_home/.wayland-session"
cp -- "$fix_home/.wayland-session" "$fix_home/.wayland-session.lightxdm-new"
fx_live_rc=0
fx_live_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_live_rc=$?
if [[ $fx_live_rc -eq 0 && -x "$fix_home/.wayland-session" && ! -e "$fix_home/.wayland-session.lightxdm-new" ]]; then
  pass "--fix of a launcher without execute permission removes the waiting copy beside it"
else
  fail "--fix of a launcher with a waiting copy (rc=$fx_live_rc, out=$fx_live_out)"
fi
rm -f -- "$fix_home/.wayland-session.lightxdm-new"
reset_fix_fixture i3

# 1b. A symlink to an executable directory at ~/.wayland-session shadows nothing (the login hooks need a
# regular file), so --fix starts no home recovery and leaves it in place
mkdir -m 755 "$fix_dir/wl-dir"
ln -s "$fix_dir/wl-dir" "$fix_home/.wayland-session"
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.wayland-session" ||
  "$fx_out" == *"Recovering lightXDM home session"* || "$fx_out" != *"Doctor: PASS"* ]]; then
  fix_ok=0
  fix_report+=" exec-dir-symlink-wl rc=$fx_rc out=[$fx_out];"
fi
rm -f "$fix_home/.wayland-session"
rmdir "$fix_dir/wl-dir"

# 2. Home-only broken/paused + zsh hook fixes without invoking sudo
reset_fix_fixture i3
rm -f "$fix_home/.xinitrc"
printf '#!/usr/bin/env bash\nexit 0\n' >"$fix_home/.wayland-session"
chmod 755 "$fix_home/.wayland-session"
mkdir -p "$fix_home/.config/lightxdm"
: >"$fix_home/.config/lightxdm/no-autostart"
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  "$fx_out" != *"Fix plan for de=i3"* ||
  "$fx_out" != *"Shell hook (zsh):"* ||
  "$fx_out" == *"Shell hook (zsh):"*$'\n'*"Shell hook (zsh):"* ||
  "$fx_out" == *"--shell-snippet"* ||
  ! -e "$fix_home/.config/lightxdm/no-autostart" ||
  -e "$fix_home/.xinitrc" || -e "$fix_home/.zprofile" ]]; then
  fix_ok=0
  fix_report+=" home-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  ! -f "$fix_home/.xinitrc" || -e "$fix_home/.wayland-session" ||
  ! -e "$fix_home/.wayland-session.lightxdm.bak" ||
  -e "$fix_home/.config/lightxdm/no-autostart" ||
  "$fx_out" != *"Doctor: PASS"* ]] ||
  ! grep -Fxq '# >>> lightXDM TTY1 auto-start >>>' "$fix_home/.zprofile"; then
  fix_ok=0
  fix_report+=" home-live rc=$fx_rc sudo=$(wc -l <"$fix_sudo_log") out=[$fx_out];"
fi

# 2a. A pause whose launcher passes its checks: --fix lifts it and rewrites no home file, neither an edited one nor a
# waiting update. Another home repair beside the pause touches only what it repairs.
fix_home_sums() { (cd "$fix_home" && find . -type f ! -name no-autostart -print0 | sort -z | xargs -0 sha256sum); }
for fx_case in pause pause-and-missing-helper; do
  reset_fix_fixture i3
  mkdir -p "$fix_home/.config/lightxdm"
  printf '# my own line\n' | tee -a "$fix_home/.xinitrc" "$fix_home/.bash_profile" >"$fix_home/.xinitrc.lightxdm-new"
  fx_sums="$(fix_home_sums)"
  [[ "$fx_case" == pause ]] || rm -- "$fix_home/.gpg-agent-gnome"
  : >"$fix_home/.config/lightxdm/no-autostart"
  printf '1700000000\n' >"$fix_state/lightxdm/startx-attempts"
  printf '%s\n' 'good 1700000100 0f7c0b3e-8a57-4d0e-9a55-0d6b3f2f0c11 -' 'start 1700000200 0f7c0b3e-8a57-4d0e-9a55-0d6b3f2f0c11 2' >"$fix_state/lightxdm/logins"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"Fix plan for de=i3"* ||
    "$fx_out" != *"Remove auto-start pause marker: $fix_home/.config/lightxdm/no-autostart"* ||
    "$fx_out" != *"Clear crash-loop attempt counter: $fix_state/lightxdm/startx-attempts"* ||
    "$fx_out" != *"Forget the starts after the last good login: $fix_state/lightxdm/logins"* ||
    "$fx_out" == *"$fix_home/.xinitrc"* || "$fx_out" == *"$fix_home/.bash_profile"* ||
    ! -e "$fix_home/.config/lightxdm/no-autostart" || ! -e "$fix_state/lightxdm/startx-attempts" ]]; then
    fix_ok=0
    fix_report+=" $fx_case-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$(fix_home_sums)" != "$fx_sums" ||
    -e "$fix_home/.config/lightxdm/no-autostart" || -e "$fix_state/lightxdm/startx-attempts" ||
    "$(<"$fix_state/lightxdm/logins")" != "good 1700000100 0f7c0b3e-8a57-4d0e-9a55-0d6b3f2f0c11 -" ||
    "$fx_out" != *"Removed auto-start pause marker"* || "$fx_out" != *"Doctor: PASS"* ]]; then
    fix_ok=0
    fix_report+=" $fx_case-live rc=$fx_rc sums=[$(diff <(printf '%s\n' "$fx_sums") <(fix_home_sums) || true)] out=[$fx_out];"
  fi
done

# --recover leaves a pause marker behind a linked ~/.config/lightxdm alone and says so.
reset_fix_fixture i3
mkdir -p "$fix_dir/linked-config"
: >"$fix_dir/linked-config/no-autostart"
rm -rf "$fix_home/.config/lightxdm"
ln -s "$fix_dir/linked-config" "$fix_home/.config/lightxdm"
fx_rc=0
fx_out="$(run_fix_cmd --recover 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || ! -e "$fix_dir/linked-config/no-autostart" ||
  "$fx_out" != *"Refusing to modify $fix_home/.config/lightxdm/no-autostart inside a symlinked config directory."* ]]; then
  fix_ok=0
  fix_report+=" recover-linked-config rc=$fx_rc out=[$fx_out];"
fi

# 2b. Zsh user with missing template and no hook previews hook once without manual --shell-snippet note
reset_fix_fixture i3
rm -f "$fix_home/.xinitrc" "$fix_home/.zprofile"
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  "$fx_out" != *"Fix plan for de=i3"* ||
  "$fx_out" != *"Dotfile: $fix_home/.xinitrc"* ||
  "$fx_out" != *"Shell hook (zsh):"* ||
  "$fx_out" == *"Shell hook (zsh):"*$'\n'*"Shell hook (zsh):"* ||
  "$fx_out" == *"--shell-snippet"* ||
  -e "$fix_home/.xinitrc" || -e "$fix_home/.zprofile" ]]; then
  fix_ok=0
  fix_report+=" zsh-missing-template-dry rc=$fx_rc out=[$fx_out];"
fi

# 3. System-only repair preserves valid user-edited ~/.xinitrc; failed --non-interactive sudo leaves $HOME & /etc untouched
reset_fix_fixture i3
printf '# custom user xinitrc line\n' >>"$fix_home/.xinitrc"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fix_etc/pam.d/login"
printf 'masked\n' >"$fix_getty_file"
printf '1\n' >"$fix_sddm_file"
fx_rc=0
fx_out="$(FAKE_SUDO_FAIL_N=1 FIX_UNMASK_RESULT=disabled run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || "$(cat "$fix_getty_file")" != "masked" || "$(cat "$fix_sddm_file")" != "1" ||
  -e "$fix_home/.xinitrc.lightxdm-edited" ]]; then
  fix_ok=0
  fix_report+=" sudo-n-fail rc=$fx_rc out=[$fx_out];"
fi
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(FIX_UNMASK_RESULT=disabled run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || ! -s "$fix_sudo_log" ||
  "$(cat "$fix_getty_file")" != "enabled" || "$(cat "$fix_sddm_file")" != "0" ||
  -e "$fix_home/.xinitrc.lightxdm-edited" ||
  "$fx_out" != *"Doctor: PASS"* ]] ||
  ! grep -Fxq '# custom user xinitrc line' "$fix_home/.xinitrc" ||
  ! grep -Fq 'pam_gnome_keyring.so' "$fix_etc/pam.d/login" ||
  ! grep -Fxq 'sddm.service' "$fix_etc/lightxdm/disabled-display-managers"; then
  fix_ok=0
  fix_report+=" sys-live rc=$fx_rc getty=$(cat "$fix_getty_file") sddm=$(cat "$fix_sddm_file") out=[$fx_out];"
fi

# The unit can be missing, missing under a mask, or masked during the sudo prompt.
for fx_getty in not-found masked enabled; do
  printf '%s\n' "$fx_getty" >"$fix_getty_file"
  printf '1\n' >"$fix_sddm_file"
  fx_rc=0
  if [[ "$fx_getty" == enabled ]]; then
    fx_getty_error="getty@tty1.service is masked"
    fx_out="$(FIX_XAUTH_UPDATE=mask-getty run_fix_cmd --fix 2>&1)" || fx_rc=$?
  else
    fx_getty_error="getty@tty1.service: not-found"
    fx_out="$(FIX_UNMASK_RESULT=not-found run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
  fi
  if [[ $fx_rc -ne 1 || "$fx_out" != *"$fx_getty_error"* || "$fx_out" == *"Doctor: "* ||
    "$(cat "$fix_sddm_file")" != 1 ]]; then
    fix_ok=0
    fix_report+=" [handover with getty $fx_getty then $fx_getty_error: rc=$fx_rc, output=$fx_out]"
  fi
done

# 3a. A home repair that fails after the sudo prompt ends --fix before the system repairs
if [[ $EUID -ne 0 ]]; then
  reset_fix_fixture i3
  rm -f "$fix_home/.gpg-agent-gnome"
  printf 'disabled\n' >"$fix_getty_file"
  fx_rc=0
  fx_out="$(FIX_XAUTH_UPDATE=lock-home run_fix_cmd --fix 2>&1)" || fx_rc=$?
  chmod 755 "$fix_home"
  if [[ $fx_rc -ne 1 || -e "$fix_home/.gpg-agent-gnome" || "$(cat "$fix_getty_file")" != disabled ||
    "$fx_out" != *"Restoring missing $fix_home/.gpg-agent-gnome"* || "$fx_out" == *"Doctor: "* ]]; then
    fix_ok=0
    fix_report+=" home-repair-fails rc=$fx_rc getty=$(cat "$fix_getty_file") out=[$fx_out];"
  fi
fi

# 3b. The dry-run plan names the getty and display-manager repairs, runs no sudo and changes nothing
reset_fix_fixture i3
printf 'masked\n' >"$fix_getty_file"
printf '1\n' >"$fix_sddm_file"
printf 'custom-dm.service\n' >"$fix_etc/lightxdm/disabled-display-managers"
fix_plan_bin="$fix_dir/plan_bin"
mkdir -p "$fix_plan_bin"
cat >"$fix_plan_bin/systemctl" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}:\${2:-}" == is-enabled:custom-dm.service ]]; then
  printf 'enabled\n'
  exit 0
fi
exec "$fix_bin/systemctl" "\$@"
EOF
chmod +x "$fix_plan_bin/systemctl"
fx_rc=0
fx_out="$(FIX_PATH_PREFIX="$fix_plan_bin" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  "$fx_out" != *$'\nSystemd: sudo systemctl unmask getty@tty1.service\nSystemd: ensure getty@tty1.service is enabled (sudo systemctl enable getty@tty1.service)\nDisplay manager: sddm.service\n'* ||
  "$fx_out" != *$'\nDisplay manager: custom-dm.service' ||
  "$(cat "$fix_getty_file")" != masked || "$(cat "$fix_sddm_file")" != 1 ||
  "$(cat "$fix_etc/lightxdm/disabled-display-managers")" != custom-dm.service ]]; then
  fix_ok=0
  fix_report+=" system-plan-dry rc=$fx_rc out=[$fx_out];"
fi

# 4. GNOME session-type PAM + file remediation alongside keyring restoration
reset_fix_fixture gnome
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fix_etc/pam.d/login"
rm -f "$fix_etc/lightxdm/gnome-session-type.conf"
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || ! -f "$fix_etc/lightxdm/gnome-session-type.conf" ||
  "$fx_out" != *"Doctor: PASS"* ]] ||
  ! grep -Fq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$fix_etc/pam.d/login" ||
  ! grep -Fq 'pam_gnome_keyring.so' "$fix_etc/pam.d/login"; then
  fix_ok=0
  fix_report+=" gnome-pam rc=$fx_rc out=[$fx_out];"
fi

# An intact GNOME block can still give logind the wrong session type.
reset_fix_fixture gnome
fx_login="$fix_etc/pam.d/login"
fx_conf="$fix_etc/lightxdm/gnome-session-type.conf"
printf '# Local session policy\nsession optional pam_umask.so umask=0027' >>"$fx_login"
cp "$fx_login" "$fix_dir/gnome-login"
for fx_case in other-user empty wrong shell-assignment overridden late-include late-systemd late-at-include; do
  cp "$REPO_ROOT/pam/gnome-session-type.conf" "$fx_conf"
  cp "$fix_dir/gnome-login" "$fix_dir/expected-login"
  cp "$fix_dir/expected-login" "$fx_login"
  fx_detail=XDG_SESSION_TYPE
  case "$fx_case" in
    other-user)
      sed -i 's/user != testuser/user != otheruser/' "$fx_login"
      fx_detail='configured for otheruser'
      ;;
    empty) : >"$fx_conf" ;;
    wrong) printf '# XDG_SESSION_TYPE DEFAULT=wayland\nXDG_SESSION_TYPE DEFAULT=x11\n' >"$fx_conf" ;;
    shell-assignment) printf 'XDG_SESSION_TYPE=wayland\n' >"$fx_conf" ;;
    overridden) printf 'XDG_SESSION_TYPE DEFAULT=wayland OVERRIDE=tty\n' >>"$fx_conf" ;;
    late-*)
      case "$fx_case" in
        late-include) fx_rule='session include system-local-login' ;;
        late-systemd) fx_rule='-session [success=ok default=ignore] /usr/lib/security/pam_systemd.so' ;;
        late-at-include) fx_rule='@include system-local-login' ;;
      esac
      sed -i "s|^session include system-local-login$|$fx_rule|" "$fix_dir/expected-login"
      sed -i -e '/^session include system-local-login$/d' -e "/^# lightXDM: GNOME/i $fx_rule" "$fx_login"
      fx_detail='session registration'
      ;;
  esac
  doc_rc=0
  doc_out="$(run_fix_cmd --doctor 2>&1)" || doc_rc=$?
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
  if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM GNOME session type: FAIL ("*"$fx_detail"* ||
    $fx_rc -ne 0 || "$fx_out" != *"Doctor: PASS"* ]] ||
    ! cmp -s "$fx_conf" "$REPO_ROOT/pam/gnome-session-type.conf" ||
    ! cmp -s "$fx_login" "$fix_dir/expected-login"; then
    fix_ok=0
    fix_report+=" gnome-$fx_case doctor=[$doc_out] fix=[$fx_out];"
  fi
done

# A preceding local module and a later Wayland assignment still give logind the requested type.
sed '/^# lightXDM: GNOME/i session optional pam_umask.so # pam_systemd.so' "$fix_dir/gnome-login" >"$fx_login"
printf 'XDG_SESSION_TYPE DEFAULT=tty\n\tXDG_SESSION_TYPE OVERRIDE="wayland"  # TTY1\n' >"$fx_conf"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"Nothing to fix"* ]]; then
  fix_ok=0
  fix_report+=" gnome-healthy-order-and-override rc=$fx_rc out=[$fx_out];"
fi

# 5. Unreadable PAM dry-run reports PAM probe cleanly without sudo; symlink/edited-block/bad flags reject safely
if [[ $EUID -ne 0 ]]; then
  reset_fix_fixture i3
  chmod 000 "$fix_etc/pam.d/login"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  chmod 644 "$fix_etc/pam.d/login"
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"PAM probe: unknown (needs root"* ]]; then
    fix_ok=0
    fix_report+=" unreadable-pam-dry rc=$fx_rc out=[$fx_out];"
  fi

  # Unsearchable DM_STATE_FILE parent dir still triggers dry-run probe notice and live sudo probing/disabling
  reset_fix_fixture i3
  mkdir -p "$fix_etc/dm_priv"
  printf 'custom-dm.service\n' >"$fix_etc/dm_priv/disabled-display-managers"
  chmod 000 "$fix_etc/dm_priv"
  fx_rc=0
  fx_out="$(FIX_DM_STATE_FILE="$fix_etc/dm_priv/disabled-display-managers" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  chmod 755 "$fix_etc/dm_priv"
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" == *"Nothing to fix"* ||
    "$fx_out" != *"Display-manager state: unknown (needs root — sudo required during live --fix to inspect $fix_etc/dm_priv/disabled-display-managers)"* ]]; then
    fix_ok=0
    fix_report+=" unreadable-dm-dir-dry rc=$fx_rc out=[$fx_out];"
  fi

  fix_priv_bin="$fix_dir/priv_bin"
  rm -rf "$fix_priv_bin"
  mkdir -p "$fix_priv_bin"
  printf 'enabled\n' >"$fix_etc/custom_dm_enabled"
  cat >"$fix_priv_bin/systemctl" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "is-enabled" && "\${2:-}" == "custom-dm.service" ]]; then
  if [[ -e "$fix_etc/custom_dm_enabled" ]]; then
    printf 'enabled\n'
    exit 0
  fi
  printf 'disabled\n'
  exit 1
elif [[ "\${1:-}" == "disable" && "\${2:-}" == "custom-dm.service" ]]; then
  rm -f "$fix_etc/custom_dm_enabled"
  exit 0
fi
exec "$fix_bin/systemctl" "\$@"
EOF
  cat >"$fix_priv_bin/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$fix_sudo_log"
if [[ "\${1:-}" == "-n" ]]; then
  shift
fi
if [[ "\${1:-}" == "-v" ]]; then
  chmod 755 "$fix_etc/dm_priv"
  exit 0
fi
exec "\$@"
EOF
  chmod +x "$fix_priv_bin/systemctl" "$fix_priv_bin/sudo"
  : >"$fix_sudo_log"
  chmod 000 "$fix_etc/dm_priv"
  fx_rc=0
  fx_out="$(FIX_DM_STATE_FILE="$fix_etc/dm_priv/disabled-display-managers" FIX_PATH_PREFIX="$fix_priv_bin" \
    run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
  chmod 755 "$fix_etc/dm_priv"
  rm -rf "$fix_priv_bin"
  if [[ $fx_rc -ne 0 || -e "$fix_etc/custom_dm_enabled" || "$fx_out" != *"Doctor: PASS"* ]] ||
    ! grep -Fq -- "cat -- $fix_etc/dm_priv/disabled-display-managers" "$fix_sudo_log"; then
    fix_ok=0
    fix_report+=" unreadable-dm-dir-live rc=$fx_rc out=[$fx_out];"
  fi

  # Hidden directory DM_STATE_FILE behind 000 dm_priv aborts post-sudo probe before mutating home dotfiles.
  reset_fix_fixture i3
  mkdir -p "$fix_etc/dm_priv/disabled-display-managers" "$fix_priv_bin"
  cat >"$fix_priv_bin/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$fix_sudo_log"
if [[ "\${1:-}" == "-n" ]]; then
  shift
fi
if [[ "\${1:-}" == "-v" ]]; then
  chmod 755 "$fix_etc/dm_priv"
  exit 0
fi
exec "\$@"
EOF
  chmod +x "$fix_priv_bin/sudo"
  printf '# corrupted\n' >"$fix_home/.bash_profile"
  : >"$fix_sudo_log"
  chmod 000 "$fix_etc/dm_priv"
  fx_rc=0
  fx_out="$(FIX_DM_STATE_FILE="$fix_etc/dm_priv/disabled-display-managers" FIX_PATH_PREFIX="$fix_priv_bin" \
    run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
  chmod 755 "$fix_etc/dm_priv"
  rm -rf "$fix_priv_bin"
  if [[ $fx_rc -eq 0 || "$(cat "$fix_home/.bash_profile")" != "# corrupted" ||
    "$fx_out" != *"exists and is not a regular file"* ]]; then
    fix_ok=0
    fix_report+=" hidden-dm-isdir rc=$fx_rc out=[$fx_out];"
  fi
fi

# Non-directory parent and directory-typed DM_STATE_FILE reject early in --fix --dry-run and live --fix without sudo or home mutations.
reset_fix_fixture i3
printf 'not-a-dir\n' >"$fix_etc/dm_nondir"
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(FIX_DM_STATE_FILE="$fix_etc/dm_nondir/disabled-display-managers" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"exists and is not a directory"* ]]; then
  fix_ok=0
  fix_report+=" dm-parent-nondir-dry rc=$fx_rc out=[$fx_out];"
fi

mkdir -p "$fix_etc/dm_isdir/disabled-display-managers"
printf '# corrupted\n' >"$fix_home/.bash_profile"
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(FIX_DM_STATE_FILE="$fix_etc/dm_isdir/disabled-display-managers" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"exists and is not a regular file"* ]]; then
  fix_ok=0
  fix_report+=" dm-state-isdir-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(FIX_DM_STATE_FILE="$fix_etc/dm_isdir/disabled-display-managers" run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$(cat "$fix_home/.bash_profile")" != "# corrupted" ||
  "$fx_out" != *"exists and is not a regular file"* ]]; then
  fix_ok=0
  fix_report+=" dm-state-isdir-live rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture i3
ln -s "$fix_dir/outside" "$fix_home/.zprofile"
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -e "$fix_dir/outside" || "$fx_out" != *"Refusing symlinked"* ]]; then
  fix_ok=0
  fix_report+=" sym-zprofile rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture gnome
printf '#%%PAM-1.0\n# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)\n# edited line\nsession include system-local-login\n' >"$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"Edited lightXDM GNOME block"* ]]; then
  fix_ok=0
  fix_report+=" edited-gnome-block rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture i3
for bad_fx in \
  "--fix --recover" \
  "--fix --update" \
  "--fix --doctor" \
  "--fix --status" \
  "--fix --pam-only --de i3" \
  "--fix --setup-shell zsh" \
  "--fix --install-session $fix_dir/none.desktop" \
  "--fix --no-keyring" \
  "--fix --autologin" \
  "--fix --de"; do
  fx_rc=0
  read -r -a fx_bad_args <<<"$bad_fx"
  run_fix_cmd "${fx_bad_args[@]}" >/dev/null 2>&1 || fx_rc=$?
  if [[ $fx_rc -ne 1 ]]; then
    fix_ok=0
    fix_report+=" bad($bad_fx) rc=$fx_rc;"
  fi
done
if [[ -s "$fix_sudo_log" ]]; then
  fix_ok=0
  fix_report+=" bad-touched-sudo;"
fi

# 6. Built-in desktops with mismatched pam-keyring or partial foreign PAM lines preview and apply their canonical backend
mkdir -p "$fix_root/usr/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$fix_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$fix_root/usr/bin/startplasma-wayland"
printf '#!/usr/bin/env bash\nexit 0\n' >"$fix_bin/startxfce4"
chmod +x "$fix_root/usr/lib/plasma-dbus-run-session-if-needed" "$fix_root/usr/bin/startplasma-wayland" "$fix_bin/startxfce4"

# 6a. plasma with mismatched pam-keyring=gnome and stock login previews and applies kwallet
reset_fix_fixture plasma
printf 'gnome\n' >"$fix_etc/lightxdm/pam-keyring"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  "$fx_out" != *"pam_kwallet5.so"* ||
  "$fx_out" != *"record: $fix_etc/lightxdm/pam-keyring (kwallet)"* ||
  "$fx_out" == *"pam_gnome_keyring.so"* ||
  "$fx_out" == *"pam-keyring (gnome)"* ]]; then
  fix_ok=0
  fix_report+=" plasma-mismatch-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"Doctor: PASS"* ||
  "$(cat "$fix_etc/lightxdm/pam-keyring" 2>/dev/null)" != "kwallet" ]] ||
  ! grep -Fq 'pam_kwallet5.so' "$fix_etc/pam.d/login"; then
  fix_ok=0
  fix_report+=" plasma-mismatch-live rc=$fx_rc kr=$(cat "$fix_etc/lightxdm/pam-keyring" 2>/dev/null) out=[$fx_out];"
fi

# 6b. plasma with mismatched pam-keyring=gnome and existing kwallet lines still updates pam-keyring to kwallet
printf 'gnome\n' >"$fix_etc/lightxdm/pam-keyring"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"record: $fix_etc/lightxdm/pam-keyring (kwallet)"* ]]; then
  fix_ok=0
  fix_report+=" plasma-mismatch-record-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"Doctor: PASS"* ||
  "$(cat "$fix_etc/lightxdm/pam-keyring" 2>/dev/null)" != "kwallet" ]]; then
  fix_ok=0
  fix_report+=" plasma-mismatch-record-live rc=$fx_rc out=[$fx_out];"
fi

# 6c. plasma with only partial foreign pam_gnome_keyring.so (no pam-keyring, no kwallet) is a --fix no-op; adding partial kwallet repairs kwallet (never gnome)
reset_fix_fixture plasma
rm -f "$fix_etc/lightxdm/pam-keyring"
printf '#%%PAM-1.0\nauth include system-local-login\n%s\nsession include system-local-login\n' "$PAM_GNOME_KEYRING_AUTH" >"$fix_etc/pam.d/login"
printf '%s\n' 'session optional pam_exec.so /bin/check pam_kwallet5.so' >>"$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"Nothing to fix"* ]]; then
  fix_ok=0
  fix_report+=" plasma-foreign-only-dry rc=$fx_rc out=[$fx_out];"
fi
printf '%s\n' "$PAM_KWALLET_AUTH" >>"$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"pam_kwallet5.so"* ||
  "$fx_out" != *"record: $fix_etc/lightxdm/pam-keyring (kwallet)"* ||
  "$fx_out" == *"pam-keyring (gnome)"* ||
  "$fx_out" == *"pam_gnome_keyring.so auto_start"* ]]; then
  fix_ok=0
  fix_report+=" plasma-both-partial-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"Doctor: PASS"* ||
  "$(cat "$fix_etc/lightxdm/pam-keyring" 2>/dev/null)" != "kwallet" ]] ||
  ! grep -Fq "$PAM_KWALLET_SESSION" "$fix_etc/pam.d/login"; then
  fix_ok=0
  fix_report+=" plasma-both-partial-live rc=$fx_rc out=[$fx_out];"
fi

# 6d. xfce with mismatched pam-keyring=kwallet previews and applies gnome
reset_fix_fixture xfce
printf 'kwallet\n' >"$fix_etc/lightxdm/pam-keyring"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"pam_gnome_keyring.so"* ||
  "$fx_out" != *"record: $fix_etc/lightxdm/pam-keyring (gnome)"* ||
  "$fx_out" == *"pam_kwallet5.so"* ]]; then
  fix_ok=0
  fix_report+=" xfce-mismatch-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" != *"Doctor: PASS"* ||
  "$(cat "$fix_etc/lightxdm/pam-keyring" 2>/dev/null)" != "gnome" ]] ||
  ! grep -Fq 'pam_gnome_keyring.so' "$fix_etc/pam.d/login"; then
  fix_ok=0
  fix_report+=" xfce-mismatch-live rc=$fx_rc out=[$fx_out];"
fi

# 6e. xfce carrying a GNOME session-type block for the current user previews and removes the block and file
reset_fix_fixture xfce
run_fix_cmd --pam-only --de gnome --non-interactive >/dev/null 2>&1
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  "$fx_out" != *"Fix plan for de=xfce"* ||
  "$fx_out" != *"remove the lightXDM GNOME block"* ||
  "$fx_out" != *"remove $fix_etc/lightxdm/gnome-session-type.conf"* ||
  ! -f "$fix_etc/lightxdm/gnome-session-type.conf" ]] ||
  ! grep -Fq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$fix_etc/pam.d/login"; then
  fix_ok=0
  fix_report+=" xfce-stale-gnome-pam-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || ! -s "$fix_sudo_log" ||
  -e "$fix_etc/lightxdm/gnome-session-type.conf" ||
  "$fx_out" != *"Doctor: PASS"* ]] ||
  grep -Fq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$fix_etc/pam.d/login" ||
  ! grep -Fq 'pam_gnome_keyring.so' "$fix_etc/pam.d/login"; then
  fix_ok=0
  fix_report+=" xfce-stale-gnome-pam-live rc=$fx_rc out=[$fx_out];"
fi

# Verify the explicit repair target both after restoring its launcher and when it is already healthy.
reset_fix_fixture xfce
for fx_step in "Home recovery complete for plasma" "Nothing to fix for plasma"; do
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --de plasma 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || "$fx_out" != *"$fx_step"* ||
    "$fx_out" != *"Session launcher: ok ($fix_home/.wayland-session, Wayland for de=plasma)"* ]] ||
    ! cmp -s "$fix_home/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-plasma" ||
    ! grep -Fxq 'de=xfce' "$fix_state/lightxdm/install-choices"; then
    fix_ok=0
    fix_report+=" explicit-target ($fx_step) rc=$fx_rc out=[$fx_out];"
  fi
done

# 7. Valid regular-file LOGIN_FILE symlinks and searchable symlinked /etc/pam.d dirs work in --fix --dry-run and live --fix; broken/non-regular symlinks fail cleanly
reset_fix_fixture gnome
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fix_etc/real_login"
rm -f "$fix_etc/pam.d/login"
ln -s "$fix_etc/real_login" "$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"Fix plan for de=gnome"* ||
  "$fx_out" != *"pam_gnome_keyring.so"* || "$fx_out" == *"ignores symlinks"* ]]; then
  fix_ok=0
  fix_report+=" sym-login-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || ! -L "$fix_etc/pam.d/login" || "$fx_out" != *"Doctor: PASS"* ]] ||
  ! grep -Fq 'pam_gnome_keyring.so' "$fix_etc/real_login" ||
  ! grep -Fq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$fix_etc/real_login"; then
  fix_ok=0
  fix_report+=" sym-login-live rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture i3
mv "$fix_etc/pam.d" "$fix_etc/real_pamd"
ln -s "$fix_etc/real_pamd" "$fix_etc/pam.d"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fix_etc/real_pamd/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || ! -L "$fix_etc/pam.d" || "$fx_out" != *"Doctor: PASS"* ]] ||
  ! grep -Fq 'pam_gnome_keyring.so' "$fix_etc/real_pamd/login"; then
  fix_ok=0
  fix_report+=" sym-pamd-live rc=$fx_rc out=[$fx_out];"
fi

if [[ $EUID -ne 0 ]]; then
  reset_fix_fixture i3
  mkdir -p "$fix_etc/priv_pamd"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fix_etc/priv_pamd/login"
  rm -f "$fix_etc/pam.d/login"
  ln -s "$fix_etc/priv_pamd/login" "$fix_etc/pam.d/login"
  chmod 000 "$fix_etc/priv_pamd"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  chmod 755 "$fix_etc/priv_pamd"
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"PAM probe: unknown (needs root"* ||
    "$fx_out" == *"is missing"* || "$fx_out" == *"Permission denied"* ]]; then
    fix_ok=0
    fix_report+=" sym-priv-dir-dry rc=$fx_rc out=[$fx_out];"
  fi

  fix_sym_priv_bin="$fix_dir/sym_priv_bin"
  rm -rf "$fix_sym_priv_bin"
  mkdir -p "$fix_sym_priv_bin"
  cat >"$fix_sym_priv_bin/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$fix_sudo_log"
if [[ "\${1:-}" == "-n" ]]; then
  shift
fi
if [[ "\${1:-}" == "-v" ]]; then
  exit 0
fi
chmod 755 "$fix_etc/priv_pamd"
"\$@"
rc=\$?
chmod 000 "$fix_etc/priv_pamd"
exit "\$rc"
EOF
  chmod +x "$fix_sym_priv_bin/sudo"
  : >"$fix_sudo_log"
  chmod 000 "$fix_etc/priv_pamd"
  fx_rc=0
  fx_out="$(FIX_PATH_PREFIX="$fix_sym_priv_bin" run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
  chmod 755 "$fix_etc/priv_pamd"
  rm -rf "$fix_sym_priv_bin"
  if [[ $fx_rc -ne 0 || "$fx_out" != *"Doctor: PASS"* ]] ||
    ! grep -Fq 'pam_gnome_keyring.so' "$fix_etc/priv_pamd/login"; then
    fix_ok=0
    fix_report+=" sym-priv-dir-live rc=$fx_rc out=[$fx_out];"
  fi
fi

reset_fix_fixture i3
rm -f "$fix_etc/pam.d/login"
ln -s "$fix_etc/missing_login_target" "$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"broken symlink"* ]]; then
  fix_ok=0
  fix_report+=" sym-broken-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || "$fx_out" != *"broken symlink"* ]]; then
  fix_ok=0
  fix_report+=" sym-broken-live rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture i3
rm -f "$fix_etc/pam.d/login"
mkdir -p "$fix_etc/login_dir_target"
ln -s "$fix_etc/login_dir_target" "$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"not a regular file"* ]]; then
  fix_ok=0
  fix_report+=" sym-dir-target-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || "$fx_out" != *"not a regular file"* ]]; then
  fix_ok=0
  fix_report+=" sym-dir-target-live rc=$fx_rc out=[$fx_out];"
fi

# A missing login file points at its owner, util-linux (pambase ships only the system-* files).
reset_fix_fixture i3
rm -f "$fix_etc/pam.d/login"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || -e "$fix_etc/pam.d/login" ||
  "$fx_out" != *"ERROR: $fix_etc/pam.d/login is missing; lightXDM will not create it. Reinstall util-linux (sudo pacman -S util-linux) or restore $fix_etc/pam.d/login.lightxdm.bak."* ||
  "$fx_out" == *"pambase"* ]]; then
  fix_ok=0
  fix_report+=" login-missing-dry rc=$fx_rc out=[$fx_out];"
fi

# An ambiguous Bash profile also needs inspection before --fix can restore home dotfiles.
reset_fix_fixture i3
printf '%s\n' 'eval "exec startx"' >"$fix_home/.bash_profile"
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/bash run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"ambiguous TTY1 trigger"* ||
  "$(cat "$fix_home/.bash_profile")" != 'eval "exec startx"' ]]; then
  fix_ok=0
  fix_report+=" bash-ambiguous-fix rc=$fx_rc out=[$fx_out];"
fi

# 8. Outdated managed zsh hook refreshes cleanly via --fix without sudo; malformed/symlinked/outside-home hooks fail before sudo
reset_fix_fixture i3
cat >"$fix_home/.zprofile" <<'EOF'
# user zprofile before
# >>> lightXDM TTY1 auto-start >>>
exec startx
# <<< lightXDM TTY1 auto-start <<<
# user zprofile after
EOF
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"would update managed block in $fix_home/.zprofile"* ]]; then
  fix_ok=0
  fix_report+=" zsh-stale-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"Doctor: PASS"* || "$fx_out" == *"warning(s)"* || "$fx_out" == *"WARN"* ]] ||
  ! grep -Fxq '# user zprofile before' "$fix_home/.zprofile" ||
  ! grep -Fxq '# user zprofile after' "$fix_home/.zprofile" ||
  ! grep -Fq 'startx-attempts' "$fix_home/.zprofile" ||
  ! grep -Fq 'session-journal' "$fix_home/.zprofile"; then
  fix_ok=0
  fix_report+=" zsh-stale-live rc=$fx_rc sudo=$(wc -l <"$fix_sudo_log") out=[$fx_out];"
fi

cat >"$fix_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
exec startx
EOF
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"incomplete lightXDM hook markers"* ]]; then
  fix_ok=0
  fix_report+=" zsh-malformed-fix rc=$fx_rc out=[$fx_out];"
fi

rm -f "$fix_home/.zprofile"
printf 'echo hello\n' >"$fix_dir/sym_zprofile_fix"
ln -s "$fix_dir/sym_zprofile_fix" "$fix_home/.zprofile"
fx_rc=0
fx_out="$(FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"Refusing symlinked shell configuration file"* ]]; then
  fix_ok=0
  fix_report+=" zsh-symlink-fix rc=$fx_rc out=[$fx_out];"
fi

# A start block behind a link, or in a linked folder, is the user's own: --status and --doctor accept it, and --fix does its other
# repairs. A linked file that starts nothing stops --fix, and both ways that every command names work as typed. Nothing is ever
# written through the link.
for fx_link_row in "zsh|.zprofile|.zprofile" "zsh|zdot|zdot/.zprofile" \
  "fish|.config/fish/config.fish|.config/fish/config.fish" "fish|.config/fish|.config/fish/config.fish"; do
  IFS='|' read -r fx_shell fx_linked fx_rel <<<"$fx_link_row"
  reset_fix_fixture i3
  fx_real="$fix_home/dots/${fx_rel##*/}" fx_target="$fix_home/dots" fx_zdotdir=""
  [[ "$fx_linked" != "$fx_rel" ]] || fx_target="$fx_real"
  [[ "$fx_linked" != zdot ]] || fx_zdotdir="$fix_home/zdot"
  mkdir -p "$fix_home/dots" "$(dirname "$fix_home/$fx_linked")"
  ln -s "$fx_target" "$fix_home/$fx_linked"
  fx_link_run() {
    ZDOTDIR="$fx_zdotdir" FAKE_SHELL="/usr/bin/$fx_shell" run_fix_cmd "$@" 2>&1
  }
  fx_link_says="behind a link that lightXDM does not change)"
  bash "$REPO_ROOT/install.sh" --shell-snippet "$fx_shell" >"$fx_real"
  cp -- "$fx_real" "$fix_dir/link-before"
  rm -f "$fix_home/.gpg-agent-gnome"
  fx_got=""
  fx_out="$(fx_link_run --status)" || fx_got+=" status-rc"
  [[ "$fx_out" == *"Login shell: /usr/bin/$fx_shell — custom (~/$fx_rel, $fx_link_says"* ]] || fx_got+=" status=[$fx_out]"
  fx_out="$(fx_link_run --fix --dry-run)" || fx_got+=" fix-dry-rc"
  [[ "$fx_out" == *"Dotfile: $fix_home/.gpg-agent-gnome"* && "$fx_out" != *"Shell hook"* ]] || fx_got+=" fix-dry=[$fx_out]"
  fx_out="$(fx_link_run --fix)" || fx_got+=" fix-rc"
  [[ -f "$fix_home/.gpg-agent-gnome" && "$fx_out" == *"Doctor: PASS"* &&
    "$fx_out" == *"Login shell auto-start: ok (/usr/bin/$fx_shell via ~/$fx_rel, $fx_link_says"* ]] || fx_got+=" fix=[$fx_out]"
  fx_out="$(fx_link_run --update --non-interactive)" || fx_got+=" update-rc=[$fx_out]"
  [[ -L "$fix_home/$fx_linked" ]] && cmp -s -- "$fx_real" "$fix_dir/link-before" || fx_got+=" written=[$fx_out]"

  printf 'echo hello\n' >"$fx_real"
  fx_way="remove any TTY1 start block of your own from the file behind the link, then add the output of '$CMD_INSTALL --shell-snippet $fx_shell' there (or replace the link with a real file or folder and run '$CMD_INSTALL --setup-shell $fx_shell')"
  : >"$fix_sudo_log"
  for fx_args in "--doctor" "--fix --dry-run" "--fix" "--recover --dry-run" "--de i3 --no-packages --non-interactive"; do
    read -ra fx_argv <<<"$fx_args"
    fx_rc=0
    fx_out="$(fx_link_run "${fx_argv[@]}")" || fx_rc=$?
    fx_want=0
    [[ "$fx_args" != --@(doctor|fix)* ]] || fx_want=1
    [[ $fx_rc -eq $fx_want && "$fx_out" == *"$fx_way"* ]] || fx_got+=" [$fx_args rc=$fx_rc: $fx_out]"
    [[ "$fx_args" != --fix* || ( "$fx_out" == *"Refusing symlinked "*"then re-run --fix."* && ! -s "$fix_sudo_log" ) ]] ||
      fx_got+=" [$fx_args names no refusal: $fx_out]"
  done
  [[ "$(cat "$fx_real")" == "echo hello" ]] || fx_got+=" [written through the link]"
  bash "$REPO_ROOT/install.sh" --shell-snippet "$fx_shell" >>"$fx_real"
  fx_out="$(fx_link_run --doctor)" || fx_got+=" [snippet behind the link: $fx_out]"
  printf 'echo hello\n' >"$fx_real"
  rm -- "$fix_home/$fx_linked"
  cp -R -- "$fx_target" "$fix_home/$fx_linked"
  fx_link_run --setup-shell "$fx_shell" >/dev/null || fx_got+=" setup-shell-rc"
  fx_out="$(fx_link_run --doctor)" || fx_got+=" [real file: $fx_out]"
  if [[ -n "$fx_got" ]]; then
    fix_ok=0
    fix_report+=" linked $fx_link_row:$fx_got;"
  fi
done

# --fix leaves a linked ~/.bash_profile that starts the desktop, and puts its own file in place of one that starts nothing or
# only a desktop of the other kind.
for fx_line in "" 'exec startx' 'echo hello' 'exec ~/.wayland-session'; do
  reset_fix_fixture i3
  mv -- "$fix_home/.bash_profile" "$fix_home/linked-profile"
  [[ -z "$fx_line" ]] || printf '%s\n' "$fx_line" >"$fix_home/linked-profile"
  ln -s linked-profile "$fix_home/.bash_profile"
  fx_plan="$(FAKE_SHELL=/usr/bin/bash run_fix_cmd --fix --dry-run 2>&1)" || fx_plan="failed: $fx_plan"
  fx_rc=0 fx_got=replaced
  fx_out="$(FAKE_SHELL=/usr/bin/bash run_fix_cmd --fix 2>&1)" || fx_rc=$?
  [[ ! -L "$fix_home/.bash_profile" || "$fx_plan$fx_out" == *"Recovering lightXDM home session"* ]] || fx_got=kept
  [[ "$fx_got" == kept || ( "$fx_plan" == *"Recovering lightXDM home session"* && -L "$fix_home/.bash_profile.lightxdm-edited" ) ]] || fx_got="lost [$fx_plan]"
  case "$fx_line" in "" | *startx) fx_want=kept ;; *) fx_want=replaced ;; esac
  if [[ $fx_rc -ne 0 || "$fx_got" != "$fx_want" ]]; then
    fix_ok=0
    fix_report+=" linked-bash[$fx_line] $fx_got rc=$fx_rc out=[$fx_out];"
  fi
done

reset_fix_fixture i3
fx_rc=0
fx_out="$(ZDOTDIR=/tmp/outside_home_zdotdir FAKE_SHELL=/usr/bin/zsh run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"outside HOME"* ]]; then
  fix_ok=0
  fix_report+=" zsh-outside-home-fix rc=$fx_rc out=[$fx_out];"
fi

# Remove each GPG file separately. A valid edited launcher and the other GPG file must survive --fix.
for fx_gpg_de in i3 plasma; do
  if (
    export XDG_CONFIG_HOME="$fix_home/config root"
    reset_fix_fixture "$fx_gpg_de" || exit 1
    launcher="$fix_home/.xinitrc" helper="$fix_home/.gpg-agent-gnome" inactive="$fix_home/.gpg-agent-kwallet"
    if [[ "$fx_gpg_de" == plasma ]]; then
      launcher="$fix_home/.wayland-session" helper="$fix_home/.gpg-agent-kwallet" inactive="$fix_home/.gpg-agent-gnome"
    fi
    entry="$XDG_CONFIG_HOME/autostart/lightxdm-gpg-agent-tty.desktop"
    [[ ! -e "$inactive" && -f "$entry" && -f "$helper" ]] || exit 1
    printf '\n# my launcher\n' >>"$launcher"
    cp -- "$launcher" "$fix_dir/edited-launcher"
    for missing in "$entry" "$helper"; do
      other="$entry" template="$REPO_ROOT/dotfiles/.gpg-agent-gnome" mode=744
      if [[ "$missing" == "$entry" ]]; then
        other="$helper" template="$REPO_ROOT/dotfiles/${entry##*/}" mode=644
        install -Dm644 "$template" "$fix_home/$gpg_tty_entry"
      else
        printf '# inactive desktop helper\n' >"$inactive"
      fi
      printf '\n# keep this edit\n' >>"$other"
      rm -- "$missing"
      rc=0
      diagnosis="$(run_fix_cmd --doctor 2>&1)" || rc=$?
      [[ $rc -eq 1 && "$diagnosis" == *"Helper dotfiles: FAIL ($missing is missing"*'--fix)'* ]] || exit 1
      preview="$(run_fix_cmd --fix --dry-run 2>&1)" || exit 1
      [[ ! -e "$missing" && "$preview" == *"Dotfile: $missing"* && "$preview" != *"Dotfile: $other"* &&
        "$preview" != *"Dotfile: $launcher"* ]] || exit 1
      run_fix_cmd --fix >/dev/null 2>&1 && cmp -s "$missing" "$template" && [[ "$(stat -c %a "$missing")" == "$mode" ]] &&
        cmp -s "$launcher" "$fix_dir/edited-launcher" && grep -Fxq '# keep this edit' "$other" &&
        [[ ! -s "$fix_sudo_log" ]] || exit 1
      if [[ "$missing" == "$entry" ]]; then
        [[ ! -e "$inactive" ]] || exit 1
      else
        grep -Fxq '# inactive desktop helper' "$inactive" || exit 1
      fi
    done
  ); then
    pass "--doctor identifies each missing $fx_gpg_de GPG file and --fix restores only that file"
  else
    fail "diagnosis and individual GPG autostart/helper repair ($fx_gpg_de)"
  fi
done

# 9. Broken helper/.bash_profile symlinks trigger home recovery cleanly and pass --doctor;
# unsafe ~/.config*, installed-dotfiles, and unreadable/non-regular dotfile targets fail before sudo
reset_fix_fixture i3
rm -f "$fix_home/.gpg-agent-gnome" "$fix_home/.bash_profile"
ln -s "$fix_dir/nonexistent_helper" "$fix_home/.gpg-agent-gnome"
ln -s "$fix_dir/nonexistent_prof" "$fix_home/.bash_profile"
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"Fix plan for de=i3"* || "$fx_out" != *"Dotfile: $fix_home/.gpg-agent-gnome"* ]]; then
  fix_ok=0
  fix_report+=" helper-broken-sym-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -f "$fix_home/.gpg-agent-gnome" || -L "$fix_home/.gpg-agent-gnome" ||
  ! -f "$fix_home/.bash_profile" || -L "$fix_home/.bash_profile" || "$fx_out" != *"Doctor: PASS"* ]]; then
  fix_ok=0
  fix_report+=" helper-broken-sym-live rc=$fx_rc out=[$fx_out];"
fi

# 9b. Syntax-broken ~/.bash_profile (with TTY1 trigger still intact) and active gpg-agent helper trigger home recovery in --fix --dry-run and live --fix
reset_fix_fixture i3
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  printf '\nif true; then\n'
} >"$fix_home/.bash_profile"
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  "$fx_out" != *"Fix plan for de=i3"* ||
  "$fx_out" != *"Recovering lightXDM home session for de=i3 (dry run; no files changed)"* ||
  "$fx_out" != *"Dotfile: $fix_home/.bash_profile"* ||
  "$fx_out" == *"Nothing to fix"* ]]; then
  fix_ok=0
  fix_report+=" broken-bash-profile-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  ! -f "$fix_home/.bash_profile.lightxdm-edited" ||
  "$fx_out" != *"Doctor: PASS"* ]] ||
  ! cmp -s "$fix_home/.bash_profile" "$REPO_ROOT/dotfiles/.bash_profile"; then
  fix_ok=0
  fix_report+=" broken-bash-profile-live rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture i3
printf '# broken helper without shebang\nif true; then\n' >"$fix_home/.gpg-agent-gnome"
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  "$fx_out" != *"Fix plan for de=i3"* ||
  "$fx_out" != *"Dotfile: $fix_home/.gpg-agent-gnome"* ||
  "$fx_out" == *"Nothing to fix"* ]]; then
  fix_ok=0
  fix_report+=" broken-gpg-helper-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
  ! -f "$fix_home/.gpg-agent-gnome.lightxdm-edited" ||
  "$fx_out" != *"Doctor: PASS"* ]] ||
  ! cmp -s "$fix_home/.gpg-agent-gnome" "$REPO_ROOT/dotfiles/.gpg-agent-gnome"; then
  fix_ok=0
  fix_report+=" broken-gpg-helper-live rc=$fx_rc out=[$fx_out];"
fi

# 9c. Syntax-broken inactive gpg-agent helper refuses early in --fix --dry-run and live --fix without changing files or invoking sudo;
# a valid inactive helper leaves --fix --dry-run and live --fix healthy
reset_fix_fixture i3
rm -f "$fix_home/.xinitrc"
printf '# broken inactive helper without shebang\nif true; then\n' >"$fix_home/.gpg-agent-kwallet"
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" ||
  "$fx_out" != *"Invalid Bash syntax in $fix_home/.gpg-agent-kwallet; inspect or remove it before running --fix."* ]]; then
  fix_ok=0
  fix_report+=" broken-inactive-gpg-helper-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" ||
  -e "$fix_home/.xinitrc" ||
  -e "$fix_home/.gpg-agent-kwallet.lightxdm-edited" ||
  "$fx_out" != *"Invalid Bash syntax in $fix_home/.gpg-agent-kwallet; inspect or remove it before running --fix."* ||
  "$(cat "$fix_home/.gpg-agent-kwallet" 2>/dev/null)" != $'# broken inactive helper without shebang\nif true; then' ]]; then
  fix_ok=0
  fix_report+=" broken-inactive-gpg-helper-live rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture i3
printf '# valid inactive helper\ntrue\n' >"$fix_home/.gpg-agent-kwallet"
: >"$fix_sudo_log"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"Nothing to fix"* ]]; then
  fix_ok=0
  fix_report+=" healthy-inactive-gpg-helper-dry rc=$fx_rc out=[$fx_out];"
fi
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *"Doctor: PASS"* ]]; then
  fix_ok=0
  fix_report+=" healthy-inactive-gpg-helper-live rc=$fx_rc out=[$fx_out];"
fi

if [[ $EUID -ne 0 ]]; then
  reset_fix_fixture i3
  chmod 000 "$fix_home/.gpg-agent-gnome"
  : >"$fix_sudo_log"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  chmod 744 "$fix_home/.gpg-agent-gnome" 2>/dev/null || true
  printf -v fx_unr_msg 'ERROR: %s is unreadable; fix permissions on %s (chmod u+r -- %q) before running --fix.' \
    "$fix_home/.gpg-agent-gnome" "$fix_home/.gpg-agent-gnome" "$fix_home/.gpg-agent-gnome"
  if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"$fx_unr_msg"* ]]; then
    fix_ok=0
    fix_report+=" helper-unreadable rc=$fx_rc out=[$fx_out];"
  fi
fi

# 9d. A Wayland install never reads ~/.xinitrc, so --fix passes a leftover one it cannot read (a directory or a
# mode-000 file) as --doctor does; an unreadable launcher the active mode reads still stops it with its remedy
reset_fix_fixture gnome
mkdir "$fix_home/.xinitrc"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$fx_out" != *$'\n'"Nothing to fix for de=gnome (dry run); what --fix does not repair is listed by: $CMD_INSTALL --doctor" ]]; then
  fix_ok=0
  fix_report+=" wayland-xinitrc-dir rc=$fx_rc out=[$fx_out];"
fi
if [[ $EUID -ne 0 ]]; then
  reset_fix_fixture gnome
  : >"$fix_home/.xinitrc"
  chmod 000 "$fix_home/.xinitrc"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  fx_live_rc=0
  fx_live_out="$(run_fix_cmd --fix 2>&1)" || fx_live_rc=$?
  if [[ $fx_rc -ne 0 || "$fx_out" != *$'\n'"Nothing to fix for de=gnome (dry run); what --fix does not repair is listed by: $CMD_INSTALL --doctor" ||
    $fx_live_rc -ne 0 || "$fx_live_out" != *"Doctor: PASS"* || -s "$fix_sudo_log" ]]; then
    fix_ok=0
    fix_report+=" wayland-xinitrc-unreadable rc=$fx_rc live_rc=$fx_live_rc out=[$fx_out] live=[$fx_live_out];"
  fi
  # X11 reads an existing ~/.wayland-session too: --recover moves it aside.
  for fx_case in gnome/.wayland-session i3/.xinitrc i3/.wayland-session; do
    reset_fix_fixture "${fx_case%%/*}"
    fx_launcher="$fix_home/${fx_case#*/}"
    : >>"$fx_launcher"
    chmod 000 "$fx_launcher"
    fx_rc=0
    fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
    printf -v fx_unr_msg 'ERROR: %s is unreadable; fix permissions on %s (chmod u+r -- %q) before running --fix.' \
      "$fx_launcher" "$fx_launcher" "$fx_launcher"
    if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"$fx_unr_msg"* ]]; then
      fix_ok=0
      fix_report+=" launcher-unreadable($fx_case) rc=$fx_rc out=[$fx_out];"
    fi
  done
fi

reset_fix_fixture i3
rm -f "$fix_state/lightxdm/installed-dotfiles"
ln -s "$fix_dir/sym_dots_rec" "$fix_state/lightxdm/installed-dotfiles"
fx_rc=0
fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
printf -v fx_rec_msg 'ERROR: %s is a symlink; lightXDM ignores symlinks — remove it (rm -- %q), then re-run %s --fix.' \
  "$fix_state/lightxdm/installed-dotfiles" "$fix_state/lightxdm/installed-dotfiles" "$CMD_INSTALL"
if [[ $fx_rc -ne 1 || -s "$fix_sudo_log" || "$fx_out" != *"$fx_rec_msg"* || -e "$fix_dir/sym_dots_rec" ]]; then
  fix_ok=0
  fix_report+=" sym-dotfile-record rc=$fx_rc out=[$fx_out];"
fi
# Following the remedy clears the stop: --fix runs past the record and leaves no link there.
rm -- "$fix_state/lightxdm/installed-dotfiles"
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 0 || "$fx_out" == *"$fx_rec_msg"* || -L "$fix_state/lightxdm/installed-dotfiles" ]]; then
  fix_ok=0
  fix_report+=" sym-dotfile-record-remedy rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture i3
rm -rf "$fix_home/.config/autostart"
ln -s "$fix_dir/sym_autostart_dir" "$fix_home/.config/autostart"
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_rc -eq 0 || -s "$fix_sudo_log" || "$fx_out" != *"is not a real directory"* ]]; then
  fix_ok=0
  fix_report+=" sym-autostart-dir rc=$fx_rc out=[$fx_out];"
fi

reset_fix_fixture i3
rm -f "$fix_home/.gpg-agent-gnome"
mkdir -p "$fix_dir/helper_dir_target"
ln -s "$fix_dir/helper_dir_target" "$fix_home/.gpg-agent-gnome"
fx_doc_rc=0
fx_doc_out="$(run_fix_cmd --doctor 2>&1)" || fx_doc_rc=$?
fx_rc=0
fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
if [[ $fx_doc_rc -ne 1 || "$fx_doc_out" != *"Helper dotfiles: FAIL"* || "$fx_doc_out" != *"symlink to a non-regular file"* ||
  $fx_rc -ne 0 || -s "$fix_sudo_log" || -L "$fix_home/.gpg-agent-gnome" || ! -f "$fix_home/.gpg-agent-gnome" ]]; then
  fix_ok=0
  fix_report+=" helper-dir-symlink-fix doc_rc=$fx_doc_rc fx_rc=$fx_rc doc=[$fx_doc_out] out=[$fx_out];"
fi

# 10. A pending dotfile update that cannot be removed is a warning, not a stop: --fix names it and goes on
reset_fix_fixture i3
mkdir -p "$fix_home/.config/lightxdm" "$fix_home/.xinitrc.lightxdm-new"
: >"$fix_home/.config/lightxdm/no-autostart"
printf '#!/usr/bin/env bash\nif broken; then\n' >"$fix_home/.xinitrc"
fx_rm_dir_rc=0
fx_rm_dir_out="$(run_fix_cmd --fix 2>&1)" || fx_rm_dir_rc=$?
rmdir "$fix_home/.xinitrc.lightxdm-new"
if [[ "$fx_rm_dir_out" != *"WARNING: could not remove $fix_home/.xinitrc.lightxdm-new"* || -e "$fix_home/.config/lightxdm/no-autostart" ]]; then
  fix_ok=0
  fix_report+=" undeletable-new-dir-fix rc=$fx_rm_dir_rc out=[$fx_rm_dir_out];"
fi

# 11. --recover and --fix save a waiting *.lightxdm-new that holds the user's own text before they drop it, and their
# previews name each copy once; one that holds a lightXDM script goes without a copy
for fx_mode in --recover --fix; do
  reset_fix_fixture i3
  printf '#!/usr/bin/env bash\nif broken; then\n' >"$fix_home/.xinitrc"
  # The install itself handles the first file, only the cleanup after it the second one.
  fx_own=("$fix_home/.bash_profile.lightxdm-new" "$fix_home/.gpg-agent-kwallet.lightxdm-new")
  for fx_new in "${fx_own[@]}"; do
    printf '# my merge\n' >"$fx_new"
  done
  cp -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$fix_home/.xinitrc.lightxdm-new"
  fx_dry_rc=0
  fx_dry_out="$(run_fix_cmd "$fx_mode" --dry-run 2>&1)" || fx_dry_rc=$?
  for fx_new in "${fx_own[@]}"; do
    if [[ "$(grep -Fxc -- "Save edited $fx_new to $fx_new.lightxdm-edited" <<<"$fx_dry_out")" != 1 || -e "$fx_new.lightxdm-edited" ||
      "$(cat "$fx_new" 2>&1)" != '# my merge' ]]; then
      fix_ok=0
      fix_report+=" waiting-file $fx_mode --dry-run ${fx_new##*/} rc=$fx_dry_rc out=[$fx_dry_out];"
    fi
  done
  fx_rc=0
  fx_out="$(run_fix_cmd "$fx_mode" 2>&1)" || fx_rc=$?
  for fx_new in "${fx_own[@]}"; do
    if [[ -e "$fx_new" || "$(cat "$fx_new.lightxdm-edited" 2>&1)" != '# my merge' ]]; then
      fix_ok=0
      fix_report+=" waiting-file $fx_mode ${fx_new##*/} rc=$fx_rc out=[$fx_out];"
    fi
  done
  if [[ "$fx_dry_out$fx_out" == *" edited $fix_home/.xinitrc.lightxdm-new"* || -e "$fix_home/.xinitrc.lightxdm-new" ||
    -e "$fix_home/.xinitrc.lightxdm-new.lightxdm-edited" ]]; then
    fix_ok=0
    fix_report+=" waiting-template $fx_mode dry=[$fx_dry_out] out=[$fx_out];"
  fi
done
if [[ $EUID -ne 0 ]]; then
  reset_fix_fixture i3
  mkdir -p "$fix_home/.config/lightxdm"
  : >"$fix_home/.config/lightxdm/no-autostart"
  chmod 555 "$fix_home/.config/lightxdm"
  fx_rm_pause_rc=0
  fx_rm_pause_out="$(run_fix_cmd --fix 2>&1)" || fx_rm_pause_rc=$?
  rec_rm_pause_rc=0
  rec_rm_pause_out="$(run_fix_cmd --recover 2>&1)" || rec_rm_pause_rc=$?
  chmod 755 "$fix_home/.config/lightxdm"
  if [[ $fx_rm_pause_rc -eq 0 || ! -e "$fix_home/.config/lightxdm/no-autostart" ||
    "$fx_rm_pause_out" == *"Removed auto-start pause marker"* ||
    "$fx_rm_pause_out" == *"Home recovery complete"* ||
    "$fx_rm_pause_out" == *"Doctor: PASS"* ||
    $rec_rm_pause_rc -eq 0 ||
    "$rec_rm_pause_out" == *"Removed auto-start pause marker"* ||
    "$rec_rm_pause_out" == *"Home recovery complete"* ]]; then
    fix_ok=0
    fix_report+=" undeletable-pause-fix-recover fx_rc=$fx_rm_pause_rc rec_rc=$rec_rm_pause_rc fx_out=[$fx_rm_pause_out] rec_out=[$rec_rm_pause_out];"
  fi
  # A directory pause marker, which run_recover cannot delete, stops --fix and its preview before sudo (the masked
  # getty@tty1 needs it) and before the Xauthority repairs: the broken link stays
  reset_fix_fixture xfce
  mkdir -p "$fix_home/.config/lightxdm/no-autostart"
  ln -sfn "$fix_dir/no-such-xauth-target" "$fix_home/.Xauthority"
  printf 'masked\n' >"$fix_getty_file"
  printf -v fx_pause_want 'ERROR: %s is a directory; move it aside, then re-run: mv -- %q %q' \
    "$fix_home/.config/lightxdm/no-autostart" "$fix_home/.config/lightxdm/no-autostart" "$fix_home/.config/lightxdm/no-autostart.lightxdm-moved"
  for fx_pause_dry in --dry-run ""; do
    fx_rc=0
    fx_out="$(run_fix_cmd --fix ${fx_pause_dry:+"$fx_pause_dry"} 2>&1)" || fx_rc=$?
    if [[ $fx_rc -ne 1 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" || ! -d "$fix_home/.config/lightxdm/no-autostart" ||
      "$fx_out" != *"$fx_pause_want"* || "$fx_out" == *"Fix plan"* ]]; then
      fix_ok=0
      fix_report+=" dir-pause-marker-xauth [${fx_pause_dry:-live}] rc=$fx_rc out=[$fx_out];"
    fi
  done
fi

# 11. Xauthority repairs in --fix on X11 targets (non-root) and untouched/Wayland safety
if [[ $EUID -ne 0 ]]; then
  # 11a. Broken symlink + no-autostart: --dry-run changes nothing, live --fix removes both without sudo and passes doctor
  reset_fix_fixture i3
  mkdir -p "$fix_home/.config/lightxdm"
  ln -sfn "$fix_dir/no-such-xauth-target" "$fix_home/.Xauthority"
  : >"$fix_home/.config/lightxdm/no-autostart"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" ||
    ! -e "$fix_home/.config/lightxdm/no-autostart" ||
    "$fx_out" != *"Xauthority: remove broken symlink (rm -f $fix_home/.Xauthority)"* ]]; then
    fix_ok=0
    fix_report+=" xauth-broken-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || -L "$fix_home/.Xauthority" || -e "$fix_home/.Xauthority" ||
    -e "$fix_home/.config/lightxdm/no-autostart" ||
    "$fx_out" != *"Doctor: PASS"* || "$fx_out" == *"Xauthority: WARN"* || "$fx_out" == *"warning(s)"* ]]; then
    fix_ok=0
    fix_report+=" xauth-broken-live rc=$fx_rc out=[$fx_out];"
  fi

  printf 'my report\n' >"$fix_home/report"
  ln -s "$fix_dir/no-such-xauth-target" "$fix_home/report draft"
  fx_rc=0
  fx_out="$(FIX_XAUTHORITY_FILE="$fix_home/report draft" run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -L "$fix_home/report draft" || -e "$fix_home/report draft" ]] ||
    ! cmp -s "$fix_home/report" - <<<"my report"; then
    fix_ok=0
    fix_report+=" xauth-broken-link-with-space rc=$fx_rc out=[$fx_out];"
  fi

  # 11b. xauth creates -c and hard links it to -l. Only a live repair of the aged pair may ask xauth to lock it.
  reset_fix_fixture i3
  printf 'fixture credentials\n' >"$fix_home/.Xauthority"
  chmod 600 "$fix_home/.Xauthority"
  age_xauthority_lock "$fix_home/.Xauthority-c"
  ln "$fix_home/.Xauthority-c" "$fix_home/.Xauthority-l"
  fix_lock_bin="$fix_dir/lock_bin"
  mkdir -p "$fix_lock_bin"
  cat >"$fix_lock_bin/xauth" <<'EOF'
#!/usr/bin/env bash
: >"$HOME/xauth-called"
[[ $# -eq 3 && "$1" == -f && "$2" == "$HOME/.Xauthority" && "$3" == quit ]] || exit 1
[[ "${FIX_XAUTH_BUSY:-0}" == 0 && "$(stat -c %Y -- "$2-c")" == 1000000000 ]] || exit 1
# Model xauth expiring the old create file and releasing the lock after quit.
rm -f -- "$2-l" "$2-c"
EOF
  chmod +x "$fix_lock_bin/xauth"
  fx_rc=0
  fx_out="$(FIX_PATH_PREFIX="$fix_lock_bin" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || -e "$fix_home/xauth-called" ||
    ! "$fix_home/.Xauthority-c" -ef "$fix_home/.Xauthority-l" ||
    "$fx_out" != *"Xauthority: recheck stale lock(s) before removal: $fix_home/.Xauthority-c $fix_home/.Xauthority-l"* ]]; then
    fix_ok=0
    fix_report+=" xauth-locks-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(FIX_XAUTH_BUSY=1 FIX_PATH_PREFIX="$fix_lock_bin" run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || ! -e "$fix_home/xauth-called" || ! "$fix_home/.Xauthority-c" -ef "$fix_home/.Xauthority-l" ||
    "$fx_out" != *"retry after the writer finishes"* ]]; then
    fix_ok=0
    fix_report+=" xauth-lock-refused rc=$fx_rc out=[$fx_out];"
  fi
  rm -f "$fix_home/xauth-called"
  fx_rc=0
  fx_out="$(FIX_PATH_PREFIX="$fix_lock_bin" run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -e "$fix_home/xauth-called" ||
    "$(<"$fix_home/.Xauthority")" != 'fixture credentials' ||
    -e "$fix_home/.Xauthority-c" || -e "$fix_home/.Xauthority-l" ||
    "$fx_out" != *"Doctor: PASS"* || "$fx_out" == *"Xauthority: WARN"* || "$fx_out" == *"warning(s)"* ]]; then
    fix_ok=0
    fix_report+=" xauth-locks-live rc=$fx_rc out=[$fx_out];"
  fi

  # A fresh writer, or a recently changed sibling beside an old -c, defers every repair to the credential file.
  for fx_lock_pair in fresh mixed; do
    reset_fix_fixture i3
    : >"$fix_home/.Xauthority"
    chmod 400 "$fix_home/.Xauthority"
    if [[ "$fx_lock_pair" == fresh ]]; then
      : >"$fix_home/.Xauthority-c"
      ln "$fix_home/.Xauthority-c" "$fix_home/.Xauthority-l"
    else
      age_xauthority_lock "$fix_home/.Xauthority-c"
      # An old mtime alone is insufficient: this lock's ctime is current.
      touch -d '1 hour ago' "$fix_home/.Xauthority-l"
    fi
    for fx_preview in --dry-run ''; do
      fx_rc=0
      fx_out="$(FIX_PATH_PREFIX="$fix_lock_bin" run_fix_cmd --fix ${fx_preview:+"$fx_preview"} 2>&1)" || fx_rc=$?
      if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || -e "$fix_home/xauth-called" || -w "$fix_home/.Xauthority" ||
        ! -f "$fix_home/.Xauthority-c" || ! -f "$fix_home/.Xauthority-l" ||
        "$fx_out" != *"$fix_home/.Xauthority is busy — retry"* || "$fx_out" == *"stale lock"* ]]; then
        fix_ok=0
        fix_report+=" xauth-$fx_lock_pair-${fx_preview:-live} rc=$fx_rc out=[$fx_out];"
      fi
    done
  done

  # While repair authenticates sudo, refresh a lone -l in place or replace it with an inode of the same age.
  for fx_lock_update in refresh replace; do
    reset_fix_fixture i3
    printf 'disabled\n' >"$fix_getty_file"
    age_xauthority_lock "$fix_home/.Xauthority-l"
    fx_keep_lock="$fix_home/.Xauthority-l"
    if [[ "$fx_lock_update" == replace ]]; then
      fx_keep_lock="$fix_home/next-lock"
      touch -r "$fix_home/.Xauthority-l" "$fx_keep_lock"
    fi
    fx_keep_inode="$(stat -c %i -- "$fx_keep_lock")"
    fx_rc=0
    fx_out="$(FIX_XAUTH_UPDATE="$fx_lock_update" run_fix_cmd --fix 2>&1)" || fx_rc=$?
    if [[ $fx_rc -ne 0 || -e "$fix_home/next-lock" || ! -f "$fix_home/.Xauthority-l" ||
      "$(stat -c %i -- "$fix_home/.Xauthority-l")" != "$fx_keep_inode" || "$fx_out" != *"locks changed — retry"* ]]; then
      fix_ok=0
      fix_report+=" xauth-lock-$fx_lock_update rc=$fx_rc out=[$fx_out];"
    fi
  done
  # The replacement is now a verified old orphan. xauth itself cannot expire a lone -l.
  fx_rc=0
  fx_out="$(FIX_PATH_PREFIX="$fix_lock_bin" run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -e "$fix_home/xauth-called" || -e "$fix_home/.Xauthority-c" || -e "$fix_home/.Xauthority-l" ||
    "$fx_out" != *"Doctor: PASS"* ]]; then
    fix_ok=0
    fix_report+=" xauth-orphan-retry rc=$fx_rc out=[$fx_out];"
  fi

  # 11c. Missing owner access or any group or other permissions require chmod 600 without sudo.
  for fx_xauth_mode in 0 400 200 640 602; do
    reset_fix_fixture i3
    : >"$fix_home/.Xauthority"
    chmod "$fx_xauth_mode" "$fix_home/.Xauthority"
    fx_rc=0
    fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
    if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
      "$fx_out" != *"Xauthority: fix permissions (chmod 600 $fix_home/.Xauthority)"* ||
      "$(stat -c %a -- "$fix_home/.Xauthority")" != "$fx_xauth_mode" ]]; then
      fix_ok=0
      fix_report+=" xauth-chmod-dry-$fx_xauth_mode rc=$fx_rc out=[$fx_out];"
    fi
    fx_rc=0
    fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
    if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -r "$fix_home/.Xauthority" || ! -w "$fix_home/.Xauthority" ||
      "$(stat -c '%a' "$fix_home/.Xauthority")" != "600" ||
      "$fx_out" != *"Doctor: PASS"* || "$fx_out" == *"Xauthority: WARN"* || "$fx_out" == *"warning(s)"* ]]; then
      fix_ok=0
      fix_report+=" xauth-chmod-live-$fx_xauth_mode rc=$fx_rc out=[$fx_out];"
    fi
  done

  # Doctor, preview and live repair all use the session's credential file. The home fallback stays untouched.
  reset_fix_fixture i3
  fx_active_auth="$fix_dir/session credentials"
  printf 'fixture credentials\n' >"$fx_active_auth"
  : >"$fix_home/.Xauthority"
  chmod 644 "$fx_active_auth" "$fix_home/.Xauthority"
  printf -v fx_active_q '%q' "$fx_active_auth"
  fx_rc=0
  fx_out="$(XAUTHORITY="$fx_active_auth" run_fix_cmd --doctor 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || "$fx_out" != *"Xauthority: WARN"* || "$fx_out" != *"chmod 600 $fx_active_q"* ]]; then
    fix_ok=0
    fix_report+=" xauth-active-doctor rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(XAUTHORITY="$fx_active_auth" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || "$(stat -c %a -- "$fx_active_auth")" != 644 ||
    "$fx_out" != *"Xauthority: fix permissions (chmod 600 $fx_active_q)"* ]]; then
    fix_ok=0
    fix_report+=" xauth-active-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(XAUTHORITY="$fx_active_auth" run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || "$(stat -c %a -- "$fx_active_auth")" != 600 ||
    "$(<"$fx_active_auth")" != 'fixture credentials' || "$(stat -c %a -- "$fix_home/.Xauthority")" != 644 ||
    "$fx_out" != *"Doctor: PASS"* || "$fx_out" == *"Xauthority: WARN"* ]]; then
    fix_ok=0
    fix_report+=" xauth-active-live rc=$fx_rc out=[$fx_out];"
  fi

  # Inside a graphical session a credential file outside HOME is the session's own: the home file is judged and repaired.
  for fx_session in DISPLAY=:0 WAYLAND_DISPLAY=wayland-0; do
    chmod 600 "$fx_active_auth"
    chmod 644 "$fix_home/.Xauthority"
    fx_rc=0
    fx_out="$(FIX_SESSION="$fx_session" XAUTHORITY="$fx_active_auth" run_fix_cmd --doctor 2>&1)" || fx_rc=$?
    if [[ $fx_rc -ne 0 || "$fx_out" != *"Xauthority: WARN"* || "$fx_out" != *"chmod 600 $fix_home/.Xauthority"* ]]; then
      fix_ok=0
      fix_report+=" xauth-session-doctor $fx_session rc=$fx_rc out=[$fx_out];"
    fi
    fx_rc=0
    fx_out="$(FIX_SESSION="$fx_session" XAUTHORITY="$fx_active_auth" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
    if [[ $fx_rc -ne 0 || "$fx_out" != *"Xauthority: fix permissions (chmod 600 $fix_home/.Xauthority)"* ]]; then
      fix_ok=0
      fix_report+=" xauth-session-dry $fx_session rc=$fx_rc out=[$fx_out];"
    fi
  done

  # 11d. Unowned regular non-symlink file: dry-run previews sudo chown; failed --non-interactive sudo leaves $HOME untouched;
  # live --fix runs sudo chown (plus chmod 600 if lacking u+rw) and passes check_xauthority
  reset_fix_fixture i3
  fix_xauth_bin="$fix_dir/xauth_bin"
  fix_xauth_chown_log="$fix_dir/xauth_chown.log"
  fix_xauth_unowned_marker="$fix_dir/xauth_unowned.marker"
  mkdir -p "$fix_xauth_bin" "$fix_home/.config/lightxdm"
  cat >"$fix_xauth_bin/chown" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FIX_XAUTH_CHOWN_LOG:?}"
rm -f -- "${FIX_XAUTH_UNOWNED_MARKER:?}"
exit 0
EOF
  chmod +x "$fix_xauth_bin/chown"
  : >"$fix_home/.Xauthority"
  chmod 000 "$fix_home/.Xauthority"
  age_xauthority_lock "$fix_home/.Xauthority-c"
  ln "$fix_home/.Xauthority-c" "$fix_home/.Xauthority-l"
  : >"$fix_home/.config/lightxdm/no-autostart"
  : >"$fix_xauth_unowned_marker"
  : >"$fix_xauth_chown_log"
  : >"$fix_sudo_log"

  run_fix_unowned_cmd() {
    local preview_arg="$1" nonint_arg="$2"
    # shellcheck disable=SC2016 # $1 and $FIX_XAUTH_UNOWNED_MARKER expand inside the inner bash -c
    env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
      HOME="$fix_home" \
      USER="testuser" \
      XDG_STATE_HOME="$fix_state" \
      SESSION_ROOT="$fix_root" \
      LOGIN_FILE="$fix_etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$fix_etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$fix_etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$fix_etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$fix_etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$fix_etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$fix_etc/getty@tty1.service.d" \
      XAUTHORITY_FILE="${FIX_XAUTHORITY_FILE:-}" \
      FIX_SUDO_LOG="$fix_sudo_log" \
      FIX_GETTY_FILE="$fix_getty_file" \
      FIX_SDDM_FILE="$fix_sddm_file" \
      FIX_XAUTH_CHOWN_LOG="$fix_xauth_chown_log" \
      FIX_XAUTH_UNOWNED_MARKER="$fix_xauth_unowned_marker" \
      PATH="$fix_xauth_bin:$fix_bin:/usr/bin:/bin" \
      bash -c 'source "$1/install.sh"; xauthority_file_is_owned() { [[ ! -e "$FIX_XAUTH_UNOWNED_MARKER" ]]; }; run_fix "" "$2" "$3"' \
      _ "$REPO_ROOT" "$preview_arg" "$nonint_arg"
  }

  fx_rc=0
  fx_out="$(run_fix_unowned_cmd 1 0 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || -s "$fix_xauth_chown_log" ||
    ! -e "$fix_xauth_unowned_marker" || ! -f "$fix_home/.Xauthority-c" ||
    ! -e "$fix_home/.config/lightxdm/no-autostart" ||
    "$fx_out" != *"Xauthority: fix ownership (sudo chown testuser: $fix_home/.Xauthority)"* ||
    "$fx_out" != *"Xauthority: recheck stale lock(s) before removal: $fix_home/.Xauthority-c $fix_home/.Xauthority-l"* ]]; then
    fix_ok=0
    fix_report+=" xauth-chown-dry rc=$fx_rc out=[$fx_out];"
  fi

  fx_rc=0
  fx_out="$(FAKE_SUDO_FAIL_N=1 run_fix_unowned_cmd 0 1 2>&1)" || fx_rc=$?
  if [[ $fx_rc -eq 0 || -s "$fix_xauth_chown_log" || ! -e "$fix_xauth_unowned_marker" ||
    ! "$fix_home/.Xauthority-c" -ef "$fix_home/.Xauthority-l" || ! -e "$fix_home/.config/lightxdm/no-autostart" ||
    -r "$fix_home/.Xauthority" || -w "$fix_home/.Xauthority" ]]; then
    fix_ok=0
    fix_report+=" xauth-chown-sudo-fail rc=$fx_rc out=[$fx_out];"
  fi

  : >"$fix_sudo_log"
  : >"$fix_xauth_chown_log"
  fx_rc=0
  fx_out="$(run_fix_unowned_cmd 0 1 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || ! -s "$fix_sudo_log" || -e "$fix_xauth_unowned_marker" ||
    -e "$fix_home/.Xauthority-c" || -e "$fix_home/.Xauthority-l" || -e "$fix_home/.config/lightxdm/no-autostart" ||
    ! -r "$fix_home/.Xauthority" || ! -w "$fix_home/.Xauthority" ||
    "$fx_out" != *"Doctor: PASS"* || "$fx_out" == *"Xauthority: WARN"* || "$fx_out" == *"warning(s)"* ]] ||
    ! grep -Fq -- "testuser: $fix_home/.Xauthority" "$fix_xauth_chown_log"; then
    fix_ok=0
    fix_report+=" xauth-chown-live rc=$fx_rc chown_log=[$(cat "$fix_xauth_chown_log")] out=[$fx_out];"
  fi

  # The problem can be gone by the time check_xauthority looks again (a writer finished): with no advice left, the
  # shared helper prints nothing and still returns 0, or a caller that ends on it would report a failure.
  # fix_apply_xauthority ends on it, so any other status would stop --fix before the repairs that follow.
  for fx_advice_mode in log print; do
    fx_rc=0
    # shellcheck disable=SC2016 # $1 and $2 expand inside the inner bash -c
    fx_out="$(HOME="$fix_home" bash -c 'source "$1/install.sh"; check_xauthority() { return 1; }; xauth_has_unrepairable=1; fix_report_xauthority_advice "$2"; echo reached' \
      _ "$REPO_ROOT" "$fx_advice_mode" 2>&1)" || fx_rc=$?
    if [[ $fx_rc -ne 0 || "$fx_out" != reached ]]; then
      fix_ok=0
      fix_report+=" xauth-advice-empty-$fx_advice_mode rc=$fx_rc out=[$fx_out];"
    fi
  done

  # A stale lock that cannot be deleted ends --fix with the cleanup's status, before the home and system repairs.
  reset_fix_fixture i3
  fix_xauth_ro="$fix_dir/xauth_ro"
  mkdir -p "$fix_xauth_ro"
  age_xauthority_lock "$fix_xauth_ro/.Xauthority-l"
  chmod 555 "$fix_xauth_ro"
  rm -f "$fix_home/.gpg-agent-gnome"
  printf 'disabled\n' >"$fix_getty_file"
  fx_rc=0
  fx_out="$(FIX_XAUTHORITY_FILE="$fix_xauth_ro/.Xauthority" run_fix_cmd --fix 2>&1)" || fx_rc=$?
  chmod 755 "$fix_xauth_ro"
  if [[ $fx_rc -ne 1 || ! -f "$fix_xauth_ro/.Xauthority-l" || -e "$fix_home/.gpg-agent-gnome" ||
    "$(cat "$fix_getty_file")" != disabled || "$fx_out" == *"Doctor: "* ]]; then
    fix_ok=0
    fix_report+=" xauth-lock-undeletable rc=$fx_rc getty=$(cat "$fix_getty_file") out=[$fx_out];"
  fi

  # A writer that finishes while --fix asks for sudo leaves no advice to print: the repairs after it still run.
  reset_fix_fixture i3
  printf 'disabled\n' >"$fix_getty_file"
  : >"$fix_home/.Xauthority"
  chmod 600 "$fix_home/.Xauthority"
  : >"$fix_home/.Xauthority-c"
  fx_rc=0
  fx_out="$(FIX_XAUTH_UPDATE=release run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -e "$fix_home/.Xauthority-c" || "$(cat "$fix_getty_file")" != enabled ||
    "$fx_out" == *"manual action needed"* || "$fx_out" != *"Doctor: PASS"* ]]; then
    fix_ok=0
    fix_report+=" xauth-writer-finished rc=$fx_rc getty=$(cat "$fix_getty_file") out=[$fx_out];"
  fi

  # 11e. Directories, symlinks to other files, and non-regular/symlink lock files are left alone with check_xauthority's advice
  reset_fix_fixture i3
  mkdir -p "$fix_home/.Xauthority"
  printf -v fix_xauth_move 'sudo mv -T --backup=numbered -- %q %q' "$fix_home/.Xauthority" "$fix_home/.Xauthority.lightxdm-moved"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -d "$fix_home/.Xauthority" ||
    "$fx_out" == *"Nothing to fix"* ||
    "$fx_out" != *"is a directory, not a file — move it aside with: $fix_xauth_move"* ]]; then
    fix_ok=0
    fix_report+=" xauth-dir-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -d "$fix_home/.Xauthority" ||
    "$fx_out" != *"is a directory, not a file — move it aside with: $fix_xauth_move"* ]]; then
    fix_ok=0
    fix_report+=" xauth-dir-live rc=$fx_rc out=[$fx_out];"
  fi

  # A path with a space stays one shell word in the --dry-run plan commands
  reset_fix_fixture i3
  mkdir -p "$fix_dir/xauth sp"
  ln -sfn "$fix_dir/no-such-xauth-target" "$fix_dir/xauth sp/.Xauthority"
  age_xauthority_lock "$fix_dir/xauth sp/.Xauthority-c"
  printf -v fix_xauth_sp_q '%q' "$fix_dir/xauth sp/.Xauthority"
  fx_rc=0
  fx_out="$(FIX_XAUTHORITY_FILE="$fix_dir/xauth sp/.Xauthority" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  rm -rf "$fix_dir/xauth sp"
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" ||
    "$fx_out" != *"Xauthority: remove broken symlink (rm -f $fix_xauth_sp_q)"* ||
    "$fx_out" != *"Xauthority: recheck stale lock(s) before removal: $fix_xauth_sp_q-c"* ]]; then
    fix_ok=0
    fix_report+=" xauth-space-dry rc=$fx_rc out=[$fx_out];"
  fi

  # A lock directory makes the dry run print the chmod advice as well as the plan.
  mkdir -p "$fix_dir/xauth sp/unr-c"
  : >"$fix_dir/xauth sp/unr"
  chmod 000 "$fix_dir/xauth sp/unr"
  ln -sfn "$fix_dir/xauth sp/unr" "$fix_dir/xauth sp/link"
  : >"$fix_dir/xauth sp/unowned"
  printf -v fix_xauth_sp_dq '%q' "$fix_dir/xauth sp"
  fx_rc=0 fx_link_rc=0
  fx_out="$(FIX_XAUTHORITY_FILE="$fix_dir/xauth sp/unr" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  fx_link_out="$(FIX_XAUTHORITY_FILE="$fix_dir/xauth sp/link" run_fix_cmd --fix --dry-run 2>&1)" || fx_link_rc=$?
  if [[ $fx_rc -ne 0 || $fx_link_rc -ne 0 || -s "$fix_sudo_log" ||
    "$fx_out" != *"Xauthority: fix permissions (chmod 600 $fix_xauth_sp_dq/unr)"* ||
    "$fx_out" != *"fix with: chmod 600 $fix_xauth_sp_dq/unr;"* ||
    "$fx_link_out" != *"replace the link with: rm -f $fix_xauth_sp_dq/link"* ]]; then
    fix_ok=0
    fix_report+=" xauth-space-advice-dry rc=$fx_rc/$fx_link_rc out=[$fx_out][$fx_link_out];"
  fi

  # A custom credential path with a foreign owner requires manual action.
  : >"$fix_xauth_unowned_marker"
  : >"$fix_xauth_chown_log"
  for fx_preview in 1 0; do
    fx_rc=0
    fx_out="$(XAUTHORITY="$fix_dir/xauth sp/unowned" run_fix_unowned_cmd "$fx_preview" 0 2>&1)" || fx_rc=$?
    if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || -s "$fix_xauth_chown_log" || ! -e "$fix_xauth_unowned_marker" ||
      "$fx_out" != *"Xauthority: manual action needed — $fix_dir/xauth sp/unowned is not owned by testuser"* ||
      "$fx_out" == *"sudo chown"* ]]; then
      fix_ok=0
      fix_report+=" xauth-custom-owner-$fx_preview rc=$fx_rc out=[$fx_out];"
    fi
  done
  rm -rf "$fix_dir/xauth sp" "$fix_xauth_unowned_marker"

  # Symlink to an unreadable owned regular file: never followed or chmodded
  reset_fix_fixture i3
  mkdir -p "$fix_dir/xauth_targets"
  : >"$fix_dir/xauth_targets/unreadable"
  chmod 000 "$fix_dir/xauth_targets/unreadable"
  ln -sfn "$fix_dir/xauth_targets/unreadable" "$fix_home/.Xauthority"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" ||
    -r "$fix_dir/xauth_targets/unreadable" || -w "$fix_dir/xauth_targets/unreadable" ||
    "$fx_out" != *"links to a file testuser cannot use — replace the link with: rm -f $fix_home/.Xauthority"* ]]; then
    fix_ok=0
    fix_report+=" xauth-sym-unreadable-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" ||
    -r "$fix_dir/xauth_targets/unreadable" || -w "$fix_dir/xauth_targets/unreadable" ||
    "$fx_out" != *"links to a file testuser cannot use — replace the link with: rm -f $fix_home/.Xauthority"* ]]; then
    fix_ok=0
    fix_report+=" xauth-sym-unreadable-live rc=$fx_rc out=[$fx_out];"
  fi
  chmod 600 "$fix_dir/xauth_targets/unreadable"

  # Symlink to an unowned regular file: never followed or chowned (no sudo)
  reset_fix_fixture i3
  : >"$fix_dir/xauth_targets/unowned"
  chmod 600 "$fix_dir/xauth_targets/unowned"
  ln -sfn "$fix_dir/xauth_targets/unowned" "$fix_home/.Xauthority"
  : >"$fix_xauth_unowned_marker"
  : >"$fix_xauth_chown_log"
  : >"$fix_sudo_log"
  fx_rc=0
  fx_out="$(run_fix_unowned_cmd 0 1 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || -s "$fix_xauth_chown_log" ||
    ! -L "$fix_home/.Xauthority" || ! -e "$fix_xauth_unowned_marker" ||
    "$fx_out" != *"links to a file testuser cannot use — replace the link with: rm -f $fix_home/.Xauthority"* ]]; then
    fix_ok=0
    fix_report+=" xauth-sym-unowned-live rc=$fx_rc out=[$fx_out];"
  fi
  rm -f "$fix_xauth_unowned_marker"

  # Symlink to a directory: never touched or removed
  reset_fix_fixture i3
  mkdir -p "$fix_dir/xauth_targets/dir_target"
  ln -sfn "$fix_dir/xauth_targets/dir_target" "$fix_home/.Xauthority"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" || ! -d "$fix_dir/xauth_targets/dir_target" ||
    "$fx_out" != *"is not a regular file — remove it with: rm -f $fix_home/.Xauthority"* ]]; then
    fix_ok=0
    fix_report+=" xauth-sym-dir-live rc=$fx_rc out=[$fx_out];"
  fi

  # Symlink to a usable regular file: left alone and healthy
  reset_fix_fixture i3
  : >"$fix_dir/xauth_targets/valid"
  chmod 600 "$fix_dir/xauth_targets/valid"
  ln -sfn "$fix_dir/xauth_targets/valid" "$fix_home/.Xauthority"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" ||
    "$fx_out" != *"Nothing to fix"* ]]; then
    fix_ok=0
    fix_report+=" xauth-sym-valid-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" ||
    "$fx_out" != *"Doctor: PASS"* || "$fx_out" == *"warning(s)"* ]]; then
    fix_ok=0
    fix_report+=" xauth-sym-valid-live rc=$fx_rc out=[$fx_out];"
  fi
  chmod 644 "$fix_dir/xauth_targets/valid"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" || "$(stat -c %a -- "$fix_dir/xauth_targets/valid")" != 644 ||
    "$fx_out" != *"Xauthority: WARN ($fix_home/.Xauthority links to a file with unsafe permissions"* ]]; then
    fix_ok=0
    fix_report+=" xauth-sym-permissions rc=$fx_rc out=[$fx_out];"
  fi

  # Non-regular and symlinked lock files are never removed (regular files only)
  reset_fix_fixture i3
  : >"$fix_home/.Xauthority"
  chmod 600 "$fix_home/.Xauthority"
  mkdir -p "$fix_home/.Xauthority-c"
  : >"$fix_dir/xauth_targets/lock_target"
  ln -sfn "$fix_dir/xauth_targets/lock_target" "$fix_home/.Xauthority-l"
  printf -v fix_xauth_move 'mv -T --backup=numbered -- %q %q' "$fix_home/.Xauthority-c" "$fix_home/.Xauthority-c.lightxdm-moved"
  fx_rc=0
  fx_out="$(run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -d "$fix_home/.Xauthority-c" || ! -L "$fix_home/.Xauthority-l" ||
    "$fx_out" == *"Nothing to fix"* || "$fx_out" != *"xauth lock directory $fix_home/.Xauthority-c — move it aside with: $fix_xauth_move"* ]]; then
    fix_ok=0
    fix_report+=" xauth-nonreg-locks-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -d "$fix_home/.Xauthority-c" ||
    ! -L "$fix_home/.Xauthority-l" || ! -f "$fix_dir/xauth_targets/lock_target" ||
    "$fx_out" != *"non-regular xauth lock $fix_home/.Xauthority-l"* ]]; then
    fix_ok=0
    fix_report+=" xauth-nonreg-locks-live rc=$fx_rc out=[$fx_out];"
  fi

  # 11f. A Wayland target ignores both the session's credentials and the locked home fallback.
  reset_fix_fixture gnome
  ln -sfn "$fix_dir/no-such-xauth-target" "$fix_home/.Xauthority"
  : >"$fix_home/.Xauthority-c"
  chmod 644 "$fx_active_auth"
  fx_rc=0
  fx_out="$(XAUTHORITY="$fx_active_auth" run_fix_cmd --fix --dry-run 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" || ! -f "$fix_home/.Xauthority-c" ||
    "$fx_out" != *"Nothing to fix"* ]]; then
    fix_ok=0
    fix_report+=" xauth-wayland-dry rc=$fx_rc out=[$fx_out];"
  fi
  fx_rc=0
  fx_out="$(XAUTHORITY="$fx_active_auth" run_fix_cmd --fix 2>&1)" || fx_rc=$?
  if [[ $fx_rc -ne 0 || -s "$fix_sudo_log" || ! -L "$fix_home/.Xauthority" || ! -f "$fix_home/.Xauthority-c" ||
    "$(stat -c %a -- "$fx_active_auth")" != 644 || "$fx_out" != *"Doctor: PASS"* || "$fx_out" == *"Xauthority"* || "$fx_out" == *"warning(s)"* ]]; then
    fix_ok=0
    fix_report+=" xauth-wayland-live rc=$fx_rc out=[$fx_out];"
  fi
fi

if [[ $fix_ok -eq 1 ]]; then
  pass "install.sh --fix diagnoses and repairs home, shell hooks, PAM, and systemd/DM health cleanly and preserves valid user edits"
else
  fail "install.sh --fix:$fix_report"
fi

# A custom template closed to group and others gives a start file only its owner can read, also over the 755 one of an older
# version. The other modes, and a bundled script in a checkout made under umask 077, keep 755.
tmode_report=""
tmode_check() {
  local rc=0 out="" got=""
  out="$(run_fix_cmd "${@:3}" 2>&1)" || rc=$?
  got="$(stat -c %a -- "$2" 2>/dev/null || true)"
  [[ $rc -eq 0 && "$got" == "$1" ]] || tmode_report+=" [$tmode_case, ${*:3}: rc=$rc mode=$got want=$1 out=$out]"
}
for tmode_case in ".xinitrc 600 700" ".xinitrc 644 755" ".wayland-session 600 700" ".wayland-session 644 755" \
  ".xinitrc 700 700" ".xinitrc 750 755" ".wayland-session 700 700" ".wayland-session 755 755"; do
  read -r tmode_name tmode_mode tmode_want <<<"$tmode_case"
  reset_fix_fixture i3
  tmode_start="$fix_home/$tmode_name"
  mkdir -p "$fix_home/.config/lightxdm"
  printf '#!/bin/bash\necho desktop\nexec i3\n' >"$fix_home/.config/lightxdm/$tmode_name-mydesk"
  chmod "$tmode_mode" "$fix_home/.config/lightxdm/$tmode_name-mydesk"
  if [[ "$tmode_mode" == 700 ]]; then
    # The file behind a link counts, not the link.
    mv -- "$fix_home/.config/lightxdm/$tmode_name-mydesk" "$fix_home/linked-template"
    ln -s ../../linked-template "$fix_home/.config/lightxdm/$tmode_name-mydesk"
  fi
  tmode_check "$tmode_want" "$tmode_start" --no-packages --non-interactive --de mydesk
  [[ "$tmode_mode" == 6* ]] || continue
  chmod 755 "$tmode_start"
  tmode_check "$tmode_want" "$tmode_start" --recover
  chmod 755 "$tmode_start"
  tmode_check "$tmode_want" "$tmode_start" --update --non-interactive
  chmod 755 "$tmode_start"
  printf 'if true; then\n' >>"$fix_home/.bash_profile"
  tmode_check "$tmode_want" "$tmode_start" --fix
  tmode_out="$(HOME="$fix_home" PATH="$fix_bin:$PATH" "$tmode_start" 2>&1)" || tmode_out+=" failed"
  [[ "$tmode_out" == desktop ]] || tmode_report+=" [$tmode_case does not start: $tmode_out]"
  printf '# my line\n' >>"$tmode_start"
  sed -i 's/echo desktop/echo "newer desktop"/' "$fix_home/.config/lightxdm/$tmode_name-mydesk"
  tmode_check "$tmode_want" "$tmode_start.lightxdm-new" --update --non-interactive
  chmod 755 "$tmode_start"
  tmode_check "$tmode_want" "$tmode_start" --dotfile-updates accept
done
mkdir -p "$fix_dir/closed/home"
cp -R -- "$REPO_ROOT/dotfiles" "$fix_dir/closed/dotfiles"
chmod 600 "$fix_dir/closed/dotfiles/".{xinitrc,wayland-session}-*
for tmode_case in "i3 .xinitrc" "gnome .wayland-session"; do
  # shellcheck disable=SC2016  # expand inside the child shell
  tmode_out="$(HOME="$fix_dir/closed/home" bash -c 'source "$1/install.sh" && SCRIPT_DIR="$2" && copy_dotfiles "$3"' \
    _ "$REPO_ROOT" "$fix_dir/closed" "${tmode_case% *}" 2>&1)" || tmode_out+=" failed"
  tmode_got="$(stat -c %a -- "$fix_dir/closed/home/${tmode_case#* }" 2>/dev/null || true)"
  [[ "$tmode_got" == 755 ]] || tmode_report+=" [bundled $tmode_case: mode=$tmode_got out=$tmode_out]"
done
if [[ -z "$tmode_report" ]]; then
  pass "a custom template closed to other accounts gives a start file and a waiting update with mode 700, every other template 755"
else
  fail "start file mode by template:$tmode_report"
fi

# Password-less PAM auth rules before the keyring line note on --fix --dry-run and log WARNING on live --fix
# on a partial-keyring fixture; optional rules print nothing on either path.
fix_passwordless_case() (
  local mode="$1" want_msg="" out="" opt_out="" rc=0 opt_rc=0
  reset_fix_fixture plasma
  rm -f "$fix_etc/lightxdm/pam-keyring"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n%s\n' "$PAM_KWALLET_AUTH" >"$fix_etc/pam.d/login"
  printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$fix_etc/pam.d/system-local-login"
  want_msg="$fix_etc/pam.d/system-local-login: pam_fprintd.so (sufficient) can finish TTY1 login before pam_kwallet5.so gets the password; type the password at TTY1 to unlock it"
  : >"$fix_sudo_log"

  if [[ "$mode" == preview ]]; then
    out="$(run_fix_cmd --fix --dry-run 2>&1)" || rc=$?
    if [[ $rc -ne 0 || -s "$fix_sudo_log" || "$out" != *"  note: $want_msg"* ]] ||
      grep -Fq -- "$PAM_KWALLET_SESSION" "$fix_etc/pam.d/login"; then
      echo "sufficient --fix --dry-run failed (rc=$rc): $out"
      return 1
    fi
    printf '#%%PAM-1.0\nauth optional pam_fprintd.so\nauth required pam_unix.so\n' >"$fix_etc/pam.d/system-local-login"
    opt_out="$(run_fix_cmd --fix --dry-run 2>&1)" || opt_rc=$?
    if [[ $opt_rc -ne 0 || -s "$fix_sudo_log" ||
      "$opt_out" != *"$PAM_KWALLET_SESSION"* ||
      "$opt_out" == *"can finish TTY1 login before"* || "$opt_out" == *"pam_fprintd.so"* ]]; then
      echo "optional --fix --dry-run failed (rc=$opt_rc): $opt_out"
      return 1
    fi
    return 0
  fi

  out="$(run_fix_cmd --fix --non-interactive 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"WARNING: $want_msg."* ||
    "$out" != *"Doctor: PASS"* ||
    "$(cat "$fix_etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "kwallet" ]] ||
    ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$fix_etc/pam.d/login"; then
    echo "sufficient live --fix failed (rc=$rc): $out"
    return 1
  fi

  reset_fix_fixture plasma
  rm -f "$fix_etc/lightxdm/pam-keyring"
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n%s\n' "$PAM_KWALLET_AUTH" >"$fix_etc/pam.d/login"
  printf '#%%PAM-1.0\nauth optional pam_fprintd.so\nauth required pam_unix.so\n' >"$fix_etc/pam.d/system-local-login"
  opt_out="$(run_fix_cmd --fix --non-interactive 2>&1)" || opt_rc=$?
  if [[ $opt_rc -ne 0 || "$opt_out" != *"Doctor: PASS"* || "$opt_out" == *"warning(s)"* ||
    "$opt_out" == *"can finish TTY1 login before"* || "$opt_out" == *"pam_fprintd.so"* ||
    "$(cat "$fix_etc/lightxdm/pam-keyring" 2>/dev/null || true)" != "kwallet" ]] ||
    ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$fix_etc/pam.d/login"; then
    echo "optional live --fix failed (rc=$opt_rc): $opt_out"
    return 1
  fi
)
if fx_pwless_out="$(fix_passwordless_case preview 2>&1)"; then
  pass "--fix --dry-run notes sufficient pam_fprintd.so on partial keyring PAM (lib/pam.sh preview passwordless_hit block) and skips optional"
else
  fail "--fix --dry-run (lib/pam.sh preview passwordless_hit block): $fx_pwless_out"
fi
if fx_pwless_out="$(fix_passwordless_case live 2>&1)"; then
  pass "--fix warns on sufficient pam_fprintd.so while repairing partial keyring PAM (lib/pam.sh live passwordless_hit block) and skips optional"
else
  fail "--fix live (lib/pam.sh live passwordless_hit block): $fx_pwless_out"
fi

# PAM preview/status/--update/backup alignment with inspect_login_pam_path and symlinked/unsearchable PAM dirs.
pam_parity_case="$TMP_DIR/pam_parity"
mkdir -p "$pam_parity_case/bin" "$pam_parity_case/real_pamd" "$pam_parity_case/etc_sym" \
  "$pam_parity_case/home/.local/state/lightxdm" "$pam_parity_case/getty.d" "$pam_parity_case/lightxdm"
ln -s "$pam_parity_case/real_pamd" "$pam_parity_case/etc_sym/pam.d"
cat >"$pam_parity_case/bin/sudo" <<'EOF'
#!/usr/bin/env bash
umask 077
if [[ -n "${PAM_PARITY_PRIV:-}" && -d "$PAM_PARITY_PRIV" ]]; then
  chmod 755 -- "$PAM_PARITY_PRIV"
  "$@"
  rc=$?
  chmod 000 -- "$PAM_PARITY_PRIV"
  exit "$rc"
fi
"$@"
EOF
chmod +x "$pam_parity_case/bin/sudo"
pam_parity_ok=1
pam_parity_report=""

# Both optional PAM writers need an authentication rule in the existing login stack.
for stack_case in comments keyring-only session-only private-empty include module; do
  stack_dir="$pam_parity_case/$stack_case"
  mkdir -p "$stack_dir/pam.d"
  stack_login="$stack_dir/pam.d/login"
  stack_priv=""
  stack_configure=(configure_pam xfce)
  stack_problem="missing an active authentication rule"
  case "$stack_case" in
    comments) printf '%s\n' '#%PAM-1.0' '' '  # auth include system-local-login' >"$stack_login" ;;
    keyring-only) printf '%s\r\n' "$PAM_KWALLET_AUTH" '  -auth optional pam_gnome_keyring.so auto_start' 'session include system-local-login' >"$stack_login" ;;
    session-only)
      printf 'session include system-local-login\n' >"$stack_login"
      stack_configure=(configure_gnome_session_type gnome tester)
      ;;
    private-empty)
      : >"$stack_login"
      stack_priv="$stack_dir/pam.d"
      stack_problem=empty
      ;;
    include)
      printf '  @include system-local-login\n' >"$stack_login"
      printf 'auth required pam_unix.so\n' >"$stack_dir/pam.d/system-local-login"
      ;;
    module) printf '  -auth [success=1 default=ignore] pam_unix.so # local login\n' >"$stack_login" ;;
  esac
  cp "$stack_login" "$stack_dir/original"
  [[ -z "$stack_priv" ]] || chmod 000 "$stack_priv"
  stack_rc=0
  # shellcheck disable=SC2016
  stack_out="$(env PAM_PARITY_PRIV="$stack_priv" PATH="$pam_parity_case/bin:$PATH" LOGIN_FILE="$stack_login" \
    PAM_KEYRING_STATE="$stack_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$stack_dir/pam-base" GNOME_SESSION_TYPE_DEST="$stack_dir/gnome.conf" \
    bash -c 'source "$1/install.sh"; shift; "$@"' _ "$REPO_ROOT" "${stack_configure[@]}" 2>&1)" || stack_rc=$?
  [[ -z "$stack_priv" ]] || chmod 755 "$stack_priv"
  if [[ "$stack_case" == include || "$stack_case" == module ]]; then
    if [[ $stack_rc -eq 0 ]] && cmp -s "$stack_dir/original" "${stack_login}.lightxdm.bak" &&
      grep -Fxq "$PAM_GNOME_KEYRING_AUTH" "$stack_login"; then
      pass "configure_pam accepts the $stack_case authentication rule"
    else
      fail "configure_pam $stack_case authentication rule (status=$stack_rc, output=$stack_out)"
    fi
  elif [[ $stack_rc -ne 0 && "$stack_out" == *"$stack_login is $stack_problem"* && ! -e "${stack_login}.lightxdm.bak" &&
    ! -e "$stack_dir/pam-keyring" && ! -e "$stack_dir/pam-base" && ! -e "$stack_dir/gnome.conf" ]] && cmp -s "$stack_dir/original" "$stack_login"; then
    pass "${stack_configure[0]} rejects the $stack_case stack before backup or state writes"
  else
    fail "${stack_configure[0]} $stack_case login file (status=$stack_rc, output=$stack_out)"
  fi
done

# A missing login file recommends copying the backup only when it is a regular non-symlink file, including in a private PAM dir.
miss_bak_ok=1
miss_bak_report=""
for miss_scope in public private; do
  [[ "$miss_scope" != private || $EUID -ne 0 ]] || continue
  for miss_bak_kind in regular dir symlink; do
    miss_dir="$pam_parity_case/missing-$miss_scope-$miss_bak_kind"
    rm -rf -- "$miss_dir"
    mkdir -p -- "$miss_dir/pam.d"
    miss_login="$miss_dir/pam.d/login"
    miss_bak="${miss_login}.lightxdm.bak"
    printf '%s\n' '#%PAM-1.0' 'auth include system-local-login' >"$miss_dir/bak_target"
    case "$miss_bak_kind" in
      regular) cp -- "$miss_dir/bak_target" "$miss_bak" ;;
      dir) mkdir -p -- "$miss_bak" ;;
      symlink) ln -s -- "$miss_dir/bak_target" "$miss_bak" ;;
    esac
    miss_priv=""
    if [[ "$miss_scope" == private ]]; then
      miss_priv="$miss_dir/pam.d"
      chmod 000 -- "$miss_priv"
    fi
    miss_rc=0
    # shellcheck disable=SC2016
    miss_out="$(env PAM_PARITY_PRIV="$miss_priv" PATH="$pam_parity_case/bin:$PATH" LOGIN_FILE="$miss_login" \
      PAM_KEYRING_STATE="$miss_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$miss_dir/pam-base" \
      bash -c 'source "$1/install.sh" && configure_pam xfce' _ "$REPO_ROOT" 2>&1)" || miss_rc=$?
    [[ -z "$miss_priv" ]] || chmod 755 -- "$miss_priv"
    miss_want_hint="Restore it from the backup first: sudo cp $miss_bak $miss_login"
    if [[ $miss_rc -eq 0 || -e "$miss_login" ||
      "$miss_out" != *"ERROR: $miss_login is missing; lightXDM will not create it."* ]]; then
      miss_bak_ok=0
      miss_bak_report+=" [$miss_scope/$miss_bak_kind rc=$miss_rc out=$miss_out]"
    elif [[ "$miss_bak_kind" == regular && "$miss_out" != *"$miss_want_hint"* ]]; then
      miss_bak_ok=0
      miss_bak_report+=" [$miss_scope/regular missing restore hint: $miss_out]"
    elif [[ "$miss_bak_kind" != regular && "$miss_out" == *"sudo cp"* ]]; then
      miss_bak_ok=0
      miss_bak_report+=" [$miss_scope/$miss_bak_kind named bad backup: $miss_out]"
    fi
  done
done
if [[ $miss_bak_ok -eq 1 ]]; then
  pass "require_login_pam_file names a missing-login backup only for a regular non-symlink file"
else
  fail "require_login_pam_file backup hint:$miss_bak_report"
fi

# 1) Symlinked PAM dir supports login_file_replaced_by_package (.pacnew detection) and backup-based removals.
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pam_parity_case/stock_login"
printf '%s\n' '#%PAM-1.0' '# modified backup' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pam_parity_case/real_pamd/login.lightxdm.bak"
cp "$pam_parity_case/stock_login" "$pam_parity_case/real_pamd/login"
# shellcheck disable=SC2016
if ! env PATH="$pam_parity_case/bin:$STUB_BIN:$PATH" STUB_PACMAN_OWNER=pambase STUB_PACMAN_STOCK="$pam_parity_case/stock_login" \
  LOGIN_FILE="$pam_parity_case/etc_sym/pam.d/login" \
  PAM_LOGIN_BASE_STATE="$pam_parity_case/lightxdm/pam-login-base" \
  bash -c 'source "$1/install.sh" && login_file_replaced_by_package 1' _ "$REPO_ROOT"; then
  pam_parity_ok=0
  pam_parity_report+=" [login_file_replaced_by_package rejected symlinked pam.d]"
fi

# 2) Invalid/missing LOGIN_FILE across --status, --status --json, configure_pam preview, configure_gnome_session_type preview, and --update --dry-run.
mkdir -p "$pam_parity_case/bad_dir/login"
ln -s "$pam_parity_case/bad_dir/missing_target" "$pam_parity_case/bad_dir/broken_login"
for bad_login in "$pam_parity_case/bad_dir/login" "$pam_parity_case/bad_dir/broken_login"; do
  bad_tag="${bad_login##*/}"
  set +e
  bad_status_txt="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$bad_login" PAM_KEYRING_STATE="$pam_parity_case/lightxdm/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
    DM_STATE_FILE="$pam_parity_case/lightxdm/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$pam_parity_case/getty.d" \
    bash "$REPO_ROOT/install.sh" --status 2>&1)"
  bad_status_json="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$bad_login" PAM_KEYRING_STATE="$pam_parity_case/lightxdm/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
    DM_STATE_FILE="$pam_parity_case/lightxdm/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$pam_parity_case/getty.d" \
    bash "$REPO_ROOT/install.sh" --status --json 2>&1)"
  # shellcheck disable=SC2016
  bad_pam_prev="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" LOGIN_FILE="$bad_login" \
    bash -c 'source "$1/install.sh" && configure_pam gnome 1' _ "$REPO_ROOT" 2>&1)"
  bad_pam_rc=$?
  # shellcheck disable=SC2016
  bad_gnome_prev="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" LOGIN_FILE="$bad_login" \
    GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome testuser 1 1' _ "$REPO_ROOT" 2>&1)"
  bad_gnome_rc=$?
  set -e
  if [[ "$bad_status_txt" != *"invalid ("* ]] || ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["keyring_status"] == "invalid-login-file", d
assert d["pam"]["gnome_session_type"] == "invalid-login-file", d
' "$bad_status_json"; then
    pam_parity_ok=0
    pam_parity_report+=" [$bad_tag status/json mismatch: txt=$bad_status_txt json=$bad_status_json]"
  fi
  if [[ $bad_pam_rc -eq 0 || "$bad_pam_prev" != *"lightXDM will not create it"* ]]; then
    pam_parity_ok=0
    pam_parity_report+=" [$bad_tag configure_pam preview rc=$bad_pam_rc out=$bad_pam_prev]"
  fi
  if [[ $bad_gnome_rc -eq 0 || "$bad_gnome_prev" != *"lightXDM will not create it"* ]]; then
    pam_parity_ok=0
    pam_parity_report+=" [$bad_tag configure_gnome_session_type preview rc=$bad_gnome_rc out=$bad_gnome_prev]"
  fi
done

printf 'de=xfce\nno_packages=1\n' >"$pam_parity_case/home/.local/state/lightxdm/install-choices"
set +e
bad_upd_prev="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" \
  LOGIN_FILE="$pam_parity_case/bad_dir/broken_login" \
  PAM_KEYRING_STATE="$pam_parity_case/lightxdm/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$pam_parity_case/lightxdm/pam-login-base" \
  GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
  DM_STATE_FILE="$pam_parity_case/lightxdm/disabled-display-managers" \
  AUTOLOGIN_DROPIN_DIR="$pam_parity_case/getty.d" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
bad_upd_rc=$?
# shellcheck disable=SC2016
miss_gnome_prev="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" \
  LOGIN_FILE="$pam_parity_case/bad_dir/absent_login" \
  GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome testuser 1 1' _ "$REPO_ROOT" 2>&1)"
miss_gnome_rc=$?
# shellcheck disable=SC2016
miss_xfce_prev="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" \
  LOGIN_FILE="$pam_parity_case/bad_dir/absent_login" \
  GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce testuser 1 1' _ "$REPO_ROOT" 2>&1)"
set -e
if [[ $bad_upd_rc -eq 0 || "$bad_upd_prev" == *"--no-keyring"* || "$bad_upd_prev" != *"broken symlink"* ]]; then
  pam_parity_ok=0
  pam_parity_report+=" [broken symlink update preview rc=$bad_upd_rc out=$bad_upd_prev]"
fi
if [[ $miss_gnome_rc -ne 0 || "$miss_gnome_prev" != *"missing (installation would stop)"* ]] ||
  [[ "$miss_xfce_prev" == *"unknown (needs root)"* || "$miss_xfce_prev" != *"no GNOME configuration to remove"* ]]; then
  pam_parity_ok=0
  pam_parity_report+=" [missing gnome/xfce preview: rc=$miss_gnome_rc gnome=$miss_gnome_prev xfce=$miss_xfce_prev]"
fi

# 3) Unsearchable (chmod 000) PAM dir & symlinks into/through it (non-root checks).
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$pam_parity_case/priv_pamd" "$pam_parity_case/pub_pamd"
  cp "$pam_parity_case/stock_login" "$pam_parity_case/priv_pamd/login"
  ln -s "$pam_parity_case/priv_pamd/login" "$pam_parity_case/pub_pamd/login"
  ln -s "$pam_parity_case/priv_pamd" "$pam_parity_case/pub_pamd/sym_dir"
  chmod 000 "$pam_parity_case/priv_pamd"

  set +e
  sym_priv_status_json="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_parity_case/pub_pamd/login" \
    PAM_KEYRING_STATE="$pam_parity_case/lightxdm/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
    DM_STATE_FILE="$pam_parity_case/lightxdm/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$pam_parity_case/getty.d" \
    bash "$REPO_ROOT/install.sh" --status --json 2>&1)"
  # shellcheck disable=SC2016
  sym_priv_pam_prev="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_parity_case/pub_pamd/login" \
    bash -c 'source "$1/install.sh" && configure_pam xfce 1' _ "$REPO_ROOT" 2>&1)"
  sym_priv_upd_prev="$(env HOME="$pam_parity_case/home" USER=testuser PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_parity_case/pub_pamd/login" \
    PAM_KEYRING_STATE="$pam_parity_case/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_parity_case/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
    DM_STATE_FILE="$pam_parity_case/lightxdm/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$pam_parity_case/getty.d" \
    bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
  set -e
  if ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["keyring_status"] == "unknown-needs-root", d
assert d["pam"]["gnome_session_type"] == "unknown-needs-root", d
' "$sym_priv_status_json"; then
    pam_parity_ok=0
    pam_parity_report+=" [sym->priv_pamd status --json mismatch: $sym_priv_status_json]"
  fi
  if [[ "$sym_priv_pam_prev" != *"unknown (needs root)"* || "$sym_priv_pam_prev" == *"missing (installation would stop)"* ||
    "$sym_priv_pam_prev" == *"$PAM_GNOME_KEYRING_AUTH"* ]]; then
    pam_parity_ok=0
    pam_parity_report+=" [sym->priv_pamd configure_pam preview mismatch: $sym_priv_pam_prev]"
  fi
  if [[ "$sym_priv_upd_prev" == *"--no-keyring"* ]]; then
    pam_parity_ok=0
    pam_parity_report+=" [sym->priv_pamd --update --dry-run falsely passed --no-keyring: $sym_priv_upd_prev]"
  fi

  # Symlinked unsearchable PAM dir: configure_pam + configure_gnome_session_type preserves original backup,
  # xfce->plasma removes old keyring lines, legacy backup cannot overwrite real backup, and symlink backup is replaced.
  # shellcheck disable=SC2016
  env PAM_PARITY_PRIV="$pam_parity_case/priv_pamd" PATH="$pam_parity_case/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_parity_case/pub_pamd/sym_dir/login" \
    PAM_KEYRING_STATE="$pam_parity_case/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_parity_case/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
    AUTOLOGIN_DROPIN_DIR="$pam_parity_case/getty.d" \
    bash -c 'source "$1/install.sh" && configure_pam gnome && configure_gnome_session_type gnome testuser' _ "$REPO_ROOT" >/dev/null 2>&1 || {
    pam_parity_ok=0
    pam_parity_report+=" [sym_dir->priv_pamd gnome configure failed]"
  }
  # shellcheck disable=SC2016
  env PAM_PARITY_PRIV="$pam_parity_case/priv_pamd" PATH="$pam_parity_case/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_parity_case/pub_pamd/sym_dir/login" \
    PAM_KEYRING_STATE="$pam_parity_case/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_parity_case/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
    AUTOLOGIN_DROPIN_DIR="$pam_parity_case/getty.d" \
    bash -c 'source "$1/install.sh" && configure_pam plasma && configure_gnome_session_type plasma testuser' _ "$REPO_ROOT" >/dev/null 2>&1 || {
    pam_parity_ok=0
    pam_parity_report+=" [sym_dir->priv_pamd plasma switch failed]"
  }
  chmod 755 "$pam_parity_case/priv_pamd"
  if ! cmp -s "$pam_parity_case/priv_pamd/login.lightxdm.bak" "$pam_parity_case/stock_login" ||
    grep -q 'pam_gnome_keyring\.so' "$pam_parity_case/priv_pamd/login" ||
    ! grep -q 'pam_kwallet5\.so' "$pam_parity_case/priv_pamd/login" ||
    grep -q 'GNOME on TTY1' "$pam_parity_case/priv_pamd/login"; then
    pam_parity_ok=0
    pam_parity_report+=" [sym_dir->priv_pamd backup or switch state wrong: login=$(cat "$pam_parity_case/priv_pamd/login") bak=$(cat "$pam_parity_case/priv_pamd/login.lightxdm.bak" 2>/dev/null || echo MISSING)]"
  fi

  # Pre-existing symlinked backup inside symlinked unsearchable dir is replaced safely without clobbering target; legacy backup is not preferred over real backup.
  printf 'poison\n' >"$pam_parity_case/poison_bak"
  printf 'legacy_decoy\n' >"$pam_parity_case/priv_pamd/login.lightxde.bak.1751000000"
  ln -sf "$pam_parity_case/poison_bak" "$pam_parity_case/priv_pamd/login.lightxdm.bak"
  cp "$pam_parity_case/stock_login" "$pam_parity_case/priv_pamd/login"
  chmod 000 "$pam_parity_case/priv_pamd"
  # shellcheck disable=SC2016
  env PAM_PARITY_PRIV="$pam_parity_case/priv_pamd" PATH="$pam_parity_case/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_parity_case/pub_pamd/sym_dir/login" \
    PAM_LOGIN_BASE_STATE="$pam_parity_case/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$pam_parity_case/lightxdm/gnome-session-type.conf" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome testuser' _ "$REPO_ROOT" >/dev/null 2>&1 || {
    pam_parity_ok=0
    pam_parity_report+=" [sym_dir->priv_pamd gnome symlink backup cleanup failed]"
  }
  chmod 755 "$pam_parity_case/priv_pamd"
  if [[ -L "$pam_parity_case/priv_pamd/login.lightxdm.bak" ]] ||
    ! cmp -s "$pam_parity_case/priv_pamd/login.lightxdm.bak" "$pam_parity_case/stock_login" ||
    [[ "$(cat "$pam_parity_case/poison_bak")" != "poison" ]]; then
    pam_parity_ok=0
    pam_parity_report+=" [sym_dir->priv_pamd symlink backup not replaced safely]"
  fi

  # Real backup + legacy backup together in unsearchable dir: configure_pam preserves real backup and removes old keyring lines cleanly.
  chmod 000 "$pam_parity_case/priv_pamd"
  # shellcheck disable=SC2016
  env PAM_PARITY_PRIV="$pam_parity_case/priv_pamd" PATH="$pam_parity_case/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_parity_case/pub_pamd/sym_dir/login" \
    PAM_KEYRING_STATE="$pam_parity_case/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_parity_case/lightxdm/pam-login-base" \
    AUTOLOGIN_DROPIN_DIR="$pam_parity_case/getty.d" \
    bash -c 'source "$1/install.sh" && configure_pam plasma && configure_pam xfce' _ "$REPO_ROOT" >/dev/null 2>&1 || {
    pam_parity_ok=0
    pam_parity_report+=" [sym_dir->priv_pamd plasma->xfce switch with legacy decoy failed]"
  }
  chmod 755 "$pam_parity_case/priv_pamd"
  if ! cmp -s "$pam_parity_case/priv_pamd/login.lightxdm.bak" "$pam_parity_case/stock_login" ||
    grep -q 'pam_kwallet5\.so' "$pam_parity_case/priv_pamd/login" ||
    ! grep -q 'pam_gnome_keyring\.so' "$pam_parity_case/priv_pamd/login"; then
    pam_parity_ok=0
    pam_parity_report+=" [sym_dir->priv_pamd legacy decoy clobbered real backup or kwallet left behind]"
  fi
fi

if [[ $pam_parity_ok -eq 1 ]]; then
  pass "PAM preview, status, --update, and backup guards align with inspect_login_pam_path and symlinked/unsearchable PAM dirs"
else
  fail "PAM parity checks:$pam_parity_report"
fi

if [[ $EUID -ne 0 ]]; then
  auto_priv_case="$TMP_DIR/auto_priv_login"
  mkdir -p "$auto_priv_case/bin" "$auto_priv_case/getty.d" "$auto_priv_case/priv_pamd" "$auto_priv_case/pub_pamd" \
    "$auto_priv_case/home/.local/state/lightxdm" "$auto_priv_case/lightxdm"
  cat >"$auto_priv_case/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && -n "${2:-}" ]]; then
  printf '%s:x:1000:1000::/home/%s:/bin/bash\n' "$2" "$2"
  exit 0
fi
exit 2
EOF
  chmod +x "$auto_priv_case/bin/getent"
  cat >"$auto_priv_case/getty.d/override.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM
EOF
  printf '%s\n' '#%PAM-1.0' 'auth optional pam_gnome_keyring.so' >"$auto_priv_case/priv_pamd/login"
  ln -s "$auto_priv_case/priv_pamd/login" "$auto_priv_case/pub_pamd/login"
  chmod 000 "$auto_priv_case/priv_pamd"

  set +e
  auto_direct_out="$(env PATH="$auto_priv_case/bin:$PATH" OVERRIDE_DIR="$auto_priv_case/getty.d" LOGIN_FILE="$auto_priv_case/priv_pamd/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
  auto_direct_rc=$?
  auto_sym_out="$(env PATH="$auto_priv_case/bin:$PATH" OVERRIDE_DIR="$auto_priv_case/getty.d" LOGIN_FILE="$auto_priv_case/pub_pamd/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
  auto_sym_rc=$?
  auto_miss_out="$(env PATH="$auto_priv_case/bin:$PATH" OVERRIDE_DIR="$auto_priv_case/getty.d" LOGIN_FILE="$auto_priv_case/pub_pamd/missing_login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
  auto_miss_rc=$?
  auto_sym_json="$(env HOME="$auto_priv_case/home" USER=testuser PATH="$auto_priv_case/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$auto_priv_case/pub_pamd/login" PAM_KEYRING_STATE="$auto_priv_case/lightxdm/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$auto_priv_case/lightxdm/gnome-session-type.conf" \
    DM_STATE_FILE="$auto_priv_case/lightxdm/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$auto_priv_case/getty.d" \
    bash "$REPO_ROOT/install.sh" --status --json 2>&1)"
  set -e
  chmod 755 "$auto_priv_case/priv_pamd"

  if [[ $auto_direct_rc -eq 0 && "$auto_direct_out" == *"enabled for testuser"* &&
    "$auto_direct_out" == *"Note: cannot read $auto_priv_case/priv_pamd/login; for an exact result, run: sudo $CMD_AUTOLOGIN --status"* &&
    "$auto_direct_out" != *"Permission denied"* &&
    "$auto_direct_out" != *"autologin account"* &&
    $auto_sym_rc -eq 0 && "$auto_sym_out" == *"enabled for testuser"* &&
    "$auto_sym_out" == *"Note: cannot read $auto_priv_case/pub_pamd/login; for an exact result, run: sudo $CMD_AUTOLOGIN --status"* &&
    "$auto_sym_out" != *"autologin account"* &&
    $auto_miss_rc -eq 0 && "$auto_miss_out" != *"Note: cannot read"* &&
    "$auto_miss_out" != *"autologin account"* &&
    "$auto_sym_json" != *"autologin account"* ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["autologin"]["state"] == "enabled", d
assert d["pam"]["keyring_status"] == "unknown-needs-root", d
assert any("cannot read " in n and "pub_pamd/login" in n for n in d["autologin"]["notes"]), d
' "$auto_sym_json"; then
    pass "enable-autologin.sh --status warns when LOGIN_FILE sits behind or symlinks into an unsearchable dir"
  else
    fail "enable-autologin.sh unsearchable LOGIN_FILE status (direct=$auto_direct_rc:$auto_direct_out | sym=$auto_sym_rc:$auto_sym_out | miss=$auto_miss_rc:$auto_miss_out | json=$auto_sym_json)"
  fi
fi

# User state directories created under umask 002 end up 0700 so the login crash-loop guard
# accepts them; pre-existing directories are closed to other accounts, which could hold the lock the login
# file takes on them; unsafe XDG_STATE_HOME is never remembered.
state_umask_dir="$TMP_DIR/state_dir_umask"
state_umask_report="$state_umask_dir/report"
mkdir -p "$state_umask_dir/bin"
cat >"$state_umask_dir/bin/tty" <<'EOF'
#!/usr/bin/env bash
printf '/dev/tty1\n'
EOF
cat >"$state_umask_dir/bin/startx" <<'EOF'
#!/usr/bin/env bash
printf 'startx\n' >>"$HOME/launch.log"
EOF
chmod +x "$state_umask_dir/bin/tty" "$state_umask_dir/bin/startx"
ln -s "$READY_LOGINCTL" "$state_umask_dir/bin/"
: >"$state_umask_report"

if (
  umask 002
  # 1. Fresh state directories created by each writer under umask 002 are mode 0700,
  # and dotfiles/.bash_profile writes the persistent crash-loop counter there instead of skipping it.
  for writer in dotfile choices hook default; do
    case_home="$state_umask_dir/$writer/home"
    case_rt="$state_umask_dir/$writer/runtime"
    mkdir -p "$case_home"
    mkdir -m 700 "$case_rt"
    cp "$REPO_ROOT/dotfiles/.bash_profile" "$case_home/.bash_profile"
    export HOME="$case_home"
    if [[ "$writer" == default ]]; then
      unset XDG_STATE_HOME
      case_state="$case_home/.local/state"
    else
      case_state="$state_umask_dir/$writer/xdg/state"
      export XDG_STATE_HOME="$case_state"
    fi
    case "$writer" in
      dotfile | default)
        record_dotfile "$case_home/.bash_profile" >/dev/null 2>&1 || {
          printf 'writer %s failed\n' "$writer" >"$state_umask_report"
          exit 1
        }
        ;;
      choices)
        save_install_choices i3 1 >/dev/null 2>&1 || {
          printf 'writer %s failed\n' "$writer" >"$state_umask_report"
          exit 1
        }
        ;;
      hook)
        record_shell_hook "custom/.zprofile" >/dev/null 2>&1 || {
          printf 'writer %s failed\n' "$writer" >"$state_umask_report"
          exit 1
        }
        ;;
    esac
    dir_mode="$(stat -c '%a' -- "$case_state/lightxdm" 2>/dev/null || true)"
    if [[ "$dir_mode" != "700" ]]; then
      printf '%s created state dir with mode %s (expected 700)\n' "$writer" "$dir_mode" >"$state_umask_report"
      exit 1
    fi
    if [[ "$writer" == default ]]; then
      if [[ -e "$case_home/.lightxdm-state-home" || -L "$case_home/.lightxdm-state-home" ]]; then
        printf 'default writer unexpectedly created .lightxdm-state-home\n' >"$state_umask_report"
        exit 1
      fi
    elif [[ ! -f "$case_home/.lightxdm-state-home" || "$(<"$case_home/.lightxdm-state-home")" != "$case_state" ]]; then
      printf '%s did not remember safe XDG_STATE_HOME\n' "$writer" >"$state_umask_report"
      exit 1
    fi
    # Include a valid XDG_RUNTIME_DIR too, so a refused persistent directory would silently
    # fall back to the runtime counter instead of writing startx-attempts.
    env_args=(HOME="$case_home" XDG_RUNTIME_DIR="$case_rt" PATH="$state_umask_dir/bin:/usr/bin:/bin" TERM=dumb)
    [[ "$writer" == default ]] || env_args+=(XDG_STATE_HOME="$case_state")
    launch_rc=0
    # shellcheck disable=SC2016 # expanded inside the isolated child shell
    env -i "${env_args[@]}" bash -iu -c '
      exec 2>"$HOME/profile.err"
      PATH=$2
      : >"$HOME/launch.log"
      source "$1"
    ' bash "$HERMETIC_BASH_PROFILE" "$state_umask_dir/bin:/usr/bin:/bin" >/dev/null 2>&1 || launch_rc=$?
    attempts_file="$case_state/lightxdm/startx-attempts"
    if [[ $launch_rc -ne 0 || ! -f "$case_home/launch.log" || "$(<"$case_home/launch.log")" != "startx" ||
      -s "$case_home/profile.err" || ! -s "$attempts_file" || -e "$case_rt/lightxdm-startx-attempts" ]]; then
      printf '%s launcher counter check failed (rc=%s log=%s err=%s persistent=%s rt=%s)\n' \
        "$writer" "$launch_rc" "$(cat "$case_home/launch.log" 2>/dev/null || true)" \
        "$(cat "$case_home/profile.err" 2>/dev/null || true)" \
        "$(cat "$attempts_file" 2>/dev/null || echo MISSING)" \
        "$(cat "$case_rt/lightxdm-startx-attempts" 2>/dev/null || echo absent)" >"$state_umask_report"
      exit 1
    fi
  done

  # 2. Each of the three writers closes a pre-existing lightxdm state directory to other accounts.
  keep_home="$state_umask_dir/keep/home"
  keep_state="$state_umask_dir/keep/state"
  mkdir -p "$keep_home" "$keep_state/lightxdm"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$keep_home/.bash_profile"
  export HOME="$keep_home" XDG_STATE_HOME="$keep_state"
  keep_mode=""
  chmod 755 -- "$keep_state/lightxdm"
  record_dotfile "$keep_home/.bash_profile" >/dev/null 2>&1 || {
    printf 'keep record_dotfile failed\n' >"$state_umask_report"
    exit 1
  }
  keep_mode+="$(stat -c '%a' -- "$keep_state/lightxdm") "
  chmod 755 -- "$keep_state/lightxdm"
  save_install_choices i3 1 >/dev/null 2>&1 || {
    printf 'keep save_install_choices failed\n' >"$state_umask_report"
    exit 1
  }
  keep_mode+="$(stat -c '%a' -- "$keep_state/lightxdm") "
  chmod 755 -- "$keep_state/lightxdm"
  record_shell_hook "custom/.zprofile" >/dev/null 2>&1 || {
    printf 'keep record_shell_hook failed\n' >"$state_umask_report"
    exit 1
  }
  keep_mode+="$(stat -c '%a' -- "$keep_state/lightxdm")"
  if [[ "$keep_mode" != "700 700 700" || ! -f "$keep_state/lightxdm/installed-dotfiles" ||
    ! -f "$keep_state/lightxdm/install-choices" || ! -f "$keep_state/lightxdm/installed-shell-hooks" ]]; then
    printf 'existing state dir left open or records missing (modes=%s)\n' "$keep_mode" >"$state_umask_report"
    exit 1
  fi

  # 3. Unsafe XDG_STATE_HOME (symlink root, file root, symlinked lightxdm dir) is never recorded
  # in ~/.lightxdm-state-home, while a safe custom XDG_STATE_HOME is still remembered for default hooks.
  mkdir -p "$state_umask_dir/unsafe/target" "$state_umask_dir/unsafe/real_root"
  ln -s "$state_umask_dir/unsafe/target" "$state_umask_dir/unsafe/sym_root"
  printf 'not a dir\n' >"$state_umask_dir/unsafe/file_root"
  ln -s "$state_umask_dir/unsafe/target" "$state_umask_dir/unsafe/real_root/lightxdm"
  for unsafe_kind in sym_root file_root real_root; do
    unsafe_home="$state_umask_dir/unsafe/home_$unsafe_kind"
    mkdir -p "$unsafe_home"
    cp "$REPO_ROOT/dotfiles/.bash_profile" "$unsafe_home/.bash_profile"
    export HOME="$unsafe_home" XDG_STATE_HOME="$state_umask_dir/unsafe/$unsafe_kind"
    record_shell_hook ".zprofile" >/dev/null 2>&1 || true
    record_shell_hook "custom/.zprofile" >/dev/null 2>&1 || true
    record_dotfile "$unsafe_home/.bash_profile" >/dev/null 2>&1 || true
    save_install_choices i3 1 >/dev/null 2>&1 || true
    write_install_pending i3 0 >/dev/null 2>&1 || true
    if [[ -e "$unsafe_home/.lightxdm-state-home" || -L "$unsafe_home/.lightxdm-state-home" ]]; then
      printf 'unsafe %s was recorded in .lightxdm-state-home (%s)\n' \
        "$unsafe_kind" "$(cat "$unsafe_home/.lightxdm-state-home" 2>/dev/null || true)" >"$state_umask_report"
      exit 1
    fi
  done
  if [[ -e "$state_umask_dir/unsafe/target/lightxdm" || -e "$state_umask_dir/unsafe/target/installed-shell-hooks" ||
    -e "$state_umask_dir/unsafe/target/installed-dotfiles" || -e "$state_umask_dir/unsafe/target/install-choices" ||
    -e "$state_umask_dir/unsafe/target/install-pending" ]]; then
    printf 'unsafe symlink target was written to\n' >"$state_umask_report"
    exit 1
  fi

  safe_def_home="$state_umask_dir/safe_default/home"
  safe_def_state="$state_umask_dir/safe_default/state"
  mkdir -p "$safe_def_home"
  export HOME="$safe_def_home" XDG_STATE_HOME="$safe_def_state"
  record_shell_hook ".zprofile" >/dev/null 2>&1 || {
    printf 'safe default hook failed\n' >"$state_umask_report"
    exit 1
  }
  if [[ ! -f "$safe_def_home/.lightxdm-state-home" || "$(<"$safe_def_home/.lightxdm-state-home")" != "$safe_def_state" ||
    -e "$safe_def_state/lightxdm/installed-shell-hooks" ]]; then
    printf 'safe default hook did not record safe XDG_STATE_HOME\n' >"$state_umask_report"
    exit 1
  fi
); then
  pass "user state dir is created 0700 under umask 002 for crash-loop counter, an existing one is closed to other accounts, and unsafe XDG_STATE_HOME is never remembered"
else
  fail "user state dir umask 002 / safety ($(<"$state_umask_report"))"
fi

# --- install.sh --setup-gpg auto: prefer saved keyring choice over pam-keyring state (including empty saved_de) ---
gpg_auto_dir="$TMP_DIR/gpg_auto_saved_keyring"
gpg_auto_home="$gpg_auto_dir/home"
gpg_auto_state="$gpg_auto_home/.local/state"
gpg_auto_etc="$gpg_auto_dir/etc"
gpg_auto_bin="$gpg_auto_dir/bin"
mkdir -p "$gpg_auto_state/lightxdm" "$gpg_auto_etc/lightxdm" "$gpg_auto_etc/pam.d" "$gpg_auto_bin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$gpg_auto_bin/pinentry-gnome3"
printf '#!/usr/bin/env bash\nexit 0\n' >"$gpg_auto_bin/pinentry-qt"
cat >"$gpg_auto_bin/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-T" ]]; then
  # Like pacman, name each package that is not there.
  rc=0
  for name in "${@:3}"; do
    [[ "$name" == "${FAKE_PACMAN_PKG:-}" ]] || { echo "$name"; rc=127; }
  done
  exit $rc
fi
exit 1
EOF
chmod +x "$gpg_auto_bin/pinentry-gnome3" "$gpg_auto_bin/pinentry-qt" "$gpg_auto_bin/pacman"
printf '#%%PAM-1.0\n' >"$gpg_auto_etc/pam.d/login"

run_gpg_auto_cmd() {
  env -u SUDO_USER -u GNUPGHOME \
    PATH="$gpg_auto_bin:$PATH" \
    HOME="$gpg_auto_home" \
    USER="testuser" \
    XDG_STATE_HOME="$gpg_auto_state" \
    LOGIN_FILE="$gpg_auto_etc/pam.d/login" \
    PAM_KEYRING_STATE="$gpg_auto_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$gpg_auto_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$gpg_auto_etc/lightxdm/disabled-display-managers" \
    GNOME_SESSION_TYPE_DEST="$gpg_auto_etc/lightxdm/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$gpg_auto_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$gpg_auto_etc/systemd/system/getty@tty1.service.d" \
    SYSTEMD_RUN_DIR="$gpg_auto_dir/run/systemd" \
    PINENTRY_GNOME_BIN="$gpg_auto_bin/pinentry-gnome3" \
    PINENTRY_QT_BIN="$gpg_auto_bin/pinentry-qt" \
    bash "$REPO_ROOT/install.sh" "$@"
}

gpg_auto_ok=1
gpg_auto_report=""
gpg_auto_choices="$gpg_auto_state/lightxdm/install-choices"
gpg_auto_pam_state="$gpg_auto_etc/lightxdm/pam-keyring"

# 1. Saved kwallet choice beats a gnome pam-keyring record (custom saved_de and empty saved_de)
printf 'de=sway\nkeyring=kwallet\n' >"$gpg_auto_choices"
printf 'gnome\n' >"$gpg_auto_pam_state"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (kwallet):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [saved-kwallet-custom-de rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

printf 'keyring=kwallet\n' >"$gpg_auto_choices"
printf 'gnome\n' >"$gpg_auto_pam_state"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (kwallet):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [saved-kwallet-empty-de rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

# 2. Saved gnome choice beats a kwallet pam-keyring record (custom saved_de and empty saved_de)
printf 'de=sway\nkeyring=gnome\n' >"$gpg_auto_choices"
printf 'kwallet\n' >"$gpg_auto_pam_state"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (gnome):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [saved-gnome-custom-de rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

printf 'keyring=gnome\n' >"$gpg_auto_choices"
printf 'kwallet\n' >"$gpg_auto_pam_state"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (gnome):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [saved-gnome-empty-de rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

# 3. Built-in saved desktop still selects its fixed backend; no saved keyring falls back to pam-keyring, PAM lines, then Plasma detection
printf 'de=plasma\n' >"$gpg_auto_choices"
printf 'gnome\n' >"$gpg_auto_pam_state"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (kwallet):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [saved-plasma-beats-pam rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

printf 'de=sway\n' >"$gpg_auto_choices"
printf 'kwallet\n' >"$gpg_auto_pam_state"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (kwallet):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [fallback-pam-state-custom-de rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

rm -f "$gpg_auto_choices"
printf 'gnome\n' >"$gpg_auto_pam_state"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (gnome):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [fallback-pam-state-no-choices-gnome rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

printf 'kwallet\n' >"$gpg_auto_pam_state"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (kwallet):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [fallback-pam-state-no-choices-kwallet rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

rm -f "$gpg_auto_pam_state"
printf '#%%PAM-1.0\nauth       [default=ignore]   pam_kwallet5.so\n' >"$gpg_auto_etc/pam.d/login"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (kwallet):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [fallback-pam-login-kwallet rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

printf 'keyring=gnome\n' >"$gpg_auto_choices"
gpg_auto_rc=0
gpg_auto_out="$(run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (gnome):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [saved-gnome-beats-pam-login rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

printf '#%%PAM-1.0\n' >"$gpg_auto_etc/pam.d/login"
printf 'de=sway\n' >"$gpg_auto_choices"
gpg_auto_rc=0
gpg_auto_out="$(FAKE_PACMAN_PKG=plasma-desktop run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (gnome):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [custom-de-no-pacman-guess rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

rm -f "$gpg_auto_choices"
gpg_auto_rc=0
gpg_auto_out="$(FAKE_PACMAN_PKG=plasma-desktop run_gpg_auto_cmd --setup-gpg auto --dry-run 2>&1)" || gpg_auto_rc=$?
if [[ $gpg_auto_rc -ne 0 || "$gpg_auto_out" != *"GPG configuration (kwallet):"* ]]; then
  gpg_auto_ok=0
  gpg_auto_report+=" [no-choices-pacman-plasma rc=$gpg_auto_rc out=$gpg_auto_out]"
fi

if [[ $gpg_auto_ok -eq 1 ]]; then
  pass "install.sh --setup-gpg auto prefers saved keyring choice over pam-keyring state and preserves fallback order"
else
  fail "install.sh --setup-gpg auto saved keyring priority:$gpg_auto_report"
fi

run_gpg_auto_case() {
  local fake_pkg="$1"
  shift
  : >"$out_f"
  : >"$err_f"
  rc=0
  env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u GNUPGHOME \
    PATH="$bin:$PATH" \
    HOME="$home" \
    USER="testuser" \
    XDG_STATE_HOME="$state" \
    FAKE_PACMAN_PKG="$fake_pkg" \
    LOGIN_FILE="$login_file" \
    PAM_KEYRING_STATE="$pam_state" \
    PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
    GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$etc/systemd/system/getty@tty1.service.d" \
    SYSTEMD_RUN_DIR="$root/run/systemd" \
    PINENTRY_GNOME_BIN="$bin/pinentry-gnome3" \
    PINENTRY_QT_BIN="$bin/pinentry-qt" \
    bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
  out="$(<"$out_f")"
  err="$(<"$err_f")"
}

# Built-in DE in install-choices overrides a conflicting keyring= entry (and conflicting PAM/pacman state),
# while a custom DE still honors its saved keyring= entry.
gpg_auto_builtin_conflict_case() (
  local root="$TMP_DIR/gpg_auto_builtin_conflict"
  local home="$root/home" state="$root/home/.local/state" etc="$root/etc" bin="$root/bin"
  local choices="$root/home/.local/state/lightxdm/install-choices"
  local pam_state="$root/etc/lightxdm/pam-keyring" login_file="$root/etc/pam.d/login"
  local out_f="$root/stdout" err_f="$root/stderr" out="" err="" rc=0
  local choices_before="" choices_text="" de="" expected_out=""

  rm -rf -- "$root"
  mkdir -p "$state/lightxdm" "$etc/lightxdm" "$etc/pam.d" "$bin" || return 1
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/pinentry-gnome3" || return 1
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/pinentry-qt" || return 1
  cat >"$bin/pacman" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == "-T" ]]; then
  # Like pacman, name each package that is not there.
  rc=0
  for name in "${@:3}"; do
    [[ "$name" == "${FAKE_PACMAN_PKG:-}" ]] || { echo "$name"; rc=127; }
  done
  exit $rc
fi
exit 1
EOF
  chmod +x "$bin/pinentry-gnome3" "$bin/pinentry-qt" "$bin/pacman" || return 1

  # 1. Built-in plasma with conflicting keyring=gnome (in both key orders) resolves to kwallet
  # even when pam-keyring, PAM login lines, and pacman detection all point to gnome.
  printf 'gnome\n' >"$pam_state" || return 1
  printf '#%%PAM-1.0\nauth       [default=ignore]   pam_gnome_keyring.so\n' >"$login_file" || return 1
  expected_out="GPG configuration (kwallet): would create $home/.gnupg/gpg-agent.conf ($bin/pinentry-qt)"

  for choices_text in $'de=plasma\nkeyring=gnome\n' $'keyring=gnome\nde=plasma\n'; do
    printf '%s' "$choices_text" >"$choices" || return 1
    choices_before="$(sha256sum -- "$choices")" || return 1
    run_gpg_auto_case xfce4-session --setup-gpg auto --dry-run
    if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_out" || -e "$home/.gnupg" ]] ||
      [[ "$(sha256sum -- "$choices" 2>/dev/null)" != "$choices_before" ]]; then
      echo "plasma conflict ($choices_text): rc=$rc out=$out err=$err"
      return 1
    fi
  done

  # 2. Every built-in gnome-keyring DE with conflicting keyring=kwallet resolves to gnome
  # even when pam-keyring, PAM login lines, and pacman detection all point to kwallet/plasma.
  printf 'kwallet\n' >"$pam_state" || return 1
  printf '#%%PAM-1.0\nauth       [default=ignore]   pam_kwallet5.so\n' >"$login_file" || return 1
  expected_out="GPG configuration (gnome): would create $home/.gnupg/gpg-agent.conf ($bin/pinentry-gnome3)"

  for de in gnome xfce lxqt lxde mate cinnamon budgie i3; do
    printf 'de=%s\nkeyring=kwallet\n' "$de" >"$choices" || return 1
    choices_before="$(sha256sum -- "$choices")" || return 1
    run_gpg_auto_case plasma-desktop --setup-gpg auto --dry-run
    if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_out" || -e "$home/.gnupg" ]] ||
      [[ "$(sha256sum -- "$choices" 2>/dev/null)" != "$choices_before" ]]; then
      echo "$de conflict: rc=$rc out=$out err=$err"
      return 1
    fi
  done

  # 3. Control: a custom DE still uses its saved keyring= entry over conflicting pam-keyring state.
  printf 'gnome\n' >"$pam_state" || return 1
  printf '#%%PAM-1.0\n' >"$login_file" || return 1
  printf 'de=sway\nkeyring=kwallet\n' >"$choices" || return 1
  run_gpg_auto_case "" --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" ||
    "$out" != "GPG configuration (kwallet): would create $home/.gnupg/gpg-agent.conf ($bin/pinentry-qt)" ||
    -e "$home/.gnupg" ]]; then
    echo "custom sway kwallet control: rc=$rc out=$out err=$err"
    return 1
  fi

  printf 'kwallet\n' >"$pam_state" || return 1
  printf 'de=sway\nkeyring=gnome\n' >"$choices" || return 1
  run_gpg_auto_case "" --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" ||
    "$out" != "GPG configuration (gnome): would create $home/.gnupg/gpg-agent.conf ($bin/pinentry-gnome3)" ||
    -e "$home/.gnupg" ]]; then
    echo "custom sway gnome control: rc=$rc out=$out err=$err"
    return 1
  fi
)
if output="$(gpg_auto_builtin_conflict_case 2>&1)"; then
  pass "install.sh --setup-gpg auto ignores conflicting keyring= for built-in DEs while honoring it for custom DEs"
else
  fail "install.sh --setup-gpg auto built-in DE conflicting keyring= resolution (output=$output)"
fi

# Symlinked regular LOGIN_FILE targets are inspected by --setup-gpg auto; dangling and non-regular
# targets are ignored, and saved-choice / pam-keyring state precedence is unchanged.
gpg_auto_symlinked_login_file_case() (
  local root="$TMP_DIR/gpg_auto_symlinked_login_file"
  local home="$root/home" state="$root/home/.local/state" etc="$root/etc" bin="$root/bin"
  local choices="$root/home/.local/state/lightxdm/install-choices"
  local pam_state="$root/etc/lightxdm/pam-keyring"
  local login_file="$root/etc/pam.d/login"
  local login_target="$root/etc/pam.d/login.real"
  local login_dir="$root/etc/pam.d/login.dir"
  local out_f="$root/stdout" err_f="$root/stderr" out="" err="" rc=0
  local expected_kwallet="" expected_gnome=""

  rm -rf -- "$root"
  mkdir -p "$state/lightxdm" "$etc/lightxdm" "$etc/pam.d" "$bin" "$login_dir" || return 1
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/pinentry-gnome3" || return 1
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/pinentry-qt" || return 1
  cat >"$bin/pacman" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == "-T" ]]; then
  # Like pacman, name each package that is not there.
  rc=0
  for name in "${@:3}"; do
    [[ "$name" == "${FAKE_PACMAN_PKG:-}" ]] || { echo "$name"; rc=127; }
  done
  exit $rc
fi
exit 1
EOF
  chmod +x "$bin/pinentry-gnome3" "$bin/pinentry-qt" "$bin/pacman" || return 1

  expected_kwallet="GPG configuration (kwallet): would create $home/.gnupg/gpg-agent.conf ($bin/pinentry-qt)"
  expected_gnome="GPG configuration (gnome): would create $home/.gnupg/gpg-agent.conf ($bin/pinentry-gnome3)"

  # 1. Symlinked regular LOGIN_FILE holding pam_kwallet5.so resolves to kwallet with no saved choices or pam-keyring state.
  rm -f -- "$choices" "$pam_state" "$login_file" || return 1
  printf '#%%PAM-1.0\nauth       [default=ignore]   pam_kwallet5.so\n' >"$login_target" || return 1
  ln -s "$login_target" "$login_file" || return 1
  run_gpg_auto_case "" --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_kwallet" || -e "$home/.gnupg" ]]; then
    echo "symlinked kwallet LOGIN_FILE: rc=$rc out=$out err=$err"
    return 1
  fi

  # 2. Relative symlinked regular LOGIN_FILE holding pam_gnome_keyring.so resolves to gnome even when pacman sees Plasma.
  rm -f -- "$login_file" || return 1
  printf '#%%PAM-1.0\nauth       [default=ignore]   pam_gnome_keyring.so\n' >"$login_target" || return 1
  ln -s login.real "$login_file" || return 1
  run_gpg_auto_case plasma-desktop --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_gnome" || -e "$home/.gnupg" ]]; then
    echo "symlinked gnome LOGIN_FILE: rc=$rc out=$out err=$err"
    return 1
  fi

  # 3. Dangling LOGIN_FILE symlink is ignored and falls through (default gnome, or pacman Plasma detection).
  rm -f -- "$login_file" || return 1
  ln -s "$etc/pam.d/missing-login-target" "$login_file" || return 1
  run_gpg_auto_case "" --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_gnome" || -e "$home/.gnupg" ]]; then
    echo "dangling LOGIN_FILE default: rc=$rc out=$out err=$err"
    return 1
  fi
  run_gpg_auto_case plasma-desktop --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_kwallet" || -e "$home/.gnupg" ]]; then
    echo "dangling LOGIN_FILE pacman fallback: rc=$rc out=$out err=$err"
    return 1
  fi

  # 4. Symlink to a non-regular target (directory) is ignored and falls through.
  rm -f -- "$login_file" || return 1
  ln -s "$login_dir" "$login_file" || return 1
  run_gpg_auto_case "" --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_gnome" || -e "$home/.gnupg" ]]; then
    echo "non-regular LOGIN_FILE default: rc=$rc out=$out err=$err"
    return 1
  fi
  run_gpg_auto_case plasma-desktop --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_kwallet" || -e "$home/.gnupg" ]]; then
    echo "non-regular LOGIN_FILE pacman fallback: rc=$rc out=$out err=$err"
    return 1
  fi

  # 5. Saved choices and pam-keyring state still take precedence over a symlinked LOGIN_FILE.
  rm -f -- "$login_file" || return 1
  printf '#%%PAM-1.0\nauth       [default=ignore]   pam_kwallet5.so\n' >"$login_target" || return 1
  ln -s "$login_target" "$login_file" || return 1

  printf 'gnome\n' >"$pam_state" || return 1
  run_gpg_auto_case "" --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_gnome" || -e "$home/.gnupg" ]]; then
    echo "pam-keyring precedence over symlinked LOGIN_FILE: rc=$rc out=$out err=$err"
    return 1
  fi

  rm -f -- "$pam_state" || return 1
  printf 'keyring=gnome\n' >"$choices" || return 1
  run_gpg_auto_case "" --setup-gpg auto --dry-run
  if [[ $rc -ne 0 || -n "$err" || "$out" != "$expected_gnome" || -e "$home/.gnupg" ]]; then
    echo "saved choice precedence over symlinked LOGIN_FILE: rc=$rc out=$out err=$err"
    return 1
  fi
)
if output="$(gpg_auto_symlinked_login_file_case 2>&1)"; then
  pass "install.sh --setup-gpg auto follows regular LOGIN_FILE symlinks, ignores dangling or non-regular targets, and preserves precedence"
else
  fail "install.sh --setup-gpg auto symlinked LOGIN_FILE resolution (output=$output)"
fi

# state_path_is_safe walks every ancestor from / for an out-of-HOME state path, matching
# home_target_parent_is_safe and uninstall's state resolution, while real out-of-HOME and in-HOME paths pass.
state_path_outside_home_ancestors_case() (
  local root="$TMP_DIR/state_path_outside_home_ancestors"
  local home="$root/home"
  local sym_target="$root/sym_target"
  local sym_anc="$root/sym_anc"
  local prefix_sym="$root/home_other/sym"
  local file_anc="$root/file_anc"
  local real_out="$root/real_out/a/b/c"
  local home_link="$root/home_link"
  local state_file="" hook_out="" rc=0

  rm -rf -- "$root"
  mkdir -p "$home/.local/state/lightxdm" "$home/custom/a/b/c/lightxdm" \
    "$sym_target/a/b/c/lightxdm" "$root/home_other" "$real_out/lightxdm" || return 1
  ln -s "$sym_target" "$sym_anc" || return 1
  ln -s "$sym_target" "$prefix_sym" || return 1
  ln -s "$sym_target" "$home/bad_sym" || return 1
  ln -s "$home" "$home_link" || return 1
  printf 'not a directory\n' >"$file_anc" || return 1
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile" || return 1

  export HOME="$home"

  # 1. Out-of-HOME XDG_STATE_HOME three levels below a symlinked ancestor (existing and missing subdirs).
  export XDG_STATE_HOME="$sym_anc/a/b/c"
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 1 || "$PATH_ISSUE_AT" != "$sym_anc" || "$HOME" != "$home" ]]; then
    echo "out-of-HOME symlink ancestor (existing): rc=$rc issue=$PATH_ISSUE_AT home=$HOME"
    return 1
  fi

  # State writers refuse to write or remember XDG_STATE_HOME through the symlinked ancestor.
  if save_install_choices i3 1 >/dev/null 2>&1; then
    echo "save_install_choices unexpectedly succeeded through symlinked ancestor"
    return 1
  fi
  if record_dotfile "$home/.bash_profile" >/dev/null 2>&1; then
    echo "record_dotfile unexpectedly succeeded through symlinked ancestor"
    return 1
  fi
  hook_out="$(record_shell_hook "custom/.zprofile" 2>&1)" || return 1
  if [[ "$hook_out" != "=> WARNING: $sym_anc is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks, then re-run." ]] ||
    [[ -e "$sym_target/a/b/c/lightxdm/install-choices" ||
      -e "$sym_target/a/b/c/lightxdm/installed-dotfiles" ||
      -e "$sym_target/a/b/c/lightxdm/installed-shell-hooks" ||
      -e "$home/.lightxdm-state-home" || -L "$home/.lightxdm-state-home" ]]; then
    echo "writer leaked state or .lightxdm-state-home through symlinked ancestor (hook_out=$hook_out)"
    return 1
  fi

  export XDG_STATE_HOME="$sym_anc/x/y/z"
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 1 || "$PATH_ISSUE_AT" != "$sym_anc" ]]; then
    echo "out-of-HOME symlink ancestor (missing subdirs): rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi

  # A sibling directory sharing HOME's string prefix is still outside HOME.
  export XDG_STATE_HOME="$prefix_sym/a/b/c"
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 1 || "$PATH_ISSUE_AT" != "$prefix_sym" ]]; then
    echo "HOME-prefix sibling symlink ancestor: rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi

  # 2. Out-of-HOME XDG_STATE_HOME three levels below a non-directory ancestor.
  export XDG_STATE_HOME="$file_anc/a/b/c"
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 2 || "$PATH_ISSUE_AT" != "$file_anc" ]]; then
    echo "out-of-HOME non-directory ancestor: rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi

  # 3. Real out-of-HOME XDG_STATE_HOME paths (existing and not-yet-created) still pass.
  export XDG_STATE_HOME="$real_out"
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 0 || -n "$PATH_ISSUE_AT" ]]; then
    echo "real out-of-HOME existing path failed: rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi

  export XDG_STATE_HOME="$root/real_out/new1/new2/new3"
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 0 || -n "$PATH_ISSUE_AT" ]]; then
    echo "real out-of-HOME missing path failed: rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi

  # 4. In-HOME state paths behave as before (default, custom, symlinked HOME itself, and in-HOME symlink ancestor).
  unset XDG_STATE_HOME
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 0 || -n "$PATH_ISSUE_AT" ]]; then
    echo "default in-HOME path failed: rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi

  export XDG_STATE_HOME="$home/custom/a/b/c"
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 0 || -n "$PATH_ISSUE_AT" ]]; then
    echo "custom in-HOME path failed: rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi

  export XDG_STATE_HOME="$home/bad_sym/a/b/c"
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 1 || "$PATH_ISSUE_AT" != "$home/bad_sym" ]]; then
    echo "in-HOME symlink ancestor: rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi

  export HOME="$home_link/"
  unset XDG_STATE_HOME
  state_file="$(user_state_file install-choices)" || return 1
  rc=0
  state_path_is_safe "$state_file" || rc=$?
  if [[ $rc -ne 0 || -n "$PATH_ISSUE_AT" ]]; then
    echo "in-HOME path under symlinked HOME failed: rc=$rc issue=$PATH_ISSUE_AT"
    return 1
  fi
)
if output="$(state_path_outside_home_ancestors_case 2>&1)"; then
  pass "state_path_is_safe walks every ancestor from / for out-of-HOME state paths while allowing real out-of-HOME and in-HOME paths"
else
  fail "state_path_is_safe out-of-HOME ancestor checks (output=$output)"
fi

# --- install.sh --autostart-delay <seconds|off>: standalone, combined, safety, validation, and root checks ---
autostart_delay_cli_case() (
  local root="$TMP_DIR/autostart_delay_cli"
  local home="$root/home"
  local state="$root/state"
  local etc="$root/etc"
  local bin="$root/bin"
  local sess="$root/sess"
  local sudo_log="$root/sudo.log"
  local delay_file="$home/.config/lightxdm/autostart-delay"
  local out="" rc=0 mode="" bad_val="" bad_row="" bad_combo="" bad_expect="" tmp_left=""

  rm -rf -- "$root"
  mkdir -p "$bin" "$sess/usr/share/wayland-sessions" "$sess/usr/bin"

  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${AD_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:/bin/bash\n' "${2:-testuser}" "${AD_UID:-1000}" "${AD_UID:-1000}" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${AD_SUDO_LOG:?}"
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
  reset_ad_fixture() {
    rm -rf -- "$home" "$state" "$etc"
    mkdir -p "$home" "$state" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d"
    chmod 755 "$etc/lightxdm"
    printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
    printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
    chmod 644 "$etc/lightxdm/owner-uid"
    : >"$sudo_log"
  }

  run_ad() {
    env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
      HOME="$home" \
      USER="testuser" \
      AD_UID="$caller_uid" \
      AD_SUDO_LOG="$sudo_log" \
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
  reset_ad_fixture
  rc=0
  out="$(run_ad --autostart-delay 5 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"would set 5 s in $delay_file"* ]]; then
    echo "dry-run set failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_ad --autostart-delay off --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"nothing to remove"* ]]; then
    echo "dry-run off absent failed: rc=$rc out=[$out]"
    return 1
  fi

  # 2. Standalone write across bounds (1, 5, 30), mode 0644, no temp files, overwrite (including read-only).
  for val in 1 5 30; do
    reset_ad_fixture
    rc=0
    out="$(run_ad --autostart-delay "$val" 2>&1)" || rc=$?
    mode="$(stat -c '%a' -- "$delay_file" 2>/dev/null || true)"
    tmp_left="$(find "$home/.config/lightxdm" -maxdepth 1 -name '.autostart-delay.*' 2>/dev/null || true)"
    if [[ $rc -ne 0 || -s "$sudo_log" || ! -f "$delay_file" || -L "$delay_file" ||
      "$mode" != "644" || "$(cat -- "$delay_file")" != "$val" || -n "$tmp_left" ]]; then
      echo "write $val failed: rc=$rc mode=$mode tmp=[$tmp_left] out=[$out]"
      return 1
    fi
  done

  # Overwrite existing regular file (and read-only regular file) atomically with mode 644.
  chmod 444 -- "$delay_file"
  rc=0
  out="$(run_ad --autostart-delay 12 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$delay_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || -s "$sudo_log" || "$mode" != "644" || "$(cat -- "$delay_file")" != "12" ]]; then
    echo "overwrite read-only failed: rc=$rc mode=$mode content=[$(cat -- "$delay_file" 2>/dev/null)] out=[$out]"
    return 1
  fi

  # 3. Standalone off: dry-run preserves file, live removes regular file, rerun is no-op,
  #    removes symlink (valid and dangling) without touching target, refuses directory/FIFO.
  rc=0
  out="$(run_ad --autostart-delay off --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$delay_file" || "$(cat -- "$delay_file")" != "12" || "$out" != *"would remove $delay_file"* ]]; then
    echo "off dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_ad --autostart-delay off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$delay_file" || -L "$delay_file" ]]; then
    echo "off live regular failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_ad --autostart-delay off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || "$out" != *"already off"* ]]; then
    echo "off live absent failed: rc=$rc out=[$out]"
    return 1
  fi

  printf 'keep-me\n' >"$root/outside_target"
  ln -s "$root/outside_target" "$delay_file"
  rc=0
  out="$(run_ad --autostart-delay off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -L "$delay_file" || -e "$delay_file" || "$(cat -- "$root/outside_target")" != "keep-me" ]]; then
    echo "off symlink failed: rc=$rc out=[$out]"
    return 1
  fi
  ln -s "$root/no-such-target" "$delay_file"
  rc=0
  out="$(run_ad --autostart-delay off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -L "$delay_file" || -e "$delay_file" ]]; then
    echo "off dangling symlink failed: rc=$rc out=[$out]"
    return 1
  fi

  mkdir -p "$delay_file"
  rc=0
  out="$(run_ad --autostart-delay off 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -d "$delay_file" || "$out" != *"Refusing non-regular"* ]]; then
    echo "off dir refusal failed: rc=$rc out=[$out]"
    return 1
  fi
  rmdir "$delay_file"
  mkfifo "$delay_file"
  rc=0
  out="$(run_ad --autostart-delay off 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -p "$delay_file" || "$out" != *"Refusing non-regular"* ]]; then
    echo "off fifo refusal failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$delay_file"

  # 4. Symlinked/non-directory ~/.config and ~/.config/lightxdm, and symlinked/dir target on write are refused.
  local sym_outside="$root/sym_outside"
  mkdir -p "$sym_outside/lightxdm"
  printf '9\n' >"$sym_outside/lightxdm/autostart-delay"
  printf '9\n' >"$sym_outside/autostart-delay"

  # Symlinked ~/.config
  reset_ad_fixture
  ln -s "$sym_outside" "$home/.config"
  for bad_val in 5 off; do
    rc=0
    out="$(run_ad --autostart-delay "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory"* || "$(cat -- "$sym_outside/lightxdm/autostart-delay")" != "9" ]]; then
      echo "symlinked .config ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # Symlinked ~/.config/lightxdm (both valid and dangling)
  reset_ad_fixture
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  for bad_val in 5 off; do
    rc=0
    out="$(run_ad --autostart-delay "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory"* || "$(cat -- "$sym_outside/autostart-delay")" != "9" ]]; then
      echo "symlinked .config/lightxdm ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rc=0
  out="$(run_ad --autostart-delay 5 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory"* ]]; then
    echo "symlinked .config/lightxdm dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  ln -sfn "$root/missing-dir" "$home/.config/lightxdm"
  rc=0
  out="$(run_ad --autostart-delay 5 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory"* ]]; then
    echo "dangling .config/lightxdm failed: rc=$rc out=[$out]"
    return 1
  fi

  # Non-directory ~/.config and ~/.config/lightxdm
  reset_ad_fixture
  printf 'file-cfg\n' >"$home/.config"
  rc=0
  out="$(run_ad --autostart-delay 5 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path"* || "$(cat -- "$home/.config")" != "file-cfg" ]]; then
    echo "non-dir .config failed: rc=$rc out=[$out]"
    return 1
  fi
  reset_ad_fixture
  mkdir -p "$home/.config"
  printf 'file-lxdm\n' >"$home/.config/lightxdm"
  rc=0
  out="$(run_ad --autostart-delay 5 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path"* || "$(cat -- "$home/.config/lightxdm")" != "file-lxdm" ]]; then
    echo "non-dir .config/lightxdm failed: rc=$rc out=[$out]"
    return 1
  fi

  # Symlinked or directory target file refused on write
  reset_ad_fixture
  mkdir -p "$home/.config/lightxdm"
  ln -s "$root/outside_target" "$delay_file"
  rc=0
  out="$(run_ad --autostart-delay 5 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -L "$delay_file" || "$(cat -- "$root/outside_target")" != "keep-me" || "$out" != *"Refusing symlinked"* ]]; then
    echo "symlinked target write failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$delay_file"
  mkdir -p "$delay_file"
  rc=0
  out="$(run_ad --autostart-delay 5 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -d "$delay_file" || "$out" != *"Refusing non-regular"* ]]; then
    echo "dir target write failed: rc=$rc out=[$out]"
    return 1
  fi

  # 5. Out-of-range, leading-zero, missing, and malformed values refused without changing existing file.
  reset_ad_fixture
  run_ad --autostart-delay 5 >/dev/null 2>&1 || { echo "seed delay 5 failed"; return 1; }
  rc=0
  out="$(run_ad --autostart-delay 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"1-30 or off"* || "$(cat -- "$delay_file")" != "5" ]]; then
    echo "missing arg failed: rc=$rc out=[$out]"
    return 1
  fi
  for bad_val in "" "--dry-run" "0" "00" "01" "05" "07" "007" "31" "100" "-1" "+5" "5s" " 5" "5 " "on" "abc"; do
    rc=0
    out="$(run_ad --autostart-delay "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"1-30 or off"* || -s "$sudo_log" || "$(cat -- "$delay_file")" != "5" ]]; then
      echo "bad value ($bad_val) failed: rc=$rc out=[$out] content=[$(cat -- "$delay_file")]"
      return 1
    fi
  done

  # 6. Standalone root execution is refused without touching HOME.
  if [[ $can_unshare -eq 1 ]]; then
    reset_ad_fixture
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --autostart-delay 5 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -e "$delay_file" || "$out" != *"Do not run --autostart-delay, --crash-window or --session-journal standalone as root"* ]]; then
      echo "root standalone set failed: rc=$rc out=[$out]"
      return 1
    fi
    mkdir -p "$home/.config/lightxdm"
    printf '5\n' >"$delay_file"
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --autostart-delay off 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -f "$delay_file" || "$out" != *"Do not run --autostart-delay, --crash-window or --session-journal standalone as root"* ]]; then
      echo "root standalone off failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 7. Disallowed combinations refused without sudo or home edits.
  reset_ad_fixture
  for bad_row in \
    "--status --autostart-delay 5|--status cannot be combined" \
    "--list-sessions --autostart-delay 5|--list-sessions cannot be combined" \
    "--preflight --autostart-delay 5|--preflight cannot be combined" \
    "--doctor --autostart-delay 5|--doctor cannot be combined" \
    "--update --autostart-delay 5|--update reuses the saved choices" \
    "--recover --autostart-delay 5|--recover takes only" \
    "--fix --autostart-delay 5|--fix takes only" \
    "--login-mode password --autostart-delay 5|--login-mode takes only" \
    "--dotfile-updates diff --autostart-delay 5|--dotfile-updates takes only" \
    "--pam-only --de i3 --autostart-delay 5|--pam-only changes only $etc/pam.d/login and cannot be combined with --autologin, --password-login, --disk-password, --list-packages, --init-template, --setup-shell, --setup-gpg, --gpg-ssh, --gpg-replace-pinentry, --autostart-delay, --crash-window, --session-journal or --install-session." \
    "--init-template --de i3 --autostart-delay 5|--init-template takes only" \
    "--list-packages --de i3 --autostart-delay 5|--list-packages cannot be combined with --autostart-delay." \
    "--no-packages --autostart-delay 5|Standalone --autostart-delay, --crash-window and --session-journal take only" \
    "--setup-shell zsh --autostart-delay 5|Standalone --setup-shell takes only" \
    "--setup-gpg auto --autostart-delay 5|Standalone --setup-gpg takes only"; do
    bad_combo="${bad_row%%|*}"
    bad_expect="${bad_row#*|}"
    local -a combo_args=()
    read -r -a combo_args <<<"$bad_combo"
    : >"$sudo_log"
    rc=0
    out="$(run_ad "${combo_args[@]}" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -s "$sudo_log" || -e "$delay_file" || "$out" != *"$bad_expect"* ]]; then
      echo "bad combo ($bad_combo) failed: rc=$rc expect=[$bad_expect] sudo=$(<"$sudo_log") out=[$out]"
      return 1
    fi
  done

  # 7b. The three settings go together: a preview shows all, a wrong value or an unsafe path of one writes none.
  local window_file="$home/.config/lightxdm/crash-window" journal_file="$home/.config/lightxdm/session-journal"
  local combo_row="" combo_words="" combo_want=""
  for combo_row in "--autostart-delay 3 --crash-window 40|3 40 -" "--session-journal on --crash-window 41|- 41 on" \
    "--session-journal on --autostart-delay 4|4 - on" "--crash-window 42 --session-journal on --autostart-delay 5|5 42 on"; do
    IFS='|' read -r combo_words combo_want <<<"$combo_row"
    local -a combo_args=()
    read -r -a combo_args <<<"$combo_words"
    reset_ad_fixture
    rc=0
    out="$(run_ad "${combo_args[@]}" --dry-run 2>&1)" || rc=$?
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" ||
      ( "$combo_want" != "- "* && "$out" != *"Auto-start delay: would set ${combo_want%% *} s"* ) ||
      ( "$combo_want" != *" - "* && "$out" != *"Crash window: would set 4"* ) ||
      ( "$combo_want" == *" on" && "$out" != *"Session journal: would create"* ) ]]; then
      echo "settings together ($combo_words --dry-run) failed: rc=$rc out=[$out]"
      return 1
    fi
    rc=0
    out="$(run_ad "${combo_args[@]}" 2>&1)" || rc=$?
    if [[ $rc -ne 0 || -s "$sudo_log" ||
      "$(cat "$delay_file" 2>/dev/null || echo -) $(cat "$window_file" 2>/dev/null || echo -) $([[ -f "$journal_file" ]] && echo on || echo -)" != "$combo_want" ]]; then
      echo "settings together ($combo_words) failed: rc=$rc files=[$(ls "$home/.config/lightxdm")] out=[$out]"
      return 1
    fi
  done
  for combo_words in "--autostart-delay 3 --crash-window 400" "--autostart-delay 3 --session-journal maybe" \
    "--autostart-delay 3 --crash-window 40 --session-journal maybe" "--autostart-delay 3 --crash-window 40 --no-packages" \
    "unsafe --autostart-delay 3 --crash-window 40 --session-journal on"; do
    reset_ad_fixture
    combo_want=""
    if [[ "$combo_words" == unsafe* ]]; then
      mkdir -p "$journal_file"
      combo_want="session-journal"
    fi
    read -r -a combo_args <<<"${combo_words#unsafe }"
    rc=0
    out="$(run_ad "${combo_args[@]}" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -s "$sudo_log" || "$(ls "$home/.config/lightxdm" 2>/dev/null || true)" != "$combo_want" ]]; then
      echo "one wrong setting ($combo_words) wrote another: rc=$rc files=[$(ls "$home/.config/lightxdm")] out=[$out]"
      return 1
    fi
  done
  reset_ad_fixture

  # 8. Combined install and --install-session (dry-run, live, summary wording, and pre-sudo symlink refusal).
  reset_ad_fixture
  rc=0
  out="$(run_ad --de i3 --no-packages --no-keyring --autostart-delay 5 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$delay_file" || -e "$home/.bash_profile" ||
    "$out" != *"Desktop: i3"* || "$out" != *"Auto-start delay: would set 5 s in $delay_file"* ]]; then
    echo "combined dry-run failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi

  rc=0
  out="$(run_ad --de i3 --no-packages --no-keyring --autostart-delay 5 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$delay_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || ! -f "$home/.bash_profile" || ! -f "$home/.xinitrc" ||
    ! -f "$delay_file" || "$mode" != "644" || "$(cat -- "$delay_file")" != "5" ||
    "$out" != *"TTY1 auto-start waits 5 s for a key press to open a shell"* ]]; then
    echo "combined live set failed: rc=$rc mode=$mode out=[$out]"
    return 1
  fi

  rc=0
  out="$(run_ad --de i3 --no-packages --no-keyring --autostart-delay off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -e "$delay_file" || "$out" != *"--autostart-delay 5"* ]]; then
    echo "combined live off failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_ad_fixture
  rc=0
  out="$(run_ad --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --autostart-delay 7 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$delay_file" || -e "$home/.wayland-session" ||
    "$out" != *"Auto-start delay: would set 7 s in $delay_file"* ]]; then
    echo "install-session dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_ad --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --autostart-delay 7 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$delay_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || ! -f "$home/.wayland-session" || ! -f "$delay_file" || "$mode" != "644" ||
    "$(cat -- "$delay_file")" != "7" || "$out" != *"TTY1 auto-start waits 7 s for a key press to open a shell"* ]]; then
    echo "install-session live failed: rc=$rc mode=$mode out=[$out]"
    return 1
  fi

  # Pre-sudo refusal on combined install when ~/.config/lightxdm is a symlink.
  reset_ad_fixture
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  rc=0
  out="$(run_ad --de i3 --no-packages --no-keyring --autostart-delay 5 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -s "$sudo_log" || -e "$home/.bash_profile" || "$out" != *"Refusing symlinked directory"* ]]; then
    echo "combined symlink refusal failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi

  # 9. --help lists --autostart-delay and bash completion offers the option and only its real value (off).
  out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)"
  if [[ "$out" != *$'\n'"  --autostart-delay <seconds|off>"* ]]; then
    echo "--help missing --autostart-delay line"
    return 1
  fi
  local comp_out="" comp_vals=""
  comp_out="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --autostart-)
    COMP_CWORD=1
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  comp_vals="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --autostart-delay "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  if [[ "$comp_out" != "--autostart-delay" || "$comp_vals" != "off" ]]; then
    echo "bash completion mismatch for --autostart-delay: opt=[$comp_out] vals=[$comp_vals]"
    return 1
  fi
)
if output="$(autostart_delay_cli_case 2>&1)"; then
  pass "install.sh --autostart-delay writes/overwrites/removes atomically with mode 0644, refuses unsafe dirs/values/root, and combines with --crash-window, --session-journal, install and --install-session"
else
  fail "install.sh --autostart-delay (output=$output)"
fi
rm -rf "$TMP_DIR/autostart_delay_cli"

# --- Home dotfiles: a write that fails keeps the old file ---

# A file-size limit of 1 KiB stands in for a full disk: a copy of the 10 KiB ~/.bash_profile template stops part way.
# The home then looks as before the run, except for the backup of the user's own file, and the next run finishes the job.
dotfile_full_disk_case() {
  local kind="$1" action="$2" root="$TMP_DIR/dotfile_full_disk" new="$REPO_ROOT/dotfiles/.bash_profile"
  local home="$root/home" target="$root/home/.bash_profile" old="$root/old_profile" written before after rc=0 out failed=""
  written="$target"
  rm -rf -- "$root"
  mkdir -p -- "$home/own" || return 1
  { cat -- "$new" && printf '# an earlier version\n'; } >"$old" || return 1

  fd_run() {
    # shellcheck disable=SC2016  # expand inside the child shell
    env HOME="$home" bash -c 'source "$1/install.sh" || exit 3
      ulimit -S -f "$2" || exit 3
      trap "" XFSZ
      case "$3" in
        update) UPDATE_RUN=1 copy_dotfile 0 644 "$4" "$HOME/.bash_profile" ;;
        install) copy_dotfile 0 644 "$4" "$HOME/.bash_profile" ;;
        accept) run_dotfile_updates accept ;;
      esac' _ "$REPO_ROOT" "$1" "$2" "$3" 2>&1
  }
  fd_state() (
    cd -- "$home" || exit 1
    find . -path ./.local -prune -o ! -path . ! -name '*.lightxdm.bak' -printf '%p %y %m %l\n' | sort
    find . -path ./.local -prune -o -type f ! -name '*.lightxdm.bak' -print0 | sort -z | xargs -0r sha256sum
  )

  # What stands in the home before the run.
  case "$kind" in
    unchanged | edited | merged | pending) fd_run hard install "$old" >/dev/null || return 1 ;;&
    edited | merged)
      printf '# my edit\n' >>"$target" && cp -- "$old" "$target.lightxdm-new" || return 1
      written="$target.lightxdm-new"
      ;;&
    # The waiting file equals a session template of the user, so it is replaced without a copy.
    edited) mkdir -p -- "$home/.config/lightxdm" && cp -- "$old" "$home/.config/lightxdm/.xinitrc-old" || return 1 ;;
    merged) failed="WARNING: could not save your own text in $written;" ;;
    pending | pending-missing) cp -- "$new" "$target.lightxdm-new" || return 1 ;;
    user-file) printf '# mine\n' >"$target" && chmod 600 -- "$target" || return 1 ;;
    symlink) printf '# mine\n' >"$home/own/profile" && ln -s own/profile "$target" || return 1 ;;
  esac

  before="$(fd_state)" || return 1
  out="$(fd_run 1 "$action" "$new")" || rc=$?
  after="$(fd_state)" || return 1
  if [[ "$after" != "$before" ]]; then
    echo "failed write changed the home: before=[$before] after=[$after] out=[$out]"
    return 1
  elif [[ $rc -ne 1 || "$out" != *"${failed:-ERROR: Could not write $written;}"* ]]; then
    echo "failed write: rc=$rc out=[$out]"
    return 1
  fi

  rc=0
  out="$(fd_run hard "$action" "$new")" || rc=$?
  if [[ $rc -ne 0 || -L "$written" || "$(stat -c %a -- "$written")" != 644 ]] || ! cmp -s -- "$new" "$written"; then
    echo "next run: rc=$rc out=[$out] home=[$(fd_state)]"
    return 1
  elif [[ "$kind" == edited || "$kind" == merged ]]; then
    [[ "$(tail -n 1 -- "$target")" == "# my edit" ]] || { echo "next run lost the edit"; return 1; }
    [[ "$kind" == edited ]] || cmp -s -- "$old" "$written.lightxdm-edited" || { echo "next run lost the merged text"; return 1; }
  elif [[ -e "$target.lightxdm-new" ]]; then
    echo "next run left $target.lightxdm-new"
    return 1
  fi
  case "$kind" in
    user-file) [[ "$(<"$target.lightxdm.bak")" == "# mine" && ! -e "$target.lightxdm.absent" ]] ;;
    symlink) [[ "$(readlink -- "$target.lightxdm.bak")" == own/profile && "$(<"$home/own/profile")" == "# mine" ]] ;;
    *) [[ -f "$target.lightxdm.absent" && ! -e "$target.lightxdm.bak" ]] ;;
  esac || { echo "next run: wrong backup or marker: $(ls -lA -- "$home")"; return 1; }
}
while read -r fd_action fd_kind fd_title; do
  if output="$(dotfile_full_disk_case "$fd_kind" "$fd_action" 2>&1)"; then
    pass "a full disk during $fd_title leaves the home as it was, and the next run finishes the job"
  else
    fail "a full disk during $fd_title: $output"
  fi
done <<'EOF'
update unchanged --update of an unchanged dotfile
update missing --update that adds a dotfile
update edited --update beside an edited dotfile
update merged --update over a waiting file with the user's own text
install unchanged an install over lightXDM's own dotfile
install missing an install without an earlier dotfile
install user-file an install over the user's dotfile
install symlink an install over a symlinked dotfile
accept pending --dotfile-updates accept over an unchanged dotfile
accept pending-missing --dotfile-updates accept of a missing dotfile
EOF
rm -rf "$TMP_DIR/dotfile_full_disk"
