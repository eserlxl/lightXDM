#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# tests/gpg-isolation-check.sh: run the suite with the host gpg-agent out of reach and fail if a case tried to change it
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bash tests/gpg-isolation-check.sh [command [args...]]

Runs the command (default: bash tests/run.sh) from the repository root in bwrap, with a tmpfs over
the host's gpg-agent socket directory and logging stand-ins over the host gpgconf and
gpg-connect-agent. Read-only gpgconf calls (--list-*, --version) reach the host binary; every other
call does nothing and is counted, with the last output line printed before it to name the case.
Rows that need a root-owned / fail inside the sandbox; tests/run.sh outside it is the suite gate.

Exit status: 0 no counted call, 1 counted calls, 2 cannot run (no bwrap or gpgconf, bwrap cannot
start a sandbox here, or the default command ended before its SUMMARY line; red rows alone do not
matter here).
EOF
}

case "${1:-}" in
  -h | --help)
    usage
    exit 0
    ;;
esac

REPO_ROOT="$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v bwrap >/dev/null 2>&1; then
  echo "gpg-isolation-check: bwrap (bubblewrap) is required" >&2
  exit 2
fi
# command -p skips a test PATH whose gpgconf is a stub: the stand-in must cover the host binary.
if ! host_gpgconf="$(command -p -v gpgconf)" || ! host_gpgconf="$(readlink -f -- "$host_gpgconf")"; then
  echo "gpg-isolation-check: gpgconf not found" >&2
  exit 2
fi
host_gca=""
if host_gca="$(command -p -v gpg-connect-agent)"; then
  host_gca="$(readlink -f -- "$host_gca")"
fi
socket_dir="$("$host_gpgconf" --list-dirs socketdir)"
if [[ -z "$socket_dir" || "$socket_dir" != /* ]]; then
  echo "gpg-isolation-check: gpgconf printed no socket directory" >&2
  exit 2
fi

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
calls="$work/calls.log"
out="$work/out.log"
: >"$calls"
# The host gpgconf stays reachable here, outside the hidden socket directory, so a nested run still works.
: >"$work/host-gpgconf"

{
  printf '#!/bin/bash\n'
  printf 'calls=%q out=%q host=%q\n' "$calls" "$out" "$work/host-gpgconf"
  # shellcheck disable=SC2016 # the stand-in expands these when it runs
  printf '%s\n' \
    'case "${1-}" in' \
    '  --list-* | --version) exec "$host" "$@" ;;' \
    'esac' \
    'printf "gpgconf %s | after: %s\n" "$*" "$(tail -n 1 "$out" 2>/dev/null | cut -c1-200)" >>"$calls"' \
    'exit 0'
} >"$work/gpgconf"
{
  printf '#!/bin/bash\n'
  printf 'calls=%q out=%q\n' "$calls" "$out"
  # shellcheck disable=SC2016 # the stand-in expands these when it runs
  printf '%s\n' \
    'printf "gpg-connect-agent %s | after: %s\n" "$*" "$(tail -n 1 "$out" 2>/dev/null | cut -c1-200)" >>"$calls"' \
    'echo OK'
} >"$work/gpg-connect-agent"
chmod +x "$work/gpgconf" "$work/gpg-connect-agent"

sandbox=(--dev-bind / / --tmpfs "$socket_dir"
  --ro-bind "$host_gpgconf" "$work/host-gpgconf"
  --ro-bind "$work/gpgconf" "$host_gpgconf")
[[ -z "$host_gca" ]] || sandbox+=(--ro-bind "$work/gpg-connect-agent" "$host_gca")

suite=0
if (($# == 0)); then
  suite=1
  set -- bash tests/run.sh
fi
cd "$REPO_ROOT"
# Without a sandbox the command never runs, and an empty call log would read as a good verdict.
if ! bwrap "${sandbox[@]}" true </dev/null; then
  echo "gpg-isolation-check: bwrap cannot start a sandbox here" >&2
  exit 2
fi
rc=0
bwrap "${sandbox[@]}" "$@" </dev/null >"$out" 2>&1 || rc=$?

summary="$(grep -aE '^SUMMARY:' "$out" | tail -n 1 || true)"
counted="$(grep -c '' "$calls" || true)"
echo "Command: $* (exit $rc${summary:+; $summary})"
if [[ $suite -eq 1 && -z "$summary" ]]; then
  echo "gpg-isolation-check: the suite ended before its summary, so there is no verdict; its last lines:" >&2
  tail -n 20 "$out" | sed 's/^/  /' >&2
  exit 2
fi
if [[ "$counted" -eq 0 ]]; then
  echo "No call reached the host gpgconf or gpg-connect-agent beyond read-only listings."
  exit 0
fi
echo "$counted call(s) would have changed the host gpg-agent:"
sed 's/^/  /' "$calls"
exit 1
