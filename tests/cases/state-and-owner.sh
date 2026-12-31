#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# State-file, symlink, umask and atomic-write hardening, --set-owner, and owner and update summary cases (sourced right after update-and-pam-only.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes the saved install choices (unshare -r unavailable)"
else
  choices_home="$TMP_DIR/choices_home"
  mkdir -p "$choices_home/.local/state/lightxdm"
  printf 'de=i3\nno_packages=0\n' >"$choices_home/.local/state/lightxdm/install-choices"
  printf '%s  .xinitrc\n' 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef \
    >"$choices_home/.local/state/lightxdm/installed-dotfiles"
  printf '%s\n' '# a user edit' >"$choices_home/.xinitrc"
  cp -- "$REPO_ROOT/dotfiles/.xinitrc-i3" "$choices_home/.xinitrc.lightxdm-new"
  set +e
  output="$(env TARGET_HOME="$choices_home" LOGIN_FILE="$TMP_DIR/choices_login" DM_STATE_FILE="$TMP_DIR/choices_dm" \
    GNOME_SESSION_TYPE_DEST="$TMP_DIR/choices_gnome-session-type.conf" OVERRIDE_DIR="$TMP_DIR/choices_getty.d" \
    POLKIT_RULE="$TMP_DIR/choices_49-nopasswd.rules" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$choices_home/.local/state/lightxdm" && ! -e "$choices_home/.xinitrc.lightxdm-new" &&
    "$(cat "$choices_home/.xinitrc" 2>/dev/null)" == '# a user edit' ]]; then
    pass "uninstall.sh removes the saved install choices, the dotfile record, *.lightxdm-new and the emptied state directory"
  else
    fail "uninstall.sh saved install choices (status=$status, output=$output)"
  fi
  # Both uninstall modes drop the keyring record together with the keyring lines; the merged-version
  # record goes only with a full uninstall, since --keyring-only keeps GNOME's block.
  record_uninstall_report=""
  for record_mode in full --keyring-only; do
    record_file="$TMP_DIR/record_uninstall/pam-keyring"
    base_file="$TMP_DIR/record_uninstall/pam-login-base"
    mkdir -p "${record_file%/*}" "$TMP_DIR/record_uninstall/home"
    printf 'gnome\n' >"$record_file"
    printf '%s\n' 0123abcd >"$base_file"
    record_args=()
    [[ "$record_mode" == full ]] || record_args=("$record_mode")
    set +e
    output="$(env TARGET_HOME="$TMP_DIR/record_uninstall/home" LOGIN_FILE="$TMP_DIR/record_uninstall/login" \
      DM_STATE_FILE="$TMP_DIR/record_uninstall/dm" PAM_KEYRING_STATE="$record_file" PAM_LOGIN_BASE_STATE="$base_file" \
      GNOME_SESSION_TYPE_DEST="$TMP_DIR/record_uninstall/gnome-session-type.conf" \
      OVERRIDE_DIR="$TMP_DIR/record_uninstall/getty.d" POLKIT_RULE="$TMP_DIR/record_uninstall/49-nopasswd.rules" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" "${record_args[@]}" 2>&1)"
    status=$?
    set -e
    if [[ $status -ne 0 || -e "$record_file" ]] ||
      { [[ "$record_mode" == full ]] && [[ -e "$base_file" ]]; } ||
      { [[ "$record_mode" != full ]] && [[ ! -e "$base_file" ]]; }; then
      record_uninstall_report+=" [$record_mode: status=$status, base=$([[ -e "$base_file" ]] && echo kept || echo removed), output=$output]"
    fi
    rm -f -- "$base_file"
  done
  if [[ -z "$record_uninstall_report" ]]; then
    pass "uninstall.sh removes the keyring and merged-version records; --keyring-only removes only the keyring record"
  else
    fail "uninstall.sh keyring record:$record_uninstall_report"
  fi
fi
# configure_pam records the backend it set up, and its preview names the record.
record_dir="$TMP_DIR/record_configure"
mkdir -p "$record_dir"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'account    include      system-local-login' \
  'session    include      system-local-login' 'password   include      system-local-login' >"$record_dir/login"
# shellcheck disable=SC2016  # expand inside the child shell
record_out="$(env LOGIN_FILE="$record_dir/login" PAM_KEYRING_STATE="$record_dir/lightxdm/pam-keyring" bash -c '
  source "$1/install.sh" && configure_pam xfce 1 && configure_pam xfce >/dev/null 2>&1 &&
    echo "after xfce: $(cat "$PAM_KEYRING_STATE")" && configure_pam plasma >/dev/null 2>&1 &&
    echo "after plasma: $(cat "$PAM_KEYRING_STATE")"' bash "$REPO_ROOT" 2>&1)"
if [[ "$record_out" == *"  record: $record_dir/lightxdm/pam-keyring (gnome)"* &&
  "$record_out" == *"after xfce: gnome"* && "$record_out" == *"after plasma: kwallet"* ]]; then
  pass "configure_pam records the keyring backend it set up (gnome, then kwallet) and the preview names the record"
else
  fail "configure_pam keyring record (output=$record_out)"
fi
# Strict root umask, pre-planted symlinks, and unreadable state files keep /etc/lightxdm searchable and
# PAM records mode 0644 regular files without crashing unprivileged --update.
strict_dir="$TMP_DIR/strict_umask_state"
mkdir -p "$strict_dir/home/.local/state/lightxdm"
printf 'de=gnome\nno_packages=1\n' >"$strict_dir/home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$strict_dir/login"
strict_report=""
# shellcheck disable=SC2016  # expand inside the child shell
strict_out="$(env HOME="$strict_dir/home" LOGIN_FILE="$strict_dir/login" \
  PAM_KEYRING_STATE="$strict_dir/etc-a/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$strict_dir/etc-a/pam-login-base" \
  GNOME_SESSION_TYPE_DEST="$strict_dir/etc-a/gnome-session-type.conf" \
  DM_STATE_FILE="$strict_dir/etc-dm/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$strict_dir/display-manager.service" \
  bash -c 'umask 077 && source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=deadbeef &&
    disable_display_managers && configure_pam gnome && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)" ||
  strict_report+=" [umask 077 run failed: $strict_out]"
for strict_sub in "$strict_dir/etc-a" "$strict_dir/etc-dm"; do
  [[ "$(stat -c %a "$strict_sub" 2>/dev/null)" == 755 ]] ||
    strict_report+=" [dir $strict_sub mode=$(stat -c %a "$strict_sub" 2>&1)]"
done
for strict_file in "$strict_dir/etc-a/pam-keyring" "$strict_dir/etc-a/pam-login-base" "$strict_dir/etc-a/gnome-session-type.conf"; do
  [[ -f "$strict_file" && ! -L "$strict_file" && "$(stat -c %a "$strict_file" 2>/dev/null)" == 644 ]] ||
    strict_report+=" [file $strict_file mode=$(stat -c '%a %F' "$strict_file" 2>&1)]"
done
printf 'victim\n' >"$strict_dir/victim"
ln -sf -- "$strict_dir/victim" "$strict_dir/etc-a/pam-keyring"
ln -sf -- "$strict_dir/victim" "$strict_dir/etc-a/pam-login-base"
ln -sf -- "$strict_dir/victim" "$strict_dir/etc-a/gnome-session-type.conf"
chmod 600 "$strict_dir/etc-a"
# shellcheck disable=SC2016
strict_link_out="$(env HOME="$strict_dir/home" LOGIN_FILE="$strict_dir/login" \
  PAM_KEYRING_STATE="$strict_dir/etc-a/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$strict_dir/etc-a/pam-login-base" \
  GNOME_SESSION_TYPE_DEST="$strict_dir/etc-a/gnome-session-type.conf" \
  bash -c 'umask 077 && source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=cafebabe &&
    configure_pam plasma && record_login_base && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)" ||
  strict_report+=" [symlink/0600 dir repair failed: $strict_link_out]"
chmod 755 "$strict_dir/etc-a" 2>/dev/null || true
[[ "$(cat "$strict_dir/victim")" == "victim" ]] || strict_report+=" [symlink target modified: $(cat "$strict_dir/victim")]"
for strict_file in "$strict_dir/etc-a/pam-keyring" "$strict_dir/etc-a/pam-login-base" "$strict_dir/etc-a/gnome-session-type.conf"; do
  [[ -f "$strict_file" && ! -L "$strict_file" && "$(stat -c %a "$strict_file" 2>/dev/null)" == 644 ]] ||
    strict_report+=" [repaired $strict_file mode=$(stat -c '%a %F' "$strict_file" 2>&1)]"
done
chmod 000 "$strict_dir/etc-a/pam-keyring"
if [[ ! -r "$strict_dir/etc-a/pam-keyring" ]]; then
  set +e
  strict_unreadable="$(env -u SHELLOPTS -u SUDO_USER HOME="$strict_dir/home" LOGIN_FILE="$strict_dir/login" \
    PAM_KEYRING_STATE="$strict_dir/etc-a/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$strict_dir/etc-a/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$strict_dir/etc-a/gnome-session-type.conf" \
    bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
  status=$?
  set -e
  [[ $status -eq 0 && "$strict_unreadable" == *"Updating with the saved choices:"* ]] ||
    strict_report+=" [unreadable pam-keyring crashed --update: status=$status, out=$strict_unreadable]"
fi
chmod 644 "$strict_dir/etc-a/pam-keyring"
if [[ -z "$strict_report" ]]; then
  pass "install.sh keeps PAM state files mode 0644 regular files under umask 077, replaces symlinks, and tolerates unreadable pam-keyring"
else
  fail "strict umask PAM state:$strict_report"
fi
# Dotfiles equal to older lightXDM templates (pinned in a temporary copy's list, no git) count as lightXDM's own
if [[ ! -f "$REPO_ROOT/dotfiles/template-history.sha256" ]]; then
  fail "dotfiles/template-history.sha256 is missing"
else
  past_dir="$TMP_DIR/past_templates"
  past_repo="$past_dir/repo"
  rm -rf "$past_dir"
  mkdir -p "$past_repo"
  cp -- "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$past_repo/"
  cp -R -- "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$REPO_ROOT/lib" "$past_repo/"
  # An older ~/.bash_profile template and the removed separate kwallet helper exist only in the list
  { cat "$past_repo/dotfiles/.bash_profile"; echo "# older lightXDM template line"; } >"$past_dir/old_bash_profile"
  { echo "#!/bin/bash"; echo "# old kwallet header"; tail -n +3 "$past_repo/dotfiles/.gpg-agent-gnome"; } >"$past_dir/old_gpg_agent_kwallet"
  for past_entry in "old_bash_profile dotfiles/.bash_profile" "old_gpg_agent_kwallet dotfiles/.gpg-agent-*"; do
    read -r past_file past_spec <<<"$past_entry"
    past_hash="$(sha256sum <"$past_dir/$past_file")"
    printf '%s  %s\n' "${past_hash%% *}" "$past_spec" >>"$past_repo/dotfiles/template-history.sha256"
  done

  # Only the package fixture pins old_bash_profile, and only for .bash_profile.
  past_home="$past_dir/"$'home "ü"\\\tuser'
  mkdir -p "$past_home/getty.d" "$past_dir/unsafe"
  chmod 700 "$past_dir"
  chmod g+w "$past_dir/unsafe"
  ln -s -- "$past_home" "$past_dir/home"
  ln -s -- "$past_home" "$past_dir/unsafe/home"
  cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile"
  cp -- "$past_dir/old_bash_profile" "$past_home/.xinitrc"
  touch "$past_home/getty.d/one.conf" "$past_home/getty.d/two.conf"
  if (cd "$past_dir" && env HOME="$past_dir/home" TARGET_HOME="$past_dir/home" LIGHTXDM_TRUSTED_ROOT="$past_dir" \
    LIGHTXDM_DIR="$past_repo" OVERRIDE_DIR="$past_home/getty.d" AUTOLOGIN_DROPIN_DIR="$past_home/getty.d" \
    MACHINE_OWNER_FILE="$past_dir/state/owner-uid" LOGIN_FILE="$past_dir/login" python3 - "$REPO_ROOT" "$past_home" <<'PY'
import json, os, subprocess, sys
from pathlib import Path

repo, home = map(Path, sys.argv[1:])
unsafe = str(Path.cwd() / "unsafe/home")

def report(entry, *args):
    return json.loads(subprocess.check_output([*entry, *args, "--json"]))

checkout = [["bash", repo / script] for script in ("install.sh", "uninstall.sh", "enable-autologin.sh")]
package = [[repo / "bin" / launcher] for launcher in ("lightxdm-install", "lightxdm-uninstall", "lightxdm-autologin")]
for (install, uninstall, autologin), state, action in (
    (checkout, "modified", "keep"),
    (package, "matches-past-template", "remove"),
):
    status = report(install, "--status")
    states = {item["path"]: item["state"] for item in status["dotfiles"]}
    assert states[str(home / ".bash_profile")] == state and states[str(home / ".xinitrc")] == "modified", states
    assert report(install, "--list-sessions")["warnings"] == []
    plan = report(uninstall, "--dry-run")
    actions = {item["path"]: item["action"] for item in plan["dotfiles"]}
    assert actions[str(home / ".bash_profile")] == action and actions[str(home / ".xinitrc")] == "keep", actions
    assert plan["target_home"] == str(home) and isinstance(plan["actions"], list), plan
    auto = report(autologin, "--status")
    assert auto["dropin_files"] == [str(home / "getty.d" / name) for name in ("one.conf", "two.conf")], auto
    assert auto["user"] is None and auto["warnings"] == [], auto

    for entry, args in ((install, ["--de", "i3", "--dry-run"]), (uninstall, ["--dry-run"])):
        refused = subprocess.run([*entry, *args], env=dict(os.environ, HOME=unsafe, TARGET_HOME=unsafe),
                                 capture_output=True, text=True)
        assert refused.returncode == 1 and f"{Path(unsafe).parent} is writable by group or others" in refused.stderr, refused
PY
  ); then
    pass "checkout scripts and package launchers verify home links, use their own template history and emit JSON arrays"
  else
    fail "home trust, template history or JSON output through checkout scripts and package launchers"
  fi

  # Case A: install neither backs up nor saves as edited an unedited older template
  # (nor one the record names)
  past_install_ok=1
  for past_marker in "" .lightxdm.absent .recorded; do
    past_home="$past_dir/install_home${past_marker}"
    mkdir -p "$past_home"
    cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile"
    [[ -z "$past_marker" ]] || : >"$past_home/.bash_profile$past_marker"
    (
      export HOME="$past_home"
      # shellcheck disable=SC2034  # copy_dotfiles uses SCRIPT_DIR from the sourced installer
      SCRIPT_DIR="$past_repo"
      unset XDG_STATE_HOME
      [[ "$past_marker" != .recorded ]] || record_dotfile "$HOME/.bash_profile"
      copy_dotfiles "plasma" 2>/dev/null
    )
    if [[ -e "$past_home/.bash_profile.lightxdm.bak" ]] || compgen -G "$past_home/.bash_profile.lightxdm-edited*" >/dev/null ||
      ! cmp -s "$past_home/.bash_profile" "$past_repo/dotfiles/.bash_profile"; then
      past_install_ok=0
    fi
  done
  if [[ $past_install_ok -eq 1 ]]; then
    pass "copy_dotfiles replaces an unedited older lightXDM ~/.bash_profile without a backup or an edited copy"
  else
    fail "copy_dotfiles older lightXDM template ($(ls -A "$past_dir"/install_home*))"
  fi

  # Unlike there, the record of the newer launcher shows that the user put this older one back, also when the marker of
  # the first install is gone: the copy then takes the place of the backup.
  for past_copy in .lightxdm-edited .lightxdm.bak; do
    past_name="--recover keeps a copy of an older lightXDM launcher that the user put back over the recorded one"
    past_home="$past_dir/restored_home"
    if [[ $past_copy == .lightxdm.bak ]]; then
      past_name+=" without its .lightxdm.absent marker"
      past_home+="_no_marker"
    fi
    mkdir -p "$past_home"
    past_out="$(
      export HOME="$past_home"
      unset XDG_STATE_HOME
      SCRIPT_DIR="$past_repo"
      {
        copy_dotfiles i3 && cp -- "$past_dir/old_bash_profile" "$HOME/.bash_profile" &&
          { [[ $past_copy != .lightxdm.bak ]] || rm -- "$HOME/.bash_profile.lightxdm.absent"; } && run_recover i3
      } 2>&1
    )" || past_out+=" [failed]"
    if [[ "$past_out" != *"[failed]" ]] && cmp -s "$past_home/.bash_profile$past_copy" "$past_dir/old_bash_profile" &&
      cmp -s "$past_home/.bash_profile" "$past_repo/dotfiles/.bash_profile"; then
      pass "$past_name"
    else
      fail "$past_name ($(ls -A "$past_home"), output=$past_out)"
    fi
  done

  if [[ $can_unshare -eq 0 ]]; then
    skip "uninstall.sh removes dotfiles and backups from older lightXDM templates (unshare -r unavailable)"
  else
    past_uninstall() {
      env TARGET_HOME="$1" LOGIN_FILE="$past_dir/login" DM_STATE_FILE="$past_dir/dm-state" \
        GNOME_SESSION_TYPE_DEST="$past_dir/gnome-session-type.conf" OVERRIDE_DIR="$past_dir/getty.d" \
        POLKIT_RULE="$past_dir/49-nopasswd.rules" \
        unshare -r bash "$past_repo/uninstall.sh" 2>&1
    }

    # Case B: a marker-less older template is removed
    past_home="$past_dir/home_b"
    mkdir -p "$past_home"
    cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile"
    set +e
    output="$(past_uninstall "$past_home")"
    status=$?
    set -e
    if [[ $status -eq 0 && ! -e "$past_home/.bash_profile" && "$output" == *"Removing $past_home/.bash_profile..."* ]] &&
      ! compgen -G "$past_home/.bash_profile.*" >/dev/null; then
      pass "uninstall.sh removes a marker-less ~/.bash_profile from an older lightXDM template"
    else
      fail "uninstall.sh older template removal (status=$status, output=$output)"
    fi

    # Case C: a backup equal to an older template is not restored
    past_home="$past_dir/home_c"
    mkdir -p "$past_home"
    cp -- "$past_repo/dotfiles/.bash_profile" "$past_home/.bash_profile"
    cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile.lightxdm.bak"
    set +e
    output="$(past_uninstall "$past_home")"
    status=$?
    set -e
    if [[ $status -eq 0 && ! -e "$past_home/.bash_profile" && ! -e "$past_home/.bash_profile.lightxdm.bak" &&
      "$output" != *"Restoring"* && "$output" == *"Removing $past_home/.bash_profile..."* ]] &&
      ! compgen -G "$past_home/.bash_profile.*" >/dev/null; then
      pass "uninstall.sh removes a ~/.bash_profile.lightxdm.bak from an older lightXDM template instead of restoring it"
    else
      fail "uninstall.sh older template backup (status=$status, output=$output)"
    fi

    # Case D: an edited older template is still kept
    past_home="$past_dir/home_d"
    mkdir -p "$past_home"
    cp -- "$past_dir/old_bash_profile" "$past_home/.bash_profile"
    echo "# user customization" >>"$past_home/.bash_profile"
    cp -- "$past_home/.bash_profile" "$past_dir/edited_bash_profile"
    set +e
    output="$(past_uninstall "$past_home")"
    status=$?
    set -e
    if [[ $status -eq 0 && "$output" == *"Keeping $past_home/.bash_profile (not an unmodified lightXDM template)."* ]] &&
      cmp -s "$past_home/.bash_profile" "$past_dir/edited_bash_profile"; then
      pass "uninstall.sh keeps an edited ~/.bash_profile from an older lightXDM template"
    else
      fail "uninstall.sh edited older template (status=$status, output=$output)"
    fi

    # Case E: an installed copy of the removed separate kwallet helper is still recognized
    past_home="$past_dir/home_e"
    mkdir -p "$past_home"
    cp -- "$past_dir/old_gpg_agent_kwallet" "$past_home/.gpg-agent-kwallet"
    set +e
    output="$(past_uninstall "$past_home")"
    status=$?
    set -e
    if [[ $status -eq 0 && ! -e "$past_home/.gpg-agent-kwallet" && "$output" == *"Removing $past_home/.gpg-agent-kwallet..."* ]]; then
      pass "uninstall.sh removes a marker-less ~/.gpg-agent-kwallet from the removed separate kwallet helper"
    else
      fail "uninstall.sh removed kwallet helper (status=$status, output=$output)"
    fi
    unset -f past_uninstall
  fi
  rm -rf "$past_dir"
fi

# Recorded installed-dotfiles hashes: editing a ~/.config/lightxdm template does not archive lightXDM's
# unedited dotfiles, deleting it does, and pre-existing ~/.wayland-session is still backed up.
rec_dir="$TMP_DIR/recorded_dotfiles_case"
mkdir -p "$rec_dir"

# Write as the desktop user, then preview and run home cleanup from a different directory and login environment.
for state_case in relative remembered remembered-no-newline supplied back-to-default remembered-over-env; do
  if (
    state_fixture="$rec_dir/state_$state_case"
    export HOME="$state_fixture/home" TARGET_HOME="$state_fixture/home" MACHINE_OWNER_FILE="$state_fixture/no-owner"
    export ZDOTDIR="$HOME/custom zsh" XDG_STATE_HOME="$state_fixture/custom state"
    state="$XDG_STATE_HOME/lightxdm"
    if [[ "$state_case" == relative ]]; then
      XDG_STATE_HOME=relative
      state="$HOME/.local/state/lightxdm"
    fi
    mkdir -p "$ZDOTDIR" "$state_fixture/write" "$state_fixture/read" "$state_fixture/caller"
    cd "$state_fixture/write" || exit 1
    printf '# installed older profile\n' >"$HOME/.bash_profile"
    : >"$HOME/.bash_profile.lightxdm.absent"
    printf '# keep my profile\n' >"$ZDOTDIR/.zprofile"
    if [[ "$state_case" == back-to-default ]]; then
      save_install_choices xfce 1 && [[ "$(<"$HOME/.lightxdm-state-home")" == "$XDG_STATE_HOME" ]] || exit 1
      unset XDG_STATE_HOME
      state="$HOME/.local/state/lightxdm"
    fi
    save_install_choices i3 1 || exit 1
    [[ "$state_case" != back-to-default || ! -e "$HOME/.lightxdm-state-home" ]] || exit 1
    record_dotfile "$HOME/.bash_profile" && apply_shell_hook zsh >/dev/null || exit 1
    [[ ! -e relative && -f "$state/installed-dotfiles" && -f "$state/installed-shell-hooks" ]] || exit 1
    printf '1\n' | tee "$state/logins" >"$state/startx-attempts"
    cd "$state_fixture/read" || exit 1
    read_install_choices && [[ "$SAVED_CHOICES_DE" == i3 ]] || exit 1
    unset SAVED_CHOICES_GNOME_SESSION_TYPE
    status_collect_choices && [[ "$de" == i3 && ! -v SAVED_CHOICES_GNOME_SESSION_TYPE ]] || exit 1
    case "$state_case" in
      remembered*)
        if [[ "$state_case" == remembered-no-newline ]]; then
          printf '%s' "$(<"$state/installed-dotfiles")" >"$state/installed-dotfiles" || exit 1
        fi
        mkdir "$state/unrelated"
        printf 'keep\n' >"$state/unrelated/file"
        if [[ "$state_case" == remembered-over-env ]]; then
          XDG_STATE_HOME="$HOME/.local/state"
        else
          unset XDG_STATE_HOME
        fi
        ;;
      supplied) rm -f -- "$HOME/.lightxdm-state-home" ;; # Installations predating the locator.
    esac
    unset ZDOTDIR
    HOME="$state_fixture/caller" bash "$REPO_ROOT/uninstall.sh" --dry-run --json >"$state_fixture/preview" || exit 1
    python3 - "$state_fixture/preview" "$state" <<'PY' || exit 1
import json, sys
with open(sys.argv[1]) as stream:
    plan = json.load(stream)
state = plan["state_files"]
assert state["dir"] == sys.argv[2], state
removed = {f["path"] for f in state["files"] if f["status"] == "remove"}
for name in ("installed-dotfiles", "install-choices", "startx-attempts", "logins", "installed-shell-hooks"):
    assert f"{sys.argv[2]}/{name}" in removed, removed
PY
    [[ -f "$state/startx-attempts" && -f "$HOME/.bash_profile" ]] || exit 1
    # shellcheck disable=SC2016  # The child shell runs the same target-user cleanup as the live uninstall.
    HOME="$state_fixture/caller" bash -ec 'source "$1/uninstall.sh"; target_uid=$EUID; target_gid=$(id -g); uninstall_home' \
      _ "$REPO_ROOT" >/dev/null || exit 1
    [[ ! -e "$HOME/.bash_profile" && ! -e "$HOME/.bash_profile.lightxdm-edited" && ! -e "$HOME/.lightxdm-state-home" &&
      "$(<"$HOME/custom zsh/.zprofile")" == '# keep my profile' && ! -e relative ]] || exit 1
    if [[ "$state_case" == remembered* ]]; then
      [[ "$(<"$state/unrelated/file")" == keep && ! -e "$state/installed-dotfiles" && ! -e "$state/install-choices" &&
        ! -e "$state/startx-attempts" && ! -e "$state/logins" && ! -e "$state/installed-shell-hooks" ]]
    else
      [[ ! -e "$state" ]]
    fi
  ); then
    pass "install and uninstall resolve $state_case user state across working directories"
  else
    fail "install and uninstall with $state_case user state"
  fi
done

rec_home1="$rec_dir/home_reinstall"
mkdir -p "$rec_home1/.config/lightxdm"
printf '#!/bin/sh\nexec dwm # v1\n' >"$rec_home1/.config/lightxdm/.xinitrc-dwm"
(
  export HOME="$rec_home1"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles dwm >/dev/null
  save_install_choices dwm 1
  # Only a start script has a template that the user can delete.
  printf '# an older profile\n' >"$HOME/.bash_profile"
  record_dotfile "$HOME/.bash_profile"
)
printf '#!/bin/sh\nexec dwm # v2\n' >"$rec_home1/.config/lightxdm/.xinitrc-dwm"
rec_v2_hash="$(sha256sum < "$rec_home1/.config/lightxdm/.xinitrc-dwm")"
(
  export HOME="$rec_home1"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles dwm >/dev/null
)
if [[ "$(sha256sum <"$rec_home1/.xinitrc")" == "$rec_v2_hash" ]] && ! compgen -G "$rec_home1/.*.lightxdm-edited*" >/dev/null &&
  cmp -s "$rec_home1/.bash_profile" "$REPO_ROOT/dotfiles/.bash_profile"; then
  pass "copy_dotfiles replaces unedited custom-template ~/.xinitrc after template edit without .lightxdm-edited"
else
  fail "copy_dotfiles recorded custom-template reinstall after an edit ($(ls -A "$rec_home1"))"
fi
rm -f "$rec_home1/.config/lightxdm/.xinitrc-dwm"
(
  export HOME="$rec_home1"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles xfce >/dev/null
)
if [[ "$(compgen -G "$rec_home1/.*.lightxdm-edited*")" == "$rec_home1/.xinitrc.lightxdm-edited" ]] &&
  [[ "$rec_v2_hash" == "$(sha256sum < "$rec_home1/.xinitrc.lightxdm-edited")" ]] &&
  cmp -s "$rec_home1/.xinitrc" "$REPO_ROOT/dotfiles/.xinitrc-xfce"; then
  pass "copy_dotfiles saves an unedited custom-template ~/.xinitrc as .lightxdm-edited after template deletion"
else
  fail "copy_dotfiles recorded custom-template reinstall ($(ls -A "$rec_home1"))"
fi

rec_home2="$rec_dir/home_wl_backup"
mkdir -p "$rec_home2/.config/lightxdm"
printf '#!/bin/sh\nexec sway\n' >"$rec_home2/.wayland-session"
chmod +x "$rec_home2/.wayland-session"
rec_wl_hash="$(sha256sum < "$rec_home2/.wayland-session")"
cp "$rec_home2/.wayland-session" "$rec_home2/.config/lightxdm/.wayland-session-sway"
(
  export HOME="$rec_home2"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles xfce >/dev/null
)
if [[ ! -e "$rec_home2/.wayland-session" && -f "$rec_home2/.wayland-session.lightxdm.bak" ]] &&
  [[ "$(sha256sum < "$rec_home2/.wayland-session.lightxdm.bak")" == "$rec_wl_hash" ]] &&
  ! compgen -G "$rec_home2/.wayland-session.lightxdm-edited*" >/dev/null; then
  pass "copy_dotfiles X11 install backs up pre-existing ~/.wayland-session even when copied into ~/.config/lightxdm"
else
  fail "copy_dotfiles X11 pre-existing ~/.wayland-session backup ($(ls -A "$rec_home2"))"
fi

rec_home3="$rec_dir/home_wl_switch"
mkdir -p "$rec_home3/.config/lightxdm"
printf '#!/bin/sh\nexec sway # v1\n' >"$rec_home3/.config/lightxdm/.wayland-session-sway"
(
  export HOME="$rec_home3"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles sway >/dev/null
)
rm -f "$rec_home3/.config/lightxdm/.wayland-session-sway"
(
  export HOME="$rec_home3"
  export USER="testuser"
  unset XDG_STATE_HOME
  copy_dotfiles xfce >/dev/null
)
if [[ ! -e "$rec_home3/.wayland-session" && -f "$rec_home3/.wayland-session.lightxdm.absent" ]] &&
  [[ "$(compgen -G "$rec_home3/.*.lightxdm-edited*")" == "$rec_home3/.wayland-session.lightxdm-edited" ]] &&
  cmp -s "$rec_home3/.wayland-session.lightxdm-edited" <(printf '#!/bin/sh\nexec sway # v1\n'); then
  pass "copy_dotfiles X11 switch saves lightXDM-installed ~/.wayland-session as .lightxdm-edited after user template deletion"
else
  fail "copy_dotfiles Wayland-to-X11 switch after template deletion ($(ls -A "$rec_home3"))"
fi

