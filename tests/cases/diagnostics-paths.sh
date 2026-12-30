#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# --resume-autostart, symlinked and ancestor home trust, unsafe state, and runtime counter diagnostics (sourced right after diagnostics.sh).
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# ---------------------------------------------------------------------------
# install.sh --resume-autostart checks the active launcher and clears pause state
# without rewriting home dotfiles
# ---------------------------------------------------------------------------
resume_autostart_case() (
  local ra_dir="$TMP_DIR/resume_autostart_case"
  local doctor_home="$ra_dir/home"
  local doctor_state="$ra_dir/state"
  local doctor_etc="$ra_dir/etc"
  local ra_runtime="$ra_dir/runtime"
  local ra_marker="$doctor_home/.config/lightxdm/no-autostart"
  local ra_empty_cmdline="$ra_dir/empty-cmdline"
  local ra_skip_cmdline="$ra_dir/skip-cmdline"
  local rc=0 out="" js_out="" before_bp="" before_xi="" before_gpg="" before_desk=""
  local ra_dir_want="" dry_flag="" help_out="" comp_out="" snap_before="" snap_after=""
  local -a edited_files=()

  rm -rf -- "$ra_dir"
  mkdir -p "$ra_dir"
  : >"$ra_empty_cmdline"
  printf 'rw lightxdm.autostart=0 quiet\n' >"$ra_skip_cmdline"

  ra_snapshot() {
    find "$doctor_home" "$doctor_state" "$ra_runtime" -printf '%p %y %s %m %T@\n' | LC_ALL=C sort
  }

  reset_ra_xfce() {
    reset_doctor_gnome_fixture
    rm -rf -- "$ra_runtime"
    mkdir -m 700 "$ra_runtime"
    rm -f -- "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
    cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
    printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
    cp -- "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
    printf '\n# user custom tweak\n' >>"$doctor_home/.xinitrc"
    chmod 755 "$doctor_home/.xinitrc"
    : >"$ra_marker"
    touch -d '@1700000000' "$ra_marker"
    printf '100\n101\n102\n' >"$doctor_state/lightxdm/startx-attempts"
    printf '100\n101\n102\n' >"$ra_runtime/lightxdm-startx-attempts"
  }

  if [[ $EUID -ne 0 ]]; then
    # (a) Valid edited ~/.xinitrc plus marker -> exit 0, marker and counters gone,
    # launcher and home dotfiles byte-identical, no *.lightxdm-edited* file.
    reset_ra_xfce
    before_bp="$(sha256sum <"$doctor_home/.bash_profile")"
    before_xi="$(sha256sum <"$doctor_home/.xinitrc")"
    before_gpg="$(sha256sum <"$doctor_home/.gpg-agent-gnome")"
    before_desk="$(sha256sum <"$doctor_home/$gpg_tty_entry")"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
    shopt -s dotglob nullglob
    edited_files=("$doctor_home"/*.lightxdm-edited*)
    shopt -u dotglob nullglob
    if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" || -e "$ra_marker" || -L "$ra_marker" ||
      -e "$doctor_state/lightxdm/startx-attempts" || -e "$ra_runtime/lightxdm-startx-attempts" ||
      "$(sha256sum <"$doctor_home/.bash_profile")" != "$before_bp" ||
      "$(sha256sum <"$doctor_home/.xinitrc")" != "$before_xi" ||
      "$(sha256sum <"$doctor_home/.gpg-agent-gnome")" != "$before_gpg" ||
      "$(sha256sum <"$doctor_home/$gpg_tty_entry")" != "$before_desk" ||
      ${#edited_files[@]} -ne 0 ]]; then
      echo "(a) valid edited ~/.xinitrc failed: rc=$rc edited=(${edited_files[*]}) out=[$out]"
      return 1
    fi

    # (b) Launcher with a missing command -> exit 1 naming --recover, marker and counters kept.
    reset_ra_xfce
    printf '#!/usr/bin/env bash\nexec missing-lightxdm-wm\n' >"$doctor_home/.xinitrc"
    chmod 755 "$doctor_home/.xinitrc"
    before_xi="$(sha256sum <"$doctor_home/.xinitrc")"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" || ! -f "$ra_marker" ||
      ! -f "$doctor_state/lightxdm/startx-attempts" || ! -f "$ra_runtime/lightxdm-startx-attempts" ||
      "$(sha256sum <"$doctor_home/.xinitrc")" != "$before_xi" ||
      "$out" != *"launcher fails its check — restore it: $CMD_INSTALL --recover"* ]]; then
      echo "(b) missing command launcher failed: rc=$rc out=[$out]"
      return 1
    fi

    # (b2) An X11 setup with a valid ~/.xinitrc but an executable ~/.wayland-session: the bash_profile gate starts
    # the Wayland launcher first, so the X11 launcher check must fail and keep the pause.
    reset_ra_xfce
    printf '#!/usr/bin/env bash\nexec true\n' >"$doctor_home/.wayland-session"
    chmod 755 "$doctor_home/.wayland-session"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
    rm -f -- "$doctor_home/.wayland-session"
    if [[ $rc -ne 1 || ! -f "$ra_marker" || ! -f "$doctor_state/lightxdm/startx-attempts" ||
      "$out" != *"launcher fails its check — restore it: $CMD_INSTALL --recover"* ]]; then
      echo "(b2) executable ~/.wayland-session on an X11 setup failed: rc=$rc out=[$out]"
      return 1
    fi

    # Usable session-wrapper and kernel lightxdm.autostart=0 notes are printed on resume.
    reset_ra_xfce
    local ra_wrapper="$doctor_home/.config/lightxdm/session-wrapper" ra_move
    printf '#!/bin/sh\nexec "$@"\n' >"$ra_wrapper"
    chmod 755 "$ra_wrapper"
    echo 'older wrapper' >"$ra_wrapper.off"
    ra_move="$(move_aside_cmd "$ra_wrapper" .off)"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_skip_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
    if [[ $rc -ne 0 || -e "$ra_marker" ||
      "$out" != *"suspect the session wrapper (disable it: $ra_move)"* ||
      "$out" != *"lightxdm.autostart=0 is on this boot's kernel command line"* ]] ||
      ! bash -c "$ra_move" || [[ -e "$ra_wrapper" || ! -x "$ra_wrapper.off" ||
        "$(<"$ra_wrapper.off.~1~")" != 'older wrapper' ]]; then
      echo "wrapper/kernel notes failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # (c) --dry-run prints "Remove auto-start pause marker" and changes nothing.
  reset_ra_xfce
  before_xi="$(sha256sum <"$doctor_home/.xinitrc")"
  snap_before="$(ra_snapshot)"
  rc=0
  out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart --dry-run 2>&1)" || rc=$?
  snap_after="$(ra_snapshot)"
  if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -f "$ra_marker" ||
    ! -f "$doctor_state/lightxdm/startx-attempts" || ! -f "$ra_runtime/lightxdm-startx-attempts" ||
    "$(sha256sum <"$doctor_home/.xinitrc")" != "$before_xi" ||
    "$snap_before" != "$snap_after" ||
    "$out" != *"Remove auto-start pause marker: $ra_marker"* ||
    "$out" != *"Clear crash-loop attempt counter: $doctor_state/lightxdm/startx-attempts"* ||
    "$out" != *"Clear crash-loop attempt counter: $ra_runtime/lightxdm-startx-attempts"* ]]; then
    echo "(c) dry-run failed: rc=$rc out=[$out]"
    return 1
  fi

  # (d) Marker that is a directory -> check_pause_marker_removable refusal.
  reset_ra_xfce
  rm -f -- "$ra_marker"
  mkdir "$ra_marker"
  printf -v ra_dir_want 'ERROR: %s is a directory; move it aside, then re-run: mv -- %q %q' \
    "$ra_marker" "$ra_marker" "$ra_marker.lightxdm-moved"
  for dry_flag in --dry-run ""; do
    [[ -n "$dry_flag" || $EUID -ne 0 ]] || continue
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart ${dry_flag:+"$dry_flag"} 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -d "$ra_marker" || ! -f "$doctor_state/lightxdm/startx-attempts" ||
      "$out" != *"$ra_dir_want"* ]]; then
      echo "(d) directory marker (${dry_flag:-live}) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # Symlinked marker and symlinked ~/.config/lightxdm are never removed.
  reset_ra_xfce
  rm -f -- "$ra_marker"
  : >"$ra_dir/sym-target"
  ln -s "$ra_dir/sym-target" "$ra_marker"
  for dry_flag in --dry-run ""; do
    [[ -n "$dry_flag" || $EUID -ne 0 ]] || continue
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart ${dry_flag:+"$dry_flag"} 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -L "$ra_marker" || ! -f "$ra_dir/sym-target" || ! -f "$doctor_state/lightxdm/startx-attempts" ]]; then
      echo "symlinked marker (${dry_flag:-live}) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  reset_ra_xfce
  rm -rf -- "$doctor_home/.config/lightxdm" "$ra_dir/real-lightxdm"
  mkdir -p "$ra_dir/real-lightxdm"
  : >"$ra_dir/real-lightxdm/no-autostart"
  ln -s "$ra_dir/real-lightxdm" "$doctor_home/.config/lightxdm"
  for dry_flag in --dry-run ""; do
    [[ -n "$dry_flag" || $EUID -ne 0 ]] || continue
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart ${dry_flag:+"$dry_flag"} 2>&1)" || rc=$?
    if [[ $rc -ne 1 || ! -f "$ra_dir/real-lightxdm/no-autostart" ||
      "$out" != *"Refusing to modify $ra_marker inside a symlinked config directory."* ]]; then
      echo "symlinked config dir (${dry_flag:-live}) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # (e) Root without --dry-run refused (via unshare -r when running non-root).
  if [[ $EUID -eq 0 ]] || unshare -r true >/dev/null 2>&1; then
    local -a root_prefix=()
    [[ $EUID -eq 0 ]] || root_prefix=(unshare -r)
    reset_ra_xfce
    rc=0
    out="$(
      env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
        HOME="$doctor_home" \
        USER="testuser" \
        XDG_STATE_HOME="$doctor_state" \
        XDG_RUNTIME_DIR="$ra_runtime" \
        SESSION_ROOT="$doctor_root" \
        KERNEL_CMDLINE_FILE="$ra_empty_cmdline" \
        DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
        PATH="$doctor_bin:/usr/bin:/bin" \
        "${root_prefix[@]}" bash "$REPO_ROOT/install.sh" --resume-autostart 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" || ! -f "$ra_marker" ||
      "$out" != *"Do not run --resume-autostart as root"* ]]; then
      echo "(e) root refusal failed: rc=$rc out=[$out]"
      return 1
    fi
    snap_before="$(ra_snapshot)"
    rc=0
    out="$(
      env -u SUDO_USER -u SUDO_UID -u DISPLAY -u WAYLAND_DISPLAY \
        HOME="$doctor_home" \
        USER="testuser" \
        XDG_STATE_HOME="$doctor_state" \
        XDG_RUNTIME_DIR="$ra_runtime" \
        SESSION_ROOT="$doctor_root" \
        KERNEL_CMDLINE_FILE="$ra_empty_cmdline" \
        DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
        PATH="$doctor_bin:/usr/bin:/bin" \
        "${root_prefix[@]}" bash "$REPO_ROOT/install.sh" --resume-autostart --dry-run 2>&1
    )" || rc=$?
    snap_after="$(ra_snapshot)"
    if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -f "$ra_marker" ||
      "$snap_before" != "$snap_after" ||
      "$out" != *"Remove auto-start pause marker: $ra_marker"* ]]; then
      echo "(e) root --dry-run failed: rc=$rc out=[$out]"
      return 1
    fi
  fi

  # (f) Not paused -> exit 0 with "not paused".
  reset_ra_xfce
  rm -f -- "$ra_marker"
  for dry_flag in --dry-run ""; do
    [[ -n "$dry_flag" || $EUID -ne 0 ]] || continue
    [[ "$dry_flag" != --dry-run ]] || snap_before="$(ra_snapshot)"
    rc=0
    out="$(DOCTOR_RUNTIME_DIR="$ra_runtime" KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart ${dry_flag:+"$dry_flag"} 2>&1)" || rc=$?
    [[ "$dry_flag" != --dry-run ]] || snap_after="$(ra_snapshot)"
    if [[ $rc -ne 0 || -e "$doctor_dir/sudo.log" || "$out" != *"not paused"* ||
      ( "$dry_flag" == --dry-run && "$snap_before" != "$snap_after" ) ]]; then
      echo "(f) not paused (${dry_flag:-live}) failed: rc=$rc out=[$out]"
      return 1
    fi
  done

  # (g) A --doctor pause row containing --resume-autostart while keeping PAUSE_RESUME,
  # and omitting --resume-autostart when no desktop is saved (that command stops then) or when the pause marker
  # is a symlink to an existing regular file.
  reset_ra_xfce
  rc=0
  out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Auto-start pause: FAIL"* ||
    "$out" != *"then resume: rm ~/.config/lightxdm/no-autostart (or: $CMD_INSTALL --resume-autostart, which checks the launcher first)"* ]]; then
    echo "(g) --doctor pause row failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  js_out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor --json 2>"$ra_dir/doc_reg.err")" || rc=$?
  if [[ $rc -ne 1 || -s "$ra_dir/doc_reg.err" || -e "$doctor_dir/sudo.log" ]] ||
    ! JSON_OUT="$js_out" WANT="then resume: rm ~/.config/lightxdm/no-autostart (or: $CMD_INSTALL --resume-autostart, which checks the launcher first)" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Auto-start pause"]["status"] == "fail", checks
assert checks["Auto-start pause"]["detail"].endswith(os.environ["WANT"]), checks["Auto-start pause"]
PY
  then
    echo "(g) --doctor --json regular marker failed: rc=$rc err=$(cat "$ra_dir/doc_reg.err") out=[$js_out]"
    return 1
  fi

  mv -- "$doctor_state/lightxdm/install-choices" "$ra_dir/saved-choices"
  rc=0
  out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --resume-autostart 2>&1)" || rc=$?
  if [[ $EUID -ne 0 && ( $rc -ne 1 || "$out" != *"No saved install choices"* || ! -e "$ra_marker" ) ]]; then
    echo "(g) --resume-autostart without a saved desktop did not stop: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor 2>&1)" || rc=$?
  js_out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor --json 2>&1)" || true
  if [[ $rc -ne 1 || "$out" != *"Auto-start pause: FAIL"*", then resume: rm ~/.config/lightxdm/no-autostart)"* ||
    "$js_out" != *", then resume: rm ~/.config/lightxdm/no-autostart\""* || "$out$js_out" == *"--resume-autostart"* ]]; then
    echo "(g) --doctor pause row without a saved desktop failed: rc=$rc out=[$out] json=[$js_out]"
    return 1
  fi
  mv -- "$ra_dir/saved-choices" "$doctor_state/lightxdm/install-choices"

  # Symlinked pause marker (pointing to an existing regular file) keeps PAUSE_RESUME without --resume-autostart.
  rm -f -- "$ra_marker"
  : >"$ra_dir/sym-target"
  ln -s "$ra_dir/sym-target" "$ra_marker"
  rc=0
  out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Auto-start pause: FAIL"* ||
    "$out" != *"then resume: rm ~/.config/lightxdm/no-autostart)"* ||
    "$out" == *"--resume-autostart"* ]]; then
    echo "(g) --doctor symlinked marker (x11) failed: rc=$rc out=[$out]"
    return 1
  fi
  rc=0
  js_out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor --json 2>"$ra_dir/doc_sym.err")" || rc=$?
  if [[ $rc -ne 1 || -s "$ra_dir/doc_sym.err" || -e "$doctor_dir/sudo.log" ]] ||
    ! JSON_OUT="$js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Auto-start pause"]["status"] == "fail", checks
detail = checks["Auto-start pause"]["detail"]
assert detail.endswith("then resume: rm ~/.config/lightxdm/no-autostart"), detail
assert "--resume-autostart" not in detail, detail
PY
  then
    echo "(g) --doctor --json symlinked marker failed: rc=$rc err=$(cat "$ra_dir/doc_sym.err") out=[$js_out]"
    return 1
  fi
  : >"$doctor_home/.config/lightxdm/session-journal"
  rc=0
  out="$(KERNEL_CMDLINE_FILE="$ra_empty_cmdline" run_doctor_cmd --doctor 2>&1)" || rc=$?
  if [[ $rc -ne 1 || -e "$doctor_dir/sudo.log" ||
    "$out" != *"Auto-start pause: FAIL"* ||
    "$out" != *"then resume: rm ~/.config/lightxdm/no-autostart)"* ||
    "$out" == *"--resume-autostart"* ]]; then
    echo "(g) --doctor symlinked marker (journal) failed: rc=$rc out=[$out]"
    return 1
  fi

  # --help and bash completion expose --resume-autostart dynamically.
  help_out="$(bash "$REPO_ROOT/install.sh" --help 2>&1)" || { echo "--help failed"; return 1; }
  if [[ "$help_out" != *$'\n'"  --resume-autostart "* || "$help_out" != *"[--resume-autostart [--dry-run]]"* ]]; then
    echo "--help missing --resume-autostart"
    return 1
  fi
  comp_out="$(
    export HOME="$doctor_home" LIGHTXDM_DIR="$REPO_ROOT" PATH="$REPO_ROOT/bin:$PATH"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --re)
    COMP_CWORD=1
    _lightxdm_complete lightxdm-install
    printf '%s\n' "${COMPREPLY[*]}"
  )" || { echo "bash completion failed"; return 1; }
  if [[ "$comp_out" != "--recover --resume-autostart" ]]; then
    echo "bash completion missed --resume-autostart: got [$comp_out]"
    return 1
  fi
)
if ra_out="$(resume_autostart_case 2>&1)"; then
  pass "install.sh --resume-autostart validates the active launcher, clears pause marker and counters without rewriting dotfiles, refuses unsafe/root/broken cases, and appears in --doctor pause advice"
else
  fail "install.sh --resume-autostart: $ra_out"
fi
rm -rf "$TMP_DIR/resume_autostart_case"

# ---------------------------------------------------------------------------
# install.sh --doctor directs broken/missing session dotfiles to --recover
# ---------------------------------------------------------------------------
doctor_hints_ok=1
doctor_hints_report=""

# Missing ~/.wayland-session (Wayland de=gnome)
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session"
doc_checkout="$TMP_DIR/İndirilenler lightXDM"
ln -s "$REPO_ROOT" "$doc_checkout"
doc_rc=0
doc_out="$(LC_ALL=C REPO_ROOT="$doc_checkout" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" missing-wl rc=$doc_rc out=[$doc_out];"
fi
doc_recover="${doc_out#*for de=gnome — restore with: }"
doc_recover="${doc_recover%%)*}"
for doc_shell in bash fish; do
  doc_runner=(bash)
  if [[ "$doc_shell" == fish ]]; then
    if ! command -v fish >/dev/null 2>&1; then
      skip "--doctor recovery command in fish (fish missing)"
      continue
    fi
    doc_runner=(fish --no-config)
  fi
  if [[ "$doc_recover" == "bash "*" --recover" && "$doc_recover" != *"\$'"* ]] &&
    doc_preview="$(HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" PATH="$doctor_bin:$PATH" \
      "${doc_runner[@]}" -c "$doc_recover --dry-run" 2>&1)" &&
    [[ "$doc_preview" == *"Recovering lightXDM home session for de=gnome (dry run"* ]]; then
    pass "--doctor recovery command runs in $doc_shell from a path with İ and a space"
  else
    fail "--doctor recovery command in $doc_shell ($doc_recover, out=${doc_preview:-})"
  fi
done
# The other two scripts print commands of their own.
doc_etc="$TMP_DIR/doc_etc"
mkdir -p "$doc_etc/getty.d"
printf 'auth optional pam_gnome_keyring.so\n' >"$doc_etc/login"
doc_env=(env -u SUDO_USER LC_ALL=C HOME="$doctor_home" TARGET_HOME="$doctor_home" OVERRIDE_DIR="$doc_etc/getty.d"
  LOGIN_FILE="$doc_etc/login" GNOME_SESSION_TYPE_DEST="$doc_etc/none" PAM_KEYRING_STATE="$doc_etc/none"
  PAM_LOGIN_BASE_STATE="$doc_etc/none" DM_STATE_FILE="$doc_etc/none" POLKIT_RULE="$doc_etc/none")
doc_out="$("${doc_env[@]}" bash "$doc_checkout/uninstall.sh" --keyring-only --dry-run 2>&1)" || doc_out+=" rc=$?"
printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser tty1\n' >"$doc_etc/getty.d/lightxdm-autologin.conf"
doc_out+="$("${doc_env[@]}" bash "$doc_checkout/enable-autologin.sh" --status 2>&1)" || doc_out+=" rc=$?"
if [[ "$doc_out" == *"run: sudo bash ${doc_checkout// /\\ }/enable-autologin.sh "* &&
  "$doc_out" == *"run 'sudo bash ${doc_checkout// /\\ }/uninstall.sh --keyring-only'"* ]]; then
  pass "uninstall.sh and enable-autologin.sh print their commands with a readable İ in the path"
else
  fail "commands of uninstall.sh and enable-autologin.sh from a path with İ ($doc_out)"
fi

# Broken symlink ~/.wayland-session
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session"
ln -s /nonexistent "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"broken symlink"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" broken-wl-symlink rc=$doc_rc out=[$doc_out];"
fi

# Broken symlink and missing ~/.xinitrc (X11 de=xfce)
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
ln -s /nonexistent "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"broken symlink"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" broken-xi-symlink rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"missing"* || "$doc_out" != *"de=xfce"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" missing-xi rc=$doc_rc out=[$doc_out];"
fi

# A directory at ~/.xinitrc is not a regular file, not missing: --recover cannot back it up in place
mkdir "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
rmdir "$doctor_home/.xinitrc"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL ($doctor_home/.xinitrc is not a regular file — move it aside"* ||
  "$doc_out" == *"missing $doctor_home/.xinitrc for de=xfce"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" dir-xi rc=$doc_rc out=[$doc_out];"
fi

# A directory at ~/.wayland-session (Wayland de=gnome) is not a regular file, not missing
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session"
mkdir "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL ($doctor_home/.wayland-session is not a regular file — move it aside"* ||
  "$doc_out" == *"missing $doctor_home/.wayland-session for de=gnome"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" dir-wl rc=$doc_rc out=[$doc_out];"
fi

# Stripped and missing ~/.bash_profile
reset_doctor_gnome_fixture
printf '# empty\n' >"$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" stripped-bash-profile rc=$doc_rc out=[$doc_out];"
fi
if [[ "$(grep -F 'Login shell auto-start:' <<<"$doc_out" || true)" != "Login shell auto-start: FAIL ("*"install.sh --recover)" ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" saved-de-plain-recover out=[$doc_out];"
fi

rm -f "$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Login shell auto-start: FAIL"* || "$doc_out" != *"--recover"* || "$doc_out" == *"--update"* || "$doc_out" == *"lightxdm-update"* ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" missing-bash-profile rc=$doc_rc out=[$doc_out];"
fi

# No saved desktop: plain --recover would exit "No saved install choices", so the hints name --de
# (bash) or drop --fix for --setup-shell (outdated zsh block)
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices" "$doctor_home/.wayland-session"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
printf '# empty\n' >"$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$(grep -F 'Login shell auto-start:' <<<"$doc_out" || true)" != "Login shell auto-start: FAIL ("*"install.sh --recover --de <id>)" ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" no-saved-de-recover rc=$doc_rc out=[$doc_out];"
fi
printf '# >>> lightXDM TTY1 auto-start >>>\nexec startx\n# <<< lightXDM TTY1 auto-start <<<\n' >"$doctor_home/.zprofile"
doc_out="$(FAKE_SHELL=/usr/bin/zsh run_doctor_cmd --doctor 2>&1)" || true
if [[ "$(grep -F 'Login shell auto-start:' <<<"$doc_out" || true)" != "Login shell auto-start: WARN ("*"is outdated — refresh with: "*"install.sh --setup-shell zsh)" ]]; then
  doctor_hints_ok=0
  doctor_hints_report+=" no-saved-de-outdated-zsh out=[$doc_out];"
fi

if [[ $doctor_hints_ok -eq 1 ]]; then
  pass "install.sh --doctor directs broken/missing session dotfiles and stripped ~/.bash_profile to --recover"
else
  fail "install.sh --doctor repair hints:$doctor_hints_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor preserves --keyring kwallet on custom sessions and avoids duplicate symlink ok output
# ---------------------------------------------------------------------------
doctor_diag_ok=1
doctor_diag_report=""

# 1) Custom desktop installed with kwallet gets --keyring kwallet in .pacnew and missing-kwallet hints
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=customwm\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf '#!/bin/bash\nexec startxfce4\n' >"$doctor_home/.config/lightxdm/.wayland-session-customwm"
cp "$doctor_home/.config/lightxdm/.wayland-session-customwm" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
# updated pambase
auth       include      system-local-login
session    include      system-local-login
EOF
: >"$doctor_etc/pam.d/login.pacnew"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 ||
  "$doc_out" != *"PAM .pacnew: FAIL"* ||
  "$doc_out" != *"PAM keyring: FAIL"* ||
  "$doc_out" != *"--pam-only --de customwm --keyring kwallet"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" custom-kwallet-pacnew rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_etc/pam.d/login.pacnew"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
doc_rc=0
doc_out="$(run_doctor_cmd --fix --dry-run 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"$PAM_KWALLET_AUTH"* || "$doc_out" != *"$PAM_KWALLET_SESSION"* ||
  "$doc_out" != *"record: $doctor_etc/lightxdm/pam-keyring (kwallet)"* || "$doc_out" == *"pam_gnome_keyring.so"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" custom-kwallet-fix-preview rc=$doc_rc out=[$doc_out];"
fi

# 2) Partial kwallet PAM lines without pam-keyring state file still include --keyring kwallet for custom id
rm -f "$doctor_root/usr/lib/security/pam_kwallet5.so" "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       [default=ignore]   pam_kwallet5.so
session    include      system-local-login
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"partial keyring PAM lines"* || "$doc_out" != *"--pam-only --de customwm --keyring kwallet"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" partial-kwallet rc=$doc_rc out=[$doc_out];"
fi

# 3) Built-in plasma missing kwallet PAM lines emits --pam-only --de plasma without --keyring
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"--pam-only --de plasma)"* || "$doc_out" == *"--keyring"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" builtin-plasma-no-keyring rc=$doc_rc out=[$doc_out];"
fi

# 4) Valid ~/.xinitrc symlink emits only WARN (never contradictory Session launcher: ok) and directory symlinks FAIL
reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/real-xinitrc"
ln -s "$doctor_home/real-xinitrc" "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session launcher: WARN"* || "$doc_out" == *"Session launcher: ok"* || "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" valid-xi-symlink rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_home/.xinitrc"
mkdir -p "$doctor_home/dir-launcher"
ln -s "$doctor_home/dir-launcher" "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"symlink to a non-regular file"* || "$doc_out" == *"Session launcher: ok"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" dir-xi-symlink rc=$doc_rc out=[$doc_out];"
fi

# 5) Built-in desktops with mismatched pam-keyring or partial foreign PAM lines warn accurately without contradictory --pam-only hints
reset_doctor_gnome_fixture
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
printf 'gnome\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM keyring state: WARN"* ||
  "$doc_out" != *"PAM keyring: FAIL (expected kwallet5 lines for de=plasma missing"* ||
  "$doc_out" != *"--pam-only --de plasma)"* ||
  "$doc_out" == *"recorded gnome keyring lines missing"* ||
  "$doc_out" == *"--keyring"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" plasma-mismatch-missing-kwallet rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"PAM keyring state: WARN"* ||
  "$doc_out" != *"PAM keyring: ok"* ||
  "$doc_out" == *"PAM keyring: FAIL"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" plasma-mismatch-has-kwallet rc=$doc_rc out=[$doc_out];"
fi

rm -f "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_GNOME_KEYRING_AUTH
session    include      system-local-login
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"PAM foreign keyring: WARN (partial gnome PAM lines"* ||
  "$doc_out" == *"PAM keyring: FAIL"* || "$doc_out" == *"--pam-only"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" plasma-partial-foreign-gnome rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=xfce\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"PAM keyring state: WARN"* ||
  "$doc_out" != *"PAM keyring: FAIL (expected gnome keyring lines for de=xfce missing"* ||
  "$doc_out" != *"--pam-only --de xfce)"* ||
  "$doc_out" == *"recorded kwallet5 lines missing"* ||
  "$doc_out" == *"--keyring"* ]]; then
  doctor_diag_ok=0
  doctor_diag_report+=" xfce-mismatch-missing-gnome rc=$doc_rc out=[$doc_out];"
fi

if [[ $doctor_diag_ok -eq 1 ]]; then
  pass "install.sh --doctor preserves --keyring kwallet hints for custom sessions and diagnoses X11/directory symlink launchers cleanly"
else
  fail "install.sh --doctor custom kwallet/symlink diagnostics:$doctor_diag_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor names an installed light-locker on an X11 desktop as information: the exit status and the summary
# stay as without it. Plasma, which has its own locker, and a system without light-locker get no row.
# ---------------------------------------------------------------------------
doctor_ll_report=""
printf '#!/bin/sh\nexit 0\n' >"$doctor_dir/light-locker"
chmod +x "$doctor_dir/light-locker"
for doctor_ll_de in xfce plasma; do
  reset_doctor_gnome_fixture
  printf 'de=%s\nno_packages=1\n' "$doctor_ll_de" >"$doctor_state/lightxdm/install-choices"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_ll_rc=0
  doc_ll_out="$(LIGHT_LOCKER_BIN="$doctor_dir/light-locker" run_doctor_cmd --doctor 2>&1)" || doc_ll_rc=$?
  doc_ll_row="$(grep '^Screen lock note: ' <<<"$doc_ll_out" || true)"
  if [[ "$doctor_ll_de" == xfce ]]; then
    [[ "$doc_ll_row" == "Screen lock note: light-locker locks the screen only under LightDM"* ]] || doctor_ll_report+=" xfce: no row;"
    doc_ll_out="$(grep -v '^Screen lock note: ' <<<"$doc_ll_out")"
  fi
  # Everything but the row, the summary included, is the run without light-locker.
  if [[ $doc_ll_rc -ne $doc_rc || "$doc_out" != *"Doctor: "* || "$doc_out" == *"Screen lock note"* || "$doc_ll_out" != "$doc_out" ]]; then
    doctor_ll_report+=" $doctor_ll_de rc=$doc_rc/$doc_ll_rc without=[$doc_out] with=[$doc_ll_out];"
  fi
done
if [[ -z "$doctor_ll_report" ]]; then
  pass "install.sh --doctor names light-locker on an X11 desktop as information, without changing its result"
else
  fail "install.sh --doctor light-locker note:$doctor_ll_report"
fi

# ---------------------------------------------------------------------------
# preserve_dotfile / dotfile_unchanged unreadable-file safety and run_recover parent-symlink guards
# ---------------------------------------------------------------------------
dot_guard_ok=1
dot_guard_report=""

if [[ $EUID -ne 0 ]]; then
  # 1) Unreadable dotfile in --recover fails cleanly with actionable message and leaves target intact
  reset_doctor_gnome_fixture
  printf '# secret bash_profile\n' >"$doctor_home/.bash_profile"
  chmod 000 "$doctor_home/.bash_profile"
  rec_rc=0
  rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
  chmod 644 "$doctor_home/.bash_profile"
  if [[ $rec_rc -ne 1 || "$rec_out" != *"Cannot read $doctor_home/.bash_profile to preserve it"* ||
    "$(cat "$doctor_home/.bash_profile")" != "# secret bash_profile" ]]; then
    dot_guard_ok=0
    dot_guard_report+=" unreadable-target rc=$rec_rc out=[$rec_out];"
  fi

  # 1b) --recover --dry-run stops on an unreadable dotfile with the same message instead of previewing it, and
  # the command it names, pasted as printed, lets the next dry run preview the file
  reset_doctor_gnome_fixture
  rec_dot="$doctor_home/.gpg-agent-gnome"
  printf '# private helper\n' >"$rec_dot"
  chmod 000 "$rec_dot"
  printf -v rec_fix_want 'chmod u+r -- %q' "$rec_dot"
  printf -v rec_msg 'Cannot read %s to preserve it; fix permissions on %s (chmod u+r -- %q) and re-run.' "$rec_dot" "$rec_dot" "$rec_dot"
  rec_rc=0
  rec_out="$(run_doctor_cmd --recover --dry-run 2>&1)" || rec_rc=$?
  rec_fix="${rec_out##*"fix permissions on $rec_dot ("}"
  rec_fix="${rec_fix%%") and re-run."*}"
  rec_fix_rc=1 rec_after_rc=1 rec_after=""
  if [[ "$rec_fix" == "$rec_fix_want" ]]; then
    rec_fix_rc=0
    eval "$rec_fix" || rec_fix_rc=$?
    rec_after_rc=0
    rec_after="$(run_doctor_cmd --recover --dry-run 2>&1)" || rec_after_rc=$?
  fi
  chmod 644 "$rec_dot"
  if [[ $rec_rc -ne 1 || "$rec_out" == *"Dotfile: $rec_dot"* || "$rec_out" != *"$rec_msg"* ||
    $rec_fix_rc -ne 0 || $rec_after_rc -ne 0 || "$rec_after" != *"Dotfile: $rec_dot"* ]]; then
    dot_guard_ok=0
    dot_guard_report+=" unreadable-target-dry-run rc=$rec_rc fix=[$rec_fix] fix-rc=$rec_fix_rc after-rc=$rec_after_rc out=[$rec_out] after=[$rec_after];"
  fi

  # 1c) A dotfile directory lightXDM cannot search (600) or write (500), or with no ~/.config/autostart
  # such a ~/.config, stops the dry runs and the live --recover with one message naming it, before the
  # live run writes there (no raw shell error). Start with no ~/.config/autostart; the mode
  # goes back before each reset (rm -rf).
  dot_dir="$doctor_home/.config/autostart"
  printf -v dot_dir_msg 'Cannot search or write %s for %s/lightxdm-gpg-agent-tty.desktop; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
    "$dot_dir" "$dot_dir" "$dot_dir" "$dot_dir"
  for dot_dir_at in "$dot_dir" "$doctor_home/.config"; do
    printf -v dot_dir_at_msg 'Cannot search or write %s for %s/lightxdm-gpg-agent-tty.desktop; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
      "$dot_dir_at" "$dot_dir" "$dot_dir_at" "$dot_dir_at"
    for dot_dir_mode in 600 500; do
      reset_doctor_gnome_fixture
      rm -rf "$dot_dir"
      mkdir -p "$dot_dir_at"
      chmod "$dot_dir_mode" "$dot_dir_at"
      for dot_dir_args in "--recover --dry-run" "--dry-run --de xfce --no-packages" "--recover"; do
        rec_rc=0
        # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
        rec_out="$(run_doctor_cmd $dot_dir_args 2>&1)" || rec_rc=$?
        if [[ $rec_rc -ne 1 || "$rec_out" == *"Permission denied"* || "$rec_out" == *"Dotfile: $dot_dir/lightxdm-gpg-agent-tty.desktop"* ||
          "$rec_out" != *"$dot_dir_at_msg"* ]]; then
          dot_guard_ok=0
          dot_guard_report+=" unusable-dir-$dot_dir_mode [$dot_dir_at] [$dot_dir_args] rc=$rec_rc out=[$rec_out];"
        fi
      done
      chmod 755 "$dot_dir_at"
    done
  done
  # --update of an older unchanged copy (refreshed) and an edited one (template beside it), and --dotfile-updates
  # accept and dismiss (which keep the pending copy), stop the same way in a read-only directory, in the
  # previews as in the live runs; so does --update when an unsearchable directory hides an installed
  # (recorded) entry, which is not gone.
  reset_doctor_gnome_fixture
  mkdir -p "$dot_dir"
  printf '# an older version\n' >"$dot_dir/lightxdm-gpg-agent-tty.desktop"
  sha256sum <"$dot_dir/lightxdm-gpg-agent-tty.desktop" |
    awk '{print $1 "  .config/autostart/lightxdm-gpg-agent-tty.desktop"}' >"$doctor_state/lightxdm/installed-dotfiles"
  for dot_dir_case in update-dry-run update-live edited-update-dry-run edited-update-live accept-dry-run accept-live \
    dismiss-dry-run dismiss-live hidden-update-dry-run hidden-update-live; do
    case "$dot_dir_case" in
      edited-update-dry-run) printf '# edited\n' >>"$dot_dir/lightxdm-gpg-agent-tty.desktop" ;;
      accept-dry-run) cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$dot_dir/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ;;
      hidden-update-dry-run) sha256sum <"$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" |
        awk '{print $1 "  .config/autostart/lightxdm-gpg-agent-tty.desktop"}' >"$doctor_state/lightxdm/installed-dotfiles" ;;
    esac
    chmod 500 "$dot_dir"
    [[ "$dot_dir_case" != hidden-* ]] || chmod 600 "$dot_dir"
    rec_rc=0
    case "$dot_dir_case" in
      *update-dry-run) rec_out="$(run_doctor_cmd --update --dry-run 2>&1)" || rec_rc=$? ;;
      *update-live)
        # run_doctor_cmd's sudo fails before a live --update reaches the dotfiles: run that step directly.
        # shellcheck disable=SC2016 # expand inside the child shell
        rec_out="$(HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" UPDATE_RUN=1 bash -c 'source "$1/install.sh" &&
          copy_dotfile 0 644 "$1/dotfiles/lightxdm-gpg-agent-tty.desktop" "$2"' _ "$REPO_ROOT" "$dot_dir/lightxdm-gpg-agent-tty.desktop" 2>&1)" || rec_rc=$?
        ;;
      accept-dry-run) rec_out="$(run_doctor_cmd --dotfile-updates accept --dry-run 2>&1)" || rec_rc=$? ;;
      accept-live) rec_out="$(run_doctor_cmd --dotfile-updates accept 2>&1)" || rec_rc=$? ;;
      dismiss-dry-run) rec_out="$(run_doctor_cmd --dotfile-updates dismiss --dry-run 2>&1)" || rec_rc=$? ;;
      dismiss-live) rec_out="$(run_doctor_cmd --dotfile-updates dismiss 2>&1)" || rec_rc=$? ;;
    esac
    chmod 755 "$dot_dir"
    if [[ $rec_rc -ne 1 || "$rec_out" != *"$dot_dir_msg"* || "$rec_out" == *"Permission denied"* ||
      "$rec_out" == *"Dotfile: $dot_dir/lightxdm-gpg-agent-tty.desktop"* || "$rec_out" == *"Would adopt"* ||
      "$rec_out" == *"Would dismiss"* || ( "$dot_dir_case" == dismiss-* && ! -f "$dot_dir/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ) ]]; then
      dot_guard_ok=0
      dot_guard_report+=" dir-$dot_dir_case rc=$rec_rc out=[$rec_out];"
    fi
  done
  # A copy with the current text needs no write there, but the waiting copy beside it has to go.
  cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$dot_dir/lightxdm-gpg-agent-tty.desktop"
  chmod 644 "$dot_dir/lightxdm-gpg-agent-tty.desktop"
  for dot_dir_case in "waiting|1|$dot_dir_msg" "current|0|Dotfile: $dot_dir/lightxdm-gpg-agent-tty.desktop (up to date)"; do
    [[ "$dot_dir_case" != current* ]] || rm "$dot_dir/lightxdm-gpg-agent-tty.desktop.lightxdm-new"
    chmod 500 "$dot_dir"
    rec_rc=0
    rec_out="$(run_doctor_cmd --update --dry-run 2>&1)" || rec_rc=$?
    chmod 755 "$dot_dir"
    if [[ "$rec_rc" != "$(cut -d'|' -f2 <<<"$dot_dir_case")" || "$rec_out" != *"${dot_dir_case#*|*|}"* ]]; then
      dot_guard_ok=0
      dot_guard_report+=" dir-${dot_dir_case%%|*}-update-dry-run rc=$rec_rc out=[$rec_out];"
    fi
  done
  # ...and with that record, an entry gone from a read-only directory stays removed, as nothing is written.
  rm -f "$dot_dir"/lightxdm-gpg-agent-tty.desktop*
  chmod 500 "$dot_dir"
  rec_rc=0
  rec_out="$(run_doctor_cmd --update --dry-run 2>&1)" || rec_rc=$?
  chmod 755 "$dot_dir"
  if [[ $rec_rc -ne 0 || "$rec_out" != *"Dotfile: $dot_dir/lightxdm-gpg-agent-tty.desktop (stays removed: --update)"* ]]; then
    dot_guard_ok=0
    dot_guard_report+=" dir-removed-update-dry-run rc=$rec_rc out=[$rec_out];"
  fi

  # 2) Unreadable .lightxdm.bak does not crash preserve_dotfile; user edit is saved to .lightxdm-edited
  reset_doctor_gnome_fixture
  printf '# original backup\n' >"$doctor_home/.wayland-session.lightxdm.bak"
  chmod 000 "$doctor_home/.wayland-session.lightxdm.bak"
  printf '#!/bin/bash\n# edited launcher\n' >"$doctor_home/.wayland-session"
  chmod 755 "$doctor_home/.wayland-session"
  rec_rc=0
  rec_out="$(run_doctor_cmd --recover 2>&1)" || rec_rc=$?
  chmod 644 "$doctor_home/.wayland-session.lightxdm.bak"
  if [[ $rec_rc -ne 0 || ! -e "$doctor_home/.wayland-session.lightxdm-edited" ||
    "$(cat "$doctor_home/.wayland-session.lightxdm.bak")" != "# original backup" ]]; then
    dot_guard_ok=0
    dot_guard_report+=" unreadable-backup rc=$rec_rc out=[$rec_out];"
  fi

  # 3) dotfile_unchanged treats unreadable dotfile as modified without leaking Permission denied stderr
  unr_upd_home="$doctor_dir/unreadable_upd_home"
  mkdir -p "$unr_upd_home"
  printf '#!/bin/bash\n# locked\n' >"$unr_upd_home/.wayland-session"
  chmod 000 "$unr_upd_home/.wayland-session"
  unr_err="$doctor_dir/unreadable_upd.err"
  unr_rc=0
  env \
    HOME="$unr_upd_home" \
    XDG_STATE_HOME="$doctor_dir/unreadable_state" \
    UPDATE_RUN=1 \
    bash -s "$REPO_ROOT" "$unr_upd_home" >/dev/null 2>"$unr_err" <<'EOF' || unr_rc=$?
      set -euo pipefail
      # shellcheck source=/dev/null
      source "$1/install.sh"
      copy_dotfile 0 755 "$1/dotfiles/.wayland-session-gnome" "$2/.wayland-session"
EOF
  chmod 644 "$unr_upd_home/.wayland-session"
  unr_err_text="$(cat "$unr_err" 2>/dev/null || true)"
  if [[ $unr_rc -ne 0 || "$unr_err_text" == *"Permission denied"* || "$unr_err_text" != *"has your own edits"* || ! -f "$unr_upd_home/.wayland-session.lightxdm-new" ]]; then
    dot_guard_ok=0
    dot_guard_report+=" dotfile-unchanged-unreadable rc=$unr_rc err=$unr_err_text;"
  fi
fi

# 4) run_recover refuses symlinked ~/.config and default ~/.local/state parent paths
rec_sym_home="$doctor_dir/rec_sym_home"
rec_outside="$doctor_dir/rec_outside"
mkdir -p "$rec_sym_home/.config_target/autostart" "$rec_sym_home/.local_target/state/lightxdm" "$rec_outside"
ln -s "$rec_outside" "$rec_sym_home/.config"
mkdir -p "$rec_outside/autostart"
: >"$rec_outside/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"
ln -s "$rec_sym_home/.local_target" "$rec_sym_home/.local"
printf '100\n' >"$rec_sym_home/.local_target/state/lightxdm/startx-attempts"
rec_rc=0
rec_out="$(
  env -u SUDO_USER -u XDG_STATE_HOME HOME="$rec_sym_home" PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" --recover --de xfce 2>&1
)" || rec_rc=$?
if [[ $rec_rc -ne 0 ||
  -e "$rec_outside/autostart/lightxdm-gpg-agent-tty.desktop" ||
  ! -e "$rec_outside/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new" ||
  ! -e "$rec_sym_home/.local_target/state/lightxdm/startx-attempts" ||
  "$rec_out" != *"Refusing to modify $rec_sym_home/.config/autostart/lightxdm-gpg-agent-tty.desktop.lightxdm-new"* ||
  "$rec_out" != *"Refusing to clear $rec_sym_home/.local/state/lightxdm/startx-attempts"* ]]; then
  dot_guard_ok=0
  dot_guard_report+=" recover-parent-symlinks rc=$rec_rc out=[$rec_out];"
fi

# 5) --doctor rejects symlinked ~/.local and custom XDG_STATE_HOME ancestor dirs and, like --fix, names them
reset_doctor_gnome_fixture
printf 'de=xfce\nno_packages=1\n' >"$rec_sym_home/.local_target/state/lightxdm/install-choices"
printf '%s  .xinitrc\n' "$(sha256sum <"$REPO_ROOT/dotfiles/.xinitrc-xfce" | awk '{print $1}')" >"$rec_sym_home/.local_target/state/lightxdm/installed-dotfiles"
doc_rc=0
doc_out="$(
  env -u SUDO_USER -u XDG_STATE_HOME HOME="$rec_sym_home" SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" --doctor 2>&1
)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL"* ||
  "$doc_out" != *"Dotfile record: FAIL ($rec_sym_home/.local is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run)"* ]]; then
  dot_guard_ok=0
  dot_guard_report+=" doctor-local-symlink rc=$doc_rc out=[$doc_out];"
fi
ln -s "$doctor_state" "$doctor_dir/xdg_state_sym"
doc_rc=0
doc_out="$(
  env -u SUDO_USER HOME="$doctor_home" XDG_STATE_HOME="$doctor_dir/xdg_state_sym" SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$REPO_ROOT/install.sh" --doctor 2>&1
)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$doctor_dir/xdg_state_sym" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_dir/xdg_state_sym is a symlink; lightXDM keeps its state only in real directories"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_dir/xdg_state_sym is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_dir/xdg_state_sym is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks, then re-run."* || -e "$doctor_dir/sudo.log" ]]; then
  dot_guard_ok=0
  dot_guard_report+=" doctor-xdg-symlink rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
rm -f "$doctor_dir/xdg_state_sym"

if [[ $dot_guard_ok -eq 1 ]]; then
  pass "preserve_dotfile, dotfile_unchanged, and --recover guard unreadable files and symlinked parent directories cleanly"
else
  fail "dotfile readability and recover symlink guards:$dot_guard_report"
fi

# dotfile_unchanged treats a dotfile it cannot hash as edited: an empty sum must not match a missing record.
sum_fail_home="$TMP_DIR/sha256sum_fail_home"
mkdir -p "$sum_fail_home"
printf '# user edit\n' >"$sum_fail_home/.bash_profile"
sum_fail_rc=0
# shellcheck disable=SC2016  # expand inside the child shell; set +e so a failing sha256sum cannot exit it
env -u XDG_STATE_HOME HOME="$sum_fail_home" bash -c 'source "$1/install.sh"; set +e; sha256sum() { return 1; }
  dotfile_unchanged "$HOME/.bash_profile" "$1/dotfiles/.bash_profile"' _ "$REPO_ROOT" >/dev/null 2>&1 || sum_fail_rc=$?
if [[ $sum_fail_rc -eq 1 ]]; then
  pass "dotfile_unchanged returns 1 when sha256sum fails on a dotfile with no record"
else
  fail "dotfile_unchanged with a failing sha256sum (rc=$sum_fail_rc, want 1)"
fi

# A symlinked $HOME: every writer follows one that root alone controls, and refuses any other before sudo or any
# write, naming the directory at fault. Only a safe destination warrants a usermod hint.
# LIGHTXDM_TRUSTED_ROOT makes the case directory stand in for / and its owner for root.
sym_home_dir="$TMP_DIR/symlinked_home"
mkdir -p "$sym_home_dir/home" "$sym_home_dir/data/u" "$sym_home_dir/bin"
chmod 755 "$sym_home_dir" "$sym_home_dir/home" "$sym_home_dir/data"
ln -s "$sym_home_dir/data/u" "$sym_home_dir/home/u"
sym_home_link="$sym_home_dir/home/u"
sym_home_top="$(readlink -f "$sym_home_dir")"
sym_home_real="$(readlink -f "$sym_home_dir/data/u")"
cat >"$sym_home_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${SYM_HOME_SUDO_LOG:?}"
exit 1
EOF
# Records the HOME and GNUPGHOME gpgconf asks with, and derives agent-ssh-socket from GNUPGHOME.
cat >"$sym_home_dir/bin/gpgconf" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$*" "$HOME" "${GNUPGHOME-unset}" >>"${SYM_HOME_GPGCONF_LOG:?}"
if [[ "${1:-}" == "--list-dirs" && "${2:-}" == "agent-ssh-socket" ]]; then
  printf '%s/S.gpg-agent.ssh\n' "${GNUPGHOME:-$HOME/.gnupg}"
fi
EOF
# Records the HOME and GNUPGHOME gpg-connect-agent asks with and answers only when GNUPGHOME matches SSH_AUTH_SOCK.
cat >"$sym_home_dir/bin/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$*" "$HOME" "${GNUPGHOME-unset}" >>"${SYM_HOME_GPG_AGENT_LOG:?}"
if [[ "${GNUPGHOME:-$HOME/.gnupg}/S.gpg-agent.ssh" != "${SSH_AUTH_SOCK:-}" ]]; then
  exit 1
fi
printf 'D GPG_TTY=/dev/tty1\000\nD WAYLAND_DISPLAY=wayland-1\000\nOK\n'
EOF
printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"$sym_home_dir/bin/loginctl"
printf '%s\n' '#!/usr/bin/env bash' 'exit 0' >"$sym_home_dir/bin/pinentry-gnome3"
chmod +x "$sym_home_dir/bin/sudo" "$sym_home_dir/bin/gpgconf" "$sym_home_dir/bin/gpg-connect-agent" \
  "$sym_home_dir/bin/loginctl" "$sym_home_dir/bin/pinentry-gnome3"
# install.sh as testuser through the link; SYM_HOME_HOME and SYM_HOME_SEAM (empty: none) replace HOME and the seam.
run_sym_home() {
  env -u SUDO_USER HOME="${SYM_HOME_HOME:-$sym_home_link}" USER=testuser LIGHTXDM_TRUSTED_ROOT="${SYM_HOME_SEAM-$sym_home_dir}" \
    SYM_HOME_SUDO_LOG="$sym_home_dir/sudo.log" SYM_HOME_GPGCONF_LOG="$sym_home_dir/gpgconf.log" \
    SYM_HOME_GPG_AGENT_LOG="$sym_home_dir/gpg-agent.log" \
    LOGIN_FILE="${SYM_HOME_LOGIN_FILE:-$LOGIN_FILE}" PAM_KEYRING_STATE="${SYM_HOME_PAM_KEYRING_STATE:-$PAM_KEYRING_STATE}" \
    PATH="$sym_home_dir/bin:$PATH" bash "$REPO_ROOT/install.sh" "$@" 2>&1
}
sym_home_report=""
for sym_home_bad in "data g" "home o"; do
  read -r sym_home_bad_dir sym_home_bad_who <<<"$sym_home_bad"
  chmod "$sym_home_bad_who+w" "$sym_home_dir/$sym_home_bad_dir"
  for sym_home_args in "--no-packages --de i3" "--dry-run --no-packages --de i3" "--recover --de i3" "--fix" "--update" \
    "--setup-shell zsh" "--setup-shell remove" "--setup-gpg gnome" "--dotfile-updates accept" "--init-template --de dwm"; do
    sym_home_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    sym_home_out="$(run_sym_home $sym_home_args)" || sym_home_rc=$?
    if [[ $sym_home_rc -ne 1 || -e "$sym_home_dir/sudo.log" || -n "$(ls -A "$sym_home_real")" ||
      "$sym_home_out" != *"Refusing unsafe home directory: $sym_home_link is a symlink to $sym_home_real, and $sym_home_top/$sym_home_bad_dir is writable by group or others;"* ||
      ( "$sym_home_bad_dir" == home && "$sym_home_out" != *"run as root: usermod -d $sym_home_real testuser"* ) ]] ||
      { [[ "$sym_home_bad_dir" == data ]] && ! has_home_correction_advice "$sym_home_out"; }; then
      sym_home_report+=" [$sym_home_bad_who+w $sym_home_bad_dir, $sym_home_args: rc=$sym_home_rc, out=$sym_home_out]"
    fi
  done
  chmod "$sym_home_bad_who-w" "$sym_home_dir/$sym_home_bad_dir"
done
# Every directory on the way counts: one holding a second link (chain -> w/l -> data/u), one above the directory
# above the real home (deep -> a/data/u), and one a '..' returns to, where the name it leaves was looked up
# (dotdot -> a/b/../../data/u and reldotdot -> ../a/b/../../data/u); install.sh and uninstall.sh refuse each.
mkdir -p "$sym_home_dir/w" "$sym_home_dir/a/data/u" "$sym_home_dir/a/b"
chmod 755 "$sym_home_dir/w" "$sym_home_dir/a" "$sym_home_dir/a/data" "$sym_home_dir/a/b"
ln -s "$sym_home_dir/data/u" "$sym_home_dir/w/l"
ln -s "$sym_home_dir/w/l" "$sym_home_dir/home/chain"
ln -s "$sym_home_dir/a/data/u" "$sym_home_dir/home/deep"
ln -s "$sym_home_dir/a/b/../../data/u" "$sym_home_dir/home/dotdot"
ln -s ../a/b/../../data/u "$sym_home_dir/home/reldotdot"
for sym_home_case in "chain w data/u" "deep a a/data/u" "dotdot a data/u" "reldotdot a data/u"; do
  read -r sym_home_name sym_home_bad_dir sym_home_to <<<"$sym_home_case"
  chmod g+w "$sym_home_dir/$sym_home_bad_dir"
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_HOME="$sym_home_dir/home/$sym_home_name" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  sym_home_un_rc=0
  sym_home_un_out="$(LIGHTXDM_TRUSTED_ROOT="$sym_home_dir" TARGET_HOME="$sym_home_dir/home/$sym_home_name" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || sym_home_un_rc=$?
  chmod g-w "$sym_home_dir/$sym_home_bad_dir"
  if [[ $sym_home_rc -ne 1 ||
    "$sym_home_out" != *" is a symlink to $sym_home_top/$sym_home_to, and $sym_home_top/$sym_home_bad_dir is writable by group or others;"* ]]; then
    sym_home_report+=" [$sym_home_name with g+w $sym_home_bad_dir: rc=$sym_home_rc, out=$sym_home_out]"
  fi
  if [[ $sym_home_un_rc -ne 1 ||
    "$sym_home_un_out" != *"Refusing symlinked target home directory: $sym_home_dir/home/$sym_home_name is a symlink to $sym_home_top/$sym_home_to, and $sym_home_top/$sym_home_bad_dir is writable by group or others;"* ||
    ( $EUID -ne 0 && "$sym_home_name" == chain && "$sym_home_un_out" != *"set TARGET_HOME=$sym_home_real."* ) ]] ||
    { [[ "$sym_home_name" == deep ]] && ! has_home_correction_advice "$sym_home_un_out"; }; then
    sym_home_report+=" [uninstall.sh $sym_home_name with g+w $sym_home_bad_dir: rc=$sym_home_un_rc, out=$sym_home_un_out]"
  fi
done
# A '..' that leaves a writable b inside a safe a is no risk, since only a writer of a could redirect b: that link
# stays trusted, and so does a plain relative one (rel -> ../data/u).
chmod 777 "$sym_home_dir/a/b"
ln -s ../data/u "$sym_home_dir/home/rel"
for sym_home_name in dotdot rel; do
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_HOME="$sym_home_dir/home/$sym_home_name" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"Dotfile: $sym_home_real/.bash_profile"* ]]; then
    sym_home_report+=" [trusted $sym_home_name with mode 777 a/b: rc=$sym_home_rc, out=$sym_home_out]"
  fi
done
chmod 755 "$sym_home_dir/a/b"
# A dangling or looping link leads to no directory: the plain refusal, with no usermod remedy.
ln -s "$sym_home_dir/nowhere" "$sym_home_dir/home/dangling"
ln -s "$sym_home_dir/home/loop2" "$sym_home_dir/home/loop1"
ln -s "$sym_home_dir/home/loop1" "$sym_home_dir/home/loop2"
for sym_home_name in dangling loop1; do
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_HOME="$sym_home_dir/home/$sym_home_name" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 1 || "$sym_home_out" != *"Refusing unsafe home directory: $sym_home_dir/home/$sym_home_name"* ||
    "$sym_home_out" == *"usermod"* || "$sym_home_out" == *" is a symlink to "* ]]; then
    sym_home_report+=" [$sym_home_name: rc=$sym_home_rc, out=$sym_home_out]"
  fi
done
rm -f "$sym_home_dir/home/dangling" "$sym_home_dir/home/loop1" "$sym_home_dir/home/loop2"
if [[ $EUID -ne 0 ]]; then
  # The case directory belongs to this user. The link target must belong to
  # another UID; a rootless test environment can map / to this user.
  foreign_home=/
  [[ ! -O / && ! -w / ]] || foreign_home=/usr
  foreign_uid="$(stat -c %u -- "$foreign_home")"
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_SEAM="" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 1 || "$sym_home_out" != *", and $sym_home_top/data is owned by uid $EUID, not by root;"* ]]; then
    sym_home_report+=" [no seam: rc=$sym_home_rc, out=$sym_home_out]"
  fi
  ln -s "$foreign_home" "$sym_home_dir/home/root"
  sym_home_rc=0
  sym_home_out="$(SYM_HOME_HOME="$sym_home_dir/home/root" run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
  # A writable link parent hides the ownership failure. An explicit target cannot supply its own expected UID.
  chmod g+w "$sym_home_dir/home"
  sym_home_un_rc=0
  sym_home_un_out="$(LIGHTXDM_TRUSTED_ROOT="$sym_home_dir" TARGET_HOME="$sym_home_dir/home/root" \
    bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || sym_home_un_rc=$?
  # The same parent also holds a link to testuser's real home. A stale USER must not name the account to change.
  sym_home_account_rc=0
  sym_home_account_out="$(env -u TARGET_HOME HOME="$sym_home_link" USER=otheruser STUB_ID_USER=testuser \
    LIGHTXDM_TRUSTED_ROOT="$sym_home_dir" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || sym_home_account_rc=$?
  chmod g-w "$sym_home_dir/home"
  rm -f "$sym_home_dir/home/root"
  if [[ $sym_home_rc -ne 1 || "$sym_home_out" != *" is a symlink to $foreign_home, and $foreign_home is owned by uid $foreign_uid, not uid $EUID;"* ]] ||
    ! has_home_correction_advice "$sym_home_out"; then
    sym_home_report+=" [link to $foreign_home: rc=$sym_home_rc, out=$sym_home_out]"
  fi
  if [[ $sym_home_un_rc -ne 1 || "$sym_home_un_out" != *", and $sym_home_top/home is writable by group or others;"* ]] ||
    ! has_home_correction_advice "$sym_home_un_out"; then
    sym_home_report+=" [explicit target owned by another user: rc=$sym_home_un_rc, out=$sym_home_un_out]"
  fi
  if [[ $sym_home_account_rc -ne 1 || "$sym_home_account_out" != *"with testuser logged out, run as root: usermod -d $sym_home_real testuser."* ]]; then
    sym_home_report+=" [account home with stale USER: rc=$sym_home_account_rc, out=$sym_home_account_out]"
  fi
fi
if [[ -z "$sym_home_report" ]]; then
  pass "every writer refuses an unsafe home symlink before sudo or any write and recommends only a verified destination"
else
  fail "untrusted symlinked \$HOME refusal:$sym_home_report"
fi

# The same link with nothing a non-root user could change: every mode works on the real directory.
sym_home_report=""
sym_home_rc=0
sym_home_out="$(run_sym_home --dry-run --no-packages --de i3)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"Dotfile: $sym_home_real/.bash_profile"* || -n "$(ls -A "$sym_home_real")" ]]; then
  sym_home_report+=" [--dry-run: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_out="$(run_sym_home --no-packages --de i3)" || true
if [[ ! -s "$sym_home_dir/sudo.log" || "$sym_home_out" == *"Refusing unsafe home directory"* ]]; then
  sym_home_report+=" [live install does not reach sudo: out=$sym_home_out]"
fi
rm -f "$sym_home_dir/sudo.log"
# A direct check_home_dir_safe call, before main's own follow, follows the link too.
# shellcheck disable=SC2016 # expand inside the child shell
sym_home_out="$(HOME="$sym_home_link" LIGHTXDM_TRUSTED_ROOT="$sym_home_dir" bash -c 'source "$1/install.sh" && check_home_dir_safe &&
  printf "HOME=%s\n" "$HOME"' _ "$REPO_ROOT" 2>&1)" || true
if [[ "$sym_home_out" != "HOME=$sym_home_real" ]]; then
  sym_home_report+=" [check_home_dir_safe: out=$sym_home_out]"
fi
mkdir -p "$sym_home_real/.local/state/lightxdm"
printf 'de=i3\nno_packages=1\n' >"$sym_home_real/.local/state/lightxdm/install-choices"
for sym_home_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run"; do
  sym_home_rc=0
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  sym_home_out="$(run_sym_home $sym_home_args)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"Dotfile: $sym_home_real/"* ||
    ("$sym_home_args" == --update* && "$sym_home_out" != *"Updating with the saved choices"*) ]]; then
    sym_home_report+=" [$sym_home_args: rc=$sym_home_rc, out=$sym_home_out]"
  fi
done
sym_home_rc=0
sym_home_out="$(run_sym_home --setup-shell zsh)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 ]] || ! grep -Fqx '# >>> lightXDM TTY1 auto-start >>>' "$sym_home_real/.zprofile"; then
  sym_home_report+=" [--setup-shell zsh: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_rc=0
sym_home_out="$(run_sym_home --setup-shell remove)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || -e "$sym_home_real/.zprofile" ]]; then
  sym_home_report+=" [--setup-shell remove: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_rc=0
sym_home_out="$(run_sym_home --setup-gpg gnome --dry-run)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"would create $sym_home_real/.gnupg/gpg-agent.conf"* ]]; then
  sym_home_report+=" [--setup-gpg --dry-run: rc=$sym_home_rc, out=$sym_home_out]"
fi
# Values under the link follow HOME to the real directory.
for sym_home_case in \
  "ZDOTDIR|.zdot|--setup-shell zsh --dry-run|would create $sym_home_real/.zdot/.zprofile" \
  "XDG_CONFIG_HOME|.config|--setup-shell fish --dry-run|would create $sym_home_real/.config/fish/config.fish" \
  "GNUPGHOME|.gnupg|--setup-gpg gnome --dry-run|would create $sym_home_real/.gnupg/gpg-agent.conf"; do
  IFS='|' read -r sym_home_var sym_home_sub sym_home_args sym_home_want <<<"$sym_home_case"
  sym_home_rc=0
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  sym_home_out="$(export "$sym_home_var=$sym_home_link/$sym_home_sub" && run_sym_home $sym_home_args)" || sym_home_rc=$?
  if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"$sym_home_want"* ]]; then
    sym_home_report+=" [$sym_home_var $sym_home_args: rc=$sym_home_rc, out=$sym_home_out]"
  fi
done
sym_home_out="$(export XDG_STATE_HOME="$sym_home_link/.local/state" && run_sym_home --status)" || true
sym_home_want="$(export XDG_STATE_HOME="$sym_home_real/.local/state" && SYM_HOME_HOME="$sym_home_real" run_sym_home --status)" || true
if [[ -z "$sym_home_want" || "$sym_home_out" != "$sym_home_want" ]]; then
  sym_home_report+=" [XDG_STATE_HOME --status: out=$sym_home_out, want=$sym_home_want]"
fi
mkdir -p "$sym_home_real/.local/share/wayland-sessions"
printf '%s\n' '[Desktop Entry]' 'Name=LinkWM' 'Exec=i3' 'Type=Application' >"$sym_home_real/.local/share/wayland-sessions/linkwm.desktop"
# The user session directories come from XDG_DATA_HOME only when SESSION_ROOT is empty.
sym_home_out="$(export XDG_DATA_HOME="$sym_home_link/.local/share" && SESSION_ROOT="" run_sym_home --list-sessions)" || true
if [[ "$sym_home_out" != *"[wayland] LinkWM ($sym_home_real/.local/share/wayland-sessions/linkwm.desktop) — ready; scope: user"* ]]; then
  sym_home_report+=" [XDG_DATA_HOME --list-sessions: out=$sym_home_out]"
fi
printf '# user edit\n' >"$sym_home_real/.bash_profile"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$sym_home_real/.bash_profile.lightxdm-new"
sym_home_rc=0
sym_home_out="$(run_sym_home --dotfile-updates diff)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"$sym_home_real/.bash_profile.lightxdm-new"* ]]; then
  sym_home_report+=" [--dotfile-updates diff: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_rc=0
sym_home_out="$(run_sym_home --init-template --de dwm)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || "$sym_home_out" != *"Created $sym_home_real/.config/lightxdm/.xinitrc-dwm"* ]]; then
  sym_home_report+=" [--init-template: rc=$sym_home_rc, out=$sym_home_out]"
fi
sym_home_out="$(run_sym_home --status)" || true
if [[ "$sym_home_out" != *"$sym_home_real/.bash_profile"* || "$sym_home_out" == *"symlinked directory"* ]]; then
  sym_home_report+=" [--status: out=$sym_home_out]"
fi
# gpg finds the session's agent from the HOME and GNUPGHOME strings: the reload asks with the session's.
sym_home_rc=0
sym_home_out="$(export GNUPGHOME="$sym_home_link/.gnupg" PINENTRY_GNOME_BIN="$sym_home_dir/bin/pinentry-gnome3" && run_sym_home --setup-gpg gnome)" || sym_home_rc=$?
if [[ $sym_home_rc -ne 0 || ! -f "$sym_home_real/.gnupg/gpg-agent.conf" ]] ||
  ! grep -Fqx -- "--kill gpg-agent|$sym_home_link|$sym_home_link/.gnupg" "$sym_home_dir/gpgconf.log"; then
  sym_home_report+=" [--setup-gpg reload: rc=$sym_home_rc, out=$sym_home_out, gpgconf=$(cat "$sym_home_dir/gpgconf.log" 2>/dev/null || true)]"
fi
if [[ -z "$sym_home_report" ]]; then
  pass "every mode follows a symlinked \$HOME root alone controls to the real directory, with the variables under it"
else
  fail "trusted symlinked \$HOME:$sym_home_report"
fi

# --verify-session's gpg-agent display check asks gpgconf and gpg-connect-agent with the session's HOME and GNUPGHOME.
if [[ $EUID -eq 0 ]]; then
  skip "--verify-session gpg-agent display check under a trusted home link (requires a non-root user)"
else
  sym_vs_report=""
  : >"$sym_home_dir/no-pam-login"
  sym_vs_before="$(ls -A "$sym_home_real")"
  : >"$sym_home_dir/gpgconf.log"
  : >"$sym_home_dir/gpg-agent.log"
  sym_vs_sock="$sym_home_link/.gnupg-custom/S.gpg-agent.ssh"
  sym_vs_rc=0
  sym_vs_out="$(
    unset XDG_SESSION_ID DISPLAY
    export GNUPGHOME="$sym_home_link/.gnupg-custom" SSH_AUTH_SOCK="$sym_vs_sock" WAYLAND_DISPLAY=wayland-1 \
      SYM_HOME_LOGIN_FILE="$sym_home_dir/no-pam-login" SYM_HOME_PAM_KEYRING_STATE="$sym_home_dir/no-pam-keyring" \
      PKCHECK_BIN=/nonexistent STUB_SYSTEMCTL_EXIT=1
    run_sym_home --verify-session
  )" || sym_vs_rc=$?
  sym_vs_gc="$(cat "$sym_home_dir/gpgconf.log")"
  sym_vs_ga="$(cat "$sym_home_dir/gpg-agent.log")"
  sym_vs_after="$(ls -A "$sym_home_real")"
  if [[ $sym_vs_rc -ne 0 || "$sym_vs_out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$sym_vs_out" == *"GPG agent display: skip"* || "$sym_vs_after" != "$sym_vs_before" ||
    -e "$sym_home_real/.gnupg-custom" || -e "$sym_home_dir/sudo.log" ||
    "$sym_vs_gc" != "--list-dirs agent-ssh-socket|$sym_home_link|$sym_home_link/.gnupg-custom" ||
    "$sym_vs_ga" != "--no-autostart GETINFO std_startup_env /bye|$sym_home_link|$sym_home_link/.gnupg-custom" ]]; then
    sym_vs_report+=" [GNUPGHOME custom: rc=$sym_vs_rc, out=$sym_vs_out, gpgconf=$sym_vs_gc, agent=$sym_vs_ga]"
  fi
  : >"$sym_home_dir/gpgconf.log"
  : >"$sym_home_dir/gpg-agent.log"
  sym_vs_rc=0
  sym_vs_out="$(
    unset XDG_SESSION_ID DISPLAY GNUPGHOME
    export SSH_AUTH_SOCK="$sym_home_link/.gnupg/S.gpg-agent.ssh" WAYLAND_DISPLAY=wayland-1 \
      SYM_HOME_LOGIN_FILE="$sym_home_dir/no-pam-login" SYM_HOME_PAM_KEYRING_STATE="$sym_home_dir/no-pam-keyring" \
      PKCHECK_BIN=/nonexistent STUB_SYSTEMCTL_EXIT=1
    run_sym_home --verify-session
  )" || sym_vs_rc=$?
  sym_vs_gc="$(cat "$sym_home_dir/gpgconf.log")"
  sym_vs_ga="$(cat "$sym_home_dir/gpg-agent.log")"
  sym_vs_after="$(ls -A "$sym_home_real")"
  if [[ $sym_vs_rc -ne 0 || "$sym_vs_out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$sym_vs_out" == *"GPG agent display: skip"* || "$sym_vs_after" != "$sym_vs_before" ||
    -e "$sym_home_dir/sudo.log" ||
    "$sym_vs_gc" != "--list-dirs agent-ssh-socket|$sym_home_link|unset" ||
    "$sym_vs_ga" != "--no-autostart GETINFO std_startup_env /bye|$sym_home_link|unset" ]]; then
    sym_vs_report+=" [GNUPGHOME unset: rc=$sym_vs_rc, out=$sym_vs_out, gpgconf=$sym_vs_gc, agent=$sym_vs_ga]"
  fi
  if [[ -z "$sym_vs_report" ]]; then
    pass "--verify-session queries gpg-agent display with the session's HOME and GNUPGHOME under a trusted home link"
  else
    fail "--verify-session gpg-agent display under trusted home link:$sym_vs_report"
  fi
fi

# Symlinked ancestors along $HOME and $TARGET_HOME follow the same trust policy as a final home link:
# writable link or destination parents and wrong destination UIDs are refused before writes, while a
# root-controlled intermediate link resolves to the real home for installer paths and uninstall previews.
anc_home_dir="$TMP_DIR/symlinked_home_ancestor"
mkdir -p "$anc_home_dir/links" "$anc_home_dir/data/u" "$anc_home_dir/etc/pam.d" "$anc_home_dir/etc/lightxdm" \
  "$anc_home_dir/etc/getty.d" "$anc_home_dir/etc/polkit" "$anc_home_dir/bin"
chmod 755 "$anc_home_dir" "$anc_home_dir/links" "$anc_home_dir/data" "$anc_home_dir/etc/lightxdm"
ln -s "$anc_home_dir/data" "$anc_home_dir/links/home_link"
anc_home_path="$anc_home_dir/links/home_link/u"
anc_home_top="$(readlink -f "$anc_home_dir")"
anc_home_real="$(readlink -f "$anc_home_dir/data/u")"
printf '%s\n' '#%PAM-1.0' 'auth include system-local-login' >"$anc_home_dir/etc/pam.d/login"
printf 'backup\n' >"$anc_home_dir/etc/pam.d/login.lightxdm.bak"
cp "$sym_home_dir/bin/sudo" "$sym_home_dir/bin/gpgconf" "$sym_home_dir/bin/pinentry-gnome3" "$anc_home_dir/bin/"

run_anc_install() {
  env -u SUDO_USER HOME="${ANC_HOME_HOME:-$anc_home_path}" USER=testuser LIGHTXDM_TRUSTED_ROOT="${ANC_HOME_SEAM-$anc_home_dir}" \
    SYM_HOME_SUDO_LOG="$anc_home_dir/sudo.log" SYM_HOME_GPGCONF_LOG="$anc_home_dir/gpgconf.log" \
    LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
    AUTOLOGIN_DROPIN_DIR="$anc_home_dir/etc/getty.d" \
    MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
    PATH="$anc_home_dir/bin:$PATH" bash "$REPO_ROOT/install.sh" "$@" 2>&1
}
run_anc_preflight() {
  env -i HOME="$1" USER=testuser PATH="$preflight_bin" LIGHTXDM_TRUSTED_ROOT="$anc_home_dir" \
    PREFLIGHT_SHELL=/usr/bin/zsh PREFLIGHT_PKG=xfce4-session PREFLIGHT_DM=lightdm.service \
    "${preflight_env[@]}" "$preflight_bash" "$REPO_ROOT/install.sh" "${@:2}" 2>&1
}
run_anc_uninstall() {
  env -u SUDO_USER LIGHTXDM_TRUSTED_ROOT="${ANC_HOME_SEAM-$anc_home_dir}" \
    LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
    OVERRIDE_DIR="$anc_home_dir/etc/getty.d" \
    POLKIT_RULE="$anc_home_dir/etc/polkit/49-nopasswd.rules" \
    MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
    bash "$REPO_ROOT/uninstall.sh" "$@" 2>&1
}

anc_refuse_report=""
for anc_bad in "links g" "data g"; do
  read -r anc_bad_dir anc_bad_who <<<"$anc_bad"
  chmod "$anc_bad_who+w" "$anc_home_dir/$anc_bad_dir"
  for anc_args in "--no-packages --de i3" "--dry-run --no-packages --de i3" "--setup-shell zsh --dry-run" \
    "--pam-only" "--login-mode password --dry-run"; do
    anc_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    anc_out="$(run_anc_install $anc_args)" || anc_rc=$?
    if [[ $anc_rc -ne 1 || -e "$anc_home_dir/sudo.log" || -n "$(ls -A "$anc_home_real")" ||
      "$anc_out" != *"Refusing unsafe home directory: $anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_top/$anc_bad_dir is writable by group or others;"* ||
      ( $EUID -ne 0 && "$anc_bad_dir" == links && "$anc_out" != *"run as root: usermod -d $anc_home_real testuser"* ) ]] ||
      { [[ "$anc_bad_dir" == data ]] && ! has_home_correction_advice "$anc_out"; }; then
      anc_refuse_report+=" [install $anc_bad_who+w $anc_bad_dir, $anc_args: rc=$anc_rc, out=$anc_out]"
    fi
  done
  anc_pf_rc=0
  anc_pf_out="$(run_anc_preflight "$anc_home_path" --preflight)" || anc_pf_rc=$?
  if [[ $anc_pf_rc -ne 1 ||
    "$anc_pf_out" != *"Home directory: FAIL ($anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_top/$anc_bad_dir is writable by group or others;"* ]]; then
    anc_refuse_report+=" [preflight $anc_bad_who+w $anc_bad_dir: rc=$anc_pf_rc, out=$anc_pf_out]"
  fi
  anc_un_exp_rc=0
  anc_un_exp_out="$(TARGET_HOME="$anc_home_path" run_anc_uninstall --dry-run)" || anc_un_exp_rc=$?
  if [[ $anc_un_exp_rc -ne 1 ||
    "$anc_un_exp_out" != *"Error: Refusing symlinked target home directory: $anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_top/$anc_bad_dir is writable by group or others;"* ||
    ( $EUID -ne 0 && "$anc_bad_dir" == links && "$anc_un_exp_out" != *"set TARGET_HOME=$anc_home_real."* ) ]] ||
    { [[ "$anc_bad_dir" == data ]] && ! has_home_correction_advice "$anc_un_exp_out"; }; then
    anc_refuse_report+=" [uninstall explicit $anc_bad_who+w $anc_bad_dir: rc=$anc_un_exp_rc, out=$anc_un_exp_out]"
  fi
  if [[ $EUID -ne 0 ]]; then
    anc_un_rc=0
    anc_un_out="$(unset TARGET_HOME; HOME="$anc_home_path" USER=otheruser STUB_ID_USER=testuser run_anc_uninstall --dry-run)" || anc_un_rc=$?
    if [[ $anc_un_rc -ne 1 ||
      "$anc_un_out" != *"Error: Refusing symlinked target home directory: $anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_top/$anc_bad_dir is writable by group or others;"* ||
      ( "$anc_bad_dir" == links && "$anc_un_out" != *"with testuser logged out, run as root: usermod -d $anc_home_real testuser."* ) ]] ||
      { [[ "$anc_bad_dir" == data ]] && ! has_home_correction_advice "$anc_un_out"; }; then
      anc_refuse_report+=" [uninstall HOME $anc_bad_who+w $anc_bad_dir: rc=$anc_un_rc, out=$anc_un_out]"
    fi
  fi
  chmod "$anc_bad_who-w" "$anc_home_dir/$anc_bad_dir"
done
ln -s "$anc_home_dir/nowhere" "$anc_home_dir/links/dangling"
anc_rc=0
anc_out="$(ANC_HOME_HOME="$anc_home_dir/links/dangling/u" run_anc_install --dry-run --no-packages --de i3)" || anc_rc=$?
anc_un_rc=0
anc_un_out="$(TARGET_HOME="$anc_home_dir/links/dangling/u" run_anc_uninstall --dry-run)" || anc_un_rc=$?
rm -f "$anc_home_dir/links/dangling"
if [[ $anc_rc -ne 1 || "$anc_out" != *"Refusing unsafe home directory: $anc_home_dir/links/dangling/u"* ||
  "$anc_out" == *"usermod"* || "$anc_out" == *"resolves through"* ||
  $anc_un_rc -ne 1 || "$anc_un_out" != "Error: Refusing symlinked target home directory: $anc_home_dir/links/dangling/u" ]]; then
  anc_refuse_report+=" [dangling ancestor: rc=$anc_rc/$anc_un_rc out=$anc_out un=$anc_un_out]"
fi
if [[ $EUID -ne 0 ]]; then
  anc_rc=0
  anc_out="$(ANC_HOME_SEAM="" run_anc_install --dry-run --no-packages --de i3)" || anc_rc=$?
  if [[ $anc_rc -ne 1 || "$anc_out" != *", and $anc_home_top/data is owned by uid $EUID, not by root;"* ]]; then
    anc_refuse_report+=" [no seam: rc=$anc_rc, out=$anc_out]"
  fi
  if [[ -d /usr && ! -O /usr ]]; then
    anc_foreign_uid="$(stat -c %u -- /usr)"
    ln -s / "$anc_home_dir/links/to_root"
    anc_rc=0
    anc_out="$(ANC_HOME_HOME="$anc_home_dir/links/to_root/usr" run_anc_install --dry-run --no-packages --de i3)" || anc_rc=$?
    anc_un_rc=0
    anc_un_out="$(unset TARGET_HOME; HOME="$anc_home_dir/links/to_root/usr" run_anc_uninstall --dry-run)" || anc_un_rc=$?
    rm -f "$anc_home_dir/links/to_root"
    if [[ $anc_rc -ne 1 ||
      "$anc_out" != *"$anc_home_dir/links/to_root/usr resolves through a symlink to /usr, and /usr is owned by uid $anc_foreign_uid, not uid $EUID;"* ]] ||
      ! has_home_correction_advice "$anc_out"; then
      anc_refuse_report+=" [wrong uid install: rc=$anc_rc, out=$anc_out]"
    fi
    if [[ $anc_un_rc -ne 1 ||
      "$anc_un_out" != *"$anc_home_dir/links/to_root/usr resolves through a symlink to /usr, and /usr is owned by uid $anc_foreign_uid, not uid $EUID;"* ]] ||
      ! has_home_correction_advice "$anc_un_out"; then
      anc_refuse_report+=" [wrong uid uninstall: rc=$anc_un_rc, out=$anc_un_out]"
    fi
  fi
fi
if [[ $can_unshare -eq 1 ]]; then
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$anc_home_real/.bash_profile"
  : >"$anc_home_real/.bash_profile.lightxdm.absent"
  mkdir -p "$anc_home_dir/sudo_bin"
  cat >"$anc_home_dir/sudo_bin/getent" <<EOF
#!/usr/bin/env bash
[[ "\${1:-}" == passwd && "\${2:-}" == testuser ]] || exit 2
printf 'testuser:x:4242:4242::%s:/bin/bash\n' "$anc_home_path"
EOF
  chmod +x "$anc_home_dir/sudo_bin/getent"
  anc_un_rc=0
  anc_un_out="$(
    env -u TARGET_HOME PATH="$anc_home_dir/sudo_bin:$STUB_BIN:$PATH" \
      SUDO_USER=testuser LIGHTXDM_TRUSTED_ROOT="$anc_home_dir" \
      LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
      OVERRIDE_DIR="$anc_home_dir/etc/getty.d" \
      POLKIT_RULE="$anc_home_dir/etc/polkit/49-nopasswd.rules" \
      MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )" || anc_un_rc=$?
  if [[ $anc_un_rc -ne 1 || ! -f "$anc_home_real/.bash_profile" || ! -f "$anc_home_dir/etc/pam.d/login.lightxdm.bak" ||
    "$anc_un_out" != *"$anc_home_path resolves through a symlink to $anc_home_real, and $anc_home_real is owned by uid 0, not uid 4242;"* ]] ||
    ! has_home_correction_advice "$anc_un_out"; then
    anc_refuse_report+=" [sudo wrong uid live uninstall: rc=$anc_un_rc, out=$anc_un_out]"
  fi
  chmod g+w "$anc_home_dir/links"
  anc_un_rc=0
  anc_un_out="$(
    env PATH="$STUB_BIN:$PATH" \
      TARGET_HOME="$anc_home_path" LIGHTXDM_TRUSTED_ROOT="$anc_home_dir" \
      LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
      OVERRIDE_DIR="$anc_home_dir/etc/getty.d" \
      POLKIT_RULE="$anc_home_dir/etc/polkit/49-nopasswd.rules" \
      MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )" || anc_un_rc=$?
  chmod g-w "$anc_home_dir/links"
  if [[ $anc_un_rc -ne 1 || ! -f "$anc_home_real/.bash_profile" || ! -f "$anc_home_dir/etc/pam.d/login.lightxdm.bak" ||
    "$anc_un_out" != *"$anc_home_top/links is writable by group or others;"* ]]; then
    anc_refuse_report+=" [writable ancestor live uninstall: rc=$anc_un_rc, out=$anc_un_out]"
  fi
  rm -f "$anc_home_real/.bash_profile" "$anc_home_real/.bash_profile.lightxdm.absent"
fi
if [[ -z "$anc_refuse_report" ]]; then
  pass "install.sh and uninstall.sh refuse untrusted symlinked home ancestors and wrong destination UIDs before writes"
else
  fail "untrusted symlinked home ancestor refusal:$anc_refuse_report"
fi

anc_trust_report=""
anc_rc=0
anc_out="$(run_anc_install --dry-run --no-packages --de i3)" || anc_rc=$?
if [[ $anc_rc -ne 0 || "$anc_out" != *"Dotfile: $anc_home_real/.bash_profile"* || -n "$(ls -A "$anc_home_real")" ]]; then
  anc_trust_report+=" [--dry-run: rc=$anc_rc, out=$anc_out]"
fi
if [[ $EUID -ne 0 ]]; then
  anc_rc=0
  anc_out="$(run_anc_install --init-template --de dwm)" || anc_rc=$?
  if [[ $anc_rc -ne 0 || "$anc_out" != *"Created $anc_home_real/.config/lightxdm/.xinitrc-dwm"* ||
    ! -f "$anc_home_real/.config/lightxdm/.xinitrc-dwm" ]]; then
    anc_trust_report+=" [--init-template: rc=$anc_rc, out=$anc_out]"
  fi
  anc_rc=0
  anc_out="$(run_anc_install --setup-shell zsh)" || anc_rc=$?
  if [[ $anc_rc -ne 0 ]] || ! grep -Fqx '# >>> lightXDM TTY1 auto-start >>>' "$anc_home_real/.zprofile"; then
    anc_trust_report+=" [--setup-shell zsh: rc=$anc_rc, out=$anc_out]"
  fi
  rm -f "$anc_home_real/.zprofile"
fi
anc_rc=0
anc_out="$(export ZDOTDIR="$anc_home_path/.zdot" && run_anc_install --setup-shell zsh --dry-run)" || anc_rc=$?
if [[ $anc_rc -ne 0 || "$anc_out" != *"would create $anc_home_real/.zdot/.zprofile"* ]]; then
  anc_trust_report+=" [ZDOTDIR --setup-shell --dry-run: rc=$anc_rc, out=$anc_out]"
fi
mkdir -p "$anc_home_real/.local/state/lightxdm" "$anc_home_real/.zdot"
printf 'de=i3\nno_packages=1\n' >"$anc_home_real/.local/state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.bash_profile" "$anc_home_real/.bash_profile"
: >"$anc_home_real/.bash_profile.lightxdm.absent"
printf '%s\n' '# >>> lightXDM TTY1 auto-start >>>' 'true' '# <<< lightXDM TTY1 auto-start <<<' >"$anc_home_real/.zdot/.zprofile"
anc_st_out="$(export XDG_STATE_HOME="$anc_home_path/.local/state" && run_anc_install --status)" || true
anc_st_want="$(export XDG_STATE_HOME="$anc_home_real/.local/state" && ANC_HOME_HOME="$anc_home_real" run_anc_install --status)" || true
if [[ -z "$anc_st_want" || "$anc_st_out" != "$anc_st_want" ]]; then
  anc_trust_report+=" [XDG_STATE_HOME --status: out=$anc_st_out want=$anc_st_want]"
fi
for anc_pf_args in "--preflight" "--preflight --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  anc_pf_out="$(run_anc_preflight "$anc_home_path" $anc_pf_args)" || true
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  anc_pf_want="$(run_anc_preflight "$anc_home_real" $anc_pf_args)" || true
  if [[ -z "$anc_pf_want" || "$anc_pf_out" != "$anc_pf_want" ]]; then
    anc_trust_report+=" [preflight $anc_pf_args: out=$anc_pf_out want=$anc_pf_want]"
  fi
done
for anc_un_args in "--dry-run" "--dry-run --json"; do
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  anc_un_out="$(TARGET_HOME="$anc_home_path" ZDOTDIR="$anc_home_path/.zdot" run_anc_uninstall $anc_un_args)" || true
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  anc_un_want="$(TARGET_HOME="$anc_home_real" ZDOTDIR="$anc_home_real/.zdot" run_anc_uninstall $anc_un_args)" || true
  if [[ -z "$anc_un_want" || "$anc_un_out" != "$anc_un_want" ||
    "$anc_un_out" != *"$anc_home_real/.bash_profile"* || "$anc_un_out" != *"$anc_home_real/.zdot/.zprofile"* ]]; then
    anc_trust_report+=" [uninstall $anc_un_args: out=$anc_un_out want=$anc_un_want]"
  fi
done
if [[ $EUID -ne 0 ]]; then
  anc_un_js="$(unset TARGET_HOME; HOME="$anc_home_path" ZDOTDIR="$anc_home_path/.zdot" run_anc_uninstall --dry-run --json)" || true
  anc_un_js_want="$(unset TARGET_HOME; HOME="$anc_home_real" ZDOTDIR="$anc_home_real/.zdot" run_anc_uninstall --dry-run --json)" || true
  if [[ -z "$anc_un_js_want" || "$anc_un_js" != "$anc_un_js_want" ]] ||
    ! JSON_OUT="$anc_un_js" WANT_HOME="$anc_home_real" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["target_home"] == os.environ["WANT_HOME"], d
PY
  then
    anc_trust_report+=" [uninstall HOME --dry-run --json: out=$anc_un_js want=$anc_un_js_want]"
  fi
  anc_un_live_rc=0
  anc_un_live_out="$(unset TARGET_HOME; HOME="$anc_home_path" ZDOTDIR="$anc_home_path/.zdot" run_anc_uninstall)" || anc_un_live_rc=$?
  if [[ $anc_un_live_rc -ne 0 || -e "$anc_home_real/.bash_profile" || -e "$anc_home_real/.zdot/.zprofile" ||
    ! -L "$anc_home_dir/links/home_link" ]]; then
    anc_trust_report+=" [uninstall live HOME: rc=$anc_un_live_rc, out=$anc_un_live_out]"
  fi
fi
if [[ $can_unshare -eq 1 ]]; then
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$anc_home_real/.bash_profile"
  : >"$anc_home_real/.bash_profile.lightxdm.absent"
  printf '1000\n' >"$anc_home_dir/etc/lightxdm/owner-uid"
  chmod 644 "$anc_home_dir/etc/lightxdm/owner-uid"
  anc_un_root_rc=0
  anc_un_root_out="$(
    env PATH="$STUB_BIN:$PATH" \
      TARGET_HOME="$anc_home_path" LIGHTXDM_TRUSTED_ROOT="$anc_home_dir" \
      LOGIN_FILE="$anc_home_dir/etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$anc_home_dir/etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$anc_home_dir/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$anc_home_dir/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$anc_home_dir/etc/lightxdm/disabled-display-managers" \
      OVERRIDE_DIR="$anc_home_dir/etc/getty.d" \
      POLKIT_RULE="$anc_home_dir/etc/polkit/49-nopasswd.rules" \
      MACHINE_OWNER_FILE="$anc_home_dir/etc/lightxdm/owner-uid" \
      unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1
  )" || anc_un_root_rc=$?
  if [[ $anc_un_root_rc -ne 0 || -e "$anc_home_real/.bash_profile" || ! -L "$anc_home_dir/links/home_link" ]]; then
    anc_trust_report+=" [uninstall live root TARGET_HOME: rc=$anc_un_root_rc, out=$anc_un_root_out]"
  fi
fi
# Ordinary directory homes without LIGHTXDM_TRUSTED_ROOT still work for both install and uninstall.
anc_ord_rc=0
anc_ord_out="$(ANC_HOME_HOME="$anc_home_real" ANC_HOME_SEAM="" run_anc_install --dry-run --no-packages --de i3)" || anc_ord_rc=$?
anc_ord_un_rc=0
anc_ord_un_out="$(ANC_HOME_SEAM="" TARGET_HOME="$anc_home_real" run_anc_uninstall --dry-run --json)" || anc_ord_un_rc=$?
if [[ $anc_ord_rc -ne 0 || "$anc_ord_out" != *"Dotfile: $anc_home_real/.bash_profile"* ||
  $anc_ord_un_rc -ne 0 || "$anc_ord_un_out" != *"\"target_home\": \"$anc_home_real\""* ]]; then
  anc_trust_report+=" [ordinary home: rc=$anc_ord_rc/$anc_ord_un_rc out=$anc_ord_out un=$anc_ord_un_out]"
fi
if [[ -z "$anc_trust_report" ]]; then
  pass "root-controlled symlinked home ancestors resolve to the real home across install.sh and uninstall.sh while ordinary directory homes still work"
else
  fail "trusted symlinked home ancestor:$anc_trust_report"
fi

# --doctor reports a home symlink root alone does not control as a Home directory failure for every login shell, and
# through one it does prints what it prints for the real directory; a symlinked ~/.bash_profile or ~/.config keeps its
# own text. The seam makes $doctor_dir stand in for / and its owner for root.
sym_doc_report=""
chmod 755 "$doctor_dir"
sym_doc_top="$(readlink -f "$doctor_dir")"
for sym_doc_shell in /usr/bin/bash /usr/bin/zsh /usr/bin/tcsh; do
  reset_doctor_gnome_fixture
  mv "$doctor_home" "$doctor_dir/home_real"
  ln -s "$doctor_dir/home_real" "$doctor_home"
  sym_doc_real="$(readlink -f "$doctor_dir/home_real")"
  chmod g+w "$doctor_dir"
  sym_doc_rc=0
  sym_doc_out="$(FAKE_SHELL="$sym_doc_shell" LIGHTXDM_TRUSTED_ROOT="$doctor_dir" run_doctor_cmd --doctor 2>&1)" || sym_doc_rc=$?
  chmod g-w "$doctor_dir"
  if [[ $sym_doc_rc -ne 1 || "$sym_doc_out" == *"--recover"* || "$sym_doc_out" == *"--setup-shell"* ||
    "$sym_doc_out" != *"Home directory: FAIL ($doctor_home is a symlink to $sym_doc_real, and $sym_doc_top is writable by group or others;"* ||
    "$sym_doc_out" != *"Login shell auto-start: skipped (home directory refused; see Home directory)"* ]] ||
    ! has_home_correction_advice "$sym_doc_out"; then
    sym_doc_report+=" [$sym_doc_shell untrusted: rc=$sym_doc_rc, out=$sym_doc_out]"
  fi
  for sym_doc_args in "--doctor" "--doctor --json"; do
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    sym_doc_out="$(FAKE_SHELL="$sym_doc_shell" LIGHTXDM_TRUSTED_ROOT="$doctor_dir" run_doctor_cmd $sym_doc_args 2>&1)" || true
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    sym_doc_want="$(FAKE_SHELL="$sym_doc_shell" LIGHTXDM_TRUSTED_ROOT="$doctor_dir" doctor_home="$sym_doc_real" run_doctor_cmd $sym_doc_args 2>&1)" || true
    if [[ -z "$sym_doc_want" || "$sym_doc_out" != "$sym_doc_want" ]]; then
      sym_doc_report+=" [$sym_doc_shell trusted $sym_doc_args: out=$sym_doc_out, want=$sym_doc_want]"
    fi
  done
  # Without ~/.wayland-session the Session launcher names --recover, which refuses that home as well.
  rm -f "$doctor_dir/home_real/.wayland-session"
  chmod g+w "$doctor_dir"
  sym_doc_wl_out="$(FAKE_SHELL="$sym_doc_shell" LIGHTXDM_TRUSTED_ROOT="$doctor_dir" run_doctor_cmd --doctor 2>&1)" || true
  chmod g-w "$doctor_dir"
  if [[ "$sym_doc_wl_out" != *"Session launcher: FAIL (missing $doctor_home/.wayland-session for de=gnome — restore with: $CMD_INSTALL --recover once the Home directory check passes)"* ]]; then
    sym_doc_report+=" [$sym_doc_shell untrusted without ~/.wayland-session: out=$sym_doc_wl_out]"
  fi
  rm -f "$doctor_home"
  mv "$doctor_dir/home_real" "$doctor_home"
done
# Also when nothing is installed.
mkdir -p "$doctor_dir/empty_real" "$doctor_dir/empty_state" "$doctor_dir/empty_etc"
ln -s "$doctor_dir/empty_real" "$doctor_dir/empty_link"
chmod g+w "$doctor_dir"
sym_doc_rc=0
sym_doc_out="$(LIGHTXDM_TRUSTED_ROOT="$doctor_dir" doctor_home="$doctor_dir/empty_link" doctor_state="$doctor_dir/empty_state" \
  doctor_etc="$doctor_dir/empty_etc" run_doctor_cmd --doctor 2>&1)" || sym_doc_rc=$?
chmod g-w "$doctor_dir"
rm -rf -- "$doctor_dir/empty_link" "$doctor_dir/empty_real" "$doctor_dir/empty_state" "$doctor_dir/empty_etc"
if [[ $sym_doc_rc -ne 1 ||
  "$sym_doc_out" != *"Home directory: FAIL ($doctor_dir/empty_link is a symlink to $sym_doc_top/empty_real, and $sym_doc_top is writable by group or others;"* ]]; then
  sym_doc_report+=" [empty home: rc=$sym_doc_rc, out=$sym_doc_out]"
fi
reset_doctor_gnome_fixture
mv "$doctor_home/.bash_profile" "$doctor_dir/bash_profile_target"
ln -s "$doctor_dir/bash_profile_target" "$doctor_home/.bash_profile"
sym_doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || true
[[ "$sym_doc_out" == *"Login shell auto-start: ok (/usr/bin/bash via ~/.bash_profile, behind a link that lightXDM does not change)"* &&
  "$sym_doc_out" != *"usermod"* ]] || sym_doc_report+=" [symlinked ~/.bash_profile: out=$sym_doc_out]"
reset_doctor_gnome_fixture
mv "$doctor_home/.config" "$doctor_dir/config_target"
ln -s "$doctor_dir/config_target" "$doctor_home/.config"
sym_doc_out="$(FAKE_SHELL=/usr/bin/fish run_doctor_cmd --doctor 2>&1)" || true
[[ "$sym_doc_out" == *"(refused-symlink-dir) — inspect"*"--setup-shell fish"* && "$sym_doc_out" != *"usermod"* ]] ||
  sym_doc_report+=" [symlinked ~/.config: out=$sym_doc_out]"
reset_doctor_gnome_fixture
rm -rf -- "$doctor_dir/bash_profile_target" "$doctor_dir/config_target"
if [[ -z "$sym_doc_report" ]]; then
  pass "--doctor fails the Home directory check for a home symlink root alone does not control and follows one it does"
else
  fail "--doctor symlinked home:$sym_doc_report"
fi
# --doctor fails the Home directory check for a missing, regular-file, empty or unset home, as the writers refuse it,
# skips the Login shell check for every login shell, and words each remedy that names a writer command as applying
# once that check passes. The install record stays readable through XDG_STATE_HOME; an enabled display manager adds
# a --fix remedy, and a de=xfce record next to the GNOME PAM block another.
miss_doc_report=""
for miss_doc_row in missing:bash:gnome file:bash:gnome empty:bash:gnome unset:bash:gnome missing:zsh:xfce; do
  IFS=: read -r miss_doc_kind miss_doc_shell miss_doc_de <<<"$miss_doc_row"
  reset_doctor_gnome_fixture
  [[ "$miss_doc_de" == gnome ]] || printf 'de=%s\nno_packages=1\n' "$miss_doc_de" >"$doctor_state/lightxdm/install-choices"
  miss_doc_home="$doctor_dir/missing_home" miss_doc_shown="$doctor_dir/missing_home" miss_doc_unset=""
  case "$miss_doc_kind" in
    file)
      miss_doc_home="$doctor_dir/file_home" miss_doc_shown="$doctor_dir/file_home"
      : >"$miss_doc_home"
      ;;
    empty) miss_doc_home="" miss_doc_shown="<unset>" ;;
    unset) miss_doc_shown="<unset>" miss_doc_unset=1 ;;
  esac
  miss_doc_rc=0
  miss_doc_out="$(DOCTOR_UNSET_HOME="$miss_doc_unset" FAKE_SHELL="/usr/bin/$miss_doc_shell" FAKE_SDDM_STATE=enabled \
    doctor_home="$miss_doc_home" run_doctor_cmd --doctor 2>&1)" || miss_doc_rc=$?
  rm -f "$doctor_dir/file_home"
  # With the qualified remedies taken out, no writer command may be left.
  miss_doc_rest="${miss_doc_out//--recover once the Home directory check passes/}"
  miss_doc_rest="${miss_doc_rest//--fix once the Home directory check passes/}"
  if [[ $miss_doc_rc -ne 1 || "$miss_doc_out" != *"Home directory: FAIL ($miss_doc_shown)"* ||
    "$miss_doc_out" != *"Login shell auto-start: skipped (home directory refused; see Home directory)"* ||
    "$miss_doc_out" != *"Session launcher: FAIL (missing "*" — restore with: $CMD_INSTALL --recover once the Home directory check passes)"* ||
    "$miss_doc_out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix once the Home directory check passes (or: "* ||
    "$miss_doc_rest" == *"--recover"* || "$miss_doc_rest" == *"--fix"* ]]; then
    miss_doc_report+=" [$miss_doc_row: rc=$miss_doc_rc, out=$miss_doc_out]"
  fi
done
# The remedies below name a writer command as well: one row each, on a missing home.
for miss_doc_row in state-link:gnome choices-link:gnome state-file:gnome choices-dir:gnome template:mywm pacnew:gnome \
  no-type-file:xfce no-user-gate:xfce no-block:xfce; do
  IFS=: read -r miss_doc_kind miss_doc_de <<<"$miss_doc_row"
  reset_doctor_gnome_fixture
  [[ "$miss_doc_de" == gnome ]] || printf 'de=%s\nno_packages=1\n' "$miss_doc_de" >"$doctor_state/lightxdm/install-choices"
  miss_doc_also=""
  case "$miss_doc_kind" in
    state-link)
      mv "$doctor_state/lightxdm" "$doctor_dir/state_target"
      ln -s "$doctor_dir/state_target" "$doctor_state/lightxdm"
      miss_doc_want="Install choices: FAIL ($doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run $doctor_update_cmd once the Home directory check passes)"
      ;;
    choices-link)
      mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices_target"
      ln -s "$doctor_dir/choices_target" "$doctor_state/lightxdm/install-choices"
      miss_doc_want="Install choices: FAIL ($doctor_state/lightxdm/install-choices is a symlink; re-run $CMD_INSTALL --de <id> once the Home directory check passes)"
      ;;
    state-file)
      rm -r "$doctor_state/lightxdm"
      : >"$doctor_state/lightxdm"
      miss_doc_want="Install choices: FAIL ($doctor_state/lightxdm is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id> once the Home directory check passes)"
      ;;
    choices-dir)
      rm "$doctor_state/lightxdm/install-choices"
      mkdir "$doctor_state/lightxdm/install-choices"
      miss_doc_want="Install choices: FAIL ($doctor_state/lightxdm/install-choices is not a regular file; remove it, then re-run $CMD_INSTALL --de <id> once the Home directory check passes)"
      miss_doc_also="Session launcher: FAIL (missing $doctor_dir/missing_home/.wayland-session or $doctor_dir/missing_home/.xinitrc — re-run $CMD_INSTALL --de <id> once the Home directory check passes)"
      ;;
    template)
      miss_doc_want="Session template: FAIL (missing $REPO_ROOT/dotfiles/.xinitrc-mywm for de=mywm — run: $CMD_INSTALL --init-template --de mywm (add --wayland for a Wayland compositor) once the Home directory check passes)"
      ;;
    pacnew)
      # The package's newer file: no line of lightXDM, and neither its backup nor the recorded pam-login-base.
      { cat -- "$doctor_etc/pam.d/login.lightxdm.bak" && printf '# updated pambase\n'; } >"$doctor_etc/pam.d/login"
      : >"$doctor_etc/pam.d/login.pacnew"
      miss_doc_want="PAM .pacnew: FAIL ($doctor_etc/pam.d/login appears replaced by package upgrade while $doctor_etc/pam.d/login.pacnew exists — restore with: $doctor_update_cmd once the Home directory check passes or $CMD_INSTALL --pam-only --de gnome)"
      ;;
    no-type-file)
      rm "$doctor_etc/lightxdm/gnome-session-type.conf"
      miss_doc_want="PAM GNOME session type: FAIL (missing $doctor_etc/lightxdm/gnome-session-type.conf referenced by $doctor_etc/pam.d/login — fix with: $CMD_INSTALL --fix once the Home directory check passes)"
      ;;
    no-user-gate)
      sed -i '/quiet user != testuser$/d' "$doctor_etc/pam.d/login"
      miss_doc_want="PAM GNOME session type: FAIL (incomplete GNOME session-type block in $doctor_etc/pam.d/login — remove lightXDM's GNOME lines by hand or restore $doctor_etc/pam.d/login.lightxdm.bak, then fix with: $CMD_INSTALL --fix once the Home directory check passes)"
      ;;
    no-block)
      sed -i '/^# lightXDM: GNOME on TTY1/,/pam_env\.so/d' "$doctor_etc/pam.d/login"
      miss_doc_want="PAM GNOME session type: WARN (session-type file present without PAM block ($doctor_etc/lightxdm/gnome-session-type.conf) — fix with: $CMD_INSTALL --fix once the Home directory check passes)"
      ;;
  esac
  miss_doc_out="$(doctor_home="$doctor_dir/missing_home" run_doctor_cmd --doctor 2>&1)" || true
  if [[ "$miss_doc_out" != *"$miss_doc_want"* || "$miss_doc_out" != *"$miss_doc_also"* ]]; then
    miss_doc_report+=" [$miss_doc_row: out=$miss_doc_out]"
  fi
done
rm -rf "$doctor_dir/state_target" "$doctor_dir/choices_target"
# A safe home keeps the Login shell check and the plain remedies under bash -x too, and a missing one a Home directory
# row with the check's message alone: install.sh traces to its own descriptor, so captured output holds no trace lines,
# while the trace, main's call included, still goes to standard error.
reset_doctor_gnome_fixture
miss_doc_out="$(DOCTOR_XTRACE=1 FAKE_SDDM_STATE=enabled run_doctor_cmd --doctor 2>/dev/null)" || true
if [[ "$miss_doc_out" == *"home directory refused"* || "$miss_doc_out" == *" once the Home directory check passes"* ||
  "$miss_doc_out" != *"Display managers: FAIL (sddm enabled — disable with: $CMD_INSTALL --fix (or: "* ]]; then
  miss_doc_report+=" [safe home under bash -x: out=$miss_doc_out]"
fi
miss_doc_out="$(PS4='+ ' DOCTOR_XTRACE=1 doctor_home="$doctor_dir/missing_home" run_doctor_cmd --doctor 2>"$doctor_dir/trace.err")" ||
  true
if [[ $'\n'"$miss_doc_out"$'\n' != *$'\n'"Home directory: FAIL ($doctor_dir/missing_home)"$'\n'* ]] ||
  ! grep -qxF -e '+ main --doctor' "$doctor_dir/trace.err"; then
  miss_doc_report+=" [missing home under bash -x: trace lines=$(grep -c -e '^+' "$doctor_dir/trace.err" || true) out=$miss_doc_out]"
fi
rm -f "$doctor_dir/trace.err"
if [[ -z "$miss_doc_report" ]]; then
  pass "--doctor fails the Home directory check for an unset, empty, missing or non-directory home and words writer remedies for after it passes"
else
  fail "--doctor refused home:$miss_doc_report"
fi

# --recover refuses a ~/.bash_profile or GPG helper that is not a regular file, so --doctor says to move it
# aside first; the symlinked ~/.bash_profile above keeps its restore advice.
reset_doctor_gnome_fixture
rm -f "$doctor_home/.bash_profile" "$doctor_home/.gpg-agent-gnome"
mkdir "$doctor_home/.bash_profile" "$doctor_home/.gpg-agent-gnome"
nonreg_doc_rc=0
nonreg_doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || nonreg_doc_rc=$?
reset_doctor_gnome_fixture
if [[ $nonreg_doc_rc -eq 1 &&
  "$nonreg_doc_out" == *"Login shell auto-start: FAIL (/usr/bin/bash — not a regular file ($doctor_home/.bash_profile) (not-regular) — move ~/.bash_profile aside, then run: $CMD_INSTALL --recover)"* &&
  "$nonreg_doc_out" == *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is not a regular file — move $doctor_home/.gpg-agent-gnome aside, then run: $CMD_INSTALL --recover)"* &&
  "$nonreg_doc_out" != *"restore with:"* ]]; then
  pass "--doctor tells to move a non-regular ~/.bash_profile or GPG helper aside before the --recover that refuses it"
else
  fail "--doctor non-regular ~/.bash_profile or GPG helper advice (rc=$nonreg_doc_rc, out=$nonreg_doc_out)"
fi

# --recover refuses an unreadable ~/.bash_profile too, so --doctor says to fix its permissions instead; once it
# is readable, the doctor checks it again.
if [[ $EUID -ne 0 ]]; then
  reset_doctor_gnome_fixture
  chmod 000 "$doctor_home/.bash_profile"
  unr_doc_rc=0
  unr_doc_out="$(FAKE_SHELL=/usr/bin/bash run_doctor_cmd --doctor 2>&1)" || unr_doc_rc=$?
  chmod 644 "$doctor_home/.bash_profile"
  reset_doctor_gnome_fixture
  printf -v unr_doc_fix 'chmod u+r -- %q' "$doctor_home/.bash_profile"
  if [[ $unr_doc_rc -eq 1 &&
    "$unr_doc_out" == *"Login shell auto-start: FAIL (/usr/bin/bash — unreadable ($doctor_home/.bash_profile) (unreadable) — fix with: $unr_doc_fix)"* ]]; then
    pass "--doctor tells to fix the permissions of an unreadable ~/.bash_profile instead of the --recover that refuses it"
  else
    fail "--doctor unreadable ~/.bash_profile advice (rc=$unr_doc_rc, out=$unr_doc_out)"
  fi
fi

# ---------------------------------------------------------------------------
# install.sh --doctor says what to fix by hand when a re-run cannot save install-choices
# ---------------------------------------------------------------------------
doc_cpath_ok=1
doc_cpath_report=""
home_state="$doctor_home/.local/state"

# 1) ~/.local/state/lightxdm symlinked elsewhere: save_install_choices refuses it, so name it and ask for a real dir,
# then --update (the choices kept behind the link come back with that directory)
reset_doctor_gnome_fixture
mkdir -p "$home_state" "$doctor_dir/state_elsewhere"
cp "$doctor_state/lightxdm/install-choices" "$doctor_dir/state_elsewhere/install-choices"
ln -s "$doctor_dir/state_elsewhere" "$home_state/lightxdm"
doc_rc=0
doc_out="$(doctor_state="$home_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($home_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run $doctor_update_cmd)"* ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-state-dir rc=$doc_rc out=[$doc_out];"
fi
rm -rf "$doctor_dir/state_elsewhere"

# 2) ~/.local/state is a regular file: name it, not the missing lightxdm dir below it, in the Dotfile record row and
# in --fix (before any sudo) too
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.local"
: >"$home_state"
doc_rc=0
doc_out="$(doctor_state="$home_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$home_state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($home_state is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id>)"* ||
  "$doc_out" != *"Dotfile record: FAIL ($home_state is not a directory; make it a real directory, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $home_state is not a directory; make it a real directory, then re-run."* || -e "$doctor_dir/sudo.log" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" file-state-root rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi

# 2b) ~/.local is a regular file: the same, one level up
reset_doctor_gnome_fixture
: >"$doctor_home/.local"
doc_rc=0
doc_out="$(doctor_state="$home_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$home_state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_home/.local is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id>)"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_home/.local is not a directory; make it a real directory, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_home/.local is not a directory; make it a real directory, then re-run."* || -e "$doctor_dir/sudo.log" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" file-local rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi

# 3) A symlinked install-choices file under real directories: the re-run's mv -T replaces it
reset_doctor_gnome_fixture
mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices-target"
ln -s "$doctor_dir/choices-target" "$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm/install-choices is a symlink; re-run $CMD_INSTALL --de <id>)"* ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-choices-file rc=$doc_rc out=[$doc_out];"
fi
rm -f "$doctor_dir/choices-target"

# 4) install-choices is a directory: mv -T cannot replace it, so it must go first
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices"
mkdir "$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm/install-choices is not a regular file; remove it, then re-run $CMD_INSTALL --de <id>)"* ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" dir-choices-file rc=$doc_rc out=[$doc_out];"
fi

# 5)-7) XDG_STATE_HOME outside HOME: name the lightxdm dir or XDG_STATE_HOME itself, with its remedy (the Dotfile
# record row and --fix too when the lightxdm dir is the symlink)
reset_doctor_gnome_fixture
rm -rf "$doctor_state/lightxdm"
: >"$doctor_state/lightxdm"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm is not a directory; make it a real directory, then re-run $CMD_INSTALL --de <id>)"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_state/lightxdm is not a directory; make it a real directory, then re-run)"* ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" file-xdg-lightxdm-dir rc=$doc_rc out=[$doc_out];"
fi

reset_doctor_gnome_fixture
mv "$doctor_state/lightxdm" "$doctor_dir/lightxdm_elsewhere"
ln -s "$doctor_dir/lightxdm_elsewhere" "$doctor_state/lightxdm"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_state/lightxdm is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run."* ||
  -e "$doctor_dir/sudo.log" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-xdg-lightxdm-dir rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
rm -rf "$doctor_dir/lightxdm_elsewhere"

# The installed-dotfiles record itself is the symlink: lightXDM never reads through it and replaces it, so removing
# the link is the remedy, and --fix stops with it before sudo.
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/installed-dotfiles"
ln -s "$doctor_dir/record_link_target" "$doctor_state/lightxdm/installed-dotfiles"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
printf -v doc_rec_rm 'rm -- %q' "$doctor_state/lightxdm/installed-dotfiles"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Dotfile record: FAIL ($doctor_state/lightxdm/installed-dotfiles is a symlink; lightXDM ignores symlinks — remove it ($doc_rec_rm), then re-run $CMD_INSTALL --fix)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_state/lightxdm/installed-dotfiles is a symlink; lightXDM ignores symlinks — remove it ($doc_rec_rm), then re-run $CMD_INSTALL --fix."* ||
  -e "$doctor_dir/sudo.log" || -e "$doctor_dir/record_link_target" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-dotfile-record rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
rm -f "$doctor_state/lightxdm/installed-dotfiles"

reset_doctor_gnome_fixture
: >"$doctor_dir/state_file"
doc_rc=0
doc_out="$(doctor_state="$doctor_dir/state_file" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$doctor_dir/state_file" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($doctor_dir/state_file is not a directory; make it a real directory"* ||
  "$doc_out" != *"Dotfile record: FAIL ($doctor_dir/state_file is not a directory; make it a real directory, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $doctor_dir/state_file is not a directory; make it a real directory, then re-run."* || -e "$doctor_dir/sudo.log" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" file-xdg-state-home rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
rm -f "$doctor_dir/state_file"

# 8) XDG_STATE_HOME outside HOME three levels below a symlinked directory: state_path_is_safe walks it from /, where
# the link can be a system path the user cannot make a real directory, so --doctor, --fix and the install ask to
# point XDG_STATE_HOME elsewhere and write nothing behind the link. run_doctor_cmd's own install-choices write
# fails there, as a/b/c is missing behind the link.
reset_doctor_gnome_fixture
rm -rf "$doctor_dir/state_anc_target" "$doctor_dir/state_anc"
mkdir -p "$doctor_dir/state_anc_target"
ln -s "$doctor_dir/state_anc_target" "$doctor_dir/state_anc"
anc_state="$doctor_dir/state_anc/a/b/c"
anc_msg="$doctor_dir/state_anc is a symlink; lightXDM keeps its state only in real directories — point XDG_STATE_HOME at a directory reached without symlinks"
doc_rc=0
doc_out="$(doctor_state="$anc_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$anc_state" run_doctor_cmd --fix --de gnome 2>&1)" || fx_rc=$?
in_rc=0
in_out="$(doctor_state="$anc_state" run_doctor_cmd --non-interactive --no-packages --de gnome 2>&1)" || in_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($anc_msg, then re-run $doctor_update_cmd)"* ||
  "$doc_out" != *"Dotfile record: FAIL ($anc_msg, then re-run)"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $anc_msg, then re-run."* ||
  $in_rc -ne 1 || "$in_out" != *"=> $anc_msg, then re-run."* ||
  -n "$(find "$doctor_dir/state_anc_target" -mindepth 1 -print -quit)" || -e "$doctor_dir/sudo.log" ||
  -e "$doctor_home/.lightxdm-state-home" || -L "$doctor_home/.lightxdm-state-home" ]]; then
  doc_cpath_ok=0
  doc_cpath_report+=" symlinked-xdg-state-ancestor rc=$doc_rc/$fx_rc/$in_rc out=[$doc_out] fix=[$fx_out] install=[$in_out];"
fi
rm -rf "$doctor_dir/state_anc_target" "$doctor_dir/state_anc"

# 9) The same walk through the commands users run, three levels below a symlinked ancestor whose target holds a valid
# state (what a reader would take if the walk stopped at the nearest parent) and below a regular file: --status names
# the ancestor in its Install choices row, and --doctor, --fix and a live install fail naming it. Nothing is written
# behind the link or into the file, and no ~/.lightxdm-state-home is left. The remedy wording is not pinned here.
for anc_kind in sym_anc file_anc; do
  reset_doctor_gnome_fixture
  anc_path="$doctor_dir/$anc_kind"
  rm -rf "$doctor_dir/sym_anc_target" "$anc_path"
  if [[ "$anc_kind" == sym_anc ]]; then
    mkdir -p "$doctor_dir/sym_anc_target/a/b/c/lightxdm"
    cp -- "$doctor_state/lightxdm/install-choices" "$doctor_dir/sym_anc_target/a/b/c/lightxdm/install-choices"
    ln -s "$doctor_dir/sym_anc_target" "$anc_path"
    anc_issue="$anc_path is a symlink"
    anc_status="symlink ignored: $anc_issue"
    anc_before="$(find "$doctor_dir/sym_anc_target" -printf '%P %y %s %T@\n' | LC_ALL=C sort)"
  else
    printf 'not a directory\n' >"$anc_path"
    anc_issue="$anc_path is not a directory"
    anc_status="unsafe state path: $anc_issue"
    anc_before="$(cat -- "$anc_path")"
  fi
  anc_state="$anc_path/a/b/c"
  st_rc=0
  st_out="$(doctor_state="$anc_state" run_doctor_cmd --status 2>&1)" || st_rc=$?
  doc_rc=0
  doc_out="$(doctor_state="$anc_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  fx_rc=0
  fx_out="$(doctor_state="$anc_state" run_doctor_cmd --fix --de gnome 2>&1)" || fx_rc=$?
  in_rc=0
  in_out="$(doctor_state="$anc_state" run_doctor_cmd --non-interactive --no-packages --de gnome 2>&1)" || in_rc=$?
  if [[ "$anc_kind" == sym_anc ]]; then
    anc_after="$(find "$doctor_dir/sym_anc_target" -printf '%P %y %s %T@\n' | LC_ALL=C sort)"
  else
    anc_after="$( [[ -f "$anc_path" && ! -L "$anc_path" ]] && cat -- "$anc_path")" || anc_after="<not a regular file>"
  fi
  if [[ $st_rc -ne 0 || $'\n'"$st_out" != *$'\n'"Install choices: $anc_status ($anc_state/lightxdm/install-choices)"$'\n'* ||
    $doc_rc -ne 1 || "$doc_out" != *"Install choices: FAIL ($anc_issue"* || "$doc_out" != *"Doctor: FAIL"* ||
    $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $anc_issue"* ||
    $in_rc -ne 1 || "$in_out" != *"=> $anc_issue"* ||
    "$anc_after" != "$anc_before" || -e "$doctor_dir/sudo.log" ||
    -e "$doctor_home/.lightxdm-state-home" || -L "$doctor_home/.lightxdm-state-home" ]]; then
    doc_cpath_ok=0
    doc_cpath_report+=" $anc_kind-xdg-state-ancestor rc=$st_rc/$doc_rc/$fx_rc/$in_rc status=[$st_out] out=[$doc_out] fix=[$fx_out] install=[$in_out] before=[$anc_before] after=[$anc_after];"
  fi
  rm -rf "$doctor_dir/sym_anc_target" "$anc_path"
done

if [[ $doc_cpath_ok -eq 1 ]]; then
  pass "install.sh --doctor names a symlinked or non-directory state path (as its Dotfile record row and --fix do) and a directory install-choices instead of only suggesting a re-run"
else
  fail "install.sh --doctor install-choices and dotfile record path hints:$doc_cpath_report"
fi

# ---------------------------------------------------------------------------
# --update, --recover and --fix without --de name the state path that keeps install-choices from being read (as
# --status does once), and then a state directory lightXDM cannot write it in, with its remedy, instead of asking
# for an install (which replaces edited dotfiles, and could not save the choices there either) or for the removal of
# a non-regular install-choices there; --status names that directory and --doctor fails on it, for a missing, symlinked
# or desktop-less install-choices alike, and --doctor and --fix fail on a state directory lightXDM cannot search.
# Where that directory is XDG_STATE_HOME or one above it the user cannot fix (/, /root), the remedy points
# XDG_STATE_HOME elsewhere instead of a chmod of a system directory.
# ---------------------------------------------------------------------------
state_fault_ok=1
state_fault_report=""
# With install-choices under state root $2, each command stops before sudo with message $3 (and without text $5,
# when given), and the --status row reads "$4 (<install-choices>)".
check_state_fault() {
  local label="$1" root="$2" want="$3" status_want="$4" unwanted="${5:-}" args out rc
  for args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run"; do
    rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    out="$(doctor_state="$root" run_doctor_cmd $args 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"=> $want"* || "$out" == *"No saved install choices"* || -e "$doctor_dir/sudo.log" ||
      (-n "$unwanted" && "$out" == *"$unwanted"*) ]]; then
      state_fault_ok=0
      state_fault_report+=" $label [$args] rc=$rc out=[$out];"
    fi
  done
  rc=0
  out="$(doctor_state="$root" run_doctor_cmd --status 2>&1)" || rc=$?
  if [[ $rc -ne 0 || $'\n'"$out" != *$'\n'"Install choices: $status_want ($root/lightxdm/install-choices)"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" $label [--status] rc=$rc out=[$out];"
  fi
}
# True when --status --json output $1 gives install_choices.state $2.
state_choices_json_is() {
  JSON_OUT="$1" WANT="$2" PYTHONDONTWRITEBYTECODE=1 python3 -B -c \
    'import json, os, sys; sys.exit(json.loads(os.environ["JSON_OUT"])["install_choices"]["state"] != os.environ["WANT"])' 2>/dev/null
}

reset_doctor_gnome_fixture
mkdir -p "$doctor_dir/local_elsewhere/state/lightxdm"
cp "$doctor_state/lightxdm/install-choices" "$doctor_dir/local_elsewhere/state/lightxdm/"
ln -s "$doctor_dir/local_elsewhere" "$doctor_home/.local"
state_fault_msg="$doctor_home/.local is a symlink; lightXDM keeps its state only in real directories — make it a real directory, then re-run."
check_state_fault symlinked-local "$home_state" "$state_fault_msg" "symlink ignored: $doctor_home/.local is a symlink"
# --fix --de, which reads the dotfile record there, refuses it with the same remedy.
fx_rc=0
fx_out="$(doctor_state="$home_state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $state_fault_msg"* || -e "$doctor_dir/sudo.log" ]]; then
  state_fault_ok=0
  state_fault_report+=" symlinked-local [--fix --de gnome] rc=$fx_rc out=[$fx_out];"
fi
rm -rf "$doctor_dir/local_elsewhere"

reset_doctor_gnome_fixture
: >"$doctor_home/.local"
check_state_fault file-local "$home_state" "$doctor_home/.local is not a directory; make it a real directory, then re-run." \
  "unsafe state path: $doctor_home/.local is not a directory"

reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices"
mkdir "$doctor_state/lightxdm/install-choices"
check_state_fault dir-choices "$doctor_state" \
  "$doctor_state/lightxdm/install-choices is not a regular file; remove it, then re-run." "unreadable"

# A regular file above XDG_STATE_HOME is named as not a directory, in --doctor's Dotfile record and Install choices
# rows and --fix --de too, with no chmod: that would only make the file executable and hide the fault.
reset_doctor_gnome_fixture
: >"$doctor_dir/state_parent_file"
state_fault_msg="$doctor_dir/state_parent_file is not a directory; make it a real directory, then re-run."
check_state_fault file-above-state "$doctor_dir/state_parent_file/state" "$state_fault_msg" \
  "unsafe state path: $doctor_dir/state_parent_file is not a directory"
doc_rc=0
doc_out="$(doctor_state="$doctor_dir/state_parent_file/state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(doctor_state="$doctor_dir/state_parent_file/state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
# Under bash -x the message keeps a line of its own: the walk-up's trace lines stay out of the text --fix captures.
fx_x_rc=0
fx_x_out="$(DOCTOR_XTRACE=1 doctor_state="$doctor_dir/state_parent_file/state" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" ||
  fx_x_rc=$?
rm -f "$doctor_dir/state_parent_file"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Dotfile record: FAIL ($doctor_dir/state_parent_file is not a directory; make it a real directory, then re-run)"* ||
  "$doc_out" != *"Install choices: FAIL ($doctor_dir/state_parent_file is not a directory; make it a real directory, then re-run"* ||
  $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $state_fault_msg"* || "$doc_out$fx_out" == *chmod* || -e "$doctor_dir/sudo.log" ]]; then
  state_fault_ok=0
  state_fault_report+=" file-above-state [--doctor, --fix --de gnome] rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
fi
if [[ $fx_x_rc -ne 1 || $'\n'"$fx_x_out"$'\n' != *$'\n'"=> ERROR: $state_fault_msg"$'\n'* ]]; then
  state_fault_ok=0
  state_fault_report+=" file-above-state [traced --fix --de gnome] rc=$fx_x_rc messages=[$(grep -e '^=> ' <<<"$fx_x_out" || true)];"
fi

# A quoted tilde makes XDG_STATE_HOME relative. Even a valid record there must be ignored.
reset_doctor_gnome_fixture
# shellcheck disable=SC2088 # the literal tilde is the case under test
state_fault_rel='~/.local/state'
mkdir -p "$doctor_dir/$state_fault_rel/lightxdm"
cp -- "$doctor_state/lightxdm/install-choices" "$doctor_dir/$state_fault_rel/lightxdm/install-choices"
for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run"; do
  up_rc=0
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  up_out="$(cd "$doctor_dir" && doctor_state="$state_fault_rel" run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
  if [[ $up_rc -ne 1 ||
    "$up_out" != *"=> No saved install choices in $home_state/lightxdm/install-choices; run $CMD_INSTALL with your options first."* ]]; then
    state_fault_ok=0
    state_fault_report+=" relative-state [$state_fault_args] rc=$up_rc out=[$up_out];"
  fi
done
st_out="$(cd "$doctor_dir" && doctor_state="$state_fault_rel" run_doctor_cmd --status 2>&1)" || true
doc_rc=0
doc_out="$(cd "$doctor_dir" && doctor_state="$state_fault_rel" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
fx_rc=0
fx_out="$(cd "$doctor_dir" && doctor_state="$state_fault_rel" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
if [[ $'\n'"$st_out" != *$'\n'"Install choices: not recorded ($home_state/lightxdm/install-choices)"$'\n'* ||
  "$doc_out" == *"Dotfile record: FAIL"* || $fx_rc -ne 0 || -e "$doctor_dir/sudo.log" ]]; then
  state_fault_ok=0
  state_fault_report+=" relative-state [--status, --doctor, --fix --de gnome] rc=$doc_rc/$fx_rc status=[$st_out] out=[$doc_out] fix=[$fx_out];"
fi

if [[ $EUID -ne 0 ]]; then
  # A custom XDG_STATE_HOME at 0600 and ~/.local/state at 0644 hide valid records: the walk-up names the
  # directory, in --doctor's Dotfile record row (in the doctor's own form, with no Install choices row) and --fix
  # --de too. The modes go back before each reset (rm -rf).
  for state_fault_case in "$doctor_state 600" "$home_state 644"; do
    read -r state_fault_dir state_fault_mode <<<"$state_fault_case"
    reset_doctor_gnome_fixture
    if [[ "$state_fault_dir" == "$home_state" ]]; then
      mkdir -p "$home_state/lightxdm"
      cp "$doctor_state/lightxdm/install-choices" "$home_state/lightxdm/"
    fi
    chmod "$state_fault_mode" "$state_fault_dir"
    printf -v state_fault_msg 'Cannot search or write %s for %s/lightxdm/install-choices; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
      "$state_fault_dir" "$state_fault_dir" "$state_fault_dir" "$state_fault_dir"
    check_state_fault "unsearchable-$state_fault_mode" "$state_fault_dir" "$state_fault_msg" \
      "unsafe state path: $state_fault_dir cannot be searched"
    # Nobody can tell whether choices are saved there: --json says so, instead of "not-recorded".
    st_js="$(doctor_state="$state_fault_dir" run_doctor_cmd --status --json 2>/dev/null || true)"
    if ! state_choices_json_is "$st_js" unreadable; then
      state_fault_ok=0
      state_fault_report+=" unsearchable-$state_fault_mode [--status --json] out=[$st_js];"
    fi
    state_fault_msg="${state_fault_msg/install-choices/installed-dotfiles}"
    printf -v state_fault_doc 'Dotfile record: FAIL (%s is unsearchable — fix with: chmod u+rwx -- %q)' "$state_fault_dir" "$state_fault_dir"
    doc_rc=0
    doc_out="$(doctor_state="$state_fault_dir" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    fx_rc=0
    fx_out="$(doctor_state="$state_fault_dir" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
    # Under bash -x too, with the message on a line of its own.
    fx_x_rc=0
    fx_x_out="$(DOCTOR_XTRACE=1 doctor_state="$state_fault_dir" run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_x_rc=$?
    chmod 755 "$state_fault_dir"
    if [[ $doc_rc -ne 1 || $'\n'"$doc_out"$'\n' != *$'\n'"$state_fault_doc"$'\n'* || "$doc_out" == *"Install choices:"* ||
      $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: $state_fault_msg"* || -e "$doctor_dir/sudo.log" ]]; then
      state_fault_ok=0
      state_fault_report+=" unsearchable-$state_fault_mode [--doctor, --fix --de gnome] rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
    fi
    if [[ $fx_x_rc -ne 1 || $'\n'"$fx_x_out"$'\n' != *$'\n'"=> ERROR: $state_fault_msg"$'\n'* ]]; then
      state_fault_ok=0
      state_fault_report+=" unsearchable-$state_fault_mode [traced --fix --de gnome] rc=$fx_x_rc messages=[$(grep -e '^=> ' <<<"$fx_x_out" || true)];"
    fi
  done

  reset_doctor_gnome_fixture
  chmod 000 "$doctor_state/lightxdm/install-choices"
  printf -v state_fault_msg 'Cannot read %s; fix permissions on %s (chmod u+r -- %q) and re-run.' \
    "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices"
  check_state_fault unreadable-choices "$doctor_state" "$state_fault_msg" "unreadable"
  # In a state directory lightXDM cannot write too: the unreadable check runs before the write-mode walk-up, so the
  # remedy stays chmod u+r, which is all the commands need to read the saved choices.
  chmod 555 "$doctor_state/lightxdm"
  check_state_fault unreadable-in-readonly "$doctor_state" "$state_fault_msg" "unreadable" "Cannot search or write"
  chmod 755 "$doctor_state/lightxdm"
  # --doctor's Install choices row gives the same paste-ready chmod as the writers.
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 644 "$doctor_state/lightxdm/install-choices"
  printf -v state_fault_doc 'Install choices: FAIL (%s is unreadable; fix permissions on %s (chmod u+r -- %q))' \
    "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices"
  if [[ $doc_rc -ne 1 || $'\n'"$doc_out"$'\n' != *$'\n'"$state_fault_doc"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" unreadable-choices [--doctor] rc=$doc_rc out=[$doc_out];"
  fi

  # An unreadable installed-dotfiles gets the same chmod in --doctor's Dotfile record row and from --fix --de,
  # which stops on it before sudo.
  reset_doctor_gnome_fixture
  printf '%s  .bash_profile\n' "$(sha256sum <"$doctor_home/.bash_profile" | awk '{print $1}')" \
    >"$doctor_state/lightxdm/installed-dotfiles"
  chmod 000 "$doctor_state/lightxdm/installed-dotfiles"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  fx_rc=0
  fx_out="$(run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
  chmod 644 "$doctor_state/lightxdm/installed-dotfiles"
  printf -v state_fault_doc 'Dotfile record: FAIL (%s is unreadable; fix permissions on %s (chmod u+r -- %q))' \
    "$doctor_state/lightxdm/installed-dotfiles" "$doctor_state/lightxdm/installed-dotfiles" "$doctor_state/lightxdm/installed-dotfiles"
  printf -v state_fault_msg 'ERROR: %s is unreadable; fix permissions on %s (chmod u+r -- %q) before running --fix.' \
    "$doctor_state/lightxdm/installed-dotfiles" "$doctor_state/lightxdm/installed-dotfiles" "$doctor_state/lightxdm/installed-dotfiles"
  if [[ $doc_rc -ne 1 || $'\n'"$doc_out"$'\n' != *$'\n'"$state_fault_doc"$'\n'* ||
    $fx_rc -ne 1 || "$fx_out" != *"=> $state_fault_msg"* || -e "$doctor_dir/sudo.log" ]]; then
    state_fault_ok=0
    state_fault_report+=" unreadable-record [--doctor, --fix --de gnome] rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
  fi

  # A symlinked install-choices, even to an unreadable file, gets no chmod (it would follow the link): it is left
  # to the ask for an install, which replaces it.
  reset_doctor_gnome_fixture
  mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices-target"
  chmod 000 "$doctor_dir/choices-target"
  ln -s "$doctor_dir/choices-target" "$doctor_state/lightxdm/install-choices"
  up_rc=0
  up_out="$(run_doctor_cmd --update --dry-run 2>&1)" || up_rc=$?
  st_out="$(run_doctor_cmd --status 2>&1)" || true
  chmod 644 "$doctor_dir/choices-target"
  rm -f "$doctor_dir/choices-target"
  if [[ $up_rc -ne 1 || "$up_out" == *chmod* ||
    "$up_out" != *"=> No saved install choices in $doctor_state/lightxdm/install-choices; run $CMD_INSTALL with your options first."* ||
    $'\n'"$st_out" != *$'\n'"Install choices: symlink ignored ($doctor_state/lightxdm/install-choices)"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" symlinked-choices rc=$up_rc out=[$up_out] status=[$st_out];"
  fi

  # A state directory lightXDM cannot write is named before any ask for an install, which could not save the
  # choices there either; --pam-only and --login-mode read them too. --status names it, and --doctor fails on it
  # with the remedy and the install that saves the choices. The mode goes back before the next reset.
  reset_doctor_gnome_fixture
  rm -f "$doctor_state/lightxdm/install-choices"
  chmod 555 "$doctor_state/lightxdm"
  printf -v state_fault_msg 'Cannot search or write %s for %s/install-choices; fix permissions on %s (chmod u+rwx -- %q) and re-run.' \
    "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm"
  printf -v state_fault_doc 'Install choices: FAIL (%s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>)' \
    "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$CMD_INSTALL"
  for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run" "--pam-only --dry-run" \
    "--login-mode password --dry-run"; do
    up_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    up_out="$(run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
    if [[ $up_rc -ne 1 || "$up_out" != *"=> $state_fault_msg"* || "$up_out" == *"No saved install choices"* ||
      -e "$doctor_dir/sudo.log" ]]; then
      state_fault_ok=0
      state_fault_report+=" unwritable-state [$state_fault_args] rc=$up_rc out=[$up_out];"
    fi
  done
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  st_rc=0
  st_out="$(run_doctor_cmd --status 2>&1)" || st_rc=$?
  st_js="$(run_doctor_cmd --status --json 2>/dev/null)" || st_rc=$?
  chmod 755 "$doctor_state/lightxdm"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"$state_fault_doc"* || "$doc_out" != *"Doctor: FAIL"* || $st_rc -ne 0 ||
    $'\n'"$st_out" != *$'\n'"Install choices: not recorded; $doctor_state/lightxdm cannot be written ($doctor_state/lightxdm/install-choices)"$'\n'* ]] ||
    ! state_choices_json_is "$st_js" not-recorded; then
    state_fault_ok=0
    state_fault_report+=" unwritable-state [--doctor, --status] rc=$doc_rc/$st_rc out=[$doc_out] status=[$st_out] json=[$st_js];"
  fi

  # The same with the state under the home, where the walk-up stays inside the home. Only the runs get that state: the
  # reset keeps its own. The mode goes back before the next reset.
  reset_doctor_gnome_fixture
  mkdir -p "$home_state/lightxdm"
  chmod 555 "$home_state/lightxdm"
  printf -v state_fault_doc 'Install choices: FAIL (%s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>)' \
    "$home_state/lightxdm" "$home_state/lightxdm" "$CMD_INSTALL"
  doc_rc=0
  doc_out="$(doctor_state="$home_state" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  st_rc=0
  st_out="$(doctor_state="$home_state" run_doctor_cmd --status 2>&1)" || st_rc=$?
  chmod 755 "$home_state/lightxdm"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"$state_fault_doc"* || $st_rc -ne 0 ||
    $'\n'"$st_out" != *$'\n'"Install choices: not recorded; $home_state/lightxdm cannot be written ($home_state/lightxdm/install-choices)"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" unwritable-home-state [--doctor, --status] rc=$doc_rc/$st_rc out=[$doc_out] status=[$st_out];"
  fi

  # A symlinked install-choices, or one with no desktop recorded, there: the readers stop on that directory too, and
  # the install that replaces the link or records a desktop could not save the choices, so --doctor fails naming the
  # file's condition, then the directory with its remedy, and --status names the directory; the --json states stay.
  # The mode goes back before the next reset, whose rm -rf could not empty the directory otherwise.
  for state_fault_case in "symlink-ignored|is a symlink|symlink ignored" \
    "readable|has no desktop recorded|readable, no desktop recorded"; do
    IFS='|' read -r state_fault_kind state_fault_what state_fault_st <<<"$state_fault_case"
    reset_doctor_gnome_fixture
    if [[ "$state_fault_kind" == symlink-ignored ]]; then
      mv "$doctor_state/lightxdm/install-choices" "$doctor_dir/choices-target"
      ln -s "$doctor_dir/choices-target" "$doctor_state/lightxdm/install-choices"
    else
      printf 'no_packages=0\n' >"$doctor_state/lightxdm/install-choices"
    fi
    chmod 555 "$doctor_state/lightxdm"
    printf -v state_fault_doc 'Install choices: FAIL (%s %s and %s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then re-run %s --de <id>)' \
      "$doctor_state/lightxdm/install-choices" "$state_fault_what" "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$CMD_INSTALL"
    doc_rc=0
    doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    st_rc=0
    st_out="$(run_doctor_cmd --status 2>&1)" || st_rc=$?
    st_js="$(run_doctor_cmd --status --json 2>/dev/null)" || st_rc=$?
    chmod 755 "$doctor_state/lightxdm"
    rm -f "$doctor_dir/choices-target"
    if [[ $doc_rc -ne 1 || "$doc_out" != *"$state_fault_doc"* || "$doc_out" != *"Doctor: FAIL"* || $st_rc -ne 0 ||
      $'\n'"$st_out" != *$'\n'"Install choices: $state_fault_st; $doctor_state/lightxdm cannot be written ($doctor_state/lightxdm/install-choices)"$'\n'* ]] ||
      ! state_choices_json_is "$st_js" "$state_fault_kind"; then
      state_fault_ok=0
      state_fault_report+=" unwritable-state-$state_fault_kind [--doctor, --status] rc=$doc_rc/$st_rc out=[$doc_out] status=[$st_out] json=[$st_js];"
    fi
  done

  # A symlinked state directory keeps its own --status row, with no unwritable directory after it, even when the
  # directory it points to cannot be written: it must become a real directory first. The mode goes back, and the
  # target goes, before the next reset, whose rm -rf removes only the link.
  reset_doctor_gnome_fixture
  mv "$doctor_state/lightxdm" "$doctor_dir/ro-state-target"
  ln -s "$doctor_dir/ro-state-target" "$doctor_state/lightxdm"
  chmod 555 "$doctor_dir/ro-state-target"
  st_rc=0
  st_out="$(run_doctor_cmd --status 2>&1)" || st_rc=$?
  chmod 755 "$doctor_dir/ro-state-target"
  rm -rf "$doctor_dir/ro-state-target"
  if [[ $st_rc -ne 0 ||
    $'\n'"$st_out" != *$'\n'"Install choices: symlink ignored: $doctor_state/lightxdm is a symlink ($doctor_state/lightxdm/install-choices)"$'\n'* ]]; then
    state_fault_ok=0
    state_fault_report+=" symlinked-unwritable-state [--status] rc=$st_rc status=[$st_out];"
  fi

  # A directory install-choices there: rm cannot remove it from that directory, so the five commands name the
  # directory first, with no ask to remove the file (a re-run asks once the directory can be written), and --doctor
  # names the directory before the removal, which the install it names needs to save the choices (its mv -T cannot
  # replace a directory). The mode goes back before the next reset, whose rm -rf could not empty the directory otherwise.
  reset_doctor_gnome_fixture
  rm -f "$doctor_state/lightxdm/install-choices"
  mkdir "$doctor_state/lightxdm/install-choices"
  chmod 555 "$doctor_state/lightxdm"
  printf -v state_fault_doc 'Install choices: FAIL (%s is not writable, so the install choices cannot be saved — fix with: chmod u+rwx -- %q, then remove %s (not a regular file) and re-run %s --de <id>)' \
    "$doctor_state/lightxdm" "$doctor_state/lightxdm" "$doctor_state/lightxdm/install-choices" "$CMD_INSTALL"
  for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run" "--pam-only --dry-run" \
    "--login-mode password --dry-run" --doctor; do
    state_fault_want="=> $state_fault_msg"
    [[ "$state_fault_args" != --doctor ]] || state_fault_want="$state_fault_doc"
    up_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    up_out="$(run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
    if [[ $up_rc -ne 1 || "$up_out" != *"$state_fault_want"* || "$up_out" == *"remove it"* || -e "$doctor_dir/sudo.log" ]]; then
      state_fault_ok=0
      state_fault_report+=" dir-choices-in-readonly [$state_fault_args] rc=$up_rc out=[$up_out];"
    fi
  done
  chmod 755 "$doctor_state/lightxdm"

  # XDG_STATE_HOME at / (unwritable) or below /root (unsearchable), neither of which the user can chown back, gets no
  # chmod of that system directory: the remedy points XDG_STATE_HOME at a directory they can write. Each call sets
  # the state alone, as reset_doctor_gnome_fixture removes $doctor_state.
  if [[ ! -w / && ! -e /lightxdm && ! -L /lightxdm ]]; then
    for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run" "--pam-only --dry-run" \
      "--login-mode password --dry-run"; do
      up_rc=0
      # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
      up_out="$(doctor_state=/ run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
      if [[ $up_rc -ne 1 || "$up_out" == *"fix permissions on /"* ||
        "$up_out" != *"=> Cannot search or write / (owned by root) for //lightxdm/install-choices; point XDG_STATE_HOME at a directory you can write, then re-run."* ]]; then
        state_fault_ok=0
        state_fault_report+=" root-state [$state_fault_args] rc=$up_rc out=[$up_out];"
      fi
    done
    doc_rc=0
    doc_out="$(doctor_state=/ run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    if [[ $doc_rc -ne 1 ||
      "$doc_out" != *"Install choices: FAIL (/ is not writable (owned by root), so the install choices cannot be saved — point XDG_STATE_HOME at a directory you can write, then re-run $CMD_INSTALL --de <id>)"* ]]; then
      state_fault_ok=0
      state_fault_report+=" root-state [--doctor] rc=$doc_rc out=[$doc_out];"
    fi
    # A missing home with no XDG_STATE_HOME: the write-mode walk-up would climb out of the home to /, which the Home
    # directory check covers, so --doctor names no state directory and --status keeps "not recorded".
    doc_out="$(doctor_state="" doctor_home=/lightxdm/home run_doctor_cmd --doctor 2>&1)" || true
    st_out="$(doctor_state="" doctor_home=/lightxdm/home run_doctor_cmd --status 2>&1)" || true
    if [[ "$doc_out" != *"Home directory: FAIL (/lightxdm/home)"* || "$doc_out" == *"Install choices:"* ||
      $'\n'"$st_out" != *$'\n'"Install choices: not recorded (/lightxdm/home/.local/state/lightxdm/install-choices)"$'\n'* ]]; then
      state_fault_ok=0
      state_fault_report+=" missing-home-state [--doctor, --status] out=[$doc_out] status=[$st_out];"
    fi
  else
    skip "an XDG_STATE_HOME at / pointed elsewhere, and no state directory named for a missing home (/ is writable or /lightxdm exists)"
  fi
  if [[ -d /root && ! -x /root ]]; then
    doc_rc=0
    doc_out="$(doctor_state=/root/state run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    fx_rc=0
    fx_out="$(doctor_state=/root/state run_doctor_cmd --fix --de gnome --dry-run 2>&1)" || fx_rc=$?
    if [[ $doc_rc -ne 1 ||
      "$doc_out" != *"Dotfile record: FAIL (/root is unsearchable (owned by root) — point XDG_STATE_HOME at a directory you can write)"* ||
      $fx_rc -ne 1 || "$fx_out" != *"=> ERROR: Cannot search or write /root (owned by root) for /root/state/lightxdm/installed-dotfiles; point XDG_STATE_HOME at a directory you can write, then re-run."* ]]; then
      state_fault_ok=0
      state_fault_report+=" state-below-root [--doctor, --fix --de gnome] rc=$doc_rc/$fx_rc out=[$doc_out] fix=[$fx_out];"
    fi
  else
    skip "an XDG_STATE_HOME below /root pointed elsewhere (/root is missing or searchable)"
  fi
else
  skip "install-choices in a state directory lightXDM cannot search or write, and an unreadable or symlinked one (running as root)"
fi

# A symlinked install-choices, even to a directory, is left to the ask for an install (which replaces it), not
# taken for a directory install-choices.
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices"
mkdir "$doctor_dir/choices-dir"
ln -s "$doctor_dir/choices-dir" "$doctor_state/lightxdm/install-choices"
for state_fault_args in "--update --dry-run" "--recover --dry-run" "--fix --dry-run"; do
  up_rc=0
  # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
  up_out="$(run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
  if [[ $up_rc -ne 1 || "$up_out" == *"is not a regular file"* ||
    "$up_out" != *"=> No saved install choices in $doctor_state/lightxdm/install-choices; run $CMD_INSTALL with your options first."* ]]; then
    state_fault_ok=0
    state_fault_report+=" symlinked-choices-dir [$state_fault_args] rc=$up_rc out=[$up_out];"
  fi
done
rmdir "$doctor_dir/choices-dir"

if [[ $state_fault_ok -eq 1 ]]; then
  pass "--update, --recover and a bare --fix name a symlinked, non-directory or unsearchable state path and a non-regular or unreadable install-choices (as --status does once), and then a state directory they cannot write, before a non-regular install-choices in it (as --pam-only, --login-mode and --doctor do, and --status, also with a symlinked or desktop-less install-choices there and under the home); --doctor and --fix fail on an unsearchable state directory or a file in its place (--fix with the same message line under bash -x); an XDG_STATE_HOME at or below a system directory the user cannot fix (/, /root) is pointed elsewhere; a relative XDG_STATE_HOME uses the home default, and a symlinked install-choices, even to a directory, an ask for an install"
else
  fail "hidden install-choices paths:$state_fault_report"
fi

# After a finished install a state directory lightXDM cannot write stops --update, --recover and --fix, also with --de:
# --doctor fails on it, and the command all of them print is enough for --recover and --fix to finish.
if [[ $EUID -ne 0 ]]; then
  ro_state_report=""
  reset_doctor_gnome_fixture
  ro_state_before="$(run_doctor_cmd --doctor 2>&1)" || ro_state_report+=" before rc=$?;"
  # A missing helper gives --fix something to write without --recover.
  rm "$doctor_home/.gpg-agent-gnome"
  chmod 555 "$doctor_state/lightxdm"
  printf -v ro_state_cmd 'chmod u+rwx -- %q' "$doctor_state/lightxdm"
  ro_state_want="de=gnome, --no-packages, but $doctor_state/lightxdm is not writable, so installs, --update, --recover and --fix stop — fix with: $ro_state_cmd"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_js="$(run_doctor_cmd --doctor --json 2>/dev/null)" || true
  [[ $doc_rc -eq 1 && $'\n'"$doc_out"$'\n' == *$'\n'"Install choices: FAIL ($ro_state_want)"$'\n'* &&
    "$doc_js" == *"{\"name\": \"Install choices\", \"status\": \"fail\", \"detail\": \"$ro_state_want\"}"* ]] ||
    ro_state_report+=" [--doctor] rc=$doc_rc out=[$doc_out] json=[$doc_js];"
  for state_fault_args in "--update --dry-run" --recover "--recover --de gnome" "--recover --dry-run" --fix "--fix --de gnome" "--fix --dry-run"; do
    up_rc=0
    # shellcheck disable=SC2086 # intentional word splitting over literal flag combinations
    up_out="$(run_doctor_cmd $state_fault_args 2>&1)" || up_rc=$?
    [[ $up_rc -eq 1 && "$up_out" == *"Cannot search or write $doctor_state/lightxdm for "*"; fix permissions on $doctor_state/lightxdm ($ro_state_cmd) and re-run."* &&
      "$up_out" != *mktemp* && "$up_out" != *"Copying dotfiles"* && ! -e "$doctor_home/.gpg-agent-gnome" && ! -e "$doctor_dir/sudo.log" ]] ||
      ro_state_report+=" [$state_fault_args] rc=$up_rc out=[$up_out];"
  done
  bash -c "$ro_state_cmd"
  up_rc=0
  up_out="$(run_doctor_cmd --fix 2>&1)" || up_rc=$?
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || true
  [[ $up_rc -eq 0 && "$up_out" == *"Restoring missing $doctor_home/.gpg-agent-gnome"* && "$doc_out" == "$ro_state_before" ]] ||
    ro_state_report+=" after the chmod: [--fix] rc=$up_rc out=[$up_out] doctor=[$doc_out] before=[$ro_state_before];"
  if [[ -z "$ro_state_report" ]]; then
    pass "--doctor fails on a state directory of a finished install that lightXDM cannot write, --recover and --fix stop on it before they change anything, and the chmod they all name repairs it"
  else
    fail "unwritable state directory of a finished install:$ro_state_report"
  fi
else
  skip "a finished install's state directory that lightXDM cannot write (running as root)"
fi

# --login-mode password --dry-run plans to disable a lightXDM autologin drop-in whose account is missing
# (getent exit 2) and suppresses the "autologin account" warning because --disable removes the drop-in.
reset_doctor_gnome_fixture
chmod 755 "$doctor_etc/lightxdm"
printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$doctor_etc/lightxdm/owner-uid"
chmod 644 "$doctor_etc/lightxdm/owner-uid"
cat >"$doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --noclear --autologin missinguser %I $TERM
EOF
lm_miss_rc=0
lm_miss_out="$(MACHINE_OWNER_FILE="$doctor_etc/lightxdm/owner-uid" DOCTOR_GETENT_FAIL_USER=missinguser \
  DOCTOR_GETENT_FAIL_RC=2 run_doctor_cmd --login-mode password --dry-run 2>&1)" || lm_miss_rc=$?
if [[ $lm_miss_rc -eq 0 && ! -e "$doctor_dir/sudo.log" &&
  "$lm_miss_out" == *"TTY1 autologin: disable ($doctor_etc/getty@tty1.service.d/lightxdm-autologin.conf)"* &&
  "$lm_miss_out" != *"autologin account"* ]]; then
  pass "install.sh --login-mode password --dry-run disables a missing-account autologin drop-in without warning about the account"
else
  fail "install.sh --login-mode password --dry-run missing autologin account (rc=$lm_miss_rc): $lm_miss_out"
fi

# ---------------------------------------------------------------------------
# A saved de= outside the desktop-id character set reads as no saved desktop everywhere
# ---------------------------------------------------------------------------
bad_de_ok=1
bad_de_report=""
bad_de_file="$doctor_state/lightxdm/install-choices"
# The last de= line wins: a corrupted one after a valid one leaves no desktop.
for bad_de_content in 'de=x/../y\nno_packages=1\n' 'de=gnome\nde=x/../y\nno_packages=1\n'; do
  reset_doctor_gnome_fixture
  printf '%b' "$bad_de_content" >"$bad_de_file"
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || true
  st_out="$(run_doctor_cmd --status 2>&1)" || true
  up_rc=0
  up_out="$(run_doctor_cmd --update --non-interactive 2>&1)" || up_rc=$?
  pf_out="$(run_doctor_cmd --preflight 2>&1)" || true
  if [[ "$doc_out" != *"Install choices: WARN ($bad_de_file has no desktop recorded)"* || "$doc_out" == *"Session template:"* ||
    $'\n'"$st_out" != *$'\n'"Install choices: readable, no desktop recorded ($bad_de_file)"$'\n'* ||
    $up_rc -ne 1 || "$up_out" != *"=> No saved install choices in $bad_de_file; run $CMD_INSTALL with your options first."* ||
    "$pf_out" != *"Existing setup: choices file present at $bad_de_file — inspect with: $CMD_INSTALL --status"* ||
    "$pf_out" == *"recorded for"* ||
    "$doc_out$st_out$up_out$pf_out" == *"x/../y"* || -e "$doctor_dir/sudo.log" ]]; then
    bad_de_ok=0
    bad_de_report+=" [$bad_de_content] rc=$up_rc doctor=[$doc_out] status=[$st_out] update=[$up_out] preflight=[$pf_out];"
  fi
done
# Valid built-in and custom ids still read as saved, and a valid last de= wins over a corrupted earlier one.
for bad_de_case in 'gnome|de=x/../y\nde=gnome\nno_packages=1\n' 'gnome|de=gnome\nno_packages=1\n' 'my-wm_2|de=my-wm_2\nno_packages=1\n'; do
  IFS='|' read -r bad_de_want bad_de_content <<<"$bad_de_case"
  reset_doctor_gnome_fixture
  printf '%b' "$bad_de_content" >"$bad_de_file"
  st_out="$(run_doctor_cmd --status 2>&1)" || true
  pf_out="$(run_doctor_cmd --preflight 2>&1)" || true
  if [[ $'\n'"$st_out" != *$'\n'"Install choices: de=$bad_de_want, --no-packages ($bad_de_file)"$'\n'* ||
    "$pf_out" != *"Existing setup: recorded for $bad_de_want"* ]]; then
    bad_de_ok=0
    bad_de_report+=" [$bad_de_content] status=[$st_out] preflight=[$pf_out];"
  fi
done
reset_doctor_gnome_fixture
if [[ $bad_de_ok -eq 1 ]]; then
  pass "a saved de= outside the desktop-id character set reads as no saved desktop: --doctor warns with no Session template row, --status shows no desktop, and --update stops with No saved install choices before any sudo, and --preflight names the choices file for --status instead of a recorded desktop; valid ids are unchanged"
else
  fail "corrupted saved de=:$bad_de_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor reports non-regular and missing launchers when install-choices lacks de
# ---------------------------------------------------------------------------
doc_node_ok=1
doc_node_report=""

# 1) Missing install-choices + ~/.wayland-session symlink to a directory fails loudly
reset_doctor_gnome_fixture
rm -f "$doctor_state/lightxdm/install-choices" "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/pam-keyring" "$doctor_etc/lightxdm/gnome-session-type.conf"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
session    include      system-local-login
EOF
mkdir -p "$doctor_home/dir-launcher"
ln -s "$doctor_home/dir-launcher" "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL"* || "$doc_out" != *"symlink to a non-regular file"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" dir-wl-symlink-node rc=$doc_rc out=[$doc_out];"
fi

# 2) Missing install-choices + ~/.xinitrc directory fails as non-regular file
rm -rf "$doctor_home/.wayland-session" "$doctor_home/.xinitrc"
mkdir -p "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
rmdir "$doctor_home/.xinitrc"
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL ($doctor_home/.xinitrc is not a regular file — move it aside, then run: $CMD_INSTALL --de <id>)"* ||
  "$doc_out" == *"restore with:"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" dir-xi-node rc=$doc_rc out=[$doc_out];"
fi

# 2b) The same advice for a FIFO ~/.xinitrc and a FIFO ~/.wayland-session, which an install would block on
for doc_node_fifo in .xinitrc .wayland-session; do
  mkfifo "$doctor_home/$doc_node_fifo"
  doc_rc=0
  doc_out="$(DOCTOR_TIMEOUT=60 run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  rm -f "$doctor_home/$doc_node_fifo"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Session launcher: FAIL ($doctor_home/$doc_node_fifo is not a regular file — move it aside, then run: $CMD_INSTALL --de <id>)"* ||
    "$doc_out" == *"Doctor: PASS"* ]]; then
    doc_node_ok=0
    doc_node_report+=" fifo-$doc_node_fifo-node rc=$doc_rc out=[$doc_out];"
  fi
done

# 3) install-choices without de= and no launchers reports missing launcher FAIL
printf 'no_packages=1\n' >"$doctor_state/lightxdm/install-choices"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Install choices: WARN"* || "$doc_out" != *"Session launcher: FAIL (missing"* ]]; then
  doc_node_ok=0
  doc_node_report+=" empty-de-missing-launchers rc=$doc_rc out=[$doc_out];"
fi

# 4) Missing install-choices + valid ~/.xinitrc still passes cleanly
rm -f "$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session launcher: ok ($doctor_home/.xinitrc via startx)"* || "$doc_out" != *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" valid-xi-node rc=$doc_rc out=[$doc_out];"
fi

# 4b) A non-executable ~/.wayland-session beside a valid ~/.xinitrc: the login hook runs startx, so no chmod +x advice
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$doctor_home/.wayland-session"
chmod 644 "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session launcher: ok ($doctor_home/.xinitrc via startx)"* || "$doc_out" == *"chmod +x"* || "$doc_out" != *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" nonexec-wl-valid-xi-node rc=$doc_rc out=[$doc_out];"
fi

# 5) Directory symlink at ~/.gpg-agent-gnome fails --doctor cleanly and keeps the restore advice (--recover
# replaces a symlink)
reset_doctor_gnome_fixture
rm -f "$doctor_home/.gpg-agent-gnome"
mkdir -p "$doctor_home/dir-gpg-helper"
ln -s "$doctor_home/dir-gpg-helper" "$doctor_home/.gpg-agent-gnome"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL"* ||
  "$doc_out" != *"symlink to a non-regular file — inspect or restore with: $CMD_INSTALL --recover)"* || "$doc_out" == *"Doctor: PASS"* ]]; then
  doc_node_ok=0
  doc_node_report+=" dir-helper-symlink rc=$doc_rc out=[$doc_out];"
fi
rm -rf "$doctor_home/dir-gpg-helper"

if [[ $doc_node_ok -eq 1 ]]; then
  pass "install.sh --doctor detects non-regular and missing session launchers even when install-choices lacks de"
else
  fail "install.sh --doctor empty-de launcher checks:$doc_node_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor default keyring / wallet mismatch warnings and quiet matches
# ---------------------------------------------------------------------------
doctor_default_ok=1
doctor_default_report=""

# 1) GNOME backend: absent ~/.local/share/keyrings/default adds no warning
reset_doctor_gnome_fixture
rm -rf "$doctor_home/.local/share/keyrings"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-absent rc=$doc_rc out=[$doc_out];"
fi

# 2) GNOME backend: matching 'login' collection stays quiet (no warning)
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'login\n' >"$doctor_home/.local/share/keyrings/default"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-match rc=$doc_rc out=[$doc_out];"
fi

# 3) GNOME backend: mismatched default keyring emits WARN with fix instructions
printf 'Default_keyring\n' >"$doctor_home/.local/share/keyrings/default"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default keyring is \"Default_keyring\""* ||
  "$doc_out" != *"PAM unlocks login"* ||
  "$doc_out" != *"seahorse"* ||
  "$doc_out" != *"echo login > $doctor_home/.local/share/keyrings/default"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-mismatch rc=$doc_rc out=[$doc_out];"
fi

# 4) GNOME backend with custom XDG_DATA_HOME: mismatched keyring respects XDG_DATA_HOME
mkdir -p "$doctor_dir/custom_data/keyrings"
printf 'other_keyring\n' >"$doctor_dir/custom_data/keyrings/default"
doc_rc=0
doc_out="$( ( export XDG_DATA_HOME="$doctor_dir/custom_data"; run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default keyring is \"other_keyring\""* ||
  "$doc_out" != *"echo login > $doctor_dir/custom_data/keyrings/default"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-xdg-mismatch rc=$doc_rc out=[$doc_out];"
fi

# The printed command, run as it stands, writes that file and no other one, also with a space and an apostrophe in the path
doctor_quote_dir="$doctor_dir/quoted"
mkdir -p "$doctor_quote_dir/my user's data/keyrings"
printf 'mine\n' >"$doctor_quote_dir/my"
for doc_mode in prose json; do
  printf 'other\n' >"$doctor_quote_dir/my user's data/keyrings/default"
  if [[ "$doc_mode" == json ]]; then
    doc_out="$( ( export XDG_DATA_HOME="$doctor_quote_dir/my user's data"; run_doctor_cmd --doctor --json 2>&1 ) )" || true
    doc_cmd="$(JSON_OUT="$doc_out" python3 -B -c 'import json, os
print(*[c["detail"] for c in json.loads(os.environ["JSON_OUT"])["checks"] if c["name"] == "Default keyring"])' 2>&1)" || true
  else
    doc_out="$( ( export XDG_DATA_HOME="$doctor_quote_dir/my user's data"; run_doctor_cmd --doctor 2>&1 ) )" || true
    doc_cmd="$(grep '^Default keyring: WARN (' <<<"$doc_out")" || true
    doc_cmd="${doc_cmd%)}"
  fi
  doc_cmd="${doc_cmd##*(seahorse, or }"
  doc_cmd="${doc_cmd%)}"
  doc_files="$(cd "$doctor_quote_dir" && { bash -c "$doc_cmd" 2>&1 || true; grep -r '' . | LC_ALL=C sort; })" || true
  if [[ "$doc_cmd" != "echo login > "* || "$doc_files" != "./my user's data/keyrings/default:login"$'\n'"./my:mine" ]]; then
    doctor_default_ok=0
    doctor_default_report+=" gnome-quoted-$doc_mode cmd=[$doc_cmd] files=[$doc_files] out=[$doc_out];"
  fi
done

# 5) GNOME backend --doctor --json structured output
doc_rc=0
doc_js="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_gnome.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_gnome.err" ]] ||
  ! JSON_OUT="$doc_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True
assert d["warnings"] == 1
assert d["issues"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Default keyring" in checks
assert checks["Default keyring"]["status"] == "warn"
assert "seahorse" in checks["Default keyring"]["detail"]
assert "echo login >" in checks["Default keyring"]["detail"]
PY
then
  doctor_default_ok=0
  doctor_default_report+=" gnome-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_gnome.err" 2>/dev/null) out=[$doc_js];"
fi

# 6) An unknown saved keyring= is dropped, as --update drops it, so de=gnome still checks the GNOME default
reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/pam-keyring"
printf 'de=gnome\nno_packages=1\nkeyring=bogus\n' >"$doctor_state/lightxdm/install-choices"
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'other\n' >"$doctor_home/.local/share/keyrings/default"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN (default keyring is \"other\" (PAM unlocks login)"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" unknown-saved-keyring rc=$doc_rc out=[$doc_out];"
fi

# Helper to set up clean KWallet fixture
reset_doctor_gnome_fixture
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF

# 6) KWallet backend: absent ~/.config/kwalletrc adds no warning
rm -f "$doctor_home/.config/kwalletrc"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-absent rc=$doc_rc out=[$doc_out];"
fi

# 7) KWallet backend: kwalletrc without Default Wallet stays quiet
cat >"$doctor_home/.config/kwalletrc" <<'EOF'
[Wallet]
First Use=false
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-no-key rc=$doc_rc out=[$doc_out];"
fi

# 8) KWallet backend: matching 'Default Wallet=kdewallet' (with Enabled=true or absent) stays quiet
cat >"$doctor_home/.config/kwalletrc" <<'EOF'
[Wallet]
Default Wallet=kdewallet
First Use=false
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-match rc=$doc_rc out=[$doc_out];"
fi

cat >"$doctor_home/.config/kwalletrc" <<'EOF'
[Wallet]
Enabled=true
Default Wallet=kdewallet
First Use=false
[Auto Allow]
Enabled=false
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-enabled-true rc=$doc_rc out=[$doc_out];"
fi

# 8b) KWallet backend: 'Enabled=false' (any case) or 'Enabled=0' in [Wallet] emits WARN with fix instructions
for kw_disabled_val in "false" "FALSE" "0"; do
  cat >"$doctor_home/.config/kwalletrc" <<EOF
[Wallet]
Enabled=$kw_disabled_val
First Use=false
EOF
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
    "$doc_out" != *"KDE Wallet is disabled"* ||
    "$doc_out" != *"kwalletmanager"* ||
    "$doc_out" != *"System Settings"* ||
    "$doc_out" != *"Enabled=true"* ||
    "$doc_out" != *"$doctor_home/.config/kwalletrc"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    doctor_default_ok=0
    doctor_default_report+=" kwallet-disabled-$kw_disabled_val rc=$doc_rc out=[$doc_out];"
  fi
done

# 9) KWallet backend: mismatched 'Default Wallet=mywallet' emits WARN with fix instructions
cat >"$doctor_home/.config/kwalletrc" <<'EOF'
[Wallet]
Default Wallet=mywallet
First Use=false
EOF
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default wallet is \"mywallet\""* ||
  "$doc_out" != *"PAM unlocks kdewallet"* ||
  "$doc_out" != *"kwalletmanager"* ||
  "$doc_out" != *"set Default Wallet=kdewallet in $doctor_home/.config/kwalletrc"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-mismatch rc=$doc_rc out=[$doc_out];"
fi

# 10) KWallet backend with custom XDG_CONFIG_HOME: mismatched wallet respects XDG_CONFIG_HOME
mkdir -p "$doctor_dir/custom_conf/autostart"
cp "$doctor_home/$gpg_tty_entry" "$doctor_dir/custom_conf/autostart/"
cat >"$doctor_dir/custom_conf/kwalletrc" <<'EOF'
[Wallet]
Default Wallet=otherwallet
EOF
doc_rc=0
doc_out="$( ( export XDG_CONFIG_HOME="$doctor_dir/custom_conf"; run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default wallet is \"otherwallet\""* ||
  "$doc_out" != *"set Default Wallet=kdewallet in $doctor_dir/custom_conf/kwalletrc"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-xdg-mismatch rc=$doc_rc out=[$doc_out];"
fi

# 11) KWallet backend --doctor --json structured output
doc_rc=0
doc_js="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_kwallet.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_kwallet.err" ]] ||
  ! JSON_OUT="$doc_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True
assert d["warnings"] == 1
assert d["issues"] == 0
checks = {c["name"]: c for c in d["checks"]}
assert "Default keyring" in checks
assert checks["Default keyring"]["status"] == "warn"
assert "kwalletmanager" in checks["Default keyring"]["detail"]
assert "Default Wallet=kdewallet" in checks["Default keyring"]["detail"]
PY
then
  doctor_default_ok=0
  doctor_default_report+=" kwallet-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_kwallet.err" 2>/dev/null) out=[$doc_js];"
fi

# 12) GNOME with no_keyring=0 after uninstall.sh --keyring-only (no PAM keyring lines, PAM_KEYRING_STATE absent): skips Default keyring warning
reset_doctor_gnome_fixture
printf 'de=gnome\nno_packages=1\nno_keyring=0\n' >"$doctor_state/lightxdm/install-choices"
rm -f "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$doctor_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
EOF
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'other\n' >"$doctor_home/.local/share/keyrings/default"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Default keyring"* || "$doc_out" == *"WARN"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-keyring-removed rc=$doc_rc out=[$doc_out];"
fi

# 13) Same fixture with PAM_KEYRING_STATE present (gnome) still emits the Default keyring warning
printf 'gnome\n' >"$doctor_etc/lightxdm/pam-keyring"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Default keyring: WARN"* ||
  "$doc_out" != *"default keyring is \"other\""* ||
  "$doc_out" != *"PAM unlocks login"* ]]; then
  doctor_default_ok=0
  doctor_default_report+=" gnome-record-present-warns rc=$doc_rc out=[$doc_out];"
fi

# Cleanup custom test directories
rm -rf "$doctor_dir/custom_data" "$doctor_dir/custom_conf"

if [[ $doctor_default_ok -eq 1 ]]; then
  pass "install.sh --doctor warns when default GNOME keyring or KWallet wallet differs from PAM unlock collection"
else
  fail "install.sh --doctor default keyring/wallet checks:$doctor_default_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor warns when an encrypted login keyring or Blowfish kdewallet
# was last written before the account's last password change
# ---------------------------------------------------------------------------
doctor_kpw_ok=1
doctor_kpw_report=""

# 1) GNOME backend: older encrypted login.keyring warns in prose and --json (warn-only, exit 0)
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.local/share/keyrings"
gnome_login_keyring="$doctor_home/.local/share/keyrings/login.keyring"
printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$gnome_login_keyring"
touch -d '@1790856000' "$gnome_login_keyring" # 2026-10-01T12:00:00Z
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
  "$doc_out" != *"$gnome_login_keyring"* ||
  "$doc_out" != *"2026-10-01"* || "$doc_out" != *"2026-11-29"* ||
  "$doc_out" != *"seahorse"* || "$doc_out" != *"Login keyring"* ||
  "$doc_out" != *"Change Password"* || "$doc_out" != *"old password first"* ||
  "$doc_out" != *"login password"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-older-prose rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_js="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_kpw_gnome.err" ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_kpw_gnome.err" ]] ||
  ! JSON_OUT="$doc_js" KEYRING_PATH="$gnome_login_keyring" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True, d
assert d["status"] == "warn", d
assert d["issues"] == 0, d
assert d["warnings"] == 1, d
checks = {c["name"]: c for c in d["checks"]}
assert "Keyring password" in checks, checks
assert "Default keyring" not in checks, checks
row = checks["Keyring password"]
assert row["status"] == "warn", row
for needle in (os.environ["KEYRING_PATH"], "2026-10-01", "2026-11-29", "seahorse", "Login keyring", "Change Password", "old password first", "login password"):
    assert needle in row["detail"], (needle, row["detail"])
PY
then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-older-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_kpw_gnome.err" 2>/dev/null) out=[$doc_js];"
fi

# 2) GNOME backend: custom XDG_DATA_HOME is respected
mkdir -p "$doctor_dir/custom_pw_data/keyrings"
printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$doctor_dir/custom_pw_data/keyrings/login.keyring"
touch -d '@1790942400' "$doctor_dir/custom_pw_data/keyrings/login.keyring" # 2026-10-02T12:00:00Z
doc_rc=0
doc_out="$( ( export TZ=UTC XDG_DATA_HOME="$doctor_dir/custom_pw_data"; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
  "$doc_out" != *"$doctor_dir/custom_pw_data/keyrings/login.keyring"* ||
  "$doc_out" != *"2026-10-02"* || "$doc_out" != *"2026-11-29"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-xdg-older rc=$doc_rc out=[$doc_out];"
fi

# 3) GNOME backend: same-day (including midnight) and newer encrypted keyrings give no row
for kpw_ts in '@1795910400' '@1795953600' '@1796472000'; do # 2026-11-29T00:00:00Z, 2026-11-29T12:00:00Z, 2026-12-05T12:00:00Z
  touch -d "$kpw_ts" "$gnome_login_keyring"
  doc_rc=0
  doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* || "$doc_out" != *"Doctor: PASS" ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" gnome-not-older($kpw_ts) rc=$doc_rc out=[$doc_out];"
  fi
done

# 4) GNOME backend: older encrypted keyring with failing, missing, never, must-change or unparsable chage gives no row
touch -d '@1790856000' "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_EXIT=1 DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-chage-fail rc=$doc_rc out=[$doc_out];"
fi
for kpw_bad_chage in "never" "password must be changed" "not-a-date" "" "---" "2026"; do
  doc_rc=0
  doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE="$kpw_bad_chage" run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" gnome-chage-bad($kpw_bad_chage) rc=$doc_rc out=[$doc_out];"
  fi
done

kpw_no_chage_bin="$doctor_dir/no_chage_bin"
rm -rf "$kpw_no_chage_bin"
mkdir -p "$kpw_no_chage_bin"
for kpw_stub in "$doctor_bin"/*; do
  [[ "${kpw_stub##*/}" == chage ]] && continue
  ln -s "$kpw_stub" "$kpw_no_chage_bin/${kpw_stub##*/}"
done
for kpw_tool in awk basename bash cat cmp cut date dirname env find grep head ls od readlink sed sha256sum sort stat tr uname wc; do
  if [[ ! -e "$kpw_no_chage_bin/$kpw_tool" ]] && kpw_tool_path="$(PATH=/usr/bin:/bin command -v "$kpw_tool" 2>/dev/null)"; then
    ln -s "$kpw_tool_path" "$kpw_no_chage_bin/$kpw_tool"
  fi
done
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_PATH="$kpw_no_chage_bin" DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* || "$doc_out" != *"Doctor: PASS" ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-chage-missing rc=$doc_rc out=[$doc_out];"
fi

# 5) GNOME backend: older plaintext keyring, symlinked keyring and absent keyring give no row
printf '[keyring]\ndisplay-name=Login\n' >"$gnome_login_keyring"
touch -d '@1790856000' "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-plaintext rc=$doc_rc out=[$doc_out];"
fi

printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$doctor_dir/target_login.keyring"
touch -d '@1790856000' "$doctor_dir/target_login.keyring"
rm -f "$gnome_login_keyring"
ln -s "$doctor_dir/target_login.keyring" "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-symlink rc=$doc_rc out=[$doc_out];"
fi

rm -f "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" gnome-absent rc=$doc_rc out=[$doc_out];"
fi

# 6) KWallet backend fixture: older Blowfish CBC (0x03) and Blowfish ECB (0x00) kdewallet.kwl warn (prose + --json)
reset_doctor_gnome_fixture
mv "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
rm -f "$doctor_home/.wayland-session" "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
mkdir -p "$doctor_root/usr/lib" "$doctor_home/.local/share/kwalletd"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF

kwallet_file="$doctor_home/.local/share/kwalletd/kdewallet.kwl"
printf 'KWALLET\n\r\0\r\n\0\0\3\2\0\0\0\0' >"$kwallet_file"
touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
  "$doc_out" != *"$kwallet_file"* ||
  "$doc_out" != *"2026-10-01"* || "$doc_out" != *"2026-11-29"* ||
  "$doc_out" != *"kwalletmanager"* || "$doc_out" != *"Change Password"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-cbc-older-prose rc=$doc_rc out=[$doc_out];"
fi

doc_rc=0
doc_js="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_kpw_kwallet.err" ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_kpw_kwallet.err" ]] ||
  ! JSON_OUT="$doc_js" KEYRING_PATH="$kwallet_file" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True, d
assert d["status"] == "warn", d
assert d["issues"] == 0, d
assert d["warnings"] == 1, d
checks = {c["name"]: c for c in d["checks"]}
assert "Keyring password" in checks, checks
assert "Default keyring" not in checks, checks
row = checks["Keyring password"]
assert row["status"] == "warn", row
for needle in (os.environ["KEYRING_PATH"], "2026-10-01", "2026-11-29", "kwalletmanager", "Change Password"):
    assert needle in row["detail"], (needle, row["detail"])
PY
then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-cbc-older-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_kpw_kwallet.err" 2>/dev/null) out=[$doc_js];"
fi

# Blowfish ECB (0x00) legacy header also warns
printf 'KWALLET\n\r\0\r\n\0\0\0\0\0\0\0\0' >"$kwallet_file"
touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
  "$doc_out" != *"kwalletmanager"* || "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-ecb-older rc=$doc_rc out=[$doc_out];"
fi

# 7) KWallet backend: GPG-encrypted (cipher 0x02), plaintext, symlink, same-day, newer and failing chage give no row
printf 'KWALLET\n\r\0\r\n\0\0\2\0\0\0\0\0' >"$kwallet_file"
touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-gpg rc=$doc_rc out=[$doc_out];"
fi

printf 'not a kwallet file\n' >"$kwallet_file"
touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-plaintext rc=$doc_rc out=[$doc_out];"
fi

printf 'KWALLET\n\r\0\r\n\0\0\3\2\0\0\0\0' >"$doctor_dir/target_kdewallet.kwl"
touch -d '@1790856000' "$doctor_dir/target_kdewallet.kwl"
rm -f "$kwallet_file"
ln -s "$doctor_dir/target_kdewallet.kwl" "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-symlink rc=$doc_rc out=[$doc_out];"
fi

rm -f "$kwallet_file"
printf 'KWALLET\n\r\0\r\n\0\0\3\2\0\0\0\0' >"$kwallet_file"
for kpw_ts in '@1795910400' '@1796472000'; do # 2026-11-29T00:00:00Z, 2026-12-05T12:00:00Z
  touch -d "$kpw_ts" "$kwallet_file"
  doc_rc=0
  doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" kwallet-not-older($kpw_ts) rc=$doc_rc out=[$doc_out];"
  fi
done

touch -d '@1790856000' "$kwallet_file"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_EXIT=1 DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" kwallet-chage-fail rc=$doc_rc out=[$doc_out];"
fi

# 8) --no-keyring setup (no expected keyring backend) emits no Keyring password row even with an older keyring
reset_doctor_gnome_fixture
printf 'de=gnome\nno_packages=1\nno_keyring=1\n' >"$doctor_state/lightxdm/install-choices"
rm -f "$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$doctor_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
EOF
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$gnome_login_keyring"
touch -d '@1790856000' "$gnome_login_keyring"
doc_rc=0
doc_out="$( ( export TZ=UTC; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* ]]; then
  doctor_kpw_ok=0
  doctor_kpw_report+=" no-keyring-skips rc=$doc_rc out=[$doc_out];"
fi

# 9) Timezone boundaries: chage reports UTC days, so keyring mtime is compared in UTC
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.local/share/keyrings"
printf 'GnomeKeyring\n\r\0\n\0\0\0\0' >"$gnome_login_keyring"
# 2026-11-29T02:00:00Z is still 2026-11-28 locally west of UTC (UTC-10 16:00, America/New_York 21:00): no row
touch -d '@1795917600' "$gnome_login_keyring"
for kpw_tz in Pacific/Honolulu America/New_York; do
  doc_rc=0
  doc_out="$( ( export TZ="$kpw_tz"; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Keyring password"* || "$doc_out" == *"WARN"* || "$doc_out" != *"Doctor: PASS" ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" tz-west-same-utc-day($kpw_tz) rc=$doc_rc out=[$doc_out];"
  fi
done
# 2026-11-28T23:00:00Z is already 2026-11-29 locally east of UTC (UTC+13 12:00, Asia/Tokyo 08:00): warns naming 2026-11-28
touch -d '@1795906800' "$gnome_login_keyring"
for kpw_tz in Pacific/Tongatapu Asia/Tokyo; do
  doc_rc=0
  doc_out="$( ( export TZ="$kpw_tz"; DOCTOR_CHAGE_LAST_CHANGE='Nov 29, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
    "$doc_out" != *"$gnome_login_keyring"* ||
    "$doc_out" != *"2026-11-28"* || "$doc_out" != *"2026-11-29"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" tz-east-earlier-utc-day($kpw_tz) rc=$doc_rc out=[$doc_out];"
  fi
done
# 2026-03-08 00:00 does not exist in America/Havana (DST springs forward at midnight): chage's day must be parsed in UTC
if kpw_havana_z="$(TZ=America/Havana date -d '2026-03-08 01:00' +%z 2>/dev/null)" && [[ "$kpw_havana_z" == "-0400" ]]; then
  touch -d '@1772884800' "$gnome_login_keyring" # 2026-03-07T12:00:00Z
  doc_rc=0
  doc_out="$( ( export TZ=America/Havana; DOCTOR_CHAGE_LAST_CHANGE='Mar 08, 2026' run_doctor_cmd --doctor 2>&1 ) )" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" != *"Keyring password: WARN"* ||
    "$doc_out" != *"$gnome_login_keyring"* ||
    "$doc_out" != *"2026-03-07"* || "$doc_out" != *"2026-03-08"* ||
    "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
    doctor_kpw_ok=0
    doctor_kpw_report+=" tz-dst-midnight(America/Havana) rc=$doc_rc out=[$doc_out];"
  fi
else
  skip "install.sh --doctor keyring password DST-at-midnight check (America/Havana tzdata unavailable)"
fi

rm -rf "$doctor_dir/custom_pw_data" "$kpw_no_chage_bin" "$doctor_dir/target_login.keyring" "$doctor_dir/target_kdewallet.kwl"

if [[ $doctor_kpw_ok -eq 1 ]]; then
  pass "install.sh --doctor warns when encrypted login keyring or Blowfish kdewallet predates the last password change"
else
  fail "install.sh --doctor keyring password age checks:$doctor_kpw_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor checks ~/.bash_profile and ~/.gpg-agent-* for Bash syntax
# ---------------------------------------------------------------------------
doc_shell_syntax_ok=1
doc_shell_syntax_report=""

# 1) Valid ~/.bash_profile (no shebang, with extglob) and valid shebangless ~/.gpg-agent-gnome keep --doctor unchanged
reset_doctor_gnome_fixture
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  # shellcheck disable=SC2016  # literal template text written to a fixture
  printf '\n# extglob test\nif [[ "${XDG_SESSION_TYPE:-}" == @(wayland|x11) ]]; then\n  :\nfi\n'
} >"$doctor_home/.bash_profile"
printf '# valid shebangless gpg helper\nexport GPG_TEST_VAR=1\n' >"$doctor_home/.gpg-agent-gnome"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"WARN"* || "$doc_out" == *"FAIL"* || "$doc_out" == *"Shell syntax"* ]]; then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" valid-bp-and-helper rc=$doc_rc out=[$doc_out];"
fi

