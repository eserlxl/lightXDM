#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# PAM keyring rules on stock and previously configured login stacks.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Case 6: configure_pam appends KWallet lines once on stock Arch login and is idempotent
write_stock_login
configure_pam "plasma" 2>/dev/null
first_run="$(cat "$LOGIN_FILE")"
configure_pam "plasma" 2>/dev/null
second_run="$(cat "$LOGIN_FILE")"
if [[ "$first_run" == "$second_run" ]] &&
  grep -Eq '^auth[[:space:]]+\[default=ignore\][[:space:]]+pam_kwallet5\.so$' "$LOGIN_FILE" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_kwallet5\.so force_run$' "$LOGIN_FILE" &&
  [[ "$(grep -c 'pam_kwallet5\.so' "$LOGIN_FILE")" -eq 2 ]] &&
  [[ "$(grep -c 'system-local-login' "$LOGIN_FILE")" -eq 4 ]] &&
  [[ ! -e "${LOGIN_FILE}.orig" && ! -e "${LOGIN_FILE}.rej" ]]; then
  pass "configure_pam configures KWallet idempotently on stock Arch login"
else
  fail "configure_pam KWallet (content=$second_run)"
fi

# Case 7: configure_pam appends GNOME Keyring lines (no auto_start on auth) idempotently
write_stock_login
configure_pam "gnome" 2>/dev/null
first_run="$(cat "$LOGIN_FILE")"
configure_pam "gnome" 2>/dev/null
second_run="$(cat "$LOGIN_FILE")"
if [[ "$first_run" == "$second_run" ]] &&
  grep -Eq '^auth[[:space:]]+\[default=ignore\][[:space:]]+pam_gnome_keyring\.so$' "$LOGIN_FILE" &&
  grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so auto_start$' "$LOGIN_FILE" &&
  [[ "$(grep -c 'pam_gnome_keyring\.so' "$LOGIN_FILE")" -eq 2 ]] &&
  [[ "$(grep -c 'system-local-login' "$LOGIN_FILE")" -eq 4 ]] &&
  [[ ! -e "${LOGIN_FILE}.orig" && ! -e "${LOGIN_FILE}.rej" ]]; then
  pass "configure_pam configures GNOME Keyring idempotently on stock Arch login"
else
  fail "configure_pam GNOME Keyring (content=$second_run)"
fi

# Both KWallet rules exist, but a switch still needs the backup to identify the GNOME rules to remove.
cp -- "$LOGIN_FILE" "$TMP_DIR/pam-before-read-error"
printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$TMP_DIR/pam-before-read-error"
for pam_failed_read in read_pam_backup_file check_login_pam_auth pam_lines_to_remove pam_lines_to_add legacy_pam_backup_candidate; do
  for pam_preview in 0 1; do
    pam_read_backup="${LOGIN_FILE}.lightxdm.bak"
    if [[ "$pam_failed_read" == pam_lines_to_add || "$pam_failed_read" == legacy_pam_backup_candidate ]]; then
      rm -f -- "$pam_read_backup"
      pam_read_backup="${LOGIN_FILE}.lightxde.bak.1"
      write_stock_login "$pam_read_backup"
    fi
    cp -- "$TMP_DIR/pam-before-read-error" "$LOGIN_FILE"
    printf 'gnome\n' >"$PAM_KEYRING_STATE"
    status=0
    output="$(
      # shellcheck disable=SC2317,SC2329  # configure_pam calls these readers indirectly
      if [[ "$pam_failed_read" == read_pam_backup_file ]]; then
        read_pam_backup_file() { return 1; }
      else
        read_pam_file() {
          [[ ${FUNCNAME[1]} != "$pam_failed_read" ]] || return 1
          cat -- "$1"
        }
      fi
      configure_pam plasma "$pam_preview" 2>&1
    )" || status=$?
    if [[ $status -ne 0 && -f "$pam_read_backup" && "$output" != *"already exists"* && "$output" != *"already configured"* ]] &&
      cmp -s -- "$LOGIN_FILE" "$TMP_DIR/pam-before-read-error" && cmp -s -- "$PAM_KEYRING_STATE" <(printf 'gnome\n'); then
      pass "configure_pam preserves the login stack and backend on a read error in $pam_failed_read (preview=$pam_preview)"
    else
      fail "configure_pam $pam_failed_read read error (preview=$pam_preview, status=$status, output=$output)"
    fi
  done
done
rm -f -- "${LOGIN_FILE}.lightxde.bak.1"

# Case 8: configure_pam appends GNOME Keyring lines for non-Plasma desktops
for non_plasma_de in xfce lxqt lxde mate cinnamon budgie i3 dwm; do
  write_stock_login
  configure_pam "$non_plasma_de" 2>/dev/null
  first_run="$(cat "$LOGIN_FILE")"
  configure_pam "$non_plasma_de" 2>/dev/null
  second_run="$(cat "$LOGIN_FILE")"
  if [[ "$first_run" == "$second_run" ]] &&
    grep -Eq '^auth[[:space:]]+\[default=ignore\][[:space:]]+pam_gnome_keyring\.so$' "$LOGIN_FILE" &&
    grep -Eq '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so auto_start$' "$LOGIN_FILE" &&
    [[ "$(grep -c 'pam_gnome_keyring\.so' "$LOGIN_FILE")" -eq 2 ]] &&
    ! grep -q 'pam_kwallet5\.so' "$LOGIN_FILE"; then
    pass "configure_pam configures GNOME Keyring idempotently for $non_plasma_de"
  else
    fail "configure_pam GNOME Keyring for $non_plasma_de (content=$second_run)"
  fi
done

# Case 8b: configure_pam replaces lightXDM-added keyring lines when switching desktops and keeps pre-install backup lines
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
configure_pam "xfce" 2>/dev/null
switch_to_plasma_log="$(configure_pam "plasma" 2>&1)"
plasma_after_switch="$(cat "$LOGIN_FILE")"
configure_pam "plasma" 2>/dev/null
plasma_rerun_after_switch="$(cat "$LOGIN_FILE")"
if [[ "$plasma_after_switch" == "$plasma_rerun_after_switch" &&
  "$switch_to_plasma_log" == *"pam_gnome_keyring.so"* ]] &&
  grep -Fxq -- "$PAM_KWALLET_AUTH" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_KWALLET_SESSION" "$LOGIN_FILE" &&
  ! grep -q 'pam_gnome_keyring\.so' "$LOGIN_FILE"; then
  pass "configure_pam xfce then plasma leaves only KWallet lines and is idempotent on rerun"
else
  fail "configure_pam xfce then plasma (content=$plasma_rerun_after_switch, log=$switch_to_plasma_log)"
fi

rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
configure_pam "plasma" 2>/dev/null
switch_to_xfce_log="$(configure_pam "xfce" 2>&1)"
xfce_after_switch="$(cat "$LOGIN_FILE")"
configure_pam "xfce" 2>/dev/null
xfce_rerun_after_switch="$(cat "$LOGIN_FILE")"
if [[ "$xfce_after_switch" == "$xfce_rerun_after_switch" &&
  "$switch_to_xfce_log" == *"pam_kwallet5.so"* ]] &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$LOGIN_FILE" &&
  ! grep -q 'pam_kwallet5\.so' "$LOGIN_FILE"; then
  pass "configure_pam plasma then xfce leaves only GNOME Keyring lines and is idempotent on rerun"
else
  fail "configure_pam plasma then xfce (content=$xfce_rerun_after_switch, log=$switch_to_xfce_log)"
fi

rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$LOGIN_FILE"
configure_pam "xfce" 2>/dev/null
configure_pam "plasma" 2>/dev/null
preexisting_switch_content="$(cat "$LOGIN_FILE")"
if grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$LOGIN_FILE" &&
  ! grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_KWALLET_AUTH" "$LOGIN_FILE" &&
  grep -Fxq -- "$PAM_KWALLET_SESSION" "$LOGIN_FILE"; then
  pass "configure_pam keeps a pam_gnome_keyring.so line already in the backup when switching to plasma"
else
  fail "configure_pam pre-existing pam_gnome_keyring.so on switch to plasma (content=$preexisting_switch_content)"
fi

# Case 8b1: lightXDM's keyring lines never decide a login, and the optional auth line older releases wrote is replaced
kd_dir="$TMP_DIR/pam_keyring_decides"
mkdir -p "$kd_dir/home"
kd_stack='auth       sufficient   pam_unix.so
account    required     pam_permit.so
session    required     pam_permit.so'
kd_configure() {
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$kd_dir/login" PAM_KEYRING_STATE="$kd_dir/pam-keyring" \
    bash -c 'source "$1/install.sh" && UPDATE_RUN="$4" && configure_pam "$2" "$3"' _ "$REPO_ROOT" "$1" "${2:-0}" "${3:-0}" 2>&1
}
for kd_de in xfce plasma; do
  if [[ "$kd_de" == plasma ]]; then
    kd_module=pam_kwallet5.so kd_session='session    optional   pam_kwallet5.so force_run'
  else
    kd_module=pam_gnome_keyring.so kd_session='session    optional   pam_gnome_keyring.so auto_start'
  fi
  kd_new="auth       [default=ignore]   $kd_module"
  kd_old="auth       optional   $kd_module"

  # Install and uninstall, with and without a final newline in the user's file
  kd_report=""
  kd_uninstall_report=""
  for kd_end in $'\n' ''; do
    rm -f -- "$kd_dir"/login*
    printf '%s%s' "$kd_stack" "$kd_end" >"$kd_dir/login"
    cp -- "$kd_dir/login" "$kd_dir/original"
    kd_out="$(kd_configure "$kd_de")" || kd_report+=" [configure_pam failed: $kd_out]"
    cmp -s -- "$kd_dir/login" <(printf '%s\n' "$kd_stack" "$kd_new" "$kd_session") ||
      kd_report+=" [final newline=${#kd_end}: $(cat -- "$kd_dir/login")]"
    if [[ $can_unshare -eq 1 ]]; then
      for kd_auth in "$kd_new" "$kd_old"; do
        printf '%s\n' "$kd_stack" "$kd_auth" "$kd_session" >"$kd_dir/login"
        cp -- "$kd_dir/original" "$kd_dir/login.lightxdm.bak"
        kd_out="$(env -u SUDO_USER TARGET_HOME="$kd_dir/home" LOGIN_FILE="$kd_dir/login" OVERRIDE_DIR="$kd_dir/getty.d" \
          POLKIT_RULE="$kd_dir/polkit.rules" DM_STATE_FILE="$kd_dir/dm" GNOME_SESSION_TYPE_DEST="$kd_dir/gnome-session-type.conf" \
          unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)" || kd_uninstall_report+=" [uninstall failed: $kd_out]"
        cmp -s -- "$kd_dir/login" "$kd_dir/original" ||
          kd_uninstall_report+=" [final newline=${#kd_end}, '$kd_auth': $(cat -- "$kd_dir/login")]"
      done
    fi
  done
  if [[ -z "$kd_report" ]]; then
    pass "configure_pam $kd_de adds a $kd_module auth line whose answer is ignored to a file with only a sufficient rule"
  else
    fail "configure_pam $kd_de ignored auth line:$kd_report"
  fi
  if [[ $can_unshare -eq 0 ]]; then
    skip "uninstall.sh removes the current and the older $kd_module auth line (unshare -r unavailable)"
  elif [[ -z "$kd_uninstall_report" ]]; then
    pass "uninstall.sh removes the current and the older $kd_module auth line and gives the original bytes back"
  else
    fail "uninstall.sh $kd_module auth lines:$kd_uninstall_report"
  fi

  # A reinstall and --update replace the older line once, as the preview says
  kd_report=""
  for kd_update in 0 1; do
    printf '%s\n' "$kd_stack" >"$kd_dir/login.lightxdm.bak"
    printf '%s\n' "$kd_stack" "$kd_old" "$kd_session" >"$kd_dir/login"
    kd_out="$(kd_configure "$kd_de" 1 "$kd_update")" || kd_report+=" [preview failed]"
    grep -Fxq -- "  remove: $kd_old" <<<"$kd_out" && grep -Fxq -- "$kd_new" <<<"$kd_out" ||
      kd_report+=" [update=$kd_update preview: $kd_out]"
    for kd_pass in first second; do
      kd_out="$(kd_configure "$kd_de" 0 "$kd_update")" || kd_report+=" [$kd_pass run failed: $kd_out]"
      cmp -s -- "$kd_dir/login" <(printf '%s\n' "$kd_stack" "$kd_session" "$kd_new") ||
        kd_report+=" [update=$kd_update $kd_pass run: $(cat -- "$kd_dir/login")]"
    done
  done
  if [[ -z "$kd_report" ]]; then
    pass "a reinstall and --update replace the older optional $kd_module auth line with the current one, once"
  else
    fail "older optional $kd_module auth line:$kd_report"
  fi
done

# A keyring module is not an authentication rule under any control, so a file with nothing else is refused
kd_report=""
for kd_module in pam_gnome_keyring.so pam_kwallet5.so; do
  for kd_control in '[default=ignore]' optional required sufficient '[success=done default=ignore]'; do
    rm -f -- "$kd_dir"/login*
    printf 'auth       %s   %s\naccount    required     pam_permit.so\n' "$kd_control" "$kd_module" >"$kd_dir/login"
    cp -- "$kd_dir/login" "$kd_dir/original"
    kd_rc=0
    kd_out="$(kd_configure xfce)" || kd_rc=$?
    [[ $kd_rc -ne 0 && "$kd_out" == *"is missing an active authentication rule"* ]] && cmp -s -- "$kd_dir/login" "$kd_dir/original" ||
      kd_report+=" [$kd_control $kd_module: rc=$kd_rc, $kd_out]"
  done
done
if [[ -z "$kd_report" ]]; then
  pass "configure_pam refuses a file whose only authentication rule is a keyring line, whatever its control"
else
  fail "configure_pam keyring-only authentication:$kd_report"
fi

# The PAM library's own verdict. pam_deny.so stands for pam_unix.so after a wrong password and pam_permit.so for a
# keyring module that reports success anyway; 6 is PAM_PERM_DENIED (no rule decided) and 0 is PAM_SUCCESS.
kd_pam_auth() {
  python3 -B - "$1" <<'EOF'
import ctypes
import sys

try:
    pam = ctypes.CDLL("libpam.so.0")
    start = pam.pam_start_confdir
except (OSError, AttributeError):
    sys.exit(77)
handle = ctypes.c_void_p()
no_conversation = (ctypes.c_void_p * 2)()
if start(b"login", b"nobody", no_conversation, sys.argv[1].encode(), ctypes.byref(handle)) != 0:
    sys.exit("pam_start_confdir failed")
result = pam.pam_authenticate(handle, 0)
pam.pam_end(handle, result)
print(result)
EOF
}
kd_report=""
kd_skip=""
command -v python3 >/dev/null || kd_skip="python3 unavailable"
for kd_de in xfce plasma; do
  [[ -z "$kd_skip" ]] || break
  rm -f -- "$kd_dir"/login*
  printf '%s\n' "$kd_stack" >"$kd_dir/login"
  kd_out="$(kd_configure "$kd_de")" || kd_report+=" [configure_pam $kd_de failed: $kd_out]"
  for kd_case in written:6 first-succeeds:0 older-line:0; do
    mkdir -p "$kd_dir/confdir"
    printf 'auth required pam_deny.so\n' >"$kd_dir/confdir/other"
    sed -E 's/pam_unix\.so/pam_deny.so/; s/pam_(gnome_keyring|kwallet5)\.so/pam_permit.so/' "$kd_dir/login" >"$kd_dir/confdir/login"
    case "${kd_case%:*}" in
      first-succeeds) sed -i '1s/pam_deny/pam_permit/' "$kd_dir/confdir/login" ;;
      older-line) sed -i 's/^\(auth  *\)\[default=ignore\]/\1optional/' "$kd_dir/confdir/login" ;;
    esac
    kd_rc=0
    kd_out="$(kd_pam_auth "$kd_dir/confdir" 2>&1)" || kd_rc=$?
    if [[ $kd_rc -eq 77 ]]; then
      kd_skip="libpam without pam_start_confdir"
      break
    fi
    [[ $kd_rc -eq 0 && "$kd_out" == "${kd_case#*:}" ]] ||
      kd_report+=" [$kd_de $kd_case: rc=$kd_rc, $kd_out, $(cat -- "$kd_dir/confdir/login")]"
  done
done
if [[ -n "$kd_skip" ]]; then
  skip "the PAM library refuses a login only the keyring module accepts ($kd_skip)"
elif [[ -z "$kd_report" ]]; then
  pass "the PAM library refuses a login only the keyring module accepts, and an optional line would let it in"
else
  fail "PAM library verdict on lightXDM's keyring line:$kd_report"
fi
rm -rf -- "$kd_dir"
unset -f kd_configure kd_pam_auth

# Case 8b2: Failed grep/awk probes during PAM keyring planning abort preview and live runs without changing state
pam_probe_failures_case() (
  local root="$TMP_DIR/pam_probe_failures"
  local real_grep real_awk
  real_grep="$(command -v grep)" || return 1
  real_awk="$(command -v awk)" || return 1
  rm -rf -- "$root"
  mkdir -p "$root/bin"

  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PAM_PROBE_SUDO_LOG:-/dev/null}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    --)
      shift
      break
      ;;
    *) break ;;
  esac
done
[[ $# -gt 0 ]] || exit 0
if [[ -n "${PAM_PROBE_PRIV_LOGIN:-}" ]]; then
  for arg in "$@"; do
    if [[ "$arg" == "$PAM_PROBE_PRIV_LOGIN" ]]; then
      chmod 644 -- "$PAM_PROBE_PRIV_LOGIN"
      "$@"
      rc=$?
      chmod 000 -- "$PAM_PROBE_PRIV_LOGIN"
      exit "$rc"
    fi
  done
fi
exec "$@"
EOF
  cat >"$root/bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:1000::%s:/bin/bash\n' "${2:-testuser}" "$EUID" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
  {
    printf '#!/usr/bin/env bash\n'
    printf 'REAL_GREP=%q\n' "$real_grep"
    cat <<'EOF'
if [[ $# -eq 3 && "$1" == -Fxq && "$2" == -- && "$3" == "${PAM_PROBE_TARGET_LINE:-}" ]]; then
  input="$(cat)"
  if [[ "${PAM_PROBE_FAIL_GREP:-}" == backup && "$input" != *"${PAM_PROBE_LOGIN_ONLY_LINE:-}"* ]]; then
    exit 2
  fi
  if [[ "${PAM_PROBE_FAIL_GREP:-}" == login && "$input" == *"${PAM_PROBE_LOGIN_ONLY_LINE:-}"* ]]; then
    exit 2
  fi
  exec "$REAL_GREP" "$@" <<<"$input"
fi
if [[ "${PAM_PROBE_FAIL_GREP:-}" == exclude && "${1:-}" == -Fvx ]]; then
  exit 2
fi
if [[ "${PAM_PROBE_FAIL_GREP:-}" == legacy && "${1:-}" == -Fxq && ( "${2:-}" == -e || "${2:-}" == -f ) ]]; then
  exit 2
fi
exec "$REAL_GREP" "$@"
EOF
  } >"$root/bin/grep"
  {
    printf '#!/usr/bin/env bash\n'
    printf 'REAL_AWK=%q\n' "$real_awk"
    cat <<'EOF'
if [[ -n "${PAM_PROBE_FAIL_AWK:-}" ]]; then
  want_mod="" want_type="__unset__"
  for arg in "$@"; do
    case "$arg" in
      want_module=*) want_mod="${arg#want_module=}" ;;
      want_type=*) want_type="${arg#want_type=}" ;;
    esac
  done
  case "$PAM_PROBE_FAIL_AWK" in
    auth) [[ "$want_type" != auth ]] || exit 2 ;;
    session) [[ "$want_type" != session ]] || exit 2 ;;
    any) [[ "$want_type" != "" || "$want_mod" != "" ]] || exit 2 ;;
    deferred) [[ "$want_mod" != pam_kwallet5.so || "$want_type" != "" ]] || exit 2 ;;
  esac
