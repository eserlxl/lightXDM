#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# install.sh --status prose and JSON, and uninstall.sh dry-run previews (sourced right after cli.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# install.sh --status reports full installation, dotfile, PAM, pacnew, DM, and autologin state without sudo or edits
status_cmd_dir="$TMP_DIR/install_status"
rm -rf "$status_cmd_dir"
mkdir -p "$status_cmd_dir/bin" "$status_cmd_dir/fresh_home" "$status_cmd_dir/active_home/.config/lightxdm" \
  "$status_cmd_dir/active_home/.local/state/lightxdm" "$status_cmd_dir/getty.d" "$status_cmd_dir/state"
status_sudo_log="$status_cmd_dir/sudo.log"
cat >"$status_cmd_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$STATUS_SUDO_LOG"
exit 1
EOF
cat >"$status_cmd_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-enabled)
    case "${2:-}" in
      getty@tty1.service)
        echo "${STATUS_GETTY_STATE:-enabled}"
        [[ "${STATUS_GETTY_STATE:-enabled}" == enabled ]]
        ;;
      lightdm.service)
        echo "${STATUS_DM_STATE:-disabled}"
        [[ "${STATUS_DM_STATE:-disabled}" == enabled ]]
        ;;
      *)
        echo "disabled"
        exit 1
        ;;
    esac
    ;;
  *)
    exit 0
    ;;
esac
EOF
cat >"$status_cmd_dir/bin/dirname" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${STATUS_DIRNAME_LOG:-/dev/null}"
exec /usr/bin/dirname "$@"
EOF
chmod +x "$status_cmd_dir/bin/sudo" "$status_cmd_dir/bin/systemctl" "$status_cmd_dir/bin/dirname"

# 1) Fresh / uninstalled state.
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$status_cmd_dir/fresh_login"
: >"$status_sudo_log"
set +e
status_fresh_out="$(
  env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
    HOME="$status_cmd_dir/fresh_home" \
    USER=statususer \
    PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    STATUS_DIRNAME_LOG="$status_cmd_dir/dirname.log" \
    LOGIN_FILE="$status_cmd_dir/fresh_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/missing-pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
    bash "$REPO_ROOT/install.sh" --status 2>&1
)"
status_fresh_rc=$?
set -e
status_cmd_report=""
if [[ $status_fresh_rc -ne 0 || -s "$status_sudo_log" ||
  -n "$(find "$status_cmd_dir/fresh_home" -mindepth 1 -print -quit)" ||
  "$status_fresh_out" != *"Install choices: not recorded"* ||
  "$status_fresh_out" != *"TTY1 auto-start: not paused"* ||
  "$status_fresh_out" == *"TTY1 auto-start: active"* ||
  "$status_fresh_out" != *"Session journal: disabled"* ||
  "$status_fresh_out" != *"$status_cmd_dir/fresh_home/.bash_profile: missing"* ||
  "$status_fresh_out" != *"PAM keyring record: none"* ||
  "$status_fresh_out" != *"PAM keyring ($status_cmd_dir/fresh_login): none"* ||
  "$status_fresh_out" != *"PAM GNOME session type: not configured"* ||
  "$status_fresh_out" != *"getty@tty1.service: enabled"* ||
  "$status_fresh_out" != *"Disabled display managers: none recorded"* ||
  "$status_fresh_out" != *"TTY1 autologin: disabled"* ||
  "$status_fresh_out" == *"PAM pacnew:"* ||
  "$status_fresh_out" == *"Unfinished install:"* ||
  "$status_fresh_out" == *"Reproduce with:"* ]]; then
  status_cmd_report+=" [fresh: rc=$status_fresh_rc, sudo=$(cat "$status_sudo_log"), home=[$(ls -A "$status_cmd_dir/fresh_home")], out=$status_fresh_out]"
fi
# Each script asks dirname once, for its own folder; set_parent_dir answers the rest without a process.
[[ "$(cat "$status_cmd_dir/dirname.log")" == "-- $REPO_ROOT/install.sh"$'\n'"-- $REPO_ROOT/enable-autologin.sh" ]] ||
  status_cmd_report+=" [dirname: $(cat "$status_cmd_dir/dirname.log")]"

# 1b) A symlinked ~/.config is never traversed, so the markers inside its target leave pause and journal unknown.
mkdir -p "$status_cmd_dir/sym_cfg_home" "$status_cmd_dir/sym_cfg_target/lightxdm"
ln -s "$status_cmd_dir/sym_cfg_target" "$status_cmd_dir/sym_cfg_home/.config"
mkdir "$status_cmd_dir/sym_cfg_target/autostart"
: >"$status_cmd_dir/sym_cfg_target/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.bak"
ln -s dotfiles/xinitrc "$status_cmd_dir/sym_cfg_home/.xinitrc"
: >"$status_cmd_dir/sym_cfg_home/.xinitrc.lightxdm.bak"
: >"$status_cmd_dir/sym_cfg_home/.bash_profile.lightxdm.bak"
: >"$status_cmd_dir/sym_cfg_target/lightxdm/no-autostart"
: >"$status_cmd_dir/sym_cfg_target/lightxdm/session-journal"
: >"$status_sudo_log"
set +e
status_sym_cfg_out="$(
  env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
    HOME="$status_cmd_dir/sym_cfg_home" \
    USER=statususer \
    PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    LOGIN_FILE="$status_cmd_dir/fresh_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/missing-pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
    bash "$REPO_ROOT/install.sh" --status 2>&1
)"
status_sym_cfg_rc=$?
set -e
if [[ $status_sym_cfg_rc -ne 0 || -s "$status_sudo_log" ||
  "$status_sym_cfg_out" != *"lightxdm-gpg-agent-tty.desktop: unsafe parent directory (skipped)"$'\n'* ||
  "$status_sym_cfg_out" != *".xinitrc: symlink -> dotfiles/xinitrc (backup present: $status_cmd_dir/sym_cfg_home/.xinitrc.lightxdm.bak)"* ||
  "$status_sym_cfg_out" != *".bash_profile: missing (backup present: $status_cmd_dir/sym_cfg_home/.bash_profile.lightxdm.bak)"* ||
  "$status_sym_cfg_out" != *"TTY1 auto-start: unknown ($status_cmd_dir/sym_cfg_home/.config is not a real directory; lightXDM skips symlinks there)"* ||
  "$status_sym_cfg_out" != *"Session journal: unknown ($status_cmd_dir/sym_cfg_home/.config is not a real directory; lightXDM skips symlinks there)"* ||
  "$status_sym_cfg_out" == *"not paused"* || "$status_sym_cfg_out" == *"auto-start: paused"* ]]; then
  status_cmd_report+=" [symlinked ~/.config: rc=$status_sym_cfg_rc, sudo=$(cat "$status_sudo_log"), out=$status_sym_cfg_out]"
fi

# 2) Active GNOME install with user template, pause/journal/attempts, modified dotfile + .lightxdm-new, pacnew, masked getty, re-enabled DM, autologin.
printf '%s\n' 'de=gnome' 'no_packages=1' >"$status_cmd_dir/active_home/.local/state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$status_cmd_dir/active_home/.config/lightxdm/.wayland-session-gnome"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$status_cmd_dir/active_home/.bash_profile"
: >"$status_cmd_dir/active_home/.bash_profile.lightxdm.bak"
cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$status_cmd_dir/active_home/.gpg-agent-gnome"
mkdir -p "$status_cmd_dir/active_home/.config/autostart"
cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$status_cmd_dir/active_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
printf '#!/bin/bash\n# edited\nexec /usr/bin/gnome-session\n' >"$status_cmd_dir/active_home/.wayland-session"
chmod +x "$status_cmd_dir/active_home/.wayland-session"
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$status_cmd_dir/active_home/.wayland-session.lightxdm-new"
: >"$status_cmd_dir/active_home/.config/lightxdm/no-autostart"
: >"$status_cmd_dir/active_home/.config/lightxdm/session-journal"
printf -v status_now '%(%s)T' -1
printf '%s\n%s\n' "$((status_now - 5))" "$status_now" >"$status_cmd_dir/active_home/.local/state/lightxdm/startx-attempts"
cat >"$status_cmd_dir/active_login" <<EOF
#%PAM-1.0
auth       include      system-local-login
auth       [default=ignore]   pam_gnome_keyring.so
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != statususer
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$status_cmd_dir/state/gnome-session-type.conf
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
: >"${status_cmd_dir}/active_login.pacnew"
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$status_cmd_dir/state/gnome-session-type.conf"
printf 'gnome\n' >"$status_cmd_dir/state/pam-keyring"
printf 'lightdm.service\n' >"$status_cmd_dir/state/disabled-display-managers"
cat >"$status_cmd_dir/getty.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin statususer --noclear %I $TERM
EOF

: >"$status_sudo_log"
set +e
status_active_out="$(
  env -u XDG_STATE_HOME \
    HOME="$status_cmd_dir/active_home" \
    USER=statususer \
    PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    STATUS_GETTY_STATE=masked \
    STATUS_DM_STATE=enabled \
    LOGIN_FILE="$status_cmd_dir/active_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
    LIGHTXDM_DIR="$REPO_ROOT" \
    bash "$REPO_ROOT/bin/lightxdm-install" --status 2>&1
)"
status_active_rc=$?
set -e
if [[ $status_active_rc -ne 0 || -s "$status_sudo_log" ||
  "$status_active_out" != *"Install choices: de=gnome, --no-packages"* ||
  "$status_active_out" != *$'\n'"Reproduce with: bash install.sh --de gnome --no-packages --session-journal on"$'\n'* ||
  "$status_active_out" != *"Session template: $status_cmd_dir/active_home/.config/lightxdm/.wayland-session-gnome (user template)"* ||
  "$status_active_out" != *"TTY1 launcher: $status_cmd_dir/active_home/.wayland-session (Wayland)"* ||
  "$status_active_out" != *"TTY1 auto-start: paused"* ||
  "$status_active_out" != *"Session journal: enabled"* ||
  "$status_active_out" != *"Recent TTY1 launch attempts (30s): 2"* ||
  "$status_active_out" != *".bash_profile: up-to-date (backup present: $status_cmd_dir/active_home/.bash_profile.lightxdm.bak)"* ||
  "$status_active_out" != *"$status_cmd_dir/active_home/.wayland-session: modified (pending update: $status_cmd_dir/active_home/.wayland-session.lightxdm-new)"$'\n'* ||
  "$status_active_out" != *"PAM keyring record: gnome"* ||
  "$status_active_out" != *"PAM keyring ($status_cmd_dir/active_login): configured (gnome)"* ||
  "$status_active_out" != *"PAM GNOME session type: configured ($status_cmd_dir/state/gnome-session-type.conf)"* ||
  "$status_active_out" != *"PAM pacnew: $status_cmd_dir/active_login.pacnew waiting"*"--pam-only --take-pacnew --dry-run"* ||
  "$status_active_out" != *"getty@tty1.service: masked"* ||
  "$status_active_out" != *"Disabled display managers: lightdm.service (re-enabled)"* ||
  "$status_active_out" != *"TTY1 autologin: enabled for statususer"* ]]; then
  status_cmd_report+=" [active: rc=$status_active_rc, sudo=$(cat "$status_sudo_log"), out=$status_active_out]"
fi

