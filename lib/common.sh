#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/common.sh: Helpers shared by the lightXDM scripts

# Log a message to the console
log() {
  echo "=> $1" >&2
}

# Remember one change for the list that ends an update (print_install_summary). Nothing reads it in another run.
update_note() {
  update_changes+="${update_changes:+$'\n'}- $1"
}

# True before the first boot of this system, when its units are on the disk but none is loaded. arch-chroot shares /run
# with the installation medium, so a / other than that of PID 1 tells as well.
system_is_offline() {
  local boot_root
  [[ -d "${SYSTEMD_RUN_DIR:-/run/systemd/system}" ]] || return 0
  boot_root="$(findmnt -N 1 -nro MAJ:MIN,FSROOT / 2>/dev/null)" &&
    [[ "$boot_root" != "$(findmnt -nro MAJ:MIN,FSROOT / 2>/dev/null)" ]]
}

# In a chroot systemctl asks the medium's systemd for an ordinary user. With this it reads the units of this disk.
if [[ -d "${SYSTEMD_RUN_DIR:-/run/systemd/system}" ]] && system_is_offline; then
  export SYSTEMD_OFFLINE=1
fi

# Set the variable named $1 to the parent folder of path $2: the answer of dirname, without starting a program.
set_parent_dir() {
  local _spd_path="$2"
  while [[ "$_spd_path" == ?*/ ]]; do _spd_path="${_spd_path%/}"; done
  [[ "$_spd_path" == */* ]] || _spd_path=./
  _spd_path="${_spd_path%/*}"
  while [[ "$_spd_path" == ?*/ ]]; do _spd_path="${_spd_path%/}"; done
  printf -v "$1" '%s' "${_spd_path:-/}"
}

# Succeed when LINK resolves, through symlinks and directories only root can change, to a directory owned
# by uid WANT_UID (or any readable owner when WANT_UID is "any"): the directory above the resolved one,
# each directory holding a symlink met on the way, and each directory a '..' on the way returns to (the
# name it leaves was looked up there), with every directory above them, must be owned by root and not
# writable by group or others. With --if-linked, return 0 with an empty HOME_LINK_REAL when no symlink
# participates along the path.
# Sets HOME_LINK_REAL to the resolved path and, on a refusal, HOME_LINK_ISSUE to the reason. The test
# seam LIGHTXDM_TRUSTED_ROOT names a directory that stands in for /, and its owner for root.
home_link_is_trusted() {
  local only_if_linked=0
  if [[ "${1:-}" == --if-linked ]]; then
    only_if_linked=1
    shift
  fi
  local rest="${1:-}" want_uid="${2:-}" top=/ root_uid=0 real="" comp target owner dir hops=0
  local -a dirs=()
  HOME_LINK_REAL="" HOME_LINK_ISSUE=""
  if [[ -z "$rest" ]]; then
    if ((only_if_linked)); then
      return 0
    fi
    HOME_LINK_ISSUE="it does not resolve to a directory"
    return 1
  fi
  [[ "$rest" == /* ]] || rest="$PWD/$rest"
  # Resolve one component at a time, as the kernel does, to meet every symlink on the way.
  while [[ -n "$rest" ]]; do
    comp="${rest%%/*}"
    rest="${rest#"$comp"}"
    rest="${rest#/}"
    if [[ -z "$comp" || "$comp" == . ]]; then
      continue
    elif [[ "$comp" == .. ]]; then
      real="${real%/*}"
      dirs+=("${real:-/}")
    elif [[ -L "$real/$comp" ]]; then
      if ((++hops > 40)) || ! target="$(readlink -- "$real/$comp" 2>/dev/null)"; then
        HOME_LINK_ISSUE="it does not resolve to a directory"
        return 1
      fi
      dirs+=("${real:-/}")
      [[ "$target" != /* ]] || real=""
      rest="$target/$rest"
    elif [[ -d "$real/$comp" || -z "$rest" ]]; then
      real+="/$comp"
    else
      if ((only_if_linked && hops == 0)); then
        return 0
      fi
      HOME_LINK_ISSUE="it does not resolve to a directory"
      return 1
    fi
  done
  if ((only_if_linked && hops == 0)); then
    return 0
  fi
  HOME_LINK_REAL="${real:-/}"
  if [[ ! -d "$HOME_LINK_REAL" ]]; then
    HOME_LINK_ISSUE="it does not resolve to a directory"
    return 1
  fi
  if [[ -n "${LIGHTXDM_TRUSTED_ROOT:-}" ]]; then
    if ! top="$(readlink -f -- "$LIGHTXDM_TRUSTED_ROOT" 2>/dev/null)" || ! root_uid="$(stat -c %u -- "$top" 2>/dev/null)"; then
      HOME_LINK_ISSUE="$LIGHTXDM_TRUSTED_ROOT cannot be read"
      return 1
    fi
  fi
  dir="${HOME_LINK_REAL%/*}"
  for dir in "${dir:-/}" "${dirs[@]}"; do
    # Up to / (or the seam), checking / once and nothing above the seam.
    until [[ "$dir" != "$top" && "$top" == "${dir%/}/"* ]]; do
      if ! owner="$(stat -c '%u %a' -- "$dir" 2>/dev/null)"; then
        HOME_LINK_ISSUE="$dir cannot be read"
      elif [[ "${owner% *}" != "$root_uid" ]]; then
        HOME_LINK_ISSUE="$dir is owned by uid ${owner% *}, not by root"
      elif ((8#${owner#* } & 8#022)); then
        HOME_LINK_ISSUE="$dir is writable by group or others"
      fi
      [[ -z "$HOME_LINK_ISSUE" ]] || return 1
      if [[ "$dir" == / ]]; then dir=""; else dir="${dir%/*}"; dir="${dir:-/}"; fi
    done
  done
  if ! owner="$(stat -c %u -- "$HOME_LINK_REAL" 2>/dev/null)"; then
    HOME_LINK_ISSUE="$HOME_LINK_REAL cannot be read"
    return 1
  elif [[ "$want_uid" != any && "$owner" != "$want_uid" ]]; then
    HOME_LINK_ISSUE="$HOME_LINK_REAL is owned by uid $owner, not uid $want_uid"
    return 1
  fi
}

# Return 0 if $1 matches a bundled template for $2 in template-history.sha256,
# 1 if it does not, or 2 if it cannot be compared.
is_past_lightxdm_template() {
  local file="$1" pathspec hash
  case "$2" in
    .bash_profile) pathspec='dotfiles/.bash_profile' ;;
    .xinitrc) pathspec='dotfiles/.xinitrc*' ;;
    .wayland-session) pathspec='dotfiles/.wayland-session-*' ;;
    autostart/lightxdm-gpg-agent-tty.desktop | */autostart/lightxdm-gpg-agent-tty.desktop) pathspec='dotfiles/lightxdm-gpg-agent-tty.desktop' ;;
    .gpg-agent-*) pathspec='dotfiles/.gpg-agent-*' ;;
    gnome-session-type.conf) pathspec='pam/gnome-session-type.conf' ;;
    *) return 1 ;;
  esac
  [[ -f "$file" && ! -L "$file" ]] || return 1
  [[ -r "$file" ]] || return 2
  hash="$({ sha256sum < "$file"; } 2>/dev/null)" || return 2
  [[ -n "$hash" ]] || return 2
  grep -Fqx -- "${hash%% *}  $pathspec" "$SCRIPT_DIR/dotfiles/template-history.sha256" 2>/dev/null
}

