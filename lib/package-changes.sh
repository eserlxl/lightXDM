#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/package-changes.sh: what changed since the last good login, and the way back (--undo-update)

# Print when a login on TTY1 last became a working desktop, in seconds since 1970. The first line of the file holds it.
last_good_login() {
  local file word="" time=""
  file="$(user_state_file logins)"
  install_choices_readable "$file" || return 1
  { read -r word time _ <"$file"; } 2>/dev/null || :
  # Eleven digits reach past the year 5000, and date reads every such number.
  [[ "$word" == good && -n "$time" && ${#time} -le 11 && "$time" != *[!0123456789]* ]] || return 1
  printf '%d\n' "$((10#$time))"
}

# Print "name<TAB>old<TAB>new<TAB>repo|foreign" for each package whose version now is another one than at time $1
# (seconds since 1970), sorted by name, with - for "not installed". Prints nothing else. Fails with 1 without a
# readable log, with 2 when a time in the log, the installed packages or the package lists cannot be read, and with 3
# when the log begins after that time.
package_changes_since() {
  local since="$1" log_file from lines times installed listed
  log_file="$(pacman_log_file)"
  # A FIFO would block.
  [[ -f "$log_file" && -r "$log_file" ]] || return 1
  # A stamp has the date of its own offset, up to a day before the one of UTC. Only lines from that day on get converted.
  from="$(date -u -d "@$((since - 86400))" +%F)" || return 2
  lines="$(LC_ALL=C awk -v from="$from" '
    BEGIN {
      name = "[a-zA-Z0-9@_+][a-zA-Z0-9@._+-]*"
      version = "[a-zA-Z0-9@._+:~-]+"
      change = "^\\[[0-9-]+[T ][0-9:]+([+-][0-9]+)?\\] \\[ALPM\\] ((installed|reinstalled|removed) " name " \\(" version \
        "\\)|(upgraded|downgraded) " name " \\(" version " -> " version "\\))$"
    }
    # The first stamp tells how far back the log reaches.
    !begun && match($0, /^\[[0-9-]+[T ][0-9:]+([+-][0-9]+)?\] /) { begun = 1; print substr($0, 1, RLENGTH - 1), "-", "-" }
    substr($0, 2, 10) >= from && $0 ~ change {
      end = index($0, "]")
      split(substr($0, end + 9), part, /[ ()]+/)
      print substr($0, 1, end), part[2], (part[1] == "installed" ? "-" : part[3])
    }
  ' "$log_file")" || return 1
  [[ -n "$lines" ]] || return 3
  times="$(pacman_log_times "$lines")" || return 2
  [[ "${times%%$'\n'*}" -le "$since" ]] || return 3
  [[ "$lines" == *$'\n'* ]] || return 0
  installed="$(pacman -Q 2>/dev/null)" && [[ -n "$installed" ]] || return 2
  # Without the package lists every package would look like one from no repository.
  listed="$(pacman -Sl 2>/dev/null)" && [[ -n "$listed" ]] || return 2
  LC_ALL=C awk -v since="$since" '
    input == "installed" { now[$1] = $2; next }
    input == "listed" { listed[$2]; next }
    # Only the first change since then tells the version of that time.
    $1 > since && !($(NF - 1) in old) { old[$(NF - 1)] = $NF }
    END {
      for (name in old) {
        new = name in now ? now[name] : "-"
        if (new "" != old[name] "") print name "\t" old[name] "\t" new "\t" (name in listed ? "repo" : "foreign")
      }
    }
  ' input=installed <(printf '%s\n' "$installed") input=listed <(printf '%s\n' "$listed") \
    input=log <(paste -d ' ' <(printf '%s\n' "$times") <(printf '%s\n' "$lines")) | LC_ALL=C sort
}

# Print the file of package $1 in version $2 from the folders in cache_dirs. A package can change its architecture.
_cached_package() {
  local dir file
  for dir in "${cache_dirs[@]}"; do
    for file in "${dir%/}/$1-$2"-*.pkg.tar.*; do
      # Neither its .sig nor the .part of a stopped download.
      [[ ! -f "$file" || "${file##*.pkg.tar.}" == *.* ]] || { printf '%s\n' "$file"; return 0; }
    done
  done
  return 1
}

# Say in a line each, with the command for it, that pacman left its lock file behind and that its last transaction did
# not end. Prints nothing while a package manager may be running, nor when that, the log or the time in it is unknown.
unfinished_update() {
  local log_file line time lock="${PACMAN_DB_DIR:-/var/lib/pacman}/db.lck" rc=0
  # With hidepid the processes of root cannot be seen.
  { read -r _ </proc/1/comm; } 2>/dev/null || return 0
  pgrep -x 'pacman|packagekitd|pamac-daemon' >/dev/null 2>&1 || rc=$?
  [[ $rc -eq 1 ]] || return 0
  [[ ! -e "$lock" ]] ||
    printf 'The lock file of pacman is there, but no pacman runs. Remove it in the shell first: sudo rm -- %q\n' "$lock"
  log_file="$(pacman_log_file)"
  [[ -f "$log_file" && -r "$log_file" ]] || return 0
  line="$(LC_ALL=C grep -aE '^\[[^]]+\] \[ALPM\] transaction (started|completed)$' -- "$log_file" | tail -n 1)"
  if [[ "$line" == *started ]] && time="$(pacman_log_times "$line")"; then
    printf 'pacman did not finish what it started on %(%F at %H:%M)T. Repeat it in the shell; an update is: sudo pacman -Syu\n' "$time"
  fi
}

# lightxdm-install --undo-update: take every package of a repository back to its version at the last good login, all of
# them in one transaction or none. $1 is 1 for a preview.
run_undo_update() {
  local preview="$1" since when changes="" rc=0 name old new origin arch file from_cache=0
  local staying="" foreign="" missing="" problems="" changed=() removed=() cache_dirs=() files=()
  local -A old_version=() cached=() architecture=() in_archive=()
  if ! since="$(last_good_login)"; then
    log "No good login is recorded yet, so there is no state to go back to; lightXDM records one at each login on TTY1 that becomes a working desktop."
    return 1
  fi
  printf -v when '%(%Y-%m-%d %H:%M)T' "$since"
  changes="$(package_changes_since "$since")" || rc=$?
  if [[ $rc -eq 1 ]]; then
    log "Cannot read pacman's log $(pacman_log_file), which tells what changed; if the file is there, make it readable and try again: sudo chmod a+r -- $(printf '%q' "$(pacman_log_file)")"
    return 1
  elif [[ $rc -eq 3 ]]; then
    log "Cannot tell what changed since the last good login on TTY1 ($when): $(pacman_log_file) begins later. Its older lines may be in another file beside it."
    return 1
  elif [[ $rc -ne 0 ]]; then
    log "Cannot tell what changed since the last good login: a time in $(pacman_log_file) or an answer of pacman cannot be read; see what these print: pacman -Q, pacman -Sl"
    return 1
  elif [[ -z "$changes" ]]; then
    printf 'Nothing to take back: every package has its version of the last good login on TTY1 (%s).\n' "$when"
    return 0
  fi

  mapfile -t cache_dirs < <(pacman-conf CacheDir 2>/dev/null)
  while IFS=$'\t' read -r name old new origin; do
    file=""
    if [[ "$old" == - ]]; then
      staying+=", $name $new"
    elif ! file="$(_cached_package "$name" "$old")" && [[ "$origin" == foreign ]]; then
      [[ "$new" != - ]] || new=removed
      foreign+=", $name $new (was $old)"
    else
      old_version[$name]="$old" cached[$name]="$file"
      if [[ "$new" == - ]]; then
        removed+=("$name")
      else
        changed+=("$name")
      fi
    fi
  done <<<"$changes"

  printf 'Last good login on TTY1: %s\n' "$when"
  printf 'Packages that changed since then and would go back: %s\n' "${#old_version[@]}"
  while IFS=$'\t' read -r name old new origin; do
    [[ -z "${old_version[$name]:-}" || "$new" == - ]] || printf '  %s %s -> %s\n' "$name" "$new" "$old"
  done <<<"$changes"
  for name in "${removed[@]}"; do
    printf '  %s (removed) -> %s\n' "$name" "${old_version[$name]}"
  done

  if [[ ${#old_version[@]} -gt 0 ]]; then
    # A package in several repositories is described once for each, the first one first.
    while read -r name arch; do
      [[ -n "${architecture[$name]:-}" ]] || architecture[$name]="$arch"
    done < <(
      {
        [[ ${#changed[@]} -eq 0 ]] || LC_ALL=C pacman -Qi -- "${changed[@]}"
        [[ ${#removed[@]} -eq 0 ]] || LC_ALL=C pacman -Si -- "${removed[@]}"
      } 2>/dev/null | awk '/^Name +:/ { name = $3 } /^Architecture +:/ { print name, $3 }'
    )
    while read -r name; do
      in_archive[$name]=1
    done < <(pacman -Sl 2>/dev/null | awk '!seen[$2]++ && $1 ~ /^(core|extra|multilib)(-testing)?$/ { print $2 }')
    for name in "${changed[@]}" "${removed[@]}"; do
      if [[ -n "${cached[$name]}" ]]; then
        files+=("${cached[$name]}")
        from_cache=$((from_cache + 1))
      elif [[ -n "${architecture[$name]:-}" && -n "${in_archive[$name]:-}" ]]; then
        files+=("https://archive.archlinux.org/packages/${name:0:1}/$name/$name-${old_version[$name]}-${architecture[$name]}.pkg.tar.zst")
      else
        missing+=", $name ${old_version[$name]}"
      fi
    done
    if [[ -n "$missing" ]]; then
      log "Nothing was changed, because these old versions are neither in the package cache nor in the Arch Linux Archive: ${missing#, }. Put their package files into ${cache_dirs[0]:-/var/cache/pacman/pkg/} and try again."
      return 1
    fi
    printf 'From the package cache: %s, from the Arch Linux Archive (archive.archlinux.org): %s\n' \
      "$from_cache" "$((${#files[@]} - from_cache))"
  fi
  [[ -z "$staying" ]] || printf 'Installed since then, stay: %s\n' "${staying#, }"
  [[ -z "$foreign" ]] || printf 'Not from a repository, stay as they are: %s\n' "${foreign#, }"
  [[ ${#files[@]} -gt 0 ]] || return 0
  printf 'The next full update (pacman -Syu) brings the newer versions again.\n'
  [[ $preview -eq 0 ]] || return 0

  check_root
  authenticate_sudo 0 "$(desktop_user)"
  if ! sudo pacman -U -- "${files[@]}"; then
    # pacman can also stop in the middle of a transaction, for example on a full disk.
    if [[ "$(package_changes_since "$since")" == "$changes" ]]; then
      log "pacman did not finish, and nothing was changed."
    else
      log "pacman stopped before the end, and some packages changed; see what is left with: $(script_cmd install.sh) --undo-update --dry-run"
    fi
    return 1
  fi
  if LC_ALL=C pacman -Qql -- "${!old_version[@]}" 2>/dev/null |
    awk '/^\/usr\/lib\/modules\/[^\/]+\/(vmlinuz|.+\.ko(\.(zst|xz|gz))?)$/ || /^\/usr\/src\/[^\/]+\/dkms\.conf$/ { found = 1 }
      END { exit !found }'; then
    printf 'Restart the computer to load the restored kernel or modules.\n'
  fi
  problems="$(login_program_problems "$(login_session_launcher 1)")"
  [[ -n "$problems" ]] || return 0
  log "The packages are back, but programs of the next login on TTY1 still cannot open:"
  printf '  %s\n' "${problems//$'\n'/$'\n'  }"
  [[ -z "$foreign" ]] || printf 'These changed too and are from no repository, so they stayed: %s\n' "${foreign#, }"
  return 1
}