# 2b) The .pacnew line names lightxdm-update only when it is on PATH; a git clone gets install.sh --update.
mkdir -p "$status_cmd_dir/update_bin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$status_cmd_dir/update_bin/lightxdm-update"
chmod +x "$status_cmd_dir/update_bin/lightxdm-update"
# Set status_no_update_path to the PATH $1 without lightxdm-update, shadowing directories in $2.
status_set_no_update_path() {
  local status_nolxu_dir="$2" status_path_dir status_path_entry status_path_name
  local -a status_path_dirs status_nolxu_links
  status_no_update_path=""
  mkdir -p "$status_nolxu_dir"
  IFS=':' read -r -a status_path_dirs <<<"$1"
  for status_path_dir in "${status_path_dirs[@]}"; do
    [[ -n "$status_path_dir" ]] || continue
    if [[ -e "$status_path_dir/lightxdm-update" ]]; then
      # The AUR package installs lightxdm-update in /usr/bin (= /bin), next to bash and coreutils:
      # shadow the directory without it instead of dropping it. -L skips a dangling link seen twice.
      status_nolxu_links=()
      for status_path_entry in "$status_path_dir"/*; do
        status_path_name="${status_path_entry##*/}"
        [[ $status_path_name == lightxdm-update || -e "$status_nolxu_dir/$status_path_name" || -L "$status_nolxu_dir/$status_path_name" ]] || status_nolxu_links+=("$status_path_entry")
      done
      [[ ${#status_nolxu_links[@]} -eq 0 ]] || ln -s -t "$status_nolxu_dir" -- "${status_nolxu_links[@]}"
      status_path_dir="$status_nolxu_dir"
    fi
    status_no_update_path+="${status_no_update_path:+:}$status_path_dir"
  done
}
# A packaged host: one directory, on PATH twice like /usr/bin and /bin, holds lightxdm-update, a
# dangling link and the only bash and coreutils. rm -f keeps cp from writing through a host link.
status_pkg_bin="$status_cmd_dir/pkg_bin"
mkdir -p "$status_pkg_bin"
ln -s -t "$status_pkg_bin" -- "$(dirname "$(type -P bash)")"/*
rm -f "$status_pkg_bin/lightxdm-update"
cp "$status_cmd_dir/update_bin/lightxdm-update" "$status_pkg_bin/"
ln -s "$status_cmd_dir/missing-tool" "$status_pkg_bin/lightxdm-dangling"
ln -s "$status_pkg_bin" "$status_cmd_dir/pkg_bin_alias"
status_set_no_update_path "$status_cmd_dir/bin:$STUB_BIN:$status_pkg_bin:$status_cmd_dir/pkg_bin_alias" "$status_cmd_dir/pkg_nolxu_bin"
status_pkg_no_update_path="$status_no_update_path"
status_set_no_update_path "$status_cmd_dir/bin:$STUB_BIN:$PATH" "$status_cmd_dir/nolxu_bin"
printf -v status_install_cmd 'bash %q --update' "$REPO_ROOT/install.sh"
# A login file that the package has replaced: its row names the update command.
printf '# packaged login\n' >"$status_cmd_dir/replaced_login"
printf '# login before lightXDM\n' >"$status_cmd_dir/replaced_login.lightxdm.bak"
: >"$status_cmd_dir/replaced_login.pacnew"
for status_update_case in "with-update|$status_cmd_dir/update_bin:$status_no_update_path|lightxdm-update" \
  "without-update|$status_no_update_path|$status_install_cmd" \
  "packaged-with-update|$status_cmd_dir/update_bin:$status_pkg_no_update_path|lightxdm-update" \
  "packaged-without-update|$status_pkg_no_update_path|$status_install_cmd"; do
  IFS='|' read -r status_update_name status_update_path status_update_expect <<<"$status_update_case"
  set +e
  status_update_out="$(
    env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
      HOME="$status_cmd_dir/active_home" \
      USER=statususer \
      PATH="$status_update_path" \
      STATUS_SUDO_LOG="$status_sudo_log" \
      LOGIN_FILE="$status_cmd_dir/replaced_login" \
      GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
      DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
      STUB_PACMAN_OWNER=util-linux \
      STUB_PACMAN_BACKUP="$status_cmd_dir/replaced_login [unmodified]" \
      bash "$REPO_ROOT/install.sh" --status 2>&1
  )"
  status_update_rc=$?
  set -e
  if [[ $status_update_rc -ne 0 ||
    "$status_update_out" != *"PAM pacnew: $status_cmd_dir/replaced_login.pacnew waiting; $status_cmd_dir/replaced_login looks package-replaced (run $status_update_expect)"* ]]; then
    status_cmd_report+=" [pacnew $status_update_name: rc=$status_update_rc, out=$status_update_out]"
  fi
  if [[ "$status_update_name" == *without-update && "$status_update_out" == *"run lightxdm-update"* ]]; then
    status_cmd_report+=" [pacnew $status_update_name still names lightxdm-update: out=$status_update_out]"
  fi
done
# While no desktop is saved the preview stops, so the line names the desktop of an unfinished install, else <id>.
status_nochoice_dir="$status_cmd_dir/nochoice_state/lightxdm"
mkdir -p "$status_nochoice_dir"
for status_nochoice_case in "|--de <id>" "de=i3|--de i3"; do
  if [[ -n "${status_nochoice_case%%|*}" ]]; then
    printf '%s\nupdate=0\nstarted=1700000000\n' "${status_nochoice_case%%|*}" >"$status_nochoice_dir/install-pending"
  fi
  status_nochoice_out="$(
    env -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
      HOME="$status_cmd_dir/active_home" \
      XDG_STATE_HOME="${status_nochoice_dir%/*}" \
      USER=statususer \
      PATH="$status_update_path" \
      STATUS_SUDO_LOG="$status_sudo_log" \
      LOGIN_FILE="$status_cmd_dir/active_login" \
      GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
      DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
      bash "$REPO_ROOT/install.sh" --status 2>&1
  )" || true
  [[ "$status_nochoice_out" == *"PAM pacnew: $status_cmd_dir/active_login.pacnew waiting"*"--pam-only --take-pacnew ${status_nochoice_case#*|} --dry-run)"* ]] ||
    status_cmd_report+=" [pacnew without a saved desktop, $status_nochoice_case: out=$status_nochoice_out]"
done

# 2c) A --no-keyring --autologin install: the Reproduce line and reproduce_args carry --no-keyring
# and --autologin (this user's drop-in is active); a drop-in for another user adds no --autologin.
mkdir -p "$status_cmd_dir/nokey_home/.local/state/lightxdm" "$status_cmd_dir/other_getty.d"
printf '%s\n' 'de=xfce' 'no_packages=1' 'no_keyring=1' >"$status_cmd_dir/nokey_home/.local/state/lightxdm/install-choices"
sed 's/statususer/otheruser/' "$status_cmd_dir/getty.d/lightxdm-autologin.conf" >"$status_cmd_dir/other_getty.d/lightxdm-autologin.conf"
for status_nokey_case in "own|$status_cmd_dir/getty.d| --autologin" "other|$status_cmd_dir/other_getty.d|"; do
  IFS='|' read -r status_nokey_name status_nokey_getty status_nokey_tail <<<"$status_nokey_case"
  status_nokey_out=""
  status_nokey_json=""
  : >"$status_sudo_log"
  set +e
  for status_nokey_flags in "--status" "--status --json"; do
    read -r -a status_nokey_argv <<<"$status_nokey_flags"
    status_nokey_one="$(
      env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
        HOME="$status_cmd_dir/nokey_home" \
        USER=statususer \
        PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
        STATUS_SUDO_LOG="$status_sudo_log" \
        LOGIN_FILE="$status_cmd_dir/fresh_login" \
        GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
        PAM_KEYRING_STATE="$status_cmd_dir/missing-pam-keyring" \
        PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
        DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
        AUTOLOGIN_DROPIN_DIR="$status_nokey_getty" \
        bash "$REPO_ROOT/install.sh" "${status_nokey_argv[@]}" 2>/dev/null
    )"
    status_nokey_rc=$?
    if [[ $status_nokey_rc -ne 0 ]]; then
      status_cmd_report+=" [no-keyring $status_nokey_name '$status_nokey_flags': rc=$status_nokey_rc]"
    fi
    if [[ "$status_nokey_flags" == --status ]]; then
      status_nokey_out="$status_nokey_one"
    else
      status_nokey_json="$status_nokey_one"
    fi
  done
  set -e
  if [[ -s "$status_sudo_log" ||
    "$status_nokey_out" != *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages --no-keyring$status_nokey_tail"$'\n'* ]]; then
    status_cmd_report+=" [no-keyring $status_nokey_name text: sudo=$(cat "$status_sudo_log"), out=$status_nokey_out]"
  fi
  if ! JSON_OUT="$status_nokey_json" NOKEY_TAIL="$status_nokey_tail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
expected = ["--de", "xfce", "--no-packages", "--no-keyring"] + os.environ["NOKEY_TAIL"].split()
assert d["install_choices"]["reproduce_args"] == expected, d["install_choices"]
PY
  then
    status_cmd_report+=" [no-keyring $status_nokey_name json: out=$status_nokey_json]"
  fi
done

# 2d) A login file a .pacnew merge replaced: Reproduce line and reproduce_args match what --update
# would run (no --no-keyring), and --status / --status --json report the package replacement even
# after the .pacnew file was moved over the login file; a hand removal without a merge still prints
# --no-keyring and no PAM pacnew notice. So does a replaced file whose pacman log reaches back past the
# backup and shows no .pacnew since but a util-linux upgrade logged within a minute after the file's ctime
# (a silent upgrade after a hand removal), as --update leaves it; a .pacnew logged since, an earlier one
# with no package change since, or an earlier one merged after the upgrade the hook's reminder followed
# keeps the replacement. With no_keyring=1 the update can still put back GNOME's session block.
mkdir -p "$status_cmd_dir/pacnew_home/.local/state/lightxdm" "$status_cmd_dir/pacnew_off_home/.local/state/lightxdm" \
  "$status_cmd_dir/pacnew_plasma_home/.local/state/lightxdm" "$status_cmd_dir/pacnew_gnome_home/.local/state/lightxdm"
printf '%s\n' 'de=gnome' 'no_packages=1' 'no_keyring=1' >"$status_cmd_dir/pacnew_gnome_home/.local/state/lightxdm/install-choices"
printf '%s\n' 'de=i3' 'no_packages=1' >"$status_cmd_dir/pacnew_home/.local/state/lightxdm/install-choices"
printf '%s\n' 'de=i3' 'no_packages=1' 'no_keyring=1' >"$status_cmd_dir/pacnew_off_home/.local/state/lightxdm/install-choices"
printf '%s\n' 'de=plasma' 'no_packages=1' >"$status_cmd_dir/pacnew_plasma_home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$status_cmd_dir/pacnew_login.lightxdm.bak"
printf 'kwallet\n' >"$status_cmd_dir/state/pam-keyring-kwallet"
chmod 644 "$status_cmd_dir/state/pam-keyring-kwallet"
printf '%s\n' '#%PAM-1.0' '# stock login stack after a .pacnew merge' 'auth       include      system-local-login' 'session    include      system-local-login' >"$status_cmd_dir/pacnew_login"
rm -f "$status_cmd_dir/pacnew_login.pacnew"
# The login file changes 2 s or more after the backup, so the hook-reminder log can put an upgrade between them.
if ! touch_past "$status_cmd_dir/pacnew_login" "$(stat -c %Z -- "$status_cmd_dir/pacnew_login.lightxdm.bak")"; then
  status_cmd_report+=" [pacnew-merge: the login file's ctime stayed within 2 s of the backup's]"
fi
for status_log_case in "silent|c+1:upgraded" "merge|b+50:pacnew b+50:upgraded" "earlier|b-100:pacnew b-100:upgraded" \
  "hook|b-100:pacnew b-100:upgraded c-2:upgraded"; do
  read -r -a status_log_events <<<"${status_log_case#*|}"
  write_pacman_log "$status_cmd_dir/pacman-${status_log_case%%|*}.log" "$status_cmd_dir/pacnew_login" util-linux 2000 \
    "${status_log_events[@]}"
done
for status_pac_case in \
  "gnome-merge|$status_cmd_dir/pacnew_home|$status_cmd_dir/state/pam-keyring|$status_cmd_dir/pacnew_login [unmodified]|--de i3 --no-packages|--de i3 --no-packages|1" \
  "gnome-logged-merge|$status_cmd_dir/pacnew_home|$status_cmd_dir/state/pam-keyring|$status_cmd_dir/pacnew_login [unmodified]|--de i3 --no-packages|--de i3 --no-packages|1|$status_cmd_dir/pacman-merge.log" \
  "gnome-earlier-pacnew|$status_cmd_dir/pacnew_home|$status_cmd_dir/state/pam-keyring|$status_cmd_dir/pacnew_login [unmodified]|--de i3 --no-packages|--de i3 --no-packages|1|$status_cmd_dir/pacman-earlier.log" \
  "gnome-hook-reminder|$status_cmd_dir/pacnew_home|$status_cmd_dir/state/pam-keyring|$status_cmd_dir/pacnew_login [unmodified]|--de i3 --no-packages|--de i3 --no-packages|1|$status_cmd_dir/pacman-hook.log" \
  "gnome-silent-upgrade|$status_cmd_dir/pacnew_home|$status_cmd_dir/state/pam-keyring|$status_cmd_dir/pacnew_login [unmodified]|--de i3 --no-packages --no-keyring|--de i3 --no-packages --no-keyring|0|$status_cmd_dir/pacman-silent.log" \
  "gnome-hand|$status_cmd_dir/pacnew_home|$status_cmd_dir/state/pam-keyring|$status_cmd_dir/pacnew_login [modified]|--de i3 --no-packages --no-keyring|--de i3 --no-packages --no-keyring|0" \
  "gnome-merge-off|$status_cmd_dir/pacnew_off_home|$status_cmd_dir/state/pam-keyring|$status_cmd_dir/pacnew_login [unmodified]|--de i3 --no-packages --no-keyring|--de i3 --no-packages --no-keyring|0" \
  "gnome-block-merge|$status_cmd_dir/pacnew_gnome_home|$status_cmd_dir/missing-pam-keyring|$status_cmd_dir/pacnew_login [unmodified]|--de gnome --no-packages --no-keyring|--de gnome --no-packages --no-keyring|1|$status_cmd_dir/pacman-merge.log" \
  "gnome-block-silent|$status_cmd_dir/pacnew_gnome_home|$status_cmd_dir/missing-pam-keyring|$status_cmd_dir/pacnew_login [unmodified]|--de gnome --no-packages --no-keyring|--de gnome --no-packages --no-keyring|0|$status_cmd_dir/pacman-silent.log" \
  "kwallet-merge|$status_cmd_dir/pacnew_plasma_home|$status_cmd_dir/state/pam-keyring-kwallet|$status_cmd_dir/pacnew_login [unmodified]|--de plasma --no-packages|--de plasma --no-packages|1" \
  "kwallet-hand|$status_cmd_dir/pacnew_plasma_home|$status_cmd_dir/state/pam-keyring-kwallet|$status_cmd_dir/pacnew_login [modified]|--de plasma --no-packages --no-keyring|--de plasma --no-packages --no-keyring|0"; do
  IFS='|' read -r status_pac_name status_pac_home status_pac_pam status_pac_backup status_pac_expected_str status_pac_expected_args status_pac_replaced status_pac_log <<<"$status_pac_case"
  status_pac_out=""
  status_pac_json=""
  : >"$status_sudo_log"
  set +e
  for status_pac_flags in "--status" "--status --json"; do
    read -r -a status_pac_argv <<<"$status_pac_flags"
    status_pac_one="$(
      env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
        HOME="$status_pac_home" \
        USER=statususer \
        PATH="$status_no_update_path" \
        STATUS_SUDO_LOG="$status_sudo_log" \
        LOGIN_FILE="$status_cmd_dir/pacnew_login" \
        GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
        PAM_KEYRING_STATE="$status_pac_pam" \
        PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
        PACMAN_LOG_FILE="${status_pac_log:-$PACMAN_LOG_FILE}" \
        DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
        AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
        STUB_PACMAN_OWNER=util-linux \
        STUB_PACMAN_BACKUP="$status_pac_backup" \
        bash "$REPO_ROOT/install.sh" "${status_pac_argv[@]}" 2>/dev/null
    )"
    status_pac_rc=$?
    if [[ $status_pac_rc -ne 0 ]]; then
      status_cmd_report+=" [pacnew-merge $status_pac_name '$status_pac_flags': rc=$status_pac_rc]"
    fi
    if [[ "$status_pac_flags" == --status ]]; then
      status_pac_out="$status_pac_one"
    else
      status_pac_json="$status_pac_one"
    fi
  done
  set -e
  if [[ -s "$status_sudo_log" ||
    "$status_pac_out" != *$'\n'"Reproduce with: bash install.sh $status_pac_expected_str"$'\n'* ]]; then
    status_cmd_report+=" [pacnew-merge $status_pac_name text: sudo=$(cat "$status_sudo_log"), out=$status_pac_out]"
  fi
  if [[ "$status_pac_replaced" == 1 ]]; then
    if [[ "$status_pac_expected_str" != *" --no-keyring"* && "$status_pac_out" == *" --no-keyring"* ]]; then
      status_cmd_report+=" [pacnew-merge $status_pac_name unexpectedly has --no-keyring: out=$status_pac_out]"
    fi
    if [[ "$status_pac_out" != *$'\n'"PAM pacnew: $status_cmd_dir/pacnew_login looks package-replaced (run $status_install_cmd)"$'\n'* ||
      "$status_pac_out" == *"waiting"* ]]; then
      status_cmd_report+=" [pacnew-merge $status_pac_name missing replaced line: out=$status_pac_out]"
    fi
  elif [[ "$status_pac_out" == *"PAM pacnew:"* ]]; then
    status_cmd_report+=" [pacnew-merge $status_pac_name unexpected PAM pacnew line: out=$status_pac_out]"
  fi
  if ! JSON_OUT="$status_pac_json" EXPECTED_ARGS="$status_pac_expected_args" EXPECTED_REPLACED="$status_pac_replaced" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
expected = os.environ["EXPECTED_ARGS"].split()
replaced = os.environ["EXPECTED_REPLACED"] == "1"
assert d["install_choices"]["reproduce_args"] == expected, d["install_choices"]
assert d["pam"]["pacnew_waiting"] is False, d["pam"]
assert d["pam"]["pacnew_package_replaced"] is replaced, d["pam"]
PY
  then
    status_cmd_report+=" [pacnew-merge $status_pac_name json: out=$status_pac_json]"
  fi
done

# When lightxdm-update is on PATH (with or without a waiting .pacnew), the replaced-login line names it. A waiting .pacnew
# counts with the saved no_keyring=1 too.
for status_rep_case in "0 pacnew_home" "1 pacnew_home" "1 pacnew_off_home"; do
  read -r status_rep_pacnew status_rep_home <<<"$status_rep_case"
  if [[ $status_rep_pacnew -eq 1 ]]; then
    : >"$status_cmd_dir/pacnew_login.pacnew"
    status_rep_expect="PAM pacnew: $status_cmd_dir/pacnew_login.pacnew waiting; $status_cmd_dir/pacnew_login looks package-replaced (run lightxdm-update)"
  else
    rm -f "$status_cmd_dir/pacnew_login.pacnew"
    status_rep_expect="PAM pacnew: $status_cmd_dir/pacnew_login looks package-replaced (run lightxdm-update)"
  fi
  set +e
  status_rep_out="$(
    env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
      HOME="$status_cmd_dir/$status_rep_home" \
      USER=statususer \
      PATH="$status_cmd_dir/update_bin:$status_no_update_path" \
      STATUS_SUDO_LOG="$status_sudo_log" \
      LOGIN_FILE="$status_cmd_dir/pacnew_login" \
      GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
      PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
      DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
      STUB_PACMAN_OWNER=util-linux \
      STUB_PACMAN_BACKUP="$status_cmd_dir/pacnew_login [unmodified]" \
      bash "$REPO_ROOT/install.sh" --status 2>&1
  )"
  status_rep_rc=$?
  status_rep_json="$(
    env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
      HOME="$status_cmd_dir/$status_rep_home" \
      USER=statususer \
      PATH="$status_cmd_dir/update_bin:$status_no_update_path" \
      STATUS_SUDO_LOG="$status_sudo_log" \
      LOGIN_FILE="$status_cmd_dir/pacnew_login" \
      GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
      PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
      DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
      STUB_PACMAN_OWNER=util-linux \
      STUB_PACMAN_BACKUP="$status_cmd_dir/pacnew_login [unmodified]" \
      bash "$REPO_ROOT/install.sh" --status --json 2>/dev/null
  )"
  status_rep_json_rc=$?
  set -e
  if [[ $status_rep_rc -ne 0 || $status_rep_json_rc -ne 0 ||
    "$status_rep_out" != *$'\n'"$status_rep_expect"$'\n'* ]] ||
    ! JSON_OUT="$status_rep_json" EXPECT_WAITING="$status_rep_pacnew" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["pam"]["pacnew_waiting"] is (os.environ["EXPECT_WAITING"] == "1"), d["pam"]
assert d["pam"]["pacnew_package_replaced"] is True, d["pam"]
PY
  then
    status_cmd_report+=" [pacnew-replaced pacnew=$status_rep_pacnew $status_rep_home: rc=$status_rep_rc/$status_rep_json_rc, out=$status_rep_out, json=$status_rep_json]"
  fi
done
rm -f "$status_cmd_dir/pacnew_login.pacnew"

# --update refuses without a saved desktop and while an install for another desktop is unfinished, so each PAM pacnew text
# then names the --pam-only repair, with the recorded keyring of a custom session, and that command runs. An interrupted
# --update is no obstacle. oldwm has no template: --recover stops for it, as for a desktop that was removed.
mkdir -p "$status_cmd_dir/refuse_home/.config/lightxdm" "$status_cmd_dir/refuse_state/lightxdm" "$status_cmd_dir/refuse_bin"
printf '#!/bin/sh\nexec true\n' >"$status_cmd_dir/refuse_home/.config/lightxdm/.xinitrc-mywm"
printf '#!/usr/bin/env bash\nexit 0\n' >"$status_cmd_dir/refuse_bin/startxfce4"
chmod +x "$status_cmd_dir/refuse_bin/startxfce4"
status_refuse_run() {
  env -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
    HOME="$status_cmd_dir/refuse_home" \
    XDG_STATE_HOME="$status_cmd_dir/refuse_state" \
    USER=statususer \
    PATH="$status_cmd_dir/refuse_bin:$status_cmd_dir/update_bin:$status_no_update_path" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    LOGIN_FILE="$status_cmd_dir/pacnew_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
    STUB_PACMAN_OWNER=util-linux \
    STUB_PACMAN_BACKUP="$status_cmd_dir/pacnew_login [$status_refuse_backup]" \
    bash "$REPO_ROOT/install.sh" "$@" 2>&1
}
for status_refuse_case in \
  "first install||de=i3 update=0|--pam-only --de i3" \
  "first install, custom desktop||de=mywm update=0|--pam-only --de mywm --keyring gnome" \
  "no desktop known|||--pam-only --de <id>" \
  "switch|de=xfce|de=i3 update=0|--pam-only --de xfce" \
  "switch, keyring off|de=xfce no_keyring=1|de=i3 update=0|--pam-only --de xfce --no-keyring" \
  "switch, saved desktop gone|de=oldwm no_packages=1|de=i3 update=0|--pam-only --de i3" \
  "interrupted --update|de=i3|de=xfce update=1|" \
  "same desktop unfinished|de=i3|de=i3 update=0|" \
  "unfinished install without a desktop|de=i3|update=0|" \
  "normal install|de=i3||"; do
  IFS='|' read -r status_refuse_name status_refuse_saved status_refuse_pending status_refuse_args <<<"$status_refuse_case"
  rm -f "$status_cmd_dir/refuse_state/lightxdm"/install-*
  [[ -z "$status_refuse_saved" ]] || printf '%s\n' "${status_refuse_saved// /$'\n'}" >"$status_cmd_dir/refuse_state/lightxdm/install-choices"
  [[ -z "$status_refuse_pending" ]] || printf '%s\n' "${status_refuse_pending// /$'\n'}" >"$status_cmd_dir/refuse_state/lightxdm/install-pending"
  status_refuse_cmd="${status_refuse_args:+$CMD_INSTALL $status_refuse_args}"
  status_refuse_cmd="${status_refuse_cmd:-lightxdm-update}"
  for status_refuse_text in "waiting; $status_cmd_dir/pacnew_login looks package-replaced (run $status_refuse_cmd)" \
    "looks package-replaced (run $status_refuse_cmd)" "waiting (merge carefully without dropping lightXDM PAM lines, or preview "; do
    # With keyring unlock off, --status reports a replaced file only while the .pacnew is there.
    [[ "$status_refuse_name" != "switch, keyring off" || "$status_refuse_text" != looks* ]] || continue
    status_refuse_file="$status_cmd_dir/pacnew_login.pacnew" status_refuse_backup="unmodified"
    printf '# packaged login.pacnew\n' >"$status_refuse_file"
    case "$status_refuse_text" in
      looks*) rm -f "$status_refuse_file"; status_refuse_file="$status_cmd_dir/pacnew_login" ;;
      "waiting ("*) status_refuse_backup="modified" ;;
    esac
    status_refuse_out="$(status_refuse_run --status)" || true
    [[ "$status_refuse_out" == *$'\n'"PAM pacnew: $status_refuse_file $status_refuse_text"* ]] ||
      status_cmd_report+=" [pacnew command, $status_refuse_name: no [$status_refuse_text] in out=$status_refuse_out]"
  done
  if [[ -n "$status_refuse_args" && "$status_refuse_args" != *"<id>"* ]]; then
    read -r -a status_refuse_argv <<<"$status_refuse_args"
    status_refuse_out="$(status_refuse_run "${status_refuse_argv[@]}" --dry-run)" ||
      status_cmd_report+=" [pacnew command, $status_refuse_name: $status_refuse_args stops: out=$status_refuse_out]"
  fi
done
# The owner runs the command that a second account reads there, so what that account saved or left unfinished does not count.
status_second_owner="$status_cmd_dir/second_owner/owner-uid"
status_second_other="$(((EUID == 0 ? 1000 : EUID) + 1))"
status_second_for="for the machine login owner (UID $status_second_other)"
install -d -m755 -- "${status_second_owner%/*}"
printf '%s\n' "$status_second_other" >"$status_second_owner"
chmod 644 "$status_second_owner"
for status_refuse_case in "no desktop saved||" "switch|de=xfce|de=i3 update=0" "keyring off|de=i3 no_keyring=1|"; do
  IFS='|' read -r status_refuse_name status_refuse_saved status_refuse_pending <<<"$status_refuse_case"
  rm -f "$status_cmd_dir/refuse_state/lightxdm"/install-*
  [[ -z "$status_refuse_saved" ]] || printf '%s\n' "${status_refuse_saved// /$'\n'}" >"$status_cmd_dir/refuse_state/lightxdm/install-choices"
  [[ -z "$status_refuse_pending" ]] || printf '%s\n' "${status_refuse_pending// /$'\n'}" >"$status_cmd_dir/refuse_state/lightxdm/install-pending"
  for status_refuse_text in ".pacnew waiting; $status_cmd_dir/pacnew_login looks package-replaced ($status_second_for: run lightxdm-update)" \
    " looks package-replaced ($status_second_for: run lightxdm-update)" \
    ".pacnew waiting ($status_second_for: merge carefully without dropping lightXDM PAM lines, or preview automatic takeover with: $CMD_INSTALL --pam-only --take-pacnew --dry-run)"; do
    status_refuse_backup="unmodified"
    printf '# packaged login.pacnew\n' >"$status_cmd_dir/pacnew_login.pacnew"
    case "$status_refuse_text" in
      " looks"*) rm -f "$status_cmd_dir/pacnew_login.pacnew" ;;
      ".pacnew waiting ("*) status_refuse_backup="modified" ;;
    esac
    status_refuse_out="$(SUDO_UID="$((status_second_other - 1))" MACHINE_OWNER_FILE="$status_second_owner" status_refuse_run --status)" || true
    [[ "$status_refuse_out" == *$'\n'"PAM pacnew: $status_cmd_dir/pacnew_login$status_refuse_text"$'\n'* ]] ||
      status_cmd_report+=" [pacnew command for a second account, $status_refuse_name: no [$status_refuse_text] in out=$status_refuse_out]"
  done
done
rm -f "$status_cmd_dir/pacnew_login.pacnew"

# A kept .lightxdm.bak with no keyring record (after uninstall or on a --no-keyring install) and a
# healthy install with lightXDM's keyring lines in place never report a package-replaced login or
# call pacman when no .pacnew is waiting.
status_pacman_log="$status_cmd_dir/pacman.log"
cp "$status_cmd_dir/fresh_login" "$status_cmd_dir/active_login.lightxdm.bak"
rm -f "$status_cmd_dir/active_login.pacnew"
for status_skip_pac_case in \
  "uninstalled|$status_cmd_dir/fresh_home|$status_cmd_dir/pacnew_login|$status_cmd_dir/missing-pam-keyring|" \
  "no-keyring|$status_cmd_dir/nokey_home|$status_cmd_dir/pacnew_login|$status_cmd_dir/missing-pam-keyring|--de xfce --no-packages --no-keyring" \
  "healthy|$status_cmd_dir/active_home|$status_cmd_dir/active_login|$status_cmd_dir/state/pam-keyring|--de gnome --no-packages --session-journal on"; do
  IFS='|' read -r status_skip_name status_skip_home status_skip_login status_skip_pam status_skip_repro <<<"$status_skip_pac_case"
  status_skip_out=""
  status_skip_json=""
  : >"$status_sudo_log"
  : >"$status_pacman_log"
  set +e
  for status_skip_flags in "--status" "--status --json"; do
    read -r -a status_skip_argv <<<"$status_skip_flags"
    status_skip_one="$(
      env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
        HOME="$status_skip_home" \
        USER=statususer \
        PATH="$status_no_update_path" \
        STATUS_SUDO_LOG="$status_sudo_log" \
        STUB_LOG="$status_pacman_log" \
        LOGIN_FILE="$status_skip_login" \
        GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$status_skip_pam" \
        PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
        DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
        AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
        STUB_PACMAN_OWNER=util-linux \
        STUB_PACMAN_BACKUP="$status_skip_login [unmodified]" \
        bash "$REPO_ROOT/install.sh" "${status_skip_argv[@]}" 2>/dev/null
    )"
    status_skip_rc=$?
    if [[ $status_skip_rc -ne 0 ]]; then
      status_cmd_report+=" [skip-pacman $status_skip_name '$status_skip_flags': rc=$status_skip_rc]"
    fi
    if [[ "$status_skip_flags" == --status ]]; then
      status_skip_out="$status_skip_one"
    else
      status_skip_json="$status_skip_one"
    fi
  done
  set -e
  if [[ -s "$status_sudo_log" || -s "$status_pacman_log" || "$status_skip_out" == *"PAM pacnew:"* ]]; then
    status_cmd_report+=" [skip-pacman $status_skip_name: sudo=$(cat "$status_sudo_log"), pacman=$(cat "$status_pacman_log"), out=$status_skip_out]"
  fi
  if [[ -n "$status_skip_repro" && "$status_skip_out" != *$'\n'"Reproduce with: bash install.sh $status_skip_repro"$'\n'* ]]; then
    status_cmd_report+=" [skip-pacman $status_skip_name repro: out=$status_skip_out]"
  fi
  if ! JSON_OUT="$status_skip_json" EXPECTED_REPRO="$status_skip_repro" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
repro = os.environ["EXPECTED_REPRO"]
expected = repro.split() if repro else None
assert d["install_choices"]["reproduce_args"] == expected, d["install_choices"]
assert d["pam"]["pacnew_waiting"] is False, d["pam"]
assert d["pam"]["pacnew_package_replaced"] is False, d["pam"]
PY
  then
    status_cmd_report+=" [skip-pacman $status_skip_name json: out=$status_skip_json]"
  fi
done
rm -f "$status_cmd_dir/active_login.lightxdm.bak"

# 2e) GNOME session-type PAM block gated on another user reports that user and the --pam-only fix in --status and --status --json for gnome/unknown, while non-GNOME installs treat it as configured.
sed 's/statususer/otheruser/' "$status_cmd_dir/active_login" >"$status_cmd_dir/other_user_login"
: >"$status_sudo_log"
set +e
status_other_gnome_out="$(
  env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
    HOME="$status_cmd_dir/active_home" \
    USER=statususer \
    PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    LOGIN_FILE="$status_cmd_dir/other_user_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
    bash "$REPO_ROOT/install.sh" --status 2>&1
)"
status_other_gnome_rc=$?
status_other_gnome_json="$(
  env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
    HOME="$status_cmd_dir/active_home" \
    USER=statususer \
    PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    LOGIN_FILE="$status_cmd_dir/other_user_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
    bash "$REPO_ROOT/install.sh" --status --json 2>/dev/null
)"
status_other_gnome_json_rc=$?
status_other_xfce_out="$(
  env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
    HOME="$status_cmd_dir/nokey_home" \
    USER=statususer \
    PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    LOGIN_FILE="$status_cmd_dir/other_user_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
    bash "$REPO_ROOT/install.sh" --status 2>&1
)"
status_other_xfce_rc=$?
status_other_xfce_json="$(
  env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
    HOME="$status_cmd_dir/nokey_home" \
    USER=statususer \
    PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    LOGIN_FILE="$status_cmd_dir/other_user_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
    bash "$REPO_ROOT/install.sh" --status --json 2>/dev/null
)"
status_other_xfce_json_rc=$?
set -e
if [[ $status_other_gnome_rc -ne 0 || $status_other_gnome_json_rc -ne 0 ||
  $status_other_xfce_rc -ne 0 || $status_other_xfce_json_rc -ne 0 || -s "$status_sudo_log" ||
  "$status_other_gnome_out" != *"PAM GNOME session type: configured for otheruser ($status_cmd_dir/state/gnome-session-type.conf) — rewrite for statususer with: "*"install.sh --pam-only --de gnome"* ||
  "$status_other_xfce_out" != *"PAM GNOME session type: configured ($status_cmd_dir/state/gnome-session-type.conf)"* ||
  "$status_other_xfce_out" == *"otheruser"* ||
  "$status_other_xfce_out" == *"--pam-only --de gnome"* ]] ||
  ! JSON_OUT="$status_other_gnome_json" XFCE_JSON="$status_other_xfce_json" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["pam"]["gnome_session_type"] == "other-user", d["pam"]
x = json.loads(os.environ["XFCE_JSON"])
assert x["pam"]["gnome_session_type"] == "configured", x["pam"]
PY
then
  status_cmd_report+=" [other-user gnome block: rc=$status_other_gnome_rc/$status_other_gnome_json_rc/$status_other_xfce_rc/$status_other_xfce_json_rc, sudo=$(cat "$status_sudo_log"), out=$status_other_gnome_out, xfce_out=$status_other_xfce_out, json=$status_other_gnome_json, xfce_json=$status_other_xfce_json]"
fi

# 2f) For an account that is not the recorded owner, --status names the transfer of the ownership instead, for the block of the other
# account and for a missing one; the ids in --json stay, and it still needs no sudo.
sed '/^# lightXDM: GNOME on TTY1/,+3d' "$status_cmd_dir/active_login" >"$status_cmd_dir/no_block_login"
status_second_steps="GNOME's block serves the machine login owner (UID $status_second_other) alone. Moving it to statususer is a decision for both accounts: UID $status_second_other can then no longer change the shared login and loses a GNOME block of their own. If both agree, run: sudo $CMD_INSTALL --set-owner statususer, then as statususer: $CMD_INSTALL --pam-only --de gnome"
: >"$status_sudo_log"
for status_second_row in "other_user_login|other-user|gnome-session-type.conf|configured for otheruser ($status_cmd_dir/state/gnome-session-type.conf)" \
  "no_block_login|not-configured|no-such.conf|not configured"; do
  IFS='|' read -r status_second_login status_second_id status_second_conf status_second_text <<<"$status_second_row"
  status_second_out=()
  for status_second_opts in "--status" "--status --json"; do
    # shellcheck disable=SC2086  # one or two options
    status_second_out+=("$(
      env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE -u SUDO_USER \
        SUDO_UID="$((status_second_other - 1))" \
        HOME="$status_cmd_dir/active_home" \
        USER=statususer \
        PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
        STATUS_SUDO_LOG="$status_sudo_log" \
        MACHINE_OWNER_FILE="$status_second_owner" \
        LOGIN_FILE="$status_cmd_dir/$status_second_login" \
        GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/$status_second_conf" \
        PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
        DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
        AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
        bash "$REPO_ROOT/install.sh" $status_second_opts 2>&1 || true
    )")
  done
  if [[ -s "$status_sudo_log" || "${status_second_out[0]}"$'\n' != *$'\n'"PAM GNOME session type: $status_second_text — $status_second_steps"$'\n'* ||
    "${status_second_out[1]}" != *"\"gnome_session_type\": \"$status_second_id\""* ]]; then
    status_cmd_report+=" [$status_second_login for a second account: sudo=$(cat "$status_sudo_log"), out=${status_second_out[0]}, json=${status_second_out[1]}]"
  fi
done

# 3) Unreadable PAM and state files stay read-only without sudo or Permission denied.
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$status_cmd_dir/priv"
  printf 'gnome\n' >"$status_cmd_dir/priv/pam-keyring"
  printf 'sddm.service\n' >"$status_cmd_dir/priv/disabled-display-managers"
  cp "$status_cmd_dir/active_login" "$status_cmd_dir/priv/login"
  chmod 000 "$status_cmd_dir/priv/pam-keyring" "$status_cmd_dir/priv/disabled-display-managers" "$status_cmd_dir/priv/login"
  : >"$status_sudo_log"
  set +e
  status_priv_out="$(
    env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
      HOME="$status_cmd_dir/fresh_home" \
      USER=statususer \
      PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
      STATUS_SUDO_LOG="$status_sudo_log" \
      LOGIN_FILE="$status_cmd_dir/priv/login" \
      GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$status_cmd_dir/priv/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
      DM_STATE_FILE="$status_cmd_dir/priv/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" --status 2>&1
  )"
  status_priv_rc=$?
  set -e
  chmod 600 "$status_cmd_dir/priv/pam-keyring" "$status_cmd_dir/priv/disabled-display-managers" "$status_cmd_dir/priv/login"
  if [[ $status_priv_rc -ne 0 || -s "$status_sudo_log" ||
    "$status_priv_out" == *"Permission denied"* ||
    "$status_priv_out" != *"PAM keyring record: unknown (needs root)"* ||
    "$status_priv_out" != *"PAM keyring ($status_cmd_dir/priv/login): unknown (needs root)"* ||
    "$status_priv_out" != *"PAM GNOME session type: unknown (needs root)"* ||
    "$status_priv_out" != *"Disabled display managers: unknown (needs root)"* ]]; then
    status_cmd_report+=" [unreadable: rc=$status_priv_rc, sudo=$(cat "$status_sudo_log"), out=$status_priv_out]"
  fi

  mkdir -p "$status_cmd_dir/priv_gnome_dir"
  printf '%s\n' '#%PAM-1.0' 'session include system-local-login' >"$status_cmd_dir/readable_no_block_login"
  printf '%s\n' \
    '#%PAM-1.0' \
    '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' \
    'session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1' \
    'session    [success=1 default=ignore] pam_succeed_if.so quiet user != statususer' \
    "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$status_cmd_dir/priv_gnome_dir/gnome-session-type.conf" \
    'session    include      system-local-login' >"$status_cmd_dir/readable_with_block_login"
  printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$status_cmd_dir/priv_gnome_dir/gnome-session-type.conf"
  chmod 000 "$status_cmd_dir/priv_gnome_dir"
  set +e
  status_gnome_dir_priv_out="$(
    env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
      HOME="$status_cmd_dir/fresh_home" USER=statususer PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
      STATUS_SUDO_LOG="$status_sudo_log" LOGIN_FILE="$status_cmd_dir/readable_no_block_login" \
      GNOME_SESSION_TYPE_DEST="$status_cmd_dir/priv_gnome_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$status_cmd_dir/missing" PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing" \
      DM_STATE_FILE="$status_cmd_dir/missing" AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" --status 2>&1
  )"
  status_gnome_dir_priv_rc=$?
  status_gnome_block_priv_out="$(
    env -u XDG_STATE_HOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
      HOME="$status_cmd_dir/fresh_home" USER=statususer PATH="$status_cmd_dir/bin:$STUB_BIN:$PATH" \
      STATUS_SUDO_LOG="$status_sudo_log" LOGIN_FILE="$status_cmd_dir/readable_with_block_login" \
      GNOME_SESSION_TYPE_DEST="$status_cmd_dir/priv_gnome_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$status_cmd_dir/missing" PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing" \
      DM_STATE_FILE="$status_cmd_dir/missing" AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" --status 2>&1
  )"
  status_gnome_block_priv_rc=$?
  set -e
  chmod 755 "$status_cmd_dir/priv_gnome_dir"
  if [[ $status_gnome_dir_priv_rc -ne 0 || "$status_gnome_dir_priv_out" != *"PAM GNOME session type: unknown (needs root)"* ]]; then
    status_cmd_report+=" [unreadable gnome dir: rc=$status_gnome_dir_priv_rc, out=$status_gnome_dir_priv_out]"
  fi
  if [[ $status_gnome_block_priv_rc -ne 0 || "$status_gnome_block_priv_out" == *"Permission denied"* ||
    "$status_gnome_block_priv_out" != *"PAM GNOME session type: block present ($status_cmd_dir/priv_gnome_dir/gnome-session-type.conf: unknown, needs root)"* ]]; then
    status_cmd_report+=" [block-present-needs-root: rc=$status_gnome_block_priv_rc, out=$status_gnome_block_priv_out]"
  fi
fi

# 3b) Login shell hook status reporting in --status prose output.
mkdir -p "$status_cmd_dir/shell_bin" "$status_cmd_dir/sh_bash_home" \
  "$status_cmd_dir/sh_zsh_home/.config/zsh" "$status_cmd_dir/sh_fish_missing" \
  "$status_cmd_dir/outside_zdotdir"
cp "$status_cmd_dir/bin/sudo" "$status_cmd_dir/shell_bin/sudo"
cp "$status_cmd_dir/bin/systemctl" "$status_cmd_dir/shell_bin/systemctl"
cat >"$status_cmd_dir/shell_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && "${2:-}" == "statususer" && -n "${STATUS_LOGIN_SHELL:-}" ]]; then
  printf 'statususer:x:1000:1000::%s:%s\n' "${HOME:-/tmp}" "$STATUS_LOGIN_SHELL"
  exit 0
fi
exit 2
EOF
chmod +x "$status_cmd_dir/shell_bin/sudo" "$status_cmd_dir/shell_bin/systemctl" "$status_cmd_dir/shell_bin/getent"
cat >"$status_cmd_dir/sh_bash_home/.bash_profile" <<'EOF'
[[ -z $DISPLAY && $XDG_VTNR -eq 1 ]] && exec startx
EOF
cat >"$status_cmd_dir/sh_zsh_home/.config/zsh/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
[[ -z "${DISPLAY:-}" && "${XDG_VTNR:-}" -eq 1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF

run_status_shell_prose() {
  local sh_home="$1" sh_user="$2" sh_bin="$3" sh_zdotdir="$4"
  shift 4
  env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
    ${sh_zdotdir:+ZDOTDIR="$sh_zdotdir"} \
    HOME="$sh_home" \
    USER="$sh_user" \
    STATUS_LOGIN_SHELL="$sh_bin" \
    PATH="$status_cmd_dir/shell_bin:$STUB_BIN:$PATH" \
    STATUS_SUDO_LOG="$status_sudo_log" \
    LOGIN_FILE="$status_cmd_dir/fresh_login" \
    GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
    PAM_KEYRING_STATE="$status_cmd_dir/missing-pam-keyring" \
    PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
    DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
    AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
    ZSHENV_FILE=/nonexistent bash "$REPO_ROOT/install.sh" --status "$@" 2>&1
}

set +e
st_bash_out="$(run_status_shell_prose "$status_cmd_dir/sh_bash_home" statususer /usr/bin/bash "")"
st_bash_rc=$?
st_zsh_out="$(run_status_shell_prose "$status_cmd_dir/sh_zsh_home" statususer /usr/bin/zsh "$status_cmd_dir/sh_zsh_home/.config/zsh")"
st_zsh_rc=$?
st_fish_out="$(run_status_shell_prose "$status_cmd_dir/sh_fish_missing" statususer /usr/bin/fish "")"
st_fish_rc=$?
st_zout_out="$(run_status_shell_prose "$status_cmd_dir/sh_zsh_home" statususer /bin/zsh "$status_cmd_dir/outside_zdotdir")"
st_zout_rc=$?
st_sh_out="$(run_status_shell_prose "$status_cmd_dir/fresh_home" statususer /bin/sh "")"
st_sh_rc=$?
st_unk_out="$(run_status_shell_prose "$status_cmd_dir/fresh_home" unknownstatususer "" "")"
st_unk_rc=$?
set -e

if [[ $st_bash_rc -ne 0 || -s "$status_sudo_log" || "$st_bash_out" != *"Login shell: /usr/bin/bash — configured (~/.bash_profile)"* ]]; then
  status_cmd_report+=" [shell bash: rc=$st_bash_rc out=$st_bash_out]"
fi
if [[ $st_zsh_rc -ne 0 || "$st_zsh_out" != *"Login shell: /usr/bin/zsh — managed (~/.config/zsh/.zprofile)"* ]]; then
  status_cmd_report+=" [shell zsh: rc=$st_zsh_rc out=$st_zsh_out]"
fi
if [[ $st_fish_rc -ne 0 || "$st_fish_out" != *"Login shell: /usr/bin/fish — missing (~/.config/fish/config.fish)"* ]]; then
  status_cmd_report+=" [shell fish: rc=$st_fish_rc out=$st_fish_out]"
fi
if [[ $st_zout_rc -ne 0 || "$st_zout_out" != *"Login shell: /bin/zsh — \$ZDOTDIR/.zprofile (outside HOME)"* ]]; then
  status_cmd_report+=" [shell zsh outside: rc=$st_zout_rc out=$st_zout_out]"
fi
if [[ $st_sh_rc -ne 0 || "$st_sh_out" != *"Login shell: /bin/sh — unsupported (manual hook needed)"* ]]; then
  status_cmd_report+=" [shell unsupported: rc=$st_sh_rc out=$st_sh_out]"
fi
if [[ $st_unk_rc -ne 0 || "$st_unk_out" != *"Login shell: unknown"* ]]; then
  status_cmd_report+=" [shell unknown: rc=$st_unk_rc out=$st_unk_out]"
fi

cat >"$status_cmd_dir/sh_zsh_home/.zshenv" <<'EOF'
ZDOTDIR=$HOME/.config/zsh
EOF
st_unseen_rc=0 st_unseen_js_rc=0
st_unseen_out="$(run_status_shell_prose "$status_cmd_dir/sh_zsh_home" statususer /usr/bin/zsh "")" || st_unseen_rc=$?
st_unseen_js="$(run_status_shell_prose "$status_cmd_dir/sh_zsh_home" statususer /usr/bin/zsh "" --json)" || st_unseen_js_rc=$?
if [[ $st_unseen_rc -eq 0 && $st_unseen_js_rc -eq 0 &&
  "$st_unseen_out" == *".zshenv sets ZDOTDIR, so zsh reads another .zprofile than ~/.zprofile"* &&
  ! -s "$status_sudo_log" ]] &&
  python3 -B - "$st_unseen_js" <<'PYTEST'
import json, sys
hook = json.loads(sys.argv[1])["shell_hook"]
assert hook["state"] == "unseen-zdotdir", hook
assert ".zshenv sets ZDOTDIR" in hook["detail"], hook
PYTEST
then
  pass "status reports ZDOTDIR set inside zsh in text and JSON"
else
  fail "status unseen ZDOTDIR (rc=$st_unseen_rc/$st_unseen_js_rc, out=$st_unseen_out, json=$st_unseen_js)"
fi
rm -- "$status_cmd_dir/sh_zsh_home/.zshenv"

# 3b) Managed shell hook and managed GPG block in --status: Reproduce line and reproduce_args append
# --setup-shell <zsh|fish> and --setup-gpg <backend> [--gpg-ssh].
cat >"$status_cmd_dir/plasma_login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       [default=ignore]   pam_kwallet5.so
session    include      system-local-login
session    optional   pam_kwallet5.so auto_start
EOF
printf 'kwallet\n' >"$status_cmd_dir/state/pam-keyring-kwallet"

mkdir -p "$status_cmd_dir/pinentry_bin"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$status_cmd_dir/pinentry_bin/pinentry-gnome3"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$status_cmd_dir/pinentry_bin/pinentry-qt"
chmod +x "$status_cmd_dir/pinentry_bin/pinentry-gnome3" "$status_cmd_dir/pinentry_bin/pinentry-qt"

mkdir -p "$status_cmd_dir/managed_home/.local/state/lightxdm" "$status_cmd_dir/managed_home/.gnupg"
printf '%s\n' 'de=gnome' 'no_packages=1' >"$status_cmd_dir/managed_home/.local/state/lightxdm/install-choices"
cat >"$status_cmd_dir/managed_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
[[ -z "${DISPLAY:-}" && "${XDG_VTNR:-}" -eq 1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
cat >"$status_cmd_dir/managed_home/.gnupg/gpg-agent.conf" <<EOF
# >>> lightXDM GPG setup >>>
pinentry-program $status_cmd_dir/pinentry_bin/pinentry-gnome3
# <<< lightXDM GPG setup <<<
EOF

mkdir -p "$status_cmd_dir/managed_ssh_home/.local/state/lightxdm" "$status_cmd_dir/managed_ssh_home/.gnupg"
printf '%s\n' 'de=plasma' 'no_packages=1' >"$status_cmd_dir/managed_ssh_home/.local/state/lightxdm/install-choices"
cat >"$status_cmd_dir/managed_ssh_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
[[ -z "${DISPLAY:-}" && "${XDG_VTNR:-}" -eq 1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
cat >"$status_cmd_dir/managed_ssh_home/.gnupg/gpg-agent.conf" <<EOF
# >>> lightXDM GPG setup >>>
pinentry-program $status_cmd_dir/pinentry_bin/pinentry-qt
enable-ssh-support
# <<< lightXDM GPG setup <<<
EOF

mkdir -p "$status_cmd_dir/managed_fish_home/.local/state/lightxdm" "$status_cmd_dir/managed_fish_home/.config/fish" \
  "$status_cmd_dir/managed_fish_home/.gnupg"
printf '%s\n' 'de=i3' 'no_packages=1' >"$status_cmd_dir/managed_fish_home/.local/state/lightxdm/install-choices"
cat >"$status_cmd_dir/managed_fish_home/.config/fish/config.fish" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
if status is-login; and test (tty) = /dev/tty1; and test -z "$DISPLAY"
    exec startx
end
# <<< lightXDM TTY1 auto-start <<<
EOF
cat >"$status_cmd_dir/managed_fish_home/.gnupg/gpg-agent.conf" <<EOF
# >>> lightXDM GPG setup >>>
pinentry-program $status_cmd_dir/pinentry_bin/pinentry-gnome3
# <<< lightXDM GPG setup <<<
EOF

for status_m_case in \
  "gnome|$status_cmd_dir/managed_home|/usr/bin/zsh|$status_cmd_dir/active_login|$status_cmd_dir/state/pam-keyring|--de gnome --no-packages --setup-shell zsh --setup-gpg gnome|--de gnome --no-packages --setup-shell zsh --setup-gpg gnome" \
  "kwallet-ssh|$status_cmd_dir/managed_ssh_home|/usr/bin/zsh|$status_cmd_dir/plasma_login|$status_cmd_dir/state/pam-keyring-kwallet|--de plasma --no-packages --setup-shell zsh --setup-gpg kwallet --gpg-ssh|--de plasma --no-packages --setup-shell zsh --setup-gpg kwallet --gpg-ssh" \
  "fish-gnome|$status_cmd_dir/managed_fish_home|/usr/bin/fish|$status_cmd_dir/active_login|$status_cmd_dir/state/pam-keyring|--de i3 --no-packages --setup-shell fish --setup-gpg gnome|--de i3 --no-packages --setup-shell fish --setup-gpg gnome"; do
  IFS='|' read -r status_m_name status_m_home status_m_shell status_m_login status_m_pam status_m_expected_str status_m_expected_args <<<"$status_m_case"
  status_m_out=""
  status_m_json=""
  : >"$status_sudo_log"
  set +e
  for status_m_flags in "--status" "--status --json"; do
    read -r -a status_m_argv <<<"$status_m_flags"
    status_m_one="$(
      env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
        HOME="$status_m_home" \
        USER=statususer \
        STATUS_LOGIN_SHELL="$status_m_shell" \
        PATH="$status_cmd_dir/shell_bin:$STUB_BIN:$PATH" \
        STATUS_SUDO_LOG="$status_sudo_log" \
        LOGIN_FILE="$status_m_login" \
        GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
        PAM_KEYRING_STATE="$status_m_pam" \
        PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
        DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
        AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
        PINENTRY_GNOME_BIN="$status_cmd_dir/pinentry_bin/pinentry-gnome3" \
        PINENTRY_QT_BIN="$status_cmd_dir/pinentry_bin/pinentry-qt" \
        bash "$REPO_ROOT/install.sh" "${status_m_argv[@]}" 2>/dev/null
    )"
    status_m_rc=$?
    if [[ $status_m_rc -ne 0 ]]; then
      status_cmd_report+=" [managed-reproduce $status_m_name '$status_m_flags': rc=$status_m_rc]"
    fi
    if [[ "$status_m_flags" == --status ]]; then
      status_m_out="$status_m_one"
    else
      status_m_json="$status_m_one"
    fi
  done
  set -e
  if [[ -s "$status_sudo_log" ||
    "$status_m_out" != *$'\n'"Reproduce with: bash install.sh $status_m_expected_str"$'\n'* ]]; then
    status_cmd_report+=" [managed-reproduce $status_m_name text: sudo=$(cat "$status_sudo_log"), out=$status_m_out]"
  fi
  if ! JSON_OUT="$status_m_json" EXPECTED_ARGS="$status_m_expected_args" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
expected = os.environ["EXPECTED_ARGS"].split()
assert d["install_choices"]["reproduce_args"] == expected, d["install_choices"]
PY
  then
    status_cmd_report+=" [managed-reproduce $status_m_name json: out=$status_m_json]"
  fi
done

# 3c) A symlinked or directory session-journal marker keeps the enabled row and tty1.session_journal
# true, while Reproduce and reproduce_args omit --session-journal on because install.sh refuses
# symlinked or non-regular markers; the printed Reproduce arguments succeed in --dry-run.
cat >"$status_cmd_dir/sj_login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       [default=ignore]   pam_gnome_keyring.so
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
: >"$status_cmd_dir/sj_marker_target"
mkdir -p "$status_cmd_dir/sj_sym_home/.config/lightxdm" "$status_cmd_dir/sj_sym_home/.local/state/lightxdm" \
  "$status_cmd_dir/sj_dir_home/.config/lightxdm/session-journal" "$status_cmd_dir/sj_dir_home/.local/state/lightxdm"
printf '%s\n' 'de=i3' 'no_packages=1' >"$status_cmd_dir/sj_sym_home/.local/state/lightxdm/install-choices"
ln -s "$status_cmd_dir/sj_marker_target" "$status_cmd_dir/sj_sym_home/.config/lightxdm/session-journal"
printf '%s\n' 'de=i3' 'no_packages=1' >"$status_cmd_dir/sj_dir_home/.local/state/lightxdm/install-choices"

for status_sj_case in \
  "symlink|$status_cmd_dir/sj_sym_home" \
  "directory|$status_cmd_dir/sj_dir_home"; do
  IFS='|' read -r status_sj_name status_sj_home <<<"$status_sj_case"
  status_sj_out=""
  status_sj_json=""
  status_sj_dry_out=""
  status_sj_repro_line=""
  status_sj_repro_argv=()
  : >"$status_sudo_log"
  set +e
  for status_sj_flags in "--status" "--status --json"; do
    read -r -a status_sj_argv <<<"$status_sj_flags"
    status_sj_one="$(
      env -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
        HOME="$status_sj_home" \
        USER=statususer \
        STATUS_LOGIN_SHELL=/usr/bin/bash \
        PATH="$status_cmd_dir/shell_bin:$STUB_BIN:$PATH" \
        STATUS_SUDO_LOG="$status_sudo_log" \
        LOGIN_FILE="$status_cmd_dir/sj_login" \
        GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
        PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
        DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
        AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
        bash "$REPO_ROOT/install.sh" "${status_sj_argv[@]}" 2>"$status_cmd_dir/sj_${status_sj_name}.err"
    )"
    status_sj_rc=$?
    if [[ $status_sj_rc -ne 0 || -s "$status_cmd_dir/sj_${status_sj_name}.err" ]]; then
      status_cmd_report+=" [session-journal-reproduce $status_sj_name '$status_sj_flags': rc=$status_sj_rc err=$(cat "$status_cmd_dir/sj_${status_sj_name}.err")]"
    fi
    if [[ "$status_sj_flags" == --status ]]; then
      status_sj_out="$status_sj_one"
    else
      status_sj_json="$status_sj_one"
    fi
  done
  set -e
  if [[ -s "$status_sudo_log" ||
    "$status_sj_out" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages"$'\n'* ||
    "$status_sj_out" != *$'\n'"Session journal: enabled ($status_sj_home/.config/lightxdm/session-journal exists)"$'\n'* ]]; then
    status_cmd_report+=" [session-journal-reproduce $status_sj_name text: sudo=$(cat "$status_sudo_log"), out=$status_sj_out]"
  fi
  if ! JSON_OUT="$status_sj_json" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["reproduce_args"] == ["--de", "i3", "--no-packages"], d["install_choices"]
assert d["tty1"]["session_journal"] is True, d["tty1"]
PY
  then
    status_cmd_report+=" [session-journal-reproduce $status_sj_name json: out=$status_sj_json]"
  fi
  status_sj_repro_line="$(grep '^Reproduce with: bash install\.sh ' <<<"$status_sj_out" || true)"
  if [[ -n "$status_sj_repro_line" ]]; then
    read -r -a status_sj_repro_argv <<<"${status_sj_repro_line#Reproduce with: bash install.sh }"
    : >"$status_sudo_log"
    set +e
    status_sj_dry_out="$(
      env -u SUDO_USER -u SUDO_UID -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u STATUS_GETTY_STATE -u STATUS_DM_STATE \
        HOME="$status_sj_home" \
        USER=statususer \
        STATUS_LOGIN_SHELL=/usr/bin/bash \
        PATH="$status_cmd_dir/shell_bin:$STUB_BIN:$PATH" \
        STATUS_SUDO_LOG="$status_sudo_log" \
        LOGIN_FILE="$status_cmd_dir/sj_login" \
        GNOME_SESSION_TYPE_DEST="$status_cmd_dir/missing-gnome.conf" \
        PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$status_cmd_dir/missing-pam-login-base" \
        DM_STATE_FILE="$status_cmd_dir/missing-dm-state" \
        DISPLAY_MANAGER_LINK="$status_cmd_dir/missing-display-manager.service" \
        SYSTEMD_UNIT_DIRS="$status_cmd_dir/missing-systemd-units" \
        AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/missing-getty.d" \
        bash "$REPO_ROOT/install.sh" "${status_sj_repro_argv[@]}" --dry-run 2>&1
    )"
    status_sj_dry_rc=$?
    set -e
    if [[ $status_sj_dry_rc -ne 0 || -s "$status_sudo_log" || "$status_sj_dry_out" != *"Desktop: i3"* ]]; then
      status_cmd_report+=" [session-journal-reproduce $status_sj_name dry-run: rc=$status_sj_dry_rc sudo=$(cat "$status_sudo_log") out=$status_sj_dry_out]"
    fi
  fi
done

# 4) Reject incompatible combinations and document --status in --help.
for bad_status_args in "--status --de i3" "--status --update" "--update --status" "--status --dry-run"; do
  set +e
  read -r -a bad_status_argv <<<"$bad_status_args"
  bad_status_out="$(HOME="$status_cmd_dir/fresh_home" bash "$REPO_ROOT/install.sh" "${bad_status_argv[@]}" 2>&1)"
  bad_status_rc=$?
  set -e
  if [[ $bad_status_rc -ne 1 || "$bad_status_out" != *"--status cannot be combined with any other option."* ]]; then
    status_cmd_report+=" [bad combo '$bad_status_args': rc=$bad_status_rc, out=$bad_status_out]"
  fi
done
help_status_out="$(HOME="$status_cmd_dir/fresh_home" bash "$REPO_ROOT/install.sh" --help 2>&1)"
if [[ "$help_status_out" != *"--status"* ]]; then
  status_cmd_report+=" [help missing --status]"
fi

if [[ -z "$status_cmd_report" ]]; then
  pass "install.sh --status reports full state read-only without sudo and rejects combined flags"
else
  fail "install.sh --status:$status_cmd_report"
fi

status_preset_reproduce_case() (
  local name="$1" de="$2" account="$3" picture="$4" saved="$5" expected="$6"
  local root="$status_cmd_dir/preset-$name" actor_uid="$((EUID == 0 ? 1000 : EUID))"
  local shell=/usr/bin/bash owner_uid home start out json args preview expected_picture
  local -a argv=()
  owner_uid="$actor_uid"
  [[ "$name" != secondary ]] || owner_uid="$((actor_uid + 1))"
  home="$root/home"
  start="$root/state/tty1-login"
  mkdir -p "$home/.local/state/lightxdm" "$home/.config/lightxdm" "$root/getty.d" "$root/state"
  printf 'de=%s\n%b\n' "$de" "$saved" >"$home/.local/state/lightxdm/install-choices"
  printf '%s\n' "$owner_uid" >"$root/state/owner-uid"
  sed "s/^picture=arch$/picture=$picture/" "$REPO_ROOT/lib/tty1-login.sh" >"$start"
  chmod +x "$start"
  printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --skip-login --login-program %s -o '-- %s' --noclear %%I \$TERM\n" \
    "$start" "$account" >"$root/getty.d/lightxdm-autologin.conf"
  if [[ "$name" == tux ]]; then
    cp "$status_cmd_dir/getty.d/lightxdm-autologin.conf" "$root/getty.d/override.conf"
  fi
  if [[ "$name" == fallback ]]; then
    shell=/usr/bin/zsh
    cp "$status_cmd_dir/managed_home/.zprofile" "$home/.zprofile"
  fi
  [[ "$de" != mywm ]] || printf '#!/bin/bash\nexec i3\n' >"$home/.config/lightxdm/.xinitrc-mywm"
  : >"$status_sudo_log"

  run_status_preset() {
    env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME \
      HOME="$home" USER=statususer SUDO_UID="$actor_uid" STATUS_LOGIN_SHELL="$shell" \
      PATH="$status_cmd_dir/shell_bin:$STUB_BIN:$PATH" STATUS_SUDO_LOG="$status_sudo_log" \
      LOGIN_FILE="$status_cmd_dir/sj_login" PAM_KEYRING_STATE="$root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$root/state/pam-login-base" GNOME_SESSION_TYPE_DEST="$root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$root/state/disabled-display-managers" MACHINE_OWNER_FILE="$root/state/owner-uid" \
      DISPLAY_MANAGER_LINK="$root/display-manager.service" SYSTEMD_UNIT_DIRS="$root/systemd-units" \
      AUTOLOGIN_DROPIN_DIR="$root/getty.d" bash "$REPO_ROOT/install.sh" "$@"
  }

  out="$(run_status_preset --status)" && json="$(run_status_preset --status --json)" || return 1
  args="$(STATUS_OUT="$out" JSON_OUT="$json" EXPECTED_ARGS="$expected" PRESET_ACCOUNT="$account" python3 -B - <<'PY'
import json, os, shlex, sys

lines = os.environ["STATUS_OUT"].splitlines()
prefix = "Reproduce with: bash install.sh "
commands = [line[len(prefix):] for line in lines if line.startswith(prefix)]
if len(commands) != 1:
    sys.exit(f"Expected one reproduce command, got {commands!r}")
args = shlex.split(commands[0])
status = json.loads(os.environ["JSON_OUT"])
json_args = status["install_choices"]["reproduce_args"]
expected = os.environ["EXPECTED_ARGS"].split()
if status["autologin"]["preset_user"] != os.environ["PRESET_ACCOUNT"]:
    sys.exit(f"Unexpected preset-user status {status['autologin']!r}")
if args != json_args or args != expected:
    sys.exit(f"Expected {expected!r}, got prose {args!r} and JSON {json_args!r}")
if any(line.startswith("  and then:") for line in lines):
    sys.exit("Found a second reproduce command")
print(*args, sep="\n")
PY
  )" || return 1
  mapfile -t argv <<<"$args"
  if ! preview="$(run_status_preset "${argv[@]}" --dry-run 2>&1)" ||
    [[ -s "$status_sudo_log" || "$preview" != *"Desktop: $de"* ]]; then
    printf 'dry run: %s\n' "$preview"
    return 1
  fi
  if [[ "$expected" == *" --picture "* ]]; then
    expected_picture="${expected#* --picture }"
    [[ "$preview" == *"TTY1 login: ask only for the password of statususer, picture ${expected_picture%% *} ("* ]] ||
      { printf 'dry run picture: %s\n' "$preview"; return 1; }
  fi
)

for status_preset_row in \
  'arch|xfce|statususer|arch|no_packages=0|--de xfce --password-login --picture arch' \
  'tux|i3|statususer|tux|no_packages=1\nno_keyring=1|--de i3 --no-packages --no-keyring --password-login --picture tux' \
  'fallback|i3|statususer|invalid|no_packages=1|--de i3 --no-packages --password-login --picture arch --setup-shell zsh' \
  'custom|mywm|statususer|tux|no_packages=1\nkeyring=gnome|--de mywm --no-packages --keyring gnome --password-login --picture tux' \
  'other|xfce|otheruser|tux|no_packages=1|--de xfce --no-packages' \
  'secondary|xfce|statususer|tux|no_packages=1|--de xfce --no-packages'; do
  IFS='|' read -r -a status_preset_fields <<<"$status_preset_row"
  if status_preset_out="$(status_preset_reproduce_case "${status_preset_fields[@]}" 2>&1)"; then
    pass "--status reproduces preset-user settings in prose, JSON, and dry run (${status_preset_fields[0]})"
  else
    fail "--status reproduces preset-user settings (${status_preset_fields[0]}): $status_preset_out"
  fi
done

# install.sh --status and --status --json report an unfinished install from install-pending without sudo or side effects
status_install_pending_case() (
  local root="$TMP_DIR/status_install_pending"
  local home="$root/home" state="$root/state" etc="$root/etc" bin="$root/bin"
  local sudo_log="$root/sudo.log" err_file="$root/json.err"
  local choices="$state/lightxdm/install-choices" pending="$state/lightxdm/install-pending"
  local rc=0 js_rc=0 base_txt="" txt="" js="" want_row=""
  rm -rf -- "$root"
  mkdir -p "$home" "$state/lightxdm" "$etc/pam.d" "$etc/lightxdm" "$root/getty.d" "$bin"
  cat >"$bin/sudo" <<EOF
#!/usr/bin/env bash
printf 'sudo %s\n' "\$*" >>"$sudo_log"
exit 99
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service)
    echo enabled
    exit 0
    ;;
  *)
    echo disabled
    exit 1
    ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && "${2:-}" == statususer ]]; then
  printf 'statususer:x:1000:1000::%s:/bin/bash\n' "$HOME"
  exit 0
fi
exit 2
EOF
  chmod +x "$bin/sudo" "$bin/systemctl" "$bin/getent"
  cat >"$etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       [default=ignore]   pam_gnome_keyring.so
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
  printf 'gnome\n' >"$etc/lightxdm/pam-keyring"
  printf 'de=xfce\nno_packages=1\n' >"$choices"

  run_sip() {
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      TZ=UTC HOME="$home" XDG_STATE_HOME="$state" USER=statususer PATH="$bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$etc/pam.d/login" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  # 1. Without a marker: no Unfinished install row, Reproduce unchanged, JSON has pending: null as last key.
  : >"$sudo_log"
  rc=0 js_rc=0
  base_txt="$(run_sip --status 2>&1)" || rc=$?
  js="$(run_sip --status --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" ||
    "$base_txt" == *"Unfinished install:"* ||
    "$base_txt" != *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages"$'\n'* ]] ||
    ! JSON_OUT="$js" EXPECTED_CHOICES="$choices" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
ic = d["install_choices"]
assert list(ic.keys()) == ["file", "state", "de", "no_packages", "reproduce_args", "pending"], list(ic.keys())
assert ic == {
    "file": os.environ["EXPECTED_CHOICES"],
    "state": "readable",
    "de": "xfce",
    "no_packages": True,
    "reproduce_args": ["--de", "xfce", "--no-packages"],
    "pending": None,
}, ic
PY
  then
    echo "no-marker baseline failed (rc=$rc/$js_rc): txt=[$base_txt] json=[$js] err=[$(cat "$err_file")]"
    return 1
  fi

  # 2. Built-in pending marker (interrupted switch to i3): row + JSON object report de, update=false, started, and marker stays on disk.
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_row="Unfinished install: de=i3, started 2023-11-14 22:13 ($pending; see --doctor)"
  : >"$sudo_log"
  rc=0 js_rc=0
  txt="$(run_sip --status 2>&1)" || rc=$?
  js="$(run_sip --status --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" || ! -f "$pending" ||
    "$txt" != *$'\n'"$want_row"$'\n'* ||
    "$txt" != *$'\n'"Reproduce with: bash install.sh --de xfce --no-packages"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
p = d["install_choices"]["pending"]
assert p == {"de": "i3", "update": False, "started": 1700000000}, p
assert type(p["update"]) is bool and type(p["started"]) is int, p
PY
  then
    echo "builtin pending failed (rc=$rc/$js_rc): txt=[$txt] json=[$js] err=[$(cat "$err_file")]"
    return 1
  fi

  # 3. update=1 pending marker: row includes --update and JSON has update=true.
  printf 'de=xfce\nupdate=1\nstarted=1700000000\n' >"$pending"
  want_row="Unfinished install: de=xfce, --update, started 2023-11-14 22:13 ($pending; see --doctor)"
  : >"$sudo_log"
  rc=0 js_rc=0
  txt="$(run_sip --status 2>&1)" || rc=$?
  js="$(run_sip --status --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" || ! -f "$pending" ||
    "$txt" != *$'\n'"$want_row"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
p = d["install_choices"]["pending"]
assert p == {"de": "xfce", "update": True, "started": 1700000000}, p
assert type(p["update"]) is bool and type(p["started"]) is int, p
PY
  then
    echo "update=1 pending failed (rc=$rc/$js_rc): txt=[$txt] json=[$js] err=[$(cat "$err_file")]"
    return 1
  fi

  # 4. Corrupt marker: readable file with invalid fields reports de=unknown without --update/started and all-null JSON fields.
  printf 'de=BAD DE!\nupdate=maybe\nstarted=not-a-timestamp\n' >"$pending"
  want_row="Unfinished install: de=unknown ($pending; see --doctor)"
  : >"$sudo_log"
  rc=0 js_rc=0
  txt="$(run_sip --status 2>&1)" || rc=$?
  js="$(run_sip --status --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" || ! -f "$pending" ||
    "$txt" != *$'\n'"$want_row"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["pending"] == {"de": None, "update": None, "started": None}, d["install_choices"]
PY
  then
    echo "corrupt pending failed (rc=$rc/$js_rc): txt=[$txt] json=[$js] err=[$(cat "$err_file")]"
    return 1
  fi

  # 4b. Leading-zero and out-of-range started timestamps emit valid JSON integers/null without stderr or octal shift.
  printf 'de=sway\nupdate=0\nstarted=001700000000\n' >"$pending"
  want_row="Unfinished install: de=sway, started 2023-11-14 22:13 ($pending; see --doctor)"
  rc=0 js_rc=0
  txt="$(run_sip --status 2>&1)" || rc=$?
  js="$(run_sip --status --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$err_file" || "$txt" != *$'\n'"$want_row"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["pending"] == {"de": "sway", "update": False, "started": 1700000000}, d["install_choices"]
PY
  then
    echo "leading-zero started failed (rc=$rc/$js_rc): txt=[$txt] json=[$js] err=[$(cat "$err_file")]"
    return 1
  fi

  printf 'de=i3\nupdate=0\nstarted=999999999999999999999999999999\n' >"$pending"
  want_row="Unfinished install: de=i3 ($pending; see --doctor)"
  rc=0 js_rc=0
  txt="$(run_sip --status 2>&1)" || rc=$?
  js="$(run_sip --status --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$err_file" || "$txt" != *$'\n'"$want_row"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["pending"] == {"de": "i3", "update": False, "started": None}, d["install_choices"]
PY
  then
    echo "overflow started failed (rc=$rc/$js_rc): txt=[$txt] json=[$js] err=[$(cat "$err_file")]"
    return 1
  fi

  # 5. Symlinked pending marker is ignored: prose stays byte-identical to baseline and JSON pending stays null.
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$root/outside_pending"
  rm -f -- "$pending"
  ln -s "$root/outside_pending" "$pending"
  : >"$sudo_log"
  rc=0 js_rc=0
  txt="$(run_sip --status 2>&1)" || rc=$?
  js="$(run_sip --status --json 2>"$err_file")" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" || -s "$err_file" || "$txt" != "$base_txt" ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["pending"] is None, d["install_choices"]
PY
  then
    echo "symlink pending not ignored (rc=$rc/$js_rc): txt=[$txt] json=[$js] err=[$(cat "$err_file")]"
    return 1
  fi
)
if status_pending_out="$(status_install_pending_case 2>&1)"; then
  pass "install.sh --status and --status --json report unfinished install-pending markers (built-in, update=1, corrupt) and ignore symlinks without sudo"
else
  fail "install.sh --status install-pending: $status_pending_out"
fi
rm -rf "$TMP_DIR/status_install_pending"

# install.sh --status and --status --json report a missing session template for a saved custom desktop and still exit 0
status_missing_template_case() (
  local root="$TMP_DIR/status_missing_template"
  local home="$root/home" state="$root/state" etc="$root/etc" bin="$root/bin"
  local sudo_log="$root/sudo.log" template="$REPO_ROOT/dotfiles/.xinitrc-sway"
  local rc=0 js_rc=0 txt="" js=""
  if [[ -e "$template" || -e "$REPO_ROOT/dotfiles/.wayland-session-sway" ]]; then
    echo "precondition failed: dotfiles/ ships a sway template"
    return 1
  fi
  rm -rf -- "$root"
  mkdir -p "$home" "$state/lightxdm" "$etc/pam.d" "$etc/lightxdm" "$root/getty.d" "$bin"
  cat >"$bin/sudo" <<EOF
#!/usr/bin/env bash
printf 'sudo %s\n' "\$*" >>"$sudo_log"
exit 99
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service)
    echo enabled
    exit 0
    ;;
  *)
    echo disabled
    exit 1
    ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && "${2:-}" == statususer ]]; then
  printf 'statususer:x:1000:1000::%s:/bin/bash\n' "$HOME"
  exit 0
fi
exit 2
EOF
  chmod +x "$bin/sudo" "$bin/systemctl" "$bin/getent"
  printf 'de=sway\nno_packages=1\n' >"$state/lightxdm/install-choices"

  run_smt() {
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      TZ=UTC HOME="$home" XDG_STATE_HOME="$state" USER=statususer PATH="$bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$etc/pam.d/login" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
      bash "$REPO_ROOT/install.sh" "$@"
  }

  : >"$sudo_log"
  txt="$(run_smt --status 2>&1)" || rc=$?
  js="$(run_smt --status --json 2>&1)" || js_rc=$?
  if [[ $rc -ne 0 || $js_rc -ne 0 || -s "$sudo_log" ||
    $'\n'"$txt"$'\n' != *$'\n'"Session template: missing ($template)"$'\n'* ]] ||
    ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
t = json.loads(os.environ["JSON_OUT"])["session_template"]
assert t["source"] == "missing" and t["path"].endswith("/dotfiles/.xinitrc-sway"), t
PY
  then
    echo "missing template failed (rc=$rc/$js_rc): txt=[$txt] json=[$js]"
    return 1
  fi
)
if status_missing_tpl_out="$(status_missing_template_case 2>&1)"; then
  pass "install.sh --status and --status --json report a missing session template for a saved custom desktop id and exit 0 without sudo"
else
  fail "install.sh --status missing template: $status_missing_tpl_out"
fi
rm -rf "$TMP_DIR/status_missing_template"

# uninstall.sh --dry-run and --keyring-only --dry-run preview rollback without root or edits
dry_un_dir="$TMP_DIR/uninstall_dry_run"
rm -rf "$dry_un_dir"
mkdir -p "$dry_un_dir/bin" "$dry_un_dir/home/.config/autostart" "$dry_un_dir/home/.local/state/lightxdm" \
  "$dry_un_dir/getty.d" "$dry_un_dir/state"
dry_un_sys_log="$dry_un_dir/systemctl-mut.log"
: >"$dry_un_sys_log"
cat >"$dry_un_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-enabled)
    case "${2:-}" in
      lightdm.service) echo "disabled"; exit 1 ;;
      missing.service) echo "not-found"; exit 1 ;;
      *) echo "disabled"; exit 1 ;;
    esac
    ;;
  *)
    printf 'systemctl %s\n' "$*" >>"$DRY_UN_SYS_LOG"
    exit 0
    ;;
esac
EOF
chmod +x "$dry_un_dir/bin/systemctl"

dry_un_report=""

# 1) Full rollback preview via lightxdm-uninstall --dry-run (uses HOME when TARGET_HOME is unset).
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$dry_un_dir/login.lightxdm.bak"
printf '%s\n' \
  '#%PAM-1.0' \
  'auth       include      system-local-login' \
  'auth       [default=ignore]   pam_gnome_keyring.so' \
  '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' \
  'session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1' \
  'session    [success=1 default=ignore] pam_succeed_if.so quiet user != dryuser' \
  "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$dry_un_dir/state/gnome-session-type.conf" \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$dry_un_dir/login"
cp "$dry_un_dir/login" "$dry_un_dir/login.snapshot"
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$dry_un_dir/state/gnome-session-type.conf"
printf 'gnome\n' >"$dry_un_dir/state/pam-keyring"
printf 'base-ok\n' >"$dry_un_dir/state/pam-login-base"
printf 'lightdm.service\nmissing.service\n' >"$dry_un_dir/state/disabled-display-managers"
printf '%s\n' '[Service]' 'ExecStart=' "ExecStart=-/usr/bin/agetty --autologin dryuser --noclear %I \$TERM" >"$dry_un_dir/getty.d/lightxdm-autologin.conf"
printf '// original polkit\n' >"$dry_un_dir/state/49-nopasswd.rules.lightxdm.bak"
printf '// custom user polkit\n' >"$dry_un_dir/state/49-nopasswd.rules"
printf '# orig bash_profile\n' >"$dry_un_dir/home/.bash_profile.lightxdm.bak"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$dry_un_dir/home/.bash_profile"
printf '# user custom xinitrc\nexec awesome\n' >"$dry_un_dir/home/.xinitrc"
: >"$dry_un_dir/home/.xinitrc.lightxdm.absent"
cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$dry_un_dir/home/.xinitrc.lightxdm-new"
cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$dry_un_dir/home/.gpg-agent-gnome"
printf '# foreign wayland launcher\n' >"$dry_un_dir/home/.wayland-session"
printf 'de=gnome\nno_packages=1\n' >"$dry_un_dir/home/.local/state/lightxdm/install-choices"

set +e
dry_full_out="$(
  env -u TARGET_HOME -u SUDO_USER \
    HOME="$dry_un_dir/home" \
    PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    DRY_UN_SYS_LOG="$dry_un_sys_log" \
    LOGIN_FILE="$dry_un_dir/login" \
    GNOME_SESSION_TYPE_DEST="$dry_un_dir/state/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$dry_un_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$dry_un_dir/state/pam-login-base" \
    DM_STATE_FILE="$dry_un_dir/state/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$dry_un_dir/no-link" \
    OVERRIDE_DIR="$dry_un_dir/getty.d" \
    POLKIT_RULE="$dry_un_dir/state/49-nopasswd.rules" \
    LIGHTXDM_DIR="$REPO_ROOT" \
    bash "$REPO_ROOT/bin/lightxdm-uninstall" --dry-run 2>&1
)"
dry_full_rc=$?
set -e
if [[ $dry_full_rc -ne 0 || -s "$dry_un_sys_log" ]] ||
  ! cmp -s "$dry_un_dir/login" "$dry_un_dir/login.snapshot" ||
  [[ ! -f "$dry_un_dir/login.lightxdm.bak" ]] ||
  [[ ! -f "$dry_un_dir/state/gnome-session-type.conf" ]] ||
  [[ ! -f "$dry_un_dir/state/pam-keyring" ]] ||
  [[ ! -f "$dry_un_dir/state/pam-login-base" ]] ||
  [[ ! -f "$dry_un_dir/state/disabled-display-managers" ]] ||
  [[ ! -f "$dry_un_dir/getty.d/lightxdm-autologin.conf" ]] ||
  [[ ! -f "$dry_un_dir/state/49-nopasswd.rules" ]] ||
  [[ ! -f "$dry_un_dir/state/49-nopasswd.rules.lightxdm.bak" ]] ||
  [[ -e "$dry_un_dir/state/49-nopasswd.rules.lightxdm-edited" ]] ||
  [[ ! -f "$dry_un_dir/home/.bash_profile.lightxdm.bak" ]] ||
  [[ ! -f "$dry_un_dir/home/.xinitrc" ]] ||
  [[ -e "$dry_un_dir/home/.xinitrc.lightxdm-edited" ]] ||
  [[ ! -f "$dry_un_dir/home/.xinitrc.lightxdm-new" ]] ||
  [[ ! -f "$dry_un_dir/home/.gpg-agent-gnome" ]] ||
  [[ ! -f "$dry_un_dir/home/.local/state/lightxdm/install-choices" ]] ||
  [[ "$dry_full_out" != *"Dry run: no files or systemd units will be modified."* ||
    "$dry_full_out" != *"Would remove 4 GNOME session-type PAM line(s) from $dry_un_dir/login."* ||
    "$dry_full_out" != *"Would remove $dry_un_dir/state/gnome-session-type.conf."* ||
    "$dry_full_out" != *"Would restore $dry_un_dir/login from backup ($dry_un_dir/login.lightxdm.bak) and remove backup."* ||
    "$dry_full_out" != *"Would disable TTY1 autologin (remove $dry_un_dir/getty.d/lightxdm-autologin.conf)."* ||
    "$dry_full_out" != *"Would save edited $dry_un_dir/state/49-nopasswd.rules to $dry_un_dir/state/49-nopasswd.rules.lightxdm-edited."* ||
    "$dry_full_out" != *"Would restore $dry_un_dir/state/49-nopasswd.rules from backup ($dry_un_dir/state/49-nopasswd.rules.lightxdm.bak)."* ||
    "$dry_full_out" != *"Would restore $dry_un_dir/home/.bash_profile from backup."* ||
    "$dry_full_out" != *"Would save edited $dry_un_dir/home/.xinitrc to $dry_un_dir/home/.xinitrc.lightxdm-edited."* ||
    "$dry_full_out" != *"Would remove $dry_un_dir/home/.xinitrc.lightxdm-new."* ||
    "$dry_full_out" != *"Would remove $dry_un_dir/home/.gpg-agent-gnome."* ||
    "$dry_full_out" != *"Would keep $dry_un_dir/home/.wayland-session (not an unmodified lightXDM template)."* ||
    "$dry_full_out" != *"Would remove $dry_un_dir/home/.local/state/lightxdm/install-choices."* ||
    "$dry_full_out" != *"Would re-enable display manager: lightdm.service"* ||
    "$dry_full_out" != *"Warning: missing.service is not installed any more; would skip it."* ||
    "$dry_full_out" != *"Dry run complete: no files or systemd units were modified."* ]]; then
  dry_un_report+=" [full: rc=$dry_full_rc, sys=$(cat "$dry_un_sys_log"), out=$dry_full_out]"
fi
# Repeat check with a past-template dotfile backup so past_backup=1 does not misreport restore.
mkdir -p "$dry_un_dir/past_home"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$dry_un_dir/past_home/.bash_profile.lightxdm.bak"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$dry_un_dir/past_home/.bash_profile"
set +e
dry_past_out="$(
  env -u SUDO_USER \
    TARGET_HOME="$dry_un_dir/past_home" \
    PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    DRY_UN_SYS_LOG="$dry_un_sys_log" \
    LOGIN_FILE="$dry_un_dir/login" \
    GNOME_SESSION_TYPE_DEST="$dry_un_dir/state/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$dry_un_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$dry_un_dir/state/pam-login-base" \
    DM_STATE_FILE="$dry_un_dir/missing-dm" \
    OVERRIDE_DIR="$dry_un_dir/missing-getty" \
    POLKIT_RULE="$dry_un_dir/missing-polkit" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
)"
dry_past_rc=$?
set -e
if [[ $dry_past_rc -ne 0 ||
  "$dry_past_out" != *"Would restore $dry_un_dir/login from backup ($dry_un_dir/login.lightxdm.bak) and remove backup."* ||
  "$dry_past_out" != *"Would remove $dry_un_dir/past_home/.bash_profile.lightxdm.bak (a file from an earlier lightXDM version)."* ||
  "$dry_past_out" != *"Would remove $dry_un_dir/past_home/.bash_profile."* ||
  "$dry_past_out" == *"Would restore $dry_un_dir/past_home/.bash_profile from backup."* ]]; then
  dry_un_report+=" [past-bak: rc=$dry_past_rc, out=$dry_past_out]"
fi

# 2) --keyring-only --dry-run (both orders) keeps backup when later PAM edits exist and warns on residual keyring lines.
mkdir -p "$dry_un_dir/ko"
printf '%s\n' '#%PAM-1.0' 'auth include system-local-login' >"$dry_un_dir/ko/login.lightxdm.bak"
cat >"$dry_un_dir/ko/login" <<'EOF'
#%PAM-1.0
auth include system-local-login
-auth [success=ok default=ignore] \
  /usr/lib/security/pam_kwallet5.so custom=1
# user later comment
auth       [default=ignore]   pam_gnome_keyring.so
session    optional   pam_gnome_keyring.so auto_start
EOF
cp "$dry_un_dir/ko/login" "$dry_un_dir/ko/login.snapshot"
printf 'gnome\n' >"$dry_un_dir/ko/pam-keyring"
for ko_flags in "--keyring-only --dry-run" "--dry-run --keyring-only"; do
  set +e
  read -r -a ko_argv <<<"$ko_flags"
  dry_ko_out="$(
    env -u SUDO_USER \
      HOME="$dry_un_dir/missing_home_should_not_be_required" \
      TARGET_HOME="" \
      PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$dry_un_dir/ko/login" \
      PAM_KEYRING_STATE="$dry_un_dir/ko/pam-keyring" \
      OVERRIDE_DIR="$dry_un_dir/missing-getty" \
      bash "$REPO_ROOT/uninstall.sh" "${ko_argv[@]}" 2>&1
  )"
  dry_ko_rc=$?
  set -e
  if [[ $dry_ko_rc -ne 0 ]] || ! cmp -s "$dry_un_dir/ko/login" "$dry_un_dir/ko/login.snapshot" ||
    [[ ! -f "$dry_un_dir/ko/pam-keyring" ]] ||
    [[ "$dry_ko_out" != *"Would remove 2 lightXDM PAM line(s) from $dry_un_dir/ko/login; backup would be kept for review ($dry_un_dir/ko/login.lightxdm.bak)."* ||
      "$dry_ko_out" != *"Warning: $dry_un_dir/ko/login would still configure PAM keyring unlock"* ||
      "$dry_ko_out" != *"Would remove $dry_un_dir/ko/pam-keyring."* ||
      "$dry_ko_out" != *"Dry run (--keyring-only): dotfiles, autologin, the Polkit rule and display managers would stay unchanged."* ]]; then
    dry_un_report+=" [keyring-only '$ko_flags': rc=$dry_ko_rc, out=$dry_ko_out]"
  fi
done

# 3) Unreadable root-owned files/dirs stay clean under --dry-run without Permission denied.
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$dry_un_dir/priv_files" "$dry_un_dir/priv_dir"
  cp "$dry_un_dir/login" "$dry_un_dir/priv_files/login"
  printf 'gnome\n' >"$dry_un_dir/priv_files/pam-keyring"
  printf 'lightdm.service\n' >"$dry_un_dir/priv_files/disabled-display-managers"
  printf '// root polkit\n' >"$dry_un_dir/priv_dir/49-nopasswd.rules"
  chmod 000 "$dry_un_dir/priv_files/login" "$dry_un_dir/priv_files/pam-keyring" "$dry_un_dir/priv_files/disabled-display-managers" "$dry_un_dir/priv_dir"
  set +e
  dry_priv_out="$(
    env -u SUDO_USER \
      HOME="$dry_un_dir/past_home" \
      TARGET_HOME="$dry_un_dir/past_home" \
      PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$dry_un_dir/priv_files/login" \
      GNOME_SESSION_TYPE_DEST="$dry_un_dir/priv_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$dry_un_dir/priv_files/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$dry_un_dir/priv_dir/pam-login-base" \
      DM_STATE_FILE="$dry_un_dir/priv_files/disabled-display-managers" \
      OVERRIDE_DIR="$dry_un_dir/priv_dir" \
      POLKIT_RULE="$dry_un_dir/priv_dir/49-nopasswd.rules" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
  )"
  dry_priv_rc=$?
  set -e
  chmod 755 "$dry_un_dir/priv_dir"
  chmod 600 "$dry_un_dir/priv_files/login" "$dry_un_dir/priv_files/pam-keyring" "$dry_un_dir/priv_files/disabled-display-managers"
  if [[ $dry_priv_rc -ne 0 || "$dry_priv_out" == *"Permission denied"* ||
    "$dry_priv_out" != *"PAM ($dry_un_dir/priv_files/login): unknown (needs root"* ||
    "$dry_priv_out" != *"GNOME session-type config ($dry_un_dir/priv_dir/gnome-session-type.conf): unknown (needs root)."* ||
    "$dry_priv_out" != *"PAM keyring state ($dry_un_dir/priv_files/pam-keyring): unknown (needs root)."* ||
    "$dry_priv_out" != *"Polkit rule ($dry_un_dir/priv_dir/49-nopasswd.rules): unknown (needs root)."* ||
    "$dry_priv_out" != *"Disabled display managers ($dry_un_dir/priv_files/disabled-display-managers): unknown (needs root)."* ]]; then
    dry_un_report+=" [priv: rc=$dry_priv_rc, out=$dry_priv_out]"
  fi

  # Symlinked LOGIN_FILE pointing to unreadable target or into unsearchable dir must report unknown, while dangling symlink restores.
  mkdir -p "$dry_un_dir/sym_priv" "$dry_un_dir/sym_dir_priv" "$dry_un_dir/sym_dangling"
  cp "$dry_un_dir/login.lightxdm.bak" "$dry_un_dir/sym_priv/login.lightxdm.bak"
  ln -s "$dry_un_dir/priv_files/login" "$dry_un_dir/sym_priv/login"
  cp "$dry_un_dir/login" "$dry_un_dir/priv_dir/login"
  cp "$dry_un_dir/login.lightxdm.bak" "$dry_un_dir/sym_dir_priv/login.lightxdm.bak"
  ln -s "$dry_un_dir/priv_dir/login" "$dry_un_dir/sym_dir_priv/login"
  chmod 000 "$dry_un_dir/priv_files/login" "$dry_un_dir/priv_dir"
  set +e
  dry_sym_file_out="$(
    env -u SUDO_USER HOME="$dry_un_dir/past_home" TARGET_HOME="$dry_un_dir/past_home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$dry_un_dir/sym_priv/login" \
      GNOME_SESSION_TYPE_DEST="$dry_un_dir/missing" PAM_KEYRING_STATE="$dry_un_dir/missing" \
      PAM_LOGIN_BASE_STATE="$dry_un_dir/missing" DM_STATE_FILE="$dry_un_dir/missing" \
      OVERRIDE_DIR="$dry_un_dir/missing-getty" POLKIT_RULE="$dry_un_dir/missing" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
  )"
  dry_sym_file_rc=$?
  dry_sym_dir_out="$(
    env -u SUDO_USER HOME="$dry_un_dir/past_home" TARGET_HOME="$dry_un_dir/past_home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$dry_un_dir/sym_dir_priv/login" \
      GNOME_SESSION_TYPE_DEST="$dry_un_dir/missing" PAM_KEYRING_STATE="$dry_un_dir/missing" \
      PAM_LOGIN_BASE_STATE="$dry_un_dir/missing" DM_STATE_FILE="$dry_un_dir/missing" \
      OVERRIDE_DIR="$dry_un_dir/missing-getty" POLKIT_RULE="$dry_un_dir/missing" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
  )"
  dry_sym_dir_rc=$?
  set -e
  chmod 755 "$dry_un_dir/priv_dir"
  chmod 600 "$dry_un_dir/priv_files/login"
  if [[ $dry_sym_file_rc -ne 0 || "$dry_sym_file_out" == *"Permission denied"* ||
    "$dry_sym_file_out" != *"PAM ($dry_un_dir/sym_priv/login): unknown (needs root"* ||
    "$dry_sym_file_out" == *"lightXDM PAM line"* || "$dry_sym_file_out" == *"Would restore $dry_un_dir/sym_priv/login"* ]]; then
    dry_un_report+=" [sym-file-priv: rc=$dry_sym_file_rc, out=$dry_sym_file_out]"
  fi
  if [[ $dry_sym_dir_rc -ne 0 || "$dry_sym_dir_out" == *"Permission denied"* ||
    "$dry_sym_dir_out" != *"PAM ($dry_un_dir/sym_dir_priv/login): unknown (needs root"* ||
    "$dry_sym_dir_out" == *"Would restore $dry_un_dir/sym_dir_priv/login"* ]]; then
    dry_un_report+=" [sym-dir-priv: rc=$dry_sym_dir_rc, out=$dry_sym_dir_out]"
  fi

  cp "$dry_un_dir/login.lightxdm.bak" "$dry_un_dir/sym_dangling/login.lightxdm.bak"
  ln -s "$dry_un_dir/sym_dangling/missing_target" "$dry_un_dir/sym_dangling/login"
  dry_sym_dang_out="$(
    env -u SUDO_USER HOME="$dry_un_dir/past_home" TARGET_HOME="$dry_un_dir/past_home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$dry_un_dir/sym_dangling/login" \
      GNOME_SESSION_TYPE_DEST="$dry_un_dir/missing" PAM_KEYRING_STATE="$dry_un_dir/missing" \
      PAM_LOGIN_BASE_STATE="$dry_un_dir/missing" DM_STATE_FILE="$dry_un_dir/missing" \
      OVERRIDE_DIR="$dry_un_dir/missing-getty" POLKIT_RULE="$dry_un_dir/missing" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
  )"
  if [[ "$dry_sym_dang_out" != *"Would restore $dry_un_dir/sym_dangling/login from backup"* ]]; then
    dry_un_report+=" [sym-dangling: out=$dry_sym_dang_out]"
  fi
fi

# 4) Reject duplicate/invalid flag combinations, symlinked TARGET_HOME, and document --dry-run in --help.
for bad_un_args in "--dry-run --dry-run" "--keyring-only --keyring-only" "--help --dry-run" "--dry-run --help"; do
  set +e
  read -r -a bad_un_argv <<<"$bad_un_args"
  bad_un_out="$(HOME="$dry_un_dir/home" bash "$REPO_ROOT/uninstall.sh" "${bad_un_argv[@]}" 2>&1)"
  bad_un_rc=$?
  set -e
  if [[ $bad_un_rc -ne 1 ]]; then
    dry_un_report+=" [bad combo '$bad_un_args': rc=$bad_un_rc, out=$bad_un_out]"
  fi
done
ln -s "$dry_un_dir/home" "$dry_un_dir/sym_home"
# The seam makes $dry_un_dir stand in for /: group-writable, the link is refused; mode 755, it is followed.
chmod 755 "$dry_un_dir"
dry_un_top="$(readlink -f "$dry_un_dir")"
chmod g+w "$dry_un_dir"
set +e
sym_un_out="$(LIGHTXDM_TRUSTED_ROOT="$dry_un_dir" TARGET_HOME="$dry_un_dir/sym_home" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
sym_un_rc=$?
set -e
chmod g-w "$dry_un_dir"
if [[ $sym_un_rc -ne 1 ||
  "$sym_un_out" != *"Refusing symlinked target home directory: $dry_un_dir/sym_home is a symlink to $dry_un_top/home, and $dry_un_top is writable by group or others;"* ]]; then
  dry_un_report+=" [symlink home: rc=$sym_un_rc, out=$sym_un_out]"
fi
# A link that leads to no directory gets the plain refusal.
ln -s "$dry_un_dir/nowhere" "$dry_un_dir/dangling_home"
set +e
sym_un_out="$(LIGHTXDM_TRUSTED_ROOT="$dry_un_dir" TARGET_HOME="$dry_un_dir/dangling_home" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
sym_un_rc=$?
set -e
rm -f "$dry_un_dir/dangling_home"
if [[ $sym_un_rc -ne 1 || "$sym_un_out" != "Error: Refusing symlinked target home directory: $dry_un_dir/dangling_home" ]]; then
  dry_un_report+=" [dangling symlink home: rc=$sym_un_rc, out=$sym_un_out]"
fi
dry_un_link_cmd() {
  env -u SUDO_USER LIGHTXDM_TRUSTED_ROOT="$dry_un_dir" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    DRY_UN_SYS_LOG="$dry_un_sys_log" LOGIN_FILE="$dry_un_dir/login" GNOME_SESSION_TYPE_DEST="$dry_un_dir/state/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$dry_un_dir/state/pam-keyring" PAM_LOGIN_BASE_STATE="$dry_un_dir/state/pam-login-base" \
    DM_STATE_FILE="$dry_un_dir/state/disabled-display-managers" OVERRIDE_DIR="$dry_un_dir/getty.d" \
    POLKIT_RULE="$dry_un_dir/state/49-nopasswd.rules" bash "$REPO_ROOT/uninstall.sh" "$@" 2>&1
}
for sym_un_args in "--dry-run" "--dry-run --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  sym_un_out="$(TARGET_HOME="$dry_un_dir/sym_home" dry_un_link_cmd $sym_un_args)" || true
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  sym_un_want="$(TARGET_HOME="$dry_un_top/home" dry_un_link_cmd $sym_un_args)" || true
  if [[ -z "$sym_un_want" || "$sym_un_out" != "$sym_un_want" ]]; then
    dry_un_report+=" [trusted symlink home $sym_un_args: out=$sym_un_out, want=$sym_un_want]"
  fi
done
# Its own HOME through that link: ZDOTDIR and XDG_CONFIG_HOME under the link follow it, so each hook is found
# without a hook record. Both use a non-default directory, which the default lookup would not find.
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$dry_un_dir/home/.zdot"
  printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'true' '# <<< lightXDM TTY1 auto-start <<<' >"$dry_un_dir/home/.zdot/.zprofile"
  sym_un_out="$(HOME="$dry_un_dir/sym_home" ZDOTDIR="$dry_un_dir/sym_home/.zdot" dry_un_link_cmd --dry-run)" || true
  rm -f "$dry_un_dir/home/.zdot/.zprofile"
  rmdir "$dry_un_dir/home/.zdot"
  if [[ "$sym_un_out" != *"Would remove managed lightXDM TTY1 auto-start hook from $dry_un_top/home/.zdot/.zprofile"* ]]; then
    dry_un_report+=" [trusted symlink HOME with ZDOTDIR under it: out=$sym_un_out]"
  fi
  mkdir -p "$dry_un_dir/home/.cfg/fish"
  printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'true' '# <<< lightXDM TTY1 auto-start <<<' >"$dry_un_dir/home/.cfg/fish/config.fish"
  sym_un_out="$(HOME="$dry_un_dir/sym_home" XDG_CONFIG_HOME="$dry_un_dir/sym_home/.cfg" dry_un_link_cmd --dry-run)" || true
  rm -f "$dry_un_dir/home/.cfg/fish/config.fish"
  rmdir "$dry_un_dir/home/.cfg/fish" "$dry_un_dir/home/.cfg"
  if [[ "$sym_un_out" != *"Would remove managed lightXDM TTY1 auto-start hook from $dry_un_top/home/.cfg/fish/config.fish"* ]]; then
    dry_un_report+=" [trusted symlink HOME with XDG_CONFIG_HOME under it: out=$sym_un_out]"
  fi
fi
# A non-root dry run under `sudo -u` (SUDO_USER names the invoking user, here root) previews its own HOME.
if [[ $EUID -ne 0 ]]; then
  set +e
  sudo_u_un_out="$(env -u TARGET_HOME SUDO_USER=root HOME="$dry_un_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    DRY_UN_SYS_LOG="$dry_un_sys_log" LOGIN_FILE="$dry_un_dir/login" DM_STATE_FILE="$dry_un_dir/state/disabled-display-managers" \
    GNOME_SESSION_TYPE_DEST="$dry_un_dir/state/gnome-session-type.conf" \
    OVERRIDE_DIR="$dry_un_dir/getty.d" POLKIT_RULE="$dry_un_dir/state/49-nopasswd.rules" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
  sudo_u_un_rc=$?
  set -e
  if [[ $sudo_u_un_rc -ne 0 || "$sudo_u_un_out" == *"Refusing to uninstall for root"* ||
    "$sudo_u_un_out" != *"$dry_un_dir/home/.bash_profile"* ]]; then
    dry_un_report+=" [sudo -u dry run: rc=$sudo_u_un_rc, out=$sudo_u_un_out]"
  fi
fi
# Two recorded display managers: the preview names the newest for re-enabling and warns about the older one, like the live run.
printf 'sddm.service\ngdm.service\n' >"$dry_un_dir/state/two-dms"
set +e
two_dm_out="$(env -u SUDO_USER TARGET_HOME="$dry_un_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
  DRY_UN_SYS_LOG="$dry_un_sys_log" LOGIN_FILE="$dry_un_dir/login" DM_STATE_FILE="$dry_un_dir/state/two-dms" DISPLAY_MANAGER_LINK="$dry_un_dir/no-link" \
  GNOME_SESSION_TYPE_DEST="$dry_un_dir/state/gnome-session-type.conf" \
  OVERRIDE_DIR="$dry_un_dir/getty.d" POLKIT_RULE="$dry_un_dir/state/49-nopasswd.rules" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)"
two_dm_rc=$?
two_dm_json="$(env -u SUDO_USER TARGET_HOME="$dry_un_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
  DRY_UN_SYS_LOG="$dry_un_sys_log" LOGIN_FILE="$dry_un_dir/login" DM_STATE_FILE="$dry_un_dir/state/two-dms" DISPLAY_MANAGER_LINK="$dry_un_dir/no-link" \
  GNOME_SESSION_TYPE_DEST="$dry_un_dir/state/gnome-session-type.conf" \
  OVERRIDE_DIR="$dry_un_dir/getty.d" POLKIT_RULE="$dry_un_dir/state/49-nopasswd.rules" \
  bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>/dev/null)"
two_dm_json_rc=$?
set -e
two_dm_json_ok=0
if printf '%s' "$two_dm_json" | python3 -c 'import json,sys; d=json.load(sys.stdin)["display_managers"]; sys.exit(0 if d["reenable"]==["gdm.service"] and d["skip"]==["sddm.service"] else 1)' 2>/dev/null; then
  two_dm_json_ok=1
fi
if [[ $two_dm_rc -ne 0 || $two_dm_json_rc -ne 0 || $two_dm_json_ok -ne 1 || -s "$dry_un_sys_log" ||
  "$two_dm_out" != *"Would re-enable display manager: gdm.service"* ||
  "$two_dm_out" == *"Would re-enable display manager: sddm.service"* ||
  "$two_dm_out" != *"Warning: sddm.service would not be re-enabled if it cannot be enabled next to gdm.service"* ]]; then
  dry_un_report+=" [two recorded display managers: rc=$two_dm_rc/$two_dm_json_rc, json_ok=$two_dm_json_ok, out=$two_dm_out, json=$two_dm_json]"
fi
help_un_out="$(bash "$REPO_ROOT/uninstall.sh" --help 2>&1)"
if [[ "$help_un_out" != *"--dry-run"* ]]; then
  dry_un_report+=" [help missing --dry-run]"
fi

if [[ -z "$dry_un_report" ]]; then
  pass "uninstall.sh --dry-run and --keyring-only --dry-run preview full rollback without root or edits"
else
  fail "uninstall.sh --dry-run:$dry_un_report"
fi

# uninstall.sh --dry-run --json emits structured rollback JSON with empty stderr across full, --keyring-only, unreadable, and special-char cases
un_js_dir="$TMP_DIR/uninstall_json"
rm -rf "$un_js_dir"
mkdir -p "$un_js_dir/home/.config/lightxdm" "$un_js_dir/home/.local/state/lightxdm" \
  "$un_js_dir/state" "$un_js_dir/getty.d" "$un_js_dir/ko"
printf '%s\n' \
  '#%PAM-1.0' \
  'auth       include      system-local-login' \
  'session    include      system-local-login' >"$un_js_dir/login.lightxdm.bak"
printf '%s\n' \
  '#%PAM-1.0' \
  'auth       include      system-local-login' \
  'auth       [default=ignore]   pam_gnome_keyring.so' \
  '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' \
  'session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1' \
  'session    [success=1 default=ignore] pam_succeed_if.so quiet user != dryuser' \
  "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$un_js_dir/state/gnome-session-type.conf" \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$un_js_dir/login"
cp "$un_js_dir/login" "$un_js_dir/login.snapshot"
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$un_js_dir/state/gnome-session-type.conf"
printf 'gnome\n' >"$un_js_dir/state/pam-keyring"
printf 'base-ok\n' >"$un_js_dir/state/pam-login-base"
printf 'lightdm.service\nmissing.service\n' >"$un_js_dir/state/disabled-display-managers"
printf '%s\n' '[Service]' 'ExecStart=' "ExecStart=-/usr/bin/agetty --autologin dryuser --noclear %I \$TERM" >"$un_js_dir/getty.d/lightxdm-autologin.conf"
printf '// original polkit\n' >"$un_js_dir/state/49-nopasswd.rules.lightxdm.bak"
printf '// custom user polkit\n' >"$un_js_dir/state/49-nopasswd.rules"
printf '# orig bash_profile\n' >"$un_js_dir/home/.bash_profile.lightxdm.bak"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$un_js_dir/home/.bash_profile"
printf '# user custom xinitrc\nexec awesome\n' >"$un_js_dir/home/.xinitrc"
: >"$un_js_dir/home/.xinitrc.lightxdm.absent"
cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$un_js_dir/home/.xinitrc.lightxdm-new"
cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$un_js_dir/home/.gpg-agent-gnome"
printf '# foreign wayland launcher\n' >"$un_js_dir/home/.wayland-session"
printf 'de=gnome\nno_packages=1\n' >"$un_js_dir/home/.local/state/lightxdm/install-choices"
printf '%s\n' '# user zsh' '# >>> lightXDM TTY1 auto-start >>>' 'exec bash -l' '# <<< lightXDM TTY1 auto-start <<<' >"$un_js_dir/home/.zprofile"
un_js_report=""
: >"$dry_un_sys_log"

for un_js_flags in "--dry-run --json" "--json --dry-run"; do
  read -r -a un_js_argv <<<"$un_js_flags"
  set +e
  un_js_out="$(
    env -u TARGET_HOME -u SUDO_USER \
      HOME="$un_js_dir/home" \
      PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      DRY_UN_SYS_LOG="$dry_un_sys_log" \
      LOGIN_FILE="$un_js_dir/login" \
      GNOME_SESSION_TYPE_DEST="$un_js_dir/state/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$un_js_dir/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$un_js_dir/state/pam-login-base" \
      DM_STATE_FILE="$un_js_dir/state/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$dry_un_dir/no-link" \
      OVERRIDE_DIR="$un_js_dir/getty.d" \
      POLKIT_RULE="$un_js_dir/state/49-nopasswd.rules" \
      LIGHTXDM_DIR="$REPO_ROOT" \
      bash "$REPO_ROOT/bin/lightxdm-uninstall" "${un_js_argv[@]}" 2>"$un_js_dir/full.err"
  )"
  un_js_rc=$?
  set -e
  if [[ $un_js_rc -ne 0 || -s "$un_js_dir/full.err" || -s "$dry_un_sys_log" ]] ||
    ! cmp -s "$un_js_dir/login" "$un_js_dir/login.snapshot" ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
state_dir = sys.argv[3]
getty_dir = sys.argv[4]
assert d["mode"] == "uninstall-dry-run", d
assert d["keyring_only"] is False, d
assert d["target_home"] == home, d
assert d["login_file"] == sys.argv[5], d
assert d["needs_root"] is False, d
assert d["pam"]["status"] == "restore-from-backup", d
assert d["pam"]["gnome_lines_to_remove"] == 4, d
assert d["pam"]["lightxdm_lines_to_remove"] == 6, d
assert d["pam"]["keep_backup"] is False, d
assert d["pam"]["residual_keyring_warning"] is False, d
assert d["gnome_session_type"]["status"] == "remove", d
assert d["pam_keyring_state"]["status"] == "remove", d
assert d["pam_login_base_state"]["status"] == "remove", d
assert d["polkit"]["status"] == "restore-from-backup", d
assert d["polkit"]["edited_backup"] == f"{state_dir}/49-nopasswd.rules.lightxdm-edited", d
assert d["autologin"]["status"] == "disable", d
assert d["autologin"]["remove_files"] == [f"{getty_dir}/lightxdm-autologin.conf"], d
assert d["autologin"]["keep_files"] == [], d
assert d["autologin"]["recommended_command"] is None, d
assert d["display_managers"]["status"] == "reenable", d
assert d["display_managers"]["reenable"] == ["lightdm.service"], d
assert d["display_managers"]["skip"] == ["missing.service"], d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".bash_profile"]["action"] == "restore-from-backup", dots
assert dots[".xinitrc"]["action"] == "save-edited", dots
assert dots[".xinitrc"]["remove_pending_update"] is True, dots
assert dots[".xinitrc"]["remove_absent_marker"] is True, dots
assert dots[".xinitrc"]["edited_backup"] == f"{home}/.xinitrc.lightxdm-edited", dots
assert dots[".gpg-agent-gnome"]["action"] == "remove", dots
assert dots[".wayland-session"]["action"] == "keep", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert hooks[f"{home}/.config/fish/config.fish"] == "absent", hooks
assert d["state_files"]["status"] == "remove", d
assert d["state_files"]["remove_dir_if_empty"] is True, d
sfiles = {x["name"]: x["status"] for x in d["state_files"]["files"]}
assert sfiles["install-choices"] == "remove" and sfiles["startx-attempts"] == "absent" and sfiles["installed-shell-hooks"] == "absent", sfiles
assert any("missing.service" in w for w in d["warnings"]), d["warnings"]
assert any(".zprofile" in a for a in d["actions"]), d["actions"]
' "$un_js_out" "$un_js_dir/home" "$un_js_dir/state" "$un_js_dir/getty.d" "$un_js_dir/login"; then
    un_js_report+=" [full '$un_js_flags': rc=$un_js_rc err=$(cat "$un_js_dir/full.err") out=$un_js_out]"
  fi
done

# 2) --keyring-only --dry-run --json across flag orders with residual keyring warning & notes
cp "$dry_un_dir/ko/login" "$un_js_dir/ko/login"
cp "$dry_un_dir/ko/login.lightxdm.bak" "$un_js_dir/ko/login.lightxdm.bak"
printf 'gnome\n' >"$un_js_dir/ko/pam-keyring"
for ko_js_flags in "--keyring-only --dry-run --json" "--json --keyring-only --dry-run" "--dry-run --keyring-only --json"; do
  read -r -a ko_js_argv <<<"$ko_js_flags"
  set +e
  ko_js_out="$(
    env -u SUDO_USER \
      HOME="$un_js_dir/missing_home_unused" \
      TARGET_HOME="$un_js_dir/ignored_home_for_ko" \
      PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_js_dir/ko/login" \
      PAM_KEYRING_STATE="$un_js_dir/ko/pam-keyring" \
      OVERRIDE_DIR="$un_js_dir/missing-getty" \
      bash "$REPO_ROOT/uninstall.sh" "${ko_js_argv[@]}" 2>"$un_js_dir/ko.err"
  )"
  ko_js_rc=$?
  set -e
  if [[ $ko_js_rc -ne 0 || -s "$un_js_dir/ko.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["mode"] == "uninstall-dry-run", d
assert d["keyring_only"] is True, d
assert d["target_home"] is None, d
assert d["needs_root"] is False, d
assert d["pam"]["status"] == "remove-lines-keep-backup", d
assert d["pam"]["keep_backup"] is True, d
assert d["pam"]["lightxdm_lines_to_remove"] == 2, d
assert d["pam"]["residual_keyring_warning"] is True, d
assert d["gnome_session_type"]["status"] == "kept-keyring-only", d
assert d["pam_keyring_state"]["status"] == "remove", d
assert d["pam_login_base_state"]["status"] == "kept-keyring-only", d
assert d["polkit"]["status"] == "kept-keyring-only", d
assert d["autologin"]["status"] == "kept-keyring-only", d
assert d["autologin"]["recommended_command"] and "enable-autologin.sh" in d["autologin"]["recommended_command"], d
assert d["display_managers"]["status"] == "kept-keyring-only", d
assert d["dotfiles"] == [] and d["shell_hooks"] == [], d
assert d["state_files"]["status"] == "kept-keyring-only" and d["state_files"]["dir"] is None, d
assert any("still configure PAM keyring unlock" in w for w in d["warnings"]), d["warnings"]
assert any("Dry run (--keyring-only)" in n for n in d["notes"]), d["notes"]
' "$ko_js_out"; then
    un_js_report+=" [ko '$ko_js_flags': rc=$ko_js_rc err=$(cat "$un_js_dir/ko.err") out=$ko_js_out]"
  fi
done

# 3) Unreadable root-owned files/dirs, unreadable autologin dir/drop-in, and unreadable dotfile/shell hook set needs_root=true cleanly
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$un_js_dir/priv_files" "$un_js_dir/priv_dir" "$un_js_dir/priv_home"
  cp "$un_js_dir/login" "$un_js_dir/priv_files/login"
  printf 'gnome\n' >"$un_js_dir/priv_files/pam-keyring"
  printf 'lightdm.service\n' >"$un_js_dir/priv_files/disabled-display-managers"
  printf '// root polkit\n' >"$un_js_dir/priv_dir/49-nopasswd.rules"
  printf '# secret xinitrc\n' >"$un_js_dir/priv_home/.xinitrc"
  printf '# secret zsh\n' >"$un_js_dir/priv_home/.zprofile"
  chmod 000 "$un_js_dir/priv_files/login" "$un_js_dir/priv_files/pam-keyring" "$un_js_dir/priv_files/disabled-display-managers" \
    "$un_js_dir/priv_dir" "$un_js_dir/priv_home/.xinitrc" "$un_js_dir/priv_home/.zprofile"
  set +e
  priv_js_out="$(
    env -u SUDO_USER \
      HOME="$un_js_dir/priv_home" \
      TARGET_HOME="$un_js_dir/priv_home" \
      PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_js_dir/priv_files/login" \
      GNOME_SESSION_TYPE_DEST="$un_js_dir/priv_dir/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$un_js_dir/priv_files/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$un_js_dir/priv_dir/pam-login-base" \
      DM_STATE_FILE="$un_js_dir/priv_files/disabled-display-managers" \
      OVERRIDE_DIR="$un_js_dir/priv_dir" \
      POLKIT_RULE="$un_js_dir/priv_dir/49-nopasswd.rules" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$un_js_dir/priv.err"
  )"
  priv_js_rc=$?
  set -e
  chmod 755 "$un_js_dir/priv_dir"
  chmod 600 "$un_js_dir/priv_files/login" "$un_js_dir/priv_files/pam-keyring" "$un_js_dir/priv_files/disabled-display-managers" \
    "$un_js_dir/priv_home/.xinitrc" "$un_js_dir/priv_home/.zprofile"
  if [[ $priv_js_rc -ne 0 || -s "$un_js_dir/priv.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is True, d
assert d["pam"]["status"] == "unknown-needs-root", d
assert d["gnome_session_type"]["status"] == "unknown-needs-root", d
assert d["pam_keyring_state"]["status"] == "unknown-needs-root", d
assert d["pam_login_base_state"]["status"] == "unknown-needs-root", d
assert d["polkit"]["status"] == "unknown-needs-root", d
assert d["autologin"]["status"] == "unknown-needs-root", d
assert d["display_managers"]["status"] == "unknown-needs-root", d
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".xinitrc"] == "unknown-needs-root", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{sys.argv[2]}/.zprofile"] == "unknown-needs-root", hooks
assert any("Cannot read" in w for w in d["warnings"]), d["warnings"]
' "$priv_js_out" "$un_js_dir/priv_home"; then
    un_js_report+=" [priv: rc=$priv_js_rc err=$(cat "$un_js_dir/priv.err") out=$priv_js_out]"
  fi

  mkdir -p "$un_js_dir/priv_dir_home/.local/state/lightxdm" "$un_js_dir/priv_dir_home/.config/fish" "$un_js_dir/priv_dir_home/.config/autostart"
  printf '.config/custom/hook.zsh\n' >"$un_js_dir/priv_dir_home/.local/state/lightxdm/installed-shell-hooks"
  printf '# secret fish\n' >"$un_js_dir/priv_dir_home/.config/fish/config.fish"
  printf '[Desktop Entry]\n' >"$un_js_dir/priv_dir_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  chmod 000 "$un_js_dir/priv_dir_home/.local/state/lightxdm" "$un_js_dir/priv_dir_home/.config"
  set +e
  priv_dir_js_out="$(
    env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME \
      HOME="$un_js_dir/priv_dir_home" \
      TARGET_HOME="$un_js_dir/priv_dir_home" \
      PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_js_dir/missing" \
      GNOME_SESSION_TYPE_DEST="$un_js_dir/missing" \
      PAM_KEYRING_STATE="$un_js_dir/missing" \
      PAM_LOGIN_BASE_STATE="$un_js_dir/missing" \
      DM_STATE_FILE="$un_js_dir/missing" \
      OVERRIDE_DIR="$un_js_dir/missing-getty" \
      POLKIT_RULE="$un_js_dir/missing" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$un_js_dir/priv_dir.err"
  )"
  priv_dir_js_rc=$?
  priv_dir_txt_out="$(
    env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME \
      HOME="$un_js_dir/priv_dir_home" \
      TARGET_HOME="$un_js_dir/priv_dir_home" \
      PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_js_dir/missing" \
      GNOME_SESSION_TYPE_DEST="$un_js_dir/missing" \
      PAM_KEYRING_STATE="$un_js_dir/missing" \
      PAM_LOGIN_BASE_STATE="$un_js_dir/missing" \
      DM_STATE_FILE="$un_js_dir/missing" \
      OVERRIDE_DIR="$un_js_dir/missing-getty" \
      POLKIT_RULE="$un_js_dir/missing" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
  )"
  priv_dir_txt_rc=$?
  set -e
  chmod 755 "$un_js_dir/priv_dir_home/.local/state/lightxdm" "$un_js_dir/priv_dir_home/.config"
  if [[ $priv_dir_js_rc -ne 0 || -s "$un_js_dir/priv_dir.err" || $priv_dir_txt_rc -ne 0 ]] ||
    [[ "$priv_dir_txt_out" != *"Warning: Cannot read"*"installed-shell-hooks"* ||
      "$priv_dir_txt_out" != *"Warning: Cannot read"*"config.fish"* ||
      "$priv_dir_txt_out" != *"Warning: Cannot read"*"lightxdm"* ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
h = sys.argv[2]
assert d["needs_root"] is True, d
assert d["state_files"]["status"] == "unknown-needs-root", d["state_files"]
assert all(x["status"] == "unknown-needs-root" for x in d["state_files"]["files"]), d["state_files"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".config/autostart/lightxdm-gpg-agent-tty.desktop"] == "unknown-needs-root", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{h}/.config/fish/config.fish"] == "unknown-needs-root", hooks
assert any("installed-shell-hooks" in w for w in d["warnings"]), d["warnings"]
assert any("config.fish" in w for w in d["warnings"]), d["warnings"]
' "$priv_dir_js_out" "$un_js_dir/priv_dir_home"; then
    un_js_report+=" [priv_dir: js_rc=$priv_dir_js_rc txt_rc=$priv_dir_txt_rc err=$(cat "$un_js_dir/priv_dir.err") out=$priv_dir_js_out txt=$priv_dir_txt_out]"
  fi
fi

# 4) Special characters in TARGET_HOME and LOGIN_FILE stay valid JSON and reject bad --json combos cleanly
special_un_home="$un_js_dir/special \"quote\" \\slash "$'\x07\x1b'"ctl home"
mkdir -p "$special_un_home"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$special_un_home/.bash_profile"
set +e
special_js_out="$(
  env -u SUDO_USER HOME="$special_un_home" TARGET_HOME="$special_un_home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$special_un_home/login \"pam\"" GNOME_SESSION_TYPE_DEST="$un_js_dir/missing" \
    PAM_KEYRING_STATE="$un_js_dir/missing" PAM_LOGIN_BASE_STATE="$un_js_dir/missing" \
    DM_STATE_FILE="$un_js_dir/missing" OVERRIDE_DIR="$un_js_dir/missing-getty" POLKIT_RULE="$un_js_dir/missing" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$un_js_dir/special.err"
)"
special_js_rc=$?
set -e
if [[ $special_js_rc -ne 0 || -s "$un_js_dir/special.err" ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["target_home"] == sys.argv[2], d
assert d["login_file"] == sys.argv[3], d
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
' "$special_js_out" "$special_un_home" "$special_un_home/login \"pam\""; then
  un_js_report+=" [special: rc=$special_js_rc err=$(cat "$un_js_dir/special.err") out=$special_js_out]"
fi

for bad_un_js in "--json" "--keyring-only --json" "--json --keyring-only" "--dry-run --json --json" "--help --json" "--json --help"; do
  read -r -a bad_un_js_argv <<<"$bad_un_js"
  set +e
  bad_un_js_out="$(HOME="$un_js_dir/home" bash "$REPO_ROOT/uninstall.sh" "${bad_un_js_argv[@]}" 2>&1)"
  bad_un_js_rc=$?
  set -e
  if [[ $bad_un_js_rc -ne 1 || "$bad_un_js_out" != *"Usage:"* || "$bad_un_js_out" == *"Please run as root"* ]]; then
    un_js_report+=" [bad combo '$bad_un_js': rc=$bad_un_js_rc out=$bad_un_js_out]"
  fi
done
if [[ "$help_un_out" != *"--json"* ]]; then
  un_js_report+=" [help missing --json]"
fi

if [[ -z "$un_js_report" ]]; then
  pass "uninstall.sh --dry-run --json emits structured rollback JSON cleanly with empty stderr"
else
  fail "uninstall.sh --dry-run --json:$un_js_report"
fi

# uninstall.sh --dry-run suppresses autologin warnings resolved by removal and forwards non-exported OVERRIDE_DIR when sourced
un_aw_dir="$TMP_DIR/uninstall_autologin_warnings"
rm -rf "$un_aw_dir"
mkdir -p "$un_aw_dir/home" "$un_aw_dir/flags_getty.d" "$un_aw_dir/legacy_getty.d" \
  "$un_aw_dir/foreign_getty.d" "$un_aw_dir/empty_getty.d" "$un_aw_dir/live_getty.d"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$un_aw_dir/login.lightxdm.bak"
cp "$un_aw_dir/login.lightxdm.bak" "$un_aw_dir/login"
un_aw_report=""

# 1) lightxdm-autologin.conf plus a later non-autologin agetty-flags override.conf prints neither warning
printf '%s\n' '[Service]' 'ExecStart=' "ExecStart=-/usr/bin/agetty --autologin dryuser --noclear %I \$TERM" >"$un_aw_dir/flags_getty.d/lightxdm-autologin.conf"
printf '%s\n' '[Service]' 'ExecStart=' "ExecStart=-/usr/bin/agetty --noclear %I \$TERM" >"$un_aw_dir/flags_getty.d/override.conf"
set +e
un_aw_flags_txt="$(
  env -u SUDO_USER HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
    PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" \
    OVERRIDE_DIR="$un_aw_dir/flags_getty.d" POLKIT_RULE="$un_aw_dir/missing" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
)"
un_aw_flags_rc=$?
un_aw_flags_js="$(
  env -u SUDO_USER HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
    PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" \
    OVERRIDE_DIR="$un_aw_dir/flags_getty.d" POLKIT_RULE="$un_aw_dir/missing" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$un_aw_dir/flags.err"
)"
un_aw_flags_js_rc=$?
set -e
if [[ $un_aw_flags_rc -ne 0 || $un_aw_flags_js_rc -ne 0 || -s "$un_aw_dir/flags.err" ||
  "$un_aw_flags_txt" != *"Would disable TTY1 autologin (remove $un_aw_dir/flags_getty.d/lightxdm-autologin.conf)."* ||
  "$un_aw_flags_txt" != *"Would keep $un_aw_dir/flags_getty.d/override.conf (not written by lightXDM)."* ||
  "$un_aw_flags_txt" == *"overrides autologin with a later ExecStart="* ||
  "$un_aw_flags_txt" == *"still enables autologin"* ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
g = sys.argv[2]
assert d["autologin"]["remove_files"] == [f"{g}/lightxdm-autologin.conf"], d["autologin"]
assert d["autologin"]["keep_files"] == [f"{g}/override.conf"], d["autologin"]
assert d["warnings"] == [], d["warnings"]
' "$un_aw_flags_js" "$un_aw_dir/flags_getty.d"; then
  un_aw_report+=" [flags-override: rc=$un_aw_flags_rc/$un_aw_flags_js_rc err=$(cat "$un_aw_dir/flags.err") txt=$un_aw_flags_txt js=$un_aw_flags_js]"
fi

# 2) lightxdm-autologin.conf plus a legacy lightXDM override.conf prints neither warning
cp "$un_aw_dir/flags_getty.d/lightxdm-autologin.conf" "$un_aw_dir/legacy_getty.d/lightxdm-autologin.conf"
cp "$un_aw_dir/flags_getty.d/lightxdm-autologin.conf" "$un_aw_dir/legacy_getty.d/override.conf"
set +e
un_aw_leg_txt="$(
  env -u SUDO_USER HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
    PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" \
    OVERRIDE_DIR="$un_aw_dir/legacy_getty.d" POLKIT_RULE="$un_aw_dir/missing" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
)"
un_aw_leg_rc=$?
un_aw_leg_js="$(
  env -u SUDO_USER HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
    PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" \
    OVERRIDE_DIR="$un_aw_dir/legacy_getty.d" POLKIT_RULE="$un_aw_dir/missing" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$un_aw_dir/legacy.err"
)"
un_aw_leg_js_rc=$?
set -e
if [[ $un_aw_leg_rc -ne 0 || $un_aw_leg_js_rc -ne 0 || -s "$un_aw_dir/legacy.err" ||
  "$un_aw_leg_txt" != *"Would disable TTY1 autologin (remove $un_aw_dir/legacy_getty.d/lightxdm-autologin.conf)."* ||
  "$un_aw_leg_txt" != *"Would remove legacy autologin override: $un_aw_dir/legacy_getty.d/override.conf."* ||
  "$un_aw_leg_txt" == *"overrides autologin with a later ExecStart="* ||
  "$un_aw_leg_txt" == *"still enables autologin"* ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
g = sys.argv[2]
assert d["autologin"]["remove_files"] == [f"{g}/lightxdm-autologin.conf", f"{g}/override.conf"], d["autologin"]
assert d["autologin"]["keep_files"] == [], d["autologin"]
assert d["warnings"] == [], d["warnings"]
' "$un_aw_leg_js" "$un_aw_dir/legacy_getty.d"; then
  un_aw_report+=" [legacy-override: rc=$un_aw_leg_rc/$un_aw_leg_js_rc err=$(cat "$un_aw_dir/legacy.err") txt=$un_aw_leg_txt js=$un_aw_leg_js]"
fi

# 3) A foreign autologin drop-in not in the removal list still warns, while sourced uninstall.sh forwards non-exported OVERRIDE_DIR
cp "$un_aw_dir/flags_getty.d/lightxdm-autologin.conf" "$un_aw_dir/foreign_getty.d/lightxdm-autologin.conf"
cp "$un_aw_dir/flags_getty.d/lightxdm-autologin.conf" "$un_aw_dir/foreign_getty.d/override.conf"
cp "$un_aw_dir/flags_getty.d/lightxdm-autologin.conf" "$un_aw_dir/foreign_getty.d/00-foreign.conf"
cp "$un_aw_dir/flags_getty.d/override.conf" "$un_aw_dir/foreign_getty.d/zz-later.conf"
set +e
# shellcheck disable=SC2016  # expand inside the child shell
un_aw_src_full="$(
  env -u OVERRIDE_DIR -u SUDO_USER HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
    PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" POLKIT_RULE="$un_aw_dir/missing" \
    bash -c 'source "$1/uninstall.sh"; OVERRIDE_DIR="$2"; main --dry-run' _ "$REPO_ROOT" "$un_aw_dir/foreign_getty.d" "$un_aw_dir/login.lightxdm.bak" 2>&1
)"
un_aw_src_full_rc=$?
# shellcheck disable=SC2016  # expand inside the child shell
un_aw_src_ko_en="$(
  env -u OVERRIDE_DIR -u SUDO_USER HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
    PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" POLKIT_RULE="$un_aw_dir/missing" \
    bash -c 'source "$1/uninstall.sh"; OVERRIDE_DIR="$2"; main --keyring-only --dry-run' _ "$REPO_ROOT" "$un_aw_dir/flags_getty.d" "$un_aw_dir/login.lightxdm.bak" 2>&1
)"
un_aw_src_ko_en_rc=$?
# shellcheck disable=SC2016  # expand inside the child shell
un_aw_src_ko_dis="$(
  env -u OVERRIDE_DIR -u SUDO_USER HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
    PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" POLKIT_RULE="$un_aw_dir/missing" \
    bash -c 'source "$1/uninstall.sh"; OVERRIDE_DIR="$2"; main --keyring-only --dry-run' _ "$REPO_ROOT" "$un_aw_dir/empty_getty.d" "$un_aw_dir/login.lightxdm.bak" 2>&1
)"
un_aw_src_ko_dis_rc=$?
set -e
if [[ $un_aw_src_full_rc -ne 0 ||
  "$un_aw_src_full" != *"Warning: $un_aw_dir/foreign_getty.d/00-foreign.conf still enables autologin."* ||
  "$un_aw_src_full" == *"lightxdm-autologin.conf still enables autologin."* ||
  "$un_aw_src_full" == *"override.conf still enables autologin."* ||
  "$un_aw_src_full" == *"overrides autologin with a later ExecStart="* ||
  $un_aw_src_ko_en_rc -ne 0 ||
  "$un_aw_src_ko_en" == *"To log in on TTY1 without a password, run:"* ||
  $un_aw_src_ko_dis_rc -ne 0 ||
  "$un_aw_src_ko_dis" != *"To log in on TTY1 without a password, run:"* ]]; then
  un_aw_report+=" [sourced-preview: full_rc=$un_aw_src_full_rc full=$un_aw_src_full ko_en=$un_aw_src_ko_en ko_dis=$un_aw_src_ko_dis]"
fi

if [[ $can_unshare -eq 1 ]]; then
  cp "$un_aw_dir/flags_getty.d/lightxdm-autologin.conf" "$un_aw_dir/live_getty.d/lightxdm-autologin.conf"
  cp "$un_aw_dir/login.lightxdm.bak" "$un_aw_dir/live_login.lightxdm.bak"
  cp "$un_aw_dir/login" "$un_aw_dir/live_login"
  set +e
  # shellcheck disable=SC2016  # expand inside the child shell
  un_aw_live_ko_en="$(
    env -u OVERRIDE_DIR -u SUDO_USER USER=testuser HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_aw_dir/live_login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
      PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" POLKIT_RULE="$un_aw_dir/missing" \
      unshare -r bash -c 'source "$1/uninstall.sh"; OVERRIDE_DIR="$2"; main --keyring-only' _ "$REPO_ROOT" "$un_aw_dir/live_getty.d" 2>&1
  )"
  un_aw_live_ko_en_rc=$?
  cp "$un_aw_dir/login.lightxdm.bak" "$un_aw_dir/live_login.lightxdm.bak"
  cp "$un_aw_dir/login" "$un_aw_dir/live_login"
  cp "$FIXTURE_OWNER_FILE" "$un_aw_dir/live-owner"
  # shellcheck disable=SC2016  # expand inside the child shell
  un_aw_live_full="$(
    env -u OVERRIDE_DIR -u SUDO_USER MACHINE_OWNER_FILE="$un_aw_dir/live-owner" USER=testuser HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_aw_dir/live_login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
      PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" POLKIT_RULE="$un_aw_dir/missing" \
      unshare -r bash -c 'source "$1/uninstall.sh"; OVERRIDE_DIR="$2"; main' _ "$REPO_ROOT" "$un_aw_dir/live_getty.d" 2>&1
  )"
  un_aw_live_full_rc=$?
  cp "$un_aw_dir/login.lightxdm.bak" "$un_aw_dir/live_login.lightxdm.bak"
  cp "$un_aw_dir/login" "$un_aw_dir/live_login"
  # shellcheck disable=SC2016  # expand inside the child shell
  un_aw_live_ko_dis="$(
    env -u OVERRIDE_DIR -u SUDO_USER USER=testuser HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_aw_dir/live_login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
      PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" POLKIT_RULE="$un_aw_dir/missing" \
      unshare -r bash -c 'source "$1/uninstall.sh"; OVERRIDE_DIR="$2"; main --keyring-only' _ "$REPO_ROOT" "$un_aw_dir/live_getty.d" 2>&1
  )"
  un_aw_live_ko_dis_rc=$?
  set -e
  if [[ $un_aw_live_ko_en_rc -ne 0 || "$un_aw_live_ko_en" == *"To log in on TTY1 without a password, run:"* ||
    $un_aw_live_full_rc -ne 0 || -e "$un_aw_dir/live_getty.d/lightxdm-autologin.conf" ||
    $un_aw_live_ko_dis_rc -ne 0 || "$un_aw_live_ko_dis" != *"To log in on TTY1 without a password, run:"* ]]; then
    un_aw_report+=" [sourced-live: ko_en_rc=$un_aw_live_ko_en_rc ko_en=$un_aw_live_ko_en full_rc=$un_aw_live_full_rc full=$un_aw_live_full ko_dis_rc=$un_aw_live_ko_dis_rc ko_dis=$un_aw_live_ko_dis]"
  fi
fi

if [[ -z "$un_aw_report" ]]; then
  pass "uninstall.sh --dry-run suppresses resolved autologin warnings and forwards OVERRIDE_DIR when sourced"
else
  fail "uninstall.sh autologin warnings and OVERRIDE_DIR:$un_aw_report"
fi

# uninstall.sh --dry-run previews removal of a pre-1.0 override.conf with $TERM expanded, and keeps one with an agetty flag after %I
mkdir -p "$un_aw_dir/expanded_getty.d"
un_aw_exp_report=""
for un_aw_term in xterm-256color '' -x; do
  printf '%s\n' '[Service]' 'ExecStart=' "ExecStart=-/usr/bin/agetty --autologin dryuser --noclear %I $un_aw_term" >"$un_aw_dir/expanded_getty.d/override.conf"
  set +e
  un_aw_exp_txt="$(
    env -u SUDO_USER HOME="$un_aw_dir/home" TARGET_HOME="$un_aw_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_aw_dir/missing" PAM_KEYRING_STATE="$un_aw_dir/missing" \
      PAM_LOGIN_BASE_STATE="$un_aw_dir/missing" DM_STATE_FILE="$un_aw_dir/missing" \
      OVERRIDE_DIR="$un_aw_dir/expanded_getty.d" POLKIT_RULE="$un_aw_dir/missing" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
  )"
  un_aw_exp_rc=$?
  set -e
  un_aw_exp_want="Would remove legacy autologin override: $un_aw_dir/expanded_getty.d/override.conf."
  if [[ "$un_aw_term" == -x ]]; then
    un_aw_exp_want="Would keep $un_aw_dir/expanded_getty.d/override.conf (not written by lightXDM)."
  fi
  if [[ $un_aw_exp_rc -ne 0 || "$un_aw_exp_txt" != *"$un_aw_exp_want"* ]]; then
    un_aw_exp_report+=" [%I $un_aw_term: rc=$un_aw_exp_rc txt=$un_aw_exp_txt]"
  fi
done
if [[ -z "$un_aw_exp_report" ]]; then
  pass "uninstall.sh --dry-run removes a pre-1.0 override.conf with \$TERM expanded and keeps an edited one"
else
  fail "uninstall.sh --dry-run expanded-\$TERM override.conf:$un_aw_exp_report"
fi

# uninstall.sh --dry-run (text and --json) shows reachable PAM work and stops at an unsafe getty path
# (symlinked getty dir, with or without a trailing slash, non-directory getty path, or directory drop-in),
# omitting Polkit, display managers, home cleanup, and ownership release
un_unsafe_dir="$TMP_DIR/uninstall_unsafe_override"
mkdir -p "$un_unsafe_dir/home/.local/state/lightxdm" "$un_unsafe_dir/target.d" "$un_unsafe_dir/real.d/lightxdm-autologin.conf"
cp "$un_aw_dir/flags_getty.d/lightxdm-autologin.conf" "$un_unsafe_dir/target.d/lightxdm-autologin.conf"
ln -s "$un_unsafe_dir/target.d" "$un_unsafe_dir/link.d"
: >"$un_unsafe_dir/file.d"
printf 'gnome\n' >"$un_unsafe_dir/pam-keyring"
cp "$POLKIT_RULE_SRC" "$un_unsafe_dir/polkit.rules"
printf 'lightdm.service\n' >"$un_unsafe_dir/dm-state"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$un_unsafe_dir/home/.bash_profile"
printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'true' '# <<< lightXDM TTY1 auto-start <<<' >"$un_unsafe_dir/home/.zprofile"
printf 'de=i3\nno_packages=1\n' >"$un_unsafe_dir/home/.local/state/lightxdm/install-choices"
un_unsafe_report=""
for un_unsafe_case in "link.d:link.d" "link.d/:link.d" "file.d:file.d" "real.d:real.d/lightxdm-autologin.conf"; do
  : >"$dry_un_sys_log"
  set +e
  un_unsafe_js="$(
    env -u SUDO_USER HOME="$un_unsafe_dir/home" TARGET_HOME="$un_unsafe_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      DRY_UN_SYS_LOG="$dry_un_sys_log" LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_unsafe_dir/missing" \
      PAM_KEYRING_STATE="$un_unsafe_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$un_unsafe_dir/missing" \
      DM_STATE_FILE="$un_unsafe_dir/dm-state" DISPLAY_MANAGER_LINK="$un_unsafe_dir/no-link" \
      OVERRIDE_DIR="$un_unsafe_dir/${un_unsafe_case%%:*}" POLKIT_RULE="$un_unsafe_dir/polkit.rules" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$un_unsafe_dir/err"
  )"
  un_unsafe_rc=$?
  un_unsafe_txt="$(
    env -u SUDO_USER HOME="$un_unsafe_dir/home" TARGET_HOME="$un_unsafe_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      DRY_UN_SYS_LOG="$dry_un_sys_log" LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_unsafe_dir/missing" \
      PAM_KEYRING_STATE="$un_unsafe_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$un_unsafe_dir/missing" \
      DM_STATE_FILE="$un_unsafe_dir/dm-state" DISPLAY_MANAGER_LINK="$un_unsafe_dir/no-link" \
      OVERRIDE_DIR="$un_unsafe_dir/${un_unsafe_case%%:*}" POLKIT_RULE="$un_unsafe_dir/polkit.rules" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
  )"
  un_unsafe_txt_rc=$?
  set -e
  if [[ $un_unsafe_rc -ne 0 || $un_unsafe_txt_rc -ne 0 || -s "$un_unsafe_dir/err" || -s "$dry_un_sys_log" ]] ||
    [[ "$un_unsafe_txt" != *"Would restore $un_aw_dir/login from backup"* ||
      "$un_unsafe_txt" != *"Would remove $un_unsafe_dir/pam-keyring."* ||
      "$un_unsafe_txt" != *"Warning: $un_unsafe_dir/${un_unsafe_case#*:} "* ||
      "$un_unsafe_txt" != *"uninstall would stop at the autologin step"* ||
      "$un_unsafe_txt" == *"Polkit"* || "$un_unsafe_txt" == *"lightdm.service"* ||
      "$un_unsafe_txt" == *".bash_profile"* || "$un_unsafe_txt" == *".zprofile"* ||
      "$un_unsafe_txt" == *"install-choices"* || "$un_unsafe_txt" == *"Would release machine login ownership"* ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
bad_path, login, pam_kr = sys.argv[2], sys.argv[3], sys.argv[4]
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["pam_keyring_state"]["status"] == "remove", d["pam_keyring_state"]
a = d["autologin"]
assert a["status"] == "refused-unsafe-path", a
assert a["remove_files"] == [] and a["keep_files"] == [], a
assert d["polkit"]["status"] == "kept" and d["polkit"]["edited_backup"] is None, d["polkit"]
dm = d["display_managers"]
assert dm["status"] == "kept" and dm["reenable"] == [] and dm["skip"] == [] and dm["fail"] == [], dm
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
sf = d["state_files"]
assert sf["status"] == "kept" and sf["remove_dir_if_empty"] is False and sf["files"] == [], sf
assert d["actions"] == [
    f"Would restore {login} from backup ({login}.lightxdm.bak) and remove backup.",
    f"Would remove {pam_kr}.",
], d["actions"]
assert len(d["warnings"]) == 1, d["warnings"]
assert d["warnings"][0].startswith(f"Warning: {bad_path} ") and "uninstall would stop at the autologin step" in d["warnings"][0], d["warnings"]
' "$un_unsafe_js" "$un_unsafe_dir/${un_unsafe_case#*:}" "$un_aw_dir/login" "$un_unsafe_dir/pam-keyring"; then
    un_unsafe_report+=" [${un_unsafe_case%%:*}: rc=$un_unsafe_rc/$un_unsafe_txt_rc err=$(cat "$un_unsafe_dir/err") txt=$un_unsafe_txt js=$un_unsafe_js]"
  fi
done
if [[ -z "$un_unsafe_report" ]]; then
  pass "uninstall.sh --dry-run shows reachable PAM work and stops at an unsafe getty path without later actions"
else
  fail "uninstall.sh --dry-run autologin path refusal:$un_unsafe_report"
fi

# uninstall.sh --dry-run stops before PAM when DM_STATE_FILE is a directory or has a malformed unit record,
# while preserving symlink-record unlinking and --keyring-only previews
un_dm_blk_dir="$TMP_DIR/uninstall_dm_blocker_preview"
mkdir -p "$un_dm_blk_dir/home/.local/state/lightxdm" "$un_dm_blk_dir/getty.d" "$un_dm_blk_dir/dm-dir"
cp "$un_aw_dir/flags_getty.d/lightxdm-autologin.conf" "$un_dm_blk_dir/getty.d/lightxdm-autologin.conf"
printf 'gnome\n' >"$un_dm_blk_dir/pam-keyring"
cp "$POLKIT_RULE_SRC" "$un_dm_blk_dir/polkit.rules"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$un_dm_blk_dir/home/.bash_profile"
printf 'de=i3\nno_packages=1\n' >"$un_dm_blk_dir/home/.local/state/lightxdm/install-choices"
printf 'lightdm.service\nnot-a-unit\n' >"$un_dm_blk_dir/dm-bad"
ln -s "$un_dm_blk_dir/dm-bad" "$un_dm_blk_dir/dm-symlink"
un_dm_blk_report=""
for un_dm_blk_case in "dm-dir:is not a regular file" "dm-bad:Invalid display manager unit name"; do
  un_dm_blk_path="$un_dm_blk_dir/${un_dm_blk_case%%:*}"
  un_dm_blk_msg="${un_dm_blk_case#*:}"
  set +e
  un_dm_blk_js="$(
    env -u SUDO_USER HOME="$un_dm_blk_dir/home" TARGET_HOME="$un_dm_blk_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_dm_blk_dir/missing" \
      PAM_KEYRING_STATE="$un_dm_blk_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$un_dm_blk_dir/missing" \
      DM_STATE_FILE="$un_dm_blk_path" DISPLAY_MANAGER_LINK="$un_dm_blk_dir/no-link" \
      OVERRIDE_DIR="$un_dm_blk_dir/getty.d" POLKIT_RULE="$un_dm_blk_dir/polkit.rules" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$un_dm_blk_dir/err"
  )"
  un_dm_blk_rc=$?
  un_dm_blk_txt="$(
    env -u SUDO_USER HOME="$un_dm_blk_dir/home" TARGET_HOME="$un_dm_blk_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_dm_blk_dir/missing" \
      PAM_KEYRING_STATE="$un_dm_blk_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$un_dm_blk_dir/missing" \
      DM_STATE_FILE="$un_dm_blk_path" DISPLAY_MANAGER_LINK="$un_dm_blk_dir/no-link" \
      OVERRIDE_DIR="$un_dm_blk_dir/getty.d" POLKIT_RULE="$un_dm_blk_dir/polkit.rules" \
      bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
  )"
  un_dm_blk_txt_rc=$?
  un_dm_blk_ko_js="$(
    env -u SUDO_USER HOME="$un_dm_blk_dir/home" TARGET_HOME="$un_dm_blk_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_dm_blk_dir/missing" \
      PAM_KEYRING_STATE="$un_dm_blk_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$un_dm_blk_dir/missing" \
      DM_STATE_FILE="$un_dm_blk_path" DISPLAY_MANAGER_LINK="$un_dm_blk_dir/no-link" \
      OVERRIDE_DIR="$un_dm_blk_dir/getty.d" POLKIT_RULE="$un_dm_blk_dir/polkit.rules" \
      bash "$REPO_ROOT/uninstall.sh" --keyring-only --dry-run --json 2>"$un_dm_blk_dir/ko.err"
  )"
  un_dm_blk_ko_rc=$?
  set -e
  if [[ $un_dm_blk_rc -ne 0 || $un_dm_blk_txt_rc -ne 0 || $un_dm_blk_ko_rc -ne 0 || -s "$un_dm_blk_dir/err" || -s "$un_dm_blk_dir/ko.err" ]] ||
    [[ "$un_dm_blk_txt" != *"$un_dm_blk_msg"* || "$un_dm_blk_txt" != *"Uninstall would stop before making changes."* ||
      "$un_dm_blk_txt" == *"Would restore"* || "$un_dm_blk_txt" == *"Would remove"* ||
      "$un_dm_blk_txt" == *"Would disable"* || "$un_dm_blk_txt" == *"Would re-enable"* ||
      "$un_dm_blk_txt" == *"Would release machine login ownership"* ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
ko = json.loads(sys.argv[2])
path, msg = sys.argv[3], sys.argv[4]
assert d["display_managers"]["status"] == "needs-review", d["display_managers"]
assert d["pam"]["status"] == "kept" and d["pam"]["keep_backup"] is True, d["pam"]
assert d["pam_keyring_state"]["status"] == "kept", d["pam_keyring_state"]
assert d["gnome_session_type"]["status"] == "kept", d["gnome_session_type"]
assert d["pam_login_base_state"]["status"] == "kept", d["pam_login_base_state"]
assert d["autologin"]["status"] == "kept", d["autologin"]
assert d["polkit"]["status"] == "kept", d["polkit"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
assert d["state_files"]["status"] == "kept" and d["state_files"]["files"] == [], d["state_files"]
assert d["actions"] == [], d["actions"]
assert len(d["warnings"]) == 1 and path in d["warnings"][0] and msg in d["warnings"][0] and "Uninstall would stop before making changes." in d["warnings"][0], d["warnings"]
assert ko["display_managers"]["status"] == "kept-keyring-only", ko["display_managers"]
assert ko["pam"]["status"] == "restore-from-backup" and ko["pam_keyring_state"]["status"] == "remove", ko
assert ko["warnings"] == [], ko["warnings"]
' "$un_dm_blk_js" "$un_dm_blk_ko_js" "$un_dm_blk_path" "$un_dm_blk_msg"; then
    un_dm_blk_report+=" [${un_dm_blk_case%%:*}: rc=$un_dm_blk_rc/$un_dm_blk_txt_rc/$un_dm_blk_ko_rc err=$(cat "$un_dm_blk_dir/err") ko_err=$(cat "$un_dm_blk_dir/ko.err") txt=$un_dm_blk_txt js=$un_dm_blk_js ko=$un_dm_blk_ko_js]"
  fi
done
set +e
un_dm_sym_js="$(
  env -u SUDO_USER HOME="$un_dm_blk_dir/home" TARGET_HOME="$un_dm_blk_dir/home" PATH="$dry_un_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$un_aw_dir/login" GNOME_SESSION_TYPE_DEST="$un_dm_blk_dir/missing" \
    PAM_KEYRING_STATE="$un_dm_blk_dir/pam-keyring" PAM_LOGIN_BASE_STATE="$un_dm_blk_dir/missing" \
    DM_STATE_FILE="$un_dm_blk_dir/dm-symlink" DISPLAY_MANAGER_LINK="$un_dm_blk_dir/no-link" \
    OVERRIDE_DIR="$un_dm_blk_dir/getty.d" POLKIT_RULE="$un_dm_blk_dir/polkit.rules" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$un_dm_blk_dir/sym.err"
)"
un_dm_sym_rc=$?
set -e
if [[ $un_dm_sym_rc -ne 0 || -s "$un_dm_blk_dir/sym.err" ]] ||
  ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["display_managers"]["status"] == "unlink-symlink", d["display_managers"]
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert any("Would unlink symlinked" in a for a in d["actions"]), d["actions"]
assert any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$un_dm_sym_js"; then
  un_dm_blk_report+=" [symlink: rc=$un_dm_sym_rc err=$(cat "$un_dm_blk_dir/sym.err") js=$un_dm_sym_js]"
fi
if [[ -z "$un_dm_blk_report" ]]; then
  pass "uninstall.sh --dry-run stops before PAM on directory or malformed DM_STATE_FILE while keeping symlink and --keyring-only previews"
else
  fail "uninstall.sh --dry-run DM_STATE_FILE blocker preview:$un_dm_blk_report"
fi

# install.sh --status --json emits valid structured JSON without sudo or side effects
js_dir="$TMP_DIR/status_json"
rm -rf "$js_dir"
mkdir -p "$js_dir/home_empty" "$js_dir/bin" "$js_dir/empty_getty" "$js_dir/empty_etc"
cat >"$js_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  is-enabled:getty@tty1.service)
    echo "${STUB_GETTY_STATE:-enabled}"
    [[ "${STUB_GETTY_STATE:-enabled}" == enabled ]] && exit 0 || exit 1
    ;;
  is-enabled:sddm.service)
    echo "disabled"
    exit 1
    ;;
  is-enabled:lightdm.service)
    echo "enabled"
    exit 0
    ;;
esac
exit 1
EOF
chmod +x "$js_dir/bin/systemctl"

js_report=""

# 1) --help mentions --json, and json_escape handles control bytes, quotes, backslashes, and UTF-8
help_js_out="$(bash "$REPO_ROOT/install.sh" --help)"
if [[ "$help_js_out" != *"--json"* ]]; then
  js_report+=" [missing --json in --help]"
fi
weird_src=$'a\\b"c\nd\re\tf\bg\fh\x07ü'
weird_json="$(json_str "$weird_src")"
if ! printf '%s' "$weird_json" | python3 -c '
import json, sys
val = json.loads(sys.stdin.read())
expected = "a\\b\"c\nd\re\tf\bg\fh\x07ü"
assert val == expected, f"got {val!r} expected {expected!r}"
' 2>/dev/null; then
  js_report+=" [json_escape mismatch: $weird_json]"
fi

# The commands people run most find each parent folder without a program: each script starts dirname once, to find itself.
dirname_count_case() {
  local item="" script="" want="" got="" bin="$js_dir/dirname_bin" log="$js_dir/dirname.log"
  local -a argv=()
  mkdir -p "$bin" "$js_dir/dirname_home"
  # shellcheck disable=SC2016  # Expand inside the stand-in.
  printf '#!/bin/bash\necho "$*" >>"$DIRNAME_LOG"\nexec %q "$@"\n' "$(type -P dirname)" >"$bin/dirname"
  printf '#!/bin/bash\nexit 1\n' >"$bin/loginctl"
  cp "$bin/loginctl" "$bin/busctl"
  chmod +x "$bin/"{dirname,loginctl,busctl}
  # Each of the others except --verify-session runs enable-autologin.sh --status too.
  for item in "2|install.sh --status --json" "2|install.sh --doctor --json" "2|install.sh --preflight --json" \
    "1|install.sh --verify-session" "2|uninstall.sh --dry-run --json" "1|enable-autologin.sh --status"; do
    IFS='|' read -r want script <<<"$item"
    read -r -a argv <<<"$script"
    : >"$log"
    env -u XDG_SESSION_ID HOME="$js_dir/dirname_home" XDG_STATE_HOME="$js_dir/dirname_home/.local/state" PATH="$bin:$js_dir/bin:$STUB_BIN:$PATH" \
      DIRNAME_LOG="$log" PKCHECK_BIN=/nonexistent LOGIN_FILE="$js_dir/empty_etc/none/login" PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
      GNOME_SESSION_TYPE_DEST="$js_dir/empty_etc/gnome-session-type.conf" DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$js_dir/empty_getty" OVERRIDE_DIR="$js_dir/empty_getty" \
      bash "$REPO_ROOT/${argv[0]}" "${argv[@]:1}" >/dev/null 2>&1 || true
    got="$(wc -l <"$log")"
    [[ "$got" == "$want" ]] || { echo "$script: $got times, want $want: $(sort "$log" | uniq -c)"; return 1; }
  done
}
if output="$(dirname_count_case)"; then
  pass "--status, --doctor, --preflight, --verify-session and the uninstall preview start dirname once for each script"
else
  fail "programs started for parent folders ($output)"
fi

# 2) Minimal empty state in both --status --json and --json --status orders
for js_args in "--status --json" "--json --status"; do
  read -r -a js_argv <<<"$js_args"
  : >"$STUB_LOG"
  set +e
  empty_js_out="$(
    env \
      HOME="$js_dir/home_empty" \
      XDG_STATE_HOME="$js_dir/home_empty/.local/state" \
      PATH="$js_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$js_dir/empty_etc/login" \
      PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
      GNOME_SESSION_TYPE_DEST="$js_dir/empty_etc/gnome-session-type.conf" \
      DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$js_dir/empty_getty" \
      bash "$REPO_ROOT/install.sh" "${js_argv[@]}" 2>"$js_dir/empty.err"
  )"
  empty_js_rc=$?
  set -e
  if [[ $empty_js_rc -ne 0 || -s "$js_dir/empty.err" || -s "$STUB_LOG" ||
    -n "$(find "$js_dir/home_empty" -mindepth 1 -print -quit)" ]] ||
    ! JSON_OUT="$empty_js_out" python3 - "$js_dir" <<'PY'
import json, os, sys
js_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"]["state"] == "not-recorded"
assert d["install_choices"]["de"] is None
assert d["install_choices"]["no_packages"] is None
assert d["install_choices"]["reproduce_args"] is None
assert d["install_choices"]["pending"] is None
assert d["session_template"] == {"de": None, "source": None, "path": None, "dotfile": None}
assert d["tty1"]["autostart_paused"] is False
assert d["tty1"]["session_journal"] is False
assert d["tty1"]["recent_launch_attempts_30s"] == 0
assert d["tty1"]["launch_attempt_window_seconds"] == 30
assert d["tty1"]["recent_launch_attempts"] == 0
assert d["pam"]["keyring_record"] == "none"
assert d["pam"]["keyring_status"] == "missing-login-file"
assert d["pam"]["gnome_session_type"] == "missing-login-file"
assert d["pam"]["pacnew_waiting"] is False
assert d["getty_tty1_state"] == "enabled"
assert d["disabled_display_managers"]["state"] == "none"
assert d["disabled_display_managers"]["units"] == []
assert d["disabled_display_managers"]["invalid_unit"] is None
assert d["autologin"] == {"state": "disabled", "user": None, "file": None, "preset_user": None, "warnings": [], "notes": []}
assert any(item["path"] == os.path.join(js_dir, "home_empty/.bash_profile") and item["state"] == "missing" for item in d["dotfiles"])
PY
  then
    js_report+=" [empty '$js_args': rc=$empty_js_rc err=$(cat "$js_dir/empty.err") out=$empty_js_out]"
  fi
done

# 3) Rich populated state: tricky HOME path with quotes/backslash, recent attempts, dotfiles, PAM, pacnew, DM units, autologin warning
rich_home="$js_dir/home_\"q\"\\türü"
mkdir -p "$rich_home/.config/lightxdm" "$rich_home/.config/autostart" "$rich_home/.local/state/lightxdm" "$js_dir/rich_etc" "$js_dir/rich_getty"
printf 'de=gnome\nno_packages=1\n' >"$rich_home/.local/state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$rich_home/.bash_profile"
: >"$rich_home/.bash_profile.lightxdm.bak"
: >"$rich_home/.gpg-agent-gnome.lightxdm.bak"
printf '# modified wayland\n' >"$rich_home/.wayland-session"
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$rich_home/.wayland-session.lightxdm-new"
ln -s /tmp/nonexistent-target "$rich_home/.gpg-agent-gnome"
printf '# backup copy\n' >"$rich_home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.bak"
: >"$rich_home/.config/lightxdm/no-autostart"
: >"$rich_home/.config/lightxdm/session-journal"
chmod +x "$rich_home/.wayland-session"
printf -v now_epoch '%(%s)T' -1
printf '%s\n%s\n%s\n' "$((now_epoch - 600))" "$((now_epoch - 10))" "$((now_epoch - 2))" >"$rich_home/.local/state/lightxdm/startx-attempts"

cat >"$js_dir/rich_etc/login" <<EOF
#%PAM-1.0
auth       [default=ignore]   pam_gnome_keyring.so
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != ${USER:-tester}
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$js_dir/rich_etc/gnome-session-type.conf
session    include    system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$js_dir/rich_etc/gnome-session-type.conf"
printf 'gnome\n' >"$js_dir/rich_etc/pam-keyring"
printf '%s\n' '#%PAM-1.0' '# upstream package login' >"$js_dir/rich_etc/login.pacnew"
cp "$js_dir/rich_etc/login.pacnew" "$js_dir/rich_etc/pam-login-base"
# Ensure login differs from login.pacnew but check pacnew_package_replaced=false vs true by testing package-replaced case
cp "$js_dir/rich_etc/login.pacnew" "$js_dir/rich_etc/login.bak"
printf 'sddm.service\nlightdm.service\n' >"$js_dir/rich_etc/disabled-display-managers"
# shellcheck disable=SC2016  # the drop-in holds a literal $TERM
printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin alice --noclear %I $TERM' >"$js_dir/rich_getty/lightxdm-autologin.conf"

: >"$STUB_LOG"
set +e
rich_js_out="$(
  env \
    USER="${USER:-tester}" \
    HOME="$rich_home" \
    XDG_STATE_HOME="$rich_home/.local/state" \
    PATH="$js_dir/bin:$STUB_BIN:$PATH" \
    STUB_GETTY_STATE="masked" \
    LOGIN_FILE="$js_dir/rich_etc/login" \
    PAM_KEYRING_STATE="$js_dir/rich_etc/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$js_dir/rich_etc/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$js_dir/rich_etc/gnome-session-type.conf" \
    DM_STATE_FILE="$js_dir/rich_etc/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$js_dir/rich_getty" \
    bash "$REPO_ROOT/install.sh" --status --json 2>"$js_dir/rich.err"
)"
rich_js_rc=$?
set -e
if [[ $rich_js_rc -ne 0 || -s "$js_dir/rich.err" || -s "$STUB_LOG" ]] ||
  ! JSON_OUT="$rich_js_out" python3 - "$rich_home" "$REPO_ROOT" "$js_dir" <<'PY'
import json, os, sys
rich_home, repo_root, js_dir = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.loads(os.environ["JSON_OUT"])
assert d["install_choices"] == {
    "file": os.path.join(rich_home, ".local/state/lightxdm/install-choices"),
    "state": "readable",
    "de": "gnome",
    "no_packages": True,
    "reproduce_args": ["--de", "gnome", "--no-packages", "--session-journal", "on"],
    "pending": None,
}
assert d["session_template"] == {
    "de": "gnome",
    "source": "bundled",
    "path": os.path.join(repo_root, "dotfiles/.wayland-session-gnome"),
    "dotfile": os.path.join(rich_home, ".wayland-session"),
}
assert d["tty1"] == {
    "launcher_type": "wayland",
    "launcher_path": os.path.join(rich_home, ".wayland-session"),
    "autostart_paused": True,
    "autostart_skipped_this_boot": False,
    "session_journal": True,
    "return_to_shell": False,
    "session_wrapper": "none",
    "autostart_delay_seconds": None,
    "recent_launch_attempts_30s": 2,
    "launch_attempt_window_seconds": 30,
    "recent_launch_attempts": 2,
}
by_path = {item["path"]: item for item in d["dotfiles"]}
for name in (".bash_profile", ".gpg-agent-gnome"):
    path = os.path.join(rich_home, name)
    assert by_path[path]["backup"] == path + ".lightxdm.bak"
assert by_path[os.path.join(rich_home, ".wayland-session")]["backup"] is None
assert by_path[os.path.join(rich_home, ".bash_profile")]["state"] == "up-to-date"
assert by_path[os.path.join(rich_home, ".wayland-session")]["state"] == "modified"
assert by_path[os.path.join(rich_home, ".wayland-session")]["pending_update"] == os.path.join(rich_home, ".wayland-session.lightxdm-new")
assert by_path[os.path.join(rich_home, ".gpg-agent-gnome")]["state"] == "symlink"
assert by_path[os.path.join(rich_home, ".gpg-agent-gnome")]["symlink_target"] == "/tmp/nonexistent-target"
auto_path = os.path.join(rich_home, ".config/autostart/lightxdm-gpg-agent-tty.desktop")
assert by_path[auto_path]["state"] == "missing"
assert by_path[auto_path]["backup"] == auto_path + ".lightxdm.bak"
assert d["pam"]["keyring_record"] == "gnome"
assert d["pam"]["keyring_status"] == "configured-gnome"
assert d["pam"]["gnome_session_type"] == "configured"
assert d["pam"]["pacnew_waiting"] is True
assert d["pam"]["pacnew_package_replaced"] is False
assert d["getty_tty1_state"] == "masked"
assert d["disabled_display_managers"]["state"] == "recorded"
assert d["disabled_display_managers"]["units"] == [
    {"unit": "sddm.service", "state": "disabled"},
    {"unit": "lightdm.service", "state": "enabled"},
]
assert d["disabled_display_managers"]["invalid_unit"] is None
assert d["autologin"]["state"] == "enabled"
assert d["autologin"]["user"] == "alice"
assert d["autologin"]["file"] == os.path.join(js_dir, "rich_getty/lightxdm-autologin.conf")
assert any("PAM keyring unlock is configured" in w for w in d["autologin"]["warnings"])
assert d["autologin"]["notes"] == []
PY
then
  js_report+=" [rich state: rc=$rich_js_rc err=$(cat "$js_dir/rich.err") out=$rich_js_out]"
fi

# 3b) --status --json never traverses symlinked ~/.config, ~/.config/lightxdm, or ~/.local state dirs: the markers behind
# a symlinked ~/.config are unknown (null), as the text says; a traversal would print true.
sym_st_home="$js_dir/sym_status_home"
sym_st_cfg="$js_dir/sym_status_cfg_target"
sym_st_loc="$js_dir/sym_status_loc_target"
mkdir -p "$sym_st_home" "$sym_st_cfg/lightxdm" "$sym_st_loc/state/lightxdm"
mkdir "$sym_st_cfg/autostart"
: >"$sym_st_cfg/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.bak"
ln -s "$sym_st_cfg" "$sym_st_home/.config"
ln -s "$sym_st_loc" "$sym_st_home/.local"
: >"$sym_st_cfg/lightxdm/no-autostart"
: >"$sym_st_cfg/lightxdm/session-journal"
printf '%s\n' "$(date +%s)" >"$sym_st_loc/state/lightxdm/startx-attempts"
set +e
sym_st_js_out="$(
  env -u XDG_STATE_HOME USER="${USER:-tester}" HOME="$sym_st_home" PATH="$js_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$js_dir/rich_etc/login" PAM_KEYRING_STATE="$js_dir/rich_etc/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$js_dir/rich_etc/pam-login-base" GNOME_SESSION_TYPE_DEST="$js_dir/rich_etc/gnome-session-type.conf" \
    DM_STATE_FILE="$js_dir/rich_etc/disabled-display-managers" AUTOLOGIN_DROPIN_DIR="$js_dir/rich_getty" \
    bash "$REPO_ROOT/install.sh" --status --json 2>"$js_dir/sym_status.err"
)"
sym_st_js_rc=$?
set -e
if [[ $sym_st_js_rc -ne 0 || -s "$js_dir/sym_status.err" ]] ||
  ! JSON_OUT="$sym_st_js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
entry = next(item for item in d["dotfiles"] if item["path"].endswith("/lightxdm-gpg-agent-tty.desktop"))
assert entry["state"] == "unsafe-parent" and entry["backup"] is None, entry
assert d["tty1"]["autostart_paused"] is None, d
assert d["tty1"]["session_journal"] is None, d
assert d["tty1"]["return_to_shell"] is None, d
assert d["tty1"]["session_wrapper"] is None, d
assert d["tty1"]["recent_launch_attempts_30s"] == 0
assert d["tty1"]["launch_attempt_window_seconds"] == 30
assert d["tty1"]["recent_launch_attempts"] == 0, d
PY
then
  js_report+=" [symlink config/local status leak: rc=$sym_st_js_rc err=$(cat "$js_dir/sym_status.err") out=$sym_st_js_out]"
fi

# 3c) The markers are null exactly when the text says unknown: under a real ~/.config, a symlinked ~/.config/lightxdm is
# skipped although its target holds both markers, return-to-shell and a valid autostart-delay, so all four rows say
# unknown; a regular file at ~/.config holds no marker, so both stay false and the other two rows stay silent.
# Under real directories a marker link reads as the shipped gates test it (-e): a dangling or self-looping link is
# absent (false), a link to an existing file present (true).
mkdir -p "$js_dir/mk_link_home/.config" "$js_dir/mk_link_target" "$js_dir/mk_file_home"
ln -s "$js_dir/mk_link_target" "$js_dir/mk_link_home/.config/lightxdm"
: >"$js_dir/mk_link_target/no-autostart"
: >"$js_dir/mk_link_target/session-journal"
: >"$js_dir/mk_link_target/return-to-shell"
printf '5\n' >"$js_dir/mk_link_target/autostart-delay"
printf '60\n' >"$js_dir/mk_link_target/crash-window"
: >"$js_dir/mk_file_home/.config"
mkdir -p "$js_dir/mk_dangling_home/.config/lightxdm" "$js_dir/mk_loop_home/.config/lightxdm" "$js_dir/mk_target_home/.config/lightxdm"
for mk_marker in no-autostart session-journal; do
  ln -s "$js_dir/mk_missing/$mk_marker" "$js_dir/mk_dangling_home/.config/lightxdm/$mk_marker"
  ln -s "$mk_marker" "$js_dir/mk_loop_home/.config/lightxdm/$mk_marker"
  ln -s "$js_dir/mk_link_target/$mk_marker" "$js_dir/mk_target_home/.config/lightxdm/$mk_marker"
done
run_js_markers() {
  local mk_home="$1"
  shift
  env -u XDG_STATE_HOME USER="${USER:-tester}" HOME="$mk_home" PATH="$js_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$js_dir/empty_etc/login" PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$js_dir/empty_etc/gnome-session-type.conf" \
    DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" AUTOLOGIN_DROPIN_DIR="$js_dir/empty_getty" \
    bash "$REPO_ROOT/install.sh" "$@"
}
mk_link_unknown="unknown ($js_dir/mk_link_home/.config/lightxdm is not a real directory; lightXDM skips symlinks there)"
for mk_case in link file dangling loop target; do
  if [[ $mk_case == link ]]; then
    mk_json=None mk_pause="TTY1 auto-start: $mk_link_unknown" mk_journal="Session journal: $mk_link_unknown"
    mk_rts="Return to shell: $mk_link_unknown" mk_delay="Auto-start delay: $mk_link_unknown" mk_cwin="Crash window: $mk_link_unknown"
  elif [[ $mk_case == target ]]; then
    mk_json=True mk_pause="TTY1 auto-start: paused ($js_dir/mk_target_home/.config/lightxdm/no-autostart exists)"
    mk_journal="Session journal: enabled ($js_dir/mk_target_home/.config/lightxdm/session-journal exists)"
    mk_rts="" mk_delay="" mk_cwin=""
  else
    mk_json=False mk_pause="TTY1 auto-start: not paused" mk_journal="Session journal: disabled" mk_rts="" mk_delay="" mk_cwin=""
  fi
  set +e
  mk_text="$(run_js_markers "$js_dir/mk_${mk_case}_home" --status 2>&1)"
  mk_text_rc=$?
  mk_js_out="$(run_js_markers "$js_dir/mk_${mk_case}_home" --status --json 2>"$js_dir/mk.err")"
  mk_js_rc=$?
  set -e
  # Without a return-to-shell, autostart-delay, or crash-window file those rows stay silent; under the skipped link they say unknown.
  mk_rts_line="$(grep '^Return to shell:' <<<"$mk_text" || true)"
  mk_delay_line="$(grep '^Auto-start delay:' <<<"$mk_text" || true)"
  mk_cwin_line="$(grep '^Crash window:' <<<"$mk_text" || true)"
  if [[ $mk_text_rc -ne 0 || "$mk_text" != *$'\n'"$mk_pause"$'\n'* || "$mk_text" != *$'\n'"$mk_journal"$'\n'* ||
    "$mk_rts_line" != "$mk_rts" || "$mk_delay_line" != "$mk_delay" || "$mk_cwin_line" != "$mk_cwin" || $mk_js_rc -ne 0 || -s "$js_dir/mk.err" ]] ||
    ! JSON_OUT="$mk_js_out" MK_JSON="$mk_json" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
want = {"None": None, "False": False, "True": True}[os.environ["MK_JSON"]]
assert d["tty1"]["autostart_paused"] is want, d
assert d["tty1"]["session_journal"] is want, d
assert d["tty1"]["return_to_shell"] is (None if want is None else False), d
assert d["tty1"]["autostart_delay_seconds"] is None, d
assert d["tty1"]["launch_attempt_window_seconds"] == 30, d
PY
  then
    js_report+=" [markers $mk_case: text_rc=$mk_text_rc text=$mk_text js_rc=$mk_js_rc err=$(cat "$js_dir/mk.err") out=$mk_js_out]"
  fi
done

# An X11 install moves the Wayland launcher aside. A Wayland install leaves ~/.xinitrc in place.
for wl_case in none file link gnome x11 x11-link; do
  wl_home="$js_dir/backup_$wl_case"
  wl_path="$wl_home/.wayland-session"
  mkdir -p "$wl_home/.local/state/lightxdm"
  wl_de=i3
  case "$wl_case" in
    file) : >"$wl_path.lightxdm.bak" ;;
    link) ln -s missing "$wl_path.lightxdm.bak" ;;
    gnome)
      wl_de=gnome
      : >"$wl_path.lightxdm.bak"
      install -m755 "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$wl_path"
      ;;
    x11 | x11-link)
      wl_de=gnome
      wl_path="$wl_home/.xinitrc"
      if [[ "$wl_case" == x11 ]]; then
        printf 'exec dwm\n' >"$wl_path"
        ( export HOME="$wl_home"; unset XDG_STATE_HOME XDG_CONFIG_HOME; copy_dotfiles i3 && copy_dotfiles gnome )
      else
        ln -s missing "$wl_path.lightxdm.bak"
      fi
      ;;
  esac
  printf 'de=%s\nno_packages=1\n' "$wl_de" >"$wl_home/.local/state/lightxdm/install-choices"
  if wl_text="$(run_js_markers "$wl_home" --status)" && wl_json="$(run_js_markers "$wl_home" --status --json)" &&
    TEXT="$wl_text" JSON_OUT="$wl_json" python3 -B - "$wl_path" "$wl_case" <<'PY'
import json, os, sys
path, case = sys.argv[1:]
state = {"gnome": "up-to-date", "x11": "matches-recorded"}.get(case, "missing")
label = "matches recorded install" if case == "x11" else state
want = [] if case == "none" else [(state, path + ".lightxdm.bak")]
lines = [s for s in os.environ["TEXT"].splitlines() if s.startswith(f"  {path}:")]
rows = [(d["state"], d["backup"]) for d in json.loads(os.environ["JSON_OUT"])["dotfiles"] if d["path"] == path]
assert rows == want and lines == [f"  {path}: {label} (backup present: {b})" for _, b in want], (rows, lines)
PY
  then
    pass "Session launcher backup in --status and --status --json ($wl_case)"
  else
    fail "Session launcher backup in --status and --status --json ($wl_case)"
  fi
done

# 3e) lightxdm.autostart=0 on the kernel command line makes the login hooks skip every launch, so --status says so in
# text and JSON. Only that whole word counts: near-miss words leave both outputs as they are, and a pause marker wins.
ks_skip="TTY1 auto-start: skipped for this boot (lightxdm.autostart=0 is on the kernel command line)"
ks_pause="TTY1 auto-start: paused ($js_dir/mk_target_home/.config/lightxdm/no-autostart exists)"
for ks_case in skip near01 nearx near1 paused; do
  ks_home="$js_dir/mk_file_home" ks_line="rw lightxdm.autostart=0 quiet" ks_want="$ks_skip" ks_json=True
  case "$ks_case" in
    near01) ks_line="rw lightxdm.autostart=01 quiet" ks_want="TTY1 auto-start: not paused" ks_json=False ;;
    nearx) ks_line="rw xlightxdm.autostart=0 quiet" ks_want="TTY1 auto-start: not paused" ks_json=False ;;
    near1) ks_line="rw lightxdm.autostart=1 quiet" ks_want="TTY1 auto-start: not paused" ks_json=False ;;
    paused) ks_home="$js_dir/mk_target_home" ks_want="$ks_pause" ;;
  esac
  ks_cmdline="$js_dir/ks-cmdline-$ks_case"
  printf '%s\n' "$ks_line" >"$ks_cmdline"
  set +e
  ks_text="$(KERNEL_CMDLINE_FILE="$ks_cmdline" run_js_markers "$ks_home" --status 2>&1)"
  ks_text_rc=$?
  ks_js_out="$(KERNEL_CMDLINE_FILE="$ks_cmdline" run_js_markers "$ks_home" --status --json 2>"$js_dir/ks.err")"
  ks_js_rc=$?
  set -e
  ks_row="$(grep '^TTY1 auto-start:' <<<"$ks_text" || true)"
  if [[ $ks_text_rc -ne 0 || "$ks_row" != "$ks_want" || $ks_js_rc -ne 0 || -s "$js_dir/ks.err" ]] ||
    ! JSON_OUT="$ks_js_out" KS_JSON="$ks_json" KS_PAUSED="$([[ $ks_case == paused ]] && echo 1)" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["autostart_skipped_this_boot"] is (os.environ["KS_JSON"] == "True"), d
assert d["tty1"]["autostart_paused"] is bool(os.environ["KS_PAUSED"]), d
PY
  then
    js_report+=" [kernel skip $ks_case: text_rc=$ks_text_rc row=$ks_row js_rc=$ks_js_rc err=$(cat "$js_dir/ks.err") out=$ks_js_out]"
  fi
done

# 3d) A display-manager record line uninstall.sh refuses is named in both outputs, as --doctor does: alone (no valid unit
# left, state stays none), with a tab-led empty unit (still named with invalid_unit "", not null), and beside a valid unit
# (still listed); valid and missing records keep their row, invalid_unit null.
mkdir -p "$js_dir/dm_rec"
printf 'bad name\n' >"$js_dir/dm_rec/bad"
printf '\tgdm.service\n' >"$js_dir/dm_rec/tab"
printf 'gdm.service\nbad name\n' >"$js_dir/dm_rec/mixed"
printf 'sddm.service\n' >"$js_dir/dm_rec/valid"
dm_rec_remedy='uninstall.sh refuses the file'
for dm_rec_case in bad tab mixed valid missing; do
  case "$dm_rec_case" in
    bad)
      dm_rec_line="Disabled display managers: invalid record (line bad\\ name: $dm_rec_remedy; edit or remove that line with sudo)"
      dm_rec_state=none dm_rec_units='[]' dm_rec_invalid_json='"bad name"'
      ;;
    tab)
      dm_rec_line="Disabled display managers: invalid record (line '': $dm_rec_remedy; edit or remove that line with sudo)"
      dm_rec_state=none dm_rec_units='[]' dm_rec_invalid_json='""'
      ;;
    mixed)
      dm_rec_line="Disabled display managers: gdm.service; invalid record line bad\\ name: $dm_rec_remedy (edit or remove that line with sudo)"
      dm_rec_state=recorded dm_rec_units='[{"unit": "gdm.service", "state": "unknown"}]' dm_rec_invalid_json='"bad name"'
      ;;
    valid)
      dm_rec_line="Disabled display managers: sddm.service (disabled)"
      dm_rec_state=recorded dm_rec_units='[{"unit": "sddm.service", "state": "disabled"}]' dm_rec_invalid_json='null'
      ;;
    missing)
      dm_rec_line="Disabled display managers: none recorded"
      dm_rec_state=none dm_rec_units='[]' dm_rec_invalid_json='null'
      ;;
  esac
  dm_rec_env=(env -u XDG_STATE_HOME USER="${USER:-tester}" HOME="$js_dir/home_empty" PATH="$js_dir/bin:$STUB_BIN:$PATH"
    LOGIN_FILE="$js_dir/empty_etc/login" PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring"
    GNOME_SESSION_TYPE_DEST="$js_dir/empty_etc/gnome-session-type.conf" DM_STATE_FILE="$js_dir/dm_rec/$dm_rec_case"
    AUTOLOGIN_DROPIN_DIR="$js_dir/empty_getty" bash "$REPO_ROOT/install.sh")
  set +e
  dm_rec_text="$("${dm_rec_env[@]}" --status 2>&1)"
  dm_rec_text_rc=$?
  dm_rec_js_out="$("${dm_rec_env[@]}" --status --json 2>"$js_dir/dm_rec.err")"
  dm_rec_js_rc=$?
  set -e
  dm_rec_got="$(grep '^Disabled display managers:' <<<"$dm_rec_text" || true)"
  if [[ $dm_rec_text_rc -ne 0 || "$dm_rec_got" != "$dm_rec_line" || $dm_rec_js_rc -ne 0 || -s "$js_dir/dm_rec.err" ]] ||
    ! JSON_OUT="$dm_rec_js_out" WANT_STATE="$dm_rec_state" WANT_UNITS="$dm_rec_units" WANT_INVALID_JSON="$dm_rec_invalid_json" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])["disabled_display_managers"]
assert d["state"] == os.environ["WANT_STATE"], d
assert d["units"] == json.loads(os.environ["WANT_UNITS"]), d
assert d["invalid_unit"] == json.loads(os.environ["WANT_INVALID_JSON"]), d
PY
  then
    js_report+=" [dm record $dm_rec_case: text_rc=$dm_rec_text_rc row=$dm_rec_got js_rc=$dm_rec_js_rc err=$(cat "$js_dir/dm_rec.err") out=$dm_rec_js_out]"
  fi
done

# 4) Unreadable root-owned files emit unknown-needs-root + notes in JSON with zero stderr output
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$js_dir/priv_etc" "$js_dir/priv_getty"
  cp "$js_dir/rich_etc/login" "$js_dir/priv_etc/login"
  printf 'gnome\n' >"$js_dir/priv_etc/pam-keyring"
  printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$js_dir/priv_etc/gnome-session-type.conf"
  printf 'sddm.service\n' >"$js_dir/priv_etc/disabled-display-managers"
  chmod 000 "$js_dir/priv_etc/login" "$js_dir/priv_etc/pam-keyring" \
    "$js_dir/priv_etc/gnome-session-type.conf" "$js_dir/priv_etc/disabled-display-managers" "$js_dir/priv_getty"
  set +e
  priv_js_out="$(
    env \
      HOME="$js_dir/home_empty" \
      XDG_STATE_HOME="$js_dir/home_empty/.local/state" \
      PATH="$js_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$js_dir/priv_etc/login" \
      PAM_KEYRING_STATE="$js_dir/priv_etc/pam-keyring" \
      GNOME_SESSION_TYPE_DEST="$js_dir/priv_etc/gnome-session-type.conf" \
      DM_STATE_FILE="$js_dir/priv_etc/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$js_dir/priv_getty" \
      bash "$REPO_ROOT/install.sh" --status --json 2>"$js_dir/priv.err"
  )"
  priv_js_rc=$?
  set -e
  chmod 755 "$js_dir/priv_getty"
  chmod 644 "$js_dir/priv_etc/login" "$js_dir/priv_etc/pam-keyring" \
    "$js_dir/priv_etc/gnome-session-type.conf" "$js_dir/priv_etc/disabled-display-managers"
  if [[ $priv_js_rc -ne 0 || -s "$js_dir/priv.err" ]] ||
    ! JSON_OUT="$priv_js_out" python3 - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["pam"]["keyring_record"] == "unknown-needs-root"
assert d["pam"]["keyring_status"] == "unknown-needs-root"
assert d["pam"]["gnome_session_type"] == "unknown-needs-root"
assert d["disabled_display_managers"]["state"] == "unknown-needs-root"
assert d["disabled_display_managers"]["invalid_unit"] is None
assert d["autologin"]["state"] == "unknown-needs-root"
assert any("cannot read" in n for n in d["autologin"]["notes"])
PY
  then
    js_report+=" [unreadable handling: rc=$priv_js_rc err=$(cat "$js_dir/priv.err") out=$priv_js_out]"
  fi

  mkdir -p "$js_dir/priv_gnome_only" "$js_dir/priv_dropin_dir"
  printf '%s\n' '#%PAM-1.0' 'session include system-local-login' >"$js_dir/readable_login_noblock"
  printf '%s\n' \
    '#%PAM-1.0' \
    '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' \
    'session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1' \
    'session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser' \
    "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$js_dir/priv_gnome_only/gnome-session-type.conf" \
    'session    include      system-local-login' >"$js_dir/readable_login_block"
  printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$js_dir/priv_gnome_only/gnome-session-type.conf"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice --noclear %%I %s\n' "\$TERM" >"$js_dir/priv_dropin_dir/lightxdm-autologin.conf"
  chmod 000 "$js_dir/priv_gnome_only" "$js_dir/priv_dropin_dir/lightxdm-autologin.conf"
  set +e
  priv_gnome_js_out="$(
    env \
      HOME="$js_dir/home_empty" XDG_STATE_HOME="$js_dir/home_empty/.local/state" PATH="$js_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$js_dir/readable_login_noblock" PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
      GNOME_SESSION_TYPE_DEST="$js_dir/priv_gnome_only/gnome-session-type.conf" DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$js_dir/priv_dropin_dir" bash "$REPO_ROOT/install.sh" --status --json 2>"$js_dir/priv_gnome.err"
  )"
  priv_gnome_js_rc=$?
  priv_gnome_block_js_out="$(
    env \
      HOME="$js_dir/home_empty" USER=testuser XDG_STATE_HOME="$js_dir/home_empty/.local/state" PATH="$js_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$js_dir/readable_login_block" PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
      GNOME_SESSION_TYPE_DEST="$js_dir/priv_gnome_only/gnome-session-type.conf" DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$js_dir/priv_dropin_dir" bash "$REPO_ROOT/install.sh" --status --json 2>"$js_dir/priv_gnome_block.err"
  )"
  priv_gnome_block_js_rc=$?
  set -e
  chmod 755 "$js_dir/priv_gnome_only"
  chmod 644 "$js_dir/priv_dropin_dir/lightxdm-autologin.conf"
  if [[ $priv_gnome_js_rc -ne 0 || -s "$js_dir/priv_gnome.err" ]] ||
    ! JSON_OUT="$priv_gnome_js_out" python3 - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["pam"]["gnome_session_type"] == "unknown-needs-root"
assert d["autologin"]["state"] == "unknown-needs-root"
PY
  then
    js_report+=" [unreadable gnome-dir/dropin: rc=$priv_gnome_js_rc err=$(cat "$js_dir/priv_gnome.err") out=$priv_gnome_js_out]"
  fi
  if [[ $priv_gnome_block_js_rc -ne 0 || -s "$js_dir/priv_gnome_block.err" ]] ||
    ! JSON_OUT="$priv_gnome_block_js_out" python3 - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["pam"]["gnome_session_type"] == "block-present-needs-root"
assert d["autologin"]["state"] == "unknown-needs-root"
PY
  then
    js_report+=" [block-present-needs-root: rc=$priv_gnome_block_js_rc err=$(cat "$js_dir/priv_gnome_block.err") out=$priv_gnome_block_js_out]"
  fi

  mkdir -p "$js_dir/priv_foreign_dropin_dir"
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice --noclear %%I %s\n' "\$TERM" >"$js_dir/priv_foreign_dropin_dir/99-custom.conf"
  chmod 000 "$js_dir/priv_foreign_dropin_dir/99-custom.conf"
  set +e
  priv_foreign_js_out="$(
    env \
      HOME="$js_dir/home_empty" XDG_STATE_HOME="$js_dir/home_empty/.local/state" PATH="$js_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$js_dir/readable_login_noblock" PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
      GNOME_SESSION_TYPE_DEST="$js_dir/empty_etc/gnome-session-type.conf" DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$js_dir/priv_foreign_dropin_dir/" bash "$REPO_ROOT/install.sh" --status --json 2>"$js_dir/priv_foreign.err"
  )"
  priv_foreign_js_rc=$?
  printf '[Service]\nExecStart=-/usr/bin/agetty --autologin alice --noclear %%I %s\n' "\$TERM" >"$js_dir/priv_foreign_dropin_dir/lightxdm-autologin.conf"
  priv_foreign_enabled_js_out="$(
    env \
      HOME="$js_dir/home_empty" XDG_STATE_HOME="$js_dir/home_empty/.local/state" PATH="$js_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$js_dir/readable_login_noblock" PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
      GNOME_SESSION_TYPE_DEST="$js_dir/empty_etc/gnome-session-type.conf" DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$js_dir/priv_foreign_dropin_dir" bash "$REPO_ROOT/install.sh" --status --json 2>"$js_dir/priv_foreign_enabled.err"
  )"
  priv_foreign_enabled_js_rc=$?
  set -e
  chmod 644 "$js_dir/priv_foreign_dropin_dir/99-custom.conf"
  if [[ $priv_foreign_js_rc -ne 0 || -s "$js_dir/priv_foreign.err" ]] ||
    ! JSON_OUT="$priv_foreign_js_out" python3 - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["autologin"]["state"] == "unknown-needs-root"
assert any("cannot read " in n and "99-custom.conf" in n for n in d["autologin"]["notes"])
PY
  then
    js_report+=" [unreadable foreign dropin: rc=$priv_foreign_js_rc err=$(cat "$js_dir/priv_foreign.err") out=$priv_foreign_js_out]"
  fi
  if [[ $priv_foreign_enabled_js_rc -ne 0 || -s "$js_dir/priv_foreign_enabled.err" ]] ||
    ! JSON_OUT="$priv_foreign_enabled_js_out" python3 - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["autologin"]["state"] == "enabled"
assert d["autologin"]["user"] == "alice"
assert any("cannot read " in n and "99-custom.conf" in n for n in d["autologin"]["notes"])
PY
  then
    js_report+=" [readable-enabled+unreadable-foreign: rc=$priv_foreign_enabled_js_rc err=$(cat "$js_dir/priv_foreign_enabled.err") out=$priv_foreign_enabled_js_out]"
  fi
fi

# 4b) shell_hook JSON reporting across bash, zsh, fish, outside-HOME, symlink, unsearchable parent, and unsupported login shells.
mkdir -p "$js_dir/shell_bin" \
  "$js_dir/sh_bash_home" \
  "$js_dir/sh_zsh_home/.cfg/zsh" \
  "$js_dir/sh_zsh_default" \
  "$js_dir/sh_fish_sym/.xdg/fish" \
  "$js_dir/sh_fish_priv/.xdg/fish" \
  "$js_dir/outside_zsh" "$js_dir/outside_fish"
: >"$js_dir/shell_sudo.log"
cp "$js_dir/bin/systemctl" "$js_dir/shell_bin/systemctl"
cat >"$js_dir/shell_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$JS_SHELL_SUDO_LOG"
exit 1
EOF
cat >"$js_dir/shell_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && "${2:-}" == "jsuser" && -n "${JS_LOGIN_SHELL:-}" ]]; then
  printf 'jsuser:x:1000:1000::%s:%s\n' "${HOME:-/tmp}" "$JS_LOGIN_SHELL"
  exit 0
fi
exit 2
EOF
chmod +x "$js_dir/shell_bin/systemctl" "$js_dir/shell_bin/sudo" "$js_dir/shell_bin/getent"
cat >"$js_dir/sh_bash_home/.bash_profile" <<'EOF'
[[ -z $DISPLAY && $XDG_VTNR -eq 1 ]] && exec startx
EOF
cat >"$js_dir/sh_zsh_home/.cfg/zsh/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
[[ -z "${DISPLAY:-}" && "${XDG_VTNR:-}" -eq 1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
printf '# empty profile\n' >"$js_dir/sh_zsh_default/.zprofile"
ln -s /tmp/nonexistent-fish-hook "$js_dir/sh_fish_sym/.xdg/fish/config.fish"

run_js_shell() {
  local sh_home="$1" sh_user="$2" sh_bin="$3" sh_zdotdir="$4" sh_xdg_cfg="$5" err_file="$6"
  env -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR \
    ${sh_zdotdir:+ZDOTDIR="$sh_zdotdir"} \
    ${sh_xdg_cfg:+XDG_CONFIG_HOME="$sh_xdg_cfg"} \
    HOME="$sh_home" \
    USER="$sh_user" \
    JS_LOGIN_SHELL="$sh_bin" \
    JS_SHELL_SUDO_LOG="$js_dir/shell_sudo.log" \
    XDG_STATE_HOME="$sh_home/.local/state" \
    PATH="$js_dir/shell_bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$js_dir/readable_login_noblock" \
    PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$js_dir/empty_etc/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$js_dir/empty_etc/gnome-session-type.conf" \
    DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$js_dir/empty_getty" \
    bash "$REPO_ROOT/install.sh" --status --json 2>"$err_file"
}

check_js_shell() {
  local label="$1" rc="$2" out="$3" err_file="$4" exp_login="$5" exp_kind="$6" exp_path="$7" exp_disp="$8" exp_state="$9"
  if [[ $rc -ne 0 || -s "$err_file" || -s "$js_dir/shell_sudo.log" ]] ||
    ! JSON_OUT="$out" EXP_LOGIN="$exp_login" EXP_KIND="$exp_kind" EXP_PATH="$exp_path" EXP_DISP="$exp_disp" EXP_STATE="$exp_state" python3 - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
sh = d["shell_hook"]
exp_login = os.environ["EXP_LOGIN"] or None
exp_path = os.environ["EXP_PATH"] or None
raw_disp = os.environ["EXP_DISP"]
exp_disp = None if not raw_disp else (raw_disp if raw_disp.startswith("$") else "~/" + raw_disp)
assert sh == {
    "login_shell": exp_login,
    "kind": os.environ["EXP_KIND"],
    "path": exp_path,
    "display_path": exp_disp,
    "state": os.environ["EXP_STATE"],
}, sh
PY
  then
    js_report+=" [shell_hook $label: rc=$rc err=$(cat "$err_file") out=$out]"
  fi
}

set +e
js_sh_out="$(run_js_shell "$js_dir/sh_bash_home" jsuser /usr/bin/bash "" "" "$js_dir/sh_bash.err")"
check_js_shell "bash-configured" $? "$js_sh_out" "$js_dir/sh_bash.err" \
  "/usr/bin/bash" "bash" "$js_dir/sh_bash_home/.bash_profile" ".bash_profile" "configured"

while IFS='|' read -r js_trigger_state js_profile_line; do
  printf '%s\n' "$js_profile_line" >"$js_dir/sh_bash_home/.bash_profile"
  js_sh_out="$(run_js_shell "$js_dir/sh_bash_home" jsuser /usr/bin/bash "" "" "$js_dir/sh_bash.err")"
  check_js_shell "bash-$js_profile_line" $? "$js_sh_out" "$js_dir/sh_bash.err" \
    "/usr/bin/bash" "bash" "$js_dir/sh_bash_home/.bash_profile" ".bash_profile" "$js_trigger_state"
done <<'EOF'
configured|if test -t 0; then exec "$HOME/.wayland-session"; fi
configured|while test -t 0; do A=1 B=two xinit; done
configured|test -n "$DISPLAY" || exec startx
configured|type startx >/dev/null 2>&1 && exec startx
configured|which startx >/dev/null && exec startx
configured|hash startx 2>/dev/null && exec startx
missing-trigger|printf '%s\n' 'then exec startx; do xinit' # && ~/.wayland-session
missing-trigger|/usr/bin/printf '%s\n' startx
missing-trigger|command echo 'run xinit from TTY1'
missing-trigger|command -v startx || echo try xinit
missing-trigger|startxfce4
missing-trigger|alias sx=startx
missing-trigger|eval "$(ssh-agent -s)"
missing-trigger|"$HOME/bin/setup-monitors" &
ambiguous|eval "exec startx"
ambiguous|eval "$launcher"; exec startx
ambiguous|/bin/sh -c 'exec xinit'
ambiguous|command=$(echo ready; startx)
ambiguous|case "$TERM" in startx ) echo ready ;; esac
EOF

# Lines that name no launcher start no desktop, whatever they evaluate; a complete shipped copy beside them still does.
for js_own_lines in $'missing-trigger|  # startx runs from the menu\neval "$(ssh-agent -s)"' \
  $'configured|eval "$(ssh-agent -s)"\n"$HOME/bin/setup-monitors" &\n'"$(<"$REPO_ROOT/dotfiles/.bash_profile")" \
  $'ambiguous|sx() {\n  startx\n}' $'ambiguous|eval "exec startx"' \
  $'configured|eval "exec startx"\n'"$(<"$REPO_ROOT/dotfiles/.bash_profile")"; do
  printf '%s\n' "${js_own_lines#*|}" >"$js_dir/sh_bash_home/.bash_profile"
  js_sh_out="$(run_js_shell "$js_dir/sh_bash_home" jsuser /usr/bin/bash "" "" "$js_dir/sh_bash.err")"
  check_js_shell "bash-own-lines-${js_own_lines:0:60}" $? "$js_sh_out" "$js_dir/sh_bash.err" \
    "/usr/bin/bash" "bash" "$js_dir/sh_bash_home/.bash_profile" ".bash_profile" "${js_own_lines%%|*}"
done

# The start blocks of v1.1.0 and v1.6.2, like the current one, still start the desktop with the user's own lines around them,
# whatever they name, but not with a changed line inside, behind a return, or from within a function or here-document.
write_v110_bash_profile "$js_dir/v110_profile"
js_v110="$(<"$js_dir/v110_profile")"
js_current="$(<"$REPO_ROOT/dotfiles/.bash_profile")"
# The block of v1.2.0 to v1.6.2 is this version's without the wait for a graphics device. Its pinned hash proves this copy, so
# whoever changes the block again takes that change out here as well.
v162_block() {
  sed '/# The graphics driver can load later/,/^$/d' <<<"$1"
}
js_v162="$(v162_block "$js_current")"
# shellcheck disable=SC2016  # the login file holds a literal $HOME
js_own_path='export PATH="$HOME/go/bin:$HOME/.local/bin:$PATH"'
js_named=$'alias sx=startx\nexport EDITOR=vim # not for startx\ncommand -v startx >/dev/null\nll() {\nstartx\n  return\n}\n'
for js_own_lines in $'v110-line-before|configured|export EDITOR=vim\n'"$js_v110" \
  "v110-line-after|configured|$js_v110"$'\nexport EDITOR=vim' \
  "v110-path|configured|${js_v110/export PATH=*:\$PATH\"/"$js_own_path"}" \
  "current-path|configured|${js_current/export PATH=*:\$PATH\}\"/"$js_own_path"}" \
  $'v110-case|configured|case $TERM in\n  linux) export EDITOR=vim ;;\nesac\n'"$js_v110" \
  $'current-extglob|configured|shopt -s extglob\ncase $TERM in\n  @(linux|xterm)) export EDITOR=vim ;;\nesac\n'"$js_current" \
  $'current-extglob-unset|ambiguous|case $TERM in\n  @(linux|xterm)) export EDITOR=vim ;;\nesac\n'"$js_current" \
  $'current-function|configured|editor() {\n  export EDITOR=vim\n}\n'"$js_current" \
  $'current-here-document|configured|cat <<EOF\nEDITOR=vim\nEOF\n'"$js_current" \
  $'v162-line-before|configured|export EDITOR=vim\n'"$js_v162" "v162-named|configured|$js_named$js_v162"$'\n'"$js_named" \
  "v162-changed|ambiguous|${js_v162/exec systemd-cat -t lightxdm/exec systemd-cat -t mine}" \
  $'v162-in-function|ambiguous|editor() {\nexport EDITOR=vim\n'"$js_v162"$'\n}' \
  "v110-named|configured|$js_named$js_v110" "current-named|configured|$js_named$js_current"$'\n'"$js_named" \
  "current-named-return|ambiguous|$js_named"$'return 0\n'"$js_current" \
  "current-named-in-function|ambiguous|$js_named"$'editor() {\n'"$js_current"$'\n}' \
  $'current-in-function|ambiguous|editor() {\nexport EDITOR=vim\n'"$js_current"$'\n}' \
  $'v110-in-here-document|ambiguous|cat <<\'EOT\'\nEDITOR=vim\n'"$js_v110"$'\nEOT' \
  "v110-changed|ambiguous|${js_v110/exec systemd-cat -t lightxdm/exec systemd-cat -t mine}" \
  "current-changed|ambiguous|${js_current/exec systemd-cat -t lightxdm/exec systemd-cat -t mine}"; do
  IFS='|' read -r js_label js_trigger_state _ <<<"$js_own_lines"
  [[ "$js_own_lines" == *@(EDITOR=vim|go/bin|"-t mine")* ]] || js_report+=" [bash-$js_label: the file was not edited]"
  for js_own_start in "" $'\neval "exec startx"'; do
    printf '%s\n' "${js_own_lines#*|*|}$js_own_start" >"$js_dir/sh_bash_home/.bash_profile"
    js_sh_out="$(run_js_shell "$js_dir/sh_bash_home" jsuser /usr/bin/bash "" "" "$js_dir/sh_bash.err")"
    check_js_shell "bash-$js_label$js_own_start" $? "$js_sh_out" "$js_dir/sh_bash.err" \
      "/usr/bin/bash" "bash" "$js_dir/sh_bash_home/.bash_profile" ".bash_profile" "$js_trigger_state"
  done
done

# The same for zsh and fish: the start block that the guides of v1.0.0 to v1.1.0 showed, and the --shell-snippet of v1.6.2 and
# of this version.
cat >"$js_dir/v110.zsh" <<'EOF'
if [[ -o interactive && -z $DISPLAY && -z $WAYLAND_DISPLAY && $(tty) == /dev/tty1 && ! -e ~/.config/lightxdm/no-autostart ]]; then
  export PATH="$HOME/.local/bin:$PATH"
  if [[ -f ~/.wayland-session && -x ~/.wayland-session ]]; then
    exec ~/.wayland-session
  elif command -v startx >/dev/null 2>&1; then
    exec startx
  fi
fi
EOF
cat >"$js_dir/v110.fish" <<'EOF'
if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and not test -e ~/.config/lightxdm/no-autostart
  set -gx PATH $HOME/.local/bin $PATH
  if test -f ~/.wayland-session; and test -x ~/.wayland-session
    exec ~/.wayland-session
  else if command -q startx
    exec startx
  end
end
EOF
js_zsh_function=$'ll() {\n  ls -l\n}\n'
js_fish_function=$'function ll\n  ls -l\nend\n'
# shellcheck disable=SC2016  # The profiles hold literal shell text.
js_zsh_own=$'eval "$(ssh-agent -s)"\n'"$js_zsh_function"$'case $TERM in\n  linux) export EDITOR=vim ;;\nesac\n'
js_fish_named=$'abbr -a sx startx\nalias sy startx\nset -gx EDITOR vim # not for startx\ncommand -q startx\nfunction ll\nstartx\n  return\nend\n'
js_fish_own=$'eval (ssh-agent -c)\n'"$js_fish_function"$'switch $TERM\n  case linux\n    set -gx EDITOR vim\nend\n'
for js_shell in zsh fish; do
  if ! command -v "$js_shell" >/dev/null 2>&1; then
    skip "install.sh --status --json $js_shell start block beside the user's own lines ($js_shell missing)"
    continue
  fi
  js_old="$(<"$js_dir/v110.$js_shell")"
  js_new="$(bash "$REPO_ROOT/install.sh" --shell-snippet "$js_shell")"
  js_v162="$(v162_block "$js_new")"
  if [[ "$js_shell" == zsh ]]; then
    js_rel=.zprofile
    js_rows=("now-function|custom|$js_zsh_function$js_new" "now-own-lines|custom|$js_zsh_own$js_new"
      "v110|custom|$js_old" "v110-own-lines|custom|$js_zsh_own$js_old"$'\n'"$js_zsh_own"
      $'v110-agent|custom|eval "$(ssh-agent -s)"\n'"$js_old" "v110-function|custom|$js_zsh_function$js_old"
      "v110-named|custom|$js_named$js_old" "now-named|custom|$js_named$js_new"$'\n'"$js_named" "named-alone|ambiguous|$js_named"
      "named-return|ambiguous|$js_named"$'[[ -o interactive ]] && return\n'"$js_new" $'startx-function|ambiguous|startx() {\n  :\n}\n'"$js_new"
      "v162|custom|$js_v162" "v162-own-lines|custom|$js_zsh_own$js_v162"$'\n'"$js_zsh_own"
      "v162-changed|ambiguous|$js_zsh_function${js_v162/-t lightxdm/-t mine}"
      "v110-changed|ambiguous|$js_zsh_function${js_old/exec startx/exec  startx}"
      'own-chain|ambiguous|[[ -o login ]]; and exec startx'
      "v110-operator|ambiguous|$js_zsh_function"$'true && \n'"$js_old" "v110-continued|missing-trigger|$js_zsh_function"$'export A=1 \\\n'"$js_old")
    for js_block in "$js_old" "$js_new"; do
      js_rows+=($'here-document|ambiguous|cat <<\'EOT\' >/dev/null\n'"$js_block"$'\nEOT' $'uncalled-function|ambiguous|f() {\n'"$js_block"$'\n}'
        $'function-name|ambiguous|function f\n'"$js_block")
    done
  else
    js_rel=.config/fish/config.fish
    js_rows=("now-function|custom|$js_fish_function$js_new" "now-own-lines|custom|$js_fish_own$js_new"
      "v110|custom|$js_old" "v110-own-lines|custom|$js_fish_own$js_old"$'\n'"$js_fish_own"
      $'v110-agent|custom|eval (ssh-agent -c)\n'"$js_old" "v110-function|custom|$js_fish_function$js_old"
      "v110-named|custom|$js_fish_named$js_old" "now-named|custom|$js_fish_named$js_new"$'\n'"$js_fish_named"
      "named-alone|ambiguous|$js_fish_named" "named-exec|ambiguous|$js_fish_named"$'if status is-interactive\n  exec bash\nend\n'"$js_new"
      "v162|custom|$js_v162" "v162-own-lines|custom|$js_fish_own$js_v162"$'\n'"$js_fish_own"
      "v162-changed|ambiguous|${js_v162/-t lightxdm/-t mine}"
      $'own-chain|custom|test (tty) = /dev/tty1; and test -z "$DISPLAY"\nand exec startx' "own-or|custom|test -n \"\$DISPLAY\"; or exec startx"
      'own-asks|custom|type -q startx; and command -sq startx; and exec startx'
      "v110-changed|ambiguous|${js_old/exec startx/exec  startx}")
    # A syntax error anywhere in the file keeps fish from running any of it.
    for js_block in "$js_old" "$js_new"; do
      js_rows+=($'uncalled-function|ambiguous|function f\n'"$js_block"$'\nend' "syntax-error|ambiguous|$js_block"$'\nend')
    done
  fi
  mkdir -p "$js_dir/sh_own_home/.config/fish"
  for js_own_lines in "${js_rows[@]}"; do
    IFS='|' read -r js_label js_trigger_state _ <<<"$js_own_lines"
    printf '%s\n' "${js_own_lines#*|*|}" >"$js_dir/sh_own_home/$js_rel"
    js_sh_out="$(run_js_shell "$js_dir/sh_own_home" jsuser "/usr/bin/$js_shell" "" "" "$js_dir/sh_own.err")"
    check_js_shell "$js_shell-$js_label" $? "$js_sh_out" "$js_dir/sh_own.err" \
      "/usr/bin/$js_shell" "$js_shell" "$js_dir/sh_own_home/$js_rel" "$js_rel" "$js_trigger_state"
  done
done

# A shell reads its login file through a link, so a start block behind one, or in a linked folder, is one of the user's own.
# What starts nothing or cannot be followed there keeps the state of a link.
bash "$REPO_ROOT/install.sh" --shell-snippet zsh >"$js_dir/link.zsh"
bash "$REPO_ROOT/install.sh" --shell-snippet fish >"$js_dir/link.fish"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$js_dir/link.bash"
for js_link_row in "zsh|.zprofile|.zprofile|symlink" "zsh|zdot|zdot/.zprofile|refused-symlink-dir" \
  "fish|.config/fish/config.fish|.config/fish/config.fish|symlink" "fish|.config/fish|.config/fish/config.fish|refused-symlink-dir" \
  "bash|.bash_profile|.bash_profile|symlink"; do
  IFS='|' read -r js_shell js_linked js_rel js_link_state <<<"$js_link_row"
  js_link_home="$js_dir/sh_link_$js_shell-$js_link_state"
  mkdir -p "$js_link_home/dots"
  js_link_target="$js_link_home/dots"
  [[ "$js_linked" != "$js_rel" ]] || js_link_target+="/${js_rel##*/}"
  mkdir -p "$(dirname "$js_link_home/$js_linked")"
  ln -s "$js_link_target" "$js_link_home/$js_linked"
  js_zdotdir=""
  [[ "$js_linked" != zdot ]] || js_zdotdir="$js_link_home/zdot"
  for js_label in missing start nothing ambiguous; do
    js_trigger_state="$js_link_state"
    case "$js_label" in
      missing) ;;
      start)
        cp -- "$js_dir/link.$js_shell" "$js_link_home/dots/${js_rel##*/}"
        js_trigger_state=custom
        ;;
      nothing) printf 'echo hello\n' >"$js_link_home/dots/${js_rel##*/}" ;;
      ambiguous) printf 'eval "exec startx"\n' >"$js_link_home/dots/${js_rel##*/}" ;;
    esac
    js_sh_out="$(run_js_shell "$js_link_home" jsuser "/usr/bin/$js_shell" "$js_zdotdir" "" "$js_dir/sh_link.err")"
    check_js_shell "linked $js_link_row $js_label" $? "$js_sh_out" "$js_dir/sh_link.err" \
      "/usr/bin/$js_shell" "$js_shell" "$js_link_home/$js_rel" "$js_rel" "$js_trigger_state"
  done
