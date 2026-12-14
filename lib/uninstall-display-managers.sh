#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/uninstall-display-managers.sh: display-manager rollback

# Validate and load DM_STATE_FILE into the caller's dm_units and dm_records arrays.
# Symlinks (unlinked without reading) and absent paths succeed with empty arrays.
# On failure, sets dm_state_issue for live errors or dry-run preview warnings.
load_dm_state_records() {
  dm_state_issue=""
  dm_units=()
  dm_records=()
  if [[ -L "$DM_STATE_FILE" || ! -e "$DM_STATE_FILE" ]]; then
    return 0
  fi
  if [[ ! -f "$DM_STATE_FILE" ]]; then
    if [[ -d "$DM_STATE_FILE" ]]; then
      dm_state_issue="$DM_STATE_FILE is a directory; expected a regular display manager state file."
    else
      dm_state_issue="$DM_STATE_FILE is not a regular file."
    fi
    return 1
  fi
  if [[ ! -r "$DM_STATE_FILE" ]]; then
    dm_state_issue="Cannot read $DM_STATE_FILE."
    return 1
  fi
  local LC_ALL=C record unit
  while IFS= read -r record || [[ -n "$record" ]]; do
    [[ -n "$record" ]] || continue
    unit="${record%%$'\t'*}"
    # Same service-name check as valid_dm_unit in lib/display-managers.sh.
    if [[ "$unit" != ?*.service || "$unit" == -* || "$unit" == *[!a-zA-Z0-9:_.@\\-]* ]]; then
      dm_units=()
      dm_records=()
      dm_state_issue="Invalid display manager unit name in $DM_STATE_FILE."
      return 1
    fi
    dm_units+=("$unit")
    dm_records+=("$record")
  done < "$DM_STATE_FILE"
}

# Keep the original lines for retries and only pass the unit names to systemctl.
read_dm_records() {
  local dm_state_issue=""
  if ! load_dm_state_records; then
    echo "Error: $dm_state_issue" >&2
    return 1
  fi
}

