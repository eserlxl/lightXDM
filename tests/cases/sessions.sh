#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Autologin overrides, PAM constant and lint self-checks, X11 and Wayland startup, and the TTY1 guard.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Enabling autologin replaces a legacy lightXDM override.conf for another user
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh removes a legacy override.conf when switching users (unshare -r unavailable)"
else
  switch_dir="$TMP_DIR/autologin_switch"
  mkdir -p "$switch_dir/getty.d"
  # shellcheck disable=SC2016  # $TERM is a literal for systemd, not a shell expansion
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin olduser --noclear %%I $TERM\n' >"$switch_dir/getty.d/override.conf"
  set +e
  output="$(env OVERRIDE_DIR="$switch_dir/getty.d" LOGIN_FILE="$switch_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$(command -p id -un)" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$switch_dir/getty.d/override.conf" ]] &&
    grep -q -- "--autologin $(command -p id -un) " "$switch_dir/getty.d/lightxdm-autologin.conf"; then
    pass "enable-autologin.sh removes a legacy override.conf when switching users"
  else
    fail "enable-autologin.sh legacy override on enable (status=$status, output=$output)"
  fi
fi

# Case 55: enable-autologin.sh --disable warns by name when a remaining drop-in still enables autologin, and stays quiet otherwise
if [[ $can_unshare -eq 0 ]]; then
  skip "enable-autologin.sh --disable warns about remaining autologin drop-ins (unshare -r unavailable)"
else
  dis_warn_dir="$TMP_DIR/disable_autologin_warning"
  mkdir -p "$dis_warn_dir"
  env OVERRIDE_DIR="$dis_warn_dir" LOGIN_FILE="$dis_warn_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" >/dev/null 2>&1
  cat >"$dis_warn_dir/10-plain.conf" <<'EOF'
[Service]
# ExecStart=-/usr/bin/agetty --autologin commented --noclear %I $TERM
ExecStart=-/usr/bin/agetty --noclear %I $TERM
EOF
  cat >"$dis_warn_dir/20-reset.conf" <<'EOF'
[Service]
ExecStart=-/usr/bin/agetty --autologin resetuser --noclear %I $TERM
ExecStart=
ExecStart=-/usr/bin/agetty --noclear %I $TERM
EOF
  cat >"$dis_warn_dir/90-extra.conf" <<'EOF'
[Service]
  ExecStart = -/usr/bin/agetty --autologin extrauser --noclear %I $TERM
EOF
  cat >"$dis_warn_dir/override.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin customuser --noclear %I $TERM
TTYVTDisallocate=no
EOF
  set +e
  out_dis_warn="$(env OVERRIDE_DIR="$dis_warn_dir" LOGIN_FILE="$dis_warn_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable 2>&1)"
  st_dis_warn=$?
  set -e

  rm -f "$dis_warn_dir/90-extra.conf"
  cat >"$dis_warn_dir/override.conf" <<'EOF'
[Service]
TTYVTDisallocate=no
# ExecStart=-/usr/bin/agetty --autologin commented --noclear %I $TERM
EOF
  set +e
  out_dis_quiet="$(env OVERRIDE_DIR="$dis_warn_dir" LOGIN_FILE="$dis_warn_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" --disable 2>&1)"
  st_dis_quiet=$?
  set -e

  if [[ $st_dis_warn -eq 0 && ! -e "$dis_warn_dir/lightxdm-autologin.conf" && -f "$dis_warn_dir/override.conf" ]] &&
    [[ "$out_dis_warn" == *"Warning: $dis_warn_dir/90-extra.conf"*"Warning: $dis_warn_dir/override.conf"*"Autologin disabled."* ]] &&
    [[ "$out_dis_warn" != *"$dis_warn_dir/10-plain.conf"* && "$out_dis_warn" != *"$dis_warn_dir/20-reset.conf"* ]] &&
    [[ $st_dis_quiet -eq 0 && "$out_dis_quiet" == *"Keeping $dis_warn_dir/override.conf"* && "$out_dis_quiet" != *"Warning:"* ]]; then
    pass "enable-autologin.sh --disable warns by name only for drop-ins still enabling autologin"
  else
    fail "enable-autologin.sh --disable autologin warning (warn=$st_dis_warn:$out_dis_warn | quiet=$st_dis_quiet:$out_dis_quiet)"
  fi
fi