fi
exec "$REAL_AWK" "$@"
EOF
  } >"$root/bin/awk"
  chmod +x "$root/bin/sudo" "$root/bin/getent" "$root/bin/grep" "$root/bin/awk"

  setup_probe_case() {
    local d="$1" mode="$2"
    rm -rf -- "$d"
    mkdir -p "$d/home" "$d/state" "$d/etc/pam.d" "$d/etc/lightxdm" "$d/etc/getty@tty1.service.d" "$d/etc/systemd/system"
    chmod 755 "$d/etc/lightxdm"
    printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$d/etc/lightxdm/owner-uid"
    chmod 644 "$d/etc/lightxdm/owner-uid"
    printf 'gnome\n' >"$d/etc/lightxdm/pam-keyring"
    chmod 644 "$d/etc/lightxdm/pam-keyring"
    local bak="$d/etc/pam.d/login.lightxdm.bak"
    if [[ "$mode" == legacy-grep ]]; then
      bak="$d/etc/pam.d/login.lightxde.bak.1"
    fi
    write_stock_login "$bak"
    printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" >>"$bak"
    cp -- "$bak" "$d/etc/pam.d/login"
    printf '%s\n' "$PAM_GNOME_KEYRING_SESSION" >>"$d/etc/pam.d/login"
    if [[ "$mode" == exclude-grep || "$mode" == awk-auth ]]; then
      printf '%s\n%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >>"$d/etc/pam.d/login"
    fi
    cp -- "$d/etc/pam.d/login" "$d/login.orig"
    cp -- "$bak" "$d/backup.orig"
  }

  run_probe_env() {
    local d="$1" fail_grep="$2" fail_awk="$3" target_line="$4"
    shift 4
    env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
      HOME="$d/home" \
      USER="testuser" \
      XDG_STATE_HOME="$d/state" \
      MACHINE_OWNER_FILE="$d/etc/lightxdm/owner-uid" \
      LOGIN_FILE="$d/etc/pam.d/login" \
      GNOME_SESSION_TYPE_DEST="$d/etc/lightxdm/gnome-session-type.conf" \
      PAM_KEYRING_STATE="$d/etc/lightxdm/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$d/etc/lightxdm/pam-login-base" \
      DM_STATE_FILE="$d/etc/lightxdm/disabled-display-managers" \
      DISPLAY_MANAGER_LINK="$d/etc/systemd/system/display-manager.service" \
      AUTOLOGIN_DROPIN_DIR="$d/etc/getty@tty1.service.d" \
      PAM_PROBE_SUDO_LOG="$d/sudo.log" \
      PAM_PROBE_FAIL_GREP="$fail_grep" \
      PAM_PROBE_FAIL_AWK="$fail_awk" \
      PAM_PROBE_TARGET_LINE="$target_line" \
      PAM_PROBE_LOGIN_ONLY_LINE="$PAM_GNOME_KEYRING_SESSION" \
      PATH="$root/bin:$STUB_BIN:$PATH" \
      "$@"
  }

  probe_state_unchanged() {
    local d="$1" mode="$2"
    local bak="$d/etc/pam.d/login.lightxdm.bak"
    if [[ "$mode" == legacy-grep ]]; then
      [[ ! -e "$bak" && ! -L "$bak" ]] || return 1
      bak="$d/etc/pam.d/login.lightxde.bak.1"
    fi
    cmp -s -- "$d/etc/pam.d/login" "$d/login.orig" &&
      cmp -s -- "$bak" "$d/backup.orig" &&
      cmp -s -- "$d/etc/lightxdm/pam-keyring" <(printf 'gnome\n') &&
      [[ ! -e "$d/etc/lightxdm/pam-login-base" ]]
  }

  local kind d fail_grep fail_awk target_line preview rc out err helper_cmd
  for kind in backup-grep login-grep exclude-grep awk-auth awk-session legacy-grep; do
    d="$root/$kind"
    fail_grep=""
    fail_awk=""
    target_line=""
    case "$kind" in
      backup-grep)
        fail_grep="backup"
        target_line="$PAM_GNOME_KEYRING_AUTH"
        ;;
      login-grep)
        fail_grep="login"
        target_line="$PAM_GNOME_KEYRING_SESSION"
        ;;
      exclude-grep)
        fail_grep="exclude"
        ;;
      awk-auth)
        fail_awk="auth"
        ;;
      awk-session)
        fail_awk="session"
        ;;
      legacy-grep)
        fail_grep="legacy"
        ;;
    esac

    for preview in 1 0; do
      setup_probe_case "$d" "$kind"
      : >"$d/sudo.log"
      # 1. Direct helper and plan_keyring_pam_edits must return nonzero with empty stdout and ERROR on stderr.
      # shellcheck disable=SC2016  # expanded in the child shell
      case "$kind" in
        backup-grep | login-grep)
          helper_cmd='source "$1/install.sh" && pam_lines_to_remove "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" "$2"'
          ;;
        exclude-grep | awk-auth | awk-session)
          helper_cmd='source "$1/install.sh" && pam_lines_to_add pam_kwallet5.so "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" "$PAM_GNOME_KEYRING_SESSION" "$2"'
          ;;
        legacy-grep)
          helper_cmd='source "$1/install.sh" && legacy_pam_backup_candidate "$2"'
          ;;
      esac
      rc=0
      out="$(run_probe_env "$d" "$fail_grep" "$fail_awk" "$target_line" \
        bash -c "$helper_cmd" _ "$REPO_ROOT" "$preview" 2>"$d/helper.err")" || rc=$?
      err="$(<"$d/helper.err")"
      if [[ $rc -eq 0 || -n "$out" || "$err" != *"ERROR:"* ]]; then
        printf '%s direct helper (preview=%s): rc=%d out=[%s] err=[%s]\n' "$kind" "$preview" "$rc" "$out" "$err"
        return 1
      fi

      rc=0
      # shellcheck disable=SC2016  # expanded in the child shell
      out="$(run_probe_env "$d" "$fail_grep" "$fail_awk" "$target_line" \
        bash -c 'source "$1/install.sh"; module=""; auth_line=""; session_line=""; backend=""; removals="stale"; additions="stale"; select_keyring_pam_rules plasma; rc=0; plan_keyring_pam_edits "$2" || rc=$?; printf "rc=%d|rem=%s|add=%s\n" "$rc" "$removals" "$additions"' \
        _ "$REPO_ROOT" "$preview" 2>"$d/plan.err")" || rc=$?
      err="$(<"$d/plan.err")"
      if [[ $rc -ne 0 || "$out" != "rc=1|rem=|add=" || "$err" != *"ERROR:"* ]]; then
        printf '%s plan_keyring_pam_edits (preview=%s): rc=%d out=[%s] err=[%s]\n' "$kind" "$preview" "$rc" "$out" "$err"
        return 1
      fi

      # 2. Direct configure_pam (preview and live) must return nonzero without printing actions or modifying state.
      : >"$d/sudo.log"
      rc=0
      # shellcheck disable=SC2016  # expanded in the child shell
      out="$(run_probe_env "$d" "$fail_grep" "$fail_awk" "$target_line" \
        bash -c 'source "$1/install.sh" && configure_pam plasma "$2"' _ "$REPO_ROOT" "$preview" 2>"$d/cfg.err")" || rc=$?
      err="$(<"$d/cfg.err")"
      if [[ $rc -eq 0 || "$err" != *"ERROR:"* ||
        "$out" == *"  remove:"* || "$out" == *"$PAM_GNOME_KEYRING_AUTH"* || "$out" == *"$PAM_GNOME_KEYRING_SESSION"* ||
        "$out" == *"$PAM_KWALLET_AUTH"* || "$out" == *"$PAM_KWALLET_SESSION"* ||
        "$out" == *"already configured"* || "$out" == *"already exists"* || "$out" == *"  record:"* ||
        "$err" == *"Removed '"* || "$err" == *"Configured "* || "$err" == *"already exists"* ]] ||
        { [[ $preview -eq 1 ]] && [[ -s "$d/sudo.log" ]]; } ||
        ! probe_state_unchanged "$d" "$kind"; then
        printf '%s configure_pam (preview=%s): rc=%d out=[%s] err=[%s] sudo=[%s]\n' \
          "$kind" "$preview" "$rc" "$out" "$err" "$(<"$d/sudo.log")"
        return 1
      fi

      # 3. End-to-end install.sh --pam-only [--dry-run] must also return nonzero and preserve state.
      setup_probe_case "$d" "$kind"
      : >"$d/sudo.log"
      local -a cli_args=(--pam-only --de plasma)
      [[ $preview -eq 0 ]] || cli_args=(--pam-only --dry-run --de plasma)
      rc=0
      out="$(run_probe_env "$d" "$fail_grep" "$fail_awk" "$target_line" \
        bash "$REPO_ROOT/install.sh" "${cli_args[@]}" 2>"$d/cli.err")" || rc=$?
      err="$(<"$d/cli.err")"
      if [[ $rc -eq 0 || "$err" != *"ERROR:"* ||
        "$out" == *"  remove:"* || "$out" == *"$PAM_KWALLET_AUTH"* || "$out" == *"$PAM_KWALLET_SESSION"* ||
        "$out" == *"already configured"* || "$out" == *"  record:"* ]] ||
        { [[ $preview -eq 1 ]] && [[ -s "$d/sudo.log" ]]; } ||
        ! probe_state_unchanged "$d" "$kind"; then
        printf '%s install.sh (preview=%s): rc=%d out=[%s] err=[%s] sudo=[%s]\n' \
          "$kind" "$preview" "$rc" "$out" "$err" "$(<"$d/sudo.log")"
        return 1
      fi
    done
  done

  # 4. keyring_unlock_removed must not report removed when pam_has_keyring_rule fails operationally.
  d="$root/unlock-removed"
  setup_probe_case "$d" normal
  write_stock_login "$d/etc/pam.d/login"
  rm -f -- "$d/etc/lightxdm/pam-keyring"
  rc=0
  # shellcheck disable=SC2016  # expanded in the child shell
  run_probe_env "$d" "" "any" "" bash -c 'source "$1/install.sh" && keyring_unlock_removed' _ "$REPO_ROOT" 2>/dev/null || rc=$?
  if [[ $rc -eq 0 ]]; then
    printf 'keyring_unlock_removed succeeded despite awk failure\n'
    return 1
  fi
  rc=0
  # shellcheck disable=SC2016  # expanded in the child shell
  run_probe_env "$d" "" "" "" bash -c 'source "$1/install.sh" && keyring_unlock_removed' _ "$REPO_ROOT" 2>/dev/null || rc=$?
  if [[ $rc -ne 0 ]]; then
    printf 'keyring_unlock_removed failed on stock login without state (rc=%d)\n' "$rc"
    return 1
  fi

  # 5. Deferred --update pam_has_keyring_rule check on an unreadable login file must fail on awk status >1.
  if [[ $EUID -ne 0 ]]; then
    d="$root/deferred-awk"
    setup_probe_case "$d" normal
    write_stock_login "$d/etc/pam.d/login"
    printf '%s\n' "$PAM_KWALLET_AUTH" >>"$d/etc/pam.d/login"
    cp -- "$d/etc/pam.d/login" "$d/login.orig"
    rm -f -- "$d/etc/lightxdm/pam-keyring"
    chmod 000 -- "$d/etc/pam.d/login"
    rc=0
    # shellcheck disable=SC2016  # expanded in the child shell
    out="$(PAM_PROBE_PRIV_LOGIN="$d/etc/pam.d/login" UPDATE_RUN=1 UPDATE_RESTORE_PAM=0 \
      run_probe_env "$d" "" "deferred" "" bash -c 'source "$1/install.sh" && configure_pam plasma 0' _ "$REPO_ROOT" 2>"$d/def.err")" || rc=$?
    chmod 644 -- "$d/etc/pam.d/login"
    err="$(<"$d/def.err")"
    if [[ $rc -eq 0 || "$err" != *"ERROR:"* || -e "$d/etc/lightxdm/pam-keyring" ]] ||
      ! cmp -s -- "$d/etc/pam.d/login" "$d/login.orig"; then
      printf 'deferred awk failure: rc=%d out=[%s] err=[%s]\n' "$rc" "$out" "$err"
      return 1
    fi
  fi

  # 6. Positive control: conclusive comparisons remove only lightXDM's rule, preserve original GNOME auth, and stay idempotent.
  d="$root/conclusive"
  setup_probe_case "$d" normal
  : >"$d/sudo.log"
  rc=0
  # shellcheck disable=SC2016  # expanded in the child shell
  out="$(run_probe_env "$d" "" "" "" bash -c 'source "$1/install.sh" && configure_pam plasma 1' _ "$REPO_ROOT" 2>&1)" || rc=$?
  if [[ $rc -ne 0 || -s "$d/sudo.log" || "$out" != *"  remove: $PAM_GNOME_KEYRING_SESSION"* ||
    "$out" == *"  remove: $PAM_GNOME_KEYRING_AUTH"* ||
    "$out" != *"$PAM_KWALLET_AUTH"* || "$out" != *"$PAM_KWALLET_SESSION"* ]] ||
    ! probe_state_unchanged "$d" normal; then
    printf 'conclusive preview failed: rc=%d sudo=[%s] out=[%s]\n' "$rc" "$(<"$d/sudo.log")" "$out"
    return 1
  fi
  rc=0
  # shellcheck disable=SC2016  # expanded in the child shell
  out="$(run_probe_env "$d" "" "" "" bash -c 'source "$1/install.sh" && configure_pam plasma 0' _ "$REPO_ROOT" 2>&1)" || rc=$?
  if [[ $rc -ne 0 ]] ||
    ! grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$d/etc/pam.d/login" ||
    grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$d/etc/pam.d/login" ||
    ! grep -Fxq -- "$PAM_KWALLET_AUTH" "$d/etc/pam.d/login" ||
    ! grep -Fxq -- "$PAM_KWALLET_SESSION" "$d/etc/pam.d/login" ||
    ! cmp -s -- "$d/etc/lightxdm/pam-keyring" <(printf 'kwallet\n'); then
    printf 'conclusive live switch failed: rc=%d out=[%s] login=[%s]\n' "$rc" "$out" "$(<"$d/etc/pam.d/login")"
    return 1
  fi
  cp -- "$d/etc/pam.d/login" "$d/after_switch"
  rc=0
  # shellcheck disable=SC2016  # expanded in the child shell
  out="$(run_probe_env "$d" "" "" "" bash -c 'source "$1/install.sh" && configure_pam plasma 1' _ "$REPO_ROOT" 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" == *"  remove:"* || "$out" != *"no lines to add (already configured)"* ]]; then
    printf 'conclusive repeat preview failed: rc=%d out=[%s]\n' "$rc" "$out"
    return 1
  fi
  rc=0
  # shellcheck disable=SC2016  # expanded in the child shell
  out="$(run_probe_env "$d" "" "" "" bash -c 'source "$1/install.sh" && configure_pam plasma 0' _ "$REPO_ROOT" 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"already exists. Skipping."* ]] ||
    ! cmp -s -- "$d/etc/pam.d/login" "$d/after_switch"; then
    printf 'conclusive repeat live failed: rc=%d out=[%s]\n' "$rc" "$out"
    return 1
  fi

  rm -rf -- "$root"
)
if pam_probe_err="$(pam_probe_failures_case 2>&1)"; then
  pass "configure_pam requires conclusive grep/awk probes before planning PAM keyring additions or removals"
else
  fail "configure_pam probe failures ($pam_probe_err)"
fi

# Case 8c: missing keyring modules warn without preventing PAM configuration
missing_module_ok=1
for keyring_de in plasma xfce custom-kwallet; do
  if [[ "$keyring_de" == plasma || "$keyring_de" == custom-kwallet ]]; then
    keyring_backend=kwallet
    keyring_module=pam_kwallet5.so
    keyring_package=kwallet-pam
    keyring_auth="$PAM_KWALLET_AUTH"
    keyring_session="$PAM_KWALLET_SESSION"
  else
    keyring_backend=gnome
    keyring_module=pam_gnome_keyring.so
    keyring_package=gnome-keyring
    keyring_auth="$PAM_GNOME_KEYRING_AUTH"
    keyring_session="$PAM_GNOME_KEYRING_SESSION"
  fi
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  mv "$SESSION_ROOT/usr/lib/security/$keyring_module" "$SESSION_ROOT/usr/lib/security/$keyring_module.off"
  # The preview notes the missing module unless the same run installs the desktop packages.
  preview_missing_log="$(configure_pam "$keyring_de" 1 "$keyring_backend" 2>&1)"
  preview_pkgs_log="$(PREVIEW_INSTALLS_PACKAGES=1 configure_pam "$keyring_de" 1 "$keyring_backend" 2>&1)"
  if [[ "$preview_missing_log" != *"note: $keyring_module is not installed (/usr/lib/security/$keyring_module); install $keyring_package or the keyring will not unlock at login"* ||
    "$preview_pkgs_log" == *"is not installed"* ]]; then
    missing_module_ok=0
  fi
  missing_log="$(configure_pam "$keyring_de" 0 "$keyring_backend" 2>&1)"
  if [[ "$missing_log" != *"WARNING: $keyring_module is not installed (/usr/lib/security/$keyring_module); install $keyring_package or the keyring will not unlock at login."* ]] ||
    ! grep -Fxq -- "$keyring_auth" "$LOGIN_FILE" ||
    ! grep -Fxq -- "$keyring_session" "$LOGIN_FILE"; then
    missing_module_ok=0
  fi
  mv "$SESSION_ROOT/usr/lib/security/$keyring_module.off" "$SESSION_ROOT/usr/lib/security/$keyring_module"
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
  write_stock_login
  installed_log="$(configure_pam "$keyring_de" 0 "$keyring_backend" 2>&1)"
  if [[ "$installed_log" == *"is not installed"* ]]; then
    missing_module_ok=0
  fi
done
if [[ "$missing_module_ok" -eq 1 ]]; then
  pass "configure_pam warns about missing keyring modules and still configures PAM"
else
  fail "configure_pam missing keyring module warning or configuration"
fi

# Case 8d: install, --pam-only and --dry-run warn when a password-less PAM auth rule precedes the keyring line
pam_pwless_dir="$TMP_DIR/pam_passwordless"
pam_pwless_home="$pam_pwless_dir/home"
pam_pwless_state="$pam_pwless_dir/state"
pam_pwless_etc="$pam_pwless_dir/etc"
pam_pwless_vendor="$pam_pwless_dir/vendor"
pam_pwless_bin="$pam_pwless_dir/bin"
pam_pwless_sudo_log="$pam_pwless_dir/sudo.log"
mkdir -p "$pam_pwless_bin"
cat >"$pam_pwless_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PAM_PWLESS_SUDO_LOG:-/dev/null}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    --)
      shift
      break
      ;;
    *) break ;;
  esac
done
[[ $# -gt 0 ]] || exit 0
exec "$@"
EOF
cat >"$pam_pwless_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:1000::%s:/bin/bash\n' "${2:-testuser}" "$EUID" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
chmod +x "$pam_pwless_bin/sudo" "$pam_pwless_bin/getent"

reset_pam_pwless_fixture() {
  rm -rf "$pam_pwless_home" "$pam_pwless_state" "$pam_pwless_etc" "$pam_pwless_vendor" "$pam_pwless_sudo_log"
  mkdir -p "$pam_pwless_home" "$pam_pwless_state" "$pam_pwless_etc/pam.d" "$pam_pwless_etc/lightxdm" \
    "$pam_pwless_etc/getty@tty1.service.d" "$pam_pwless_etc/systemd/system" "$pam_pwless_vendor"
  write_stock_login "$pam_pwless_etc/pam.d/login"
}

run_pam_pwless_install() {
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
    HOME="$pam_pwless_home" \
    USER="testuser" \
    XDG_STATE_HOME="$pam_pwless_state" \
    LOGIN_FILE="$pam_pwless_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$pam_pwless_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$pam_pwless_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_pwless_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$pam_pwless_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$pam_pwless_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$pam_pwless_etc/getty@tty1.service.d" \
    PAM_PWLESS_SUDO_LOG="$pam_pwless_sudo_log" \
    PATH="$pam_pwless_bin:$STUB_BIN:$PATH" \
    bash "$REPO_ROOT/install.sh" "$@"
}

# Preview (--dry-run and --pam-only --dry-run) notes a sufficient pam_fprintd.so include before the appended keyring line
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_want_msg="$pam_pwless_etc/pam.d/system-local-login: pam_fprintd.so (sufficient) can finish TTY1 login before pam_gnome_keyring.so gets the password; type the password at TTY1 to unlock it"
pam_pwless_rc=0
pam_pwless_dry_out="$(run_pam_pwless_install --dry-run --de i3 --no-packages 2>&1)" || pam_pwless_rc=$?
pam_pwless_pam_dry_rc=0
pam_pwless_pam_dry_out="$(run_pam_pwless_install --pam-only --dry-run --de i3 2>&1)" || pam_pwless_pam_dry_rc=$?
if [[ $pam_pwless_rc -eq 0 && $pam_pwless_pam_dry_rc -eq 0 && ! -s "$pam_pwless_sudo_log" &&
  "$pam_pwless_dry_out" == *"  note: $pam_pwless_want_msg"* &&
  "$pam_pwless_pam_dry_out" == *"  note: $pam_pwless_want_msg"* ]] &&
  ! grep -q 'pam_gnome_keyring\.so' "$pam_pwless_etc/pam.d/login"; then
  pass "configure_pam preview notes sufficient pam_fprintd.so before appended keyring line"
else
  fail "configure_pam preview password-less rule (rc=$pam_pwless_rc/$pam_pwless_pam_dry_rc, dry=$pam_pwless_dry_out, pam_dry=$pam_pwless_pam_dry_out)"
fi

# Live install and --pam-only log WARNING and still append keyring lines; no-additions calls without --appended
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_rc=0
pam_pwless_live_out="$(run_pam_pwless_install --de i3 --no-packages 2>&1)" || pam_pwless_rc=$?
pam_pwless_live_ok=0
if [[ $pam_pwless_rc -eq 0 && "$pam_pwless_live_out" == *"WARNING: $pam_pwless_want_msg."* ]] &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pam_pwless_etc/pam.d/login" &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$pam_pwless_etc/pam.d/login"; then
  pam_pwless_live_ok=1
fi
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_pam_rc=0
pam_pwless_pam_out="$(run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_pam_rc=$?
pam_pwless_rerun_dry_rc=0
pam_pwless_rerun_dry_out="$(run_pam_pwless_install --pam-only --dry-run --de i3 2>&1)" || pam_pwless_rerun_dry_rc=$?
pam_pwless_rerun_rc=0
pam_pwless_rerun_out="$(run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_rerun_rc=$?
cat >"$pam_pwless_etc/pam.d/login" <<EOF
#%PAM-1.0
auth       requisite    pam_nologin.so
$PAM_GNOME_KEYRING_AUTH
auth       include      system-local-login
session    include      system-local-login
$PAM_GNOME_KEYRING_SESSION
EOF
pam_pwless_after_dry_rc=0
pam_pwless_after_dry_out="$(run_pam_pwless_install --pam-only --dry-run --de i3 2>&1)" || pam_pwless_after_dry_rc=$?
pam_pwless_after_rc=0
pam_pwless_after_out="$(run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_after_rc=$?
if [[ $pam_pwless_live_ok -eq 1 && $pam_pwless_pam_rc -eq 0 &&
  "$pam_pwless_pam_out" == *"WARNING: $pam_pwless_want_msg."* &&
  $pam_pwless_rerun_dry_rc -eq 0 && "$pam_pwless_rerun_dry_out" == *"no lines to add (already configured)"* &&
  "$pam_pwless_rerun_dry_out" == *"  note: $pam_pwless_want_msg"* &&
  $pam_pwless_rerun_rc -eq 0 && "$pam_pwless_rerun_out" == *"already exists. Skipping."* &&
  "$pam_pwless_rerun_out" == *"WARNING: $pam_pwless_want_msg."* &&
  $pam_pwless_after_dry_rc -eq 0 && "$pam_pwless_after_dry_out" != *"can finish TTY1 login before"* &&
  $pam_pwless_after_rc -eq 0 && "$pam_pwless_after_out" != *"can finish TTY1 login before"* ]]; then
  pass "configure_pam live install and --pam-only warn on sufficient pam_fprintd.so and respect existing keyring position"
else
  fail "configure_pam live password-less rule (live_ok=$pam_pwless_live_ok, pam_rc=$pam_pwless_pam_rc, rerun_dry_rc=$pam_pwless_rerun_dry_rc, rerun_rc=$pam_pwless_rerun_rc, after_dry_rc=$pam_pwless_after_dry_rc, after_rc=$pam_pwless_after_rc, live=$pam_pwless_live_out, pam=$pam_pwless_pam_out)"
fi

# An optional pam_fprintd.so rule cannot finish login alone and prints neither note nor WARNING
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth optional pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_opt_dry_rc=0
pam_pwless_opt_dry_out="$(run_pam_pwless_install --dry-run --de i3 --no-packages 2>&1)" || pam_pwless_opt_dry_rc=$?
pam_pwless_opt_live_rc=0
pam_pwless_opt_live_out="$(run_pam_pwless_install --de i3 --no-packages 2>&1)" || pam_pwless_opt_live_rc=$?
if [[ $pam_pwless_opt_dry_rc -eq 0 && $pam_pwless_opt_live_rc -eq 0 &&
  "$pam_pwless_opt_dry_out" != *"can finish TTY1 login before"* && "$pam_pwless_opt_dry_out" != *"pam_fprintd.so"* &&
  "$pam_pwless_opt_live_out" != *"can finish TTY1 login before"* && "$pam_pwless_opt_live_out" != *"pam_fprintd.so"* ]] &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pam_pwless_etc/pam.d/login"; then
  pass "configure_pam prints no password-less warning for optional pam_fprintd.so"
else
  fail "configure_pam optional pam_fprintd.so (dry_rc=$pam_pwless_opt_dry_rc, live_rc=$pam_pwless_opt_live_rc, dry=$pam_pwless_opt_dry_out, live=$pam_pwless_opt_live_out)"
fi

# PAM_VENDOR_DIR fallback is read without sudo when the included file is absent beside LOGIN_FILE
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_vendor/system-local-login"
pam_pwless_vendor_msg="$pam_pwless_vendor/system-local-login: pam_fprintd.so (sufficient) can finish TTY1 login before pam_gnome_keyring.so gets the password; type the password at TTY1 to unlock it"
pam_pwless_vend_dry_rc=0
pam_pwless_vend_dry_out="$(PAM_VENDOR_DIR="$pam_pwless_vendor" run_pam_pwless_install --dry-run --de i3 --no-packages 2>&1)" || pam_pwless_vend_dry_rc=$?
pam_pwless_vend_live_rc=0
pam_pwless_vend_live_out="$(PAM_VENDOR_DIR="$pam_pwless_vendor" run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_vend_live_rc=$?
pam_pwless_nosudo_ok=1
if [[ $EUID -ne 0 ]]; then
  reset_pam_pwless_fixture
  printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_vendor/system-local-login"
  chmod 000 "$pam_pwless_vendor/system-local-login"
  pam_pwless_unr_rc=0
  pam_pwless_unr_out="$(PAM_VENDOR_DIR="$pam_pwless_vendor" run_pam_pwless_install --pam-only --de i3 2>&1)" || pam_pwless_unr_rc=$?
  chmod 644 "$pam_pwless_vendor/system-local-login"
  if [[ $pam_pwless_unr_rc -ne 0 || "$pam_pwless_unr_out" == *"can finish TTY1 login before"* ]] ||
    grep -Fq -- "$pam_pwless_vendor/system-local-login" "$pam_pwless_sudo_log"; then
    pam_pwless_nosudo_ok=0
  fi
fi
if [[ $pam_pwless_vend_dry_rc -eq 0 && $pam_pwless_vend_live_rc -eq 0 && $pam_pwless_nosudo_ok -eq 1 &&
  "$pam_pwless_vend_dry_out" == *"  note: $pam_pwless_vendor_msg"* &&
  "$pam_pwless_vend_live_out" == *"WARNING: $pam_pwless_vendor_msg."* ]]; then
  pass "configure_pam reads PAM_VENDOR_DIR fallback without sudo"
else
  fail "configure_pam PAM_VENDOR_DIR fallback (dry_rc=$pam_pwless_vend_dry_rc, live_rc=$pam_pwless_vend_live_rc, nosudo_ok=$pam_pwless_nosudo_ok, dry=$pam_pwless_vend_dry_out, live=$pam_pwless_vend_live_out)"
fi

# --no-keyring runs skip configure_pam and print no password-less warning in preview or live runs
reset_pam_pwless_fixture
printf '#%%PAM-1.0\nauth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$pam_pwless_etc/pam.d/system-local-login"
pam_pwless_nk_dry_rc=0
pam_pwless_nk_dry_out="$(run_pam_pwless_install --dry-run --de i3 --no-packages --no-keyring 2>&1)" || pam_pwless_nk_dry_rc=$?
pam_pwless_nk_live_rc=0
pam_pwless_nk_live_out="$(run_pam_pwless_install --de i3 --no-packages --no-keyring 2>&1)" || pam_pwless_nk_live_rc=$?
pam_pwless_nk_pam_dry_rc=0
pam_pwless_nk_pam_dry_out="$(run_pam_pwless_install --pam-only --dry-run --de i3 --no-keyring 2>&1)" || pam_pwless_nk_pam_dry_rc=$?
pam_pwless_nk_pam_live_rc=0
pam_pwless_nk_pam_live_out="$(run_pam_pwless_install --pam-only --de i3 --no-keyring 2>&1)" || pam_pwless_nk_pam_live_rc=$?
if [[ $pam_pwless_nk_dry_rc -eq 0 && $pam_pwless_nk_live_rc -eq 0 &&
  $pam_pwless_nk_pam_dry_rc -eq 0 && $pam_pwless_nk_pam_live_rc -eq 0 &&
  "$pam_pwless_nk_dry_out" != *"can finish TTY1 login before"* && "$pam_pwless_nk_dry_out" != *"pam_fprintd.so"* &&
  "$pam_pwless_nk_live_out" != *"can finish TTY1 login before"* && "$pam_pwless_nk_live_out" != *"pam_fprintd.so"* &&
  "$pam_pwless_nk_pam_dry_out" != *"can finish TTY1 login before"* && "$pam_pwless_nk_pam_dry_out" != *"pam_fprintd.so"* &&
  "$pam_pwless_nk_pam_live_out" != *"can finish TTY1 login before"* && "$pam_pwless_nk_pam_live_out" != *"pam_fprintd.so"* ]] &&
  ! grep -q 'pam_gnome_keyring\.so' "$pam_pwless_etc/pam.d/login"; then
  pass "configure_pam password-less warning is omitted on --no-keyring runs"
else
  fail "configure_pam --no-keyring password-less warning (rcs=$pam_pwless_nk_dry_rc/$pam_pwless_nk_live_rc/$pam_pwless_nk_pam_dry_rc/$pam_pwless_nk_pam_live_rc)"
fi

# Case 8e: --pam-only --take-pacnew safely takes over /etc/pam.d/login.pacnew only when no user edits exist
pam_tp_dir="$(mktemp -d "$TMP_DIR/pam_take_pacnew.XXXXXX")"
pam_tp_home="$pam_tp_dir/home"
pam_tp_state="$pam_tp_dir/state"
pam_tp_etc="$pam_tp_dir/etc"
pam_tp_pacman_db="$pam_tp_dir/pacman_db"
pam_tp_bin="$pam_tp_dir/bin"
pam_tp_sudo_log="$pam_tp_dir/sudo.log"
mkdir -p "$pam_tp_bin"
cat >"$pam_tp_bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${PAM_TP_SUDO_LOG:-/dev/null}"
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v | -k | -K | -n | -S) shift ;;
    --)
      shift
      break
      ;;
    *) break ;;
  esac
