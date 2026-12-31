#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/start-guard.sh: remember the last login that became a working desktop, and ask after a start that did not
#
# The login files run it on TTY1 with the rights of the user (_lightxdm_record_attempt in dotfiles/.bash_profile):
#   watch <file> <pid>  in the background of each start: write the start down, and whether the desktop came up
#   ask <file>          before a start, when the last one did not come up: 0 start the desktop, 3 open the shell
#   tidy <file>         take away what a start with empty settings left
# The file has the last good login in its first line and the starts since then below it:
#   good <seconds since 1970> <boot id> <the program that showed the desktop was there, or ->
#   start <seconds since 1970> <boot id> [<seconds until it ended>]
#   empty <seconds since 1970> <boot id>  (a start with empty settings that worked)
# Nothing here may keep the desktop from starting: every surprise ends the script, and the login goes on.
logins="${2:-}"
empty="${XDG_RUNTIME_DIR:-}/lightxdm-empty"
[[ "$logins" == /* && -d "${logins%/*}" && -O "${logins%/*}" && ! -L "${logins%/*}" && ! -L "$logins" ]] || exit 1
# A FIFO would block.
[[ ! -e "$logins" || -f "$logins" ]] || exit 1
read -r boot </proc/sys/kernel/random/boot_id || exit 1

# Put the lines $@ in the place of the file, unless a later start has written to it.
replace_logins() {
  local new
  mapfile -t lines <"$logins"
  [[ ${#lines[@]} -gt 0 && "${lines[-1]}" == "$mine" ]] || return
  new="$(mktemp -- "$logins.XXXXXX")" || return
  if ! { [[ $# -eq 0 ]] || printf '%s\n' "$@"; } >"$new" || ! { sync -- "$new" || :; } || ! mv -Tf -- "$new" "$logins"; then
    rm -f -- "$new"
  fi
}

# The desktop runs in the place of the login shell, or as its child with return-to-shell.
desktop_runs() {
  kill -0 "$1" && { [[ ! -e "$HOME/.config/lightxdm/return-to-shell" ]] || pgrep -P "$1" >/dev/null; }
}

watch_start() {
  local pid="$1" now begin lived word since before from starts age name fd turns=0 seen="" known="" ready kind=good
  local lines=() good=() launcher="$HOME/.wayland-session"
  # The start command and the shell of each bundled desktop that has one. The shell has to live for ten seconds.
  local -A shells=([startplasma-wayland]=plasmashell [gnome-session]=gnome-shell [cinnamon-session]=cinnamon
    [startbudgielabwc]=budgie-panel [startxfce4]=xfce4-panel [startlxqt]=lxqt-panel [startlxde]=lxpanel
    [mate-session]=mate-panel)
  # Without ps a desktop looks like a black screen, so nothing is written down.
  command -v ps >/dev/null || return
  # The lock of the login file came along, and would turn the next login away.
  for fd in "/proc/$$/fd"/*; do
    [[ "${fd##*/}" -lt 3 || "$fd" -ef "${BASH_SOURCE[0]}" ]] || { fd="${fd##*/}" && exec {fd}<&-; }
  done
  printf -v now '%(%s)T' -1
  # Lifetimes come from the uptime: the time of day can jump by hours when the network sets it, often during the login.
  read -r begin _ </proc/uptime || return
  mine="start $now $boot"
  # On the disk at once: a computer that freezes now is switched off by hand.
  printf '%s\n' "$mine" >>"$logins" || return
  sync -- "$logins"
  [[ ! -d "$empty" ]] || kind=empty

  mapfile -t lines <"$logins"
  [[ "${lines[0]}" != "good "* ]] || good=("${lines[0]}")
  read -r word since _ before from <<<"${lines[0]}"
  # Only a login that had a shell can miss one now. The start file says which one: an update of lightXDM writes that file anew,
  # and it can name another desktop. When it names none, the shell of that login counts, unless the file is newer or that
  # login came from the other start file.
  [[ -x "$launcher" ]] || launcher="$HOME/.xinitrc"
  starts="$(sed -E 's/(^|[[:blank:]])#.*//; /^[[:blank:]]*(echo|printf) /d' -- "$launcher" | grep -Fowf <(printf '%s\n' "${!shells[@]}") | sort -u)"
  if [[ "$word" != good ]]; then
    before=-
  elif [[ "$before" != - && -n "${shells[${starts:-none}]:-}" ]]; then
    before="${shells[$starts]}"
  elif ! { [[ "$since" =~ ^[0-9]+$ && "$HOME/${from:-${launcher##*/}}" == "$launcher" ]] && (($(stat -Lc %Y -- "$launcher") <= since)); }; then
    before=-
  fi

  # systemd ends this script, with SIGTERM and SIGHUP together, when the computer shuts down in order. That is no failure
  # of a desktop that was there.
  trap '' HUP
  trap '[[ -z "$seen" && "$before" != - ]] || replace_logins "${lines[@]:0:${#lines[@]}-1}"; exit' TERM
  while :; do
    sleep 1 &
    wait "$!"
    turns=$((turns + 1))
    read -r lived _ </proc/uptime
    lived=$((${lived%.*} - ${begin%.*}))
    if ! desktop_runs "$pid"; then
      replace_logins "${lines[@]:0:${#lines[@]}-1}" "$mine $lived"
      return
    fi
    seen="" ready=""
    while read -r age name; do
      if [[ " ${shells[*]} " != *" $name "* ]] || ((age > lived + 1)); then
        continue
      fi
      seen="$name" known=1
      ((age < 10)) || { ready="$name" && break; }
    done < <(ps -o etimes=,comm= -u "$UID")
    # A known shell that starts over and over is no desktop without one. These two limits count turns, because the uptime goes
    # on while the computer sleeps.
    [[ "$before" != - || -n "$known" ]] || ((turns < 30)) || ready=-
    # --start-locked removes its folder when it has seen the screen lock.
    if [[ -n "$ready" && ( -z "${LIGHTXDM_START_LOCKED:-}" || ! -d "${START_LOCKED_RUN_DIR:-/run/lightxdm/start-locked}" ) ]]; then
      break
    fi
    ((turns < 90)) || return
  done
  trap '' TERM
  printf -v now '%(%s)T' -1
  if [[ "$kind" == empty ]]; then
    replace_logins "${good[@]}" "empty $((now - lived)) $boot"
  else
    # lightXDM 1.9.0 reads the rest of the line as the name of a shell, and --undo-update can bring that version back. So
    # nothing follows a dash.
    [[ "$ready" == - ]] || ready+=" ${launcher##*/}"
    replace_logins "good $((now - lived)) $boot $ready"
  fi
}

# One start with empty settings: the start blocks put this script before the start file. The wallet is not in these folders.
write_empty_start() {
  # A program that end_empty_start stopped may have written into the folders of the earlier start since.
  [[ -n "${XDG_RUNTIME_DIR:-}" && -O "$XDG_RUNTIME_DIR" ]] && rm -rf -- "$empty" && mkdir -m 700 -- "$empty" || return 1
  if mkdir -- "$empty/config" "$empty/cache" && {
    printf '#!/bin/sh\n# Written by lightXDM for one start of the desktop with empty settings.\nguard=%q logins=%q\n' "${BASH_SOURCE[0]}" "$logins"
    cat <<'EOF'
empty="${0%/*}"
rm -f -- "$0"
export XDG_CONFIG_HOME="$empty/config" XDG_CACHE_HOME="$empty/cache"
# The services that keep the settings of GNOME, Xfce and others belong to the service manager of the user, and only some
# desktops tell it about these folders. Services that run have the user's own. They come back by themselves.
timeout 3 dbus-update-activation-environment --systemd XDG_CONFIG_HOME XDG_CACHE_HOME 2>/dev/null
timeout 3 systemctl --user stop dconf.service xfconfd.service 2>/dev/null
"$@"
status=$?
unset XDG_CONFIG_HOME XDG_CACHE_HOME
"$guard" tidy "$logins" || rm -rf -- "$empty"
exit "$status"
EOF
  } >"$empty/start" && chmod 700 -- "$empty/start"; then
    return
  fi
  rm -rf -- "$empty"
  return 1
}

# Take away what such a start left: its folders in the service manager of the user, the programs that still use them, and
# the folders.
end_empty_start() {
  local file
  XDG_CONFIG_HOME="" XDG_CACHE_HOME="" timeout 3 dbus-update-activation-environment XDG_CONFIG_HOME XDG_CACHE_HOME
  timeout 3 systemctl --user unset-environment XDG_CONFIG_HOME XDG_CACHE_HOME
  while IFS= read -r file; do
    file="${file#/proc/}" && kill "${file%%/*}"
  done < <(grep -lzFx -- "XDG_CONFIG_HOME=$empty/config" /proc/[0-9]*/environ)
  rm -rf -- "$empty"
} 2>/dev/null

# Print what is known of the failed start, with at most $1 causes and $2 packages. The variables are those of the caller.
failure_text() {
  local change name old new
  if ((${#problems[@]} > 0)); then
    printf '\n  These programs cannot open:\n'
    printf '    %s\n' "${problems[@]:0:$1}"
    ((${#problems[@]} <= $1)) || printf '    ... and %d more\n' "$((${#problems[@]} - $1))"
  fi
  if ((${#unfinished[@]} > 0)); then
    printf '\n'
    printf '  %s\n' "${unfinished[@]}"
  fi
  if [[ -z "$since" ]]; then
    printf '\n  No good login is recorded yet, so what changed since then is unknown.\n'
  elif [[ -z "$told" ]]; then
    printf "\n  What changed since the last good login (%(%F %H:%M)T) cannot be told from pacman's log and its lists.\n" "$since"
  elif ((${#changes[@]} == 0)); then
    printf '\n  No package changed since the last good login (%(%F %H:%M)T).\n' "$since"
    [[ "$word" == empty || ${#problems[@]} -gt 0 ]] || printf '  The key e tells whether it starts without your own settings.\n'
  else
    printf '\n  Packages changed since the last good login (%(%F %H:%M)T): %d\n' "$since" "${#changes[@]}"
    for change in "${changes[@]:0:$2}"; do
      IFS=$'\t' read -r name old new _ <<<"$change"
      case "$old $new" in
        "- "*) printf '    %s %s (installed)\n' "$name" "$new" ;;
        *" -") printf '    %s %s (removed)\n' "$name" "$old" ;;
        *) printf '    %s %s -> %s\n' "$name" "$old" "$new" ;;
      esac
    done
    (($2 == 0 || ${#changes[@]} <= $2)) || printf '    ... and %d more\n' "$((${#changes[@]} - $2))"
  fi
}

ask_after_failed_start() {
  local lines=() word at boot_then lasted since="" told="" problems=() unfinished=() changes=() wait_for=() key="" failed=0
  local back=0 change old origin text most rows columns i
  local first='^(linux|linux-.*|nvidia.*|mesa|systemd|glibc|qt6-(base|declarative|wayland)|kwin|plasma-workspace|kscreenlocker|gnome-shell|mutter|gtk[34]|labwc|wlroots.*|xorg-server|libdrm|wayland)$'
  # As in the key-press window no key ends the login files or stops the output. Ctrl-C is the key for the shell.
  if saved="$(stty -g 2>/dev/null)"; then
    trap 'stty "$saved"' EXIT
    stty -echo intr undef quit undef susp undef -ixon
  fi
  # The watcher of the last start looks every second, so it can still be about to write how long the desktop lived.
  for ((i = 0; i < 8; i++)); do
    pgrep -u "$UID" -f "${BASH_SOURCE[0]##*/} watch" >/dev/null || break
    sleep 0.25
  done
  mapfile -t lines <"$logins"
  [[ ${#lines[@]} -gt 0 ]] || return 1
  read -r word at boot_then lasted _ <<<"${lines[-1]}"
  [[ "$word" == @(start|empty) && "$at" =~ ^[1-9][0-9]{0,10}$ && "$boot_then" =~ ^[0-9a-f-]{36}$ &&
    "$lasted" =~ ^(0|[1-9][0-9]{0,5})?$ ]] || return 1
  for ((i = ${#lines[@]} - 1; i >= 0; i--)); do
    [[ "${lines[i]}" == "start "* ]] || break
    failed=$((failed + 1))
  done
  [[ ! -d "$empty" ]] || end_empty_start
  # shellcheck source=/dev/null
  source "${BASH_SOURCE[0]%/*}/../install.sh" || return 1
  set +e

  printf '\e[0m\e[H\e[2J\n\e[1m'
  if [[ "$word" == empty ]]; then
    printf '  The start with empty settings worked. The ones before it, with your own settings, did not.\n'
  elif [[ -n "$lasted" ]]; then
    printf '  The desktop ended %d s after its start at %(%H:%M)T.\n' "$lasted" "$at"
  elif [[ "$boot_then" == "$boot" ]]; then
    printf '  The desktop that started at %(%H:%M)T never became ready.\n' "$at"
  else
    printf '  The computer went down before the desktop that started on %(%F at %H:%M)T was ready.\n' "$at"
  fi
  printf '\e[0m'

  mapfile -t problems < <(login_program_problems 2>/dev/null)
  mapfile -t unfinished < <(unfinished_update 2>/dev/null)
  if since="$(last_good_login)" && text="$(package_changes_since "$since" 2>/dev/null)"; then
    told=1
    [[ -z "$text" ]] || mapfile -t changes < <(awk -F'\t' -v first="$first" \
      '$1 ~ first { print; next } { rest = rest $0 "\n" } END { printf "%s", rest }' <<<"$text")
  fi
  for change in "${changes[@]}"; do
    IFS=$'\t' read -r _ old _ origin <<<"$change"
    # These can go back. Others need their old file in pacman's cache, which only --undo-update looks for.
    [[ "$old" == - || "$origin" != repo ]] || back=1
  done
  # Only a computer that logs in by itself goes on without a key, and only while it is no restart after a freeze.
  if [[ "$word" == start && "$boot_then" == "$boot" && $failed -lt 3 &&
    "$(timeout 3 systemctl show -p ExecStart --value getty@tty1.service 2>/dev/null)" == *--autologin* ]]; then
    wait_for=(-t 20)
  fi
  # What leaves a text console at the top is gone, and with a big font it has as few as 25 lines. The first line and the
  # question take 11 of them, and the count-down 2 more.
  read -r rows columns <<<"$(stty size 2>/dev/null)"
  ((rows > 0 && columns > 0)) || rows=25 columns=80
  for most in 4:6 2:3 1:0; do
    text="$(failure_text "${most%:*}" "${most#*:}")"
    (($(fold -w "$columns" <<<"$text" | wc -l) + 11 + ${#wait_for[@]} > rows)) || break
  done
  printf '%s\n' "$text"

  # What was typed before the question is no answer to it.
  while [[ -t 0 ]] && read -rsn1 -t 0.01 key; do
    [[ "$key" != $'\003' ]] || return 3
  done
  printf '\n  Enter  start the desktop\n'
  printf '  e      start it once with empty settings; your own stay as they are\n'
  ((back == 0)) || printf '  b      take the packages back to the versions of the last good login\n'
  printf '  s      open a shell\n'
  [[ "$word" == empty ]] || printf '  w      it did work: start the desktop, and count that start as a good login\n'
  printf '\n'
  [[ ${#wait_for[@]} -eq 0 ]] || printf '  The desktop starts by itself in 20 s; any other key stops that.\n\n'
  while :; do
    read -rsn1 "${wait_for[@]}" key || { [[ $? -gt 128 ]] && return 0 || return 1; }
    wait_for=()
    case "${key,,}" in
      "") return 0 ;;
      e)
        write_empty_start && return 0
        printf '  Could not write the empty settings below XDG_RUNTIME_DIR (%s).\n' "${XDG_RUNTIME_DIR:-not set}"
        ;;
      b)
        ((back > 0)) || continue
        # Here Ctrl-C ends pacman, and the question comes again. No other key may stop pacman halfway.
        [[ -z "$saved" ]] || stty "$saved" quit undef susp undef -ixon
        trap : INT
        bash "$SCRIPT_DIR/install.sh" --undo-update
        [[ -z "$saved" ]] || stty -echo intr undef
        while [[ -t 0 ]] && read -rsn1 -t 0.01 key; do :; done
        read -rsn1 -p $'\nPress a key to go on. ' key
        [[ -z "$saved" ]] || stty "$saved"
        exec "$BASH" "${BASH_SOURCE[0]}" ask "$logins"
        ;;
      s | $'\003')
        printf '  lightxdm-install --doctor looks for the cause, lightxdm-install --session-log shows the log of the desktop.\n\n'
        return 3
        ;;
      w)
        # A desktop whose panel somebody replaced looks like a black screen from here, at every login.
        [[ "$word" == start ]] || continue
        mine="${lines[-1]}"
        replace_logins "good $at $boot_then -"
        return 0
        ;;
      $'\e') while read -rsn1 -t 0.05; do :; done ;;
    esac
  done
}

case "${1:-}" in
  watch) exec 2>/dev/null; watch_start "${3:-}" ;;
  ask) ask_after_failed_start ;;
  tidy) end_empty_start ;;
  *) exit 1 ;;
esac
