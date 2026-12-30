#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/checks.sh: Environment, desktop-target and Xauthority checks

# Read the first configured layout from source $1 into $2. An unavailable or disabled source leaves it empty.
# shellcheck disable=SC2034  # parsed_layout is a nameref to the caller's variable.
read_desktop_keyboard_layout() {
  local -n parsed_layout="$2"
  local kb_line
  parsed_layout=""
  case "$1" in
    X11)
      local x11_file="${X11_KEYBOARD_CONF:-/etc/X11/xorg.conf.d/00-keyboard.conf}"
      [[ -f "$x11_file" && -r "$x11_file" ]] || return 0
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        [[ "$kb_line" =~ ^[[:space:]]*Option[[:space:]]+\"XkbLayout\"[[:space:]]+\"([^\",]+) ]] && parsed_layout="${BASH_REMATCH[1]}"
      done <"$x11_file"
      ;;
    Plasma)
      local kxkb_file="${KXKB_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/kxkbrc}"
      [[ -f "$kxkb_file" && -r "$kxkb_file" ]] || return 0
      local in_layout=0 kxkb_layout="" kxkb_use=""
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        case "$kb_line" in
          "[Layout]"* | "[layout]"*) in_layout=1 ;;
          "["*"]"*) in_layout=0 ;;
          "LayoutList="* | "LayoutList ="* | "layoutlist="* | "layoutlist ="*)
            if [[ $in_layout -eq 1 ]]; then
              kxkb_layout="${kb_line#*=}"
              kxkb_layout="${kxkb_layout%%,*}"
              kxkb_layout="${kxkb_layout#"${kxkb_layout%%[![:space:]]*}"}"
              kxkb_layout="${kxkb_layout%"${kxkb_layout##*[![:space:]]}"}"
            fi
            ;;
          "Use="* | "Use ="* | "use="* | "use ="*)
            if [[ $in_layout -eq 1 ]]; then
              kxkb_use="${kb_line#*=}"
              kxkb_use="${kxkb_use#"${kxkb_use%%[![:space:]]*}"}"
              kxkb_use="${kxkb_use%"${kxkb_use##*[![:space:]]}"}"
            fi
            ;;
        esac
      done <"$kxkb_file"
      case "$kxkb_use" in
        false | False | FALSE) ;;
        *) parsed_layout="$kxkb_layout" ;;
      esac
      ;;
    GNOME | Cinnamon | MATE)
      # gsettings as root would read root's dconf, or leave root-owned dconf files in a preserved $HOME.
      local gsettings_bin="${GSETTINGS_BIN:-gsettings}" gs_schema gs_key=sources gs_out
      local gs_re="\\('xkb',[[:space:]]*'([^'+]+)"
      [[ $EUID -ne 0 ]] && command -v "$gsettings_bin" >/dev/null 2>&1 || return 0
      case "$1" in
        GNOME) gs_schema=org.gnome.desktop.input-sources ;;
        Cinnamon) gs_schema=org.cinnamon.desktop.input-sources ;;
        MATE)
          gs_schema=org.mate.peripherals-keyboard-xkb.kbd
          gs_key=layouts
          gs_re="\\[[[:space:]]*'([^'+[:space:],\\\\]+)"
          ;;
      esac
      gs_out="$("$gsettings_bin" get "$gs_schema" "$gs_key" 2>/dev/null)" || return 0
      [[ "$gs_out" =~ $gs_re ]] && parsed_layout="${BASH_REMATCH[1]}"
      ;;
    XFCE)
      local xfce_file="${XFCE_KEYBOARD_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/xfce4/xfconf/xfce-perchannel-xml/keyboard-layout.xml}"
      [[ -f "$xfce_file" && -r "$xfce_file" ]] || return 0
      local xfce_layout="" xfce_disable=0 xfce_re='name="XkbLayout"[^>]*value="([^",]*)'
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        [[ "$kb_line" == *'name="XkbDisable"'* && "$kb_line" == *'value="true"'* ]] && xfce_disable=1
        if [[ "$kb_line" =~ $xfce_re ]]; then
          xfce_layout="${BASH_REMATCH[1]}"
          xfce_layout="${xfce_layout#"${xfce_layout%%[![:space:]]*}"}"
          xfce_layout="${xfce_layout%"${xfce_layout##*[![:space:]]}"}"
        fi
      done <"$xfce_file"
      [[ $xfce_disable -eq 0 ]] && parsed_layout="$xfce_layout"
      ;;
    LXQt)
      local lxqt_file="${LXQT_KEYBOARD_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/lxqt/session.conf}"
      [[ -f "$lxqt_file" && -r "$lxqt_file" ]] || return 0
      local in_keyboard=0 lxqt_layout=""
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
        case "$kb_line" in
          "[Keyboard]"* | "[keyboard]"*) in_keyboard=1 ;;
          "["*"]"*) in_keyboard=0 ;;
          "layout="* | "layout ="* | "Layout="* | "Layout ="*)
            if [[ $in_keyboard -eq 1 ]]; then
              lxqt_layout="${kb_line#*=}"
              lxqt_layout="${lxqt_layout#"${lxqt_layout%%[![:space:]\"\']*}"}"
              lxqt_layout="${lxqt_layout%%,*}"
              lxqt_layout="${lxqt_layout%"${lxqt_layout##*[![:space:]\"\']}"}"
            fi
            ;;
        esac
      done <"$lxqt_file"
      parsed_layout="$lxqt_layout"
      ;;
    Sway)
      local sway_file="${SWAY_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/sway/config}"
      [[ -f "$sway_file" && -r "$sway_file" ]] || return 0
      local in_input=0 sway_val=""
      local sway_inline_re="^input[[:space:]]+(\"[^\"]+\"|'[^']+'|[^[:space:]\\{]+)([[:space:]]+|[[:space:]]*\\{[[:space:]]*)xkb_layout[[:space:]]+(.+)$"
      local sway_block_re="^input[[:space:]]+(\"[^\"]+\"|'[^']+'|[^[:space:]\\{]+)[[:space:]]*\\{(.*)$"
      local sway_key_re="^xkb_layout[[:space:]]+(.+)$"
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        kb_line="${kb_line%%#*}"
        kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
        kb_line="${kb_line%"${kb_line##*[![:space:]]}"}"
        [[ -n "$kb_line" ]] || continue
        sway_val=""
        if [[ "$kb_line" =~ $sway_inline_re ]]; then
          sway_val="${BASH_REMATCH[3]}"
        elif [[ $in_input -eq 0 && "$kb_line" =~ $sway_block_re ]]; then
          in_input=1
          kb_line="${BASH_REMATCH[2]}"
          kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
          [[ "$kb_line" =~ $sway_key_re ]] && sway_val="${BASH_REMATCH[1]}"
        elif [[ $in_input -eq 1 && "$kb_line" =~ $sway_key_re ]]; then
          sway_val="${BASH_REMATCH[1]}"
        fi
        if [[ -n "$sway_val" ]]; then
          sway_val="${sway_val%%\}*}"
          sway_val="${sway_val#"${sway_val%%[![:space:]\"\']*}"}"
          sway_val="${sway_val%%,*}"
          sway_val="${sway_val%"${sway_val##*[![:space:]\"\']}"}"
          sway_val="${sway_val%%[[:space:]]*}"
          # A $variable layout (set $kbl de) is not resolved: skip it rather than name it.
          [[ "$sway_val" != \$* ]] || sway_val=""
          if [[ -n "$sway_val" ]]; then
            parsed_layout="$sway_val"
            break
          fi
        fi
        [[ $in_input -eq 1 && "$kb_line" == *"}"* ]] && in_input=0
      done <"$sway_file"
      ;;
    Hyprland)
      local hypr_file="${HYPRLAND_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.conf}"
      [[ -f "$hypr_file" && -r "$hypr_file" ]] || return 0
      local in_input=0 hypr_val=""
      local hypr_block_re="^input[[:space:]]*\\{(.*)$"
      local hypr_key_re="^kb_layout[[:space:]]*=(.*)$"
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        kb_line="${kb_line%$'\r'}"
        kb_line="${kb_line%%#*}"
        kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
        kb_line="${kb_line%"${kb_line##*[![:space:]]}"}"
        [[ -n "$kb_line" ]] || continue
        if [[ $in_input -eq 0 ]]; then
          if [[ "$kb_line" =~ $hypr_block_re ]]; then
            in_input=1
            kb_line="${BASH_REMATCH[1]}"
            kb_line="${kb_line#"${kb_line%%[![:space:]]*}"}"
          else
            continue
          fi
        elif [[ "$kb_line" == *"{"* ]]; then
          in_input=$((in_input + 1))
        fi
        if [[ $in_input -eq 1 && "$kb_line" =~ $hypr_key_re ]]; then
          hypr_val="${BASH_REMATCH[1]}"
          hypr_val="${hypr_val%%\}*}"
          hypr_val="${hypr_val#"${hypr_val%%[![:space:]\"\']*}"}"
          hypr_val="${hypr_val%%,*}"
          hypr_val="${hypr_val%"${hypr_val##*[![:space:]\"\']}"}"
          hypr_val="${hypr_val%%[[:space:]]*}"
          # A $variable layout ($kbl = de) is not resolved: skip it rather than name it.
          [[ "$hypr_val" != \$* ]] || hypr_val=""
          if [[ -n "$hypr_val" ]]; then
            parsed_layout="$hypr_val"
            break
          fi
        fi
        if [[ "$kb_line" == *"}"* ]]; then
          in_input=$((in_input - 1))
          ((in_input < 0)) && in_input=0
        fi
      done <"$hypr_file"
      ;;
  esac
  return 0
}

# Compare the TTY1 keymap with the target desktop ($2, optional session type $3).
# Set $1 (or print) a warning on a mismatch or conflicting sources for an unknown target.
check_console_keymap() {
  local target_de="${2:-}" sources=()
  case "$target_de" in
    "") sources=(X11 Plasma GNOME Cinnamon MATE XFCE LXQt Sway Hyprland) ;;
    plasma) sources=(Plasma) ;;
    gnome | budgie) sources=(GNOME) ;;
    sway) sources=(Sway) ;;
    hyprland | hyprland-uwsm) sources=(Hyprland) ;;
    cinnamon) sources=(Cinnamon X11) ;;
    mate) sources=(MATE X11) ;;
    xfce) sources=(XFCE X11) ;;
    lxqt) sources=(LXQt X11) ;;
    *)
      if [[ "${3:-}" == x11 ]] || { [[ -z "${3:-}" ]] && is_x11_target "$target_de"; }; then
        sources=(X11)
      fi
      ;;
  esac

  local source layout desktop_layout="" details="" conflict=0
  for source in "${sources[@]}"; do
    read_desktop_keyboard_layout "$source" layout
    [[ -n "$layout" ]] || continue
    [[ -z "$desktop_layout" || "$desktop_layout" == "$layout" ]] || conflict=1
    desktop_layout="$layout"
    [[ -z "$target_de" ]] || break
    details+="${details:+, }$source '$layout'"
  done
  [[ -n "$desktop_layout" ]] || return 0

  local km_msg=""
  if [[ $conflict -eq 1 ]]; then
    km_msg="desktop keyboard layouts disagree ($details) — confirm the intended desktop layout"
  else
    local vconsole_file="${VCONSOLE_CONF:-/etc/vconsole.conf}" effective_keymap=us kb_line
    if [[ -f "$vconsole_file" && -r "$vconsole_file" ]]; then
      while IFS= read -r kb_line || [[ -n "$kb_line" ]]; do
        [[ "$kb_line" =~ ^[[:space:]]*KEYMAP=[\"\']?([^\"\'[:space:]#]+) ]] && effective_keymap="${BASH_REMATCH[1]}"
      done <"$vconsole_file"
    fi
    # Console keymaps extend layout names (trq for tr) or use a name from systemd's kbd-model-map (uk for gb).
    [[ "$effective_keymap" != "$desktop_layout"* ]] || return 0
    # Forms of the same layout that kbd ships and the map does not list.
    case "$desktop_layout:$effective_keymap" in
      us:colemak* | us:dvorak* | de:neo* | de:bone* | de:koy* | de:adnw* | ch:de_CH*) return 0 ;;
    esac
    local suggest_keymap="" km_console km_layouts _
    local keymaps_dir="${KBD_KEYMAPS_DIR:-/usr/share/kbd/keymaps}"
    if [[ -r "${KBD_MODEL_MAP:-/usr/share/systemd/kbd-model-map}" ]]; then
      while read -r km_console km_layouts _; do
        [[ -n "$km_console" && "$km_console" != "#"* && "${km_layouts%%,*}" == "$desktop_layout" ]] || continue
        [[ "$km_console" != "$effective_keymap" ]] || return 0
        # The first entry, unless one is named like the layout (es, not es-dvorak).
        [[ -n "$suggest_keymap" && "$km_console" != "$desktop_layout" ]] || suggest_keymap="$km_console"
      done <"${KBD_MODEL_MAP:-/usr/share/systemd/kbd-model-map}"
    fi
    suggest_keymap="${suggest_keymap:-$desktop_layout}"
    # kbd's de, fr and sg have no keys for letters such as ü and é. Their -latin1 forms do. Other plain forms have their
    # letters, and AltGr+4 types $ in no as on the desktop, but not in no-latin1.
    [[ ! "$suggest_keymap" =~ ^(de|fr|sg)$ || -z "$(find "$keymaps_dir/" -name "$suggest_keymap-latin1.map*" -print -quit 2>/dev/null)" ]] ||
      suggest_keymap+=-latin1
    # kbd ships no keymap for some layouts (kr), so there is nothing to set.
    [[ ! -d "$keymaps_dir" || -n "$(find "$keymaps_dir/" -name "$suggest_keymap.map*" -print -quit 2>/dev/null)" ]] || return 0
    # Not localectl: even with --no-convert, set-keymap can rewrite a hand-edited 00-keyboard.conf of Xorg.
    printf -v km_msg "console keymap '%s' differs from desktop layout '%s' — fix: set the line KEYMAP=%s in /etc/vconsole.conf as root, then restart" \
      "$effective_keymap" "$desktop_layout" "$suggest_keymap"
  fi
  if [[ -n "${1:-}" ]]; then
    printf -v "$1" '%s' "$km_msg"
  else
    printf '%s\n' "$km_msg"
  fi
  return 1
}

# Check if LANG in /etc/locale.conf is generated in `locale -a`.
# Sets $1 (or prints) the missing locale and returns 1 when not generated; returns 0 when valid, C/POSIX, or absent.
check_system_locale() {
  local LC_ALL=C
  local locale_conf="${LOCALE_CONF:-/etc/locale.conf}"
  [[ -f "$locale_conf" && -r "$locale_conf" ]] || return 0

  local lang="" line
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*LANG=[\"\']?([^\"\'[:space:]#;]+) ]] && lang="${BASH_REMATCH[1]}"
  done <"$locale_conf"

  [[ -z "$lang" ]] && return 0
  local target="${lang,,}"
  target="${target//-/}"
  target="${target//[[:space:]]/}"
  case "$target" in
    c | posix | c.utf8 | posix.utf8) return 0 ;;
  esac

  command -v locale >/dev/null 2>&1 || return 0

  local loc
  while IFS= read -r loc || [[ -n "$loc" ]]; do
    loc="${loc,,}"
    loc="${loc//-/}"
    loc="${loc//[[:space:]]/}"
    [[ "$loc" == "$target" ]] && return 0
  done < <(locale -a 2>/dev/null || true)

  if [[ -n "${1:-}" ]]; then
    printf -v "$1" '%s' "$lang"
  else
    printf '%s\n' "$lang"
  fi
  return 1
}

# Return 0 when $1 is a Wayland target: built-in plasma/gnome/budgie or a custom id with a .wayland-session template.
is_wayland_target() {
  local target="${1:-}"
  [[ -n "$target" ]] || return 1
  case "$target" in
    plasma | gnome | budgie) return 0 ;;
  esac
  is_builtin_de_id "$target" && return 1
  local tmpl=""
  if tmpl="$(xinitrc_template "$target" 2>/dev/null)"; then
    if [[ "${tmpl##*/}" == .wayland-session-* ]]; then
      return 0
    fi
  fi
  return 1
}