# 2) Syntax-broken ~/.bash_profile (even without shebang and with TTY1 trigger) fails with parse error and --recover
reset_doctor_gnome_fixture
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  printf '\nif true; then\n'
} >"$doctor_home/.bash_profile"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Shell syntax: FAIL"* ||
  "$doc_out" != *"$doctor_home/.bash_profile"* ||
  "$doc_out" != *"syntax error"* ||
  "$doc_out" != *"--recover"* ||
  "$doc_out" == *"--update"* ||
  "$doc_out" == *"lightxdm-update"* ]]; then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" broken-bash-profile rc=$doc_rc out=[$doc_out];"
fi

# 3) Syntax-broken shebangless ~/.gpg-agent-gnome fails with parse error and --recover
reset_doctor_gnome_fixture
printf '# broken helper without shebang\nif true; then\n' >"$doctor_home/.gpg-agent-gnome"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Shell syntax: FAIL"* ||
  "$doc_out" != *"$doctor_home/.gpg-agent-gnome"* ||
  "$doc_out" != *"syntax error"* ||
  "$doc_out" != *"--recover"* ]]; then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" broken-gpg-gnome rc=$doc_rc out=[$doc_out];"
fi

# 4) Syntax-broken shebangless ~/.gpg-agent-kwallet fails with parse error and --recover
reset_doctor_gnome_fixture
printf '# broken kwallet helper without shebang\nif true; then\n' >"$doctor_home/.gpg-agent-kwallet"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Shell syntax: FAIL"* ||
  "$doc_out" != *"$doctor_home/.gpg-agent-kwallet"* ||
  "$doc_out" != *"syntax error"* ||
  "$doc_out" != *"--recover"* ]]; then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" broken-gpg-kwallet rc=$doc_rc out=[$doc_out];"