# --update and --dotfile-updates accept put other text over the last copy of a deleted template, too. The text goes into one
# copy, or into none while the backup of the user's original or an earlier copy holds it. The template of the saved desktop
# says nothing about a script that names another desktop, as after --recover --de dwm, and neither does a link to the script,
# a folder or an empty file in its place.
for rec_way in update accept backed-up copied other-desktop other-command continued same-continued quoted-lines \
  commented after-comment quoted-hash no-exec linked saved-linked saved-folder saved-empty; do
  rec_home="$rec_dir/home_last_$rec_way"
  rec_expected="$REPO_ROOT/dotfiles/.xinitrc-xfce"
  rec_start="exec startxfce4 # mine" rec_other=""
  case "$rec_way" in
    other-command) rec_other="exec dwm # mine" ;;
    continued | same-continued)
      rec_start=$'exec env \\\n  FOO=1 \\\n  i3'
      rec_other=$'exec env \\\n  FOO=1 \\\n  dwm'
      [[ "$rec_way" != same-continued ]] || rec_other=$'# mine\n'"$rec_start"
      ;;
    quoted-lines) rec_start="exec sh -c '"$'\n'"  i3 '" rec_other="exec sh -c '"$'\n'"  dwm '" ;;
    commented) rec_start=$'exec 3>&1 # log \\\nexec i3' rec_other=$'exec 3>&1 # log \\\nexec dwm' ;;
    after-comment) rec_start=$'exec 3>&1 # log\ni3' rec_other=$'exec 3>&1 # log\ndwm' ;;
    quoted-hash) rec_start='exec env TITLE="Desk #1" i3' rec_other='exec env TITLE="Desk #2" dwm' ;;
    no-exec) rec_start=startxfce4 rec_other=dwm ;;
  esac
  [[ -z "$rec_other" ]] || rec_expected="$rec_home/.config/lightxdm/.xinitrc-xfce"
  mkdir -p "$rec_home/.config/lightxdm"
  printf '#!/bin/sh\n%s\n' "$rec_start" >"$rec_home/.config/lightxdm/.xinitrc-xfce"
  [[ "$rec_way" != backed-up ]] || cp "$rec_home/.config/lightxdm/.xinitrc-xfce" "$rec_home/.xinitrc"
  status=0
  output="$(
    exec 2>&1
    export HOME="$rec_home" USER=testuser
    unset XDG_STATE_HOME
    copy_dotfiles xfce && save_install_choices xfce 1 && mv "$HOME/.config/lightxdm/.xinitrc-xfce" "$HOME/mine" || exit 1
    if [[ "$rec_way" == copied ]]; then
      cp "$HOME/mine" "$HOME/.xinitrc.lightxdm-edited"
    elif [[ "$rec_way" == linked ]]; then
      ln -s ../../.xinitrc "$HOME/.config/lightxdm/.xinitrc-dwm" && ln -s .xinitrc "$HOME/.xinitrc.lightxdm-edited" || exit 1
    elif [[ "$rec_way" == saved-* ]]; then
      case "$rec_way" in
        saved-linked) ln -s ../../.xinitrc "$HOME/.config/lightxdm/.xinitrc-xfce" ;;
        saved-folder) mkdir "$HOME/.config/lightxdm/.xinitrc-xfce" ;;
        saved-empty) : >"$HOME/.config/lightxdm/.xinitrc-xfce" ;;
      esac || exit 1
      cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$HOME/.config/lightxdm/.xinitrc-dwm"
    elif [[ "$rec_way" == other-desktop ]]; then
      tee "$HOME/.xinitrc" <"$REPO_ROOT/dotfiles/.xinitrc-xfce" >"$HOME/.config/lightxdm/.xinitrc-xfce"
      printf '#!/bin/sh\nexport DESKTOP_SESSION=xfce\nexport DESKTOP_SESSION=dwm\nexec dwm # mine\n' \
        >"$HOME/.config/lightxdm/.xinitrc-dwm"
      copy_dotfiles dwm && mv "$HOME/.config/lightxdm/.xinitrc-dwm" "$HOME/mine" || exit 1
    elif [[ -n "$rec_other" ]]; then
      mv "$HOME/mine" "$rec_expected" || exit 1
      printf '#!/bin/sh\n%s\n' "$rec_other" >"$HOME/.config/lightxdm/.xinitrc-dwm"
      copy_dotfiles dwm && mv "$HOME/.config/lightxdm/.xinitrc-dwm" "$HOME/mine" || exit 1
    fi
    if [[ "$rec_way" == accept ]]; then
      cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$HOME/.xinitrc.lightxdm-new"
      run_dotfile_updates accept 1 && run_dotfile_updates accept
    elif [[ "$rec_way" == saved-* ]]; then
      copy_dotfiles dwm 1 && copy_dotfiles dwm
    else
      UPDATE_RUN=1 copy_dotfiles xfce 1 && UPDATE_RUN=1 copy_dotfiles xfce
    fi
  )" || status=$?
  case "$rec_way" in
    update | other-desktop | other-command | continued | quoted-lines | commented | after-comment | \
      quoted-hash | no-exec)
      rec_want="Save edited $rec_home/.xinitrc to $rec_home/.xinitrc.lightxdm-edited" rec_copy=.xinitrc.lightxdm-edited
      ;;
    copied) rec_want="" rec_copy=.xinitrc.lightxdm-edited ;;
    same-continued) rec_want="" rec_copy="" ;;
    linked)
      rec_want="Save edited $rec_home/.xinitrc to $rec_home/.xinitrc.lightxdm-edited.1" rec_copy=.xinitrc.lightxdm-edited.1
      rm -f "$rec_home/.xinitrc.lightxdm-edited"
      ;;
    accept) rec_want="preserving existing file before replacing" rec_copy=.xinitrc.lightxdm-edited ;;
    saved-*) rec_want="Saving edited $rec_home/.xinitrc to $rec_home/.xinitrc.lightxdm-edited" rec_copy=.xinitrc.lightxdm-edited ;;
    backed-up) rec_want="" rec_copy=.xinitrc.lightxdm.bak ;;
  esac
  rec_copies="$(cd "$rec_home" && compgen -G '.*.lightxdm[-.][eb]*')" || true
  if [[ $status -eq 0 && "$output" == *"$rec_want"* && "$rec_copies" == "$rec_copy" ]] &&
    { [[ -z "$rec_copy" ]] || cmp -s "$rec_home/$rec_copy" "$rec_home/mine"; } &&
    cmp -s "$rec_home/.xinitrc" "$rec_expected"; then
    if [[ -z "$rec_copy" ]]; then
      pass "the same continued command in both scripts needs no saved copy"
    else
      pass "the last copy of a deleted template is in one saved file after new text took its place ($rec_way)"
    fi
  else
    fail "last copy of a deleted template, $rec_way (status=$status, copies=$rec_copies, output=$output)"
  fi
done

rec_sym_home="$rec_dir/home_symlink"
mkdir -p "$rec_sym_home/.local/state/lightxdm"
printf 'untouched\n' >"$rec_dir/symlink_target"
ln -s "$rec_dir/symlink_target" "$rec_sym_home/.local/state/lightxdm/installed-dotfiles"
printf '#!/bin/sh\nexec startxfce4\n' >"$rec_sym_home/.xinitrc"
(
  export HOME="$rec_sym_home"
  unset XDG_STATE_HOME
  record_dotfile "$rec_sym_home/.xinitrc"
)
if [[ ! -L "$rec_sym_home/.local/state/lightxdm/installed-dotfiles" &&
  "$(cat "$rec_dir/symlink_target")" == "untouched" ]]; then
  pass "record_dotfile replaces a symlink at installed-dotfiles without writing through it"
else
  fail "record_dotfile symlink guard (target=$(cat "$rec_dir/symlink_target"))"
fi

# A writable directory permits replacing even a mode-000 record. Also exercise a reader that fails mid-file.
for rec_error in unreadable partial; do
  if [[ "$rec_error" == unreadable && $EUID -eq 0 ]]; then
    skip "permission-denied reads of dotfile and shell hook records (running as root)"
    continue
  fi
  rec_home="$rec_dir/read_$rec_error"
  rec_dots="$rec_home/state/lightxdm/installed-dotfiles"
  rec_hooks="$rec_home/state/lightxdm/installed-shell-hooks"
  mkdir -p -- "$rec_home"
  status=0
  output="$(
    exec 2>&1
    export HOME="$rec_home" XDG_STATE_HOME="$rec_home/state" ZDOTDIR="$rec_home/zsh"
    # A busy host makes bash lose the status of a process substitution: no record may depend on `wait`.
    # shellcheck disable=SC2317,SC2329  # only a return to `wait "$!"` calls it
    wait() { return 127; }
    for entry in first second; do
      printf 'saved\n' >"$HOME/.$entry"
      record_dotfile "$HOME/.$entry" || exit 1
      record_shell_hook "$entry/.zprofile" || exit 1
    done
    if [[ "$rec_error" == unreadable ]]; then
      chmod 000 -- "$rec_dots" "$rec_hooks" || exit 1
    else
      # shellcheck disable=SC2317,SC2329  # called by the record readers
      cat() {
        if [[ "${!#}" == "$rec_dots" || "${!#}" == "$rec_hooks" ]]; then
          head -n 1 -- "${!#}"
          return 1
        fi
        command cat "$@"
      }
    fi
    copy_dotfile 0 644 "$REPO_ROOT/dotfiles/.bash_profile" "$HOME/.bash_profile" || exit 1
    apply_shell_hook zsh || exit 1
    ! record_dotfile "$HOME/.bash_profile" 2>/dev/null && ! record_shell_hook first/.zprofile 2>/dev/null
  )" || status=$?
  rec_sum="$(printf 'saved\n' | sha256sum)"
  if chmod u+r -- "$rec_dots" "$rec_hooks" && [[ $status -eq 0 &&
    "$output" == *"WARNING: Could not record $rec_home/.bash_profile in $rec_dots"* &&
    "$output" == *"WARNING: Could not save custom shell hook path in $rec_hooks"* ]] &&
    cmp -s -- "$rec_dots" <(printf '%s  .first\n%s  .second\n' "${rec_sum%% *}" "${rec_sum%% *}") &&
    cmp -s -- "$rec_hooks" <(printf 'first/.zprofile\nsecond/.zprofile\n'); then
    pass "dotfile and shell hook recording preserves both prior entries and warns on read failure ($rec_error)"
  else
    fail "dotfile and shell hook recording on read failure ($rec_error, status=$status, output=$output)"
  fi
done

# A power cut can leave a record full of NUL bytes: the next one replaces it, and the user sees no warning from bash.
rec_home="$rec_dir/read_nul"
rec_dots="$rec_home/state/lightxdm/installed-dotfiles"
mkdir -p -- "${rec_dots%/*}"
printf 'saved\n' >"$rec_home/.first"
head -c 99 /dev/zero >"$rec_dots"
if output="$(HOME="$rec_home" XDG_STATE_HOME="$rec_home/state" record_dotfile "$rec_home/.first" 2>&1)" && [[ -z "$output" ]] &&
  cmp -s -- "$rec_dots" <(printf '%s  .first\n' "${rec_sum%% *}"); then
  pass "dotfile recording replaces a record of NUL bytes without a warning"
else
  fail "dotfile recording over NUL bytes (output=$output)"
fi

# A HOME with a trailing slash records the same keys as a plain HOME, so later lookups still match.
rec_slash_report=""
for rec_slash_case in "/h/ /h//.xinitrc .xinitrc" "/ //.xinitrc .xinitrc" "/h /h/.xinitrc .xinitrc" "/h/ /other/.xinitrc /other/.xinitrc"; do
  read -r rec_slash_h rec_slash_t rec_slash_want <<<"$rec_slash_case"
  rec_slash_got="$(HOME="$rec_slash_h" _home_relpath "$rec_slash_t")"
  [[ "$rec_slash_got" == "$rec_slash_want" ]] || rec_slash_report+=" [HOME=$rec_slash_h $rec_slash_t -> $rec_slash_got]"
done
mkdir -p "$rec_dir/home_slash_plain" "$rec_dir/home_slash"
for rec_slash_h in "$rec_dir/home_slash_plain" "$rec_dir/home_slash/"; do
  (
    export HOME="$rec_slash_h"
    export USER="testuser"
    unset XDG_STATE_HOME
    copy_dotfiles i3 >/dev/null 2>&1 || true
  )
done
rec_slash_file="$rec_dir/home_slash/.local/state/lightxdm/installed-dotfiles"
rec_slash_sum="$(sha256sum <"$REPO_ROOT/dotfiles/.bash_profile")"
grep -Fqx -- "${rec_slash_sum%% *}  .bash_profile" "$rec_slash_file" || rec_slash_report+=" [no '<sum>  .bash_profile' line]"
cmp -s "$rec_dir/home_slash_plain/.local/state/lightxdm/installed-dotfiles" "$rec_slash_file" ||
  rec_slash_report+=" [keys differ from a plain HOME: $(cat "$rec_slash_file" 2>&1 || true)]"
if [[ -z "$rec_slash_report" ]]; then
  pass "_home_relpath and record_dotfile give a trailing-slash HOME the same dotfile keys as a plain HOME"
else
  fail "trailing-slash HOME dotfile record keys:$rec_slash_report"
fi

# install.sh names the same paths for a HOME with slashes at the end as for a plain one. --fix names paths only while the
# doctor finds an issue, here the missing login file.
rec_slash_report=""
rec_slash_home="$rec_dir/home_slash_cli"
mkdir -p "$rec_slash_home"
printf '%s\n' "$((EUID + 1))" >"$rec_dir/slash-owner-uid"
rec_slash_run() {
  env -u XDG_STATE_HOME -u SUDO_USER HOME="$1" USER=testuser MACHINE_OWNER_FILE="$rec_dir/slash-owner-uid" \
    LOGIN_FILE="$rec_dir/no-login" bash "$REPO_ROOT/install.sh" "${@:2}" 2>&1 || echo "status $?"
}
rec_slash_got="$(rec_slash_run "$rec_slash_home//" --de xfce)"
[[ -f "$rec_slash_home/.xinitrc" && "$rec_slash_got" != *"$rec_slash_home//"* ]] || rec_slash_report+=" [install: $rec_slash_got]"
for rec_slash_case in --status --doctor "--fix --dry-run" "--update --dry-run"; do
  read -r -a rec_slash_args <<<"$rec_slash_case"
  rec_slash_want="$(rec_slash_run "$rec_slash_home" "${rec_slash_args[@]}")"
  rec_slash_got="$(rec_slash_run "$rec_slash_home//" "${rec_slash_args[@]}")"
  [[ "$rec_slash_want" == *"$rec_slash_home/.xinitrc"* && "$rec_slash_got" == "$rec_slash_want" ]] ||
    rec_slash_report+=" [$rec_slash_case: $(diff <(printf '%s\n' "$rec_slash_want") <(printf '%s\n' "$rec_slash_got") || :)]"
done
if [[ -z "$rec_slash_report" ]]; then
  pass "install.sh names the same paths for a HOME with slashes at the end"
else
  fail "HOME with slashes at the end:$rec_slash_report"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh honors recorded installed-dotfiles hashes only when markers exist (unshare -r unavailable)"
else
  rec_u_home="$rec_dir/home_uninstall_marked"
  mkdir -p "$rec_u_home/.config/lightxdm"
  printf '#!/bin/sh\nexec dwm # v1\n' >"$rec_u_home/.config/lightxdm/.xinitrc-dwm"
  (
    export HOME="$rec_u_home"
    export USER="testuser"
    unset XDG_STATE_HOME
    copy_dotfiles dwm >/dev/null
    printf '# an older profile\n' >"$HOME/.bash_profile"
    record_dotfile "$HOME/.bash_profile"
  )
  printf '#!/bin/sh\nexec dwm # v2\n' >"$rec_u_home/.config/lightxdm/.xinitrc-dwm"
  set +e
  rec_u_out="$(
    env TARGET_HOME="$rec_u_home" LOGIN_FILE="$rec_dir/u_login" DM_STATE_FILE="$rec_dir/u_dm" \
      GNOME_SESSION_TYPE_DEST="$rec_dir/u_gnome" OVERRIDE_DIR="$rec_dir/getty.d" \
      POLKIT_RULE="$rec_dir/u_polkit" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  rec_u_status=$?
  set -e

  rec_nm_home="$rec_dir/home_uninstall_nomarker"
  mkdir -p "$rec_nm_home/.local/state/lightxdm"
  printf '#!/bin/sh\nexec dwm # user\n' >"$rec_nm_home/.xinitrc"
  rec_nm_hash="$(sha256sum < "$rec_nm_home/.xinitrc")"
  printf '%s  .xinitrc\n' "${rec_nm_hash%% *}" >"$rec_nm_home/.local/state/lightxdm/installed-dotfiles"
  set +e
  rec_nm_out="$(
    env TARGET_HOME="$rec_nm_home" LOGIN_FILE="$rec_dir/u_nm_login" DM_STATE_FILE="$rec_dir/u_nm_dm" \
      GNOME_SESSION_TYPE_DEST="$rec_dir/u_nm_gnome" OVERRIDE_DIR="$rec_dir/getty.d" \
      POLKIT_RULE="$rec_dir/u_nm_polkit" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  rec_nm_status=$?
  set -e

  # For a start script the record is not enough: a changed or deleted template can leave it the last copy of the user's text.
  if [[ $rec_u_status -eq 0 && ! -e "$rec_u_home/.xinitrc" && ! -e "$rec_u_home/.xinitrc.lightxdm.absent" &&
    ! -e "$rec_u_home/.bash_profile" ]] &&
    [[ "$(compgen -G "$rec_u_home/.*.lightxdm-edited*")" == "$rec_u_home/.xinitrc.lightxdm-edited" ]] &&
    cmp -s "$rec_u_home/.xinitrc.lightxdm-edited" <(printf '#!/bin/sh\nexec dwm # v1\n') &&
    [[ $rec_nm_status -eq 0 && -f "$rec_nm_home/.xinitrc" && "$rec_nm_out" == *"Keeping $rec_nm_home/.xinitrc"* ]]; then
    pass "uninstall.sh honors recorded installed-dotfiles hashes with markers, saves such a start script and keeps markerless dotfiles"
  else
    fail "uninstall.sh recorded installed-dotfiles hashes (marked=$rec_u_status:$rec_u_out | nomarker=$rec_nm_status:$rec_nm_out)"
  fi
fi

# DM_STATE_FILE and install-choices resist symlinks, strict umask 077, and missing trailing newlines.
write_stock_login
dm_safe_dir="$TMP_DIR/dm_choices_safety"
mkdir -p "$dm_safe_dir/bin" "$dm_safe_dir/target_dir"
cat >"$dm_safe_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  list-unit-files)
    [[ "${STUB_NONE_ENABLED:-0}" == 1 ]] || printf '%s\n' "sddm.service enabled" "lightdm.service enabled"
    ;;
  is-enabled)
    if [[ "${STUB_NONE_ENABLED:-0}" != 1 && ( "${3:-${2:-}}" == sddm.service || "${3:-${2:-}}" == lightdm.service ) ]]; then
      echo enabled
      exit 0
    fi
    echo disabled
    exit 1
    ;;
  is-active)
    [[ "${3:-}" == victim.service ]]
    ;;
  disable) exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$dm_safe_dir/bin/systemctl"
printf 'victim.service\n' >"$dm_safe_dir/victim_file"
mkdir -p "$dm_safe_dir/state1" "$dm_safe_dir/state2" "$dm_safe_dir/state3" "$dm_safe_dir/state4"
ln -s "$dm_safe_dir/victim_file" "$dm_safe_dir/state1/disabled-display-managers"
ln -s "$dm_safe_dir/target_dir" "$dm_safe_dir/state2/disabled-display-managers"
printf 'gdm.service' >"$dm_safe_dir/state3/disabled-display-managers"
chmod 600 "$dm_safe_dir/state3/disabled-display-managers"
ln -s "$dm_safe_dir/victim_file" "$dm_safe_dir/state4/disabled-display-managers"
dm_safe_report=""
# shellcheck disable=SC2016
env PATH="$dm_safe_dir/bin:$STUB_BIN:$PATH" DM_STATE_FILE="$dm_safe_dir/state1/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$dm_safe_dir/no-link" bash -c 'umask 077 && source "$1/install.sh" && disable_display_managers' \
  _ "$REPO_ROOT" >/dev/null 2>&1 || dm_safe_report+=" [state1 run failed]"
# shellcheck disable=SC2016
env PATH="$dm_safe_dir/bin:$STUB_BIN:$PATH" DM_STATE_FILE="$dm_safe_dir/state2/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$dm_safe_dir/no-link" bash -c 'umask 077 && source "$1/install.sh" && disable_display_managers' \
  _ "$REPO_ROOT" >/dev/null 2>&1 || dm_safe_report+=" [state2 run failed]"
# shellcheck disable=SC2016
env PATH="$dm_safe_dir/bin:$STUB_BIN:$PATH" DM_STATE_FILE="$dm_safe_dir/state3/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$dm_safe_dir/no-link" bash -c 'umask 077 && source "$1/install.sh" && disable_display_managers' \
  _ "$REPO_ROOT" >/dev/null 2>&1 || dm_safe_report+=" [state3 run failed]"
# shellcheck disable=SC2016
dm_sym_idle="$(env PATH="$dm_safe_dir/bin:$STUB_BIN:$PATH" SYSTEMD_RUN_DIR="$dm_safe_dir" STUB_NONE_ENABLED=1 \
  DM_STATE_FILE="$dm_safe_dir/state4/disabled-display-managers" DISPLAY_MANAGER_LINK="$dm_safe_dir/no-link" \
  bash -c 'source "$1/install.sh" && display_manager_disabled=0 && disable_display_managers >/dev/null 2>&1 &&
    printf "%s" "$display_manager_disabled"' _ "$REPO_ROOT")" || dm_safe_report+=" [state4 idle failed]"
[[ "$(cat "$dm_safe_dir/victim_file")" == "victim.service" ]] || dm_safe_report+=" [victim_file modified]"
[[ -z "$(ls -A "$dm_safe_dir/target_dir")" ]] || dm_safe_report+=" [target_dir populated]"
for dm_check_state in "$dm_safe_dir/state1/disabled-display-managers" "$dm_safe_dir/state2/disabled-display-managers" "$dm_safe_dir/state3/disabled-display-managers"; do
  [[ -f "$dm_check_state" && ! -L "$dm_check_state" && "$(stat -c %a "$dm_check_state" 2>/dev/null)" == 644 ]] ||
    dm_safe_report+=" [$dm_check_state not 0644 regular]"
done
[[ "$(cat "$dm_safe_dir/state1/disabled-display-managers")" == $'sddm.service\nlightdm.service' ]] ||
  dm_safe_report+=" [state1 content=$(cat "$dm_safe_dir/state1/disabled-display-managers")]"
[[ "$(cat "$dm_safe_dir/state3/disabled-display-managers")" == $'gdm.service\nsddm.service\nlightdm.service' ]] ||
  dm_safe_report+=" [state3 missing-newline content=$(cat "$dm_safe_dir/state3/disabled-display-managers")]"
[[ "$dm_sym_idle" == 0 ]] || dm_safe_report+=" [symlink DM_STATE_FILE read as active: $dm_sym_idle]"
if [[ -z "$dm_safe_report" ]]; then
  pass "disable_display_managers keeps 0644 regular DM_STATE_FILE under umask 077, replaces symlinks, and separates unterminated lines"
else
  fail "DM_STATE_FILE safety:$dm_safe_report"
fi

# A display manager that is switched off again moves to the end of DM_STATE_FILE, because uninstall.sh starts with the last
# line. Each unit stands there once, a linked unit file keeps its target, and a repeated last line is not written again.
dm_record_order_case() (
  local dir="$TMP_DIR/dm_record_order" sddm out inode dm_env
  mkdir -p "$dir/bin" "$dir/etc" "$dir/units" "$dir/opt" || return 1
  printf '[Service]\nExecStart=/usr/bin/gdm\n' >"$dir/units/gdm.service"
  printf '[Service]\nExecStart=/usr/bin/sddm\n' >"$dir/opt/sddm.service"
  ln -s -- "$dir/opt/sddm.service" "$dir/etc/sddm.service"
  sddm="sddm.service"$'\t'"$dir/opt/sddm.service"
  printf '#!/bin/bash\nexec "$@"\n' >"$dir/bin/sudo"
  # Only the first enable works, as with the one display-manager.service of a real system.
  cat >"$dir/bin/systemctl" <<'EOF'
#!/bin/bash
etc="${SYSTEMD_UNIT_DIRS%%:*}" enabled="${DM_STATE_FILE%/*}/enabled"
case "$1" in
  is-enabled) echo enabled ;;
  disable) rm -f -- "$etc/$2" ;;
  link) ln -s -- "$3" "$etc/" ;;
  enable) [[ ! -e "$enabled" ]] && echo "$2" >"$enabled" ;;
esac
EOF
  chmod +x "$dir/bin/sudo" "$dir/bin/systemctl"
  dm_env=(PATH="$dir/bin:$PATH" DM_STATE_FILE="$dir/dm-state" SYSTEMD_UNIT_DIRS="$dir/etc:$dir/units"
    DISPLAY_MANAGER_LINK="$dir/etc/display-manager.service")
  # switch_off <unit> <expected line of the record>...
  switch_off() {
    # shellcheck disable=SC2016 # inner shell expands variables
    if ! out="$(env "${dm_env[@]}" bash -c 'source "$1/install.sh" && record_and_disable_unit "$2" 0' _ "$REPO_ROOT" "$1" 2>&1)" ||
      ! cmp -s -- "$dir/dm-state" <(printf '%s\n' "${@:2}"); then
      echo "$1: record [$(cat -- "$dir/dm-state")] output [$out]"
      return 1
    fi
  }
  switch_off sddm.service "$sddm" || return 1
  switch_off gdm.service "$sddm" gdm.service || return 1
  inode="$(stat -c %i -- "$dir/dm-state")"
  switch_off gdm.service "$sddm" gdm.service || return 1
  [[ "$(stat -c %i -- "$dir/dm-state")" == "$inode" ]] || { echo "an unchanged record was written again"; return 1; }
  switch_off sddm.service gdm.service "$sddm" || return 1
  # shellcheck disable=SC2016 # inner shell expands variables
  out="$(env "${dm_env[@]}" bash -c 'source "$1/uninstall.sh" && re_enabled=() failed=() && read_dm_records &&
    reenable_recorded_display_managers' _ "$REPO_ROOT" 2>&1)" || true
  [[ "$(cat -- "$dir/enabled")" == sddm.service ]] || { echo "uninstall enabled [$(cat -- "$dir/enabled")]: $out"; return 1; }
)
if dm_order_out="$(dm_record_order_case 2>&1)"; then
  pass "a display manager switched off again moves to the end of the record, and uninstall.sh enables it first"
else
  fail "display manager record order: $dm_order_out"
fi

choices_safe_dir="$TMP_DIR/choices_symlink_safety"
mkdir -p "$choices_safe_dir/home1/.local/state/lightxdm" "$choices_safe_dir/home2/.local/state" "$choices_safe_dir/real_state"
printf 'de=gnome\nno_packages=1\npackages=keepme\n' >"$choices_safe_dir/victim_choices"
ln -s "$choices_safe_dir/victim_choices" "$choices_safe_dir/home1/.local/state/lightxdm/install-choices"
ln -s "$choices_safe_dir/real_state" "$choices_safe_dir/home2/.local/state/lightxdm"
printf 'de=plasma\nno_packages=1\npackages=oldpkg\n' >"$choices_safe_dir/real_state/install-choices"
choices_safe_report=""
set +e
# shellcheck disable=SC2016
choices_sym_read="$(env HOME="$choices_safe_dir/home1" LOGIN_FILE="$choices_safe_dir/no_login" PAM_KEYRING_STATE="$choices_safe_dir/no_kr" \
  bash -c 'source "$1/install.sh" && saved_install_args' _ "$REPO_ROOT" 2>&1)"
choices_sym_rc=$?
# shellcheck disable=SC2016
choices_dir_read="$(env HOME="$choices_safe_dir/home2" LOGIN_FILE="$choices_safe_dir/no_login" PAM_KEYRING_STATE="$choices_safe_dir/no_kr" \
  bash -c 'source "$1/install.sh" && saved_install_args' _ "$REPO_ROOT" 2>&1)"
choices_dir_rc=$?
set -e
[[ $choices_sym_rc -eq 1 && "$choices_sym_read" == *"No saved install choices"* ]] ||
  choices_safe_report+=" [symlink install-choices was read: rc=$choices_sym_rc out=$choices_sym_read]"
# A symlinked state dir is named with its remedy, not taken for a missing record (which asks for an install).
[[ $choices_dir_rc -eq 1 && "$choices_dir_read" == "=> $choices_safe_dir/home2/.local/state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run." ]] ||
  choices_safe_report+=" [symlink state dir was read or not named: rc=$choices_dir_rc out=$choices_dir_read]"
# shellcheck disable=SC2016
choices_pkg_plan="$(env HOME="$choices_safe_dir/home1" STUB_PACMAN_MISSING="newpkg" \
  bash -c 'source "$1/install.sh" && update_package_plan newpkg' _ "$REPO_ROOT" 2>&1)"
[[ "$choices_pkg_plan" == "missing newpkg" ]] || choices_safe_report+=" [update_package_plan read symlink: $choices_pkg_plan]"
# shellcheck disable=SC2016
env HOME="$choices_safe_dir/home1" bash -c 'source "$1/install.sh" && save_install_choices i3 0 "" "" i3 xterm' _ "$REPO_ROOT" >/dev/null 2>&1
[[ -f "$choices_safe_dir/home1/.local/state/lightxdm/install-choices" &&
  ! -L "$choices_safe_dir/home1/.local/state/lightxdm/install-choices" ]] ||
  choices_safe_report+=" [install-choices symlink not replaced]"
[[ "$(cat "$choices_safe_dir/victim_choices")" == $'de=gnome\nno_packages=1\npackages=keepme' ]] ||
  choices_safe_report+=" [victim_choices modified: $(cat "$choices_safe_dir/victim_choices")]"
choices_dir_save_rc=0
# shellcheck disable=SC2016
choices_dir_warn="$(env HOME="$choices_safe_dir/home2" bash -c 'source "$1/install.sh" && save_install_choices i3 1' _ "$REPO_ROOT" 2>&1)" || choices_dir_save_rc=$?
[[ $choices_dir_save_rc -ne 0 && "$choices_dir_warn" == *"Could not save the install choices"* &&
  "$(cat "$choices_safe_dir/real_state/install-choices")" == $'de=plasma\nno_packages=1\npackages=oldpkg' ]] ||
  choices_safe_report+=" [symlink dir write was not refused: $choices_dir_warn]"
mkdir -p "$choices_safe_dir/home3/.local_target/state/lightxdm" "$choices_safe_dir/home3_cfg_target/autostart" \
  "$choices_safe_dir/xdg_target/lightxdm" "$choices_safe_dir/home4"
ln -s "$choices_safe_dir/home3/.local_target" "$choices_safe_dir/home3/.local"
ln -s "$choices_safe_dir/home3_cfg_target" "$choices_safe_dir/home3/.config"
ln -s "$choices_safe_dir/xdg_target" "$choices_safe_dir/home4_xdg_sym"
printf 'de=plasma\nno_packages=1\npackages=oldpkg\n' >"$choices_safe_dir/home3/.local_target/state/lightxdm/install-choices"
printf '%s  .xinitrc\n' "$(sha256sum <"$REPO_ROOT/dotfiles/.xinitrc-i3" | awk '{print $1}')" >"$choices_safe_dir/home3/.local_target/state/lightxdm/installed-dotfiles"
printf '#!/bin/sh\nexec i3\n' >"$choices_safe_dir/home3/.xinitrc"
set +e
# shellcheck disable=SC2016
choices_anc_read="$(env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" LOGIN_FILE="$choices_safe_dir/no_login" PAM_KEYRING_STATE="$choices_safe_dir/no_kr" \
  bash -c 'source "$1/install.sh" && saved_install_args' _ "$REPO_ROOT" 2>&1)"
choices_anc_rc=$?
# shellcheck disable=SC2016
choices_anc_warn="$(env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" bash -c 'source "$1/install.sh" && save_install_choices i3 1' _ "$REPO_ROOT" 2>&1)"
choices_anc_save_rc=$?
dot_anc_rc=0
# shellcheck disable=SC2016
env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" bash -c 'source "$1/install.sh" && record_dotfile "$HOME/.xinitrc"' _ "$REPO_ROOT" >/dev/null 2>&1 || dot_anc_rc=$?
# shellcheck disable=SC2016
xdg_sym_warn="$(env HOME="$choices_safe_dir/home4" XDG_STATE_HOME="$choices_safe_dir/home4_xdg_sym" \
  bash -c 'source "$1/install.sh" && save_install_choices i3 1' _ "$REPO_ROOT" 2>&1)"
xdg_sym_save_rc=$?
# shellcheck disable=SC2016
cfg_copy_warn="$(env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" \
  bash -c 'source "$1/install.sh" && copy_dotfile 0 644 "$1/dotfiles/lightxdm-gpg-agent-tty.desktop" "$HOME/.config/autostart/lightxdm-gpg-agent-tty.desktop"' _ "$REPO_ROOT" 2>&1)"
# shellcheck disable=SC2016
cfg_upd_warn="$(env -u XDG_STATE_HOME HOME="$choices_safe_dir/home3" \
  bash -c 'source "$1/install.sh" && UPDATE_RUN=1 copy_dotfile 0 644 "$1/dotfiles/lightxdm-gpg-agent-tty.desktop" "$HOME/.config/autostart/lightxdm-gpg-agent-tty.desktop"' _ "$REPO_ROOT" 2>&1)"
set -e
[[ $choices_anc_rc -eq 1 && "$choices_anc_read" == "=> $choices_safe_dir/home3/.local is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run." ]] ||
  choices_safe_report+=" [symlink ~/.local install-choices was read or not named: rc=$choices_anc_rc out=$choices_anc_read]"
[[ $choices_anc_save_rc -ne 0 && "$choices_anc_warn" == *"Could not save the install choices"* &&
  "$(cat "$choices_safe_dir/home3/.local_target/state/lightxdm/install-choices")" == $'de=plasma\nno_packages=1\npackages=oldpkg' ]] ||
  choices_safe_report+=" [symlink ~/.local write not refused: $choices_anc_warn]"
[[ $dot_anc_rc -ne 0 ]] || choices_safe_report+=" [record_dotfile followed symlink ~/.local]"
[[ $xdg_sym_save_rc -ne 0 && "$xdg_sym_warn" == *"Could not save the install choices"* && ! -e "$choices_safe_dir/xdg_target/lightxdm/install-choices" ]] ||
  choices_safe_report+=" [symlink XDG_STATE_HOME write not refused: $xdg_sym_warn]"
