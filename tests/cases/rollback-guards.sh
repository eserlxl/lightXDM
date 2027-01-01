#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Dry-run home-state stream, session-journal refusal, PAM and Polkit rollback probe failures, multiline path resolvers,
# and installs and uninstalls stopped at a later seam (apply_install_seam_case, uninstall_seam_case) that keep their
# rollback records and converge on a rerun (sourced right after options-rollback.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Case 66a: write_dry_home_state / read_dry_home_state require a complete trailing complete\0true\0 record.
dry_home_state_stream_case() (
  local stream_file="$TMP_DIR/dry_home_state.stream"
  bash -e -s "$REPO_ROOT" "$stream_file" <<'EOF'
source "$1/uninstall.sh"
stream="$2"

# 1. Full write_dry_home_state round-trip ends with complete\0true\0 and sets dry_home_state_complete=1.
DRY_NEEDS_ROOT=true
DRY_STATE_DIR="/tmp/state-test"
DRY_STATE_DIR_STATUS="remove"
DRY_STATE_DIR_REMOVE=true
DRY_ACTIONS=("Would remove a." "Would remove b.")
DRY_WARNINGS=("Warn one")
DRY_NOTES=("Note one")
DRY_DOTFILE_JSON=('{"dotfile": ".bash_profile"}')
DRY_SHELL_HOOK_JSON=('{"path": "/tmp/.zprofile"}')
DRY_STATE_FILE_JSON=('{"file": "install-choices"}')
write_dry_home_state >"$stream"

DRY_NEEDS_ROOT=false
DRY_STATE_DIR=""
DRY_STATE_DIR_STATUS="absent"
DRY_STATE_DIR_REMOVE=false
DRY_ACTIONS=()
DRY_WARNINGS=()
DRY_NOTES=()
DRY_DOTFILE_JSON=()
DRY_SHELL_HOOK_JSON=()
DRY_STATE_FILE_JSON=()
dry_home_state_complete=0
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 1 || "$DRY_NEEDS_ROOT" != true ||
  "$DRY_STATE_DIR" != "/tmp/state-test" || "$DRY_STATE_DIR_STATUS" != remove ||
  "$DRY_STATE_DIR_REMOVE" != true || ${#DRY_ACTIONS[@]} -ne 2 ||
  "${DRY_ACTIONS[0]}" != "Would remove a." || "${DRY_ACTIONS[1]}" != "Would remove b." ||
  "${DRY_WARNINGS[*]}" != "Warn one" || "${DRY_NOTES[*]}" != "Note one" ||
  "${DRY_DOTFILE_JSON[0]}" != '{"dotfile": ".bash_profile"}' ||
  "${DRY_SHELL_HOOK_JSON[0]}" != '{"path": "/tmp/.zprofile"}' ||
  "${DRY_STATE_FILE_JSON[0]}" != '{"file": "install-choices"}' ]]; then
  echo "round-trip mismatch (complete=$dry_home_state_complete)" >&2
  exit 1
fi

# 2. Partial valid records without trailing complete\0true\0 leave dry_home_state_complete=0.
DRY_ACTIONS=()
dry_home_state_complete=1
printf 'state_dir\0/tmp/s\0action\0Would remove a.\0' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 || ${#DRY_ACTIONS[@]} -ne 1 || "${DRY_ACTIONS[0]}" != "Would remove a." ]]; then
  echo "missing complete record: complete=$dry_home_state_complete actions=${#DRY_ACTIONS[@]}" >&2
  exit 1
fi

# 3. Truncated complete value (no NUL), missing value after complete\0, and complete\0false\0 stay incomplete.
dry_home_state_complete=1
printf 'state_dir\0/tmp/s\0complete\0tru' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 ]]; then
  echo "truncated complete value: complete=$dry_home_state_complete" >&2
  exit 1
fi

dry_home_state_complete=1
printf 'state_dir\0/tmp/s\0complete\0' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 ]]; then
  echo "missing complete value: complete=$dry_home_state_complete" >&2
  exit 1
fi

dry_home_state_complete=1
printf 'state_dir\0/tmp/s\0complete\0false\0' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 ]]; then
  echo "complete=false: complete=$dry_home_state_complete" >&2
  exit 1
fi

# 4. An unterminated trailing value is ignored and leaves the stream incomplete.
DRY_ACTIONS=()
dry_home_state_complete=1
printf 'action\0kept-ok\0action\0unterminated' >"$stream"
read_dry_home_state <"$stream"
if [[ $dry_home_state_complete -ne 0 || ${#DRY_ACTIONS[@]} -ne 1 || "${DRY_ACTIONS[0]}" != "kept-ok" ]]; then
  echo "unterminated value: complete=$dry_home_state_complete actions=(${DRY_ACTIONS[*]})" >&2
  exit 1
fi
EOF
)
if output="$(dry_home_state_stream_case 2>&1)"; then
  pass "read_dry_home_state accepts complete write_dry_home_state streams and marks partial/truncated streams incomplete"
else
  fail "write_dry_home_state / read_dry_home_state partial stream handling (output=$output)"
fi

# Case 66b: Under root (unshare -r), a zero-exit target-home preview helper that writes a partial
# fd-3 state stream without trailing complete\0true\0 still emits the target-home warning and
# withholds machine login ownership release in both --dry-run and --dry-run --json.
if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "root uninstall --dry-run warns and withholds ownership release on partial fd-3 state stream (unshare -r unavailable)"
else
  pfd_dir="$TMP_DIR/root_preview_partial_fd3"
  rm -rf -- "$pfd_dir"
  mkdir -p "$pfd_dir/home/.local/state/lightxdm" "$pfd_dir/owner" "$pfd_dir/shared/getty.d" "$pfd_dir/bin"
  chmod 755 -- "$pfd_dir/owner"
  pfd_owner_file="$pfd_dir/owner/owner-uid"
  printf '1000\n' >"$pfd_owner_file"
  chmod 644 -- "$pfd_owner_file"

  cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$pfd_dir/home/.bash_profile"
  printf '# original bash_profile\n' >"$pfd_dir/home/.bash_profile.lightxdm.bak"
  printf 'de=i3\nno_packages=1\n' >"$pfd_dir/home/.local/state/lightxdm/install-choices"

  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$pfd_dir/shared/login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
    'auth       [default=ignore]   pam_gnome_keyring.so' \
    'session    include      system-local-login' \
    'session    optional   pam_gnome_keyring.so auto_start' >"$pfd_dir/shared/login"
  printf 'gnome\n' >"$pfd_dir/shared/pam-keyring"
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$pfd_dir/shared/getty.d/lightxdm-autologin.conf"
  cp -- "$POLKIT_RULE_SRC" "$pfd_dir/shared/49-nopasswd.rules"

  pfd_tracked_files=(
    "$pfd_owner_file"
    "$pfd_dir/home/.bash_profile"
    "$pfd_dir/home/.bash_profile.lightxdm.bak"
    "$pfd_dir/home/.local/state/lightxdm/install-choices"
    "$pfd_dir/shared/login"
    "$pfd_dir/shared/login.lightxdm.bak"
    "$pfd_dir/shared/pam-keyring"
    "$pfd_dir/shared/getty.d/lightxdm-autologin.conf"
    "$pfd_dir/shared/49-nopasswd.rules"
  )
  pfd_before="$(sha256sum -- "${pfd_tracked_files[@]}")"

  cat >"$pfd_dir/bin/setpriv" <<'EOF'
#!/usr/bin/env bash
case "${PFD_MODE:-}" in
  partial-records)
    printf 'state_dir\0/home/partial/.local/state/lightxdm\0state_dir_status\0remove\0state_dir_remove\0true\0action\0Would remove /home/partial/.bash_profile.\0dotfile_json\0{"dotfile": ".bash_profile", "path": "/home/partial/.bash_profile", "action": "remove"}\0' >&3
    exit 0
    ;;
  truncated-complete)
    printf 'state_dir\0/home/partial/.local/state/lightxdm\0action\0Would remove /home/partial/.bash_profile.\0complete\0tru' >&3
    exit 0
    ;;
  complete-false)
    printf 'state_dir\0/home/partial/.local/state/lightxdm\0action\0Would remove /home/partial/.bash_profile.\0complete\0false\0' >&3
    exit 0
    ;;
  truncated-value)
    printf 'state_dir\0/home/partial/.local/state/lightxdm\0action\0Would remove /home/partial/.bash_profile.\0dotfile_json\0{"dotfile": ".xinitrc"' >&3
    exit 0
    ;;
  complete-true)
    printf 'needs_root\0false\0state_dir\0/home/partial/.local/state/lightxdm\0state_dir_status\0remove\0state_dir_remove\0true\0action\0Would remove /home/partial/.bash_profile.\0dotfile_json\0{"dotfile": ".bash_profile", "path": "/home/partial/.bash_profile", "action": "remove"}\0complete\0true\0' >&3
    exit 0
    ;;
  *)
    exit 99
    ;;
esac
EOF
  chmod +x "$pfd_dir/bin/setpriv"

  pfd_runner=(unshare -r bash)
  [[ $EUID -ne 0 ]] || pfd_runner=(bash)

  pfd_run() {
    local mode="$1" err_file="$2"
    shift 2
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
      HOME="$pfd_dir/home" TARGET_HOME="$pfd_dir/home" \
      MACHINE_OWNER_FILE="$pfd_owner_file" \
      PATH="$pfd_dir/bin:$STUB_BIN:$PATH" \
      PFD_MODE="$mode" \
      LOGIN_FILE="$pfd_dir/shared/login" \
      GNOME_SESSION_TYPE_DEST="$pfd_dir/shared/missing-gnome" \
      PAM_KEYRING_STATE="$pfd_dir/shared/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$pfd_dir/shared/missing-base" \
      DM_STATE_FILE="$pfd_dir/shared/missing-dm" \
      DISPLAY_MANAGER_LINK="$pfd_dir/shared/no-link" \
      OVERRIDE_DIR="$pfd_dir/shared/getty.d" \
      POLKIT_RULE="$pfd_dir/shared/49-nopasswd.rules" \
      "${pfd_runner[@]}" "$REPO_ROOT/uninstall.sh" "$@" 2>"$err_file"
  }

  pfd_report=""
  pfd_want_warn="Warning: Could not preview the target home as UID 1000."
  for pfd_mode in partial-records truncated-complete complete-false truncated-value; do
    set +e
    pfd_dry_out="$(pfd_run "$pfd_mode" "$pfd_dir/${pfd_mode}.dry.err" --dry-run)"
    pfd_dry_rc=$?
    pfd_json_out="$(pfd_run "$pfd_mode" "$pfd_dir/${pfd_mode}.json.err" --dry-run --json)"
    pfd_json_rc=$?
    set -e
    pfd_dry_err="$(cat -- "$pfd_dir/${pfd_mode}.dry.err")"

    if [[ $pfd_dry_rc -ne 0 || "$pfd_dry_err" != *"$pfd_want_warn"* ||
      "$pfd_dry_out" != *"Would restore $pfd_dir/shared/login from backup"* ||
      "$pfd_dry_out" == *"Would release machine login ownership"* ]] ||
      [[ "$(sha256sum -- "${pfd_tracked_files[@]}" 2>/dev/null)" != "$pfd_before" ]]; then
      pfd_report+=" [$pfd_mode-dry: rc=$pfd_dry_rc err=$pfd_dry_err out=$pfd_dry_out]"
    fi

    if [[ $pfd_json_rc -ne 0 || -s "$pfd_dir/${pfd_mode}.json.err" ]] ||
      { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_warn = sys.argv[2]
assert d["mode"] == "uninstall-dry-run", d
assert d["machine_owner_uid"] == 1000, d
assert want_warn in d["warnings"], d["warnings"]
assert any("Would restore" in a and "login" in a for a in d["actions"]), d["actions"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$pfd_json_out" "$pfd_want_warn"; }; then
      pfd_report+=" [$pfd_mode-json: rc=$pfd_json_rc err=$(cat -- "$pfd_dir/${pfd_mode}.json.err") out=$pfd_json_out]"
    fi
  done

  # Control: the same fd-3 stream with trailing complete\0true\0 emits no warning and keeps ownership release.
  set +e
  pfd_ok_dry="$(pfd_run complete-true "$pfd_dir/ok.dry.err" --dry-run)"
  pfd_ok_dry_rc=$?
  pfd_ok_json="$(pfd_run complete-true "$pfd_dir/ok.json.err" --dry-run --json)"
  pfd_ok_json_rc=$?
  set -e
  if [[ $pfd_ok_dry_rc -ne 0 || -s "$pfd_dir/ok.dry.err" ||
    "$pfd_ok_dry" == *"Warning: Could not preview the target home"* ||
    "$pfd_ok_dry" != *"Would release machine login ownership after a successful uninstall."* ]]; then
    pfd_report+=" [complete-true-dry: rc=$pfd_ok_dry_rc err=$(cat -- "$pfd_dir/ok.dry.err") out=$pfd_ok_dry]"
  fi
  if [[ $pfd_ok_json_rc -ne 0 || -s "$pfd_dir/ok.json.err" ]] ||
    { command -v python3 >/dev/null 2>&1 && ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["warnings"] == [], d["warnings"]
assert any(a == "Would release machine login ownership after a successful uninstall." for a in d["actions"]), d["actions"]
assert any(a == "Would remove /home/partial/.bash_profile." for a in d["actions"]), d["actions"]
assert d["dotfiles"] == [{"dotfile": ".bash_profile", "path": "/home/partial/.bash_profile", "action": "remove"}], d["dotfiles"]
' "$pfd_ok_json"; }; then
    pfd_report+=" [complete-true-json: rc=$pfd_ok_json_rc err=$(cat -- "$pfd_dir/ok.json.err") out=$pfd_ok_json]"
  fi

  if [[ -z "$pfd_report" ]]; then
    pass "root uninstall --dry-run warns and withholds ownership release on partial/truncated fd-3 state streams without trailing complete=true"
  else
    fail "root uninstall --dry-run partial fd-3 state stream handling:$pfd_report"
  fi
fi

# --- Exclusive modes and standalone pairings refuse --session-journal without sudo or home writes ---
session_journal_exclusive_refusal_case() (
  local root="$TMP_DIR/session_journal_excl"
  local home="$root/home"
  local state="$root/state"
  local etc="$root/etc"
  local bin="$root/bin"
  local sudo_log="$root/sudo.log"
  local journal_file="$home/.config/lightxdm/session-journal"
  local row="" combo="" expected="" rc=0 out=""

  rm -rf -- "$root"
  mkdir -p "$home" "$state" "$etc/pam.d" "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" "$bin"
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$etc/pam.d/login"
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SJX_SUDO_LOG:?}"
exit 99
EOF
  cat >"$bin/pacman" <<'EOF'
#!/usr/bin/env bash
printf 'pacman %s\n' "$*" >>"${SJX_SUDO_LOG:?}"
exit 99
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >>"${SJX_SUDO_LOG:?}"
exit 99
EOF
  chmod +x "$bin/sudo" "$bin/pacman" "$bin/systemctl"

  for row in \
    "--status --session-journal on|--status cannot be combined" \
    "--list-sessions --session-journal on|--list-sessions cannot be combined" \
    "--shell-snippet zsh --session-journal on|--shell-snippet cannot be combined" \
    "--preflight --session-journal on|--preflight cannot be combined" \
    "--doctor --session-journal on|--doctor cannot be combined" \
    "--update --session-journal on|--update reuses the saved choices" \
    "--recover --session-journal on|--recover takes only" \
    "--fix --session-journal on|--fix takes only" \
    "--check-keyring gnome --session-journal on|--check-keyring cannot be combined" \
    "--verify-session --session-journal on|--verify-session cannot be combined" \
    "--guided --session-journal on|--guided takes only" \
    "--login-mode password --session-journal on|--login-mode takes only" \
    "--dotfile-updates diff --session-journal on|--dotfile-updates takes only" \
    "--pam-only --de i3 --session-journal on|--pam-only changes only $etc/pam.d/login and cannot be combined with --autologin, --password-login, --disk-password, --list-packages, --init-template, --setup-shell, --setup-gpg, --gpg-ssh, --gpg-replace-pinentry, --autostart-delay, --crash-window, --session-journal or --install-session." \
    "--init-template --de i3 --session-journal on|--init-template takes only" \
    "--list-packages --de i3 --session-journal on|--list-packages cannot be combined with --session-journal." \
    "--list-packages --session-journal on|Standalone --autostart-delay, --crash-window and --session-journal take only" \
    "--set-owner testuser --session-journal on|--set-owner takes only" \
    "--no-packages --session-journal on|Standalone --autostart-delay, --crash-window and --session-journal take only" \
    "--setup-shell zsh --session-journal on|Standalone --setup-shell takes only" \
    "--setup-gpg auto --session-journal on|Standalone --setup-gpg takes only" \
    "--json --session-journal on|--json requires" \
    "--status --session-journal off|--status cannot be combined"; do
    combo="${row%%|*}"
    expected="${row#*|}"
    local -a argv=()
    read -r -a argv <<<"$combo"
    : >"$sudo_log"
    rc=0
    out="$(
      env -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
        HOME="$home" \
        USER="testuser" \
        SJX_SUDO_LOG="$sudo_log" \
        XDG_STATE_HOME="$state" \
        MACHINE_OWNER_FILE="$etc/lightxdm/owner-uid" \
        LOGIN_FILE="$etc/pam.d/login" \
        GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
        DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
        DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service" \
        AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d" \
        PATH="$bin:$STUB_BIN:/usr/bin:/bin" \
        bash "$REPO_ROOT/install.sh" "${argv[@]}" 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || -s "$sudo_log" || -e "$journal_file" || -e "$home/.config" || "$out" != *"$expected"* ]]; then
      echo "combo ($combo) failed: rc=$rc expect=[$expected] sudo=$(<"$sudo_log") out=[$out]"
      return 1
    fi
  done
)
if sj_excl_out="$(session_journal_exclusive_refusal_case 2>&1)"; then
  pass "install.sh refuses --session-journal in every exclusive mode and invalid standalone combination without sudo or home writes"
