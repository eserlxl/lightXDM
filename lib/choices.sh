#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/choices.sh: install-choices persistence, .pacnew tracking and --update arguments

# Where a finished install keeps the choices that --update reuses
install_choices_file() {
  user_state_file install-choices
}
# Where a live install or --update marks itself in progress until it finishes
install_pending_file() {
  user_state_file install-pending
}
install_choices_readable() {
  local file="$1"
  state_path_is_safe "$file" && [[ -f "$file" && ! -L "$file" && -r "$file" ]]
}
# shellcheck disable=SC2034
read_install_pending() {
  local file="${1:-$(install_pending_file)}" line
  INSTALL_PENDING_DE=""
  INSTALL_PENDING_UPDATE=""
  INSTALL_PENDING_STARTED=""
  install_choices_readable "$file" || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      de=*)
        INSTALL_PENDING_DE="${line#de=}"
        is_valid_de_id "$INSTALL_PENDING_DE" || INSTALL_PENDING_DE=""
        ;;
      update=0) INSTALL_PENDING_UPDATE=0 ;;
      update=1) INSTALL_PENDING_UPDATE=1 ;;
      update=*) INSTALL_PENDING_UPDATE="" ;;
      started=*)
        INSTALL_PENDING_STARTED="${line#started=}"
        if [[ -z "$INSTALL_PENDING_STARTED" || "$INSTALL_PENDING_STARTED" == *[!0123456789]* ]]; then
          INSTALL_PENDING_STARTED=""
        fi
        ;;
    esac
  done <"$file"
}
# Older choices can come from a previous system. Newer ones mean the install finished but left its marker behind.
first_install_stopped() {
  local file choices
  file="$(install_pending_file)"
  install_choices_readable "$file" && grep -qx first=1 -- "$file" || return 1
  choices="$(install_choices_file)"
  ! install_choices_readable "$choices" || [[ ! "$choices" -nt "$file" ]]
}
# Print the install command for desktop id ($2) using install command ($1), adding --no-packages for custom ids.
install_de_command() {
  local install_cmd="$1" de="$2"
  if is_builtin_de_id "$de"; then
    printf '%s --de %s\n' "$install_cmd" "$de"
  else
    printf '%s --no-packages --de %s\n' "$install_cmd" "$de"
  fi
}
# Print the install command that keeps the saved install choices using install command ($1),
# adding --no-packages for a custom id when missing, or fall back to install_de_command ($1, $2).
saved_install_command() {
  local install_cmd="$1" saved_de="$2" args_output="" args_text="" arg="" has_no_packages=0 cmd_de=""
  local -a args=()
  if args_output="$(
    (
      shared_login=0 saved_install_args 1
    ) 2>/dev/null
  )" && [[ -n "$args_output" ]]; then
    mapfile -t args <<<"$args_output"
    for arg in "${args[@]}"; do
      if [[ "$arg" == --no-packages ]]; then
        has_no_packages=1
        break
      fi
    done
    cmd_de="$saved_de"
    if [[ ${#args[@]} -ge 2 && "${args[0]}" == --de && -n "${args[1]}" ]]; then
      cmd_de="${args[1]}"
    fi
    if [[ $has_no_packages -eq 0 ]] && ! is_builtin_de_id "$cmd_de"; then
      if [[ ${#args[@]} -ge 2 && "${args[0]}" == --de ]]; then
        args=("${args[@]:0:2}" --no-packages "${args[@]:2}")
      else
        args+=(--no-packages)
      fi
    fi
    printf -v args_text ' %q' "${args[@]}"
    printf '%s%s\n' "$install_cmd" "$args_text"
  else
    install_de_command "$install_cmd" "$saved_de"
  fi
}
# Record an in-progress install or --update for desktop id ($1) and update flag ($2: 0 or 1).
# Best-effort: logs WARNING and returns 0 on failure so save_install_choices stays the only hard stop.
write_install_pending() {
  local file dir content started update=0 first="" tmp=""
  [[ "${2:-0}" == 1 ]] && update=1
  # It stays the first install until one ends, however often it is repeated.
  # shellcheck disable=SC2154  # claim_owner is main's local
  { [[ "${claim_owner:-0}" -ne 1 ]] && ! first_install_stopped; } || first=$'first=1\n'
  file="$(install_pending_file)"
  dir="${file%/*}"
  printf -v started '%(%s)T' -1
  printf -v content 'de=%s\nupdate=%s\nstarted=%s\n%s' "$1" "$update" "$started" "$first"
  if ! { state_path_is_safe "$file" && ensure_user_state_dir "$dir" && state_path_is_safe "$file" &&
    tmp="$(mktemp "$dir/.install-pending.XXXXXX")" &&
    printf '%s' "$content" >"$tmp" && chmod 644 -- "$tmp" && mv -Tf -- "$tmp" "$file"; } 2>/dev/null; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" 2>/dev/null || true
    log "WARNING: Could not record in-progress install state in $file."
    return 0
  fi
  remember_state_home "$dir" || true
}
# shellcheck disable=SC2034
read_install_choices() {
  local file="${1:-$(install_choices_file)}" line
  SAVED_CHOICES_DE=""
  SAVED_CHOICES_NO_PACKAGES=""
  SAVED_CHOICES_PACKAGES=""
  SAVED_CHOICES_KEYRING=""
  SAVED_CHOICES_NO_KEYRING=""
  SAVED_CHOICES_GNOME_SESSION_TYPE=0
  install_choices_readable "$file" || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      de=*)
        # A corrupted id reads as no saved desktop, as an unknown keyring= does.
        SAVED_CHOICES_DE="${line#de=}"
        is_valid_de_id "$SAVED_CHOICES_DE" || SAVED_CHOICES_DE=""
        ;;
      no_packages=1) SAVED_CHOICES_NO_PACKAGES=1 ;;
      no_packages=0) SAVED_CHOICES_NO_PACKAGES=0 ;;
      packages=*) SAVED_CHOICES_PACKAGES="${line#packages=}" ;;
      keyring=gnome | keyring=kwallet) SAVED_CHOICES_KEYRING="${line#keyring=}" ;;
      keyring=*) SAVED_CHOICES_KEYRING="" ;;
      no_keyring=1) SAVED_CHOICES_NO_KEYRING=1 ;;
      no_keyring=0) SAVED_CHOICES_NO_KEYRING=0 ;;
      no_keyring=*) SAVED_CHOICES_NO_KEYRING="" ;;
      gnome_session_type=1) SAVED_CHOICES_GNOME_SESSION_TYPE=1 ;;
      gnome_session_type=*) SAVED_CHOICES_GNOME_SESSION_TYPE=0 ;;
    esac
  done <"$file"
}
# Save the desktop id ($1), --no-packages ($2), keyring backend ($3), --no-keyring ($4),
# requested packages (the rest), and any custom GNOME session-type requirement for --update.
save_install_choices() {
  local file dir content tmp=""
  file="$(install_choices_file)"
  dir="${file%/*}"
  printf -v content 'de=%s\nno_packages=%s\n' "$1" "$2"
  if [[ $# -gt 4 ]]; then
    content+="packages=${*:5}"$'\n'
  fi
  [[ -z "${3:-}" ]] || content+="keyring=$3"$'\n'
  [[ -z "${4:-}" ]] || content+="no_keyring=$4"$'\n'
  if ! is_builtin_de_id "$1" && needs_gnome_session_type "$1"; then
    content+=$'gnome_session_type=1\n'
  fi
  if ! { state_path_is_safe "$file" && ensure_user_state_dir "$dir" && state_path_is_safe "$file" &&
    tmp="$(mktemp "$dir/.install-choices.XXXXXX")" &&
    printf '%s' "$content" >"$tmp" && chmod 644 -- "$tmp" && mv -Tf -- "$tmp" "$file"; } 2>/dev/null; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" 2>/dev/null || true
    log "ERROR: Could not save the install choices for --update in $file."
    return 1
  fi
  remember_state_home "$dir"
}
# Update keyring= ($1 when non-empty, else keep existing) and no_keyring= ($2) in install-choices in place.
# When target_de ($3) is given and differs from the saved de=, leave install-choices unchanged with a note.
update_install_choices_keyring() {
  local new_keyring="${1:-}" new_no_keyring="${2:-}" target_de="${3:-}" file
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  local -a saved_pkgs=()
  file="$(install_choices_file)"
  read_install_choices "$file" && [[ -n "$SAVED_CHOICES_DE" ]] || return 0
  if [[ -n "$target_de" && "$target_de" != "$SAVED_CHOICES_DE" ]]; then
    log "Note: leaving saved install choices ($file, de=$SAVED_CHOICES_DE) unchanged because this run targeted $target_de."
    return 0
  fi
  [[ -n "$new_keyring" ]] && SAVED_CHOICES_KEYRING="$new_keyring"
  SAVED_CHOICES_NO_KEYRING="$new_no_keyring"
  if [[ -n "$SAVED_CHOICES_PACKAGES" ]]; then
    read -r -a saved_pkgs <<<"$SAVED_CHOICES_PACKAGES"
  fi
  save_install_choices "$SAVED_CHOICES_DE" "${SAVED_CHOICES_NO_PACKAGES:-0}" "$SAVED_CHOICES_KEYRING" "$SAVED_CHOICES_NO_KEYRING" "${saved_pkgs[@]}"
}
# True when a .pacnew merge replaced $LOGIN_FILE: pacman sees the version its package ships (an
# unmodified backup file), and that version is neither lightXDM's backup of the original nor the
# packaged version lightXDM already put its lines back into after an earlier merge. Removing only
# lightXDM's lines by hand brings back one of those two, which this check leaves alone; but a later
# package upgrade replaces that unmodified file without a .pacnew, and this check cannot tell that from
# a merge (login_pacnew_logged can, from pacman's log). Without a backup there is no proof either way,
# so the answer is no.
login_file_replaced_by_package() {
  local preview="${1:-0}" backup="${LOGIN_FILE}.lightxdm.bak" sum backup_sum base="" owner qii=""
  # A line of lightXDM in it answers without the two slow questions to pacman.
  ! grep -Fxq -f <(printf '%s\n' "$GNOME_PAM_MARKER" "${LIGHTXDM_KEYRING_LINES[@]}" "${LIGHTXDM_DISK_PASSWORD_LINES[@]}") \
    <<<"$(read_pam_file "$LOGIN_FILE" "$preview" 2>/dev/null)" || return 1
  sum="$(set -o pipefail; read_pam_file "$LOGIN_FILE" "$preview" 2>/dev/null | sha256sum)" || return 1
  backup_sum="$(set -o pipefail; read_pam_backup_file "$backup" "$preview" 2>/dev/null | sha256sum)" || return 1
  base="$(read_pam_state_file "$PAM_LOGIN_BASE_STATE" "$preview" 2>/dev/null)" || base=""
  [[ "$sum" != "$backup_sum" && "${sum%% *}" != "$base" ]] || return 1
  owner="$(pacman -Qqo -- "$LOGIN_FILE" 2>/dev/null)" && [[ -n "$owner" ]] || return 1
  if [[ -r "$LOGIN_FILE" ]]; then
    qii="$(LC_ALL=C pacman -Qii -- "$owner" 2>/dev/null)" || qii=""
  elif [[ $preview -eq 0 ]]; then
    qii="$(sudo env LC_ALL=C pacman -Qii -- "$owner" 2>/dev/null)" || qii=""
  else
    return 1
  fi
  grep -Fq -- "$LOGIN_FILE [unmodified]" <<<"$qii"
}

# Print the path of pacman's log.
pacman_log_file() {
  local file="${PACMAN_LOG_FILE:-$(pacman-conf LogFile 2>/dev/null || true)}"
  printf '%s\n' "${file:-/var/log/pacman.log}"
}

# Convert the leading [stamp] of every log line in $1 to epoch seconds. GNU date reads an empty stamp as midnight.
pacman_log_times() (
  set -o pipefail
  export LC_ALL=C
  awk '
    !match($0, /^\[[^]]+\]/) { exit 1 }
    { print substr($0, 2, RLENGTH - 2) }
  ' <<<"$1" | date -f - +%s 2>/dev/null
)

# Tell whether pacman's log shows a .pacnew of $LOGIN_FILE since lightXDM last set its lines there: 0 yes, 1 the
# log reaches back to that time and shows none, but an upgrade, reinstall, downgrade or install of the file's
# package since then that wrote the file, 2 it cannot tell (no regular readable log, no such package change, a
# stamp, time or owner it cannot read, an odd pam-login-base). libalpm logs "warning: <file> installed as
# <file>.pacnew" for each .pacnew it writes, so a merge leaves that line, while an upgrade that replaced an
# unmodified login file (one the user cleaned by hand) leaves none. That upgrade wrote the file just before libalpm
# logged the package change (stamps are whole seconds), so the file's ctime (pacman keeps the package's mtime) lies
# within [stamp - 60, stamp + 1]; a file written at another time came from merging a .pacnew (such as one waiting at
# install time, which lightXDM's pacman hook brings up after the next util-linux transaction) or a hand copy. That
# time is the later of the backup's ctime (cp -p kept the original's mtime) and the mtime of the pam-login-base
# record_login_base writes after each merge it handles. Uses sudo only in a live run ($1 == 0) where that record
# needs root; the backup's and the login file's ctimes need no read access, only a PAM directory the user can search
# (one the user cannot search answers 2).
login_pacnew_logged() {
  local preview="${1:-0}" backup="${LOGIN_FILE}.lightxdm.bak" base="$PAM_LOGIN_BASE_STATE" log_file since
  local base_dir base_time log_time log_times login_time lines owner rc=0 as_root=()
  log_file="$(pacman_log_file)"
  # A FIFO would block --status and --doctor.
  [[ -f "$log_file" && -r "$log_file" ]] || return 2
  # A PAM directory the user cannot search hides the login file's ctime below as well: no answer there.
  [[ -f "$backup" && ! -L "$backup" ]] && since="$(stat -c %Z -- "$backup" 2>/dev/null)" || return 2
  if pam_path_needs_sudo "$base" 1; then
    [[ $preview -eq 0 ]] || return 2
    as_root=(sudo)
  fi
  set_parent_dir base_dir "$base"
  if "${as_root[@]}" test -L "$base_dir" || "${as_root[@]}" test -L "$base"; then
    return 2
  elif "${as_root[@]}" test -f "$base"; then
    base_time="$("${as_root[@]}" stat -c %Y -- "$base" 2>/dev/null)" || return 2
    (( base_time <= since )) || since="$base_time"
  elif "${as_root[@]}" test -e "$base"; then
    return 2
  fi
  # The full path keeps out lines such as "installed asciidoc"; -a reads a log with stray binary bytes.
  lines="$(LC_ALL=C grep -aF -- "$LOGIN_FILE installed as $LOGIN_FILE.pacnew" "$log_file")" || rc=$?
  [[ $rc -le 1 ]] || return 2
  if [[ -n "$lines" ]]; then
    log_time="$(pacman_log_times "${lines##*$'\n'}")" || return 2
    (( log_time < since )) || return 0
  fi
  log_time="$(pacman_log_times "$(head -n 1 -- "$log_file")")" || return 2
  (( log_time <= since )) || return 2
  owner="$(pacman -Qqo -- "$LOGIN_FILE" 2>/dev/null)" && [[ -n "$owner" ]] || return 2
  login_time="$(stat -c %Z -- "$LOGIN_FILE" 2>/dev/null)" || return 2
  rc=0
  lines="$(LC_ALL=C grep -aF -e "] [ALPM] upgraded $owner (" -e "] [ALPM] reinstalled $owner (" \
    -e "] [ALPM] downgraded $owner (" -e "] [ALPM] installed $owner (" -- "$log_file")" || rc=$?
  [[ $rc -le 1 && -n "$lines" ]] || return 2
  # One unreadable stamp makes the answer unknown even if another transaction matches the window.
  log_times="$(pacman_log_times "$lines")" || return 2
  while IFS= read -r log_time; do
    (( log_time < since || login_time < log_time - 60 || login_time > log_time + 1 )) || return 1
  done <<<"$log_times"
  return 2
}

# Set UPDATE_LOGIN_SUM to the checksum of $LOGIN_FILE when a .pacnew merge replaced it
# (login_file_replaced_by_package), else clear it; fail only when that file cannot be read again.
capture_replaced_login_sum() {
  local preview="${1:-0}" sum
  UPDATE_LOGIN_SUM=""
  login_file_replaced_by_package "$preview" || return 0
  sum="$(set -o pipefail; read_pam_file "$LOGIN_FILE" "$preview" 2>/dev/null | sha256sum)" || return 1
  UPDATE_LOGIN_SUM="${sum%% *}"
}

# --update decides once, before any step changes $LOGIN_FILE, whether a .pacnew merge replaced it;
# only then do lightXDM's missing PAM lines go back in (saved_install_args, configure_gnome_session_type).
# A package change that replaced the file without a .pacnew since lightXDM last set its lines (pacman's
# log reaches back to then, shows no .pacnew, and shows that change logged within a minute after the
# file's ctime) replaced a file the user had cleaned by hand: that stays (login_pacnew_logged).
start_update_run() {
  local preview="${1:-0}"
  UPDATE_RUN=1
  UPDATE_RESTORE_PAM=0
  capture_replaced_login_sum "$preview" || return 1
  if [[ -n "$UPDATE_LOGIN_SUM" ]] && { login_pacnew_logged "$preview" || [[ $? -ne 1 ]]; }; then
    UPDATE_RESTORE_PAM=1
  else
    UPDATE_LOGIN_SUM=""
  fi
}

# Outside --update (install, --pam-only, --fix, --login-mode password), lightXDM's lines can go back
# into a login file a .pacnew merge replaced too, for example when the user follows --update's own
# --pam-only hint. Just before they go in, take that packaged version's checksum for
# record_login_base, and check its state directory while $LOGIN_FILE is still unchanged. pacman's log
# is not read here: the lines go in on request either way, and the record tells a later hand removal
# apart. --update decided this already (start_update_run), and a checksum taken earlier in this run is kept.
prepare_login_base_record() {
  local preview="${1:-0}"
  [[ "${UPDATE_RUN:-0}" != 1 && -z "${UPDATE_LOGIN_SUM:-}" ]] || return 0
  # A plain --dry-run queries no package owner; only the live run records the base.
  [[ $preview -eq 0 ]] || return 0
  capture_replaced_login_sum 0 || return 1
  if [[ -n "$UPDATE_LOGIN_SUM" ]]; then
    ensure_safe_state_dir "$PAM_LOGIN_BASE_STATE" || return 1
  fi
}

# After lightXDM's lines went back into a login file a .pacnew merge replaced, remember that packaged
# version, so a later removal of the lines by hand is not taken for another merge.
record_login_base() {
  [[ -n "${UPDATE_LOGIN_SUM:-}" ]] || return 0
  ensure_safe_state_dir "$PAM_LOGIN_BASE_STATE" || return 1
  if [[ ! -f "$PAM_LOGIN_BASE_STATE" || -L "$PAM_LOGIN_BASE_STATE" || ! -r "$PAM_LOGIN_BASE_STATE" ||
    "$(stat -c %a -- "$PAM_LOGIN_BASE_STATE" 2>/dev/null)" != 644 ||
    "$(cat -- "$PAM_LOGIN_BASE_STATE" 2>/dev/null)" != "$UPDATE_LOGIN_SUM" ]]; then
    printf '%s\n' "$UPDATE_LOGIN_SUM" | publish_pam_state_file "$PAM_LOGIN_BASE_STATE" || return 1
  fi
}
# Print the remedy for state path $1, refused because PATH_ISSUE_AT on it is a symlink: make it a real directory,
# unless $1 lies outside HOME and PATH_ISSUE_AT is $XDG_STATE_HOME or a directory above it. state_path_is_safe walks
# such a path from /, so the link can be a system path the user cannot change, as in check_dotfile_dir_writable.
symlinked_state_remedy() {
  local state="${XDG_STATE_HOME:-}"
  if [[ -n "$state" && "$1" == /* && "$1" != "${HOME%/}/"* && "${state%/}/" == "${PATH_ISSUE_AT%/}/"* ]]; then
    printf '%s\n' "point XDG_STATE_HOME at a directory reached without symlinks"
  else
    printf '%s\n' "make it a real directory"
  fi
}

# Refuse install-choices $1 when lightXDM cannot read it where it is, naming the path at fault with its remedy (for
# $XDG_STATE_HOME or a directory above it the user cannot fix, pointing XDG_STATE_HOME elsewhere):
# a symlinked or non-directory state path, a directory on it lightXDM cannot search, a non-regular file (once the
# state directory can be written, as removing the file needs that) or an unreadable one, and last a state directory
# lightXDM cannot write, where the install the caller asks for could not save the choices either. A missing file, or
# a symlinked one (an install with options replaces it, and a chmod would follow the link), in a writable state
# directory passes, so the caller asks for that install. For a keyring update ($2 supplied), only a record for
# the requested desktop needs a writable directory. An empty desktop matches any saved desktop.
check_install_choices_path() {
  local file="$1" rc=0
  state_path_is_safe "$file" || rc=$?
  if [[ $rc -eq 1 ]]; then
    log "$PATH_ISSUE_AT is a symlink; lightXDM keeps its state only in real directories — $(symlinked_state_remedy "$file"), then re-run."
    return 1
  elif [[ $rc -eq 2 ]]; then
    log "$PATH_ISSUE_AT is not a directory; make it a real directory, then re-run."
    return 1
  fi
  check_dotfile_dir_writable "$file" search || return 1
  if [[ -e "$file" && ! -L "$file" && ! -f "$file" ]]; then
    check_dotfile_dir_writable "$file" || return 1
    log "$file is not a regular file; remove it, then re-run."
    return 1
  fi
  if [[ -f "$file" && ! -L "$file" && ! -r "$file" ]]; then
    perm_fix u+r "$file"
    log "Cannot read $file$PERM_OWNER; fix permissions on $file${PERM_FIX:+ ($PERM_FIX)} and re-run."
    return 1
  fi
  if [[ $# -gt 1 ]]; then
    (
      read_install_choices "$file" &&
        [[ -n "$SAVED_CHOICES_DE" && ( -z "$2" || "$2" == "$SAVED_CHOICES_DE" ) ]]
    ) || return 0
  fi
  check_dotfile_dir_writable "$file"
}

# Print the desktop id saved in install-choices, or fail with the --update guidance.
saved_install_de() {
  local file SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  file="$(install_choices_file)"
  read_install_choices "$file" || true
  if [[ -z "$SAVED_CHOICES_DE" ]]; then
    check_install_choices_path "$file" &&
      log "No saved install choices in $file; run $(script_cmd install.sh) with your options first."
    return 1
  fi
  printf '%s\n' "$SAVED_CHOICES_DE"
}

# Print the options --update re-runs, one per line: the saved desktop and package choice, and the
# keyring backend recorded in $PAM_KEYRING_STATE, else the one the active keyring lines in
# $LOGIN_FILE use. Autologin is never passed.
saved_install_args() {
  local preview="${1:-0}" file de="" no_packages=0 recorded_packages="" no_keyring="" has_gnome=0 has_kwallet=0
  local login_content="" login_readable=0 login_absent=0
  local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""
  file="$(install_choices_file)"
  if read_install_choices "$file"; then
    de="$SAVED_CHOICES_DE"
    [[ -n "$SAVED_CHOICES_NO_PACKAGES" ]] && no_packages="$SAVED_CHOICES_NO_PACKAGES"
    recorded_packages="$SAVED_CHOICES_PACKAGES"
    no_keyring="$SAVED_CHOICES_NO_KEYRING"
  fi
  if [[ -z "$de" ]]; then
    check_install_choices_path "$file" &&
      log "No saved install choices in $file; run $(script_cmd install.sh) with your options first."
    return 1
  fi
  printf '%s\n' --de "$de"
  if [[ $no_packages -eq 1 ]]; then
    printf '%s\n' --no-packages
  fi
  if [[ "${shared_login:-1}" == 0 ]]; then
    # lightXDM 1.1 saved the package list but not --no-keyring, which leaves the keyring's packages out of it. A keyring that
    # was set up on this computer later has its record.
    if [[ "$no_keyring" == 1 || ( -z "$no_keyring$SAVED_CHOICES_KEYRING" && -n "$recorded_packages" && ! -e "$PAM_KEYRING_STATE" &&
      " $recorded_packages " != *" gnome-keyring "* && " $recorded_packages " != *" kwallet-pam "* ) ]]; then
      printf '%s\n' --no-keyring
    elif [[ -n "$SAVED_CHOICES_KEYRING" ]] && ! is_builtin_de_id "$de"; then
      printf '%s\n' --keyring "$SAVED_CHOICES_KEYRING"
    fi
    return 0
  fi
  local record="" backend="" module auth_line session_line builtin_backend=""
  record="$(read_pam_state_file "$PAM_KEYRING_STATE" "$preview" 2>/dev/null)" || record=""
  case "$record" in
    gnome | kwallet) ;;
    *) record="" ;;
  esac
  if [[ "$no_keyring" == 1 ]]; then
    printf '%s\n' --no-keyring
    return 0
  fi
  if login_content="$(read_pam_file "$LOGIN_FILE" "$preview" 2>/dev/null)"; then
    login_readable=1
    if pam_has_keyring_rule pam_gnome_keyring.so <<<"$login_content"; then
      has_gnome=1
    fi
    if pam_has_keyring_rule pam_kwallet5.so <<<"$login_content"; then
      has_kwallet=1
    fi
  else
    # shellcheck disable=SC2034
    local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""
    inspect_login_pam_path "$preview"
    if [[ "$LOGIN_PATH_STATE" == "missing" ]]; then
      login_absent=1
    fi
  fi
  # The record tells keyring lines a .pacnew merge dropped from lines removed with uninstall.sh
  # --keyring-only; installs from before the record fall back to the lines themselves.
  builtin_backend="$(builtin_de_keyring_backend "$de" 2>/dev/null || true)"
  case "$record" in
    gnome | kwallet)
      if [[ -n "$builtin_backend" && "$record" != "$builtin_backend" ]]; then
        log "Warning: $PAM_KEYRING_STATE records $record, which does not match built-in desktop $de ($builtin_backend); ignoring mismatched keyring record."
        record=""
      else
        backend="$record"
      fi
      ;;
  esac
  if [[ -z "$backend" ]]; then
    record=""
    case "$builtin_backend" in
      kwallet)
        [[ $has_kwallet -eq 1 ]] && backend=kwallet
        ;;
      gnome)
        [[ $has_gnome -eq 1 ]] && backend=gnome
        ;;
      *)
        if [[ $has_gnome -eq 1 ]]; then
          backend=gnome
        elif [[ $has_kwallet -eq 1 ]]; then
          backend=kwallet
        fi
        ;;
    esac
  fi
  if [[ -z "$backend" ]]; then
    if [[ $login_readable -eq 1 || $login_absent -eq 1 ]] ||
      { [[ -n "$recorded_packages" && " $recorded_packages " != *" gnome-keyring "* && " $recorded_packages " != *" kwallet-pam "* ]] &&
        ! pam_path_needs_sudo "$PAM_KEYRING_STATE" 1 && [[ ! -f "$PAM_KEYRING_STATE" || -L "$PAM_KEYRING_STATE" ]]; }; then
      printf '%s\n' --no-keyring
    fi
    return 0
  fi
  if [[ "$backend" == kwallet ]]; then
    module=pam_kwallet5.so auth_line="$PAM_KWALLET_AUTH" session_line="$PAM_KWALLET_SESSION"
  else
    module=pam_gnome_keyring.so auth_line="$PAM_GNOME_KEYRING_AUTH" session_line="$PAM_GNOME_KEYRING_SESSION"
  fi
  # A keyring line the user removed or commented out stays that way, even when the other one is still
  # there: only a login file a .pacnew merge replaced lost lightXDM's lines without the user.
  if [[ $login_readable -eq 1 && -n "$(pam_lines_to_add "$module" "$auth_line" "$session_line" "" "$preview")" ]]; then
    if [[ -z "$record" || "${UPDATE_RESTORE_PAM:-0}" != 1 ]]; then
      local hint
      hint="$(pam_restore_hint "$de" "$backend")"
      log "Some or all of lightXDM's $backend keyring lines are not in $LOGIN_FILE (removed or commented out), which has your own edits, so --update leaves it alone. Add them back with $(script_cmd install.sh) $hint, or turn keyring unlock off with $(script_cmd uninstall.sh) --keyring-only."
      printf '%s\n' --no-keyring
      return 0
    fi
    log "lightXDM's $backend keyring lines are missing from $LOGIN_FILE, which a .pacnew merge replaced with the version its package ships; adding them back."
  fi
  if [[ -z "$builtin_backend" ]]; then
    printf '%s\n' --keyring "$backend"
  fi
}