[[ "$cfg_copy_warn" == *"Refusing to modify"* && "$cfg_upd_warn" == *"Refusing to modify"* &&
  ! -e "$choices_safe_dir/home3_cfg_target/autostart/lightxdm-gpg-agent-tty.desktop" &&
  ! -e "$choices_safe_dir/home3_cfg_target/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.absent" &&
  ! -e "$choices_safe_dir/home3_cfg_target/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ]] ||
  choices_safe_report+=" [copy/update_dotfile wrote through symlinked ~/.config: copy=$cfg_copy_warn upd=$cfg_upd_warn]"
if [[ -z "$choices_safe_report" ]]; then
  pass "save_install_choices and --update helpers refuse symlinked state dirs and replace symlinked install-choices"
else
  fail "install-choices symlink safety:$choices_safe_report"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh unlinks a symlinked DM_STATE_FILE without enabling units from its target (unshare -r unavailable)"
else
  dm_u_sym_dir="$TMP_DIR/dm_uninstall_symlink"
  mkdir -p "$dm_u_sym_dir/home"
  printf 'sddm.service\n' >"$dm_u_sym_dir/victim"
  ln -s "$dm_u_sym_dir/victim" "$dm_u_sym_dir/dm-state"
  : >"$STUB_LOG"
  set +e
  dm_u_sym_out="$(env TARGET_HOME="$dm_u_sym_dir/home" LOGIN_FILE="$dm_u_sym_dir/login" \
    DM_STATE_FILE="$dm_u_sym_dir/dm-state" GNOME_SESSION_TYPE_DEST="$dm_u_sym_dir/gnome.conf" \
    OVERRIDE_DIR="$dm_u_sym_dir/getty.d" POLKIT_RULE="$dm_u_sym_dir/polkit" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  dm_u_sym_rc=$?
  set -e
  if [[ $dm_u_sym_rc -eq 0 && ! -e "$dm_u_sym_dir/dm-state" && ! -L "$dm_u_sym_dir/dm-state" &&
    "$(cat "$dm_u_sym_dir/victim")" == "sddm.service" ]] &&
    ! grep -Fq 'systemctl enable sddm.service' "$STUB_LOG"; then
    pass "uninstall.sh unlinks a symlinked DM_STATE_FILE without enabling units from its target"
  else
    fail "uninstall.sh symlinked DM_STATE_FILE (rc=$dm_u_sym_rc, log=$(cat "$STUB_LOG"), out=$dm_u_sym_out)"
  fi
fi

# Directory symlinks and PAM/Polkit backup symlinks never redirect file writes or overwrite /etc/pam.d/login.
dir_sym_case="$TMP_DIR/dir_and_pam_bak_symlinks"
mkdir -p "$dir_sym_case/vdir_pam" "$dir_sym_case/vdir_home" "$dir_sym_case/etc" "$dir_sym_case/home"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$dir_sym_case/login1"
cp -- "$dir_sym_case/login1" "$dir_sym_case/login2"
ln -s "$dir_sym_case/missing_pam_victim" "$dir_sym_case/login1.lightxdm.bak"
ln -s "$dir_sym_case/missing_gnome_victim" "$dir_sym_case/login2.lightxdm.bak"
ln -s "$dir_sym_case/vdir_pam" "$dir_sym_case/etc/pam-keyring"
ln -s "$dir_sym_case/vdir_pam" "$dir_sym_case/etc/pam-login-base"
ln -s "$dir_sym_case/vdir_pam" "$dir_sym_case/etc/gnome-session-type.conf"
ln -s "$dir_sym_case/vdir_home" "$dir_sym_case/home/.bash_profile"
dir_sym_report=""
# shellcheck disable=SC2016
env HOME="$dir_sym_case/home" LOGIN_FILE="$dir_sym_case/login1" \
  PAM_KEYRING_STATE="$dir_sym_case/etc/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$dir_sym_case/etc/pam-login-base" \
  bash -c 'source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=deadbeef &&
    configure_pam xfce && copy_dotfiles i3' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  dir_sym_report+=" [configure_pam/copy_dotfiles dir-symlink run failed]"
# shellcheck disable=SC2016
env HOME="$dir_sym_case/home" LOGIN_FILE="$dir_sym_case/login2" \
  GNOME_SESSION_TYPE_DEST="$dir_sym_case/etc/gnome-session-type.conf" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  dir_sym_report+=" [configure_gnome_session_type dangling-bak/dir-symlink run failed]"
printf '# user custom profile\n' >"$dir_sym_case/home/.bash_profile"
# A legacy profile has no checksum for the current template.
sed -i '/  \.bash_profile$/d' "$dir_sym_case/home/.local/state/lightxdm/installed-dotfiles"
ln -s "$dir_sym_case/vdir_home" "$dir_sym_case/home/.bash_profile.lightxdm-new"
# shellcheck disable=SC2016
env HOME="$dir_sym_case/home" bash -c 'source "$1/install.sh" && UPDATE_RUN=1 && copy_dotfiles i3' \
  _ "$REPO_ROOT" >/dev/null 2>&1 || dir_sym_report+=" [update_dotfile .lightxdm-new dir-symlink run failed]"
[[ ! -e "$dir_sym_case/missing_pam_victim" && ! -e "$dir_sym_case/missing_gnome_victim" ]] ||
  dir_sym_report+=" [dangling .lightxdm.bak target created]"
[[ -f "$dir_sym_case/login1.lightxdm.bak" && ! -L "$dir_sym_case/login1.lightxdm.bak" &&
  -f "$dir_sym_case/login2.lightxdm.bak" && ! -L "$dir_sym_case/login2.lightxdm.bak" ]] ||
  dir_sym_report+=" [.lightxdm.bak not replaced with regular file]"
[[ -z "$(ls -A "$dir_sym_case/vdir_pam")" && -z "$(ls -A "$dir_sym_case/vdir_home")" ]] ||
  dir_sym_report+=" [directory symlink target received files]"
for dir_sym_replaced in "$dir_sym_case/etc/pam-keyring" "$dir_sym_case/etc/pam-login-base" \
  "$dir_sym_case/etc/gnome-session-type.conf" "$dir_sym_case/home/.bash_profile.lightxdm-new"; do
  [[ -f "$dir_sym_replaced" && ! -L "$dir_sym_replaced" ]] ||
    dir_sym_report+=" [$dir_sym_replaced not regular file]"
done
printf '%s\n' '#%PAM-1.0' 'auth       [default=ignore]   pam_kwallet5.so' >"$dir_sym_case/login3"
printf 'foreign\n' >"$dir_sym_case/foreign_bak"
ln -s "$dir_sym_case/foreign_bak" "$dir_sym_case/login3.lightxde.bak.1751000000"
# shellcheck disable=SC2016
legacy_sym_cand="$(env LOGIN_FILE="$dir_sym_case/login3" bash -c 'source "$1/install.sh" && legacy_pam_backup_candidate' _ "$REPO_ROOT")"
[[ -z "$legacy_sym_cand" ]] || dir_sym_report+=" [legacy_pam_backup_candidate accepted symlink: $legacy_sym_cand]"
if [[ -z "$dir_sym_report" ]]; then
  pass "install.sh replaces directory symlinks via install -T and refuses symlinked PAM backups"
else
  fail "directory and PAM-backup symlink safety:$dir_sym_report"
fi

# Symlinked /etc/lightxdm parent directories are refused across all install.sh state/config write helpers.
state_dir_sym_case="$TMP_DIR/state_dir_symlink"
mkdir -p "$state_dir_sym_case/target" "$state_dir_sym_case/etc" "$state_dir_sym_case/bin" "$state_dir_sym_case/getty.d"
chmod 700 "$state_dir_sym_case/target"
ln -s "$state_dir_sym_case/target" "$state_dir_sym_case/etc/lightxdm"
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$state_dir_sym_case/login"
cp -- "$state_dir_sym_case/login" "$state_dir_sym_case/login.orig"
cat >"$state_dir_sym_case/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  list-unit-files) printf 'sddm.service enabled\n' ;;
  is-enabled) [[ "${2:-}" == "sddm.service" ]] && { echo enabled; exit 0; }; echo disabled; exit 1 ;;
  disable) echo "unexpected disable $*" >>"${STATE_DIR_SYM_LOG:?}"; exit 1 ;;
esac
EOF
cat >"$state_dir_sym_case/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${STATE_DIR_SYM_LOG:?}"
if [[ -n "${LOCKED_ETC_DIR:-}" && -d "$LOCKED_ETC_DIR" ]]; then
  chmod 700 -- "$LOCKED_ETC_DIR"
fi
"$@"
rc=$?
if [[ -n "${LOCKED_ETC_DIR:-}" && -d "$LOCKED_ETC_DIR" ]]; then
  chmod 600 -- "$LOCKED_ETC_DIR"
fi
exit "$rc"
EOF
chmod +x "$state_dir_sym_case/bin/systemctl" "$state_dir_sym_case/bin/sudo"

state_dir_sym_report=""
state_sym_log="$state_dir_sym_case/ops.log"
: >"$state_sym_log"
set +e
# shellcheck disable=SC2016
out_pam_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  LOGIN_FILE="$state_dir_sym_case/login" \
  PAM_KEYRING_STATE="$state_dir_sym_case/etc/lightxdm/pam-keyring" \
  PAM_LOGIN_BASE_STATE="$state_dir_sym_case/etc/lightxdm/pam-login-base" \
  AUTOLOGIN_DROPIN_DIR="$state_dir_sym_case/getty.d" \
  bash -c 'source "$1/install.sh" && configure_pam xfce' _ "$REPO_ROOT" 2>&1)"
rc_pam_dir_sym=$?
# shellcheck disable=SC2016
out_gnome_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  LOGIN_FILE="$state_dir_sym_case/login" \
  GNOME_SESSION_TYPE_DEST="$state_dir_sym_case/etc/lightxdm/gnome-session-type.conf" \
  PAM_LOGIN_BASE_STATE="$state_dir_sym_case/etc/lightxdm/pam-login-base" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)"
rc_gnome_dir_sym=$?
# shellcheck disable=SC2016
out_base_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  PAM_LOGIN_BASE_STATE="$state_dir_sym_case/etc/lightxdm/pam-login-base" \
  bash -c 'source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=deadbeef && record_login_base' _ "$REPO_ROOT" 2>&1)"
rc_base_dir_sym=$?
# shellcheck disable=SC2016
out_dm_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  DM_STATE_FILE="$state_dir_sym_case/etc/lightxdm/disabled-display-managers" \
  DISPLAY_MANAGER_LINK="$state_dir_sym_case/no-dm-link" \
  bash -c 'source "$1/install.sh" && disable_display_managers 0' _ "$REPO_ROOT" 2>&1)"
rc_dm_dir_sym=$?
# shellcheck disable=SC2016
out_rec_dir_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  DM_STATE_FILE="$state_dir_sym_case/etc/lightxdm/disabled-display-managers" \
  bash -c 'source "$1/install.sh" && record_and_disable_unit sddm.service 0' _ "$REPO_ROOT" 2>&1)"
rc_rec_dir_sym=$?
set -e

printf 'keep\n' >"$state_dir_sym_case/target/gnome-session-type.conf"
set +e
# shellcheck disable=SC2016
out_gnome_rm_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  LOGIN_FILE="$state_dir_sym_case/login" \
  GNOME_SESSION_TYPE_DEST="$state_dir_sym_case/etc/lightxdm/gnome-session-type.conf" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type xfce tester' _ "$REPO_ROOT" 2>&1)"
rc_gnome_rm_sym=$?
set -e
[[ -f "$state_dir_sym_case/target/gnome-session-type.conf" &&
  "$(cat "$state_dir_sym_case/target/gnome-session-type.conf")" == "keep" ]] ||
  state_dir_sym_report+=" [non-gnome rm deleted through symlink dir]"
rm -f -- "$state_dir_sym_case/target/gnome-session-type.conf"