else
  fail "install.sh --session-journal exclusive-mode refusal: $sj_excl_out"
fi
rm -rf "$TMP_DIR/session_journal_excl"

# --- print_shell_snippet refuses when the crash guard cannot be cut from dotfiles/.bash_profile ---
snip_guard_dir="$TMP_DIR/shell_snippet_guard_refusal"
rm -rf -- "$snip_guard_dir"
mkdir -p "$snip_guard_dir/hdr/dotfiles" "$snip_guard_dir/close/dotfiles"
snip_guard_hdr="$snip_guard_dir/hdr/dotfiles/.bash_profile"
snip_guard_close="$snip_guard_dir/close/dotfiles/.bash_profile"
snip_guard_setup_ok=1
if ! awk '{ if ($0 == "_lightxdm_record_attempt() (") { $0 = "_lightxdm_record_attempt_v2() ("; changed++ } print } END { exit (changed == 1 ? 0 : 1) }' \
  "$REPO_ROOT/dotfiles/.bash_profile" >"$snip_guard_hdr" ||
  ! awk '!dropped && $0 == ")" { dropped = 1; next } { print } END { exit (dropped == 1 ? 0 : 1) }' \
    "$REPO_ROOT/dotfiles/.bash_profile" >"$snip_guard_close"; then
  snip_guard_setup_ok=0
  fail "print_shell_snippet crash-guard refusal fixture setup (could not mutate bundled .bash_profile)"
fi
if [[ $snip_guard_setup_ok -eq 1 ]]; then
  for snip_guard_variant in hdr close; do
    snip_guard_tree="$snip_guard_dir/$snip_guard_variant"
    for snip_guard_sh in zsh fish; do
      snip_guard_home="$snip_guard_dir/home_${snip_guard_variant}_${snip_guard_sh}"
      snip_guard_out="$snip_guard_dir/${snip_guard_variant}_${snip_guard_sh}.out"
      snip_guard_err="$snip_guard_dir/${snip_guard_variant}_${snip_guard_sh}.err"
      mkdir -p "$snip_guard_home"
      snip_guard_rc=0
      (
        export HOME="$snip_guard_home"
        unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_RUNTIME_DIR ZDOTDIR
        # shellcheck disable=SC2034  # print_shell_snippet reads SCRIPT_DIR from the sourced installer
        SCRIPT_DIR="$snip_guard_tree"
        print_shell_snippet "$snip_guard_sh"
      ) >"$snip_guard_out" 2>"$snip_guard_err" || snip_guard_rc=$?
      snip_guard_err_text="$(<"$snip_guard_err")"
      snip_guard_home_entries="$(find "$snip_guard_home" -mindepth 1 -print -quit)"
      if [[ $snip_guard_rc -eq 1 && ! -s "$snip_guard_out" &&
        "$snip_guard_err_text" == *"Could not read the TTY1 crash guard from the bundled .bash_profile."* &&
        -z "$snip_guard_home_entries" ]]; then
        pass "print_shell_snippet refuses $snip_guard_sh when bundled .bash_profile crash guard cannot be cut ($snip_guard_variant)"
      else
        fail "print_shell_snippet crash-guard refusal ($snip_guard_variant $snip_guard_sh: rc=$snip_guard_rc, out_bytes=$(wc -c <"$snip_guard_out"), err=$snip_guard_err_text, home=$snip_guard_home_entries)"
      fi
    done
  done
fi
rm -rf -- "$snip_guard_dir"

# --- Shared checked PAM rollback plan: probe/comparison failures stop live uninstall and previews without mutating state ---
pam_rollback_probe_failure_case() (
  local root="$TMP_DIR/pam_probe_failure"
  local runner_script="$REPO_ROOT/uninstall.sh"
  local owner_uid=1000
  local -a runner=()
  local real_grep="" real_sed=""
  local mode="" kind="" case_dir="" bin_dir="" fail_expect=""
  local dry_out="" dry_rc=0 json_out="" json_rc=0 live_out="" live_rc=0
  local ctrl_dir="" leg_dir="" leg_backup="" leg_json="" leg_json_rc=0 leg_live_out="" leg_live_rc=0
  local -a mode_args=()

  rm -rf -- "$root"
  mkdir -p "$root"
  real_grep="$(PATH="/usr/bin:/bin" command -v grep)"
  real_sed="$(PATH="/usr/bin:/bin" command -v sed)"

  if [[ $EUID -eq 0 ]]; then
    runner=(bash)
  elif [[ $can_unshare -eq 1 ]]; then
    runner=(unshare -r bash)
  else
    mkdir -p "$root/fake-root"
    # shellcheck disable=SC2016  # literal bash text matched in sed
    sed -e 's/if \[\[ \$keyring_only -eq 1 || "\$MACHINE_OWNER_UID" == unknown \]\] || machine_owner_matches "\$EUID"; then/if false; then/' \
      -e 's/if \[\[ \$EUID -ne 0 \]\]; then/if false; then/' \
      "$REPO_ROOT/uninstall.sh" >"$root/fake-root/uninstall.sh"
    ln -s "$REPO_ROOT/lib" "$root/fake-root/lib"
    ln -s "$REPO_ROOT/dotfiles" "$root/fake-root/dotfiles"
    ln -s "$REPO_ROOT/enable-autologin.sh" "$root/fake-root/enable-autologin.sh"
    runner=(bash)
    runner_script="$root/fake-root/uninstall.sh"
    owner_uid="$EUID"
  fi

  setup_case() {
    local d="$1" gnome_block=""
    rm -rf -- "$d"
    mkdir -p "$d/owner" "$d/home/.local/state/lightxdm" "$d/getty.d" "$d/bin"
    chmod 755 "$d/owner"
    printf '%s\n' "$owner_uid" >"$d/owner/owner-uid"
    chmod 644 "$d/owner/owner-uid"
    printf '%s\n' \
      '#%PAM-1.0' \
      'auth       include      system-local-login' \
      "$PAM_KWALLET_AUTH" \
      'session    include      system-local-login' >"$d/login.lightxdm.bak"
    gnome_block="$(gnome_session_type_block testuser)"
    printf '%s\n%s\n%s\n' \
      "$(cat -- "$d/login.lightxdm.bak")" \
      "$PAM_KWALLET_SESSION" \
      "${gnome_block%"$GNOME_SESSION_TYPE_DEST"}$d/gnome-session-type.conf" >"$d/login"
    cp -- "$d/login" "$d/login.before"
    cp -- "$d/login.lightxdm.bak" "$d/login.bak.before"
    printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$d/gnome-session-type.conf"
    printf 'kwallet\n' >"$d/pam-keyring"
    printf 'base-ok\n' >"$d/pam-login-base"
    # shellcheck disable=SC2016  # $TERM is literal systemd syntax
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
      >"$d/getty.d/lightxdm-autologin.conf"
    cp -- "$POLKIT_RULE_SRC" "$d/49-nopasswd.rules"
    printf 'sddm.service\n' >"$d/dm-state"
    cp -- "$REPO_ROOT/dotfiles/.bash_profile" "$d/home/.bash_profile"
    printf '# original user bash_profile\n' >"$d/home/.bash_profile.lightxdm.bak"
    cp -- "$d/home/.bash_profile" "$d/bash_profile.before"
    printf 'de=gnome\nno_packages=1\n' >"$d/home/.local/state/lightxdm/install-choices"
    cat >"$d/bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called" >&2
exit 99
EOF
    chmod +x "$d/bin/sudo"
  }

  state_unchanged() {
    local d="$1"
    cmp -s -- "$d/login" "$d/login.before" &&
      grep -Fxq -- "$PAM_KWALLET_AUTH" "$d/login" &&
      cmp -s -- "$d/login.lightxdm.bak" "$d/login.bak.before" &&
      [[ -f "$d/gnome-session-type.conf" && -f "$d/pam-keyring" && "$(<"$d/pam-keyring")" == "kwallet" &&
        -f "$d/pam-login-base" && -f "$d/getty.d/lightxdm-autologin.conf" && -f "$d/49-nopasswd.rules" &&
        -f "$d/dm-state" && "$(<"$d/dm-state")" == "sddm.service" ]] &&
      cmp -s -- "$d/home/.bash_profile" "$d/bash_profile.before" &&
      [[ -f "$d/home/.bash_profile.lightxdm.bak" && -f "$d/home/.local/state/lightxdm/install-choices" &&
        -f "$d/owner/owner-uid" && "$(<"$d/owner/owner-uid")" == "$owner_uid" ]]
  }

  run_case() {
    local d="$1" path_prefix="$2" err_file="$3"
    shift 3
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$d/home" TARGET_HOME="$d/home" \
      PATH="$path_prefix:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$d/owner/owner-uid" \
      LOGIN_FILE="$d/login" \
      GNOME_SESSION_TYPE_DEST="$d/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$d/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$d/pam-login-base" \
      OVERRIDE_DIR="$d/getty.d" \
      POLKIT_RULE="$d/49-nopasswd.rules" \
      DM_STATE_FILE="$d/dm-state" \
      DISPLAY_MANAGER_LINK="$d/no-dm-link" \
      "${runner[@]}" "$runner_script" "$@" 2>"$err_file"
  }

  for kind in backup-grep login-grep sha256sum sed-producer; do
    for mode in full keyring-only; do
      case_dir="$root/${kind}_${mode}"
      setup_case "$case_dir"
      bin_dir="$case_dir/bin"
      mode_args=()
      [[ "$mode" == full ]] || mode_args=(--keyring-only)
      case "$kind" in
        backup-grep)
          cat >"$bin_dir/grep" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login.lightxdm.bak" ]]; then
    exit 2
  fi
done
exec "$real_grep" "\$@"
EOF
          chmod +x "$bin_dir/grep"
          fail_expect="Cannot check $case_dir/login.lightxdm.bak for lightXDM keyring PAM lines"
          ;;
        login-grep)
          cat >"$bin_dir/grep" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login" ]]; then
    exit 2
  fi
done
exec "$real_grep" "\$@"
EOF
          chmod +x "$bin_dir/grep"
          fail_expect="Cannot check $case_dir/login for lightXDM keyring PAM lines"
          ;;
        sha256sum)
          cat >"$bin_dir/sha256sum" <<'EOF'
