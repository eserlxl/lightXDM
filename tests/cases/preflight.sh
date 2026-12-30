#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# install.sh --preflight checks, core and extended (sourced right before diagnostics.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# --- install.sh --preflight ---
init_preflight_fixture
# The host's /etc/zsh/zshenv must not decide a row.
preflight_env+=(ZSHENV_FILE=/nonexistent)
preflight_ok=1
preflight_report=""
set +e
pf_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_out" != *"Preflight: PASS"* || "$pf_out" != *"User/sudo: ok (testuser, sudo available)"* ||
  "$pf_out" != *"Display managers: lightdm enabled"* || "$pf_out" != *"--shell-snippet zsh >> ~/.zprofile"* ||
  "$pf_out" != *"Detected desktop(s): xfce"* || "$pf_out" != *"--dry-run --de xfce"* ||
  -s "$preflight_log" || -n "$(ls -A "$preflight_home")" ]]; then
  preflight_ok=0
  preflight_report+=" [ready zsh/xfce rc=$pf_rc out=$pf_out]"
fi

set +e
pf_unknown="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_unknown" != *"Preflight: PASS"* || "$pf_unknown" != *"Login shell: ok (/bin/bash"* ||
  "$pf_unknown" != *"Detected desktop(s): none installed"* || "$pf_unknown" != *"--list-sessions"* ]]; then
  preflight_ok=0
  preflight_report+=" [bash/unknown rc=$pf_rc out=$pf_unknown]"
fi

# A readable PAM login with no independent auth, or an absent login file, blocks the default install.
for pf_pam_case in missing no-auth; do
  pf_pam_file="$preflight_dir/login-$pf_pam_case"
  pf_pam_detail="$pf_pam_file is missing"
  if [[ "$pf_pam_case" == no-auth ]]; then
    printf 'session include system-local-login\n' >"$pf_pam_file"
    pf_pam_detail="$pf_pam_file is missing an active authentication rule"
  fi
  pf_rc=0
  pf_pam_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    "${preflight_env[@]}" LOGIN_FILE="$pf_pam_file" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_rc=$?
  if [[ $pf_rc -eq 1 && "$pf_pam_out" == *"PAM login: FAIL ($pf_pam_detail (installation would stop))"* &&
    "$pf_pam_out" == *"Preflight: FAIL (1 blocker(s)"* && "$pf_pam_out" != *"Next step:"* && ! -s "$preflight_log" ]]; then
    pass "preflight blocks the default install for PAM login ($pf_pam_case)"
  else
    fail "preflight PAM login ($pf_pam_case, rc=$pf_rc, out=$pf_pam_out)"
  fi
done

for pf_shell in zsh fish; do
  pf_rc=0
  pf_unknown="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL="/usr/bin/$pf_shell" PREFLIGHT_PKG="" "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_rc=$?
  if [[ $pf_rc -eq 0 && "$pf_unknown" == *"Detected desktop(s): none installed"* &&
    "$pf_unknown" == *"Next step: $CMD_INSTALL --list-sessions   (or $CMD_INSTALL --de <id> --setup-shell $pf_shell)"* ]]; then
    pass "preflight pairs --setup-shell $pf_shell with a desktop when none is installed"
  else
    fail "preflight with $pf_shell and no desktop (rc=$pf_rc, output=$pf_unknown)"
  fi
done

# Outside wheel, sudoers may still grant sudo; the installer lets sudo -v decide, so preflight stays ok.
set +e
pf_nowheel="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GROUPS="testuser users" "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_nowheel" != *"User/sudo: ok (testuser, sudo available; not in wheel; sudo must be granted another way)"* ||
  "$pf_nowheel" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [not in wheel rc=$pf_rc out=$pf_nowheel]"
fi

set +e
pf_masked="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GETTY=masked PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_masked" != *"getty@tty1.service: FAIL (masked"* ||
  "$pf_masked" != *"Detected desktop(s): xfce"* || "$pf_masked" == *"Next step:"* ||
  "$pf_masked" != *"Preflight: FAIL (1 blocker(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [masked getty rc=$pf_rc out=$pf_masked]"
fi

set +e
pf_disabled="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GETTY=disabled PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_disabled" != *"getty@tty1.service: FAIL (disabled — enable with: sudo systemctl enable getty@tty1.service)"* ||
  "$pf_disabled" != *"Detected desktop(s): xfce"* || "$pf_disabled" == *"Next step:"* ||
  "$pf_disabled" != *"Preflight: FAIL (1 blocker(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [disabled getty rc=$pf_rc out=$pf_disabled]"
fi

# A non-empty regular display-manager.service is a unit of its own that graphical.target starts next to TTY1: a
# blocker naming it and the move-aside remedy, with no display manager id added; an empty one is systemd's mask.
printf '[Service]\nExecStart=/usr/bin/true\n' >"$preflight_dm_dir/display-manager.service"
printf -v pf_dm_remedy 'sudo mv -T --backup=numbered -- %q %q && sudo systemctl daemon-reload' \
  "$preflight_dm_dir/display-manager.service" "$preflight_dm_dir/display-manager.service.lightxdm-moved"
set +e
pf_dm_unit="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
pf_dm_unit_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_dm_unit.err")"
pf_js_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_dm_unit" != *"Display managers: FAIL ($preflight_dm_dir/display-manager.service "*" — move it aside with: $pf_dm_remedy)"* ||
  "$pf_dm_unit" == *"Next step:"* || "$pf_dm_unit" != *"Preflight: FAIL (1 blocker(s)"* || $pf_js_rc -ne 1 ||
  -s "$preflight_dir/js_dm_unit.err" ]] ||
  ! JSON_OUT="$pf_dm_unit_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["blockers"] == 1 and d["enabled_display_managers"] == [], d
assert {c["name"]: c for c in d["checks"]}["Display managers"]["status"] == "fail", d
PY
then
  preflight_ok=0
  preflight_report+=" [display-manager.service unit rc=$pf_rc/$pf_js_rc out=$pf_dm_unit json=$pf_dm_unit_js err=$(<"$preflight_dir/js_dm_unit.err")]"
fi
: >"$preflight_dm_dir/display-manager.service"
set +e
pf_dm_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_dm_empty" != *"Display managers: ok (none enabled)"* || "$pf_dm_empty" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [empty display-manager.service rc=$pf_rc out=$pf_dm_empty]"
fi
# The usual alias, a symlink to a non-empty unit in the unit path, stays a display manager the install disables: no
# blocker.
printf '[Service]\nExecStart=/usr/bin/true\n[Install]\nAlias=display-manager.service\n' >"$preflight_dir/sddm.service"
ln -sf "$preflight_dir/sddm.service" "$preflight_dm_dir/display-manager.service"
set +e
pf_dm_alias="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=sddm.service "${preflight_env[@]}" SYSTEMD_UNIT_DIRS="$preflight_dir" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 0 || "$pf_dm_alias" != *"Display managers: sddm enabled (install will disable cleanly; uninstall restores)"* ||
  "$pf_dm_alias" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [display-manager.service alias rc=$pf_rc out=$pf_dm_alias]"
fi
rm -f -- "$preflight_dm_dir/display-manager.service" "$preflight_dir/sddm.service"
# A link to a non-empty unit that is not enabled (systemctl is-enabled reports it indirect) is a blocker naming the
# link's target, with the move-aside remedy, when systemd starts that unit. systemd reads the link by its own target,
# with the directories on its way resolved and its last component kept (the harness resolves TMP_DIR, as the unit path
# is compared unresolved): out of the unit path ($preflight_dm_dir and units here), also
# through a directory link out of it (custom), the link is a linked unit file, started whatever the target is named and
# however a unit of that name is masked (sddm.service masked for this boot only); in it, also through a directory link
# into it (lib-link), an alias resolved by name (also through cage.service's own link out of the path, and when the link
# dangles by path), unless that name is masked or a template. A runtime mask is gone at the next boot: a unit whose
# file declares Alias=display-manager.service (units/sddm.service) is a blocker with the unmask --runtime remedy, which
# makes it an enabled unit the install disables and uninstall restores, any other one (units/kiosk.service) with the
# move. The enabled alias above is today's disable path, and so is a link through another alias (alias.service) to an
# enabled unit, by the name detect_enabled_dms lists.
mkdir -p "$preflight_dir/units" "$preflight_dir/opt-units"
for pf_dm_file in kiosk.service kiosk.unit ly@.service cage.conf units/kiosk.service units/ly@.service units/real.service \
  opt-units/cage-kiosk.service; do
  printf '[Service]\nExecStart=/usr/bin/cage -- foot\n' >"$preflight_dir/$pf_dm_file"
done
for pf_dm_file in sddm.service units/sddm.service; do
  printf '[Service]\nExecStart=/usr/bin/sddm\n[Install]\nAlias=display-manager.service\n' >"$preflight_dir/$pf_dm_file"
done
ln -s -- "$preflight_dir/cage.conf" "$preflight_dm_dir/cage.service"
ln -s -- "$preflight_dir/units/real.service" "$preflight_dm_dir/alias.service"
ln -s -- "$preflight_dir/opt-units" "$preflight_dm_dir/custom"
ln -s -- units "$preflight_dir/lib-link"
for pf_dm_row in ../kiosk.unit:indirect:fail "$preflight_dir/ly@.service:indirect:fail" \
  "$preflight_dir/kiosk.service:masked:fail" cage.service:indirect:fail kiosk.service:indirect:fail \
  "$preflight_dir/units/kiosk.service:masked-runtime:fail" "$preflight_dir/units/kiosk.service:masked:ok" \
  "$preflight_dir/units/ly@.service:indirect:ok" alias.service:enabled:enabled:real.service \
  custom/cage-kiosk.service:indirect:fail "$preflight_dir/lib-link/kiosk.service:masked:ok" \
  "$preflight_dir/units/sddm.service:masked-runtime:unmask" "$preflight_dir/sddm.service:masked-runtime:fail"; do
  IFS=: read -r pf_dm_target pf_dm_state pf_dm_want pf_dm_unit <<<"$pf_dm_row"
  ln -sfn -- "$pf_dm_target" "$preflight_dm_dir/display-manager.service"
  set +e
  pf_dm_link="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="${pf_dm_unit:-${pf_dm_target##*/}}" PREFLIGHT_DM_STATE="$pf_dm_state" \
    "${preflight_env[@]}" SYSTEMD_UNIT_DIRS="$preflight_dm_dir:$preflight_dir/units" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_rc=$?
  set -e
  # Named as the code resolves it: the parent with readlink -m, the last component kept.
  pf_dm_named="$pf_dm_target"
  [[ "$pf_dm_named" == /* ]] || pf_dm_named="$preflight_dm_dir/$pf_dm_named"
  pf_dm_named="$(readlink -m -- "${pf_dm_named%/*}")/${pf_dm_named##*/}"
  pf_dm_rc=0 pf_dm_check="Display managers: ok (none enabled)" pf_dm_verdict="Preflight: PASS"
  if [[ "$pf_dm_want" == fail ]]; then
    pf_dm_rc=1 pf_dm_verdict="Preflight: FAIL (1 blocker(s)"
    pf_dm_check="Display managers: FAIL ($preflight_dm_dir/display-manager.service links to $pf_dm_named, which is not enabled as a display manager but which graphical.target still starts at boot next to TTY1 — move it aside with: $pf_dm_remedy)"
  elif [[ "$pf_dm_want" == unmask ]]; then
    pf_dm_rc=1 pf_dm_verdict="Preflight: FAIL (1 blocker(s)"
    pf_dm_check="Display managers: FAIL ($preflight_dm_dir/display-manager.service links to ${pf_dm_named##*/}, which is masked for this boot only and starts again at the next boot — unmask it with: sudo systemctl unmask --runtime ${pf_dm_named##*/} (or reboot without systemd.mask=${pf_dm_named##*/}))"
  elif [[ "$pf_dm_want" == enabled ]]; then
    pf_dm_check="Display managers: ${pf_dm_unit%.service} enabled (install will disable cleanly; uninstall restores)"
  fi
  if [[ $pf_rc -ne $pf_dm_rc || "$pf_dm_link" != *"$pf_dm_check"* || "$pf_dm_link" != *"$pf_dm_verdict"* ]]; then
    preflight_ok=0
    preflight_report+=" [display-manager.service link $pf_dm_row rc=$pf_rc out=$pf_dm_link]"
  fi
done
# A link that disabling sddm.service would delete for good, one uninstall.sh could not link back, is a blocker with the
# move while that unit is enabled: next to the stock units/sddm.service, (a) a link out of the unit path to the copy
# sddm.service. A linked unit file systemctl link can put back is the install's to disable and link back, so a link to
# it stays a display manager the install disables: (b) one to sddm.service in the unit path, a linked unit file whose
# target is that copy, and (c) one straight to that target; (d), (b) masked for this boot only, is a blocker with the
# unmask, which makes it (b). So does a link out of the unit path to the stock file itself, judged by the unit it
# resolves to: (same) opt-units/sddm.service links back to it, (relay) so does relay/display.service, named otherwise.
ln -s -- "$preflight_dir/units/sddm.service" "$preflight_dir/opt-units/sddm.service"
mkdir -p "$preflight_dir/relay"
ln -s -- "$preflight_dir/units/sddm.service" "$preflight_dir/relay/display.service"
for pf_dm_row in a:enabled b:enabled c:enabled d:masked-runtime same:enabled relay:enabled; do
  IFS=: read -r pf_dm_layout pf_dm_state <<<"$pf_dm_row"
  rm -f -- "$preflight_dm_dir/sddm.service"
  [[ "$pf_dm_layout" != [bcd] ]] || ln -s -- "$preflight_dir/sddm.service" "$preflight_dm_dir/sddm.service"
  case "$pf_dm_layout" in
    [ac]) pf_dm_target="$preflight_dir/sddm.service" ;;
    [bd]) pf_dm_target="$preflight_dm_dir/sddm.service" ;;
    same) pf_dm_target="$preflight_dir/opt-units/sddm.service" ;;
    relay) pf_dm_target="$preflight_dir/relay/display.service" ;;
  esac
  ln -sfn -- "$pf_dm_target" "$preflight_dm_dir/display-manager.service"
  set +e
  pf_dm_link="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=sddm.service PREFLIGHT_DM_STATE="$pf_dm_state" \
    "${preflight_env[@]}" SYSTEMD_UNIT_DIRS="$preflight_dm_dir:$preflight_dir/units" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_rc=$?
  set -e
  pf_dm_rc=0 pf_dm_verdict="Preflight: PASS"
  pf_dm_check="Display managers: sddm enabled (install will disable cleanly; uninstall restores)"
  if [[ "$pf_dm_layout" == a ]]; then
    pf_dm_rc=1 pf_dm_verdict="Preflight: FAIL (1 blocker(s)"
    pf_dm_check="Display managers: FAIL ($preflight_dm_dir/display-manager.service links to $preflight_dir/sddm.service, a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1 — move it aside with: $pf_dm_remedy)"
  elif [[ "$pf_dm_layout" == d ]]; then
    pf_dm_rc=1 pf_dm_verdict="Preflight: FAIL (1 blocker(s)"
    pf_dm_check="Display managers: FAIL ($preflight_dm_dir/display-manager.service links to sddm.service, which is masked for this boot only and starts again at the next boot — unmask it with: sudo systemctl unmask --runtime sddm.service (or reboot without systemd.mask=sddm.service))"
  fi
  if [[ $pf_rc -ne $pf_dm_rc || "$pf_dm_link" != *"$pf_dm_check"* || "$pf_dm_link" != *"$pf_dm_verdict"* ]]; then
    preflight_ok=0
    preflight_report+=" [display-manager.service link $pf_dm_row rc=$pf_rc out=$pf_dm_link]"
  fi
done
# With no display-manager.service, an enabled sddm.service whose linked unit file systemctl link cannot put back (its
# target, chain/sddm.service, is itself a link) blocks the handover before the disable.
rm -f -- "$preflight_dm_dir/display-manager.service"
mkdir -p "$preflight_dir/chain"
ln -s -- "$preflight_dir/sddm.service" "$preflight_dir/chain/sddm.service"
ln -s -- "$preflight_dir/chain/sddm.service" "$preflight_dm_dir/sddm.service"
set +e
pf_dm_link="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=sddm.service "${preflight_env[@]}" \
  SYSTEMD_UNIT_DIRS="$preflight_dm_dir:$preflight_dir/units" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_dm_link" != *"Preflight: FAIL (1 blocker(s)"* ||
  "$pf_dm_link" != *"Display managers: FAIL (disabling sddm.service deletes $preflight_dm_dir/sddm.service -> $preflight_dir/chain/sddm.service for good, which systemctl link cannot restore)"* ]]; then
  preflight_ok=0
  preflight_report+=" [chained linked unit file rc=$pf_rc out=$pf_dm_link]"
fi
# An enabled linked unit file named display-manager.service itself (systemctl enable /path/display-manager.service) is
# a blocker with the move: graphical.target starts it by that name, so linked back after the disable it would start
# again.
mkdir -p "$preflight_dir/kiosk"
printf '[Service]\nExecStart=/usr/bin/kiosk\n[Install]\nWantedBy=graphical.target\n' >"$preflight_dir/kiosk/display-manager.service"
ln -s -- "$preflight_dir/kiosk/display-manager.service" "$preflight_dm_dir/display-manager.service"
set +e
pf_dm_link="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=display-manager.service "${preflight_env[@]}" \
  SYSTEMD_UNIT_DIRS="$preflight_dm_dir:$preflight_dir/units" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_dm_link" != *"Preflight: FAIL (1 blocker(s)"* ||
  "$pf_dm_link" != *"Display managers: FAIL ($preflight_dm_dir/display-manager.service links to $preflight_dir/kiosk/display-manager.service, a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1 — move it aside with: $pf_dm_remedy)"* ]]; then
  preflight_ok=0
  preflight_report+=" [linked unit file named display-manager.service rc=$pf_rc out=$pf_dm_link]"
fi
rm -rf -- "$preflight_dm_dir/display-manager.service" "$preflight_dm_dir/cage.service" "$preflight_dm_dir/alias.service" \
  "$preflight_dir/units" "$preflight_dir/kiosk.service" "$preflight_dir/kiosk.unit" "$preflight_dir/ly@.service" \
  "$preflight_dir/cage.conf" "$preflight_dm_dir/custom" "$preflight_dir/opt-units" "$preflight_dir/lib-link" "$preflight_dir/sddm.service" \
  "$preflight_dir/relay" "$preflight_dir/chain" "$preflight_dm_dir/sddm.service" "$preflight_dir/kiosk"

preflight_no_sudo="$preflight_dir/no_sudo_bin"
mkdir -p "$preflight_no_sudo"
for b in awk bash cat cut dirname grep readlink stat date find uname id getent pacman systemctl locale; do
  ln -sf "$preflight_bin/$b" "$preflight_no_sudo/$b"
done
set +e
pf_nosudo="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_no_sudo" \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_nosudo" != *"User/sudo: FAIL (sudo not found"* ||
  "$pf_nosudo" == *"Next step:"* || "$pf_nosudo" != *"Preflight: FAIL (1 blocker(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [no sudo rc=$pf_rc out=$pf_nosudo]"
fi

preflight_no_pacman="$preflight_dir/no_pacman_bin"
mkdir -p "$preflight_no_pacman"
for b in awk bash cat cut dirname grep readlink stat date find uname id getent sudo systemctl locale; do
  ln -sf "$preflight_bin/$b" "$preflight_no_pacman/$b"
done
set +e
pf_nopac="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_no_pacman" \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_rc=$?
set -e
if [[ $pf_rc -ne 1 || "$pf_nopac" != *"System tools: FAIL (missing: pacman)"* ||
  "$pf_nopac" != *"Detected desktop(s): skipped (pacman unavailable)"* ||
  "$pf_nopac" == *"Pacman lock"* || "$pf_nopac" == *"Pacman sync database"* ||
  "$pf_nopac" != *"Preflight: FAIL (1 blocker(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [no pacman rc=$pf_rc out=$pf_nopac]"
fi

for bad_pf in "--preflight --dry-run" "--status --preflight" "--list-sessions --preflight"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  if env -i HOME="$preflight_home" PATH="$preflight_bin" "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" $bad_pf >/dev/null 2>&1; then
    preflight_ok=0
    preflight_report+=" [combined $bad_pf unexpectedly passed]"
  fi
done

if [[ $can_unshare -eq 1 ]]; then
  set +e
  pf_root="$(unshare -r env -i HOME="$preflight_home" PATH="$preflight_bin" \
    "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_rc=$?
  set -e
  if [[ $pf_rc -ne 1 || "$pf_root" != *"User/sudo: FAIL (running as root"* || "$pf_root" != *"Preflight: FAIL"* ]]; then
    preflight_ok=0
    preflight_report+=" [root rc=$pf_rc out=$pf_root]"
  fi
fi

preflight_hook_home="$preflight_dir/hook_home"
mkdir -p "$preflight_hook_home/.config/fish"
cat >"$preflight_hook_home/.zprofile" <<'EOF'
[[ -z ${DISPLAY:-} && ${XDG_VTNR:-} -eq 1 ]] && exec startx
EOF
cat >"$preflight_hook_home/.config/fish/config.fish" <<'EOF'
if status is-login; and test -z "$WAYLAND_DISPLAY"; exec ~/.wayland-session; end
EOF

set +e
pf_zsh_hook="$(env -i HOME="$preflight_hook_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_zsh_hook_rc=$?
pf_fish_hook="$(env -i HOME="$preflight_hook_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/fish PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_fish_hook_rc=$?
pf_fish_nohook="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/fish PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_fish_nohook_rc=$?
set -e
if [[ $pf_zsh_hook_rc -ne 0 || "$pf_zsh_hook" != *"Login shell: ok (/usr/bin/zsh — TTY1 hook present in ~/.zprofile)"* ||
  "$pf_zsh_hook" == *"Login shell: WARN"* || "$pf_zsh_hook" != *"Preflight: PASS"* ||
  $pf_fish_hook_rc -ne 0 || "$pf_fish_hook" != *"Login shell: ok (/usr/bin/fish — TTY1 hook present in ~/.config/fish/config.fish)"* ||
  "$pf_fish_hook" == *"Login shell: WARN"* || "$pf_fish_hook" != *"Preflight: PASS"* ||
  $pf_fish_nohook_rc -ne 0 || "$pf_fish_nohook" != *"Login shell: WARN (/usr/bin/fish"* ||
  "$pf_fish_nohook" != *"--shell-snippet fish >> ~/.config/fish/config.fish"* ]]; then
  preflight_ok=0
  preflight_report+=" [hook zsh/fish rc=$pf_zsh_hook_rc/$pf_fish_hook_rc/$pf_fish_nohook_rc out=$pf_zsh_hook | $pf_fish_hook | $pf_fish_nohook]"
fi

# A zshenv file that sets ZDOTDIR sends zsh to another .zprofile than the one with the hook, unless this shell has it too.
pf_zshenv_home="$TMP_DIR/preflight_zshenv_home"
cp -a -- "$preflight_hook_home" "$pf_zshenv_home"
printf 'ZDOTDIR=~/.config/zsh\n' >"$pf_zshenv_home/.zshenv"
pf_zshenv_rc=0
pf_zshenv="$(env -i HOME="$pf_zshenv_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_zshenv_rc=$?
pf_zshenv_seen="$(env -i HOME="$pf_zshenv_home" ZDOTDIR="$pf_zshenv_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_zshenv_rc=$?
if [[ $pf_zshenv_rc -ne 0 ||
  "$pf_zshenv" != *"Login shell: WARN (/usr/bin/zsh — $pf_zshenv_home/.zshenv sets ZDOTDIR, so zsh reads another .zprofile than ~/.zprofile — export ZDOTDIR in that file, log in again, then run: $CMD_INSTALL --setup-shell zsh)"* ||
  "$pf_zshenv_seen" != *"Login shell: ok (/usr/bin/zsh — TTY1 hook present in ~/.zprofile)"* ]]; then
  preflight_ok=0
  preflight_report+=" [zshenv ZDOTDIR rc=$pf_zshenv_rc out=$pf_zshenv | $pf_zshenv_seen]"
fi

# A start block of the user's own is not cleared by a second one: the advice names the file and what to remove first.
pf_ambiguous_home="$TMP_DIR/preflight_ambiguous_home"
mkdir -p "$pf_ambiguous_home"
printf 'eval "exec startx"\n' >"$pf_ambiguous_home/.zprofile"
pf_ambiguous_rc=0
pf_ambiguous="$(env -i HOME="$pf_ambiguous_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_ambiguous_rc=$?
if [[ $pf_ambiguous_rc -ne 0 || "$pf_ambiguous" == *"--shell-snippet"* ||
  "$pf_ambiguous" != *"Login shell: WARN (/usr/bin/zsh — ambiguous TTY1 trigger in ~/.zprofile — remove your own TTY1 start block there, or move your own code that names startx (such as a function) to another file, then run: $CMD_INSTALL --setup-shell zsh)"* ]]; then
  preflight_ok=0
  preflight_report+=" [ambiguous zsh rc=$pf_ambiguous_rc out=$pf_ambiguous]"
fi

# --preflight --json and --json --preflight emit valid structured JSON and matching exit codes
for pf_js_args in "--preflight --json" "--json --preflight"; do
  read -r -a pf_js_argv <<<"$pf_js_args"
  set +e
  pf_js_warn="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
    "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" "${pf_js_argv[@]}" 2>"$preflight_dir/js.err")"
  pf_js_rc=$?
  set -e
  if [[ $pf_js_rc -ne 0 || -s "$preflight_dir/js.err" ]] ||
    ! JSON_OUT="$pf_js_warn" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
assert d["detected_desktops"] == ["xfce"]
assert d["enabled_display_managers"] == ["lightdm"]
assert "--dry-run --de xfce" in (d["next_step"] or "")
assert d["summary"].startswith("Preflight: PASS")
checks = {c["name"]: c for c in d["checks"]}
assert checks["User/sudo"]["status"] == "ok"
assert checks["Display managers"]["status"] == "info"
assert checks["Login shell"]["status"] == "warn"
PY
  then
    preflight_ok=0
    preflight_report+=" [json '$pf_js_args' warn rc=$pf_js_rc err=$(<"$preflight_dir/js.err") out=$pf_js_warn]"
  fi
done

set +e
pf_js_pass="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_pass.err")"
pf_js_pass_rc=$?
pf_js_fail="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_no_pacman" \
  PREFLIGHT_GETTY=masked "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_fail.err")"