# Case 56: configure_pam PAM constants stay in the keyring line list uninstall.sh shares
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak"
write_stock_login
configure_pam "plasma" 2>/dev/null
plasma_pam_content="$(cat "$LOGIN_FILE")"
configure_pam "gnome" 2>/dev/null
gnome_pam_content="$(cat "$LOGIN_FILE")"
pam_written_lines="$plasma_pam_content"$'\n'"$gnome_pam_content"
pam_sync_errors=()
pam_seen_lines=()
keyring_list_values="$(printf '%s\n' "${LIGHTXDM_KEYRING_LINES[@]}")"
for pam_const in PAM_KWALLET_AUTH PAM_KWALLET_SESSION PAM_GNOME_KEYRING_AUTH PAM_GNOME_KEYRING_SESSION; do
  pam_decl="$(declare -p "$pam_const" 2>/dev/null || true)"
  pam_line="${!pam_const-}"
  if [[ "$pam_decl" != "declare -r ${pam_const}="* || -z "$pam_line" ]]; then
    pam_sync_errors+=("${pam_const}:not-readonly")
    continue
  fi
  if [[ ${#pam_seen_lines[@]} -gt 0 ]]; then
    for seen_line in "${pam_seen_lines[@]}"; do
      if [[ "$seen_line" == "$pam_line" ]]; then
        pam_sync_errors+=("${pam_const}:duplicate")
        continue 2
      fi
    done
  fi
  pam_seen_lines+=("$pam_line")
  if ! grep -Fxq -- "$pam_line" <<<"$pam_written_lines"; then
    pam_sync_errors+=("${pam_const}:not-written-by-configure_pam")
  fi
  if ! grep -Fxq -- "$pam_line" <<<"$keyring_list_values"; then
    pam_sync_errors+=("${pam_const}:not-in-LIGHTXDM_KEYRING_LINES")
  fi
done
keyring_list_install="$(sed -n '/^readonly LIGHTXDM_KEYRING_LINES=(/,/^)/p' "$REPO_ROOT/install.sh")"
keyring_list_uninstall="$(sed -n '/^readonly LIGHTXDM_KEYRING_LINES=(/,/^)/p' "$REPO_ROOT/uninstall.sh")"
# Four current lines, the two optional auth lines releases up to v1.1.0 appended, and the auth line from before 2026-11-03.
if [[ -z "$keyring_list_install" || "$keyring_list_install" != "$keyring_list_uninstall" ||
  ${#LIGHTXDM_KEYRING_LINES[@]} -ne 7 ]] ||
  ! grep -Fxq -- "auth       optional   pam_kwallet5.so" <<<"$keyring_list_values" ||
  ! grep -Fxq -- "auth       optional   pam_gnome_keyring.so" <<<"$keyring_list_values" ||
  ! grep -Fxq -- "auth       optional   pam_gnome_keyring.so auto_start" <<<"$keyring_list_values"; then
  pam_sync_errors+=("keyring-list:${#LIGHTXDM_KEYRING_LINES[@]}")
fi
if [[ ${#pam_sync_errors[@]} -eq 0 ]]; then
  pass "configure_pam PAM constants are in the keyring line list install.sh and uninstall.sh share"
else
  fail "PAM constant drift between install.sh and uninstall.sh (${pam_sync_errors[*]})"
fi

# The scripts look for each other's files, so a path has the same default in all of them. install.sh calls OVERRIDE_DIR
# AUTOLOGIN_DROPIN_DIR.
path_defaults="$(cd -- "$REPO_ROOT" && grep -ohE '[$][{][A-Z0-9_]+:-/[^}]*[}]' install.sh uninstall.sh enable-autologin.sh lib/*.sh pam/*.sh |
  sed 's/AUTOLOGIN_DROPIN_DIR/OVERRIDE_DIR/' | LC_ALL=C sort -u)"
path_conflicts="$(cut -d: -f1 <<<"$path_defaults" | uniq -d)"
if [[ "$path_defaults" == *"{LOGIN_FILE:-/etc/pam.d/login}"* && -z "$path_conflicts" ]]; then
  pass "a path that several scripts use has the same default in all of them"
else
  fail "different defaults for the same path: $path_conflicts in $path_defaults"
fi

# GNOME PAM block constants stay readonly in install.sh, emitted by gnome_session_type_block, unused as literals under lib/, and identical in uninstall.sh.
gnome_marker_errors=()
for gnome_marker_const in GNOME_PAM_MARKER GNOME_PAM_TTY_GATE GNOME_PAM_ENV_LINE; do
  gnome_marker_decl="$(declare -p "$gnome_marker_const" 2>/dev/null || true)"
  if [[ "$gnome_marker_decl" != "declare -r ${gnome_marker_const}="* || -z "${!gnome_marker_const-}" ]]; then
    gnome_marker_errors+=("${gnome_marker_const}:not-readonly")
  fi
  gnome_marker_install="$(sed -n "/^readonly ${gnome_marker_const}=/p" "$REPO_ROOT/install.sh")"
  gnome_marker_uninstall="$(sed -n "/^readonly ${gnome_marker_const}=/p" "$REPO_ROOT/uninstall.sh")"
  if [[ -z "$gnome_marker_install" || "$gnome_marker_install" == *$'\n'* ||
    "$gnome_marker_install" != "$gnome_marker_uninstall" ]]; then
    gnome_marker_errors+=("${gnome_marker_const}:entry-script-mismatch")
  fi
done
# fixtures.sh exports GNOME_SESSION_TYPE_DEST (declare -rx), so pin its default declaration outside the loop.
gnome_dest_install="$(sed -n '/^readonly GNOME_SESSION_TYPE_DEST=/p' "$REPO_ROOT/install.sh")"
gnome_dest_uninstall="$(sed -n '/^readonly GNOME_SESSION_TYPE_DEST=/p' "$REPO_ROOT/uninstall.sh")"
if [[ -z "$gnome_dest_install" || "$gnome_dest_install" == *$'\n'* ||
  "$gnome_dest_install" != "$gnome_dest_uninstall" ]]; then
  gnome_marker_errors+=("GNOME_SESSION_TYPE_DEST:entry-script-mismatch")
fi
if [[ -z "${GNOME_PAM_ENV_LINE-}" || "${GNOME_PAM_ENV_LINE-}" != *"conffile=${GNOME_SESSION_TYPE_DEST-}" ]]; then
  gnome_marker_errors+=("env-line-dest-mismatch")
fi
gnome_block_lines=()
mapfile -t gnome_block_lines < <(gnome_session_type_block testuser)
if [[ -z "${GNOME_PAM_MARKER-}" || "${gnome_block_lines[0]-}" != "${GNOME_PAM_MARKER-}" ]]; then
  gnome_marker_errors+=("block-header-mismatch")
fi
if [[ -z "${GNOME_PAM_TTY_GATE-}" || "${gnome_block_lines[1]-}" != "${GNOME_PAM_TTY_GATE-}" ]]; then
  gnome_marker_errors+=("block-tty-gate-mismatch")
fi
if [[ -z "${GNOME_PAM_ENV_LINE-}" || "${gnome_block_lines[3]-}" != "${GNOME_PAM_ENV_LINE-}" ]]; then
  gnome_marker_errors+=("block-env-line-mismatch")
fi
if [[ -n "${GNOME_PAM_MARKER-}" ]] && grep -Fq -- "$GNOME_PAM_MARKER" "$REPO_ROOT"/lib/*.sh; then
  gnome_marker_errors+=("marker-literal-in-lib")
fi
if { [[ -n "${GNOME_PAM_TTY_GATE-}" ]] && grep -Fq -- "$GNOME_PAM_TTY_GATE" "$REPO_ROOT"/lib/*.sh; } ||
  grep -Fq -- 'tty notin tty1:/dev/tty1' "$REPO_ROOT"/lib/*.sh; then
  gnome_marker_errors+=("tty-gate-literal-in-lib")
fi
if grep -Fq -- 'pam_env.so readenv=0 user_readenv=0' "$REPO_ROOT"/lib/*.sh; then
  gnome_marker_errors+=("env-line-literal-in-lib")
fi
if [[ ${#gnome_marker_errors[@]} -eq 0 ]]; then
  pass "GNOME PAM block constants stay synced between install.sh, lib/ and uninstall.sh"
else
  fail "GNOME PAM block constant drift between install.sh, lib/ and uninstall.sh (${gnome_marker_errors[*]})"
fi

# An empty or omitted value is JSON null, also under nounset.
for json_entry in install.sh uninstall.sh enable-autologin.sh; do
  # shellcheck disable=SC2016  # The child shell sources one entry point at a time.
  if bash -uc 'source "$1"
    [[ "$(json_str_or_null "")" == null && "$(json_str_or_null)" == null ]]
  ' _ "$REPO_ROOT/$json_entry"; then
    pass "$json_entry prints null for an empty or omitted JSON value under nounset"
  else
    fail "$json_entry nullable JSON string under nounset"
  fi

  json_args=("" $'a"b\\c\n')
  json_expected='["", "a\"b\\c\n"]'
  if [[ "$json_entry" == install.sh ]]; then
    json_args=('quoted"key' "${json_args[@]}")
    json_expected='  "quoted\"key": '"$json_expected"
  fi
  # shellcheck disable=SC2016  # Pass the array arguments to the sourced entry point.
  if json_out="$(bash -uc 'source "$1"; shift; print_json_string_array "$@"' _ "$REPO_ROOT/$json_entry" "${json_args[@]}")" &&
    [[ "$json_out" == "$json_expected" ]]; then
    pass "$json_entry preserves its JSON string array format"
  else
    fail "$json_entry JSON string array (expected $json_expected, got $json_out)"
  fi
done

# The reports print their values without a process for each. The locale of the caller stays: ü is one character after it.
json_printf_case() {
  local value="" old="" new="" JSON_STRS=()
  for value in "" $'a"b\\c\n' $'\x01\x1f\x7f ü\n\n' '%s %d \n'; do
    old="$(printf '"a": %s, "b": %s|' "$(json_str "$value")" "$(json_str x)"; printf '"c": %s|' "$(json_str_or_null "$value")")"
    new="$(json_printf '"a": %s, "b": %s|' "$value" x; json_printf_or_null '"c": %s|' "$value")"
    [[ "$new" == "$old" ]] || { echo "want $old, got $new"; return 1; }
  done
  json_strs "" $'ü"\n'
  value=ü
  [[ "${JSON_STRS[*]}" == '"" "ü\"\n"' ]] && LC_ALL=C.UTF-8 && json_strs ü && [[ ${#value} -eq 1 ]] || { echo "array: ${JSON_STRS[*]}, ${#value}"; return 1; }
}
if output="$(json_printf_case)"; then
  pass "json_printf prints what json_str and json_str_or_null print"
else
  fail "json_printf (output=$output)"
fi

# The answer of dirname itself, for every shape of path that a variable of the user can hold.
parent_dir_case() {
  local path="" want="" got=""
  for path in "" . .. x x/ x//y x/y// / // /// /x //x ///x /x/ /x//y/ //x/y ./x -x -x/y $'/a\n/b' $'/a/b\n' $'\n' '/a*/[b]' '/ü/ş'; do
    IFS= read -r -d '' want < <(dirname -z -- "$path")
    set_parent_dir got "$path"
    [[ "$got" == "$want" ]] || { printf '%q: want %q, got %q\n' "$path" "$want" "$got"; return 1; }
  done
}
if output="$(parent_dir_case 2>&1)"; then
  pass "set_parent_dir gives the answer of dirname"
else
  fail "set_parent_dir (output=$output)"
fi

# The pinned list must name every version of every bundled home template, the current ones included.
if [[ -e "$REPO_ROOT/.git" ]] && git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if [[ "$(git -C "$REPO_ROOT" rev-parse --is-shallow-repository 2>/dev/null)" == true ]]; then
    skip "dotfiles/template-history.sha256 matches the git history (shallow clone)"
  elif template_history="$(bash "$REPO_ROOT/tests/template-history.sh")" &&
    [[ -n "$template_history" && "$template_history" == "$(<"$REPO_ROOT/dotfiles/template-history.sha256")" ]]; then
    pass "dotfiles/template-history.sha256 lists every version of the bundled home templates"
  else
    fail "dotfiles/template-history.sha256 is stale; regenerate it: bash tests/template-history.sh > dotfiles/template-history.sha256.tmp && mv dotfiles/template-history.sha256.tmp dotfiles/template-history.sha256"
  fi
else
  skip "dotfiles/template-history.sha256 matches the git history (not a git checkout)"
fi

# tests/template-history.sh skips --check and refuses generate in a shallow clone
if ! command -v git >/dev/null 2>&1; then
  skip "tests/template-history.sh shallow-clone skip and generate refusal (git unavailable)"
else
  th_full_dir="$TMP_DIR/th-full"
  th_shallow_dir="$TMP_DIR/th-shallow"
  rm -rf -- "$th_full_dir" "$th_shallow_dir"
  mkdir -p "$th_full_dir/tests" "$th_full_dir/dotfiles"
  cp -- "$REPO_ROOT/tests/template-history.sh" "$th_full_dir/tests/template-history.sh"
  printf '#!/usr/bin/env bash\necho v1\n' >"$th_full_dir/dotfiles/.bash_profile"
  env -u GIT_DIR -u GIT_WORK_TREE git -C "$th_full_dir" init -q
  env -u GIT_DIR -u GIT_WORK_TREE git -C "$th_full_dir" add -- tests/template-history.sh dotfiles/.bash_profile
  env -u GIT_DIR -u GIT_WORK_TREE git -C "$th_full_dir" -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m first
  printf '#!/usr/bin/env bash\necho v2\n' >"$th_full_dir/dotfiles/.bash_profile"
  printf 'committed list\n' >"$th_full_dir/dotfiles/template-history.sha256"
  env -u GIT_DIR -u GIT_WORK_TREE git -C "$th_full_dir" add -- dotfiles/.bash_profile dotfiles/template-history.sha256
  env -u GIT_DIR -u GIT_WORK_TREE git -C "$th_full_dir" -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m second
  env -u GIT_DIR -u GIT_WORK_TREE git clone -q --depth 1 "file://$th_full_dir" "$th_shallow_dir"

  th_sh_chk_out_file="$TMP_DIR/th-shallow-check.out"
  th_sh_chk_err_file="$TMP_DIR/th-shallow-check.err"
  th_sh_gen_out_file="$TMP_DIR/th-shallow-gen.out"
  th_sh_gen_err_file="$TMP_DIR/th-shallow-gen.err"
  set +e
  (
    cd "$th_shallow_dir" || exit 1
    env -u GIT_DIR -u GIT_WORK_TREE bash tests/template-history.sh --check
  ) >"$th_sh_chk_out_file" 2>"$th_sh_chk_err_file"
  th_sh_chk_rc=$?
  (
    cd "$th_shallow_dir" || exit 1
    env -u GIT_DIR -u GIT_WORK_TREE bash tests/template-history.sh
  ) >"$th_sh_gen_out_file" 2>"$th_sh_gen_err_file"
  th_sh_gen_rc=$?
  set -e
  th_sh_chk_out="$(<"$th_sh_chk_out_file")"
  th_sh_gen_out="$(<"$th_sh_gen_out_file")"
  th_sh_gen_err="$(<"$th_sh_gen_err_file")"
  if [[ $th_sh_chk_rc -eq 0 && "$th_sh_chk_out" == *"shallow clone"* &&
    $th_sh_gen_rc -eq 1 && -z "$th_sh_gen_out" &&
    "$th_sh_gen_err" == *"refusing to regenerate"* && "$th_sh_gen_err" == *"git fetch --unshallow"* ]]; then
    pass "tests/template-history.sh skips --check and refuses generate in a shallow clone"
  else
    fail "tests/template-history.sh shallow-clone behavior (chk_rc=$th_sh_chk_rc chk_out=$th_sh_chk_out gen_rc=$th_sh_gen_rc gen_out=$th_sh_gen_out gen_err=$th_sh_gen_err)"
  fi

  # The regenerate command docs/development.md prints keeps the committed list when generation is refused.
  # shellcheck disable=SC2016 # the backticks are Markdown code-span delimiters
  th_doc_cmd="$(sed -n 's/.*`\(bash tests\/template-history\.sh > [^`]*\)`.*/\1/p' "$REPO_ROOT/docs/development.md")"
  set +e
  (
    cd "$th_shallow_dir" || exit 1
    env -u GIT_DIR -u GIT_WORK_TREE bash -c "$th_doc_cmd"
  ) >/dev/null 2>&1
  set -e
  if [[ -n "$th_doc_cmd" ]] && cmp -s "$th_full_dir/dotfiles/template-history.sha256" "$th_shallow_dir/dotfiles/template-history.sha256"; then
    pass "docs/development.md's regenerate command leaves template-history.sha256 intact when a shallow clone refuses"
  else
    fail "docs/development.md's regenerate command changed template-history.sha256 in a shallow clone (cmd=$th_doc_cmd, list=$(cat "$th_shallow_dir/dotfiles/template-history.sha256" 2>&1))"
  fi

  # A copy without a .git of its own inside another repository, where git answers for the outer one.
  th_outer_dir="$TMP_DIR/th-outer"
  mkdir -p "$th_outer_dir"
  cp -R -- "$th_full_dir" "$th_outer_dir/copy"
  rm -rf -- "$th_outer_dir/copy/.git"
  printf 'copy/\n' >"$th_outer_dir/.gitignore"
  git -C "$th_outer_dir" init -q
  git -C "$th_outer_dir" add -- .gitignore
  git -C "$th_outer_dir" -c user.name=t -c user.email=t@t commit -q -m outer
  th_outer_rc=0
  th_outer_out="$(bash "$th_outer_dir/copy/tests/template-history.sh" 2>"$TMP_DIR/th-outer.err")" || th_outer_rc=$?
  th_outer_err="$(<"$TMP_DIR/th-outer.err")"
  th_outer_chk_rc=0
  th_outer_chk="$(bash "$th_outer_dir/copy/tests/template-history.sh" --check 2>&1)" || th_outer_chk_rc=$?
  if [[ $th_outer_rc -eq 1 && -z "$th_outer_out" && "$th_outer_err" == *"refusing to regenerate"*"full git clone of this project"* &&
    $th_outer_chk_rc -eq 0 && "$th_outer_chk" == "Skipping dotfiles/template-history.sha256 check (.git absent or not a git work tree)." ]]; then
    pass "tests/template-history.sh refuses generate and skips --check in a copy without .git inside another repository"
  else
    fail "tests/template-history.sh in a copy without .git (rc=$th_outer_rc out=$th_outer_out err=$th_outer_err chk_rc=$th_outer_chk_rc chk=$th_outer_chk)"
  fi

  # log.showSignature puts the words of the gpg program between the raw lines of git log. The repository names a
  # stand-in as that program, so the real gpg is never run.
  th_signed_dir="$TMP_DIR/th-signed"
  cp -R -- "$th_full_dir" "$th_signed_dir"
  cat >"$TMP_DIR/th-gpg" <<'EOF'
#!/usr/bin/env bash
case " $* " in
  *" --verify "*)
    echo "gpg: Signature made by a stand-in" >&2
    echo "[GNUPG:] GOODSIG 0123456789ABCDEF stand-in"
    ;;
  *" -bsau "*)
    cat >/dev/null
    printf '%s\n' '-----BEGIN PGP SIGNATURE-----' '' 'stand-in' '-----END PGP SIGNATURE-----'
    echo "[GNUPG:] SIG_CREATED " >&2
    ;;
  *)
    echo "unexpected gpg call: $*" >&2
    exit 2
    ;;
esac
EOF
  chmod +x "$TMP_DIR/th-gpg"
  git -C "$th_signed_dir" config gpg.program "$TMP_DIR/th-gpg"
  git -C "$th_signed_dir" -c user.name=t -c user.email=t@t -c core.hooksPath=/dev/null commit -q --amend -S -m signed
  th_signed_rc=0
  th_signed_plain="$(bash "$th_signed_dir/tests/template-history.sh" 2>&1)" || th_signed_rc=$?
  th_signed_env=(env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=log.showSignature GIT_CONFIG_VALUE_0=true)
  th_signed_log="$("${th_signed_env[@]}" git -C "$th_signed_dir" log -1 2>&1)" || true
  th_signed_out="$("${th_signed_env[@]}" bash "$th_signed_dir/tests/template-history.sh" 2>&1)" || th_signed_rc=$?
  if [[ $th_signed_rc -eq 0 && "$th_signed_log" == *"Signature made by a stand-in"* &&
    "$th_signed_plain" == *"  dotfiles/.bash_profile"* && "$th_signed_out" == "$th_signed_plain" ]]; then
    pass "tests/template-history.sh prints the same list when git shows signatures in its log"
  else
    fail "tests/template-history.sh prints the same list when git shows signatures in its log (rc=$th_signed_rc log=$th_signed_log plain=$th_signed_plain out=$th_signed_out)"
  fi
fi

# lint.sh checks a hand-written list; every tracked shell script and session template must be on it.
if [[ -e "$REPO_ROOT/.git" ]] && git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  lint_listed="$(sed -n '/^scripts=(/,/^)/p' "$REPO_ROOT/lint.sh" | sed -e '1d' -e '$d' -e 's/^[[:space:]]*//')"
  lint_missing=()
  while IFS= read -r lint_file; do
    [[ -z "$lint_file" || "$lint_file" == *.desktop ]] && continue
    grep -Fxq -- "$lint_file" <<<"$lint_listed" || lint_missing+=("$lint_file")
  done < <(git -C "$REPO_ROOT" ls-files -- '*.sh' 'dotfiles/.*' 'bin/*')
  if [[ ${#lint_missing[@]} -eq 0 ]]; then
    pass "lint.sh lists every tracked shell script and session template"
  else
    fail "lint.sh misses tracked shell files: ${lint_missing[*]}"
  fi
else
  skip "lint.sh file-list coverage (not a git checkout)"
fi

# tests/template-history.sh --help, non-git skip, and --check drift detection
th_test_dir="$TMP_DIR/template_history_checks"
rm -rf -- "$th_test_dir"
mkdir -p "$th_test_dir/nogit/tests"
cp -- "$REPO_ROOT/tests/template-history.sh" "$th_test_dir/nogit/tests/template-history.sh"
set +e
th_help_out="$(bash "$REPO_ROOT/tests/template-history.sh" --help 2>&1)"
th_help_rc=$?
th_nogit_out="$(bash "$th_test_dir/nogit/tests/template-history.sh" --check 2>&1)"
th_nogit_rc=$?
set -e
th_ok=1
th_report=""
if [[ $th_help_rc -ne 0 || "$th_help_out" != *"--check"* || "$th_help_out" != *"Usage:"* ]]; then
  th_ok=0
  th_report+=" [help rc=$th_help_rc]"
fi
if [[ $th_nogit_rc -ne 0 || "$th_nogit_out" != *"Skipping"* ]]; then
  th_ok=0
  th_report+=" [nogit rc=$th_nogit_rc out=$th_nogit_out]"
fi
if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  set +e
  th_sync_out="$(bash "$REPO_ROOT/tests/template-history.sh" --check 2>&1)"
  th_sync_rc=$?
  set -e
  if [[ $th_sync_rc -ne 0 ]]; then
    th_ok=0
    th_report+=" [sync rc=$th_sync_rc out=$th_sync_out]"
  fi
  th_git_repo="$th_test_dir/git_repo"
  mkdir -p "$th_git_repo/tests" "$th_git_repo/dotfiles"
  cp -- "$REPO_ROOT/tests/template-history.sh" "$th_git_repo/tests/template-history.sh"
  printf '#!/usr/bin/env bash\necho test\n' >"$th_git_repo/dotfiles/.bash_profile"
  git -C "$th_git_repo" init -q
  git -C "$th_git_repo" add -- dotfiles/.bash_profile tests/template-history.sh
  git -C "$th_git_repo" -c user.name=Test -c user.email=test@example.com commit -q -m init
  bash "$th_git_repo/tests/template-history.sh" >"$th_git_repo/dotfiles/template-history.sha256"
  set +e
  th_fit_out="$(bash "$th_git_repo/tests/template-history.sh" --check 2>&1)"
  th_fit_rc=$?
  printf '0000000000000000000000000000000000000000000000000000000000000000  dotfiles/.bash_profile\n' >>"$th_git_repo/dotfiles/template-history.sha256"
  th_drift_out="$(bash "$th_git_repo/tests/template-history.sh" --check 2>&1)"
  th_drift_rc=$?
  set -e
  if [[ $th_fit_rc -ne 0 ]]; then
    th_ok=0
    th_report+=" [fixture-sync rc=$th_fit_rc out=$th_fit_out]"
  fi
  if [[ $th_drift_rc -ne 1 || "$th_drift_out" != *"regenerate"* ]]; then
    th_ok=0
    th_report+=" [drift rc=$th_drift_rc out=$th_drift_out]"
  fi
fi
if [[ $th_ok -eq 1 ]]; then
  pass "tests/template-history.sh --help, non-git skip, and --check drift detection"
else
  fail "tests/template-history.sh --check checks:$th_report"
fi

# lint.sh rejects Python syntax errors in tests/ without leaving __pycache__ or *.pyc
if ! command -v python3 >/dev/null 2>&1; then
  skip "lint.sh Python syntax-error rejection (python3 unavailable)"
else
  lint_py_dir="$TMP_DIR/lint_py_fixture"
  rm -rf -- "$lint_py_dir"
  mkdir -p "$lint_py_dir/tests" "$lint_py_dir/stub_bin"
  cp -- "$REPO_ROOT/lint.sh" "$lint_py_dir/lint.sh"
  cp -- "$REPO_ROOT/tests/template-history.sh" "$lint_py_dir/tests/template-history.sh"
  while IFS= read -r lint_stub_rel; do
    [[ -z "$lint_stub_rel" || "$lint_stub_rel" == "lint.sh" || "$lint_stub_rel" == "tests/template-history.sh" ]] && continue
    mkdir -p "$lint_py_dir/$(dirname -- "$lint_stub_rel")"
    printf '#!/usr/bin/env bash\ntrue\n' >"$lint_py_dir/$lint_stub_rel"
  done < <(sed -n '/^scripts=(/,/^)/p' "$REPO_ROOT/lint.sh" | sed -e '1d' -e '$d' -e 's/^[[:space:]]*//')
  printf 'def valid_helper():\n    return 1\n' >"$lint_py_dir/tests/a_good.py"
  printf 'def broken_syntax(:\n    pass\n' >"$lint_py_dir/tests/z_bad.py"
  lint_path="$PATH"
  if ! command -v shellcheck >/dev/null 2>&1; then
    printf '#!/usr/bin/env bash\nexit 0\n' >"$lint_py_dir/stub_bin/shellcheck"
    chmod +x "$lint_py_dir/stub_bin/shellcheck"
    lint_path="$lint_py_dir/stub_bin:$PATH"
  fi
  set +e
  lint_py_out="$(PATH="$lint_path" bash "$lint_py_dir/lint.sh" 2>&1)"
  lint_py_rc=$?
  set -e
  lint_py_cache="$(find "$lint_py_dir" \( -name '__pycache__' -o -name '*.pyc' \) 2>/dev/null || true)"
  if [[ $lint_py_rc -ne 0 && "$lint_py_out" == *"tests/z_bad.py"* && -z "$lint_py_cache" ]]; then
    pass "lint.sh rejects synthetic Python syntax error with zero __pycache__ or *.pyc"
  else
    fail "lint.sh Python syntax-error rejection (rc=$lint_py_rc, cache=$lint_py_cache, output=$lint_py_out)"
  fi

  # A tracked bin/ launcher missing from scripts=() fails the completeness check (a git copy of the fixture).
  if ! command -v git >/dev/null 2>&1; then
    skip "lint.sh flags an unlisted tracked bin/ launcher (git unavailable)"
  else
    lint_bin_dir="$TMP_DIR/lint_bin_fixture"
    rm -rf -- "$lint_bin_dir"
    cp -a -- "$lint_py_dir" "$lint_bin_dir"
    printf '#!/bin/sh\ntrue\n' >"$lint_bin_dir/bin/lightxdm-extra"
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$lint_bin_dir" init -q
    env -u GIT_DIR -u GIT_WORK_TREE git -C "$lint_bin_dir" add -A
    set +e
    lint_bin_out="$(env -u GIT_DIR -u GIT_WORK_TREE PATH="$lint_path" bash "$lint_bin_dir/lint.sh" 2>&1)"
    lint_bin_rc=$?
    set -e
    if [[ $lint_bin_rc -eq 1 && "$lint_bin_out" == *"misses tracked shell/dotfile files: bin/lightxdm-extra"* ]]; then
      pass "lint.sh flags a tracked bin/ launcher missing from scripts=()"
    else
      fail "lint.sh unlisted bin/ launcher (rc=$lint_bin_rc, output=$lint_bin_out)"
    fi
  fi
fi

# tests/fixtures.sh unsets inherited Git repo and storage overrides so temporary git fixtures stay inside TMP_DIR
git_env_canary_dir="$TMP_DIR/git_env_canary"
rm -rf -- "$git_env_canary_dir"
mkdir -p "$git_env_canary_dir"
git_env_expect_repo=0
if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  git_env_expect_repo=1
fi
git_env_rc=0
# shellcheck disable=SC2016 # variables expand inside the child shell after sourcing fixtures.sh
git_env_out="$(
  env \
    GIT_DIR="$git_env_canary_dir/git-dir" \
    GIT_WORK_TREE="$git_env_canary_dir/work-tree" \
    GIT_INDEX_FILE="$git_env_canary_dir/index" \
    GIT_COMMON_DIR="$git_env_canary_dir/common-dir" \
    GIT_OBJECT_DIRECTORY="$git_env_canary_dir/objects" \
    GIT_NAMESPACE=canary \
    LIGHTXDM_FIXTURES="$REPO_ROOT/tests/fixtures.sh" \
    bash -c '
      set -euo pipefail
      umask 002
      source "$LIGHTXDM_FIXTURES"
      [[ "$(umask)" == 0022 ]] || { echo "fixture umask: $(umask)"; exit 1; }
      git_probe_repo=0
      if command -v git >/dev/null 2>&1; then
        mkdir -p "$TMP_DIR/git_probe"
        printf "probe\n" >"$TMP_DIR/git_probe/file"
        git -C "$TMP_DIR/git_probe" init -q
        git -C "$TMP_DIR/git_probe" add -- file
        if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
          git_probe_repo=1
        fi
      fi
      printf "%s|%s|%s|%s|%s|%s|%s|%s|%s" \
        "${GIT_DIR-unset}" \
        "${GIT_WORK_TREE-unset}" \
        "${GIT_INDEX_FILE-unset}" \
        "${GIT_COMMON_DIR-unset}" \
        "${GIT_OBJECT_DIRECTORY-unset}" \
        "${GIT_NAMESPACE-unset}" \
        "${GIT_CONFIG_NOSYSTEM-unset}" \
        "${GIT_CONFIG_GLOBAL-unset}" \
        "$git_probe_repo"
      harness_finished=1
    ' 2>&1
)" || git_env_rc=$?
if [[ $git_env_rc -eq 0 && "$git_env_out" == "unset|unset|unset|unset|unset|unset|1|/dev/null|$git_env_expect_repo" &&
  ! -e "$git_env_canary_dir/index" && ! -e "$git_env_canary_dir/objects" &&
  ! -e "$git_env_canary_dir/common-dir" && ! -e "$git_env_canary_dir/git-dir" &&
  ! -e "$git_env_canary_dir/work-tree" ]]; then
  pass "tests/fixtures.sh unsets inherited Git repository and storage overrides"
else
  fail "tests/fixtures.sh unsets inherited Git repository and storage overrides (rc=$git_env_rc out=$git_env_out)"
fi

# Run the guide's normalization command with a name containing a lowercase i.
# shellcheck disable=SC2016  # the backticks delimit the command in Markdown
normalize_cmd="$(sed -n 's/^`\([^`]*sed -nE [^`]*\) run.log | .*/\1/p' "$REPO_ROOT/docs/development.md")"
normalize_locales=(C)
! tr_locale_available || normalize_locales+=(tr_TR.UTF-8)
for normalize_locale in "${normalize_locales[@]}"; do
  if [[ "$(LC_ALL="$normalize_locale" bash -c "$normalize_cmd" <<<"PASS: /tmp/tmp.ABCi4567KW/home")" == 'PASS: <TMP>/home' ]]; then
    pass "docs/development.md normalizes temporary paths under $normalize_locale"
  else
    fail "docs/development.md temporary path normalization under $normalize_locale"
  fi
done

# tests/fixtures.sh stubs gpgconf and gpg-connect-agent: a temporary HOME still maps to the host's default
# gpg-agent socket, so the host binaries would stop or retarget the user's agent. The stub is only run once
# it is the one PATH resolves, so a broken fixture never reaches the host agent from here.
# shellcheck disable=SC2016 # variables expand inside the child shell after sourcing fixtures.sh
gpg_stub_out="$(
  env LIGHTXDM_FIXTURES="$REPO_ROOT/tests/fixtures.sh" bash -c '
    set -euo pipefail
    source "$LIGHTXDM_FIXTURES"
    for tool in gpgconf gpg-connect-agent; do
      if PATH="${PATH#"$STUB_BIN:"}" command -v "$tool" >/dev/null 2>&1 &&
        [[ "$(command -v "$tool")" != "$STUB_BIN/$tool" ]]; then
        printf "host:%s=%s\n" "$tool" "$(command -v "$tool")"
        exit 0
      fi
    done
    if [[ "$(command -v gpgconf || true)" == "$STUB_BIN/gpgconf" ]]; then
      gpgconf --kill gpg-agent
      gpg-connect-agent updatestartuptty /bye >/dev/null
      printf "log:%s\n" "$(tr "\n" ";" <"$GPG_STUB_LOG")"
    fi
    harness_finished=1
  ' 2>&1
)" || true
gpg_stub_ok=0
if ! PATH="${PATH#"$STUB_BIN:"}" command -v gpgconf >/dev/null 2>&1 || [[ "$gpg_stub_out" == "log:gpgconf --kill gpg-agent;gpg-connect-agent updatestartuptty /bye;" ]]; then
  gpg_stub_ok=1
fi
gpg_stub_detail="$gpg_stub_out"
if [[ $gpg_stub_ok -eq 1 ]]; then
  pass "tests/fixtures.sh stubs gpgconf and gpg-connect-agent so cases never reach the host gpg-agent"
else
  fail "tests/fixtures.sh stubs gpgconf and gpg-connect-agent so cases never reach the host gpg-agent ($gpg_stub_detail)"
fi

# host_gpg_agent_fingerprint (tests/run.sh's last row) tells a missing socket, the same socket and a recreated one apart.
if command -v python3 >/dev/null 2>&1; then
  gfp_sock="$TMP_DIR/gpg_fingerprint/S.gpg-agent"
  mkdir -p "${gfp_sock%/*}"
  gfp_bind() { python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$gfp_sock"; }
  gfp_absent="$(host_gpg_agent_fingerprint "$gfp_sock")"
  gfp_bind
  gfp_first="$(host_gpg_agent_fingerprint "$gfp_sock")"
  gfp_again="$(host_gpg_agent_fingerprint "$gfp_sock")"
  rm -f -- "$gfp_sock"
  gfp_bind
  gfp_new="$(host_gpg_agent_fingerprint "$gfp_sock")"
  rm -f -- "$gfp_sock"
  if [[ "$gfp_absent" == absent && "$gfp_first" != absent && "$gfp_first" == "$gfp_again" &&
    "$gfp_new" != absent && "$gfp_new" != "$gfp_first" && "$(host_gpg_agent_fingerprint "")" == absent ]]; then
    pass "host_gpg_agent_fingerprint tells a missing, an unchanged and a recreated socket apart"
  else
    fail "host_gpg_agent_fingerprint tells a missing, an unchanged and a recreated socket apart (absent=$gfp_absent first=$gfp_first again=$gfp_again new=$gfp_new)"
  fi
else
  skip "host_gpg_agent_fingerprint (python3 unavailable)"
fi

# tests/gpg-isolation-check.sh counts an agent-changing host gpgconf call made in its sandbox and lets read-only
# listings through. The probe launches a component that does not exist, so even an escaped call changes nothing.
if command -v bwrap >/dev/null 2>&1 && bwrap --dev-bind / / true >/dev/null 2>&1 &&
  PATH="${PATH#"$STUB_BIN:"}" command -v gpgconf >/dev/null 2>&1; then
  gic_host_gpgconf="$(readlink -f -- "$(command -p -v gpgconf)")"
  gic_bad_rc=0
  gic_bad_out="$(bash "$REPO_ROOT/tests/gpg-isolation-check.sh" "$gic_host_gpgconf" --launch lightxdm-isolation-selftest 2>&1)" || gic_bad_rc=$?
  gic_ok_rc=0
  gic_ok_out="$(bash "$REPO_ROOT/tests/gpg-isolation-check.sh" "$gic_host_gpgconf" --list-dirs socketdir 2>&1)" || gic_ok_rc=$?
  if [[ $gic_bad_rc -eq 1 && "$gic_bad_out" == *$'\n'"1 call(s) would have changed the host gpg-agent:"$'\n'"  gpgconf --launch lightxdm-isolation-selftest | after: "* &&
    $gic_ok_rc -eq 0 && "$gic_ok_out" == *$'\n'"No call reached the host gpgconf or gpg-connect-agent beyond read-only listings." ]]; then
    pass "tests/gpg-isolation-check.sh counts an agent-changing host gpgconf call and lets read-only listings through"
  else
    fail "tests/gpg-isolation-check.sh counts an agent-changing host gpgconf call and lets read-only listings through (bad rc=$gic_bad_rc out=$gic_bad_out; ok rc=$gic_ok_rc out=$gic_ok_out)"
  fi

  gic_no_bwrap_dir="$TMP_DIR/gic_no_bwrap"
  mkdir -p "$gic_no_bwrap_dir"
  printf '%s\n' '#!/bin/sh' 'echo "bwrap: No permissions to create new namespace" >&2' 'exit 1' >"$gic_no_bwrap_dir/bwrap"
  chmod +x "$gic_no_bwrap_dir/bwrap"
  gic_none_rc=0
  gic_none_out="$(PATH="$gic_no_bwrap_dir:$PATH" bash "$REPO_ROOT/tests/gpg-isolation-check.sh" true 2>&1)" || gic_none_rc=$?
  if [[ $gic_none_rc -eq 2 && "$gic_none_out" == *"bwrap cannot start a sandbox here" && "$gic_none_out" != *"No call reached"* ]]; then
    pass "tests/gpg-isolation-check.sh gives no verdict when bwrap cannot start a sandbox"
  else
    fail "tests/gpg-isolation-check.sh gives no verdict when bwrap cannot start a sandbox (rc=$gic_none_rc out=$gic_none_out)"
  fi

  # Without a command it judges tests/run.sh, here a stand-in: one that stops early, then one with a red row.
  gic_copy="$TMP_DIR/gic_copy"
  mkdir -p "$gic_copy/tests"
  cp -- "$REPO_ROOT/tests/gpg-isolation-check.sh" "$gic_copy/tests/"
  echo 'echo "PASS: first row"' >"$gic_copy/tests/run.sh"
  gic_early_rc=0
  gic_early_out="$(bash "$gic_copy/tests/gpg-isolation-check.sh" 2>&1)" || gic_early_rc=$?
  printf '%s\n' 'echo "FAIL: first row"' 'echo "SUMMARY: PASS=0 SKIP=0 FAIL=1"' 'exit 1' >"$gic_copy/tests/run.sh"
  gic_red_rc=0
  gic_red_out="$(bash "$gic_copy/tests/gpg-isolation-check.sh" 2>&1)" || gic_red_rc=$?
  if [[ $gic_early_rc -eq 2 && "$gic_early_out" == *"ended before its summary"*$'\n'"  PASS: first row" &&
    $gic_red_rc -eq 0 && "$gic_red_out" == *"(exit 1; SUMMARY: PASS=0 SKIP=0 FAIL=1)"$'\n'"No call reached the host"* ]]; then
    pass "tests/gpg-isolation-check.sh gives no verdict when the suite ends before its summary, and allows red rows"
  else
    fail "tests/gpg-isolation-check.sh gives no verdict when the suite ends before its summary, and allows red rows (early rc=$gic_early_rc out=$gic_early_out; red rc=$gic_red_rc out=$gic_red_out)"
  fi
else
  skip "tests/gpg-isolation-check.sh self-test (bwrap or gpgconf unavailable, or bwrap cannot start a sandbox)"
fi

# tests/qemu-arch.sh runs on its own (a hook or git rebase --exec can start it): it must drop every
# inherited GIT_* variable before its first git command, or the package-build clone writes to the caller's repo.
# shellcheck disable=SC2016 # the literal line text, not an expansion
qemu_git_unset_line="$(grep -nFx -- 'unset "${!GIT_@}"' "$REPO_ROOT/tests/qemu-arch.sh" | head -n 1 | cut -d: -f1 || true)"
qemu_first_git_line="$(grep -nE '(^|[^[:alnum:]_-])git ' "$REPO_ROOT/tests/qemu-arch.sh" | grep -vE '^[0-9]+:[[:space:]]*#' | head -n 1 | cut -d: -f1 || true)"
if [[ -n "$qemu_git_unset_line" && -n "$qemu_first_git_line" && $qemu_git_unset_line -lt $qemu_first_git_line ]]; then
  pass "tests/qemu-arch.sh drops inherited GIT_* variables before its first git command"
else
  fail "tests/qemu-arch.sh drops inherited GIT_* variables before its first git command (unset=$qemu_git_unset_line first_git=$qemu_first_git_line)"
fi

# Case 57: .xinitrc-* templates load environment.d, merge X resources/keymaps, export session vars, source xinitrc.d before gpg-agent, manage activation/polkit per DE, and exec the session command
xinit_test_dir="$TMP_DIR/xinitrc_templates"
xinit_home="$xinit_test_dir/home"
xinit_empty_home="$xinit_test_dir/empty_home"
xinit_sys_xresources="$xinit_test_dir/sys.Xresources"
xinit_sys_xmodmap="$xinit_test_dir/sys.Xmodmap"
xinit_sys_xprofile="$xinit_test_dir/sys.xprofile"
xinit_d="$xinit_test_dir/xinitrc.d"
xinit_empty_d="$xinit_test_dir/empty_xinitrc.d"
xinit_bin="$xinit_test_dir/bin"
xinit_no_xtools_bin="$xinit_test_dir/no_xtools_bin"
xinit_log="$xinit_test_dir/calls.log"
xinit_err="$xinit_test_dir/stderr.log"
xinit_pid_file="$xinit_test_dir/subshell.pid"
mkdir -p "$xinit_home" "$xinit_empty_home" "$xinit_d" "$xinit_empty_d" "$xinit_bin" "$xinit_no_xtools_bin"

: >"$xinit_sys_xresources"
: >"$xinit_sys_xmodmap"
cat >"$xinit_sys_xprofile" <<'EOF'
echo "sys-xprofile" >>"$XINITRC_LOG"
EOF
: >"$xinit_home/.Xresources"
: >"$xinit_home/.Xmodmap"
cat >"$xinit_home/.xprofile" <<'EOF'
echo "xprofile" >>"$XINITRC_LOG"
EOF
cat >"$xinit_home/.gpg-agent-kwallet" <<'EOF'
export SSH_AUTH_SOCK="/tmp/kwallet-gpg-ssh.sock"
echo "gpg-agent-kwallet" >>"$XINITRC_LOG"
EOF
cat >"$xinit_home/.gpg-agent-gnome" <<'EOF'
export SSH_AUTH_SOCK="/tmp/gnome-gpg-ssh.sock"
# The real helper acts on the desktop name, so the launcher must set it first.
echo "gpg-agent-gnome|${XDG_CURRENT_DESKTOP-<unset>}" >>"$XINITRC_LOG"
EOF

cat >"$xinit_d/40-disabled.sh" <<'EOF'
echo "sourced disabled xinitrc.d/40-disabled.sh" >&2
exit 1
EOF
chmod 644 "$xinit_d/40-disabled.sh"
cat >"$xinit_d/50-test.sh" <<'EOF'
#!/usr/bin/env bash
export SSH_AUTH_SOCK="/tmp/xinitrcd-ssh.sock"
echo "xinitrc.d" >>"$XINITRC_LOG"
EOF
chmod +x "$xinit_d/50-test.sh"

cat >"$xinit_bin/xrdb" <<'EOF'
#!/usr/bin/env bash
echo "xrdb $*" >>"$XINITRC_LOG"
EOF
cat >"$xinit_bin/xmodmap" <<'EOF'
#!/usr/bin/env bash
echo "xmodmap $*" >>"$XINITRC_LOG"
EOF
cat >"$xinit_bin/dbus-update-activation-environment" <<'EOF'
#!/usr/bin/env bash
printf 'dbus-update-activation-environment %s|DESKTOP_SESSION=%s|XDG_CURRENT_DESKTOP=%s|XDG_SESSION_TYPE=%s|SSH_AUTH_SOCK=%s\n' \
  "$*" \
  "${DESKTOP_SESSION-<unset>}" \
  "${XDG_CURRENT_DESKTOP-<unset>}" \
  "${XDG_SESSION_TYPE-<unset>}" \
  "${SSH_AUTH_SOCK-<unset>}" >>"$XINITRC_LOG"
EOF
cat >"$xinit_bin/polkit-gnome-authentication-agent-1" <<'EOF'
#!/usr/bin/env bash
echo "polkit-gnome-authentication-agent-1${*:+ $*}" >>"$XINITRC_LOG"
EOF
chmod +x "$xinit_bin/xrdb" "$xinit_bin/xmodmap" "$xinit_bin/dbus-update-activation-environment" "$xinit_bin/polkit-gnome-authentication-agent-1"

for xinit_tool in bash sleep; do
  ln -sf "$(command -v "$xinit_tool")" "$xinit_no_xtools_bin/$xinit_tool"
done
ln -sf "$xinit_bin/dbus-update-activation-environment" "$xinit_no_xtools_bin/dbus-update-activation-environment"
ln -sf "$xinit_bin/polkit-gnome-authentication-agent-1" "$xinit_no_xtools_bin/polkit-gnome-authentication-agent-1"

# A stub environment.d generator (reached through ENVIRONMENT_D_GENERATOR, so the host's never runs) prints
# shell-quoted assignments like systemd's, including session and display variables lightXDM must keep.
xinit_envd_home="$xinit_test_dir/envd_home"
xinit_envgen="$xinit_test_dir/envgen"
xinit_envgen_noexec="$xinit_test_dir/envgen_noexec"
mkdir -p "$xinit_envd_home"
cat >"$xinit_envgen" <<'EOF'
#!/usr/bin/env bash
echo "environment.d" >>"$XINITRC_LOG"
printf '%s\n' 'LIGHTXDM_ENVD_PROBE="envd two words"' 'LIGHTXDM_ENVD_ORDER=envd' \
  'DESKTOP_SESSION=wrong' 'XDG_CURRENT_DESKTOP=wrong' 'XDG_SESSION_TYPE=wrong' \
  'DISPLAY=:99' 'XAUTHORITY=/nonexistent/envd-Xauthority' 'WAYLAND_DISPLAY=wayland-envd'
EOF
cp -- "$xinit_envgen" "$xinit_envgen_noexec"
chmod +x "$xinit_envgen"
chmod -x "$xinit_envgen_noexec"
cat >"$xinit_envd_home/.xprofile" <<'EOF'
echo "xprofile:LIGHTXDM_ENVD_ORDER=${LIGHTXDM_ENVD_ORDER-<unset>}" >>"$XINITRC_LOG"
if [[ -n "${LIGHTXDM_ENVD_ORDER+set}" ]]; then
  export LIGHTXDM_ENVD_ORDER=xprofile
fi
EOF

# Run launcher $2 from the environment.d home (or home $4) with generator $1 and no other startup inputs.
run_xinit_envd() {
  : >"$xinit_log"
  : >"$xinit_err"
  : >"$xinit_pid_file"
  set +e
  (
    exec 2>"$xinit_err"
    echo "$BASHPID" >"$xinit_pid_file"
    export HOME="${4:-$xinit_envd_home}"
    export PATH="$xinit_bin:$PATH"
    export SYS_XRESOURCES="$xinit_test_dir/missing_Xresources"
    export SYS_XMODMAP="$xinit_test_dir/missing_Xmodmap"
    export SYS_XPROFILE="$xinit_test_dir/missing_xprofile"
    export XINITRC_D="$xinit_empty_d"
    export POLKIT_GNOME_AGENT="$xinit_test_dir/missing_polkit_agent"
    export ENVIRONMENT_D_GENERATOR="$1"
    export XINITRC_LOG="$xinit_log"
    export DISPLAY=:7
    export XAUTHORITY="$xinit_test_dir/startx-Xauthority"
    unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND SSH_AUTH_SOCK LIGHTXDM_ENVD_PROBE LIGHTXDM_ENVD_ORDER WAYLAND_DISPLAY
    if [[ "${3:-}" == empty ]]; then
      export DISPLAY="" XAUTHORITY="" WAYLAND_DISPLAY=""
    elif [[ "${3:-}" == unset ]]; then
      unset DISPLAY XAUTHORITY WAYLAND_DISPLAY
    fi
    exec bash "$2"
  )
  xinit_envd_status=$?
  set -e
  xinit_envd_pid="$(cat "$xinit_pid_file")"
  xinit_envd_log="$(cat "$xinit_log")"
  xinit_envd_err="$(cat "$xinit_err")"
}

xinit_specs=(
  "xfce|xfce|XFCE|<unset>|gpg-agent-gnome|0|0|startxfce4"
  "lxqt|lxqt|LXQt|<unset>|gpg-agent-gnome|0|0|startlxqt"
  "lxde|lxde|LXDE|<unset>|gpg-agent-gnome|1|0|startlxde"
  "mate|mate|MATE|<unset>|gpg-agent-gnome|0|0|mate-session"
  "cinnamon|cinnamon|X-Cinnamon|<unset>|gpg-agent-gnome|0|0|cinnamon-session"
  "i3|i3|i3|<unset>|gpg-agent-gnome|1|1|i3"
)

xinit_template_files=("$REPO_ROOT"/dotfiles/.xinitrc-*)
if [[ ${#xinit_template_files[@]} -eq ${#xinit_specs[@]} ]]; then
  pass "all .xinitrc-* templates are covered by behavior specs"
else
  fail "expected ${#xinit_specs[@]} .xinitrc-* templates, found ${#xinit_template_files[@]}"
fi
for spec in "${xinit_specs[@]}"; do
  de="${spec%%|*}"
  if bash "$REPO_ROOT/tests/render-xinitrc.sh" "$de" | diff -u -- "$REPO_ROOT/dotfiles/.xinitrc-$de" -; then
    pass "rendered .xinitrc-$de matches the shipped launcher byte for byte"
  else
    fail "rendered .xinitrc-$de differs from the shipped launcher"
  fi
done

# Generate a custom launcher without any bundled templates, then run it after removing the installer.
xinit_installer="$xinit_test_dir/installer"
mkdir "$xinit_installer"
cp -R -- "$REPO_ROOT/install.sh" "$REPO_ROOT/lib" "$xinit_installer/"
if HOME="$xinit_home" bash "$xinit_installer/install.sh" --init-template --de dwm; then
  xinit_specs+=("dwm|dwm|dwm|<unset>|gpg-agent-gnome|1|1|dwm")
else
  fail "install.sh --init-template could not generate a custom X11 launcher without bundled templates"
fi
rm -r -- "$xinit_installer"

for spec in "${xinit_specs[@]}"; do
  IFS='|' read -r _ _ _ _ _ _ _ session_cmd <<<"$spec"
  cat >"$xinit_bin/$session_cmd" <<EOF
#!/usr/bin/env bash
for ((_i = 0; _i < 200; _i++)); do
  [[ -r "/proc/\$\$/task/\$\$/children" ]] || break
  IFS= read -r _children <"/proc/\$\$/task/\$\$/children" || true
  [[ -n "\$_children" ]] || break
  sleep 0.01
done
printf 'session:%s|pid=%s|DESKTOP_SESSION=%s|XDG_CURRENT_DESKTOP=%s|XDG_SESSION_TYPE=%s|GDK_BACKEND=%s|SSH_AUTH_SOCK=%s\n' \
  "$session_cmd" \
  "\$\$" \
  "\${DESKTOP_SESSION-<unset>}" \
  "\${XDG_CURRENT_DESKTOP-<unset>}" \
  "\${XDG_SESSION_TYPE-<unset>}" \
  "\${GDK_BACKEND-<unset>}" \
  "\${SSH_AUTH_SOCK-<unset>}" >>"\$XINITRC_LOG"
if [[ -n "\${LIGHTXDM_ENVD_PROBE+set}" || -n "\${LIGHTXDM_ENVD_ORDER+set}" ]]; then
  printf 'envd-session:LIGHTXDM_ENVD_PROBE=%s|LIGHTXDM_ENVD_ORDER=%s|DISPLAY=%s|XAUTHORITY=%s|WAYLAND_DISPLAY=%s\n' \
    "\${LIGHTXDM_ENVD_PROBE-<unset>}" "\${LIGHTXDM_ENVD_ORDER-<unset>}" \
    "\${DISPLAY-<unset>}" "\${XAUTHORITY-<unset>}" "\${WAYLAND_DISPLAY-<unset>}" >>"\$XINITRC_LOG"
fi
EOF
  chmod +x "$xinit_bin/$session_cmd"
  ln -sf "$xinit_bin/$session_cmd" "$xinit_no_xtools_bin/$session_cmd"
done

for spec in "${xinit_specs[@]}"; do
  IFS='|' read -r de exp_ds exp_desktop exp_gdk exp_gpg exp_dbus exp_polkit exp_cmd <<<"$spec"
  tmpl="$(HOME="$xinit_home" xinitrc_template "$de")"
  exp_ssh="/tmp/gnome-gpg-ssh.sock"
  if [[ "$exp_gpg" == "gpg-agent-kwallet" ]]; then
    exp_ssh="/tmp/kwallet-gpg-ssh.sock"
  fi

  common_lines=(
    "xprofile"
    "xinitrc.d"
    "$exp_gpg|$exp_desktop"
  )
  if [[ "$exp_dbus" -eq 1 ]]; then
    common_lines+=(
      "dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE SSH_AUTH_SOCK|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|SSH_AUTH_SOCK=$exp_ssh"
    )
  fi
  if [[ "$exp_polkit" -eq 1 ]]; then
    common_lines+=("polkit-gnome-authentication-agent-1")
  fi

  : >"$xinit_log"
  : >"$xinit_err"
  : >"$xinit_pid_file"
  set +e
  (
    exec 2>"$xinit_err"
    echo "$BASHPID" >"$xinit_pid_file"
    export HOME="$xinit_home"
    export PATH="$xinit_bin:$PATH"
    export SYS_XRESOURCES="$xinit_sys_xresources"
    export SYS_XMODMAP="$xinit_sys_xmodmap"
    export SYS_XPROFILE="$xinit_sys_xprofile"
    export XINITRC_D="$xinit_d"
    export POLKIT_GNOME_AGENT="$xinit_bin/polkit-gnome-authentication-agent-1"
    export XINITRC_LOG="$xinit_log"
    export ENVIRONMENT_D_GENERATOR="$xinit_test_dir/missing_envgen"
    unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND SSH_AUTH_SOCK LIGHTXDM_ENVD_PROBE LIGHTXDM_ENVD_ORDER
    exec bash "$tmpl"
  )
  status=$?
  set -e

  subshell_pid="$(cat "$xinit_pid_file")"
  expected_lines=(
    "xrdb -merge $xinit_sys_xresources"
    "xrdb -merge $xinit_home/.Xresources"
    "xmodmap $xinit_sys_xmodmap"
    "xmodmap $xinit_home/.Xmodmap"
    "sys-xprofile"
    "${common_lines[@]}"
    "session:$exp_cmd|pid=$subshell_pid|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|GDK_BACKEND=$exp_gdk|SSH_AUTH_SOCK=$exp_ssh"
  )
  expected_log="$(printf '%s\n' "${expected_lines[@]}")"
  actual_log="$(cat "$xinit_log")"
  full_err="$(cat "$xinit_err")"

  : >"$xinit_log"
  : >"$xinit_err"
  : >"$xinit_pid_file"
  set +e
  (
    exec 2>"$xinit_err"
    echo "$BASHPID" >"$xinit_pid_file"
    export HOME="$xinit_home"
    export PATH="$xinit_bin:$PATH"
    export SYS_XRESOURCES="$xinit_test_dir/missing_Xresources"
    export SYS_XMODMAP="$xinit_test_dir/missing_Xmodmap"
    export SYS_XPROFILE="$xinit_test_dir/missing_xprofile"
    export XINITRC_D="$xinit_d"
    export POLKIT_GNOME_AGENT="$xinit_bin/polkit-gnome-authentication-agent-1"
    export XINITRC_LOG="$xinit_log"
    export ENVIRONMENT_D_GENERATOR="$xinit_test_dir/missing_envgen"
    unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND SSH_AUTH_SOCK LIGHTXDM_ENVD_PROBE LIGHTXDM_ENVD_ORDER
    exec bash "$tmpl"
  )
  user_only_status=$?
  set -e

  user_only_pid="$(cat "$xinit_pid_file")"
  expected_user_only_lines=(
    "xrdb -merge $xinit_home/.Xresources"
    "xmodmap $xinit_home/.Xmodmap"
    "${common_lines[@]}"
    "session:$exp_cmd|pid=$user_only_pid|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|GDK_BACKEND=$exp_gdk|SSH_AUTH_SOCK=$exp_ssh"
  )
  expected_user_only_log="$(printf '%s\n' "${expected_user_only_lines[@]}")"
  actual_user_only_log="$(cat "$xinit_log")"
  user_only_err="$(cat "$xinit_err")"

  : >"$xinit_log"
  : >"$xinit_err"
  : >"$xinit_pid_file"
  set +e
  (
    exec 2>"$xinit_err"
    echo "$BASHPID" >"$xinit_pid_file"
    export HOME="$xinit_home"
    export PATH="$xinit_no_xtools_bin"
    export SYS_XRESOURCES="$xinit_sys_xresources"
    export SYS_XMODMAP="$xinit_sys_xmodmap"
    export SYS_XPROFILE="$xinit_sys_xprofile"
    export XINITRC_D="$xinit_d"
    export POLKIT_GNOME_AGENT="$xinit_no_xtools_bin/polkit-gnome-authentication-agent-1"
    export XINITRC_LOG="$xinit_log"
    export ENVIRONMENT_D_GENERATOR="$xinit_test_dir/missing_envgen"
    unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND SSH_AUTH_SOCK LIGHTXDM_ENVD_PROBE LIGHTXDM_ENVD_ORDER
    exec "$xinit_no_xtools_bin/bash" "$tmpl"
  )
  no_xtools_status=$?
  set -e

  no_xtools_pid="$(cat "$xinit_pid_file")"
  expected_no_xtools_lines=(
    "sys-xprofile"
    "${common_lines[@]}"
    "session:$exp_cmd|pid=$no_xtools_pid|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|GDK_BACKEND=$exp_gdk|SSH_AUTH_SOCK=$exp_ssh"
  )
  expected_no_xtools_log="$(printf '%s\n' "${expected_no_xtools_lines[@]}")"
  actual_no_xtools_log="$(cat "$xinit_log")"
  no_xtools_err="$(cat "$xinit_err")"

  : >"$xinit_log"
  : >"$xinit_err"
  : >"$xinit_pid_file"
  set +e
  (
    exec 2>"$xinit_err"
    echo "$BASHPID" >"$xinit_pid_file"
    export HOME="$xinit_empty_home"
    export PATH="$xinit_bin:$PATH"
    export SYS_XRESOURCES="$xinit_test_dir/missing_Xresources"
    export SYS_XMODMAP="$xinit_test_dir/missing_Xmodmap"
    export SYS_XPROFILE="$xinit_test_dir/missing_xprofile"
    export XINITRC_D="$xinit_empty_d"
    export POLKIT_GNOME_AGENT="$xinit_test_dir/missing_polkit_agent"
    export XINITRC_LOG="$xinit_log"
    export ENVIRONMENT_D_GENERATOR="$xinit_test_dir/missing_envgen"
    unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND SSH_AUTH_SOCK LIGHTXDM_ENVD_PROBE LIGHTXDM_ENVD_ORDER
    exec bash "$tmpl"
  )
  empty_status=$?
  set -e

  empty_pid="$(cat "$xinit_pid_file")"
  expected_empty_lines=()
  if [[ "$exp_dbus" -eq 1 ]]; then
    expected_empty_lines+=(
      "dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|SSH_AUTH_SOCK=<unset>"
    )
  fi
  expected_empty_lines+=(
    "session:$exp_cmd|pid=$empty_pid|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|GDK_BACKEND=$exp_gdk|SSH_AUTH_SOCK=<unset>"
  )
  expected_empty_log="$(printf '%s\n' "${expected_empty_lines[@]}")"
  actual_empty_log="$(cat "$xinit_log")"
  empty_err="$(cat "$xinit_err")"

  # shellcheck disable=SC2016  # matching literal parameter default expressions in templates
  {
    tmpl_active="$(grep -Ev '^[[:space:]]*#' "$tmpl")"
    defaults_ok=1
    if [[ "$tmpl_active" != *'${SYS_XRESOURCES:-/etc/X11/xinit/.Xresources}'* ||
      "$tmpl_active" != *'${SYS_XMODMAP:-/etc/X11/xinit/.Xmodmap}'* ||
      "$tmpl_active" != *'${SYS_XPROFILE:-/etc/xprofile}'* ||
      "$tmpl_active" != *'${XINITRC_D:-/etc/X11/xinit/xinitrc.d}'* ]]; then
      defaults_ok=0
    fi
    if [[ "$exp_polkit" -eq 1 && "$tmpl_active" != *'${POLKIT_GNOME_AGENT:-/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1}'* ]]; then
      defaults_ok=0
    fi
  }

  if [[ $status -eq 0 && -z "$full_err" && "$actual_log" == "$expected_log" &&
    $user_only_status -eq 0 && -z "$user_only_err" && "$actual_user_only_log" == "$expected_user_only_log" &&
    $no_xtools_status -eq 0 && -z "$no_xtools_err" && "$actual_no_xtools_log" == "$expected_no_xtools_log" &&
    $empty_status -eq 0 && -z "$empty_err" && "$actual_empty_log" == "$expected_empty_log" &&
    $defaults_ok -eq 1 ]]; then
    pass ".xinitrc-$de merges X resources/keymaps, exports session env, runs xinitrc.d before $exp_gpg, and execs $exp_cmd"
  else
    fail ".xinitrc-$de (status=$status, err=$full_err, log=$actual_log, expected=$expected_log, user_only=$user_only_status:$user_only_err:$actual_user_only_log, no_xtools=$no_xtools_status:$no_xtools_err:$actual_no_xtools_log, empty_status=$empty_status, empty_err=$empty_err, empty_log=$actual_empty_log, defaults_ok=$defaults_ok)"
  fi

  # environment.d variables reach the session; startx's display/cookie, lightXDM's exports and ~/.xprofile win.
  envd_dbus_line=""
  if [[ "$exp_dbus" -eq 1 ]]; then
    envd_dbus_line="dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|SSH_AUTH_SOCK=<unset>"$'\n'
  fi
  run_xinit_envd "$xinit_envgen" "$tmpl"
  expected_envd_log="environment.d"$'\n'"xprofile:LIGHTXDM_ENVD_ORDER=envd"$'\n'"$envd_dbus_line"
  expected_envd_log+="session:$exp_cmd|pid=$xinit_envd_pid|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|GDK_BACKEND=$exp_gdk|SSH_AUTH_SOCK=<unset>"$'\n'
  expected_envd_log+="envd-session:LIGHTXDM_ENVD_PROBE=envd two words|LIGHTXDM_ENVD_ORDER=xprofile|DISPLAY=:7|XAUTHORITY=$xinit_test_dir/startx-Xauthority|WAYLAND_DISPLAY=<unset>"
  if [[ $xinit_envd_status -eq 0 && -z "$xinit_envd_err" && "$xinit_envd_log" == "$expected_envd_log" ]]; then
    pass ".xinitrc-$de loads environment.d before xprofile and keeps startx display and lightXDM's session exports"
  else
    fail ".xinitrc-$de environment.d (status=$xinit_envd_status, err=$xinit_envd_err, log=$xinit_envd_log, expected=$expected_envd_log)"
  fi

  # A missing or non-executable generator is skipped without output; the default path is systemd's generator.
  envd_skip_ok=1
  envd_skip_report=""
  for envd_gen in "$xinit_test_dir/missing_envgen" "$xinit_envgen_noexec"; do
    run_xinit_envd "$envd_gen" "$tmpl"
    expected_envd_log="xprofile:LIGHTXDM_ENVD_ORDER=<unset>"$'\n'"$envd_dbus_line"
    expected_envd_log+="session:$exp_cmd|pid=$xinit_envd_pid|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|GDK_BACKEND=$exp_gdk|SSH_AUTH_SOCK=<unset>"
    if [[ $xinit_envd_status -ne 0 || -n "$xinit_envd_err" || "$xinit_envd_log" != "$expected_envd_log" ]]; then
      envd_skip_ok=0
      envd_skip_report+=" [$envd_gen: status=$xinit_envd_status, err=$xinit_envd_err, log=$xinit_envd_log, expected=$expected_envd_log]"
    fi
  done
  # shellcheck disable=SC2016  # matching the literal parameter default expression in the template
  envd_guard='if [ -x "${ENVIRONMENT_D_GENERATOR:-/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator}" ]; then'
  if ! grep -Fqx -- "$envd_guard" "$tmpl"; then
    envd_skip_ok=0
    envd_skip_report+=" [default generator guard missing]"
  fi
  if [[ $envd_skip_ok -eq 1 ]]; then
    pass ".xinitrc-$de skips a missing or non-executable environment.d generator silently and defaults to systemd's"
  else
    fail ".xinitrc-$de environment.d skip:$envd_skip_report"
  fi
done

# Empty and unset display variables stay distinct across environment.d loading.
envd_state_ok=1
envd_state_report=""
for envd_mode in empty unset; do
  run_xinit_envd "$xinit_envgen" "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$envd_mode"
  envd_val=""
  if [[ "$envd_mode" == unset ]]; then
    envd_val="<unset>"
  fi
  expected_envd_log="environment.d"$'\n'"xprofile:LIGHTXDM_ENVD_ORDER=envd"$'\n'
  expected_envd_log+="session:startxfce4|pid=$xinit_envd_pid|DESKTOP_SESSION=xfce|XDG_CURRENT_DESKTOP=XFCE|XDG_SESSION_TYPE=x11|GDK_BACKEND=<unset>|SSH_AUTH_SOCK=<unset>"$'\n'
  expected_envd_log+="envd-session:LIGHTXDM_ENVD_PROBE=envd two words|LIGHTXDM_ENVD_ORDER=xprofile|DISPLAY=$envd_val|XAUTHORITY=$envd_val|WAYLAND_DISPLAY=$envd_val"
  if [[ $xinit_envd_status -ne 0 || -n "$xinit_envd_err" || "$xinit_envd_log" != "$expected_envd_log" ]]; then
    envd_state_ok=0
    envd_state_report+=" [$envd_mode: status=$xinit_envd_status, err=$xinit_envd_err, log=$xinit_envd_log, expected=$expected_envd_log]"
  fi
done
if [[ $envd_state_ok -eq 1 ]]; then
  pass ".xinitrc environment.d keeps empty and unset DISPLAY/XAUTHORITY/WAYLAND_DISPLAY distinct"
else
  fail ".xinitrc environment.d empty/unset state:$envd_state_report"
fi

# An IFS set in environment.d must not reach the launcher's own commands: ~/.xprofile sees the default IFS
# and ${SSH_AUTH_SOCK:+SSH_AUTH_SOCK} stays one activation argument.
xinit_ifs_home="$xinit_test_dir/envd_ifs_home"
xinit_ifs_envgen="$xinit_test_dir/envgen_ifs"
mkdir -p "$xinit_ifs_home"
cat >"$xinit_ifs_envgen" <<'EOF'
#!/bin/bash
printf '%s\n' 'IFS=_' 'SSH_AUTH_SOCK=/tmp/lightxdm-envd-ifs.sock'
EOF
chmod +x "$xinit_ifs_envgen"
cat >"$xinit_ifs_home/.xprofile" <<'EOF'
printf "xprofile-ifs:%q\n" "$IFS" >>"$XINITRC_LOG"
EOF
for spec in "${xinit_specs[@]}"; do
  IFS='|' read -r de _ _ _ _ exp_dbus _ _ <<<"$spec"
  tmpl="$(HOME="$xinit_home" xinitrc_template "$de")"
  run_xinit_envd "$xinit_ifs_envgen" "$tmpl" "" "$xinit_ifs_home"
  ifs_ok=1
  if [[ $xinit_envd_status -ne 0 || -n "$xinit_envd_err" ]] ||
    ! grep -Fxq "xprofile-ifs:\$' \\t\\n'" <<<"$xinit_envd_log"; then
    ifs_ok=0
  fi
  if [[ "$exp_dbus" -eq 1 && "$xinit_envd_log" != *"XDG_SESSION_TYPE SSH_AUTH_SOCK|"* ]]; then
    ifs_ok=0
  fi
  if [[ $ifs_ok -eq 1 ]]; then
    pass ".xinitrc-$de restores its own IFS after environment.d sets IFS"
  else
    fail ".xinitrc-$de IFS after environment.d: status=$xinit_envd_status, err=$xinit_envd_err, log=$xinit_envd_log"
  fi
done

wl_ifs_dir="$xinit_test_dir/wayland_ifs"
wl_ifs_home="$wl_ifs_dir/home"
wl_ifs_bin="$wl_ifs_dir/bin"
wl_ifs_out="$wl_ifs_dir/activation.out"
wl_ifs_err="$wl_ifs_dir/stderr.log"
mkdir -p "$wl_ifs_home" "$wl_ifs_bin"
cat >"$wl_ifs_bin/dbus-update-activation-environment" <<EOF
#!/bin/bash
printf '%s\n' "\$#:\$*" >"$wl_ifs_out"
EOF
printf '%s\n' '#!/bin/bash' 'exit 0' >"$wl_ifs_bin/mywm"
chmod +x "$wl_ifs_bin/dbus-update-activation-environment" "$wl_ifs_bin/mywm"
ln -sf "$(command -v bash)" "$wl_ifs_bin/bash"
ln -sf "$(command -v env)" "$wl_ifs_bin/env"
: >"$wl_ifs_out"
: >"$wl_ifs_err"
set +e
wl_ifs_init_out="$(HOME="$wl_ifs_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de mywm 2>&1)"
wl_ifs_init_status=$?
(
  exec 2>"$wl_ifs_err"
  exec env -i \
    HOME="$wl_ifs_home" \
    XDG_CONFIG_HOME="$wl_ifs_home/.config" \
    PATH="$wl_ifs_bin" \
    ENVIRONMENT_D_GENERATOR="$xinit_ifs_envgen" \
    "$wl_ifs_bin/bash" "$wl_ifs_home/.config/lightxdm/.wayland-session-mywm"
)
wl_ifs_status=$?
set -e
wl_ifs_activation="$(cat "$wl_ifs_out")"
wl_ifs_stderr="$(cat "$wl_ifs_err")"
if [[ $wl_ifs_init_status -eq 0 && $wl_ifs_status -eq 0 && -z "$wl_ifs_stderr" &&
  "$wl_ifs_activation" == "5:--systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE SSH_AUTH_SOCK" ]]; then
  pass "custom Wayland template restores its own IFS after environment.d sets IFS"
else
  fail "custom Wayland template IFS after environment.d: init=$wl_ifs_init_status:$wl_ifs_init_out, status=$wl_ifs_status, err=$wl_ifs_stderr, activation=$wl_ifs_activation"
fi

# Case 57b: dotfiles/.wayland-session-plasma sets Plasma Wayland env, sources ~/.gpg-agent-kwallet when present, and execs plasma-dbus-run-session-if-needed startplasma-wayland
wl_tmpl="$REPO_ROOT/dotfiles/.wayland-session-plasma"
wl_tmpl_test_dir="$TMP_DIR/wayland_template_plasma"
mkdir -p "$wl_tmpl_test_dir"
wl_tmpl_stub="$wl_tmpl_test_dir/stub-dbus-run"
cat >"$wl_tmpl_stub" <<'EOF'
#!/bin/bash
printf 'dbus-run:%s|pid=%s|DESKTOP_SESSION=%s|XDG_CURRENT_DESKTOP=%s|XDG_SESSION_TYPE=%s|SSH_AUTH_SOCK=%s\n' \
  "$*" \
  "$$" \
  "${DESKTOP_SESSION-<unset>}" \
  "${XDG_CURRENT_DESKTOP-<unset>}" \
  "${XDG_SESSION_TYPE-<unset>}" \
  "${SSH_AUTH_SOCK-<unset>}" >>"$XINITRC_LOG"
EOF
chmod +x "$wl_tmpl_stub"
# The process WL_KWIN is the running KWin. WL_STATE is what logind knows of its login: nothing when it is gone, and "silent"
# when logind does not answer.
mkdir -p "$wl_tmpl_test_dir/bin"
cat >"$wl_tmpl_test_dir/bin/systemctl" <<'EOF'
#!/bin/bash
case "$*" in
  "--user show -p MainPID --value plasma-kwin_wayland.service") echo "$WL_KWIN" ;;
  *) echo "systemctl $*" >>"$XINITRC_LOG" ;;
esac
EOF
cat >"$wl_tmpl_test_dir/bin/loginctl" <<'EOF'
#!/bin/bash
case "$WL_STATE $*" in
  silent*) exit 1 ;;
  " show-user $UID -p Sessions --value") echo "141 2" ;;
  *" show-user $UID -p Sessions --value") echo "2 14 1" ;;
  ?*" show-session 14 -p State --value") echo "$WL_STATE" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$wl_tmpl_test_dir/bin"/*
wl_tmpl_copy="$wl_tmpl_test_dir/.wayland-session-plasma"
sed "s|^exec /usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland\$|exec $wl_tmpl_stub /usr/bin/startplasma-wayland|" "$wl_tmpl" >"$wl_tmpl_copy"
chmod 755 "$wl_tmpl_copy"
# A missed swap would exec the real absolute session path, so the runs below stop before the copy.
wl_tmpl_swapped=0
if grep -Fqx "exec $wl_tmpl_stub /usr/bin/startplasma-wayland" "$wl_tmpl_copy"; then
  wl_tmpl_swapped=1
fi

: >"$xinit_log"
: >"$xinit_err"
: >"$xinit_pid_file"
set +e
(
  exec 2>"$xinit_err"
  echo "$BASHPID" >"$xinit_pid_file"
  [[ $wl_tmpl_swapped -eq 1 ]] || exit 1
  export HOME="$xinit_home"
  export XINITRC_LOG="$xinit_log" PATH="$wl_tmpl_test_dir/bin:$PATH" WL_KWIN=0
  unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE SSH_AUTH_SOCK
  exec bash "$wl_tmpl_copy"
)
wl_with_kw_status=$?
wl_with_kw_pid="$(cat "$xinit_pid_file")"
wl_with_kw_log="$(cat "$xinit_log")"
wl_with_kw_err="$(cat "$xinit_err")"

: >"$xinit_log"
: >"$xinit_err"
: >"$xinit_pid_file"
(
  exec 2>"$xinit_err"
  echo "$BASHPID" >"$xinit_pid_file"
  [[ $wl_tmpl_swapped -eq 1 ]] || exit 1
  export HOME="$xinit_empty_home"
  export XINITRC_LOG="$xinit_log" PATH="$wl_tmpl_test_dir/bin:$PATH" WL_KWIN=0
  unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE SSH_AUTH_SOCK
  exec bash "$wl_tmpl_copy"
)
wl_empty_status=$?
set -e
wl_empty_pid="$(cat "$xinit_pid_file")"
wl_empty_log="$(cat "$xinit_log")"
wl_empty_err="$(cat "$xinit_err")"
wl_last_line="$(tail -n 1 "$wl_tmpl")"

# Git records only the executable bit, so the checkout's umask decides the other permission bits.
if [[ -x "$wl_tmpl" && "$(git -C "$REPO_ROOT" ls-files -s dotfiles/.wayland-session-plasma 2>/dev/null)" != 100644* && ! -e "$REPO_ROOT/dotfiles/.xinitrc-plasma" ]] &&
  [[ "$(head -n 1 "$wl_tmpl")" == "#!/bin/bash" ]] &&
  grep -Fxq '# Wayland session for lightXDM: start KDE Plasma' "$wl_tmpl" &&
  [[ "$wl_last_line" == "exec /usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland" ]] &&
  [[ $wl_with_kw_status -eq 0 && -z "$wl_with_kw_err" ]] &&
  [[ "$wl_with_kw_log" == $'gpg-agent-kwallet\ndbus-run:/usr/bin/startplasma-wayland|pid='"$wl_with_kw_pid"'|DESKTOP_SESSION=plasma|XDG_CURRENT_DESKTOP=KDE|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=/tmp/kwallet-gpg-ssh.sock' ]] &&
  [[ $wl_empty_status -eq 0 && -z "$wl_empty_err" ]] &&
  [[ "$wl_empty_log" == "dbus-run:/usr/bin/startplasma-wayland|pid=${wl_empty_pid}|DESKTOP_SESSION=plasma|XDG_CURRENT_DESKTOP=KDE|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=<unset>" ]]; then
  pass ".wayland-session-plasma sets Wayland env, sources ~/.gpg-agent-kwallet when present, and execs startplasma-wayland via plasma-dbus-run-session-if-needed"
elif [[ $wl_tmpl_swapped -eq 0 ]]; then
  fail ".wayland-session-plasma: the test's sed did not swap the exec line; not running the copy (last=$wl_last_line)"
else
  fail ".wayland-session-plasma behavior (kw=$wl_with_kw_status:$wl_with_kw_err:$wl_with_kw_log | empty=$wl_empty_status:$wl_empty_err:$wl_empty_log | last=$wl_last_line)"
fi

# While another login of the account lasts, the programs of a Plasma login that was cut off go on without a screen, and the
# next start would wait for them. Those of a login that is still there, on another console, are left alone.
wl_cut_report=""
XDG_SESSION_ID=14 /usr/bin/sleep 300 &
wl_cut_kwin=$!
env -u XDG_SESSION_ID /usr/bin/sleep 300 &
wl_cut_other=$!
for wl_cut_row in "0:gone:" "$wl_cut_kwin:active:" "$wl_cut_kwin:online:" "$wl_cut_kwin:silent:" "$wl_cut_kwin:closing:stop" "$wl_cut_kwin:gone:stop" "$wl_cut_other:gone:"; do
  IFS=: read -r wl_cut_pid wl_cut_state wl_cut_want <<<"$wl_cut_row"
  : >"$xinit_log"
  if [[ $wl_tmpl_swapped -eq 1 ]]; then
    HOME="$xinit_empty_home" XINITRC_LOG="$xinit_log" PATH="$wl_tmpl_test_dir/bin:$PATH" WL_KWIN="$wl_cut_pid" \
      WL_STATE="${wl_cut_state#gone}" bash "$wl_tmpl_copy" >/dev/null 2>"$xinit_err" || :
  fi
  [[ "$(sed 's/|.*//' "$xinit_log")" == "${wl_cut_want:+systemctl --user stop graphical-session.target plasma-*$'\n'}dbus-run:/usr/bin/startplasma-wayland" &&
    ! -s "$xinit_err" ]] || wl_cut_report+=" [$wl_cut_row $(cat "$xinit_log" "$xinit_err")]"
done
kill "$wl_cut_kwin" "$wl_cut_other"
wait "$wl_cut_kwin" "$wl_cut_other" 2>/dev/null || :
if [[ -z "$wl_cut_report" ]]; then
  pass ".wayland-session-plasma ends what a login that was cut off left behind, and no desktop of a login that lasts"
else
  fail ".wayland-session-plasma after a cut-off login:$wl_cut_report"
fi

# Case 57c: GNOME and Budgie templates set Wayland env, source the optional keyring helper, and exec the packaged session command
wl_session_specs=(
  "gnome|gnome|GNOME|/usr/bin/gnome-session"
  "budgie|budgie-desktop|Budgie|/usr/bin/startbudgielabwc"
)
for spec in "${wl_session_specs[@]}"; do
  IFS='|' read -r wl_de wl_ds wl_desktop wl_command <<<"$spec"
  wl_tmpl="$REPO_ROOT/dotfiles/.wayland-session-$wl_de"
  wl_tmpl_test_dir="$TMP_DIR/wayland_template_$wl_de"
  mkdir -p "$wl_tmpl_test_dir"
  wl_tmpl_stub="$wl_tmpl_test_dir/stub-session"
  cat >"$wl_tmpl_stub" <<'EOF'
#!/bin/bash
printf 'session:%s|pid=%s|DESKTOP_SESSION=%s|XDG_CURRENT_DESKTOP=%s|XDG_SESSION_TYPE=%s|GDK_BACKEND=%s|SSH_AUTH_SOCK=%s\n' \
  "$*" "$$" "${DESKTOP_SESSION-<unset>}" "${XDG_CURRENT_DESKTOP-<unset>}" \
  "${XDG_SESSION_TYPE-<unset>}" "${GDK_BACKEND-<unset>}" "${SSH_AUTH_SOCK-<unset>}" >>"$XINITRC_LOG"
EOF
  chmod 755 "$wl_tmpl_stub"
  wl_tmpl_copy="$wl_tmpl_test_dir/.wayland-session-$wl_de"
  sed "s|^exec $wl_command\$|exec $wl_tmpl_stub|" "$wl_tmpl" >"$wl_tmpl_copy"
  chmod 755 "$wl_tmpl_copy"

  # Git records only the executable bit; outside a git checkout (a release tarball) ls-files prints nothing and -x decides.
  if [[ -x "$wl_tmpl" && "$(git -C "$REPO_ROOT" ls-files -s "dotfiles/.wayland-session-$wl_de" 2>/dev/null)" != 100644* &&
    ! -e "$REPO_ROOT/dotfiles/.xinitrc-$wl_de" &&
    "$(head -n 1 "$wl_tmpl")" == "#!/bin/bash" && "$(tail -n 1 "$wl_tmpl")" == "exec $wl_command" ]] &&
    grep -Fxq "# Wayland session for lightXDM: start $wl_desktop" "$wl_tmpl"; then
    pass ".wayland-session-$wl_de has the required header and exec path and is executable (not recorded 100644)"
  else
    fail ".wayland-session-$wl_de content or Git mode"
  fi
  # A missed swap would exec the real absolute session path: record a fail and run nothing.
  if ! grep -Fqx "exec $wl_tmpl_stub" "$wl_tmpl_copy"; then
    fail ".wayland-session-$wl_de: the test's sed did not swap the exec line; not running the copy"
    continue
  fi

  for wl_helper in present absent; do
    wl_test_home="$xinit_home"
    expected_wl_log="gpg-agent-gnome|$wl_desktop"$'\n'
    wl_ssh="/tmp/gnome-gpg-ssh.sock"
    if [[ "$wl_helper" == absent ]]; then
      wl_test_home="$xinit_empty_home"
      expected_wl_log=""
      wl_ssh="<unset>"
    fi
    : >"$xinit_log"
    : >"$xinit_err"
    : >"$xinit_pid_file"
    set +e
    (
      exec 2>"$xinit_err"
      echo "$BASHPID" >"$xinit_pid_file"
      export HOME="$wl_test_home" XINITRC_LOG="$xinit_log" ENVIRONMENT_D_GENERATOR="$xinit_test_dir/missing_envgen"
      unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND SSH_AUTH_SOCK
      exec bash "$wl_tmpl_copy"
    )
    wl_status=$?
    set -e
    wl_pid="$(cat "$xinit_pid_file")"
    wl_log="$(cat "$xinit_log")"
    wl_err="$(cat "$xinit_err")"
    expected_wl_log+="session:|pid=$wl_pid|DESKTOP_SESSION=$wl_ds|XDG_CURRENT_DESKTOP=$wl_desktop|XDG_SESSION_TYPE=wayland|GDK_BACKEND=<unset>|SSH_AUTH_SOCK=$wl_ssh"
    if [[ $wl_status -eq 0 && -z "$wl_err" && "$wl_log" == "$expected_wl_log" ]]; then
      pass ".wayland-session-$wl_de exports Wayland env and execs its session with keyring helper $wl_helper"
    else
      fail ".wayland-session-$wl_de behavior (helper=$wl_helper, status=$wl_status, err=$wl_err, log=$wl_log, expected=$expected_wl_log)"
    fi
  done
done

# Case 57d: startbudgielabwc reads no environment.d file, so the Budgie launcher loads the variables; the TTY's
# display variables and lightXDM's session exports win. GNOME and Plasma load them themselves.
wl_envd_ok=1
wl_envd_report=""
wl_envd_copy="$TMP_DIR/wayland_template_budgie/envd-session"
sed 's|^exec /usr/bin/startbudgielabwc$|exec startxfce4|' "$REPO_ROOT/dotfiles/.wayland-session-budgie" >"$wl_envd_copy"
if [[ "$(tail -n 1 "$wl_envd_copy")" != "exec startxfce4" ]]; then
  wl_envd_ok=0
  wl_envd_report="the test's sed did not swap the exec line; not running the copy"
else
  for wl_envd_mode in kept empty unset; do
    run_xinit_envd "$xinit_envgen" "$wl_envd_copy" "$wl_envd_mode"
    case "$wl_envd_mode" in
      kept) expected_envd_log="DISPLAY=:7|XAUTHORITY=$xinit_test_dir/startx-Xauthority|WAYLAND_DISPLAY=<unset>" ;;
      empty) expected_envd_log="DISPLAY=|XAUTHORITY=|WAYLAND_DISPLAY=" ;;
      unset) expected_envd_log="DISPLAY=<unset>|XAUTHORITY=<unset>|WAYLAND_DISPLAY=<unset>" ;;
    esac
    expected_envd_log="environment.d"$'\n'"session:startxfce4|pid=$xinit_envd_pid|DESKTOP_SESSION=budgie-desktop|XDG_CURRENT_DESKTOP=Budgie|XDG_SESSION_TYPE=wayland|GDK_BACKEND=<unset>|SSH_AUTH_SOCK=<unset>"$'\n'"envd-session:LIGHTXDM_ENVD_PROBE=envd two words|LIGHTXDM_ENVD_ORDER=envd|$expected_envd_log"
    if [[ $xinit_envd_status -ne 0 || -n "$xinit_envd_err" || "$xinit_envd_log" != "$expected_envd_log" ]]; then
      wl_envd_ok=0
      wl_envd_report+=" [$wl_envd_mode: status=$xinit_envd_status, err=$xinit_envd_err, log=$xinit_envd_log, expected=$expected_envd_log]"
    fi
  done
