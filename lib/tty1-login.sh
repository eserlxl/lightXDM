#!/bin/bash -p
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/tty1-login.sh: draw the preset user's picture on TTY1, then hand over to login
#
# enable-autologin.sh --preset-user installs a copy as /etc/lightxdm/tty1-login, with the chosen picture, and agetty
# starts it as root with login's arguments. Nothing here may keep login from starting: there is no set -e, and an
# unexpected screen size only costs the picture. login alone reads the password.
picture=tux

# One letter is one pixel and two rows are one line of the console: b dark gray, g light gray, w white, y yellow,
# o brown, c bright cyan, d cyan, a dot or nothing black. draw makes the two cyans the blues of the logo. The console has no bright background
# colors, so of two bright pixels in one character one is shown in its darker shade.
tux() {
  cat <<'EOF'
.
............................bbbbbbbb
.........................bbbbbbbbbbbbbb
........................bbbbbbbbbbbbbbbb
........................gggbbbbbbbbbbbbb
......................bggggbbbbbbbbbbbbbbb
......................bbbbbbbbbbbbbbbbbbbb
.....................bbbbbggbbbbbbbbggbbbbb
.....................bbbbgwwggbbbbggwwgbbbb
.....................bbbgwwwwgbbbbgwwwwgbbb
.....................bbgwwwwwwgbbgwwwwwwgbb
.....................bbgwww..wgbbgw..wwwgbb
.....................bbgww..w.gbbg.w..wwgbb
....................bbbgww..w.gbbg.w..wwgbbb
....................bbbgww....gbbg....wwgbbb
....................bbbgww....woow....wwgbbb
....................bbbbgww..yoyyoy..wwgbbbb
....................bbbbbgwwoyyyyyyowwgbbbbb
....................bbbbbbooyyyyyyyyoobbbbbb
....................bbbbooyyyyyyyyyyyyoobbbb
....................bbbboyyyyyyyyyyyyyyobbbb
....................bbbboooyyyyyyyyyyooobbbb
....................bbbbbooooooyyoooooobbbbb
....................bbbbbbboyyyooyyyobbbbbbb
...................bbbbbbbgwooyyyyoowgbbbbbbb
...................bbbbbggwwwwoooowwwwggbbbbb
...................bbbbgwwwwwwwwwwwwwwwwgbbbb
..................bbbbbgwwwwwwwwwwwwwwwwgbbbbb
.............bbb..bbbbbgwwwwwwwwwwwwwwwwgbbbbb..bbb
............bbbbbbbbbbgwwwwwwwwwwwwwwwwwwgbbbbbbbbbb
...........bbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbb
...........bbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbb
..........bbbbbggbbgwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbb
.........bbbbbbggbbgwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbb
.........bbbbbggbbbgwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbb
........bbbbbbggbbbgwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
........bbbbbggbbbbgwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
.......bbbbbbggbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
.......bbbbbgggbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
.......bbbbbgggbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbb
......bbbbbbgbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
......bbbbbbgbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
.....bbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
.....bbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
.....bbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
.....bbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbb
....bbbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbbb
....bbbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbbb
....bbbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbbb
....bbbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbbb
....bbbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbbb
....bbbbbbbbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbbbbbbbb
....bbbbbb.bbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbb.bbbbbb
....bbbbbb.bbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbb.bbbbbb
....bbbbb..bbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbb..bbbbb
.....bbb...bbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbb...bbb
...........bbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbb
...........bbbbbbgwwwwwwwwwwwwwwwwwwwwwwwwwwwwgbbbbbb
............bbooooowwwwwwwwwwwwwwwwwwwwwwwwwwooooobb
..........ooooyyyyyoooowwwwwwwwwwwwwwwwwwooooyyyyyoooo
........ooyyyyyyyyyyyyyoowwwwwwwwwwwwwwooyyyyyyyyyyyyyoo
.......oyyyyyyyyyyyyyyyyyowwwwwwwwwwwwoyyyyyyyyyyyyyyyyyo
......oyyyyyyyyyyyyyyyyyyyowwwwwwwwwwoyyyyyyyyyyyyyyyyyyyo
......oyyyyyyyyyyyyyyyyyyyowwwwwwwwwwoyyyyyyyyyyyyyyyyyyyo
......oyyyyyyyyyyyyyyyyyyyowwwwwwwwwwoyyyyyyyyyyyyyyyyyyyo
......oyyyyyyyyyyyyyyyyyyyowwwwwwwwwwoyyyyyyyyyyyyyyyyyyyo
......oyyyyyyyyyyyyyyyyyyyoggggggggggoyyyyyyyyyyyyyyyyyyyo
......oyyyyyyyyyyyyyyyyyyyobbbbbbbbbboyyyyyyyyyyyyyyyyyyyo
......oyyyyyyyyyyyyyyyyyyyo..........oyyyyyyyyyyyyyyyyyyyo
.......ooyyyoooyyyoooyyyoo............ooyyyoooyyyoooyyyoo
.........ooo...ooo...ooo................ooo...ooo...ooo
.
EOF
}