pf_js_fail_rc=$?
pf_js_masked="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GETTY=masked PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_masked.err")"
pf_js_masked_rc=$?
pf_js_disabled="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_GETTY=disabled PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_disabled.err")"
pf_js_disabled_rc=$?
set -e
if [[ $pf_js_pass_rc -ne 0 || -s "$preflight_dir/js_pass.err" ]] ||
  ! JSON_OUT="$pf_js_pass" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["blockers"] == 0 and d["warnings"] == 0
assert d["enabled_display_managers"] == []
PY
then
  preflight_ok=0
  preflight_report+=" [json pass rc=$pf_js_pass_rc err=$(<"$preflight_dir/js_pass.err") out=$pf_js_pass]"
fi
if [[ $pf_js_fail_rc -ne 1 || -s "$preflight_dir/js_fail.err" ]] ||
  ! JSON_OUT="$pf_js_fail" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["status"] == "fail" and d["blockers"] == 2
assert d["detected_desktops"] == [] and d["next_step"] is None
checks = {c["name"]: c for c in d["checks"]}
assert checks["getty@tty1.service"]["status"] == "fail"
assert checks["Detected desktop(s)"]["status"] == "skipped"
PY
then
  preflight_ok=0
  preflight_report+=" [json fail rc=$pf_js_fail_rc err=$(<"$preflight_dir/js_fail.err") out=$pf_js_fail]"
fi
if [[ $pf_js_masked_rc -ne 1 || -s "$preflight_dir/js_masked.err" ]] ||
  ! JSON_OUT="$pf_js_masked" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["status"] == "fail" and d["blockers"] == 1
assert d["detected_desktops"] == ["xfce"] and d["next_step"] is None
checks = {c["name"]: c for c in d["checks"]}
assert checks["getty@tty1.service"]["status"] == "fail"
assert checks["Detected desktop(s)"]["status"] == "info"
PY
then
  preflight_ok=0
  preflight_report+=" [json masked rc=$pf_js_masked_rc err=$(<"$preflight_dir/js_masked.err") out=$pf_js_masked]"
fi
if [[ $pf_js_disabled_rc -ne 1 || -s "$preflight_dir/js_disabled.err" ]] ||
  ! JSON_OUT="$pf_js_disabled" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["status"] == "fail" and d["blockers"] == 1
assert d["detected_desktops"] == ["xfce"] and d["next_step"] is None
checks = {c["name"]: c for c in d["checks"]}
assert checks["getty@tty1.service"]["status"] == "fail"
assert "sudo systemctl enable getty@tty1.service" in checks["getty@tty1.service"]["detail"]
assert checks["Detected desktop(s)"]["status"] == "info"
PY
then
  preflight_ok=0
  preflight_report+=" [json disabled rc=$pf_js_disabled_rc err=$(<"$preflight_dir/js_disabled.err") out=$pf_js_disabled]"
fi

for bad_pf_js in "--preflight --json --dry-run" "--preflight --doctor --json" "--status --preflight --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  if env -i HOME="$preflight_home" PATH="$preflight_bin" "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" $bad_pf_js >/dev/null 2>&1; then
    preflight_ok=0
    preflight_report+=" [combined $bad_pf_js unexpectedly passed]"
  fi
done
if [[ -s "$preflight_log" || -n "$(ls -A "$preflight_home")" ]]; then
  preflight_ok=0
  preflight_report+=" [preflight json modified state]"
fi

# Outdated, malformed, and symlinked non-bash hooks must warn/block in --preflight instead of passing ok
preflight_adv_home="$preflight_dir/adv_hook_home"
mkdir -p "$preflight_adv_home"
cat >"$preflight_adv_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
set +e
pf_zsh_stale="$(env -i HOME="$preflight_adv_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_stale.err")"
pf_zsh_stale_rc=$?
set -e
if [[ $pf_zsh_stale_rc -ne 0 || -s "$preflight_dir/js_stale.err" ]] ||
  ! JSON_OUT="$pf_zsh_stale" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert d["warnings"] == 1, d
assert checks["Login shell"]["status"] == "warn", checks
assert "outdated" in checks["Login shell"]["detail"], checks
assert "--setup-shell zsh" in (d["next_step"] or ""), d
PY
then
  preflight_ok=0
  preflight_report+=" [zsh stale hook rc=$pf_zsh_stale_rc err=$(<"$preflight_dir/js_stale.err") out=$pf_zsh_stale]"
fi

cat >"$preflight_adv_home/.zprofile" <<'EOF'
# >>> lightXDM TTY1 auto-start >>>
exec startx
EOF
set +e
pf_zsh_malformed="$(env -i HOME="$preflight_adv_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_zsh_malformed_rc=$?
set -e
rm -f "$preflight_adv_home/.zprofile"
# A link to a file that starts nothing: a start block behind a link would count as the user's own.
printf 'echo hello\n' >"$preflight_dir/sym_zprofile_target"
ln -s "$preflight_dir/sym_zprofile_target" "$preflight_adv_home/.zprofile"
set +e
pf_zsh_sym="$(env -i HOME="$preflight_adv_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_zsh_sym_rc=$?
set -e
if [[ $pf_zsh_malformed_rc -ne 0 || "$pf_zsh_malformed" != *"Login shell: WARN"* ||
  "$pf_zsh_malformed" != *"cannot be auto-configured (malformed)"* ||
  $pf_zsh_sym_rc -ne 0 || "$pf_zsh_sym" != *"Login shell: WARN"* ||
  "$pf_zsh_sym" != *"cannot be auto-configured (symlink)"* ]]; then
  preflight_ok=0
  preflight_report+=" [zsh malformed/symlink rc=$pf_zsh_malformed_rc/$pf_zsh_sym_rc out=$pf_zsh_malformed | $pf_zsh_sym]"
fi

preflight_homed_bin="$preflight_dir/homed_bin"
mkdir -p "$preflight_homed_bin"
for b in awk bash cat cut dirname grep readlink stat date find uname id getent sudo pacman systemctl; do
  ln -sf "$preflight_bin/$b" "$preflight_homed_bin/$b"
done
cat >"$preflight_homed_bin/homectl" <<'EOF'
#!/bin/sh
if [ "${PREFLIGHT_HOMECTL_FAIL:-0}" = "1" ]; then
  exit 1
fi
if [ "$1" = "inspect" ]; then
  echo "User testuser (1000)"
  exit 0
fi
exit 1
EOF
chmod +x "$preflight_homed_bin/homectl"