fi
if [[ $wl_envd_ok -eq 1 ]]; then
  pass ".wayland-session-budgie loads environment.d and keeps the TTY's display variables and lightXDM's session exports"
else
  fail ".wayland-session-budgie environment.d:$wl_envd_report"
fi

# Case 58: .bash_profile starts X only on interactive tty1 outside X without no-autostart, before .bashrc
profile_home="$TMP_DIR/bash_profile/home"
profile_bin="$TMP_DIR/bash_profile/bin"
mkdir -p "$profile_home/.local/bin" "$profile_home/.config/lightxdm" "$profile_bin"
cat >"$profile_home/.bashrc" <<'EOF'
printf 'bashrc|%s\n' "$PATH" >>"$HOME/profile.log"
EOF
cat >"$profile_bin/tty" <<'EOF'
#!/bin/bash
IFS= read -r device <"$HOME/tty"
printf '%s\n' "$device"
EOF
cat >"$profile_bin/startx" <<'EOF'
#!/bin/bash
printf 'startx|%s\n' "$PATH" >>"$HOME/profile.log"
if [[ -f $HOME/capture-stdin ]]; then
  IFS= read -r -d '' _startx_in || :
  printf '%s' "$_startx_in" >"$HOME/startx-stdin"
fi
# The return-to-shell cases end the session with a known status for the shell to report.
if [[ -f $HOME/startx-status ]]; then exit "$(<"$HOME/startx-status")"; fi
EOF
cat >"$profile_bin/systemd-cat" <<'EOF'
#!/bin/bash
printf 'systemd-cat|%s\n' "$*" >>"$HOME/profile.log"
[[ $# -ge 3 && $1 == -t && $2 == lightxdm ]] || exit 1
shift 2
exec "$@"
EOF
# The session-wrapper cases copy or link this stub into ~/.config/lightxdm/session-wrapper.
cat >"$profile_home/wrapper-stub" <<'EOF'
#!/bin/bash
printf 'wrapper|%s\n' "$*" >>"$HOME/profile.log"
exec "$@"
EOF
chmod +x "$profile_bin/tty" "$profile_bin/startx" "$profile_bin/systemd-cat" "$profile_home/wrapper-stub"
ln -s "$READY_LOGINCTL" "$profile_bin/"
profile_wrapper="$profile_home/.config/lightxdm/session-wrapper"
# The journal and Wayland cases restrict PATH to exclude host launchers. Keep the counter utilities available.
for utility in mkdir stat flock mktemp mv; do
  ln -s "$(command -p -v "$utility")" "$profile_bin/"
done

tty1_clone_note=" (type install.sh commands in the lightXDM folder)"
profile_host_cmd="bash install.sh" profile_host_note="$tty1_clone_note"
if PATH="$profile_bin:/usr/bin:/bin" command -v lightxdm-install >/dev/null 2>&1; then
  profile_host_cmd="lightxdm-install" profile_host_note=""
fi
profile_returned="Desktop session ended (status 3); this shell stays logged in on TTY1. Type exit to log out."
for profile_case in interactive journal journal-no-systemd-cat no-autostart autostart-restored non-interactive display tty2 unset-home unset-path return-to-shell return-to-shell-journal \
  wrapper wrapper-journal wrapper-return-to-shell wrapper-return-to-shell-journal wrapper-unsafe-symlink wrapper-unsafe-noexec missing-startx; do
  profile_flags=(-i)
  profile_display=''
  profile_tty=/dev/tty1
  profile_path="$profile_bin:/usr/bin:/bin"
  rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_home/.config/lightxdm/session-journal" \
    "$profile_home/.config/lightxdm/return-to-shell" "$profile_home/startx-status" "$profile_wrapper" \
    "$profile_home/.local/state/lightxdm/startx-attempts"
  case "$profile_case" in
    journal) touch "$profile_home/.config/lightxdm/session-journal" ;;
    return-to-shell | return-to-shell-journal)
      touch "$profile_home/.config/lightxdm/return-to-shell"
      printf '3\n' >"$profile_home/startx-status"
      [[ "$profile_case" == return-to-shell ]] || touch "$profile_home/.config/lightxdm/session-journal"
      ;;
    wrapper | wrapper-journal | wrapper-return-to-shell | wrapper-return-to-shell-journal)
      cp "$profile_home/wrapper-stub" "$profile_wrapper"
      chmod 755 "$profile_wrapper"
      [[ "$profile_case" != *-journal ]] || touch "$profile_home/.config/lightxdm/session-journal"
      if [[ "$profile_case" == wrapper-return-to-shell* ]]; then
        touch "$profile_home/.config/lightxdm/return-to-shell"
        printf '3\n' >"$profile_home/startx-status"
      fi
      ;;
    # Both point at an executable stub: only the symlink or the missing execute bit makes the hook ignore it.
    wrapper-unsafe-symlink) ln -s "$profile_home/wrapper-stub" "$profile_wrapper" ;;
    wrapper-unsafe-noexec)
      cp "$profile_home/wrapper-stub" "$profile_wrapper"
      chmod 644 "$profile_wrapper"
      ;;
    journal-no-systemd-cat)
      touch "$profile_home/.config/lightxdm/session-journal"
      mv "$profile_bin/systemd-cat" "$profile_bin/systemd-cat.off"
      # Exclude any host systemd-cat; tty and startx use only Bash builtins.
      profile_path="$profile_bin"
      ;;
    no-autostart) touch "$profile_home/.config/lightxdm/no-autostart" ;;
    non-interactive | unset-home) profile_flags=() ;;
    display | unset-path) profile_display=:0 ;;
    tty2) profile_tty=/dev/tty2 ;;
    missing-startx)
      mv "$profile_bin/startx" "$profile_bin/startx.off"
      # Exclude any host startx; tty uses only Bash builtins in this case.
      profile_path="$profile_bin"
      ;;
  esac
  printf '%s\n' "$profile_tty" >"$profile_home/tty"
  # shellcheck disable=SC2016  # expanded by the isolated child shell
  output="$(env -i HOME="$profile_home" PATH="$profile_bin:/usr/bin:/bin" TERM=dumb \
    DISPLAY="$profile_display" bash -u "${profile_flags[@]}" -c '
      exec 2>"$HOME/profile.err"
      PATH=$2
      # Discard the automatic interactive .bashrc read before this command.
      : >"$HOME/profile.log"
      case "$3" in
        unset-home) unset HOME ;;
        unset-path) unset PATH ;;
      esac
      source "$1"
      echo after
    ' bash "$HERMETIC_BASH_PROFILE" "$profile_path" "$profile_case" 2>/dev/null)" && status=0 || status=$?
  actual_log="$(cat "$profile_home/profile.log")"
  expected_log="bashrc|$profile_home/.local/bin:$profile_path"
  expected_output=after
  if [[ "$profile_case" == interactive || "$profile_case" == autostart-restored ||
    "$profile_case" == journal || "$profile_case" == journal-no-systemd-cat ]]; then
    expected_log="startx|$profile_home/.local/bin:$profile_path"
    expected_output=''
  elif [[ "$profile_case" == unset-home ]]; then
    expected_log=''
  elif [[ "$profile_case" == unset-path ]]; then
    expected_log="bashrc|$profile_home/.local/bin"
  elif [[ "$profile_case" == return-to-shell* ]]; then
    # The desktop runs as a child: its exit returns here, prints the status line, then loads .bashrc.
    expected_log="startx|$profile_home/.local/bin:$profile_path"$'\n'"$expected_log"
    expected_output="$profile_returned"$'\nafter'
  fi
  if [[ "$profile_case" == journal || "$profile_case" == return-to-shell-journal ]]; then
    expected_log=$'systemd-cat|-t lightxdm startx\n'"$expected_log"
  fi
  # A usable wrapper receives the launcher as its last argument; journal capture wraps the wrapper.
  profile_expected_err=""
  case "$profile_case" in
    wrapper | wrapper-journal | wrapper-unsafe-*)
      expected_log="startx|$profile_home/.local/bin:$profile_path"
      expected_output=''
      ;;
    wrapper-return-to-shell*)
      expected_log="startx|$profile_home/.local/bin:$profile_path"$'\n'"$expected_log"
      expected_output="$profile_returned"$'\nafter'
      ;;
  esac
  case "$profile_case" in
    wrapper | wrapper-journal | wrapper-return-to-shell*) expected_log="wrapper|startx"$'\n'"$expected_log" ;;
    wrapper-unsafe-*) profile_expected_err="TTY1 session wrapper ignored: $profile_wrapper must be a regular executable file you own." ;;
    no-autostart)
      profile_expected_err="TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $profile_host_cmd --doctor; restore and resume: $profile_host_cmd --recover; read the crash log: $profile_host_cmd --session-log; resume without restoring dotfiles: $profile_host_cmd --resume-autostart$profile_host_note"
      ;;
    missing-startx)
      profile_expected_err="TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run bash install.sh --doctor$tty1_clone_note"
      ;;
  esac
  if [[ "$profile_case" == wrapper-journal || "$profile_case" == wrapper-return-to-shell-journal ]]; then
    expected_log="systemd-cat|-t lightxdm $profile_wrapper startx"$'\n'"$expected_log"
  fi
  if [[ $status -eq 0 && "$actual_log" == "$expected_log" && "$(cat "$profile_home/profile.err")" == "$profile_expected_err" &&
    "$output" == "$expected_output" ]]; then
    pass ".bash_profile $profile_case preserves PATH and startup order"
  else
    fail ".bash_profile $profile_case (status=$status, log=$actual_log, expected=$expected_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
  fi
  if [[ "$profile_case" == return-to-shell* || "$profile_case" == wrapper* ]]; then
    profile_recorded=()
    if [[ -f "$profile_home/.local/state/lightxdm/startx-attempts" ]]; then
      mapfile -t profile_recorded <"$profile_home/.local/state/lightxdm/startx-attempts"
    fi
    if [[ ${#profile_recorded[@]} -eq 1 ]]; then
      pass ".bash_profile $profile_case records the launch attempt before the desktop starts"
    else
      fail ".bash_profile $profile_case attempt record (lines=${#profile_recorded[@]})"
    fi
  fi
  if [[ "$profile_case" == journal-no-systemd-cat ]]; then
    mv "$profile_bin/systemd-cat.off" "$profile_bin/systemd-cat"
  fi
done
mv "$profile_bin/startx.off" "$profile_bin/startx"
rm -f "$profile_wrapper"

run_tty1_profile() {
  local state_home="${1:-}" shell_opt="${2:-}" profile_file="${3:-$HERMETIC_BASH_PROFILE}"
  local env_args=(
    HOME="$profile_home"
    PATH="$profile_bin:/usr/bin:/bin"
    TERM=dumb
  )
  if [[ -n "$state_home" ]]; then
    env_args+=(XDG_STATE_HOME="$state_home")
  fi
  if [[ -n "${LIGHTXDM_START_LOCKED:-}" ]]; then
    env_args+=(LIGHTXDM_START_LOCKED="$LIGHTXDM_START_LOCKED")
  fi
  printf '/dev/tty1\n' >"$profile_home/tty"
  # shellcheck disable=SC2016  # expanded by the isolated child shell
  output="$(env -i "${env_args[@]}" bash -iu -c '
    exec 2>"$HOME/profile.err"
    PATH=$2
    # Discard the automatic interactive .bashrc read before this command.
    : >"$HOME/profile.log"
    [[ -z $3 ]] || set -o "$3"
    source "$1"
    printf "after|%s\n" "${!_lightxdm_*}"
  ' bash "$profile_file" "$profile_bin:/usr/bin:/bin" "$shell_opt" 2>/dev/null)" && status=0 || status=$?
  actual_log="$(cat "$profile_home/profile.log")"
}

profile_expected_bashrc="bashrc|$profile_home/.local/bin:$profile_bin:/usr/bin:/bin"
profile_expected_startx="startx|$profile_home/.local/bin:$profile_bin:/usr/bin:/bin"
profile_attempts="$profile_home/.local/state/lightxdm/startx-attempts"
profile_pause_msg="TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $profile_host_cmd --doctor; restore and resume: $profile_host_cmd --recover; read the crash log: $profile_host_cmd --session-log; resume without restoring dotfiles: $profile_host_cmd --resume-autostart$profile_host_note"

rm -rf "$profile_home/.config/lightxdm" "$profile_home/.local/state"
mkdir -p "${profile_attempts%/*}"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 25))" "$((profile_now - 10))" "$((profile_now - 1))" >"$profile_attempts"
run_tty1_profile
pause_out_lines=()
if [[ -n "$output" ]]; then
  mapfile -t pause_out_lines <<<"$output"
fi
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && ! -s "$profile_home/profile.err" ]] &&
  [[ -f "$profile_home/.config/lightxdm/no-autostart" && ! -s "$profile_attempts" ]] &&
  [[ ${#pause_out_lines[@]} -eq 2 &&
    "${pause_out_lines[0]}" == "$profile_pause_msg" &&
    "${pause_out_lines[1]}" == "after|" ]]; then
  pass ".bash_profile pauses after three recent session attempts, creates no-autostart, clears attempts, and loads .bashrc"
else
  fail ".bash_profile pause on three recent attempts (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

rm -f "$profile_home/.config/lightxdm/no-autostart"
run_tty1_profile
recorded_lines=()
if [[ -f "$profile_attempts" ]]; then
  mapfile -t recorded_lines <"$profile_attempts"
fi
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" && ! -s "$profile_home/profile.err" ]] &&
  [[ ! -e "$profile_home/.config/lightxdm/no-autostart" && ${#recorded_lines[@]} -eq 1 ]]; then
  pass ".bash_profile resumes exec startx under nounset with both display variables unset after removing no-autostart"
else
  fail ".bash_profile resume after removing no-autostart (status=$status, log=$actual_log, count=${#recorded_lines[@]}, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

# Slow crash loops (stamps at now-45/-30/-15) do not pause without crash-window, pause with crash-window 60,
# and fall back to 30s with an ignored warning when crash-window is invalid or symlinked.
profile_window_file="$profile_home/.config/lightxdm/crash-window"
profile_window_warn="TTY1 crash window ignored: $profile_window_file must be a regular file whose first line is 30 to 300 seconds; using 30s."
profile_pause_msg_60="TTY1 auto-start paused: the session was started 3 times within 60s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $profile_host_cmd --doctor; restore and resume: $profile_host_cmd --recover; read the crash log: $profile_host_cmd --session-log; resume without restoring dotfiles: $profile_host_cmd --resume-autostart$profile_host_note"
rm -rf "$profile_window_file" "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
mkdir -p "${profile_attempts%/*}" "$profile_home/.config/lightxdm"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 45))" "$((profile_now - 30))" "$((profile_now - 15))" >"$profile_attempts"
run_tty1_profile
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" && ! -s "$profile_home/profile.err" &&
  ! -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
  pass ".bash_profile without crash-window does not pause when earlier starts span 45s"
else
  fail ".bash_profile slow stamps without crash-window (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

profile_window_pause_ok=1
profile_window_pause_detail=""
for profile_window_raw in 60 060; do
  rm -rf "$profile_window_file" "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
  printf '%s\n' "$profile_window_raw" >"$profile_window_file"
  printf -v profile_now '%(%s)T' -1
  printf '%s\n' "$((profile_now - 45))" "$((profile_now - 30))" "$((profile_now - 15))" >"$profile_attempts"
  run_tty1_profile
  if [[ $status -ne 0 || "$actual_log" != "$profile_expected_bashrc" || -s "$profile_home/profile.err" ||
    ! -f "$profile_home/.config/lightxdm/no-autostart" || -s "$profile_attempts" ||
    "$output" != "$profile_pause_msg_60"$'\n'"after|" ]]; then
    profile_window_pause_ok=0
    profile_window_pause_detail+=" [raw=$profile_window_raw status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err")]"
  fi
done
if [[ $EUID -ne 0 ]]; then
  rm -rf "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
  printf '60\n' >"$profile_window_file"
  chmod 555 "$profile_home/.config/lightxdm"
  printf -v profile_now '%(%s)T' -1
  printf '%s\n' "$((profile_now - 45))" "$((profile_now - 30))" "$((profile_now - 15))" >"$profile_attempts"
  run_tty1_profile
  chmod 755 "$profile_home/.config/lightxdm"
  if [[ $status -ne 0 || "$actual_log" != "$profile_expected_bashrc" || "$output" != "after|" ||
    "$(cat "$profile_home/profile.err")" != "TTY1 auto-start paused for this login after 3 starts within 60s. Could not create $profile_home/.config/lightxdm/no-autostart." ]]; then
    profile_window_pause_ok=0
    profile_window_pause_detail+=" [ro-marker status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err")]"
  fi
fi
if [[ $profile_window_pause_ok -eq 1 ]]; then
  pass ".bash_profile pauses on stamps at now-45/-30/-15 with crash-window 60 and names the window in pause messages"
else
  fail ".bash_profile crash-window 60 pause:$profile_window_pause_detail"
fi

profile_window_bad_ok=1
profile_window_bad_detail=""
printf '60\n' >"$TMP_DIR/bash_profile/window-target"
for profile_window_case in 29 301 1000 0060 suffix space empty directory symlink dangling; do
  rm -rf "$profile_window_file" "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
  case "$profile_window_case" in
    29 | 301 | 1000 | 0060) printf '%s\n' "$profile_window_case" >"$profile_window_file" ;;
    suffix) printf '60s\n' >"$profile_window_file" ;;
    space) printf ' 60\n' >"$profile_window_file" ;;
    empty) : >"$profile_window_file" ;;
    directory) mkdir "$profile_window_file" ;;
    symlink) ln -s "$TMP_DIR/bash_profile/window-target" "$profile_window_file" ;;
    dangling) ln -s "$TMP_DIR/bash_profile/window-missing" "$profile_window_file" ;;
  esac
  printf -v profile_now '%(%s)T' -1
  printf '%s\n' "$((profile_now - 45))" "$((profile_now - 30))" "$((profile_now - 15))" >"$profile_attempts"
  run_tty1_profile
  if [[ $status -ne 0 || "$actual_log" != "$profile_expected_startx" || -n "$output" ||
    "$(cat "$profile_home/profile.err")" != "$profile_window_warn" || -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
    profile_window_bad_ok=0
    profile_window_bad_detail+=" [slow:$profile_window_case status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err")]"
  fi
  printf -v profile_now '%(%s)T' -1
  printf '%s\n' "$((profile_now - 25))" "$((profile_now - 10))" "$((profile_now - 1))" >"$profile_attempts"
  run_tty1_profile
  if [[ $status -ne 0 || "$actual_log" != "$profile_expected_bashrc" ||
    "$output" != "$profile_pause_msg"$'\n'"after|" ||
    "$(cat "$profile_home/profile.err")" != "$profile_window_warn" ||
    ! -f "$profile_home/.config/lightxdm/no-autostart" ]]; then
    profile_window_bad_ok=0
    profile_window_bad_detail+=" [fast:$profile_window_case status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err")]"
  fi
done
rm -rf "$profile_window_file" "$TMP_DIR/bash_profile/window-target" "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
if [[ $profile_window_bad_ok -eq 1 ]]; then
  pass ".bash_profile an invalid or symlinked crash-window falls back to 30s with a warning"
else
  fail ".bash_profile invalid crash-window:$profile_window_bad_detail"
fi

# A crash-window file under a symlinked ~/.config or ~/.config/lightxdm is skipped with a warning (30s fallback);
# a symlinked parent without crash-window produces no warning.
profile_window_sym_parent_warn="TTY1 crash window ignored: ~/.config or ~/.config/lightxdm is a symlink; using 30s."
profile_window_sym_dir="$TMP_DIR/bash_profile/window-symlink-parent"
rm -rf "$profile_window_sym_dir" "$profile_attempts" "$profile_home/.config/lightxdm"
mkdir -p "$profile_window_sym_dir/lightxdm"
printf '60\n' >"$profile_window_sym_dir/lightxdm/crash-window"
ln -s "$profile_window_sym_dir/lightxdm" "$profile_home/.config/lightxdm"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 45))" "$((profile_now - 30))" "$((profile_now - 15))" >"$profile_attempts"
run_tty1_profile
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" &&
  "$(cat "$profile_home/profile.err")" == "$profile_window_sym_parent_warn" &&
  ! -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
  pass ".bash_profile warns and uses 30s when crash-window sits under a symlinked ~/.config/lightxdm"
else
  fail ".bash_profile crash-window under symlinked ~/.config/lightxdm (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

rm -rf "$profile_home/.config" "$profile_attempts"
ln -s "$profile_window_sym_dir" "$profile_home/.config"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 45))" "$((profile_now - 30))" "$((profile_now - 15))" >"$profile_attempts"
run_tty1_profile
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" &&
  "$(cat "$profile_home/profile.err")" == "$profile_window_sym_parent_warn" &&
  ! -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
  pass ".bash_profile warns and uses 30s when crash-window sits under a symlinked ~/.config"
else
  fail ".bash_profile crash-window under symlinked ~/.config (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

rm -f "$profile_window_sym_dir/lightxdm/crash-window"
profile_window_sym_absent_ok=1
profile_window_sym_absent_detail=""
for profile_window_sym_case in config lightxdm; do
  rm -rf "$profile_home/.config" "$profile_attempts"
  if [[ "$profile_window_sym_case" == config ]]; then
    ln -s "$profile_window_sym_dir" "$profile_home/.config"
  else
    mkdir -p "$profile_home/.config"
    ln -s "$profile_window_sym_dir/lightxdm" "$profile_home/.config/lightxdm"
  fi
  printf -v profile_now '%(%s)T' -1
  printf '%s\n' "$((profile_now - 45))" "$((profile_now - 30))" "$((profile_now - 15))" >"$profile_attempts"
  run_tty1_profile
  if [[ $status -ne 0 || "$actual_log" != "$profile_expected_startx" || -n "$output" ||
    -s "$profile_home/profile.err" || -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
    profile_window_sym_absent_ok=0
    profile_window_sym_absent_detail+=" [$profile_window_sym_case status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err")]"
  fi
done
rm -rf "$profile_home/.config" "$profile_window_sym_dir" "$profile_attempts"
mkdir -p "$profile_home/.config/lightxdm"
if [[ $profile_window_sym_absent_ok -eq 1 ]]; then
  pass ".bash_profile stays quiet when a symlinked ~/.config or ~/.config/lightxdm has no crash-window"
else
  fail ".bash_profile symlinked parent without crash-window:$profile_window_sym_absent_detail"
fi