fi

# 5) Multiple broken shell/helper files emit a single unique "Shell syntax" check in --doctor --json
reset_doctor_gnome_fixture
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  printf '\nif true; then\n'
} >"$doctor_home/.bash_profile"
printf 'if true; then\n' >"$doctor_home/.gpg-agent-gnome"
doc_rc=0
doc_js_syntax="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_syntax.err")" || doc_rc=$?
if [[ $doc_rc -ne 1 || -s "$doctor_dir/doc_js_syntax.err" ]] ||
  ! JSON_OUT="$doc_js_syntax" BP_PATH="$doctor_home/.bash_profile" GPG_PATH="$doctor_home/.gpg-agent-gnome" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
names = [c["name"] for c in d["checks"]]
assert len(names) == len(set(names)), names
checks = {c["name"]: c for c in d["checks"]}
assert checks["Shell syntax"]["status"] == "fail", checks
detail = checks["Shell syntax"]["detail"]
assert os.environ["BP_PATH"] in detail, detail
assert os.environ["GPG_PATH"] in detail, detail
assert "syntax error" in detail, detail
assert "--recover" in detail, detail
assert d["issues"] == sum(1 for c in d["checks"] if c["status"] == "fail"), d
PY
then
  doc_shell_syntax_ok=0
  doc_shell_syntax_report+=" broken-multi-json rc=$doc_rc err=$(cat "$doctor_dir/doc_js_syntax.err" 2>/dev/null) out=[$doc_js_syntax];"
