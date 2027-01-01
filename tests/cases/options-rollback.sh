#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Owner rollback, Case 56b and the selective-lib uninstall sims, Cases 56-65 (sourced right after install-options.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Case 56: Full owner rollback validates DM_STATE_FILE under the owner lock before mutating PAM,
# home files or ownership, while keeping valid linked-unit records, symlink unlinking and --keyring-only.
dm_blk_dir="$TMP_DIR/dm_record_blocker"
rm -rf -- "$dm_blk_dir"
mkdir -p "$dm_blk_dir"
dm_blk_runner=()
dm_blk_script="$REPO_ROOT/uninstall.sh"
dm_blk_owner_uid=1000
if [[ $EUID -eq 0 ]]; then
  dm_blk_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  dm_blk_runner=(unshare -r bash)
else
  # Exercise the live rollback flow when unshare -r is unavailable, as sim_autologin does.
  dm_blk_sim="$dm_blk_dir/sim"
  mkdir -p "$dm_blk_sim"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/if \[\[ \$keyring_only -eq 1 || "\$MACHINE_OWNER_UID" == unknown \]\] || machine_owner_matches "\$EUID"; then/if false; then/' \
    -e 's/if \[\[ \$EUID -ne 0 \]\]; then/if false; then/' \
    "$REPO_ROOT/uninstall.sh" >"$dm_blk_sim/uninstall.sh"
  ln -s "$REPO_ROOT/lib" "$dm_blk_sim/lib"
  ln -s "$REPO_ROOT/dotfiles" "$dm_blk_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$dm_blk_sim/enable-autologin.sh"
  dm_blk_runner=(bash)
  dm_blk_script="$dm_blk_sim/uninstall.sh"
  dm_blk_owner_uid="$EUID"
fi

dm_blk_setup_case() {
  local case_dir="$1"
  rm -rf -- "$case_dir"
  mkdir -p "$case_dir/owner" "$case_dir/home/.local/state/lightxdm" "$case_dir/getty.d" \
    "$case_dir/etc-units" "$case_dir/usr-units" "$case_dir/opt"
  chmod 755 "$case_dir/owner"
  printf '%s\n' "$dm_blk_owner_uid" >"$case_dir/owner/owner-uid"
  chmod 644 "$case_dir/owner/owner-uid"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$case_dir/login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
    'auth       [default=ignore]   pam_gnome_keyring.so' \
    'session    include      system-local-login' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$case_dir/login"
  cp -- "$case_dir/login" "$case_dir/login.before"
  cp -- "$case_dir/login.lightxdm.bak" "$case_dir/login.bak.before"
  printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$case_dir/gnome-session-type.conf"
  printf 'gnome\n' >"$case_dir/pam-keyring"
  printf 'base-ok\n' >"$case_dir/pam-login-base"
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$case_dir/getty.d/lightxdm-autologin.conf"
  cp -- "$POLKIT_RULE_SRC" "$case_dir/49-nopasswd.rules"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$case_dir/home/.bash_profile"
  printf '# original user bash_profile\n' >"$case_dir/home/.bash_profile.lightxdm.bak"
  cp -- "$case_dir/home/.bash_profile" "$case_dir/bash_profile.before"
  printf 'de=i3\nno_packages=1\n' >"$case_dir/home/.local/state/lightxdm/install-choices"
}

dm_blk_unchanged() {
  local case_dir="$1" directory="${2:-}" name
  for name in gnome-session-type.conf pam-keyring pam-login-base; do
    if [[ "$name" == "$directory" ]]; then
      [[ -d "$case_dir/$name" && ! -L "$case_dir/$name" ]] || return 1
    else
      [[ -f "$case_dir/$name" ]] || return 1
    fi
  done
  cmp -s -- "$case_dir/login" "$case_dir/login.before" &&
    cmp -s -- "$case_dir/login.lightxdm.bak" "$case_dir/login.bak.before" &&
    [[ -f "$case_dir/getty.d/lightxdm-autologin.conf" && -f "$case_dir/49-nopasswd.rules" ]] &&
    cmp -s -- "$case_dir/home/.bash_profile" "$case_dir/bash_profile.before" &&
    [[ -f "$case_dir/home/.bash_profile.lightxdm.bak" && -f "$case_dir/home/.local/state/lightxdm/install-choices" ]] &&
    [[ -f "$case_dir/owner/owner-uid" && "$(<"$case_dir/owner/owner-uid")" == "$dm_blk_owner_uid" ]]
}

dm_blk_run() {
  local case_dir="$1" dm_path="$2"
  shift 2
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$case_dir/home" TARGET_HOME="$case_dir/home" \
    MACHINE_OWNER_FILE="$case_dir/owner/owner-uid" \
    LOGIN_FILE="$case_dir/login" \
    GNOME_SESSION_TYPE_DEST="$case_dir/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$case_dir/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$case_dir/pam-login-base" \
    OVERRIDE_DIR="$case_dir/getty.d" \
    POLKIT_RULE="$case_dir/49-nopasswd.rules" \
    DM_STATE_FILE="$dm_path" \
    DISPLAY_MANAGER_LINK="$case_dir/no-dm-link" \
    SYSTEMD_UNIT_DIRS="$case_dir/etc-units:$case_dir/usr-units" \
    "${dm_blk_runner[@]}" "$dm_blk_script" "$@" 2>&1
}

dm_blk_report=""

# 1) Directory or malformed unit record aborts before PAM, autologin, Polkit, home files or ownership change
for dm_blk_kind in dir malformed; do
  dm_blk_case="$dm_blk_dir/live_$dm_blk_kind"
  dm_blk_setup_case "$dm_blk_case"
  if [[ "$dm_blk_kind" == dir ]]; then
    dm_blk_path="$dm_blk_case/dm-dir"
    mkdir -p "$dm_blk_path"
    dm_blk_want="Error: $dm_blk_path is not a regular file."
  else
    dm_blk_path="$dm_blk_case/dm-bad"
    printf 'sddm.service\nnot-a-unit\n' >"$dm_blk_path"
    dm_blk_want="Error: Invalid display manager unit name in $dm_blk_path."
  fi
  : >"$STUB_LOG"
  dm_blk_rc=0
  dm_blk_out="$(dm_blk_run "$dm_blk_case" "$dm_blk_path")" || dm_blk_rc=$?
  if [[ $dm_blk_rc -eq 0 || "$dm_blk_out" != *"$dm_blk_want"* || -s "$STUB_LOG" ]] ||
    ! dm_blk_unchanged "$dm_blk_case" ||
    [[ "$dm_blk_kind" == dir && ! -d "$dm_blk_path" ]] ||
    [[ "$dm_blk_kind" == malformed && "$(cat -- "$dm_blk_path")" != $'sddm.service\nnot-a-unit' ]]; then
    dm_blk_report+=" [$dm_blk_kind: rc=$dm_blk_rc log=$(cat "$STUB_LOG") out=$dm_blk_out]"
  fi
done

# 2) Validation happens under the existing owner lock, so a busy lock fails before reading DM_STATE_FILE
dm_blk_lock_case="$dm_blk_dir/live_lock"
dm_blk_setup_case "$dm_blk_lock_case"
printf 'not-a-unit\n' >"$dm_blk_lock_case/dm-bad"
: >"$STUB_LOG"
dm_blk_lock_rc=0
dm_blk_lock_out="$(
  flock -x "$dm_blk_lock_case/owner/lock" \
    env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$dm_blk_lock_case/home" TARGET_HOME="$dm_blk_lock_case/home" \
      MACHINE_OWNER_FILE="$dm_blk_lock_case/owner/owner-uid" \
      LOGIN_FILE="$dm_blk_lock_case/login" \
      GNOME_SESSION_TYPE_DEST="$dm_blk_lock_case/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$dm_blk_lock_case/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$dm_blk_lock_case/pam-login-base" \
      OVERRIDE_DIR="$dm_blk_lock_case/getty.d" \
      POLKIT_RULE="$dm_blk_lock_case/49-nopasswd.rules" \
      DM_STATE_FILE="$dm_blk_lock_case/dm-bad" \
      DISPLAY_MANAGER_LINK="$dm_blk_lock_case/no-dm-link" \
      SYSTEMD_UNIT_DIRS="$dm_blk_lock_case/etc-units:$dm_blk_lock_case/usr-units" \
      "${dm_blk_runner[@]}" "$dm_blk_script" 2>&1
)" || dm_blk_lock_rc=$?
if [[ $dm_blk_lock_rc -eq 0 || "$dm_blk_lock_out" != *"Machine login configuration is busy."* ||
  "$dm_blk_lock_out" == *"Invalid display manager unit name"* || -s "$STUB_LOG" ]] ||
  ! dm_blk_unchanged "$dm_blk_lock_case"; then
  dm_blk_report+=" [lock-order: rc=$dm_blk_lock_rc log=$(cat "$STUB_LOG") out=$dm_blk_lock_out]"
fi

# 3) Valid linked-unit records retain preview and live rollback behavior
dm_blk_link_case="$dm_blk_dir/live_linked"
dm_blk_setup_case "$dm_blk_link_case"
printf '[Service]\nExecStart=/usr/bin/sddm\n' >"$dm_blk_link_case/opt/sddm.service"
printf 'sddm.service\t%s\n' "$dm_blk_link_case/opt/sddm.service" >"$dm_blk_link_case/dm-linked"
dm_blk_link_dry_rc=0
dm_blk_link_dry="$(
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$dm_blk_link_case/home" TARGET_HOME="$dm_blk_link_case/home" \
    MACHINE_OWNER_FILE="$FIXTURE_OWNER_FILE" \
    LOGIN_FILE="$dm_blk_link_case/login" \
    GNOME_SESSION_TYPE_DEST="$dm_blk_link_case/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$dm_blk_link_case/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$dm_blk_link_case/pam-login-base" \
    OVERRIDE_DIR="$dm_blk_link_case/getty.d" \
    POLKIT_RULE="$dm_blk_link_case/49-nopasswd.rules" \
    DM_STATE_FILE="$dm_blk_link_case/dm-linked" \
    DISPLAY_MANAGER_LINK="$dm_blk_link_case/no-dm-link" \
    SYSTEMD_UNIT_DIRS="$dm_blk_link_case/etc-units:$dm_blk_link_case/usr-units" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1
)" || dm_blk_link_dry_rc=$?
: >"$STUB_LOG"
dm_blk_link_rc=0
dm_blk_link_out="$(dm_blk_run "$dm_blk_link_case" "$dm_blk_link_case/dm-linked")" || dm_blk_link_rc=$?
if [[ $dm_blk_link_dry_rc -ne 0 || $dm_blk_link_rc -ne 0 ]] ||
  [[ "$dm_blk_link_dry" != *"Would link sddm.service to $dm_blk_link_case/opt/sddm.service before re-enabling it."* ||
    "$dm_blk_link_dry" != *"Would re-enable display manager: sddm.service"* ||
    "$dm_blk_link_dry" != *"Would release machine login ownership"* ]] ||
  ! grep -Fxq -- "systemctl link -- $dm_blk_link_case/opt/sddm.service" "$STUB_LOG" ||
  ! grep -Fxq -- "systemctl enable sddm.service" "$STUB_LOG" ||
  [[ -e "$dm_blk_link_case/dm-linked" || -e "$dm_blk_link_case/owner/owner-uid" ]] ||
  ! cmp -s -- "$dm_blk_link_case/login" "$dm_blk_link_case/login.bak.before" ||
  [[ "$(<"$dm_blk_link_case/home/.bash_profile")" != "# original user bash_profile" ]]; then
  dm_blk_report+=" [linked: dry_rc=$dm_blk_link_dry_rc rc=$dm_blk_link_rc log=$(cat "$STUB_LOG") dry=$dm_blk_link_dry out=$dm_blk_link_out]"
fi

# 4) Symlinked DM_STATE_FILE is still unlinked without reading its target (even if malformed)
dm_blk_sym_case="$dm_blk_dir/live_symlink"
dm_blk_setup_case "$dm_blk_sym_case"
printf 'not-a-unit\n' >"$dm_blk_sym_case/target-bad"
ln -s "$dm_blk_sym_case/target-bad" "$dm_blk_sym_case/dm-symlink"
: >"$STUB_LOG"
dm_blk_sym_rc=0
dm_blk_sym_out="$(dm_blk_run "$dm_blk_sym_case" "$dm_blk_sym_case/dm-symlink")" || dm_blk_sym_rc=$?
if [[ $dm_blk_sym_rc -ne 0 || -e "$dm_blk_sym_case/dm-symlink" || -L "$dm_blk_sym_case/dm-symlink" ]] ||
  [[ "$(<"$dm_blk_sym_case/target-bad")" != "not-a-unit" || -e "$dm_blk_sym_case/owner/owner-uid" ]] ||
  grep -Eq '^systemctl (enable|link) ' "$STUB_LOG" ||
  ! cmp -s -- "$dm_blk_sym_case/login" "$dm_blk_sym_case/login.bak.before" ||
  [[ "$(<"$dm_blk_sym_case/home/.bash_profile")" != "# original user bash_profile" ]]; then
  dm_blk_report+=" [symlink: rc=$dm_blk_sym_rc log=$(cat "$STUB_LOG") out=$dm_blk_sym_out]"
fi

# 5) --keyring-only ignores directory or malformed DM_STATE_FILE and leaves non-PAM files and ownership untouched
for dm_blk_ko_kind in dir malformed; do
  dm_blk_ko_case="$dm_blk_dir/live_ko_$dm_blk_ko_kind"
  dm_blk_setup_case "$dm_blk_ko_case"
  if [[ "$dm_blk_ko_kind" == dir ]]; then
    dm_blk_ko_path="$dm_blk_ko_case/dm-dir"
    mkdir -p "$dm_blk_ko_path"
  else
    dm_blk_ko_path="$dm_blk_ko_case/dm-bad"
    printf 'not-a-unit\n' >"$dm_blk_ko_path"
  fi
  : >"$STUB_LOG"
  dm_blk_ko_rc=0
  dm_blk_ko_out="$(dm_blk_run "$dm_blk_ko_case" "$dm_blk_ko_path" --keyring-only)" || dm_blk_ko_rc=$?
  if [[ $dm_blk_ko_rc -ne 0 || -s "$STUB_LOG" || -e "$dm_blk_ko_case/pam-keyring" ]] ||
    ! cmp -s -- "$dm_blk_ko_case/login" "$dm_blk_ko_case/login.bak.before" ||
    [[ ! -f "$dm_blk_ko_case/getty.d/lightxdm-autologin.conf" || ! -f "$dm_blk_ko_case/49-nopasswd.rules" ]] ||
    ! cmp -s -- "$dm_blk_ko_case/home/.bash_profile" "$dm_blk_ko_case/bash_profile.before" ||
    [[ ! -f "$dm_blk_ko_case/home/.bash_profile.lightxdm.bak" || ! -f "$dm_blk_ko_case/owner/owner-uid" ]] ||
    [[ "$dm_blk_ko_kind" == dir && ! -d "$dm_blk_ko_path" ]] ||
    [[ "$dm_blk_ko_kind" == malformed && "$(<"$dm_blk_ko_path")" != "not-a-unit" ]]; then
    dm_blk_report+=" [keyring-only-$dm_blk_ko_kind: rc=$dm_blk_ko_rc log=$(cat "$STUB_LOG") out=$dm_blk_ko_out]"
  fi
done

if [[ -z "$dm_blk_report" ]]; then
  pass "uninstall validates DM_STATE_FILE under the owner lock before mutation while keeping linked-unit, symlink and --keyring-only behavior"
else
  fail "uninstall DM_STATE_FILE pre-mutation validation:$dm_blk_report"
fi

# Case 56a: A directory at a planned PAM removal stops the owner's rollback before login changes.
for pam_blk_kind in pam-keyring pam-login-base gnome-session-type.conf keyring-only; do
  pam_blk_case="$dm_blk_dir/$pam_blk_kind"
  dm_blk_setup_case "$pam_blk_case"
  pam_blk_name="$pam_blk_kind"
  pam_blk_args=()
  if [[ "$pam_blk_kind" == keyring-only ]]; then
    pam_blk_name=pam-keyring
    pam_blk_args=(--keyring-only)
  elif [[ "$pam_blk_kind" == gnome-session-type.conf ]]; then
    pam_blk_block="$(gnome_session_type_block testuser)"
    printf '%s\n' "${pam_blk_block%"$GNOME_SESSION_TYPE_DEST"}$pam_blk_case/$pam_blk_name" >>"$pam_blk_case/login"
    cp -- "$pam_blk_case/login" "$pam_blk_case/login.before"
  fi
  pam_blk_path="$pam_blk_case/$pam_blk_name"
  rm -- "$pam_blk_path"
  mkdir -- "$pam_blk_path"
  printf 'sddm.service\n' >"$pam_blk_case/dm-state"
  pam_blk_cmd=(dm_blk_run "$pam_blk_case" "$pam_blk_case/dm-state" "${pam_blk_args[@]}")
  : >"$STUB_LOG"
  pam_blk_json="" pam_blk_live=""
  if pam_blk_text="$("${pam_blk_cmd[@]}" --dry-run)" &&
    pam_blk_json="$("${pam_blk_cmd[@]}" --dry-run --json)" &&
    ! pam_blk_live="$("${pam_blk_cmd[@]}")" &&
    [[ "$pam_blk_live" == *"Error: $pam_blk_path is not a regular file"* &&
      "$pam_blk_text" == *"Warning: $pam_blk_path is not a regular file"*"Review"* && "$pam_blk_text" != *"Would "* &&
      ! -s "$STUB_LOG" && "$(<"$pam_blk_case/dm-state")" == sddm.service ]] &&
    dm_blk_unchanged "$pam_blk_case" "$pam_blk_name" &&
    python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
pam = d["pam"]
assert pam["status"] == "needs-review" and pam["keep_backup"], pam
assert pam["gnome_lines_to_remove"] == pam["lightxdm_lines_to_remove"] == 0, pam
assert any(sys.argv[2] in w and "is not a regular file" in w and "Review" in w for w in d["warnings"]), d["warnings"]
assert d["pam_keyring_state"]["status"] == "kept" and not d["needs_root"], d
kept = "kept-keyring-only" if d["keyring_only"] else "kept"
for key in ("gnome_session_type", "pam_login_base_state", "autologin", "polkit", "display_managers", "state_files"):
    assert d[key]["status"] == kept, d[key]
assert not (d["actions"] or d["dotfiles"] or d["shell_hooks"] or d["state_files"]["files"]), d
' "$pam_blk_json" "$pam_blk_path"; then
    pass "uninstall and both previews stop before changing login ($pam_blk_kind)"
  else
    fail "PAM cleanup directory $pam_blk_kind (live=$pam_blk_live preview=$pam_blk_text json=$pam_blk_json)"
  fi
done

# Only the keyring symlink is scheduled for removal. Its target directory must survive.
pam_ko_case="$dm_blk_dir/pam_ko"
dm_blk_setup_case "$pam_ko_case"
rm -- "$pam_ko_case/pam-keyring" "$pam_ko_case/pam-login-base" "$pam_ko_case/gnome-session-type.conf"
mkdir -- "$pam_ko_case/pam-login-base" "$pam_ko_case/gnome-session-type.conf"
ln -s "$pam_ko_case/pam-login-base" "$pam_ko_case/pam-keyring"
pam_ko_cmd=(dm_blk_run "$pam_ko_case" "$pam_ko_case/dm-state" --keyring-only)
if pam_ko_text="$("${pam_ko_cmd[@]}" --dry-run)" &&
  [[ "$pam_ko_text" == *"Would remove $pam_ko_case/pam-keyring."* ]] &&
  "${pam_ko_cmd[@]}" >/dev/null && cmp -s -- "$pam_ko_case/login" "$pam_ko_case/login.bak.before" &&
  [[ ! -L "$pam_ko_case/pam-keyring" && -d "$pam_ko_case/pam-login-base" && -d "$pam_ko_case/gnome-session-type.conf" ]]; then
  pass "keyring-only unlinks a symlink and ignores directories used only by full rollback"
else
  fail "keyring-only with unrelated PAM directories (preview=$pam_ko_text)"
fi

# A standalone pam_env rule survives the rollback, so its config is outside the removal plan.
pam_ref_case="$dm_blk_dir/pam_referenced"
dm_blk_setup_case "$pam_ref_case"
pam_ref_config="$pam_ref_case/gnome-session-type.conf"
rm -- "$pam_ref_config"
mkdir -- "$pam_ref_config"
pam_ref_rule="${GNOME_PAM_ENV_LINE%"$GNOME_SESSION_TYPE_DEST"}$pam_ref_config"
printf '%s\n' "$pam_ref_rule" >>"$pam_ref_case/login"
pam_ref_cmd=(dm_blk_run "$pam_ref_case" "$pam_ref_case/dm-state")
if pam_ref_text="$("${pam_ref_cmd[@]}" --dry-run)" &&
  [[ "$pam_ref_text" == *"Would keep $pam_ref_config because"* ]] &&
  "${pam_ref_cmd[@]}" >/dev/null && grep -Fxq -- "$pam_ref_rule" "$pam_ref_case/login" &&
  [[ -d "$pam_ref_config" && ! -e "$pam_ref_case/pam-keyring" && ! -e "$pam_ref_case/owner/owner-uid" ]]; then
  pass "uninstall skips the directory check for a GNOME config still referenced by login"
else
  fail "PAM cleanup with a surviving GNOME config reference (preview=$pam_ref_text)"
fi

# Case 56b: The selective-lib uninstall.sh sims below ($unr_bak_sim, $upw_sim, $uos_sim, $uop_sim, $uod_sim, $bth_sim,
# $uopm_sim) provide exactly the lib/ modules uninstall.sh sources, the $EUID helpers their sed patches must reach
# (autologin_hint_user, path_needs_sudo) stay in uninstall.sh, and no sourced module other than lib/common.sh and
# lib/uninstall-home.sh mentions EUID. Checked from the text, so a forgotten sim link or a moved $EUID helper fails on
# every host, not only on non-root hosts without unshare -r that take the sim branches.
sim_guard_report=""
sim_guard_sources="$(LC_ALL=C sed -nE 's#^[[:space:]]*(\.|source) .*/(lib/[A-Za-z0-9_-]+\.sh)"$#\2#p' \
  "$REPO_ROOT/uninstall.sh" | LC_ALL=C sort -u)"
[[ -n "$sim_guard_sources" ]] || sim_guard_report+=" [no lib/ source lines found in uninstall.sh]"
for sim_guard_var in unr_bak_sim upw_sim uos_sim uop_sim uod_sim bth_sim uopm_sim; do
  # The last word of each line that builds a sim's lib/ file is its destination: >"$<sim>/lib/<area>.sh" for a sed
  # patch, "$<sim>/lib/<area>.sh" for a link.
  sim_guard_libs="$(LC_ALL=C awk -v want="\"\$$sim_guard_var/lib/" '{
    n = $NF
    sub(/^>/, "", n)
    if (index(n, want) != 1) next
    n = substr(n, length(want) - 3)
    sub(/"$/, "", n)
    if (n ~ /^lib\/[A-Za-z0-9_-]+\.sh$/) print n
  }' "$REPO_ROOT/tests/cases/options-rollback.sh" | LC_ALL=C sort -u)"
  if [[ "$sim_guard_libs" != "$sim_guard_sources" ]]; then
    sim_guard_report+=" [\$$sim_guard_var provides {${sim_guard_libs//$'\n'/ }}, uninstall.sh sources {${sim_guard_sources//$'\n'/ }}]"
  fi
done
for sim_guard_fn in autologin_hint_user path_needs_sudo; do
  if ! LC_ALL=C grep -qE "^$sim_guard_fn\(\) \{" "$REPO_ROOT/uninstall.sh"; then
    sim_guard_report+=" [$sim_guard_fn() is not defined in uninstall.sh]"
  fi