done

mkdir -p "$js_dir/sh_fish_conda/.config/fish"
cat >"$js_dir/sh_fish_conda/.config/fish/config.fish" <<'EOF'
# >>> conda initialize >>>
# !! Contents within this block are managed by 'conda init' !!
if test -f /opt/miniconda3/bin/conda
    eval /opt/miniconda3/bin/conda "shell.fish" "hook" $argv | source
end
# <<< conda initialize <<<
EOF
js_sh_out="$(run_js_shell "$js_dir/sh_fish_conda" jsuser /usr/bin/fish "" "" "$js_dir/sh_fish_conda.err")"
check_js_shell "fish-conda" $? "$js_sh_out" "$js_dir/sh_fish_conda.err" \
  "/usr/bin/fish" "fish" "$js_dir/sh_fish_conda/.config/fish/config.fish" ".config/fish/config.fish" "missing-trigger"

js_sh_out="$(run_js_shell "$js_dir/sh_zsh_default" jsuser /usr/bin/zsh "" "" "$js_dir/sh_zsh_def.err")"
check_js_shell "zsh-missing-trigger" $? "$js_sh_out" "$js_dir/sh_zsh_def.err" \
  "/usr/bin/zsh" "zsh" "$js_dir/sh_zsh_default/.zprofile" ".zprofile" "missing-trigger"