fi

# 6) Unreadable GPG helpers are skipped by bash -n and handled by Helper dotfiles, which says to fix their
# permissions: --recover refuses the active one (~/.gpg-agent-gnome here) and leaves the inactive one as it is
if [[ $EUID -ne 0 ]]; then
  printf -v doc_q_gnome '%q' "$doctor_home/.gpg-agent-gnome"
  printf -v doc_q_kwallet '%q' "$doctor_home/.gpg-agent-kwallet"
  reset_doctor_gnome_fixture
  printf 'if true; then\n' >"$doctor_home/.gpg-agent-gnome"
  printf 'if true; then\n' >"$doctor_home/.gpg-agent-kwallet"
  chmod 000 "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 744 "$doctor_home/.gpg-agent-gnome" "$doctor_home/.gpg-agent-kwallet" 2>/dev/null || true
  if [[ $doc_rc -ne 1 || "$doc_out" == *"Shell syntax"* ||
    "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is unreadable; $doctor_home/.gpg-agent-kwallet is unreadable — fix with: chmod u+r -- $doc_q_gnome && chmod u+r -- $doc_q_kwallet)"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" unreadable-gpg-gnome rc=$doc_rc out=[$doc_out];"
  fi

  # 7) A helper that is not a regular file next to an unreadable one gets both remedies on one line
  reset_doctor_gnome_fixture
  rm -f "$doctor_home/.gpg-agent-gnome"
  mkdir "$doctor_home/.gpg-agent-gnome"
  printf '# kwallet helper\n' >"$doctor_home/.gpg-agent-kwallet"
  chmod 000 "$doctor_home/.gpg-agent-kwallet"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 744 "$doctor_home/.gpg-agent-kwallet"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is not a regular file; $doctor_home/.gpg-agent-kwallet is unreadable — move $doctor_home/.gpg-agent-gnome aside and fix permissions on $doctor_home/.gpg-agent-kwallet (chmod u+r -- $doc_q_kwallet), then run: $CMD_INSTALL --recover)"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" non-regular-and-unreadable-gpg rc=$doc_rc out=[$doc_out];"
  fi
  # ...and a symlinked one keeps its --recover advice there
  reset_doctor_gnome_fixture
  printf '# gnome helper\n' >"$doctor_home/.gpg-agent-gnome"
  chmod 000 "$doctor_home/.gpg-agent-gnome"
  printf '# kwallet helper\n' >"$doctor_dir/kwallet_target"
  ln -s "$doctor_dir/kwallet_target" "$doctor_home/.gpg-agent-kwallet"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 744 "$doctor_home/.gpg-agent-gnome"
  rm -f "$doctor_dir/kwallet_target"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is unreadable; $doctor_home/.gpg-agent-kwallet is a symlink; lightXDM skips symlinks — fix permissions on $doctor_home/.gpg-agent-gnome (chmod u+r -- $doc_q_gnome), then run: $CMD_INSTALL --recover)"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" unreadable-and-symlinked-gpg rc=$doc_rc out=[$doc_out];"
  fi

  # 8) An unsearchable ~/.config/autostart or ~/.config, which --recover refuses too, gets the chmod that fixes it
  for doc_helper_dir in "$doctor_home/.config/autostart" "$doctor_home/.config"; do
    reset_doctor_gnome_fixture
    mkdir -p "$doc_helper_dir"
    chmod 600 "$doc_helper_dir"
    doc_rc=0
    doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
    chmod 755 "$doc_helper_dir"
    printf -v doc_q_dir '%q' "$doc_helper_dir"
    if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL ($doc_helper_dir is unsearchable — fix with: chmod u+rwx -- $doc_q_dir)"* ]]; then
      doc_shell_syntax_ok=0
      doc_shell_syntax_report+=" unsearchable-dir rc=$doc_rc out=[$doc_out];"
    fi
  done
  # ...and --fix (live and --dry-run) refuses each before sudo with the same remedy: the u+rx chmod --doctor gives
  # for ~/.config and ~/.config/lightxdm, and check_dotfile_dir_writable's line for the autostart directory, also
  # under an XDG_CONFIG_HOME outside the home (a space in it checks the quoting).
  doc_fix_xdg="$doctor_dir/xdg conf"
  for doc_fix_dir in "$doctor_home/.config/lightxdm" "$doctor_home/.config" "$doctor_home/.config/autostart" "$doc_fix_xdg/autostart"; do
    printf -v doc_q_dir '%q' "$doc_fix_dir"
    if [[ "$doc_fix_dir" == */autostart ]]; then
      printf -v doc_fix_want 'ERROR: Cannot search or write %s for %s/lightxdm-gpg-agent-tty.desktop; fix permissions on %s (chmod u+rwx -- %s) and re-run.' \
        "$doc_fix_dir" "$doc_fix_dir" "$doc_fix_dir" "$doc_q_dir"
    else
      doc_fix_want="ERROR: $doc_fix_dir is unsearchable — fix with: chmod u+rx -- $doc_q_dir, then re-run --fix."
    fi
    for doc_fix_mode in --dry-run ""; do
      reset_doctor_gnome_fixture
      mkdir -p "$doc_fix_dir"
      chmod 600 "$doc_fix_dir"
      doc_fix_rc=0
      if [[ "$doc_fix_dir" == "$doc_fix_xdg"/* ]]; then
        doc_fix_out="$( (export XDG_CONFIG_HOME="$doc_fix_xdg"; run_doctor_cmd --fix ${doc_fix_mode:+"$doc_fix_mode"} 2>&1) )" || doc_fix_rc=$?
      else
        doc_fix_out="$(run_doctor_cmd --fix ${doc_fix_mode:+"$doc_fix_mode"} 2>&1)" || doc_fix_rc=$?
      fi
      chmod 755 "$doc_fix_dir"
      if [[ $doc_fix_rc -ne 1 || -e "$doctor_dir/sudo.log" || "$doc_fix_out" != *"$doc_fix_want"* ]]; then
        doc_shell_syntax_ok=0
        doc_shell_syntax_report+=" fix-unsearchable-dir [$doc_fix_dir${doc_fix_mode:+ $doc_fix_mode}] rc=$doc_fix_rc out=[$doc_fix_out];"
      fi
    done
  done
  rm -rf "$doc_fix_xdg"
  # ...and under a home with a space, the text after 'fix with:' pastes as is: it makes an unreadable helper
  # readable and ~/.config/autostart searchable, with no sudo for paths the user owns, and --doctor then
  # passes them.
  doc_sp_home="$doctor_dir/home sp"
  doctor_home="$doc_sp_home" reset_doctor_gnome_fixture
  printf '# gnome helper\n' >"$doc_sp_home/.gpg-agent-gnome"
  mkdir -p "$doc_sp_home/.config/autostart"
  chmod 000 "$doc_sp_home/.gpg-agent-gnome"
  chmod 600 "$doc_sp_home/.config/autostart"
  doc_rc=0
  doc_out="$(doctor_home="$doc_sp_home" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_sp_fix="$(sed -n 's/^Helper dotfiles: FAIL (.* — fix with: \(.*\))$/\1/p' <<<"$doc_out")"
  doc_sp_rc=0
  doc_sp_eval="$(eval "$doc_sp_fix" 2>&1)" || doc_sp_rc=$?
  doc_sp_after="$(doctor_home="$doc_sp_home" run_doctor_cmd --doctor 2>&1)" || true
  if [[ $doc_rc -ne 1 || -z "$doc_sp_fix" || "$doc_sp_fix" == *sudo* || $doc_sp_rc -ne 0 || ! -r "$doc_sp_home/.gpg-agent-gnome" ||
    ! -x "$doc_sp_home/.config/autostart" || "$doc_sp_after" == *"Helper dotfiles"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" paste-fix-space-home rc=$doc_rc fix=[$doc_sp_fix] eval-rc=$doc_sp_rc eval=[$doc_sp_eval] out=[$doc_out] after=[$doc_sp_after];"
  fi
  chmod 755 "$doc_sp_home/.config/autostart"
  rm -rf "$doc_sp_home"
fi
# 9) A symlinked ~/.config/autostart or ~/.config stays a warning, whose advice is to make it a real directory and
# then run --recover (which skips it until then); --fix refuses it. A symlinked ~/.config fails Auto-start pause too.
for doc_link_dir in "$doctor_home/.config/autostart" "$doctor_home/.config"; do
  reset_doctor_gnome_fixture
  rm -rf "$doc_link_dir"
  mkdir -p "$doctor_dir/dir_link_target"
  ln -s "$doctor_dir/dir_link_target" "$doc_link_dir"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_fix_rc=0
  doc_fix_out="$(run_doctor_cmd --fix --dry-run 2>&1)" || doc_fix_rc=$?
  rm -rf "$doc_link_dir" "$doctor_dir/dir_link_target"
  doc_link_rc=0
  [[ $doc_link_dir != "$doctor_home/.config" ]] || doc_link_rc=1
  if [[ $doc_rc -ne $doc_link_rc || $doc_fix_rc -ne 1 ||
    "$doc_out" != *"Helper dotfiles: WARN ($doc_link_dir is not a real directory; lightXDM skips symlinks there — make $doc_link_dir a real directory (--fix refuses it until then), then run: $CMD_INSTALL --recover)"* ||
    "$doc_fix_out" != *"ERROR: $doc_link_dir is not a real directory; lightXDM skips symlinks there."* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" symlinked-dir [$doc_link_dir] rc=$doc_rc fix-rc=$doc_fix_rc out=[$doc_out] fix=[$doc_fix_out];"
  fi
done
# ...and next to a helper issue (an unreadable ~/.gpg-agent-gnome), making it real is the first step of the FAIL advice
if [[ $EUID -ne 0 ]]; then
  reset_doctor_gnome_fixture
  printf '# gnome helper\n' >"$doctor_home/.gpg-agent-gnome"
  chmod 000 "$doctor_home/.gpg-agent-gnome"
  mkdir -p "$doctor_dir/dir_link_target"
  rm -rf "$doctor_home/.config/autostart"
  ln -s "$doctor_dir/dir_link_target" "$doctor_home/.config/autostart"
  doc_rc=0
  doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  chmod 744 "$doctor_home/.gpg-agent-gnome"
  rm -rf "$doctor_home/.config/autostart" "$doctor_dir/dir_link_target"
  if [[ $doc_rc -ne 1 || "$doc_out" != *"Helper dotfiles: FAIL ($doctor_home/.gpg-agent-gnome is unreadable; $doctor_home/.config/autostart is not a real directory; lightXDM skips symlinks there — make $doctor_home/.config/autostart a real directory (--fix refuses it until then) and fix permissions on $doctor_home/.gpg-agent-gnome (chmod u+r -- $doc_q_gnome), then run: $CMD_INSTALL --recover)"* ]]; then
    doc_shell_syntax_ok=0
    doc_shell_syntax_report+=" symlinked-autostart-unreadable-gpg rc=$doc_rc out=[$doc_out];"
  fi
fi

if [[ $doc_shell_syntax_ok -eq 1 ]]; then
  pass "install.sh --doctor checks ~/.bash_profile and ~/.gpg-agent-* for Bash syntax without shebangs and says how to fix unreadable helpers, and --fix refuses an unsearchable ~/.config, ~/.config/lightxdm or autostart directory before sudo with the chmod that fixes it"
else
  fail "install.sh --doctor shell/helper syntax checks:$doc_shell_syntax_report"
fi

# ---------------------------------------------------------------------------
# A path someone else owns gets its owner named: a chown back when it lies below a home the user owns, and
# no chown for $HOME itself, a path outside it or a symlink
# ---------------------------------------------------------------------------
if [[ $EUID -ne 0 ]]; then
  own_report=""
  reset_doctor_gnome_fixture
  rm -rf "$doctor_home/.config/autostart"
  ln -s /usr/share "$doctor_home/.config/autostart"
  # A foreign home, a directory below it, and paths inside and outside this user's home.
  # The owner shown by stat can be nobody on a rootless mount.
  for own_row in "$foreign_home|$foreign_home/.config/autostart/x.desktop" "/usr|/usr/share/x.desktop" \
    "$doctor_home|$doctor_home/.config/autostart/x.desktop" "$doctor_home|/usr/share/x.desktop"; do
    own_row_rc=0
    own_dir=/usr/share
    [[ "${own_row#*|}" != "$foreign_home/.config/autostart/x.desktop" ]] || own_dir="$foreign_home"
    own_expected="$(stat -c %U -- "$own_dir")"
    # shellcheck disable=SC2016 # expand inside the child shell
    own_row_out="$(HOME="${own_row%%|*}" USER=testuser XDG_STATE_HOME="$doctor_state" bash -c 'source "$1/install.sh" && check_dotfile_dir_writable "$2"' \
      _ "$REPO_ROOT" "${own_row#*|}" 2>&1)" || own_row_rc=$?
    if [[ $own_row_rc -ne 1 || "$own_row_out" == *chown* ||
      "$own_row_out" != *" (owned by $own_expected) for ${own_row#*|}; fix permissions on "*" and re-run." ]]; then
      own_report+=" [$own_row: rc=$own_row_rc out=$own_row_out]"
    fi
  done
  rm -f "$doctor_home/.config/autostart"
  # With no install recorded, --doctor names no chmod or chown for an unreadable autostart entry under a
  # ~/.config or ~/.config/autostart symlinked out of the home: the remedy would act on the file there.
  for own_link in "$doctor_home/.config" "$doctor_home/.config/autostart"; do
    reset_doctor_gnome_fixture
    rm -f "$doctor_state/lightxdm/install-choices" "$doctor_home/.wayland-session"
    mkdir -p "$doctor_dir/own_out/autostart"
    : >"$doctor_dir/own_out/autostart/lightxdm-gpg-agent-tty.desktop"
    chmod 000 "$doctor_dir/own_out/autostart/lightxdm-gpg-agent-tty.desktop"
    rm -rf "$own_link"
    ln -s "$doctor_dir/own_out${own_link#"$doctor_home/.config"}" "$own_link"
    own_link_rc=0
    own_link_out="$(run_doctor_cmd --doctor 2>&1)" || own_link_rc=$?
    rm -rf "$own_link" "$doctor_dir/own_out"
    if [[ $own_link_rc -ne 1 || "$own_link_out" != *"Install state: FAIL"* || "$own_link_out" == *chmod* || "$own_link_out" == *chown* ]]; then
      own_report+=" [unreadable entry under symlinked $own_link, no install: rc=$own_link_rc out=$own_link_out]"
    fi
  done
  if command -v bwrap >/dev/null 2>&1 && bwrap --dev-bind / / true >/dev/null 2>&1 && [[ -d /root && ! -x /root ]]; then
    # run_doctor_cmd's env runs install.sh in bwrap, with the root-owned /root over ~/.config/autostart and
    # ~/.config/lightxdm, and for --doctor and --update over $doctor_state/lightxdm as well; the home has a space, so
    # the exact chown pins check the quoting too.
    own_home="$doctor_dir/home sp"
    own_dir="$own_home/.config/autostart"
    own_lxdm="$own_home/.config/lightxdm"
    doctor_home="$own_home" reset_doctor_gnome_fixture
    mkdir -p "$own_dir" "$doctor_dir/bwrap_bin" "$doctor_dir/bwrap_state_bin"
    printf '#!/bin/bash\nexec bwrap --dev-bind / / --ro-bind /root %q --ro-bind /root %q /usr/bin/env "$@"\n' "$own_dir" "$own_lxdm" >"$doctor_dir/bwrap_bin/env"
    printf '#!/bin/bash\nexec bwrap --dev-bind / / --ro-bind /root %q --ro-bind /root %q --ro-bind /root %q /usr/bin/env "$@"\n' \
      "$own_dir" "$own_lxdm" "$doctor_state/lightxdm" >"$doctor_dir/bwrap_state_bin/env"
    chmod +x "$doctor_dir/bwrap_bin/env" "$doctor_dir/bwrap_state_bin/env"
    own_owner="$(bwrap --dev-bind / / --ro-bind /root "$own_dir" stat -c %U -- "$own_dir")" || own_owner=""
    printf -v own_cmd 'sudo chown testuser: -- %q && chmod u+rwx -- %q' "$own_dir" "$own_dir"
    printf -v own_lxdm_cmd 'sudo chown testuser: -- %q && chmod u+rx -- %q' "$own_lxdm" "$own_lxdm"
    own_rc=0
    own_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_bin:$PATH" run_doctor_cmd --recover --dry-run 2>&1)" || own_rc=$?
    own_doc_rc=0
    own_doc_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_state_bin:$PATH" run_doctor_cmd --doctor 2>&1)" || own_doc_rc=$?
    if [[ -z "$own_owner" || $own_rc -ne 1 || $own_doc_rc -ne 1 ||
      "$own_out" != *"Cannot search or write $own_dir (owned by $own_owner) for $own_dir/lightxdm-gpg-agent-tty.desktop; fix permissions on $own_dir ($own_cmd) and re-run."* ||
      "$own_doc_out" != *"Helper dotfiles: FAIL ($own_dir is unsearchable (owned by $own_owner) — fix with: $own_cmd)"* ||
      "$own_doc_out" != *"Auto-start pause: FAIL ($own_lxdm is unsearchable (owned by $own_owner) — fix with: $own_lxdm_cmd)"* ||
      "$own_doc_out" != *"Dotfile record: FAIL ($doctor_state/lightxdm is unsearchable (owned by $own_owner) — fix permissions on $doctor_state/lightxdm)"* ]]; then
      own_report+=" [root-owned ~/.config/autostart, ~/.config/lightxdm and state directory: owner=$own_owner rc=$own_rc/$own_doc_rc out=$own_out doctor=$own_doc_out]"
    fi
    # lightXDM's own state directory keeps its permission remedy in --update too: only XDG_STATE_HOME and the
    # directories above it are pointed elsewhere.
    own_st_rc=0
    own_st_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_state_bin:$PATH" run_doctor_cmd --update --dry-run 2>&1)" || own_st_rc=$?
    if [[ -z "$own_owner" || $own_st_rc -ne 1 ||
      "$own_st_out" != *"=> Cannot search or write $doctor_state/lightxdm (owned by $own_owner) for $doctor_state/lightxdm/install-choices; fix permissions on $doctor_state/lightxdm and re-run."* ]]; then
      own_report+=" [root-owned state directory: owner=$own_owner rc=$own_st_rc out=$own_st_out]"
    fi
    rm -rf "$doctor_dir/bwrap_bin" "$doctor_dir/bwrap_state_bin" "$own_home"
  else
    skip "install.sh names the owner of a root-owned ~/.config/autostart and chowns it back, and keeps the permission remedy for a root-owned lightXDM state directory (needs bwrap, unprivileged user namespaces and an unsearchable /root)"
  fi
  # A system file the user cannot read (root's, so nobody's in bwrap), bound over ~/.bash_profile: --recover
  # --dry-run and --fix --dry-run name its owner and the chown that makes it readable, quoted for the space.
  own_src=""
  for own_try in /etc/shadow /etc/gshadow /etc/sudoers; do
    if [[ -f "$own_try" && ! -r "$own_try" ]]; then
      own_src="$own_try"
      break
    fi
  done
  if [[ -n "$own_src" ]] && command -v bwrap >/dev/null 2>&1 && bwrap --dev-bind / / true >/dev/null 2>&1; then
    own_home="$doctor_dir/home sp"
    own_bp="$own_home/.bash_profile"
    doctor_home="$own_home" reset_doctor_gnome_fixture
    mkdir -p "$doctor_dir/bwrap_bin"
    printf '#!/bin/bash\nexec bwrap --dev-bind / / --ro-bind %q %q /usr/bin/env "$@"\n' "$own_src" "$own_bp" >"$doctor_dir/bwrap_bin/env"
    chmod +x "$doctor_dir/bwrap_bin/env"
    own_bp_owner="$(bwrap --dev-bind / / --ro-bind "$own_src" "$own_bp" stat -c %U -- "$own_bp")" || own_bp_owner=""
    printf -v own_bp_cmd 'sudo chown testuser: -- %q && chmod u+r -- %q' "$own_bp" "$own_bp"
    own_bp_rc=0
    own_bp_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_bin:$PATH" run_doctor_cmd --recover --dry-run 2>&1)" || own_bp_rc=$?
    own_bp_fix_rc=0
    own_bp_fix_out="$(doctor_home="$own_home" PATH="$doctor_dir/bwrap_bin:$PATH" run_doctor_cmd --fix --dry-run 2>&1)" || own_bp_fix_rc=$?
    if [[ -z "$own_bp_owner" || $own_bp_rc -ne 1 || $own_bp_fix_rc -ne 1 ||
      "$own_bp_out" != *"Cannot read $own_bp (owned by $own_bp_owner) to preserve it; fix permissions on $own_bp ($own_bp_cmd) and re-run."* ||
      "$own_bp_fix_out" != *"ERROR: $own_bp is unreadable (owned by $own_bp_owner); fix permissions on $own_bp ($own_bp_cmd) before running --fix."* ]]; then
      own_report+=" [$own_src over ~/.bash_profile: owner=$own_bp_owner rc=$own_bp_rc/$own_bp_fix_rc recover=$own_bp_out fix=$own_bp_fix_out]"
    fi
    rm -rf "$doctor_dir/bwrap_bin" "$own_home"
  else
    skip "install.sh names the owner of a root-owned ~/.bash_profile and chowns it back (needs an unreadable /etc/shadow, /etc/gshadow or /etc/sudoers, bwrap and unprivileged user namespaces)"
  fi
  if [[ -z "$own_report" ]]; then
    pass "permission remedies name another owner, chown such a path back below a home the user owns, and never chown \$HOME, a path outside it or a symlink"
  else
    fail "permission remedies for paths another user owns:$own_report"
  fi
fi

# ---------------------------------------------------------------------------
# install.sh --doctor validates ~/.config/lightxdm user template and warns on unapplied edits
# ---------------------------------------------------------------------------
doc_user_tmpl_ok=1
doc_user_tmpl_report=""

# 1) Broken user template fails Session template with fallback hint even when active launcher is valid
reset_doctor_gnome_fixture
mkdir -p "$doctor_home/.config/lightxdm"
doc_user_tmpl="$doctor_home/.config/lightxdm/.wayland-session-gnome"
printf -v doc_tmpl_move 'mv -T --backup=numbered -- %q %q' "$doc_user_tmpl" "$doc_user_tmpl.broken"
printf '#!/usr/bin/env bash\nif broken; then\nexec /usr/bin/gnome-session\n' >"$doc_user_tmpl"
chmod 755 "$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"Invalid Bash syntax in $doc_user_tmpl"* ||
  "$doc_out" != *"To fall back to the bundled gnome template, move the user template aside"* ||
  "$doc_out" != *"$doc_tmpl_move)"* ||
  "$doc_out" != *"Doctor: FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" broken-syntax-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# Broken command in user template also fails Session template with fallback hint
printf '#!/usr/bin/env bash\nexec /usr/bin/missing-gnome-session\n' >"$doc_user_tmpl"
chmod 755 "$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"Missing command: /usr/bin/missing-gnome-session"* ||
  "$doc_out" != *"move the user template aside"* ||
  "$doc_out" != *"$doc_tmpl_move)"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" broken-cmd-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# 2) Valid user template differing from active launcher warns with update command
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$doc_user_tmpl"
printf '\n# unapplied user template edit\n' >>"$doc_user_tmpl"
chmod 755 "$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session template: WARN"* ||
  "$doc_out" != *"$doc_user_tmpl"* ||
  "$doc_out" != *"$doctor_home/.wayland-session"* ||
  ( "$doc_out" != *"--update"* && "$doc_out" != *"lightxdm-update"* ) ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" unapplied-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# 3) Matching user template and active launcher passes without Session template check or warning
cp "$doc_user_tmpl" "$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"Session template"* || "$doc_out" == *"WARN"* || "$doc_out" == *"FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" matching-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# 4) User-edited launcher differing from user template does not warn (since --update leaves edited launchers alone)
printf '\n# direct user edit to launcher\n' >>"$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" ||
  "$doc_out" == *"Session template"* || "$doc_out" == *"WARN"* || "$doc_out" == *"FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" edited-launcher-no-warn rc=$doc_rc out=[$doc_out];"
fi

# 5) Unchanged launcher recorded in installed-dotfiles behind a newer user template warns with update command
mkdir -p "$doctor_state/lightxdm"
doc_recorded_sum="$(sha256sum <"$doctor_home/.wayland-session")"
printf '%s  .wayland-session\n' "${doc_recorded_sum%% *}" >"$doctor_state/lightxdm/installed-dotfiles"
printf '\n# newer user template edit\n' >>"$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Session template: WARN"* ||
  "$doc_out" != *"$doc_user_tmpl"* ||
  "$doc_out" != *"$doctor_home/.wayland-session"* ||
  ( "$doc_out" != *"--update"* && "$doc_out" != *"lightxdm-update"* ) ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" recorded-unchanged-launcher-warn rc=$doc_rc out=[$doc_out];"
fi

# 6) User template symlinked to the active launcher itself fails Session template
ln -sf "$doctor_home/.wayland-session" "$doc_user_tmpl"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"The template for gnome is ~/.wayland-session itself: $doc_user_tmpl"* ||
  "$doc_out" != *"move the user template aside"* ||
  "$doc_out" != *"$doc_tmpl_move)"* ||
  "$doc_out" != *"Doctor: FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" self-linked-user-tmpl rc=$doc_rc out=[$doc_out];"
fi

# 7) Custom Wayland install without its user template resolves as Wayland (no shadow FAIL, no chmod -x advice, the hint copies the
# user's own ~/.wayland-session back)
reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/gnome-session-type.conf" "$doctor_home/.config/lightxdm/.wayland-session-sway" "$doctor_home/.config/lightxdm/.xinitrc-sway" "$doctor_home/.xinitrc"
cat >"$doctor_etc/pam.d/login" <<'EOF'
#%PAM-1.0
auth       include      system-local-login
auth       [default=ignore]   pam_gnome_keyring.so
session    include      system-local-login
session    optional   pam_gnome_keyring.so auto_start
EOF
sha256sum <"$doctor_etc/pam.d/login" | awk '{print $1}' >"$doctor_etc/lightxdm/pam-login-base"
printf 'de=sway\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf '#!/usr/bin/env bash\nexport DESKTOP_SESSION=sway\nexit 0\n' >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_resolved_sway="$(HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" xinitrc_template sway)"
# Another custom id (an X11 window manager the user may try next) must not inherit sway's ~/.wayland-session.
doc_resolved_dwm="$(HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" xinitrc_template dwm)"
if [[ "$doc_resolved_dwm" != "$REPO_ROOT/dotfiles/.xinitrc-dwm" ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" other-custom-id-under-wayland resolved=$doc_resolved_dwm;"
fi
printf -v doc_sway_copy 'install -Dm755 -- %q %q' "$doctor_home/.wayland-session" "$doctor_home/.config/lightxdm/.wayland-session-sway"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$doc_resolved_sway" != "$REPO_ROOT/dotfiles/.wayland-session-sway" ||
  $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *" for de=sway — run: $doc_sway_copy)"* ||
  "$doc_out" != *"Session launcher: ok ($doctor_home/.wayland-session, Wayland for de=sway)"* ||
  "$doc_out" == *"Wayland launcher shadow"* ||
  "$doc_out" == *"chmod -x ~/.wayland-session"* ||
  "$doc_out" != *"Doctor: FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-wayland-no-user-tmpl resolved=$doc_resolved_sway rc=$doc_rc out=[$doc_out];"
fi

# 7b) Beside the ~/.xinitrc of an earlier desktop the template's name is a guess (X11), but sway's session entry is a Wayland
# one: its executable ~/.wayland-session is the launcher, not a shadow. One that is not executable starts nothing.
# The user's own ~/.wayland-session is copied back; a bundled script there is another desktop's, so a new template is named.
cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$doctor_home/.xinitrc"
mkdir -p "$doctor_root/usr/share/wayland-sessions"
printf '%s\n' '[Desktop Entry]' 'Name=Sway' 'Exec=sway' 'Type=Application' >"$doctor_root/usr/share/wayland-sessions/sway.desktop"
doc_out="$(run_doctor_cmd --doctor 2>&1 || true)"
if [[ "$doc_out" != *"Session template: FAIL (missing $REPO_ROOT/dotfiles/.xinitrc-sway for de=sway — run: $doc_sway_copy)"* ||
  "$doc_out" != *"Session launcher: ok ($doctor_home/.wayland-session, Wayland for de=sway)"* ||
  "$doc_out" == *"Wayland launcher shadow"* || "$doc_out" == *"chmod -x ~/.wayland-session"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-wayland-own-launcher-old-xinitrc out=[$doc_out];"
fi
cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$doctor_home/.wayland-session"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$(HOME="$doctor_home" XDG_STATE_HOME="$doctor_state" xinitrc_template sway)" != "$REPO_ROOT/dotfiles/.xinitrc-sway" ||
  $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL (missing $REPO_ROOT/dotfiles/.xinitrc-sway for de=sway — run: $CMD_INSTALL --init-template --wayland --de sway)"* ||
  "$doc_out" != *"Session launcher: ok ($doctor_home/.wayland-session, Wayland for de=sway)"* ||
  "$doc_out" == *"Wayland launcher shadow"* || "$doc_out" == *"chmod -x ~/.wayland-session"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-wayland-no-user-tmpl-old-xinitrc rc=$doc_rc out=[$doc_out];"
fi
chmod 644 "$doctor_home/.wayland-session"
doc_out="$(run_doctor_cmd --doctor 2>&1 || true)"
if [[ "$doc_out" != *"--init-template --wayland --de sway"* || "$doc_out" != *"Session launcher: ok ($doctor_home/.xinitrc via startx for de=sway)"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-wayland-no-user-tmpl-old-xinitrc-disabled-launcher out=[$doc_out];"
fi
rm -f -- "$doctor_root/usr/share/wayland-sessions/sway.desktop"

# 8) Custom X11 install without its user template stays X11 (hint omits --wayland, shadow FAIL preserved when ~/.wayland-session is executable)
rm -f "$doctor_home/.wayland-session" "$doctor_home/.config/lightxdm/.wayland-session-dwm" "$doctor_home/.config/lightxdm/.xinitrc-dwm"
printf 'de=dwm\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$doctor_home/.xinitrc"
chmod 755 "$doctor_home/.xinitrc"
doc_resolved_dwm="$(HOME="$doctor_home" xinitrc_template dwm)"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$doc_resolved_dwm" != "$REPO_ROOT/dotfiles/.xinitrc-dwm" ||
  $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"--init-template --de dwm (add --wayland for a Wayland compositor))"* ||
  "$doc_out" != *"Session launcher: ok ($doctor_home/.xinitrc via startx for de=dwm)"* ||
  "$doc_out" == *"Wayland launcher shadow"* ||
  "$doc_out" != *"Doctor: FAIL"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-x11-no-user-tmpl resolved=$doc_resolved_dwm rc=$doc_rc out=[$doc_out];"
fi
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
doc_resolved_dwm_shadow="$(HOME="$doctor_home" xinitrc_template dwm)"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ "$doc_resolved_dwm_shadow" != "$REPO_ROOT/dotfiles/.xinitrc-dwm" ||
  $doc_rc -ne 1 || "$doc_out" != *"Session template: FAIL"* ||
  "$doc_out" != *"--init-template --de dwm"* ||
  "$doc_out" == *"--init-template --wayland"* ||
  "$doc_out" != *"Wayland launcher shadow: FAIL"* ||
  "$doc_out" != *"chmod -x ~/.wayland-session"* ]]; then
  doc_user_tmpl_ok=0
  doc_user_tmpl_report+=" custom-x11-shadow-no-user-tmpl resolved=$doc_resolved_dwm_shadow rc=$doc_rc out=[$doc_out];"
fi

# 9) The whole way after a custom desktop lost ~/.config/lightxdm: the command --doctor prints, run as printed, brings the
# template back, and --update keeps the user's line. In the last case ~/.xinitrc is an earlier desktop's and only the
# session entry says Wayland. LC_ALL=C makes %q write the last two paths as $'...'. The machine login has another owner,
# so --update needs no sudo.
doc_lost_bin="$doctor_dir/lost_bin"
mkdir -p "$doc_lost_bin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doc_lost_bin/openbox"
chmod 755 "$doc_lost_bin/openbox"
printf 'de=openbox\nno_packages=1\nkeyring=gnome\n' >"$doctor_state/lightxdm/install-choices"
printf '4242\n' >"$doctor_dir/other_owner"
for doc_lost_case in "own x11" "own wayland ı" "own entry ı"; do
  doc_lost_home="$doctor_dir/$doc_lost_case"
  doc_lost_start=.wayland-session doc_lost_init=(--init-template --wayland --de openbox)
  [[ "$doc_lost_case" != "own x11" ]] || doc_lost_start=.xinitrc doc_lost_init=(--init-template --de openbox)
  doc_lost_tmpl="$doc_lost_home/.config/lightxdm/$doc_lost_start-openbox"
  rm -f -- "$doctor_state/lightxdm/installed-dotfiles"
  mkdir -p "$doc_lost_home"
  doc_lost_run() {
    LC_ALL=C MACHINE_OWNER_FILE="$doctor_dir/other_owner" DOCTOR_PATH="$doc_lost_bin:$doctor_bin:/usr/bin:/bin" \
      doctor_home="$doc_lost_home" run_doctor_cmd "$@" 2>&1
  }
  doc_lost_log="$(doc_lost_run "${doc_lost_init[@]}")" || true
  sed -i 's/^exec .*/export MINE=1 # my own line\nexec openbox/' "$doc_lost_tmpl"
  doc_lost_log+="$(doc_lost_run --recover)" || true
  rm -r -- "$doc_lost_home/.config/lightxdm"
  if [[ "$doc_lost_case" == "own entry ı" ]]; then
    cp "$REPO_ROOT/dotfiles/.xinitrc-i3" "$doc_lost_home/.xinitrc"
    printf '%s\n' '[Desktop Entry]' 'Name=Openbox' 'Exec=openbox' 'Type=Application' >"$doctor_root/usr/share/wayland-sessions/openbox.desktop"
  fi
  doc_out="$(doc_lost_run --doctor)" || true
  doc_lost_cmd="${doc_out#*Session template: FAIL (missing * for de=openbox — run: }"
  doc_lost_cmd="${doc_lost_cmd%%$'\n'*}"
  doc_lost_cmd="${doc_lost_cmd%)}"
  # Only the expected command may run here.
  if [[ "$doc_lost_cmd" != "install -Dm755 -- "* || "$doc_out" == *"Wayland launcher shadow"* ]]; then
    doc_user_tmpl_ok=0
    doc_user_tmpl_report+=" lost-template-command $doc_lost_case log=[$doc_lost_log] out=[$doc_out];"
    continue
  fi
  doc_rc=0
  doc_lost_log="$(bash -c "$doc_lost_cmd" 2>&1)" || doc_rc=$?
  doc_out="$(doc_lost_run --doctor)" || true
  doc_lost_log+="$(doc_lost_run --update --non-interactive)" || doc_rc=$?
  if [[ $doc_rc -ne 0 || "$doc_out" == *"Session template"* || "$doc_out" != *"Session launcher: ok ($doc_lost_home/$doc_lost_start"* ]] ||
    ! grep -q '# my own line$' "$doc_lost_home/$doc_lost_start" || ! grep -q '# my own line$' "$doc_lost_tmpl"; then
    doc_user_tmpl_ok=0
    doc_user_tmpl_report+=" lost-template-way $doc_lost_case rc=$doc_rc log=[$doc_lost_log] out=[$doc_out];"
  fi
done
rm -f -- "$doctor_root/usr/share/wayland-sessions/openbox.desktop"

if [[ $doc_user_tmpl_ok -eq 1 ]]; then
  pass "install.sh --doctor validates ~/.config/lightxdm user template and warns when edits are not applied"
else
  fail "install.sh --doctor user template checks:$doc_user_tmpl_report"
fi

# ---------------------------------------------------------------------------
# install.sh --doctor warns on outdated unchanged bundled dotfiles and stays silent on up-to-date or user-edited files
# ---------------------------------------------------------------------------
doc_outdated_ok=1
doc_outdated_report=""

# 1) Up-to-date bundled dotfiles (~/.bash_profile, active launcher, GPG helper, autostart entry) give no Outdated dotfiles warning
reset_doctor_gnome_fixture
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
if [[ $doc_rc -ne 0 || "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"Outdated dotfiles"* || "$doc_out" == *"WARN"* ]]; then
  doc_outdated_ok=0
  doc_outdated_report+=" up-to-date-silent rc=$doc_rc out=[$doc_out];"
fi

# 2) User-edited (modified) dotfiles stay silent in both prose and --json
printf '\n# user custom bash_profile line\n' >>"$doctor_home/.bash_profile"
printf '\n# user custom wayland launcher line\n' >>"$doctor_home/.wayland-session"
printf '\n# user custom gpg helper line\n' >>"$doctor_home/.gpg-agent-gnome"
printf '\n# user custom desktop entry comment\n' >>"$doctor_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_js_mod="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_mod_dots.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_mod_dots.err" ||
  "$doc_out" != *"Doctor: PASS" || "$doc_out" == *"Outdated dotfiles"* || "$doc_out" == *"WARN"* ]] ||
  ! JSON_OUT="$doc_js_mod" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "pass", d
assert d["issues"] == 0 and d["warnings"] == 0, d
assert all(c["name"] != "Outdated dotfiles" for c in d["checks"]), d["checks"]
PY
then
  doc_outdated_ok=0
  doc_outdated_report+=" modified-silent rc=$doc_rc out=[$doc_out] js=[$doc_js_mod];"
fi

# 3) Unchanged older bundled ~/.bash_profile (matches-recorded) emits one Outdated dotfiles warning with update_cmd
reset_doctor_gnome_fixture
{
  cat "$REPO_ROOT/dotfiles/.bash_profile"
  printf '\n# older recorded bundled bash_profile version\n'
} >"$doctor_home/.bash_profile"
old_bp_sum="$(sha256sum <"$doctor_home/.bash_profile")"
printf '%s  .bash_profile\n' "${old_bp_sum%% *}" >"$doctor_state/lightxdm/installed-dotfiles"
# The hint names lightxdm-update only when this PATH has it; pin that form so the git-clone
# install.sh --update branch stays tested on a host without the AUR package.
doc_update_hint="install.sh --update)"
if PATH="$doctor_bin:/usr/bin:/bin" command -v lightxdm-update >/dev/null 2>&1; then
  doc_update_hint="lightxdm-update)"
fi
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
doc_js_bp="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_bp_outdated.err")" || doc_rc=$?
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_bp_outdated.err" ||
  "$doc_out" != *"Outdated dotfiles: WARN ($doctor_home/.bash_profile — "* ||
  "$doc_out" != *"$doc_update_hint"* ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]] ||
  ! JSON_OUT="$doc_js_bp" BP_PATH="$doctor_home/.bash_profile" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