# While logind reports no graphics device (a driver that loads late after power-on), the block waits before it records
# the start. A driver that never comes does not stop the start, and a pause set meanwhile counts. Without an answer from
# logind there is no wait.
profile_seat_dir="$TMP_DIR/bash_profile/seat"
mkdir -p "$profile_seat_dir"
cat >"$profile_seat_dir/loginctl" <<'EOF'
#!/bin/bash
# Answer "no" as often as $HOME/seat-no says, then "yes"; a negative number is a logind that does not answer.
printf 'loginctl %s\n' "$*" >>"$HOME/seat.log"
[[ ! -s $HOME/.local/state/lightxdm/startx-attempts ]] || echo recorded >>"$HOME/seat.log"
left="$(<"$HOME/seat-no")"
((left >= 0)) || exit 1
((left > 0)) || { echo yes; exit; }
echo "$((left - 1))" >"$HOME/seat-no"
echo no
EOF
cat >"$profile_seat_dir/sleep" <<'EOF'
#!/bin/bash
printf 'sleep %s\n' "$*" >>"$HOME/seat.log"
[[ ! -e $HOME/seat-pause ]] || : >"$HOME/.config/lightxdm/no-autostart"
[[ ! -e $HOME/seat-clock ]] || /usr/bin/sleep 0.4
printf '%(%s)T\n' -1 >"$HOME/seat-end"
EOF
chmod +x "$profile_seat_dir/loginctl" "$profile_seat_dir/sleep"
ln -sf "$profile_seat_dir/loginctl" "$profile_seat_dir/sleep" "$profile_bin/"
profile_seat_detail=""
for profile_seat_case in late never silent marker; do
  rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts" "$profile_home"/seat{-pause,-clock}
  mkdir -p "${profile_attempts%/*}" "$profile_home/.config/lightxdm"
  : >"$profile_home/seat.log"
  printf '0\n' >"$profile_home/seat-end"
  printf '99\n' >"$profile_home/seat-no"
  profile_seat_calls=25 profile_seat_sleeps=25 profile_seat_log="$profile_expected_startx"
  profile_seat_err="TTY1 auto-start waits up to 5 s for a graphics device."
  case "$profile_seat_case" in
    late)
      printf '3\n' >"$profile_home/seat-no"
      : >"$profile_home/seat-clock"
      profile_seat_calls=4 profile_seat_sleeps=3
      ;;
    silent)
      printf '%s\n' -1 >"$profile_home/seat-no"
      profile_seat_calls=1 profile_seat_sleeps=0 profile_seat_err=""
      ;;
    marker)
      : >"$profile_home/seat-pause"
      profile_seat_log="$profile_expected_bashrc"
      ;;
  esac
  run_tty1_profile
  profile_seat_state="paused$([[ ! -e "$profile_attempts" ]] || echo ' and recorded')"
  if [[ ! -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
    # The recorded time is the one after the wait, so the wait uses up nothing of the crash window.
    profile_seat_state="$(<"$profile_attempts")"
    [[ ! "$profile_seat_state" =~ ^[0-9]+$ || "$profile_seat_state" -lt "$(<"$profile_home/seat-end")" ]] ||
      profile_seat_state=recorded
  fi
  if [[ $status -ne 0 || "$actual_log" != "$profile_seat_log" ||
    "$profile_seat_state" != "$([[ "$profile_seat_log" == bashrc* ]] && echo paused || echo recorded)" ||
    "$(cat "$profile_home/profile.err")" != "$profile_seat_err" ||
    "$(grep -Fxc 'loginctl show-seat seat0 -p CanGraphical --value' "$profile_home/seat.log")" -ne $profile_seat_calls ||
    "$(grep -Fxc 'sleep 0.2' "$profile_home/seat.log")" -ne $profile_seat_sleeps ]] ||
    grep -Fxq recorded "$profile_home/seat.log"; then
    profile_seat_detail+=" [$profile_seat_case status=$status log=$actual_log state=$profile_seat_state output=$output stderr=$(cat "$profile_home/profile.err") seat=$(cat "$profile_home/seat.log")]"
  fi
done
rm -f "$profile_bin/sleep" "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts" \
  "$profile_home"/seat{.log,-no,-end,-pause,-clock}
ln -sf "$READY_LOGINCTL" "$profile_bin/loginctl"
if [[ -z "$profile_seat_detail" ]]; then
  pass ".bash_profile waits up to 5 s for a graphics device before it records the start"
else
  fail ".bash_profile wait for a graphics device:$profile_seat_detail"
fi

# An autostart-delay file under a symlinked ~/.config or ~/.config/lightxdm is skipped with a warning, without
# prompting or consuming a waiting key; a symlinked parent without autostart-delay stays quiet. autostart_delay_state,
# --status, and --doctor classify both symlinked-parent states the same way.
profile_delay_sym_warn="TTY1 auto-start delay ignored: ~/.config or ~/.config/lightxdm is a symlink."
profile_delay_sym_dir="$TMP_DIR/bash_profile/delay-symlink-parent"
rm -rf "$profile_delay_sym_dir" "$profile_attempts" "$profile_home/.config" "$profile_home/capture-stdin" "$profile_home/startx-stdin"
mkdir -p "$profile_delay_sym_dir/lightxdm" "$profile_delay_sym_dir/bin"
printf '#!/bin/sh\nexit 1\n' >"$profile_delay_sym_dir/bin/systemctl"
printf '#!/bin/sh\necho "sudo $*" >>"%s"\nexit 1\n' "$profile_delay_sym_dir/sudo.log" >"$profile_delay_sym_dir/bin/sudo"
chmod +x "$profile_delay_sym_dir/bin/systemctl" "$profile_delay_sym_dir/bin/sudo"
printf '30\n' >"$profile_delay_sym_dir/lightxdm/autostart-delay"
: >"$profile_home/capture-stdin"
delay_sym_env=(env -u XDG_STATE_HOME HOME="$profile_home" USER=statususer
  PATH="$profile_delay_sym_dir/bin:$STUB_BIN:$PATH"
  LOGIN_FILE="$profile_delay_sym_dir/missing-login"
  GNOME_SESSION_TYPE_DEST="$profile_delay_sym_dir/missing-gnome.conf"
  PAM_KEYRING_STATE="$profile_delay_sym_dir/missing-pam-keyring"
  PAM_LOGIN_BASE_STATE="$profile_delay_sym_dir/missing-pam-login-base"
  DM_STATE_FILE="$profile_delay_sym_dir/missing-dm-state"
  AUTOLOGIN_DROPIN_DIR="$profile_delay_sym_dir/missing-getty.d")

for profile_delay_sym_case in lightxdm config; do
  rm -rf "$profile_home/.config" "$profile_attempts" "$profile_home/startx-stdin"
  if [[ "$profile_delay_sym_case" == lightxdm ]]; then
    mkdir -p "$profile_home/.config"
    ln -s "$profile_delay_sym_dir/lightxdm" "$profile_home/.config/lightxdm"
    profile_delay_sym_parent="$profile_home/.config/lightxdm"
    profile_delay_sym_suffix="/lightxdm"
  else
    ln -s "$profile_delay_sym_dir" "$profile_home/.config"
    profile_delay_sym_parent="$profile_home/.config"
    profile_delay_sym_suffix=""
  fi
  run_tty1_profile <<<"x"
  recorded_lines=()
  if [[ -f "$profile_attempts" ]]; then
    mapfile -t recorded_lines <"$profile_attempts"
  fi
  profile_delay_sym_stdin=""
  [[ ! -f "$profile_home/startx-stdin" ]] || profile_delay_sym_stdin="$(cat "$profile_home/startx-stdin")"
  profile_delay_sym_state_rc=0
  profile_delay_sym_state="$(HOME="$profile_home" autostart_delay_state 2>&1)" || profile_delay_sym_state_rc=$?
  profile_delay_sym_st_rc=0
  profile_delay_sym_st="$("${delay_sym_env[@]}" bash "$REPO_ROOT/install.sh" --status 2>/dev/null)" || profile_delay_sym_st_rc=$?
  profile_delay_sym_st_js_rc=0
  profile_delay_sym_st_js="$("${delay_sym_env[@]}" bash "$REPO_ROOT/install.sh" --status --json 2>/dev/null)" || profile_delay_sym_st_js_rc=$?
  profile_delay_sym_doc_rc=0
  profile_delay_sym_doc="$("${delay_sym_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || profile_delay_sym_doc_rc=$?
  profile_delay_sym_doc_js_rc=0
  profile_delay_sym_doc_js="$("${delay_sym_env[@]}" bash "$REPO_ROOT/install.sh" --doctor --json 2>"$profile_delay_sym_dir/doc.err")" || profile_delay_sym_doc_js_rc=$?
  profile_delay_sym_doc_want="$profile_home/.config/lightxdm/autostart-delay is ignored: $profile_delay_sym_parent is a symlink — make $profile_delay_sym_parent a real directory, then re-run"
  profile_delay_sym_st_want="Auto-start delay: unknown ($profile_delay_sym_parent is not a real directory; lightXDM skips symlinks there)"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" &&
    "$(cat "$profile_home/profile.err")" == "$profile_delay_sym_warn" &&
    "$profile_delay_sym_stdin" == "x" && ${#recorded_lines[@]} -eq 1 &&
    ! -e "$profile_home/.config/lightxdm/no-autostart" &&
    $profile_delay_sym_state_rc -eq 0 && "$profile_delay_sym_state" == ignored &&
    $profile_delay_sym_st_rc -eq 0 && $profile_delay_sym_st_js_rc -eq 0 &&
    "$(grep '^Auto-start delay:' <<<"$profile_delay_sym_st" || true)" == "$profile_delay_sym_st_want" &&
    $profile_delay_sym_doc_rc -eq 1 && $profile_delay_sym_doc_js_rc -eq 1 && ! -s "$profile_delay_sym_dir/doc.err" &&
    "$profile_delay_sym_doc" == *$'\n'"Auto-start delay: WARN ($profile_delay_sym_doc_want)"$'\n'* &&
    ! -s "$profile_delay_sym_dir/sudo.log" ]] &&
    ST_JSON="$profile_delay_sym_st_js" DOC_JSON="$profile_delay_sym_doc_js" WANT_DETAIL="$profile_delay_sym_doc_want" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
st = json.loads(os.environ["ST_JSON"])
assert st["tty1"]["autostart_delay_seconds"] is None, st["tty1"]
doc = json.loads(os.environ["DOC_JSON"])
rows = [c for c in doc["checks"] if c["name"] == "Auto-start delay"]
assert rows == [{"name": "Auto-start delay", "status": "warn", "detail": os.environ["WANT_DETAIL"]}], rows
PY
  then
    pass ".bash_profile, autostart_delay_state, --status and --doctor ignore autostart-delay under symlinked ~/.config$profile_delay_sym_suffix"
  else
    fail ".bash_profile autostart-delay under symlinked $profile_delay_sym_case (status=$status, log=$actual_log, output=$output, stdin=$profile_delay_sym_stdin, count=${#recorded_lines[@]}, stderr=$(cat "$profile_home/profile.err"), state=$profile_delay_sym_state($profile_delay_sym_state_rc), st_rc=$profile_delay_sym_st_rc/$profile_delay_sym_st_js_rc, doc_rc=$profile_delay_sym_doc_rc/$profile_delay_sym_doc_js_rc, doc=$profile_delay_sym_doc)"
  fi
done

rm -f "$profile_delay_sym_dir/lightxdm/autostart-delay"
profile_delay_sym_absent_ok=1
profile_delay_sym_absent_detail=""
for profile_delay_sym_case in config lightxdm; do
  rm -rf "$profile_home/.config" "$profile_attempts" "$profile_home/startx-stdin"
  if [[ "$profile_delay_sym_case" == config ]]; then
    ln -s "$profile_delay_sym_dir" "$profile_home/.config"
  else
    mkdir -p "$profile_home/.config"
    ln -s "$profile_delay_sym_dir/lightxdm" "$profile_home/.config/lightxdm"
  fi
  run_tty1_profile <<<"x"
  recorded_lines=()
  if [[ -f "$profile_attempts" ]]; then
    mapfile -t recorded_lines <"$profile_attempts"
  fi
  profile_delay_sym_stdin=""
  [[ ! -f "$profile_home/startx-stdin" ]] || profile_delay_sym_stdin="$(cat "$profile_home/startx-stdin")"
  profile_delay_sym_state_rc=0
  profile_delay_sym_state="$(HOME="$profile_home" autostart_delay_state 2>&1)" || profile_delay_sym_state_rc=$?
  profile_delay_sym_doc_rc=0
  profile_delay_sym_doc="$("${delay_sym_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || profile_delay_sym_doc_rc=$?
  profile_delay_sym_doc_js_rc=0
  profile_delay_sym_doc_js="$("${delay_sym_env[@]}" bash "$REPO_ROOT/install.sh" --doctor --json 2>"$profile_delay_sym_dir/doc.err")" || profile_delay_sym_doc_js_rc=$?
  if [[ $status -ne 0 || "$actual_log" != "$profile_expected_startx" || -n "$output" ||
    -s "$profile_home/profile.err" || "$profile_delay_sym_stdin" != "x" || ${#recorded_lines[@]} -ne 1 ||
    $profile_delay_sym_state_rc -ne 0 || "$profile_delay_sym_state" != none ||
    $profile_delay_sym_doc_rc -ne 1 || $profile_delay_sym_doc_js_rc -ne 1 || -s "$profile_delay_sym_dir/doc.err" ||
    "$profile_delay_sym_doc" == *"Auto-start delay"* ]] ||
    ! DOC_JSON="$profile_delay_sym_doc_js" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY'
import json, os
doc = json.loads(os.environ["DOC_JSON"])
assert not any(c["name"] == "Auto-start delay" for c in doc["checks"]), doc["checks"]
PY
  then
    profile_delay_sym_absent_ok=0
    profile_delay_sym_absent_detail+=" [$profile_delay_sym_case status=$status log=$actual_log output=$output stdin=$profile_delay_sym_stdin stderr=$(cat "$profile_home/profile.err") state=$profile_delay_sym_state($profile_delay_sym_state_rc) doc_rc=$profile_delay_sym_doc_rc/$profile_delay_sym_doc_js_rc]"
  fi
done
if [[ -s "$profile_delay_sym_dir/sudo.log" ]]; then
  profile_delay_sym_absent_ok=0
  profile_delay_sym_absent_detail+=" [sudo called: $(cat "$profile_delay_sym_dir/sudo.log")]"
fi
rm -rf "$profile_home/.config" "$profile_home/capture-stdin" "$profile_home/startx-stdin" "$profile_delay_sym_dir" "$profile_attempts"
mkdir -p "$profile_home/.config/lightxdm"
if [[ $profile_delay_sym_absent_ok -eq 1 ]]; then
  pass ".bash_profile, autostart_delay_state and --doctor stay quiet without consuming a waiting key when a symlinked ~/.config or ~/.config/lightxdm has no autostart-delay"
else
  fail ".bash_profile symlinked parent without autostart-delay:$profile_delay_sym_absent_detail"
fi

# LIGHTXDM_START_LOCKED=1 skips the autostart-delay keypress window in .bash_profile, zsh and fish snippets;
# without the variable, the window is shown and a keypress skips desktop launch.
sl_delay_ok=1
sl_delay_detail=""
rm -rf "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart" "$profile_home/capture-stdin" "$profile_home/startx-stdin"
mkdir -p "$profile_home/.config/lightxdm"
printf '5\n' >"$profile_home/.config/lightxdm/autostart-delay"
: >"$profile_home/capture-stdin"
run_tty1_profile <<<"x"
if [[ $status -ne 0 || "$actual_log" != "$profile_expected_bashrc" ||
  "$output" != *"Starting the desktop in 5 s; press any key for a shell."* ||
  "$(cat "$profile_home/profile.err")" != *"TTY1 auto-start skipped: key pressed."* ]]; then
  sl_delay_ok=0
  sl_delay_detail+=" [without var: status=$status log=$actual_log out=$output err=$(cat "$profile_home/profile.err")]"
fi
rm -rf "$profile_attempts" "$profile_home/startx-stdin"
LIGHTXDM_START_LOCKED=1 run_tty1_profile <<<"x"
sl_delay_stdin=""
[[ ! -f "$profile_home/startx-stdin" ]] || sl_delay_stdin="$(cat "$profile_home/startx-stdin")"
if [[ $status -ne 0 || "$actual_log" != "$profile_expected_startx" ||
  "$output" == *"Starting the desktop"* ||
  "$(cat "$profile_home/profile.err")" == *"key pressed"* ||
  "$sl_delay_stdin" != "x" ]]; then
  sl_delay_ok=0
  sl_delay_detail+=" [with LIGHTXDM_START_LOCKED=1: status=$status log=$actual_log out=$output err=$(cat "$profile_home/profile.err") stdin=$sl_delay_stdin]"
fi
for sl_shell in zsh fish; do
  sl_snip="$(bash "$REPO_ROOT/install.sh" --shell-snippet "$sl_shell")"
  if [[ "$sl_snip" != *'LIGHTXDM_START_LOCKED'* ]]; then
    sl_delay_ok=0
    sl_delay_detail+=" [$sl_shell snippet missing LIGHTXDM_START_LOCKED]"
  fi
done
rm -rf "$profile_home/.config/lightxdm/autostart-delay" "$profile_home/capture-stdin" "$profile_home/startx-stdin" "$profile_attempts"
if [[ $sl_delay_ok -eq 1 ]]; then
  pass "LIGHTXDM_START_LOCKED=1 skips the autostart-delay keypress window in .bash_profile (and zsh/fish snippets) while unset still prompts"
else
  fail "LIGHTXDM_START_LOCKED autostart-delay skip:$sl_delay_detail"
fi

# One input table drives the login guard, crash_window_state and crash_window_seconds on the same file:
# every row matches on all three readers (with none read by the guard as 30s without a warning).
window_parity_dir="$TMP_DIR/bash_profile/window-parity"
rm -rf "$window_parity_dir"
mkdir -p "$window_parity_dir" "$profile_home/.config/lightxdm" "${profile_attempts%/*}"
printf '60\n' >"$window_parity_dir/target"
window_parity_ok=1
window_parity_detail=""
window_parity_banner_re=$'^TTY1 auto-start paused: the session was started 3 times within ([0-9]+)s; [^\n]*\nafter[|]$'
# Each row: case, expected class (seconds, ignored or none).
for window_parity_row in absent:none 30:30 60:60 060:60 300:300 29:ignored 301:ignored 1000:ignored 0060:ignored \
  60s:ignored space:ignored empty:ignored directory:ignored symlink:ignored dangling:ignored; do
  window_parity_case="${window_parity_row%%:*}"
  window_parity_want="${window_parity_row#*:}"
  rm -rf "$profile_window_file" "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
  case "$window_parity_case" in
    absent) ;;
    space) printf ' 60\n' >"$profile_window_file" ;;
    empty) : >"$profile_window_file" ;;
    directory) mkdir "$profile_window_file" ;;
    symlink) ln -s "$window_parity_dir/target" "$profile_window_file" ;;
    dangling) ln -s "$window_parity_dir/missing" "$profile_window_file" ;;
    *) printf '%s\n' "$window_parity_case" >"$profile_window_file" ;;
  esac

  printf -v profile_now '%(%s)T' -1
  printf '%s\n' "$((profile_now - 25))" "$((profile_now - 10))" "$((profile_now - 1))" >"$profile_attempts"
  run_tty1_profile </dev/null
  window_parity_err="$(cat "$profile_home/profile.err")"
  window_parity_hook="unexpected"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" &&
    -f "$profile_home/.config/lightxdm/no-autostart" && ! -s "$profile_attempts" &&
    "$output" =~ $window_parity_banner_re ]]; then
    window_parity_num="${BASH_REMATCH[1]}"
    if [[ "$output" == "${profile_pause_msg/within 30s;/within ${window_parity_num}s;}"$'\n'"after|" ]]; then
      if [[ -z "$window_parity_err" ]]; then
        window_parity_hook="$window_parity_num"
      elif [[ "$window_parity_err" == "$profile_window_warn" && "$window_parity_num" == 30 ]]; then
        window_parity_hook="ignored"
      fi
    fi
  fi

  window_parity_state_rc=0
  window_parity_state="$(HOME="$profile_home" crash_window_state 2>&1)" || window_parity_state_rc=$?
  window_parity_seconds_rc=0
  window_parity_seconds="$(HOME="$profile_home" crash_window_seconds 2>&1)" || window_parity_seconds_rc=$?

  window_parity_want_seconds="$window_parity_want"
  if [[ "$window_parity_want" == none || "$window_parity_want" == ignored ]]; then
    window_parity_want_seconds=30
  fi
  window_parity_state_for_hook="$window_parity_state"
  [[ "$window_parity_state_for_hook" != none ]] || window_parity_state_for_hook=30

  if [[ $window_parity_state_rc -ne 0 || $window_parity_seconds_rc -ne 0 ||
    "$window_parity_state" != "$window_parity_want" ||
    "$window_parity_seconds" != "$window_parity_want_seconds" ||
    "$window_parity_hook" != "$window_parity_state_for_hook" ]]; then
    window_parity_ok=0
    window_parity_detail+=" [$window_parity_case want=$window_parity_want hook=$window_parity_hook"
    window_parity_detail+=" state=$window_parity_state(rc=$window_parity_state_rc)"
    window_parity_detail+=" seconds=$window_parity_seconds(rc=$window_parity_seconds_rc)"
    window_parity_detail+=" (rc=$status log=$actual_log output=$output stderr=$window_parity_err)]"
  fi
done
rm -rf "$profile_window_file" "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts" "$window_parity_dir"
if [[ $window_parity_ok -eq 1 ]]; then
  pass "crash_window_state, crash_window_seconds and the TTY1 guard classify every crash-window input the same way"
else
  fail "crash-window reader parity:$window_parity_detail"
fi

# On a crash loop, the login guard refuses to create no-autostart through a symlinked ~/.config/lightxdm or ~/.config.
profile_marker_link_dir="$TMP_DIR/bash_profile/marker-link"
profile_marker_err="TTY1 auto-start paused for this login after 3 starts within 30s. Could not create $profile_home/.config/lightxdm/no-autostart."
profile_marker_attempts_copy="$TMP_DIR/bash_profile/marker-attempts-copy"
rm -rf "$profile_marker_link_dir" "$profile_marker_attempts_copy" "$profile_attempts" "$profile_home/.config"
mkdir -p "$profile_marker_link_dir/lightxdm" "$profile_home/.config" "${profile_attempts%/*}"
ln -s "$profile_marker_link_dir/lightxdm" "$profile_home/.config/lightxdm"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 25))" "$((profile_now - 10))" "$((profile_now - 1))" >"$profile_attempts"
cp "$profile_attempts" "$profile_marker_attempts_copy"
run_tty1_profile </dev/null
profile_marker_present=no
if [[ -e "$profile_marker_link_dir/lightxdm/no-autostart" || -L "$profile_marker_link_dir/lightxdm/no-autostart" ]] ||
  compgen -G "$profile_marker_link_dir/lightxdm/.no-autostart.*" >/dev/null; then
  profile_marker_present=yes
fi
profile_attempts_same=no
if [[ -f "$profile_attempts" ]] && cmp -s "$profile_marker_attempts_copy" "$profile_attempts"; then
  profile_attempts_same=yes
fi
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$output" == "after|" &&
  "$(cat "$profile_home/profile.err")" == "$profile_marker_err" &&
  "$profile_marker_present" == no && "$profile_attempts_same" == yes ]]; then
  pass ".bash_profile refuses to create no-autostart through a symlinked ~/.config/lightxdm"
else
  fail ".bash_profile pause marker under symlinked ~/.config/lightxdm (status=$status, log=$actual_log, output=$output, marker=$profile_marker_present, attempts_same=$profile_attempts_same, stderr=$(cat "$profile_home/profile.err"))"
fi
rm -rf "$profile_home/.config/lightxdm"
mkdir -p "$profile_home/.config/lightxdm"

rm -rf "$profile_marker_link_dir" "$profile_marker_attempts_copy" "$profile_attempts" "$profile_home/.config"
mkdir -p "$profile_marker_link_dir/lightxdm" "${profile_attempts%/*}"
ln -s "$profile_marker_link_dir" "$profile_home/.config"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 25))" "$((profile_now - 10))" "$((profile_now - 1))" >"$profile_attempts"
cp "$profile_attempts" "$profile_marker_attempts_copy"
run_tty1_profile </dev/null
profile_marker_present=no
if [[ -e "$profile_marker_link_dir/lightxdm/no-autostart" || -L "$profile_marker_link_dir/lightxdm/no-autostart" ]] ||
  compgen -G "$profile_marker_link_dir/lightxdm/.no-autostart.*" >/dev/null; then
  profile_marker_present=yes
fi
profile_attempts_same=no
if [[ -f "$profile_attempts" ]] && cmp -s "$profile_marker_attempts_copy" "$profile_attempts"; then
  profile_attempts_same=yes
fi
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$output" == "after|" &&
  "$(cat "$profile_home/profile.err")" == "$profile_marker_err" &&
  "$profile_marker_present" == no && "$profile_attempts_same" == yes ]]; then
  pass ".bash_profile refuses to create no-autostart through a symlinked ~/.config"
else
  fail ".bash_profile pause marker under symlinked ~/.config (status=$status, log=$actual_log, output=$output, marker=$profile_marker_present, attempts_same=$profile_attempts_same, stderr=$(cat "$profile_home/profile.err"))"
fi
rm -rf "$profile_home/.config" "$profile_marker_link_dir" "$profile_marker_attempts_copy"
mkdir -p "$profile_home/.config/lightxdm"

# Holding the counter directory lock skips auto-start without changing the attempts file; releasing it resumes startx.
profile_lock_copy="$TMP_DIR/bash_profile/lock-attempts-copy"
profile_lock_err="TTY1 auto-start skipped: another login is recording a launch attempt."
rm -f "$profile_attempts" "$profile_lock_copy" "$profile_home/.config/lightxdm/no-autostart"
mkdir -p "${profile_attempts%/*}" "$profile_home/.config/lightxdm"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 200))" >"$profile_attempts"
cp "$profile_attempts" "$profile_lock_copy"
profile_lock_acquired=0
exec {profile_lock_fd}<"${profile_attempts%/*}"
if flock -x "$profile_lock_fd"; then
  profile_lock_acquired=1
  run_tty1_profile </dev/null
fi
exec {profile_lock_fd}<&-
profile_lock_held_ok=0
profile_lock_held_detail=""
if [[ $profile_lock_acquired -eq 1 ]]; then
  profile_lock_held_err="$(cat "$profile_home/profile.err")"
  profile_lock_same=no
  if [[ -f "$profile_attempts" ]] && cmp -s "$profile_lock_copy" "$profile_attempts"; then
    profile_lock_same=yes
  fi
  profile_lock_marker=no
  if [[ -e "$profile_home/.config/lightxdm/no-autostart" || -L "$profile_home/.config/lightxdm/no-autostart" ]]; then
    profile_lock_marker=yes
  fi
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$output" == "after|" &&
    "$profile_lock_held_err" == "$profile_lock_err" &&
    "$profile_lock_same" == yes && "$profile_lock_marker" == no ]]; then
    profile_lock_held_ok=1
  else
    profile_lock_held_detail="held(status=$status, log=$actual_log, output=$output, attempts_same=$profile_lock_same, marker=$profile_lock_marker, stderr=$profile_lock_held_err)"
  fi
else
  profile_lock_held_detail="held(flock-failed)"
fi
printf -v profile_lock_after_start '%(%s)T' -1
run_tty1_profile </dev/null
recorded_lines=()
if [[ -f "$profile_attempts" ]]; then
  mapfile -t recorded_lines <"$profile_attempts"
fi
profile_lock_ts="${recorded_lines[0]-}"
if [[ $profile_lock_held_ok -eq 1 && $status -eq 0 && "$actual_log" == "$profile_expected_startx" &&
  -z "$output" && ! -s "$profile_home/profile.err" &&
  ! -e "$profile_home/.config/lightxdm/no-autostart" && ! -L "$profile_home/.config/lightxdm/no-autostart" &&
  ${#recorded_lines[@]} -eq 1 && "$profile_lock_ts" =~ ^[0-9]{1,18}$ ]] &&
  (( 10#$profile_lock_ts >= profile_lock_after_start )); then
  pass ".bash_profile skips auto-start while another login holds the counter lock and launches after release"
else
  fail ".bash_profile counter lock contention (${profile_lock_held_detail:-held-ok}; after status=$status, log=$actual_log, output=$output, count=${#recorded_lines[@]}, ts=$profile_lock_ts, min_ts=$profile_lock_after_start, stderr=$(cat "$profile_home/profile.err"))"
fi
rm -f "$profile_lock_copy" "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"

# A session wrapper that fails at once still trips the pause: each login records its attempt before the wrapper runs.
rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
cat >"$profile_wrapper" <<'EOF'
#!/bin/bash
printf 'wrapper|%s\n' "$*" >>"$HOME/profile.log"
exit 1
EOF
chmod 755 "$profile_wrapper"
wrapper_pause_ok=1
wrapper_pause_detail=""
for wrapper_pause_run in 1 2 3; do
  run_tty1_profile
  if [[ $status -ne 1 || "$actual_log" != "wrapper|startx" || -n "$output" || -s "$profile_home/profile.err" ]]; then
    wrapper_pause_ok=0
    wrapper_pause_detail+=" [run $wrapper_pause_run status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err")]"
  fi
done
run_tty1_profile
if [[ $status -ne 0 || "$actual_log" != "$profile_expected_bashrc" || -s "$profile_home/profile.err" ||
  ! -f "$profile_home/.config/lightxdm/no-autostart" ||
  "$output" != "$profile_pause_msg"$'\n'"after|" ]]; then
  wrapper_pause_ok=0
  wrapper_pause_detail+=" [pause status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err")]"
fi
rm -f "$profile_wrapper" "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
if [[ $wrapper_pause_ok -eq 1 ]]; then
  pass ".bash_profile pauses auto-start after a failing session wrapper ran three times within 30s"
else
  fail ".bash_profile failing session wrapper pause:$wrapper_pause_detail"
fi

# After return-to-shell through a wrapper, the login shell keeps no _lightxdm_ helper variables.
cp "$profile_home/wrapper-stub" "$profile_wrapper"
chmod 755 "$profile_wrapper"
touch "$profile_home/.config/lightxdm/return-to-shell"
run_tty1_profile
rm -f "$profile_wrapper" "$profile_attempts" "$profile_home/.config/lightxdm/return-to-shell"
if [[ $status -eq 0 && "$actual_log" == "wrapper|startx"$'\n'"$profile_expected_startx"$'\n'"$profile_expected_bashrc" &&
  ! -s "$profile_home/profile.err" &&
  "$output" == "Desktop session ended (status 0); this shell stays logged in on TTY1. Type exit to log out."$'\n'"after|" ]]; then
  pass ".bash_profile unsets its session wrapper variables after return-to-shell"
else
  fail ".bash_profile session wrapper variables after return-to-shell (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

# A copy of .bash_profile reads a fixture in place of the host's kernel command line.
cmdline_fixture="$TMP_DIR/bash_profile/cmdline"
cmdline_profile="$TMP_DIR/bash_profile/bash_profile.cmdline"
cmdline_skip_msg="TTY1 auto-start skipped for this boot: lightxdm.autostart=0 is on the kernel command line."
if ! copy_without_host_cmdline "$REPO_ROOT/dotfiles/.bash_profile" "$cmdline_profile" "$cmdline_fixture"; then
  fail ".bash_profile kernel command line copy does not read only its fixture"
else
  cmdline_skip_ok=1
  cmdline_skip_detail=""
  for cmdline_text in $'lightxdm.autostart=0\n' $'BOOT_IMAGE=/vmlinuz-linux root=UUID=1 rw lightxdm.autostart=0\n' \
    $'lightxdm.autostart=0 quiet splash\n' 'rw lightxdm.autostart=0 quiet'; do
    printf '%s' "$cmdline_text" >"$cmdline_fixture"
    rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
    run_tty1_profile "" "" "$cmdline_profile"
    if [[ $status -ne 0 || "$actual_log" != "$profile_expected_bashrc" || "$output" != "after|" ||
      "$(cat "$profile_home/profile.err")" != "$cmdline_skip_msg" || -e "$profile_attempts" ||
      -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
      cmdline_skip_ok=0
      cmdline_skip_detail+=" [cmdline=${cmdline_text%$'\n'} status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err") attempts=$([[ -e "$profile_attempts" ]] && echo present || echo absent)]"
    fi
  done
  if [[ $cmdline_skip_ok -eq 1 ]]; then
    pass ".bash_profile skips auto-start for lightxdm.autostart=0, records no attempt and loads .bashrc"
  else
    fail ".bash_profile lightxdm.autostart=0 skip:$cmdline_skip_detail"
  fi

  cmdline_miss_ok=1
  cmdline_miss_detail=""
  for cmdline_text in 'rw lightxdm.autostart=01 quiet' 'rw xlightxdm.autostart=0 quiet' 'rw lightxdm.autostart=1 quiet'; do
    printf '%s\n' "$cmdline_text" >"$cmdline_fixture"
    rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
    run_tty1_profile "" "" "$cmdline_profile"
    recorded_lines=()
    if [[ -f "$profile_attempts" ]]; then
      mapfile -t recorded_lines <"$profile_attempts"
    fi
    if [[ $status -ne 0 || "$actual_log" != "$profile_expected_startx" || -n "$output" ||
      -s "$profile_home/profile.err" || ${#recorded_lines[@]} -ne 1 ]]; then
      cmdline_miss_ok=0
      cmdline_miss_detail+=" [cmdline=$cmdline_text status=$status log=$actual_log count=${#recorded_lines[@]} output=$output stderr=$(cat "$profile_home/profile.err")]"
    fi
  done
  if [[ $cmdline_miss_ok -eq 1 ]]; then
    pass ".bash_profile near-miss words (lightxdm.autostart=01, xlightxdm.autostart=0, lightxdm.autostart=1) still exec startx"
  else
    fail ".bash_profile kernel command line near-miss words:$cmdline_miss_detail"
  fi

  # lightxdm.autostart=0 is checked before the autostart-delay window, so a key waiting on stdin is never read.
  cmdline_delay_file="$profile_home/.config/lightxdm/autostart-delay"
  mkdir -p "${cmdline_delay_file%/*}"
  printf '30\n' >"$cmdline_delay_file"
  printf '%s\n' 'rw lightxdm.autostart=0 quiet' >"$cmdline_fixture"
  rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
  run_tty1_profile "" "" "$cmdline_profile" <<<"x"
  rm -f "$cmdline_delay_file"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$output" == "after|" &&
    "$(cat "$profile_home/profile.err")" == "$cmdline_skip_msg" && ! -e "$profile_attempts" &&
    ! -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
    pass ".bash_profile lightxdm.autostart=0 skips auto-start before the autostart-delay window opens"
  else
    fail ".bash_profile lightxdm.autostart=0 with autostart-delay (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"), attempts=$([[ -e "$profile_attempts" ]] && echo present || echo absent))"
  fi
fi

# An opt-in autostart-delay file offers a keypress window before any lock or attempt record.
profile_delay_file="$profile_home/.config/lightxdm/autostart-delay"
profile_delay_warning="TTY1 auto-start delay ignored: $profile_delay_file must be a regular file whose first line is 1 to 30 seconds."
mkdir -p "${profile_delay_file%/*}"
rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
printf '30\n' >"$profile_delay_file"
run_tty1_profile <<<"x"
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" &&
  "$output" == $'Starting the desktop in 30 s; press any key for a shell.\nafter|' &&
  "$(cat "$profile_home/profile.err")" == "TTY1 auto-start skipped: key pressed." &&
  ! -e "$profile_attempts" && ! -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
  pass ".bash_profile autostart-delay with a key on stdin skips the launch, records no attempt and loads .bashrc"
else
  fail ".bash_profile autostart-delay key press (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"), attempts=$([[ -e "$profile_attempts" ]] && echo present || echo absent))"
fi

# A FIFO held open for reading and writing delivers neither a byte nor EOF, so read waits for its timeout.
# The previous row left no marker, so this next login starts normally.
profile_delay_fifo="$TMP_DIR/bash_profile/delay-stdin"
rm -f "$profile_delay_fifo" "$profile_attempts"
mkfifo "$profile_delay_fifo"
exec {profile_delay_fd}<>"$profile_delay_fifo"
printf '1\n' >"$profile_delay_file"
profile_delay_start_rt="$EPOCHREALTIME"
profile_delay_start_s="${profile_delay_start_rt%%[.,]*}"
profile_delay_start="${profile_delay_start_rt/[.,]/}"
run_tty1_profile <&"$profile_delay_fd"
profile_delay_end_rt="$EPOCHREALTIME"
profile_delay_end_s="${profile_delay_end_rt%%[.,]*}"
profile_delay_elapsed=$((${profile_delay_end_rt/[.,]/} - profile_delay_start))
exec {profile_delay_fd}>&-
rm -f "$profile_delay_fifo"
recorded_lines=()
if [[ -f "$profile_attempts" ]]; then
  mapfile -t recorded_lines <"$profile_attempts"
fi
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" &&
  "$output" == "Starting the desktop in 1 s; press any key for a shell." && ! -s "$profile_home/profile.err" &&
  ${#recorded_lines[@]} -eq 1 && "${recorded_lines[0]}" =~ ^[0-9]+$ &&
  ${recorded_lines[0]} -ge $((profile_delay_start_s + 1)) && ${recorded_lines[0]} -le $profile_delay_end_s &&
  $profile_delay_elapsed -ge 1000000 ]]; then
  pass ".bash_profile autostart-delay 1 with no input execs startx and timestamps the launch after the timeout"
else
  fail ".bash_profile autostart-delay timeout (status=$status, log=$actual_log, output=$output, elapsed_us=$profile_delay_elapsed, start_s=$profile_delay_start_s, end_s=$profile_delay_end_s, recorded=${recorded_lines[*]:-}, stderr=$(cat "$profile_home/profile.err"))"
fi