# Hashes of the Polkit rules older lightXDM versions installed at this path (git history of
# polkit/49-nopasswd.rules), pinned so an edit to that file cannot hide a copy users still have.
LIGHTXDM_OLD_POLKIT_HASHES=(
  b40b6310d9bd99611c1954dfbc28a18f3c8a579eacac9deb12b39806dc5ce01e
  dad6a3771ac75a4411fb4bff0a000ac97140b4d62b99919ea167c02a10f39aa6
  4bc421259361fb23b640176b88ea7df8a3c30e841fe38be2c24d48d5132f6262
  b6073bfb5c36b1df6f03a7e274646e4a2d71dcb5467855a0a4641b8a30c2dad4
  d7e2e00acab61ca5c7d081f86705d699fa81b4da85c6d4e8bdfc88cda1234fc2
  154c72602e1e8667b94446a2370dadff5f8328534572965f48788c76272fb43f
  5f0b2207f050dd9f56f748c54cb2956abbc894f5bb85aecc47cdbee230316b2a
)

# True for a regular file equal to any rule an older lightXDM version installed.
# Return 2 if hashing fails so a failed probe cannot authorize a first install.
is_lightxdm_polkit_rule() {
  local path="$1" hash old
  [[ -f "$path" && ! -L "$path" && -r "$path" ]] || return 1
  hash="$(sha256sum < "$path")" || return 2
  hash="${hash%% *}"
  for old in "${LIGHTXDM_OLD_POLKIT_HASHES[@]}"; do
    [[ "$hash" == "$old" ]] && return 0
  done
  return 1
}

# Refuse links in the directories leading to a system state file. The installer
# can use sudo to inspect a link hidden inside an unsearchable directory.
check_state_file_parents() {
  local dir="$1" use_sudo="${2:-0}" parent
  [[ "$dir" == /* ]] || dir="./$dir"
  while [[ "$dir" == */* ]]; do
    dir="${dir%/*}"
    [[ -n "$dir" ]] || break
    parent="${dir%/*}"
    if [[ -L "$dir" ]] || { [[ $use_sudo -eq 1 && ! -x "${parent:-/}" ]] && sudo test -L "$dir"; }; then
      log "ERROR: $dir is a symlink; lightXDM ignores symlinked state directories."
      return 1
    fi
  done
}

