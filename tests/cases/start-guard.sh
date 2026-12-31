#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Record of the starts, the question after one that failed and the unfinished update; sourced by tests/run.sh.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC1090,SC1091,SC2016,SC2030,SC2031,SC2034,SC2154,SC2317,SC2329

guard_boot=11111111-2222-3333-4444-555555555555
guard_old=99999999-2222-3333-4444-555555555555

# Make a home and a copy of lib/start-guard.sh below $1. The copy reads the uptime and the boot id from files, and its
# count-down is short. The other programs of the computer are stand-ins.
guard_fixture() {
  local dir="$1" name
  mkdir -p "$dir/sim/lib" "$dir/bin" "$dir/home/.local/state/lightxdm" "$dir/home/.config/lightxdm"
  mkdir -m 700 "$dir/run"
  ln -s "$REPO_ROOT/dotfiles" "$dir/sim/dotfiles"
  ln -s "$REPO_ROOT/install.sh" "$dir/sim/install.sh"
  ln -s "$REPO_ROOT"/lib/*.sh "$dir/sim/lib/"
  rm "$dir/sim/lib/start-guard.sh"
  sed -e "s|/proc/uptime|$dir/uptime|g" -e "s|/proc/sys/kernel/random/boot_id|$dir/boot|" -e 's/(-t 20)/(-t 0.3)/' \
    "$REPO_ROOT/lib/start-guard.sh" >"$dir/sim/lib/start-guard.sh"
  [[ "$(grep -c "$dir/uptime\|$dir/boot\|(-t 0.3)" "$dir/sim/lib/start-guard.sh")" -eq 4 ]] || return 1
  echo '1000.00 0' >"$dir/uptime"
  echo "$guard_boot" >"$dir/boot"
  printf '#!/bin/sh\n' >"$dir/home/.xinitrc"
  touch -d '2020-01-01' "$dir/home/.xinitrc"
  # Each second of the watcher takes no time. The file at-<uptime> holds what happens then.
  cat >"$dir/bin/sleep" <<'EOF'
#!/bin/bash
dir="${0%/bin/*}"
[[ "$1" == 1 ]] || exit 0
read -r now _ <"$dir/uptime"
now=$((${now%.*} + 1))
echo "$now.00 0" >"$dir/uptime"
[[ ! -e "$dir/at-$now" ]] || . "$dir/at-$now"
EOF
  # A line of the file shells is a program with the uptime of its start and of its end.
  cat >"$dir/bin/ps" <<'EOF'
#!/bin/bash
dir="${0%/bin/*}"
[[ "$*" == "-o etimes=,comm= -u $UID" ]] || exit 1
read -r now _ <"$dir/uptime"
echo '   999 kwin_wayland'
while read -r name from to; do
  ((${now%.*} < from || ${now%.*} >= to)) || printf '%6d %s\n' "$((${now%.*} - from))" "$name"
done <"$dir/shells"
EOF
  printf '#!/bin/bash\necho "$*" >>"${0%%/bin/*}/synced"\n' >"$dir/bin/sync"
  # The service manager and the bus of the user write down what they are told. A terminal has the size in the file size.
  cat >"$dir/bin/systemctl" <<'EOF'
#!/bin/bash
[[ "$1" == --user ]] || exec cat "${0%/bin/*}/getty" 2>/dev/null
echo "systemctl $*" >>"${0%/bin/*}/calls"
EOF
  printf '#!/bin/bash\necho "bus $* [${XDG_CONFIG_HOME-unset}]" >>"${0%%/bin/*}/calls"\n' >"$dir/bin/dbus-update-activation-environment"
  printf '#!/bin/bash\n[[ "$1" == size ]] || exec /usr/bin/stty "$@"\ncat "${0%%/bin/*}/size" 2>/dev/null\n' >"$dir/bin/stty"
  # pacman, its log and the loader answer from files.
  printf '#!/bin/bash\ncat "${0%%/bin/*}/pacman$1" 2>/dev/null\n' >"$dir/bin/pacman"
  printf '#!/bin/bash\n[[ -e "${0%%/bin/*}/pacman-runs" || "$1" != -x ]] && exec /usr/bin/pgrep "$@"\nexit 1\n' >"$dir/bin/pgrep"
  printf '#!/bin/bash\n[[ ! -e "${0%%/bin/*}/${3##*/}.ldd" ]] || cat "${0%%/bin/*}/${3##*/}.ldd"\n' >"$dir/bin/ldd"
  chmod +x "$dir/bin"/* "$dir/sim/lib/start-guard.sh"
  : >"$dir/shells"
}

# Run command $2... in the environment of fixture $1, in the place of this shell when guard_exec is exec.
guard_env() {
  local dir="$1"
  shift
  ${guard_exec:-} env -u SHELLOPTS -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u DBUS_SESSION_BUS_ADDRESS HOME="$dir/home" XDG_RUNTIME_DIR="$dir/run" TZ=UTC \
    PACMAN_LOG_FILE="$dir/pacman.log" PACMAN_DB_DIR="$dir/db" PATH="$dir/bin:/usr/bin:/bin" "$@"
}

# The watcher. $1 is the row, $2 what has to be in logins at the end; T stands for the time of this start.
start_watch_case() (
  local row="$1" want="$2" dir="$TMP_DIR/start-watch-$1" old="good 1767085920 $guard_old plasmashell" got before
  local logins="$dir/home/.local/state/lightxdm/logins" desktop command=(sleep 300) limit=() lock_fd early=35 rc=0
  guard_fixture "$dir" || { echo "the copy of the script"; exit 1; }
  if [[ "$row" != @(bundled-*|renewed-other|*-x11) ]]; then
    mv "$dir/home/.xinitrc" "$dir/home/.wayland-session"
    chmod +x "$dir/home/.wayland-session"
  fi
  echo "$old" >"$logins"
  local shutdown='kill -TERM $PPID'
  # The parent needs a moment to take note of the end.
  local ends='pid="$(<"$dir/desktop")"; kill "$pid"; while kill -0 "$pid" 2>/dev/null; do /usr/bin/sleep 0.01; done'
  case "$row" in
    good)
      echo 'plasmashell 1003 9999' >"$dir/shells"
      # What a --start-locked that was killed left does not count for an ordinary login.
      export START_LOCKED_RUN_DIR="$dir"
      ;;
    good-x11) echo 'xfce4-panel 1003 9999' >"$dir/shells" ;;
    # The shell of locked-gone ends before the lock comes.
    locked-ended | locked-late | locked-gone)
      export LIGHTXDM_START_LOCKED=1 START_LOCKED_RUN_DIR="$dir/run/start-locked"
      mkdir "$START_LOCKED_RUN_DIR"
      echo "plasmashell 1003 $([[ "$row" == locked-gone ]] && echo 1015 || echo 9999)" >"$dir/shells"
      if [[ "$row" == locked-ended ]]; then
        echo "$shutdown" >"$dir/at-1020"
      else
        echo 'rmdir "$START_LOCKED_RUN_DIR"' >"$dir/at-1018"
      fi
      ;;
    ended) echo "$ends" >"$dir/at-1002" ;;
    shutdown)
      echo 'plasmashell 1002 9999' >"$dir/shells"
      echo "$shutdown" >"$dir/at-1006"
      ;;
    shutdown-early) echo "$shutdown" >"$dir/at-1006" ;;
    # The shell of another session of the account is older than this start.
    black) echo 'plasmashell 900 9999' >"$dir/shells" ;;
    # The first login of all. A shell that dies every four seconds runs at no moment for ten.
    crashing)
      rm "$logins"
      for ((before = 1001; before < 1095; before += 5)); do echo "plasmashell $before $((before + 4))"; done >"$dir/shells"
      ;;
    chosen) touch -d '2026-06-01' "$dir/home/.wayland-session" ;;
    # The last good login came from the other start file, or from this one, which names none of the known desktops.
    switched-x11) sed -i 's/$/ .wayland-session/' "$logins" ;;
    switched-wayland) sed -i 's/plasmashell/xfce4-panel .xinitrc/' "$logins" ;;
    same-x11) sed -i 's/$/ .xinitrc/' "$logins" ;;
    same-wayland) sed -i 's/plasmashell/lxqt-panel .wayland-session/' "$logins" ;;
    unknown) sed -i 's/plasmashell/-/' "$logins" ;;
    # An update has just written the start file of the same desktop anew, or of another one.
    renewed) printf 'exec /usr/bin/startplasma-wayland\n' >>"$dir/home/.wayland-session" ;;
    renewed-other) printf '# not startplasma-wayland\nexec startxfce4 # as before\n' >>"$dir/home/.xinitrc" ;;
    # Each bundled start file that has a panel names it, so it is missed right after an update.
    bundled-*)
      got="$REPO_ROOT/dotfiles/.wayland-session-${row#*-}" before=.wayland-session
      [[ -e "$got" ]] || got="$REPO_ROOT/dotfiles/.xinitrc-${row#*-}" before=.xinitrc
      cp "$got" "$dir/home/$before"
      chmod +x "$dir/home/$before"
      ;;
    # Only a comment or a message, or two desktops: that names none.
    renewed-comment) printf '# exec startplasma-wayland\necho "no startplasma-wayland"\nexec sway # not startxfce4\n' >>"$dir/home/.wayland-session" ;;
    renewed-two) printf 'exec startplasma-wayland\nexec startxfce4\n' >>"$dir/home/.wayland-session" ;;
    # At the last good login another panel ran, and this one does not come either.
    replaced)
      sed -i 's/plasmashell/-/' "$logins"
      printf 'exec startplasma-wayland\n' >>"$dir/home/.wayland-session"
      touch -d '2020-01-01' "$dir/home/.wayland-session"
      ;;
    # The lid is closed for 200 s during the start. The desktop comes after it, or ends without one.
    slept)
      echo 'echo "1205.00 0" >"$dir/uptime"' >"$dir/at-1005"
      echo 'plasmashell 1207 9999' >"$dir/shells"
      early=235
      ;;
    slept-unknown)
      sed -i 's/plasmashell/-/' "$logins"
      echo 'echo "1205.00 0" >"$dir/uptime"' >"$dir/at-1005"
      echo "$ends" >"$dir/at-1210"
      ;;
    empty)
      mkdir "$dir/run/lightxdm-empty"
      echo 'plasmashell 1003 9999' >"$dir/shells"
      ;;
    return-to-shell)
      : >"$dir/home/.config/lightxdm/return-to-shell"
      command=(bash -c '/usr/bin/sleep 300 & echo "$!" >"$1/child"; wait; exec /usr/bin/sleep 300' _ "$dir")
      echo "${ends/desktop/child}" >"$dir/at-1004"
      ;;
    later)
      echo 'plasmashell 1003 9999' >"$dir/shells"
      echo 'echo "start 1767099999 later" >>"$HOME/.local/state/lightxdm/logins"' >"$dir/at-1005"
      ;;
    no-ps)
      rm "$dir/bin/ps"
      ln -s /usr/bin/{env,bash,mktemp,mv,rm,stat,sleep} "$dir/bin/" 2>/dev/null
      ;;
    no-sync)
      echo 'plasmashell 1003 9999' >"$dir/shells"
      printf '#!/bin/sh\nexit 127\n' >"$dir/bin/sync"
      ;;
    linked)
      mv "$logins" "$dir/elsewhere"
      ln -s "$dir/elsewhere" "$logins"
      ;;
    fifo)
      rm "$logins"
      mkfifo "$logins"
      limit=(timeout 10)
      ;;
  esac
  # A parent that waits, as login does: without one the ended desktop stays as a zombie.
  (PATH="/usr/bin:/bin"; "${command[@]}" & echo "$!" >"$dir/desktop"; wait) 2>/dev/null &
  until [[ -s "$dir/desktop" && ( "$row" != return-to-shell || -s "$dir/child" ) ]]; do /usr/bin/sleep 0.02; done
  desktop="$(<"$dir/desktop")"
  # The login file starts the watcher while it holds this lock.
  exec {lock_fd}<"$dir/home"
  flock "$lock_fd"
  [[ "$row" != good ]] || echo 'flock -n "$HOME" true || echo held >"$dir/lock"' >"$dir/at-1002"
  before="$EPOCHSECONDS"
  if [[ "$row" == no-ps ]]; then
    HOME="$dir/home" PATH="$dir/bin" "$dir/sim/lib/start-guard.sh" watch "$logins" "$desktop" &
  else
    guard_exec="exec" guard_env "$dir" "${limit[@]}" "$dir/sim/lib/start-guard.sh" watch "$logins" "$desktop" &
  fi
  exec {lock_fd}<&-
  wait "$!" || rc=$?
  kill "$desktop" "$(cat "$dir/child" 2>/dev/null)" 2>/dev/null || :
  [[ $rc -ne 124 ]] || { echo "the watcher hangs"; exit 1; }
  if [[ "$row" == fifo ]]; then
    got="$(stat -c %F "$logins")"
  else
    # The time of a good login is worked out at its end: ten seconds and more of the stand-in took no time here.
    got="$(awk -v now="$before" -v early="$early" '$2 > 1767099999 { $2 = ($2 >= now - early && $2 <= now + 20) ? "T" : "wrong time " $2 - now } { print }' "$logins")"
  fi
  [[ "$got" == "$want" ]] || { printf '%s, wanted:\n%s\n' "$got" "$want"; exit 1; }
  [[ "$row" != locked-late || ! -d "$START_LOCKED_RUN_DIR" ]] || { echo "good before the lock"; exit 1; }
  [[ ! -e "$dir/lock" ]] || { echo "the watcher keeps the lock of the login file"; exit 1; }
  [[ "$row" != good || "$(sed -n 1p "$dir/synced")" == "-- $logins" ]] || { echo "the start is not on the disk at once"; exit 1; }
  got="$(cd "${logins%/*}" && echo *)"
  [[ "$got" == logins ]] || { echo "left behind: $got"; exit 1; }
)
guard_last="good 1767085920 $guard_old plasmashell"
guard_now="good T $guard_boot plasmashell .wayland-session"
for guard_row in \
  "good|$guard_now" \
  "good-x11|good T $guard_boot xfce4-panel .xinitrc" \
  "locked-ended|$guard_last" \
  "locked-late|$guard_now" \
  "locked-gone|$guard_last"$'\n'"start T $guard_boot" \
  "ended|$guard_last"$'\n'"start T $guard_boot 2" \
  "shutdown|$guard_last" \
  "shutdown-early|$guard_last"$'\n'"start T $guard_boot" \
  "black|$guard_last"$'\n'"start T $guard_boot" \
  "crashing|start T $guard_boot" \
  "chosen|good T $guard_boot -" \
  switched-{x11,wayland}"|good T $guard_boot -" \
  "same-x11|$guard_last .xinitrc"$'\n'"start T $guard_boot" \
  "same-wayland|${guard_last/plasmashell/lxqt-panel} .wayland-session"$'\n'"start T $guard_boot" \
  "unknown|good T $guard_boot -" \
  "renewed|$guard_last"$'\n'"start T $guard_boot" \
  "renewed-other|$guard_last"$'\n'"start T $guard_boot" \
  bundled-{plasma,gnome,budgie,xfce,lxqt,lxde,mate,cinnamon}"|$guard_last"$'\n'"start T $guard_boot" \
  "bundled-i3|good T $guard_boot -" \
  "renewed-comment|good T $guard_boot -" \
  "renewed-two|good T $guard_boot -" \
  "replaced|good T $guard_boot -" \
  "slept|$guard_now" \
  "slept-unknown|${guard_last/plasmashell/-}"$'\n'"start T $guard_boot 210" \
  "empty|$guard_last"$'\n'"empty T $guard_boot" \
  "return-to-shell|$guard_last"$'\n'"start T $guard_boot 4" \
  "later|$guard_last"$'\n'"start T $guard_boot"$'\n'"start 1767099999 later" \
  "no-ps|$guard_last" \
  "no-sync|$guard_now" \
  "linked|$guard_last" \
  "fifo|fifo"; do
  if guard_report="$(start_watch_case "${guard_row%%|*}" "${guard_row#*|}" 2>&1)"; then
    pass "start-guard.sh watch writes down what became of a start (${guard_row%%|*})"
  else
    fail "start-guard.sh watch (${guard_row%%|*}): $guard_report"
  fi
done
unset -f start_watch_case

# The question. at is 14:02 on 2026-12-30, the last good login was at 09:12.
start_question_case() (
  local row="$1" dir="$TMP_DIR/start-question-$1" at=1798639320 out rc line key i
  local logins="$dir/home/.local/state/lightxdm/logins" good="good 1798621920 $guard_old plasmashell"
  guard_fixture "$dir" || { echo "the copy of the script"; exit 1; }
  local ended="start $at $guard_boot 2" keys_help='  Enter  start the desktop
  e      start it once with empty settings; your own stay as they are'
  mkdir "$dir/db"
  printf '%s\n' '[2026-12-29T10:00:00+0000] [ALPM] transaction completed' '[2026-12-30T10:00:00+0000] [ALPM] transaction started' \
    '[2026-12-30T10:00:01+0000] [ALPM] upgraded linux (6.17.1.arch1-1 -> 6.17.2.arch1-1)' \
    '[2026-12-30T10:00:01+0000] [ALPM] upgraded aaa (1-1 -> 2-1)' \
    '[2026-12-30T10:00:02+0000] [ALPM] transaction completed' >"$dir/pacman.log"
  printf 'linux 6.17.2.arch1-1\naaa 2-1\n' >"$dir/pacman-Q"
  printf 'core linux x\nextra aaa x\n' >"$dir/pacman-Sl"
  # ask <what is in logins> <keys>: status in rc, the screen without its first control codes in out.
  ask() {
    printf '%s\n' "$1" >"$logins"
    rc=0
    out="$(printf %s "$2" | guard_env "$dir" timeout 20 "$dir/sim/lib/start-guard.sh" ask "$logins" 2>&1)" || rc=$?
    out="${out//$'\e['[012][mJ]/}"
    out="${out//$'\e[H'/}"
  }
  # expect <label> <status> <what logins holds then>
  expect() {
    [[ $rc -eq $2 && "$(<"$logins")" == "$3" ]] ||
      { printf '%s: rc=%s, logins:\n%s\n%s\n' "$1" "$rc" "$(<"$logins")" "$out"; exit 1; }
  }
  # shows <text>, hides <text>
  shows() { [[ "$out" == *"$1"* ]] || { printf 'does not show [%s]:\n%s\n' "$1" "$out"; exit 1; }; }
  hides() { [[ "$out" != *"$1"* ]] || { printf 'shows [%s]:\n%s\n' "$1" "$out"; exit 1; }; }

  case "$row" in
    screen)
      # A Qt that does not fit, as the loader tells it. The start file of the next login names the programs.
      printf 'exec startplasma-wayland\n' >"$dir/home/.wayland-session"
      chmod +x "$dir/home/.wayland-session"
      printf '\177ELF' | tee "$dir/bin/kwin_wayland" "$dir/bin/plasmashell" >"$dir/bin/startplasma-wayland"
      chmod +x "$dir/bin"/{kwin_wayland,plasmashell,startplasma-wayland}
      printf "%s: /usr/lib/libQt6Qml.so.6: version \`Qt_6.12' not found (required by x)\n" "$dir/bin/kwin_wayland" >"$dir/kwin_wayland.ldd"
      for ((i = 1; i <= 9; i++)); do
        echo "[2026-12-30T10:00:01+0000] [ALPM] installed new$i (1-1)" >>"$dir/pacman.log"
        echo "new$i 1-1" >>"$dir/pacman-Q"
      done
      ask "$good"$'\n'"$ended" $'\n'
      expect screen 0 "$good"$'\n'"$ended"
      [[ "$out" == "
  The desktop ended 2 s after its start at 14:02.

  These programs cannot open:
    kwin_wayland needs Qt_6.12 of libQt6Qml.so.6, which /usr/lib/libQt6Qml.so.6 does not have.

  Packages changed since the last good login (2026-12-30 09:12): 11
    linux 6.17.1.arch1-1 -> 6.17.2.arch1-1
    aaa 1-1 -> 2-1
    new1 1-1 (installed)
    new2 1-1 (installed)
    new3 1-1 (installed)
    new4 1-1 (installed)
    ... and 5 more

$keys_help
  b      take the packages back to the versions of the last good login
  s      open a shell
  w      it did work: start the desktop, and count that start as a good login" ]] || { printf 'the screen:\n%s\n' "$out"; exit 1; }
      ;;
    size)
      # Five causes, both lines about pacman and seven packages: more than a console of 25 lines has.
      for i in 1 2 3 4 5; do
        echo "kwin_wayland (kwin 6.8.4-3) and plasmashell (plasma-workspace 6.8.4-1) need Qt_6.12 of libQt6Qml.so.$i, which qt6-declarative 6.11.1-1 does not have."
      done >"$dir/causes"
      rm "$dir/sim/install.sh"
      printf 'source %q\nlogin_program_problems() { cat %q; }\n' "$REPO_ROOT/install.sh" "$dir/causes" >"$dir/sim/install.sh"
      for ((i = 1; i <= 5; i++)); do
        echo "[2026-12-30T10:00:01+0000] [ALPM] installed new$i (1-1)" >>"$dir/pacman.log"
        echo "new$i 1-1" >>"$dir/pacman-Q"
      done
      echo '[2026-12-30T10:00:03+0000] [ALPM] transaction started' >>"$dir/pacman.log"
      : >"$dir/db/db.lck"
      echo '{ argv[]=/usr/bin/agetty --autologin amy --noclear tty1 linux }' >"$dir/getty"
      # The text ends with two line ends. It needs one line more than it fills, for the answer to a key.
      echo '200 180' >"$dir/size"
      ask "$good"$'\n'"$ended" $'\n'
      i="$(fold -w 180 <<<"$out"$'\n\n' | wc -l)"
      for line in "$((i + 1)) 180|4 6" "$i 180|2 3" "25 80|1 0" "33 100|2 3" "0 0|1 0" "|1 0"; do
        echo "${line%|*}" >"$dir/size"
        read -r key i <<<"${line#*|}"
        ask "$good"$'\n'"$ended" $'\n'
        expect "size ${line%|*}" 0 "$good"$'\n'"$ended"
        [[ "$(grep -c 'kwin_wayland (kwin' <<<"$out")" -eq "$key" ]] || { printf 'size %s: not %s causes:\n%s\n' "$line" "$key" "$out"; exit 1; }
        [[ "$(grep -c -e ' -> ' -e '(installed)$' <<<"$out")" -eq "$i" ]] || { printf 'size %s: not %s packages:\n%s\n' "$line" "$i" "$out"; exit 1; }
        shows '  The desktop ended 2 s after its start at 14:02.'
        shows '  The lock file of pacman is there'
        shows '  Packages changed since the last good login (2026-12-30 09:12): 7'
        shows "    ... and $((5 - key)) more"
        read -r key i <<<"${line%|*}"
        ((${key:-0} > 0)) || key=25 i=80
        [[ "$(fold -w "$i" <<<"$out"$'\n\n' | wc -l)" -le "$key" ]] || { printf 'size %s: too long:\n%s\n' "$line" "$out"; exit 1; }
      done
      hides '    ... and 7 more'
      ;;
    texts)
      ask "$good"$'\n'"start $at $guard_boot" ""
      expect "end of the input" 1 "$good"$'\n'"start $at $guard_boot"
      shows '  The desktop that started at 14:02 never became ready.'
      hides 'starts by itself'
      ask "start $at $guard_old" s
      expect "other boot" 3 "start $at $guard_old"
      shows '  The computer went down before the desktop that started on 2026-12-30 at 14:02 was ready.'
      shows '  No good login is recorded yet'
      hides '  b      '
      # After empty settings that worked there is nothing for w to mark.
      ask "$good"$'\n'"empty $at $guard_boot" w
      expect empty 1 "$good"$'\n'"empty $at $guard_boot"
      shows '  The start with empty settings worked. The ones before it, with your own settings, did not.'
      hides '  w      '
      # Only installed packages do not go back, and what cannot be told is not "nothing".
      ask "good 1798700000 $guard_old plasmashell"$'\n'"$ended" b
      expect "nothing changed" 1 "good 1798700000 $guard_old plasmashell"$'\n'"$ended"
      shows '  No package changed since the last good login (2026-12-31 06:53).'
      hides '  b      '
      rm "$dir/pacman-Q"
      ask "$good"$'\n'"$ended" ""
      shows "What changed since the last good login (2026-12-30 09:12) cannot be told from pacman's log and its lists."
      hides 'No package changed'
      ;;
    keys)
      for key in e E; do
        ask "$good"$'\n'"$ended" "$key"
        expect "key $key" 0 "$good"$'\n'"$ended"
        [[ -x "$dir/run/lightxdm-empty/start" && -d "$dir/run/lightxdm-empty/config" ]] || { echo "key $key writes nothing"; exit 1; }
        # The next question takes away what is left of it.
      done
      # The desktop runs with both folders, and the services that keep settings start anew with them. Nothing of them stays.
      out="$(guard_env "$dir" "$dir/run/lightxdm-empty/start" bash -c 'echo desktop >>"$2/calls"; /usr/bin/sleep 300 >/dev/null & echo "$!" >"$2/left"
        touch "$XDG_CONFIG_HOME/a" "$XDG_CACHE_HOME/b"; echo "$XDG_CONFIG_HOME $1"; exit 5' _ argument "$dir")" && rc=0 || rc=$?
      [[ $rc -eq 5 && "$out" == "$dir/run/lightxdm-empty/config argument" && ! -e "$dir/run/lightxdm-empty" ]] ||
        { echo "empty start: rc=$rc [$out] $(ls -A "$dir/run")"; exit 1; }
      [[ "$(tail -n 5 "$dir/calls")" == "bus --systemd XDG_CONFIG_HOME XDG_CACHE_HOME [$dir/run/lightxdm-empty/config]
systemctl --user stop dconf.service xfconfd.service
desktop
bus XDG_CONFIG_HOME XDG_CACHE_HOME []
systemctl --user unset-environment XDG_CONFIG_HOME XDG_CACHE_HOME" ]] || { printf 'calls:\n%s\n' "$(<"$dir/calls")"; exit 1; }
      for ((i = 0; i < 100; i++)); do kill -0 "$(<"$dir/left")" 2>/dev/null || break; /usr/bin/sleep 0.02; done
      ! kill "$(<"$dir/left")" 2>/dev/null || { echo "a program goes on with the settings of the empty start"; exit 1; }
      # A script that is gone by then leaves the folders to the start file.
      ask "$good"$'\n'"$ended" e
      mv "$dir/sim/lib/start-guard.sh" "$dir/away"
      out="$(guard_env "$dir" "$dir/run/lightxdm-empty/start" true 2>/dev/null)" || :
      mv "$dir/away" "$dir/sim/lib/start-guard.sh"
      [[ ! -e "$dir/run/lightxdm-empty" ]] || { echo "the folders of the empty start stay"; exit 1; }
      mkdir -p "$dir/run/lightxdm-empty/config"
      XDG_CONFIG_HOME="$dir/run/lightxdm-empty/config" /usr/bin/sleep 300 >/dev/null &
      ask "$good"$'\n'"$ended" $'\n'
      wait "$!" && rc=0 || rc=$?
      [[ $rc -eq 143 && ! -e "$dir/run/lightxdm-empty" ]] || { echo "after a cut-off empty start: $rc $(ls -A "$dir/run")"; exit 1; }
      # A program that writes its settings while it ends makes the folders anew. The key e works all the same.
      mkdir -p "$dir/run/lightxdm-empty/config"
      XDG_CONFIG_HOME="$dir/run/lightxdm-empty/config" bash -c 'trap : TERM; echo up >"$0"
        for i in {1..5000}; do [[ -d "$XDG_CONFIG_HOME" ]] || break; /usr/bin/sleep 0.002; done; mkdir -p "$XDG_CONFIG_HOME"' "$dir/late" >/dev/null &
      until [[ -s "$dir/late" ]]; do /usr/bin/sleep 0.02; done
      ask "$good"$'\n'"$ended" e
      expect "a late writer" 0 "$good"$'\n'"$ended"
      wait "$!"
      [[ -x "$dir/run/lightxdm-empty/start" ]] || { echo "a late writer: $(ls -A "$dir/run/lightxdm-empty")"; exit 1; }
      chmod 500 "$dir/run"
      if [[ ! -w "$dir/run" ]]; then
        ask "$good"$'\n'"$ended" es
        expect "no place for e" 3 "$good"$'\n'"$ended"
        shows 'Could not write the empty settings'
      fi
      chmod 700 "$dir/run"
      for key in s S $'\003'; do
        ask "$good"$'\n'"$ended" "$key"
        expect "key ${key@Q}" 3 "$good"$'\n'"$ended"
        shows 'lightxdm-install --doctor looks for the cause'
      done
      for key in w W; do
        ask "$good"$'\n'"$ended" "$key"
        expect "key $key" 0 "good $at $guard_boot -"
      done
      # Other keys, an arrow among them, answer nothing.
      ask "$good"$'\n'"$ended" $'xq \004\e[A\n'
      expect "wrong keys" 0 "$good"$'\n'"$ended"
      # b runs the command itself, and the question comes again.
      rm "$dir/sim/install.sh"
      printf '#!/bin/bash\nif [[ "${BASH_SOURCE[0]}" == "$0" ]]; then echo "ran $*"; exit; fi\nsource %q\nSCRIPT_DIR=%q\n' \
        "$REPO_ROOT/install.sh" "$dir/sim" >"$dir/sim/install.sh"
      sed -i "s/^SCRIPT_DIR=/: /" "$dir/sim/install.sh"
      printf 'readonly SCRIPT_DIR=%q\n' "$dir/sim" >>"$dir/sim/install.sh"
      for key in b B; do
        ask "$good"$'\n'"$ended" "${key}xs"
        expect "key $key" 3 "$good"$'\n'"$ended"
        shows 'ran --undo-update'
        [[ "$(grep -c 'The desktop ended 2 s' <<<"$out")" -eq 2 ]] || { printf 'no second question:\n%s\n' "$out"; exit 1; }
      done
      ;;
    count-down)
      # The keyboard is silent for three seconds. Status 0 is the end of the count-down, 1 the end of the silence.
      wait_for_it() {
        printf '%s\n' "$1" >"$logins"
        rc=0
        out="$(guard_env "$dir" timeout 20 "$dir/sim/lib/start-guard.sh" ask "$logins" < <(printf %s "${2:-}"; exec /usr/bin/sleep 3) 2>&1)" || rc=$?
      }
      ask "$good"$'\n'"$ended" ""
      expect "password login" 1 "$good"$'\n'"$ended"
      hides 'starts by itself'
      echo '{ path=/usr/bin/agetty ; argv[]=/usr/bin/agetty --autologin amy --noclear tty1 linux }' >"$dir/getty"
      wait_for_it "$good"$'\n'"$ended"
      expect autologin 0 "$good"$'\n'"$ended"
      shows '  The desktop starts by itself in 20 s; any other key stops that.'
      wait_for_it "$good"$'\n'"$ended" x
      expect "a key stops it" 1 "$good"$'\n'"$ended"
      wait_for_it "$good"$'\n'"$ended"$'\n'"$ended"
      expect "second failure" 0 "$good"$'\n'"$ended"$'\n'"$ended"
      for line in "$good"$'\n'"$ended"$'\n'"$ended"$'\n'"$ended" "$good"$'\n'"start $at $guard_old" "$good"$'\n'"empty $at $guard_boot"; do
        ask "$line" ""
        expect "waits for a key" 1 "$line"
        hides 'starts by itself'
      done
      ;;
    broken)
      # Nothing to ask about: the login goes on as if there was no record.
      for line in "" "start" "start x $guard_boot" "start 0899 $guard_boot" "start $at boot" "start $at $guard_boot 09" "$good" \
        "good"$'\n'"star" $'\e[31mstart'; do
        ask "$line" $'\n'
        [[ $rc -eq 1 && -z "$out" ]] || { printf 'record %q: rc=%s [%s]\n' "$line" "$rc" "$out"; exit 1; }
      done
      : >"$logins"
      rc=0
      out="$(guard_env "$dir" "$dir/sim/lib/start-guard.sh" ask "$logins" </dev/null 2>&1)" || rc=$?
      [[ $rc -eq 1 && -z "$out" ]] || { echo "empty record: rc=$rc [$out]"; exit 1; }
      ;;
  esac
)
for guard_row in \
  "screen|names the program that cannot open, the first six of many changes and the keys" \
  "size|shortens its lists until everything fits on the console" \
  "texts|says what is known of the end, and what is not" \
  "keys|takes each key in both cases, Ctrl-C for the shell, and no other" \
  "count-down|goes on alone only with autologin, in the same boot, before the third failure and while no key was pressed" \
  "broken|is silent on a broken record"; do
  if guard_report="$(start_question_case "${guard_row%%|*}" 2>&1)"; then
    pass "start-guard.sh ask ${guard_row#*|}"
  else
    fail "start-guard.sh ask ${guard_row%%|*}: $guard_report"
  fi
done
unset -f start_question_case

# An update that did not end. $1 is the row, $2 what is printed.
unfinished_update_case() (
  local dir="$TMP_DIR/unfinished-$1" out
  local started='[2026-12-30T13:14:05+0300] [ALPM] transaction started' completed='[2026-12-30T13:15:05+0300] [ALPM] transaction completed'
  guard_fixture "$dir" || exit 1
  mkdir "$dir/db"
  printf '%s\n' "$started" "$completed" "$started" '[2026-12-30T13:14:06+0300] [ALPM] upgraded linux (1-1 -> 2-1)' \
    '[2026-12-30T13:14:07+0300] [ALPM-SCRIPTLET] transaction completed' >"$dir/pacman.log"
  case "$1" in
    completed) echo "$completed" >>"$dir/pacman.log" ;;
    locked) echo "$completed" >>"$dir/pacman.log"; : >"$dir/db/db.lck" ;;
    both) : >"$dir/db/db.lck" ;;
    running)
      : >"$dir/db/db.lck"
      printf '#!/bin/sh\n[ "$1" = -x ] && echo pacman | grep -Eqx "$2"\n' >"$dir/bin/pgrep"
      ;;
    unknown) : >"$dir/db/db.lck"; printf '#!/bin/sh\nexit 2\n' >"$dir/bin/pgrep" ;;
    no-time) echo '[2026-02-30T13:14:05+0300] [ALPM] transaction started' >>"$dir/pacman.log" ;;
    no-log) rm "$dir/pacman.log"; mkfifo "$dir/pacman.log" ;;
  esac
  out="$(guard_env "$dir" timeout 10 bash -c 'source "$1/install.sh"; unfinished_update' _ "$REPO_ROOT" 2>&1)" || { echo "failed: $out"; exit 1; }
  [[ "${out//"$dir"/DIR}" == "$2" ]] || { printf '%s\n' "$out"; exit 1; }
)
guard_unfinished='pacman did not finish what it started on 2026-12-30 at 10:14. Repeat it in the shell; an update is: sudo pacman -Syu'
guard_locked='The lock file of pacman is there, but no pacman runs. Remove it in the shell first: sudo rm -- DIR/db/db.lck'
for guard_row in "started|$guard_unfinished" "completed|" "locked|$guard_locked" "both|$guard_locked"$'\n'"$guard_unfinished" \
  "running|" "unknown|" "no-time|" "no-log|"; do
  if guard_report="$(unfinished_update_case "${guard_row%%|*}" "${guard_row#*|}" 2>&1)"; then
    pass "unfinished_update tells of pacman's log and lock (${guard_row%%|*})"
  else
    fail "unfinished_update (${guard_row%%|*}): $guard_report"
  fi
done
unset -f unfinished_update_case

# On a terminal: what was typed before the question answers nothing, Ctrl-C opens the shell at any time, no key ends or
# stops the login file, and the terminal is as before afterwards. The login shell is a real one with the real script.
start_terminal_case() (
  local shell="$1" dir="$TMP_DIR/start-terminal-$1" block
  guard_fixture "$dir" || { echo "the copy of the script"; exit 1; }
  printf 'good 1798621920 %s plasmashell\nstart 1798639320 %s 2\n' "$guard_old" "$guard_boot" >"$dir/home/.local/state/lightxdm/logins"
  chmod 700 "$dir/home/.local/state/lightxdm"
  printf '#!/bin/sh\necho /dev/tty1\n' >"$dir/bin/tty"
  # The loader takes a moment, in which somebody types.
  printf '#!/bin/sh\necho looking; /usr/bin/sleep 0.4\n' >"$dir/bin/pacman"
  printf '#!/bin/sh\n/usr/bin/sleep 0.1\n' >"$dir/bin/ldd"
  ln -s "$READY_LOGINCTL" "$dir/bin/"
  printf '#!/bin/sh\necho "desktop-started $(stty -a | grep -o "intr = [^;]*") $(stty -a | grep -ow -- "-*echo")"\nexec /usr/bin/sleep 30\n' >"$dir/home/.wayland-session"
  chmod +x "$dir/bin"/{tty,pacman,ldd} "$dir/home/.wayland-session"
  mkdir -p "$dir/home/.config/fish"
  case "$shell" in
    bash) block="$dir/home/.bash_profile"; cp "$REPO_ROOT/dotfiles/.bash_profile" "$dir/block" ;;
    zsh) block="$dir/home/.zprofile" ;;
    fish) block="$dir/home/.config/fish/config.fish" ;;
  esac
  [[ "$shell" == bash ]] || bash "$REPO_ROOT/install.sh" --shell-snippet "$shell" >"$dir/block"
  copy_without_host_cmdline "$dir/block" "$block" "" "$dir/sim/lib/start-guard.sh" || exit 1
  printf "PS1='rc-prompt> '\n" >"$dir/home/.bashrc"
  printf "PROMPT='rc-prompt> '\n" >"$dir/home/.zshrc"
  printf "\nfunction fish_prompt; echo -n 'rc-prompt> '; end\n" >>"$dir/home/.config/fish/config.fish"
  local -a argv=("$shell" -l -i)
  [[ "$shell" != zsh ]] || argv=(zsh -d -l -i)
  PYTHONDONTWRITEBYTECODE=1 timeout -k 5 90 python3 -B - "$dir" "${argv[@]}" <<'PY'
import os
import pty
import select
import signal
import sys
import time

root, *argv = sys.argv[1:]
home = root + "/home"
env = {"HOME": home, "PATH": root + "/bin:/usr/bin:/bin", "TERM": "linux", "LC_ALL": "C.UTF-8", "TZ": "UTC",
       "XDG_RUNTIME_DIR": root + "/run", "PACMAN_LOG_FILE": root + "/pacman.log", "PACMAN_DB_DIR": root + "/db"}
record = open(home + "/.local/state/lightxdm/logins").read()


def login(early, key, shell):
    label = f"{early!r} then {key!r}"
    with open(home + "/.local/state/lightxdm/logins", "w") as f:
        f.write(record)
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(home)
        os.execvpe(argv[0], argv, env)
    out = b""
    deadline = time.monotonic() + 20

    def expect(text, seconds=None):
        nonlocal out
        end = deadline if seconds is None else time.monotonic() + seconds
        while text not in out:
            if not select.select([fd], [], [], max(0, end - time.monotonic()))[0]:
                if seconds is not None:
                    return False
                sys.exit(f"{label}: no {text!r} in {out!r}")
            try:
                data = os.read(fd, 65536)
            except OSError:
                sys.exit(f"{label}: ended before {text!r}: {out!r}")
            out += data
            if b"\x1b[c" in data or b"\x1b[0c" in data:  # fish asks what the terminal is and waits for the answer
                os.write(fd, b"\x1b[?6c")
        return True

    try:
        expect(b"The desktop ended 2 s")
        if early:
            os.write(fd, early)
        if b"\x03" not in early:
            expect(b"as a good login\r\n\r\n")
            if early and (expect(b"desktop-started", 0.7) or expect(b"rc-prompt> ", 0.1)):
                sys.exit(f"{label}: answered by what was typed before: {out!r}")
            os.write(fd, key)
        if shell:
            expect(b"rc-prompt> ")
            os.write(fd, b"stty -a | grep -o 'intr = [^;]*'; stty -a | grep -ow -- '-*echo'; printf 'ran-%s\\n' ok\r")
            expect(b"ran-ok")
            expect(b"intr = ^C")
            if b"desktop-started" in out:
                sys.exit(f"{label}: a desktop beside the shell: {out!r}")
        else:
            expect(b"desktop-started intr = ^C echo")
    finally:
        os.kill(pid, signal.SIGKILL)
        os.close(fd)
        os.waitpid(pid, 0)


login(b"", b"\n", False)
login(b"\n\nw", b"\x1a\x1c\x13\n", False)
login(b"", b"\x03", True)
login(b"x\x03", b"", True)
PY
)
for guard_shell in bash zsh fish; do
  if ! command -v "$guard_shell" >/dev/null 2>&1; then
    skip "the question after a failed start on a terminal in $guard_shell (shell missing)"
  elif guard_report="$(start_terminal_case "$guard_shell" 2>&1)"; then
    pass "the question after a failed start keeps its answer apart from earlier keys, and Ctrl-C opens the shell ($guard_shell)"
  else
    fail "the question after a failed start on a terminal ($guard_shell): $guard_report"
  fi
done
unset -f start_terminal_case

# The key b on a terminal: while pacman works only Ctrl-C ends it, and what was typed meanwhile answers nothing afterwards.
start_undo_case() (
  local dir="$TMP_DIR/start-undo"
  guard_fixture "$dir" || { echo "the copy of the script"; exit 1; }
  printf 'good 1798621920 %s plasmashell\nstart 1798639320 %s 2\n' "$guard_old" "$guard_boot" >"$dir/home/.local/state/lightxdm/logins"
  mkdir "$dir/db"
  printf '%s\n' '[2026-12-29T10:00:00+0000] [ALPM] transaction completed' '[2026-12-30T10:00:01+0000] [ALPM] upgraded aaa (1-1 -> 2-1)' >"$dir/pacman.log"
  echo 'aaa 2-1' >"$dir/pacman-Q"
  echo 'extra aaa x' >"$dir/pacman-Sl"
  rm "$dir/sim/install.sh"
  printf 'if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then\n  trap "echo undo-ended; exit 130" INT\n  (echo undo-started; exec /usr/bin/sleep 1) || exit\n  echo undo-goes-on\n  /usr/bin/sleep 20\n  echo undo-done; exit\nfi\nsource <(sed "s|^SCRIPT_DIR=.*|SCRIPT_DIR=%s|" %q)\n' \
    "$dir/sim" "$REPO_ROOT/install.sh" >"$dir/sim/install.sh"
  PYTHONDONTWRITEBYTECODE=1 timeout -k 5 60 python3 -B - "$dir" <<'PY'
import os
import pty
import select
import signal
import sys
import termios
import time

root = sys.argv[1]
env = {"HOME": root + "/home", "PATH": root + "/bin:/usr/bin:/bin", "TERM": "linux", "LC_ALL": "C.UTF-8", "TZ": "UTC",
       "XDG_RUNTIME_DIR": root + "/run", "PACMAN_LOG_FILE": root + "/pacman.log", "PACMAN_DB_DIR": root + "/db"}
script = root + "/sim/lib/start-guard.sh"
pid, fd = pty.fork()
if pid == 0:
    os.read(0, 1)
    # The jobs of the test run may ignore these.
    for number in signal.SIGINT, signal.SIGQUIT, signal.SIGTSTP:
        signal.signal(number, signal.SIG_DFL)
    # A shell with job control, as zsh and fish have it: only then Ctrl-Z stops anything.
    os.execve("/usr/bin/bash", ["bash", "-mc", '"$0" ask "$1"; exit', script, root + "/home/.local/state/lightxdm/logins"], env)
before = termios.tcgetattr(fd)
os.write(fd, b"\n")
out = b""


def expect(text, seconds=15, wanted=True):
    global out
    end = time.monotonic() + seconds
    while text not in out:
        if not select.select([fd], [], [], max(0, end - time.monotonic()))[0]:
            if wanted:
                sys.exit(f"no {text!r} in {out!r}")
            return
        try:
            out += os.read(fd, 65536)
        except OSError:
            sys.exit(f"ended before {text!r}: {out!r}")
    if not wanted:
        sys.exit(f"{text!r} too early in {out!r}")
    out = out[out.index(text) + len(text):]


expect(b"as a good login\r\n\r\n")
os.write(fd, b"b")
expect(b"undo-started")
os.write(fd, b"\x1a\x1c\x13x\n")
expect(b"undo-goes-on")
os.write(fd, b"\x03y")
expect(b"undo-ended")
expect(b"Press a key to go on. ")
expect(b"The desktop ended 2 s", 0.5, False)
os.write(fd, b"\x03")
expect(b"The desktop ended 2 s")
expect(b"as a good login\r\n\r\n")
during = termios.tcgetattr(fd)
os.write(fd, b"s")
status = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
if status != 3 or termios.tcgetattr(fd) != before or during == before:
    sys.exit(f"status {status}, terminal {termios.tcgetattr(fd)}, before {before}")
PY
)
if guard_report="$(start_undo_case 2>&1)"; then
  pass "the key b keeps every key but Ctrl-C away from pacman, asks again and gives the terminal back as it was"
else
  fail "the key b on a terminal: $guard_report"
fi
unset -f start_undo_case

# The login files of the three shells with a stand-in for the script, which writes down its arguments.
start_block_case() (
  local shell="$1" dir="$TMP_DIR/start-block-$1" row want got err logins
  local -a argv
  mkdir -p "$dir/bin" "$dir/block"
  printf '#!/bin/sh\necho /dev/tty1\n' >"$dir/bin/tty"
  ln -s "$READY_LOGINCTL" "$dir/bin/"
  cat >"$dir/guard" <<'EOF'
#!/bin/bash
if [[ "$1" == ask ]]; then
  echo "ask ${2#"$HOME"/}" >>"$HOME/log"
  exit "$(<"$HOME/status")"
elif [[ "$1" == tidy ]]; then
  echo "tidy ${2#"$HOME"/}" >>"$HOME/log"
  [[ ! -e "$HOME/no-tidy" ]] || exit 1
  exec rm -r -- "$XDG_RUNTIME_DIR/lightxdm-empty"
fi
echo "$3" >"$HOME/watched"
EOF
  printf '#!/bin/sh\nshift 2\necho "journal ${1##*/}" >>"$HOME/log"\nexec "$@"\n' >"$dir/bin/systemd-cat"
  chmod +x "$dir/guard" "$dir/bin"/{tty,systemd-cat}
  if [[ "$shell" == bash ]]; then
    cp "$REPO_ROOT/dotfiles/.bash_profile" "$dir/block/printed"
  else
    bash "$REPO_ROOT/install.sh" --shell-snippet "$shell" >"$dir/block/printed"
  fi
  case "$shell" in
    bash) argv=(bash --noprofile --norc -i +m -c 'source "$1"; echo shell >>"$HOME/log"' bash) ;;
    zsh) argv=(zsh -f -o interactive +m -c 'source "$1"; echo shell >>"$HOME/log"' zsh) ;;
    fish) argv=(fish --no-config -l -i -c 'source $argv[1]; echo shell >>$HOME/log') ;;
  esac
  copy_without_host_cmdline "$dir/block/printed" "$dir/block/with" "" "$dir/guard" &&
    copy_without_host_cmdline "$dir/block/printed" "$dir/block/without" || exit 1
  for row in no-script no-record fifo good unused-empty unused-no-tidy 0 3 7 locked window-0 window-7 empty empty-folder \
    crashed-0 crashed-7 return-to-shell; do
    export HOME="$dir/$row"
    logins="$HOME/.local/state/lightxdm/logins"
    mkdir -p "${logins%/*}" "$HOME/.config/lightxdm"
    mkdir -m 700 "$HOME/run"
    chmod 700 "${logins%/*}"
    # The process of the desktop, and the login shell in front of it.
    printf '#!/bin/sh\necho desktop >>"$HOME/log"\necho "$$ $PPID" >"$HOME/pids"\n' >"$HOME/.wayland-session"
    chmod +x "$HOME/.wayland-session"
    printf 'good 1 x -\nstart 2 x\n' >"$logins"
    echo "${row#window-}" >"$HOME/status"
    want=$'ask .local/state/lightxdm/logins\ndesktop'
    case "$row" in
      no-script) want=desktop ;;
      no-record) rm "$logins"; want=desktop ;;
      fifo) rm "$logins"; mkfifo "$logins"; want=desktop ;;
      unused-*)
        # The login ended between the answer and the start, and the record is good by now.
        printf 'good 1 x -\n' >"$logins"
        [[ "$row" != unused-no-tidy ]] || : >"$HOME/no-tidy"
        mkdir "$HOME/run/lightxdm-empty"
        printf '#!/bin/sh\necho empty >>"$HOME/log"\n' >"$HOME/run/lightxdm-empty/start"
        chmod +x "$HOME/run/lightxdm-empty/start"
        want=$'tidy .local/state/lightxdm/logins\ndesktop'
        ;;
      empty-folder)
        echo 0 >"$HOME/status"
        mkdir -p "$HOME/run/lightxdm-empty/start"
        ;;
      crashed-*)
        # The three starts of the last seconds count only against a login that nobody was asked about.
        echo "${row#crashed-}" >"$HOME/status"
        printf '%s\n' "$EPOCHSECONDS" "$EPOCHSECONDS" "$EPOCHSECONDS" >"${logins%/*}/startx-attempts"
        [[ "$row" == crashed-0 ]] || want=$'ask .local/state/lightxdm/logins\nshell'
        ;;
      good) printf 'good 1 x -\n' >"$logins"; want=desktop ;;
      3) want=$'ask .local/state/lightxdm/logins\nshell' ;;
      locked) want=desktop ;;
      window-*) echo 1 >"$HOME/.config/lightxdm/autostart-delay" ;;
      empty)
        echo 0 >"$HOME/status"
        mkdir "$HOME/run/lightxdm-empty"
        printf '#!/bin/sh\necho "empty $# ${1##*/}" >>"$HOME/log"\nexec "$@"\n' | tee "$HOME/run/lightxdm-empty/start" |
          sed 's/empty/wrapper/' >"$HOME/.config/lightxdm/session-wrapper"
        chmod +x "$HOME/run/lightxdm-empty/start" "$HOME/.config/lightxdm/session-wrapper"
        : >"$HOME/.config/lightxdm/session-journal"
        want=$'ask .local/state/lightxdm/logins\njournal start\nempty 2 session-wrapper\nwrapper 1 .wayland-session\ndesktop'
        ;;
      return-to-shell)
        echo 0 >"$HOME/status"
        : >"$HOME/.config/lightxdm/return-to-shell"
        want+=$'\nshell'
        ;;
    esac
    err=with
    [[ "$row" != no-script ]] || err=without
    got="$(setsid -w timeout -k 1 10 env -i -C "$HOME" HOME="$HOME" PATH="$dir/bin:/usr/bin:/bin" TERM=dumb \
      XDG_RUNTIME_DIR="$HOME/run" LIGHTXDM_START_LOCKED="$([[ "$row" != locked ]] || echo 1)" \
      "${argv[@]}" "$dir/block/$err" </dev/null 2>/dev/null)" || :
    [[ "$(cat "$HOME/log" 2>/dev/null)" == "$want" ]] || { printf '%s: %s\nwanted:\n%s\n' "$row" "$(cat "$HOME/log")" "$want"; exit 1; }
    # An answered question takes the place of the key-press window.
    case "$row" in
      window-0) [[ "$got" != *"press any key"* ]] || { echo "$row: asks twice"; exit 1; } ;;
      window-7) [[ "$got" == *"Starting the desktop in 1 s; press any key for a shell."* ]] || { echo "$row: no window: $got"; exit 1; } ;;
    esac
    case "$row" in
      crashed-0)
        [[ "$(wc -l <"${logins%/*}/startx-attempts")" -eq 1 && ! -e "$HOME/.config/lightxdm/no-autostart" ]] ||
          { echo "$row: the count goes on: $(<"${logins%/*}/startx-attempts")"; exit 1; }
        ;;
      crashed-7) [[ -e "$HOME/.config/lightxdm/no-autostart" ]] || { echo "$row: no pause"; exit 1; } ;;
    esac
    if [[ "$row" == @(no-script|3|crashed-7) ]]; then
      [[ ! -e "$HOME/watched" ]] || { echo "$row: a watcher without a start"; exit 1; }
      continue
    fi
    for ((i = 0; i < 100; i++)); do [[ ! -s "$HOME/watched" ]] || break; /usr/bin/sleep 0.02; done
    # The desktop takes the place of the login shell, or is its child.
    read -r desktop parent <"$HOME/pids"
    [[ "$row" != return-to-shell ]] || desktop="$parent"
    [[ "$(cat "$HOME/watched" 2>/dev/null)" == "$desktop" ]] ||
      { echo "$row: watches $(cat "$HOME/watched"), and the desktop is $desktop"; exit 1; }
  done
)
for guard_shell in bash zsh fish; do
  if ! command -v "$guard_shell" >/dev/null 2>&1; then
    skip "the start block of $guard_shell asks after a failed start (shell missing)"
  elif guard_report="$(start_block_case "$guard_shell" 2>&1)"; then
    pass "the start block of $guard_shell asks only after a failed start, follows the answer and has the right process watched"
  else
    fail "the start block of $guard_shell after a failed start: $guard_report"
  fi
done
unset -f start_block_case guard_fixture guard_env