# On a real terminal Ctrl-C, Ctrl-Z, Ctrl-\, Ctrl-S, Ctrl-Q and an arrow key are key presses too: they open the shell with
# its rc file loaded, nothing left on the command line and the terminal's own keys working again.
for delay_keys_shell in bash zsh fish; do
  delay_keys_name="$delay_keys_shell TTY1 hook takes Ctrl-C, Ctrl-Z, Ctrl-\\, Ctrl-S, Ctrl-Q and Up as the autostart-delay key on a terminal"
  if ! command -v python3 >/dev/null 2>&1 || ! command -v "$delay_keys_shell" >/dev/null 2>&1; then
    skip "$delay_keys_name (python3 or $delay_keys_shell missing)"
    continue
  fi
  delay_keys_home="$TMP_DIR/delay_keys/$delay_keys_shell"
  # The empty folders keep a first fish start from generating completions in the background.
  mkdir -p "$delay_keys_home/bin" "$delay_keys_home/.config/lightxdm" "$delay_keys_home/.config/fish" \
    "$delay_keys_home/.cache/fish/generated_completions" "$delay_keys_home/.local/share/fish/generated_completions"
  printf '#!/bin/sh\necho /dev/tty1\n' >"$delay_keys_home/bin/tty"
  # shellcheck disable=SC2016  # expanded by the stand-in
  printf '#!/bin/sh\necho "desktop-started $(stty -a | grep -o "intr = [^;]*")"\n' >"$delay_keys_home/bin/startx"
  chmod +x "$delay_keys_home/bin/tty" "$delay_keys_home/bin/startx"
  ln -s "$READY_LOGINCTL" "$delay_keys_home/bin/"
  delay_keys_ok=1
  case "$delay_keys_shell" in
    bash)
      cp "$HERMETIC_BASH_PROFILE" "$delay_keys_home/.bash_profile"
      printf "PS1='rc-prompt> '\n" >"$delay_keys_home/.bashrc"
      delay_keys_argv=(bash --noprofile --rcfile "$delay_keys_home/.bash_profile" -i)
      ;;
    zsh)
      bash "$REPO_ROOT/install.sh" --shell-snippet zsh >"$delay_keys_home/snippet" &&
        copy_without_host_cmdline "$delay_keys_home/snippet" "$delay_keys_home/.zprofile" || delay_keys_ok=0
      printf "PROMPT='rc-prompt> '\n" >"$delay_keys_home/.zshrc"
      delay_keys_argv=(zsh -d -l -i)
      ;;
    fish)
      bash "$REPO_ROOT/install.sh" --shell-snippet fish >"$delay_keys_home/snippet" &&
        copy_without_host_cmdline "$delay_keys_home/snippet" "$delay_keys_home/.config/fish/config.fish" || delay_keys_ok=0
      printf "\nfunction fish_prompt; echo -n 'rc-prompt> '; end\n" >>"$delay_keys_home/.config/fish/config.fish"
      delay_keys_argv=(fish -l -i)
      ;;
  esac
  if [[ $delay_keys_ok -eq 1 ]] && delay_keys_out="$(
    PYTHONDONTWRITEBYTECODE=1 timeout -k 5 90 python3 -B - "$delay_keys_home" "${delay_keys_argv[@]}" <<'PY' 2>&1
import os
import pty
import select
import signal
import sys
import time

home, *argv = sys.argv[1:]
env = {"HOME": home, "PATH": home + "/bin:/usr/bin:/bin", "TERM": "linux", "LC_ALL": "C.UTF-8"}
attempts = home + "/.local/state/lightxdm/startx-attempts"


def login(key, delay):
    with open(home + "/.config/lightxdm/autostart-delay", "w") as f:
        f.write(f"{delay}\n")
    pid, fd = pty.fork()
    if pid == 0:
        os.chdir(home)
        os.execvpe(argv[0], argv, env)
    out = b""
    deadline = time.monotonic() + 30

    def expect(text):
        nonlocal out
        while text not in out:
            data = b""
            if select.select([fd], [], [], max(0, deadline - time.monotonic()))[0]:
                try:
                    data = os.read(fd, 65536)
                except OSError:
                    pass
            if not data or (key and b"desktop-started" in out + data):
                sys.exit(f"key {key!r}: no {text!r} in {out + data!r}")
            out += data
            if b"\x1b[c" in data or b"\x1b[0c" in data:  # fish asks what the terminal is and waits for the answer
                os.write(fd, b"\x1b[?6c")

    try:
        expect(b"press any key for a shell.")
        if key:
            os.write(fd, key)
            expect(b"TTY1 auto-start skipped: key pressed.")
            expect(b"rc-prompt> ")
            os.write(fd, b"stty -a | grep -o 'intr = [^;]*'; printf 'ran-%s\\n' ok\r")
            expect(b"ran-ok")
            expect(b"intr = ^C")
        else:
            expect(b"desktop-started intr = ^C")
        if os.path.exists(attempts) == bool(key):
            sys.exit(f"key {key!r}: wrong launch record")
    finally:
        os.kill(pid, signal.SIGKILL)
        os.close(fd)
        os.waitpid(pid, 0)


for key in b"\x03", b"\x1a", b"\x1c", b"\x13", b"\x11", b"\x1b[A":
    login(key, 10)
login(b"", 1)
PY
  )"; then
    pass "$delay_keys_name"
  else
    fail "$delay_keys_name (${delay_keys_out:-snippet copy failed})"
  fi
done
rm -rf "$TMP_DIR/delay_keys"

# Controlled-clock regression: sampling now after the delay wait means the escape window consumes no launch
# history. A test-only copy of .bash_profile reads a controlled clock and advances it by the configured delay
# when the wait times out, leaving the production clock implementation unchanged.
delay_clock_profile="$TMP_DIR/bash_profile/bash_profile.delay_clock"
delay_clock_file="$TMP_DIR/bash_profile/delay-clock"
delay_clock_cmdline="$TMP_DIR/bash_profile/delay-clock-cmdline"
delay_clock_fifo="$TMP_DIR/bash_profile/delay-clock-stdin"
printf -v delay_clock_q '%q' "$delay_clock_file"
: >"$delay_clock_cmdline"
# shellcheck disable=SC2016  # literal bash statements matched and emitted into the test-only profile copy
if ! copy_without_host_cmdline "$REPO_ROOT/dotfiles/.bash_profile" "$delay_clock_profile.base" "$delay_clock_cmdline" ||
  ! awk -v clock="$delay_clock_q" '
    {
      trimmed = $0
      sub(/^[ \t]+/, "", trimmed)
      if (trimmed == "printf -v now \"%(%s)T\" -1") {
        printf "    { IFS= read -r now <%s; } 2>/dev/null || now=0\n", clock
        now_hits++
        next
      }
      if (trimmed == "if read -rsn1 -t \"$((10#$delay))\"; then") {
        printf "                if { read -rsn1 -t 0.05 || { local _test_now=0; { IFS= read -r _test_now <%s; } 2>/dev/null || :; printf \"%%d\\n\" \"$((_test_now + 10#$delay))\" >%s; false; }; }; then\n", clock, clock
        wait_hits++
        next
      }
      print
    }
    END { exit (now_hits == 1 && wait_hits == 1 ? 0 : 1) }
  ' "$delay_clock_profile.base" >"$delay_clock_profile"; then
  fail ".bash_profile controlled-clock copy setup failed"
else
  rm -f "$delay_clock_fifo"
  mkfifo "$delay_clock_fifo"
  exec {delay_clock_fd}<>"$delay_clock_fifo"
  printf '10\n' >"$profile_delay_file"

  # Attempts at 75, 80, 95 with login at 100 waiting 10s: at 110, 75 has aged out (35s > 30s), so startx runs
  # and records 80, 95, 110.
  rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
  printf '100\n' >"$delay_clock_file"
  printf '%s\n' 75 80 95 >"$profile_attempts"
  run_tty1_profile "" "" "$delay_clock_profile" <&"$delay_clock_fd"
  delay_clock_recorded=""
  [[ ! -f "$profile_attempts" ]] || delay_clock_recorded="$(cat "$profile_attempts")"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" &&
    "$output" == "Starting the desktop in 10 s; press any key for a shell." &&
    ! -s "$profile_home/profile.err" && ! -e "$profile_home/.config/lightxdm/no-autostart" &&
    "$(cat "$delay_clock_file")" == "110" && "$delay_clock_recorded" == $'80\n95\n110' ]]; then
    pass ".bash_profile timestamps the launch after the autostart-delay wait (75,80,95 at t=100+10s starts and records 80,95,110)"
  else
    fail ".bash_profile controlled-clock post-wait launch (status=$status, log=$actual_log, output=$output, clock=$(cat "$delay_clock_file"), recorded=[$delay_clock_recorded], marker=$([[ -e "$profile_home/.config/lightxdm/no-autostart" ]] && echo present || echo absent), stderr=$(cat "$profile_home/profile.err"))"
  fi

  # A computer that never gets a graphics device waits 5 s at each login. With 8 s for the user name and the password it
  # still pauses at the fourth login, as without that wait. A device that comes just before the wait ends leaves the
  # crash window as it is: a start 31 s ago does not count.
  ln -sf "$profile_seat_dir/loginctl" "$profile_seat_dir/sleep" "$profile_bin/"
  rm -f "$profile_attempts" "$profile_delay_file" "$profile_home/.config/lightxdm/no-autostart"
  : >"$profile_home/seat.log"
  delay_clock_logins=""
  for delay_clock_now in 100 113 126 139 late; do
    printf '%s\n' "${delay_clock_now/late/100}" >"$delay_clock_file"
    printf '99\n' >"$profile_home/seat-no"
    if [[ "$delay_clock_now" == late ]]; then
      rm -f "$profile_home/.config/lightxdm/no-autostart"
      printf '%s\n' 69 80 90 >"$profile_attempts"
      printf '24\n' >"$profile_home/seat-no"
    fi
    run_tty1_profile "" "" "$delay_clock_profile"
    if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" ]]; then
      delay_clock_logins+="desktop "
    elif [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$output" == *" within 55s;"* &&
      -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
      delay_clock_logins+="paused "
    else
      delay_clock_logins+="[$delay_clock_now status=$status log=$actual_log output=$output stderr=$(cat "$profile_home/profile.err")] "
    fi
  done
  rm -f "$profile_bin/sleep" "$profile_home"/seat{.log,-no,-end}
  ln -sf "$READY_LOGINCTL" "$profile_bin/loginctl"
  printf '10\n' >"$profile_delay_file"
  if [[ "$delay_clock_logins" == "desktop desktop desktop paused desktop " ]]; then
    pass ".bash_profile still pauses after three starts without a graphics device, and a late one leaves the crash window alone"
  else
    fail ".bash_profile pause without a graphics device: $delay_clock_logins"
  fi

  # Three attempts still inside the 30s window at 110 (80, 95, 100) still pause auto-start.
  rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
  printf '100\n' >"$delay_clock_file"
  printf '%s\n' 80 95 100 >"$profile_attempts"
  run_tty1_profile "" "" "$delay_clock_profile" <&"$delay_clock_fd"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" &&
    "$output" == $'Starting the desktop in 10 s; press any key for a shell.\n'"$profile_pause_msg"$'\nafter|' &&
    ! -s "$profile_home/profile.err" && -f "$profile_home/.config/lightxdm/no-autostart" &&
    ! -s "$profile_attempts" && "$(cat "$delay_clock_file")" == "110" ]]; then
    pass ".bash_profile still pauses after the autostart-delay wait when three attempts remain within the window (80,95,100 at t=110)"
  else
    fail ".bash_profile controlled-clock post-wait pause (status=$status, log=$actual_log, output=$output, clock=$(cat "$delay_clock_file"), stderr=$(cat "$profile_home/profile.err"))"
  fi

  # A key press during the delay records nothing and leaves the controlled clock untouched.
  rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
  printf '100\n' >"$delay_clock_file"
  run_tty1_profile "" "" "$delay_clock_profile" <<<"x"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" &&
    "$output" == $'Starting the desktop in 10 s; press any key for a shell.\nafter|' &&
    "$(cat "$profile_home/profile.err")" == "TTY1 auto-start skipped: key pressed." &&
    ! -e "$profile_attempts" && ! -e "$profile_home/.config/lightxdm/no-autostart" &&
    "$(cat "$delay_clock_file")" == "100" ]]; then
    pass ".bash_profile controlled-clock key press during autostart-delay records nothing"
  else
    fail ".bash_profile controlled-clock key press (status=$status, log=$actual_log, output=$output, clock=$(cat "$delay_clock_file"), attempts=$([[ -e "$profile_attempts" ]] && echo present || echo absent), stderr=$(cat "$profile_home/profile.err"))"
  fi

  # The kernel command-line skip still skips before the delay and records nothing.
  rm -f "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
  printf '100\n' >"$delay_clock_file"
  printf 'rw lightxdm.autostart=0 quiet\n' >"$delay_clock_cmdline"
  run_tty1_profile "" "" "$delay_clock_profile" <<<"x"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$output" == "after|" &&
    "$(cat "$profile_home/profile.err")" == "$cmdline_skip_msg" &&
    ! -e "$profile_attempts" && ! -e "$profile_home/.config/lightxdm/no-autostart" &&
    "$(cat "$delay_clock_file")" == "100" ]]; then
    pass ".bash_profile controlled-clock lightxdm.autostart=0 skips before the delay and records nothing"
  else
    fail ".bash_profile controlled-clock kernel skip (status=$status, log=$actual_log, output=$output, clock=$(cat "$delay_clock_file"), attempts=$([[ -e "$profile_attempts" ]] && echo present || echo absent), stderr=$(cat "$profile_home/profile.err"))"
  fi

  exec {delay_clock_fd}>&-
  rm -f "$delay_clock_fifo" "$delay_clock_file" "$delay_clock_cmdline" "$delay_clock_profile" "$delay_clock_profile.base" \
    "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart" "$profile_delay_file"
fi

profile_delay_ok=1
profile_delay_detail=""
printf '1\n' >"$TMP_DIR/bash_profile/delay-target"
for profile_delay_case in zero 31 100 suffix space empty directory symlink dangling; do
  rm -rf "$profile_delay_file" "$profile_attempts"
  case "$profile_delay_case" in
    zero) printf '0\n' >"$profile_delay_file" ;;
    31) printf '31\n' >"$profile_delay_file" ;;
    100) printf '100\n' >"$profile_delay_file" ;;
    suffix) printf '5s\n' >"$profile_delay_file" ;;
    space) printf ' 5\n' >"$profile_delay_file" ;;
    empty) : >"$profile_delay_file" ;;
    directory) mkdir "$profile_delay_file" ;;
    symlink) ln -s "$TMP_DIR/bash_profile/delay-target" "$profile_delay_file" ;;
    dangling) ln -s "$TMP_DIR/bash_profile/delay-missing" "$profile_delay_file" ;;
  esac
  # A key waits on stdin, so a wrongly accepted file shows its prompt and skips the launch.
  run_tty1_profile <<<"x"
  recorded_lines=()
  if [[ -f "$profile_attempts" ]]; then
    mapfile -t recorded_lines <"$profile_attempts"
  fi
  if [[ $status -ne 0 || "$actual_log" != "$profile_expected_startx" || -n "$output" ||
    "$(cat "$profile_home/profile.err")" != "$profile_delay_warning" || ${#recorded_lines[@]} -ne 1 ]]; then
    profile_delay_ok=0
    profile_delay_detail+=" [$profile_delay_case status=$status log=$actual_log output=$output count=${#recorded_lines[@]} stderr=$(cat "$profile_home/profile.err")]"
  fi
done
rm -rf "$profile_delay_file" "$TMP_DIR/bash_profile/delay-target"
if [[ $profile_delay_ok -eq 1 ]]; then
  pass ".bash_profile an invalid or symlinked autostart-delay is ignored with a warning and the launch is immediate"
else
  fail ".bash_profile invalid autostart-delay:$profile_delay_detail"
fi

# --status reports the delay the login guard would use, and ignores a file it would ignore.
status_delay_dir="$TMP_DIR/status_autostart_delay"
status_delay_home="$status_delay_dir/home"
rm -rf "$status_delay_dir"
mkdir -p "$status_delay_home/.config/lightxdm" "$status_delay_dir/bin"
printf '#!/bin/sh\nexit 1\n' >"$status_delay_dir/bin/systemctl"
cat >"$status_delay_dir/bin/sudo" <<'EOF'
#!/bin/sh
echo "sudo $*" >>"$STATUS_DELAY_SUDO_LOG"
exit 1
EOF
chmod +x "$status_delay_dir/bin/systemctl" "$status_delay_dir/bin/sudo"
status_delay_file="$status_delay_home/.config/lightxdm/autostart-delay"
status_delay_ok=1
status_delay_detail=""
for status_delay_case in absent valid invalid symlink; do
  rm -f "$status_delay_file"
  case "$status_delay_case" in
    valid) printf '07\n' >"$status_delay_file" ;;
    invalid) printf '31\n' >"$status_delay_file" ;;
    symlink) printf '5\n' >"$status_delay_dir/target" && ln -s "$status_delay_dir/target" "$status_delay_file" ;;
  esac
  for status_delay_mode in text json; do
    status_delay_args=(--status)
    [[ $status_delay_mode == text ]] || status_delay_args+=(--json)
    status_delay_rc=0
    status_delay_out="$(env -u XDG_STATE_HOME HOME="$status_delay_home" USER=statususer \
      STATUS_DELAY_SUDO_LOG="$status_delay_dir/sudo.log" PATH="$status_delay_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$status_delay_dir/missing-login" \
      GNOME_SESSION_TYPE_DEST="$status_delay_dir/missing-gnome.conf" \
      PAM_KEYRING_STATE="$status_delay_dir/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_delay_dir/missing-pam-login-base" \
      DM_STATE_FILE="$status_delay_dir/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$status_delay_dir/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" "${status_delay_args[@]}" 2>/dev/null)" || status_delay_rc=$?
    status_delay_line="$(grep '^Auto-start delay:' <<<"$status_delay_out" || true)"
    case "$status_delay_mode:$status_delay_case" in
      text:absent) status_delay_want="" ;;
      text:valid) status_delay_want="Auto-start delay: 7 s ($status_delay_file)" ;;
      text:*) status_delay_want="Auto-start delay: ignored ($status_delay_file is not a regular file whose first line is 1 to 30 seconds)" ;;
      json:valid) status_delay_want=7 ;;
      json:*) status_delay_want=None ;;
    esac
    if [[ $status_delay_mode == json ]]; then
      status_delay_line="$(python3 -c 'import json, sys; print(json.load(sys.stdin)["tty1"]["autostart_delay_seconds"])' <<<"$status_delay_out" 2>&1)"
    fi
    if [[ $status_delay_rc -ne 0 || "$status_delay_line" != "$status_delay_want" ]]; then
      status_delay_ok=0
      status_delay_detail+=" [$status_delay_mode:$status_delay_case rc=$status_delay_rc got=$status_delay_line want=$status_delay_want]"
    fi
  done
done
if [[ -s "$status_delay_dir/sudo.log" ]]; then
  status_delay_ok=0
  status_delay_detail+=" [sudo called: $(cat "$status_delay_dir/sudo.log")]"
fi
rm -rf "$status_delay_dir"
if [[ $status_delay_ok -eq 1 ]]; then
  pass "--status and --status --json report a valid autostart-delay and mark an invalid or symlinked one ignored"
else
  fail "--status autostart-delay:$status_delay_detail"
fi

# One input table drives the login guard and --status on the same file: --status --json holds the seconds the
# guard prompts with, and the text row says ignored exactly when the guard warns.
delay_parity_dir="$TMP_DIR/autostart_delay_parity"
rm -rf "$delay_parity_dir"
mkdir -p "$delay_parity_dir/bin" "$profile_home/.config/lightxdm"
printf '#!/bin/sh\nexit 1\n' >"$delay_parity_dir/bin/systemctl"
printf '#!/bin/sh\necho "sudo $*" >>"%s"\nexit 1\n' "$delay_parity_dir/sudo.log" >"$delay_parity_dir/bin/sudo"
chmod +x "$delay_parity_dir/bin/systemctl" "$delay_parity_dir/bin/sudo"
printf '1\n' >"$delay_parity_dir/target"
delay_parity_ok=1
delay_parity_detail=""
delay_parity_prompt=$'^Starting the desktop in ([0-9]+) s; press any key for a shell[.]\nafter[|]$'
# Each row: case, expected class (seconds, ignored or absent).
for delay_parity_row in absent:absent 1:1 07:7 30:30 0:ignored 31:ignored 100:ignored 007:ignored 5s:ignored \
  space:ignored empty:ignored directory:ignored symlink:ignored dangling:ignored; do
  delay_parity_case="${delay_parity_row%%:*}"
  delay_parity_want="${delay_parity_row#*:}"
  rm -rf "$profile_delay_file" "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart"
  case "$delay_parity_case" in
    absent) ;;
    space) printf ' 5\n' >"$profile_delay_file" ;;
    empty) : >"$profile_delay_file" ;;
    directory) mkdir "$profile_delay_file" ;;
    symlink) ln -s "$delay_parity_dir/target" "$profile_delay_file" ;;
    dangling) ln -s "$delay_parity_dir/missing" "$profile_delay_file" ;;
    *) printf '%s\n' "$delay_parity_case" >"$profile_delay_file" ;;
  esac

  # A key waits on stdin, so an accepted file shows its prompt and skips the launch.
  run_tty1_profile <<<"x"
  delay_parity_err="$(cat "$profile_home/profile.err")"
  delay_parity_guard="unexpected"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$delay_parity_err" == "TTY1 auto-start skipped: key pressed." &&
    "$output" =~ $delay_parity_prompt ]]; then
    delay_parity_guard="${BASH_REMATCH[1]}"
  elif [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" ]]; then
    if [[ "$delay_parity_err" == "$profile_delay_warning" ]]; then
      delay_parity_guard="ignored"
    elif [[ -z "$delay_parity_err" ]]; then
      delay_parity_guard="absent"
    fi
  fi

  # Direct helper classification (autostart_delay_state) and --status text/JSON on the same home and file.
  delay_parity_helper_rc=0
  delay_parity_helper="$(HOME="$profile_home" autostart_delay_state 2>&1)" || delay_parity_helper_rc=$?
  [[ "$delay_parity_helper" != none ]] || delay_parity_helper="absent"
  delay_parity_text_rc=0
  delay_parity_json_rc=0
  delay_parity_env=(env -u XDG_STATE_HOME HOME="$profile_home" USER=statususer
    PATH="$delay_parity_dir/bin:$STUB_BIN:$PATH"
    LOGIN_FILE="$delay_parity_dir/missing-login"
    GNOME_SESSION_TYPE_DEST="$delay_parity_dir/missing-gnome.conf"
    PAM_KEYRING_STATE="$delay_parity_dir/missing-pam-keyring"
    PAM_LOGIN_BASE_STATE="$delay_parity_dir/missing-pam-login-base"
    DM_STATE_FILE="$delay_parity_dir/missing-dm-state"
    AUTOLOGIN_DROPIN_DIR="$delay_parity_dir/missing-getty.d")
  delay_parity_text="$("${delay_parity_env[@]}" bash "$REPO_ROOT/install.sh" --status 2>/dev/null)" || delay_parity_text_rc=$?
  delay_parity_json="$("${delay_parity_env[@]}" bash "$REPO_ROOT/install.sh" --status --json 2>/dev/null)" || delay_parity_json_rc=$?
  delay_parity_row_text="$(grep '^Auto-start delay:' <<<"$delay_parity_text" || true)"
  delay_parity_value="$(PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
v = json.load(sys.stdin)["tty1"]["autostart_delay_seconds"]
print(v if type(v) is int else "null" if v is None else "bad:" + repr(v))
' <<<"$delay_parity_json" 2>&1)"
  delay_parity_status="unexpected"
  if [[ $delay_parity_text_rc -eq 0 && $delay_parity_json_rc -eq 0 ]]; then
    if [[ "$delay_parity_value" =~ ^[0-9]+$ && "$delay_parity_row_text" == "Auto-start delay: $delay_parity_value s ($profile_delay_file)" ]]; then
      delay_parity_status="$delay_parity_value"
    elif [[ "$delay_parity_value" == null &&
      "$delay_parity_row_text" == "Auto-start delay: ignored ($profile_delay_file is not a regular file whose first line is 1 to 30 seconds)" ]]; then
      delay_parity_status="ignored"
    elif [[ "$delay_parity_value" == null && -z "$delay_parity_row_text" ]]; then
      delay_parity_status="absent"
    fi
  fi

  # Every reader must match the expected class: guard == helper == status == want.
  if [[ $delay_parity_helper_rc -ne 0 || "$delay_parity_guard|$delay_parity_helper|$delay_parity_status" != "$delay_parity_want|$delay_parity_want|$delay_parity_want" ]]; then
    delay_parity_ok=0
    delay_parity_detail+=" [$delay_parity_case want=$delay_parity_want guard=$delay_parity_guard helper=$delay_parity_helper(rc=$delay_parity_helper_rc) status=$delay_parity_status"
    delay_parity_detail+=" (rc=$status log=$actual_log output=$output stderr=$delay_parity_err"
    delay_parity_detail+=" text_rc=$delay_parity_text_rc json_rc=$delay_parity_json_rc row=$delay_parity_row_text json=$delay_parity_value)]"
  fi
done
if [[ -s "$delay_parity_dir/sudo.log" ]]; then
  delay_parity_ok=0
  delay_parity_detail+=" [sudo called: $(cat "$delay_parity_dir/sudo.log")]"
fi
rm -rf "$profile_delay_file" "$profile_attempts" "$profile_home/.config/lightxdm/no-autostart" "$delay_parity_dir"
if [[ $delay_parity_ok -eq 1 ]]; then
  pass "--status classifies every autostart-delay input the way the login guard does"
else
  fail "--status and login guard autostart-delay parity:$delay_parity_detail"
fi

# --status reports the return-to-shell marker the login hooks test with -e.
status_rts_dir="$TMP_DIR/status_return_to_shell"
status_rts_home="$status_rts_dir/home"
rm -rf "$status_rts_dir"
mkdir -p "$status_rts_home/.config/lightxdm" "$status_rts_dir/bin"
printf '#!/bin/sh\nexit 1\n' >"$status_rts_dir/bin/systemctl"
printf '#!/bin/sh\necho "sudo $*" >>"%s"\nexit 1\n' "$status_rts_dir/sudo.log" >"$status_rts_dir/bin/sudo"
chmod +x "$status_rts_dir/bin/systemctl" "$status_rts_dir/bin/sudo"
status_rts_file="$status_rts_home/.config/lightxdm/return-to-shell"
status_rts_ok=1
status_rts_detail=""
for status_rts_case in absent present; do
  rm -f "$status_rts_file"
  [[ $status_rts_case == absent ]] || : >"$status_rts_file"
  for status_rts_mode in text json; do
    status_rts_args=(--status)
    [[ $status_rts_mode == text ]] || status_rts_args+=(--json)
    status_rts_rc=0
    status_rts_out="$(env -u XDG_STATE_HOME HOME="$status_rts_home" USER=statususer \
      PATH="$status_rts_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$status_rts_dir/missing-login" \
      GNOME_SESSION_TYPE_DEST="$status_rts_dir/missing-gnome.conf" \
      PAM_KEYRING_STATE="$status_rts_dir/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_rts_dir/missing-pam-login-base" \
      DM_STATE_FILE="$status_rts_dir/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$status_rts_dir/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" "${status_rts_args[@]}" 2>/dev/null)" || status_rts_rc=$?
    case "$status_rts_mode:$status_rts_case" in
      text:absent) status_rts_want="" ;;
      text:present) status_rts_want="Return to shell: enabled ($status_rts_file exists; TTY1 keeps a shell after the desktop exits)" ;;
      json:absent) status_rts_want=False ;;
      json:present) status_rts_want=True ;;
    esac
    if [[ $status_rts_mode == json ]]; then
      status_rts_line="$(python3 -c 'import json, sys; print(json.load(sys.stdin)["tty1"]["return_to_shell"])' <<<"$status_rts_out" 2>&1 || true)"
    else
      status_rts_line="$(grep '^Return to shell:' <<<"$status_rts_out" || true)"
    fi
    if [[ $status_rts_rc -ne 0 || "$status_rts_line" != "$status_rts_want" ]]; then
      status_rts_ok=0
      status_rts_detail+=" [$status_rts_mode:$status_rts_case rc=$status_rts_rc got=$status_rts_line want=$status_rts_want]"
    fi
  done
done
if [[ -s "$status_rts_dir/sudo.log" ]]; then
  status_rts_ok=0
  status_rts_detail+=" [sudo called: $(cat "$status_rts_dir/sudo.log")]"
fi
rm -rf "$status_rts_dir"
if [[ $status_rts_ok -eq 1 ]]; then
  pass "--status and --status --json report the return-to-shell marker"
else
  fail "--status return-to-shell:$status_rts_detail"
fi

# --status reports the session wrapper with the trust tests the login hooks apply before running it.
status_wrap_dir="$TMP_DIR/status_session_wrapper"
status_wrap_home="$status_wrap_dir/home"
rm -rf "$status_wrap_dir"
mkdir -p "$status_wrap_home/.config/lightxdm" "$status_wrap_dir/bin"
printf '#!/bin/sh\nexit 1\n' >"$status_wrap_dir/bin/systemctl"
printf '#!/bin/sh\necho "sudo $*" >>"%s"\nexit 1\n' "$status_wrap_dir/sudo.log" >"$status_wrap_dir/bin/sudo"
printf '#!/bin/sh\nexec "$@"\n' >"$status_wrap_dir/wrapper-target"
chmod +x "$status_wrap_dir/bin/systemctl" "$status_wrap_dir/bin/sudo" "$status_wrap_dir/wrapper-target"
status_wrap_file="$status_wrap_home/.config/lightxdm/session-wrapper"
status_wrap_ok=1
status_wrap_detail=""
for status_wrap_case in absent usable noexec symlink; do
  rm -f "$status_wrap_file"
  case "$status_wrap_case" in
    usable | noexec)
      cp "$status_wrap_dir/wrapper-target" "$status_wrap_file"
      [[ $status_wrap_case == usable ]] || chmod 644 "$status_wrap_file"
      ;;
    symlink) ln -s "$status_wrap_dir/wrapper-target" "$status_wrap_file" ;;
  esac
  for status_wrap_mode in text json; do
    status_wrap_args=(--status)
    [[ $status_wrap_mode == text ]] || status_wrap_args+=(--json)
    status_wrap_rc=0
    status_wrap_out="$(env -u XDG_STATE_HOME HOME="$status_wrap_home" USER=statususer \
      PATH="$status_wrap_dir/bin:$STUB_BIN:$PATH" \
      LOGIN_FILE="$status_wrap_dir/missing-login" \
      GNOME_SESSION_TYPE_DEST="$status_wrap_dir/missing-gnome.conf" \
      PAM_KEYRING_STATE="$status_wrap_dir/missing-pam-keyring" \
      PAM_LOGIN_BASE_STATE="$status_wrap_dir/missing-pam-login-base" \
      DM_STATE_FILE="$status_wrap_dir/missing-dm-state" \
      AUTOLOGIN_DROPIN_DIR="$status_wrap_dir/missing-getty.d" \
      bash "$REPO_ROOT/install.sh" "${status_wrap_args[@]}" 2>/dev/null)" || status_wrap_rc=$?
    case "$status_wrap_mode:$status_wrap_case" in
      text:absent) status_wrap_want="Session wrapper: none" ;;
      text:usable) status_wrap_want="Session wrapper: $status_wrap_file" ;;
      text:*) status_wrap_want="Session wrapper: ignored ($status_wrap_file is not a regular executable file you own)" ;;
      json:absent) status_wrap_want=none ;;
      json:usable) status_wrap_want="$status_wrap_file" ;;
      json:*) status_wrap_want=ignored ;;
    esac
    if [[ $status_wrap_mode == json ]]; then
      status_wrap_line="$(python3 -c 'import json, sys; print(json.load(sys.stdin)["tty1"]["session_wrapper"])' <<<"$status_wrap_out" 2>&1 || true)"
    else
      status_wrap_line="$(grep '^Session wrapper:' <<<"$status_wrap_out" || true)"
    fi
    if [[ $status_wrap_rc -ne 0 || "$status_wrap_line" != "$status_wrap_want" ]]; then
      status_wrap_ok=0
      status_wrap_detail+=" [$status_wrap_mode:$status_wrap_case rc=$status_wrap_rc got=$status_wrap_line want=$status_wrap_want]"
    fi
  done
done
# Through a symlinked ~/.config/lightxdm the wrapper state is unknown, as for the other markers there.
rm -f "$status_wrap_file"
mv "$status_wrap_home/.config/lightxdm" "$status_wrap_dir/real-lightxdm"
ln -s "$status_wrap_dir/real-lightxdm" "$status_wrap_home/.config/lightxdm"
cp "$status_wrap_dir/wrapper-target" "$status_wrap_dir/real-lightxdm/session-wrapper"
status_wrap_rc=0
status_wrap_out="$(env -u XDG_STATE_HOME HOME="$status_wrap_home" USER=statususer \
  PATH="$status_wrap_dir/bin:$STUB_BIN:$PATH" \
  LOGIN_FILE="$status_wrap_dir/missing-login" \
  GNOME_SESSION_TYPE_DEST="$status_wrap_dir/missing-gnome.conf" \
  PAM_KEYRING_STATE="$status_wrap_dir/missing-pam-keyring" \
  PAM_LOGIN_BASE_STATE="$status_wrap_dir/missing-pam-login-base" \
  DM_STATE_FILE="$status_wrap_dir/missing-dm-state" \
  AUTOLOGIN_DROPIN_DIR="$status_wrap_dir/missing-getty.d" \
  bash "$REPO_ROOT/install.sh" --status 2>/dev/null)" || status_wrap_rc=$?
status_wrap_line="$(grep '^Session wrapper:' <<<"$status_wrap_out" || true)"
status_wrap_want="Session wrapper: unknown ($status_wrap_home/.config/lightxdm is not a real directory; lightXDM skips symlinks there)"
if [[ $status_wrap_rc -ne 0 || "$status_wrap_line" != "$status_wrap_want" ]]; then
  status_wrap_ok=0
  status_wrap_detail+=" [text:parent-link rc=$status_wrap_rc got=$status_wrap_line want=$status_wrap_want]"
fi
if [[ -s "$status_wrap_dir/sudo.log" ]]; then
  status_wrap_ok=0
  status_wrap_detail+=" [sudo called: $(cat "$status_wrap_dir/sudo.log")]"
fi
rm -rf "$status_wrap_dir"
if [[ $status_wrap_ok -eq 1 ]]; then
  pass "--status and --status --json report a usable, ignored or absent session wrapper"
else
  fail "--status session wrapper:$status_wrap_detail"
fi

printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 120))" "$((profile_now - 60))" "$((profile_now - 31))" >"$profile_attempts"
run_tty1_profile
recorded_lines=()
if [[ -f "$profile_attempts" ]]; then
  mapfile -t recorded_lines <"$profile_attempts"