# Recheck the conditions under which linked_unit_file (lib/display-managers.sh) recorded this target.
valid_dm_link_target() {
  local unit="$1" target="$2" resolved dir
  shift 2
  [[ "$target" == /* && "$target" != *[[:cntrl:]]* && "${target##*/}" == "$unit" &&
    "$unit" != display-manager.service && "$unit" != *@?*.service &&
    -f "$target" && -s "$target" && ! -L "$target" ]] || return 1
  resolved="$(readlink -e -- "$target")" || return 1
  for dir in "$@"; do
    [[ "$target" != "$dir"/* && "$resolved" != "$dir"/* ]] || return 1
  done
}

restore_dm_link() {
  local record="$1" preview="$2" unit="${1%%$'\t'*}" target="${1#*$'\t'}" unit_dirs=() link reason
  [[ "$record" != "$unit" ]] || return 0
  IFS=: read -r -a unit_dirs <<<"${SYSTEMD_UNIT_DIRS:-/etc/systemd/system:/run/systemd/system:/usr/local/lib/systemd/system:/usr/lib/systemd/system}"
  link="${unit_dirs[0]}/$unit"
  if ! valid_dm_link_target "$unit" "$target" "${unit_dirs[@]}"; then
    printf -v reason 'Cannot restore %s from the recorded link target %q' "$unit" "$target"
  elif [[ -L "$link" && "$link" -ef "$target" ]]; then
    return 0
  elif [[ -e "$link" || -L "$link" ]]; then
    reason="Cannot restore $unit because $link is already occupied"
  elif [[ $preview -eq 1 ]]; then
    dry_action "Would link $unit to $target before re-enabling it."
    return 0
  elif systemctl link -- "$target"; then
    return 0
  else
    reason="Could not link $unit to $target"
  fi
  if [[ $preview -eq 1 ]]; then
    dry_warn_out "$reason. Uninstall would keep it recorded for retry."
  else
    echo "$reason. Keeping it recorded for retry." >&2
  fi
  return 1
}

# Print the first unit given that is not a template instance such as ly@tty1.service: a template instance
# never takes display-manager.service, so it is never the display manager kept.
first_non_template_unit() {
  local unit
  for unit in "$@"; do
    [[ "$unit" == *@* ]] || { printf '%s\n' "$unit"; return 0; }
  done
  return 1
}

# Print the enabled unit display-manager.service points at (resolved as install.sh does) unless it is
# one of the units given as arguments: the unit there holds the alias, so no other display manager can be
# enabled next to it. A unit file of its own there is a unit that graphical.target starts
# (Wants=display-manager.service), so it prints display-manager.service: a non-empty regular file (an empty one is
# systemd's mask), or a link to one outside systemd's unit directories, which systemd loads as a linked unit file and
# systemctl enable refuses to replace, whatever its target is named. systemd reads such a link by its target made
# absolute, with the directories on its way resolved (links followed) and its last component kept, as
# display_manager_unit_file in lib/display-managers.sh does, so a relative link (as ln -sr writes) or one through a directory link can leave the
# unit path. One that is the file of a unit given, as found in the unit path, is that unit's own alias, which its
# enable accepts (/lib on Arch, a link back to that file, a hard link). So is one whose raw target, made absolute as
# remove_kept_dangling_alias does, lies in the unit path and is named after a unit systemctl is-enabled reports
# enabled, as systemd 262 does. That test reads the unit's state, as the name fallthrough below does, not the units
# given, so the preview (one unit) and the live run (every recorded unit) judge the link alike.
other_enabled_display_manager() {
  local dm_unit dm_raw dm_target dir unit unit_dirs=() own_unit=0 raw_in_path=0
  if [[ -f "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" ]]; then
    [[ -s "$DISPLAY_MANAGER_LINK" ]] || return 1
    printf '%s\n' display-manager.service
    return 0
  fi
  [[ -L "$DISPLAY_MANAGER_LINK" ]] || return 1
  if [[ -f "$DISPLAY_MANAGER_LINK" && -s "$DISPLAY_MANAGER_LINK" ]] && dm_raw="$(readlink -- "$DISPLAY_MANAGER_LINK")"; then
    [[ "$dm_raw" == /* ]] || dm_raw="${DISPLAY_MANAGER_LINK%/*}/$dm_raw"
    # A target right under / has an empty parent, which readlink fails on with no output: '/<name>' then.
    dm_target="$(readlink -m -- "${dm_raw%/*}")/${dm_raw##*/}"
    mapfile -t unit_dirs < <(systemd-analyze unit-paths 2>/dev/null)
    # Without a unit path to judge by, the link is read by its target's name below.
    [[ ${#unit_dirs[@]} -eq 0 ]] || own_unit=1
    for dir in "${unit_dirs[@]}"; do
      [[ -z "$dir" || "$dm_target" != "$dir"/* ]] || own_unit=0
      [[ -z "$dir" || "$dm_raw" != "$dir"/* ]] || raw_in_path=1
    done
    [[ $own_unit -eq 0 || $raw_in_path -eq 0 ]] ||
      [[ "$(systemctl is-enabled "${dm_raw##*/}" 2>/dev/null || true)" != enabled ]] || own_unit=0
    for unit in "$@"; do
      for dir in "${unit_dirs[@]}"; do
        [[ -n "$dir" && -e "$dir/$unit" ]] || continue
        [[ ! "$DISPLAY_MANAGER_LINK" -ef "$dir/$unit" ]] || own_unit=0
        break
      done
    done
    if [[ $own_unit -eq 1 ]]; then
      printf '%s\n' display-manager.service
      return 0
    fi
  fi
  dm_unit="$(readlink -f -- "$DISPLAY_MANAGER_LINK" 2>/dev/null)" || return 1
  dm_unit="${dm_unit##*/}"
  [[ -n "$dm_unit" && " $* " != *" $dm_unit "* ]] || return 1
  [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == enabled ]] || return 1
  printf '%s\n' "$dm_unit"
}

# Print ENOENT, ELOOP or ENOTDIR when display-manager.service is a link that does not resolve for that reason, the
# errors systemctl enable meets there. stat's message is read in the C locale: uninstall.sh pins none, and
# find -printf %Y reports ENOTDIR as a missing target.
dm_link_errno() {
  local err
  [[ -L "$DISPLAY_MANAGER_LINK" ]] || return 0
  err="$(LC_ALL=C stat -L -- "$DISPLAY_MANAGER_LINK" 2>&1 >/dev/null)" && return 0
  case "$err" in
    *": No such file or directory") echo ENOENT ;;
    *": Too many levels of symbolic links") echo ELOOP ;;
    *": Not a directory") echo ENOTDIR ;;
  esac
}