js_sh_out="$(run_js_shell "$js_dir/sh_zsh_home" jsuser /usr/bin/zsh "$js_dir/sh_zsh_home/.cfg/zsh" "" "$js_dir/sh_zsh_man.err")"
check_js_shell "zsh-zdotdir-managed" $? "$js_sh_out" "$js_dir/sh_zsh_man.err" \
  "/usr/bin/zsh" "zsh" "$js_dir/sh_zsh_home/.cfg/zsh/.zprofile" ".cfg/zsh/.zprofile" "managed"

printf '# >>> lightXDM TTY1 auto-start >>>\n' >"$js_dir/sh_zsh_home/.cfg/zsh/.zprofile"
js_sh_out="$(run_js_shell "$js_dir/sh_zsh_home" jsuser /usr/bin/zsh "$js_dir/sh_zsh_home/.cfg/zsh" "" "$js_dir/sh_zsh_mal.err")"
check_js_shell "zsh-zdotdir-malformed" $? "$js_sh_out" "$js_dir/sh_zsh_mal.err" \
  "/usr/bin/zsh" "zsh" "$js_dir/sh_zsh_home/.cfg/zsh/.zprofile" ".cfg/zsh/.zprofile" "malformed"

printf 'exec startx\n' >"$js_dir/sh_zsh_home/.cfg/zsh/.zprofile"
js_sh_out="$(run_js_shell "$js_dir/sh_zsh_home" jsuser /usr/bin/zsh "$js_dir/sh_zsh_home/.cfg/zsh" "" "$js_dir/sh_zsh_cust.err")"
check_js_shell "zsh-zdotdir-custom" $? "$js_sh_out" "$js_dir/sh_zsh_cust.err" \
  "/usr/bin/zsh" "zsh" "$js_dir/sh_zsh_home/.cfg/zsh/.zprofile" ".cfg/zsh/.zprofile" "custom"