fi
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" && ! -s "$profile_home/profile.err" ]] &&
  [[ ! -e "$profile_home/.config/lightxdm/no-autostart" && ${#recorded_lines[@]} -eq 1 ]]; then
  pass ".bash_profile drops entries older than 30s and execs startx"
else
  fail ".bash_profile old attempts pruning (status=$status, log=$actual_log, count=${#recorded_lines[@]}, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

# Entries from the future (the clock stepped back) are not recent attempts.
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now + 600))" "$((profile_now + 700))" "$((profile_now + 800))" >"$profile_attempts"
run_tty1_profile
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" && ! -s "$profile_home/profile.err" ]] &&
  [[ ! -e "$profile_home/.config/lightxdm/no-autostart" ]]; then
  pass ".bash_profile ignores attempt times in the future and execs startx"
else
  fail ".bash_profile future attempts (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 90))" "$((profile_now - 31))" "$((profile_now - 12))" "$((profile_now - 3))" >"$profile_attempts"
run_tty1_profile
recorded_lines=()
if [[ -f "$profile_attempts" ]]; then
  mapfile -t recorded_lines <"$profile_attempts"
fi
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" && ! -s "$profile_home/profile.err" ]] &&
  [[ ! -e "$profile_home/.config/lightxdm/no-autostart" && ${#recorded_lines[@]} -eq 3 ]]; then
  pass ".bash_profile keeps only the two recent entries plus the new launch without pausing"
else
  fail ".bash_profile mixed old and recent attempts (status=$status, log=$actual_log, count=${#recorded_lines[@]}, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
rapid_launches_ok=1
for attempt_num in 1 2 3; do
  run_tty1_profile
  recorded_lines=()
  if [[ -f "$profile_attempts" ]]; then
    mapfile -t recorded_lines <"$profile_attempts"
  fi
  if [[ $status -ne 0 || "$actual_log" != "$profile_expected_startx" || -n "$output" || -s "$profile_home/profile.err" ||
    -e "$profile_home/.config/lightxdm/no-autostart" || ${#recorded_lines[@]} -ne $attempt_num ]]; then
    rapid_launches_ok=0
  fi
done
run_tty1_profile
if [[ $rapid_launches_ok -eq 1 && $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && ! -s "$profile_home/profile.err" ]] &&
  [[ -f "$profile_home/.config/lightxdm/no-autostart" && ! -s "$profile_attempts" &&
    "$output" == *"rm ~/.config/lightxdm/no-autostart"* ]]; then
  pass ".bash_profile launches startx three times then pauses on the fourth login"
else
  fail ".bash_profile four rapid logins (launches_ok=$rapid_launches_ok, status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

# noclobber set before ~/.bash_profile (Arch's /etc/profile sources /etc/bash.bashrc) must not
# freeze the attempt list: the launch rewrites it and the pause clears it.
rm -f "$profile_home/.config/lightxdm/no-autostart"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 2))" "$((profile_now - 1))" >"$profile_attempts"
run_tty1_profile "" noclobber
recorded_lines=()
if [[ -f "$profile_attempts" ]]; then
  mapfile -t recorded_lines <"$profile_attempts"
fi
noclobber_launch_ok=0
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" && -z "$output" && ! -s "$profile_home/profile.err" &&
  ${#recorded_lines[@]} -eq 3 ]]; then
  noclobber_launch_ok=1
fi
run_tty1_profile "" noclobber
if [[ $noclobber_launch_ok -eq 1 && $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && ! -s "$profile_home/profile.err" ]] &&
  [[ -f "$profile_home/.config/lightxdm/no-autostart" && ! -s "$profile_attempts" ]]; then
  pass ".bash_profile rewrites and clears startx-attempts under noclobber"
else
  fail ".bash_profile startx-attempts under noclobber (launch_ok=$noclobber_launch_ok, count=${#recorded_lines[@]}, status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

custom_state_home="$TMP_DIR/bash_profile/xdg_state"
rm -rf "$profile_home/.config/lightxdm/no-autostart" "$profile_home/.local/state" "$custom_state_home"
mkdir -p "$custom_state_home/lightxdm"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 8))" "$((profile_now - 4))" "$((profile_now - 1))" >"$custom_state_home/lightxdm/startx-attempts"
run_tty1_profile "$custom_state_home"
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && ! -s "$profile_home/profile.err" ]] &&
  [[ -f "$profile_home/.config/lightxdm/no-autostart" && ! -s "$custom_state_home/lightxdm/startx-attempts" && ! -e "$profile_home/.local/state" ]]; then
  pass ".bash_profile uses XDG_STATE_HOME when set"
else
  fail ".bash_profile XDG_STATE_HOME (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

# /home may be a link, and the account's home folder may be written with a final slash: the record still goes there.
rm -rf "$profile_home/.config/lightxdm/no-autostart" "$profile_home/.local/state"
ln -s . "$TMP_DIR/bash_profile/linked"
profile_home="$TMP_DIR/bash_profile/linked/${profile_home##*/}/" run_tty1_profile
if [[ $status -eq 0 && "$actual_log" == *"startx|"* && ! -s "$profile_home/profile.err" && "$(grep -c . "$profile_attempts")" == 1 ]]; then
  pass ".bash_profile records the start in a home folder written with a final slash below a linked folder"
else
  fail ".bash_profile with a final slash in HOME (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

ro_state_home="$TMP_DIR/bash_profile/ro_state"
rm -f "$profile_home/.config/lightxdm/no-autostart"
mkdir -p "$ro_state_home/lightxdm"
chmod 555 "$ro_state_home" "$ro_state_home/lightxdm"
if [[ -w "$ro_state_home/lightxdm" ]]; then
  chmod 755 "$ro_state_home" "$ro_state_home/lightxdm"
  skip ".bash_profile handles read-only state without a runtime directory (directory remains writable)"
else
  run_tty1_profile "$ro_state_home"
  ro_existing_ok=0
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$output" == "after|" &&
    ! -e "$ro_state_home/lightxdm/startx-attempts" ]] && grep -Fq 'could not record a launch attempt' "$profile_home/profile.err"; then
    ro_existing_ok=1
  fi
  run_tty1_profile "$ro_state_home/missing"
  chmod 755 "$ro_state_home" "$ro_state_home/lightxdm"
  if [[ $ro_existing_ok -eq 1 && $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" && "$output" == "after|" ]] &&
    grep -Fq 'could not record a launch attempt' "$profile_home/profile.err"; then
    pass ".bash_profile loads .bashrc when state is read-only and no runtime directory is available"
  else
    fail ".bash_profile unwritable state directory (existing_ok=$ro_existing_ok, status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
  fi
fi

# Case 58b: .bash_profile prefers executable ~/.wayland-session over startx, works without startx, and skips launch when WAYLAND_DISPLAY is set
cat >"$profile_home/.wayland-session" <<'EOF'
#!/bin/bash
printf 'wayland-session|%s\n' "$PATH" >>"$HOME/profile.log"
EOF
chmod 755 "$profile_home/.wayland-session"
rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
run_tty1_profile
profile_expected_wl="wayland-session|$profile_home/.local/bin:$profile_bin:/usr/bin:/bin"
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_wl" && -z "$output" && ! -s "$profile_home/profile.err" ]]; then
  pass ".bash_profile execs ~/.wayland-session instead of startx when ~/.wayland-session is executable"
else
  fail ".bash_profile wayland-session over startx (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

# With the session-journal marker, systemd-cat wraps the selected ~/.wayland-session, not startx
mkdir -p "$profile_home/.config/lightxdm"
touch "$profile_home/.config/lightxdm/session-journal"
rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
run_tty1_profile
rm -f "$profile_home/.config/lightxdm/session-journal"
if [[ $status -eq 0 && "$actual_log" == "systemd-cat|-t lightxdm $profile_home/.wayland-session"$'\n'"$profile_expected_wl" &&
  -z "$output" && ! -s "$profile_home/profile.err" ]]; then
  pass ".bash_profile runs ~/.wayland-session through systemd-cat when session-journal exists"
else
  fail ".bash_profile wayland-session journal (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

# Without startx on PATH, an executable ~/.wayland-session still launches
mv "$profile_bin/startx" "$profile_bin/startx.off"
rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
printf '/dev/tty1\n' >"$profile_home/tty"
# shellcheck disable=SC2016
output="$(env -i HOME="$profile_home" PATH="$profile_bin:/usr/bin:/bin" TERM=dumb DISPLAY='' bash -i -c '
  exec 2>"$HOME/profile.err"
  PATH=$2
  : >"$HOME/profile.log"
  source "$1"
  printf "after|%s\n" "${!_lightxdm_*}"
' bash "$HERMETIC_BASH_PROFILE" "$profile_bin" 2>/dev/null)" && status=0 || status=$?
actual_log="$(cat "$profile_home/profile.log")"
if [[ $status -eq 0 && "$actual_log" == "wayland-session|$profile_home/.local/bin:$profile_bin" &&
  -z "$output" && ! -s "$profile_home/profile.err" ]]; then
  pass ".bash_profile execs ~/.wayland-session on tty1 even when startx is not on PATH"
else
  fail ".bash_profile wayland-session without startx (status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
fi

# Non-executable ~/.wayland-session without startx prints the no-launcher hint, records no attempt, and leaves no _lightxdm_* vars; with startx it falls back to startx
chmod 644 "$profile_home/.wayland-session"
rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
# shellcheck disable=SC2016
output="$(env -i HOME="$profile_home" PATH="$profile_bin:/usr/bin:/bin" TERM=dumb DISPLAY='' bash -i -c '
  exec 2>"$HOME/profile.err"
  PATH=$2
  : >"$HOME/profile.log"
  source "$1"
  printf "after|%s\n" "${!_lightxdm_*}"
' bash "$HERMETIC_BASH_PROFILE" "$profile_bin" 2>/dev/null)" && status=0 || status=$?
actual_log="$(cat "$profile_home/profile.log")"
no_launcher_ok=0
if [[ $status -eq 0 && "$actual_log" == "bashrc|$profile_home/.local/bin:$profile_bin" &&
  "$output" == "after|" && ! -e "$profile_attempts" &&
  "$(cat "$profile_home/profile.err")" == "TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run bash install.sh --doctor$tty1_clone_note" ]]; then
  no_launcher_ok=1
fi
mv "$profile_bin/startx.off" "$profile_bin/startx"
rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
run_tty1_profile
if [[ $no_launcher_ok -eq 1 && $status -eq 0 && "$actual_log" == "$profile_expected_startx" &&
  -z "$output" && ! -s "$profile_home/profile.err" ]]; then
  pass ".bash_profile ignores non-executable ~/.wayland-session (falls back to startx or loads .bashrc cleanly)"
else
  fail ".bash_profile non-executable ~/.wayland-session (no_launcher=$no_launcher_ok, status=$status, log=$actual_log, output=$output)"
fi

# When WAYLAND_DISPLAY is set, .bash_profile skips launch for both Wayland and X11 setups
chmod 755 "$profile_home/.wayland-session"
for wl_disp_mode in with-wayland-session startx-only; do
  if [[ "$wl_disp_mode" == startx-only ]]; then
    rm -f "$profile_home/.wayland-session"
  fi
  rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_attempts"
  printf '/dev/tty1\n' >"$profile_home/tty"
  # shellcheck disable=SC2016
  output="$(env -i HOME="$profile_home" PATH="$profile_bin:/usr/bin:/bin" TERM=dumb \
    WAYLAND_DISPLAY=wayland-0 bash -iu -c '
      exec 2>"$HOME/profile.err"
      PATH=$2
      : >"$HOME/profile.log"
      source "$1"
      printf "after|%s\n" "${!_lightxdm_*}"
    ' bash "$HERMETIC_BASH_PROFILE" "$profile_bin:/usr/bin:/bin" 2>/dev/null)" && status=0 || status=$?
  actual_log="$(cat "$profile_home/profile.log")"
  if [[ $status -eq 0 && "$actual_log" == "$profile_expected_bashrc" &&
    "$output" == "after|" && ! -s "$profile_home/profile.err" ]]; then
    pass ".bash_profile skips session launch when WAYLAND_DISPLAY is set ($wl_disp_mode)"
  else
    fail ".bash_profile WAYLAND_DISPLAY skip ($wl_disp_mode, status=$status, log=$actual_log, output=$output, stderr=$(cat "$profile_home/profile.err"))"
  fi
done

# Paused-marker and no-launcher hints go to stderr on interactive TTY1 without DISPLAY/WAYLAND_DISPLAY, name
# lightxdm-install when on PATH (else bash install.sh and the folder to type it in), never run a launcher or record an attempt, and stay quiet off TTY1,
# under DISPLAY/WAYLAND_DISPLAY, or in non-interactive shells.
run_tty1_hint_probe() {
  local probe_tty="$1" probe_disp="$2" probe_wl="$3" probe_interactive="$4" probe_path="$5"
  local -a probe_flags=(-u)
  [[ "$probe_interactive" != 1 ]] || probe_flags=(-iu)
  printf '%s\n' "$probe_tty" >"$profile_home/tty"
  # shellcheck disable=SC2016  # expanded by the isolated child shell
  output="$(env -i HOME="$profile_home" PATH="$profile_bin:/usr/bin:/bin" TERM=dumb \
    DISPLAY="$probe_disp" WAYLAND_DISPLAY="$probe_wl" bash "${probe_flags[@]}" -c '
      exec 2>"$HOME/profile.err"
      PATH=$2
      : >"$HOME/profile.log"
      source "$1"
      printf "after|%s\n" "${!_lightxdm_*}"
    ' bash "$HERMETIC_BASH_PROFILE" "$probe_path" 2>/dev/null)" && status=0 || status=$?
  actual_log="$(cat "$profile_home/profile.log")"
  profile_err="$(cat "$profile_home/profile.err")"
}

# (a) Marker present: stderr hint names --doctor, --recover, --session-log and --resume-autostart, no launcher runs, no attempt is recorded, and
# non-TTY1 / DISPLAY / WAYLAND_DISPLAY / non-interactive logins stay quiet.
mkdir -p "$profile_home/.config/lightxdm"
cat >"$profile_home/.wayland-session" <<'EOF'
#!/bin/bash
printf 'wayland-session|%s\n' "$PATH" >>"$HOME/profile.log"
EOF
chmod 755 "$profile_home/.wayland-session"
: >"$profile_home/.config/lightxdm/no-autostart"
rm -f "$profile_attempts" "$profile_bin/lightxdm-install"
paused_hint_ok=1
paused_hint_detail=""
for paused_cmd in "bash install.sh" lightxdm-install; do
  paused_note="$tty1_clone_note"
  if [[ "$paused_cmd" == lightxdm-install ]]; then
    paused_note=""
    printf '#!/bin/sh\nexit 0\n' >"$profile_bin/lightxdm-install"
    chmod 755 "$profile_bin/lightxdm-install"
  fi
  run_tty1_hint_probe /dev/tty1 "" "" 1 "$profile_bin"
  paused_want="TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $paused_cmd --doctor; restore and resume: $paused_cmd --recover; read the crash log: $paused_cmd --session-log; resume without restoring dotfiles: $paused_cmd --resume-autostart$paused_note"
  if [[ $status -ne 0 || "$actual_log" != "bashrc|$profile_home/.local/bin:$profile_bin" ||
    "$output" != "after|" || -e "$profile_attempts" || "$profile_err" != "$paused_want" ||
    "$(wc -l <"$profile_home/profile.err")" -ne 1 ]]; then
    paused_hint_ok=0
    paused_hint_detail+=" [$paused_cmd status=$status log=$actual_log out=$output err=$profile_err attempts=$([[ -e "$profile_attempts" ]] && echo present || echo absent)]"
  fi
done
# The 3-attempt pause line names lightxdm-install --doctor, --session-log and --resume-autostart too when lightxdm-install is on PATH.
rm -f "$profile_home/.config/lightxdm/no-autostart"
mkdir -p "${profile_attempts%/*}"
printf -v profile_now '%(%s)T' -1
printf '%s\n' "$((profile_now - 25))" "$((profile_now - 10))" "$((profile_now - 1))" >"$profile_attempts"
run_tty1_profile
if [[ $status -ne 0 || "$actual_log" != "$profile_expected_bashrc" || -s "$profile_home/profile.err" ||
  ! -f "$profile_home/.config/lightxdm/no-autostart" ||
  "$output" != "TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: lightxdm-install --doctor; restore and resume: lightxdm-install --recover; read the crash log: lightxdm-install --session-log; resume without restoring dotfiles: lightxdm-install --resume-autostart"$'\n'"after|" ]]; then
  paused_hint_ok=0
  paused_hint_detail+=" [crash-pause-pkg status=$status log=$actual_log out=$output err=$(cat "$profile_home/profile.err")]"
fi
rm -f "$profile_bin/lightxdm-install" "$profile_attempts"
: >"$profile_home/.config/lightxdm/no-autostart"
for paused_quiet in "tty2|/dev/tty2|||1" "display|/dev/tty1|:0||1" "wayland|/dev/tty1||wayland-0|1" "non-interactive|/dev/tty1|||0"; do
  IFS='|' read -r pq_name pq_tty pq_disp pq_wl pq_int <<<"$paused_quiet"
  run_tty1_hint_probe "$pq_tty" "$pq_disp" "$pq_wl" "$pq_int" "$profile_bin"
  if [[ $status -ne 0 || "$actual_log" != "bashrc|$profile_home/.local/bin:$profile_bin" ||
    "$output" != "after|" || -n "$profile_err" || -e "$profile_attempts" ]]; then
    paused_hint_ok=0
    paused_hint_detail+=" [$pq_name status=$status log=$actual_log out=$output err=$profile_err]"
  fi
done
rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_home/.wayland-session"
if [[ $paused_hint_ok -eq 1 ]]; then
  pass ".bash_profile prints a one-line stderr hint naming --doctor, --recover, --session-log and --resume-autostart when paused on TTY1 and stays quiet elsewhere"
else
  fail ".bash_profile paused-marker stderr hint:$paused_hint_detail"
fi

# (b) No launcher: stderr hint names --doctor, no attempt is recorded, and non-TTY1 / DISPLAY / WAYLAND_DISPLAY /
# non-interactive logins stay quiet.
mv "$profile_bin/startx" "$profile_bin/startx.off"
rm -f "$profile_home/.config/lightxdm/no-autostart" "$profile_home/.wayland-session" "$profile_attempts" "$profile_bin/lightxdm-install"
nolaunch_hint_ok=1
nolaunch_hint_detail=""
for nolaunch_cmd in "bash install.sh" lightxdm-install; do
  nolaunch_note="$tty1_clone_note"
  if [[ "$nolaunch_cmd" == lightxdm-install ]]; then
    nolaunch_note=""
    printf '#!/bin/sh\nexit 0\n' >"$profile_bin/lightxdm-install"
    chmod 755 "$profile_bin/lightxdm-install"
  fi
  run_tty1_hint_probe /dev/tty1 "" "" 1 "$profile_bin"
  nolaunch_want="TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $nolaunch_cmd --doctor$nolaunch_note"
  if [[ $status -ne 0 || "$actual_log" != "bashrc|$profile_home/.local/bin:$profile_bin" ||
    "$output" != "after|" || -e "$profile_attempts" || "$profile_err" != "$nolaunch_want" ||
    "$(wc -l <"$profile_home/profile.err")" -ne 1 ]]; then
    nolaunch_hint_ok=0
    nolaunch_hint_detail+=" [$nolaunch_cmd status=$status log=$actual_log out=$output err=$profile_err attempts=$([[ -e "$profile_attempts" ]] && echo present || echo absent)]"
  fi
done
rm -f "$profile_bin/lightxdm-install"
for nolaunch_quiet in "tty2|/dev/tty2|||1" "display|/dev/tty1|:0||1" "wayland|/dev/tty1||wayland-0|1" "non-interactive|/dev/tty1|||0"; do
  IFS='|' read -r nq_name nq_tty nq_disp nq_wl nq_int <<<"$nolaunch_quiet"
  run_tty1_hint_probe "$nq_tty" "$nq_disp" "$nq_wl" "$nq_int" "$profile_bin"
  if [[ $status -ne 0 || "$actual_log" != "bashrc|$profile_home/.local/bin:$profile_bin" ||
    "$output" != "after|" || -n "$profile_err" || -e "$profile_attempts" ]]; then
    nolaunch_hint_ok=0
    nolaunch_hint_detail+=" [$nq_name status=$status log=$actual_log out=$output err=$profile_err]"
  fi
done
mv "$profile_bin/startx.off" "$profile_bin/startx"
if [[ $nolaunch_hint_ok -eq 1 ]]; then
  pass ".bash_profile prints a one-line stderr hint naming --doctor with no launcher on TTY1, records no attempt, and stays quiet elsewhere"
else
  fail ".bash_profile no-launcher stderr hint:$nolaunch_hint_detail"
fi

# A custom id containing "i" is accepted under the Turkish locale too
if tr_locale_available; then
  cp "$custom_template_dir/dotfiles/.xinitrc-i3" "$custom_template_dir/dotfiles/.xinitrc-qtile"
  : >"$STUB_LOG"
  set +e
  output="$(
    # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
    SCRIPT_DIR="$custom_template_dir"
    export LC_ALL=tr_TR.UTF-8
    run_main_with_stubs "$sudo_pw_dir" --no-packages --de qtile 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && "$log_content" == *"copy_dotfiles qtile"* ]]; then
    pass "main accepts custom id qtile under LC_ALL=tr_TR.UTF-8"
  else
    fail "main custom id under tr_TR (status=$status, log=$log_content, output=$output)"
  fi
else
  skip "main custom id under tr_TR (locale not installed)"
fi

# Case 60: uninstall.sh restores missing or dangling LOGIN_FILE from backup and finishes all steps
if [[ $EUID -eq 0 ]]; then
  ml_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  ml_runner=(unshare -r bash)
else
  ml_runner=()
fi
if [[ ${#ml_runner[@]} -eq 0 ]]; then
  skip "uninstall.sh restores missing or dangling LOGIN_FILE from backup (unshare -r unavailable)"
else
  for login_state in missing dangling; do
    ml_dir="$TMP_DIR/missing_login_${login_state}"
    ml_home="$ml_dir/home"
    ml_login="$ml_dir/login"
    ml_autologin="$ml_dir/lightxdm-autologin.conf"
    ml_polkit="$ml_dir/49-nopasswd.rules"
    ml_dm_state="$ml_dir/lightxdm/disabled-display-managers"
    mkdir -p "$ml_home" "$(dirname "$ml_dm_state")"
    (
      export HOME="$ml_home"
      export USER="${USER:-testuser}"
      copy_dotfiles "i3" 2>/dev/null
    )
    printf '#%%PAM-1.0\nauth       include      system-local-login\n' >"${ml_login}.lightxdm.bak"
    ml_backup_hash="$(sha256sum < "${ml_login}.lightxdm.bak")"
    if [[ "$login_state" == "dangling" ]]; then
      ln -s "$ml_dir/nonexistent_target" "$ml_login"
    fi
    # shellcheck disable=SC2016  # $TERM is literal in systemd drop-in
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$ml_autologin"
    cp "$POLKIT_RULE_SRC" "$ml_polkit"
    printf 'sddm.service\n' >"$ml_dm_state"
    : >"$STUB_LOG"
    set +e
    output="$(env TARGET_HOME="$ml_home" LOGIN_FILE="$ml_login" OVERRIDE_DIR="$ml_dir" POLKIT_RULE="$ml_polkit" DM_STATE_FILE="$ml_dm_state" "${ml_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ $status -eq 0 && "$output" == *"Uninstall complete."* ]] &&
      [[ -f "$ml_login" && ! -L "$ml_login" && "$(sha256sum < "$ml_login")" == "$ml_backup_hash" ]] &&
      [[ ! -e "${ml_login}.lightxdm.bak" && ! -e "$ml_dir/nonexistent_target" ]] &&
      [[ ! -e "$ml_autologin" && ! -e "$ml_polkit" && ! -e "$ml_dm_state" ]] &&
      [[ ! -e "$ml_home/.bash_profile" && ! -e "$ml_home/.xinitrc" && ! -e "$ml_home/.gpg-agent-gnome" ]] &&
      [[ "$log_content" == *"systemctl daemon-reload"* && "$log_content" == *"systemctl enable sddm.service"* ]]; then
      pass "uninstall.sh restores $login_state LOGIN_FILE from backup and completes all cleanup steps"
    else
      fail "uninstall.sh $login_state LOGIN_FILE restore (status=$status, output=$output, log=$log_content)"
    fi
  done
fi

# Case 60b: invalid PAM backups for a missing or dangling LOGIN_FILE produce a review diagnostic and survive,
# while a valid backup with an unterminated last line restores byte-for-byte.
for ml_invalid_case in empty comment-only optional-keyring-only legacy-keyring-only; do
  for login_state in missing dangling; do
    ml_dir="$TMP_DIR/missing_login_invalid_${ml_invalid_case}_${login_state}"
    ml_home="$ml_dir/home"
    ml_login="$ml_dir/login"
    ml_backup="${ml_login}.lightxdm.bak"
    ml_gnome_conf="$ml_dir/lightxdm/gnome-session-type.conf"
    ml_base_state="$ml_dir/lightxdm/pam-login-base"
    ml_keyring_state="$ml_dir/lightxdm/pam-keyring"
    ml_autologin="$ml_dir/lightxdm-autologin.conf"
    ml_polkit="$ml_dir/49-nopasswd.rules"
    ml_dm_state="$ml_dir/lightxdm/disabled-display-managers"
    mkdir -p "$ml_home" "$(dirname "$ml_dm_state")"
    ml_expected_problem="missing an active authentication rule"
    case "$ml_invalid_case" in
      empty)
        : >"$ml_backup"
        ml_expected_problem="empty"
        ;;
      comment-only)
        printf '#%%PAM-1.0\n# auth       include      system-local-login\n' >"$ml_backup"
        ;;
      optional-keyring-only)
        printf '%s\n%s\n%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_KWALLET_AUTH" 'session    include      system-local-login' >"$ml_backup"
        ;;
      legacy-keyring-only)
        ml_backup="${ml_login}.lightxde.bak.1751000000"
        printf '%s\n%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION" >"$ml_backup"
        ;;
    esac
    ml_backup_hash="$(sha256sum < "$ml_backup")"
    if [[ "$login_state" == "dangling" ]]; then
      ln -s "$ml_dir/nonexistent_target" "$ml_login"
    fi
    printf 'XDG_SESSION_TYPE DEFAULT=wayland\n' >"$ml_gnome_conf"
    printf 'base\n' >"$ml_base_state"
    printf 'gnome\n' >"$ml_keyring_state"
    # shellcheck disable=SC2016  # $TERM is literal in systemd drop-in
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$ml_autologin"
    cp "$POLKIT_RULE_SRC" "$ml_polkit"
    printf 'sddm.service\n' >"$ml_dm_state"
    ml_env=(
      env -u SUDO_USER
      HOME="$ml_home"
      TARGET_HOME="$ml_home"
      LOGIN_FILE="$ml_login"
      GNOME_SESSION_TYPE_DEST="$ml_gnome_conf"
      PAM_LOGIN_BASE_STATE="$ml_base_state"
      PAM_KEYRING_STATE="$ml_keyring_state"
      OVERRIDE_DIR="$ml_dir"
      POLKIT_RULE="$ml_polkit"
      DM_STATE_FILE="$ml_dm_state"
      DISPLAY_MANAGER_LINK="$ml_dir/display-manager.service"
    )

    ml_preview_text="" ml_preview_json="" ml_preview_ko_json=""
    ml_preview_text_rc=0 ml_preview_json_rc=0 ml_preview_ko_rc=0
    ml_preview_text="$("${ml_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || ml_preview_text_rc=$?
    ml_preview_json="$("${ml_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$ml_dir/preview.err")" || ml_preview_json_rc=$?
    ml_preview_ko_json="$("${ml_env[@]}" TARGET_HOME= bash "$REPO_ROOT/uninstall.sh" --keyring-only --dry-run --json 2>"$ml_dir/preview-ko.err")" || ml_preview_ko_rc=$?

    ml_preview_ok=1
    if [[ $ml_preview_text_rc -ne 0 || $ml_preview_json_rc -ne 0 || $ml_preview_ko_rc -ne 0 ]] ||
      [[ -s "$ml_dir/preview.err" || -s "$ml_dir/preview-ko.err" ]] ||
      [[ "$ml_preview_text" != *"Warning: PAM backup $ml_backup is $ml_expected_problem"* ||
        "$ml_preview_text" != *"Review $ml_backup before uninstalling."* ||
        "$ml_preview_text" == *"Would restore"* || "$ml_preview_text" == *"Would remove"* ]] ||
      ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
full = json.loads(sys.argv[1])
ko = json.loads(sys.argv[2])
backup = sys.argv[3]
problem = sys.argv[4]
for d, is_ko in ((full, False), (ko, True)):
    pam = d["pam"]
    assert pam["status"] == "needs-review", pam
    assert pam["backup_file"] == backup, pam
    assert pam["keep_backup"] is True, pam
    assert pam["lightxdm_lines_to_remove"] == 0, pam
    assert d["actions"] == [], d["actions"]
    assert d["pam_keyring_state"]["status"] == "kept", d
    assert any(problem in w and "Review" in w for w in d["warnings"]), d["warnings"]
    if is_ko:
        assert d["gnome_session_type"]["status"] == "kept-keyring-only", d
        assert d["pam_login_base_state"]["status"] == "kept-keyring-only", d
        assert d["polkit"]["status"] == "kept-keyring-only", d
        assert d["autologin"]["status"] == "kept-keyring-only", d
        assert d["display_managers"]["status"] == "kept-keyring-only", d
    else:
        assert d["gnome_session_type"]["status"] == "kept", d
        assert d["pam_login_base_state"]["status"] == "kept", d
        assert d["polkit"]["status"] == "kept", d
        assert d["autologin"]["status"] == "kept", d
        assert d["display_managers"]["status"] == "kept", d
        assert d["state_files"]["status"] == "kept", d
' "$ml_preview_json" "$ml_preview_ko_json" "$ml_backup" "$ml_expected_problem"; then
      ml_preview_ok=0
    fi

    ml_live_ok=1
    ml_live_out=""
    for ml_ko_mode in 0 1; do
      ml_live_rc=0
      # shellcheck disable=SC2016  # expand inside the child shell sourcing uninstall.sh
      ml_live_out="$("${ml_env[@]}" bash -c 'source "$1/uninstall.sh"; uninstall_login_pam "$2" "$(login_pam_backup)"' _ "$REPO_ROOT" "$ml_ko_mode" 2>&1)" || ml_live_rc=$?
      if [[ $ml_live_rc -eq 0 || "$ml_live_out" != *"Error: PAM backup $ml_backup is $ml_expected_problem"* ||
        "$ml_live_out" != *"Review $ml_backup before uninstalling."* ]] ||
        [[ ! -f "$ml_backup" || -L "$ml_backup" || "$(sha256sum < "$ml_backup")" != "$ml_backup_hash" ]] ||
        [[ ! -f "$ml_gnome_conf" || ! -f "$ml_base_state" || ! -f "$ml_keyring_state" ]] ||
        [[ "$login_state" == "missing" && ( -e "$ml_login" || -L "$ml_login" ) ]] ||
        [[ "$login_state" == "dangling" && ( ! -L "$ml_login" || -e "$ml_login" || -e "$ml_dir/nonexistent_target" ) ]]; then
        ml_live_ok=0
      fi
    done

    ml_cli_ok=1
    ml_cli_out=""
    if [[ ${#ml_runner[@]} -gt 0 ]]; then
      (
        export HOME="$ml_home"
        export USER="${USER:-testuser}"
        copy_dotfiles "i3" 2>/dev/null
      )
      for ml_cli_mode in full keyring-only; do
        ml_cli_args=()
        if [[ "$ml_cli_mode" == "keyring-only" ]]; then
          ml_cli_args=(--keyring-only)
        fi
        ml_cli_rc=0
        ml_cli_out="$("${ml_env[@]}" "${ml_runner[@]}" "$REPO_ROOT/uninstall.sh" "${ml_cli_args[@]}" 2>&1)" || ml_cli_rc=$?
        if [[ $ml_cli_rc -eq 0 || "$ml_cli_out" != *"Error: PAM backup $ml_backup is $ml_expected_problem"* ||
          "$ml_cli_out" != *"Review $ml_backup before uninstalling."* || "$ml_cli_out" == *"Uninstall complete."* ]] ||
          [[ ! -f "$ml_backup" || -L "$ml_backup" || "$(sha256sum < "$ml_backup")" != "$ml_backup_hash" ]] ||
          [[ ! -f "$ml_gnome_conf" || ! -f "$ml_base_state" || ! -f "$ml_keyring_state" ]] ||
          [[ ! -f "$ml_autologin" || ! -f "$ml_polkit" || ! -f "$ml_dm_state" || ! -f "$ml_home/.bash_profile" ]] ||
          [[ "$login_state" == "missing" && ( -e "$ml_login" || -L "$ml_login" ) ]] ||
          [[ "$login_state" == "dangling" && ( ! -L "$ml_login" || -e "$ml_login" || -e "$ml_dir/nonexistent_target" ) ]]; then
          ml_cli_ok=0
        fi
      done
    fi

    if [[ $ml_preview_ok -eq 1 && $ml_live_ok -eq 1 && $ml_cli_ok -eq 1 ]]; then
      pass "uninstall.sh flags $ml_invalid_case PAM backup for review and preserves it when $login_state LOGIN_FILE is restored"
    else
      fail "uninstall.sh $ml_invalid_case PAM backup on $login_state LOGIN_FILE (preview=$ml_preview_ok text=$ml_preview_text json=$ml_preview_json ko=$ml_preview_ko_json live=$ml_live_ok out=$ml_live_out cli=$ml_cli_ok cli_out=$ml_cli_out)"
    fi
  done
done

for login_state in missing dangling; do
  ml_dir="$TMP_DIR/missing_login_unterminated_${login_state}"
  ml_home="$ml_dir/home"
  ml_login="$ml_dir/login"
  ml_backup="${ml_login}.lightxdm.bak"
  ml_expected="$ml_dir/expected_login"
  ml_gnome_conf="$ml_dir/lightxdm/gnome-session-type.conf"
  ml_base_state="$ml_dir/lightxdm/pam-login-base"
  ml_keyring_state="$ml_dir/lightxdm/pam-keyring"
  ml_autologin="$ml_dir/lightxdm-autologin.conf"
  ml_polkit="$ml_dir/49-nopasswd.rules"
  ml_dm_state="$ml_dir/lightxdm/disabled-display-managers"
  mkdir -p "$ml_home" "$(dirname "$ml_dm_state")"
  printf '#%%PAM-1.0\nauth       include      system-local-login' >"$ml_expected"
  cp -p "$ml_expected" "$ml_backup"
  ml_backup_hash="$(sha256sum < "$ml_expected")"
  if [[ "$login_state" == "dangling" ]]; then
    ln -s "$ml_dir/nonexistent_target" "$ml_login"
  fi
  ml_env=(
    env -u SUDO_USER
    HOME="$ml_home"
    TARGET_HOME="$ml_home"
    LOGIN_FILE="$ml_login"
    GNOME_SESSION_TYPE_DEST="$ml_gnome_conf"
    PAM_LOGIN_BASE_STATE="$ml_base_state"
    PAM_KEYRING_STATE="$ml_keyring_state"
    OVERRIDE_DIR="$ml_dir"
    POLKIT_RULE="$ml_polkit"
    DM_STATE_FILE="$ml_dm_state"
    DISPLAY_MANAGER_LINK="$ml_dir/display-manager.service"
  )

  ml_preview_rc=0
  ml_preview_json="$("${ml_env[@]}" bash "$REPO_ROOT/uninstall.sh" --dry-run --json 2>"$ml_dir/preview.err")" || ml_preview_rc=$?
  ml_valid_ok=1
  if [[ $ml_preview_rc -ne 0 || -s "$ml_dir/preview.err" ]] ||
    ! PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import json, sys
d = json.loads(sys.argv[1])
assert d["pam"]["status"] == "restore-from-backup", d["pam"]
assert d["pam"]["keep_backup"] is False, d["pam"]
assert d["warnings"] == [], d["warnings"]
assert any("Would restore" in a for a in d["actions"]), d["actions"]
' "$ml_preview_json"; then
    ml_valid_ok=0
  fi

  if [[ "$login_state" == missing ]]; then
    ml_live_rc=0
    # shellcheck disable=SC2016  # expand inside the child shell sourcing uninstall.sh
    ml_live_out="$("${ml_env[@]}" bash -c '
      source "$1/uninstall.sh"
      publish_login_pam_file() { return 1; }
      uninstall_login_pam 0 "$(login_pam_backup)"
    ' _ "$REPO_ROOT" 2>&1)" || ml_live_rc=$?
    if [[ $ml_live_rc -eq 1 && "$ml_live_out" == *"Restoring $ml_login from backup"* &&
      ! -e "$ml_login" && ! -L "$ml_login" ]] && cmp -s "$ml_backup" "$ml_expected"; then
      pass "uninstall.sh reports a failed restore of a missing login and keeps the valid backup"
    else
      fail "uninstall.sh failed restore of a missing login (rc=$ml_live_rc out=$ml_live_out)"
    fi
  fi

  ml_live_rc=0
  # shellcheck disable=SC2016  # expand inside the child shell sourcing uninstall.sh
  ml_live_out="$("${ml_env[@]}" bash -c 'source "$1/uninstall.sh"; uninstall_login_pam 0 "$(login_pam_backup)"' _ "$REPO_ROOT" 2>&1)" || ml_live_rc=$?
  if [[ $ml_live_rc -ne 0 || ! -f "$ml_login" || -L "$ml_login" || -e "$ml_backup" || -e "$ml_dir/nonexistent_target" ]] ||
    ! cmp -s "$ml_login" "$ml_expected" || [[ "$(sha256sum < "$ml_login")" != "$ml_backup_hash" ]] ||
    [[ -z "$(tail -c 1 -- "$ml_login")" ]]; then
    ml_valid_ok=0
  fi

  ml_cli_out=""
  if [[ ${#ml_runner[@]} -gt 0 ]]; then
    rm -f "$ml_login" "$ml_backup"
    cp -p "$ml_expected" "$ml_backup"
    if [[ "$login_state" == "dangling" ]]; then
      ln -s "$ml_dir/nonexistent_target" "$ml_login"
    fi
    # shellcheck disable=SC2016  # $TERM is literal in systemd drop-in
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' >"$ml_autologin"
    cp "$POLKIT_RULE_SRC" "$ml_polkit"
    printf 'sddm.service\n' >"$ml_dm_state"
    ml_cli_rc=0
    ml_cli_out="$("${ml_env[@]}" "${ml_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1)" || ml_cli_rc=$?
    if [[ $ml_cli_rc -ne 0 || "$ml_cli_out" != *"Uninstall complete."* ||
      ! -f "$ml_login" || -L "$ml_login" || -e "$ml_backup" || -e "$ml_dir/nonexistent_target" ]] ||
      ! cmp -s "$ml_login" "$ml_expected" || [[ "$(sha256sum < "$ml_login")" != "$ml_backup_hash" ]] ||
      [[ -z "$(tail -c 1 -- "$ml_login")" ]]; then
      ml_valid_ok=0
    fi
  fi

  if [[ $ml_valid_ok -eq 1 ]]; then
    pass "uninstall.sh restores $login_state LOGIN_FILE byte-for-byte from a valid backup with an unterminated last line"
  else
    fail "uninstall.sh unterminated valid backup on $login_state LOGIN_FILE (preview_rc=$ml_preview_rc json=$ml_preview_json live_rc=$ml_live_rc live_out=$ml_live_out cli_out=$ml_cli_out)"
  fi
done

# --de followed by another flag is refused instead of taking the flag as the id
for flag_after_de in --help --list-packages --no-packages --no-keyring --no-polkit-rule; do
  : >"$STUB_LOG"
  set +e
  output="$(run_main_with_stubs "$sudo_pw_dir" --de "$flag_after_de" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == "=> Missing argument for --de "*". See $CMD_INSTALL --help" && "$(cat "$STUB_LOG")" != *"sudo -v"* ]]; then
    pass "main --de $flag_after_de names the missing id and exits 1"
  else
    fail "main --de $flag_after_de (status=$status, output=$output)"
  fi
done

# Quit in the desktop menu exits 0 without running any install step
: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=unknown STUB_PROMPT_RC=2 run_main_with_stubs "$sudo_pw_dir" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == *"prompt_de_selection"* && "$log_content" != *"install_packages"* && "$log_content" != *"copy_dotfiles"* && "$log_content" != *"configure_pam"* ]]; then
  pass "main exits 0 with no install step when Quit is chosen"
else
  fail "main Quit (status=$status, log=$log_content, output=$output)"
fi

# A failing menu with no detected desktop names the next step
: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=unknown STUB_PROMPT_RC=1 run_main_with_stubs "$sudo_pw_dir" 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"Pass --de <id>"* ]]; then
  pass "main names --de when the menu fails with no detected desktop"
else
  fail "main menu failure message (status=$status, output=$output)"
fi

# Case 61: install_packages and detect_de cover all nine desktops' package lists and detection pairs
expected_base_pkgs="xorg-server xorg-xinit udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc"
expected_wayland_base_pkgs="udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc"

for wl_pkg_de in plasma gnome budgie; do
  wl_pkg_list="$(list_packages "$wl_pkg_de")"
  if ! grep -Fxq 'xorg-server' <<<"$wl_pkg_list" && ! grep -Fxq 'xorg-xinit' <<<"$wl_pkg_list"; then
    pass "list_packages $wl_pkg_de omits xorg-server and xorg-xinit"
  else
    fail "list_packages $wl_pkg_de unexpectedly included Xorg packages ($wl_pkg_list)"
  fi
done

detect_pair_bin="$TMP_DIR/pacman_detect_pair"
mkdir -p "$detect_pair_bin"
cat >"$detect_pair_bin/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-T" ]]; then
  # Like pacman, name each package that is not there.
  rc=0
  for name in "${@:3}"; do
    [[ "$name" == "${STUB_DETECT_PKG:-}" ]] || { echo "$name"; rc=127; }
  done
  exit $rc
fi
exit 1
EOF
chmod +x "$detect_pair_bin/pacman"

for spec in "${de_pkg_specs[@]}"; do
  IFS='|' read -r de detect_pkg de_pkgs <<<"$spec"
  de_base_pkgs="$expected_base_pkgs"
  case "$de" in
    plasma | gnome | budgie) de_base_pkgs="$expected_wayland_base_pkgs" ;;
  esac

  : >"$STUB_LOG"
  set +e
  output="$(STUB_PACMAN_MISSING="$de_base_pkgs $de_pkgs" install_packages "$de" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  expected_pacman_log="pacman -S --needed --noconfirm $de_base_pkgs $de_pkgs"
  if [[ $status -eq 0 ]] && grep -Fxq -- "$expected_pacman_log" "$STUB_LOG"; then
    pass "install_packages installs base and $de packages"
  else
    fail "install_packages $de (status=$status, log=$log_content, expected=$expected_pacman_log, output=$output)"
  fi

  set +e
  output="$(
    set -e
    export PATH="$detect_pair_bin:$PATH"
    export STUB_DETECT_PKG="$detect_pkg"
    detect_de
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == "$de" ]]; then
    pass "detect_de maps $detect_pkg to $de"
  else
    fail "detect_de $detect_pkg -> $de (status=$status, output=$output)"
  fi
