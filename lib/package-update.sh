#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Run as root by zzz-lightxdm-update.hook after pacman installed or updated lightXDM. The login files in the home
# folders and the TTY1 start script are copies, which a new package does not reach by itself. Each account renews its
# own copies, with its own rights and without a terminal (renew_after_package_update in lib/dotfiles.sh). Only its exit
# status comes back, so no text from a home folder reaches root's terminal, and root itself opens no home folder. PAM,
# packages and the owner stay with lightxdm-update. The package is installed by now, so this always ends with 0.
# shellcheck source=/dev/null
source "$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/install.sh" || exit 0
set +e

inspect_machine_owner
renewed="" left=""
while IFS=: read -r name _ uid gid _ home shell; do
  # lightXDM refuses root, and nobody logs in to the account of a service.
  if [[ "$uid" == 0 ]] || shell_cannot_log_in "$shell"; then
    continue
  fi
  # shellcheck disable=SC2016  # Expand the argument in the account's shell.
  setsid -w timeout -k 5 60 setpriv --reuid "$uid" --regid "$gid" --init-groups --reset-env -- \
    env PATH="$PATH" HOME="$home" bash -c 'source "$1/install.sh" && renew_after_package_update' bash "$SCRIPT_DIR" \
    </dev/null >/dev/null 2>&1
  case $? in
    64) ;;
    65) renewed+=", $name" ;;
    67) renewed+=", $name" left+=", $name" ;;
    *) left+=", $name" ;;
  esac
# The whole list leaves network accounts out, so the owner is asked for by number too.
done < <({ getent passwd; getent passwd "$MACHINE_OWNER_UID"; } | LC_ALL=C sort -t : -k 1,1 -u)

tty1_rc=0
# shellcheck disable=SC2016  # Expand the argument in the child shell.
tty1="$(env OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR" bash -c '
  source "$1/enable-autologin.sh" && refresh_tty1_login
' bash "$SCRIPT_DIR" 2>/dev/null)" || tty1_rc=$?

# What is left for a user comes after what was renewed, so that it is the last thing pacman prints.
[[ "$tty1" != *"Renewed the TTY1 start script "* ]] || echo "lightXDM: renewed the TTY1 start script."
[[ "$tty1" != *"Added the TTY1 prompt drop-in "* ]] || echo "lightXDM: added $AUTOLOGIN_DROPIN_DIR/10-lightxdm-prompt.conf, so TTY1 no longer waits for other services."
[[ -z "$renewed" ]] || echo "lightXDM: renewed the login files of ${renewed#, }."
[[ $tty1_rc -eq 0 ]] || echo "lightXDM: could not renew the files of the TTY1 login, so TTY1 starts as before. Run as the machine login owner: lightxdm-update"

fresh_rc=0
[[ "$MACHINE_OWNER_UID" != none ]] || machine_login_is_fresh 0 || fresh_rc=$?
if old_gnome_auth_line "$(cat -- "$LOGIN_FILE" 2>/dev/null)" >/dev/null; then
  echo "lightXDM: $LOGIN_FILE has a keyring line of an older lightXDM, which accepts a wrong password when no other rule decides. Run in a terminal as the account that set lightXDM up, and answer y if it asks: lightxdm-update"
elif [[ $fresh_rc -eq 1 ]]; then
  echo "lightXDM: no account is recorded as the machine login owner, so updates leave the shared login settings as they are. Run in a terminal as the account that set lightXDM up, and answer y: lightxdm-update"
fi
[[ -z "$left" ]] || echo "lightXDM: some login files of ${left#, } stay as they are, for example because they were edited. Run as that account: lightxdm-update"
exit 0