# systemctl enable keeps a dangling display-manager.service whose target is named after the unit and lies in the unit
# path (systemd-analyze unit-paths), so the unit does not take the alias and an older recorded unit replaces the link
# after it. Remove such a link before unit $1 is re-enabled, unless the unit is masked or gone and so is not re-enabled.
remove_kept_dangling_alias() {
  local unit="$1" target dir
  [[ "$(dm_link_errno)" == ENOENT ]] && target="$(readlink -- "$DISPLAY_MANAGER_LINK")" &&
    [[ "${target##*/}" == "$unit" ]] || return 0
  [[ "$target" == /* ]] || target="${DISPLAY_MANAGER_LINK%/*}/$target"
  while IFS= read -r dir; do
    [[ -n "$dir" && "$target" == "$dir"/* ]] || continue
    case "$(systemctl is-enabled "$unit" 2>/dev/null)" in
      masked | masked-runtime | not-found) ;;
      *) rm -f -- "$DISPLAY_MANAGER_LINK" ;;
    esac
    return 0
  done < <(systemd-analyze unit-paths 2>/dev/null)
}

# Judge what display-manager.service holds when it blocks re-enabling unit $1, for the preview and the live run alike,
# with the recorded units it may keep as the rest of the arguments (the live run passes none). Sets the caller's
# dm_fix to the command that clears the block and dm_why to what is there (empty for a link, which points at
# dm_target), or dm_kept to the recorded unit the link points at when the live run re-enables it (not masked or gone).
# systemctl enable replaces a dangling link (the live run first removes the one it would keep, named after the unit)
# but not one pointing at another existing unit, and removing that link is the fix in every target state: unmasking
# and disabling the target leaves a runtime mask in place and brings back a masked recorded unit. A link that loops or
# whose path passes through a non-directory fails the enable, and removing it is the fix too. A link to /dev/null and
# an empty regular file are systemd's mask. A directory, FIFO, socket or device node there blocks the enable as well,
# and moving it aside to a name with no unit suffix, which systemd ignores, is the fix: as install.sh's move-aside
# remedy does, GNU mv keeps an entry moved aside earlier as .lightxdm-moved.~N~ and -T never moves into a directory.
dm_block_fix() {
  local unit="$1"
  shift
  dm_why="" dm_fix="" dm_target="" dm_kept=""
  if [[ -L "$DISPLAY_MANAGER_LINK" && -e "$DISPLAY_MANAGER_LINK" ]] &&
    dm_target="$(readlink -f -- "$DISPLAY_MANAGER_LINK" 2>/dev/null)"; then
    if [[ "$dm_target" == /dev/null ]]; then
      dm_fix="sudo systemctl unmask display-manager.service"
    elif [[ "${dm_target##*/}" != "$unit" ]]; then
      dm_target="${dm_target##*/}"
      printf -v dm_fix 'sudo rm -- %q' "$DISPLAY_MANAGER_LINK"
      if [[ " $* " == *" $dm_target "* ]]; then
        case "$(systemctl is-enabled "$dm_target" 2>/dev/null || true)" in
          masked | masked-runtime | not-found) ;;
          *) dm_kept="$dm_target" dm_fix="" ;;
        esac
      fi
    fi
  elif [[ -L "$DISPLAY_MANAGER_LINK" ]]; then
    case "$(dm_link_errno)" in
      ELOOP) dm_why="is a symbolic link loop" ;;
      ENOTDIR) dm_why="points through a non-directory" ;;
    esac
    [[ -z "$dm_why" ]] || printf -v dm_fix 'sudo rm -- %q' "$DISPLAY_MANAGER_LINK"
  elif [[ -f "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" && ! -s "$DISPLAY_MANAGER_LINK" ]]; then
    dm_why="is masked by an empty file" dm_fix="sudo systemctl unmask display-manager.service"
  elif [[ -e "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" && ! -f "$DISPLAY_MANAGER_LINK" ]]; then
    dm_why="is not a unit file or link"
    [[ ! -d "$DISPLAY_MANAGER_LINK" ]] || dm_why="is a directory, not a unit file or link"
    printf -v dm_fix 'sudo mv -T --backup=numbered -- %q %q' "$DISPLAY_MANAGER_LINK" "$DISPLAY_MANAGER_LINK.lightxdm-moved"
  fi
}

# Print the warning that names the command moving back a display-manager.service moved aside on install.sh's advice,
# when nothing takes its place: display-manager.service is absent and none of the recorded display managers given, those
# the uninstall re-enables (or, in the preview, would), is other than a template instance, which never takes it. Only a
# non-empty regular file, or a link to one, is such a unit: dm_block_fix moves aside a directory or other node for
# blocking the re-enable, and a dangling link starts nothing.
moved_display_manager_hint() {
  local moved="$DISPLAY_MANAGER_LINK.lightxdm-moved"
  [[ -f "$moved" && -s "$moved" && ! -e "$DISPLAY_MANAGER_LINK" && ! -L "$DISPLAY_MANAGER_LINK" ]] || return 1
  ! first_non_template_unit "$@" >/dev/null || return 1
  printf 'Warning: display-manager.service was moved aside to %s; move it back with: sudo mv -T -- %q %q && sudo systemctl daemon-reload\n' \
    "$moved" "$moved" "$DISPLAY_MANAGER_LINK"
}