js_sh_out="$(run_js_shell "$js_dir/sh_zsh_home" jsuser /usr/bin/zsh "$js_dir/outside_zsh" "" "$js_dir/sh_zsh_out.err")"
check_js_shell "zsh-outside-home" $? "$js_sh_out" "$js_dir/sh_zsh_out.err" \
  "/usr/bin/zsh" "zsh" "" "\$ZDOTDIR/.zprofile" "outside-home"

js_sh_out="$(run_js_shell "$js_dir/sh_fish_sym" jsuser /usr/bin/fish "" "$js_dir/sh_fish_sym/.xdg" "$js_dir/sh_fish_sym.err")"
check_js_shell "fish-symlink" $? "$js_sh_out" "$js_dir/sh_fish_sym.err" \
  "/usr/bin/fish" "fish" "$js_dir/sh_fish_sym/.xdg/fish/config.fish" ".xdg/fish/config.fish" "symlink"

js_sh_out="$(run_js_shell "$js_dir/sh_fish_sym" jsuser /usr/bin/fish "" "$js_dir/outside_fish" "$js_dir/sh_fish_out.err")"
check_js_shell "fish-outside-home" $? "$js_sh_out" "$js_dir/sh_fish_out.err" \
  "/usr/bin/fish" "fish" "" "\$XDG_CONFIG_HOME/fish/config.fish" "outside-home"