# Resolve whether a Wayland target is active:
# 1) $1 (existing_de) when non-empty
# 2) any candidate in "$@" (e.g. detected_des)
# 3) an existing ~/.config/lightxdm/.wayland-session-* template when no candidates are provided
resolve_wayland_target() {
  local existing="$1"
  shift || true
  if [[ -n "$existing" ]]; then
    is_wayland_target "$existing" && return 0
    return 1
  fi
  local cand
  for cand in "$@"; do
    is_wayland_target "$cand" && return 0
  done
  if [[ $# -eq 0 ]]; then
    local tmpl_file
    for tmpl_file in "$HOME/.config/lightxdm"/.wayland-session-*; do
      [[ -f "$tmpl_file" ]] && return 0
    done
  fi
  return 1
}

# Return 0 when $1 is an X11 target: built-in xfce/lxqt/lxde/mate/cinnamon/i3 or a custom id with an .xinitrc template.
is_x11_target() {
  local target="${1:-}"
  [[ -n "$target" ]] || return 1
  case "$target" in
    plasma | gnome | budgie) return 1 ;;
  esac
  is_builtin_de_id "$target" && return 0
  local tmpl=""
  if tmpl="$(xinitrc_template "$target" 2>/dev/null)"; then
    if [[ "${tmpl##*/}" == .xinitrc-* ]]; then
      return 0
    fi
  fi
  return 1
}

# Resolve whether an X11 target is active:
# 1) $1 (existing_de) when non-empty
# 2) any candidate in "$@" (e.g. detected_des)
# 3) an existing ~/.config/lightxdm/.xinitrc-* template when no candidates are provided
resolve_x11_target() {
  local existing="$1"
  shift || true
  if [[ -n "$existing" ]]; then
    is_x11_target "$existing" && return 0
    return 1
  fi
  local cand
  for cand in "$@"; do
    is_x11_target "$cand" && return 0
  done
  if [[ $# -eq 0 ]]; then
    local tmpl_file
    for tmpl_file in "$HOME/.config/lightxdm"/.xinitrc-*; do
      [[ -f "$tmpl_file" ]] && return 0
    done
  fi
  return 1
}

# True when light-locker's note applies to target $1: an X11 target other than Cinnamon, whose cinnamon-screensaver (a
# dependency of the cinnamon package) locks without a display manager.
light_locker_target() { [[ ${1:-} != cinnamon ]] && is_x11_target "${1:-}"; }

# light-locker locks the screen only under LightDM (it exits at session start without LightDM's XDG_SESSION_PATH), and
# XFCE's lock action falls back to it; a lock command set in XFCE's session settings (/general/LockCommand) runs alone,
# so one that runs light-locker keeps the lock broken even with xfce4-screensaver installed. For a light_locker_target,
# write the note naming a locker that works without a display manager to $1 when light-locker is installed; return 1
# when it is not. Wayland desktops use their own lockers.
light_locker_note() {
  command -v "${LIGHT_LOCKER_BIN:-light-locker}" >/dev/null 2>&1 || return 1
  printf -v "$1" 'light-locker locks the screen only under LightDM, which the TTY1 login replaces; use a locker that works without a display manager: xfce4-screensaver on XFCE (and clear an XFCE lock command that runs light-locker: xfconf-query -c xfce4-session -p /general/LockCommand -r), mate-screensaver on MATE, xscreensaver elsewhere (see %s)' \
    "$(doc_path installation.md)"
}

# Check whether the running kernel's module directory exists in /usr/lib/modules.
# Sets $1 (or prints) the warning message and returns 1 when missing; returns 0 when present, and before the first boot,
# where the running kernel is that of the installation medium.
check_kernel_modules() {
  ! system_is_offline || return 0
  command -v uname >/dev/null 2>&1 || return 0
  local kver=""
  kver="$(uname -r 2>/dev/null || true)"
  [[ -n "$kver" ]] || return 0

  local modules_dir="${KERNEL_MODULES_DIR:-/usr/lib/modules}"
  [[ -d "$modules_dir/$kver" ]] && return 0

  local has_any_kdir=0 kdir=""
  for kdir in "$modules_dir"/*/; do
    if [[ -d "$kdir" ]]; then
      has_any_kdir=1
      break
    fi
  done
  [[ $has_any_kdir -eq 1 ]] || return 0

  local mod_msg=""
  printf -v mod_msg 'running kernel %s has no modules in %s (kernel updated without a reboot) — reboot before starting the desktop' \
    "$kver" "$modules_dir"
  if [[ -n "${1:-}" ]]; then
    printf -v "$1" '%s' "$mod_msg"
  else
    printf '%s\n' "$mod_msg"
  fi
  return 1
}

# Check whether nvidia_drm modesetting is off: reads N or 0 from parameter file.
# Returns 0 when modeset parameter file exists and reads N or 0; 1 otherwise.
nvidia_drm_modeset_is_off() {
  local modeset_file="${NVIDIA_DRM_MODESET:-/sys/module/nvidia_drm/parameters/modeset}"
  [[ -f "$modeset_file" && -r "$modeset_file" ]] || return 1

  local val=""
  read -r val <"$modeset_file" || true
  case "$val" in
    N | n | 0) return 0 ;;
  esac
  return 1
}

# Name the file of the next TTY1 login; XAUTHORITY_FILE overrides it. Inside a graphical session an XAUTHORITY outside
# HOME belongs to that session. Limit: such a path set in the user's own profile then counts only outside the desktop.
resolve_xauthority_file() {
  local from_env="${XAUTHORITY:-}"
  [[ -z "${DISPLAY:-}${WAYLAND_DISPLAY:-}" || "$from_env" == "${HOME%/}"/* ]] || from_env=""
  printf -v "$1" '%s' "${XAUTHORITY_FILE:-${from_env:-$HOME/.Xauthority}}"
}

# Return 0 when $1 is owned by the current effective user.
xauthority_file_is_owned() {
  [[ -O "$1" ]]
}

xauthority_permissions_ok() {
  # Follow a link for inspection. The last two octal digits cover all group and other access.
  [[ -r "$1" && -w "$1" && "$(stat -Lc %a -- "$1" 2>/dev/null)" == *00 ]]
}

xauthority_can_chown() {
  [[ "$1" == "$HOME/.Xauthority" && -f "$1" && ! -L "$1" ]]
}

xauthority_lock_stat() {
  if [[ -e "$1" || -L "$1" ]]; then
    LC_ALL=C stat -c '%F|%d:%i:%w:%y|%Y|%Z:%z' -- "$1" 2>/dev/null || printf 'unknown\n'
  fi
}

# Inspect both names without acquiring the lock (even a read-only xauth command can remove locks).
# xauth expires the create file by ctime after ten minutes. A recent change to either name
# defers the whole repair. Keep the device, inode and timestamps for the check at cleanup.
inspect_xauthority_locks() {
  local file="$1" lock attrs kind mtime changed ctime note
  XAUTH_LOCK_STAMPS=() XAUTH_LOCK_ADVICE="" XAUTH_LOCK_BUSY=0 XAUTH_STALE_LOCKS=()
  for lock in "${file}-c" "${file}-l"; do
    attrs="$(xauthority_lock_stat "$lock")"
    XAUTH_LOCK_STAMPS+=("$attrs")
    [[ -n "$attrs" ]] || continue
    IFS='|' read -r kind _ mtime changed <<<"$attrs"
    ctime="${changed%%:*}"
    case "$kind" in
      'regular file' | 'regular empty file')
        if [[ "$mtime" =~ ^[0-9]+$ && "$ctime" =~ ^[0-9]+$ ]] &&
          (( EPOCHSECONDS - mtime > 600 && EPOCHSECONDS - ctime > 600 )); then
          XAUTH_STALE_LOCKS+=("$lock")
        else
          XAUTH_LOCK_BUSY=1
        fi
        continue
        ;;
      unknown) XAUTH_LOCK_BUSY=1; continue ;;
      directory) printf -v note 'xauth lock directory %s — move it aside with: %s' "$lock" "$(move_aside_cmd "$lock" .lightxdm-moved)" ;;
      *) printf -v note 'non-regular xauth lock %s — inspect with: ls -ld %q' "$lock" "$lock" ;;
    esac
    XAUTH_LOCK_ADVICE+="${XAUTH_LOCK_ADVICE:+; }$note"
  done
  if [[ $XAUTH_LOCK_BUSY -eq 1 ]]; then
    XAUTH_LOCK_ADVICE="$file is busy — retry after the Xauthority writer finishes"
  fi
  if [[ -n "$XAUTH_LOCK_ADVICE" ]]; then
    XAUTH_STALE_LOCKS=()
  fi
}

# Called immediately before changing Xauthority, after any sudo prompt. Return 2 if a writer
# may be active. A normal xauth quit acquires and releases the lock without saving credentials.
clear_xauthority_locks() {
  local file="$1" create_stamp="$2" link_stamp="$3" current
  inspect_xauthority_locks "$file"
  [[ $XAUTH_LOCK_BUSY -eq 0 && "${XAUTH_LOCK_STAMPS[0]}" == "$create_stamp" &&
    "${XAUTH_LOCK_STAMPS[1]}" == "$link_stamp" ]] || return 2
  [[ ${#XAUTH_STALE_LOCKS[@]} -gt 0 ]] || return 0
  if [[ -n "$create_stamp" && ! -L "$file" && ( ! -e "$file" || ( -f "$file" && -r "$file" ) ) ]] &&
    command -v xauth >/dev/null 2>&1; then
    xauth -f "$file" quit </dev/null >/dev/null 2>&1 || return 2
  else
    # xauth cannot expire a lone -l, and opening an unusable credential file can fail after
    # locking it. Keep -c in place until last so a writer cannot acquire it between unlinks.
    if [[ -n "$link_stamp" ]]; then
      [[ "$(xauthority_lock_stat "$file-c")" == "$create_stamp" &&
        "$(xauthority_lock_stat "$file-l")" == "$link_stamp" ]] || return 2
      rm -f -- "$file-l" || return 1
    fi
    if [[ -n "$create_stamp" ]]; then
      [[ ! -e "$file-l" && ! -L "$file-l" ]] || return 2
      current="$(xauthority_lock_stat "$file-c")"
      if [[ "$create_stamp" == "$link_stamp" ]]; then
        # Unlinking the other hard link just changed ctime on this inode.
        create_stamp="${create_stamp%|*}" current="${current%|*}"
      fi
      [[ "$current" == "$create_stamp" ]] || return 2
      rm -f -- "$file-c" || return 1
    fi
  fi
  [[ ! -e "$file-c" && ! -L "$file-c" && ! -e "$file-l" && ! -L "$file-l" ]] || return 2
}

# Check whether the active Xauthority file is private, usable by the target user and free of locks.
# Sets $1 (or prints the warning) and returns 1 when a problem is found.
check_xauthority() {
  # -O, -r and -w test the effective user; as root they say nothing about the desktop user's file.
  [[ $EUID -ne 0 ]] || return 0
  local xauth_file
  resolve_xauthority_file xauth_file
  # Not root here, so the file belongs to the effective user; SUDO_USER is whoever ran sudo -u.
  local xauth_user
  # shellcheck disable=SC2016 # literal $USER fallback when username cannot be resolved
  xauth_user="$(desktop_user)" || xauth_user='$USER'

  local xauth_problems=() msg_part=""
  local XAUTH_LOCK_STAMPS=() XAUTH_LOCK_ADVICE="" XAUTH_LOCK_BUSY=0 XAUTH_STALE_LOCKS=()
  inspect_xauthority_locks "$xauth_file"
  # Commands get %q paths so a pasted path with spaces stays one word; the text keeps the plain path.
  if [[ $XAUTH_LOCK_BUSY -eq 1 ]]; then
    xauth_problems+=("$XAUTH_LOCK_ADVICE")
  elif [[ -L "$xauth_file" && ! -e "$xauth_file" ]]; then
    printf -v msg_part '%s is a broken symlink — remove it with: rm -f %q' "$xauth_file" "$xauth_file"
    xauth_problems+=("$msg_part")
  elif [[ -e "$xauth_file" && ! -f "$xauth_file" ]]; then
    if [[ -d "$xauth_file" && ! -L "$xauth_file" ]]; then
      printf -v msg_part '%s is a directory, not a file — move it aside with: sudo %s' \
        "$xauth_file" "$(move_aside_cmd "$xauth_file" .lightxdm-moved)"
    else
      printf -v msg_part '%s is not a regular file — remove it with: rm -f %q' "$xauth_file" "$xauth_file"
    fi
    xauth_problems+=("$msg_part")
  elif [[ -e "$xauth_file" ]]; then
    if [[ -L "$xauth_file" ]] && { ! xauthority_file_is_owned "$xauth_file" || [[ ! -r "$xauth_file" || ! -w "$xauth_file" ]]; }; then
      printf -v msg_part '%s links to a file %s cannot use — replace the link with: rm -f %q' \
        "$xauth_file" "$xauth_user" "$xauth_file"
      xauth_problems+=("$msg_part")
    elif ! xauthority_file_is_owned "$xauth_file"; then
      if xauthority_can_chown "$xauth_file"; then
        printf -v msg_part '%s is not owned by %s — fix with: sudo chown %s: %q' \
          "$xauth_file" "$xauth_user" "$xauth_user" "$xauth_file"
      else
        printf -v msg_part '%s is not owned by %s — verify the configured Xauthority path and its owner' "$xauth_file" "$xauth_user"
      fi
      xauth_problems+=("$msg_part")
    elif ! xauthority_permissions_ok "$xauth_file"; then
      if [[ -L "$xauth_file" ]]; then
        printf -v msg_part '%s links to a file with unsafe permissions — verify its target and set the target mode to 0600' "$xauth_file"
      else
        printf -v msg_part '%s needs owner read/write access and no group or other permissions — fix with: chmod 600 %q' \
          "$xauth_file" "$xauth_file"
      fi
      xauth_problems+=("$msg_part")
    fi
  fi

  if [[ ${#XAUTH_STALE_LOCKS[@]} -gt 0 ]]; then
    xauth_problems+=("possibly stale xauth lock ${XAUTH_STALE_LOCKS[*]} — run $(script_cmd install.sh) --fix to recheck before removal")
  elif [[ $XAUTH_LOCK_BUSY -eq 0 && -n "$XAUTH_LOCK_ADVICE" ]]; then
    xauth_problems+=("$XAUTH_LOCK_ADVICE")
  fi

  [[ ${#xauth_problems[@]} -eq 0 ]] && return 0

  local xauth_msg=""
  printf -v xauth_msg '%s; ' "${xauth_problems[@]}"
  xauth_msg="${xauth_msg%; }"
  if [[ -n "${1:-}" ]]; then
    printf -v "$1" '%s' "$xauth_msg"
  else
    printf '%s\n' "$xauth_msg"
  fi
  return 1
}
