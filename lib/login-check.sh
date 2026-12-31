#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Pacman has already committed the transaction. Report definite login failures and always succeed.
exec 2>/dev/null
# One limit for all of it: a link into a home on a server that does not answer must not hold pacman.
if [[ "${1:-}" != bounded ]]; then
  timeout -k 1 20 "$BASH" "${BASH_SOURCE[0]}" bounded
  exit 0
fi
# shellcheck source=/dev/null
source "$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)/install.sh" || exit 0
set +e

inspect_machine_owner --uid-only
[[ "$MACHINE_OWNER_UID" =~ ^[1-9][0-9]*$ ]] || exit 0
entry="$(timeout -k 1 3 getent passwd "$MACHINE_OWNER_UID")" || exit 0
IFS=: read -r name _ uid gid _ home shell <<<"$entry"
[[ -n "$name" && "$uid" == "$MACHINE_OWNER_UID" && "$gid" =~ ^[0-9]+$ && "$home" == /* ]] || exit 0

# A home on a server that does not answer must not hold pacman.
# shellcheck disable=SC2034  # Read by pam_probe_path in lib/pam.sh.
IFS= read -r -d '' pam_probe_home < <(timeout -k 1 3 readlink -ez -- "$home") || pam_probe_home="$home"
mapfile -t problems < <(pam_login_problems; pam_login_shell_problem "$shell")

# pacman names the files of the transaction on standard input. These programs and sessions are gone.
gone=()
while IFS= read -r target; do
  [[ "$target" != usr/@(bin|share/wayland-sessions|share/xsessions)/* || -e "${SESSION_ROOT:-}/$target" ]] || gone+=("${target##*/}")
done

# Only the child inspects the home files and runs the loader check. After status 0 its output names the programs that
# cannot open, and 64 stands for a missing program. After any other status, such as that of the time limit, nothing counts.
# The ten seconds are for a cold disk after a large update. A last line good-login says that --undo-update has a goal.
# shellcheck disable=SC2016  # Expand the arguments in the account's shell.
out="$(set -o pipefail
  setsid -w timeout -k 1 10 setpriv --reuid "$uid" --regid "$gid" --init-groups --reset-env -- \
    env PATH="$PATH" HOME="$home" bash -c 'source "$1/install.sh" || exit 0
      rc=0
      check_login_session_programs "${@:2}" >/dev/null || rc=$?
      [[ $rc -eq 64 ]] || login_program_faults
      if read_state_home && last_good_login >/dev/null; then echo good-login; fi
      [[ $rc -ne 64 ]] || exit 64' bash "$SCRIPT_DIR" "${gone[@]}" </dev/null 2>/dev/null | head -c 16384)"
case $? in
  0)
    # The account can write anything here, so only fields of ordinary characters reach the terminal.
    LC_ALL=C
    field='[A-Za-z0-9/._+:@~$-]+'
    fault="^$field"$'\t(library|version|symbol)(\t'"$field"'){3}$'
    mapfile -t -n 8 lines <<<"$out"
    faults=()
    for line in "${lines[@]}"; do
      # program_fault_texts knows the home by its real path.
      [[ ! "$line" =~ $fault ]] || faults+=("${line//"${home%/}/"/"${pam_probe_home%/}/"}")
    done
    [[ ${#faults[@]} -eq 0 ]] || mapfile -t -O "${#problems[@]}" problems < <(printf '%s\n' "${faults[@]}" | program_fault_texts)
    ;;
  64)
    LC_ALL=C printf -v detail 'The desktop of %q has lost a program that it starts. As that account, lightxdm-install --doctor names it.' "$name"
    problems+=("$detail")
    ;;
esac
if (( ${#problems[@]} )); then
  printf '%s\n' 'lightXDM: the next login on TTY1 would fail. Repair this before you log out or restart:'
  printf '  %s\n' "${problems[@]}"
  if [[ "${out##*$'\n'}" == good-login ]]; then
    LC_ALL=C printf 'To take the packages back to the last good login of %q, run as that account: lightxdm-install --undo-update\n' "$name"
  fi
fi
exit 0