done
while IFS= read -r sim_guard_mod; do
  case "$sim_guard_mod" in
    "" | lib/common.sh | lib/uninstall-home.sh) continue ;;
  esac
  sim_guard_rc=0
  LC_ALL=C grep -q EUID "$REPO_ROOT/$sim_guard_mod" || sim_guard_rc=$?
  if [[ $sim_guard_rc -ne 1 ]]; then
    sim_guard_report+=" [$sim_guard_mod mentions EUID or cannot be read (grep rc=$sim_guard_rc)]"
  fi
done <<<"$sim_guard_sources"

if [[ -z "$sim_guard_report" ]]; then
  pass "selective-lib uninstall.sh sims provide every sourced module and the \$EUID helpers stay patchable in uninstall.sh"
else
  fail "selective-lib uninstall.sh sim guard:$sim_guard_report"
fi

# Case 57: Unreadable regular dotfile backups are never restored without verifying template history;
# non-root --dry-run reports unknown-needs-root (unknown-compare-failed as root or on hash failure),
# live runs preserve the dotfile, backup, installed-dotfiles and .lightxdm-state-home, and readable
# backups preserve restore and past-template removal behavior.
unr_bak_dir="$TMP_DIR/unreadable_dotfile_bak"
unr_bak_owner_dir="$unr_bak_dir/owner"
unr_bak_owner_file="$unr_bak_owner_dir/owner-uid"
unr_bak_self_owner_dir="$unr_bak_dir/self_owner"
unr_bak_self_owner_file="$unr_bak_self_owner_dir/owner-uid"
unr_bak_fail_bin="$unr_bak_dir/bak_fail_bin"
rm -rf -- "$unr_bak_dir"
mkdir -p "$unr_bak_owner_dir" "$unr_bak_self_owner_dir" "$unr_bak_fail_bin"
chmod 755 "$unr_bak_owner_dir" "$unr_bak_self_owner_dir"
printf '999999\n' >"$unr_bak_owner_file"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$unr_bak_self_owner_file"
chmod 644 "$unr_bak_owner_file" "$unr_bak_self_owner_file"
cat >"$unr_bak_fail_bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
tmp="$(mktemp)"
trap 'rm -f -- "$tmp"' EXIT
cat >"$tmp"
if grep -Fq "LIGHTXDM_FAIL_BAK_HASH" "$tmp"; then
  echo "sha256sum: simulated backup read failure" >&2
  exit 1
fi
command -p sha256sum <"$tmp"
EOF
chmod +x "$unr_bak_fail_bin/sha256sum"

unr_bak_orig=$'# original user bash_profile\nexport ORIG_BAK=1\n'
unr_bak_edited=$'# edited user bash_profile\nexport EDITED_BAK=1\n'
unr_bak_hashfail=$'# LIGHTXDM_FAIL_BAK_HASH\nexport FAIL_HASH=1\n'
printf '%s' "$unr_bak_orig" >"$unr_bak_dir/expected.orig"
printf '%s' "$unr_bak_edited" >"$unr_bak_dir/expected.edited"
printf '%s' "$unr_bak_hashfail" >"$unr_bak_dir/expected.hashfail"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$unr_bak_dir/expected.stock"

unr_bak_run_dry() {
  local script="$1" home="$2" extra_path="$3" err_file="$4"
  shift 4
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$home" TARGET_HOME="$home" \
    MACHINE_OWNER_FILE="$unr_bak_self_owner_file" \
    PATH="${extra_path:+$extra_path:}$STUB_BIN:$PATH" \
    LOGIN_FILE="$unr_bak_dir/missing-login" \
    GNOME_SESSION_TYPE_DEST="$unr_bak_dir/missing-gnome" \
    PAM_KEYRING_STATE="$unr_bak_dir/missing-kr" \
    PAM_LOGIN_BASE_STATE="$unr_bak_dir/missing-base" \
    DM_STATE_FILE="$unr_bak_dir/missing-dm" \
    OVERRIDE_DIR="$unr_bak_dir/missing-getty" \
    POLKIT_RULE="$unr_bak_dir/missing-polkit" \
    bash "$script" "$@" 2>"$err_file"
}

unr_bak_report=""