#!/usr/bin/env bash
exit 2
EOF
          # Late, so that the comparison has always stopped before sed writes to it.
          cat >"$bin_dir/sed" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login" ]]; then
    sleep 0.3
  fi
done
exec "$real_sed" "\$@"
EOF
          chmod +x "$bin_dir/sha256sum" "$bin_dir/sed"
          fail_expect="Cannot compare $case_dir/login against $case_dir/login.lightxdm.bak"
          ;;
        sed-producer)
          cat >"$bin_dir/sed" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login" ]]; then
    exit 1
  fi
done
exec "$real_sed" "\$@"
EOF
          chmod +x "$bin_dir/sed"
          fail_expect="Cannot read $case_dir/login to compare against $case_dir/login.lightxdm.bak"
          ;;
      esac

      : >"$STUB_LOG"
      dry_rc=0
      dry_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/dry.err" "${mode_args[@]}" --dry-run)" || dry_rc=$?
      json_rc=0
      json_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/json.err" "${mode_args[@]}" --dry-run --json)" || json_rc=$?
      live_rc=0
      live_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/live.err" "${mode_args[@]}")" || live_rc=$?

      if [[ $dry_rc -ne 0 || "$(<"$case_dir/dry.err")" != *"Warning: $fail_expect"*"Review"* || "$dry_out" == *"Would "* ]]; then
        printf '%s/%s prose preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$mode" "$dry_rc" "$(<"$case_dir/dry.err")" "$dry_out"
        return 1
      fi
      if [[ $json_rc -ne 0 || -s "$case_dir/json.err" ]] ||
        ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