arch() {
  cat <<'EOF'
.
...................................cc
...................................cc
...................................cdc
..................................cddc
..................................cdddc
.................................cddddc
.................................cdddddc
................................cddddddc
................................cdddddddc
................................cdddddddc
...............................cdddddddddc
...............................cdddddddddc
..............................cdddddddddddc
..............................cdddddddddddc
.............................cdddddddddddddc
.............................cdddddddddddddc
.............................cddddddddddddddc
............................cdddddddddddddddc
............................cddddddddddddddddc
...........................cdddddddddddddddddc
............................cdddddddddddddddddc
.............................cddddddddddddddddc
..............................cddddddddddddddddc
...............................cdddddddddddddddc
.........................cc.....cdddddddddddddddc
........................cddccc...ccdddddddddddddc
........................cdddddccc..cdddddddddddddc
.......................cdddddddddccddddddddddddddc
.......................cddddddddddddddddddddddddddc
......................cdddddddddddddddddddddddddddc
.....................cdddddddddddddddddddddddddddddc
.....................cdddddddddddddddddddddddddddddc
....................cdddddddddddddddddddddddddddddddc
....................cdddddddddddddddddddddddddddddddc
...................cdddddddddddddddddddddddddddddddddc
...................cdddddddddddddddddddddddddddddddddc
..................cdddddddddddddddddddddddddddddddddddc
..................cdddddddddddddccccccccddddddddddddddc
.................cdddddddddddddc........cddddddddddddddc
.................cddddddddddddc..........cdddddddddddddc
................cddddddddddddc............cdddddddddddddc
...............cdddddddddddddc............cdddddddddddddc
...............cddddddddddddc..............cdddddddddddddc
..............cdddddddddddddc..............cdddddddddddddc
..............cdddddddddddddc..............cddddddddddddddc
.............cddddddddddddddc..............cddddddddddddddc
.............cddddddddddddddc..............cdddddddddddddddc
............cddddddddddddddc...............cdddddddddddddddc
............cddddddddddddddc...............cddddddddddddddddc
...........cdddddddddddddddc................cdddddddddddddddc
...........cdddddddddddddddc................cdddddddddddccdddc
..........cddddddddddddddddc................cddddddddddc..cccc
..........cddddddddddddddddc...............cddddddddddddc....c
.........cdddddddddddddddddc...............cdddddddddddddcc
........cddddddddddddddddddc...............cdddddddddddddddc
........cddddddddddddddddccc................ccddddddddddddddc
.......cddddddddddddddccc.....................cccddddddddddddc
.......cddddddddddddcc...........................ccdddddddddddcc
......cddddddddddccc...............................ccdddddddddddc
......cddddddddcc....................................ccddddddddddc
.....cdddddddcc........................................ccdddddddddc
.....cddddddc............................................ccdddddddc
....cdddddcc...............................................ccddddddc
....cdddcc...................................................ccddddc
...cdddc.......................................................ccdddc
..cddcc..........................................................cddc
..cdc.............................................................ccdc
.ccc................................................................ccc
.c....................................................................c
.
.
EOF
}