assert d["healthy"] is True and d["status"] == "warn", d
assert d["issues"] == 0 and d["warnings"] == 1, d
outdated = [c for c in d["checks"] if c["name"] == "Outdated dotfiles"]
assert len(outdated) == 1, outdated
assert outdated[0]["status"] == "warn", outdated[0]
assert os.environ["BP_PATH"] in outdated[0]["detail"], outdated[0]
assert ("--update" in outdated[0]["detail"] or "lightxdm-update" in outdated[0]["detail"]), outdated[0]
PY
then
  doc_outdated_ok=0
  doc_outdated_report+=" recorded-old-bp rc=$doc_rc out=[$doc_out] js=[$doc_js_bp];"
fi

# 3b) Without a saved desktop --update cannot run, so the hint names a plain install instead
mv "$doctor_state/lightxdm/install-choices" "$doctor_state/lightxdm/install-choices.moved"
doc_rc=0
doc_out="$(run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
mv "$doctor_state/lightxdm/install-choices.moved" "$doctor_state/lightxdm/install-choices"
if [[ "$doc_out" != *"Outdated dotfiles: WARN ($doctor_home/.bash_profile — refresh with: "*"install.sh --no-packages --de <id>)"* ||
  "$doc_out" == *"Outdated dotfiles: WARN"*"--update)"* || "$doc_out" == *"Outdated dotfiles: WARN"*"lightxdm-update)"* ]]; then
  doc_outdated_ok=0
  doc_outdated_report+=" no-saved-de-hint rc=$doc_rc out=[$doc_out];"
