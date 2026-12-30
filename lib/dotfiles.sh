#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/dotfiles.sh: user state, dotfile preservation, installation and pending updates

# Copy $1 to the next unused *.lightxdm-edited path, preserving mode and timestamps. With $2 = 1 only print that path.
save_edited_dotfile_copy() {
  local target="$1" preview="${2:-0}" edited="${1}.lightxdm-edited" n=1
  if [[ -e "$edited" || -L "$edited" ]]; then
    while [[ -e "${edited}.${n}" || -L "${edited}.${n}" ]]; do
      n=$((n + 1))
    done
    edited="${edited}.${n}"
  fi
  if [[ "$preview" == 1 ]]; then
    printf 'Save edited %s to %s\n' "$target" "$edited"
    return 0
  fi
  log "Saving edited $target to $edited"
  if ! cp -P --preserve=mode,timestamps -- "$target" "$edited"; then
    # When the file is gone, another run saved and removed it first, and the copy is that run's.
    [[ ! -e "$target" && ! -L "$target" ]] || rm -f -- "$edited"
    return 1
  fi
}

# Back up a pre-existing dotfile once, or save post-install user edits before overwriting
preserve_dotfile() {
  local target="$1"
  shift
  if ! home_target_parent_is_safe "$target"; then
    log "Refusing unsafe parent directory for $target (lightXDM skips symlinks there)."
    return 1
  fi
  check_dotfile_copyable "$target" || return 1
  local backup="${target}.lightxdm.bak"
  local absent="${target}.lightxdm.absent"
  if [[ ! -e "$target" && ! -L "$target" ]]; then
    if [[ ! -e "$backup" && ! -L "$backup" && ! -e "$absent" && ! -L "$absent" ]]; then
      if [[ "$absent" == */* && ! -d "${absent%/*}" ]]; then
        mkdir -p -- "${absent%/*}" || return 1
      fi
      : > "$absent" || return 1
    fi
    return 0
  fi

  local tmpl target_sum="" recorded_sum=""
  if [[ -f "$target" && ! -L "$target" ]]; then
    target_sum="$(sha256sum < "$target")" || return 1
    for tmpl in "$@"; do
      [[ "$tmpl" -ef "$target" ]] && continue
      if [[ -f "$tmpl" && -r "$tmpl" && "$target_sum" == "$(sha256sum < "$tmpl")" ]]; then
        return 0
      fi
    done
    recorded_sum="$(recorded_dotfile_sum "$target")"
    if [[ -e "$backup" || -L "$backup" || -e "$absent" || -L "$absent" ]]; then
      if [[ -n "$recorded_sum" && "${target_sum%% *}" == "$recorded_sum" ]] && ! is_last_start_script "$target"; then
        return 0
      fi
    fi
    # As in dotfile_match_state, a record wins: an older launcher put back over a newer one is the user's choice.
    if [[ -z "$recorded_sum" || "${target_sum%% *}" == "$recorded_sum" ]] &&
      is_past_lightxdm_template "$target" "$(_home_relpath "$target")"; then
      return 0
    fi
  fi

  if [[ ! -e "$absent" && ! -L "$absent" ]]; then
    if [[ ! -e "$backup" && ! -L "$backup" ]]; then
      log "Backing up $target to $backup"
      cp -P --preserve=mode,timestamps -- "$target" "$backup" || { rm -f -- "$backup"; return 1; }
      return 0
    fi

    if [[ -L "$target" && -L "$backup" ]]; then
      if [[ "$(readlink "$target")" == "$(readlink "$backup")" ]]; then
        return 0
      fi
    elif [[ -f "$target" && ! -L "$target" && -f "$backup" && ! -L "$backup" && -r "$backup" ]]; then
      if [[ "$target_sum" == "$(sha256sum < "$backup")" ]]; then
        return 0
      fi
    fi
  fi

  save_edited_dotfile_copy "$target"
}

# Keep state independent of the working directory. The standalone login guard uses the same rule.
user_state_file() {
  local root="${XDG_STATE_HOME:-}"
  if [[ "$root" != /* || "$root" == *$'\n'* || "$root/" == */../* ]]; then
    root="${HOME%/}/.local/state"
  fi
  printf '%s/lightxdm/%s\n' "$root" "$1"
}

# Resolve the fallback runtime launch counter only when XDG_RUNTIME_DIR passes the same safety rules
# as dotfiles/.bash_profile (absolute, no newline, no symlinked ancestors, owned mode-700 directory,
# and a non-symlink target that is absent or a regular file).
runtime_attempts_file() {
  local raw="${XDG_RUNTIME_DIR:-}" dir file parent mode home="${HOME:-}"
  [[ -n "$raw" && "$raw" == /* && "$raw" != *$'\n'* ]] || return 1
  dir="$raw"
  while [[ "$dir" == */ ]]; do
    dir="${dir%/}"
  done
  [[ -n "$dir" && "$dir" == /* && "$dir/" != */../* && ! -L "$dir" ]] || return 1
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  parent="$dir"
  while [[ -n "$parent" && "$parent" != "$home" ]]; do
    [[ ! -L "$parent" ]] || return 1
    parent="${parent%/*}"
    while [[ "$parent" == */ ]]; do
      parent="${parent%/}"
    done
  done
  [[ -d "$dir" && -O "$dir" && -x "$dir" ]] || return 1
  mode="$(stat -c %a -- "$dir" 2>/dev/null)" || return 1
  [[ "$mode" == "700" ]] || return 1
  file="$dir/lightxdm-startx-attempts"
  [[ ! -L "$file" && ( ! -e "$file" || -f "$file" ) ]] || return 1
  printf '%s\n' "$file"
}