expect = sys.argv[2]
pam = d["pam"]
assert pam["status"] == "needs-review", pam
assert pam["keep_backup"] is True, pam
assert pam["gnome_lines_to_remove"] == 0, pam
assert pam["lightxdm_lines_to_remove"] == 0, pam
assert pam["residual_keyring_warning"] is False, pam
assert d["pam_keyring_state"]["status"] == "kept", d
assert d["actions"] == [], d["actions"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [], d
assert d["state_files"]["files"] == [], d["state_files"]
assert any(expect in w and "Review" in w for w in d["warnings"]), d["warnings"]
kept = "kept-keyring-only" if d["keyring_only"] else "kept"
for key in ("gnome_session_type", "pam_login_base_state", "autologin", "polkit", "display_managers", "state_files"):
    assert d[key]["status"] == kept, (key, d[key])
' "$json_out" "$fail_expect"; then
        printf '%s/%s json preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$mode" "$json_rc" "$(<"$case_dir/json.err")" "$json_out"
        return 1
      fi
      if [[ $live_rc -eq 0 || -s "$STUB_LOG" ]] || ! state_unchanged "$case_dir"; then
        printf '%s/%s live failed: rc=%d log=[%s] err=[%s] out=[%s]\n' "$kind" "$mode" "$live_rc" "$(<"$STUB_LOG")" "$(<"$case_dir/live.err")" "$live_out"
        return 1
      fi
      if [[ "$kind" != sed-producer && "$(<"$case_dir/live.err")" != *"Error: $fail_expect"* ]]; then
        printf '%s/%s live stderr missing diagnostic: err=[%s]\n' "$kind" "$mode" "$(<"$case_dir/live.err")"
        return 1
      fi
    done
  done

  # A --keyring-only preview whose second read of the edited login stream (the residual keyring check) fails
  # stops for review instead of dropping the residual warning.
  case_dir="$root/residual-sed_keyring-only"
  setup_case "$case_dir"
  bin_dir="$case_dir/bin"
  cat >"$bin_dir/sed" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
  if [[ "\$arg" == "$case_dir/login" ]]; then
    if [[ -e "$case_dir/sed.seen" ]]; then
      exit 1
    fi
    : >"$case_dir/sed.seen"
  fi
done
exec "$real_sed" "\$@"
EOF
  chmod +x "$bin_dir/sed"
  fail_expect="Cannot check $case_dir/login for remaining PAM keyring rules"
  rm -f -- "$case_dir/sed.seen"
  dry_rc=0
  dry_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/dry.err" --keyring-only --dry-run)" || dry_rc=$?
  rm -f -- "$case_dir/sed.seen"
  json_rc=0
  json_out="$(run_case "$case_dir" "$bin_dir" "$case_dir/json.err" --keyring-only --dry-run --json)" || json_rc=$?
  if [[ $dry_rc -ne 0 || "$(<"$case_dir/dry.err")" != *"Warning: $fail_expect"*"Review"* || "$dry_out" == *"Would "* ]] ||
    [[ $json_rc -ne 0 ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "needs-review", d["pam"]
assert any(sys.argv[2] in w for w in d["warnings"]), d["warnings"]
' "$json_out" "$fail_expect" || ! state_unchanged "$case_dir"; then
    printf 'residual-sed/keyring-only preview failed: rc=%d/%d err=[%s] out=[%s] json=[%s]\n' "$dry_rc" "$json_rc" \
      "$(<"$case_dir/dry.err")" "$dry_out" "$json_out"
    return 1
  fi

  # Normal control 1: full uninstall with GNOME + original kwallet auth rule preserves the original rule and finishes cleanly.
  ctrl_dir="$root/ctrl_full"
  setup_case "$ctrl_dir"
  : >"$STUB_LOG"
  live_rc=0
  live_out="$(run_case "$ctrl_dir" "$ctrl_dir/bin" "$ctrl_dir/live.err")" || live_rc=$?
  if [[ $live_rc -ne 0 ]] || ! cmp -s -- "$ctrl_dir/login" "$ctrl_dir/login.bak.before" ||
    ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$ctrl_dir/login" ||
    grep -Fq -- "$PAM_KWALLET_SESSION" "$ctrl_dir/login" ||
    [[ -e "$ctrl_dir/login.lightxdm.bak" || -e "$ctrl_dir/gnome-session-type.conf" ||
      -e "$ctrl_dir/pam-keyring" || -e "$ctrl_dir/pam-login-base" || -e "$ctrl_dir/owner/owner-uid" ]]; then
    printf 'ctrl_full failed: rc=%d err=[%s] out=[%s]\n' "$live_rc" "$(<"$ctrl_dir/live.err")" "$live_out"
    return 1
  fi

  # Normal control 2: --keyring-only with legacy backup missing final newline preserves original rule, restores backup and warns on residual keyring.
  leg_dir="$root/ctrl_legacy_nonl"
  setup_case "$leg_dir"
  rm -f -- "$leg_dir/login.lightxdm.bak"
  leg_backup="$leg_dir/login.lightxde.bak.1751000000"
  printf '%s\n%s\n%s\n%s' \
    '#%PAM-1.0' \
    'auth       include      system-local-login' \
    "$PAM_KWALLET_AUTH" \
    'session    include      system-local-login' >"$leg_backup"
  cp -- "$leg_backup" "$leg_dir/legacy.before"
  printf '%s\n%s\n' "$(cat -- "$leg_backup")" "$PAM_KWALLET_SESSION" >"$leg_dir/login"
  leg_json_rc=0
  leg_json="$(run_case "$leg_dir" "$leg_dir/bin" "$leg_dir/json.err" --keyring-only --dry-run --json)" || leg_json_rc=$?
  if [[ $leg_json_rc -ne 0 || -s "$leg_dir/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "restore-from-backup", d
assert d["pam"]["backup_file"] == sys.argv[2], d
assert d["pam"]["keep_backup"] is False, d
assert d["pam"]["lightxdm_lines_to_remove"] == 1, d
assert d["pam"]["residual_keyring_warning"] is True, d
assert d["pam_keyring_state"]["status"] == "remove", d
' "$leg_json" "$leg_backup"; then
    printf 'ctrl_legacy_nonl preview failed: rc=%d err=[%s] out=[%s]\n' "$leg_json_rc" "$(<"$leg_dir/json.err")" "$leg_json"
    return 1
  fi
  leg_live_rc=0
  leg_live_out="$(run_case "$leg_dir" "$leg_dir/bin" "$leg_dir/live.err" --keyring-only)" || leg_live_rc=$?
  if [[ $leg_live_rc -ne 0 ]] || ! cmp -s -- "$leg_dir/login" "$leg_dir/legacy.before" ||
    [[ -e "$leg_backup" || -e "$leg_dir/pam-keyring" || ! -f "$leg_dir/owner/owner-uid" ]] ||
    [[ "$(<"$leg_dir/live.err")" != *"still configures PAM keyring unlock"* ]]; then
    printf 'ctrl_legacy_nonl live failed: rc=%d err=[%s] out=[%s]\n' "$leg_live_rc" "$(<"$leg_dir/live.err")" "$leg_live_out"
    return 1
  fi
)
if pam_probe_out="$(pam_rollback_probe_failure_case 2>&1)"; then
  pass "uninstall stops live rollback and previews on PAM exact-line probe, producer, and checksum failures while keeping normal rollback"
else
  fail "uninstall PAM probe/comparison failure handling: $pam_probe_out"
fi
rm -rf -- "$TMP_DIR/pam_probe_failure"

# --- Legacy Polkit comparison failure: stop live rollback and previews without losing owner state or breaking normal rules ---
polkit_comparison_failure_case() (
  local root="$TMP_DIR/polkit_cmp_failure"
  local fail_bin="$root/fail_bin" sudo_bin="$root/sudo_bin" unowned_owner_dir="$root/unowned_owner"
  local unowned_owner_file="$unowned_owner_dir/owner-uid"
  local kind="" case_dir="" fail_expect="" marker_path="" polkit_before=""
  local dry_out="" dry_rc=0 json_out="" json_rc=0 live_out="" live_rc=0
  local dir_case="" dir_target="" pam_prec_case="" ko_dir_case="" inacc_case="" inacc_kind=""
  local lock_case="" lock_out="" lock_rc=0
  local ko_case="" ko_json="" ko_json_rc=0 ko_live="" ko_live_rc=0
  local uo_case="" uo_expect="" uo_home_before="" uo_rule_before=""
  local nr_case="" nr_json="" nr_json_rc=0 nr_live="" nr_live_rc=0
  local ctrl_kind="" ctrl_case="" ctrl_bin="" ctrl_want_status="" ctrl_want_edited="False"
  local uo_foreign=""

  rm -rf -- "$root"
  mkdir -p "$fail_bin" "$sudo_bin" "$unowned_owner_dir"
  chmod 755 "$unowned_owner_dir"

  cat >"$sudo_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called" >&2
exit 99
EOF
  chmod +x "$sudo_bin/sudo"
  cp -- "$sudo_bin/sudo" "$fail_bin/sudo"

  cat >"$fail_bin/sha256sum" <<EOF
#!/usr/bin/env bash
if [[ \$# -gt 0 ]]; then
  command -p sha256sum "\$@"
  exit \$?
fi
tmp="\$(mktemp)"
trap 'rm -f -- "\$tmp"' EXIT
cat >"\$tmp"
if cmp -s -- "\$tmp" "$POLKIT_RULE_SRC"; then
  echo probe >>"$fail_bin/probes"
  echo "sha256sum: simulated polkit comparison failure" >&2
  exit 1
fi
command -p sha256sum <"\$tmp"
EOF
  chmod +x "$fail_bin/sha256sum"

  run_owner_case() {
    local d="$1" dm_path="$2" path_prefix="$3" err_file="$4"
    shift 4
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$d/home" TARGET_HOME="$d/home" \
      PATH="$path_prefix:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$d/owner/owner-uid" \
      LOGIN_FILE="$d/login" \
      GNOME_SESSION_TYPE_DEST="$d/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$d/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$d/pam-login-base" \
      OVERRIDE_DIR="$d/getty.d" \
      POLKIT_RULE="$d/49-nopasswd.rules" \
      DM_STATE_FILE="$dm_path" \
      DISPLAY_MANAGER_LINK="$d/no-dm-link" \
      SYSTEMD_UNIT_DIRS="$d/etc-units:$d/usr-units" \
      "${dm_blk_runner[@]}" "$dm_blk_script" "$@" 2>"$err_file"
  }

  run_unowned_root() {
    local d="$1" path_prefix="$2" err_file="$3"
    shift 3
    env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
      HOME="$d/home" TARGET_HOME="$d/home" \
      MACHINE_OWNER_FILE="$unowned_owner_file" \
      UOD_SIM_UID="$EUID" UOD_ORIG_STUB_BIN="$STUB_BIN" \
      PATH="$path_prefix:$uod_path" \
      LOGIN_FILE="$d/shared/login" \
      GNOME_SESSION_TYPE_DEST="$d/shared/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$d/shared/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$d/shared/pam-login-base" \
      DM_STATE_FILE="$d/shared/dm-state" \
      DISPLAY_MANAGER_LINK="$d/shared/no-link" \
      OVERRIDE_DIR="$d/shared/getty.d" \
      POLKIT_RULE="$d/shared/49-nopasswd.rules" \
      "${uod_root_runner[@]}" "$uod_root_script" "$@" 2>"$err_file"
  }

  # 1) Full owner rollback (live and both previews) stops before PAM mutation on Polkit comparison failure
  #    across marker-less legacy rules, backup markers, and absent markers without renaming/removing or releasing ownership.
  for kind in unmarked backup absent-marker; do
    case_dir="$root/owner_${kind}"
    dm_blk_setup_case "$case_dir"
    printf 'sddm.service\n' >"$case_dir/dm-state"
    marker_path=""
    case "$kind" in
      backup)
        marker_path="$case_dir/49-nopasswd.rules.lightxdm.bak"
        printf '// original admin polkit rule\n' >"$marker_path"
        ;;
      absent-marker)
        marker_path="$case_dir/49-nopasswd.rules.lightxdm.absent"
        : >"$marker_path"
        ;;
    esac
    polkit_before="$(sha256sum -- "$case_dir/49-nopasswd.rules")"
    fail_expect="Cannot compare $case_dir/49-nopasswd.rules against lightXDM Polkit rules. Review $case_dir/49-nopasswd.rules before uninstalling."

    : >"$STUB_LOG"
    dry_rc=0
    dry_out="$(run_owner_case "$case_dir" "$case_dir/dm-state" "$fail_bin" "$case_dir/dry.err" --dry-run)" || dry_rc=$?
    json_rc=0
    json_out="$(run_owner_case "$case_dir" "$case_dir/dm-state" "$fail_bin" "$case_dir/json.err" --dry-run --json)" || json_rc=$?
    live_rc=0
    live_out="$(run_owner_case "$case_dir" "$case_dir/dm-state" "$fail_bin" "$case_dir/live.err")" || live_rc=$?

    if [[ $dry_rc -ne 0 || "$(<"$case_dir/dry.err")" != *"Warning: $fail_expect Uninstall would stop before making changes."* || "$dry_out" == *"Would "* ]]; then
      printf 'owner/%s prose preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$dry_rc" "$(<"$case_dir/dry.err")" "$dry_out"
      return 1
    fi
    if [[ $json_rc -ne 0 || -s "$case_dir/json.err" ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
expect = sys.argv[2]
assert d["needs_root"] is False, d
assert d["polkit"]["status"] == "needs-review" and d["polkit"]["edited_backup"] is None, d["polkit"]
pam = d["pam"]
assert pam["status"] == "kept" and pam["keep_backup"] is True, pam
assert pam["gnome_lines_to_remove"] == 0 and pam["lightxdm_lines_to_remove"] == 0 and pam["residual_keyring_warning"] is False, pam
for key in ("gnome_session_type", "pam_keyring_state", "pam_login_base_state", "autologin", "display_managers", "state_files"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["actions"] == [], d["actions"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [] and d["state_files"]["files"] == [], d
assert any(expect in w and "Uninstall would stop before making changes." in w for w in d["warnings"]), d["warnings"]
' "$json_out" "$fail_expect"; then
      printf 'owner/%s json preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$json_rc" "$(<"$case_dir/json.err")" "$json_out"
      return 1
    fi
    if [[ $live_rc -eq 0 || "$(<"$case_dir/live.err")" != *"Error: $fail_expect"* || -s "$STUB_LOG" ]] ||
      ! dm_blk_unchanged "$case_dir" ||
      [[ "$(sha256sum -- "$case_dir/49-nopasswd.rules" 2>/dev/null)" != "$polkit_before" ]] ||
      [[ "$(<"$case_dir/dm-state")" != "sddm.service" ]] ||
      compgen -G "$case_dir/49-nopasswd.rules.lightxdm-edited*" >/dev/null ||
      { [[ -n "$marker_path" ]] && [[ ! -f "$marker_path" ]]; }; then
      printf 'owner/%s live failed: rc=%d log=[%s] err=[%s] out=[%s]\n' "$kind" "$live_rc" "$(<"$STUB_LOG")" "$(<"$case_dir/live.err")" "$live_out"
      return 1
    fi
  done

  # 1b) A real directory at the selected Polkit backup or absence-marker path stops full owner rollback
  #     (live, prose preview and JSON preview) before PAM/autologin mutation, including when the active
  #     rule is missing, while preserving PAM error precedence, backup precedence, link semantics,
  #     inaccessible-path handling and --keyring-only independence.
  for kind in bak-present absent-present bak-missing absent-missing; do
    dir_case="$root/owner_dir_${kind}"
    dm_blk_setup_case "$dir_case"
    printf 'sddm.service\n' >"$dir_case/dm-state"
    case "$kind" in
      bak-*)
        marker_path="$dir_case/49-nopasswd.rules.lightxdm.bak"
        ;;
      absent-*)
        marker_path="$dir_case/49-nopasswd.rules.lightxdm.absent"
        ;;
    esac
    mkdir -- "$marker_path"
    printf 'sentinel\n' >"$marker_path/keep"
    if [[ "$kind" == *-missing ]]; then
      rm -f -- "$dir_case/49-nopasswd.rules"
      polkit_before=""
    else
      polkit_before="$(sha256sum -- "$dir_case/49-nopasswd.rules")"
    fi
    fail_expect="$marker_path is a directory. Review this path before uninstalling."

    : >"$STUB_LOG"
    dry_rc=0
    dry_out="$(run_owner_case "$dir_case" "$dir_case/dm-state" "$sudo_bin" "$dir_case/dry.err" --dry-run)" || dry_rc=$?
    json_rc=0
    json_out="$(run_owner_case "$dir_case" "$dir_case/dm-state" "$sudo_bin" "$dir_case/json.err" --dry-run --json)" || json_rc=$?
    live_rc=0
    live_out="$(run_owner_case "$dir_case" "$dir_case/dm-state" "$sudo_bin" "$dir_case/live.err")" || live_rc=$?

    if [[ $dry_rc -ne 0 || "$(<"$dir_case/dry.err")" != *"Warning: $fail_expect Uninstall would stop before making changes."* || "$dry_out" == *"Would "* ]]; then
      printf 'owner-dir/%s prose preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$dry_rc" "$(<"$dir_case/dry.err")" "$dry_out"
      return 1
    fi
    if [[ $json_rc -ne 0 || -s "$dir_case/json.err" ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
expect = sys.argv[2]
assert d["needs_root"] is False, d
assert d["polkit"]["status"] == "needs-review" and d["polkit"]["edited_backup"] is None, d["polkit"]
pam = d["pam"]
assert pam["status"] == "kept" and pam["keep_backup"] is True, pam
assert pam["gnome_lines_to_remove"] == 0 and pam["lightxdm_lines_to_remove"] == 0 and pam["residual_keyring_warning"] is False, pam
for key in ("gnome_session_type", "pam_keyring_state", "pam_login_base_state", "autologin", "display_managers", "state_files"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["actions"] == [], d["actions"]
assert d["dotfiles"] == [] and d["shell_hooks"] == [] and d["state_files"]["files"] == [], d
assert any(expect in w and "Uninstall would stop before making changes." in w for w in d["warnings"]), d["warnings"]
' "$json_out" "$fail_expect"; then
      printf 'owner-dir/%s json preview failed: rc=%d err=[%s] out=[%s]\n' "$kind" "$json_rc" "$(<"$dir_case/json.err")" "$json_out"
      return 1
    fi
    if [[ $live_rc -eq 0 || "$(<"$dir_case/live.err")" != *"Error: $fail_expect"* || -s "$STUB_LOG" ]] ||
      [[ "$(<"$dir_case/dm-state")" != "sddm.service" ]] ||
      compgen -G "$dir_case/49-nopasswd.rules.lightxdm-edited*" >/dev/null ||
      [[ ! -d "$marker_path" || -L "$marker_path" || "$(<"$marker_path/keep")" != "sentinel" ]]; then
      printf 'owner-dir/%s live failed: rc=%d log=[%s] err=[%s] out=[%s]\n' "$kind" "$live_rc" "$(<"$STUB_LOG")" "$(<"$dir_case/live.err")" "$live_out"
      return 1
    fi
    if [[ "$kind" == *-missing ]]; then
      if [[ -e "$dir_case/49-nopasswd.rules" || -L "$dir_case/49-nopasswd.rules" ]] ||
        ! cmp -s -- "$dir_case/login" "$dir_case/login.before" ||
        ! cmp -s -- "$dir_case/login.lightxdm.bak" "$dir_case/login.bak.before" ||
        [[ ! -f "$dir_case/gnome-session-type.conf" || ! -f "$dir_case/pam-keyring" || ! -f "$dir_case/pam-login-base" ||
          ! -f "$dir_case/getty.d/lightxdm-autologin.conf" || ! -f "$dir_case/home/.bash_profile.lightxdm.bak" ||
          ! -f "$dir_case/home/.local/state/lightxdm/install-choices" ||
          ! -f "$dir_case/owner/owner-uid" || "$(<"$dir_case/owner/owner-uid")" != "$dm_blk_owner_uid" ]] ||
        ! cmp -s -- "$dir_case/home/.bash_profile" "$dir_case/bash_profile.before"; then
        printf 'owner-dir/%s missing-rule post-state changed: rc=%d err=[%s] out=[%s]\n' "$kind" "$live_rc" "$(<"$dir_case/live.err")" "$live_out"
        return 1
      fi
    else
      if ! dm_blk_unchanged "$dir_case" ||
        [[ "$(sha256sum -- "$dir_case/49-nopasswd.rules" 2>/dev/null)" != "$polkit_before" ]]; then
        printf 'owner-dir/%s present-rule post-state changed: rc=%d err=[%s] out=[%s]\n' "$kind" "$live_rc" "$(<"$dir_case/live.err")" "$live_out"
        return 1
      fi
    fi
  done

  # PAM error precedence: an earlier PAM failure still reports before a Polkit metadata directory.
  pam_prec_case="$root/owner_dir_pam_precedence"
  dm_blk_setup_case "$pam_prec_case"
  printf 'sddm.service\n' >"$pam_prec_case/dm-state"
  rm -- "$pam_prec_case/pam-keyring"
  mkdir -- "$pam_prec_case/pam-keyring" "$pam_prec_case/49-nopasswd.rules.lightxdm.bak"
  : >"$STUB_LOG"
  dry_rc=0
  dry_out="$(run_owner_case "$pam_prec_case" "$pam_prec_case/dm-state" "$sudo_bin" "$pam_prec_case/dry.err" --dry-run)" || dry_rc=$?
  json_rc=0
  json_out="$(run_owner_case "$pam_prec_case" "$pam_prec_case/dm-state" "$sudo_bin" "$pam_prec_case/json.err" --dry-run --json)" || json_rc=$?
  live_rc=0
  live_out="$(run_owner_case "$pam_prec_case" "$pam_prec_case/dm-state" "$sudo_bin" "$pam_prec_case/live.err")" || live_rc=$?
  if [[ $dry_rc -ne 0 || "$(<"$pam_prec_case/dry.err")" != *"Warning: $pam_prec_case/pam-keyring is not a regular file"* ||
    "$(<"$pam_prec_case/dry.err")" == *"49-nopasswd.rules.lightxdm.bak"* || "$dry_out" == *"Would "* ]] ||
    [[ $json_rc -ne 0 || -s "$pam_prec_case/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "needs-review" and d["polkit"]["status"] == "kept", d
assert d["actions"] == [], d["actions"]
assert any(sys.argv[2] in w and "is not a regular file" in w for w in d["warnings"]), d["warnings"]
assert all("49-nopasswd.rules.lightxdm.bak" not in w for w in d["warnings"]), d["warnings"]
' "$json_out" "$pam_prec_case/pam-keyring" ||
    [[ $live_rc -eq 0 || "$(<"$pam_prec_case/live.err")" != *"Error: $pam_prec_case/pam-keyring is not a regular file"* ||
      "$(<"$pam_prec_case/live.err")" == *"49-nopasswd.rules.lightxdm.bak"* || -s "$STUB_LOG" ]] ||
    ! dm_blk_unchanged "$pam_prec_case" pam-keyring ||
    [[ ! -d "$pam_prec_case/49-nopasswd.rules.lightxdm.bak" || -L "$pam_prec_case/49-nopasswd.rules.lightxdm.bak" ]]; then
    printf 'owner-dir/pam-precedence failed: dry_rc=%d json_rc=%d live_rc=%d err=[%s] json=[%s]\n' \
      "$dry_rc" "$json_rc" "$live_rc" "$(<"$pam_prec_case/live.err")" "$json_out"
    return 1
  fi

  # --keyring-only stays independent of a Polkit metadata directory.
  ko_dir_case="$root/owner_dir_keyring_only"
  dm_blk_setup_case "$ko_dir_case"
  printf 'sddm.service\n' >"$ko_dir_case/dm-state"
  mkdir -- "$ko_dir_case/49-nopasswd.rules.lightxdm.bak"
  : >"$STUB_LOG"
  ko_json_rc=0
  ko_json="$(run_owner_case "$ko_dir_case" "$ko_dir_case/dm-state" "$sudo_bin" "$ko_dir_case/json.err" --keyring-only --dry-run --json)" || ko_json_rc=$?
  ko_live_rc=0
  ko_live="$(run_owner_case "$ko_dir_case" "$ko_dir_case/dm-state" "$sudo_bin" "$ko_dir_case/live.err" --keyring-only)" || ko_live_rc=$?
  if [[ $ko_json_rc -ne 0 || -s "$ko_dir_case/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["keyring_only"] is True and d["warnings"] == [], d
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["polkit"]["status"] == "kept-keyring-only", d["polkit"]
' "$ko_json" ||
    [[ $ko_live_rc -ne 0 || -s "$STUB_LOG" || -e "$ko_dir_case/pam-keyring" ]] ||
    ! cmp -s -- "$ko_dir_case/login" "$ko_dir_case/login.bak.before" ||
    [[ ! -f "$ko_dir_case/49-nopasswd.rules" || ! -d "$ko_dir_case/49-nopasswd.rules.lightxdm.bak" ||
      -L "$ko_dir_case/49-nopasswd.rules.lightxdm.bak" || ! -f "$ko_dir_case/getty.d/lightxdm-autologin.conf" ||
      ! -f "$ko_dir_case/owner/owner-uid" || "$(<"$ko_dir_case/dm-state")" != "sddm.service" ]] ||
    ! cmp -s -- "$ko_dir_case/home/.bash_profile" "$ko_dir_case/bash_profile.before"; then
    printf 'owner-dir/keyring-only failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
      "$ko_json_rc" "$ko_live_rc" "$(<"$ko_dir_case/live.err")" "$ko_live" "$ko_json"
    return 1
  fi

  # Backup precedence and symlink-to-directory link semantics stay intact.
  for kind in bak-precedence symlink-dir-bak symlink-dir-absent; do
    dir_case="$root/owner_dir_ctrl_${kind}"
    dm_blk_setup_case "$dir_case"
    dir_target="$dir_case/target-dir"
    mkdir -- "$dir_target"
    printf 'keep\n' >"$dir_target/sentinel"
    case "$kind" in
      bak-precedence)
        printf '// backup wins over absent dir\n' >"$dir_case/49-nopasswd.rules.lightxdm.bak"
        mkdir -- "$dir_case/49-nopasswd.rules.lightxdm.absent"
        printf 'keep\n' >"$dir_case/49-nopasswd.rules.lightxdm.absent/sentinel"
        ctrl_want_status="restore-from-backup"
        ;;
      symlink-dir-bak)
        ln -s "$dir_target" "$dir_case/49-nopasswd.rules.lightxdm.bak"
        ctrl_want_status="restore-from-backup"
        ;;
      symlink-dir-absent)
        ln -s "$dir_target" "$dir_case/49-nopasswd.rules.lightxdm.absent"
        ctrl_want_status="remove"
        ;;
    esac
    json_rc=0
    json_out="$(run_owner_case "$dir_case" "$dir_case/missing-dm" "$sudo_bin" "$dir_case/json.err" --dry-run --json)" || json_rc=$?
    live_rc=0
    live_out="$(run_owner_case "$dir_case" "$dir_case/missing-dm" "$sudo_bin" "$dir_case/live.err")" || live_rc=$?
    if [[ $json_rc -ne 0 || -s "$dir_case/json.err" || $live_rc -ne 0 ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["warnings"] == [] and d["needs_root"] is False, d
assert d["polkit"]["status"] == sys.argv[2] and d["polkit"]["edited_backup"] is None, d["polkit"]
assert any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$json_out" "$ctrl_want_status" ||
      [[ -e "$dir_case/owner/owner-uid" ]] ||
      ! cmp -s -- "$dir_case/login" "$dir_case/login.bak.before" ||
      [[ ! -d "$dir_target" || "$(<"$dir_target/sentinel")" != "keep" ]]; then
      printf 'owner-dir-ctrl/%s failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
        "$kind" "$json_rc" "$live_rc" "$(<"$dir_case/live.err")" "$live_out" "$json_out"
      return 1
    fi
    case "$kind" in
      bak-precedence)
        if [[ ! -f "$dir_case/49-nopasswd.rules" || -L "$dir_case/49-nopasswd.rules" ||
          "$(<"$dir_case/49-nopasswd.rules")" != "// backup wins over absent dir" ||
          -e "$dir_case/49-nopasswd.rules.lightxdm.bak" || -L "$dir_case/49-nopasswd.rules.lightxdm.bak" ||
          ! -d "$dir_case/49-nopasswd.rules.lightxdm.absent" ||
          "$(<"$dir_case/49-nopasswd.rules.lightxdm.absent/sentinel")" != "keep" ]]; then
          printf 'owner-dir-ctrl/bak-precedence post-state mismatch\n'
          return 1
        fi
        ;;
      symlink-dir-bak)
        if [[ ! -L "$dir_case/49-nopasswd.rules" || "$(readlink -- "$dir_case/49-nopasswd.rules")" != "$dir_target" ||
          -e "$dir_case/49-nopasswd.rules.lightxdm.bak" || -L "$dir_case/49-nopasswd.rules.lightxdm.bak" ]]; then
          printf 'owner-dir-ctrl/symlink-dir-bak post-state mismatch\n'
          return 1
        fi
        ;;
      symlink-dir-absent)
        if [[ -e "$dir_case/49-nopasswd.rules" || -L "$dir_case/49-nopasswd.rules" ||
          -e "$dir_case/49-nopasswd.rules.lightxdm.absent" || -L "$dir_case/49-nopasswd.rules.lightxdm.absent" ]]; then
          printf 'owner-dir-ctrl/symlink-dir-absent post-state mismatch\n'
          return 1
        fi
        ;;
    esac
  done

  # Non-root dry-run preserves inaccessible-path handling (unknown-needs-root) for unreadable metadata directories.
  if [[ $EUID -ne 0 ]]; then
    for inacc_kind in bak absent; do
      inacc_case="$root/owner_dir_inacc_${inacc_kind}"
      dm_blk_setup_case "$inacc_case"
      printf '%s\n' "$EUID" >"$inacc_case/owner/owner-uid"
      marker_path="$inacc_case/49-nopasswd.rules.lightxdm.${inacc_kind}"
      mkdir -- "$marker_path"
      chmod 000 -- "$marker_path"
      dry_rc=0
      dry_out="$(
        env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
          HOME="$inacc_case/home" TARGET_HOME="$inacc_case/home" \
          PATH="$sudo_bin:$STUB_BIN:$PATH" \
          MACHINE_OWNER_FILE="$inacc_case/owner/owner-uid" \
          LOGIN_FILE="$inacc_case/login" \
          GNOME_SESSION_TYPE_DEST="$inacc_case/gnome-session-type.conf" \
          PAM_KEYRING_STATE="$inacc_case/pam-keyring" \
          PAM_LOGIN_BASE_STATE="$inacc_case/pam-login-base" \
          OVERRIDE_DIR="$inacc_case/getty.d" \
          POLKIT_RULE="$inacc_case/49-nopasswd.rules" \
          DM_STATE_FILE="$inacc_case/missing-dm" \
          DISPLAY_MANAGER_LINK="$inacc_case/no-dm-link" \
          SYSTEMD_UNIT_DIRS="$inacc_case/etc-units:$inacc_case/usr-units" \
          bash "$REPO_ROOT/uninstall.sh" --dry-run 2>"$inacc_case/dry.err"
      )" || dry_rc=$?
      json_rc=0
      json_out="$(
        env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME -u STUB_HOME_UID \
          HOME="$inacc_case/home" TARGET_HOME="$inacc_case/home" \
          PATH="$sudo_bin:$STUB_BIN:$PATH" \
          MACHINE_OWNER_FILE="$inacc_case/owner/owner-uid" \
          LOGIN_FILE="$inacc_case/login" \
          GNOME_SESSION_TYPE_DEST="$inacc_case/gnome-session-type.conf" \
          PAM_KEYRING_STATE="$inacc_case/pam-keyring" \
          PAM_LOGIN_BASE_STATE="$inacc_case/pam-login-base" \
          OVERRIDE_DIR="$inacc_case/getty.d" \
          POLKIT_RULE="$inacc_case/49-nopasswd.rules" \
          DM_STATE_FILE="$inacc_case/missing-dm" \
          DISPLAY_MANAGER_LINK="$inacc_case/no-dm-link" \
          SYSTEMD_UNIT_DIRS="$inacc_case/etc-units:$inacc_case/usr-units" \
          bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$inacc_case/json.err"
      )" || json_rc=$?
      chmod 700 -- "$marker_path"
      if [[ $dry_rc -ne 0 || -s "$inacc_case/dry.err" ||
        "$dry_out" != *"Polkit rule ($inacc_case/49-nopasswd.rules): unknown (needs root)."* ||
        "$dry_out" == *"Would release machine login ownership"* ]] ||
        [[ $json_rc -ne 0 || -s "$inacc_case/json.err" ]] ||
        ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["needs_root"] is True and d["warnings"] == [], d
assert d["polkit"]["status"] == "unknown-needs-root", d["polkit"]
assert not any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$json_out"; then
        printf 'owner-dir/inaccessible-%s failed: dry_rc=%d json_rc=%d err=[%s] out=[%s] json=[%s]\n' \
          "$inacc_kind" "$dry_rc" "$json_rc" "$(<"$inacc_case/dry.err")" "$dry_out" "$json_out"
        return 1
      fi
    done
  fi

  # 2) Classification happens under the owner lock, so a busy lock fails before Polkit comparison.
  lock_case="$root/owner_lock_order"
  dm_blk_setup_case "$lock_case"
  : >"$STUB_LOG"
  lock_rc=0
  lock_out="$(
    flock -x "$lock_case/owner/lock" \
      env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$lock_case/home" TARGET_HOME="$lock_case/home" \
        PATH="$fail_bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$lock_case/owner/owner-uid" \
        LOGIN_FILE="$lock_case/login" \
        GNOME_SESSION_TYPE_DEST="$lock_case/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$lock_case/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$lock_case/pam-login-base" \
        OVERRIDE_DIR="$lock_case/getty.d" \
        POLKIT_RULE="$lock_case/49-nopasswd.rules" \
        DM_STATE_FILE="$lock_case/missing-dm" \
        DISPLAY_MANAGER_LINK="$lock_case/no-dm-link" \
        SYSTEMD_UNIT_DIRS="$lock_case/etc-units:$lock_case/usr-units" \
        "${dm_blk_runner[@]}" "$dm_blk_script" 2>&1
  )" || lock_rc=$?
  if [[ $lock_rc -eq 0 || "$lock_out" != *"Machine login configuration is busy."* ||
    "$lock_out" == *"Cannot compare"* || -s "$STUB_LOG" ]] || ! dm_blk_unchanged "$lock_case"; then
    printf 'lock-order failed: rc=%d log=[%s] out=[%s]\n' "$lock_rc" "$(<"$STUB_LOG")" "$lock_out"
    return 1
  fi

  # 3) Owner-authorized --keyring-only stays independent of Polkit comparison failures.
  ko_case="$root/owner_keyring_only"
  dm_blk_setup_case "$ko_case"
  printf 'sddm.service\n' >"$ko_case/dm-state"
  : >"$STUB_LOG"
  ko_json_rc=0
  ko_json="$(run_owner_case "$ko_case" "$ko_case/dm-state" "$fail_bin" "$ko_case/json.err" --keyring-only --dry-run --json)" || ko_json_rc=$?
  ko_live_rc=0
  ko_live="$(run_owner_case "$ko_case" "$ko_case/dm-state" "$fail_bin" "$ko_case/live.err" --keyring-only)" || ko_live_rc=$?
  if [[ $ko_json_rc -ne 0 || -s "$ko_case/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["keyring_only"] is True and d["warnings"] == [], d
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["polkit"]["status"] == "kept-keyring-only", d["polkit"]
' "$ko_json" ||
    [[ $ko_live_rc -ne 0 || -s "$STUB_LOG" || -e "$ko_case/pam-keyring" ]] ||
    ! cmp -s -- "$ko_case/login" "$ko_case/login.bak.before" ||
    [[ ! -f "$ko_case/49-nopasswd.rules" || ! -f "$ko_case/getty.d/lightxdm-autologin.conf" ||
      ! -f "$ko_case/owner/owner-uid" || "$(<"$ko_case/dm-state")" != "sddm.service" ]] ||
    ! cmp -s -- "$ko_case/home/.bash_profile" "$ko_case/bash_profile.before"; then
    printf 'keyring-only failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
      "$ko_json_rc" "$ko_live_rc" "$(<"$ko_case/live.err")" "$ko_live" "$ko_json"
    return 1
  fi

  # 4) Unowned root run with only an inconclusive Polkit rule stops before home cleanup (live and both previews).
  uo_case="$root/unowned_root_inconclusive"
  uod_setup_case "$uo_case"
  cp -- "$POLKIT_RULE_SRC" "$uo_case/shared/49-nopasswd.rules"
  uo_home_before="$(sha256sum -- "$uo_case/home/.bash_profile" "$uo_case/home/.zprofile" "$uo_case/home/.local/state/lightxdm/install-choices")"
  uo_rule_before="$(sha256sum -- "$uo_case/shared/49-nopasswd.rules")"
  uo_expect="Cannot compare $uo_case/shared/49-nopasswd.rules against lightXDM Polkit rules to verify whether shared login settings are installed without a valid owner record at $unowned_owner_file. Review $uo_case/shared/49-nopasswd.rules before uninstalling."

  : >"$STUB_LOG"
  dry_rc=0
  dry_out="$(run_unowned_root "$uo_case" "$fail_bin" "$uo_case/dry.err" --dry-run)" || dry_rc=$?
  json_rc=0
  json_out="$(run_unowned_root "$uo_case" "$fail_bin" "$uo_case/json.err" --dry-run --json)" || json_rc=$?
  live_rc=0
  live_out="$(run_unowned_root "$uo_case" "$fail_bin" "$uo_case/live.err")" || live_rc=$?

  if [[ $dry_rc -ne 0 || "$(<"$uo_case/dry.err")" != *"Warning: $uo_expect Uninstall would stop before making changes."* ]] ||
    [[ "$dry_out" == *"Skipping shared rollback"* || "$dry_out" == *"Would remove"* ||
      "$dry_out" == *".bash_profile"* || "$dry_out" == *".zprofile"* || "$dry_out" == *"install-choices"* ]]; then
    printf 'unowned-root prose preview failed: rc=%d err=[%s] out=[%s]\n' "$dry_rc" "$(<"$uo_case/dry.err")" "$dry_out"
    return 1
  fi
  if [[ $json_rc -ne 0 || -s "$uo_case/json.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
expect = sys.argv[2]
assert d["machine_owner_uid"] is None and d["needs_root"] is False, d
assert d["polkit"]["status"] == "needs-review" and d["polkit"]["edited_backup"] is None, d["polkit"]
assert d["pam"]["status"] == "kept" and d["pam"]["keep_backup"] is False, d["pam"]
for key in ("gnome_session_type", "pam_keyring_state", "pam_login_base_state", "autologin", "display_managers"):
    assert d[key]["status"] == "kept", (key, d[key])
assert d["dotfiles"] == [] and d["shell_hooks"] == [] and d["actions"] == [], d
assert d["state_files"]["status"] == "kept" and d["state_files"]["files"] == [], d["state_files"]
assert any(expect in w and "Uninstall would stop before making changes." in w for w in d["warnings"]), d["warnings"]
assert all("Skipping shared rollback" not in n for n in d["notes"]), d["notes"]
' "$json_out" "$uo_expect"; then
    printf 'unowned-root json preview failed: rc=%d err=[%s] out=[%s]\n' "$json_rc" "$(<"$uo_case/json.err")" "$json_out"
    return 1
  fi
  if [[ $live_rc -eq 0 || "$(<"$uo_case/live.err")" != *"Error: $uo_expect"* || -s "$STUB_LOG" ]] ||
    [[ "$live_out" == *"Home uninstall complete."* || "$live_out" == *"Removing"* ]] ||
    [[ "$(sha256sum -- "$uo_case/home/.bash_profile" "$uo_case/home/.zprofile" "$uo_case/home/.local/state/lightxdm/install-choices" 2>/dev/null)" != "$uo_home_before" ]] ||
    [[ "$(sha256sum -- "$uo_case/shared/49-nopasswd.rules" 2>/dev/null)" != "$uo_rule_before" ]]; then
    printf 'unowned-root live failed: rc=%d log=[%s] err=[%s] out=[%s]\n' "$live_rc" "$(<"$STUB_LOG")" "$(<"$uo_case/live.err")" "$live_out"
    return 1
  fi

  # 5) Without root, an inconclusive Polkit check still allows home cleanup.
  if [[ $EUID -ne 0 ]]; then
    nr_case="$root/unowned_nonroot"
    uod_setup_case "$nr_case"
    cp -- "$POLKIT_RULE_SRC" "$nr_case/shared/49-nopasswd.rules"
    uo_rule_before="$(sha256sum -- "$nr_case/shared/49-nopasswd.rules")"
    : >"$fail_bin/probes"
    nr_json_rc=0
    nr_json="$(
      env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$nr_case/home" TARGET_HOME="$nr_case/home" \
        MACHINE_OWNER_FILE="$unowned_owner_file" \
        PATH="$fail_bin:$STUB_BIN:$PATH" \
        LOGIN_FILE="$nr_case/shared/login" \
        GNOME_SESSION_TYPE_DEST="$nr_case/shared/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$nr_case/shared/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$nr_case/shared/pam-login-base" \
        DM_STATE_FILE="$nr_case/shared/dm-state" \
        DISPLAY_MANAGER_LINK="$nr_case/shared/no-link" \
        OVERRIDE_DIR="$nr_case/shared/getty.d" \
        POLKIT_RULE="$nr_case/shared/49-nopasswd.rules" \
        bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$nr_case/json.err"
    )" || nr_json_rc=$?
    nr_live_rc=0
    nr_live="$(
      env -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_CONFIG_HOME -u XDG_STATE_HOME \
        HOME="$nr_case/home" TARGET_HOME="$nr_case/home" \
        MACHINE_OWNER_FILE="$unowned_owner_file" \
        PATH="$fail_bin:$STUB_BIN:$PATH" \
        LOGIN_FILE="$nr_case/shared/login" \
        GNOME_SESSION_TYPE_DEST="$nr_case/shared/gnome-session-type.conf" \
        PAM_KEYRING_STATE="$nr_case/shared/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$nr_case/shared/pam-login-base" \
        DM_STATE_FILE="$nr_case/shared/dm-state" \
        DISPLAY_MANAGER_LINK="$nr_case/shared/no-link" \
        OVERRIDE_DIR="$nr_case/shared/getty.d" \
        POLKIT_RULE="$nr_case/shared/49-nopasswd.rules" \
        bash "$REPO_ROOT/uninstall.sh" 2>"$nr_case/live.err"
    )" || nr_live_rc=$?
    if [[ "$(<"$fail_bin/probes")" != $'probe\nprobe' ]]; then
      echo "non-root Polkit checks in preview and live uninstall: $(wc -l <"$fail_bin/probes")"
      return 1
    fi
    if [[ $nr_json_rc -ne 0 || -s "$nr_case/json.err" || $nr_live_rc -ne 0 ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["warnings"] == [] and d["polkit"]["status"] == "kept", d
dots = {x["dotfile"]: x["action"] for x in d["dotfiles"]}
assert dots[".bash_profile"] == "remove", dots
assert d["state_files"]["status"] == "remove", d["state_files"]
' "$nr_json" ||
      [[ "$nr_live" != *"Home uninstall complete."* || -e "$nr_case/home/.bash_profile" ||
        -e "$nr_case/home/.local/state/lightxdm/install-choices" ]] ||
      [[ "$(sha256sum -- "$nr_case/shared/49-nopasswd.rules" 2>/dev/null)" != "$uo_rule_before" ]]; then
      printf 'unowned-nonroot failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
        "$nr_json_rc" "$nr_live_rc" "$(<"$nr_case/live.err")" "$nr_live" "$nr_json"
      return 1
    fi
  fi

  # 6) Positive controls: confirmed legacy rules, foreign rules, backups, absent markers, symlinks,
  #    and unowned foreign rules retain their preview and live behavior.
  for ctrl_kind in confirmed-legacy foreign backup-edited absent-unmodified absent-edited symlink-backup symlink-unmarked; do
    ctrl_case="$root/ctrl_${ctrl_kind}"
    dm_blk_setup_case "$ctrl_case"
    ctrl_bin="$fail_bin"
    ctrl_want_edited="False"
    case "$ctrl_kind" in
      confirmed-legacy)
        ctrl_bin="$sudo_bin"
        ctrl_want_status="remove"
        ;;
      foreign)
        printf '// foreign administrator polkit rule\n' >"$ctrl_case/49-nopasswd.rules"
        ctrl_want_status="keep"
        ;;
      backup-edited)
        printf '// original administrator polkit rule\n' >"$ctrl_case/49-nopasswd.rules.lightxdm.bak"
        printf '// administrator edit\n' >>"$ctrl_case/49-nopasswd.rules"
        ctrl_want_status="restore-from-backup"
        ctrl_want_edited="True"
        ;;
      absent-unmodified)
        ctrl_bin="$sudo_bin"
        : >"$ctrl_case/49-nopasswd.rules.lightxdm.absent"
        ctrl_want_status="remove"
        ;;
      absent-edited)
        ctrl_bin="$sudo_bin"
        : >"$ctrl_case/49-nopasswd.rules.lightxdm.absent"
        printf '// administrator edit\n' >>"$ctrl_case/49-nopasswd.rules"
        cp -- "$ctrl_case/49-nopasswd.rules" "$ctrl_case/rule.before"
        ctrl_want_status="save-edited-and-remove-absent"
        ctrl_want_edited="True"
        ;;
      symlink-backup)
        rm -f -- "$ctrl_case/49-nopasswd.rules"
        ln -s "$POLKIT_RULE_SRC" "$ctrl_case/49-nopasswd.rules"
        printf '// original symlink backup rule\n' >"$ctrl_case/49-nopasswd.rules.lightxdm.bak"
        ctrl_want_status="restore-from-backup"
        ctrl_want_edited="True"
        ;;
      symlink-unmarked)
        rm -f -- "$ctrl_case/49-nopasswd.rules"
        ln -s "$POLKIT_RULE_SRC" "$ctrl_case/49-nopasswd.rules"
        ctrl_want_status="keep"
        ;;
    esac

    json_rc=0
    json_out="$(run_owner_case "$ctrl_case" "$ctrl_case/missing-dm" "$ctrl_bin" "$ctrl_case/json.err" --dry-run --json)" || json_rc=$?
    if [[ $json_rc -ne 0 || -s "$ctrl_case/json.err" || -e "$ctrl_case/49-nopasswd.rules.lightxdm-edited" ]] ||
      { [[ "$ctrl_kind" == absent-edited ]] && ! cmp -s "$ctrl_case/rule.before" "$ctrl_case/49-nopasswd.rules"; } ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
want_status, want_edited = sys.argv[2], sys.argv[3] == "True"
assert d["warnings"] == [] and d["needs_root"] is False, d
assert d["polkit"]["status"] == want_status, d["polkit"]
assert d["polkit"]["edited_backup"] == (sys.argv[4] if want_edited else None), d["polkit"]
assert any("Would release machine login ownership" in a for a in d["actions"]), d["actions"]
' "$json_out" "$ctrl_want_status" "$ctrl_want_edited" "$ctrl_case/49-nopasswd.rules.lightxdm-edited"; then
      printf 'ctrl/%s preview failed: rc=%d err=[%s] json=[%s]\n' "$ctrl_kind" "$json_rc" "$(<"$ctrl_case/json.err")" "$json_out"
      return 1
    fi
    live_rc=0
    live_out="$(run_owner_case "$ctrl_case" "$ctrl_case/missing-dm" "$ctrl_bin" "$ctrl_case/live.err")" || live_rc=$?
    if [[ $live_rc -ne 0 || -e "$ctrl_case/owner/owner-uid" ]] ||
      ! cmp -s -- "$ctrl_case/login" "$ctrl_case/login.bak.before"; then
      printf 'ctrl/%s failed: json_rc=%d live_rc=%d err=[%s] out=[%s] json=[%s]\n' \
        "$ctrl_kind" "$json_rc" "$live_rc" "$(<"$ctrl_case/live.err")" "$live_out" "$json_out"
      return 1
    fi
    case "$ctrl_kind" in
      confirmed-legacy)
        [[ ! -e "$ctrl_case/49-nopasswd.rules" && ! -L "$ctrl_case/49-nopasswd.rules" ]] || { printf 'ctrl/confirmed-legacy rule survived\n'; return 1; }
        ;;
      foreign)
        [[ -f "$ctrl_case/49-nopasswd.rules" && "$(<"$ctrl_case/49-nopasswd.rules")" == "// foreign administrator polkit rule" ]] || { printf 'ctrl/foreign rule changed\n'; return 1; }
        ;;
      backup-edited)
        [[ -f "$ctrl_case/49-nopasswd.rules" && "$(<"$ctrl_case/49-nopasswd.rules")" == "// original administrator polkit rule" &&
          ! -e "$ctrl_case/49-nopasswd.rules.lightxdm.bak" && -f "$ctrl_case/49-nopasswd.rules.lightxdm-edited" ]] || { printf 'ctrl/backup-edited post-state mismatch\n'; return 1; }
        ;;
      absent-unmodified)
        [[ ! -e "$ctrl_case/49-nopasswd.rules" && ! -e "$ctrl_case/49-nopasswd.rules.lightxdm.absent" ]] || { printf 'ctrl/absent-unmodified post-state mismatch\n'; return 1; }
        ;;
      absent-edited)
        if [[ -e "$ctrl_case/49-nopasswd.rules" || -e "$ctrl_case/49-nopasswd.rules.lightxdm.absent" ]] ||
          ! cmp -s "$ctrl_case/rule.before" "$ctrl_case/49-nopasswd.rules.lightxdm-edited"; then
          printf 'ctrl/absent-edited post-state mismatch\n'
          return 1
        fi
        ;;
      symlink-backup)
        [[ -f "$ctrl_case/49-nopasswd.rules" && ! -L "$ctrl_case/49-nopasswd.rules" &&
          "$(<"$ctrl_case/49-nopasswd.rules")" == "// original symlink backup rule" &&
          ! -e "$ctrl_case/49-nopasswd.rules.lightxdm.bak" && -L "$ctrl_case/49-nopasswd.rules.lightxdm-edited" &&
          "$(readlink -- "$ctrl_case/49-nopasswd.rules.lightxdm-edited")" == "$POLKIT_RULE_SRC" ]] || { printf 'ctrl/symlink-backup post-state mismatch\n'; return 1; }
        ;;
      symlink-unmarked)
        [[ -L "$ctrl_case/49-nopasswd.rules" && "$(readlink -- "$ctrl_case/49-nopasswd.rules")" == "$POLKIT_RULE_SRC" ]] || { printf 'ctrl/symlink-unmarked changed\n'; return 1; }
        ;;
    esac
  done

  # Unowned root control with foreign rule (failing stub targets only legacy rule): home cleanup still completes.
  uo_foreign="$root/ctrl_unowned_foreign"
  uod_setup_case "$uo_foreign"
  printf '// foreign admin polkit rule\n' >"$uo_foreign/shared/49-nopasswd.rules"
  live_rc=0
  live_out="$(run_unowned_root "$uo_foreign" "$fail_bin" "$uo_foreign/live.err")" || live_rc=$?
  if [[ $live_rc -ne 0 || "$live_out" != *"Home uninstall complete."* ||
    -e "$uo_foreign/home/.bash_profile" || -e "$uo_foreign/home/.local/state/lightxdm/install-choices" ||
    "$(<"$uo_foreign/shared/49-nopasswd.rules")" != "// foreign admin polkit rule" ]]; then
    printf 'ctrl/unowned-foreign failed: rc=%d err=[%s] out=[%s]\n' "$live_rc" "$(<"$uo_foreign/live.err")" "$live_out"
    return 1
  fi
)
if polkit_cmp_out="$(polkit_comparison_failure_case 2>&1)"; then
  pass "uninstall stops on legacy Polkit comparison failures and metadata directories across owner rollback, previews and unowned root probes while keeping normal rules, symlinks and --keyring-only"