MACHINE_OWNER_FILE="${MACHINE_OWNER_FILE:-/etc/lightxdm/owner-uid}"
# Keep tests of login-mode changes beside their stand-in owner record.
TTY1_CACHE_DIR=/var/cache/lightxdm
if [[ "${MACHINE_OWNER_FILE%/*}" != /etc/lightxdm ]]; then
  TTY1_CACHE_DIR="${MACHINE_OWNER_FILE%/*}/tty1-cache"
fi

# Read only a root-controlled directory and record. A missing or unreadable record
# never grants access. The installer alone may claim a clean machine.
root_controls_owner_path() {
  local attrs
  [[ ! -L "$1" ]] && attrs="$(stat -c '%u %a' -- "$1")" &&
    [[ "${attrs% *}" == 0 ]] && (( (8#${attrs#* } & 022) == 0 ))
}

inspect_machine_owner() {
  local dir="${MACHINE_OWNER_FILE%/*}" entry name uid lines=()
  MACHINE_OWNER_UID=""
  if [[ -L "$dir" || ( -e "$dir" && ! -d "$dir" ) ]] ||
    { [[ -d "$dir" ]] && ! root_controls_owner_path "$dir"; }; then
    OWNER_NOTE="Unsafe machine login owner directory $dir. It must be a real directory controlled by root."
  elif [[ -L "$MACHINE_OWNER_FILE" || ( -e "$MACHINE_OWNER_FILE" && ! -f "$MACHINE_OWNER_FILE" ) ]] ||
    { [[ -f "$MACHINE_OWNER_FILE" ]] && ! root_controls_owner_path "$MACHINE_OWNER_FILE"; }; then
    OWNER_NOTE="Unsafe machine login owner record $MACHINE_OWNER_FILE. It must be a regular file controlled by root."
  elif [[ ( -f "$MACHINE_OWNER_FILE" && ! -r "$MACHINE_OWNER_FILE" ) || ( -d "$dir" && ! -x "$dir" ) ||
    ( ! -d "$dir" && ! -x "${dir%/*}/" ) ]]; then
    MACHINE_OWNER_UID=unknown
    OWNER_NOTE="Machine login owner: unknown (needs root to inspect $MACHINE_OWNER_FILE)."
  elif [[ -f "$MACHINE_OWNER_FILE" ]]; then
    if mapfile -t lines <"$MACHINE_OWNER_FILE" &&
      [[ ${#lines[@]} -eq 1 && ${lines[0]} =~ ^[1-9][0-9]*$ ]]; then
      MACHINE_OWNER_UID="${lines[0]}"
      OWNER_NOTE="Machine login owner: UID $MACHINE_OWNER_UID"
      if [[ "${1:-}" != --uid-only ]] && entry="$(getent passwd "$MACHINE_OWNER_UID" 2>/dev/null)" &&
        IFS=: read -r name _ uid _ <<<"$entry" && [[ "$uid" == "$MACHINE_OWNER_UID" && -n "$name" ]]; then
        OWNER_NOTE+=" ($name)"
      fi
      OWNER_NOTE+="."
    else
      OWNER_NOTE="Cannot read a single non-root UID from $MACHINE_OWNER_FILE."
    fi
  else
    MACHINE_OWNER_UID=none
    OWNER_NOTE="Machine login owner: unassigned. To adopt the shared configuration, run sudo $(script_cmd install.sh) --set-owner <user>."
  fi
}

# Use the invoking UID under sudo for commands without a target home. Direct root
# can administer the recorded account. An ordinary user's sudo environment is irrelevant.
login_actor_uid() {
  if [[ $EUID -ne 0 ]]; then
    printf '%s\n' "$EUID"
  elif [[ -n "${SUDO_UID:-}" ]]; then
    printf '%s\n' "$SUDO_UID"
  elif [[ -n "${SUDO_USER:-}" ]]; then
    id -u -- "$SUDO_USER"
  else
    printf '0\n'
  fi
}

# Hold the lock file exclusively from planning through publication. Only root and the machine
# login owner can open it: whoever can open a file can hold its lock and keep the others waiting.
# A login-mode helper receives the same open file description on stdin across sudo. flock on
# that description keeps the existing lock and also checks a direct caller's fd.
lock_machine_owner() {
  local dir="${MACHINE_OWNER_FILE%/*}" file="${MACHINE_OWNER_FILE%/*}/lock" rc=0
  if [[ -d "$dir" ]] && root_controls_owner_path "$dir" &&
    { [[ -e "$file" ]] || (umask 077; : >>"$file") 2>/dev/null; } && [[ -r "$file" ]]; then
    if [[ "$file" -ef /dev/stdin ]]; then
      exec {owner_lock_fd}<&0 </dev/null || return 1
    else
      exec {owner_lock_fd}<"$file" || return 1
    fi
    flock -xn "$owner_lock_fd" || rc=$?
    if [[ $rc -eq 0 && "$file" -ef "/dev/fd/$owner_lock_fd" ]]; then
      inspect_machine_owner
      return
    fi
    exec {owner_lock_fd}<&-
    owner_lock_fd=""
    if [[ $rc -eq 1 ]]; then
      log "Machine login configuration is busy. Retry the command."
      return 1
    fi
  fi
  log "Cannot lock the machine login configuration in $dir. Retry the command. If that does not help, run: sudo $(script_cmd install.sh) --set-owner <user>"
  return 1
}

machine_owner_matches() {
  local uid
  [[ "$MACHINE_OWNER_UID" =~ ^[1-9][0-9]*$ ]] || return 1
  for uid in "$@"; do
    [[ "$uid" == "$MACHINE_OWNER_UID" || "$uid" == 0 ]] || return 1
  done
}

# Take the lock for the owner and refuse everybody else. --before-sudo first only refuses: the root run that follows
# takes the lock, and reads a record that only root can read.
require_machine_owner() {
  local before_sudo=0
  if [[ "${1:-}" == --before-sudo ]]; then
    before_sudo=1
    shift
  fi
  inspect_machine_owner
  [[ $before_sudo -eq 0 || "$MACHINE_OWNER_UID" != unknown ]] || return 0
  if machine_owner_matches "$@"; then
    [[ $before_sudo -eq 0 ]] || return 0
    lock_machine_owner || return 1
    machine_owner_matches "$@" && return 0
  fi
  log "$OWNER_NOTE Shared login changes require the owner."
  return 1
}

# Set $1 to the TTY1 unit-file state and $2 to a failure detail. Return success for a usable next boot.
tty1_getty_ready() {
  local unit=getty@tty1.service reply hint="" rc=0
  reply="$(systemctl is-enabled "$unit" 2>/dev/null)" || rc=$?
  # is-enabled exits 1 for a mask that expires at reboot and 4 for a missing unit.
  case "$rc:$reply" in
    0:enabled | 0:static | 0:generated | 0:alias | 0:indirect | [01]:masked-runtime) ;;
    0:enabled-runtime) hint="enabled only for this boot" ;;
    [01]:masked) hint="unmask with: sudo systemctl unmask $unit" ;;
    [01]:disabled) hint="enable with: sudo systemctl enable $unit" ;;
    [014]:not-found | 4:) reply=not-found; hint="unit file is missing" ;;
    *)
      hint="cannot verify next-boot state (systemctl is-enabled returned ${reply:-no state}, exit $rc)"
      reply=unknown
      ;;
  esac
  printf -v "$1" '%s' "$reply"
  printf -v "$2" '%s' "$hint"
  [[ -z "$hint" ]]
}