set +e
pf_homed="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_homed_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_homed_rc=$?
set -e
if [[ $pf_homed_rc -ne 0 || "$pf_homed" != *"systemd-homed: WARN"* ||
  "$pf_homed" != *"managed by systemd-homed"* || "$pf_homed" != *"may not unlock with passwordless autologin"* ||
  "$pf_homed" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [homed preflight rc=$pf_homed_rc out=$pf_homed]"
fi

set +e
pf_unhomed="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_homed_bin" \
  PREFLIGHT_HOMECTL_FAIL=1 PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_unhomed_rc=$?
set -e
if [[ $pf_unhomed_rc -ne 0 || "$pf_unhomed" == *"systemd-homed"* ||
  "$pf_unhomed" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [unhomed homectl fail preflight rc=$pf_unhomed_rc out=$pf_unhomed]"
fi

set +e
pf_homed_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_homed_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_homed.err")"
pf_homed_js_rc=$?
set -e
if [[ $pf_homed_js_rc -ne 0 || -s "$preflight_dir/js_homed.err" ]] ||
  ! JSON_OUT="$pf_homed_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["systemd-homed"]["status"] == "warn"
assert "managed by systemd-homed" in checks["systemd-homed"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [homed preflight json rc=$pf_homed_js_rc err=$(<"$preflight_dir/js_homed.err") out=$pf_homed_js]"
fi

preflight_km_dir="$preflight_dir/keymaps"
mkdir -p "$preflight_km_dir"

cat >"$preflight_km_dir/vconsole_tr.conf" <<'EOF'
KEYMAP="tr"
FONT=lat9w-16
EOF

cat >"$preflight_km_dir/vconsole_de.conf" <<'EOF'
KEYMAP='de'
EOF

cat >"$preflight_km_dir/vconsole_us.conf" <<'EOF'
KEYMAP=us
EOF

cat >"$preflight_km_dir/vconsole_empty.conf" <<'EOF'
# /etc/vconsole.conf on fresh Arch with no KEYMAP
FONT=lat9w-16
EOF

cat >"$preflight_km_dir/x11_tr.conf" <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "tr"
EndSection
EOF

cat >"$preflight_km_dir/x11_us_tr.conf" <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "us,tr"
EndSection
EOF

cat >"$preflight_km_dir/x11_us.conf" <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbLayout" "us"
EndSection
EOF

cat >"$preflight_km_dir/x11_none.conf" <<'EOF'
Section "InputClass"
    Identifier "system-keyboard"
    MatchIsKeyboard "on"
    Option "XkbModel" "pc105"
EndSection
EOF

set +e
pf_km_diff="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_de.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_diff_rc=$?
set -e
if [[ $pf_km_diff_rc -ne 0 || "$pf_km_diff" != *"Console keymap: WARN"* ||
  "$pf_km_diff" != *"console keymap 'de'"* || "$pf_km_diff" != *"desktop layout 'tr'"* ||
  "$pf_km_diff" != *"set the line KEYMAP=tr in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_diff" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [diff keymap preflight rc=$pf_km_diff_rc out=$pf_km_diff]"
fi

set +e
pf_km_absent_v="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_absent_v_rc=$?
set -e
if [[ $pf_km_absent_v_rc -ne 0 || "$pf_km_absent_v" != *"Console keymap: WARN"* ||
  "$pf_km_absent_v" != *"console keymap 'us'"* || "$pf_km_absent_v" != *"desktop layout 'tr'"* ||
  "$pf_km_absent_v" != *"set the line KEYMAP=tr in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_absent_v" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [absent vconsole keymap diff preflight rc=$pf_km_absent_v_rc out=$pf_km_absent_v]"
fi

set +e
pf_km_match="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_tr.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_match_rc=$?
set -e
if [[ $pf_km_match_rc -ne 0 || "$pf_km_match" == *"Console keymap"* ||
  "$pf_km_match" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [matching keymap preflight rc=$pf_km_match_rc out=$pf_km_match]"
fi

# A console keymap that extends the layout name (trq for tr) counts as matching.
printf 'KEYMAP=trq\n' >"$preflight_km_dir/vconsole_trq.conf"
set +e
pf_km_prefix="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_trq.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_prefix_rc=$?
set -e
if [[ $pf_km_prefix_rc -ne 0 || "$pf_km_prefix" == *"Console keymap"* ||
  "$pf_km_prefix" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [prefix keymap preflight rc=$pf_km_prefix_rc out=$pf_km_prefix]"
fi

# A pair systemd's kbd-model-map lists (uk for gb) counts as matching.
printf 'KEYMAP=uk\n' >"$preflight_km_dir/vconsole_uk.conf"
printf 'Section "InputClass"\n  Option "XkbLayout" "gb"\nEndSection\n' >"$preflight_km_dir/x11_gb.conf"
set +e
pf_km_map="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_uk.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_gb.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_map_rc=$?
set -e
if [[ $pf_km_map_rc -ne 0 || "$pf_km_map" == *"Console keymap"* ||
  "$pf_km_map" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [kbd-model-map keymap preflight rc=$pf_km_map_rc out=$pf_km_map]"
fi

set +e
pf_km_comma="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_us.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_us_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_comma_rc=$?
set -e
if [[ $pf_km_comma_rc -ne 0 || "$pf_km_comma" == *"Console keymap"* ||
  "$pf_km_comma" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [comma list matching keymap preflight rc=$pf_km_comma_rc out=$pf_km_comma]"
fi

set +e
pf_km_absent_match="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_us.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_absent_match_rc=$?
set -e
if [[ $pf_km_absent_match_rc -ne 0 || "$pf_km_absent_match" == *"Console keymap"* ||
  "$pf_km_absent_match" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [absent vconsole matching us keymap preflight rc=$pf_km_absent_match_rc out=$pf_km_absent_match]"
fi

set +e
pf_km_nox="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_de.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_none.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_nox_rc=$?
set -e
if [[ $pf_km_nox_rc -ne 0 || "$pf_km_nox" == *"Console keymap"* ||
  "$pf_km_nox" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [no X11 layout silent preflight rc=$pf_km_nox_rc out=$pf_km_nox]"
fi

set +e
pf_km_nonexistent="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/nonexistent_vconsole.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/nonexistent_x11.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_nonexistent_rc=$?
set -e
if [[ $pf_km_nonexistent_rc -ne 0 || "$pf_km_nonexistent" == *"Console keymap"* ||
  "$pf_km_nonexistent" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [nonexistent layout files preflight rc=$pf_km_nonexistent_rc out=$pf_km_nonexistent]"
fi

cat >"$preflight_km_dir/kxkb_de.conf" <<'EOF'
[Layout]
LayoutList=de
Use=true
EOF

cat >"$preflight_km_dir/kxkb_tr.conf" <<'EOF'
[Layout]
LayoutList=tr,us
EOF

cat >"$preflight_km_dir/kxkb_use_false.conf" <<'EOF'
[Layout]
LayoutList=de
Use=false
EOF

set +e
pf_km_kxkb_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  KXKB_CONF="$preflight_km_dir/kxkb_de.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_kxkb_de_rc=$?
set -e
if [[ $pf_km_kxkb_de_rc -ne 0 || "$pf_km_kxkb_de" != *"Console keymap: WARN"* ||
  "$pf_km_kxkb_de" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_kxkb_de" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [kxkbrc LayoutList=de preflight rc=$pf_km_kxkb_de_rc out=$pf_km_kxkb_de]"
fi

set +e
pf_km_kxkb_trq="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_trq.conf" \
  KXKB_CONF="$preflight_km_dir/kxkb_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_kxkb_trq_rc=$?
set -e
if [[ $pf_km_kxkb_trq_rc -ne 0 || "$pf_km_kxkb_trq" == *"Console keymap"* ||
  "$pf_km_kxkb_trq" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [kxkbrc LayoutList=tr KEYMAP=trq preflight rc=$pf_km_kxkb_trq_rc out=$pf_km_kxkb_trq]"
fi

set +e
pf_km_kxkb_off="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  KXKB_CONF="$preflight_km_dir/kxkb_use_false.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_kxkb_off_rc=$?
set -e
if [[ $pf_km_kxkb_off_rc -ne 0 || "$pf_km_kxkb_off" == *"Console keymap"* ||
  "$pf_km_kxkb_off" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [kxkbrc Use=false preflight rc=$pf_km_kxkb_off_rc out=$pf_km_kxkb_off]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_de" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_de_rc=$?
set -e
if [[ $pf_km_gs_de_rc -ne 0 || "$pf_km_gs_de" != *"Console keymap: WARN"* ||
  "$pf_km_gs_de" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_gs_de" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings de preflight rc=$pf_km_gs_de_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_de]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_us" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_us_rc=$?
set -e
if [[ $pf_km_gs_us_rc -ne 0 || "$pf_km_gs_us" == *"Console keymap"* ||
  "$pf_km_gs_us" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings us preflight rc=$pf_km_gs_us_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_us]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_empty" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_empty_rc=$?
set -e
if [[ $pf_km_gs_empty_rc -ne 0 || "$pf_km_gs_empty" == *"Console keymap"* ||
  "$pf_km_gs_empty" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings empty preflight rc=$pf_km_gs_empty_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_empty]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_fr="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_ibus_fr" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_fr_rc=$?
set -e
if [[ $pf_km_gs_fr_rc -ne 0 || "$pf_km_gs_fr" != *"Console keymap: WARN"* ||
  "$pf_km_gs_fr" != *"console keymap 'us' differs from desktop layout 'fr' — fix: set the line KEYMAP=fr in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_gs_fr" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.gnome.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings ibus+fr preflight rc=$pf_km_gs_fr_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_fr]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_cinn_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=cinnamon PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_cinnamon_de" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_cinn_de_rc=$?
set -e
if [[ $pf_km_gs_cinn_de_rc -ne 0 || "$pf_km_gs_cinn_de" != *"Console keymap: WARN"* ||
  "$pf_km_gs_cinn_de" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_gs_cinn_de" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.cinnamon.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings cinnamon de preflight rc=$pf_km_gs_cinn_de_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_cinn_de]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_cinn_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=cinnamon PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_cinnamon_us" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_cinn_us_rc=$?
set -e
if [[ $pf_km_gs_cinn_us_rc -ne 0 || "$pf_km_gs_cinn_us" == *"Console keymap"* ||
  "$pf_km_gs_cinn_us" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.cinnamon.desktop.input-sources sources" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings cinnamon us preflight rc=$pf_km_gs_cinn_us_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_cinn_us]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_mate_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=mate-session-manager PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_de" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_mate_de_rc=$?
set -e
if [[ $pf_km_gs_mate_de_rc -ne 0 || "$pf_km_gs_mate_de" != *"Console keymap: WARN"* ||
  "$pf_km_gs_mate_de" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_gs_mate_de" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.mate.peripherals-keyboard-xkb.kbd layouts" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings mate de preflight rc=$pf_km_gs_mate_de_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_mate_de]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_mate_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=mate-session-manager PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_us" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_mate_us_rc=$?
set -e
if [[ $pf_km_gs_mate_us_rc -ne 0 || "$pf_km_gs_mate_us" == *"Console keymap"* ||
  "$pf_km_gs_mate_us" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.mate.peripherals-keyboard-xkb.kbd layouts" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings mate us preflight rc=$pf_km_gs_mate_us_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_mate_us]"
fi

# MATE stores a variant after a tab, which gsettings prints as the two characters \t.
: >"$gsettings_stub_log"
set +e
pf_km_gs_mate_var="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=mate-session-manager PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_de_variant" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_mate_var_rc=$?
set -e
if [[ $pf_km_gs_mate_var_rc -ne 0 ||
  "$pf_km_gs_mate_var" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings mate variant preflight rc=$pf_km_gs_mate_var_rc out=$pf_km_gs_mate_var]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_mate_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=mate-session-manager PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  GSETTINGS_BIN="$TMP_DIR/gsettings_stub_mate_empty" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_mate_empty_rc=$?
set -e
if [[ $pf_km_gs_mate_empty_rc -ne 0 || "$pf_km_gs_mate_empty" == *"Console keymap"* ||
  "$pf_km_gs_mate_empty" != *"Preflight: PASS"* ||
  "$(cat "$gsettings_stub_log")" != "get org.mate.peripherals-keyboard-xkb.kbd layouts" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings mate empty preflight rc=$pf_km_gs_mate_empty_rc log=$(cat "$gsettings_stub_log") out=$pf_km_gs_mate_empty]"
fi

: >"$gsettings_stub_log"
set +e
pf_km_gs_missing="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_gs_missing_rc=$?
set -e
if [[ $pf_km_gs_missing_rc -ne 0 || "$pf_km_gs_missing" == *"Console keymap"* ||
  "$pf_km_gs_missing" != *"Preflight: PASS"* || -s "$gsettings_stub_log" ]]; then
  preflight_ok=0
  preflight_report+=" [gsettings missing preflight rc=$pf_km_gs_missing_rc out=$pf_km_gs_missing]"
fi

cat >"$TMP_DIR/xfce_keyboard_de.xml" <<'EOF'
<channel name="keyboard-layout" version="1.0">
  <property name="Default" type="empty">
    <property name="XkbDisable" type="bool" value="false"/>
    <property name="XkbLayout" type="string" value="de,us"/>
    <property name="XkbVariant" type="string" value=","/>
  </property>
</channel>
EOF
cat >"$TMP_DIR/xfce_keyboard_us.xml" <<'EOF'
<channel name="keyboard-layout" version="1.0">
  <property name="Default" type="empty">
    <property name="XkbDisable" type="bool" value="false"/>
    <property name="XkbLayout" type="string" value="us"/>
    <property name="XkbVariant" type="string" value=""/>
  </property>
</channel>
EOF
cat >"$TMP_DIR/xfce_keyboard_disabled.xml" <<'EOF'
<channel name="keyboard-layout" version="1.0">
  <property name="Default" type="empty">
    <property name="XkbDisable" type="bool" value="true"/>
    <property name="XkbLayout" type="string" value="de,us"/>
    <property name="XkbVariant" type="string" value=","/>
  </property>
</channel>
EOF

set +e
pf_km_xfce_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_us.conf" \
  XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_de.xml" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_xfce_de_rc=$?
set -e
if [[ $pf_km_xfce_de_rc -ne 0 || "$pf_km_xfce_de" != *"Console keymap: WARN"* ||
  "$pf_km_xfce_de" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_xfce_de" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [xfce de preflight rc=$pf_km_xfce_de_rc out=$pf_km_xfce_de]"
fi

set +e
pf_km_xfce_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_us.xml" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_xfce_us_rc=$?
set -e
if [[ $pf_km_xfce_us_rc -ne 0 || "$pf_km_xfce_us" == *"Console keymap"* ||
  "$pf_km_xfce_us" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [xfce us preflight rc=$pf_km_xfce_us_rc out=$pf_km_xfce_us]"
fi

set +e
pf_km_xfce_off="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XFCE_KEYBOARD_CONF="$TMP_DIR/xfce_keyboard_disabled.xml" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_xfce_off_rc=$?
set -e
if [[ $pf_km_xfce_off_rc -ne 0 || "$pf_km_xfce_off" == *"Console keymap"* ||
  "$pf_km_xfce_off" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [xfce XkbDisable=true preflight rc=$pf_km_xfce_off_rc out=$pf_km_xfce_off]"
fi

set +e
pf_km_xfce_missing="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_xfce_missing_rc=$?
set -e
if [[ $pf_km_xfce_missing_rc -ne 0 || "$pf_km_xfce_missing" == *"Console keymap"* ||
  "$pf_km_xfce_missing" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [xfce missing preflight rc=$pf_km_xfce_missing_rc out=$pf_km_xfce_missing]"
fi

cat >"$TMP_DIR/lxqt_session_de.conf" <<'EOF'
[General]
__userfile__=true
window_manager=openbox

[Keyboard]
beep=false
layout=de,us
model=pc105
variant=
EOF
cat >"$TMP_DIR/lxqt_session_us.conf" <<'EOF'
[General]
__userfile__=true
layout=de

[Keyboard]
layout=us
EOF
cat >"$TMP_DIR/lxqt_session_empty.conf" <<'EOF'
[Keyboard]
layout=
model=pc105
EOF

set +e
pf_km_lxqt_de="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=lxqt-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_de.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_lxqt_de_rc=$?
set -e
if [[ $pf_km_lxqt_de_rc -ne 0 || "$pf_km_lxqt_de" != *"Console keymap: WARN"* ||
  "$pf_km_lxqt_de" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_lxqt_de" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [lxqt de preflight rc=$pf_km_lxqt_de_rc out=$pf_km_lxqt_de]"
fi

set +e
pf_km_lxqt_us="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=lxqt-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_us.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_lxqt_us_rc=$?
set -e
if [[ $pf_km_lxqt_us_rc -ne 0 || "$pf_km_lxqt_us" == *"Console keymap"* ||
  "$pf_km_lxqt_us" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [lxqt us preflight rc=$pf_km_lxqt_us_rc out=$pf_km_lxqt_us]"
fi

set +e
pf_km_lxqt_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=lxqt-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LXQT_KEYBOARD_CONF="$TMP_DIR/lxqt_session_empty.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_lxqt_empty_rc=$?
set -e
if [[ $pf_km_lxqt_empty_rc -ne 0 || "$pf_km_lxqt_empty" == *"Console keymap"* ||
  "$pf_km_lxqt_empty" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [lxqt empty preflight rc=$pf_km_lxqt_empty_rc out=$pf_km_lxqt_empty]"
fi

set +e
pf_km_lxqt_missing="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=lxqt-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_lxqt_missing_rc=$?
set -e
if [[ $pf_km_lxqt_missing_rc -ne 0 || "$pf_km_lxqt_missing" == *"Console keymap"* ||
  "$pf_km_lxqt_missing" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [lxqt missing preflight rc=$pf_km_lxqt_missing_rc out=$pf_km_lxqt_missing]"
fi

pf_sway_home="$TMP_DIR/pf_sway_home"
mkdir -p "$pf_sway_home/.config/sway"
cat >"$pf_sway_home/.config/sway/config" <<'EOF'
# input * xkb_layout fr
input "type:keyboard" xkb_layout de,us # inline comment
EOF

set +e
pf_km_sway_inline="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KXKB_CONF="$preflight_km_dir/kxkb_de.conf" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_inline_rc=$?
set -e
if [[ $pf_km_sway_inline_rc -ne 0 || "$pf_km_sway_inline" != *"Console keymap: WARN"* ||
  "$pf_km_sway_inline" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_sway_inline" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway inline de preflight rc=$pf_km_sway_inline_rc out=$pf_km_sway_inline]"
fi

# Both sessions are available. A saved choice takes precedence, and an unselected session is ambiguous.
mkdir -p "$preflight_km_dir/state/lightxdm" "$preflight_km_dir/wayland-sessions" "$pf_sway_home/.local/bin"
ln -s "$preflight_bash" "$pf_sway_home/.local/bin/sway"
printf '[Desktop Entry]\nName=Sway\nExec=sway\n' >"$preflight_km_dir/wayland-sessions/sway.desktop"
printf 'de=sway\n' >"$preflight_km_dir/state/lightxdm/install-choices"
pf_km_env=(HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" PREFLIGHT_SHELL=/bin/bash
  "${preflight_env[@]}" WAYLAND_SESSIONS_DIR="$preflight_km_dir/wayland-sessions" VCONSOLE_CONF="$preflight_km_dir/vconsole_de.conf"
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_us.conf" SWAY_CONF="$pf_sway_home/.config/sway/config")
pf_km_rc=0
pf_km_out="$(env -i "${pf_km_env[@]}" XDG_STATE_HOME="$preflight_km_dir/state" PREFLIGHT_PKG=xfce4-session \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_km_rc=$?
if [[ $pf_km_rc -eq 0 && "$pf_km_out" == *"Existing setup: recorded for sway"* && "$pf_km_out" != *"Console keymap"* ]]; then
  pass "preflight uses the saved German Sway layout despite an old US X11 setting"
else
  fail "saved Sway console keymap (rc=$pf_km_rc out=$pf_km_out)"
fi

pf_km_rc=0
pf_km_out="$(env -i "${pf_km_env[@]}" PREFLIGHT_PKG=xfce4-session "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_km_rc=$?
if [[ $pf_km_rc -eq 0 && "$pf_km_out" == *"Console keymap: WARN"* && "$pf_km_out" == *"X11 'us'"* &&
  "$pf_km_out" == *"Sway 'de'"* && "$pf_km_out" != *"vconsole.conf"* ]]; then
  pass "preflight identifies conflicting X11 and Sway layouts when the target is unknown"
else
  fail "ambiguous desktop console keymap (rc=$pf_km_rc out=$pf_km_out)"
fi

pf_km_rc=0
pf_km_out="$(env -i "${pf_km_env[@]}" VCONSOLE_CONF="$preflight_km_dir/vconsole_us.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_km_rc=$?
if [[ $pf_km_rc -eq 0 && "$pf_km_out" == *"Detected custom session(s): Sway"* &&
  "$pf_km_out" == *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ]]; then
  pass "preflight compares the console with the only detected session, Sway"
else
  fail "detected Sway console keymap (rc=$pf_km_rc out=$pf_km_out)"
fi

cat >"$pf_sway_home/.config/sway/config" <<'EOF'
input "type:touchpad" {
    tap enabled
}
input * {
    # xkb_layout fr
    xkb_layout "de, us" # block comment
    xkb_variant nodeadkeys
}
EOF

set +e
pf_km_sway_block="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_block_rc=$?
set -e
if [[ $pf_km_sway_block_rc -ne 0 || "$pf_km_sway_block" != *"Console keymap: WARN"* ||
  "$pf_km_sway_block" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_sway_block" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway block de preflight rc=$pf_km_sway_block_rc out=$pf_km_sway_block]"
fi

cat >"$pf_sway_home/.config/sway/config" <<'EOF'
input * {
    xkb_layout us,de
}
EOF

set +e
pf_km_sway_us="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_us_rc=$?
set -e
if [[ $pf_km_sway_us_rc -ne 0 || "$pf_km_sway_us" == *"Console keymap"* ||
  "$pf_km_sway_us" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway us preflight rc=$pf_km_sway_us_rc out=$pf_km_sway_us]"
fi

cat >"$pf_sway_home/.config/sway/config" <<'EOF'
# input * xkb_layout de
input * {
    # xkb_layout de
    xkb_numlock enabled
}
EOF

set +e
pf_km_sway_comment="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_comment_rc=$?
set -e
if [[ $pf_km_sway_comment_rc -ne 0 || "$pf_km_sway_comment" == *"Console keymap"* ||
  "$pf_km_sway_comment" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway commented preflight rc=$pf_km_sway_comment_rc out=$pf_km_sway_comment]"
fi

cat >"$pf_sway_home/.config/sway/config" <<'EOF'
set $kbl de
input * xkb_layout $kbl
EOF

set +e
pf_km_sway_var="$(env -i HOME="$pf_sway_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SWAY_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_sway_var_rc=$?
set -e
if [[ $pf_km_sway_var_rc -ne 0 || "$pf_km_sway_var" == *"\$kbl"* ||
  "$pf_km_sway_var" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [sway variable preflight rc=$pf_km_sway_var_rc out=$pf_km_sway_var]"
fi

pf_hypr_home="$TMP_DIR/pf_hypr_home"
mkdir -p "$pf_hypr_home/.config/hypr"
cat >"$pf_hypr_home/.config/hypr/hyprland.conf" <<'EOF'
# kb_layout = fr
general {
    kb_layout = fr
}
input {
    kb_model =
    touchpad {
        natural_scroll = false
    }
    # kb_layout = fr
    kb_layout = de, us # inline comment
    kb_variant =
}
EOF

set +e
pf_km_hypr_de="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_de_rc=$?
set -e
if [[ $pf_km_hypr_de_rc -ne 0 || "$pf_km_hypr_de" != *"Console keymap: WARN"* ||
  "$pf_km_hypr_de" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_hypr_de" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland de preflight rc=$pf_km_hypr_de_rc out=$pf_km_hypr_de]"
fi

# The hyprland package's second session entry, saved by --install-session, starts the same compositor.
mkdir -p "$pf_hypr_home/.local/state/lightxdm"
printf 'de=hyprland-uwsm\nno_packages=1\n' >"$pf_hypr_home/.local/state/lightxdm/install-choices"
set +e
pf_km_hypr_uwsm="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_uwsm_rc=$?
set -e
rm -- "$pf_hypr_home/.local/state/lightxdm/install-choices"
if [[ $pf_km_hypr_uwsm_rc -ne 0 || "$pf_km_hypr_uwsm" != *"recorded for hyprland-uwsm"* ||
  "$pf_km_hypr_uwsm" != *"console keymap 'us' differs from desktop layout 'de' — fix: set the line KEYMAP=de in /etc/vconsole.conf as root, then restart"* ||
  "$pf_km_hypr_uwsm" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland-uwsm de preflight rc=$pf_km_hypr_uwsm_rc out=$pf_km_hypr_uwsm]"
fi

cat >"$pf_hypr_home/.config/hypr/hyprland.conf" <<'EOF'
input {
    kb_layout = us,de
}
EOF

set +e
pf_km_hypr_us="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_us_rc=$?
set -e
if [[ $pf_km_hypr_us_rc -ne 0 || "$pf_km_hypr_us" == *"Console keymap"* ||
  "$pf_km_hypr_us" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland us preflight rc=$pf_km_hypr_us_rc out=$pf_km_hypr_us]"
fi

cat >"$pf_hypr_home/.config/hypr/hyprland.conf" <<'EOF'
input {
    # kb_layout = de
    kb_layout =
}
EOF

set +e
pf_km_hypr_empty="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_empty_rc=$?
set -e
if [[ $pf_km_hypr_empty_rc -ne 0 || "$pf_km_hypr_empty" == *"Console keymap"* ||
  "$pf_km_hypr_empty" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland empty preflight rc=$pf_km_hypr_empty_rc out=$pf_km_hypr_empty]"
fi

cat >"$pf_hypr_home/.config/hypr/hyprland.conf" <<'EOF'
$kbl = de
input {
    kb_layout = $kbl
}
EOF

set +e
pf_km_hypr_var="$(env -i HOME="$pf_hypr_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  HYPRLAND_CONF="" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_km_hypr_var_rc=$?
set -e
if [[ $pf_km_hypr_var_rc -ne 0 || "$pf_km_hypr_var" == *"\$kbl"* ||
  "$pf_km_hypr_var" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyprland variable preflight rc=$pf_km_hypr_var_rc out=$pf_km_hypr_var]"
fi

set +e
pf_km_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_empty.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_km.err")"
pf_km_js_rc=$?
set -e
if [[ $pf_km_js_rc -ne 0 || -s "$preflight_dir/js_km.err" ]] ||
  ! JSON_OUT="$pf_km_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Console keymap"]["status"] == "warn"
assert "set the line KEYMAP=tr in /etc/vconsole.conf as root, then restart" in checks["Console keymap"]["detail"]
assert "console keymap 'us'" in checks["Console keymap"]["detail"]
assert "desktop layout 'tr'" in checks["Console keymap"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [keymap diff preflight json rc=$pf_km_js_rc err=$(<"$preflight_dir/js_km.err") out=$pf_km_js]"
fi

set +e
pf_km_js_match="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  VCONSOLE_CONF="$preflight_km_dir/vconsole_tr.conf" \
  X11_KEYBOARD_CONF="$preflight_km_dir/x11_tr.conf" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_km_match.err")"
pf_km_js_match_rc=$?
set -e
if [[ $pf_km_js_match_rc -ne 0 || -s "$preflight_dir/js_km_match.err" ]] ||
  ! JSON_OUT="$pf_km_js_match" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "pass"
assert d["blockers"] == 0
assert d["warnings"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Console keymap" not in checks
assert "Pacman lock" not in checks
assert "Pacman sync database" not in checks
PY
then
  preflight_ok=0
  preflight_report+=" [keymap match preflight json rc=$pf_km_js_match_rc err=$(<"$preflight_dir/js_km_match.err") out=$pf_km_js_match]"
fi

preflight_pacman_fixtures="$preflight_dir/pacman_fixtures"
pf_db_fresh="$preflight_pacman_fixtures/fresh"
pf_db_locked="$preflight_pacman_fixtures/locked"
pf_db_stale="$preflight_pacman_fixtures/stale"
pf_db_missing="$preflight_pacman_fixtures/missing"
pf_db_both="$preflight_pacman_fixtures/both"
mkdir -p "$pf_db_fresh/sync" "$pf_db_locked/sync" "$pf_db_stale/sync" "$pf_db_missing" "$pf_db_both/sync"
touch "$pf_db_fresh/sync/core.db"
touch "$pf_db_locked/sync/core.db" "$pf_db_locked/db.lck"
touch -d "8 days ago" "$pf_db_stale/sync/core.db"
touch "$pf_db_both/db.lck"
touch -d "8 days ago" "$pf_db_both/sync/core.db"

set +e
pf_db_locked_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_locked" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_db_locked_rc=$?
set -e
if [[ $pf_db_locked_rc -ne 0 || "$pf_db_locked_out" != *"Pacman lock: WARN"* ||
  "$pf_db_locked_out" != *"db.lck exists (pacman busy or stale lock)"* ||
  "$pf_db_locked_out" != *"sudo pacman -Syu"* ||
  "$pf_db_locked_out" == *"Pacman sync database"* ||
  "$pf_db_locked_out" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [pacman lock preflight prose rc=$pf_db_locked_rc out=$pf_db_locked_out]"
fi

set +e
pf_db_locked_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_locked" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_locked.err")"
pf_db_locked_js_rc=$?
set -e
if [[ $pf_db_locked_js_rc -ne 0 || -s "$preflight_dir/js_db_locked.err" ]] ||
  ! JSON_OUT="$pf_db_locked_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Pacman lock"]["status"] == "warn"
assert "db.lck exists (pacman busy or stale lock)" in checks["Pacman lock"]["detail"]
assert "sudo pacman -Syu" in checks["Pacman lock"]["detail"]
assert "Pacman sync database" not in checks
PY
then
  preflight_ok=0
  preflight_report+=" [pacman lock preflight json rc=$pf_db_locked_js_rc err=$(<"$preflight_dir/js_db_locked.err") out=$pf_db_locked_js]"
fi

set +e
pf_db_stale_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_stale" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_db_stale_rc=$?
set -e
if [[ $pf_db_stale_rc -ne 0 || "$pf_db_stale_out" != *"Pacman sync database: WARN"* ||
  "$pf_db_stale_out" != *"older than 7 days"* ||
  "$pf_db_stale_out" != *"sudo pacman -Syu"* ||
  "$pf_db_stale_out" == *"Pacman lock"* ||
  "$pf_db_stale_out" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [pacman stale db preflight prose rc=$pf_db_stale_rc out=$pf_db_stale_out]"
fi

set +e
pf_db_stale_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_stale" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_stale.err")"
pf_db_stale_js_rc=$?
set -e
if [[ $pf_db_stale_js_rc -ne 0 || -s "$preflight_dir/js_db_stale.err" ]] ||
  ! JSON_OUT="$pf_db_stale_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Pacman sync database"]["status"] == "warn"
assert "older than 7 days" in checks["Pacman sync database"]["detail"]
assert "sudo pacman -Syu" in checks["Pacman sync database"]["detail"]
assert "Pacman lock" not in checks
PY
then
  preflight_ok=0
  preflight_report+=" [pacman stale db preflight json rc=$pf_db_stale_js_rc err=$(<"$preflight_dir/js_db_stale.err") out=$pf_db_stale_js]"
fi

set +e
pf_db_missing_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_missing" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_db_missing_rc=$?
set -e
if [[ $pf_db_missing_rc -ne 0 || "$pf_db_missing_out" != *"Pacman sync database: WARN"* ||
  "$pf_db_missing_out" != *"sync database missing"* ||
  "$pf_db_missing_out" != *"sudo pacman -Syu"* ||
  "$pf_db_missing_out" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [pacman missing db preflight prose rc=$pf_db_missing_rc out=$pf_db_missing_out]"
fi

set +e
pf_db_missing_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_missing" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_missing.err")"
pf_db_missing_js_rc=$?
set -e
if [[ $pf_db_missing_js_rc -ne 0 || -s "$preflight_dir/js_db_missing.err" ]] ||
  ! JSON_OUT="$pf_db_missing_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Pacman sync database"]["status"] == "warn"
assert "sync database missing" in checks["Pacman sync database"]["detail"]
assert "sudo pacman -Syu" in checks["Pacman sync database"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [pacman missing db preflight json rc=$pf_db_missing_js_rc err=$(<"$preflight_dir/js_db_missing.err") out=$pf_db_missing_js]"
fi

set +e
pf_db_fresh_out="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_fresh" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_db_fresh_rc=$?
set -e
if [[ $pf_db_fresh_rc -ne 0 || "$pf_db_fresh_out" == *"Pacman lock"* ||
  "$pf_db_fresh_out" == *"Pacman sync database"* ||
  "$pf_db_fresh_out" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [fresh pacman db preflight quiet prose rc=$pf_db_fresh_rc out=$pf_db_fresh_out]"
fi

set +e
pf_db_fresh_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_fresh" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_fresh.err")"
pf_db_fresh_js_rc=$?
set -e
if [[ $pf_db_fresh_js_rc -ne 0 || -s "$preflight_dir/js_db_fresh.err" ]] ||
  ! JSON_OUT="$pf_db_fresh_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "pass"
assert d["blockers"] == 0
assert d["warnings"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Pacman lock" not in checks
assert "Pacman sync database" not in checks
PY
then
  preflight_ok=0
  preflight_report+=" [fresh pacman db preflight quiet json rc=$pf_db_fresh_js_rc err=$(<"$preflight_dir/js_db_fresh.err") out=$pf_db_fresh_js]"
fi

set +e
pf_db_both_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" PACMAN_DB_DIR="$pf_db_both" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_db_both.err")"
pf_db_both_js_rc=$?
set -e
if [[ $pf_db_both_js_rc -ne 0 || -s "$preflight_dir/js_db_both.err" ]] ||
  ! JSON_OUT="$pf_db_both_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 2
checks = {c["name"]: c for c in d["checks"]}
assert checks["Pacman lock"]["status"] == "warn"
assert checks["Pacman sync database"]["status"] == "warn"
assert "sudo pacman -Syu" in checks["Pacman lock"]["detail"]
assert "sudo pacman -Syu" in checks["Pacman sync database"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [both locked and stale pacman db preflight json rc=$pf_db_both_js_rc err=$(<"$preflight_dir/js_db_both.err") out=$pf_db_both_js]"
fi

preflight_loc_dir="$preflight_dir/loc_fixtures"
mkdir -p "$preflight_loc_dir"
printf 'LANG=fr_FR.UTF-8\n' >"$preflight_loc_dir/locale_missing.conf"
printf 'LANG="en_US.UTF-8"\n' >"$preflight_loc_dir/locale_en.conf"
printf 'LANG=C\n' >"$preflight_loc_dir/locale_c.conf"
printf 'LANG=POSIX\n' >"$preflight_loc_dir/locale_posix.conf"
: >"$preflight_loc_dir/locale_empty.conf"

set +e
pf_loc_warn="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_missing.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nC.utf8\nPOSIX\nen_US.utf8\n')" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_loc_warn_rc=$?
set -e
if [[ $pf_loc_warn_rc -ne 0 || "$pf_loc_warn" != *"System locale: WARN"* ||
  "$pf_loc_warn" != *"locale 'fr_FR.UTF-8' not generated — uncomment it in /etc/locale.gen, then sudo locale-gen"* ||
  "$pf_loc_warn" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [missing locale preflight prose rc=$pf_loc_warn_rc out=$pf_loc_warn]"
fi

# A generated locale whose codeset has a hyphen (ISO-8859-1) matches locale -a's iso88591 spelling.
printf 'LANG=en_US.ISO-8859-1\n' >"$preflight_loc_dir/locale_iso.conf"
set +e
pf_loc_iso="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_iso.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_US.iso88591\n')" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_loc_iso_rc=$?
set -e
if [[ $pf_loc_iso_rc -ne 0 || "$pf_loc_iso" == *"System locale"* || "$pf_loc_iso" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [hyphenated codeset locale rc=$pf_loc_iso_rc out=$pf_loc_iso]"
fi

set +e
pf_loc_warn_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_missing.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nC.utf8\nPOSIX\nen_US.utf8\n')" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_loc_warn.err")"
pf_loc_warn_js_rc=$?
set -e
if [[ $pf_loc_warn_js_rc -ne 0 || -s "$preflight_dir/js_loc_warn.err" ]] ||
  ! JSON_OUT="$pf_loc_warn_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["System locale"]["status"] == "warn"
assert "fr_FR.UTF-8" in checks["System locale"]["detail"]
assert "uncomment it in /etc/locale.gen, then sudo locale-gen" in checks["System locale"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [missing locale preflight json rc=$pf_loc_warn_js_rc err=$(<"$preflight_dir/js_loc_warn.err") out=$pf_loc_warn_js]"
fi

set +e
pf_loc_match="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nC.utf8\nPOSIX\nen_us.utf8\n')" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_loc_match_rc=$?
set -e
if [[ $pf_loc_match_rc -ne 0 || "$pf_loc_match" == *"System locale"* ||
  "$pf_loc_match" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [matching locale preflight rc=$pf_loc_match_rc out=$pf_loc_match]"
fi

for quiet_conf in "$preflight_loc_dir/locale_c.conf" "$preflight_loc_dir/locale_posix.conf" \
  "$preflight_loc_dir/locale_empty.conf" "$preflight_loc_dir/nonexistent.conf"; do
  set +e
  pf_loc_quiet="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
    "${preflight_env[@]}" \
    LOCALE_CONF="$quiet_conf" \
    PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\n')" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_loc_quiet_rc=$?
  set -e
  if [[ $pf_loc_quiet_rc -ne 0 || "$pf_loc_quiet" == *"System locale"* ||
    "$pf_loc_quiet" != *"Preflight: PASS"* ]]; then
    preflight_ok=0
    preflight_report+=" [quiet locale ($quiet_conf) preflight rc=$pf_loc_quiet_rc out=$pf_loc_quiet]"
  fi
done

preflight_nvidia_dir="$preflight_dir/nvidia_fixtures"
mkdir -p "$preflight_nvidia_dir"
printf 'N\n' >"$preflight_nvidia_dir/modeset_n"
printf '0\n' >"$preflight_nvidia_dir/modeset_0"
printf 'Y\n' >"$preflight_nvidia_dir/modeset_y"

set +e
pf_nv_warn="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_n" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_warn_rc=$?
set -e
if [[ $pf_nv_warn_rc -ne 0 || "$pf_nv_warn" != *"NVIDIA DRM modeset: WARN"* ||
  "$pf_nv_warn" != *"nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d"* ||
  "$pf_nv_warn" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset=N preflight prose rc=$pf_nv_warn_rc out=$pf_nv_warn]"
fi

set +e
pf_nv_warn_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_n" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_nv_warn.err")"
pf_nv_warn_js_rc=$?
set -e
if [[ $pf_nv_warn_js_rc -ne 0 || -s "$preflight_dir/js_nv_warn.err" ]] ||
  ! JSON_OUT="$pf_nv_warn_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["NVIDIA DRM modeset"]["status"] == "warn"
assert "nvidia_drm.modeset=1 to the kernel command line or an options line in /etc/modprobe.d" in checks["NVIDIA DRM modeset"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset=N preflight json rc=$pf_nv_warn_js_rc err=$(<"$preflight_dir/js_nv_warn.err") out=$pf_nv_warn_js]"
fi

set +e
pf_nv_0="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=gnome-shell PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_0" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_0_rc=$?
set -e
if [[ $pf_nv_0_rc -ne 0 || "$pf_nv_0" != *"NVIDIA DRM modeset: WARN"* ||
  "$pf_nv_0" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset=0 preflight rc=$pf_nv_0_rc out=$pf_nv_0]"
fi

set +e
pf_nv_y="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_y" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_y_rc=$?
set -e
if [[ $pf_nv_y_rc -ne 0 || "$pf_nv_y" == *"NVIDIA DRM modeset"* ||
  "$pf_nv_y" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset=Y preflight rc=$pf_nv_y_rc out=$pf_nv_y]"
fi

set +e
pf_nv_absent="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/nonexistent" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_absent_rc=$?
set -e
if [[ $pf_nv_absent_rc -ne 0 || "$pf_nv_absent" == *"NVIDIA DRM modeset"* ||
  "$pf_nv_absent" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [wayland nvidia modeset absent preflight rc=$pf_nv_absent_rc out=$pf_nv_absent]"
fi

set +e
pf_nv_x11="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  LOCALE_CONF="$preflight_loc_dir/locale_en.conf" \
  PREFLIGHT_LOCALE_A="$(printf 'C\nPOSIX\nen_us.utf8\n')" \
  NVIDIA_DRM_MODESET="$preflight_nvidia_dir/modeset_n" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_nv_x11_rc=$?
set -e
if [[ $pf_nv_x11_rc -ne 0 || "$pf_nv_x11" == *"NVIDIA DRM modeset"* ||
  "$pf_nv_x11" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [x11 nvidia modeset=N preflight rc=$pf_nv_x11_rc out=$pf_nv_x11]"
fi

# light-locker locks the screen only under LightDM, which the TTY1 login replaces: with it installed, an X11 target
# (xfce, detected or, with no pacman, saved) gets an info row naming a locker that works without a display manager, with
# the XFCE lock command to clear, in text and --json; without it, on a Wayland target (plasma) or on Cinnamon, whose
# cinnamon-screensaver locks (each detected or, with no pacman, saved), there is none.
printf '#!/bin/sh\nexit 0\n' >"$preflight_dir/light-locker"
chmod +x "$preflight_dir/light-locker"
mkdir -p "$preflight_dir/ll_home/.local/state/lightxdm" "$preflight_dir/ll_wl_home/.local/state/lightxdm" \
  "$preflight_dir/ll_cin_home/.local/state/lightxdm"
printf 'de=xfce\nno_packages=0\n' >"$preflight_dir/ll_home/.local/state/lightxdm/install-choices"
printf 'de=plasma\nno_packages=0\n' >"$preflight_dir/ll_wl_home/.local/state/lightxdm/install-choices"
printf 'de=cinnamon\nno_packages=0\n' >"$preflight_dir/ll_cin_home/.local/state/lightxdm/install-choices"
pf_ll_note="Screen lock note: light-locker locks the screen only under LightDM, which the TTY1 login replaces; use a locker that works without a display manager: xfce4-screensaver on XFCE (and clear an XFCE lock command that runs light-locker: xfconf-query -c xfce4-session -p /general/LockCommand -r), mate-screensaver on MATE, xscreensaver elsewhere (see $REPO_ROOT/docs/installation.md)"
set +e
pf_ll_x11="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_x11_rc=$?
pf_ll_x11_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json \
  2>"$preflight_dir/js_ll.err")"
pf_ll_x11_js_rc=$?
pf_ll_nopac="$(env -i HOME="$preflight_dir/ll_home" USER=testuser PATH="$preflight_no_pacman" "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_nopac_rc=$?
pf_ll_nopac_wl="$(env -i HOME="$preflight_dir/ll_wl_home" USER=testuser PATH="$preflight_no_pacman" "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_nopac_wl_rc=$?
pf_ll_none="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_none_rc=$?
pf_ll_wayland="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_wayland_rc=$?
pf_ll_cin="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=cinnamon PREFLIGHT_DM= "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_cin_rc=$?
pf_ll_nopac_cin="$(env -i HOME="$preflight_dir/ll_cin_home" USER=testuser PATH="$preflight_no_pacman" "${preflight_env[@]}" \
  LIGHT_LOCKER_BIN="$preflight_dir/light-locker" "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_ll_nopac_cin_rc=$?
set -e
if [[ $pf_ll_x11_rc -ne 0 || "$pf_ll_x11" != *"$pf_ll_note"* || "$pf_ll_x11" != *"Preflight: PASS"* ||
  $pf_ll_nopac_rc -ne 1 || "$pf_ll_nopac" != *"$pf_ll_note"* || "$pf_ll_nopac" != *"Detected desktop(s): skipped (pacman unavailable)"* ||
  $pf_ll_nopac_wl_rc -ne 1 || "$pf_ll_nopac_wl" != *"Existing setup: recorded for plasma"* ||
  "$pf_ll_nopac_wl" != *"Detected desktop(s): skipped (pacman unavailable)"* || "$pf_ll_nopac_wl" == *"light-locker"* ||
  $pf_ll_none_rc -ne 0 || "$pf_ll_none" != *"Detected desktop(s): xfce"* || "$pf_ll_none" == *"light-locker"* ||
  $pf_ll_wayland_rc -ne 0 || "$pf_ll_wayland" != *"Detected desktop(s): plasma"* || "$pf_ll_wayland" == *"light-locker"* ||
  $pf_ll_cin_rc -ne 0 || "$pf_ll_cin" != *"Detected desktop(s): cinnamon"* || "$pf_ll_cin" == *"light-locker"* ||
  $pf_ll_nopac_cin_rc -ne 1 || "$pf_ll_nopac_cin" != *"Existing setup: recorded for cinnamon"* ||
  "$pf_ll_nopac_cin" != *"Detected desktop(s): skipped (pacman unavailable)"* || "$pf_ll_nopac_cin" == *"light-locker"* ||
  $pf_ll_x11_js_rc -ne 0 || -s "$preflight_dir/js_ll.err" ]] ||
  ! JSON_OUT="$pf_ll_x11_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
c = {c["name"]: c for c in d["checks"]}["Screen lock note"]
assert d["ready"] is True and c["status"] == "info", d
assert c["detail"].startswith("light-locker locks the screen only under LightDM, which the TTY1 login replaces;"), c
PY
then
  preflight_ok=0
  preflight_report+=" [light-locker note x11=$pf_ll_x11_rc:$pf_ll_x11 nopac=$pf_ll_nopac_rc:$pf_ll_nopac nopac wayland=$pf_ll_nopac_wl_rc:$pf_ll_nopac_wl none=$pf_ll_none_rc:$pf_ll_none wayland=$pf_ll_wayland_rc:$pf_ll_wayland cinnamon=$pf_ll_cin_rc:$pf_ll_cin nopac cinnamon=$pf_ll_nopac_cin_rc:$pf_ll_nopac_cin json=$pf_ll_x11_js_rc:$pf_ll_x11_js err=$(<"$preflight_dir/js_ll.err")]"
fi

preflight_xauth_dir="$preflight_dir/xauth_fixtures"
mkdir -p "$preflight_xauth_dir" "$preflight_xauth_dir/nonregular_xauth"
printf -v pf_xauth_dir_move 'sudo mv -T --backup=numbered -- %q %q' \
  "$preflight_xauth_dir/nonregular_xauth" "$preflight_xauth_dir/nonregular_xauth.lightxdm-moved"
: >"$preflight_xauth_dir/valid_xauth"
chmod 600 "$preflight_xauth_dir/valid_xauth"
: >"$preflight_xauth_dir/locked_xauth"
chmod 600 "$preflight_xauth_dir/locked_xauth"
age_xauthority_lock "$preflight_xauth_dir/locked_xauth-c"
: >"$preflight_xauth_dir/locked_l_xauth-l"

set +e
pf_xauth_lock="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/locked_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_lock_rc=$?
pf_xauth_lock_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/locked_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_xauth_lock.err")"
pf_xauth_lock_js_rc=$?
pf_xauth_lock_l="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/locked_l_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_lock_l_rc=$?
pf_xauth_nonreg="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/nonregular_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_nonreg_rc=$?
ln -sfn "$preflight_xauth_dir/missing-target" "$preflight_xauth_dir/broken_xauth"
pf_xauth_broken="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/broken_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_broken_rc=$?
ln -sfn "$preflight_xauth_dir/valid_xauth" "$preflight_xauth_dir/linked_xauth"
pf_xauth_linked="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/linked_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_linked_rc=$?
pf_xauth_valid="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/valid_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_valid_rc=$?
pf_xauth_absent="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/absent_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_absent_rc=$?
pf_xauth_wayland="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=plasma-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$preflight_xauth_dir/locked_xauth" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_wayland_rc=$?
set -e
if [[ $pf_xauth_lock_rc -ne 0 || "$pf_xauth_lock" != *"Xauthority: WARN"* ||
  "$pf_xauth_lock" != *"stale xauth lock $preflight_xauth_dir/locked_xauth-c — run $CMD_INSTALL --fix"* ||
  "$pf_xauth_lock" != *"Preflight: PASS"* ||
  $pf_xauth_lock_js_rc -ne 0 || -s "$preflight_dir/js_xauth_lock.err" ||
  $pf_xauth_lock_l_rc -ne 0 || "$pf_xauth_lock_l" != *"Xauthority: WARN"* ||
  "$pf_xauth_lock_l" != *"$preflight_xauth_dir/locked_l_xauth is busy — retry"* || "$pf_xauth_lock_l" == *"rm -f"* ||
  $pf_xauth_nonreg_rc -ne 0 || "$pf_xauth_nonreg" != *"Xauthority: WARN"* ||
  "$pf_xauth_nonreg" != *"is a directory, not a file — move it aside with: $pf_xauth_dir_move)"* ||
  $pf_xauth_broken_rc -ne 0 || "$pf_xauth_broken" != *"$preflight_xauth_dir/broken_xauth is a broken symlink — remove it with: rm -f $preflight_xauth_dir/broken_xauth"* ||
  $pf_xauth_linked_rc -ne 0 || "$pf_xauth_linked" == *"Xauthority"* ||
  $pf_xauth_valid_rc -ne 0 || "$pf_xauth_valid" == *"Xauthority"* ||
  $pf_xauth_absent_rc -ne 0 || "$pf_xauth_absent" == *"Xauthority"* ||
  $pf_xauth_wayland_rc -ne 0 || "$pf_xauth_wayland" == *"Xauthority"* ]] ||
  ! JSON_OUT="$pf_xauth_lock_js" EXP_LOCK="$preflight_xauth_dir/locked_xauth-c" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Xauthority"]["status"] == "warn"
assert f"stale xauth lock {os.environ['EXP_LOCK']}" in checks["Xauthority"]["detail"]
PY
then
  preflight_ok=0
  preflight_report+=" [x11 xauthority preflight lock=$pf_xauth_lock_rc/$pf_xauth_lock_js_rc/$pf_xauth_lock_l_rc nonreg=$pf_xauth_nonreg_rc valid=$pf_xauth_valid_rc absent=$pf_xauth_absent_rc wayland=$pf_xauth_wayland_rc]"
fi

if [[ $EUID -ne 0 ]]; then
  : >"$preflight_xauth_dir/unreadable_xauth"
  chmod 000 "$preflight_xauth_dir/unreadable_xauth"
  set +e
  pf_xauth_unr="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
    "${preflight_env[@]}" \
    XAUTHORITY_FILE="$preflight_xauth_dir/unreadable_xauth" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
  pf_xauth_unr_rc=$?
  set -e
  chmod 600 "$preflight_xauth_dir/unreadable_xauth"
  if [[ $pf_xauth_unr_rc -ne 0 || "$pf_xauth_unr" != *"Xauthority: WARN"* ||
    "$pf_xauth_unr" != *"chmod 600 $preflight_xauth_dir/unreadable_xauth"* ||
    "$pf_xauth_unr" != *"Preflight: PASS"* ]]; then
    preflight_ok=0
    preflight_report+=" [x11 unreadable xauthority preflight rc=$pf_xauth_unr_rc out=$pf_xauth_unr]"
  fi
fi

# A graphical session's own credential file says nothing about the file of the next TTY1 login.
pf_xauth_session_case() (
  local home="$preflight_xauth_dir/session_home" away="$preflight_xauth_dir/session_home.auth" session out rc
  mkdir -p "$home" || return 1
  # expect <file named in the warning, or empty> <XAUTHORITY> <detected package> [NAME=value]
  expect() {
    local want="$1" auth="$2" pkg="$3"
    shift 3
    rc=0
    out="$(env -i HOME="$home" USER=testuser PATH="$preflight_bin" \
      PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="$pkg" PREFLIGHT_DM= \
      "${preflight_env[@]}" XAUTHORITY="$auth" "$@" \
      "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || rc=$?
    if [[ $rc -ne 0 || "$out" != *"Preflight: PASS"* ]] ||
      { [[ -n "$want" ]] && [[ "$out" != *"Xauthority: WARN ($want needs owner"*"chmod 600 $want)"* ]]; } ||
      { [[ -z "$want" ]] && [[ "$out" == *"Xauthority"* ]]; }; then
      echo "want=$want auth=$auth pkg=$pkg $*: rc=$rc out=$out"
      return 1
    fi
  }
  : >"$home/.Xauthority"
  : >"$home/own_auth"
  : >"$away"
  chmod 644 "$home/.Xauthority"
  chmod 600 "$home/own_auth" "$away"
  for session in DISPLAY=:0 WAYLAND_DISPLAY=wayland-0; do
    expect "$home/.Xauthority" "$away" xfce4-session "$session" || return 1
    expect "" "$home/own_auth" xfce4-session "$session" || return 1
    expect "" "$away" plasma-desktop "$session" || return 1
    expect "" "$home/.Xauthority" xfce4-session "$session" XAUTHORITY_FILE="$away" || return 1
  done
  expect "" "$away" xfce4-session || return 1
  chmod 600 "$home/.Xauthority"
  chmod 644 "$home/own_auth" "$away"
  for session in DISPLAY=:0 WAYLAND_DISPLAY=wayland-0; do
    expect "$home/own_auth" "$home/own_auth" xfce4-session "$session" || return 1
    expect "" "$away" xfce4-session "$session" || return 1
  done
  expect "$away" "$away" xfce4-session || return 1
)
if [[ $EUID -ne 0 ]] && ! pf_xauth_session_out="$(pf_xauth_session_case 2>&1)"; then
  preflight_ok=0
  preflight_report+=" [xauthority of the next TTY1 login: $pf_xauth_session_out]"
fi

# Apply each printed directory move twice under a HOME with a space, using the fixture's sudo.
check_xauth_dir_move() {
  local dir="$1" sudo_prefix="$2" cmd="$3" expected
  printf -v expected '%smv -T --backup=numbered -- %q %q' "$sudo_prefix" "$dir" "$dir.lightxdm-moved"
  [[ "$cmd" == "$expected" ]] || return 1
  PATH="$STUB_BIN:$PATH" bash -c "$cmd" || return 1
  mkdir -- "$dir" || return 1
  printf 'second\n' >"$dir/contents" || return 1
  PATH="$STUB_BIN:$PATH" bash -c "$cmd" || return 1
  [[ ! -e "$dir" && "$(<"$dir.lightxdm-moved/contents")" == second &&
    "$(<"$dir.lightxdm-moved.~1~/contents")" == first ]]
}

pf_xauth_sp_home="$preflight_xauth_dir/home sp"
mkdir -p "$pf_xauth_sp_home/.Xauthority"
printf 'first\n' >"$pf_xauth_sp_home/.Xauthority/contents"
age_xauthority_lock "$pf_xauth_sp_home/.Xauthority-c"
set +e
pf_xauth_sp="$(env -i HOME="$pf_xauth_sp_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_sp_rc=$?
set -e
pf_xauth_move="${pf_xauth_sp#*"$pf_xauth_sp_home/.Xauthority is a directory, not a file — move it aside with: "}"
if [[ $pf_xauth_sp_rc -ne 0 || "$pf_xauth_sp" != *"Xauthority: WARN"* ||
  "$pf_xauth_sp" != *"stale xauth lock $pf_xauth_sp_home/.Xauthority-c — run $CMD_INSTALL --fix"* ||
  "$pf_xauth_sp" != *"Preflight: PASS"* ]] ||
  ! check_xauth_dir_move "$pf_xauth_sp_home/.Xauthority" 'sudo ' "${pf_xauth_move%%"; possibly stale xauth lock"*}"; then
  preflight_ok=0
  preflight_report+=" [x11 xauthority path with space preflight rc=$pf_xauth_sp_rc out=$pf_xauth_sp]"
fi

# The same for a broken symlink with a lock directory, and for a FIFO
ln -sfn "$preflight_xauth_dir/missing-target" "$pf_xauth_sp_home/broken"
mkdir -p "$pf_xauth_sp_home/broken-c"
printf 'first\n' >"$pf_xauth_sp_home/broken-c/contents"
mkfifo "$pf_xauth_sp_home/fifo"
printf -v pf_xauth_sp_dq '%q' "$pf_xauth_sp_home"
set +e
pf_xauth_sp_broken="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$pf_xauth_sp_home/broken" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_sp_broken_rc=$?
pf_xauth_sp_fifo="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  XAUTHORITY_FILE="$pf_xauth_sp_home/fifo" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_xauth_sp_fifo_rc=$?
set -e
pf_xauth_move="${pf_xauth_sp_broken#*"xauth lock directory $pf_xauth_sp_home/broken-c — move it aside with: "}"
if [[ $pf_xauth_sp_broken_rc -ne 0 || $pf_xauth_sp_fifo_rc -ne 0 ||
  "$pf_xauth_sp_broken" != *"$pf_xauth_sp_home/broken is a broken symlink — remove it with: rm -f $pf_xauth_sp_dq/broken;"* ||
  "$pf_xauth_sp_fifo" != *"$pf_xauth_sp_home/fifo is not a regular file — remove it with: rm -f $pf_xauth_sp_dq/fifo)"* ]] ||
  ! check_xauth_dir_move "$pf_xauth_sp_home/broken-c" '' "${pf_xauth_move%%")"$'\n'*}"; then
  preflight_ok=0
  preflight_report+=" [x11 xauthority broken/fifo path with space preflight rc=$pf_xauth_sp_broken_rc/$pf_xauth_sp_fifo_rc out=$pf_xauth_sp_broken$pf_xauth_sp_fifo]"
fi

preflight_kmod_dir="$preflight_dir/kmod_fixtures"
preflight_kmod_bin="$preflight_kmod_dir/bin"
mkdir -p "$preflight_kmod_bin" "$preflight_kmod_dir/present/6.12.1-arch1-1" "$preflight_kmod_dir/updated/6.12.2-arch1-1" "$preflight_kmod_dir/empty"
for b in awk bash cat cut dirname grep readlink stat date find id getent sudo pacman systemctl locale; do
  ln -sf "$preflight_bin/$b" "$preflight_kmod_bin/$b"
done
cat >"$preflight_kmod_bin/uname" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-r" ]; then
  echo "${PREFLIGHT_UNAME_R:-6.12.1-arch1-1}"
  exit 0
fi
exit 1
EOF
chmod +x "$preflight_kmod_bin/uname"

set +e
pf_kmod_warn="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/updated" SYSTEMD_RUN_DIR="$preflight_kmod_dir" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_kmod_warn_rc=$?
set -e
if [[ $pf_kmod_warn_rc -ne 0 || "$pf_kmod_warn" != *"Kernel modules: WARN"* ||
  "$pf_kmod_warn" != *"running kernel 6.12.1-arch1-1 has no modules in $preflight_kmod_dir/updated (kernel updated without a reboot) — reboot before starting the desktop"* ||
  "$pf_kmod_warn" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [missing kernel modules preflight prose rc=$pf_kmod_warn_rc out=$pf_kmod_warn]"
fi

set +e
pf_kmod_warn_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/updated" SYSTEMD_RUN_DIR="$preflight_kmod_dir" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_kmod_warn.err")"
pf_kmod_warn_js_rc=$?
set -e
if [[ $pf_kmod_warn_js_rc -ne 0 || -s "$preflight_dir/js_kmod_warn.err" ]] ||
  ! JSON_OUT="$pf_kmod_warn_js" EXP_DIR="$preflight_kmod_dir/updated" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
exp_dir = os.environ["EXP_DIR"]
assert d["mode"] == "preflight"
assert d["ready"] is True
assert d["status"] == "warn"
assert d["blockers"] == 0
assert d["warnings"] == 1
checks = {c["name"]: c for c in d["checks"]}
assert checks["Kernel modules"]["status"] == "warn"
assert checks["Kernel modules"]["detail"] == (
    f"running kernel 6.12.1-arch1-1 has no modules in {exp_dir} "
    "(kernel updated without a reboot) — reboot before starting the desktop"
)
PY
then
  preflight_ok=0
  preflight_report+=" [missing kernel modules preflight json rc=$pf_kmod_warn_js_rc err=$(<"$preflight_dir/js_kmod_warn.err") out=$pf_kmod_warn_js]"
fi

set +e
pf_kmod_ok="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/present" SYSTEMD_RUN_DIR="$preflight_kmod_dir" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_kmod_ok_rc=$?
pf_kmod_empty="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/empty" SYSTEMD_RUN_DIR="$preflight_kmod_dir" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_kmod_empty_rc=$?
# Before the first boot the running kernel is that of the installation medium.
pf_kmod_medium="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_kmod_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  KERNEL_MODULES_DIR="$preflight_kmod_dir/updated" SYSTEMD_RUN_DIR="$preflight_kmod_dir/none" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_kmod_medium_rc=$?
set -e
if [[ $pf_kmod_ok_rc -ne 0 || "$pf_kmod_ok" == *"Kernel modules"* ||
  "$pf_kmod_ok" != *"Preflight: PASS"* ||
  $pf_kmod_empty_rc -ne 0 || "$pf_kmod_empty" == *"Kernel modules"* ||
  "$pf_kmod_empty" != *"Preflight: PASS"* ||
  $pf_kmod_medium_rc -ne 0 || "$pf_kmod_medium" == *"Kernel modules"* ||
  "$pf_kmod_medium" != *"Preflight: PASS"* ]]; then
  preflight_ok=0
  preflight_report+=" [present/empty/medium kernel modules preflight rc=$pf_kmod_ok_rc/$pf_kmod_empty_rc/$pf_kmod_medium_rc out=$pf_kmod_ok | $pf_kmod_empty | $pf_kmod_medium]"
fi

preflight_decoy_root="$preflight_dir/decoy_session_root"
preflight_decoy_home="$preflight_dir/decoy_home"
mkdir -p "$preflight_decoy_root/usr/share/xsessions" "$preflight_decoy_root/usr/share/wayland-sessions" \
  "$preflight_decoy_root/usr/bin" "$preflight_decoy_home/.local/share/xsessions"
cat >"$preflight_decoy_root/usr/bin/decoy-wm" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$preflight_decoy_root/usr/bin/decoy-wm"
cat >"$preflight_decoy_root/usr/share/xsessions/decoy-wm.desktop" <<'EOF'
[Desktop Entry]
Name=Decoy WM
Exec=/usr/bin/decoy-wm
TryExec=/usr/bin/decoy-wm
Type=Application
EOF
cat >"$preflight_decoy_home/.local/share/xsessions/decoy-user-wm.desktop" <<'EOF'
[Desktop Entry]
Name=Decoy User WM
Exec=id
Type=Application
EOF
# A Wayland entry missing the Plasma wrapper's target is ready only when its template exists and passes the gate's
# checks of a reused template (check_reused_session_template).
mkdir -p "$preflight_decoy_root/usr/lib"
cp "$SESSION_ROOT/usr/lib/plasma-dbus-run-session-if-needed" "$preflight_decoy_root/usr/lib/"
cat >"$preflight_decoy_root/usr/share/wayland-sessions/decoy-wl.desktop" <<'EOF'
[Desktop Entry]
Name=Decoy Wayland
Exec=/usr/lib/plasma-dbus-run-session-if-needed /usr/bin/decoy-missing-helper
Type=Application
EOF
preflight_decoy_tmpl_home="$preflight_dir/decoy_tmpl_home"
mkdir -p "$preflight_decoy_tmpl_home/.config/lightxdm"
printf '#!/bin/bash\nexec /usr/bin/decoy-wm\n' >"$preflight_decoy_tmpl_home/.config/lightxdm/.wayland-session-decoy-wl"
# Without startx on PATH the X11 Decoy WM is not ready, as --install-session would refuse it.
set +e
pf_decoy_nostartx_js="$(env -i HOME="$preflight_decoy_tmpl_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_decoy_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_decoy_nostartx.err")"
pf_decoy_nostartx_js_rc=$?
pf_decoy_nostartx="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_decoy_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_decoy_nostartx_rc=$?
set -e
# X11 entries count as ready only with startx and an X server on PATH.
printf '#!/bin/sh\nexit 0\n' >"$preflight_bin/startx"
chmod +x "$preflight_bin/startx"
set +e
pf_decoy_nox="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_decoy_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_decoy_nox_rc=$?
set -e
cp "$STUB_BIN/X" "$preflight_bin/"

set +e
pf_decoy_ignored="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_decoy_ignored_rc=$?
pf_decoy_ignored_js="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_decoy_ignored.err")"
pf_decoy_ignored_js_rc=$?
pf_decoy_active="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_decoy_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_decoy_active_rc=$?
pf_decoy_active_js="$(env -i HOME="$preflight_decoy_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG="" PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_decoy_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$preflight_dir/js_decoy_active.err")"
pf_decoy_active_js_rc=$?
set -e
rm -f "$preflight_bin/"{startx,X}
# Without startx, or with it but no X server, an info row names the installed X11 session and the packages; the Wayland
# entry, which lacks its own command, is not in it.
pf_decoy_nostartx_want="X11 session(s) not ready: Decoy WM ($preflight_decoy_root/usr/share/xsessions/decoy-wm.desktop) installed, but startx needs xorg-xinit and xorg-server first — run: sudo pacman -S --needed xorg-xinit xorg-server"
if [[ $pf_decoy_nostartx_rc -ne 0 || $pf_decoy_nox_rc -ne 0 ||
  "$(grep -F 'not ready' <<<"$pf_decoy_nostartx")" != "$pf_decoy_nostartx_want" ||
  "$(grep -F 'not ready' <<<"$pf_decoy_nox")" != "$pf_decoy_nostartx_want" ||
  "$pf_decoy_nostartx" != *"Detected desktop(s): none installed"* || "$pf_decoy_nostartx" != *"Preflight: PASS"* ||
  "$pf_decoy_active" == *"not ready"* ]]; then
  preflight_ok=0
  preflight_report+=" [X11 session without startx rc=$pf_decoy_nostartx_rc/$pf_decoy_nox_rc no startx=$pf_decoy_nostartx no X=$pf_decoy_nox both=$pf_decoy_active]"
fi
if [[ $pf_decoy_ignored_rc -ne 0 || "$pf_decoy_ignored" != *"Detected desktop(s): none installed"* ||
  "$pf_decoy_ignored" == *"Detected custom session(s)"* ||
  "$pf_decoy_ignored" == *"Decoy WM"* || "$pf_decoy_ignored" == *"Decoy User WM"* ||
  "$pf_decoy_ignored" != *"--list-sessions"* ||
  $pf_decoy_ignored_js_rc -ne 0 || -s "$preflight_dir/js_decoy_ignored.err" ||
  $pf_decoy_active_rc -ne 0 ||
  "$pf_decoy_active" != *"Detected custom session(s): Decoy WM ($preflight_decoy_root/usr/share/xsessions/decoy-wm.desktop)"* ||
  "$pf_decoy_active" == *"Decoy User WM"* ||
  "$pf_decoy_active" != *"--install-session "*"decoy-wm.desktop --dry-run"* ||
  $pf_decoy_active_js_rc -ne 0 || -s "$preflight_dir/js_decoy_active.err" ||
  $pf_decoy_nostartx_js_rc -ne 0 || -s "$preflight_dir/js_decoy_nostartx.err" ]] ||
  ! IGNORED_JSON="$pf_decoy_ignored_js" ACTIVE_JSON="$pf_decoy_active_js" NOSTARTX_JSON="$pf_decoy_nostartx_js" \
    DECOY_ENTRY="$preflight_decoy_root/usr/share/xsessions/decoy-wm.desktop" \
    DECOY_WL_ENTRY="$preflight_decoy_root/usr/share/wayland-sessions/decoy-wl.desktop" \
    PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
ignored = json.loads(os.environ["IGNORED_JSON"])
active = json.loads(os.environ["ACTIVE_JSON"])
nostartx = json.loads(os.environ["NOSTARTX_JSON"])
decoy_entry = os.environ["DECOY_ENTRY"]
assert nostartx["detected_custom_sessions"] == [os.environ["DECOY_WL_ENTRY"]], nostartx
nostartx_row = {c["name"]: c for c in nostartx["checks"]}["X11 session(s) not ready"]
assert nostartx["ready"] is True and nostartx_row["status"] == "info", nostartx
assert nostartx_row["detail"].startswith(f"Decoy WM ({decoy_entry}) installed, ") and "xorg-xinit" in nostartx_row["detail"], nostartx
assert ignored["ready"] is True and ignored["detected_custom_sessions"] == [], ignored
ignored_checks = {c["name"]: c for c in ignored["checks"]}
assert "Detected custom session(s)" not in ignored_checks, ignored_checks
assert active["ready"] is True and active["detected_custom_sessions"] == [decoy_entry], active
active_checks = {c["name"]: c for c in active["checks"]}
assert active_checks["Detected custom session(s)"]["status"] == "info", active_checks
assert "X11 session(s) not ready" not in active_checks, active_checks
assert f"Decoy WM ({decoy_entry})" in active_checks["Detected custom session(s)"]["detail"], active_checks
PY
then
  preflight_ok=0
  preflight_report+=" [session_root decoy isolation rc=$pf_decoy_ignored_rc/$pf_decoy_ignored_js_rc/$pf_decoy_active_rc/$pf_decoy_active_js_rc/$pf_decoy_nostartx_js_rc ignored=$pf_decoy_ignored active=$pf_decoy_active nostartx=$pf_decoy_nostartx_js]"
fi

# The entry of the budgie-desktop package is the built-in Budgie, not a custom session beside it.
preflight_budgie_root="$preflight_dir/budgie_root"
mkdir -p "$preflight_budgie_root/usr/bin" "$preflight_budgie_root/usr/share/wayland-sessions"
cp "$SESSION_ROOT/usr/bin/startbudgielabwc" "$preflight_budgie_root/usr/bin/"
printf '[Desktop Entry]\nName=Budgie\nExec=/usr/bin/startbudgielabwc\n' \
  >"$preflight_budgie_root/usr/share/wayland-sessions/budgie-desktop.desktop"
pf_budgie_rc=0
pf_budgie_js="$(env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=budgie-desktop PREFLIGHT_DM= \
  "${preflight_env[@]}" \
  SESSION_ROOT="$preflight_budgie_root" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>&1)" || pf_budgie_rc=$?
if [[ $pf_budgie_rc -ne 0 || "$pf_budgie_js" != *'"detected_custom_sessions": []'* ||
  "$pf_budgie_js" == *"Detected custom session(s)"* ]]; then
  preflight_ok=0
  preflight_report+=" [budgie-desktop entry rc=$pf_budgie_rc out=$pf_budgie_js]"
fi

# A state path the install refuses (check_install_choices_path) is a preflight blocker with the installer's own text,
# in place of the "Existing setup" note; a symlinked install-choices in a writable state directory, which the install
# replaces, stays a note and passes. Each row: label|HOME|XDG_STATE_HOME (empty: unset)|expected rc|expected State
# directory detail (empty: no such row)|expected Existing setup detail (empty: no such row)|expected start of the Home
# directory detail (empty: no Home directory failure).
run_pf_state() {
  env -i HOME="$1" ${2:+"XDG_STATE_HOME=$2"} USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL="/bin/${pf_state_shell:-bash}" PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" "${@:3}"
}

pf_old_home="$preflight_dir/old_home"
mkdir -p "$pf_old_home/.local/state/lightxdm"
printf 'de=xfce\nno_keyring=1\n' >"$pf_old_home/.local/state/lightxdm/install-choices"
pf_old_report=""
for pf_state_shell in bash zsh; do
  pf_old_next="$CMD_INSTALL --de xfce --no-keyring --dry-run"
  [[ "$pf_state_shell" == bash ]] || pf_old_next+=" --setup-shell $pf_state_shell"
  pf_old_setup="recorded for xfce, but login on this computer is not set up for lightXDM — run $pf_old_next"
  pf_old_out="$(run_pf_state "$pf_old_home" "" --preflight 2>&1)" &&
    pf_old_js="$(run_pf_state "$pf_old_home" "" --preflight --json 2>&1)" &&
    [[ "$pf_old_out" == *"Existing setup: $pf_old_setup"$'\n'*"Next step: $pf_old_next"$'\n'* &&
      "$pf_old_out$pf_old_js" != *"--update"* && ! -s "$preflight_log" ]] &&
    JSON_OUT="$pf_old_js" SETUP="$pf_old_setup" NEXT="$pf_old_next" python3 -B - <<'PY' ||
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] and d["next_step"] == os.environ["NEXT"], d
rows = [c for c in d["checks"] if c["name"] == "Existing setup"]
assert rows == [{"name": "Existing setup", "status": "info", "detail": os.environ["SETUP"]}], rows
PY
    pf_old_report+=" [$pf_state_shell out=$pf_old_out json=${pf_old_js:-}]"
done
pf_state_shell=bash
if [[ -z "$pf_old_report" ]]; then
  pass "install.sh --preflight and --json offer one full install for a saved desktop on a clean machine"
else
  fail "install.sh --preflight with an old home:$pf_old_report"
fi

pf_state_rows=()
# A readable install-choices behind a symlinked ~/.local/state: the install refuses the link.
pf_symstate_home="$preflight_dir/symstate_home"
mkdir -p "$pf_symstate_home/.local" "$preflight_dir/symstate_target/lightxdm"
printf 'de=xfce\nno_packages=1\n' >"$preflight_dir/symstate_target/lightxdm/install-choices"
ln -s "$preflight_dir/symstate_target" "$pf_symstate_home/.local/state"
pf_state_rows+=("symlinked state|$pf_symstate_home||1|$pf_symstate_home/.local/state is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run.|")
# A regular file in place of ~/.local.
pf_state_file_home="$preflight_dir/state_file_home"
mkdir -p "$pf_state_file_home"
: >"$pf_state_file_home/.local"
pf_state_rows+=("file ancestor|$pf_state_file_home||1|$pf_state_file_home/.local is not a directory; make it a real directory, then re-run.|")
# An out-of-HOME XDG_STATE_HOME below a symlinked directory: the user repoints XDG_STATE_HOME.
pf_state_xdg_home="$preflight_dir/state_xdg_home"
mkdir -p "$pf_state_xdg_home" "$preflight_dir/state_xdg_real/state"
ln -s "$preflight_dir/state_xdg_real" "$preflight_dir/state_xdg_link"
pf_state_rows+=("out-of-HOME symlinked parent|$pf_state_xdg_home|$preflight_dir/state_xdg_link/state|1|$preflight_dir/state_xdg_link is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks, then re-run.|")
# A symlinked install-choices in a writable state directory passes: the install replaces the link.
pf_state_link_home="$preflight_dir/state_link_home"
mkdir -p "$pf_state_link_home/.local/state/lightxdm"
printf 'de=xfce\nno_packages=1\n' >"$preflight_dir/state_link_choices"
ln -s "$preflight_dir/state_link_choices" "$pf_state_link_home/.local/state/lightxdm/install-choices"
pf_state_rows+=("symlinked choices file|$pf_state_link_home||0||symlink ignored at $pf_state_link_home/.local/state/lightxdm/install-choices — inspect with: $CMD_INSTALL --status")
# A state directory lightXDM can search but not write: the install could not save the choices. Root writes anyway.
pf_state_ro_home="$preflight_dir/state_ro_home"
pf_state_ro_dir="$pf_state_ro_home/.local/state/lightxdm"
mkdir -p "$pf_state_ro_dir"
if [[ $EUID -ne 0 ]]; then
  chmod 0500 "$pf_state_ro_dir"
  printf -v pf_state_ro_fix 'chmod u+rwx -- %q' "$pf_state_ro_dir"
  pf_state_rows+=("unwritable state directory|$pf_state_ro_home||1|Cannot search or write $pf_state_ro_dir for $pf_state_ro_dir/install-choices; fix permissions on $pf_state_ro_dir ($pf_state_ro_fix) and re-run.|")
fi
# A state directory lightXDM cannot search, holding install-choices: the search walk refuses it. Root searches anyway.
pf_state_nox_home="$preflight_dir/state_nox_home"
pf_state_nox_dir="$pf_state_nox_home/.local/state/lightxdm"
mkdir -p "$pf_state_nox_dir"
printf 'de=xfce\nno_packages=1\n' >"$pf_state_nox_dir/install-choices"
if [[ $EUID -ne 0 ]]; then
  chmod 0600 "$pf_state_nox_dir"
  printf -v pf_state_nox_fix 'chmod u+rwx -- %q' "$pf_state_nox_dir"
  pf_state_rows+=("unsearchable state directory|$pf_state_nox_home||1|Cannot search or write $pf_state_nox_dir for $pf_state_nox_dir/install-choices; fix permissions on $pf_state_nox_dir ($pf_state_nox_fix) and re-run.|")
fi
# A directory in place of install-choices, in a writable state directory: the user removes it.
pf_state_dirfile_home="$preflight_dir/state_dirfile_home"
mkdir -p "$pf_state_dirfile_home/.local/state/lightxdm/install-choices"
pf_state_rows+=("directory install-choices|$pf_state_dirfile_home||1|$pf_state_dirfile_home/.local/state/lightxdm/install-choices is not a regular file; remove it, then re-run.|")
# An install-choices lightXDM cannot read. Root reads it anyway.
pf_state_unread_home="$preflight_dir/state_unread_home"
pf_state_unread_file="$pf_state_unread_home/.local/state/lightxdm/install-choices"
mkdir -p "${pf_state_unread_file%/*}"
printf 'de=xfce\nno_packages=1\n' >"$pf_state_unread_file"
if [[ $EUID -ne 0 ]]; then
  chmod 0200 "$pf_state_unread_file"
  printf -v pf_state_unread_fix 'chmod u+r -- %q' "$pf_state_unread_file"
  pf_state_rows+=("unreadable install-choices|$pf_state_unread_home||1|Cannot read $pf_state_unread_file; fix permissions on $pf_state_unread_file ($pf_state_unread_fix) and re-run.|")
fi
# A HOME symlink root alone does not control (its target's parent is writable by others), over a state path the
# install refuses: the Home directory check fails alone, as the walk-up would climb out of that home.
pf_state_badhome_parent="$preflight_dir/state_badhome_parent"
mkdir -p "$pf_state_badhome_parent/home"
chmod 0777 "$pf_state_badhome_parent"
: >"$pf_state_badhome_parent/home/.local"
ln -s "$pf_state_badhome_parent/home" "$preflight_dir/state_badhome_link"
pf_state_rows+=("failing home|$preflight_dir/state_badhome_link||1|||$preflight_dir/state_badhome_link is a symlink to ")
for pf_state_row in "${pf_state_rows[@]}"; do
  IFS='|' read -r pf_state_label pf_state_home pf_state_xdg pf_state_want_rc pf_state_want pf_state_want_setup \
    pf_state_want_home <<<"$pf_state_row"
  pf_state_rc=0
  pf_state_out="$(run_pf_state "$pf_state_home" "$pf_state_xdg" --preflight 2>&1)" || pf_state_rc=$?
  pf_state_js_rc=0
  pf_state_js="$(run_pf_state "$pf_state_home" "$pf_state_xdg" --preflight --json 2>"$preflight_dir/js_state.err")" ||
    pf_state_js_rc=$?
  if [[ -n "$pf_state_want_home" ]]; then
    pf_state_want_out="Home directory: FAIL ($pf_state_want_home"
    pf_state_want_summary="Preflight: FAIL (1 blocker(s) found above)"
  elif [[ $pf_state_want_rc -eq 1 ]]; then
    pf_state_want_out="State directory: FAIL ($pf_state_want)"
    pf_state_want_summary="Preflight: FAIL (1 blocker(s) found above)"
  else
    pf_state_want_out="Existing setup: $pf_state_want_setup"
    pf_state_want_summary="Preflight: PASS (ready to run lightXDM installer)"
  fi
  if [[ $pf_state_rc -ne $pf_state_want_rc || $pf_state_js_rc -ne $pf_state_want_rc || -s "$preflight_dir/js_state.err" ||
    "$pf_state_out" != *"$pf_state_want_out"* || "$pf_state_out" != *"$pf_state_want_summary"* ||
    "$pf_state_out$pf_state_js" == *"unreadable"* ||
    ( -z "$pf_state_want" && "$pf_state_out" == *"State directory"* ) ||
    ( -z "$pf_state_want_home" && "$pf_state_out" == *"Home directory: FAIL"* ) ]] ||
    ! JSON_OUT="$pf_state_js" WANT_RC="$pf_state_want_rc" WANT="$pf_state_want" WANT_SETUP="$pf_state_want_setup" \
      WANT_HOME="$pf_state_want_home" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
fail = os.environ["WANT_RC"] == "1"
assert d["ready"] is (not fail) and d["blockers"] == (1 if fail else 0), d
rows = lambda name: [(c["status"], c["detail"]) for c in d["checks"] if c["name"] == name]
want, setup, home = os.environ["WANT"], os.environ["WANT_SETUP"], os.environ["WANT_HOME"]
assert rows("State directory") == ([("fail", want)] if want else []), d["checks"]
assert rows("Existing setup") == ([("info", setup)] if setup else []), d["checks"]
home_rows = rows("Home directory")
if home:
    assert len(home_rows) == 1 and home_rows[0][0] == "fail" and home_rows[0][1].startswith(home), d["checks"]
else:
    assert all(status != "fail" for status, _ in home_rows), d["checks"]
PY
  then
    preflight_ok=0
    preflight_report+=" [state path $pf_state_label: rc=$pf_state_rc/$pf_state_js_rc out=$pf_state_out json=$pf_state_js err=$(<"$preflight_dir/js_state.err")]"
  fi
done
chmod 0755 "$pf_state_ro_dir" "$pf_state_nox_dir" "$pf_state_badhome_parent"
chmod 0644 "$pf_state_unread_file"

if [[ $preflight_ok -eq 1 ]]; then
  pass "install.sh --preflight validates host readiness, shell hints, and next steps cleanly without sudo or side effects"
else
  fail "install.sh --preflight:$preflight_report"
fi

# preflight_env keeps env -i --preflight off the host's display-manager configs, DM record, owner record and units.
pf_dm_trace_report=""
pf_dm_trace_file="$preflight_dir/dm_isolation.trace"
pf_dm_trace_state="$preflight_dir/missing-dm-state"
for pf_trace_dm in lightdm sddm gdm lxdm; do
  pf_trace_rc=0
  env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="${pf_trace_dm}.service" \
    "${preflight_env[@]}" \
    PS4='+ ' "$preflight_bash" -x "$REPO_ROOT/install.sh" --preflight >/dev/null 2>"$pf_dm_trace_file" || pf_trace_rc=$?
  if [[ $pf_trace_rc -ne 0 ]]; then
    pf_dm_trace_report+=" [$pf_trace_dm: rc=$pf_trace_rc]"
  fi
  # A test of a real path, not a comparison with its name.
  if pf_trace_look="$(grep -Em1 -- '(\[\[( !)? -[a-zA-Z]|stat .*) /etc/(lightxdm|systemd/system)([/ ]|$)' "$pf_dm_trace_file")"; then
    pf_dm_trace_report+=" [$pf_trace_dm: $pf_trace_look]"
  fi
  if [[ "$pf_trace_dm" == lightdm ]]; then
    if ! grep -Fxq -- "+ [[ ! -L $pf_dm_trace_state ]]" "$pf_dm_trace_file" ||
      grep -Fq -- "/etc/lightxdm/disabled-display-managers" "$pf_dm_trace_file"; then
      pf_dm_trace_report+=" [DM_STATE_FILE: expected $pf_dm_trace_state, not /etc/lightxdm/disabled-display-managers]"
    fi
  fi
  case "$pf_trace_dm" in
    lightdm)
      pf_trace_lightdm_dirs=()
      read -r -a pf_trace_lightdm_dirs <<<"$LIGHTDM_CONF_DIRS" || true
      pf_trace_lightdm_dirs_ok=1
      if [[ ${#pf_trace_lightdm_dirs[@]} -gt 0 ]]; then
        for pf_trace_lightdm_dir in "${pf_trace_lightdm_dirs[@]}"; do
          pf_trace_lightdm_dir="${pf_trace_lightdm_dir%/}"
          [[ -n "$pf_trace_lightdm_dir" ]] || pf_trace_lightdm_dir="/"
          grep -Fxq -- "+ [[ ! -L $pf_trace_lightdm_dir ]]" "$pf_dm_trace_file" || pf_trace_lightdm_dirs_ok=0
        done
      else
        pf_trace_lightdm_dirs_ok=0
      fi
      if [[ $pf_trace_lightdm_dirs_ok -ne 1 ]] ||
        grep -Fq -- "/usr/share/lightdm/lightdm.conf.d" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/xdg/lightdm/lightdm.conf.d" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/lightdm/lightdm.conf.d" "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [LIGHTDM_CONF_DIRS: expected $LIGHTDM_CONF_DIRS, not /usr/share/lightdm/lightdm.conf.d, /etc/xdg/lightdm/lightdm.conf.d or /etc/lightdm/lightdm.conf.d]"
      fi
      if ! grep -Fxq -- "+ [[ ! -L $LIGHTDM_CONF ]]" "$pf_dm_trace_file" ||
        grep -Eq -- '(^|[[:space:]=])'\''?/etc/lightdm/lightdm\.conf([[:space:]'\'']|$)' "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [LIGHTDM_CONF: expected $LIGHTDM_CONF, not /etc/lightdm/lightdm.conf]"
      fi
      ;;
    sddm)
      pf_trace_sddm_dirs=()
      read -r -a pf_trace_sddm_dirs <<<"$SDDM_CONF_DIRS" || true
      pf_trace_sddm_dirs_ok=1
      if [[ ${#pf_trace_sddm_dirs[@]} -gt 0 ]]; then
        for pf_trace_sddm_dir in "${pf_trace_sddm_dirs[@]}"; do
          pf_trace_sddm_dir="${pf_trace_sddm_dir%/}"
          [[ -n "$pf_trace_sddm_dir" ]] || pf_trace_sddm_dir="/"
          grep -Fxq -- "+ [[ ! -L $pf_trace_sddm_dir ]]" "$pf_dm_trace_file" || pf_trace_sddm_dirs_ok=0
        done
      else
        pf_trace_sddm_dirs_ok=0
      fi
      if [[ $pf_trace_sddm_dirs_ok -ne 1 ]] ||
        grep -Fq -- "/usr/lib/sddm/sddm.conf.d" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/sddm.conf.d" "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [SDDM_CONF_DIRS: expected $SDDM_CONF_DIRS, not /usr/lib/sddm/sddm.conf.d or /etc/sddm.conf.d]"
      fi
      if ! grep -Fxq -- "+ [[ ! -L $SDDM_CONF ]]" "$pf_dm_trace_file" ||
        grep -Eq -- '(^|[[:space:]=])'\''?/etc/sddm\.conf([[:space:]'\'']|$)' "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [SDDM_CONF: expected $SDDM_CONF, not /etc/sddm.conf]"
      fi
      ;;
    gdm)
      if ! grep -Fxq -- "+ [[ ! -L $GDM_CUSTOM_CONF ]]" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/gdm/custom.conf" "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [GDM_CUSTOM_CONF: expected $GDM_CUSTOM_CONF, not /etc/gdm/custom.conf]"
      fi
      ;;
    lxdm)
      if ! grep -Fxq -- "+ [[ ! -L $LXDM_CONF ]]" "$pf_dm_trace_file" ||
        grep -Fq -- "/etc/lxdm/lxdm.conf" "$pf_dm_trace_file"; then
        pf_dm_trace_report+=" [LXDM_CONF: expected $LXDM_CONF, not /etc/lxdm/lxdm.conf]"
      fi
      ;;
  esac
done
rm -f -- "$pf_dm_trace_file"
if [[ -z "$pf_dm_trace_report" ]]; then
  pass "install.sh --preflight env -i trace stays on fixture display-manager configs and DM record"
else
  fail "install.sh --preflight DM config isolation:$pf_dm_trace_report"
fi

# --preflight blocks on a home symlink that root alone does not control, and through one it does reports what it
# reports for the real directory. The seam makes $preflight_dir stand in for / and its owner for root.
pf_link_report=""
ln -s "$preflight_home" "$preflight_dir/home_link"
chmod 755 "$preflight_dir"
pf_link_real="$(readlink -f "$preflight_home")"
pf_link_top="$(readlink -f "$preflight_dir")"
run_pf_link() {
  env -i HOME="$1" USER=testuser PATH="$preflight_bin" LIGHTXDM_TRUSTED_ROOT="$preflight_dir" \
    PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
    "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" "${@:2}" 2>&1
}
chmod g+w "$preflight_dir"
pf_link_rc=0
pf_link_out="$(run_pf_link "$preflight_dir/home_link" --preflight)" || pf_link_rc=$?
pf_link_js_rc=0
pf_link_js="$(run_pf_link "$preflight_dir/home_link" --preflight --json)" || pf_link_js_rc=$?
chmod g-w "$preflight_dir"
if [[ $pf_link_rc -ne 1 || $pf_link_js_rc -ne 1 || "$pf_link_out" != *"Preflight: FAIL (1 blocker(s)"* ||
  "$pf_link_out" != *"Home directory: FAIL ($preflight_dir/home_link is a symlink to $pf_link_real, and $pf_link_top is writable by group or others;"* ]] ||
  ! JSON_OUT="$pf_link_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False, d
assert [c["status"] for c in d["checks"] if c["name"] == "Home directory"] == ["fail"], d["checks"]
PY
then
  pf_link_report+=" [untrusted rc=$pf_link_rc/$pf_link_js_rc out=$pf_link_out json=$pf_link_js]"
fi
for pf_link_args in "--preflight" "--preflight --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  pf_link_out="$(run_pf_link "$preflight_dir/home_link" $pf_link_args)" || true
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  pf_link_want="$(run_pf_link "$pf_link_real" $pf_link_args)" || true
  if [[ -z "$pf_link_want" || "$pf_link_out" != "$pf_link_want" ]]; then
    pf_link_report+=" [trusted $pf_link_args: out=$pf_link_out want=$pf_link_want]"
  fi
done
rm -f "$preflight_dir/home_link"
if [[ -z "$pf_link_report" ]]; then
  pass "install.sh --preflight blocks on a home symlink root alone does not control and follows one it does"
else
  fail "install.sh --preflight home symlink:$pf_link_report"
fi
# With no seam, /bin -> usr/bin leads outside the user's ownership. In a user namespace the
# ownership check may already fail on an ancestor of /usr/bin.
if [[ $EUID -ne 0 && -L /bin && "$(readlink -f /bin)" == /usr/bin && ! -O /usr/bin ]]; then
  pf_link_problem="/bin is a symlink to /usr/bin, and "
  if [[ "$(stat -c %u /usr/bin)" == 0 ]]; then
    pf_link_problem+="/usr/bin is owned by uid 0, not uid $EUID;"
  fi
  pf_link_rc=0 pf_link_un_rc=0
  pf_link_out="$(timeout 60 env -i HOME=/bin USER=testuser PATH="$preflight_bin" "${preflight_env[@]}" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_link_rc=$?
  pf_link_un="$(timeout 60 env -u TARGET_HOME -u SUDO_USER HOME=/bin USER=testuser bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || pf_link_un_rc=$?
  if [[ $pf_link_rc -eq 1 && $pf_link_un_rc -eq 1 &&
    "$pf_link_out" == *"Home directory: FAIL ($pf_link_problem"* && "$pf_link_un" == *"$pf_link_problem"* ]] &&
    has_home_correction_advice "$pf_link_out" && has_home_correction_advice "$pf_link_un"; then
    pass "install.sh --preflight and uninstall.sh --dry-run refuse HOME=/bin and advise correcting the account's home"
  else
    fail "HOME=/bin: rc=$pf_link_rc/$pf_link_un_rc preflight=$pf_link_out uninstall=$pf_link_un"
  fi
else
  skip "HOME=/bin correction advice (needs a non-root run and /bin -> usr/bin owned by another user)"
fi
# --preflight blocks, with no next step, on a HOME the writers refuse: missing, a regular file, empty or unset. The
# install record stays readable through XDG_STATE_HOME and, with no passwd entry, the login shell is unknown: the
# --update and --setup-shell hints, which refuse that home as well, apply once the Home directory check passes.
pf_home_report=""
pf_home_bin="$preflight_dir/no_passwd_bin" pf_home_state="$preflight_dir/home_state"
mkdir -p "$pf_home_bin" "$pf_home_state/lightxdm"
printf '#!/bin/sh\nexit 2\n' >"$pf_home_bin/getent"
chmod +x "$pf_home_bin/getent"
printf 'de=gnome\nno_packages=0\n' >"$pf_home_state/lightxdm/install-choices"
: >"$preflight_dir/home_file"
run_pf_home() {
  env -i ${pf_home_case:+"$pf_home_case"} USER=testuser PATH="$pf_home_bin:$preflight_bin" XDG_STATE_HOME="$pf_home_state" \
    PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
    "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" "$preflight_bash" ${pf_home_xtrace:+-x} "$REPO_ROOT/install.sh" "$@"
}
for pf_home_case in "HOME=$preflight_dir/missing_home" "HOME=$preflight_dir/home_file" "HOME=" ""; do
  pf_home_want="${pf_home_case#HOME=}"
  pf_home_want="${pf_home_want:-<unset>}"
  pf_home_rc=0
  pf_home_out="$(run_pf_home --preflight 2>&1)" || pf_home_rc=$?
  pf_home_js_rc=0
  pf_home_js="$(run_pf_home --preflight --json 2>&1)" || pf_home_js_rc=$?
  if [[ $pf_home_rc -ne 1 || $pf_home_js_rc -ne 1 || "$pf_home_out" != *"Home directory: FAIL ($pf_home_want)"* ||
    "$pf_home_out" != *"Preflight: FAIL (1 blocker(s)"* || "$pf_home_out" == *"Next step:"* ||
    "$pf_home_out" != *"Login shell: unknown (non-bash users see: $CMD_INSTALL --setup-shell <zsh|fish> once the Home directory check passes (or: $CMD_INSTALL --shell-snippet <zsh|fish>))"* ||
    "$pf_home_out" != *"Existing setup: recorded for gnome — run: $CMD_INSTALL --update --dry-run once the Home directory check passes (or $CMD_INSTALL --status / --doctor)"* ]] ||
    ! JSON_OUT="$pf_home_js" WANT="$pf_home_want" CMD="$CMD_INSTALL" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["blockers"] == 1 and d["next_step"] is None, d
assert [c["detail"] for c in d["checks"] if c["name"] == "Home directory"] == [os.environ["WANT"]], d["checks"]
cmd, wait = os.environ["CMD"], " once the Home directory check passes"
details = {c["name"]: c["detail"] for c in d["checks"]}
assert details["Login shell"] == f"non-bash users see: {cmd} --setup-shell <zsh|fish>{wait} (or: {cmd} --shell-snippet <zsh|fish>)", details
assert details["Existing setup"] == f"recorded for gnome — run: {cmd} --update --dry-run{wait} (or {cmd} --status / --doctor)", details
PY
  then
    pf_home_report+=" [${pf_home_case:-HOME unset}: rc=$pf_home_rc/$pf_home_js_rc out=$pf_home_out json=$pf_home_js]"
  fi
done
# A safe home keeps both hints plain under bash -x too: install.sh traces to its own descriptor, so the Home directory
# check's captured output holds no trace lines.
pf_home_out="$(pf_home_case="HOME=$preflight_home" pf_home_xtrace=1 run_pf_home --preflight 2>/dev/null)" || true
pf_home_js="$(pf_home_case="HOME=$preflight_home" run_pf_home --preflight --json 2>&1)" || true
if [[ "$pf_home_out" != *"Login shell: unknown (non-bash users see: $CMD_INSTALL --setup-shell <zsh|fish> (or: $CMD_INSTALL --shell-snippet <zsh|fish>))"* ||
  "$pf_home_out" != *"Existing setup: recorded for gnome — run: $CMD_INSTALL --update --dry-run (or $CMD_INSTALL --status / --doctor)"* ]] ||
  ! JSON_OUT="$pf_home_js" CMD="$CMD_INSTALL" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
cmd = os.environ["CMD"]
details = {c["name"]: c["detail"] for c in d["checks"]}
assert details["Login shell"] == f"non-bash users see: {cmd} --setup-shell <zsh|fish> (or: {cmd} --shell-snippet <zsh|fish>)", details
assert details["Existing setup"] == f"recorded for gnome — run: {cmd} --update --dry-run (or {cmd} --status / --doctor)", details
PY
then
  pf_home_report+=" [safe home: out=$pf_home_out json=$pf_home_js]"
fi
# Named with two trailing slashes, a home link root alone does not control fails the Home directory check, while the
# shell hook checks, which strip one slash, accept it: the --setup-shell hint for a missing or an outdated zsh hook
# waits as well, and stays plain once the link is trusted (run_pf_link's seam, as in the home symlink test above).
pf_home_hooks="$preflight_dir/slash_home"
mkdir -p "$pf_home_hooks"
ln -s "$pf_home_hooks" "$preflight_dir/slash_link"
for pf_home_hook in missing outdated; do
  pf_home_want="Login shell: WARN (/usr/bin/zsh does not read ~/.bash_profile — run: $CMD_INSTALL --setup-shell zsh (or: $CMD_INSTALL --shell-snippet zsh >> ~/.zprofile))"
  if [[ "$pf_home_hook" == outdated ]]; then
    printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'exec startx' '# <<< lightXDM TTY1 auto-start <<<' >"$pf_home_hooks/.zprofile"
    pf_home_want="Login shell: WARN (/usr/bin/zsh — managed TTY1 hook in ~/.zprofile is outdated — update with: $CMD_INSTALL --setup-shell zsh)"
  fi
  chmod g+w "$preflight_dir"
  pf_home_out="$(run_pf_link "$preflight_dir/slash_link//" --preflight)" || true
  chmod g-w "$preflight_dir"
  pf_home_safe="$(run_pf_link "$preflight_dir/slash_link//" --preflight)" || true
  # Every --setup-shell left after dropping the qualified ones is a hint that does not wait.
  pf_home_plain="${pf_home_out//"--setup-shell zsh once the Home directory check passes"/}"
  if [[ "$pf_home_out" != *"Home directory: FAIL ($preflight_dir/slash_link// is a symlink to "* ||
    "$pf_home_out" != *"Login shell: WARN (/usr/bin/zsh "* || "$pf_home_plain" == *--setup-shell* ||
    "$pf_home_safe" != *"$pf_home_want"* || "$pf_home_safe" == *"once the Home directory check passes"* ]]; then
    pf_home_report+=" [untrusted home link// with a $pf_home_hook zsh hook: out=$pf_home_out trusted=$pf_home_safe]"
  fi
done
rm -rf "$preflight_dir/home_file" "$pf_home_bin" "$pf_home_state" "$pf_home_hooks" "$preflight_dir/slash_link"
if [[ -z "$pf_home_report" ]]; then
  pass "install.sh --preflight blocks with no next step on a missing, non-directory, empty or unset HOME, as the writers do, and words its --update and --setup-shell hints for after the Home directory check passes"
else
  fail "install.sh --preflight unsafe HOME:$pf_home_report"
fi

# --preflight warns (or reports info when install-choices records no_keyring=1) when a TTY1 autologin drop-in is active
pf_auto_dir="$preflight_dir/autologin_fixtures"
pf_auto_home_plain="$pf_auto_dir/home_plain"
pf_auto_home_keyring="$pf_auto_dir/home_keyring"
pf_auto_home_nokeyring="$pf_auto_dir/home_nokeyring"
pf_auto_dropin_lxdm="$pf_auto_dir/getty_lxdm.d"
pf_auto_dropin_foreign="$pf_auto_dir/getty_foreign.d"
pf_auto_dropin_reset="$pf_auto_dir/getty_reset.d"
mkdir -p "$pf_auto_home_plain" "$pf_auto_home_keyring/.local/state/lightxdm" "$pf_auto_home_nokeyring/.local/state/lightxdm" \
  "$pf_auto_dropin_lxdm" "$pf_auto_dropin_foreign" "$pf_auto_dropin_reset"
printf 'de=xfce\nno_packages=0\nkeyring=gnome\nno_keyring=0\n' >"$pf_auto_home_keyring/.local/state/lightxdm/install-choices"
printf 'de=xfce\nno_packages=0\nno_keyring=1\n' >"$pf_auto_home_nokeyring/.local/state/lightxdm/install-choices"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$pf_auto_dropin_lxdm/lightxdm-autologin.conf"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$pf_auto_dropin_foreign/autologin.conf"
printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\nExecStart=-/usr/bin/agetty --noclear %%I \$TERM\n" >"$pf_auto_dropin_reset/autologin.conf"

# A foreign keyring rule keeps the ordinary fixture distinct from login_removed below.
printf 'auth optional pam_gnome_keyring.so only_if=fixture\n' >>"$preflight_dir/login"
pf_auto_ok=1
pf_auto_report=""
set +e
pf_auto_lxdm_out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_lxdm_rc=$?
pf_auto_lxdm_js="$(env -i HOME="$pf_auto_home_keyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$pf_auto_dir/js_lxdm.err")"
pf_auto_lxdm_js_rc=$?

pf_auto_foreign_out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_foreign_rc=$?
pf_auto_foreign_js="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$pf_auto_dir/js_foreign.err")"
pf_auto_foreign_js_rc=$?

pf_auto_info_lxdm_out="$(env -i HOME="$pf_auto_home_nokeyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_info_lxdm_rc=$?
pf_auto_info_lxdm_js="$(env -i HOME="$pf_auto_home_nokeyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$pf_auto_dir/js_info_lxdm.err")"
pf_auto_info_lxdm_js_rc=$?

pf_auto_info_foreign_out="$(env -i HOME="$pf_auto_home_nokeyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_info_foreign_rc=$?
pf_auto_info_foreign_js="$(env -i HOME="$pf_auto_home_nokeyring" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$pf_auto_dir/js_info_foreign.err")"
pf_auto_info_foreign_js_rc=$?

pf_auto_reset_out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_reset" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_reset_rc=$?
# A legacy install-choices (no no_keyring= line) whose keyring unlock was removed by hand reports info.
mkdir -p "$pf_auto_dir/home_removed/.local/state/lightxdm"
printf 'de=xfce\nno_packages=0\n' >"$pf_auto_dir/home_removed/.local/state/lightxdm/install-choices"
printf '#%%PAM-1.0\nauth       include      system-local-login\n' >"$pf_auto_dir/login_removed"
pf_auto_removed_out="$(env -i HOME="$pf_auto_dir/home_removed" USER=testuser PATH="$preflight_bin" \
  PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
  "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_foreign" \
  LOGIN_FILE="$pf_auto_dir/login_removed" PAM_KEYRING_STATE="$pf_auto_dir/missing-pam-keyring" \
  "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)"
pf_auto_removed_rc=$?
set -e

if [[ $pf_auto_lxdm_rc -ne 0 ||
  "$pf_auto_lxdm_out" != *"TTY1 autologin: WARN ("*"$pf_auto_dropin_lxdm/lightxdm-autologin.conf"*"sudo $CMD_AUTOLOGIN --disable"* ||
  "$pf_auto_lxdm_out" != *"Preflight: PASS"* ||
  $pf_auto_foreign_rc -ne 0 ||
  "$pf_auto_foreign_out" != *"TTY1 autologin: WARN ("*"$pf_auto_dropin_foreign/autologin.conf"*"sudo rm $pf_auto_dropin_foreign/autologin.conf && sudo systemctl daemon-reload"* ||
  "$pf_auto_foreign_out" != *"Preflight: PASS"* ||
  $pf_auto_info_lxdm_rc -ne 0 ||
  "$pf_auto_info_lxdm_out" == *"TTY1 autologin: WARN"* ||
  "$pf_auto_info_lxdm_out" != *"TTY1 autologin: "*"$pf_auto_dropin_lxdm/lightxdm-autologin.conf"*"sudo $CMD_AUTOLOGIN --disable"* ||
  $pf_auto_info_foreign_rc -ne 0 ||
  "$pf_auto_info_foreign_out" == *"TTY1 autologin: WARN"* ||
  "$pf_auto_info_foreign_out" != *"TTY1 autologin: "*"$pf_auto_dropin_foreign/autologin.conf"*"sudo rm $pf_auto_dropin_foreign/autologin.conf && sudo systemctl daemon-reload"* ||
  $pf_auto_reset_rc -ne 0 ||
  "$pf_auto_reset_out" == *"TTY1 autologin"* ||
  $pf_auto_removed_rc -ne 0 ||
  "$pf_auto_removed_out" == *"TTY1 autologin: WARN"* ||
  "$pf_auto_removed_out" != *"TTY1 autologin: "*"$pf_auto_dropin_foreign/autologin.conf"* ||
  $pf_auto_lxdm_js_rc -ne 0 || -s "$pf_auto_dir/js_lxdm.err" ||
  $pf_auto_foreign_js_rc -ne 0 || -s "$pf_auto_dir/js_foreign.err" ||
  $pf_auto_info_lxdm_js_rc -ne 0 || -s "$pf_auto_dir/js_info_lxdm.err" ||
  $pf_auto_info_foreign_js_rc -ne 0 || -s "$pf_auto_dir/js_info_foreign.err" ]] ||
  ! LXDM_JSON="$pf_auto_lxdm_js" FOREIGN_JSON="$pf_auto_foreign_js" \
    INFO_LXDM_JSON="$pf_auto_info_lxdm_js" INFO_FOREIGN_JSON="$pf_auto_info_foreign_js" \
    LXDM_FILE="$pf_auto_dropin_lxdm/lightxdm-autologin.conf" \
    FOREIGN_FILE="$pf_auto_dropin_foreign/autologin.conf" \
    EXP_CMD="$CMD_AUTOLOGIN" \
    PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
lxdm = json.loads(os.environ["LXDM_JSON"])
foreign = json.loads(os.environ["FOREIGN_JSON"])
info_lxdm = json.loads(os.environ["INFO_LXDM_JSON"])
info_foreign = json.loads(os.environ["INFO_FOREIGN_JSON"])
lxdm_file = os.environ["LXDM_FILE"]
foreign_file = os.environ["FOREIGN_FILE"]
exp_cmd = os.environ["EXP_CMD"]

assert lxdm["ready"] is True and lxdm["status"] == "warn" and lxdm["warnings"] == 1, lxdm
lxdm_chk = {c["name"]: c for c in lxdm["checks"]}["TTY1 autologin"]
assert lxdm_chk["status"] == "warn" and lxdm_file in lxdm_chk["detail"] and f"sudo {exp_cmd} --disable" in lxdm_chk["detail"], lxdm_chk

assert foreign["ready"] is True and foreign["status"] == "warn" and foreign["warnings"] == 1, foreign
for_chk = {c["name"]: c for c in foreign["checks"]}["TTY1 autologin"]
assert for_chk["status"] == "warn" and foreign_file in for_chk["detail"] and f"sudo rm {foreign_file} && sudo systemctl daemon-reload" in for_chk["detail"], for_chk

assert info_lxdm["ready"] is True and info_lxdm["status"] == "pass" and info_lxdm["warnings"] == 0, info_lxdm
info_lxdm_chk = {c["name"]: c for c in info_lxdm["checks"]}["TTY1 autologin"]
assert info_lxdm_chk["status"] == "info" and lxdm_file in info_lxdm_chk["detail"] and f"sudo {exp_cmd} --disable" in info_lxdm_chk["detail"], info_lxdm_chk

assert info_foreign["ready"] is True and info_foreign["status"] == "pass" and info_foreign["warnings"] == 0, info_foreign
info_for_chk = {c["name"]: c for c in info_foreign["checks"]}["TTY1 autologin"]
assert info_for_chk["status"] == "info" and foreign_file in info_for_chk["detail"] and f"sudo rm {foreign_file} && sudo systemctl daemon-reload" in info_for_chk["detail"], info_for_chk
PY
then
  pf_auto_ok=0
  pf_auto_report+=" [lxdm=$pf_auto_lxdm_rc:$pf_auto_lxdm_out | foreign=$pf_auto_foreign_rc:$pf_auto_foreign_out | info_lxdm=$pf_auto_info_lxdm_rc:$pf_auto_info_lxdm_out | info_foreign=$pf_auto_info_foreign_rc:$pf_auto_info_foreign_out | reset=$pf_auto_reset_rc:$pf_auto_reset_out | removed=$pf_auto_removed_rc:$pf_auto_removed_out]"
fi

if [[ $pf_auto_ok -eq 1 ]]; then
  pass "install.sh --preflight warns (or reports info with no_keyring=1) when a lightXDM or foreign TTY1 autologin drop-in is active"
else
  fail "install.sh --preflight autologin drop-in check:$pf_auto_report"
fi

# The owner's install can add the missing X11 packages. A home-only install needs them first.
pf_second_x11_case() (
  local owner="$preflight_dir/x11-owner" bin="$preflight_dir/second-x11-bin" stage out rc want
  mkdir -p "$bin"
  cp -a "$preflight_bin/." "$bin/"
  rm -f "$bin/startx" "$bin/X" "$bin/Xorg"
  printf '%s\n' "$((EUID + 1))" >"$owner"
  for stage in startx server ready; do
    case "$stage" in
      startx) want="Missing command: startx" ;;
      server) ln -s "$bin/bash" "$bin/startx"; want="X server not found" ;;
      ready) ln -s "$bin/bash" "$bin/Xorg"; want="" ;;
    esac
    rc=0
    out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$bin" \
      PREFLIGHT_PKG=xfce4-session "${preflight_env[@]}" MACHINE_OWNER_FILE="$owner" \
      "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || rc=$?
    if [[ -n "$want" ]]; then
      [[ $rc -eq 1 && "$out" == *"X11: FAIL ($want"* && "$out" != *"Next step:"* ]] || {
        printf '%s: rc=%s\n%s\n' "$stage" "$rc" "$out"
        return 1
      }
    else
      [[ $rc -eq 0 && "$out" == *"Next step:"*"--dry-run --de xfce"* ]] || {
        printf '%s: rc=%s\n%s\n' "$stage" "$rc" "$out"
        return 1
      }
    fi
  done
)
if pf_x11_out="$(pf_second_x11_case 2>&1)"; then
  pass "preflight checks startx and the X server before suggesting a home-only X11 install"
else
  fail "preflight home-only X11 install ($pf_x11_out)"
fi

# Without startx a second account can still choose a Wayland desktop, and an unfinished switch decides what is checked.
pf_second_wayland_case() (
  local owner="$preflight_dir/x11-owner" bin="$preflight_dir/second-wayland-bin" home="$preflight_dir/second-wayland-home"
  local sessions="$preflight_dir/second-wayland-sessions" saved pending pkgs want_rc want next change out rc row
  mkdir -p "$bin" "$home/.local/state/lightxdm" "$sessions"
  cp -a "$preflight_bin/." "$bin/"
  rm -f "$bin/startx" "$bin/X" "$bin/Xorg"
  printf '%s\n' "$((EUID + 1))" >"$owner"
  # saved desktop | unfinished install | installed packages | status | the X11 row | the next step | what changes first
  for row in "||xfce4-session budgie-desktop|0|X11: WARN (Missing command: startx|--guided" \
    "xfce||xfce4-session plasma-desktop|0|X11: WARN (Missing command: startx|--guided" \
    "xfce|plasma|xfce4-session|0||--de plasma" \
    "plasma|xfce|xfce4-session|1|X11: FAIL (Missing command: startx|" \
    "|xfce||1|X11: FAIL (Missing command: startx|" \
    "xfce||xfce4-session|0|X11: WARN (Missing command: startx|--guided|a ready Sway session" \
    "xfce||xfce4-session|1|X11: WARN (Missing command: startx||another blocker"; do
    IFS='|' read -r saved pending pkgs want_rc want next change <<<"$row"
    case "$change" in
      *Sway*)
        printf '[Desktop Entry]\nName=Sway\nExec=sway\n' >"$sessions/sway.desktop"
        cp "$bin/sudo" "$bin/sway"
        ;;
      *blocker) rm -f "$bin/sudo" ;;
    esac
    rm -f "$home/.local/state/lightxdm"/*
    [[ -z "$saved" ]] || printf 'de=%s\nno_packages=0\n' "$saved" >"$home/.local/state/lightxdm/install-choices"
    [[ -z "$pending" ]] || printf 'de=%s\nupdate=0\nstarted=1700000000\n' "$pending" >"$home/.local/state/lightxdm/install-pending"
    rc=0
    out="$(env -i HOME="$home" USER=testuser PATH="$bin" PREFLIGHT_PKG="$pkgs" "${preflight_env[@]}" \
      MACHINE_OWNER_FILE="$owner" WAYLAND_SESSIONS_DIR="$sessions" \
      "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || rc=$?
    [[ $rc -eq $want_rc && ( -n "$want" && "$out" == *"$want"* || -z "$want" && "$out" != *"X11: "* ) &&
      ( -n "$next" && "$out" == *"Next step: "*"$next"* || -z "$next" && "$out" != *"Next step:"* ) ]] || {
      printf '%s: rc=%s\n%s\n' "$row" "$rc" "$out"
      return 1
    }
  done
  # --guided stops at a blocker, so the menu proves that there is none.
  rm -f "$home/.local/state/lightxdm"/* "$sessions/sway.desktop"
  cp "$preflight_bin/sudo" "$bin/"
  rc=0
  out="$(env -i HOME="$home" USER=testuser PATH="$bin" PREFLIGHT_PKG="xfce4-session budgie-desktop" "${preflight_env[@]}" \
    MACHINE_OWNER_FILE="$owner" "$preflight_bash" "$REPO_ROOT/install.sh" --guided --dry-run 2>&1 <<<q)" || rc=$?
  [[ $rc -eq 0 && "$out" == *"budgie (detected built-in desktop)"* ]] || {
    printf 'guided: rc=%s\n%s\n' "$rc" "$out"
    return 1
  }
)
if pf_x11_out="$(pf_second_wayland_case 2>&1)"; then
  pass "preflight without startx leaves a second account its Wayland desktops and checks the desktop of an unfinished install"
else
  fail "preflight home-only Wayland choice ($pf_x11_out)"
fi

# A second account cannot change the owner's autologin: the row is information and names no command.
pf_auto_second_case() (
  local owner="$pf_auto_dir/second-owner-uid" kind dropin want out js rc jrc
  printf '%s\n' "$((EUID + 1))" >"$owner"
  chmod 755 "$pf_auto_dir"
  chmod 644 "$owner"
  mkdir -p "$pf_auto_home_plain/.local/bin"
  ln -s "$preflight_bin/bash" "$pf_auto_home_plain/.local/bin/startx"
  ln -s "$preflight_bin/bash" "$pf_auto_home_plain/.local/bin/Xorg"
  trap 'rm -rf -- "$pf_auto_home_plain/.local/bin"' EXIT
  for kind in lxdm foreign; do
    dropin="$pf_auto_dir/getty_$kind.d"
    want="enabled"
    [[ "$kind" == foreign ]] || want="enabled for testuser ($dropin/lightxdm-autologin.conf)"
    want+=". This install leaves it as it is; only the machine login owner can change it."
    rc=0 jrc=0
    out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
      PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
      "${preflight_env[@]}" MACHINE_OWNER_FILE="$owner" AUTOLOGIN_DROPIN_DIR="$dropin" \
      "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || rc=$?
    js="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
      PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
      "${preflight_env[@]}" MACHINE_OWNER_FILE="$owner" AUTOLOGIN_DROPIN_DIR="$dropin" \
      "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>&1)" || jrc=$?
    if [[ $rc -ne 0 || $jrc -ne 0 || $'\n'"$out"$'\n' != *$'\n'"TTY1 autologin: $want"$'\n'* ||
      "$out$js" == *"--disable"* || "$out$js" == *"sudo rm"* ]] ||
      ! JSON_OUT="$js" WANT="$want" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
row = {c["name"]: c for c in d["checks"]}["TTY1 autologin"]
assert row["status"] == "info" and row["detail"] == os.environ["WANT"], row
PY
    then
      echo "$kind: rc=$rc/$jrc out=$out json=$js"
      return 1
    fi
  done
)
if pf_auto_second_out="$(pf_auto_second_case 2>&1)"; then
  pass "install.sh --preflight tells a second account that the owner's TTY1 autologin stays as it is, without a command"
else
  fail "install.sh --preflight owner's autologin for a second account ($pf_auto_second_out)"
fi

pf_auto_later="$pf_auto_dropin_lxdm/zz-later.conf"
for pf_auto_login in password autologin; do
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty %%I\n' >"$pf_auto_later"
  [[ $pf_auto_login != autologin ]] || cp "$pf_auto_dropin_foreign/autologin.conf" "$pf_auto_later"
  pf_auto_rc=0
  pf_auto_out="$(env -i HOME="$pf_auto_home_plain" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM= \
    "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" AUTOLOGIN_DROPIN_DIR="$pf_auto_dropin_lxdm" \
    "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1)" || pf_auto_rc=$?
  if [[ $pf_auto_rc -eq 0 && ( ( $pf_auto_login == password && "$pf_auto_out" != *"TTY1 autologin"* ) ||
    ( $pf_auto_login == autologin && "$pf_auto_out" == *"TTY1 autologin: WARN ("*"enabled by $pf_auto_later"* ) ) ]]; then
    pass "install.sh --preflight follows the later ExecStart ($pf_auto_login)"
  else
    fail "install.sh --preflight later ExecStart ($pf_auto_login) (rc=$pf_auto_rc out=$pf_auto_out)"
  fi
done

# --preflight and --preflight --json report an enabled display manager's autologin only when it matches the current user,
# reading only regular, non-symlink, readable files in the configured order without sudo.
pf_dm_autologin_case() (
  local root="$preflight_dir/dm_autologin_fixtures"
  local sddm_dir="$root/sddm.conf.d" sddm_dir2="$root/sddm2.conf.d" sddm_file="$root/sddm.conf"
  local lightdm_dir="$root/lightdm.conf.d" lightdm_dir2="$root/lightdm2.conf.d"
  local lightdm_file="$root/lightdm.conf" gdm_file="$root/custom.conf" lxdm_file="$root/lxdm.conf"
  local out="" js="" rc=0 jrc=0 err="" home_only=0
  rm -rf "$root"
  mkdir -p "$sddm_dir" "$sddm_dir2" "$lightdm_dir" "$lightdm_dir2"
  : >"$preflight_log"
  preflight_env+=(MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE")

  run_pf_dm() {
    local mode="$1" dm="$2"
    shift 2
    if [[ "$mode" == json ]]; then
      env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
        PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="$dm" \
        "${preflight_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$root/json.err"
    else
      env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
        PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="$dm" \
        "${preflight_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1
    fi
  }

  assert_dm_match() {
    local label="$1" dm="$2" want_detail="" want_managers=""
    shift 2
    if [[ $home_only -eq 1 ]]; then
      want_detail="$dm logs testuser in without a password. TTY1 login stays unchanged."
      want_managers="$dm enabled. This install changes home files only and leaves shared login settings unchanged."
    else
      want_detail="$dm logs testuser in without a password; to keep that on TTY1: $CMD_INSTALL --de <id> --no-keyring --autologin (the keyring will not unlock by itself); the default password login unlocks it"
      want_managers="$dm enabled (install will disable cleanly; uninstall restores)"
    fi
    rc=0 jrc=0
    out="$(run_pf_dm prose "${dm}.service" "$@")" || rc=$?
    js="$(run_pf_dm json "${dm}.service" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != *"Display managers: $want_managers"* || "$out" != *"Display manager autologin: $want_detail"* ||
      "$out" != *"Preflight: PASS"* ||
      ( $home_only -eq 1 && ( "$out$js" == *"install will disable"* || "$out$js" == *"--autologin"* ||
        "$out" != *"Display manager session: $dm starts xfce — suggested --de xfce"* ) ) ]] ||
      ! JSON_OUT="$js" WANT_DM="$dm" WANT_DETAIL="$want_detail" WANT_MANAGERS="$want_managers" HOME_ONLY="$home_only" \
        PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
dm = os.environ["WANT_DM"]
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["enabled_display_managers"] == [dm], d
assert d["display_manager_autologin"] == {"display_manager": dm, "user": "testuser"}, d
checks = {c["name"]: c for c in d["checks"]}
chk = checks["Display manager autologin"]
assert chk["status"] == "info" and chk["detail"] == os.environ["WANT_DETAIL"], chk
managers = checks["Display managers"]
assert managers["status"] == "info" and managers["detail"].startswith(os.environ["WANT_MANAGERS"]), managers
if os.environ["HOME_ONLY"] == "1":
    assert d["blockers"] == 0 and "--dry-run --de xfce" in d["next_step"], d
    assert d["display_manager_session"] == {"display_manager": dm, "id": "xfce", "entry": None}, d
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  assert_dm_none() {
    local label="$1" dm_unit="$2"
    shift 2
    rc=0 jrc=0
    out="$(run_pf_dm prose "$dm_unit" "$@")" || rc=$?
    js="$(run_pf_dm json "$dm_unit" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" == *"Display manager autologin"* || "$out" == *"Permission denied"* || "$out" != *"Preflight: PASS"* ]] ||
      ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["display_manager_autologin"] is None, d
assert all(c["name"] != "Display manager autologin" for c in d["checks"]), d["checks"]
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  # 1. The owner and a possible first install can both take over the matching SDDM login.
  printf '[Autologin]\nUser=testuser\nSession=xfce.desktop\n' >"$sddm_dir/autologin.conf"
  local -a sddm_env=(SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf")
  assert_dm_match "sddm-current-user" sddm "${sddm_env[@]}" || return 1
  assert_dm_match "sddm-first-install" sddm "${sddm_env[@]}" MACHINE_OWNER_FILE="$root/fresh/owner-uid" || return 1

  # Secondary accounts and unowned existing installs keep the session match without a handover.
  cp "$STUB_BIN/"{startx,X} "$preflight_bin/"
  trap 'rm -f -- "$preflight_bin/"{startx,X}' EXIT
  local owner="$root/owner-uid" record="$root/disabled-display-managers"
  printf '%s\n' "$((EUID + 1))" >"$owner"
  chmod 755 "$root"
  chmod 644 "$owner"
  sddm_env+=(MACHINE_OWNER_FILE="$owner" DM_STATE_FILE="$record")
  home_only=1 assert_dm_match "sddm-secondary" sddm "${sddm_env[@]}" || return 1
  printf 'bad name\n' >"$record"
  home_only=1 assert_dm_match "sddm-secondary-invalid-record" sddm "${sddm_env[@]}" || return 1
  if [[ "$out" != *"invalid unit name"* || "$js" != *"invalid unit name"* ||
    -e "$root/fresh" || -n "$(ls -A "$preflight_home")" || "$(<"$owner")" != "$((EUID + 1))" || "$(<"$record")" != "bad name" ]]; then
    echo "secondary handover report or preview side effects: out=$out json=$js"
    return 1
  fi
  rm -f "$record"
  mkdir "$record"
  home_only=1 assert_dm_match "sddm-secondary-dir-record" sddm "${sddm_env[@]}" || return 1
  if [[ "$out" != *"A handover would fail because $record is a directory, so lightXDM cannot save rollback records."* ||
    -e "$root/fresh" || -n "$(ls -A "$preflight_home")" || "$(<"$owner")" != "$((EUID + 1))" || ! -d "$record" || -L "$record" ]] ||
    ! JSON_OUT="$js" RECORD_PATH="$record" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
want = f"A handover would fail because {os.environ['RECORD_PATH']} is a directory, so lightXDM cannot save rollback records."
assert checks["Display managers"]["status"] == "info", checks["Display managers"]
assert want in checks["Display managers"]["detail"], checks["Display managers"]
PY
  then
    echo "secondary directory handover report or preview side effects: out=$out json=$js"
    return 1
  fi
  rmdir "$record"
  printf 'bad name\n' >"$record"
  rc=0
  out="$(run_pf_dm prose sddm.service "${sddm_env[@]}" HOME="$root/missing-home")" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Home directory: FAIL"* || "$out" != *"Preflight: FAIL (1 blocker(s)"* ||
    "$out" == *"Next step:"* || -s "$preflight_log" ]]; then
    echo "secondary missing home failed: rc=$rc out=$out"
    return 1
  fi
  home_only=1 assert_dm_match "sddm-unowned-existing" sddm "${sddm_env[@]}" MACHINE_OWNER_FILE="$root/unassigned" || return 1

  # 2. SDDM DM not enabled -> file is not read and dm_autologin_user is not called.
  assert_dm_none "sddm-not-enabled" "" SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  assert_dm_none "sddm-other-dm-enabled" lightdm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  local trace_file="$root/no_dm.trace"
  env -i HOME="$preflight_home" USER=testuser PATH="$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM="" \
    "${preflight_env[@]}" SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" \
    PS4='+ ' "$preflight_bash" -x "$REPO_ROOT/install.sh" --preflight >/dev/null 2>"$trace_file" || return 1
  if grep -Fq 'dm_autologin_user' "$trace_file"; then
    echo "sddm-not-enabled trace unexpectedly called dm_autologin_user"
    return 1
  fi

  # 3. Another user's name -> no row, JSON null, no leak of other username.
  printf '[Autologin]\nUser=otheruser\n' >"$sddm_dir/autologin.conf"
  assert_dm_none "sddm-other-user" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  if [[ "$out" == *"otheruser"* || "$js" == *"otheruser"* ]]; then
    echo "sddm-other-user leaked username: out=$out json=$js"
    return 1
  fi

  # 4. SDDM last-value-wins across lexical drop-ins, multiple conf dirs, and sddm.conf (plus empty clear & section isolation).
  rm -f "$sddm_dir"/*.conf "$sddm_dir2"/*.conf "$sddm_file"
  printf '[Autologin]\nUser=otheruser\n' >"$sddm_dir/10-first.conf"
  printf '[Autologin]\nUser=testuser\n' >"$sddm_dir/20-second.conf"
  printf '[Theme]\nCurrent=breeze\nUser=wronguser\n' >"$sddm_file"
  assert_dm_match "sddm-lexical-last-wins" sddm SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$sddm_file" || return 1

  printf '[Autologin]\nUser=otheruser\n' >"$sddm_dir2/05-override.conf"
  assert_dm_none "sddm-second-dir-wins" sddm.service SDDM_CONF_DIRS="$sddm_dir $sddm_dir2" SDDM_CONF="$sddm_file" || return 1

  printf '[Autologin]\nUser=testuser' >"$sddm_file"
  assert_dm_match "sddm-conf-overrides-dirs" sddm SDDM_CONF_DIRS="$sddm_dir $sddm_dir2" SDDM_CONF="$sddm_file" || return 1

  printf '[Autologin]\nUser=\n' >"$sddm_file"
  assert_dm_none "sddm-empty-clears" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$sddm_file" || return 1

  rm -f "$sddm_dir"/*.conf "$sddm_file"
  printf '[Autologin]\nUser=otheruser\nUser=testuser\n[Theme]\nUser=wronguser\n' >"$sddm_dir/10-multi.conf"
  assert_dm_match "sddm-same-file-last-wins" sddm SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  # 5. Symlinked file, symlinked dir, unreadable file, and malformed config -> no row and no error.
  local real_src="$root/real-autologin.conf" sym_dir="$root/sym_sddm.conf.d"
  printf '[Autologin]\nUser=testuser\n' >"$real_src"
  rm -f "$sddm_dir"/*.conf
  ln -s "$real_src" "$sddm_dir/autologin.conf"
  assert_dm_none "sddm-symlink-dropin" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  rm -f "$sddm_dir/autologin.conf"

  ln -s "$real_src" "$root/sddm-link.conf"
  assert_dm_none "sddm-symlink-conf" sddm.service SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$root/sddm-link.conf" || return 1

  mkdir -p "$root/real-dir"
  printf '[Autologin]\nUser=testuser\n' >"$root/real-dir/autologin.conf"
  ln -s "$root/real-dir" "$sym_dir"
  assert_dm_none "sddm-symlink-dir" sddm.service SDDM_CONF_DIRS="$sym_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  assert_dm_none "sddm-symlink-dir-slash" sddm.service SDDM_CONF_DIRS="$sym_dir/" SDDM_CONF="$root/no-sddm.conf" || return 1

  if [[ $EUID -ne 0 ]]; then
    printf '[Autologin]\nUser=testuser\n' >"$sddm_dir/unreadable.conf"
    chmod 000 "$sddm_dir/unreadable.conf"
    assert_dm_none "sddm-unreadable-dropin" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || {
      chmod 600 "$sddm_dir/unreadable.conf"
      return 1
    }
    chmod 600 "$sddm_dir/unreadable.conf"
    rm -f "$sddm_dir/unreadable.conf"

    printf '[Autologin]\nUser=testuser\n' >"$sddm_file"
    chmod 000 "$sddm_file"
    assert_dm_none "sddm-unreadable-conf" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$sddm_file" || {
      chmod 600 "$sddm_file"
      return 1
    }
    chmod 600 "$sddm_file"
    rm -f "$sddm_file"
  fi

  printf '[Autologin\nUser=testuser\n' >"$sddm_dir/malformed.conf"
  assert_dm_none "sddm-malformed-section" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  printf '[Autologin]\nUser=testuser;evil\n' >"$sddm_dir/malformed.conf"
  assert_dm_none "sddm-malformed-user" sddm.service SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  # 6. LightDM ([Seat:*] and [SeatDefaults], ignoring autologin-user-timeout and comments).
  printf '[Seat:*]\n#autologin-user=otheruser\nautologin-user=testuser\nautologin-user-timeout=0\n' >"$lightdm_file"
  assert_dm_match "lightdm-seat-star" lightdm LIGHTDM_CONF="$lightdm_file" || return 1
  printf '[SeatDefaults]\nautologin-user = testuser\n' >"$lightdm_file"
  assert_dm_match "lightdm-seat-defaults" lightdm LIGHTDM_CONF="$lightdm_file" || return 1
  printf '[Seat:*]\n#autologin-user=testuser\n' >"$lightdm_file"
  assert_dm_none "lightdm-commented" lightdm.service LIGHTDM_CONF="$lightdm_file" || return 1

  # 6b. LightDM drop-ins, lightdm.conf override, [Seat:seat0] precedence, and symlink safety.
  printf '[Seat:*]\nautologin-user=testuser\n' >"$lightdm_dir/50-autologin.conf"
  assert_dm_match "lightdm-dropin-only" lightdm LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  rm -f "$lightdm_dir"/*.conf "$lightdm_dir2"/*.conf
  printf '[Seat:*]\nautologin-user=otheruser\n' >"$lightdm_dir/10-first.conf"
  printf '[Seat:*]\nautologin-user=testuser\n' >"$lightdm_dir/20-second.conf"
  assert_dm_match "lightdm-dropin-lexical" lightdm LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=otheruser\n' >"$lightdm_dir2/05-override.conf"
  assert_dm_none "lightdm-second-dir-wins" lightdm.service LIGHTDM_CONF_DIRS="$lightdm_dir $lightdm_dir2" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=testuser\n' >"$lightdm_file"
  assert_dm_match "lightdm-conf-overrides-dropin" lightdm LIGHTDM_CONF_DIRS="$lightdm_dir $lightdm_dir2" LIGHTDM_CONF="$lightdm_file" || return 1

  rm -f "$lightdm_dir"/*.conf "$lightdm_dir2"/*.conf
  printf '[Seat:*]\nautologin-user=testuser\n' >"$lightdm_dir/50-autologin.conf"
  printf '[Seat:*]\nautologin-user=otheruser\n' >"$lightdm_file"
  assert_dm_none "lightdm-conf-overrides-dropin-other" lightdm.service LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=otheruser\n[Seat:seat0]\nautologin-user=testuser\n' >"$lightdm_file"
  assert_dm_match "lightdm-seat0-overrides-seat-star" lightdm LIGHTDM_CONF="$lightdm_file" || return 1

  rm -f "$lightdm_dir"/*.conf
  printf '[Seat:seat0]\nautologin-user=testuser\n' >"$lightdm_dir/50-seat0.conf"
  printf '[Seat:*]\nautologin-user=otheruser\n' >"$lightdm_file"
  assert_dm_match "lightdm-dropin-seat0-overrides-conf-seat-star" lightdm LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\n[Seat:seat0]\nautologin-user=otheruser\n' >"$lightdm_file"
  assert_dm_none "lightdm-seat0-overrides-seat-star-other" lightdm.service LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\n[Seat:seat0]\nautologin-user=\n' >"$lightdm_file"
  assert_dm_none "lightdm-seat0-empty-clears-seat-star" lightdm.service LIGHTDM_CONF="$lightdm_file" || return 1

  local real_lightdm_dir="$root/real-lightdm-dir" sym_lightdm_dir="$root/sym_lightdm.conf.d"
  mkdir -p "$real_lightdm_dir"
  printf '[Seat:*]\nautologin-user=testuser\n' >"$real_lightdm_dir/50-autologin.conf"
  ln -s "$real_lightdm_dir" "$sym_lightdm_dir"
  assert_dm_none "lightdm-symlink-dir" lightdm.service LIGHTDM_CONF_DIRS="$sym_lightdm_dir" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1
  assert_dm_none "lightdm-symlink-dir-slash" lightdm.service LIGHTDM_CONF_DIRS="$sym_lightdm_dir/" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  rm -f "$lightdm_dir"/*.conf
  ln -s "$real_lightdm_dir/50-autologin.conf" "$lightdm_dir/50-autologin.conf"
  assert_dm_none "lightdm-symlink-dropin" lightdm.service LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1
  rm -f "$lightdm_dir/50-autologin.conf"

  # 6c. LightDM default drop-in search order (/usr/share < /usr/local/share < /etc/xdg < /etc/lightdm) under a fixture root.
  local dm_cf_body="" dm_cf_prefix="\${LIGHTDM_CONF_DIRS:-" default_lightdm_dirs="" default_dir default_dirs_arg=""
  local -a default_lightdm_arr=() prefixed_lightdm_dirs=()
  local local_root="$root/lightdm_default_root"
  mkdir -p \
    "$local_root/usr/share/lightdm/lightdm.conf.d" \
    "$local_root/usr/local/share/lightdm/lightdm.conf.d" \
    "$local_root/etc/xdg/lightdm/lightdm.conf.d" \
    "$local_root/etc/lightdm/lightdm.conf.d"
  dm_cf_body="$(declare -f _dm_config_files)"
  if [[ "$dm_cf_body" == *"$dm_cf_prefix"*'}'* ]]; then
    default_lightdm_dirs="${dm_cf_body#*"$dm_cf_prefix"}"
    default_lightdm_dirs="${default_lightdm_dirs%%\}*}"
  fi
  if [[ -z "$default_lightdm_dirs" ]]; then
    echo "lightdm-default-dirs: could not read default LIGHTDM_CONF_DIRS from _dm_config_files"
    return 1
  fi
  read -r -a default_lightdm_arr <<<"$default_lightdm_dirs"
  for default_dir in "${default_lightdm_arr[@]}"; do
    prefixed_lightdm_dirs+=("${local_root}${default_dir}")
  done
  default_dirs_arg="${prefixed_lightdm_dirs[*]}"

  printf '[Seat:*]\nautologin-user=testuser\n' >"$local_root/usr/local/share/lightdm/lightdm.conf.d/50-autologin.conf"
  assert_dm_match "lightdm-usr-local-share-dropin" lightdm \
    LIGHTDM_CONF_DIRS="$default_dirs_arg" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=otheruser\n' >"$local_root/usr/share/lightdm/lightdm.conf.d/50-autologin.conf"
  assert_dm_match "lightdm-usr-local-share-overrides-usr-share" lightdm \
    LIGHTDM_CONF_DIRS="$default_dirs_arg" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=otheruser\n' >"$local_root/etc/xdg/lightdm/lightdm.conf.d/50-autologin.conf"
  assert_dm_none "lightdm-etc-xdg-overrides-usr-local-share" lightdm.service \
    LIGHTDM_CONF_DIRS="$default_dirs_arg" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  printf '[Seat:*]\nautologin-user=testuser\n' >"$local_root/etc/lightdm/lightdm.conf.d/50-autologin.conf"
  assert_dm_match "lightdm-etc-lightdm-overrides-etc-xdg" lightdm \
    LIGHTDM_CONF_DIRS="$default_dirs_arg" LIGHTDM_CONF="$root/no-lightdm.conf" || return 1

  # 7. GDM ([daemon] AutomaticLoginEnable=true/True/1 + AutomaticLogin=, either order; false/0/missing ignored).
  printf '[daemon]\nAutomaticLoginEnable=True\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_match "gdm-enabled" gdm GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLogin=testuser\nAutomaticLoginEnable=true\n' >"$gdm_file"
  assert_dm_match "gdm-reverse-order" gdm GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLoginEnable=false\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_none "gdm-disabled" gdm.service GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_none "gdm-missing-enable" gdm.service GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLoginEnable=1\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_match "gdm-enabled-numeric-1" gdm GDM_CUSTOM_CONF="$gdm_file" || return 1
  printf '[daemon]\nAutomaticLoginEnable=0\nAutomaticLogin=testuser\n' >"$gdm_file"
  assert_dm_none "gdm-disabled-numeric-0" gdm.service GDM_CUSTOM_CONF="$gdm_file" || return 1

  # 8. LXDM ([base] autologin=, ignoring comments).
  printf '[base]\n# autologin=otheruser\nautologin=testuser\n' >"$lxdm_file"
  assert_dm_match "lxdm-enabled" lxdm LXDM_CONF="$lxdm_file" || return 1
  printf '[base]\n# autologin=testuser\n' >"$lxdm_file"
  assert_dm_none "lxdm-commented" lxdm.service LXDM_CONF="$lxdm_file" || return 1
)
if pf_dm_auto_out="$(pf_dm_autologin_case 2>&1)"; then
  pass "install.sh --preflight and --preflight --json match the current user's display-manager autologin and limit handover advice to shared installs"
else
  fail "install.sh --preflight display-manager autologin: $pf_dm_auto_out"
fi

# --preflight and --preflight --json prefer an enabled display manager's default/autologin session
# (or user-owned regular ~/.dmrc fallback) when it maps to a detected desktop or ready custom session.
pf_dm_session_case() (
  local root="$preflight_dir/dm_session_fixtures"
  local home="$root/home" bin="$root/bin" sess="$root/sess"
  local sddm_dir="$root/sddm.conf.d" sddm_file="$root/sddm.conf"
  local lightdm_dir="$root/lightdm.conf.d" lightdm_file="$root/lightdm.conf" gdm_file="$root/custom.conf" lxdm_file="$root/lxdm.conf"
  local dm_state="$root/disabled-display-managers"
  local out="" js="" rc=0 jrc=0 err="" want_detail=""
  rm -rf "$root"
  mkdir -p "$home" "$bin" "$sddm_dir" "$root/empty-sddm.d" "$lightdm_dir" "$root/empty-lightdm.d" \
    "$root/empty_sess/usr/share/xsessions" \
    "$root/empty_sess/usr/share/wayland-sessions" \
    "$sess/usr/share/wayland-sessions" "$sess/usr/share/xsessions" "$sess/usr/bin"
  : >"$preflight_log"

  cat >"$bin/pacman" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-T" ]; then
  # Like pacman, name each package that is not there.
  rc=0
  shift 2
  for name in "$@"; do
    case " ${PREFLIGHT_PKGS:-} " in
      *" $name "*) ;;
      *) echo "$name"; rc=127 ;;
    esac
  done
  exit $rc
fi
exit 1
EOF
  printf '#!/bin/sh\nexit 0\n' >"$bin/startx"
  chmod +x "$bin/pacman" "$bin/startx"

  printf '#!/bin/sh\nexit 0\n' >"$sess/usr/bin/fake-alpha"
  printf '#!/bin/sh\nexit 0\n' >"$sess/usr/bin/fake-hyprland"
  chmod +x "$sess/usr/bin/fake-alpha" "$sess/usr/bin/fake-hyprland"
  printf '%s\n' '[Desktop Entry]' 'Name=Alpha WM' 'Exec=/usr/bin/fake-alpha' \
    >"$sess/usr/share/wayland-sessions/alpha.desktop"
  printf '%s\n' '[Desktop Entry]' 'Name=Hyprland' 'Exec=/usr/bin/fake-hyprland' \
    >"$sess/usr/share/wayland-sessions/hyprland.desktop"

  run_pf_sess() {
    local mode="$1" dm="$2" pkgs="$3"
    shift 3
    local -a base_env=(
      HOME="$home" USER=testuser PATH="$bin:$preflight_bin"
      PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKGS="$pkgs" PREFLIGHT_DM="$dm"
      "${preflight_env[@]}"
      DM_STATE_FILE="$dm_state"
      SESSION_ROOT="$root/empty_sess"
      SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$root/no-sddm.conf"
      LIGHTDM_CONF_DIRS="$root/empty-lightdm.d" LIGHTDM_CONF="$root/no-lightdm.conf"
      GDM_CUSTOM_CONF="$root/no-gdm.conf"
      LXDM_CONF="$root/no-lxdm.conf"
    )
    if [[ "$mode" == json ]]; then
      env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$root/json.err"
    else
      env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1
    fi
  }

  assert_dm_sess_builtin() {
    local label="$1" dm="$2" want_id="$3" pkgs="$4"
    shift 4
    want_detail="$dm starts $want_id — suggested --de $want_id"
    rc=0 jrc=0
    out="$(run_pf_sess prose "${dm}.service" "$pkgs" "$@")" || rc=$?
    js="$(run_pf_sess json "${dm}.service" "$pkgs" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != *"Display manager session: $want_detail"* ||
      "$out" != *"Next step: $CMD_INSTALL --dry-run --de $want_id"* ||
      "$out" != *"Preflight: PASS"* ]] ||
      ! JSON_OUT="$js" WANT_DM="$dm" WANT_ID="$want_id" WANT_DETAIL="$want_detail" \
        PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
dm, want_id = os.environ["WANT_DM"], os.environ["WANT_ID"]
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["enabled_display_managers"] == [dm], d
assert d["display_manager_session"] == {"display_manager": dm, "id": want_id, "entry": None}, d
assert f"--dry-run --de {want_id}" in (d["next_step"] or ""), d
chk = {c["name"]: c for c in d["checks"]}["Display manager session"]
assert chk["status"] == "info" and chk["detail"] == os.environ["WANT_DETAIL"], chk
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  assert_dm_sess_none() {
    local label="$1" dm_unit="$2" pkgs="$3" want_default="$4"
    shift 4
    rc=0 jrc=0
    out="$(run_pf_sess prose "$dm_unit" "$pkgs" "$@")" || rc=$?
    js="$(run_pf_sess json "$dm_unit" "$pkgs" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" == *"Display manager session"* || "$out" == *"Permission denied"* ||
      "$out" != *"Next step: $CMD_INSTALL --dry-run --de $want_default"* ||
      "$out" != *"Preflight: PASS"* ]] ||
      ! JSON_OUT="$js" WANT_DEFAULT="$want_default" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["display_manager_session"] is None, d
assert f"--dry-run --de {os.environ['WANT_DEFAULT']}" in (d["next_step"] or ""), d
assert all(c["name"] != "Display manager session" for c in d["checks"]), d["checks"]
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  # 1. SDDM Session=i3.desktop with plasma+i3 detected -> next_step names --de i3, row present, JSON set.
  printf '[Autologin]\nSession=i3.desktop\n' >"$sddm_dir/autologin.conf"
  assert_dm_sess_builtin "sddm-i3-over-plasma" sddm i3 "plasma-desktop i3-wm" \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  # 2. LightDM user-session, autologin-session gated on autologin-user, and [SeatDefaults].
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-user-session-i3" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\nautologin-session=i3-with-shmlog.desktop\nuser-session=plasmawayland.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-autologin-session-beats-user" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-session=plasmawayland.desktop\nuser-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-autologin-session-without-user-uses-user-session" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_none "lightdm-autologin-session-without-user-no-user-session" lightdm.service "plasma-desktop i3-wm" plasma \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[SeatDefaults]\nuser-session=LXDE.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seatdefaults-lxde" lightdm lxde "plasma-desktop lxde-common" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  # 2b. LightDM drop-ins, lightdm.conf override, [Seat:seat0] precedence, and symlinked drop-in dir.
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_dir/50-session.conf"
  assert_dm_sess_builtin "lightdm-dropin-user-session-i3" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF_DIRS="$lightdm_dir" || return 1

  printf '[Seat:*]\nuser-session=plasmawayland.desktop\n' >"$lightdm_dir/50-session.conf"
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-conf-overrides-dropin-session" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF_DIRS="$lightdm_dir" LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nuser-session=plasmawayland.desktop\n[Seat:seat0]\nuser-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seat0-user-session-overrides-star" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\nautologin-session=plasmawayland.desktop\n[Seat:seat0]\nautologin-session=i3.desktop\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seat0-autologin-session-overrides-star" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\nautologin-session=plasmawayland.desktop\nuser-session=i3.desktop\n[Seat:seat0]\nautologin-session=\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seat0-empty-autologin-falls-back-user" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  printf '[Seat:*]\nautologin-user=testuser\nautologin-session=plasmawayland.desktop\nuser-session=i3.desktop\n[Seat:seat0]\nautologin-user=\n' >"$lightdm_file"
  assert_dm_sess_builtin "lightdm-seat0-cleared-autologin-user-uses-user-session" lightdm i3 "plasma-desktop i3-wm" \
    LIGHTDM_CONF="$lightdm_file" || return 1

  mkdir -p "$root/real-lightdm-sess.d"
  printf '[Seat:*]\nuser-session=i3.desktop\n' >"$root/real-lightdm-sess.d/50-session.conf"
  ln -s "$root/real-lightdm-sess.d" "$root/sym-lightdm-sess.d"
  assert_dm_sess_none "lightdm-symlink-dir-session" lightdm.service "plasma-desktop i3-wm" plasma \
    LIGHTDM_CONF_DIRS="$root/sym-lightdm-sess.d" || return 1

  # 3. Direct mapping table check across all built-in stems and non-portable rejections.
  local pair raw_stem want_id got_id="" got_entry=""
  local -a _CUSTOM_SESSION_ENTRIES=()
  for pair in \
    plasma:plasma plasmax11:plasma plasmawayland.desktop:plasma \
    gnome:gnome gnome-xorg:gnome gnome-wayland.desktop:gnome \
    budgie-desktop.desktop:budgie budgie:budgie \
    LXDE.desktop:lxde lxde:lxde \
    cinnamon:cinnamon cinnamon2d.desktop:cinnamon \
    i3:i3 i3-with-shmlog.desktop:i3 \
    xfce.desktop:xfce lxqt:lxqt mate.desktop:mate; do
    raw_stem="${pair%%:*}"
    want_id="${pair#*:}"
    printf '[Autologin]\nSession=%s\n' "$raw_stem" >"$sddm_file"
    if ! HOME="$home" SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$sddm_file" \
      dm_default_session sddm got_id got_entry || [[ "$got_id" != "$want_id" || -n "$got_entry" ]]; then
      echo "mapping failed for $raw_stem: got_id=$got_id want_id=$want_id got_entry=$got_entry"
      return 1
    fi
  done
  for raw_stem in 'i3;evil' '../i3' '/usr/share/xsessions/i3.desktop' '-i3' '.desktop' 'unknown-wm.desktop'; do
    printf '[Autologin]\nSession=%s\n' "$raw_stem" >"$sddm_file"
    if HOME="$home" SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$sddm_file" \
      dm_default_session sddm got_id got_entry; then
      echo "expected rejection for $raw_stem, got id=$got_id entry=$got_entry"
      return 1
    fi
  done
  rm -f "$sddm_file"

  # 4. GDM and LXDM contribute only through a user-owned regular ~/.dmrc (not GDM_CUSTOM_CONF/LXDM_CONF).
  printf '[Desktop]\nSession=i3.desktop\n' >"$gdm_file"
  printf '[Desktop]\nSession=i3.desktop\n' >"$lxdm_file"
  assert_dm_sess_none "gdm-ignores-custom-conf" gdm.service "plasma-desktop i3-wm" plasma \
    GDM_CUSTOM_CONF="$gdm_file" || return 1
  assert_dm_sess_none "lxdm-ignores-lxdm-conf" lxdm.service "plasma-desktop i3-wm" plasma \
    LXDM_CONF="$lxdm_file" || return 1

  printf '[Desktop]\nSession=i3.desktop\n' >"$home/.dmrc"
  assert_dm_sess_builtin "gdm-dmrc-fallback" gdm i3 "plasma-desktop i3-wm" \
    GDM_CUSTOM_CONF="$gdm_file" || return 1
  assert_dm_sess_builtin "lxdm-dmrc-fallback" lxdm i3 "plasma-desktop i3-wm" \
    LXDM_CONF="$lxdm_file" || return 1
  rm -f "$home/.dmrc"

  # 5. Ready custom session match (both alone with another custom session and alongside built-in plasma).
  local hypr_entry="$sess/usr/share/wayland-sessions/hyprland.desktop"
  printf '[Autologin]\nSession=hyprland.desktop\n' >"$sddm_dir/autologin.conf"
  local custom_pkgs
  for custom_pkgs in "" "plasma-desktop"; do
    rc=0 jrc=0
    out="$(run_pf_sess prose sddm.service "$custom_pkgs" \
      SESSION_ROOT="$sess" SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf")" || rc=$?
    js="$(run_pf_sess json sddm.service "$custom_pkgs" \
      SESSION_ROOT="$sess" SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != *"Display manager session: sddm starts hyprland — suggested --install-session $hypr_entry --wayland"* ||
      "$out" != *"Next step: $CMD_INSTALL --install-session $hypr_entry --wayland --dry-run"* ]] ||
      ! JSON_OUT="$js" WANT_ENTRY="$hypr_entry" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
entry = os.environ["WANT_ENTRY"]
assert d["ready"] is True and d["status"] == "pass" and d["warnings"] == 0, d
assert d["display_manager_session"] == {"display_manager": "sddm", "id": "hyprland", "entry": entry}, d
assert f"--install-session {entry} --wayland --dry-run" in (d["next_step"] or ""), d
chk = {c["name"]: c for c in d["checks"]}["Display manager session"]
assert chk["status"] == "info" and entry in chk["detail"], chk
PY
    then
      echo "sddm-custom-hyprland (pkgs='$custom_pkgs') failed: rc=$rc/$jrc err=$err out=$out json=$js"
      return 1
    fi
  done

  # 6. Unknown session, un-detected built-in, symlinked ~/.dmrc, symlinked/unreadable DM config, non-enabled DM.
  printf '[Autologin]\nSession=unknown-wm.desktop\n' >"$sddm_dir/autologin.conf"
  assert_dm_sess_none "sddm-unknown-session" sddm.service "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  printf '[Autologin]\nSession=xfce.desktop\n' >"$sddm_dir/autologin.conf"
  assert_dm_sess_none "sddm-uninstalled-builtin" sddm.service "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  printf '[Desktop]\nSession=i3.desktop\n' >"$root/real-dmrc"
  ln -s "$root/real-dmrc" "$home/.dmrc"
  assert_dm_sess_none "symlinked-dmrc-gdm" gdm.service "plasma-desktop i3-wm" plasma || return 1
  assert_dm_sess_none "symlinked-dmrc-sddm" sddm.service "plasma-desktop i3-wm" plasma || return 1
  rm -f "$home/.dmrc"

  rm -f "$sddm_dir"/*.conf
  printf '[Autologin]\nSession=i3.desktop\n' >"$root/real-sddm-sess.conf"
  ln -s "$root/real-sddm-sess.conf" "$sddm_dir/autologin.conf"
  assert_dm_sess_none "sddm-symlink-session-conf" sddm.service "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  rm -f "$sddm_dir/autologin.conf"

  if [[ $EUID -ne 0 ]]; then
    printf '[Seat:*]\nuser-session=i3.desktop\n' >"$lightdm_file"
    chmod 000 "$lightdm_file"
    assert_dm_sess_none "lightdm-unreadable-conf" lightdm.service "plasma-desktop i3-wm" plasma \
      LIGHTDM_CONF="$lightdm_file" || {
      chmod 600 "$lightdm_file"
      return 1
    }
    chmod 600 "$lightdm_file"
  fi

  printf '[Autologin]\nSession=i3.desktop\n' >"$sddm_dir/autologin.conf"
  printf '[Desktop]\nSession=i3.desktop\n' >"$home/.dmrc"
  assert_dm_sess_none "non-enabled-dm-none" "" "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1
  rm -f "$home/.dmrc"
  assert_dm_sess_none "non-enabled-dm-other" lightdm.service "plasma-desktop i3-wm" plasma \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" || return 1

  # Trace check: with no enabled DM, neither dm_autologin_user nor dm_default_session is called.
  local trace_file="$root/no_dm_sess.trace"
  env -i HOME="$home" USER=testuser PATH="$bin:$preflight_bin" \
    PREFLIGHT_SHELL=/bin/bash PREFLIGHT_PKGS="plasma-desktop i3-wm" PREFLIGHT_DM="" \
    "${preflight_env[@]}" DM_STATE_FILE="$dm_state" SESSION_ROOT="$root/empty_sess" \
    SDDM_CONF_DIRS="$sddm_dir" SDDM_CONF="$root/no-sddm.conf" \
    LIGHTDM_CONF_DIRS="$root/empty-lightdm.d" LIGHTDM_CONF="$root/no-lightdm.conf" \
    GDM_CUSTOM_CONF="$root/no-gdm.conf" LXDM_CONF="$root/no-lxdm.conf" \
    PS4='+ ' "$preflight_bash" -x "$REPO_ROOT/install.sh" --preflight >/dev/null 2>"$trace_file" || return 1
  if grep -Eq 'dm_autologin_user|dm_default_session' "$trace_file"; then
    echo "no-dm trace unexpectedly called dm_autologin_user or dm_default_session"
    return 1
  fi
)
if pf_dm_sess_out="$(pf_dm_session_case 2>&1)"; then
  pass "install.sh --preflight and --preflight --json prefer enabled display-manager default session (built-in, custom, ~/.dmrc fallback, safety checks)"
else
  fail "install.sh --preflight display-manager session: $pf_dm_sess_out"
fi

# --preflight (prose and --json) and --guided name the unfinished install (with saved choices,
# replacing --update when install-pending differs, or without saved choices for an unfinished
# first install) and stay byte-identical with no marker, update=1, same-desktop, invalid, or symlink.
pf_install_pending_case() (
  local root="$preflight_dir/install_pending_fixtures"
  local home="$root/home" state="$root/state" bin="$root/bin" sess="$root/sess" sddm_dir="$root/sddm.conf.d"
  local choices="$state/lightxdm/install-choices" pending="$state/lightxdm/install-pending"
  local hypr_entry="$sess/usr/share/wayland-sessions/hyprland.desktop"
  local out="" js="" guided_out="" base_out="" base_js="" base_guided=""
  local rc=0 jrc=0 grc=0 err="" want_existing="" want_next="" pending_before=""
  rm -rf "$root"
  mkdir -p "$home" "$state/lightxdm" "$bin" "$sddm_dir" "$root/empty-sddm.d" "$root/empty-lightdm.d" \
    "$root/empty_sess/usr/share/xsessions" "$root/empty_sess/usr/share/wayland-sessions" \
    "$sess/usr/share/wayland-sessions" "$sess/usr/share/xsessions" "$sess/usr/bin"
  : >"$preflight_log"

  cat >"$bin/pacman" <<'EOF'
#!/bin/sh
if [ "${1:-}" = "-T" ]; then
  # Like pacman, name each package that is not there.
  rc=0
  shift 2
  for name in "$@"; do
    case " ${PREFLIGHT_PKGS:-} " in
      *" $name "*) ;;
      *) echo "$name"; rc=127 ;;
    esac
  done
  exit $rc
fi
exit 1
EOF
  printf '#!/bin/sh\nexit 0\n' >"$bin/startx"
  chmod +x "$bin/pacman" "$bin/startx"

  printf '#!/bin/sh\nexit 0\n' >"$sess/usr/bin/fake-hyprland"
  chmod +x "$sess/usr/bin/fake-hyprland"
  printf '%s\n' '[Desktop Entry]' 'Name=Hyprland' 'Exec=/usr/bin/fake-hyprland' >"$hypr_entry"
  printf '[Autologin]\nSession=hyprland.desktop\n' >"$sddm_dir/autologin.conf"

  run_pf_pend() {
    local mode="$1" pkgs="$2" shell_path="$3" dm="$4"
    shift 4
    local -a base_env=(
      HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin:$preflight_bin"
      PREFLIGHT_SHELL="$shell_path" PREFLIGHT_PKGS="$pkgs" PREFLIGHT_DM="$dm"
      "${preflight_env[@]}" MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE"
      SESSION_ROOT="$root/empty_sess"
      SDDM_CONF_DIRS="$root/empty-sddm.d" SDDM_CONF="$root/no-sddm.conf"
      LIGHTDM_CONF_DIRS="$root/empty-lightdm.d" LIGHTDM_CONF="$root/no-lightdm.conf"
      GDM_CUSTOM_CONF="$root/no-gdm.conf"
      LXDM_CONF="$root/no-lxdm.conf"
    )
    if [[ "$mode" == json ]]; then
      env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight --json 2>"$root/json.err"
    elif [[ "$mode" == guided ]]; then
      printf 'q\n' | env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --guided --dry-run 2>&1
    else
      env -i "${base_env[@]}" "$@" \
        "$preflight_bash" "$REPO_ROOT/install.sh" --preflight 2>&1
    fi
  }

  assert_pf_pend() {
    local label="$1" pkgs="$2" shell_path="$3" dm="$4" want_ex="$5" want_nx="$6"
    shift 6
    pending_before="$(<"$pending")"
    rc=0 jrc=0
    out="$(run_pf_pend prose "$pkgs" "$shell_path" "$dm" "$@")" || rc=$?
    js="$(run_pf_pend json "$pkgs" "$shell_path" "$dm" "$@")" || jrc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
      ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
      "$out" != *"Existing setup: $want_ex"* ||
      "$out" != *"Next step: $want_nx"* ||
      "$out" == *"--update --dry-run"* ||
      "$out" != *"Preflight: PASS"* ]] ||
      ! JSON_OUT="$js" WANT_EX="$want_ex" WANT_NX="$want_nx" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
raw = os.environ["JSON_OUT"]
assert "--update --dry-run" not in raw, raw
d = json.loads(raw)
assert d["ready"] is True, d
assert d["next_step"] == os.environ["WANT_NX"], (d["next_step"], os.environ["WANT_NX"])
chk = {c["name"]: c for c in d["checks"]}["Existing setup"]
assert chk == {"name": "Existing setup", "status": "info", "detail": os.environ["WANT_EX"]}, chk
PY
    then
      echo "$label failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
      return 1
    fi
  }

  # 1. Baseline with saved de=xfce and no install-pending marker.
  printf 'de=xfce\nno_packages=1\n' >"$choices"
  rc=0 jrc=0 grc=0
  base_out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
  base_js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
  base_guided="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  err="$(cat "$root/json.err" 2>/dev/null || true)"
  if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
    "$base_out" != *"Existing setup: recorded for xfce — run: $CMD_INSTALL --update --dry-run (or $CMD_INSTALL --status / --doctor)"* ||
    "$base_out" != *"Next step: $CMD_INSTALL --update --dry-run   (or $CMD_INSTALL --dry-run --de xfce)"* ||
    "$base_guided" != *"Note: existing lightXDM setup detected for xfce (press 'q' to quit and use the command in the \"Existing setup\" line above instead)."* ]]; then
    echo "baseline failed: rc=$rc/$jrc/$grc err=$err out=$base_out guided=$base_guided"
    return 1
  fi

  # 2. Built-in pending de=i3 (update=0) vs saved de=xfce (no_packages=1) across all three next_step branches, hook_flag, and --guided.
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_existing="an install for de=i3 did not finish (saved: de=xfce) — finish: $CMD_INSTALL --de i3 --dry-run $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --dry-run"
  assert_pf_pend "builtin-detected-xfce" "xfce4-session" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --dry-run --de xfce)" MACHINE_OWNER_FILE="$root/fresh/owner-uid" || return 1
  assert_pf_pend "builtin-detected-i3" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de xfce --no-packages --dry-run)" || return 1
  assert_pf_pend "builtin-detected-zsh" "xfce4-session" /usr/bin/zsh "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run --setup-shell zsh   (or $CMD_INSTALL --dry-run --de xfce --setup-shell zsh)" || return 1
  assert_pf_pend "builtin-no-detected-bash" "" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --list-sessions)" || return 1
  assert_pf_pend "builtin-no-detected-zsh" "" /usr/bin/zsh "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run --setup-shell zsh   (or $CMD_INSTALL --list-sessions)" || return 1
  assert_pf_pend "builtin-dm-custom-bash" "xfce4-session" /bin/bash "sddm.service" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --install-session $hypr_entry --wayland --dry-run)" \
    SESSION_ROOT="$sess" SDDM_CONF_DIRS="$sddm_dir" || return 1
  assert_pf_pend "builtin-dm-custom-zsh" "xfce4-session" /usr/bin/zsh "sddm.service" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run --setup-shell zsh   (or $CMD_INSTALL --install-session $hypr_entry --wayland --dry-run --setup-shell zsh)" \
    SESSION_ROOT="$sess" SDDM_CONF_DIRS="$sddm_dir" || return 1

  pending_before="$(<"$pending")"
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" || ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
    "$guided_out" != *"Note: an install for de=i3 did not finish (saved: de=xfce); press 'q' to quit and finish: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages."* ||
    "$guided_out" == *"--update"* ]]; then
    echo "guided builtin-pending failed: rc=$grc sudo=$(cat "$preflight_log") out=$guided_out"
    return 1
  fi

  # 3. Custom pending de=sway (update=0) vs built-in saved de=xfce (no_packages=1): finish uses install_de_command for sway, keep preserves xfce's saved flags.
  printf 'de=sway\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_existing="an install for de=sway did not finish (saved: de=xfce) — finish: $CMD_INSTALL --no-packages --de sway --dry-run $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --dry-run"
  assert_pf_pend "custom-detected-xfce" "xfce4-session" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --no-packages --de sway --dry-run   (or $CMD_INSTALL --dry-run --de xfce)" || return 1
  assert_pf_pend "custom-no-detected" "" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --no-packages --de sway --dry-run   (or $CMD_INSTALL --list-sessions)" || return 1
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" || ! -f "$pending" ||
    "$guided_out" != *"Note: an install for de=sway did not finish (saved: de=xfce); press 'q' to quit and finish: $CMD_INSTALL --no-packages --de sway $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages."* ||
    "$guided_out" == *"--update"* ]]; then
    echo "guided custom-pending failed: rc=$grc out=$guided_out"
    return 1
  fi

  # 4. Built-in pending de=i3 (update=0) vs custom saved de=sway (no_packages=1) keeps saved_install_args order.
  printf 'de=sway\nno_packages=1\n' >"$choices"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_existing="an install for de=i3 did not finish (saved: de=sway) — finish: $CMD_INSTALL --de i3 --dry-run $pending_note, or keep de=sway: $CMD_INSTALL --de sway --no-packages --dry-run"
  assert_pf_pend "custom-saved-detected-i3" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de sway --no-packages --dry-run)" || return 1

  # 4b. Saved --no-keyring, no-flags built-in, and custom keyring=kwallet (without no_packages=1) propagate to --preflight and --guided.
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  want_existing="an install for de=i3 did not finish (saved: de=xfce) — finish: $CMD_INSTALL --de i3 --dry-run $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring --dry-run"
  assert_pf_pend "builtin-saved-no-keyring" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de xfce --no-packages --no-keyring --dry-run)" || return 1
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" ||
    "$guided_out" != *"Note: an install for de=i3 did not finish (saved: de=xfce); press 'q' to quit and finish: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring."* ]]; then
    echo "guided no-keyring failed: rc=$grc out=$guided_out"
    return 1
  fi

  printf 'de=xfce\n' >"$choices"
  want_existing="an install for de=i3 did not finish (saved: de=xfce) — finish: $CMD_INSTALL --de i3 --dry-run $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --dry-run"
  assert_pf_pend "builtin-saved-no-flags" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de xfce --dry-run)" || return 1
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" ||
    "$guided_out" != *"Note: an install for de=i3 did not finish (saved: de=xfce); press 'q' to quit and finish: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce."* ]]; then
    echo "guided no-flags failed: rc=$grc out=$guided_out"
    return 1
  fi

  printf 'de=sway\nkeyring=kwallet\n' >"$choices"
  want_existing="an install for de=i3 did not finish (saved: de=sway) — finish: $CMD_INSTALL --de i3 --dry-run $pending_note, or keep de=sway: $CMD_INSTALL --de sway --no-packages --keyring kwallet --dry-run"
  assert_pf_pend "custom-saved-kwallet" "i3-wm" /bin/bash "" "$want_existing" \
    "$CMD_INSTALL --de i3 --dry-run   (or $CMD_INSTALL --de sway --no-packages --keyring kwallet --dry-run)" || return 1
  grc=0
  guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  if [[ $grc -ne 0 || -s "$preflight_log" ||
    "$guided_out" != *"Note: an install for de=i3 did not finish (saved: de=sway); press 'q' to quit and finish: $CMD_INSTALL --de i3 $pending_note, or keep de=sway: $CMD_INSTALL --de sway --no-packages --keyring kwallet."* ]]; then
    echo "guided custom-kwallet failed: rc=$grc out=$guided_out"
    return 1
  fi
  printf 'de=xfce\nno_packages=1\n' >"$choices"

  # 5. update=1 pending, same-desktop pending, and symlinked pending stay byte-identical to baseline.
  local unchanged_case=""
  for unchanged_case in update1 same_de symlink; do
    rm -f -- "$pending"
    case "$unchanged_case" in
      update1) printf 'de=i3\nupdate=1\nstarted=1700000001\n' >"$pending" ;;
      same_de) printf 'de=xfce\nupdate=0\nstarted=1700000002\n' >"$pending" ;;
      symlink)
        printf 'de=i3\nupdate=0\nstarted=1700000003\n' >"$root/outside_pending"
        ln -s "$root/outside_pending" "$pending"
        ;;
    esac
    rc=0 jrc=0 grc=0
    out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
    js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
    guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != "$base_out" || "$js" != "$base_js" || "$guided_out" != "$base_guided" ]]; then
      echo "unchanged-$unchanged_case drifted: rc=$rc/$jrc/$grc err=$err out=[$out] want=[$base_out] js=[$js] want_js=[$base_js] guided=[$guided_out] want_guided=[$base_guided]"
      return 1
    fi
  done

  # 6. Baseline with no install-choices and no install-pending marker.
  rm -f -- "$choices" "$pending"
  local noc_out="" noc_js="" noc_guided="" noc_next="$CMD_INSTALL --dry-run --de xfce   (or $CMD_INSTALL)"
  rc=0 jrc=0 grc=0
  noc_out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
  noc_js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
  noc_guided="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
  err="$(cat "$root/json.err" 2>/dev/null || true)"
  if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
    "$noc_out" == *"Existing setup:"* ||
    "$noc_out" != *"Next step: $noc_next"* ||
    "$noc_out" != *"Preflight: PASS"* ||
    "$noc_guided" == *"did not finish"* ]] ||
    ! JSON_OUT="$noc_js" WANT_NX="$noc_next" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["blockers"] == 0 and d["warnings"] == 0, d
assert d["next_step"] == os.environ["WANT_NX"], (d["next_step"], os.environ["WANT_NX"])
assert all(c["name"] != "Existing setup" for c in d["checks"]), d["checks"]
PY
  then
    echo "no-choices baseline failed: rc=$rc/$jrc/$grc err=$err out=$noc_out json=$noc_js guided=$noc_guided"
    return 1
  fi

  assert_pf_first_pend() {
    local label="$1" want_ex="$2" want_note="$3"
    pending_before="$(<"$pending")"
    rc=0 jrc=0 grc=0
    out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
    js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
    guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
      ! -f "$pending" || "$(<"$pending")" != "$pending_before" ||
      "$out" != *"Existing setup: $want_ex"* ||
      "$out" == *"choices file present"* ||
      "$out" != *"Next step: $noc_next"* ||
      "$out" != *"Preflight: PASS"* ||
      "$guided_out" != *"--- lightXDM Guided Onboarding ---"*"Note: $want_note"*"Step 1 — Select a desktop or custom session:"* ]] ||
      ! JSON_OUT="$js" WANT_EX="$want_ex" WANT_NX="$noc_next" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is True and d["status"] == "pass" and d["blockers"] == 0 and d["warnings"] == 0, d
assert d["next_step"] == os.environ["WANT_NX"], (d["next_step"], os.environ["WANT_NX"])
rows = [c for c in d["checks"] if c["name"] == "Existing setup"]
assert rows == [{"name": "Existing setup", "status": "info", "detail": os.environ["WANT_EX"]}], rows
PY
    then
      echo "$label failed: rc=$rc/$jrc/$grc err=$err sudo=$(cat "$preflight_log") out=$out json=$js guided=$guided_out"
      return 1
    fi
  }

  # 7. Unfinished first install (update=0) with no install-choices (built-in and custom ids) and with no-de install-choices.
  printf 'de=i3\nupdate=0\nstarted=1700000010\n' >"$pending"
  assert_pf_first_pend "first-builtin" \
    "an install for de=i3 did not finish — finish: $CMD_INSTALL --de i3 --dry-run $pending_note" \
    "an install for de=i3 did not finish; press 'q' to quit and finish: $CMD_INSTALL --de i3 $pending_note." || return 1

  printf 'de=sway\nupdate=0\nstarted=1700000011\n' >"$pending"
  assert_pf_first_pend "first-custom" \
    "an install for de=sway did not finish — finish: $CMD_INSTALL --no-packages --de sway --dry-run $pending_note" \
    "an install for de=sway did not finish; press 'q' to quit and finish: $CMD_INSTALL --no-packages --de sway $pending_note." || return 1

  printf 'no_packages=1\n' >"$choices"
  printf 'de=i3\nupdate=0\nstarted=1700000012\n' >"$pending"
  assert_pf_first_pend "first-no-de-choices" \
    "an install for de=i3 did not finish — finish: $CMD_INSTALL --de i3 --dry-run $pending_note" \
    "an install for de=i3 did not finish; press 'q' to quit and finish: $CMD_INSTALL --de i3 $pending_note." || return 1
  rm -f -- "$choices"

  # 8. Unsafe HOME appends home_wait; unwritable state dir (choices_path_ok=0) suppresses the Existing setup row.
  want_existing="an install for de=i3 did not finish — finish: $CMD_INSTALL --de i3 --dry-run $pending_note once the Home directory check passes"
  rc=0 jrc=0
  out="$(run_pf_pend prose "xfce4-session" /bin/bash "" HOME="$root/missing_home")" || rc=$?
  js="$(run_pf_pend json "xfce4-session" /bin/bash "" HOME="$root/missing_home")" || jrc=$?
  err="$(cat "$root/json.err" 2>/dev/null || true)"
  if [[ $rc -ne 1 || $jrc -ne 1 || -n "$err" || -s "$preflight_log" ||
    "$out" != *"Existing setup: $want_existing"* ]] ||
    ! JSON_OUT="$js" WANT_EX="$want_existing" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["blockers"] == 1 and d["warnings"] == 0, d
rows = [c for c in d["checks"] if c["name"] == "Existing setup"]
assert rows == [{"name": "Existing setup", "status": "info", "detail": os.environ["WANT_EX"]}], rows
PY
  then
    echo "first-unsafe-home failed: rc=$rc/$jrc err=$err out=$out json=$js"
    return 1
  fi

  if [[ $EUID -ne 0 ]]; then
    chmod 0500 "$state/lightxdm"
    rc=0 jrc=0
    out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
    js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
    chmod 0755 "$state/lightxdm"
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 1 || $jrc -ne 1 || -n "$err" || -s "$preflight_log" ||
      "$out" != *"State directory: FAIL"* || "$out" == *"Existing setup:"* ]] ||
      ! JSON_OUT="$js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["ready"] is False and d["blockers"] == 1 and d["warnings"] == 0, d
assert any(c["name"] == "State directory" and c["status"] == "fail" for c in d["checks"]), d["checks"]
assert all(c["name"] != "Existing setup" for c in d["checks"]), d["checks"]
PY
    then
      echo "first-unwritable-state failed: rc=$rc/$jrc err=$err out=$out json=$js"
      return 1
    fi
  fi

  # 8b. Symlinked install-choices with an unfinished first-install marker (update=0) keeps the symlink-ignored Existing setup row.
  printf 'de=xfce\n' >"$root/outside_choices"
  ln -s "$root/outside_choices" "$choices"
  pending_before=$'de=i3\nupdate=0\nstarted=1700000016\n'
  printf '%s' "$pending_before" >"$pending"
  want_existing="symlink ignored at $choices — inspect with: $CMD_INSTALL --status"
  rc=0 jrc=0
  out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
  js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
  err="$(cat "$root/json.err" 2>/dev/null || true)"
  rm -f -- "$choices" "$root/outside_choices"
  if [[ $rc -ne 0 || $jrc -ne 0 || -n "$err" || -s "$preflight_log" ||
    ! -f "$pending" || -L "$pending" ||
    $'\n'"$out"$'\n' != *$'\n'"Existing setup: $want_existing"$'\n'* ||
    "$out" == *"did not finish"* || "$js" == *"did not finish"* ||
    "$out" != *"Next step: $noc_next"* ||
    "$out" != *"Preflight: PASS"* ]] ||
    ! printf '%s' "$pending_before" | cmp -s -- "$pending" - ||
    ! JSON_OUT="$js" WANT_EX="$want_existing" WANT_NX="$noc_next" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
raw = os.environ["JSON_OUT"]
assert "did not finish" not in raw, raw
d = json.loads(raw)
assert d["ready"] is True and d["status"] == "pass" and d["blockers"] == 0 and d["warnings"] == 0, d
assert d["next_step"] == os.environ["WANT_NX"], (d["next_step"], os.environ["WANT_NX"])
rows = [c for c in d["checks"] if c["name"] == "Existing setup"]
assert rows == [{"name": "Existing setup", "status": "info", "detail": os.environ["WANT_EX"]}], rows
PY
  then
    echo "first-symlinked-choices failed: rc=$rc/$jrc err=$err sudo=$(cat "$preflight_log") out=$out json=$js"
    return 1
  fi

  # 9. Without install-choices, update=1, invalid de, and symlinked pending stay byte-identical to the no-choices baseline.
  for unchanged_case in update1 bad_de symlink; do
    rm -f -- "$pending"
    case "$unchanged_case" in
      update1) printf 'de=i3\nupdate=1\nstarted=1700000013\n' >"$pending" ;;
      bad_de) printf 'de=x/../y\nupdate=0\nstarted=1700000014\n' >"$pending" ;;
      symlink)
        printf 'de=i3\nupdate=0\nstarted=1700000015\n' >"$root/outside_pending"
        ln -s "$root/outside_pending" "$pending"
        ;;
    esac
    rc=0 jrc=0 grc=0
    out="$(run_pf_pend prose "xfce4-session" /bin/bash "")" || rc=$?
    js="$(run_pf_pend json "xfce4-session" /bin/bash "")" || jrc=$?
    guided_out="$(run_pf_pend guided "xfce4-session" /bin/bash "")" || grc=$?
    err="$(cat "$root/json.err" 2>/dev/null || true)"
    if [[ $rc -ne 0 || $jrc -ne 0 || $grc -ne 0 || -n "$err" || -s "$preflight_log" ||
      "$out" != "$noc_out" || "$js" != "$noc_js" || "$guided_out" != "$noc_guided" ]]; then
      echo "first-unchanged-$unchanged_case drifted: rc=$rc/$jrc/$grc err=$err out=[$out] want=[$noc_out] js=[$js] want_js=[$noc_js] guided=[$guided_out] want_guided=[$noc_guided]"
      return 1
    fi
  done
)
if pf_pend_out="$(pf_install_pending_case 2>&1)"; then
  pass "install.sh --preflight (prose and --json) and --guided name unfinished installs with or without saved choices, and stay byte-identical for update=1, same-desktop, invalid, or symlinked markers"
else
  fail "install.sh --preflight/--guided install-pending: $pf_pend_out"
fi
rm -rf "$preflight_dir/install_pending_fixtures"