else
  fail "uninstall Polkit comparison/metadata failure handling: $polkit_cmp_out"
fi
rm -rf -- "$TMP_DIR/polkit_cmp_failure"

# Multiline absolute-path resolver and home-cleanup contract across install.sh and lib/uninstall-home.sh.
multiline_path_resolver_case() (
  local root="$TMP_DIR/multiline_path_resolvers"
  local home="$root/home"
  local out="" err="" bad="" rc=0
  rm -rf -- "$root"
  mkdir -p "$home"

  # 1. _normalize_abs_dir_path: ordinary paths and trailing slashes succeed; relative, '..' and newlines fail quietly.
  [[ "$(_normalize_abs_dir_path "/a/b" 2>"$root/err")" == "/a/b" && ! -s "$root/err" ]] || { echo "norm basic failed"; return 1; }
  [[ "$(_normalize_abs_dir_path "/a/b/" 2>"$root/err")" == "/a/b" && ! -s "$root/err" ]] || { echo "norm trailing slash failed"; return 1; }
  [[ "$(_normalize_abs_dir_path "/a/./b//c/" 2>"$root/err")" == "/a/b/c" && ! -s "$root/err" ]] || { echo "norm dot/double-slash failed"; return 1; }
  [[ "$(_normalize_abs_dir_path "/" 2>"$root/err")" == "/" && ! -s "$root/err" ]] || { echo "norm root failed"; return 1; }
  [[ "$(_normalize_abs_dir_path "///" 2>"$root/err")" == "/" && ! -s "$root/err" ]] || { echo "norm multi-slash root failed"; return 1; }
  for bad in "" "rel/path" "/a/../b" "/.." "$home/.cfg"$'\n'"extra" "$home/.cfg"$'\n' "/"$'\n'"extra" "$home/.cfg/"$'\n'"extra"; do
    rc=0
    out="$(_normalize_abs_dir_path "$bad" 2>"$root/err")" || rc=$?
    if [[ $rc -eq 0 || -n "$out" || -s "$root/err" ]]; then
      echo "norm bad failed: rc=$rc out=[$out] err=[$(<"$root/err")]"
      return 1
    fi
  done

  # 2. _resolve_env_shell_hook_relpath: strict diagnostics stay accurate, quiet lookups stay quiet,
  # and ordinary overrides, trailing slashes, relative fallback and containment refusals are unchanged.
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$home/.cfg/zsh/" "ZDOTDIR" ".zprofile" ".zprofile" 1 2>"$root/err")" || { echo "resolve slash failed"; return 1; }
  [[ "$out" == ".cfg/zsh/.zprofile" && ! -s "$root/err" ]] || { echo "resolve slash out=[$out] err=[$(<"$root/err")]"; return 1; }
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "relative/xdg" "XDG_CONFIG_HOME" ".config/fish/config.fish" "fish/config.fish" 1 2>"$root/err")" || { echo "resolve rel failed"; return 1; }
  [[ "$out" == ".config/fish/config.fish" && ! -s "$root/err" ]] || { echo "resolve rel out=[$out] err=[$(<"$root/err")]"; return 1; }

  rc=0
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$home/.cfg/zsh"$'\n'"extra" "ZDOTDIR" ".zprofile" ".zprofile" 1 2>"$root/err")" || rc=$?
  err="$(<"$root/err")"
  if [[ $rc -eq 0 || -n "$out" || "$err" != *"Refusing unsafe ZDOTDIR path: newlines are not allowed."* || "$err" == *"'..' segments"* ]]; then
    echo "resolve strict newline failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi
  rc=0
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$home/.cfg/zsh"$'\n'"extra" "ZDOTDIR" ".zprofile" ".zprofile" 0 2>"$root/err")" || rc=$?
  if [[ $rc -eq 0 || -n "$out" || -s "$root/err" ]]; then
    echo "resolve quiet newline failed: rc=$rc out=[$out] err=[$(<"$root/err")]"
    return 1
  fi
  rc=0
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$home/.cfg/../escape" "XDG_CONFIG_HOME" ".config/fish/config.fish" "fish/config.fish" 1 2>"$root/err")" || rc=$?
  err="$(<"$root/err")"
  if [[ $rc -eq 0 || -n "$out" || "$err" != *"Refusing unsafe XDG_CONFIG_HOME path ($home/.cfg/../escape): '..' segments are not allowed."* ]]; then
    echo "resolve strict dotdot failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi
  rc=0
  out="$(HOME="$home" _resolve_env_shell_hook_relpath "$root/outside" "GNUPGHOME" ".gnupg/gpg-agent.conf" "gpg-agent.conf" 1 2>"$root/err")" || rc=$?
  err="$(<"$root/err")"
  if [[ $rc -eq 0 || -n "$out" || "$err" != *"Refusing GNUPGHOME outside HOME ($home): $root/outside"* ]]; then
    echo "resolve strict outside failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi
  rc=0
  out="$(HOME="$home"$'\n'"extra" _resolve_env_shell_hook_relpath "$home/.cfg" "ZDOTDIR" ".zprofile" ".zprofile" 1 2>"$root/err")" || rc=$?
  err="$(<"$root/err")"
  if [[ $rc -eq 0 || -n "$out" || "$err" != *"Refusing unsafe HOME path"* ]]; then
    echo "resolve strict multiline HOME failed: rc=$rc out=[$out] err=[$err]"
    return 1
  fi
  rc=0
  out="$(HOME="$home"$'\n'"extra" _resolve_env_shell_hook_relpath "$home/.cfg" "ZDOTDIR" ".zprofile" ".zprofile" 0 2>"$root/err")" || rc=$?
  if [[ $rc -eq 0 || -n "$out" || -s "$root/err" ]]; then
    echo "resolve quiet multiline HOME failed: rc=$rc out=[$out] err=[$(<"$root/err")]"
    return 1
  fi

  # 3. resolve_home_subpath and cleanup_home_dotfiles in lib/uninstall-home.sh:
  # reject newlines quietly before splitting while keeping trailing slashes, containment, and recorded/default cleanup.
  # shellcheck disable=SC2016 # inner shell expands variables
  bash -e -c '
    source "$1/uninstall.sh"
    home="$2"
    root="$3"
    nl="$4"
    [[ "$(resolve_home_subpath "$home" "$home/.cfg/zsh/" 2>"$root/uerr")" == ".cfg/zsh" && ! -s "$root/uerr" ]]
    [[ "$(resolve_home_subpath "$home" "$home" 2>"$root/uerr")" == "" && ! -s "$root/uerr" ]]
    [[ "$(resolve_home_subpath "/" "/var/state/" 2>"$root/uerr")" == "var/state" && ! -s "$root/uerr" ]]
    for bad in "" "rel/path" "$home/.cfg/../escape" "$root/outside" "${home}2/.cfg" \
      "$home/.cfg/zsh${nl}extra" "$home/.cfg/zsh${nl}" "$home${nl}extra" "/${nl}extra"; do
      rc=0
      out="$(resolve_home_subpath "$home" "$bad" 2>"$root/uerr")" || rc=$?
      [[ $rc -ne 0 && -z "$out" && ! -s "$root/uerr" ]]
    done
    rc=0
    out="$(resolve_home_subpath "/" "$home/.state${nl}extra" 2>"$root/uerr")" || rc=$?
    [[ $rc -ne 0 && -z "$out" && ! -s "$root/uerr" ]]
  ' _ "$REPO_ROOT" "$home" "$root" $'\n' || { echo "resolve_home_subpath checks failed"; return 1; }

  # 4. Direct cleanup_home_dotfiles with multiline ZDOTDIR, XDG_CONFIG_HOME and XDG_STATE_HOME ignores
  # every truncated prefix while removing default and independently recorded hooks, dotfiles and default state.
  mkdir -p "$home/.z-ml" "$home/.x-ml/fish" "$home/.x-ml/autostart" "$home/.st-ml/lightxdm" \
    "$home/.z-rec" "$home/.config/fish" "$home/.config/autostart" "$home/.local/state/lightxdm"
  printf '# distinct prefix zsh\n# >>> lightXDM TTY1 auto-start >>>\necho keep\n# <<< lightXDM TTY1 auto-start <<<\n' >"$home/.z-ml/.zprofile"
  printf '# distinct prefix fish\n# >>> lightXDM TTY1 auto-start >>>\necho keep\n# <<< lightXDM TTY1 auto-start <<<\n' >"$home/.x-ml/fish/config.fish"
  cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.x-ml/autostart/lightxdm-gpg-agent-tty.desktop"
  printf 'de=i3\n' >"$home/.st-ml/lightxdm/install-choices"
  printf '# >>> lightXDM TTY1 auto-start >>>\necho drop-rec\n# <<< lightXDM TTY1 auto-start <<<\n' >"$home/.z-rec/.zprofile"
  printf '# >>> lightXDM TTY1 auto-start >>>\necho drop-def\n# <<< lightXDM TTY1 auto-start <<<\n' >"$home/.config/fish/config.fish"
  cp -- "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  printf '.z-rec/.zprofile\n' >"$home/.local/state/lightxdm/installed-shell-hooks"
  printf 'de=i3\n' >"$home/.local/state/lightxdm/install-choices"
  local z_sha f_sha a_sha s_sha
  z_sha="$(sha256sum <"$home/.z-ml/.zprofile")"
  f_sha="$(sha256sum <"$home/.x-ml/fish/config.fish")"
  a_sha="$(sha256sum <"$home/.x-ml/autostart/lightxdm-gpg-agent-tty.desktop")"
  s_sha="$(sha256sum <"$home/.st-ml/lightxdm/install-choices")"

  # shellcheck disable=SC2016 # inner shell expands variables
  env \
    TARGET_HOME="$home" \
    ZDOTDIR="$home/.z-ml"$'\n'"extra" \
    XDG_CONFIG_HOME="$home/.x-ml"$'\n'"extra" \
    XDG_STATE_HOME="$home/.st-ml"$'\n'"extra" \
    bash -c 'source "$1/uninstall.sh" && cleanup_home_dotfiles 0 --with-state' _ "$REPO_ROOT" >"$root/cleanup.out" 2>"$root/cleanup.err" || {
    echo "cleanup_home_dotfiles failed: out=[$(<"$root/cleanup.out")] err=[$(<"$root/cleanup.err")]"
    return 1
  }
  if [[ -e "$home/.z-rec/.zprofile" || -e "$home/.config/fish/config.fish" ||
    -e "$home/.config/autostart/lightxdm-gpg-agent-tty.desktop" || -e "$home/.local/state/lightxdm" ||
    "$(sha256sum <"$home/.z-ml/.zprofile")" != "$z_sha" ||
    "$(sha256sum <"$home/.x-ml/fish/config.fish")" != "$f_sha" ||
    "$(sha256sum <"$home/.x-ml/autostart/lightxdm-gpg-agent-tty.desktop")" != "$a_sha" ||
    "$(sha256sum <"$home/.st-ml/lightxdm/install-choices")" != "$s_sha" ]]; then
    echo "cleanup_home_dotfiles post-state mismatch: out=[$(<"$root/cleanup.out")] err=[$(<"$root/cleanup.err")]"
    return 1
  fi
)
if ml_res_out="$(multiline_path_resolver_case 2>&1)"; then
  pass "absolute-path resolvers and home cleanup reject embedded newlines quietly while keeping strict diagnostics, ordinary overrides and recorded/default cleanup"
else
  fail "multiline path resolver and cleanup checks: $ml_res_out"
fi
rm -rf -- "$TMP_DIR/multiline_path_resolvers"

# A hook recorded in the default state folder before XDG_STATE_HOME was set: ~/.lightxdm-state-home names another
# folder and ZDOTDIR does not reach the uninstaller, so only the default record leads to the hook.
default_hook_record_case() (
  local home="$TMP_DIR/default_hook_record/home" record hook dry out rc
  record="$home/.local/state/lightxdm/installed-shell-hooks"
  hook="$home/.cfg/zsh/.zprofile"
  unset ZDOTDIR XDG_CONFIG_HOME XDG_STATE_HOME
  mkdir -p "${record%/*}" "${hook%/*}" "$home/.state/lightxdm" || return 1
  printf '%s\n' "$home/.state" >"$home/.lightxdm-state-home"
  printf 'de=i3\n' >"$home/.state/lightxdm/install-choices"
  printf '.cfg/zsh/.zprofile\n' >"$record"
  printf '# mine\n%s\necho start\n%s\n' '# >>> lightXDM TTY1 auto-start >>>' '# <<< lightXDM TTY1 auto-start <<<' >"$hook"
  hook_cleanup() {
    # shellcheck disable=SC2016 # inner shell expands variables
    env TARGET_HOME="$home" bash -c 'source "$1/uninstall.sh" || exit 3
      rc=0
      cleanup_home_dotfiles "$2" --with-state || rc=$?
      printf "%s\n" "${DRY_ACTIONS[@]}" "${DRY_WARNINGS[@]}"
      exit "$rc"' _ "$REPO_ROOT" "$1" 2>&1
  }

  dry="$(hook_cleanup 1)" || { echo "dry run failed: $dry"; return 1; }
  if [[ "$dry" != *"Would remove managed lightXDM TTY1 auto-start hook from $hook"* ]] || ! grep -Fq 'echo start' "$hook"; then
    echo "dry run does not name the hook, or changed it: $dry"
    return 1
  fi
  if [[ $EUID -ne 0 ]]; then
    chmod 000 "$record"
    rc=0
    dry="$(hook_cleanup 1)" || rc=$?
    chmod 644 "$record"
    if [[ $rc -eq 0 || "$dry" != *"Warning: Cannot read $record; skipping custom shell hook lookup."* ]]; then
      echo "unreadable default record: rc=$rc out=[$dry]"
      return 1
    fi
  fi
  out="$(hook_cleanup 0)" || { echo "live run failed: $out"; return 1; }
  if [[ "$(<"$hook")" != "# mine" || "$out" != *"Removed managed lightXDM TTY1 auto-start hook from $hook."* ||
    -e "$home/.state/lightxdm" || -e "$home/.lightxdm-state-home" ]]; then
    echo "live run left the hook or the selected state: out=[$out] hook=[$(<"$hook")]"
    return 1
  fi
)
if output="$(default_hook_record_case 2>&1)"; then
  pass "uninstall finds a shell hook that only the default state folder records when another one is selected"
else
  fail "uninstall with a shell hook recorded in the default state folder: $output"
fi
rm -rf -- "$TMP_DIR/default_hook_record"

# Phase 6.2 seams. seam_paths ROOT points every path variable of tests/fixtures.sh into ROOT (in seam_env);
# seam_root ROOT seeds the shared parts: home, etc/pam.d/login stock, an owner-uid record as reset_pam_tp_fixture
# writes it, an sddm.service unit behind display-manager.service, a getty drop-in directory and a Polkit path.
seam_paths() {
  local r="$1"
  seam_env=(HOME="$r/home" XDG_STATE_HOME="$r/home/.local/state" LOGIN_FILE="$r/etc/pam.d/login"
    MACHINE_OWNER_FILE="$r/etc/lightxdm/owner-uid" DM_STATE_FILE="$r/etc/lightxdm/disabled-display-managers"
    PAM_KEYRING_STATE="$r/etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$r/etc/lightxdm/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$r/etc/lightxdm/gnome-session-type.conf" SYSTEMD_UNIT_DIRS="$r/etc/systemd/system"
    DISPLAY_MANAGER_LINK="$r/etc/systemd/system/display-manager.service" SYSTEMD_RUN_DIR="$r/run"
    AUTOLOGIN_DROPIN_DIR="$r/etc/getty.d" OVERRIDE_DIR="$r/etc/getty.d" STUB_LOG="$r/stub.log"
    POLKIT_RULE="$r/etc/polkit-1/rules.d/49-nopasswd.rules")
}
seam_root() {
  local r="$1"
  rm -rf -- "$r" "$r.copy"
  mkdir -p "$r/home/.local/state" "$r/bin" "$r/run" "$r/etc/pam.d" "$r/etc/lightxdm" "$r/etc/systemd/system" \
    "$r/etc/getty.d" "$r/etc/polkit-1/rules.d" || return 1
  chmod 755 "$r/etc/lightxdm"
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$r/etc/lightxdm/owner-uid"
  chmod 644 "$r/etc/lightxdm/owner-uid"
  write_stock_login "$r/stock"
  cp -- "$r/stock" "$r/etc/pam.d/login"
  printf '[Unit]\nDescription=SDDM\n[Install]\nAlias=display-manager.service\n' >"$r/etc/systemd/system/sddm.service"
  ln -s sddm.service "$r/etc/systemd/system/display-manager.service"
  : >"$r/stub.log"
}
seam_keyring_once() {
  [[ "$(grep -Fxc -- "$PAM_GNOME_KEYRING_AUTH" "$1")" == 1 && "$(grep -Fxc -- "$PAM_GNOME_KEYRING_SESSION" "$1")" == 1 ]]
}

# (a) apply_install stopped at a later shared-login seam keeps install-pending and its finished steps' rollback
# records; a rerun completes, and uninstall.sh on a copy of the stopped state rolls everything back.
apply_install_seam_case() (
  local seam="$1" root="$TMP_DIR/apply-seam-$1" extra="" done_steps="copy_dotfiles configure_pam" out rc seam_env=()
  local etc="$root/etc" pending="$root/home/.local/state/lightxdm/install-pending" record
  record="$etc/lightxdm/disabled-display-managers"
  seam_root "$root" || return 1
  # Like the dm_stub_dir stub: sddm.service is enabled whenever asked.
  cat >"$root/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"$STUB_LOG"
case "$1" in
  list-unit-files) echo "sddm.service enabled" ;;
  is-enabled)
    case "${3:-$2}" in
      sddm.service | getty@tty1.service) echo enabled ;;
      *) echo disabled; exit 1 ;;
    esac
    ;;
  is-active) exit 3 ;;