done

# Case 62: --no-keyring skips configure_pam and omits gnome-keyring and kwallet-pam from packages
help_no_keyring_out="$(HOME="$help_home" bash "$REPO_ROOT/install.sh" --help 2>&1)"
if [[ "$help_no_keyring_out" == *"--no-keyring"* ]]; then
  pass "install.sh --help documents --no-keyring"
else
  fail "install.sh --help missing --no-keyring (output=$help_no_keyring_out)"
fi

for spec in "${de_pkg_specs[@]}"; do
  IFS='|' read -r de _ de_pkgs <<<"$spec"
  de_base_pkgs="$expected_base_pkgs"
  case "$de" in
    plasma | gnome | budgie) de_base_pkgs="$expected_wayland_base_pkgs" ;;
  esac
  expected_no_kr_pkgs=()
  for pkg in $de_pkgs; do
    case "$pkg" in
      gnome-keyring | kwallet-pam) ;;
      *) expected_no_kr_pkgs+=("$pkg") ;;
    esac
  done
  expected_no_kr_log="pacman -S --needed --noconfirm $de_base_pkgs ${expected_no_kr_pkgs[*]}"

  : >"$STUB_LOG"
  set +e
  output="$(STUB_PACMAN_MISSING="$de_base_pkgs ${expected_no_kr_pkgs[*]}" install_packages "$de" --no-keyring 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 ]] && grep -Fxq -- "$expected_no_kr_log" "$STUB_LOG" &&
    [[ "$log_content" != *"gnome-keyring"* && "$log_content" != *"kwallet-pam"* ]]; then
    pass "install_packages $de --no-keyring omits keyring packages"
  else
    fail "install_packages $de --no-keyring (status=$status, log=$log_content, expected=$expected_no_kr_log, output=$output)"
  fi
done

for login_case in empty missing no-auth preview missing-preview password-preview fix fix-preview stock autologin override; do
  handover="$TMP_DIR/no-kr-$login_case"
  mkdir -p "$handover/home" "$handover/getty.d"
  : >"$STUB_LOG"
  handover_args=(--de i3 --no-keyring --no-packages)
  problem=empty
  [[ $login_case == missing* ]] || : >"$handover/login"
  case "$login_case" in
    missing*) problem=missing ;;
    no-auth | password-preview)
      echo 'session include system-local-login' >"$handover/login"
      problem="missing an active authentication rule"
      [[ $login_case != password-preview ]] || handover_args+=(--password-login)
      ;;
    fix*)
      mkdir -p "$handover/home/.local/state/lightxdm"
      printf 'de=i3\nno_keyring=1\n' >"$handover/home/.local/state/lightxdm/install-choices"
      handover_args=(--fix --de i3)
      ;;
    stock) write_stock_login "$handover/login" ;;
    override) printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty %%I\n' >"$handover/getty.d/zz-later.conf" ;;
  esac
  if [[ $login_case == @(autologin|password-preview|override) ]]; then
    echo 'ExecStart=-/usr/bin/agetty --autologin testuser %I' >"$handover/getty.d/lightxdm-autologin.conf"
  fi
  [[ $login_case != *preview ]] || handover_args+=(--dry-run)
  status=0
  output="$(env HOME="$handover/home" USER=testuser PATH="$sudo_pw_dir:$dr_bin:$PATH" LOGIN_FILE="$handover/login" \
    DM_STATE_FILE="$handover/state/disabled" AUTOLOGIN_DROPIN_DIR="$handover/getty.d" \
    bash "$REPO_ROOT/install.sh" "${handover_args[@]}" 2>&1)" || status=$?
  log_content="$(cat "$STUB_LOG")"
  if [[ $login_case == stock || $login_case == autologin ]]; then
    if [[ $status -eq 0 && "$log_content" == *"systemctl disable sddm.service"* ]]; then
      pass "--no-keyring allows display manager handover ($login_case)"
      continue
    fi
  elif [[ $status -eq 1 && "$output" == *" $problem"* && "$log_content" != *"systemctl disable"* &&
    ! -e "$handover/state/disabled" ]]; then
    pass "unusable login stops display manager handover ($login_case)"
    continue
  fi
  fail "display manager handover ($login_case) (status=$status, log=$log_content, output=$output)"
done

no_kr_specs=(
  "detected-i3|i3|--no-keyring|i3 xterm dex polkit-gnome|.gpg-agent-gnome"
  "de-lxqt|lxqt|--no-keyring --de lxqt|lxqt xdg-utils lxterminal lxqt-policykit|.gpg-agent-gnome"
  "de-first-xfce|xfce|--de xfce --no-keyring|xfce4 xfce4-session xfce4-terminal polkit-gnome|.gpg-agent-gnome"
)
for spec in "${no_kr_specs[@]}"; do
  IFS='|' read -r label exp_de flag_str exp_de_pkgs exp_gpg_file <<<"$spec"
  read -r -a no_kr_args <<<"$flag_str"
  no_kr_home="$TMP_DIR/home_no_kr_${label}"
  mkdir -p "$no_kr_home"
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent"
  write_stock_login
  stock_kr_hash="$(sha256sum < "$LOGIN_FILE")"
  : >"$STUB_LOG"
  set +e
  output="$(
    export HOME="$no_kr_home"
    export PATH="$sudo_pw_dir:$STUB_BIN:$PATH"
    export STUB_PACMAN_MISSING="$expected_base_pkgs $exp_de_pkgs"
    export USER="testuser"
    unset SUDO_USER
    # shellcheck disable=SC2317,SC2329
    detect_de() { echo "i3"; }
    # shellcheck disable=SC2317,SC2329
    configure_pam() { echo "configure_pam $*" >>"$STUB_LOG"; }
    main "${no_kr_args[@]}" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  expected_kr_pacman="pacman -S --needed --noconfirm $expected_base_pkgs $exp_de_pkgs"
  if [[ $status -eq 0 ]] &&
    [[ "$log_content" != *"configure_pam"* ]] &&
    [[ "$log_content" != *"gnome-keyring"* && "$log_content" != *"kwallet-pam"* ]] &&
    grep -Fxq -- "$expected_kr_pacman" "$STUB_LOG" &&
    grep -Fxq -- "sudo -v" "$STUB_LOG" &&
    grep -Fq -- "systemctl list-unit-files" "$STUB_LOG" &&
    [[ "$(sha256sum < "$LOGIN_FILE")" == "$stock_kr_hash" && ! -e "${LOGIN_FILE}.lightxdm.bak" ]] &&
    [[ -f "$no_kr_home/.bash_profile" && -f "$no_kr_home/.xinitrc" && -f "$no_kr_home/$exp_gpg_file" ]] &&
    [[ "$(sha256sum < "$no_kr_home/.xinitrc")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-$exp_de")" ]] &&
    [[ ! -e "$POLKIT_RULE_DEST" ]]; then
    pass "main $flag_str skips configure_pam, omits keyring packages, and completes remaining setup"
  else
    fail "main $flag_str (status=$status, log=$log_content, output=$output)"
  fi
done

no_kr_custom_dir="$TMP_DIR/no_kr_custom"
mkdir -p "$no_kr_custom_dir"
cp -R "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$no_kr_custom_dir/"
cp "$no_kr_custom_dir/dotfiles/.xinitrc-i3" "$no_kr_custom_dir/dotfiles/.xinitrc-dwm"

# A custom X11 desktop asks pacman whether the X server is only a dependency, and installs nothing.
for combo_spec in \
  "detected|--no-keyring --no-packages|i3" \
  "custom-np-first|--no-packages --no-keyring --de dwm|dwm" \
  "custom-de-first|--de dwm --no-keyring --no-packages|dwm"; do
  IFS='|' read -r combo_label combo_flags combo_de <<<"$combo_spec"
  read -r -a combo_args <<<"$combo_flags"
  combo_home="$TMP_DIR/home_no_kr_combo_${combo_label}"
  mkdir -p "$combo_home"
  rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent"
  write_stock_login
  stock_combo_hash="$(sha256sum < "$LOGIN_FILE")"
  : >"$STUB_LOG"
  set +e
  output="$(
    # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
    SCRIPT_DIR="$no_kr_custom_dir"
    export HOME="$combo_home"
    export PATH="$sudo_pw_dir:$STUB_BIN:$PATH"
    export USER="testuser"
    unset SUDO_USER
    # shellcheck disable=SC2317,SC2329
    detect_de() { echo "i3"; }
    # shellcheck disable=SC2317,SC2329
    configure_pam() { echo "configure_pam $*" >>"$STUB_LOG"; }
    main "${combo_args[@]}" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 ]] &&
    [[ "$log_content" != *"configure_pam"* && "${log_content/"pacman -Qdq -- xorg-server"/}" != *"pacman"* ]] &&
    [[ "$log_content" != *"gnome-keyring"* && "$log_content" != *"kwallet-pam"* ]] &&
    grep -Fxq -- "sudo -v" "$STUB_LOG" &&
    grep -Fq -- "systemctl list-unit-files" "$STUB_LOG" &&
    [[ "$(sha256sum < "$LOGIN_FILE")" == "$stock_combo_hash" && ! -e "${LOGIN_FILE}.lightxdm.bak" ]] &&
    [[ -f "$combo_home/.bash_profile" && -f "$combo_home/.xinitrc" ]] &&
    [[ "$(sha256sum < "$combo_home/.xinitrc")" == "$(sha256sum < "$no_kr_custom_dir/dotfiles/.xinitrc-$combo_de")" ]] &&
    [[ ! -e "$POLKIT_RULE_DEST" ]]; then
    pass "main $combo_flags skips packages and configure_pam while configuring $combo_de"
  else
    fail "main $combo_flags (status=$status, log=$log_content, output=$output)"
  fi
done

: >"$STUB_LOG"
set +e
output="$(
  # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
  SCRIPT_DIR="$no_kr_custom_dir"
  run_main_with_stubs "$sudo_pw_dir" --no-keyring --de dwm 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && "$(<"$STUB_LOG")" == *"copy_dotfiles dwm"* && "$(<"$STUB_LOG")" != *"install_packages"* ]]; then
  pass "main --no-keyring --de dwm implies --no-packages for custom sessions"
else
  fail "main --no-keyring --de dwm without --no-packages (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
fi

# A custom id without a template points at --init-template
: >"$STUB_LOG"
set +e
output="$(run_main_with_stubs "$sudo_pw_dir" --no-packages --de notemplate 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"--init-template --de notemplate"* && ! -s "$STUB_LOG" ]]; then
  pass "main suggests --init-template for a custom id without a template"
else
  fail "main custom id without template (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
fi

# Case 63: a failing pacman run stops main before dotfiles, PAM, Polkit, or display managers
for fail_pkg_flag in "" "--no-keyring"; do
  fail_pkg_args=(--de i3)
  if [[ -n "$fail_pkg_flag" ]]; then
    fail_pkg_args+=("$fail_pkg_flag")
  fi
  fail_pkg_home="$TMP_DIR/home_fail_pkg${fail_pkg_flag:+_no_kr}"
  mkdir -p "$fail_pkg_home"
  : >"$STUB_LOG"
  set +e
  # shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
  output="$(
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$fail_pkg_home" \
      PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
      STUB_PACMAN_EXIT=1 STUB_PACMAN_MISSING=i3 \
      USER="testuser" \
      bash -c '
        source "$1/install.sh"
        copy_dotfiles() { echo "copy_dotfiles $*" >>"$STUB_LOG"; }
        configure_pam() { echo "configure_pam $*" >>"$STUB_LOG"; }
        disable_display_managers() { echo "disable_display_managers" >>"$STUB_LOG"; }
        shift
        main "$@"
      ' bash "$REPO_ROOT" "${fail_pkg_args[@]}" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -ne 0 ]] &&
    grep -Fxq -- "sudo -v" "$STUB_LOG" &&
    grep -Fq -- "pacman -S --needed --noconfirm" "$STUB_LOG" &&
    [[ "$log_content" != *"copy_dotfiles"* ]] &&
    [[ "$log_content" != *"configure_pam"* ]] &&
    [[ "$log_content" != *"disable_display_managers"* ]] &&
    [[ "$output" == *"$recovery_hint"* && "$output" != *"lightXDM install complete!"* ]] &&
    grep -Fxq '=> Install stopped during install_packages; already done: none' <<<"$output"; then
    pass "main ${fail_pkg_args[*]} stops on pacman failure before dotfiles, PAM, Polkit, or display managers"
  else
    fail "main ${fail_pkg_args[*]} on pacman failure (status=$status, log=$log_content, output=$output)"
  fi
done

# Case 64: --no-polkit-rule is accepted as a no-op with a note and neither it nor a plain install creates a Polkit rule
help_no_polkit_out="$(HOME="$help_home" bash "$REPO_ROOT/install.sh" --help 2>&1)"
if [[ "$help_no_polkit_out" != *"--no-polkit-rule"* && "$help_no_polkit_out" != *"Polkit rule"* ]]; then
  pass "install.sh --help omits --no-polkit-rule and Polkit rule installation"
else
  fail "install.sh --help still mentions Polkit rule (output=$help_no_polkit_out)"
fi

for default_polkit_spec in \
  "default||Auto-unlock is set" \
  "de-lxqt|--de lxqt|Auto-unlock is set" \
  "no-packages|--no-packages|Auto-unlock is set" \
  "no-keyring|--no-keyring|Keyring setup skipped"; do
  IFS='|' read -r dp_label dp_flags dp_summary <<<"$default_polkit_spec"
  dp_args=()
  if [[ -n "$dp_flags" ]]; then
    read -r -a dp_args <<<"$dp_flags"
  fi
  rm -f "$POLKIT_RULE_DEST"
  : >"$STUB_LOG"
  set +e
  output="$(USER=testuser run_main_with_stubs "$bash_stub_dir:$sudo_pw_dir" "${dp_args[@]}" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && ! -e "$POLKIT_RULE_DEST" ]] &&
    ! grep -Fxq -- "install_polkit_rule" "$STUB_LOG" &&
    [[ "$output" != *"--no-polkit-rule"* && "$output" != *"Polkit"* && "$output" == *"- $dp_summary"* ]]; then
    pass "main ${dp_flags:-<default>} creates no Polkit rule and reports '$dp_summary'"
  else
    fail "main ${dp_label} Polkit default (status=$status, log=$log_content, output=$output)"
  fi
done

for skip_polkit_spec in \
  "alone|--no-polkit-rule|i3|1|1|Auto-unlock is set" \
  "with-de|--no-polkit-rule --de lxqt|lxqt|1|1|Auto-unlock is set" \
  "de-first|--de xfce --no-polkit-rule|xfce|1|1|Auto-unlock is set" \
  "no-packages|--no-packages --no-polkit-rule|i3|0|1|Auto-unlock is set" \
  "no-keyring|--no-keyring --no-polkit-rule|i3|1|0|Keyring setup skipped" \
  "no-pkg-no-kr|--no-packages --no-keyring --de i3 --no-polkit-rule|i3|0|0|Keyring setup skipped" \
  "all-flags|--de dwm --no-polkit-rule --no-keyring --no-packages|dwm|0|0|Keyring setup skipped"; do
  IFS='|' read -r sp_label sp_flags sp_de sp_expect_pkg sp_expect_pam sp_summary <<<"$skip_polkit_spec"
  read -r -a sp_args <<<"$sp_flags"
  rm -f "$POLKIT_RULE_DEST"
  : >"$STUB_LOG"
  set +e
  output="$(
    # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
    SCRIPT_DIR="$no_kr_custom_dir"
    USER=testuser run_main_with_stubs "$bash_stub_dir:$sudo_pw_dir" "${sp_args[@]}" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  pkg_ok=0
  if [[ $sp_expect_pkg -eq 1 && "$log_content" == *"install_packages $sp_de"* ]] ||
    [[ $sp_expect_pkg -eq 0 && "$log_content" != *"install_packages"* ]]; then
    pkg_ok=1
  fi
  pam_ok=0
  if [[ $sp_expect_pam -eq 1 && "$log_content" == *"configure_pam $sp_de"* ]] ||
    [[ $sp_expect_pam -eq 0 && "$log_content" != *"configure_pam"* ]]; then
    pam_ok=1
  fi
  if [[ $status -eq 0 && $pkg_ok -eq 1 && $pam_ok -eq 1 && ! -e "$POLKIT_RULE_DEST" ]] &&
    ! grep -Fxq -- "install_polkit_rule" "$STUB_LOG" &&
    grep -Fxq -- "copy_dotfiles $sp_de" "$STUB_LOG" &&
    grep -Fxq -- "disable_display_managers" "$STUB_LOG" &&
    [[ "$output" == *"--no-polkit-rule is no longer needed: lightXDM does not install a Polkit rule."* ]] &&
    [[ "$output" == *"- $sp_summary"* && "$output" != *"Polkit rules are set"* ]]; then
    pass "main $sp_flags prints the --no-polkit-rule note, creates no rule file, and reports '$sp_summary'"
  else
    fail "main $sp_label ($sp_flags, status=$status, log=$log_content, output=$output)"
  fi
done

: >"$STUB_LOG"
set +e
out_zsh_nopolkit="$(USER=testuser run_main_with_stubs "$zsh_stub_dir:$sudo_pw_dir" --no-packages --no-polkit-rule --de i3 2>&1)"
st_zsh_nopolkit=$?
set -e
if [[ $st_zsh_nopolkit -eq 0 ]] &&
  ! grep -Fxq -- "install_polkit_rule" "$STUB_LOG" &&
  [[ "$out_zsh_nopolkit" == *"--no-polkit-rule is no longer needed"* &&
    "$out_zsh_nopolkit" == *"- Auto-unlock is set"* && "$out_zsh_nopolkit" != *"Polkit rule skipped"* &&
    "$out_zsh_nopolkit" != *"Polkit rules are set"* ]]; then
  pass "main --no-polkit-rule prints the note and closing summary for non-bash login shells too"
else
  fail "main --no-polkit-rule non-bash summary (status=$st_zsh_nopolkit, output=$out_zsh_nopolkit)"
fi

: >"$STUB_LOG"
set +e
output="$(
  # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
  SCRIPT_DIR="$no_kr_custom_dir"
  run_main_with_stubs "$sudo_pw_dir" --no-polkit-rule --de dwm 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && "$(cat "$STUB_LOG")" == *$'\ncopy_dotfiles dwm\n'* &&
  "$(cat "$STUB_LOG")" != *install_packages* ]]; then
  pass "main --no-polkit-rule --de dwm implies --no-packages for custom sessions"
else
  fail "main --no-polkit-rule --de dwm without --no-packages (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
fi

no_polkit_fs_home="$TMP_DIR/home_no_polkit_fs"
mkdir -p "$no_polkit_fs_home"
rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent" "${POLKIT_RULE_DEST}.lightxdm-edited"
write_stock_login
: >"$STUB_LOG"
set +e
output="$(
  export HOME="$no_polkit_fs_home"
  export PATH="$sudo_pw_dir:$STUB_BIN:$PATH"
  export USER="testuser"
  unset SUDO_USER
  main --no-packages --no-polkit-rule --de i3 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && "$output" == *"--no-polkit-rule is no longer needed"* &&
  ! -e "$POLKIT_RULE_DEST" && ! -L "$POLKIT_RULE_DEST" &&
  ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" && ! -e "${POLKIT_RULE_DEST}.lightxdm.absent" ]]; then
  pass "main --no-polkit-rule creates no Polkit rule or marker when none existed"
else
  fail "main --no-polkit-rule on absent Polkit rule (status=$status, output=$output)"
fi

set +e
output="$(
  export HOME="$no_polkit_fs_home"
  export PATH="$sudo_pw_dir:$STUB_BIN:$PATH"
  export USER="testuser"
  unset SUDO_USER
  main --no-packages --de i3 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && ! -e "$POLKIT_RULE_DEST" && ! -L "$POLKIT_RULE_DEST" &&
  ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" && ! -e "${POLKIT_RULE_DEST}.lightxdm.absent" ]]; then
  pass "main without --no-polkit-rule also creates no Polkit rule or marker"
else
  fail "main default creates no Polkit rule (status=$status, output=$output)"
fi

printf '// custom user polkit policy\n' >"$POLKIT_RULE_DEST"
custom_polkit_hash="$(sha256sum < "$POLKIT_RULE_DEST")"
set +e
output="$(
  # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
  SCRIPT_DIR="$no_kr_custom_dir"
  export HOME="$no_polkit_fs_home"
  export PATH="$sudo_pw_dir:$STUB_BIN:$PATH"
  export USER="testuser"
  unset SUDO_USER
  main --no-packages --no-keyring --no-polkit-rule --de dwm 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && -f "$POLKIT_RULE_DEST" &&
  "$(sha256sum < "$POLKIT_RULE_DEST")" == "$custom_polkit_hash" &&
  ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" && ! -e "${POLKIT_RULE_DEST}.lightxdm.absent" &&
  ! -e "${POLKIT_RULE_DEST}.lightxdm-edited" ]]; then
  pass "main --no-polkit-rule leaves an existing Polkit rule untouched without backups"
else
  fail "main --no-polkit-rule with existing Polkit rule (status=$status, output=$output)"
fi

set +e
output="$(
  export HOME="$no_polkit_fs_home"
  export PATH="$sudo_pw_dir:$STUB_BIN:$PATH"
  export USER="testuser"
  unset SUDO_USER
  main --no-packages --de i3 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && -f "$POLKIT_RULE_DEST" &&
  "$(sha256sum < "$POLKIT_RULE_DEST")" == "$custom_polkit_hash" &&
  ! -e "${POLKIT_RULE_DEST}.lightxdm.bak" && ! -e "${POLKIT_RULE_DEST}.lightxdm.absent" &&
  ! -e "${POLKIT_RULE_DEST}.lightxdm-edited" ]]; then
  pass "main without --no-polkit-rule also leaves an existing Polkit rule untouched"
else
  fail "main default with existing Polkit rule (status=$status, output=$output)"
fi
rm -f "$POLKIT_RULE_DEST"

# Case 65: a failing dotfile backup or edit-save copy stops copy_dotfiles before overwriting ~/.bash_profile
fail_cp_home="$TMP_DIR/home_fail_cp"
fail_cp_bin="$TMP_DIR/bin_fail_cp"
mkdir -p "$fail_cp_home" "$fail_cp_bin"
printf '# user custom bash_profile\nexport EDITOR=vim\n' >"$fail_cp_home/.bash_profile"
fail_cp_hash="$(sha256sum < "$fail_cp_home/.bash_profile")"
# A copy that dies part-way (disk full, quota): the first half of the source reaches the destination.
cat >"$fail_cp_bin/cp" <<'EOF'
#!/usr/bin/env bash
src="${*: -2:1}" dst="${*: -1}"
head -c "$(($(wc -c <"$src") / 2))" -- "$src" >"$dst" || exit 1
if [[ "$src" == "${LOGIN_FILE:-}" && "${dst%/*}" == "${src%/*}" &&
  ! -e "${src}.lightxdm.bak" && ! -L "${src}.lightxdm.bak" ]]; then
  echo "Partial PAM copy is still staged" >&2
fi
exit 1
EOF
chmod +x "$fail_cp_bin/cp"
set +e
# shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$fail_cp_home" \
    PATH="$fail_cp_bin:$sudo_pw_dir:$STUB_BIN:$PATH" \
    USER="testuser" \
    bash -c '
      source "$1/install.sh"
      check_root() { :; }
      install_packages() { :; }
      configure_pam() { :; }
      disable_display_managers() { :; }
      main --de i3
    ' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == *"$recovery_hint"* && "$output" != *"lightXDM install complete!"* ]] &&
  grep -Fxq '=> Install stopped during copy_dotfiles; already done: install_packages' <<<"$output" &&
  [[ -f "$fail_cp_home/.bash_profile" && ! -L "$fail_cp_home/.bash_profile" ]] &&
  [[ "$(sha256sum < "$fail_cp_home/.bash_profile")" == "$fail_cp_hash" ]] &&
  [[ ! -e "$fail_cp_home/.bash_profile.lightxdm.bak" && ! -L "$fail_cp_home/.bash_profile.lightxdm.bak" ]] &&
  [[ ! -e "$fail_cp_home/.bash_profile.lightxdm.absent" && ! -e "$fail_cp_home/.bash_profile.lightxdm-edited" ]] &&
  [[ ! -e "$fail_cp_home/.gpg-agent-gnome" && ! -e "$fail_cp_home/.xinitrc" ]]; then
  pass "copy_dotfiles aborts on failed backup without overwriting ~/.bash_profile"
else
  fail "copy_dotfiles on failed backup (status=$status, output=$output)"
fi

# The rerun with a working cp backs up the intact original, not a leftover of the failed copy.
set +e
# shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$fail_cp_home" \
    PATH="$STUB_BIN:$PATH" \
    USER="testuser" \
    bash -c '
      source "$1/install.sh"
      copy_dotfiles "i3"
    ' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && -f "$fail_cp_home/.bash_profile.lightxdm.bak" && ! -L "$fail_cp_home/.bash_profile.lightxdm.bak" ]] &&
  [[ "$(sha256sum < "$fail_cp_home/.bash_profile.lightxdm.bak")" == "$fail_cp_hash" ]] &&
  [[ ! -e "$fail_cp_home/.bash_profile.lightxdm-edited" && ! -L "$fail_cp_home/.bash_profile.lightxdm-edited" ]]; then
  pass "copy_dotfiles rerun after a failed backup backs up the intact ~/.bash_profile byte for byte"
else
  fail "copy_dotfiles rerun after failed backup (status=$status, output=$output)"
fi

fail_cp_edit_home="$TMP_DIR/home_fail_cp_edited"
mkdir -p "$fail_cp_edit_home"
printf '# original skel bash_profile\n' >"$fail_cp_edit_home/.bash_profile.lightxdm.bak"
fail_cp_bak_hash="$(sha256sum < "$fail_cp_edit_home/.bash_profile.lightxdm.bak")"
printf '# post-install user edit\nexport EDITOR=nvim\n' >"$fail_cp_edit_home/.bash_profile"
fail_cp_edit_hash="$(sha256sum < "$fail_cp_edit_home/.bash_profile")"
set +e
# shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$fail_cp_edit_home" \
    PATH="$fail_cp_bin:$STUB_BIN:$PATH" \
    USER="testuser" \
    bash -c '
      source "$1/install.sh"
      copy_dotfiles "i3"
    ' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
if [[ $status -ne 0 ]] &&
  [[ -f "$fail_cp_edit_home/.bash_profile" && ! -L "$fail_cp_edit_home/.bash_profile" ]] &&
  [[ "$(sha256sum < "$fail_cp_edit_home/.bash_profile")" == "$fail_cp_edit_hash" ]] &&
  [[ -f "$fail_cp_edit_home/.bash_profile.lightxdm.bak" && ! -L "$fail_cp_edit_home/.bash_profile.lightxdm.bak" ]] &&
  [[ "$(sha256sum < "$fail_cp_edit_home/.bash_profile.lightxdm.bak")" == "$fail_cp_bak_hash" ]] &&
  [[ ! -e "$fail_cp_edit_home/.bash_profile.lightxdm.absent" && ! -L "$fail_cp_edit_home/.bash_profile.lightxdm.absent" ]] &&
  [[ ! -e "$fail_cp_edit_home/.bash_profile.lightxdm-edited" && ! -L "$fail_cp_edit_home/.bash_profile.lightxdm-edited" ]] &&
  [[ ! -e "$fail_cp_edit_home/.gpg-agent-gnome" && ! -e "$fail_cp_edit_home/.xinitrc" ]]; then
  pass "copy_dotfiles aborts on failed edit save without overwriting ~/.bash_profile"
else
  fail "copy_dotfiles on failed edit save (status=$status, output=$output)"
fi

# An explicit install of a Wayland desktop drops the pending update of ~/.xinitrc, which starts no session any more, and
# leaves ~/.xinitrc itself alone. A preview and --update keep the file; one that cannot be removed is a warning.
wl_drop_home="$TMP_DIR/wl_drop_home"
wl_drop_new="$wl_drop_home/.xinitrc.lightxdm-new"
wl_drop_report=""
mkdir -p "$wl_drop_home"
wl_drop_run() {
  # shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
  env -u SHELLOPTS -u SUDO_USER -u XDG_STATE_HOME -u XDG_CONFIG_HOME HOME="$wl_drop_home" PATH="$STUB_BIN:$PATH" USER=testuser \
    bash -c 'source "$1/install.sh"; UPDATE_RUN="$2"; copy_dotfiles "$3" "$4"' bash "$REPO_ROOT" "$1" "$2" "${3:-0}" 2>&1
}
output="$(wl_drop_run 0 xfce)" || wl_drop_report+=" [xfce install: $output]"
printf '# my xinitrc edit\n' >>"$wl_drop_home/.xinitrc"
cp -- "$wl_drop_home/.xinitrc" "$TMP_DIR/wl_drop_xinitrc"
install -m755 "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$wl_drop_new"
output="$(wl_drop_run 0 plasma 1)" || wl_drop_report+=" [preview: $output]"
[[ -f "$wl_drop_new" && ! -e "$wl_drop_home/.wayland-session" ]] || wl_drop_report+=" [preview changed the home: $(ls -A "$wl_drop_home")]"
output="$(wl_drop_run 0 plasma)" || wl_drop_report+=" [plasma install: $output]"
[[ ! -e "$wl_drop_new" && -x "$wl_drop_home/.wayland-session" ]] || wl_drop_report+=" [plasma install: files=$(ls -A "$wl_drop_home") output=$output]"
output="$(env -u SUDO_USER -u XDG_STATE_HOME HOME="$wl_drop_home" PATH="$STUB_BIN:$PATH" bash "$REPO_ROOT/install.sh" --dotfile-updates diff 2>&1)" ||
  wl_drop_report+=" [--dotfile-updates diff failed]"
[[ "$output" == *"No pending *.lightxdm-new dotfile updates found."* ]] || wl_drop_report+=" [--dotfile-updates diff: $output]"
install -m755 "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$wl_drop_new"
output="$(wl_drop_run 1 plasma)" || wl_drop_report+=" [--update: $output]"
[[ -f "$wl_drop_new" ]] || wl_drop_report+=" [--update dropped the file: $output]"
rm -f -- "$wl_drop_new"
mkdir -- "$wl_drop_new"
output="$(wl_drop_run 0 plasma)" || wl_drop_report+=" [install over a file that stays: $output]"
[[ "$output" == *"=> WARNING: could not remove $wl_drop_new; remove it by hand."* ]] || wl_drop_report+=" [no warning: $output]"
rmdir -- "$wl_drop_new"
cmp -s -- "$wl_drop_home/.xinitrc" "$TMP_DIR/wl_drop_xinitrc" || wl_drop_report+=" [~/.xinitrc changed]"
if [[ -z "$wl_drop_report" ]]; then
  pass "an explicit install of a Wayland desktop drops the pending update of ~/.xinitrc; a preview and --update keep it"
else
  fail "pending update of ~/.xinitrc and a Wayland desktop:$wl_drop_report"
fi