fi

# 4) Multiple outdated bundled dotfiles (launcher, active GPG helper for plasma, autostart entry) emit one combined warning;
# lightxdm-update on PATH is named as update_cmd
reset_doctor_gnome_fixture
rm -f "$doctor_etc/lightxdm/gnome-session-type.conf"
printf 'de=plasma\nno_packages=1\n' >"$doctor_state/lightxdm/install-choices"
printf 'kwallet\n' >"$doctor_etc/lightxdm/pam-keyring"
cat >"$doctor_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       include      system-local-login
$PAM_KWALLET_AUTH
session    include      system-local-login
$PAM_KWALLET_SESSION
EOF
mkdir -p "$doctor_root/usr/lib" "$doctor_home/.config/autostart"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/lib/plasma-dbus-run-session-if-needed"
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_root/usr/bin/startplasma-wayland"
chmod +x "$doctor_root/usr/lib/plasma-dbus-run-session-if-needed" "$doctor_root/usr/bin/startplasma-wayland"
: >"$doctor_root/usr/lib/security/pam_kwallet5.so"
{
  cat "$REPO_ROOT/dotfiles/.wayland-session-plasma"
  printf '\n# older recorded bundled plasma launcher\n'
} >"$doctor_home/.wayland-session"
chmod 755 "$doctor_home/.wayland-session"
{
  cat "$REPO_ROOT/dotfiles/.gpg-agent-gnome"
  printf '\n# older recorded bundled kwallet gpg helper\n'
} >"$doctor_home/.gpg-agent-kwallet"
chmod 744 "$doctor_home/.gpg-agent-kwallet"
{
  cat "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop"
  printf '\n# older recorded bundled autostart entry\n'
} >"$doctor_home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
old_wl_sum="$(sha256sum <"$doctor_home/.wayland-session")"
old_gpg_sum="$(sha256sum <"$doctor_home/.gpg-agent-kwallet")"
old_autostart_sum="$(sha256sum <"$doctor_home/.config/autostart/lightxdm-gpg-agent-tty.desktop")"
cat >"$doctor_state/lightxdm/installed-dotfiles" <<EOF
${old_wl_sum%% *}  .wayland-session
${old_gpg_sum%% *}  .gpg-agent-kwallet
${old_autostart_sum%% *}  .config/autostart/lightxdm-gpg-agent-tty.desktop
EOF
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_bin/lightxdm-update"
chmod +x "$doctor_bin/lightxdm-update"
doc_rc=0
doc_js_multi="$(run_doctor_cmd --doctor --json 2>"$doctor_dir/doc_js_multi_outdated.err")" || doc_rc=$?
rm -f "$doctor_bin/lightxdm-update"
if [[ $doc_rc -ne 0 || -s "$doctor_dir/doc_js_multi_outdated.err" ]] ||
  ! JSON_OUT="$doc_js_multi" DOC_HOME="$doctor_home" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
