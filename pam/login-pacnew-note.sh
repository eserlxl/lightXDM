#!/bin/sh
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Run by lightxdm-login-pacnew.hook after a pacman transaction touched /etc/pam.d/login. It only reads
# and prints: merging the .pacnew is the user's decision, so it never changes the login file.
login="${LOGIN_FILE:-/etc/pam.d/login}"
record="${PAM_KEYRING_STATE:-/etc/lightxdm/pam-keyring}"
gnome_conf="${GNOME_SESSION_TYPE_DEST:-/etc/lightxdm/gnome-session-type.conf}"
if [ -e "$login.pacnew" ]; then
  if [ -e "$record" ] && [ -e "$gnome_conf" ]; then
    echo "lightXDM: $login.pacnew is waiting. If you take it over $login (for example with pacdiff), run lightxdm-update as the machine login owner afterwards to restore your configured PAM settings (keyring unlock if enabled, and GNOME Wayland startup on TTY1). Or preview an automatic takeover from that account with: lightxdm-install --pam-only --take-pacnew --dry-run"
    echo "lightXDM: If you selected --no-keyring (including after a reinstall), keep --no-keyring for automatic takeover so keyring setup stays off and GNOME's session-type block is restored; preview with: lightxdm-install --pam-only --take-pacnew --no-keyring --dry-run"
  elif [ -e "$record" ]; then
    echo "lightXDM: $login.pacnew is waiting. If you take it over $login (for example with pacdiff), run lightxdm-update as the machine login owner afterwards to restore your configured PAM settings (keyring unlock if enabled). Or preview an automatic takeover from that account with: lightxdm-install --pam-only --take-pacnew --dry-run"
    echo "lightXDM: If you selected --no-keyring (including after a reinstall), keep --no-keyring for automatic takeover so keyring setup stays off; preview with: lightxdm-install --pam-only --take-pacnew --no-keyring --dry-run"
  elif [ -e "$gnome_conf" ]; then
    echo "lightXDM: $login.pacnew is waiting. If you take it over $login (for example with pacdiff), run lightxdm-update as the machine login owner afterwards so GNOME starts on Wayland on TTY1 again. Or preview an automatic takeover from that account with: lightxdm-install --pam-only --take-pacnew --no-keyring --dry-run"
  fi
fi
exit 0