# Print the picture as large as the screen allows and leave the cursor where the prompt belongs below it.
draw() {
  local rows cols size width=64 art=() height=0 step=1 repeat=1 row col i top bottom key style last line glyph one pad=""
  local -A cell=() fg=([b]=90 [g]=37 [w]=97 [y]=93 [o]=33 [c]=96 [d]=36) bg=([g]=47 [o]=43 [d]=46) near=([w]=47 [y]=43 [c]=46)
  size="$(stty size 2>/dev/null)"
  [[ "$size" =~ ^([1-9][0-9]{0,3})\ ([1-9][0-9]{0,3})$ ]] || return 0
  rows="${BASH_REMATCH[1]}" cols="${BASH_REMATCH[2]}"
  [[ "$picture" != arch ]] || width=72
  # 12 lines stay free for the text, the prompt and what login prints when another account logs in.
  repeat=$(((rows - 12) / 36 < cols / width ? (rows - 12) / 36 : cols / width))
  if [[ $repeat -ge 1 ]]; then
    height=$((36 * repeat))
  elif [[ $rows -ge 25 && $cols -ge $((width / 2)) ]]; then
    height=18 step=2 repeat=1
  fi
  # The console has 16 colors, but each can be redefined (console_codes(4)). They stay until TTY1 is reset.
  [[ "$picture" != arch ]] || printf '\e]P6008bc7\e]Pe04e4f5'
  printf '\e[H\e[2J'
  for ((i = (rows - height - 12) / 2; i > 0; i--)); do printf '\n'; done
  if [[ $height -gt 0 ]]; then
    mapfile -t art < <("$picture")
    printf -v pad '\e[%dG' "$(((cols - width * repeat / step) / 2 + 1))"
  fi
  for ((row = 0; row < height; row++)); do
    top="${art[2 * row * 36 / height]}" bottom="${art[(2 * row + 1) * 36 / height]}" line="$pad" last=""
    for ((col = 0; col < width; col += step)); do
      # At half size the right half takes the odd columns, which keeps both sides alike.
      i=$((col + (step == 2 && col >= width / 2)))
      key="${top:i:1}" key="${key:-.}${bottom:i:1}"
      [[ ${#key} -eq 2 ]] || key+=.
      if [[ -z "${cell[$key]:-}" ]]; then
        case "$key" in
          ..) style=0 glyph=" " ;;
          .?) style="0;${fg[${key:1}]}" glyph="▄" ;;
          ?.) style="0;${fg[${key:0:1}]}" glyph="▀" ;;
          *)
            if [[ "${key:0:1}" == "${key:1}" ]]; then
              style="0;${fg[${key:1}]}" glyph="█"
            elif [[ -n "${bg[${key:1}]:-}" ]]; then
              style="0;${fg[${key:0:1}]};${bg[${key:1}]}" glyph="▀"
            elif [[ -n "${bg[${key:0:1}]:-}" ]]; then
              style="0;${fg[${key:1}]};${bg[${key:0:1}]}" glyph="▄"
            elif [[ -n "${near[${key:1}]:-}" ]]; then
              style="0;${fg[${key:0:1}]};${near[${key:1}]}" glyph="▀"
            else
              style="0;${fg[${key:1}]};${near[${key:0:1}]}" glyph="▄"
            fi
            ;;
        esac
        one="$glyph"
        for ((i = 1; i < repeat; i++)); do glyph+="$one"; done
        cell[$key]="$style|$glyph"
      fi
      [[ "${cell[$key]%%|*}" == "$last" ]] || line+=$'\e['"${cell[$key]%%|*}m"
      last="${cell[$key]%%|*}" line+="${cell[$key]#*|}"
    done
    printf '%s\e[0m\n' "$line"
  done
  [[ $height -eq 0 ]] || printf '\n'
  printf '\e[%dG\e[1mlightXDM\e[0m\n\n' "$(((cols - 8) / 2 + 1))"
  # The lines below the name and the prompt start in one column, so that the widest of the fixed lines is centered.
  printf -v pad '\e[%dG' "$((cols > 27 ? (cols - 27) / 2 + 1 : 1))"
  printf '%s\n' "$pad$1 on $HOSTNAME" "${pad}other accounts: Ctrl+Alt+F2" ""
  printf '%s' "$pad"
}

# agetty has already shown a tty1.issue, the user's own picture.
[[ -e "${0%/*}/tty1.issue" ]] || (draw "${!#}")
exec /usr/bin/login "$@"
