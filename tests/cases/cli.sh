#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Status, uninstall previews, session discovery, shell snippets, and preflight.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Non-GNOME configure_gnome_session_type handles dangling symlinks at GNOME_SESSION_TYPE_DEST in preview and apply paths.
gnome_sym_dir="$TMP_DIR/gnome_dangling_symlink"
rm -rf "$gnome_sym_dir"
mkdir -p "$gnome_sym_dir"
gnome_sym_login="$gnome_sym_dir/login"
gnome_sym_dest="$gnome_sym_dir/gnome-session-type.conf"
gnome_sym_report=""

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$gnome_sym_login"
ln -s "$gnome_sym_dir/missing-target" "$gnome_sym_dest"

set +e
gnome_sym_dry_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$gnome_sym_login" GNOME_SESSION_TYPE_DEST="$gnome_sym_dest" PATH="$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce testuser 1' _ "$REPO_ROOT" 2>&1
)"
gnome_sym_dry_rc=$?
set -e
if [[ $gnome_sym_dry_rc -ne 0 ||
  "$gnome_sym_dry_out" != *"  remove $gnome_sym_dest"* ||
  "$gnome_sym_dry_out" == *"no GNOME configuration to remove"* ||
  ! -L "$gnome_sym_dest" ]]; then
  gnome_sym_report+=" [preview no-block dangling symlink: rc=$gnome_sym_dry_rc, link=$(test -L "$gnome_sym_dest" && echo yes || echo no), out=$gnome_sym_dry_out]"
fi

# Apply path without PAM block (has_block == 0) removes the dangling symlink.
set +e
gnome_sym_noblock_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$gnome_sym_login" GNOME_SESSION_TYPE_DEST="$gnome_sym_dest" PATH="$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce testuser' _ "$REPO_ROOT" 2>&1
)"
gnome_sym_noblock_rc=$?
set -e
if [[ $gnome_sym_noblock_rc -ne 0 || -L "$gnome_sym_dest" || -e "$gnome_sym_dest" ]]; then
  gnome_sym_report+=" [apply no-block dangling symlink: rc=$gnome_sym_noblock_rc, out=$gnome_sym_noblock_out]"
fi

# Apply path with GNOME PAM block (has_block == 1) removes both the PAM block and a dangling symlink.
set +e
gnome_sym_setup_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$gnome_sym_login" GNOME_SESSION_TYPE_DEST="$gnome_sym_dest" PATH="$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome testuser' _ "$REPO_ROOT" 2>&1
)"
gnome_sym_setup_rc=$?
set -e
rm -f -- "$gnome_sym_dest"
ln -s "$gnome_sym_dir/missing-target" "$gnome_sym_dest"
set +e
gnome_sym_block_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$gnome_sym_login" GNOME_SESSION_TYPE_DEST="$gnome_sym_dest" PATH="$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce testuser' _ "$REPO_ROOT" 2>&1
)"
gnome_sym_block_rc=$?
set -e
if [[ $gnome_sym_setup_rc -ne 0 || $gnome_sym_block_rc -ne 0 || -L "$gnome_sym_dest" || -e "$gnome_sym_dest" ]] ||
  grep -Fq '# lightXDM: GNOME on TTY1 needs a wayland session type' "$gnome_sym_login"; then
  gnome_sym_report+=" [apply with-block dangling symlink: setup_rc=$gnome_sym_setup_rc, setup_out=$gnome_sym_setup_out, rc=$gnome_sym_block_rc, out=$gnome_sym_block_out]"
fi

if [[ -z "$gnome_sym_report" ]]; then
  pass "configure_gnome_session_type non-GNOME paths preview and remove dangling gnome-session-type.conf symlinks"
else
  fail "configure_gnome_session_type dangling symlink:$gnome_sym_report"
fi

# disable_display_managers queries systemctl list-unit-files once, ignores failures cleanly, and matches exact ${dm}.service tokens.
dm_exact_dir="$TMP_DIR/dm_exact_match"
rm -rf "$dm_exact_dir"
mkdir -p "$dm_exact_dir/bin"
dm_exact_log="$dm_exact_dir/systemctl.log"
dm_exact_state="$dm_exact_dir/disabled-dms"
dm_exact_report=""

cat >"$dm_exact_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$DM_EXACT_LOG"
case "${1:-}" in
  list-unit-files)
    if [[ "${DM_EXACT_FAIL_LIST:-0}" == 1 ]]; then
      exit 1
    fi
    printf '%s\n' \
      'UNIT FILE                  STATE' \
      'custom-gdm.service         enabled' \
      'gdmXservice.socket         enabled' \
      'gdm.service-helper.service enabled' \
      'my-sddm.service            enabled' \
      '  lightdm.service          enabled'
    ;;
  is-enabled)
    case "${2:-}" in
      sddm.service | lightdm.service | gdm.service | lxdm.service)
        echo "enabled"
        exit 0
        ;;
      *)
        echo "disabled"
        exit 1
        ;;
    esac
    ;;
  disable)
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
EOF
chmod +x "$dm_exact_dir/bin/systemctl"

: >"$dm_exact_log"
set +e
dm_exact_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env PATH="$dm_exact_dir/bin:$STUB_BIN:$PATH" \
    DM_EXACT_LOG="$dm_exact_log" \
    DM_STATE_FILE="$dm_exact_state" \
    DISPLAY_MANAGER_LINK="$dm_exact_dir/no-dm-link" \
    bash -c 'set -o pipefail; source "$1/install.sh"; disable_display_managers' _ "$REPO_ROOT" 2>&1
)"
dm_exact_rc=$?
set -e
list_calls="$(grep -cx -- 'list-unit-files' "$dm_exact_log" || true)"
if [[ $dm_exact_rc -ne 0 || "$list_calls" != "1" ]] ||
  [[ "$(cat "$dm_exact_state" 2>/dev/null)" != "lightdm.service" ]] ||
  grep -Eq -- '(is-enabled|disable) (gdm|sddm|lxdm)\.service' "$dm_exact_log" ||
  ! grep -Fxq -- 'disable lightdm.service' "$dm_exact_log"; then
  dm_exact_report+=" [exact match / single call: rc=$dm_exact_rc, list_calls=$list_calls, state=$(cat "$dm_exact_state" 2>/dev/null), log=$(tr '\n' ';' <"$dm_exact_log"), out=$dm_exact_out]"
fi

# Non-zero exit from systemctl list-unit-files does not abort under pipefail.
: >"$dm_exact_log"
rm -f -- "$dm_exact_state"
set +e
dm_fail_list_out="$(
  # shellcheck disable=SC2016  # expand inside the child shell
  env PATH="$dm_exact_dir/bin:$STUB_BIN:$PATH" \
    DM_EXACT_LOG="$dm_exact_log" \
    DM_EXACT_FAIL_LIST=1 \
    DM_STATE_FILE="$dm_exact_state" \
    DISPLAY_MANAGER_LINK="$dm_exact_dir/no-dm-link" \
    bash -c 'set -o pipefail; source "$1/install.sh"; disable_display_managers' _ "$REPO_ROOT" 2>&1
)"
dm_fail_list_rc=$?
set -e
fail_list_calls="$(grep -cx -- 'list-unit-files' "$dm_exact_log" || true)"
if [[ $dm_fail_list_rc -ne 0 || "$fail_list_calls" != "1" ||
  "$dm_fail_list_out" != *"No enabled display managers found."* ]] ||
  grep -Eq -- '(is-enabled|disable) (sddm|lightdm|gdm|lxdm)\.service' "$dm_exact_log"; then
  dm_exact_report+=" [failed list-unit-files: rc=$dm_fail_list_rc, calls=$fail_list_calls, out=$dm_fail_list_out]"
fi

if [[ -z "$dm_exact_report" ]]; then
  pass "disable_display_managers calls list-unit-files once, matches exact DM unit names, and handles list failure"
else
  fail "disable_display_managers list-unit-files matching:$dm_exact_report"
fi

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
chmod +x "$status_cmd_dir/bin/sudo" "$status_cmd_dir/bin/systemctl"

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
  status_cmd_report+=" [fresh: rc=$status_fresh_rc, sudo=$(cat "$status_sudo_log"), out=$status_fresh_out]"
fi

# 1b) A symlinked ~/.config is never traversed, so the markers inside its target leave pause and journal unknown.
mkdir -p "$status_cmd_dir/sym_cfg_home" "$status_cmd_dir/sym_cfg_target/lightxdm"
ln -s "$status_cmd_dir/sym_cfg_target" "$status_cmd_dir/sym_cfg_home/.config"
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
  "$status_sym_cfg_out" != *"TTY1 auto-start: unknown ($status_cmd_dir/sym_cfg_home/.config is not a real directory; lightXDM skips symlinks there)"* ||
  "$status_sym_cfg_out" != *"Session journal: unknown ($status_cmd_dir/sym_cfg_home/.config is not a real directory; lightXDM skips symlinks there)"* ||
  "$status_sym_cfg_out" == *"not paused"* || "$status_sym_cfg_out" == *"auto-start: paused"* ]]; then
  status_cmd_report+=" [symlinked ~/.config: rc=$status_sym_cfg_rc, sudo=$(cat "$status_sudo_log"), out=$status_sym_cfg_out]"
fi

# 2) Active GNOME install with user template, pause/journal/attempts, modified dotfile + .lightxdm-new, pacnew, masked getty, re-enabled DM, autologin.
printf '%s\n' 'de=gnome' 'no_packages=1' >"$status_cmd_dir/active_home/.local/state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$status_cmd_dir/active_home/.config/lightxdm/.wayland-session-gnome"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$status_cmd_dir/active_home/.bash_profile"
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
auth       optional   pam_gnome_keyring.so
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
  "$status_active_out" != *"$status_cmd_dir/active_home/.bash_profile: up-to-date"* ||
  "$status_active_out" != *"$status_cmd_dir/active_home/.wayland-session: modified (pending update: $status_cmd_dir/active_home/.wayland-session.lightxdm-new)"* ||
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
      LOGIN_FILE="$status_cmd_dir/active_login" \
      GNOME_SESSION_TYPE_DEST="$status_cmd_dir/state/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$status_cmd_dir/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_cmd_dir/state/pam-login-base" \
      DM_STATE_FILE="$status_cmd_dir/state/disabled-display-managers" \
      AUTOLOGIN_DROPIN_DIR="$status_cmd_dir/getty.d" \
      bash "$REPO_ROOT/install.sh" --status 2>&1
  )"
  status_update_rc=$?
  set -e
  if [[ $status_update_rc -ne 0 ||
    "$status_update_out" != *"PAM pacnew: $status_cmd_dir/active_login.pacnew waiting"*"(run $status_update_expect"*"--pam-only --take-pacnew --dry-run)"* ]]; then
    status_cmd_report+=" [pacnew $status_update_name: rc=$status_update_rc, out=$status_update_out]"
  fi
  if [[ "$status_update_name" == *without-update && "$status_update_out" == *"run lightxdm-update"* ]]; then
    status_cmd_report+=" [pacnew $status_update_name still names lightxdm-update: out=$status_update_out]"
  fi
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
# keeps the replacement.
mkdir -p "$status_cmd_dir/pacnew_home/.local/state/lightxdm" \
  "$status_cmd_dir/pacnew_plasma_home/.local/state/lightxdm"
printf '%s\n' 'de=i3' 'no_packages=1' >"$status_cmd_dir/pacnew_home/.local/state/lightxdm/install-choices"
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
    if [[ "$status_pac_out" == *" --no-keyring"* ]]; then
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

# When lightxdm-update is on PATH (with or without a waiting .pacnew), the replaced-login line names it.
for status_rep_pacnew in 0 1; do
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
      HOME="$status_cmd_dir/pacnew_home" \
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
      HOME="$status_cmd_dir/pacnew_home" \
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
    status_cmd_report+=" [pacnew-replaced pacnew=$status_rep_pacnew: rc=$status_rep_rc/$status_rep_json_rc, out=$status_rep_out, json=$status_rep_json]"
  fi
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
    bash "$REPO_ROOT/install.sh" --status 2>&1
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

# 3b) Managed shell hook and managed GPG block in --status: Reproduce line and reproduce_args append
# --setup-shell <zsh|fish> and --setup-gpg <backend> [--gpg-ssh].
cat >"$status_cmd_dir/plasma_login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       optional   pam_kwallet5.so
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
auth       optional   pam_gnome_keyring.so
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
auth       optional   pam_gnome_keyring.so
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
  'auth       optional   pam_gnome_keyring.so' \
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
auth       optional   pam_gnome_keyring.so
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
  'auth       optional   pam_gnome_keyring.so' \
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
for un_dm_blk_case in "dm-dir:is a directory" "dm-bad:Invalid display manager unit name"; do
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

# install.sh --list-sessions discovers X11 and Wayland freedesktop entries without root or side effects
ls_dir="$TMP_DIR/list_sessions"
rm -rf "$ls_dir"
mkdir -p "$ls_dir/home" "$ls_dir/bin" "$ls_dir/empty_x" "$ls_dir/empty_w" \
  "$ls_dir/root/usr/bin" "$ls_dir/root/usr/lib" "$ls_dir/root/usr/share/xsessions" "$ls_dir/root/usr/share/wayland-sessions"
cp "$SESSION_ROOT/usr/lib/plasma-dbus-run-session-if-needed" "$ls_dir/root/usr/lib/"
cat >"$ls_dir/bin/openbox" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$ls_dir/bin/hyprland" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cat >"$ls_dir/bin/gnome-session" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
cp "$ls_dir/bin/openbox" "$ls_dir/root/usr/bin/i3"
cp "$ls_dir/bin/openbox" "$ls_dir/bin/sway"
chmod +x "$ls_dir/bin/openbox" "$ls_dir/bin/hyprland" "$ls_dir/bin/gnome-session" "$ls_dir/bin/sway" "$ls_dir/root/usr/bin/i3"

ls_report=""

# 1) --help mentions --list-sessions and empty dirs exit 0 cleanly with no sudo
help_ls_out="$(bash "$REPO_ROOT/install.sh" --help)"
if [[ "$help_ls_out" != *"--list-sessions"* ]]; then
  ls_report+=" [missing from --help]"
fi
: >"$STUB_LOG"
set +e
empty_ls_out="$(HOME="$ls_dir/home" XSESSIONS_DIR="$ls_dir/missing_x" WAYLAND_SESSIONS_DIR="$ls_dir/empty_w" bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
empty_ls_rc=$?
set -e
if [[ $empty_ls_rc -ne 0 || "$empty_ls_out" != *"No session entries found in $ls_dir/missing_x or $ls_dir/empty_w."* || -s "$STUB_LOG" || -e "$ls_dir/home/.config" ]]; then
  ls_report+=" [empty dirs: rc=$empty_ls_rc, out=$empty_ls_out]"
fi

# 2) Real discovery across SESSION_ROOT with ready, built-in collision, TryExec, missing cmd, Hidden, NoDisplay, unsupported Exec, and spaced name
cat >"$ls_dir/root/usr/share/xsessions/openbox.desktop" <<'EOF'
[Desktop Entry]
Name=Openbox
Exec=openbox --startup "hello world"
DesktopNames=OPENBOX;LXDE
EOF
cat >"$ls_dir/root/usr/share/xsessions/I3.desktop" <<'EOF'
[Desktop Entry]
Name=i3
Exec=/usr/bin/i3
EOF
cat >"$ls_dir/root/usr/share/xsessions/tryfail.desktop" <<'EOF'
[Desktop Entry]
Name=Missing Try
TryExec=missing-tryexec-bin
Exec=openbox
EOF
cat >"$ls_dir/root/usr/share/xsessions/badfield.desktop" <<'EOF'
[Desktop Entry]
Name=Bad Field
Exec=openbox %U
EOF
cat >"$ls_dir/root/usr/share/xsessions/hidden.desktop" <<'EOF'
[Desktop Entry]
Name=Hidden Session
Hidden=true
Exec=openbox %U
EOF
cat >"$ls_dir/root/usr/share/xsessions/nodisplay.desktop" <<'EOF'
[Desktop Entry]
Name=No Display Session
NoDisplay=true
Exec=openbox
EOF
cat >"$ls_dir/root/usr/share/wayland-sessions/-My Hypr.desktop" <<'EOF'
[Desktop Entry]
Name=Hypr Custom
TryExec=hyprland
Exec=hyprland
DesktopNames=Hyprland
EOF
cat >"$ls_dir/root/usr/share/wayland-sessions/gnome.desktop" <<'EOF'
[Desktop Entry]
Name=GNOME
Exec=gnome-session
DesktopNames=GNOME
EOF
cat >"$ls_dir/root/usr/share/wayland-sessions/missingcmd.desktop" <<'EOF'
[Desktop Entry]
Name=Missing Cmd
Exec=missing-wayland-wm-bin
EOF
cat >"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop" <<'EOF'
[Desktop Entry]
Name=Sway Helper
Exec=/usr/lib/plasma-dbus-run-session-if-needed /usr/bin/missing-helper --flag
EOF

: >"$STUB_LOG"
set +e
full_ls_out="$(HOME="$ls_dir/home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
full_ls_rc=$?
set -e
if [[ $full_ls_rc -ne 0 || -s "$STUB_LOG" || -e "$ls_dir/home/.config" ]] ||
  [[ "$full_ls_out" != *"[x11] Openbox ($ls_dir/root/usr/share/xsessions/openbox.desktop) — ready; desktop: OPENBOX"* ||
    "$full_ls_out" != *"--init-template --de openbox --from-session $ls_dir/root/usr/share/xsessions/openbox.desktop"* ||
    "$full_ls_out" != *"[x11] i3 ($ls_dir/root/usr/share/xsessions/I3.desktop) — ready; built-in: --de i3"* ||
    "$full_ls_out" != *"--init-template --de i3-custom --from-session $ls_dir/root/usr/share/xsessions/I3.desktop"* ||
    "$full_ls_out" != *"[x11] Missing Try ($ls_dir/root/usr/share/xsessions/tryfail.desktop) — unavailable (missing TryExec: missing-tryexec-bin)"* ||
    "$full_ls_out" != *"[x11] Bad Field ($ls_dir/root/usr/share/xsessions/badfield.desktop) — unsupported (Missing or unsupported Exec"* ||
    "$full_ls_out" == *"Hidden Session"* ||
    "$full_ls_out" == *"No Display Session"* ||
    "$full_ls_out" != *"[wayland] Hypr Custom ($ls_dir/root/usr/share/wayland-sessions/-My Hypr.desktop) — ready; desktop: Hyprland"* ||
    "$full_ls_out" != *"--init-template --wayland --de my-hypr --from-session "* ||
    "$full_ls_out" != *"[wayland] GNOME ($ls_dir/root/usr/share/wayland-sessions/gnome.desktop) — ready; built-in: --de gnome; desktop: GNOME"$'\n'"  install: $CMD_INSTALL --de gnome"$'\n'* ||
    "$full_ls_out" == *"gnome-custom"* ||
    "$full_ls_out" != *"[wayland] Missing Cmd ($ls_dir/root/usr/share/wayland-sessions/missingcmd.desktop) — unavailable (missing command: missing-wayland-wm-bin)"* ]]; then
  ls_report+=" [discovery mismatch: rc=$full_ls_rc, out=$full_ls_out]"
fi

# Verify no init line is emitted for unavailable/unsupported entries
if grep -A1 -E 'Missing Try|Bad Field|Missing Cmd' <<<"$full_ls_out" | grep -q '^[[:space:]]*init:'; then
  ls_report+=" [unexpected init line on non-ready entry]"
fi

# 2b) As the --install-session gate does, a missing startx makes X11 entries unavailable (a built-in one
# keeps its --de hint) and a missing Plasma wrapper target makes a Wayland entry unavailable
ls_nostartx_bin="$ls_dir/nostartx_bin"
mkdir -p "$ls_nostartx_bin"
cp "$ls_dir/bin/"{openbox,hyprland,gnome-session,sway} "$ls_nostartx_bin/"
ln -sf "$(command -v dirname)" "$ls_nostartx_bin/dirname"
ls_bash="$(command -v bash)"
# The gate's syntax check of an existing template runs bash from PATH.
ln -sf "$ls_bash" "$ls_nostartx_bin/bash"
set +e
nx_ls_out="$(HOME="$ls_dir/home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
nx_ls_rc=$?
nx_ls_json="$(HOME="$ls_dir/home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)"
nx_ls_json_rc=$?
set -e
nx_ob_lines="$(grep -A1 -F -- "[x11] Openbox (" <<<"$nx_ls_out" || true)"
nx_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$nx_ls_out" || true)"
nx_ob_json="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/openbox.desktop\"" <<<"$nx_ls_json" || true)"
nx_gnome_json="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/gnome.desktop\"" <<<"$nx_ls_json" || true)"
nx_sway_json="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop\"" <<<"$nx_ls_json" || true)"
if [[ $nx_ls_rc -ne 0 || $nx_ls_json_rc -ne 0 || -e "$ls_dir/home/.config" ||
  "$nx_ob_lines" != *"— unavailable (missing command: startx (xorg-xinit)); desktop: OPENBOX"* ||
  "$nx_ob_lines" == *"  init: "* || "$nx_ob_lines" == *"  install: "* ||
  "$nx_i3_lines" != *"— unavailable (missing command: startx (xorg-xinit)); built-in: --de i3"$'\n'"  install: "*"install.sh --de i3" ||
  "$nx_ls_out" != *"[wayland] Sway Helper ($ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop) — unavailable (missing command: /usr/bin/missing-helper)"* ||
  "$nx_ob_json" != *'"ready": false'* || "$nx_ob_json" != *'"missing_command": "startx"'* ||
  "$nx_gnome_json" != *'"suggested_id": "gnome"'* || "$nx_gnome_json" != *'"suggested_init_command": null'* ||
  "$nx_gnome_json" != *"\"suggested_install_command\": \"$CMD_INSTALL --de gnome\""* ||
  "$nx_sway_json" != *'"ready": false'* || "$nx_sway_json" != *'"missing_command": "/usr/bin/missing-helper"'* ]]; then
  ls_report+=" [no startx or missing wrapped command: rc=$nx_ls_rc/$nx_ls_json_rc, out=$nx_ls_out, json=$nx_ls_json]"
fi
# The gate reuses an existing Wayland template and checks only that (check_reused_session_template), so
# Sway Helper is ready with one that passes (a separate HOME: 2b asserts that no ~/.config exists)
ls_tmpl_home="$ls_dir/tmpl_home"
mkdir -p "$ls_tmpl_home/.config/lightxdm"
printf '#!/bin/bash\nexec sway\n' >"$ls_tmpl_home/.config/lightxdm/.wayland-session-sway-helper"
set +e
tm_ls_out="$(HOME="$ls_tmpl_home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
tm_ls_rc=$?
set -e
if [[ $tm_ls_rc -ne 0 || "$tm_ls_out" != *"[wayland] Sway Helper ($ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop) — ready; template exists: $ls_tmpl_home/.config/lightxdm/.wayland-session-sway-helper"* ||
  "$tm_ls_out" != *"possible session ID collision for sway-helper"* ]]; then
  ls_report+=" [existing Wayland template: rc=$tm_ls_rc, out=$tm_ls_out]"
fi
# A template that fails those checks leaves a custom entry unavailable, with no install: line and a null JSON
# command, as the gate refuses it: a missing command (Sway Helper), a symlink (Hypr Custom, whose Exec words
# exist), an X11 template naming a missing command with startx on PATH (Openbox), and in a second HOME a Bash
# syntax error (Sway Helper), a directory (Openbox) and a hard link to ~/.wayland-session, the launcher itself
# (Hypr Custom). A failing i3-custom template drops only the custom command: the built-in i3 keeps its --de hint.
ls_bad_home="$ls_dir/bad_tmpl_home"
ls_bad_tmpl="$ls_bad_home/.config/lightxdm"
ls_syntax_home="$ls_dir/syntax_tmpl_home"
mkdir -p "$ls_bad_tmpl" "$ls_syntax_home/.config/lightxdm"
printf '#!/bin/bash\nexec /usr/bin/missing-helper --flag\n' >"$ls_bad_tmpl/.wayland-session-sway-helper"
printf '#!/bin/bash\nexec hyprland\n' >"$ls_dir/my-hypr-template"
ln -s "$ls_dir/my-hypr-template" "$ls_bad_tmpl/.wayland-session-my-hypr"
printf '#!/bin/bash\nexec missing-x11-wm\n' >"$ls_bad_tmpl/.xinitrc-openbox"
cp "$ls_bad_tmpl/.xinitrc-openbox" "$ls_bad_tmpl/.xinitrc-i3-custom"
printf '#!/bin/bash\nif true; then\nexec sway\n' >"$ls_syntax_home/.config/lightxdm/.wayland-session-sway-helper"
mkdir "$ls_syntax_home/.config/lightxdm/.xinitrc-openbox"
printf '#!/bin/bash\nexec hyprland\n' >"$ls_syntax_home/.wayland-session"
ln "$ls_syntax_home/.wayland-session" "$ls_syntax_home/.config/lightxdm/.wayland-session-my-hypr"
set +e
bt_ls_out="$(HOME="$ls_bad_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
bt_ls_rc=$?
bt_ls_json="$(HOME="$ls_bad_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)"
bt_ls_json_rc=$?
st_ls_out="$(HOME="$ls_syntax_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
st_ls_rc=$?
st_ls_json="$(HOME="$ls_syntax_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)"
st_ls_json_rc=$?
st_is_out="$(HOME="$ls_syntax_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --install-session openbox --dry-run 2>&1)"
st_is_rc=$?
set -e
bt_sway_lines="$(grep -A1 -F -- "[wayland] Sway Helper (" <<<"$bt_ls_out" || true)"
bt_hypr_lines="$(grep -A1 -F -- "[wayland] Hypr Custom (" <<<"$bt_ls_out" || true)"
bt_ob_lines="$(grep -A1 -F -- "[x11] Openbox (" <<<"$bt_ls_out" || true)"
bt_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$bt_ls_out" || true)"
st_sway_lines="$(grep -A1 -F -- "[wayland] Sway Helper (" <<<"$st_ls_out" || true)"
st_ob_lines="$(grep -A1 -F -- "[x11] Openbox (" <<<"$st_ls_out" || true)"
st_hypr_lines="$(grep -A1 -F -- "[wayland] Hypr Custom (" <<<"$st_ls_out" || true)"
if [[ $bt_ls_rc -ne 0 || $bt_ls_json_rc -ne 0 || $st_ls_rc -ne 0 || $st_ls_json_rc -ne 0 ||
  "$bt_sway_lines" != *"— unavailable (session template fails the --install-session checks: $ls_bad_tmpl/.wayland-session-sway-helper)"* ||
  "$bt_hypr_lines" != *"— unavailable (non-regular or symlinked session template: $ls_bad_tmpl/.wayland-session-my-hypr)"* ||
  "$bt_ob_lines" != *"— unavailable (session template fails the --install-session checks: $ls_bad_tmpl/.xinitrc-openbox)"* ||
  "$st_sway_lines" != *"— unavailable (session template fails the --install-session checks: $ls_syntax_home/.config/lightxdm/.wayland-session-sway-helper)"* ||
  "$st_ob_lines" != *"— unavailable (non-regular or symlinked session template: $ls_syntax_home/.config/lightxdm/.xinitrc-openbox)"* ||
  "$st_hypr_lines" != *"— unavailable (session template fails the --install-session checks: $ls_syntax_home/.config/lightxdm/.wayland-session-my-hypr)"* ||
  "$bt_sway_lines$bt_hypr_lines$bt_ob_lines$st_sway_lines$st_ob_lines$st_hypr_lines" == *"  install: "* ||
  $st_is_rc -ne 1 || "$st_is_out" != *"Refusing non-regular or symlinked session template: $ls_syntax_home/.config/lightxdm/.xinitrc-openbox"* ||
  "$bt_i3_lines" != *"— ready; built-in: --de i3; template exists: $ls_bad_tmpl/.xinitrc-i3-custom"$'\n'"  install: "*"install.sh --de i3" ]]; then
  ls_report+=" [failing reused templates: rc=$bt_ls_rc/$bt_ls_json_rc/$st_ls_rc/$st_ls_json_rc/$st_is_rc, out=$bt_ls_out, second out=$st_ls_out, gate=$st_is_out]"
fi
bt_sway_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop\"" <<<"$bt_ls_json" || true)"
bt_hypr_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/-My Hypr.desktop\"" <<<"$bt_ls_json" || true)"
bt_ob_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/openbox.desktop\"" <<<"$bt_ls_json" || true)"
bt_i3_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/I3.desktop\"" <<<"$bt_ls_json" || true)"
st_sway_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop\"" <<<"$st_ls_json" || true)"
st_ob_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/openbox.desktop\"" <<<"$st_ls_json" || true)"
st_hypr_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/-My Hypr.desktop\"" <<<"$st_ls_json" || true)"
for ls_bad_js in "$bt_sway_js" "$bt_hypr_js" "$bt_ob_js" "$st_sway_js" "$st_ob_js" "$st_hypr_js"; do
  if [[ "$ls_bad_js" != *'"ready": false'* || "$ls_bad_js" != *'"suggested_install_command": null'* ]]; then
    ls_report+=" [failing reused template json: $ls_bad_js]"
  fi
done
if [[ "$bt_i3_js" != *'"ready": true'* || "$bt_i3_js" != *'"suggested_install_command": null'* ||
  "$bt_i3_js" != *'"suggested_init_command": null'* ]]; then
  ls_report+=" [built-in i3 with a failing custom template json: $bt_i3_js]"
fi
# The gate refuses a symlinked ~/.config/lightxdm (a stow layout) before it reuses a template, so Sway Helper is
# unavailable with the gate's reason although its template there passes, and the built-in i3 keeps only its --de
# hint (startx on PATH, so only the directory decides). Readiness checks the directory only after the checks that
# make an entry unavailable, so Missing Try and Missing Cmd keep their own reasons.
ls_link_home="$ls_dir/link_tmpl_home"
mkdir -p "$ls_link_home/.config" "$ls_dir/stow_lightxdm"
printf '#!/bin/bash\nexec sway\n' >"$ls_dir/stow_lightxdm/.wayland-session-sway-helper"
ln -s "$ls_dir/stow_lightxdm" "$ls_link_home/.config/lightxdm"
set +e
lk_ls_out="$(HOME="$ls_link_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
lk_ls_rc=$?
lk_ls_json="$(HOME="$ls_link_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --list-sessions --json 2>&1)"
lk_ls_json_rc=$?
lk_is_out="$(HOME="$ls_link_home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C bash "$REPO_ROOT/install.sh" --install-session sway-helper --dry-run 2>&1)"
lk_is_rc=$?
set -e
lk_sway_lines="$(grep -A1 -F -- "[wayland] Sway Helper (" <<<"$lk_ls_out" || true)"
lk_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$lk_ls_out" || true)"
lk_sway_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop\"" <<<"$lk_ls_json" || true)"
lk_i3_js="$(grep -F -- "\"file\": \"$ls_dir/root/usr/share/xsessions/I3.desktop\"" <<<"$lk_ls_json" || true)"
if [[ $lk_ls_rc -ne 0 || $lk_ls_json_rc -ne 0 ||
  "$lk_ls_out" != *"— unavailable (missing TryExec: missing-tryexec-bin)"* ||
  "$lk_ls_out" != *"— unavailable (missing command: missing-wayland-wm-bin)"* ||
  "$lk_sway_lines" != *"— unavailable (Refusing unsafe directory path: $ls_link_home/.config/lightxdm); template exists: "* ||
  "$lk_sway_lines" == *"  install: "* || "$lk_sway_lines" == *"  init: "* ||
  "$lk_i3_lines" != *"— ready; built-in: --de i3"$'\n'"  install: "*"install.sh --de i3" ||
  "$lk_sway_js" != *'"ready": false'* || "$lk_sway_js" != *'"suggested_init_command": null'* ||
  "$lk_sway_js" != *'"suggested_install_command": null'* ||
  "$lk_i3_js" != *'"ready": true'* || "$lk_i3_js" != *'"suggested_init_command": null'* ||
  "$lk_i3_js" != *'"suggested_install_command": null'* ||
  $lk_is_rc -ne 1 || "$lk_is_out" != *"Refusing unsafe directory path: $ls_link_home/.config/lightxdm"* ]]; then
  ls_report+=" [symlinked template directory: rc=$lk_ls_rc/$lk_ls_json_rc/$lk_is_rc, out=$lk_ls_out, json=$lk_ls_json, gate=$lk_is_out]"
fi
# With ~/.config/lightxdm linked to an empty directory and no startx, Sway Helper (no template) stays unavailable
# for its missing wrapped command and the built-in i3 for startx: an unsafe directory makes neither ready.
ls_elink_home="$ls_dir/empty_link_home"
mkdir -p "$ls_elink_home/.config" "$ls_dir/stow_empty"
ln -s "$ls_dir/stow_empty" "$ls_elink_home/.config/lightxdm"
set +e
el_ls_out="$(HOME="$ls_elink_home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
el_ls_rc=$?
set -e
el_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$el_ls_out" || true)"
if [[ $el_ls_rc -ne 0 ||
  "$el_ls_out" != *"[wayland] Sway Helper ($ls_dir/root/usr/share/wayland-sessions/sway-helper.desktop) — unavailable (missing command: /usr/bin/missing-helper)"* ||
  "$el_i3_lines" != *"— unavailable (missing command: startx (xorg-xinit)); built-in: --de i3"$'\n'"  install: "*"install.sh --de i3" ]]; then
  ls_report+=" [unavailable entry under a symlinked template directory: rc=$el_ls_rc, out=$el_ls_out]"
fi
# Every install path refuses a symlinked HOME, the built-in --de install included, so the built-in i3 is
# unavailable with the gate's reason and no install: line, even with no startx, whose miss alone keeps that hint
ln -s "$ls_dir/home" "$ls_dir/symlinked_home"
# check_home_dir_safe names a symlinked home's target.
ln -sf "$(command -v readlink)" "$ls_nostartx_bin/readlink"
set +e
sh_ls_out="$(HOME="$ls_dir/symlinked_home" PATH="$ls_nostartx_bin" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LC_ALL=C "$ls_bash" "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
sh_ls_rc=$?
set -e
sh_i3_lines="$(grep -A1 -F -- "[x11] i3 (" <<<"$sh_ls_out" || true)"
if [[ $sh_ls_rc -ne 0 || "$sh_i3_lines" == *"  install: "* ||
  "$sh_i3_lines" != *"— unavailable (Refusing unsafe home directory: $ls_dir/symlinked_home is a symlink to "*"); built-in: --de i3"* ]]; then
  ls_report+=" [symlinked HOME: rc=$sh_ls_rc, out=$sh_ls_out]"
fi

# 3) Round-trip suggested init commands for Openbox X11 and spaced Wayland entry, then verify template exists note
# A missing line must reach the -z check below, not abort the suite under set -e and pipefail.
openbox_init_cmd="$(printf '%s\n' "$full_ls_out" | grep -F -- "--de openbox --from-session" | head -n1 | sed 's/^  init: //' || true)"
hypr_init_cmd="$(printf '%s\n' "$full_ls_out" | grep -F -- "--de my-hypr --from-session" | head -n1 | sed 's/^  init: //' || true)"
if [[ -z "$openbox_init_cmd" || -z "$hypr_init_cmd" ]]; then
  ls_report+=" [missing suggested init commands]"
else
  set +e
  HOME="$ls_dir/home" bash -c "$openbox_init_cmd" >/dev/null 2>&1
  ob_init_rc=$?
  HOME="$ls_dir/home" bash -c "$hypr_init_cmd" >/dev/null 2>&1
  hy_init_rc=$?
  set -e
  if [[ $ob_init_rc -ne 0 || $hy_init_rc -ne 0 ]] ||
    ! grep -Fq 'exec openbox --startup hello\ world' "$ls_dir/home/.config/lightxdm/.xinitrc-openbox" ||
    ! grep -Fq 'export XDG_CURRENT_DESKTOP=OPENBOX' "$ls_dir/home/.config/lightxdm/.xinitrc-openbox" ||
    ! grep -Fq 'export XDG_CURRENT_DESKTOP=Hyprland' "$ls_dir/home/.config/lightxdm/.wayland-session-my-hypr" ||
    ! grep -Fq 'exec hyprland' "$ls_dir/home/.config/lightxdm/.wayland-session-my-hypr"; then
    ls_report+=" [roundtrip init failed: ob=$ob_init_rc hy=$hy_init_rc]"
  fi
  after_ls_out="$(HOME="$ls_dir/home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
  if [[ "$after_ls_out" != *"; template exists: $ls_dir/home/.config/lightxdm/.xinitrc-openbox"* ||
    "$after_ls_out" != *"; template exists: $ls_dir/home/.config/lightxdm/.wayland-session-my-hypr"* ]]; then
    ls_report+=" [template exists note missing after init: $after_ls_out]"
  fi
fi

# 4) bin/lightxdm-install wrapper forwarding and tr_TR locale safety on uppercase I3
# Without tr_TR.UTF-8, bash warns on stderr and runs in C, so the --list-sessions runs below drop the locale.
tr_locale_env=()
if grep -qix 'tr_tr\.utf-\?8' <<<"$(locale -a 2>/dev/null)"; then
  tr_locale_env=(LANG=tr_TR.UTF-8 LC_ALL=tr_TR.UTF-8)
else
  skip "install.sh --list-sessions under tr_TR.UTF-8 (locale not installed)"
fi
tr_ls_out="$(HOME="$ls_dir/home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" SESSION_ROOT="$ls_dir/root" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" LIGHTXDM_DIR="$REPO_ROOT" env "${tr_locale_env[@]}" "$REPO_ROOT/bin/lightxdm-install" --list-sessions 2>&1)"
if [[ "$tr_ls_out" != *"--init-template --de i3-custom --from-session "* ||
  "$tr_ls_out" != *"; built-in: --de i3"* ]]; then
  ls_report+=" [wrapper/tr_TR mismatch: $tr_ls_out]"
fi

# 5) Unreadable session directory/file fails softly when non-root
if [[ $EUID -ne 0 ]]; then
  mkdir -p "$ls_dir/priv_x" "$ls_dir/perm_w"
  printf '[Desktop Entry]\nName=Secret\nExec=openbox\n' >"$ls_dir/perm_w/unreadable.desktop"
  chmod 000 "$ls_dir/priv_x" "$ls_dir/perm_w/unreadable.desktop"
  set +e
  priv_ls_out="$(HOME="$ls_dir/home" PATH="$ls_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_dir/priv_x" WAYLAND_SESSIONS_DIR="$ls_dir/perm_w" bash "$REPO_ROOT/install.sh" --list-sessions 2>&1)"
  priv_ls_rc=$?
  set -e
  chmod 755 "$ls_dir/priv_x"
  chmod 644 "$ls_dir/perm_w/unreadable.desktop"
  if [[ $priv_ls_rc -ne 0 || "$priv_ls_out" == *"Permission denied"* ||
    "$priv_ls_out" != *"Note: cannot read session directory $ls_dir/priv_x."* ||
    "$priv_ls_out" != *"unsupported (Cannot read session entry)"* ]]; then
    ls_report+=" [unreadable handling: rc=$priv_ls_rc, out=$priv_ls_out]"
  fi
fi

# 6) Conflicting flag combinations exit 1 without side effects
for bad_ls_args in "--list-sessions --de i3" "--list-sessions --status" "--status --list-sessions" "--list-sessions --dry-run" "--list-sessions --json --de i3" "--list-sessions --json --dry-run" "--list-sessions --json --status"; do
  read -r -a bad_ls_argv <<<"$bad_ls_args"
  : >"$STUB_LOG"
  set +e
  bad_ls_out="$(HOME="$ls_dir/home" bash "$REPO_ROOT/install.sh" "${bad_ls_argv[@]}" 2>&1)"
  bad_ls_rc=$?
  set -e
  if [[ $bad_ls_rc -ne 1 || -s "$STUB_LOG" || "$bad_ls_out" != *"cannot be combined with any other option"* ]]; then
    ls_report+=" [bad combo '$bad_ls_args': rc=$bad_ls_rc, out=$bad_ls_out]"
  fi
done

if [[ -z "$ls_report" ]]; then
  pass "install.sh --list-sessions discovers X11/Wayland desktop entries safely and round-trips --init-template"
else
  fail "install.sh --list-sessions:$ls_report"
fi

# install.sh --list-sessions discovers user XDG directories and emits valid --json without sudo or side effects
if ! command -v python3 >/dev/null 2>&1; then
  skip "install.sh --list-sessions user XDG and --json tests (python3 unavailable)"
else
  ls_json_dir="$TMP_DIR/list_sessions_json"
  ls_json_home="$ls_json_dir/home_\"q\"\\türü"
  mkdir -p \
    "$ls_json_home/.config/lightxdm" \
    "$ls_json_dir/sys_x" "$ls_json_dir/sys_w" \
    "$ls_json_dir/user_x" "$ls_json_dir/user_w" \
    "$ls_json_dir/empty_x" "$ls_json_dir/empty_w" \
    "$ls_json_dir/missing_user_x" \
    "$ls_json_dir/bin" "$ls_json_dir/etc" \
    "$ls_json_dir/xdg_data/xsessions" "$ls_json_dir/xdg_data/wayland-sessions" \
    "$ls_json_home/.local/share/wayland-sessions"

  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/openbox"
  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/i3"
  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/my-way"
  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/my-xdg-sway"
  printf '#!/bin/bash\nexit 0\n' >"$ls_json_dir/bin/startx"
  cat >"$ls_json_dir/bin/systemctl" <<'EOF'
#!/bin/bash
case "$1" in is-enabled) echo "enabled"; exit 0 ;; esac
exit 0
EOF
  chmod +x "$ls_json_dir/bin/"{openbox,i3,my-way,my-xdg-sway,startx,systemctl}
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$ls_json_dir/etc/login"

  cat >"$ls_json_dir/sys_x/openbox.desktop" <<'EOF'
[Desktop Entry]
Name=Openbox
Exec=openbox --sm-disable
DesktopNames=OPENBOX
EOF
  cat >"$ls_json_dir/user_x/I3.desktop" <<'EOF'
[Desktop Entry]
Name=i3 User
Exec=i3
DesktopNames=i3
EOF
  cat >"$ls_json_dir/user_x/bad-field.desktop" <<'EOF'
[Desktop Entry]
Name=Bad Field
Exec=openbox %F
EOF
  cat >"$ls_json_dir/user_x/hidden.desktop" <<'EOF'
[Desktop Entry]
Name=Hidden Entry
Exec=openbox
Hidden=true
EOF
  cat >"$ls_json_dir/user_x/nodisp.desktop" <<'EOF'
[Desktop Entry]
Name=NoDisplay Entry
Exec=openbox
NoDisplay=true
EOF
  cat >"$ls_json_dir/user_w/my-way.desktop" <<'EOF'
[Desktop Entry]
Name=My "Way" Session
Exec=my-way --flag
DesktopNames=MyWay;WL
EOF
  cat >"$ls_json_dir/user_w/missing-wl.desktop" <<'EOF'
[Desktop Entry]
Name=Missing Wayland
Exec=no-such-wl-cmd
EOF
  printf '#!/bin/bash\nexec my-way\n' >"$ls_json_home/.config/lightxdm/.wayland-session-my-way"
  chmod 755 "$ls_json_home/.config/lightxdm/.wayland-session-my-way"
  ln -s missing "$ls_json_home/.config/lightxdm/.wayland-session-i3-custom"

  cat >"$ls_json_dir/xdg_data/wayland-sessions/xdg-sway.desktop" <<'EOF'
[Desktop Entry]
Name=XDG Sway
Exec=my-xdg-sway
DesktopNames=sway
EOF
  cat >"$ls_json_home/.local/share/wayland-sessions/home-sway.desktop" <<'EOF'
[Desktop Entry]
Name=Home Local Sway
Exec=my-xdg-sway
DesktopNames=sway
EOF

  ls_json_ok=1
  ls_json_report=""

  if [[ "$help_ls_out" != *"--list-sessions [--json]"* || "$help_ls_out" != *"--list-sessions, --check-keyring, or --verify-session"* ]]; then
    ls_json_ok=0
    ls_json_report+=" [help missing --list-sessions --json]"
  fi
  # --verify-session's help names all six checks, the systemd user activation display included.
  if [[ "$help_ls_out" != *"systemd user activation display"* ]]; then
    ls_json_ok=0
    ls_json_report+=" [help missing the activation display check]"
  fi

  # Empty isolated --list-sessions --json
  : >"$STUB_LOG"
  set +e
  empty_ls_js_out="$(HOME="$ls_json_home" XSESSIONS_DIR="$ls_json_dir/missing_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/empty_w" USER_XSESSIONS_DIR="" USER_WAYLAND_SESSIONS_DIR="" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/empty.err")"
  empty_ls_js_rc=$?
  set -e
  if [[ $empty_ls_js_rc -ne 0 || -s "$ls_json_dir/empty.err" || -s "$STUB_LOG" ]] ||
    ! JSON_OUT="$empty_ls_js_out" python3 - "$ls_json_dir" <<'PY'
import json, os, sys
ls_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "list-sessions"
assert d["count"] == 0
assert d["ready_count"] == 0
assert d["sessions"] == []
assert d["warnings"] == []
assert d["directories"] == [
    {"session_type": "x11", "scope": "system", "path": os.path.join(ls_dir, "missing_x"), "exists": False, "readable": False},
    {"session_type": "wayland", "scope": "system", "path": os.path.join(ls_dir, "empty_w"), "exists": True, "readable": True},
]
PY
  then
    ls_json_ok=0
    ls_json_report+=" [empty json: rc=$empty_ls_js_rc err=$(cat "$ls_json_dir/empty.err") out=$empty_ls_js_out]"
  fi

  # Rich system + user XDG prose & JSON output under tr_TR.UTF-8 + tricky HOME
  : >"$STUB_LOG"
  set +e
  rich_ls_prose="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/sys_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/sys_w" USER_XSESSIONS_DIR="$ls_json_dir/user_x" USER_WAYLAND_SESSIONS_DIR="$ls_json_dir/user_w" env "${tr_locale_env[@]}" bash "$REPO_ROOT/install.sh" --list-sessions 2>"$ls_json_dir/prose.err")"
  rich_ls_prose_rc=$?
  rich_ls_js_out="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/sys_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/sys_w" USER_XSESSIONS_DIR="$ls_json_dir/user_x" USER_WAYLAND_SESSIONS_DIR="$ls_json_dir/user_w" env "${tr_locale_env[@]}" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/rich.err")"
  rich_ls_js_rc=$?
  set -e
  if [[ $rich_ls_prose_rc -ne 0 || -s "$ls_json_dir/prose.err" ||
    "$rich_ls_prose" != *"— ready; built-in: --de i3; desktop: i3; scope: user; other template exists: $ls_json_home/.config/lightxdm/.wayland-session-i3-custom"$'\n'"  install: $CMD_INSTALL --de i3"$'\n'* ||
    "$rich_ls_prose" != *"; scope: user; template exists: $ls_json_home/.config/lightxdm/.wayland-session-my-way"* || "$rich_ls_prose" == *"Hidden Entry"* || "$rich_ls_prose" == *"NoDisplay Entry"* ]]; then
    ls_json_ok=0
    ls_json_report+=" [rich user prose: rc=$rich_ls_prose_rc err=$(cat "$ls_json_dir/prose.err") out=$rich_ls_prose]"
  fi
  if [[ $rich_ls_js_rc -ne 0 || -s "$ls_json_dir/rich.err" || -s "$STUB_LOG" ]] ||
    ! JSON_OUT="$rich_ls_js_out" python3 - "$ls_json_dir" "$ls_json_home" "$ls_json_dir/roundtrip.cmds" <<'PY'
import json, os, shlex, sys
ls_dir, ls_home, cmd_file = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "list-sessions"
assert d["count"] == 5, d
assert d["ready_count"] == 3, d
assert len(d["warnings"]) == 1 and "possible session ID collision for my-way" in d["warnings"][0], d["warnings"]
by_file = {item["file"]: item for item in d["sessions"]}
assert len(by_file) == 5

ob = by_file[os.path.join(ls_dir, "sys_x/openbox.desktop")]
assert ob["session_type"] == "x11" and ob["scope"] == "system"
assert ob["valid"] is True and ob["ready"] is True and ob["status"] == "ready"
assert ob["exec"] == "openbox --sm-disable" and ob["desktop_names"] == "OPENBOX"
assert ob["builtin_id"] is None and ob["suggested_id"] == "openbox"
assert ob["template_exists"] is False
assert "--init-template --de openbox --from-session" in ob["suggested_init_command"]
assert "--install-session" in ob["suggested_install_command"]

i3u = by_file[os.path.join(ls_dir, "user_x/I3.desktop")]
assert i3u["session_type"] == "x11" and i3u["scope"] == "user"
assert i3u["ready"] is True and i3u["builtin_id"] == "i3" and i3u["suggested_id"] == "i3-custom"
assert i3u["other_template_path"] == os.path.join(ls_home, ".config/lightxdm/.wayland-session-i3-custom")
assert i3u["suggested_init_command"] is None and i3u["suggested_install_command"] is None

badf = by_file[os.path.join(ls_dir, "user_x/bad-field.desktop")]
assert badf["valid"] is False and badf["ready"] is False and badf["status"] == "unsupported"
assert badf["error"] and badf["suggested_init_command"] is None and badf["suggested_install_command"] is None

mw = by_file[os.path.join(ls_dir, "user_w/my-way.desktop")]
assert mw["session_type"] == "wayland" and mw["scope"] == "user"
assert mw["name"] == 'My "Way" Session' and mw["desktop_names"] == "MyWay"
assert mw["template_path"] == os.path.join(ls_home, ".config/lightxdm/.wayland-session-my-way")
assert mw["template_exists"] is True
assert mw["suggested_init_command"] is None and "--wayland" in mw["suggested_install_command"]

mwl = by_file[os.path.join(ls_dir, "user_w/missing-wl.desktop")]
assert mwl["valid"] is True and mwl["ready"] is False and mwl["status"] == "unavailable"
assert mwl["missing_command"] == "no-such-wl-cmd"
assert mwl["suggested_init_command"] is None and mwl["suggested_install_command"] is None

with open(cmd_file + ".init", "w", encoding="utf-8") as f:
    for tok in shlex.split(ob["suggested_init_command"]):
        f.write(tok + "\n")
with open(cmd_file + ".inst", "w", encoding="utf-8") as f:
    for tok in shlex.split(mw["suggested_install_command"]) + ["--dry-run"]:
        f.write(tok + "\n")
PY
  then
    ls_json_ok=0
    ls_json_report+=" [rich user json: rc=$rich_ls_js_rc err=$(cat "$ls_json_dir/rich.err") out=$rich_ls_js_out]"
  else
    mapfile -t rt_init_argv <"$ls_json_dir/roundtrip.cmds.init"
    mapfile -t rt_inst_argv <"$ls_json_dir/roundtrip.cmds.inst"
    rt_home="$ls_json_dir/rt_home"
    mkdir -p "$rt_home"
    set +e
    rt_init_out="$(env HOME="$rt_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" "${rt_init_argv[@]}" 2>&1)"
    rt_init_rc=$?
    rt_inst_out="$(env HOME="$ls_json_home" XDG_STATE_HOME="$ls_json_home/.local/state" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" LOGIN_FILE="$ls_json_dir/etc/login" PAM_KEYRING_STATE="$ls_json_dir/etc/pam-keyring" PAM_LOGIN_BASE_STATE="$ls_json_dir/etc/pam-login-base" GNOME_SESSION_TYPE_DEST="$ls_json_dir/etc/gnome-session-type.conf" DM_STATE_FILE="$ls_json_dir/etc/disabled-dm" AUTOLOGIN_DROPIN_DIR="$ls_json_dir/getty" "${rt_inst_argv[@]}" 2>&1)"
    rt_inst_rc=$?
    set -e
    if [[ $rt_init_rc -ne 0 || ! -x "$rt_home/.config/lightxdm/.xinitrc-openbox" ||
      $rt_inst_rc -ne 0 || "$rt_inst_out" != *"Session entry:"* || "$rt_inst_out" != *"template=reuse "* ]]; then
      ls_json_ok=0
      ls_json_report+=" [roundtrip failed: init_rc=$rt_init_rc init_out=[$rt_init_out] inst_rc=$rt_inst_rc inst_out=[$rt_inst_out]]"
    fi
  fi

  # Real un-isolated XDG_DATA_HOME and $HOME/.local/share discovery
  set +e
  xdg_ls_js_out="$(env -u SESSION_ROOT -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR HOME="$ls_json_home" XDG_DATA_HOME="$ls_json_dir/xdg_data" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/xdg.err")"
  xdg_ls_js_rc=$?
  default_xdg_js_out="$(env -u SESSION_ROOT -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR -u XDG_DATA_HOME HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/default_xdg.err")"
  default_xdg_js_rc=$?
  set -e
  if [[ $xdg_ls_js_rc -ne 0 || -s "$ls_json_dir/xdg.err" ]] ||
    ! JSON_OUT="$xdg_ls_js_out" python3 - "$ls_json_dir" <<'PY'
import json, os, sys
ls_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
xdg_x = os.path.join(ls_dir, "xdg_data/xsessions")
xdg_w = os.path.join(ls_dir, "xdg_data/wayland-sessions")
dirs = {(x["scope"], x["path"]) for x in d["directories"]}
assert ("user", xdg_x) in dirs and ("user", xdg_w) in dirs, dirs
target = os.path.join(xdg_w, "xdg-sway.desktop")
matches = [s for s in d["sessions"] if s["file"] == target]
assert len(matches) == 1 and matches[0]["scope"] == "user" and matches[0]["ready"] is True, matches
PY
  then
    ls_json_ok=0
    ls_json_report+=" [xdg_data_home auto discovery: rc=$xdg_ls_js_rc err=$(cat "$ls_json_dir/xdg.err") out=$xdg_ls_js_out]"
  fi
  if [[ $default_xdg_js_rc -ne 0 || -s "$ls_json_dir/default_xdg.err" ]] ||
    ! JSON_OUT="$default_xdg_js_out" python3 - "$ls_json_home" <<'PY'
import json, os, sys
ls_home = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
target = os.path.join(ls_home, ".local/share/wayland-sessions/home-sway.desktop")
matches = [s for s in d["sessions"] if s["file"] == target]
assert len(matches) == 1 and matches[0]["scope"] == "user" and matches[0]["ready"] is True, matches
PY
  then
    ls_json_ok=0
    ls_json_report+=" [home .local/share fallback: rc=$default_xdg_js_rc err=$(cat "$ls_json_dir/default_xdg.err") out=$default_xdg_js_out]"
  fi

  # Trailing slashes are stripped before dedup/formatting and relative XDG_DATA_HOME is ignored per XDG spec
  set +e
  slash_dedup_out="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/sys_x///" WAYLAND_SESSIONS_DIR="$ls_json_dir/sys_w/" USER_XSESSIONS_DIR="$ls_json_dir/sys_x/" USER_WAYLAND_SESSIONS_DIR="$ls_json_dir/user_w///" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/slash.err")"
  slash_dedup_rc=$?
  rel_xdg_out="$(env -u SESSION_ROOT -u XSESSIONS_DIR -u WAYLAND_SESSIONS_DIR -u USER_XSESSIONS_DIR -u USER_WAYLAND_SESSIONS_DIR HOME="$ls_json_home/" XDG_DATA_HOME="relative/xdg" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/rel_xdg.err")"
  rel_xdg_rc=$?
  set -e
  if [[ $slash_dedup_rc -ne 0 || -s "$ls_json_dir/slash.err" ]] ||
    ! JSON_OUT="$slash_dedup_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - "$ls_json_dir" <<'PY'
import json, os, sys
ls_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
expected = [
    ("x11", "system", os.path.join(ls_dir, "sys_x")),
    ("wayland", "system", os.path.join(ls_dir, "sys_w")),
    ("wayland", "user", os.path.join(ls_dir, "user_w")),
]
got = [(x["session_type"], x["scope"], x["path"]) for x in d["directories"]]
assert got == expected, got
assert all("//" not in s["file"] for s in d["sessions"]), d["sessions"]
assert len([s for s in d["sessions"] if s["file"].endswith("/openbox.desktop")]) == 1, d["sessions"]
PY
  then
    ls_json_ok=0
    ls_json_report+=" [slash dedup: rc=$slash_dedup_rc err=$(cat "$ls_json_dir/slash.err") out=$slash_dedup_out]"
  fi
  if [[ $rel_xdg_rc -ne 0 || -s "$ls_json_dir/rel_xdg.err" ]] ||
    ! JSON_OUT="$rel_xdg_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - "$ls_json_home" <<'PY'
import json, os, sys
ls_home = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
dirs = {(x["scope"], x["path"]) for x in d["directories"]}
assert ("user", os.path.join(ls_home, ".local/share/wayland-sessions")) in dirs, dirs
assert not any("relative/xdg" in x["path"] for x in d["directories"]), dirs
target = os.path.join(ls_home, ".local/share/wayland-sessions/home-sway.desktop")
assert any(s["file"] == target for s in d["sessions"]), d["sessions"]
PY
  then
    ls_json_ok=0
    ls_json_report+=" [relative xdg fallback: rc=$rel_xdg_rc err=$(cat "$ls_json_dir/rel_xdg.err") out=$rel_xdg_out]"
  fi

  # Unreadable user directory emits structured JSON warning with empty stderr
  if [[ $EUID -ne 0 ]]; then
    mkdir -p "$ls_json_dir/priv_user_x"
    chmod 000 "$ls_json_dir/priv_user_x"
    set +e
    priv_js_out="$(HOME="$ls_json_home" PATH="$ls_json_dir/bin:$STUB_BIN:$PATH" XSESSIONS_DIR="$ls_json_dir/empty_x" WAYLAND_SESSIONS_DIR="$ls_json_dir/empty_w" USER_XSESSIONS_DIR="$ls_json_dir/priv_user_x" USER_WAYLAND_SESSIONS_DIR="" bash "$REPO_ROOT/install.sh" --list-sessions --json 2>"$ls_json_dir/priv.err")"
    priv_js_rc=$?
    set -e
    chmod 755 "$ls_json_dir/priv_user_x"
    if [[ $priv_js_rc -ne 0 || -s "$ls_json_dir/priv.err" ]] ||
      ! JSON_OUT="$priv_js_out" python3 - "$ls_json_dir" <<'PY'
import json, os, sys
ls_dir = sys.argv[1]
d = json.loads(os.environ["JSON_OUT"])
px = os.path.join(ls_dir, "priv_user_x")
assert d["warnings"] == [f"cannot read session directory {px}."], d["warnings"]
assert any(x["path"] == px and x["scope"] == "user" and x["exists"] is True and x["readable"] is False for x in d["directories"]), d["directories"]
PY
    then
      ls_json_ok=0
      ls_json_report+=" [unreadable user json: rc=$priv_js_rc err=$(cat "$ls_json_dir/priv.err") out=$priv_js_out]"
    fi
  fi

  if [[ $ls_json_ok -eq 1 ]]; then
    pass "install.sh --list-sessions discovers user XDG directories and emits valid --json without sudo or side effects"
  else
    fail "install.sh --list-sessions user XDG/--json:$ls_json_report"
  fi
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
  if [[ $empty_js_rc -ne 0 || -s "$js_dir/empty.err" || -s "$STUB_LOG" ]] ||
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
assert d["autologin"] == {"state": "disabled", "user": None, "file": None, "warnings": [], "notes": []}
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
auth       optional   pam_gnome_keyring.so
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
missing-trigger|printf '%s\n' 'then exec startx; do xinit' # && ~/.wayland-session
missing-trigger|/usr/bin/printf '%s\n' startx
missing-trigger|command echo 'run xinit from TTY1'
missing-trigger|command -v startx || echo try xinit
missing-trigger|startxfce4
missing-trigger|alias sx=startx
ambiguous|eval "$launcher"; exec startx
ambiguous|/bin/sh -c 'exec xinit'
ambiguous|command=$(echo ready; startx)
ambiguous|case "$TERM" in startx ) echo ready ;; esac
EOF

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

# --- install.sh --shell-snippet ---
snippet_test_dir="$TMP_DIR/shell_snippet_test"
snippet_home="$snippet_test_dir/home"
snippet_bin="$snippet_test_dir/bin"
mkdir -p "$snippet_home" "$snippet_bin"
snippet_err="$snippet_test_dir/err"
# A parser regression that falls through to the install flow meets the STUB_BIN stubs, never the
# host's sudo, pacman or systemctl; this sudo and those stubs log to snippet_log.
snippet_log="$snippet_test_dir/stub.log"
cat >"$snippet_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"
exit 1
EOF
chmod +x "$snippet_bin/sudo"
: >"$snippet_log"

snippet_mismatch=0
for sh_name in zsh fish; do
  awk -v fence="\`\`\`$sh_name" '$0 == fence { in_snippet = 1; next } in_snippet && $0 == "```" { exit } in_snippet { print }' \
    "$REPO_ROOT/docs/startx-autologin.md" >"$snippet_test_dir/doc_$sh_name"
  sh_out="$snippet_test_dir/cli_$sh_name"
  sh_rc=0
  HOME="$snippet_home" STUB_LOG="$snippet_log" PATH="$snippet_bin:$STUB_BIN:/usr/bin:/bin" bash "$REPO_ROOT/install.sh" --shell-snippet "$sh_name" >"$sh_out" 2>"$snippet_err" || sh_rc=$?
  if [[ $sh_rc -ne 0 ]] || [[ -s "$snippet_err" ]] || ! cmp -s "$sh_out" "$snippet_test_dir/doc_$sh_name"; then
    snippet_mismatch=1
    fail "install.sh --shell-snippet $sh_name mismatch (rc=$sh_rc, err=$(<"$snippet_err"))"
  fi
done
if [[ -n "$(ls -A "$snippet_home")" ]]; then
  fail "install.sh --shell-snippet wrote files to HOME"
elif [[ -s "$snippet_log" ]]; then
  fail "install.sh --shell-snippet zsh/fish ran stubs: $(<"$snippet_log")"
elif [[ $snippet_mismatch -eq 0 ]]; then
  pass "install.sh --shell-snippet zsh/fish matches docs/startx-autologin.md cleanly without sudo or side effects"
fi

snippet_bad_ok=1
: >"$snippet_log"
for bad_args in \
  "--shell-snippet" \
  "--shell-snippet bash" \
  "--shell-snippet --status" \
  "--shell-snippet zsh --dry-run" \
  "--status --shell-snippet zsh" \
  "--list-sessions --shell-snippet fish"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  if HOME="$snippet_home" STUB_LOG="$snippet_log" PATH="$snippet_bin:$STUB_BIN:/usr/bin:/bin" bash "$REPO_ROOT/install.sh" $bad_args >/dev/null 2>&1; then
    fail "install.sh $bad_args unexpectedly succeeded"
    snippet_bad_ok=0
  fi
  if [[ -s "$snippet_log" ]]; then
    fail "install.sh $bad_args ran stubs: $(<"$snippet_log")"
    : >"$snippet_log"
    snippet_bad_ok=0
  fi
done
if [[ $snippet_bad_ok -eq 1 ]]; then
  pass "install.sh --shell-snippet rejects missing, unsupported, and combined options"
fi

# --- install.sh --preflight ---
preflight_dir="$TMP_DIR/preflight_test"
preflight_home="$preflight_dir/home"
preflight_bin="$preflight_dir/bin"
preflight_log="$preflight_dir/sudo.log"
preflight_dm_dir="$preflight_dir/systemd"
preflight_pacman_db="$preflight_dir/pacman_db"
preflight_session_root="$preflight_dir/session_root"
mkdir -p "$preflight_home" "$preflight_bin" "$preflight_dm_dir" "$preflight_pacman_db/sync" \
  "$preflight_session_root/usr/share/xsessions" "$preflight_session_root/usr/share/wayland-sessions"
touch "$preflight_pacman_db/sync/core.db"
# bash: the gate's syntax check of an existing custom session template runs it from PATH.
for core_cmd in cut dirname grep readlink stat date find uname bash; do
  ln -sf "$(command -v "$core_cmd")" "$preflight_bin/$core_cmd"
done
cat >"$preflight_bin/id" <<'EOF'
#!/bin/sh
case "${1:-}" in
  -un) echo testuser ;;
  -nG) echo "${PREFLIGHT_GROUPS:-testuser wheel}" ;;
  *) echo 1000 ;;
esac
EOF
cat >"$preflight_bin/getent" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "passwd" ]; then
  echo "testuser:x:1000:1000::/home/testuser:${PREFLIGHT_SHELL:-/bin/bash}"
fi
EOF
cat >"$preflight_bin/sudo" <<EOF
#!/bin/sh
echo "sudo \$*" >>"$preflight_log"
exit 99
EOF
cat >"$preflight_bin/pacman" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-T" ] && [ -n "${PREFLIGHT_PKG:-}" ] && [ "${3:-}" = "$PREFLIGHT_PKG" ]; then
  exit 0
fi
exit 1
EOF
cat >"$preflight_bin/systemctl" <<'EOF'
#!/bin/sh
case "${1:-}" in
  is-enabled)
    case "${2:-}" in
      getty@tty1.service)
        echo "${PREFLIGHT_GETTY:-enabled}"
        [ "${PREFLIGHT_GETTY:-enabled}" = "enabled" ]
        ;;
      "${PREFLIGHT_DM:-}" )
        if [ -n "${PREFLIGHT_DM:-}" ]; then
          echo "${PREFLIGHT_DM_STATE:-enabled}"
          [ "${PREFLIGHT_DM_STATE:-enabled}" = enabled ]
          exit
        fi
        echo disabled
        exit 1
        ;;
      *)
        echo disabled
        exit 1
        ;;
    esac
    ;;
  list-unit-files)
    if [ -n "${PREFLIGHT_DM:-}" ]; then
      printf '%s enabled -\n' "$PREFLIGHT_DM"
    fi
    ;;
esac
EOF
cat >"$preflight_bin/locale" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-a" ]; then
  if [ -n "${PREFLIGHT_LOCALE_A:-}" ]; then
    printf '%s\n' "$PREFLIGHT_LOCALE_A"
  else
    printf 'C\nC.utf8\nPOSIX\nen_US.utf8\ntr_TR.utf8\n'
  fi
  exit 0
fi
exit 1
EOF
chmod +x "$preflight_bin"/{id,getent,sudo,pacman,systemctl,locale}

preflight_bash="$(command -v bash)"
preflight_env=(
  SESSION_ROOT="$preflight_session_root"
  DISPLAY_MANAGER_LINK="$preflight_dm_dir/display-manager.service"
  AUTOLOGIN_DROPIN_DIR="$preflight_dm_dir/getty@tty1.service.d"
  LOGIN_FILE="$preflight_dir/login"
  DM_STATE_FILE="$preflight_dir/missing-dm-state"
  PAM_KEYRING_STATE="$preflight_dir/missing-pam-keyring"
  PACMAN_DB_DIR="$preflight_pacman_db"
  KERNEL_MODULES_DIR="$KERNEL_MODULES_DIR"
  LOCALE_CONF="$LOCALE_CONF"
  NVIDIA_DRM_MODESET="$NVIDIA_DRM_MODESET"
  SDDM_CONF_DIRS="$SDDM_CONF_DIRS"
  SDDM_CONF="$SDDM_CONF"
  LIGHTDM_CONF_DIRS="$LIGHTDM_CONF_DIRS"
  LIGHTDM_CONF="$LIGHTDM_CONF"
  GDM_CUSTOM_CONF="$GDM_CUSTOM_CONF"
  LXDM_CONF="$LXDM_CONF"
  KBD_MODEL_MAP="$KBD_MODEL_MAP"
  VCONSOLE_CONF=/nonexistent
  X11_KEYBOARD_CONF=/nonexistent
  KXKB_CONF=/nonexistent
  GSETTINGS_BIN=/nonexistent
  LIGHT_LOCKER_BIN=/nonexistent
  XFCE_KEYBOARD_CONF=/nonexistent
  LXQT_KEYBOARD_CONF=/nonexistent
  SWAY_CONF=/nonexistent
  HYPRLAND_CONF=/nonexistent
)
preflight_ok=1
preflight_report=""
set +e
pf_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_out" != *"Preflight: PASS"* || "$pf_out" != *"User/sudo: ok (testuser, sudo available)"* ||
  "$pf_out" != *"Display managers: lightdm enabled"* || "$pf_out" != *"--shell-snippet zsh >> ~/.zprofile"* ||
  "$pf_out" != *"Detected desktop(s): xfce"* || "$pf_out" != *"--dry-run --de xfce"* ||
  -s "$preflight_log" || -n "$(ls -A "$preflight_home")" ]]; then
  preflight_ok=0
  preflight_report+=" [ready zsh/xfce rc=$pf_rc out=$pf_out]"
fi

set +e
pf_unknown="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_unknown" != *"Preflight: PASS"* || "$pf_unknown" != *"Login shell: ok (/bin/bash"* ||
  "$pf_unknown" != *"Detected desktop(s): none installed"* || "$pf_unknown" != *"--list-sessions"* ]]; then
  preflight_ok=0
  preflight_report+=" [bash/unknown rc=$pf_rc out=$pf_unknown]"
fi

# Outside wheel, sudoers may still grant sudo; the installer lets sudo -v decide, so preflight stays ok.
set +e
pf_nowheel="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GROUPS="testuser users" "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_nowheel" != *"User/sudo: ok (testuser, sudo available; not in wheel; sudo must be granted another way)"* ||
  "$pf_nowheel" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [not in wheel rc=$pf_rc out=$pf_nowheel]"
fi

set +e
pf_masked="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GETTY=masked PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_masked" != *"getty@tty1.service: FAIL (masked"* ||
  "$pf_masked" != *"Detected desktop(s): xfce"* || "$pf_masked" == *"Next step:"* ||
  "$pf_masked" != *"Preflight: FAIL (1 blocker(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [masked getty rc=$pf_rc out=$pf_masked]"
fi

set +e
pf_disabled="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GETTY=disabled PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_disabled" != *"getty@tty1.service: FAIL (disabled — enable with: sudo systemctl enable getty@tty1.service)"* ||
  "$pf_disabled" != *"Detected desktop(s): xfce"* || "$pf_disabled" == *"Next step:"* ||
  "$pf_disabled" != *"Preflight: FAIL (1 blocker(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [disabled getty rc=$pf_rc out=$pf_disabled]"
fi

# A non-empty regular display-manager.service is a unit of its own that graphical.target starts next to TTY1: a
# blocker naming it and the move-aside remedy, with no display manager id added; an empty one is systemd's mask.
printf '[Service]\nExecStart=/usr/bin/true\n' >"$preflight_dm_dir/display-manager.service"
printf -v pf_dm_remedy 'sudo mv -T --backup=numbered -- %q %q && sudo systemctl daemon-reload' \
  "$preflight_dm_dir/display-manager.service" "$preflight_dm_dir/display-manager.service.lightxdm-moved"
set +e
pf_dm_unit="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
pf_dm_unit_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_dm_unit.err")"
pf_js_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_dm_unit" != *"Display managers: FAIL ($preflight_dm_dir/display-manager.service "*" — move it aside with: $pf_dm_remedy)"* ||
  "$pf_dm_unit" == *"Next step:"* || "$pf_dm_unit" != *"Preflight: FAIL (1 blocker(s)"* || $pf_js_rc -ne 1 ||
  -s "$preflight_dir/js_dm_unit.err" ]] ||
  ! JSON_OUT="$pf_dm_unit_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["blockers"] == 1 and d["enabled_display_managers"] == [], d
assert {c["name"]: c for c in d["checks"]}["Display managers"]["status"] == "fail", d
PY
then
  preflight_ok=0
  preflight_report+=" [display-manager.service unit rc=$pf_rc/$pf_js_rc out=$pf_dm_unit json=$pf_dm_unit_js err=$(<"$preflight_dir/js_dm_unit.err")]"
fi
: >"$preflight_dm_dir/display-manager.service"
set +e
pf_dm_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_dm_empty" != *"Display managers: ok (none enabled)"* || "$pf_dm_empty" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [empty display-manager.service rc=$pf_rc out=$pf_dm_empty]"
fi
# The usual alias, a symlink to a non-empty unit in the unit path, stays a display manager the install disables: no
# blocker.
printf '[Service]\nExecStart=/usr/bin/true\n[Install]\nAlias=display-manager.service\n' >"$preflight_dir/sddm.service"
ln -sf "$preflight_dir/sddm.service" "$preflight_dm_dir/display-manager.service"
set +e
pf_dm_alias="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=sddm.service SYSTEMD_UNIT_DIRS="$preflight_dir" "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_dm_alias" != *"Display managers: sddm enabled (install will disable cleanly; uninstall restores)"* ||
  "$pf_dm_alias" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [display-manager.service alias rc=$pf_rc out=$pf_dm_alias]"
fi
rm -f -- "$preflight_dm_dir/display-manager.service" "$preflight_dir/sddm.service"
# A link to a non-empty unit that is not enabled (systemctl is-enabled reports it indirect) is a blocker naming the
# link's target, with the move-aside remedy, when systemd starts that unit. systemd reads the link by its own target,
# with the directories on its way resolved and its last component kept (the harness resolves TMP_DIR, as the unit path
# is compared unresolved): out of the unit path ($preflight_dm_dir and units here), also
# through a directory link out of it (custom), the link is a linked unit file, started whatever the target is named and
# however a unit of that name is masked (sddm.service masked for this boot only); in it, also through a directory link
# into it (lib-link), an alias resolved by name (also through cage.service's own link out of the path, and when the link
# dangles by path), unless that name is masked or a template. A runtime mask is gone at the next boot: a unit whose
# file declares Alias=display-manager.service (units/sddm.service) is a blocker with the unmask --runtime remedy, which
# makes it an enabled unit the install disables and uninstall restores, any other one (units/kiosk.service) with the
# move. The enabled alias above is today's disable path, and so is a link through another alias (alias.service) to an
# enabled unit, by the name detect_enabled_dms lists.
mkdir -p "$preflight_dir/units" "$preflight_dir/opt-units"
for pf_dm_file in kiosk.service kiosk.unit ly@.service cage.conf units/kiosk.service units/ly@.service units/real.service \
  opt-units/cage-kiosk.service; do
  printf '[Service]\nExecStart=/usr/bin/cage -- foot\n' >"$preflight_dir/$pf_dm_file"
done
for pf_dm_file in sddm.service units/sddm.service; do
  printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$preflight_dir/$pf_dm_file"
done
ln -s -- "$preflight_dir/cage.conf" "$preflight_dm_dir/cage.service"
ln -s -- "$preflight_dir/units/real.service" "$preflight_dm_dir/alias.service"
ln -s -- "$preflight_dir/opt-units" "$preflight_dm_dir/custom"
ln -s -- units "$preflight_dir/lib-link"
for pf_dm_row in ../kiosk.unit:indirect:fail "$preflight_dir/ly@.service:indirect:fail" \
  "$preflight_dir/kiosk.service:masked:fail" cage.service:indirect:fail kiosk.service:indirect:fail \
  "$preflight_dir/units/kiosk.service:masked-runtime:fail" "$preflight_dir/units/kiosk.service:masked:ok" \
  "$preflight_dir/units/ly@.service:indirect:ok" alias.service:enabled:enabled:real.service \
  custom/cage-kiosk.service:indirect:fail "$preflight_dir/lib-link/kiosk.service:masked:ok" \
  "$preflight_dir/units/sddm.service:masked-runtime:unmask" "$preflight_dir/sddm.service:masked-runtime:fail"; do
  IFS=: read -r pf_dm_target pf_dm_state pf_dm_want pf_dm_unit <<<"$pf_dm_row"
  ln -sfn -- "$pf_dm_target" "$preflight_dm_dir/display-manager.service"
  set +e
  pf_dm_link="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="${pf_dm_unit:-${pf_dm_target##*/}}" PREFLIGHT_DM_STATE="$pf_dm_state" \
    SYSTEMD_UNIT_DIRS="$preflight_dm_dir:$preflight_dir/units" "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_rc=$?
  set -e
  # Named as the code resolves it: the parent with readlink -m, the last component kept.
  pf_dm_named="$pf_dm_target"
  [[ "$pf_dm_named" == /* ]] || pf_dm_named="$preflight_dm_dir/$pf_dm_named"
  pf_dm_named="$(readlink -m -- "${pf_dm_named%/*}")/${pf_dm_named##*/}"
  pf_dm_rc=0 pf_dm_check="Display managers: ok (none enabled)" pf_dm_verdict="Preflight: PASS"
  if [[ "$pf_dm_want" == fail ]]; then
    pf_dm_rc=1 pf_dm_verdict="Preflight: FAIL (1 blocker(s)"
    pf_dm_check="Display managers: FAIL ($preflight_dm_dir/display-manager.service links to $pf_dm_named, which is not enabled as a display manager but which graphical.target still starts at boot next to TTY1 — move it aside with: $pf_dm_remedy)"
  elif [[ "$pf_dm_want" == unmask ]]; then
    pf_dm_rc=1 pf_dm_verdict="Preflight: FAIL (1 blocker(s)"
    pf_dm_check="Display managers: FAIL ($preflight_dm_dir/display-manager.service links to ${pf_dm_named##*/}, which is masked for this boot only and starts again at the next boot — unmask it with: sudo systemctl unmask --runtime ${pf_dm_named##*/} (or reboot without systemd.mask=${pf_dm_named##*/}))"
  elif [[ "$pf_dm_want" == enabled ]]; then
    pf_dm_check="Display managers: ${pf_dm_unit%.service} enabled (install will disable cleanly; uninstall restores)"
  fi
  if [[ $pf_rc -ne $pf_dm_rc || "$pf_dm_link" != *"$pf_dm_check"* || "$pf_dm_link" != *"$pf_dm_verdict"* ]]; then
    preflight_ok=0
    preflight_report+=" [display-manager.service link $pf_dm_row rc=$pf_rc out=$pf_dm_link]"
  fi
done
# A link that disabling sddm.service would delete for good, one uninstall.sh could not link back, is a blocker with the
# move while that unit is enabled: next to the stock units/sddm.service, (a) a link out of the unit path to the copy
# sddm.service. A linked unit file systemctl link can put back is the install's to disable and link back, so a link to
# it stays a display manager the install disables: (b) one to sddm.service in the unit path, a linked unit file whose
# target is that copy, and (c) one straight to that target; (d), (b) masked for this boot only, is a blocker with the
# unmask, which makes it (b). So does a link out of the unit path to the stock file itself, judged by the unit it
# resolves to: (same) opt-units/sddm.service links back to it, (relay) so does relay/display.service, named otherwise.
ln -s -- "$preflight_dir/units/sddm.service" "$preflight_dir/opt-units/sddm.service"
mkdir -p "$preflight_dir/relay"
ln -s -- "$preflight_dir/units/sddm.service" "$preflight_dir/relay/display.service"
for pf_dm_row in a:enabled b:enabled c:enabled d:masked-runtime same:enabled relay:enabled; do
  IFS=: read -r pf_dm_layout pf_dm_state <<<"$pf_dm_row"
  rm -f -- "$preflight_dm_dir/sddm.service"
  [[ "$pf_dm_layout" != [bcd] ]] || ln -s -- "$preflight_dir/sddm.service" "$preflight_dm_dir/sddm.service"
  case "$pf_dm_layout" in
    [ac]) pf_dm_target="$preflight_dir/sddm.service" ;;
    [bd]) pf_dm_target="$preflight_dm_dir/sddm.service" ;;
    same) pf_dm_target="$preflight_dir/opt-units/sddm.service" ;;
    relay) pf_dm_target="$preflight_dir/relay/display.service" ;;
  esac
  ln -sfn -- "$pf_dm_target" "$preflight_dm_dir/display-manager.service"
  set +e
  pf_dm_link="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=sddm.service PREFLIGHT_DM_STATE="$pf_dm_state" \
    SYSTEMD_UNIT_DIRS="$preflight_dm_dir:$preflight_dir/units" "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_rc=$?
  set -e
  pf_dm_rc=0 pf_dm_verdict="Preflight: PASS"
  pf_dm_check="Display managers: sddm enabled (install will disable cleanly; uninstall restores)"
  if [[ "$pf_dm_layout" == a ]]; then
    pf_dm_rc=1 pf_dm_verdict="Preflight: FAIL (1 blocker(s)"
    pf_dm_check="Display managers: FAIL ($preflight_dm_dir/display-manager.service links to $preflight_dir/sddm.service, a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1 — move it aside with: $pf_dm_remedy)"
  elif [[ "$pf_dm_layout" == d ]]; then
    pf_dm_rc=1 pf_dm_verdict="Preflight: FAIL (1 blocker(s)"
    pf_dm_check="Display managers: FAIL ($preflight_dm_dir/display-manager.service links to sddm.service, which is masked for this boot only and starts again at the next boot — unmask it with: sudo systemctl unmask --runtime sddm.service (or reboot without systemd.mask=sddm.service))"
  fi
  if [[ $pf_rc -ne $pf_dm_rc || "$pf_dm_link" != *"$pf_dm_check"* || "$pf_dm_link" != *"$pf_dm_verdict"* ]]; then
    preflight_ok=0
    preflight_report+=" [display-manager.service link $pf_dm_row rc=$pf_rc out=$pf_dm_link]"
  fi
done
# With no display-manager.service, an enabled sddm.service whose linked unit file systemctl link cannot put back (its
# target, chain/sddm.service, is itself a link) blocks the handover before the disable.
rm -f -- "$preflight_dm_dir/display-manager.service"
mkdir -p "$preflight_dir/chain"
ln -s -- "$preflight_dir/sddm.service" "$preflight_dir/chain/sddm.service"
ln -s -- "$preflight_dir/chain/sddm.service" "$preflight_dm_dir/sddm.service"
set +e
pf_dm_link="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=sddm.service SYSTEMD_UNIT_DIRS="$preflight_dm_dir:$preflight_dir/units" \
  "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_dm_link" != *"Preflight: FAIL (1 blocker(s)"* ||
  "$pf_dm_link" != *"Display managers: FAIL (disabling sddm.service deletes $preflight_dm_dir/sddm.service -> $preflight_dir/chain/sddm.service for good, which systemctl link cannot restore)"* ]]; then
  preflight_ok=0
  preflight_report+=" [chained linked unit file rc=$pf_rc out=$pf_dm_link]"
fi
# An enabled linked unit file named display-manager.service itself (systemctl enable /path/display-manager.service) is
# a blocker with the move: graphical.target starts it by that name, so linked back after the disable it would start
# again.
mkdir -p "$preflight_dir/kiosk"
printf '[Service]\nExecStart=/usr/bin/kiosk\n[Install]\nWantedBy=graphical.target\n' >"$preflight_dir/kiosk/display-manager.service"
ln -s -- "$preflight_dir/kiosk/display-manager.service" "$preflight_dm_dir/display-manager.service"
set +e
pf_dm_link="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=display-manager.service SYSTEMD_UNIT_DIRS="$preflight_dm_dir:$preflight_dir/units" \
  "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_dm_link" != *"Preflight: FAIL (1 blocker(s)"* ||
  "$pf_dm_link" != *"Display managers: FAIL ($preflight_dm_dir/display-manager.service links to $preflight_dir/kiosk/display-manager.service, a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1 — move it aside with: $pf_dm_remedy)"* ]]; then
  preflight_ok=0
  preflight_report+=" [linked unit file named display-manager.service rc=$pf_rc out=$pf_dm_link]"
fi
rm -rf -- "$preflight_dm_dir/display-manager.service" "$preflight_dm_dir/cage.service" "$preflight_dm_dir/alias.service" \
  "$preflight_dir/units" "$preflight_dir/kiosk.service" "$preflight_dir/kiosk.unit" "$preflight_dir/ly@.service" \
  "$preflight_dir/cage.conf" "$preflight_dm_dir/custom" "$preflight_dir/opt-units" "$preflight_dir/lib-link" "$preflight_dir/sddm.service" \
  "$preflight_dir/relay" "$preflight_dir/chain" "$preflight_dm_dir/sddm.service" "$preflight_dir/kiosk"

preflight_no_sudo="$preflight_dir/no_sudo_bin"
mkdir -p "$preflight_no_sudo"
for b in cut dirname grep readlink stat date find uname id getent pacman systemctl locale; do
  ln -sf "$preflight_bin/$b" "$preflight_no_sudo/$b"
done
set +e
pf_nosudo="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_no_sudo" \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_nosudo" != *"User/sudo: FAIL (sudo not found"* ||
  "$pf_nosudo" == *"Next step:"* || "$pf_nosudo" != *"Preflight: FAIL (1 blocker(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [no sudo rc=$pf_rc out=$pf_nosudo]"
fi

preflight_no_pacman="$preflight_dir/no_pacman_bin"
mkdir -p "$preflight_no_pacman"
for b in cut dirname grep readlink stat date find uname id getent sudo systemctl locale; do
  ln -sf "$preflight_bin/$b" "$preflight_no_pacman/$b"
done
set +e
pf_nopac="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_no_pacman" \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_nopac" != *"System tools: FAIL (missing: pacman)"* ||
  "$pf_nopac" != *"Detected desktop(s): skipped (pacman unavailable)"* ||
  "$pf_nopac" == *"Pacman lock"* || "$pf_nopac" == *"Pacman sync database"* ||
  "$pf_nopac" != *"Preflight: FAIL (1 blocker(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [no pacman rc=$pf_rc out=$pf_nopac]"
fi

for bad_pf in "--preflight --dry-run" "--status --preflight" "--list-sessions --preflight"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  if env -i HOME="$preflight_home" PATH="$preflight_bin" "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" $bad_pf >/dev/null 2>&1; then
    preflight_ok=0
    preflight_report+=" [combined $bad_pf unexpectedly passed]"
  fi
done

if [[ $can_unshare -eq 1 ]]; then
  set +e
  pf_root="$(unshare -r env -i HOME="$preflight_home" PATH="$preflight_bin" \
    "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_rc=$?
  set -e
  if [[ $pf_rc -ne 1 || "$pf_root" != *"User/sudo: FAIL (running as root"* || "$pf_root" != *"Preflight: FAIL"* ]]; then
    preflight_ok=0
    preflight_report+=" [root rc=$pf_rc out=$pf_root]"
  fi
fi

preflight_hook_home="$preflight_dir/hook_home"
mkdir -p "$preflight_hook_home/.config/fish"
cat >"$preflight_hook_home/.zprofile" <<'EOF'
[[ -z ${DISPLAY:-} && ${XDG_VTNR:-} -eq 1 ]] && exec startx
EOF
cat >"$preflight_hook_home/.config/fish/config.fish" <<'EOF'
if status is-login; and test -z "$WAYLAND_DISPLAY"; exec ~/.wayland-session; end
EOF

set +e
pf_zsh_hook="$(env -i HOME="$preflight_hook_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_zsh_hook_rc=$?
pf_fish_hook="$(env -i HOME="$preflight_hook_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/fish PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_fish_hook_rc=$?
pf_fish_nohook="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/fish PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_fish_nohook_rc=$?
set -e
if [[ $pf_zsh_hook_rc -ne 0 || "$pf_zsh_hook" != *"Login shell: ok (/usr/bin/zsh — TTY1 hook present in ~/.zprofile)"* ||
  "$pf_zsh_hook" == *"Login shell: WARN"* || "$pf_zsh_hook" != *"Preflight: PASS"* ||
  $pf_fish_hook_rc -ne 0 || "$pf_fish_hook" != *"Login shell: ok (/usr/bin/fish — TTY1 hook present in ~/.config/fish/config.fish)"* ||
  "$pf_fish_hook" == *"Login shell: WARN"* || "$pf_fish_hook" != *"Preflight: PASS"* ||
  $pf_fish_nohook_rc -ne 0 || "$pf_fish_nohook" != *"Login shell: WARN (/usr/bin/fish"* ||
  "$pf_fish_nohook" != *"--shell-snippet fish >> ~/.config/fish/config.fish"* ]]; then
  preflight_ok=0
  preflight_report+=" [hook zsh/fish rc=$pf_zsh_hook_rc/$pf_fish_hook_rc/$pf_fish_nohook_rc out=$pf_zsh_hook | $pf_fish_hook | $pf_fish_nohook]"
fi

# --preflight --json and --json --preflight emit valid structured JSON and matching exit codes
for pf_js_args in "--preflight --json" "--json --preflight"; do
  read -r -a pf_js_argv <<<"$pf_js_args"
  set +e
  pf_js_warn="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
    "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" "${pf_js_argv[@]}" 2>"$preflight_dir/js.err")"
  pf_js_rc=$?
  set -e
  if [[ $pf_js_rc -ne 0 || -s "$preflight_dir/js.err" ]] ||
    ! JSON_OUT="$pf_js_warn" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
assert d["detected_desktops"] == ["xfce"]
assert d["enabled_display_managers"] == ["lightdm"]
assert "--dry-run --de xfce" in (d["next_step"] or "")
assert d["summary"].startswith("Preflight: PASS")
checks = {c["name"]: c for c in d["checks"]}
assert checks["User/sudo"]["status"] == "ok"
assert checks["Display managers"]["status"] == "info"
assert checks["Login shell"]["status"] == "warn"
PY
  then
    preflight_ok=0
    preflight_report+=" [json '$pf_js_args' warn rc=$pf_js_rc err=$(<"$preflight_dir/js.err") out=$pf_js_warn]"
  fi
done

set +e
pf_js_pass="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_pass.err")"
pf_js_pass_rc=$?
pf_js_fail="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_no_pacman" \
  PREFLIGHT_GETTY=masked "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_fail.err")"
pf_js_fail_rc=$?
pf_js_masked="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GETTY=masked PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_masked.err")"
pf_js_masked_rc=$?
pf_js_disabled="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GETTY=disabled PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_disabled.err")"
pf_js_disabled_rc=$?
set -e
if [[ $pf_js_pass_rc -ne 0 || -s "$preflight_dir/js_pass.err" ]] ||
  ! JSON_OUT="$pf_js_pass" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["blockers"] == 0 and d["warnings"] == 0
assert d["enabled_display_managers"] == []
PY
then
  preflight_ok=0
  preflight_report+=" [json pass rc=$pf_js_pass_rc err=$(<"$preflight_dir/js_pass.err") out=$pf_js_pass]"
fi
if [[ $pf_js_fail_rc -ne 1 || -s "$preflight_dir/js_fail.err" ]] ||
  ! JSON_OUT="$pf_js_fail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["status"] == "fail" and d["blockers"] == 2
assert d["detected_desktops"] == [] and d["next_step"] is None
checks = {c["name"]: c for c in d["checks"]}
assert checks["getty@tty1.service"]["status"] == "fail"
assert checks["Detected desktop(s)"]["status"] == "skipped"
PY
then
  preflight_ok=0
  preflight_report+=" [json fail rc=$pf_js_fail_rc err=$(<"$preflight_dir/js_fail.err") out=$pf_js_fail]"
fi
if [[ $pf_js_masked_rc -ne 1 || -s "$preflight_dir/js_masked.err" ]] ||
  ! JSON_OUT="$pf_js_masked" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["status"] == "fail" and d["blockers"] == 1
assert d["detected_desktops"] == ["xfce"] and d["next_step"] is None
checks = {c["name"]: c for c in d["checks"]}
assert checks["getty@tty1.service"]["status"] == "fail"
assert checks["Detected desktop(s)"]["status"] == "info"
PY
then
  preflight_ok=0
  preflight_report+=" [json masked rc=$pf_js_masked_rc err=$(<"$preflight_dir/js_masked.err") out=$pf_js_masked]"
fi
if [[ $pf_js_disabled_rc -ne 1 || -s "$preflight_dir/js_disabled.err" ]] ||
  ! JSON_OUT="$pf_js_disabled" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["status"] == "fail" and d["blockers"] == 1
assert d["detected_desktops"] == ["xfce"] and d["next_step"] is None
checks = {c["name"]: c for c in d["checks"]}
assert checks["getty@tty1.service"]["status"] == "fail"
assert "sudo systemctl enable getty@tty1.service" in checks["getty@tty1.service"]["detail"]
assert checks["Detected desktop(s)"]["status"] == "info"
PY
then
  preflight_ok=0
  preflight_report+=" [json disabled rc=$pf_js_disabled_rc err=$(<"$preflight_dir/js_disabled.err") out=$pf_js_disabled]"
fi

for bad_pf_js in "--preflight --json --dry-run" "--preflight --doctor --json" "--status --preflight --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  if env -i HOME="$preflight_home" PATH="$preflight_bin" "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" $bad_pf_js >/dev/null 2>&1; then
    preflight_ok=0
    preflight_report+=" [combined $bad_pf_js unexpectedly passed]"
  fi
done
if [[ -s "$preflight_log" || -n "$(ls -A "$preflight_home")" ]]; then
  preflight_ok=0
  preflight_report+=" [preflight json modified state]"
fi

# Outdated, malformed, and symlinked non-bash hooks must warn/block in --preflight instead of passing ok
preflight_adv_home="$preflight_dir/adv_hook_home"
mkdir -p "$preflight_adv_home"
cat >"$preflight_adv_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
set +e
pf_zsh_stale="$(env -i HOME="$preflight_adv_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_stale.err")"
pf_zsh_stale_rc=$?
set -e
if [[ $pf_zsh_stale_rc -ne 0 || -s "$preflight_dir/js_stale.err" ]] ||
  ! JSON_OUT="$pf_zsh_stale" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert d["warnings"] == 1, d
assert checks["Login shell"]["status"] == "warn", checks
assert "outdated" in checks["Login shell"]["detail"], checks
assert "--setup-shell zsh" in (d["next_step"] or ""), d
PY
then
  preflight_ok=0
  preflight_report+=" [zsh stale hook rc=$pf_zsh_stale_rc err=$(<"$preflight_dir/js_stale.err") out=$pf_zsh_stale]"
fi

cat >"$preflight_adv_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
exec startx
EOF
set +e
pf_zsh_malformed="$(env -i HOME="$preflight_adv_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_zsh_malformed_rc=$?
set -e
rm -f "$preflight_adv_home/.zprofile"
printf 'exec startx\n' >"$preflight_dir/sym_zprofile_target"
ln -s "$preflight_dir/sym_zprofile_target" "$preflight_adv_home/.zprofile"
set +e
pf_zsh_sym="$(env -i HOME="$preflight_adv_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_zsh_sym_rc=$?
set -e
if [[ $pf_zsh_malformed_rc -ne 0 || "$pf_zsh_malformed" != *"Login shell: WARN"* ||
  "$pf_zsh_malformed" != *"cannot be auto-configured (malformed)"* ||
  $pf_zsh_sym_rc -ne 0 || "$pf_zsh_sym" != *"Login shell: WARN"* ||
  "$pf_zsh_sym" != *"cannot be auto-configured (symlink)"* ]]; then
  preflight_ok=0
  preflight_report+=" [zsh malformed/symlink rc=$pf_zsh_malformed_rc/$pf_zsh_sym_rc out=$pf_zsh_malformed | $pf_zsh_sym]"
fi

preflight_homed_bin="$preflight_dir/homed_bin"
mkdir -p "$preflight_homed_bin"
for b in cut dirname grep readlink stat date find uname id getent sudo pacman systemctl; do
  ln -sf "$preflight_bin/$b" "$preflight_homed_bin/$b"
done
cat >"$preflight_homed_bin/homectl" <<'EOF'
#!/bin/sh
if [ "${PREFLIGHT_HOMECTL_FAIL:-0}" = "1" ]; then
  exit 1
fi
if [ "$1" = "inspect" ]; then
  echo "User testuser (1000)"
  exit 0
fi
exit 1
EOF
chmod +x "$preflight_homed_bin/homectl"

set +e
pf_homed="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_homed_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_homed_rc=$?
set -e
if [[ $pf_homed_rc -ne 0 || "$pf_homed" != *"systemd-homed: WARN"* ||
  "$pf_homed" != *"managed by systemd-homed"* || "$pf_homed" != *"may not unlock with passwordless autologin"* ||
  "$pf_homed" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [homed preflight rc=$pf_homed_rc out=$pf_homed]"
fi

set +e
pf_unhomed="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_homed_bin" \
  PREFLIGHT_HOMECTL_FAIL=1 PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_unhomed_rc=$?
set -e
if [[ $pf_unhomed_rc -ne 0 || "$pf_unhomed" == *"systemd-homed"* ||
  "$pf_unhomed" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [unhomed homectl fail preflight rc=$pf_unhomed_rc out=$pf_unhomed]"
fi

set +e
pf_homed_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_homed_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_homed.err")"
pf_homed_js_rc=$?
set -e
if [[ $pf_homed_js_rc -ne 0 || -s "$preflight_dir/js_homed.err" ]] ||
  ! JSON_OUT="$pf_homed_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["systemd-homed"]["status"] == "warn"
assert "managed by systemd-homed" in checks["systemd-homed"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [homed preflight json rc=$pf_homed_js_rc err=$(<"$preflight_dir/js_homed.err") out=$pf_homed_js]"
fi

preflight_km_dir="$preflight_dir/keymaps"
mkdir -p "$preflight_km_dir"

cat >"$preflight_km_dir/vconsole_tr.conf" <<'EOF'
KEYMAP="tr"
FONT=lat9w-16
EOF

cat >"$preflight_km_dir/vconsole_de.conf" <<'EOF'
KEYMAP='de'
EOF

cat >"$preflight_km_dir/vconsole_us.conf" <<'EOF'
KEYMAP=us
EOF

cat >"$preflight_km_dir/vconsole_empty.conf" <<'EOF'
# /etc/vconsole.conf on fresh Arch with no KEYMAP
FONT=lat9w-16
EOF

cat >"$preflight_km_dir/x11_tr.conf" <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "tr"
EndSection
EOF

cat >"$preflight_km_dir/x11_us_tr.conf" <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "us,tr"
EndSection
EOF

cat >"$preflight_km_dir/x11_us.conf" <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "us"
EndSection
EOF

cat >"$preflight_km_dir/x11_none.conf" <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbModel" "pc105"
EndSection
EOF

set +e
pf_km_diff="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_de.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_diff_rc=$?
set -e
if [[ $pf_km_diff_rc -ne 0 || "$pf_km_diff" != *"Console keymap: WARN"* ||
  "$pf_km_diff" != *"console keymap 'de'"* || "$pf_km_diff" != *"desktop layout 'tr'"* ||
  "$pf_km_diff" != *"sudo localectl --no-convert set-keymap tr"* ||
  "$pf_km_diff" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [diff keymap preflight rc=$pf_km_diff_rc out=$pf_km_diff]"
fi

set +e
pf_km_absent_v="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_absent_v_rc=$?
set -e
if [[ $pf_km_absent_v_rc -ne 0 || "$pf_km_absent_v" != *"Console keymap: WARN"* ||
  "$pf_km_absent_v" != *"console keymap 'us'"* || "$pf_km_absent_v" != *"desktop layout 'tr'"* ||
  "$pf_km_absent_v" != *"sudo localectl --no-convert set-keymap tr"* ||
  "$pf_km_absent_v" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [absent vconsole keymap diff preflight rc=$pf_km_absent_v_rc out=$pf_km_absent_v]"
fi

set +e
pf_km_match="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_tr.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_match_rc=$?
set -e
if [[ $pf_km_match_rc -ne 0 || "$pf_km_match" == *"Console keymap"* ||
  "$pf_km_match" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [matching keymap preflight rc=$pf_km_match_rc out=$pf_km_match]"
fi

# A console keymap that extends the layout name (trq for tr) counts as matching.
printf 'KEYMAP=trq\n' >"$preflight_km_dir/vconsole_trq.conf"
set +e
pf_km_prefix="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_trq.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_prefix_rc=$?
set -e
if [[ $pf_km_prefix_rc -ne 0 || "$pf_km_prefix" == *"Console keymap"* ||
  "$pf_km_prefix" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [prefix keymap preflight rc=$pf_km_prefix_rc out=$pf_km_prefix]"
fi

# A pair systemd's kbd-model-map lists (uk for gb) counts as matching.
printf 'KEYMAP=uk\n' >"$preflight_km_dir/vconsole_uk.conf"
printf 'Section "InputClass"\n  Option "XkbLayout" "gb"\nEndSection\n' >"$preflight_km_dir/x11_gb.conf"
set +e
pf_km_map="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_uk.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_gb.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_map_rc=$?
set -e
if [[ $pf_km_map_rc -ne 0 || "$pf_km_map" == *"Console keymap"* ||
  "$pf_km_map" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [kbd-model-map keymap preflight rc=$pf_km_map_rc out=$pf_km_map]"
fi

set +e
pf_km_comma="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_us.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_us_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_comma_rc=$?
set -e
if [[ $pf_km_comma_rc -ne 0 || "$pf_km_comma" == *"Console keymap"* ||
  "$pf_km_comma" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [comma list matching keymap preflight rc=$pf_km_comma_rc out=$pf_km_comma]"
fi

set +e
pf_km_absent_match="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_us.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_absent_match_rc=$?
set -e
if [[ $pf_km_absent_match_rc -ne 0 || "$pf_km_absent_match" == *"Console keymap"* ||
  "$pf_km_absent_match" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [absent vconsole matching us keymap preflight rc=$pf_km_absent_match_rc out=$pf_km_absent_match]"
fi

set +e
pf_km_nox="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_de.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_none.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_nox_rc=$?
set -e
if [[ $pf_km_nox_rc -ne 0 || "$pf_km_nox" == *"Console keymap"* ||
  "$pf_km_nox" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [no X11 layout silent preflight rc=$pf_km_nox_rc out=$pf_km_nox]"
fi

set +e
pf_km_nonexistent="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/nonexistent_vconsole.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/nonexistent_x11.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_nonexistent_rc=$?
set -e
if [[ $pf_km_nonexistent_rc -ne 0 || "$pf_km_nonexistent" == *"Console keymap"* ||
  "$pf_km_nonexistent" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [nonexistent layout files preflight rc=$pf_km_nonexistent_rc out=$pf_km_nonexistent]"
fi

cat >"$preflight_km_dir/kxkb_de.conf" <<'EOF'
[Layout]
LayoutList=de
Use=true
EOF

cat >"$preflight_km_dir/kxkb_tr.conf" <<'EOF'
[Layout]
LayoutList=tr,us
EOF

cat >"$preflight_km_dir/kxkb_use_false.conf" <<'EOF'
[Layout]
LayoutList=de
Use=false
EOF

set +e
pf_km_kxkb_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  KXKB_CONF="$preflight_km_dir/kxkb_de.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_kxkb_de_rc=$?
set -e
if [[ $pf_km_kxkb_de_rc -ne 0 || "$pf_km_kxkb_de" != *"Console keymap: WARN"* ||
  "$pf_km_kxkb_de" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_kxkb_de" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [kxkbrc LayoutList=de preflight rc=$pf_km_kxkb_de_rc out=$pf_km_kxkb_de]"
fi

set +e
pf_km_kxkb_trq="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_trq.conf" \
  KXKB_CONF="$preflight_km_dir/kxkb_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_kxkb_trq_rc=$?
set -e
if [[ $pf_km_kxkb_trq_rc -ne 0 || "$pf_km_kxkb_trq" == *"Console keymap"* ||
  "$pf_km_kxkb_trq" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [kxkbrc LayoutList=tr KEYMAP=trq preflight rc=$pf_km_kxkb_trq_rc out=$pf_km_kxkb_trq]"
fi

set +e
pf_km_kxkb_off="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  KXKB_CONF="$preflight_km_dir/kxkb_use_false.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_kxkb_off_rc=$?
set -e
if [[ $pf_km_kxkb_off_rc -ne 0 || "$pf_km_kxkb_off" == *"Console keymap"* ||
  "$pf_km_kxkb_off" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [kxkbrc Use=false preflight rc=$pf_km_kxkb_off_rc out=$pf_km_kxkb_off]"
fi

gsettings_stub_log="$TMP_DIR/gsettings_stub.log"
for gs_pair in \
  "de:[('xkb', 'de'), ('xkb', 'us')]" \
  "us:[('xkb', 'us')]" \
  "empty:@a(ss) []" \
  "ibus_fr:[('ibus', 'anthy'), ('xkb', 'fr+oss')]"; do
  gs_name="${gs_pair%%:*}"
  gs_val="${gs_pair#*:}"
  cat >"$TMP_DIR/gsettings_stub_$gs_name" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$gsettings_stub_log"
printf '%s\n' "$gs_val"
EOF
  chmod +x "$TMP_DIR/gsettings_stub_$gs_name"
done

for gs_cinn_pair in \
  "cinnamon_de:[('xkb', 'de'), ('xkb', 'us')]" \
  "cinnamon_us:[('xkb', 'us')]"; do
  gs_name="${gs_cinn_pair%%:*}"
  gs_val="${gs_cinn_pair#*:}"
  cat >"$TMP_DIR/gsettings_stub_$gs_name" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$gsettings_stub_log"
if [ "\$2" = "org.cinnamon.desktop.input-sources" ]; then
  printf '%s\n' "$gs_val"
else
  printf '%s\n' "@a(ss) []"
fi
EOF
  chmod +x "$TMP_DIR/gsettings_stub_$gs_name"
done

for gs_mate_pair in \
  "mate_de:['de', 'us']" \
  "mate_us:['us']" \
  "mate_de_variant:['de\\tnodeadkeys']" \
  "mate_empty:@as []"; do
  gs_name="${gs_mate_pair%%:*}"
  gs_val="${gs_mate_pair#*:}"
  cat >"$TMP_DIR/gsettings_stub_$gs_name" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >>"$gsettings_stub_log"
if [ "\$2" = "org.mate.peripherals-keyboard-xkb.kbd" ]; then
  printf '%s\n' "$gs_val"
else
  printf '%s\n' "@a(ss) []"
fi
EOF
  chmod +x "$TMP_DIR/gsettings_stub_$gs_name"
done

: >"$gsettings_stub_log"
set +e
pf_km_gs_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_de" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_de_rc=$?
set -e
if [[ $pf_km_gs_de_rc -ne 0 || "$pf_km_gs_de" != *"Console keymap: WARN"* ||
  "$pf_km_gs_de" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_gs_de" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings de preflight rc=$pf_km_gs_de_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_de]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_us" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_us_rc=$?
set -e
if [[ $pf_km_gs_us_rc -ne 0 || "$pf_km_gs_us" == *"Console keymap"* ||
  "$pf_km_gs_us" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings us preflight rc=$pf_km_gs_us_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_us]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_empty" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_empty_rc=$?
set -e
if [[ $pf_km_gs_empty_rc -ne 0 || "$pf_km_gs_empty" == *"Console keymap"* ||
  "$pf_km_gs_empty" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings empty preflight rc=$pf_km_gs_empty_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_empty]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_fr="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_ibus_fr" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_fr_rc=$?
set -e
if [[ $pf_km_gs_fr_rc -ne 0 || "$pf_km_gs_fr" != *"Console keymap: WARN"* ||
  "$pf_km_gs_fr" != *"console keymap 'us' differs from desktop layout 'fr' — fix with: sudo localectl --no-convert set-keymap fr"* ||
  "$pf_km_gs_fr" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings ibus+fr preflight rc=$pf_km_gs_fr_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_fr]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_cinn_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=cinnamon PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_cinnamon_de" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_cinn_de_rc=$?
set -e
if [[ $pf_km_gs_cinn_de_rc -ne 0 || "$pf_km_gs_cinn_de" != *"Console keymap: WARN"* ||
  "$pf_km_gs_cinn_de" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_gs_cinn_de" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.cinnamon.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings cinnamon de preflight rc=$pf_km_gs_cinn_de_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_cinn_de]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_cinn_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=cinnamon PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_cinnamon_us" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_cinn_us_rc=$?
set -e
if [[ $pf_km_gs_cinn_us_rc -ne 0 || "$pf_km_gs_cinn_us" == *"Console keymap"* ||
  "$pf_km_gs_cinn_us" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.cinnamon.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings cinnamon us preflight rc=$pf_km_gs_cinn_us_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_cinn_us]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_mate_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=mate-session-manager PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_de" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_mate_de_rc=$?
set -e
if [[ $pf_km_gs_mate_de_rc -ne 0 || "$pf_km_gs_mate_de" != *"Console keymap: WARN"* ||
  "$pf_km_gs_mate_de" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_gs_mate_de" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.mate.peripherals-keyboard-xkb.kbd layouts" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings mate de preflight rc=$pf_km_gs_mate_de_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_mate_de]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_mate_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=mate-session-manager PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_us" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_mate_us_rc=$?
set -e
if [[ $pf_km_gs_mate_us_rc -ne 0 || "$pf_km_gs_mate_us" == *"Console keymap"* ||
  "$pf_km_gs_mate_us" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.mate.peripherals-keyboard-xkb.kbd layouts" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings mate us preflight rc=$pf_km_gs_mate_us_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_mate_us]"
fi

# MATE stores a variant after a tab, which gsettings prints as the two characters \t.
: >"$gsettings_stub_log"
set +e
pf_km_gs_mate_var="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=mate-session-manager PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_de_variant" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_mate_var_rc=$?
set -e
if [[ $pf_km_gs_mate_var_rc -ne 0 ||
  "$pf_km_gs_mate_var" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings mate variant preflight rc=$pf_km_gs_mate_var_rc out=$pf_km_gs_mate_var]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_mate_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=mate-session-manager PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_empty" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_mate_empty_rc=$?
set -e
if [[ $pf_km_gs_mate_empty_rc -ne 0 || "$pf_km_gs_mate_empty" == *"Console keymap"* ||
  "$pf_km_gs_mate_empty" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.mate.peripherals-keyboard-xkb.kbd layouts" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings mate empty preflight rc=$pf_km_gs_mate_empty_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_mate_empty]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_missing="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_missing_rc=$?
set -e
if [[ $pf_km_gs_missing_rc -ne 0 || "$pf_km_gs_missing" == *"Console keymap"* ||
  "$pf_km_gs_missing" != *"Preflight: PASS"* || -s "$gsettings_stub_log" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings missing preflight rc=$pf_km_gs_missing_rc out=$pf_km_gs_missing]"
fi

cat >"$TMP_DIR/xfce_keyboard_de.xml" <<'EOF'
<channel name="keyboard-layout" version="1.0">
  <property name="Default" type="empty">
    <property name="XkbDisable" type="bool" value="false"/>
    <property name="XkbLayout" type="string" value="de,us"/>
    <property name="XkbVariant" type="string" value=","/>
  </property>
</channel>
EOF
cat >"$TMP_DIR/xfce_keyboard_us.xml" <<'EOF'
<channel name="keyboard-layout" version="1.0">
  <property name="Default" type="empty">
    <property name="XkbDisable" type="bool" value="false"/>
    <property name="XkbLayout" type="string" value="us"/>
    <property name="XkbVariant" type="string" value=""/>
  </property>
</channel>
EOF
cat >"$TMP_DIR/xfce_keyboard_disabled.xml" <<'EOF'
<channel name="keyboard-layout" version="1.0">
  <property name="Default" type="empty">
    <property name="XkbDisable" type="bool" value="true"/>
    <property name="XkbLayout" type="string" value="de,us"/>
    <property name="XkbVariant" type="string" value=","/>
  </property>
</channel>
EOF

set +e
pf_km_xfce_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_us.conf" \
  XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_de.xml" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_xfce_de_rc=$?
set -e
if [[ $pf_km_xfce_de_rc -ne 0 || "$pf_km_xfce_de" != *"Console keymap: WARN"* ||
  "$pf_km_xfce_de" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_xfce_de" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [xfce de preflight rc=$pf_km_xfce_de_rc out=$pf_km_xfce_de]"
fi

set +e
pf_km_xfce_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_us.xml" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_xfce_us_rc=$?
set -e
if [[ $pf_km_xfce_us_rc -ne 0 || "$pf_km_xfce_us" == *"Console keymap"* ||
  "$pf_km_xfce_us" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [xfce us preflight rc=$pf_km_xfce_us_rc out=$pf_km_xfce_us]"
fi

set +e
pf_km_xfce_off="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_disabled.xml" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_xfce_off_rc=$?
set -e
if [[ $pf_km_xfce_off_rc -ne 0 || "$pf_km_xfce_off" == *"Console keymap"* ||
  "$pf_km_xfce_off" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [xfce XkbDisable=true preflight rc=$pf_km_xfce_off_rc out=$pf_km_xfce_off]"
fi

set +e
pf_km_xfce_missing="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_xfce_missing_rc=$?
set -e
if [[ $pf_km_xfce_missing_rc -ne 0 || "$pf_km_xfce_missing" == *"Console keymap"* ||
  "$pf_km_xfce_missing" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [xfce missing preflight rc=$pf_km_xfce_missing_rc out=$pf_km_xfce_missing]"
fi

cat >"$TMP_DIR/lxqt_session_de.conf" <<'EOF'
[General]
__userfile__=true
window_manager=openbox

[Keyboard]
beep=false
layout=de,us
model=pc105
variant=
EOF
cat >"$TMP_DIR/lxqt_session_us.conf" <<'EOF'
[General]
__userfile__=true
layout=de

[Keyboard]
layout=us
EOF
cat >"$TMP_DIR/lxqt_session_empty.conf" <<'EOF'
[Keyboard]
layout=
model=pc105
EOF

set +e
pf_km_lxqt_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=lxqt-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_de.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_lxqt_de_rc=$?
set -e
if [[ $pf_km_lxqt_de_rc -ne 0 || "$pf_km_lxqt_de" != *"Console keymap: WARN"* ||
  "$pf_km_lxqt_de" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_lxqt_de" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [lxqt de preflight rc=$pf_km_lxqt_de_rc out=$pf_km_lxqt_de]"
fi

set +e
pf_km_lxqt_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=lxqt-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_us.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_lxqt_us_rc=$?
set -e
if [[ $pf_km_lxqt_us_rc -ne 0 || "$pf_km_lxqt_us" == *"Console keymap"* ||
  "$pf_km_lxqt_us" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [lxqt us preflight rc=$pf_km_lxqt_us_rc out=$pf_km_lxqt_us]"
fi

set +e
pf_km_lxqt_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=lxqt-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_empty.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_lxqt_empty_rc=$?
set -e
if [[ $pf_km_lxqt_empty_rc -ne 0 || "$pf_km_lxqt_empty" == *"Console keymap"* ||
  "$pf_km_lxqt_empty" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [lxqt empty preflight rc=$pf_km_lxqt_empty_rc out=$pf_km_lxqt_empty]"
fi

set +e
pf_km_lxqt_missing="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=lxqt-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_lxqt_missing_rc=$?
set -e
if [[ $pf_km_lxqt_missing_rc -ne 0 || "$pf_km_lxqt_missing" == *"Console keymap"* ||
  "$pf_km_lxqt_missing" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [lxqt missing preflight rc=$pf_km_lxqt_missing_rc out=$pf_km_lxqt_missing]"
fi

pf_sway_home="$TMP_DIR/pf_sway_home"
mkdir -p "$pf_sway_home/.config/sway"
cat >"$pf_sway_home/.config/sway/config" <<'EOF'
# input * xkb_layout fr
input "type:keyboard" xkb_layout de,us # inline comment
EOF

set +e
pf_km_sway_inline="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KXKB_CONF="$preflight_km_dir/kxkb_de.conf" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_inline_rc=$?
set -e
if [[ $pf_km_sway_inline_rc -ne 0 || "$pf_km_sway_inline" != *"Console keymap: WARN"* ||
  "$pf_km_sway_inline" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_sway_inline" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway inline de preflight rc=$pf_km_sway_inline_rc out=$pf_km_sway_inline]"
fi

# Both sessions are available. A saved choice takes precedence, and an unselected session is ambiguous.
mkdir -p "$preflight_km_dir/state/lightxdm" "$preflight_km_dir/wayland-sessions" "$pf_sway_home/.local/bin"
ln -s "$preflight_bash" "$pf_sway_home/.local/bin/sway"
printf '[Desktop Entry]\nName=Sway\nExec=sway\n' >"$preflight_km_dir/wayland-sessions/sway.desktop"
printf 'de=sway\n' >"$preflight_km_dir/state/lightxdm/install-choices"
pf_km_env=(HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" PREFLIGHT_SHELL=/bin/bash
  "${preflight_env[@]}" WAYLAND_SESSIONS_DIR="$preflight_km_dir/wayland-sessions" VCONSOLE_CONF="$preflight_km_dir/vconsole_de.conf"
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_us.conf" SWAY_CONF="$pf_sway_home/.config/sway/config")
pf_km_rc=0
pf_km_out="$(env -i "${pf_km_env[@]}" XDG_STATE_HOME="$preflight_km_dir/state" PREFLIGHT_PKG=xfce4-session \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_km_rc=$?
if [[ $pf_km_rc -eq 0 && "$pf_km_out" == *"Existing setup: recorded for sway"* && "$pf_km_out" != *"Console keymap"* ]]; then
  pass "preflight uses the saved German Sway layout despite an old US X11 setting"
else
  fail "saved Sway console keymap (rc=$pf_km_rc out=$pf_km_out)"
fi

pf_km_rc=0
pf_km_out="$(env -i "${pf_km_env[@]}" PREFLIGHT_PKG=xfce4-session "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_km_rc=$?
if [[ $pf_km_rc -eq 0 && "$pf_km_out" == *"Console keymap: WARN"* && "$pf_km_out" == *"X11 'us'"* &&
  "$pf_km_out" == *"Sway 'de'"* && "$pf_km_out" != *"localectl"* ]]; then
  pass "preflight identifies conflicting X11 and Sway layouts when the target is unknown"
else
  fail "ambiguous desktop console keymap (rc=$pf_km_rc out=$pf_km_out)"
fi

pf_km_rc=0
pf_km_out="$(env -i "${pf_km_env[@]}" VCONSOLE_CONF="$preflight_km_dir/vconsole_us.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_km_rc=$?
if [[ $pf_km_rc -eq 0 && "$pf_km_out" == *"Detected custom session(s): Sway"* &&
  "$pf_km_out" == *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ]]; then
  pass "preflight compares the console with the only detected session, Sway"
else
  fail "detected Sway console keymap (rc=$pf_km_rc out=$pf_km_out)"
fi

cat >"$pf_sway_home/.config/sway/config" <<'EOF'
input "type:touchpad" {
    tap enabled
}
input * {
    # xkb_layout fr
    xkb_layout "de, us" # block comment
    xkb_variant nodeadkeys
}
EOF

set +e
pf_km_sway_block="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_block_rc=$?
set -e
if [[ $pf_km_sway_block_rc -ne 0 || "$pf_km_sway_block" != *"Console keymap: WARN"* ||
  "$pf_km_sway_block" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_sway_block" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway block de preflight rc=$pf_km_sway_block_rc out=$pf_km_sway_block]"
fi

cat >"$pf_sway_home/.config/sway/config" <<'EOF'
input * {
    xkb_layout us,de
}
EOF

set +e
pf_km_sway_us="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_us_rc=$?
set -e
if [[ $pf_km_sway_us_rc -ne 0 || "$pf_km_sway_us" == *"Console keymap"* ||
  "$pf_km_sway_us" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway us preflight rc=$pf_km_sway_us_rc out=$pf_km_sway_us]"
fi

cat >"$pf_sway_home/.config/sway/config" <<'EOF'
# input * xkb_layout de
input * {
    # xkb_layout de
    xkb_numlock enabled
}
EOF

set +e
pf_km_sway_comment="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_comment_rc=$?
set -e
if [[ $pf_km_sway_comment_rc -ne 0 || "$pf_km_sway_comment" == *"Console keymap"* ||
  "$pf_km_sway_comment" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway commented preflight rc=$pf_km_sway_comment_rc out=$pf_km_sway_comment]"
fi

cat >"$pf_sway_home/.config/sway/config" <<'EOF'
set $kbl de
input * xkb_layout $kbl
EOF

set +e
pf_km_sway_var="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_var_rc=$?
set -e
if [[ $pf_km_sway_var_rc -ne 0 || "$pf_km_sway_var" == *"\$kbl"* ||
  "$pf_km_sway_var" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway variable preflight rc=$pf_km_sway_var_rc out=$pf_km_sway_var]"
fi

pf_hypr_home="$TMP_DIR/pf_hypr_home"
mkdir -p "$pf_hypr_home/.config/hypr"
cat >"$pf_hypr_home/.config/hypr/hyprland.conf" <<'EOF'
# kb_layout = fr
general {
    kb_layout = fr
}
input {
    kb_model =
    touchpad {
        natural_scroll = false
    }
    # kb_layout = fr
    kb_layout = de, us # inline comment
    kb_variant =
}
EOF

set +e
pf_km_hypr_de="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_de_rc=$?
set -e
if [[ $pf_km_hypr_de_rc -ne 0 || "$pf_km_hypr_de" != *"Console keymap: WARN"* ||
  "$pf_km_hypr_de" != *"console keymap 'us' differs from desktop layout 'de' — fix with: sudo localectl --no-convert set-keymap de"* ||
  "$pf_km_hypr_de" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland de preflight rc=$pf_km_hypr_de_rc out=$pf_km_hypr_de]"
fi

cat >"$pf_hypr_home/.config/hypr/hyprland.conf" <<'EOF'
input {
    kb_layout = us,de
}
EOF

set +e
pf_km_hypr_us="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_us_rc=$?
set -e
if [[ $pf_km_hypr_us_rc -ne 0 || "$pf_km_hypr_us" == *"Console keymap"* ||
  "$pf_km_hypr_us" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland us preflight rc=$pf_km_hypr_us_rc out=$pf_km_hypr_us]"
fi

cat >"$pf_hypr_home/.config/hypr/hyprland.conf" <<'EOF'
input {
    # kb_layout = de
    kb_layout =
}
EOF

set +e
pf_km_hypr_empty="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_empty_rc=$?
set -e
if [[ $pf_km_hypr_empty_rc -ne 0 || "$pf_km_hypr_empty" == *"Console keymap"* ||
  "$pf_km_hypr_empty" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland empty preflight rc=$pf_km_hypr_empty_rc out=$pf_km_hypr_empty]"
fi

cat >"$pf_hypr_home/.config/hypr/hyprland.conf" <<'EOF'
$kbl = de
input {
    kb_layout = $kbl
}
EOF

set +e
pf_km_hypr_var="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_var_rc=$?
set -e
if [[ $pf_km_hypr_var_rc -ne 0 || "$pf_km_hypr_var" == *"\$kbl"* ||
  "$pf_km_hypr_var" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland variable preflight rc=$pf_km_hypr_var_rc out=$pf_km_hypr_var]"
fi

set +e
pf_km_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_km.err")"
pf_km_js_rc=$?
set -e
if [[ $pf_km_js_rc -ne 0 || -s "$preflight_dir/js_km.err" ]] ||
  ! JSON_OUT="$pf_km_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Console keymap"]["status"] == "warn"
assert "sudo localectl --no-convert set-keymap tr" in checks["Console keymap"]["detail"]
assert "console keymap 'us'" in checks["Console keymap"]["detail"]
assert "desktop layout 'tr'" in checks["Console keymap"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [keymap diff preflight json rc=$pf_km_js_rc err=$(<"$preflight_dir/js_km.err") out=$pf_km_js]"
fi

set +e
pf_km_js_match="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_tr.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_km_match.err")"
pf_km_js_match_rc=$?
set -e
if [[ $pf_km_js_match_rc -ne 0 || -s "$preflight_dir/js_km_match.err" ]] ||
  ! JSON_OUT="$pf_km_js_match" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "pass"
assert d["blockers"] == 0
assert d["warnings"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Console keymap" not in checks
assert "Pacman lock" not in checks
assert "Pacman sync database" not in checks
PY
then
  preflight_ok=0
  preflight_report+=" [keymap match preflight json rc=$pf_km_js_match_rc err=$(<"$preflight_dir/js_km_match.err") out=$pf_km_js_match]"
fi

preflight_pacman_fixtures="$preflight_dir/pacman_fixtures"
pf_db_fresh="$preflight_pacman_fixtures/fresh"
pf_db_locked="$preflight_pacman_fixtures/locked"
pf_db_stale="$preflight_pacman_fixtures/stale"
pf_db_missing="$preflight_pacman_fixtures/missing"
pf_db_both="$preflight_pacman_fixtures/both"
mkdir -p "$pf_db_fresh/sync" "$pf_db_locked/sync" "$pf_db_stale/sync" "$pf_db_missing" "$pf_db_both/sync"
touch "$pf_db_fresh/sync/core.db"
touch "$pf_db_locked/sync/core.db" "$pf_db_locked/db.lck"
touch -d "8 days ago" "$pf_db_stale/sync/core.db"
touch "$pf_db_both/db.lck"
touch -d "8 days ago" "$pf_db_both/sync/core.db"

set +e
pf_db_locked_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_locked" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_db_locked_rc=$?
set -e
if [[ $pf_db_locked_rc -ne 0 || "$pf_db_locked_out" != *"Pacman lock: WARN"* ||
  "$pf_db_locked_out" != *"db.lck exists (pacman busy or stale lock)"* ||
  "$pf_db_locked_out" != *"sudo pacman -Syu"* ||
  "$pf_db_locked_out" == *"Pacman sync database"* ||
  "$pf_db_locked_out" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [pacman lock preflight prose rc=$pf_db_locked_rc out=$pf_db_locked_out]"
fi

set +e
pf_db_locked_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_locked" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_locked.err")"
pf_db_locked_js_rc=$?
set -e
if [[ $pf_db_locked_js_rc -ne 0 || -s "$preflight_dir/js_db_locked.err" ]] ||
  ! JSON_OUT="$pf_db_locked_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Pacman lock"]["status"] == "warn"
assert "db.lck exists (pacman busy or stale lock)" in checks["Pacman lock"]["detail"]
assert "sudo pacman -Syu" in checks["Pacman lock"]["detail"]
assert "Pacman sync database" not in checks
PY
then
  preflight_ok=0
  preflight_report+=" [pacman lock preflight json rc=$pf_db_locked_js_rc err=$(<"$preflight_dir/js_db_locked.err") out=$pf_db_locked_js]"
fi

set +e
pf_db_stale_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_stale" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_db_stale_rc=$?
set -e
if [[ $pf_db_stale_rc -ne 0 || "$pf_db_stale_out" != *"Pacman sync database: WARN"* ||
  "$pf_db_stale_out" != *"older than 7 days"* ||
  "$pf_db_stale_out" != *"sudo pacman -Syu"* ||
  "$pf_db_stale_out" == *"Pacman lock"* ||
  "$pf_db_stale_out" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [pacman stale db preflight prose rc=$pf_db_stale_rc out=$pf_db_stale_out]"
fi

set +e
pf_db_stale_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_stale" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_stale.err")"
pf_db_stale_js_rc=$?
set -e
if [[ $pf_db_stale_js_rc -ne 0 || -s "$preflight_dir/js_db_stale.err" ]] ||
  ! JSON_OUT="$pf_db_stale_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Pacman sync database"]["status"] == "warn"
assert "older than 7 days" in checks["Pacman sync database"]["detail"]
assert "sudo pacman -Syu" in checks["Pacman sync database"]["detail"]
assert "Pacman lock" not in checks
PY
then
  preflight_ok=0
  preflight_report+=" [pacman stale db preflight json rc=$pf_db_stale_js_rc err=$(<"$preflight_dir/js_db_stale.err") out=$pf_db_stale_js]"
fi

set +e
pf_db_missing_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_missing" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_db_missing_rc=$?
set -e
if [[ $pf_db_missing_rc -ne 0 || "$pf_db_missing_out" != *"Pacman sync database: WARN"* ||
  "$pf_db_missing_out" != *"sync database missing"* ||
  "$pf_db_missing_out" != *"sudo pacman -Syu"* ||
  "$pf_db_missing_out" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [pacman missing db preflight prose rc=$pf_db_missing_rc out=$pf_db_missing_out]"
fi

set +e
pf_db_missing_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_missing" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_missing.err")"
pf_db_missing_js_rc=$?
set -e
if [[ $pf_db_missing_js_rc -ne 0 || -s "$preflight_dir/js_db_missing.err" ]] ||
  ! JSON_OUT="$pf_db_missing_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Pacman sync database"]["status"] == "warn"
assert "sync database missing" in checks["Pacman sync database"]["detail"]
assert "sudo pacman -Syu" in checks["Pacman sync database"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [pacman missing db preflight json rc=$pf_db_missing_js_rc err=$(<"$preflight_dir/js_db_missing.err") out=$pf_db_missing_js]"
fi

set +e
pf_db_fresh_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_fresh" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_db_fresh_rc=$?
set -e
if [[ $pf_db_fresh_rc -ne 0 || "$pf_db_fresh_out" == *"Pacman lock"* ||
  "$pf_db_fresh_out" == *"Pacman sync database"* ||
  "$pf_db_fresh_out" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [fresh pacman db preflight quiet prose rc=$pf_db_fresh_rc out=$pf_db_fresh_out]"
fi

set +e
pf_db_fresh_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_fresh" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_fresh.err")"
pf_db_fresh_js_rc=$?
set -e
if [[ $pf_db_fresh_js_rc -ne 0 || -s "$preflight_dir/js_db_fresh.err" ]] ||
  ! JSON_OUT="$pf_db_fresh_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "pass"
assert d["blockers"] == 0
assert d["warnings"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Pacman lock" not in checks
assert "Pacman sync database" not in checks
PY
then
  preflight_ok=0
  preflight_report+=" [fresh pacman db preflight quiet json rc=$pf_db_fresh_js_rc err=$(<"$preflight_dir/js_db_fresh.err") out=$pf_db_fresh_js]"
fi

set +e
pf_db_both_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_both" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_both.err")"
pf_db_both_js_rc=$?
set -e
if [[ $pf_db_both_js_rc -ne 0 || -s "$preflight_dir/js_db_both.err" ]] ||
  ! JSON_OUT="$pf_db_both_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 2
checks = {c["name"]: c for c in d["checks"]}
assert checks["Pacman lock"]["status"] == "warn"
assert checks["Pacman sync database"]["status"] == "warn"
assert "sudo pacman -Syu" in checks["Pacman lock"]["detail"]
assert "sudo pacman -Syu" in checks["Pacman sync database"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [both locked and stale pacman db preflight json rc=$pf_db_both_js_rc err=$(<"$preflight_dir/js_db_both.err") out=$pf_db_both_js]"
fi

preflight_loc_dir="$preflight_dir/loc_fixtures"
mkdir -p "$preflight_loc_dir"
printf 'LANG=fr_FR.UTF-8\n' >"$preflight_loc_dir/locale_missing.conf"
printf 'LANG="en_US.UTF-8"\n' >"$preflight_loc_dir/locale_en.conf"
printf 'LANG=C\n' >"$preflight_loc_dir/locale_c.conf"
printf 'LANG=POSIX\n' >"$preflight_loc_dir/locale_posix.conf"
: >"$preflight_loc_dir/locale_empty.conf"

set +e
pf_loc_warn="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_missing.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nC.utf8\nPOSIX\nen_US.utf8\n')" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_loc_warn_rc=$?
set -e
if [[ $pf_loc_warn_rc -ne 0 || "$pf_loc_warn" != *"System locale: WARN"* ||
  "$pf_loc_warn" != *"locale 'fr_FR.UTF-8' not generated — uncomment it in /etc/locale.gen, then sudo locale-gen"* ||
  "$pf_loc_warn" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [missing locale preflight prose rc=$pf_loc_warn_rc out=$pf_loc_warn]"
fi

# A generated locale whose codeset has a hyphen (ISO-8859-1) matches locale -a's iso88591 spelling.
printf 'LANG=en_US.ISO-8859-1\n' >"$preflight_loc_dir/locale_iso.conf"
set +e
pf_loc_iso="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_iso.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_US.iso88591\n')" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_loc_iso_rc=$?
set -e
if [[ $pf_loc_iso_rc -ne 0 || "$pf_loc_iso" == *"System locale"* || "$pf_loc_iso" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyphenated codeset locale rc=$pf_loc_iso_rc out=$pf_loc_iso]"
fi

set +e
pf_loc_warn_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_missing.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nC.utf8\nPOSIX\nen_US.utf8\n')" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_loc_warn.err")"
pf_loc_warn_js_rc=$?
set -e
if [[ $pf_loc_warn_js_rc -ne 0 || -s "$preflight_dir/js_loc_warn.err" ]] ||
  ! JSON_OUT="$pf_loc_warn_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["System locale"]["status"] == "warn"
assert "fr_FR.UTF-8" in checks["System locale"]["detail"]
assert "uncomment it in /etc/locale.gen, then sudo locale-gen" in checks["System locale"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [missing locale preflight json rc=$pf_loc_warn_js_rc err=$(<"$preflight_dir/js_loc_warn.err") out=$pf_loc_warn_js]"
fi

set +e
pf_loc_match="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nC.utf8\nPOSIX\nen_us.utf8\n')" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_loc_match_rc=$?
set -e
if [[ $pf_loc_match_rc -ne 0 || "$pf_loc_match" == *"System locale"* ||
  "$pf_loc_match" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [matching locale preflight rc=$pf_loc_match_rc out=$pf_loc_match]"
fi

for quiet_conf in "$preflight_loc_dir/locale_c.conf" "$preflight_loc_dir/locale_posix.conf" \
  "$preflight_loc_dir/locale_empty.conf" "$preflight_loc_dir/nonexistent.conf"; do
  set +e
  pf_loc_quiet="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
    "${preflight_env[@]}" \
    LOCALE_CONF="$quiet_conf" \
    PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\n')" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_loc_quiet_rc=$?
  set -e
  if [[ $pf_loc_quiet_rc -ne 0 || "$pf_loc_quiet" == *"System locale"* ||
    "$pf_loc_quiet" != *"Preflight: PASS"* ]]; then
    preflight_ok=0
    preflight_report+=" [quiet locale ($quiet_conf) preflight rc=$pf_loc_quiet_rc out=$pf_loc_quiet]"
  fi
done

preflight_nvidia_dir="$preflight_dir/nvidia_fixtures"
mkdir -p "$preflight_nvidia_dir"
printf 'N\n' >"$preflight_nvidia_dir/modeset_n"
printf '0\n' >"$preflight_nvidia_dir/modeset_0"
printf 'Y\n' >"$preflight_nvidia_dir/modeset_y"

set +e
pf_nv_warn="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_n" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_warn_rc=$?
set -e
if [[ $pf_nv_warn_rc -ne 0 || "$pf_nv_warn" != *"NVIDIA DRM modeset: WARN"* ||
  "$pf_nv_warn" != *"nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d"* ||
  "$pf_nv_warn" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset=N preflight prose rc=$pf_nv_warn_rc out=$pf_nv_warn]"
fi

set +e
pf_nv_warn_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_n" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_nv_warn.err")"
pf_nv_warn_js_rc=$?
set -e
if [[ $pf_nv_warn_js_rc -ne 0 || -s "$preflight_dir/js_nv_warn.err" ]] ||
  ! JSON_OUT="$pf_nv_warn_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["NVIDIA DRM modeset"]["status"] == "warn"
assert "nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d" in checks["NVIDIA DRM modeset"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset=N preflight json rc=$pf_nv_warn_js_rc err=$(<"$preflight_dir/js_nv_warn.err") out=$pf_nv_warn_js]"
fi

set +e
pf_nv_0="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_0" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_0_rc=$?
set -e
if [[ $pf_nv_0_rc -ne 0 || "$pf_nv_0" != *"NVIDIA DRM modeset: WARN"* ||
  "$pf_nv_0" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset=0 preflight rc=$pf_nv_0_rc out=$pf_nv_0]"
fi

set +e
pf_nv_y="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_y" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_y_rc=$?
set -e
if [[ $pf_nv_y_rc -ne 0 || "$pf_nv_y" == *"NVIDIA DRM modeset"* ||
  "$pf_nv_y" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset=Y preflight rc=$pf_nv_y_rc out=$pf_nv_y]"
fi

set +e
pf_nv_absent="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/nonexistent" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_absent_rc=$?
set -e
if [[ $pf_nv_absent_rc -ne 0 || "$pf_nv_absent" == *"NVIDIA DRM modeset"* ||
  "$pf_nv_absent" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset absent preflight rc=$pf_nv_absent_rc out=$pf_nv_absent]"
fi

set +e
pf_nv_x11="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_n" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_x11_rc=$?
set -e
if [[ $pf_nv_x11_rc -ne 0 || "$pf_nv_x11" == *"NVIDIA DRM modeset"* ||
  "$pf_nv_x11" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [x11 nvidia modeset=N preflight rc=$pf_nv_x11_rc out=$pf_nv_x11]"
fi

# light-locker locks the screen only under LightDM, which the TTY1 login replaces: with it installed, an X11 target
# (xfce, detected or, with no pacman, saved) gets an info row naming a locker that works without a display manager, with
# the XFCE lock command to clear, in text and --json; without it, on a Wayland target (plasma) or on Cinnamon, whose
# cinnamon-screensaver locks (each detected or, with no pacman, saved), there is none.
printf '#!/bin/sh\nexit 0\n' >"$preflight_dir/light-locker"
chmod +x "$preflight_dir/light-locker"
mkdir -p "$preflight_dir/ll_home/.local/state/lightxdm" "$preflight_dir/ll_wl_home/.local/state/lightxdm" \
  "$preflight_dir/ll_cin_home/.local/state/lightxdm"
printf 'de=xfce\nno_packages=0\n' >"$preflight_dir/ll_home/.local/state/lightxdm/install-choices"
printf 'de=plasma\nno_packages=0\n' >"$preflight_dir/ll_wl_home/.local/state/lightxdm/install-choices"
printf 'de=cinnamon\nno_packages=0\n' >"$preflight_dir/ll_cin_home/.local/state/lightxdm/install-choices"
pf_ll_note="Screen lock note: light-locker locks the screen only under LightDM, which the TTY1 login replaces; use a locker that works without a display manager: xfce4-screensaver on XFCE (and clear an XFCE lock command that runs light-locker: xfconf-query -c xfce4-session -p /general/LockCommand -r), mate-screensaver on MATE, xscreensaver elsewhere (see $REPO_ROOT/docs/installation.md)"
set +e
pf_ll_x11="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_x11_rc=$?
pf_ll_x11_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json \
  2>"$preflight_dir/js_ll.err")"
pf_ll_x11_js_rc=$?
pf_ll_nopac="$(env -i HOME="$preflight_dir/ll_home" USER=testuser PATH="$preflight_no_pacman" "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_nopac_rc=$?
pf_ll_nopac_wl="$(env -i HOME="$preflight_dir/ll_wl_home" USER=testuser PATH="$preflight_no_pacman" "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_nopac_wl_rc=$?
pf_ll_none="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_none_rc=$?
pf_ll_wayland="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_wayland_rc=$?
pf_ll_cin="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=cinnamon PREFLIGHT_DM= "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_cin_rc=$?
pf_ll_nopac_cin="$(env -i HOME="$preflight_dir/ll_cin_home" USER=testuser PATH="$preflight_no_pacman" "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_nopac_cin_rc=$?
set -e
if [[ $pf_ll_x11_rc -ne 0 || "$pf_ll_x11" != *"$pf_ll_note"* || "$pf_ll_x11" != *"Preflight: PASS"* ||
  $pf_ll_nopac_rc -ne 1 || "$pf_ll_nopac" != *"$pf_ll_note"* || "$pf_ll_nopac" != *"Detected desktop(s): skipped (pacman unavailable)"* ||
  $pf_ll_nopac_wl_rc -ne 1 || "$pf_ll_nopac_wl" != *"Existing setup: recorded for plasma"* ||
  "$pf_ll_nopac_wl" != *"Detected desktop(s): skipped (pacman unavailable)"* || "$pf_ll_nopac_wl" == *"light-locker"* ||
  $pf_ll_none_rc -ne 0 || "$pf_ll_none" != *"Detected desktop(s): xfce"* || "$pf_ll_none" == *"light-locker"* ||
  $pf_ll_wayland_rc -ne 0 || "$pf_ll_wayland" != *"Detected desktop(s): plasma"* || "$pf_ll_wayland" == *"light-locker"* ||
  $pf_ll_cin_rc -ne 0 || "$pf_ll_cin" != *"Detected desktop(s): cinnamon"* || "$pf_ll_cin" == *"light-locker"* ||
  $pf_ll_nopac_cin_rc -ne 1 || "$pf_ll_nopac_cin" != *"Existing setup: recorded for cinnamon"* ||
  "$pf_ll_nopac_cin" != *"Detected desktop(s): skipped (pacman unavailable)"* || "$pf_ll_nopac_cin" == *"light-locker"* ||
  $pf_ll_x11_js_rc -ne 0 || -s "$preflight_dir/js_ll.err" ]] ||
  ! JSON_OUT="$pf_ll_x11_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
c = {c["name"]: c for c in d["checks"]}["Screen lock note"]
assert d["ready"] is True and c["status"] == "info", d
assert c["detail"].startswith("light-locker locks the screen only under LightDM, which the TTY1 login replaces;"), c
PY
then
  preflight_ok=0
  preflight_report+=" [light-locker note x11=$pf_ll_x11_rc:$pf_ll_x11 nopac=$pf_ll_nopac_rc:$pf_ll_nopac nopac wayland=$pf_ll_nopac_wl_rc:$pf_ll_nopac_wl none=$pf_ll_none_rc:$pf_ll_none wayland=$pf_ll_wayland_rc:$pf_ll_wayland cinnamon=$pf_ll_cin_rc:$pf_ll_cin nopac cinnamon=$pf_ll_nopac_cin_rc:$pf_ll_nopac_cin json=$pf_ll_x11_js_rc:$pf_ll_x11_js err=$(<"$preflight_dir/js_ll.err")]"
fi

preflight_xauth_dir="$preflight_dir/xauth_fixtures"
mkdir -p "$preflight_xauth_dir" "$preflight_xauth_dir/nonregular_xauth"
printf -v pf_xauth_dir_move 'sudo mv -T --backup=numbered -- %q %q' \
  "$preflight_xauth_dir/nonregular_xauth" "$preflight_xauth_dir/nonregular_xauth.lightxdm-moved"
: >"$preflight_xauth_dir/valid_xauth"
chmod 600 "$preflight_xauth_dir/valid_xauth"
: >"$preflight_xauth_dir/locked_xauth"
chmod 600 "$preflight_xauth_dir/locked_xauth"
age_xauthority_lock "$preflight_xauth_dir/locked_xauth-c"
: >"$preflight_xauth_dir/locked_l_xauth-l"

set +e
pf_xauth_lock="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/locked_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_lock_rc=$?
pf_xauth_lock_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/locked_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_xauth_lock.err")"
pf_xauth_lock_js_rc=$?
pf_xauth_lock_l="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/locked_l_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_lock_l_rc=$?
pf_xauth_nonreg="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/nonregular_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_nonreg_rc=$?
ln -sfn "$preflight_xauth_dir/missing-target" "$preflight_xauth_dir/broken_xauth"
pf_xauth_broken="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/broken_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_broken_rc=$?
ln -sfn "$preflight_xauth_dir/valid_xauth" "$preflight_xauth_dir/linked_xauth"
pf_xauth_linked="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/linked_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_linked_rc=$?
pf_xauth_valid="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/valid_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_valid_rc=$?
pf_xauth_absent="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/absent_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_absent_rc=$?
pf_xauth_wayland="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/locked_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_wayland_rc=$?
set -e
if [[ $pf_xauth_lock_rc -ne 0 || "$pf_xauth_lock" != *"Xauthority: WARN"* ||
  "$pf_xauth_lock" != *"stale xauth lock $preflight_xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix"* ||
  "$pf_xauth_lock" != *"Preflight: PASS"* ||
  $pf_xauth_lock_js_rc -ne 0 || -s "$preflight_dir/js_xauth_lock.err" ||
  $pf_xauth_lock_l_rc -ne 0 || "$pf_xauth_lock_l" != *"Xauthority: WARN"* ||
  "$pf_xauth_lock_l" != *"$preflight_xauth_dir/locked_l_xauth is busy — retry"* || "$pf_xauth_lock_l" == *"rm -f"* ||
  $pf_xauth_nonreg_rc -ne 0 || "$pf_xauth_nonreg" != *"Xauthority: WARN"* ||
  "$pf_xauth_nonreg" != *"is a directory, not a file — move it aside with: $pf_xauth_dir_move)"* ||
  $pf_xauth_broken_rc -ne 0 || "$pf_xauth_broken" != *"$preflight_xauth_dir/broken_xauth is a broken symlink — remove it with: rm -f $preflight_xauth_dir/broken_xauth"* ||
  $pf_xauth_linked_rc -ne 0 || "$pf_xauth_linked" == *"Xauthority"* ||
  $pf_xauth_valid_rc -ne 0 || "$pf_xauth_valid" == *"Xauthority"* ||
  $pf_xauth_absent_rc -ne 0 || "$pf_xauth_absent" == *"Xauthority"* ||
  $pf_xauth_wayland_rc -ne 0 || "$pf_xauth_wayland" == *"Xauthority"* ]] ||
  ! JSON_OUT="$pf_xauth_lock_js" EXP_LOCK="$preflight_xauth_dir/locked_xauth-c" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Xauthority"]["status"] == "warn"
assert f"stale xauth lock {os.environ['EXP_LOCK']}" in checks["Xauthority"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [x11 xauthority preflight lock=$pf_xauth_lock_rc/$pf_xauth_lock_js_rc/$pf_xauth_lock_l_rc nonreg=$pf_xauth_nonreg_rc valid=$pf_xauth_valid_rc absent=$pf_xauth_absent_rc wayland=$pf_xauth_wayland_rc]"
fi

if [[ $EUID -ne 0 ]]; then
  : >"$preflight_xauth_dir/unreadable_xauth"
  chmod 000 "$preflight_xauth_dir/unreadable_xauth"
  set +e
  pf_xauth_unr="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
    "${preflight_env[@]}" \
    XAUTHORITY_FILE="$preflight_xauth_dir/unreadable_xauth" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_xauth_unr_rc=$?
  set -e
  chmod 600 "$preflight_xauth_dir/unreadable_xauth"
  if [[ $pf_xauth_unr_rc -ne 0 || "$pf_xauth_unr" != *"Xauthority: WARN"* ||
    "$pf_xauth_unr" != *"chmod 600 $preflight_xauth_dir/unreadable_xauth"* ||
    "$pf_xauth_unr" != *"Preflight: PASS"* ]]; then
    preflight_ok=0
    preflight_report+=" [x11 unreadable xauthority preflight rc=$pf_xauth_unr_rc out=$pf_xauth_unr]"
  fi
fi

# Apply each printed directory move twice under a HOME with a space, using the fixture's sudo.
check_xauth_dir_move() {
  local dir="$1" sudo_prefix="$2" cmd="$3" expected
  printf -v expected '%smv -T --backup=numbered -- %q %q' "$sudo_prefix" "$dir" "$dir.lightxdm-moved"
  [[ "$cmd" == "$expected" ]] || return 1
  PATH="$STUB_BIN:$PATH" bash -c "$cmd" || return 1
  mkdir -- "$dir" || return 1
  printf 'second\n' >"$dir/contents" || return 1
  PATH="$STUB_BIN:$PATH" bash -c "$cmd" || return 1
  [[ ! -e "$dir" && "$(<"$dir.lightxdm-moved/contents")" == second &&
    "$(<"$dir.lightxdm-moved.~1~/contents")" == first ]]
}

pf_xauth_sp_home="$preflight_xauth_dir/home sp"
mkdir -p "$pf_xauth_sp_home/.Xauthority"
printf 'first\n' >"$pf_xauth_sp_home/.Xauthority/contents"
age_xauthority_lock "$pf_xauth_sp_home/.Xauthority-c"
set +e
pf_xauth_sp="$(env -i HOME="$pf_xauth_sp_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_sp_rc=$?
set -e
pf_xauth_move="${pf_xauth_sp#*"$pf_xauth_sp_home/.Xauthority is a directory, not a file — move it aside with: "}"
if [[ $pf_xauth_sp_rc -ne 0 || "$pf_xauth_sp" != *"Xauthority: WARN"* ||
  "$pf_xauth_sp" != *"stale xauth lock $pf_xauth_sp_home/.Xauthority-c — run $CMD_INSTALL --fix"* ||
  "$pf_xauth_sp" != *"Preflight: PASS"* ]] ||
  ! check_xauth_dir_move "$pf_xauth_sp_home/.Xauthority" 'sudo ' "${pf_xauth_move%%"; possibly stale xauth lock"*}"; then
  preflight_ok=0
  preflight_report+=" [x11 xauthority path with space preflight rc=$pf_xauth_sp_rc out=$pf_xauth_sp]"
fi

# The same for a broken symlink with a lock directory, and for a FIFO
ln -sfn "$preflight_xauth_dir/missing-target" "$pf_xauth_sp_home/broken"
mkdir -p "$pf_xauth_sp_home/broken-c"
printf 'first\n' >"$pf_xauth_sp_home/broken-c/contents"
mkfifo "$pf_xauth_sp_home/fifo"
printf -v pf_xauth_sp_dq '%q' "$pf_xauth_sp_home"
set +e
pf_xauth_sp_broken="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$pf_xauth_sp_home/broken" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_sp_broken_rc=$?
pf_xauth_sp_fifo="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$pf_xauth_sp_home/fifo" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_sp_fifo_rc=$?
set -e
pf_xauth_move="${pf_xauth_sp_broken#*"xauth lock directory $pf_xauth_sp_home/broken-c — move it aside with: "}"
if [[ $pf_xauth_sp_broken_rc -ne 0 || $pf_xauth_sp_fifo_rc -ne 0 ||
  "$pf_xauth_sp_broken" != *"$pf_xauth_sp_home/broken is a broken symlink — remove it with: rm -f $pf_xauth_sp_dq/broken;"* ||
  "$pf_xauth_sp_fifo" != *"$pf_xauth_sp_home/fifo is not a regular file — remove it with: rm -f $pf_xauth_sp_dq/fifo)"* ]] ||
  ! check_xauth_dir_move "$pf_xauth_sp_home/broken-c" '' "${pf_xauth_move%%")"$'\n'*}"; then
  preflight_ok=0
  preflight_report+=" [x11 xauthority broken/fifo path with space preflight rc=$pf_xauth_sp_broken_rc/$pf_xauth_sp_fifo_rc out=$pf_xauth_sp_broken$pf_xauth_sp_fifo]"
fi

preflight_kmod_dir="$preflight_dir/kmod_fixtures"
preflight_kmod_bin="$preflight_kmod_dir/bin"
mkdir -p "$preflight_kmod_bin" "$preflight_kmod_dir/present/6.12.1-arch1-1" "$preflight_kmod_dir/updated/6.12.2-arch1-1" "$preflight_kmod_dir/empty"
for b in cut dirname grep readlink stat date find id getent sudo pacman systemctl locale; do
  ln -sf "$preflight_bin/$b" "$preflight_kmod_bin/$b"
done
cat >"$preflight_kmod_bin/uname" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-r" ]; then
  echo "${PREFLIGHT_UNAME_R:-6.12.1-arch1-1}"
  exit 0
fi
exit 1
EOF
chmod +x "$preflight_kmod_bin/uname"

set +e
pf_kmod_warn="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/updated" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_kmod_warn_rc=$?
set -e
if [[ $pf_kmod_warn_rc -ne 0 || "$pf_kmod_warn" != *"Kernel modules: WARN"* ||
  "$pf_kmod_warn" != *"running kernel 6.12.1-arch1-1 has no modules in $preflight_kmod_dir/updated (kernel updated without a reboot) — reboot before starting the desktop"* ||
  "$pf_kmod_warn" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [missing kernel modules preflight prose rc=$pf_kmod_warn_rc out=$pf_kmod_warn]"
fi

set +e
pf_kmod_warn_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/updated" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_kmod_warn.err")"
pf_kmod_warn_js_rc=$?
set -e
if [[ $pf_kmod_warn_js_rc -ne 0 || -s "$preflight_dir/js_kmod_warn.err" ]] ||
  ! JSON_OUT="$pf_kmod_warn_js" EXP_DIR="$preflight_kmod_dir/updated" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
exp_dir = os.environ["EXP_DIR"]
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Kernel modules"]["status"] == "warn"
assert checks["Kernel modules"]["detail"] == (
    f"running kernel 6.12.1-arch1-1 has no modules in {exp_dir} "
    "(kernel updated without a reboot) — reboot before starting the desktop"
)
PY
then
  preflight_ok=0
  preflight_report+=" [missing kernel modules preflight json rc=$pf_kmod_warn_js_rc err=$(<"$preflight_dir/js_kmod_warn.err") out=$pf_kmod_warn_js]"
fi

set +e
pf_kmod_ok="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/present" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_kmod_ok_rc=$?
pf_kmod_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/empty" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_kmod_empty_rc=$?
set -e
if [[ $pf_kmod_ok_rc -ne 0 || "$pf_kmod_ok" == *"Kernel modules"* ||
  "$pf_kmod_ok" != *"Preflight: PASS"* ||
  $pf_kmod_empty_rc -ne 0 || "$pf_kmod_empty" == *"Kernel modules"* ||
  "$pf_kmod_empty" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [present/empty kernel modules preflight rc=$pf_kmod_ok_rc/$pf_kmod_empty_rc out=$pf_kmod_ok | $pf_kmod_empty]"
fi

preflight_decoy_root="$preflight_dir/decoy_session_root"
preflight_decoy_home="$preflight_dir/decoy_home"
mkdir -p "$preflight_decoy_root/usr/share/xsessions" "$preflight_decoy_root/usr/share/wayland-sessions" \
  "$preflight_decoy_root/usr/bin" "$preflight_decoy_home/.local/share/xsessions"
cat >"$preflight_decoy_root/usr/bin/decoy-wm" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$preflight_decoy_root/usr/bin/decoy-wm"
cat >"$preflight_decoy_root/usr/share/xsessions/decoy-wm.desktop" <<'EOF'
[Desktop Entry]
Name=Decoy WM
Exec=/usr/bin/decoy-wm
TryExec=/usr/bin/decoy-wm
Type=Application
EOF
cat >"$preflight_decoy_home/.local/share/xsessions/decoy-user-wm.desktop" <<'EOF'
[Desktop Entry]
Name=Decoy User WM
Exec=id
Type=Application
EOF
# A Wayland entry missing the Plasma wrapper's target is ready only when its template exists and passes the gate's
# checks of a reused template (check_reused_session_template).
mkdir -p "$preflight_decoy_root/usr/lib"
cp "$SESSION_ROOT/usr/lib/plasma-dbus-run-session-if-needed" "$preflight_decoy_root/usr/lib/"
cat >"$preflight_decoy_root/usr/share/wayland-sessions/decoy-wl.desktop" <<'EOF'
[Desktop Entry]
Name=Decoy Wayland
Exec=/usr/lib/plasma-dbus-run-session-if-needed /usr/bin/decoy-missing-helper
Type=Application
EOF
preflight_decoy_tmpl_home="$preflight_dir/decoy_tmpl_home"
mkdir -p "$preflight_decoy_tmpl_home/.config/lightxdm"
printf '#!/bin/bash\nexec /usr/bin/decoy-wm\n' >"$preflight_decoy_tmpl_home/.config/lightxdm/.wayland-session-decoy-wl"
# Without startx on PATH the X11 Decoy WM is not ready, as --install-session would refuse it.
set +e
pf_decoy_nostartx_js="$(env -i HOME="$preflight_decoy_tmpl_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_decoy_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_decoy_nostartx.err")"
pf_decoy_nostartx_js_rc=$?
set -e
# X11 entries count as ready only with startx on PATH.
printf '#!/bin/sh\nexit 0\n' >"$preflight_bin/startx"
chmod +x "$preflight_bin/startx"

set +e
pf_decoy_ignored="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_decoy_ignored_rc=$?
pf_decoy_ignored_js="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_decoy_ignored.err")"
pf_decoy_ignored_js_rc=$?
pf_decoy_active="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_decoy_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_decoy_active_rc=$?
pf_decoy_active_js="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_decoy_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_decoy_active.err")"
pf_decoy_active_js_rc=$?
set -e
rm -f "$preflight_bin/startx"
if [[ $pf_decoy_ignored_rc -ne 0 || "$pf_decoy_ignored" != *"Detected desktop(s): none installed"* ||
  "$pf_decoy_ignored" == *"Detected custom session(s)"* ||
  "$pf_decoy_ignored" == *"Decoy WM"* || "$pf_decoy_ignored" == *"Decoy User WM"* ||
  "$pf_decoy_ignored" != *"--list-sessions"* ||
  $pf_decoy_ignored_js_rc -ne 0 || -s "$preflight_dir/js_decoy_ignored.err" ||
  $pf_decoy_active_rc -ne 0 ||
  "$pf_decoy_active" != *"Detected custom session(s): Decoy WM ($preflight_decoy_root/usr/share/xsessions/decoy-wm.desktop)"* ||
  "$pf_decoy_active" == *"Decoy User WM"* ||
  "$pf_decoy_active" != *"--install-session "*"decoy-wm.desktop --dry-run"* ||
  $pf_decoy_active_js_rc -ne 0 || -s "$preflight_dir/js_decoy_active.err" ||
  $pf_decoy_nostartx_js_rc -ne 0 || -s "$preflight_dir/js_decoy_nostartx.err" ]] ||
  ! IGNORED_JSON="$pf_decoy_ignored_js" ACTIVE_JSON="$pf_decoy_active_js" NOSTARTX_JSON="$pf_decoy_nostartx_js" \
    DECOY_ENTRY="$preflight_decoy_root/usr/share/xsessions/decoy-wm.desktop" \
    DECOY_WL_ENTRY="$preflight_decoy_root/usr/share/wayland-sessions/decoy-wl.desktop" \
    PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
ignored = json.loads(os.environ["IGNORED_JSON"])
active = json.loads(os.environ["ACTIVE_JSON"])
nostartx = json.loads(os.environ["NOSTARTX_JSON"])
decoy_entry = os.environ["DECOY_ENTRY"]
assert nostartx["detected_custom_sessions"] == [os.environ["DECOY_WL_ENTRY"]], nostartx
assert ignored["ready"] is True and ignored["detected_custom_sessions"] == [], ignored
ignored_checks = {c["name"]: c for c in ignored["checks"]}
assert "Detected custom session(s)" not in ignored_checks, ignored_checks
assert active["ready"] is True and active["detected_custom_sessions"] == [decoy_entry], active
active_checks = {c["name"]: c for c in active["checks"]}
assert active_checks["Detected custom session(s)"]["status"] == "info", active_checks
assert f"Decoy WM ({decoy_entry})" in active_checks["Detected custom session(s)"]["detail"], active_checks
PY
then
  preflight_ok=0
  preflight_report+=" [session_root decoy isolation rc=$pf_decoy_ignored_rc/$pf_decoy_ignored_js_rc/$pf_decoy_active_rc/$pf_decoy_active_js_rc/$pf_decoy_nostartx_js_rc ignored=$pf_decoy_ignored active=$pf_decoy_active nostartx=$pf_decoy_nostartx_js]"
fi

# A state path the install refuses (check_install_choices_path) is a preflight blocker with the installer's own text,
# in place of the "Existing setup" note; a symlinked install-choices in a writable state directory, which the install
# replaces, stays a note and passes. Each row: label|HOME|XDG_STATE_HOME (empty: unset)|expected rc|expected State
# directory detail (empty: no such row)|expected Existing setup detail (empty: no such row)|expected start of the Home
# directory detail (empty: no Home directory failure).
run_pf_state() {
  env -i HOME="$1" ${2:+"XDG_STATE_HOME=$2"} USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" "${@:3}"
}
pf_state_rows=()
# A readable install-choices behind a symlinked ~/.local/state: the install refuses the link.
pf_symstate_home="$preflight_dir/symstate_home"
mkdir -p "$pf_symstate_home/.local" "$preflight_dir/symstate_target/lightxdm"
printf 'de=xfce\nno_packages=1\n' >"$preflight_dir/symstate_target/lightxdm/install-choices"
ln -s "$preflight_dir/symstate_target" "$pf_symstate_home/.local/state"
pf_state_rows+=("symlinked state|$pf_symstate_home||1|$pf_symstate_home/.local/state is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run.|")
# A regular file in place of ~/.local.
pf_state_file_home="$preflight_dir/state_file_home"
mkdir -p "$pf_state_file_home"
: >"$pf_state_file_home/.local"
pf_state_rows+=("file ancestor|$pf_state_file_home||1|$pf_state_file_home/.local is not a directory; make it a real directory, then re-run.|")
# An out-of-HOME XDG_STATE_HOME below a symlinked directory: the user repoints XDG_STATE_HOME.
pf_state_xdg_home="$preflight_dir/state_xdg_home"
mkdir -p "$pf_state_xdg_home" "$preflight_dir/state_xdg_real/state"
ln -s "$preflight_dir/state_xdg_real" "$preflight_dir/state_xdg_link"
pf_state_rows+=("out-of-HOME symlinked parent|$pf_state_xdg_home|$preflight_dir/state_xdg_link/state|1|$preflight_dir/state_xdg_link is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks, then re-run.|")
# A symlinked install-choices in a writable state directory passes: the install replaces the link.
pf_state_link_home="$preflight_dir/state_link_home"
mkdir -p "$pf_state_link_home/.local/state/lightxdm"
printf 'de=xfce\nno_packages=1\n' >"$preflight_dir/state_link_choices"
ln -s "$preflight_dir/state_link_choices" "$pf_state_link_home/.local/state/lightxdm/install-choices"
pf_state_rows+=("symlinked choices file|$pf_state_link_home||0||symlink ignored at $pf_state_link_home/.local/state/lightxdm/install-choices — inspect with: $CMD_INSTALL --status")
# A state directory lightXDM can search but not write: the install could not save the choices. Root writes anyway.
pf_state_ro_home="$preflight_dir/state_ro_home"
pf_state_ro_dir="$pf_state_ro_home/.local/state/lightxdm"
mkdir -p "$pf_state_ro_dir"
if [[ $EUID -ne 0 ]]; then
  chmod 0500 "$pf_state_ro_dir"
  printf -v pf_state_ro_fix 'chmod u+rwx -- %q' "$pf_state_ro_dir"
  pf_state_rows+=("unwritable state directory|$pf_state_ro_home||1|Cannot search or write $pf_state_ro_dir for $pf_state_ro_dir/install-choices; fix permissions on $pf_state_ro_dir ($pf_state_ro_fix) and re-run.|")
fi
# A state directory lightXDM cannot search, holding install-choices: the search walk refuses it. Root searches anyway.
pf_state_nox_home="$preflight_dir/state_nox_home"
pf_state_nox_dir="$pf_state_nox_home/.local/state/lightxdm"
mkdir -p "$pf_state_nox_dir"
printf 'de=xfce\nno_packages=1\n' >"$pf_state_nox_dir/install-choices"
if [[ $EUID -ne 0 ]]; then
  chmod 0600 "$pf_state_nox_dir"
  printf -v pf_state_nox_fix 'chmod u+rwx -- %q' "$pf_state_nox_dir"
  pf_state_rows+=("unsearchable state directory|$pf_state_nox_home||1|Cannot search or write $pf_state_nox_dir for $pf_state_nox_dir/install-choices; fix permissions on $pf_state_nox_dir ($pf_state_nox_fix) and re-run.|")
fi
# A directory in place of install-choices, in a writable state directory: the user removes it.
pf_state_dirfile_home="$preflight_dir/state_dirfile_home"
mkdir -p "$pf_state_dirfile_home/.local/state/lightxdm/install-choices"
pf_state_rows+=("directory install-choices|$pf_state_dirfile_home||1|$pf_state_dirfile_home/.local/state/lightxdm/install-choices is not a regular file; remove it, then re-run.|")
# An install-choices lightXDM cannot read. Root reads it anyway.
pf_state_unread_home="$preflight_dir/state_unread_home"
pf_state_unread_file="$pf_state_unread_home/.local/state/lightxdm/install-choices"
mkdir -p "${pf_state_unread_file%/*}"
printf 'de=xfce\nno_packages=1\n' >"$pf_state_unread_file"
if [[ $EUID -ne 0 ]]; then
  chmod 0200 "$pf_state_unread_file"
  printf -v pf_state_unread_fix 'chmod u+r -- %q' "$pf_state_unread_file"
  pf_state_rows+=("unreadable install-choices|$pf_state_unread_home||1|Cannot read $pf_state_unread_file; fix permissions on $pf_state_unread_file ($pf_state_unread_fix) and re-run.|")
fi
# A HOME symlink root alone does not control (its target's parent is writable by others), over a state path the
# install refuses: the Home directory check fails alone, as the walk-up would climb out of that home.
pf_state_badhome_parent="$preflight_dir/state_badhome_parent"
mkdir -p "$pf_state_badhome_parent/home"
chmod 0777 "$pf_state_badhome_parent"
: >"$pf_state_badhome_parent/home/.local"
ln -s "$pf_state_badhome_parent/home" "$preflight_dir/state_badhome_link"
pf_state_rows+=("failing home|$preflight_dir/state_badhome_link||1|||$preflight_dir/state_badhome_link is a symlink to ")
for pf_state_row in "${pf_state_rows[@]}"; do
  IFS='|' read -r pf_state_label pf_state_home pf_state_xdg pf_state_want_rc pf_state_want pf_state_want_setup \
    pf_state_want_home <<<"$pf_state_row"
  pf_state_rc=0
  pf_state_out="$(run_pf_state "$pf_state_home" "$pf_state_xdg" --preflight 2>&1)" || pf_state_rc=$?
  pf_state_js_rc=0
  pf_state_js="$(run_pf_state "$pf_state_home" "$pf_state_xdg" --preflight --json 2>"$preflight_dir/js_state.err")" ||
    pf_state_js_rc=$?
  if [[ -n "$pf_state_want_home" ]]; then
    pf_state_want_out="Home directory: FAIL ($pf_state_want_home"
    pf_state_want_summary="Preflight: FAIL (1 blocker(s) found above)"
  elif [[ $pf_state_want_rc -eq 1 ]]; then
    pf_state_want_out="State directory: FAIL ($pf_state_want)"
    pf_state_want_summary="Preflight: FAIL (1 blocker(s) found above)"
  else
    pf_state_want_out="Existing setup: $pf_state_want_setup"
    pf_state_want_summary="Preflight: PASS (ready to run lightXDM installer)"
  fi
  if [[ $pf_state_rc -ne $pf_state_want_rc || $pf_state_js_rc -ne $pf_state_want_rc || -s "$preflight_dir/js_state.err" ||
    "$pf_state_out" != *"$pf_state_want_out"* || "$pf_state_out" != *"$pf_state_want_summary"* ||
    "$pf_state_out$pf_state_js" == *"unreadable"* ||
    ( -z "$pf_state_want" && "$pf_state_out" == *"State directory"* ) ||
    ( -z "$pf_state_want_home" && "$pf_state_out" == *"Home directory: FAIL"* ) ]] ||
    ! JSON_OUT="$pf_state_js" WANT_RC="$pf_state_want_rc" WANT="$pf_state_want" WANT_SETUP="$pf_state_want_setup" \
      WANT_HOME="$pf_state_want_home" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
fail = os.environ["WANT_RC"] == "1"
assert d["ready"] is (not fail) and d["blockers"] == (1 if fail else 0), d
rows = lambda name: [(c["status"], c["detail"]) for c in d["checks"] if c["name"] == name]
want, setup, home = os.environ["WANT"], os.environ["WANT_SETUP"], os.environ["WANT_HOME"]
assert rows("State directory") == ([("fail", want)] if want else []), d["checks"]
assert rows("Existing setup") == ([("info", setup)] if setup else []), d["checks"]
home_rows = rows("Home directory")
if home:
    assert len(home_rows) == 1 and home_rows[0][0] == "fail" and home_rows[0][1].startswith(home), d["checks"]
else:
    assert all(status != "fail" for status, _ in home_rows), d["checks"]
PY
  then
    preflight_ok=0
    preflight_report+=" [state path $pf_state_label: rc=$pf_state_rc/$pf_state_js_rc out=$pf_state_out json=$pf_state_js err=$(<"$preflight_dir/js_state.err")]"
  fi
done
chmod 0755 "$pf_state_ro_dir" "$pf_state_nox_dir" "$pf_state_badhome_parent"
chmod 0644 "$pf_state_unread_file"

if [[ $preflight_ok -eq 1 ]]; then
  pass "install.sh --preflight validates host readiness, shell hints, and next steps cleanly without sudo or side effects"
else
  fail "install.sh --preflight:$preflight_report"
fi

# preflight_env keeps env -i --preflight off the host's display-manager configs and DM record.
pf_dm_trace_report=""
pf_dm_trace_file="$preflight_dir/dm_isolation.trace"
pf_dm_trace_state="$preflight_dir/missing-dm-state"
for pf_trace_dm in lightdm sddm gdm lxdm; do
  pf_trace_rc=0
  env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="${pf_trace_dm}.service" \
    "${preflight_env[@]}" \
    PS4='+ ' "$preflight_bash" -x "$REPO_ROOT/install.sh" --preflight >/dev/null 2>"$pf_dm_trace_file" || pf_trace_rc=$?
  if [[ $pf_trace_rc -ne 0 ]]; then
    pf_dm_trace_report+=" [$pf_trace_dm: rc=$pf_trace_rc]"
  fi
  if [[ "$pf_trace_dm" == lightdm ]]; then
    if ! grep -Fxq -- "+ [[ ! -L $pf_dm_trace_state ]]" "$pf_dm_trace_file" ||
      grep -Fq -- "/etc/lightxdm/disabled-display-managers" "$pf_dm_trace_file"; then
      pf_dm_trace_report+=" [DM_STATE_FILE: expected $pf_dm_trace_state, not /etc/lightxdm/disabled-display-managers]"
    fi
  fi
  case "$pf_trace_dm" in
    lightdm)
      pf_trace_lightdm_dirs=()
      read -r -a pf_trace_lightdm_dirs <<<"$LIGHTDM_CONF_DIRS" || true
      pf_trace_lightdm_dirs_ok=1
      if [[ ${#pf_trace_lightdm_dirs[@]} -gt 0 ]]; then
        for pf_trace_lightdm_dir in "${pf_trace_lightdm_dirs[@]}"; do
          pf_trace_lightdm_dir="${pf_trace_lightdm_dir%/}"
          [[ -n "$pf_trace_lightdm_dir" ]] || pf_trace_lightdm_dir="/"
          grep -Fxq -- "+ [[ ! -L $pf_trace_lightdm_dir ]]" "$pf_dm_trace_file" || pf_trace_lightdm_dirs_ok=0
        done
      else
        pf_trace_lightdm_dirs_ok=0
      fi
      if [[ $pf_trace_lightdm_dirs_ok -ne 1 ]] ||
        grep -Fq -- "/usr/share/lightdm/lightdm.conf.d" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/xdg/lightdm/lightdm.conf.d" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/lightdm/lightdm.conf.d" "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [LIGHTDM_CONF_DIRS: expected $LIGHTDM_CONF_DIRS, not /usr/share/lightdm/lightdm.conf.d, /etc/xdg/lightdm/lightdm.conf.d or /etc/lightdm/lightdm.conf.d]"
      fi
      if ! grep -Fxq -- "+ [[ ! -L $LIGHTDM_CONF ]]" "$pf_dm_trace_file" ||
        grep -Eq -- '(^|[[:space:]=])'\''?/etc/lightdm/lightdm\.conf([[:space:]'\'']|$)' "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [LIGHTDM_CONF: expected $LIGHTDM_CONF, not /etc/lightdm/lightdm.conf]"
      fi
      ;;
    sddm)
      pf_trace_sddm_dirs=()
      read -r -a pf_trace_sddm_dirs <<<"$SDDM_CONF_DIRS" || true
      pf_trace_sddm_dirs_ok=1
      if [[ ${#pf_trace_sddm_dirs[@]} -gt 0 ]]; then
        for pf_trace_sddm_dir in "${pf_trace_sddm_dirs[@]}"; do
          pf_trace_sddm_dir="${pf_trace_sddm_dir%/}"
          [[ -n "$pf_trace_sddm_dir" ]] || pf_trace_sddm_dir="/"
          grep -Fxq -- "+ [[ ! -L $pf_trace_sddm_dir ]]" "$pf_dm_trace_file" || pf_trace_sddm_dirs_ok=0
        done
      else
        pf_trace_sddm_dirs_ok=0
      fi
      if [[ $pf_trace_sddm_dirs_ok -ne 1 ]] ||
        grep -Fq -- "/usr/lib/sddm/sddm.conf.d" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/sddm.conf.d" "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [SDDM_CONF_DIRS: expected $SDDM_CONF_DIRS, not /usr/lib/sddm/sddm.conf.d or /etc/sddm.conf.d]"
      fi
      if ! grep -Fxq -- "+ [[ ! -L $SDDM_CONF ]]" "$pf_dm_trace_file" ||
        grep -Eq -- '(^|[[:space:]=])'\''?/etc/sddm\.conf([[:space:]'\'']|$)' "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [SDDM_CONF: expected $SDDM_CONF, not /etc/sddm.conf]"
      fi
      ;;
    gdm)
      if ! grep -Fxq -- "+ [[ ! -L $GDM_CUSTOM_CONF ]]" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/gdm/custom.conf" "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [GDM_CUSTOM_CONF: expected $GDM_CUSTOM_CONF, not /etc/gdm/custom.conf]"
      fi
      ;;
    lxdm)
      if ! grep -Fxq -- "+ [[ ! -L $LXDM_CONF ]]" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/lxdm/lxdm.conf" "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [LXDM_CONF: expected $LXDM_CONF, not /etc/lxdm/lxdm.conf]"
      fi
      ;;
  esac
done
rm -f -- "$pf_dm_trace_file"
if [[ -z "$pf_dm_trace_report" ]]; then
  pass "install.sh --preflight env -i trace stays on fixture display-manager configs and DM record"
else
  fail "install.sh --preflight DM config isolation:$pf_dm_trace_report"
fi

# --- install.sh --list-packages login-flag guard ---
lp_flag_dir="$TMP_DIR/list_packages_login_flags"
lp_flag_home="$lp_flag_dir/home"
lp_flag_bin="$lp_flag_dir/bin"
lp_flag_err="$lp_flag_dir/err"
lp_flag_log="$lp_flag_dir/stub.log"
mkdir -p "$lp_flag_home" "$lp_flag_bin"
cat >"$lp_flag_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"
exit 1
EOF
chmod +x "$lp_flag_bin/sudo"

lp_flag_report=""
lp_flag_err_msg="--list-packages cannot be combined with --setup-shell, --setup-gpg, --autologin or --password-login."
for lp_flag_case in \
  "--list-packages --de i3 --no-keyring --autologin|$lp_flag_err_msg" \
  "--no-keyring --autologin --list-packages --de i3|$lp_flag_err_msg" \
  "--list-packages --de i3 --autologin|--autologin requires --no-keyring" \
  "--list-packages --de i3 --password-login|$lp_flag_err_msg" \
  "--list-packages --de i3 --no-keyring --password-login|$lp_flag_err_msg" \
  "--password-login --list-packages --de i3|$lp_flag_err_msg"; do
  IFS='|' read -r lp_flag_args_str lp_flag_expect_err <<<"$lp_flag_case"
  read -r -a lp_flag_argv <<<"$lp_flag_args_str"
  : >"$lp_flag_log"
  : >"$lp_flag_err"
  set +e
  lp_flag_out="$(
    HOME="$lp_flag_home" STUB_LOG="$lp_flag_log" PATH="$lp_flag_bin:$STUB_BIN:$PATH" \
      bash "$REPO_ROOT/install.sh" "${lp_flag_argv[@]}" 2>"$lp_flag_err"
  )"
  lp_flag_rc=$?
  set -e
  lp_flag_err_text="$(<"$lp_flag_err")"
  if [[ $lp_flag_rc -ne 1 || -n "$lp_flag_out" || -s "$lp_flag_log" ||
    -n "$(ls -A "$lp_flag_home")" ||
    "$lp_flag_err_text" != *"$lp_flag_expect_err"* ||
    "$lp_flag_err_text" != *"Usage: "* ]]; then
    lp_flag_report+=" [reject($lp_flag_args_str): rc=$lp_flag_rc, out=$lp_flag_out, err=$lp_flag_err_text, log=$(<"$lp_flag_log")]"
  fi
done

for lp_flag_plain_case in \
  "--list-packages --de i3|i3" \
  "--list-packages --de i3 --no-keyring|i3 --no-keyring"; do
  IFS='|' read -r lp_flag_args_str lp_flag_fn_args_str <<<"$lp_flag_plain_case"
  read -r -a lp_flag_argv <<<"$lp_flag_args_str"
  read -r -a lp_flag_fn_argv <<<"$lp_flag_fn_args_str"
  lp_flag_expected="$(list_packages "${lp_flag_fn_argv[@]}")"
  : >"$lp_flag_log"
  : >"$lp_flag_err"
  set +e
  lp_flag_out="$(
    HOME="$lp_flag_home" STUB_LOG="$lp_flag_log" PATH="$lp_flag_bin:$STUB_BIN:$PATH" \
      bash "$REPO_ROOT/install.sh" "${lp_flag_argv[@]}" 2>"$lp_flag_err"
  )"
  lp_flag_rc=$?
  set -e
  if [[ $lp_flag_rc -ne 0 || -s "$lp_flag_err" || -s "$lp_flag_log" ||
    -n "$(ls -A "$lp_flag_home")" || -z "$lp_flag_expected" ||
    "$lp_flag_out" != "$lp_flag_expected" ]]; then
    lp_flag_report+=" [plain($lp_flag_args_str): rc=$lp_flag_rc, out=$lp_flag_out, err=$(<"$lp_flag_err"), log=$(<"$lp_flag_log")]"
  fi
done

if [[ -z "$lp_flag_report" ]]; then
  pass "install.sh --list-packages rejects --autologin and --password-login with usage on stderr and leaves plain calls unchanged"
else
  fail "install.sh --list-packages login-flag guard:$lp_flag_report"
fi

# --- Exclusive install modes refuse every other option from parse_install_args ---
excl_dir="$TMP_DIR/exclusive_mode_options"
excl_bin="$excl_dir/bin"
excl_err="$excl_dir/err"
excl_sudo_log="$excl_dir/sudo.log"
excl_cmd_log="$excl_dir/cmd.log"
rm -rf "$excl_dir"
mkdir -p "$excl_bin"
cat >"$excl_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$EXCL_SUDO_LOG"
exit 99
EOF
cat >"$excl_bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >>"$EXCL_CMD_LOG"
exit 99
EOF
cat >"$excl_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"$EXCL_CMD_LOG"
exit 99
EOF
chmod +x "$excl_bin/sudo" "$excl_bin/pacman" "$excl_bin/systemctl"

# Derive the option list and placeholder values from parse_install_args so new options join automatically.
excl_opts=()
while IFS= read -r excl_spec; do
  [[ -n "$excl_spec" ]] || continue
  excl_name="${excl_spec%% *}"
  case "$excl_name" in
    -h | --help | --set-owner) continue ;;
  esac
  excl_opts+=("$excl_spec")
done < <(
  LC_ALL=C awk '
    function flush_arm(    i, val) {
      val = takes_arg ? (first_val != "" ? first_val : "placeholder") : ""
      for (i = 1; i <= n_arm_opts; i++) {
        print arm_opts[i] (val != "" ? " " val : "")
      }
      n_arm_opts = 0
      takes_arg = 0
      first_val = ""
    }
    /^parse_install_args\(\)/ { in_fn = 1; next }
    in_fn && /^\}/ { flush_arm(); exit }
    !in_fn { next }
    in_heredoc {
      line = $0
      if (heredoc_tab) sub(/^\t+/, "", line)
      if (line == heredoc_end) in_heredoc = 0
      next
    }
    /<<-?[\047"]?[A-Za-z_][A-Za-z0-9_]*[\047"]?[[:space:]]*$/ {
      s = $0
      heredoc_tab = (s ~ /<<-/)
      sub(/^.*<<-?/, "", s)
      gsub(/[\047"[:space:]]/, "", s)
      heredoc_end = s
      in_heredoc = 1
      next
    }
    /^[[:space:]]*case[[:space:]]/ { case_depth++; next }
    /^[[:space:]]*esac([[:space:]]|$)/ {
      if (case_depth == 1) flush_arm()
      case_depth--
      next
    }
    case_depth == 1 && /^[[:space:]]*\(?-.*\)/ {
      flush_arm()
      s = $0
      sub(/^[[:space:]]*\(?/, "", s)
      sub(/\).*$/, "", s)
      n = split(s, parts, /\|/)
      all_opts = (n > 0)
      for (i = 1; i <= n; i++) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[i])
        if (parts[i] !~ /^-[A-Za-z0-9-]+$/) all_opts = 0
      }
      if (all_opts) {
        for (i = 1; i <= n; i++) arm_opts[++n_arm_opts] = parts[i]
        if ($0 ~ /shift[[:space:]]+2/) takes_arg = 1
        if ($0 ~ /;;[[:space:]]*(#.*)?$/) flush_arm()
      }
      next
    }
    case_depth == 1 && n_arm_opts > 0 {
      if ($0 ~ /shift[[:space:]]+2/) takes_arg = 1
      if ($0 ~ /;;[[:space:]]*(#.*)?$/) flush_arm()
      next
    }
    case_depth == 2 && n_arm_opts > 0 && first_val == "" && /\)/ {
      s = $0
      sub(/^[[:space:]]*\(?/, "", s)
      sub(/\).*$/, "", s)
      n = split(s, parts, /\|/)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[1])
      if (parts[1] ~ /^[A-Za-z0-9_.-]+$/) first_val = parts[1]
    }
  ' "$REPO_ROOT/install.sh"
)

for excl_mode in --status --list-sessions --preflight --doctor; do
  excl_mode_home="$excl_dir/home-${excl_mode#--}"
  mkdir -p "$excl_mode_home"
  excl_report=""
  excl_checked=0
  excl_saw_self=0
  if [[ ${#excl_opts[@]} -lt 25 ]]; then
    excl_report+=" [extracted only ${#excl_opts[@]} options from parse_install_args (expected >= 25)]"
  fi
  case "$excl_mode" in
    --status) excl_mode_msg="--status cannot be combined with any other option." ;;
    --list-sessions) excl_mode_msg="--list-sessions cannot be combined with any other option (except --json)." ;;
    --preflight) excl_mode_msg="--preflight cannot be combined with any other option (except --json)." ;;
    --doctor) excl_mode_msg="--doctor cannot be combined with any other option (except --json)." ;;
  esac
  for excl_spec in "${excl_opts[@]}"; do
    excl_opt="${excl_spec%% *}"
    excl_val=""
    if [[ "$excl_spec" == *" "* ]]; then
      excl_val="${excl_spec#* }"
    fi
    if [[ "$excl_opt" == "--de" ]]; then
      excl_val="i3"
    fi
    if [[ "$excl_opt" == "$excl_mode" ]]; then
      excl_saw_self=1
      continue
    fi
    # All four exclusive modes allow --json.
    if [[ "$excl_opt" == "--json" ]]; then
      continue
    fi
    excl_argv=("$excl_mode" "$excl_opt")
    if [[ -n "$excl_val" ]]; then
      excl_argv+=("$excl_val")
    fi
    excl_checked=$((excl_checked + 1))

    # Earlier-dispatched exclusive modes in install_main report their own refusal first;
    # --gpg-ssh and --gpg-replace-pinentry also hit upfront --setup-gpg prerequisite checks before all four modes.
    excl_alt_msg=""
    case "$excl_mode:$excl_opt" in
      *:--gpg-ssh)
        excl_alt_msg="--gpg-ssh requires --setup-gpg <gnome|kwallet|auto>."
        ;;
      *:--gpg-replace-pinentry)
        excl_alt_msg="--gpg-replace-pinentry requires --setup-gpg <gnome|kwallet|auto>."
        ;;
      --list-sessions:--status | --preflight:--status | --doctor:--status)
        excl_alt_msg="--status cannot be combined with any other option."
        ;;
      --preflight:--list-sessions | --doctor:--list-sessions)
        excl_alt_msg="--list-sessions cannot be combined with any other option (except --json)."
        ;;
      --preflight:--shell-snippet | --doctor:--shell-snippet)
        excl_alt_msg="--shell-snippet cannot be combined with any other option."
        ;;
      --doctor:--preflight)
        excl_alt_msg="--preflight cannot be combined with any other option (except --json)."
        ;;
    esac

    : >"$excl_sudo_log"
    : >"$excl_cmd_log"
    : >"$excl_err"
    set +e
    excl_out="$(
      HOME="$excl_mode_home" USER=testuser PATH="$excl_bin:$STUB_BIN:$PATH" \
        EXCL_SUDO_LOG="$excl_sudo_log" EXCL_CMD_LOG="$excl_cmd_log" \
        bash "$REPO_ROOT/install.sh" "${excl_argv[@]}" 2>"$excl_err"
    )"
    excl_rc=$?
    set -e
    excl_err_text="$(<"$excl_err")"
    excl_msg_ok=0
    if [[ "$excl_err_text" == *"$excl_mode_msg"* ]] ||
      [[ -n "$excl_alt_msg" && "$excl_err_text" == *"$excl_alt_msg"* ]]; then
      excl_msg_ok=1
    fi
    if [[ $excl_rc -ne 1 || -n "$excl_out" || $excl_msg_ok -ne 1 ||
      "$excl_err_text" != *"Usage: "* || -s "$excl_sudo_log" || -s "$excl_cmd_log" ]]; then
      excl_report+=" [${excl_argv[*]}: rc=$excl_rc, out=$excl_out, err=$excl_err_text, sudo=$(<"$excl_sudo_log"), cmd=$(<"$excl_cmd_log")]"
    fi
  done
  if [[ $excl_saw_self -ne 1 ]]; then
    excl_report+=" [$excl_mode missing from extracted options]"
  fi
  if [[ -n "$(ls -A "$excl_mode_home")" ]]; then
    excl_report+=" [home modified: $(ls -A "$excl_mode_home")]"
  fi
  if [[ $excl_checked -lt 25 ]]; then
    excl_report+=" [checked only $excl_checked pairs (expected >= 25)]"
  fi
  if [[ -z "$excl_report" ]]; then
    pass "install.sh $excl_mode refuses all $excl_checked other parse_install_args options without sudo"
  else
    fail "install.sh $excl_mode exclusive-option refusal:$excl_report"
  fi
done

# Bash completion for lightxdm-* commands derived from --help text.
comp_dir="$TMP_DIR/bash_completions"
rm -rf "$comp_dir"
mkdir -p "$comp_dir/home" "$comp_dir/bin" "$comp_dir/mut_bin" "$comp_dir/cwd" \
  "$comp_dir/sess/usr/share/xsessions" "$comp_dir/sess/usr/share/wayland-sessions"
comp_sudo_log="$comp_dir/sudo.log"
comp_help_log="$comp_dir/help.log"
: >"$comp_sudo_log"
: >"$comp_help_log"

cat >"$comp_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$COMP_SUDO_LOG"
exit 99
EOF
chmod +x "$comp_dir/bin/sudo"

cat >"$comp_dir/mut_bin/lightxdm-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$COMP_HELP_LOG"
case "${COMP_MUTATE_MODE:-}" in
  drop)
    "$COMP_REAL_BIN/lightxdm-install" "$@" | grep -v '^  --setup-gpg '
    ;;
  add)
    "$COMP_REAL_BIN/lightxdm-install" "$@"
    printf '  --synthetic-flag <alpha|beta>  synthetic help-only option\n'
    ;;
  delist)
    "$COMP_REAL_BIN/lightxdm-install" "$@" | sed 's/configure this desktop: plasma gnome xfce lxqt lxde mate cinnamon budgie i3,/configure this desktop: plasma newde,/'
    ;;
  *)
    exec "$COMP_REAL_BIN/lightxdm-install" "$@"
    ;;
esac
EOF
chmod +x "$comp_dir/mut_bin/lightxdm-install"

# (a) Every --opt) label in parse_install_args except deprecated --no-polkit-rule is offered for
# lightxdm-install --<TAB>, plus prefix/value completion, once-per-shell caching, and --help mutation/addition.
mapfile -t comp_expected_install_opts < <(
  LC_ALL=C awk '
    /^parse_install_args\(\)/ { in_fn = 1; next }
    in_fn && /^\}/ { exit }
    !in_fn { next }
    in_heredoc {
      line = $0
      if (heredoc_tab) sub(/^\t+/, "", line)
      if (line == heredoc_end) in_heredoc = 0
      next
    }
    /<<-?[\047"]?[A-Za-z_][A-Za-z0-9_]*[\047"]?[[:space:]]*$/ {
      s = $0
      heredoc_tab = (s ~ /<<-/)
      sub(/^.*<<-?/, "", s)
      gsub(/[\047"[:space:]]/, "", s)
      heredoc_end = s
      in_heredoc = 1
      next
    }
    /^[[:space:]]*case[[:space:]]/ { case_depth++; next }
    /^[[:space:]]*esac([[:space:]]|$)/ { case_depth--; next }
    case_depth == 1 && /^[[:space:]]*\(?-.*\)/ {
      s = $0
      sub(/^[[:space:]]*\(?/, "", s)
      sub(/\).*$/, "", s)
      n = split(s, parts, /\|/)
      for (i = 1; i <= n; i++) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[i])
        if (parts[i] ~ /^--[A-Za-z0-9-]+$/ && parts[i] != "--no-polkit-rule") {
          print parts[i]
        }
      }
    }
  ' "$REPO_ROOT/install.sh"
)

comp_a_report=""
if [[ ${#comp_expected_install_opts[@]} -lt 30 ]]; then
  comp_a_report+=" [extracted only ${#comp_expected_install_opts[@]} options from parse_install_args]"
fi

set +e
comp_install_all="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_install_all_rc=$?
comp_install_gpg="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --setup-g)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  printf 'PREFIX:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --setup-gpg "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'VALUES:%s\n' "${COMPREPLY[*]}"
)"
comp_install_gpg_rc=$?
set -e

if [[ $comp_install_all_rc -ne 0 ]]; then
  comp_a_report+=" [all opts rc=$comp_install_all_rc]"
else
  mapfile -t comp_got_install_opts <<<"$comp_install_all"
  for comp_opt in "${comp_expected_install_opts[@]}"; do
    if ! grep -Fxq -- "$comp_opt" <<<"$comp_install_all"; then
      comp_a_report+=" [missing $comp_opt]"
    fi
  done
  if grep -Fxq -- "--no-polkit-rule" <<<"$comp_install_all"; then
    comp_a_report+=" [unexpected deprecated --no-polkit-rule]"
  fi
  if [[ ${#comp_got_install_opts[@]} -ne ${#comp_expected_install_opts[@]} ]]; then
    comp_a_report+=" [count mismatch: got ${#comp_got_install_opts[@]}, expected ${#comp_expected_install_opts[@]}]"
  fi
fi

if [[ $comp_install_gpg_rc -ne 0 ||
  "$comp_install_gpg" != $'PREFIX:--setup-gpg\nVALUES:gnome kwallet auto remove' ]]; then
  comp_a_report+=" [--setup-g/--setup-gpg: rc=$comp_install_gpg_rc, out=$comp_install_gpg]"
fi

# Caching check: two completions in one shell run --help only once.
: >"$comp_help_log"
set +e
comp_cache_out="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" \
    PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  COMP_WORDS=(lightxdm-install --setup-g)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  printf '%s\n' "${COMPREPLY[*]}"
)"
comp_cache_rc=$?
set -e
if [[ $comp_cache_rc -ne 0 || "$comp_cache_out" != "--setup-gpg" || "$(<"$comp_help_log")" != "--help" ]]; then
  comp_a_report+=" [cache check: rc=$comp_cache_rc, out=$comp_cache_out, log=$(tr '\n' ';' <"$comp_help_log")]"
fi

# Mutation check: removing one option line from --help drops it from completion.
: >"$comp_help_log"
set +e
comp_drop_out="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=drop \
    PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_drop_rc=$?
set -e
if [[ $comp_drop_rc -ne 0 ]] || grep -Fxq -- "--setup-gpg" <<<"$comp_drop_out" ||
  ! grep -Fxq -- "--setup-shell" <<<"$comp_drop_out"; then
  comp_a_report+=" [mutation drop --setup-gpg: rc=$comp_drop_rc]"
fi

# Addition check: a new option line added to --help appears with its <a|b> values without editing completion.
: >"$comp_help_log"
set +e
comp_add_out="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=add \
    PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --synt)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  printf 'OPT:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --synthetic-flag "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'VAL:%s\n' "${COMPREPLY[*]}"
)"
comp_add_rc=$?
set -e
if [[ $comp_add_rc -ne 0 || "$comp_add_out" != $'OPT:--synthetic-flag\nVAL:alpha beta' ]]; then
  comp_a_report+=" [mutation add option: rc=$comp_add_rc, out=$comp_add_out]"
fi

if [[ -s "$comp_sudo_log" || -n "$(ls -A "$comp_dir/home")" ]]; then
  comp_a_report+=" [side effect: sudo=$(<"$comp_sudo_log"), home=$(ls -A "$comp_dir/home")]"
fi

if [[ -z "$comp_a_report" ]]; then
  pass "bash completion for lightxdm-install covers all ${#comp_expected_install_opts[@]} parse_install_args options, caches --help, and tracks --help changes without sudo"
else
  fail "bash completion lightxdm-install options:$comp_a_report"
fi

# (b) --setup-shell, --login-mode, --autostart-delay, --session-journal, --de (built-ins + custom templates),
# and --install-session/--from-session <TAB>.
mkdir -p "$comp_dir/home/.config/lightxdm"
: >"$comp_dir/home/.config/lightxdm/.xinitrc-myx11"
: >"$comp_dir/home/.config/lightxdm/.wayland-session-mywl"
: >"$comp_dir/home/.config/lightxdm/.xinitrc-xfce"
: >"$comp_dir/home/.config/lightxdm/.xinitrc-xfce.broken"
: >"$comp_dir/sess/usr/share/xsessions/openbox.desktop"
: >"$comp_dir/sess/usr/share/wayland-sessions/sway.desktop"
: >"$comp_dir/cwd/local-wm.desktop"
mkdir -p "$comp_dir/cwd/sub"
: >"$comp_dir/cwd/sub/nested-wm.desktop"

comp_b_report=""
set +e
comp_b_out="$(
  cd "$comp_dir/cwd" || exit 1
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --setup-shell "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'SHELL:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --login-mode "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'LOGIN:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --autostart-delay "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'DELAY:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --crash-window "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'CWIN:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --session-journal "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'JOURNAL:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --de "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'DE:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'SESS:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --install-session sub/ne)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'SESS_SUB:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --from-session sw)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'FROM:%s\n' "${COMPREPLY[*]}"
)"
comp_b_rc=$?
set -e

comp_b_shell=""
comp_b_login=""
comp_b_delay=""
comp_b_cwin=""
comp_b_journal=""
comp_b_de=""
comp_b_sess=""
comp_b_sess_sub=""
comp_b_from=""
while IFS= read -r comp_b_line; do
  case "$comp_b_line" in
    SHELL:*) comp_b_shell="${comp_b_line#SHELL:}" ;;
    LOGIN:*) comp_b_login="${comp_b_line#LOGIN:}" ;;
    DELAY:*) comp_b_delay="${comp_b_line#DELAY:}" ;;
    CWIN:*) comp_b_cwin="${comp_b_line#CWIN:}" ;;
    JOURNAL:*) comp_b_journal="${comp_b_line#JOURNAL:}" ;;
    DE:*) comp_b_de="${comp_b_line#DE:}" ;;
    SESS:*) comp_b_sess="${comp_b_line#SESS:}" ;;
    SESS_SUB:*) comp_b_sess_sub="${comp_b_line#SESS_SUB:}" ;;
    FROM:*) comp_b_from="${comp_b_line#FROM:}" ;;
  esac
done <<<"$comp_b_out"

if [[ $comp_b_rc -ne 0 ]]; then
  comp_b_report+=" [rc=$comp_b_rc]"
fi
if [[ "$comp_b_shell" != "zsh fish auto remove" ]]; then
  comp_b_report+=" [--setup-shell got '$comp_b_shell', expected 'zsh fish auto remove']"
fi
if [[ "$comp_b_login" != "password autologin" ]]; then
  comp_b_report+=" [--login-mode got '$comp_b_login', expected 'password autologin']"
fi
if [[ "$comp_b_delay" != "off" ]]; then
  comp_b_report+=" [--autostart-delay got '$comp_b_delay', expected 'off']"
fi
if [[ "$comp_b_cwin" != "default" ]]; then
  comp_b_report+=" [--crash-window got '$comp_b_cwin', expected 'default']"
fi
if [[ "$comp_b_journal" != "on off" ]]; then
  comp_b_report+=" [--session-journal got '$comp_b_journal', expected 'on off']"
fi
for comp_de in plasma gnome xfce lxqt lxde mate cinnamon budgie i3 myx11 mywl; do
  if [[ " $comp_b_de " != *" $comp_de "* ]]; then
    comp_b_report+=" [--de missing '$comp_de' in '$comp_b_de']"
  fi
done
if [[ " $comp_b_de " == *" xfce.broken "* ]]; then
  comp_b_report+=" [--de offered broken backup in '$comp_b_de']"
fi
comp_xfce_count=0
for comp_de in $comp_b_de; do
  [[ "$comp_de" == "xfce" ]] && comp_xfce_count=$((comp_xfce_count + 1))
done
if [[ $comp_xfce_count -ne 1 ]]; then
  comp_b_report+=" [--de xfce count=$comp_xfce_count in '$comp_b_de']"
fi
for comp_sess in local-wm.desktop openbox.desktop sway.desktop; do
  if [[ " $comp_b_sess " != *" $comp_sess "* ]]; then
    comp_b_report+=" [--install-session missing '$comp_sess' in '$comp_b_sess']"
  fi
done
if [[ "$comp_b_sess_sub" != "sub/nested-wm.desktop" ]]; then
  comp_b_report+=" [--install-session sub/ne got '$comp_b_sess_sub', expected 'sub/nested-wm.desktop']"
fi
if [[ "$comp_b_from" != "sway.desktop" ]]; then
  comp_b_report+=" [--from-session sw got '$comp_b_from', expected 'sway.desktop']"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_b_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_b_report" ]]; then
  pass "bash completion completes --setup-shell, --login-mode, --autostart-delay (off only), --session-journal, --de (built-ins + custom ids), and --install-session/--from-session"
else
  fail "bash completion option values:$comp_b_report"
fi

# Built-in --de completion reads the desktop list from --help rather than the fallback list.
: >"$comp_help_log"
comp_delist_report=""
set +e
comp_delist_out="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=delist \
    PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --de "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf '%s\n' "${COMPREPLY[*]}"
)"
comp_delist_rc=$?
set -e
if [[ $comp_delist_rc -ne 0 ]]; then
  comp_delist_report+=" [rc=$comp_delist_rc]"
fi
for comp_de in plasma newde myx11 mywl; do
  if [[ " $comp_delist_out " != *" $comp_de "* ]]; then
    comp_delist_report+=" [missing '$comp_de' in '$comp_delist_out']"
  fi
done
for comp_de in budgie gnome; do
  if [[ " $comp_delist_out " == *" $comp_de "* ]]; then
    comp_delist_report+=" [unexpected '$comp_de' in '$comp_delist_out']"
  fi
done
if [[ -s "$comp_sudo_log" ]]; then
  comp_delist_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi
if [[ -z "$comp_delist_report" ]]; then
  pass "bash completion --de reads built-in desktop ids from --help alongside custom templates"
else
  fail "bash completion --de --help mutation:$comp_delist_report"
fi

# User session directories for --install-session/--from-session (shared fixtures + helper for bash, fish, and zsh).
comp_usess_dir="$comp_dir/user_sess"
rm -rf "$comp_usess_dir"
mkdir -p \
  "$comp_usess_dir/home/.local/share/xsessions" \
  "$comp_usess_dir/home/.local/share/wayland-sessions" \
  "$comp_usess_dir/xdg/xsessions" \
  "$comp_usess_dir/xdg/wayland-sessions" \
  "$comp_usess_dir/custom_wl" \
  "$comp_usess_dir/cwd/rel_xdg/xsessions" \
  "$comp_usess_dir/cwd/rel_xdg/wayland-sessions" \
  "$comp_usess_dir/noaccess"
: >"$comp_usess_dir/home/.local/share/xsessions/home-x11-only.desktop"
: >"$comp_usess_dir/home/.local/share/wayland-sessions/home-wl-only.desktop"
: >"$comp_usess_dir/xdg/xsessions/xdg-x11-only.desktop"
: >"$comp_usess_dir/xdg/xsessions/.hidden-user.desktop"
: >"$comp_usess_dir/xdg/wayland-sessions/xdg-wl-only.desktop"
: >"$comp_usess_dir/custom_wl/custom-user-wl.desktop"
: >"$comp_usess_dir/cwd/rel_xdg/xsessions/rel-xdg-ignored.desktop"
: >"$comp_usess_dir/cwd/rel_xdg/wayland-sessions/rel-xdg-wl-ignored.desktop"
: >"$comp_usess_dir/noaccess/secret-user.desktop"
comp_usess_home_before="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"

comp_check_user_session_sections() {
  local rc="$1" raw_out="$2" report="" sec="" line word
  local sec_xdg_inst="" sec_xdg_from="" sec_root="" sec_root_from=""
  local sec_wl_root="" sec_wl_from="" sec_wl_alone="" sec_rel_xdg="" sec_dedup=""
  if [[ "$rc" -ne 0 ]]; then
    printf ' [rc=%s]' "$rc"
    return 0
  fi
  while IFS= read -r line; do
    case "$line" in
      ===XDG_INST=== | ===XDG_FROM=== | ===ROOT=== | ===ROOT_FROM=== | \
        ===USER_WL_ROOT=== | ===USER_WL_FROM=== | ===USER_WL_ALONE=== | \
        ===REL_XDG=== | ===DEDUP===)
        sec="$line"
        continue
        ;;
    esac
    word="${line%%$'\t'*}"
    [[ -n "$word" ]] || continue
    case "$sec" in
      ===XDG_INST===) sec_xdg_inst+="${sec_xdg_inst:+$'\n'}$word" ;;
      ===XDG_FROM===) sec_xdg_from+="${sec_xdg_from:+$'\n'}$word" ;;
      ===ROOT===) sec_root+="${sec_root:+$'\n'}$word" ;;
      ===ROOT_FROM===) sec_root_from+="${sec_root_from:+$'\n'}$word" ;;
      ===USER_WL_ROOT===) sec_wl_root+="${sec_wl_root:+$'\n'}$word" ;;
      ===USER_WL_FROM===) sec_wl_from+="${sec_wl_from:+$'\n'}$word" ;;
      ===USER_WL_ALONE===) sec_wl_alone+="${sec_wl_alone:+$'\n'}$word" ;;
      ===REL_XDG===) sec_rel_xdg+="${sec_rel_xdg:+$'\n'}$word" ;;
      ===DEDUP===) sec_dedup+="${sec_dedup:+$'\n'}$word" ;;
    esac
  done <<<"$raw_out"

  local entry cnt
  for entry in xdg-x11-only.desktop xdg-wl-only.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_xdg_inst" || report+=" [xdg --install-session missing $entry]"
    grep -Fxq -- "$entry" <<<"$sec_xdg_from" || report+=" [xdg --from-session missing $entry]"
  done
  for entry in .hidden-user.desktop home-x11-only.desktop home-wl-only.desktop; do
    if grep -Fxq -- "$entry" <<<"$sec_xdg_inst"; then
      report+=" [xdg --install-session unexpected $entry]"
    fi
    if grep -Fxq -- "$entry" <<<"$sec_xdg_from"; then
      report+=" [xdg --from-session unexpected $entry]"
    fi
  done

  for entry in openbox.desktop sway.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_root" || report+=" [SESSION_ROOT --install-session missing $entry]"
    grep -Fxq -- "$entry" <<<"$sec_root_from" || report+=" [SESSION_ROOT --from-session missing $entry]"
  done
  for entry in xdg-x11-only.desktop xdg-wl-only.desktop home-x11-only.desktop home-wl-only.desktop; do
    if grep -Fxq -- "$entry" <<<"$sec_root"; then
      report+=" [SESSION_ROOT --install-session unexpected $entry]"
    fi
    if grep -Fxq -- "$entry" <<<"$sec_root_from"; then
      report+=" [SESSION_ROOT --from-session unexpected $entry]"
    fi
  done

  for entry in custom-user-wl.desktop openbox.desktop sway.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_wl_root" || report+=" [USER_WAYLAND_SESSIONS_DIR+root --install-session missing $entry]"
    grep -Fxq -- "$entry" <<<"$sec_wl_from" || report+=" [USER_WAYLAND_SESSIONS_DIR+root --from-session missing $entry]"
  done
  for entry in xdg-x11-only.desktop xdg-wl-only.desktop; do
    if grep -Fxq -- "$entry" <<<"$sec_wl_root"; then
      report+=" [USER_WAYLAND_SESSIONS_DIR+root --install-session unexpected $entry]"
    fi
    if grep -Fxq -- "$entry" <<<"$sec_wl_from"; then
      report+=" [USER_WAYLAND_SESSIONS_DIR+root --from-session unexpected $entry]"
    fi
  done

  for entry in custom-user-wl.desktop xdg-x11-only.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_wl_alone" || report+=" [USER_WAYLAND_SESSIONS_DIR alone missing $entry]"
  done
  if grep -Fxq -- "xdg-wl-only.desktop" <<<"$sec_wl_alone"; then
    report+=" [USER_WAYLAND_SESSIONS_DIR alone unexpected xdg-wl-only.desktop]"
  fi

  for entry in home-x11-only.desktop home-wl-only.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_rel_xdg" || report+=" [relative XDG_DATA_HOME missing HOME fallback $entry]"
  done
  for entry in rel-xdg-ignored.desktop rel-xdg-wl-ignored.desktop; do
    if grep -Fxq -- "$entry" <<<"$sec_rel_xdg"; then
      report+=" [relative XDG_DATA_HOME offered $entry]"
    fi
  done

  for entry in openbox.desktop sway.desktop; do
    cnt="$(grep -Fxc -- "$entry" <<<"$sec_dedup" || true)"
    if [[ "$cnt" != "1" ]]; then
      report+=" [dedup $entry count=$cnt]"
    fi
  done

  printf '%s' "$report"
}

set +e
comp_b_user_out="$(
  cd "$comp_usess_dir/cwd" || exit 1
  export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  unset SESSION_ROOT XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  export XDG_DATA_HOME="$comp_usess_dir/xdg"
  printf '===XDG_INST===\n'
  shopt -s dotglob
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  shopt -u dotglob
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  printf '===XDG_FROM===\n'
  COMP_WORDS=(lightxdm-install --from-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  export SESSION_ROOT="$comp_dir/sess"
  printf '===ROOT===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  printf '===ROOT_FROM===\n'
  COMP_WORDS=(lightxdm-install --from-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  export USER_WAYLAND_SESSIONS_DIR="$comp_usess_dir/custom_wl"
  printf '===USER_WL_ROOT===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  printf '===USER_WL_FROM===\n'
  COMP_WORDS=(lightxdm-install --from-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  unset SESSION_ROOT
  printf '===USER_WL_ALONE===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  unset USER_WAYLAND_SESSIONS_DIR
  export XDG_DATA_HOME="rel_xdg"
  printf '===REL_XDG===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  unset XDG_DATA_HOME
  export XSESSIONS_DIR="$comp_dir/sess/usr/share/xsessions//" \
    USER_XSESSIONS_DIR="$comp_dir/sess/usr/share/xsessions" \
    WAYLAND_SESSIONS_DIR="$comp_dir/sess/usr/share/wayland-sessions" \
    USER_WAYLAND_SESSIONS_DIR="$comp_dir/sess/usr/share/wayland-sessions/"
  printf '===DEDUP===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_b_user_rc=$?
set -e
comp_b_user_report="$(comp_check_user_session_sections "$comp_b_user_rc" "$comp_b_user_out")"

if [[ $EUID -ne 0 ]]; then
  chmod 000 "$comp_usess_dir/noaccess"
  set +e
  comp_b_noacc_out="$(
    cd "$comp_usess_dir/cwd" || exit 1
    export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess" \
      USER_XSESSIONS_DIR="$comp_usess_dir/noaccess"
    unset XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --install-session "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  )" 2>"$comp_usess_dir/noacc.err"
  comp_b_noacc_rc=$?
  set -e
  chmod 755 "$comp_usess_dir/noaccess"
  if [[ $comp_b_noacc_rc -ne 0 || -s "$comp_usess_dir/noacc.err" ]] ||
    grep -Fxq -- "secret-user.desktop" <<<"$comp_b_noacc_out"; then
    comp_b_user_report+=" [unreadable user dir: rc=$comp_b_noacc_rc err=$(<"$comp_usess_dir/noacc.err")]"
  fi
fi

comp_usess_home_after="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"
if [[ "$comp_usess_home_after" != "$comp_usess_home_before" ]]; then
  comp_b_user_report+=" [HOME modified during bash completion]"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_b_user_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_b_user_report" ]]; then
  pass "bash completion for --install-session/--from-session scans user session dirs by XDG_DATA_HOME, HOME, and USER_* rules without sudo or HOME writes"
else
  fail "bash completion user session dirs:$comp_b_user_report"
fi

# Compare bash --install-session/--from-session completion with install.sh --list-sessions --json
# across the same six user-dir environments.
comp_usess_cmp_dir="$comp_dir/user_sess_cmp"
rm -rf "$comp_usess_cmp_dir"
mkdir -p "$comp_usess_cmp_dir"
comp_usess_cmp_report=""
set +e
(
  cd "$comp_usess_dir/cwd" || exit 1
  export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  unset SESSION_ROOT XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"

  comp_usess_cmp_collect() {
    local env_name="$1" item comp_rc=0 list_rc=0
    COMPREPLY=()
    COMP_WORDS=(lightxdm-install --install-session "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install || comp_rc=$?
    if (( ${#COMPREPLY[@]} > 0 )); then
      for item in "${COMPREPLY[@]}"; do
        if [[ "$item" == *.desktop ]]; then
          printf '%s\n' "$item"
        fi
      done
    fi >"$comp_usess_cmp_dir/$env_name.comp"
    bash "$REPO_ROOT/install.sh" --list-sessions --json </dev/null \
      >"$comp_usess_cmp_dir/$env_name.json" 2>"$comp_usess_cmp_dir/$env_name.err" || list_rc=$?
    printf '%d %d\n' "$comp_rc" "$list_rc" >"$comp_usess_cmp_dir/$env_name.rc"
  }

  export XDG_DATA_HOME="$comp_usess_dir/xdg"
  comp_usess_cmp_collect xdg
  export SESSION_ROOT="$comp_dir/sess"
  comp_usess_cmp_collect root
  export USER_WAYLAND_SESSIONS_DIR="$comp_usess_dir/custom_wl"
  comp_usess_cmp_collect user_wl_root
  unset SESSION_ROOT
  comp_usess_cmp_collect user_wl_alone
  unset USER_WAYLAND_SESSIONS_DIR
  export XDG_DATA_HOME="rel_xdg"
  comp_usess_cmp_collect rel_xdg
  unset XDG_DATA_HOME
  export XSESSIONS_DIR="$comp_dir/sess/usr/share/xsessions//" \
    USER_XSESSIONS_DIR="$comp_dir/sess/usr/share/xsessions" \
    WAYLAND_SESSIONS_DIR="$comp_dir/sess/usr/share/wayland-sessions" \
    USER_WAYLAND_SESSIONS_DIR="$comp_dir/sess/usr/share/wayland-sessions/"
  comp_usess_cmp_collect dedup
) 2>"$comp_usess_cmp_dir/subshell.err"
comp_usess_cmp_rc=$?
set -e

if [[ $comp_usess_cmp_rc -ne 0 || -s "$comp_usess_cmp_dir/subshell.err" ]]; then
  comp_usess_cmp_report+=" [collect: rc=$comp_usess_cmp_rc err=$(<"$comp_usess_cmp_dir/subshell.err")]"
else
  set +e
  comp_usess_cmp_py_out="$(
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$comp_usess_cmp_dir" 2>&1 <<'PY'
import json
import os
import sys

cmp_dir = sys.argv[1]
host_basenames = set()
for host_dir in ("/usr/share/xsessions", "/usr/share/wayland-sessions"):
    if not (os.path.isdir(host_dir) and os.access(host_dir, os.R_OK | os.X_OK)):
        continue
    try:
        names = os.listdir(host_dir)
    except OSError:
        continue
    for name in names:
        if name.endswith(".desktop"):
            host_basenames.add(name)

envs = [
    ("xdg", True),
    ("root", False),
    ("user_wl_root", False),
    ("user_wl_alone", True),
    ("rel_xdg", True),
    ("dedup", False),
]

errors = []
for env_name, strip_host in envs:
    try:
        with open(os.path.join(cmp_dir, f"{env_name}.rc"), encoding="utf-8") as f:
            comp_rc_str, list_rc_str = f.read().split()
        with open(os.path.join(cmp_dir, f"{env_name}.err"), encoding="utf-8", errors="replace") as f:
            err_text = f.read().strip()
        with open(os.path.join(cmp_dir, f"{env_name}.comp"), encoding="utf-8", errors="surrogateescape") as f:
            comp_set = {line.rstrip("\n") for line in f if line.rstrip("\n")}
        with open(os.path.join(cmp_dir, f"{env_name}.json"), encoding="utf-8") as f:
            raw_json = f.read()
    except (OSError, ValueError) as exc:
        errors.append(f"[{env_name}: read failed: {exc}]")
        continue

    if comp_rc_str != "0" or list_rc_str != "0" or err_text:
        errors.append(f"[{env_name}: comp_rc={comp_rc_str} list_rc={list_rc_str} err={err_text!r}]")
        continue

    try:
        data = json.loads(raw_json)
        if data.get("mode") != "list-sessions" or not isinstance(data.get("sessions"), list):
            raise ValueError("unexpected JSON structure")
        json_set = {os.path.basename(entry["file"]) for entry in data["sessions"]}
    except (ValueError, KeyError, TypeError) as exc:
        errors.append(f"[{env_name}: invalid json: {exc}]")
        continue

    if strip_host:
        comp_set -= host_basenames
        json_set -= host_basenames

    comp_sorted = sorted(comp_set)
    json_sorted = sorted(json_set)
    if comp_sorted != json_sorted or not comp_sorted:
        errors.append(f"[{env_name}: comp={comp_sorted} json={json_sorted}]")

if errors:
    print(" ".join(errors))
    sys.exit(1)
PY
  )"
  comp_usess_cmp_py_rc=$?
  set -e
  if [[ $comp_usess_cmp_py_rc -ne 0 || -n "$comp_usess_cmp_py_out" ]]; then
    comp_usess_cmp_report+=" ${comp_usess_cmp_py_out:-[python3 rc=$comp_usess_cmp_py_rc]}"
  fi
fi

comp_usess_home_after="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"
if [[ "$comp_usess_home_after" != "$comp_usess_home_before" ]]; then
  comp_usess_cmp_report+=" [HOME modified during bash completion vs --list-sessions comparison]"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_usess_cmp_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_usess_cmp_report" ]]; then
  pass "bash completion for --install-session/--from-session matches install.sh --list-sessions --json across all six user-dir environments without sudo or HOME writes"
else
  fail "bash completion vs --list-sessions --json:$comp_usess_cmp_report"
fi

# (c) lightxdm-uninstall, lightxdm-update, and lightxdm-autologin loader files and completions.
comp_c_report=""
set +e
comp_c_uninst="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-uninstall disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-uninstall"
  COMP_WORDS=(lightxdm-uninstall --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-uninstall
  printf 'OPTS:%s\n' "${COMPREPLY[*]}"
  printf 'REG:%s\n' "$(complete -p lightxdm-uninstall)"
)"
comp_c_uninst_rc=$?
comp_c_update="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-update disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-update"
  COMP_WORDS=(lightxdm-update --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-update
  printf 'OPTS:%s\n' "${COMPREPLY[*]}"
  printf 'REG:%s\n' "$(complete -p lightxdm-update)"
)"
comp_c_update_rc=$?
comp_c_auto="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  printf 'OPTS:%s\n' "${COMPREPLY[*]}"
  printf 'REG:%s\n' "$(complete -p lightxdm-autologin)"
)"
comp_c_auto_rc=$?
# A loader sourced by a bare name must never load lightxdm-install from the current directory: an
# untrusted directory could hold a file of that name, and tab completion would run it.
comp_decoy_dir="$comp_dir/decoy"
mkdir -p "$comp_decoy_dir"
cp -- "$REPO_ROOT/completions/bash/lightxdm-uninstall" "$comp_decoy_dir/lightxdm-uninstall"
printf ': >"%s/decoy-ran"\n_lightxdm_complete() { COMPREPLY=(decoy); }\n' "$comp_decoy_dir" >"$comp_decoy_dir/lightxdm-install"
comp_c_bare="$(
  cd "$comp_decoy_dir" || exit 1
  shopt -u sourcepath
  export HOME="$comp_dir/home"
  # shellcheck source=completions/bash/lightxdm-uninstall disable=SC1091
  source lightxdm-uninstall
  if declare -F _lightxdm_complete >/dev/null; then printf 'defined\n'; else printf 'undefined\n'; fi
)"
comp_c_bare_rc=$?
# Completion must not run an untrusted file named like a launcher: neither a typed path whose last part
# matches (bash completes ./x/lightxdm-install with the lightxdm-install compspec) nor one reached through a
# relative PATH entry.
comp_exec_dir="$comp_dir/decoy-exec"
mkdir -p "$comp_exec_dir"
printf '#!/bin/sh\n: >"%s/decoy-exec-ran"\nprintf "  --decoy\\n"\n' "$comp_exec_dir" >"$comp_exec_dir/lightxdm-install"
chmod 755 "$comp_exec_dir/lightxdm-install"
comp_c_exec="$(
  cd "$comp_exec_dir" || exit 1
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(./lightxdm-install --)
  COMP_CWORD=1
  _lightxdm_complete ./lightxdm-install
  printf 'path:%s\n' "${COMPREPLY[*]}"
  PATH=".:$PATH"
  COMP_WORDS=(lightxdm-install --)
  _lightxdm_complete lightxdm-install
  printf 'relpath:%s\n' "${COMPREPLY[*]}"
)"
comp_c_exec_rc=$?
set -e

if [[ $comp_c_uninst_rc -ne 0 ||
  "$comp_c_uninst" != $'OPTS:--keyring-only --dry-run --json --help\nREG:complete -F _lightxdm_complete lightxdm-uninstall' ]]; then
  comp_c_report+=" [uninstall: rc=$comp_c_uninst_rc, out=$comp_c_uninst]"
fi
if [[ $comp_c_update_rc -ne 0 ||
  "$comp_c_update" != $'OPTS:--dry-run --non-interactive --dotfile-updates --help\nREG:complete -F _lightxdm_complete lightxdm-update' ]]; then
  comp_c_report+=" [update: rc=$comp_c_update_rc, out=$comp_c_update]"
fi
if [[ $comp_c_auto_rc -ne 0 ||
  "$comp_c_auto" != $'OPTS:--disable --require-password --status --json --help\nREG:complete -F _lightxdm_complete lightxdm-autologin' ]]; then
  comp_c_report+=" [autologin: rc=$comp_c_auto_rc, out=$comp_c_auto]"
fi
if [[ $comp_c_bare_rc -ne 0 || "$comp_c_bare" != "undefined" || -e "$comp_decoy_dir/decoy-ran" ]]; then
  comp_c_report+=" [bare loader from an untrusted directory: rc=$comp_c_bare_rc, out=$comp_c_bare, decoy ran: $([[ -e "$comp_decoy_dir/decoy-ran" ]] && echo yes || echo no)]"
fi
if [[ $comp_c_exec_rc -ne 0 || "$comp_c_exec" != $'path:\nrelpath:' || -e "$comp_exec_dir/decoy-exec-ran" ]]; then
  comp_c_report+=" [untrusted launcher at TAB: rc=$comp_c_exec_rc, out=$comp_c_exec, decoy ran: $([[ -e "$comp_exec_dir/decoy-exec-ran" ]] && echo yes || echo no)]"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_c_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_c_report" ]]; then
  pass "bash completion loaders for lightxdm-uninstall, lightxdm-update, and lightxdm-autologin register and complete options from --help"
else
  fail "bash completion sibling loaders:$comp_c_report"
fi

# Caller nullglob/failglob preservation and completion under failglob for --de and --install-session.
comp_glob_dir="$comp_dir/glob"
rm -rf "$comp_glob_dir"
mkdir -p "$comp_glob_dir/home/.config/lightxdm" "$comp_glob_dir/cwd" \
  "$comp_glob_dir/sess/usr/share/xsessions" "$comp_glob_dir/sess/usr/share/wayland-sessions"
: >"$comp_glob_dir/home/.config/lightxdm/.xinitrc-globx"
: >"$comp_glob_dir/sess/usr/share/wayland-sessions/sway.desktop"

comp_glob_report=""
for comp_glob_case in A B; do
  comp_glob_err="$comp_glob_dir/${comp_glob_case}.err"
  set +e
  comp_glob_out="$(
    exec 2>"$comp_glob_err"
    cd "$comp_glob_dir/cwd" || exit 1
    export HOME="$comp_glob_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_glob_dir/sess"
    unset XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    if [[ "$comp_glob_case" == "A" ]]; then
      shopt -u nullglob
      shopt -s failglob
    else
      shopt -s nullglob
      shopt -u failglob
    fi
    printf 'BEFORE:%s\n' "$(shopt -p nullglob failglob | tr '\n' ' ')"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --de "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf 'DE:%s\n' "${COMPREPLY[*]}"
    printf 'OPTS:%s\n' "$(shopt -p nullglob failglob | tr '\n' ' ')"
    COMP_WORDS=(lightxdm-install --install-session "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf 'SESS:%s\n' "${COMPREPLY[*]}"
    printf 'OPTS:%s\n' "$(shopt -p nullglob failglob | tr '\n' ' ')"
  )"
  comp_glob_rc=$?
  set -e

  comp_glob_before=""
  comp_glob_de=""
  comp_glob_sess=""
  comp_glob_opts=()
  while IFS= read -r comp_glob_line; do
    case "$comp_glob_line" in
      BEFORE:*) comp_glob_before="${comp_glob_line#BEFORE:}" ;;
      DE:*) comp_glob_de="${comp_glob_line#DE:}" ;;
      SESS:*) comp_glob_sess="${comp_glob_line#SESS:}" ;;
      OPTS:*) comp_glob_opts+=("${comp_glob_line#OPTS:}") ;;
    esac
  done <<<"$comp_glob_out"

  if [[ "$comp_glob_case" == "A" ]]; then
    comp_glob_expected="shopt -u nullglob shopt -s failglob "
  else
    comp_glob_expected="shopt -s nullglob shopt -u failglob "
  fi
  if [[ $comp_glob_rc -ne 0 || -s "$comp_glob_err" ]]; then
    comp_glob_report+=" [$comp_glob_case: rc=$comp_glob_rc, err=$(tr '\n' ';' <"$comp_glob_err")]"
  fi
  if [[ " $comp_glob_de " != *" globx "* || " $comp_glob_de " != *" plasma "* ]]; then
    comp_glob_report+=" [$comp_glob_case: --de got '$comp_glob_de']"
  fi
  if [[ "$comp_glob_sess" != "sway.desktop" ]]; then
    comp_glob_report+=" [$comp_glob_case: --install-session got '$comp_glob_sess', expected 'sway.desktop']"
  fi
  if [[ "$comp_glob_before" != "$comp_glob_expected" || ${#comp_glob_opts[@]} -ne 2 ||
    "${comp_glob_opts[0]}" != "$comp_glob_before" ||
    "${comp_glob_opts[1]}" != "$comp_glob_before" ]]; then
    comp_glob_report+=" [$comp_glob_case: opts before='$comp_glob_before', after --de='${comp_glob_opts[0]:-}', after --install-session='${comp_glob_opts[1]:-}']"
  fi
done
if [[ -s "$comp_sudo_log" ]]; then
  comp_glob_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_glob_report" ]]; then
  pass "bash completion preserves caller nullglob and failglob settings and completes under failglob"
else
  fail "bash completion nullglob/failglob preservation:$comp_glob_report"
fi

# (d) User completion for lightxdm-autologin <username> and lightxdm-install --set-owner <user>:
# filter accounts via getent passwd (first entry per name wins; non-numeric and zero/zero-padded
# UIDs always excluded; *nologin/*false shells and names outside change_autologin's charset excluded
# for <username> while --set-owner keeps any getent-resolved name), fall back to compgen -u minus
# root (and invalid <username> names) on getent failure, and ignore relative ./getent on PATH.
comp_user_dir="$comp_dir/user_comp"
comp_user_home="$comp_user_dir/home"
comp_user_getent_log="$comp_user_dir/getent.log"
comp_user_decoy_dir="$comp_user_dir/decoy_getent"
rm -rf "$comp_user_dir"
mkdir -p "$comp_user_dir/bin" "$comp_user_dir/fail_bin" "$comp_user_decoy_dir" "$comp_user_home"
: >"$comp_user_getent_log"

cat >"$comp_user_dir/bin/getent" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$COMP_GETENT_LOG"
cat <<'PASSWD'
aroot:x:0:0::/root:/bin/bash
alice:x:1000:1000::/home/alice:/bin/bash
asvc:x:990:990::/:/usr/bin/nologin
afalse:x:1001:1001::/home/afalse:/bin/false
a.b-c_d:x:1007:1007::/home/a:/bin/bash
aIdris:x:1008:1008::/home/ai:/bin/bash
abad@realm:x:1003:1003::/home/ab:/bin/bash
aroot:x:1005:1005::/home/ar:/bin/bash
alice:x:1006:1006::/home/al:/bin/bash
anum:x:abc:1009::/home/an:/bin/bash
azero:x:000:1010::/home/az:/bin/bash
PASSWD
EOF
chmod +x "$comp_user_dir/bin/getent"

cat >"$comp_user_dir/fail_bin/getent" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$comp_user_dir/fail_bin/getent"

printf '#!/bin/sh\n: >"%s/decoy-ran"\nprintf "adecoy:x:1000:1000::/home/adecoy:/bin/bash\\n"\n' \
  "$comp_user_decoy_dir" >"$comp_user_decoy_dir/getent"
chmod 755 "$comp_user_decoy_dir/getent"

comp_d_report=""
set +e
comp_d_auto="$(
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_GETENT_LOG="$comp_user_getent_log" \
    PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin a)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}" | LC_ALL=C sort
)"
comp_d_auto_rc=$?
comp_d_owner="$(
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_GETENT_LOG="$comp_user_getent_log" \
    PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --set-owner a)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}" | LC_ALL=C sort
)"
comp_d_owner_rc=$?
comp_d_fail="$(
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_user_dir/fail_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin r)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_d_fail_rc=$?
comp_d_decoy="$(
  cd "$comp_user_decoy_dir" || exit 1
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH=".:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin r)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_d_decoy_rc=$?
set -e

if [[ $comp_d_auto_rc -ne 0 || "$comp_d_auto" != $'a.b-c_d\naIdris\nalice' ]]; then
  comp_d_report+=" [lightxdm-autologin a: rc=$comp_d_auto_rc, out=$comp_d_auto]"
fi
if [[ $comp_d_owner_rc -ne 0 || "$comp_d_owner" != $'a.b-c_d\naIdris\nabad@realm\nafalse\nalice\nasvc' ]]; then
  comp_d_report+=" [lightxdm-install --set-owner a: rc=$comp_d_owner_rc, out=$comp_d_owner]"
fi
if [[ "$(<"$comp_user_getent_log")" != $'passwd\npasswd' ]]; then
  comp_d_report+=" [getent calls: $(tr '\n' ';' <"$comp_user_getent_log")]"
fi
if [[ $comp_d_fail_rc -ne 0 ]] || grep -Fxq -- "root" <<<"$comp_d_fail"; then
  comp_d_report+=" [failing getent fallback: rc=$comp_d_fail_rc, out=$comp_d_fail]"
fi
if [[ $comp_d_decoy_rc -ne 0 || -e "$comp_user_decoy_dir/decoy-ran" ]] ||
  grep -Fxq -- "root" <<<"$comp_d_decoy"; then
  comp_d_report+=" [relative ./getent decoy: rc=$comp_d_decoy_rc, decoy ran: $([[ -e "$comp_user_decoy_dir/decoy-ran" ]] && echo yes || echo no), out=$comp_d_decoy]"
fi
if [[ -s "$comp_sudo_log" || -n "$(ls -A "$comp_user_home")" ]]; then
  comp_d_report+=" [side effect: sudo=$(<"$comp_sudo_log"), home=$(ls -A "$comp_user_home")]"
fi

if [[ -z "$comp_d_report" ]]; then
  pass "bash completion filters accounts for lightxdm-autologin <username> and --set-owner <user>, falls back without root, and ignores relative getent"
else
  fail "bash completion account filtering:$comp_d_report"
fi

# (e) Guard rails for bash <username> completion: empty word, non-first word, and
# commands without a <username> positional stay on option completion without getent.
comp_user_neg_getent_log="$comp_user_dir/neg-getent.log"
: >"$comp_user_neg_getent_log"
comp_d_neg_report=""
set +e
comp_d_neg="$(
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_GETENT_LOG="$comp_user_neg_getent_log" \
    PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin "")
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  printf 'R1:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-autologin --disable a)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-autologin
  printf 'R2:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install a)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  printf 'R3:%s\n' "${COMPREPLY[*]}"
)"
comp_d_neg_rc=$?
set -e

if [[ $comp_d_neg_rc -ne 0 ||
  "$comp_d_neg" != $'R1:--disable --require-password --status --json --help\nR2:\nR3:' ]]; then
  comp_d_neg_report+=" [guards: rc=$comp_d_neg_rc, out=$comp_d_neg]"
fi
if [[ -s "$comp_user_neg_getent_log" ]]; then
  comp_d_neg_report+=" [getent invoked: $(tr '\n' ';' <"$comp_user_neg_getent_log")]"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_d_neg_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_d_neg_report" ]]; then
  pass "bash completion restricts <username> account lookup to non-empty first arguments of lightxdm-autologin without getent or sudo"
else
  fail "bash completion <username> guards:$comp_d_neg_report"
fi

# Zsh and fish completion files: static packaging/safety contract (runs on every host).
comp_zf_static_report=""
for comp_zf_file in \
  completions/zsh/_lightxdm \
  completions/fish/lightxdm-install.fish \
  completions/fish/lightxdm-update.fish \
  completions/fish/lightxdm-uninstall.fish \
  completions/fish/lightxdm-autologin.fish; do
  if [[ ! -f "$REPO_ROOT/$comp_zf_file" || ! -r "$REPO_ROOT/$comp_zf_file" || -x "$REPO_ROOT/$comp_zf_file" ]]; then
    comp_zf_static_report+=" [$comp_zf_file missing, unreadable, or executable]"
  fi
done
if [[ -f "$REPO_ROOT/completions/zsh/_lightxdm" ]]; then
  IFS= read -r comp_zsh_hdr <"$REPO_ROOT/completions/zsh/_lightxdm" || true
  if [[ "$comp_zsh_hdr" != "#compdef lightxdm-install lightxdm-update lightxdm-uninstall lightxdm-autologin" ]]; then
    comp_zf_static_report+=" [zsh #compdef header: $comp_zsh_hdr]"
  fi
  # shellcheck disable=SC2016  # literal zsh syntax checks
  for comp_zsh_pat in \
    'lightxdm-install | lightxdm-update | lightxdm-uninstall | lightxdm-autologin' \
    '${commands[$cmd]:-}' \
    '[[ "$cmd_path" == /* ]] || return 0' \
    '_LIGHTXDM_HELP_CACHE' \
    'compadd --' \
    '_files' \
    '_users' \
    '${USER_XSESSIONS_DIR:-}' \
    '${USER_WAYLAND_SESSIONS_DIR:-}' \
    '[[ -z "${SESSION_ROOT:-}" && -z "${XSESSIONS_DIR:-}" && -z "${WAYLAND_SESSIONS_DIR:-}" ]]' \
    '"${XDG_DATA_HOME:-}" == /*' \
    '${xdg_data_dir%/}/.local/share' \
    '[[ "$user_xsessions_dir" == "$xsessions_dir" ]]' \
    '[[ "$user_wayland_dir" == "$wayland_dir" ]]' \
    'for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"; do' \
    'raw_vals=(${(s:|:)raw_enum})' \
    '"$raw_val" != "seconds"'; do
    if ! grep -Fq -- "$comp_zsh_pat" "$REPO_ROOT/completions/zsh/_lightxdm"; then
      comp_zf_static_report+=" [zsh missing: $comp_zsh_pat]"
    fi
  done
fi
if [[ -f "$REPO_ROOT/completions/fish/lightxdm-install.fish" ]]; then
  # shellcheck disable=SC2016  # literal fish syntax checks
  for comp_fish_pat in \
    'function __lightxdm_complete' \
    'case lightxdm-install lightxdm-update lightxdm-uninstall lightxdm-autologin' \
    'command -s -- "$cmd"' \
    "string match -q -- '/*' \"\$cmd_path\"" \
    'string match -r --' \
    '(__fish_complete_path "$cur")' \
    "complete -c lightxdm-install -f -a '(__lightxdm_complete)'" \
    'USER_XSESSIONS_DIR' \
    'USER_WAYLAND_SESSIONS_DIR' \
    'has_system_override' \
    "string match -q -- '/*' \"\$XDG_DATA_HOME\"" \
    '"$home_trimmed/.local/share"' \
    'test "$user_xsessions_dir" = "$xsessions_dir"' \
    'test "$user_wayland_dir" = "$wayland_dir"' \
    'for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"' \
    "string split '|' -- \"\$em[2]\"" \
    'test "$raw_val" != "seconds"' \
    "string join '|' -- \$filtered_vals"; do
    if ! grep -Fq -- "$comp_fish_pat" "$REPO_ROOT/completions/fish/lightxdm-install.fish"; then
      comp_zf_static_report+=" [fish lightxdm-install missing: $comp_fish_pat]"
    fi
  done
fi
for comp_fish_sib in lightxdm-update lightxdm-uninstall lightxdm-autologin; do
  comp_fish_sib_path="$REPO_ROOT/completions/fish/$comp_fish_sib.fish"
  if [[ -f "$comp_fish_sib_path" ]]; then
    # shellcheck disable=SC2016  # literal fish syntax checks
    for comp_fish_pat in \
      'if not functions -q __lightxdm_complete' \
      '(status dirname)' \
      'test "$_lightxdm_dir" != .' \
      'source "$_lightxdm_dir/lightxdm-install.fish"' \
      "complete -c $comp_fish_sib -f -a '(__lightxdm_complete)'"; do
      if ! grep -Fq -- "$comp_fish_pat" "$comp_fish_sib_path"; then
        comp_zf_static_report+=" [fish $comp_fish_sib missing: $comp_fish_pat]"
      fi
    done
  fi
done
if [[ -z "$comp_zf_static_report" ]]; then
  pass "zsh and fish completion files exist read-only with #compdef, absolute-path launcher guards, and (status dirname) sibling loaders"
else
  fail "zsh and fish completion static contract:$comp_zf_static_report"
fi

# Bash, zsh, and fish completion files: shared --help grammar patterns, fallback desktop list, and enum placeholder filter (runs on every host).
comp_pat_report=""
comp_pat_expected=(
  re_opt
  re_short_long
  re_enum
  re_user_arg
  re_de_list
  re_usage_help
  re_pos_user
)
declare -A comp_pat_expected_set=()
for comp_pat_name in "${comp_pat_expected[@]}"; do
  comp_pat_expected_set["$comp_pat_name"]=1
done
declare -A comp_pat_files=(
  [bash]="completions/bash/lightxdm-install"
  [zsh]="completions/zsh/_lightxdm"
  [fish]="completions/fish/lightxdm-install.fish"
)
declare -A comp_pat_vals=() comp_pat_de_vals=() comp_pat_de_counts=()
declare -A comp_pat_enum_blks=() comp_pat_enum_drop=() comp_pat_enum_drop_counts=()
comp_pat_re_sh='^[[:space:]]*local[[:space:]]+(re_[[:alnum:]_]+)='\''([^'\'']*)'\''[[:space:]]*$'
comp_pat_re_fish='^[[:space:]]*set[[:space:]]+-l[[:space:]]+(re_[[:alnum:]_]+)[[:space:]]+'\''([^'\'']*)'\''[[:space:]]*$'
# shellcheck disable=SC2016  # literal $de_builtins in regex
comp_pat_de_start_sh='^[[:space:]]*if[[:space:]]+\[\[[[:space:]]+-z[[:space:]]+"\$de_builtins"[[:space:]]+\]\];[[:space:]]*then[[:space:]]*$'
comp_pat_de_end_sh='^[[:space:]]*fi[[:space:]]*$'
comp_pat_de_assign_sh='^[[:space:]]*de_builtins="([^"]*)"[[:space:]]*$'
# shellcheck disable=SC2016  # literal $de_builtins in regex
comp_pat_de_start_fish='^[[:space:]]*if[[:space:]]+test[[:space:]]+-z[[:space:]]+"\$de_builtins"[[:space:]]*$'
comp_pat_de_end_fish='^[[:space:]]*end[[:space:]]*$'
comp_pat_de_assign_fish='^[[:space:]]*set([[:space:]]+--)?[[:space:]]+de_builtins[[:space:]]+"([^"]*)"[[:space:]]*$'
# shellcheck disable=SC2016  # literal $rest and $re_enum in regex
comp_pat_enum_start_sh='^[[:space:]]*if[[:space:]]+\[\[[[:space:]]+"\$rest"[[:space:]]+=~[[:space:]]+\$re_enum[[:space:]]+\]\];[[:space:]]*then[[:space:]]*$'
# shellcheck disable=SC2016  # literal $re_de_list in regex
comp_pat_enum_end_sh='^[[:space:]]*elif[[:space:]].*\$re_de_list'
# shellcheck disable=SC2016  # literal $re_enum and $rest in regex
comp_pat_enum_start_fish='^[[:space:]]*if[[:space:]]+set[[:space:]]+--[[:space:]]+em[[:space:]]+\(string[[:space:]]+match[[:space:]]+-r[[:space:]]+--[[:space:]]+"\$re_enum"[[:space:]]+"\$rest"\)[[:space:]]*$'
# shellcheck disable=SC2016  # literal $re_de_list in regex
comp_pat_enum_end_fish='^[[:space:]]*else[[:space:]]+if[[:space:]].*\$re_de_list'
comp_pat_enum_drop_re='!=[[:space:]]+"([^"]+)"'
comp_pat_fish_nc='(?:'

for comp_pat_shell in bash zsh fish; do
  comp_pat_rel="${comp_pat_files[$comp_pat_shell]}"
  comp_pat_path="$REPO_ROOT/$comp_pat_rel"
  comp_pat_de_counts["$comp_pat_shell"]=0
  comp_pat_enum_drop_counts["$comp_pat_shell"]=0
  comp_pat_enum_blks["$comp_pat_shell"]=""
  if [[ ! -f "$comp_pat_path" || ! -r "$comp_pat_path" ]]; then
    comp_pat_report+=" [$comp_pat_rel missing or unreadable]"
    continue
  fi
  if [[ "$comp_pat_shell" == "fish" ]]; then
    comp_pat_re_line="$comp_pat_re_fish"
    comp_pat_de_start="$comp_pat_de_start_fish"
    comp_pat_de_end="$comp_pat_de_end_fish"
    comp_pat_de_assign="$comp_pat_de_assign_fish"
    comp_pat_enum_start="$comp_pat_enum_start_fish"
    comp_pat_enum_end="$comp_pat_enum_end_fish"
  else
    comp_pat_re_line="$comp_pat_re_sh"
    comp_pat_de_start="$comp_pat_de_start_sh"
    comp_pat_de_end="$comp_pat_de_end_sh"
    comp_pat_de_assign="$comp_pat_de_assign_sh"
    comp_pat_enum_start="$comp_pat_enum_start_sh"
    comp_pat_enum_end="$comp_pat_enum_end_sh"
  fi
  comp_pat_in_de=0
  comp_pat_in_enum=0
  while IFS= read -r comp_pat_line || [[ -n "$comp_pat_line" ]]; do
    if [[ "$comp_pat_line" =~ $comp_pat_re_line ]]; then
      comp_pat_name="${BASH_REMATCH[1]}"
      comp_pat_val="${BASH_REMATCH[2]}"
      if [[ "$comp_pat_shell" == "fish" ]]; then
        comp_pat_val="${comp_pat_val//"$comp_pat_fish_nc"/(}"
      fi
      if [[ -z "${comp_pat_expected_set[$comp_pat_name]+x}" ]]; then
        comp_pat_report+=" [$comp_pat_rel unexpected pattern $comp_pat_name]"
      elif [[ -n "${comp_pat_vals["$comp_pat_shell:$comp_pat_name"]+x}" ]]; then
        comp_pat_report+=" [$comp_pat_rel duplicate pattern $comp_pat_name]"
      else
        comp_pat_vals["$comp_pat_shell:$comp_pat_name"]="$comp_pat_val"
        if [[ -z "$comp_pat_val" ]]; then
          comp_pat_report+=" [$comp_pat_rel empty pattern $comp_pat_name]"
        fi
      fi
    elif [[ $comp_pat_in_de -eq 1 ]]; then
      if [[ "$comp_pat_line" =~ $comp_pat_de_end ]]; then
        comp_pat_in_de=0
      elif [[ "$comp_pat_line" =~ $comp_pat_de_assign ]]; then
        if [[ "$comp_pat_shell" == "fish" ]]; then
          comp_pat_de_val="${BASH_REMATCH[2]}"
        else
          comp_pat_de_val="${BASH_REMATCH[1]}"
        fi
        comp_pat_de_count=${comp_pat_de_counts["$comp_pat_shell"]}
        comp_pat_de_count=$((comp_pat_de_count + 1))
        comp_pat_de_counts["$comp_pat_shell"]=$comp_pat_de_count
        if [[ $comp_pat_de_count -eq 1 ]]; then
          comp_pat_de_vals["$comp_pat_shell"]="$comp_pat_de_val"
          if [[ -z "$comp_pat_de_val" ]]; then
            comp_pat_report+=" [$comp_pat_rel empty fallback desktop list (de_builtins)]"
          fi
        else
          comp_pat_report+=" [$comp_pat_rel duplicate fallback desktop list (de_builtins)]"
        fi
      fi
    elif [[ "$comp_pat_line" =~ $comp_pat_de_start ]]; then
      comp_pat_in_de=1
    fi
    if [[ $comp_pat_in_enum -eq 1 ]]; then
      if [[ "$comp_pat_line" =~ $comp_pat_enum_end ]]; then
        comp_pat_in_enum=0
      elif [[ ! "$comp_pat_line" =~ ^[[:space:]]*# ]]; then
        comp_pat_enum_blks["$comp_pat_shell"]+="$comp_pat_line"$'\n'
        if [[ "$comp_pat_line" =~ $comp_pat_enum_drop_re ]]; then
          comp_pat_enum_drop_cnt=${comp_pat_enum_drop_counts["$comp_pat_shell"]}
          comp_pat_enum_drop_cnt=$((comp_pat_enum_drop_cnt + 1))
          comp_pat_enum_drop_counts["$comp_pat_shell"]=$comp_pat_enum_drop_cnt
          if [[ $comp_pat_enum_drop_cnt -eq 1 ]]; then
            comp_pat_enum_drop["$comp_pat_shell"]="${BASH_REMATCH[1]}"
          else
            comp_pat_report+=" [$comp_pat_rel duplicate enum placeholder filter in re_enum block]"
          fi
        fi
      fi
    elif [[ "$comp_pat_line" =~ $comp_pat_enum_start ]]; then
      comp_pat_in_enum=1
    fi
  done <"$comp_pat_path"
  for comp_pat_name in "${comp_pat_expected[@]}"; do
    if [[ -z "${comp_pat_vals["$comp_pat_shell:$comp_pat_name"]+x}" ]]; then
      comp_pat_report+=" [$comp_pat_rel missing pattern $comp_pat_name]"
    fi
  done
  if [[ ${comp_pat_de_counts["$comp_pat_shell"]} -eq 0 ]]; then
    comp_pat_report+=" [$comp_pat_rel missing fallback desktop list (de_builtins)]"
  fi
  if [[ $comp_pat_in_enum -ne 0 || -z "${comp_pat_enum_blks["$comp_pat_shell"]:-}" ]]; then
    comp_pat_report+=" [$comp_pat_rel missing or unterminated re_enum block]"
  else
    if [[ ${comp_pat_enum_drop_counts["$comp_pat_shell"]} -eq 0 ]]; then
      comp_pat_report+=" [$comp_pat_rel re_enum block missing seconds placeholder filter]"
    elif [[ "${comp_pat_enum_drop["$comp_pat_shell"]:-}" != "seconds" ]]; then
      comp_pat_report+=" [$comp_pat_rel re_enum block filters '${comp_pat_enum_drop["$comp_pat_shell"]:-}', expected 'seconds']"
    fi
    comp_pat_enum_blk="${comp_pat_enum_blks["$comp_pat_shell"]}"
    case "$comp_pat_shell" in
      bash)
        # shellcheck disable=SC2016  # literal bash completion tokens
        for comp_pat_tok in "IFS='|' read -r -a raw_vals" 'opt_values["$opt"]="$vals"'; do
          if ! grep -Fq -- "$comp_pat_tok" <<<"$comp_pat_enum_blk"; then
            comp_pat_report+=" [$comp_pat_rel re_enum block missing: $comp_pat_tok]"
          fi
        done
        ;;
      zsh)
        # shellcheck disable=SC2016  # literal zsh completion tokens
        for comp_pat_tok in 'raw_vals=(${(s:|:)raw_enum})' 'opt_values[$opt]="$vals"'; do
          if ! grep -Fq -- "$comp_pat_tok" <<<"$comp_pat_enum_blk"; then
            comp_pat_report+=" [$comp_pat_rel re_enum block missing: $comp_pat_tok]"
          fi
        done
        ;;
      fish)
        # shellcheck disable=SC2016  # literal fish completion tokens
        for comp_pat_tok in "string split '|' -- \"\$em[2]\"" "string join '|' -- \$filtered_vals" 'opt_val_lists'; do
          if ! grep -Fq -- "$comp_pat_tok" <<<"$comp_pat_enum_blk"; then
            comp_pat_report+=" [$comp_pat_rel re_enum block missing: $comp_pat_tok]"
          fi
        done
        ;;
    esac
  fi
done

for comp_pat_name in "${comp_pat_expected[@]}"; do
  if [[ -n "${comp_pat_vals["bash:$comp_pat_name"]:-}" &&
    -n "${comp_pat_vals["zsh:$comp_pat_name"]:-}" &&
    -n "${comp_pat_vals["fish:$comp_pat_name"]:-}" ]]; then
    comp_pat_b="${comp_pat_vals["bash:$comp_pat_name"]}"
    comp_pat_z="${comp_pat_vals["zsh:$comp_pat_name"]}"
    comp_pat_f="${comp_pat_vals["fish:$comp_pat_name"]}"
    if [[ "$comp_pat_b" == "$comp_pat_z" && "$comp_pat_b" == "$comp_pat_f" ]]; then
      :
    elif [[ "$comp_pat_z" == "$comp_pat_f" ]]; then
      comp_pat_report+=" [${comp_pat_files[bash]} $comp_pat_name differs: '$comp_pat_b' vs '$comp_pat_z']"
    elif [[ "$comp_pat_b" == "$comp_pat_f" ]]; then
      comp_pat_report+=" [${comp_pat_files[zsh]} $comp_pat_name differs: '$comp_pat_z' vs '$comp_pat_b']"
    elif [[ "$comp_pat_b" == "$comp_pat_z" ]]; then
      comp_pat_report+=" [${comp_pat_files[fish]} $comp_pat_name differs: '$comp_pat_f' vs '$comp_pat_b']"
    else
      comp_pat_report+=" [${comp_pat_files[bash]}, ${comp_pat_files[zsh]}, ${comp_pat_files[fish]} $comp_pat_name all differ: bash='$comp_pat_b', zsh='$comp_pat_z', fish='$comp_pat_f']"
    fi
  fi
done

if [[ ${comp_pat_de_counts[bash]} -eq 1 && -n "${comp_pat_de_vals[bash]:-}" &&
  ${comp_pat_de_counts[zsh]} -eq 1 && -n "${comp_pat_de_vals[zsh]:-}" &&
  ${comp_pat_de_counts[fish]} -eq 1 && -n "${comp_pat_de_vals[fish]:-}" ]]; then
  comp_pat_b="${comp_pat_de_vals[bash]}"
  comp_pat_z="${comp_pat_de_vals[zsh]}"
  comp_pat_f="${comp_pat_de_vals[fish]}"
  if [[ "$comp_pat_b" == "$comp_pat_z" && "$comp_pat_b" == "$comp_pat_f" ]]; then
    :
  elif [[ "$comp_pat_z" == "$comp_pat_f" ]]; then
    comp_pat_report+=" [${comp_pat_files[bash]} fallback desktop list (de_builtins) differs: '$comp_pat_b' vs '$comp_pat_z']"
  elif [[ "$comp_pat_b" == "$comp_pat_f" ]]; then
    comp_pat_report+=" [${comp_pat_files[zsh]} fallback desktop list (de_builtins) differs: '$comp_pat_z' vs '$comp_pat_b']"
  elif [[ "$comp_pat_b" == "$comp_pat_z" ]]; then
    comp_pat_report+=" [${comp_pat_files[fish]} fallback desktop list (de_builtins) differs: '$comp_pat_f' vs '$comp_pat_b']"
  else
    comp_pat_report+=" [${comp_pat_files[bash]}, ${comp_pat_files[zsh]}, ${comp_pat_files[fish]} fallback desktop list (de_builtins) all differ: bash='$comp_pat_b', zsh='$comp_pat_z', fish='$comp_pat_f']"
  fi
fi
if [[ ${comp_pat_de_counts[bash]} -eq 1 && -n "${comp_pat_de_vals[bash]:-}" ]]; then
  comp_pat_builtin_de="$(builtin_de_ids)"
  if [[ "${comp_pat_de_vals[bash]}" != "$comp_pat_builtin_de" ]]; then
    comp_pat_report+=" [fallback desktop list differs from builtin_de_ids: '${comp_pat_de_vals[bash]}' vs '$comp_pat_builtin_de']"
  fi
fi

if [[ -z "$comp_pat_report" ]]; then
  pass "bash, zsh, and fish completion files share the same 7 --help grammar patterns, fallback desktop list, and seconds placeholder filter"
else
  fail "completion --help grammar parity:$comp_pat_report"
fi

# Bash, zsh, and fish completion files: user session directory rules parity (runs on every host).
comp_udir_report=""
declare -A comp_udir_blocks=()
for comp_udir_shell in bash zsh fish; do
  comp_udir_rel="${comp_pat_files[$comp_udir_shell]}"
  comp_udir_path="$REPO_ROOT/$comp_udir_rel"
  if [[ ! -f "$comp_udir_path" || ! -r "$comp_udir_path" ]]; then
    comp_udir_report+=" [$comp_udir_rel missing or unreadable]"
    continue
  fi
  comp_udir_in=0
  comp_udir_blk=""
  while IFS= read -r comp_udir_line || [[ -n "$comp_udir_line" ]]; do
    if [[ $comp_udir_in -eq 0 && "$comp_udir_line" == *"--install-session"*"--from-session"* ]]; then
      comp_udir_in=1
    fi
    if [[ $comp_udir_in -eq 1 ]]; then
      comp_udir_blk+="$comp_udir_line"$'\n'
      if [[ "$comp_udir_line" =~ ^[[:space:]]*return[[:space:]]+0[[:space:]]*$ ]]; then
        break
      fi
    fi
  done <"$comp_udir_path"
  if [[ -z "$comp_udir_blk" ]]; then
    comp_udir_report+=" [$comp_udir_rel missing --install-session/--from-session block]"
    continue
  fi
  comp_udir_blocks["$comp_udir_shell"]="$comp_udir_blk"
  # shellcheck disable=SC2016  # literal completion variable and path tokens
  for comp_udir_tok in \
    'SESSION_ROOT' \
    'XSESSIONS_DIR' \
    'WAYLAND_SESSIONS_DIR' \
    'USER_XSESSIONS_DIR' \
    'USER_WAYLAND_SESSIONS_DIR' \
    'XDG_DATA_HOME' \
    'HOME' \
    '.local/share' \
    '/xsessions' \
    '/wayland-sessions' \
    'user_xsessions_dir' \
    'user_wayland_dir' \
    'for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"' \
    '-d "$dir"' \
    '-r "$dir"' \
    '-x "$dir"' \
    '.*'; do
    if ! grep -Fq -- "$comp_udir_tok" <<<"$comp_udir_blk"; then
      comp_udir_report+=" [$comp_udir_rel session block missing: $comp_udir_tok]"
    fi
  done
  if grep -Eq '(^|[^[:alnum:]_])sudo([^[:alnum:]_]|$)' <<<"$comp_udir_blk"; then
    comp_udir_report+=" [$comp_udir_rel session block mentions sudo]"
  fi
done

if [[ -n "${comp_udir_blocks[bash]:-}" && -n "${comp_udir_blocks[zsh]:-}" ]]; then
  comp_udir_bash_res=""
  comp_udir_zsh_res=""
  comp_udir_in=0
  while IFS= read -r comp_udir_line; do
    if [[ $comp_udir_in -eq 0 && "$comp_udir_line" == *'local session_root='* ]]; then
      comp_udir_in=1
    fi
    if [[ $comp_udir_in -eq 1 ]]; then
      if [[ "$comp_udir_line" == *'local old_nullglob='* ]]; then
        break
      fi
      comp_udir_bash_res+="$comp_udir_line"$'\n'
    fi
  done <<<"${comp_udir_blocks[bash]}"
  comp_udir_in=0
  while IFS= read -r comp_udir_line; do
    if [[ $comp_udir_in -eq 0 && "$comp_udir_line" == *'local session_root='* ]]; then
      comp_udir_in=1
    fi
    if [[ $comp_udir_in -eq 1 ]]; then
      if [[ "$comp_udir_line" == *'for dir in '* ]]; then
        break
      fi
      comp_udir_zsh_res+="$comp_udir_line"$'\n'
    fi
  done <<<"${comp_udir_blocks[zsh]}"
  if [[ -z "$comp_udir_bash_res" || -z "$comp_udir_zsh_res" ]]; then
    comp_udir_report+=" [could not extract bash/zsh session dir resolution block]"
  elif [[ "$comp_udir_bash_res" != "$comp_udir_zsh_res" ]]; then
    comp_udir_report+=" [bash and zsh session dir resolution blocks differ]"
  fi
fi

if [[ -n "${comp_udir_blocks[fish]:-}" ]]; then
  comp_fish_u_blk="${comp_udir_blocks[fish]}"
  # shellcheck disable=SC2016  # literal fish syntax checks
  for comp_fish_u_pat in \
    'set -l has_system_override 0' \
    'if test $has_system_override -eq 0' \
    "string match -q -- '/*' \"\$XDG_DATA_HOME\"" \
    'set -- xdg_data_dir "$home_trimmed/.local/share"' \
    'if test -n "$user_xsessions_dir"; and test "$user_xsessions_dir" = "$xsessions_dir"' \
    'if test -n "$user_wayland_dir"; and test "$user_wayland_dir" = "$wayland_dir"' \
    'test -n "$dir"; and test -d "$dir"; and test -r "$dir"; and test -x "$dir"'; do
    if ! grep -Fq -- "$comp_fish_u_pat" <<<"$comp_fish_u_blk"; then
      comp_udir_report+=" [fish session block missing: $comp_fish_u_pat]"
    fi
  done
  comp_fish_ln_user_wl=0
  comp_fish_ln_override=0
  comp_fish_ln_xdg_abs=0
  comp_fish_ln_home_share=0
  comp_fish_ln_drop_wl=0
  comp_fish_ln_for_dir=0
  comp_fish_ln=0
  while IFS= read -r comp_udir_line; do
    comp_fish_ln=$((comp_fish_ln + 1))
    # shellcheck disable=SC2016  # literal fish variable names
    case "$comp_udir_line" in
      *USER_WAYLAND_SESSIONS_DIR*) [[ $comp_fish_ln_user_wl -eq 0 ]] && comp_fish_ln_user_wl=$comp_fish_ln ;;
      *'if test $has_system_override -eq 0'*) [[ $comp_fish_ln_override -eq 0 ]] && comp_fish_ln_override=$comp_fish_ln ;;
      *"'/*' \"\$XDG_DATA_HOME\""*) [[ $comp_fish_ln_xdg_abs -eq 0 ]] && comp_fish_ln_xdg_abs=$comp_fish_ln ;;
      *'$home_trimmed/.local/share'*) [[ $comp_fish_ln_home_share -eq 0 ]] && comp_fish_ln_home_share=$comp_fish_ln ;;
      *'test "$user_wayland_dir" = "$wayland_dir"'*) [[ $comp_fish_ln_drop_wl -eq 0 ]] && comp_fish_ln_drop_wl=$comp_fish_ln ;;
      *'for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"'*) [[ $comp_fish_ln_for_dir -eq 0 ]] && comp_fish_ln_for_dir=$comp_fish_ln ;;
    esac
  done <<<"$comp_fish_u_blk"
  if ! (( comp_fish_ln_user_wl > 0 && comp_fish_ln_user_wl < comp_fish_ln_override &&
    comp_fish_ln_override < comp_fish_ln_xdg_abs &&
    comp_fish_ln_xdg_abs < comp_fish_ln_home_share &&
    comp_fish_ln_home_share < comp_fish_ln_drop_wl &&
    comp_fish_ln_drop_wl < comp_fish_ln_for_dir )); then
    comp_udir_report+=" [fish user-dir rule ordering: wl=$comp_fish_ln_user_wl ov=$comp_fish_ln_override xdg=$comp_fish_ln_xdg_abs home=$comp_fish_ln_home_share drop=$comp_fish_ln_drop_wl for=$comp_fish_ln_for_dir]"
  fi
  comp_fish_opens=0
  comp_fish_closes=0
  while IFS= read -r comp_udir_line || [[ -n "$comp_udir_line" ]]; do
    if [[ "$comp_udir_line" =~ ^[[:space:]]*(function|if|for|while|switch|begin)([[:space:]]|$) ]]; then
      comp_fish_opens=$((comp_fish_opens + 1))
    elif [[ "$comp_udir_line" =~ ^[[:space:]]*end([[:space:]]|$) ]]; then
      comp_fish_closes=$((comp_fish_closes + 1))
    fi
  done <"$REPO_ROOT/completions/fish/lightxdm-install.fish"
  if [[ $comp_fish_opens -ne $comp_fish_closes || $comp_fish_opens -eq 0 ]]; then
    comp_udir_report+=" [fish block balance opens=$comp_fish_opens closes=$comp_fish_closes]"
  fi
fi

if [[ -z "$comp_udir_report" ]]; then
  pass "bash, zsh, and fish completion files share user session directory rules, guards, and dedup inside --install-session/--from-session"
else
  fail "completion user session directory parity:$comp_udir_report"
fi

# (a) Fish completion: lightxdm-install options, --setup-shell, --login-mode, --autostart-delay,
# --session-journal, --de (built-ins + custom), --install-session/--from-session, and once-per-shell --help caching.
if comp_fish_path="$(command -v fish)"; then
  comp_fish_a_report=""
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_a_out="$(
    cd "$comp_dir/cwd" || exit 1
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      printf "===OPTS===\n"
      complete -C "lightxdm-install --"
      printf "===SHELL===\n"
      complete -C "lightxdm-install --setup-shell "
      printf "===LOGIN===\n"
      complete -C "lightxdm-install --login-mode "
      printf "===DELAY===\n"
      complete -C "lightxdm-install --autostart-delay "
      printf "===CWIN===\n"
      complete -C "lightxdm-install --crash-window "
      printf "===JOURNAL===\n"
      complete -C "lightxdm-install --session-journal "
      printf "===DE===\n"
      complete -C "lightxdm-install --de "
      printf "===SESS===\n"
      complete -C "lightxdm-install --install-session "
      printf "===SESS_SUB===\n"
      complete -C "lightxdm-install --install-session sub/ne"
      printf "===FROM===\n"
      complete -C "lightxdm-install --from-session sw"
    '
  )"
  comp_fish_a_rc=$?
  set -e

  comp_fish_a_sec=""
  comp_fish_a_opts=""
  comp_fish_a_shell=""
  comp_fish_a_login=""
  comp_fish_a_delay=""
  comp_fish_a_cwin=""
  comp_fish_a_journal=""
  comp_fish_a_de=""
  comp_fish_a_sess=""
  comp_fish_a_sess_sub=""
  comp_fish_a_from=""
  while IFS= read -r comp_fish_line; do
    case "$comp_fish_line" in
      ===OPTS=== | ===SHELL=== | ===LOGIN=== | ===DELAY=== | ===CWIN=== | ===JOURNAL=== | ===DE=== | ===SESS=== | ===SESS_SUB=== | ===FROM===)
        comp_fish_a_sec="$comp_fish_line"
        continue
        ;;
    esac
    comp_fish_word="${comp_fish_line%%$'\t'*}"
    [[ -n "$comp_fish_word" ]] || continue
    case "$comp_fish_a_sec" in
      ===OPTS===) comp_fish_a_opts+="${comp_fish_a_opts:+$'\n'}$comp_fish_word" ;;
      ===SHELL===) comp_fish_a_shell+="${comp_fish_a_shell:+$'\n'}$comp_fish_word" ;;
      ===LOGIN===) comp_fish_a_login+="${comp_fish_a_login:+$'\n'}$comp_fish_word" ;;
      ===DELAY===) comp_fish_a_delay+="${comp_fish_a_delay:+$'\n'}$comp_fish_word" ;;
      ===CWIN===) comp_fish_a_cwin+="${comp_fish_a_cwin:+$'\n'}$comp_fish_word" ;;
      ===JOURNAL===) comp_fish_a_journal+="${comp_fish_a_journal:+$'\n'}$comp_fish_word" ;;
      ===DE===) comp_fish_a_de+="${comp_fish_a_de:+$'\n'}$comp_fish_word" ;;
      ===SESS===) comp_fish_a_sess+="${comp_fish_a_sess:+$'\n'}$comp_fish_word" ;;
      ===SESS_SUB===) comp_fish_a_sess_sub+="${comp_fish_a_sess_sub:+$'\n'}$comp_fish_word" ;;
      ===FROM===) comp_fish_a_from+="${comp_fish_a_from:+$'\n'}$comp_fish_word" ;;
    esac
  done <<<"$comp_fish_a_out"

  if [[ $comp_fish_a_rc -ne 0 ]]; then
    comp_fish_a_report+=" [rc=$comp_fish_a_rc]"
  else
    mapfile -t comp_fish_got_opts <<<"$comp_fish_a_opts"
    for comp_opt in "${comp_expected_install_opts[@]}"; do
      if ! grep -Fxq -- "$comp_opt" <<<"$comp_fish_a_opts"; then
        comp_fish_a_report+=" [missing $comp_opt]"
      fi
    done
    if grep -Fxq -- "--no-polkit-rule" <<<"$comp_fish_a_opts"; then
      comp_fish_a_report+=" [unexpected deprecated --no-polkit-rule]"
    fi
    if [[ ${#comp_fish_got_opts[@]} -ne ${#comp_expected_install_opts[@]} ]]; then
      comp_fish_a_report+=" [opt count: got ${#comp_fish_got_opts[@]}, expected ${#comp_expected_install_opts[@]}]"
    fi

    mapfile -t comp_fish_got_shell <<<"$comp_fish_a_shell"
    for comp_val in zsh fish auto remove; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_fish_a_shell"; then
        comp_fish_a_report+=" [--setup-shell missing $comp_val]"
      fi
    done
    if [[ ${#comp_fish_got_shell[@]} -ne 4 ]]; then
      comp_fish_a_report+=" [--setup-shell count=${#comp_fish_got_shell[@]}]"
    fi

    mapfile -t comp_fish_got_login <<<"$comp_fish_a_login"
    for comp_val in password autologin; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_fish_a_login"; then
        comp_fish_a_report+=" [--login-mode missing $comp_val]"
      fi
    done
    if [[ ${#comp_fish_got_login[@]} -ne 2 ]]; then
      comp_fish_a_report+=" [--login-mode count=${#comp_fish_got_login[@]}]"
    fi

    if [[ "$comp_fish_a_delay" != "off" ]]; then
      comp_fish_a_report+=" [--autostart-delay got '$comp_fish_a_delay', expected 'off']"
    fi
    if [[ "$comp_fish_a_cwin" != "default" ]]; then
      comp_fish_a_report+=" [--crash-window got '$comp_fish_a_cwin', expected 'default']"
    fi

    mapfile -t comp_fish_got_journal <<<"$comp_fish_a_journal"
    for comp_val in on off; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_fish_a_journal"; then
        comp_fish_a_report+=" [--session-journal missing $comp_val]"
      fi
    done
    if [[ ${#comp_fish_got_journal[@]} -ne 2 ]]; then
      comp_fish_a_report+=" [--session-journal count=${#comp_fish_got_journal[@]}]"
    fi

    for comp_de in plasma gnome xfce lxqt lxde mate cinnamon budgie i3 myx11 mywl; do
      if ! grep -Fxq -- "$comp_de" <<<"$comp_fish_a_de"; then
        comp_fish_a_report+=" [--de missing $comp_de]"
      fi
    done
    if grep -Fxq -- "xfce.broken" <<<"$comp_fish_a_de"; then
      comp_fish_a_report+=" [--de offered xfce.broken]"
    fi
    comp_fish_xfce_count="$(grep -Fxc -- "xfce" <<<"$comp_fish_a_de" || true)"
    if [[ "$comp_fish_xfce_count" != "1" ]]; then
      comp_fish_a_report+=" [--de xfce count=$comp_fish_xfce_count]"
    fi

    for comp_sess in local-wm.desktop openbox.desktop sway.desktop; do
      if ! grep -Fxq -- "$comp_sess" <<<"$comp_fish_a_sess"; then
        comp_fish_a_report+=" [--install-session missing $comp_sess]"
      fi
    done
    if [[ "$comp_fish_a_sess_sub" != "sub/nested-wm.desktop" ]]; then
      comp_fish_a_report+=" [--install-session sub/ne got '$comp_fish_a_sess_sub']"
    fi
    if [[ "$comp_fish_a_from" != "sway.desktop" ]]; then
      comp_fish_a_report+=" [--from-session sw got '$comp_fish_a_from']"
    fi
  fi

  : >"$comp_help_log"
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_cache_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      complete -C "lightxdm-install --" >/dev/null
      complete -C "lightxdm-install --setup-g"
    '
  )"
  comp_fish_cache_rc=$?
  set -e
  comp_fish_cache_word="${comp_fish_cache_out%%$'\t'*}"
  if [[ $comp_fish_cache_rc -ne 0 || "$comp_fish_cache_word" != "--setup-gpg" || "$(<"$comp_help_log")" != "--help" ]]; then
    comp_fish_a_report+=" [cache check: rc=$comp_fish_cache_rc, out=$comp_fish_cache_out, log=$(tr '\n' ';' <"$comp_help_log")]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_fish_a_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi

  if [[ -z "$comp_fish_a_report" ]]; then
    pass "fish completion for lightxdm-install covers all ${#comp_expected_install_opts[@]} parse_install_args options, values, --de, sessions, and --help caching without sudo"
  else
    fail "fish completion lightxdm-install:$comp_fish_a_report"
  fi
else
  skip "fish completion for lightxdm-install options, values, --de, sessions, and --help caching (fish missing)"
fi

if comp_fish_path="$(command -v fish)"; then
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_user_out="$(
    cd "$comp_usess_dir/cwd" || exit 1
    export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      COMP_USESS_DIR="$comp_usess_dir" COMP_SESS_DIR="$comp_dir/sess" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    unset SESSION_ROOT XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      set -gx XDG_DATA_HOME "$COMP_USESS_DIR/xdg"
      printf "===XDG_INST===\n"
      complete -C "lightxdm-install --install-session "
      printf "===XDG_FROM===\n"
      complete -C "lightxdm-install --from-session "
      set -gx SESSION_ROOT "$COMP_SESS_DIR"
      printf "===ROOT===\n"
      complete -C "lightxdm-install --install-session "
      printf "===ROOT_FROM===\n"
      complete -C "lightxdm-install --from-session "
      set -gx USER_WAYLAND_SESSIONS_DIR "$COMP_USESS_DIR/custom_wl"
      printf "===USER_WL_ROOT===\n"
      complete -C "lightxdm-install --install-session "
      printf "===USER_WL_FROM===\n"
      complete -C "lightxdm-install --from-session "
      set -e SESSION_ROOT
      printf "===USER_WL_ALONE===\n"
      complete -C "lightxdm-install --install-session "
      set -e USER_WAYLAND_SESSIONS_DIR
      set -gx XDG_DATA_HOME rel_xdg
      printf "===REL_XDG===\n"
      complete -C "lightxdm-install --install-session "
      set -e XDG_DATA_HOME
      set -gx XSESSIONS_DIR "$COMP_SESS_DIR/usr/share/xsessions//"
      set -gx USER_XSESSIONS_DIR "$COMP_SESS_DIR/usr/share/xsessions"
      set -gx WAYLAND_SESSIONS_DIR "$COMP_SESS_DIR/usr/share/wayland-sessions"
      set -gx USER_WAYLAND_SESSIONS_DIR "$COMP_SESS_DIR/usr/share/wayland-sessions/"
      printf "===DEDUP===\n"
      complete -C "lightxdm-install --install-session "
    '
  )"
  comp_fish_user_rc=$?
  set -e
  comp_fish_user_report="$(comp_check_user_session_sections "$comp_fish_user_rc" "$comp_fish_user_out")"
  comp_usess_home_after="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"
  if [[ "$comp_usess_home_after" != "$comp_usess_home_before" ]]; then
    comp_fish_user_report+=" [HOME modified during fish completion]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_fish_user_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi
  if [[ -z "$comp_fish_user_report" ]]; then
    pass "fish completion for --install-session/--from-session scans user session dirs by XDG_DATA_HOME, HOME, and USER_* rules without sudo or HOME writes"
  else
    fail "fish completion user session dirs:$comp_fish_user_report"
  fi
else
  skip "fish completion for --install-session/--from-session user session dirs (fish missing)"
fi

# (b) Zsh completion: lightxdm-install options, --setup-shell, --login-mode, --autostart-delay,
# --session-journal, --de (built-ins + custom), --install-session, and once-per-shell --help caching with compadd stubbed.
if comp_zsh_path="$(command -v zsh)"; then
  comp_zsh_b_report=""
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_b_out="$(
    cd "$comp_dir/cwd" || exit 1
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
    "$comp_zsh_path" -f -c '
      fpath=("$COMP_ZSH_DIR" $fpath)
      autoload -Uz _lightxdm
      compadd() {
        while (( $# > 0 )); do
          case "$1" in
            --) shift; break ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        (( $# > 0 )) && printf "%s\n" "$@"
      }
      _files() {
        local f
        for f in *(N); do
          printf "%s\n" "$f"
        done
      }
      print "===OPTS==="
      words=(lightxdm-install --); CURRENT=2; _lightxdm
      print "===SHELL==="
      words=(lightxdm-install --setup-shell ""); CURRENT=3; _lightxdm
      print "===LOGIN==="
      words=(lightxdm-install --login-mode ""); CURRENT=3; _lightxdm
      print "===DELAY==="
      words=(lightxdm-install --autostart-delay ""); CURRENT=3; _lightxdm
      print "===CWIN==="
      words=(lightxdm-install --crash-window ""); CURRENT=3; _lightxdm
      print "===JOURNAL==="
      words=(lightxdm-install --session-journal ""); CURRENT=3; _lightxdm
      print "===DE==="
      words=(lightxdm-install --de ""); CURRENT=3; _lightxdm
      print "===SESS==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_b_rc=$?
  set -e

  comp_zsh_b_sec=""
  comp_zsh_b_opts=""
  comp_zsh_b_shell=""
  comp_zsh_b_login=""
  comp_zsh_b_delay=""
  comp_zsh_b_cwin=""
  comp_zsh_b_journal=""
  comp_zsh_b_de=""
  comp_zsh_b_sess=""
  while IFS= read -r comp_zsh_line; do
    case "$comp_zsh_line" in
      ===OPTS=== | ===SHELL=== | ===LOGIN=== | ===DELAY=== | ===CWIN=== | ===JOURNAL=== | ===DE=== | ===SESS===)
        comp_zsh_b_sec="$comp_zsh_line"
        continue
        ;;
    esac
    [[ -n "$comp_zsh_line" ]] || continue
    case "$comp_zsh_b_sec" in
      ===OPTS===) comp_zsh_b_opts+="${comp_zsh_b_opts:+$'\n'}$comp_zsh_line" ;;
      ===SHELL===) comp_zsh_b_shell+="${comp_zsh_b_shell:+$'\n'}$comp_zsh_line" ;;
      ===LOGIN===) comp_zsh_b_login+="${comp_zsh_b_login:+$'\n'}$comp_zsh_line" ;;
      ===DELAY===) comp_zsh_b_delay+="${comp_zsh_b_delay:+$'\n'}$comp_zsh_line" ;;
      ===CWIN===) comp_zsh_b_cwin+="${comp_zsh_b_cwin:+$'\n'}$comp_zsh_line" ;;
      ===JOURNAL===) comp_zsh_b_journal+="${comp_zsh_b_journal:+$'\n'}$comp_zsh_line" ;;
      ===DE===) comp_zsh_b_de+="${comp_zsh_b_de:+$'\n'}$comp_zsh_line" ;;
      ===SESS===) comp_zsh_b_sess+="${comp_zsh_b_sess:+$'\n'}$comp_zsh_line" ;;
    esac
  done <<<"$comp_zsh_b_out"

  if [[ $comp_zsh_b_rc -ne 0 ]]; then
    comp_zsh_b_report+=" [rc=$comp_zsh_b_rc]"
  else
    mapfile -t comp_zsh_got_opts <<<"$comp_zsh_b_opts"
    for comp_opt in "${comp_expected_install_opts[@]}"; do
      if ! grep -Fxq -- "$comp_opt" <<<"$comp_zsh_b_opts"; then
        comp_zsh_b_report+=" [missing $comp_opt]"
      fi
    done
    if grep -Fxq -- "--no-polkit-rule" <<<"$comp_zsh_b_opts"; then
      comp_zsh_b_report+=" [unexpected deprecated --no-polkit-rule]"
    fi
    if [[ ${#comp_zsh_got_opts[@]} -ne ${#comp_expected_install_opts[@]} ]]; then
      comp_zsh_b_report+=" [opt count: got ${#comp_zsh_got_opts[@]}, expected ${#comp_expected_install_opts[@]}]"
    fi

    mapfile -t comp_zsh_got_shell <<<"$comp_zsh_b_shell"
    for comp_val in zsh fish auto remove; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_zsh_b_shell"; then
        comp_zsh_b_report+=" [--setup-shell missing $comp_val]"
      fi
    done
    if [[ ${#comp_zsh_got_shell[@]} -ne 4 ]]; then
      comp_zsh_b_report+=" [--setup-shell count=${#comp_zsh_got_shell[@]}]"
    fi

    mapfile -t comp_zsh_got_login <<<"$comp_zsh_b_login"
    for comp_val in password autologin; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_zsh_b_login"; then
        comp_zsh_b_report+=" [--login-mode missing $comp_val]"
      fi
    done
    if [[ ${#comp_zsh_got_login[@]} -ne 2 ]]; then
      comp_zsh_b_report+=" [--login-mode count=${#comp_zsh_got_login[@]}]"
    fi

    if [[ "$comp_zsh_b_delay" != "off" ]]; then
      comp_zsh_b_report+=" [--autostart-delay got '$comp_zsh_b_delay', expected 'off']"
    fi
    if [[ "$comp_zsh_b_cwin" != "default" ]]; then
      comp_zsh_b_report+=" [--crash-window got '$comp_zsh_b_cwin', expected 'default']"
    fi

    mapfile -t comp_zsh_got_journal <<<"$comp_zsh_b_journal"
    for comp_val in on off; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_zsh_b_journal"; then
        comp_zsh_b_report+=" [--session-journal missing $comp_val]"
      fi
    done
    if [[ ${#comp_zsh_got_journal[@]} -ne 2 ]]; then
      comp_zsh_b_report+=" [--session-journal count=${#comp_zsh_got_journal[@]}]"
    fi

    for comp_de in plasma gnome xfce lxqt lxde mate cinnamon budgie i3 myx11 mywl; do
      if ! grep -Fxq -- "$comp_de" <<<"$comp_zsh_b_de"; then
        comp_zsh_b_report+=" [--de missing $comp_de]"
      fi
    done
    if grep -Fxq -- "xfce.broken" <<<"$comp_zsh_b_de"; then
      comp_zsh_b_report+=" [--de offered xfce.broken]"
    fi
    comp_zsh_xfce_count="$(grep -Fxc -- "xfce" <<<"$comp_zsh_b_de" || true)"
    if [[ "$comp_zsh_xfce_count" != "1" ]]; then
      comp_zsh_b_report+=" [--de xfce count=$comp_zsh_xfce_count]"
    fi

    for comp_sess in local-wm.desktop openbox.desktop sway.desktop; do
      if ! grep -Fxq -- "$comp_sess" <<<"$comp_zsh_b_sess"; then
        comp_zsh_b_report+=" [--install-session missing $comp_sess]"
      fi
    done
  fi

  : >"$comp_help_log"
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_cache_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f -c '
      fpath=("$COMP_ZSH_DIR" $fpath)
      autoload -Uz _lightxdm
      compadd() {
        while (( $# > 0 )); do
          case "$1" in
            --) shift; break ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        (( $# > 0 )) && printf "%s\n" "$@"
      }
      words=(lightxdm-install --); CURRENT=2; _lightxdm >/dev/null
      words=(lightxdm-install --login-mode ""); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_cache_rc=$?
  set -e
  if [[ $comp_zsh_cache_rc -ne 0 || "$comp_zsh_cache_out" != $'password\nautologin' || "$(<"$comp_help_log")" != "--help" ]]; then
    comp_zsh_b_report+=" [cache check: rc=$comp_zsh_cache_rc, out=$comp_zsh_cache_out, log=$(tr '\n' ';' <"$comp_help_log")]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_zsh_b_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi

  if [[ -z "$comp_zsh_b_report" ]]; then
    pass "zsh completion for lightxdm-install covers all ${#comp_expected_install_opts[@]} parse_install_args options, values, --de, sessions, and --help caching without sudo"
  else
    fail "zsh completion lightxdm-install:$comp_zsh_b_report"
  fi
else
  skip "zsh completion for lightxdm-install options, values, --de, sessions, and --help caching (zsh missing)"
fi

if comp_zsh_path="$(command -v zsh)"; then
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_user_out="$(
    cd "$comp_usess_dir/cwd" || exit 1
    export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      COMP_USESS_DIR="$comp_usess_dir" COMP_SESS_DIR="$comp_dir/sess" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    unset SESSION_ROOT XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    "$comp_zsh_path" -f -c '
      fpath=("$COMP_ZSH_DIR" $fpath)
      autoload -Uz _lightxdm
      compadd() {
        while (( $# > 0 )); do
          case "$1" in
            --) shift; break ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        (( $# > 0 )) && printf "%s\n" "$@"
      }
      _files() {
        local f
        for f in *(N); do
          printf "%s\n" "$f"
        done
      }
      export XDG_DATA_HOME="$COMP_USESS_DIR/xdg"
      print "===XDG_INST==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      print "===XDG_FROM==="
      words=(lightxdm-install --from-session ""); CURRENT=3; _lightxdm
      export SESSION_ROOT="$COMP_SESS_DIR"
      print "===ROOT==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      print "===ROOT_FROM==="
      words=(lightxdm-install --from-session ""); CURRENT=3; _lightxdm
      export USER_WAYLAND_SESSIONS_DIR="$COMP_USESS_DIR/custom_wl"
      print "===USER_WL_ROOT==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      print "===USER_WL_FROM==="
      words=(lightxdm-install --from-session ""); CURRENT=3; _lightxdm
      unset SESSION_ROOT
      print "===USER_WL_ALONE==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      unset USER_WAYLAND_SESSIONS_DIR
      export XDG_DATA_HOME="rel_xdg"
      print "===REL_XDG==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      unset XDG_DATA_HOME
      export XSESSIONS_DIR="$COMP_SESS_DIR/usr/share/xsessions//"
      export USER_XSESSIONS_DIR="$COMP_SESS_DIR/usr/share/xsessions"
      export WAYLAND_SESSIONS_DIR="$COMP_SESS_DIR/usr/share/wayland-sessions"
      export USER_WAYLAND_SESSIONS_DIR="$COMP_SESS_DIR/usr/share/wayland-sessions/"
      print "===DEDUP==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_user_rc=$?
  set -e
  comp_zsh_user_report="$(comp_check_user_session_sections "$comp_zsh_user_rc" "$comp_zsh_user_out")"
  comp_usess_home_after="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"
  if [[ "$comp_usess_home_after" != "$comp_usess_home_before" ]]; then
    comp_zsh_user_report+=" [HOME modified during zsh completion]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_zsh_user_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi
  if [[ -z "$comp_zsh_user_report" ]]; then
    pass "zsh completion for --install-session/--from-session scans user session dirs by XDG_DATA_HOME, HOME, and USER_* rules without sudo or HOME writes"
  else
    fail "zsh completion user session dirs:$comp_zsh_user_report"
  fi
else
  skip "zsh completion for --install-session/--from-session user session dirs (zsh missing)"
fi

# (c) Fish sibling files and zsh #compdef complete lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (<username> gives users).
if comp_fish_path="$(command -v fish)"; then
  comp_fish_c_report=""
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_uninst="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c 'set -p fish_complete_path "$COMP_FISH_DIR"; complete -C "lightxdm-uninstall --"'
  )"
  comp_fish_uninst_rc=$?
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_update="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c 'set -p fish_complete_path "$COMP_FISH_DIR"; complete -C "lightxdm-update --"'
  )"
  comp_fish_update_rc=$?
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_auto="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      printf "===OPTS===\n"
      complete -C "lightxdm-autologin --"
      printf "===USER===\n"
      complete -C "lightxdm-autologin r"
    '
  )"
  comp_fish_auto_rc=$?
  # Bare-name sibling sourcing in an untrusted directory must never load lightxdm-install.fish from CWD.
  comp_fish_decoy_dir="$comp_dir/decoy_fish"
  rm -rf "$comp_fish_decoy_dir"
  mkdir -p "$comp_fish_decoy_dir"
  cp -- "$REPO_ROOT/completions/fish/lightxdm-uninstall.fish" "$comp_fish_decoy_dir/lightxdm-uninstall.fish"
  printf 'echo decoy >"%s/decoy-ran"\nfunction __lightxdm_complete; echo decoy; end\n' "$comp_fish_decoy_dir" >"$comp_fish_decoy_dir/lightxdm-install.fish"
  comp_fish_bare="$(
    cd "$comp_fish_decoy_dir" || exit 1
    export HOME="$comp_dir/home"
    "$comp_fish_path" --no-config -c 'source lightxdm-uninstall.fish; if functions -q __lightxdm_complete; echo defined; else; echo undefined; end'
  )"
  comp_fish_bare_rc=$?
  set -e

  comp_fish_uninst_clean="$(cut -f1 <<<"$comp_fish_uninst")"
  mapfile -t comp_fish_uninst_arr <<<"$comp_fish_uninst_clean"
  if [[ $comp_fish_uninst_rc -ne 0 || ${#comp_fish_uninst_arr[@]} -ne 4 ]]; then
    comp_fish_c_report+=" [uninstall rc=$comp_fish_uninst_rc out=$comp_fish_uninst]"
  else
    for comp_opt in --keyring-only --dry-run --json --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_fish_uninst_clean" || comp_fish_c_report+=" [uninstall missing $comp_opt]"
    done
  fi

  comp_fish_update_clean="$(cut -f1 <<<"$comp_fish_update")"
  mapfile -t comp_fish_update_arr <<<"$comp_fish_update_clean"
  if [[ $comp_fish_update_rc -ne 0 || ${#comp_fish_update_arr[@]} -ne 4 ]]; then
    comp_fish_c_report+=" [update rc=$comp_fish_update_rc out=$comp_fish_update]"
  else
    for comp_opt in --dry-run --non-interactive --dotfile-updates --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_fish_update_clean" || comp_fish_c_report+=" [update missing $comp_opt]"
    done
  fi

  comp_fish_auto_sec=""
  comp_fish_auto_opts=""
  comp_fish_auto_users=""
  while IFS= read -r comp_fish_line; do
    case "$comp_fish_line" in
      ===OPTS=== | ===USER===)
        comp_fish_auto_sec="$comp_fish_line"
        continue
        ;;
    esac
    comp_fish_word="${comp_fish_line%%$'\t'*}"
    [[ -n "$comp_fish_word" ]] || continue
    case "$comp_fish_auto_sec" in
      ===OPTS===) comp_fish_auto_opts+="${comp_fish_auto_opts:+$'\n'}$comp_fish_word" ;;
      ===USER===) comp_fish_auto_users+="${comp_fish_auto_users:+$'\n'}$comp_fish_word" ;;
    esac
  done <<<"$comp_fish_auto"
  mapfile -t comp_fish_auto_arr <<<"$comp_fish_auto_opts"
  if [[ $comp_fish_auto_rc -ne 0 || ${#comp_fish_auto_arr[@]} -ne 5 ]]; then
    comp_fish_c_report+=" [autologin rc=$comp_fish_auto_rc out=$comp_fish_auto]"
  else
    for comp_opt in --disable --require-password --status --json --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_fish_auto_opts" || comp_fish_c_report+=" [autologin missing $comp_opt]"
    done
    grep -Fxq -- "root" <<<"$comp_fish_auto_users" || comp_fish_c_report+=" [autologin <username> missing root in '$comp_fish_auto_users']"
  fi

  if [[ $comp_fish_bare_rc -ne 0 || "$comp_fish_bare" != "undefined" || -e "$comp_fish_decoy_dir/decoy-ran" ]]; then
    comp_fish_c_report+=" [bare loader: rc=$comp_fish_bare_rc, out=$comp_fish_bare, decoy ran: $([[ -e "$comp_fish_decoy_dir/decoy-ran" ]] && echo yes || echo no)]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_fish_c_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi

  if [[ -z "$comp_fish_c_report" ]]; then
    pass "fish sibling completion files complete lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (including <username>) safely"
  else
    fail "fish sibling completion files:$comp_fish_c_report"
  fi
else
  skip "fish sibling completion files for lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (fish missing)"
fi

if comp_zsh_path="$(command -v zsh)"; then
  comp_zsh_c_report=""
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_c_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f -c '
      fpath=("$COMP_ZSH_DIR" $fpath)
      autoload -Uz _lightxdm
      compadd() {
        while (( $# > 0 )); do
          case "$1" in
            --) shift; break ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        (( $# > 0 )) && printf "%s\n" "$@"
      }
      _users() {
        printf "USERS_CALLED\n"
        compadd -- ${(k)userdirs}
      }
      print "===UNINST==="
      words=(lightxdm-uninstall --); CURRENT=2; _lightxdm
      print "===UPDATE==="
      words=(lightxdm-update --); CURRENT=2; _lightxdm
      print "===AUTO==="
      words=(lightxdm-autologin --); CURRENT=2; _lightxdm
      print "===USER==="
      words=(lightxdm-autologin r); CURRENT=2; _lightxdm
      print "===OWNER==="
      words=(lightxdm-install --set-owner ""); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_c_rc=$?
  set -e

  comp_zsh_c_sec=""
  comp_zsh_c_uninst=""
  comp_zsh_c_update=""
  comp_zsh_c_auto=""
  comp_zsh_c_user=""
  comp_zsh_c_owner=""
  while IFS= read -r comp_zsh_line; do
    case "$comp_zsh_line" in
      ===UNINST=== | ===UPDATE=== | ===AUTO=== | ===USER=== | ===OWNER===)
        comp_zsh_c_sec="$comp_zsh_line"
        continue
        ;;
    esac
    [[ -n "$comp_zsh_line" ]] || continue
    case "$comp_zsh_c_sec" in
      ===UNINST===) comp_zsh_c_uninst+="${comp_zsh_c_uninst:+$'\n'}$comp_zsh_line" ;;
      ===UPDATE===) comp_zsh_c_update+="${comp_zsh_c_update:+$'\n'}$comp_zsh_line" ;;
      ===AUTO===) comp_zsh_c_auto+="${comp_zsh_c_auto:+$'\n'}$comp_zsh_line" ;;
      ===USER===) comp_zsh_c_user+="${comp_zsh_c_user:+$'\n'}$comp_zsh_line" ;;
      ===OWNER===) comp_zsh_c_owner+="${comp_zsh_c_owner:+$'\n'}$comp_zsh_line" ;;
    esac
  done <<<"$comp_zsh_c_out"

  if [[ $comp_zsh_c_rc -ne 0 ]]; then
    comp_zsh_c_report+=" [rc=$comp_zsh_c_rc]"
  else
    mapfile -t comp_zsh_uninst_arr <<<"$comp_zsh_c_uninst"
    if [[ ${#comp_zsh_uninst_arr[@]} -ne 4 ]]; then
      comp_zsh_c_report+=" [uninstall count=${#comp_zsh_uninst_arr[@]}]"
    fi
    for comp_opt in --keyring-only --dry-run --json --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_zsh_c_uninst" || comp_zsh_c_report+=" [uninstall missing $comp_opt]"
    done

    mapfile -t comp_zsh_update_arr <<<"$comp_zsh_c_update"
    if [[ ${#comp_zsh_update_arr[@]} -ne 4 ]]; then
      comp_zsh_c_report+=" [update count=${#comp_zsh_update_arr[@]}]"
    fi
    for comp_opt in --dry-run --non-interactive --dotfile-updates --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_zsh_c_update" || comp_zsh_c_report+=" [update missing $comp_opt]"
    done

    mapfile -t comp_zsh_auto_arr <<<"$comp_zsh_c_auto"
    if [[ ${#comp_zsh_auto_arr[@]} -ne 5 ]]; then
      comp_zsh_c_report+=" [autologin count=${#comp_zsh_auto_arr[@]}]"
    fi
    for comp_opt in --disable --require-password --status --json --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_zsh_c_auto" || comp_zsh_c_report+=" [autologin missing $comp_opt]"
    done

    if ! grep -Fxq -- "USERS_CALLED" <<<"$comp_zsh_c_user" || ! grep -Fxq -- "root" <<<"$comp_zsh_c_user"; then
      comp_zsh_c_report+=" [autologin <username> failed: $comp_zsh_c_user]"
    fi
    if ! grep -Fxq -- "USERS_CALLED" <<<"$comp_zsh_c_owner" || ! grep -Fxq -- "root" <<<"$comp_zsh_c_owner"; then
      comp_zsh_c_report+=" [--set-owner <user> failed: $comp_zsh_c_owner]"
    fi
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_zsh_c_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi

  if [[ -z "$comp_zsh_c_report" ]]; then
    pass "zsh completion covers lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (including <username> and --set-owner <user>)"
  else
    fail "zsh completion sibling commands:$comp_zsh_c_report"
  fi
else
  skip "zsh completion for lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (zsh missing)"
fi

# (d) A decoy lightxdm-install on a relative PATH entry or typed path is never executed by fish or zsh.
if comp_fish_path="$(command -v fish)"; then
  rm -f "$comp_exec_dir/decoy-exec-ran"
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_decoy_out="$(
    cd "$comp_exec_dir" || exit 1
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_FISH_DIR="$REPO_ROOT/completions/fish"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      printf "path:%s\n" (complete -C "./lightxdm-install --" | string join " ")
      set -gx PATH . $PATH
      printf "relpath:%s\n" (complete -C "lightxdm-install --" | string join " ")
    '
  )"
  comp_fish_decoy_rc=$?
  set -e
  if [[ $comp_fish_decoy_rc -eq 0 && "$comp_fish_decoy_out" == $'path:\nrelpath:' && ! -e "$comp_exec_dir/decoy-exec-ran" ]]; then
    pass "fish completion never executes a decoy lightxdm-install via typed path or relative PATH entry"
  else
    fail "fish decoy launcher guard (rc=$comp_fish_decoy_rc, out=$comp_fish_decoy_out, decoy ran: $([[ -e "$comp_exec_dir/decoy-exec-ran" ]] && echo yes || echo no))"
  fi
else
  skip "fish completion never executes a decoy lightxdm-install on relative PATH (fish missing)"
fi

if comp_zsh_path="$(command -v zsh)"; then
  rm -f "$comp_exec_dir/decoy-exec-ran"
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_decoy_out="$(
    cd "$comp_exec_dir" || exit 1
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_ZSH_DIR="$REPO_ROOT/completions/zsh"
    "$comp_zsh_path" -f -c '
      fpath=("$COMP_ZSH_DIR" $fpath)
      autoload -Uz _lightxdm
      compadd() {
        while (( $# > 0 )); do
          case "$1" in
            --) shift; break ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        (( $# > 0 )) && printf "%s\n" "$@"
      }
      words=(./lightxdm-install --); CURRENT=2
      printf "path:%s\n" "$(_lightxdm)"
      PATH=".:$PATH"
      words=(lightxdm-install --); CURRENT=2
      printf "relpath:%s\n" "$(_lightxdm)"
    '
  )"
  comp_zsh_decoy_rc=$?
  set -e
  if [[ $comp_zsh_decoy_rc -eq 0 && "$comp_zsh_decoy_out" == $'path:\nrelpath:' && ! -e "$comp_exec_dir/decoy-exec-ran" ]]; then
    pass "zsh completion never executes a decoy lightxdm-install via typed path or relative PATH entry"
  else
    fail "zsh decoy launcher guard (rc=$comp_zsh_decoy_rc, out=$comp_zsh_decoy_out, decoy ran: $([[ -e "$comp_exec_dir/decoy-exec-ran" ]] && echo yes || echo no))"
  fi
else
  skip "zsh completion never executes a decoy lightxdm-install on relative PATH (zsh missing)"
fi

# (e) Mutation check: removing one option line from stub --help drops it from both fish and zsh.
if comp_fish_path="$(command -v fish)"; then
  comp_fish_e_report=""
  : >"$comp_help_log"
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_drop_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=drop \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c 'set -p fish_complete_path "$COMP_FISH_DIR"; complete -C "lightxdm-install --"'
  )"
  comp_fish_drop_rc=$?
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_add_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=add \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      printf "===OPT===\n"
      complete -C "lightxdm-install --synt"
      printf "===VAL===\n"
      complete -C "lightxdm-install --synthetic-flag "
    '
  )"
  comp_fish_add_rc=$?
  set -e
  comp_fish_drop_clean="$(cut -f1 <<<"$comp_fish_drop_out")"
  if [[ $comp_fish_drop_rc -ne 0 ]] || grep -Fxq -- "--setup-gpg" <<<"$comp_fish_drop_clean" ||
    ! grep -Fxq -- "--setup-shell" <<<"$comp_fish_drop_clean"; then
    comp_fish_e_report+=" [drop --setup-gpg rc=$comp_fish_drop_rc]"
  fi
  comp_fish_add_clean="$(cut -f1 <<<"$comp_fish_add_out")"
  if [[ $comp_fish_add_rc -ne 0 ]] || ! grep -Fxq -- "--synthetic-flag" <<<"$comp_fish_add_clean" ||
    ! grep -Fxq -- "alpha" <<<"$comp_fish_add_clean" || ! grep -Fxq -- "beta" <<<"$comp_fish_add_clean"; then
    comp_fish_e_report+=" [add --synthetic-flag rc=$comp_fish_add_rc out=$comp_fish_add_out]"
  fi
  if [[ -z "$comp_fish_e_report" ]]; then
    pass "fish completion tracks --help option removal and addition dynamically"
  else
    fail "fish completion --help mutation:$comp_fish_e_report"
  fi
else
  skip "fish completion tracks --help option removal and addition (fish missing)"
fi

if comp_zsh_path="$(command -v zsh)"; then
  comp_zsh_e_report=""
  : >"$comp_help_log"
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_drop_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=drop \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f -c '
      fpath=("$COMP_ZSH_DIR" $fpath)
      autoload -Uz _lightxdm
      compadd() {
        while (( $# > 0 )); do
          case "$1" in
            --) shift; break ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        (( $# > 0 )) && printf "%s\n" "$@"
      }
      words=(lightxdm-install --); CURRENT=2; _lightxdm
    '
  )"
  comp_zsh_drop_rc=$?
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_add_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=add \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f -c '
      fpath=("$COMP_ZSH_DIR" $fpath)
      autoload -Uz _lightxdm
      compadd() {
        while (( $# > 0 )); do
          case "$1" in
            --) shift; break ;;
            -*) shift ;;
            *) break ;;
          esac
        done
        (( $# > 0 )) && printf "%s\n" "$@"
      }
      print "===OPT==="
      words=(lightxdm-install --); CURRENT=2; _lightxdm
      print "===VAL==="
      words=(lightxdm-install --synthetic-flag ""); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_add_rc=$?
  set -e
  if [[ $comp_zsh_drop_rc -ne 0 ]] || grep -Fxq -- "--setup-gpg" <<<"$comp_zsh_drop_out" ||
    ! grep -Fxq -- "--setup-shell" <<<"$comp_zsh_drop_out"; then
    comp_zsh_e_report+=" [drop --setup-gpg rc=$comp_zsh_drop_rc]"
  fi
  if [[ $comp_zsh_add_rc -ne 0 ]] || ! grep -Fxq -- "--synthetic-flag" <<<"$comp_zsh_add_out" ||
    ! grep -Fxq -- "alpha" <<<"$comp_zsh_add_out" || ! grep -Fxq -- "beta" <<<"$comp_zsh_add_out"; then
    comp_zsh_e_report+=" [add --synthetic-flag rc=$comp_zsh_add_rc out=$comp_zsh_add_out]"
  fi
  if [[ -z "$comp_zsh_e_report" ]]; then
    pass "zsh completion tracks --help option removal and addition dynamically"
  else
    fail "zsh completion --help mutation:$comp_zsh_e_report"
  fi
else
  skip "zsh completion tracks --help option removal and addition (zsh missing)"
fi

# docs/cli-reference.md covers every option in install.sh --help's Options section.
cli_ref_doc="$REPO_ROOT/docs/cli-reference.md"
cli_ref_report=""
set +e
cli_ref_help_out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)"
cli_ref_help_rc=$?
set -e

cli_ref_help_opts=()
declare -A cli_ref_help_seen=()
cli_ref_in_options=0
cli_ref_re_opt='^  (--[A-Za-z0-9][A-Za-z0-9-]*)([[:space:]]|$)'
if [[ $cli_ref_help_rc -ne 0 ]]; then
  cli_ref_report+=" [install.sh --help rc=$cli_ref_help_rc]"
else
  while IFS= read -r cli_ref_line || [[ -n "$cli_ref_line" ]]; do
    if [[ "$cli_ref_line" =~ ^Options:[[:space:]]*$ ]]; then
      cli_ref_in_options=1
      continue
    fi
    if [[ $cli_ref_in_options -eq 1 ]]; then
      if [[ -z "$cli_ref_line" || "$cli_ref_line" != [[:space:]]* ]]; then
        cli_ref_in_options=0
        continue
      fi
      if [[ "$cli_ref_line" =~ $cli_ref_re_opt ]]; then
        cli_ref_opt="${BASH_REMATCH[1]}"
        if [[ -z "${cli_ref_help_seen["$cli_ref_opt"]+x}" ]]; then
          cli_ref_help_opts+=("$cli_ref_opt")
          cli_ref_help_seen["$cli_ref_opt"]=1
        fi
      fi
    fi
  done <<<"$cli_ref_help_out"
fi

if (( ${#cli_ref_help_opts[@]} < 25 )); then
  cli_ref_report+=" [found only ${#cli_ref_help_opts[@]} options in install.sh --help Options section; expected >= 25]"
fi

declare -A cli_ref_doc_opts=()
cli_ref_bt='`'
cli_ref_re_bullet="^-[[:space:]]+${cli_ref_bt}([^${cli_ref_bt}]+)${cli_ref_bt}"
if [[ ! -r "$cli_ref_doc" ]]; then
  cli_ref_report+=" [missing or unreadable $cli_ref_doc]"
else
  while IFS= read -r cli_ref_line || [[ -n "$cli_ref_line" ]]; do
    if [[ "$cli_ref_line" =~ $cli_ref_re_bullet ]]; then
      cli_ref_span="${BASH_REMATCH[1]}"
      cli_ref_tokens=()
      IFS=$' \t' read -r -a cli_ref_tokens <<<"$cli_ref_span" || true
      if (( ${#cli_ref_tokens[@]} > 0 )); then
        for cli_ref_tok in "${cli_ref_tokens[@]}"; do
          if [[ "$cli_ref_tok" =~ ^--[A-Za-z0-9][A-Za-z0-9-]*$ ]]; then
            cli_ref_doc_opts["$cli_ref_tok"]=1
          fi
        done
      fi
    fi
  done <"$cli_ref_doc"
fi

cli_ref_missing=()
if (( ${#cli_ref_help_opts[@]} > 0 )); then
  for cli_ref_opt in "${cli_ref_help_opts[@]}"; do
    if [[ -z "${cli_ref_doc_opts["$cli_ref_opt"]+x}" ]]; then
      cli_ref_missing+=("$cli_ref_opt")
    fi
  done
fi
if (( ${#cli_ref_missing[@]} > 0 )); then
  cli_ref_report+=" [missing from docs/cli-reference.md: ${cli_ref_missing[*]}]"
fi

if [[ -z "$cli_ref_report" ]]; then
  pass "docs/cli-reference.md has a bullet for all ${#cli_ref_help_opts[@]} install.sh --help options"
else
  fail "docs/cli-reference.md option coverage:$cli_ref_report"
fi

# docs/installation.md's launcher table matches --help for lightxdm-update, lightxdm-uninstall, and lightxdm-autologin.
inst_tbl_doc="$REPO_ROOT/docs/installation.md"
inst_tbl_report=""
inst_tbl_bt='`'
inst_tbl_pipe_esc='\|'
inst_tbl_sep="${inst_tbl_bt} | "
if [[ ! -r "$inst_tbl_doc" ]]; then
  inst_tbl_report+=" [missing or unreadable $inst_tbl_doc]"
else
  for inst_tbl_launcher in lightxdm-update lightxdm-uninstall lightxdm-autologin; do
    set +e
    inst_tbl_help_out="$(
      cd / && HOME="$TMP_DIR/home" LIGHTXDM_DIR="$REPO_ROOT" \
        "$REPO_ROOT/bin/$inst_tbl_launcher" --help </dev/null 2>&1
    )"
    inst_tbl_help_rc=$?
    set -e
    if [[ $inst_tbl_help_rc -ne 0 ]]; then
      inst_tbl_report+=" [$inst_tbl_launcher --help rc=$inst_tbl_help_rc]"
      continue
    fi

    inst_tbl_help_opts="$(
      printf '%s\n' "$inst_tbl_help_out" |
        LC_ALL=C awk '
          match($0, /^  --[a-z][a-z-]*/) {
            opt = substr($0, 3, RLENGTH - 2)
            if (opt != "--help") print opt
          }
        ' |
        LC_ALL=C sort -u
    )"
    if [[ -z "$inst_tbl_help_opts" ]]; then
      inst_tbl_report+=" [$inst_tbl_launcher: no options parsed from --help]"
    fi

    inst_tbl_row_re="^\\| ${inst_tbl_bt}(sudo )?${inst_tbl_launcher}[ ${inst_tbl_bt}]"
    inst_tbl_rows=()
    while IFS= read -r inst_tbl_row || [[ -n "$inst_tbl_row" ]]; do
      inst_tbl_rows+=("$inst_tbl_row")
    done < <(LC_ALL=C grep -E -- "$inst_tbl_row_re" "$inst_tbl_doc" || true)

    if (( ${#inst_tbl_rows[@]} != 1 )); then
      inst_tbl_report+=" [$inst_tbl_launcher: expected 1 table row in docs/installation.md, found ${#inst_tbl_rows[@]}]"
      continue
    fi

    inst_tbl_row="${inst_tbl_rows[0]}"
    if [[ "$inst_tbl_row" != *"$inst_tbl_sep"* ]]; then
      inst_tbl_report+=" [$inst_tbl_launcher: malformed table row in docs/installation.md]"
      continue
    fi
    inst_tbl_cell="${inst_tbl_row#\| }"
    inst_tbl_cell="${inst_tbl_cell%%"${inst_tbl_sep}"*}"

    inst_tbl_doc_opts="$(
      printf '%s\n' "$inst_tbl_cell" |
        LC_ALL=C awk '{
          s = $0
          while (match(s, /--[a-z][a-z-]*/)) {
            print substr(s, RSTART, RLENGTH)
            s = substr(s, RSTART + RLENGTH)
          }
        }' |
        LC_ALL=C sort -u
    )"

    if [[ "$inst_tbl_help_opts" != "$inst_tbl_doc_opts" ]]; then
      inst_tbl_report+=" [$inst_tbl_launcher options mismatch: help=(${inst_tbl_help_opts//$'\n'/ }) doc=(${inst_tbl_doc_opts//$'\n'/ })]"
    fi

    if [[ "$inst_tbl_launcher" == "lightxdm-update" ]]; then
      inst_tbl_usage_lines=()
      while IFS= read -r inst_tbl_usage_line || [[ -n "$inst_tbl_usage_line" ]]; do
        inst_tbl_usage_lines+=("$inst_tbl_usage_line")
      done < <(printf '%s\n' "$inst_tbl_help_out" | LC_ALL=C grep -E '^Usage: ' || true)

      if (( ${#inst_tbl_usage_lines[@]} != 1 )); then
        inst_tbl_report+=" [lightxdm-update: expected 1 Usage: line in --help, found ${#inst_tbl_usage_lines[@]}]"
      else
        inst_tbl_expected_usage="${inst_tbl_usage_lines[0]#Usage: }"
        inst_tbl_expected_usage="${inst_tbl_expected_usage/" [-h|--help]"/}"
        inst_tbl_doc_usage="${inst_tbl_cell//"${inst_tbl_bt}"/}"
        inst_tbl_doc_usage="${inst_tbl_doc_usage//"${inst_tbl_pipe_esc}"/|}"
        if [[ "$inst_tbl_doc_usage" != "$inst_tbl_expected_usage" ]]; then
          inst_tbl_report+=" [lightxdm-update usage mismatch: help=($inst_tbl_expected_usage) doc=($inst_tbl_doc_usage)]"
        fi
      fi
    fi
  done
fi

if [[ -z "$inst_tbl_report" ]]; then
  pass "docs/installation.md launcher table matches --help for lightxdm-update, lightxdm-uninstall, and lightxdm-autologin"
else
  fail "docs/installation.md launcher table:$inst_tbl_report"
fi

# --- install.sh --session-journal <on|off>: standalone, combined, safety, validation, and root checks ---
session_journal_cli_case() (
  local root="$TMP_DIR/session_journal_cli"
  local home="$root/home"
  local state="$root/state"
  local etc="$root/etc"
  local bin="$root/bin"
  local sess="$root/sess"
  local sudo_log="$root/sudo.log"
  local journal_file="$home/.config/lightxdm/session-journal"
  local delay_file="$home/.config/lightxdm/autostart-delay"
  local out="" rc=0 mode="" size="" bad_val="" tmp_left=""

  rm -rf -- "$root"
  mkdir -p "$bin" "$sess/usr/share/wayland-sessions" "$sess/usr/bin"

  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${SJ_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:/bin/bash\n' "${2:-testuser}" "${SJ_UID:-1000}" "${SJ_UID:-1000}" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SJ_SUDO_LOG:?}"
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
  cp "$STUB_BIN/"{homectl,stat,setpriv} "$bin/"

  cat >"$sess/usr/share/wayland-sessions/sway.desktop" <<'EOF'
[Desktop Entry]
Name=Sway
Exec=/usr/bin/fake-sway
TryExec=/usr/bin/fake-sway
DesktopNames=sway
EOF

  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  reset_sj_fixture() {
    rm -rf -- "$home" "$state" "$etc"
    mkdir -p "$home" "$state" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d"
    chmod 755 "$etc/lightxdm"
    printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
    printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
    chmod 644 "$etc/lightxdm/owner-uid"
    : >"$sudo_log"
  }

  run_sj() {
    env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" \
      USER="testuser" \
      SJ_UID="$caller_uid" \
      SJ_SUDO_LOG="$sudo_log" \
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
  reset_sj_fixture
  rc=0
  out="$(run_sj --session-journal on --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"Session journal: would create $journal_file"* ]]; then
    echo "dry-run on failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_sj --session-journal off --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"nothing to remove"* ]]; then
    echo "dry-run off absent failed: rc=$rc out=[$out]"
    return 1
  fi

  # 2. Standalone on: creates empty 0644 regular file atomically with no temp files or sudo;
  #    overwrites an existing read-only regular file atomically with empty 0644 file.
  reset_sj_fixture
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$journal_file" 2>/dev/null || true)"
  size="$(stat -c '%s' -- "$journal_file" 2>/dev/null || true)"
  tmp_left="$(find "$home/.config/lightxdm" -maxdepth 1 -name '.session-journal.*' 2>/dev/null || true)"
  if [[ $rc -ne 0 || -s "$sudo_log" || ! -f "$journal_file" || -L "$journal_file" ||
    "$mode" != "644" || "$size" != "0" || -n "$tmp_left" ]]; then
    echo "on live failed: rc=$rc mode=$mode size=$size tmp=[$tmp_left] out=[$out]"
    return 1
  fi

  printf 'stale-bytes\n' >"$journal_file"
  chmod 444 -- "$journal_file"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$journal_file" 2>/dev/null || true)"
  size="$(stat -c '%s' -- "$journal_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || -s "$sudo_log" || "$mode" != "644" || "$size" != "0" ]]; then
    echo "overwrite read-only failed: rc=$rc mode=$mode size=$size out=[$out]"
    return 1
  fi

  # 3. Standalone off: dry-run preserves file, live removes regular file, rerun is no-op,
  #    removes symlink (valid and dangling) without touching target, refuses directory/FIFO.
  rc=0
  out="$(run_sj --session-journal off --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$journal_file" || "$out" != *"Session journal: would remove $journal_file"* ]]; then
    echo "off dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$journal_file" || -L "$journal_file" ]]; then
    echo "off live regular failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || "$out" != *"already off"* ]]; then
    echo "off live absent failed: rc=$rc out=[$out]"
    return 1
  fi

  printf 'keep-me\n' >"$root/outside_target"
  ln -s "$root/outside_target" "$journal_file"
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -L "$journal_file" || -e "$journal_file" || "$(cat -- "$root/outside_target")" != "keep-me" ]]; then
    echo "off symlink failed: rc=$rc out=[$out]"
    return 1
  fi
  ln -s "$root/no-such-target" "$journal_file"
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -L "$journal_file" || -e "$journal_file" ]]; then
    echo "off dangling symlink failed: rc=$rc out=[$out]"
    return 1
  fi

  mkdir -p "$journal_file"
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -d "$journal_file" || "$out" != *"Refusing non-regular session journal file"* ]]; then
    echo "off dir refusal failed: rc=$rc out=[$out]"
    return 1
  fi
  rmdir "$journal_file"
  mkfifo "$journal_file"
  rc=0
  out="$(run_sj --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -p "$journal_file" || "$out" != *"Refusing non-regular session journal file"* ]]; then
    echo "off fifo refusal failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$journal_file"

  # 4. Symlinked/non-directory ~/.config and ~/.config/lightxdm, symlinked/dir target on write, and read-only parent refused.
  local sym_outside="$root/sym_outside"
  mkdir -p "$sym_outside/lightxdm"
  printf 'keep-outside\n' >"$sym_outside/lightxdm/session-journal"
  printf 'keep-outside\n' >"$sym_outside/session-journal"

  reset_sj_fixture
  ln -s "$sym_outside" "$home/.config"
  for bad_val in on off; do
    rc=0
    out="$(run_sj --session-journal "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory for session journal"* ||
      "$(cat -- "$sym_outside/lightxdm/session-journal")" != "keep-outside" ]]; then
      echo "symlinked .config ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rc=0
  out="$(run_sj --session-journal on --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory for session journal"* ]]; then
    echo "symlinked .config dry-run failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_sj_fixture
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  for bad_val in on off; do
    rc=0
    out="$(run_sj --session-journal "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory for session journal"* ||
      "$(cat -- "$sym_outside/session-journal")" != "keep-outside" ]]; then
      echo "symlinked .config/lightxdm ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  ln -sfn "$root/missing-dir" "$home/.config/lightxdm"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory for session journal"* ]]; then
    echo "dangling .config/lightxdm failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_sj_fixture
  printf 'file-cfg\n' >"$home/.config"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path for session journal"* || "$(cat -- "$home/.config")" != "file-cfg" ]]; then
    echo "non-dir .config failed: rc=$rc out=[$out]"
    return 1
  fi
  reset_sj_fixture
  mkdir -p "$home/.config"
  printf 'file-lxdm\n' >"$home/.config/lightxdm"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path for session journal"* || "$(cat -- "$home/.config/lightxdm")" != "file-lxdm" ]]; then
    echo "non-dir .config/lightxdm failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_sj_fixture
  mkdir -p "$home/.config/lightxdm"
  ln -s "$root/outside_target" "$journal_file"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -L "$journal_file" || "$(cat -- "$root/outside_target")" != "keep-me" ||
    "$out" != *"Refusing symlinked session journal file"* ]]; then
    echo "symlinked target write failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$journal_file"
  mkdir -p "$journal_file"
  rc=0
  out="$(run_sj --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -d "$journal_file" || "$out" != *"Refusing non-regular session journal file"* ]]; then
    echo "dir target write failed: rc=$rc out=[$out]"
    return 1
  fi
  rmdir "$journal_file"
  if [[ $EUID -ne 0 ]]; then
    chmod 555 -- "$home/.config/lightxdm"
    rc=0
    out="$(run_sj --session-journal on 2>&1)" || rc=$?
    chmod 755 -- "$home/.config/lightxdm"
    if [[ $rc -ne 1 || -e "$journal_file" || "$out" != *"Cannot write directory for session journal"* ]]; then
      echo "read-only parent write failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 5. Missing and invalid values refused without touching existing file.
  reset_sj_fixture
  run_sj --session-journal on >/dev/null 2>&1 || { echo "seed session-journal on failed"; return 1; }
  rc=0
  out="$(run_sj --session-journal 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"on or off"* || ! -f "$journal_file" ]]; then
    echo "missing arg failed: rc=$rc out=[$out]"
    return 1
  fi
  for bad_val in "" "--dry-run" "1" "0" "true" "false" "yes" "no" "ON" "OFF" "-x"; do
    rc=0
    out="$(run_sj --session-journal "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"on or off"* || -s "$sudo_log" || ! -f "$journal_file" ]]; then
      echo "bad value ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # 6. Standalone root execution is refused without touching HOME.
  if [[ $can_unshare -eq 1 ]]; then
    reset_sj_fixture
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --session-journal on 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -e "$journal_file" || "$out" != *"Do not run --session-journal standalone as root"* ]]; then
      echo "root standalone on failed: rc=$rc out=[$out]"
      return 1
    fi
    mkdir -p "$home/.config/lightxdm"
    : >"$journal_file"
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --session-journal off 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -f "$journal_file" || "$out" != *"Do not run --session-journal standalone as root"* ]]; then
      echo "root standalone off failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 7. Combined install and --install-session (dry-run, live on/off, paired with --autostart-delay, and pre-sudo refusal).
  reset_sj_fixture
  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --session-journal on --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$journal_file" || -e "$home/.bash_profile" ||
    "$out" != *"Desktop: i3"* || "$out" != *"Session journal: would create $journal_file"* ]]; then
    echo "combined dry-run failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi

  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --session-journal on 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$journal_file" 2>/dev/null || true)"
  size="$(stat -c '%s' -- "$journal_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || ! -f "$home/.bash_profile" || ! -f "$home/.xinitrc" ||
    ! -f "$journal_file" || -L "$journal_file" || "$mode" != "644" || "$size" != "0" ]]; then
    echo "combined live on failed: rc=$rc mode=$mode size=$size out=[$out]"
    return 1
  fi

  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --session-journal off 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -e "$journal_file" || -L "$journal_file" ]]; then
    echo "combined live off failed: rc=$rc out=[$out]"
    return 1
  fi

  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --autostart-delay 5 --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$delay_file" || "$(cat -- "$delay_file")" != "5" ||
    ! -f "$journal_file" || "$(stat -c '%a' -- "$journal_file")" != "644" ]]; then
    echo "combined autostart-delay + session-journal failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_sj_fixture
  rc=0
  out="$(run_sj --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --session-journal on --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$journal_file" || -e "$home/.wayland-session" ||
    "$out" != *"Session journal: would create $journal_file"* ]]; then
    echo "install-session dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_sj --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --session-journal on 2>&1)" || rc=$?
  mode="$(stat -c '%a' -- "$journal_file" 2>/dev/null || true)"
  size="$(stat -c '%s' -- "$journal_file" 2>/dev/null || true)"
  if [[ $rc -ne 0 || ! -f "$home/.wayland-session" || ! -f "$journal_file" || "$mode" != "644" || "$size" != "0" ]]; then
    echo "install-session live failed: rc=$rc mode=$mode size=$size out=[$out]"
    return 1
  fi

  # Pre-sudo refusal on combined install when ~/.config/lightxdm is a symlink.
  reset_sj_fixture
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  rc=0
  out="$(run_sj --de i3 --no-packages --no-keyring --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -s "$sudo_log" || -e "$home/.bash_profile" || "$out" != *"Refusing symlinked directory for session journal"* ]]; then
    echo "combined symlink refusal failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi

  # 8. --help and bash completion discover --session-journal and its on/off values dynamically.
  out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)"
  if [[ "$out" != *$'\n'"  --session-journal <on|off>"* ]]; then
    echo "--help missing --session-journal line"
    return 1
  fi
  local comp_opt="" comp_vals=""
  comp_opt="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --session-)
    COMP_CWORD=1
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  comp_vals="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --session-journal "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  if [[ "$comp_opt" != "--session-log --session-journal" || "$comp_vals" != "on off" ]]; then
    echo "bash completion mismatch: opt=[$comp_opt] vals=[$comp_vals]"
    return 1
  fi
)
if sj_cli_out="$(session_journal_cli_case 2>&1)"; then
  pass "install.sh --session-journal creates/removes empty 0644 marker atomically, refuses unsafe dirs/values/root, and combines with install and --install-session"
else
  fail "install.sh --session-journal (output=$sj_cli_out)"
fi
rm -rf "$TMP_DIR/session_journal_cli"

# --- install.sh --crash-window <seconds|default>: standalone, combined, status/JSON, safety, validation, and root checks ---
crash_window_cli_case() (
  local root="$TMP_DIR/crash_window_cli"
  local home="$root/home"
  local state="$root/state"
  local etc="$root/etc"
  local bin="$root/bin"
  local sess="$root/sess"
  local sudo_log="$root/sudo.log"
  local window_file="$home/.config/lightxdm/crash-window"
  local delay_file="$home/.config/lightxdm/autostart-delay"
  local journal_file="$home/.config/lightxdm/session-journal"
  local out="" rc=0 mode="" val="" bad_val="" tmp_left="" now_ts="" status_txt="" status_js=""
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"

  rm -rf -- "$root"
  mkdir -p "$bin" "$sess/usr/share/wayland-sessions" "$sess/usr/bin"

  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '%s\n' "${CW_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:%s::%s:/bin/bash\n' "${2:-testuser}" "${CW_UID:-1000}" "${CW_UID:-1000}" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${CW_SUDO_LOG:?}"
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
  list-unit-files) printf 'getty@tty1.service enabled\n' ;;
  is-active) exit 1 ;;
  *) exit 0 ;;
esac
EOF
  printf '#!/usr/bin/env bash\nexit 1\n' >"$bin/pacman"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$sess/usr/bin/fake-sway"
  chmod +x "$bin/"{id,getent,sudo,systemctl,pacman,startx,i3} "$sess/usr/bin/fake-sway"
  cp "$STUB_BIN/"{homectl,stat,setpriv} "$bin/"

  cat >"$sess/usr/share/wayland-sessions/sway.desktop" <<'EOF'
[Desktop Entry]
Name=Sway
Exec=/usr/bin/fake-sway
TryExec=/usr/bin/fake-sway
DesktopNames=sway
EOF

  reset_cw_fixture() {
    rm -rf -- "$home" "$state" "$etc"
    mkdir -p "$home" "$state" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d"
    chmod 755 "$etc/lightxdm"
    printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
    printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
    chmod 644 "$etc/lightxdm/owner-uid"
    : >"$sudo_log"
  }

  run_cw() {
    env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$home" \
      USER="testuser" \
      CW_UID="$caller_uid" \
      CW_SUDO_LOG="$sudo_log" \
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

  # 1. Standalone --dry-run changes nothing.
  reset_cw_fixture
  rc=0
  out="$(run_cw --crash-window 60 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"Crash window: would set 60 s in $window_file"* ]]; then
    echo "standalone dry-run 60 failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --crash-window default --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$home/.config" || "$out" != *"Crash window: default (30 s; $window_file not present; nothing to remove)"* ]]; then
    echo "standalone dry-run default absent failed: rc=$rc out=[$out]"
    return 1
  fi

  # 2. Standalone writes bounds (30, 60, 300) atomically with mode 0644, and default removes file or symlink.
  for val in 30 60 300; do
    rc=0
    out="$(run_cw --crash-window "$val" 2>&1)" || rc=$?
    mode="$(stat -c '%a' -- "$window_file" 2>/dev/null || true)"
    tmp_left="$(find "$home/.config/lightxdm" -maxdepth 1 -name '.crash-window.*' 2>/dev/null || true)"
    if [[ $rc -ne 0 || -s "$sudo_log" || ! -f "$window_file" || -L "$window_file" || "$mode" != "644" ||
      "$(cat -- "$window_file")" != "$val" || -n "$tmp_left" ]]; then
      echo "standalone write $val failed: rc=$rc mode=$mode tmp=$tmp_left out=[$out]"
      return 1
    fi
  done
  rc=0
  out="$(run_cw --crash-window default --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$window_file" || "$(cat -- "$window_file")" != "300" || "$out" != *"Crash window: would remove $window_file"* ]]; then
    echo "standalone dry-run default present failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --crash-window default 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$window_file" || -L "$window_file" ]]; then
    echo "standalone default remove failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --crash-window default 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || "$out" != *"already default"* ]]; then
    echo "standalone default idempotent failed: rc=$rc out=[$out]"
    return 1
  fi
  printf '60\n' >"$root/outside_target"
  ln -s "$root/outside_target" "$window_file"
  rc=0
  out="$(run_cw --crash-window default 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -L "$window_file" || "$(cat -- "$root/outside_target")" != "60" ]]; then
    echo "standalone default symlink remove failed: rc=$rc out=[$out]"
    return 1
  fi

  # 3. Symlinked or non-directory ~/.config / ~/.config/lightxdm and unsafe targets are refused.
  local sym_outside="$root/sym_outside"
  mkdir -p "$sym_outside/lightxdm"
  printf '90\n' >"$sym_outside/lightxdm/crash-window"
  printf '90\n' >"$sym_outside/crash-window"
  reset_cw_fixture
  ln -s "$sym_outside" "$home/.config"
  for val in 60 default; do
    rc=0
    out="$(run_cw --crash-window "$val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory"* || "$(cat -- "$sym_outside/lightxdm/crash-window")" != "90" ]]; then
      echo "symlinked ~/.config ($val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rm -f -- "$home/.config"
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  for val in 60 default; do
    rc=0
    out="$(run_cw --crash-window "$val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Refusing symlinked directory"* || "$(cat -- "$sym_outside/crash-window")" != "90" ]]; then
      echo "symlinked ~/.config/lightxdm ($val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rm -rf -- "$home/.config"
  : >"$home/.config"
  rc=0
  out="$(run_cw --crash-window 60 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path"* ]]; then
    echo "non-dir ~/.config failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$home/.config"
  mkdir -p "$home/.config"
  : >"$home/.config/lightxdm"
  rc=0
  out="$(run_cw --crash-window 60 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Refusing non-directory path"* ]]; then
    echo "non-dir ~/.config/lightxdm failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$home/.config/lightxdm"
  mkdir -p "$home/.config/lightxdm"
  printf 'keep-me\n' >"$root/outside_target"
  ln -s "$root/outside_target" "$window_file"
  rc=0
  out="$(run_cw --crash-window 60 2>&1)" || rc=$?
  if [[ $rc -ne 1 || ! -L "$window_file" || "$(cat -- "$root/outside_target")" != "keep-me" || "$out" != *"Refusing symlinked crash window file"* ]]; then
    echo "symlinked target write failed: rc=$rc out=[$out]"
    return 1
  fi
  rm -f -- "$window_file"
  mkdir -p "$window_file"
  for val in 60 default; do
    rc=0
    out="$(run_cw --crash-window "$val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -d "$window_file" || "$out" != *"Refusing non-regular crash window file"* ]]; then
      echo "dir target ($val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done
  rmdir "$window_file"
  if [[ $EUID -ne 0 ]]; then
    chmod 555 -- "$home/.config/lightxdm"
    rc=0
    out="$(run_cw --crash-window 60 2>&1)" || rc=$?
    chmod 755 -- "$home/.config/lightxdm"
    if [[ $rc -ne 1 || -e "$window_file" || "$out" != *"Cannot write directory for crash window"* ]]; then
      echo "read-only parent write failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 4. Missing and invalid values refused without touching existing file.
  reset_cw_fixture
  run_cw --crash-window 60 >/dev/null 2>&1 || { echo "seed crash-window 60 failed"; return 1; }
  rc=0
  out="$(run_cw --crash-window 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"30-300 or default"* || "$(cat -- "$window_file")" != "60" ]]; then
    echo "missing arg failed: rc=$rc out=[$out]"
    return 1
  fi
  for bad_val in "" "--dry-run" "-h" "0" "29" "301" "060" "60s" "-60" "off" "DEFAULT"; do
    rc=0
    out="$(run_cw --crash-window "$bad_val" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"30-300 or default"* || -s "$sudo_log" || "$(cat -- "$window_file")" != "60" ]]; then
      echo "bad value ($bad_val) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # 5. Standalone root execution is refused without touching HOME.
  if [[ $can_unshare -eq 1 ]]; then
    reset_cw_fixture
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --crash-window 60 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -e "$window_file" || "$out" != *"Do not run --crash-window standalone as root"* ]]; then
      echo "root standalone 60 failed: rc=$rc out=[$out]"
      return 1
    fi
    mkdir -p "$home/.config/lightxdm"
    printf '60\n' >"$window_file"
    rc=0
    out="$(env -u SUDO_USER -u SUDO_UID HOME="$home" PATH="$bin:/usr/bin:/bin" unshare -r bash "$REPO_ROOT/install.sh" --crash-window default 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -f "$window_file" || "$out" != *"Do not run --crash-window standalone as root"* ]]; then
      echo "root standalone default failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # 6. Combined install and --install-session (dry-run, live, default, paired, and pre-sudo symlink refusal).
  reset_cw_fixture
  rc=0
  out="$(run_cw --de i3 --no-packages --no-keyring --crash-window 60 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$window_file" || -e "$home/.bash_profile" ||
    "$out" != *"Desktop: i3"* || "$out" != *"Crash window: would set 60 s in $window_file"* ]]; then
    echo "combined dry-run failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --de i3 --no-packages --no-keyring --autostart-delay 5 --crash-window 60 --session-journal on 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$home/.bash_profile" || ! -f "$home/.xinitrc" ||
    ! -f "$delay_file" || "$(cat -- "$delay_file")" != "5" ||
    ! -f "$window_file" || "$(cat -- "$window_file")" != "60" || "$(stat -c '%a' -- "$window_file")" != "644" ||
    ! -f "$journal_file" ]]; then
    echo "combined live install failed: rc=$rc out=[$out]"
    return 1
  fi

  # 7. --status and --status --json report Crash window, Reproduce arg, recent_launch_attempts_30s, launch_attempt_window_seconds, and recent_launch_attempts.
  printf -v now_ts '%(%s)T' -1
  printf '%s\n%s\n%s\n' "$((now_ts - 45))" "$((now_ts - 40))" "$((now_ts - 15))" >"$state/lightxdm/startx-attempts"
  status_txt="$(run_cw --status 2>&1)" || { echo "status 60 text failed"; return 1; }
  status_js="$(run_cw --status --json 2>"$root/status.err")" || { echo "status 60 json failed"; return 1; }
  if [[ -s "$root/status.err" ||
    "$status_txt" != *$'\n'"Crash window: 60 s ($window_file)"$'\n'* ||
    "$status_txt" != *$'\n'"Recent TTY1 launch attempts (60s): 3"$'\n'* ||
    "$status_txt" != *$'\n'"Reproduce with: bash install.sh --de i3 --no-packages --no-keyring --autostart-delay 5 --crash-window 60 --session-journal on"$'\n'* ]] ||
    ! JSON_OUT="$status_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["recent_launch_attempts_30s"] == 1, d["tty1"]
assert d["tty1"]["launch_attempt_window_seconds"] == 60, d["tty1"]
assert d["tty1"]["recent_launch_attempts"] == 3, d["tty1"]
assert d["install_choices"]["reproduce_args"] == [
    "--de", "i3", "--no-packages", "--no-keyring",
    "--autostart-delay", "5", "--crash-window", "60", "--session-journal", "on",
], d["install_choices"]
PY
  then
    echo "status 60 mismatch: txt=[$status_txt] json=[$status_js]"
    return 1
  fi

  # After --crash-window default: text row disappears, count reverts to 30s, Reproduce drops --crash-window.
  run_cw --crash-window default >/dev/null 2>&1 || { echo "default after status failed"; return 1; }
  status_txt="$(run_cw --status 2>&1)" || { echo "status default text failed"; return 1; }
  status_js="$(run_cw --status --json 2>"$root/status.err")" || { echo "status default json failed"; return 1; }
  if [[ -s "$root/status.err" || "$status_txt" == *"Crash window:"* || "$status_txt" == *"--crash-window"* ||
    "$status_txt" != *$'\n'"Recent TTY1 launch attempts (30s): 1"$'\n'* ]] ||
    ! JSON_OUT="$status_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["recent_launch_attempts_30s"] == 1, d["tty1"]
assert d["tty1"]["launch_attempt_window_seconds"] == 30, d["tty1"]
assert d["tty1"]["recent_launch_attempts"] == 1, d["tty1"]
assert "--crash-window" not in d["install_choices"]["reproduce_args"], d["install_choices"]
PY
  then
    echo "status default mismatch: txt=[$status_txt] json=[$status_js]"
    return 1
  fi

  # Invalid crash-window shows ignored row and falls back to 30s without adding --crash-window to Reproduce.
  printf '29\n' >"$window_file"
  status_txt="$(run_cw --status 2>&1)" || { echo "status invalid text failed"; return 1; }
  status_js="$(run_cw --status --json 2>"$root/status.err")" || { echo "status invalid json failed"; return 1; }
  if [[ -s "$root/status.err" ||
    "$status_txt" != *$'\n'"Crash window: ignored ($window_file is not a regular file whose first line is 30 to 300 seconds; using 30s)"$'\n'* ||
    "$status_txt" != *$'\n'"Recent TTY1 launch attempts (30s): 1"$'\n'* ||
    "$status_txt" == *"--crash-window"* ]] ||
    ! JSON_OUT="$status_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["tty1"]["recent_launch_attempts_30s"] == 1, d["tty1"]
assert d["tty1"]["launch_attempt_window_seconds"] == 30, d["tty1"]
assert d["tty1"]["recent_launch_attempts"] == 1, d["tty1"]
assert "--crash-window" not in d["install_choices"]["reproduce_args"], d["install_choices"]
PY
  then
    echo "status invalid mismatch: txt=[$status_txt] json=[$status_js]"
    return 1
  fi

  reset_cw_fixture
  rc=0
  out="$(run_cw --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --crash-window 90 --dry-run 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$sudo_log" || -e "$window_file" || -e "$home/.wayland-session" ||
    "$out" != *"Crash window: would set 90 s in $window_file"* ]]; then
    echo "install-session dry-run failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(run_cw --install-session "$sess/usr/share/wayland-sessions/sway.desktop" --no-keyring --crash-window 90 2>&1)" || rc=$?
  if [[ $rc -ne 0 || ! -f "$home/.wayland-session" || ! -f "$window_file" || "$(cat -- "$window_file")" != "90" ||
    "$(stat -c '%a' -- "$window_file")" != "644" ]]; then
    echo "install-session live failed: rc=$rc out=[$out]"
    return 1
  fi

  reset_cw_fixture
  mkdir -p "$home/.config"
  ln -s "$sym_outside" "$home/.config/lightxdm"
  rc=0
  out="$(run_cw --de i3 --no-packages --no-keyring --crash-window 60 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -s "$sudo_log" || -e "$home/.bash_profile" || "$out" != *"Refusing symlinked directory for crash window"* ]]; then
    echo "combined symlink refusal failed: rc=$rc sudo=$(<"$sudo_log") out=[$out]"
    return 1
  fi

  # 8. --help and bash completion discover --crash-window and complete default only.
  out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)"
  if [[ "$out" != *$'\n'"  --crash-window <seconds|default>"* ]]; then
    echo "--help missing --crash-window line"
    return 1
  fi
  local comp_opt="" comp_vals=""
  comp_opt="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --crash-)
    COMP_CWORD=1
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  comp_vals="$(
    export HOME="$home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --crash-window "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )"
  if [[ "$comp_opt" != "--crash-window" || "$comp_vals" != "default" ]]; then
    echo "bash completion mismatch: opt=[$comp_opt] vals=[$comp_vals]"
    return 1
  fi
)
if cw_cli_out="$(crash_window_cli_case 2>&1)"; then
  pass "install.sh --crash-window writes/removes 0644 file atomically, refuses unsafe dirs/values/root, combines with install/--install-session, and updates --status"
else
  fail "install.sh --crash-window (output=$cw_cli_out)"
fi
rm -rf "$TMP_DIR/crash_window_cli"

# --- Table-driven exclusive-mode allowlist verdicts (all 22 modes x all 37 parse_install_args options) ---
exclusive_mode_verdicts_case() (
  local root="$TMP_DIR/exclusive_mode_verdicts"
  local fixture="$REPO_ROOT/tests/cases/cli-exclusive-mode-verdicts.tsv"
  local home="$root/home"
  local bin="$root/bin"
  local etc="$root/etc"
  local state="$root/state"
  local sess="$root/sess"
  local pacdb="$root/pacman_db"
  local kmod=""
  local sudo_log="$root/sudo.log"
  local cmd_log="$root/cmd.log"
  local runner="$root/runner.sh"
  local caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local stub="" cmd="" runner_out="" runner_rc=0

  if [[ ! -f "$fixture" ]]; then
    echo "missing verdict fixture: $fixture"
    return 1
  fi

  kmod="$root/kernel_modules/$(uname -r)"
  rm -rf -- "$root"
  mkdir -p "$home" "$bin" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" \
    "$state" "$sess/usr/lib/security" "$sess/usr/bin" "$pacdb/sync" "$kmod" "$root/pam-vendor" "$root/systemd-unit-path"
  : >"$pacdb/sync/core.db"
  : >"$root/empty-cmdline"
  : >"$etc/locale.conf"
  printf 'uk\tgb\tpc105\t-\tterminate:ctrl_alt_bksp\n' >"$root/kbd-model-map"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
  printf '%s\n' "$caller_uid" >"$etc/lightxdm/owner-uid"
  chmod 755 "$etc/lightxdm"
  chmod 644 "$etc/lightxdm/owner-uid"
  touch "$sess/usr/lib/security/pam_kwallet5.so" "$sess/usr/lib/security/pam_gnome_keyring.so"

  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$EXCL_MAT_SUDO_LOG"
exit 99
EOF
  cat >"$bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >>"$EXCL_MAT_CMD_LOG"
exit 99
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == is-enabled && "${2:-}" == getty@tty1.service ]]; then
  echo enabled
  exit 0
fi
printf 'systemctl %s\n' "$*" >>"$EXCL_MAT_CMD_LOG"
exit 1
EOF
  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) echo "testuser" ;;
  -gn) echo "users" ;;
  -nG) echo "users wheel" ;;
  *) echo "${EXCL_MAT_UID:-1000}" ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
printf 'testuser:x:%s:1000::%s:/bin/bash\n' "${EXCL_MAT_UID:-1000}" "$HOME"
EOF
  cat >"$bin/stat" <<'EOF'
#!/usr/bin/env bash
if [[ $# -eq 4 && "$1 $2 $3" == "-c %u %a --" && ( "$4" == "${MACHINE_OWNER_FILE:-}" || "$4" == "${MACHINE_OWNER_FILE%/*}" ) ]]; then
  printf '0 '
  command -p stat -c %a -- "$4"
else
  command -p stat "$@"
fi
EOF
  for stub in busctl loginctl gpgconf gpg-connect-agent pkcheck homectl; do
    printf '#!/usr/bin/env bash\nexit 1\n' >"$bin/$stub"
  done
  for cmd in startx startxfce4 startlxqt startlxde mate-session cinnamon-session i3 dwm; do
    printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/$cmd"
  done
  chmod +x "$bin"/*

  cat >"$runner" <<'RUNNER'
set -euo pipefail
source "$REPO_ROOT/install.sh"
printf -v cmd_install 'bash %q' "$REPO_ROOT/install.sh"

# 1) Verify every non-help option currently in parse_install_args is covered by the fixture.
mapfile -t parsed_opts < <(
  LC_ALL=C awk '
    function flush_arm(    i, val, val_out) {
      val = takes_arg ? (first_val != "" ? first_val : "placeholder") : ""
      for (i = 1; i <= n_arm_opts; i++) {
        if (arm_opts[i] == "-h" || arm_opts[i] == "--help") continue
        if (arm_opts[i] == "--set-owner") val_out = "testuser"
        else if (arm_opts[i] == "--de") val_out = "i3"
        else val_out = val
        print arm_opts[i] (val_out != "" ? " " val_out : "")
      }
      n_arm_opts = 0
      takes_arg = 0
      first_val = ""
    }
    /^parse_install_args\(\)/ { in_fn = 1; next }
    in_fn && /^\}/ { flush_arm(); exit }
    !in_fn { next }
    in_heredoc {
      line = $0
      if (heredoc_tab) sub(/^\t+/, "", line)
      if (line == heredoc_end) in_heredoc = 0
      next
    }
    /<<-?[\047"]?[A-Za-z_][A-Za-z0-9_]*[\047"]?[[:space:]]*$/ {
      s = $0
      heredoc_tab = (s ~ /<<-/)
      sub(/^.*<<-?/, "", s)
      gsub(/[\047"[:space:]]/, "", s)
      heredoc_end = s
      in_heredoc = 1
      next
    }
    /^[[:space:]]*case[[:space:]]/ { case_depth++; next }
    /^[[:space:]]*esac([[:space:]]|$)/ {
      if (case_depth == 1) flush_arm()
      case_depth--
      next
    }
    case_depth == 1 && /^[[:space:]]*\(?-.*\)/ {
      flush_arm()
      s = $0
      sub(/^[[:space:]]*\(?/, "", s)
      sub(/\).*$/, "", s)
      n = split(s, parts, /\|/)
      all_opts = (n > 0)
      for (i = 1; i <= n; i++) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[i])
        if (parts[i] !~ /^-[A-Za-z0-9-]+$/) all_opts = 0
      }
      if (all_opts) {
        for (i = 1; i <= n; i++) arm_opts[++n_arm_opts] = parts[i]
        if ($0 ~ /shift[[:space:]]+2/) takes_arg = 1
        if ($0 ~ /;;[[:space:]]*(#.*)?$/) flush_arm()
      }
      next
    }
    case_depth == 1 && n_arm_opts > 0 {
      if ($0 ~ /shift[[:space:]]+2/) takes_arg = 1
      if ($0 ~ /;;[[:space:]]*(#.*)?$/) flush_arm()
      next
    }
    case_depth == 2 && n_arm_opts > 0 && first_val == "" && /\)/ {
      s = $0
      sub(/^[[:space:]]*\(?/, "", s)
      sub(/\).*$/, "", s)
      n = split(s, parts, /\|/)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[1])
      if (parts[1] ~ /^[A-Za-z0-9_.-]+$/) first_val = parts[1]
    }
  ' "$REPO_ROOT/install.sh"
)

# 1b) Derive guarded modes from every only_options_seen call in install.sh (skipping its definition).
declare -A parsed_opt_by_flag=()
for parsed_opt in "${parsed_opts[@]}"; do
  opt_flag="${parsed_opt%% *}"
  if [[ -z "${parsed_opt_by_flag[$opt_flag]+x}" ]]; then
    parsed_opt_by_flag["$opt_flag"]="$parsed_opt"
  fi
done
mapfile -t guarded_mode_flags < <(
  LC_ALL=C awk '
    in_heredoc {
      line = $0
      if (heredoc_tab) sub(/^\t+/, "", line)
      if (line == heredoc_end) in_heredoc = 0
      next
    }
    /^[[:space:]]*#/ { next }
    /(^|[^<])<<-?[\047"]?[A-Za-z_][A-Za-z0-9_]*[\047"]?[[:space:]]*$/ {
      s = $0
      heredoc_tab = (s ~ /<<-/)
      sub(/^.*<<-?/, "", s)
      gsub(/[\047"[:space:]]/, "", s)
      heredoc_end = s
      in_heredoc = 1
      next
    }
    /^[[:space:]]*(function[[:space:]]+)?only_options_seen[[:space:]]*\(\)/ { next }
    {
      if (match($0, /(^|[[:space:]!&|;(])only_options_seen[[:space:]]+--[A-Za-z0-9-]+([[:space:]|&;)]|$)/)) {
        s = substr($0, RSTART, RLENGTH)
        sub(/^.*only_options_seen[[:space:]]+/, "", s)
        sub(/[[:space:]|&;)]$/, "", s)
        if (!seen[s]++) print s
      }
    }
  ' "$REPO_ROOT/install.sh"
)
declare -a guarded_modes=()
for mode_flag in "${guarded_mode_flags[@]}"; do
  if [[ -z "${parsed_opt_by_flag[$mode_flag]+x}" ]]; then
    printf 'UNKNOWN_GUARDED_MODE: %s\n' "$mode_flag"
    exit 1
  fi
  guarded_modes+=("${parsed_opt_by_flag[$mode_flag]}")
done
if (( ${#guarded_modes[@]} == 0 )); then
  echo "EMPTY_GUARDED_MODES"
  exit 1
fi

# 2) Direct unit checks on record_seen_opt / only_options_seen and repeated allowed flags.
seen_opts=()
if ! only_options_seen --status --json; then
  echo "only_options_seen failed on empty seen_opts"
  exit 1
fi
record_seen_opt --update
record_seen_opt --update
record_seen_opt --dry-run
record_seen_opt --dry-run
if [[ ${#seen_opts[@]} -ne 2 ]]; then
  echo "record_seen_opt did not deduplicate: count=${#seen_opts[@]} (${seen_opts[*]})"
  exit 1
fi
if ! only_options_seen --update --dry-run --non-interactive; then
  echo "only_options_seen rejected allowed subset: ${seen_opts[*]}"
  exit 1
fi
record_seen_opt --synthetic-unlisted-opt
if only_options_seen --update --dry-run --non-interactive; then
  echo "only_options_seen accepted unlisted option: ${seen_opts[*]}"
  exit 1
fi
if only_options_seen --status --json; then
  echo "only_options_seen accepted unrelated options for --status: ${seen_opts[*]}"
  exit 1
fi
err_file="$FIXTURE_TMP/err"
set +e
( main --update --update --dry-run --dry-run --non-interactive --non-interactive ) </dev/null >/dev/null 2>"$err_file"
rep_rc=$?
set -e
rep_err=""
IFS= read -r rep_err <"$err_file" || true
if [[ $rep_rc -ne 1 || "$rep_err" != *"No saved install choices"* ]]; then
  echo "repeated allowed --update flags failed: rc=$rep_rc err=[$rep_err]"
  exit 1
fi

run_verdict_row() {
  local mode_str="$1" opt_str="$2" l=""
  local -a m_argv=() o_argv=() home_entries=() state_entries=()
  read -r -a m_argv <<<"$mode_str"
  read -r -a o_argv <<<"$opt_str"
  : >"$EXCL_MAT_SUDO_LOG"
  set +e
  ( main "${m_argv[@]}" "${o_argv[@]}" ) </dev/null >/dev/null 2>"$err_file"
  got_rc=$?
  set -e
  got_sudo=0
  [[ ! -s "$EXCL_MAT_SUDO_LOG" ]] || got_sudo=1
  got_msg=""
  while IFS= read -r l; do
    [[ "$l" == "Usage: "* ]] && continue
    if [[ -z "$got_msg" ]]; then
      got_msg="$l"
      [[ "$l" == "=> --no-polkit-rule is no longer needed:"* ]] || break
    else
      got_msg="$l"
      break
    fi
  done <"$err_file"
  got_msg="${got_msg//"$cmd_install"/<CMD_INSTALL>}"
  got_msg="${got_msg//"$LOGIN_FILE"/<LOGIN_FILE>}"
  got_msg="${got_msg//"$HOME"/<HOME>}"
  got_msg="${got_msg//"$FIXTURE_TMP"/<TMP>}"
  got_msg="${got_msg//"$REPO_ROOT"/<REPO_ROOT>}"
  got_msg="${got_msg//"UID ${EXCL_MAT_UID}"/UID <UID>}"

  shopt -s dotglob nullglob
  home_entries=("$HOME"/*)
  state_entries=("$XDG_STATE_HOME"/*)
  shopt -u dotglob nullglob
  (( ${#home_entries[@]} == 0 )) || rm -rf -- "${home_entries[@]}"
  (( ${#state_entries[@]} == 0 )) || rm -rf -- "${state_entries[@]}"
}

got_rc=0
got_sudo=0
got_msg=""

if [[ "${LIGHTXDM_REGEN_VERDICTS:-0}" == "1" ]]; then
  if [[ $EUID -eq 0 ]]; then
    echo "Refusing LIGHTXDM_REGEN_VERDICTS=1 as root (verdicts must be generated as a non-root user)"
    exit 1
  fi
  header_line=""
  IFS= read -r header_line <"$EXCL_MAT_FIXTURE" || true
  if [[ "$header_line" != \#* ]]; then
    echo "missing header line in verdict fixture: $EXCL_MAT_FIXTURE"
    exit 1
  fi
  declare -a regen_modes=()
  declare -A seen_regen_modes=()
  declare -A seen_regen_mode_flags=()
  while IFS=$'\t' read -r mode_str _ || [[ -n "$mode_str" ]]; do
    [[ -z "$mode_str" || "$mode_str" == \#* ]] && continue
    if [[ -z "${seen_regen_modes[$mode_str]+x}" ]]; then
      seen_regen_modes["$mode_str"]=1
      seen_regen_mode_flags["${mode_str%% *}"]=1
      regen_modes+=("$mode_str")
    fi
  done <"$EXCL_MAT_FIXTURE"
  for guarded_mode in "${guarded_modes[@]}"; do
    guarded_flag="${guarded_mode%% *}"
    if [[ -z "${seen_regen_mode_flags[$guarded_flag]+x}" ]]; then
      seen_regen_mode_flags["$guarded_flag"]=1
      regen_modes+=("$guarded_mode")
    fi
  done
  if (( ${#regen_modes[@]} == 0 || ${#parsed_opts[@]} == 0 )); then
    printf 'EMPTY_REGEN_INPUT: modes=%d opts=%d\n' "${#regen_modes[@]}" "${#parsed_opts[@]}"
    exit 1
  fi
  tmp_fixture="$FIXTURE_TMP/verdicts.tsv.tmp"
  printf '%s\n' "$header_line" >"$tmp_fixture"
  written=0
  for mode_str in "${regen_modes[@]}"; do
    for opt_str in "${parsed_opts[@]}"; do
      run_verdict_row "$mode_str" "$opt_str"
      printf '%s\t%s\t%s\t%s\t%s\n' "$mode_str" "$opt_str" "$got_rc" "$got_sudo" "$got_msg" >>"$tmp_fixture"
      written=$((written + 1))
    done
  done
  if (( written < 700 )); then
    printf 'TOO_FEW_ROWS: written=%d\n' "$written"
    exit 1
  fi
  cat -- "$tmp_fixture" >"$EXCL_MAT_FIXTURE"
  printf 'REGENERATED=%d\n' "$written"
  exit 0
fi

# 3) Walk every saved (mode x option) verdict row and compare rc, sudo, and first refusal line.
declare -A seen_fixture_opts=()
declare -A seen_fixture_modes=()
checked=0
mismatches=0
while IFS=$'\t' read -r mode_str opt_str exp_rc exp_sudo exp_msg; do
  [[ -z "$mode_str" || "$mode_str" == \#* ]] && continue
  seen_fixture_opts["$opt_str"]=1
  seen_fixture_modes["${mode_str%% *}"]=1
  run_verdict_row "$mode_str" "$opt_str"

  row_ok=1
  if [[ "$got_rc" != "$exp_rc" || "$got_sudo" != "$exp_sudo" || "$got_msg" != "$exp_msg" ]]; then
    row_ok=0
    # When the test suite itself runs as root, accepted non-dry-run combos hit $EUID == 0 guards
    # after passing their allowlist; refused combos must still match byte-for-byte.
    if [[ $EUID -eq 0 && "$got_sudo" -eq 0 &&
      "$exp_msg" != *"cannot be combined"* && "$exp_msg" != *"takes only"* &&
      "$exp_msg" != *"reuses the saved choices"* && "$exp_msg" != *"requires "* &&
      "$got_msg" != *"cannot be combined"* && "$got_msg" != *"takes only"* &&
      "$got_msg" != *"reuses the saved choices"* ]]; then
      row_ok=1
    fi
  fi
  if [[ $row_ok -ne 1 ]]; then
    mismatches=$((mismatches + 1))
    if (( mismatches <= 10 )); then
      printf 'MISMATCH [%s | %s]: expected (rc=%s sudo=%s msg=%s), got (rc=%s sudo=%s msg=%s)\n' \
        "$mode_str" "$opt_str" "$exp_rc" "$exp_sudo" "$exp_msg" "$got_rc" "$got_sudo" "$got_msg"
    fi
  fi
  checked=$((checked + 1))
done <"$EXCL_MAT_FIXTURE"

for parsed_opt in "${parsed_opts[@]}"; do
  if [[ -z "${seen_fixture_opts[$parsed_opt]+x}" ]]; then
    printf 'MISSING_FIXTURE_OPT: %s\n' "$parsed_opt"
    mismatches=$((mismatches + 1))
  fi
done

for guarded_mode in "${guarded_modes[@]}"; do
  guarded_flag="${guarded_mode%% *}"
  if [[ -z "${seen_fixture_modes[$guarded_flag]+x}" ]]; then
    printf 'MISSING_FIXTURE_MODE: %s\n' "$guarded_mode"
    mismatches=$((mismatches + 1))
  fi
done

if (( checked < 700 )); then
  printf 'TOO_FEW_ROWS: checked=%d\n' "$checked"
  mismatches=$((mismatches + 1))
fi

if (( mismatches > 0 )); then
  printf 'TOTAL_MISMATCHES=%d CHECKED=%d\n' "$mismatches" "$checked"
  exit 1
fi
printf 'VERIFIED=%d\n' "$checked"
RUNNER

  set +e
  runner_out="$(
    env -i \
      HOME="$home" \
      USER="testuser" \
      PATH="$bin:/usr/bin:/bin" \
      EXCL_MAT_UID="$caller_uid" \
      EXCL_MAT_SUDO_LOG="$sudo_log" \
      EXCL_MAT_CMD_LOG="$cmd_log" \
      EXCL_MAT_FIXTURE="$fixture" \
      XDG_STATE_HOME="$state" \
      SESSION_ROOT="$sess" \
      PAM_VENDOR_DIR="$root/pam-vendor" \
      MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
      LOGIN_FILE="$etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
      SYSTEMD_UNIT_DIRS="$root/systemd-unit-path" \
      AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
      OVERRIDE_DIR="$etc/getty@tty1.service.d" \
      POLKIT_RULE="$root/49-nopasswd.rules" \
      PACMAN_DB_DIR="$pacdb" \
      PACMAN_LOG_FILE="$root/nonexistent-pacman.log" \
      KBD_MODEL_MAP="$root/kbd-model-map" \
      VCONSOLE_CONF=/nonexistent \
      X11_KEYBOARD_CONF=/nonexistent \
      KXKB_CONF=/nonexistent \
      GSETTINGS_BIN=/nonexistent \
      LIGHT_LOCKER_BIN=/nonexistent \
      XFCE_KEYBOARD_CONF=/nonexistent \
      LXQT_KEYBOARD_CONF=/nonexistent \
      SWAY_CONF=/nonexistent \
      HYPRLAND_CONF=/nonexistent \
      LOCALE_CONF="$etc/locale.conf" \
      NVIDIA_DRM_MODESET=/nonexistent \
      SDDM_CONF_DIRS=/nonexistent \
      SDDM_CONF=/nonexistent \
      LIGHTDM_CONF_DIRS=/nonexistent \
      LIGHTDM_CONF=/nonexistent \
      GDM_CUSTOM_CONF=/nonexistent \
      LXDM_CONF=/nonexistent \
      KERNEL_MODULES_DIR="$root/kernel_modules" \
      SYSTEMD_RUN_DIR="$root/run/systemd" \
      PINENTRY_GNOME_BIN=/nonexistent \
      PINENTRY_QT_BIN=/nonexistent \
      PKCHECK_BIN=/nonexistent \
      KERNEL_CMDLINE_FILE="$root/empty-cmdline" \
      FIXTURE_TMP="$root" \
      REPO_ROOT="$REPO_ROOT" \
      LIGHTXDM_REGEN_VERDICTS="${LIGHTXDM_REGEN_VERDICTS:-0}" \
      bash "$runner" 2>&1
  )"
  runner_rc=$?
  set -e
  if [[ "${LIGHTXDM_REGEN_VERDICTS:-0}" == "1" ]]; then
    if [[ $runner_rc -ne 0 || "$runner_out" != "REGENERATED="* ]]; then
      printf '%s\n' "$runner_out"
      return 1
    fi
  elif [[ $runner_rc -ne 0 || "$runner_out" != "VERIFIED="* ]]; then
    printf '%s\n' "$runner_out"
    return 1
  fi
  printf '%s\n' "$runner_out"
)
if excl_verdict_out="$(exclusive_mode_verdicts_case 2>&1)"; then
  if [[ "${LIGHTXDM_REGEN_VERDICTS:-0}" == "1" ]]; then
    pass "install.sh exclusive-mode allowlists regenerated ${excl_verdict_out#REGENERATED=} mode x option verdict rows"
  else
    pass "install.sh exclusive-mode allowlists match all ${excl_verdict_out#VERIFIED=} pre-change mode x option verdicts and refuse unlisted options"
  fi
else
  fail "install.sh exclusive-mode allowlists (output=$excl_verdict_out)"
fi
rm -rf "$TMP_DIR/exclusive_mode_verdicts"

# --- Write-error exit status for mode_cmd and JSON diagnostic modes (--status, --list-sessions, --check-keyring, --verify-session, --init-template) ---
mode_cmd_write_error_case() (
  local root="$TMP_DIR/mode_cmd_write_errors"
  local home="$root/home"
  local init_home="$root/init_home"
  local init_ok_home="$root/init_ok_home"
  local bin="$root/bin"
  local sess="$root/sess"
  local EMPTY_CMDLINE="$root/empty-cmdline"
  local tool="" tool_path="" mode_flags="" rc=0 ok_rc=0 init_ok_err="" tmpl="" ok_tmpl="" tmpl_exists=0
  local -a args=() stdout_modes=()

  rm -rf -- "$root"
  mkdir -p "$home" "$init_home" "$init_ok_home" "$bin" \
    "$sess/usr/share/xsessions" "$sess/usr/share/wayland-sessions"
  : >"$EMPTY_CMDLINE"
  printf '[Desktop Entry]\nName=Dummy\nExec=bash\n' >"$sess/usr/share/xsessions/dummy.desktop"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$root/login"

  cat >"$bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) printf 'testuser\n' ;;
  -nG) printf 'testuser wheel\n' ;;
  *) printf '1000\n' ;;
esac
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == passwd && "${2:-}" == testuser ]] || exit 2
printf 'testuser:x:1000:1000::%s:/bin/bash\n' "$HOME"
EOF
  for tool in bash env dirname tr readlink cat date rm mkdir grep cut mktemp chmod cp mv sha256sum awk stat sed head tail sort find wc basename; do
    if tool_path="$(PATH="/usr/bin:/bin" command -v "$tool" 2>/dev/null)"; then
      ln -sf -- "$tool_path" "$bin/$tool"
    fi
  done
  if [[ -L "$bin/id" || -L "$bin/getent" ]]; then
    echo "write-error fixture linked a host account tool"
    return 1
  fi
  rm -f -- "$bin/uwsm"
  cat >"$bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf 'b false\n'
EOF
  chmod +x "$bin/"{id,getent,busctl}

  # 1) --status --json, --list-sessions [--json], --check-keyring gnome --json and --verify-session --json
  # exit non-zero when stdout fails (/dev/full).
  stdout_modes=("--status --json" "--list-sessions" "--list-sessions --json")
  if [[ $EUID -ne 0 ]]; then
    stdout_modes+=("--check-keyring gnome --json" "--verify-session --json")
  fi
  for mode_flags in "${stdout_modes[@]}"; do
    read -r -a args <<<"$mode_flags"
    ok_rc=0
    env -i \
      HOME="$home" \
      USER="testuser" \
      PATH="$bin" \
      KERNEL_CMDLINE_FILE="$EMPTY_CMDLINE" \
      SESSION_ROOT="$sess" \
      LOGIN_FILE="$root/login" \
      GNOME_SESSION_TYPE_DEST="$root/missing-gnome.conf" \
      PAM_KEYRING_STATE="$root/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$root/missing-pam-login-base" \
      DM_STATE_FILE="$root/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$root/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" "${args[@]}" </dev/null >"$root/ok.out" 2>/dev/null || ok_rc=$?
    if [[ $ok_rc -ne 0 || ! -s "$root/ok.out" ]]; then
      printf 'control failed for %s: rc=%d\n' "$mode_flags" "$ok_rc"
      return 1
    fi
    if [[ "$mode_flags" == "--status --json" ]]; then
      if ! grep -Fq '"login_shell": "/bin/bash"' "$root/ok.out" ||
        ! grep -Fq '"autostart_skipped_this_boot": false' "$root/ok.out"; then
        echo "status control did not report the fixture login shell and boot settings"
        return 1
      fi
    fi
    rc=0
    env -i \
      HOME="$home" \
      USER="testuser" \
      PATH="$bin" \
      KERNEL_CMDLINE_FILE="$EMPTY_CMDLINE" \
      SESSION_ROOT="$sess" \
      LOGIN_FILE="$root/login" \
      GNOME_SESSION_TYPE_DEST="$root/missing-gnome.conf" \
      PAM_KEYRING_STATE="$root/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$root/missing-pam-login-base" \
      DM_STATE_FILE="$root/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$root/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" "${args[@]}" </dev/null >/dev/full 2>/dev/null || rc=$?
    if [[ $rc -eq 0 ]]; then
      printf '%s exited 0 with stdout on /dev/full\n' "$mode_flags"
      return 1
    fi
  done

  # 2) --init-template --de <custom id> --wayland --uwsm logs a missing-uwsm warning before writing
  # the template; with stderr on /dev/full it must exit non-zero and leave no template file.
  if [[ $EUID -ne 0 ]]; then
    ok_tmpl="$init_ok_home/.config/lightxdm/.wayland-session-customwl"
    ok_rc=0
    env -i \
      HOME="$init_ok_home" \
      USER="testuser" \
      PATH="$bin" \
      bash "$REPO_ROOT/install.sh" --init-template --de customwl --wayland --uwsm </dev/null >/dev/null 2>"$root/init_ok.err" || ok_rc=$?
    init_ok_err="$(cat -- "$root/init_ok.err" 2>/dev/null || true)"
    tmpl_exists=0
    [[ ! -f "$ok_tmpl" ]] || tmpl_exists=1
    if [[ $ok_rc -ne 0 || $tmpl_exists -ne 1 || "$init_ok_err" != *"Warning: uwsm is not on PATH"* ]]; then
      printf 'init-template control failed: rc=%d exists=%d err=[%s]\n' "$ok_rc" "$tmpl_exists" "$init_ok_err"
      return 1
    fi

    tmpl="$init_home/.config/lightxdm/.wayland-session-customwl"
    rc=0
    env -i \
      HOME="$init_home" \
      USER="testuser" \
      PATH="$bin" \
      bash "$REPO_ROOT/install.sh" --init-template --de customwl --wayland --uwsm </dev/null >/dev/null 2>/dev/full || rc=$?
    tmpl_exists=0
    if [[ -e "$tmpl" || -L "$tmpl" ]]; then
      tmpl_exists=1
    fi
    if [[ $rc -eq 0 || $tmpl_exists -ne 0 ]]; then
      printf 'init-template /dev/full failed: rc=%d exists=%d\n' "$rc" "$tmpl_exists"
      return 1
    fi
  fi
)
if [[ ! -w /dev/full ]]; then
  skip "install.sh mode_cmd write-error exit status (/dev/full unavailable)"
elif mode_cmd_err_out="$(mode_cmd_write_error_case 2>&1)"; then
  pass "install.sh --status --json, --list-sessions [--json], --check-keyring --json, --verify-session --json, and --init-template exit non-zero on write errors without partial template writes"
else
  fail "install.sh mode_cmd write-error exit status (output=$mode_cmd_err_out)"
fi
rm -rf "$TMP_DIR/mode_cmd_write_errors"
