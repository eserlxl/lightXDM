#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Autologin overrides, X11 and Wayland startup, keyring checks, and session templates.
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
  env OVERRIDE_DIR="$dis_warn_dir" LOGIN_FILE="$dis_warn_dir/login" unshare -r bash "$REPO_ROOT/enable-autologin.sh" "$real_test_user" >/dev/null 2>&1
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
# Four current lines plus the auth line installs before 2026-11-03 appended.
if [[ -z "$keyring_list_install" || "$keyring_list_install" != "$keyring_list_uninstall" ||
  ${#LIGHTXDM_KEYRING_LINES[@]} -ne 5 ]] ||
  ! grep -Fxq -- "auth       optional   pam_gnome_keyring.so auto_start" <<<"$keyring_list_values"; then
  pam_sync_errors+=("keyring-list:${#LIGHTXDM_KEYRING_LINES[@]}")
fi
if [[ ${#pam_sync_errors[@]} -eq 0 ]]; then
  pass "configure_pam PAM constants are in the keyring line list install.sh and uninstall.sh share"
else
  fail "PAM constant drift between install.sh and uninstall.sh (${pam_sync_errors[*]})"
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

# The pinned list must name every version of every bundled home template, the current ones included.
if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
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
fi

# lint.sh checks a hand-written list; every tracked shell script and session template must be on it.
if git -C "$REPO_ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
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
echo "gpg-agent-gnome" >>"$XINITRC_LOG"
EOF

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
# shell-quoted assignments like systemd's, including session variables lightXDM must keep.
xinit_envd_home="$xinit_test_dir/envd_home"
xinit_envgen="$xinit_test_dir/envgen"
xinit_envgen_noexec="$xinit_test_dir/envgen_noexec"
mkdir -p "$xinit_envd_home"
cat >"$xinit_envgen" <<'EOF'
#!/usr/bin/env bash
echo "environment.d" >>"$XINITRC_LOG"
printf '%s\n' 'LIGHTXDM_ENVD_PROBE="envd two words"' 'LIGHTXDM_ENVD_ORDER=envd' \
  'DESKTOP_SESSION=wrong' 'XDG_CURRENT_DESKTOP=wrong' 'XDG_SESSION_TYPE=wrong'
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

# Run launcher $2 from the environment.d home with generator $1 and no other startup inputs.
run_xinit_envd() {
  : >"$xinit_log"
  : >"$xinit_err"
  : >"$xinit_pid_file"
  set +e
  (
    exec 2>"$xinit_err"
    echo "$BASHPID" >"$xinit_pid_file"
    export HOME="$xinit_envd_home"
    export PATH="$xinit_bin:$PATH"
    export SYS_XRESOURCES="$xinit_test_dir/missing_Xresources"
    export SYS_XMODMAP="$xinit_test_dir/missing_Xmodmap"
    export SYS_XPROFILE="$xinit_test_dir/missing_xprofile"
    export XINITRC_D="$xinit_empty_d"
    export POLKIT_GNOME_AGENT="$xinit_test_dir/missing_polkit_agent"
    export ENVIRONMENT_D_GENERATOR="$1"
    export XINITRC_LOG="$xinit_log"
    unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE GDK_BACKEND SSH_AUTH_SOCK LIGHTXDM_ENVD_PROBE LIGHTXDM_ENVD_ORDER
    exec bash "$2"
  )
  xinit_envd_status=$?
  set -e
  xinit_envd_pid="$(cat "$xinit_pid_file")"
  xinit_envd_log="$(cat "$xinit_log")"
  xinit_envd_err="$(cat "$xinit_err")"
}

xinit_specs=(
  "xfce|xfce|XFCE|<unset>|gpg-agent-gnome|0|1|startxfce4"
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
  printf 'envd-session:LIGHTXDM_ENVD_PROBE=%s|LIGHTXDM_ENVD_ORDER=%s\n' \
    "\${LIGHTXDM_ENVD_PROBE-<unset>}" "\${LIGHTXDM_ENVD_ORDER-<unset>}" >>"\$XINITRC_LOG"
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
    "$exp_gpg"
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

  # environment.d variables reach the session; lightXDM's exports and ~/.xprofile run after the generator.
  envd_dbus_line=""
  if [[ "$exp_dbus" -eq 1 ]]; then
    envd_dbus_line="dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|SSH_AUTH_SOCK=<unset>"$'\n'
  fi
  run_xinit_envd "$xinit_envgen" "$tmpl"
  expected_envd_log="environment.d"$'\n'"xprofile:LIGHTXDM_ENVD_ORDER=envd"$'\n'"$envd_dbus_line"
  expected_envd_log+="session:$exp_cmd|pid=$xinit_envd_pid|DESKTOP_SESSION=$exp_ds|XDG_CURRENT_DESKTOP=$exp_desktop|XDG_SESSION_TYPE=x11|GDK_BACKEND=$exp_gdk|SSH_AUTH_SOCK=<unset>"$'\n'
  expected_envd_log+="envd-session:LIGHTXDM_ENVD_PROBE=envd two words|LIGHTXDM_ENVD_ORDER=xprofile"
  if [[ $xinit_envd_status -eq 0 && -z "$xinit_envd_err" && "$xinit_envd_log" == "$expected_envd_log" ]]; then
    pass ".xinitrc-$de loads environment.d before xprofile and keeps lightXDM's session exports"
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
  export XINITRC_LOG="$xinit_log"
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
  export XINITRC_LOG="$xinit_log"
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
    expected_wl_log=$'gpg-agent-gnome\n'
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
      export HOME="$wl_test_home" XINITRC_LOG="$xinit_log"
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
profile_wrapper="$profile_home/.config/lightxdm/session-wrapper"
# The journal and Wayland cases restrict PATH to exclude host launchers. Keep the counter utilities available.
for utility in mkdir stat flock mktemp mv; do
  ln -s "$(command -p -v "$utility")" "$profile_bin/"
done

profile_host_cmd="install.sh"
if PATH="$profile_bin:/usr/bin:/bin" command -v lightxdm-install >/dev/null 2>&1; then
  profile_host_cmd="lightxdm-install"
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
      profile_expected_err="TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $profile_host_cmd --doctor; restore and resume: $profile_host_cmd --recover; read the crash log: $profile_host_cmd --session-log; resume without restoring dotfiles: $profile_host_cmd --resume-autostart"
      ;;
    missing-startx)
      profile_expected_err="TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run install.sh --doctor"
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
profile_pause_msg="TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $profile_host_cmd --doctor; read the crash log: $profile_host_cmd --session-log; resume without restoring dotfiles: $profile_host_cmd --resume-autostart"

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
profile_pause_msg_60="TTY1 auto-start paused: the session was started 3 times within 60s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $profile_host_cmd --doctor; read the crash log: $profile_host_cmd --session-log; resume without restoring dotfiles: $profile_host_cmd --resume-autostart"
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
profile_delay_start=${EPOCHREALTIME/[.,]/}
run_tty1_profile <&"$profile_delay_fd"
profile_delay_elapsed=$((${EPOCHREALTIME/[.,]/} - profile_delay_start))
exec {profile_delay_fd}>&-
rm -f "$profile_delay_fifo"
recorded_lines=()
if [[ -f "$profile_attempts" ]]; then
  mapfile -t recorded_lines <"$profile_attempts"
fi
if [[ $status -eq 0 && "$actual_log" == "$profile_expected_startx" &&
  "$output" == "Starting the desktop in 1 s; press any key for a shell." && ! -s "$profile_home/profile.err" &&
  ${#recorded_lines[@]} -eq 1 && $profile_delay_elapsed -ge 1000000 ]]; then
  pass ".bash_profile autostart-delay 1 with no input execs startx after the timeout"
else
  fail ".bash_profile autostart-delay timeout (status=$status, log=$actual_log, output=$output, elapsed_us=$profile_delay_elapsed, count=${#recorded_lines[@]}, stderr=$(cat "$profile_home/profile.err"))"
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

  # The same home and file through --status text and --status --json.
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
  delay_parity_value="$(python3 -c '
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

  # Both sides must match the expected class: guard == status == want.
  if [[ "$delay_parity_guard|$delay_parity_status" != "$delay_parity_want|$delay_parity_want" ]]; then
    delay_parity_ok=0
    delay_parity_detail+=" [$delay_parity_case want=$delay_parity_want guard=$delay_parity_guard status=$delay_parity_status"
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
  "$(cat "$profile_home/profile.err")" == "TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run install.sh --doctor" ]]; then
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
# lightxdm-install when on PATH (else install.sh), never run a launcher or record an attempt, and stay quiet off TTY1,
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
for paused_cmd in install.sh lightxdm-install; do
  if [[ "$paused_cmd" == lightxdm-install ]]; then
    printf '#!/bin/sh\nexit 0\n' >"$profile_bin/lightxdm-install"
    chmod 755 "$profile_bin/lightxdm-install"
  fi
  run_tty1_hint_probe /dev/tty1 "" "" 1 "$profile_bin"
  paused_want="TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $paused_cmd --doctor; restore and resume: $paused_cmd --recover; read the crash log: $paused_cmd --session-log; resume without restoring dotfiles: $paused_cmd --resume-autostart"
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
  "$output" != "TTY1 auto-start paused: the session was started 3 times within 30s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: lightxdm-install --doctor; read the crash log: lightxdm-install --session-log; resume without restoring dotfiles: lightxdm-install --resume-autostart"$'\n'"after|" ]]; then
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
for nolaunch_cmd in install.sh lightxdm-install; do
  if [[ "$nolaunch_cmd" == lightxdm-install ]]; then
    printf '#!/bin/sh\nexit 0\n' >"$profile_bin/lightxdm-install"
    chmod 755 "$profile_bin/lightxdm-install"
  fi
  run_tty1_hint_probe /dev/tty1 "" "" 1 "$profile_bin"
  nolaunch_want="TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $nolaunch_cmd --doctor"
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

# --de followed by another flag prints usage instead of taking the flag as the id
for flag_after_de in --help --list-packages --no-packages --no-keyring --no-polkit-rule; do
  : >"$STUB_LOG"
  set +e
  output="$(run_main_with_stubs "$sudo_pw_dir" --de "$flag_after_de" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"Usage:"* && "$output" == *"Missing argument for --de"* && "$(cat "$STUB_LOG")" != *"sudo -v"* ]]; then
    pass "main --de $flag_after_de prints usage and exits 1"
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
de_pkg_specs=(
  "plasma|plasma-desktop|plasma-desktop konsole dolphin kwallet-pam polkit-kde-agent"
  "gnome|gnome-shell|gnome-shell gnome-session gnome-control-center nautilus gnome-terminal gnome-keyring"
  "xfce|xfce4-session|xfce4 xfce4-session xfce4-terminal gnome-keyring polkit-gnome"
  "lxqt|lxqt-session|lxqt xdg-utils lxterminal gnome-keyring lxqt-policykit"
  "lxde|lxde-common|lxde-common lxsession lxpanel openbox pcmanfm lxterminal gnome-keyring"
  "mate|mate-session-manager|mate mate-terminal gnome-keyring"
  "cinnamon|cinnamon|cinnamon gnome-terminal gnome-keyring"
  "budgie|budgie-desktop|budgie-desktop gnome-terminal gnome-keyring"
  "i3|i3-wm|i3 xterm dex gnome-keyring polkit-gnome"
)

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
if [[ "${1:-}" == "-T" && $# -eq 3 && "$3" == "${STUB_DETECT_PKG:-}" ]]; then
  exit 0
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
    [[ "$log_content" != *"configure_pam"* && "$log_content" != *"pacman"* ]] &&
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
if [[ $status -eq 1 && "$output" == *"Unsupported desktop environment: dwm"* && "$output" == *"need --no-packages"* && ! -s "$STUB_LOG" ]]; then
  pass "main --no-keyring --de dwm still requires --no-packages for custom sessions"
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
if [[ $status -eq 1 && "$output" == *"Unsupported desktop environment: dwm"* && ! -s "$STUB_LOG" ]]; then
  pass "main --no-polkit-rule --de dwm still requires --no-packages for custom sessions"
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
printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\nauth       optional   pam_gnome_keyring.so\n' >"$fail_pam_login"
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
      "$output" == *"TTY1 autologin is enabled"* && "$output" == *"sudo $CMD_AUTOLOGIN --disable"* &&
      "$output" == *"sudo $CMD_UNINSTALL --keyring-only"* ]] ||
    [[ "$autologin_pam_case" == with-* &&
      "$output" == *"TTY1 autologin is enabled"* && "$output" != *"$CMD_AUTOLOGIN --disable"* &&
      "$output" == *"sudo rm $autologin_pam_dir/getty.d/00-${autologin_pam_case#with-}.conf && sudo systemctl daemon-reload"* &&
      "$output" == *"sudo $CMD_UNINSTALL --keyring-only"* ]] ||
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
menu_ids=(xfce lxqt lxde mate cinnamon i3 plasma gnome budgie)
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
if [[ $status -eq 0 && "$output" == "lxqt" &&
  "$(sha256sum < "$menu_out")" == "$(printf 'lxqt\n' | sha256sum)" ]]; then
  pass "prompt_de_selection retries after invalid option 99 and outputs lxqt"
else
  fail "prompt_de_selection retry 99->2 (status=$status, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=unknown STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"2" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
expected_menu_main_log=$'sudo -v\ndetect_de\ninstall_packages lxqt\ncopy_dotfiles lxqt\nconfigure_pam lxqt\ndisable_display_managers'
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

# Pending marker lifecycle: successful install and --install-session leave none; --dry-run, --list-packages
# and standalone modes never write it; write_install_pending is best-effort and read_install_pending rejects unsafe paths.
install_pending_lifecycle_case() (
  local root="$TMP_DIR/install_pending_lifecycle"
  local bin="$root/bin" ro_bin="$root/ro_bin" etc="$root/etc"
  local state="$root/xdg_state" home="$root/home" ro_home="$root/ro_home"
  local sess_dir="$root/xsessions" login="$root/login" owner_file="$root/owner-uid"
  local ro_owner_file="$etc/lightxdm/owner-uid" caller_uid="$((EUID == 0 ? 1000 : EUID))"
  local pending="$state/lightxdm/install-pending" rc out stub
  mkdir -p "$bin" "$ro_bin" "$home" "$ro_home" "$sess_dir" \
    "$etc/lightxdm" "$etc/systemd/system" "$etc/getty@tty1.service.d" \
    "$root/sess/usr/lib/security" "$root/pam-vendor" "$root/systemd-unit-path" \
    "$root/pacman_db/sync" "$root/kernel_modules/$(uname -r)" "$root/run/systemd"
  : >"$root/pacman_db/sync/core.db"
  : >"$root/empty-cmdline"
  : >"$etc/locale.conf"
  touch "$root/sess/usr/lib/security/pam_kwallet5.so" "$root/sess/usr/lib/security/pam_gnome_keyring.so"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/startx"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/i3"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$bin/openbox-session"
  cat >"$bin/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == passwd && "${2:-}" == testuser ]]; then
  printf 'testuser:x:1000:1000::%s:/bin/bash\n' "${HOME:-/nonexistent}"
  exit 0
fi
exit 2
EOF
  chmod +x "$bin/startx" "$bin/i3" "$bin/openbox-session" "$bin/getent"
  cat >"$ro_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo should not be called" >&2
exit 99
EOF
  for stub in busctl loginctl gpgconf gpg-connect-agent pkcheck homectl; do
    printf '#!/usr/bin/env bash\nexit 1\n' >"$ro_bin/$stub"
  done
  chmod +x "$ro_bin"/*
  cat >"$sess_dir/openbox.desktop" <<'EOF'
[Desktop Entry]
Name=Openbox
Exec=openbox-session
DesktopNames=Openbox
EOF
  printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$login"
  printf '%s\n' "$((EUID + 2000))" >"$owner_file"
  printf '%s\n' "$caller_uid" >"$ro_owner_file"
  chmod 755 "$etc/lightxdm"
  chmod 644 "$ro_owner_file"

  # 1. --dry-run, --list-packages and standalone modes never write install-pending.
  local -a ro_cmds=(
    "--dry-run --de i3"
    "--list-packages --de i3"
    "--status"
    "--preflight"
    "--doctor"
    "--init-template --de i3"
    "--autostart-delay 5"
    "--crash-window 60"
    "--crash-window default --dry-run"
    "--session-journal on"
    "--setup-shell zsh --dry-run"
    "--setup-gpg auto --dry-run"
    "--pam-only --dry-run --de i3"
    "--update --dry-run"
    "--verify-session --sync-env"
    "--verify-session --sync-env --dry-run"
  )
  local -a ro_env=(
    HOME="$ro_home"
    XDG_STATE_HOME="$root/ro_state"
    USER="testuser"
    PATH="$ro_bin:$bin:$STUB_BIN:/usr/bin:/bin"
    SESSION_ROOT="$root/sess"
    PAM_VENDOR_DIR="$root/pam-vendor"
    MACHINE_OWNER_FILE="$ro_owner_file"
    LOGIN_FILE="$login"
    GNOME_SESSION_TYPE_DEST="$etc/lightxdm/gnome-session-type.conf"
    PAM_KEYRING_STATE="$etc/lightxdm/pam-keyring"
    PAM_LOGIN_BASE_STATE="$etc/lightxdm/pam-login-base"
    DM_STATE_FILE="$etc/lightxdm/disabled-display-managers"
    DISPLAY_MANAGER_LINK="$etc/systemd/system/display-manager.service"
    SYSTEMD_UNIT_DIRS="$root/systemd-unit-path"
    AUTOLOGIN_DROPIN_DIR="$etc/getty@tty1.service.d"
    OVERRIDE_DIR="$etc/getty@tty1.service.d"
    POLKIT_RULE="$root/49-nopasswd.rules"
    PACMAN_DB_DIR="$root/pacman_db"
    PACMAN_LOG_FILE="$root/nonexistent-pacman.log"
    KBD_MODEL_MAP=/nonexistent
    VCONSOLE_CONF=/nonexistent
    X11_KEYBOARD_CONF=/nonexistent
    KXKB_CONF=/nonexistent
    GSETTINGS_BIN=/nonexistent
    LIGHT_LOCKER_BIN=/nonexistent
    XFCE_KEYBOARD_CONF=/nonexistent
    LXQT_KEYBOARD_CONF=/nonexistent
    SWAY_CONF=/nonexistent
    HYPRLAND_CONF=/nonexistent
    LOCALE_CONF="$etc/locale.conf"
    NVIDIA_DRM_MODESET=/nonexistent
    SDDM_CONF_DIRS=/nonexistent
    SDDM_CONF=/nonexistent
    LIGHTDM_CONF_DIRS=/nonexistent
    LIGHTDM_CONF=/nonexistent
    GDM_CUSTOM_CONF=/nonexistent
    LXDM_CONF=/nonexistent
    KERNEL_MODULES_DIR="$root/kernel_modules"
    SYSTEMD_RUN_DIR="$root/run/systemd"
    PINENTRY_GNOME_BIN=/nonexistent
    PINENTRY_QT_BIN=/nonexistent
    PKCHECK_BIN=/nonexistent
    KERNEL_CMDLINE_FILE="$root/empty-cmdline"
  )
  local cmd_str
  local -a cmd_argv=()
  for cmd_str in "${ro_cmds[@]}"; do
    read -r -a cmd_argv <<<"$cmd_str"
    env -i "${ro_env[@]}" \
      bash "$REPO_ROOT/install.sh" "${cmd_argv[@]}" >/dev/null 2>&1 || true
    if [[ -e "$root/ro_state/lightxdm/install-pending" || -e "$ro_home/.local/state/lightxdm/install-pending" ]]; then
      echo "non-install command wrote install-pending: $cmd_str"
      return 1
    fi
  done

  # 2. Failed install under custom XDG_STATE_HOME leaves install-pending with de=i3; successful install clears it.
  rc=0
  # shellcheck disable=SC2016  # expand inside child shell so install.sh owns errexit
  out="$(
    env -u SHELLOPTS -u SUDO_USER HOME="$home" XDG_STATE_HOME="$state" \
      USER="testuser" PATH="$bin:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$owner_file" LOGIN_FILE="$login" \
      bash -c '
        source "$1/install.sh"
        copy_dotfiles() { return 1; }
        main --de i3 --no-packages
      ' _ "$REPO_ROOT" 2>&1
  )" || rc=$?
  if [[ $rc -eq 0 || ! -f "$pending" ]] || ! grep -Fxq -- "de=i3" "$pending" || ! grep -Fxq -- "update=0" "$pending"; then
    echo "failed XDG_STATE_HOME install did not leave marker (rc=$rc, out=$out)"
    return 1
  fi

  rc=0
  out="$(
    env -u SHELLOPTS -u SUDO_USER HOME="$home" XDG_STATE_HOME="$state" \
      USER="testuser" PATH="$bin:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$owner_file" LOGIN_FILE="$login" \
      bash "$REPO_ROOT/install.sh" --de i3 --no-packages 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || -e "$pending" || ! -f "$state/lightxdm/install-choices" ]]; then
    echo "successful install left marker or failed (rc=$rc, out=$out)"
    return 1
  fi

  # 3. Successful --install-session leaves no install-pending marker.
  rc=0
  out="$(
    env -u SHELLOPTS -u SUDO_USER HOME="$home" XDG_STATE_HOME="$state" \
      USER="testuser" PATH="$bin:$STUB_BIN:$PATH" \
      MACHINE_OWNER_FILE="$owner_file" LOGIN_FILE="$login" \
      bash "$REPO_ROOT/install.sh" --install-session "$sess_dir/openbox.desktop" 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || -e "$pending" || ! -f "$state/lightxdm/install-choices" ]] ||
    ! grep -Fxq -- "de=openbox" "$state/lightxdm/install-choices"; then
    echo "successful --install-session left marker or failed (rc=$rc, out=$out)"
    return 1
  fi

  # 4. write_install_pending is best-effort on unsafe state dir (WARNING, return 0); read_install_pending rejects symlink/dir.
  mkdir -p "$root/sym_target" "$root/bad_home/.local/state/lightxdm"
  ln -s "$root/sym_target" "$root/sym_state"
  rc=0
  out="$(HOME="$home" XDG_STATE_HOME="$root/sym_state" write_install_pending i3 0 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"WARNING:"* || -e "$root/sym_target/lightxdm/install-pending" ]]; then
    echo "write_install_pending not best-effort on symlink state dir (rc=$rc, out=$out)"
    return 1
  fi
  printf 'de=i3\nupdate=0\nstarted=123\n' >"$root/outside_pending"
  ln -s "$root/outside_pending" "$root/bad_home/.local/state/lightxdm/install-pending"
  if HOME="$root/bad_home" XDG_STATE_HOME="" read_install_pending; then
    echo "read_install_pending accepted a symlink"
    return 1
  fi
  rm -f -- "$root/bad_home/.local/state/lightxdm/install-pending"
  mkdir -p "$root/bad_home/.local/state/lightxdm/install-pending"
  if HOME="$root/bad_home" XDG_STATE_HOME="" read_install_pending; then
    echo "read_install_pending accepted a directory"
    return 1
  fi
)
if pending_life_out="$(install_pending_lifecycle_case 2>&1)"; then
  pass "install-pending lifecycle: cleared on successful install/--install-session, skipped by read-only/standalone modes, best-effort write and safe read"
else
  fail "install-pending lifecycle: $pending_life_out"
fi
rm -rf "$TMP_DIR/install_pending_lifecycle"

# Case 72: ~/.config/lightxdm/.xinitrc-<id> supports custom sessions, overrides bundled templates, survives reruns, and is recognized by uninstall.sh
user_tmpl_dir="$TMP_DIR/user_templates"
ut_custom_home="$user_tmpl_dir/home_custom"
ut_override_home="$user_tmpl_dir/home_override"
ut_plain_home="$user_tmpl_dir/home_plain"
ut_reject_home="$user_tmpl_dir/home_reject"
ut_login="$user_tmpl_dir/login"
ut_polkit="$user_tmpl_dir/49-nopasswd.rules"
ut_dm_state="$user_tmpl_dir/state/disabled-display-managers"
mkdir -p "$ut_custom_home/.config/lightxdm" "$ut_override_home/.config/lightxdm" "$ut_plain_home" "$ut_reject_home/.config/lightxdm"

printf '#!/bin/sh\nexec dwm\n' >"$ut_custom_home/.config/lightxdm/.xinitrc-dwm"
ut_dwm_hash="$(sha256sum < "$ut_custom_home/.config/lightxdm/.xinitrc-dwm")"

ut_resolved_custom="$(HOME="$ut_custom_home" xinitrc_template "dwm")"
ut_resolved_fallback="$(HOME="$ut_custom_home" xinitrc_template "i3")"
if [[ "$ut_resolved_custom" == "$ut_custom_home/.config/lightxdm/.xinitrc-dwm" &&
  "$ut_resolved_fallback" == "$REPO_ROOT/dotfiles/.xinitrc-i3" ]]; then
  pass "xinitrc_template prefers ~/.config/lightxdm/.xinitrc-<id> and falls back to dotfiles/"
else
  fail "xinitrc_template resolution (custom=$ut_resolved_custom, fallback=$ut_resolved_fallback)"
fi

cp "$ut_custom_home/.config/lightxdm/.xinitrc-dwm" "$ut_reject_home/.config/lightxdm/.xinitrc-dwm"
cp "$ut_custom_home/.config/lightxdm/.xinitrc-dwm" "$ut_reject_home/.config/lightxdm/.xinitrc-Dwm"
for ut_reject_case in no-packages-missing invalid-id missing-template; do
  ut_reject_args=(--no-packages --de dwm)
  case "$ut_reject_case" in
    no-packages-missing) ut_reject_args=(--de dwm) ;;
    invalid-id) ut_reject_args=(--no-packages --de Dwm) ;;
    missing-template) ut_reject_args=(--no-packages --de awesome) ;;
  esac
  : >"$STUB_LOG"
  set +e
  output="$(HOME="$ut_reject_home" run_main_with_stubs "$sudo_pw_dir" "${ut_reject_args[@]}" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"Unsupported desktop environment:"* && ! -s "$STUB_LOG" ]]; then
    pass "main rejects ~/.config/lightxdm custom session when $ut_reject_case"
  else
    fail "main ~/.config/lightxdm rejection ($ut_reject_case, status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
done

printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$ut_login"
set +e
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$ut_custom_home" \
    PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
    USER="testuser" \
    LOGIN_FILE="$ut_login" \
    POLKIT_RULE_DEST="$ut_polkit" \
    DISPLAY_MANAGER_LINK="$user_tmpl_dir/display-manager.service" \
    DM_STATE_FILE="$ut_dm_state" \
    bash "$REPO_ROOT/install.sh" --no-packages --de dwm 2>&1
)"
status=$?
set -e
if [[ $status -eq 0 && ! -e "$REPO_ROOT/dotfiles/.xinitrc-dwm" ]] &&
  [[ -x "$ut_custom_home/.xinitrc" && ! -L "$ut_custom_home/.xinitrc" ]] &&
  [[ ! -e "$ut_custom_home/.local/state/lightxdm/install-pending" ]] &&
  [[ "$(sha256sum < "$ut_custom_home/.xinitrc")" == "$ut_dwm_hash" ]] &&
  [[ -f "$ut_custom_home/.xinitrc.lightxdm.absent" && ! -e "$ut_custom_home/.xinitrc.lightxdm.bak" && ! -e "$ut_custom_home/.xinitrc.lightxdm-edited" ]] &&
  [[ "$(sha256sum < "$ut_custom_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_dwm_hash" ]]; then
  pass "install.sh --no-packages --de dwm installs ~/.config/lightxdm/.xinitrc-dwm without touching checkout"
else
  fail "install.sh custom ~/.config/lightxdm/.xinitrc-dwm (status=$status, output=$output)"
fi

set +e
output="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$ut_custom_home" \
    PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
    USER="testuser" \
    LOGIN_FILE="$ut_login" \
    POLKIT_RULE_DEST="$ut_polkit" \
    DISPLAY_MANAGER_LINK="$user_tmpl_dir/display-manager.service" \
    DM_STATE_FILE="$ut_dm_state" \
    bash "$REPO_ROOT/install.sh" --de dwm --no-packages 2>&1
)"
status_rerun=$?
set -e
(
  export HOME="$ut_custom_home"
  export USER="testuser"
  copy_dotfiles "i3" 2>/dev/null
  copy_dotfiles "dwm" 2>/dev/null
)
if [[ $status_rerun -eq 0 ]] &&
  [[ "$(sha256sum < "$ut_custom_home/.xinitrc")" == "$ut_dwm_hash" ]] &&
  [[ ! -e "$ut_custom_home/.xinitrc.lightxdm-edited" && ! -e "$ut_custom_home/.xinitrc.lightxdm.bak" ]] &&
  [[ "$(sha256sum < "$ut_custom_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_dwm_hash" ]]; then
  pass "rerunning install/copy_dotfiles with ~/.config/lightxdm template does not create .xinitrc.lightxdm-edited"
else
  fail "rerun with ~/.config/lightxdm template (status=$status_rerun, output=$output)"
fi

printf '# pre-existing user xinitrc\n' >"$ut_override_home/.xinitrc"
printf '#!/bin/sh\nexec i3 --shmlog-size=0\n' >"$ut_override_home/.config/lightxdm/.xinitrc-i3"
ut_i3_override_hash="$(sha256sum < "$ut_override_home/.config/lightxdm/.xinitrc-i3")"
ut_missing_bundled_dir="$user_tmpl_dir/missing_bundled"
mkdir -p "$ut_missing_bundled_dir"
cp -R "$REPO_ROOT/dotfiles" "$REPO_ROOT/polkit" "$ut_missing_bundled_dir/"
rm "$ut_missing_bundled_dir/dotfiles/.xinitrc-i3"

rm -f "$LOGIN_FILE" "${LOGIN_FILE}.lightxdm.bak" "$POLKIT_RULE_DEST" "${POLKIT_RULE_DEST}.lightxdm.bak" "${POLKIT_RULE_DEST}.lightxdm.absent"
write_stock_login
set +e
output="$(
  # shellcheck disable=SC2034  # main uses SCRIPT_DIR from the sourced installer
  SCRIPT_DIR="$ut_missing_bundled_dir"
  export HOME="$ut_override_home"
  export PATH="$sudo_pw_dir:$STUB_BIN:$PATH"
  export USER="testuser"
  unset SUDO_USER
  main --de i3 2>&1
)"
status_override_missing=$?
set -e
(
  export HOME="$ut_override_home"
  export USER="testuser"
  copy_dotfiles "i3" 2>/dev/null
)
(
  export HOME="$ut_plain_home"
  export USER="testuser"
  copy_dotfiles "i3" 2>/dev/null
)
if [[ $status_override_missing -eq 0 ]] &&
  [[ -x "$ut_override_home/.xinitrc" ]] &&
  [[ "$(sha256sum < "$ut_override_home/.xinitrc")" == "$ut_i3_override_hash" ]] &&
  [[ "$(sha256sum < "$ut_override_home/.xinitrc")" != "$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-i3")" ]] &&
  [[ -f "$ut_override_home/.xinitrc.lightxdm.bak" && "$(cat "$ut_override_home/.xinitrc.lightxdm.bak")" == "# pre-existing user xinitrc" ]] &&
  [[ ! -e "$ut_override_home/.xinitrc.lightxdm-edited" ]] &&
  [[ ! -e "$ut_plain_home/.config/lightxdm" ]]; then
  pass "A user .config/lightxdm/.xinitrc-i3 overrides dotfiles/.xinitrc-i3 without creating ~/.config/lightxdm when absent"
else
  fail "user .config/lightxdm/.xinitrc-i3 override (status=$status_override_missing, output=$output)"
fi

if [[ $EUID -eq 0 ]]; then
  ut_uninstall_runner=(bash)
elif [[ $can_unshare -eq 1 ]]; then
  ut_uninstall_runner=(unshare -r bash)
else
  ut_uninstall_runner=()
fi
if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
  skip "uninstall.sh handles ~/.config/lightxdm templates (unshare -r unavailable)"
else
  set +e
  out_ut_custom="$(
    env TARGET_HOME="$ut_custom_home" \
      LOGIN_FILE="$user_tmpl_dir/u_login1" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_polkit1" \
      DM_STATE_FILE="$user_tmpl_dir/u_dm1" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  st_ut_custom=$?
  out_ut_override="$(
    env TARGET_HOME="$ut_override_home" \
      LOGIN_FILE="$user_tmpl_dir/u_login2" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_polkit2" \
      DM_STATE_FILE="$user_tmpl_dir/u_dm2" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  st_ut_override=$?
  set -e
  if [[ $st_ut_custom -eq 0 && $st_ut_override -eq 0 ]] &&
    [[ ! -e "$ut_custom_home/.xinitrc" && ! -L "$ut_custom_home/.xinitrc" ]] &&
    [[ ! -e "$ut_custom_home/.xinitrc.lightxdm.absent" && ! -e "$ut_custom_home/.xinitrc.lightxdm-edited" ]] &&
    [[ -f "$ut_custom_home/.config/lightxdm/.xinitrc-dwm" && "$(sha256sum < "$ut_custom_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_dwm_hash" ]] &&
    [[ -f "$ut_override_home/.xinitrc" && "$(cat "$ut_override_home/.xinitrc")" == "# pre-existing user xinitrc" ]] &&
    [[ ! -e "$ut_override_home/.xinitrc.lightxdm.bak" && ! -e "$ut_override_home/.xinitrc.lightxdm-edited" ]] &&
    [[ -f "$ut_override_home/.config/lightxdm/.xinitrc-i3" && "$(sha256sum < "$ut_override_home/.config/lightxdm/.xinitrc-i3")" == "$ut_i3_override_hash" ]]; then
    pass "uninstall.sh removes or restores ~/.xinitrc installed from ~/.config/lightxdm and leaves ~/.config/lightxdm intact"
  else
    fail "uninstall.sh ~/.config/lightxdm templates (c=$st_ut_custom:$out_ut_custom | o=$st_ut_override:$out_ut_override)"
  fi
fi

# Case 72b: a user template pointing to ~/.xinitrc must not identify it as a lightXDM file
for ut_link_de in xfce dwm; do
  ut_link_dir="$user_tmpl_dir/link_$ut_link_de"
  ut_link_home="$ut_link_dir/home"
  mkdir -p "$ut_link_home/.config/lightxdm"
  printf '# user xinitrc\nexec dwm\n' >"$ut_link_home/.xinitrc"
  ut_link_hash="$(sha256sum < "$ut_link_home/.xinitrc")"
  ln -s ../../.xinitrc "$ut_link_home/.config/lightxdm/.xinitrc-dwm"
  write_stock_login "$ut_link_dir/login"
  set +e
  output="$(
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$ut_link_home" \
      PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
      USER="testuser" \
      LOGIN_FILE="$ut_link_dir/login" \
      POLKIT_RULE_DEST="$ut_link_dir/polkit" \
      DISPLAY_MANAGER_LINK="$ut_link_dir/display-manager.service" \
      DM_STATE_FILE="$ut_link_dir/state/disabled-display-managers" \
      bash "$REPO_ROOT/install.sh" --no-packages --de "$ut_link_de" 2>&1
  )"
  status=$?
  set -e
  if [[ "$ut_link_de" == xfce ]]; then
    if [[ $status -eq 0 && -f "$ut_link_home/.xinitrc.lightxdm.bak" ]] &&
      [[ "$(sha256sum < "$ut_link_home/.xinitrc.lightxdm.bak")" == "$ut_link_hash" ]] &&
      [[ "$(sha256sum < "$ut_link_home/.xinitrc")" == "$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-xfce")" ]]; then
      pass "install.sh backs up ~/.xinitrc when another session's user template links to it"
    else
      fail "install.sh backup with linked user template (status=$status, output=$output)"
    fi
  else
    if [[ $status -eq 1 && "$output" == *"template for dwm is ~/.xinitrc itself"* && ! -L "$ut_link_home/.xinitrc" ]] &&
      [[ "$(sha256sum < "$ut_link_home/.xinitrc")" == "$ut_link_hash" ]] &&
      [[ "$ut_link_home/.config/lightxdm/.xinitrc-dwm" -ef "$ut_link_home/.xinitrc" ]] &&
      [[ ! -e "$ut_link_home/.xinitrc.lightxdm.bak" && ! -e "$ut_link_home/.xinitrc.lightxdm.absent" && ! -e "$ut_link_home/.xinitrc.lightxdm-edited" ]]; then
      pass "install.sh rejects a user template pointing to ~/.xinitrc without changing ~/.xinitrc"
    else
      fail "install.sh rejects self template (status=$status, output=$output)"
    fi
  fi
done

if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
  skip "uninstall.sh keeps ~/.xinitrc when a user template links to it (unshare -r unavailable)"
else
  ut_link_keep_home="$user_tmpl_dir/home_link_keep"
  mkdir -p "$ut_link_keep_home/.config/lightxdm"
  printf '# user xinitrc\nexec dwm\n' >"$ut_link_keep_home/.xinitrc"
  ut_link_keep_hash="$(sha256sum < "$ut_link_keep_home/.xinitrc")"
  ln -s ../../.xinitrc "$ut_link_keep_home/.config/lightxdm/.xinitrc-dwm"
  set +e
  output="$(
    env TARGET_HOME="$ut_link_keep_home" \
      LOGIN_FILE="$user_tmpl_dir/u_link_login" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_link_polkit" \
      DM_STATE_FILE="$user_tmpl_dir/u_link_dm" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && -f "$ut_link_keep_home/.xinitrc" ]] &&
    [[ "$(sha256sum < "$ut_link_keep_home/.xinitrc")" == "$ut_link_keep_hash" ]] &&
    [[ -L "$ut_link_keep_home/.config/lightxdm/.xinitrc-dwm" && "$ut_link_keep_home/.config/lightxdm/.xinitrc-dwm" -ef "$ut_link_keep_home/.xinitrc" ]]; then
    pass "uninstall.sh keeps ~/.xinitrc when a user template links to it"
  else
    fail "uninstall.sh with linked user template (status=$status, output=$output)"
  fi

  # With an install marker, user templates count; the linked one must still not match ~/.xinitrc itself.
  ut_link_marker_home="$user_tmpl_dir/home_link_marker"
  mkdir -p "$ut_link_marker_home/.config/lightxdm"
  printf '# user xinitrc\nexec dwm\n' >"$ut_link_marker_home/.xinitrc"
  : >"$ut_link_marker_home/.xinitrc.lightxdm.absent"
  ln -s ../../.xinitrc "$ut_link_marker_home/.config/lightxdm/.xinitrc-dwm"
  set +e
  output="$(
    env TARGET_HOME="$ut_link_marker_home" \
      LOGIN_FILE="$user_tmpl_dir/u_link_marker_login" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_link_marker_polkit" \
      DM_STATE_FILE="$user_tmpl_dir/u_link_marker_dm" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && -f "$ut_link_marker_home/.xinitrc.lightxdm-edited" ]] &&
    [[ "$(sha256sum < "$ut_link_marker_home/.xinitrc.lightxdm-edited")" == "$ut_link_keep_hash" ]]; then
    pass "uninstall.sh saves a marker-backed ~/.xinitrc that a user template links to instead of deleting it"
  else
    fail "uninstall.sh with marker and linked user template (status=$status, output=$output)"
  fi
fi

# A ~/.xinitrc symlink to the selected user or bundled template is replaced and restored
for ut_selected_kind in user bundled; do
  ut_selected_dir="$user_tmpl_dir/selected_$ut_selected_kind"
  ut_selected_home="$ut_selected_dir/home"
  mkdir -p "$ut_selected_home/.config/lightxdm"
  if [[ "$ut_selected_kind" == user ]]; then
    ut_selected_de=dwm
    ut_selected_target=.config/lightxdm/.xinitrc-dwm
    printf '#!/bin/sh\nexec dwm\n' >"$ut_selected_home/$ut_selected_target"
    ut_selected_template="$ut_selected_home/$ut_selected_target"
  else
    ut_selected_de=xfce
    ut_selected_target="$REPO_ROOT/dotfiles/.xinitrc-xfce"
    ut_selected_template="$ut_selected_target"
  fi
  ut_selected_hash="$(sha256sum < "$ut_selected_template")"
  ln -s "$ut_selected_target" "$ut_selected_home/.xinitrc"
  write_stock_login "$ut_selected_dir/login"
  set +e
  output="$(
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$ut_selected_home" \
      PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
      USER="testuser" \
      LOGIN_FILE="$ut_selected_dir/login" \
      POLKIT_RULE_DEST="$ut_selected_dir/polkit" \
      DISPLAY_MANAGER_LINK="$ut_selected_dir/display-manager.service" \
      DM_STATE_FILE="$ut_selected_dir/state/disabled-display-managers" \
      bash "$REPO_ROOT/install.sh" --no-packages --de "$ut_selected_de" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && -x "$ut_selected_home/.xinitrc" && ! -L "$ut_selected_home/.xinitrc" ]] &&
    [[ "$(sha256sum < "$ut_selected_home/.xinitrc")" == "$ut_selected_hash" ]] &&
    [[ -L "$ut_selected_home/.xinitrc.lightxdm.bak" && "$(readlink "$ut_selected_home/.xinitrc.lightxdm.bak")" == "$ut_selected_target" ]] &&
    [[ "$(sha256sum < "$ut_selected_template")" == "$ut_selected_hash" ]]; then
    pass "install.sh replaces ~/.xinitrc linked to the selected $ut_selected_kind template and backs up the link"
  else
    fail "install.sh with ~/.xinitrc linked to selected $ut_selected_kind template (status=$status, output=$output)"
  fi
  if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
    skip "uninstall.sh restores ~/.xinitrc linked to selected $ut_selected_kind template (unshare -r unavailable)"
  else
    set +e
    output="$(
      env TARGET_HOME="$ut_selected_home" \
        LOGIN_FILE="$ut_selected_dir/u_login" \
        OVERRIDE_DIR="$ut_selected_dir/getty.d" \
        POLKIT_RULE="$ut_selected_dir/u_polkit" \
        DM_STATE_FILE="$ut_selected_dir/u_dm" \
        "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
    )"
    status=$?
    set -e
    if [[ $status -eq 0 && -L "$ut_selected_home/.xinitrc" && "$(readlink "$ut_selected_home/.xinitrc")" == "$ut_selected_target" ]] &&
      [[ ! -e "$ut_selected_home/.xinitrc.lightxdm.bak" && ! -L "$ut_selected_home/.xinitrc.lightxdm.bak" ]] &&
      [[ "$(sha256sum < "$ut_selected_template")" == "$ut_selected_hash" ]]; then
      pass "uninstall.sh restores ~/.xinitrc linked to selected $ut_selected_kind template"
    else
      fail "uninstall.sh with ~/.xinitrc linked to selected $ut_selected_kind template (status=$status, output=$output)"
    fi
  fi
done

# Case 72c: a pre-existing ~/.xinitrc copied to ~/.config/lightxdm is backed up on first install, restored by uninstall, and kept without markers
for ut_copy_de in xfce dwm; do
  ut_copy_dir="$user_tmpl_dir/copy_$ut_copy_de"
  ut_copy_home="$ut_copy_dir/home"
  mkdir -p "$ut_copy_home/.config/lightxdm"
  printf '#!/bin/sh\nexec dwm\n' >"$ut_copy_home/.xinitrc"
  ut_copy_hash="$(sha256sum < "$ut_copy_home/.xinitrc")"
  cp "$ut_copy_home/.xinitrc" "$ut_copy_home/.config/lightxdm/.xinitrc-dwm"
  write_stock_login "$ut_copy_dir/login"
  set +e
  output="$(
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$ut_copy_home" \
      PATH="$sudo_pw_dir:$STUB_BIN:$PATH" \
      USER="testuser" \
      LOGIN_FILE="$ut_copy_dir/login" \
      POLKIT_RULE_DEST="$ut_copy_dir/polkit" \
      DISPLAY_MANAGER_LINK="$ut_copy_dir/display-manager.service" \
      DM_STATE_FILE="$ut_copy_dir/state/disabled-display-managers" \
      bash "$REPO_ROOT/install.sh" --no-packages --de "$ut_copy_de" 2>&1
  )"
  status=$?
  set -e
  (
    export HOME="$ut_copy_home"
    export USER="testuser"
    copy_dotfiles "$ut_copy_de" 2>/dev/null
  )
  ut_expected_installed_hash="$ut_copy_hash"
  if [[ "$ut_copy_de" == "xfce" ]]; then
    ut_expected_installed_hash="$(sha256sum < "$REPO_ROOT/dotfiles/.xinitrc-xfce")"
  fi
  if [[ $status -eq 0 && -f "$ut_copy_home/.xinitrc.lightxdm.bak" ]] &&
    [[ "$(sha256sum < "$ut_copy_home/.xinitrc.lightxdm.bak")" == "$ut_copy_hash" ]] &&
    [[ "$(sha256sum < "$ut_copy_home/.xinitrc")" == "$ut_expected_installed_hash" ]] &&
    [[ ! -e "$ut_copy_home/.xinitrc.lightxdm.absent" && ! -e "$ut_copy_home/.xinitrc.lightxdm-edited" ]]; then
    pass "install.sh backs up pre-existing ~/.xinitrc equal to user template (--de $ut_copy_de)"
  else
    fail "install.sh backup with copied user template (--de $ut_copy_de, status=$status, output=$output)"
  fi

  if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
    skip "uninstall.sh restores ~/.xinitrc backed up despite matching user template (--de $ut_copy_de; unshare -r unavailable)"
  else
    set +e
    out_u1="$(
      env TARGET_HOME="$ut_copy_home" \
        LOGIN_FILE="$ut_copy_dir/u_login" \
        OVERRIDE_DIR="$ut_copy_dir/getty.d" \
        POLKIT_RULE="$ut_copy_dir/u_polkit" \
        DM_STATE_FILE="$ut_copy_dir/u_dm" \
        "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
    )"
    st_u1=$?
    out_u2="$(
      env TARGET_HOME="$ut_copy_home" \
        LOGIN_FILE="$ut_copy_dir/u_login" \
        OVERRIDE_DIR="$ut_copy_dir/getty.d" \
        POLKIT_RULE="$ut_copy_dir/u_polkit" \
        DM_STATE_FILE="$ut_copy_dir/u_dm" \
        "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
    )"
    st_u2=$?
    set -e
    if [[ $st_u1 -eq 0 && $st_u2 -eq 0 && -f "$ut_copy_home/.xinitrc" ]] &&
      [[ "$(sha256sum < "$ut_copy_home/.xinitrc")" == "$ut_copy_hash" ]] &&
      [[ ! -e "$ut_copy_home/.xinitrc.lightxdm.bak" && ! -e "$ut_copy_home/.xinitrc.lightxdm.absent" && ! -e "$ut_copy_home/.xinitrc.lightxdm-edited" ]] &&
      [[ -f "$ut_copy_home/.config/lightxdm/.xinitrc-dwm" && "$(sha256sum < "$ut_copy_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_copy_hash" ]] &&
      [[ "$out_u2" == *"Keeping $ut_copy_home/.xinitrc"* ]]; then
      pass "uninstall.sh restores ~/.xinitrc equal to user template and keeps it on repeat uninstall (--de $ut_copy_de)"
    else
      fail "uninstall.sh restore/keep with copied user template (--de $ut_copy_de, s1=$st_u1:$out_u1 | s2=$st_u2:$out_u2)"
    fi
  fi
done

if [[ ${#ut_uninstall_runner[@]} -eq 0 ]]; then
  skip "uninstall.sh keeps pre-existing ~/.xinitrc copied to ~/.config/lightxdm when no markers exist (unshare -r unavailable)"
else
  ut_nomarker_home="$user_tmpl_dir/home_copy_nomarker"
  mkdir -p "$ut_nomarker_home/.config/lightxdm"
  printf '#!/bin/sh\nexec dwm\n' >"$ut_nomarker_home/.xinitrc"
  ut_nomarker_hash="$(sha256sum < "$ut_nomarker_home/.xinitrc")"
  cp "$ut_nomarker_home/.xinitrc" "$ut_nomarker_home/.config/lightxdm/.xinitrc-dwm"
  set +e
  output="$(
    env TARGET_HOME="$ut_nomarker_home" \
      LOGIN_FILE="$user_tmpl_dir/u_nm_login" \
      OVERRIDE_DIR="$user_tmpl_dir/getty.d" \
      POLKIT_RULE="$user_tmpl_dir/u_nm_polkit" \
      DM_STATE_FILE="$user_tmpl_dir/u_nm_dm" \
      "${ut_uninstall_runner[@]}" "$REPO_ROOT/uninstall.sh" 2>&1
  )"
  status=$?
  set -e
  if [[ $status -eq 0 && -f "$ut_nomarker_home/.xinitrc" ]] &&
    [[ "$(sha256sum < "$ut_nomarker_home/.xinitrc")" == "$ut_nomarker_hash" ]] &&
    [[ -f "$ut_nomarker_home/.config/lightxdm/.xinitrc-dwm" && "$(sha256sum < "$ut_nomarker_home/.config/lightxdm/.xinitrc-dwm")" == "$ut_nomarker_hash" ]] &&
    [[ ! -e "$ut_nomarker_home/.xinitrc.lightxdm-edited" ]] &&
    [[ "$output" == *"Keeping $ut_nomarker_home/.xinitrc"* ]]; then
    pass "uninstall.sh keeps ~/.xinitrc equal to user template when no markers exist"
  else
    fail "uninstall.sh no-marker copied user template (status=$status, output=$output)"
  fi
fi

# Case 73: --list-packages prints the package set one per line without sudo, root/wheel checks, or side effects
help_list_pkgs_out="$(HOME="$help_home" bash "$REPO_ROOT/install.sh" --help 2>&1)"
if [[ "$help_list_pkgs_out" == *"--list-packages"* ]]; then
  pass "install.sh --help documents --list-packages"
else
  fail "install.sh --help missing --list-packages (output=$help_list_pkgs_out)"
fi

lp_dir="$TMP_DIR/list_packages"
lp_home="$lp_dir/home"
lp_bin="$lp_dir/bin"
lp_no_sudo_bin="$lp_dir/no_sudo_bin"
lp_login="$lp_dir/login"
lp_polkit="$lp_dir/49-nopasswd.rules"
lp_dm_state="$lp_dir/state/disabled-display-managers"
lp_out_file="$lp_dir/stdout"
lp_err="$lp_dir/stderr"
mkdir -p "$lp_home/.config/lightxdm" "$lp_bin" "$lp_no_sudo_bin"
printf '#!/bin/sh\nexec dwm\n' >"$lp_home/.config/lightxdm/.xinitrc-dwm"
lp_dwm_hash="$(sha256sum < "$lp_home/.config/lightxdm/.xinitrc-dwm")"
printf '# untouched login\n' >"$lp_login"
lp_login_hash="$(sha256sum < "$lp_login")"

cat >"$lp_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"${STUB_LOG:-/dev/null}"
exit 1
EOF
cat >"$lp_bin/id" <<'EOF'
#!/usr/bin/env bash
echo "id $*" >>"${STUB_LOG:-/dev/null}"
echo "users"
EOF
chmod +x "$lp_bin/sudo" "$lp_bin/id"
for lp_tool in bash dirname; do
  ln -sf "$(command -v "$lp_tool")" "$lp_no_sudo_bin/$lp_tool"
done
ln -sf "$lp_bin/id" "$lp_no_sudo_bin/id"
ln -sf "$STUB_BIN/pacman" "$lp_no_sudo_bin/pacman"
ln -sf "$STUB_BIN/systemctl" "$lp_no_sudo_bin/systemctl"

for spec in "${de_pkg_specs[@]}"; do
  IFS='|' read -r lp_de _ lp_de_pkgs <<<"$spec"
  lp_base_pkgs="$expected_base_pkgs"
  case "$lp_de" in
    plasma | gnome | budgie) lp_base_pkgs="$expected_wayland_base_pkgs" ;;
  esac
  read -r -a lp_expected_arr <<<"$lp_base_pkgs $lp_de_pkgs"
  lp_expected_out="$(printf '%s\n' "${lp_expected_arr[@]}")"
  lp_expected_sum="$(printf '%s\n' "${lp_expected_arr[@]}" | sha256sum)"

  lp_no_kr_arr=()
  for lp_pkg in "${lp_expected_arr[@]}"; do
    case "$lp_pkg" in
      gnome-keyring | kwallet-pam) ;;
      *) lp_no_kr_arr+=("$lp_pkg") ;;
    esac
  done
  lp_expected_no_kr_out="$(printf '%s\n' "${lp_no_kr_arr[@]}")"
  lp_expected_no_kr_sum="$(printf '%s\n' "${lp_no_kr_arr[@]}" | sha256sum)"

  : >"$STUB_LOG"
  : >"$lp_out_file"
  : >"$lp_err"
  set +e
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$lp_home" \
    PATH="$lp_bin:$STUB_BIN:$PATH" \
    USER="plainuser" \
    LOGIN_FILE="$lp_login" \
    POLKIT_RULE_DEST="$lp_polkit" \
    DISPLAY_MANAGER_LINK="$lp_dir/display-manager.service" \
    DM_STATE_FILE="$lp_dm_state" \
    bash "$REPO_ROOT/install.sh" --list-packages --de "$lp_de" >"$lp_out_file" 2>"$lp_err"
  lp_status=$?
  set -e
  lp_out="$(cat "$lp_out_file")"
  lp_stderr="$(cat "$lp_err")"
  if [[ $lp_status -eq 0 && "$lp_out" == "$lp_expected_out" &&
    "$(sha256sum < "$lp_out_file")" == "$lp_expected_sum" &&
    -z "$lp_stderr" && ! -s "$STUB_LOG" ]] &&
    [[ ! -e "$lp_home/.bash_profile" && ! -e "$lp_home/.xinitrc" && ! -e "$lp_polkit" && ! -e "$lp_dm_state" ]] &&
    [[ "$(sha256sum < "$lp_login")" == "$lp_login_hash" ]] &&
    [[ "$(sha256sum < "$lp_home/.config/lightxdm/.xinitrc-dwm")" == "$lp_dwm_hash" ]]; then
    pass "install.sh --list-packages --de $lp_de prints exact package list without stubs or side effects"
  else
    fail "install.sh --list-packages --de $lp_de (status=$lp_status, out=$lp_out, err=$lp_stderr, log=$(cat "$STUB_LOG"))"
  fi

  for lp_kr_flags in "--list-packages --no-keyring --de $lp_de" "--de $lp_de --no-keyring --list-packages"; do
    read -r -a lp_kr_args <<<"$lp_kr_flags"
    : >"$STUB_LOG"
    : >"$lp_out_file"
    : >"$lp_err"
    set +e
    env -u SHELLOPTS -u SUDO_USER \
      HOME="$lp_home" \
      PATH="$lp_bin:$STUB_BIN:$PATH" \
      USER="plainuser" \
      LOGIN_FILE="$lp_login" \
      POLKIT_RULE_DEST="$lp_polkit" \
      DISPLAY_MANAGER_LINK="$lp_dir/display-manager.service" \
      DM_STATE_FILE="$lp_dm_state" \
      bash "$REPO_ROOT/install.sh" "${lp_kr_args[@]}" >"$lp_out_file" 2>"$lp_err"
    lp_kr_status=$?
    set -e
    lp_kr_out="$(cat "$lp_out_file")"
    lp_kr_stderr="$(cat "$lp_err")"
    if [[ $lp_kr_status -eq 0 && "$lp_kr_out" == "$lp_expected_no_kr_out" &&
      "$(sha256sum < "$lp_out_file")" == "$lp_expected_no_kr_sum" &&
      "$lp_kr_out" != *"gnome-keyring"* && "$lp_kr_out" != *"kwallet-pam"* &&
      -z "$lp_kr_stderr" && ! -s "$STUB_LOG" ]]; then
      pass "install.sh $lp_kr_flags omits keyring packages and calls no stub"
    else
      fail "install.sh $lp_kr_flags (status=$lp_kr_status, out=$lp_kr_out, err=$lp_kr_stderr, log=$(cat "$STUB_LOG"))"
    fi
  done

  : >"$STUB_LOG"
  set +e
  STUB_PACMAN_MISSING="${lp_expected_arr[*]}" install_packages "$lp_de" 2>/dev/null
  lp_inst_status=$?
  set -e
  lp_inst_log="$(cat "$STUB_LOG")"
  if [[ $lp_inst_status -eq 0 ]] && grep -Fxq -- "pacman -S --needed --noconfirm ${lp_expected_arr[*]}" "$STUB_LOG"; then
    pass "install_packages $lp_de passes the exact listed packages to pacman"
  else
    fail "install_packages $lp_de vs list_packages (status=$lp_inst_status, log=$lp_inst_log)"
  fi
done

: >"$STUB_LOG"
: >"$lp_err"
set +e
lp_nosudo_out="$(
  env -u SHELLOPTS -u SUDO_USER \
    HOME="$lp_home" \
    PATH="$lp_no_sudo_bin" \
    USER="plainuser" \
    "$lp_no_sudo_bin/bash" "$REPO_ROOT/install.sh" --list-packages --de i3 2>"$lp_err"
)"
lp_nosudo_status=$?
lp_stub_main_out="$(STUB_DETECTED_DE=xfce run_main_with_stubs "$lp_bin" --list-packages --de i3 2>>"$lp_err")"
lp_stub_main_status=$?
set -e
lp_expected_i3="$(printf '%s\n' xorg-server xorg-xinit udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc i3 xterm dex gnome-keyring polkit-gnome)"
if [[ $lp_nosudo_status -eq 0 && $lp_stub_main_status -eq 0 &&
  "$lp_nosudo_out" == "$lp_expected_i3" && "$lp_stub_main_out" == "$lp_expected_i3" &&
  ! -s "$lp_err" && ! -s "$STUB_LOG" ]]; then
  pass "--list-packages --de i3 succeeds without sudo or wheel membership and via main"
else
  fail "--list-packages without sudo/wheel (ns=$lp_nosudo_status:$lp_nosudo_out | main=$lp_stub_main_status:$lp_stub_main_out | err=$(cat "$lp_err") | log=$(cat "$STUB_LOG"))"
fi

if [[ $can_unshare -eq 0 ]]; then
  skip "--list-packages --de xfce exits 0 as root before check_root (unshare -r unavailable)"
else
  : >"$STUB_LOG"
  : >"$lp_err"
  set +e
  lp_root_out="$(PATH="$lp_bin:$STUB_BIN:$PATH" unshare -r bash "$REPO_ROOT/install.sh" --list-packages --de xfce 2>"$lp_err")"
  lp_root_status=$?
  set -e
  lp_expected_xfce="$(printf '%s\n' xorg-server xorg-xinit udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc xfce4 xfce4-session xfce4-terminal gnome-keyring polkit-gnome)"
  if [[ $lp_root_status -eq 0 && "$lp_root_out" == "$lp_expected_xfce" && ! -s "$lp_err" && ! -s "$STUB_LOG" ]]; then
    pass "--list-packages --de xfce exits 0 before check_root even when EUID is 0"
  else
    fail "--list-packages as root (status=$lp_root_status, out=$lp_root_out, err=$(cat "$lp_err"), log=$(cat "$STUB_LOG"))"
  fi
fi

for lp_missing_de_flags in "--list-packages" "--list-packages --no-keyring"; do
  read -r -a lp_missing_de_args <<<"$lp_missing_de_flags"
  : >"$STUB_LOG"
  : >"$lp_err"
  set +e
  lp_miss_out="$(HOME="$lp_home" run_main_with_stubs "$sudo_pw_dir" "${lp_missing_de_args[@]}" 2>"$lp_err")"
  lp_miss_status=$?
  set -e
  lp_miss_err="$(cat "$lp_err")"
  if [[ $lp_miss_status -eq 1 && -z "$lp_miss_out" && "$lp_miss_err" == *"--de"* && ! -s "$STUB_LOG" ]]; then
    pass "main $lp_missing_de_flags fails without --de before running any checks or stubs"
  else
    fail "main $lp_missing_de_flags (status=$lp_miss_status, out=$lp_miss_out, err=$lp_miss_err, log=$(cat "$STUB_LOG"))"
  fi
done

for lp_wayland_de in gnome budgie; do
  : >"$STUB_LOG"
  : >"$lp_err"
  set +e
  lp_wl_out="$(HOME="$lp_home" run_main_with_stubs "$sudo_pw_dir" --list-packages --de "$lp_wayland_de" 2>"$lp_err")"
  lp_wl_status=$?
  set -e
  lp_wl_err="$(cat "$lp_err")"
  if [[ $lp_wl_status -eq 0 && "$lp_wl_out" == "$(list_packages "$lp_wayland_de")" &&
    -z "$lp_wl_err" && ! -s "$STUB_LOG" ]] &&
    ! grep -Eq '^xorg-(server|xinit)$' <<<"$lp_wl_out"; then
    pass "main --list-packages --de $lp_wayland_de lists Wayland packages before sudo -v"
  else
    fail "main --list-packages --de $lp_wayland_de (status=$lp_wl_status, out=$lp_wl_out, err=$lp_wl_err, log=$(cat "$STUB_LOG"))"
  fi
done

for lp_bad_case in custom custom-no-packages unknown empty; do
  lp_bad_args=(--list-packages --de dwm)
  case "$lp_bad_case" in
    custom-no-packages) lp_bad_args=(--list-packages --no-packages --de dwm) ;;
    unknown) lp_bad_args=(--list-packages --de bogus) ;;
    empty) lp_bad_args=(--list-packages --de "") ;;
  esac
  : >"$STUB_LOG"
  : >"$lp_err"
  set +e
  lp_bad_out="$(HOME="$lp_home" run_main_with_stubs "$sudo_pw_dir" "${lp_bad_args[@]}" 2>"$lp_err")"
  lp_bad_status=$?
  set -e
  lp_bad_err="$(cat "$lp_err")"
  if [[ $lp_bad_status -eq 1 && -z "$lp_bad_out" && "$lp_bad_err" == *"Unsupported desktop environment:"* && ! -s "$STUB_LOG" ]]; then
    pass "main rejects non-built-in --list-packages target ($lp_bad_case) before sudo -v"
  else
    fail "main --list-packages rejection ($lp_bad_case, status=$lp_bad_status, out=$lp_bad_out, err=$lp_bad_err, log=$(cat "$STUB_LOG"))"
  fi
done

# Dry-run resolves the same destinations as a real install without changing its inputs.
dr_dir="$TMP_DIR/dry_run"
dr_bin="$dr_dir/bin"
mkdir -p "$dr_bin"
cat >"$dr_bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >>"$STUB_LOG"
[[ "${1:-}" == -v ]] && exit 0
exec "$@"
EOF
cat >"$dr_bin/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "systemctl $*" >>"$STUB_LOG"
case "$1" in
  list-unit-files)
    printf '%s\n' 'sddm.service enabled' 'lightdm.service disabled' 'gdm.service static' 'lxdm.service enabled'
    ;;
  is-enabled)
    case "$2" in
      sddm.service | lxdm.service | getty@tty1.service) echo enabled ;;
      *) echo disabled; exit 1 ;;
    esac
    ;;
  disable) exit 0 ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$dr_bin/sudo" "$dr_bin/systemctl"

# Invalid backend options must stop before privilege checks or any changes.
kr_reject_dir="$dr_dir/keyring-validation"
mkdir -p "$kr_reject_dir/home/.config/lightxdm" "$kr_reject_dir/system"
printf '#!/bin/bash\nexec i3\n' >"$kr_reject_dir/home/.config/lightxdm/.xinitrc-custom-keyring"
printf '#%%PAM-1.0\n' >"$kr_reject_dir/system/login"
cp -a "$kr_reject_dir/home" "$kr_reject_dir/home-before"
cp -a "$kr_reject_dir/system" "$kr_reject_dir/system-before"
for kr_reject_case in plasma gnome xfce lxqt lxde mate cinnamon budgie i3 builtin-gnome builtin-list builtin-preview \
  conflict conflict-reversed no-id missing empty invalid init-template packages; do
  kr_reject_args=(--de custom-keyring --no-packages)
  case "$kr_reject_case" in
    plasma | gnome | xfce | lxqt | lxde | mate | cinnamon | budgie | i3)
      kr_reject_args=(--de "$kr_reject_case" --no-packages --keyring kwallet)
      kr_reject_message='--keyring is only for custom ids'
      ;;
    builtin-gnome | builtin-list | builtin-preview)
      kr_reject_args=(--de i3 --keyring gnome)
      case "$kr_reject_case" in
        builtin-list) kr_reject_args+=(--list-packages) ;;
        builtin-preview) kr_reject_args+=(--dry-run) ;;
      esac
      kr_reject_message='--keyring is only for custom ids'
      ;;
    conflict | conflict-reversed)
      if [[ "$kr_reject_case" == conflict ]]; then
        kr_reject_args+=(--keyring kwallet --no-keyring)
      else
        kr_reject_args+=(--no-keyring --keyring gnome)
      fi
      kr_reject_message='--keyring cannot be combined with --no-keyring'
      ;;
    no-id) kr_reject_args=(--no-packages --keyring kwallet); kr_reject_message='--keyring requires --de <custom-id>' ;;
    missing) kr_reject_args+=(--keyring); kr_reject_message='Missing argument for --keyring' ;;
    empty) kr_reject_args+=(--keyring ''); kr_reject_message='Invalid keyring backend:' ;;
    invalid) kr_reject_args+=(--keyring kde); kr_reject_message='Invalid keyring backend: kde' ;;
    init-template)
      kr_reject_args=(--init-template --de custom-keyring --keyring kwallet)
      kr_reject_message='--init-template takes only'
      ;;
    packages)
      kr_reject_args=(--de custom-keyring --keyring kwallet)
      kr_reject_message='Custom sessions need --no-packages'
      ;;
  esac
  : >"$STUB_LOG"
  set +e
  # shellcheck disable=SC2016  # source and override check_root inside the isolated child
  kr_reject_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$kr_reject_dir/home" USER=testuser \
    PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$kr_reject_dir/system/login" \
    DM_STATE_FILE="$kr_reject_dir/system/dm-state" \
    GNOME_SESSION_TYPE_DEST="$kr_reject_dir/system/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$kr_reject_dir/system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$kr_reject_dir/system/getty.d" \
    bash -c 'source "$1/install.sh"; shift; check_root() { echo check_root >>"$STUB_LOG"; return 91; }; main "$@"' \
    _ "$REPO_ROOT" "${kr_reject_args[@]}" 2>&1)"
  kr_reject_status=$?
  set -e
  if [[ $kr_reject_status -eq 1 && "$kr_reject_out" == *"$kr_reject_message"* && ! -s "$STUB_LOG" ]] &&
    diff -r "$kr_reject_dir/home-before" "$kr_reject_dir/home" >/dev/null &&
    diff -r "$kr_reject_dir/system-before" "$kr_reject_dir/system" >/dev/null; then
    pass "--keyring rejects $kr_reject_case before privilege checks or changes"
  else
    fail "--keyring validation ($kr_reject_case, status=$kr_reject_status, output=$kr_reject_out, log=$(cat "$STUB_LOG"))"
  fi
done

# --check-keyring reads only the user's existing collection, without service activation.
ck_dir="$TMP_DIR/check-keyring"
mkdir -p "$ck_dir/bin" "$ck_dir/home"
cat >"$ck_dir/bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$KEYRING_CHECK_LOG"
case "$KEYRING_CHECK_RESULT" in
  unlocked) echo 'b false' ;;
  locked) echo 'b true' ;;
  unavailable) echo 'Unknown object' >&2; exit 1 ;;
  unexpected) echo 's unexpected' ;;
  empty) exit 0 ;;
esac
EOF
chmod +x "$ck_dir/bin/busctl"

if [[ $EUID -eq 0 ]]; then
  skip "--check-keyring session results (requires a non-root user)"
else
  for ck_backend in gnome kwallet; do
    ck_collection=login
    [[ "$ck_backend" != kwallet ]] || ck_collection=kdewallet
    for ck_result in unlocked locked unavailable unexpected empty; do
      case "$ck_result" in
        unlocked) ck_expected_status=0; ck_message="collection '$ck_collection' is unlocked." ;;
        locked) ck_expected_status=1; ck_message="collection '$ck_collection' is locked." ;;
        unavailable) ck_expected_status=2; ck_message="collection '$ck_collection' is unavailable: Unknown object" ;;
        unexpected) ck_expected_status=2; ck_message="collection '$ck_collection' is unavailable: s unexpected" ;;
        empty) ck_expected_status=2; ck_message="collection '$ck_collection' is unavailable: busctl returned no output" ;;
      esac
      : >"$ck_dir/busctl.log"
      : >"$STUB_LOG"
      set +e
      ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
        KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT="$ck_result" \
        bash "$REPO_ROOT/install.sh" --check-keyring "$ck_backend" 2>&1)"
      ck_status=$?
      set -e
      ck_args="$(cat "$ck_dir/busctl.log")"
      if [[ $ck_status -eq $ck_expected_status && "$ck_output" == *"$ck_message"* &&
        "$ck_args" == "--user --auto-start=no get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/$ck_collection org.freedesktop.Secret.Collection Locked" &&
        ! -s "$STUB_LOG" ]]; then
        pass "--check-keyring $ck_backend reports $ck_result without activation or sudo"
      else
        fail "--check-keyring $ck_backend $ck_result (status=$ck_status, output=$ck_output, args=$ck_args, log=$(cat "$STUB_LOG"))"
      fi
    done

    for ck_result in unlocked locked unavailable unexpected empty; do
      case "$ck_result" in
        unlocked) ck_expected_status=0 ;;
        locked) ck_expected_status=1 ;;
        *) ck_expected_status=2 ;;
      esac
      for ck_order in forward reversed; do
        if [[ "$ck_order" == forward ]]; then
          ck_json_argv=(--check-keyring "$ck_backend" --json)
        else
          ck_json_argv=(--json --check-keyring "$ck_backend")
        fi
        : >"$ck_dir/busctl.log"
        : >"$STUB_LOG"
        set +e
        ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
          KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT="$ck_result" \
          bash "$REPO_ROOT/install.sh" "${ck_json_argv[@]}" 2>"$ck_dir/json.err")"
        ck_status=$?
        set -e
        ck_args="$(cat "$ck_dir/busctl.log")"
        if [[ $ck_status -eq $ck_expected_status && ! -s "$ck_dir/json.err" &&
          "$ck_args" == "--user --auto-start=no get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/$ck_collection org.freedesktop.Secret.Collection Locked" &&
          ! -s "$STUB_LOG" ]] &&
          CK_BACKEND="$ck_backend" CK_COLLECTION="$ck_collection" CK_RESULT="$ck_result" python3 - "$ck_output" <<'PY'
import json, os, sys
d = json.loads(sys.argv[1])
backend = os.environ["CK_BACKEND"]
collection = os.environ["CK_COLLECTION"]
result = os.environ["CK_RESULT"]
assert d["mode"] == "check-keyring"
assert d["backend"] == backend
assert d["collection"] == collection
if result == "unlocked":
    assert d == {
        "mode": "check-keyring",
        "backend": backend,
        "collection": collection,
        "state": "unlocked",
        "unlocked": True,
        "locked": False,
        "reason": None,
        "bus_exit_code": 0,
    }, d
elif result == "locked":
    assert d == {
        "mode": "check-keyring",
        "backend": backend,
        "collection": collection,
        "state": "locked",
        "unlocked": False,
        "locked": True,
        "reason": None,
        "bus_exit_code": 0,
    }, d
else:
    assert d["state"] == "unavailable"
    assert d["unlocked"] is None and d["locked"] is None
    if result == "unavailable":
        assert d["reason"] == "Unknown object" and d["bus_exit_code"] == 1, d
    elif result == "unexpected":
        assert d["reason"] == "s unexpected" and d["bus_exit_code"] == 0, d
    else:
        assert "busctl returned no output" in d["reason"] and d["bus_exit_code"] == 0, d
PY
        then
          pass "--check-keyring $ck_backend --json ($ck_order) reports $ck_result with clean stderr"
        else
          fail "--check-keyring $ck_backend --json ($ck_order, $ck_result) (status=$ck_status, err=$(cat "$ck_dir/json.err"), out=$ck_output)"
        fi
      done
    done
  done

  # auto resolves the backend from the saved install choices, like --setup-gpg auto, and names it on stderr.
  for ck_saved_de in plasma gnome; do
    ck_backend=gnome
    ck_collection=login
    if [[ "$ck_saved_de" == plasma ]]; then
      ck_backend=kwallet
      ck_collection=kdewallet
    fi
    ck_auto_home="$ck_dir/auto-$ck_saved_de"
    mkdir -p "$ck_auto_home/state/lightxdm"
    printf 'de=%s\nno_packages=0\n' "$ck_saved_de" >"$ck_auto_home/state/lightxdm/install-choices"
    : >"$ck_dir/busctl.log"
    : >"$STUB_LOG"
    set +e
    ck_output="$(env -u SHELLOPTS HOME="$ck_auto_home" XDG_STATE_HOME="$ck_auto_home/state" PATH="$ck_dir/bin:$PATH" \
      LOGIN_FILE="$ck_auto_home/no-pam-login" PAM_KEYRING_STATE="$ck_auto_home/no-pam-keyring" \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
      bash "$REPO_ROOT/install.sh" --check-keyring auto 2>&1)"
    ck_status=$?
    set -e
    ck_args="$(cat "$ck_dir/busctl.log")"
    if [[ $ck_status -eq 1 && "$ck_output" == *"=> --check-keyring auto: using $ck_backend"* &&
      "$ck_output" == *"collection '$ck_collection' is locked."* &&
      "$ck_args" == "--user --auto-start=no get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/$ck_collection org.freedesktop.Secret.Collection Locked" &&
      ! -s "$STUB_LOG" ]]; then
      pass "--check-keyring auto resolves $ck_backend from a saved $ck_saved_de choice and names it"
    else
      fail "--check-keyring auto with saved $ck_saved_de (status=$ck_status, output=$ck_output, args=$ck_args, log=$(cat "$STUB_LOG"))"
    fi

    : >"$ck_dir/busctl.log"
    : >"$STUB_LOG"
    set +e
    ck_output="$(env -u SHELLOPTS HOME="$ck_auto_home" XDG_STATE_HOME="$ck_auto_home/state" PATH="$ck_dir/bin:$PATH" \
      LOGIN_FILE="$ck_auto_home/no-pam-login" PAM_KEYRING_STATE="$ck_auto_home/no-pam-keyring" \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
      bash "$REPO_ROOT/install.sh" --check-keyring auto --json 2>"$ck_dir/json.err")"
    ck_status=$?
    set -e
    if [[ $ck_status -eq 0 && "$(cat "$ck_dir/json.err")" == "=> --check-keyring auto: using $ck_backend" &&
      ! -s "$STUB_LOG" ]] &&
      CK_BACKEND="$ck_backend" CK_COLLECTION="$ck_collection" python3 - "$ck_output" <<'PY'
import json, os, sys
d = json.loads(sys.argv[1])
assert d["mode"] == "check-keyring", d
assert d["backend"] == os.environ["CK_BACKEND"], d
assert d["collection"] == os.environ["CK_COLLECTION"], d
assert d["state"] == "unlocked" and d["unlocked"] is True, d
PY
    then
      pass "--check-keyring auto --json resolves $ck_backend from a saved $ck_saved_de choice with the note on stderr"
    else
      fail "--check-keyring auto --json with saved $ck_saved_de (status=$ck_status, err=$(cat "$ck_dir/json.err"), out=$ck_output)"
    fi
  done

  # auto resolves the saved keyring=kwallet choice for a custom desktop without PAM record or lines.
  ck_saved_de=custom
  ck_backend=kwallet
  ck_collection=kdewallet
  ck_auto_home="$ck_dir/auto-$ck_saved_de"
  mkdir -p "$ck_auto_home/state/lightxdm"
  printf 'de=%s\nno_packages=0\nkeyring=%s\n' "$ck_saved_de" "$ck_backend" >"$ck_auto_home/state/lightxdm/install-choices"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_auto_home" XDG_STATE_HOME="$ck_auto_home/state" PATH="$ck_dir/bin:$PATH" \
    LOGIN_FILE="$ck_auto_home/no-pam-login" PAM_KEYRING_STATE="$ck_auto_home/no-pam-keyring" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --check-keyring auto 2>&1)"
  ck_status=$?
  set -e
  ck_args="$(cat "$ck_dir/busctl.log")"
  if [[ $ck_status -eq 1 && "$ck_output" == *"=> --check-keyring auto: using $ck_backend"* &&
    "$ck_output" == *"collection '$ck_collection' is locked."* &&
    "$ck_args" == "--user --auto-start=no get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/$ck_collection org.freedesktop.Secret.Collection Locked" &&
    ! -s "$STUB_LOG" ]]; then
    pass "--check-keyring auto resolves $ck_backend from a saved $ck_saved_de choice and names it"
  else
    fail "--check-keyring auto with saved $ck_saved_de (status=$ck_status, output=$ck_output, args=$ck_args, log=$(cat "$STUB_LOG"))"
  fi

  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_auto_home" XDG_STATE_HOME="$ck_auto_home/state" PATH="$ck_dir/bin:$PATH" \
    LOGIN_FILE="$ck_auto_home/no-pam-login" PAM_KEYRING_STATE="$ck_auto_home/no-pam-keyring" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --check-keyring auto --json 2>"$ck_dir/json.err")"
  ck_status=$?
  set -e
  if [[ $ck_status -eq 0 && "$(cat "$ck_dir/json.err")" == "=> --check-keyring auto: using $ck_backend" &&
    ! -s "$STUB_LOG" ]] &&
    CK_BACKEND="$ck_backend" CK_COLLECTION="$ck_collection" python3 - "$ck_output" <<'PY'
import json, os, sys
d = json.loads(sys.argv[1])
assert d["mode"] == "check-keyring", d
assert d["backend"] == os.environ["CK_BACKEND"], d
assert d["collection"] == os.environ["CK_COLLECTION"], d
assert d["state"] == "unlocked" and d["unlocked"] is True, d
PY
  then
    pass "--check-keyring auto --json resolves $ck_backend from a saved $ck_saved_de choice with the note on stderr"
  else
    fail "--check-keyring auto --json with saved $ck_saved_de (status=$ck_status, err=$(cat "$ck_dir/json.err"), out=$ck_output)"
  fi
fi

for ck_reject in missing flag-argument empty invalid combined combined-reversed duplicate \
  combined-json combined-json-reversed duplicate-json json-as-arg \
  --list-packages --dry-run --non-interactive --no-packages --keyring --no-keyring --no-polkit-rule --autologin \
  --init-template --wayland --from-session; do
  ck_reject_args=(--check-keyring gnome)
  ck_message='--check-keyring cannot be combined with any other option.'
  case "$ck_reject" in
    missing) ck_reject_args=(--check-keyring); ck_message='Missing argument for --check-keyring' ;;
    flag-argument) ck_reject_args=(--check-keyring --de xfce); ck_message='Missing argument for --check-keyring' ;;
    json-as-arg) ck_reject_args=(--check-keyring --json); ck_message='Missing argument for --check-keyring' ;;
    empty) ck_reject_args=(--check-keyring ''); ck_message='Invalid keyring backend:' ;;
    invalid) ck_reject_args=(--check-keyring kde); ck_message='Invalid keyring backend: kde' ;;
    combined) ck_reject_args+=(--de xfce) ;;
    combined-reversed) ck_reject_args=(--de xfce --check-keyring kwallet) ;;
    combined-json) ck_reject_args+=(--json --de xfce) ;;
    combined-json-reversed) ck_reject_args=(--de xfce --json --check-keyring kwallet) ;;
    duplicate) ck_reject_args+=(--check-keyring kwallet) ;;
    duplicate-json) ck_reject_args+=(--json --json) ;;
    --keyring) ck_reject_args+=(--keyring kwallet) ;;
    --from-session) ck_reject_args+=(--from-session /usr/share/xsessions/custom.desktop) ;;
    *) ck_reject_args+=("$ck_reject") ;;
  esac
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" "${ck_reject_args[@]}" 2>&1)"
  ck_status=$?
  set -e
  if [[ $ck_status -eq 1 && "$ck_output" == *"$ck_message"* && ! -s "$ck_dir/busctl.log" && ! -s "$STUB_LOG" ]]; then
    pass "--check-keyring rejects $ck_reject before busctl or sudo"
  else
    fail "--check-keyring rejection $ck_reject (status=$ck_status, output=$ck_output)"
  fi
done

# --help wins wherever it appears, as with every other option, and runs no check.
for ck_help_order in "--check-keyring gnome --help" "--help --check-keyring gnome"; do
  read -r -a ck_help_args <<<"$ck_help_order"
  : >"$ck_dir/busctl.log"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" "${ck_help_args[@]}" 2>&1)"
  ck_status=$?
  set -e
  if [[ $ck_status -eq 0 && "$ck_output" == *"--check-keyring <gnome|kwallet|auto> [--json]"* && "$ck_output" == *"--check-keyring <gnome|kwallet|auto> report"* && ! -s "$ck_dir/busctl.log" ]]; then
    pass "--help with --check-keyring ($ck_help_order) prints usage without running the check"
  else
    fail "--help with --check-keyring ($ck_help_order) (status=$ck_status, output=$ck_output)"
  fi
done

ck_root_runner=()
if [[ $EUID -ne 0 ]]; then
  ck_root_runner=(unshare -r)
fi
if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "--check-keyring refuses root (unshare -r unavailable)"
else
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  ck_output="$(env -u SHELLOPTS HOME="$ck_dir/home" PATH="$ck_dir/bin:$PATH" \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    "${ck_root_runner[@]}" bash "$REPO_ROOT/install.sh" --check-keyring gnome 2>&1)"
  ck_status=$?
  set -e
  if [[ $ck_status -eq 1 && "$ck_output" == *'Do not run --check-keyring as root'* &&
    ! -s "$ck_dir/busctl.log" && ! -s "$STUB_LOG" ]]; then
    pass "--check-keyring refuses root before busctl or sudo"
  else
    fail "--check-keyring root refusal (status=$ck_status, output=$ck_output)"
  fi
fi

# --verify-session checks live TTY1, session type against saved template, keyring unlock, power-off, gpg-agent display, and activation display.
vs_dir="$TMP_DIR/verify-session"
mkdir -p "$vs_dir/bin"
cat >"$vs_dir/bin/loginctl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "show-session auto -p Id" ]]; then
  printf '%s\n' "$*" >>"${LOGINCTL_AUTO_LOG:-/dev/null}"
  printf '%s\n' "${LOGINCTL_AUTO_OUTPUT:-}"
  exit "${LOGINCTL_AUTO_EXIT:-0}"
fi
printf '%s\n' "$*" >>"$LOGINCTL_LOG"
if [[ -n "${LOGINCTL_EXIT:-}" && "$LOGINCTL_EXIT" != 0 ]]; then
  printf '%s\n' "${LOGINCTL_ERR:-Session error}" >&2
  exit "$LOGINCTL_EXIT"
fi
printf '%s\n' "${LOGINCTL_OUTPUT:-}"
EOF
chmod +x "$vs_dir/bin/loginctl"
cat >"$vs_dir/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${SYSTEMCTL_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$SYSTEMCTL_LOG"
fi
if [[ "${1:-}" == "--user" && "${2:-}" == "show-environment" ]]; then
  if [[ -n "${SYSTEMCTL_EXIT:-}" ]]; then
    [[ "$SYSTEMCTL_EXIT" == 0 ]] || exit "$SYSTEMCTL_EXIT"
  elif [[ -z "${SYSTEMCTL_ENV_OUTPUT+x}" ]]; then
    exit 1
  fi
  if [[ -n "${SYSTEMCTL_ENV_OUTPUT:-}" ]]; then
    printf '%s\n' "$SYSTEMCTL_ENV_OUTPUT"
  fi
  exit 0
fi
exit "${SYSTEMCTL_EXIT:-1}"
EOF
chmod +x "$vs_dir/bin/systemctl"
cat >"$vs_dir/bin/pkcheck" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${PKCHECK_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$PKCHECK_LOG"
fi
if [[ -n "${PKCHECK_OUTPUT:-}" ]]; then
  printf '%s\n' "$PKCHECK_OUTPUT"
fi
exit "${PKCHECK_EXIT:-0}"
EOF
chmod +x "$vs_dir/bin/pkcheck"
cat >"$vs_dir/bin/gpgconf" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${GPGCONF_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$GPGCONF_LOG"
fi
if [[ "${1:-}" == "--list-dirs" && "${2:-}" == "agent-ssh-socket" ]]; then
  printf '%s\n' "${GPGCONF_SSH_SOCKET:-}"
  exit "${GPGCONF_EXIT:-0}"
fi
exit "${GPGCONF_EXIT:-0}"
EOF
chmod +x "$vs_dir/bin/gpgconf"
cat >"$vs_dir/bin/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${GPG_AGENT_LOG:-}" ]]; then
  printf '%s\n' "$*" >>"$GPG_AGENT_LOG"
fi
if [[ -n "${GPG_AGENT_OUTPUT:-}" ]]; then
  printf '%b' "$GPG_AGENT_OUTPUT"
fi
exit "${GPG_AGENT_EXIT:-0}"
EOF
chmod +x "$vs_dir/bin/gpg-connect-agent"

if [[ $EUID -eq 0 ]]; then
  skip "--verify-session live session checks (requires a non-root user)"
else
  # 1) Matching Wayland TTY1 session (saved plasma -> wayland + kwallet/kdewallet) in prose and JSON.
  vs_plasma_home="$vs_dir/home-plasma"
  mkdir -p "$vs_plasma_home/state/lightxdm"
  printf 'de=plasma\nno_packages=0\n' >"$vs_plasma_home/state/lightxdm/install-choices"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_largs="$(cat "$vs_dir/loginctl.log")"
  vs_bargs="$(cat "$ck_dir/busctl.log")"
  if [[ $vs_status -eq 0 && "$vs_output" == *"TTY: ok (tty1, class=user)"* &&
    "$vs_output" == *"Session type: ok (wayland for plasma)"* &&
    "$vs_output" == *"Keyring: ok (kwallet collection 'kdewallet' is unlocked)"* &&
    "$vs_largs" == "show-session 2 -p TTY -p Type -p Class" &&
    "$vs_bargs" == "--user --auto-start=no get-property org.freedesktop.secrets /org/freedesktop/secrets/collection/kdewallet org.freedesktop.Secret.Collection Locked" &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session passes for a matching wayland tty1 session with unlocked kwallet"
  else
    fail "--verify-session matching wayland tty1 (status=$vs_status, out=$vs_output, loginctl=$vs_largs, busctl=$vs_bargs, stub=$(cat "$STUB_LOG"))"
  fi

  # A --no-keyring (autologin) install skips the keyring check instead of failing it.
  vs_nokey_home="$vs_dir/home-nokey"
  mkdir -p "$vs_nokey_home/state/lightxdm"
  printf 'de=plasma\nno_packages=0\nno_keyring=1\n' >"$vs_nokey_home/state/lightxdm/install-choices"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_nokey_home" XDG_STATE_HOME="$vs_nokey_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_nokey_home/no-pam-login" PAM_KEYRING_STATE="$vs_nokey_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && "$vs_output" == *"Keyring: skip (keyring unlock is off for this install (--no-keyring))"* &&
    ! -s "$ck_dir/busctl.log" ]]; then
    pass "--verify-session skips the keyring check for a --no-keyring install"
  else
    fail "--verify-session --no-keyring install (status=$vs_status, out=$vs_output, busctl=$(cat "$ck_dir/busctl.log"))"
  fi

  # After uninstall.sh --keyring-only removes PAM keyring lines and pam-keyring state (leaving no_keyring=0),
  # --verify-session skips the keyring check; if either PAM keyring line or pam-keyring state remains, it still fails.
  vs_konly_home="$vs_dir/home-keyring-only"
  mkdir -p "$vs_konly_home/state/lightxdm" "$vs_konly_home/etc"
  printf 'de=plasma\nno_packages=0\nno_keyring=0\n' >"$vs_konly_home/state/lightxdm/install-choices"
  vs_konly_login="$vs_konly_home/etc/pam-login"
  vs_konly_state="$vs_konly_home/etc/pam-keyring"
  printf 'auth required pam_unix.so\nsession required pam_unix.so\n' >"$vs_konly_login"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= HOME="$vs_konly_home" XDG_STATE_HOME="$vs_konly_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_konly_login" PAM_KEYRING_STATE="$vs_konly_state" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Keyring: skip (keyring unlock is not configured in $vs_konly_login)"* &&
    ! -s "$ck_dir/busctl.log" ]]; then
    pass "--verify-session skips the keyring check when LOGIN_FILE has no PAM keyring lines and PAM_KEYRING_STATE is absent"
  else
    fail "--verify-session keyring-only skip (status=$vs_status, out=$vs_output, busctl=$(cat "$ck_dir/busctl.log"))"
  fi

  printf 'auth required pam_unix.so\n-auth optional pam_kwallet5.so\nsession required pam_unix.so\n' >"$vs_konly_login"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= HOME="$vs_konly_home" XDG_STATE_HOME="$vs_konly_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_konly_login" PAM_KEYRING_STATE="$vs_konly_state" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"Keyring: fail ("* ]]; then
    pass "--verify-session still fails a locked keyring when LOGIN_FILE configures pam_kwallet5.so"
  else
    fail "--verify-session remaining PAM keyring line (status=$vs_status, out=$vs_output)"
  fi

  printf 'auth required pam_unix.so\nsession required pam_unix.so\n' >"$vs_konly_login"
  printf 'kwallet\n' >"$vs_konly_state"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= HOME="$vs_konly_home" XDG_STATE_HOME="$vs_konly_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_konly_login" PAM_KEYRING_STATE="$vs_konly_state" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"Keyring: fail ("* ]]; then
    pass "--verify-session still fails a locked keyring when PAM_KEYRING_STATE is present"
  else
    fail "--verify-session remaining PAM_KEYRING_STATE (status=$vs_status, out=$vs_output)"
  fi

  rm -f "$vs_konly_state"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= HOME="$vs_konly_home" XDG_STATE_HOME="$vs_konly_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_konly_login" PAM_KEYRING_STATE="$vs_konly_state" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" && ! -s "$ck_dir/busctl.log" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" "$vs_konly_login" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["keyring"]["state"] == "skipped" and d["keyring"]["unlocked"] is None and d["keyring"]["locked"] is None, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["keyring"] == {
    "name": "keyring",
    "status": "skip",
    "detail": f"keyring unlock is not configured in {sys.argv[2]}",
    "fix": None,
}, checks
PY
  then
    pass "--verify-session --json reports skipped keyring when PAM keyring unlock is not configured"
  else
    fail "--verify-session --json keyring-only skip (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  for vs_order in forward reversed; do
    if [[ "$vs_order" == forward ]]; then
      vs_json_argv=(--verify-session --json)
    else
      vs_json_argv=(--json --verify-session)
    fi
    : >"$vs_dir/loginctl.log"
    : >"$ck_dir/busctl.log"
    : >"$STUB_LOG"
    set +e
    vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
      PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
      LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
      KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
      bash "$REPO_ROOT/install.sh" "${vs_json_argv[@]}" 2>"$vs_dir/json.err")"
    vs_status=$?
    set -e
    if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" && ! -s "$STUB_LOG" ]] &&
      PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["mode"] == "verify-session", d
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["de"] == "plasma" and d["session_id"] == "2" and d["session_id_source"] == "env", d
assert d["session"] == {
    "tty": "tty1",
    "expected_tty": "tty1",
    "type": "wayland",
    "logind_type": "wayland",
    "expected_type": "wayland",
    "class": "user",
}, d
assert d["keyring"] == {
    "backend": "kwallet",
    "collection": "kdewallet",
    "state": "unlocked",
    "unlocked": True,
    "locked": False,
}, d
assert [(c["name"], c["status"], c["fix"]) for c in d["checks"]] == [
    ("tty", "ok", None),
    ("type", "ok", None),
    ("keyring", "ok", None),
    ("power_off", "ok", None),
    ("gpg_agent_display", "skip", None),
    ("activation_display", "skip", None),
], d
PY
    then
      pass "--verify-session --json ($vs_order) emits valid JSON with clean stderr for a matching session"
    else
      fail "--verify-session --json ($vs_order) (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
    fi
  done

  # 2) TTY2 session fails the TTY check with a fix in both prose and JSON.
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=3 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty2\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"TTY: fail (got tty2, expected tty1, class=user) — fix:"* &&
    "$vs_output" == *"TTY1"* && "$vs_output" == *"Session type: ok (wayland for plasma)"* &&
    "$vs_output" == *"Keyring: ok (kwallet collection 'kdewallet' is unlocked)"* && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session fails on tty2 and names the TTY1 fix"
  else
    fail "--verify-session tty2 prose (status=$vs_status, out=$vs_output)"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=3 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty2\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1, d
assert d["session"]["tty"] == "tty2" and d["session"]["expected_tty"] == "tty1", d
checks = {c["name"]: c for c in d["checks"]}
assert checks["tty"]["status"] == "fail" and checks["tty"]["fix"], checks
assert checks["type"]["status"] == "ok" and checks["keyring"]["status"] == "ok", checks
PY
  then
    pass "--verify-session --json reports tty2 failure with a fix"
  else
    fail "--verify-session --json tty2 (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 3) x11-vs-wayland mismatch: saved GNOME (wayland) running as x11, and saved XFCE (x11) running as wayland with locked keyring.
  vs_gnome_home="$vs_dir/home-gnome"
  mkdir -p "$vs_gnome_home/state/lightxdm"
  printf 'de=gnome\nno_packages=0\n' >"$vs_gnome_home/state/lightxdm/install-choices"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_gnome_home" XDG_STATE_HOME="$vs_gnome_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=4 \
    LOGIN_FILE="$vs_gnome_home/no-pam-login" PAM_KEYRING_STATE="$vs_gnome_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"TTY: ok (tty1, class=user)"* &&
    "$vs_output" == *"Session type: fail (got x11, expected wayland for gnome) — fix:"* &&
    "$vs_output" == *"--pam-only --de gnome (or:"* &&
    "$vs_output" != *"--no-keyring"* &&
    "$vs_output" == *"Keyring: ok (gnome collection 'login' is unlocked)"* && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session flags x11-vs-wayland mismatch for GNOME with its PAM fix"
  else
    fail "--verify-session gnome x11 mismatch (status=$vs_status, out=$vs_output)"
  fi

  printf 'de=gnome\nno_packages=0\nno_keyring=1\n' >"$vs_gnome_home/state/lightxdm/install-choices"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_gnome_home" XDG_STATE_HOME="$vs_gnome_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=4 \
    LOGIN_FILE="$vs_gnome_home/no-pam-login" PAM_KEYRING_STATE="$vs_gnome_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"TTY: ok (tty1, class=user)"* &&
    "$vs_output" == *"Session type: fail (got x11, expected wayland for gnome) — fix:"* &&
    "$vs_output" == *"--pam-only --de gnome --no-keyring (or:"* &&
    "$vs_output" == *"Keyring: skip (keyring unlock is off for this install (--no-keyring))"* && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session includes --no-keyring in GNOME session-type PAM fix when no_keyring=1"
  else
    fail "--verify-session gnome no_keyring=1 x11 mismatch (status=$vs_status, out=$vs_output)"
  fi
  printf 'de=gnome\nno_packages=0\n' >"$vs_gnome_home/state/lightxdm/install-choices"

  vs_xfce_home="$vs_dir/home-xfce"
  mkdir -p "$vs_xfce_home/state/lightxdm"
  printf 'de=xfce\nno_packages=0\n' >"$vs_xfce_home/state/lightxdm/install-choices"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=locked \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 2, d
assert d["session"]["type"] == "wayland" and d["session"]["expected_type"] == "x11", d
assert d["keyring"]["state"] == "locked" and d["keyring"]["locked"] is True and d["keyring"]["unlocked"] is False, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["tty"]["status"] == "ok", checks
assert checks["type"]["status"] == "fail" and ".xinitrc" in checks["type"]["fix"], checks
assert checks["keyring"]["status"] == "fail" and "--pam-only --de xfce" in checks["keyring"]["fix"], checks
PY
  then
    pass "--verify-session --json flags wayland-vs-x11 mismatch and locked keyring together"
  else
    fail "--verify-session --json xfce mismatch + locked (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 3b) Non-GNOME TTY1 sessions with logind Type=tty derive session type from WAYLAND_DISPLAY / DISPLAY; GNOME stays strict.
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Session type: ok (wayland for plasma (logind type tty; from WAYLAND_DISPLAY))"* &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session accepts logind Type=tty for plasma when WAYLAND_DISPLAY is set"
  else
    fail "--verify-session plasma tty + WAYLAND_DISPLAY (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" && ! -s "$STUB_LOG" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["session"]["type"] == "wayland" and d["session"]["logind_type"] == "tty", d
checks = {c["name"]: c for c in d["checks"]}
assert checks["type"]["status"] == "ok", checks
assert checks["type"]["detail"] == "wayland for plasma (logind type tty; from WAYLAND_DISPLAY)", checks
assert checks["type"]["fix"] is None, checks
PY
  then
    pass "--verify-session --json reports effective wayland type and logind_type tty for plasma"
  else
    fail "--verify-session --json plasma tty + WAYLAND_DISPLAY (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  printf 'de=xfce\nno_packages=0\n' >"$vs_xfce_home/state/lightxdm/install-choices"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY DISPLAY=:0 SSH_AUTH_SOCK= \
    HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Session type: ok (x11 for xfce (logind type tty; from DISPLAY))"* &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session accepts logind Type=tty for xfce when DISPLAY is set"
  else
    fail "--verify-session xfce tty + DISPLAY (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_gnome_home" XDG_STATE_HOME="$vs_gnome_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=4 \
    LOGIN_FILE="$vs_gnome_home/no-pam-login" PAM_KEYRING_STATE="$vs_gnome_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Session type: fail (got tty, expected wayland for gnome) — fix:"* &&
    "$vs_output" == *"--pam-only --de gnome"* &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session rejects logind Type=tty for GNOME even when WAYLAND_DISPLAY is set"
  else
    fail "--verify-session gnome tty + WAYLAND_DISPLAY (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=tty\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Session type: fail (got tty, expected wayland for plasma)"* &&
    ! -s "$STUB_LOG" ]]; then
    pass "--verify-session fails logind Type=tty for plasma when neither WAYLAND_DISPLAY nor DISPLAY is set"
  else
    fail "--verify-session plasma tty without display vars (status=$vs_status, out=$vs_output)"
  fi

  # 4) Unset XDG_SESSION_ID skips loginctl checks with a note and still checks keyring.
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/loginctl.log" && ! -s "$STUB_LOG" &&
    "$vs_output" == *"TTY: skip (XDG_SESSION_ID is unset"* &&
    "$vs_output" == *"Session type: skip (XDG_SESSION_ID is unset"* &&
    "$vs_output" == *"Keyring: ok (kwallet collection 'kdewallet' is unlocked)"* ]]; then
    pass "--verify-session skips loginctl with a note when XDG_SESSION_ID is unset"
  else
    fail "--verify-session unset XDG_SESSION_ID (status=$vs_status, out=$vs_output, loginctl=$(cat "$vs_dir/loginctl.log"))"
  fi

  : >"$vs_dir/loginctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unavailable \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["failures"] == 1 and d["session_id"] is None, d
assert d["keyring"]["state"] == "unavailable" and d["keyring"]["unlocked"] is None, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["tty"]["status"] == "skip" and checks["type"]["status"] == "skip", checks
assert checks["keyring"]["status"] == "fail" and "Unknown object" in checks["keyring"]["detail"] and checks["keyring"]["fix"], checks
PY
  then
    pass "--verify-session --json skips logind checks when XDG_SESSION_ID is unset and fails on unavailable keyring"
  else
    fail "--verify-session --json unset + unavailable (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 5) Custom .wayland-session template implies wayland and uses saved keyring=kwallet.
  vs_custom_home="$vs_dir/home-sway"
  mkdir -p "$vs_custom_home/state/lightxdm" "$vs_custom_home/.config/lightxdm"
  printf 'de=sway\nno_packages=1\nkeyring=kwallet\n' >"$vs_custom_home/state/lightxdm/install-choices"
  printf '#!/usr/bin/env bash\nexec sway\n' >"$vs_custom_home/.config/lightxdm/.wayland-session-sway"
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_custom_home" XDG_STATE_HOME="$vs_custom_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=6 \
    LOGIN_FILE="$vs_custom_home/no-pam-login" PAM_KEYRING_STATE="$vs_custom_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["de"] == "sway", d
assert d["session"]["expected_type"] == "wayland", d
assert d["keyring"]["backend"] == "kwallet" and d["keyring"]["collection"] == "kdewallet", d
PY
  then
    pass "--verify-session infers wayland from a custom .wayland-session template and resolves saved keyring"
  else
    fail "--verify-session custom wayland template (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 5b) Power-off Polkit authorization check (allow, deny in prose and JSON, missing pkcheck, --json allow, unset XDG_SESSION_ID).
  : >"$vs_dir/loginctl.log"
  : >"$ck_dir/busctl.log"
  : >"$vs_dir/pkcheck.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_pargs="$(cat "$vs_dir/pkcheck.log")"
  vs_pk_re='^--action-id org\.freedesktop\.login1\.power-off --process [0-9]+$'
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Power-off: ok (org.freedesktop.login1.power-off is allowed without a password)"* &&
    "$vs_pargs" =~ $vs_pk_re && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session reports Power-off ok when pkcheck authorizes power-off without interaction"
  else
    fail "--verify-session power-off allow (status=$vs_status, out=$vs_output, pkcheck=$vs_pargs)"
  fi

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" PKCHECK_EXIT=2 PKCHECK_OUTPUT="Authorization requires authentication" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Power-off: fail (org.freedesktop.login1.power-off needs authentication (pkcheck exited 2): Authorization requires authentication) — fix: log in on TTY1 so the session is active and local (check with: loginctl session-status), then see $REPO_ROOT/docs/polkit-support.md"* ]]; then
    pass "--verify-session fails Power-off with fix when pkcheck denies power-off"
  else
    fail "--verify-session power-off deny prose (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" PKCHECK_EXIT=2 PKCHECK_OUTPUT="Authorization requires authentication" \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" &&
    "$vs_output" == *'"ok": false'* &&
    "$vs_output" == *'"name": "power_off", "status": "fail"'* ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1, d
checks = {c["name"]: c for c in d["checks"]}
assert checks["power_off"]["status"] == "fail", checks
assert "pkcheck exited 2" in checks["power_off"]["detail"] and "Authorization requires authentication" in checks["power_off"]["detail"], checks
assert "docs/polkit-support.md" in checks["power_off"]["fix"], checks
PY
  then
    pass "--verify-session --json reports power_off fail when pkcheck denies power-off"
  else
    fail "--verify-session --json power-off deny (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_BIN=/nonexistent/pkcheck PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/pkcheck.log" &&
    "$vs_output" == *"Power-off: skip (pkcheck not found (install polkit to check power-off authorization))"* ]]; then
    pass "--verify-session skips Power-off when pkcheck is missing"
  else
    fail "--verify-session missing pkcheck (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" &&
    "$vs_output" == *'"name": "power_off", "status": "ok"'* ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
checks = {c["name"]: c for c in d["checks"]}
assert checks["power_off"] == {
    "name": "power_off",
    "status": "ok",
    "detail": "org.freedesktop.login1.power-off is allowed without a password",
    "fix": None,
}, checks
PY
  then
    pass "--verify-session --json reports power_off with status ok"
  else
    fail "--verify-session --json power-off allow (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  : >"$vs_dir/pkcheck.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID SSH_AUTH_SOCK= HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/pkcheck.log" &&
    "$vs_output" == *"Power-off: skip (XDG_SESSION_ID is unset; run from inside the desktop session)"* ]]; then
    pass "--verify-session skips Power-off without calling pkcheck when XDG_SESSION_ID is unset"
  else
    fail "--verify-session power-off unset XDG_SESSION_ID (status=$vs_status, out=$vs_output, pkcheck=$(cat "$vs_dir/pkcheck.log"))"
  fi

  # 5b-gpg) GPG agent display check (Wayland ok, stale Wayland fail with fix, X11 ok, other socket skip, missing display skip, stopped agent skip, missing gpg-connect-agent skip without stub call, JSON order).
  vs_gpg_sock="$vs_dir/S.gpg-agent.ssh"
  : >"$vs_dir/gpgconf.log"
  : >"$vs_dir/gpg-agent.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_LOG="$vs_dir/gpgconf.log" GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD DISPLAY=:0\000\nD WAYLAND_DISPLAY=wayland-1\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_gcargs="$(cat "$vs_dir/gpgconf.log")"
  vs_gaargs="$(cat "$vs_dir/gpg-agent.log")"
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* &&
    "$vs_output" != *"ignored null byte"* &&
    "$vs_gcargs" == "--list-dirs agent-ssh-socket" &&
    "$vs_gaargs" == "--no-autostart GETINFO std_startup_env /bye" && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session reports GPG agent display ok on Wayland using --no-autostart"
  else
    fail "--verify-session gpg-agent Wayland ok (status=$vs_status, out=$vs_output, gpgconf=$vs_gcargs, agent=$vs_gaargs)"
  fi

  : >"$vs_dir/gpgconf.log"
  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_LOG="$vs_dir/gpgconf.log" GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD WAYLAND_DISPLAY=wayland-0\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"GPG agent display: fail (startup env has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart, add it to its startup; see $REPO_ROOT/docs/gpg-agent.md)"* ]]; then
    pass "--verify-session fails GPG agent display with fix when startup env names another WAYLAND_DISPLAY"
  else
    fail "--verify-session gpg-agent stale Wayland (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY DISPLAY=:0 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD DISPLAY=:0\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"GPG agent display: ok (startup env has DISPLAY=:0)"* ]]; then
    pass "--verify-session reports GPG agent display ok on X11 when startup env matches DISPLAY"
  else
    fail "--verify-session gpg-agent X11 ok (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/gpgconf.log"
  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_dir/other-ssh.sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_LOG="$vs_dir/gpgconf.log" GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/gpg-agent.log" &&
    "$vs_output" == *"GPG agent display: skip (SSH_AUTH_SOCK is not gpg-agent's SSH socket)"* ]]; then
    pass "--verify-session skips GPG agent display when SSH_AUTH_SOCK is another socket"
  else
    fail "--verify-session gpg-agent other socket (status=$vs_status, out=$vs_output, agent=$(cat "$vs_dir/gpg-agent.log"))"
  fi

  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" GPG_AGENT_LOG="$vs_dir/gpg-agent.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/gpg-agent.log" &&
    "$vs_output" == *"GPG agent display: skip (neither WAYLAND_DISPLAY nor DISPLAY is set)"* ]]; then
    pass "--verify-session skips GPG agent display when neither WAYLAND_DISPLAY nor DISPLAY is set"
  else
    fail "--verify-session gpg-agent missing display (status=$vs_status, out=$vs_output, agent=$(cat "$vs_dir/gpg-agent.log"))"
  fi

  : >"$vs_dir/gpg-agent.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" GPG_AGENT_LOG="$vs_dir/gpg-agent.log" GPG_AGENT_EXIT=1 \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"GPG agent display: skip (gpg-agent is not running)"* &&
    "$(cat "$vs_dir/gpg-agent.log")" == "--no-autostart GETINFO std_startup_env /bye" ]]; then
    pass "--verify-session skips GPG agent display with a note when gpg-agent is not running"
  else
    fail "--verify-session gpg-agent stopped (status=$vs_status, out=$vs_output, agent=$(cat "$vs_dir/gpg-agent.log"))"
  fi

  vs_nogpg_bin="$vs_dir/nogpg-bin"
  mkdir -p "$vs_nogpg_bin"
  for vs_tool in env bash awk cat dirname grep id readlink sed stat tr; do
    if command -v "$vs_tool" >/dev/null 2>&1; then
      ln -sf "$(command -v "$vs_tool")" "$vs_nogpg_bin/$vs_tool"
    fi
  done
  ln -sf "$vs_dir/bin/loginctl" "$vs_nogpg_bin/loginctl"
  ln -sf "$vs_dir/bin/pkcheck" "$vs_nogpg_bin/pkcheck"
  ln -sf "$vs_dir/bin/gpgconf" "$vs_nogpg_bin/gpgconf"
  ln -sf "$ck_dir/bin/busctl" "$vs_nogpg_bin/busctl"
  : >"$vs_dir/gpgconf.log"
  : >"$vs_dir/gpg-agent.log"
  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_nogpg_bin" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_LOG="$vs_dir/gpgconf.log" GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_LOG="$vs_dir/gpg-agent.log" SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/gpgconf.log" && ! -s "$vs_dir/gpg-agent.log" && ! -s "$vs_dir/systemctl.log" &&
    "$vs_output" == *"GPG agent display: skip (gpg-connect-agent not found)"* &&
    "$vs_output" == *"Activation display: skip (systemctl not found)"* ]]; then
    pass "--verify-session skips GPG agent display and Activation display when gpg-connect-agent and systemctl are missing"
  else
    fail "--verify-session missing gpg-connect-agent/systemctl (status=$vs_status, out=$vs_output, gpgconf=$(cat "$vs_dir/gpgconf.log"), agent=$(cat "$vs_dir/gpg-agent.log"), systemctl=$(cat "$vs_dir/systemctl.log"))"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD WAYLAND_DISPLAY=wayland-1\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert [c["name"] for c in d["checks"]] == ["tty", "type", "keyring", "power_off", "gpg_agent_display", "activation_display"], d
assert d["checks"][4] == {
    "name": "gpg_agent_display",
    "status": "ok",
    "detail": "startup env has WAYLAND_DISPLAY=wayland-1",
    "fix": None,
}, d
PY
  then
    pass "--verify-session --json carries gpg_agent_display in order with status ok"
  else
    fail "--verify-session --json gpg_agent_display ok (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK="$vs_gpg_sock" \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    GPGCONF_SSH_SOCKET="$vs_gpg_sock" \
    GPG_AGENT_OUTPUT='D GPG_TTY=/dev/tty1\000\nD WAYLAND_DISPLAY=wayland-0\000\nOK\n' \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1, d
assert [c["name"] for c in d["checks"]] == ["tty", "type", "keyring", "power_off", "gpg_agent_display", "activation_display"], d
gpg = d["checks"][4]
assert gpg["status"] == "fail", d
assert "WAYLAND_DISPLAY=wayland-0" in gpg["detail"] and "wayland-1" in gpg["detail"], d
assert "gpg-connect-agent updatestartuptty /bye" in gpg["fix"] and "docs/gpg-agent.md" in gpg["fix"], d
PY
  then
    pass "--verify-session --json carries gpg_agent_display in order with fail and fix on stale WAYLAND_DISPLAY"
  else
    fail "--verify-session --json gpg_agent_display fail (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 5b-activation) Systemd user activation display check (Wayland ok + precedence, stale Wayland fail, missing Wayland fail, X11 ok + missing fail, unreachable user manager skip, missing display skip, JSON last).
  : >"$vs_dir/systemctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 DISPLAY=:0 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user\nDISPLAY=:99\nWAYLAND_DISPLAY=wayland-1' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_scargs="$(cat "$vs_dir/systemctl.log")"
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* &&
    "$vs_scargs" == "--user show-environment" && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session reports Activation display ok when systemd user environment matches WAYLAND_DISPLAY"
  else
    fail "--verify-session activation Wayland ok (status=$vs_status, out=$vs_output, systemctl=$vs_scargs, stub=$(cat "$STUB_LOG"))"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user\nWAYLAND_DISPLAY=wayland-0' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Activation display: fail (systemd user environment has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP ("* ]]; then
    pass "--verify-session fails Activation display with fix when systemd user environment has stale WAYLAND_DISPLAY"
  else
    fail "--verify-session activation stale Wayland (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_custom_home" XDG_STATE_HOME="$vs_custom_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=6 \
    LOGIN_FILE="$vs_custom_home/no-pam-login" PAM_KEYRING_STATE="$vs_custom_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'XDG_CURRENT_DESKTOP=sway\nXDG_SESSION_TYPE=wayland' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Activation display: fail (systemd user environment is missing WAYLAND_DISPLAY (expected wayland-1)) — fix: dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP ("* ]]; then
    pass "--verify-session fails Activation display with fix when systemd user environment is missing WAYLAND_DISPLAY"
  else
    fail "--verify-session activation missing Wayland (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY DISPLAY=:0 SSH_AUTH_SOCK= \
    HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user\nDISPLAY=:0' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Activation display: ok (systemd user environment has DISPLAY=:0)"* ]]; then
    pass "--verify-session reports Activation display ok on X11 when systemd user environment matches DISPLAY"
  else
    fail "--verify-session activation X11 ok (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY DISPLAY=:0 SSH_AUTH_SOCK= \
    HOME="$vs_xfce_home" XDG_STATE_HOME="$vs_xfce_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=5 \
    LOGIN_FILE="$vs_xfce_home/no-pam-login" PAM_KEYRING_STATE="$vs_xfce_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user' \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 &&
    "$vs_output" == *"Activation display: fail (systemd user environment is missing DISPLAY (expected :0)) — fix: dbus-update-activation-environment --systemd DISPLAY XAUTHORITY ("* ]]; then
    pass "--verify-session fails Activation display with X11 fix when systemd user environment is missing DISPLAY"
  else
    fail "--verify-session activation X11 missing (status=$vs_status, out=$vs_output)"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" SYSTEMCTL_EXIT=1 \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"Activation display: skip (systemd user manager is not reachable)"* &&
    "$(cat "$vs_dir/systemctl.log")" == "--user show-environment" ]]; then
    pass "--verify-session skips Activation display when systemd user manager is not reachable"
  else
    fail "--verify-session activation unreachable (status=$vs_status, out=$vs_output, systemctl=$(cat "$vs_dir/systemctl.log"))"
  fi

  : >"$vs_dir/systemctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_LOG="$vs_dir/systemctl.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/systemctl.log" &&
    "$vs_output" == *"Activation display: skip (neither WAYLAND_DISPLAY nor DISPLAY is set)"* ]]; then
    pass "--verify-session skips Activation display without calling systemctl when no display variable is set"
  else
    fail "--verify-session activation missing display (status=$vs_status, out=$vs_output, systemctl=$(cat "$vs_dir/systemctl.log"))"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_ENV_OUTPUT=$'HOME=/home/user\nWAYLAND_DISPLAY=wayland-1' \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert [c["name"] for c in d["checks"]] == ["tty", "type", "keyring", "power_off", "gpg_agent_display", "activation_display"], d
assert d["checks"][-1] == {
    "name": "activation_display",
    "status": "ok",
    "detail": "systemd user environment has WAYLAND_DISPLAY=wayland-1",
    "fix": None,
}, d
PY
  then
    pass "--verify-session --json puts activation_display last with status ok"
  else
    fail "--verify-session --json activation_display ok (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  set +e
  vs_output="$(env -u SHELLOPTS -u WAYLAND_DISPLAY -u DISPLAY WAYLAND_DISPLAY=wayland-1 SSH_AUTH_SOCK= \
    HOME="$vs_custom_home" XDG_STATE_HOME="$vs_custom_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=6 \
    LOGIN_FILE="$vs_custom_home/no-pam-login" PAM_KEYRING_STATE="$vs_custom_home/no-pam-keyring" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    SYSTEMCTL_ENV_OUTPUT=$'XDG_CURRENT_DESKTOP=sway' \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && ! -s "$vs_dir/json.err" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is False and d["status"] == "fail" and d["failures"] == 1, d
assert [c["name"] for c in d["checks"]] == ["tty", "type", "keyring", "power_off", "gpg_agent_display", "activation_display"], d
last = d["checks"][-1]
assert last["status"] == "fail", d
assert last["detail"] == "systemd user environment is missing WAYLAND_DISPLAY (expected wayland-1)", d
assert "dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP" in last["fix"], d
PY
  then
    pass "--verify-session --json puts activation_display last with fail and fix when WAYLAND_DISPLAY is missing"
  else
    fail "--verify-session --json activation_display fail (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi

  # 5c) Unset XDG_SESSION_ID resolves the session via `loginctl show-session auto -p Id` when available.
  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/loginctl-auto.log"
  : >"$ck_dir/busctl.log"
  : >"$vs_dir/pkcheck.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_AUTO_LOG="$vs_dir/loginctl-auto.log" LOGINCTL_AUTO_OUTPUT="Id=7" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  vs_largs="$(cat "$vs_dir/loginctl.log")"
  vs_aargs="$(cat "$vs_dir/loginctl-auto.log")"
  vs_pargs="$(cat "$vs_dir/pkcheck.log")"
  if [[ $vs_status -eq 0 &&
    "$vs_output" == *"TTY: ok (tty1, class=user; session 7 resolved by loginctl (XDG_SESSION_ID unset))"* &&
    "$vs_output" == *"Session type: ok (wayland for plasma)"* &&
    "$vs_output" == *"Keyring: ok (kwallet collection 'kdewallet' is unlocked)"* &&
    "$vs_output" == *"Power-off: ok (org.freedesktop.login1.power-off is allowed without a password)"* &&
    "$vs_aargs" == "show-session auto -p Id" &&
    "$vs_largs" == "show-session 7 -p TTY -p Type -p Class" &&
    -s "$vs_dir/pkcheck.log" && "$vs_pargs" =~ $vs_pk_re && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session resolves session via loginctl show-session auto when XDG_SESSION_ID is unset"
  else
    fail "--verify-session loginctl auto resolve (status=$vs_status, out=$vs_output, auto=$vs_aargs, loginctl=$vs_largs, pkcheck=$vs_pargs)"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/loginctl-auto.log"
  : >"$ck_dir/busctl.log"
  : >"$vs_dir/pkcheck.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_AUTO_LOG="$vs_dir/loginctl-auto.log" LOGINCTL_AUTO_EXIT=1 \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/pkcheck.log" && ! -s "$STUB_LOG" &&
    "$vs_output" == *"TTY: skip (XDG_SESSION_ID is unset; run from inside the desktop session)"* &&
    "$vs_output" == *"Session type: skip (XDG_SESSION_ID is unset; run from inside the desktop session)"* &&
    "$vs_output" == *"Power-off: skip (XDG_SESSION_ID is unset; run from inside the desktop session)"* ]]; then
    pass "--verify-session skips TTY, Session type, and Power-off when loginctl show-session auto fails"
  else
    fail "--verify-session loginctl auto failure (status=$vs_status, out=$vs_output, loginctl=$(cat "$vs_dir/loginctl.log"), pkcheck=$(cat "$vs_dir/pkcheck.log"))"
  fi

  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/loginctl-auto.log"
  : >"$ck_dir/busctl.log"
  : >"$vs_dir/pkcheck.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS -u XDG_SESSION_ID -u WAYLAND_DISPLAY -u DISPLAY SSH_AUTH_SOCK= \
    HOME="$vs_plasma_home" XDG_STATE_HOME="$vs_plasma_home/state" \
    PATH="$vs_dir/bin:$ck_dir/bin:$PATH" \
    LOGIN_FILE="$vs_plasma_home/no-pam-login" PAM_KEYRING_STATE="$vs_plasma_home/no-pam-keyring" \
    LOGINCTL_AUTO_LOG="$vs_dir/loginctl-auto.log" LOGINCTL_AUTO_OUTPUT="Id=7" \
    LOGINCTL_LOG="$vs_dir/loginctl.log" LOGINCTL_OUTPUT=$'TTY=tty1\nType=wayland\nClass=user' \
    KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    PKCHECK_LOG="$vs_dir/pkcheck.log" \
    bash "$REPO_ROOT/install.sh" --verify-session --json 2>"$vs_dir/json.err")"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && ! -s "$vs_dir/json.err" && ! -s "$STUB_LOG" ]] &&
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$vs_output" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert d["ok"] is True and d["status"] == "pass" and d["failures"] == 0, d
assert d["session_id"] == "7" and d["session_id_source"] == "loginctl", d
checks = {c["name"]: c for c in d["checks"]}
assert checks["tty"]["status"] == "ok", checks
assert checks["tty"]["detail"] == "tty1, class=user; session 7 resolved by loginctl (XDG_SESSION_ID unset)", checks
assert checks["type"]["status"] == "ok" and checks["power_off"]["status"] == "ok", checks
PY
  then
    pass "--verify-session --json reports session_id and session_id_source loginctl when resolved via show-session auto"
  else
    fail "--verify-session --json loginctl auto resolve (status=$vs_status, err=$(cat "$vs_dir/json.err"), out=$vs_output)"
  fi
fi

# 6) Mutual exclusion, --help precedence, and root refusal before calling loginctl, busctl, or sudo.
for vs_reject in combined combined-reversed combined-json combined-json-reversed duplicate duplicate-json \
  --dry-run --check-keyring --status --doctor; do
  vs_reject_args=(--verify-session)
  vs_message='--verify-session cannot be combined with any other option.'
  case "$vs_reject" in
    combined) vs_reject_args+=(--de xfce) ;;
    combined-reversed) vs_reject_args=(--de xfce --verify-session) ;;
    combined-json) vs_reject_args+=(--json --de xfce) ;;
    combined-json-reversed) vs_reject_args=(--de xfce --json --verify-session) ;;
    duplicate) vs_reject_args+=(--verify-session) ;;
    duplicate-json) vs_reject_args+=(--json --json) ;;
    --check-keyring) vs_reject_args+=(--check-keyring gnome); vs_message='--check-keyring cannot be combined with any other option.' ;;
    --status) vs_reject_args+=(--status); vs_message='--status cannot be combined with any other option.' ;;
    --doctor) vs_reject_args+=(--doctor); vs_message='--doctor cannot be combined with any other option (except --json).' ;;
    *) vs_reject_args+=("$vs_reject") ;;
  esac
  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/systemctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$ck_dir/home" PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGINCTL_LOG="$vs_dir/loginctl.log" SYSTEMCTL_LOG="$vs_dir/systemctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" "${vs_reject_args[@]}" 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *"$vs_message"* &&
    ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/systemctl.log" && ! -s "$ck_dir/busctl.log" && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session rejects $vs_reject before loginctl, busctl, or sudo"
  else
    fail "--verify-session rejection $vs_reject (status=$vs_status, output=$vs_output)"
  fi
done

for vs_help_order in "--verify-session --help" "--help --verify-session"; do
  read -r -a vs_help_args <<<"$vs_help_order"
  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/systemctl.log"
  : >"$ck_dir/busctl.log"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$ck_dir/home" PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGINCTL_LOG="$vs_dir/loginctl.log" SYSTEMCTL_LOG="$vs_dir/systemctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    bash "$REPO_ROOT/install.sh" "${vs_help_args[@]}" 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 0 && "$vs_output" == *"--verify-session [--json]"* &&
    "$vs_output" == *"--verify-session  verify"* &&
    ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/systemctl.log" && ! -s "$ck_dir/busctl.log" ]]; then
    pass "--help with --verify-session ($vs_help_order) prints usage without running the checks"
  else
    fail "--help with --verify-session ($vs_help_order) (status=$vs_status, output=$vs_output)"
  fi
done

if [[ $EUID -ne 0 && $can_unshare -eq 0 ]]; then
  skip "--verify-session refuses root (unshare -r unavailable)"
else
  : >"$vs_dir/loginctl.log"
  : >"$vs_dir/systemctl.log"
  : >"$ck_dir/busctl.log"
  : >"$STUB_LOG"
  set +e
  vs_output="$(env -u SHELLOPTS SSH_AUTH_SOCK= HOME="$ck_dir/home" PATH="$vs_dir/bin:$ck_dir/bin:$PATH" XDG_SESSION_ID=2 \
    LOGINCTL_LOG="$vs_dir/loginctl.log" SYSTEMCTL_LOG="$vs_dir/systemctl.log" KEYRING_CHECK_LOG="$ck_dir/busctl.log" KEYRING_CHECK_RESULT=unlocked \
    "${ck_root_runner[@]}" bash "$REPO_ROOT/install.sh" --verify-session 2>&1)"
  vs_status=$?
  set -e
  if [[ $vs_status -eq 1 && "$vs_output" == *'Do not run --verify-session as root'* &&
    ! -s "$vs_dir/loginctl.log" && ! -s "$vs_dir/systemctl.log" && ! -s "$ck_dir/busctl.log" && ! -s "$STUB_LOG" ]]; then
    pass "--verify-session refuses root before loginctl, busctl, or sudo"
  else
    fail "--verify-session root refusal (status=$vs_status, output=$vs_output)"
  fi
fi

# 7) --verify-session --sync-env runs failing gpg-agent/activation fixes, skips empty vars, honors --dry-run, and refuses invalid/SSH/root calls.
verify_session_sync_env_case() (
  local root="$TMP_DIR/verify_session_sync_env"
  local bin="$root/bin" nodbus_bin="$root/nodbus-bin"
  local home="$root/home" gnupg="$root/gnupg" state="$root/state"
  local stub_state="$root/stub-state"
  local sudo_log="$root/sudo.log" loginctl_log="$root/loginctl.log" busctl_log="$root/busctl.log"
  local pkcheck_log="$root/pkcheck.log" gpgconf_log="$root/gpgconf.log"
  local gpg_all_log="$root/gpg-all.log" gpg_update_log="$root/gpg-update.log"
  local systemctl_log="$root/systemctl.log" dbus_log="$root/dbus.log"
  local gpg_state="$stub_state/gpg-env" act_state="$stub_state/act-env"
  local gpg_sock="$stub_state/S.gpg-agent.ssh"
  local tool="" out="" rc=0 before_tree="" after_tree=""

  rm -rf -- "$root"
  mkdir -p "$bin" "$nodbus_bin" "$home" "$gnupg" "$state/lightxdm" "$stub_state"
  printf 'de=plasma\nno_packages=0\n' >"$state/lightxdm/install-choices"

  cat >"$bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$SYNC_SUDO_LOG"
exit 99
EOF
  cat >"$bin/loginctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_LOGINCTL_LOG"
if [[ -n "${SYNC_LOGINCTL_OUTPUT:-}" ]]; then
  printf '%s\n' "$SYNC_LOGINCTL_OUTPUT"
else
  printf 'TTY=tty1\nType=wayland\nClass=user\n'
fi
exit 0
EOF
  cat >"$bin/busctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_BUSCTL_LOG"
printf 'b false\n'
exit 0
EOF
  cat >"$bin/pkcheck" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_PKCHECK_LOG"
exit 0
EOF
  cat >"$bin/gpgconf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_GPGCONF_LOG"
if [[ "${1:-}" == "--list-dirs" && "${2:-}" == "agent-ssh-socket" ]]; then
  printf '%s\n' "$SYNC_GPG_SOCK"
fi
exit 0
EOF
  cat >"$bin/gpg-connect-agent" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_GPG_ALL_LOG"
has_no_autostart=0
is_update=0
is_startup_env=0
for arg in "$@"; do
  case "$arg" in
    --no-autostart) has_no_autostart=1 ;;
    updatestartuptty) is_update=1 ;;
    *"GETINFO std_startup_env"*) is_startup_env=1 ;;
  esac
done
if [[ $is_update -eq 1 ]]; then
  printf '%s\n' "$*" >>"$SYNC_GPG_UPDATE_LOG"
  if [[ "${SYNC_GPG_FAIL:-0}" == "1" ]]; then
    exit 3
  fi
  if [[ "${SYNC_GPG_NO_AGENT:-0}" == "1" && $has_no_autostart -eq 1 ]]; then
    printf '%s\n' "gpg-connect-agent: no running gpg-agent - starting isn't allowed" >&2
    exit 1
  fi
  if [[ "${SYNC_GPG_NO_UPDATE:-0}" != "1" ]]; then
    {
      printf 'GPG_TTY=/dev/tty1\n'
      [[ -z "${WAYLAND_DISPLAY:-}" ]] || printf 'WAYLAND_DISPLAY=%s\n' "$WAYLAND_DISPLAY"
      [[ -z "${DISPLAY:-}" ]] || printf 'DISPLAY=%s\n' "$DISPLAY"
    } >"$SYNC_GPG_STATE"
  fi
  printf 'OK\n'
  exit 0
fi
if [[ $is_startup_env -eq 1 ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "$line" ]] || continue
    printf 'D %s\000\n' "$line"
  done <"$SYNC_GPG_STATE"
  printf 'OK\n'
  exit 0
fi
printf 'OK\n'
exit 0
EOF
  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_SYSTEMCTL_LOG"
if [[ "${1:-}" == "--user" && "${2:-}" == "show-environment" ]]; then
  cat -- "$SYNC_ACT_STATE"
  exit 0
fi
exit 1
EOF
  cat >"$bin/dbus-update-activation-environment" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SYNC_DBUS_LOG"
if [[ "${SYNC_DBUS_FAIL:-0}" == "1" ]]; then
  exit 4
fi
tmp_file="${SYNC_ACT_STATE}.tmp"
cp -- "$SYNC_ACT_STATE" "$tmp_file"
for arg in "$@"; do
  [[ "$arg" == "--systemd" ]] && continue
  if [[ "$arg" == *=* ]]; then
    key="${arg%%=*}"
    val="${arg#*=}"
  else
    key="$arg"
    val="${!arg-}"
  fi
  awk -v k="$key" 'index($0, k "=") != 1' "$tmp_file" >"${tmp_file}.next"
  printf '%s=%s\n' "$key" "$val" >>"${tmp_file}.next"
  mv -f -- "${tmp_file}.next" "$tmp_file"
done
mv -f -- "$tmp_file" "$SYNC_ACT_STATE"
exit 0
EOF
  chmod +x "$bin"/*

  for tool in env bash awk cat cp dirname grep id mv readlink sed stat tr; do
    if command -v "$tool" >/dev/null 2>&1; then
      ln -sf "$(command -v "$tool")" "$nodbus_bin/$tool"
    fi
  done
  for tool in sudo loginctl busctl pkcheck gpgconf gpg-connect-agent systemctl; do
    ln -sf "$bin/$tool" "$nodbus_bin/$tool"
  done

  reset_sync_logs() {
    : >"$sudo_log"
    : >"$loginctl_log"
    : >"$busctl_log"
    : >"$pkcheck_log"
    : >"$gpgconf_log"
    : >"$gpg_all_log"
    : >"$gpg_update_log"
    : >"$systemctl_log"
    : >"$dbus_log"
  }

  tree_snapshot() {
    (
      cd "$root" || exit 1
      find home gnupg state | LC_ALL=C sort
    )
  }

  before_tree="$(tree_snapshot)"

  # (f1) Invalid option combinations are refused before any stub runs.
  local bad_combo="" bad_expect=""
  local -a bad_argv=()
  for bad_combo in \
    "--verify-session --sync-env --json|--sync-env cannot be combined with --json." \
    "--sync-env --json|--json requires --status, --preflight, --doctor, --list-sessions, --check-keyring, or --verify-session." \
    "--sync-env|--sync-env requires --verify-session." \
    "--sync-env --dry-run|--sync-env requires --verify-session."; do
    read -r -a bad_argv <<<"${bad_combo%%|*}"
    bad_expect="${bad_combo#*|}"
    reset_sync_logs
    rc=0
    out="$(
      env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
        HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
        LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
        SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
        SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
        SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
        SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
        bash "$REPO_ROOT/install.sh" "${bad_argv[@]}" 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"$bad_expect"* || -s "$sudo_log" || -s "$loginctl_log" ||
      -s "$busctl_log" || -s "$gpg_all_log" || -s "$systemctl_log" || -s "$dbus_log" ]]; then
      echo "bad combo (${bad_argv[*]}): rc=$rc out=$out"
      return 1
    fi
  done

  # (f2) Root refusal (with and without --dry-run) via unshare -r when non-root.
  if [[ $EUID -eq 0 || $can_unshare -eq 1 ]]; then
    local -a root_runner=()
    [[ $EUID -eq 0 ]] || root_runner=(unshare -r)
    local root_combo=""
    local -a root_argv=()
    for root_combo in "--verify-session --sync-env" "--verify-session --sync-env --dry-run"; do
      read -r -a root_argv <<<"$root_combo"
      reset_sync_logs
      rc=0
      out="$(
        env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
          HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
          LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
          SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
          SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
          SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
          SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
          "${root_runner[@]}" bash "$REPO_ROOT/install.sh" "${root_argv[@]}" 2>&1
      )" || rc=$?
      if [[ $rc -ne 1 || "$out" != *'Do not run --verify-session as root'* || -s "$sudo_log" ||
        -s "$loginctl_log" || -s "$busctl_log" || -s "$gpg_all_log" || -s "$systemctl_log" || -s "$dbus_log" ]]; then
        echo "root refusal (${root_argv[*]}): rc=$rc out=$out"
        return 1
      fi
    done
  fi

  if [[ $EUID -eq 0 ]]; then
    return 0
  fi

  # (f3) SSH refusal when SSH_CONNECTION or SSH_TTY is set (also with --dry-run).
  local ssh_case=""
  for ssh_case in conn tty tty-dry; do
    reset_sync_logs
    local -a ssh_env=() ssh_argv=(--verify-session --sync-env)
    case "$ssh_case" in
      conn) ssh_env=(SSH_CONNECTION="127.0.0.1 50000 127.0.0.1 22") ;;
      tty) ssh_env=(SSH_TTY="/dev/pts/0") ;;
      tty-dry) ssh_env=(SSH_TTY="/dev/pts/0"); ssh_argv+=(--dry-run) ;;
    esac
    rc=0
    out="$(
      env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
        "${ssh_env[@]}" WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
        HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
        LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
        SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
        SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
        SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
        SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
        bash "$REPO_ROOT/install.sh" "${ssh_argv[@]}" 2>&1
    )" || rc=$?
    if [[ $rc -ne 1 || "$out" != *'Refusing --sync-env over SSH'* || -s "$sudo_log" ||
      -s "$loginctl_log" || -s "$busctl_log" || -s "$gpg_all_log" || -s "$systemctl_log" || -s "$dbus_log" ]]; then
      echo "ssh refusal ($ssh_case): rc=$rc out=$out"
      return 1
    fi
  done

  # (a) Stale Wayland gpg-agent startup env -> gpg stub logs --no-autostart updatestartuptty, recheck passes, exit 0.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$gpg_update_log")" != "--no-autostart updatestartuptty /bye" || -s "$dbus_log" || -s "$sudo_log" ||
    "$(<"$gpg_all_log")" != $'--no-autostart GETINFO std_startup_env /bye\n--no-autostart updatestartuptty /bye\n--no-autostart GETINFO std_startup_env /bye' ||
    "$out" != *"synced: gpg_agent_display (gpg-connect-agent --no-autostart updatestartuptty /bye)"* ||
    "$out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$out" == *"synced: activation_display"* ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ]]; then
    echo "row (a) stale gpg Wayland failed: rc=$rc gpg_upd=$(<"$gpg_update_log") gpg_all=$(<"$gpg_all_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (a2) If updatestartuptty does not fix the agent's startup env, recheck keeps fail + persistent-startup hint and exits 1.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" SYNC_GPG_NO_UPDATE=1 \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || "$(<"$gpg_update_log")" != "--no-autostart updatestartuptty /bye" ||
    "$out" != *"synced: gpg_agent_display (gpg-connect-agent --no-autostart updatestartuptty /bye)"* ||
    "$out" != *"GPG agent display: fail (startup env has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart"* ]]; then
    echo "row (a2) unfixed gpg recheck failed: rc=$rc gpg_upd=$(<"$gpg_update_log") out=$out"
    return 1
  fi

  # (a3) If updatestartuptty exits non-zero, print sync failed, recheck still fails with persistent-startup hint, and exit 1.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" SYNC_GPG_FAIL=1 \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || "$(<"$gpg_update_log")" != "--no-autostart updatestartuptty /bye" || -s "$dbus_log" || -s "$sudo_log" ||
    $'\n'"$out"$'\n' != *$'\n'"sync failed: gpg_agent_display (gpg-connect-agent --no-autostart updatestartuptty /bye; exited 3)"$'\n'* ||
    "$out" == *"synced:"* ||
    "$out" != *"GPG agent display: fail (startup env has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart"* ||
    "$out" != *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* ||
    "$(wc -l <"$gpg_all_log")" -ne 3 || "$(wc -l <"$systemctl_log")" -ne 2 ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ||
    "$(tree_snapshot)" != "$before_tree" ]]; then
    echo "row (a3) failed gpg updatestartuptty: rc=$rc gpg_upd=$(<"$gpg_update_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (a4) Without a running agent at sync time, --no-autostart makes the stub fail instead of starting a fresh agent, and recheck still fails.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" SYNC_GPG_NO_AGENT=1 \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || "$(<"$gpg_update_log")" != "--no-autostart updatestartuptty /bye" || -s "$dbus_log" || -s "$sudo_log" ||
    "$(<"$gpg_all_log")" != $'--no-autostart GETINFO std_startup_env /bye\n--no-autostart updatestartuptty /bye\n--no-autostart GETINFO std_startup_env /bye' ||
    "$(<"$gpg_state")" != $'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0' ||
    $'\n'"$out"$'\n' != *$'\n'"sync failed: gpg_agent_display (gpg-connect-agent --no-autostart updatestartuptty /bye; exited 1)"$'\n'* ||
    "$out" == *"synced:"* ||
    "$out" != *"GPG agent display: fail (startup env has WAYLAND_DISPLAY=wayland-0, expected wayland-1) — fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart"* ||
    "$out" != *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* ||
    "$(wc -l <"$systemctl_log")" -ne 2 ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ||
    "$(tree_snapshot)" != "$before_tree" ]]; then
    echo "row (a4) no running gpg-agent on sync: rc=$rc gpg_upd=$(<"$gpg_update_log") gpg_all=$(<"$gpg_all_log") state=$(<"$gpg_state") out=$out"
    return 1
  fi

  # (b) Missing activation WAYLAND_DISPLAY -> dbus stub logs --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP, recheck passes, exit 0.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$dbus_log")" != "--systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP" ||
    -s "$gpg_update_log" || -s "$sudo_log" ||
    "$out" != *"synced: activation_display (dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP)"* ||
    "$out" != *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* ||
    "$out" == *"synced: gpg_agent_display"* ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ]]; then
    echo "row (b) missing activation Wayland failed: rc=$rc dbus=$(<"$dbus_log") gpg_upd=$(<"$gpg_update_log") out=$out"
    return 1
  fi

  # (b2) Empty variables in the current environment are skipped instead of pushed empty (Wayland and X11).
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP= SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$dbus_log")" != "--systemd WAYLAND_DISPLAY" ||
    "$out" != *"synced: activation_display (dbus-update-activation-environment --systemd WAYLAND_DISPLAY)"* ]]; then
    echo "row (b2) empty XDG_CURRENT_DESKTOP skip failed: rc=$rc dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  local x11_state="$root/x11-state"
  mkdir -p "$x11_state/lightxdm"
  printf 'de=xfce\nno_packages=0\n' >"$x11_state/lightxdm/install-choices"
  printf 'GPG_TTY=/dev/tty1\nDISPLAY=:0\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      DISPLAY=:0 XAUTHORITY= SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$x11_state" PATH="$bin:$PATH" XDG_SESSION_ID=5 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$dbus_log")" != "--systemd DISPLAY" ]]; then
    echo "row (b2) empty XAUTHORITY skip failed: rc=$rc dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      DISPLAY=:0 XAUTHORITY="$stub_state/Xauthority" SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$x11_state" PATH="$bin:$PATH" XDG_SESSION_ID=5 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_LOGINCTL_OUTPUT=$'TTY=tty1\nType=x11\nClass=user' \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || "$(<"$dbus_log")" != "--systemd DISPLAY XAUTHORITY" ]]; then
    echo "row (b2) X11 DISPLAY+XAUTHORITY failed: rc=$rc dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (b3) If dbus-update-activation-environment exits non-zero, print sync failed, recheck still fails with persistent-startup hint, and exit 1.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" SYNC_DBUS_FAIL=1 \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || "$(<"$dbus_log")" != "--systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP" ||
    -s "$gpg_update_log" || -s "$sudo_log" || "$(<"$act_state")" != "HOME=$home" ||
    $'\n'"$out"$'\n' != *$'\n'"sync failed: activation_display (dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP; exited 4)"$'\n'* ||
    "$out" == *"synced:"* ||
    "$out" != *"Activation display: fail (systemd user environment is missing WAYLAND_DISPLAY (expected wayland-1)) — fix: dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP (run from the compositor's own startup"* ||
    "$out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$(wc -l <"$gpg_all_log")" -ne 2 || "$(wc -l <"$systemctl_log")" -ne 2 ||
    "$(wc -l <"$loginctl_log")" -ne 1 || "$(wc -l <"$busctl_log")" -ne 1 || "$(wc -l <"$pkcheck_log")" -ne 1 ||
    "$(tree_snapshot)" != "$before_tree" ]]; then
    echo "row (b3) failed activation sync: rc=$rc dbus=$(<"$dbus_log") gpg_upd=$(<"$gpg_update_log") out=$out"
    return 1
  fi

  # (c) Both checks ok -> no updatestartuptty or dbus-update-activation-environment call, exit 0.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\nWAYLAND_DISPLAY=wayland-1\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 0 || -s "$gpg_update_log" || -s "$dbus_log" || -s "$sudo_log" ||
    "$out" == *"synced:"* || "$out" == *"would run:"* ||
    "$out" != *"GPG agent display: ok (startup env has WAYLAND_DISPLAY=wayland-1)"* ||
    "$out" != *"Activation display: ok (systemd user environment has WAYLAND_DISPLAY=wayland-1)"* ]]; then
    echo "row (c) both ok failed: rc=$rc gpg_upd=$(<"$gpg_update_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (d) --dry-run -> prints would run lines for both failing checks, calls no sync stubs, keeps persistent-startup hints.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-0\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$bin:$PATH" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env --dry-run 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || -s "$gpg_update_log" || -s "$dbus_log" || -s "$sudo_log" ||
    "$out" != *"would run: gpg-connect-agent --no-autostart updatestartuptty /bye"* ||
    "$out" != *"would run: dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP"* ||
    "$out" == *"synced:"* ||
    "$out" != *"— fix: gpg-connect-agent updatestartuptty /bye (for a compositor without XDG autostart"* ||
    "$out" != *"run from the compositor's own startup"* ]]; then
    echo "row (d) dry-run failed: rc=$rc gpg_upd=$(<"$gpg_update_log") dbus=$(<"$dbus_log") out=$out"
    return 1
  fi

  # (e) dbus-update-activation-environment missing -> keeps Activation display fail with a note and persistent hint, exit 1.
  printf 'GPG_TTY=/dev/tty1\nWAYLAND_DISPLAY=wayland-1\n' >"$gpg_state"
  printf 'HOME=%s\n' "$home" >"$act_state"
  reset_sync_logs
  rc=0
  out="$(
    env -u SHELLOPTS -u SSH_CONNECTION -u SSH_TTY -u WAYLAND_DISPLAY -u DISPLAY -u XDG_CURRENT_DESKTOP -u XAUTHORITY \
      WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=sway SSH_AUTH_SOCK="$gpg_sock" \
      HOME="$home" GNUPGHOME="$gnupg" XDG_STATE_HOME="$state" PATH="$nodbus_bin" XDG_SESSION_ID=2 \
      LOGIN_FILE="$root/no-pam-login" PAM_KEYRING_STATE="$root/no-pam-keyring" \
      SYNC_SUDO_LOG="$sudo_log" SYNC_LOGINCTL_LOG="$loginctl_log" SYNC_BUSCTL_LOG="$busctl_log" \
      SYNC_PKCHECK_LOG="$pkcheck_log" SYNC_GPGCONF_LOG="$gpgconf_log" SYNC_GPG_ALL_LOG="$gpg_all_log" \
      SYNC_GPG_UPDATE_LOG="$gpg_update_log" SYNC_SYSTEMCTL_LOG="$systemctl_log" SYNC_DBUS_LOG="$dbus_log" \
      SYNC_GPG_SOCK="$gpg_sock" SYNC_GPG_STATE="$gpg_state" SYNC_ACT_STATE="$act_state" \
      bash "$REPO_ROOT/install.sh" --verify-session --sync-env 2>&1
  )" || rc=$?
  if [[ $rc -ne 1 || -s "$gpg_update_log" || -s "$dbus_log" || -s "$sudo_log" ||
    "$out" != *"Activation display: fail ("* ||
    "$out" != *"dbus-update-activation-environment not found"* ||
    "$out" != *"run from the compositor's own startup"* ||
    "$out" == *"synced: activation_display"* ]]; then
    echo "row (e) missing dbus binary failed: rc=$rc out=$out"
    return 1
  fi

  after_tree="$(tree_snapshot)"
  if [[ "$after_tree" != "$before_tree" ]]; then
    echo "sync-env modified files under home/gnupg/state: before=[$before_tree] after=[$after_tree]"
    return 1
  fi
)
if vs_sync_out="$(verify_session_sync_env_case 2>&1)"; then
  pass "--verify-session --sync-env runs failing gpg-agent and activation fixes, skips empty vars, honors --dry-run, and refuses SSH, --json, bare --sync-env, and root"
else
  fail "--verify-session --sync-env: $vs_sync_out"
fi
rm -rf "$TMP_DIR/verify_session_sync_env"

for dr_de in xfce plasma gnome custom-x11 custom-wayland custom-gnome custom-kwallet-x11 custom-kwallet-wayland; do
  dr_case="$dr_dir/$dr_de"
  dr_preview_home="$dr_case/preview-home"
  dr_real_home="$dr_case/real-home"
  dr_flags=()
  dr_template=".xinitrc-$dr_de"
  case "$dr_de" in
    plasma | gnome) dr_template=".wayland-session-$dr_de" ;;
    custom-x11) dr_flags=(--no-packages) ;;
    custom-wayland) dr_flags=(--no-packages); dr_template=".wayland-session-$dr_de" ;;
    custom-gnome) dr_flags=(--no-packages --keyring gnome) ;;
    custom-kwallet-x11) dr_flags=(--no-packages --keyring kwallet) ;;
    custom-kwallet-wayland) dr_flags=(--no-packages --keyring kwallet); dr_template=".wayland-session-$dr_de" ;;
  esac
  for dr_home in "$dr_preview_home" "$dr_real_home"; do
    mkdir -p "$dr_home/.config/lightxdm"
    printf 'keep this file\n' >"$dr_home/keep"
    case "$dr_de" in
      custom-*) printf '#!/bin/bash\nexec i3\n' >"$dr_home/.config/lightxdm/$dr_template" ;;
      *) cp "$REPO_ROOT/dotfiles/$dr_template" "$dr_home/.config/lightxdm/$dr_template" ;;
    esac
  done
  mkdir -p "$dr_case/preview-system" "$dr_case/real-system"
  for dr_system in "$dr_case/preview-system" "$dr_case/real-system"; do
    printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$dr_system/login"
    printf 'previous.service\n' >"$dr_system/dm-state"
  done
  cp -a "$dr_preview_home" "$dr_case/home-before"
  cp -a "$dr_case/preview-system" "$dr_case/system-before"
  dr_home_tree="$(find "$dr_preview_home" -printf '%P %y %m %l\n' | sort)"
  find "$dr_real_home" -type f -printf '%P\n' | sort >"$dr_case/files-before"

  : >"$STUB_LOG"
  set +e
  dr_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$dr_preview_home" USER=testuser \
    PATH="$dr_bin:$PATH" LOGIN_FILE="$dr_case/preview-system/login" \
    DM_STATE_FILE="$dr_case/preview-system/dm-state" \
    GNOME_SESSION_TYPE_DEST="$dr_case/preview-system/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$dr_case/preview-system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$dr_case/preview-system/getty.d" OVERRIDE_DIR="$dr_case/preview-system/getty.d" \
    bash "$REPO_ROOT/install.sh" --dry-run --de "$dr_de" "${dr_flags[@]}" 2>"$dr_case/preview.err")"
  dr_status=$?
  set -e
  if [[ $dr_status -eq 0 && ! -s "$dr_case/preview.err" &&
    "$dr_home_tree" == "$(find "$dr_preview_home" -printf '%P %y %m %l\n' | sort)" ]] &&
    diff -r "$dr_case/home-before" "$dr_preview_home" >/dev/null &&
    diff -r "$dr_case/system-before" "$dr_case/preview-system" >/dev/null &&
    ! grep -Eq '^(sudo |pacman |systemctl (disable|enable|daemon-reload))' "$STUB_LOG"; then
    pass "--dry-run --de $dr_de leaves HOME, PAM and display-manager state untouched without sudo"
  else
    fail "--dry-run --de $dr_de changed inputs or failed (status=$dr_status, out=$dr_out, err=$(cat "$dr_case/preview.err"), log=$(cat "$STUB_LOG"))"
  fi

  # Use the real configuration helpers with command stubs and a separate home/system.
  # shellcheck disable=SC2016  # source and override check_root inside the isolated child
  if env -u SHELLOPTS -u SUDO_USER HOME="$dr_real_home" USER=testuser \
    PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_case/real-system/login" \
    DM_STATE_FILE="$dr_case/real-system/dm-state" \
    GNOME_SESSION_TYPE_DEST="$dr_case/real-system/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$dr_case/real-system/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$dr_case/real-system/getty.d" OVERRIDE_DIR="$dr_case/real-system/getty.d" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' \
    _ "$REPO_ROOT" --de "$dr_de" "${dr_flags[@]}" >"$dr_case/install.out" 2>&1; then
    dr_destinations=()
    while IFS= read -r dr_line; do
      case "$dr_line" in
        "Dotfile: $dr_preview_home/"*) dr_destinations+=("${dr_line#"Dotfile: $dr_preview_home/"}") ;;
        "Install choices: $dr_preview_home/"*) dr_destinations+=("${dr_line#"Install choices: $dr_preview_home/"}") ;;
        "Dotfile record: $dr_preview_home/"*) dr_destinations+=("${dr_line#"Dotfile record: $dr_preview_home/"}") ;;
      esac
    done <<<"$dr_out"
    printf '%s\n' "${dr_destinations[@]}" | sort >"$dr_case/preview-files"
    # Preservation markers accompany the dotfiles; they are not dotfile destinations.
    find "$dr_real_home" -type f ! -name '*.lightxdm.absent' -printf '%P\n' | sort >"$dr_case/files-after"
    comm -13 "$dr_case/files-before" "$dr_case/files-after" >"$dr_case/created-files"
    dr_packages="$(sed -n '/^Packages:$/,/^PAM keyring:/{ /^Packages:$/d; /^PAM keyring:/d; p; }' <<<"$dr_out")"
    if cmp -s "$dr_case/preview-files" "$dr_case/created-files" &&
      [[ "$dr_out" == *"Desktop: $dr_de"* && "$dr_out" == *"Template: $dr_preview_home/.config/lightxdm/$dr_template"* &&
      "$dr_out" == *'TTY1 autologin: unchanged'* ]] &&
      { [[ ${#dr_flags[@]} -gt 0 && "$dr_out" == *'Packages: skipped (--no-packages)'* ]] ||
        [[ "$dr_packages" == "$(list_packages "$dr_de")" ]]; }; then
      pass "--dry-run --de $dr_de lists exactly the real install's dotfile destinations and packages"
    else
      fail "--dry-run destinations/packages differ from the real $dr_de install (preview=$dr_out, created=$(cat "$dr_case/created-files"))"
    fi
    dr_units="$(sed -n 's/^Display manager: //p' <<<"$dr_out")"
    if [[ "$dr_units" == $'sddm.service\nlxdm.service' &&
      "$(cat "$dr_case/real-system/dm-state")" == $'previous.service\nsddm.service\nlxdm.service' ]] &&
      grep -Fxq -- "$(sed -n '/^auth.*optional/p' <<<"$dr_out")" "$dr_case/real-system/login" &&
      grep -Fxq -- "$(sed -n '/^session.*optional.*pam_\(kwallet5\|gnome_keyring\)/p' <<<"$dr_out")" "$dr_case/real-system/login"; then
      pass "--dry-run --de $dr_de agrees with real PAM additions and enabled display managers"
    else
      fail "--dry-run --de $dr_de PAM/display-manager preview (out=$dr_out)"
    fi
    case "$dr_de" in
      custom-*)
        dr_expected_auth="$PAM_GNOME_KEYRING_AUTH"
        dr_expected_session="$PAM_GNOME_KEYRING_SESSION"
        dr_other_module=pam_kwallet5.so
        if [[ "$dr_de" == custom-kwallet-* ]]; then
          dr_expected_auth="$PAM_KWALLET_AUTH"
          dr_expected_session="$PAM_KWALLET_SESSION"
          dr_other_module=pam_gnome_keyring.so
        fi
        if grep -Fxq -- "$dr_expected_auth" <<<"$dr_out" &&
          grep -Fxq -- "$dr_expected_session" <<<"$dr_out" &&
          grep -Fxq -- "$dr_expected_auth" "$dr_case/real-system/login" &&
          grep -Fxq -- "$dr_expected_session" "$dr_case/real-system/login" &&
          ! grep -Fq -- "$dr_other_module" <<<"$dr_out" &&
          ! grep -Fq -- "$dr_other_module" "$dr_case/real-system/login"; then
          pass "$dr_de preview and installation use the expected keyring backend"
        else
          fail "$dr_de keyring backend (preview=$dr_out, login=$(cat "$dr_case/real-system/login"))"
        fi
        ;;
    esac
    if [[ "$dr_de" == gnome ]] &&
      ! grep -Fxq 'session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser' <<<"$dr_out"; then
      fail "GNOME dry-run omits the resolved session-type block"
    fi
  else
    fail "real stubbed install for dry-run comparison ($dr_de): $(cat "$dr_case/install.out")"
  fi
done

# --dry-run of a keyring install warns when an active TTY1 autologin drop-in is present (lightXDM or foreign)
dr_auto_case="$dr_dir/autologin_dropin_warn"
dr_auto_home="$dr_auto_case/home"
dr_auto_sys="$dr_auto_case/system"
dr_auto_dropin_dir="$dr_auto_sys/getty.d"
mkdir -p "$dr_auto_home/.config/lightxdm" "$dr_auto_dropin_dir"
cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$dr_auto_home/.config/lightxdm/.xinitrc-xfce"
printf '#%%PAM-1.0\nauth include system-local-login\nsession include system-local-login\n' >"$dr_auto_sys/login"
printf 'previous.service\n' >"$dr_auto_sys/dm-state"

run_dr_auto_preview() {
  env -u SHELLOPTS -u SUDO_USER HOME="$dr_auto_home" USER=testuser \
    PATH="$dr_bin:$PATH" LOGIN_FILE="$dr_auto_sys/login" \
    PAM_KEYRING_STATE="$dr_auto_sys/pam-keyring" \
    PAM_LOGIN_BASE_STATE="$dr_auto_sys/pam-login-base" \
    DM_STATE_FILE="$dr_auto_sys/dm-state" \
    GNOME_SESSION_TYPE_DEST="$dr_auto_sys/gnome-session-type.conf" \
    DISPLAY_MANAGER_LINK="$dr_auto_sys/display-manager.service" \
    AUTOLOGIN_DROPIN_DIR="$dr_auto_dropin_dir" OVERRIDE_DIR="$dr_auto_dropin_dir" \
    bash "$REPO_ROOT/install.sh" --dry-run "$@" 2>&1
}

set +e
dr_auto_none_out="$(run_dr_auto_preview --de xfce)"
dr_auto_none_rc=$?

printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I \$TERM\n" >"$dr_auto_dropin_dir/lightxdm-autologin.conf"
dr_auto_lxdm_out="$(run_dr_auto_preview --de xfce)"
dr_auto_lxdm_rc=$?
dr_auto_nokeyring_out="$(run_dr_auto_preview --de xfce --no-keyring)"
dr_auto_nokeyring_rc=$?

rm -f "$dr_auto_dropin_dir/lightxdm-autologin.conf"
printf "[Service]\nExecStart=\nExecStart=-/sbin/agetty --noclear --autologin testuser %%I \$TERM\n" >"$dr_auto_dropin_dir/autologin.conf"
dr_auto_foreign_out="$(run_dr_auto_preview --de xfce)"
dr_auto_foreign_rc=$?
dr_auto_pam_only_out="$(run_dr_auto_preview --pam-only --de xfce)"
dr_auto_pam_only_rc=$?
set -e

if [[ $dr_auto_none_rc -eq 0 && "$dr_auto_none_out" != *"autologin logs in without a password"* &&
  $dr_auto_lxdm_rc -eq 0 &&
  "$dr_auto_lxdm_out" == *"$dr_auto_dropin_dir/lightxdm-autologin.conf"* &&
  "$dr_auto_lxdm_out" == *"sudo $CMD_AUTOLOGIN --disable"* &&
  $dr_auto_nokeyring_rc -eq 0 &&
  "$dr_auto_nokeyring_out" != *"autologin logs in without a password"* &&
  $dr_auto_foreign_rc -eq 0 &&
  "$dr_auto_foreign_out" == *"$dr_auto_dropin_dir/autologin.conf"* &&
  "$dr_auto_foreign_out" == *"sudo rm $dr_auto_dropin_dir/autologin.conf && sudo systemctl daemon-reload"* &&
  $dr_auto_pam_only_rc -eq 0 &&
  "$dr_auto_pam_only_out" == *"$dr_auto_dropin_dir/autologin.conf"* &&
  "$dr_auto_pam_only_out" == *"sudo rm $dr_auto_dropin_dir/autologin.conf && sudo systemctl daemon-reload"* ]]; then
  pass "--dry-run keyring preview names active lightXDM or foreign autologin drop-in and how to disable it"
else
  fail "--dry-run autologin drop-in warning (none=$dr_auto_none_rc:$dr_auto_none_out | lxdm=$dr_auto_lxdm_rc:$dr_auto_lxdm_out | nokeyring=$dr_auto_nokeyring_rc:$dr_auto_nokeyring_out | foreign=$dr_auto_foreign_rc:$dr_auto_foreign_out | pam_only=$dr_auto_pam_only_rc:$dr_auto_pam_only_out)"
fi


# Preview the exact GNOME rules a KWallet install removes, including the legacy auth rule.
for dr_remove_de in plasma custom-kwallet; do
  dr_remove_dir="$dr_dir/removals-$dr_remove_de"
  mkdir -p "$dr_remove_dir/home/.config/lightxdm" "$dr_remove_dir/system"
  dr_remove_flags=()
  if [[ "$dr_remove_de" == plasma ]]; then
    cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$dr_remove_dir/home/.config/lightxdm/"
  else
    printf '#!/bin/bash\nexec i3\n' >"$dr_remove_dir/home/.config/lightxdm/.xinitrc-$dr_remove_de"
    dr_remove_flags=(--no-packages --keyring kwallet)
  fi
  write_stock_login "$dr_remove_dir/system/login.lightxdm.bak"
  {
    cat "$dr_remove_dir/system/login.lightxdm.bak"
    printf '%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" \
      'auth       optional   pam_gnome_keyring.so auto_start'
  } >"$dr_remove_dir/system/login"
  cp "$dr_remove_dir/system/login" "$dr_remove_dir/login-before"
  : >"$STUB_LOG"
  dr_remove_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$dr_remove_dir/home" USER=testuser \
    PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_remove_dir/system/login" \
    DM_STATE_FILE="$dr_remove_dir/system/dm-state" AUTOLOGIN_DROPIN_DIR="$dr_remove_dir/system/getty.d" \
    DISPLAY_MANAGER_LINK="$dr_remove_dir/system/display-manager.service" \
    bash "$REPO_ROOT/install.sh" --dry-run --de "$dr_remove_de" "${dr_remove_flags[@]}")"
  # shellcheck disable=SC2016  # expand inside the child shell
  if cmp -s "$dr_remove_dir/login-before" "$dr_remove_dir/system/login" &&
    ! grep -q '^sudo ' "$STUB_LOG" &&
    env -u SHELLOPTS -u SUDO_USER HOME="$dr_remove_dir/home" USER=testuser \
      PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_remove_dir/system/login" \
      DM_STATE_FILE="$dr_remove_dir/system/dm-state" AUTOLOGIN_DROPIN_DIR="$dr_remove_dir/system/getty.d" \
      DISPLAY_MANAGER_LINK="$dr_remove_dir/system/display-manager.service" \
      bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' \
      _ "$REPO_ROOT" --de "$dr_remove_de" "${dr_remove_flags[@]}" >"$dr_remove_dir/install.out" 2>&1; then
    sed -n 's/^  remove: //p' <<<"$dr_remove_out" | sort >"$dr_remove_dir/preview-removals"
    comm -23 <(sort "$dr_remove_dir/login-before") <(sort "$dr_remove_dir/system/login") >"$dr_remove_dir/actual-removals"
    if [[ $(wc -l <"$dr_remove_dir/actual-removals") -eq 3 ]] &&
      cmp -s "$dr_remove_dir/preview-removals" "$dr_remove_dir/actual-removals" &&
      grep -Fxq -- "$PAM_KWALLET_AUTH" <<<"$dr_remove_out" &&
      grep -Fxq -- "$PAM_KWALLET_SESSION" <<<"$dr_remove_out" &&
      grep -Fxq -- "$PAM_KWALLET_AUTH" "$dr_remove_dir/system/login" &&
      grep -Fxq -- "$PAM_KWALLET_SESSION" "$dr_remove_dir/system/login" &&
      ! grep -q pam_gnome_keyring "$dr_remove_dir/system/login"; then
      pass "$dr_remove_de dry-run lists the GNOME keyring rules removed by the KWallet installation"
    else
      fail "$dr_remove_de dry-run PAM removals or KWallet setup differ from installation (preview=$dr_remove_out)"
    fi
  else
    fail "$dr_remove_de PAM removal preview changed the login file or installation failed"
  fi
done


# A legacy backup must produce the same removal preview without being adopted yet.
dr_legacy_dir="$dr_dir/legacy-removals"
mkdir -p "$dr_legacy_dir/home/.config/lightxdm" "$dr_legacy_dir/system"
write_stock_login "$dr_legacy_dir/system/login.lightxde.bak.1751000000"
{
  cat "$dr_legacy_dir/system/login.lightxde.bak.1751000000"
  printf '%s\n' "$PAM_KWALLET_AUTH" "$PAM_KWALLET_SESSION"
} >"$dr_legacy_dir/system/login"
cp "$dr_legacy_dir/system/login" "$dr_legacy_dir/login-before"
: >"$STUB_LOG"
dr_legacy_out="$(env -u SHELLOPTS -u SUDO_USER HOME="$dr_legacy_dir/home" USER=testuser \
  PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_legacy_dir/system/login" \
  DM_STATE_FILE="$dr_legacy_dir/system/dm-state" AUTOLOGIN_DROPIN_DIR="$dr_legacy_dir/system/getty.d" \
  DISPLAY_MANAGER_LINK="$dr_legacy_dir/system/display-manager.service" \
  bash "$REPO_ROOT/install.sh" --dry-run --de xfce)"
# shellcheck disable=SC2016  # expand inside the child shell
if cmp -s "$dr_legacy_dir/login-before" "$dr_legacy_dir/system/login" &&
  [[ -f "$dr_legacy_dir/system/login.lightxde.bak.1751000000" && ! -e "$dr_legacy_dir/system/login.lightxdm.bak" ]] &&
  ! grep -q '^sudo ' "$STUB_LOG" &&
  env -u SHELLOPTS -u SUDO_USER HOME="$dr_legacy_dir/home" USER=testuser \
    PATH="$dr_bin:$STUB_BIN:$PATH" LOGIN_FILE="$dr_legacy_dir/system/login" \
    DM_STATE_FILE="$dr_legacy_dir/system/dm-state" AUTOLOGIN_DROPIN_DIR="$dr_legacy_dir/system/getty.d" \
    DISPLAY_MANAGER_LINK="$dr_legacy_dir/system/display-manager.service" \
    bash -c 'source "$1/install.sh"; shift; check_root() { :; }; main "$@"' \
    _ "$REPO_ROOT" --de xfce >"$dr_legacy_dir/install.out" 2>&1; then
  sed -n 's/^  remove: //p' <<<"$dr_legacy_out" | sort >"$dr_legacy_dir/preview-removals"
  comm -23 <(sort "$dr_legacy_dir/login-before") <(sort "$dr_legacy_dir/system/login") >"$dr_legacy_dir/actual-removals"
  if [[ $(wc -l <"$dr_legacy_dir/actual-removals") -eq 2 ]] &&
    cmp -s "$dr_legacy_dir/preview-removals" "$dr_legacy_dir/actual-removals" &&
    [[ -f "$dr_legacy_dir/system/login.lightxdm.bak" && ! -e "$dr_legacy_dir/system/login.lightxde.bak.1751000000" ]]; then
    pass "Xfce dry-run lists KWallet rules removed using a legacy backup"
  else
    fail "Xfce legacy backup PAM removals differ from installation (preview=$dr_legacy_out)"
  fi
else
  fail "Xfce legacy backup preview changed files or used sudo, or installation failed"
fi

: >"$STUB_LOG"
set +e
dr_missing_out="$(run_main_with_stubs "$dr_bin" --dry-run 2>&1)"
dr_missing_status=$?
dr_conflict_out="$(run_main_with_stubs "$dr_bin" --dry-run --init-template --de xfce 2>&1)"
dr_conflict_status=$?
set -e
if [[ $dr_missing_status -eq 1 && "$dr_missing_out" == *'--dry-run requires --de'* &&
  $dr_conflict_status -eq 1 && "$dr_conflict_out" == *'--init-template takes only'* && ! -s "$STUB_LOG" ]]; then
  pass "--dry-run requires --de and refuses template creation before checks or writes"
else
  fail "--dry-run argument validation ($dr_missing_status:$dr_missing_out | $dr_conflict_status:$dr_conflict_out)"
fi

: >"$STUB_LOG"
set +e
dr_skip_out="$(env HOME="$dr_preview_home" USER=otheruser STUB_ID_USER=testuser PATH="$dr_bin:$PATH" \
  LOGIN_FILE="$dr_case/preview-system/login" DM_STATE_FILE="$dr_case/preview-system/dm-state" \
  DISPLAY_MANAGER_LINK="$dr_case/preview-system/display-manager.service" \
  GNOME_SESSION_TYPE_DEST="$dr_case/preview-system/gnome-session-type.conf" \
  bash "$REPO_ROOT/install.sh" --dry-run --de gnome --no-packages --no-keyring --autologin 2>&1)"
dr_skip_status=$?
set -e
if [[ $dr_skip_status -eq 0 && "$dr_skip_out" == *'Packages: skipped (--no-packages)'* &&
  "$dr_skip_out" == *'PAM keyring: skipped (--no-keyring)'* &&
  "$dr_skip_out" == *'pam_succeed_if.so quiet user != testuser'$'\n'* &&
  "$dr_skip_out" == *'pam_env.so readenv=0 user_readenv=0'* &&
  "$dr_skip_out" == *'TTY1 autologin: enable for testuser'* &&
  "$dr_skip_out" != *pam_gnome_keyring.so* ]] &&
  ! grep -Eq '^(sudo |pacman |systemctl (disable|enable|daemon-reload))' "$STUB_LOG" &&
  diff -r "$dr_case/home-before" "$dr_preview_home" >/dev/null &&
  diff -r "$dr_case/system-before" "$dr_case/preview-system" >/dev/null; then
  pass "GNOME dry-run respects skip flags and autologin while retaining its session-type block"
else
  fail "GNOME dry-run skip/autologin flags (status=$dr_skip_status, output=$dr_skip_out)"
fi

if [[ $EUID -ne 0 ]]; then
  chmod 000 "$dr_case/preview-system/login" "$dr_case/preview-system/dm-state"
  : >"$STUB_LOG"
  set +e
  dr_private_out="$(env HOME="$dr_preview_home" USER=testuser PATH="$dr_bin:$PATH" \
    LOGIN_FILE="$dr_case/preview-system/login" DM_STATE_FILE="$dr_case/preview-system/dm-state" \
    DISPLAY_MANAGER_LINK="$dr_case/preview-system/display-manager.service" \
    GNOME_SESSION_TYPE_DEST="$dr_case/preview-system/gnome-session-type.conf" \
    bash "$REPO_ROOT/install.sh" --dry-run --de xfce 2>&1)"
  dr_private_status=$?
  set -e
  chmod 644 "$dr_case/preview-system/login" "$dr_case/preview-system/dm-state"
  if [[ $dr_private_status -eq 0 && "$dr_private_out" == *'unknown (needs root)'* &&
    "$dr_private_out" == *'existing records: unknown (needs root)'* &&
    "$dr_private_out" != *pam_gnome_keyring.so* ]] &&
    ! grep -Eq '^(sudo |pacman |systemctl (disable|enable|daemon-reload))' "$STUB_LOG" &&
    diff -r "$dr_case/system-before" "$dr_case/preview-system" >/dev/null; then
    pass "--dry-run reports unreadable PAM and display-manager records as unknown without sudo"
  else
    fail "--dry-run with unreadable inputs (status=$dr_private_status, output=$dr_private_out)"
  fi

  mkdir -p "$dr_case/dm_priv"
  printf 'lightdm.service\n' >"$dr_case/dm_priv/dm-state"
  chmod 000 "$dr_case/dm_priv"
  : >"$STUB_LOG"
  set +e
  dr_dir_private_out="$(env HOME="$dr_preview_home" USER=testuser PATH="$dr_bin:$PATH" \
    LOGIN_FILE="$dr_case/preview-system/login" DM_STATE_FILE="$dr_case/dm_priv/dm-state" \
    DISPLAY_MANAGER_LINK="$dr_case/preview-system/display-manager.service" \
    GNOME_SESSION_TYPE_DEST="$dr_case/preview-system/gnome-session-type.conf" \
    bash "$REPO_ROOT/install.sh" --dry-run --de xfce 2>&1)"
  dr_dir_private_status=$?
  set -e
  chmod 755 "$dr_case/dm_priv"
  rm -rf "$dr_case/dm_priv"
  if [[ $dr_dir_private_status -eq 0 && "$dr_dir_private_out" == *'existing records: unknown (needs root)'* ]] &&
    ! grep -Eq '^(sudo |pacman |systemctl (disable|enable|daemon-reload))' "$STUB_LOG" &&
    diff -r "$dr_case/system-before" "$dr_case/preview-system" >/dev/null; then
    pass "--dry-run reports display-manager records in unsearchable parent dir as unknown without sudo"
  else
    fail "--dry-run with unsearchable DM_STATE_FILE dir (status=$dr_dir_private_status, output=$dr_dir_private_out)"
  fi
fi

# Case 74: multi-desktop detection lists all matches and offers Wayland and X11 desktops together
multi_detect_bin="$TMP_DIR/pacman_multi_detect"
mkdir -p "$multi_detect_bin"
cat >"$multi_detect_bin/pacman" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-T" && $# -eq 3 ]]; then
  case "$3" in
    xfce4-session | i3-wm)
      exit 0
      ;;
  esac
fi
exit 1
EOF
chmod +x "$multi_detect_bin/pacman"

multi_detect_out="$TMP_DIR/multi_detect_out"
set +e
(
  set -e
  export PATH="$multi_detect_bin:$PATH"
  detect_de
) >"$multi_detect_out"
status=$?
set -e
output="$(cat "$multi_detect_out")"
if [[ $status -eq 0 && "$output" == $'xfce\ni3' &&
  "$(sha256sum < "$multi_detect_out")" == "$(printf 'xfce\ni3\n' | sha256sum)" ]]; then
  pass "detect_de lists two installed desktops one per line"
else
  fail "detect_de two desktops (status=$status, output=$output)"
fi

unset PS3
multi_prompt_out="$TMP_DIR/multi_prompt_out"
multi_prompt_err="$TMP_DIR/multi_prompt_err"
set +e
prompt_detected_de_selection xfce i3 <<<$'99\n2\n' >"$multi_prompt_out" 2>"$multi_prompt_err"
status=$?
set -e
output="$(cat "$multi_prompt_out")"
err_output="$(cat "$multi_prompt_err")"
if [[ $status -eq 0 && "$output" == "i3" && -z "${PS3+x}" &&
  "$(sha256sum < "$multi_prompt_out")" == "$(printf 'i3\n' | sha256sum)" &&
  "$err_output" == *"1) XFCE"* && "$err_output" == *"2) i3"* && "$err_output" == *"3) Quit"* &&
  "$err_output" != *"LXQt"* && "$err_output" == *"Invalid option 99"* ]]; then
  pass "prompt_detected_de_selection offers only detected labels plus Quit and maps choice without leaking PS3"
else
  fail "prompt_detected_de_selection xfce i3 (status=$status, out=$output, err=$err_output, PS3=${PS3-<unset>})"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'gnome\nxfce' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"2" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
expected_px_log=$'sudo -v\ndetect_de\ninstall_packages xfce\ncopy_dotfiles xfce\nconfigure_pam xfce\ndisable_display_managers'
if [[ $status -eq 0 && "$log_content" == "$expected_px_log" &&
  "$output" == *"1) GNOME"* && "$output" == *"2) XFCE"* && "$output" == *"3) Quit"* &&
  "$output" != *"Wayland-only"* &&
  "$output" == *"lightXDM install complete!"* && "$output" == *"- xfce "* ]]; then
  pass "main offers GNOME and XFCE and configures the selected XFCE"
else
  fail "main gnome+xfce (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'gnome\nbudgie\nlxqt' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"3" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
wayland_line_count="$(grep -Fc 'Wayland-only' <<<"$output" || true)"
expected_pgl_log=$'sudo -v\ndetect_de\ninstall_packages lxqt\ncopy_dotfiles lxqt\nconfigure_pam lxqt\ndisable_display_managers'
if [[ $status -eq 0 && "$log_content" == "$expected_pgl_log" &&
  "$wayland_line_count" -eq 0 &&
  "$output" == *"1) GNOME"* && "$output" == *"2) Budgie"* &&
  "$output" == *"3) LXQt"* && "$output" == *"4) Quit"* &&
  "$output" == *"lightXDM install complete!"* ]]; then
  pass "main offers GNOME, Budgie and LXQt and configures the selected LXQt"
else
  fail "main gnome+budgie+lxqt (status=$status, count=$wayland_line_count, log=$log_content, output=$output)"
fi

for all_wl_detected in $'gnome\nbudgie' $'budgie\ngnome'; do
  first_wl="${all_wl_detected%%$'\n'*}"
  : >"$STUB_LOG"
  set +e
  output="$(STUB_DETECTED_DE="$all_wl_detected" STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"1" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  expected_wl_log=$'sudo -v\ndetect_de\ninstall_packages '"$first_wl"$'\ncopy_dotfiles '"$first_wl"$'\nconfigure_pam '"$first_wl"$'\ndisable_display_managers'
  if [[ $status -eq 0 && "$log_content" == "$expected_wl_log" &&
    "$output" == *"$(de_label "$first_wl")"* && "$output" == *"GNOME"* && "$output" == *"Budgie"* &&
    "$output" == *"3) Quit"* && "$output" == *"lightXDM install complete!"* && "$output" != *"startx"* ]]; then
    pass "main offers both Wayland desktops and configures the selection (${all_wl_detected//$'\n'/+})"
  else
    fail "main all-Wayland multi-detect (${all_wl_detected//$'\n'/+}, status=$status, log=$log_content, output=$output)"
  fi
done

for multi_choice_detected in $'xfce\ni3' $'gnome\nxfce\ni3'; do
  multi_choice=2
  if [[ "$multi_choice_detected" == gnome* ]]; then
    multi_choice=3
  fi
  : >"$STUB_LOG"
  set +e
  output="$(STUB_DETECTED_DE="$multi_choice_detected" STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"$multi_choice" 2>&1)"
  status=$?
  set -e
  log_content="$(cat "$STUB_LOG")"
  expected_i3_log=$'sudo -v\ndetect_de\ninstall_packages i3\ncopy_dotfiles i3\nconfigure_pam i3\ndisable_display_managers'
  menu_ok=0
  if [[ "$multi_choice_detected" == gnome* && "$output" == *"1) GNOME"* &&
    "$output" == *"2) XFCE"* && "$output" == *"3) i3"* && "$output" == *"4) Quit"* ]] ||
    [[ "$multi_choice_detected" != gnome* && "$output" == *"1) XFCE"* &&
      "$output" == *"2) i3"* && "$output" == *"3) Quit"* ]]; then
    menu_ok=1
  fi
  if [[ $status -eq 0 && $menu_ok -eq 1 && "$log_content" == "$expected_i3_log" &&
    "$output" != *"Wayland-only"* &&
    "$output" == *"lightXDM install complete!"* && "$output" == *"- i3 "* ]]; then
    pass "main configures i3 when selected from detected chooser (${multi_choice_detected//$'\n'/+})"
  else
    fail "main multi-detect select i3 (${multi_choice_detected//$'\n'/+}, status=$status, log=$log_content, output=$output)"
  fi
done

# plasma is a supported candidate in detection alongside X11 desktops and when paired with gnome
: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'plasma\ngnome' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"1" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
expected_pg_log=$'sudo -v\ndetect_de\ninstall_packages plasma\ncopy_dotfiles plasma\nconfigure_pam plasma\ndisable_display_managers'
if [[ $status -eq 0 && "$log_content" == "$expected_pg_log" &&
  "$output" == *"1) KDE Plasma"* && "$output" == *"2) GNOME"* && "$output" == *"3) Quit"* &&
  "$output" != *"Wayland-only"* &&
  "$output" == *"lightXDM install complete!"* && "$output" == *"- plasma "* &&
  "$output" != *"No need to run 'startx'."* ]]; then
  pass "main offers KDE Plasma and GNOME and configures the selected Plasma"
else
  fail "main plasma+gnome (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'plasma\nxfce' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"1" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == "$expected_pg_log" &&
  "$output" != *"Wayland-only"* &&
  "$output" == *"1) KDE Plasma"* && "$output" == *"2) XFCE"* && "$output" == *"3) Quit"* &&
  "$output" == *"- plasma "* ]]; then
  pass "main offers KDE Plasma as a normal candidate in multi-desktop detection"
else
  fail "main plasma+xfce chooser (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'xfce\ni3' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" <<<"3" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == $'sudo -v\ndetect_de' &&
  "$output" != *"lightXDM install complete!"* ]]; then
  pass "main exits 0 without installing when Quit is chosen from detected chooser"
else
  fail "main detected chooser Quit via stdin (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'xfce\ni3' STUB_PROMPT_RC=2 run_main_with_stubs "$sudo_pw_dir" 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 0 && "$log_content" == $'sudo -v\ndetect_de\nprompt_detected_de_selection xfce i3' &&
  "$output" != *"lightXDM install complete!"* ]]; then
  pass "main exits 0 without installing when stubbed detected chooser returns 2"
else
  fail "main detected chooser Quit via STUB_PROMPT_RC=2 (status=$status, log=$log_content, output=$output)"
fi

: >"$STUB_LOG"
set +e
output="$(STUB_DETECTED_DE=$'xfce\ni3' STUB_REAL_PROMPT=1 run_main_with_stubs "$sudo_pw_dir" </dev/null 2>&1)"
status=$?
set -e
log_content="$(cat "$STUB_LOG")"
if [[ $status -eq 1 && "$log_content" == $'sudo -v\ndetect_de' &&
  "$output" == *"No desktop environment was chosen"* && "$output" == *"--de"* &&
  "$output" != *"lightXDM install complete!"* ]]; then
  pass "main exits 1 with a --de hint on detected chooser EOF"
else
  fail "main detected chooser EOF (status=$status, log=$log_content, output=$output)"
fi

# --init-template writes an editable user template and exits before sudo or any system change
init_home="$TMP_DIR/init_home"
mkdir -p "$init_home"
: >"$STUB_LOG"
set +e
out_builtin="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de xfce 2>&1)"
status_builtin=$?
out_again="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de xfce 2>&1)"
status_again=$?
out_plasma_init="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de plasma 2>&1)"
status_plasma_init=$?
out_plasma_again="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de plasma 2>&1)"
status_plasma_again=$?
out_custom="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de dwm 2>&1)"
status_custom=$?
out_badid="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de Dwm 2>&1)"
status_badid=$?
out_asroot=""
status_asroot=1
if [[ $can_unshare -eq 1 ]]; then
  out_asroot="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" unshare -r bash "$REPO_ROOT/install.sh" --init-template --de openbox 2>&1)"
  status_asroot=$?
fi
out_no_de="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template 2>&1)"
status_no_de=$?
set -e
init_xfce="$init_home/.config/lightxdm/.xinitrc-xfce"
init_plasma="$init_home/.config/lightxdm/.wayland-session-plasma"
init_dwm="$init_home/.config/lightxdm/.xinitrc-dwm"
if [[ $status_builtin -eq 0 && "$out_builtin" == *"Created $init_xfce"* ]] && cmp -s "$init_xfce" "$REPO_ROOT/dotfiles/.xinitrc-xfce" &&
  [[ "$(stat -c '%a' "$init_xfce")" == 755 && $status_again -eq 1 && "$out_again" == *"already exists"* ]]; then
  pass "install.sh --init-template copies a built-in template once and refuses to overwrite it"
else
  fail "install.sh --init-template built-in (status=$status_builtin/$status_again, output=$out_builtin / $out_again)"
fi
# A printed command names the script by its shell-escaped absolute path, so it runs from any directory.
spaced_root="$TMP_DIR/dir with space/lightxdm"
spaced_home="$TMP_DIR/spaced_home"
mkdir -p "$spaced_root" "$spaced_home"
cp -- "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$spaced_root/"
cp -R -- "$REPO_ROOT/dotfiles" "$REPO_ROOT/pam" "$REPO_ROOT/lib" "$spaced_root/"
set +e
spaced_out="$(cd / && HOME="$spaced_home" PATH="$sudo_pw_dir:$PATH" bash "$spaced_root/install.sh" --init-template --de plasma 2>&1)"
spaced_cmd="${spaced_out##*then run: }"
spaced_cmd="${spaced_cmd%% --de plasma*}"
spaced_help="$(cd / && eval "$spaced_cmd --help" 2>&1)"
spaced_status=$?
set -e
if [[ "$spaced_cmd" == 'bash '*'/dir\ with\ space/lightxdm/install.sh' && $spaced_status -eq 0 && "$spaced_help" == *"Usage:"* ]]; then
  pass "a printed command names the script by its shell-escaped absolute path and runs from another directory"
else
  fail "printed command from a path with a space (cmd=$spaced_cmd, status=$spaced_status)"
fi
# That tree has the package's shape, no docs/ beside install.sh: messages name the guide where the package installs it.
mkdir -p "$TMP_DIR/getent_tcsh"
cat >"$TMP_DIR/getent_tcsh/getent" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "passwd" && "${2:-}" == "testuser" ]]; then
  echo "testuser:x:1000:1000::/home/testuser:/usr/bin/tcsh"
  exit 0
fi
exit 2
EOF
chmod +x "$TMP_DIR/getent_tcsh/getent"
pkg_doc_out="$(cd / && HOME="$spaced_home" USER=testuser PATH="$TMP_DIR/getent_tcsh:$PATH" STUB_LOG=/dev/null \
  bash "$spaced_root/install.sh" --preflight 2>&1)" || true
if [[ "$pkg_doc_out" == *"Login shell: WARN (/usr/bin/tcsh does not read ~/.bash_profile — add TTY1 auto-start block per /usr/share/doc/lightxdm/docs/startx-autologin.md)"* ]]; then
  pass "--preflight run from the package layout names the guide under /usr/share/doc/lightxdm/docs"
else
  fail "--preflight package-layout guide path (out=$pkg_doc_out)"
fi
# LC_ALL=C: under tr_TR.UTF-8 the [a-z] range misses i, so docs/installation.md would not match.
if LC_ALL=C grep -nE 'docs/[a-z-]+\.md|README\.md' "$REPO_ROOT/install.sh" "$REPO_ROOT"/lib/*.sh; then
  fail "install.sh or lib/ names a guide by a checkout-relative path"
else
  pass "install.sh and lib/ name every guide through doc_path"
fi
rm -rf "$TMP_DIR/dir with space" "$spaced_home"
resolved_plasma_override="$(HOME="$init_home" xinitrc_template plasma)"
resolved_plasma_bundled="$(HOME="$TMP_DIR/empty_plasma_home" xinitrc_template plasma)"
if [[ $status_plasma_init -eq 0 && "$out_plasma_init" == *"Created $init_plasma"* &&
  "$out_plasma_init" == *"$CMD_INSTALL --de plasma"* ]] &&
  cmp -s "$init_plasma" "$REPO_ROOT/dotfiles/.wayland-session-plasma" &&
  [[ "$(stat -c '%a' "$init_plasma")" == 755 && ! -e "$init_home/.config/lightxdm/.xinitrc-plasma" &&
    $status_plasma_again -eq 1 && "$out_plasma_again" == *"already exists"* &&
    "$resolved_plasma_override" == "$init_plasma" &&
    "$resolved_plasma_bundled" == "$REPO_ROOT/dotfiles/.wayland-session-plasma" ]]; then
  pass "install.sh --init-template --de plasma creates ~/.config/lightxdm/.wayland-session-plasma (755), refuses overwrite, and xinitrc_template prefers it"
else
  fail "install.sh --init-template --de plasma (status=$status_plasma_init/$status_plasma_again, resolved=$resolved_plasma_override/$resolved_plasma_bundled, output=$out_plasma_init / $out_plasma_again)"
fi
if [[ $status_custom -eq 0 && "$(stat -c '%a' "$init_dwm" 2>/dev/null)" == 755 ]] && bash -n "$init_dwm" &&
  grep -qx 'exec dwm' "$init_dwm" && grep -qx 'export DESKTOP_SESSION=dwm' "$init_dwm" &&
  grep -qx 'export XDG_CURRENT_DESKTOP=dwm' "$init_dwm" && ! grep -q 'i3' "$init_dwm" &&
  [[ "$out_custom" == *"--no-packages --de dwm"* ]]; then
  pass "install.sh --init-template renders an executable launcher for a custom window manager"
else
  fail "install.sh --init-template custom (status=$status_custom, output=$out_custom, content=$(cat "$init_dwm" 2>/dev/null))"
fi
if [[ $status_no_de -eq 1 && "$out_no_de" == *"--init-template requires --de"* && ! -s "$STUB_LOG" ]]; then
  pass "install.sh --init-template requires --de and never calls sudo"
else
  fail "install.sh --init-template missing id (status=$status_no_de, log=$(cat "$STUB_LOG"), output=$out_no_de)"
fi
for init_wl_de in gnome budgie; do
  set +e
  out_wl_init="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de "$init_wl_de" 2>&1)"
  status_wl_init=$?
  out_wl_again="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de "$init_wl_de" 2>&1)"
  status_wl_again=$?
  set -e
  init_wl="$init_home/.config/lightxdm/.wayland-session-$init_wl_de"
  resolved_wl_override="$(HOME="$init_home" xinitrc_template "$init_wl_de")"
  resolved_wl_bundled="$(HOME="$TMP_DIR/empty_wayland_home" xinitrc_template "$init_wl_de")"
  if [[ $status_wl_init -eq 0 && "$out_wl_init" == *"Created $init_wl"* &&
    "$out_wl_init" == *"$CMD_INSTALL --de $init_wl_de"* ]] &&
    cmp -s "$init_wl" "$REPO_ROOT/dotfiles/.wayland-session-$init_wl_de" &&
    [[ "$(stat -c '%a' "$init_wl")" == 755 && ! -e "$init_home/.config/lightxdm/.xinitrc-$init_wl_de" &&
      $status_wl_again -eq 1 && "$out_wl_again" == *"already exists"* &&
      "$resolved_wl_override" == "$init_wl" &&
      "$resolved_wl_bundled" == "$REPO_ROOT/dotfiles/.wayland-session-$init_wl_de" && ! -s "$STUB_LOG" ]]; then
    pass "install.sh --init-template --de $init_wl_de creates a Wayland template (755), refuses overwrite, and xinitrc_template prefers it"
  else
    fail "install.sh --init-template --de $init_wl_de (status=$status_wl_init/$status_wl_again, resolved=$resolved_wl_override/$resolved_wl_bundled, output=$out_wl_init / $out_wl_again)"
  fi
done
if [[ $status_badid -eq 1 && "$out_badid" == *"Invalid desktop id: Dwm"* && ! -e "$init_home/.config/lightxdm/.xinitrc-Dwm" ]]; then
  pass "install.sh --init-template rejects an id with uppercase letters"
else
  fail "install.sh --init-template invalid id (status=$status_badid, output=$out_badid)"
fi
if [[ $can_unshare -eq 0 ]]; then
  skip "install.sh --init-template refuses root (unshare -r unavailable)"
elif [[ $status_asroot -eq 1 && "$out_asroot" == *"Do not run --init-template as root"* && ! -e "$init_home/.config/lightxdm/.xinitrc-openbox" ]]; then
  pass "install.sh --init-template refuses to run as root"
else
  fail "install.sh --init-template as root (status=$status_asroot, output=$out_asroot)"
fi

set +e
out_mixed="$(HOME="$init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --list-packages --init-template --de lxqt 2>&1)"
status_mixed=$?
set -e
if [[ $status_mixed -eq 1 && "$out_mixed" == *"--init-template takes only --de"* && ! -e "$init_home/.config/lightxdm/.xinitrc-lxqt" ]]; then
  pass "install.sh --init-template refuses other options before writing"
else
  fail "install.sh --init-template with --list-packages (status=$status_mixed, output=$out_mixed)"
fi

# --init-template refuses a symlinked or non-directory ~/.config or ~/.config/lightxdm, like --install-session
unsafe_init_home="$TMP_DIR/unsafe_init_home"
unsafe_init_target="$TMP_DIR/unsafe_init_target"
for unsafe_init_case in lightxdm-link config-link lightxdm-file; do
  rm -rf "$unsafe_init_home" "$unsafe_init_target"
  mkdir -p "$unsafe_init_home" "$unsafe_init_target"
  case "$unsafe_init_case" in
    lightxdm-link)
      mkdir -p "$unsafe_init_home/.config"
      ln -s "$unsafe_init_target" "$unsafe_init_home/.config/lightxdm"
      unsafe_init_path="$unsafe_init_home/.config/lightxdm"
      unsafe_init_written="$unsafe_init_target/.xinitrc-i3"
      ;;
    config-link)
      ln -s "$unsafe_init_target" "$unsafe_init_home/.config"
      unsafe_init_path="$unsafe_init_home/.config"
      unsafe_init_written="$unsafe_init_target/lightxdm"
      ;;
    lightxdm-file)
      mkdir -p "$unsafe_init_home/.config"
      : >"$unsafe_init_home/.config/lightxdm"
      unsafe_init_path="$unsafe_init_home/.config/lightxdm"
      unsafe_init_written="$unsafe_init_home/.config/lightxdm/.xinitrc-i3"
      ;;
  esac
  : >"$STUB_LOG"
  set +e
  out_unsafe_init="$(HOME="$unsafe_init_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de i3 2>&1)"
  status_unsafe_init=$?
  set -e
  if [[ $status_unsafe_init -ne 0 && "$out_unsafe_init" == *"Refusing unsafe directory path: $unsafe_init_path"* &&
    ! -e "$unsafe_init_written" && ! -L "$unsafe_init_written" && -z "$(ls -A "$unsafe_init_target")" && ! -s "$STUB_LOG" ]]; then
    pass "install.sh --init-template refuses an unsafe ~/.config path ($unsafe_init_case) and writes nothing"
  else
    fail "install.sh --init-template unsafe ~/.config path ($unsafe_init_case, status=$status_unsafe_init, output=$out_unsafe_init, target=$(ls -A "$unsafe_init_target"))"
  fi
done
rm -rf "$unsafe_init_home" "$unsafe_init_target"

# --from-session imports only [Desktop Entry], retaining literal arguments and the first desktop name.
init_session_home="$TMP_DIR/init_session_home"
mkdir -p "$init_session_home"
init_session_entry="$TMP_DIR/import.desktop"
cat >"$init_session_entry" <<'EOF'
Exec=outside-group %U
DesktopNames=Outside;
[Desktop Entry]
Name=Openbox
Exec=openbox-session --config-file "session config" "$HOME;$(false)"
DesktopNames=Openbox;Ignored;
[Desktop Action Other]
Exec=ignored\command %f
DesktopNames=Ignored;
EOF
: >"$STUB_LOG"
set +e
output="$(HOME="$init_session_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de imported-wm --from-session "$init_session_entry" 2>&1)"
status=$?
set -e
init_session_template="$init_session_home/.config/lightxdm/.xinitrc-imported-wm"
# shellcheck disable=SC2016  # these shell characters must remain literal arguments
if [[ $status -eq 0 && "$(stat -c '%a' "$init_session_template" 2>/dev/null)" == 755 && ! -s "$STUB_LOG" ]] &&
  grep -Fxq 'exec openbox-session --config-file session\ config \$HOME\;\$\(false\)' "$init_session_template" &&
  grep -Fxq 'export DESKTOP_SESSION=imported-wm' "$init_session_template" &&
  grep -Fxq 'export XDG_CURRENT_DESKTOP=Openbox' "$init_session_template" &&
  grep -Fxq 'export XDG_SESSION_TYPE=x11' "$init_session_template" &&
  grep -Fq 'dbus-update-activation-environment --systemd' "$init_session_template"; then
  pass "--from-session imports the session command, literal arguments and first DesktopNames from [Desktop Entry]"
else
  fail "init from session (status=$status, output=$output)"
fi

# Wayland entries can name a command and desktop independently of the custom id.
printf '%s\n' '[Desktop Entry]' 'Exec=Hyprland' 'DesktopNames=Hyprland Desktop;Ignored;' >"$init_session_entry"
set +e
output="$(HOME="$init_session_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de hyprland --from-session "$init_session_entry" 2>&1)"
status=$?
set -e
init_session_wayland="$init_session_home/.config/lightxdm/.wayland-session-hyprland"
if [[ $status -eq 0 && "$(stat -c '%a' "$init_session_wayland" 2>/dev/null)" == 755 && ! -s "$STUB_LOG" ]] &&
  grep -Fxq 'exec Hyprland' "$init_session_wayland" &&
  grep -Fxq 'export DESKTOP_SESSION=hyprland' "$init_session_wayland" &&
  grep -Fxq 'export XDG_CURRENT_DESKTOP=Hyprland\ Desktop' "$init_session_wayland" &&
  grep -Fxq 'export XDG_SESSION_TYPE=wayland' "$init_session_wayland"; then
  pass "--from-session initializes a custom Wayland template from its entry"
else
  fail "Wayland init from session (status=$status, output=$output)"
fi

# Imported executable paths with spaces survive the Wayland preflight.
escaped_wayland_home="$TMP_DIR/escaped_wayland_home"
escaped_wayland_dir="$TMP_DIR/wm dir"
escaped_wayland_command="$escaped_wayland_dir/compositor"
mkdir -p "$escaped_wayland_home" "$escaped_wayland_dir"
printf '#!/bin/sh\nexit 0\n' >"$escaped_wayland_command"
chmod +x "$escaped_wayland_command"
printf '[Desktop Entry]\nExec="%s"\n' "$escaped_wayland_command" >"$init_session_entry"
output="$(HOME="$escaped_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de escaped-wm --from-session "$init_session_entry" 2>&1)" && status=0 || status=$?
escaped_wayland_template="$escaped_wayland_home/.config/lightxdm/.wayland-session-escaped-wm"
if [[ $status -eq 0 ]]; then
  output="$(HOME="$escaped_wayland_home" SESSION_ROOT='' bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$escaped_wayland_template" 2>&1)" && status=0 || status=$?
fi
if [[ $status -eq 0 ]]; then
  pass "Wayland preflight accepts an imported escaped executable path"
else
  fail "Wayland preflight imported escaped path (status=$status, output=$output)"
fi

missing_wayland_command="$TMP_DIR/no such/compositor"
missing_wayland_template="$escaped_wayland_home/.config/lightxdm/.wayland-session-missing-wm"
printf 'exec %q\n' "$missing_wayland_command" >"$missing_wayland_template"
output="$(HOME="$escaped_wayland_home" SESSION_ROOT='' bash -c 'source "$1/install.sh"; check_session_commands "$2"' bash "$REPO_ROOT" "$missing_wayland_template" 2>&1)" && status=0 || status=$?
if [[ $status -eq 1 && "$output" == *"Missing command: $missing_wayland_command."* ]]; then
  pass "Wayland preflight reports a missing escaped executable path"
else
  fail "Wayland preflight missing escaped path (status=$status, output=$output)"
fi

# Imported templates keep the existing overwrite refusal, including user edits.
printf '# user edit\n' >>"$init_session_template"
init_session_before="$(sha256sum < "$init_session_template")"
set +e
output="$(HOME="$init_session_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de imported-wm --from-session "$init_session_entry" 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"already exists"* && ! -s "$STUB_LOG" &&
  "$(sha256sum < "$init_session_template")" == "$init_session_before" ]]; then
  pass "--from-session refuses to overwrite an edited template"
else
  fail "init from session overwrite refusal (status=$status, output=$output)"
fi

# DesktopNames is optional; tabs split literal arguments and a final newline is optional.
printf '[Desktop Entry]\nExec=startfluxbox\t--no-slit' >"$init_session_entry"
set +e
output="$(HOME="$init_session_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --from-session "$init_session_entry" --de fluxbox --init-template 2>&1)"
status=$?
set -e
if [[ $status -eq 0 && ! -s "$STUB_LOG" ]] &&
  grep -Fxq 'exec startfluxbox --no-slit' "$init_session_home/.config/lightxdm/.xinitrc-fluxbox" &&
  grep -Fxq 'export XDG_CURRENT_DESKTOP=fluxbox' "$init_session_home/.config/lightxdm/.xinitrc-fluxbox"; then
  pass "--from-session defaults XDG_CURRENT_DESKTOP to the id when DesktopNames is absent"
else
  fail "init from session desktop fallback (status=$status, output=$output)"
fi

# Unsupported entries fail before even creating the template directory.
for session_bad_case in field-file field-urls backslash single-quote unclosed-quote joined-quote unquoted-quote empty missing other-group duplicate; do
  case "$session_bad_case" in
    field-file) session_bad_lines=('Exec=startfluxbox %f') ;;
    field-urls) session_bad_lines=('Exec=startfluxbox "%U"') ;;
    backslash) session_bad_lines=('Exec=startfluxbox session\ config') ;;
    single-quote) session_bad_lines=("Exec=startfluxbox 'session config'") ;;
    unclosed-quote) session_bad_lines=('Exec=startfluxbox "session config') ;;
    joined-quote) session_bad_lines=('Exec=startfluxbox "session"config') ;;
    unquoted-quote) session_bad_lines=('Exec=startfluxbox session"config"') ;;
    empty) session_bad_lines=('Exec=   ') ;;
    missing) session_bad_lines=('Name=Missing Exec') ;;
    other-group) session_bad_lines=('[Desktop Action Other]' 'Exec=startfluxbox') ;;
    duplicate) session_bad_lines=('Exec=startfluxbox' 'Exec=other-command') ;;
  esac
  printf '%s\n' '[Desktop Entry]' "${session_bad_lines[@]}" >"$init_session_entry"
  session_bad_home="$TMP_DIR/session_bad_$session_bad_case"
  mkdir -p "$session_bad_home"
  set +e
  output="$(HOME="$session_bad_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --de rejected --from-session "$init_session_entry" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *Exec* && ! -e "$session_bad_home/.config" && ! -s "$STUB_LOG" ]]; then
    pass "--from-session refuses $session_bad_case before creating any template"
  else
    fail "init from session $session_bad_case refusal (status=$status, output=$output)"
  fi
done

# Every invalid option combination must stop before changes or privilege checks.
printf '%s\n' '[Desktop Entry]' 'Exec=startfluxbox' >"$init_session_entry"
session_reject_home="$TMP_DIR/session_reject_home"
mkdir -p "$session_reject_home"
for session_reject_case in no-init empty-id missing-path empty-path option-path \
  plasma gnome budgie xfce lxqt lxde mate cinnamon i3 \
  --list-packages --dry-run --non-interactive --no-packages --no-keyring --keyring --no-polkit-rule --autologin; do
  session_reject_args=(--init-template --de rejected --from-session "$init_session_entry")
  session_reject_message='--init-template takes only'
  case "$session_reject_case" in
    no-init)
      session_reject_args=(--de rejected --from-session "$init_session_entry")
      session_reject_message='--from-session requires --init-template --de'
      ;;
    empty-id)
      session_reject_args=(--init-template --de '' --from-session "$init_session_entry")
      session_reject_message='--from-session requires --init-template --de'
      ;;
    missing-path | empty-path | option-path)
      session_reject_args=(--init-template --de rejected --from-session)
      case "$session_reject_case" in
        empty-path) session_reject_args+=('') ;;
        option-path) session_reject_args+=(--wayland) ;;
      esac
      session_reject_message='Missing argument for --from-session'
      ;;
    plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3)
      session_reject_args=(--init-template --de "$session_reject_case" --from-session "$init_session_entry")
      session_reject_message='--from-session is only for custom ids'
      ;;
    --keyring) session_reject_args+=(--keyring kwallet) ;;
    --autologin) session_reject_args+=(--autologin --no-keyring) ;;
    *) session_reject_args+=("$session_reject_case") ;;
  esac
  set +e
  output="$(HOME="$session_reject_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" "${session_reject_args[@]}" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"$session_reject_message"* &&
    ! -e "$session_reject_home/.config" && ! -s "$STUB_LOG" ]]; then
    pass "--from-session refuses $session_reject_case before changes"
  else
    fail "from-session option refusal ($session_reject_case, status=$status, output=$output)"
  fi
done

# --init-template --wayland creates an exact minimal custom template, mode 755.
init_wayland_home="$TMP_DIR/init_wayland_home"
mkdir -p "$init_wayland_home"
expected_sway_template="$TMP_DIR/expected_wayland_sway"
cat >"$expected_sway_template" <<'EOF'
#!/bin/bash
# Wayland session for lightXDM: start sway

# Session variables from ~/.config/environment.d, like a display manager session; lightXDM's own
# exports below win.
lightxdm_envgen=/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator
if [ -x "$lightxdm_envgen" ]; then
  set -a
  eval "$("$lightxdm_envgen")"
  set +a
fi

export DESKTOP_SESSION=sway
export XDG_CURRENT_DESKTOP=sway
export XDG_SESSION_TYPE=wayland

if [[ -f ~/.gpg-agent-gnome ]]; then
  source ~/.gpg-agent-gnome
fi

# Compositors started from a TTY often do not update the activation environment themselves.
if command -v dbus-update-activation-environment >/dev/null 2>&1; then
  dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE ${SSH_AUTH_SOCK:+SSH_AUTH_SOCK}
fi

exec sway
EOF
: >"$STUB_LOG"
set +e
output="$(HOME="$init_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de sway 2>&1)"
status=$?
set -e
init_sway="$init_wayland_home/.config/lightxdm/.wayland-session-sway"
if [[ $status -eq 0 && "$output" == *"Created $init_sway"* &&
  "$output" == *"$CMD_INSTALL --no-packages --de sway"* && ! -s "$STUB_LOG" &&
  "$(stat -c '%a' "$init_sway")" == 755 && ! -e "$init_wayland_home/.config/lightxdm/.xinitrc-sway" ]] &&
  cmp -s "$init_sway" "$expected_sway_template"; then
  pass "--init-template --wayland --de sway creates the exact minimal template (755) without sudo"
else
  fail "init custom Wayland template (status=$status, output=$output)"
fi

printf '# user edit\n' >>"$init_sway"
init_sway_before="$(sha256sum < "$init_sway")"
set +e
output="$(HOME="$init_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de sway 2>&1)"
status=$?
set -e
if [[ $status -eq 1 && "$output" == *"$init_sway already exists"* && ! -s "$STUB_LOG" &&
  "$(sha256sum < "$init_sway")" == "$init_sway_before" && "$(stat -c '%a' "$init_sway")" == 755 ]]; then
  pass "--init-template --wayland refuses to overwrite an existing edited template"
else
  fail "init custom Wayland overwrite refusal (status=$status, output=$output)"
fi

# Custom Wayland templates without --uwsm include guarded environment.d generator and activation-environment update and pass bash -n; --uwsm templates include neither.
envgen_home="$TMP_DIR/envgen_wayland_home"
mkdir -p "$envgen_home"
set +e
output="$(HOME="$envgen_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de mywm 2>&1)"
status=$?
set -e
mywm_tmpl="$envgen_home/.config/lightxdm/.wayland-session-mywm"
mywm_syntax=0
if [[ -f "$mywm_tmpl" ]]; then
  bash -n "$mywm_tmpl" 2>/dev/null || mywm_syntax=$?
fi

uwsm_envgen_home="$TMP_DIR/uwsm_envgen_wayland_home"
mkdir -p "$uwsm_envgen_home"
set +e
output_uwsm="$(HOME="$uwsm_envgen_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de mywm --uwsm 2>&1)"
status_uwsm=$?
set -e
uwsm_mywm_tmpl="$uwsm_envgen_home/.config/lightxdm/.wayland-session-mywm"
uwsm_mywm_syntax=0
if [[ -f "$uwsm_mywm_tmpl" ]]; then
  bash -n "$uwsm_mywm_tmpl" 2>/dev/null || uwsm_mywm_syntax=$?
fi

envgen_line='lightxdm_envgen=/usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator'
# shellcheck disable=SC2016  # the template lines are matched literally
dbus_act_line='  dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE ${SSH_AUTH_SOCK:+SSH_AUTH_SOCK}'
mywm_gpg_ln="$(grep -Fxn -m1 -- '  source ~/.gpg-agent-gnome' "$mywm_tmpl" 2>/dev/null | cut -d: -f1 || true)"
mywm_dbus_ln="$(grep -Fxn -m1 -- "$dbus_act_line" "$mywm_tmpl" 2>/dev/null | cut -d: -f1 || true)"
mywm_exec_ln="$(grep -Fxn -m1 -- 'exec mywm' "$mywm_tmpl" 2>/dev/null | cut -d: -f1 || true)"
# shellcheck disable=SC2016  # the template lines are matched literally
if [[ $status -eq 0 && -f "$mywm_tmpl" && $mywm_syntax -eq 0 &&
  $status_uwsm -eq 0 && -f "$uwsm_mywm_tmpl" && $uwsm_mywm_syntax -eq 0 &&
  -n "$mywm_gpg_ln" && -n "$mywm_dbus_ln" && -n "$mywm_exec_ln" &&
  $mywm_gpg_ln -lt $mywm_dbus_ln && $mywm_dbus_ln -lt $mywm_exec_ln ]] &&
  grep -Fxq "$envgen_line" "$mywm_tmpl" &&
  grep -Fxq 'if [ -x "$lightxdm_envgen" ]; then' "$mywm_tmpl" &&
  grep -Fxq '  set -a' "$mywm_tmpl" &&
  grep -Fxq '  eval "$("$lightxdm_envgen")"' "$mywm_tmpl" &&
  grep -Fxq '  set +a' "$mywm_tmpl" &&
  grep -Fxq 'fi' "$mywm_tmpl" &&
  grep -Fxq 'if command -v dbus-update-activation-environment >/dev/null 2>&1; then' "$mywm_tmpl" &&
  grep -Fxq -- "$dbus_act_line" "$mywm_tmpl" &&
  ! grep -Fq "$envgen_line" "$uwsm_mywm_tmpl" &&
  ! grep -Fq 'dbus-update-activation-environment' "$uwsm_mywm_tmpl"; then
  pass "custom Wayland template loads environment.d variables, updates activation environment before exec, and passes bash -n, while --uwsm does neither"
else
  fail "custom Wayland environment.d/activation template check (status=$status, syntax=$mywm_syntax, lines=$mywm_gpg_ln/$mywm_dbus_ln/$mywm_exec_ln, uwsm_status=$status_uwsm, uwsm_syntax=$uwsm_mywm_syntax, uwsm_out=$output_uwsm)"
fi

# Running a rendered custom Wayland template updates the activation environment (with SSH_AUTH_SOCK only when set) before exec'ing the compositor, and starts the compositor unchanged when dbus-update-activation-environment is absent.
wl_act_dir="$TMP_DIR/wayland_activation_env"
wl_act_home="$wl_act_dir/home"
wl_act_empty_home="$wl_act_dir/empty_home"
wl_act_nodbus_home="$wl_act_dir/nodbus_home"
wl_act_bin="$wl_act_dir/bin"
wl_act_nodbus_bin="$wl_act_dir/nodbus_bin"
wl_act_log="$wl_act_dir/calls.log"
wl_act_err="$wl_act_dir/stderr.log"
wl_act_pid_file="$wl_act_dir/subshell.pid"
mkdir -p "$wl_act_home/.config/environment.d" "$wl_act_empty_home/.config/environment.d" \
  "$wl_act_nodbus_home/.config/environment.d" "$wl_act_bin" "$wl_act_nodbus_bin"
cat >"$wl_act_home/.gpg-agent-gnome" <<'EOF'
export SSH_AUTH_SOCK="/tmp/wayland-gpg-ssh.sock"
echo "gpg-agent-gnome" >>"$WL_ACT_LOG"
EOF
cat >"$wl_act_bin/dbus-update-activation-environment" <<'EOF'
#!/bin/bash
printf 'dbus-update-activation-environment %s|DESKTOP_SESSION=%s|XDG_CURRENT_DESKTOP=%s|XDG_SESSION_TYPE=%s|SSH_AUTH_SOCK=%s\n' \
  "$*" \
  "${DESKTOP_SESSION-<unset>}" \
  "${XDG_CURRENT_DESKTOP-<unset>}" \
  "${XDG_SESSION_TYPE-<unset>}" \
  "${SSH_AUTH_SOCK-<unset>}" >>"$WL_ACT_LOG"
EOF
cat >"$wl_act_bin/mywm" <<'EOF'
#!/bin/bash
printf 'compositor:mywm|pid=%s|DESKTOP_SESSION=%s|XDG_CURRENT_DESKTOP=%s|XDG_SESSION_TYPE=%s|SSH_AUTH_SOCK=%s\n' \
  "$$" \
  "${DESKTOP_SESSION-<unset>}" \
  "${XDG_CURRENT_DESKTOP-<unset>}" \
  "${XDG_SESSION_TYPE-<unset>}" \
  "${SSH_AUTH_SOCK-<unset>}" >>"$WL_ACT_LOG"
EOF
chmod +x "$wl_act_bin/dbus-update-activation-environment" "$wl_act_bin/mywm"
ln -sf "$(command -v bash)" "$wl_act_bin/bash"
ln -sf "$(command -v bash)" "$wl_act_nodbus_bin/bash"
ln -sf "$wl_act_bin/mywm" "$wl_act_nodbus_bin/mywm"
# Keep our stub PATH even on hosts whose /etc/environment sets PATH and has systemd's environment.d generator.
printf 'PATH="%s"\n' "$wl_act_bin" >"$wl_act_home/.config/environment.d/zzzz-lightxdm-test.conf"
printf 'PATH="%s"\n' "$wl_act_bin" >"$wl_act_empty_home/.config/environment.d/zzzz-lightxdm-test.conf"
printf 'PATH="%s"\n' "$wl_act_nodbus_bin" >"$wl_act_nodbus_home/.config/environment.d/zzzz-lightxdm-test.conf"

# 1) SSH_AUTH_SOCK set by ~/.gpg-agent-gnome: stub receives SSH_AUTH_SOCK before compositor runs.
: >"$wl_act_log"
: >"$wl_act_err"
: >"$wl_act_pid_file"
set +e
(
  exec 2>"$wl_act_err"
  echo "$BASHPID" >"$wl_act_pid_file"
  export HOME="$wl_act_home"
  export XDG_CONFIG_HOME="$wl_act_home/.config"
  export PATH="$wl_act_bin"
  export WL_ACT_LOG="$wl_act_log"
  unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE SSH_AUTH_SOCK
  exec bash "$mywm_tmpl"
)
wl_act_ssh_status=$?
set -e
wl_act_ssh_pid="$(cat "$wl_act_pid_file")"
wl_act_ssh_log="$(cat "$wl_act_log")"
wl_act_ssh_err="$(cat "$wl_act_err")"
wl_act_ssh_expected=$'gpg-agent-gnome\n'
wl_act_ssh_expected+='dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE SSH_AUTH_SOCK|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=/tmp/wayland-gpg-ssh.sock'$'\n'
wl_act_ssh_expected+="compositor:mywm|pid=$wl_act_ssh_pid|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=/tmp/wayland-gpg-ssh.sock"

# 2) SSH_AUTH_SOCK unset (no ~/.gpg-agent-gnome): stub omits SSH_AUTH_SOCK before compositor runs.
: >"$wl_act_log"
: >"$wl_act_err"
: >"$wl_act_pid_file"
set +e
(
  exec 2>"$wl_act_err"
  echo "$BASHPID" >"$wl_act_pid_file"
  export HOME="$wl_act_empty_home"
  export XDG_CONFIG_HOME="$wl_act_empty_home/.config"
  export PATH="$wl_act_bin"
  export WL_ACT_LOG="$wl_act_log"
  unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE SSH_AUTH_SOCK
  exec bash "$mywm_tmpl"
)
wl_act_nossh_status=$?
set -e
wl_act_nossh_pid="$(cat "$wl_act_pid_file")"
wl_act_nossh_log="$(cat "$wl_act_log")"
wl_act_nossh_err="$(cat "$wl_act_err")"
wl_act_nossh_expected='dbus-update-activation-environment --systemd XDG_CURRENT_DESKTOP DESKTOP_SESSION XDG_SESSION_TYPE|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=<unset>'$'\n'
wl_act_nossh_expected+="compositor:mywm|pid=$wl_act_nossh_pid|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=<unset>"

# 3) Without dbus-update-activation-environment on PATH: compositor starts unchanged without error.
: >"$wl_act_log"
: >"$wl_act_err"
: >"$wl_act_pid_file"
set +e
(
  exec 2>"$wl_act_err"
  echo "$BASHPID" >"$wl_act_pid_file"
  export HOME="$wl_act_nodbus_home"
  export XDG_CONFIG_HOME="$wl_act_nodbus_home/.config"
  export PATH="$wl_act_nodbus_bin"
  export WL_ACT_LOG="$wl_act_log"
  unset DESKTOP_SESSION XDG_CURRENT_DESKTOP XDG_SESSION_TYPE SSH_AUTH_SOCK
  exec bash "$mywm_tmpl"
)
wl_act_nodbus_status=$?
set -e
wl_act_nodbus_pid="$(cat "$wl_act_pid_file")"
wl_act_nodbus_log="$(cat "$wl_act_log")"
wl_act_nodbus_err="$(cat "$wl_act_err")"
wl_act_nodbus_expected="compositor:mywm|pid=$wl_act_nodbus_pid|DESKTOP_SESSION=mywm|XDG_CURRENT_DESKTOP=mywm|XDG_SESSION_TYPE=wayland|SSH_AUTH_SOCK=<unset>"

if [[ $wl_act_ssh_status -eq 0 && -z "$wl_act_ssh_err" && "$wl_act_ssh_log" == "$wl_act_ssh_expected" &&
  $wl_act_nossh_status -eq 0 && -z "$wl_act_nossh_err" && "$wl_act_nossh_log" == "$wl_act_nossh_expected" &&
  $wl_act_nodbus_status -eq 0 && -z "$wl_act_nodbus_err" && "$wl_act_nodbus_log" == "$wl_act_nodbus_expected" ]]; then
  pass "custom Wayland template updates the activation environment (with SSH_AUTH_SOCK only when set) before exec and skips when dbus-update-activation-environment is absent"
else
  fail "custom Wayland activation environment runtime (ssh=$wl_act_ssh_status:$wl_act_ssh_err:$wl_act_ssh_log | nossh=$wl_act_nossh_status:$wl_act_nossh_err:$wl_act_nossh_log | nodbus=$wl_act_nodbus_status:$wl_act_nodbus_err:$wl_act_nodbus_log)"
fi

# A custom id keeps one session template: --init-template refuses to add the sibling.
for sib_case in "wayland-session-sway:xinitrc-sway::sway" "xinitrc-dwm:wayland-session-dwm:--wayland:dwm"; do
  IFS=: read -r sib_have sib_new sib_flag sib_id <<<"$sib_case"
  sib_home="$TMP_DIR/init_sibling_home_$sib_id"
  mkdir -p "$sib_home/.config/lightxdm"
  : >"$sib_home/.config/lightxdm/.$sib_have"
  : >"$STUB_LOG"
  set +e
  output="$(HOME="$sib_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template ${sib_flag:+"$sib_flag"} --de "$sib_id" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"/.config/lightxdm/.$sib_have already exists"* &&
    ! -e "$sib_home/.config/lightxdm/.$sib_new" && ! -s "$STUB_LOG" ]]; then
    pass "--init-template ${sib_flag:+$sib_flag }--de $sib_id refuses while .$sib_have exists"
  else
    fail "init-template sibling refusal for $sib_id (status=$status, output=$output)"
  fi
done

# --wayland requires template initialization and a custom id; refuse before writing.
reject_wayland_home="$TMP_DIR/reject_wayland_home"
mkdir -p "$reject_wayland_home"
: >"$STUB_LOG"
set +e
output="$(HOME="$reject_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --wayland --no-packages --de sway 2>&1)"
status=$?
set -e
if [[ $status -eq 1 &&
  "$output" == *"--wayland requires --init-template --de <custom-id> or --install-session <path>."* &&
  "$output" == *"--wayland"*"--install-session"* &&
  "$output" == *"Usage:"* &&
  ! -s "$STUB_LOG" && ! -e "$reject_wayland_home/.config" ]]; then
  pass "--wayland without --init-template or --install-session prints updated usage before any changes"
else
  fail "--wayland without --init-template or --install-session (status=$status, output=$output)"
fi

for reject_wayland_de in plasma gnome budgie xfce lxqt lxde mate cinnamon i3; do
  set +e
  output="$(HOME="$reject_wayland_home" PATH="$sudo_pw_dir:$PATH" bash "$REPO_ROOT/install.sh" --init-template --wayland --de "$reject_wayland_de" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$output" == *"--wayland is only for custom ids"* &&
    ! -s "$STUB_LOG" && ! -e "$reject_wayland_home/.config" ]]; then
    pass "--init-template --wayland refuses the built-in $reject_wayland_de id before writing"
  else
    fail "--init-template --wayland built-in rejection ($reject_wayland_de, status=$status, output=$output)"
  fi
done

# uninstall.sh --keyring-only removes lightXDM's PAM lines and leaves everything else in place
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh --keyring-only (unshare -r unavailable)"
else
  ko_dir="$TMP_DIR/keyring_only"
  mkdir -p "$ko_dir/home" "$ko_dir/getty.d"
  printf '#%%PAM-1.0\nauth       include      system-local-login\n' >"$ko_dir/login.lightxdm.bak"
  cp "$ko_dir/login.lightxdm.bak" "$ko_dir/login"
  cp "$ko_dir/login.lightxdm.bak" "$ko_dir/login.expected"
  printf 'auth       optional   pam_gnome_keyring.so\nsession    optional   pam_gnome_keyring.so auto_start\n' >>"$ko_dir/login"
  # shellcheck disable=SC2016  # the drop-in holds a literal $TERM
  printf '[Service]\nExecStart=-/sbin/agetty --autologin testuser --noclear %%I $TERM\n' >"$ko_dir/getty.d/lightxdm-autologin.conf"
  printf 'rule\n' >"$ko_dir/polkit.rules"
  printf 'xfce\n' >"$ko_dir/home/.xinitrc"
  printf 'sddm.service\n' >"$ko_dir/dm"
  : >"$STUB_LOG"
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" GNOME_SESSION_TYPE_DEST="$ko_dir/gnome-session-type.conf" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Done (--keyring-only)"* && "$output" != *"enable-autologin.sh"* && -f "$ko_dir/getty.d/lightxdm-autologin.conf" && -f "$ko_dir/polkit.rules" && -f "$ko_dir/home/.xinitrc" ]] &&
    cmp -s "$ko_dir/login" "$ko_dir/login.expected" && [[ "$(cat "$ko_dir/dm")" == sddm.service ]] && ! grep -q systemctl "$STUB_LOG"; then
    pass "uninstall.sh --keyring-only restores PAM and keeps autologin, Polkit, dotfiles and disabled display managers"
  else
    fail "uninstall.sh --keyring-only (status=$status, output=$output, login=$(cat "$ko_dir/login"))"
  fi
  rm -f "$ko_dir/getty.d/lightxdm-autologin.conf"
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" GNOME_SESSION_TYPE_DEST="$ko_dir/gnome-session-type.conf" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"To log in on TTY1 without a password, run: sudo $CMD_AUTOLOGIN <user>"* ]]; then
    pass "uninstall.sh --keyring-only suggests enabling autologin when disabled"
  else
    fail "uninstall.sh --keyring-only autologin hint (status=$status, output=$output)"
  fi
  printf '[Service]\nExecStart=/usr/bin/agetty --autologin foreignuser tty1\n' >"$ko_dir/getty.d/00-foreign.conf"
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" GNOME_SESSION_TYPE_DEST="$ko_dir/gnome-session-type.conf" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  rm -f "$ko_dir/getty.d/00-foreign.conf"
  if [[ $status -eq 0 && "$output" != *"enable-autologin.sh"* ]]; then
    pass "uninstall.sh --keyring-only omits autologin hint when a foreign drop-in enables autologin"
  else
    fail "uninstall.sh --keyring-only foreign autologin hint (status=$status, output=$output)"
  fi
  # A keyring line lightXDM did not add stays, with a warning
  printf '#%%PAM-1.0\nauth       optional   pam_kwallet5.so\n' >"$ko_dir/login"
  set +e
  output="$(env -u SUDO_USER TARGET_HOME= LOGIN_FILE="$ko_dir/login" OVERRIDE_DIR="$ko_dir/getty.d" POLKIT_RULE="$ko_dir/polkit.rules" DM_STATE_FILE="$ko_dir/dm" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"still configures PAM keyring unlock"* ]] && grep -q pam_kwallet5 "$ko_dir/login"; then
    pass "uninstall.sh --keyring-only warns about keyring lines it did not add and keeps them"
  else
    fail "uninstall.sh --keyring-only foreign keyring line (status=$status, output=$output)"
  fi
fi

# uninstall.sh removes keyring lines an install before 2026-11-03 added and restores its .lightxde backup
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh old .lightxde backup (unshare -r unavailable)"
  skip "root uninstall without an owner record before and after shared rollback (unshare -r unavailable)"
else
  old_dir="$TMP_DIR/old_lightxde"
  mkdir -p "$old_dir/home"
  old_stock='#%PAM-1.0\nauth       include      system-local-login\n'
  old_keyring='auth       optional   pam_gnome_keyring.so auto_start\nsession    optional   pam_gnome_keyring.so auto_start\n'
  old_uninstall_env=(env -u SUDO_USER TARGET_HOME="$old_dir/home" LOGIN_FILE="$old_dir/login" OVERRIDE_DIR="$old_dir/getty.d" POLKIT_RULE="$old_dir/polkit.rules" DM_STATE_FILE="$old_dir/dm" GNOME_SESSION_TYPE_DEST="$old_dir/gnome-session-type.conf")
  printf %b "$old_stock" >"$old_dir/login.expected"
  for old_mode in full keyring-only; do
    printf %b "$old_stock$old_keyring" >"$old_dir/login"
    printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
    old_args=()
    [[ $old_mode == keyring-only ]] && old_args=(--keyring-only)
    set +e
    output="$("${old_uninstall_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" "${old_args[@]}" 2>&1)"
    status=$?
    set -e
    if [[ $status -eq 0 && "$output" == *"Restoring $old_dir/login from backup"* && "$output" != *"lines lightXDM did not add"* && ! -e "$old_dir/login.lightxde.bak.1751000000" ]] &&
      cmp -s "$old_dir/login" "$old_dir/login.expected"; then
      pass "uninstall.sh ($old_mode) removes old keyring lines and restores the .lightxde backup"
    else
      fail "uninstall.sh ($old_mode) old .lightxde backup (status=$status, output=$output, login=$(cat "$old_dir/login"))"
    fi
  done
  # With two old backups the oldest is the original; the newer one is left alone.
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$old_keyring" >"$old_dir/login.lightxde.bak.1752000000"
  set +e
  output="$("${old_uninstall_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" --keyring-only 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Restoring $old_dir/login from backup"* && ! -e "$old_dir/login.lightxde.bak.1751000000" && -f "$old_dir/login.lightxde.bak.1752000000" ]] &&
    cmp -s "$old_dir/login" "$old_dir/login.expected"; then
    pass "uninstall.sh uses and removes the oldest .lightxde backup and leaves newer ones"
  else
    fail "uninstall.sh two .lightxde backups (status=$status, output=$output, login=$(cat "$old_dir/login"))"
  fi
  # After that uninstall the login file has no keyring lines, so a re-install must not adopt the
  # newer backup (it holds the old keyring lines) and uninstall must restore the original again.
  rm -f -- "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login"
  printf %b "$old_stock$old_keyring" >"$old_dir/login.lightxde.bak.1752000000"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam xfce' bash "$REPO_ROOT" 2>&1)"
  old_fresh=0
  cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected" && old_fresh=1
  set +e
  output="$("${old_uninstall_env[@]}" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && $old_fresh -eq 1 && "$old_pam_log" != *"as the original"* && -f "$old_dir/login.lightxde.bak.1752000000" ]] &&
    cmp -s "$old_dir/login" "$old_dir/login.expected"; then
    pass "configure_pam skips a .lightxde backup once the login file has no old keyring lines"
  else
    fail "configure_pam adopted a newer .lightxde backup (status=$status, log=$old_pam_log, output=$output, login=$(cat "$old_dir/login"))"
  fi
  # A re-install over an old install adopts the .lightxde backup, so uninstall still restores the original.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$PAM_KWALLET_AUTH\n$PAM_KWALLET_SESSION\n" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam xfce' bash "$REPO_ROOT" 2>&1)"
  if cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected" && ! grep -q pam_kwallet5 "$old_dir/login" &&
    [[ ! -e "$old_dir/login.lightxde.bak.1751000000" && "$old_pam_log" == *"Using $old_dir/login.lightxde.bak.1751000000 as the original"* ]]; then
    pass "configure_pam adopts the oldest .lightxde backup and removes the old install's KWallet lines"
  else
    fail "configure_pam adopt .lightxde backup (log=$old_pam_log, login=$(cat "$old_dir/login"))"
  fi

  # A sudo uninstall on an older machine must leave this account's home for a later cleanup.
  old_other_home="$old_dir/other-home"
  mkdir -p "$old_other_home"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$old_other_home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$old_other_home/.xinitrc"
  printf 'sddm.service\n' >"$old_dir/dm"
  old_ownerless_uninstall=("${old_uninstall_env[@]}" MACHINE_OWNER_FILE="$old_dir/owner-uid" TARGET_HOME="$old_other_home"
    SUDO_UID=1000 unshare -r bash "$REPO_ROOT/uninstall.sh")
  old_files=("$old_other_home/.bash_profile" "$old_other_home/.xinitrc" "$old_dir/login" "$old_dir/login.lightxdm.bak" "$old_dir/dm")
  old_hashes="$(sha256sum -- "${old_files[@]}")"
  : >"$STUB_LOG"
  status=0
  output="$("${old_ownerless_uninstall[@]}" 2>&1)" || status=$?
  if [[ $status -ne 0 && "$output" == *"$old_dir/owner-uid"* && "$output" == *"Shared login settings are still installed"* &&
    "$output" == *"unassigned"*"sudo $CMD_INSTALL --set-owner <user>"*"run the uninstall again"* &&
    "$(sha256sum -- "${old_files[@]}" 2>/dev/null)" == "$old_hashes" ]] && ! grep -q '^systemctl enable ' "$STUB_LOG"; then
    pass "root uninstall refuses unassigned shared login settings before changing the home, PAM or display managers"
  else
    fail "root uninstall with unassigned shared login settings (status=$status, output=$output, log=$(cat "$STUB_LOG"))"
  fi

  # The owner rolls back the shared settings from the original home.
  printf '1000\n' >"$old_dir/owner-uid"
  set +e
  output="$("${old_uninstall_env[@]}" MACHINE_OWNER_FILE="$old_dir/owner-uid" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && "$output" == *"Restoring $old_dir/login from backup"* && "$output" != *"lines lightXDM did not add"* && ! -e "$old_dir/login.lightxde.bak.1751000000" ]] &&
    cmp -s "$old_dir/login" "$old_dir/login.expected"; then
    pass "uninstall.sh after a re-install over an old install restores the pre-lightXDM login file"
  else
    fail "uninstall.sh after re-install over old install (status=$status, output=$output, login=$(cat "$old_dir/login"))"
  fi

  : >"$STUB_LOG"
  status=0
  output="$("${old_ownerless_uninstall[@]}" 2>&1)" || status=$?
  if [[ $status -eq 0 && "$output" == *"Removing $old_other_home/.xinitrc"*"Home uninstall complete."* &&
    ! -e "$old_other_home/.bash_profile" && ! -e "$old_other_home/.xinitrc" && ! -e "$old_dir/owner-uid" &&
    ! -e "$old_dir/login.lightxdm.bak" && ! -e "$old_dir/dm" ]] && cmp -s "$old_dir/login" "$old_dir/login.expected" &&
    ! grep -q '^systemctl enable ' "$STUB_LOG"; then
    pass "root uninstall cleans the remaining home after the owner releases the shared login settings"
  else
    fail "root home-only uninstall after shared rollback (status=$status, output=$output, log=$(cat "$STUB_LOG"))"
  fi

  # Switching an older GNOME keyring install to Plasma removes the legacy auth line alongside the session line.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam plasma' bash "$REPO_ROOT" 2>&1)"
  if cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected" &&
    ! grep -q pam_gnome_keyring "$old_dir/login" &&
    grep -Fxq -- "$PAM_KWALLET_AUTH" "$old_dir/login" &&
    grep -Fxq -- "$PAM_KWALLET_SESSION" "$old_dir/login"; then
    pass "configure_pam plasma removes the legacy GNOME keyring auth line and adds KWallet lines"
  else
    fail "configure_pam plasma legacy GNOME keyring auth line (log=$old_pam_log, login=$(cat "$old_dir/login"))"
  fi
  # Staying on GNOME Keyring replaces the legacy auth line with the current one, as the preview says.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_preview="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam gnome 1' bash "$REPO_ROOT" 2>&1)"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam gnome' bash "$REPO_ROOT" 2>&1)"
  if grep -Fxq -- "  remove: auth       optional   pam_gnome_keyring.so auto_start" <<<"$old_preview" &&
    grep -Fxq -- "$PAM_GNOME_KEYRING_AUTH" <<<"$old_preview"; then
    pass "the GNOME preview over the legacy auth line lists its removal and the current auth line"
  else
    fail "configure_pam gnome preview of the legacy auth line refresh (preview=$old_preview)"
  fi
  if ! grep -Fxq -- "auth       optional   pam_gnome_keyring.so auto_start" "$old_dir/login" &&
    [[ "$(grep -Fxc -- "$PAM_GNOME_KEYRING_AUTH" "$old_dir/login")" -eq 1 &&
      "$(grep -Fxc -- "$PAM_GNOME_KEYRING_SESSION" "$old_dir/login")" -eq 1 ]] &&
    cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected"; then
    pass "configure_pam gnome replaces the legacy GNOME keyring auth line with the current one"
  else
    fail "configure_pam gnome legacy auth line refresh (log=$old_pam_log, login=$(cat "$old_dir/login"))"
  fi
  # A legacy-looking line the original login file already had is the user's: it stays.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock$old_keyring" >"$old_dir/login.lightxdm.bak"
  printf %b "$old_stock$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam gnome' bash "$REPO_ROOT" 2>&1)"
  if grep -Fxq -- "auth       optional   pam_gnome_keyring.so auto_start" "$old_dir/login" &&
    cmp -s "$old_dir/login" "$old_dir/login.lightxdm.bak"; then
    pass "configure_pam keeps a legacy-looking keyring line that the original login file already had"
  else
    fail "configure_pam user's own legacy-looking line (log=$old_pam_log, login=$(cat "$old_dir/login"))"
  fi
  # An existing .lightxdm.bak wins; the .lightxde backup is not moved.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxdm.bak"
  printf %b "$old_stock$old_keyring" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "$old_stock" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  env LOGIN_FILE="$old_dir/login" bash -c 'source "$1/install.sh" && configure_pam xfce' bash "$REPO_ROOT" >/dev/null 2>&1 || true
  if [[ -f "$old_dir/login.lightxde.bak.1751000000" ]] && cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected"; then
    pass "configure_pam leaves .lightxde backups alone when .lightxdm.bak exists"
  else
    fail "configure_pam moved a .lightxde backup despite .lightxdm.bak ($(ls "$old_dir"))"
  fi
  # configure_gnome_session_type adopts the .lightxde backup too, before it backs up the login file.
  rm -f -- "$old_dir/login" "$old_dir"/login.*.bak*
  printf %b "$old_stock" >"$old_dir/login.lightxde.bak.1751000000"
  printf %b "${old_stock}session    include      system-local-login\n$old_keyring" >"$old_dir/login"
  # shellcheck disable=SC2016  # expand inside the child shell
  old_pam_log="$(env LOGIN_FILE="$old_dir/login" GNOME_SESSION_TYPE_DEST="$old_dir/gnome-session-type.conf" bash -c 'source "$1/install.sh" && configure_gnome_session_type gnome old-user' bash "$REPO_ROOT" 2>&1)"
  if cmp -s "$old_dir/login.lightxdm.bak" "$old_dir/login.expected" && [[ ! -e "$old_dir/login.lightxde.bak.1751000000" &&
    "$old_pam_log" == *"Using $old_dir/login.lightxde.bak.1751000000 as the original"* ]]; then
    pass "configure_gnome_session_type adopts the oldest .lightxde backup"
  else
    fail "configure_gnome_session_type adopt .lightxde backup (log=$old_pam_log, $(ls "$old_dir"))"
  fi
  rm -rf -- "$old_dir"
fi

# uninstall.sh warns about an autologin drop-in it did not write
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh warns about remaining autologin drop-ins (unshare -r unavailable)"
else
  ua_dir="$TMP_DIR/uninstall_autologin_warn"
  mkdir -p "$ua_dir/getty.d" "$ua_dir/home"
  # shellcheck disable=SC2016  # $TERM is literal systemd syntax
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin someone --noclear %%I $TERM\n' >"$ua_dir/getty.d/lightxdm-autologin.conf"
  cp "$ua_dir/getty.d/lightxdm-autologin.conf" "$ua_dir/getty.d/zz-local.conf"
  printf '[Service]\nTTYVTDisallocate=no\n' >"$ua_dir/getty.d/plain.conf"
  set +e
  output="$(env TARGET_HOME="$ua_dir/home" LOGIN_FILE="$ua_dir/login" OVERRIDE_DIR="$ua_dir/getty.d" POLKIT_RULE="$ua_dir/polkit" DM_STATE_FILE="$ua_dir/dm" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 0 && ! -e "$ua_dir/getty.d/lightxdm-autologin.conf" && "$output" == *"Warning: $ua_dir/getty.d/zz-local.conf still enables autologin."* &&
    "$output" != *"plain.conf"* ]]; then
    pass "uninstall.sh warns by name about an autologin drop-in it did not write"
  else
    fail "uninstall.sh remaining autologin warning (status=$status, output=$output)"
  fi
fi


# uninstall.sh removes the respawn guard's startx-attempts state without following symlinks
if [[ $can_unshare -eq 0 ]]; then
  skip "uninstall.sh removes startx-attempts state (unshare -r unavailable)"
else
  sa_dir="$TMP_DIR/startx_attempts_cleanup"
  for sa_case in plain empty symlink nonempty; do
    sa_home="$sa_dir/$sa_case/home"
    mkdir -p "$sa_home/.local/state/lightxdm"
    sa_state="$sa_home/.local/state/lightxdm/startx-attempts"
    case "$sa_case" in
      plain) printf '1\n' >"$sa_state" ;;
      symlink)
        printf 'keep\n' >"$sa_dir/$sa_case/target"
        ln -s "$sa_dir/$sa_case/target" "$sa_state"
        ;;
      nonempty)
        printf '1\n' >"$sa_state"
        printf 'other\n' >"$sa_home/.local/state/lightxdm/other"
        ;;
    esac
    set +e
    output="$(env TARGET_HOME="$sa_home" LOGIN_FILE="$sa_dir/$sa_case/login" OVERRIDE_DIR="$sa_dir/$sa_case/getty.d" POLKIT_RULE="$sa_dir/$sa_case/polkit" DM_STATE_FILE="$sa_dir/$sa_case/dm/state" unshare -r bash "$REPO_ROOT/uninstall.sh" 2>&1)"
    status=$?
    set -e
    case "$sa_case" in
      plain | empty) [[ $status -eq 0 && ! -e "$sa_state" && ! -e "$sa_home/.local/state/lightxdm" ]] ;;
      symlink) [[ $status -eq 0 && -L "$sa_state" && "$(cat "$sa_dir/$sa_case/target")" == keep ]] ;;
      nonempty) [[ $status -eq 0 && ! -e "$sa_state" && -f "$sa_home/.local/state/lightxdm/other" ]] ;;
    esac && sa_ok=1 || sa_ok=0
    if [[ $sa_ok -eq 1 ]]; then
      pass "uninstall.sh startx-attempts cleanup ($sa_case)"
    else
      fail "uninstall.sh startx-attempts cleanup ($sa_case, status=$status, output=$output)"
    fi
  done
fi

# Case 75: --help states how X11 desktops and all three Wayland desktops start
help_wl_out="$(HOME="$help_home" bash "$REPO_ROOT/install.sh" --help 2>&1)"
if [[ "$help_wl_out" == *"X11 desktops start with startx and Plasma, GNOME and Budgie start on Wayland."* &&
  "$help_wl_out" == *"plasma gnome xfce lxqt lxde mate cinnamon budgie i3"* &&
  "$help_wl_out" == *".wayland-session-<id> for Plasma, GNOME and Budgie"* ]]; then
  pass "install.sh --help documents X11 startx and Plasma, GNOME and Budgie Wayland startup"
else
  fail "install.sh --help Wayland description (output=$help_wl_out)"
fi

# Case 76: check_session_commands validates Wayland templates' absolute exec paths without requiring startx
wl_chk_dir="$TMP_DIR/wayland_check_cmd"
wl_chk_nostartx_bin="$wl_chk_dir/nostartx_bin"
mkdir -p "$wl_chk_dir/bin" "$wl_chk_nostartx_bin"
for wl_tool in bash grep tail; do
  ln -sf "$(command -v "$wl_tool")" "$wl_chk_nostartx_bin/$wl_tool"
done

printf '#!/bin/bash\nexit 0\n' >"$wl_chk_dir/bin/plasma-dbus-run-session-if-needed"
cp "$wl_chk_dir/bin/plasma-dbus-run-session-if-needed" "$wl_chk_dir/bin/compositor"
chmod 755 "$wl_chk_dir/bin/plasma-dbus-run-session-if-needed" "$wl_chk_dir/bin/compositor"
printf '#!/bin/bash\nexit 0\n' >"$wl_chk_dir/bin/nonexec"
chmod 644 "$wl_chk_dir/bin/nonexec"
mkdir -p "$wl_chk_dir/bin/adir" "$wl_chk_dir/missing_dir" "$wl_chk_dir/nonexec_dir" "$wl_chk_dir/isdir_dir"

printf '#!/bin/bash\nexec %s %s\n' "$wl_chk_dir/bin/plasma-dbus-run-session-if-needed" "$wl_chk_dir/bin/compositor" >"$wl_chk_dir/.wayland-session-plasma"
printf '#!/bin/bash\nexec %s %s\n' "$wl_chk_dir/bin/plasma-dbus-run-session-if-needed" "$wl_chk_dir/bin/missing-plasma" >"$wl_chk_dir/missing_dir/.wayland-session-plasma"
printf '#!/bin/bash\nexec %s\n' "$wl_chk_dir/bin/nonexec" >"$wl_chk_dir/nonexec_dir/.wayland-session-plasma"
printf '#!/bin/bash\nexec %s\n' "$wl_chk_dir/bin/adir" >"$wl_chk_dir/isdir_dir/.wayland-session-plasma"
printf '#!/bin/bash\nexec %s --arg\n' "$wl_chk_dir/bin/compositor" >"$wl_chk_dir/.wayland-session-sway"
printf '#!/bin/bash\nexec %s\n' "$wl_chk_dir/bin/missing-sway" >"$wl_chk_dir/.wayland-session-sway-bad"

set +e
wl_ok_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-plasma" 2>&1
)"
wl_ok_st=$?
wl_bundled_ok_out="$(
  SESSION_ROOT="$SESSION_ROOT" PATH="$wl_chk_nostartx_bin" check_session_commands "$REPO_ROOT/dotfiles/.wayland-session-plasma" 2>&1
)"
wl_bundled_ok_st=$?
wl_custom_ok_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-sway" 2>&1
)"
wl_custom_ok_st=$?
wl_miss_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/missing_dir/.wayland-session-plasma" 2>&1
)"
wl_miss_st=$?
wl_nonexec_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/nonexec_dir/.wayland-session-plasma" 2>&1
)"
wl_nonexec_st=$?
wl_isdir_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/isdir_dir/.wayland-session-plasma" 2>&1
)"
wl_isdir_st=$?
wl_generic_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-sway-bad" 2>&1
)"
wl_generic_st=$?
set -e

if [[ $wl_ok_st -eq 0 && -z "$wl_ok_out" &&
  $wl_bundled_ok_st -eq 0 && -z "$wl_bundled_ok_out" &&
  $wl_custom_ok_st -eq 0 && -z "$wl_custom_ok_out" ]]; then
  pass "check_session_commands accepts Wayland templates whose absolute exec paths exist without startx on PATH"
else
  fail "check_session_commands Wayland valid (ok=$wl_ok_st:$wl_ok_out | bundled=$wl_bundled_ok_st:$wl_bundled_ok_out | custom=$wl_custom_ok_st:$wl_custom_ok_out)"
fi

if [[ $wl_miss_st -eq 1 &&
  "$wl_miss_out" == *"Missing command: $wl_chk_dir/bin/missing-plasma (normally provided by plasma-workspace). Install plasma-desktop and re-run."* &&
  $wl_nonexec_st -eq 1 &&
  "$wl_nonexec_out" == *"Missing command: $wl_chk_dir/bin/nonexec (normally provided by plasma-workspace). Install plasma-desktop and re-run."* &&
  $wl_isdir_st -eq 1 &&
  "$wl_isdir_out" == *"Missing command: $wl_chk_dir/bin/adir (normally provided by plasma-workspace). Install plasma-desktop and re-run."* &&
  $wl_generic_st -eq 1 &&
  "$wl_generic_out" == *"Missing command: $wl_chk_dir/bin/missing-sway"* &&
  "$wl_generic_out" != *"plasma-workspace"* ]]; then
  pass "check_session_commands rejects missing, non-executable, or directory Wayland exec paths with plasma and generic messages"
else
  fail "check_session_commands Wayland rejection (miss=$wl_miss_st:$wl_miss_out | nonexec=$wl_nonexec_st:$wl_nonexec_out | dir=$wl_isdir_st:$wl_isdir_out | gen=$wl_generic_st:$wl_generic_out)"
fi

printf '#!/bin/bash\nexec compositor -C %s\n' "$wl_chk_dir/bin/adir" >"$wl_chk_dir/.wayland-session-labwc"
printf '#!/bin/bash\nexec %s %s\n' "$wl_chk_nostartx_bin/bash" "$wl_chk_dir/bin/nonexec" >"$wl_chk_dir/.wayland-session-script"
printf '#!/bin/bash\nexec %s -c x\n' "$wl_chk_dir/bin/missing-sway" >"$wl_chk_dir/.wayland-session-sway-opt-bad"

set +e
wl_opt_dir_out="$(
  SESSION_ROOT="" PATH="$wl_chk_dir/bin:$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-labwc" 2>&1
)"
wl_opt_dir_st=$?
wl_opt_file_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-script" 2>&1
)"
wl_opt_file_st=$?
wl_opt_miss_out="$(
  SESSION_ROOT="" PATH="$wl_chk_nostartx_bin" check_session_commands "$wl_chk_dir/.wayland-session-sway-opt-bad" 2>&1
)"
wl_opt_miss_st=$?
set -e

if [[ $wl_opt_dir_st -eq 0 && -z "$wl_opt_dir_out" &&
  $wl_opt_file_st -eq 0 && -z "$wl_opt_file_out" &&
  $wl_opt_miss_st -eq 1 &&
  "$wl_opt_miss_out" == *"Missing command: $wl_chk_dir/bin/missing-sway"* ]]; then
  pass "check_session_commands accepts a readable non-executable script passed to an interpreter and checks the Wayland program"
else
  fail "check_session_commands Wayland option arguments (dir=$wl_opt_dir_st:$wl_opt_dir_out | file=$wl_opt_file_st:$wl_opt_file_out | miss=$wl_opt_miss_st:$wl_opt_miss_out)"
fi

for wl_check_spec in "gnome|/usr/bin/gnome-session|gnome-session" "budgie|/usr/bin/startbudgielabwc|budgie-desktop"; do
  IFS='|' read -r wl_check_de wl_check_command wl_check_package <<<"$wl_check_spec"
  set +e
  wl_check_ok_out="$(SESSION_ROOT="$SESSION_ROOT" PATH="$wl_chk_nostartx_bin" check_session_commands "$REPO_ROOT/dotfiles/.wayland-session-$wl_check_de" 2>&1)"
  wl_check_ok_st=$?
  wl_check_miss_out="$(SESSION_ROOT="$wl_chk_dir/empty_root" PATH="$wl_chk_nostartx_bin" check_session_commands "$REPO_ROOT/dotfiles/.wayland-session-$wl_check_de" 2>&1)"
  wl_check_miss_st=$?
  set -e
  if [[ $wl_check_ok_st -eq 0 && -z "$wl_check_ok_out" && $wl_check_miss_st -eq 1 &&
    "$wl_check_miss_out" == "=> Missing command: $wl_check_command (normally provided by $wl_check_package). Install $wl_check_package and re-run." ]]; then
    pass "check_session_commands checks $wl_check_de absolute exec path without startx and names $wl_check_package when missing"
  else
    fail "check_session_commands $wl_check_de (ok=$wl_check_ok_st:$wl_check_ok_out, missing=$wl_check_miss_st:$wl_check_miss_out)"
  fi

  : >"$STUB_LOG"
  set +e
  output="$(SESSION_ROOT="$wl_chk_dir/empty_root" run_main_with_stubs "$sudo_pw_dir" --no-packages --de "$wl_check_de" 2>&1)"
  status=$?
  set -e
  if [[ $status -eq 1 && "$(cat "$STUB_LOG")" == "sudo -v" &&
    "$output" == *"Missing command: $wl_check_command (normally provided by $wl_check_package)."* &&
    "$output" == *"Install stopped during check_session_commands; already done: none"* &&
    "$output" != *"lightXDM install complete!"* ]]; then
    pass "main --no-packages --de $wl_check_de stops before configuration when its session command is missing"
  else
    fail "main missing $wl_check_de session command (status=$status, log=$(cat "$STUB_LOG"), output=$output)"
  fi
done

# Standalone CLI tests for enable-autologin.sh --disable --require-password.
autologin_require_password_case() (
  local root="$TMP_DIR/autologin_require_password" bin="$TMP_DIR/autologin_require_password/bin"
  local out_f="$TMP_DIR/autologin_require_password/stdout" err_f="$TMP_DIR/autologin_require_password/stderr"
  local owner_uid="$((EUID == 0 ? 1000 : EUID))"
  local owner_file="$root/etc/lightxdm/owner-uid"
  local out="" err="" rc=0 log_lines=""
  local case_dir="" dropins="" log="" fragment="/usr/lib/systemd/system/getty@.service"
  local cat_file="" foreign="" template="" env_dropin="" wrapper=""
  local bad_combo="" bad_raw=""
  local show_cmd="show --all --property=LoadState,FragmentPath,DropInPaths,ExecStart getty@tty1.service"
  local -a root_runner=() bad_argv=()
  rm -rf -- "$root"
  mkdir -p "$bin" "${owner_file%/*}" "$root/run"
  chmod 755 "${owner_file%/*}"
  printf '%s\n' "$owner_uid" >"$owner_file"
  chmod 644 "$owner_file"

  cat >"$bin/systemctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${RP_SYSCTL_LOG:?}"
case "${1:-}" in
  daemon-reload)
    exit "${RP_RELOAD_RC:-0}"
    ;;
  show)
    if [[ -n "${RP_SHOW_RAW+x}" ]]; then
      printf '%s' "$RP_SHOW_RAW"
      exit "${RP_SHOW_RC:-0}"
    fi
    printf 'LoadState=%s\nFragmentPath=%s\nDropInPaths=%s\n' \
      "${RP_LOAD_STATE:-loaded}" "${RP_FRAGMENT:-/usr/lib/systemd/system/getty@.service}" "${RP_DROPINS:-}"
    if [[ -n "${RP_EXEC+x}" ]]; then
      if [[ -n "$RP_EXEC" ]]; then
        printf 'ExecStart={ path=%s ; argv[]=%s ; ignore_errors=yes ; start_time=[n/a] ; stop_time=[n/a] ; pid=0 ; code=(null) ; status=0/0 }\n' \
          "${RP_EXEC%% *}" "$RP_EXEC"
      else
        echo 'ExecStart='
      fi
    fi
    exit "${RP_SHOW_RC:-0}"
    ;;
  cat)
    if [[ "${RP_CAT_RC:-0}" -ne 0 ]]; then
      exit "$RP_CAT_RC"
    fi
    [[ -n "${RP_CAT:-}" && -f "$RP_CAT" ]] && cat -- "$RP_CAT"
    exit 0
    ;;
esac
exit 1
EOF
  chmod +x "$bin/systemctl"

  if [[ $EUID -eq 0 ]]; then
    root_runner=(bash "$REPO_ROOT/enable-autologin.sh")
  elif [[ $can_unshare -eq 1 ]]; then
    root_runner=(unshare -r bash "$REPO_ROOT/enable-autologin.sh")
  else
    mkdir -p "$root/sim"
    sed 's/EUID -ne 0/EUID -lt 0/g' "$REPO_ROOT/enable-autologin.sh" >"$root/sim/enable-autologin.sh"
    ln -s "$REPO_ROOT/lib" "$root/sim/lib"
    root_runner=(bash "$root/sim/enable-autologin.sh")
  fi

  run_rp() {
    local mode="$1" override_dir="$2" login_file="$3" run_dir="$4" sys_log="$5"
    shift 5
    : >"$sys_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    if [[ "$mode" == root ]]; then
      env -u SHELLOPTS -u SUDO_USER SUDO_UID="$owner_uid" \
        PATH="$bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$owner_file" \
        OVERRIDE_DIR="$override_dir" \
        LOGIN_FILE="$login_file" \
        SYSTEMD_RUN_DIR="$run_dir" \
        RP_SYSCTL_LOG="$sys_log" \
        "${root_runner[@]}" "$@" >"$out_f" 2>"$err_f" || rc=$?
    else
      env -u SHELLOPTS -u SUDO_USER -u SUDO_UID \
        PATH="$bin:$STUB_BIN:$PATH" \
        MACHINE_OWNER_FILE="$owner_file" \
        OVERRIDE_DIR="$override_dir" \
        LOGIN_FILE="$login_file" \
        SYSTEMD_RUN_DIR="$run_dir" \
        RP_SYSCTL_LOG="$sys_log" \
        bash "$REPO_ROOT/enable-autologin.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    fi
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    log_lines="$(<"$sys_log")"
  }

  # 1. Invalid argument combinations are rejected before root checks without touching drop-ins or systemctl.
  case_dir="$root/invalid_args"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$dropins/lightxdm-autologin.conf"

  run_rp user "$dropins" "$case_dir/login" "$root/run" "$log" --require-password
  if [[ $rc -ne 1 || -n "$out" || "$err" != *"Invalid username: '--require-password'."* ||
    "$err" != *"Usage:"* || "$err" == *"Please run as root"* ||
    ! -f "$dropins/lightxdm-autologin.conf" || -n "$log_lines" ]]; then
    echo "arg --require-password alone: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi
  for bad_combo in \
    "--require-password --disable" \
    "--disable --require-password extra" \
    "--disable --require-password --require-password" \
    "--disable --unknown" \
    "testuser --require-password" \
    "--status --require-password" \
    "--disable --require-password --status" \
    "--disable --require-password --json"; do
    read -r -a bad_argv <<<"$bad_combo"
    run_rp user "$dropins" "$case_dir/login" "$root/run" "$log" "${bad_argv[@]}"
    if [[ $rc -ne 1 || -n "$out" || "$err" != *"Usage:"* || "$err" == *"Please run as root"* ||
      ( "$bad_combo" == *"--json"* && "$err" != *"--json requires --status."* ) ||
      ! -f "$dropins/lightxdm-autologin.conf" || -n "$log_lines" ]]; then
      echo "bad combo '$bad_combo': rc=$rc out=$out err=$err log=$log_lines"
      return 1
    fi
  done

  # 2. Non-root refusal leaves drop-ins untouched and never calls systemctl.
  if [[ $EUID -ne 0 ]]; then
    run_rp user "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
    if [[ $rc -ne 1 || "$out" != *"Please run as root (with sudo)."* || "$err" == *"Usage:"* ||
      "$out" == *"Disabling TTY1 autologin"* || ! -f "$dropins/lightxdm-autologin.conf" || -n "$log_lines" ]]; then
      echo "non-root refusal: rc=$rc out=$out err=$err log=$log_lines"
      return 1
    fi
  fi

  # Non-owner root refusal leaves drop-ins untouched and never calls systemctl.
  printf '%s\n' "$((owner_uid + 1))" >"$owner_file"
  run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  printf '%s\n' "$owner_uid" >"$owner_file"
  if [[ $rc -ne 1 || "$err" != *"Shared login changes require the owner."* ||
    ! -f "$dropins/lightxdm-autologin.conf" || -n "$log_lines" ]]; then
    echo "non-owner refusal: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 3. Loaded password agetty succeeds (removing managed/legacy drop-ins) and retries cleanly when no drop-in remained.
  case_dir="$root/password_ok"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$dropins/lightxdm-autologin.conf"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin legacy --noclear %I $TERM' >"$dropins/override.conf"

  # shellcheck disable=SC2016  # systemd argv contains literal \u and ${TERM}.
  RP_EXEC='/sbin/agetty -o -p -- \u --noclear - ${TERM}' RP_FRAGMENT="$fragment" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 0 || -n "$err" || "$out" != *"Disabling TTY1 autologin..."* ||
    "$out" != *"Removing autologin drop-in..."* || "$out" != *"Removing legacy autologin override..."* ||
    -e "$dropins/lightxdm-autologin.conf" || -e "$dropins/override.conf" ||
    "$log_lines" != "daemon-reload"$'\n'"$show_cmd" ]]; then
    echo "password ok initial: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # Retry with no managed drop-in left and a non-lightXDM override.conf that must stay intact.
  printf '[Service]\nTTYVTDisallocate=no\n' >"$dropins/override.conf"
  RP_EXEC='/usr/bin/agetty --keep-baud 115200,38400 tty1 linux' RP_FRAGMENT="$fragment" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 0 || -n "$err" || "$out" != *"Disabling TTY1 autologin..."* ||
    "$out" == *"Removing autologin drop-in..."* ||
    "$out" != *"Keeping $dropins/override.conf (not written by lightXDM)."* ||
    ! -f "$dropins/override.conf" ||
    "$log_lines" != "daemon-reload"$'\n'"$show_cmd" ]]; then
    echo "password ok retry: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 4. Remaining foreign autologin drop-in fails with "ExecStart is set in ..." attribution (and falls back when cat fails).
  case_dir="$root/foreign_autologin"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  foreign="$dropins/90-foreign.conf"
  env_dropin="$dropins/95-env.conf"
  template="$case_dir/getty@.service.d/20-admin login.conf"
  cat_file="$case_dir/getty.cat"
  mkdir -p "$dropins" "${template%/*}"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$dropins/lightxdm-autologin.conf"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin admin --noclear tty1 $TERM' >"$foreign"
  cat >"$env_dropin" <<'EOF'
[Service]
Environment=LANG=C \
  ExecStart=ignored
EOF
  {
    printf '# %s\n' "$foreign"
    cat -- "$foreign"
    printf '# %s\n' "$env_dropin"
    cat -- "$env_dropin"
  } >"$cat_file"

  # shellcheck disable=SC2016  # systemd expands $TERM.
  RP_EXEC='/usr/bin/agetty --autologin admin --noclear tty1 $TERM' RP_FRAGMENT="$fragment" \
    RP_DROPINS="$foreign $env_dropin" RP_CAT="$cat_file" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || -e "$dropins/lightxdm-autologin.conf" || ! -f "$foreign" ||
    "$err" != *"Error: The effective ExecStart of getty@tty1.service still enables autologin."* ||
    "$err" != *"ExecStart is set in $foreign"* ||
    "$err" == *"$env_dropin"* || "$err" == *"Unit file:"* || "$err" == *"Applicable drop-ins:"* ||
    "$log_lines" != "daemon-reload"$'\n'"$show_cmd"$'\n'"cat getty@tty1.service" ]]; then
    echo "foreign autologin instance: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # Template drop-in with a space in its path (quoted in DropInPaths) and short -a flag on retry.
  printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty -a admin tty1\n' >"$template"
  {
    printf '# %s\n' "$template"
    cat -- "$template"
    printf '# %s\n' "$env_dropin"
    cat -- "$env_dropin"
  } >"$cat_file"
  RP_EXEC='/sbin/agetty -a admin tty1' RP_FRAGMENT="$fragment" \
    RP_DROPINS="\"$template\" $env_dropin" RP_CAT="$cat_file" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: The effective ExecStart of getty@tty1.service still enables autologin."* ||
    "$err" != *"ExecStart is set in $template"* || "$err" == *"$env_dropin"* ]]; then
    echo "foreign autologin template space: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # When systemctl cat fails, verify_tty1_login falls back to Unit file and Applicable drop-ins.
  # shellcheck disable=SC2016  # systemd expands $TERM.
  RP_EXEC='/usr/bin/agetty --autologin=admin --noclear tty1 $TERM' RP_FRAGMENT="$fragment" \
    RP_DROPINS="$foreign" RP_CAT_RC=1 \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: The effective ExecStart of getty@tty1.service still enables autologin."* ||
    "$err" == *"ExecStart is set in"* ||
    "$err" != *"Unit file: $fragment"* || "$err" != *"Applicable drop-ins: $foreign"* ]]; then
    echo "foreign autologin cat-fail fallback: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 5. Non-agetty wrapper, non-password agetty options, bad load state, and empty ExecStart are rejected.
  case_dir="$root/wrapper_reject"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  wrapper="$dropins/50-wrapper.conf"
  cat_file="$case_dir/getty.cat"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  printf '[Service]\nExecStart=\nExecStart=-/usr/local/bin/tty-login tty1\n' >"$wrapper"
  {
    printf '# %s\n' "$wrapper"
    cat -- "$wrapper"
  } >"$cat_file"

  RP_EXEC='/usr/local/bin/tty-login tty1' RP_FRAGMENT="$fragment" \
    RP_DROPINS="$wrapper" RP_CAT="$cat_file" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ||
    "$err" == *"still enables autologin"* ||
    "$err" != *"ExecStart is set in $wrapper"* ]]; then
    echo "wrapper in drop-in: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # Non-agetty wrapper directly in the unit file (no drop-ins -> no systemctl cat).
  RP_EXEC='/usr/bin/login -f root' RP_FRAGMENT="$fragment" RP_DROPINS="" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ||
    "$err" != *"Unit file: $fragment"* || "$log_lines" != "daemon-reload"$'\n'"$show_cmd" ]]; then
    echo "wrapper in unit file: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # agetty with unsafe login option (-o -f admin) is rejected.
  RP_EXEC='/usr/bin/agetty -o -f admin tty1' RP_FRAGMENT="$fragment" RP_DROPINS="" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ]]; then
    echo "agetty bypass option: rc=$rc out=$out err=$err"
    return 1
  fi

  # Non-loaded unit state and empty ExecStart are rejected.
  RP_LOAD_STATE=bad-setting RP_EXEC='/usr/bin/agetty --noclear tty1 linux' RP_FRAGMENT="$fragment" RP_DROPINS="" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ]]; then
    echo "bad load state: rc=$rc out=$out err=$err"
    return 1
  fi
  RP_EXEC="" RP_FRAGMENT="$fragment" RP_DROPINS="" \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || "$err" != *"Error: Cannot verify TTY1 password login from the effective ExecStart of getty@tty1.service."* ]]; then
    echo "empty ExecStart: rc=$rc out=$out err=$err"
    return 1
  fi

  # 6. daemon-reload failure aborts before systemctl show (both with systemd running and offline/retry).
  case_dir="$root/reload_fail"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"
  # shellcheck disable=SC2016  # systemd expands $TERM.
  printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=-/usr/bin/agetty --autologin testuser --noclear %I $TERM' >"$dropins/lightxdm-autologin.conf"

  RP_RELOAD_RC=1 run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 || -e "$dropins/lightxdm-autologin.conf" ||
    "$err" != *"Error: Cannot verify TTY1 password login for getty@tty1.service because systemctl daemon-reload failed."* ||
    "$log_lines" != "daemon-reload" ]]; then
    echo "reload fail online: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  RP_RELOAD_RC=1 run_rp root "$dropins" "$case_dir/login" "$case_dir/no-run" "$log" --disable --require-password
  if [[ $rc -ne 1 ||
    "$err" != *"Error: Cannot verify TTY1 password login for getty@tty1.service because systemctl daemon-reload failed."* ||
    "$log_lines" != "daemon-reload" ]]; then
    echo "reload fail offline retry: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 7. systemctl show failure (non-zero exit and malformed/unknown replies).
  case_dir="$root/show_fail"
  dropins="$case_dir/getty.d"
  log="$case_dir/systemctl.log"
  mkdir -p "$dropins"
  printf '#%%PAM-1.0\n' >"$case_dir/login"

  RP_SHOW_RAW="" RP_SHOW_RC=1 \
    run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
  if [[ $rc -ne 1 ||
    "$err" != *"Error: Cannot verify TTY1 password login because systemctl could not inspect getty@tty1.service."* ||
    "$log_lines" != "daemon-reload"$'\n'"$show_cmd" ]]; then
    echo "show rc=1: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  for bad_raw in "" $'Access denied\n' $'LoadState=loaded\nUnknownProp=1\n'; do
    RP_SHOW_RAW="$bad_raw" RP_SHOW_RC=0 \
      run_rp root "$dropins" "$case_dir/login" "$root/run" "$log" --disable --require-password
    if [[ $rc -ne 1 ||
      "$err" != *"Error: Cannot verify TTY1 password login because systemctl could not inspect getty@tty1.service."* ]]; then
      echo "show malformed '$bad_raw': rc=$rc out=$out err=$err"
      return 1
    fi
  done
)
if output="$(autologin_require_password_case 2>&1)"; then
  pass "enable-autologin.sh --disable --require-password verifies password getty, attributes autologin/wrapper failures, handles reload/show failures, and enforces root/arg guards"
else
  fail "enable-autologin.sh --disable --require-password standalone CLI checks (output=$output)"
fi

# install.sh rejects combining --dry-run and --list-packages in either order without printing packages or touching state.
dry_list_packages_case() (
  local root="$TMP_DIR/install_dry_list_packages"
  local home="$root/home" bin="$root/bin" sudo_log="$root/sudo.log"
  local out_f="$root/stdout" err_f="$root/stderr" out="" err="" rc=0
  local order=""
  local -a argv=()

  rm -rf -- "$root"
  mkdir -p "$home" "$bin" || return 1
  printf 'unchanged\n' >"$home/sentinel" || return 1
  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${DLP_SUDO_LOG:?}"
exit 99
EOF
  chmod +x "$bin/sudo" || return 1

  for order in dry-first list-first; do
    if [[ "$order" == dry-first ]]; then
      argv=(--dry-run --list-packages --de i3)
    else
      argv=(--list-packages --dry-run --de i3)
    fi
    : >"$sudo_log"
    : >"$STUB_LOG"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS -u SUDO_USER -u SUDO_UID \
      HOME="$home" PATH="$bin:$STUB_BIN:$PATH" DLP_SUDO_LOG="$sudo_log" \
      bash "$REPO_ROOT/install.sh" "${argv[@]}" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    if [[ $rc -ne 1 || -n "$out" || "$err" != "=> Use either --dry-run or --list-packages." ||
      -s "$sudo_log" || -s "$STUB_LOG" || "$(<"$home/sentinel")" != unchanged ||
      "$(find "$home" -type f | wc -l)" -ne 1 ]]; then
      echo "$order: rc=$rc out=$out err=$err sudo=$(<"$sudo_log") stub=$(<"$STUB_LOG")"
      return 1
    fi
  done
)
if output="$(dry_list_packages_case 2>&1)"; then
  pass "install.sh rejects --dry-run combined with --list-packages in either order without output or changes"
else
  fail "install.sh --dry-run --list-packages guard (output=$output)"
fi

# enable-autologin.sh rejects numeric-UID usernames, getent lookup failures, and asymmetric owner/actor mismatches without touching drop-ins or systemd.
autologin_identity_guards_case() (
  local root="$TMP_DIR/autologin_identity_guards"
  local bin="$root/bin" dropins="$root/getty.d" owner_dir="$root/etc/lightxdm"
  local owner_file="$root/etc/lightxdm/owner-uid" login_file="$root/login"
  local sys_log="$root/systemctl.log" out_f="$root/stdout" err_f="$root/stderr"
  local out="" err="" rc=0 log_lines="" dropin_before="" owner_before=""
  local -a root_runner=()

  rm -rf -- "$root"
  mkdir -p "$bin" "$dropins" "$owner_dir" || return 1
  chmod 755 -- "$owner_dir" || return 1
  printf '1001\n' >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  printf '#%%PAM-1.0\n' >"$login_file" || return 1
  cat >"$dropins/lightxdm-autologin.conf" <<'EOF' || return 1
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --autologin existing --noclear %I $TERM
EOF
  dropin_before="$(sha256sum -- "$dropins/lightxdm-autologin.conf")" || return 1
  owner_before="$(sha256sum -- "$owner_file")" || return 1

  cat >"$bin/getent" <<'EOF' || return 1
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:alice | passwd:1001) printf 'alice:x:1001:1001::/home/alice:/bin/bash\n' ;;
  passwd:bob | passwd:1002) printf 'bob:x:1002:1002::/home/bob:/bin/bash\n' ;;
  passwd:root | passwd:0) printf 'root:x:0:0::/root:/bin/bash\n' ;;
  passwd:nssfail) exit 3 ;;
  *) exit 2 ;;
esac
EOF
  cat >"$bin/id" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == "-u" && "${2:-}" == "--" ]]; then
  case "${3:-}" in
    alice) printf '1001\n'; exit 0 ;;
    bob) printf '1002\n'; exit 0 ;;
  esac
fi
exec "$AI_ORIG_STUB_BIN/id" "$@"
EOF
  cat >"$bin/systemctl" <<'EOF' || return 1
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${AI_SYSCTL_LOG:?}"
case "${1:-}" in
  is-enabled)
    if [[ "${2:-}" == "getty@tty1.service" ]]; then
      printf 'enabled\n'
      exit 0
    fi
    exit 1
    ;;
  daemon-reload)
    exit 0
    ;;
esac
exit 1
EOF
  chmod +x "$bin/getent" "$bin/id" "$bin/systemctl" || return 1

  if [[ $EUID -eq 0 ]]; then
    root_runner=(bash "$REPO_ROOT/enable-autologin.sh")
  elif [[ $can_unshare -eq 1 ]]; then
    root_runner=(unshare -r bash "$REPO_ROOT/enable-autologin.sh")
  else
    mkdir -p "$root/sim/lib" || return 1
    # shellcheck disable=SC2016  # literal bash text matched in sed
    sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
      "$REPO_ROOT/enable-autologin.sh" >"$root/sim/enable-autologin.sh" || return 1
    # shellcheck disable=SC2016  # literal bash text matched in sed
    sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' \
      "$REPO_ROOT/lib/common.sh" >"$root/sim/lib/common.sh" || return 1
    root_runner=(bash "$root/sim/enable-autologin.sh")
  fi

  run_ai() {
    local sudo_uid="$1" sudo_user="$2"
    shift 2
    # env stops parsing options at the first NAME=value, so every -u goes before any assignment.
    local -a unset_env=() set_env=()
    if [[ -n "$sudo_uid" ]]; then
      set_env+=(SUDO_UID="$sudo_uid")
    else
      unset_env+=(-u SUDO_UID)
    fi
    if [[ -n "$sudo_user" ]]; then
      set_env+=(SUDO_USER="$sudo_user")
    else
      unset_env+=(-u SUDO_USER)
    fi
    : >"$sys_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS "${unset_env[@]}" "${set_env[@]}" \
      PATH="$bin:$STUB_BIN:$PATH" \
      AI_ORIG_STUB_BIN="$STUB_BIN" \
      AI_SYSCTL_LOG="$sys_log" \
      MACHINE_OWNER_FILE="$owner_file" \
      OVERRIDE_DIR="$dropins" \
      LOGIN_FILE="$login_file" \
      SYSTEMD_RUN_DIR="$root/no-systemd" \
      "${root_runner[@]}" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    log_lines="$(<"$sys_log")"
  }

  # 1. Numeric-UID usernames (even when getent resolves them to the recorded owner or root) are rejected.
  run_ai 1001 alice 1001
  if [[ $rc -ne 1 || "$out" != "User '1001' does not exist." || -n "$err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "numeric UID 1001 (owner actor): rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai "" "" 1001
  if [[ $rc -ne 1 || "$out" != "User '1001' does not exist." || -n "$err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "numeric UID 1001 (direct root): rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai "" "" 0
  if [[ $rc -ne 1 || "$out" != "User '0' does not exist." || "$out" == *"UID 0"* || -n "$err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "numeric UID 0 (direct root): rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 2. A non-2 getent failure reports that the account could not be verified rather than missing.
  run_ai 1001 alice nssfail
  if [[ $rc -ne 1 || "$out" != "Refusing to enable autologin: could not verify autologin account 'nssfail' (getent exited 3)." || -n "$err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "getent exit 3 (nssfail): rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 3. Asymmetric owner/actor mismatches: owner actor targeting non-owner, non-owner actor targeting owner,
  # and direct root targeting non-owner are all refused without touching drop-ins or systemctl.
  local want_owner_err="=> Machine login owner: UID 1001 (alice). Shared login changes require the owner."

  run_ai 1001 alice bob
  if [[ $rc -ne 1 || -n "$out" || "$err" != "$want_owner_err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "owner actor -> non-owner target: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai 1002 bob alice
  if [[ $rc -ne 1 || -n "$out" || "$err" != "$want_owner_err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "non-owner actor -> owner target: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai "" "" bob
  if [[ $rc -ne 1 || -n "$out" || "$err" != "$want_owner_err" || -n "$log_lines" ]] ||
    [[ "$(sha256sum -- "$dropins/lightxdm-autologin.conf" 2>/dev/null)" != "$dropin_before" ]] ||
    [[ "$(sha256sum -- "$owner_file" 2>/dev/null)" != "$owner_before" ]]; then
    echo "direct root -> non-owner target: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  # 4. Positive controls: owner actor and direct root both succeed for the recorded owner account.
  run_ai 1001 alice alice
  if [[ $rc -ne 0 || "$out" != *"Autologin enabled for user alice in $dropins/lightxdm-autologin.conf"* ||
    -n "$err" || "$log_lines" != $'is-enabled getty@tty1.service\ndaemon-reload' ]] ||
    ! grep -Fq -- '--autologin alice ' "$dropins/lightxdm-autologin.conf"; then
    echo "owner actor -> owner target control: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi

  run_ai "" "" alice
  if [[ $rc -ne 0 || "$out" != *"Autologin enabled for user alice in $dropins/lightxdm-autologin.conf"* ||
    -n "$err" || "$log_lines" != $'is-enabled getty@tty1.service\ndaemon-reload' ]] ||
    ! grep -Fq -- '--autologin alice ' "$dropins/lightxdm-autologin.conf"; then
    echo "direct root -> owner target control: rc=$rc out=$out err=$err log=$log_lines"
    return 1
  fi
)
if output="$(autologin_identity_guards_case 2>&1)"; then
  pass "enable-autologin.sh rejects numeric-UID usernames, getent lookup failures, and asymmetric owner/actor mismatches while allowing the recorded owner"
else
  fail "enable-autologin.sh numeric-UID, getent-failure, and owner/actor guards (output=$output)"
fi

# install.sh --login-mode autologin distinguishes non-2 getent failures from missing accounts
# and keeps existing messages for rc 2, name mismatch, root (UID 0), and non-interactive shells,
# without calling sudo.
login_mode_autologin_account_guards_case() (
  local root="$TMP_DIR/login_mode_autologin_account_guards"
  local bin="$root/bin" home_dir="$root/home" dropins="$root/getty.d"
  local owner_dir="$root/owner" owner_file="$root/owner/owner-uid"
  local login_file="$root/etc/pam.d/login" state_dir="$root/etc/lightxdm"
  local sudo_log="$root/sudo.log" out_f="$root/stdout" err_f="$root/stderr"
  local owner_uid="$((EUID == 0 ? 1000 : EUID))"
  local out="" err="" sudo_lines="" rc=0 root_name="" shell_user="" shell_path=""

  rm -rf -- "$root"
  mkdir -p "$bin" "$home_dir/.local/state" "$dropins" "$owner_dir" "$root/etc/pam.d" "$state_dir" || return 1
  chmod 755 -- "$owner_dir" || return 1
  printf '%s\n' "$owner_uid" >"$owner_file" || return 1
  chmod 644 -- "$owner_file" || return 1
  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n' >"$login_file" || return 1

  cat >"$bin/getent" <<'EOF' || return 1
#!/usr/bin/env bash
case "${1:-}:${2:-}" in
  passwd:alice) printf 'alice:x:1001:1001::/home/alice:/bin/bash\n' ;;
  passwd:1001) printf 'alice:x:1001:1001::/home/alice:/bin/bash\n' ;;
  passwd:root) printf 'root:x:0:0::/root:/bin/bash\n' ;;
  passwd:rootalias) printf 'rootalias:x:0:0::/root:/bin/bash\n' ;;
  passwd:nologinuser) printf 'nologinuser:x:1001:1001::/home/nologinuser:/usr/bin/nologin\n' ;;
  passwd:falseuser) printf 'falseuser:x:1001:1001::/home/falseuser:/bin/false\n' ;;
  passwd:nssfail) exit 3 ;;
  passwd:missinguser) exit 2 ;;
  *) exit 2 ;;
esac
EOF
  cat >"$bin/id" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == "-un" ]]; then
  printf '%s\n' "${LM_AG_USER:?}"
  exit 0
fi
if [[ "${1:-}" == "-u" && "${2:-}" == "--" ]]; then
  printf '%s\n' "${LM_AG_OWNER_UID:?}"
  exit 0
fi
printf '%s\n' "${LM_AG_OWNER_UID:?}"
EOF
  cat >"$bin/sudo" <<'EOF' || return 1
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${LM_AG_SUDO_LOG:?}"
exit 1
EOF
  cat >"$bin/systemctl" <<'EOF' || return 1
#!/usr/bin/env bash
if [[ "${1:-}" == "is-enabled" && "${2:-}" == "getty@tty1.service" ]]; then
  printf 'enabled\n'
  exit 0
fi
exit 1
EOF
  chmod +x "$bin/getent" "$bin/id" "$bin/sudo" "$bin/systemctl" || return 1

  run_lm_ag() {
    local user="$1"
    shift
    local -a sudo_env=()
    if [[ $EUID -eq 0 ]]; then
      sudo_env=(SUDO_UID="$owner_uid" SUDO_USER="$user")
    else
      sudo_env=(-u SUDO_UID -u SUDO_USER)
    fi
    : >"$sudo_log"
    : >"$out_f"
    : >"$err_f"
    rc=0
    env -u SHELLOPTS "${sudo_env[@]}" \
      HOME="$home_dir" \
      USER="$user" \
      XDG_STATE_HOME="$home_dir/.local/state" \
      PATH="$bin:$STUB_BIN:$PATH" \
      LM_AG_USER="$user" \
      LM_AG_OWNER_UID="$owner_uid" \
      LM_AG_SUDO_LOG="$sudo_log" \
      MACHINE_OWNER_FILE="$owner_file" \
      LOGIN_FILE="$login_file" \
      PAM_KEYRING_STATE="$state_dir/pam-keyring" \
      PAM_LOGIN_BASE_STATE="$state_dir/pam-login-base" \
      GNOME_SESSION_TYPE_DEST="$state_dir/gnome-session-type.conf" \
      AUTOLOGIN_DROPIN_DIR="$dropins" \
      DM_STATE_FILE="$state_dir/disabled-display-managers" \
      POLKIT_RULE="$root/etc/polkit-1/rules.d/49-nopasswd.rules" \
      SYSTEMD_RUN_DIR="$root/no-systemd" \
      bash "$REPO_ROOT/install.sh" "$@" >"$out_f" 2>"$err_f" || rc=$?
    out="$(<"$out_f")"
    err="$(<"$err_f")"
    sudo_lines="$(<"$sudo_log")"
  }

  # 1. getent exit 3 reports that the account could not be verified, with no sudo call.
  run_lm_ag nssfail --login-mode autologin --dry-run
  if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"does not exist"* ]] ||
    ! grep -Fxq -- "=> Refusing to switch to autologin: could not verify autologin account 'nssfail' (getent exited 3)." <<<"$err" ||
    [[ -e "$dropins/lightxdm-autologin.conf" ]]; then
    echo "getent exit 3 (--dry-run): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi

  if [[ $EUID -ne 0 ]]; then
    run_lm_ag nssfail --login-mode autologin --non-interactive
    if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"does not exist"* ]] ||
      ! grep -Fxq -- "=> Refusing to switch to autologin: could not verify autologin account 'nssfail' (getent exited 3)." <<<"$err" ||
      [[ -e "$dropins/lightxdm-autologin.conf" ]]; then
      echo "getent exit 3 (live): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  fi

  # 2. getent exit 2 keeps the missing-account wording.
  run_lm_ag missinguser --login-mode autologin --dry-run
  if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"could not verify"* ]] ||
    ! grep -Fxq -- "=> User 'missinguser' does not exist." <<<"$err"; then
    echo "getent exit 2: rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi

  # 3. Name mismatch (numeric UID resolving to another passwd name) keeps the missing-account wording.
  run_lm_ag 1001 --login-mode autologin --dry-run
  if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" || "$err" == *"could not verify"* ]] ||
    ! grep -Fxq -- "=> User '1001' does not exist." <<<"$err"; then
    echo "name mismatch (1001): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi

  # 4. UID 0 keeps the root refusal wording.
  for root_name in root rootalias; do
    run_lm_ag "$root_name" --login-mode autologin --dry-run
    if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" ]] ||
      ! grep -Fxq -- "=> Refusing to enable autologin for root (UID 0)." <<<"$err"; then
      echo "root ($root_name): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  done

  # 5. Non-interactive shells keep their existing wording.
  while IFS=: read -r shell_user shell_path; do
    run_lm_ag "$shell_user" --login-mode autologin --dry-run
    if [[ $rc -ne 1 || -n "$out" || -n "$sudo_lines" ]] ||
      ! grep -Fxq -- "=> User '$shell_user' has non-interactive shell '$shell_path'." <<<"$err"; then
      echo "shell ($shell_user): rc=$rc out=$out err=$err sudo=$sudo_lines"
      return 1
    fi
  done <<'EOF'
nologinuser:/usr/bin/nologin
falseuser:/bin/false
EOF

  # 6. Positive control: a valid account previews switching to autologin with no sudo call.
  run_lm_ag alice --login-mode autologin --dry-run
  if [[ $rc -ne 0 || -n "$sudo_lines" ||
    "$out" != *"Login mode: autologin (dry run"* ||
    "$out" != *"TTY1 autologin: enable for alice ($dropins/lightxdm-autologin.conf)"* ||
    -e "$dropins/lightxdm-autologin.conf" ]]; then
    echo "positive control (alice): rc=$rc out=$out err=$err sudo=$sudo_lines"
    return 1
  fi
)
if output="$(login_mode_autologin_account_guards_case 2>&1)"; then
  pass "install.sh --login-mode autologin distinguishes getent lookup failures from missing accounts and keeps existing root, mismatch, and shell messages"
else
  fail "install.sh --login-mode autologin account guards (output=$output)"
fi

# Built-in desktop id lists stay in sync across builtin_de_ids, is_builtin_de_id, --help, prompt_de_selection, and lib/guided.sh,
# and no nine-id case arm or hand-typed valid-ids list remains outside lib/sessions.sh's helpers.
builtin_de_id_lists_case() (
  local builtin_raw="" is_builtin_raw="" help_out="" help_raw="" prompt_raw="" guided_raw=""
  local set_builtin="" set_is_builtin="" set_help="" set_prompt="" set_guided=""
  local line="" id="" bad_id="" stray_arms="" hand_valid_ids=""
  local msg_home="$TMP_DIR/builtin_de_id_lists_home" msg_out="" msg_rc=0
  local want_ids="valid ids: plasma gnome xfce lxqt lxde mate cinnamon budgie i3"
  local msg_case="" want_msg=""
  local -a msg_args=() lm_env=()

  normalize_id_set() {
    local words_lines="" sorted="" deduped=""
    words_lines="$(printf '%s\n' "$1" | awk '{ for (i = 1; i <= NF; i++) print $i }')"
    [[ -n "$words_lines" ]] || return 1
    sorted="$(printf '%s\n' "$words_lines" | LC_ALL=C sort)"
    deduped="$(printf '%s\n' "$sorted" | LC_ALL=C uniq)"
    [[ "$sorted" == "$deduped" ]] || return 1
    printf '%s\n' "$sorted"
  }

  # 1. builtin_de_ids (pure bash: works with empty PATH)
  builtin_raw="$(PATH="" builtin_de_ids)" || {
    echo "builtin_de_ids failed with empty PATH"
    return 1
  }
  if [[ "$builtin_raw" == *$'\n'* ]]; then
    echo "builtin_de_ids returned multiple lines: $builtin_raw"
    return 1
  fi
  set_builtin="$(normalize_id_set "$builtin_raw")" || {
    echo "builtin_de_ids returned empty or duplicate ids: [$builtin_raw]"
    return 1
  }

  # 2. is_builtin_de_id (case pattern + pure-bash runtime checks)
  is_builtin_raw="$(
    declare -f is_builtin_de_id | awk '
      /^[[:space:]]*case[[:space:]]/ { in_case = 1; next }
      /^[[:space:]]*esac([[:space:];]|$)/ { in_case = 0; next }
      in_case && /\)/ {
        line = $0
        sub(/\).*$/, "", line)
        sub(/^[[:space:]]*\(?[[:space:]]*/, "", line)
        n = split(line, parts, /\|/)
        for (i = 1; i <= n; i++) {
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[i])
          if (parts[i] != "") print parts[i]
        }
      }
    '
  )"
  set_is_builtin="$(normalize_id_set "$is_builtin_raw")" || {
    echo "could not parse is_builtin_de_id case arms: [$is_builtin_raw]"
    return 1
  }
  while IFS= read -r id; do
    if ! ( PATH="" is_builtin_de_id "$id" ); then
      echo "is_builtin_de_id rejected built-in id: $id"
      return 1
    fi
  done <<<"$set_builtin"
  for bad_id in "" bogus sway plasma-custom PLASMA "plasma "; do
    if ( PATH="" is_builtin_de_id "$bad_id" ); then
      echo "is_builtin_de_id accepted non-built-in id: [$bad_id]"
      return 1
    fi
  done

  # 3. install.sh --help --de list (also defines builtin_de_ids' output order)
  help_out="$(bash "$REPO_ROOT/install.sh" --help)" || {
    echo "install.sh --help failed"
    return 1
  }
  while IFS= read -r line; do
    if [[ "$line" =~ ^[[:space:]]*--de[[:space:]]+\<id\>[[:space:]]+configure\ this\ desktop:\ ([^,]+), ]]; then
      help_raw="${BASH_REMATCH[1]}"
      break
    fi
  done <<<"$help_out"
  set_help="$(normalize_id_set "$help_raw")" || {
    echo "could not parse --help --de list: [$help_raw]"
    return 1
  }
  if [[ "$builtin_raw" != "$help_raw" ]]; then
    echo "builtin_de_ids order [$builtin_raw] differs from --help --de [$help_raw]"
    return 1
  fi

  # 4. prompt_de_selection (lib/desktops.sh)
  prompt_raw="$(
    # shellcheck disable=SC2329  # invoked indirectly by prompt_de_selection
    select_de_from_menu() {
      shift
      printf '%s\n' "$@"
    }
    prompt_de_selection 2>/dev/null
  )" || {
    echo "prompt_de_selection failed"
    return 1
  }
  set_prompt="$(normalize_id_set "$prompt_raw")" || {
    echo "prompt_de_selection returned empty or duplicate ids: [$prompt_raw]"
    return 1
  }

  # 5. lib/guided.sh builtin_ids array
  guided_raw="$(
    awk '
      /^[[:space:]]*local[[:space:]]+-a[[:space:]]+builtin_ids=\(/ {
        line = $0
        sub(/^.*builtin_ids=\(/, "", line)
        while (index(line, ")") == 0 && (getline next_line) > 0) {
          line = line " " next_line
        }
        sub(/\).*$/, "", line)
        print line
        found = 1
        exit
      }
      END { exit (found ? 0 : 1) }
    ' "$REPO_ROOT/lib/guided.sh"
  )" || {
    echo "could not parse builtin_ids from lib/guided.sh"
    return 1
  }
  set_guided="$(normalize_id_set "$guided_raw")" || {
    echo "lib/guided.sh builtin_ids empty or duplicate: [$guided_raw]"
    return 1
  }

  if ! [[ "$set_is_builtin" == "$set_builtin" && "$set_help" == "$set_builtin" &&
    "$set_prompt" == "$set_builtin" && "$set_guided" == "$set_builtin" ]]; then
    printf 'built-in desktop id set mismatch:\n  builtin_de_ids: %s\n  is_builtin_de_id: %s\n  --help --de: %s\n  prompt_de_selection: %s\n  lib/guided.sh: %s\n' \
      "${set_builtin//$'\n'/ }" "${set_is_builtin//$'\n'/ }" "${set_help//$'\n'/ }" \
      "${set_prompt//$'\n'/ }" "${set_guided//$'\n'/ }"
    return 1
  fi

  # 6. No nine-id case arm remains outside is_builtin_de_id in production scripts
  stray_arms="$(
    awk -v ids="$builtin_raw" '
      BEGIN {
        n_ids = split(ids, id_list, /[[:space:]]+/)
        for (i = 1; i <= n_ids; i++) {
          if (id_list[i] != "") want[id_list[i]] = 1
        }
        want_count = 0
        for (k in want) want_count++
        seen_helper = 0
      }
      FNR == 1 {
        in_fn = ""
        pending = ""
        pending_line = 0
      }
      {
        raw = $0
        if (raw ~ /^[[:space:]]*#/) next
        if (pending == "" && raw ~ /^[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\(\)[[:space:]]*[\{\(]/) {
          in_fn = raw
          sub(/[[:space:]]*\(\).*$/, "", in_fn)
        }
        if (pending == "") pending_line = FNR
        combined = (pending != "" ? pending " " raw : raw)
        trimmed = combined
        sub(/[[:space:]]+$/, "", trimmed)
        if (trimmed ~ /\\$/) {
          sub(/\\$/, "", trimmed)
          pending = trimmed
          next
        }
        if (trimmed ~ /\|$/) {
          pending = trimmed
          next
        }
        pending = ""
        if (combined ~ /\|/ && combined ~ /\)/) {
          pat = combined
          sub(/\).*$/, "", pat)
          sub(/^[[:space:]]*case[[:space:]][^;]*[[:space:]]in[[:space:]]+/, "", pat)
          sub(/^[[:space:]]*\(?[[:space:]]*/, "", pat)
          n_alt = split(pat, alts, /\|/)
          delete seen
          matched = 0
          for (i = 1; i <= n_alt; i++) {
            a = alts[i]
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", a)
            if ((a in want) && !(a in seen)) {
              seen[a] = 1
              matched++
            }
          }
          if (matched == want_count && want_count > 0) {
            if ((FILENAME == "lib/sessions.sh" || FILENAME ~ /\/lib\/sessions\.sh$/) && in_fn == "is_builtin_de_id") {
              seen_helper++
            } else {
              printf "%s:%d:%s\n", FILENAME, pending_line, combined
            }
          }
        }
        if (raw ~ /^[\}\)]/) {
          in_fn = ""
        }
      }
      END {
        if (seen_helper != 1) {
          printf "expected 1 built-in case arm in is_builtin_de_id, found %d\n", seen_helper
        }
      }
    ' "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$REPO_ROOT"/lib/*.sh
  )"
  if [[ -n "$stray_arms" ]]; then
    echo "built-in desktop id case arm(s) outside is_builtin_de_id:"
    printf '%s\n' "$stray_arms"
    return 1
  fi

  # 7. No hand-typed "valid ids: ..." list remains in production scripts, and every user-visible
  #    valid-ids and built-in template message stays byte-identical.
  hand_valid_ids="$(grep -Fn -- "valid ids: $builtin_raw" \
    "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" "$REPO_ROOT"/lib/*.sh || true)"
  if [[ -n "$hand_valid_ids" ]]; then
    echo "hand-typed valid ids message(s) remain:"
    printf '%s\n' "$hand_valid_ids"
    return 1
  fi

  rm -rf -- "$msg_home"
  mkdir -p "$msg_home" "$msg_home/owner" || return 1
  chmod 755 -- "$msg_home/owner" || return 1
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$msg_home/owner/owner-uid" || return 1
  chmod 644 -- "$msg_home/owner/owner-uid" || return 1
  lm_env=(HOME="$msg_home" MACHINE_OWNER_FILE="$msg_home/owner/owner-uid")
  if [[ $EUID -eq 0 ]]; then
    lm_env+=(SUDO_UID=1000 SUDO_USER=testuser)
  fi
  for msg_case in missing-de list-no-de list-bad-de bad-de login-mode-bad-de from-session-builtin; do
    case "$msg_case" in
      missing-de)
        msg_args=(--de)
        want_msg="=> Missing argument for --de ($want_ids)"
        ;;
      list-no-de)
        msg_args=(--list-packages)
        want_msg="=> --list-packages requires --de <id> ($want_ids)"
        ;;
      list-bad-de)
        msg_args=(--list-packages --de bogus)
        want_msg="=> Unsupported desktop environment: bogus; --list-packages requires a built-in desktop id ($want_ids)"
        ;;
      bad-de)
        msg_args=(--de bogus)
        want_msg="=> Unsupported desktop environment: bogus ($want_ids)"
        ;;
      login-mode-bad-de)
        msg_args=(--login-mode password --dry-run --de BAD)
        want_msg="=> Unsupported desktop environment: BAD ($want_ids)"
        ;;
      from-session-builtin)
        msg_args=(--init-template --from-session "$msg_home/fake.desktop" --de plasma)
        want_msg="=> --from-session is only for custom ids; plasma has a built-in template."
        ;;
    esac
    msg_rc=0
    msg_out="$(env "${lm_env[@]}" bash "$REPO_ROOT/install.sh" "${msg_args[@]}" 2>&1)" || msg_rc=$?
    if [[ $msg_rc -ne 1 ]] || ! grep -Fxq -- "$want_msg" <<<"$msg_out"; then
      echo "$msg_case: rc=$msg_rc expected line [$want_msg], got [$msg_out]"
      return 1
    fi
  done

  msg_rc=0
  msg_out="$(HOME="$msg_home" init_xinitrc_template plasma 0 "$msg_home/fake.desktop" 2>&1)" || msg_rc=$?
  want_msg="=> --from-session is only for custom ids; plasma has a built-in template."
  if [[ $msg_rc -ne 1 || "$msg_out" != "$want_msg" ]]; then
    echo "init_xinitrc_template built-in: rc=$msg_rc expected [$want_msg], got [$msg_out]"
    return 1
  fi

  msg_rc=0
  msg_out="$(HOME="$msg_home" prepare_install_session "$msg_home/fake.desktop" plasma 1 2>&1)" || msg_rc=$?
  want_msg="=> --install-session is only for custom ids; plasma has a built-in template."
  if [[ $msg_rc -ne 1 || "$msg_out" != "$want_msg" ]]; then
    echo "prepare_install_session built-in: rc=$msg_rc expected [$want_msg], got [$msg_out]"
    return 1
  fi
)
if output="$(builtin_de_id_lists_case 2>&1)"; then
  pass "built-in desktop id lists stay in sync across helpers, --help, menus, and messages without duplicate case arms"
else
  fail "built-in desktop id lists consistency (output=$output)"
fi
