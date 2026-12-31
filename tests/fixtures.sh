#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Shared harness counters, argument handling, command stubs and temporary paths.
# shellcheck shell=bash source-path=SCRIPTDIR/..
# shellcheck disable=SC2030,SC2031,SC2034,SC2154,SC2317,SC2329

# Group-writable fixtures fail the login path permission checks.
umask 022
strict_mode=0

print_harness_help() {
  cat <<EOF
Usage: bash $0 [-h|--help] [--strict]

Run the behavior test suite for lightXDM scripts.

Options:
  -h, --help  Show this help message and exit
  --strict    Exit 1 if any test check is skipped (also enabled by LIGHTXDM_STRICT_TESTS=1)
EOF
}

parse_harness_args() {
  local usage="Usage: bash $0 [-h|--help] [--strict]"
  local show_help=0

  if [[ "${LIGHTXDM_STRICT_TESTS:-0}" == "1" ]]; then
    strict_mode=1
  fi

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h | --help)
        show_help=1
        shift
        ;;
      --strict)
        strict_mode=1
        shift
        ;;
      *)
        echo "$usage" >&2
        exit 1
        ;;
    esac
  done

  if [[ $show_help -eq 1 ]]; then
    print_harness_help
    exit 0
  fi
}

passes=0
skips=0
failures=0
harness_finished=0

pass() {
  echo "PASS: $1"
  passes=$((passes + 1))
}

skip() {
  echo "SKIP: $1"
  skips=$((skips + 1))
}

fail() {
  echo "FAIL: $1"
  failures=$((failures + 1))
}

finish_harness() {
  echo "SUMMARY: PASS=$passes SKIP=$skips FAIL=$failures"
  harness_finished=1
  if [[ $failures -gt 0 || ( $strict_mode -eq 1 && $skips -gt 0 ) ]]; then
    exit 1
  fi
  exit 0
}

# EXIT trap: an exit 0 in a case file or a product function would otherwise skip the remaining cases and end green.
end_harness() {
  local rc=$?
  if [[ $harness_finished -eq 0 ]]; then
    echo "The test run ended before its summary (exit status $rc)" >&2
    [[ $rc -ne 0 ]] || rc=1
  fi
  rm -rf "$TMP_DIR"
  exit "$rc"
}

parse_harness_args "$@"
set --

REPO_ROOT="$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || exit 1
# The command each script prints to run another one from this checkout: bash and its escaped path.
LC_ALL=C.UTF-8 printf -v CMD_INSTALL 'bash %q' "$REPO_ROOT/install.sh"
LC_ALL=C.UTF-8 printf -v CMD_UNINSTALL 'bash %q' "$REPO_ROOT/uninstall.sh"
LC_ALL=C.UTF-8 printf -v CMD_AUTOLOGIN 'bash %q' "$REPO_ROOT/enable-autologin.sh"

TMP_DIR="$(mktemp -d)"
# Resolved: install.sh resolves display-manager.service link targets before comparing them with fixture unit
# directories built from TMP_DIR, and refuses state paths with a symlinked component. set -e stops here, before the
# trap, should cd fail.
TMP_DIR="$(CDPATH='' cd -P -- "$TMP_DIR" && pwd)"
trap end_harness EXIT

# LIGHTXDM_TRUSTED_ROOT is set only by the home-symlink cases that need it.
unset SUDO_USER SUDO_UID TARGET_HOME LIGHTXDM_STRICT_TESTS LIGHTXDM_TRUSTED_ROOT XDG_STATE_HOME XDG_DATA_HOME ZDOTDIR XDG_CONFIG_HOME GNUPGHOME XDG_RUNTIME_DIR
unset DOCTOR_RUNTIME_DIR XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR
unset XAUTHORITY XAUTHORITY_FILE XINITRC
unset PYTHONOPTIMIZE  # Optimization would drop the assertions that check JSON reports.
export HOME="$TMP_DIR/home"
mkdir -p "$HOME"
# Keep git away from the host's system and global config (signing, hooks) and any inherited repo.
unset "${!GIT_@}"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

STUB_BIN="$TMP_DIR/bin"
mkdir -p "$STUB_BIN"

cat >"$STUB_BIN/sudo" <<'EOF'
#!/usr/bin/env bash
exec "$@"
EOF

cat >"$STUB_BIN/pacman" <<'EOF'
#!/usr/bin/env bash
echo "pacman $*" >>"${STUB_LOG:-/dev/null}"
# Owner and backup-file status of the login file, for login_file_replaced_by_package in lib/choices.sh.
if [[ "${1:-}" == -Qqo && -n "${STUB_PACMAN_OWNER:-}" ]]; then
  echo "$STUB_PACMAN_OWNER"
  exit 0
elif [[ "${1:-}" == -Q && -n "${STUB_PACMAN_VERSION:-}" ]]; then
  shift
  [[ "${1:-}" != -- ]] || shift
  [[ -n "${1:-}" ]] || exit 1
  printf '%s %s\n' "$1" "$STUB_PACMAN_VERSION"
  exit 0
elif [[ "${1:-}" == -Qii && -n "${STUB_PACMAN_BACKUP:-}" ]]; then
  echo "Backup Files    : $STUB_PACMAN_BACKUP"
  exit 0
elif [[ "${1:-}" == -Qii && -n "${STUB_PACMAN_STOCK:-}" ]]; then
  # Like pacman, compare the login file as it is now with the packaged copy.
  if cmp -s -- "$LOGIN_FILE" "$STUB_PACMAN_STOCK"; then
    echo "Backup Files    : $LOGIN_FILE [unmodified]"
  else
    echo "Backup Files    : $LOGIN_FILE [modified]"
  fi
  exit 0