if [[ $EUID -ne 0 ]]; then
  chmod 000 "$js_dir/sh_fish_priv/.xdg/fish"
  js_sh_out="$(run_js_shell "$js_dir/sh_fish_priv" jsuser /usr/bin/fish "" "$js_dir/sh_fish_priv/.xdg" "$js_dir/sh_fish_priv.err")"
  js_sh_rc=$?
  chmod 755 "$js_dir/sh_fish_priv/.xdg/fish"
  check_js_shell "fish-unsearchable" "$js_sh_rc" "$js_sh_out" "$js_dir/sh_fish_priv.err" \
    "/usr/bin/fish" "fish" "$js_dir/sh_fish_priv/.xdg/fish/config.fish" ".xdg/fish/config.fish" "unsearchable"
fi

js_sh_out="$(run_js_shell "$js_dir/home_empty" jsuser /bin/sh "" "" "$js_dir/sh_unsup.err")"
check_js_shell "unsupported-sh" $? "$js_sh_out" "$js_dir/sh_unsup.err" \
  "/bin/sh" "unsupported" "" "" "unsupported"

js_sh_out="$(run_js_shell "$js_dir/home_empty" unknownjsuser "" "" "" "$js_dir/sh_unk.err")"
check_js_shell "unknown" $? "$js_sh_out" "$js_dir/sh_unk.err" \
  "" "unknown" "" "" "unknown"