if [[ $rc_pam_dir_sym -eq 0 || "$out_pam_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [configure_pam allowed symlink dir: rc=$rc_pam_dir_sym out=$out_pam_dir_sym]"
fi
if [[ $rc_gnome_dir_sym -eq 0 || "$out_gnome_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [configure_gnome_session_type allowed symlink dir: rc=$rc_gnome_dir_sym out=$out_gnome_dir_sym]"
fi
if [[ $rc_base_dir_sym -eq 0 || "$out_base_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [record_login_base allowed symlink dir: rc=$rc_base_dir_sym out=$out_base_dir_sym]"
fi
if [[ $rc_dm_dir_sym -eq 0 || "$out_dm_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [disable_display_managers allowed symlink dir: rc=$rc_dm_dir_sym out=$out_dm_dir_sym]"
fi
if [[ $rc_rec_dir_sym -eq 0 || "$out_rec_dir_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [record_and_disable_unit allowed symlink dir: rc=$rc_rec_dir_sym out=$out_rec_dir_sym]"
fi
if [[ $rc_gnome_rm_sym -eq 0 || "$out_gnome_rm_sym" != *"is a symlink"* ]]; then
  state_dir_sym_report+=" [configure_gnome_session_type non-gnome rm allowed symlink dir: rc=$rc_gnome_rm_sym out=$out_gnome_rm_sym]"
fi
cmp -s "$state_dir_sym_case/login" "$state_dir_sym_case/login.orig" &&
  [[ ! -e "$state_dir_sym_case/login.lightxdm.bak" ]] ||
  state_dir_sym_report+=" [LOGIN_FILE or backup modified on symlinked state dir]"
[[ "$(stat -c %a -- "$state_dir_sym_case/target")" == 700 && -z "$(ls -A "$state_dir_sym_case/target")" ]] ||
  state_dir_sym_report+=" [symlink target modified or chmodded]"
[[ ! -s "$state_sym_log" ]] ||
  state_dir_sym_report+=" [unexpected sudo/systemctl ops: $(cat "$state_sym_log")]"

# Unsearchable parent directory also checks symlink via sudo test -L cleanly.
mkdir -p "$state_dir_sym_case/locked_etc"
ln -s "$state_dir_sym_case/target" "$state_dir_sym_case/locked_etc/lightxdm"
chmod 600 "$state_dir_sym_case/locked_etc"
set +e
# shellcheck disable=SC2016
out_locked_sym="$(env PATH="$state_dir_sym_case/bin:$STUB_BIN:$PATH" STATE_DIR_SYM_LOG="$state_sym_log" \
  LOCKED_ETC_DIR="$state_dir_sym_case/locked_etc" \
  PAM_LOGIN_BASE_STATE="$state_dir_sym_case/locked_etc/lightxdm/pam-login-base" \
  bash -c 'source "$1/install.sh" && UPDATE_RESTORE_PAM=1 && UPDATE_LOGIN_SUM=deadbeef && record_login_base' _ "$REPO_ROOT" 2>&1)"
rc_locked_sym=$?
set -e
chmod 755 "$state_dir_sym_case/locked_etc"
if [[ $rc_locked_sym -eq 0 || "$out_locked_sym" != *"is a symlink"* || -n "$(ls -A "$state_dir_sym_case/target")" ]]; then
  state_dir_sym_report+=" [locked parent dir allowed symlink: rc=$rc_locked_sym out=$out_locked_sym]"
fi

if [[ -z "$state_dir_sym_report" ]]; then
  pass "install.sh write helpers refuse symlinked /etc/lightxdm parent directories without chmodding or writing targets"
else
  fail "symlinked state parent dir check:$state_dir_sym_report"
fi

# Put one configured record at a time behind a directory link. Include a nested
# display-manager record so checking only its immediate directory cannot pass.
uninstall_state_dir_case() (
  local run="$1" dir="$TMP_DIR/uninstall-state-$1" mode setting out before
  local link="$dir/linked" target="$dir/target" uid=$((EUID == 0 ? 1000 : EUID))
  local runner=() flags=() args settings
  case "$run" in
    live) runner=(unshare -r); uid=1000 ;;
    text) flags=(--dry-run) ;;
    json) flags=(--dry-run --json) ;;
  esac
  mkdir -p "$dir/home" "$dir/state" "$target/services"
  ln -s "$target" "$link"
  printf '%s\n' "$uid" >"$dir/state/owner-uid"
  cp "$dir/state/owner-uid" "$target/owner-uid"
  printf '#%%PAM-1.0\n' >"$dir/login.lightxdm.bak"
  cp "$dir/login.lightxdm.bak" "$dir/login"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$dir/login"
  printf 'gnome\n' >"$target/pam-keyring"
  printf 'base\n' >"$target/pam-login-base"
  printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$target/gnome.conf"
  printf 'sddm.service\n' >"$target/services/disabled-display-managers"
  local files=("$dir/login" "$dir/login.lightxdm.bak" "$dir/state/owner-uid" "$target/owner-uid"
    "$target/pam-keyring" "$target/pam-login-base" "$target/gnome.conf" "$target/services/disabled-display-managers")
  before="$(sha256sum -- "${files[@]}")" || return 1
  local fixture=(env HOME="$dir/home" TARGET_HOME="$dir/home" MACHINE_OWNER_FILE="$dir/state/owner-uid"
    LOGIN_FILE="$dir/login" PAM_KEYRING_STATE="$dir/state/pam-keyring" PAM_LOGIN_BASE_STATE="$dir/state/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$dir/state/gnome.conf" DM_STATE_FILE="$dir/state/disabled-display-managers"
    OVERRIDE_DIR="$dir/getty.d" POLKIT_RULE="$dir/polkit" DISPLAY_MANAGER_LINK="$dir/display-manager.service" STUB_LOG="$dir/ops")
  for mode in full keyring-only; do
    args=("${flags[@]}")
    settings=("PAM_KEYRING_STATE=$link/pam-keyring" "MACHINE_OWNER_FILE=$link/owner-uid")
    if [[ "$mode" == full ]]; then
      settings+=("DM_STATE_FILE=$link/services/disabled-display-managers" "GNOME_SESSION_TYPE_DEST=$link/gnome.conf"
        "PAM_LOGIN_BASE_STATE=$link/pam-login-base")
    else
      args+=(--keyring-only)
    fi
    for setting in "${settings[@]}"; do
      if out="$("${fixture[@]}" "$setting" "${runner[@]}" bash "$REPO_ROOT/uninstall.sh" "${args[@]}" 2>&1)" ||
        [[ "$out" != *"$link is a symlink"* || "$out" == *"sddm.service"* || -s "$dir/ops" ||
          "$(sha256sum -- "${files[@]}" 2>/dev/null)" != "$before" ]]; then
        echo "$mode with $setting: $out"
        return 1
      fi
    done
  done
  # A separately configured display-manager record does not participate in keyring-only removal.
  "${fixture[@]}" "DM_STATE_FILE=$link/services/disabled-display-managers" "${runner[@]}" bash "$REPO_ROOT/uninstall.sh" --keyring-only "${flags[@]}" &&
    [[ "$(<"$target/services/disabled-display-managers")" == sddm.service && ! -s "$dir/ops" ]]
)
for uninstall_state_run in text json live; do
  if [[ "$uninstall_state_run" == live && $can_unshare -eq 0 ]]; then
    skip "live uninstall with linked system state directories (unshare -r unavailable)"
  elif output="$(uninstall_state_dir_case "$uninstall_state_run" 2>&1)"; then
    pass "uninstall refuses linked system state directories before PAM and service rollback ($uninstall_state_run)"
  else
    fail "uninstall with linked system state directories ($uninstall_state_run, output=$output)"
  fi
done

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh ignores symlinked PAM backups and restores Polkit backup with mv -T (unshare -r unavailable)"
else
  u_sym_bak="$TMP_DIR/uninstall_pam_polkit_sym"
  u_sym_real_mv="$(command -v mv)"
  mkdir -p "$u_sym_bak/home" "$u_sym_bak/vdir" "$u_sym_bak/shim"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' >"$u_sym_bak/login"
  printf 'poison\n' >"$u_sym_bak/poison"
  ln -s "$u_sym_bak/poison" "$u_sym_bak/login.lightxdm.bak"
  ln -s "$u_sym_bak/poison" "$u_sym_bak/login.lightxde.bak.1751000000"
  printf '// original polkit\n' >"$u_sym_bak/polkit.rules.lightxdm.bak"
  cp -- "$REPO_ROOT/polkit/49-nopasswd.rules" "$u_sym_bak/polkit.rules"
  cat >"$u_sym_bak/shim/mv" <<SHIM
#!/bin/bash
last="\${!#}"
if [[ "\$last" == "$u_sym_bak/polkit.rules" ]]; then
  rm -f -- "\$last"
  ln -s "$u_sym_bak/vdir" "\$last"
fi
exec "$u_sym_real_mv" "\$@"
SHIM
  chmod +x "$u_sym_bak/shim/mv"
  set +e
  u_sym_out="$(env PATH="$u_sym_bak/shim:$PATH" TARGET_HOME="$u_sym_bak/home" LOGIN_FILE="$u_sym_bak/login" \
    DM_STATE_FILE="$u_sym_bak/dm" GNOME_SESSION_TYPE_DEST="$u_sym_bak/gnome.conf" \
    PAM_KEYRING_STATE="$u_sym_bak/pam-keyring" PAM_LOGIN_BASE_STATE="$u_sym_bak/pam-login-base" \
    OVERRIDE_DIR="$u_sym_bak/getty.d" POLKIT_RULE="$u_sym_bak/polkit.rules" \
    unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  u_sym_rc=$?
  set -e
  if [[ $u_sym_rc -eq 0 && "$(cat "$u_sym_bak/login")" != "poison" &&
    -z "$(ls -A "$u_sym_bak/vdir")" && -f "$u_sym_bak/polkit.rules" && ! -L "$u_sym_bak/polkit.rules" &&
    "$(cat "$u_sym_bak/polkit.rules")" == "// original polkit" ]]; then
    pass "uninstall.sh ignores symlinked PAM backups and restores Polkit backup with mv -T"
  else
    fail "uninstall.sh PAM/Polkit symlink safety (rc=$u_sym_rc, login=$(cat "$u_sym_bak/login"), out=$u_sym_out)"
  fi
fi

# PAM backup permission preservation under strict root umask and unreadable PAM/backup handling.
pam_perm_case="$TMP_DIR/pam_perm_case"
mkdir -p "$pam_perm_case/bin" "$pam_perm_case/etc" "$pam_perm_case/home/.local/state/lightxdm" "$pam_perm_case/getty.d"
cat >"$pam_perm_case/bin/sudo" <<'EOF'
#!/usr/bin/env bash
umask 077
declare -A saved_modes=()
if [[ -n "${PAM_PRIV_DIR:-}" && -d "$PAM_PRIV_DIR" ]]; then
  for f in "$PAM_PRIV_DIR"/*; do
    if [[ -f "$f" && ! -L "$f" ]]; then
      saved_modes["$f"]="$(stat -c %a -- "$f")"
      chmod u+rw -- "$f"
    fi
  done
fi
"$@"
rc=$?
for f in "${!saved_modes[@]}"; do
  if [[ -f "$f" && ! -L "$f" && "${saved_modes[$f]}" == 0 ]]; then
    chmod 000 -- "$f"
  fi
done
exit "$rc"
EOF
cat >"$pam_perm_case/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && -n "${2:-}" ]]; then
  printf '%s:x:1000:1000::/home/%s:/bin/bash\n' "$2" "$2"
  exit 0
fi
exit 2
EOF
chmod +x "$pam_perm_case/bin/sudo" "$pam_perm_case/bin/getent"
pam_perm_report=""

# 1. cp -p preserves 0644 on PAM backups under root umask 077 (both configure_pam and configure_gnome_session_type).
printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pam_perm_case/etc/login_pam"
chmod 644 "$pam_perm_case/etc/login_pam"
# shellcheck disable=SC2016
env PATH="$pam_perm_case/bin:$STUB_BIN:$PATH" LOGIN_FILE="$pam_perm_case/etc/login_pam" \
  PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" \
  AUTOLOGIN_DROPIN_DIR="$pam_perm_case/getty.d" \
  bash -c 'source "$1/install.sh" && configure_pam xfce' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  pam_perm_report+=" [configure_pam under umask 077 failed]"
[[ "$(stat -c %a -- "$pam_perm_case/etc/login_pam.lightxdm.bak" 2>/dev/null)" == 644 ]] ||
  pam_perm_report+=" [configure_pam backup mode=$(stat -c %a -- "$pam_perm_case/etc/login_pam.lightxdm.bak" 2>/dev/null)]"

printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pam_perm_case/etc/login_gnome"
chmod 644 "$pam_perm_case/etc/login_gnome"
# shellcheck disable=SC2016
env PATH="$pam_perm_case/bin:$STUB_BIN:$PATH" LOGIN_FILE="$pam_perm_case/etc/login_gnome" \
  GNOME_SESSION_TYPE_DEST="$pam_perm_case/etc/gnome-session-type.conf" PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" \
  bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" >/dev/null 2>&1 ||
  pam_perm_report+=" [configure_gnome_session_type under umask 077 failed]"
[[ "$(stat -c %a -- "$pam_perm_case/etc/login_gnome.lightxdm.bak" 2>/dev/null)" == 644 ]] ||
  pam_perm_report+=" [configure_gnome_session_type backup mode=$(stat -c %a -- "$pam_perm_case/etc/login_gnome.lightxdm.bak" 2>/dev/null)]"

if [[ $can_unshare -eq 1 ]]; then
  rm -f -- "$pam_perm_case/etc/login_pam"
  # shellcheck disable=SC2016
  unshare -r bash -c 'umask 077 && TARGET_HOME="$1/home" LOGIN_FILE="$1/etc/login_pam" DM_STATE_FILE="$1/etc/dm" GNOME_SESSION_TYPE_DEST="$1/etc/gnome.conf" OVERRIDE_DIR="$1/getty.d" POLKIT_RULE="$1/etc/polkit.rules" bash "$2/uninstall.sh" --keyring-only' _ "$pam_perm_case" "$REPO_ROOT" >/dev/null 2>&1 ||
    pam_perm_report+=" [uninstall.sh restore under umask 077 failed]"
  [[ "$(stat -c %a -- "$pam_perm_case/etc/login_pam" 2>/dev/null)" == 644 ]] ||
    pam_perm_report+=" [uninstall.sh restored login mode=$(stat -c %a -- "$pam_perm_case/etc/login_pam" 2>/dev/null)]"
fi

if [[ $EUID -ne 0 ]]; then
  # 2. Unreadable backup does not delete pre-install keyring lines on desktop switch, and unreadable legacy backup previews unknown.
  mkdir -p "$pam_perm_case/priv"
  write_stock_login "$pam_perm_case/priv/login.lightxdm.bak"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$pam_perm_case/priv/login.lightxdm.bak"
  cp "$pam_perm_case/priv/login.lightxdm.bak" "$pam_perm_case/priv/login"
  printf '%s\n' "$PAM_GNOME_KEYRING_SESSION" >>"$pam_perm_case/priv/login"
  chmod 000 "$pam_perm_case/priv/login.lightxdm.bak"
  # shellcheck disable=SC2016
  env PAM_PRIV_DIR="$pam_perm_case/priv" PATH="$pam_perm_case/bin:$STUB_BIN:$PATH" LOGIN_FILE="$pam_perm_case/priv/login" \
    PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" \
    AUTOLOGIN_DROPIN_DIR="$pam_perm_case/getty.d" \
    bash -c 'source "$1/install.sh" && check_install_login_paths plasma 0 "" tester && configure_pam plasma' _ "$REPO_ROOT" >/dev/null 2>&1 ||
    pam_perm_report+=" [configure_pam switch with 000 backup failed]"
  if ! grep -Fxq 'auth       [default=ignore]   pam_gnome_keyring.so' "$pam_perm_case/priv/login" ||
    grep -Fxq 'session    optional   pam_gnome_keyring.so auto_start' "$pam_perm_case/priv/login"; then
    pam_perm_report+=" [unreadable backup lost pre-install line or kept lightXDM line: $(cat "$pam_perm_case/priv/login")]"
  fi
  chmod 644 "$pam_perm_case/priv/login.lightxdm.bak"

  mkdir -p "$pam_perm_case/leg"
  write_stock_login "$pam_perm_case/leg/login.lightxde.bak.1751000000"
  cp "$pam_perm_case/leg/login.lightxde.bak.1751000000" "$pam_perm_case/leg/login"
  printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$pam_perm_case/leg/login"
  chmod 000 "$pam_perm_case/leg/login.lightxde.bak.1751000000"
  # shellcheck disable=SC2016
  leg_prev_out="$(env LOGIN_FILE="$pam_perm_case/leg/login" PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" \
    bash -c 'source "$1/install.sh" && configure_pam plasma 1' _ "$REPO_ROOT" 2>&1)"
  chmod 644 "$pam_perm_case/leg/login.lightxde.bak.1751000000"
  if [[ "$leg_prev_out" != *'  removals: unknown (needs root)'* || "$leg_prev_out" != *'  additions: unknown (needs root)'* ||
    "$leg_prev_out" == *'already configured'* || "$leg_prev_out" == *'Permission denied'* ]]; then
    pam_perm_report+=" [unreadable legacy backup preview: $leg_prev_out]"
  fi

  # 3. Real configure_pam and configure_gnome_session_type work on an unreadable (000) LOGIN_FILE via sudo.
  mkdir -p "$pam_perm_case/priv_login"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$pam_perm_case/priv_login/login"
  chmod 000 "$pam_perm_case/priv_login/login"
  # shellcheck disable=SC2016
  priv_real_out="$(env PAM_PRIV_DIR="$pam_perm_case/priv_login" PATH="$pam_perm_case/bin:$STUB_BIN:$PATH" \
    LOGIN_FILE="$pam_perm_case/priv_login/login" GNOME_SESSION_TYPE_DEST="$pam_perm_case/etc/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" \
    AUTOLOGIN_DROPIN_DIR="$pam_perm_case/getty.d" \
    bash -c 'source "$1/install.sh" && check_install_login_paths gnome 0 "" tester && configure_pam gnome && configure_gnome_session_type gnome tester' _ "$REPO_ROOT" 2>&1)" ||
    pam_perm_report+=" [real PAM helpers on 000 login failed: $priv_real_out]"
  chmod 644 "$pam_perm_case/priv_login/login" "$pam_perm_case/priv_login/login.lightxdm.bak" 2>/dev/null || true
  if [[ "$priv_real_out" == *'Permission denied'* ]] ||
    ! grep -Fxq 'auth       [default=ignore]   pam_gnome_keyring.so' "$pam_perm_case/priv_login/login" ||
    ! grep -Fxq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$pam_perm_case/priv_login/login"; then
    pam_perm_report+=" [real PAM helpers on 000 login content/stderr: $priv_real_out]"
  fi

  # 4. --update --dry-run with unreadable LOGIN_FILE reports unknown without Permission denied or false hand-edit notices.
  printf 'de=gnome\nno_packages=1\n' >"$pam_perm_case/home/.local/state/lightxdm/install-choices"
  printf 'gnome\n' >"$pam_perm_case/etc/pam-keyring"
  chmod 000 "$pam_perm_case/priv_login/login"
  : >"$STUB_LOG"
  set +e
  upd_unread_out="$(env HOME="$pam_perm_case/home" USER=tester PATH="$dr_bin:$PATH" \
    LOGIN_FILE="$pam_perm_case/priv_login/login" PAM_KEYRING_STATE="$pam_perm_case/etc/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_perm_case/etc/pam-base" DM_STATE_FILE="$pam_perm_case/etc/dm" \
    DISPLAY_MANAGER_LINK="$pam_perm_case/etc/display-manager.service" \
    GNOME_SESSION_TYPE_DEST="$pam_perm_case/etc/gnome-session-type.conf" \
    bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
  upd_unread_rc=$?
  set -e
  if [[ $upd_unread_rc -ne 0 || "$upd_unread_out" != *$'PAM keyring: '"$pam_perm_case/priv_login/login"$'\n  unknown (needs root)'* ||
    "$upd_unread_out" != *$'GNOME session type: '"$pam_perm_case/priv_login/login"$'\n  existing block: unknown (needs root)'* ||
    "$upd_unread_out" == *'Permission denied'* || "$upd_unread_out" == *'has your own edits'* ]] ||
    grep -q '^sudo ' "$STUB_LOG"; then
    pam_perm_report+=" [--update --dry-run unreadable login: rc=$upd_unread_rc, out=$upd_unread_out]"
  fi

  # 5. enable-autologin.sh --status with unreadable LOGIN_FILE prints Note: cannot read without Permission denied.
  # shellcheck disable=SC2016
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin tester --noclear %%I $TERM\n' >"$pam_perm_case/getty.d/lightxdm-autologin.conf"
  set +e
  al_unread_out="$(env PATH="$pam_perm_case/bin:$PATH" OVERRIDE_DIR="$pam_perm_case/getty.d" LOGIN_FILE="$pam_perm_case/priv_login/login" \
    bash "$REPO_ROOT/enable-autologin.sh" --status 2>&1)"
  al_unread_rc=$?
  set -e
  chmod 644 "$pam_perm_case/priv_login/login"
  if [[ $al_unread_rc -ne 0 || "$al_unread_out" != *"enabled for tester"* ||
    "$al_unread_out" != *"Note: cannot read $pam_perm_case/priv_login/login; for an exact result, run: sudo $CMD_AUTOLOGIN --status"* ||
    "$al_unread_out" == *'Permission denied'* || "$al_unread_out" == *"autologin account"* ]]; then
    pam_perm_report+=" [enable-autologin --status unreadable login: rc=$al_unread_rc, out=$al_unread_out]"
  fi
fi

if [[ -z "$pam_perm_report" ]]; then
  pass "PAM helpers preserve backup permissions under strict umask and handle unreadable PAM or backup files cleanly"
else
  fail "PAM backup permissions and unreadable file handling:$pam_perm_report"
fi

# saved_install_args without pam-keyring detects removed/commented auth lines and ignores foreign backends on built-in desktops.
norec_case="$TMP_DIR/saved_args_norec"
mkdir -p "$norec_case/home/.local/state/lightxdm" "$norec_case/home/.config/lightxdm"
printf '#!/bin/sh\nexec dwm\n' >"$norec_case/home/.config/lightxdm/.xinitrc-custom"
norec_login="$norec_case/login"
norec_missing_rec="$norec_case/no-pam-keyring"
norec_base="$norec_case/no-pam-base"
norec_report=""

norec_run() {
  env -u SHELLOPTS -u SUDO_USER HOME="$norec_case/home" LOGIN_FILE="$norec_login" \
    PAM_KEYRING_STATE="$norec_missing_rec" PAM_LOGIN_BASE_STATE="$norec_base" \
    bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1
}

# 1. Auth removed or commented out while session remains (without pam-keyring) warns and passes --no-keyring.
printf 'de=i3\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
for auth_edit in removed commented; do
  printf '%s\n' '#%PAM-1.0' >"$norec_login"
  [[ "$auth_edit" != commented ]] || printf '#%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$norec_login"
  printf '%s\n' "$PAM_GNOME_KEYRING_SESSION" >>"$norec_login"
  set +e
  norec_out="$(norec_run)"
  norec_rc=$?
  set -e
  if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de i3 --no-packages --no-keyring --dry-run"* ||
    "$norec_out" != *"of lightXDM's gnome keyring lines are not in $norec_login (removed or commented out), which has your own edits"* ]]; then
    norec_report+=" [i3 auth $auth_edit no record: rc=$norec_rc, out=$norec_out]"
  fi
done

# 2. Plasma without pam-keyring is not shadowed by foreign pam_gnome_keyring.so lines when kwallet was edited or omitted.
printf 'de=plasma\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" "$PAM_KWALLET_AUTH" >"$norec_login"
set +e
norec_out="$(norec_run)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de plasma --no-packages --no-keyring --dry-run"* ||
  "$norec_out" != *"of lightXDM's kwallet keyring lines are not in $norec_login (removed or commented out), which has your own edits"* ]]; then
  norec_report+=" [plasma partial kwallet with foreign gnome: rc=$norec_rc, out=$norec_out]"
fi

printf '%s\n' '#%PAM-1.0' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$norec_login"
printf '%s\n' 'auth optional pam_kwallet5.so.disabled' >>"$norec_login"
set +e
norec_out="$(norec_run)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de plasma --no-packages --no-keyring --dry-run"* ||
  "$norec_out" == *"has your own edits"* ]]; then
  norec_report+=" [plasma no kwallet with foreign gnome: rc=$norec_rc, out=$norec_out]"
fi

# 3. xfce without pam-keyring ignores foreign pam_kwallet5.so lines instead of enabling gnome keyring.
printf 'de=xfce\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
printf '%s\n' '#%PAM-1.0' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >"$norec_login"
set +e
norec_out="$(norec_run)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de xfce --no-packages --no-keyring --dry-run"* ||
  "$norec_out" == *"has your own edits"* ]]; then
  norec_report+=" [xfce no gnome with foreign kwallet: rc=$norec_rc, out=$norec_out]"
fi

# 4. Built-in plasma ignores mismatched pam-keyring=gnome, detects canonical partial kwallet, and custom --keyring stays intact.
printf 'de=plasma\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
printf 'gnome\n' >"$norec_case/mismatch-pam-keyring"
printf '%s\n' '#%PAM-1.0' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >"$norec_login"
set +e
norec_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$norec_case/home" LOGIN_FILE="$norec_login" \
  PAM_KEYRING_STATE="$norec_case/mismatch-pam-keyring" PAM_LOGIN_BASE_STATE="$norec_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de plasma --no-packages --no-keyring --dry-run"* ||
  "$norec_out" != *"ignoring mismatched keyring record"* ||
  "$norec_out" == *"gnome keyring lines are not in"* ]]; then
  norec_report+=" [plasma mismatch gnome record with foreign lines: rc=$norec_rc, out=$norec_out]"
fi

printf '%s\n' '#%PAM-1.0' "$PAM_KWALLET_AUTH" >"$norec_login"
set +e
norec_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$norec_case/home" LOGIN_FILE="$norec_login" \
  PAM_KEYRING_STATE="$norec_case/mismatch-pam-keyring" PAM_LOGIN_BASE_STATE="$norec_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de plasma --no-packages --no-keyring --dry-run"* ||
  "$norec_out" != *"lightXDM's kwallet keyring lines are not in"* ||
  "$norec_out" != *"--pam-only --de plasma"* ]]; then
  norec_report+=" [plasma mismatch gnome record with partial kwallet: rc=$norec_rc, out=$norec_out]"
fi

printf 'de=custom\nno_packages=1\n' >"$norec_case/home/.local/state/lightxdm/install-choices"
printf 'kwallet\n' >"$norec_case/mismatch-pam-keyring"
printf '%s\n' '#%PAM-1.0' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >"$norec_login"
set +e
norec_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$norec_case/home" LOGIN_FILE="$norec_login" \
  PAM_KEYRING_STATE="$norec_case/mismatch-pam-keyring" PAM_LOGIN_BASE_STATE="$norec_base" \
  bash "$REPO_ROOT/install.sh" --update --dry-run 2>&1)"
norec_rc=$?
set -e
if [[ $norec_rc -ne 0 || "$norec_out" != *"Updating with the saved choices: --de custom --no-packages --keyring kwallet --dry-run"* ]]; then
  norec_report+=" [custom preserves kwallet on --update: rc=$norec_rc, out=$norec_out]"
fi

if [[ -z "$norec_report" ]]; then
  pass "saved_install_args without pam-keyring detects auth-line edits and scopes built-in desktops to their own backend"
else
  fail "saved_install_args without pam-keyring:$norec_report"
fi

# install.sh --update handles unreadable PAM, backup, and state files across real and --dry-run paths.
upd_priv_report=""
if [[ $EUID -ne 0 ]]; then
  upd_priv="$TMP_DIR/upd_priv"
  mkdir -p "$upd_priv/bin" "$upd_priv/root/pam.d" "$upd_priv/root/state" "$upd_priv/home/.local/state/lightxdm" "$upd_priv/home/.config/lightxdm" "$upd_priv/getty.d"
  printf '#!/bin/sh\nexec dwm\n' >"$upd_priv/home/.config/lightxdm/.xinitrc-custom"
  chmod 755 "$upd_priv/home/.config/lightxdm/.xinitrc-custom"
  cat >"$upd_priv/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${UPD_PRIV_SUDO_LOG:-/dev/null}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
declare -A dir_modes=() file_modes=() file_inodes=()
if [[ -n "${UPD_PRIV_ROOT:-}" && -d "$UPD_PRIV_ROOT" ]]; then
  exec 9>"$UPD_PRIV_ROOT/.stub.lock"
  flock 9
  for d in "$UPD_PRIV_ROOT"/*; do
    if [[ -d "$d" && ! -L "$d" && "$(stat -c %a -- "$d")" == 600 ]]; then
      dir_modes["$d"]=600
      chmod 700 -- "$d"
    fi
  done
  for f in "$UPD_PRIV_ROOT"/*/*; do
    if [[ -f "$f" && ! -L "$f" && "$(stat -c %a -- "$f")" == 0 ]]; then
      file_modes["$f"]=0
      file_inodes["$f"]="$(stat -c %i -- "$f")"
      chmod 600 -- "$f"
    fi
  done
fi
"$@" 9>&-
rc=$?
for f in "${!file_modes[@]}"; do
  if [[ -f "$f" && ! -L "$f" &&
    "$(stat -c %i -- "$f")" == "${file_inodes[$f]}" &&
    "$(stat -c %a -- "$f")" == 600 ]]; then
    chmod 000 -- "$f"
  fi
done
for d in "${!dir_modes[@]}"; do
  if [[ -d "$d" && ! -L "$d" && "$(stat -c %a -- "$d")" == 700 ]]; then
    chmod 600 -- "$d"
  fi
done
exit "$rc"
EOF
  chmod +x "$upd_priv/bin/sudo"

  upd_priv_login="$upd_priv/root/pam.d/login"
  upd_priv_kr="$upd_priv/root/state/pam-keyring"
  upd_priv_base="$upd_priv/root/state/pam-login-base"
  upd_priv_gnome="$upd_priv/root/state/gnome-session-type.conf"
  upd_priv_dm="$upd_priv/root/state/disabled-display-managers"
  upd_priv_sudo_log="$upd_priv/sudo.log"

  upd_priv_run() {
    : >"$STUB_LOG"
    : >"$upd_priv_sudo_log"
    env -u SHELLOPTS -u SUDO_USER HOME="$1" USER=tester PATH="$upd_priv/bin:$STUB_BIN:$PATH" \
      UPD_PRIV_ROOT="$upd_priv/root" UPD_PRIV_SUDO_LOG="$upd_priv_sudo_log" \
      LOGIN_FILE="$upd_priv_login" PAM_KEYRING_STATE="$upd_priv_kr" PAM_LOGIN_BASE_STATE="$upd_priv_base" \
      GNOME_SESSION_TYPE_DEST="$upd_priv_gnome" DM_STATE_FILE="$upd_priv_dm" \
      DISPLAY_MANAGER_LINK="$upd_priv/display-manager.service" AUTOLOGIN_DROPIN_DIR="$upd_priv/getty.d" \
      STUB_PACMAN_OWNER="${STUB_PACMAN_OWNER:-}" STUB_PACMAN_STOCK="${STUB_PACMAN_STOCK:-}" \
      bash "$REPO_ROOT/install.sh" "${@:2}" 2>&1
  }

  # 1. Missing install-choices fails before prompting for sudo even when LOGIN_FILE is 000.
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$upd_priv_login"
  chmod 000 "$upd_priv_login"
  mkdir -p "$upd_priv/empty_home"
  set +e
  up_out="$(upd_priv_run "$upd_priv/empty_home" --update)"
  up_rc=$?
  set -e
  if [[ $up_rc -ne 1 || "$up_out" != *"No saved install choices"* || -s "$upd_priv_sudo_log" ]]; then
    upd_priv_report+=" [empty home used sudo: rc=$up_rc, sudo=$(cat "$upd_priv_sudo_log"), out=$up_out]"
  fi

  # 2. --no-keyring XFCE install with 000 LOGIN_FILE preserves --no-keyring on both --dry-run and real --update --non-interactive.
  xfce_nk_pkgs="$(list_packages xfce --no-keyring | tr '\n' ' ')"
  xfce_nk_pkgs="${xfce_nk_pkgs% }"
  printf 'de=xfce\nno_packages=0\npackages=%s\n' "$xfce_nk_pkgs" >"$upd_priv/home/.local/state/lightxdm/install-choices"
  rm -f -- "$upd_priv_kr" "$upd_priv_base" "$upd_priv_gnome"
  set +e
  up_dry="$(upd_priv_run "$upd_priv/home" --update --dry-run)"
  up_dry_rc=$?
  set -e
  if [[ $up_dry_rc -ne 0 || "$up_dry" != *"Updating with the saved choices: --de xfce --no-keyring --dry-run"* ||
    "$up_dry" != *"PAM keyring: skipped (--no-keyring)"* || "$up_dry" == *"gnome-keyring"* || -s "$upd_priv_sudo_log" ]]; then
    upd_priv_report+=" [--no-keyring dry-run: rc=$up_dry_rc, sudo=$(cat "$upd_priv_sudo_log"), out=$up_dry]"
  fi
  set +e
  up_real="$(upd_priv_run "$upd_priv/home" --update --non-interactive)"
  up_real_rc=$?
  set -e
  if [[ $up_real_rc -ne 0 || "$up_real" != *"Updating with the saved choices: --de xfce --no-keyring --non-interactive"* ||
    "$up_real" != *"Skipping keyring PAM configuration (--no-keyring)."* ||
    "$up_real" != *"- Renewed $upd_priv/home/.bash_profile"* ||
    "$up_real" == *"Changed the PAM lines"* || "$up_real" == *"Auto-unlock is set"* ]] ||
    grep -q -- 'gnome-keyring' "$STUB_LOG" ||
    grep -q -- 'gnome-keyring' "$upd_priv/home/.local/state/lightxdm/install-choices" ||
    grep -Evq -- '^-n( |$)' "$upd_priv_sudo_log" ||
    [[ "$(grep -c -- '^-n -v$' "$upd_priv_sudo_log")" != 1 ]]; then
    upd_priv_report+=" [--no-keyring real: rc=$up_real_rc, stub=$(cat "$STUB_LOG"), sudo=$(cat "$upd_priv_sudo_log"), out=$up_real]"
  fi

  # 3. Custom desktop with 000 pam-keyring inside a 0600 state directory and 000 LOGIN_FILE keeps --keyring kwallet.
  printf 'de=custom\nno_packages=1\n' >"$upd_priv/home/.local/state/lightxdm/install-choices"
  chmod 644 "$upd_priv_login" 2>/dev/null || true
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' "$PAM_GNOME_KEYRING_AUTH" "$PAM_KWALLET_AUTH" 'session    include      system-local-login' "$PAM_GNOME_KEYRING_SESSION" "$PAM_KWALLET_SESSION" >"$upd_priv_login"
  printf 'kwallet\n' >"$upd_priv_kr"
  chmod 000 "$upd_priv_login" "$upd_priv_kr"
  chmod 600 "$upd_priv/root/state"
  set +e
  up_custom="$(upd_priv_run "$upd_priv/home" --update)"
  up_custom_rc=$?
  set -e
  chmod 755 "$upd_priv/root/state" 2>/dev/null || true
  chmod 644 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" 2>/dev/null || true
  if [[ $up_custom_rc -ne 0 || "$up_custom" != *"Updating with the saved choices: --de custom --no-packages --keyring kwallet"* ]] ||
    ! grep -Fxq "$PAM_KWALLET_AUTH" "$upd_priv_login" ||
    [[ "$(stat -c %a -- "$upd_priv_kr" 2>/dev/null)" != 644 || "$up_custom" != *"- Renewed $upd_priv_kr"* ]]; then
    upd_priv_report+=" [custom kwallet 000 state: rc=$up_custom_rc, out=$up_custom]"
  fi
  chmod 644 "$upd_priv_kr" 2>/dev/null || true

  # 4. .pacnew merge with 000 LOGIN_FILE and 000 backup restores keyring + GNOME block once and records pam-login-base.
  printf 'de=gnome\nno_packages=1\n' >"$upd_priv/home/.local/state/lightxdm/install-choices"
  printf 'gnome\n' >"$upd_priv_kr"
  rm -f -- "$upd_priv_base" "$upd_priv_gnome"
  printf '%s\n' '#%PAM-1.0' '# older packaged login' 'auth       include      system-local-login' 'session    include      system-local-login' >"$upd_priv_login.lightxdm.bak"
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' >"$upd_priv/stock_login"
  cp -- "$upd_priv/stock_login" "$upd_priv_login"
  chmod 000 "$upd_priv_login" "$upd_priv_login.lightxdm.bak"
  set +e
  up_merge="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_STOCK="$upd_priv/stock_login" upd_priv_run "$upd_priv/home" --update)"
  up_merge_rc=$?
  set -e
  chmod 644 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" 2>/dev/null || true
  stock_sum="$(sha256sum <"$upd_priv/stock_login")"
  if [[ $up_merge_rc -ne 0 || "$up_merge" != *"which a .pacnew merge replaced"* ||
    "$up_merge" != *"- Changed the PAM lines in $upd_priv_login"*"- Changed $upd_priv_gnome"* ||
    "$(cat "$upd_priv_base" 2>/dev/null)" != "${stock_sum%% *}" ]] ||
    ! grep -Fxq "$PAM_GNOME_KEYRING_AUTH" "$upd_priv_login" ||
    ! grep -Fxq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$upd_priv_login"; then
    upd_priv_report+=" [000 pacnew merge restore: rc=$up_merge_rc, base=$(cat "$upd_priv_base" 2>&1), out=$up_merge]"
  fi
  cp -- "$upd_priv/stock_login" "$upd_priv_login"
  chmod 000 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" "$upd_priv_base"
  set +e
  up_again="$(STUB_PACMAN_OWNER=util-linux STUB_PACMAN_STOCK="$upd_priv/stock_login" upd_priv_run "$upd_priv/home" --update)"
  up_again_rc=$?
  set -e
  chmod 644 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" "$upd_priv_base" 2>/dev/null || true
  if [[ $up_again_rc -ne 0 || "$up_again" != *"which has your own edits, so --update leaves it alone"* ]] ||
    grep -Fxq "$PAM_GNOME_KEYRING_AUTH" "$upd_priv_login" ||
    grep -Fxq '# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)' "$upd_priv_login"; then
    upd_priv_report+=" [000 pacnew second removal not kept: rc=$up_again_rc, out=$up_again]"
  fi

  # 5. login_file_replaced_by_package waits synchronously for sudo pacman -Qii and keeps return codes.
  mkdir -p "$upd_priv/sync_bin"
  cat >"$upd_priv/sync_bin/sudo" <<'EOF'
#!/usr/bin/env bash
"$UPD_PRIV_REAL_SUDO" "$@"
rc=$?
if [[ " $* " == *" -Qii "* ]]; then
  sleep 0.1
  : >"$UPD_PRIV_QII_DONE"
fi
exit "$rc"
EOF
  chmod +x "$upd_priv/sync_bin/sudo"
  rm -f -- "$upd_priv_base" "$upd_priv/qii_done"
  cp -- "$upd_priv/stock_login" "$upd_priv_login"
  chmod 000 "$upd_priv_login" "$upd_priv_login.lightxdm.bak"
  set +e
  up_sync_out="$(env -u SHELLOPTS -u STUB_PACMAN_BACKUP -u STUB_PACMAN_EXIT \
    PATH="$upd_priv/sync_bin:$STUB_BIN:$PATH" \
    UPD_PRIV_ROOT="$upd_priv/root" UPD_PRIV_SUDO_LOG="$upd_priv_sudo_log" \
    UPD_PRIV_REAL_SUDO="$upd_priv/bin/sudo" UPD_PRIV_QII_DONE="$upd_priv/qii_done" \
    LOGIN_FILE="$upd_priv_login" PAM_LOGIN_BASE_STATE="$upd_priv_base" \
    STUB_PACMAN_OWNER=util-linux STUB_PACMAN_STOCK="$upd_priv/stock_login" \
    bash -c '
      # shellcheck disable=SC1091
      source "$1/install.sh"
      set +e
      login_file_replaced_by_package 0
      rc=$?
      [[ -f "$UPD_PRIV_QII_DONE" ]] && done=yes || done=no
      printf "rc=%d done=%s\n" "$rc" "$done"
    ' _ "$REPO_ROOT" 2>&1)"
  set -e
  if [[ "$up_sync_out" != "rc=0 done=yes" ]]; then
    upd_priv_report+=" [sync sudo pacman -Qii: out=$up_sync_out]"
  fi
  set +e
  : >"$upd_priv_sudo_log"
  up_rc_out="$(env -u SHELLOPTS -u STUB_PACMAN_BACKUP -u STUB_PACMAN_STOCK -u STUB_PACMAN_EXIT \
    PATH="$upd_priv/bin:$STUB_BIN:$PATH" \
    UPD_PRIV_ROOT="$upd_priv/root" UPD_PRIV_SUDO_LOG="$upd_priv_sudo_log" \
    LOGIN_FILE="$upd_priv_login" PAM_LOGIN_BASE_STATE="$upd_priv_base" \
    STUB_PACMAN_OWNER=util-linux \
    bash -c '
      # shellcheck disable=SC1091
      source "$1/install.sh"
      set +e
      STUB_PACMAN_STOCK="$2" login_file_replaced_by_package 1; p_rc=$?
      p_sudo=$([[ -s "$UPD_PRIV_SUDO_LOG" ]] && echo yes || echo no)
      STUB_PACMAN_BACKUP="$LOGIN_FILE [modified]" login_file_replaced_by_package 0; m_rc=$?
      STUB_PACMAN_EXIT=1 login_file_replaced_by_package 0; e_rc=$?
      chmod 644 "$LOGIN_FILE" "$LOGIN_FILE.lightxdm.bak"
      STUB_PACMAN_STOCK="$2" login_file_replaced_by_package 1; rr_rc=$?
      STUB_PACMAN_BACKUP="$LOGIN_FILE [modified]" login_file_replaced_by_package 1; rm_rc=$?
      STUB_PACMAN_EXIT=1 login_file_replaced_by_package 1; re_rc=$?
      printf "p=%d:%s m=%d e=%d rr=%d rm=%d re=%d\n" "$p_rc" "$p_sudo" "$m_rc" "$e_rc" "$rr_rc" "$rm_rc" "$re_rc"
    ' _ "$REPO_ROOT" "$upd_priv/stock_login" 2>&1)"
  set -e
  chmod 644 "$upd_priv_login" "$upd_priv_login.lightxdm.bak" 2>/dev/null || true
  if [[ "$up_rc_out" != "p=1:no m=1 e=1 rr=0 rm=1 re=1" ]]; then
    upd_priv_report+=" [login_file_replaced_by_package rc: out=$up_rc_out]"
  fi
fi

if [[ -z "$upd_priv_report" ]]; then
  pass "install.sh --update handles unreadable PAM, backup, and state files across real and --dry-run runs"
else
  fail "install.sh --update unreadable PAM/state:$upd_priv_report"
fi

# Uninstall symlink traversal guards for $TARGET_HOME and intermediate home directories.
uninst_sym="$TMP_DIR/uninstall_symlink_homes"
rm -rf "$uninst_sym"
mkdir -p "$uninst_sym/real_home" "$uninst_sym/outside_local" "$uninst_sym/outside_state" \
  "$uninst_sym/outside_lxdm_state" "$uninst_sym/outside_cfg" "$uninst_sym/outside_autostart" \
  "$uninst_sym/outside_lxdm_cfg"
ln -s "$uninst_sym/real_home" "$uninst_sym/link_home"

uninst_sym_report=""
uninst_helper_out=""
set +e
uninst_helper_out="$(
  REPO_ROOT="$REPO_ROOT" UNINST_SYM="$uninst_sym" bash -c '
    set -e
    # shellcheck disable=SC1091
    source "$REPO_ROOT/uninstall.sh"

    expect_rc() {
      local want="$1" label="$2" got=0
      shift 2
      "$@" || got=$?
      if [[ "$got" -ne "$want" ]]; then
        printf "HELPER_ERR:%s:want=%s:got=%s\n" "$label" "$want" "$got"
      fi
    }

    TARGET_HOME="$UNINST_SYM/link_home"
    expect_rc 2 "link_home" target_home_is_safe
    TARGET_HOME="$UNINST_SYM/link_home/"
    expect_rc 2 "link_home_slash" target_home_is_safe
    expect_rc 2 "link_home_dir" home_dir_is_safe ".config/autostart"
    TARGET_HOME="$UNINST_SYM/real_home/"
    expect_rc 0 "real_home_slash" target_home_is_safe

    # Symlinked .local
    ln -s "$UNINST_SYM/outside_local" "$UNINST_SYM/real_home/.local"
    expect_rc 2 "sym_.local" home_dir_is_safe ".local/state/lightxdm"
    rm -f "$UNINST_SYM/real_home/.local"

    # Symlinked .local/state
    mkdir -p "$UNINST_SYM/real_home/.local"
    ln -s "$UNINST_SYM/outside_state" "$UNINST_SYM/real_home/.local/state"
    expect_rc 2 "sym_.local_state" home_dir_is_safe ".local/state/lightxdm"
    rm -f "$UNINST_SYM/real_home/.local/state"

    # Symlinked .local/state/lightxdm
    mkdir -p "$UNINST_SYM/real_home/.local/state"
    ln -s "$UNINST_SYM/outside_lxdm_state" "$UNINST_SYM/real_home/.local/state/lightxdm"
    expect_rc 2 "sym_.local_state_lightxdm" home_dir_is_safe ".local/state/lightxdm"

    # recorded_dotfile_sum and cleanup_home_state_dir refuse symlinked .local/state/lightxdm
    printf "# user xinitrc\n" >"$UNINST_SYM/real_home/.xinitrc"
    xinit_sum="$(sha256sum <"$UNINST_SYM/real_home/.xinitrc")"
    printf "%s  .xinitrc\n" "${xinit_sum%% *}" >"$UNINST_SYM/outside_lxdm_state/installed-dotfiles"
    printf "100\n" >"$UNINST_SYM/outside_lxdm_state/startx-attempts"
    printf "de=xfce\nno_packages=1\n" >"$UNINST_SYM/outside_lxdm_state/install-choices"
    got_sum="$(recorded_dotfile_sum ".xinitrc")"
    [[ -z "$got_sum" ]] || printf "HELPER_ERR:recorded_sum_leaked:%s\n" "$got_sum"
    cleanup_home_state_dir
    for keep in installed-dotfiles startx-attempts install-choices; do
      [[ -f "$UNINST_SYM/outside_lxdm_state/$keep" ]] || printf "HELPER_ERR:state_deleted:%s\n" "$keep"
    done
    rm -rf "$UNINST_SYM/real_home/.local"

    # Symlinked .config and .config/autostart refuse dotfile matching/removal
    ln -s "$UNINST_SYM/outside_cfg" "$UNINST_SYM/real_home/.config"
    expect_rc 2 "sym_.config_parent" home_parent_is_safe ".config/autostart/lightxdm-gpg-agent-tty.desktop"
    expect_rc 2 "sym_.config_lxdm" home_dir_is_safe ".config/lightxdm"
    rm -f "$UNINST_SYM/real_home/.config"

    mkdir -p "$UNINST_SYM/real_home/.config"
    ln -s "$UNINST_SYM/outside_autostart" "$UNINST_SYM/real_home/.config/autostart"
    ln -s "$UNINST_SYM/outside_lxdm_cfg" "$UNINST_SYM/real_home/.config/lightxdm"
    expect_rc 2 "sym_.config_autostart" home_parent_is_safe ".config/autostart/lightxdm-gpg-agent-tty.desktop"
    expect_rc 2 "sym_.config_lightxdm" home_dir_is_safe ".config/lightxdm"

    cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$UNINST_SYM/outside_autostart/lightxdm-gpg-agent-tty.desktop"
    printf "new\n" >"$UNINST_SYM/outside_autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"
    printf "bak\n" >"$UNINST_SYM/outside_autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.bak"
    : >"$UNINST_SYM/outside_autostart/lightxdm-gpg-agent-tty.desktop.lightxdm.absent"
    printf "# evil custom match\n" >"$UNINST_SYM/real_home/.xinitrc"
    cp "$UNINST_SYM/real_home/.xinitrc" "$UNINST_SYM/outside_lxdm_cfg/.xinitrc-evil"
    : >"$UNINST_SYM/real_home/.xinitrc.lightxdm.absent"

    expect_rc 1 "matches_via_sym_autostart" matches_lightxdm_template ".config/autostart/lightxdm-gpg-agent-tty.desktop"
    expect_rc 1 "matches_via_sym_lxdm_cfg" matches_lightxdm_template ".xinitrc"

    cleanup_home_dotfiles
    for keep in \
      lightxdm-gpg-agent-tty.desktop \
      lightxdm-gpg-agent-tty.desktop.lightxdm-new \
      lightxdm-gpg-agent-tty.desktop.lightxdm.bak \
      lightxdm-gpg-agent-tty.desktop.lightxdm.absent; do
      [[ -f "$UNINST_SYM/outside_autostart/$keep" ]] || printf "HELPER_ERR:autostart_deleted:%s\n" "$keep"
    done
    [[ -f "$UNINST_SYM/real_home/.xinitrc.lightxdm-edited" ]] || printf "HELPER_ERR:xinitrc_not_preserved\n"
  ' 2>&1
)"
uninst_helper_rc=$?
set -e
if [[ $uninst_helper_rc -ne 0 || "$uninst_helper_out" == *"HELPER_ERR:"* ||
  "$uninst_helper_out" != *"Warning: Refusing symlinked directory along $uninst_sym/real_home/.local/state/lightxdm."* ||
  "$uninst_helper_out" != *"Warning: Refusing symlinked directory along $uninst_sym/real_home/.config/autostart/lightxdm-gpg-agent-tty.desktop."* ]]; then
  uninst_sym_report+=" [helper: rc=$uninst_helper_rc, out=$uninst_helper_out]"
fi

if [[ -z "$uninst_sym_report" ]]; then
  pass "uninstall.sh home symlink traversal helpers refuse symlinked \$TARGET_HOME and intermediate dirs"
else
  fail "uninstall.sh symlink helper guards:$uninst_sym_report"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh follows a TARGET_HOME symlink only root controls and refuses others and symlinked intermediate home dirs end-to-end (unshare -r unavailable)"
else
  uninst_e2e_report=""
  uninst_root="$uninst_sym/e2e_root"
  mkdir -p "$uninst_root/pam.d" "$uninst_root/state" "$uninst_root/getty.d" "$uninst_root/polkit" \
    "$uninst_root/home" "$uninst_root/outside_cfg" "$uninst_root/outside_state"
  ln -s "$uninst_root/home" "$uninst_root/home_link"
  printf '%s\n' '#%PAM-1.0' >"$uninst_root/pam.d/login"
  printf 'custom\n' >"$uninst_root/pam.d/login.lightxdm.bak"
  printf 'hello\n' >"$uninst_root/home/keep"
  # The seam makes $uninst_root stand in for /; a group-writable one is not root's alone.
  chmod 755 "$uninst_root"
  chmod g+w "$uninst_root"
  set +e
  e2e_out="$(
    env PATH="$STUB_BIN:$PATH" \
      LIGHTXDM_TRUSTED_ROOT="$uninst_root" \
      TARGET_HOME="$uninst_root/home_link/" \
      LOGIN_FILE="$uninst_root/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$uninst_root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$uninst_root/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$uninst_root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$uninst_root/state/pam-login-base" \
      POLKIT_RULE="$uninst_root/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$uninst_root/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  e2e_rc=$?
  set -e
  chmod g-w "$uninst_root"
  uninst_root_real="$(readlink -f "$uninst_root")"
  if [[ $e2e_rc -ne 1 || ! -f "$uninst_root/pam.d/login.lightxdm.bak" ||
    "$e2e_out" != *"Error: Refusing symlinked target home directory: $uninst_root/home_link is a symlink to $uninst_root_real/home, and $uninst_root_real is writable by group or others;"* ]] ||
    ! has_home_correction_advice "$e2e_out"; then
    uninst_e2e_report+=" [symlink TARGET_HOME: rc=$e2e_rc, out=$e2e_out]"
  fi

  mkdir -p "$uninst_root/home/.config" "$uninst_root/home/.local"
  ln -s "$uninst_root/outside_cfg" "$uninst_root/home/.config/autostart"
  ln -s "$uninst_root/outside_state" "$uninst_root/home/.local/state"
  cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$uninst_root/outside_cfg/lightxdm-gpg-agent-tty.desktop"
  printf 'keep\n' >"$uninst_root/outside_state/startx-attempts"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$uninst_root/home/.bash_profile"
  : >"$uninst_root/home/.bash_profile.lightxdm.absent"
  set +e
  e2e_out2="$(
    env PATH="$STUB_BIN:$PATH" \
      TARGET_HOME="$uninst_root/home" \
      LOGIN_FILE="$uninst_root/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$uninst_root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$uninst_root/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$uninst_root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$uninst_root/state/pam-login-base" \
      POLKIT_RULE="$uninst_root/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$uninst_root/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  e2e_rc2=$?
  set -e
  if [[ $e2e_rc2 -ne 0 || -e "$uninst_root/home/.bash_profile" ||
    ! -f "$uninst_root/outside_cfg/lightxdm-gpg-agent-tty.desktop" ||
    ! -f "$uninst_root/outside_state/startx-attempts" ]]; then
    uninst_e2e_report+=" [symlink intermediate dirs: rc=$e2e_rc2, out=$e2e_out2]"
  fi

  # A home symlink only root controls is followed: the files go from the real directory, the link stays.
  uninst_link="$uninst_sym/e2e_link"
  mkdir -p "$uninst_link/home" "$uninst_link/data/u" "$uninst_link/bin"
  chmod 755 "$uninst_link" "$uninst_link/home" "$uninst_link/data"
  ln -s "$uninst_link/data/u" "$uninst_link/home/u"
  uninst_link_real="$(readlink -f "$uninst_link/data/u")"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$uninst_link/data/u/.bash_profile"
  : >"$uninst_link/data/u/.bash_profile.lightxdm.absent"
  set +e
  e2e_out3="$(
    env PATH="$STUB_BIN:$PATH" \
      LIGHTXDM_TRUSTED_ROOT="$uninst_link" \
      TARGET_HOME="$uninst_link/home/u" \
      LOGIN_FILE="$uninst_root/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$uninst_root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$uninst_root/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$uninst_root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$uninst_root/state/pam-login-base" \
      POLKIT_RULE="$uninst_root/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$uninst_root/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  e2e_rc3=$?
  set -e
  if [[ $e2e_rc3 -ne 0 || -e "$uninst_link/data/u/.bash_profile" || ! -L "$uninst_link/home/u" ||
    "$(readlink -f "$uninst_link/home/u")" != "$uninst_link_real" ]]; then
    uninst_e2e_report+=" [trusted home symlink: rc=$e2e_rc3, out=$e2e_out3]"
  fi

  # Through sudo, the link must lead to a directory the user owns (here uid 4242; root owns it).
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$uninst_link/data/u/.bash_profile"
  : >"$uninst_link/data/u/.bash_profile.lightxdm.absent"
  cat >"$uninst_link/bin/getent" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" == passwd && "\${2:-}" == testuser ]] || exit 2
printf 'testuser:x:4242:4242::%s:/bin/bash\n' "$uninst_link/home/u"
EOF
  chmod +x "$uninst_link/bin/getent"
  set +e
  e2e_out4="$(
    env -u TARGET_HOME PATH="$uninst_link/bin:$STUB_BIN:$PATH" \
      SUDO_USER=testuser \
      LIGHTXDM_TRUSTED_ROOT="$uninst_link" \
      LOGIN_FILE="$uninst_root/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$uninst_root/state/gnome-session-type.conf" \
      DM_STATE_FILE="$uninst_root/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$uninst_root/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$uninst_root/state/pam-login-base" \
      POLKIT_RULE="$uninst_root/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$uninst_root/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  e2e_rc4=$?
  set -e
  if [[ $e2e_rc4 -ne 1 || ! -f "$uninst_link/data/u/.bash_profile" || ! -f "$uninst_link/data/u/.bash_profile.lightxdm.absent" ||
    "$e2e_out4" != *", and $uninst_link_real is owned by uid 0, not uid 4242;"* ]] ||
    ! has_home_correction_advice "$e2e_out4"; then
    uninst_e2e_report+=" [sudo user does not own the real home: rc=$e2e_rc4, out=$e2e_out4]"
  fi

  if [[ -z "$uninst_e2e_report" ]]; then
    pass "uninstall.sh follows a TARGET_HOME symlink only root controls and refuses others and symlinked intermediate home dirs end-to-end"
  else
    fail "uninstall.sh symlink traversal end-to-end:$uninst_e2e_report"
  fi
fi

# Atomic state-file and autologin drop-in writes preserve prior files on failure and keep mode 0644 under umask 077.
atomic_dir="$TMP_DIR/atomic_state_writes"
rm -rf "$atomic_dir"
mkdir -p "$atomic_dir/home/.local/state/lightxdm" "$atomic_dir/fail_bin"
cat >"$atomic_dir/fail_bin/mv" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$atomic_dir/fail_bin/mv"

atomic_helper_report=""
printf 'saved_entry\n' >"$atomic_dir/home/.local/state/lightxdm/installed-dotfiles"
printf 'de=gnome\nno_packages=1\n' >"$atomic_dir/home/.local/state/lightxdm/install-choices"
printf '# sample dotfile\n' >"$atomic_dir/home/.bash_profile"

set +e
atomic_fail_out="$(
  HOME="$atomic_dir/home" \
  PATH="$atomic_dir/fail_bin:$PATH" \
  REPO_ROOT="$REPO_ROOT" \
  bash -c '
    # shellcheck disable=SC1091
    source "$REPO_ROOT/install.sh"
    set +e
    rd_rc=0
    record_dotfile "$HOME/.bash_profile" || rd_rc=$?
    sc_rc=0
    save_install_choices xfce 0 "" "" xfwm4 || sc_rc=$?
    printf "rd=%s sc=%s\n" "$rd_rc" "$sc_rc"
  ' 2>&1
)"
atomic_fail_rc=$?
set -e
leftover_temps="$(find "$atomic_dir/home/.local/state/lightxdm" -maxdepth 1 -name '.*' | tr '\n' ' ')"
if [[ $atomic_fail_rc -ne 0 || "$atomic_fail_out" != *"rd=1 sc=1"* ||
  "$atomic_fail_out" != *"Could not save the install choices"* ||
  "$(cat "$atomic_dir/home/.local/state/lightxdm/installed-dotfiles")" != "saved_entry" ||
  "$(cat "$atomic_dir/home/.local/state/lightxdm/install-choices")" != $'de=gnome\nno_packages=1' ||
  -n "$leftover_temps" ]]; then
  atomic_helper_report+=" [mv-fail preservation: rc=$atomic_fail_rc, temps=$leftover_temps, out=$atomic_fail_out]"
fi

# Under umask 077, both helpers write 0644 files and replace symlinks without writing through targets.
printf 'victim-dotfiles\n' >"$atomic_dir/victim_df"
printf 'victim-choices\n' >"$atomic_dir/victim_ic"
ln -sf "$atomic_dir/victim_df" "$atomic_dir/home/.local/state/lightxdm/installed-dotfiles"
ln -sf "$atomic_dir/victim_ic" "$atomic_dir/home/.local/state/lightxdm/install-choices"
set +e
atomic_ok_out="$(
  HOME="$atomic_dir/home" \
  REPO_ROOT="$REPO_ROOT" \
  bash -c '
    umask 077
    set -e
    # shellcheck disable=SC1091
    source "$REPO_ROOT/install.sh"
    record_dotfile "$HOME/.bash_profile"
    save_install_choices plasma 1
  ' 2>&1
)"
atomic_ok_rc=$?
set -e
df_path="$atomic_dir/home/.local/state/lightxdm/installed-dotfiles"
ic_path="$atomic_dir/home/.local/state/lightxdm/install-choices"
if [[ $atomic_ok_rc -ne 0 || -L "$df_path" || -L "$ic_path" ||
  "$(stat -c %a -- "$df_path")" != "644" || "$(stat -c %a -- "$ic_path")" != "644" ||
  "$(cat "$atomic_dir/victim_df")" != "victim-dotfiles" ||
  "$(cat "$atomic_dir/victim_ic")" != "victim-choices" ]]; then
  atomic_helper_report+=" [umask077/symlink: rc=$atomic_ok_rc, df_mode=$(stat -c %a -- "$df_path" 2>/dev/null), ic_mode=$(stat -c %a -- "$ic_path" 2>/dev/null), out=$atomic_ok_out]"
fi

if [[ -z "$atomic_helper_report" ]]; then
  pass "install.sh record_dotfile and save_install_choices write atomically, preserve files on failure, and keep mode 0644"
else
  fail "install.sh atomic state writes:$atomic_helper_report"
fi

mkdir -p "$atomic_dir/priv/bin"
cat >"$atomic_dir/priv/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  enable)
    if [[ "${2:-}" == "sddm.service" || "${2:-}" == "lightdm.service" ]]; then
      exit 1
    fi
    exit 0
    ;;
  is-enabled)
    if [[ "${2:-}" == "getty@tty1.service" ]]; then
      echo "enabled"
      exit 0
    fi
    echo "disabled"
    exit 0
    ;;
  daemon-reload)
    exit 0
    ;;
esac
exit 0
EOF
cat >"$atomic_dir/priv/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && ( "${2:-}" == "testuser" || "${2:-}" == 1000 ) ]]; then
  printf 'testuser:x:1000:1000::/home/testuser:/bin/bash\n'
  exit 0
fi
command -p getent "$@"
EOF
chmod +x "$atomic_dir/priv/bin/systemctl" "$atomic_dir/priv/bin/getent"

check_enable_autologin_atomic() {
  local label="$1" work_dir="$2"
  shift 2
  local auto_fail_out="" auto_fail_rc=0 auto_temps="" auto_ok_out="" auto_ok_rc=0
  atomic_autologin_report=""
  rm -rf "$work_dir"
  mkdir -p "$work_dir/getty.d" "$work_dir/pam.d"
  printf '%s\n' '#%PAM-1.0' >"$work_dir/pam.d/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin olduser --noclear %I $TERM' >"$work_dir/legacy"
  cp "$work_dir/legacy" "$work_dir/getty.d/override.conf"
  # lightXDM's own drop-in: an edited one is saved first, and that save would fail before the publish.
  cp "$work_dir/legacy" "$work_dir/getty.d/lightxdm-autologin.conf"
  set +e
  auto_fail_out="$(
    env PATH="$atomic_dir/fail_bin:$atomic_dir/priv/bin:$PATH" \
      OVERRIDE_DIR="$work_dir/getty.d" \
      LOGIN_FILE="$work_dir/pam.d/login" \
      USER=testuser \
      "$@" testuser 2>&1
  )"
  auto_fail_rc=$?
  set -e
  auto_temps="$(find "$work_dir/getty.d" -maxdepth 1 -name '.lightxdm-autologin.conf.*' | tr '\n' ' ')"
  if [[ $auto_fail_rc -ne 1 || "$auto_fail_out" == *"Usage:"* || "$auto_fail_out" == *"does not exist"* ||
    -n "$auto_temps" ]] || ! cmp -s "$work_dir/legacy" "$work_dir/getty.d/override.conf" ||
    ! cmp -s "$work_dir/legacy" "$work_dir/getty.d/lightxdm-autologin.conf"; then
    atomic_autologin_report+=" [$label mv-fail: rc=$auto_fail_rc, temps=$auto_temps, out=$auto_fail_out]"
  fi

  printf 'victim-autologin\n' >"$work_dir/victim_autologin"
  ln -sf "$work_dir/victim_autologin" "$work_dir/getty.d/lightxdm-autologin.conf"
  set +e
  auto_ok_out="$(
    umask 077
    env PATH="$atomic_dir/priv/bin:$PATH" \
      OVERRIDE_DIR="$work_dir/getty.d" \
      LOGIN_FILE="$work_dir/pam.d/login" \
      USER=testuser \
      "$@" testuser 2>&1
  )"
  auto_ok_rc=$?
  set -e
  if [[ $auto_ok_rc -ne 0 || -L "$work_dir/getty.d/lightxdm-autologin.conf" ||
    "$(stat -c %a -- "$work_dir/getty.d/lightxdm-autologin.conf")" != "644" ||
    "$(cat "$work_dir/victim_autologin")" != "victim-autologin" ]] ||
    ! grep -Fq -- "--autologin testuser --noclear %I \$TERM" "$work_dir/getty.d/lightxdm-autologin.conf"; then
    atomic_autologin_report+=" [$label symlink/umask077: rc=$auto_ok_rc, out=$auto_ok_out]"
  fi
}