# Print the effective TTY1 crash-guard window in seconds (30-300 from ~/.config/lightxdm/crash-window, else 30).
crash_window_seconds() {
  local window_file="$HOME/.config/lightxdm/crash-window" window_raw=""
  if [[ -n "${HOME:-}" ]] && home_target_parent_is_safe "$window_file" && [[ -f "$window_file" && ! -L "$window_file" ]]; then
    { IFS= read -r window_raw <"$window_file"; } 2>/dev/null || :
    if [[ -n "$window_raw" && ${#window_raw} -le 3 && "$window_raw" != *[!0123456789]* ]] &&
      ((10#$window_raw >= 30 && 10#$window_raw <= 300)); then
      printf '%d\n' "$((10#$window_raw))"
      return 0
    fi
  fi
  printf '30\n'
}

# Count recent TTY1 launch timestamps (within $1 seconds, defaulting to crash_window_seconds)
# across the persistent and safe runtime counters.
recent_launch_attempts_count() {
  local window="${1:-}" persistent runtime_file="" now count=0 file attempt_ts
  local -a files=() attempt_lines=()
  if [[ -z "$window" ]]; then
    window="$(crash_window_seconds)"
  fi
  persistent="$(user_state_file startx-attempts)"
  if state_path_is_safe "$persistent" && [[ -f "$persistent" && ! -L "$persistent" && -r "$persistent" ]]; then
    files+=("$persistent")
  fi
  if runtime_file="$(runtime_attempts_file)" && [[ -f "$runtime_file" && -r "$runtime_file" ]]; then
    files+=("$runtime_file")
  fi
  printf -v now '%(%s)T' -1
  for file in "${files[@]}"; do
    attempt_lines=()
    mapfile -t attempt_lines 2>/dev/null <"$file" || :
    for attempt_ts in "${attempt_lines[@]}"; do
      if [[ -n "$attempt_ts" && ${#attempt_ts} -le 18 && "$attempt_ts" != *[!0123456789]* ]] &&
        ((now - 10#$attempt_ts >= 0 && now - 10#$attempt_ts <= window)); then
        count=$((count + 1))
      fi
    done
  done
  printf '%d\n' "$count"
}

# Succeed when this boot's kernel command line holds the word lightxdm.autostart=0, which makes the TTY1 login hooks
# skip every launch. Reads only the first line and matches whole words exactly as the hooks do.
kernel_autostart_skipped() {
  local cmdline=""
  { read -r cmdline <"${KERNEL_CMDLINE_FILE:-/proc/cmdline}"; } 2>/dev/null || :
  [[ " $cmdline " == *" lightxdm.autostart=0 "* ]]
}

# sudo can clear XDG_STATE_HOME. Keep the location with the target user, independently of the
# machine owner and of whether the default state directory is writable.
remember_state_home() {
  local root="${1%/lightxdm}" record="${HOME%/}/.lightxdm-state-home" tmp="" saved_root=()
  if [[ "$root" == "${HOME%/}/.local/state" ]]; then
    [[ ! -f "$record" || -L "$record" ]] || rm -f -- "$record"
  elif [[ ! -L "$record" && -f "$record" && -r "$record" ]] && mapfile -t -n 2 saved_root <"$record" &&
    [[ ${#saved_root[@]} -eq 1 && "${saved_root[0]}" == "$root" ]]; then
    return 0
  # The record stays 0600 as mktemp creates it, private like the 0700 state directory; no mode change.
  elif ! { tmp="$(mktemp -- "$record.XXXXXX")" &&
    printf '%s\n' "$root" >"$tmp" && mv -Tf -- "$tmp" "$record"; }; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp"
    log "WARNING: Could not save the state location in $record. Supply XDG_STATE_HOME when uninstalling."
  fi
}

# Create the user's lightxdm state directory mode 0700 regardless of umask. Close an existing one, which v1.1.0
# left open: the login file locks this directory, and whoever can open it can hold that lock, so the desktop
# would not start.
ensure_user_state_dir() {
  local dir="$1" parent="${1%/*}"
  if [[ -d "$dir" && ! -L "$dir" ]]; then
    chmod go-rwx -- "$dir" || true
    return 0
  fi
  if [[ -n "$parent" && "$parent" != "$dir" ]]; then
    mkdir -p -- "$parent" || return 1
  fi
  mkdir -m 700 -- "$dir" 2>/dev/null || [[ -d "$dir" && ! -L "$dir" ]]
}

# Where lightXDM keeps the hash of what it last wrote into each home dotfile, so --update can tell
# its own unchanged copy from the user's edit.
dotfile_record_file() {
  user_state_file installed-dotfiles
}

# Print the recorded hash of what lightXDM last wrote into home dotfile $1, if there is one.
recorded_dotfile_sum() {
  local rel file line sum="" LC_ALL=C
  rel="$(_home_relpath "$1")"
  file="$(dotfile_record_file)"
  state_path_is_safe "$file" && [[ -f "$file" && ! -L "$file" && -r "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "${line:66}" == "$rel" && "${line:64:2}" == "  " && "${line:0:64}" =~ ^[0-9a-f]{64}$ ]]; then
      sum="${line:0:64}"
    fi
  done <"$file"
  [[ -z "$sum" ]] || printf '%s\n' "$sum"
}

# Whether $1 holds a script that lightXDM ships or shipped for the home path $2, or one of the user's session templates.
holds_template_text() {
  local tmpl
  ! is_past_lightxdm_template "$1" "$2" || return 0
  for tmpl in "$HOME"/.config/lightxdm/.{xinitrc,wayland-session}-*; do
    # A link to the file itself is no second copy.
    [[ ! -f "$tmpl" || "$tmpl" -ef "$1" ]] || ! cmp -s -- "$1" "$tmpl" || return 0
  done
  return 1
}

# Print the desktop that start script $1 names in its last DESKTOP_SESSION line, nothing when it names none.
start_script_de() {
  LC_ALL=C sed -n "s/^[[:space:]]*export DESKTOP_SESSION=[\"']*\([^\"'[:space:];]*\).*/\1/p" "$1" | tail -n 1
}

# Whether home dotfile $1 is a start script that lightXDM installed from a template of the user that is gone, so that no
# other file has its text. When neither script names a desktop, the session command identifies it.
is_last_start_script() {
  local rel sum file saved_de installed saved
  rel="$(_home_relpath "$1")"
  [[ "$rel" == .xinitrc || "$rel" == .wayland-session ]] && [[ -f "$1" && ! -L "$1" && -r "$1" ]] || return 1
  sum="$(recorded_dotfile_sum "$1")"
  [[ -n "$sum" && "$(sha256sum <"$1")" == "$sum  -" ]] && ! holds_template_text "$1" "$rel" || return 1
  for file in "$1.lightxdm.bak" "$1.lightxdm-edited"*; do
    [[ ! -f "$file" || "$file" -ef "$1" ]] || ! cmp -s -- "$1" "$file" || return 1
  done
  saved_de="$(saved_install_de 2>/dev/null)" || return 0
  file="$HOME/.config/lightxdm/$rel-$saved_de"
  # An empty or unreadable file, a folder or a link to the script in its place says nothing about the script.
  [[ -f "$file" && -r "$file" && -s "$file" && ! "$file" -ef "$1" ]] || return 0
  installed="$(start_script_de "$1")" saved="$(start_script_de "$file")"
  if [[ -z "$installed$saved" ]]; then
    installed=$'\n'"$(<"$1")" saved=$'\n'"$(<"$file")"
    # All text after the last exec counts, as a command can go on in the next lines. Without an exec the whole script does.
    installed="${installed##*$'\n'exec[[:blank:]]}" saved="${saved##*$'\n'exec[[:blank:]]}"
    # Inside quotes or on several lines, a # may start no comment, or one that does not end the command.
    if [[ "$installed$saved" != *[\"\'\\$'\n']* ]]; then
      installed="${installed%%[[:blank:]]#*}" saved="${saved%%[[:blank:]]#*}"
    fi
  fi
  [[ "$installed" != "$saved" ]]
}

# Load a regular record into the caller's empty array $2. mapfile alone takes a read error for the end of the file, so cat
# reads it first. Do not go back to `wait "$!"` on a process substitution: bash sometimes loses its status on a busy host.
read_record_lines() {
  local _record
  [[ ! -L "$1" && -f "$1" ]] || return 0
  # The group also hides bash's own warning about a NUL byte in a damaged record.
  { _record="$(cat -- "$1")"; } 2>/dev/null || return 1
  [[ -z "$_record" ]] || mapfile -t "$2" <<<"$_record"
}

# Record "<sha256>  <path>" per line. Paths under HOME stay relative, including the legacy
# .config/autostart entry. An XDG autostart entry outside HOME keeps its absolute path.
record_dotfile() {
  local target="$1" file dir rel sum line lines=() kept=() tmp="" LC_ALL=C
  file="$(dotfile_record_file)"
  dir="${file%/*}"
  state_path_is_safe "$file" || return 1
  rel="$(_home_relpath "$target")"
  sum="$(sha256sum <"$target")" || return 1
  read_record_lines "$file" lines || return 1
  for line in "${lines[@]}"; do
    [[ "${line:66}" == "$rel" ]] || kept+=("$line")
  done
  ensure_user_state_dir "$dir" || return 1
  state_path_is_safe "$file" || return 1
  if [[ "$(recorded_dotfile_sum "$target")" != "${sum%% *}" ]] && ! { tmp="$(mktemp "$dir/.installed-dotfiles.XXXXXX")" &&
    printf '%s\n' "${kept[@]}" "${sum%% *}  $rel" >"$tmp" &&
    chmod 644 -- "$tmp" &&
    mv -Tf -- "$tmp" "$file"; }; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" 2>/dev/null || true
    return 1
  fi
  remember_state_home "$dir"
}

# True when lightXDM put home dotfile $1 there before: it recorded what it wrote, or it backed up the
# user's original or noted there was none (installs from before the record).
dotfile_installed_before() {
  local target="$1"
  home_target_parent_is_safe "$target" || return 1
  [[ -n "$(recorded_dotfile_sum "$target")" || -e "${target}.lightxdm.bak" || -L "${target}.lightxdm.bak" ||
    -e "${target}.lightxdm.absent" || -L "${target}.lightxdm.absent" ]]
}

# Print the match for a readable regular home dotfile, or fail if the user changed it.
dotfile_match_state() {
  local target="$1" source="$2" rel sum recorded_sum
  rel="$(_home_relpath "$target")"
  # TTY1 tests -x, and lightXDM installs this launcher executable even from a non-executable template.
  [[ "$rel" != .wayland-session || -x "$target" ]] || return 1
  sum="$(sha256sum <"$target")" || return 1
  if [[ -f "$source" && -r "$source" && "$sum" == "$(sha256sum <"$source")" ]]; then
    echo "up-to-date"
    return 0
  fi
  # A per-path record wins over the historical templates: a restored older copy is the user's choice.
  recorded_sum="$(recorded_dotfile_sum "$target")"
  if [[ -n "$recorded_sum" ]]; then
    [[ "${sum%% *}" == "$recorded_sum" ]] || return 1
    echo "matches-recorded"
  elif is_past_lightxdm_template "$target" "$rel"; then
    echo "matches-past-template"
  else
    return 1
  fi
}

# True when home dotfile $1 is an unchanged copy eligible for update from template $2.
dotfile_unchanged() {
  local target="$1" source="$2"
  home_target_parent_is_safe "$target" && [[ -f "$target" && ! -L "$target" && -r "$target" && -f "$source" && -r "$source" ]] || return 1
  dotfile_match_state "$target" "$source" >/dev/null
}

# Write file $2 to home dotfile $3 with mode $1: beside it first, then renamed over it, so a full disk or quota keeps
# the old file or symlink whole. A failure also removes $4, the *.lightxdm.absent marker this run made for $3.
write_dotfile() {
  local mode="$1" source="$2" target="$3" new_marker="${4:-}" dir="${3%/*}" tmp=""
  if ! { mkdir -p -- "$dir" && tmp="$(mktemp -- "$dir/.${target##*/}.lightxdm.XXXXXX")" &&
    cat -- "$source" >"$tmp" && chmod "$mode" -- "$tmp" && mv -Tf -- "$tmp" "$target"; }; then
    [[ -z "$tmp" ]] || rm -f -- "$tmp" || true
    [[ -z "$new_marker" ]] || rm -f -- "$new_marker" || true
    log "ERROR: Could not write $target; an existing file there stays as it was."
    return 1
  fi
}

# Save the waiting *.lightxdm-new of dotfile $2 before it is replaced or removed, if it holds the user's own text: people
# merge into it as into a .pacnew. Preview ($1 = 1) names the copy. Fails, leaving the file, when it cannot be saved.
save_edited_pending_dotfile() {
  local preview="$1" new="${2}.lightxdm-new"
  # An empty file has no text to lose.
  [[ -f "$new" && ! -L "$new" && -s "$new" ]] || return 0
  if check_dotfile_copyable "$new"; then
    ! holds_template_text "$new" "$(_home_relpath "$2")" || return 0
    ! save_edited_dotfile_copy "$new" "$preview" || return 0
  fi
  log "WARNING: could not save your own text in $new; it stays as it was."
  return 1
}

# Drop the waiting *.lightxdm-new of dotfile $2, which would undo an explicit install if accepted later. The arguments
# are those of save_edited_pending_dotfile; a preview removes nothing. A file that stays is a warning, not a failure.
remove_pending_dotfile() {
  local new="${2}.lightxdm-new"
  save_edited_pending_dotfile "$@" || return 0
  if [[ "$1" == 1 ]]; then
    [[ ! -e "$new" && ! -L "$new" ]] || printf 'Remove pending update: %s\n' "$new"
  elif [[ -e "$new" || -L "$new" ]]; then
    if rm -f -- "$new"; then
      update_note "Removed $new"
    else
      log "WARNING: could not remove $new; remove it by hand."
    fi
  fi
}

# True when this text was installed or offered before, even if the waiting copy was edited or dismissed, or is in place:
# a ~/.wayland-session without execute permission is switched off and has nothing to merge.
dotfile_template_seen() {
  local source="$1" target="$2" new="$2.lightxdm-new" sum
  sum="$(sha256sum <"$source")" || return 1
  # A link can lead to a FIFO, which cmp would wait for.
  { [[ -f "$target" ]] && cmp -s -- "$source" "$target"; } ||
    [[ "$(recorded_dotfile_sum "$target")" == "${sum%% *}" || "$(recorded_dotfile_sum "$new")" == "${sum%% *}" ]] ||
    { [[ -f "$new" ]] && cmp -s -- "$source" "$new"; }
}

# --update refreshes a dotfile only while it is lightXDM's own unchanged copy. An edited file (or a
# symlink) stays, with any newer template beside it as *.lightxdm-new; a path that is not a regular
# file (a FIFO, a directory) stays with none, since accept cannot replace it; a dotfile the user removed
# stays removed; one this lightXDM version adds for the first time is installed.
update_dotfile() {
  local preview="$1" mode="$2" source="$3" target="$4"
  local new="${target}.lightxdm-new" absent="${target}.lightxdm.absent" last=0 current=0
  if ! home_target_parent_is_safe "$target"; then
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s (skipped: unsafe parent directory; --update)\n' "$target"
    else
      log "WARNING: Refusing to modify $target inside an unsafe parent directory (lightXDM skips symlinks there)."
    fi
    return 0
  fi
  if [[ ! -e "$target" && ! -L "$target" ]] && dotfile_installed_before "$target"; then
    # A directory lightXDM cannot search hides the file without proving it gone; a read-only one is
    # fine, as nothing is written here.
    check_dotfile_dir_writable "$target" search || return
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s (stays removed: --update)\n' "$target"
    else
      log "$target is gone, so --update leaves it out; to put it back, run: $(LC_ALL=C.UTF-8 printf 'install -Dm%s %q %q' "$mode" "$source" "$target")"
    fi
    return 0
  fi
  if [[ ! -e "$target" && ! -L "$target" ]] || dotfile_unchanged "$target" "$source"; then
    if [[ -f "$target" ]] && cmp -s -- "$source" "$target" && [[ "$(stat -c %a -- "$target")" == "$mode" ]]; then
      current=1
      [[ ! -e "$new" && ! -L "$new" ]] || check_dotfile_dir_writable "$target" || return
    else
      check_dotfile_copyable "$target" || return
      ! is_last_start_script "$target" || last=1
    fi
    if [[ "$preview" == 1 ]]; then
      if [[ $current -eq 1 ]]; then
        printf 'Dotfile: %s (up to date)\n' "$target"
      else
        printf 'Dotfile: %s\n' "$target"
      fi
      [[ $last -eq 0 ]] || save_edited_dotfile_copy "$target" 1
      # As below, a text that cannot be saved stops the update.
      save_edited_pending_dotfile 1 "$target" || return
      [[ ! -e "$new" && ! -L "$new" ]] || printf 'Remove pending update: %s\n' "$new"
      return 0
    fi
    if [[ $current -eq 0 ]]; then
      [[ ! -e "$absent" && ! -L "$absent" ]] || absent=""
      if [[ ! -e "$target" ]]; then
        preserve_dotfile "$target" "$source" || return
      elif [[ $last -eq 1 ]]; then
        save_edited_dotfile_copy "$target" || return
      fi
      write_dotfile "$mode" "$source" "$target" "$absent" || return
      update_note "Renewed $target"
    fi
    record_dotfile "$target" || log "WARNING: Could not record $target in $(dotfile_record_file)."
    save_edited_pending_dotfile 0 "$target" || return
    if [[ -e "$new" || -L "$new" ]]; then
      rm -f -- "$new" || return
      update_note "Removed $new"
    fi
    return 0
  fi
  # A link to a file with the current text has nothing to merge.
  if [[ -L "$target" && -f "$target" && -r "$target" && "$(sha256sum <"$target")" == "$(sha256sum <"$source")" ]]; then
    [[ "$preview" != 1 ]] || printf 'Dotfile: %s (stays: a link to a file with the current text; --update)\n' "$target"
    # The link can lead to the waiting copy itself.
    [[ "$target" -ef "$new" ]] || remove_pending_dotfile "$preview" "$target"
    return 0
  fi
  # Not the user's edits: a diff of it would block on a FIFO, and accept refuses to replace it.
  if [[ -e "$target" && ! -L "$target" && ! -f "$target" ]]; then
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s (stays: not a regular file; --update)\n' "$target"
    else
      log "$target is not a regular file, so --update leaves it alone; move it aside, then run: $(script_cmd install.sh) --recover"
    fi
    return 0
  fi
  if dotfile_template_seen "$source" "$target"; then
    [[ "$preview" != 1 ]] || printf 'Dotfile: %s (stays: your own edits; no newer template)\n' "$target"
    return 0
  fi
  # An unreadable file counts as edited and stays, so only its directory must take the new copy.
  check_dotfile_dir_writable "$target" || return
  save_edited_pending_dotfile "$preview" "$target" || return
  if [[ "$preview" == 1 ]]; then
    printf 'Dotfile: %s (stays: your own edits; current template to %s)\n' "$target" "$new"
    return 0
  fi
  write_dotfile "$mode" "$source" "$new" || return
  update_note "Wrote the current template beside your own edits: $new"
  # Dismissing the waiting copy keeps the record of the text already offered.
  record_dotfile "$new" || log "WARNING: Could not record $new in $(dotfile_record_file)."
  log "$target has your own edits, so --update leaves it alone; the current template is in $new (compare: $(printf 'diff -u %q %q' "$target" "$new"))."
}

# True when home dotfile $3 is an older copy of the bundled file $2 that nobody changed. A package update asks nobody, so
# lightXDM must have recorded the copy, shipped its text, and given it mode $1. Sets the caller's package_update_due for
# such a file, and package_update_left for one that waits for the user: a changed file whose current version was neither
# installed nor offered yet, or a file that this version adds.
package_update_renews() {
  local mode="$1" source="$2" target="$3"
  # The user's own template did not come with the package, and lightXDM never writes behind a linked folder.
  [[ "$source" == "$SCRIPT_DIR/"* ]] && home_target_parent_is_safe "$target" || return 1
  if [[ ! -e "$target" && ! -L "$target" ]]; then
    dotfile_installed_before "$target" || package_update_left=1
    return 1
  fi
  [[ -f "$target" ]] && ! cmp -s -- "$source" "$target" || return 1
  # The record alone is not enough: it also holds copies of the user's own template, of the script of another desktop that
  # the user accepted, and of a newer lightXDM. A changed mode, a second name or a waiting update is the user's work too.
  if [[ ! -L "$target" && ! -e "$target.lightxdm-new" && ! -L "$target.lightxdm-new" &&
    "$(stat -c '%a %h' -- "$target")" == "$mode 1" && "$(start_script_de "$target")" == "$(start_script_de "$source")" &&
    "$(dotfile_match_state "$target" "$source")" == matches-recorded ]] &&
    is_past_lightxdm_template "$target" "$(_home_relpath "$target")"; then
    package_update_due=1
    return 0
  fi
  dotfile_template_seen "$source" "$target" || package_update_left=1
  return 1
}

# The home part of --update for lib/package-update.sh, run as the account itself: renew only what nobody edited. Ends the
# shell with 64, plus 1 when it renewed something, plus 2 when something is left for the user's own --update.
renew_after_package_update() {
  local UPDATE_RUN=1 package_update_due=0 package_update_left=0 renewed=0 de template record entry=""
  local state_record="${HOME%/}/.lightxdm-state-home"
  # The account's environment is not here, so its folders come from the records of the install.
  if [[ -f "$state_record" && ! -L "$state_record" && -O "$state_record" ]]; then
    XDG_STATE_HOME="$(<"$state_record")"
    # A damaged record does not say where the state is.
    [[ -n "$XDG_STATE_HOME" && "$(install_choices_file)" == "$XDG_STATE_HOME/"* ]] || exit 66
  fi
  # Nothing is set up here, or another account that shares this home folder did it.
  [[ -O "$(install_choices_file)" ]] || exit 64
  check_home_dir_safe || exit 66
  record="$(dotfile_record_file)"
  [[ ! -f "$record" || -L "$record" ]] ||
    entry="$(sed -n 's|^[0-9a-f]\{64\}  \(.*autostart/lightxdm-gpg-agent-tty\.desktop\)$|\1|p' "$record" | tail -n 1)"
  if [[ -n "$entry" ]]; then
    [[ "$entry" == /* ]] || entry="${HOME%/}/$entry"
    XDG_CONFIG_HOME="${entry%/autostart/*}"
  fi
  # An install that stopped halfway is the user's to finish.
  if [[ -e "$(install_pending_file)" ]] || ! de="$(saved_install_de)" || ! template="$(xinitrc_template "$de")"; then
    exit 66
  fi

  _look_for_older_login_files() {
    package_update_due=0 package_update_left=0
    copy_dotfiles "$de" 1 || package_update_left=1
    refresh_managed_shell_hooks_on_update 1
  }
  _look_for_older_login_files
  if [[ $package_update_due -eq 1 ]]; then
    # As --update does before it writes: the state can take the record, and the new start script can start its desktop.
    if check_install_choices_path "$(install_choices_file)" && check_template_syntax "$template" &&
      check_session_commands "$template" && copy_dotfiles "$de" 0; then
      refresh_managed_shell_hooks_on_update 0
    fi
    _look_for_older_login_files
    if [[ $package_update_due -eq 1 ]]; then
      package_update_left=1
    else
      renewed=1
    fi
  fi
  exit $((64 + renewed + 2 * package_update_left))
}

# Preview or preserve and install a dotfile, using the same destination and templates.
copy_dotfile() {
  local preview="$1" mode="$2" source="$3" target="$4"
  shift 4
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    [[ -z "${package_update_left:-}" ]] || package_update_renews "$mode" "$source" "$target" || return 0
    update_dotfile "$preview" "$mode" "$source" "$target"
    return
  fi
  if ! home_target_parent_is_safe "$target"; then
    if [[ "$preview" == 1 ]]; then
      printf 'Dotfile: %s (skipped: unsafe parent directory)\n' "$target"
    else
      log "WARNING: Refusing to modify $target inside an unsafe parent directory (lightXDM skips symlinks there)."
    fi
    return 0
  fi
  if [[ "$preview" == 1 ]]; then
    check_dotfile_copyable "$target" || return
    printf 'Dotfile: %s\n' "$target"
    remove_pending_dotfile 1 "$target"
    return 0
  fi
  local absent="${target}.lightxdm.absent"
  [[ ! -e "$absent" && ! -L "$absent" ]] || absent=""
  if [[ $# -eq 0 ]]; then
    preserve_dotfile "$target" "$source" || return
  else
    preserve_dotfile "$target" "$@" || return
  fi
  write_dotfile "$mode" "$source" "$target" "$absent" || return
  remove_pending_dotfile 0 "$target"
  record_dotfile "$target" || log "WARNING: Could not record $target in $(dotfile_record_file); --update will treat it as edited."
}

# XDG ignores relative config roots. An empty argument selects the legacy default explicitly.
# Keep the path lexical so the dotfile guards can see symlinks.
gpg_autostart_file() {
  local dir="${1-${XDG_CONFIG_HOME:-}}"
  [[ "$dir" == /* ]] || dir="${HOME%/}/.config"
  if [[ "$dir" == /* ]] && { [[ "$dir" == *$'\n'* ]] || ! dir="$(_normalize_abs_dir_path "$dir")"; }; then
    log "Cannot resolve the GPG autostart directory: use a configuration path without newlines or '..' components."
    return 1
  fi
  printf '%s/autostart/lightxdm-gpg-agent-tty.desktop\n' "${dir%/}"
}

# A pending update from before XDG_CONFIG_HOME support can still be waiting in ~/.config.
dotfile_update_targets() {
  local -n result="$1"
  local home="$2" entry="$3" legacy
  result=("$home/.bash_profile" "$home/.wayland-session" "$home/.xinitrc" "$home/.gpg-agent-gnome" "$home/.gpg-agent-kwallet")
  [[ -z "$entry" ]] || result+=("$entry")
  if [[ "${XDG_CONFIG_HOME:-}" == /* ]] && legacy="$(gpg_autostart_file '' 2>/dev/null)" &&
    [[ "$entry" != "$legacy" ]] && home_target_parent_is_safe "$legacy" &&
    [[ -e "$legacy.lightxdm-new" || -L "$legacy.lightxdm-new" ]]; then
    result+=("$legacy")
  fi
}

# The launcher sources the helper for its installed desktop. With no saved desktop, status can
# still recognize a Plasma installation by its helper.
gpg_helper_file() {
  if [[ "$1" == plasma ]] || { [[ -z "$1" && ( -e "$HOME/.gpg-agent-kwallet" || -L "$HOME/.gpg-agent-kwallet" ) ]] &&
    [[ ! -e "$HOME/.gpg-agent-gnome" && ! -L "$HOME/.gpg-agent-gnome" ]]; }; then
    printf '%s\n' "$HOME/.gpg-agent-kwallet"
  else
    printf '%s\n' "$HOME/.gpg-agent-gnome"
  fi
}

# Install or preview just the GPG files requested by the caller.
copy_gpg_dotfiles() {
  local preview="$1" target
  shift
  for target do
    case "${target##*/}" in
      lightxdm-gpg-agent-tty.desktop) copy_dotfile "$preview" 644 "$SCRIPT_DIR/dotfiles/lightxdm-gpg-agent-tty.desktop" "$target" || return ;;
      .gpg-agent-*) copy_dotfile "$preview" 744 "$SCRIPT_DIR/dotfiles/.gpg-agent-gnome" "$target" || return ;;
    esac
  done
}

# Print the mode of a start file made from session script $1: 700 when $1 gives group and others nothing, as its text may
# hold a private setting, else 755.
start_file_mode() {
  if [[ "$(stat -Lc %a -- "$1" 2>/dev/null)" == *00 ]]; then
    printf '700\n'
  else
    printf '755\n'
  fi
}

# The mode of the start file made from template $1. That of a bundled template is only the umask of the checkout.
session_launcher_mode() {
  if [[ "$1" == "$HOME/.config/lightxdm/"* ]]; then
    start_file_mode "$1"
  else
    printf '755\n'
  fi
}

# Copy dotfiles to the user's home directory (or print destinations with preview=1).
copy_dotfiles() {
  local de preview="${2:-0}"
  de=$1
  local user_home gpg_entry
  user_home=$HOME
  gpg_entry="$(gpg_autostart_file)" || return

  if [[ $preview -eq 0 ]]; then
    log "Copying dotfiles to $user_home..."
  fi
  copy_dotfile "$preview" 644 "$SCRIPT_DIR/dotfiles/.bash_profile" "$user_home/.bash_profile" || return

  # The helper runs before a Wayland compositor starts; this re-runs its refresh inside the session.
  copy_gpg_dotfiles "$preview" "$(gpg_helper_file "$de")" "$gpg_entry" || return

  local template base start_mode
  template="$(xinitrc_template "$de")" || return
  base="${template##*/}"
  start_mode="$(session_launcher_mode "$template")"
  if [[ -f "$template" ]]; then
    if [[ $preview -eq 0 && "$template" == "$user_home/.config/lightxdm/"* ]]; then
      log "Using your session template $template"
    fi
    if [[ "$base" == .wayland-session-* ]]; then
      local wayland_templates=("$SCRIPT_DIR"/dotfiles/.wayland-session-*)
      if [[ -e "$user_home/.wayland-session.lightxdm.bak" || -L "$user_home/.wayland-session.lightxdm.bak" ||
        -e "$user_home/.wayland-session.lightxdm.absent" || -L "$user_home/.wayland-session.lightxdm.absent" ]]; then
        wayland_templates=("$user_home"/.config/lightxdm/.wayland-session-* "${wayland_templates[@]}")
      fi
      copy_dotfile "$preview" "$start_mode" "$template" "$user_home/.wayland-session" "${wayland_templates[@]}" || return
      # An explicit install drops the pending update of ~/.xinitrc, which starts no session now. ~/.xinitrc itself stays.
      if [[ "${UPDATE_RUN:-0}" != 1 ]]; then
        remove_pending_dotfile "$preview" "$user_home/.xinitrc"
      fi
    else
      local xinitrc_templates=("$SCRIPT_DIR"/dotfiles/.xinitrc-*)
      if [[ -e "$user_home/.xinitrc.lightxdm.bak" || -L "$user_home/.xinitrc.lightxdm.bak" ||
        -e "$user_home/.xinitrc.lightxdm.absent" || -L "$user_home/.xinitrc.lightxdm.absent" ]]; then
        xinitrc_templates=("$HOME"/.config/lightxdm/.xinitrc-* "${xinitrc_templates[@]}")
      fi
      copy_dotfile "$preview" "$start_mode" "$template" "$user_home/.xinitrc" "${xinitrc_templates[@]}" || return

      local wl_session="$user_home/.wayland-session"
      # An executable ~/.wayland-session would start instead of startx, so move it aside like
      # ~/.xinitrc; skip absent files so X11-only homes get no .lightxdm.absent marker.
      if [[ -e "$wl_session" || -L "$wl_session" ]]; then
        local wl_templates=("$SCRIPT_DIR"/dotfiles/.wayland-session-*)
        if [[ -e "${wl_session}.lightxdm.bak" || -L "${wl_session}.lightxdm.bak" ||
          -e "${wl_session}.lightxdm.absent" || -L "${wl_session}.lightxdm.absent" ]]; then
          wl_templates=("$user_home"/.config/lightxdm/.wayland-session-* "${wl_templates[@]}")
        fi
        if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
          # Only an explicit install moves the user's file away; --update says what it changes.
          if [[ -f "$wl_session" && -x "$wl_session" && $preview -eq 1 ]]; then
            printf 'Dotfile: %s (stays: it starts instead of startx; --update)\n' "$wl_session"
          elif [[ -f "$wl_session" && -x "$wl_session" ]]; then
            log "$wl_session is executable, so TTY1 starts it instead of startx; --update leaves it alone. Remove it, or make it non-executable, to start $de on TTY1."
          fi
        elif [[ $preview -eq 1 ]]; then
          check_dotfile_copyable "$wl_session" || return
          printf 'Remove dotfile (own content stays in a copy): %s\n' "$wl_session"
        else
          preserve_dotfile "$wl_session" "${wl_templates[@]}" || return
          rm -f -- "$wl_session" || return 1
          log "Removed $wl_session so $de can start on TTY1 (originals: ${wl_session}.lightxdm.bak; saved edits: ${wl_session}.lightxdm-edited*)."
        fi
      fi
      # An explicit install drops the launcher's pending update even when ~/.wayland-session is gone:
      # accepting it later would install an executable ~/.wayland-session that starts instead of startx.
      if [[ "${UPDATE_RUN:-0}" != 1 ]]; then
        remove_pending_dotfile "$preview" "$wl_session"
      fi
    fi
  else
    if [[ "$base" == .wayland-session-* ]]; then
      log "No Wayland session template for $de. Please create $template for proper session startup."
    else
      log "No .xinitrc template for $de. Please create $template for proper session startup."
    fi
    return 1
  fi
}

# Return 0 when adopting pending update $2 over existing regular dotfile $1 must preserve $1 first,
# 1 when $1 is already up-to-date or an unchanged lightXDM copy, or 2 if either file cannot be hashed.
dotfile_update_needs_preservation() {
  local target="$1" new_file="$2" rel target_sum new_sum recorded_sum
  rel="$(_home_relpath "$target")"
  # Keep a deliberately disabled Wayland launcher even when its contents match the candidate or history.
  [[ "$rel" != .wayland-session || -x "$target" ]] || return 0
  target_sum="$(sha256sum <"$target")" || return 2
  new_sum="$(sha256sum <"$new_file")" || return 2
  if [[ "$target_sum" == "$new_sum" ]]; then
    return 1
  fi
  # A per-path record wins over historical templates, matching dotfile_match_state.
  recorded_sum="$(recorded_dotfile_sum "$target")"
  if [[ -n "$recorded_sum" ]]; then
    if [[ "${target_sum%% *}" == "$recorded_sum" ]] && ! is_last_start_script "$target"; then
      return 1
    fi
    return 0
  fi
  if is_past_lightxdm_template "$target" "$rel"; then
    return 1
  fi
  return 0
}

# Preserve an existing edited target or mark a missing one before adopting pending update $2 into $1.
preserve_pending_dotfile() {
  local target="$1" new_file="$2" backup="${1}.lightxdm.bak" absent="${1}.lightxdm.absent" preserve_rc=0
  if ! home_target_parent_is_safe "$target"; then
    log "Refusing unsafe parent directory for $target (lightXDM skips symlinks there)."
    return 1
  fi
  check_dotfile_copyable "$target" || return 1
  if [[ ! -e "$target" && ! -L "$target" ]]; then
    if [[ ! -e "$backup" && ! -L "$backup" && ! -e "$absent" && ! -L "$absent" ]]; then
      if [[ "$absent" == */* && ! -d "${absent%/*}" ]]; then
        mkdir -p -- "${absent%/*}" || return 1
      fi
      : > "$absent" || return 1
    fi
    return 0
  fi
  [[ -f "$target" && ! -L "$target" ]] || return 1
  dotfile_update_needs_preservation "$target" "$new_file" || preserve_rc=$?
  if [[ $preserve_rc -eq 1 ]]; then
    return 0
  elif [[ $preserve_rc -ne 0 ]]; then
    return 1
  fi
  save_edited_dotfile_copy "$target"
}

# Inspect, adopt, or dismiss pending *.lightxdm-new dotfile updates safely without sudo.
run_dotfile_updates() {
  local LC_ALL=C action="$1" preview="${2:-0}" home="${HOME:-}" had_error=0 pending_count=0
  if [[ -z "$home" ]]; then
    log "ERROR: HOME is unset; cannot inspect pending dotfile updates."
    return 1
  fi
  while [[ "$home" == */ ]]; do
    home="${home%/}"
  done
  [[ -n "$home" ]] || home="/"
  if [[ -L "$home" || ! -d "$home" ]]; then
    log "ERROR: Refusing unsafe home directory: $HOME"
    return 1
  fi
  if [[ ! -x "$home" ]]; then
    log "ERROR: Home directory is unsearchable: $home"
    return 1
  fi
  if [[ $EUID -eq 0 && $preview -eq 0 && "$action" != "diff" ]]; then
    log "Do not run --dotfile-updates $action as root or with sudo; run it as the user who logs in."
    return 1
  fi

  local targets=() gpg_entry
  gpg_entry="$(gpg_autostart_file)" || return 1
  dotfile_update_targets targets "$home" "$gpg_entry"

  _print_dotfile_update_diff() {
    local target="$1" new_file="$2"
    if [[ -L "$target" ]]; then
      printf 'Pending update: %s -> %s (current file is a symlink -> %s)\n' \
        "$new_file" "$target" "$(readlink "$target" 2>/dev/null || echo '?')"
    elif [[ ! -e "$target" ]]; then
      local -a new_lines=()
      mapfile -t new_lines <"$new_file"
      printf 'Pending update: %s -> %s (current file missing; new template has %d line(s))\n' \
        "$new_file" "$target" "${#new_lines[@]}"
    elif [[ ! -f "$target" ]]; then
      printf 'Pending update: %s -> %s (current path is not a regular file)\n' "$new_file" "$target"
    elif [[ ! -r "$target" ]]; then
      printf 'Pending update: %s -> %s (current file is unreadable)\n' "$new_file" "$target"
    elif [[ "$(sha256sum <"$target")" == "$(sha256sum <"$new_file")" ]]; then
      printf 'Pending update: %s -> %s (contents match current file)\n' "$new_file" "$target"
    elif command -v diff >/dev/null 2>&1; then
      local diff_rc=0
      diff -u -- "$target" "$new_file" || diff_rc=$?
      if [[ $diff_rc -gt 1 ]]; then
        return 1
      fi
    else
      printf 'Pending update: %s -> %s (differs from current file; diff unavailable)\n' "$new_file" "$target"
    fi
    return 0
  }

  _adopt_dotfile_update() {
    local target="$1" new_file="$2" mode="$3" is_preview="$4"
    if [[ -L "$target" ]]; then
      log "WARNING: Refusing to replace symlinked dotfile $target with $new_file."
      return 1
    fi
    if [[ -e "$target" && ! -f "$target" ]]; then
      log "WARNING: Refusing to replace non-regular path $target with $new_file."
      return 1
    fi
    case "$target" in
      "$home/.xinitrc" | "$home/.wayland-session")
        check_template_syntax "$new_file" || return 1
        check_session_commands "$new_file" "${target##*/}" || return 1
        ;;
      "$home/.gpg-agent-gnome" | "$home/.gpg-agent-kwallet")
        check_template_syntax "$new_file" || return 1
        ;;
      "$home/.bash_profile")
        # Bash sources the profile regardless of any shebang.
        local profile_error=""
        if ! profile_error="$(LC_ALL=C bash -O extglob -n -- "$new_file" 2>&1)"; then
          log "Invalid Bash syntax in $new_file: ${profile_error//$'\n'/ }"
          return 1
        fi
        ;;
    esac
    check_dotfile_copyable "$target" || return 1
    if [[ $is_preview -eq 1 ]]; then
      if [[ -f "$target" ]]; then
        local preserve_rc=0
        dotfile_update_needs_preservation "$target" "$new_file" || preserve_rc=$?
        if [[ $preserve_rc -gt 1 ]]; then
          return 1
        elif [[ $preserve_rc -eq 0 ]]; then
          printf 'Would adopt %s -> %s (mode %s; preserving existing file before replacing)\n' "$new_file" "$target" "$mode"
          return 0
        fi
      fi
      printf 'Would adopt %s -> %s (mode %s) and remove %s\n' "$new_file" "$target" "$mode" "$new_file"
      return 0
    fi
    local parent_dir="${target%/*}" absent="${target}.lightxdm.absent"
    mkdir -p -- "$parent_dir" || return 1
    if [[ ! -w "$parent_dir" ]]; then
      log "WARNING: Cannot write parent directory $parent_dir for $target."
      return 1
    fi
    [[ ! -e "$absent" && ! -L "$absent" ]] || absent=""
    if [[ -f "$target" ]] || [[ ! -e "$target" && ! -L "$target" ]]; then
      preserve_pending_dotfile "$target" "$new_file" || return 1
    fi
    write_dotfile "$mode" "$new_file" "$target" "$absent" || return 1
    # First, so that no template links to it when the target is compared with them.
    rm -f -- "$new_file" || return 1
    if ! state_path_is_safe "$(dotfile_record_file)"; then
      log "WARNING: Unsafe dotfile record state path; skipped recording $target in $(dotfile_record_file)."
    # Later runs replace or remove a file that equals its record without a copy, so text the user merged in stays unrecorded.
    elif holds_template_text "$target" "$(_home_relpath "$target")"; then
      record_dotfile "$target" || log "WARNING: Could not record $target in $(dotfile_record_file)."
    fi
    log "Adopted $new_file -> $target (mode $mode)."
  }

  _dismiss_dotfile_update() {
    local target="$1" new_file="$2" is_preview="$3"
    if [[ -L "$target" && "$target" -ef "$new_file" ]]; then
      log "WARNING: $target links to $new_file. Dismissing it would break the link."
      LC_ALL=C.UTF-8 printf 'To replace the link with the merged file, run\nmv -Tf -- %q %q\n' "$new_file" "$target" >&2
      return 1
    fi
    # Removing the pending copy needs its directory writable, so the preview stops where the live run does.
    check_dotfile_dir_writable "$target" || return 1
    save_edited_pending_dotfile "$is_preview" "$target" || return 1
    if [[ $is_preview -eq 1 ]]; then
      printf 'Would dismiss %s (keeping %s unchanged)\n' "$new_file" "$target"
      return 0
    fi
    rm -f -- "$new_file" || return 1
    log "Dismissed $new_file (kept $target unchanged)."
  }

  local -a pending_targets=() pending_news=() pending_modes=()
  local idx=0 target="" new_file="" mode=""
  for target in "${targets[@]}"; do
    new_file="${target}.lightxdm-new"
    if ! home_target_parent_is_safe "$target" || ! check_dotfile_dir_writable "$target" search 2>/dev/null; then
      log "WARNING: Skipping pending update check for $target (unsafe or unsearchable parent directory)."
      had_error=1
      continue
    fi
    [[ -e "$new_file" || -L "$new_file" ]] || continue
    pending_count=$((pending_count + 1))
    if [[ -L "$new_file" ]]; then
      log "WARNING: Refusing symlinked pending update file: $new_file"
      had_error=1
      continue
    fi
    if [[ ! -f "$new_file" ]]; then
      log "WARNING: Refusing non-regular pending update file: $new_file"
      had_error=1
      continue
    fi
    if [[ ! -r "$new_file" ]]; then
      log "WARNING: Cannot read pending update file: $new_file"
      had_error=1
      continue
    fi
    case "${target##*/}" in
      .xinitrc | .wayland-session) mode="$(start_file_mode "$new_file")" ;;
      .gpg-agent-*) mode=744 ;;
      *) mode=644 ;;
    esac
    pending_targets+=("$target")
    pending_news+=("$new_file")
    pending_modes+=("$mode")
  done

  if [[ $pending_count -eq 0 ]]; then
    if [[ $had_error -eq 0 ]]; then
      printf 'No pending *.lightxdm-new dotfile updates found.\n'
    fi
    return "$had_error"
  fi

  if [[ ${#pending_targets[@]} -eq 0 ]]; then
    return "$had_error"
  fi

  if [[ $preview -eq 1 && "$action" != "diff" ]]; then
    printf 'Dotfile updates (%s; dry run; no files changed):\n' "$action"
  fi

  local reply="" stopped=0
  for ((idx = 0; idx < ${#pending_targets[@]}; idx++)); do
    target="${pending_targets[$idx]}"
    new_file="${pending_news[$idx]}"
    mode="${pending_modes[$idx]}"
    case "$action" in
      diff)
        _print_dotfile_update_diff "$target" "$new_file" || had_error=1
        ;;
      accept)
        _adopt_dotfile_update "$target" "$new_file" "$mode" "$preview" || had_error=1
        ;;
      dismiss)
        _dismiss_dotfile_update "$target" "$new_file" "$preview" || had_error=1
        ;;
      interactive)
        _print_dotfile_update_diff "$target" "$new_file" || had_error=1
        while true; do
          printf 'Action for %s ([a]ccept the new file / [d]ismiss it / [s]kip / [q]uit): ' "$target"
          if ! IFS= read -r reply; then
            log "Input closed (EOF); remaining pending updates left untouched."
            stopped=1
            break
          fi
          case "$reply" in
            # adopt and keep are the words of older versions.
            a | A | accept | adopt)
              _adopt_dotfile_update "$target" "$new_file" "$mode" "$preview" || had_error=1
              break
              ;;
            d | D | dismiss | k | K | keep)
              _dismiss_dotfile_update "$target" "$new_file" "$preview" || had_error=1
              break
              ;;
            s | S | skip | "")
              printf 'Skipped %s\n' "$new_file"
              break
              ;;
            q | Q | quit)
              printf 'Stopped; remaining pending updates left untouched.\n'
              stopped=1
              break
              ;;
            *)
              printf 'Invalid choice (%s); enter a, d, s, or q.\n' "$reply"
              ;;
          esac
        done
        [[ $stopped -eq 1 ]] && break
        ;;
    esac
  done
  return "$had_error"
}