# Refuse a handover that would leave the next boot without a TTY1 login.
check_tty1_getty() {
  local state="" detail=""
  tty1_getty_ready state detail && return 0
  # --update disables no display manager and never enables autologin.
  if [[ "${1:-0}" == 1 ]]; then
    if [[ "$state" == masked || "$state" == disabled ]]; then
      log "Note: getty@tty1.service is $state; --update leaves it as it is."
    fi
    return 0
  fi
  if [[ "$state" == masked || "$state" == disabled ]]; then
    log "getty@tty1.service is $state; the next boot would have no TTY1 login."
    log "$detail"
  else
    log "getty@tty1.service: $state — $detail"
  fi
  return 1
}

# True when $1 is the exact three-line override.conf older lightXDM versions wrote.
# Releases before 1.0 wrote $TERM expanded: one word, or nothing when TERM was unset.
is_legacy_autologin_override() {
  local file="$1" lines=() exec_re='^ExecStart=-/usr/bin/agetty --autologin [^-[:space:]:][^[:space:]:]* --noclear %I ([$]TERM|[^-[:space:]$][^[:space:]$]*)?$'
  [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 1
  mapfile -t lines <"$file"
  [[ ${#lines[@]} -eq 3 && "${lines[0]}" == "[Service]" && "${lines[1]}" == "ExecStart=" && "${lines[2]}" =~ $exec_re ]]
}

# Print the drop-in that shows the TTY1 prompt at once without waiting for Type=idle. When a later release changes this
# text, is_lightxdm_prompt_dropin has to know the released one as well: it decides about renewal and removal.
tty1_prompt_dropin_text() {
  printf '%s\n' \
    '# lightXDM: show the prompt on TTY1 at once. The default Type=idle holds it back for up to five seconds.' \
    '[Service]' \
    'Type=simple' \
    '# A graphics driver that is still loading would take the picture away.' \
    'ExecStartPre=-/usr/bin/udevadm settle --timeout=5' \
    '# systemd writes its start and stop messages on this console. Hold them back while the login or the desktop has it.' \
    'ExecStartPre=-/usr/bin/busctl --timeout=2 call org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager SetShowStatus s no' \
    'ExecStopPost=-/usr/bin/busctl --timeout=2 call org.freedesktop.systemd1 /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager SetShowStatus s ""'
}

# True when $1 is a regular, non-symlink file with the exact prompt drop-in lightXDM writes.
is_lightxdm_prompt_dropin() {
  local LC_ALL=C file="$1" expected="" got=""
  [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 1
  expected="$(tty1_prompt_dropin_text)"$'\n'
  IFS= read -r -d '' -n "$((${#expected} + 1))" got <"$file" || true
  [[ "$got" == "$expected" ]]
}

# Print a drop-in of folder $1, or of the one for every console beside it, that names the TTY1 start script and stays when
# lightXDM removes its own.
tty1_login_dropin() {
  local file
  for file in "$1"/*.conf "${1%/*}"/getty@.service.d/*.conf; do
    # Any line that is no comment: systemd continues a command on the next line after a backslash.
    if [[ "${file##*/}" != lightxdm-autologin.conf && -f "$file" ]] &&
      LC_ALL=C grep -Eq "^[[:space:]]*([^#;[:space:]].*)?${MACHINE_OWNER_FILE%/*}/tty1-login([[:space:]\\\\\"']|\$)" "$file" 2>/dev/null; then
      printf '%s\n' "$file"
      return 0
    fi
  done
  return 1
}

AUTOLOGIN_EXEC_RE='^[[:space:]]*ExecStart[[:space:]]*=.*([[:space:]]--autologin([[:space:]]+|=)|[[:space:]]-a[[:space:]]+)([^-[:space:]][^[:space:]]*)'

# Show what a switch of the TTY1 login does with its picture files.
preview_tty1_picture() {
  local file login_dropin tty1_login="${MACHINE_OWNER_FILE%/*}/tty1-login"
  login_dropin="$(tty1_login_dropin "$1")" || true
  for file in "$tty1_login" "${MACHINE_OWNER_FILE%/*}"/tty1.issue "$TTY1_CACHE_DIR"; do
    [[ -e "$file" || -L "$file" ]] || continue
    if [[ -n "$login_dropin" ]]; then
      printf 'TTY1 picture: keep %s because %s still uses %s\n' "$file" "$login_dropin" "$tty1_login"
    else
      printf 'TTY1 picture: remove %s\n' "$file"
    fi
  done
}

# Print the account of lightXDM's preset-user drop-in $1: TTY1 asks for its password and not for a user name.
dropin_preset_user() {
  local user=""
  [[ -f "$1" && -r "$1" ]] || return 1
  user="$(sed -n "s|^ExecStart=-/usr/bin/agetty --skip-login \(--login-program [^' ]* \)\{0,1\}-o '-- \([^' ]*\)' .*|\2|p" -- "$1")" && [[ -n "$user" ]] || return 1
  printf '%s\n' "$user"
}

# True when systemd drop-in $1 leaves an autologin ExecStart= active at end of file.
dropin_enables_autologin() {
  local file="$1" line enabled=0 LC_ALL=C
  [[ -f "$file" && -r "$file" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$line" =~ $AUTOLOGIN_EXEC_RE ]]; then
      enabled=1
    elif [[ "$line" =~ ^[[:space:]]*ExecStart[[:space:]]*= ]]; then
      enabled=0
    fi
  done < "$file"
  [[ $enabled -eq 1 ]]
}

shell_cannot_log_in() {
  case "${1##*/}" in
    nologin | false | git-shell) return 0 ;;
    *) return 1 ;;
  esac
}

# Check whether passwd account $1 can be used for TTY1 autologin.
# Return 0 when valid (writing its numeric UID to $3 if given), 1 when the account cannot be used
# (writing the problem phrase to $2), or 2 when getent failed for another reason (writing a Note
# detail to $2).
autologin_account_problem() {
  local LC_ALL=C _aap_user="$1" _aap_out_var="$2" _aap_uid_var="${3:-}"
  local _aap_entry="" _aap_rc=0 _aap_name="" _aap_uid="" _aap_shell=""
  printf -v "$_aap_out_var" ''
  [[ -z "$_aap_uid_var" ]] || printf -v "$_aap_uid_var" ''

  _aap_entry="$(getent passwd "$_aap_user" 2>/dev/null)" || _aap_rc=$?
  if [[ $_aap_rc -ne 0 ]]; then
    if [[ $_aap_rc -eq 2 ]]; then
      printf -v "$_aap_out_var" '%s' "does not exist"
      return 1
    fi
    printf -v "$_aap_out_var" "could not verify autologin account '%s' (getent exited %d)." "$_aap_user" "$_aap_rc"
    return 2
  fi

  _aap_entry="${_aap_entry%%$'\n'*}"
  IFS=: read -r _aap_name _ _aap_uid _ _ _ _aap_shell _ <<<"$_aap_entry" || true

  if [[ -z "$_aap_name" || "$_aap_name" != "$_aap_user" ]]; then
    if [[ -n "$_aap_name" ]]; then
      printf -v "$_aap_out_var" "does not match passwd entry '%s'" "$_aap_name"
    else
      printf -v "$_aap_out_var" '%s' "does not exist"
    fi
    return 1
  fi

  if [[ ! "$_aap_uid" =~ ^[0-9]+$ || "$_aap_uid" =~ ^0+$ ]]; then
    printf -v "$_aap_out_var" '%s' "is root (UID 0)"
    return 1
  fi

  if shell_cannot_log_in "$_aap_shell"; then
    printf -v "$_aap_out_var" "has non-interactive shell '%s'" "$_aap_shell"
    return 1
  fi

  [[ -z "$_aap_uid_var" ]] || printf -v "$_aap_uid_var" '%s' "$_aap_uid"
  return 0
}

# Set JSON_ESCAPED to $1 escaped for a double-quoted JSON string value (without surrounding quotes). A variable, because
# a command substitution would start a process for every value of a report.
json_escape() {
  local s="$1" out="" i ch code LC_ALL=C
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\b'/\\b}"
  s="${s//$'\f'/\\f}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\r'/\\r}"
  s="${s//$'\t'/\\t}"
  if [[ "$s" == *[$'\001'-$'\037']* ]]; then
    for ((i = 0; i < ${#s}; i++)); do
      ch="${s:i:1}"
      if [[ "$ch" == [$'\001'-$'\037'] ]]; then
        printf -v code '%d' "'$ch"
        printf -v ch '\\u%04x' "$code"
      fi
      out+="$ch"
    done
    s="$out"
  fi
  JSON_ESCAPED="$s"
}

json_str() {
  local JSON_ESCAPED=""
  json_escape "$1"
  printf '"%s"' "$JSON_ESCAPED"
}

# Set the array JSON_STRS to the arguments as JSON strings.
json_strs() {
  local JSON_ESCAPED="" item
  JSON_STRS=()
  for item in "$@"; do
    json_escape "$item"
    JSON_STRS+=("\"$JSON_ESCAPED\"")
  done
}

# printf with the format $1 and the other arguments as JSON strings.
json_printf() {
  local JSON_STRS=()
  json_strs "${@:2}"
  # shellcheck disable=SC2059  # the caller's format
  printf "$1" "${JSON_STRS[@]}"
}

# The same for one value, which is null when it is empty.
json_printf_or_null() {
  if [[ -n "$2" ]]; then
    json_printf "$1" "$2"
  else
    # shellcheck disable=SC2059  # the caller's format
    printf "$1" null
  fi
}

# Callers pass an empty string for JSON null.
json_str_or_null() {
  if [[ -n "${1-}" ]]; then
    json_str "$1"
  else
    printf 'null'
  fi
}

# Print the arguments as a JSON array of strings, without a trailing newline.
json_string_array() {
  local first=1 item
  printf '['
  for item in "$@"; do
    [[ $first -eq 1 ]] || printf ', '
    first=0
    json_str "$item"
  done
  printf ']'
}

# Uninstall and autologin print bare arrays. The installer supplies its property printer.
print_json_string_array() {
  json_string_array "$@"
}

# Print the command that the package installs for bundled script $1 (with --update as $2: for install.sh --update), and
# fail for any other copy, which has none.
packaged_cmd() {
  local name
  [[ "$SCRIPT_DIR" == /usr/share/lightxdm ]] || return 1
  case "$*" in
    "install.sh --update") name=lightxdm-update ;;
    install.sh | uninstall.sh) name="lightxdm-${1%.sh}" ;;
    enable-autologin.sh) name=lightxdm-autologin ;;
    *) return 1 ;;
  esac
  [[ -x "/usr/bin/$name" ]] && printf '%s' "$name"
}

# Print how to run bundled script $1 from any directory: the package's command, else bash and the shell-escaped path.
# --update as $2 asks for install.sh --update, which is a command of its own in the package.
script_cmd() {
  packaged_cmd "$@" || LC_ALL=C.UTF-8 printf 'bash %q%s' "$SCRIPT_DIR/$1" "${2:+ $2}"
}

# Refuse a wrong command line with one line. $1 is the error, the rest names the command as for script_cmd.
option_error() {
  log "${1%.}. See $(script_cmd "${@:2}") --help"
  exit 1
}

# Print the path of guide docs/$1: beside the script in a checkout, else where the package installs it
doc_path() {
  local d="$SCRIPT_DIR/docs"
  [[ -d $d ]] || d=/usr/share/doc/lightxdm/docs
  printf '%s/%s' "$d" "$1"
}

# Check for root privileges
check_root() {
  if [[ $EUID -eq 0 ]]; then
    log "Do not run this script as root. Please run as a regular user."
    exit 1
  fi
  if ! command -v sudo >/dev/null; then
    log "sudo is required but not installed. Please install sudo and re-run."
    log "Install it as root, then re-run: su -c 'pacman -S sudo'"
    exit 1
  fi
}

# True when this run can start itself again through sudo: a person at a terminal can type the password, and no variable
# of theirs names another target, because sudo would drop it. The scripts' own defaults are not exported. With SUDO_USER
# set, sudo has already started this run for an account other than root and would ask again without end.
can_restart_with_sudo() {
  local name
  [[ -t 0 && -t 2 && -z "${SUDO_USER:-}" ]] && command -v sudo >/dev/null || return 1
  for name in TARGET_HOME MACHINE_OWNER_FILE LOGIN_FILE PAM_KEYRING_STATE PAM_LOGIN_BASE_STATE GNOME_SESSION_TYPE_DEST \
    DM_STATE_FILE DISPLAY_MANAGER_LINK POLKIT_RULE OVERRIDE_DIR SYSTEMD_UNIT_DIRS SYSTEMD_RUN_DIR INITCPIO_ROOT \
    DISK_PASSWORD_RESULT_FILE; do
    [[ "${!name@a}" != *x* ]] || return 1
  done
}

# Replace this run by bundled script $1 with the arguments $2... as root.
restart_with_sudo() {
  local name restart_cmd=(bash "$SCRIPT_DIR/$1")
  ! name="$(packaged_cmd "$1")" || restart_cmd=("$name")
  log "This needs root, so it starts again through sudo."
  exec sudo -- "${restart_cmd[@]}" "${@:2}"
}

# Run awk checks on a pam.d stream. parse_rule() joins continuations and sets type, control
# and the module basename for auth/session rules. The walker also needs full controls and paths.
pam_rules_awk() {
  local rules="$1"
  shift
  LC_ALL=C awk "$@" '
    function parse_rule() {
      sub(/#.*/, "")
      sub(/[[:space:]]+$/, "")
      $0 = continued $0
      # libpam reads the backslash at the end of a line as a space.
      if (sub(/\\$/, " ")) { continued = $0; return 0 }
      continued = ""

      sub(/^[[:space:]]+/, "")
      type = tolower($1)
      control = module = target = path = rest = ""
      if (type == "@include") { target = $2; return NF >= 2 }
      sub(/^-/, "", type)
      if ((type != "auth" && type != "session" && !(walk && type == "account")) || NF < 3) return 0
      if ($2 ~ /^\[/) {
        if (!match($0, /^[^[:space:]]+[[:space:]]+\[[^]]*\][[:space:]]+/)) return 0
        control = substr($0, 1, RLENGTH)
        sub(/^[^[]+/, "", control)
        sub(/[[:space:]]+$/, "", control)
        $0 = substr($0, RLENGTH + 1)
        path = $1
        rest = $0
        sub(/^[^[:space:]]+[[:space:]]*/, "", rest)
        if (!walk) {
          if (control == "[]") return 0
          control = "[]"
        }
      } else {
        control = tolower($2)
        if (control == "include" || control == "substack") { target = $3; return 1 }
        if (control !~ /^(required|requisite|sufficient|optional)$/) return 0
        path = $3
        rest = $0
        sub(/^[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]*/, "", rest)
      }
      gsub(/[[:space:]]+/, " ", rest)
      module = path
      sub(/^.*\//, "", module)
      return 1
    }
    function is_keyring(name) {
      return name == "pam_gnome_keyring.so" || name == "pam_kwallet5.so"
    }
    function is_disk_password() {
      return module == "pam_systemd_loadkey.so" ||
        (module == "pam_exec.so" && rest == "quiet type=auth /usr/bin/keyctl purge -s user cryptsetup")
    }
  '"$rules"
}

# Match either keyring by default, or restrict the match to module $1 and rule type $2.
pam_has_keyring_rule() {
  pam_rules_awk '
    !found && parse_rule() && (want_type == "" || type == want_type) &&
      (want_module == "" ? is_keyring(module) : module == want_module) { found = 1 }
    END { exit !found }
  ' -v want_module="${1:-}" -v want_type="${2:-}"
}

# Print "empty" or "missing an active authentication rule" when a pam.d stream lacks an
# authentication rule independent of the keyring and disk password lines, whatever their control; print nothing when valid.
pam_auth_stack_problem() {
  pam_rules_awk '
    !found && parse_rule() {
      if (type == "@include" || (type == "auth" && !is_keyring(module) && !is_disk_password())) found = 1
    }
    END { if (!found) print (NR ? "missing an active authentication rule" : "empty") }
  '
}

# State of the rollback copy --pam-only --take-pacnew keeps at ${LOGIN_FILE}.lightxdm-pre-pacnew, read without sudo:
# absent, regular, symlink, not-regular, or unknown-needs-root when the directory cannot be searched.
pacnew_rollback_copy_state() {
  local copy="${LOGIN_FILE}.lightxdm-pre-pacnew" dir
  local state=absent
  dir="${LOGIN_FILE%/*}"
  [[ "$LOGIN_FILE" == */* ]] || dir=.
  if [[ -L "$copy" ]]; then
    state=symlink
  elif [[ -f "$copy" ]]; then
    state=regular
  elif [[ -e "$copy" ]]; then
    state=not-regular
  elif [[ -e "$dir" && ! -x "$dir" ]]; then
    state=unknown-needs-root
  fi
  printf '%s\n' "$state"
}

# Earlier rollback copies a failed --take-pacnew restore left beside LOGIN_FILE, one path per line.
pacnew_rollback_prev_copies() {
  local dir="${LOGIN_FILE%/*}" path
  [[ "$LOGIN_FILE" == */* ]] || dir=.
  for path in "$dir"/.lightxdm-pre-pacnew-prev.*; do
    if [[ -e "$path" || -L "$path" ]]; then
      printf '%s\n' "$path"
    fi
  done
}

# Print the visible type error for a state file whose links are checked separately.
state_file_type_problem() {
  local file="$1" dir
  set_parent_dir dir "$file"
  if [[ -e "$dir" && ! -d "$dir" ]]; then
    printf '%s is not a directory\n' "$dir"
  elif [[ ! -L "$file" && -e "$file" && ! -f "$file" ]]; then
    printf '%s is not a regular file\n' "$file"
  else
    return 1
  fi
}

# Publish a complete edit or restore a backup at LOGIN_FILE. The installer passes sudo for
# access to the PAM directory. Uninstall also restores missing files and replaces dangling links.
publish_login_pam_file() (
  local action="$1" source_file="$2" target="$LOGIN_FILE" staged
  local elevate=("${@:3}")
  if [[ "$action" != restore || -e "$LOGIN_FILE" ]]; then
    # The dot keeps a newline at the end of the path.
    target="$("${elevate[@]}" readlink -en -- "$LOGIN_FILE" && printf .)" || return 1
    target="${target%.}"
    "${elevate[@]}" test -f "$target" || return 1
  elif [[ "$target" != */* ]]; then
    target="./$target"
  fi
  staged="$("${elevate[@]}" mktemp -- "${target%/*}/.lightxdm-login.XXXXXX")" || return 1
  trap '"${elevate[@]}" rm -f -- "$staged"' EXIT
  if [[ "$action" == restore ]]; then
    "${elevate[@]}" cp -p -- "$source_file" "$staged" || return 1
  else
    "${elevate[@]}" tee -- "$staged" < "$source_file" > /dev/null || return 1
    "${elevate[@]}" cp --attributes-only --preserve=mode,ownership -- "$target" "$staged" || return 1
  fi
  "${elevate[@]}" mv -Tf -- "$staged" "$target" || return 1
  trap - EXIT
)

# Save the edited file $1 as $1.lightxdm-edited with its mode and timestamps. The same bytes are saved once; an earlier
# copy gets a number. A unique temporary name protects drafts beside the copy until the rename.
# The remaining arguments are the command that gives access to the folder, if one is needed.
save_edited_system_file() {
  local file="$1" copy="$1.lightxdm-edited" elevate=("${@:2}") new
  if [[ -f "$copy" && ! -L "$copy" ]] && "${elevate[@]}" cmp -s -- "$file" "$copy"; then
    return 0
  fi
  new="$("${elevate[@]}" mktemp -- "$copy.XXXXXX")" || return 1
  if ! "${elevate[@]}" cp -PT --preserve=mode,timestamps -- "$file" "$new" ||
    ! "${elevate[@]}" mv -T --backup=numbered -- "$new" "$copy"; then
    "${elevate[@]}" rm -f -- "$new"
    return 1
  fi
}

# Only service names from the display-manager record are passed to systemctl: lib/display-managers.sh and
# load_dm_state_records (lib/uninstall-display-managers.sh) both judge them here.
valid_dm_unit() {
  local LC_ALL=C
  [[ "$1" == ?*.service && "$1" != -* && "$1" != *[!a-zA-Z0-9:_.@\\-]* ]]
}

# Return 0 (printing "current" when it matches the bundled copy) if the installed TTY1 start script
# matches a shipped version of lib/tty1-login.sh (either picture); return 1 when missing or edited.
tty1_login_matches_template() {
  local file="${1:-${TTY1_LOGIN:-${MACHINE_OWNER_FILE%/*}/tty1-login}}" arch_sum tux_sum
  [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 1
  # The installed picture can differ from the shipped default, Tux through v1.6.0 and Arch since then.
  arch_sum="$(sed 's/^picture=tux$/picture=arch/' "$file" | sha256sum)"
  [[ "$arch_sum" != "$(sha256sum <"$SCRIPT_DIR/lib/tty1-login.sh")" ]] || { echo current; return 0; }
  tux_sum="$(sed 's/^picture=arch$/picture=tux/' "$file" | sha256sum)"
  grep -Fqx -e "${arch_sum%% *}  lib/tty1-login.sh" -e "${tux_sum%% *}  lib/tty1-login.sh" \
    "$SCRIPT_DIR/dotfiles/template-history.sha256" 2>/dev/null
}