if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh and enable-autologin.sh atomic state/drop-in writes under failure and umask 077 (unshare -r unavailable)"
else
  atomic_priv_report=""
  mkdir -p "$atomic_dir/priv/pam.d" "$atomic_dir/priv/state" "$atomic_dir/priv/polkit" "$atomic_dir/priv/home"
  printf '%s\n' '#%PAM-1.0' >"$atomic_dir/priv/pam.d/login"
  printf 'user\n' >"$atomic_dir/priv/home/.keep"

  # 1) uninstall.sh DM_STATE_FILE preserves prior file on atomic mv failure and cleans temp file.
  printf 'lightdm.service\nsddm.service\n' >"$atomic_dir/priv/state/disabled-display-managers"
  set +e
  uninst_dm_fail="$(
    env PATH="$atomic_dir/fail_bin:$atomic_dir/priv/bin:$PATH" \
      TARGET_HOME="$atomic_dir/priv/home" \
      LOGIN_FILE="$atomic_dir/priv/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$atomic_dir/priv/state/gnome-session-type.conf" \
      DM_STATE_FILE="$atomic_dir/priv/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$atomic_dir/priv/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$atomic_dir/priv/state/pam-login-base" \
      POLKIT_RULE="$atomic_dir/priv/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$atomic_dir/priv/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  uninst_dm_fail_rc=$?
  set -e
  dm_temps="$(find "$atomic_dir/priv/state" -maxdepth 1 -name '.disabled-display-managers.*' | tr '\n' ' ')"
  if [[ $uninst_dm_fail_rc -ne 1 || "$uninst_dm_fail" != *"Warning: Could not update"* ||
    "$(cat "$atomic_dir/priv/state/disabled-display-managers")" != $'lightdm.service\nsddm.service' ||
    -n "$dm_temps" ]]; then
    atomic_priv_report+=" [uninstall DM_STATE_FILE fail: rc=$uninst_dm_fail_rc, temps=$dm_temps, out=$uninst_dm_fail]"
  fi

  # 2) uninstall.sh DM_STATE_FILE rewrite after every unit failed is atomic, keeps record order, and is mode 0644 under umask 077.
  set +e
  uninst_dm_ok="$(
    umask 077
    env PATH="$atomic_dir/priv/bin:$PATH" \
      TARGET_HOME="$atomic_dir/priv/home" \
      LOGIN_FILE="$atomic_dir/priv/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$atomic_dir/priv/state/gnome-session-type.conf" \
      DM_STATE_FILE="$atomic_dir/priv/state/disabled-display-managers" \
      PAM_KEYRING_STATE="$atomic_dir/priv/state/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$atomic_dir/priv/state/pam-login-base" \
      POLKIT_RULE="$atomic_dir/priv/polkit/49-nopasswd.rules" \
      OVERRIDE_DIR="$atomic_dir/priv/getty.d" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  uninst_dm_ok_rc=$?
  set -e
  if [[ $uninst_dm_ok_rc -ne 1 ||
    "$(cat "$atomic_dir/priv/state/disabled-display-managers")" != $'lightdm.service\nsddm.service' ||
    "$(stat -c %a -- "$atomic_dir/priv/state/disabled-display-managers")" != "644" ]]; then
    atomic_priv_report+=" [uninstall DM_STATE_FILE umask077: rc=$uninst_dm_ok_rc, mode=$(stat -c %a -- "$atomic_dir/priv/state/disabled-display-managers" 2>/dev/null), out=$uninst_dm_ok]"
  fi

  # 3) enable-autologin.sh OVERRIDE_FILE preserves existing drop-in on mv failure and replaces symlink cleanly as 0644 under umask 077.
  check_enable_autologin_atomic autologin "$atomic_dir/priv_auto" unshare -r bash "$REPO_ROOT/enable-autologin.sh"
  atomic_priv_report+="$atomic_autologin_report"

  if [[ -z "$atomic_priv_report" ]]; then
    pass "uninstall.sh and enable-autologin.sh write DM state and autologin drop-in atomically as 0644"
  else
    fail "uninstall.sh/enable-autologin.sh atomic writes:$atomic_priv_report"
  fi
fi

# Non-unshare simulated-root check so enable-autologin.sh atomic mv-failure and 0644 symlink replacement always execute.
check_enable_autologin_atomic sim_autologin "$atomic_dir/sim_auto" bash "$sim_autologin"
if [[ -z "$atomic_autologin_report" ]]; then
  pass "enable-autologin.sh writes autologin drop-in atomically as 0644 under simulated root"
else
  fail "enable-autologin.sh simulated-root atomic writes:$atomic_autologin_report"
fi

# Simulated-root regression tests for enable-autologin.sh OVERRIDE_DIR/OVERRIDE_FILE path guards.
auto_guard_dir="$TMP_DIR/autologin_path_guards"
rm -rf "$auto_guard_dir"
mkdir -p "$auto_guard_dir/target_dir" "$auto_guard_dir/pam.d"
printf '%s\n' '#%PAM-1.0' >"$auto_guard_dir/pam.d/login"
printf 'keep-dropin\n' >"$auto_guard_dir/target_dir/lightxdm-autologin.conf"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$auto_guard_dir/target_dir/override.conf"
chmod 700 "$auto_guard_dir/target_dir"
ln -s "$auto_guard_dir/target_dir" "$auto_guard_dir/sym_dir"
auto_guard_report=""

set +e
ag_sym_en_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/sym_dir/" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" testuser 2>&1)"
ag_sym_en_rc=$?
set -e
if [[ $ag_sym_en_rc -ne 1 || "$(stat -c %a -- "$auto_guard_dir/target_dir")" != "700" ||
  "$(cat "$auto_guard_dir/target_dir/lightxdm-autologin.conf")" != "keep-dropin" ||
  ! -f "$auto_guard_dir/target_dir/override.conf" || "$ag_sym_en_out" != *"must be a directory"* ]]; then
  auto_guard_report+=" [symdir-enable: rc=$ag_sym_en_rc, mode=$(stat -c %a -- "$auto_guard_dir/target_dir"), out=$ag_sym_en_out]"
fi

set +e
ag_sym_dis_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/sym_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" --disable 2>&1)"
ag_sym_dis_rc=$?
set -e
chmod 755 "$auto_guard_dir/target_dir"
if [[ $ag_sym_dis_rc -ne 1 || "$(cat "$auto_guard_dir/target_dir/lightxdm-autologin.conf")" != "keep-dropin" ||
  ! -f "$auto_guard_dir/target_dir/override.conf" || "$ag_sym_dis_out" != *"must be a directory"* ]]; then
  auto_guard_report+=" [symdir-disable: rc=$ag_sym_dis_rc, out=$ag_sym_dis_out]"
fi

printf 'not-a-dir\n' >"$auto_guard_dir/file_dir"
set +e
ag_file_dir_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/file_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" testuser 2>&1)"
ag_file_dir_rc=$?
set -e
if [[ $ag_file_dir_rc -ne 1 || "$(cat "$auto_guard_dir/file_dir")" != "not-a-dir" ||
  "$ag_file_dir_out" != *"must be a directory"* ]]; then
  auto_guard_report+=" [nondir-enable: rc=$ag_file_dir_rc, out=$ag_file_dir_out]"
fi

mkdir -p "$auto_guard_dir/real_dir/lightxdm-autologin.conf"
# shellcheck disable=SC2016  # $TERM is literal systemd syntax
printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$auto_guard_dir/real_dir/override.conf"
set +e
ag_dropdir_en_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/real_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" testuser 2>&1)"
ag_dropdir_en_rc=$?
ag_dropdir_dis_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/real_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" --disable 2>&1)"
ag_dropdir_dis_rc=$?
set -e
if [[ $ag_dropdir_en_rc -ne 1 || ! -d "$auto_guard_dir/real_dir/lightxdm-autologin.conf" ||
  ! -f "$auto_guard_dir/real_dir/override.conf" || "$ag_dropdir_en_out" != *"is a directory"* ||
  $ag_dropdir_dis_rc -ne 1 || "$ag_dropdir_dis_out" != *"is a directory"* ]]; then
  auto_guard_report+=" [dropdir: en_rc=$ag_dropdir_en_rc dis_rc=$ag_dropdir_dis_rc en_out=$ag_dropdir_en_out dis_out=$ag_dropdir_dis_out]"
fi

rmdir "$auto_guard_dir/real_dir/lightxdm-autologin.conf"
rm -f "$auto_guard_dir/real_dir/override.conf"
mkdir -p "$auto_guard_dir/real_dir/override.conf"
set +e
ag_legdir_en_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/real_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" testuser 2>&1)"
ag_legdir_en_rc=$?
ag_absent_dis_out="$(env PATH="$atomic_dir/priv/bin:$PATH" OVERRIDE_DIR="$auto_guard_dir/absent_dir" LOGIN_FILE="$auto_guard_dir/pam.d/login" \
  bash "$sim_autologin" --disable 2>&1)"
ag_absent_dis_rc=$?
set -e
if [[ $ag_legdir_en_rc -ne 1 || ! -d "$auto_guard_dir/real_dir/override.conf" ||
  -e "$auto_guard_dir/real_dir/lightxdm-autologin.conf" || "$ag_legdir_en_out" != *"is a directory"* ||
  $ag_absent_dis_rc -ne 0 ]]; then
  auto_guard_report+=" [legdir/absent: leg_rc=$ag_legdir_en_rc dis_rc=$ag_absent_dis_rc leg_out=$ag_legdir_en_out dis_out=$ag_absent_dis_out]"
fi

if [[ -z "$auto_guard_report" ]]; then
  pass "enable-autologin.sh refuses symlinked OVERRIDE_DIR and directory drop-in paths safely"
else
  fail "enable-autologin.sh path guards:$auto_guard_report"
fi

# Standalone CLI tests for install.sh --set-owner (arguments, accounts, non-root refusal, --dry-run, and idempotency).
set_owner_cli_case() (
  local root="$TMP_DIR/set_owner_cli" bin="$TMP_DIR/set_owner_cli/bin"
  local sudo_log="$TMP_DIR/set_owner_cli/sudo.log"
  local out_f="$TMP_DIR/set_owner_cli/stdout" err_f="$TMP_DIR/set_owner_cli/stderr"
  local out="" err="" rc=0 owner="" dir="" bad_arg="" bad_acct="" corrupt_val=""
  local old_umask="" before_inode="" after_inode="" temps="" modes=""
  local owner_def="" sim_file="" lib_file=""
  local -a root_runner=() extra_argv=()
  # The sim branch below patches $EUID only in these files. set_machine_owner holds the two
  # comparisons --set-owner reaches, so its file must be one of them on every host, or the sim's
  # root-mode cases take the non-root branch and fail only where the sim runs.
  local -a sim_patched=(install.sh lib/owner.sh)
  rm -rf -- "$root"
  mkdir -p "$bin" "$root/home"
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT

  owner_def="$(cd "$REPO_ROOT" && grep -l -- '^set_machine_owner() {' install.sh lib/*.sh)" || true
  if [[ -z "$owner_def" || "$owner_def" == *$'\n'* ]]; then
    echo "set_machine_owner() must be defined in exactly one of install.sh, lib/*.sh (found: '$owner_def')"
    return 1
  fi
  for sim_file in "${sim_patched[@]}" ""; do
    [[ "$sim_file" == "$owner_def" ]] && break
  done
  if [[ -z "$sim_file" ]]; then
    echo "set_machine_owner() is defined in $owner_def, which the sim does not patch (${sim_patched[*]})"
    return 1
  fi

  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:root | passwd:0) printf 'root:x:0:0:root:/root:/bin/bash\n' ;;
  passwd:toor) printf 'toor:x:0:0:root:/root:/bin/bash\n' ;;
  passwd:alice | passwd:1001) printf 'alice:x:1001:1001::/home/alice:/bin/bash\n' ;;
  passwd:bob | passwd:1002) printf 'bob:x:1002:1002::/home/bob:/bin/bash\n' ;;
  passwd:nssfail) exit 3 ;;
  *) exit 2 ;;
esac
EOF
  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SET_OWNER_SUDO_LOG:?}"
exit 99
EOF
  # The real chown needs the accounts: here the content of a lock file names its owner. The lock in place must stay
  # held until the new one is complete.
  cat >"$bin/chown" <<'EOF'
#!/usr/bin/env bash
printf '%s' "$2" >"$3"
! flock -xn "${MACHINE_OWNER_FILE%/*}/lock" true || : >"$HOME/lock-was-free"
EOF
  cat >"$bin/stat" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "-c %u %a -- ${MACHINE_OWNER_FILE%/*}/lock" ]]; then
  uid="$(<"$4")"
  printf '%s %s\n' "${uid:-0}" "$(command -p stat -c %a -- "$4")"
  exit 0
