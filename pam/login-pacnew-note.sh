#!/bin/sh
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Run by lightxdm-login-pacnew.hook after a pacman transaction touched /etc/pam.d/login. It only reads
# and prints: merging the .pacnew is the user's decision, so it never changes the login file.
login="${LOGIN_FILE:-/etc/pam.d/login}"
record="${PAM_KEYRING_STATE:-/etc/lightxdm/pam-keyring}"
gnome_conf="${GNOME_SESSION_TYPE_DEST:-/etc/lightxdm/gnome-session-type.conf}"
if [ -e "$login.pacnew" ]; then
  steps=""
  if [ -e "$record" ] && [ -e "$gnome_conf" ]; then
    steps="lightxdm-update as the machine login owner afterwards to restore your configured PAM settings (keyring unlock if enabled, and GNOME Wayland startup on TTY1)"
  elif [ -e "$record" ]; then
    steps="lightxdm-update as the machine login owner afterwards to restore your configured PAM settings (keyring unlock if enabled)"
  elif [ -e "$gnome_conf" ]; then
    steps="lightxdm-update as the machine login owner afterwards so GNOME starts on Wayland on TTY1 again"
  fi
  if grep -Fxq -e '-auth      [default=ignore] pam_systemd_loadkey.so' "$login" 2>/dev/null; then
    steps="${steps:+$steps, then }lightxdm-install --disk-password on as the machine login owner to let the disk passphrase open the desktop again"
  fi
  [ -z "$steps" ] || echo "lightXDM: $login.pacnew is waiting. If you take it over $login unchanged (for example with pacdiff), run $steps. Or preview an automatic takeover from that account with: lightxdm-install --pam-only --take-pacnew --dry-run"
fi
exit 0