# 1) Mode-000 regular .lightxdm.bak with $path present (stock and edited) and $path absent
if [[ $EUID -ne 0 ]]; then
  unr_bak_sim="$unr_bak_dir/sim_root"
  mkdir -p "$unr_bak_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/uninstall.sh" >"$unr_bak_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/lib/uninstall-home.sh" >"$unr_bak_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/common.sh" "$unr_bak_sim/lib/common.sh"
  ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$unr_bak_sim/lib/disk-initramfs.sh"
  ln -s "$REPO_ROOT/lib/disk-password.sh" "$unr_bak_sim/lib/disk-password.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$unr_bak_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$unr_bak_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$unr_bak_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$unr_bak_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$unr_bak_sim/enable-autologin.sh"

  for unr_bak_case in present-stock present-edited absent; do
    ub_home="$unr_bak_dir/mode000_${unr_bak_case}_home"
    ub_state="$unr_bak_dir/mode000_${unr_bak_case}_state"
    mkdir -p "$ub_home" "$ub_state/lightxdm"
    printf '%s\n' "$ub_state" >"$ub_home/.lightxdm-state-home"
    printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
      >"$ub_state/lightxdm/installed-dotfiles"
    if [[ "$unr_bak_case" == present-stock ]]; then
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_home/.bash_profile"
      ub_expected="$unr_bak_dir/expected.stock"
      ub_left="$ub_home/.bash_profile and $ub_home/.bash_profile.lightxdm.bak"
    elif [[ "$unr_bak_case" == present-edited ]]; then
      printf '%s' "$unr_bak_edited" >"$ub_home/.bash_profile"
      ub_expected="$unr_bak_dir/expected.edited"
      ub_left="$ub_home/.bash_profile and $ub_home/.bash_profile.lightxdm.bak"
    else
      ub_expected=""
      ub_left="$ub_home/.bash_profile.lightxdm.bak"
    fi
    printf '%s' "$unr_bak_orig" >"$ub_home/.bash_profile.lightxdm.bak"
    chmod 000 -- "$ub_home/.bash_profile.lightxdm.bak"

    set +e
    ub_dry_out="$(unr_bak_run_dry "$REPO_ROOT/uninstall.sh" "$ub_home" "" "$unr_bak_dir/${unr_bak_case}.dry.err" --dry-run)"
    ub_dry_rc=$?
    ub_json_out="$(unr_bak_run_dry "$REPO_ROOT/uninstall.sh" "$ub_home" "" "$unr_bak_dir/${unr_bak_case}.json.err" --dry-run --json)"
    ub_json_rc=$?
    ub_root_json_out="$(unr_bak_run_dry "$unr_bak_sim/uninstall.sh" "$ub_home" "" "$unr_bak_dir/${unr_bak_case}.root.err" --dry-run --json)"
    ub_root_json_rc=$?
    set -e
    ub_dry_err="$(cat "$unr_bak_dir/${unr_bak_case}.dry.err")"
    if [[ $ub_dry_rc -ne 0 ]] ||
      [[ "$ub_dry_err" != *"Warning: Cannot read $ub_home/.bash_profile.lightxdm.bak to compare against lightXDM templates; leaving $ub_left untouched."* ]] ||
      [[ "$ub_dry_out" != *"Skipped check on $ub_home/.bash_profile.lightxdm.bak (unreadable without root)."* ]] ||
      [[ "$ub_dry_out" == *"Would restore $ub_home/.bash_profile from backup."* ]] ||
      [[ "$ub_dry_out" == *"Would remove $ub_home/.lightxdm-state-home."* ]] ||
      [[ "$ub_dry_out" == *"Would release machine login ownership"* ]]; then
      unr_bak_report+=" [$unr_bak_case-dry: rc=$ub_dry_rc err=$ub_dry_err out=$ub_dry_out]"
    fi

    if [[ $ub_json_rc -ne 0 || -s "$unr_bak_dir/${unr_bak_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, left = sys.argv[2], sys.argv[3]
assert d["needs_root"] is True, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
bp = dots[".bash_profile"]
assert bp["action"] == "unknown-needs-root", bp
assert bp["remove_past_backup"] is False, bp
assert bp["remove_absent_marker"] is False, bp
assert bp["edited_backup"] is None, bp
assert any(f"{home}/.bash_profile.lightxdm.bak" in w and f"leaving {left} untouched" in w for w in d["warnings"]), d["warnings"]
assert not any(f"Would restore {home}/.bash_profile" in a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
assert d["state_files"]["status"] == "keep", d["state_files"]
sfiles = {x["name"]: x["status"] for x in d["state_files"]["files"]}
assert sfiles["installed-dotfiles"] == "keep", sfiles
assert sfiles.get(".lightxdm-state-home") != "remove", sfiles
' "$ub_json_out" "$ub_home" "$ub_left"; }; then
      unr_bak_report+=" [$unr_bak_case-json: rc=$ub_json_rc err=$(cat "$unr_bak_dir/${unr_bak_case}.json.err") out=$ub_json_out]"
    fi

    if [[ $ub_root_json_rc -ne 0 || -s "$unr_bak_dir/${unr_bak_case}.root.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".bash_profile"]["action"] == "unknown-compare-failed", dots[".bash_profile"]
assert not any(f"Would restore {home}/.bash_profile" in a for a in d["actions"]), d["actions"]
' "$ub_root_json_out" "$ub_home"; }; then
      unr_bak_report+=" [$unr_bak_case-root-json: rc=$ub_root_json_rc err=$(cat "$unr_bak_dir/${unr_bak_case}.root.err") out=$ub_root_json_out]"
    fi

    set +e
    # shellcheck disable=SC2016  # expand inside the child shell
    ub_live_out="$(
      env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$ub_home" TARGET_HOME="$ub_home" \
        bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" \
        2>"$unr_bak_dir/${unr_bak_case}.live.err"
    )"
    ub_live_rc=$?
    ub_cli_out="$(
      env -u TARGET_HOME -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$ub_home" \
        MACHINE_OWNER_FILE="$unr_bak_owner_file" \
        bash "$REPO_ROOT/uninstall.sh" 2>"$unr_bak_dir/${unr_bak_case}.cli.err"
    )"
    ub_cli_rc=$?
    set -e
    ub_live_err="$(cat "$unr_bak_dir/${unr_bak_case}.live.err")"
    ub_cli_err="$(cat "$unr_bak_dir/${unr_bak_case}.cli.err")"
    ub_bak_mode="$(stat -c '%a' -- "$ub_home/.bash_profile.lightxdm.bak" 2>/dev/null || true)"
    chmod 600 -- "$ub_home/.bash_profile.lightxdm.bak" 2>/dev/null || true

    if [[ $ub_live_rc -eq 0 || $ub_cli_rc -eq 0 ]] ||
      [[ "$ub_live_err" != *"Warning: Cannot compare $ub_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $ub_left untouched."* ]] ||
      [[ "$ub_cli_err" != *"Warning: Cannot compare $ub_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $ub_left untouched."* ]] ||
      [[ "$ub_cli_out" == *"Home uninstall complete."* ]] ||
      [[ "$ub_bak_mode" != "0" ]] ||
      ! cmp -s -- "$ub_home/.bash_profile.lightxdm.bak" "$unr_bak_dir/expected.orig" ||
      compgen -G "$ub_home/.bash_profile.lightxdm-edited*" >/dev/null ||
      [[ ! -f "$ub_state/lightxdm/installed-dotfiles" || ! -f "$ub_home/.lightxdm-state-home" ]] ||
      { [[ -n "$ub_expected" ]] && ! cmp -s -- "$ub_home/.bash_profile" "$ub_expected"; } ||
      { [[ -z "$ub_expected" ]] && { [[ -e "$ub_home/.bash_profile" || -L "$ub_home/.bash_profile" ]]; }; }; then
      unr_bak_report+=" [$unr_bak_case-live: live_rc=$ub_live_rc cli_rc=$ub_cli_rc mode=$ub_bak_mode live_err=$ub_live_err cli_err=$ub_cli_err live_out=$ub_live_out cli_out=$ub_cli_out]"
    fi
  done
fi

# 2) Hash failure on a readable regular .lightxdm.bak reports unknown-compare-failed (not needs-root) and leaves files untouched
for unr_bak_hf_case in present absent; do
  ub_hf_home="$unr_bak_dir/hashfail_${unr_bak_hf_case}_home"
  ub_hf_state="$unr_bak_dir/hashfail_${unr_bak_hf_case}_state"
  mkdir -p "$ub_hf_home" "$ub_hf_state/lightxdm"
  printf '%s\n' "$ub_hf_state" >"$ub_hf_home/.lightxdm-state-home"
  printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
    >"$ub_hf_state/lightxdm/installed-dotfiles"
  if [[ "$unr_bak_hf_case" == present ]]; then
    cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_hf_home/.bash_profile"
    ub_hf_left="$ub_hf_home/.bash_profile and $ub_hf_home/.bash_profile.lightxdm.bak"
  else
    ub_hf_left="$ub_hf_home/.bash_profile.lightxdm.bak"
  fi
  printf '%s' "$unr_bak_hashfail" >"$ub_hf_home/.bash_profile.lightxdm.bak"

  set +e
  ub_hf_json="$(unr_bak_run_dry "$REPO_ROOT/uninstall.sh" "$ub_hf_home" "$unr_bak_fail_bin" "$unr_bak_dir/hf_${unr_bak_hf_case}.json.err" --dry-run --json)"
  ub_hf_json_rc=$?
  # shellcheck disable=SC2016  # expand inside the child shell
  ub_hf_live_out="$(
    env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$ub_hf_home" TARGET_HOME="$ub_hf_home" \
      PATH="$unr_bak_fail_bin:$STUB_BIN:$PATH" \
      bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" \
      2>"$unr_bak_dir/hf_${unr_bak_hf_case}.live.err"
  )"
  ub_hf_live_rc=$?
  set -e
  ub_hf_live_err="$(cat "$unr_bak_dir/hf_${unr_bak_hf_case}.live.err")"

  if [[ $ub_hf_json_rc -ne 0 || -s "$unr_bak_dir/hf_${unr_bak_hf_case}.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".bash_profile"]["action"] == "unknown-compare-failed", dots[".bash_profile"]
assert not any(f"Would restore {home}/.bash_profile" in a for a in d["actions"]), d["actions"]
assert d["state_files"]["status"] == "keep", d["state_files"]
' "$ub_hf_json" "$ub_hf_home"; } ||
    [[ $ub_hf_live_rc -eq 0 ]] ||
    [[ "$ub_hf_live_err" != *"Warning: Cannot compare $ub_hf_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $ub_hf_left untouched."* ]] ||
    ! cmp -s -- "$ub_hf_home/.bash_profile.lightxdm.bak" "$unr_bak_dir/expected.hashfail" ||
    [[ ! -f "$ub_hf_state/lightxdm/installed-dotfiles" || ! -f "$ub_hf_home/.lightxdm-state-home" ]] ||
    { [[ "$unr_bak_hf_case" == present ]] && ! cmp -s -- "$ub_hf_home/.bash_profile" "$unr_bak_dir/expected.stock"; } ||
    { [[ "$unr_bak_hf_case" == absent ]] && { [[ -e "$ub_hf_home/.bash_profile" || -L "$ub_hf_home/.bash_profile" ]]; }; }; then
    unr_bak_report+=" [hashfail-$unr_bak_hf_case: json_rc=$ub_hf_json_rc live_rc=$ub_hf_live_rc err=$ub_hf_live_err out=$ub_hf_live_out json=$ub_hf_json]"
  fi
done

# 3) Readable backups keep existing restore and past-template removal behavior (present and absent)
for unr_bak_ok_case in restore-present restore-absent past-present past-absent; do
  ub_ok_home="$unr_bak_dir/ok_${unr_bak_ok_case}_home"
  ub_ok_state="$unr_bak_dir/ok_${unr_bak_ok_case}_state"
  mkdir -p "$ub_ok_home" "$ub_ok_state/lightxdm"
  printf '%s\n' "$ub_ok_state" >"$ub_ok_home/.lightxdm-state-home"
  printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
    >"$ub_ok_state/lightxdm/installed-dotfiles"
  case "$unr_bak_ok_case" in
    restore-present)
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_ok_home/.bash_profile"
      printf '%s' "$unr_bak_orig" >"$ub_ok_home/.bash_profile.lightxdm.bak"
      ub_ok_want_action="restore-from-backup"
      ub_ok_want_rm_past="False"
      ;;
    restore-absent)
      printf '%s' "$unr_bak_orig" >"$ub_ok_home/.bash_profile.lightxdm.bak"
      ub_ok_want_action="restore-from-backup"
      ub_ok_want_rm_past="False"
      ;;
    past-present)
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_ok_home/.bash_profile"
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_ok_home/.bash_profile.lightxdm.bak"
      ub_ok_want_action="remove"
      ub_ok_want_rm_past="True"
      ;;
    past-absent)
      cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$ub_ok_home/.bash_profile.lightxdm.bak"
      ub_ok_want_action="remove-markers"
      ub_ok_want_rm_past="True"
      ;;
  esac

  set +e
  ub_ok_json="$(unr_bak_run_dry "$REPO_ROOT/uninstall.sh" "$ub_ok_home" "" "$unr_bak_dir/ok_${unr_bak_ok_case}.json.err" --dry-run --json)"
  ub_ok_json_rc=$?
  # shellcheck disable=SC2016  # expand inside the child shell
  ub_ok_live="$(
    env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$ub_ok_home" TARGET_HOME="$ub_ok_home" \
      bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1
  )"
  ub_ok_live_rc=$?
  set -e

  if [[ $ub_ok_json_rc -ne 0 || -s "$unr_bak_dir/ok_${unr_bak_ok_case}.json.err" || $ub_ok_live_rc -ne 0 ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_action, want_rm_past = sys.argv[2], sys.argv[3] == "True"
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
bp = dots[".bash_profile"]
assert bp["action"] == want_action, bp
assert bp["remove_past_backup"] is want_rm_past, bp
' "$ub_ok_json" "$ub_ok_want_action" "$ub_ok_want_rm_past"; } ||
    [[ -e "$ub_ok_home/.bash_profile.lightxdm.bak" || -e "$ub_ok_state/lightxdm/installed-dotfiles" || -e "$ub_ok_home/.lightxdm-state-home" ]] ||
    { [[ "$unr_bak_ok_case" == restore-* ]] && ! cmp -s -- "$ub_ok_home/.bash_profile" "$unr_bak_dir/expected.orig"; } ||
    { [[ "$unr_bak_ok_case" == past-* ]] && { [[ -e "$ub_ok_home/.bash_profile" || -L "$ub_ok_home/.bash_profile" ]]; }; }; then
    unr_bak_report+=" [ok-$unr_bak_ok_case: json_rc=$ub_ok_json_rc live_rc=$ub_ok_live_rc live=$ub_ok_live json=$ub_ok_json]"
  fi
done

if [[ -z "$unr_bak_report" ]]; then
  pass "uninstall refuses restoring unreadable dotfile backups while preserving readable restore and past-template removal"
else
  fail "uninstall unreadable dotfile backup handling:$unr_bak_report"
fi

# Case 58: Dry-run previews propagate home access failures (unsearchable ~/.config or
# ~/.config/autostart, unreadable installed-dotfiles, and unsearchable state_dir) so
# installed-dotfiles, .lightxdm-state-home and machine login ownership stay preserved,
# while accessible homes keep existing preview output and JSON schemas unchanged.
inacc_dir="$TMP_DIR/dry_inaccessible_home"
inacc_owner_dir="$inacc_dir/owner"
inacc_owner_file="$inacc_owner_dir/owner-uid"
rm -rf -- "$inacc_dir"
mkdir -p "$inacc_owner_dir"
chmod 755 "$inacc_owner_dir"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$inacc_owner_file"
chmod 644 "$inacc_owner_file"

inacc_run_dry() {
  local home="$1" err_file="$2"
  shift 2
  env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$home" TARGET_HOME="$home" \
    MACHINE_OWNER_FILE="$inacc_owner_file" \
    PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$inacc_dir/missing-login" \
    GNOME_SESSION_TYPE_DEST="$inacc_dir/missing-gnome" \
    PAM_KEYRING_STATE="$inacc_dir/missing-kr" \
    PAM_LOGIN_BASE_STATE="$inacc_dir/missing-base" \
    DM_STATE_FILE="$inacc_dir/missing-dm" \
    OVERRIDE_DIR="$inacc_dir/missing-getty" \
    POLKIT_RULE="$inacc_dir/missing-polkit" \
    bash "$REPO_ROOT/uninstall.sh" "$@" 2>"$err_file"
}

inacc_report=""

if [[ $EUID -ne 0 ]]; then
  for inacc_case in config-dir autostart-dir installed-dotfiles state-dir; do
    inacc_home="$inacc_dir/${inacc_case}_home"
    inacc_state="$inacc_dir/${inacc_case}_state"
    mkdir -p "$inacc_home/.config/autostart" "$inacc_state/lightxdm"
    printf '%s\n' "$inacc_state" >"$inacc_home/.lightxdm-state-home"
    printf '0000000000000000000000000000000000000000000000000000000000000000  .config/autostart/lightxdm-gpg-agent-tty.desktop\n' \
      >"$inacc_state/lightxdm/installed-dotfiles"
    cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" \
      "$inacc_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"

    case "$inacc_case" in
      config-dir)
        inacc_restore_path="$inacc_home/.config"
        inacc_restore_mode=755
        inacc_want_state_status=keep
        inacc_want_record_status=keep
        inacc_want_dotfile_action=unknown-needs-root
        ;;
      autostart-dir)
        inacc_restore_path="$inacc_home/.config/autostart"
        inacc_restore_mode=755
        inacc_want_state_status=keep
        inacc_want_record_status=keep
        inacc_want_dotfile_action=unknown-needs-root
        ;;
      installed-dotfiles)
        inacc_restore_path="$inacc_state/lightxdm/installed-dotfiles"
        inacc_restore_mode=600
        inacc_want_state_status=keep
        inacc_want_record_status=keep
        inacc_want_dotfile_action=remove
        ;;
      state-dir)
        inacc_restore_path="$inacc_state/lightxdm"
        inacc_restore_mode=755
        inacc_want_state_status=unknown-needs-root
        inacc_want_record_status=unknown-needs-root
        inacc_want_dotfile_action=remove
        ;;
    esac
    chmod 000 -- "$inacc_restore_path"

    set +e
    inacc_dry_out="$(inacc_run_dry "$inacc_home" "$inacc_dir/${inacc_case}.dry.err" --dry-run)"
    inacc_dry_rc=$?
    inacc_json_out="$(inacc_run_dry "$inacc_home" "$inacc_dir/${inacc_case}.json.err" --dry-run --json)"
    inacc_json_rc=$?
    # shellcheck disable=SC2016  # expand inside the child shell
    inacc_live_out="$(
      env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$inacc_home" TARGET_HOME="$inacc_home" \
        bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" 2>&1
    )"
    inacc_live_rc=$?
    inacc_helper_out=""
    if [[ "$inacc_case" == state-dir ]]; then
      # shellcheck disable=SC2016  # expand inside the child shell
      inacc_helper_out="$(
        env -u SUDO_USER -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
          HOME="$inacc_home" TARGET_HOME="$inacc_home" \
          bash -c '
            source "$1/uninstall.sh"
            DRY_RUN_JSON=1
            DRY_NEEDS_ROOT=false
            DRY_STATE_FILE_JSON=()
            set +e
            cleanup_home_state_dir 1 absent "$2" 0
            rc=$?
            printf "%d|%s|%s|%s|%d\n" "$rc" "$DRY_NEEDS_ROOT" "$DRY_STATE_DIR_STATUS" "$DRY_STATE_DIR_REMOVE" "${#DRY_STATE_FILE_JSON[@]}"
          ' _ "$REPO_ROOT" "$inacc_state/lightxdm" 2>/dev/null
      )"
    fi
    set -e
    chmod "$inacc_restore_mode" -- "$inacc_restore_path"
    inacc_dry_err="$(cat "$inacc_dir/${inacc_case}.dry.err")"

    if [[ $inacc_dry_rc -ne 0 ]] ||
      [[ "$inacc_dry_out" == *"Would remove $inacc_state/lightxdm/installed-dotfiles."* ]] ||
      [[ "$inacc_dry_out" == *"Would remove $inacc_home/.lightxdm-state-home."* ]] ||
      [[ "$inacc_dry_out" == *"Would release machine login ownership after a successful uninstall."* ]] ||
      { [[ "$inacc_want_record_status" == keep ]] &&
        [[ "$inacc_dry_out" != *"Would keep $inacc_state/lightxdm/installed-dotfiles for retry."* ]]; } ||
      { [[ "$inacc_case" == config-dir || "$inacc_case" == autostart-dir ]] &&
        [[ "$inacc_dry_out" != *"Skipped check on $inacc_home/.config/autostart/lightxdm-gpg-agent-tty.desktop (parent directory unsearchable without root)."* ]]; } ||
      { [[ "$inacc_case" == installed-dotfiles ]] &&
        [[ "$inacc_dry_err" != *"Warning: Cannot read $inacc_state/lightxdm/installed-dotfiles to locate installed GPG autostart entries."* ]]; } ||
      { [[ "$inacc_case" == state-dir ]] &&
        [[ "$inacc_dry_err" != *"Warning: Cannot read $inacc_state/lightxdm; skipping state file lookup."* ]]; }; then
      inacc_report+=" [$inacc_case-dry: rc=$inacc_dry_rc err=$inacc_dry_err out=$inacc_dry_out]"
    fi

    if [[ $inacc_json_rc -ne 0 || -s "$inacc_dir/${inacc_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state, case_name = sys.argv[2], sys.argv[3], sys.argv[4]
want_state, want_rec, want_df = sys.argv[5], sys.argv[6], sys.argv[7]
assert d["needs_root"] is True, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".config/autostart/lightxdm-gpg-agent-tty.desktop"]["action"] == want_df, dots
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm", sf
assert sf["status"] == want_state, sf
assert sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == want_rec, sfiles
assert sfiles.get(".lightxdm-state-home") != "remove", sfiles
if case_name == "state-dir":
    for name in ("installed-shell-hooks", "startx-attempts", "install-choices", "installed-dotfiles"):
        assert sfiles[name] == "unknown-needs-root", sfiles
assert not any(f"Would remove {state}/lightxdm/installed-dotfiles." == a for a in d["actions"]), d["actions"]
assert not any(f"Would remove {home}/.lightxdm-state-home." == a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$inacc_json_out" "$inacc_home" "$inacc_state" "$inacc_case" \
        "$inacc_want_state_status" "$inacc_want_record_status" "$inacc_want_dotfile_action"; }; then
      inacc_report+=" [$inacc_case-json: rc=$inacc_json_rc err=$(cat "$inacc_dir/${inacc_case}.json.err") out=$inacc_json_out]"
    fi

    if [[ "$inacc_case" == state-dir && "$inacc_helper_out" != "1|true|unknown-needs-root|false|5" ]]; then
      inacc_report+=" [state-dir-helper: out=$inacc_helper_out]"
    fi

    if [[ $inacc_live_rc -eq 0 ]] ||
      [[ ! -f "$inacc_state/lightxdm/installed-dotfiles" || ! -f "$inacc_home/.lightxdm-state-home" ]]; then
      inacc_report+=" [$inacc_case-live: rc=$inacc_live_rc out=$inacc_live_out]"
    fi
  done
fi

# Accessible home control case: preview output and JSON schema remain unchanged.
inacc_ok_home="$inacc_dir/accessible_home"
inacc_ok_state="$inacc_dir/accessible_state"
mkdir -p "$inacc_ok_home/.config/autostart" "$inacc_ok_state/lightxdm"
printf '%s\n' "$inacc_ok_state" >"$inacc_ok_home/.lightxdm-state-home"
printf '0000000000000000000000000000000000000000000000000000000000000000  .config/autostart/lightxdm-gpg-agent-tty.desktop\n' \
  >"$inacc_ok_state/lightxdm/installed-dotfiles"
cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" \
  "$inacc_ok_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"

set +e
inacc_ok_dry_out="$(inacc_run_dry "$inacc_ok_home" "$inacc_dir/ok.dry.err" --dry-run)"
inacc_ok_dry_rc=$?
inacc_ok_json_out="$(inacc_run_dry "$inacc_ok_home" "$inacc_dir/ok.json.err" --dry-run --json)"
inacc_ok_json_rc=$?
set -e

if [[ $inacc_ok_dry_rc -ne 0 || -s "$inacc_dir/ok.dry.err" ]] ||
  [[ "$inacc_ok_dry_out" != *"Would remove $inacc_ok_home/.config/autostart/lightxdm-gpg-agent-tty.desktop."* ]] ||
  [[ "$inacc_ok_dry_out" != *"Would remove $inacc_ok_state/lightxdm/installed-dotfiles."* ]] ||
  [[ "$inacc_ok_dry_out" != *"Would remove $inacc_ok_state/lightxdm if empty."* ]] ||
  [[ "$inacc_ok_dry_out" != *"Would remove $inacc_ok_home/.lightxdm-state-home."* ]] ||
  [[ "$inacc_ok_dry_out" != *"Would release machine login ownership after a successful uninstall."* ]]; then
  inacc_report+=" [accessible-dry: rc=$inacc_ok_dry_rc err=$(cat "$inacc_dir/ok.dry.err") out=$inacc_ok_dry_out]"
fi

if [[ $inacc_ok_json_rc -ne 0 || -s "$inacc_dir/ok.json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
state = sys.argv[2]
assert d["mode"] == "uninstall-dry-run", d
assert d["needs_root"] is False, d
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".config/autostart/lightxdm-gpg-agent-tty.desktop"]["action"] == "remove", dots
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm", sf
assert sf["status"] == "remove", sf
assert sf["remove_dir_if_empty"] is True, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "remove", sfiles
assert sfiles[".lightxdm-state-home"] == "remove", sfiles
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$inacc_ok_json_out" "$inacc_ok_state"; }; then
  inacc_report+=" [accessible-json: rc=$inacc_ok_json_rc err=$(cat "$inacc_dir/ok.json.err") out=$inacc_ok_json_out]"
fi

if [[ -z "$inacc_report" ]]; then
  pass "uninstall --dry-run keeps state records and ownership when home paths are inaccessible and preserves accessible preview output"
else
  fail "uninstall --dry-run inaccessible home path handling:$inacc_report"
fi

# Case 59: Both previews stop before home cleanup for confirmed shared state without a valid owner.
uop_dir="$TMP_DIR/root_unowned_preview"
rm -rf -- "$uop_dir"
mkdir -p "$uop_dir/home/.local/state/lightxdm" "$uop_dir/owner" "$uop_dir/shared/getty.d" "$uop_dir/empty/getty.d"
chmod 755 -- "$uop_dir/owner"

cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$uop_dir/home/.bash_profile"
cat >"$uop_dir/home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
printf 'de=i3\nno_packages=1\n' >"$uop_dir/home/.local/state/lightxdm/install-choices"

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
  >"$uop_dir/shared/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
  'auth       [default=ignore]   pam_gnome_keyring.so' \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$uop_dir/shared/login"
printf 'gnome\n' >"$uop_dir/shared/pam-keyring"
printf 'sddm.service\n' >"$uop_dir/shared/dm-state"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
  >"$uop_dir/shared/getty.d/lightxdm-autologin.conf"
cp -- "$POLKIT_RULE_SRC" "$uop_dir/shared/49-nopasswd.rules"
cp -- "$uop_dir/shared/login.lightxdm.bak" "$uop_dir/empty/login"

uop_root_runner=()
uop_root_script="$REPO_ROOT/uninstall.sh"
if [[ $EUID -eq 0 ]]; then
  uop_root_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  uop_root_runner=(unshare -r bash)
else
  # Exercise the root dry-run owner guard when unshare -r is unavailable, as Case 56 does.
  uop_sim="$uop_dir/sim"
  mkdir -p "$uop_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/uninstall.sh" >"$uop_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/common.sh" >"$uop_sim/lib/common.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/uninstall-home.sh" >"$uop_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$uop_sim/lib/disk-initramfs.sh"
  ln -s "$REPO_ROOT/lib/disk-password.sh" "$uop_sim/lib/disk-password.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$uop_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$uop_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$uop_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$uop_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$uop_sim/enable-autologin.sh"
  uop_root_runner=(bash)
  uop_root_script="$uop_sim/uninstall.sh"
fi
printf -v uop_root_cmd_install 'bash %q' "${uop_root_script%/*}/install.sh"

uop_run() {
  local mode="$1" state_root="$2" owner_file="$3" err_file="$4" target_home="$5"
  shift 5
  local -a runner=(bash)
  local script="$REPO_ROOT/uninstall.sh"
  if [[ "$mode" == root ]]; then
    runner=("${uop_root_runner[@]}")
    script="$uop_root_script"
  fi
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$uop_dir/home" TARGET_HOME="$target_home" \
    MACHINE_OWNER_FILE="$owner_file" \
    PATH="$sudo_hard_fail_dir:$STUB_BIN:$PATH" INITCPIO_ROOT="$state_root" \
    LOGIN_FILE="$state_root/login" \
    GNOME_SESSION_TYPE_DEST="$state_root/missing-gnome" \
    PAM_KEYRING_STATE="$state_root/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$state_root/missing-base" \
    DM_STATE_FILE="$state_root/dm-state" \
    DISPLAY_MANAGER_LINK="$state_root/no-link" \
    OVERRIDE_DIR="$state_root/getty.d" \
    POLKIT_RULE="$state_root/49-nopasswd.rules" \
    "${runner[@]}" "$script" "$@" 2>"$err_file"
}

uop_tracked_files=(
  "$uop_dir/home/.bash_profile"
  "$uop_dir/home/.zprofile"
  "$uop_dir/home/.local/state/lightxdm/install-choices"
  "$uop_dir/shared/login"
  "$uop_dir/shared/login.lightxdm.bak"
  "$uop_dir/shared/pam-keyring"
  "$uop_dir/shared/dm-state"
  "$uop_dir/shared/getty.d/lightxdm-autologin.conf"
  "$uop_dir/shared/49-nopasswd.rules"
)
uop_hashes_before="$(sha256sum -- "${uop_tracked_files[@]}")"
uop_owner_file="$uop_dir/owner/owner-uid"
uop_report=""
: >"$STUB_LOG"

uop_cases=(missing corrupt unsafe-mode symlink)
[[ $EUID -eq 0 ]] || uop_cases+=(nonroot-missing nonroot-corrupt nonroot-unsafe-mode nonroot-symlink)
for uop_case in "${uop_cases[@]}"; do
  uop_mode=root uop_cmd_install="$uop_root_cmd_install"
  if [[ "$uop_case" == nonroot-* ]]; then
    uop_mode=nonroot uop_cmd_install="$CMD_INSTALL"
  fi
  rm -f -- "$uop_owner_file" "$uop_dir/owner/target"
  case "${uop_case#nonroot-}" in
    missing)
      uop_want_note="Machine login owner: unassigned."
      uop_want_guidance="sudo $uop_cmd_install --set-owner <user>."
      ;;
    corrupt)
      printf 'not-a-uid\n' >"$uop_owner_file"
      chmod 644 -- "$uop_owner_file"
      uop_want_note="Cannot read a single non-root UID from $uop_owner_file."
      uop_want_guidance="After correcting the owner record, run sudo $uop_cmd_install --set-owner <user>."
      ;;
    unsafe-mode)
      printf '1000\n' >"$uop_owner_file"
      chmod 666 -- "$uop_owner_file"
      uop_want_note="Unsafe machine login owner record $uop_owner_file."
      uop_want_guidance="After correcting the owner record, run sudo $uop_cmd_install --set-owner <user>."
      ;;
    symlink)
      printf '1000\n' >"$uop_dir/owner/target"
      chmod 644 -- "$uop_dir/owner/target"
      ln -s "$uop_dir/owner/target" "$uop_owner_file"
      uop_want_note="Unsafe machine login owner record $uop_owner_file."
      uop_want_guidance="After correcting the owner record, run sudo $uop_cmd_install --set-owner <user>."
      ;;
  esac

  set +e
  uop_dry_out="$(uop_run "$uop_mode" "$uop_dir/shared" "$uop_owner_file" "$uop_dir/${uop_case}.dry.err" "$uop_dir/home" --dry-run)"
  uop_dry_rc=$?
  uop_json_out="$(uop_run "$uop_mode" "$uop_dir/shared" "$uop_owner_file" "$uop_dir/${uop_case}.json.err" "$uop_dir/home" --dry-run --json)"
  uop_json_rc=$?
  set -e
  uop_dry_err="$(cat "$uop_dir/${uop_case}.dry.err")"
  uop_want_warn="Warning: Shared login settings are still installed without a valid owner record at $uop_owner_file. Uninstall would stop before making changes."

  if [[ $uop_dry_rc -ne 0 ]] ||
    [[ "$uop_dry_err" != *"$uop_want_warn"* ]] ||
    [[ "$uop_dry_out" != *"$uop_want_note"* || "$uop_dry_out" != *"$uop_want_guidance"* ||
      "$uop_dry_out" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uop_dry_out" == *"Would remove"* || "$uop_dry_out" == *"Skipping shared rollback"* ||
      "$uop_dry_out" == *".bash_profile"* || "$uop_dry_out" == *".zprofile"* ||
      "$uop_dry_out" == *"install-choices"* ]]; then
    uop_report+=" [$uop_case-dry: rc=$uop_dry_rc err=$uop_dry_err out=$uop_dry_out]"
  fi

  if [[ $uop_json_rc -ne 0 || -s "$uop_dir/${uop_case}.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, want_warn, want_note, want_guidance = sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is False, d
assert d["machine_owner_uid"] is None and d["needs_root"] is False, d
for key in ("pam", "gnome_session_type", "pam_keyring_state", "pam_login_base_state", "polkit", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
sf = d["state_files"]
assert sf["dir"] == f"{home}/.local/state/lightxdm", sf
assert sf["status"] == "kept" and sf["remove_dir_if_empty"] is False and sf["files"] == [], sf
assert d["actions"] == [], d["actions"]
assert d["warnings"] == [want_warn], d["warnings"]
assert len(d["notes"]) == 1, d["notes"]
note = d["notes"][0]
assert want_note in note and want_guidance in note and "--set-owner <user>" in note, note
assert "Then run the uninstall again from the owner\x27s account." in note, note
assert "Skipping shared rollback" not in note, note
' "$uop_json_out" "$uop_dir/home" "$uop_want_warn" "$uop_want_note" "$uop_want_guidance"; }; then
    uop_report+=" [$uop_case-json: rc=$uop_json_rc err=$(cat "$uop_dir/${uop_case}.json.err") out=$uop_json_out]"
  fi

  if [[ "$uop_case" == missing ]]; then
    set +e
    uop_ko_json="$(uop_run root "$uop_dir/shared" "$uop_owner_file" "$uop_dir/ko.json.err" "" --keyring-only --dry-run --json)"
    uop_ko_rc=$?
    set -e
    if [[ $uop_ko_rc -ne 0 || -s "$uop_dir/ko.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_warn, want_guidance = sys.argv[2], sys.argv[3]
assert d["keyring_only"] is True and d["target_home"] is None, d
assert d["state_files"]["dir"] is None and d["state_files"]["status"] == "kept-keyring-only", d["state_files"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [] and d["actions"] == [], d
assert d["warnings"] == [want_warn], d["warnings"]
assert len(d["notes"]) == 1 and want_guidance in d["notes"][0], d["notes"]
' "$uop_ko_json" "$uop_want_warn" "$uop_want_guidance"; }; then
      uop_report+=" [root-missing-ko-json: rc=$uop_ko_rc err=$(cat "$uop_dir/ko.json.err") out=$uop_ko_json]"
    fi
  fi
done

# Root control with no shared login state present: home cleanup preview is preserved.
rm -f -- "$uop_owner_file"
set +e
uop_empty_dry="$(uop_run root "$uop_dir/empty" "$uop_owner_file" "$uop_dir/empty.dry.err" "$uop_dir/home" --dry-run)"
uop_empty_dry_rc=$?
uop_empty_json="$(uop_run root "$uop_dir/empty" "$uop_owner_file" "$uop_dir/empty.json.err" "$uop_dir/home" --dry-run --json)"
uop_empty_json_rc=$?
set -e
if [[ $uop_empty_dry_rc -ne 0 || -s "$uop_dir/empty.dry.err" ]] ||
  [[ "$uop_empty_dry" != *"Skipping shared rollback"* ]] ||
  [[ "$uop_empty_dry" != *"Would remove $uop_dir/home/.bash_profile."* ]] ||
  [[ "$uop_empty_dry" != *"Would remove managed lightXDM TTY1 auto-start hook from $uop_dir/home/.zprofile"* ]] ||
  [[ "$uop_empty_dry" != *"Would remove $uop_dir/home/.local/state/lightxdm/install-choices."* ]]; then
  uop_report+=" [root-no-shared-dry: rc=$uop_empty_dry_rc err=$(cat "$uop_dir/empty.dry.err") out=$uop_empty_dry]"
fi
if [[ $uop_empty_json_rc -ne 0 || -s "$uop_dir/empty.json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["warnings"] == [], d["warnings"]
for key in ("pam", "gnome_session_type", "pam_keyring_state", "pam_login_base_state", "polkit", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove" and d["state_files"]["remove_dir_if_empty"] is True, d["state_files"]
' "$uop_empty_json" "$uop_dir/home"; }; then
  uop_report+=" [root-no-shared-json: rc=$uop_empty_json_rc err=$(cat "$uop_dir/empty.json.err") out=$uop_empty_json]"
fi

# Without root, a clean or unreadable login file still permits home cleanup.
if [[ $EUID -ne 0 ]]; then
  for uop_nr_case in missing corrupt; do
    rm -f -- "$uop_owner_file"
    if [[ "$uop_nr_case" == corrupt ]]; then
      printf 'not-a-uid\n' >"$uop_owner_file"
      chmod 644 -- "$uop_owner_file"
      chmod 000 -- "$uop_dir/empty/login"
    fi
    set +e
    uop_nr_dry="$(uop_run nonroot "$uop_dir/empty" "$uop_owner_file" "$uop_dir/nr-${uop_nr_case}.dry.err" "$uop_dir/home" --dry-run)"
    uop_nr_dry_rc=$?
    uop_nr_json="$(uop_run nonroot "$uop_dir/empty" "$uop_owner_file" "$uop_dir/nr-${uop_nr_case}.json.err" "$uop_dir/home" --dry-run --json)"
    uop_nr_json_rc=$?
    set -e
    chmod 644 -- "$uop_dir/empty/login"
    if [[ $uop_nr_dry_rc -ne 0 || -s "$uop_dir/nr-${uop_nr_case}.dry.err" ]] ||
      [[ "$uop_nr_dry" != *"Skipping shared rollback"* ]] ||
      [[ "$uop_nr_dry" != *"Would remove $uop_dir/home/.bash_profile."* ]] ||
      [[ "$uop_nr_dry" != *"Would remove $uop_dir/home/.local/state/lightxdm/install-choices."* ]]; then
      uop_report+=" [nonroot-$uop_nr_case-dry: rc=$uop_nr_dry_rc err=$(cat "$uop_dir/nr-${uop_nr_case}.dry.err") out=$uop_nr_dry]"
    fi
    if [[ $uop_nr_json_rc -ne 0 || -s "$uop_dir/nr-${uop_nr_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["warnings"] == [], d["warnings"]
for key in ("pam", "gnome_session_type", "pam_keyring_state", "pam_login_base_state", "polkit", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove" and d["state_files"]["remove_dir_if_empty"] is True, d["state_files"]
' "$uop_nr_json" "$uop_dir/home"; }; then
      uop_report+=" [nonroot-$uop_nr_case-json: rc=$uop_nr_json_rc err=$(cat "$uop_dir/nr-${uop_nr_case}.json.err") out=$uop_nr_json]"
    fi
  done
fi

if [[ -s "$STUB_LOG" ]]; then
  uop_report+=" [unexpected calls: $(cat "$STUB_LOG")]"
fi
if [[ "$(sha256sum -- "${uop_tracked_files[@]}")" != "$uop_hashes_before" ]]; then
  uop_report+=" [files-modified]"
fi

if [[ -z "$uop_report" ]]; then
  pass "uninstall --dry-run with and without root stops before home cleanup for confirmed shared settings without a valid owner"
else
  fail "uninstall --dry-run unowned shared login handling:$uop_report"
fi

# Case 60: Root uninstall (preview and live) stops before home cleanup when legacy override.conf,
# managed Polkit state, or a non-regular shared state entry exists without a valid owner record,
# while clean machines and foreign-only files still uninstall home files normally.
uod_dir="$TMP_DIR/root_unowned_detect"
rm -rf -- "$uod_dir"
mkdir -p "$uod_dir/owner"
chmod 755 -- "$uod_dir/owner"

uod_root_runner=()
uod_root_script="$REPO_ROOT/uninstall.sh"
uod_path="$STUB_BIN:$PATH"
if [[ $EUID -eq 0 ]]; then
  uod_root_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  uod_root_runner=(unshare -r bash)
else
  uod_sim="$uod_dir/sim"
  mkdir -p "$uod_sim/lib" "$uod_sim/bin"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/uninstall.sh" >"$uod_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/common.sh" >"$uod_sim/lib/common.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/uninstall-home.sh" >"$uod_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$uod_sim/lib/disk-initramfs.sh"
  ln -s "$REPO_ROOT/lib/disk-password.sh" "$uod_sim/lib/disk-password.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$uod_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$uod_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$uod_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$uod_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$uod_sim/enable-autologin.sh"
  cat >"$uod_sim/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && -n "${UOD_SIM_UID:-}" && "${2:-}" == "$UOD_SIM_UID" && -n "${TARGET_HOME:-}" ]]; then
  printf 'testuser:x:%s:1001::%s:/bin/bash\n' "$UOD_SIM_UID" "$TARGET_HOME"
  exit 0
fi
exec "$UOD_ORIG_STUB_BIN/getent" "$@"
EOF
  chmod +x "$uod_sim/bin/getent"
  uod_path="$uod_sim/bin:$uod_path"
  uod_root_runner=(bash)
  uod_root_script="$uod_sim/uninstall.sh"
fi
if [[ $can_unshare -eq 0 ]]; then
  mkdir -p "$uod_dir/bin"
  cat >"$uod_dir/bin/setpriv" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $3 $5 $6 $7" == "--reuid --regid --init-groups --reset-env --" ]] || exit 1
exec env -i "${@:8}"
EOF
  chmod +x "$uod_dir/bin/setpriv"
  uod_path="$uod_dir/bin:$uod_path"
fi
printf -v uod_cmd_install 'bash %q' "${uod_root_script%/*}/install.sh"
uod_owner_file="$uod_dir/owner/owner-uid"

uod_setup_case() {
  local case_dir="$1"
  rm -rf -- "$case_dir"
  mkdir -p "$case_dir/home/.local/state/lightxdm" "$case_dir/shared/getty.d"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$case_dir/home/.bash_profile"
  cat >"$case_dir/home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
  printf 'de=i3\nno_packages=1\n' >"$case_dir/home/.local/state/lightxdm/install-choices"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$case_dir/shared/login"
}

uod_run_root() {
  local case_dir="$1" err_file="$2"
  shift 2
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
    HOME="$case_dir/home" TARGET_HOME="$case_dir/home" \
    MACHINE_OWNER_FILE="$uod_owner_file" \
    UOD_SIM_UID="$EUID" UOD_ORIG_STUB_BIN="$STUB_BIN" \
    PATH="$uod_path" \
    LOGIN_FILE="$case_dir/shared/login" \
    GNOME_SESSION_TYPE_DEST="$case_dir/shared/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$case_dir/shared/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$case_dir/shared/pam-login-base" \
    DM_STATE_FILE="$case_dir/shared/dm-state" \
    DISPLAY_MANAGER_LINK="$case_dir/shared/no-link" \
    OVERRIDE_DIR="$case_dir/shared/getty.d" \
    POLKIT_RULE="$case_dir/shared/49-nopasswd.rules" \
    "${uod_root_runner[@]}" "$uod_root_script" "$@" 2>"$err_file"
}

uod_want_warn="Warning: Shared login settings are still installed without a valid owner record at $uod_owner_file. Uninstall would stop before making changes."
uod_want_err="Error: Shared login settings are still installed without a valid owner record at $uod_owner_file."
uod_want_note="Machine login owner: unassigned."
uod_want_guidance="sudo $uod_cmd_install --set-owner <user>."
uod_report=""

for uod_case in legacy-override legacy-override-expanded polkit-rule polkit-bak polkit-absent state-dir-dm state-dir-keyring state-fifo-base; do
  uod_case_dir="$uod_dir/$uod_case"
  uod_setup_case "$uod_case_dir"
  uod_check_path=""
  uod_check_kind="file"
  case "$uod_case" in
    legacy-override)
      uod_check_path="$uod_case_dir/shared/getty.d/override.conf"
      # shellcheck disable=SC2016  # $TERM is literal systemd syntax
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
        >"$uod_check_path"
      ;;
    legacy-override-expanded)
      uod_check_path="$uod_case_dir/shared/getty.d/override.conf"
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I linux\n' \
        >"$uod_check_path"
      ;;
    polkit-rule)
      uod_check_path="$uod_case_dir/shared/49-nopasswd.rules"
      cp -- "$POLKIT_RULE_SRC" "$uod_check_path"
      ;;
    polkit-bak)
      uod_check_path="$uod_case_dir/shared/49-nopasswd.rules.lightxdm.bak"
      printf '// original polkit rule\n' >"$uod_check_path"
      ;;
    polkit-absent)
      uod_check_path="$uod_case_dir/shared/49-nopasswd.rules.lightxdm.absent"
      : >"$uod_check_path"
      printf '// user-edited polkit rule\n' >"$uod_case_dir/shared/49-nopasswd.rules"
      ;;
    state-dir-dm)
      uod_check_path="$uod_case_dir/shared/dm-state"
      uod_check_kind=dir
      mkdir -p "$uod_check_path"
      ;;
    state-dir-keyring)
      uod_check_path="$uod_case_dir/shared/pam-keyring"
      uod_check_kind=dir
      mkdir -p "$uod_check_path"
      ;;
    state-fifo-base)
      uod_check_path="$uod_case_dir/shared/pam-login-base"
      uod_check_kind=fifo
      mkfifo "$uod_check_path"
      ;;
  esac

  uod_home_files=(
    "$uod_case_dir/home/.bash_profile"
    "$uod_case_dir/home/.zprofile"
    "$uod_case_dir/home/.local/state/lightxdm/install-choices"
  )
  uod_home_before="$(sha256sum -- "${uod_home_files[@]}")"
  uod_file_before=""
  if [[ "$uod_check_kind" == file ]]; then
    uod_file_before="$(sha256sum -- "$uod_check_path")"
  fi

  : >"$STUB_LOG"
  set +e
  uod_dry_out="$(uod_run_root "$uod_case_dir" "$uod_case_dir/dry.err" --dry-run)"
  uod_dry_rc=$?
  uod_json_out="$(uod_run_root "$uod_case_dir" "$uod_case_dir/json.err" --dry-run --json)"
  uod_json_rc=$?
  uod_live_out="$(uod_run_root "$uod_case_dir" "$uod_case_dir/live.err")"
  uod_live_rc=$?
  set -e
  uod_dry_err="$(cat "$uod_case_dir/dry.err")"
  uod_live_err="$(cat "$uod_case_dir/live.err")"

  if [[ $uod_dry_rc -ne 0 ]] ||
    [[ "$uod_dry_err" != *"$uod_want_warn"* ]] ||
    [[ "$uod_dry_out" != *"$uod_want_note"* || "$uod_dry_out" != *"$uod_want_guidance"* ||
      "$uod_dry_out" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uod_dry_out" == *"Would remove"* || "$uod_dry_out" == *"Skipping shared rollback"* ||
      "$uod_dry_out" == *".bash_profile"* || "$uod_dry_out" == *".zprofile"* ||
      "$uod_dry_out" == *"install-choices"* ]]; then
    uod_report+=" [$uod_case-dry: rc=$uod_dry_rc err=$uod_dry_err out=$uod_dry_out]"
  fi

  if [[ $uod_json_rc -ne 0 || -s "$uod_case_dir/json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, want_warn, want_note, want_guidance = sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is False, d
assert d["machine_owner_uid"] is None and d["needs_root"] is False, d
for key in ("pam", "gnome_session_type", "pam_keyring_state", "pam_login_base_state", "polkit", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
sf = d["state_files"]
assert sf["dir"] == f"{home}/.local/state/lightxdm", sf
assert sf["status"] == "kept" and sf["remove_dir_if_empty"] is False and sf["files"] == [], sf
assert d["actions"] == [], d["actions"]
assert d["warnings"] == [want_warn], d["warnings"]
assert len(d["notes"]) == 1, d["notes"]
note = d["notes"][0]
assert want_note in note and want_guidance in note and "Then run the uninstall again from the owner\x27s account." in note, note
assert "Skipping shared rollback" not in note, note
' "$uod_json_out" "$uod_case_dir/home" "$uod_want_warn" "$uod_want_note" "$uod_want_guidance"; }; then
    uod_report+=" [$uod_case-json: rc=$uod_json_rc err=$(cat "$uod_case_dir/json.err") out=$uod_json_out]"
  fi

  if [[ $uod_live_rc -eq 0 ]] ||
    [[ "$uod_live_err" != *"$uod_want_err"* || "$uod_live_err" != *"$uod_want_note"* ||
      "$uod_live_err" != *"$uod_want_guidance"* ||
      "$uod_live_err" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uod_live_out" == *"Home uninstall complete."* || "$uod_live_out" == *"Removing"* ]] ||
    [[ "$(sha256sum -- "${uod_home_files[@]}" 2>/dev/null)" != "$uod_home_before" ]] ||
    { [[ "$uod_check_kind" == file ]] && [[ "$(sha256sum -- "$uod_check_path" 2>/dev/null)" != "$uod_file_before" ]]; } ||
    { [[ "$uod_check_kind" == dir ]] && [[ ! -d "$uod_check_path" ]]; } ||
    { [[ "$uod_check_kind" == fifo ]] && [[ ! -p "$uod_check_path" ]]; } ||
    [[ -s "$STUB_LOG" ]]; then
    uod_report+=" [$uod_case-live: rc=$uod_live_rc err=$uod_live_err out=$uod_live_out log=$(cat "$STUB_LOG")]"
  fi
done

# Controls: clean machine and foreign-only override.conf + foreign-only Polkit rule still uninstall home files normally.
for uod_ctrl in clean foreign-only; do
  uod_ctrl_dir="$uod_dir/ctrl_$uod_ctrl"
  uod_setup_case "$uod_ctrl_dir"
  if [[ "$uod_ctrl" == foreign-only ]]; then
    printf '[Service]\nEnvironment=CUSTOM=1\n' >"$uod_ctrl_dir/shared/getty.d/override.conf"
    printf '// foreign admin polkit rule\n' >"$uod_ctrl_dir/shared/49-nopasswd.rules"
  fi

  : >"$STUB_LOG"
  set +e
  uod_ctrl_dry="$(uod_run_root "$uod_ctrl_dir" "$uod_ctrl_dir/dry.err" --dry-run)"
  uod_ctrl_dry_rc=$?
  uod_ctrl_json="$(uod_run_root "$uod_ctrl_dir" "$uod_ctrl_dir/json.err" --dry-run --json)"
  uod_ctrl_json_rc=$?
  uod_ctrl_live="$(uod_run_root "$uod_ctrl_dir" "$uod_ctrl_dir/live.err")"
  uod_ctrl_live_rc=$?
  set -e
  uod_ctrl_live_err="$(cat "$uod_ctrl_dir/live.err")"

  if [[ $uod_ctrl_dry_rc -ne 0 || -s "$uod_ctrl_dir/dry.err" ]] ||
    [[ "$uod_ctrl_dry" != *"Skipping shared rollback"* ]] ||
    [[ "$uod_ctrl_dry" != *"Would remove $uod_ctrl_dir/home/.bash_profile."* ]] ||
    [[ "$uod_ctrl_dry" != *"Would remove $uod_ctrl_dir/home/.local/state/lightxdm/install-choices."* ]]; then
    uod_report+=" [ctrl-$uod_ctrl-dry: rc=$uod_ctrl_dry_rc err=$(cat "$uod_ctrl_dir/dry.err") out=$uod_ctrl_dry]"
  fi

  if [[ $uod_ctrl_json_rc -ne 0 || -s "$uod_ctrl_dir/json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove" and d["state_files"]["remove_dir_if_empty"] is True, d["state_files"]
' "$uod_ctrl_json" "$uod_ctrl_dir/home"; }; then
    uod_report+=" [ctrl-$uod_ctrl-json: rc=$uod_ctrl_json_rc err=$(cat "$uod_ctrl_dir/json.err") out=$uod_ctrl_json]"
  fi

  if [[ $uod_ctrl_live_rc -ne 0 || -s "$STUB_LOG" ]] ||
    [[ "$uod_ctrl_live_err" != *"Skipping shared rollback"* || "$uod_ctrl_live_err" == *"Shared login settings are still installed"* ]] ||
    [[ "$uod_ctrl_live" != *"Home uninstall complete."* ]] ||
    [[ -e "$uod_ctrl_dir/home/.bash_profile" || -e "$uod_ctrl_dir/home/.local/state/lightxdm/install-choices" ]] ||
    [[ ! -f "$uod_ctrl_dir/home/.zprofile" ]] ||
    grep -Fq "lightXDM TTY1 auto-start" "$uod_ctrl_dir/home/.zprofile" ||
    ! grep -Fq "# user zsh config" "$uod_ctrl_dir/home/.zprofile" ||
    { [[ "$uod_ctrl" == foreign-only ]] &&
      { [[ "$(<"$uod_ctrl_dir/shared/getty.d/override.conf")" != $'[Service]\nEnvironment=CUSTOM=1' ]] ||
        [[ "$(<"$uod_ctrl_dir/shared/49-nopasswd.rules")" != "// foreign admin polkit rule" ]]; }; }; then
    uod_report+=" [ctrl-$uod_ctrl-live: rc=$uod_ctrl_live_rc err=$uod_ctrl_live_err out=$uod_ctrl_live log=$(cat "$STUB_LOG")]"
  fi
done

if [[ -z "$uod_report" ]]; then
  pass "root uninstall blocks unowned legacy override.conf, Polkit state, and non-regular state entries while preserving clean-machine home cleanup"
else
  fail "root uninstall unowned shared state detection:$uod_report"
fi

# Case 61: uninstall.sh --dry-run [--json] rejects TARGET_HOME owned by UID 0, an unmapped UID,
# or an account with GID 0 (matching live mode) without emitting a shared rollback or home cleanup
# plan, while keeping valid user TARGET_HOME previews and direct-root --keyring-only --dry-run.
bth_dir="$TMP_DIR/dry_bad_target_home"
rm -rf -- "$bth_dir"
mkdir -p "$bth_dir/home/.local/state/lightxdm" "$bth_dir/owner" "$bth_dir/shared/getty.d" "$bth_dir/bin"
chmod 755 -- "$bth_dir/owner"

cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$bth_dir/home/.bash_profile"
printf '# original bash_profile\n' >"$bth_dir/home/.bash_profile.lightxdm.bak"
cat >"$bth_dir/home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
printf 'de=i3\nno_packages=1\n' >"$bth_dir/home/.local/state/lightxdm/install-choices"

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
  >"$bth_dir/shared/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
  'auth       [default=ignore]   pam_gnome_keyring.so' \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$bth_dir/shared/login"
printf 'gnome\n' >"$bth_dir/shared/pam-keyring"
printf 'sddm.service\n' >"$bth_dir/shared/dm-state"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
  >"$bth_dir/shared/getty.d/lightxdm-autologin.conf"
cp -- "$POLKIT_RULE_SRC" "$bth_dir/shared/49-nopasswd.rules"

cat >"$bth_dir/bin/stat" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${BTH_STAT_UID:-}" && $# -eq 4 && "$1 $2 $3" == "-c %u --" && "$4" == "${TARGET_HOME:-}" ]]; then
  printf '%s\n' "$BTH_STAT_UID"
  exit 0
fi
exec "$BTH_ORIG_STUB_BIN/stat" "$@"
EOF
cat >"$bth_dir/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  case "${2:-}" in
    0)
      printf 'root:x:0:0:root:/root:/bin/bash\n'
      exit 0
      ;;
    98765)
      exit 2
      ;;
    "${BTH_VALID_UID:-}")
      if [[ -n "${BTH_VALID_UID:-}" && -n "${TARGET_HOME:-}" ]]; then
        printf 'testuser:x:%s:%s::%s:/bin/bash\n' "$BTH_VALID_UID" "${BTH_VALID_GID:-1001}" "$TARGET_HOME"
        exit 0
      fi
      ;;
  esac
fi
exec "$BTH_ORIG_STUB_BIN/getent" "$@"
EOF
chmod +x "$bth_dir/bin/stat" "$bth_dir/bin/getent"

bth_root_uid=1000
bth_root_real_uid0=1
bth_root_runner=()
bth_root_script="$REPO_ROOT/uninstall.sh"
if [[ $EUID -eq 0 ]]; then
  bth_root_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  bth_root_runner=(unshare -r bash)
else
  bth_sim="$bth_dir/sim"
  mkdir -p "$bth_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/uninstall.sh" >"$bth_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/common.sh" >"$bth_sim/lib/common.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/uninstall-home.sh" >"$bth_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$bth_sim/lib/disk-initramfs.sh"
  ln -s "$REPO_ROOT/lib/disk-password.sh" "$bth_sim/lib/disk-password.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$bth_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$bth_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$bth_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$bth_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$bth_sim/enable-autologin.sh"
  bth_root_runner=(bash)
  bth_root_script="$bth_sim/uninstall.sh"
  bth_root_uid="$EUID"
  bth_root_real_uid0=0
fi

bth_root_owner_file="$bth_dir/owner/root-owner-uid"
printf '%s\n' "$bth_root_uid" >"$bth_root_owner_file"
chmod 644 -- "$bth_root_owner_file"
bth_nonroot_owner_file="$bth_dir/owner/nonroot-owner-uid"
if [[ $EUID -ne 0 ]]; then
  printf '%s\n' "$EUID" >"$bth_nonroot_owner_file"
  chmod 644 -- "$bth_nonroot_owner_file"
fi

bth_run() {
  local mode="$1" target_home="$2" stat_uid="$3" valid_gid="$4" err_file="$5"
  shift 5
  local -a runner=(bash) env_args=(-u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID -u BTH_STAT_UID)
  local script="$REPO_ROOT/uninstall.sh" owner_file="$bth_nonroot_owner_file" valid_uid="$EUID"
  if [[ "$mode" == root ]]; then
    runner=("${bth_root_runner[@]}")
    script="$bth_root_script"
    owner_file="$bth_root_owner_file"
    valid_uid="$bth_root_uid"
  fi
  if [[ -n "$target_home" ]]; then
    env_args+=(TARGET_HOME="$target_home")
  else
    env_args+=(-u TARGET_HOME)
  fi
  if [[ -n "$stat_uid" ]]; then
    if [[ "$mode" == root && $bth_root_real_uid0 -eq 1 ]]; then
      env_args+=(STUB_HOME_UID="$stat_uid")
    else
      env_args+=(BTH_STAT_UID="$stat_uid")
    fi
  fi
  env "${env_args[@]}" \
    HOME="$bth_dir/home" \
    MACHINE_OWNER_FILE="$owner_file" \
    BTH_ORIG_STUB_BIN="$STUB_BIN" \
    BTH_VALID_UID="$valid_uid" \
    BTH_VALID_GID="$valid_gid" \
    PATH="$bth_dir/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$bth_dir/shared/login" \
    GNOME_SESSION_TYPE_DEST="$bth_dir/shared/missing-gnome" \
    PAM_KEYRING_STATE="$bth_dir/shared/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$bth_dir/shared/missing-base" \
    DM_STATE_FILE="$bth_dir/shared/dm-state" \
    DISPLAY_MANAGER_LINK="$bth_dir/shared/no-link" \
    OVERRIDE_DIR="$bth_dir/shared/getty.d" \
    POLKIT_RULE="$bth_dir/shared/49-nopasswd.rules" \
    "${runner[@]}" "$script" "$@" 2>"$err_file"
}

bth_tracked_files=(
  "$bth_dir/home/.bash_profile"
  "$bth_dir/home/.bash_profile.lightxdm.bak"
  "$bth_dir/home/.zprofile"
  "$bth_dir/home/.local/state/lightxdm/install-choices"
  "$bth_dir/shared/login"
  "$bth_dir/shared/login.lightxdm.bak"
  "$bth_dir/shared/pam-keyring"
  "$bth_dir/shared/dm-state"
  "$bth_dir/shared/getty.d/lightxdm-autologin.conf"
  "$bth_dir/shared/49-nopasswd.rules"
)
bth_hashes_before="$(sha256sum -- "${bth_tracked_files[@]}")"
bth_report=""

bth_modes=(root)
if [[ $EUID -ne 0 ]]; then
  bth_modes=(nonroot root)
fi

for bth_mode in "${bth_modes[@]}"; do
  for bth_case in uid0 unmapped gid0; do
    bth_stat_uid=""
    bth_gid="1001"
    bth_want_err="Error: Could not resolve a non-root UID and GID for $bth_dir/home."
    case "$bth_case" in
      uid0) bth_stat_uid="0" ;;
      unmapped)
        bth_stat_uid="98765"
        bth_want_err="Error: Could not resolve the account owning $bth_dir/home."
        ;;
      gid0) bth_gid="0" ;;
    esac
    for bth_fmt in dry json; do
      bth_args=(--dry-run)
      [[ "$bth_fmt" != json ]] || bth_args+=(--json)
      bth_err_file="$bth_dir/${bth_mode}-${bth_case}-${bth_fmt}.err"
      : >"$STUB_LOG"
      set +e
      bth_out="$(bth_run "$bth_mode" "$bth_dir/home" "$bth_stat_uid" "$bth_gid" "$bth_err_file" "${bth_args[@]}")"
      bth_rc=$?
      set -e
      bth_err="$(cat -- "$bth_err_file")"
      if [[ $bth_rc -eq 0 || -n "$bth_out" || -s "$STUB_LOG" ]] ||
        [[ "$bth_err" != *"$bth_want_err"* ]] ||
        [[ "$bth_err" == *"Dry run:"* || "$bth_err" == *"Would restore"* ||
          "$bth_err" == *"Would remove"* || "$bth_err" == *"Would disable"* ||
          "$bth_err" == *"Would re-enable"* || "$bth_err" == *"Would release"* ]]; then
        bth_report+=" [$bth_mode-$bth_case-$bth_fmt: rc=$bth_rc err=$bth_err out=$bth_out log=$(cat "$STUB_LOG")]"
      fi
    done
  done

  # Control: a valid user TARGET_HOME still previews shared rollback and home cleanup cleanly.
  bth_valid_uid="$bth_root_uid"
  [[ "$bth_mode" != nonroot ]] || bth_valid_uid="$EUID"
  : >"$STUB_LOG"
  set +e
  bth_ok_dry="$(bth_run "$bth_mode" "$bth_dir/home" "" "1001" "$bth_dir/${bth_mode}-ok-dry.err" --dry-run)"
  bth_ok_dry_rc=$?
  bth_ok_json="$(bth_run "$bth_mode" "$bth_dir/home" "" "1001" "$bth_dir/${bth_mode}-ok-json.err" --dry-run --json)"
  bth_ok_json_rc=$?
  set -e
  if [[ $bth_ok_dry_rc -ne 0 || -s "$bth_dir/${bth_mode}-ok-dry.err" ]] ||
    grep -Eq '^systemctl (enable|disable|link|daemon-reload)' "$STUB_LOG" ||
    [[ "$bth_ok_dry" != *"Dry run: no files or systemd units will be modified."* ||
      "$bth_ok_dry" != *"Would restore $bth_dir/shared/login from backup"* ||
      "$bth_ok_dry" != *"Would restore $bth_dir/home/.bash_profile from backup."* ||
      "$bth_ok_dry" != *"Would remove managed lightXDM TTY1 auto-start hook from $bth_dir/home/.zprofile"* ||
      "$bth_ok_dry" != *"Would remove $bth_dir/home/.local/state/lightxdm/install-choices."* ||
      "$bth_ok_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
    bth_report+=" [$bth_mode-valid-dry: rc=$bth_ok_dry_rc err=$(cat "$bth_dir/${bth_mode}-ok-dry.err") out=$bth_ok_dry]"
  fi
  if [[ $bth_ok_json_rc -ne 0 || -s "$bth_dir/${bth_mode}-ok-json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, owner_uid = sys.argv[2], int(sys.argv[3])
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is False, d
assert d["target_home"] == home and d["machine_owner_uid"] == owner_uid, d
assert d["warnings"] == [], d["warnings"]
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["polkit"]["status"] == "remove", d["polkit"]
assert d["autologin"]["status"] == "disable", d["autologin"]
assert d["display_managers"]["status"] == "reenable", d["display_managers"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove", d["state_files"]
assert any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$bth_ok_json" "$bth_dir/home" "$bth_valid_uid"; }; then
    bth_report+=" [$bth_mode-valid-json: rc=$bth_ok_json_rc err=$(cat "$bth_dir/${bth_mode}-ok-json.err") out=$bth_ok_json]"
  fi
done

# Control: direct-root --keyring-only --dry-run [--json] inspects no TARGET_HOME and keeps existing output.
: >"$STUB_LOG"
set +e
bth_ko_dry="$(bth_run root "" "" "1001" "$bth_dir/root-ko-dry.err" --keyring-only --dry-run)"
bth_ko_dry_rc=$?
bth_ko_json="$(bth_run root "" "" "1001" "$bth_dir/root-ko-json.err" --keyring-only --dry-run --json)"
bth_ko_json_rc=$?
set -e
if [[ $bth_ko_dry_rc -ne 0 || -s "$bth_dir/root-ko-dry.err" || -s "$STUB_LOG" ]] ||
  [[ "$bth_ko_dry" != *"Would restore $bth_dir/shared/login from backup"* ||
    "$bth_ko_dry" != *"Would remove $bth_dir/shared/pam-keyring."* ||
    "$bth_ko_dry" != *"Dry run (--keyring-only): dotfiles, autologin, the Polkit rule and display managers would stay unchanged."* ||
    "$bth_ko_dry" == *".bash_profile"* || "$bth_ko_dry" == *"sddm.service"* ]]; then
  bth_report+=" [root-ko-dry: rc=$bth_ko_dry_rc err=$(cat "$bth_dir/root-ko-dry.err") out=$bth_ko_dry log=$(cat "$STUB_LOG")]"
fi
if [[ $bth_ko_json_rc -ne 0 || -s "$bth_dir/root-ko-json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
owner_uid = int(sys.argv[2])
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is True, d
assert d["target_home"] is None and d["machine_owner_uid"] == owner_uid, d
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["pam_keyring_state"]["status"] == "remove", d["pam_keyring_state"]
assert d["polkit"]["status"] == "kept-keyring-only", d["polkit"]
assert d["autologin"]["status"] == "kept-keyring-only", d["autologin"]
assert d["display_managers"]["status"] == "kept-keyring-only", d["display_managers"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [], d
assert d["state_files"]["dir"] is None and d["state_files"]["status"] == "kept-keyring-only", d["state_files"]
' "$bth_ko_json" "$bth_root_uid"; }; then
  bth_report+=" [root-ko-json: rc=$bth_ko_json_rc err=$(cat "$bth_dir/root-ko-json.err") out=$bth_ko_json]"
fi

if [[ "$(sha256sum -- "${bth_tracked_files[@]}")" != "$bth_hashes_before" ]]; then
  bth_report+=" [files-modified]"
fi

if [[ -z "$bth_report" ]]; then
  pass "uninstall --dry-run rejects UID 0, unmapped UID, and GID 0 TARGET_HOME while preserving valid and direct-root --keyring-only previews"
else
  fail "uninstall --dry-run target-home account validation:$bth_report"
fi

# Case 62: Under real root (unshare -r), uninstall.sh --dry-run and --dry-run --json drop
# privileges to target_uid:target_gid via setpriv just like live uninstall_home, so mode-000
# home dotfiles, backups, config directories, and state directories report comparison/access
# failure with needs_root=false, withhold ownership release, and match live uninstall_home,
# while accessible homes still preview and complete full rollback cleanly.
if [[ $can_unshare -eq 0 ]]; then
  skip "root uninstall --dry-run drops privileges to target_uid to match live uninstall_home (unshare -r unavailable)"
else
  rhp_dir="$TMP_DIR/root_home_preview"
  rm -rf -- "$rhp_dir"
  mkdir -p "$rhp_dir"
  rhp_runner=(unshare -r bash)
  [[ $EUID -ne 0 ]] || rhp_runner=(bash)

  rhp_orig=$'# original user bash_profile\nexport RHP_ORIG=1\n'
  rhp_edited=$'# edited user bash_profile\nexport RHP_EDITED=1\n'
  printf '%s' "$rhp_orig" >"$rhp_dir/expected.orig"
  printf '%s' "$rhp_edited" >"$rhp_dir/expected.edited"

  rhp_setup_case() {
    local case_dir="$1"
    rm -rf -- "$case_dir"
    mkdir -p "$case_dir/home" "$case_dir/state/lightxdm" "$case_dir/owner" "$case_dir/shared/getty.d"
    chmod 755 -- "$case_dir/owner"
    printf '1000\n' >"$case_dir/owner/owner-uid"
    chmod 644 -- "$case_dir/owner/owner-uid"
    printf '%s\n' "$case_dir/state" >"$case_dir/home/.lightxdm-state-home"
    printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
      >"$case_dir/shared/login.lightxdm.bak"
    printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
      'auth       [default=ignore]   pam_gnome_keyring.so' \
      'session    include      system-local-login' \
      'session    optional   pam_gnome_keyring.so auto_start' >"$case_dir/shared/login"
    printf 'gnome\n' >"$case_dir/shared/pam-keyring"
    # shellcheck disable=SC2016  # $TERM is literal systemd syntax
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
      >"$case_dir/shared/getty.d/lightxdm-autologin.conf"
    cp -- "$POLKIT_RULE_SRC" "$case_dir/shared/49-nopasswd.rules"
  }

  rhp_run() {
    local case_dir="$1" err_file="$2"
    shift 2
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
      HOME="$case_dir/home" TARGET_HOME="$case_dir/home" \
      MACHINE_OWNER_FILE="$case_dir/owner/owner-uid" \
      PATH="$STUB_BIN:$PATH" \
      LOGIN_FILE="$case_dir/shared/login" \
      GNOME_SESSION_TYPE_DEST="$case_dir/shared/missing-gnome" \
      PAM_KEYRING_STATE="$case_dir/shared/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$case_dir/shared/missing-base" \
      DM_STATE_FILE="$case_dir/shared/missing-dm" \
      DISPLAY_MANAGER_LINK="$case_dir/shared/no-link" \
      OVERRIDE_DIR="$case_dir/shared/getty.d" \
      POLKIT_RULE="$case_dir/shared/49-nopasswd.rules" \
      "${rhp_runner[@]}" "$REPO_ROOT/uninstall.sh" "$@" 2>"$err_file"
  }

  rhp_report=""

  for rhp_case in dotfile-with-bak dotfile-absent-and-bare backup-mode000 config-dir-mode000 state-dir-mode000 accessible-control; do
    rhp_case_dir="$rhp_dir/$rhp_case"
    rhp_home="$rhp_case_dir/home"
    rhp_state="$rhp_case_dir/state"
    rhp_setup_case "$rhp_case_dir"
    rhp_restore_paths=()
    rhp_restore_modes=()

    case "$rhp_case" in
      dotfile-with-bak)
        printf '%s' "$rhp_edited" >"$rhp_home/.bash_profile"
        printf '%s' "$rhp_orig" >"$rhp_home/.bash_profile.lightxdm.bak"
        printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        chmod 000 -- "$rhp_home/.bash_profile"
        rhp_restore_paths=("$rhp_home/.bash_profile")
        rhp_restore_modes=(600)
        ;;
      dotfile-absent-and-bare)
        cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$rhp_home/.xinitrc"
        : >"$rhp_home/.xinitrc.lightxdm.absent"
        cp -- "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$rhp_home/.wayland-session"
        cat >"$rhp_home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
        printf '0000000000000000000000000000000000000000000000000000000000000000  .xinitrc\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        chmod 000 -- "$rhp_home/.xinitrc" "$rhp_home/.wayland-session" "$rhp_home/.zprofile"
        rhp_restore_paths=("$rhp_home/.xinitrc" "$rhp_home/.wayland-session" "$rhp_home/.zprofile")
        rhp_restore_modes=(600 600 600)
        ;;
      backup-mode000)
        cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$rhp_home/.bash_profile"
        printf '%s' "$rhp_orig" >"$rhp_home/.bash_profile.lightxdm.bak"
        printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        chmod 000 -- "$rhp_home/.bash_profile.lightxdm.bak"
        rhp_restore_paths=("$rhp_home/.bash_profile.lightxdm.bak")
        rhp_restore_modes=(600)
        ;;
      config-dir-mode000)
        mkdir -p "$rhp_home/.config/autostart" "$rhp_home/.config/fish"
        cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" \
          "$rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
        cat >"$rhp_home/.config/fish/config.fish" <<'EOF'
# user fish config
# >>> lightXDM TTY1 auto-start >>>
echo fish
# <<< lightXDM TTY1 auto-start <<<
EOF
        printf '0000000000000000000000000000000000000000000000000000000000000000  .config/autostart/lightxdm-gpg-agent-tty.desktop\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        chmod 000 -- "$rhp_home/.config"
        rhp_restore_paths=("$rhp_home/.config")
        rhp_restore_modes=(755)
        ;;
      state-dir-mode000)
        printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        printf '.config/custom/hook.zsh\n' >"$rhp_state/lightxdm/installed-shell-hooks"
        printf 'de=i3\nno_packages=1\n' >"$rhp_state/lightxdm/install-choices"
        chmod 000 -- "$rhp_state/lightxdm"
        rhp_restore_paths=("$rhp_state/lightxdm")
        rhp_restore_modes=(755)
        ;;
      accessible-control)
        cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$rhp_home/.bash_profile"
        printf '%s' "$rhp_orig" >"$rhp_home/.bash_profile.lightxdm.bak"
        cat >"$rhp_home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
        printf 'de=i3\nno_packages=1\n' >"$rhp_state/lightxdm/install-choices"
        printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
          >"$rhp_state/lightxdm/installed-dotfiles"
        ;;
    esac

    set +e
    rhp_dry_out="$(rhp_run "$rhp_case_dir" "$rhp_case_dir/dry.err" --dry-run)"
    rhp_dry_rc=$?
    rhp_json_out="$(rhp_run "$rhp_case_dir" "$rhp_case_dir/json.err" --dry-run --json)"
    rhp_json_rc=$?
    rhp_live_out="$(rhp_run "$rhp_case_dir" "$rhp_case_dir/live.err")"
    rhp_live_rc=$?
    set -e

    rhp_modes_after=()
    for ((rhp_i = 0; rhp_i < ${#rhp_restore_paths[@]}; rhp_i++)); do
      rhp_modes_after+=("$(stat -c '%a' -- "${rhp_restore_paths[$rhp_i]}" 2>/dev/null || true)")
      chmod "${rhp_restore_modes[$rhp_i]}" -- "${rhp_restore_paths[$rhp_i]}" 2>/dev/null || true
    done
    rhp_dry_err="$(cat -- "$rhp_case_dir/dry.err")"
    rhp_live_err="$(cat -- "$rhp_case_dir/live.err")"

    case "$rhp_case" in
      dotfile-with-bak)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot compare $rhp_home/.bash_profile against lightXDM templates; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched."* ]] ||
          [[ "$rhp_dry_out" != *"Skipped check on $rhp_home/.bash_profile (comparison failed; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched)."* ]] ||
          [[ "$rhp_dry_out" != *"Would keep $rhp_state/lightxdm/installed-dotfiles for retry."* ]] ||
          [[ "$rhp_dry_out" == *"Would restore $rhp_home/.bash_profile"* || "$rhp_dry_out" == *"Would save edited"* ||
            "$rhp_dry_out" == *"without root"* || "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
assert d["machine_owner_uid"] == 1000, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
bp = dots[".bash_profile"]
assert bp["action"] == "unknown-compare-failed", bp
assert bp["edited_backup"] is None, bp
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "keep" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "keep" and sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert any(f"Cannot compare {home}/.bash_profile" in w for w in d["warnings"]), d["warnings"]
assert not any(f"Would restore {home}/.bash_profile" in a or "Would save edited" in a or "without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[0]}" != "0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot compare $rhp_home/.bash_profile against lightXDM templates; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          ! cmp -s -- "$rhp_home/.bash_profile" "$rhp_dir/expected.edited" ||
          ! cmp -s -- "$rhp_home/.bash_profile.lightxdm.bak" "$rhp_dir/expected.orig" ||
          compgen -G "$rhp_home/.bash_profile.lightxdm-edited*" >/dev/null ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc mode=${rhp_modes_after[0]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      dotfile-absent-and-bare)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_home/.zprofile; skipping shell hook cleanup."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot compare $rhp_home/.xinitrc against lightXDM templates; leaving $rhp_home/.xinitrc untouched."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot compare $rhp_home/.wayland-session against lightXDM templates; leaving $rhp_home/.wayland-session untouched."* ]] ||
          [[ "$rhp_dry_out" != *"Would keep $rhp_state/lightxdm/installed-dotfiles for retry."* ]] ||
          [[ "$rhp_dry_out" == *"Would remove $rhp_home/.xinitrc."* || "$rhp_dry_out" == *"Would remove $rhp_home/.xinitrc.lightxdm.absent."* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.wayland-session."* ||
            "$rhp_dry_out" == *"Would remove managed lightXDM TTY1 auto-start hook from $rhp_home/.zprofile"* ||
            "$rhp_dry_out" == *"without root"* || "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".xinitrc"]["action"] == "unknown-compare-failed" and dots[".xinitrc"]["remove_absent_marker"] is False, dots[".xinitrc"]
assert dots[".wayland-session"]["action"] == "unknown-compare-failed", dots[".wayland-session"]
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "unknown-access-failed", hooks
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "keep" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "keep" and sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert not any("without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[*]}" != "0 0 0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot read $rhp_home/.zprofile; skipping shell hook cleanup."* ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot compare $rhp_home/.xinitrc against lightXDM templates; leaving $rhp_home/.xinitrc untouched."* ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot compare $rhp_home/.wayland-session against lightXDM templates; leaving $rhp_home/.wayland-session untouched."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          ! cmp -s -- "$rhp_home/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-i3" ||
          [[ ! -f "$rhp_home/.xinitrc.lightxdm.absent" ]] ||
          ! cmp -s -- "$rhp_home/.wayland-session" "$REPO_ROOT/dotfiles/.wayland-session-plasma" ||
          ! grep -Fq "lightXDM TTY1 auto-start" "$rhp_home/.zprofile" ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc modes=${rhp_modes_after[*]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      backup-mode000)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot compare $rhp_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched."* ]] ||
          [[ "$rhp_dry_out" != *"Skipped check on $rhp_home/.bash_profile.lightxdm.bak (comparison failed; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched)."* ]] ||
          [[ "$rhp_dry_out" != *"Would keep $rhp_state/lightxdm/installed-dotfiles for retry."* ]] ||
          [[ "$rhp_dry_out" == *"Would restore $rhp_home/.bash_profile"* || "$rhp_dry_out" == *"without root"* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
bp = dots[".bash_profile"]
assert bp["action"] == "unknown-compare-failed" and bp["remove_past_backup"] is False, bp
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "keep" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "keep" and sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert not any(f"Would restore {home}/.bash_profile" in a or "without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[0]}" != "0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot compare $rhp_home/.bash_profile.lightxdm.bak against lightXDM templates; leaving $rhp_home/.bash_profile and $rhp_home/.bash_profile.lightxdm.bak untouched."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          ! cmp -s -- "$rhp_home/.bash_profile" "$REPO_ROOT/dotfiles/.bash_profile" ||
          ! cmp -s -- "$rhp_home/.bash_profile.lightxdm.bak" "$rhp_dir/expected.orig" ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc mode=${rhp_modes_after[0]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      config-dir-mode000)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_home/.config/fish/config.fish; skipping shell hook cleanup."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot access parent directory of $rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop; skipping dotfile cleanup."* ]] ||
          [[ "$rhp_dry_out" != *"Skipped check on $rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop (parent directory unsearchable)."* ]] ||
          [[ "$rhp_dry_out" != *"Would keep $rhp_state/lightxdm/installed-dotfiles for retry."* ]] ||
          [[ "$rhp_dry_out" == *"without root"* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop."* ||
            "$rhp_dry_out" == *"Would remove managed lightXDM TTY1 auto-start hook from $rhp_home/.config/fish/config.fish"* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
assert dots[".config/autostart/lightxdm-gpg-agent-tty.desktop"]["action"] == "unknown-access-failed", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.config/fish/config.fish"] == "unknown-access-failed", hooks
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "keep" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["installed-dotfiles"] == "keep" and sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert not any("without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[0]}" != "0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot read $rhp_home/.config/fish/config.fish; skipping shell hook cleanup."* ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot access parent directory of $rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop; skipping dotfile cleanup."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          ! cmp -s -- "$rhp_home/.config/autostart/lightxdm-gpg-agent-tty.desktop" "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" ||
          ! grep -Fq "lightXDM TTY1 auto-start" "$rhp_home/.config/fish/config.fish" ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc mode=${rhp_modes_after[0]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      state-dir-mode000)
        if [[ $rhp_dry_rc -ne 0 ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_state/lightxdm/installed-dotfiles to locate installed GPG autostart entries."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_state/lightxdm/installed-shell-hooks; skipping custom shell hook lookup."* ]] ||
          [[ "$rhp_dry_err" != *"Warning: Cannot read $rhp_state/lightxdm; skipping state file lookup."* ]] ||
          [[ "$rhp_dry_out" == *"without root"* || "$rhp_dry_out" == *"Would remove $rhp_state/lightxdm"* ||
            "$rhp_dry_out" == *"Would remove $rhp_home/.lightxdm-state-home."* ||
            "$rhp_dry_out" == *"Would release machine login ownership"* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
state = sys.argv[2]
assert d["needs_root"] is False, d
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "unknown-access-failed" and sf["remove_dir_if_empty"] is False, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
for name in ("installed-shell-hooks", "startx-attempts", "install-choices", "installed-dotfiles"):
    assert sfiles[name] == "unknown-access-failed", sfiles
assert sfiles.get(".lightxdm-state-home") != "remove", sfiles
assert not any("without root" in a or f"Would remove {state}/lightxdm" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -eq 0 || "${rhp_modes_after[0]}" != "0" ]] ||
          [[ "$rhp_live_err" != *"Warning: Cannot read $rhp_state/lightxdm/installed-dotfiles to locate installed GPG autostart entries."* ]] ||
          [[ "$rhp_live_err" != *"Error: Home cleanup did not finish."* ]] ||
          [[ ! -f "$rhp_state/lightxdm/installed-dotfiles" || ! -f "$rhp_state/lightxdm/installed-shell-hooks" || ! -f "$rhp_state/lightxdm/install-choices" ]] ||
          [[ ! -f "$rhp_home/.lightxdm-state-home" || ! -f "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc mode=${rhp_modes_after[0]} err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
      accessible-control)
        if [[ $rhp_dry_rc -ne 0 || -s "$rhp_case_dir/dry.err" ]] ||
          [[ "$rhp_dry_out" != *"Would restore $rhp_home/.bash_profile from backup."* ]] ||
          [[ "$rhp_dry_out" != *"Would remove managed lightXDM TTY1 auto-start hook from $rhp_home/.zprofile"* ]] ||
          [[ "$rhp_dry_out" != *"Would remove $rhp_state/lightxdm/install-choices."* ]] ||
          [[ "$rhp_dry_out" != *"Would remove $rhp_state/lightxdm/installed-dotfiles."* ]] ||
          [[ "$rhp_dry_out" != *"Would remove $rhp_state/lightxdm if empty."* ]] ||
          [[ "$rhp_dry_out" != *"Would remove $rhp_home/.lightxdm-state-home."* ]] ||
          [[ "$rhp_dry_out" != *"Would release machine login ownership after a successful uninstall."* ]]; then
          rhp_report+=" [$rhp_case-dry: rc=$rhp_dry_rc err=$rhp_dry_err out=$rhp_dry_out]"
        fi
        if [[ $rhp_json_rc -ne 0 || -s "$rhp_case_dir/json.err" ]] ||
          { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, state = sys.argv[2], sys.argv[3]
assert d["needs_root"] is False, d
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
sf = d["state_files"]
assert sf["dir"] == f"{state}/lightxdm" and sf["status"] == "remove" and sf["remove_dir_if_empty"] is True, sf
sfiles = {x["name"]: x["status"] for x in sf["files"]}
assert sfiles["install-choices"] == "remove" and sfiles["installed-dotfiles"] == "remove" and sfiles[".lightxdm-state-home"] == "remove", sfiles
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$rhp_json_out" "$rhp_home" "$rhp_state"; }; then
          rhp_report+=" [$rhp_case-json: rc=$rhp_json_rc err=$(cat -- "$rhp_case_dir/json.err") out=$rhp_json_out]"
        fi
        if [[ $rhp_live_rc -ne 0 ]] ||
          ! cmp -s -- "$rhp_home/.bash_profile" "$rhp_dir/expected.orig" ||
          [[ -e "$rhp_home/.bash_profile.lightxdm.bak" || ! -f "$rhp_home/.zprofile" ]] ||
          grep -Fq "lightXDM TTY1 auto-start" "$rhp_home/.zprofile" ||
          ! grep -Fxq "# user zsh config" "$rhp_home/.zprofile" ||
          [[ -e "$rhp_state/lightxdm" || -e "$rhp_home/.lightxdm-state-home" || -e "$rhp_case_dir/owner/owner-uid" ]]; then
          rhp_report+=" [$rhp_case-live: rc=$rhp_live_rc err=$rhp_live_err out=$rhp_live_out]"
        fi
        ;;
    esac
  done

  if [[ -z "$rhp_report" ]]; then
    pass "root uninstall --dry-run drops privileges to target_uid to match live uninstall_home on inaccessible home files, backups and state directories"
  else
    fail "root uninstall --dry-run privilege drop:$rhp_report"
  fi
fi

# Case 63: Non-root dry-run emits consistent warnings and unknown-needs-root across backup,
# past-backup, absent-marker, and unmarked unreadable dotfiles (while simulated root reports
# unknown-compare-failed with needs_root=false), and preview_uninstall omits ownership release
# whenever PAM or DM state is unknown-needs-root while preserving it when all state is readable.
upw_dir="$TMP_DIR/unreadable_preview_warnings"
rm -rf -- "$upw_dir"
mkdir -p "$upw_dir/owner"
chmod 755 -- "$upw_dir/owner"
upw_owner_file="$upw_dir/owner/owner-uid"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$upw_owner_file"
chmod 644 -- "$upw_owner_file"

upw_run_dry() {
  local script="$1" home="$2" login_file="$3" dm_file="$4" err_file="$5"
  shift 5
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
    HOME="$home" TARGET_HOME="$home" \
    MACHINE_OWNER_FILE="$upw_owner_file" \
    PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$login_file" \
    GNOME_SESSION_TYPE_DEST="$upw_dir/missing-gnome" \
    PAM_KEYRING_STATE="$upw_dir/missing-kr" \
    PAM_LOGIN_BASE_STATE="$upw_dir/missing-base" \
    DM_STATE_FILE="$dm_file" \
    DISPLAY_MANAGER_LINK="$upw_dir/no-link" \
    OVERRIDE_DIR="$upw_dir/missing-getty" \
    POLKIT_RULE="$upw_dir/missing-polkit" \
    bash "$script" "$@" 2>"$err_file"
}

upw_report=""

if [[ $EUID -ne 0 ]]; then
  upw_sim="$upw_dir/sim_root"
  mkdir -p "$upw_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/uninstall.sh" >"$upw_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/lib/uninstall-home.sh" >"$upw_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/common.sh" "$upw_sim/lib/common.sh"
  ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$upw_sim/lib/disk-initramfs.sh"
  ln -s "$REPO_ROOT/lib/disk-password.sh" "$upw_sim/lib/disk-password.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$upw_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$upw_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$upw_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$upw_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$upw_sim/enable-autologin.sh"

  # 1) Unreadable dotfiles across backup, past-backup, absent-marker, and unmarked branches
  upw_df_home="$upw_dir/df_home"
  upw_df_state="$upw_dir/df_state"
  mkdir -p "$upw_df_home" "$upw_df_state/lightxdm"
  printf '%s\n' "$upw_df_state" >"$upw_df_home/.lightxdm-state-home"
  printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
    >"$upw_df_state/lightxdm/installed-dotfiles"
  printf '# edited bash_profile\n' >"$upw_df_home/.bash_profile"
  printf '# original bash_profile\n' >"$upw_df_home/.bash_profile.lightxdm.bak"
  cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$upw_df_home/.gpg-agent-gnome"
  cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$upw_df_home/.gpg-agent-gnome.lightxdm.bak"
  cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$upw_df_home/.xinitrc"
  : >"$upw_df_home/.xinitrc.lightxdm.absent"
  cp -- "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$upw_df_home/.wayland-session"
  chmod 000 -- "$upw_df_home/.bash_profile" "$upw_df_home/.gpg-agent-gnome" \
    "$upw_df_home/.xinitrc" "$upw_df_home/.wayland-session"

  set +e
  upw_df_dry="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_df_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/df.dry.err" --dry-run)"
  upw_df_dry_rc=$?
  upw_df_json="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_df_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/df.json.err" --dry-run --json)"
  upw_df_json_rc=$?
  upw_sim_dry="$(upw_run_dry "$upw_sim/uninstall.sh" "$upw_df_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/sim.dry.err" --dry-run)"
  upw_sim_dry_rc=$?
  upw_sim_json="$(upw_run_dry "$upw_sim/uninstall.sh" "$upw_df_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/sim.json.err" --dry-run --json)"
  upw_sim_json_rc=$?
  set -e

  chmod 600 -- "$upw_df_home/.bash_profile" "$upw_df_home/.gpg-agent-gnome" \
    "$upw_df_home/.xinitrc" "$upw_df_home/.wayland-session"
  upw_df_dry_err="$(cat -- "$upw_dir/df.dry.err")"
  upw_sim_dry_err="$(cat -- "$upw_dir/sim.dry.err")"

  if [[ $upw_df_dry_rc -ne 0 ]] ||
    [[ "$upw_df_dry_err" != *"Warning: Cannot read $upw_df_home/.bash_profile to compare against lightXDM templates; leaving $upw_df_home/.bash_profile and $upw_df_home/.bash_profile.lightxdm.bak untouched."* ]] ||
    [[ "$upw_df_dry_err" != *"Warning: Cannot read $upw_df_home/.gpg-agent-gnome to compare against lightXDM templates; leaving $upw_df_home/.gpg-agent-gnome and $upw_df_home/.gpg-agent-gnome.lightxdm.bak untouched."* ]] ||
    [[ "$upw_df_dry_err" != *"Warning: Cannot read $upw_df_home/.xinitrc to compare against lightXDM templates; leaving $upw_df_home/.xinitrc untouched."* ]] ||
    [[ "$upw_df_dry_err" != *"Warning: Cannot read $upw_df_home/.wayland-session to compare against lightXDM templates; leaving $upw_df_home/.wayland-session untouched."* ]] ||
    [[ "$upw_df_dry" != *"Skipped check on $upw_df_home/.bash_profile (unreadable without root)."* ]] ||
    [[ "$upw_df_dry" != *"Skipped check on $upw_df_home/.gpg-agent-gnome (unreadable without root)."* ]] ||
    [[ "$upw_df_dry" != *"Skipped check on $upw_df_home/.xinitrc (unreadable without root)."* ]] ||
    [[ "$upw_df_dry" != *"Skipped check on $upw_df_home/.wayland-session (unreadable without root)."* ]] ||
    [[ "$upw_df_dry" == *"Would restore $upw_df_home/.bash_profile"* ||
      "$upw_df_dry" == *"Would remove $upw_df_home/.gpg-agent-gnome"* ||
      "$upw_df_dry" == *"Would remove $upw_df_home/.xinitrc"* ||
      "$upw_df_dry" == *"Would remove $upw_df_home/.wayland-session"* ||
      "$upw_df_dry" == *"Would keep $upw_df_home/.wayland-session"* ||
      "$upw_df_dry" == *"Would release machine login ownership"* ]]; then
    upw_report+=" [nonroot-df-dry: rc=$upw_df_dry_rc err=$upw_df_dry_err out=$upw_df_dry]"
  fi

  if [[ $upw_df_json_rc -ne 0 || -s "$upw_dir/df.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["needs_root"] is True, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
for name in (".bash_profile", ".gpg-agent-gnome", ".xinitrc", ".wayland-session"):
    entry = dots[name]
    assert entry["action"] == "unknown-needs-root", (name, entry)
    assert entry["remove_past_backup"] is False, (name, entry)
    assert entry["remove_absent_marker"] is False, (name, entry)
    assert entry["edited_backup"] is None, (name, entry)
want_warnings = [
    f"Warning: Cannot read {home}/.bash_profile to compare against lightXDM templates; leaving {home}/.bash_profile and {home}/.bash_profile.lightxdm.bak untouched.",
    f"Warning: Cannot read {home}/.gpg-agent-gnome to compare against lightXDM templates; leaving {home}/.gpg-agent-gnome and {home}/.gpg-agent-gnome.lightxdm.bak untouched.",
    f"Warning: Cannot read {home}/.xinitrc to compare against lightXDM templates; leaving {home}/.xinitrc untouched.",
    f"Warning: Cannot read {home}/.wayland-session to compare against lightXDM templates; leaving {home}/.wayland-session untouched.",
]
for w in want_warnings:
    assert w in d["warnings"], (w, d["warnings"])
assert d["state_files"]["status"] == "keep", d["state_files"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$upw_df_json" "$upw_df_home"; }; then
    upw_report+=" [nonroot-df-json: rc=$upw_df_json_rc err=$(cat -- "$upw_dir/df.json.err") out=$upw_df_json]"
  fi

  if [[ $upw_sim_dry_rc -ne 0 ]] ||
    [[ "$upw_sim_dry_err" != *"Warning: Cannot compare $upw_df_home/.bash_profile against lightXDM templates; leaving $upw_df_home/.bash_profile and $upw_df_home/.bash_profile.lightxdm.bak untouched."* ]] ||
    [[ "$upw_sim_dry_err" != *"Warning: Cannot compare $upw_df_home/.gpg-agent-gnome against lightXDM templates; leaving $upw_df_home/.gpg-agent-gnome and $upw_df_home/.gpg-agent-gnome.lightxdm.bak untouched."* ]] ||
    [[ "$upw_sim_dry_err" != *"Warning: Cannot compare $upw_df_home/.xinitrc against lightXDM templates; leaving $upw_df_home/.xinitrc untouched."* ]] ||
    [[ "$upw_sim_dry_err" != *"Warning: Cannot compare $upw_df_home/.wayland-session against lightXDM templates; leaving $upw_df_home/.wayland-session untouched."* ]] ||
    [[ "$upw_sim_dry" == *"without root"* || "$upw_sim_dry" == *"Would release machine login ownership"* ]]; then
    upw_report+=" [simroot-df-dry: rc=$upw_sim_dry_rc err=$upw_sim_dry_err out=$upw_sim_dry]"
  fi

  if [[ $upw_sim_json_rc -ne 0 || -s "$upw_dir/sim.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["needs_root"] is False, d
dots = {x["dotfile"]: x for x in d["dotfiles"]}
for name in (".bash_profile", ".gpg-agent-gnome", ".xinitrc", ".wayland-session"):
    entry = dots[name]
    assert entry["action"] == "unknown-compare-failed", (name, entry)
    assert entry["remove_past_backup"] is False, (name, entry)
    assert entry["remove_absent_marker"] is False, (name, entry)
    assert entry["edited_backup"] is None, (name, entry)
want_warnings = [
    f"Warning: Cannot compare {home}/.bash_profile against lightXDM templates; leaving {home}/.bash_profile and {home}/.bash_profile.lightxdm.bak untouched.",
    f"Warning: Cannot compare {home}/.gpg-agent-gnome against lightXDM templates; leaving {home}/.gpg-agent-gnome and {home}/.gpg-agent-gnome.lightxdm.bak untouched.",
    f"Warning: Cannot compare {home}/.xinitrc against lightXDM templates; leaving {home}/.xinitrc untouched.",
    f"Warning: Cannot compare {home}/.wayland-session against lightXDM templates; leaving {home}/.wayland-session untouched.",
]
for w in want_warnings:
    assert w in d["warnings"], (w, d["warnings"])
assert d["state_files"]["status"] == "keep", d["state_files"]
assert not any("without root" in a or "Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$upw_sim_json" "$upw_df_home"; }; then
    upw_report+=" [simroot-df-json: rc=$upw_sim_json_rc err=$(cat -- "$upw_dir/sim.json.err") out=$upw_sim_json]"
  fi

  # 2) Non-root dry-run with accessible home and unreadable LOGIN_FILE, LOGIN_FILE.lightxdm.bak, or DM_STATE_FILE
  #    must omit machine login ownership release.
  upw_own_home="$upw_dir/own_home"
  mkdir -p "$upw_own_home/.local/state/lightxdm" "$upw_dir/shared"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$upw_own_home/.bash_profile"
  printf '# original bash_profile\n' >"$upw_own_home/.bash_profile.lightxdm.bak"
  printf 'de=i3\nno_packages=1\n' >"$upw_own_home/.local/state/lightxdm/install-choices"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$upw_dir/shared/login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
    'auth       [default=ignore]   pam_gnome_keyring.so' \
    'session    include      system-local-login' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$upw_dir/shared/login"
  printf 'sddm.service\n' >"$upw_dir/shared/dm-state"

  for upw_case in unreadable-login unreadable-login-bak unreadable-dm; do
    case "$upw_case" in
      unreadable-login)
        upw_target="$upw_dir/shared/login"
        upw_want_pam="unknown-needs-root"
        upw_want_dm="reenable"
        upw_want_action="PAM ($upw_dir/shared/login): unknown (needs root"
        ;;
      unreadable-login-bak)
        upw_target="$upw_dir/shared/login.lightxdm.bak"
        upw_want_pam="unknown-needs-root"
        upw_want_dm="reenable"
        upw_want_action="PAM ($upw_dir/shared/login): unknown (needs root"
        ;;
      unreadable-dm)
        upw_target="$upw_dir/shared/dm-state"
        upw_want_pam="restore-from-backup"
        upw_want_dm="unknown-needs-root"
        upw_want_action="Disabled display managers ($upw_dir/shared/dm-state): unknown (needs root)."
        ;;
    esac
    chmod 000 -- "$upw_target"
    set +e
    upw_dry_out="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_own_home" "$upw_dir/shared/login" "$upw_dir/shared/dm-state" "$upw_dir/${upw_case}.dry.err" --dry-run)"
    upw_dry_rc=$?
    upw_json_out="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_own_home" "$upw_dir/shared/login" "$upw_dir/shared/dm-state" "$upw_dir/${upw_case}.json.err" --dry-run --json)"
    upw_json_rc=$?
    set -e
    chmod 600 -- "$upw_target"

    if [[ $upw_dry_rc -ne 0 || -s "$upw_dir/${upw_case}.dry.err" ]] ||
      [[ "$upw_dry_out" != *"$upw_want_action"* ]] ||
      [[ "$upw_dry_out" != *"Would restore $upw_own_home/.bash_profile from backup."* ]] ||
      [[ "$upw_dry_out" == *"Would release machine login ownership"* ]]; then
      upw_report+=" [$upw_case-dry: rc=$upw_dry_rc err=$(cat -- "$upw_dir/${upw_case}.dry.err") out=$upw_dry_out]"
    fi

    if [[ $upw_json_rc -ne 0 || -s "$upw_dir/${upw_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_pam, want_dm = sys.argv[2], sys.argv[3]
assert d["needs_root"] is True, d
assert d["pam"]["status"] == want_pam, d["pam"]
assert d["display_managers"]["status"] == want_dm, d["display_managers"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
assert d["state_files"]["status"] == "remove", d["state_files"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$upw_json_out" "$upw_want_pam" "$upw_want_dm"; }; then
      upw_report+=" [$upw_case-json: rc=$upw_json_rc err=$(cat -- "$upw_dir/${upw_case}.json.err") out=$upw_json_out]"
    fi
  done

  # 3) Non-regular unreadable entries (mode-000 directories) at managed dotfile paths fall through
  #    to the compare path: non-root dry-run reports keep/save-edited with needs_root=false,
  #    matching simulated root and live cleanup, while unreadable regular files still need root.
  upw_nr_home="$upw_dir/nonreg_home"
  upw_nr_state="$upw_dir/nonreg_state"
  mkdir -p "$upw_nr_home/.bash_profile" "$upw_nr_home/.gpg-agent-gnome" \
    "$upw_nr_home/.xinitrc" "$upw_nr_home/.wayland-session" "$upw_nr_state/lightxdm"
  printf '%s\n' "$upw_nr_state" >"$upw_nr_home/.lightxdm-state-home"
  printf '0000000000000000000000000000000000000000000000000000000000000000  .bash_profile\n' \
    >"$upw_nr_state/lightxdm/installed-dotfiles"
  printf '# original bash_profile\n' >"$upw_nr_home/.bash_profile.lightxdm.bak"
  cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$upw_nr_home/.gpg-agent-gnome.lightxdm.bak"
  : >"$upw_nr_home/.wayland-session.lightxdm.absent"
  chmod 000 -- "$upw_nr_home/.bash_profile" "$upw_nr_home/.gpg-agent-gnome" \
    "$upw_nr_home/.xinitrc" "$upw_nr_home/.wayland-session"

  set +e
  upw_nr_dry="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_nr_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/nr.dry.err" --dry-run)"
  upw_nr_dry_rc=$?
  upw_nr_json="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_nr_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/nr.json.err" --dry-run --json)"
  upw_nr_json_rc=$?
  upw_nr_sim_json="$(upw_run_dry "$upw_sim/uninstall.sh" "$upw_nr_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/nr.sim.json.err" --dry-run --json)"
  upw_nr_sim_json_rc=$?
  set -e

  cp -- "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$upw_nr_home/.gpg-agent-kwallet"
  chmod 000 -- "$upw_nr_home/.gpg-agent-kwallet"
  set +e
  upw_nr_mix_json="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_nr_home" "$upw_dir/missing-login" "$upw_dir/missing-dm" "$upw_dir/nr.mix.json.err" --dry-run --json)"
  upw_nr_mix_json_rc=$?
  set -e
  chmod 600 -- "$upw_nr_home/.gpg-agent-kwallet"
  rm -f -- "$upw_nr_home/.gpg-agent-kwallet"

  set +e
  # shellcheck disable=SC2016  # expand inside the child shell
  upw_nr_live="$(
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$upw_nr_home" TARGET_HOME="$upw_nr_home" \
      bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" \
      2>"$upw_dir/nr.live.err"
  )"
  upw_nr_live_rc=$?
  set -e

  upw_nr_xinit_mode="$(stat -c '%a' -- "$upw_nr_home/.xinitrc" 2>/dev/null || true)"
  for upw_nr_p in \
    "$upw_nr_home/.xinitrc" \
    "$upw_nr_home/.bash_profile" "$upw_nr_home/.bash_profile.lightxdm-edited" \
    "$upw_nr_home/.gpg-agent-gnome" "$upw_nr_home/.gpg-agent-gnome.lightxdm-edited" \
    "$upw_nr_home/.wayland-session" "$upw_nr_home/.wayland-session.lightxdm-edited"; do
    if [[ -d "$upw_nr_p" && ! -L "$upw_nr_p" ]]; then
      chmod 700 -- "$upw_nr_p"
    fi
  done

  if [[ $upw_nr_dry_rc -ne 0 || -s "$upw_dir/nr.dry.err" ]] ||
    [[ "$upw_nr_dry" != *"Would keep $upw_nr_home/.xinitrc (not an unmodified lightXDM template)."* ]] ||
    [[ "$upw_nr_dry" != *"Would save edited $upw_nr_home/.bash_profile to $upw_nr_home/.bash_profile.lightxdm-edited."* ]] ||
    [[ "$upw_nr_dry" != *"Would restore $upw_nr_home/.bash_profile from backup."* ]] ||
    [[ "$upw_nr_dry" != *"Would remove $upw_nr_home/.gpg-agent-gnome.lightxdm.bak (a file from an earlier lightXDM version)."* ]] ||
    [[ "$upw_nr_dry" != *"Would save edited $upw_nr_home/.gpg-agent-gnome to $upw_nr_home/.gpg-agent-gnome.lightxdm-edited."* ]] ||
    [[ "$upw_nr_dry" != *"Would save edited $upw_nr_home/.wayland-session to $upw_nr_home/.wayland-session.lightxdm-edited."* ]] ||
    [[ "$upw_nr_dry" != *"Would remove $upw_nr_home/.wayland-session.lightxdm.absent."* ]] ||
    [[ "$upw_nr_dry" != *"Would release machine login ownership after a successful uninstall."* ]] ||
    [[ "$upw_nr_dry" == *"without root"* || "$upw_nr_dry" == *"Skipped check"* ]]; then
    upw_report+=" [nonreg-dir-dry: rc=$upw_nr_dry_rc err=$(cat -- "$upw_dir/nr.dry.err") out=$upw_nr_dry]"
  fi

  if [[ $upw_nr_json_rc -ne 0 || -s "$upw_dir/nr.json.err" || $upw_nr_sim_json_rc -ne 0 || -s "$upw_dir/nr.sim.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
nonroot = json.loads(sys.argv[1])
simroot = json.loads(sys.argv[2])
home = sys.argv[3]
for label, d in (("nonroot", nonroot), ("simroot", simroot)):
    assert d["needs_root"] is False, (label, d)
    assert d["warnings"] == [], (label, d["warnings"])
    dots = {x["dotfile"]: x for x in d["dotfiles"]}
    assert dots[".xinitrc"]["action"] == "keep" and dots[".xinitrc"]["edited_backup"] is None, (label, dots[".xinitrc"])
    bp = dots[".bash_profile"]
    assert bp["action"] == "save-edited-and-restore-from-backup" and bp["edited_backup"] == f"{home}/.bash_profile.lightxdm-edited", (label, bp)
    gpg = dots[".gpg-agent-gnome"]
    assert gpg["action"] == "save-edited" and gpg["remove_past_backup"] is True and gpg["edited_backup"] == f"{home}/.gpg-agent-gnome.lightxdm-edited", (label, gpg)
    wl = dots[".wayland-session"]
    assert wl["action"] == "save-edited" and wl["remove_absent_marker"] is True and wl["edited_backup"] == f"{home}/.wayland-session.lightxdm-edited", (label, wl)
    assert d["state_files"]["status"] == "remove", (label, d["state_files"])
    assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), (label, d["actions"])
assert nonroot["dotfiles"] == simroot["dotfiles"], (nonroot["dotfiles"], simroot["dotfiles"])
' "$upw_nr_json" "$upw_nr_sim_json" "$upw_nr_home"; }; then
    upw_report+=" [nonreg-dir-json: rc=$upw_nr_json_rc sim_rc=$upw_nr_sim_json_rc err=$(cat -- "$upw_dir/nr.json.err") sim_err=$(cat -- "$upw_dir/nr.sim.json.err") out=$upw_nr_json sim_out=$upw_nr_sim_json]"
  fi

  if [[ $upw_nr_mix_json_rc -ne 0 || -s "$upw_dir/nr.mix.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is True, d
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".gpg-agent-kwallet"] == "unknown-needs-root", dots
assert dots[".xinitrc"] == "keep", dots
assert dots[".bash_profile"] == "save-edited-and-restore-from-backup", dots
assert dots[".gpg-agent-gnome"] == "save-edited", dots
assert dots[".wayland-session"] == "save-edited", dots
' "$upw_nr_mix_json"; }; then
    upw_report+=" [nonreg-dir-mix-json: rc=$upw_nr_mix_json_rc err=$(cat -- "$upw_dir/nr.mix.json.err") out=$upw_nr_mix_json]"
  fi

  if [[ $upw_nr_live_rc -ne 0 || -s "$upw_dir/nr.live.err" || "$upw_nr_xinit_mode" != "0" ]] ||
    [[ "$upw_nr_live" != *"Keeping $upw_nr_home/.xinitrc (not an unmodified lightXDM template)."* ]] ||
    [[ ! -d "$upw_nr_home/.xinitrc" || -L "$upw_nr_home/.xinitrc" ]] ||
    [[ ! -d "$upw_nr_home/.bash_profile.lightxdm-edited" || ! -f "$upw_nr_home/.bash_profile" || -e "$upw_nr_home/.bash_profile.lightxdm.bak" ]] ||
    [[ "$(cat -- "$upw_nr_home/.bash_profile")" != "# original bash_profile" ]] ||
    [[ ! -d "$upw_nr_home/.gpg-agent-gnome.lightxdm-edited" || -e "$upw_nr_home/.gpg-agent-gnome" || -e "$upw_nr_home/.gpg-agent-gnome.lightxdm.bak" ]] ||
    [[ ! -d "$upw_nr_home/.wayland-session.lightxdm-edited" || -e "$upw_nr_home/.wayland-session" || -e "$upw_nr_home/.wayland-session.lightxdm.absent" ]] ||
    [[ -e "$upw_nr_state/lightxdm" || -e "$upw_nr_home/.lightxdm-state-home" ]]; then
    upw_report+=" [nonreg-dir-live: rc=$upw_nr_live_rc xinit_mode=$upw_nr_xinit_mode err=$(cat -- "$upw_dir/nr.live.err") out=$upw_nr_live]"
  fi
fi

# Control: readable LOGIN_FILE, DM_STATE_FILE, and home dotfiles still emit ownership release.
upw_ctrl_home="$upw_dir/ctrl_home"
mkdir -p "$upw_ctrl_home/.local/state/lightxdm" "$upw_dir/ctrl_shared"
cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$upw_ctrl_home/.bash_profile"
printf '# original bash_profile\n' >"$upw_ctrl_home/.bash_profile.lightxdm.bak"
printf 'de=i3\nno_packages=1\n' >"$upw_ctrl_home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
  >"$upw_dir/ctrl_shared/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
  'auth       [default=ignore]   pam_gnome_keyring.so' \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$upw_dir/ctrl_shared/login"
printf 'sddm.service\n' >"$upw_dir/ctrl_shared/dm-state"

set +e
upw_ctrl_dry="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_ctrl_home" "$upw_dir/ctrl_shared/login" "$upw_dir/ctrl_shared/dm-state" "$upw_dir/ctrl.dry.err" --dry-run)"
upw_ctrl_dry_rc=$?
upw_ctrl_json="$(upw_run_dry "$REPO_ROOT/uninstall.sh" "$upw_ctrl_home" "$upw_dir/ctrl_shared/login" "$upw_dir/ctrl_shared/dm-state" "$upw_dir/ctrl.json.err" --dry-run --json)"
upw_ctrl_json_rc=$?
set -e

if [[ $upw_ctrl_dry_rc -ne 0 || -s "$upw_dir/ctrl.dry.err" ]] ||
  [[ "$upw_ctrl_dry" != *"Would restore $upw_dir/ctrl_shared/login from backup"* ]] ||
  [[ "$upw_ctrl_dry" != *"Would re-enable display manager: sddm.service"* ]] ||
  [[ "$upw_ctrl_dry" != *"Would restore $upw_ctrl_home/.bash_profile from backup."* ]] ||
  [[ "$upw_ctrl_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
  upw_report+=" [ctrl-dry: rc=$upw_ctrl_dry_rc err=$(cat -- "$upw_dir/ctrl.dry.err") out=$upw_ctrl_dry]"
fi

if [[ $upw_ctrl_json_rc -ne 0 || -s "$upw_dir/ctrl.json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is False, d
assert d["warnings"] == [], d["warnings"]
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["display_managers"]["status"] == "reenable", d["display_managers"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$upw_ctrl_json"; }; then
  upw_report+=" [ctrl-json: rc=$upw_ctrl_json_rc err=$(cat -- "$upw_dir/ctrl.json.err") out=$upw_ctrl_json]"
fi

if [[ -z "$upw_report" ]]; then
  pass "uninstall --dry-run warns consistently on unreadable dotfiles and omits ownership release when PAM or DM state is unknown-needs-root"
else
  fail "uninstall --dry-run unreadable dotfile warnings and unknown-state ownership:$upw_report"
fi

# Case 64: uninstall.sh --dry-run [--json] withholds machine login ownership release when
# autologin, Polkit, GNOME session-type, PAM login base, or PAM keyring state is unknown
# (unknown-needs-root or restore-from-backup-unreadable), while readable previews stay unchanged.
uos_dir="$TMP_DIR/unknown_shared_ownership"
rm -rf -- "$uos_dir"
mkdir -p "$uos_dir/home/.local/state/lightxdm" "$uos_dir/owner" "$uos_dir/shared/getty.d"
chmod 755 -- "$uos_dir/owner"
uos_owner_file="$uos_dir/owner/owner-uid"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$uos_owner_file"
chmod 644 -- "$uos_owner_file"

cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$uos_dir/home/.bash_profile"
printf '# original bash_profile\n' >"$uos_dir/home/.bash_profile.lightxdm.bak"
printf 'de=i3\nno_packages=1\n' >"$uos_dir/home/.local/state/lightxdm/install-choices"

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
  >"$uos_dir/shared/login.lightxdm.bak"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
  'auth       [default=ignore]   pam_gnome_keyring.so' \
  'session    include      system-local-login' \
  'session    optional   pam_gnome_keyring.so auto_start' >"$uos_dir/shared/login"
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$uos_dir/shared/gnome-session-type.conf"
printf '1.0-1\n' >"$uos_dir/shared/pam-login-base"
printf 'gnome\n' >"$uos_dir/shared/pam-keyring"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
  >"$uos_dir/shared/getty.d/lightxdm-autologin.conf"
cp -- "$POLKIT_RULE_SRC" "$uos_dir/shared/49-nopasswd.rules"
printf '// original polkit rule\n' >"$uos_dir/shared/49-nopasswd.rules.lightxdm.bak"

uos_run_dry() {
  local script="$1" err_file="$2"
  shift 2
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
    HOME="$uos_dir/home" TARGET_HOME="$uos_dir/home" \
    MACHINE_OWNER_FILE="$uos_owner_file" \
    PATH="$STUB_BIN:$PATH" \
    LOGIN_FILE="$uos_dir/shared/login" \
    GNOME_SESSION_TYPE_DEST="$uos_dir/shared/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$uos_dir/shared/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$uos_dir/shared/pam-login-base" \
    DM_STATE_FILE="$uos_dir/shared/missing-dm" \
    DISPLAY_MANAGER_LINK="$uos_dir/shared/no-link" \
    OVERRIDE_DIR="$uos_dir/shared/getty.d" \
    POLKIT_RULE="$uos_dir/shared/49-nopasswd.rules" \
    bash "$script" "$@" 2>"$err_file"
}

uos_report=""

if [[ $EUID -ne 0 ]]; then
  for uos_case in unreadable-autologin unreadable-polkit-bak unreadable-gnome-session unreadable-pam-login-base \
    unreadable-pam-keyring unreadable-pam-keyring-dir; do
    case "$uos_case" in
      unreadable-autologin)
        uos_target="$uos_dir/shared/getty.d/lightxdm-autologin.conf"
        uos_json_key="autologin"
        uos_want_action="TTY1 autologin ($uos_dir/shared/getty.d): unknown (needs root)."
        ;;
      unreadable-polkit-bak)
        uos_target="$uos_dir/shared/49-nopasswd.rules.lightxdm.bak"
        uos_json_key="polkit"
        uos_want_action="Polkit rule ($uos_dir/shared/49-nopasswd.rules): unknown (needs root)."
        ;;
      unreadable-gnome-session)
        uos_target="$uos_dir/shared/gnome-session-type.conf"
        uos_json_key="gnome_session_type"
        uos_want_action="GNOME session-type config ($uos_dir/shared/gnome-session-type.conf): unknown (needs root)."
        ;;
      unreadable-pam-login-base)
        uos_target="$uos_dir/shared/pam-login-base"
        uos_json_key="pam_login_base_state"
        uos_want_action="PAM login base state ($uos_dir/shared/pam-login-base): unknown (needs root)."
        ;;
      unreadable-pam-keyring | unreadable-pam-keyring-dir)
        uos_target="$uos_dir/shared/pam-keyring"
        uos_json_key="pam_keyring_state"
        uos_want_action="PAM keyring state ($uos_dir/shared/pam-keyring): unknown (needs root)."
        ;;
    esac
    if [[ "$uos_case" == unreadable-pam-keyring-dir ]]; then
      mv -- "$uos_target" "$uos_target.saved"
      mkdir -- "$uos_target"
    fi
    chmod 000 -- "$uos_target"
    set +e
    uos_dry_out="$(uos_run_dry "$REPO_ROOT/uninstall.sh" "$uos_dir/${uos_case}.dry.err" --dry-run)"
    uos_dry_rc=$?
    uos_json_out="$(uos_run_dry "$REPO_ROOT/uninstall.sh" "$uos_dir/${uos_case}.json.err" --dry-run --json)"
    uos_json_rc=$?
    set -e
    chmod 600 -- "$uos_target"
    if [[ "$uos_case" == unreadable-pam-keyring-dir ]]; then
      rmdir -- "$uos_target"
      mv -- "$uos_target.saved" "$uos_target"
      if [[ $uos_dry_rc -ne 0 || $uos_json_rc -ne 0 || -s "$uos_dir/${uos_case}.json.err" ||
        "$(<"$uos_dir/${uos_case}.dry.err")" != *"$uos_target is not a regular file. Review this path before uninstalling."* ||
        "$uos_dry_out" == *"Would "* ]] ||
        ! python3 -B - "$uos_json_out" "$uos_target" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is False and d["pam"]["status"] == "needs-review", d
assert d["pam_keyring_state"]["status"] == "kept", d
assert not (d["actions"] or d["dotfiles"]), d
assert any(f"{sys.argv[2]} is not a regular file" in w for w in d["warnings"]), d
PY
      then
        uos_report+=" [$uos_case: rc=$uos_dry_rc/$uos_json_rc out=$uos_dry_out json=$uos_json_out]"
      fi
      continue
    fi

    if [[ $uos_dry_rc -ne 0 || -s "$uos_dir/${uos_case}.dry.err" ]] ||
      [[ "$uos_dry_out" != *"$uos_want_action"* ]] ||
      [[ "$uos_dry_out" != *"Would restore $uos_dir/home/.bash_profile from backup."* ]] ||
      [[ "$uos_dry_out" == *"Would release machine login ownership"* ]]; then
      uos_report+=" [$uos_case-dry: rc=$uos_dry_rc err=$(cat -- "$uos_dir/${uos_case}.dry.err") out=$uos_dry_out]"
    fi

    if [[ $uos_json_rc -ne 0 || -s "$uos_dir/${uos_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
key = sys.argv[2]
assert d["needs_root"] is True, d
assert d[key]["status"] == "unknown-needs-root", (key, d[key])
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
assert d["state_files"]["status"] == "remove", d["state_files"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$uos_json_out" "$uos_json_key"; }; then
      uos_report+=" [$uos_case-json: rc=$uos_json_rc err=$(cat -- "$uos_dir/${uos_case}.json.err") out=$uos_json_out]"
    fi
  done

  # Also verify Polkit restore-from-backup-unreadable withholds ownership release.
  uos_sim="$uos_dir/sim_root"
  mkdir -p "$uos_sim/lib"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/uninstall.sh" >"$uos_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/lib/uninstall-home.sh" >"$uos_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/common.sh" "$uos_sim/lib/common.sh"
  ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$uos_sim/lib/disk-initramfs.sh"
  ln -s "$REPO_ROOT/lib/disk-password.sh" "$uos_sim/lib/disk-password.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$uos_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$uos_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$uos_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$uos_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$uos_sim/enable-autologin.sh"

  chmod 000 -- "$uos_dir/shared/49-nopasswd.rules"
  set +e
  uos_pr_dry="$(uos_run_dry "$uos_sim/uninstall.sh" "$uos_dir/polkit-unreadable.dry.err" --dry-run)"
  uos_pr_dry_rc=$?
  uos_pr_json="$(uos_run_dry "$uos_sim/uninstall.sh" "$uos_dir/polkit-unreadable.json.err" --dry-run --json)"
  uos_pr_json_rc=$?
  set -e
  chmod 600 -- "$uos_dir/shared/49-nopasswd.rules"

  if [[ $uos_pr_dry_rc -ne 0 || -s "$uos_dir/polkit-unreadable.dry.err" ]] ||
    [[ "$uos_pr_dry" != *"Would restore $uos_dir/shared/49-nopasswd.rules from backup (existing rule unreadable without root to check edits)."* ]] ||
    [[ "$uos_pr_dry" == *"Would release machine login ownership"* ]]; then
    uos_report+=" [polkit-restore-unreadable-dry: rc=$uos_pr_dry_rc err=$(cat -- "$uos_dir/polkit-unreadable.dry.err") out=$uos_pr_dry]"
  fi
  if [[ $uos_pr_json_rc -ne 0 || -s "$uos_dir/polkit-unreadable.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is True, d
assert d["polkit"]["status"] == "restore-from-backup-unreadable", d["polkit"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$uos_pr_json"; }; then
    uos_report+=" [polkit-restore-unreadable-json: rc=$uos_pr_json_rc err=$(cat -- "$uos_dir/polkit-unreadable.json.err") out=$uos_pr_json]"
  fi
fi

# Control: when every shared record and the target home are readable, ownership release still appears.
set +e
uos_ctrl_dry="$(uos_run_dry "$REPO_ROOT/uninstall.sh" "$uos_dir/ctrl.dry.err" --dry-run)"
uos_ctrl_dry_rc=$?
uos_ctrl_json="$(uos_run_dry "$REPO_ROOT/uninstall.sh" "$uos_dir/ctrl.json.err" --dry-run --json)"
uos_ctrl_json_rc=$?
set -e

if [[ $uos_ctrl_dry_rc -ne 0 || -s "$uos_dir/ctrl.dry.err" ]] ||
  [[ "$uos_ctrl_dry" != *"Would disable TTY1 autologin (remove $uos_dir/shared/getty.d/lightxdm-autologin.conf)."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would restore $uos_dir/shared/49-nopasswd.rules from backup ($uos_dir/shared/49-nopasswd.rules.lightxdm.bak)."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would remove $uos_dir/shared/gnome-session-type.conf."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would remove $uos_dir/shared/pam-login-base."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would remove $uos_dir/shared/pam-keyring."* ]] ||
  [[ "$uos_ctrl_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
  uos_report+=" [ctrl-dry: rc=$uos_ctrl_dry_rc err=$(cat -- "$uos_dir/ctrl.dry.err") out=$uos_ctrl_dry]"
fi

if [[ $uos_ctrl_json_rc -ne 0 || -s "$uos_dir/ctrl.json.err" ]] ||
  { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is False, d
assert d["warnings"] == [], d["warnings"]
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["gnome_session_type"]["status"] == "remove", d["gnome_session_type"]
assert d["pam_login_base_state"]["status"] == "remove", d["pam_login_base_state"]
assert d["pam_keyring_state"]["status"] == "remove", d["pam_keyring_state"]
assert d["autologin"]["status"] == "disable", d["autologin"]
assert d["polkit"]["status"] == "restore-from-backup", d["polkit"]
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$uos_ctrl_json"; }; then
  uos_report+=" [ctrl-json: rc=$uos_ctrl_json_rc err=$(cat -- "$uos_dir/ctrl.json.err") out=$uos_ctrl_json]"
fi

if [[ -z "$uos_report" ]]; then
  pass "uninstall --dry-run withholds ownership release on every unknown shared status and preserves readable previews"
else
  fail "uninstall --dry-run unknown shared status ownership release:$uos_report"
fi

# Case 64b: Under real root (unshare -r), when the dropped-privilege target-home preview
# helper fails before writing its completion record (setpriv failure, silent zero-exit helper,
# or source failure under the existing setpriv stub), uninstall.sh --dry-run and
# --dry-run --json emit the target-home warning and withhold machine login ownership release.
if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "root uninstall --dry-run warns and withholds ownership release when target-home helper fails (unshare -r unavailable)"
else
  hf_dir="$TMP_DIR/root_preview_helper_fail"
  rm -rf -- "$hf_dir"
  mkdir -p "$hf_dir/home/.local/state/lightxdm" "$hf_dir/owner" "$hf_dir/shared/getty.d" \
    "$hf_dir/bin_fail" "$hf_dir/bin_zero" "$hf_dir/unreadable_repo"
  chmod 755 -- "$hf_dir/owner"
  hf_owner_file="$hf_dir/owner/owner-uid"
  printf '1000\n' >"$hf_owner_file"
  chmod 644 -- "$hf_owner_file"

  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$hf_dir/home/.bash_profile"
  printf '# original bash_profile\n' >"$hf_dir/home/.bash_profile.lightxdm.bak"
  printf 'de=i3\nno_packages=1\n' >"$hf_dir/home/.local/state/lightxdm/install-choices"

  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$hf_dir/shared/login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
    'auth       [default=ignore]   pam_gnome_keyring.so' \
    'session    include      system-local-login' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$hf_dir/shared/login"
  printf 'gnome\n' >"$hf_dir/shared/pam-keyring"
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$hf_dir/shared/getty.d/lightxdm-autologin.conf"
  cp -- "$POLKIT_RULE_SRC" "$hf_dir/shared/49-nopasswd.rules"

  cat >"$hf_dir/bin_fail/setpriv" <<'EOF'
#!/usr/bin/env bash
echo "setpriv: simulated privilege-drop failure" >&2
exit 1
EOF
  cat >"$hf_dir/bin_zero/setpriv" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$hf_dir/bin_fail/setpriv" "$hf_dir/bin_zero/setpriv"

  cp -- "$REPO_ROOT/uninstall.sh" "$hf_dir/unreadable_repo/uninstall.sh"
  ln -s "$REPO_ROOT/lib" "$hf_dir/unreadable_repo/lib"
  ln -s "$REPO_ROOT/dotfiles" "$hf_dir/unreadable_repo/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$hf_dir/unreadable_repo/enable-autologin.sh"

  hf_runner=(unshare -r bash)
  [[ $EUID -ne 0 ]] || hf_runner=(bash)

  hf_run() {
    local run_path="$1" script="$2" err_file="$3"
    shift 3
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
      HOME="$hf_dir/home" TARGET_HOME="$hf_dir/home" \
      MACHINE_OWNER_FILE="$hf_owner_file" \
      PATH="$run_path" \
      LOGIN_FILE="$hf_dir/shared/login" \
      GNOME_SESSION_TYPE_DEST="$hf_dir/shared/missing-gnome" \
      PAM_KEYRING_STATE="$hf_dir/shared/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$hf_dir/shared/missing-base" \
      DM_STATE_FILE="$hf_dir/shared/missing-dm" \
      DISPLAY_MANAGER_LINK="$hf_dir/shared/no-link" \
      OVERRIDE_DIR="$hf_dir/shared/getty.d" \
      POLKIT_RULE="$hf_dir/shared/49-nopasswd.rules" \
      "${hf_runner[@]}" "$script" "$@" 2>"$err_file"
  }

  hf_report=""
  hf_want_warn="Warning: Could not preview the target home as UID 1000."
  hf_cases=(setpriv-fail setpriv-zero)
  if [[ $can_unshare -eq 1 ]]; then
    hf_cases+=(source-fail)
  fi

  for hf_case in "${hf_cases[@]}"; do
    hf_path="$STUB_BIN:$PATH"
    hf_script="$REPO_ROOT/uninstall.sh"
    case "$hf_case" in
      setpriv-fail) hf_path="$hf_dir/bin_fail:$STUB_BIN:$PATH" ;;
      setpriv-zero) hf_path="$hf_dir/bin_zero:$STUB_BIN:$PATH" ;;
      source-fail)
        hf_script="$hf_dir/unreadable_repo/uninstall.sh"
        chmod 000 -- "$hf_script"
        ;;
    esac
    set +e
    hf_dry_out="$(hf_run "$hf_path" "$hf_script" "$hf_dir/${hf_case}.dry.err" --dry-run)"
    hf_dry_rc=$?
    hf_json_out="$(hf_run "$hf_path" "$hf_script" "$hf_dir/${hf_case}.json.err" --dry-run --json)"
    hf_json_rc=$?
    set -e
    if [[ "$hf_case" == source-fail ]]; then
      chmod 600 -- "$hf_script"
    fi
    hf_dry_err="$(cat -- "$hf_dir/${hf_case}.dry.err")"

    if [[ $hf_dry_rc -ne 0 ]] ||
      [[ "$hf_dry_err" != *"$hf_want_warn"* ]] ||
      [[ "$hf_dry_out" != *"Would restore $hf_dir/shared/login from backup"* ]] ||
      [[ "$hf_dry_out" == *"Would restore $hf_dir/home/.bash_profile"* ||
        "$hf_dry_out" == *"Would release machine login ownership"* ]]; then
      hf_report+=" [$hf_case-dry: rc=$hf_dry_rc err=$hf_dry_err out=$hf_dry_out]"
    fi

    if [[ $hf_json_rc -ne 0 || -s "$hf_dir/${hf_case}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_warn = sys.argv[2]
assert d["mode"] == "uninstall-dry-run", d
assert d["machine_owner_uid"] == 1000, d
assert want_warn in d["warnings"], d["warnings"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
assert any("Would restore" in a and "login" in a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$hf_json_out" "$hf_want_warn"; }; then
      hf_report+=" [$hf_case-json: rc=$hf_json_rc err=$(cat -- "$hf_dir/${hf_case}.json.err") out=$hf_json_out]"
    fi
  done

  # Control: with working setpriv and readable repo, root preview emits no warning and keeps ownership release.
  if [[ $can_unshare -eq 1 ]]; then
    set +e
    hf_ok_dry="$(hf_run "$STUB_BIN:$PATH" "$REPO_ROOT/uninstall.sh" "$hf_dir/ok.dry.err" --dry-run)"
    hf_ok_dry_rc=$?
    hf_ok_json="$(hf_run "$STUB_BIN:$PATH" "$REPO_ROOT/uninstall.sh" "$hf_dir/ok.json.err" --dry-run --json)"
    hf_ok_json_rc=$?
    set -e
    if [[ $hf_ok_dry_rc -ne 0 || -s "$hf_dir/ok.dry.err" ]] ||
      [[ "$hf_ok_dry" != *"Would restore $hf_dir/home/.bash_profile from backup."* ]] ||
      [[ "$hf_ok_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
      hf_report+=" [ok-dry: rc=$hf_ok_dry_rc err=$(cat -- "$hf_dir/ok.dry.err") out=$hf_ok_dry]"
    fi
    if [[ $hf_ok_json_rc -ne 0 || -s "$hf_dir/ok.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "restore-from-backup", dots
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
' "$hf_ok_json"; }; then
      hf_report+=" [ok-json: rc=$hf_ok_json_rc err=$(cat -- "$hf_dir/ok.json.err") out=$hf_ok_json]"
    fi
  fi

  if [[ -z "$hf_report" ]]; then
    pass "root uninstall --dry-run warns and withholds ownership release when the target-home helper fails before reporting"
  else
    fail "root uninstall --dry-run target-home helper failure:$hf_report"
  fi
fi

# Case 65: Unowned root uninstall (preview and live) blocks with the owner hint when $LOGIN_FILE
# still carries managed PAM lines (GNOME_PAM_MARKER or LIGHTXDM_KEYRING_LINES) even without a PAM
# backup or other shared state, stops with a PAM review diagnosis when the managed-line probe fails
# or $LOGIN_FILE is unreadable, and lets stock/foreign-only login files and owned machines proceed.
uopm_dir="$TMP_DIR/root_unowned_pam_lines"
rm -rf -- "$uopm_dir"
mkdir -p "$uopm_dir/owner"
chmod 755 -- "$uopm_dir/owner"

uopm_root_runner=()
uopm_root_script="$REPO_ROOT/uninstall.sh"
uopm_path="$STUB_BIN:$PATH"
uopm_owner_uid=1000
if [[ $EUID -eq 0 ]]; then
  uopm_root_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  uopm_root_runner=(unshare -r bash)
else
  uopm_sim="$uopm_dir/sim"
  mkdir -p "$uopm_sim/lib" "$uopm_sim/bin"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/uninstall.sh" >"$uopm_sim/uninstall.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/common.sh" >"$uopm_sim/lib/common.sh"
  # shellcheck disable=SC2016  # literal bash text matched in sed
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
    "$REPO_ROOT/lib/uninstall-home.sh" >"$uopm_sim/lib/uninstall-home.sh"
  ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$uopm_sim/lib/disk-initramfs.sh"
  ln -s "$REPO_ROOT/lib/disk-password.sh" "$uopm_sim/lib/disk-password.sh"
  ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$uopm_sim/lib/uninstall-pam.sh"
  ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$uopm_sim/lib/uninstall-display-managers.sh"
  ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$uopm_sim/lib/uninstall-preview.sh"
  ln -s "$REPO_ROOT/dotfiles" "$uopm_sim/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$uopm_sim/enable-autologin.sh"
  cat >"$uopm_sim/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && -n "${UOPM_SIM_UID:-}" && "${2:-}" == "$UOPM_SIM_UID" && -n "${TARGET_HOME:-}" ]]; then
  printf 'testuser:x:%s:1001::%s:/bin/bash\n' "$UOPM_SIM_UID" "$TARGET_HOME"
  exit 0
fi
exec "$UOPM_ORIG_STUB_BIN/getent" "$@"
EOF
  chmod +x "$uopm_sim/bin/getent"
  uopm_path="$uopm_sim/bin:$uopm_path"
  uopm_root_runner=(bash)
  uopm_root_script="$uopm_sim/uninstall.sh"
  uopm_owner_uid="$EUID"
fi
if [[ $can_unshare -eq 0 ]]; then
  mkdir -p "$uopm_dir/bin"
  cat >"$uopm_dir/bin/setpriv" <<'EOF'
#!/usr/bin/env bash
[[ "$1 $3 $5 $6 $7" == "--reuid --regid --init-groups --reset-env --" ]] || exit 1
exec env -i "${@:8}"
EOF
  chmod +x "$uopm_dir/bin/setpriv"
  uopm_path="$uopm_dir/bin:$uopm_path"
fi
printf -v uopm_cmd_install 'bash %q' "${uopm_root_script%/*}/install.sh"
uopm_owner_file="$uopm_dir/owner/owner-uid"

uopm_setup_case() {
  local case_dir="$1"
  rm -rf -- "$case_dir"
  mkdir -p "$case_dir/home/.local/state/lightxdm" "$case_dir/shared/getty.d"
  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$case_dir/home/.bash_profile"
  cat >"$case_dir/home/.zprofile" <<'EOF'
# user zsh config
# >>> lightXDM TTY1 auto-start >>>
[[ "$(tty 2>/dev/null)" == /dev/tty1 ]] && exec startx
# <<< lightXDM TTY1 auto-start <<<
EOF
  printf 'de=i3\nno_packages=1\n' >"$case_dir/home/.local/state/lightxdm/install-choices"
  printf '%s\n' '#%PAM-1.0' '' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$case_dir/shared/login"
}

uopm_run_root() {
  local case_dir="$1" owner_file="$2" target_home="$3" err_file="$4"
  shift 4
  env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
    HOME="$case_dir/home" TARGET_HOME="$target_home" \
    MACHINE_OWNER_FILE="$owner_file" \
    UOPM_SIM_UID="$EUID" UOPM_ORIG_STUB_BIN="$STUB_BIN" UOPM_OWNER_UID="$uopm_owner_uid" \
    UOPM_FAIL_LOGIN="${UOPM_FAIL_LOGIN:-}" \
    PATH="${UOPM_EXTRA_BIN:+$UOPM_EXTRA_BIN:}$uopm_path" \
    LOGIN_FILE="$case_dir/shared/login" \
    GNOME_SESSION_TYPE_DEST="$case_dir/shared/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$case_dir/shared/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$case_dir/shared/pam-login-base" \
    DM_STATE_FILE="$case_dir/shared/dm-state" \
    DISPLAY_MANAGER_LINK="$case_dir/shared/no-link" \
    OVERRIDE_DIR="$case_dir/shared/getty.d" \
    POLKIT_RULE="$case_dir/shared/49-nopasswd.rules" \
    SYSTEMD_RUN_DIR="$case_dir/no-systemd" \
    "${uopm_root_runner[@]}" "$uopm_root_script" "$@" 2>"$err_file"
}

uopm_want_warn="Warning: Shared login settings are still installed without a valid owner record at $uopm_owner_file. Uninstall would stop before making changes."
uopm_want_err="Error: Shared login settings are still installed without a valid owner record at $uopm_owner_file."
uopm_want_note="Machine login owner: unassigned."
uopm_want_guidance="sudo $uopm_cmd_install --set-owner <user>."
uopm_report=""

for uopm_case in keyring-gnome keyring-gnome-legacy keyring-kwallet gnome-marker symlink-login; do
  uopm_case_dir="$uopm_dir/$uopm_case"
  uopm_setup_case "$uopm_case_dir"
  case "$uopm_case" in
    keyring-gnome)
      printf '%s\n' \
        'auth       [default=ignore]   pam_gnome_keyring.so' \
        'session    optional   pam_gnome_keyring.so auto_start' >>"$uopm_case_dir/shared/login"
      ;;
    keyring-gnome-legacy)
      printf '%s\n' 'auth       optional   pam_gnome_keyring.so auto_start' >>"$uopm_case_dir/shared/login"
      ;;
    keyring-kwallet)
      printf '%s\n' \
        'auth       [default=ignore]   pam_kwallet5.so' \
        'session    optional   pam_kwallet5.so force_run' >>"$uopm_case_dir/shared/login"
      ;;
    gnome-marker)
      printf '%s\n' '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' \
        >>"$uopm_case_dir/shared/login"
      ;;
    symlink-login)
      mv -- "$uopm_case_dir/shared/login" "$uopm_case_dir/shared/login-target"
      printf '%s\n' 'auth       [default=ignore]   pam_gnome_keyring.so' >>"$uopm_case_dir/shared/login-target"
      ln -s "$uopm_case_dir/shared/login-target" "$uopm_case_dir/shared/login"
      ;;
  esac

  uopm_tracked_files=(
    "$uopm_case_dir/home/.bash_profile"
    "$uopm_case_dir/home/.zprofile"
    "$uopm_case_dir/home/.local/state/lightxdm/install-choices"
    "$uopm_case_dir/shared/login"
  )
  uopm_before="$(sha256sum -- "${uopm_tracked_files[@]}")"

  : >"$STUB_LOG"
  set +e
  uopm_dry_out="$(uopm_run_root "$uopm_case_dir" "$uopm_owner_file" "$uopm_case_dir/home" "$uopm_case_dir/dry.err" --dry-run)"
  uopm_dry_rc=$?
  uopm_json_out="$(uopm_run_root "$uopm_case_dir" "$uopm_owner_file" "$uopm_case_dir/home" "$uopm_case_dir/json.err" --dry-run --json)"
  uopm_json_rc=$?
  uopm_live_out="$(uopm_run_root "$uopm_case_dir" "$uopm_owner_file" "$uopm_case_dir/home" "$uopm_case_dir/live.err")"
  uopm_live_rc=$?
  set -e
  uopm_dry_err="$(cat -- "$uopm_case_dir/dry.err")"
  uopm_live_err="$(cat -- "$uopm_case_dir/live.err")"

  if [[ $uopm_dry_rc -ne 0 ]] ||
    [[ "$uopm_dry_err" != *"$uopm_want_warn"* ]] ||
    [[ "$uopm_dry_out" != *"$uopm_want_note"* || "$uopm_dry_out" != *"$uopm_want_guidance"* ||
      "$uopm_dry_out" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uopm_dry_out" == *"Would remove"* || "$uopm_dry_out" == *"Skipping shared rollback"* ||
      "$uopm_dry_out" == *".bash_profile"* || "$uopm_dry_out" == *".zprofile"* ||
      "$uopm_dry_out" == *"install-choices"* ]]; then
    uopm_report+=" [$uopm_case-dry: rc=$uopm_dry_rc err=$uopm_dry_err out=$uopm_dry_out]"
  fi

  if [[ $uopm_json_rc -ne 0 || -s "$uopm_case_dir/json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, want_warn, want_note, want_guidance = sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is False, d
assert d["machine_owner_uid"] is None and d["needs_root"] is False, d
for key in ("pam", "gnome_session_type", "pam_keyring_state", "pam_login_base_state", "polkit", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
sf = d["state_files"]
assert sf["dir"] == f"{home}/.local/state/lightxdm", sf
assert sf["status"] == "kept" and sf["remove_dir_if_empty"] is False and sf["files"] == [], sf
assert d["actions"] == [], d["actions"]
assert d["warnings"] == [want_warn], d["warnings"]
assert len(d["notes"]) == 1, d["notes"]
note = d["notes"][0]
assert want_note in note and want_guidance in note and "Then run the uninstall again from the owner\x27s account." in note, note
assert "Skipping shared rollback" not in note, note
' "$uopm_json_out" "$uopm_case_dir/home" "$uopm_want_warn" "$uopm_want_note" "$uopm_want_guidance"; }; then
    uopm_report+=" [$uopm_case-json: rc=$uopm_json_rc err=$(cat -- "$uopm_case_dir/json.err") out=$uopm_json_out]"
  fi

  if [[ $uopm_live_rc -eq 0 ]] ||
    [[ "$uopm_live_err" != *"$uopm_want_err"* || "$uopm_live_err" != *"$uopm_want_note"* ||
      "$uopm_live_err" != *"$uopm_want_guidance"* ||
      "$uopm_live_err" != *"Then run the uninstall again from the owner's account."* ]] ||
    [[ "$uopm_live_out" == *"Home uninstall complete."* || "$uopm_live_out" == *"Removing"* ]] ||
    [[ "$(sha256sum -- "${uopm_tracked_files[@]}" 2>/dev/null)" != "$uopm_before" ]] ||
    [[ -s "$STUB_LOG" ]]; then
    uopm_report+=" [$uopm_case-live: rc=$uopm_live_rc err=$uopm_live_err out=$uopm_live_out log=$(cat -- "$STUB_LOG")]"
  fi

  if [[ "$uopm_case" == keyring-gnome ]]; then
    set +e
    uopm_ko_out="$(uopm_run_root "$uopm_case_dir" "$uopm_owner_file" "" "$uopm_case_dir/ko.err" --keyring-only)"
    uopm_ko_rc=$?
    set -e
    uopm_ko_err="$(cat -- "$uopm_case_dir/ko.err")"
    if [[ $uopm_ko_rc -eq 0 ]] ||
      [[ "$uopm_ko_err" != *"$uopm_want_err"* || "$uopm_ko_err" != *"$uopm_want_note"* ||
        "$uopm_ko_err" != *"$uopm_want_guidance"* ||
        "$uopm_ko_err" != *"Then run the uninstall again from the owner's account."* ]] ||
      [[ "$(sha256sum -- "${uopm_tracked_files[@]}" 2>/dev/null)" != "$uopm_before" ]]; then
      uopm_report+=" [keyring-gnome-ko-live: rc=$uopm_ko_rc err=$uopm_ko_err out=$uopm_ko_out]"
    fi
  fi
done

# Failed PAM probe: targeted grep status 2 on a present regular LOGIN_FILE must stop live root
# uninstall and report PAM needs-review in prose/JSON previews without falling through to Polkit
# or cleaning up home files.
uopm_fail_bin="$uopm_dir/fail_bin"
mkdir -p "$uopm_fail_bin"
uopm_real_grep="$(command -v grep)"
cat >"$uopm_fail_bin/grep" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ -n "\${UOPM_FAIL_LOGIN:-}" && "\$arg" == "\$UOPM_FAIL_LOGIN" ]]; then
    echo "grep: simulated PAM probe failure" >&2
    exit 2
  fi
done
exec "$uopm_real_grep" "\$@"
EOF
cat >"$uopm_fail_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called" >&2
exit 99
EOF
cat >"$uopm_fail_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && "${2:-}" == "${UOPM_OWNER_UID:-1000}" && -n "${TARGET_HOME:-}" ]]; then
  printf 'testuser:x:%s:1001::%s:/bin/bash\n' "$2" "$TARGET_HOME"
  exit 0
fi
exit 2
EOF
cat >"$uopm_fail_bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -u) echo "${UOPM_OWNER_UID:-1000}" ;;
  -un) echo testuser ;;
  -gn) echo users ;;
  -nG) echo "users wheel" ;;
  *) echo "${UOPM_OWNER_UID:-1000}" ;;
esac
EOF
chmod +x "$uopm_fail_bin/grep" "$uopm_fail_bin/sudo" "$uopm_fail_bin/getent" "$uopm_fail_bin/id"

for uopm_fail_kind in grep-fail-clean grep-fail-symlink grep-fail-with-polkit; do
  uopm_fail_dir="$uopm_dir/$uopm_fail_kind"
  uopm_setup_case "$uopm_fail_dir"
  uopm_fail_tracked=(
    "$uopm_fail_dir/home/.bash_profile"
    "$uopm_fail_dir/home/.zprofile"
    "$uopm_fail_dir/home/.local/state/lightxdm/install-choices"
    "$uopm_fail_dir/shared/login"
  )
  case "$uopm_fail_kind" in
    grep-fail-symlink)
      mv -- "$uopm_fail_dir/shared/login" "$uopm_fail_dir/shared/login-target"
      ln -s "$uopm_fail_dir/shared/login-target" "$uopm_fail_dir/shared/login"
      ;;
    grep-fail-with-polkit)
      cp -- "$POLKIT_RULE_SRC" "$uopm_fail_dir/shared/49-nopasswd.rules"
      uopm_fail_tracked+=("$uopm_fail_dir/shared/49-nopasswd.rules")
      ;;
  esac
  uopm_fail_before="$(sha256sum -- "${uopm_fail_tracked[@]}")"
  uopm_fail_issue="Cannot check $uopm_fail_dir/shared/login for lightXDM PAM lines to verify whether shared login settings are installed without a valid owner record at $uopm_owner_file. Review $uopm_fail_dir/shared/login before uninstalling."
  uopm_fail_warn="Warning: $uopm_fail_issue Uninstall would stop before making changes."
  uopm_fail_err_expect="Error: $uopm_fail_issue"

  : >"$STUB_LOG"
  set +e
  uopm_fail_dry="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
    uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "$uopm_fail_dir/home" "$uopm_fail_dir/dry.err" --dry-run)"
  uopm_fail_dry_rc=$?
  uopm_fail_json="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
    uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "$uopm_fail_dir/home" "$uopm_fail_dir/json.err" --dry-run --json)"
  uopm_fail_json_rc=$?
  uopm_fail_live="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
    uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "$uopm_fail_dir/home" "$uopm_fail_dir/live.err")"
  uopm_fail_live_rc=$?
  set -e
  uopm_fail_dry_err="$(cat -- "$uopm_fail_dir/dry.err")"
  uopm_fail_live_err="$(cat -- "$uopm_fail_dir/live.err")"

  if [[ $uopm_fail_dry_rc -ne 0 ]] ||
    [[ "$uopm_fail_dry_err" != *"$uopm_fail_warn"* || "$uopm_fail_dry_err" == *"Polkit"* ]] ||
    [[ "$uopm_fail_dry" != *"$uopm_want_note"* ]] ||
    [[ "$uopm_fail_dry" == *"Would remove"* || "$uopm_fail_dry" == *"Would release"* ||
      "$uopm_fail_dry" == *"Skipping shared rollback"* ||
      "$uopm_fail_dry" == *".bash_profile"* || "$uopm_fail_dry" == *".zprofile"* ||
      "$uopm_fail_dry" == *"install-choices"* ]]; then
    uopm_report+=" [$uopm_fail_kind-dry: rc=$uopm_fail_dry_rc err=$uopm_fail_dry_err out=$uopm_fail_dry]"
  fi

  if [[ $uopm_fail_json_rc -ne 0 || -s "$uopm_fail_dir/json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home, want_warn, want_note = sys.argv[2], sys.argv[3], sys.argv[4]
assert d["mode"] == "uninstall-dry-run" and d["keyring_only"] is False, d
assert d["machine_owner_uid"] is None and d["needs_root"] is False, d
pam = d["pam"]
assert pam["status"] == "needs-review" and pam["keep_backup"] is False, pam
assert pam["gnome_lines_to_remove"] == 0 and pam["lightxdm_lines_to_remove"] == 0 and pam["residual_keyring_warning"] is False, pam
assert d["polkit"]["status"] == "kept" and d["polkit"]["edited_backup"] is None, d["polkit"]
for key in ("gnome_session_type", "pam_keyring_state", "pam_login_base_state", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["dotfiles"] == [] and d["shell_hooks"] == [], (d["dotfiles"], d["shell_hooks"])
sf = d["state_files"]
assert sf["dir"] == f"{home}/.local/state/lightxdm", sf
assert sf["status"] == "kept" and sf["remove_dir_if_empty"] is False and sf["files"] == [], sf
assert d["actions"] == [], d["actions"]
assert d["warnings"] == [want_warn], d["warnings"]
assert len(d["notes"]) == 1 and want_note in d["notes"][0] and "Skipping shared rollback" not in d["notes"][0], d["notes"]
' "$uopm_fail_json" "$uopm_fail_dir/home" "$uopm_fail_warn" "$uopm_want_note"; }; then
    uopm_report+=" [$uopm_fail_kind-json: rc=$uopm_fail_json_rc err=$(cat -- "$uopm_fail_dir/json.err") out=$uopm_fail_json]"
  fi

  if [[ $uopm_fail_live_rc -eq 0 ]] ||
    [[ "$uopm_fail_live_err" != *"$uopm_fail_err_expect"* || "$uopm_fail_live_err" != *"$uopm_want_note"* ||
      "$uopm_fail_live_err" == *"Polkit"* || "$uopm_fail_live_err" == *"Skipping shared rollback"* ]] ||
    [[ "$uopm_fail_live" == *"Home uninstall complete."* || "$uopm_fail_live" == *"Removing"* ||
      "$uopm_fail_live" == *"Uninstall complete."* ]] ||
    [[ "$(sha256sum -- "${uopm_fail_tracked[@]}" 2>/dev/null)" != "$uopm_fail_before" ]] ||
    [[ -s "$STUB_LOG" ]]; then
    uopm_report+=" [$uopm_fail_kind-live: rc=$uopm_fail_live_rc err=$uopm_fail_live_err out=$uopm_fail_live log=$(cat -- "$STUB_LOG")]"
  fi

  if [[ "$uopm_fail_kind" == grep-fail-clean ]]; then
    set +e
    uopm_fail_ko_json="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
      uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "" "$uopm_fail_dir/ko.json.err" --keyring-only --dry-run --json)"
    uopm_fail_ko_json_rc=$?
    uopm_fail_ko_live="$(UOPM_EXTRA_BIN="$uopm_fail_bin" UOPM_FAIL_LOGIN="$uopm_fail_dir/shared/login" \
      uopm_run_root "$uopm_fail_dir" "$uopm_owner_file" "" "$uopm_fail_dir/ko.live.err" --keyring-only)"
    uopm_fail_ko_live_rc=$?
    set -e
    uopm_fail_ko_live_err="$(cat -- "$uopm_fail_dir/ko.live.err")"
    if [[ $uopm_fail_ko_json_rc -ne 0 || -s "$uopm_fail_dir/ko.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_warn = sys.argv[2]
assert d["keyring_only"] is True and d["pam"]["status"] == "needs-review" and d["polkit"]["status"] == "kept", d
assert d["state_files"]["status"] == "kept-keyring-only" and d["actions"] == [], d
assert d["warnings"] == [want_warn], d["warnings"]
' "$uopm_fail_ko_json" "$uopm_fail_warn"; }; then
      uopm_report+=" [grep-fail-clean-ko-json: rc=$uopm_fail_ko_json_rc err=$(cat -- "$uopm_fail_dir/ko.json.err") out=$uopm_fail_ko_json]"
    fi
    if [[ $uopm_fail_ko_live_rc -eq 0 ]] ||
      [[ "$uopm_fail_ko_live_err" != *"$uopm_fail_err_expect"* || "$uopm_fail_ko_live_err" != *"$uopm_want_note"* ]] ||
      [[ "$(sha256sum -- "${uopm_fail_tracked[@]}" 2>/dev/null)" != "$uopm_fail_before" ]]; then
      uopm_report+=" [grep-fail-clean-ko-live: rc=$uopm_fail_ko_live_rc err=$uopm_fail_ko_live_err out=$uopm_fail_ko_live]"
    fi
  fi
done

# Unreadable regular LOGIN_FILE must also fail closed as an inconclusive PAM probe (status 2, reason=pam).
if [[ $EUID -ne 0 ]]; then
  uopm_unr_dir="$uopm_dir/unreadable_login"
  uopm_setup_case "$uopm_unr_dir"
  chmod 000 -- "$uopm_unr_dir/shared/login"
  set +e
  uopm_unr_res="$(
    bash -e -s "$REPO_ROOT" "$uopm_unr_dir" <<'EOF'
source "$1/uninstall.sh"
LOGIN_FILE="$2/shared/login"
OVERRIDE_DIR="$2/shared/getty.d"
POLKIT_RULE="$2/shared/49-nopasswd.rules"
unowned_probe_reason=""
rc=0
shared_login_state_present "$2/shared/pam-keyring" "$2/shared/pam-login-base" "$2/shared/gnome-session-type.conf" "$2/shared/dm-state" || rc=$?
printf '%s:%s\n' "$rc" "$unowned_probe_reason"
EOF
  )"
  uopm_unr_rc=$?
  set -e
  chmod 600 -- "$uopm_unr_dir/shared/login"
  if [[ $uopm_unr_rc -ne 0 || "$uopm_unr_res" != "2:pam" ]]; then
    uopm_report+=" [unreadable-login: rc=$uopm_unr_rc res=$uopm_unr_res]"
  fi
fi

# Controls: stock login file and foreign-only PAM lines still allow unowned home cleanup.
for uopm_ctrl in stock foreign-pam; do
  uopm_ctrl_dir="$uopm_dir/ctrl_$uopm_ctrl"
  uopm_setup_case "$uopm_ctrl_dir"
  if [[ "$uopm_ctrl" == foreign-pam ]]; then
    printf '%s\n' \
      '# auth       [default=ignore]   pam_gnome_keyring.so' \
      'auth optional pam_gnome_keyring.so' \
      'auth       optional   pam_gnome_keyring.so use_first_pass' \
      '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this) custom' \
      >>"$uopm_ctrl_dir/shared/login"
  fi
  uopm_ctrl_login_before="$(sha256sum -- "$uopm_ctrl_dir/shared/login")"

  : >"$STUB_LOG"
  set +e
  uopm_ctrl_dry="$(uopm_run_root "$uopm_ctrl_dir" "$uopm_owner_file" "$uopm_ctrl_dir/home" "$uopm_ctrl_dir/dry.err" --dry-run)"
  uopm_ctrl_dry_rc=$?
  uopm_ctrl_json="$(uopm_run_root "$uopm_ctrl_dir" "$uopm_owner_file" "$uopm_ctrl_dir/home" "$uopm_ctrl_dir/json.err" --dry-run --json)"
  uopm_ctrl_json_rc=$?
  uopm_ctrl_live="$(uopm_run_root "$uopm_ctrl_dir" "$uopm_owner_file" "$uopm_ctrl_dir/home" "$uopm_ctrl_dir/live.err")"
  uopm_ctrl_live_rc=$?
  set -e
  uopm_ctrl_live_err="$(cat -- "$uopm_ctrl_dir/live.err")"

  if [[ $uopm_ctrl_dry_rc -ne 0 || -s "$uopm_ctrl_dir/dry.err" ]] ||
    [[ "$uopm_ctrl_dry" != *"Skipping shared rollback"* ]] ||
    [[ "$uopm_ctrl_dry" != *"Would remove $uopm_ctrl_dir/home/.bash_profile."* ]] ||
    [[ "$uopm_ctrl_dry" != *"Would remove $uopm_ctrl_dir/home/.local/state/lightxdm/install-choices."* ]]; then
    uopm_report+=" [ctrl-$uopm_ctrl-dry: rc=$uopm_ctrl_dry_rc err=$(cat -- "$uopm_ctrl_dir/dry.err") out=$uopm_ctrl_dry]"
  fi

  if [[ $uopm_ctrl_json_rc -ne 0 || -s "$uopm_ctrl_dir/json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
home = sys.argv[2]
assert d["warnings"] == [], d["warnings"]
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
hooks = {x["path"]: x["status"] for x in d["shell_hooks"]}
assert hooks[f"{home}/.zprofile"] == "remove", hooks
assert d["state_files"]["status"] == "remove" and d["state_files"]["remove_dir_if_empty"] is True, d["state_files"]
' "$uopm_ctrl_json" "$uopm_ctrl_dir/home"; }; then
    uopm_report+=" [ctrl-$uopm_ctrl-json: rc=$uopm_ctrl_json_rc err=$(cat -- "$uopm_ctrl_dir/json.err") out=$uopm_ctrl_json]"
  fi

  if [[ $uopm_ctrl_live_rc -ne 0 || -s "$STUB_LOG" ]] ||
    [[ "$uopm_ctrl_live_err" != *"Skipping shared rollback"* || "$uopm_ctrl_live_err" == *"Shared login settings are still installed"* ]] ||
    [[ "$uopm_ctrl_live" != *"Home uninstall complete."* ]] ||
    [[ -e "$uopm_ctrl_dir/home/.bash_profile" || -e "$uopm_ctrl_dir/home/.local/state/lightxdm/install-choices" ]] ||
    [[ ! -f "$uopm_ctrl_dir/home/.zprofile" ]] ||
    grep -Fq "lightXDM TTY1 auto-start" "$uopm_ctrl_dir/home/.zprofile" ||
    ! grep -Fq "# user zsh config" "$uopm_ctrl_dir/home/.zprofile" ||
    [[ "$(sha256sum -- "$uopm_ctrl_dir/shared/login" 2>/dev/null)" != "$uopm_ctrl_login_before" ]]; then
    uopm_report+=" [ctrl-$uopm_ctrl-live: rc=$uopm_ctrl_live_rc err=$uopm_ctrl_live_err out=$uopm_ctrl_live log=$(cat -- "$STUB_LOG")]"
  fi
done

# Control: owned machine with managed keyring lines and no backup completes uninstall as before.
uopm_owned_dir="$uopm_dir/ctrl_owned"
uopm_setup_case "$uopm_owned_dir"
mkdir -p "$uopm_owned_dir/owner"
chmod 755 -- "$uopm_owned_dir/owner"
uopm_owned_file="$uopm_owned_dir/owner/owner-uid"
printf '%s\n' "$uopm_owner_uid" >"$uopm_owned_file"
chmod 644 -- "$uopm_owned_file"
printf '%s\n' \
  'auth       [default=ignore]   pam_gnome_keyring.so' \
  'session    optional   pam_gnome_keyring.so auto_start' >>"$uopm_owned_dir/shared/login"
uopm_owned_login_before="$(sha256sum -- "$uopm_owned_dir/shared/login")"
# Without a backup every run names both lines and none says that lightXDM did not add them.
uopm_owned_warn="the keyring lines 'auth       [default=ignore]   pam_gnome_keyring.so', 'session    optional   pam_gnome_keyring.so auto_start': without a backup lightXDM cannot tell whether they were there before; delete them by hand if lightXDM added them."
for uopm_owned_args in "--dry-run" "--keyring-only --dry-run" "--keyring-only"; do
  read -r -a uopm_owned_argv <<<"$uopm_owned_args"
  uopm_owned_verb=keeps
  [[ "$uopm_owned_args" != *--dry-run ]] || uopm_owned_verb="would keep"
  uopm_owned_rc=0
  uopm_owned_out="$(uopm_run_root "$uopm_owned_dir" "$uopm_owned_file" "$uopm_owned_dir/home" "$uopm_owned_dir/lines.err" "${uopm_owned_argv[@]}")" || uopm_owned_rc=$?
  uopm_owned_out+=$'\n'"$(cat -- "$uopm_owned_dir/lines.err")"
  if [[ $uopm_owned_rc -ne 0 || "$uopm_owned_out" != *"Warning: $uopm_owned_dir/shared/login $uopm_owned_verb $uopm_owned_warn"* ||
    "$uopm_owned_out" == *"lines lightXDM did not add"* ||
    "$(sha256sum -- "$uopm_owned_dir/shared/login")" != "$uopm_owned_login_before" ]]; then
    uopm_report+=" [ctrl-owned $uopm_owned_args: rc=$uopm_owned_rc out=$uopm_owned_out]"
  fi
done

: >"$STUB_LOG"
set +e
uopm_owned_live="$(uopm_run_root "$uopm_owned_dir" "$uopm_owned_file" "$uopm_owned_dir/home" "$uopm_owned_dir/live.err")"
uopm_owned_live_rc=$?
set -e
uopm_owned_live_err="$(cat -- "$uopm_owned_dir/live.err")"
if [[ $uopm_owned_live_rc -ne 0 || -s "$STUB_LOG" ]] ||
  [[ "$uopm_owned_live_err" == *"Shared login settings are still installed"* ]] ||
  [[ "$uopm_owned_live_err" != *"Warning: $uopm_owned_dir/shared/login keeps $uopm_owned_warn"* ||
    "$uopm_owned_live_err" == *"lines lightXDM did not add"* ]] ||
  [[ "$uopm_owned_live" != *"No $uopm_owned_dir/shared/login.lightxdm.bak found; skipping PAM restore."* ]] ||
  [[ "$uopm_owned_live" != *"Uninstall complete."* ]] ||
  [[ -e "$uopm_owned_file" || -e "$uopm_owned_dir/home/.bash_profile" ||
    -e "$uopm_owned_dir/home/.local/state/lightxdm/install-choices" ]] ||
  [[ ! -f "$uopm_owned_dir/home/.zprofile" ]] ||
  grep -Fq "lightXDM TTY1 auto-start" "$uopm_owned_dir/home/.zprofile" ||
  ! grep -Fq "# user zsh config" "$uopm_owned_dir/home/.zprofile" ||
  [[ "$(sha256sum -- "$uopm_owned_dir/shared/login" 2>/dev/null)" != "$uopm_owned_login_before" ]]; then
  uopm_report+=" [ctrl-owned-live: rc=$uopm_owned_live_rc err=$uopm_owned_live_err out=$uopm_owned_live log=$(cat -- "$STUB_LOG")]"
fi

if [[ -z "$uopm_report" ]]; then
  pass "unowned root uninstall blocks on managed PAM lines or failed PAM probes while stock, foreign-only and owned logins proceed"
else
  fail "unowned root uninstall managed PAM line detection:$uopm_report"
fi