elif [[ "${1:-}" == -T ]]; then
  # Like pacman -T: print the names that are not satisfied (those in STUB_PACMAN_MISSING, and an
  # empty name, as pacman never satisfies one).
  # A query that names STUB_PACMAN_T_FAIL_ON fails, as a broken pacman -T would.
  [[ -z "${STUB_PACMAN_T_FAIL_ON:-}" || " $* " != *" $STUB_PACMAN_T_FAIL_ON "* ]] || exit 1
  shift
  [[ "${1:-}" != -- ]] || shift
  unsatisfied=0
  for name in "$@"; do
    if [[ -z "$name" || " ${STUB_PACMAN_MISSING:-} " == *" $name "* ]]; then
      echo "$name"
      unsatisfied=1
    fi
  done
  [[ $unsatisfied -eq 0 ]] || exit 127
  exit 0
elif [[ "${1:-}" == -Qg ]]; then
  # A group with an installed member (one in STUB_PACMAN_GROUPS).
  shift
  [[ "${1:-}" != -- ]] || shift
  [[ " ${STUB_PACMAN_GROUPS:-} " == *" ${1:-} "* ]] || exit 1
  exit 0
elif [[ "$*" == "-Qdq -- xorg-server" ]]; then
  # The installed name of an X server that is only a dependency (STUB_PACMAN_X_DEPENDENCY).
  [[ -n "${STUB_PACMAN_X_DEPENDENCY:-}" ]] || exit 1
  echo "$STUB_PACMAN_X_DEPENDENCY"
  exit 0
