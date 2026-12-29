#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/uninstall-pam.sh: login PAM rollback

# Return 0 for a match, 1 for different content, or 2 if the comparison fails.
pam_matches_backup_stream() {
  local backup="$1" stream_sum backup_sum last
  stream_sum="$(sha256sum)" || return 2
  backup_sum="$(sha256sum <"$backup")" || return 2
  if [[ "$stream_sum" == "$backup_sum" ]]; then
    return 0
  fi
  last="$(tail -c 1 -- "$backup")" || return 2
  if [[ -n "$last" ]]; then
    backup_sum="$(set -o pipefail; { cat -- "$backup" && printf '\n'; } | sha256sum)" || return 2
    [[ "$stream_sum" == "$backup_sum" ]] && return 0
  fi
  return 1
}

# Set gnome_pam_sed to whole-block deletions and gnome_config_in_use if a reference
# will survive. On failure, gnome_pam_issue names the file that needs review.
plan_gnome_pam_removal() {
  local backup="$1"
  local user_gate_re='^session    \[success=1 default=ignore\] pam_succeed_if\.so quiet user != [abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._][abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]*$'
  local files=() lines=() file i user_gate line delta copies
  local -A original_blocks=() extra_copies=()
  if [[ -f "$backup" && ! -L "$backup" ]]; then
    files+=("$backup")
  fi
  if [[ -f "$LOGIN_FILE" ]]; then
    files+=("$LOGIN_FILE")
  fi
  for file in "${files[@]}"; do
    # If login is missing, the restored backup determines whether the config is still in use.
    gnome_config_in_use=0
    if ! mapfile -t lines < "$file"; then
      gnome_pam_issue="Cannot read $file to check the GNOME PAM block."
      return 1
    fi
    # Count copies added since the backup. A block can repeat an original rule
    # verbatim, in which case its independent copy must survive the edit.
    delta=1
    [[ "$file" != "$backup" ]] || delta=-1
    for line in "${lines[@]}"; do
      [[ -z "$line" ]] || extra_copies["$line"]=$(( ${extra_copies[$line]:-0} + delta ))
    done
    for ((i = 0; i < ${#lines[@]}; i++)); do
      if [[ "${lines[i]}" == "$GNOME_PAM_ENV_LINE" ]]; then
        gnome_config_in_use=1
      fi
      [[ "${lines[i]}" == "$GNOME_PAM_MARKER" ]] || continue
      user_gate="${lines[i+2]-}"
      if [[ "${lines[i+1]-}" != "$GNOME_PAM_TTY_GATE" || ! "$user_gate" =~ $user_gate_re || "${lines[i+3]-}" != "$GNOME_PAM_ENV_LINE" ]]; then
        if [[ "$file" == "$backup" ]]; then
          # A missing login is restored verbatim, including any edits and their config.
          gnome_config_in_use=1
          continue
        fi
        gnome_pam_issue="Edited lightXDM GNOME block in $file at line $((i + 1)). Review the block before uninstalling."
        return 1
      fi
      if [[ "$file" == "$backup" ]]; then
        original_blocks["$user_gate"]=1
      fi
      if [[ -n "${original_blocks[$user_gate]:-}" ]]; then
        gnome_config_in_use=1
      else
        for line in "${lines[@]:i:4}"; do
          copies="${extra_copies[$line]}"
          if [[ $copies -le 0 ]]; then
            gnome_pam_issue="The GNOME block in $file at line $((i + 1)) contains a rule from $backup with no extra copy. Review the block before uninstalling."
            return 1
          fi
          extra_copies["$line"]=$((copies - 1))
        done
        gnome_pam_sed+=(-e "$((i + 1)),$((i + 4))d")
      fi
      i=$((i + 3))
    done
  done
}

# Set keyring_pam_sed to exact-line deletions and keyring_hits to matching lines in
# LOGIN_FILE that the backup lacks. On a probe failure, set keyring_pam_issue and return 1.
plan_keyring_pam_removal() {
  local backup="$1" pam_line hits rc sed_args=() total_hits=0
  keyring_pam_sed=()
  # shellcheck disable=SC2034  # read by preview_uninstall in lib/uninstall-preview.sh
  keyring_hits=0
  keyring_pam_issue=""
  if [[ ! -f "$backup" || -L "$backup" || ! -f "$LOGIN_FILE" ]]; then
    return 0
  fi
  for pam_line in "${LIGHTXDM_KEYRING_LINES[@]}"; do
    rc=0
    hits="$(grep -Fxc -- "$pam_line" "$LOGIN_FILE" 2>/dev/null)" || rc=$?
    if [[ $rc -eq 1 ]]; then
      continue
    elif [[ $rc -ne 0 || ! "$hits" =~ ^[1-9][0-9]*$ ]]; then
      keyring_pam_issue="Cannot check $LOGIN_FILE for lightXDM keyring PAM lines. Review $LOGIN_FILE before uninstalling."
      return 1
    fi
    rc=0
    grep -Fxq -- "$pam_line" "$backup" 2>/dev/null || rc=$?
    if [[ $rc -eq 0 ]]; then
      continue
    elif [[ $rc -eq 1 ]]; then
      pam_line="${pam_line//./\\.}"
      sed_args+=(-e "/^${pam_line//\[/\\[}\$/d")
      total_hits=$((total_hits + hits))
    else
      keyring_pam_issue="Cannot check $backup for lightXDM keyring PAM lines. Review $backup before uninstalling."
      return 1
    fi
  done
  keyring_pam_sed=("${sed_args[@]}")
  # shellcheck disable=SC2034  # read by preview_uninstall in lib/uninstall-preview.sh
  keyring_hits="$total_hits"
}

# Check that a backup restoring a missing or dangling LOGIN_FILE still has an active authentication
# rule. Sets pam_backup_issue and returns 1 when the backup must be reviewed instead of restored.
validate_missing_login_pam_backup() {
  local backup="$1" problem
  pam_backup_issue=""
  if ! problem="$(pam_auth_stack_problem < "$backup")"; then
    pam_backup_issue="Cannot read $backup to validate the PAM backup before restoring $LOGIN_FILE. Review $backup before uninstalling."
    return 1
  fi
  if [[ -n "$problem" ]]; then
    pam_backup_issue="PAM backup $backup is $problem; refusing to restore $LOGIN_FILE from it. Review $backup before uninstalling."
    return 1
  fi
}

# A retry or a full uninstall after --keyring-only still needs the original marker
# as evidence that its block predates installation.
restore_login_pam_backup() {
  local backup="$1" preview="${2:-0}" keep=0 rc=0
  if [[ $preview -eq 1 ]]; then
    grep -Fxq -- "$GNOME_PAM_MARKER" "$backup" 2>/dev/null || rc=$?
  else
    grep -Fxq -- "$GNOME_PAM_MARKER" "$backup" || rc=$?
  fi
  if [[ $rc -eq 0 ]]; then
    keep=1
  elif [[ $rc -ne 1 ]]; then
    [[ $preview -eq 1 ]] || echo "Error: Cannot check $backup for the GNOME PAM marker." >&2
    return 1
  fi
  if [[ $preview -eq 1 ]]; then
    # shellcheck disable=SC2034  # read by preview_uninstall in lib/uninstall-preview.sh
    pam_status="restore-from-backup"
    local action="remove backup"
    if [[ $keep -eq 1 ]]; then
      # shellcheck disable=SC2034  # read by preview_uninstall in lib/uninstall-preview.sh
      pam_keep_backup=true
      action="keep backup as a record of the original GNOME PAM rules"
    fi
    dry_action "Would restore $LOGIN_FILE from backup ($backup) and $action."
  else
    echo "Restoring $LOGIN_FILE from backup..."
    publish_login_pam_file restore "$backup" || return 1
    if [[ $keep -eq 1 ]]; then
      echo "Keeping $backup as a record of the original GNOME PAM rules."
    else
      rm -f -- "$backup"
    fi
  fi
}

# Installs before 2026-11-03 used .lightxde.bak.<epoch>. The oldest one is the original.
login_pam_backup() {
  local backup="${LOGIN_FILE}.lightxdm.bak" oldest_epoch="" old_backup epoch
  if [[ ! -f "$backup" || -L "$backup" ]]; then
    for old_backup in "${LOGIN_FILE}".lightxde.bak.*; do
      epoch="${old_backup##*.lightxde.bak.}"
      if [[ -f "$old_backup" && ! -L "$old_backup" && "$epoch" =~ ^[0-9]+$ ]] && { [[ -z "$oldest_epoch" ]] || ((10#$epoch < 10#$oldest_epoch)); }; then
        oldest_epoch="$epoch"
        backup="$old_backup"
      fi
    done
  fi
  printf '%s\n' "$backup"
}

# Strip managed lines from a private copy and choose between that edit and the exact backup
# before publishing either. A backup without its last newline may match after keyring removal.
restore_login_pam() (
  local backup_file="$1" have_backup=0 edited="$LOGIN_FILE"
  shift
  local pam_sed=("$@")
  if [[ -f "$backup_file" && ! -L "$backup_file" ]]; then
    have_backup=1
  fi
  if [[ ${#pam_sed[@]} -gt 0 ]]; then
    edited="$(mktemp)" || return 1
    trap 'rm -f -- "$edited"' EXIT
    sed "${pam_sed[@]}" -- "$LOGIN_FILE" > "$edited" || return 1
  fi
  if [[ $have_backup -eq 1 ]]; then
    if [[ -e "$LOGIN_FILE" && ! -f "$LOGIN_FILE" ]]; then
      echo "Error: $LOGIN_FILE is not a regular file." >&2
      return 1
    fi
    if [[ ! -e "$LOGIN_FILE" ]]; then
      local pam_backup_issue=""
      if ! validate_missing_login_pam_backup "$backup_file"; then
        echo "Error: $pam_backup_issue" >&2
        return 1
      fi
      restore_login_pam_backup "$backup_file"
      return
    fi
    if pam_matches_backup_stream "$backup_file" < "$edited"; then
      restore_login_pam_backup "$backup_file"
      return
    elif [[ $? -ne 1 ]]; then
      echo "Error: Cannot compare $LOGIN_FILE against $backup_file." >&2
      return 1
    fi
  fi
  if [[ ${#pam_sed[@]} -gt 0 ]]; then
    publish_login_pam_file edit "$edited" || return 1
  fi
  if [[ $have_backup -eq 0 ]]; then
    echo "No $backup_file found; skipping PAM restore."
  elif [[ ${#pam_sed[@]} -eq 0 ]]; then
    echo "No lightXDM PAM lines in $LOGIN_FILE to remove; backup kept for review: $backup_file"
  else
    echo "Removed lightXDM PAM lines from $LOGIN_FILE; backup kept for review: $backup_file"
  fi
)

# Plan the GNOME copy and check each destination before restoring login or consuming its backup.
# Only live rollback needs the list of files to remove.
plan_pam_cleanup() {
  local keyring_only="$1" keep_gnome_config="$2" preview="${3:-0}" target targets=()
  gnome_edit_copy=""
  if [[ $keyring_only -eq 0 ]]; then
    if [[ $keep_gnome_config -eq 0 ]]; then
      targets+=("$GNOME_SESSION_TYPE_DEST")
      if [[ ! -L "$GNOME_SESSION_TYPE_DEST" && -f "$GNOME_SESSION_TYPE_DEST" &&
        ( $preview -eq 0 || -r "$GNOME_SESSION_TYPE_DEST" ) ]] &&
        ! is_past_lightxdm_template "$GNOME_SESSION_TYPE_DEST" gnome-session-type.conf; then
        gnome_edit_copy="$GNOME_SESSION_TYPE_DEST.lightxdm-edited"
      fi
    fi
    # The packaged login version recorded after a .pacnew merge goes with the full rollback.
    targets+=("$PAM_LOGIN_BASE_STATE")
  fi
  # The keyring backend install.sh recorded for --update goes with its lines.
  targets+=("$PAM_KEYRING_STATE")
  # A numbered backup would move a directory out of the way too.
  for target in "${targets[@]}" "$gnome_edit_copy"; do
    [[ ! -L "$target" && -d "$target" ]] || continue
    if [[ $preview -eq 1 && "$target" != "$gnome_edit_copy" ]] && path_needs_sudo "$target"; then
      continue
    fi
    pam_cleanup_issue="$target is a directory. Review this path before uninstalling."
    return 1
  done
  if [[ $preview -eq 0 ]]; then
    pam_cleanup_targets=("${targets[@]}")
  fi
}

uninstall_login_pam() {
  local keyring_only="$1" backup_file="$2" gnome_pam_sed=() gnome_config_in_use=0 gnome_pam_issue=""
  local keyring_pam_sed=() keyring_pam_issue=""
  # shellcheck disable=SC2034  # scoped for plan_keyring_pam_removal (preview reads the count)
  local keyring_hits=0
  local pam_cleanup_targets=() pam_cleanup_issue="" gnome_edit_copy="" target
  if [[ $keyring_only -eq 0 ]] && ! plan_gnome_pam_removal "$backup_file"; then
    echo "Error: $gnome_pam_issue" >&2
    return 1
  fi
  if ! plan_keyring_pam_removal "$backup_file"; then
    echo "Error: $keyring_pam_issue" >&2
    return 1
  fi
  if ! plan_pam_cleanup "$keyring_only" "$gnome_config_in_use"; then
    echo "Error: $pam_cleanup_issue" >&2
    return 1
  fi
  if [[ -n "$gnome_edit_copy" ]]; then
    echo "Saving edited $GNOME_SESSION_TYPE_DEST to $gnome_edit_copy"
    save_edited_system_file "$GNOME_SESSION_TYPE_DEST" || return 1
  fi
  restore_login_pam "$backup_file" "${gnome_pam_sed[@]}" "${keyring_pam_sed[@]}" || return 1
  for target in "${pam_cleanup_targets[@]}"; do
    rm -f -- "$target" || return 1
  done
}

# Without a backup at $1 nothing tells whether lightXDM's exact keyring lines in LOGIN_FILE predate the install, so
# they stay: print a warning that names them, or nothing. $2 is the verb, "keeps" or "would keep" for the preview.
unproven_keyring_lines_warning() {
  local backup="$1" verb="$2" line found=""
  if [[ ! -f "$LOGIN_FILE" || ( -f "$backup" && ! -L "$backup" ) ]]; then
    return 0
  fi
  for line in "${LIGHTXDM_KEYRING_LINES[@]}"; do
    if grep -Fxq -- "$line" "$LOGIN_FILE" 2>/dev/null; then
      found+="${found:+, }'$line'"
    fi
  done
  if [[ -n "$found" ]]; then
    printf 'Warning: %s %s the keyring lines %s: without a backup lightXDM cannot tell whether they were there before; delete them by hand if lightXDM added them.\n' "$LOGIN_FILE" "$verb" "$found"
  fi
}

# machine_login_is_fresh (lib/owner.sh) and shared_login_state_present (uninstall.sh) take the kept backup $1 for shared
# login settings of an unknown owner. The full uninstall and its preview both print this.
kept_login_backup_hint() {
  printf 'While %s exists, a new install leaves the shared login settings alone: compare it with %s, then remove it with: sudo rm -- %q\n' "$1" "$LOGIN_FILE" "$1"
}

warn_remaining_keyring_pam() {
  if [[ -f "$LOGIN_FILE" ]] && pam_has_keyring_rule <"$LOGIN_FILE"; then
    echo "Warning: $LOGIN_FILE still configures PAM keyring unlock (lines lightXDM did not add); remove them by hand if you use autologin." >&2
  fi
}
