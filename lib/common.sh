#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/common.sh: Helpers for the lightXDM install and uninstall scripts

# Log a message to the console
log() {
  echo "=> $1" >&2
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
      if entry="$(getent passwd "$MACHINE_OWNER_UID" 2>/dev/null)" &&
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

# Hold the directory exclusively from planning through publication. A login-mode
# helper receives the same open file description on stdin across sudo. flock on
# that description keeps the existing lock and also checks a direct caller's fd.
lock_machine_owner() {
  local dir="${MACHINE_OWNER_FILE%/*}" rc=0
  if [[ -d "$dir" ]] && root_controls_owner_path "$dir"; then
    if [[ "$dir" -ef /dev/stdin ]]; then
      exec {owner_lock_fd}<&0 </dev/null || return 1
    else
      exec {owner_lock_fd}<"$dir" || return 1
    fi
    flock -xn "$owner_lock_fd" || rc=$?
    if [[ $rc -eq 0 && "$dir" -ef "/dev/fd/$owner_lock_fd" ]]; then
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
  log "Cannot lock the machine login configuration in $dir. Retry the command."
  return 1
}

machine_owner_matches() {
  local uid
  [[ "$MACHINE_OWNER_UID" =~ ^[1-9][0-9]*$ ]] || return 1
  for uid in "$@"; do
    [[ "$uid" == "$MACHINE_OWNER_UID" || "$uid" == 0 ]] || return 1
  done
}

require_machine_owner() {
  inspect_machine_owner
  if machine_owner_matches "$@"; then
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

# Print how to run bundled script $1 from any directory: bash and its shell-escaped path
script_cmd() {
  printf 'bash %q' "$SCRIPT_DIR/$1"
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

# Run awk checks on a pam.d stream. parse_rule() joins continuations and sets type, control
# and the module basename for auth/session rules. Include directives have no module.
pam_rules_awk() {
  local rules="$1"
  shift
  LC_ALL=C awk "$@" '
    function parse_rule() {
      sub(/#.*/, "")
      sub(/[[:space:]]+$/, "")
      $0 = continued $0
      if (sub(/\\$/, "")) { continued = $0; return 0 }
      continued = ""

      type = tolower($1)
      control = module = ""
      if (type == "@include") return NF >= 2
      sub(/^-/, "", type)
      if ((type != "auth" && type != "session") || NF < 3) return 0
      if ($2 ~ /^\[/) {
        if (!sub(/^[[:blank:]]*[^[:blank:]]+[[:blank:]]+\[[^]]+\][[:blank:]]+/, "")) return 0
        control = "[]"
        module = $1
      } else {
        control = tolower($2)
        if (control == "include" || control == "substack") return 1
        if (control !~ /^(required|requisite|sufficient|optional)$/) return 0
        module = $3
      }
      sub(/^.*\//, "", module)
      return 1
    }
    function is_keyring(name) {
      return name == "pam_gnome_keyring.so" || name == "pam_kwallet5.so"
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

# Publish a complete edit or restore a backup at LOGIN_FILE. The installer passes sudo for
# access to the PAM directory. Uninstall also restores missing files and replaces dangling links.
publish_login_pam_file() (
  local action="$1" source_file="$2" target="$LOGIN_FILE" staged
  local elevate=("${@:3}")
  if [[ "$action" != restore || -e "$LOGIN_FILE" ]]; then
    IFS= read -r -d '' target < <("${elevate[@]}" readlink -ez -- "$LOGIN_FILE") || return 1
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