elif [[ "${1:-}" == -Sp ]]; then
  # Like pacman -Sp --print-format %n: print each target, or the members of a group in
  # STUB_PACMAN_GROUP_MEMBERS ("i3=i3-wm,i3lock ..."; "i3=" when every member is up to date).
  # STUB_PACMAN_SP_EXIT other than 0 fails the query.
  [[ "${STUB_PACMAN_SP_EXIT:-0}" == 0 ]] || exit "$STUB_PACMAN_SP_EXIT"
  while [[ $# -gt 0 && "$1" != -- ]]; do shift; done
  [[ $# -eq 0 ]] || shift
  for name in "$@"; do
    targets="$name"
    for group in ${STUB_PACMAN_GROUP_MEMBERS:-}; do
      [[ "${group%%=*}" != "$name" ]] || targets="${group#*=}"
    done
    IFS=, read -r -a members <<<"$targets"
    [[ ${#members[@]} -eq 0 ]] || printf '%s\n' "${members[@]}"
  done
  exit 0
elif [[ "${1:-}" == -S ]]; then
  for name in "${@:2}"; do
    [[ "$name" != *[[:blank:]]* ]] || exit 1
  done
fi
exit "${STUB_PACMAN_EXIT:-0}"
EOF

cat >"$STUB_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == is-enabled && "${2:-}" == getty@tty1.service ]]; then
  echo enabled
  exit 0
fi
echo "systemctl $*" >>"${STUB_LOG:-/dev/null}"
if [[ "$*" == "show --all --property="*" getty@tty1.service" ]]; then
  # TTY1 with systemd's own login.
  printf '%s\n' LoadState=loaded FragmentPath=/usr/lib/systemd/system/getty@.service DropInPaths= \
    'ExecStart={ path=/usr/bin/agetty ; argv[]=/usr/bin/agetty --noreset --noclear - linux ; ignore_errors=yes ; pid=0 }'
  exit 0
fi
if [[ "${1:-}" == "daemon-reload" && "${STUB_SYSTEMCTL_FAIL_RELOAD:-0}" == "1" ]]; then
  exit 1
fi
if [[ "${1:-}" == "enable" && "${2:-}" == "${STUB_SYSTEMCTL_FAIL_UNIT:-}" ]]; then
  exit 1
fi
if [[ "${1:-}" == "link" ]]; then
  [[ "${STUB_SYSTEMCTL_FAIL_LINK:-0}" != "1" ]] || exit 1
  # As systemd 262 does, refuse a file under the unit path, judged by its path as given ('..' and all).
  IFS=: read -r -a unit_dirs <<<"${SYSTEMD_UNIT_DIRS:-/etc/systemd/system:/run/systemd/system:/usr/local/lib/systemd/system:/usr/lib/systemd/system}"
  for arg in "${@:2}"; do
    for unit_dir in "${unit_dirs[@]}"; do
      [[ "$arg" != "$unit_dir"/* ]] || exit 1
    done
  done
fi
if [[ "${1:-}" == "is-enabled" && -n "${STUB_SYSTEMCTL_STATE:-}" ]]; then
  echo "$STUB_SYSTEMCTL_STATE"
  case "$STUB_SYSTEMCTL_STATE" in
    enabled | enabled-runtime | static | alias | indirect | generated) exit 0 ;;
    not-found) exit 4 ;;
    *) exit 1 ;;
  esac
fi
exit "${STUB_SYSTEMCTL_EXIT:-0}"
EOF

cat >"$STUB_BIN/id" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-un" ]]; then
  # Most fixtures set USER to their account. An explicit override models a stale USER or an unmapped UID.
  name="${STUB_ID_USER-${USER:-testuser}}"
  if [[ -z "$name" ]]; then
    echo "$EUID"
    exit 1
  fi
  echo "$name"
elif [[ "${1:-}" == "-gn" ]]; then
  echo "users"
elif [[ "${1:-}" == "-nG" ]]; then
  echo "users wheel"
else
  echo "1000"
fi
EOF

cat >"$STUB_BIN/chown" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

# unshare -r maps the fixture owner to root. Report a desktop UID for an explicit
# uninstall home, then remap the same fixture owner to the requested UID and GID for cleanup.
cat >"$STUB_BIN/stat" <<'EOF'
#!/usr/bin/env bash
if [[ $EUID -eq 0 && $# -eq 4 && "$1 $2 $3" == "-c %u --" && "$4" == "${TARGET_HOME:-}" ]]; then
  printf '%s\n' "${STUB_HOME_UID:-1000}"
elif [[ $# -eq 4 && "$1 $2 $3" == "-c %u %a --" && ( "$4" == "${MACHINE_OWNER_FILE:-}" || "$4" == "${MACHINE_OWNER_FILE%/*}" ) ]]; then
  # sudo is stubbed: the fixture owner stands in for root on these two paths.
  printf '%s ' "${STUB_OWNER_PATH_UID:-0}"
  command -p stat -c %a -- "$4"
elif [[ $# -eq 4 && "$2" == *%Z* && ( "$4" == *-c || "$4" == *-l ) ]] &&
  [[ "$(command -p stat -c %Y -- "$4")" == 1000000000 ]]; then
  # touch can backdate mtime but only the kernel sets ctime. Report the same age for locks
  # explicitly aged to this fixture timestamp, retaining their real inode and full timestamps.
  command -p stat -c "${2//%Z/%Y}" -- "$4"
else
  command -p stat "$@"
fi
EOF

# The stat stub uses this mtime to model a lock whose ctime has also aged.
age_xauthority_lock() {
  touch -d @1000000000 -- "$@"
}

cat >"$STUB_BIN/setpriv" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $3 $5 $6 $7" == "--reuid --regid --init-groups --reset-env --" ]] || exit 1
command -p unshare --map-user "$2" --map-group "$4" -- env -i "${@:8}"
EOF

# The real one would change the developer's own session.
cat >"$STUB_BIN/dbus-update-activation-environment" <<'EOF'
#!/usr/bin/env bash
printf '%s|SSH_AUTH_SOCK=%s\n' "$*" "${SSH_AUTH_SOCK-<unset>}" >>"${DBUS_UPDATE_LOG:-/dev/null}"
[[ -z "${STUB_DBUS_UPDATE_HANG:-}" ]] || exec sleep 60
exit "${STUB_DBUS_UPDATE_EXIT:-0}"
EOF

# No account is systemd-homed unless a test says so: never ask the host's homed.
cat >"$STUB_BIN/homectl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF

# Never send SetShowStatus or other bus calls to the host's systemd.
cat >"$STUB_BIN/busctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${STUB_BUSCTL_LOG:-/dev/null}"
exit "${STUB_BUSCTL_EXIT:-0}"
EOF

# The scripts take the desktop user's login shell and, in a root run for SUDO_USER, the home folder they change from
# the account database. So every passwd answer about the account that runs the suite (by name, by UID, in the whole
# list) gets the shell bash, or a verdict would depend on the host account's shell, and the caller's $HOME as its home,
# or a root-like run would work on that person's real home folder. With no $HOME other than the real one, the home is
# /nonexistent. The UID is read here because it is 0 inside unshare -r.
# Other users and databases get the host's answer; tests that need another shell put their own getent earlier in PATH.
# STUB_GETENT_HOST, when set, stands in for the host's getent passwd, so a check can give the stub a host account of
# its own.
suite_uid="$(command -p id -u)"
printf '#!/usr/bin/env bash\nsuite_uid=%s\n' "$suite_uid" >"$STUB_BIN/getent"
cat >>"$STUB_BIN/getent" <<'EOF'
if [[ "$1" == passwd && "${2:-}" == 1000 && -n "${TARGET_HOME:-}" ]]; then
  printf 'testuser:x:1000:1001::%s:/bin/bash\n' "$TARGET_HOME"
  exit 0
fi
if [[ "$1" != passwd ]]; then
  command -p getent "$@"
  exit
fi
rc=0
if [[ -n "${STUB_GETENT_HOST:-}" ]]; then
  entries="$("$STUB_GETENT_HOST" "$@")" || rc=$?
else
  entries="$(command -p getent "$@")" || rc=$?
fi
[[ -n "$entries" ]] || exit "$rc"
while IFS=: read -r name password uid gid gecos home shell; do
  if [[ "$uid" == "$suite_uid" ]]; then
    shell=/bin/bash
    if [[ -z "${HOME:-}" || "$HOME" == "$home" || "$HOME" -ef "$home" ]]; then
      home=/nonexistent
    else
      home="$HOME"
    fi
  fi
  printf '%s\n' "$name:$password:$uid:$gid:$gecos:$home:$shell"
done <<<"$entries"
exit "$rc"
EOF

# lib/common.sh compares the / of PID 1 with its own to notice a chroot; keep every run off the one the suite runs in.
printf '#!/usr/bin/env bash\necho "0:30 /"\n' >"$STUB_BIN/findmnt"
chmod +x "$STUB_BIN/findmnt" "$STUB_BIN/sudo" "$STUB_BIN/pacman" "$STUB_BIN/systemctl" "$STUB_BIN/id" "$STUB_BIN/chown" "$STUB_BIN/homectl" "$STUB_BIN/busctl" "$STUB_BIN/getent" "$STUB_BIN/stat" "$STUB_BIN/setpriv" "$STUB_BIN/dbus-update-activation-environment"
for startup_command in startx X startxfce4 startlxqt startlxde mate-session cinnamon-session i3 dwm; do
  cp "$STUB_BIN/chown" "$STUB_BIN/$startup_command"
done
export SESSION_ROOT="$TMP_DIR/session_root"
export PAM_VENDOR_DIR="$SESSION_ROOT/usr/lib/pam.d"
mkdir -p "$SESSION_ROOT/usr/lib/"{security,pam.d} "$SESSION_ROOT/usr/bin"
printf 'auth required pam_unix.so\n' >"$SESSION_ROOT/usr/lib/pam.d/system-login"
printf 'auth include system-login\n' >"$SESSION_ROOT/usr/lib/pam.d/system-local-login"
touch "$SESSION_ROOT/usr/lib/security/"{pam_unix.so,pam_nologin.so,pam_permit.so,pam_deny.so}
touch "$SESSION_ROOT/usr/lib/security/pam_kwallet5.so" "$SESSION_ROOT/usr/lib/security/pam_gnome_keyring.so"
cp "$STUB_BIN/chown" "$SESSION_ROOT/usr/lib/plasma-dbus-run-session-if-needed"
cp "$STUB_BIN/chown" "$SESSION_ROOT/usr/bin/startplasma-wayland"
cp "$STUB_BIN/chown" "$SESSION_ROOT/usr/bin/gnome-session"
cp "$STUB_BIN/chown" "$SESSION_ROOT/usr/bin/startbudgielabwc"
# A temporary HOME still maps to the host's default gpg-agent socket, so the real gpgconf --kill and
# gpg-connect-agent would stop or retarget the user's agent. Default stubs log to GPG_STUB_LOG instead:
# agent-changing calls succeed without effect, read-only gpgconf listings go to the host binary.
export GPG_STUB_LOG="$TMP_DIR/gpg-stub.log"
if HOST_GPGCONF="$(command -v gpgconf)"; then
  export HOST_GPGCONF
  cat >"$STUB_BIN/gpgconf" <<'EOF_GPGCONF'
#!/usr/bin/env bash
printf 'gpgconf %s\n' "$*" >>"$GPG_STUB_LOG"
case "${1-}" in
  --list-components | --list-dirs | --version) exec "$HOST_GPGCONF" "$@" ;;
  *) exit 0 ;;
esac
EOF_GPGCONF
  chmod +x "$STUB_BIN/gpgconf"
fi
if command -v gpg-connect-agent >/dev/null 2>&1; then
  cat >"$STUB_BIN/gpg-connect-agent" <<'EOF_GCA'
#!/usr/bin/env bash
printf 'gpg-connect-agent %s\n' "$*" >>"$GPG_STUB_LOG"
[[ "${1:-}" != --no-autostart ]] || exit 0
echo OK
EOF_GCA
  chmod +x "$STUB_BIN/gpg-connect-agent"
fi
# Identity of a gpg-agent socket (inode and nanosecond mtime; "absent" without one): a stopped or restarted agent
# recreates it. command -p keeps the host stat, not the $STUB_BIN one.
host_gpg_agent_fingerprint() {
  if [[ -n "${1:-}" && -S "$1" ]]; then
    command -p stat -c '%i %.9Y' -- "$1" 2>/dev/null || printf 'unreadable\n'
  else
    printf 'absent\n'
  fi
}
# A case whose PATH skips $STUB_BIN but reaches /usr/bin links these into its own bin before running
# anything that may reload gpg-agent (--setup-gpg, uninstall).
link_gpg_stubs() {
  ln -sf -- "$STUB_BIN/gpgconf" "$STUB_BIN/gpg-connect-agent" "$1/"
}
export PATH="$STUB_BIN:$PATH"
# Bash passes over a file on a noexec file system, and a colon splits PATH: a case would reach the host's own sudo.
if [[ "$(command -v sudo)" != "$STUB_BIN/sudo" ]]; then
  echo "The tests cannot run their stand-ins in $STUB_BIN. Set TMPDIR to a folder without \":\" on a file system that is not mounted noexec." >&2
  exit 1
fi
export STUB_LOG="$TMP_DIR/stub.log"
export LOGIN_FILE="$TMP_DIR/login"
export GNOME_SESSION_TYPE_DEST="$TMP_DIR/gnome-session-type.conf"
export AUTOLOGIN_DROPIN_DIR="$TMP_DIR/getty@tty1.service.d"
export OVERRIDE_DIR="$TMP_DIR/getty@tty1.service.d"
export POLKIT_RULE_SRC="$REPO_ROOT/polkit/49-nopasswd.rules"
export POLKIT_RULE_DEST="$TMP_DIR/49-nopasswd.rules"
export POLKIT_RULE="$TMP_DIR/49-nopasswd.rules"
export DISPLAY_MANAGER_LINK="$TMP_DIR/display-manager.service"
# install.sh also looks a display-manager.service link's unit up by name in systemd's unit path; keep every run off
# the host's unit directories.
export SYSTEMD_UNIT_DIRS="$TMP_DIR/systemd-unit-path"
mkdir -p "$SYSTEMD_UNIT_DIRS"
# shellcheck disable=SC2016  # systemd expands the variable of its unit.
printf '[Service]\nExecStart=-agetty --noreset --noclear - ${TERM}\n' >"$SYSTEMD_UNIT_DIRS/getty@.service"
export DM_STATE_FILE="$TMP_DIR/lightxdm/disabled-display-managers"
export PAM_KEYRING_STATE="$TMP_DIR/lightxdm/pam-keyring"
export PAM_LOGIN_BASE_STATE="$TMP_DIR/lightxdm/pam-login-base"
export DISK_PASSWORD_RESULT_FILE="$TMP_DIR/run/lightxdm-disk-password"
# Most cases build an already configured single-user machine. Full uninstall
# consumes its record, so give each independent rollback fixture its own copy.
export FIXTURE_OWNER_FILE="$TMP_DIR/owner/owner-uid"
export MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE"
mkdir -p "${MACHINE_OWNER_FILE%/*}"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$MACHINE_OWNER_FILE"
export BASH_ENV="$TMP_DIR/fixture-owner.sh"
cat >"$BASH_ENV" <<'EOF'
if [[ $EUID -eq 0 && "$0" == */uninstall.sh && $# -eq 0 && "${MACHINE_OWNER_FILE:-}" == "$FIXTURE_OWNER_FILE" ]]; then
  MACHINE_OWNER_FILE="${FIXTURE_OWNER_FILE%/*}/rollback-$BASHPID"
  printf '1000\n' >"$MACHINE_OWNER_FILE"
fi
EOF
# --preflight and --take-pacnew read the pacman database; keep every run off the host's /var/lib/pacman.
mkdir -p "$TMP_DIR/pacman_db/sync" && : >"$TMP_DIR/pacman_db/sync/core.db"
export PACMAN_DB_DIR="$TMP_DIR/pacman_db"
# --update, --status and --doctor look for a login .pacnew in pacman's log; with none to read they keep the
# verdict they gave before reading it. Rows that need a log give their own.
export PACMAN_LOG_FILE="$TMP_DIR/nonexistent-pacman.log"
# The console keymap check consults systemd's kbd-model-map; use a small fixture copy.
printf 'uk\tgb\tpc105\t-\tterminate:ctrl_alt_bksp\nsv-latin1\tse\tpc105\t-\tterminate:ctrl_alt_bksp\n' >"$TMP_DIR/kbd-model-map"
export KBD_MODEL_MAP="$TMP_DIR/kbd-model-map"
# It suggests only a keymap found in kbd's folder, when there is one; rows that need the folder give their own.
export KBD_KEYMAPS_DIR=/nonexistent
export VCONSOLE_CONF=/nonexistent
export X11_KEYBOARD_CONF=/nonexistent
export KXKB_CONF=/nonexistent
export GSETTINGS_BIN=/nonexistent
# --preflight, --guided, --doctor and the install summary note an installed light-locker; keep every run off the host's.
export LIGHT_LOCKER_BIN=/nonexistent
export XFCE_KEYBOARD_CONF=/nonexistent
export LXQT_KEYBOARD_CONF=/nonexistent
export SWAY_CONF=/nonexistent
export HYPRLAND_CONF=/nonexistent
# --preflight and --doctor read /etc/locale.conf; keep every run off the host file.
mkdir -p "$TMP_DIR/etc" && : >"$TMP_DIR/etc/locale.conf"
export LOCALE_CONF="$TMP_DIR/etc/locale.conf"
# --preflight and --doctor read nvidia_drm modeset parameter; keep every run off host /sys.
export NVIDIA_DRM_MODESET="$TMP_DIR/nonexistent-nvidia-drm-modeset"
# --preflight and --guided read enabled display-manager configs for autologin; keep every run off host /etc.
export SDDM_CONF_DIRS="$TMP_DIR/nonexistent-sddm.conf.d"
export SDDM_CONF="$TMP_DIR/nonexistent-sddm.conf"
export LIGHTDM_CONF_DIRS="$TMP_DIR/nonexistent-lightdm.conf.d"
export LIGHTDM_CONF="$TMP_DIR/nonexistent-lightdm.conf"
export GDM_CUSTOM_CONF="$TMP_DIR/nonexistent-gdm-custom.conf"
export LXDM_CONF="$TMP_DIR/nonexistent-lxdm.conf"
# --preflight and --doctor check /usr/lib/modules/$(uname -r); keep every run off the host's /usr/lib/modules.
mkdir -p "$TMP_DIR/kernel_modules/$(uname -r)"
export KERNEL_MODULES_DIR="$TMP_DIR/kernel_modules"
# The checks of a zsh login file read /etc/zsh/zshenv; keep every run off the host file.
export ZSHENV_FILE=/nonexistent
# Keep systemd reload and GPG pinentry defaults off host /run/systemd and /usr/bin/pinentry-*.
export SYSTEMD_RUN_DIR="$TMP_DIR/run/systemd"
DEFAULT_PINENTRY_GNOME_BIN="$TMP_DIR/nonexistent-pinentry-gnome3"
DEFAULT_PINENTRY_QT_BIN="$TMP_DIR/nonexistent-pinentry-qt"
export PINENTRY_GNOME_BIN="$DEFAULT_PINENTRY_GNOME_BIN"
export PINENTRY_QT_BIN="$DEFAULT_PINENTRY_QT_BIN"

# The TTY1 guard reads /proc/cmdline, so a host booted with lightxdm.autostart=0 would skip every launch row. Launch
# rows source copies that read an empty fixture command line instead.
EMPTY_CMDLINE="$TMP_DIR/empty-cmdline"
: >"$EMPTY_CMDLINE"
# --status and --doctor read the kernel command line too; keep every run off the host's /proc/cmdline.
export KERNEL_CMDLINE_FILE="$EMPTY_CMDLINE"
# copy_without_host_cmdline SRC DEST [FIXTURE] [GUARD]: copy SRC with /proc/cmdline replaced by FIXTURE ($EMPTY_CMDLINE
# by default), and the script of an installed package by GUARD (a file that is not there by default), so that no row
# asks or watches with the one of the host. Fails unless exactly one line named each of them.
copy_without_host_cmdline() {
  local src="$1" dest="$2" fixture="${3:-$EMPTY_CMDLINE}" guard="${4:-$TMP_DIR/no-start-guard.sh}" host=/usr/share/lightxdm/lib/start-guard.sh
  sed -e "s|/proc/cmdline|$fixture|" -e "s|$host|$guard|" -- "$src" >"$dest" || return 1
  if [[ "$(grep -Fc /proc/cmdline "$src") $(grep -Fc "$host" "$src")" != "1 1" ]] || grep -Fq -e /proc/cmdline -e "$host" "$dest" ||
    ! sed -e "s|$fixture|/proc/cmdline|" -e "s|$guard|$host|" -- "$dest" | cmp -s - "$src"; then
    echo "copy_without_host_cmdline: $src does not name /proc/cmdline and $host once each" >&2
    return 1
  fi
}
HERMETIC_BASH_PROFILE="$TMP_DIR/hermetic/.bash_profile"
mkdir -p "${HERMETIC_BASH_PROFILE%/*}"
copy_without_host_cmdline "$REPO_ROOT/dotfiles/.bash_profile" "$HERMETIC_BASH_PROFILE" || exit 1
# The guard also asks logind for a graphics device. Launch rows link this answer into their PATH, so that a host without
# one delays none of them.
READY_LOGINCTL="$TMP_DIR/hermetic/loginctl"
printf '#!/bin/sh\necho yes\n' >"$READY_LOGINCTL"
chmod +x "$READY_LOGINCTL"

# shellcheck source=install.sh disable=SC1091
source "$REPO_ROOT/install.sh"

can_unshare=0
if unshare -r true >/dev/null 2>&1; then
  can_unshare=1
fi

# Shared case helpers: defined here so a suite can call them whatever order run.sh sources the case files in.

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

# Write the ~/.bash_profile of v1.0.0 to v1.1.0, verbatim, to $1.
write_v110_bash_profile() {
  cat >"$1" <<'EOF'
# shellcheck shell=bash disable=SC1090
# ~/.bash_profile

export PATH="$HOME/.local/bin:$PATH"

# Start the session only from an interactive tty1 login shell, if not already inside X or Wayland,
# before ~/.bashrc can replace the shell or export tty-only settings
if [[ $- == *i* && -z $DISPLAY && -z $WAYLAND_DISPLAY && $(tty) == /dev/tty1 && ! -e $HOME/.config/lightxdm/no-autostart ]]; then
    _lightxdm_launcher=""
    if [[ -f $HOME/.wayland-session && -x $HOME/.wayland-session ]]; then
        _lightxdm_launcher="$HOME/.wayland-session"
    elif command -v startx >/dev/null 2>&1; then
        _lightxdm_launcher="startx"
    fi
    if [[ -n $_lightxdm_launcher ]]; then
        _lightxdm_attempts="${XDG_STATE_HOME:-$HOME/.local/state}/lightxdm/startx-attempts"
        printf -v _lightxdm_now '%(%s)T' -1
        _lightxdm_lines=()
        _lightxdm_recent=()
        if [[ -f "$_lightxdm_attempts" && -r "$_lightxdm_attempts" ]]; then
            mapfile -t _lightxdm_lines 2>/dev/null < "$_lightxdm_attempts" || :
        fi
        for _lightxdm_ts in "${_lightxdm_lines[@]}"; do
            if [[ -n $_lightxdm_ts && ${#_lightxdm_ts} -le 18 && $_lightxdm_ts != *[!0123456789]* ]] &&
                (( _lightxdm_now - 10#$_lightxdm_ts >= 0 && _lightxdm_now - 10#$_lightxdm_ts <= 30 )); then
                _lightxdm_recent+=("$_lightxdm_ts")
            fi
        done
        if (( ${#_lightxdm_recent[@]} >= 3 )); then
            if mkdir -p "$HOME/.config/lightxdm" 2>/dev/null &&
                : 2>/dev/null > "$HOME/.config/lightxdm/no-autostart"; then
                : 2>/dev/null > "$_lightxdm_attempts" || :
            fi
            printf '%s\n' "TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume."
            unset _lightxdm_launcher _lightxdm_attempts _lightxdm_now _lightxdm_lines _lightxdm_recent _lightxdm_ts
        else
            if mkdir -p "${_lightxdm_attempts%/*}" 2>/dev/null; then
                printf '%s\n' "${_lightxdm_recent[@]}" "$_lightxdm_now" 2>/dev/null > "$_lightxdm_attempts" || :
            fi
            unset _lightxdm_attempts _lightxdm_now _lightxdm_lines _lightxdm_recent _lightxdm_ts
            if [[ -e $HOME/.config/lightxdm/session-journal ]] && command -v systemd-cat >/dev/null 2>&1; then
                exec systemd-cat -t lightxdm "$_lightxdm_launcher"
            fi
            exec "$_lightxdm_launcher"
        fi
    else
        unset _lightxdm_launcher
    fi
fi

# Load interactive shell config
[[ -f ~/.bashrc ]] && . ~/.bashrc
EOF
}

# Run the command $3... on a terminal, type $2 once it has asked $1, and print what it wrote. Its exit status is kept.
answer_on_terminal() {
  PYTHONDONTWRITEBYTECODE=1 timeout -k 5 60 python3 -B - "$@" <<'PY'
import os
import pty
import sys

question, answer, *argv = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(argv[0], argv)
out, waiting = b"", True
while True:
    try:
        data = os.read(fd, 65536)
    except OSError:  # how Linux reports that the other side is closed
        break
    out += data
    if waiting and question.encode() in out:
        waiting = False
        os.write(fd, answer.encode())
sys.stdout.write(out.replace(b"\r\n", b"\n").decode())
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
}

# Read all of locale -a first: under pipefail, grep -q exiting on an early match would turn
# locale's SIGPIPE into a false "not installed".
tr_locale_available() {
  grep -qi '^tr_TR\.utf-\?8$' <<<"$(locale -a 2>/dev/null)"
}

# Print every option label of parse_install_args() in install.sh, one per line, followed by a value when the option takes
# one: the first word its value check accepts, else "placeholder".
install_option_specs() {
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
}

# Write pacman log $1 for login file $2 and its package $3: a first line from 2000, or at time $4 when that is not
# 2000, then one line per <time>:<event> in the rest, the event being pacnew or the verb libalpm logs for a change of
# that package: upgraded, downgraded, reinstalled or installed (the upgrade that writes a .pacnew logs it first). A
# time is b or c, the ctime of $2.lightxdm.bak or of $2, plus or minus seconds (c+1), so no stamp needs the clock or
# a timestamp past 2038. The --status and --doctor rows use this and touch_past too.
write_pacman_log() {
  local b c event time
  b="$(stat -c %Z -- "$2.lightxdm.bak")" && c="$(stat -c %Z -- "$2")" && : >"$1" || return 1
  for event in "$4:start" "${@:5}"; do
    time="${event%%:*}"
    time="${time/#b/$b}"
    time="${time/#c/$c}"
    if [[ "$time" == 2000 ]]; then
      time='[2000-01-01T00:00:00+0000]'
    else
      printf -v time '[%(%FT%T%z)T]' "$((time))"
    fi
    case "${event#*:}" in
      start) printf '%s [PACMAN] Running '\''pacman -Syu'\''\n' "$time" ;;
      pacnew) printf '%s [ALPM] warning: %s installed as %s.pacnew\n' "$time" "$2" "$2" ;;
      upgraded) printf '%s [ALPM] upgraded %s (1-1 -> 2-1)\n' "$time" "$3" ;;
      downgraded) printf '%s [ALPM] downgraded %s (2-1 -> 1-1)\n' "$time" "$3" ;;
      *) printf '%s [ALPM] %s %s (2-1)\n' "$time" "${event#*:}" "$3" ;;
    esac >>"$1"
  done
}
# Touch file $1 until its ctime lies at least 2 s after time $2 (giving up after about 10 s), so a log stamp can fall
# at or after $2 and more than a second before the file's last change: a merge written after the logged upgrade.
touch_past() {
  local tries=20
  until touch -- "$1" && (( $(stat -c %Z -- "$1") >= $2 + 2 )); do
    (( --tries > 0 )) || return 1
    sleep 0.5
  done
}

has_home_correction_advice() {
  [[ "$1" == *"Correct the account's home directory"* && "$1" != *"usermod -d "* && "$1" != *"TARGET_HOME="* ]]
}

# Base state of the install.sh --preflight cases: a hermetic HOME, stub binaries on a minimal PATH, and the base
# preflight_env every onboarding --preflight run starts from. Suites add their own keys with preflight_env+=.
init_preflight_fixture() {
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
  printf 'auth include system-local-login\n' >"$preflight_dir/login"
  for core_cmd in awk cat cut dirname grep readlink stat date find uname bash; do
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
if [ "${1:-}" = "-T" ]; then
  # Like pacman, name each package that is not there.
  rc=0
  shift 2
  for name in "$@"; do
    case " ${PREFLIGHT_PKG:-} " in
      *" $name "*) ;;
      *) echo "$name"; rc=127 ;;
    esac
  done
  exit $rc
fi
exit 1
EOF
  cat >"$preflight_bin/systemctl" <<'EOF'
#!/bin/sh
case "${1:-}" in
  is-enabled)
    case "${2:-}" in
      getty@tty1.service) state="${PREFLIGHT_GETTY:-enabled}" ;;
      "") state=disabled ;;
      "${PREFLIGHT_DM:-}") state="${PREFLIGHT_DM_STATE:-enabled}" ;;
      *) state=disabled ;;
    esac
    echo "$state"
    case "$state" in
      enabled | enabled-runtime | static | alias | indirect | generated) exit 0 ;;
      not-found) exit 4 ;;
      *) exit 1 ;;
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
    MACHINE_OWNER_FILE="$preflight_dir/missing-owner/owner-uid" # the minimal PATH's stat cannot judge an existing one
    PAM_KEYRING_STATE="$preflight_dir/missing-pam-keyring"
    PAM_LOGIN_BASE_STATE="$preflight_dir/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$preflight_dir/gnome-session-type.conf"
    POLKIT_RULE="$preflight_dir/polkit.rules"
    SYSTEMD_UNIT_DIRS="$SYSTEMD_UNIT_DIRS"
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
    KBD_KEYMAPS_DIR=/nonexistent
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
}

# Cross-suite fixtures: several case files read these, so they are built here whatever order run.sh sources
# the case files in. Each block moved here unchanged from the suite that first built it.

tty1_bin="$TMP_DIR/tty1_bin"
mkdir -p "$tty1_bin"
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
tty1_owner_uid="$((EUID == 0 ? 1000 : EUID))"
cat >"$tty1_bin/getent" <<EOF
#!/usr/bin/env bash
[[ "\$1" == passwd ]] || exit 2
uid="\$EUID"
[[ \$uid -ne 0 ]] || uid="\${SUDO_UID:-$tty1_owner_uid}"
[[ "\$uid" =~ ^[1-9][0-9]*\$ ]] || uid="$tty1_owner_uid"
printf '%s:x:%s:%s::%s:/bin/bash\n' "\$2" "\$uid" "\$uid" "\$HOME"
EOF
chmod +x "$tty1_bin/systemctl" "$tty1_bin/getent"
# Exercise the real autologin write path in the fixture even when unshare -r is unavailable.
sim_autologin="$tty1_bin/enable-autologin.sh"
sed 's/EUID -ne 0/EUID -lt 0/g' "$REPO_ROOT/enable-autologin.sh" >"$sim_autologin"
ln -s "$REPO_ROOT/lib" "$tty1_bin/lib"

recovery_hint="After fixing the error, running the same command again is safe; uninstall.sh reverts configuration changes (installed packages stay)."

pending_note="(if it still runs in another window, wait for it; names only the desktop: add that run's other options again)"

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

real_test_user="$(command -p id -un)"

sudo_hard_fail_dir="$TMP_DIR/sudo_hard_fail"
mkdir -p "$sudo_hard_fail_dir"
cat >"$sudo_hard_fail_dir/sudo" <<'EOF'
#!/usr/bin/env bash
echo "unexpected sudo $*" >>"${STUB_LOG:-/dev/null}"
exit 1
EOF
chmod +x "$sudo_hard_fail_dir/sudo"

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

help_home="$TMP_DIR/help_home"
mkdir -p "$help_home"
echo "# untouched bash_profile" >"$help_home/.bash_profile"
echo "# backup bash_profile" >"$help_home/.bash_profile.lightxdm.bak"

uninstall_runner=(bash "$REPO_ROOT/uninstall.sh")
if [[ $can_unshare -eq 1 ]]; then
  uninstall_runner=(unshare -r bash "$REPO_ROOT/uninstall.sh")
fi

custom_template_dir="$TMP_DIR/custom_template"
mkdir -p "$custom_template_dir"
cp -R "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$custom_template_dir/"
cp "$custom_template_dir/dotfiles/.xinitrc-i3" "$custom_template_dir/dotfiles/.xinitrc-dwm"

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

gpg_tty_entry=".config/autostart/lightxdm-gpg-agent-tty.desktop"

de_pkg_specs=(
  "plasma|plasma-desktop|plasma-desktop konsole dolphin kwallet-pam polkit-kde-agent"
  "gnome|gnome-shell|gnome-shell gnome-session gnome-control-center nautilus gnome-terminal gnome-keyring"
  "xfce|xfce4-session|xfce4 xfce4-session xfce4-terminal gnome-keyring polkit-gnome"
  "lxqt|lxqt-session|lxqt xdg-utils lxterminal gnome-keyring lxqt-policykit"
  "lxde|lxde-common|lxde-common lxsession lxpanel openbox pcmanfm lxterminal gnome-keyring"
  "mate|mate-session-manager|mate mate-terminal gnome-keyring"
  "cinnamon|cinnamon|cinnamon gnome-terminal gnome-keyring"
  "budgie|budgie-desktop|budgie-desktop gnome-terminal gnome-keyring"
  "i3|i3-wm|i3 xterm dex gnome-keyring polkit-gnome"
)

dr_dir="$TMP_DIR/dry_run"
dr_bin="$dr_dir/bin"
mkdir -p "$dr_bin"
cat >"$dr_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"
[[ "${1:-}" == -v ]] && exit 0
exec "$@"
EOF
cat >"$dr_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"$STUB_LOG"
case "$1" in
  list-unit-files)
    printf '%s\n' 'sddm.service enabled' 'lightdm.service disabled' 'gdm.service static' 'lxdm.service enabled'
    ;;
  is-enabled)
    case "$2" in
      sddm.service | lxdm.service | getty@tty1.service) echo enabled ;;
      *) echo disabled; exit 1 ;;
    esac
    ;;
  disable) exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$dr_bin/sudo" "$dr_bin/systemctl"

ck_dir="$TMP_DIR/check-keyring"
mkdir -p "$ck_dir/bin" "$ck_dir/home"
ln -s "$sudo_hard_fail_dir/sudo" "$ck_dir/bin/sudo"
cat >"$ck_dir/bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$KEYRING_CHECK_LOG"
case "$KEYRING_CHECK_RESULT" in
  unlocked) echo 'v b false' ;;
  locked) echo 'v b true' ;;
  unavailable) echo 'Unknown object' >&2; exit 1 ;;
  unexpected) echo 's unexpected' ;;
  empty) exit 0 ;;
esac
EOF
chmod +x "$ck_dir/bin/busctl"

ck_root_runner=()
if [[ $EUID -ne 0 ]]; then
  ck_root_runner=(unshare -r)
fi

gnome_marker='# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)'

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