h = os.environ["DOC_HOME"]
assert d["healthy"] is True and d["status"] == "warn", d
assert d["issues"] == 0 and d["warnings"] == 1, d
outdated = [c for c in d["checks"] if c["name"] == "Outdated dotfiles"]
assert len(outdated) == 1, outdated
detail = outdated[0]["detail"]
expected_paths = f"{h}/.wayland-session {h}/.gpg-agent-kwallet {h}/.config/autostart/lightxdm-gpg-agent-tty.desktop"
assert expected_paths in detail, detail
assert "lightxdm-update" in detail, detail
PY
then
  doc_outdated_ok=0
  doc_outdated_report+=" recorded-multi-plasma rc=$doc_rc js=[$doc_js_multi];"
fi

# 5) Unchanged older bundled ~/.bash_profile matching template-history.sha256 (matches-past-template, no installed-dotfiles) warns
doc_past_repo="$doctor_dir/past_repo"
rm -rf "$doc_past_repo"
mkdir -p "$doc_past_repo"
cp -- "$REPO_ROOT/install.sh" "$REPO_ROOT/enable-autologin.sh" "$doc_past_repo/"
cp -R -- "$REPO_ROOT/dotfiles" "$REPO_ROOT/lib" "$doc_past_repo/"
reset_doctor_gnome_fixture
{
  cat "$doc_past_repo/dotfiles/.bash_profile"
  printf '\n# historical lightXDM template version\n'
} >"$doctor_home/.bash_profile"
past_bp_sum="$(sha256sum <"$doctor_home/.bash_profile")"
printf '%s  dotfiles/.bash_profile\n' "${past_bp_sum%% *}" >>"$doc_past_repo/dotfiles/template-history.sha256"
rm -f "$doctor_state/lightxdm/installed-dotfiles"
# lightxdm-update on PATH, as on a host with the AUR package: the hint names it instead of install.sh --update
printf '#!/usr/bin/env bash\nexit 0\n' >"$doctor_bin/lightxdm-update"
chmod +x "$doctor_bin/lightxdm-update"
doc_rc=0
doc_out="$(
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY \
    HOME="$doctor_home" \
    USER="testuser" \
    XDG_STATE_HOME="$doctor_state" \
    SESSION_ROOT="$doctor_root" \
    LOGIN_FILE="$doctor_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$doctor_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$doctor_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$doctor_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$doctor_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$doctor_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$doctor_etc/getty@tty1.service.d" \
    DOCTOR_SUDO_LOG="$doctor_dir/sudo.log" \
    LOCALE_CONF="$LOCALE_CONF" \
    NVIDIA_DRM_MODESET="$NVIDIA_DRM_MODESET" \
    KERNEL_MODULES_DIR="$KERNEL_MODULES_DIR" \
    KBD_MODEL_MAP="$KBD_MODEL_MAP" \
    VCONSOLE_CONF=/nonexistent \
    X11_KEYBOARD_CONF=/nonexistent \
    KXKB_CONF=/nonexistent \
    GSETTINGS_BIN=/nonexistent \
    XFCE_KEYBOARD_CONF=/nonexistent \
    LXQT_KEYBOARD_CONF=/nonexistent \
    SWAY_CONF=/nonexistent \
    HYPRLAND_CONF=/nonexistent \
    PATH="$doctor_bin:/usr/bin:/bin" \
    bash "$doc_past_repo/install.sh" --doctor 2>&1
)" || doc_rc=$?
rm -rf "$doc_past_repo"
rm -f "$doctor_bin/lightxdm-update"
if [[ $doc_rc -ne 0 ||
  "$doc_out" != *"Outdated dotfiles: WARN ($doctor_home/.bash_profile — "* ||
  ( "$doc_out" != *"install.sh --update)"* && "$doc_out" != *"lightxdm-update)"* ) ||
  "$doc_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]]; then
  doc_outdated_ok=0
  doc_outdated_report+=" past-template-bp rc=$doc_rc out=[$doc_out];"
fi

if [[ $doc_outdated_ok -eq 1 ]]; then
  pass "install.sh --doctor warns when unchanged bundled dotfiles are outdated and stays silent when up-to-date or user-edited"
else
  fail "install.sh --doctor outdated bundled dotfiles:$doc_outdated_report"
fi

# ---------------------------------------------------------------------------
# tests/fixtures.sh unsets inherited XDG_RUNTIME_DIR so --recover/--fix rows cannot touch host state
# ---------------------------------------------------------------------------
rt_env_rc=0
# shellcheck disable=SC2016 # LIGHTXDM_FIXTURES and XDG_RUNTIME_DIR expand inside the child shell
rt_env_out="$(
  env XDG_RUNTIME_DIR="$TMP_DIR/rt_canary" LIGHTXDM_FIXTURES="$REPO_ROOT/tests/fixtures.sh" \
    bash -c 'source "$LIGHTXDM_FIXTURES"; printf "%s" "${XDG_RUNTIME_DIR-unset}"; harness_finished=1' 2>&1
)" || rt_env_rc=$?
if [[ $rt_env_rc -eq 0 && "$rt_env_out" == "unset" ]]; then
  pass "tests/fixtures.sh unsets inherited XDG_RUNTIME_DIR"
else
  fail "tests/fixtures.sh unsets inherited XDG_RUNTIME_DIR (rc=$rt_env_rc out=$rt_env_out)"
fi

# ---------------------------------------------------------------------------
# Inherited paths could reach host files and optimization could skip JSON assertions.
# ---------------------------------------------------------------------------
ov_env_rc=0
# shellcheck disable=SC2016 # LIGHTXDM_FIXTURES and override variables expand inside the child shell
ov_env_out="$(
  env \
    DOCTOR_RUNTIME_DIR="$TMP_DIR/doctor_rt_canary" \
    XSESSIONS_DIR="$TMP_DIR/xsessions_canary" \
    WAYLAND_SESSIONS_DIR="$TMP_DIR/wayland_sessions_canary" \
    USER_XSESSIONS_DIR="$TMP_DIR/user_xsessions_canary" \
    USER_WAYLAND_SESSIONS_DIR="$TMP_DIR/user_wayland_sessions_canary" \
    TARGET_HOME="$TMP_DIR/target_home_canary" \
    PYTHONOPTIMIZE=1 \
    LIGHTXDM_FIXTURES="$REPO_ROOT/tests/fixtures.sh" \
    bash -c '
      set -euo pipefail
      source "$LIGHTXDM_FIXTURES"
      printf "%s|%s|%s|%s|%s|%s|%s" \
        "${PYTHONOPTIMIZE-unset}" \
        "${TARGET_HOME-unset}" \
        "${DOCTOR_RUNTIME_DIR-unset}" \
        "${XSESSIONS_DIR-unset}" \
        "${WAYLAND_SESSIONS_DIR-unset}" \
        "${USER_XSESSIONS_DIR-unset}" \
        "${USER_WAYLAND_SESSIONS_DIR-unset}"
      harness_finished=1
    ' 2>&1
)" || ov_env_rc=$?
if [[ $ov_env_rc -eq 0 && "$ov_env_out" == "unset|unset|unset|unset|unset|unset|unset" ]]; then
  pass "tests/fixtures.sh unsets inherited path overrides and PYTHONOPTIMIZE"