done
[[ $# -gt 0 ]] || exit 0
if [[ "${PAM_TP_SUDO_CORRUPT:-0}" == 1 && -n "${LOGIN_FILE:-}" && -n "${PAM_TP_SUDO_LOG:-}" ]]; then
  corrupt_mark="${PAM_TP_SUDO_LOG}.corrupted"
  if [[ ! -e "$corrupt_mark" ]]; then
    case "${1:-}" in
      mv | cp | install | tee)
        if [[ "${!#}" == "$LOGIN_FILE" ]]; then
          "$@"
          rc=$?
          if [[ $rc -eq 0 ]]; then
            : >"$LOGIN_FILE"
            : >"$corrupt_mark"
          fi
          exit "$rc"
        fi
        ;;
    esac
  fi
fi
if [[ "${PAM_TP_SUDO_FAIL_RESTORE:-0}" == 1 && -n "${LOGIN_FILE:-}" && -n "${PAM_TP_SUDO_LOG:-}" &&
  -e "${PAM_TP_SUDO_LOG}.corrupted" && "${1:-}" == mv && "${!#}" == "$LOGIN_FILE" ]]; then
  exit 1
fi
if [[ -n "${PAM_TP_SUDO_MARK_AFTER_MV:-}" && -n "${LOGIN_FILE:-}" &&
  ! -e "$PAM_TP_SUDO_MARK_AFTER_MV" && "${1:-}" == mv && "${!#}" == "$LOGIN_FILE" ]]; then
  "$@"
  rc=$?
  if [[ $rc -eq 0 ]]; then
    : >"$PAM_TP_SUDO_MARK_AFTER_MV"
  fi
  exit "$rc"
fi
if [[ -n "${LOGIN_FILE:-}" && "${1:-}" == mktemp && "$*" == *".lightxdm-pre-pacnew."* ]]; then
  if [[ -n "${PAM_TP_SUDO_REWRITE_PACNEW_SRC:-}" && -n "${PAM_TP_SUDO_REWRITE_PACNEW_MARK:-}" &&
    ! -e "$PAM_TP_SUDO_REWRITE_PACNEW_MARK" ]]; then
    cp -- "$PAM_TP_SUDO_REWRITE_PACNEW_SRC" "${LOGIN_FILE}.pacnew"
    : >"$PAM_TP_SUDO_REWRITE_PACNEW_MARK"
  fi
  if [[ -n "${PAM_TP_SUDO_REWRITE_LOGIN_SRC:-}" ]]; then
    cp -- "$PAM_TP_SUDO_REWRITE_LOGIN_SRC" "$LOGIN_FILE" || exit 1
  fi
fi
# Case (o): TERM reaches the installer right after the mv onto the login file and, in the row two-signals, the installer
# and everything it started when the rollback moves the login file back, as from a Ctrl-C to the foreground group.
if [[ "${PAM_TP_FAIL:-}" == *signal* && "${1:-}" == mv && "${!#}" == "$LOGIN_FILE" ]]; then
  if [[ ! -e "$PAM_TP_MARK" ]]; then
    : >"$PAM_TP_MARK"
    "$@" || exit
    kill -s TERM "$PAM_TP_INSTALLER"
    exit 0
  fi
  [[ "$PAM_TP_FAIL" != two-signals ]] || kill -s TERM "$PAM_TP_INSTALLER" "$PPID" "$$"
fi
# Case (o), failed-check: TERM reaches the installer when the rollback has moved the earlier rollback copy back.
if [[ "${PAM_TP_FAIL:-}" == failed-check && "${1:-}" == mv && "$*" == *"/.lightxdm-pre-pacnew-prev."* && "${!#}" == "$LOGIN_FILE.lightxdm-pre-pacnew" ]]; then
  "$@" || exit
  : >"$PAM_TP_MARK"
  kill -s TERM "$PAM_TP_INSTALLER"
  exit 0
fi
# Case (o3): TERM reaches the installer right after the PAM_TP_TERM_AT-th command on a staged, kept-aside or final rollback copy.
if [[ -n "${PAM_TP_TERM_AT:-}" && "$*" == *lightxdm-pre-pacnew* ]]; then
  printf '%s\n' "$*" >>"$PAM_TP_MARK"
  if [[ "$(wc -l <"$PAM_TP_MARK")" -eq "$PAM_TP_TERM_AT" ]]; then
    "$@"
    rc=$?
    kill -s TERM "$PAM_TP_INSTALLER"
    exit "$rc"
  fi
fi
# PAM_TP_SUDO_FAIL is a glob: the command line it matches fails without doing anything.
if [[ "$*" == ${PAM_TP_SUDO_FAIL:-} ]]; then
  echo FAILED >>"$PAM_TP_SUDO_LOG"
  exit 1
fi
exec "$@"
EOF
cat >"$pam_tp_bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd ]]; then
  printf '%s:x:%s:1000::%s:/bin/bash\n' "${2:-testuser}" "$EUID" "${HOME:-/tmp}"
  exit 0
fi
exit 2
EOF
{
  printf '#!/usr/bin/env bash\n'
  printf 'STUB_PACMAN=%q\n' "$STUB_BIN/pacman"
  cat <<'EOF'
if [[ "${1:-}" == -Qqo && -n "${PAM_TP_PACMAN_REWRITE_SRC:-}" && -n "${PAM_TP_PACMAN_REWRITE_MARK:-}" &&
  -n "${LOGIN_FILE:-}" && ! -e "$PAM_TP_PACMAN_REWRITE_MARK" ]]; then
  cp -- "$PAM_TP_PACMAN_REWRITE_SRC" "${LOGIN_FILE}.pacnew"
  : >"$PAM_TP_PACMAN_REWRITE_MARK"
fi
exec "$STUB_PACMAN" "$@"
EOF
} >"$pam_tp_bin/pacman"
chmod +x "$pam_tp_bin/sudo" "$pam_tp_bin/getent" "$pam_tp_bin/pacman"

write_tp_pacnew() {
  local dest="$1" tag="${2:-updated util-linux}"
  cat >"$dest" <<EOF
#%PAM-1.0
# $tag

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
session    include      system-local-login
password   include      system-local-login
EOF
}

write_tp_mtree() {
  local target_file="${1:-$pam_tp_etc/pam.d/login.pacnew}"
  local owner="${2:-util-linux}"
  local version="${3:-2.41.3-1}"
  local entry_path="${4:-./${pam_tp_etc#/}/pam.d/login}"
  local digest=""
  digest="$(sha256sum <"$target_file" | awk '{print $1}')"
  mkdir -p "$pam_tp_pacman_db/local/${owner}-${version}"
  {
    printf '#mtree\n'
    printf '/set type=file uid=0 gid=0 mode=644\n'
    printf '%s time=1789991670.0 size=%s sha256digest=%s\n' \
      "$entry_path" "$(stat -c %s -- "$target_file")" "$digest"
  } | gzip -c >"$pam_tp_pacman_db/local/${owner}-${version}/mtree"
}

reset_pam_tp_fixture() {
  rm -rf "$pam_tp_home" "$pam_tp_state" "$pam_tp_etc" "$pam_tp_pacman_db" "$pam_tp_sudo_log" "$pam_tp_sudo_log.corrupted"
  mkdir -p "$pam_tp_home" "$pam_tp_state" "$pam_tp_etc/pam.d" "$pam_tp_etc/lightxdm" \
    "$pam_tp_etc/getty@tty1.service.d" "$pam_tp_etc/systemd/system"
  chmod 755 "$pam_tp_etc/lightxdm"
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$pam_tp_etc/lightxdm/owner-uid"
  chmod 644 "$pam_tp_etc/lightxdm/owner-uid"
  : >"$pam_tp_etc/lightxdm/lock"
  write_stock_login "$pam_tp_etc/pam.d/login.lightxdm.bak"
  cp -- "$pam_tp_etc/pam.d/login.lightxdm.bak" "$pam_tp_etc/pam.d/login"
  printf '%s\n%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam_tp_etc/pam.d/login"
  write_tp_pacnew "$pam_tp_etc/pam.d/login.pacnew" "updated util-linux v2"
  write_tp_mtree "$pam_tp_etc/pam.d/login.pacnew" "util-linux" "2.41.3-1"
}

run_pam_tp_env() {
  env -u SUDO_USER -u DISPLAY -u WAYLAND_DISPLAY -u XDG_CONFIG_HOME -u ZDOTDIR -u GNUPGHOME -u XDG_RUNTIME_DIR \
    HOME="$pam_tp_home" \
    USER="testuser" \
    XDG_STATE_HOME="$pam_tp_state" \
    MACHINE_OWNER_FILE="$pam_tp_etc/lightxdm/owner-uid" \
    LOGIN_FILE="$pam_tp_etc/pam.d/login" \
    GNOME_SESSION_TYPE_DEST="$pam_tp_etc/lightxdm/gnome-session-type.conf" \
    PAM_KEYRING_STATE="$pam_tp_etc/lightxdm/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$pam_tp_etc/lightxdm/pam-login-base" \
    DM_STATE_FILE="$pam_tp_etc/lightxdm/disabled-display-managers" \
    DISPLAY_MANAGER_LINK="$pam_tp_etc/systemd/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$pam_tp_etc/getty@tty1.service.d" \
    PACMAN_DB_DIR="$pam_tp_pacman_db" \
    STUB_PACMAN_OWNER="${STUB_PACMAN_OWNER-util-linux}" \
    STUB_PACMAN_VERSION="${STUB_PACMAN_VERSION-2.41.3-1}" \
    PAM_TP_SUDO_LOG="$pam_tp_sudo_log" \
    PATH="$pam_tp_bin:$STUB_BIN:$PATH" \
    "$@"
}

run_pam_tp_install() {
  run_pam_tp_env bash "$REPO_ROOT/install.sh" "$@"
}

# (a) & (i) Clean takeover: login becomes .pacnew + lightXDM lines, mode preserved, .pacnew gone,
# rollback copy equals pre-run login file with the same mode, pam-login-base holds new checksum,
# login_file_replaced_by_package returns false against new base, and a second takeover succeeds
# against pam-login-base (plus backup lacking a trailing newline).
reset_pam_tp_fixture
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/v2"
cp -- "$pam_tp_dir/v2" "$pam_tp_dir/v2_expected"
printf '%s\n%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam_tp_dir/v2_expected"
pam_tp_v2_sum="$(sha256sum <"$pam_tp_dir/v2" | awk '{print $1}')"
chmod 640 "$pam_tp_etc/pam.d/login"
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/a_pre_login"
pam_tp_a_rc=0
pam_tp_a_out="$(STUB_PACMAN_STOCK="$pam_tp_dir/v2" run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_a_rc=$?
pam_tp_a_mode="$(stat -c %a -- "$pam_tp_etc/pam.d/login")"
pam_tp_a_rollback_mode="$(stat -c %a -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" 2>/dev/null || true)"
pam_tp_a_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
pam_tp_a_ok=0
if [[ $pam_tp_a_rc -eq 0 && "$pam_tp_a_mode" == 640 && "$pam_tp_a_base" == "$pam_tp_v2_sum" &&
  ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
  -f "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" && ! -L "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" &&
  "$pam_tp_a_rollback_mode" == 640 &&
  "$pam_tp_a_out" == *"previous file kept at $pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"* ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/v2_expected" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/a_pre_login"; then
  pam_tp_a_ok=1
fi
pam_tp_a_replaced_rc=0
(
  # Simulate later hand-removal of lightXDM's lines back to the taken-over v2 packaged file:
  # login_file_replaced_by_package must return false (1) against the recorded pam-login-base.
  cp -- "$pam_tp_dir/v2" "$pam_tp_dir/v2_check"
  cp -- "$pam_tp_etc/pam.d/login.lightxdm.bak" "$pam_tp_dir/v2_check.lightxdm.bak"
  env LOGIN_FILE="$pam_tp_dir/v2_check" \
    PAM_LOGIN_BASE_STATE="$pam_tp_etc/lightxdm/pam-login-base" \
    STUB_PACMAN_OWNER=util-linux \
    STUB_PACMAN_STOCK="$pam_tp_dir/v2" \
    PATH="$pam_tp_bin:$STUB_BIN:$PATH" \
    bash -c 'source "$1/install.sh" && login_file_replaced_by_package 0' _ "$REPO_ROOT"
) || pam_tp_a_replaced_rc=$?
# Second takeover against pam-login-base (v2 -> v3)
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/a2_pre_login"
write_tp_pacnew "$pam_tp_etc/pam.d/login.pacnew" "updated util-linux v3"
write_tp_mtree "$pam_tp_etc/pam.d/login.pacnew" "util-linux" "2.41.4-1"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/v3"
cp -- "$pam_tp_dir/v3" "$pam_tp_dir/v3_expected"
printf '%s\n%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam_tp_dir/v3_expected"
pam_tp_v3_sum="$(sha256sum <"$pam_tp_dir/v3" | awk '{print $1}')"
cp -a -- "$pam_tp_etc" "$pam_tp_dir/a2_before"
pam_tp_a2_rc=0
pam_tp_a2_out="$(STUB_PACMAN_VERSION=2.41.4-1 PAM_TP_SUDO_FAIL='rm -f -- */login.pacnew' \
  run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_a2_rc=$?
if [[ $pam_tp_a2_rc -eq 1 && "$pam_tp_a2_out" != *"stopped after replacing"* &&
  "$pam_tp_a2_out" != *"Replaced $pam_tp_etc/pam.d/login"* &&
  "$(<"$pam_tp_etc/lightxdm/pam-login-base")" == "$pam_tp_v3_sum" ]] &&
  cmp -s "$pam_tp_etc/pam.d/login" "$pam_tp_dir/v3_expected" &&
  cmp -s "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/a2_pre_login" &&
  cmp -s "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/v3"; then
  pass "--take-pacnew keeps the committed login and base when removing login.pacnew fails"
else
  fail "--take-pacnew failed to remove login.pacnew after commit (rc=$pam_tp_a2_rc out=$pam_tp_a2_out)"
fi
cp -a -- "$pam_tp_dir/a2_before/." "$pam_tp_etc/"
pam_tp_a2_rc=0
pam_tp_a2_out="$(STUB_PACMAN_VERSION="2.41.4-1" run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_a2_rc=$?
pam_tp_a2_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
pam_tp_a2_ok=0
if [[ $pam_tp_a2_rc -eq 0 && "$pam_tp_a2_base" == "$pam_tp_v3_sum" &&
  ! -e "$pam_tp_etc/pam.d/login.pacnew" ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/v3_expected" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/a2_pre_login"; then
  pam_tp_a2_ok=1
fi
# Trailing-newline-tolerant backup match (backup without final newline)
reset_pam_tp_fixture
head -c -1 -- "$pam_tp_etc/pam.d/login.lightxdm.bak" >"$pam_tp_dir/bak_nonl"
mv -- "$pam_tp_dir/bak_nonl" "$pam_tp_etc/pam.d/login.lightxdm.bak"
pam_tp_anl_rc=0
pam_tp_anl_out="$(run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_anl_rc=$?
if [[ $pam_tp_a_ok -eq 1 && $pam_tp_a_replaced_rc -ne 0 && $pam_tp_a2_ok -eq 1 &&
  $pam_tp_anl_rc -eq 0 && ! -e "$pam_tp_etc/pam.d/login.pacnew" ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/v2_expected"; then
  pass "--pam-only --take-pacnew replaces login with .pacnew, keeps rollback copy, re-adds lines, removes .pacnew, and records pam-login-base"
else
  fail "--pam-only --take-pacnew clean takeover (ok=$pam_tp_a_ok/$pam_tp_a2_ok rc=$pam_tp_a_rc/$pam_tp_a2_rc/$pam_tp_anl_rc mode=$pam_tp_a_mode rollback_mode=$pam_tp_a_rollback_mode base=$pam_tp_a_base vs $pam_tp_v2_sum base2=$pam_tp_a2_base vs $pam_tp_v3_sum replaced_rc=$pam_tp_a_replaced_rc out=$pam_tp_a_out / $pam_tp_a2_out / $pam_tp_anl_out)"
fi

# (b) User edit outside lightXDM's lines: refuses, prints unified diff + pacdiff + --pam-only command, files byte-identical
for pam_tp_b_nl in with without; do
  reset_pam_tp_fixture
  printf '# user custom pam rule' >>"$pam_tp_etc/pam.d/login"
  [[ "$pam_tp_b_nl" == without ]] || printf '\n' >>"$pam_tp_etc/pam.d/login"
  cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/b_login_orig"
  cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/b_pacnew_orig"
  pam_tp_b_dry_rc=0
  pam_tp_b_dry_out="$(run_pam_tp_install --pam-only --take-pacnew --dry-run --de i3 2>&1)" || pam_tp_b_dry_rc=$?
  pam_tp_b_dry_sudo_empty=1
  [[ ! -s "$pam_tp_sudo_log" ]] || pam_tp_b_dry_sudo_empty=0
  pam_tp_b_rc=0
  pam_tp_b_out="$(run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_b_rc=$?
  if [[ $pam_tp_b_dry_rc -ne 0 && $pam_tp_b_dry_sudo_empty -eq 1 && $pam_tp_b_rc -ne 0 &&
    "$pam_tp_b_dry_out" == *"--- "* && "$pam_tp_b_dry_out" == *"+++ "* && "$pam_tp_b_dry_out" == *"+# user custom pam rule"* &&
    "$pam_tp_b_dry_out" == *"pacdiff"*"then run: "*" --pam-only --de i3"* &&
    "$pam_tp_b_out" == *"--- "* && "$pam_tp_b_out" == *"+++ "* && "$pam_tp_b_out" == *"+# user custom pam rule"* &&
    "$pam_tp_b_out" == *"pacdiff"*"then run: "*" --pam-only --de i3"* &&
    ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" && ! -e "$pam_tp_etc/lightxdm/pam-login-base" ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/b_login_orig" &&
    cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/b_pacnew_orig"; then
    pass "--pam-only --take-pacnew refuses user edits outside lightXDM lines and leaves files unchanged ($pam_tp_b_nl final newline)"
  else
    fail "--pam-only --take-pacnew user edit refusal $pam_tp_b_nl final newline (dry_rc=$pam_tp_b_dry_rc live_rc=$pam_tp_b_rc dry_sudo_empty=$pam_tp_b_dry_sudo_empty dry=$pam_tp_b_dry_out live=$pam_tp_b_out)"
  fi
done

# (b2) The original backup can already contain local rules. Only the selected keyring comes back.
pam_tp_b2_login="$pam_tp_etc/pam.d/login"
for pam_tp_b2_case in u2f include keyring plasma no-keyring packaged; do
  reset_pam_tp_fixture
  pam_tp_b2_args=(--pam-only --take-pacnew --de i3)
  pam_tp_b2_rule="auth required pam_u2f.so"
  case "$pam_tp_b2_case" in
    include) pam_tp_b2_rule="account include local-account" ;;
    keyring | plasma | no-keyring)
      pam_tp_b2_rule=$'auth optional pam_gnome_keyring.so\nsession optional pam_gnome_keyring.so auto_start'
      [[ "$pam_tp_b2_case" != plasma ]] || pam_tp_b2_args=(--pam-only --take-pacnew --de plasma)
      [[ "$pam_tp_b2_case" != no-keyring ]] || pam_tp_b2_args+=(--no-keyring)
      ;;
  esac
  printf '%s\n' '# auth required pam_other.so' '-auth [success=ok default=bad] /usr/lib/security/pam_nologin.so quiet' \
    "$pam_tp_b2_rule" >>"$pam_tp_b2_login.lightxdm.bak"
  cp -- "$pam_tp_b2_login.lightxdm.bak" "$pam_tp_b2_login"
  if [[ "$pam_tp_b2_case" == u2f ]]; then
    printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam_tp_b2_login"
  elif [[ "$pam_tp_b2_case" == packaged ]]; then
    sha256sum <"$pam_tp_b2_login" | awk '{print $1}' >"$pam_tp_etc/lightxdm/pam-login-base"
  fi
  cp -a -- "$pam_tp_etc" "$pam_tp_dir/b2_$pam_tp_b2_case"
  pam_tp_b2_dry_rc=0 pam_tp_b2_rc=0
  pam_tp_b2_dry="$(run_pam_tp_install "${pam_tp_b2_args[@]}" --dry-run 2>&1)" || pam_tp_b2_dry_rc=$?
  diff -qr -- "$pam_tp_dir/b2_$pam_tp_b2_case" "$pam_tp_etc" || fail "--take-pacnew changed files in preview"
  pam_tp_b2_out="$(run_pam_tp_install "${pam_tp_b2_args[@]}" 2>&1)" || pam_tp_b2_rc=$?
  pam_tp_b2_reason="Refusing --take-pacnew: $pam_tp_b2_login has rules that are older than lightXDM"
  pam_tp_b2_reason+=" and missing in $pam_tp_b2_login.pacnew: ${pam_tp_b2_rule%%$'\n'*}"
  if [[ "$pam_tp_b2_case" == keyring || "$pam_tp_b2_case" == packaged ]]; then
    [[ $pam_tp_b2_dry_rc -eq 0 && "$pam_tp_b2_dry" == *"Would replace "* && $pam_tp_b2_rc -eq 0 &&
      ! -e "$pam_tp_b2_login.pacnew" ]] && grep -Fxq "$PAM_GNOME_KEYRING_AUTH" "$pam_tp_b2_login" &&
      grep -Fxq "$PAM_GNOME_KEYRING_SESSION" "$pam_tp_b2_login" && {
        pass "--take-pacnew accepts an older rule it restores or the package supplied ($pam_tp_b2_case)"
        continue
      }
  elif [[ $pam_tp_b2_dry_rc -eq 1 && $pam_tp_b2_rc -eq 1 && "$pam_tp_b2_dry" == *"$pam_tp_b2_reason"* &&
    "$pam_tp_b2_out" == *"$pam_tp_b2_reason"* && "${pam_tp_b2_dry##*then run: }" == "${pam_tp_b2_out##*then run: }" ]] &&
    diff -qr -- "$pam_tp_dir/b2_$pam_tp_b2_case" "$pam_tp_etc"; then
    # Merge by hand, keep the rule and run the command that the refusal names.
    printf '%s\n' "$pam_tp_b2_rule" >>"$pam_tp_b2_login.pacnew"
    mv -- "$pam_tp_b2_login.pacnew" "$pam_tp_b2_login"
    read -r -a pam_tp_b2_args <<<"--pam-only${pam_tp_b2_out##*then run: * --pam-only}"
    pam_tp_b2_lines=("$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION")
    [[ "$pam_tp_b2_case" != plasma ]] || pam_tp_b2_lines=("$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION")
    [[ "$pam_tp_b2_case" != no-keyring ]] || pam_tp_b2_lines=()
    cp -- "$pam_tp_b2_login" "$pam_tp_dir/b2_merged"
    [[ ${#pam_tp_b2_lines[@]} -eq 0 ]] || printf '%s\n' "${pam_tp_b2_lines[@]}" >>"$pam_tp_dir/b2_merged"
    pam_tp_b2_rc=0
    pam_tp_b2_out+=$'\n'"$(run_pam_tp_install "${pam_tp_b2_args[@]}" 2>&1)" || pam_tp_b2_rc=$?
    if [[ $pam_tp_b2_rc -eq 0 ]] && diff -- "$pam_tp_dir/b2_merged" "$pam_tp_b2_login"; then
      pass "--take-pacnew names an older rule it would drop and the command for the merged file ($pam_tp_b2_case)"
      continue
    fi
  fi
  fail "--take-pacnew older rule ($pam_tp_b2_case) dry=$pam_tp_b2_dry_rc live=$pam_tp_b2_rc $pam_tp_b2_dry / $pam_tp_b2_out"
done

# (c) Missing, symlinked, or unreadable backup: refuses with "cannot tell" and leaves files unchanged
reset_pam_tp_fixture
rm -f -- "$pam_tp_etc/pam.d/login.lightxdm.bak"
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/c_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/c_pacnew_orig"
pam_tp_c_dry_rc=0
pam_tp_c_dry_out="$(run_pam_tp_install --pam-only --take-pacnew --dry-run --de i3 2>&1)" || pam_tp_c_dry_rc=$?
pam_tp_c_dry_sudo_empty=1
[[ ! -s "$pam_tp_sudo_log" ]] || pam_tp_c_dry_sudo_empty=0
pam_tp_c_rc=0
pam_tp_c_out="$(run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_c_rc=$?
# Symlink backup refusal
ln -s "$pam_tp_dir/c_login_orig" "$pam_tp_etc/pam.d/login.lightxdm.bak"
pam_tp_csym_rc=0
pam_tp_csym_out="$(run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_csym_rc=$?
rm -f -- "$pam_tp_etc/pam.d/login.lightxdm.bak"
pam_tp_cunr_ok=1
if [[ $EUID -ne 0 ]]; then
  write_stock_login "$pam_tp_etc/pam.d/login.lightxdm.bak"
  chmod 000 "$pam_tp_etc/pam.d/login.lightxdm.bak"
  : >"$pam_tp_sudo_log"
  pam_tp_cunr_dry_rc=0
  pam_tp_cunr_dry_out="$(run_pam_tp_install --pam-only --take-pacnew --dry-run --de i3 2>&1)" || pam_tp_cunr_dry_rc=$?
  pam_tp_cunr_live_rc=0
  pam_tp_cunr_live_out="$(run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_cunr_live_rc=$?
  chmod 644 "$pam_tp_etc/pam.d/login.lightxdm.bak"
  if [[ $pam_tp_cunr_dry_rc -ne 0 && "$pam_tp_cunr_dry_out" == *"cannot tell"* && "$pam_tp_cunr_dry_out" == *"needs root"* &&
    $pam_tp_cunr_live_rc -ne 0 && "$pam_tp_cunr_live_out" == *"cannot tell"* ]]; then
    :
  else
    pam_tp_cunr_ok=0
  fi
fi
if [[ $pam_tp_c_dry_rc -ne 0 && $pam_tp_c_dry_sudo_empty -eq 1 && $pam_tp_c_rc -ne 0 &&
  "$pam_tp_c_dry_out" == *"cannot tell"* && "$pam_tp_c_out" == *"cannot tell"* &&
  "$pam_tp_c_out" == *"pacdiff"*"then run: "*" --pam-only --de i3"* &&
  $pam_tp_csym_rc -ne 0 && "$pam_tp_csym_out" == *"cannot tell"* && $pam_tp_cunr_ok -eq 1 &&
  ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" && ! -e "$pam_tp_etc/lightxdm/pam-login-base" ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/c_login_orig" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/c_pacnew_orig"; then
  pass "--pam-only --take-pacnew refuses missing, symlinked, or unreadable backup with cannot tell"
else
  fail "--pam-only --take-pacnew missing/unreadable backup (dry_rc=$pam_tp_c_dry_rc live_rc=$pam_tp_c_rc sym_rc=$pam_tp_csym_rc unr_ok=$pam_tp_cunr_ok dry=$pam_tp_c_dry_out live=$pam_tp_c_out sym=$pam_tp_csym_out)"
fi

# (d) --dry-run on a clean takeover: previews replacement and lines to add, no writes, no sudo;
# also --take-pacnew without --pam-only is refused without sudo.
reset_pam_tp_fixture
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/d_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/d_pacnew_orig"
pam_tp_d_rc=0
pam_tp_d_out="$(run_pam_tp_install --pam-only --take-pacnew --dry-run --de i3 2>&1)" || pam_tp_d_rc=$?
pam_tp_d_nopam_rc=0
pam_tp_d_nopam_out="$(run_pam_tp_install --take-pacnew --de i3 2>&1)" || pam_tp_d_nopam_rc=$?
if [[ $pam_tp_d_rc -eq 0 && ! -s "$pam_tp_sudo_log" &&
  "$pam_tp_d_out" == *"Would replace $pam_tp_etc/pam.d/login with $pam_tp_etc/pam.d/login.pacnew"* &&
  "$pam_tp_d_out" == *"$PAM_GNOME_KEYRING_AUTH"* && "$pam_tp_d_out" == *"$PAM_GNOME_KEYRING_SESSION"* &&
  $pam_tp_d_nopam_rc -ne 0 && "$pam_tp_d_nopam_out" == *"--take-pacnew requires --pam-only"* &&
  ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" && ! -e "$pam_tp_etc/lightxdm/pam-login-base" ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/d_login_orig" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/d_pacnew_orig"; then
  pass "--pam-only --take-pacnew --dry-run writes nothing and invokes no sudo (and --take-pacnew requires --pam-only)"
else
  fail "--pam-only --take-pacnew --dry-run (rc=$pam_tp_d_rc nopam_rc=$pam_tp_d_nopam_rc sudo=$(cat "$pam_tp_sudo_log" 2>/dev/null) out=$pam_tp_d_out nopam=$pam_tp_d_nopam_out)"
fi

# (e) Invalid .pacnew: symlink, empty file, missing active auth rule, non-regular file (directory), or missing
pam_tp_e_ok=1
pam_tp_e_report=""
for pam_tp_e_case in symlink empty noauth dir missing; do
  reset_pam_tp_fixture
  cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/e_login_orig"
  rm -rf -- "$pam_tp_etc/pam.d/login.pacnew"
  case "$pam_tp_e_case" in
    symlink)
      write_tp_pacnew "$pam_tp_dir/e_target" "symlink target"
      ln -s "$pam_tp_dir/e_target" "$pam_tp_etc/pam.d/login.pacnew"
      pam_tp_e_want="symlink"
      ;;
    empty)
      : >"$pam_tp_etc/pam.d/login.pacnew"
      pam_tp_e_want="empty"
      ;;
    noauth)
      printf '#%%PAM-1.0\n# no auth rule here\n%s\nsession include system-local-login\n' "$PAM_GNOME_KEYRING_AUTH" >"$pam_tp_etc/pam.d/login.pacnew"
      pam_tp_e_want="missing an active authentication rule"
      ;;
    dir)
      mkdir "$pam_tp_etc/pam.d/login.pacnew"
      pam_tp_e_want="not a regular file"
      ;;
    missing)
      pam_tp_e_want="does not exist"
      ;;
  esac
  pam_tp_e_rc=0
  pam_tp_e_out="$(run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_e_rc=$?
  if [[ $pam_tp_e_rc -eq 0 || "$pam_tp_e_out" != *"$pam_tp_e_want"* ||
    "$pam_tp_e_out" != *"pacdiff"*"then run: "*" --pam-only --de i3"* ||
    -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" || -e "$pam_tp_etc/lightxdm/pam-login-base" ]] ||
    ! cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/e_login_orig"; then
    pam_tp_e_ok=0
    pam_tp_e_report+=" [$pam_tp_e_case: rc=$pam_tp_e_rc out=$pam_tp_e_out]"
  fi
done
if [[ $pam_tp_e_ok -eq 1 ]]; then
  pass "--pam-only --take-pacnew refuses symlink, empty, auth-less, non-regular, and missing .pacnew without writes"
else
  fail "--pam-only --take-pacnew invalid .pacnew:$pam_tp_e_report"
fi

# (f) Complete 4-line GNOME block plus kwallet lines are both stripped (and an edited GNOME block is refused)
reset_pam_tp_fixture
cat >"$pam_tp_etc/pam.d/login" <<EOF
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
$GNOME_PAM_MARKER
$GNOME_PAM_TTY_GATE
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
password   include      system-local-login
$PAM_KWALLET_AUTH
$PAM_KWALLET_SESSION
EOF
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/f_v2"
pam_tp_f_v2_sum="$(sha256sum <"$pam_tp_dir/f_v2" | awk '{print $1}')"
pam_tp_f_rc=0
pam_tp_f_out="$(run_pam_tp_install --pam-only --take-pacnew --de gnome 2>&1)" || pam_tp_f_rc=$?
pam_tp_f_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
pam_tp_f_clean_ok=0
if [[ $pam_tp_f_rc -eq 0 && ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
  "$pam_tp_f_base" == "$pam_tp_f_v2_sum" && -f "$pam_tp_etc/lightxdm/gnome-session-type.conf" ]] &&
  grep -Fq -- '# updated util-linux v2' "$pam_tp_etc/pam.d/login" &&
  grep -Fxq -- "$GNOME_PAM_MARKER" "$pam_tp_etc/pam.d/login" &&
  grep -Fxq -- "$GNOME_PAM_TTY_GATE" "$pam_tp_etc/pam.d/login" &&
  grep -Fxq -- "session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser" "$pam_tp_etc/pam.d/login" &&
  grep -Fxq -- "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf" "$pam_tp_etc/pam.d/login" &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pam_tp_etc/pam.d/login" &&
  grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$pam_tp_etc/pam.d/login" &&
  ! grep -q 'pam_kwallet5\.so' "$pam_tp_etc/pam.d/login"; then
  pam_tp_f_clean_ok=1
fi
# Edited GNOME block (missing env line) must NOT be stripped and must refuse with diff
reset_pam_tp_fixture
cat >"$pam_tp_etc/pam.d/login" <<EOF
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
$GNOME_PAM_MARKER
$GNOME_PAM_TTY_GATE
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    include      system-local-login
password   include      system-local-login
$PAM_KWALLET_AUTH
$PAM_KWALLET_SESSION
EOF
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f_edited_orig"
pam_tp_f_edit_rc=0
pam_tp_f_edit_out="$(run_pam_tp_install --pam-only --take-pacnew --de gnome 2>&1)" || pam_tp_f_edit_rc=$?
if [[ $pam_tp_f_clean_ok -eq 1 && $pam_tp_f_edit_rc -ne 0 &&
  "$pam_tp_f_edit_out" == *"+$GNOME_PAM_MARKER"* &&
  "$pam_tp_f_edit_out" == *"pacdiff"*"then run: "*" --pam-only --de gnome"* ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f_edited_orig" &&
  [[ -f "$pam_tp_etc/pam.d/login.pacnew" ]]; then
  pass "--pam-only --take-pacnew strips complete 4-line GNOME block plus kwallet lines and refuses an edited GNOME block"
else
  fail "--pam-only --take-pacnew GNOME+kwallet strip (clean_ok=$pam_tp_f_clean_ok rc=$pam_tp_f_rc edit_rc=$pam_tp_f_edit_rc base=$pam_tp_f_base vs $pam_tp_f_v2_sum out=$pam_tp_f_out edit_out=$pam_tp_f_edit_out)"
fi

pam_tp_read_note_cmd() {
  local note_out="" arg=""
  pam_tp_note_rc=0
  note_out="$(env LOGIN_FILE="$pam_tp_etc/pam.d/login" \
    PAM_KEYRING_STATE="$pam_tp_etc/lightxdm/pam-keyring" \
    GNOME_SESSION_TYPE_DEST="$pam_tp_etc/lightxdm/gnome-session-type.conf" \
    sh "$REPO_ROOT/pam/login-pacnew-note.sh" 2>&1)" || pam_tp_note_rc=$?
  pam_tp_note_cmd=""
  if [[ "$note_out" == *"with: lightxdm-install "* ]]; then
    pam_tp_note_cmd="${note_out##*with: }"
  fi
  pam_tp_note_preview_args=()
  pam_tp_note_live_args=()
  if [[ "$pam_tp_note_cmd" == "lightxdm-install "* ]]; then
    read -r -a pam_tp_note_preview_args <<<"${pam_tp_note_cmd#lightxdm-install }" || true
    for arg in "${pam_tp_note_preview_args[@]}"; do
      if [[ "$arg" != --dry-run ]]; then
        pam_tp_note_live_args+=("$arg")
      fi
    done
  fi
}

# (f2) GNOME-only --no-keyring setup: the pacnew hook's preview command and its live equivalent retain
# saved no_keyring=1, restore the 4-line GNOME block, and create no keyring record or keyring rules.
reset_pam_tp_fixture
cat >"$pam_tp_etc/pam.d/login" <<EOF
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
$GNOME_PAM_MARKER
$GNOME_PAM_TTY_GATE
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
password   include      system-local-login
EOF
rm -f -- "$pam_tp_etc/lightxdm/pam-keyring"
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$pam_tp_etc/lightxdm/gnome-session-type.conf"
mkdir -p "$pam_tp_state/lightxdm"
printf 'de=gnome\nno_packages=1\nno_keyring=1\n' >"$pam_tp_state/lightxdm/install-choices"
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/fnk_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/fnk_v2"
pam_tp_fnk_v2_sum="$(sha256sum <"$pam_tp_dir/fnk_v2" | awk '{print $1}')"
# --status and --doctor name the same preview; without the saved choice the missing keyring lines and record decide.
pam_tp_fnk_hint_report=""
for pam_tp_fnk_hint_choices in $'de=gnome\nno_packages=1\n' $'de=gnome\nno_packages=1\nno_keyring=1\n'; do
  printf '%s' "$pam_tp_fnk_hint_choices" >"$pam_tp_state/lightxdm/install-choices"
  for pam_tp_fnk_hint_mode in --status --doctor; do
    pam_tp_fnk_hint_out="$(run_pam_tp_install "$pam_tp_fnk_hint_mode" 2>&1)" || true
    if [[ "$pam_tp_fnk_hint_out" != *"preview automatic takeover with: "*"install.sh --pam-only --take-pacnew --no-keyring --dry-run)"* ]]; then
      pam_tp_fnk_hint_report+=" [$pam_tp_fnk_hint_mode, choices ${pam_tp_fnk_hint_choices//$'\n'/ }: $pam_tp_fnk_hint_out]"
    fi
  done
done
if [[ -z "$pam_tp_fnk_hint_report" ]]; then
  pass "--status and --doctor keep --no-keyring in the --take-pacnew preview they name when keyring unlock is off"
else
  fail "--take-pacnew preview named without keyring unlock:$pam_tp_fnk_hint_report"
fi
pam_tp_read_note_cmd
pam_tp_fnk_dry_rc=1
pam_tp_fnk_dry_out=""
pam_tp_fnk_dry_ok=0
if [[ ${#pam_tp_note_preview_args[@]} -gt 0 ]]; then
  pam_tp_fnk_dry_rc=0
  pam_tp_fnk_dry_out="$(run_pam_tp_install "${pam_tp_note_preview_args[@]}" 2>&1)" || pam_tp_fnk_dry_rc=$?
  if [[ $pam_tp_fnk_dry_rc -eq 0 && ! -s "$pam_tp_sudo_log" &&
    "$pam_tp_fnk_dry_out" == *"Desktop: gnome (--pam-only:"* &&
    "$pam_tp_fnk_dry_out" == *"Would replace $pam_tp_etc/pam.d/login with $pam_tp_etc/pam.d/login.pacnew"* &&
    "$pam_tp_fnk_dry_out" == *"PAM keyring: skipped (--no-keyring)"* &&
    "$pam_tp_fnk_dry_out" == *"$GNOME_PAM_MARKER"* &&
    "$pam_tp_fnk_dry_out" != *"pam_gnome_keyring.so"* &&
    "$pam_tp_fnk_dry_out" != *"pam_kwallet5.so"* &&
    ! -e "$pam_tp_etc/lightxdm/pam-keyring" &&
    ! -e "$pam_tp_etc/lightxdm/pam-login-base" &&
    ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" &&
    "$(cat -- "$pam_tp_state/lightxdm/install-choices" 2>/dev/null || true)" == $'de=gnome\nno_packages=1\nno_keyring=1' ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/fnk_login_orig" &&
    cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/fnk_v2"; then
    pam_tp_fnk_dry_ok=1
  fi
fi
pam_tp_fnk_live_rc=1
pam_tp_fnk_live_out=""
pam_tp_fnk_base=""
pam_tp_fnk_choices=""
pam_tp_fnk_live_ok=0
if [[ ${#pam_tp_note_live_args[@]} -gt 0 ]]; then
  pam_tp_fnk_live_rc=0
  pam_tp_fnk_live_out="$(run_pam_tp_install "${pam_tp_note_live_args[@]}" 2>&1)" || pam_tp_fnk_live_rc=$?
  pam_tp_fnk_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
  pam_tp_fnk_choices="$(cat -- "$pam_tp_state/lightxdm/install-choices" 2>/dev/null || true)"
  if [[ $pam_tp_fnk_live_rc -eq 0 && ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
    "$pam_tp_fnk_base" == "$pam_tp_fnk_v2_sum" &&
    -f "$pam_tp_etc/lightxdm/gnome-session-type.conf" &&
    ! -e "$pam_tp_etc/lightxdm/pam-keyring" &&
    "$pam_tp_fnk_choices" == $'de=gnome\nno_packages=1\nno_keyring=1' ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/fnk_login_orig" &&
    grep -Fq -- '# updated util-linux v2' "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$GNOME_PAM_MARKER" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$GNOME_PAM_TTY_GATE" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf" "$pam_tp_etc/pam.d/login" &&
    ! grep -Eq 'pam_(gnome_keyring|kwallet5)\.so' "$pam_tp_etc/pam.d/login"; then
    pam_tp_fnk_live_ok=1
  fi
fi
if [[ $pam_tp_note_rc -eq 0 &&
  "$pam_tp_note_cmd" == "lightxdm-install --pam-only --take-pacnew --dry-run" &&
  $pam_tp_fnk_dry_ok -eq 1 && $pam_tp_fnk_live_ok -eq 1 ]]; then
  pass "--pam-only --take-pacnew (from GNOME-only hook reminder) preserves no_keyring=1, restores GNOME block, and creates no keyring state or rules"
else
  fail "--pam-only --take-pacnew without keyring unlock, GNOME-only (note_rc=$pam_tp_note_rc cmd=$pam_tp_note_cmd dry_ok=$pam_tp_fnk_dry_ok dry_rc=$pam_tp_fnk_dry_rc live_ok=$pam_tp_fnk_live_ok live_rc=$pam_tp_fnk_live_rc base=$pam_tp_fnk_base vs $pam_tp_fnk_v2_sum choices=$pam_tp_fnk_choices dry=$pam_tp_fnk_dry_out live=$pam_tp_fnk_live_out)"
fi

# (f3) Stale pam-keyring record on a non-GNOME --no-keyring setup (e.g. after a --no-keyring --autologin reinstall):
# the preview the pacnew hook prints and its live equivalent preserve no_keyring=1
# and leave no keyring rules or GNOME session-type block in login. The live run drops the stale record.
reset_pam_tp_fixture
printf 'gnome\n' >"$pam_tp_etc/lightxdm/pam-keyring"
rm -f -- "$pam_tp_etc/lightxdm/gnome-session-type.conf"
mkdir -p "$pam_tp_state/lightxdm"
printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$pam_tp_state/lightxdm/install-choices"
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f3_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/f3_v2"
pam_tp_f3_v2_sum="$(sha256sum <"$pam_tp_dir/f3_v2" | awk '{print $1}')"
pam_tp_read_note_cmd
pam_tp_f3_dry_rc=1
pam_tp_f3_dry_out=""
pam_tp_f3_dry_ok=0
if [[ ${#pam_tp_note_preview_args[@]} -gt 0 ]]; then
  pam_tp_f3_dry_rc=0
  pam_tp_f3_dry_out="$(run_pam_tp_install "${pam_tp_note_preview_args[@]}" 2>&1)" || pam_tp_f3_dry_rc=$?
  if [[ $pam_tp_f3_dry_rc -eq 0 && ! -s "$pam_tp_sudo_log" &&
    "$pam_tp_f3_dry_out" == *"Desktop: xfce (--pam-only:"* &&
    "$pam_tp_f3_dry_out" == *"Would replace $pam_tp_etc/pam.d/login with $pam_tp_etc/pam.d/login.pacnew"* &&
    "$pam_tp_f3_dry_out" == *$'\n'"PAM keyring: skipped (--no-keyring)"$'\n'"  remove record: $pam_tp_etc/lightxdm/pam-keyring (no keyring lines in the login file)"$'\n'* &&
    -e "$pam_tp_etc/lightxdm/pam-keyring" &&
    "$pam_tp_f3_dry_out" != *"pam_gnome_keyring.so"* &&
    "$pam_tp_f3_dry_out" != *"pam_kwallet5.so"* &&
    "$pam_tp_f3_dry_out" != *"$GNOME_PAM_MARKER"* &&
    ! -e "$pam_tp_etc/lightxdm/gnome-session-type.conf" &&
    ! -e "$pam_tp_etc/lightxdm/pam-login-base" &&
    ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" &&
    "$(cat -- "$pam_tp_state/lightxdm/install-choices" 2>/dev/null || true)" == $'de=xfce\nno_packages=1\nno_keyring=1' ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f3_login_orig" &&
    cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/f3_v2"; then
    pam_tp_f3_dry_ok=1
  fi
fi
pam_tp_f3_live_rc=1
pam_tp_f3_live_out=""
pam_tp_f3_base=""
pam_tp_f3_choices=""
pam_tp_f3_live_ok=0
if [[ ${#pam_tp_note_live_args[@]} -gt 0 ]]; then
  pam_tp_f3_live_rc=0
  pam_tp_f3_live_out="$(run_pam_tp_install "${pam_tp_note_live_args[@]}" 2>&1)" || pam_tp_f3_live_rc=$?
  pam_tp_f3_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
  pam_tp_f3_choices="$(cat -- "$pam_tp_state/lightxdm/install-choices" 2>/dev/null || true)"
  if [[ $pam_tp_f3_live_rc -eq 0 && ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
    "$pam_tp_f3_base" == "$pam_tp_f3_v2_sum" &&
    ! -e "$pam_tp_etc/lightxdm/gnome-session-type.conf" &&
    ! -e "$pam_tp_etc/lightxdm/pam-keyring" &&
    "$pam_tp_f3_live_out" == *"=> Removed the keyring record $pam_tp_etc/lightxdm/pam-keyring: $pam_tp_etc/pam.d/login has no keyring lines."* &&
    "$pam_tp_f3_choices" == $'de=xfce\nno_packages=1\nno_keyring=1' ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/f3_login_orig" &&
    cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f3_v2" &&
    ! grep -Eq 'pam_(gnome_keyring|kwallet5)\.so' "$pam_tp_etc/pam.d/login"; then
    pam_tp_f3_live_ok=1
  fi
fi
if [[ $pam_tp_note_rc -eq 0 &&
  "$pam_tp_note_cmd" == "lightxdm-install --pam-only --take-pacnew --dry-run" &&
  $pam_tp_f3_dry_ok -eq 1 && $pam_tp_f3_live_ok -eq 1 ]]; then
  pass "--pam-only --take-pacnew (from stale-record non-GNOME hook reminder) preserves no_keyring=1 and adds no keyring rules"
else
  fail "--pam-only --take-pacnew without keyring unlock, stale-record non-GNOME (note_rc=$pam_tp_note_rc cmd=$pam_tp_note_cmd dry_ok=$pam_tp_f3_dry_ok dry_rc=$pam_tp_f3_dry_rc live_ok=$pam_tp_f3_live_ok live_rc=$pam_tp_f3_live_rc base=$pam_tp_f3_base vs $pam_tp_f3_v2_sum choices=$pam_tp_f3_choices dry=$pam_tp_f3_dry_out live=$pam_tp_f3_live_out)"
fi

# (f4) Stale pam-keyring record on a GNOME --no-keyring setup (both pam-keyring and gnome-session-type.conf exist):
# the preview the pacnew hook prints and its live equivalent preserve no_keyring=1,
# restore the 4-line GNOME block, and add no keyring rules. The live run drops the stale record, so --doctor of a second
# account misses no keyring lines.
reset_pam_tp_fixture
cat >"$pam_tp_etc/pam.d/login" <<EOF
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
$GNOME_PAM_MARKER
$GNOME_PAM_TTY_GATE
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
password   include      system-local-login
$PAM_GNOME_KEYRING_AUTH
$PAM_GNOME_KEYRING_SESSION
EOF
printf 'gnome\n' >"$pam_tp_etc/lightxdm/pam-keyring"
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$pam_tp_etc/lightxdm/gnome-session-type.conf"
mkdir -p "$pam_tp_state/lightxdm"
printf 'de=gnome\nno_packages=1\nno_keyring=1\n' >"$pam_tp_state/lightxdm/install-choices"
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f4_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/f4_v2"
pam_tp_f4_v2_sum="$(sha256sum <"$pam_tp_dir/f4_v2" | awk '{print $1}')"
pam_tp_read_note_cmd
pam_tp_f4_dry_rc=1
pam_tp_f4_dry_out=""
pam_tp_f4_dry_ok=0
if [[ ${#pam_tp_note_preview_args[@]} -gt 0 ]]; then
  pam_tp_f4_dry_rc=0
  pam_tp_f4_dry_out="$(run_pam_tp_install "${pam_tp_note_preview_args[@]}" 2>&1)" || pam_tp_f4_dry_rc=$?
  if [[ $pam_tp_f4_dry_rc -eq 0 && ! -s "$pam_tp_sudo_log" &&
    "$pam_tp_f4_dry_out" == *"Desktop: gnome (--pam-only:"* &&
    "$pam_tp_f4_dry_out" == *"Would replace $pam_tp_etc/pam.d/login with $pam_tp_etc/pam.d/login.pacnew"* &&
    "$pam_tp_f4_dry_out" == *$'\n'"PAM keyring: skipped (--no-keyring)"$'\n'"  remove record: $pam_tp_etc/lightxdm/pam-keyring (no keyring lines in the login file)"$'\n'* &&
    -e "$pam_tp_etc/lightxdm/pam-keyring" &&
    "$pam_tp_f4_dry_out" == *"$GNOME_PAM_MARKER"* &&
    "$pam_tp_f4_dry_out" != *"pam_gnome_keyring.so"* &&
    "$pam_tp_f4_dry_out" != *"pam_kwallet5.so"* &&
    ! -e "$pam_tp_etc/lightxdm/pam-login-base" &&
    ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" &&
    "$(cat -- "$pam_tp_state/lightxdm/install-choices" 2>/dev/null || true)" == $'de=gnome\nno_packages=1\nno_keyring=1' ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f4_login_orig" &&
    cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/f4_v2"; then
    pam_tp_f4_dry_ok=1
  fi
fi
pam_tp_f4_live_rc=1
pam_tp_f4_live_out=""
pam_tp_f4_base=""
pam_tp_f4_choices=""
pam_tp_f4_live_ok=0
if [[ ${#pam_tp_note_live_args[@]} -gt 0 ]]; then
  pam_tp_f4_live_rc=0
  pam_tp_f4_live_out="$(run_pam_tp_install "${pam_tp_note_live_args[@]}" 2>&1)" || pam_tp_f4_live_rc=$?
  pam_tp_f4_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
  pam_tp_f4_choices="$(cat -- "$pam_tp_state/lightxdm/install-choices" 2>/dev/null || true)"
  if [[ $pam_tp_f4_live_rc -eq 0 && ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
    "$pam_tp_f4_base" == "$pam_tp_f4_v2_sum" &&
    -f "$pam_tp_etc/lightxdm/gnome-session-type.conf" &&
    ! -e "$pam_tp_etc/lightxdm/pam-keyring" &&
    "$pam_tp_f4_live_out" == *"=> Removed the keyring record $pam_tp_etc/lightxdm/pam-keyring: $pam_tp_etc/pam.d/login has no keyring lines."* &&
    "$pam_tp_f4_choices" == $'de=gnome\nno_packages=1\nno_keyring=1' ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/f4_login_orig" &&
    grep -Fq -- '# updated util-linux v2' "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$GNOME_PAM_MARKER" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$GNOME_PAM_TTY_GATE" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf" "$pam_tp_etc/pam.d/login" &&
    ! grep -Eq 'pam_(gnome_keyring|kwallet5)\.so' "$pam_tp_etc/pam.d/login"; then
    pam_tp_f4_live_ok=1
  fi
fi
printf '54321\n' >"$pam_tp_etc/lightxdm/owner-uid"
rm -f -- "$pam_tp_state/lightxdm/install-choices"
pam_tp_f4_doctor="$(run_pam_tp_install --doctor 2>&1 || true)"
[[ "$pam_tp_f4_doctor" == *"Machine login owner: UID 54321."* && "$pam_tp_f4_doctor" != *"keyring lines missing"* ]] || pam_tp_f4_live_ok=0
if [[ $pam_tp_note_rc -eq 0 &&
  "$pam_tp_note_cmd" == "lightxdm-install --pam-only --take-pacnew --dry-run" &&
  $pam_tp_f4_dry_ok -eq 1 && $pam_tp_f4_live_ok -eq 1 ]]; then
  pass "--pam-only --take-pacnew (from stale-record GNOME hook reminder) preserves no_keyring=1, restores GNOME block, and adds no keyring rules"
else
  fail "--pam-only --take-pacnew without keyring unlock, stale-record GNOME (note_rc=$pam_tp_note_rc cmd=$pam_tp_note_cmd dry_ok=$pam_tp_f4_dry_ok dry_rc=$pam_tp_f4_dry_rc live_ok=$pam_tp_f4_live_ok live_rc=$pam_tp_f4_live_rc base=$pam_tp_f4_base vs $pam_tp_f4_v2_sum choices=$pam_tp_f4_choices dry=$pam_tp_f4_dry_out live=$pam_tp_f4_live_out doctor=$pam_tp_f4_doctor)"
fi

# (f5) Keyring-enabled owner retains the existing takeover route from the record-present hook reminder.
reset_pam_tp_fixture
cat >"$pam_tp_etc/pam.d/login" <<EOF
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
$GNOME_PAM_MARKER
$GNOME_PAM_TTY_GATE
session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf
session    include      system-local-login
password   include      system-local-login
$PAM_GNOME_KEYRING_AUTH
$PAM_GNOME_KEYRING_SESSION
EOF
printf 'gnome\n' >"$pam_tp_etc/lightxdm/pam-keyring"
printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$pam_tp_etc/lightxdm/gnome-session-type.conf"
mkdir -p "$pam_tp_state/lightxdm"
printf 'de=gnome\nno_packages=1\nkeyring=gnome\nno_keyring=0\n' >"$pam_tp_state/lightxdm/install-choices"
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f5_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/f5_v2"
pam_tp_f5_v2_sum="$(sha256sum <"$pam_tp_dir/f5_v2" | awk '{print $1}')"
pam_tp_f5_note_rc=0
pam_tp_f5_note_out="$(env LOGIN_FILE="$pam_tp_etc/pam.d/login" \
  PAM_KEYRING_STATE="$pam_tp_etc/lightxdm/pam-keyring" \
  GNOME_SESSION_TYPE_DEST="$pam_tp_etc/lightxdm/gnome-session-type.conf" \
  sh "$REPO_ROOT/pam/login-pacnew-note.sh" 2>&1)" || pam_tp_f5_note_rc=$?
pam_tp_f5_kr_cmd=""
while IFS= read -r pam_tp_f5_line; do
  if [[ "$pam_tp_f5_line" == *"with: lightxdm-install "* ]]; then
    pam_tp_f5_cmd="${pam_tp_f5_line##*with: }"
    if [[ "$pam_tp_f5_cmd" != *" --no-keyring "* ]]; then
      pam_tp_f5_kr_cmd="$pam_tp_f5_cmd"
    fi
  fi
done <<<"$pam_tp_f5_note_out"
pam_tp_f5_preview_args=()
pam_tp_f5_live_args=()
if [[ "$pam_tp_f5_kr_cmd" == "lightxdm-install "* ]]; then
  read -r -a pam_tp_f5_preview_args <<<"${pam_tp_f5_kr_cmd#lightxdm-install }" || true
  for pam_tp_f5_arg in "${pam_tp_f5_preview_args[@]}"; do
    if [[ "$pam_tp_f5_arg" != --dry-run ]]; then
      pam_tp_f5_live_args+=("$pam_tp_f5_arg")
    fi
  done
fi
pam_tp_f5_dry_rc=1
pam_tp_f5_dry_out=""
pam_tp_f5_dry_ok=0
if [[ ${#pam_tp_f5_preview_args[@]} -gt 0 ]]; then
  pam_tp_f5_dry_rc=0
  pam_tp_f5_dry_out="$(run_pam_tp_install "${pam_tp_f5_preview_args[@]}" 2>&1)" || pam_tp_f5_dry_rc=$?
  if [[ $pam_tp_f5_dry_rc -eq 0 && ! -s "$pam_tp_sudo_log" &&
    "$pam_tp_f5_dry_out" == *"Desktop: gnome (--pam-only:"* &&
    "$pam_tp_f5_dry_out" == *"Would replace $pam_tp_etc/pam.d/login with $pam_tp_etc/pam.d/login.pacnew"* &&
    "$pam_tp_f5_dry_out" == *"$PAM_GNOME_KEYRING_AUTH"* &&
    "$pam_tp_f5_dry_out" == *"$PAM_GNOME_KEYRING_SESSION"* &&
    "$pam_tp_f5_dry_out" == *"$GNOME_PAM_MARKER"* &&
    ! -e "$pam_tp_etc/lightxdm/pam-login-base" &&
    ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/f5_login_orig" &&
    cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/f5_v2"; then
    pam_tp_f5_dry_ok=1
  fi
fi
pam_tp_f5_live_rc=1
pam_tp_f5_live_out=""
pam_tp_f5_base=""
pam_tp_f5_choices=""
pam_tp_f5_live_ok=0
if [[ ${#pam_tp_f5_live_args[@]} -gt 0 ]]; then
  pam_tp_f5_live_rc=0
  pam_tp_f5_live_out="$(run_pam_tp_install "${pam_tp_f5_live_args[@]}" 2>&1)" || pam_tp_f5_live_rc=$?
  pam_tp_f5_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
  pam_tp_f5_choices="$(cat -- "$pam_tp_state/lightxdm/install-choices" 2>/dev/null || true)"
  if [[ $pam_tp_f5_live_rc -eq 0 && ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
    "$pam_tp_f5_base" == "$pam_tp_f5_v2_sum" &&
    -f "$pam_tp_etc/lightxdm/gnome-session-type.conf" &&
    "$pam_tp_f5_choices" == $'de=gnome\nno_packages=1\nkeyring=gnome\nno_keyring=0' ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/f5_login_orig" &&
    grep -Fq -- '# updated util-linux v2' "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$GNOME_PAM_MARKER" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$GNOME_PAM_TTY_GATE" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_SESSION" "$pam_tp_etc/pam.d/login"; then
    pam_tp_f5_live_ok=1
  fi
fi
if [[ $pam_tp_f5_note_rc -eq 0 &&
  "$pam_tp_f5_kr_cmd" == "lightxdm-install --pam-only --take-pacnew --dry-run" &&
  $pam_tp_f5_dry_ok -eq 1 && $pam_tp_f5_live_ok -eq 1 ]]; then
  pass "--pam-only --take-pacnew (from record-present hook reminder) retains keyring-enabled takeover route"
else
  fail "--pam-only --take-pacnew keyring-enabled hook reminder (note_rc=$pam_tp_f5_note_rc kr_cmd=$pam_tp_f5_kr_cmd dry_ok=$pam_tp_f5_dry_ok dry_rc=$pam_tp_f5_dry_rc live_ok=$pam_tp_f5_live_ok live_rc=$pam_tp_f5_live_rc base=$pam_tp_f5_base vs $pam_tp_f5_v2_sum choices=$pam_tp_f5_choices dry=$pam_tp_f5_dry_out live=$pam_tp_f5_live_out)"
fi

# (f6) Without --keyring or --no-keyring, the takeover for the saved desktop leaves keyring unlock off while it is off and
# names the command that switches it on. Every other row writes the lines of its backend and says nothing about it.
pam_tp_f6_report=""
pam_tp_f6_note="=> Keyring unlock stays off (--no-keyring). To switch it on, run: $CMD_INSTALL"
pam_tp_f6_lines() { grep -E 'pam_gnome_keyring|pam_kwallet5' "$pam_tp_etc/pam.d/login" || true; }
# Each row: name|saved choices|options of the run|options of the named command (none: no note)|backend of the lines
for pam_tp_f6_row in "GNOME|de=gnome no_packages=1 no_keyring=1||--pam-only|gnome" \
  "saved desktop typed|de=plasma no_packages=1 no_keyring=1|--de plasma|--pam-only|kwallet" \
  "custom|de=my-wm no_packages=1 no_keyring=1||--pam-only --keyring <backend>|gnome" \
  "custom with a backend|de=my-wm no_packages=1 keyring=kwallet no_keyring=1||--pam-only --keyring kwallet|kwallet" \
  "custom, --keyring typed|de=my-wm no_packages=1 no_keyring=1|--keyring kwallet||kwallet" \
  "unlock removed|de=i3 no_packages=1 no_keyring=0||--pam-only|gnome" \
  "unlock removed, nothing saved about it|de=gnome no_packages=1||--pam-only|gnome" \
  "unlock on|de=plasma no_packages=1 no_keyring=0|||kwallet" "unlock on, nothing saved about it|de=i3 no_packages=1|||gnome" \
  "another desktop|de=i3 no_packages=1 no_keyring=1|--de plasma||kwallet" "no saved choices||--de i3||gnome"; do
  IFS='|' read -r pam_tp_f6_case pam_tp_f6_choices pam_tp_f6_opts pam_tp_f6_named pam_tp_f6_backend <<<"$pam_tp_f6_row"
  read -r -a pam_tp_f6_args <<<"--pam-only --take-pacnew $pam_tp_f6_opts"
  reset_pam_tp_fixture
  mkdir -p "$pam_tp_state/lightxdm"
  [[ -z "$pam_tp_f6_choices" ]] || tr ' ' '\n' <<<"$pam_tp_f6_choices" >"$pam_tp_state/lightxdm/install-choices"
  # No keyring line and no record, as uninstall.sh --keyring-only and a --no-keyring install of v1.1.0 leave it.
  [[ "$pam_tp_f6_case" != "unlock removed"* ]] || cp -- "$pam_tp_etc/pam.d/login.lightxdm.bak" "$pam_tp_etc/pam.d/login"
  pam_tp_f6_want="$PAM_GNOME_KEYRING_AUTH"$'\n'"$PAM_GNOME_KEYRING_SESSION"
  [[ "$pam_tp_f6_backend" == gnome ]] || pam_tp_f6_want="$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION"
  pam_tp_f6_rc=0
  pam_tp_f6_dry="$(run_pam_tp_install "${pam_tp_f6_args[@]}" --dry-run 2>&1)" || pam_tp_f6_rc=$?
  [[ ! -s "$pam_tp_sudo_log" ]] || pam_tp_f6_rc+=", preview used sudo"
  pam_tp_f6_out="$(run_pam_tp_install "${pam_tp_f6_args[@]}" 2>&1)" || pam_tp_f6_rc+=", live $?"
  if [[ -z "$pam_tp_f6_named" ]]; then
    [[ "$pam_tp_f6_dry$pam_tp_f6_out" != *"Keyring unlock stays off"* && "$pam_tp_f6_dry" == *"${pam_tp_f6_want%%$'\n'*}"* ]] ||
      pam_tp_f6_rc+=", wrong preview or a note"
  else
    pam_tp_f6_named="${pam_tp_f6_named/<backend>/<gnome|kwallet>}"
    for pam_tp_f6_text in "$pam_tp_f6_dry" "$pam_tp_f6_out"; do
      [[ $'\n'"$pam_tp_f6_text"$'\n' == *$'\n'"$pam_tp_f6_note $pam_tp_f6_named"$'\n'* ]] || pam_tp_f6_rc+=", no note"
    done
    [[ "$pam_tp_f6_dry" == *"PAM keyring: skipped (--no-keyring)"* ]] || pam_tp_f6_rc+=", wrong preview"
    [[ -z "$(pam_tp_f6_lines)" ]] || pam_tp_f6_rc+=", keyring lines written"
    [[ "$(<"$pam_tp_state/lightxdm/install-choices")" == "${pam_tp_f6_choices// /$'\n'}" ]] || pam_tp_f6_rc+=", choices changed"
    # The named command does what the note says.
    read -r -a pam_tp_f6_args <<<"${pam_tp_f6_named/<gnome|kwallet>/gnome}"
    run_pam_tp_install "${pam_tp_f6_args[@]}" >/dev/null 2>&1 || pam_tp_f6_rc+=", named command $?"
    grep -Fxq 'no_keyring=0' "$pam_tp_state/lightxdm/install-choices" || pam_tp_f6_rc+=", unlock still off"
  fi
  [[ "$(pam_tp_f6_lines)" == "$pam_tp_f6_want" ]] || pam_tp_f6_rc+=", wrong lines"
  [[ "$pam_tp_f6_case" != GNOME ]] || grep -Fxq -- "$GNOME_PAM_MARKER" "$pam_tp_etc/pam.d/login" || pam_tp_f6_rc+=", no GNOME block"
  if [[ "$pam_tp_f6_rc" != 0 || -e "$pam_tp_etc/pam.d/login.pacnew" ]]; then
    pam_tp_f6_report+=" [$pam_tp_f6_case: rc=$pam_tp_f6_rc dry=$pam_tp_f6_dry live=$pam_tp_f6_out]"
  fi
done
# An account that does not own the login is refused; the note and its command would not help it.
reset_pam_tp_fixture
mkdir -p "$pam_tp_state/lightxdm"
printf 'de=i3\nno_packages=1\nno_keyring=1\n' >"$pam_tp_state/lightxdm/install-choices"
printf '54321\n' >"$pam_tp_etc/lightxdm/owner-uid"
pam_tp_f6_rc=0
pam_tp_f6_out="$(run_pam_tp_install --pam-only --take-pacnew 2>&1)" || pam_tp_f6_rc=$?
if [[ $pam_tp_f6_rc -ne 1 || "$pam_tp_f6_out" != *"requires the machine login owner"* || "$pam_tp_f6_out" == *"Keyring unlock stays off"* ]]; then
  pam_tp_f6_report+=" [not the owner: rc=$pam_tp_f6_rc live=$pam_tp_f6_out]"
fi
if [[ -z "$pam_tp_f6_report" ]]; then
  pass "--pam-only --take-pacnew keeps keyring unlock off for the saved desktop while it is off, and only then"
else
  fail "--pam-only --take-pacnew while keyring unlock is off or on:$pam_tp_f6_report"
fi

# (f7) --no-keyring touches no keyring line in the login file. While lightXDM's record exists, a run and its preview name
# the lines that stay, or drop the record of lines that are gone; without a record they say and do nothing more.
pam_tp_f7_report=""
pam_tp_f7_login="$pam_tp_etc/pam.d/login"
pam_tp_f7_rec="$pam_tp_etc/lightxdm/pam-keyring"
pam_tp_f7_kwallet="$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION"
pam_tp_f7_stay="The keyring lines in $pam_tp_f7_login stay active; to remove the ones lightXDM added, run: sudo $CMD_UNINSTALL --keyring-only"
pam_tp_f7_gone="Removed the keyring record $pam_tp_f7_rec: $pam_tp_f7_login has no keyring lines."
# Each row: name|options of the run|record (none, link or present)|keyring lines|what follows (stay, gone or nothing)
for pam_tp_f7_row in "switch|--no-packages --de gnome|present|yes|stay" "switch, --pam-only|--pam-only --de gnome|present|yes|stay" \
  "lines gone|--no-packages --de xfce|present|no|gone" "lines gone, --pam-only|--pam-only --de xfce|present|no|gone" \
  "own lines|--no-packages --de xfce|none|yes|" "own lines, --pam-only|--pam-only --de xfce|none|yes|" \
  "nothing left|--pam-only --de xfce|none|no|" "linked record|--pam-only --de xfce|link|no|"; do
  IFS='|' read -r pam_tp_f7_case pam_tp_f7_opts pam_tp_f7_record pam_tp_f7_lines pam_tp_f7_then <<<"$pam_tp_f7_row"
  read -r -a pam_tp_f7_args <<<"--no-keyring $pam_tp_f7_opts"
  reset_pam_tp_fixture
  cp -- "$pam_tp_f7_login.lightxdm.bak" "$pam_tp_f7_login"
  [[ "$pam_tp_f7_lines" == no ]] || printf '%s\n' "$pam_tp_f7_kwallet" >>"$pam_tp_f7_login"
  case "$pam_tp_f7_record" in
    present) printf 'kwallet\n' >"$pam_tp_f7_rec" ;;
    link)
      printf 'kwallet\n' >"$pam_tp_dir/f7_linked"
      ln -s -- "$pam_tp_dir/f7_linked" "$pam_tp_f7_rec"
      ;;
  esac
  cp -- "$pam_tp_f7_login" "$pam_tp_dir/f7_login"
  pam_tp_f7_rc=0
  pam_tp_f7_dry="$(run_pam_tp_install "${pam_tp_f7_args[@]}" --dry-run 2>&1)" || pam_tp_f7_rc=$?
  [[ ! -s "$pam_tp_sudo_log" ]] || pam_tp_f7_rc+=", preview used sudo"
  cmp -s -- "$pam_tp_f7_login" "$pam_tp_dir/f7_login" || pam_tp_f7_rc+=", preview changed the login file"
  [[ "$pam_tp_f7_record" == none || -e "$pam_tp_f7_rec" ]] || pam_tp_f7_rc+=", preview removed the record"
  pam_tp_f7_out="$(run_pam_tp_install "${pam_tp_f7_args[@]}" 2>&1)" || pam_tp_f7_rc+=", live $?"
  pam_tp_f7_dry_want=$'\nPAM keyring: skipped (--no-keyring)\n'
  pam_tp_f7_want=$'\n=> Skipping keyring PAM configuration (--no-keyring).\n'
  case "$pam_tp_f7_then" in
    stay)
      pam_tp_f7_dry_want+="  note: $pam_tp_f7_stay"$'\n'
      pam_tp_f7_want+="=> $pam_tp_f7_stay"$'\n'
      ;;
    gone)
      pam_tp_f7_dry_want+="  remove record: $pam_tp_f7_rec (no keyring lines in the login file)"$'\n'
      pam_tp_f7_want+="=> $pam_tp_f7_gone"$'\n'
      ;;
    *)
      [[ "$pam_tp_f7_dry$pam_tp_f7_out" != *"stay active"* && "$pam_tp_f7_dry$pam_tp_f7_out" != *"$pam_tp_f7_rec"* ]] ||
        pam_tp_f7_rc+=", more than the present text"
      ;;
  esac
  [[ $'\n'"$pam_tp_f7_dry"$'\n' == *"$pam_tp_f7_dry_want"* && $'\n'"$pam_tp_f7_out"$'\n' == *"$pam_tp_f7_want"* ]] ||
    pam_tp_f7_rc+=", wrong message"
  [[ "$pam_tp_f7_then" == gone ]] || ! grep -Fq -- "$pam_tp_f7_rec" "$pam_tp_sudo_log" || pam_tp_f7_rc+=", needless sudo"
  case "$pam_tp_f7_record$pam_tp_f7_then" in
    presentgone | none) [[ ! -e "$pam_tp_f7_rec" ]] || pam_tp_f7_rc+=", record kept" ;;
    *) [[ "$(cat -- "$pam_tp_f7_rec" 2>&1)" == kwallet ]] || pam_tp_f7_rc+=", record lost" ;;
  esac
  [[ "$(grep -E 'pam_(gnome_keyring|kwallet5)[.]so' "$pam_tp_f7_login" || true)" == "$(grep -E 'pam_(gnome_keyring|kwallet5)[.]so' "$pam_tp_dir/f7_login" || true)" ]] ||
    pam_tp_f7_rc+=", keyring lines changed"
  if [[ "$pam_tp_f7_rc" != 0 ]]; then
    pam_tp_f7_report+=" [$pam_tp_f7_case: rc=$pam_tp_f7_rc dry=$pam_tp_f7_dry live=$pam_tp_f7_out sudo=$(cat -- "$pam_tp_sudo_log" 2>&1 || true)]"
  fi
done
# A takeover that fails after it dropped the record puts the record back.
reset_pam_tp_fixture
printf 'gnome\n' >"$pam_tp_f7_rec"
cp -- "$pam_tp_f7_login" "$pam_tp_dir/f7_login"
pam_tp_f7_rc=0
pam_tp_f7_out="$(PAM_TP_SUDO_FAIL="mv *pam-login-base" run_pam_tp_install --pam-only --take-pacnew --no-keyring --de xfce 2>&1)" || pam_tp_f7_rc=$?
if [[ $pam_tp_f7_rc -ne 1 || $'\n'"$pam_tp_f7_out"$'\n' != *$'\n'"=> $pam_tp_f7_gone"$'\n'* ||
  "$pam_tp_f7_out" != *"ERROR: --take-pacnew stopped after replacing $pam_tp_f7_login; restored it from "* ||
  "$(cat -- "$pam_tp_f7_rec" 2>&1)" != gnome || ! -e "$pam_tp_f7_login.pacnew" ]] || ! cmp -s -- "$pam_tp_f7_login" "$pam_tp_dir/f7_login"; then
  pam_tp_f7_report+=" [failed takeover: rc=$pam_tp_f7_rc record=$(cat -- "$pam_tp_f7_rec" 2>&1 || true) live=$pam_tp_f7_out]"
fi
if [[ -z "$pam_tp_f7_report" ]]; then
  pass "--no-keyring names the keyring lines that stay, drops the record of lines that are gone, and leaves lines without a record alone"
else
  fail "--no-keyring with keyring lines or a keyring record:$pam_tp_f7_report"
fi

# (g) .pacnew sha256 differs from packaged mtree digest: refuses live and in --dry-run, files byte-identical, no rollback copy
reset_pam_tp_fixture
write_tp_pacnew "$pam_tp_etc/pam.d/login.pacnew" "tampered util-linux v2"
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/g_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/g_pacnew_orig"
pam_tp_g_mtree="$pam_tp_pacman_db/local/util-linux-2.41.3-1/mtree"
pam_tp_g_dry_rc=0
pam_tp_g_dry_out="$(run_pam_tp_install --pam-only --take-pacnew --dry-run --de i3 2>&1)" || pam_tp_g_dry_rc=$?
pam_tp_g_dry_sudo_empty=1
[[ ! -s "$pam_tp_sudo_log" ]] || pam_tp_g_dry_sudo_empty=0
pam_tp_g_rc=0
pam_tp_g_out="$(run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_g_rc=$?
if [[ $pam_tp_g_dry_rc -ne 0 && $pam_tp_g_dry_sudo_empty -eq 1 && $pam_tp_g_rc -ne 0 &&
  "$pam_tp_g_dry_out" == *"cannot tell:"*"does not match the packaged checksum in $pam_tp_g_mtree"* &&
  "$pam_tp_g_out" == *"cannot tell:"*"does not match the packaged checksum in $pam_tp_g_mtree"* &&
  "$pam_tp_g_out" == *"pacdiff"*"then run: "*" --pam-only --de i3"* &&
  ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" && ! -e "$pam_tp_etc/lightxdm/pam-login-base" ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/g_login_orig" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/g_pacnew_orig"; then
  pass "--pam-only --take-pacnew refuses .pacnew whose sha256 differs from mtree digest (live and --dry-run)"
else
  fail "--pam-only --take-pacnew mtree digest mismatch (dry_rc=$pam_tp_g_dry_rc live_rc=$pam_tp_g_rc dry_sudo_empty=$pam_tp_g_dry_sudo_empty dry=$pam_tp_g_dry_out live=$pam_tp_g_out)"
fi

# (h) Missing mtree, missing line, missing digest, missing owner, or missing version refuses live and in --dry-run
pam_tp_h_ok=1
pam_tp_h_report=""
for pam_tp_h_case in missing_mtree no_line no_digest no_owner no_version; do
  reset_pam_tp_fixture
  cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/h_login_orig"
  cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/h_pacnew_orig"
  pam_tp_h_owner="util-linux"
  pam_tp_h_ver="2.41.3-1"
  case "$pam_tp_h_case" in
    missing_mtree)
      rm -f -- "$pam_tp_pacman_db/local/util-linux-2.41.3-1/mtree"
      ;;
    no_line)
      write_tp_mtree "$pam_tp_etc/pam.d/login.pacnew" "util-linux" "2.41.3-1" "./etc/other-file"
      ;;
    no_digest)
      printf '#mtree\n./%s time=1789991670.0 size=10\n' "${pam_tp_etc#/}/pam.d/login" |
        gzip -c >"$pam_tp_pacman_db/local/util-linux-2.41.3-1/mtree"
      ;;
    no_owner)
      pam_tp_h_owner=""
      ;;
    no_version)
      pam_tp_h_ver=""
      ;;
  esac
  pam_tp_h_dry_rc=0
  pam_tp_h_dry_out="$(STUB_PACMAN_OWNER="$pam_tp_h_owner" STUB_PACMAN_VERSION="$pam_tp_h_ver" run_pam_tp_install --pam-only --take-pacnew --dry-run --de i3 2>&1)" || pam_tp_h_dry_rc=$?
  pam_tp_h_dry_sudo_empty=1
  [[ ! -s "$pam_tp_sudo_log" ]] || pam_tp_h_dry_sudo_empty=0
  pam_tp_h_rc=0
  pam_tp_h_out="$(STUB_PACMAN_OWNER="$pam_tp_h_owner" STUB_PACMAN_VERSION="$pam_tp_h_ver" run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_h_rc=$?
  if [[ $pam_tp_h_dry_rc -eq 0 || $pam_tp_h_dry_sudo_empty -ne 1 || $pam_tp_h_rc -eq 0 ||
    "$pam_tp_h_dry_out" != *"cannot tell: no packaged checksum for $pam_tp_etc/pam.d/login"* ||
    "$pam_tp_h_out" != *"cannot tell: no packaged checksum for $pam_tp_etc/pam.d/login"* ||
    -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" || -e "$pam_tp_etc/lightxdm/pam-login-base" ]] ||
    ! cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/h_login_orig" ||
    ! cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/h_pacnew_orig"; then
    pam_tp_h_ok=0
    pam_tp_h_report+=" [$pam_tp_h_case: dry_rc=$pam_tp_h_dry_rc live_rc=$pam_tp_h_rc dry=$pam_tp_h_dry_out live=$pam_tp_h_out]"
  fi
done
if [[ $pam_tp_h_ok -eq 1 ]]; then
  pass "--pam-only --take-pacnew refuses missing mtree, entry, digest, owner, or version without writes"
else
  fail "--pam-only --take-pacnew missing mtree/metadata:$pam_tp_h_report"
fi

# (j) Post-write failure restores previous login file, keeps .pacnew, and exits 1 (plus symlink/dir rollback refusal)
reset_pam_tp_fixture
pam_tp_j_login="$pam_tp_etc/pam.d/login"
pam_tp_j_rollback="$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
pam_tp_j_pacnew="$pam_tp_etc/pam.d/login.pacnew"
pam_tp_j_base="$pam_tp_etc/lightxdm/pam-login-base"
pam_tp_j_login_orig="$pam_tp_dir/j_login_orig"
pam_tp_j_pacnew_orig="$pam_tp_dir/j_pacnew_orig"
chmod 640 "$pam_tp_j_login"
cp -- "$pam_tp_j_login" "$pam_tp_j_login_orig"
cp -- "$pam_tp_j_pacnew" "$pam_tp_j_pacnew_orig"
pam_tp_j_rc=0
pam_tp_j_out="$(PAM_TP_SUDO_CORRUPT=1 run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_j_rc=$?
pam_tp_j_mode="$(stat -c %a -- "$pam_tp_j_login")"
pam_tp_j_want="ERROR: Post-write check failed ($pam_tp_j_login is empty); restored $pam_tp_j_login from $pam_tp_j_rollback and kept $pam_tp_j_pacnew."
pam_tp_j_restore_ok=0
if [[ $pam_tp_j_rc -eq 1 && -e "$pam_tp_sudo_log.corrupted" && "$pam_tp_j_mode" == 640 &&
  "$pam_tp_j_out" == *"$pam_tp_j_want"* &&
  ! -e "$pam_tp_j_base" ]] &&
  cmp -s -- "$pam_tp_j_login" "$pam_tp_j_login_orig" &&
  cmp -s -- "$pam_tp_j_pacnew" "$pam_tp_j_pacnew_orig"; then
  pam_tp_j_restore_ok=1
fi
# Symlink or directory at rollback copy path refuses before any change (in --dry-run and live)
pam_tp_j_rb_ok=1
pam_tp_j_rb_report=""
for pam_tp_j_rb_case in symlink broken-symlink dir; do
  reset_pam_tp_fixture
  cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/j_rb_login_orig"
  cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/j_rb_pacnew_orig"
  case "$pam_tp_j_rb_case" in
    symlink)
      ln -s "$pam_tp_dir/j_rb_login_orig" "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
      pam_tp_j_rb_want="ERROR: $pam_tp_etc/pam.d/login.lightxdm-pre-pacnew is a symlink; refusing to write rollback copy"
      ;;
    broken-symlink)
      ln -s "$pam_tp_dir/nonexistent-rollback" "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
      pam_tp_j_rb_want="ERROR: $pam_tp_etc/pam.d/login.lightxdm-pre-pacnew is a symlink; refusing to write rollback copy"
      ;;
    dir)
      mkdir "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
      pam_tp_j_rb_want="ERROR: $pam_tp_etc/pam.d/login.lightxdm-pre-pacnew is not a regular file; refusing to write rollback copy"
      ;;
  esac
  pam_tp_j_rb_dry_rc=0
  pam_tp_j_rb_dry_out="$(run_pam_tp_install --pam-only --take-pacnew --dry-run --de i3 2>&1)" || pam_tp_j_rb_dry_rc=$?
  pam_tp_j_rb_dry_sudo_empty=1
  [[ ! -s "$pam_tp_sudo_log" ]] || pam_tp_j_rb_dry_sudo_empty=0
  pam_tp_j_rb_dry_path_ok=0
  if [[ "$pam_tp_j_rb_case" == dir ]]; then
    [[ -d "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" && ! -L "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" ]] && pam_tp_j_rb_dry_path_ok=1
  else
    [[ -L "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" ]] && pam_tp_j_rb_dry_path_ok=1
  fi
  if [[ $pam_tp_j_rb_dry_rc -eq 0 || $pam_tp_j_rb_dry_sudo_empty -ne 1 || $pam_tp_j_rb_dry_path_ok -ne 1 ||
    "$pam_tp_j_rb_dry_out" != *"$pam_tp_j_rb_want"* ||
    "$pam_tp_j_rb_dry_out" == *"Would replace "* ||
    -e "$pam_tp_etc/lightxdm/pam-login-base" ]] ||
    ! cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/j_rb_login_orig" ||
    ! cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/j_rb_pacnew_orig"; then
    pam_tp_j_rb_ok=0
    pam_tp_j_rb_report+=" [$pam_tp_j_rb_case-dry: rc=$pam_tp_j_rb_dry_rc sudo_empty=$pam_tp_j_rb_dry_sudo_empty path_ok=$pam_tp_j_rb_dry_path_ok out=$pam_tp_j_rb_dry_out]"
  fi
  pam_tp_j_rb_rc=0
  pam_tp_j_rb_out="$(run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_j_rb_rc=$?
  if [[ $pam_tp_j_rb_rc -eq 0 || "$pam_tp_j_rb_out" != *"$pam_tp_j_rb_want"* ||
    -e "$pam_tp_etc/lightxdm/pam-login-base" ]] ||
    ! cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/j_rb_login_orig" ||
    ! cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/j_rb_pacnew_orig"; then
    pam_tp_j_rb_ok=0
    pam_tp_j_rb_report+=" [$pam_tp_j_rb_case-live: rc=$pam_tp_j_rb_rc out=$pam_tp_j_rb_out]"
  fi
done
# An existing regular rollback copy still plans replacement cleanly in --dry-run without sudo
reset_pam_tp_fixture
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/j_rb_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/j_rb_pacnew_orig"
cp -- "$pam_tp_etc/pam.d/login.lightxdm.bak" "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
cp -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/j_rb_prev_orig"
pam_tp_j_rb_reg_dry_rc=0
pam_tp_j_rb_reg_dry_out="$(run_pam_tp_install --pam-only --take-pacnew --dry-run --de i3 2>&1)" || pam_tp_j_rb_reg_dry_rc=$?
if [[ $pam_tp_j_rb_reg_dry_rc -ne 0 || -s "$pam_tp_sudo_log" ||
  "$pam_tp_j_rb_reg_dry_out" != *"Would replace $pam_tp_etc/pam.d/login with $pam_tp_etc/pam.d/login.pacnew"* ||
  -e "$pam_tp_etc/lightxdm/pam-login-base" ]] ||
  ! cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/j_rb_login_orig" ||
  ! cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/j_rb_pacnew_orig" ||
  ! cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/j_rb_prev_orig"; then
  pam_tp_j_rb_ok=0
  pam_tp_j_rb_report+=" [regular-dry: rc=$pam_tp_j_rb_reg_dry_rc out=$pam_tp_j_rb_reg_dry_out]"
fi
if [[ $pam_tp_j_restore_ok -eq 1 && $pam_tp_j_rb_ok -eq 1 ]]; then
  pass "--pam-only --take-pacnew restores rollback copy and keeps .pacnew on post-write failure (and refuses unsafe rollback paths in live and --dry-run)"
else
  fail "--pam-only --take-pacnew post-write rollback (restore_ok=$pam_tp_j_restore_ok rb_ok=$pam_tp_j_rb_ok rc=$pam_tp_j_rc mode=$pam_tp_j_mode rb=$pam_tp_j_rb_report out=$pam_tp_j_out)"
fi

# (j2) Post-write failure when rollback restore also fails logs the failure, keeps .pacnew and rollback copy, and exits 1
reset_pam_tp_fixture
pam_tp_j2_login="$pam_tp_etc/pam.d/login"
pam_tp_j2_rollback="$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
pam_tp_j2_pacnew="$pam_tp_etc/pam.d/login.pacnew"
pam_tp_j2_base="$pam_tp_etc/lightxdm/pam-login-base"
pam_tp_j2_login_orig="$pam_tp_dir/j2_login_orig"
pam_tp_j2_pacnew_orig="$pam_tp_dir/j2_pacnew_orig"
pam_tp_j2_corrupt_mark="$pam_tp_sudo_log.corrupted"
chmod 640 "$pam_tp_j2_login"
cp -- "$pam_tp_j2_login" "$pam_tp_j2_login_orig"
cp -- "$pam_tp_j2_pacnew" "$pam_tp_j2_pacnew_orig"
pam_tp_j2_rc=0
pam_tp_j2_out="$(PAM_TP_SUDO_CORRUPT=1 PAM_TP_SUDO_FAIL_RESTORE=1 run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_j2_rc=$?
pam_tp_j2_want="ERROR: Post-write check failed ($pam_tp_j2_login is empty) and restoring $pam_tp_j2_login from $pam_tp_j2_rollback failed; $pam_tp_j2_pacnew was kept."
if [[ $pam_tp_j2_rc -eq 1 && -e "$pam_tp_j2_corrupt_mark" && -f "$pam_tp_j2_login" && ! -s "$pam_tp_j2_login" &&
  "$pam_tp_j2_out" == *"$pam_tp_j2_want"* &&
  -f "$pam_tp_j2_rollback" && ! -L "$pam_tp_j2_rollback" &&
  ! -e "$pam_tp_j2_base" ]] &&
  cmp -s -- "$pam_tp_j2_pacnew" "$pam_tp_j2_pacnew_orig" &&
  cmp -s -- "$pam_tp_j2_rollback" "$pam_tp_j2_login_orig"; then
  pass "--pam-only --take-pacnew reports failed rollback and keeps .pacnew and rollback copy on restore failure"
else
  fail "--pam-only --take-pacnew post-write rollback failure (rc=$pam_tp_j2_rc out=$pam_tp_j2_out)"
fi

# (j2b) The same double failure with an earlier rollback copy present: the copy kept aside is not deleted.
reset_pam_tp_fixture
pam_tp_j2b_rollback="$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
pam_tp_j2b_earlier="$pam_tp_dir/j2b_earlier"
printf '#%%PAM-1.0\n# earlier rollback copy\n' >"$pam_tp_j2b_earlier"
cp -- "$pam_tp_j2b_earlier" "$pam_tp_j2b_rollback"
chmod 640 "$pam_tp_etc/pam.d/login"
pam_tp_j2b_rc=0
pam_tp_j2b_out="$(PAM_TP_SUDO_CORRUPT=1 PAM_TP_SUDO_FAIL_RESTORE=1 run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1)" || pam_tp_j2b_rc=$?
pam_tp_j2b_kept=""
for pam_tp_j2b_f in "$pam_tp_etc"/pam.d/.lightxdm-pre-pacnew-prev.*; do
  [[ -f "$pam_tp_j2b_f" ]] && cmp -s -- "$pam_tp_j2b_f" "$pam_tp_j2b_earlier" && pam_tp_j2b_kept="$pam_tp_j2b_f"
done
if [[ $pam_tp_j2b_rc -eq 1 && -n "$pam_tp_j2b_kept" &&
  "$pam_tp_j2b_out" == *"The earlier rollback copy is kept at $pam_tp_j2b_kept."* ]]; then
  pass "--pam-only --take-pacnew failed restore keeps the earlier rollback copy and names it"
else
  fail "--pam-only --take-pacnew failed restore keeps the earlier rollback copy (rc=$pam_tp_j2b_rc kept=$pam_tp_j2b_kept out=$pam_tp_j2b_out)"
fi

# (j3) Post-write re-read failure restores previous login file, keeps .pacnew, and exits 1
reset_pam_tp_fixture
pam_tp_j3_login="$pam_tp_etc/pam.d/login"
pam_tp_j3_rollback="$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
pam_tp_j3_pacnew="$pam_tp_etc/pam.d/login.pacnew"
pam_tp_j3_base="$pam_tp_etc/lightxdm/pam-login-base"
pam_tp_j3_login_orig="$pam_tp_dir/j3_login_orig"
pam_tp_j3_pacnew_orig="$pam_tp_dir/j3_pacnew_orig"
pam_tp_j3_mark="$pam_tp_dir/j3_published.mark"
pam_tp_j3_tmp="$pam_tp_dir/j3_tmp"
mkdir -p "$pam_tp_j3_tmp"
chmod 640 "$pam_tp_j3_login"
cp -- "$pam_tp_j3_login" "$pam_tp_j3_login_orig"
cp -- "$pam_tp_j3_pacnew" "$pam_tp_j3_pacnew_orig"
pam_tp_j3_rc=0
# shellcheck disable=SC2016  # the bash -c body expands in the child shell
pam_tp_j3_out="$(
  TMPDIR="$pam_tp_j3_tmp" \
    PAM_TP_SUDO_MARK_AFTER_MV="$pam_tp_j3_mark" \
    run_pam_tp_env bash -c 'source "$1"; eval "orig_$(declare -f read_pam_file)"; read_pam_file() { if [[ -e "$PAM_TP_SUDO_MARK_AFTER_MV" && "$1" == "$LOGIN_FILE" ]]; then return 1; fi; orig_read_pam_file "$@"; }; main --pam-only --take-pacnew --de i3' \
    _ "$REPO_ROOT/install.sh" </dev/null 2>&1
)" || pam_tp_j3_rc=$?
pam_tp_j3_marked=0
[[ ! -e "$pam_tp_j3_mark" ]] || pam_tp_j3_marked=1
pam_tp_j3_mode="$(stat -c %a -- "$pam_tp_j3_login")"
pam_tp_j3_want="ERROR: Post-write check failed (could not re-read $pam_tp_j3_login); restored $pam_tp_j3_login from $pam_tp_j3_rollback and kept $pam_tp_j3_pacnew."
if [[ $pam_tp_j3_rc -eq 1 && $pam_tp_j3_marked -eq 1 && "$pam_tp_j3_mode" == 640 &&
  "$pam_tp_j3_out" == *"$pam_tp_j3_want"* &&
  ! -e "$pam_tp_j3_rollback" &&
  ! -e "$pam_tp_j3_base" && -z "$(ls -A -- "$pam_tp_j3_tmp")" ]] &&
  cmp -s -- "$pam_tp_j3_login" "$pam_tp_j3_login_orig" &&
  cmp -s -- "$pam_tp_j3_pacnew" "$pam_tp_j3_pacnew_orig"; then
  pass "--pam-only --take-pacnew restores rollback copy and keeps .pacnew on post-write re-read failure"
else
  fail "--pam-only --take-pacnew post-write re-read failure (rc=$pam_tp_j3_rc mark=$pam_tp_j3_marked mode=$pam_tp_j3_mode tmp=$(ls -A -- "$pam_tp_j3_tmp") out=$pam_tp_j3_out)"
fi

# (k) --pam-only --take-pacnew --no-keyring --de i3 (non-GNOME, no lines to add) still records pam-login-base
reset_pam_tp_fixture
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/k_pre_login"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/k_v2"
pam_tp_k_v2_sum="$(sha256sum <"$pam_tp_dir/k_v2" | awk '{print $1}')"
pam_tp_k_rc=0
pam_tp_k_out="$(run_pam_tp_install --pam-only --take-pacnew --no-keyring --de i3 2>&1)" || pam_tp_k_rc=$?
pam_tp_k_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
if [[ $pam_tp_k_rc -eq 0 && ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
  "$pam_tp_k_base" == "$pam_tp_k_v2_sum" &&
  "$pam_tp_k_out" == *"previous file kept at $pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"* ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/k_v2" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/k_pre_login"; then
  pass "--pam-only --take-pacnew --no-keyring --de i3 records pam-login-base even with no lines to add"
else
  fail "--pam-only --take-pacnew --no-keyring --de i3 (rc=$pam_tp_k_rc base=$pam_tp_k_base vs $pam_tp_k_v2_sum out=$pam_tp_k_out)"
fi

# (l) .pacnew rewritten on first pacman -Qqo (after login_pacnew_takeover_check hashes its copy):
# second checksum check refuses with "changed after the check" and writes nothing
reset_pam_tp_fixture
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/l_login_orig"
write_tp_pacnew "$pam_tp_dir/l_pacnew_rewritten" "rewritten after check"
pam_tp_l_mark="$pam_tp_dir/l_rewritten.mark"
pam_tp_l_tmp="$pam_tp_dir/l_tmp"
mkdir -p "$pam_tp_l_tmp"
pam_tp_l_mtree="$pam_tp_pacman_db/local/util-linux-2.41.3-1/mtree"
pam_tp_l_rc=0
pam_tp_l_out="$(
  TMPDIR="$pam_tp_l_tmp" \
    PAM_TP_PACMAN_REWRITE_SRC="$pam_tp_dir/l_pacnew_rewritten" \
    PAM_TP_PACMAN_REWRITE_MARK="$pam_tp_l_mark" \
    run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1
)" || pam_tp_l_rc=$?
pam_tp_l_marked=0
[[ ! -e "$pam_tp_l_mark" ]] || pam_tp_l_marked=1
if [[ $pam_tp_l_rc -eq 1 && $pam_tp_l_marked -eq 1 &&
  "$pam_tp_l_out" == *"Refusing --take-pacnew: $pam_tp_etc/pam.d/login.pacnew changed after the check and no longer matches the packaged checksum in $pam_tp_l_mtree."* &&
  ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" && ! -e "$pam_tp_etc/lightxdm/pam-login-base" &&
  -z "$(ls -A -- "$pam_tp_l_tmp")" ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/l_login_orig" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/l_pacnew_rewritten"; then
  pass "--pam-only --take-pacnew refuses .pacnew rewritten after takeover check without writes"
else
  fail "--pam-only --take-pacnew changed after check (rc=$pam_tp_l_rc mark=$pam_tp_l_marked tmp=$(ls -A -- "$pam_tp_l_tmp") out=$pam_tp_l_out)"
fi

# (m) .pacnew rewritten after the second hash (on rollback sudo mktemp):
# publishes the checked private copy, not the rewritten .pacnew
reset_pam_tp_fixture
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/m_pre_login"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/m_checked"
pam_tp_m_sum="$(sha256sum <"$pam_tp_dir/m_checked" | awk '{print $1}')"
write_tp_pacnew "$pam_tp_dir/m_pacnew_rewritten" "rewritten after second hash"
pam_tp_m_mark="$pam_tp_dir/m_rewritten.mark"
pam_tp_m_tmp="$pam_tp_dir/m_tmp"
mkdir -p "$pam_tp_m_tmp"
pam_tp_m_rc=0
pam_tp_m_out="$(
  TMPDIR="$pam_tp_m_tmp" \
    PAM_TP_SUDO_REWRITE_PACNEW_SRC="$pam_tp_dir/m_pacnew_rewritten" \
    PAM_TP_SUDO_REWRITE_PACNEW_MARK="$pam_tp_m_mark" \
    run_pam_tp_install --pam-only --take-pacnew --no-keyring --de i3 2>&1
)" || pam_tp_m_rc=$?
pam_tp_m_marked=0
[[ ! -e "$pam_tp_m_mark" ]] || pam_tp_m_marked=1
pam_tp_m_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
if [[ $pam_tp_m_rc -eq 0 && $pam_tp_m_marked -eq 1 && ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
  "$pam_tp_m_base" == "$pam_tp_m_sum" && -z "$(ls -A -- "$pam_tp_m_tmp")" ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/m_checked" &&
  ! cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/m_pacnew_rewritten" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/m_pre_login"; then
  pass "--pam-only --take-pacnew publishes its checked private copy even if .pacnew is rewritten after the second hash"
else
  fail "--pam-only --take-pacnew post-hash rewrite (rc=$pam_tp_m_rc mark=$pam_tp_m_marked base=$pam_tp_m_base vs $pam_tp_m_sum tmp=$(ls -A -- "$pam_tp_m_tmp") out=$pam_tp_m_out)"
fi

# (m2) The only change when rollback staging begins must be the administrator's edit to login.
reset_pam_tp_fixture
pam_tp_m2_tmp="$pam_tp_dir/m2_tmp"
mkdir -p "$pam_tp_m2_tmp" "$pam_tp_state/lightxdm"
cp -- "$pam_tp_etc/pam.d/login.lightxdm.bak" "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
printf 'kwallet\n' >"$pam_tp_etc/lightxdm/pam-keyring"
printf 'de=i3\nkeyring=kwallet\n' >"$pam_tp_state/lightxdm/install-choices"
cp -a -- "$pam_tp_etc" "$pam_tp_dir/m2_expected"
cp -a -- "$pam_tp_state" "$pam_tp_dir/m2_state"
printf '# administrator edit' >>"$pam_tp_dir/m2_expected/pam.d/login"
pam_tp_m2_rc=0
pam_tp_m2_out="$(
  TMPDIR="$pam_tp_m2_tmp" \
    PAM_TP_SUDO_REWRITE_LOGIN_SRC="$pam_tp_dir/m2_expected/pam.d/login" \
    run_pam_tp_install --pam-only --take-pacnew --de i3 2>&1
)" || pam_tp_m2_rc=$?
if [[ $pam_tp_m2_rc -eq 1 && "$pam_tp_m2_out" == *"Refusing --take-pacnew: $pam_tp_etc/pam.d/login changed during validation"* &&
  -z "$(ls -A -- "$pam_tp_m2_tmp")" ]] &&
  diff -qr --no-dereference -- "$pam_tp_dir/m2_expected" "$pam_tp_etc" &&
  diff -qr --no-dereference -- "$pam_tp_dir/m2_state" "$pam_tp_state"; then
  pass "--pam-only --take-pacnew preserves a concurrent login edit, .pacnew, previous rollback, PAM state and saved choices"
else
  fail "--pam-only --take-pacnew login changed during validation (rc=$pam_tp_m2_rc tmp=$(ls -A -- "$pam_tp_m2_tmp") out=$pam_tp_m2_out)"
fi

# (n) --de gnome --no-keyring with mtree-matching .pacnew lacking a session line: refuses without writes
reset_pam_tp_fixture
cat >"$pam_tp_etc/pam.d/login.pacnew" <<'EOF'
#%PAM-1.0
# updated util-linux without session line

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
password   include      system-local-login
EOF
write_tp_mtree "$pam_tp_etc/pam.d/login.pacnew" "util-linux" "2.41.3-1"
cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/n_login_orig"
cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/n_pacnew_orig"
pam_tp_n_tmp="$pam_tp_dir/n_tmp"
mkdir -p "$pam_tp_n_tmp"
pam_tp_n_rc=0
pam_tp_n_out="$(
  TMPDIR="$pam_tp_n_tmp" \
    run_pam_tp_install --pam-only --take-pacnew --de gnome --no-keyring 2>&1
)" || pam_tp_n_rc=$?
if [[ $pam_tp_n_rc -eq 1 &&
  "$pam_tp_n_out" == *"ERROR: No session line in $pam_tp_etc/pam.d/login.pacnew; lightXDM will not change $pam_tp_etc/pam.d/login."* &&
  ! -e "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" && ! -e "$pam_tp_etc/lightxdm/pam-login-base" &&
  ! -e "$pam_tp_etc/lightxdm/gnome-session-type.conf" && -z "$(ls -A -- "$pam_tp_n_tmp")" ]] &&
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/n_login_orig" &&
  cmp -s -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_dir/n_pacnew_orig"; then
  pass "--pam-only --take-pacnew --de gnome --no-keyring refuses mtree-matching .pacnew without a session line"
else
  fail "--pam-only --take-pacnew gnome --no-keyring no session line (rc=$pam_tp_n_rc tmp=$(ls -A -- "$pam_tp_n_tmp") out=$pam_tp_n_out)"
fi

# (n2) Turkish LANG (with LC_ALL and LC_CTYPE unset) accepts uppercase SESSION in GNOME dry run and live takeover
if tr_locale_available; then
  reset_pam_tp_fixture
  cat >"$pam_tp_etc/pam.d/login" <<'EOF'
#%PAM-1.0
# login stack with uppercase session token

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
SESSION    include      system-local-login
password   include      system-local-login
EOF
  cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/n2_login_orig"
  pam_tp_n2_dry_rc=0
  pam_tp_n2_dry_out="$(
    run_pam_tp_env env -u LC_ALL -u LC_CTYPE LANG=tr_TR.UTF-8 \
      bash "$REPO_ROOT/install.sh" --pam-only --dry-run --de gnome --no-keyring 2>&1
  )" || pam_tp_n2_dry_rc=$?
  pam_tp_n2_dry_unchanged=0
  cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/n2_login_orig" && pam_tp_n2_dry_unchanged=1
  cat >"$pam_tp_etc/pam.d/login" <<'EOF'
#%PAM-1.0

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
password   include      system-local-login
EOF
  pam_tp_n2_ctrl_rc=0
  pam_tp_n2_ctrl_out="$(
    run_pam_tp_env env -u LC_ALL -u LC_CTYPE LANG=tr_TR.UTF-8 \
      bash "$REPO_ROOT/install.sh" --pam-only --dry-run --de gnome --no-keyring 2>&1
  )" || pam_tp_n2_ctrl_rc=$?
  if [[ $pam_tp_n2_dry_rc -eq 0 && $pam_tp_n2_dry_unchanged -eq 1 && ! -s "$pam_tp_sudo_log" &&
    ! -e "$pam_tp_etc/lightxdm/gnome-session-type.conf" &&
    "$pam_tp_n2_dry_out" == *"$GNOME_PAM_MARKER"* &&
    "$pam_tp_n2_dry_out" != *"No session line"* &&
    $pam_tp_n2_ctrl_rc -eq 1 &&
    "$pam_tp_n2_ctrl_out" == *"ERROR: No session line in $pam_tp_etc/pam.d/login; lightXDM will not change it."* ]]; then
    pass "--pam-only --dry-run --de gnome --no-keyring accepts uppercase SESSION under Turkish LANG"
  else
    fail "--pam-only --dry-run --de gnome --no-keyring Turkish LANG (rc=$pam_tp_n2_dry_rc unchanged=$pam_tp_n2_dry_unchanged ctrl_rc=$pam_tp_n2_ctrl_rc out=$pam_tp_n2_dry_out ctrl=$pam_tp_n2_ctrl_out)"
  fi

  reset_pam_tp_fixture
  cat >"$pam_tp_etc/pam.d/login.pacnew" <<'EOF'
#%PAM-1.0
# updated util-linux with uppercase session token

auth       requisite    pam_nologin.so
auth       include      system-local-login
account    include      system-local-login
SESSION    include      system-local-login
password   include      system-local-login
EOF
  write_tp_mtree "$pam_tp_etc/pam.d/login.pacnew" "util-linux" "2.41.3-1"
  cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/n2_pre_login"
  pam_tp_n2_sum="$(sha256sum <"$pam_tp_etc/pam.d/login.pacnew" | awk '{print $1}')"
  pam_tp_n2_live_rc=0
  pam_tp_n2_live_out="$(
    run_pam_tp_env env -u LC_ALL -u LC_CTYPE LANG=tr_TR.UTF-8 \
      bash "$REPO_ROOT/install.sh" --pam-only --take-pacnew --de gnome --no-keyring 2>&1
  )" || pam_tp_n2_live_rc=$?
  pam_tp_n2_base="$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null || true)"
  if [[ $pam_tp_n2_live_rc -eq 0 && ! -e "$pam_tp_etc/pam.d/login.pacnew" &&
    "$pam_tp_n2_base" == "$pam_tp_n2_sum" &&
    -f "$pam_tp_etc/lightxdm/gnome-session-type.conf" ]] &&
    cmp -s -- "$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew" "$pam_tp_dir/n2_pre_login" &&
    grep -Fxq -- "$GNOME_PAM_MARKER" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "$GNOME_PAM_TTY_GATE" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$pam_tp_etc/lightxdm/gnome-session-type.conf" "$pam_tp_etc/pam.d/login" &&
    grep -Fxq -- "SESSION    include      system-local-login" "$pam_tp_etc/pam.d/login" &&
    ! grep -Eq 'pam_(gnome_keyring|kwallet5)\.so' "$pam_tp_etc/pam.d/login"; then
    pass "--pam-only --take-pacnew --de gnome --no-keyring accepts mtree-matching .pacnew with uppercase SESSION under Turkish LANG"
  else
    fail "--pam-only --take-pacnew --de gnome --no-keyring Turkish LANG (rc=$pam_tp_n2_live_rc base=$pam_tp_n2_base vs $pam_tp_n2_sum out=$pam_tp_n2_live_out)"
  fi

  # The takeover finds an uppercase rule that is older than lightXDM and missing in the new file.
  reset_pam_tp_fixture
  pam_tp_n2_rule='SESSION    required     pam_limits.so'
  printf '%s\n' "$pam_tp_n2_rule" >>"$pam_tp_etc/pam.d/login.lightxdm.bak"
  cp -- "$pam_tp_etc/pam.d/login.lightxdm.bak" "$pam_tp_etc/pam.d/login"
  cp -a -- "$pam_tp_etc" "$pam_tp_dir/n2_older"
  pam_tp_n2_older_rc=0
  pam_tp_n2_older_out="$(
    run_pam_tp_env env -u LC_ALL -u LC_CTYPE LANG=tr_TR.UTF-8 \
      bash "$REPO_ROOT/install.sh" --pam-only --take-pacnew --de i3 2>&1
  )" || pam_tp_n2_older_rc=$?
  if [[ $pam_tp_n2_older_rc -eq 1 &&
    "$pam_tp_n2_older_out" == *"older than lightXDM and missing in $pam_tp_etc/pam.d/login.pacnew: $pam_tp_n2_rule"* ]] &&
    diff -qr -- "$pam_tp_dir/n2_older" "$pam_tp_etc"; then
    pass "--pam-only --take-pacnew names an older uppercase SESSION rule under Turkish LANG"
  else
    fail "--pam-only --take-pacnew older uppercase rule under Turkish LANG (rc=$pam_tp_n2_older_rc out=$pam_tp_n2_older_out)"
  fi
else
  skip "--pam-only --dry-run --de gnome --no-keyring accepts uppercase SESSION under Turkish LANG (tr_TR.UTF-8 locale not installed)"
  skip "--pam-only --take-pacnew --de gnome --no-keyring accepts mtree-matching .pacnew with uppercase SESSION under Turkish LANG (tr_TR.UTF-8 locale not installed)"
  skip "--pam-only --take-pacnew names an older uppercase SESSION rule under Turkish LANG (tr_TR.UTF-8 locale not installed)"
fi

# (o) A failed publish, a later failing step or TERM (also during the replacement, during the rollback and during the
# rollback after a failed check) puts the login file, .pacnew, rollback copies and PAM records back while the owner lock
# is held and leaves no temp file; the same command then completes.
pam_tp_o_report=""
for pam_tp_o_seam in publish configure_pam restore update_install_choices_keyring configure_gnome_session_type \
  term one-signal two-signals lost-stderr failed-check failed-check-lost-stderr record_login_base; do
  pam_tp_o_row="$pam_tp_dir/o_$pam_tp_o_seam"
  mkdir -p "$pam_tp_o_row/tmp"
  reset_pam_tp_fixture
  chmod 640 "$pam_tp_etc/pam.d/login"
  if [[ "$pam_tp_o_seam" == record_login_base ]]; then
    pam_tp_o_args=(--pam-only --take-pacnew --no-keyring --de i3)
    pam_tp_o_version=2.41.3-1
    cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_o_row/new"
    cp -- "$pam_tp_o_row/new" "$pam_tp_o_row/new_expected"
  else
    # A clean v1 -> v2 takeover first, so an earlier rollback copy and pam-login-base exist, then a v3 .pacnew.
    cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_o_row/v2"
    pam_tp_o_rc=0
    STUB_PACMAN_STOCK="$pam_tp_o_row/v2" run_pam_tp_install --pam-only --take-pacnew --de i3 >/dev/null 2>&1 </dev/null || pam_tp_o_rc=$?
    [[ $pam_tp_o_rc -eq 0 ]] || pam_tp_o_report+=" $pam_tp_o_seam: v1->v2 takeover rc=$pam_tp_o_rc;"
    write_tp_pacnew "$pam_tp_etc/pam.d/login.pacnew" "updated util-linux v3"
    write_tp_mtree "$pam_tp_etc/pam.d/login.pacnew" "util-linux" "2.41.4-1"
    pam_tp_o_args=(--pam-only --take-pacnew --de i3)
    pam_tp_o_version=2.41.4-1
    cp -- "$pam_tp_etc/pam.d/login.pacnew" "$pam_tp_o_row/new"
    cp -- "$pam_tp_o_row/new" "$pam_tp_o_row/new_expected"
    printf '%s\n%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$pam_tp_o_row/new_expected"
  fi
  pam_tp_o_sum="$(sha256sum <"$pam_tp_o_row/new" | awk '{print $1}')"
  pam_tp_o_mode="$(stat -c %a -- "$pam_tp_etc/pam.d/login")"
  cp -a -- "$pam_tp_etc" "$pam_tp_o_row/before"
  pam_tp_o_rc=0
  # shellcheck disable=SC2016  # the bash -c body expands in the child shell
  pam_tp_o_out="$(
    STUB_PACMAN_VERSION="$pam_tp_o_version" \
      run_pam_tp_env env TMPDIR="$pam_tp_o_row/tmp" PAM_TP_FAIL="$pam_tp_o_seam" PAM_TP_LOCK_LOG="$pam_tp_o_row/lock" PAM_TP_MARK="$pam_tp_o_row/mark" bash -c '
        source "$1"
        shift
        probe() { if flock -xn "${MACHINE_OWNER_FILE%/*}/lock" true; then echo free; else echo held; fi >>"$PAM_TP_LOCK_LOG"; }
        eval "orig_$(declare -f publish_login_pam_file)"
        publish_login_pam_file() {
          probe
          [[ "$PAM_TP_FAIL" != restore || "$2" != "$LOGIN_FILE.lightxdm-pre-pacnew" ]] || return 1
          if [[ "$PAM_TP_FAIL" == publish && ! -e "$PAM_TP_MARK" ]]; then
            : >"$PAM_TP_MARK"
            return 1
          fi
          orig_publish_login_pam_file "$@" || return
          [[ "$PAM_TP_FAIL" != *lost-stderr ]] || exec 2>/dev/full
        }
        case "$PAM_TP_FAIL" in
          publish) ;;
          restore | lost-stderr) configure_pam() { return 23; } ;;
          term) configure_pam() { probe; kill -s TERM $$; } ;;
          one-signal | two-signals) export PAM_TP_INSTALLER=$$ ;;
          failed-check*) export PAM_TP_INSTALLER=$$ PAM_TP_SUDO_CORRUPT=1 ;;
          configure_gnome_session_type)
            # check_install_login_paths runs its --check mode before any change; fail only the live call in the tail.
            eval "orig_$(declare -f configure_gnome_session_type)"
            configure_gnome_session_type() {
              if [[ "${5:-}" == --check ]]; then
                orig_configure_gnome_session_type "$@"
                return
              fi
              probe
              return 1
            }
            ;;
          *) eval "$PAM_TP_FAIL() { probe; return 1; }" ;;
        esac
        main "$@"
      ' _ "$REPO_ROOT/install.sh" "${pam_tp_o_args[@]}" </dev/null 2>&1
  )" || pam_tp_o_rc=$?
  pam_tp_o_L="$pam_tp_etc/pam.d/login"
  if [[ "$pam_tp_o_seam" == restore ]]; then
    pam_tp_o_prev=("$pam_tp_etc"/pam.d/.lightxdm-pre-pacnew-prev.*)
    if [[ $pam_tp_o_rc -ne 23 || ${#pam_tp_o_prev[@]} -ne 1 ||
      "$pam_tp_o_out" != *"restoring it from $pam_tp_o_L.lightxdm-pre-pacnew failed"* ||
      "$pam_tp_o_out" != *"The earlier rollback copy is kept at ${pam_tp_o_prev[0]}."* ]] ||
      ! cmp -s "$pam_tp_o_L" "$pam_tp_o_row/new" ||
      ! cmp -s "$pam_tp_o_L.pacnew" "$pam_tp_o_row/new" ||
      ! cmp -s "$pam_tp_o_L.lightxdm-pre-pacnew" "$pam_tp_o_row/before/pam.d/login" ||
      ! cmp -s "${pam_tp_o_prev[0]}" "$pam_tp_o_row/before/pam.d/login.lightxdm-pre-pacnew"; then
      pam_tp_o_report+=" failed restore after configure_pam: rc=$pam_tp_o_rc out=$pam_tp_o_out;"
    fi
    continue
  fi
  pam_tp_o_problem=""
  pam_tp_o_expected_rc=1
  [[ "$pam_tp_o_seam" != lost-stderr ]] || pam_tp_o_expected_rc=23
  [[ $pam_tp_o_rc -eq $pam_tp_o_expected_rc ]] || pam_tp_o_problem+=" rc=$pam_tp_o_rc"
  pam_tp_o_diff="$(diff -r --no-dereference -- "$pam_tp_o_row/before" "$pam_tp_etc" 2>&1)" || pam_tp_o_problem+=" diff=$pam_tp_o_diff"
  [[ "$(stat -c %a -- "$pam_tp_o_L")" == "$pam_tp_o_mode" ]] || pam_tp_o_problem+=" mode=$(stat -c %a -- "$pam_tp_o_L")"
  pam_tp_o_strays="$(find "$pam_tp_etc" -name '.lightxdm-*')"
  [[ -z "$pam_tp_o_strays" ]] || pam_tp_o_problem+=" strays=$pam_tp_o_strays"
  [[ -z "$(ls -A -- "$pam_tp_o_row/tmp")" ]] || pam_tp_o_problem+=" tmp=$(ls -A -- "$pam_tp_o_row/tmp")"
  if [[ ! -s "$pam_tp_o_row/lock" ]] || grep -qvx held "$pam_tp_o_row/lock"; then
    pam_tp_o_problem+=" lock=$(cat -- "$pam_tp_o_row/lock" 2>/dev/null)"
  fi
  if [[ "$pam_tp_o_seam" == publish ]]; then
    [[ "$pam_tp_o_out" == *"ERROR: could not update $pam_tp_o_L."* && "$pam_tp_o_out" != *"stopped after replacing"* ]] ||
      pam_tp_o_problem+=" out=$pam_tp_o_out"
  elif [[ "$pam_tp_o_seam" == *lost-stderr ]]; then
    [[ "$pam_tp_o_out" != *"stopped after replacing"* ]] || pam_tp_o_problem+=" out=$pam_tp_o_out"
  elif [[ "$pam_tp_o_seam" == failed-check ]]; then
    [[ -e "$pam_tp_o_row/mark" ]] || pam_tp_o_problem+=" no signal sent"
    [[ "$pam_tp_o_out" == *"ERROR: Post-write check failed ($pam_tp_o_L is empty); restored $pam_tp_o_L from $pam_tp_o_L.lightxdm-pre-pacnew and kept $pam_tp_o_L.pacnew."* && "$pam_tp_o_out" != *"stopped after replacing"* ]] ||
      pam_tp_o_problem+=" out=$pam_tp_o_out"
  else
    [[ "$pam_tp_o_out" == *"ERROR: --take-pacnew stopped after replacing $pam_tp_o_L; restored it from $pam_tp_o_L.lightxdm-pre-pacnew and kept $pam_tp_o_L.pacnew."* ]] ||
      pam_tp_o_problem+=" out=$pam_tp_o_out"
  fi
  # The same command without a fault completes.
  pam_tp_o_rc=0
  pam_tp_o_out="$(STUB_PACMAN_VERSION="$pam_tp_o_version" TMPDIR="$pam_tp_o_row/tmp" run_pam_tp_install "${pam_tp_o_args[@]}" </dev/null 2>&1)" || pam_tp_o_rc=$?
  [[ $pam_tp_o_rc -eq 0 ]] || pam_tp_o_problem+=" retry rc=$pam_tp_o_rc out=$pam_tp_o_out"
  [[ ! -e "$pam_tp_o_L.pacnew" ]] || pam_tp_o_problem+=" retry kept .pacnew"
  [[ "$(cat -- "$pam_tp_etc/lightxdm/pam-login-base" 2>/dev/null)" == "$pam_tp_o_sum" ]] || pam_tp_o_problem+=" retry base"
  cmp -s -- "$pam_tp_o_L" "$pam_tp_o_row/new_expected" || pam_tp_o_problem+=" retry login"
  cmp -s -- "$pam_tp_o_L.lightxdm-pre-pacnew" "$pam_tp_o_row/before/pam.d/login" || pam_tp_o_problem+=" retry rollback copy"
  pam_tp_o_strays="$(find "$pam_tp_etc" -name '.lightxdm-*')"
  [[ -z "$pam_tp_o_strays" ]] || pam_tp_o_problem+=" retry strays=$pam_tp_o_strays"
  [[ -z "$(ls -A -- "$pam_tp_o_row/tmp")" ]] || pam_tp_o_problem+=" retry tmp=$(ls -A -- "$pam_tp_o_row/tmp")"
  [[ -z "$pam_tp_o_problem" ]] || pam_tp_o_report+=" $pam_tp_o_seam:$pam_tp_o_problem;"
done
if [[ -z "$pam_tp_o_report" ]]; then
  pass "--pam-only --take-pacnew leaves the login file, .pacnew, rollback copies and PAM records as they were when the publish or a later step fails or TERM arrives, holds the owner lock, leaves no temp file, and a retry completes"
else
  fail "--pam-only --take-pacnew failed-step rollback ($pam_tp_o_report)"
fi

# (o2) The command a stopped takeover names has the desktop and the keyring choice of the stopped run, whatever the saved
# choices say, and typed as printed it ends with the login file and GNOME's session type of a run that nothing stopped.
pam_tp_o2_report=""
pam_tp_o2_take() { # the exit status and the output go to pam_tp_o2_rc and pam_tp_o2_out
  pam_tp_o2_rc=0
  # shellcheck disable=SC2016  # the bash -c body expands in the child shell
  pam_tp_o2_out="$(run_pam_tp_env env PAM_TP_FAIL="$1" PAM_TP_MARK="$pam_tp_dir/o2_mark" bash -c '
    export PAM_TP_INSTALLER=$$
    exec bash "$@"
  ' _ "$REPO_ROOT/install.sh" "${@:2}" </dev/null 2>&1)" || pam_tp_o2_rc=$?
}
# Each row: name|saved choices|options of the run|options of the named command|backend whose lines the login file ends with
for pam_tp_o2_row in "saved no-keyring|de=i3 no_packages=1 no_keyring=1|--no-keyring|--de i3 --no-keyring|" \
  "saved no-keyring, not typed|de=i3 no_packages=1 no_keyring=1||--de i3 --no-keyring|" \
  "unsaved no-keyring|de=i3 no_packages=1|--no-keyring|--de i3 --no-keyring|" "unsaved keyring|de=i3 no_packages=1||--de i3|gnome" \
  "other desktop|de=i3 no_packages=1|--de plasma|--de plasma|kwallet" "GNOME, no saved choices||--de gnome --no-keyring|--de gnome --no-keyring|" \
  "custom desktop|de=i3 no_packages=1|--de my-wm --keyring kwallet|--de my-wm --keyring kwallet|kwallet" \
  "saved custom desktop|de=my-wm no_packages=1 keyring=kwallet||--de my-wm --keyring kwallet|kwallet"; do
  IFS='|' read -r pam_tp_o2_case pam_tp_o2_choices pam_tp_o2_opts pam_tp_o2_named pam_tp_o2_backend <<<"$pam_tp_o2_row"
  read -r -a pam_tp_o2_args <<<"--pam-only --take-pacnew $pam_tp_o2_opts"
  for pam_tp_o2_fail in "" one-signal; do
    reset_pam_tp_fixture
    mkdir -p "$pam_tp_state/lightxdm" "$pam_tp_home/.config/lightxdm"
    printf 'exec my-wm\n' >"$pam_tp_home/.config/lightxdm/.xinitrc-my-wm"
    [[ -z "$pam_tp_o2_choices" ]] || tr ' ' '\n' <<<"$pam_tp_o2_choices" >"$pam_tp_state/lightxdm/install-choices"
    rm -f -- "$pam_tp_dir/o2_mark"
    pam_tp_o2_take "$pam_tp_o2_fail" "${pam_tp_o2_args[@]}"
    if [[ -z "$pam_tp_o2_fail" ]]; then
      [[ $pam_tp_o2_rc -eq 0 ]] || pam_tp_o2_report+=" [$pam_tp_o2_case, not stopped: rc=$pam_tp_o2_rc out=$pam_tp_o2_out]"
      cp -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/o2_login"
    fi
  done
  if [[ $pam_tp_o2_rc -ne 1 || "$pam_tp_o2_out" != *"Fix the error above, then run $CMD_INSTALL --pam-only $pam_tp_o2_named --take-pacnew again."* ]]; then
    pam_tp_o2_report+=" [$pam_tp_o2_case: rc=$pam_tp_o2_rc out=$pam_tp_o2_out]"
    continue
  fi
  pam_tp_o2_cmd="${pam_tp_o2_out##*"then run $CMD_INSTALL "}"
  read -r -a pam_tp_o2_args <<<"${pam_tp_o2_cmd%% again.*}"
  pam_tp_o2_take "" "${pam_tp_o2_args[@]}"
  case "$pam_tp_o2_backend" in
    gnome) pam_tp_o2_want="$PAM_GNOME_KEYRING_AUTH"$'\n'"$PAM_GNOME_KEYRING_SESSION" ;;
    kwallet) pam_tp_o2_want="$PAM_KWALLET_AUTH"$'\n'"$PAM_KWALLET_SESSION" ;;
    *)
      pam_tp_o2_want=""
      [[ -z "$pam_tp_o2_choices" || "$(<"$pam_tp_state/lightxdm/install-choices")" == "${pam_tp_o2_choices// /$'\n'}" ]] ||
        pam_tp_o2_rc="$pam_tp_o2_rc, choices changed"
      ;;
  esac
  pam_tp_o2_lines="$(grep -E 'pam_gnome_keyring|pam_kwallet5' "$pam_tp_etc/pam.d/login")" || true
  [[ "$pam_tp_o2_case" != GNOME* || -f "$pam_tp_etc/lightxdm/gnome-session-type.conf" ]] || pam_tp_o2_rc="$pam_tp_o2_rc, no GNOME session type"
  if [[ "$pam_tp_o2_rc" != 0 || "$pam_tp_o2_lines" != "$pam_tp_o2_want" || -e "$pam_tp_etc/pam.d/login.pacnew" ]] ||
    ! cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/o2_login"; then
    pam_tp_o2_report+=" [$pam_tp_o2_case, ${pam_tp_o2_args[*]}: rc=$pam_tp_o2_rc lines=$pam_tp_o2_lines out=$pam_tp_o2_out]"
  fi
done
if [[ -z "$pam_tp_o2_report" ]]; then
  pass "a stopped --pam-only --take-pacnew names the command that finishes it, with the desktop and the keyring choice of the stopped run"
else
  fail "--pam-only --take-pacnew command named by a stopped run:$pam_tp_o2_report"
fi

# (o3) TERM after any sudo command up to the rename of the staged rollback copy finds the login file, the rollback copy of an
# earlier takeover (or none) and the PAM records as before the run, with no new file beside them.
pam_tp_o3_report=""
for pam_tp_o3_prev in earlier none; do
  pam_tp_o3_cmd=""
  for pam_tp_o3_at in 1 2 3 4 5 6 7 8 9; do
    pam_tp_o3_row="$pam_tp_dir/o3_$pam_tp_o3_prev$pam_tp_o3_at"
    mkdir -p "$pam_tp_o3_row/tmp"
    reset_pam_tp_fixture
    printf 'gnome\n' >"$pam_tp_etc/lightxdm/pam-keyring"
    [[ "$pam_tp_o3_prev" == none ]] || printf 'login of an earlier takeover\n' >"$pam_tp_etc/pam.d/login.lightxdm-pre-pacnew"
    cp -a -- "$pam_tp_etc" "$pam_tp_o3_row/before"
    pam_tp_o3_rc=0
    # shellcheck disable=SC2016  # the bash -c body expands in the child shell
    pam_tp_o3_out="$(run_pam_tp_env env TMPDIR="$pam_tp_o3_row/tmp" PAM_TP_TERM_AT="$pam_tp_o3_at" PAM_TP_MARK="$pam_tp_o3_row/mark" bash -c '
      export PAM_TP_INSTALLER=$$
      exec bash "$@"
    ' _ "$REPO_ROOT/install.sh" --pam-only --take-pacnew --de i3 </dev/null 2>&1)" || pam_tp_o3_rc=$?
    pam_tp_o3_cmd="$(sed -n "${pam_tp_o3_at}p" "$pam_tp_o3_row/mark" 2>/dev/null)" || :
    pam_tp_o3_diff="$(diff -r --no-dereference -- "$pam_tp_o3_row/before" "$pam_tp_etc" 2>&1)" || :
    if [[ $pam_tp_o3_rc -ne 1 || -z "$pam_tp_o3_cmd" || -n "$pam_tp_o3_diff" || -n "$(ls -A -- "$pam_tp_o3_row/tmp")" ]]; then
      pam_tp_o3_report+=" [$pam_tp_o3_prev copy, TERM after ($pam_tp_o3_cmd): rc=$pam_tp_o3_rc diff=$pam_tp_o3_diff out=$pam_tp_o3_out]"
    fi
    [[ -n "$pam_tp_o3_cmd" && "$pam_tp_o3_cmd" != mv* ]] || break
  done
  [[ "$pam_tp_o3_cmd" == mv*"/login.lightxdm-pre-pacnew" ]] || pam_tp_o3_report+=" [$pam_tp_o3_prev copy: the rename was not reached]"
done
if [[ -z "$pam_tp_o3_report" ]]; then
  pass "--pam-only --take-pacnew keeps the login file, the rollback copy of an earlier takeover and the PAM records when TERM arrives after any command up to the new rollback copy"
else
  fail "--pam-only --take-pacnew stopped in its first steps:$pam_tp_o3_report"
fi

# (p) A failed read, hash, record or copy stops the takeover before the login file changes: exit 1 with its own message,
# and the login file, .pacnew, PAM records and an earlier rollback copy stay as they were with no new file beside them.
{
  printf '#!/usr/bin/env bash\nreal=%q\n' "$(type -P mktemp)"
  cat <<'EOF'
[[ "${PAM_TP_FAIL_MKTEMP:-0}" != 1 || "$*" != -d ]] || exit 1
exec "$real" "$@"
EOF
} >"$pam_tp_bin/mktemp"
{
  printf '#!/usr/bin/env bash\nreal=%q\n' "$(type -P sha256sum)"
  cat <<'EOF'
# Hashing the bytes of $PAM_TP_FAIL_HASH_OF from stdin fails.
if [[ $# -eq 0 && -n "${PAM_TP_FAIL_HASH_OF:-}" ]]; then
  bytes="$(cat; printf x)"
  [[ "$bytes" != "$(cat -- "$PAM_TP_FAIL_HASH_OF"; printf x)" ]] || exit 1
  printf '%s' "${bytes%x}" | "$real"
  exit
fi
exec "$real" "$@"
EOF
} >"$pam_tp_bin/sha256sum"
chmod +x "$pam_tp_bin/mktemp" "$pam_tp_bin/sha256sum"
pam_tp_p_L="$pam_tp_etc/pam.d/login"
pam_tp_p_report=""
for pam_tp_p_case in tmpdir read-pacnew hash-pacnew read-login hash-stripped hash-backup hash-login \
  record stage copy keep-earlier copy-earlier rename; do
  pam_tp_p_row="$pam_tp_dir/p_$pam_tp_p_case"
  mkdir -p "$pam_tp_p_row/tmp"
  reset_pam_tp_fixture
  printf '#%%PAM-1.0\n# earlier rollback copy\n' >"$pam_tp_p_L.lightxdm-pre-pacnew"
  printf 'gnome\n' >"$pam_tp_etc/lightxdm/pam-keyring"
  sha256sum <"$pam_tp_p_L.lightxdm.bak" | awk '{print $1}' >"$pam_tp_etc/lightxdm/pam-login-base"
  pam_tp_p_fault=()
  pam_tp_p_unreadable=""
  pam_tp_p_want="ERROR: Could not create rollback copy at $pam_tp_p_L.lightxdm-pre-pacnew before changing $pam_tp_p_L."
  case "$pam_tp_p_case" in
    tmpdir)
      pam_tp_p_fault=(PAM_TP_FAIL_MKTEMP=1)
      pam_tp_p_want="cannot tell: could not create temporary directory;"
      ;;
    read-pacnew)
      pam_tp_p_unreadable="pam.d/login.pacnew"
      pam_tp_p_want="cannot tell: could not read $pam_tp_p_L.pacnew;"
      ;;
    hash-pacnew)
      pam_tp_p_fault=(PAM_TP_FAIL_HASH_OF="$pam_tp_p_L.pacnew")
      pam_tp_p_want="cannot tell: failed to hash $pam_tp_p_L.pacnew;"
      ;;
    read-login)
      pam_tp_p_unreadable="pam.d/login"
      pam_tp_p_want="cannot tell: could not read $pam_tp_p_L;"
      ;;
    hash-stripped)
      pam_tp_p_fault=(PAM_TP_FAIL_HASH_OF="$pam_tp_p_L.lightxdm.bak")
      pam_tp_p_want="cannot tell: failed to hash stripped $pam_tp_p_L;"
      ;;
    hash-backup)
      # Without its last newline the backup differs from the stripped login file, which is hashed first.
      printf %s "$(<"$pam_tp_p_L.lightxdm.bak")" >"$pam_tp_p_row/bak"
      cp -- "$pam_tp_p_row/bak" "$pam_tp_p_L.lightxdm.bak"
      pam_tp_p_fault=(PAM_TP_FAIL_HASH_OF="$pam_tp_p_L.lightxdm.bak")
      pam_tp_p_want="cannot tell: failed to hash $pam_tp_p_L.lightxdm.bak;"
      ;;
    hash-login)
      pam_tp_p_fault=(PAM_TP_FAIL_HASH_OF="$pam_tp_p_L")
      pam_tp_p_want="cannot tell: failed to hash $pam_tp_p_L;"
      ;;
    record)
      pam_tp_p_unreadable="lightxdm/pam-keyring"
      pam_tp_p_want="ERROR: Could not save $pam_tp_etc/lightxdm/pam-keyring before changing $pam_tp_p_L."
      ;;
    stage) pam_tp_p_fault=(PAM_TP_SUDO_FAIL="mktemp -- */.lightxdm-pre-pacnew.XXXXXX") ;;
    copy) pam_tp_p_fault=(PAM_TP_SUDO_FAIL="cp -p -- */login */.lightxdm-pre-pacnew.*") ;;
    keep-earlier) pam_tp_p_fault=(PAM_TP_SUDO_FAIL="mktemp -- */.lightxdm-pre-pacnew-prev.XXXXXX") ;;
    copy-earlier) pam_tp_p_fault=(PAM_TP_SUDO_FAIL="cp -p -- */login.lightxdm-pre-pacnew */.lightxdm-pre-pacnew-prev.*") ;;
    rename) pam_tp_p_fault=(PAM_TP_SUDO_FAIL="mv -Tf -- */.lightxdm-pre-pacnew.* */login.lightxdm-pre-pacnew") ;;
  esac
  # Root reads a file of any mode.
  [[ -z "$pam_tp_p_unreadable" || $EUID -ne 0 ]] || continue
  cp -a -- "$pam_tp_etc" "$pam_tp_p_row/before"
  [[ -z "$pam_tp_p_unreadable" ]] || chmod 000 "$pam_tp_etc/$pam_tp_p_unreadable"
  pam_tp_p_rc=0
  pam_tp_p_out="$(TMPDIR="$pam_tp_p_row/tmp" run_pam_tp_env env "${pam_tp_p_fault[@]}" \
    bash "$REPO_ROOT/install.sh" --pam-only --take-pacnew --de i3 </dev/null 2>&1)" || pam_tp_p_rc=$?
  [[ -z "$pam_tp_p_unreadable" ]] || chmod 644 "$pam_tp_etc/$pam_tp_p_unreadable"
  pam_tp_p_problem=""
  [[ $pam_tp_p_rc -eq 1 ]] || pam_tp_p_problem+=" rc=$pam_tp_p_rc"
  [[ "$pam_tp_p_out" == *"$pam_tp_p_want"* ]] || pam_tp_p_problem+=" out=$pam_tp_p_out"
  pam_tp_p_diff="$(diff -r --no-dereference -- "$pam_tp_p_row/before" "$pam_tp_etc" 2>&1)" || pam_tp_p_problem+=" diff=$pam_tp_p_diff"
  [[ -z "$(ls -A -- "$pam_tp_p_row/tmp")" ]] || pam_tp_p_problem+=" tmp=$(ls -A -- "$pam_tp_p_row/tmp")"
  # Only the removal of its own staged copies may follow a command that failed.
  pam_tp_p_after="$(awk 'failed && !/^rm -f -- \// { print } $0 == "FAILED" { failed = 1 }' "$pam_tp_sudo_log")"
  [[ -z "$pam_tp_p_after" ]] || pam_tp_p_problem+=" after the failure=$pam_tp_p_after"
  [[ -z "$pam_tp_p_problem" ]] || pam_tp_p_report+=" $pam_tp_p_case:$pam_tp_p_problem;"
done
if [[ -z "$pam_tp_p_report" ]]; then
  pass "--pam-only --take-pacnew stops before the login file changes when a read, a hash, a record or the rollback copy fails, with its own message and every file as it was"
else
  fail "--pam-only --take-pacnew failed check or rollback copy ($pam_tp_p_report)"
fi

# Case 8e2: --pam-only, --update and --take-pacnew replace the optional auth line releases up to v1.1.0 wrote
pam_old_report=""
pam_old_line='auth       optional   pam_gnome_keyring.so'
for pam_old_mode in pam-only update take-pacnew; do
  reset_pam_tp_fixture
  mkdir -p "$pam_tp_state/lightxdm"
  printf 'de=i3\nno_packages=1\n' >"$pam_tp_state/lightxdm/install-choices"
  write_stock_login "$pam_tp_etc/pam.d/login"
  printf '%s\n' "$pam_old_line" "$PAM_GNOME_KEYRING_SESSION" >>"$pam_tp_etc/pam.d/login"
  case "$pam_old_mode" in
    pam-only) pam_old_args=(--pam-only) ;;
    update) pam_old_args=(--update --non-interactive) ;;
    take-pacnew) pam_old_args=(--pam-only --take-pacnew) ;;
  esac
  if [[ "$pam_old_mode" == take-pacnew ]]; then
    { cat -- "$pam_tp_etc/pam.d/login.pacnew"; printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION"; } >"$pam_tp_dir/old_expected"
  else
    rm -f -- "$pam_tp_etc/pam.d/login.pacnew"
    { cat -- "$pam_tp_etc/pam.d/login.lightxdm.bak"; printf '%s\n' "$PAM_GNOME_KEYRING_SESSION" "$PAM_GNOME_KEYRING_AUTH"; } >"$pam_tp_dir/old_expected"
  fi
  pam_old_rc=0
  pam_old_out="$(run_pam_tp_install "${pam_old_args[@]}" 2>&1)" || pam_old_rc=$?
  [[ $pam_old_rc -eq 0 ]] && cmp -s -- "$pam_tp_etc/pam.d/login" "$pam_tp_dir/old_expected" ||
    pam_old_report+=" [$pam_old_mode: rc=$pam_old_rc, login=$(cat -- "$pam_tp_etc/pam.d/login"), out=$pam_old_out]"
done
if [[ -z "$pam_old_report" ]]; then
  pass "--pam-only, --update and --take-pacnew replace the older optional keyring auth line with the current one"
else
  fail "older optional keyring auth line:$pam_old_report"
fi

rm -rf -- "$pam_tp_dir"

# Root state files go through publish_pam_state_file: a failed write keeps the old file and leaves no staging file,
# and a first write creates the directory 0755 and the file 0644 under any umask. The three state paths are readonly
# once install.sh is sourced, so each call runs in its own child shell; each row has its own login file.
pam_pub_dir="$TMP_DIR/pam_publish"
pam_pub_bin="$pam_pub_dir/bin"
mkdir -p "$pam_pub_bin"
cat >"$pam_pub_bin/install" <<'STUB'
#!/usr/bin/env bash
# Truncate a target inside the row's state directory and fail, as a full disk would; run the real install otherwise.
if [[ "${!#}" == "$PAM_PUB_FAIL_DIR"/* ]]; then
  : >"${!#}"
  exit 1
fi
exec "$PAM_PUB_REAL_INSTALL" "$@"
STUB
chmod +x "$pam_pub_bin/install"
pam_pub_real_install="$(command -v install)"
# Run "${@:3}" after sourcing install.sh, with row $1's state paths and $2 first in PATH.
pam_pub_run() {
  local row="$1" path_dir="$2"
  shift 2
  # shellcheck disable=SC2016  # expand inside the child shell
  env PAM_KEYRING_STATE="$row/lightxdm/pam-keyring" PAM_LOGIN_BASE_STATE="$row/lightxdm/pam-login-base" \
    GNOME_SESSION_TYPE_DEST="$row/lightxdm/gnome-session-type.conf" LOGIN_FILE="$row/login" \
    PAM_PUB_FAIL_DIR="$row/lightxdm" PAM_PUB_REAL_INSTALL="$pam_pub_real_install" PATH="$path_dir:$PATH" \
    bash -c 'source "$1/install.sh" && "${@:2}"' _ "$REPO_ROOT" "$@"
}

# Row A: the install stub fails every write into the state directory after truncating its target.
pam_pub_a="$pam_pub_dir/a"
mkdir -p "$pam_pub_a/lightxdm"
chmod 755 "$pam_pub_a/lightxdm"
printf 'kwallet\n' >"$pam_pub_a/lightxdm/pam-keyring"
printf 'old-sum\n' >"$pam_pub_a/lightxdm/pam-login-base"
printf '# old session type\n' >"$pam_pub_a/lightxdm/gnome-session-type.conf"
chmod 644 "$pam_pub_a/lightxdm/pam-keyring" "$pam_pub_a/lightxdm/pam-login-base" "$pam_pub_a/lightxdm/gnome-session-type.conf"
pam_pub_a_rcs=""
write_stock_login "$pam_pub_a/login"
pam_pub_rc=0
pam_pub_run "$pam_pub_a" "$pam_pub_bin" configure_pam gnome >/dev/null 2>&1 || pam_pub_rc=$?
pam_pub_a_rcs+=" pam=$pam_pub_rc"
pam_pub_rc=0
UPDATE_LOGIN_SUM=new-sum pam_pub_run "$pam_pub_a" "$pam_pub_bin" record_login_base >/dev/null 2>&1 || pam_pub_rc=$?
pam_pub_a_rcs+=" base=$pam_pub_rc"
write_stock_login "$pam_pub_a/login"
pam_pub_rc=0
pam_pub_run "$pam_pub_a" "$pam_pub_bin" configure_gnome_session_type gnome testuser >/dev/null 2>&1 || pam_pub_rc=$?
pam_pub_a_rcs+=" gnome=$pam_pub_rc"
pam_pub_a_left="$(find "$pam_pub_a/lightxdm" -name '.lightxdm-state.*')"
if [[ "$pam_pub_a_rcs" != *=0* && -z "$pam_pub_a_left" ]] &&
  cmp -s -- "$pam_pub_a/lightxdm/pam-keyring" <(printf 'kwallet\n') &&
  cmp -s -- "$pam_pub_a/lightxdm/pam-login-base" <(printf 'old-sum\n') &&
  cmp -s -- "$pam_pub_a/lightxdm/gnome-session-type.conf" <(printf '# old session type\n'); then
  pass "root state files keep their old content and leave no staging file when the write fails"
else
  fail "root state files keep their old content: rc=$pam_pub_a_rcs left=$pam_pub_a_left keyring=$(cat -- "$pam_pub_a/lightxdm/pam-keyring") base=$(cat -- "$pam_pub_a/lightxdm/pam-login-base") gnome=$(cat -- "$pam_pub_a/lightxdm/gnome-session-type.conf")"
fi

# Row B: no state directory yet, umask 077 and the real install.
pam_pub_b="$pam_pub_dir/b"
mkdir -p "$pam_pub_b"
pam_pub_b_rcs=""
write_stock_login "$pam_pub_b/login"
pam_pub_rc=0
(umask 077 && pam_pub_run "$pam_pub_b" "$STUB_BIN" configure_pam gnome) >/dev/null 2>&1 || pam_pub_rc=$?
pam_pub_b_rcs+=" pam=$pam_pub_rc"
pam_pub_rc=0
(umask 077 && UPDATE_LOGIN_SUM=new-sum pam_pub_run "$pam_pub_b" "$STUB_BIN" record_login_base) >/dev/null 2>&1 || pam_pub_rc=$?
pam_pub_b_rcs+=" base=$pam_pub_rc"
pam_pub_rc=0
(umask 077 && pam_pub_run "$pam_pub_b" "$STUB_BIN" configure_gnome_session_type gnome testuser) >/dev/null 2>&1 || pam_pub_rc=$?
pam_pub_b_rcs+=" gnome=$pam_pub_rc"
pam_pub_b_modes="$(stat -c %a -- "$pam_pub_b/lightxdm" "$pam_pub_b/lightxdm/pam-keyring" "$pam_pub_b/lightxdm/pam-login-base" \
  "$pam_pub_b/lightxdm/gnome-session-type.conf" 2>&1 | tr '\n' ' ')"
pam_pub_b_left="$(find "$pam_pub_b/lightxdm" -name '.lightxdm-state.*' 2>&1)"
if [[ "$pam_pub_b_rcs" == " pam=0 base=0 gnome=0" && "$pam_pub_b_modes" == "755 644 644 644 " && -z "$pam_pub_b_left" ]] &&
  cmp -s -- "$pam_pub_b/lightxdm/pam-keyring" <(printf 'gnome\n') &&
  cmp -s -- "$pam_pub_b/lightxdm/pam-login-base" <(printf 'new-sum\n') &&
  cmp -s -- "$pam_pub_b/lightxdm/gnome-session-type.conf" "$REPO_ROOT/pam/gnome-session-type.conf"; then
  pass "root state files are created 0644 with their 0755 directory under umask 077"
else
  fail "root state files are created 0644: rc=$pam_pub_b_rcs modes=$pam_pub_b_modes left=$pam_pub_b_left"
fi
rm -rf -- "$pam_pub_dir"