fi
PATH="${PATH#*:}"
exec stat "$@"
EOF
  chmod +x "$bin/getent" "$bin/sudo" "$bin/chown" "$bin/stat"

  if [[ $EUID -eq 0 ]]; then
    root_runner=(bash "$REPO_ROOT/install.sh")
  elif [[ $can_unshare -eq 1 ]]; then
    root_runner=(unshare -r bash "$REPO_ROOT/install.sh")
  else
    mkdir -p "$root/sim/lib"
    for sim_file in "${sim_patched[@]}"; do
      # shellcheck disable=SC2016  # literal bash text matched in sed
      sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
        "$REPO_ROOT/$sim_file" >"$root/sim/$sim_file"
    done
    for lib_file in "$REPO_ROOT"/lib/*.sh; do
      [[ -e "$root/sim/lib/${lib_file##*/}" ]] || ln -s "$lib_file" "$root/sim/lib/${lib_file##*/}"
    done
    root_runner=(bash "$root/sim/install.sh")
  fi

  run_set_owner() {
    local mode="$1" owner_file="$2"
    shift 2
    : >"$sudo_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    if [[ "$mode" == root ]]; then
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID HOME="$root/home" USER=alice \
        PATH="$bin:$STUB_BIN:$PATH" MACHINE_OWNER_FILE="$owner_file" SET_OWNER_SUDO_LOG="$sudo_log" \
        "${root_runner[@]}" "$@" >"$out_f" 2>"$err_f" || rc=$?
    else
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID HOME="$root/home" USER=alice \
        PATH="$bin:$STUB_BIN:$PATH" MACHINE_OWNER_FILE="$owner_file" SET_OWNER_SUDO_LOG="$sudo_log" \
        bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    fi
    out="$(<"$out_f")"
    err="$(<"$err_f")"
  }

  # 1. Missing, empty, dash-prefixed, and extra arguments.
  owner="$root/args/etc/lightxdm/owner-uid"
  run_set_owner user "$owner" --set-owner
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"--set-owner requires an account name."* || -e "$root/args" || -s "$sudo_log" ]]; then
    echo "missing arg: rc=$rc out=$out err=$err"
    return 1
  fi
  for bad_arg in "" --dry-run -alice; do
    run_set_owner user "$owner" --set-owner "$bad_arg"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"--set-owner requires an account name."* || -e "$root/args" || -s "$sudo_log" ]]; then
      echo "bad arg '$bad_arg': rc=$rc out=$out err=$err"
      return 1
    fi
  done
  for bad_arg in "--status" "--no-packages" "--de xfce" "--dry-run --dry-run" "--set-owner bob"; do
    read -r -a extra_argv <<<"$bad_arg"
    run_set_owner user "$owner" --set-owner alice "${extra_argv[@]}"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"--set-owner takes only the account name and optional --dry-run."* || -e "$root/args" || -s "$sudo_log" ]]; then
      echo "extra flag '$bad_arg': rc=$rc out=$out err=$err"
      return 1
    fi
  done
  run_set_owner user "$owner" --set-owner alice extra
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Unknown option: extra"* || -e "$root/args" || -s "$sudo_log" ]]; then
    echo "extra positional: rc=$rc out=$out err=$err"
    return 1
  fi

  # 2. Unknown, root (UID 0), numeric-UID accounts, and non-2 getent failures (both --dry-run and live).
  owner="$root/accounts/etc/lightxdm/owner-uid"
  for bad_acct in nonexistent root toor 1001; do
    run_set_owner user "$owner" --set-owner "$bad_acct" --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Choose an existing non-root account for --set-owner."* || -e "$root/accounts" || -s "$sudo_log" ]]; then
      echo "dry-run bad account '$bad_acct': rc=$rc out=$out err=$err"
      return 1
    fi
    run_set_owner root "$owner" --set-owner "$bad_acct"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Choose an existing non-root account for --set-owner."* || -e "$root/accounts" || -s "$sudo_log" ]]; then
      echo "live bad account '$bad_acct': rc=$rc out=$out err=$err"
      return 1
    fi
  done
  run_set_owner user "$owner" --set-owner nssfail --dry-run
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != *"Could not verify account 'nssfail' for --set-owner (getent exited 3)."* ||
    "$err" == *"Choose an existing non-root account"* || -e "$root/accounts" || -s "$sudo_log" ]]; then
    echo "dry-run getent failure 'nssfail': rc=$rc out=$out err=$err"
    return 1
  fi
  run_set_owner root "$owner" --set-owner nssfail
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != *"Could not verify account 'nssfail' for --set-owner (getent exited 3)."* ||
    "$err" == *"Choose an existing non-root account"* || -e "$root/accounts" || -s "$sudo_log" ]]; then
    echo "live getent failure 'nssfail': rc=$rc out=$out err=$err"
    return 1
  fi

  # 3. --dry-run previews: absent, existing readable, unreadable, corrupt, and unsafe owner-uid.
  owner="$root/preview_absent/etc/lightxdm/owner-uid"
  mkdir -p "$root/preview_absent/etc"
  run_set_owner user "$owner" --set-owner alice --dry-run
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to alice (UID 1001)." ||
    "$err" != *"Machine login owner: unassigned."* || -e "$root/preview_absent/etc/lightxdm" || -s "$sudo_log" ]]; then
    echo "preview absent dir: rc=$rc out=$out err=$err"
    return 1
  fi
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  run_set_owner user "$owner" --dry-run --set-owner alice
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to alice (UID 1001)." ||
    "$err" != *"Machine login owner: unassigned."* || -e "$owner" || -s "$sudo_log" ]]; then
    echo "preview empty dir: rc=$rc out=$out err=$err"
    return 1
  fi

  owner="$root/preview_existing/etc/lightxdm/owner-uid"
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  printf '1001\n' >"$owner"
  chmod 644 "$owner"
  run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to bob (UID 1002)." ||
    "$err" != *"Machine login owner: UID 1001 (alice)."* || "$(<"$owner")" != "1001" || -s "$sudo_log" ]]; then
    echo "preview existing readable: rc=$rc out=$out err=$err"
    return 1
  fi
  printf '1999\n' >"$owner"
  run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to bob (UID 1002)." ||
    "$err" != *"Machine login owner: UID 1999."* || "$err" == *"1999 ("* || -s "$sudo_log" ]]; then
    echo "preview existing unmapped UID: rc=$rc out=$out err=$err"
    return 1
  fi

  if [[ $EUID -ne 0 ]]; then
    owner="$root/preview_unreadable/etc/lightxdm/owner-uid"
    dir="${owner%/*}"
    mkdir -p "$dir"
    chmod 755 "$dir"
    printf '1001\n' >"$owner"
    chmod 000 "$owner"
    run_set_owner user "$owner" --set-owner bob --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Machine login owner: unknown (needs root to inspect $owner)."* ||
      "$err" == *"Permission denied"* || -s "$sudo_log" ]]; then
      echo "preview unreadable file: rc=$rc out=$out err=$err"
      return 1
    fi
    chmod 644 "$owner"
    chmod 000 "$dir"
    run_set_owner user "$owner" --set-owner bob --dry-run
    chmod 755 "$dir"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Machine login owner: unknown (needs root to inspect $owner)."* ||
      "$err" == *"Permission denied"* || -s "$sudo_log" ]]; then
      echo "preview unreadable dir: rc=$rc out=$out err=$err"
      return 1
    fi
    rm -rf -- "$dir"
    chmod 000 "$root/preview_unreadable/etc"
    run_set_owner user "$owner" --set-owner bob --dry-run
    chmod 755 "$root/preview_unreadable/etc"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Machine login owner: unknown (needs root to inspect $owner)."* ||
      "$err" == *"Permission denied"* || -s "$sudo_log" ]]; then
      echo "preview unsearchable parent dir: rc=$rc out=$out err=$err"
      return 1
    fi
  fi

  owner="$root/preview_corrupt/etc/lightxdm/owner-uid"
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  for corrupt_val in "not-a-uid" "0" $'1001\n1002' ""; do
    if [[ -n "$corrupt_val" ]]; then
      printf '%s\n' "$corrupt_val" >"$owner"
    else
      : >"$owner"
    fi
    chmod 644 "$owner"
    run_set_owner user "$owner" --set-owner bob --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Cannot read a single non-root UID from $owner."* || -s "$sudo_log" ]]; then
      echo "preview corrupt '$corrupt_val': rc=$rc out=$out err=$err"
      return 1
    fi
  done

  owner="$root/preview_unsafe/etc/lightxdm/owner-uid"
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  printf '1001\n' >"$root/preview_unsafe/target"
  ln -s "$root/preview_unsafe/target" "$owner"
  run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Unsafe machine login owner record $owner."* || -s "$sudo_log" ]]; then
    echo "preview symlink record: rc=$rc out=$out err=$err"
    return 1
  fi
  rm -f "$owner"
  printf '1001\n' >"$owner"
  chmod 666 "$owner"
  run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Unsafe machine login owner record $owner."* || -s "$sudo_log" ]]; then
    echo "preview world-writable record: rc=$rc out=$out err=$err"
    return 1
  fi
  chmod 644 "$owner"
  STUB_OWNER_PATH_UID=1001 run_set_owner user "$owner" --set-owner bob --dry-run
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Unsafe machine login owner directory ${owner%/*}."* || -s "$sudo_log" ]]; then
    echo "preview non-root owner dir: rc=$rc out=$out err=$err"
    return 1
  fi

  # 4. Non-root live refusal prints the sudo hint without modifying state.
  if [[ $EUID -ne 0 ]]; then
    owner="$root/nonroot_absent/etc/lightxdm/owner-uid"
    mkdir -p "$root/nonroot_absent/etc"
    run_set_owner user "$owner" --set-owner alice
    if [[ $rc -ne 1 || -n "$out" ||
      "$err" != *"Machine login owner: unassigned."* ||
      "$err" != *"Run sudo $CMD_INSTALL --set-owner alice to assign the machine login configuration."* ||
      -e "$root/nonroot_absent/etc/lightxdm" || -s "$sudo_log" ]]; then
      echo "non-root absent: rc=$rc out=$out err=$err"
      return 1
    fi

    owner="$root/nonroot_existing/etc/lightxdm/owner-uid"
    mkdir -p "${owner%/*}"
    chmod 755 "${owner%/*}"
    printf '1001\n' >"$owner"
    chmod 644 "$owner"
    run_set_owner user "$owner" --set-owner bob
    if [[ $rc -ne 1 || -n "$out" ||
      "$err" != *"Machine login owner: UID 1001 (alice)."* ||
      "$err" != *"Run sudo $CMD_INSTALL --set-owner bob to assign the machine login configuration."* ||
      "$(<"$owner")" != "1001" || -s "$sudo_log" ]]; then
      echo "non-root existing: rc=$rc out=$out err=$err"
      return 1
    fi
  fi

  # 5. Root initial assignment, idempotent reassignment (inode preserved), transfer, and corrupt refusal.
  owner="$root/live/etc/lightxdm/owner-uid"
  dir="${owner%/*}"
  mkdir -p "$root/live/etc"
  old_umask="$(umask)"
  umask 077
  run_set_owner root "$owner" --set-owner alice
  umask "$old_umask"
  temps="$(find "$dir" -maxdepth 1 -name '*.??????' 2>/dev/null | tr '\n' ' ')"
  if [[ $rc -ne 0 || -n "$out" || ! -f "$owner" || -L "$owner" ||
    "$(<"$owner")" != "1001" ||
    "$(command -p stat -c %a -- "$dir")" != "755" ||
    "$(command -p stat -c %a -- "$owner")" != "644" ||
    "$err" != *"Machine login owner: unassigned."* ||
    "$err" != *"Machine login owner: UID 1001."* ||
    "$(command -p stat -c %a -- "$dir/lock")" != 600 || "$(<"$dir/lock")" != 1001 || -e "$root/home/lock-was-free" ||
    -n "$temps" || -s "$sudo_log" ]]; then
    echo "live initial assign: rc=$rc out=$out err=$err temps=$temps lock=$(<"$dir/lock")"
    return 1
  fi

  before_inode="$(command -p stat -c %i -- "$owner")"
  # The owner before keeps the old lock file open; a lock on it must not count any more.
  exec 8<"$dir/lock"
  run_set_owner root "$owner" --set-owner alice
  after_inode="$(command -p stat -c %i -- "$owner")"
  temps="$(find "$dir" -maxdepth 1 -name '.owner-uid.*' 2>/dev/null | tr '\n' ' ')"
  if [[ $rc -ne 0 || -n "$out" || "$after_inode" != "$before_inode" ||
    "$(<"$owner")" != "1001" || "$(command -p stat -c %a -- "$owner")" != "644" ||
    "$err" != *"Machine login owner: UID 1001 (alice)."* ||
    "$err" != *"Machine login owner: UID 1001."* ||
    -n "$temps" || -s "$sudo_log" ]]; then
    echo "live idempotent alice: rc=$rc inodes=$before_inode/$after_inode out=$out err=$err temps=$temps"
    return 1
  fi

  run_set_owner root "$owner" --set-owner bob
  after_inode="$(command -p stat -c %i -- "$owner")"
  temps="$(find "$dir" -maxdepth 1 -name '*.??????' 2>/dev/null | tr '\n' ' ')"
  if [[ $rc -ne 0 || -n "$out" || "$after_inode" == "$before_inode" ||
    "$(<"$owner")" != "1002" || "$(command -p stat -c %a -- "$owner")" != "644" ||
    "$err" != *"Machine login owner: UID 1001 (alice)."* ||
    "$err" != *"Machine login owner: UID 1002."* ||
    "$dir/lock" -ef /dev/fd/8 || "$(command -p stat -c %a -- "$dir/lock")" != 600 ||
    "$(<"$dir/lock")" != 1002 || -e "$root/home/lock-was-free" ||
    -n "$temps" || -s "$sudo_log" ]]; then
    echo "live transfer to bob: rc=$rc inodes=$before_inode/$after_inode out=$out err=$err temps=$temps lock=$(<"$dir/lock")"
    return 1
  fi
  exec 8<&-

  # The command that a failed lock names repairs a lock file that has the wrong mode.
  chmod 644 "$dir/lock"
  run_set_owner root "$owner" --set-owner bob
  if [[ $rc -ne 0 || "$(command -p stat -c %a -- "$dir/lock")" != 600 || "$(<"$dir/lock")" != 1002 ]]; then
    echo "live lock mode: rc=$rc out=$out err=$err mode=$(command -p stat -c %a -- "$dir/lock") lock=$(<"$dir/lock")"
    return 1
  fi

  # %z: a run with nothing to change must not touch the modes either.
  before_inode="$(command -p stat -c '%i %z' -- "$dir" "$owner")"
  run_set_owner root "$owner" --set-owner bob
  after_inode="$(command -p stat -c '%i %z' -- "$dir" "$owner")"
  if [[ $rc -ne 0 || -n "$out" || "$after_inode" != "$before_inode" ||
    "$(<"$owner")" != "1002" ||
    "$err" != *"Machine login owner: UID 1002 (bob)."* ||
    "$err" != *"Machine login owner: UID 1002."* || -s "$sudo_log" ]]; then
    echo "live idempotent bob: rc=$rc inodes=$before_inode/$after_inode out=$out err=$err"
    return 1
  fi

  owner="$root/live_corrupt/etc/lightxdm/owner-uid"
  mkdir -p "${owner%/*}"
  chmod 755 "${owner%/*}"
  printf 'corrupt\n' >"$owner"
  chmod 644 "$owner"
  run_set_owner root "$owner" --set-owner alice
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != *"Cannot read a single non-root UID from $owner."* ||
    "$(<"$owner")" != "corrupt" || -s "$sudo_log" ]]; then
    echo "live corrupt refusal: rc=$rc out=$out err=$err"
    return 1
  fi

  # v1.1.0 created the directory with the caller's umask: a live assignment opens it, a refusal or a preview does not.
  owner="$root/live_closed/etc/lightxdm/owner-uid"
  dir="${owner%/*}"
  mkdir -p "$dir"
  chmod 700 "$dir"
  run_set_owner root "$owner" --set-owner alice
  modes="$(command -p stat -c %a -- "$dir" "$owner" | tr '\n' ' ')"
  if [[ $rc -ne 0 || -n "$out" || "$modes" != "755 644 " || "$(<"$owner")" != "1001" || -s "$sudo_log" ]]; then
    echo "live closed dir: rc=$rc modes=$modes out=$out err=$err"
    return 1
  fi

  chmod 700 "$dir"
  chmod 600 "$owner"
  before_inode="$(command -p stat -c %i -- "$owner")"
  run_set_owner root "$owner" --set-owner alice --dry-run
  modes="$(command -p stat -c %a -- "$dir" "$owner" | tr '\n' ' ')"
  if [[ $rc -ne 0 || "$out" != "Would assign machine login configuration to alice (UID 1001)." ||
    "$modes" != "700 600 " || -s "$sudo_log" ]]; then
    echo "root preview closed dir: rc=$rc modes=$modes out=$out err=$err"
    return 1
  fi
  run_set_owner root "$owner" --set-owner alice
  after_inode="$(command -p stat -c %i -- "$owner")"
  modes="$(command -p stat -c %a -- "$dir" "$owner" | tr '\n' ' ')"
  if [[ $rc -ne 0 || -n "$out" || "$modes" != "755 644 " || "$after_inode" != "$before_inode" ||
    "$(<"$owner")" != "1001" || -s "$sudo_log" ]]; then
    echo "live closed dir and record: rc=$rc modes=$modes inodes=$before_inode/$after_inode out=$out err=$err"
    return 1
  fi

  printf 'corrupt\n' >"$owner"
  chmod 700 "$dir"
  chmod 600 "$owner"
  run_set_owner root "$owner" --set-owner alice
  modes="$(command -p stat -c %a -- "$dir" "$owner" | tr '\n' ' ')"
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Cannot read a single non-root UID from $owner."* ||
    "$modes" != "700 600 " || "$(<"$owner")" != "corrupt" || -s "$sudo_log" ]]; then
    echo "live closed corrupt refusal: rc=$rc modes=$modes out=$out err=$err"
    return 1
  fi

  mkdir -p "$root/live_sym/etc" "$root/live_sym/target"
  ln -s "$root/live_sym/target" "$root/live_sym/etc/lightxdm"
  owner="$root/live_sym/etc/lightxdm/owner-uid"
  run_set_owner root "$owner" --set-owner alice
  if [[ $rc -ne 1 || -n "$out" ||
    "$err" != *"Cannot lock the machine login configuration in ${owner%/*}."* ||
    -e "$root/live_sym/target/owner-uid" || -s "$sudo_log" ]]; then
    echo "live symlink dir refusal: rc=$rc out=$out err=$err"
    return 1
  fi
)
if output="$(set_owner_cli_case 2>&1)"; then
  pass "install.sh --set-owner validates args/accounts, refuses non-root with sudo hint, previews owner-uid states, and reassigns idempotently"
else
  fail "install.sh --set-owner standalone CLI checks (output=$output)"
fi

# Non-owner install.sh --autologin and --password-login are refused both before preview/sudo
# (plan_install_owner) and after a deferred claim_install_owner probe finds hidden legacy state.
non_owner_install_login_case() (
  local root="$TMP_DIR/non_owner_install_login"
  local bin="$root/bin" sudo_log="$root/sudo.log" out_f="$root/stdout" err_f="$root/stderr"
  local actor_uid="$((EUID == 0 ? 1002 : EUID))" other_uid=""
  local out="" err="" rc=0 c="" before="" login_before="" flag_set="" want_err=""
  local -a argv=()
  other_uid="$((actor_uid + 1))"

  rm -rf -- "$root"
  mkdir -p "$bin" || return 1
  trap 'chmod -R u+rwx -- "$root" 2>/dev/null || true' EXIT

  cat >"$bin/getent" <<'EOF' || return 1
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:testuser | passwd:"$NOIL_ACTOR_UID") printf 'testuser:x:%s:%s::%s:/bin/bash\n' "$NOIL_ACTOR_UID" "$NOIL_ACTOR_UID" "$HOME" ;;
  passwd:owneruser | passwd:"$NOIL_OTHER_UID") printf 'owneruser:x:%s:%s::/home/owneruser:/bin/bash\n' "$NOIL_OTHER_UID" "$NOIL_OTHER_UID" ;;
  *) exit 2 ;;
esac
EOF
  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${NOIL_SUDO_LOG:?}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
IFS=: read -r -a priv_files <<<"${NOIL_PRIV_FILES:-}"
locked_files=()
for f in "${priv_files[@]}"; do
  if [[ -n "$f" && -f "$f" && ! -L "$f" && "$(command -p stat -c %a -- "$f")" == 0 ]]; then
    locked_files+=("$f")
    chmod 600 -- "$f"
  fi
done
"$@"
rc=$?
for f in "${locked_files[@]}"; do
  if [[ -f "$f" && ! -L "$f" ]]; then
    chmod 000 -- "$f"
  fi
done
exit "$rc"
EOF
  chmod +x "$bin/getent" "$bin/sudo" || return 1

  run_noil() {
    local dir="$1" pfiles="$2"
    shift 2
    # env stops parsing options at the first NAME=value, so every -u goes before any assignment.
    local -a unset_env=(-u SUDO_UID -u SUDO_USER) set_env=()
    if [[ $EUID -eq 0 ]]; then
      unset_env=()
      set_env=(SUDO_UID="$actor_uid" SUDO_USER=testuser)
    fi
    : >"$sudo_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS "${unset_env[@]}" -u XDG_STATE_HOME -u XDG_CONFIG_HOME -u ZDOTDIR "${set_env[@]}" \
      HOME="$dir/home" USER=testuser PATH="$bin:$STUB_BIN:$PATH" \
      NOIL_ACTOR_UID="$actor_uid" NOIL_OTHER_UID="$other_uid" \
      NOIL_SUDO_LOG="$sudo_log" NOIL_PRIV_FILES="$pfiles" \
      MACHINE_OWNER_FILE="$dir/etc/lightxdm/owner-uid" \
      LOGIN_FILE="$dir/etc/pam.d/login" \
      PAM_KEYRING_STATE="$dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$dir/etc/lightxdm/disabled-display-managers" \
      GNOME_SESSION_TYPE_DEST="$dir/etc/lightxdm/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$dir/getty.d" \
      OVERRIDE_DIR="$dir/getty.d" \
      DISPLAY_MANAGER_LINK="$dir/display-manager.service" \
      POLKIT_RULE="$dir/polkit" \
      SYSTEMD_RUN_DIR="$dir/no-systemd" \
      bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
  }

  # 1. Machine owned by another user: both --dry-run and live --autologin / --password-login stop at plan check without sudo or writes.
  c="$root/owned_by_other"
  mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" || return 1
  chmod 755 -- "$c/etc/lightxdm" || return 1
  printf '%s\n' "$other_uid" >"$c/etc/lightxdm/owner-uid" || return 1
  chmod 644 -- "$c/etc/lightxdm/owner-uid" || return 1
  printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' 'session    include      system-local-login' \
    >"$c/etc/pam.d/login" || return 1
  cat >"$c/getty.d/lightxdm-autologin.conf" <<'EOF' || return 1
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin owneruser --noclear %I $TERM
EOF
  printf 'unchanged\n' >"$c/home/sentinel" || return 1
  before="$(sha256sum -- "$c/etc/lightxdm/owner-uid" "$c/etc/pam.d/login" "$c/getty.d/lightxdm-autologin.conf" "$c/home/sentinel")" || return 1
  want_err="=> Machine login owner: UID $other_uid (owneruser). Shared login configuration is skipped for testuser (UID $actor_uid). The requested login change requires the machine login owner."

  for flag_set in \
    "--dry-run --de xfce --no-packages --no-keyring --autologin" \
    "--de xfce --no-packages --no-keyring --autologin" \
    "--dry-run --de xfce --no-packages --password-login" \
    "--de xfce --no-packages --password-login"; do
    read -r -a argv <<<"$flag_set"
    run_noil "$c" "" "${argv[@]}"
    if [[ $rc -ne 1 || -n "$out" || "$err" != "$want_err" || -s "$sudo_log" ||
      -e "$c/home/.bash_profile" || -e "$c/home/.xinitrc" || -e "$c/home/.local" ]] ||
      [[ "$(sha256sum -- "$c/etc/lightxdm/owner-uid" "$c/etc/pam.d/login" "$c/getty.d/lightxdm-autologin.conf" "$c/home/sentinel" 2>/dev/null)" != "$before" ]]; then
      echo "owned_by_other ($flag_set): rc=$rc out=$out err=$err sudo=$(<"$sudo_log")"
      return 1
    fi
  done

  # 2. Each readable trace of an earlier install outside the home requires adoption before either login change.
  local legacy_case artifact home_before
  for legacy_case in pam-backup polkit-rule polkit-bak polkit-absent dm-record pam-keyring pam-login-base \
    gnome-session-type autologin-dropin legacy-override lightxde-backup; do
    c="$root/unowned_$legacy_case"
    mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" || return 1
    chmod 755 -- "$c/etc/lightxdm" || return 1
    write_stock_login "$c/etc/pam.d/login" || return 1
    case "$legacy_case" in
      pam-backup)
        artifact="$c/etc/pam.d/login.lightxdm.bak"
        cp -- "$c/etc/pam.d/login" "$artifact" || return 1
        ;;
      polkit-rule)
        artifact="$c/polkit"
        cp -- "$POLKIT_RULE_SRC" "$artifact" || return 1
        ;;
      polkit-bak | polkit-absent)
        artifact="$c/polkit.lightxdm.${legacy_case#polkit-}"
        : >"$artifact" || return 1
        ;;
      dm-record)
        artifact="$c/etc/lightxdm/disabled-display-managers"
        printf 'sddm.service\n' >"$artifact" || return 1
        ;;
      pam-keyring)
        artifact="$c/etc/lightxdm/pam-keyring"
        printf 'gnome\n' >"$artifact" || return 1
        ;;
      pam-login-base)
        artifact="$c/etc/lightxdm/pam-login-base"
        sha256sum <"$c/etc/pam.d/login" >"$artifact" || return 1
        ;;
      gnome-session-type)
        artifact="$c/etc/lightxdm/gnome-session-type.conf"
        cp -- "$REPO_ROOT/pam/gnome-session-type.conf" "$artifact" || return 1
        ;;
      autologin-dropin | legacy-override)
        artifact="$c/getty.d/lightxdm-autologin.conf"
        [[ "$legacy_case" == autologin-dropin ]] || artifact="$c/getty.d/override.conf"
        cp -- "$root/owned_by_other/getty.d/lightxdm-autologin.conf" "$artifact" || return 1
        ;;
      lightxde-backup)
        artifact="$c/etc/pam.d/login.lightxde.bak.1751000000"
        cp -- "$c/etc/pam.d/login" "$artifact" || return 1
        ;;
    esac
    printf 'unchanged\n' >"$c/home/sentinel" || return 1
    home_before="$(cd "$c/home" && find . | LC_ALL=C sort)" || return 1
    before="$(sha256sum -- "$c/etc/pam.d/login" "$artifact" "$c/home/sentinel")" || return 1

    for flag_set in \
      "--dry-run --de xfce --no-packages --no-keyring --autologin" \
      "--de xfce --no-packages --password-login"; do
      read -r -a argv <<<"$flag_set"
      run_noil "$c" "" "${argv[@]}"
      if [[ $rc -ne 1 || -n "$out" ||
        "$err" != *"Machine login owner: unassigned."* || "$err" != *"--set-owner <user>"* ||
        "$err" != *"Shared login configuration is skipped for testuser (UID $actor_uid). The requested login change requires the machine login owner."* ||
        -s "$sudo_log" || -e "$c/etc/lightxdm/owner-uid" || "$(cd "$c/home" && find . | LC_ALL=C sort)" != "$home_before" ]] ||
        [[ "$(sha256sum -- "$c/etc/pam.d/login" "$artifact" "$c/home/sentinel" 2>/dev/null)" != "$before" ]]; then
        echo "$legacy_case ($flag_set): rc=$rc out=$out err=$err sudo=$(<"$sudo_log")"
        return 1
      fi
    done
  done

  # 3. Deferred claim_install_owner failure: root-only (mode-000) LOGIN_FILE hides a legacy managed
  # PAM line until sudo runs, so the post-claim guard must still refuse --autologin and --password-login.
  if [[ $EUID -ne 0 ]]; then
    c="$root/deferred_unowned"
    mkdir -p "$c/etc/lightxdm" "$c/etc/pam.d" "$c/getty.d" "$c/home" || return 1
    chmod 755 -- "$c/etc/lightxdm" || return 1
    printf '%s\n' '#%PAM-1.0' 'auth       include      system-local-login' \
      'auth       [default=ignore]   pam_gnome_keyring.so' 'session    include      system-local-login' \
      >"$c/etc/pam.d/login" || return 1
    login_before="$(sha256sum -- "$c/etc/pam.d/login")" || return 1
    chmod 000 -- "$c/etc/pam.d/login" || return 1
    printf 'unchanged\n' >"$c/home/sentinel" || return 1

    for flag_set in \
      "--de xfce --no-packages --no-keyring --autologin" \
      "--de xfce --no-packages --password-login"; do
      read -r -a argv <<<"$flag_set"
      run_noil "$c" "$c/etc/pam.d/login" "${argv[@]}"
      if [[ $rc -ne 1 || -n "$out" || ! -s "$sudo_log" ||
        "$err" != *"Machine login owner: unassigned."* ||
        "$err" != *"Shared login configuration is skipped for testuser (UID $actor_uid). The requested login change requires the machine login owner."* ||
        -e "$c/etc/lightxdm/owner-uid" || -e "$c/getty.d/lightxdm-autologin.conf" ||
        -e "$c/home/.bash_profile" || -e "$c/home/.xinitrc" || -e "$c/home/.local" ||
        "$(<"$c/home/sentinel")" != unchanged ]]; then
        chmod 644 -- "$c/etc/pam.d/login"
        echo "deferred_unowned ($flag_set): rc=$rc out=$out err=$err sudo=$(<"$sudo_log")"
        return 1
      fi
    done
    chmod 644 -- "$c/etc/pam.d/login" || return 1
    if [[ "$(sha256sum -- "$c/etc/pam.d/login" 2>/dev/null)" != "$login_before" ]]; then
      echo "deferred_unowned: LOGIN_FILE changed"
      return 1
    fi
  fi
)
if output="$(non_owner_install_login_case 2>&1)"; then
  pass "install.sh refuses --autologin and --password-login for non-owners before preview/sudo and after deferred claim failure without modifying files"
else
  fail "install.sh non-owner --autologin / --password-login guard (output=$output)"
fi

# Built-in --pam-only --de <id> --no-keyring does not require HOME or install-choices,
# whereas omitting --no-keyring or targeting a custom desktop still refuses unset/missing HOME.
pam_only_no_keyring_home_case() (
  local root="$TMP_DIR/pam_only_no_keyring_home"
  local bin="$root/bin" owner_dir="$root/etc/lightxdm" owner_file="$root/etc/lightxdm/owner-uid"
  local login_file="$root/etc/pam.d/login" gnome_conf="$root/etc/lightxdm/gnome-session-type.conf"
  local missing_home="$root/missing_home" sym_target="$root/sym_state_target" sym_state="$root/sym_state"
  local sudo_log="$root/sudo.log" out_f="$root/stdout" err_f="$root/stderr"
  local actor_uid="$((EUID == 0 ? 1000 : EUID))"
  local out="" err="" rc=0 home_mode="" de="" want_home=""

  rm -rf -- "$root"
  mkdir -p "$bin" "$owner_dir" "$root/etc/pam.d" "$sym_target" || return 1
  chmod 755 -- "$owner_dir" || return 1
  printf '%s\n' "$actor_uid" >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  ln -s "$sym_target" "$sym_state" || return 1

  cat >"$root/stock_login" <<'EOF' || return 1
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
session    include      system-local-login
password   include      system-local-login
EOF
  cp -- "$root/stock_login" "$login_file" || return 1

  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PONK_SUDO_LOG:?}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
exec "$@"
EOF
  chmod +x "$bin/sudo" || return 1

  run_ponk() {
    local mode="$1"
    shift
    # env stops parsing options at the first NAME=value, so every -u goes before any assignment.
    local -a unset_env=(-u SUDO_UID -u SUDO_USER) set_env=()
    if [[ $EUID -eq 0 ]]; then
      unset_env=()
      set_env=(SUDO_UID="$actor_uid" SUDO_USER=testuser)
    fi
    case "$mode" in
      unset) unset_env+=(-u HOME -u XDG_STATE_HOME) ;;
      missing) unset_env+=(-u XDG_STATE_HOME) set_env+=(HOME="$missing_home") ;;
      unset-sym-xdg) unset_env+=(-u HOME) set_env+=(XDG_STATE_HOME="$sym_state") ;;
    esac
    : >"$sudo_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS "${unset_env[@]}" -u XDG_CONFIG_HOME -u ZDOTDIR "${set_env[@]}" \
      USER=testuser PATH="$bin:$STUB_BIN:$PATH" \
      PONK_SUDO_LOG="$sudo_log" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$login_file" \
      PAM_KEYRING_STATE="$owner_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$owner_dir/pam-login-base" \
      DM_STATE_FILE="$owner_dir/disabled-display-managers" \
      GNOME_SESSION_TYPE_DEST="$gnome_conf" \
      AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
      OVERRIDE_DIR="$root/getty.d" \
      DISPLAY_MANAGER_LINK="$root/display-manager.service" \
      POLKIT_RULE="$root/polkit" \
      bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
  }

  # 1. Built-in --pam-only --de <id> --no-keyring --dry-run succeeds with unset HOME, missing HOME,
  # and unset HOME + symlinked XDG_STATE_HOME without invoking sudo or creating any directory.
  for de in gnome xfce; do
    for home_mode in unset missing unset-sym-xdg; do
      run_ponk "$home_mode" --pam-only --de "$de" --no-keyring --dry-run
      if [[ $rc -ne 0 || -n "$err" || -s "$sudo_log" ||
        "$out" != *"Desktop: $de (--pam-only:"* ||
        "$out" != *"PAM keyring: skipped (--no-keyring)"* ||
        ( "$de" == gnome && "$out" != *"# lightXDM: GNOME on TTY1 needs a wayland session type"* ) ||
        ( "$de" == xfce && "$out" != *"no GNOME configuration to remove"* ) ||
        -e "$missing_home" || -e "$sym_target/lightxdm" ]] ||
        ! cmp -s -- "$login_file" "$root/stock_login"; then
        echo "dry-run $de ($home_mode): rc=$rc out=$out err=$err sudo=$(<"$sudo_log")"
        return 1
      fi
    done
  done

  # 2. Live built-in --pam-only --de <id> --no-keyring applies and removes GNOME PAM with unset/missing HOME.
  if [[ $EUID -ne 0 ]]; then
    run_ponk unset --pam-only --de gnome --no-keyring
    if [[ $rc -ne 0 || -n "$out" || ! -s "$sudo_log" ||
      "$err" != *"Skipping keyring PAM configuration (--no-keyring)."* ||
      "$err" != *"Configured GNOME session type in $login_file for gnome."* ||
      "$err" != *"Done (--pam-only):"* || "$err" == *"Refusing unsafe home directory"* ||
      ! -f "$gnome_conf" || -e "$missing_home" ]] ||
      ! grep -Fq -- '# lightXDM: GNOME on TTY1 needs a wayland session type' "$login_file" ||
      grep -Eq 'pam_(gnome_keyring|kwallet5)\.so' "$login_file" ||
      ! cmp -s -- "${login_file}.lightxdm.bak" "$root/stock_login"; then
      echo "live gnome unset HOME: rc=$rc out=$out err=$err"
      return 1
    fi

    run_ponk missing --pam-only --de xfce --no-keyring
    if [[ $rc -ne 0 || -n "$out" || ! -s "$sudo_log" ||
      "$err" != *"Skipping keyring PAM configuration (--no-keyring)."* ||
      "$err" != *"Done (--pam-only):"* || "$err" == *"Refusing unsafe home directory"* ||
      -e "$gnome_conf" || -e "$missing_home" ]] ||
      grep -Fq -- '# lightXDM: GNOME on TTY1 needs a wayland session type' "$login_file"; then
      echo "live xfce missing HOME: rc=$rc out=$out err=$err"
      return 1
    fi

    cp -- "$root/stock_login" "$login_file" || return 1
    rm -f -- "${login_file}.lightxdm.bak" "$gnome_conf"
  fi

  # 3. Controls: omitting --no-keyring or targeting a custom DE still refuses unset/missing HOME.
  for home_mode in unset missing; do
    want_home="<unset>"
    [[ "$home_mode" == unset ]] || want_home="$missing_home"

    run_ponk "$home_mode" --pam-only --de gnome --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != "=> Refusing unsafe home directory: $want_home" ||
      -s "$sudo_log" || -e "$missing_home" ]] ||
      ! cmp -s -- "$login_file" "$root/stock_login"; then
      echo "control keyring enabled ($home_mode): rc=$rc out=$out err=$err"
      return 1
    fi

    run_ponk "$home_mode" --pam-only --de sway --no-keyring --dry-run
    if [[ $rc -ne 1 || -n "$out" || "$err" != "=> Refusing unsafe home directory: $want_home" ||
      -s "$sudo_log" || -e "$missing_home" ]] ||
      ! cmp -s -- "$login_file" "$root/stock_login"; then
      echo "control custom DE ($home_mode): rc=$rc out=$out err=$err"
      return 1
    fi
  done
)
if output="$(pam_only_no_keyring_home_case 2>&1)"; then
  pass "install.sh --pam-only --de <builtin> --no-keyring works with unset or missing HOME while keyring/custom-DE runs still refuse it"
else
  fail "install.sh --pam-only --no-keyring with unset/missing HOME (output=$output)"
fi

# --update refuses while install-pending (update=0) names a different desktop than install-choices,
# without invoking sudo or touching dotfiles; same desktop, update=1, and symlinks are not refused,
# and a successful install.sh --de <saved> clears the marker so --update and --doctor pass again.
update_install_pending_case() (
  local root="$TMP_DIR/update_install_pending"
  local home="$root/home" state="$root/state" bin="$root/bin" etc="$root/etc"
  local sudo_log="$root/sudo.log" owner_file="$etc/lightxdm/owner-uid" dry_owner_file="$etc/lightxdm/self-owner-uid"
  local choices="$state/lightxdm/install-choices" pending="$state/lightxdm/install-pending"
  local rc out xinit_before want_refusal
  mkdir -p "$home" "$state/lightxdm" "$bin" "$etc/pam.d" "$etc/lightxdm" "$root/dm" "$root/getty.d"
  chmod 755 "$etc/lightxdm"
  cat >"$bin/sudo" <<EOF
#!/usr/bin/env bash
echo "sudo \$*" >>"$sudo_log"
exec "\$@"
EOF
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
printf '%s:x:1000:1000::%s:/bin/bash\n' "${2:-testuser}" "$HOME"
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startxfce4"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/xfce4-session"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/sway"
  chmod +x "$bin"/{sudo,getent,startx,startxfce4,xfce4-session,i3,sway}
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$etc/pam.d/login"
  printf '%s\n' "$((EUID + 2000))" >"$owner_file"
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$dry_owner_file"
  chmod 644 "$dry_owner_file"

  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$home/.bash_profile"
  chmod 755 "$home/.xinitrc"
  xinit_before="$(sha256sum <"$home/.xinitrc")"

  run_uip() {
    : >"$sudo_log"
    rc=0
    out="$(
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u XDG_RUNTIME_DIR \
        HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$owner_file" \
        LOGIN_FILE="$etc/pam.d/login" \
        PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
        GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
        DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
        DISPLAY_MANAGER_LINK="$root/dm/display-manager.service" \
        AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
        bash "$REPO_ROOT/install.sh" "$@" 2>&1
    )" || rc=$?
  }

  check_keep_dry_run() {
    local label="$1" refusal="$2" saved_de="$3" expect_no_pkg="$4" expect_no_kr="$5" expect_pam="${6:-}"
    local prefix=", or keep de=${saved_de}: " keep_cmd="" keep_flags="" dry_out="" dry_rc=0
    local -a keep_argv=() actor_env=(-u SUDO_USER -u SUDO_UID)
    if [[ $EUID -eq 0 ]]; then
      actor_env=(SUDO_USER=testuser SUDO_UID=1000)
    fi
    if [[ "$refusal" != *"$prefix"* ]]; then
      echo "$label: missing keep prefix in refusal: $refusal"
      return 1
    fi
    keep_cmd="${refusal#*"$prefix"}"
    if [[ "$keep_cmd" != "$CMD_INSTALL "* ]]; then
      echo "$label: unexpected keep command: $keep_cmd"
      return 1
    fi
    keep_flags="${keep_cmd#"$CMD_INSTALL "}"
    read -r -a keep_argv <<<"$keep_flags"
    : >"$sudo_log"
    dry_out="$(
      env -u SHELLOPTS -u XDG_CONFIG_HOME -u ZDOTDIR -u XDG_RUNTIME_DIR "${actor_env[@]}" \
        HOME="$home" XDG_STATE_HOME="$state" USER=testuser PATH="$bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$dry_owner_file" \
        LOGIN_FILE="$etc/pam.d/login" \
        PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
        GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
        DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
        DISPLAY_MANAGER_LINK="$root/dm/display-manager.service" \
        AUTOLOGIN_DROPIN_DIR="$root/getty.d" \
        bash "$REPO_ROOT/install.sh" "${keep_argv[@]}" --dry-run 2>&1
    )" || dry_rc=$?
    if [[ $dry_rc -ne 0 || -s "$sudo_log" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "$label: keep --dry-run failed (rc=$dry_rc, sudo=$(cat "$sudo_log"), out=$dry_out)"
      return 1
    fi
    if [[ $expect_no_pkg -eq 1 ]]; then
      if [[ "$dry_out" != *"Packages: skipped (--no-packages)"* ]]; then
        echo "$label: expected skipped packages preview (out=$dry_out)"
        return 1
      fi
    elif [[ "$dry_out" == *"Packages: skipped (--no-packages)"* || "$dry_out" != *$'\n'"Packages: "* ]]; then
      echo "$label: expected package installation preview (out=$dry_out)"
      return 1
    fi
    if [[ $expect_no_kr -eq 1 ]]; then
      if [[ "$dry_out" != *"PAM keyring: skipped (--no-keyring)"* ]]; then
        echo "$label: expected skipped keyring preview (out=$dry_out)"
        return 1
      fi
    else
      if [[ "$dry_out" == *"PAM keyring: skipped (--no-keyring)"* ]]; then
        echo "$label: unexpected skipped keyring preview (out=$dry_out)"
        return 1
      fi
      if [[ -n "$expect_pam" && "$dry_out" != *"$expect_pam"* ]]; then
        echo "$label: expected $expect_pam in preview (out=$dry_out)"
        return 1
      fi
    fi
  }

  # 1. Pending de=i3 (update=0) vs saved de=xfce (no_packages=1, no_keyring=1): --update and --update --dry-run refuse naming both remedies without sudo or dotfile edits, and keep keeps both saved flags.
  want_refusal="=> An install for de=i3 did not finish (saved install choices are still for de=xfce); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  local flag_set
  for flag_set in "--update" "--update --dry-run"; do
    local -a argv=()
    read -r -a argv <<<"$flag_set"
    if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
      continue
    fi
    run_uip "${argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "expected refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
  done
  check_keep_dry_run "xfce-no-pkg-no-kr" "$out" xfce 1 1 || return 1

  # 1b. With no install-choices, --update keeps the missing-choices error unchanged.
  mv -- "$choices" "$root/choices.saved"
  run_uip --update --dry-run
  mv -- "$root/choices.saved" "$choices"
  if [[ $rc -ne 1 || -s "$sudo_log" ||
    "$out" != "=> No saved install choices in $choices; run $CMD_INSTALL with your options first." ]]; then
    echo "no-choices refusal changed (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
    return 1
  fi

  # 1c. Pending custom de=sway (update=0) vs saved de=xfce (no_packages=1, no_keyring=1): finish keeps install_de_command for sway, keep preserves xfce's saved flags.
  want_refusal="=> An install for de=sway did not finish (saved install choices are still for de=xfce); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --no-packages --de sway $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce --no-packages --no-keyring"
  printf 'de=sway\nupdate=0\nstarted=1700000000\n' >"$pending"
  for flag_set in "--update" "--update --dry-run"; do
    local -a argv=()
    read -r -a argv <<<"$flag_set"
    if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
      continue
    fi
    run_uip "${argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "expected custom-pending refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
  done

  # 1d. Saved custom de=sway (no_packages=1, no_keyring=1) vs built-in pending de=i3 (update=0): keep preserves sway's saved flags in saved_install_args order.
  mkdir -p "$home/.config/lightxdm"
  printf '#!/usr/bin/env bash\nexec sway\n' >"$home/.config/lightxdm/.wayland-session-sway"
  printf 'de=sway\nno_packages=1\nno_keyring=1\n' >"$choices"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_refusal="=> An install for de=i3 did not finish (saved install choices are still for de=sway); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --de i3 $pending_note, or keep de=sway: $CMD_INSTALL --de sway --no-packages --no-keyring"
  for flag_set in "--update" "--update --dry-run"; do
    local -a argv=()
    read -r -a argv <<<"$flag_set"
    if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
      continue
    fi
    run_uip "${argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "expected custom-saved refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
  done
  check_keep_dry_run "sway-no-pkg-no-kr" "$out" sway 1 1 || return 1

  # 1e. Saved built-in de=xfce with no flags keeps the exact unchanged string and previews packages + PAM keyring.
  printf 'de=xfce\n' >"$choices"
  printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
  want_refusal="=> An install for de=i3 did not finish (saved install choices are still for de=xfce); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --de i3 $pending_note, or keep de=xfce: $CMD_INSTALL --de xfce"
  for flag_set in "--update" "--update --dry-run"; do
    local -a argv=()
    read -r -a argv <<<"$flag_set"
    if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
      continue
    fi
    run_uip "${argv[@]}"
    if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
      "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
      echo "expected no-flags refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
  done
  check_keep_dry_run "xfce-no-flags" "$out" xfce 0 0 pam_gnome_keyring.so || return 1

  # 1f. Saved custom de=sway with keyring=kwallet (with or without explicit no_packages=1) adds --no-packages and keeps --keyring kwallet.
  local sway_choices=""
  for sway_choices in $'de=sway\nkeyring=kwallet\n' $'de=sway\nno_packages=1\nkeyring=kwallet\n'; do
    printf '%s' "$sway_choices" >"$choices"
    printf 'de=i3\nupdate=0\nstarted=1700000000\n' >"$pending"
    want_refusal="=> An install for de=i3 did not finish (saved install choices are still for de=sway); refusing --update so it does not overwrite it. Finish it: $CMD_INSTALL --de i3 $pending_note, or keep de=sway: $CMD_INSTALL --de sway --no-packages --keyring kwallet"
    for flag_set in "--update" "--update --dry-run"; do
      local -a argv=()
      read -r -a argv <<<"$flag_set"
      if [[ $EUID -eq 0 && "$flag_set" == "--update" ]]; then
        continue
      fi
      run_uip "${argv[@]}"
      if [[ $rc -ne 1 || -s "$sudo_log" || "$out" != "$want_refusal" ||
        "$(sha256sum <"$home/.xinitrc")" != "$xinit_before" || ! -f "$pending" ]]; then
        echo "expected custom-kwallet refusal for '$flag_set' (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
        return 1
      fi
    done
    check_keep_dry_run "sway-kwallet" "$out" sway 1 0 pam_kwallet5.so || return 1
  done
  rm -f -- "$home/.config/lightxdm/.wayland-session-sway"
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"

  # 2. Pending update=1 (even with another de) and symlinked marker are not refused by --update.
  printf 'de=i3\nupdate=1\nstarted=1700000001\n' >"$pending"
  run_uip --update --dry-run
  if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
    echo "update=1 pending marker was unexpectedly refused (rc=$rc, out=$out)"
    return 1
  fi

  printf 'de=i3\nupdate=0\nstarted=1700000002\n' >"$root/outside_pending"
  rm -f -- "$pending"
  ln -s "$root/outside_pending" "$pending"
  run_uip --update --dry-run
  if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
    echo "symlinked pending marker was unexpectedly refused (rc=$rc, out=$out)"
    return 1
  fi
  rm -f -- "$pending"

  # 3. Pending same desktop (de=xfce, update=0) and unfinished update (de=xfce, update=1) are allowed and cleared on live --update.
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$home/.xinitrc"
  chmod 755 "$home/.xinitrc"
  local upd_flag
  for upd_flag in 0 1; do
    printf 'de=xfce\nupdate=%s\nstarted=1700000003\n' "$upd_flag" >"$pending"
    run_uip --update --dry-run
    if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
      echo "same-de update=$upd_flag dry-run failed (rc=$rc, out=$out)"
      return 1
    fi
    if [[ $EUID -ne 0 ]]; then
      run_uip --update
      if [[ $rc -ne 0 || -e "$pending" ]]; then
        echo "same-de update=$upd_flag live --update failed or left marker (rc=$rc, out=$out)"
        return 1
      fi
    fi
  done

  # 4. With pending de=i3 vs saved de=xfce, a successful install.sh --de xfce clears the marker
  # so --update and --doctor pass again.
  if [[ $EUID -ne 0 ]]; then
    printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
    cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$home/.xinitrc"
    chmod 755 "$home/.xinitrc"
    printf 'de=i3\nupdate=0\nstarted=1700000004\n' >"$pending"
    run_uip --de xfce
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$pending" ]] ||
      ! grep -Fxq 'de=xfce' "$choices"; then
      echo "install.sh --de xfce did not clear pending marker (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
    run_uip --update --dry-run
    if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
      echo "--update --dry-run failed after --de xfce cleared marker (rc=$rc, out=$out)"
      return 1
    fi
    run_uip --update
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$pending" ]]; then
      echo "--update failed after --de xfce cleared marker (rc=$rc, out=$out)"
      return 1
    fi
    run_uip --doctor
    if [[ $rc -ne 0 || -s "$sudo_log" || "$out" == *"Install state:"* || "$out" != *"Doctor: PASS"* ]]; then
      echo "--doctor failed after --de xfce cleared marker (rc=$rc, out=$out)"
      return 1
    fi
  fi

  # 5. Running the named custom-id command (--no-packages --de sway) is not refused with
  # "Custom sessions need --no-packages" and clears the pending marker on a live run.
  mkdir -p "$home/.config/lightxdm"
  printf '#!/usr/bin/env bash\nexec sway\n' >"$home/.config/lightxdm/.wayland-session-sway"
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$choices"
  printf 'de=sway\nupdate=0\nstarted=1700000005\n' >"$pending"
  run_uip --no-packages --de sway --dry-run
  if [[ $rc -ne 0 || -s "$sudo_log" || "$out" == *"Custom sessions need --no-packages"* ]]; then
    echo "--no-packages --de sway --dry-run failed (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
    return 1
  fi
  if [[ $EUID -ne 0 ]]; then
    run_uip --no-packages --de sway
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$pending" || "$out" == *"Custom sessions need --no-packages"* ]] ||
      ! grep -Fxq 'de=sway' "$choices"; then
      echo "--no-packages --de sway did not clear pending marker (rc=$rc, sudo=$(cat "$sudo_log"), out=$out)"
      return 1
    fi
    run_uip --update --dry-run
    if [[ $rc -ne 0 || -s "$sudo_log" ]]; then
      echo "--update --dry-run failed after --no-packages --de sway cleared marker (rc=$rc, out=$out)"
      return 1
    fi
    run_uip --update
    if [[ $rc -ne 0 || -s "$sudo_log" || -e "$pending" ]]; then
      echo "--update failed after --no-packages --de sway cleared marker (rc=$rc, out=$out)"
      return 1
    fi
    run_uip --doctor
    if [[ $rc -ne 0 || -s "$sudo_log" || "$out" == *"Install state:"* || "$out" != *"Doctor: PASS"* ]]; then
      echo "--doctor failed after --no-packages --de sway cleared marker (rc=$rc, out=$out)"
      return 1
    fi
  fi
)
if uip_out="$(update_install_pending_case 2>&1)"; then
  pass "install.sh --update refuses a pending different desktop naming both remedies without sudo or dotfile changes, allows same-desktop/update=1 markers, and passes with --doctor after install.sh --de <saved> clears the marker"
else
  fail "install.sh --update install-pending: $uip_out"
fi
rm -rf "$TMP_DIR/update_install_pending"

# Without a recorded machine login owner, --update asks on a terminal whether its account set lightXDM up. A yes records that
# account and updates the shared login settings too; any other answer, and a run that cannot ask, leaves them alone. A finished
# update ends with the problem rows and the verdict of --doctor and keeps its own exit status.
update_owner_question_case() (
  local root="$TMP_DIR/update_owner_question" c="" out="" rc=0 answer="" number=0 doctor="" doctor_rc=0 status="" all="" shared=""
  local asked="Did testuser, and not another account, set lightXDM up on this computer?"
  local reinstall="If you reinstalled the system and kept your home folder, answer no and run"
  local not_set_up="Machine login owner: unassigned. This computer's login settings are not set up for lightXDM; run"
  local would_ask="Without --dry-run, the update asks on a terminal whether testuser is the owner."
  local skipped="Shared login configuration is skipped for testuser (UID $EUID)."
  local checking="=> Checking the setup ($CMD_INSTALL --doctor lists every check)..."
  local old_line='auth       optional   pam_gnome_keyring.so' new_line='auth       [default=ignore]   pam_gnome_keyring.so'
  local -a run=() redirect=()
  mkdir -p "$root/bin" "$root/no-pam-modules"
  # sudo runs its command as the root of a user namespace; where there is none, the stub writes the record of --set-owner.
  cat >"$root/bin/sudo" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"\${HOME%/home}/sudo.log"
case "\$*" in
  -v)
    [[ ! -e "\${HOME%/home}/late" ]] || printf '%s\n' $((EUID + 2000)) >"\$MACHINE_OWNER_FILE"
    exit 0
    ;;
  *" --set-owner testuser") [[ ! -e "\${HOME%/home}/refuse" ]] || exit 1 ;;
esac
[[ $can_unshare -eq 0 ]] || exec unshare -r "\$@"
[[ "\$*" != *" --set-owner testuser" ]] || exec printf '%s\n' $EUID >"\$MACHINE_OWNER_FILE"
exec "\$@"
EOF
  cat >"$root/bin/getent" <<EOF
#!/usr/bin/env bash
printf 'testuser:x:$EUID:$EUID::%s:/bin/%s\n' "\$HOME" "\${UOQ_SHELL:-bash}"
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$root/bin/xfce4-session"
  chmod +x "$root"/bin/{sudo,getent,xfce4-session}

  files_of() { (cd "$c" && find "$@" -type f -exec sha256sum -- {} + | LC_ALL=C sort); }
  # $1: a machine that lightXDM 1.1.0 set up, with its keyring line in the login file and no record of the account.
  new_machine() {
    c="$root/$1" redirect=()
    mkdir -p "$c"/{home,state/lightxdm,etc/pam.d,etc/lightxdm,dm,getty.d}
    chmod 755 "$c/etc/lightxdm"
    printf '%s\n' '#%PAM-1.0' 'auth include system-local-login' 'session include system-local-login' >"$c/etc/pam.d/login.lightxdm.bak"
    { cat -- "$c/etc/pam.d/login.lightxdm.bak"; printf '%s\n' "$old_line" 'session    optional   pam_gnome_keyring.so auto_start'; } \
      >"$c/etc/pam.d/login"
    printf 'gnome\n' >"$c/etc/lightxdm/pam-keyring"
    printf 'de=xfce\nno_packages=1\n' >"$c/state/lightxdm/install-choices"
    cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$c/home/.xinitrc"
    cp "$REPO_ROOT/dotfiles/.bash_profile" "$c/home/.bash_profile"
    chmod 755 "$c/home/.xinitrc"
    all="$(files_of home state etc)" shared="$(files_of etc)"
    run=(env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u XDG_CONFIG_HOME -u ZDOTDIR -u XDG_RUNTIME_DIR
      "HOME=$c/home" "XDG_STATE_HOME=$c/state" USER=testuser "PATH=$root/bin:$STUB_BIN:$PATH" "SESSION_ROOT=${2:-$SESSION_ROOT}"
      "MACHINE_OWNER_FILE=$c/etc/lightxdm/owner-uid" "LOGIN_FILE=$c/etc/pam.d/login"
      "PAM_KEYRING_STATE=$c/etc/lightxdm/pam-keyring" "PAM_LOGIN_BASE_STATE=$c/etc/lightxdm/pam-login-base"
      "GNOME_SESSION_TYPE_DEST=$c/etc/lightxdm/gnome-session-type.conf" "DM_STATE_FILE=$c/etc/lightxdm/disabled-display-managers"
      "DISPLAY_MANAGER_LINK=$c/dm/display-manager.service" "AUTOLOGIN_DROPIN_DIR=$c/getty.d" "OVERRIDE_DIR=$c/getty.d"
      "POLKIT_RULE=$c/etc/polkit.rules"
      bash "$REPO_ROOT/install.sh")
  }
  # Run install.sh with the options $2... on a terminal and give the answer $1 when it asks.
  on_terminal() {
    rc=0
    out="$(
      PYTHONDONTWRITEBYTECODE=1 timeout -k 5 60 python3 -B - "$1" "${redirect[@]}" "${run[@]}" "${@:2}" <<'PY'
import os
import pty
import sys

answer, *argv = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(argv[0], argv)
out, waiting = b"", True
while True:
    try:
        data = os.read(fd, 65536)
    except OSError:  # how Linux reports that the other side is closed
        break
    out += data
    if waiting and b"[y/N]: " in out:
        waiting = False
        os.write(fd, answer.encode())
sys.stdout.write(out.replace(b"\r\n", b"\n").decode())
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
    )" || rc=$?
  }
  # The last lines are what --doctor on its own warns about or fails on, and its verdict.
  ends_with_check() {
    doctor_rc=0
    doctor="$("${run[@]}" --doctor 2>&1)" || doctor_rc=$?
    doctor="$(grep -E '^[^:]+: (WARN|FAIL) \(|^Doctor: ' <<<"$doctor")"
    [[ "$out" == *$'\n'"$checking"$'\n'"$doctor" ]]
  }

  for answer in y yes; do
    new_machine "$answer"
    # An update that needs sudo for a record asks for the password once all the same.
    [[ $can_unshare -eq 0 ]] || chmod 000 -- "$c/etc/lightxdm/pam-keyring"
    on_terminal "$answer"$'\n' --update
    if [[ $rc -ne 0 || "$out" == *"$reinstall"* ||
      "$out" != *"$asked"*$'\n'"=> Updating with the saved choices: "*"=> Machine login owner: UID $EUID (testuser)."* ||
      "$out" == *"To adopt the shared configuration"* || "$out" == *"$skipped"* || "$(<"$c/etc/lightxdm/owner-uid")" != "$EUID" ]] ||
      [[ "$(<"$c/sudo.log")" != $'-v\n'*"/install.sh --set-owner testuser"$'\n'* || "$(grep -cx -e -v "$c/sudo.log")" -ne 1 ]] ||
      grep -qxF -- "$old_line" "$c/etc/pam.d/login" || ! grep -qxF -- "$new_line" "$c/etc/pam.d/login" || ! ends_with_check; then
      echo "owner answer $answer: rc=$rc out=$out doctor=$doctor login=$(<"$c/etc/pam.d/login")"
      return 1
    fi
  done
  on_terminal $'y\n' --update --dotfile-updates diff
  if [[ $rc -ne 0 || "$out" == *"$asked"* || "$out" != *"No pending *.lightxdm-new dotfile updates found."* ]] || ! ends_with_check; then
    echo "a recorded owner: rc=$rc out=$out doctor=$doctor"
    return 1
  fi

  # Enter, no, the end of the input, and that end after a y without Enter. Without the PAM module the check fails.
  for answer in $'\n' $'n\n' $'\004' $'y\004\004'; do
    new_machine "no$((++number))" "$root/no-pam-modules"
    on_terminal "$answer" --update
    if [[ $rc -ne 0 || "$out" != *"$asked"*"$skipped"* || "$(files_of etc)" != "$shared" || -e "$c/sudo.log" ]] ||
      ! ends_with_check || [[ $doctor_rc -ne 1 ]]; then
      printf 'answer %q: rc=%s out=%s doctor=%s (rc=%s)\n' "$answer" "$rc" "$out" "$doctor" "$doctor_rc"
      return 1
    fi
  done

  # sudo or --set-owner fails: the update stops before it changes anything.
  new_machine refused
  : >"$c/refuse"
  on_terminal $'y\n' --update
  if [[ $rc -ne 1 || "$out" == *"Updating with the saved choices"* || "$out" == *"$checking"* || "$(files_of home state etc)" != "$all" ]]; then
    echo "a refused --set-owner: rc=$rc out=$out"
    return 1
  fi

  # An account that became the owner while the question was open stays the owner.
  new_machine late
  : >"$c/late"
  on_terminal $'y\n' --update
  if [[ $rc -ne 0 || "$out" != *"$asked"*"$skipped"* || "$(<"$c/sudo.log")" != -v || "$(<"$c/etc/lightxdm/owner-uid")" != "$((EUID + 2000))" ]] ||
    ! grep -qxF -- "$old_line" "$c/etc/pam.d/login"; then
    echo "another account became the owner: rc=$rc out=$out sudo=$(<"$c/sudo.log")"
    return 1
  fi

  # A preview changes nothing, asks nothing and checks nothing, and says that the live update asks.
  new_machine silent
  on_terminal $'y\n' --update --dry-run
  if [[ $rc -ne 0 || "$out" == *"$asked"* || "$out" == *"$checking"* || "$out" != *"$skipped $would_ask"* || "$(files_of home state etc)" != "$all" ]]; then
    echo "preview: rc=$rc out=$out"
    return 1
  fi
  on_terminal $'y\n' --update --dry-run --non-interactive --dotfile-updates diff
  if [[ $rc -ne 0 || "$out" == *"$checking"* || "$out" != *"$skipped"* || "$out" == *"$would_ask"* || "$(files_of home state etc)" != "$all" ]]; then
    echo "preview of a run that cannot ask: rc=$rc out=$out"
    return 1
  fi
  # It cannot ask with --non-interactive, when the answer would come through a pipe, and when its messages go to a file.
  on_terminal $'y\n' --update --non-interactive
  if [[ $rc -ne 0 || "$out" == *"$asked"* || "$out" != *"$skipped"* ]] || ! ends_with_check; then
    echo "--non-interactive: rc=$rc out=$out doctor=$doctor"
    return 1
  fi
  # shellcheck disable=SC2016  # expanded by that bash
  redirect=(bash -c 'printf "y\n" | "$@"' _)
  on_terminal $'y\n' --update
  if [[ $rc -ne 0 || "$out" == *"$asked"* || "$out" != *"$skipped"* ]]; then
    echo "an answer in a pipe: rc=$rc out=$out"
    return 1
  fi
  # shellcheck disable=SC2016  # expanded by that bash
  redirect=(bash -c '"$@" 2>"$0"' "$c/messages")
  on_terminal $'y\n' --update
  if [[ $rc -ne 0 || "$(<"$c/messages")" == *"$asked"* || "$(<"$c/messages")" != *"$skipped"* ]]; then
    echo "messages in a file: rc=$rc out=$out messages=$(<"$c/messages")"
    return 1
  fi
  [[ "$(files_of etc)" == "$shared" && ! -e "$c/sudo.log" ]] || { echo "a run that did not ask changed the shared settings"; return 1; }
  # Nor does it ask when the record names another account.
  printf '%s\n' "$((EUID + 2000))" >"$c/etc/lightxdm/owner-uid"
  redirect=()
  on_terminal $'y\n' --update
  if [[ $rc -ne 0 || "$out" == *"$asked"* || "$out" != *"$skipped"* || -e "$c/sudo.log" ]]; then
    echo "another owner: rc=$rc out=$out"
    return 1
  fi

  # Only the home folder survived a reinstall. The saved package choice belongs in each command, and so does the start block
  # that the login file of zsh or fish lacks. The command leaves out a block that is there, or that it could not write.
  ln -s "$dr_bin/systemctl" "$root/bin/systemctl"
  local case_row="" shell="" file="" text="" option="" install=""
  local managed='# >>> lightXDM TTY1 auto-start >>>' managed_end='# <<< lightXDM TTY1 auto-start <<<'
  for case_row in 'bash|||' 'zsh||| --setup-shell zsh' 'fish||| --setup-shell fish' \
    "zsh|.zprofile|$managed"$'\n'"old"$'\n'"$managed_end"'| --setup-shell zsh' 'zsh|.zprofile|alias ll=ls| --setup-shell zsh' \
    'zsh|.zprofile|current|' 'fish|.config/fish/config.fish|current|' 'zsh|.zprofile|exec startx|' \
    'zsh|.zprofile|->|' 'zsh|.zprofile|locked|' "zsh|.zshenv|export ZDOTDIR=\$HOME/.zsh|"; do
    shell="${case_row%%|*}" option="${case_row##*|}"
    text="${case_row#*|}" text="${text%|*}" file="${text%%|*}" text="${text#*|}"
    new_machine "old_home$((++number))"
    run=(env "UOQ_SHELL=$shell" "ZSHENV_FILE=$c/no-zshenv" "${run[@]}")
    case "$text" in
      '') ;;
      '->') ln -s dots/zprofile "$c/home/$file" ;;
      current) "${run[@]}" --setup-shell "$shell" >/dev/null 2>&1 && [[ -s "$c/home/$file" ]] || return 1 ;;
      *) printf '%s\n' "$text" >"$c/home/$file" ;;
    esac
    [[ "$text" != locked ]] || chmod 444 -- "$c/home/$file"
    mv "$c/etc/pam.d/login.lightxdm.bak" "$c/etc/pam.d/login"
    rm -- "$c/etc/lightxdm/pam-keyring"
    shared="$(files_of etc)"
    install="$CMD_INSTALL --de xfce --no-packages$option"
    # The checks come first, because an update renews an outdated block itself.
    doctor_rc=0
    doctor="$("${run[@]}" --doctor 2>&1)" || doctor_rc=$?
    if [[ $doctor_rc -ne 1 || "$doctor" == *"--set-owner"* ||
      "$doctor" != *"Machine login owner: WARN (this computer's login settings are not set up for lightXDM — run $install)"* ||
      "$doctor" != *"Display managers: FAIL"*" — see Machine login owner first:"* ]]; then
      echo "old home ($case_row) --doctor: $doctor"
      return 1
    fi
    if ! status="$("${run[@]}" --status 2>&1)" ||
      ! grep -Fqx "$not_set_up $install to set them up." <<<"$status"; then
      echo "old home ($case_row) --status: $status"
      return 1
    fi
    on_terminal $'n\n' --update
    if ! ends_with_check || [[ $rc -ne 0 || "$out" != *"$reinstall $install"$'\n'"$asked"*"$not_set_up $install to set them up. $skipped"* ||
      "$(files_of etc)" != "$shared" || -e "$c/sudo.log" ]]; then
      echo "old home ($case_row) --update: rc=$rc out=$out"
      return 1
    fi
  done
)
if [[ $EUID -eq 0 ]] || ! command -v python3 >/dev/null 2>&1; then
  skip "install.sh --update asks for a missing machine login owner (running as root, or python3 missing)"
elif uoq_out="$(update_owner_question_case 2>&1)"; then
  pass "install.sh --update asks on a terminal whether its account set lightXDM up while no owner is recorded, records it only after a yes, and ends with the problem rows of --doctor without taking its status"
else
  fail "install.sh --update owner question and check: $uoq_out"
fi
rm -rf "$TMP_DIR/update_owner_question"

# Shared-login --update summaries reflect the retained TTY1 launcher when the managed Bash hook is in use,
# keep explicit X11 installs moving ~/.wayland-session aside, ignore executable directories as launchers,
# preserve home-only/ambiguous/paused/non-bash/custom-hook wording, and report the update phase before
# pending-file review (--dotfile-updates).
update_launcher_summary_case() (
  local root="$TMP_DIR/update_launcher_summary"
  local base_bin="$root/base_bin" startx_bin="$root/startx_bin" etc="$root/etc"
  local dm_dir="$root/dm" getty_dir="$root/getty.d" owner_file="$etc/lightxdm/owner-uid"
  local other_owner_file="$etc/lightxdm/other-owner-uid"
  local tool="" tool_path="" rc=0 out="" diag=""
  mkdir -p "$base_bin" "$startx_bin" "$etc/pam.d" "$etc/lightxdm" "$dm_dir" "$getty_dir"
  chmod 755 "$etc/lightxdm"

  for tool in awk basename bash cat chmod chown cmp cp cut date diff dirname env find flock grep head \
    install ln mkdir mktemp mv readlink realpath rm sed sha256sum sort tail touch tr uname wc; do
    tool_path="$(command -v "$tool" 2>/dev/null || true)"
    [[ -n "$tool_path" ]] || continue
    ln -sf -- "$tool_path" "$base_bin/$tool"
  done
  cp -- "$STUB_BIN/stat" "$base_bin/stat"

  cat >"$base_bin/sudo" <<'EOF'
#!/usr/bin/env bash
[[ -z "${ULS_SUDO_LOG:-}" ]] || printf '%s\n' "$*" >>"$ULS_SUDO_LOG"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -n) shift ;;
    *) break ;;
  esac
done
[[ $# -gt 0 ]] || exit 0
exec "$@"
EOF
  cat >"$base_bin/getent" <<'EOF'
#!/usr/bin/env bash
printf '%s:x:1000:1000::%s:%s\n' "${2:-testuser}" "$HOME" "${STUB_LOGIN_SHELL:-/bin/bash}"
EOF
  cat >"$base_bin/id" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -un) echo "${USER:-testuser}" ;;
  -gn) echo "users" ;;
  -nG) echo "users wheel" ;;
  *) echo "1000" ;;
esac
EOF
  cat >"$base_bin/chage" <<'EOF'
#!/usr/bin/env bash
echo "Account expires : never"
EOF
  cat >"$base_bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -T) exit 0 ;;
  -Qqo | -Qii) exit 1 ;;
esac
exit 0
EOF
  cat >"$base_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == is-enabled && "${2:-}" == getty@tty1.service ]]; then
  echo enabled
  exit 0
fi
if [[ "${1:-}" == is-enabled ]]; then
  echo disabled
  exit 1
fi
exit 0
EOF
  cat >"$base_bin/journalctl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  cat >"$base_bin/homectl" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$base_bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$base_bin/startxfce4"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$startx_bin/startx"
  chmod +x "$base_bin"/{sudo,getent,id,chage,pacman,systemctl,journalctl,homectl,i3,startxfce4} "$startx_bin/startx"
  cp "$STUB_BIN/X" "$startx_bin/"

  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$etc/pam.d/login"
  printf '%s\n' "$EUID" >"$owner_file"
  printf '%s\n' "$((EUID + 2000))" >"$other_owner_file"
  chmod 644 "$owner_file" "$other_owner_file"

  # Every run is checked for the line that names --verify-session: once in an install that says the desktop will start,
  # in no other summary.
  local check_report="" check_line
  check_line="After that login, check the session from a terminal in the desktop: $CMD_INSTALL --verify-session"
  run_uls() {
    local h="$1" xdg_cfg="$2" state="$3" run_path="$4" own="$5" login_sh="$6" check_want=0
    shift 6
    rc=0
    out="$(
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID -u ZDOTDIR -u XDG_RUNTIME_DIR -u XDG_DATA_HOME \
        HOME="$h" XDG_CONFIG_HOME="$xdg_cfg" XDG_STATE_HOME="$state" USER=testuser \
        PATH="$run_path" STUB_LOGIN_SHELL="$login_sh" \
        SESSION_ROOT="$SESSION_ROOT" \
        MACHINE_OWNER_FILE="$own" \
        LOGIN_FILE="$etc/pam.d/login" \
        PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring" \
        PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base" \
        GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
        DM_STATE_FILE="$etc/lightxdm/disabled-display-managers" \
        DISPLAY_MANAGER_LINK="$dm_dir/display-manager.service" \
        AUTOLOGIN_DROPIN_DIR="$getty_dir" \
        OVERRIDE_DIR="$getty_dir" \
        bash "$REPO_ROOT/install.sh" "$@" </dev/null 2>&1
    )" || rc=$?
    diag="${out#*$'\n=> Checking the setup ('}"
    out="${out%%$'\n=> Checking the setup ('*}"
    if [[ "$1" == --update && "$*" != *--dry-run* && $rc -eq 0 ]]; then
      [[ "$diag" == *"Doctor: "* && "$out" != *"lightXDM install complete!"* && "$out" != *"Reboot or log out to test"* ]] ||
        check_report+=" [live update summary: $out / $diag]"
    fi
    [[ "$1" == --update || "$out" != *"will start automatically on TTY1."* ]] || check_want=1
    [[ "$(grep -cFx -- "$check_line" <<<"$out")" -eq $check_want && "$(grep -c -e --verify-session <<<"$out")" -eq $check_want ]] ||
      check_report+=" [$login_sh $* wants $check_want: $out]"
  }

  local with_startx="$startx_bin:$base_bin"

  # 1. Shadowed X11 update retains executable ~/.wayland-session and never promises i3 auto-start.
  local h="$root/shadow_x11"
  mkdir -p "$h" "$h/.config" "$h/.local/state"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_x11 seed failed (rc=$rc, out=$out)"; return 1; }
  printf '#!/bin/bash\nexec custom-wayland\n' >"$h/.wayland-session"
  chmod 755 "$h/.wayland-session"
  cp -- "$h/.wayland-session" "$root/shadow_wl.expected"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || ! -f "$h/.wayland-session" || ! -x "$h/.wayland-session" ]] ||
    ! cmp -s "$root/shadow_wl.expected" "$h/.wayland-session" ||
    [[ "$out" == *"will auto-start on TTY1"* ||
      "$out" == *"start automatically on TTY1"* ||
      "$out" == *"No need to run 'startx'."* ||
      "$out" != *"Nothing changed."* ||
      "$out" != *"is executable, so TTY1 starts it instead of startx; --update leaves it alone"* ]]; then
    echo "shadow_x11 update summary mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 1b. Lines of the user's own before the start block and in place of the line behind it keep the prediction, also around the
  # start block of v1.2.0 to v1.6.2, which has no wait for a graphics device: --update leaves that file as it is.
  local he="$root/shadow_x11_edited"
  mkdir -p "$he" "$he/.config" "$he/.local/state"
  run_uls "$he" "$he/.config" "$he/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_x11_edited seed failed (rc=$rc, out=$out)"; return 1; }
  # shellcheck disable=SC2016  # a literal line the user added
  local path_line='export PATH="$HOME/bin:$PATH"'
  { printf '# user line before\n'; head -n -1 -- "$he/.bash_profile"; printf '%s\n' "$path_line"; } >"$he/.bash_profile.tmp"
  mv -- "$he/.bash_profile.tmp" "$he/.bash_profile"
  printf '#!/bin/bash\nexec custom-wayland\n' >"$he/.wayland-session"
  chmod 755 "$he/.wayland-session"
  local he_waits=""
  for he_waits in 1 0; do
    [[ $he_waits -eq 1 ]] ||
      sed -i -f "$REPO_ROOT/tests/start-block-171.sed" -e '/^    # The graphics driver can load later/,/^$/d' "$he/.bash_profile"
    run_uls "$he" "$he/.config" "$he/.local/state" "$with_startx" "$owner_file" /bin/bash --update
    if [[ $rc -ne 0 || "$out" == *"will auto-start on TTY1"* ||
      "$out" != *"Nothing changed."* ||
      "$out" != *"is executable, so TTY1 starts it instead of startx; --update leaves it alone"* ]] ||
      ! grep -qxF -- "$path_line" "$he/.bash_profile" ||
      [[ "$(grep -c 'waits up to 5 s for a graphics device' "$he/.bash_profile")" != "$he_waits" ]]; then
      echo "shadow_x11_edited update summary mismatch (waits=$he_waits, rc=$rc, out=$out)"
      return 1
    fi
  done

  # 2. Explicit X11 installation still moves the executable ~/.wayland-session aside and promises i3 auto-start.
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  if [[ $rc -ne 0 || -e "$h/.wayland-session" || -L "$h/.wayland-session" ]] ||
    ! cmp -s "$root/shadow_wl.expected" "$h/.wayland-session.lightxdm.bak" ||
    [[ "$out" != *"- i3 will auto-start on TTY1 for testuser"* ||
      "$out" != *"No need to run 'startx'."* ]]; then
    echo "explicit X11 install after shadowed Wayland failed (rc=$rc, out=$out)"
    return 1
  fi

  # 3. A healthy X11 update has no changes to report.
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"Nothing changed."* ]]; then
    echo "healthy X11 update summary changed (rc=$rc, out=$out)"
    return 1
  fi

  # 4. Executable directory at ~/.wayland-session does not count on an X11 update.
  mkdir -m 755 -- "$h/.wayland-session"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || ! -d "$h/.wayland-session" ||
    "$out" != *"Nothing changed."* || "$out" == *"instead of startx"* ]]; then
    echo "executable directory on X11 update misreported (rc=$rc, out=$out)"
    return 1
  fi
  rmdir -- "$h/.wayland-session"

  # 4b. With startx available, a removed ~/.xinitrc still prevents the saved desktop from starting, whichever shell has
  # lightXDM's start block, also when the login file is a link into a folder of dotfiles. A start file that was moved to
  # where XINITRC points does start it.
  local hook_shell="" hook_file="" hook_link=""
  mkdir -p "$h/.config/fish"
  for hook_shell in bash zsh fish; do
    case "$hook_shell" in
      bash) hook_file="$h/.bash_profile" ;;
      zsh) hook_file="$h/.zprofile" ;;
      fish) hook_file="$h/.config/fish/config.fish" ;;
    esac
    if [[ "$hook_shell" != bash ]]; then
      { printf '%s\n' "$SHELL_HOOK_BEGIN"; HOME="$h" bash "$REPO_ROOT/install.sh" --shell-snippet "$hook_shell"
        printf '%s\n' "$SHELL_HOOK_END"; } >"$hook_file"
    fi
    run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" "/usr/bin/$hook_shell" --update
    local hook_summary="Nothing changed."
    [[ "$hook_shell" == bash ]] || hook_summary="- Renewed $hook_file"
    if [[ $rc -ne 0 || "$out" != *"$hook_summary"* ]]; then
      echo "healthy X11 update summary changed for $hook_shell (rc=$rc, out=$out)"
      return 1
    fi
    mv -- "$h/.xinitrc" "$root/removed-xinitrc"
    for hook_link in "" linked; do
      [[ -z "$hook_link" ]] || { mv -- "$hook_file" "$h/dots-login" && ln -s -- "$h/dots-login" "$hook_file"; } || return 1
      XINITRC="$h/.xinitrc" run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" "/usr/bin/$hook_shell" --update
      if [[ $rc -ne 0 || -e "$h/.xinitrc" ||
        "$out" == *"will auto-start on TTY1"* ||
        "$out" == *"start automatically on TTY1"* ||
        "$out" != *".xinitrc is gone, so --update leaves it out"* ||
        "$out" != *"Nothing changed."* ]]; then
        echo "removed X11 launcher update misreported for $hook_link $hook_shell (rc=$rc, out=$out)"
        return 1
      fi
    done
    XINITRC="$root/removed-xinitrc" run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" \
      "/usr/bin/$hook_shell" --update
    if [[ $rc -ne 0 || "$out" != *"Nothing changed."* ]]; then
      echo "X11 launcher moved to XINITRC misreported for $hook_shell (rc=$rc, out=$out)"
      return 1
    fi
    mv -- "$root/removed-xinitrc" "$h/.xinitrc"
    rm -- "$hook_file"
    [[ "$hook_shell" != bash ]] || mv -- "$h/dots-login" "$hook_file"
  done

  # 4c. --update keeps a ~/.bash_profile of the user's own. One whose start block never runs what starts the saved desktop
  # gets no promise, neither from the owner nor for a second account; one that runs it does. Without ~/.xinitrc, only a
  # login file that names another one keeps its promise.
  local own_owner="" own_command=""
  mv -- "$h/.bash_profile" "$root/kept-bash-profile"
  mv -- "$h/.xinitrc" "$root/removed-xinitrc"
  # shellcheck disable=SC2016 # the literal line of the user
  for own_command in 'exec startx -- -keeptty' 'exec startx "$HOME/.config/x11/xinitrc" -- -keeptty' \
    $'exec startx \\\n  "$HOME/.config/x11/xinitrc"' 'exec xinit ~/.config/x11/xinitrc' \
    'export XINITRC="$HOME/.config/x11/xinitrc" && exec startx'; do
    printf '[[ -z $DISPLAY && $XDG_VTNR -eq 1 ]] && %s\n' "$own_command" >"$h/.bash_profile"
    run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
    if [[ $rc -ne 0 || "$out" != *"Nothing changed."* || -e "$h/.xinitrc" ]]; then
      echo "own Bash start line '$own_command' without ~/.xinitrc misreported by an update (rc=$rc, out=$out)"
      return 1
    fi
  done
  mv -- "$root/removed-xinitrc" "$h/.xinitrc"
  for own_owner in "$owner_file" "$other_owner_file"; do
    # shellcheck disable=SC2088,SC2016 # the literal line of the user
    for own_command in startx 'xinit ~/.xinitrc' '~/.wayland-session'; do
      printf 'export XINITRC="$HOME/.xinitrc"\n[[ -z $DISPLAY && $XDG_VTNR -eq 1 ]] && exec %s\n' "$own_command" \
        >"$h/.bash_profile"
      run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$own_owner" /bin/bash --update
      if [[ $rc -ne 0 || "$(<"$h/.bash_profile")" != *"exec $own_command" ]] ||
        [[ "$own_command" != *wayland-session && "$out" == *"your own start block"* ]] ||
        [[ "$out" != *"Nothing changed."* ]]; then
        echo "own Bash start line '$own_command' misreported by an update (owner file $own_owner, rc=$rc, out=$out)"
        return 1
      fi
    done
  done
  rm -f -- "$h/.bash_profile.lightxdm-new"
  mv -- "$root/kept-bash-profile" "$h/.bash_profile"

  # 5. Disabled Wayland launcher with startx reports startx fallback and no unconditional Wayland promise.
  local w="$root/wayland_upd"
  mkdir -p "$w" "$w/.config" "$w/.local/state"
  run_uls "$w" "$w/.config" "$w/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de plasma --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "wayland_upd seed failed (rc=$rc, out=$out)"; return 1; }
  # A healthy Wayland update has no changes to report.
  run_uls "$w" "$w/.config" "$w/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"Nothing changed."* ]]; then
    echo "healthy Wayland update summary changed (rc=$rc, out=$out)"
    return 1
  fi
  chmod -x -- "$w/.wayland-session"
  run_uls "$w" "$w/.config" "$w/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || -x "$w/.wayland-session" || -e "$w/.wayland-session.lightxdm-new" ||
    "$out" != *"Nothing changed."* ]]; then
    echo "disabled Wayland update with startx mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 6. Disabled Wayland launcher without startx reports absence of a launcher (never startx fallback), also when
  # ~/.bash_profile is a link into a folder of dotfiles.
  mv -- "$w/.bash_profile" "$w/dots-login"
  ln -s -- dots-login "$w/.bash_profile"
  run_uls "$w" "$w/.config" "$w/.local/state" "$base_bin" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || -x "$w/.wayland-session" ||
    "$out" == *"- plasma will auto-start on TTY1"* ||
    "$out" == *"start automatically on TTY1"* ||
    "$out" != *"Nothing changed."* || -e "$w/.bash_profile.lightxdm-new" ]]; then
    echo "disabled Wayland update without startx mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 7. Executable directory at ~/.wayland-session does not count on a Wayland update either.
  local wdir="$root/wayland_dir"
  mkdir -p "$wdir" "$wdir/.config" "$wdir/.local/state"
  run_uls "$wdir" "$wdir/.config" "$wdir/.local/state" "$base_bin" "$owner_file" /bin/bash \
    --de plasma --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "wayland_dir seed failed (rc=$rc, out=$out)"; return 1; }
  rm -f -- "$wdir/.wayland-session"
  mkdir -m 755 -- "$wdir/.wayland-session"
  run_uls "$wdir" "$wdir/.config" "$wdir/.local/state" "$base_bin" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || ! -d "$wdir/.wayland-session" ||
    "$out" == *"- plasma will auto-start on TTY1"* ||
    "$out" == *"start automatically on TTY1"* ||
    "$out" != *".wayland-session is not a regular file, so --update leaves it alone"* ||
    "$out" != *"Nothing changed."* ]]; then
    echo "executable directory on Wayland update misreported (rc=$rc, out=$out)"
    return 1
  fi

  # 7b. Removed Wayland launcher stays removed on --update and receives no unconditional Wayland promise.
  local wrm="$root/wayland_removed"
  mkdir -p "$wrm" "$wrm/.config" "$wrm/.local/state"
  run_uls "$wrm" "$wrm/.config" "$wrm/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de plasma --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "wayland_removed seed failed (rc=$rc, out=$out)"; return 1; }
  rm -f -- "$wrm/.wayland-session"
  run_uls "$wrm" "$wrm/.config" "$wrm/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || -e "$wrm/.wayland-session" ||
    "$out" == *"- plasma will auto-start on TTY1"* ||
    "$out" == *"start automatically on TTY1"* ||
    "$out" != *".wayland-session is gone, so --update leaves it out"* ||
    "$out" != *"Nothing changed."* ]]; then
    echo "removed Wayland launcher update misreported (rc=$rc, out=$out)"
    return 1
  fi

  # 8. Update summary reports the update phase before pending-file review (--update --dotfile-updates accept).
  cp -- "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$w/.wayland-session.lightxdm-new"
  run_uls "$w" "$w/.config" "$w/.local/state" "$base_bin" "$owner_file" /bin/bash \
    --update --dotfile-updates accept
  local summary_pos="${out%%Adopted *}"
  if [[ $rc -ne 0 || ! -x "$w/.wayland-session" || -e "$w/.wayland-session.lightxdm-new" ||
    "$out" != *"Adopted $w/.wayland-session.lightxdm-new -> $w/.wayland-session (mode 755)."* ||
    "$summary_pos" != *"Nothing changed."* ||
    "$summary_pos" == *"- plasma will auto-start on TTY1"* ]]; then
    echo "update + --dotfile-updates accept order/summary mismatch (rc=$rc, out=$out)"
    return 1
  fi

  # 9. Home-only, paused, ambiguous-hook, and non-bash missing-hook stay ahead of launcher mismatch.
  printf '#!/bin/bash\nexec custom-wayland\n' >"$h/.wayland-session"
  chmod 755 "$h/.wayland-session"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$other_owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"Nothing changed."* ||
    "$out" == *"lightXDM install complete!"* ]]; then
    echo "home-only shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  mkdir -p "$h/.config/lightxdm"
  : >"$h/.config/lightxdm/no-autostart"
  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  rm -f -- "$h/.config/lightxdm/no-autostart"
  if [[ $rc -ne 0 || "$diag" != *"~/.config/lightxdm/no-autostart disables TTY1 auto-start"* || "$out" != *"Nothing changed."* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "paused shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  run_uls "$h" "$h/.config" "$h/.local/state" "$with_startx" "$owner_file" /bin/zsh --update
  if [[ $rc -ne 0 || "$out" != *"Add the TTY1 auto-start block to ~/.zprofile"* || "$out" != *"Nothing changed."* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "non-bash missing-hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  local hamb="$root/shadow_ambig"
  mkdir -p "$hamb" "$hamb/.config" "$hamb/.local/state"
  run_uls "$hamb" "$hamb/.config" "$hamb/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_ambig seed failed (rc=$rc, out=$out)"; return 1; }
  printf 'eval "startx"\n' >"$hamb/.bash_profile"
  printf '#!/bin/bash\nexec custom-wayland\n' >"$hamb/.wayland-session"
  chmod 755 "$hamb/.wayland-session"
  run_uls "$hamb" "$hamb/.config" "$hamb/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$diag" != *"ambiguous TTY1 trigger"* || "$out" != *"Nothing changed."* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "ambiguous-hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  # 10. Scope: custom Bash and zsh hooks keep today's wording even when ~/.wayland-session is executable. lightXDM's own
  # zsh block starts it like the Bash one.
  local hcust="$root/shadow_custom_bash"
  mkdir -p "$hcust" "$hcust/.config" "$hcust/.local/state"
  run_uls "$hcust" "$hcust/.config" "$hcust/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_custom_bash seed failed (rc=$rc, out=$out)"; return 1; }
  cat >"$hcust/.bash_profile" <<'EOF'
[[ -f ~/.bashrc ]] && . ~/.bashrc
if [[ -z ${DISPLAY:-} && $(tty) == /dev/tty1 ]]; then
    exec startx
fi
EOF
  printf '#!/bin/bash\nexec custom-wayland\n' >"$hcust/.wayland-session"
  chmod 755 "$hcust/.wayland-session"
  run_uls "$hcust" "$hcust/.config" "$hcust/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  if [[ $rc -ne 0 || "$out" != *"Nothing changed."* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "custom Bash hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  local hzsh="$root/shadow_zsh"
  mkdir -p "$hzsh" "$hzsh/.config" "$hzsh/.local/state"
  run_uls "$hzsh" "$hzsh/.config" "$hzsh/.local/state" "$with_startx" "$owner_file" /bin/zsh \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "shadow_zsh seed failed (rc=$rc, out=$out)"; return 1; }
  cat >"$hzsh/.zprofile" <<'EOF'
[[ -z ${DISPLAY:-} && ${XDG_VTNR:-} -eq 1 ]] && exec startx
EOF
  printf '#!/bin/bash\nexec custom-wayland\n' >"$hzsh/.wayland-session"
  chmod 755 "$hzsh/.wayland-session"
  run_uls "$hzsh" "$hzsh/.config" "$hzsh/.local/state" "$with_startx" "$owner_file" /bin/zsh --update
  if [[ $rc -ne 0 || "$out" != *"Nothing changed."* ||
    "$out" == *"TTY1 will keep starting ~/.wayland-session"* ]]; then
    echo "zsh custom hook shadowed X11 update changed (rc=$rc, out=$out)"
    return 1
  fi

  local hzsh_m="$root/shadow_zsh_managed"
  mkdir -p "$hzsh_m" "$hzsh_m/.config" "$hzsh_m/.local/state"
  run_uls "$hzsh_m" "$hzsh_m/.config" "$hzsh_m/.local/state" "$with_startx" "$owner_file" /bin/zsh \
    --de i3 --no-packages --no-keyring --setup-shell zsh
  [[ $rc -eq 0 ]] || { echo "shadow_zsh_managed seed failed (rc=$rc, out=$out)"; return 1; }
  printf '#!/bin/bash\nexec custom-wayland\n' >"$hzsh_m/.wayland-session"
  chmod 755 "$hzsh_m/.wayland-session"
  run_uls "$hzsh_m" "$hzsh_m/.config" "$hzsh_m/.local/state" "$with_startx" "$owner_file" /bin/zsh --update
  if [[ $rc -ne 0 || "$out" == *"will auto-start on TTY1"* ||
    "$out" != *"Nothing changed."* ||
      "$out" != *"is executable, so TTY1 starts it instead of startx; --update leaves it alone"* ]]; then
    echo "zsh managed hook shadowed X11 update misreported (rc=$rc, out=$out)"
    return 1
  fi

  # 11. A home-only install keeps its text. The update reports changes and leaves setup checks to doctor.
  local ho="$root/home_only" ho_own ho_what ho_cmd ho_tail lock_doc="$REPO_ROOT/docs/installation.md"
  local ho_done=$'\nConfigured the i3 home files for testuser.'
  local ho_noop="Nothing changed."
  mkdir -p "$ho/.config/lightxdm" "$ho/.local/state"
  run_uls "$ho" "$ho/.config" "$ho/.local/state" "$with_startx" "$other_owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 && "$out" == *"$ho_done" ]] || { echo "home-only install changed (rc=$rc, out=$out)"; return 1; }
  for ho_own in "$other_owner_file" "$root/no-owner-record"; do
    run_uls "$ho" "$ho/.config" "$ho/.local/state" "$with_startx" "$ho_own" /bin/bash --update
    [[ $rc -eq 0 && "$out" == *"$ho_noop" ]] ||
      { echo "clean home-only update changed ($ho_own, rc=$rc, out=$out)"; return 1; }

    for ho_what in file directory; do
      if [[ "$ho_what" == file ]]; then
        : >"$ho/.config/lightxdm/no-autostart"
        ho_cmd="rm ~/.config/lightxdm/no-autostart"
      else
        mkdir "$ho/.config/lightxdm/no-autostart"
        printf -v ho_cmd 'mv -- %q %q' "$ho/.config/lightxdm/no-autostart" "$ho/.config/lightxdm/no-autostart.lightxdm-moved"
      fi
      run_uls "$ho" "$ho/.config" "$ho/.local/state" "$with_startx" "$ho_own" /bin/bash --update
      [[ $rc -eq 0 && "$out" == *"$ho_noop" && "$diag" == *"$ho_cmd"* ]] ||
        { echo "paused home-only update ($ho_own, $ho_what, rc=$rc, out=$out)"; return 1; }
      HOME="$ho" bash -c "$ho_cmd" && [[ ! -e "$ho/.config/lightxdm/no-autostart" ]] ||
        { echo "the printed command left the pause marker ($ho_what): $ho_cmd"; return 1; }
    done
    rm -rf -- "$ho/.config/lightxdm/no-autostart.lightxdm-moved"

    # The pause marker is there as well: an unclear login file comes first, as in the owner's summary.
    : >"$ho/.config/lightxdm/no-autostart"
    cp -- "$ho/.bash_profile" "$root/home_only.bash_profile"
    printf 'eval "startx"\n' >"$ho/.bash_profile"
    run_uls "$ho" "$ho/.config" "$ho/.local/state" "$with_startx" "$ho_own" /bin/bash --update
    [[ $rc -eq 0 && "$out" == *"$ho_noop" && "$diag" == *"ambiguous TTY1 trigger in ~/.bash_profile"* ]] ||
      { echo "home-only update with an unclear ~/.bash_profile ($ho_own, rc=$rc, out=$out)"; return 1; }
    cp -- "$root/home_only.bash_profile" "$ho/.bash_profile"
    printf 'eval "startx"\n' >"$ho/.zprofile"
    run_uls "$ho" "$ho/.config" "$ho/.local/state" "$with_startx" "$ho_own" /bin/zsh --update
    [[ $rc -eq 0 && "$out" == *"$ho_noop" && "$diag" == *"ambiguous TTY1 trigger in ~/.zprofile"* ]] ||
      { echo "home-only update with an unclear ~/.zprofile ($ho_own, rc=$rc, out=$out)"; return 1; }

    # Without a start block of zsh the pause is not what stops the desktop; the warning came before the summary.
    rm -f -- "$ho/.zprofile"
    run_uls "$ho" "$ho/.config" "$ho/.local/state" "$with_startx" "$ho_own" /bin/zsh --update
    [[ $rc -eq 0 && "$out" == *"Add the TTY1 auto-start block to ~/.zprofile"* && "$out" == *"$ho_noop" ]] ||
      { echo "home-only update without a zsh start block ($ho_own, rc=$rc, out=$out)"; return 1; }
    rm -f -- "$ho/.config/lightxdm/no-autostart"

    printf '#!/bin/sh\nexit 0\n' >"$root/light-locker"
    chmod +x "$root/light-locker"
    LIGHT_LOCKER_BIN="$root/light-locker" \
      run_uls "$ho" "$ho/.config" "$ho/.local/state" "$with_startx" "$ho_own" /bin/bash --update
    [[ $rc -eq 0 && "$out" == *"$ho_noop"$'\n=> WARNING: light-locker locks the screen only under LightDM'* ]] ||
      { echo "home-only update with light-locker ($ho_own, rc=$rc, out=$out)"; return 1; }
  done

  local hog="$root/home_only_gnome"
  mkdir -p "$hog/.config" "$hog/.local/state"
  local ho_gnome="WARNING: GNOME will not start on TTY1 for testuser: the login setting it needs serves only the machine login owner."
  ho_gnome+=" See what you can do with: bash $REPO_ROOT/install.sh --doctor" ho_tail="=> WARNING: GNOME cannot lock the screen without GDM (see $lock_doc)."
  ho_done=$'\nConfigured the gnome home files for testuser.\n'
  run_uls "$hog" "$hog/.config" "$hog/.local/state" "$with_startx" "$other_owner_file" /bin/bash \
    --de gnome --no-packages --no-keyring
  [[ $rc -eq 0 && "$out" == *"$ho_done=> $ho_gnome"$'\n'"$ho_tail" ]] || { echo "home-only GNOME install (rc=$rc, out=$out)"; return 1; }
  run_uls "$hog" "$hog/.config" "$hog/.local/state" "$with_startx" "$other_owner_file" /bin/bash \
    --de gnome --no-packages --no-keyring --dry-run
  [[ $rc -eq 0 && "$out" == *"$ho_gnome"* ]] || { echo "home-only GNOME preview (rc=$rc, out=$out)"; return 1; }
  run_uls "$hog" "$hog/.config" "$hog/.local/state" "$with_startx" "$root/no-owner-record" /bin/bash --update
  [[ $rc -eq 0 && "$out" == *"$ho_noop" ]] ||
    { echo "GNOME update without an owner record (rc=$rc, out=$out)"; return 1; }
  # A block for this account, as an older setup without an owner record has, starts GNOME.
  cp -- "$etc/pam.d/login" "$root/home_only.login"
  env GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf" \
    bash -c 'source "$1/install.sh"; gnome_session_type_block testuser' _ "$REPO_ROOT" >>"$etc/pam.d/login"
  run_uls "$hog" "$hog/.config" "$hog/.local/state" "$with_startx" "$root/no-owner-record" /bin/bash --update
  [[ $rc -eq 0 && "$out" == *"$ho_noop" ]] || { echo "GNOME update with a block of its own (rc=$rc, out=$out)"; return 1; }
  cp -- "$root/home_only.login" "$etc/pam.d/login"

  # 12. An owner's install that is paused or cannot read the login file does not send anyone to a desktop that will not start.
  mkdir -p "$hamb/.config/lightxdm"
  : >"$hamb/.config/lightxdm/no-autostart"
  run_uls "$hamb" "$hamb/.config" "$hamb/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 && "$out" == *"stays paused because"* ]] || { echo "paused install (rc=$rc, out=$out)"; return 1; }
  printf 'eval "startx"\n' >"$hamb/.zprofile"
  run_uls "$hamb" "$hamb/.config" "$hamb/.local/state" "$with_startx" "$owner_file" /bin/zsh \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 && "$out" == *"ambiguous TTY1 trigger"* ]] || { echo "install with an unclear login file (rc=$rc, out=$out)"; return 1; }

  # 13. The owner's update renews the start script of a preset user by rename and keeps its picture.
  local ps="$root/preset" start="$etc/lightxdm/tty1-login" dropin="$getty_dir/lightxdm-autologin.conf" kept="" ps_item ps_dropin
  local ps_fail="$root/fail_bin" ps_old="$root/tty1-login.old" ps_new="$root/tty1-login.new" ps_repo="$root/preset-repo" ps_sum
  mkdir -p "$ps/.config" "$ps/.local/state" "$ps_fail" "$ps_repo"
  cp -R -- "$REPO_ROOT"/{install.sh,enable-autologin.sh,lib,dotfiles,pam} "$ps_repo/"
  run_uls "$ps" "$ps/.config" "$ps/.local/state" "$with_startx" "$owner_file" /bin/bash \
    --de i3 --no-packages --no-keyring
  [[ $rc -eq 0 ]] || { echo "preset seed failed (rc=$rc, out=$out)"; return 1; }
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --skip-login --login-program %s -o '\''-- testuser'\'' --noclear --issue-file %s %%I $TERM\n' \
    "$start" "$etc/lightxdm/tty1.issue" >"$dropin"
  ps_dropin="$(<"$dropin")"
  printf 'mine\n' >"$etc/lightxdm/tty1.issue"
  sed 's/^picture=arch$/picture=tux/' "$REPO_ROOT/lib/tty1-login.sh" >"$ps_new"
  # Model an older release of the Arch template without depending on the current script's internals.
  sed '2i# older Arch template' "$ps_new" >"$ps_old"
  ps_sum="$(sed 's/^picture=tux$/picture=arch/' "$ps_old" | sha256sum)"
  printf '%s  lib/tty1-login.sh\n' "${ps_sum%% *}" >>"$ps_repo/dotfiles/template-history.sha256"
  install -m 755 -- "$ps_old" "$start"
  kept="$(cat -- "$dropin" "$etc/lightxdm/tty1.issue")"
  preset_update() {
    : >"$root/sudo.log"
    ULS_SUDO_LOG="$root/sudo.log" run_uls "$ps" "$ps/.config" "$ps/.local/state" "$1" "$2" /bin/bash --update "${@:3}"
    [[ $rc -eq 0 && "$out" == *"i3"* && "$(cat -- "$dropin" "$etc/lightxdm/tty1.issue")" == "$kept" && -x "$start" &&
      -z "$(find "$etc/lightxdm" -name 'tty1-login.*')" ]]
  }
  ps_bad() { echo "start script, $1 (rc=$rc, out=$out, sudo=$(<"$root/sudo.log"))"; }

  REPO_ROOT="$ps_repo" preset_update "$with_startx" "$owner_file" --dry-run && cmp -s -- "$ps_old" "$start" && [[ ! -s "$root/sudo.log" &&
    "$(grep -cFx -- "TTY1 start script: renew $start (picture tux)" <<<"$out")" -eq 1 ]] || { ps_bad "preview"; return 1; }
  REPO_ROOT="$ps_repo" preset_update "$with_startx" "$other_owner_file" --dry-run && [[ "$out" != *"$start"* ]] ||
    { ps_bad "preview of a secondary account"; return 1; }
  REPO_ROOT="$ps_repo" preset_update "$with_startx" "$other_owner_file" && cmp -s -- "$ps_old" "$start" && [[ "$out" != *"$start"* ]] ||
    { ps_bad "secondary account"; return 1; }

  # The new script is complete but cannot take its place.
  cat >"$ps_fail/mv" <<EOF
#!/usr/bin/env bash
[[ "\${*: -1}" != "$start" ]] || exit 1
exec "$base_bin/mv" "\$@"
EOF
  chmod +x "$ps_fail/mv"
  REPO_ROOT="$ps_repo" preset_update "$ps_fail:$with_startx" "$owner_file" && cmp -s -- "$ps_old" "$start" &&
    [[ "$out" == *"WARNING: Could not renew $start"* && "$out" == *"Nothing changed."* ]] ||
    { ps_bad "failed publish"; return 1; }

  # The old file stays complete for a login that is reading it.
  ln -- "$start" "$root/tty1-login.open"
  REPO_ROOT="$ps_repo" preset_update "$with_startx" "$owner_file" && cmp -s -- "$ps_new" "$start" && cmp -s -- "$ps_old" "$root/tty1-login.open" &&
    [[ "$out" == *"Renewed the TTY1 start script $start (picture tux)."*"- Renewed $start"* && "$(stat -c %a -- "$start")" == 755 ]] ||
    { ps_bad "stale script"; return 1; }
  for ps_item in "" --dry-run; do
    preset_update "$with_startx" "$owner_file" ${ps_item:+"$ps_item"} && cmp -s -- "$ps_new" "$start" &&
      [[ "$out" != *"$start"* && "$(<"$root/sudo.log")" != *enable-autologin.sh* ]] ||
      { ps_bad "current script ${ps_item:-live}"; return 1; }
  done

  sed '2i# Welcome home' "$ps_new" >"$ps/edited"
  for ps_item in "" --dry-run; do
    install -m 755 -- "$ps/edited" "$start"
    preset_update "$with_startx" "$owner_file" ${ps_item:+"$ps_item"} && cmp -s -- "$ps/edited" "$start" &&
      [[ "$out" == *"$start has your own edits, so --update leaves it alone"* &&
        "$out" == *"$CMD_AUTOLOGIN --preset-user testuser --picture tux"* &&
        "$out" != *"renew $start"* && "$(<"$root/sudo.log")" != *enable-autologin.sh* ]] ||
      { ps_bad "edited script ${ps_item:-live}"; return 1; }
  done

  # This copy's older template shipped with Tux, but the owner chose the Arch logo.
  sed '2i# older' "$ps_new" >"$ps/old-tux"
  ps_sum="$(sha256sum <"$ps/old-tux")"
  printf '%s  lib/tty1-login.sh\n' "${ps_sum%% *}" >>"$ps_repo/dotfiles/template-history.sha256"
  sed 's/^picture=tux$/picture=arch/' "$ps/old-tux" >"$ps/old-arch"
  install -m 755 -- "$ps/old-arch" "$start"
  { REPO_ROOT="$ps_repo" preset_update "$with_startx" "$owner_file" && cmp -s -- "$REPO_ROOT/lib/tty1-login.sh" "$start"; } ||
    { ps_bad "stale script with the Arch logo"; return 1; }
  install -m 755 -- "$ps/old-arch" "$start"
  : >"$ps_repo/lib/tty1-login.sh"
  REPO_ROOT="$ps_repo" preset_update "$with_startx" "$owner_file" && cmp -s -- "$ps/old-arch" "$start" &&
    [[ "$out" == *"WARNING: Could not renew $start"* ]] || { ps_bad "empty source"; return 1; }

  # What lightXDM did not write in this form stays: a drop-in without the script, another picture, a symlink.
  for ps_item in dropin picture symlink; do
    install -m 755 -- "$ps_old" "$start"
    case "$ps_item" in
      dropin) sed -i "s| --login-program $start||" "$dropin" ;;
      picture) sed -i 's/^picture=tux$/picture=mine/' "$start" ;;
      symlink) ln -sf -- "$ps_old" "$start" ;;
    esac
    kept="$(cat -- "$dropin" "$start")"
    # shellcheck disable=SC2016  # Expand the argument in the child shell.
    out="$(MACHINE_OWNER_FILE="$owner_file" OVERRIDE_DIR="$getty_dir" bash -c \
      'source "$1/enable-autologin.sh" && refresh_tty1_login' _ "$REPO_ROOT" 2>&1)" || rc=$?
    [[ $rc -eq 0 && -z "$out" && "$(cat -- "$dropin" "$start")" == "$kept" && ( "$ps_item" != symlink || -L "$start" ) ]] ||
      { ps_bad "$ps_item"; return 1; }
    rm -f -- "$start"
    printf '%s\n' "$ps_dropin" >"$dropin"
  done
  # 14. --update adds 10-lightxdm-prompt.conf to a 1.7.1 machine in either mode, asks for sudo only then, says "Nothing changed."
  # the next time, skips plain password mode, and leaves a user file or /dev/null link alone with a one-line note.
  local prompt="$getty_dir/10-lightxdm-prompt.conf" pmode pkind
  install -m 755 -- "$ps_new" "$start"
  for pmode in preset-user autologin; do
    rm -f -- "$dropin" "$prompt"
    if [[ "$pmode" == preset-user ]]; then
      printf '%s\n' "$ps_dropin" >"$dropin"
    else
      # shellcheck disable=SC2016  # systemd expands $TERM.
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$dropin"
    fi
    kept="$(cat -- "$dropin" "$etc/lightxdm/tty1.issue")"
    preset_update "$with_startx" "$owner_file" --dry-run && [[ ! -e "$prompt" && ! -s "$root/sudo.log" &&
      "$out" == *"TTY1 prompt drop-in: add $prompt"* ]] || { ps_bad "prompt preview ($pmode)"; return 1; }
    { preset_update "$with_startx" "$owner_file" && [[ "$(stat -c %a -- "$prompt")" == 644 &&
      "$(<"$root/sudo.log")" == *enable-autologin.sh* &&
      "$out" == *"Added the TTY1 prompt drop-in $prompt."* && "$out" == *"- Added $prompt"* ]] &&
      is_lightxdm_prompt_dropin "$prompt" && cmp -s -- "$prompt" <(tty1_prompt_dropin_text); } ||
      { ps_bad "prompt add ($pmode)"; return 1; }
    preset_update "$with_startx" "$owner_file" && [[ "$(<"$root/sudo.log")" != *enable-autologin.sh* &&
      "$out" == *"Nothing changed."* && "$out" != *"$prompt"* ]] ||
      { ps_bad "prompt repeat ($pmode)"; return 1; }
    for pkind in custom masked; do
      rm -f -- "$prompt"
      if [[ "$pkind" == custom ]]; then
        printf '[Service]\nType=idle\n' >"$prompt"
      else
        ln -s /dev/null "$prompt"
      fi
      for ps_item in --dry-run ""; do
        { preset_update "$with_startx" "$owner_file" ${ps_item:+"$ps_item"} &&
          [[ "$(<"$root/sudo.log")" != *enable-autologin.sh* &&
            "$out" == *"$prompt was not written by lightXDM, so --update leaves it alone."* &&
            "$out" != *"TTY1 prompt drop-in: add"* ]] &&
          { [[ -n "$ps_item" ]] || [[ "$out" == *"Nothing changed."* ]]; } &&
          { [[ "$pkind" == masked && -L "$prompt" && "$(readlink -- "$prompt")" == /dev/null ]] ||
            [[ "$pkind" == custom && -f "$prompt" && ! -L "$prompt" && "$(<"$prompt")" == $'[Service]\nType=idle' ]]; }; } ||
          { ps_bad "prompt $pkind ($pmode ${ps_item:-live})"; return 1; }
      done
    done
  done
  rm -f -- "$dropin" "$prompt"
  : >"$root/sudo.log"
  ULS_SUDO_LOG="$root/sudo.log" run_uls "$ps" "$ps/.config" "$ps/.local/state" "$with_startx" "$owner_file" /bin/bash --update
  [[ $rc -eq 0 && ! -e "$prompt" && "$(<"$root/sudo.log")" != *enable-autologin.sh* && "$out" == *"Nothing changed."* ]] ||
    { ps_bad "prompt plain password mode"; return 1; }

  [[ -z "$check_report" ]] || { echo "line that names --verify-session:$check_report"; return 1; }
)
if [[ $EUID -eq 0 ]]; then
  skip "install.sh live update summary (running as root)"
elif uls_out="$(update_launcher_summary_case 2>&1)"; then
  pass "install.sh reports update changes for owners and home-only accounts, keeps launcher safeguards and reserves first-install advice for installs"
else
  fail "install.sh --update launcher summary: $uls_out"
fi
rm -rf "$TMP_DIR/update_launcher_summary"