else
  fail "tests/fixtures.sh unsets inherited path overrides and PYTHONOPTIMIZE (rc=$ov_env_rc out=$ov_env_out)"
fi

# ---------------------------------------------------------------------------
# tests/fixtures.sh stops where Bash would find the host's sudo instead of the stand-in. A colon hides it like noexec does.
# ---------------------------------------------------------------------------
mkdir -p "$TMP_DIR/no:stand-ins"
standin_rc=0
# shellcheck disable=SC2016 # LIGHTXDM_FIXTURES expands inside the child shell
standin_out="$(env TMPDIR="$TMP_DIR/no:stand-ins" LIGHTXDM_FIXTURES="$REPO_ROOT/tests/fixtures.sh" \
  bash -c 'source "$LIGHTXDM_FIXTURES"; echo sourced' 2>&1)" || standin_rc=$?
if [[ $standin_rc -eq 1 && "$standin_out" == "The tests cannot run their stand-ins in $TMP_DIR/no:stand-ins/"*"Set TMPDIR to "* &&
  "$standin_out" != *sourced* && -z "$(ls -A "$TMP_DIR/no:stand-ins")" ]]; then
  pass "tests/fixtures.sh stops where its stand-ins cannot run"
else
  fail "tests/fixtures.sh stops where its stand-ins cannot run (rc=$standin_rc out=$standin_out)"
fi

# ---------------------------------------------------------------------------
# tests/fixtures.sh fails a run that ends before finish_harness, whatever status it ended with
# ---------------------------------------------------------------------------
for early_exit in 0 3; do
  early_rc=0
  # shellcheck disable=SC2016 # LIGHTXDM_FIXTURES, TMP_DIR and EARLY_EXIT expand inside the child shell
  early_out="$(
    env EARLY_EXIT="$early_exit" LIGHTXDM_FIXTURES="$REPO_ROOT/tests/fixtures.sh" \
      bash -c 'source "$LIGHTXDM_FIXTURES"; printf "%s\n" "$TMP_DIR"; exit "$EARLY_EXIT"' 2>&1
  )" || early_rc=$?
  early_tmp="${early_out%%$'\n'*}"
  if [[ $early_rc -eq $((early_exit == 0 ? 1 : early_exit)) && "$early_tmp" == /* && ! -e "$early_tmp" &&
    "$early_out" == *$'\n'"The test run ended before its summary (exit status $early_exit)" ]]; then
    pass "tests/fixtures.sh fails a run that ends with exit $early_exit before its summary"
  else
    fail "tests/fixtures.sh fails a run that ends with exit $early_exit before its summary (rc=$early_rc out=$early_out)"
  fi
done

# ---------------------------------------------------------------------------
# Runtime launch counter ($XDG_RUNTIME_DIR/lightxdm-startx-attempts) in --doctor, --recover, and --fix
# ---------------------------------------------------------------------------
rt_diag_dir="$doctor_dir/runtime_attempts"
rt_diag_valid="$rt_diag_dir/runtime_700"
rt_diag_badmode="$rt_diag_dir/runtime_badmode"
rt_diag_sym_parent_real="$rt_diag_dir/parent_real"
rt_diag_sym_parent="$rt_diag_dir/parent_link"
rt_diag_sym_rt="$rt_diag_dir/runtime_link"
rt_diag_sym_target_dir="$rt_diag_dir/runtime_sym_target"
rt_diag_dangling_dir="$rt_diag_dir/runtime_dangling"
rt_diag_dir_target="$rt_diag_dir/runtime_dir_target"
rt_diag_report=""

rm -rf "$rt_diag_dir"
mkdir -p "$rt_diag_sym_parent_real" "$rt_diag_dir/target_store"
mkdir -m 700 "$rt_diag_valid" "$rt_diag_badmode" "$rt_diag_sym_parent_real/runtime" \
  "$rt_diag_sym_target_dir" "$rt_diag_dangling_dir" "$rt_diag_dir_target"
ln -s "$rt_diag_sym_parent_real" "$rt_diag_sym_parent"
ln -s "$rt_diag_valid" "$rt_diag_sym_rt"
printf -v rt_diag_now '%(%s)T' -1

# 1) Recent timestamps only in valid mode-700 XDG_RUNTIME_DIR warn in --doctor and --doctor --json
reset_doctor_gnome_fixture
printf '%s\n%s\n%s\n' "$((rt_diag_now - 600))" "$((rt_diag_now - 4))" "$rt_diag_now" >"$rt_diag_valid/lightxdm-startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --doctor 2>&1)" || rt_rc=$?
rt_js_rc=0
rt_js_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --doctor --json 2>"$rt_diag_dir/doc.err")" || rt_js_rc=$?
if [[ $rt_rc -ne 0 || $rt_js_rc -ne 0 || -s "$rt_diag_dir/doc.err" || -e "$doctor_dir/sudo.log" ||
  "$rt_out" != *"Auto-start status: WARN (2 launch attempt(s) in last 30s"* ||
  "$rt_out" != *"Doctor: PASS (0 issue(s), 1 warning(s))"* ]] ||
  ! JSON_OUT="$rt_js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert d["healthy"] is True and d["issues"] == 0 and d["warnings"] == 1, d
assert checks["Auto-start status"]["status"] == "warn", checks
assert "2 launch attempt(s) in last 30s" in checks["Auto-start status"]["detail"], checks
PY
then
  rt_diag_report+=" [doctor-runtime-only rc=$rt_rc/$rt_js_rc out=$rt_out js=$rt_js_out]"
fi

# 2) Combined persistent + runtime timestamps (with trailing slash on XDG_RUNTIME_DIR)
printf '%s\n%s\n' "$((rt_diag_now - 120))" "$((rt_diag_now - 1))" >"$doctor_state/lightxdm/startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid/" run_doctor_cmd --doctor 2>&1)" || rt_rc=$?
rt_js_rc=0
rt_js_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid/" run_doctor_cmd --doctor --json 2>"$rt_diag_dir/doc_comb.err")" || rt_js_rc=$?
if [[ $rt_rc -ne 0 || $rt_js_rc -ne 0 || -s "$rt_diag_dir/doc_comb.err" ||
  "$rt_out" != *"Auto-start status: WARN (3 launch attempt(s) in last 30s"* ]] ||
  ! JSON_OUT="$rt_js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert checks["Auto-start status"]["status"] == "warn", checks
assert "3 launch attempt(s) in last 30s" in checks["Auto-start status"]["detail"], checks
PY
then
  rt_diag_report+=" [doctor-combined rc=$rt_rc/$rt_js_rc out=$rt_out js=$rt_js_out]"
fi

# 3) --recover --dry-run previews clearing the runtime file, and live --recover removes it
rm -f "$doctor_state/lightxdm/startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --recover --dry-run 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -f "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Clear crash-loop attempt counter: $rt_diag_valid/lightxdm-startx-attempts"* ]]; then
  rt_diag_report+=" [recover-dry rc=$rt_rc out=$rt_out]"
fi
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --recover 2>&1)" || rt_rc=$?
rt_doc_rc=0
rt_doc_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --doctor 2>&1)" || rt_doc_rc=$?
if [[ $rt_rc -ne 0 || $rt_doc_rc -ne 0 || -e "$doctor_dir/sudo.log" || -e "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_doc_out" != *"Auto-start status: ok (not paused)"* || "$rt_doc_out" != *"Doctor: PASS" ]]; then
  rt_diag_report+=" [recover-live rc=$rt_rc/$rt_doc_rc out=$rt_out doc=$rt_doc_out]"
fi

# 4) --fix --dry-run previews and live --fix removes runtime-only recent counter without overwriting valid user edits
reset_doctor_gnome_fixture
printf '# user custom comment\n' >>"$doctor_home/.wayland-session"
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 3))" "$rt_diag_now" >"$rt_diag_valid/lightxdm-startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --fix --dry-run 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -f "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Fix plan for de=gnome"* ||
  "$rt_out" != *"Clear crash-loop attempt counter: $rt_diag_valid/lightxdm-startx-attempts"* ]]; then
  rt_diag_report+=" [fix-runtime-only-dry rc=$rt_rc out=$rt_out]"
fi
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --fix 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || -e "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Auto-start status: ok (not paused)"* || "$rt_out" != *"Doctor: PASS" ]] ||
  ! grep -Fq '# user custom comment' "$doctor_home/.wayland-session"; then
  rt_diag_report+=" [fix-runtime-only-live rc=$rt_rc out=$rt_out]"
fi

# 5) --fix with pause marker + runtime-only counter previews and clears both
reset_doctor_gnome_fixture
: >"$doctor_home/.config/lightxdm/no-autostart"
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 3))" "$rt_diag_now" >"$rt_diag_valid/lightxdm-startx-attempts"
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --fix --dry-run 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || ! -e "$doctor_home/.config/lightxdm/no-autostart" ||
  ! -f "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Remove auto-start pause marker: $doctor_home/.config/lightxdm/no-autostart"* ||
  "$rt_out" != *"Clear crash-loop attempt counter: $rt_diag_valid/lightxdm-startx-attempts"* ]]; then
  rt_diag_report+=" [fix-paused-dry rc=$rt_rc out=$rt_out]"
fi
rt_rc=0
rt_out="$(DOCTOR_RUNTIME_DIR="$rt_diag_valid" run_doctor_cmd --fix 2>&1)" || rt_rc=$?
if [[ $rt_rc -ne 0 || -e "$doctor_dir/sudo.log" || -e "$doctor_home/.config/lightxdm/no-autostart" ||
  -e "$rt_diag_valid/lightxdm-startx-attempts" ||
  "$rt_out" != *"Auto-start status: ok (not paused)"* || "$rt_out" != *"Doctor: PASS" ]]; then
  rt_diag_report+=" [fix-paused-live rc=$rt_rc out=$rt_out]"
fi

# 6) Unsafe runtime directories and targets are ignored without error or deletion across --doctor, --recover, and --fix
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_valid/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_badmode/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_sym_parent_real/runtime/lightxdm-startx-attempts"
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_dir/target_store/attempts"
ln -s "$rt_diag_dir/target_store/attempts" "$rt_diag_sym_target_dir/lightxdm-startx-attempts"
ln -s "$rt_diag_dir/missing_attempts" "$rt_diag_dangling_dir/lightxdm-startx-attempts"
mkdir -p "$rt_diag_dir_target/lightxdm-startx-attempts"

check_rt_diag_unsafe() {
  local label="$1" rt_val="$2" keep_path="${3:-}"
  local doc_rc=0 doc_out doc_js_rc=0 doc_js_out
  local rec_dry_rc=0 rec_dry_out rec_rc=0 rec_out
  local fix_dry_rc=0 fix_dry_out fix_rc=0 fix_out
  if [[ -n "$keep_path" && -f "$keep_path" && ! -L "$keep_path" ]]; then
    printf -v rt_diag_now '%(%s)T' -1
    printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$keep_path"
  fi
  reset_doctor_gnome_fixture
  doc_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --doctor 2>&1)" || doc_rc=$?
  doc_js_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --doctor --json 2>"$rt_diag_dir/unsafe_doc.err")" || doc_js_rc=$?
  rec_dry_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --recover --dry-run 2>&1)" || rec_dry_rc=$?
  rec_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --recover 2>&1)" || rec_rc=$?
  fix_dry_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --fix --dry-run 2>&1)" || fix_dry_rc=$?
  fix_out="$(DOCTOR_RUNTIME_DIR="$rt_val" run_doctor_cmd --fix 2>&1)" || fix_rc=$?
  if [[ $doc_rc -ne 0 || $doc_js_rc -ne 0 || -s "$rt_diag_dir/unsafe_doc.err" ||
    $rec_dry_rc -ne 0 || $rec_rc -ne 0 || $fix_dry_rc -ne 0 || $fix_rc -ne 0 ||
    -e "$doctor_dir/sudo.log" ||
    "$doc_out" != *"Auto-start status: ok (not paused)"* || "$doc_out" != *"Doctor: PASS" ||
    "$rec_dry_out" == *"Clear crash-loop attempt counter:"* ||
    "$fix_dry_out" != *"Nothing to fix for de=gnome (dry run); what --fix does not repair is listed by: $CMD_INSTALL --doctor"* ||
    "$fix_out" != *"Auto-start status: ok (not paused)"* || "$fix_out" != *"Doctor: PASS" ]] ||
    ! JSON_OUT="$doc_js_out" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
d = json.loads(os.environ["JSON_OUT"])
checks = {c["name"]: c for c in d["checks"]}
assert d["healthy"] is True and d["issues"] == 0 and d["warnings"] == 0, d
assert checks["Auto-start status"]["status"] == "ok", checks
PY
  then
    rt_diag_report+=" [unsafe-$label rc=$doc_rc/$doc_js_rc/$rec_dry_rc/$rec_rc/$fix_dry_rc/$fix_rc doc=$doc_out rec=$rec_dry_out/$rec_out fix=$fix_dry_out/$fix_out]"
  fi
  if [[ -n "$keep_path" && ! ( -e "$keep_path" || -L "$keep_path" ) ]]; then
    rt_diag_report+=" [unsafe-$label deleted $keep_path]"
  fi
}

for rt_diag_mode in 755 777 750 1700; do
  chmod "$rt_diag_mode" "$rt_diag_badmode"
  check_rt_diag_unsafe "mode-$rt_diag_mode" "$rt_diag_badmode" "$rt_diag_badmode/lightxdm-startx-attempts"
done
chmod 700 "$rt_diag_badmode"
check_rt_diag_unsafe "symlink-dir" "$rt_diag_sym_rt" "$rt_diag_valid/lightxdm-startx-attempts"
check_rt_diag_unsafe "symlink-dir-slash" "$rt_diag_sym_rt/" "$rt_diag_valid/lightxdm-startx-attempts"
check_rt_diag_unsafe "symlink-ancestor" "$rt_diag_sym_parent/runtime" "$rt_diag_sym_parent_real/runtime/lightxdm-startx-attempts"
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_dir/target_store/attempts"
check_rt_diag_unsafe "symlink-target" "$rt_diag_sym_target_dir" "$rt_diag_sym_target_dir/lightxdm-startx-attempts"
check_rt_diag_unsafe "dangling-target" "$rt_diag_dangling_dir" "$rt_diag_dangling_dir/lightxdm-startx-attempts"
check_rt_diag_unsafe "dir-target" "$rt_diag_dir_target" "$rt_diag_dir_target/lightxdm-startx-attempts"
check_rt_diag_unsafe "relative-path" "relative_runtime_dir" ""
mkdir -m 700 "$rt_diag_valid"$'\n'"extra"
printf -v rt_diag_now '%(%s)T' -1
printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_valid"$'\n'"extra/lightxdm-startx-attempts"
check_rt_diag_unsafe "newline-path" "$rt_diag_valid"$'\n'"extra" "$rt_diag_valid"$'\n'"extra/lightxdm-startx-attempts"
if [[ $EUID -eq 0 ]]; then
  rt_diag_other="$rt_diag_dir/runtime_other_owner"
  mkdir -m 700 "$rt_diag_other"
  printf '%s\n%s\n' "$((rt_diag_now - 2))" "$rt_diag_now" >"$rt_diag_other/lightxdm-startx-attempts"
  chown 65534:65534 "$rt_diag_other"
  check_rt_diag_unsafe "wrong-owner-root" "$rt_diag_other" "$rt_diag_other/lightxdm-startx-attempts"
else
  for rt_diag_foreign in /root /tmp /usr; do
    if [[ -d "$rt_diag_foreign" && ! -O "$rt_diag_foreign" ]]; then
      check_rt_diag_unsafe "foreign-$rt_diag_foreign" "$rt_diag_foreign" ""
    fi
  done
fi
rm -rf "$rt_diag_dir"

if [[ -z "$rt_diag_report" ]]; then
  pass "install.sh --doctor, --recover, and --fix handle safe mode-700 XDG_RUNTIME_DIR launch counters and ignore unsafe runtime paths"
else
  fail "install.sh runtime launch counter diagnostics/recovery:$rt_diag_report"
fi