esac
exit 0
EOF
  chmod +x "$root/bin/systemctl"
  # --autologin requires --no-keyring, so that seam runs no configure_pam and leaves the login file alone. Its account
  # check resolves testuser to the owner UID.
  if [[ "$seam" == enable_autologin ]]; then
    extra="--autologin --no-keyring" done_steps=copy_dotfiles
    cat >"$root/bin/getent" <<EOF
#!/usr/bin/env bash
[[ "\$*" != "passwd testuser" ]] || { echo "testuser:x:$((EUID == 0 ? 1000 : EUID)):1001::\$HOME:/bin/bash"; exit 0; }
exec "$STUB_BIN/getent" "\$@"
EOF
    chmod +x "$root/bin/getent"
  fi
  [[ "$seam" == configure_gnome_session_type ]] || done_steps+=" configure_gnome_session_type disable_display_managers"
  seam_install() {
    seam_paths "$root"
    env -u SHELLOPTS -u SUDO_USER "${seam_env[@]}" USER=testuser PATH="$sudo_pw_dir:$root/bin:$STUB_BIN:$PATH" bash -c '
      source "$1/install.sh"; check_root() { :; }; check_tty1_getty() { :; }; copy_dotfiles() { :; }; eval "$2"
      main --de i3 --no-packages $3' _ "$REPO_ROOT" "$1" "$extra" 2>&1
  }
  seam_records() {
    if [[ "$seam" == enable_autologin ]]; then
      cmp -s -- "$root/stock" "$etc/pam.d/login" && [[ ! -e "$etc/pam.d/login.lightxdm.bak" ]]
    else
      cmp -s -- "$root/stock" "$etc/pam.d/login.lightxdm.bak" && seam_keyring_once "$etc/pam.d/login"
    fi && { [[ "$1" == configure_gnome_session_type ]] || [[ "$(<"$record")" == sddm.service ]]; }
  }
  local fault="$seam() { return 1; }"
  # The pre-flight check (check_install_login_paths) calls configure_gnome_session_type with --check first.
  [[ "$seam" != configure_gnome_session_type ]] || fault="$seam() { [[ \"\${5:-}\" == --check ]]; }"
  rc=0
  out="$(seam_install "$fault")" || rc=$?
  if [[ $rc -eq 0 ]] || ! grep -Fxq "=> Install stopped during $seam; already done: $done_steps" <<<"$out" ||
    ! grep -Fxq de=i3 "$pending" 2>/dev/null || ! seam_records "$seam" ||
    { [[ "$seam" != configure_gnome_session_type ]] && [[ "$(grep -Fxc 'systemctl disable sddm.service' "$root/stub.log")" != 1 ]]; }; then
    echo "stopped run: rc=$rc out=$out"
    return 1
  fi
  cp -a -- "$root" "$root.copy" || return 1
  fault=""
  [[ "$seam" != enable_autologin ]] || fault="enable_autologin() { :; }"
  rc=0
  out="$(seam_install "$fault")" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"lightXDM install complete!"* || -e "$pending" ]] || ! seam_records rerun; then
    echo "rerun: rc=$rc out=$out"
    return 1
  fi
  etc="$root.copy/etc" pending="$root.copy${pending#"$root"}" record="$root.copy${record#"$root"}" root="$root.copy"
  seam_paths "$root"
  rc=0
  out="$(env "${seam_env[@]}" TARGET_HOME="$root/home" "${uninstall_runner[@]}" 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"Uninstall complete"* || -e "$etc/pam.d/login.lightxdm.bak" || -e "$etc/lightxdm/pam-keyring" ||
    -e "$etc/lightxdm/owner-uid" || -e "$pending" || -e "$record" ]] || ! cmp -s -- "$root/stock" "$etc/pam.d/login" ||
    { [[ "$seam" != configure_gnome_session_type ]] && ! grep -Fxq 'systemctl enable sddm.service' "$root/stub.log"; }; then
    echo "uninstall of the stopped copy: rc=$rc out=$out"
    return 1
  fi
)
for seam in configure_gnome_session_type enable_autologin save_install_choices; do
  if [[ $can_unshare -eq 0 ]]; then
    skip "apply_install stopped at $seam keeps install-pending and its finished steps' rollback records (unshare -r unavailable)"
  elif out="$(apply_install_seam_case "$seam" 2>&1)"; then
    pass "apply_install stopped at $seam keeps install-pending and its finished steps' rollback records, and both a rerun and uninstall.sh converge"
  else
    fail "apply_install stopped at $seam ($out)"
  fi
  rm -rf -- "$TMP_DIR/apply-seam-$seam" "$TMP_DIR/apply-seam-$seam.copy"