# A switch of the desktop saves the other session's waiting file first when it holds the user's own text.
wl_drop_report=""
for wl_drop_case in ".xinitrc plasma" ".wayland-session xfce"; do
  wl_drop_new="$wl_drop_home/${wl_drop_case% *}.lightxdm-new"
  printf '# my merge\n' >"$wl_drop_new"
  output="$(wl_drop_run 0 "${wl_drop_case#* }" 1)" || wl_drop_report+=" [$wl_drop_case preview: $output]"
  if [[ "$(grep -Fxc -- "Save edited $wl_drop_new to $wl_drop_new.lightxdm-edited" <<<"$output")" != 1 || ! -e "$wl_drop_new" ||
    -e "$wl_drop_new.lightxdm-edited" ]]; then
    wl_drop_report+=" [$wl_drop_case preview: files=$(ls -A "$wl_drop_home") output=$output]"
  fi
  output="$(wl_drop_run 0 "${wl_drop_case#* }")" || wl_drop_report+=" [$wl_drop_case install: $output]"
  if [[ -e "$wl_drop_new" || "$(cat "$wl_drop_new.lightxdm-edited" 2>&1)" != '# my merge' ]]; then
    wl_drop_report+=" [$wl_drop_case install: files=$(ls -A "$wl_drop_home") output=$output]"
  fi
done
if [[ -z "$wl_drop_report" ]]; then
  pass "an install that switches the desktop saves the user's own text in the other session's waiting file, and its preview names the copy"
else
  fail "own text in the other session's waiting file:$wl_drop_report"
fi

# A persistently masked TTY1 getty must be unmasked before enabling autologin.
if [[ $EUID -eq 0 ]]; then
  masked_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  masked_runner=(unshare -r bash)
else
  masked_runner=()
fi
if [[ ${#masked_runner[@]} -eq 0 ]]; then
  skip "enable-autologin.sh masked getty handling (unshare -r unavailable)"
else
  masked_bin="$TMP_DIR/masked_getty_bin"
  mkdir -p "$masked_bin"
  cat >"$masked_bin/getent" <<'EOF'
#!/usr/bin/env bash
echo 'testuser:x:1000:1000::/home/testuser:/bin/bash'
EOF
  cat >"$masked_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == 'is-enabled getty@tty1.service' ]]; then
  echo "$GETTY_STATE"
  # Like the real systemctl, report masked/disabled states with a failing exit status.
  case "$GETTY_STATE" in
    masked | masked-runtime | disabled) exit 1 ;;
  esac
else
  echo "$*" >>"$GETTY_LOG"
fi
EOF
  chmod +x "$masked_bin/getent" "$masked_bin/systemctl"
  for getty_state in masked disabled masked-runtime enabled; do
    masked_dir="$TMP_DIR/getty_state_$getty_state"
    mkdir -p "$masked_dir"
    : >"$masked_dir/log"
    set +e
    output="$(env PATH="$masked_bin:$PATH" GETTY_STATE="$getty_state" GETTY_LOG="$masked_dir/log" OVERRIDE_DIR="$masked_dir/getty.d" SYSTEMD_RUN_DIR="$masked_dir/run" LOGIN_FILE="$masked_dir/login" "${masked_runner[@]}" "$REPO_ROOT/enable-autologin.sh" testuser 2>&1)"
    status=$?
    set -e
    if [[ "$getty_state" == masked ]]; then
      if [[ $status -eq 1 && "$output" == *"systemctl unmask getty@tty1.service"* && ! -e "$masked_dir/getty.d" && ! -s "$masked_dir/log" ]]; then
        pass "enable-autologin.sh refuses a masked getty without changes"
      else
        fail "enable-autologin.sh masked getty (status=$status, output=$output)"
      fi
    elif [[ "$getty_state" == disabled ]]; then
      if [[ $status -eq 1 && "$output" == *"getty@tty1.service is disabled"* && "$output" == *"systemctl enable getty@tty1.service"* && ! -e "$masked_dir/getty.d" && ! -s "$masked_dir/log" ]]; then
        pass "enable-autologin.sh refuses a disabled getty without changes"
      else
        fail "enable-autologin.sh disabled getty (status=$status, output=$output)"
      fi
    elif [[ $status -eq 0 && -f "$masked_dir/getty.d/lightxdm-autologin.conf" && "$(cat "$masked_dir/log")" == daemon-reload && "$output" == *"Autologin enabled for user testuser"* ]]; then
      pass "enable-autologin.sh enables autologin with getty $getty_state"
    else
      fail "enable-autologin.sh getty $getty_state (status=$status, output=$output)"
    fi
  done

  homectl_bin="$TMP_DIR/homectl_stub_bin"
  mkdir -p "$homectl_bin"
  cat >"$homectl_bin/homectl" <<'EOF'
#!/usr/bin/env bash
if [[ "${HOMECTL_FAIL:-0}" -eq 1 ]]; then
  exit 1
fi
if [[ "$*" == *"inspect"* ]]; then
  echo "User testuser (1000)"
  exit 0
fi
exit 1
EOF
  chmod +x "$homectl_bin/homectl"

  homed_dir="$TMP_DIR/getty_homed_account"
  mkdir -p "$homed_dir"
  : >"$homed_dir/log"
  set +e
  output="$(env PATH="$homectl_bin:$masked_bin:$PATH" GETTY_STATE="enabled" GETTY_LOG="$homed_dir/log" OVERRIDE_DIR="$homed_dir/getty.d" SYSTEMD_RUN_DIR="$homed_dir/run" LOGIN_FILE="$homed_dir/login" "${masked_runner[@]}" "$REPO_ROOT/enable-autologin.sh" testuser 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"systemd-homed"* && "$output" == *"may not unlock with passwordless autologin"* && -f "$homed_dir/getty.d/lightxdm-autologin.conf" && "$output" == *"Autologin enabled for user testuser"* ]]; then
    pass "enable-autologin.sh warns for homed account and writes drop-in"
  else
    fail "enable-autologin.sh homed account (status=$status, output=$output)"
  fi

  unhomed_dir="$TMP_DIR/getty_unhomed_account"
  mkdir -p "$unhomed_dir"
  : >"$unhomed_dir/log"
  set +e
  output="$(env PATH="$homectl_bin:$masked_bin:$PATH" HOMECTL_FAIL=1 GETTY_STATE="enabled" GETTY_LOG="$unhomed_dir/log" OVERRIDE_DIR="$unhomed_dir/getty.d" SYSTEMD_RUN_DIR="$unhomed_dir/run" LOGIN_FILE="$unhomed_dir/login" "${masked_runner[@]}" "$REPO_ROOT/enable-autologin.sh" testuser 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" != *"systemd-homed"* && -f "$unhomed_dir/getty.d/lightxdm-autologin.conf" && "$output" == *"Autologin enabled for user testuser"* ]]; then
    pass "enable-autologin.sh does not warn for non-homed account (homectl fails) and writes drop-in"
  else
    fail "enable-autologin.sh non-homed account (status=$status, output=$output)"
  fi
fi

# Case 66: reload failures are tolerated only when systemd is not running
if [[ $EUID -eq 0 ]]; then
  reload_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  reload_runner=(unshare -r bash)
else
  reload_runner=()
fi
if [[ ${#reload_runner[@]} -eq 0 ]]; then
  skip "daemon-reload failure handling (unshare -r unavailable)"
else
  reload_bin="$TMP_DIR/reload_bin"
  mkdir -p "$reload_bin"
  cat >"$reload_bin/getent" <<'EOF'
#!/usr/bin/env bash
echo 'testuser:x:1000:1000::/home/testuser:/bin/bash'
EOF
  chmod +x "$reload_bin/getent"
  for systemd_state in missing running; do
    reload_dir="$TMP_DIR/reload_$systemd_state"
    mkdir -p "$reload_dir/home" "$reload_dir/getty.d" "$reload_dir/state"
    if [[ "$systemd_state" == running ]]; then
      mkdir -p "$reload_dir/run"
    fi
    printf 'auth optional pam_gnome_keyring.so\n' >"$reload_dir/login"
    reload_autologin=(env PATH="$reload_bin:$PATH" SYSTEMD_RUN_DIR="$reload_dir/run"
      OVERRIDE_DIR="$reload_dir/getty.d" LOGIN_FILE="$reload_dir/login"
      "${reload_runner[@]}" "$REPO_ROOT/enable-autologin.sh")
    for autologin_action in testuser --disable; do
      printf '[Service]\n' >"$reload_dir/getty.d/lightxdm-autologin.conf"
      : >"$STUB_LOG"
      set +e
      output="$(STUB_SYSTEMCTL_FAIL_RELOAD=1 "${reload_autologin[@]}" "$autologin_action" 2>&1)"
      status=$?
      set -e
      log_content="$(cat "$STUB_LOG")"
      expected_log="systemctl daemon-reload"
      autologin_state_ok=0
      if [[ "$autologin_action" == testuser ]]; then
        completion_message="Autologin enabled for user testuser"
        if [[ "$systemd_state" == running ]]; then
          expected_log+=$'\nsystemctl daemon-reload'
          if [[ "$(<"$reload_dir/getty.d/lightxdm-autologin.conf")" == '[Service]' ]]; then
            autologin_state_ok=1
          fi
        elif grep -Fq -- '--autologin testuser ' "$reload_dir/getty.d/lightxdm-autologin.conf"; then
          autologin_state_ok=1
        fi
      else
        completion_message="Autologin disabled."
        if [[ ! -e "$reload_dir/getty.d/lightxdm-autologin.conf" ]]; then
          autologin_state_ok=1
        fi
      fi
      if [[ $autologin_state_ok -eq 1 && "$log_content" == "$expected_log" ]] &&
        { { [[ "$systemd_state" == missing && $status -eq 0 && "$output" == *"$completion_message"* ]] &&
            [[ "$autologin_action" == --disable || "$output" == *"Warning: PAM keyring unlock"* ]]; } ||
          [[ "$systemd_state" == running && $status -ne 0 && "$output" != *"$completion_message"* && "$output" != *"Warning: PAM keyring unlock"* ]]; }; then
        pass "enable-autologin.sh $autologin_action handles reload failure with systemd $systemd_state"
      else
        fail "enable-autologin.sh reload failure (action=$autologin_action, systemd=$systemd_state, status=$status, output=$output, log=$log_content)"
      fi

      if [[ "$autologin_action" == --disable && "$systemd_state" == running ]]; then
        for reload_fails in 1 0; do
          : >"$STUB_LOG"
          retry_failed=0
          output="$(STUB_SYSTEMCTL_FAIL_RELOAD="$reload_fails" "${reload_autologin[@]}" --disable 2>&1)" || retry_failed=1
          log_content="$(cat "$STUB_LOG")"
          if [[ $retry_failed -eq $reload_fails && "$log_content" == "systemctl daemon-reload" ]]; then
            pass "enable-autologin.sh --disable retries the reload after removal (reload failure=$reload_fails)"
          else
            fail "enable-autologin.sh --disable retry (reload failure=$reload_fails, retry failure=$retry_failed, output=$output, log=$log_content)"
          fi
        done
      fi
    done

    printf '[Service]\n' >"$reload_dir/getty.d/lightxdm-autologin.conf"
    cp "$POLKIT_RULE_SRC" "$reload_dir/polkit"
    printf '// original rule\n' >"$reload_dir/polkit.lightxdm.bak"
    cp "$REPO_ROOT/dotfiles/.bash_profile" "$reload_dir/home/.bash_profile"
    printf '# original profile\n' >"$reload_dir/home/.bash_profile.lightxdm.bak"
    printf 'sddm.service\n' >"$reload_dir/state/disabled-display-managers"
    : >"$STUB_LOG"
    set +e
    output="$(env STUB_SYSTEMCTL_FAIL_RELOAD=1 SYSTEMD_RUN_DIR="$reload_dir/run" TARGET_HOME="$reload_dir/home" LOGIN_FILE="$reload_dir/login" OVERRIDE_DIR="$reload_dir/getty.d" POLKIT_RULE="$reload_dir/polkit" DM_STATE_FILE="$reload_dir/state/disabled-display-managers" "${reload_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    log_content="$(cat "$STUB_LOG")"
    if [[ ! -e "$reload_dir/getty.d/lightxdm-autologin.conf" && "$log_content" == *"systemctl daemon-reload"* ]] &&
      { [[ "$systemd_state" == missing && $status -eq 0 && "$output" == *"Uninstall complete."* &&
           "$(cat "$reload_dir/polkit")" == '// original rule' &&
           "$(cat "$reload_dir/home/.bash_profile")" == '# original profile' &&
           ! -e "$reload_dir/polkit.lightxdm.bak" && ! -e "$reload_dir/home/.bash_profile.lightxdm.bak" &&
           ! -e "$reload_dir/state/disabled-display-managers" && "$log_content" == *"systemctl enable sddm.service"* ]] ||
        [[ "$systemd_state" == running && $status -ne 0 && "$output" != *"Uninstall complete."* &&
           -f "$reload_dir/polkit.lightxdm.bak" && -f "$reload_dir/home/.bash_profile.lightxdm.bak" &&
           -f "$reload_dir/state/disabled-display-managers" && "$log_content" != *"systemctl enable"* ]]; }; then
      pass "uninstall.sh handles reload failure with systemd $systemd_state"
    else
      fail "uninstall.sh reload failure (systemd=$systemd_state, status=$status, output=$output, log=$log_content)"
    fi
  done
fi

# Case 67: a failing backup copy stops configure_pam before modifying LOGIN_FILE
fail_sys_cp_dir="$TMP_DIR/sys_fail_cp"
mkdir -p "$fail_sys_cp_dir"
fail_pam_login="$fail_sys_cp_dir/login"
# The user's own keyring line sits in the half that Case 65's cp stub never writes.
printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\nauth       [default=ignore]   pam_gnome_keyring.so\n' >"$fail_pam_login"
chmod 640 -- "$fail_pam_login"
touch -t 200001010000 -- "$fail_pam_login"
fail_pam_hash="$(sha256sum < "$fail_pam_login")"
fail_pam_attrs="$(stat -c '%u %g %a %y' -- "$fail_pam_login")"
set +e
# shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    LOGIN_FILE="$fail_pam_login" \
    PATH="$fail_cp_bin:$STUB_BIN:$PATH" \
    bash -c '
      source "$1/install.sh"
      configure_pam "i3"
    ' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
if [[ $status -ne 0 && "$output" == *"Partial PAM copy is still staged"* ]] &&
  [[ -f "$fail_pam_login" && ! -L "$fail_pam_login" ]] &&
  [[ "$(sha256sum < "$fail_pam_login")" == "$fail_pam_hash" ]] &&
  [[ ! -e "${fail_pam_login}.lightxdm.bak" && ! -L "${fail_pam_login}.lightxdm.bak" ]]; then
  pass "configure_pam keeps a partial backup off the final path and leaves LOGIN_FILE intact"
else
  fail "configure_pam on failed backup (status=$status, output=$output)"
fi

# The rerun with a working cp backs up the intact original, not a leftover of the failed copy.
set +e
# shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    LOGIN_FILE="$fail_pam_login" \
    PATH="$STUB_BIN:$PATH" \
    bash -c '
      source "$1/install.sh"
      configure_pam "i3"
    ' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && -f "${fail_pam_login}.lightxdm.bak" && ! -L "${fail_pam_login}.lightxdm.bak" ]] &&
  [[ "$(stat -c '%u %g %a %y' -- "${fail_pam_login}.lightxdm.bak")" == "$fail_pam_attrs" ]] &&
  [[ "$(sha256sum < "${fail_pam_login}.lightxdm.bak")" == "$fail_pam_hash" ]]; then
  pass "configure_pam retry backs up the original login bytes, ownership, mode and timestamp"
else
  fail "configure_pam rerun after failed backup (status=$status, output=$output)"
fi

# uninstall.sh then treats the user's keyring line as the user's and restores the exact original.
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh --keyring-only after a failed PAM backup (unshare -r unavailable)"
else
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$fail_pam_login" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Restoring $fail_pam_login from backup"* && ! -e "${fail_pam_login}.lightxdm.bak" ]] &&
    [[ "$(sha256sum < "$fail_pam_login")" == "$fail_pam_hash" ]]; then
    pass "uninstall.sh --keyring-only after a failed PAM backup and a clean rerun keeps the user's keyring line"
  else
    fail "uninstall.sh --keyring-only after failed PAM backup (status=$status, output=$output, login=$(cat "$fail_pam_login"))"
  fi
fi

# configure_pam warns when a tty1 autologin drop-in is active, and stays quiet without one
autologin_pam_dir="$TMP_DIR/autologin_pam"
mkdir -p "$autologin_pam_dir/getty.d"
printf '#%%PAM-1.0\nauth       include      system-local-login\n' >"$autologin_pam_dir/login"
for autologin_pam_case in without bare reset-foreign with with-equals with-short legacy-override legacy-expanded-term legacy-empty-term edited-override edited-flag-override; do
  rm -f "$autologin_pam_dir/getty.d"/*.conf
  case "$autologin_pam_case" in
    bare)
      printf '[Service]\nExecStart=/usr/bin/agetty --autologin --noclear tty1\nExecStart=/usr/bin/agetty -a --noclear tty1\n' >"$autologin_pam_dir/getty.d/00-bare.conf"
      ;;
    reset-foreign)
      printf '[Service]\nExecStart=/usr/bin/agetty --autologin someone tty1\nExecStart=\nExecStart=/usr/bin/agetty tty1\n' >"$autologin_pam_dir/getty.d/00-reset.conf"
      ;;
    with)
      # shellcheck disable=SC2016  # $TERM is literal systemd syntax
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I $TERM\n' >"$autologin_pam_dir/getty.d/lightxdm-autologin.conf"
      ;;
    with-equals)
      printf '[Service]\nExecStart=/usr/bin/agetty --autologin=someone tty1\n' >"$autologin_pam_dir/getty.d/00-equals.conf"
      ;;
    with-short)
      printf '[Service]\nExecStart=/usr/bin/agetty -a someone tty1\n' >"$autologin_pam_dir/getty.d/00-short.conf"
      ;;
    legacy-override)
      # shellcheck disable=SC2016  # $TERM is literal systemd syntax
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I $TERM\n' >"$autologin_pam_dir/getty.d/override.conf"
      ;;
    legacy-expanded-term)
      # Releases before 1.0 wrote $TERM expanded.
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I xterm-256color\n' >"$autologin_pam_dir/getty.d/override.conf"
      ;;
    legacy-empty-term)
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I \n' >"$autologin_pam_dir/getty.d/override.conf"
      ;;
    edited-override)
      # shellcheck disable=SC2016  # $TERM is literal systemd syntax
      printf '### Editing /etc/systemd/system/getty@tty1.service.d/override.conf\n[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I $TERM\n' >"$autologin_pam_dir/getty.d/override.conf"
      ;;
    edited-flag-override)
      printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I -x\n' >"$autologin_pam_dir/getty.d/override.conf"
      ;;
  esac
  set +e
  # shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
  output="$(
    env -u SHELLOPTS -u SUDO_USER \
      LOGIN_FILE="$autologin_pam_dir/login" \
      AUTOLOGIN_DROPIN_DIR="$autologin_pam_dir/getty.d" \
      PATH="$STUB_BIN:$PATH" \
      bash -c '
        source "$1/install.sh"
        configure_pam "i3"
      ' bash "$REPO_ROOT" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 ]] && {
    [[ ( "$autologin_pam_case" == with || "$autologin_pam_case" == legacy-* ) &&
      "$output" == *"TTY1 autologin is enabled"* && "$output" == *"$CMD_AUTOLOGIN --disable"* &&
      "$output" == *"$CMD_UNINSTALL --keyring-only"* ]] ||
    [[ "$autologin_pam_case" == with-* &&
      "$output" == *"TTY1 autologin is enabled"* && "$output" != *"$CMD_AUTOLOGIN --disable"* &&
      "$output" == *"sudo rm $autologin_pam_dir/getty.d/00-${autologin_pam_case#with-}.conf && sudo systemctl daemon-reload"* &&
      "$output" == *"$CMD_UNINSTALL --keyring-only"* ]] ||
    [[ "$autologin_pam_case" == edited-* &&
      "$output" == *"TTY1 autologin is enabled"* && "$output" != *"$CMD_AUTOLOGIN --disable"* &&
      "$output" == *"sudo rm $autologin_pam_dir/getty.d/override.conf && sudo systemctl daemon-reload"* ]] ||
    [[ ( "$autologin_pam_case" == without || "$autologin_pam_case" == bare || "$autologin_pam_case" == reset-foreign ) &&
      "$output" != *"TTY1 autologin is enabled"* ]];
  }; then
    pass "configure_pam autologin warning ($autologin_pam_case autologin drop-in)"
  else
    fail "configure_pam autologin warning ($autologin_pam_case, status=$status, output=$output)"
  fi
done

# The install summary follows that warning: the keyring lines are set, but no promise of auto-unlock. A run without a drop-in,
# without the keyring step or with a login option of its own keeps its text. Only here does the stubbed main run configure_pam.
autologin_sum_main="$(declare -f run_main_with_stubs)"
autologin_sum_run() {
  # shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
  env -u SHELLOPTS -u SUDO_USER USER=testuser STUB_LOG="$STUB_LOG" LOGIN_FILE="$autologin_pam_dir/login" \
    AUTOLOGIN_DROPIN_DIR="$autologin_pam_dir/getty.d" PAM_KEYRING_STATE="$autologin_pam_dir/state/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$autologin_pam_dir/state/pam-login-base" \
    bash -c '
      source "$1/install.sh"
      configure_password_login() { :; }
      eval "$2"
      run_main_with_stubs "$3" --no-packages "${@:4}"
    ' bash "$REPO_ROOT" "${autologin_sum_main//configure_pam ()/unused_configure_pam ()}" "$bash_stub_dir:$sudo_pw_dir" "$@" 2>&1
}
autologin_sum_report=""
for autologin_sum_case in "with||The keyring lines are set, but TTY1 autologin cannot unlock the keyring" "without||Auto-unlock is set" \
  "with|--no-keyring|Keyring setup skipped" \
  "with|--no-keyring --autologin|Keyring setup skipped; TTY1 autologin is enabled ($CMD_AUTOLOGIN --disable reverts it)" \
  "with|--password-login|Auto-unlock is set; TTY1 requires a password" \
  "with|--no-keyring --password-login|lightXDM keyring unlock is off; TTY1 requires a password"; do
  IFS='|' read -r autologin_sum_dropin autologin_sum_flags autologin_sum_want <<<"$autologin_sum_case"
  read -ra autologin_sum_args <<<"$autologin_sum_flags"
  rm -rf "$autologin_pam_dir/getty.d" "$autologin_pam_dir/state" "$autologin_pam_dir/login.lightxdm.bak"
  mkdir -p "$autologin_pam_dir/getty.d"
  write_stock_login "$autologin_pam_dir/login"
  autologin_sum_warns=0
  if [[ "$autologin_sum_dropin" == with ]]; then
    printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I xterm-256color\n' >"$autologin_pam_dir/getty.d/lightxdm-autologin.conf"
    [[ -n "$autologin_sum_flags" ]] || autologin_sum_warns=1
  fi
  status=0
  output="$(autologin_sum_run "${autologin_sum_args[@]}")" || status=$?
  if [[ $status -ne 0 || "$(grep -c 'it cannot unlock the keyring' <<<"$output")" != "$autologin_sum_warns" ]] ||
    ! grep -Fxq -- "- $autologin_sum_want" <<<"$output"; then
    autologin_sum_report+=" [$autologin_sum_case status=$status out=$output]"
  fi
done
if [[ -z "$autologin_sum_report" ]]; then
  pass "the install summary promises no auto-unlock beside an autologin drop-in and keeps every other text"
else
  fail "install summary beside an autologin drop-in:$autologin_sum_report"
fi

# A missing LOGIN_FILE is never created, even when an earlier backup exists
missing_pam_dir="$TMP_DIR/missing_pam"
mkdir -p "$missing_pam_dir"
missing_pam_login="$missing_pam_dir/login"
printf '#%%PAM-1.0\nauth       include      system-local-login\n' >"${missing_pam_login}.lightxdm.bak"
set +e
# shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    LOGIN_FILE="$missing_pam_login" \
    PATH="$STUB_BIN:$PATH" \
    bash -c '
      source "$1/install.sh"
      configure_pam "i3"
    ' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
if [[ $status -ne 0 && ! -e "$missing_pam_login" && "$output" == *"is missing; lightXDM will not create it"* &&
  "$output" == *"sudo cp ${missing_pam_login}.lightxdm.bak $missing_pam_login"* ]]; then
  pass "configure_pam refuses a missing LOGIN_FILE and points at the backup"
else
  fail "configure_pam with missing LOGIN_FILE (status=$status, exists=$([[ -e "$missing_pam_login" ]] && echo yes || echo no), output=$output)"
fi

# Case 69: disable_display_managers records and disables an enabled ly@tty1.service while leaving ly@tty2.service untouched
ly_dir="$TMP_DIR/ly_dm"
ly_bin="$ly_dir/bin"
ly_state="$ly_dir/state/disabled-display-managers"
ly_missing_link="$ly_dir/display-manager.service"
mkdir -p "$ly_bin"
cat >"$ly_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"$STUB_LOG"
case "${1:-}" in
  list-unit-files)
    printf '%s\n' "ly@.service disabled"
    ;;
  is-enabled)
    case "${3:-${2:-}}" in
      ly@tty1.service)
        printf '%s\n' "${STUB_LY_TTY1_STATE:-enabled}"
        [[ "${STUB_LY_TTY1_STATE:-enabled}" == "enabled" ]]
        ;;
      ly@tty2.service)
        echo enabled
        ;;
      ly@.service)
        echo indirect
        ;;
      *)
        echo disabled
        exit 1
        ;;
    esac
    ;;
  disable)
    if [[ -f "${DM_STATE_FILE:-}" ]] && grep -Fxq -- "${2:-}" "$DM_STATE_FILE"; then
      echo "recorded-before-disable ${2:-}" >>"$STUB_LOG"
    fi
    exit 0
    ;;
  *)
    exit 1
    ;;
esac
EOF
chmod +x "$ly_bin/systemctl"

: >"$STUB_LOG"
set +e
# shellcheck disable=SC2016  # source with DM_STATE_FILE and DISPLAY_MANAGER_LINK set before readonly declarations
output="$(
  env -u SHELLOPTS \
    PATH="$ly_bin:$STUB_BIN:$PATH" \
    DM_STATE_FILE="$ly_state" \
    DISPLAY_MANAGER_LINK="$ly_missing_link" \
    bash -c 'source "$1/install.sh"; disable_display_managers' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && -f "$ly_state" ]] &&
  [[ "$(cat "$ly_state")" == "ly@tty1.service" ]] &&
  grep -Fxq 'recorded-before-disable ly@tty1.service' "$STUB_LOG" &&
  [[ "$(grep -Fxc 'systemctl disable ly@tty1.service' "$STUB_LOG")" -eq 1 ]] &&
  ! grep -Fq 'ly@tty2.service' "$ly_state" &&
  ! grep -Fq 'ly@tty2.service' "$STUB_LOG" &&
  [[ "$(PATH="$ly_bin:$PATH" systemctl is-enabled ly@tty2.service)" == "enabled" ]] &&
  [[ "$output" == *"Disabled display manager(s): ly@tty1"* ]]; then
  pass "disable_display_managers records and disables enabled ly@tty1.service and leaves ly@tty2.service alone"
else
  fail "disable_display_managers ly@tty1.service (status=$status, state=$(cat "$ly_state" 2>/dev/null || true), log=$log_content, output=$output)"
fi

set +e
# shellcheck disable=SC2016
output="$(
  env -u SHELLOPTS \
    PATH="$ly_bin:$STUB_BIN:$PATH" \
    DM_STATE_FILE="$ly_state" \
    DISPLAY_MANAGER_LINK="$ly_missing_link" \
    bash -c 'source "$1/install.sh"; disable_display_managers' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && "$(cat "$ly_state")" == "ly@tty1.service" ]]; then
  pass "disable_display_managers keeps a single ly@tty1.service entry across reruns"
else
  fail "disable_display_managers ly@tty1.service rerun (status=$status, state=$(cat "$ly_state" 2>/dev/null || true), output=$output)"
fi

for ly_non_enabled in disabled indirect enabled-runtime; do
  ly_other_state="$ly_dir/state_${ly_non_enabled}/disabled-display-managers"
  : >"$STUB_LOG"
  set +e
  # shellcheck disable=SC2016
  output="$(
    env -u SHELLOPTS \
      PATH="$ly_bin:$STUB_BIN:$PATH" \
      STUB_LY_TTY1_STATE="$ly_non_enabled" \
      DM_STATE_FILE="$ly_other_state" \
      DISPLAY_MANAGER_LINK="$ly_missing_link" \
      bash -c 'source "$1/install.sh"; disable_display_managers' bash "$REPO_ROOT" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$ly_other_state" ]] &&
    ! grep -Fq 'systemctl disable' "$STUB_LOG" &&
    [[ "$output" == *"No enabled display managers found."* ]]; then
    pass "disable_display_managers ignores ly@tty1.service when is-enabled reports $ly_non_enabled"
  else
    fail "disable_display_managers ly@tty1.service $ly_non_enabled (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
done

ly_readonly_dir="$ly_dir/readonly"
mkdir -p "$ly_readonly_dir"
chmod 555 "$ly_readonly_dir"
if [[ -w "$ly_readonly_dir" ]]; then
  skip "disable_display_managers ly@tty1.service state write failure (directory remains writable)"
else
  : >"$STUB_LOG"
  set +e
  # shellcheck disable=SC2016
  output="$(
    env -u SHELLOPTS \
      PATH="$ly_bin:$STUB_BIN:$PATH" \
      DM_STATE_FILE="$ly_readonly_dir/state" \
      DISPLAY_MANAGER_LINK="$ly_missing_link" \
      bash -c 'source "$1/install.sh"; disable_display_managers || exit $?' bash "$REPO_ROOT" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -ne 0 && ! -e "$ly_readonly_dir/state" ]] &&
    grep -Fxq 'systemctl is-enabled ly@tty1.service' "$STUB_LOG" &&
    ! grep -Fq 'systemctl disable' "$STUB_LOG"; then
    pass "disable_display_managers stops before disabling ly@tty1.service when state write fails"
  else
    fail "disable_display_managers ly@tty1.service state write failure (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
fi
chmod 755 "$ly_readonly_dir"

if [[ $EUID -eq 0 ]]; then
  ly_uninstall_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  ly_uninstall_runner=(unshare -r bash)
else
  ly_uninstall_runner=()
fi
if [[ ${#ly_uninstall_runner[@]} -eq 0 ]]; then
  skip "uninstall.sh re-enables recorded ly@tty1.service (unshare -r unavailable)"
else
  mkdir -p "$ly_dir/home"
  : >"$STUB_LOG"
  set +e
  output="$(
    env TARGET_HOME="$ly_dir/home" \
      LOGIN_FILE="$ly_dir/login" \
      OVERRIDE_DIR="$ly_dir/getty.d" \
      POLKIT_RULE="$ly_dir/polkit" \
      DM_STATE_FILE="$ly_state" \
      "${ly_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  if [[ $status -eq 0 && ! -e "$ly_state" && "$log_content" == "systemctl enable ly@tty1.service" ]]; then
    pass "uninstall.sh re-enables recorded ly@tty1.service and removes state"
  else
    fail "uninstall.sh ly@tty1.service restore (status=$status, log=$log_content, output=$output)"
  fi
fi

# Case 70: desktop menu options 1-9, invalid-then-valid retry, and end-to-end selection through main
menu_out="$TMP_DIR/menu_out"
menu_ids=(plasma gnome budgie xfce lxqt lxde mate cinnamon i3)
for menu_idx in "${!menu_ids[@]}"; do
  menu_choice=$((menu_idx + 1))
  expected_menu_id="${menu_ids[menu_idx]}"
  set +e
  prompt_de_selection <<<"$menu_choice" >"$menu_out" 2>/dev/null
  status=$?
  set -e
  output="$(cat "$menu_out")"
  if [[ $status -eq 0 && "$output" == "$expected_menu_id" &&
    "$(sha256sum < "$menu_out")" == "$(printf '%s\n' "$expected_menu_id" | sha256sum)" ]]; then
    pass "prompt_de_selection maps option $menu_choice to $expected_menu_id"
  else
    fail "prompt_de_selection option $menu_choice (status=$status, output=$output)"
  fi
done

set +e
prompt_de_selection <<<$'99\n2\n' >"$menu_out" 2>/dev/null
status=$?
set -e
output="$(cat "$menu_out")"
if [[ $status -eq 0 && "$output" == "gnome" &&
  "$(sha256sum < "$menu_out")" == "$(printf 'gnome\n' | sha256sum)" ]]; then
  pass "prompt_de_selection retries after invalid option 99 and outputs gnome"
else
  fail "prompt_de_selection retry 99->2 (status=$status, output=$output)"
fi

# The menu of the typed install lists the ready sessions of other window managers, as the guided setup does, behind the
# detected desktops and before the built-in ones. The scan leaves no _CUSTOM_SESSION_* name behind.
menu_ready_root="$TMP_DIR/menu_ready_root"
menu_ready_home="$TMP_DIR/menu_ready_home"
mkdir -p "$menu_ready_root/usr/bin" "$menu_ready_root/usr/share/wayland-sessions" "$menu_ready_root/usr/share/xsessions" "$menu_ready_home"
for menu_cmd in sway startx X dwm; do
  cp "$STUB_BIN/chown" "$menu_ready_root/usr/bin/$menu_cmd"
done
menu_sway="$menu_ready_root/usr/share/wayland-sessions/sway.desktop"
menu_dwm="$menu_ready_root/usr/share/xsessions/dwm.desktop"
printf '[Desktop Entry]\nName=Sway\nExec=/usr/bin/sway\n' >"$menu_sway"
printf '[Desktop Entry]\nName=dwm\nExec=/usr/bin/dwm\n' >"$menu_dwm"
menu_ready_report=""
for menu_ready_row in "2|--install-session $menu_sway --wayland" "1|--install-session $menu_dwm" "3 9|i3" "3 10|2" "4|2" \
  "i3 xfce:1|i3" "i3 xfce:4|--install-session $menu_sway --wayland" "i3 xfce:5 1|plasma"; do
  menu_answers="${menu_ready_row%%|*}" menu_want="${menu_ready_row#*|}" menu_found=()
  if [[ "$menu_answers" == *:* ]]; then
    read -r -a menu_found <<<"${menu_answers%%:*}"
    menu_answers="${menu_answers#*:}"
  fi
  status=0
  (
    unset "${!_CUSTOM_SESSION_@}"
    export HOME="$menu_ready_home" SESSION_ROOT="$menu_ready_root"
    if [[ ${#menu_found[@]} -gt 0 ]]; then
      prompt_detected_de_selection "${menu_found[@]}"
    else
      prompt_de_selection
    fi <<<"${menu_answers// /$'\n'}" >"$menu_out" 2>"$menu_out.err" || exit
    [[ -z "${!_CUSTOM_SESSION_@}" ]] || exit 9
  ) || status=$?
  output="$(paste -sd ' ' "$menu_out")"
  if [[ "$menu_want" == 2 && ( $status -ne 2 || -n "$output" ) ]] ||
    [[ "$menu_want" != 2 && ( $status -ne 0 || "$output" != "$menu_want" ) ]] ||
    [[ "$(<"$menu_out.err")" != *"Sway ($menu_sway — ready custom wayland session)"* ]]; then
    menu_ready_report+=" [$menu_ready_row: status=$status stdout=$output stderr=$(<"$menu_out.err")]"
  fi
done
if [[ -z "$menu_ready_report" ]]; then
  pass "the desktop menu lists ready custom sessions and prints their --install-session options"
else
  fail "the desktop menu with ready custom sessions:$menu_ready_report"
fi

# A session chosen there is installed like --install-session <path>, with the other options of the command.
menu_sway_log=""
for menu_way in menu option; do
  menu_way_home="$TMP_DIR/menu_sway_$menu_way"
  mkdir -p "$menu_way_home"
  menu_way_args=(--no-keyring --autologin)
  [[ "$menu_way" == menu ]] || menu_way_args+=(--install-session "$menu_sway" --wayland)
  : >"$STUB_LOG"
  set +e
  output="$(HOME="$menu_way_home" SESSION_ROOT="$menu_ready_root" STUB_DETECTED_DE=unknown STUB_REAL_PROMPT=1 \
    run_main_with_stubs "$sudo_pw_dir" "${menu_way_args[@]}" <<<2 2>&1)"
  status=$?
  set -e
  if [[ $status -ne 0 || ! -f "$menu_way_home/.config/lightxdm/.wayland-session-sway" || "$output" != *"- sway "* ]] ||
    ! grep -qx 'de=sway' "$menu_way_home/.local/state/lightxdm/install-choices" ||
    ! grep -qx 'no_packages=1' "$menu_way_home/.local/state/lightxdm/install-choices" ||
    ! grep -q '^enable_autologin' "$STUB_LOG"; then
    menu_ready_report+=" [$menu_way: status=$status, log=$(<"$STUB_LOG"), output=$output]"
  fi
  if [[ "$menu_way" == menu ]]; then
    menu_sway_log="$(<"$STUB_LOG")"
  elif [[ "$menu_sway_log" != $'detect_de\n'"$(<"$STUB_LOG")" ]]; then
    menu_ready_report+=" [steps differ: menu=$menu_sway_log, option=$(<"$STUB_LOG")]"
  fi
done
# The command of the menu names no desktop, and --keyring is refused without one. The notice comes once.
for menu_way in menu option; do
  menu_way_home="$TMP_DIR/menu_sway_$menu_way"
  printf 'de=sway\nno_packages=1\nkeyring=kwallet\n' >"$menu_way_home/.local/state/lightxdm/install-choices"
  menu_way_args=(--no-polkit-rule) menu_want=" --de sway --keyring kwallet"
  [[ "$menu_way" == menu ]] || { menu_way_args+=(--install-session "$menu_sway" --wayland); menu_want=" --keyring kwallet"; }
  set +e
  output="$(HOME="$menu_way_home" SESSION_ROOT="$menu_ready_root" STUB_DETECTED_DE=unknown STUB_REAL_PROMPT=1 session_args=x \
    run_main_with_stubs "$sudo_pw_dir" "${menu_way_args[@]}" <<<2 2>&1)"
  status=$?
  set -e
  [[ $status -eq 0 && "$output"$'\n' == *"Note: the last install of sway used --keyring kwallet. "*" To keep it, add:$menu_want"$'\n'* &&
    "$(grep -Fc -- '--no-polkit-rule is no longer needed' <<<"$output")" == 1 ]] ||
    menu_ready_report+=" [$menu_way with a saved keyring: status=$status, output=$output]"
done
if [[ -z "$menu_ready_report" ]]; then
  pass "Sway chosen in the desktop menu is installed like --install-session with the options of the command"
else
  fail "Sway chosen in the desktop menu:$menu_ready_report"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=unknown STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"5" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
expected_menu_main_log=$'detect_de\nsudo -v\ninstall_packages lxqt\ncopy_dotfiles lxqt\nconfigure_pam lxqt\ndisable_display_managers'
if [[ $status -eq 0 && "$log_content" == "$expected_menu_main_log" &&
  "$output" == *"No supported desktop environment detected."* &&
  "$output" == *"lightXDM install complete!"* && "$output" == *"- lxqt "* ]]; then
  pass "main runs install steps for lxqt when selected interactively from the desktop menu"
else
  fail "main interactive desktop menu selection (status=$status, log=$log_content, output=$output)"
fi

# Case 71: a failed PAM rename stops main before display managers
fail_pam_dir="$TMP_DIR/fail_pam_rename"
mkdir -p "$fail_pam_dir/home"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$fail_pam_dir/login"
cat >"$fail_pam_dir/sudo" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-v" ]]; then
  echo "sudo -v" >>"$STUB_LOG"
  exit 0
fi
if [[ "${1:-}" == "mv" && "${!#}" == "$LOGIN_FILE" ]]; then
  echo "failed PAM rename" >>"$STUB_LOG"
  exit 1
fi
exec "$@"
EOF
chmod +x "$fail_pam_dir/sudo"
: >"$STUB_LOG"
set +e
# shellcheck disable=SC2016  # expand inside the child shell so install.sh owns errexit
output="$(
  env -u SHELLOPTS -u SUDO_USER -u XDG_STATE_HOME \
    HOME="$fail_pam_dir/home" \
    LOGIN_FILE="$fail_pam_dir/login" \
    PATH="$fail_pam_dir:$STUB_BIN:$PATH" \
    USER="testuser" \
    bash -c '
      source "$1/install.sh"
      check_root() { echo "check_root" >>"$STUB_LOG"; }
      install_packages() { echo "install_packages $*" >>"$STUB_LOG"; }
      copy_dotfiles() { echo "copy_dotfiles $*" >>"$STUB_LOG"; }
      disable_display_managers() { echo "disable_display_managers" >>"$STUB_LOG"; }
      main --de i3
    ' bash "$REPO_ROOT" 2>&1
)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
fail_pam_pending="$fail_pam_dir/home/.local/state/lightxdm/install-pending"
if [[ $status -ne 0 ]] &&
  grep -Fxq -- "install_packages i3" "$STUB_LOG" &&
  grep -Fxq -- "copy_dotfiles i3" "$STUB_LOG" &&
  grep -Fxq -- "failed PAM rename" "$STUB_LOG" &&
  cmp -s "$fail_pam_dir/login" "$fail_pam_dir/login.lightxdm.bak" &&
  [[ -f "$fail_pam_pending" && ! -L "$fail_pam_pending" && "$(stat -c %a -- "$fail_pam_pending")" == "644" ]] &&
  grep -Fxq -- "de=i3" "$fail_pam_pending" &&
  grep -Fxq -- "update=0" "$fail_pam_pending" &&
  grep -Eq '^started=[0-9]+$' "$fail_pam_pending" &&
  [[ "$log_content" != *"disable_display_managers"* &&
    "$output" == *"$recovery_hint"* && "$output" != *"lightXDM install complete!"* ]] &&
  grep -Fxq '=> Install stopped during configure_pam; already done: install_packages copy_dotfiles' <<<"$output"; then
  pass "main keeps the login file, leaves install-pending with de=i3, and stops before display managers when the PAM rename fails"
else
  fail "main on PAM rename failure (status=$status, pending=$(cat "$fail_pam_pending" 2>/dev/null || echo missing), log=$log_content, output=$output)"
fi