set -e

# 5) Invalid --json combinations exit 1 before side effects
for bad_js_args in "--json" "--json --de i3" "--recover --json" "--status --json --de i3" "--status --json --list-sessions" "--list-sessions --json --de i3" "--check-keyring gnome --json --de i3" "--verify-session --json --de i3"; do
  read -r -a bad_js_argv <<<"$bad_js_args"
  : >"$STUB_LOG"
  set +e
  bad_js_out="$(HOME="$js_dir/home_empty" bash "$REPO_ROOT/install.sh" "${bad_js_argv[@]}" 2>&1)"
  bad_js_rc=$?
  set -e
  if [[ $bad_js_rc -ne 1 || -s "$STUB_LOG" ]] ||
    [[ "$bad_js_out" != *"--json requires --status, --preflight, --doctor, --list-sessions, --check-keyring, or --verify-session."* && "$bad_js_out" != *"--status cannot be combined with any other option."* && "$bad_js_out" != *"--list-sessions cannot be combined with any other option (except --json)."* && "$bad_js_out" != *"--check-keyring cannot be combined with any other option."* && "$bad_js_out" != *"--verify-session cannot be combined with any other option."* ]]; then
    js_report+=" [bad combo '$bad_js_args': rc=$bad_js_rc out=$bad_js_out]"
  fi