done

# A run stopped by a signal names the step it was in, although bash hands the EXIT trap the status 0 then, and a failed
# --update does not send the user to a plain install. A finished install prints neither line.
apply_install_stop_case() (
  local root="$TMP_DIR/apply-stop-$1" out rc=0 want_rc=143 want_stopped="configure_pam; already done: copy_dotfiles" seam_env=()
  # The pre-flight check calls configure_pam with 1 first.
  # shellcheck disable=SC2016 # inner shell expands variables
  local args="--de i3 --no-packages" fault='configure_pam() { [[ "$2" != 0 ]] || kill -TERM "$$"; }'
  seam_root "$root" || return 1
  rm -- "$root/etc/systemd/system/display-manager.service"
  stop_run() {
    seam_paths "$root"
    env -u SHELLOPTS -u SUDO_USER "${seam_env[@]}" USER=testuser PATH="$sudo_pw_dir:$STUB_BIN:$PATH" bash -c '
      source "$1/install.sh"; check_root() { :; }; check_tty1_getty() { :; }; copy_dotfiles() { :; }
      disable_display_managers() { :; }; eval "$2"
      main $3' _ "$REPO_ROOT" "$1" "$2" 2>&1
  }
  if [[ "$1" == update ]]; then
    out="$(stop_run "" "$args")" || rc=$?
    if [[ $rc -ne 0 || "$out" != *"lightXDM install complete!"* || "$out" == *"Install stopped during"* || "$out" == *"$recovery_hint"* ]]; then
      echo "finished install: rc=$rc out=$out"
      return 1
    fi
    args=--update fault="disable_display_managers() { return 1; }" want_rc=1
    want_stopped="disable_display_managers; already done: copy_dotfiles refresh_shell_hooks configure_pam configure_gnome_session_type"
  fi
  rc=0
  out="$(stop_run "$fault" "$args")" || rc=$?
  if [[ $rc -ne $want_rc || "$out" == *"install.sh is safe"* || "$out" == *"lightXDM install complete!"* ]] ||
    ! grep -Fxq "=> Install stopped during $want_stopped" <<<"$out" || ! grep -Fxq "=> $recovery_hint" <<<"$out"; then
    echo "stopped run: rc=$rc (want $want_rc) out=$out"
    return 1
  fi
)
for seam in signal update; do
  if out="$(apply_install_stop_case "$seam" 2>&1)"; then
    pass "apply_install stopped by a failing step or a signal names the step and a way on that fits the run ($seam)"
  else
    fail "apply_install stopped ($seam): $out"
  fi
  rm -rf -- "$TMP_DIR/apply-stop-$seam"
