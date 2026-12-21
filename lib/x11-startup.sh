#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later

# Write a standalone launcher for a validated desktop id. X11_STARTUP delimits
# the shared commands between the session exports and the desktop-specific ending.
# Custom session entries can supply a desktop name, a shell-quoted exec line and a source comment.
render_xinitrc() {
  local id="$1" title="$1" desktop="${2:-}" exec_line="${3:-exec $1}" source_comment="${4:-}"
  local activation_comment="" start_polkit=0
  case "$id" in
    xfce)
      title=XFCE
      exec_line='exec startxfce4'
      start_polkit=1
      ;;
    mate)
      title=MATE
      exec_line='exec mate-session'
      ;;
    cinnamon)
      title=Cinnamon
      desktop=X-Cinnamon
      # The shipped launcher includes this trailing space in its fingerprint.
      exec_line='exec cinnamon-session '
      ;;
    lxde)
      title=LXDE
      exec_line='exec startlxde'
      activation_comment='# LXDE does not update the activation environment itself.'
      ;;
    lxqt)
      title=LXQt
      exec_line='exec startlxqt'
      ;;
    i3)
      activation_comment='# i3 does not update the activation environment itself, unlike full desktops.'
      start_polkit=1
      ;;
    *)
      activation_comment='# Window managers often do not update the activation environment themselves.'
      start_polkit=1
      ;;
  esac
  printf -v desktop '%q' "${desktop:-$title}"
  cat <<EOF || return 1
#!/bin/bash
${source_comment}# .xinitrc for lightXDM: start $title with dbus and session vars
# shellcheck disable=SC1090

# Session variables from ~/.config/environment.d, like a display manager session; startx's display
# and cookie file stay, lightXDM's session exports below win, and ~/.xprofile can override them.
if [ -x "\${ENVIRONMENT_D_GENERATOR:-/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator}" ]; then
  unset _lightxdm_display _lightxdm_xauthority _lightxdm_wayland_display
  _lightxdm_ifs="\$IFS"
  if [ -n "\${DISPLAY+x}" ]; then _lightxdm_display="\$DISPLAY"; fi
  if [ -n "\${XAUTHORITY+x}" ]; then _lightxdm_xauthority="\$XAUTHORITY"; fi
  if [ -n "\${WAYLAND_DISPLAY+x}" ]; then _lightxdm_wayland_display="\$WAYLAND_DISPLAY"; fi
  set -a
  eval "\$("\${ENVIRONMENT_D_GENERATOR:-/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator}")"
  set +a
  IFS="\$_lightxdm_ifs"
  if [ -n "\${_lightxdm_display+x}" ]; then export DISPLAY="\$_lightxdm_display"; else unset DISPLAY; fi
  if [ -n "\${_lightxdm_xauthority+x}" ]; then export XAUTHORITY="\$_lightxdm_xauthority"; else unset XAUTHORITY; fi
  if [ -n "\${_lightxdm_wayland_display+x}" ]; then export WAYLAND_DISPLAY="\$_lightxdm_wayland_display"; else unset WAYLAND_DISPLAY; fi
  unset _lightxdm_display _lightxdm_xauthority _lightxdm_wayland_display _lightxdm_ifs
fi

export DESKTOP_SESSION=$id
export XDG_CURRENT_DESKTOP=$desktop
export XDG_SESSION_TYPE=x11

EOF
  cat <<'X11_STARTUP' || return 1
if command -v xrdb >/dev/null 2>&1; then
  [[ -f "${SYS_XRESOURCES:-/etc/X11/xinit/.Xresources}" ]] && xrdb -merge "${SYS_XRESOURCES:-/etc/X11/xinit/.Xresources}"
  [[ -f ~/.Xresources ]] && xrdb -merge ~/.Xresources
fi
if command -v xmodmap >/dev/null 2>&1; then
  [[ -f "${SYS_XMODMAP:-/etc/X11/xinit/.Xmodmap}" ]] && xmodmap "${SYS_XMODMAP:-/etc/X11/xinit/.Xmodmap}"
  [[ -f ~/.Xmodmap ]] && xmodmap ~/.Xmodmap
fi
[[ -f "${SYS_XPROFILE:-/etc/xprofile}" ]] && source "${SYS_XPROFILE:-/etc/xprofile}"
[[ -f ~/.xprofile ]] && source ~/.xprofile

if [ -d "${XINITRC_D:-/etc/X11/xinit/xinitrc.d}" ]; then
  for f in "${XINITRC_D:-/etc/X11/xinit/xinitrc.d}"/?*.sh; do
    [ -x "$f" ] && . "$f"
  done
  unset f
fi

# Source GPG agent integration for GNOME Keyring
if [[ -f ~/.gpg-agent-gnome ]]; then
  source ~/.gpg-agent-gnome
fi

X11_STARTUP
  if [[ -n "$activation_comment" ]]; then
    printf '%s\n' "$activation_comment" || return 1
    cat <<'EOF' || return 1
if command -v dbus-update-activation-environment >/dev/null 2>&1; then
  dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE ${SSH_AUTH_SOCK:+SSH_AUTH_SOCK}
fi

EOF
  fi
  if [[ $start_polkit -eq 1 ]]; then
    cat <<'EOF' || return 1
if [ -x "${POLKIT_GNOME_AGENT:-/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1}" ]; then
  "${POLKIT_GNOME_AGENT:-/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1}" &
fi

EOF
  fi
  if [[ "$id" == lxqt ]]; then
    printf '%s\n' '# LXQt: for polkit authentication, install lxqt-policykit' || return 1
  fi
  printf '%s\n' "$exec_line"
}
