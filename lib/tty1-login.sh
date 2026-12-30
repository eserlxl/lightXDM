#!/bin/bash -p
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/tty1-login.sh: draw the preset user's picture on TTY1, then hand over to login
#
# enable-autologin.sh --preset-user installs a copy as /etc/lightxdm/tty1-login, with the chosen picture, and agetty
# starts it as root with login's arguments. Nothing here may keep login from starting: there is no set -e, and an
# unexpected screen size only costs the picture. login alone reads the password.
picture=arch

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
# The same pictures as outlines, for the framebuffer. render explains the columns.
tux_outline() {
  cat <<'EOF'
3c3c3c 7a7a7a .4 1 22,26 16.4,29.6 11.4,35 7.6,42 4.6,50 4.2,55 6.4,58 9.6,57 13.6,52 20,42
3c3c3c 7a7a7a .4 0 32,1.4 37.6,2.6 42,7 43.6,14 43.8,20.6 45.6,26.6 50.6,34 53.6,43 54,52 51.6,61 45,68 32,69.8 19,68 12.4,61 10,52 10.4,43 13.4,34 18.4,26.6 20.2,20.6 20.4,14 22,7 26.4,2.6
5a5a5a - 0 0 25,5.4 27.6,4 30.4,3.4 28.4,4.8 26.2,6.8 24.4,9.4 23.8,8
f6f6f6 b4b4b4 .5 0 32,24.6 38,25.6 43,30.6 46.8,38.6 48.4,48 47.4,57.6 42.6,65.4 32,68.6 21.4,65.4 16.6,57.6 15.6,48 17.2,38.6 21,30.6 26,25.6
ffffff b4b4b4 .4 1 27.6,8.4 30.15,9.86 31.2,13.4 30.15,16.94 27.6,18.4 25.05,16.94 24,13.4 25.05,9.86
101010 - 0 1 28.7,11.7 29.94,12.43 30.45,14.2 29.94,15.97 28.7,16.7 27.46,15.97 26.95,14.2 27.46,12.43
ffffff - 0 1 29.2,12.4 29.59,12.63 29.75,13.2 29.59,13.77 29.2,14 28.81,13.77 28.65,13.2 28.81,12.63
ffc61a a85a00 .4 0 32,17 35,18.2 38.2,20.4 40,22.2 38.4,24.4 35.4,26.6 32,27.6 28.6,26.6 25.6,24.4 24,22.2 25.8,20.4 29,18.2
- a85a00 .35 0 24.8,22.4! 28.4,24 32,24.6 35.6,24 39.2,22.4! 35.6,24 32,24.6 28.4,24
a85a00 - 0 1 30.7,19.1 31.02,19.19 31.15,19.4 31.02,19.61 30.7,19.7 30.38,19.61 30.25,19.4 30.38,19.19
ffc61a a85a00 .5 1 14.4,59.6 18.6,60 22.4,62.8 25.2,66.4 25.4,69.4 23.4,71.3 20.4,71 18.4,70 16.6,71.4 13.6,71.4 12,69.8 10,70.8 7,70.4 5.4,68.6 6,65.6 8.2,63.4 10.6,61
EOF
}
arch_outline() {
  cat <<'EOF'
008bc7 04e4f5 .45 0 36,0.3! 41.7,13.3 48.6,28.3 55.6,41.8 63.4,55.5! 55,52! 60.2,55.7 65.7,60! 72,71.3! 58.8,63.5 51,59.3 43.4,56.9! 43.9,53.1 43.6,48.7 42.5,44.7 40,40.7 36.2,39.1 32,40.8 29.6,44.4 28.4,49.1 28.3,53.1 28.6,56.9! 21,59.5 13.6,63.3 .2,71.3! 13.6,48.3 25.9,24! 30.2,26.9 35.6,29! 30.6,25.7 26.8,22.3! 31.6,11.5
EOF
}
# gawk program: read an outline, print rows of the framebuffer with 32 bits a pixel (blue, green, red, unused).
render() {
  cat <<'EOF'
# One line is one shape, painted over those before it: fill, edge, width of the edge, 1 to add the mirrored shape, points.
# A picture is 72 units high. The outline curves through the points, and "!" marks a corner.
function side(part, xa, ya, xb, yb,   n) {
  if (ya == yb) return
  if (ya > yb) { side(part, xb, yb, xa, ya); return }
  n = ++sides[part]
  X[part, n] = xa; Y[part, n] = ya; LOW[part, n] = yb; SLOPE[part, n] = (xb - xa) / (yb - ya)
  if (n == 1 || ya < top[part]) top[part] = ya
  if (n == 1 || yb > bottom[part]) bottom[part] = yb
}
# A piece of the edge: a bar with a round end.
function bar(xa, ya, xb, yb, wide,   dx, dy, len, i, x, y, px, py) {
  len = sqrt((xb - xa) ^ 2 + (yb - ya) ^ 2)
  if (len == 0) return
  dx = (xb - xa) / len * wide / 2; dy = (yb - ya) / len * wide / 2
  color[++parts] = edge
  px = xb - dy; py = yb + dx
  side(parts, xa + dy, ya - dx, xa - dy, ya + dx)
  side(parts, xa - dy, ya + dx, px, py)
  for (i = 1; i <= 8; i++) {
    x = xb - dy * cos(i * PI / 8) + dx * sin(i * PI / 8); y = yb + dx * cos(i * PI / 8) + dy * sin(i * PI / 8)
    side(parts, px, py, x, y)
    px = x; py = y
  }
  side(parts, px, py, xa + dy, ya - dx)
}
# Catmull-Rom spline from b to c, with the neighbors a and d.
function curve(a, b, c, d, t) {
  return (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t ^ 2 + (3 * b - a - 3 * c + d) * t ^ 3) / 2
}
function shape(mirrored,   n, i, j, a, c, d, steps, xy, corner, px, py, x, y, ox, oy, body) {
  n = NF - 4
  for (i = 1; i <= n; i++) {
    split($(i + 4), xy, /[,!]/)
    corner[i] = $(i + 4) ~ /!/
    px[i] = left + (mirrored ? width - xy[1] : xy[1]) * scale; py[i] = xy[2] * scale
  }
  if ($1 != "-") color[body = ++parts] = strtonum("0x" $1)
  edge = strtonum("0x" $2)
  for (i = 1; i <= n; i++) {
    c = i % n + 1; a = corner[i] ? i : (i + n - 2) % n + 1; d = corner[c] ? c : c % n + 1
    steps = corner[i] && corner[c] ? 1 : 8
    ox = px[i]; oy = py[i]
    for (j = 1; j <= steps; j++) {
      x = curve(px[a], px[i], px[c], px[d], j / steps); y = curve(py[a], py[i], py[c], py[d], j / steps)
      if (body) side(body, ox, oy, x, y)
      if ($2 != "-") bar(ox, oy, x, y, $3 * scale)
      ox = x; oy = y
    }
  }
}
# The stretches of the line at height y that lie inside a part.
function cut(part, y,   i, j, n, x, at) {
  for (i = 1; i <= sides[part]; i++) if (y >= Y[part, i] && y < LOW[part, i]) {
    x = X[part, i] + (y - Y[part, i]) * SLOPE[part, i]
    for (j = n++; j > 0 && at[j] > x; j--) at[j + 1] = at[j]
    at[j + 1] = x
  }
  for (i = 1; i < n; i += 2) {
    from[++cuts] = at[i]; to[cuts] = at[i + 1]; paint[cuts] = color[part]
    ends[at[i]]; ends[at[i + 1]]
  }
}
# red, green and blue hold the change from one pixel to the next.
function change(x, c, share) {
  red[x] += int(c / 65536) * share; green[x] += int(c / 256) % 256 * share; blue[x] += c % 256 * share
}
function add(xa, xb, c,   a, b) {
  if (xa < 0) xa = 0
  if (xb > xres) xb = xres
  if (xb <= xa) return
  a = int(xa); b = int(xb)
  change(a, c, a + 1 - xa); change(a + 1, c, xa - a)
  change(b, c, xb - b - 1); change(b + 1, c, b - xb)
}
function pixels(c, n,   s) {
  s = c in filled ? filled[c] : sprintf("%c%c%c%c", c % 256, int(c / 256) % 256, int(c / 65536), 255)
  while (length(s) < 4 * n) s = s s
  filled[c] = s
  return substr(s, 1, 4 * n)
}
# CONVFMT keeps two ends apart that are almost the same.
BEGIN { CONVFMT = "%.17g"; PI = atan2(0, -1); scale = height / 72; left = (xres - width * scale) / 2 }
{ shape(0); if ($4) shape(1) }
END {
  for (part = 1; part <= parts; part++)
    for (row = int(top[part]); row <= bottom[part]; row++) here[row] = here[row] " " part
  for (row = 0; row < height; row++) {
    delete red; delete green; delete blue
    n = split(here[row], list, " ")
    # Four lines for each row of pixels make the edges smooth.
    for (y = row + 1 / 8; y < row + 1; y += 1 / 4) {
      delete ends; cuts = 0
      for (i = 1; i <= n; i++) cut(list[i], y)
      m = asorti(ends, sorted, "@ind_num_asc")
      for (i = 1; i < m; i++) {
        a = sorted[i] + 0; b = sorted[i + 1] + 0
        for (j = cuts; j > 0 && !(from[j] <= a && b <= to[j]); j--);
        if (j) add(a, b, paint[j])
      }
    }
    x = r = g = b = 0; line = ""
    m = asorti(red, sorted, "@ind_num_asc")
    for (i = 1; i <= m && (at = sorted[i] + 0) <= xres; i++) {
      line = line pixels(65536 * int(r / 4 + .5) + 256 * int(g / 4 + .5) + int(b / 4 + .5), at - x)
      x = at; r += red[x]; g += green[x]; b += blue[x]
    }
    line = line pixels(0, stride - x)
    picture = picture line
  }
  # Print all or nothing, and only while this console is the one on the screen.
  if ((getline now < active) > 0 && now == console) printf "%s", picture
}
EOF
}
# The console's characters allow only large blocks. Put the smooth picture over them, pixel by pixel, on the same lines.
# Without a usable framebuffer, or when gawk fails or takes too long, the blocks stay. They also come back when
# the console redraws itself, for example after a switch to another console and back.
# This runs in the background, because until login starts the terminal shows what is typed. login hangs the terminal up
# (SIGHUP) and waits for any child it has, so the caller has to be a subshell, which leaves the job to systemd.
smooth() {
  local LC_ALL=C
  local above="$1" lines="$2" rows="$3" cols="$4" width="$5" sys=/sys/class fb=/dev/fb0 mode bits rotate stride xres yres cell console
  local cache=/var/cache/lightxdm active frame new="" old
  { read -r mode <"$sys/graphics/fb0/modes" && read -r bits <"$sys/graphics/fb0/bits_per_pixel" &&
    read -r stride <"$sys/graphics/fb0/stride" && read -r rotate <"$sys/graphics/fbcon/rotate"; } 2>/dev/null || return 0
  [[ "$bits $rotate" == "32 0" && "$stride" =~ ^[1-9][0-9]{2,5}$ && -w "$fb" ]] || return 0
  [[ "$mode" =~ ^[A-Z]:([1-9][0-9]{2,4})x([1-9][0-9]{2,4})[a-z] ]] || return 0
  xres="${BASH_REMATCH[1]}" yres="${BASH_REMATCH[2]}"
  [[ $xres -ge $cols && $yres -ge $rows && $((stride % 4)) -eq 0 && $stride -ge $((4 * xres)) ]] || return 0
  # The kernel can report the size of a monitor that is gone. It must give the rows and columns of the console, or the
  # picture would cover the prompt.
  cell=$((yres / rows))
  [[ $((yres / cell)) -eq $rows && $((xres / (xres / cols))) -eq $cols ]] || return 0
  active="$sys/tty/tty0/active"
  console="$(tty)" && console="${console#/dev/}" && [[ "$(<"$active")" == "$console" ]] || return 0
  trap '' HUP TSTP
  # The next prompt takes the finished picture from here. Its name says for which screen it was made, and by which script.
  frame="$cache/$picture-$xres-$stride-$lines-$cell-$width-$(stat -Lc %i-%Y -- "$0")"
  {
    if [[ "$(stat -c %s -- "$frame")" == $((lines * cell * stride)) ]]; then
      cat -- "$frame"
    else
      mkdir -p -- "$cache" && new="$(mktemp -- "$cache/new.XXXXXX")"
      # tee goes on writing to the screen when the disk is full.
      "${picture}_outline" | LC_ALL=C timeout 3 gawk -b -v xres="$xres" -v stride="$((stride / 4))" -v width="$width" \
        -v height="$((lines * cell))" -v active="$active" -v console="$console" "$(render)" | tee -- ${new:+"$new"}
      # Keep only a whole picture. gawk prints none when another console came to the screen, and a second prompt that was
      # faster has removed this copy.
      if [[ "$(stat -c %s -- "$new")" == $((lines * cell * stride)) ]]; then
        mv -T -- "$new" "$frame"
        for old in "$cache"/*; do [[ "$old" == "$frame" ]] || rm -f -- "$old"; done
      else
        rm -f -- "$new"
      fi
    fi | dd of="$fb" bs="$stride" seek="$((above * cell))" iflag=fullblock conv=notrunc
  } </dev/null >/dev/null 2>&1 &
}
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
  [[ "$picture" != arch || $height -eq 0 ]] || printf '\e]P6008bc7\e]Pe04e4f5'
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
  [[ $height -eq 0 ]] || smooth "$((rows > height + 12 ? (rows - height - 12) / 2 : 0))" "$height" "$rows" "$cols" "$width"
}

# Both lines in /etc/pam.d/login are the setting of --disk-password; nothing else records it.
disk_password_on() {
  local line load=0 purge=0
  while IFS= read -r line || [[ -n "$line" ]]; do
    case "$line" in
      '-auth      [default=ignore] pam_systemd_loadkey.so') load=1 ;;
      '-auth      [default=ignore] pam_exec.so quiet type=auth /usr/bin/keyctl purge -s user cryptsetup') purge=1 ;;
    esac
  done 2>/dev/null <"/etc/pam.d/login"
  [[ $load$purge == 11 ]]
}

# The passphrase that opened the disk goes to this login once, and only when it is the password of this account as well.
# Only the first prompt after a start looks for it. The word that it leaves is for --status and --doctor.
one_password() {
  local LC_ALL=C id words=() word=none result=/run/lightxdm-disk-password
  [[ ! -e "$result" ]] || return 1
  if id="$(/usr/bin/keyctl search @u user cryptsetup @s 2>/dev/null)"; then
    mapfile -d '' -t words < <(/usr/bin/keyctl pipe "$id" 2>/dev/null)
    # The key lives for two and a half minutes. After a logout within that time TTY1 has to ask again, and a passphrase
    # that is not this password must not wait there for anybody.
    if /usr/bin/keyctl unlink "$id" @u 2>/dev/null &&
      [[ ${#words[@]} -gt 0 && -n "${words[-1]}" && -x /usr/bin/unix_chkpwd ]]; then
      word=other
      ! printf '%s\0' "${words[-1]}" | /usr/bin/unix_chkpwd "$1" nonull 2>/dev/null || word=used
    fi
    [[ $word == used ]] || /usr/bin/keyctl unlink "$id" @s 2>/dev/null
  fi
  (umask 022 && set -C && printf '%s\n' "$word" >"$result") 2>/dev/null
  [[ $word == used ]]
}

if disk_password_on && one_password "${!#}"; then
  printf '\e[H\e[J\n  The disk passphrase opens the desktop of %s ...\n' "${!#}"
else
  # agetty has already shown a tty1.issue, the user's own picture.
  [[ -e "${0%/*}/tty1.issue" ]] || (draw "${!#}")
fi
exec /usr/bin/login "$@"