done

# (b) uninstall.sh stopped by a failed autologin reload, Polkit restore or home cleanup keeps owner-uid and the records
# it still needs, and a second run completes.
uninstall_seam_case() (
  local seam="$1" root="$TMP_DIR/uninstall-seam-$1" fault="" out rc seam_env=() runner=(unshare -r)
  local etc="$root/etc" record="$root/etc/lightxdm/disabled-display-managers"
  local rule="$root/etc/polkit-1/rules.d/49-nopasswd.rules" dropin="$root/etc/getty.d/lightxdm-autologin.conf"
  [[ $EUID -ne 0 ]] || runner=()
  seam_root "$root" || return 1
  cp -- "$root/stock" "$etc/pam.d/login.lightxdm.bak"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$etc/pam.d/login"
  printf 'gnome\n' >"$etc/lightxdm/pam-keyring"
  printf 'sddm.service\n' >"$record"
  cat >"$dropin" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM
EOF
  cp -- "$POLKIT_RULE_SRC" "$rule"
  printf '// administrator rule\n' >"$rule.lightxdm.bak"
  mkdir -p "$root/home/.local/state/lightxdm"
  cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$root/home/.xinitrc"
  printf '%s  .xinitrc\n' "$(sha256sum <"$root/home/.xinitrc" | cut -d' ' -f1)" >"$root/home/.local/state/lightxdm/installed-dotfiles"
  case "$seam" in
    autologin-reload)
      # One-shot: fails the first daemon-reload only.
      cat >"$root/bin/systemctl" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == daemon-reload && ! -e "$root/reload-failed" ]]; then touch "$root/reload-failed"; exit 1; fi
exec "$STUB_BIN/systemctl" "\$@"
EOF
      chmod +x "$root/bin/systemctl"
      ;;
    polkit) fault="mv() { [[ \"\${!#}\" != \"\$POLKIT_RULE\" ]] || return 1; command mv \"\$@\"; }" ;;
    polkit-edit)
      printf '// administrator edit\n' >>"$rule"
      cp -- "$rule" "$root/edited"
      fault="mv() { [[ \"\${!#}\" != \"\$POLKIT_RULE.lightxdm-edited\" ]] || return 23; command mv \"\$@\"; }"
      ;;
    home) fault='uninstall_home() { return 1; }' ;;
  esac
  seam_paths "$root"
  seam_uninstall() {
    env "${seam_env[@]}" TARGET_HOME="$root/home" PATH="$root/bin:$PATH" "${runner[@]}" bash -c '
      source "$1/uninstall.sh"; eval "$2"; main' _ "$REPO_ROOT" "$1" 2>&1
  }
  rc=0
  out="$(seam_uninstall "$fault")" || rc=$?
  if [[ $rc -eq 0 || ! -e "$etc/lightxdm/owner-uid" ]] || ! cmp -s -- "$root/stock" "$etc/pam.d/login"; then
    echo "stopped run: rc=$rc out=$out"
    return 1
  fi
  if [[ "$seam" == home ]]; then
    if [[ "$out" != *"Home cleanup did not finish"* || -e "$record" ]] || ! grep -Fxq 'systemctl enable sddm.service' "$root/stub.log"; then
      echo "stopped home cleanup: out=$out"
      return 1
    fi
  elif [[ "$(<"$record")" != sddm.service ]] || grep -q '^systemctl enable' "$root/stub.log"; then
    echo "stopped $seam: record=$(<"$record") out=$out"
    return 1
  fi
  if [[ "$seam" == polkit-edit ]] && {
    [[ $rc -ne 23 || -e "$rule.lightxdm-edited" || ! -f "$root/home/.local/state/lightxdm/installed-dotfiles" ]] ||
      ! cmp -s "$root/edited" "$rule" || ! cmp -s "$rule.lightxdm.bak" - <<<"// administrator rule" ||
      ! cmp -s "$REPO_ROOT/dotfiles/.xinitrc-i3" "$root/home/.xinitrc"
  }; then
    echo "failed to keep the edited rule and home for retry: rc=$rc out=$out"
    return 1
  fi
  rc=0
  out="$(seam_uninstall "")" || rc=$?
  if [[ "$seam" == polkit-edit ]] && ! cmp -s "$root/edited" "$rule.lightxdm-edited"; then
    echo "retry did not save the edited rule: rc=$rc out=$out"
    return 1
  fi
  if [[ $rc -ne 0 || "$out" != *"Uninstall complete"* || -e "$etc/lightxdm/owner-uid" || -e "$record" || -e "$dropin" ||
    -e "$root/home/.xinitrc" || -e "$root/home/.local/state/lightxdm/installed-dotfiles" ||
    "$(<"$rule")" != "// administrator rule" || -e "$rule.lightxdm.bak" ]] || ! cmp -s -- "$root/stock" "$etc/pam.d/login"; then
    echo "second run: rc=$rc out=$out"
    return 1
  fi
)
for seam in "autologin-reload|autologin reload" "polkit|Polkit restore" "polkit-edit|Polkit edit save" "home|home cleanup"; do
  if [[ $can_unshare -eq 0 && $EUID -ne 0 ]]; then
    skip "uninstall.sh stopped by a failed ${seam#*|} keeps owner-uid and the records it still needs (unshare -r unavailable)"
  elif out="$(uninstall_seam_case "${seam%|*}" 2>&1)"; then
    pass "uninstall.sh stopped by a failed ${seam#*|} keeps owner-uid and the records it still needs, and a second run completes"
  else
    fail "uninstall.sh stopped by a failed ${seam#*|} ($out)"
  fi
  rm -rf -- "$TMP_DIR/uninstall-seam-${seam%|*}"
done