done

if [[ -z "$js_report" ]]; then
  pass "install.sh --status --json emits valid structured JSON without sudo or side effects"
else
  fail "install.sh --status --json:$js_report"
fi

# --- install.sh --status [--json] includes safe $XDG_RUNTIME_DIR/lightxdm-startx-attempts ---
rt_st_dir="$TMP_DIR/status_runtime_attempts"
rt_st_home="$rt_st_dir/home"
rt_st_valid="$rt_st_dir/runtime_700"
rt_st_badmode="$rt_st_dir/runtime_badmode"
rt_st_sym_parent_real="$rt_st_dir/parent_real"
rt_st_sym_parent="$rt_st_dir/parent_link"
rt_st_sym_rt="$rt_st_dir/runtime_link"
rt_st_sym_target_dir="$rt_st_dir/runtime_sym_target"
rt_st_dangling_dir="$rt_st_dir/runtime_dangling"
rt_st_dir_target="$rt_st_dir/runtime_dir_target"
rt_st_report=""
mkdir -p "$rt_st_home/.local/state/lightxdm" "$rt_st_sym_parent_real" "$rt_st_dir/target_store"
mkdir -m 700 "$rt_st_valid" "$rt_st_badmode" "$rt_st_sym_parent_real/runtime" \
  "$rt_st_sym_target_dir" "$rt_st_dangling_dir" "$rt_st_dir_target"
ln -s "$rt_st_sym_parent_real" "$rt_st_sym_parent"
ln -s "$rt_st_valid" "$rt_st_sym_rt"
printf -v rt_st_now '%(%s)T' -1
printf '%s\n%s\n%s\n' "$((rt_st_now - 600))" "$((rt_st_now - 5))" "$rt_st_now" >"$rt_st_valid/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_st_now - 3))" "$rt_st_now" >"$rt_st_badmode/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_st_now - 3))" "$rt_st_now" >"$rt_st_sym_parent_real/runtime/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_st_now - 3))" "$rt_st_now" >"$rt_st_dir/target_store/attempts"
ln -s "$rt_st_dir/target_store/attempts" "$rt_st_sym_target_dir/lightxdm-startx-attempts"
ln -s "$rt_st_dir/missing_attempts" "$rt_st_dangling_dir/lightxdm-startx-attempts"
mkdir -p "$rt_st_dir_target/lightxdm-startx-attempts"

run_rt_status() {
  local rt_val="$1"
  shift
  env -u XDG_STATE_HOME -u XDG_RUNTIME_DIR \
    USER="${USER:-tester}" \
    HOME="$rt_st_home" \
    XDG_RUNTIME_DIR="$rt_val" \
    PATH="$js_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$js_dir/empty_etc/login" \
    PAM_KEYRING_STATE="$js_dir/empty_etc/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$js_dir/empty_etc/gnome-session-type.conf" \
    DM_STATE_FILE="$js_dir/empty_etc/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$js_dir/empty_getty" \
    bash "$REPO_ROOT/install.sh" "$@"
}

check_rt_status() {
  local label="$1" rt_val="$2" want_count="$3"
  local txt_out txt_rc=0 js_out js_rc=0
  set +e
  txt_out="$(run_rt_status "$rt_val" --status 2>"$rt_st_dir/txt.err")"
  txt_rc=$?
  js_out="$(run_rt_status "$rt_val" --status --json 2>"$rt_st_dir/js.err")"
  js_rc=$?
  set -e
  if [[ $txt_rc -ne 0 || $js_rc -ne 0 || -s "$rt_st_dir/txt.err" || -s "$rt_st_dir/js.err" ]]; then
    rt_st_report+=" [$label rc=$txt_rc/$js_rc txt_err=$(cat "$rt_st_dir/txt.err") js_err=$(cat "$rt_st_dir/js.err")]"
    return
  fi
  if [[ "$want_count" -gt 0 ]]; then
    if [[ "$txt_out" != *"Recent TTY1 launch attempts (30s): $want_count"* ]]; then
      rt_st_report+=" [$label text missing count=$want_count out=$txt_out]"
    fi
  elif [[ "$txt_out" == *"Recent TTY1 launch attempts (30s):"* ]]; then
    rt_st_report+=" [$label text unexpected attempts line out=$txt_out]"
  fi
  if ! JSON_OUT="$js_out" WANT="$want_count" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["recent_launch_attempts_30s"] == int(os.environ["WANT"]), d["tty1"]
PY
  then
    rt_st_report+=" [$label json count!=$want_count out=$js_out]"
  fi
}

# 1) Runtime-only timestamps in valid mode-700 XDG_RUNTIME_DIR
check_rt_status "runtime-only" "$rt_st_valid" 2

# 2) Combined persistent + runtime timestamps (also with trailing slash on XDG_RUNTIME_DIR)
printf '%s\n%s\n' "$((rt_st_now - 120))" "$((rt_st_now - 2))" >"$rt_st_home/.local/state/lightxdm/startx-attempts"
check_rt_status "combined-trailing-slash" "$rt_st_valid/" 3
rm -f "$rt_st_home/.local/state/lightxdm/startx-attempts"

# 3) Unsafe runtime directories and targets are ignored with count 0 and no error
printf -v rt_st_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_st_now - 3))" "$rt_st_now" >"$rt_st_badmode/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_st_now - 3))" "$rt_st_now" >"$rt_st_sym_parent_real/runtime/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_st_now - 3))" "$rt_st_now" >"$rt_st_dir/target_store/attempts"
for rt_st_mode in 755 777 750 1700; do
  chmod "$rt_st_mode" "$rt_st_badmode"
  check_rt_status "mode-$rt_st_mode" "$rt_st_badmode" 0
done
chmod 700 "$rt_st_badmode"
check_rt_status "symlink-dir" "$rt_st_sym_rt" 0
check_rt_status "symlink-dir-slash" "$rt_st_sym_rt/" 0
check_rt_status "symlink-ancestor" "$rt_st_sym_parent/runtime" 0
check_rt_status "symlink-target" "$rt_st_sym_target_dir" 0
check_rt_status "dangling-target" "$rt_st_dangling_dir" 0
check_rt_status "dir-target" "$rt_st_dir_target" 0
check_rt_status "relative-path" "relative_runtime_dir" 0
mkdir -m 700 "$rt_st_valid"$'\n'"extra"
printf -v rt_st_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_st_now - 3))" "$rt_st_now" >"$rt_st_valid"$'\n'"extra/lightxdm-startx-attempts"
check_rt_status "newline-path" "$rt_st_valid"$'\n'"extra" 0
if [[ $EUID -eq 0 ]]; then
  rt_st_other="$rt_st_dir/runtime_other_owner"
  mkdir -m 700 "$rt_st_other"
  printf '%s\n%s\n' "$((rt_st_now - 2))" "$rt_st_now" >"$rt_st_other/lightxdm-startx-attempts"
  chown 65534:65534 "$rt_st_other"
  check_rt_status "wrong-owner-root" "$rt_st_other" 0
else
  for rt_st_foreign in /root /tmp /usr; do
    if [[ -d "$rt_st_foreign" && ! -O "$rt_st_foreign" ]]; then
      check_rt_status "foreign-$rt_st_foreign" "$rt_st_foreign" 0
    fi
  done
fi

if [[ -z "$rt_st_report" ]]; then
  pass "install.sh --status [--json] counts recent attempts from safe mode-700 XDG_RUNTIME_DIR and ignores unsafe runtime dirs"
else
  fail "install.sh --status runtime attempts:$rt_st_report"
fi