# Re-enable display managers disabled by the installer; reads caller-local
# dm_units and dm_records and fills caller-local re_enabled, failed and dm_dir.
reenable_recorded_display_managers() {
  IFS= read -r -d '' dm_dir < <(dirname -z -- "$DM_STATE_FILE") || return 1
  if [[ -L "$DM_STATE_FILE" ]]; then
    rm -f -- "$DM_STATE_FILE"
  elif [[ -f "$DM_STATE_FILE" ]]; then
    local dm_pending=() dm_left=() dm_unit dm_record dm_idx dm_kept
    for ((dm_idx = ${#dm_units[@]} - 1; dm_idx >= 0; dm_idx--)); do
      dm_unit="${dm_units[$dm_idx]}"
      dm_record="${dm_records[$dm_idx]}"
      if restore_dm_link "$dm_record" 0; then
        [[ "$dm_unit" == *@* ]] || remove_kept_dangling_alias "$dm_unit"
        if systemctl enable "$dm_unit"; then
          re_enabled+=("$dm_unit")
          continue
        fi
        # A name-only record can be retired when the unit was removed or masked since install.
        if [[ "$dm_record" == "$dm_unit" ]]; then
          case "$(systemctl is-enabled "$dm_unit" 2>/dev/null)" in
            not-found) echo "Warning: $dm_unit is not installed any more; skipping it." >&2; continue ;;
            masked | masked-runtime) echo "Warning: $dm_unit is masked; unmask it to use it again." >&2; continue ;;
          esac
        fi
      fi
      dm_pending[dm_idx]="$dm_unit"
    done
    # Only one display manager can own display-manager.service: once one is back, or when it already points
    # at another enabled unit (one enabled since install) or is a unit file of its own (a non-empty regular file, or
    # a link to one outside systemd's unit directories; an empty file is a mask and keeps the record), the rest are
    # warnings. A template instance such as ly@tty1 never takes display-manager.service: it is never kept and never
    # skipped, so its failure stays an error.
    dm_kept="$(first_non_template_unit "${re_enabled[@]}")" || true
    if [[ -z "$dm_kept" ]] && first_non_template_unit "${dm_pending[@]}" >/dev/null; then
      dm_kept="$(other_enabled_display_manager "${dm_units[@]}")" || true
    fi
    # Iterate in original record order. A failed linked unit still needs its target, even if another unit is enabled.
    for dm_idx in "${!dm_pending[@]}"; do
      dm_unit="${dm_pending[$dm_idx]}"
      dm_record="${dm_records[$dm_idx]}"
      if [[ -n "$dm_kept" && "$dm_record" == "$dm_unit" && "$dm_unit" != *@* ]]; then
        echo "Warning: $dm_unit not re-enabled: only one display manager can be enabled; kept $dm_kept." >&2
      else
        failed+=("$dm_unit")
        dm_left+=("$dm_record")
      fi
    done
    if [[ ${#failed[@]} -eq 0 ]]; then
      rm -f -- "$DM_STATE_FILE"
    else
      echo "Failed to re-enable display manager(s): ${failed[*]}" >&2
      # Name the fix when display-manager.service blocks a failed unit, as the preview does; a template instance never
      # takes it, and the fix is the same for every other unit, so it is printed once. dm_block_fix gets no recorded
      # unit to keep: one re-enabled would have cleared these failures, so the link's target was not re-enabled either.
      local dm_why dm_fix dm_target
      for dm_unit in "${failed[@]}"; do
        [[ "$dm_unit" != *@* ]] || continue
        dm_block_fix "$dm_unit"
        if [[ -n "$dm_fix" ]]; then
          echo "display-manager.service ${dm_why:-points at $dm_target}, which blocks the re-enable: run '$dm_fix', then run the uninstall again." >&2
          break
        fi
      done
      local dm_tmp=""
      if dm_tmp="$(mktemp "$dm_dir/.disabled-display-managers.XXXXXX")" &&
        printf '%s\n' "${dm_left[@]}" >"$dm_tmp" &&
        chmod 644 -- "$dm_tmp" &&
        mv -Tf -- "$dm_tmp" "$DM_STATE_FILE"; then
        :
      else
        [[ -z "$dm_tmp" ]] || rm -f -- "$dm_tmp" 2>/dev/null || true
        echo "Warning: Could not update $DM_STATE_FILE." >&2
      fi
    fi
  elif [[ -e "$DM_STATE_FILE" ]]; then
    echo "Error: $DM_STATE_FILE is not a regular file." >&2
    return 1
  fi
}
