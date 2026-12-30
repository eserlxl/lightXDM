#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Bash, zsh, and fish completion cases for lightxdm-* commands.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# Bash completion for lightxdm-* commands derived from --help text.
comp_dir="$TMP_DIR/bash_completions"
rm -rf "$comp_dir"
mkdir -p "$comp_dir/home" "$comp_dir/bin" "$comp_dir/mut_bin" "$comp_dir/cwd" \
  "$comp_dir/sess/usr/share/xsessions" "$comp_dir/sess/usr/share/wayland-sessions"
comp_sudo_log="$comp_dir/sudo.log"
comp_help_log="$comp_dir/help.log"
: >"$comp_sudo_log"
: >"$comp_help_log"

cat >"$comp_dir/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"$COMP_SUDO_LOG"
exit 99
EOF
chmod +x "$comp_dir/bin/sudo"

cat >"$comp_dir/mut_bin/lightxdm-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$COMP_HELP_LOG"
case "${COMP_MUTATE_MODE:-}" in
  drop)
    "$COMP_REAL_BIN/lightxdm-install" "$@" | grep -v '^  --setup-gpg '
    ;;
  add)
    "$COMP_REAL_BIN/lightxdm-install" "$@"
    printf '  --synthetic-flag <alpha|beta>  synthetic help-only option\n'
    ;;
  delist)
    "$COMP_REAL_BIN/lightxdm-install" "$@" | sed 's/configure this desktop: plasma gnome xfce lxqt lxde mate cinnamon budgie i3,/configure this desktop: plasma newde,/'
    ;;
  *)
    exec "$COMP_REAL_BIN/lightxdm-install" "$@"
    ;;
esac
EOF
chmod +x "$comp_dir/mut_bin/lightxdm-install"

# (a) Every --opt) label in parse_install_args except deprecated --no-polkit-rule is offered for
# lightxdm-install --<TAB>, plus prefix/value completion, once-per-shell caching, and --help mutation/addition.
mapfile -t comp_expected_install_opts < <(
  install_option_specs | sed -nE '/^--no-polkit-rule$/d; s/^(--[^ ]+).*/\1/p'
)

comp_a_report=""
if [[ ${#comp_expected_install_opts[@]} -lt 30 ]]; then
  comp_a_report+=" [extracted only ${#comp_expected_install_opts[@]} options from parse_install_args]"
fi

set +e
comp_install_all="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_install_all_rc=$?
comp_install_gpg="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --setup-g)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  printf 'PREFIX:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --setup-gpg "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'VALUES:%s\n' "${COMPREPLY[*]}"
)"
comp_install_gpg_rc=$?
set -e

if [[ $comp_install_all_rc -ne 0 ]]; then
  comp_a_report+=" [all opts rc=$comp_install_all_rc]"
else
  mapfile -t comp_got_install_opts <<<"$comp_install_all"
  for comp_opt in "${comp_expected_install_opts[@]}"; do
    if ! grep -Fxq -- "$comp_opt" <<<"$comp_install_all"; then
      comp_a_report+=" [missing $comp_opt]"
    fi
  done
  if grep -Fxq -- "--no-polkit-rule" <<<"$comp_install_all"; then
    comp_a_report+=" [unexpected deprecated --no-polkit-rule]"
  fi
  if [[ ${#comp_got_install_opts[@]} -ne ${#comp_expected_install_opts[@]} ]]; then
    comp_a_report+=" [count mismatch: got ${#comp_got_install_opts[@]}, expected ${#comp_expected_install_opts[@]}]"
  fi
fi

if [[ $comp_install_gpg_rc -ne 0 ||
  "$comp_install_gpg" != $'PREFIX:--setup-gpg\nVALUES:gnome kwallet auto remove' ]]; then
  comp_a_report+=" [--setup-g/--setup-gpg: rc=$comp_install_gpg_rc, out=$comp_install_gpg]"
fi

# Caching check: two completions in one shell run --help only once.
: >"$comp_help_log"
set +e
comp_cache_out="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" \
    PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  COMP_WORDS=(lightxdm-install --setup-g)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  printf '%s\n' "${COMPREPLY[*]}"
)"
comp_cache_rc=$?
set -e
if [[ $comp_cache_rc -ne 0 || "$comp_cache_out" != "--setup-gpg" || "$(<"$comp_help_log")" != "--help" ]]; then
  comp_a_report+=" [cache check: rc=$comp_cache_rc, out=$comp_cache_out, log=$(tr '\n' ';' <"$comp_help_log")]"
fi

# Mutation check: removing one option line from --help drops it from completion.
: >"$comp_help_log"
set +e
comp_drop_out="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=drop \
    PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_drop_rc=$?
set -e
if [[ $comp_drop_rc -ne 0 ]] || grep -Fxq -- "--setup-gpg" <<<"$comp_drop_out" ||
  ! grep -Fxq -- "--setup-shell" <<<"$comp_drop_out"; then
  comp_a_report+=" [mutation drop --setup-gpg: rc=$comp_drop_rc]"
fi

# Addition check: a new option line added to --help appears with its <a|b> values without editing completion.
: >"$comp_help_log"
set +e
comp_add_out="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=add \
    PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --synt)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  printf 'OPT:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --synthetic-flag "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'VAL:%s\n' "${COMPREPLY[*]}"
)"
comp_add_rc=$?
set -e
if [[ $comp_add_rc -ne 0 || "$comp_add_out" != $'OPT:--synthetic-flag\nVAL:alpha beta' ]]; then
  comp_a_report+=" [mutation add option: rc=$comp_add_rc, out=$comp_add_out]"
fi

if [[ -s "$comp_sudo_log" || -n "$(ls -A "$comp_dir/home")" ]]; then
  comp_a_report+=" [side effect: sudo=$(<"$comp_sudo_log"), home=$(ls -A "$comp_dir/home")]"
fi

if [[ -z "$comp_a_report" ]]; then
  pass "bash completion for lightxdm-install covers all ${#comp_expected_install_opts[@]} parse_install_args options, caches --help, and tracks --help changes without sudo"
else
  fail "bash completion lightxdm-install options:$comp_a_report"
fi

# (b) --setup-shell, --login-mode, --autostart-delay, --session-journal, --de (built-ins + custom templates),
# and --install-session/--from-session <TAB>.
mkdir -p "$comp_dir/home/.config/lightxdm"
: >"$comp_dir/home/.config/lightxdm/.xinitrc-myx11"
: >"$comp_dir/home/.config/lightxdm/.wayland-session-mywl"
: >"$comp_dir/home/.config/lightxdm/.xinitrc-xfce"
: >"$comp_dir/home/.config/lightxdm/.xinitrc-xfce.broken"
: >"$comp_dir/sess/usr/share/xsessions/openbox.desktop"
: >"$comp_dir/sess/usr/share/wayland-sessions/sway.desktop"
: >"$comp_dir/cwd/local-wm.desktop"
: >"$comp_dir/cwd/notes.txt"
mkdir -p "$comp_dir/cwd/sub"
: >"$comp_dir/cwd/sub/nested-wm.desktop"
mkdir -p "$comp_dir/esc"
: >"$comp_dir/esc/My Wm.desktop"
: >"$comp_dir/esc/My Other.desktop"
: >"$comp_dir/esc/It's (1).desktop"
: >"$comp_dir/esc/A\\B.desktop"

comp_b_report=""
set +e
comp_b_out="$(
  cd "$comp_dir/cwd" || exit 1
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --setup-shell "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'SHELL:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --login-mode "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'LOGIN:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --autostart-delay "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'DELAY:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --crash-window "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'CWIN:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --session-journal "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'JOURNAL:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --disk-password "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'DISKPW:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --de "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'DE:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'SESS:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --install-session sub/ne)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'SESS_SUB:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --from-session sw)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf 'FROM:%s\n' "${COMPREPLY[*]}"
  # An opening quote stays in COMP_WORDS; bash passes the word without it as the second argument.
  COMP_WORDS=(lightxdm-install --from-session '"sw')
  _lightxdm_complete lightxdm-install sw --from-session
  printf 'QUOTED:%s' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --de "'pl")
  _lightxdm_complete lightxdm-install pl --de
  printf '|%s' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install --autostart-delay '"')
  _lightxdm_complete lightxdm-install "" --autostart-delay
  printf '|%s' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install '"--setup-g')
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install --setup-g lightxdm-install
  printf '|%s' "${COMPREPLY[*]}"
  # After = bash passes an empty word, and the = is the word in COMP_WORDS: --de=<TAB> offers nothing.
  COMP_WORDS=(lightxdm-install --de "=")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install "" --de
  printf '|%s\n' "${COMPREPLY[*]}"
  # Without an opening quote readline writes the backslashes itself, and COMP_WORDS and $2 both keep them;
  # after a single quote a backslash is part of the name.
  for comp_word in 'My\ W' 'My\ ' "It\\'s\\ \\(" 'A\\B' "'A\\B."; do
    COMP_WORDS=(lightxdm-install --install-session "$comp_word")
    (XSESSIONS_DIR="$comp_dir/esc"
      _lightxdm_complete lightxdm-install "${comp_word#\'}" --install-session
      printf 'ESCAPED:%s\n' "$(IFS='|'; printf '%s' "${COMPREPLY[*]}")")
  done
  # compopt works only inside a real completion: this stand-in prints what it is asked for.
  # shellcheck disable=SC2317,SC2329  # _lightxdm_complete calls it
  compopt() { printf '%s' "$*"; }
  COMP_WORDS=(lightxdm-install --install-session "")
  printf 'COMPOPT:%s' "$(_lightxdm_complete lightxdm-install)"
  COMP_WORDS=(lightxdm-install --from-session lo)
  printf '|%s' "$(_lightxdm_complete lightxdm-install)"
  COMP_WORDS=(lightxdm-install --de "")
  printf '|%s\n' "$(_lightxdm_complete lightxdm-install)"
)"
comp_b_rc=$?
set -e

comp_b_shell=""
comp_b_login=""
comp_b_delay=""
comp_b_cwin=""
comp_b_journal=""
comp_b_diskpw=""
comp_b_de=""
comp_b_sess=""
comp_b_sess_sub=""
comp_b_from=""
comp_b_quoted=""
comp_b_escaped=""
comp_b_compopt=""
while IFS= read -r comp_b_line; do
  case "$comp_b_line" in
    SHELL:*) comp_b_shell="${comp_b_line#SHELL:}" ;;
    LOGIN:*) comp_b_login="${comp_b_line#LOGIN:}" ;;
    DELAY:*) comp_b_delay="${comp_b_line#DELAY:}" ;;
    CWIN:*) comp_b_cwin="${comp_b_line#CWIN:}" ;;
    JOURNAL:*) comp_b_journal="${comp_b_line#JOURNAL:}" ;;
    DISKPW:*) comp_b_diskpw="${comp_b_line#DISKPW:}" ;;
    DE:*) comp_b_de="${comp_b_line#DE:}" ;;
    SESS:*) comp_b_sess="${comp_b_line#SESS:}" ;;
    SESS_SUB:*) comp_b_sess_sub="${comp_b_line#SESS_SUB:}" ;;
    FROM:*) comp_b_from="${comp_b_line#FROM:}" ;;
    QUOTED:*) comp_b_quoted="${comp_b_line#QUOTED:}" ;;
    ESCAPED:*) comp_b_escaped+="${comp_b_line#ESCAPED:};" ;;
    COMPOPT:*) comp_b_compopt="${comp_b_line#COMPOPT:}" ;;
  esac
done <<<"$comp_b_out"

if [[ $comp_b_rc -ne 0 ]]; then
  comp_b_report+=" [rc=$comp_b_rc]"
fi
if [[ "$comp_b_shell" != "zsh fish auto none remove" ]]; then
  comp_b_report+=" [--setup-shell got '$comp_b_shell', expected 'zsh fish auto none remove']"
fi
if [[ "$comp_b_login" != "password preset-user autologin" ]]; then
  comp_b_report+=" [--login-mode got '$comp_b_login', expected 'password preset-user autologin']"
fi
if [[ "$comp_b_delay" != "off" ]]; then
  comp_b_report+=" [--autostart-delay got '$comp_b_delay', expected 'off']"
fi
if [[ "$comp_b_cwin" != "default" ]]; then
  comp_b_report+=" [--crash-window got '$comp_b_cwin', expected 'default']"
fi
if [[ "$comp_b_journal" != "on off" ]]; then
  comp_b_report+=" [--session-journal got '$comp_b_journal', expected 'on off']"
fi
if [[ "$comp_b_diskpw" != "on off" ]]; then
  comp_b_report+=" [--disk-password got '$comp_b_diskpw', expected 'on off']"
fi
for comp_de in plasma gnome xfce lxqt lxde mate cinnamon budgie i3 myx11 mywl; do
  if [[ " $comp_b_de " != *" $comp_de "* ]]; then
    comp_b_report+=" [--de missing '$comp_de' in '$comp_b_de']"
  fi
done
if [[ " $comp_b_de " == *" xfce.broken "* ]]; then
  comp_b_report+=" [--de offered broken backup in '$comp_b_de']"
fi
comp_xfce_count=0
for comp_de in $comp_b_de; do
  [[ "$comp_de" == "xfce" ]] && comp_xfce_count=$((comp_xfce_count + 1))
done
if [[ $comp_xfce_count -ne 1 ]]; then
  comp_b_report+=" [--de xfce count=$comp_xfce_count in '$comp_b_de']"
fi
for comp_sess in sub local-wm.desktop openbox.desktop sway.desktop; do
  if [[ " $comp_b_sess " != *" $comp_sess "* ]]; then
    comp_b_report+=" [--install-session missing '$comp_sess' in '$comp_b_sess']"
  fi
done
if [[ " $comp_b_sess " == *" notes.txt "* ]]; then
  comp_b_report+=" [--install-session offered notes.txt in '$comp_b_sess']"
fi
if [[ "$comp_b_sess_sub" != "sub/nested-wm.desktop" ]]; then
  comp_b_report+=" [--install-session sub/ne got '$comp_b_sess_sub', expected 'sub/nested-wm.desktop']"
fi
if [[ "$comp_b_from" != "sway.desktop" ]]; then
  comp_b_report+=" [--from-session sw got '$comp_b_from', expected 'sway.desktop']"
fi
if [[ "$comp_b_quoted" != "sway.desktop|plasma|off|--setup-gpg|" ]]; then
  comp_b_report+=" [words with an opening quote, then --de= got '$comp_b_quoted', expected 'sway.desktop|plasma|off|--setup-gpg|']"
fi
comp_b_want="My Wm.desktop;My Other.desktop|My Wm.desktop;It's (1).desktop;A\\B.desktop;A\\B.desktop;"
if [[ "$comp_b_escaped" != "$comp_b_want" ]]; then
  comp_b_report+=" [session names after a backslash got '$comp_b_escaped', expected '$comp_b_want']"
fi
# Without it bash adds a space after a folder and leaves a space in a name without a backslash.
if [[ "$comp_b_compopt" != "-o filenames|-o filenames|" ]]; then
  comp_b_report+=" [compopt for --install-session|--from-session|--de got '$comp_b_compopt', expected '-o filenames|-o filenames|']"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_b_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_b_report" ]]; then
  pass "bash completion completes --setup-shell, --login-mode, --autostart-delay (off only), --session-journal, --de (built-ins + custom ids), and --install-session/--from-session"
else
  fail "bash completion option values:$comp_b_report"
fi

# Built-in --de completion reads the desktop list from --help rather than the fallback list.
: >"$comp_help_log"
comp_delist_report=""
set +e
comp_delist_out="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=delist \
    PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --de "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  printf '%s\n' "${COMPREPLY[*]}"
)"
comp_delist_rc=$?
set -e
if [[ $comp_delist_rc -ne 0 ]]; then
  comp_delist_report+=" [rc=$comp_delist_rc]"
fi
for comp_de in plasma newde myx11 mywl; do
  if [[ " $comp_delist_out " != *" $comp_de "* ]]; then
    comp_delist_report+=" [missing '$comp_de' in '$comp_delist_out']"
  fi
done
for comp_de in budgie gnome; do
  if [[ " $comp_delist_out " == *" $comp_de "* ]]; then
    comp_delist_report+=" [unexpected '$comp_de' in '$comp_delist_out']"
  fi
done
if [[ -s "$comp_sudo_log" ]]; then
  comp_delist_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi
if [[ -z "$comp_delist_report" ]]; then
  pass "bash completion --de reads built-in desktop ids from --help alongside custom templates"
else
  fail "bash completion --de --help mutation:$comp_delist_report"
fi

# User session directories for --install-session/--from-session (shared fixtures + helper for bash, fish, and zsh).
comp_usess_dir="$comp_dir/user_sess"
rm -rf "$comp_usess_dir"
mkdir -p \
  "$comp_usess_dir/home/.local/share/xsessions" \
  "$comp_usess_dir/home/.local/share/wayland-sessions" \
  "$comp_usess_dir/xdg/xsessions" \
  "$comp_usess_dir/xdg/wayland-sessions" \
  "$comp_usess_dir/custom_wl" \
  "$comp_usess_dir/cwd/rel_xdg/xsessions" \
  "$comp_usess_dir/cwd/rel_xdg/wayland-sessions" \
  "$comp_usess_dir/noaccess"
: >"$comp_usess_dir/home/.local/share/xsessions/home-x11-only.desktop"
: >"$comp_usess_dir/home/.local/share/wayland-sessions/home-wl-only.desktop"
: >"$comp_usess_dir/xdg/xsessions/xdg-x11-only.desktop"
: >"$comp_usess_dir/xdg/xsessions/.hidden-user.desktop"
: >"$comp_usess_dir/xdg/wayland-sessions/xdg-wl-only.desktop"
: >"$comp_usess_dir/custom_wl/custom-user-wl.desktop"
: >"$comp_usess_dir/cwd/rel_xdg/xsessions/rel-xdg-ignored.desktop"
: >"$comp_usess_dir/cwd/rel_xdg/wayland-sessions/rel-xdg-wl-ignored.desktop"
: >"$comp_usess_dir/noaccess/secret-user.desktop"
comp_usess_home_before="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"

comp_check_user_session_sections() {
  local rc="$1" raw_out="$2" report="" sec="" line word
  local sec_xdg_inst="" sec_xdg_from="" sec_root="" sec_root_from=""
  local sec_wl_root="" sec_wl_from="" sec_wl_alone="" sec_rel_xdg="" sec_dedup=""
  if [[ "$rc" -ne 0 ]]; then
    printf ' [rc=%s]' "$rc"
    return 0
  fi
  while IFS= read -r line; do
    case "$line" in
      ===XDG_INST=== | ===XDG_FROM=== | ===ROOT=== | ===ROOT_FROM=== | \
        ===USER_WL_ROOT=== | ===USER_WL_FROM=== | ===USER_WL_ALONE=== | \
        ===REL_XDG=== | ===DEDUP===)
        sec="$line"
        continue
        ;;
    esac
    word="${line%%$'\t'*}"
    [[ -n "$word" ]] || continue
    case "$sec" in
      ===XDG_INST===) sec_xdg_inst+="${sec_xdg_inst:+$'\n'}$word" ;;
      ===XDG_FROM===) sec_xdg_from+="${sec_xdg_from:+$'\n'}$word" ;;
      ===ROOT===) sec_root+="${sec_root:+$'\n'}$word" ;;
      ===ROOT_FROM===) sec_root_from+="${sec_root_from:+$'\n'}$word" ;;
      ===USER_WL_ROOT===) sec_wl_root+="${sec_wl_root:+$'\n'}$word" ;;
      ===USER_WL_FROM===) sec_wl_from+="${sec_wl_from:+$'\n'}$word" ;;
      ===USER_WL_ALONE===) sec_wl_alone+="${sec_wl_alone:+$'\n'}$word" ;;
      ===REL_XDG===) sec_rel_xdg+="${sec_rel_xdg:+$'\n'}$word" ;;
      ===DEDUP===) sec_dedup+="${sec_dedup:+$'\n'}$word" ;;
    esac
  done <<<"$raw_out"

  local entry cnt
  for entry in xdg-x11-only.desktop xdg-wl-only.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_xdg_inst" || report+=" [xdg --install-session missing $entry]"
    grep -Fxq -- "$entry" <<<"$sec_xdg_from" || report+=" [xdg --from-session missing $entry]"
  done
  for entry in .hidden-user.desktop home-x11-only.desktop home-wl-only.desktop; do
    if grep -Fxq -- "$entry" <<<"$sec_xdg_inst"; then
      report+=" [xdg --install-session unexpected $entry]"
    fi
    if grep -Fxq -- "$entry" <<<"$sec_xdg_from"; then
      report+=" [xdg --from-session unexpected $entry]"
    fi
  done

  for entry in openbox.desktop sway.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_root" || report+=" [SESSION_ROOT --install-session missing $entry]"
    grep -Fxq -- "$entry" <<<"$sec_root_from" || report+=" [SESSION_ROOT --from-session missing $entry]"
  done
  for entry in xdg-x11-only.desktop xdg-wl-only.desktop home-x11-only.desktop home-wl-only.desktop; do
    if grep -Fxq -- "$entry" <<<"$sec_root"; then
      report+=" [SESSION_ROOT --install-session unexpected $entry]"
    fi
    if grep -Fxq -- "$entry" <<<"$sec_root_from"; then
      report+=" [SESSION_ROOT --from-session unexpected $entry]"
    fi
  done

  for entry in custom-user-wl.desktop openbox.desktop sway.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_wl_root" || report+=" [USER_WAYLAND_SESSIONS_DIR+root --install-session missing $entry]"
    grep -Fxq -- "$entry" <<<"$sec_wl_from" || report+=" [USER_WAYLAND_SESSIONS_DIR+root --from-session missing $entry]"
  done
  for entry in xdg-x11-only.desktop xdg-wl-only.desktop; do
    if grep -Fxq -- "$entry" <<<"$sec_wl_root"; then
      report+=" [USER_WAYLAND_SESSIONS_DIR+root --install-session unexpected $entry]"
    fi
    if grep -Fxq -- "$entry" <<<"$sec_wl_from"; then
      report+=" [USER_WAYLAND_SESSIONS_DIR+root --from-session unexpected $entry]"
    fi
  done

  for entry in custom-user-wl.desktop xdg-x11-only.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_wl_alone" || report+=" [USER_WAYLAND_SESSIONS_DIR alone missing $entry]"
  done
  if grep -Fxq -- "xdg-wl-only.desktop" <<<"$sec_wl_alone"; then
    report+=" [USER_WAYLAND_SESSIONS_DIR alone unexpected xdg-wl-only.desktop]"
  fi

  for entry in home-x11-only.desktop home-wl-only.desktop; do
    grep -Fxq -- "$entry" <<<"$sec_rel_xdg" || report+=" [relative XDG_DATA_HOME missing HOME fallback $entry]"
  done
  for entry in rel-xdg-ignored.desktop rel-xdg-wl-ignored.desktop; do
    if grep -Fxq -- "$entry" <<<"$sec_rel_xdg"; then
      report+=" [relative XDG_DATA_HOME offered $entry]"
    fi
  done

  for entry in openbox.desktop sway.desktop; do
    cnt="$(grep -Fxc -- "$entry" <<<"$sec_dedup" || true)"
    if [[ "$cnt" != "1" ]]; then
      report+=" [dedup $entry count=$cnt]"
    fi
  done

  printf '%s' "$report"
}

set +e
comp_b_user_out="$(
  cd "$comp_usess_dir/cwd" || exit 1
  export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  unset SESSION_ROOT XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  export XDG_DATA_HOME="$comp_usess_dir/xdg"
  printf '===XDG_INST===\n'
  shopt -s dotglob
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  shopt -u dotglob
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  printf '===XDG_FROM===\n'
  COMP_WORDS=(lightxdm-install --from-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  export SESSION_ROOT="$comp_dir/sess"
  printf '===ROOT===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  printf '===ROOT_FROM===\n'
  COMP_WORDS=(lightxdm-install --from-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  export USER_WAYLAND_SESSIONS_DIR="$comp_usess_dir/custom_wl"
  printf '===USER_WL_ROOT===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  printf '===USER_WL_FROM===\n'
  COMP_WORDS=(lightxdm-install --from-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  unset SESSION_ROOT
  printf '===USER_WL_ALONE===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  unset USER_WAYLAND_SESSIONS_DIR
  export XDG_DATA_HOME="rel_xdg"
  printf '===REL_XDG===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  unset XDG_DATA_HOME
  export XSESSIONS_DIR="$comp_dir/sess/usr/share/xsessions//" \
    USER_XSESSIONS_DIR="$comp_dir/sess/usr/share/xsessions" \
    WAYLAND_SESSIONS_DIR="$comp_dir/sess/usr/share/wayland-sessions" \
    USER_WAYLAND_SESSIONS_DIR="$comp_dir/sess/usr/share/wayland-sessions/"
  printf '===DEDUP===\n'
  COMP_WORDS=(lightxdm-install --install-session "")
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_b_user_rc=$?
set -e
comp_b_user_report="$(comp_check_user_session_sections "$comp_b_user_rc" "$comp_b_user_out")"

if [[ $EUID -ne 0 ]]; then
  chmod 000 "$comp_usess_dir/noaccess"
  set +e
  comp_b_noacc_out="$(
    cd "$comp_usess_dir/cwd" || exit 1
    export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess" \
      USER_XSESSIONS_DIR="$comp_usess_dir/noaccess"
    unset XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --install-session "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
  )" 2>"$comp_usess_dir/noacc.err"
  comp_b_noacc_rc=$?
  set -e
  chmod 755 "$comp_usess_dir/noaccess"
  if [[ $comp_b_noacc_rc -ne 0 || -s "$comp_usess_dir/noacc.err" ]] ||
    grep -Fxq -- "secret-user.desktop" <<<"$comp_b_noacc_out"; then
    comp_b_user_report+=" [unreadable user dir: rc=$comp_b_noacc_rc err=$(<"$comp_usess_dir/noacc.err")]"
  fi
fi

comp_usess_home_after="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"
if [[ "$comp_usess_home_after" != "$comp_usess_home_before" ]]; then
  comp_b_user_report+=" [HOME modified during bash completion]"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_b_user_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_b_user_report" ]]; then
  pass "bash completion for --install-session/--from-session scans user session dirs by XDG_DATA_HOME, HOME, and USER_* rules without sudo or HOME writes"
else
  fail "bash completion user session dirs:$comp_b_user_report"
fi

# Compare bash --install-session/--from-session completion with install.sh --list-sessions --json
# across the same six user-dir environments.
comp_usess_cmp_dir="$comp_dir/user_sess_cmp"
rm -rf "$comp_usess_cmp_dir"
mkdir -p "$comp_usess_cmp_dir"
comp_usess_cmp_report=""
set +e
(
  cd "$comp_usess_dir/cwd" || exit 1
  export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  unset SESSION_ROOT XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"

  comp_usess_cmp_collect() {
    local env_name="$1" item comp_rc=0 list_rc=0
    COMPREPLY=()
    COMP_WORDS=(lightxdm-install --install-session "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install || comp_rc=$?
    if (( ${#COMPREPLY[@]} > 0 )); then
      for item in "${COMPREPLY[@]}"; do
        if [[ "$item" == *.desktop ]]; then
          printf '%s\n' "$item"
        fi
      done
    fi >"$comp_usess_cmp_dir/$env_name.comp"
    bash "$REPO_ROOT/install.sh" --list-sessions --json </dev/null \
      >"$comp_usess_cmp_dir/$env_name.json" 2>"$comp_usess_cmp_dir/$env_name.err" || list_rc=$?
    printf '%d %d\n' "$comp_rc" "$list_rc" >"$comp_usess_cmp_dir/$env_name.rc"
  }

  export XDG_DATA_HOME="$comp_usess_dir/xdg"
  comp_usess_cmp_collect xdg
  export SESSION_ROOT="$comp_dir/sess"
  comp_usess_cmp_collect root
  export USER_WAYLAND_SESSIONS_DIR="$comp_usess_dir/custom_wl"
  comp_usess_cmp_collect user_wl_root
  unset SESSION_ROOT
  comp_usess_cmp_collect user_wl_alone
  unset USER_WAYLAND_SESSIONS_DIR
  export XDG_DATA_HOME="rel_xdg"
  comp_usess_cmp_collect rel_xdg
  unset XDG_DATA_HOME
  export XSESSIONS_DIR="$comp_dir/sess/usr/share/xsessions//" \
    USER_XSESSIONS_DIR="$comp_dir/sess/usr/share/xsessions" \
    WAYLAND_SESSIONS_DIR="$comp_dir/sess/usr/share/wayland-sessions" \
    USER_WAYLAND_SESSIONS_DIR="$comp_dir/sess/usr/share/wayland-sessions/"
  comp_usess_cmp_collect dedup
) 2>"$comp_usess_cmp_dir/subshell.err"
comp_usess_cmp_rc=$?
set -e

if [[ $comp_usess_cmp_rc -ne 0 || -s "$comp_usess_cmp_dir/subshell.err" ]]; then
  comp_usess_cmp_report+=" [collect: rc=$comp_usess_cmp_rc err=$(<"$comp_usess_cmp_dir/subshell.err")]"
else
  set +e
  comp_usess_cmp_py_out="$(
    PYTHONDONTWRITEBYTECODE=1 python3 -B - "$comp_usess_cmp_dir" 2>&1 <<'PY'
import json
import os
import sys

cmp_dir = sys.argv[1]
host_basenames = set()
for host_dir in ("/usr/share/xsessions", "/usr/share/wayland-sessions"):
    if not (os.path.isdir(host_dir) and os.access(host_dir, os.R_OK | os.X_OK)):
        continue
    try:
        names = os.listdir(host_dir)
    except OSError:
        continue
    for name in names:
        if name.endswith(".desktop"):
            host_basenames.add(name)

envs = [
    ("xdg", True),
    ("root", False),
    ("user_wl_root", False),
    ("user_wl_alone", True),
    ("rel_xdg", True),
    ("dedup", False),
]

errors = []
for env_name, strip_host in envs:
    try:
        with open(os.path.join(cmp_dir, f"{env_name}.rc"), encoding="utf-8") as f:
            comp_rc_str, list_rc_str = f.read().split()
        with open(os.path.join(cmp_dir, f"{env_name}.err"), encoding="utf-8", errors="replace") as f:
            err_text = f.read().strip()
        with open(os.path.join(cmp_dir, f"{env_name}.comp"), encoding="utf-8", errors="surrogateescape") as f:
            comp_set = {line.rstrip("\n") for line in f if line.rstrip("\n")}
        with open(os.path.join(cmp_dir, f"{env_name}.json"), encoding="utf-8") as f:
            raw_json = f.read()
    except (OSError, ValueError) as exc:
        errors.append(f"[{env_name}: read failed: {exc}]")
        continue

    if comp_rc_str != "0" or list_rc_str != "0" or err_text:
        errors.append(f"[{env_name}: comp_rc={comp_rc_str} list_rc={list_rc_str} err={err_text!r}]")
        continue

    try:
        data = json.loads(raw_json)
        if data.get("mode") != "list-sessions" or not isinstance(data.get("sessions"), list):
            raise ValueError("unexpected JSON structure")
        json_set = {os.path.basename(entry["file"]) for entry in data["sessions"]}
    except (ValueError, KeyError, TypeError) as exc:
        errors.append(f"[{env_name}: invalid json: {exc}]")
        continue

    if strip_host:
        comp_set -= host_basenames
        json_set -= host_basenames

    comp_sorted = sorted(comp_set)
    json_sorted = sorted(json_set)
    if comp_sorted != json_sorted or not comp_sorted:
        errors.append(f"[{env_name}: comp={comp_sorted} json={json_sorted}]")

if errors:
    print(" ".join(errors))
    sys.exit(1)
PY
  )"
  comp_usess_cmp_py_rc=$?
  set -e
  if [[ $comp_usess_cmp_py_rc -ne 0 || -n "$comp_usess_cmp_py_out" ]]; then
    comp_usess_cmp_report+=" ${comp_usess_cmp_py_out:-[python3 rc=$comp_usess_cmp_py_rc]}"
  fi
fi

comp_usess_home_after="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"
if [[ "$comp_usess_home_after" != "$comp_usess_home_before" ]]; then
  comp_usess_cmp_report+=" [HOME modified during bash completion vs --list-sessions comparison]"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_usess_cmp_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_usess_cmp_report" ]]; then
  pass "bash completion for --install-session/--from-session matches install.sh --list-sessions --json across all six user-dir environments without sudo or HOME writes"
else
  fail "bash completion vs --list-sessions --json:$comp_usess_cmp_report"
fi

# (c) lightxdm-uninstall, lightxdm-update, and lightxdm-autologin loader files and completions.
comp_c_report=""
set +e
comp_c_uninst="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-uninstall disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-uninstall"
  COMP_WORDS=(lightxdm-uninstall --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-uninstall
  printf 'OPTS:%s\n' "${COMPREPLY[*]}"
  printf 'REG:%s\n' "$(complete -p lightxdm-uninstall)"
)"
comp_c_uninst_rc=$?
comp_c_update="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-update disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-update"
  COMP_WORDS=(lightxdm-update --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-update
  printf 'OPTS:%s\n' "${COMPREPLY[*]}"
  printf 'REG:%s\n' "$(complete -p lightxdm-update)"
)"
comp_c_update_rc=$?
comp_c_auto="$(
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin --)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  printf 'OPTS:%s\n' "${COMPREPLY[*]}"
  printf 'REG:%s\n' "$(complete -p lightxdm-autologin)"
)"
comp_c_auto_rc=$?
# A loader sourced by a bare name must never load lightxdm-install from the current directory: an
# untrusted directory could hold a file of that name, and tab completion would run it.
comp_decoy_dir="$comp_dir/decoy"
mkdir -p "$comp_decoy_dir"
cp -- "$REPO_ROOT/completions/bash/lightxdm-uninstall" "$comp_decoy_dir/lightxdm-uninstall"
printf ': >"%s/decoy-ran"\n_lightxdm_complete() { COMPREPLY=(decoy); }\n' "$comp_decoy_dir" >"$comp_decoy_dir/lightxdm-install"
comp_c_bare="$(
  cd "$comp_decoy_dir" || exit 1
  shopt -u sourcepath
  export HOME="$comp_dir/home"
  # shellcheck source=completions/bash/lightxdm-uninstall disable=SC1091
  source lightxdm-uninstall
  if declare -F _lightxdm_complete >/dev/null; then printf 'defined\n'; else printf 'undefined\n'; fi
)"
comp_c_bare_rc=$?
# Completion must not run an untrusted file named like a launcher: neither a typed path whose last part
# matches (bash completes ./x/lightxdm-install with the lightxdm-install compspec) nor one reached through a
# relative PATH entry.
comp_exec_dir="$comp_dir/decoy-exec"
mkdir -p "$comp_exec_dir"
printf '#!/bin/sh\n: >"%s/decoy-exec-ran"\nprintf "  --decoy\\n"\n' "$comp_exec_dir" >"$comp_exec_dir/lightxdm-install"
chmod 755 "$comp_exec_dir/lightxdm-install"
comp_c_exec="$(
  cd "$comp_exec_dir" || exit 1
  export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(./lightxdm-install --)
  COMP_CWORD=1
  _lightxdm_complete ./lightxdm-install
  printf 'path:%s\n' "${COMPREPLY[*]}"
  PATH=".:$PATH"
  COMP_WORDS=(lightxdm-install --)
  _lightxdm_complete lightxdm-install
  printf 'relpath:%s\n' "${COMPREPLY[*]}"
)"
comp_c_exec_rc=$?
set -e

if [[ $comp_c_uninst_rc -ne 0 ||
  "$comp_c_uninst" != $'OPTS:--keyring-only --dry-run --json --help\nREG:complete -F _lightxdm_complete lightxdm-uninstall' ]]; then
  comp_c_report+=" [uninstall: rc=$comp_c_uninst_rc, out=$comp_c_uninst]"
fi
if [[ $comp_c_update_rc -ne 0 ||
  "$comp_c_update" != $'OPTS:--dry-run --non-interactive --dotfile-updates --help\nREG:complete -F _lightxdm_complete lightxdm-update' ]]; then
  comp_c_report+=" [update: rc=$comp_c_update_rc, out=$comp_c_update]"
fi
if [[ $comp_c_auto_rc -ne 0 ||
  "$comp_c_auto" != $'OPTS:--preset-user --picture --disable --require-password --status --json --help\nREG:complete -F _lightxdm_complete lightxdm-autologin' ]]; then
  comp_c_report+=" [autologin: rc=$comp_c_auto_rc, out=$comp_c_auto]"
fi
if [[ $comp_c_bare_rc -ne 0 || "$comp_c_bare" != "undefined" || -e "$comp_decoy_dir/decoy-ran" ]]; then
  comp_c_report+=" [bare loader from an untrusted directory: rc=$comp_c_bare_rc, out=$comp_c_bare, decoy ran: $([[ -e "$comp_decoy_dir/decoy-ran" ]] && echo yes || echo no)]"
fi
if [[ $comp_c_exec_rc -ne 0 || "$comp_c_exec" != $'path:\nrelpath:' || -e "$comp_exec_dir/decoy-exec-ran" ]]; then
  comp_c_report+=" [untrusted launcher at TAB: rc=$comp_c_exec_rc, out=$comp_c_exec, decoy ran: $([[ -e "$comp_exec_dir/decoy-exec-ran" ]] && echo yes || echo no)]"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_c_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_c_report" ]]; then
  pass "bash completion loaders for lightxdm-uninstall, lightxdm-update, and lightxdm-autologin register and complete options from --help"
else
  fail "bash completion sibling loaders:$comp_c_report"
fi

# Caller nullglob/failglob preservation and completion under failglob for --de and --install-session.
comp_glob_dir="$comp_dir/glob"
rm -rf "$comp_glob_dir"
mkdir -p "$comp_glob_dir/home/.config/lightxdm" "$comp_glob_dir/cwd" \
  "$comp_glob_dir/sess/usr/share/xsessions" "$comp_glob_dir/sess/usr/share/wayland-sessions"
: >"$comp_glob_dir/home/.config/lightxdm/.xinitrc-globx"
: >"$comp_glob_dir/sess/usr/share/wayland-sessions/sway.desktop"

comp_glob_report=""
for comp_glob_case in A B; do
  comp_glob_err="$comp_glob_dir/${comp_glob_case}.err"
  set +e
  comp_glob_out="$(
    exec 2>"$comp_glob_err"
    cd "$comp_glob_dir/cwd" || exit 1
    export HOME="$comp_glob_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_glob_dir/sess"
    unset XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    if [[ "$comp_glob_case" == "A" ]]; then
      shopt -u nullglob
      shopt -s failglob
    else
      shopt -s nullglob
      shopt -u failglob
    fi
    printf 'BEFORE:%s\n' "$(shopt -p nullglob failglob | tr '\n' ' ')"
    # shellcheck source=completions/bash/lightxdm-install disable=SC1091
    source "$REPO_ROOT/completions/bash/lightxdm-install"
    COMP_WORDS=(lightxdm-install --de "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf 'DE:%s\n' "${COMPREPLY[*]}"
    printf 'OPTS:%s\n' "$(shopt -p nullglob failglob | tr '\n' ' ')"
    COMP_WORDS=(lightxdm-install --install-session "")
    COMP_CWORD=2
    _lightxdm_complete lightxdm-install
    printf 'SESS:%s\n' "${COMPREPLY[*]}"
    printf 'OPTS:%s\n' "$(shopt -p nullglob failglob | tr '\n' ' ')"
  )"
  comp_glob_rc=$?
  set -e

  comp_glob_before=""
  comp_glob_de=""
  comp_glob_sess=""
  comp_glob_opts=()
  while IFS= read -r comp_glob_line; do
    case "$comp_glob_line" in
      BEFORE:*) comp_glob_before="${comp_glob_line#BEFORE:}" ;;
      DE:*) comp_glob_de="${comp_glob_line#DE:}" ;;
      SESS:*) comp_glob_sess="${comp_glob_line#SESS:}" ;;
      OPTS:*) comp_glob_opts+=("${comp_glob_line#OPTS:}") ;;
    esac
  done <<<"$comp_glob_out"

  if [[ "$comp_glob_case" == "A" ]]; then
    comp_glob_expected="shopt -u nullglob shopt -s failglob "
  else
    comp_glob_expected="shopt -s nullglob shopt -u failglob "
  fi
  if [[ $comp_glob_rc -ne 0 || -s "$comp_glob_err" ]]; then
    comp_glob_report+=" [$comp_glob_case: rc=$comp_glob_rc, err=$(tr '\n' ';' <"$comp_glob_err")]"
  fi
  if [[ " $comp_glob_de " != *" globx "* || " $comp_glob_de " != *" plasma "* ]]; then
    comp_glob_report+=" [$comp_glob_case: --de got '$comp_glob_de']"
  fi
  if [[ "$comp_glob_sess" != "sway.desktop" ]]; then
    comp_glob_report+=" [$comp_glob_case: --install-session got '$comp_glob_sess', expected 'sway.desktop']"
  fi
  if [[ "$comp_glob_before" != "$comp_glob_expected" || ${#comp_glob_opts[@]} -ne 2 ||
    "${comp_glob_opts[0]}" != "$comp_glob_before" ||
    "${comp_glob_opts[1]}" != "$comp_glob_before" ]]; then
    comp_glob_report+=" [$comp_glob_case: opts before='$comp_glob_before', after --de='${comp_glob_opts[0]:-}', after --install-session='${comp_glob_opts[1]:-}']"
  fi
done
if [[ -s "$comp_sudo_log" ]]; then
  comp_glob_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_glob_report" ]]; then
  pass "bash completion preserves caller nullglob and failglob settings and completes under failglob"
else
  fail "bash completion nullglob/failglob preservation:$comp_glob_report"
fi

# (d) User completion for lightxdm-autologin [--preset-user] <username> and lightxdm-install --set-owner <user>:
# filter accounts via getent passwd (first entry per name wins; non-numeric and zero/zero-padded
# UIDs always excluded; nologin, false and git-shell and names outside change_autologin's charset excluded
# for <username> while --set-owner keeps any getent-resolved name), fall back to compgen -u minus
# root (and invalid <username> names) on getent failure, and ignore relative ./getent on PATH.
comp_user_dir="$comp_dir/user_comp"
comp_user_home="$comp_user_dir/home"
comp_user_getent_log="$comp_user_dir/getent.log"
comp_user_decoy_dir="$comp_user_dir/decoy_getent"
rm -rf "$comp_user_dir"
mkdir -p "$comp_user_dir/bin" "$comp_user_dir/fail_bin" "$comp_user_decoy_dir" "$comp_user_home"
: >"$comp_user_getent_log"

cat >"$comp_user_dir/bin/getent" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$COMP_GETENT_LOG"
cat <<'PASSWD'
aroot:x:0:0::/root:/bin/bash
alice:x:1000:1000::/home/alice:/bin/bash
asvc:x:990:990::/:/usr/bin/nologin
afalse:x:1001:1001::/home/afalse:/bin/false
agit:x:1011:1011::/home/agit:/usr/bin/git-shell
a.b-c_d:x:1007:1007::/home/a:/bin/bash
aIdris:x:1008:1008::/home/ai:/bin/bash
abad@realm:x:1003:1003::/home/ab:/bin/bash
aroot:x:1005:1005::/home/ar:/bin/bash
alice:x:1006:1006::/home/al:/bin/bash
anum:x:abc:1009::/home/an:/bin/bash
azero:x:000:1010::/home/az:/bin/bash
PASSWD
EOF
chmod +x "$comp_user_dir/bin/getent"

cat >"$comp_user_dir/fail_bin/getent" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
chmod +x "$comp_user_dir/fail_bin/getent"

printf '#!/bin/sh\n: >"%s/decoy-ran"\nprintf "adecoy:x:1000:1000::/home/adecoy:/bin/bash\\n"\n' \
  "$comp_user_decoy_dir" >"$comp_user_decoy_dir/getent"
chmod 755 "$comp_user_decoy_dir/getent"

comp_d_report=""
set +e
comp_d_auto="$(
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_GETENT_LOG="$comp_user_getent_log" \
    PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin a)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}" | LC_ALL=C sort
  printf '===PRESET===\n'
  COMP_WORDS=(lightxdm-autologin --preset-user a)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-autologin
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}" | LC_ALL=C sort
)"
comp_d_auto_rc=$?
comp_d_owner="$(
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_GETENT_LOG="$comp_user_getent_log" \
    PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-install disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-install"
  COMP_WORDS=(lightxdm-install --set-owner a)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}" | LC_ALL=C sort
  printf '===EMPTY===\n'
  COMP_WORDS=(lightxdm-install --set-owner "")
  _lightxdm_complete lightxdm-install
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}" | LC_ALL=C sort
)"
comp_d_owner_rc=$?
comp_d_fail="$(
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH="$comp_user_dir/fail_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin r)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_d_fail_rc=$?
comp_d_decoy="$(
  cd "$comp_user_decoy_dir" || exit 1
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    PATH=".:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin r)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  (( ${#COMPREPLY[@]} == 0 )) || printf '%s\n' "${COMPREPLY[@]}"
)"
comp_d_decoy_rc=$?
set -e

if [[ $comp_d_auto_rc -ne 0 || "$comp_d_auto" != $'a.b-c_d\naIdris\nalice\n===PRESET===\na.b-c_d\naIdris\nalice' ]]; then
  comp_d_report+=" [lightxdm-autologin a, then --preset-user a: rc=$comp_d_auto_rc, out=$comp_d_auto]"
fi
comp_d_owner_want=$'a.b-c_d\naIdris\nabad@realm\nafalse\nagit\nalice\nasvc'
if [[ $comp_d_owner_rc -ne 0 || "$comp_d_owner" != "$comp_d_owner_want"$'\n===EMPTY===\n'"$comp_d_owner_want" ]]; then
  comp_d_report+=" [lightxdm-install --set-owner a, then an empty word: rc=$comp_d_owner_rc, out=$comp_d_owner]"
fi
if [[ "$(<"$comp_user_getent_log")" != $'passwd\npasswd\npasswd\npasswd' ]]; then
  comp_d_report+=" [getent calls: $(tr '\n' ';' <"$comp_user_getent_log")]"
fi
if [[ $comp_d_fail_rc -ne 0 ]] || grep -Fxq -- "root" <<<"$comp_d_fail"; then
  comp_d_report+=" [failing getent fallback: rc=$comp_d_fail_rc, out=$comp_d_fail]"
fi
if [[ $comp_d_decoy_rc -ne 0 || -e "$comp_user_decoy_dir/decoy-ran" ]] ||
  grep -Fxq -- "root" <<<"$comp_d_decoy"; then
  comp_d_report+=" [relative ./getent decoy: rc=$comp_d_decoy_rc, decoy ran: $([[ -e "$comp_user_decoy_dir/decoy-ran" ]] && echo yes || echo no), out=$comp_d_decoy]"
fi
if [[ -s "$comp_sudo_log" || -n "$(ls -A "$comp_user_home")" ]]; then
  comp_d_report+=" [side effect: sudo=$(<"$comp_sudo_log"), home=$(ls -A "$comp_user_home")]"
fi

if [[ -z "$comp_d_report" ]]; then
  pass "bash completion filters accounts for lightxdm-autologin [--preset-user] <username> and --set-owner <user>, falls back without root, and ignores relative getent"
else
  fail "bash completion account filtering:$comp_d_report"
fi

# (e) Guard rails for bash <username> completion: empty word, non-first word, and
# commands without a <username> positional stay on option completion without getent.
comp_user_neg_getent_log="$comp_user_dir/neg-getent.log"
: >"$comp_user_neg_getent_log"
comp_d_neg_report=""
set +e
comp_d_neg="$(
  export HOME="$comp_user_home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
    COMP_GETENT_LOG="$comp_user_neg_getent_log" \
    PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
  # shellcheck source=completions/bash/lightxdm-autologin disable=SC1091
  source "$REPO_ROOT/completions/bash/lightxdm-autologin"
  COMP_WORDS=(lightxdm-autologin "")
  COMP_CWORD=1
  _lightxdm_complete lightxdm-autologin
  printf 'R1:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-autologin --disable a)
  COMP_CWORD=2
  _lightxdm_complete lightxdm-autologin
  printf 'R2:%s\n' "${COMPREPLY[*]}"
  COMP_WORDS=(lightxdm-install a)
  COMP_CWORD=1
  _lightxdm_complete lightxdm-install
  printf 'R3:%s\n' "${COMPREPLY[*]}"
)"
comp_d_neg_rc=$?
set -e

if [[ $comp_d_neg_rc -ne 0 ||
  "$comp_d_neg" != $'R1:--preset-user --picture --disable --require-password --status --json --help\nR2:\nR3:' ]]; then
  comp_d_neg_report+=" [guards: rc=$comp_d_neg_rc, out=$comp_d_neg]"
fi
if [[ -s "$comp_user_neg_getent_log" ]]; then
  comp_d_neg_report+=" [getent invoked: $(tr '\n' ';' <"$comp_user_neg_getent_log")]"
fi
if [[ -s "$comp_sudo_log" ]]; then
  comp_d_neg_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
fi

if [[ -z "$comp_d_neg_report" ]]; then
  pass "bash completion restricts <username> account lookup to non-empty first arguments of lightxdm-autologin without getent or sudo"
else
  fail "bash completion <username> guards:$comp_d_neg_report"
fi

# Zsh and fish completion files: static packaging/safety contract (runs on every host).
comp_zf_static_report=""
for comp_zf_file in \
  completions/zsh/_lightxdm \
  completions/fish/lightxdm-install.fish \
  completions/fish/lightxdm-update.fish \
  completions/fish/lightxdm-uninstall.fish \
  completions/fish/lightxdm-autologin.fish; do
  if [[ ! -f "$REPO_ROOT/$comp_zf_file" || ! -r "$REPO_ROOT/$comp_zf_file" || -x "$REPO_ROOT/$comp_zf_file" ]]; then
    comp_zf_static_report+=" [$comp_zf_file missing, unreadable, or executable]"
  fi
done
if [[ -f "$REPO_ROOT/completions/zsh/_lightxdm" ]]; then
  IFS= read -r comp_zsh_hdr <"$REPO_ROOT/completions/zsh/_lightxdm" || true
  if [[ "$comp_zsh_hdr" != "#compdef lightxdm-install lightxdm-update lightxdm-uninstall lightxdm-autologin" ]]; then
    comp_zf_static_report+=" [zsh #compdef header: $comp_zsh_hdr]"
  fi
  # shellcheck disable=SC2016  # literal zsh syntax checks
  for comp_zsh_pat in \
    'lightxdm-install | lightxdm-update | lightxdm-uninstall | lightxdm-autologin' \
    '${commands[$cmd]:-}' \
    '[[ "$cmd_path" == /* ]] || return 0' \
    '_LIGHTXDM_HELP_CACHE' \
    'compadd --' \
    '_files' \
    '${commands[getent]:-}' \
    '[[ "$getent_path" == /* ]]' \
    '[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]' \
    '${USER_XSESSIONS_DIR:-}' \
    '${USER_WAYLAND_SESSIONS_DIR:-}' \
    '[[ -z "${SESSION_ROOT:-}" && -z "${XSESSIONS_DIR:-}" && -z "${WAYLAND_SESSIONS_DIR:-}" ]]' \
    '"${XDG_DATA_HOME:-}" == /*' \
    '${xdg_data_dir%/}/.local/share' \
    '[[ "$user_xsessions_dir" == "$xsessions_dir" ]]' \
    '[[ "$user_wayland_dir" == "$wayland_dir" ]]' \
    'for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"; do' \
    'raw_vals=(${(s:|:)raw_enum})' \
    '"$raw_val" != "seconds"'; do
    if ! grep -Fq -- "$comp_zsh_pat" "$REPO_ROOT/completions/zsh/_lightxdm"; then
      comp_zf_static_report+=" [zsh missing: $comp_zsh_pat]"
    fi
  done
fi
if [[ -f "$REPO_ROOT/completions/fish/lightxdm-install.fish" ]]; then
  # shellcheck disable=SC2016  # literal fish syntax checks
  for comp_fish_pat in \
    'function __lightxdm_complete' \
    'case lightxdm-install lightxdm-update lightxdm-uninstall lightxdm-autologin' \
    'command -s -- "$cmd"' \
    "string match -q -- '/*' \"\$cmd_path\"" \
    "string match -q -- '/*' \"\$getent_path\"" \
    "'^[abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]+\$'" \
    'string match -r --' \
    '(__fish_complete_path "$cur")' \
    "complete -c lightxdm-install -f -a '(__lightxdm_complete)'" \
    'USER_XSESSIONS_DIR' \
    'USER_WAYLAND_SESSIONS_DIR' \
    'has_system_override' \
    "string match -q -- '/*' \"\$XDG_DATA_HOME\"" \
    '"$home_trimmed/.local/share"' \
    'test "$user_xsessions_dir" = "$xsessions_dir"' \
    'test "$user_wayland_dir" = "$wayland_dir"' \
    'for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"' \
    "string split '|' -- \"\$em[2]\"" \
    'test "$raw_val" != "seconds"' \
    "string join '|' -- \$filtered_vals"; do
    if ! grep -Fq -- "$comp_fish_pat" "$REPO_ROOT/completions/fish/lightxdm-install.fish"; then
      comp_zf_static_report+=" [fish lightxdm-install missing: $comp_fish_pat]"
    fi
  done
fi
for comp_fish_sib in lightxdm-update lightxdm-uninstall lightxdm-autologin; do
  comp_fish_sib_path="$REPO_ROOT/completions/fish/$comp_fish_sib.fish"
  if [[ -f "$comp_fish_sib_path" ]]; then
    # shellcheck disable=SC2016  # literal fish syntax checks
    for comp_fish_pat in \
      'if not functions -q __lightxdm_complete' \
      '(status dirname)' \
      'test "$_lightxdm_dir" != .' \
      'source "$_lightxdm_dir/lightxdm-install.fish"' \
      "complete -c $comp_fish_sib -f -a '(__lightxdm_complete)'"; do
      if ! grep -Fq -- "$comp_fish_pat" "$comp_fish_sib_path"; then
        comp_zf_static_report+=" [fish $comp_fish_sib missing: $comp_fish_pat]"
      fi
    done
  fi
done
if [[ -z "$comp_zf_static_report" ]]; then
  pass "zsh and fish completion files exist read-only with #compdef, absolute-path launcher guards, and (status dirname) sibling loaders"
else
  fail "zsh and fish completion static contract:$comp_zf_static_report"
fi

# Bash, zsh, and fish completion files: shared --help grammar patterns, fallback desktop list, and enum placeholder filter (runs on every host).
comp_pat_report=""
comp_pat_expected=(
  re_opt
  re_short_long
  re_enum
  re_user_arg
  re_de_list
  re_usage_help
  re_pos_user
)
declare -A comp_pat_expected_set=()
for comp_pat_name in "${comp_pat_expected[@]}"; do
  comp_pat_expected_set["$comp_pat_name"]=1
done
declare -A comp_pat_files=(
  [bash]="completions/bash/lightxdm-install"
  [zsh]="completions/zsh/_lightxdm"
  [fish]="completions/fish/lightxdm-install.fish"
)
declare -A comp_pat_vals=() comp_pat_de_vals=() comp_pat_de_counts=()
declare -A comp_pat_enum_blks=() comp_pat_enum_drop=() comp_pat_enum_drop_counts=()
comp_pat_re_sh='^[[:space:]]*local[[:space:]]+(re_[[:alnum:]_]+)='\''([^'\'']*)'\''[[:space:]]*$'
comp_pat_re_fish='^[[:space:]]*set[[:space:]]+-l[[:space:]]+(re_[[:alnum:]_]+)[[:space:]]+'\''([^'\'']*)'\''[[:space:]]*$'
# shellcheck disable=SC2016  # literal $de_builtins in regex
comp_pat_de_start_sh='^[[:space:]]*if[[:space:]]+\[\[[[:space:]]+-z[[:space:]]+"\$de_builtins"[[:space:]]+\]\];[[:space:]]*then[[:space:]]*$'
comp_pat_de_end_sh='^[[:space:]]*fi[[:space:]]*$'
comp_pat_de_assign_sh='^[[:space:]]*de_builtins="([^"]*)"[[:space:]]*$'
# shellcheck disable=SC2016  # literal $de_builtins in regex
comp_pat_de_start_fish='^[[:space:]]*if[[:space:]]+test[[:space:]]+-z[[:space:]]+"\$de_builtins"[[:space:]]*$'
comp_pat_de_end_fish='^[[:space:]]*end[[:space:]]*$'
comp_pat_de_assign_fish='^[[:space:]]*set([[:space:]]+--)?[[:space:]]+de_builtins[[:space:]]+"([^"]*)"[[:space:]]*$'
# shellcheck disable=SC2016  # literal $rest and $re_enum in regex
comp_pat_enum_start_sh='^[[:space:]]*if[[:space:]]+\[\[[[:space:]]+"\$rest"[[:space:]]+=~[[:space:]]+\$re_enum[[:space:]]+\]\];[[:space:]]*then[[:space:]]*$'
# shellcheck disable=SC2016  # literal $re_de_list in regex
comp_pat_enum_end_sh='^[[:space:]]*elif[[:space:]].*\$re_de_list'
# shellcheck disable=SC2016  # literal $re_enum and $rest in regex
comp_pat_enum_start_fish='^[[:space:]]*if[[:space:]]+set[[:space:]]+--[[:space:]]+em[[:space:]]+\(string[[:space:]]+match[[:space:]]+-r[[:space:]]+--[[:space:]]+"\$re_enum"[[:space:]]+"\$rest"\)[[:space:]]*$'
# shellcheck disable=SC2016  # literal $re_de_list in regex
comp_pat_enum_end_fish='^[[:space:]]*else[[:space:]]+if[[:space:]].*\$re_de_list'
comp_pat_enum_drop_re='!=[[:space:]]+"([^"]+)"'
comp_pat_fish_nc='(?:'

for comp_pat_shell in bash zsh fish; do
  comp_pat_rel="${comp_pat_files[$comp_pat_shell]}"
  comp_pat_path="$REPO_ROOT/$comp_pat_rel"
  comp_pat_de_counts["$comp_pat_shell"]=0
  comp_pat_enum_drop_counts["$comp_pat_shell"]=0
  comp_pat_enum_blks["$comp_pat_shell"]=""
  if [[ ! -f "$comp_pat_path" || ! -r "$comp_pat_path" ]]; then
    comp_pat_report+=" [$comp_pat_rel missing or unreadable]"
    continue
  fi
  if [[ "$comp_pat_shell" == "fish" ]]; then
    comp_pat_re_line="$comp_pat_re_fish"
    comp_pat_de_start="$comp_pat_de_start_fish"
    comp_pat_de_end="$comp_pat_de_end_fish"
    comp_pat_de_assign="$comp_pat_de_assign_fish"
    comp_pat_enum_start="$comp_pat_enum_start_fish"
    comp_pat_enum_end="$comp_pat_enum_end_fish"
  else
    comp_pat_re_line="$comp_pat_re_sh"
    comp_pat_de_start="$comp_pat_de_start_sh"
    comp_pat_de_end="$comp_pat_de_end_sh"
    comp_pat_de_assign="$comp_pat_de_assign_sh"
    comp_pat_enum_start="$comp_pat_enum_start_sh"
    comp_pat_enum_end="$comp_pat_enum_end_sh"
  fi
  comp_pat_in_de=0
  comp_pat_in_enum=0
  while IFS= read -r comp_pat_line || [[ -n "$comp_pat_line" ]]; do
    if [[ "$comp_pat_line" =~ $comp_pat_re_line ]]; then
      comp_pat_name="${BASH_REMATCH[1]}"
      comp_pat_val="${BASH_REMATCH[2]}"
      if [[ "$comp_pat_shell" == "fish" ]]; then
        comp_pat_val="${comp_pat_val//"$comp_pat_fish_nc"/(}"
      fi
      if [[ -z "${comp_pat_expected_set[$comp_pat_name]+x}" ]]; then
        comp_pat_report+=" [$comp_pat_rel unexpected pattern $comp_pat_name]"
      elif [[ -n "${comp_pat_vals["$comp_pat_shell:$comp_pat_name"]+x}" ]]; then
        comp_pat_report+=" [$comp_pat_rel duplicate pattern $comp_pat_name]"
      else
        comp_pat_vals["$comp_pat_shell:$comp_pat_name"]="$comp_pat_val"
        if [[ -z "$comp_pat_val" ]]; then
          comp_pat_report+=" [$comp_pat_rel empty pattern $comp_pat_name]"
        fi
      fi
    elif [[ $comp_pat_in_de -eq 1 ]]; then
      if [[ "$comp_pat_line" =~ $comp_pat_de_end ]]; then
        comp_pat_in_de=0
      elif [[ "$comp_pat_line" =~ $comp_pat_de_assign ]]; then
        if [[ "$comp_pat_shell" == "fish" ]]; then
          comp_pat_de_val="${BASH_REMATCH[2]}"
        else
          comp_pat_de_val="${BASH_REMATCH[1]}"
        fi
        comp_pat_de_count=${comp_pat_de_counts["$comp_pat_shell"]}
        comp_pat_de_count=$((comp_pat_de_count + 1))
        comp_pat_de_counts["$comp_pat_shell"]=$comp_pat_de_count
        if [[ $comp_pat_de_count -eq 1 ]]; then
          comp_pat_de_vals["$comp_pat_shell"]="$comp_pat_de_val"
          if [[ -z "$comp_pat_de_val" ]]; then
            comp_pat_report+=" [$comp_pat_rel empty fallback desktop list (de_builtins)]"
          fi
        else
          comp_pat_report+=" [$comp_pat_rel duplicate fallback desktop list (de_builtins)]"
        fi
      fi
    elif [[ "$comp_pat_line" =~ $comp_pat_de_start ]]; then
      comp_pat_in_de=1
    fi
    if [[ $comp_pat_in_enum -eq 1 ]]; then
      if [[ "$comp_pat_line" =~ $comp_pat_enum_end ]]; then
        comp_pat_in_enum=0
      elif [[ ! "$comp_pat_line" =~ ^[[:space:]]*# ]]; then
        comp_pat_enum_blks["$comp_pat_shell"]+="$comp_pat_line"$'\n'
        if [[ "$comp_pat_line" =~ $comp_pat_enum_drop_re ]]; then
          comp_pat_enum_drop_cnt=${comp_pat_enum_drop_counts["$comp_pat_shell"]}
          comp_pat_enum_drop_cnt=$((comp_pat_enum_drop_cnt + 1))
          comp_pat_enum_drop_counts["$comp_pat_shell"]=$comp_pat_enum_drop_cnt
          if [[ $comp_pat_enum_drop_cnt -eq 1 ]]; then
            comp_pat_enum_drop["$comp_pat_shell"]="${BASH_REMATCH[1]}"
          else
            comp_pat_report+=" [$comp_pat_rel duplicate enum placeholder filter in re_enum block]"
          fi
        fi
      fi
    elif [[ "$comp_pat_line" =~ $comp_pat_enum_start ]]; then
      comp_pat_in_enum=1
    fi
  done <"$comp_pat_path"
  for comp_pat_name in "${comp_pat_expected[@]}"; do
    if [[ -z "${comp_pat_vals["$comp_pat_shell:$comp_pat_name"]+x}" ]]; then
      comp_pat_report+=" [$comp_pat_rel missing pattern $comp_pat_name]"
    fi
  done
  if [[ ${comp_pat_de_counts["$comp_pat_shell"]} -eq 0 ]]; then
    comp_pat_report+=" [$comp_pat_rel missing fallback desktop list (de_builtins)]"
  fi
  if [[ $comp_pat_in_enum -ne 0 || -z "${comp_pat_enum_blks["$comp_pat_shell"]:-}" ]]; then
    comp_pat_report+=" [$comp_pat_rel missing or unterminated re_enum block]"
  else
    if [[ ${comp_pat_enum_drop_counts["$comp_pat_shell"]} -eq 0 ]]; then
      comp_pat_report+=" [$comp_pat_rel re_enum block missing seconds placeholder filter]"
    elif [[ "${comp_pat_enum_drop["$comp_pat_shell"]:-}" != "seconds" ]]; then
      comp_pat_report+=" [$comp_pat_rel re_enum block filters '${comp_pat_enum_drop["$comp_pat_shell"]:-}', expected 'seconds']"
    fi
    comp_pat_enum_blk="${comp_pat_enum_blks["$comp_pat_shell"]}"
    case "$comp_pat_shell" in
      bash)
        # shellcheck disable=SC2016  # literal bash completion tokens
        for comp_pat_tok in "IFS='|' read -r -a raw_vals" 'opt_values["$opt"]="$vals"'; do
          if ! grep -Fq -- "$comp_pat_tok" <<<"$comp_pat_enum_blk"; then
            comp_pat_report+=" [$comp_pat_rel re_enum block missing: $comp_pat_tok]"
          fi
        done
        ;;
      zsh)
        # shellcheck disable=SC2016  # literal zsh completion tokens
        for comp_pat_tok in 'raw_vals=(${(s:|:)raw_enum})' 'opt_values[$opt]="$vals"'; do
          if ! grep -Fq -- "$comp_pat_tok" <<<"$comp_pat_enum_blk"; then
            comp_pat_report+=" [$comp_pat_rel re_enum block missing: $comp_pat_tok]"
          fi
        done
        ;;
      fish)
        # shellcheck disable=SC2016  # literal fish completion tokens
        for comp_pat_tok in "string split '|' -- \"\$em[2]\"" "string join '|' -- \$filtered_vals" 'opt_val_lists'; do
          if ! grep -Fq -- "$comp_pat_tok" <<<"$comp_pat_enum_blk"; then
            comp_pat_report+=" [$comp_pat_rel re_enum block missing: $comp_pat_tok]"
          fi
        done
        ;;
    esac
  fi
done

for comp_pat_name in "${comp_pat_expected[@]}"; do
  if [[ -n "${comp_pat_vals["bash:$comp_pat_name"]:-}" &&
    -n "${comp_pat_vals["zsh:$comp_pat_name"]:-}" &&
    -n "${comp_pat_vals["fish:$comp_pat_name"]:-}" ]]; then
    comp_pat_b="${comp_pat_vals["bash:$comp_pat_name"]}"
    comp_pat_z="${comp_pat_vals["zsh:$comp_pat_name"]}"
    comp_pat_f="${comp_pat_vals["fish:$comp_pat_name"]}"
    if [[ "$comp_pat_b" == "$comp_pat_z" && "$comp_pat_b" == "$comp_pat_f" ]]; then
      :
    elif [[ "$comp_pat_z" == "$comp_pat_f" ]]; then
      comp_pat_report+=" [${comp_pat_files[bash]} $comp_pat_name differs: '$comp_pat_b' vs '$comp_pat_z']"
    elif [[ "$comp_pat_b" == "$comp_pat_f" ]]; then
      comp_pat_report+=" [${comp_pat_files[zsh]} $comp_pat_name differs: '$comp_pat_z' vs '$comp_pat_b']"
    elif [[ "$comp_pat_b" == "$comp_pat_z" ]]; then
      comp_pat_report+=" [${comp_pat_files[fish]} $comp_pat_name differs: '$comp_pat_f' vs '$comp_pat_b']"
    else
      comp_pat_report+=" [${comp_pat_files[bash]}, ${comp_pat_files[zsh]}, ${comp_pat_files[fish]} $comp_pat_name all differ: bash='$comp_pat_b', zsh='$comp_pat_z', fish='$comp_pat_f']"
    fi
  fi
done

if [[ ${comp_pat_de_counts[bash]} -eq 1 && -n "${comp_pat_de_vals[bash]:-}" &&
  ${comp_pat_de_counts[zsh]} -eq 1 && -n "${comp_pat_de_vals[zsh]:-}" &&
  ${comp_pat_de_counts[fish]} -eq 1 && -n "${comp_pat_de_vals[fish]:-}" ]]; then
  comp_pat_b="${comp_pat_de_vals[bash]}"
  comp_pat_z="${comp_pat_de_vals[zsh]}"
  comp_pat_f="${comp_pat_de_vals[fish]}"
  if [[ "$comp_pat_b" == "$comp_pat_z" && "$comp_pat_b" == "$comp_pat_f" ]]; then
    :
  elif [[ "$comp_pat_z" == "$comp_pat_f" ]]; then
    comp_pat_report+=" [${comp_pat_files[bash]} fallback desktop list (de_builtins) differs: '$comp_pat_b' vs '$comp_pat_z']"
  elif [[ "$comp_pat_b" == "$comp_pat_f" ]]; then
    comp_pat_report+=" [${comp_pat_files[zsh]} fallback desktop list (de_builtins) differs: '$comp_pat_z' vs '$comp_pat_b']"
  elif [[ "$comp_pat_b" == "$comp_pat_z" ]]; then
    comp_pat_report+=" [${comp_pat_files[fish]} fallback desktop list (de_builtins) differs: '$comp_pat_f' vs '$comp_pat_b']"
  else
    comp_pat_report+=" [${comp_pat_files[bash]}, ${comp_pat_files[zsh]}, ${comp_pat_files[fish]} fallback desktop list (de_builtins) all differ: bash='$comp_pat_b', zsh='$comp_pat_z', fish='$comp_pat_f']"
  fi
fi
if [[ ${comp_pat_de_counts[bash]} -eq 1 && -n "${comp_pat_de_vals[bash]:-}" ]]; then
  comp_pat_builtin_de="$(builtin_de_ids)"
  if [[ "${comp_pat_de_vals[bash]}" != "$comp_pat_builtin_de" ]]; then
    comp_pat_report+=" [fallback desktop list differs from builtin_de_ids: '${comp_pat_de_vals[bash]}' vs '$comp_pat_builtin_de']"
  fi
fi

if [[ -z "$comp_pat_report" ]]; then
  pass "bash, zsh, and fish completion files share the same 7 --help grammar patterns, fallback desktop list, and seconds placeholder filter"
else
  fail "completion --help grammar parity:$comp_pat_report"
fi

# Bash, zsh, and fish completion files: user session directory rules parity (runs on every host).
comp_udir_report=""
declare -A comp_udir_blocks=()
for comp_udir_shell in bash zsh fish; do
  comp_udir_rel="${comp_pat_files[$comp_udir_shell]}"
  comp_udir_path="$REPO_ROOT/$comp_udir_rel"
  if [[ ! -f "$comp_udir_path" || ! -r "$comp_udir_path" ]]; then
    comp_udir_report+=" [$comp_udir_rel missing or unreadable]"
    continue
  fi
  comp_udir_in=0
  comp_udir_blk=""
  while IFS= read -r comp_udir_line || [[ -n "$comp_udir_line" ]]; do
    if [[ $comp_udir_in -eq 0 && "$comp_udir_line" == *"--install-session"*"--from-session"* ]]; then
      comp_udir_in=1
    fi
    if [[ $comp_udir_in -eq 1 ]]; then
      comp_udir_blk+="$comp_udir_line"$'\n'
      if [[ "$comp_udir_line" =~ ^[[:space:]]*return[[:space:]]+0[[:space:]]*$ ]]; then
        break
      fi
    fi
  done <"$comp_udir_path"
  if [[ -z "$comp_udir_blk" ]]; then
    comp_udir_report+=" [$comp_udir_rel missing --install-session/--from-session block]"
    continue
  fi
  comp_udir_blocks["$comp_udir_shell"]="$comp_udir_blk"
  # shellcheck disable=SC2016  # literal completion variable and path tokens
  for comp_udir_tok in \
    'SESSION_ROOT' \
    'XSESSIONS_DIR' \
    'WAYLAND_SESSIONS_DIR' \
    'USER_XSESSIONS_DIR' \
    'USER_WAYLAND_SESSIONS_DIR' \
    'XDG_DATA_HOME' \
    'HOME' \
    '.local/share' \
    '/xsessions' \
    '/wayland-sessions' \
    'user_xsessions_dir' \
    'user_wayland_dir' \
    'for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"' \
    '-d "$dir"' \
    '-r "$dir"' \
    '-x "$dir"' \
    '.*'; do
    if ! grep -Fq -- "$comp_udir_tok" <<<"$comp_udir_blk"; then
      comp_udir_report+=" [$comp_udir_rel session block missing: $comp_udir_tok]"
    fi
  done
  if grep -Eq '(^|[^[:alnum:]_])sudo([^[:alnum:]_]|$)' <<<"$comp_udir_blk"; then
    comp_udir_report+=" [$comp_udir_rel session block mentions sudo]"
  fi
done

if [[ -n "${comp_udir_blocks[bash]:-}" && -n "${comp_udir_blocks[zsh]:-}" ]]; then
  comp_udir_bash_res=""
  comp_udir_zsh_res=""
  comp_udir_in=0
  while IFS= read -r comp_udir_line; do
    if [[ $comp_udir_in -eq 0 && "$comp_udir_line" == *'local session_root='* ]]; then
      comp_udir_in=1
    fi
    if [[ $comp_udir_in -eq 1 ]]; then
      if [[ "$comp_udir_line" == *'local old_nullglob='* ]]; then
        break
      fi
      comp_udir_bash_res+="$comp_udir_line"$'\n'
    fi
  done <<<"${comp_udir_blocks[bash]}"
  comp_udir_in=0
  while IFS= read -r comp_udir_line; do
    if [[ $comp_udir_in -eq 0 && "$comp_udir_line" == *'local session_root='* ]]; then
      comp_udir_in=1
    fi
    if [[ $comp_udir_in -eq 1 ]]; then
      if [[ "$comp_udir_line" == *'for dir in '* ]]; then
        break
      fi
      comp_udir_zsh_res+="$comp_udir_line"$'\n'
    fi
  done <<<"${comp_udir_blocks[zsh]}"
  if [[ -z "$comp_udir_bash_res" || -z "$comp_udir_zsh_res" ]]; then
    comp_udir_report+=" [could not extract bash/zsh session dir resolution block]"
  elif [[ "$comp_udir_bash_res" != "$comp_udir_zsh_res" ]]; then
    comp_udir_report+=" [bash and zsh session dir resolution blocks differ]"
  fi
fi

if [[ -n "${comp_udir_blocks[fish]:-}" ]]; then
  comp_fish_u_blk="${comp_udir_blocks[fish]}"
  # shellcheck disable=SC2016  # literal fish syntax checks
  for comp_fish_u_pat in \
    'set -l has_system_override 0' \
    'if test $has_system_override -eq 0' \
    "string match -q -- '/*' \"\$XDG_DATA_HOME\"" \
    'set -- xdg_data_dir "$home_trimmed/.local/share"' \
    'if test -n "$user_xsessions_dir"; and test "$user_xsessions_dir" = "$xsessions_dir"' \
    'if test -n "$user_wayland_dir"; and test "$user_wayland_dir" = "$wayland_dir"' \
    'test -n "$dir"; and test -d "$dir"; and test -r "$dir"; and test -x "$dir"'; do
    if ! grep -Fq -- "$comp_fish_u_pat" <<<"$comp_fish_u_blk"; then
      comp_udir_report+=" [fish session block missing: $comp_fish_u_pat]"
    fi
  done
  comp_fish_ln_user_wl=0
  comp_fish_ln_override=0
  comp_fish_ln_xdg_abs=0
  comp_fish_ln_home_share=0
  comp_fish_ln_drop_wl=0
  comp_fish_ln_for_dir=0
  comp_fish_ln=0
  while IFS= read -r comp_udir_line; do
    comp_fish_ln=$((comp_fish_ln + 1))
    # shellcheck disable=SC2016  # literal fish variable names
    case "$comp_udir_line" in
      *USER_WAYLAND_SESSIONS_DIR*) [[ $comp_fish_ln_user_wl -eq 0 ]] && comp_fish_ln_user_wl=$comp_fish_ln ;;
      *'if test $has_system_override -eq 0'*) [[ $comp_fish_ln_override -eq 0 ]] && comp_fish_ln_override=$comp_fish_ln ;;
      *"'/*' \"\$XDG_DATA_HOME\""*) [[ $comp_fish_ln_xdg_abs -eq 0 ]] && comp_fish_ln_xdg_abs=$comp_fish_ln ;;
      *'$home_trimmed/.local/share'*) [[ $comp_fish_ln_home_share -eq 0 ]] && comp_fish_ln_home_share=$comp_fish_ln ;;
      *'test "$user_wayland_dir" = "$wayland_dir"'*) [[ $comp_fish_ln_drop_wl -eq 0 ]] && comp_fish_ln_drop_wl=$comp_fish_ln ;;
      *'for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"'*) [[ $comp_fish_ln_for_dir -eq 0 ]] && comp_fish_ln_for_dir=$comp_fish_ln ;;
    esac
  done <<<"$comp_fish_u_blk"
  if ! (( comp_fish_ln_user_wl > 0 && comp_fish_ln_user_wl < comp_fish_ln_override &&
    comp_fish_ln_override < comp_fish_ln_xdg_abs &&
    comp_fish_ln_xdg_abs < comp_fish_ln_home_share &&
    comp_fish_ln_home_share < comp_fish_ln_drop_wl &&
    comp_fish_ln_drop_wl < comp_fish_ln_for_dir )); then
    comp_udir_report+=" [fish user-dir rule ordering: wl=$comp_fish_ln_user_wl ov=$comp_fish_ln_override xdg=$comp_fish_ln_xdg_abs home=$comp_fish_ln_home_share drop=$comp_fish_ln_drop_wl for=$comp_fish_ln_for_dir]"
  fi
  comp_fish_opens=0
  comp_fish_closes=0
  while IFS= read -r comp_udir_line || [[ -n "$comp_udir_line" ]]; do
    if [[ "$comp_udir_line" =~ ^[[:space:]]*(function|if|for|while|switch|begin)([[:space:]]|$) ]]; then
      comp_fish_opens=$((comp_fish_opens + 1))
    elif [[ "$comp_udir_line" =~ ^[[:space:]]*end([[:space:]]|$) ]]; then
      comp_fish_closes=$((comp_fish_closes + 1))
    fi
  done <"$REPO_ROOT/completions/fish/lightxdm-install.fish"
  if [[ $comp_fish_opens -ne $comp_fish_closes || $comp_fish_opens -eq 0 ]]; then
    comp_udir_report+=" [fish block balance opens=$comp_fish_opens closes=$comp_fish_closes]"
  fi
fi

if [[ -z "$comp_udir_report" ]]; then
  pass "bash, zsh, and fish completion files share user session directory rules, guards, and dedup inside --install-session/--from-session"
else
  fail "completion user session directory parity:$comp_udir_report"
fi

# (a) Fish completion: lightxdm-install options, --setup-shell, --login-mode, --autostart-delay,
# --session-journal, --de (built-ins + custom), --install-session/--from-session, and once-per-shell --help caching.
if comp_fish_path="$(command -v fish)"; then
  comp_fish_a_report=""
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_a_out="$(
    cd "$comp_dir/cwd" || exit 1
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      printf "===OPTS===\n"
      complete -C "lightxdm-install --"
      printf "===SHELL===\n"
      complete -C "lightxdm-install --setup-shell "
      printf "===LOGIN===\n"
      complete -C "lightxdm-install --login-mode "
      printf "===DELAY===\n"
      complete -C "lightxdm-install --autostart-delay "
      printf "===CWIN===\n"
      complete -C "lightxdm-install --crash-window "
      printf "===JOURNAL===\n"
      complete -C "lightxdm-install --session-journal "
      printf "===DISKPW===\n"
      complete -C "lightxdm-install --disk-password "
      printf "===DE===\n"
      complete -C "lightxdm-install --de "
      printf "===SESS===\n"
      complete -C "lightxdm-install --install-session "
      printf "===SESS_SUB===\n"
      complete -C "lightxdm-install --install-session sub/ne"
      printf "===FROM===\n"
      complete -C "lightxdm-install --from-session sw"
    '
  )"
  comp_fish_a_rc=$?
  set -e

  comp_fish_a_sec=""
  comp_fish_a_opts=""
  comp_fish_a_shell=""
  comp_fish_a_login=""
  comp_fish_a_delay=""
  comp_fish_a_cwin=""
  comp_fish_a_journal=""
  comp_fish_a_diskpw=""
  comp_fish_a_de=""
  comp_fish_a_sess=""
  comp_fish_a_sess_sub=""
  comp_fish_a_from=""
  while IFS= read -r comp_fish_line; do
    case "$comp_fish_line" in
      ===OPTS=== | ===SHELL=== | ===LOGIN=== | ===DELAY=== | ===CWIN=== | ===JOURNAL=== | ===DISKPW=== | ===DE=== | ===SESS=== | ===SESS_SUB=== | ===FROM===)
        comp_fish_a_sec="$comp_fish_line"
        continue
        ;;
    esac
    comp_fish_word="${comp_fish_line%%$'\t'*}"
    [[ -n "$comp_fish_word" ]] || continue
    case "$comp_fish_a_sec" in
      ===OPTS===) comp_fish_a_opts+="${comp_fish_a_opts:+$'\n'}$comp_fish_word" ;;
      ===SHELL===) comp_fish_a_shell+="${comp_fish_a_shell:+$'\n'}$comp_fish_word" ;;
      ===LOGIN===) comp_fish_a_login+="${comp_fish_a_login:+$'\n'}$comp_fish_word" ;;
      ===DELAY===) comp_fish_a_delay+="${comp_fish_a_delay:+$'\n'}$comp_fish_word" ;;
      ===CWIN===) comp_fish_a_cwin+="${comp_fish_a_cwin:+$'\n'}$comp_fish_word" ;;
      ===JOURNAL===) comp_fish_a_journal+="${comp_fish_a_journal:+$'\n'}$comp_fish_word" ;;
      ===DISKPW===) comp_fish_a_diskpw+="${comp_fish_a_diskpw:+$'\n'}$comp_fish_word" ;;
      ===DE===) comp_fish_a_de+="${comp_fish_a_de:+$'\n'}$comp_fish_word" ;;
      ===SESS===) comp_fish_a_sess+="${comp_fish_a_sess:+$'\n'}$comp_fish_word" ;;
      ===SESS_SUB===) comp_fish_a_sess_sub+="${comp_fish_a_sess_sub:+$'\n'}$comp_fish_word" ;;
      ===FROM===) comp_fish_a_from+="${comp_fish_a_from:+$'\n'}$comp_fish_word" ;;
    esac
  done <<<"$comp_fish_a_out"

  if [[ $comp_fish_a_rc -ne 0 ]]; then
    comp_fish_a_report+=" [rc=$comp_fish_a_rc]"
  else
    mapfile -t comp_fish_got_opts <<<"$comp_fish_a_opts"
    for comp_opt in "${comp_expected_install_opts[@]}"; do
      if ! grep -Fxq -- "$comp_opt" <<<"$comp_fish_a_opts"; then
        comp_fish_a_report+=" [missing $comp_opt]"
      fi
    done
    if grep -Fxq -- "--no-polkit-rule" <<<"$comp_fish_a_opts"; then
      comp_fish_a_report+=" [unexpected deprecated --no-polkit-rule]"
    fi
    if [[ ${#comp_fish_got_opts[@]} -ne ${#comp_expected_install_opts[@]} ]]; then
      comp_fish_a_report+=" [opt count: got ${#comp_fish_got_opts[@]}, expected ${#comp_expected_install_opts[@]}]"
    fi

    mapfile -t comp_fish_got_shell <<<"$comp_fish_a_shell"
    for comp_val in zsh fish auto none remove; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_fish_a_shell"; then
        comp_fish_a_report+=" [--setup-shell missing $comp_val]"
      fi
    done
    if [[ ${#comp_fish_got_shell[@]} -ne 5 ]]; then
      comp_fish_a_report+=" [--setup-shell count=${#comp_fish_got_shell[@]}]"
    fi

    mapfile -t comp_fish_got_login <<<"$comp_fish_a_login"
    for comp_val in password preset-user autologin; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_fish_a_login"; then
        comp_fish_a_report+=" [--login-mode missing $comp_val]"
      fi
    done
    if [[ ${#comp_fish_got_login[@]} -ne 3 ]]; then
      comp_fish_a_report+=" [--login-mode count=${#comp_fish_got_login[@]}]"
    fi

    if [[ "$comp_fish_a_delay" != "off" ]]; then
      comp_fish_a_report+=" [--autostart-delay got '$comp_fish_a_delay', expected 'off']"
    fi
    if [[ "$comp_fish_a_cwin" != "default" ]]; then
      comp_fish_a_report+=" [--crash-window got '$comp_fish_a_cwin', expected 'default']"
    fi

    mapfile -t comp_fish_got_journal <<<"$comp_fish_a_journal"
    for comp_val in on off; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_fish_a_journal"; then
        comp_fish_a_report+=" [--session-journal missing $comp_val]"
      fi
    done
    if [[ ${#comp_fish_got_journal[@]} -ne 2 ]]; then
      comp_fish_a_report+=" [--session-journal count=${#comp_fish_got_journal[@]}]"
    fi

    mapfile -t comp_fish_got_diskpw <<<"$comp_fish_a_diskpw"
    for comp_val in on off; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_fish_a_diskpw"; then
        comp_fish_a_report+=" [--disk-password missing $comp_val]"
      fi
    done
    if [[ ${#comp_fish_got_diskpw[@]} -ne 2 ]]; then
      comp_fish_a_report+=" [--disk-password count=${#comp_fish_got_diskpw[@]}]"
    fi

    for comp_de in plasma gnome xfce lxqt lxde mate cinnamon budgie i3 myx11 mywl; do
      if ! grep -Fxq -- "$comp_de" <<<"$comp_fish_a_de"; then
        comp_fish_a_report+=" [--de missing $comp_de]"
      fi
    done
    if grep -Fxq -- "xfce.broken" <<<"$comp_fish_a_de"; then
      comp_fish_a_report+=" [--de offered xfce.broken]"
    fi
    comp_fish_xfce_count="$(grep -Fxc -- "xfce" <<<"$comp_fish_a_de" || true)"
    if [[ "$comp_fish_xfce_count" != "1" ]]; then
      comp_fish_a_report+=" [--de xfce count=$comp_fish_xfce_count]"
    fi

    for comp_sess in sub/ local-wm.desktop openbox.desktop sway.desktop; do
      if ! grep -Fxq -- "$comp_sess" <<<"$comp_fish_a_sess"; then
        comp_fish_a_report+=" [--install-session missing $comp_sess]"
      fi
    done
    if grep -Fxq -- "notes.txt" <<<"$comp_fish_a_sess"; then
      comp_fish_a_report+=" [--install-session offered notes.txt]"
    fi
    if [[ "$comp_fish_a_sess_sub" != "sub/nested-wm.desktop" ]]; then
      comp_fish_a_report+=" [--install-session sub/ne got '$comp_fish_a_sess_sub']"
    fi
    if [[ "$comp_fish_a_from" != "sway.desktop" ]]; then
      comp_fish_a_report+=" [--from-session sw got '$comp_fish_a_from']"
    fi
  fi

  : >"$comp_help_log"
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_cache_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      complete -C "lightxdm-install --" >/dev/null
      complete -C "lightxdm-install --setup-g"
    '
  )"
  comp_fish_cache_rc=$?
  set -e
  comp_fish_cache_word="${comp_fish_cache_out%%$'\t'*}"
  if [[ $comp_fish_cache_rc -ne 0 || "$comp_fish_cache_word" != "--setup-gpg" || "$(<"$comp_help_log")" != "--help" ]]; then
    comp_fish_a_report+=" [cache check: rc=$comp_fish_cache_rc, out=$comp_fish_cache_out, log=$(tr '\n' ';' <"$comp_help_log")]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_fish_a_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi

  if [[ -z "$comp_fish_a_report" ]]; then
    pass "fish completion for lightxdm-install covers all ${#comp_expected_install_opts[@]} parse_install_args options, values, --de, sessions, and --help caching without sudo"
  else
    fail "fish completion lightxdm-install:$comp_fish_a_report"
  fi
else
  skip "fish completion for lightxdm-install options, values, --de, sessions, and --help caching (fish missing)"
fi

if comp_fish_path="$(command -v fish)"; then
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_user_out="$(
    cd "$comp_usess_dir/cwd" || exit 1
    export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      COMP_USESS_DIR="$comp_usess_dir" COMP_SESS_DIR="$comp_dir/sess" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    unset SESSION_ROOT XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    # fish creates its own config, cache and data dirs at startup even with --no-config; keep them out of the
    # watched HOME. The script sets or erases XDG_DATA_HOME before every completion, so no completion sees this one.
    XDG_CONFIG_HOME="$comp_usess_dir/fish_state/config" XDG_CACHE_HOME="$comp_usess_dir/fish_state/cache" \
      XDG_DATA_HOME="$comp_usess_dir/fish_state/data" "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      set -gx XDG_DATA_HOME "$COMP_USESS_DIR/xdg"
      printf "===XDG_INST===\n"
      complete -C "lightxdm-install --install-session "
      printf "===XDG_FROM===\n"
      complete -C "lightxdm-install --from-session "
      set -gx SESSION_ROOT "$COMP_SESS_DIR"
      printf "===ROOT===\n"
      complete -C "lightxdm-install --install-session "
      printf "===ROOT_FROM===\n"
      complete -C "lightxdm-install --from-session "
      set -gx USER_WAYLAND_SESSIONS_DIR "$COMP_USESS_DIR/custom_wl"
      printf "===USER_WL_ROOT===\n"
      complete -C "lightxdm-install --install-session "
      printf "===USER_WL_FROM===\n"
      complete -C "lightxdm-install --from-session "
      set -e SESSION_ROOT
      printf "===USER_WL_ALONE===\n"
      complete -C "lightxdm-install --install-session "
      set -e USER_WAYLAND_SESSIONS_DIR
      set -gx XDG_DATA_HOME rel_xdg
      printf "===REL_XDG===\n"
      complete -C "lightxdm-install --install-session "
      set -e XDG_DATA_HOME
      set -gx XSESSIONS_DIR "$COMP_SESS_DIR/usr/share/xsessions//"
      set -gx USER_XSESSIONS_DIR "$COMP_SESS_DIR/usr/share/xsessions"
      set -gx WAYLAND_SESSIONS_DIR "$COMP_SESS_DIR/usr/share/wayland-sessions"
      set -gx USER_WAYLAND_SESSIONS_DIR "$COMP_SESS_DIR/usr/share/wayland-sessions/"
      printf "===DEDUP===\n"
      complete -C "lightxdm-install --install-session "
    '
  )"
  comp_fish_user_rc=$?
  set -e
  comp_fish_user_report="$(comp_check_user_session_sections "$comp_fish_user_rc" "$comp_fish_user_out")"
  comp_usess_home_after="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"
  if [[ "$comp_usess_home_after" != "$comp_usess_home_before" ]]; then
    comp_fish_user_report+=" [HOME modified during fish completion]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_fish_user_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi
  if [[ -z "$comp_fish_user_report" ]]; then
    pass "fish completion for --install-session/--from-session scans user session dirs by XDG_DATA_HOME, HOME, and USER_* rules without sudo or HOME writes"
  else
    fail "fish completion user session dirs:$comp_fish_user_report"
  fi
else
  skip "fish completion for --install-session/--from-session user session dirs (fish missing)"
fi

# Start of every zsh row up to block (f): load _lightxdm and print what it offers instead of completing.
# shellcheck disable=SC2016  # expand inside child zsh
comp_zsh_load='
  fpath=("$COMP_ZSH_DIR" $fpath)
  autoload -Uz _lightxdm
  compadd() {
    while (( $# > 0 )); do
      case "$1" in
        --) shift; break ;;
        -*) shift ;;
        *) break ;;
      esac
    done
    (( $# > 0 )) && printf "%s\n" "$@"
  }
  _wanted() { shift 3; "$@" }
  # Like the real _path_files -/ -g <pattern>: the folders and the files that match.
  _path_files() {
    local f
    for f in *(N); do
      if [[ -d "$f" || "$f" == ${~3} ]]; then printf "%s\n" "$f"; fi
    done
  }
'

# (b) Zsh completion: lightxdm-install options, --setup-shell, --login-mode, --autostart-delay,
# --session-journal, --de (built-ins + custom), --install-session, and once-per-shell --help caching with compadd stubbed.
if comp_zsh_path="$(command -v zsh)"; then
  comp_zsh_b_report=""
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_b_out="$(
    cd "$comp_dir/cwd" || exit 1
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH" SESSION_ROOT="$comp_dir/sess"
    "$comp_zsh_path" -f -c "$comp_zsh_load"'
      print "===OPTS==="
      words=(lightxdm-install --); CURRENT=2; _lightxdm
      print "===SHELL==="
      words=(lightxdm-install --setup-shell ""); CURRENT=3; _lightxdm
      print "===LOGIN==="
      words=(lightxdm-install --login-mode ""); CURRENT=3; _lightxdm
      print "===DELAY==="
      words=(lightxdm-install --autostart-delay ""); CURRENT=3; _lightxdm
      print "===CWIN==="
      words=(lightxdm-install --crash-window ""); CURRENT=3; _lightxdm
      print "===JOURNAL==="
      words=(lightxdm-install --session-journal ""); CURRENT=3; _lightxdm
      print "===DISKPW==="
      words=(lightxdm-install --disk-password ""); CURRENT=3; _lightxdm
      print "===DE==="
      words=(lightxdm-install --de ""); CURRENT=3; _lightxdm
      print "===SESS==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      # Status 0 when only a file or only a session name matched.
      SESSION_ROOT=/nonexistent _lightxdm >/dev/null || exit 3
      _path_files() { return 1 }
      _lightxdm >/dev/null || exit 4
    '
  )"
  comp_zsh_b_rc=$?
  set -e

  comp_zsh_b_sec=""
  comp_zsh_b_opts=""
  comp_zsh_b_shell=""
  comp_zsh_b_login=""
  comp_zsh_b_delay=""
  comp_zsh_b_cwin=""
  comp_zsh_b_journal=""
  comp_zsh_b_diskpw=""
  comp_zsh_b_de=""
  comp_zsh_b_sess=""
  while IFS= read -r comp_zsh_line; do
    case "$comp_zsh_line" in
      ===OPTS=== | ===SHELL=== | ===LOGIN=== | ===DELAY=== | ===CWIN=== | ===JOURNAL=== | ===DISKPW=== | ===DE=== | ===SESS===)
        comp_zsh_b_sec="$comp_zsh_line"
        continue
        ;;
    esac
    [[ -n "$comp_zsh_line" ]] || continue
    case "$comp_zsh_b_sec" in
      ===OPTS===) comp_zsh_b_opts+="${comp_zsh_b_opts:+$'\n'}$comp_zsh_line" ;;
      ===SHELL===) comp_zsh_b_shell+="${comp_zsh_b_shell:+$'\n'}$comp_zsh_line" ;;
      ===LOGIN===) comp_zsh_b_login+="${comp_zsh_b_login:+$'\n'}$comp_zsh_line" ;;
      ===DELAY===) comp_zsh_b_delay+="${comp_zsh_b_delay:+$'\n'}$comp_zsh_line" ;;
      ===CWIN===) comp_zsh_b_cwin+="${comp_zsh_b_cwin:+$'\n'}$comp_zsh_line" ;;
      ===JOURNAL===) comp_zsh_b_journal+="${comp_zsh_b_journal:+$'\n'}$comp_zsh_line" ;;
      ===DISKPW===) comp_zsh_b_diskpw+="${comp_zsh_b_diskpw:+$'\n'}$comp_zsh_line" ;;
      ===DE===) comp_zsh_b_de+="${comp_zsh_b_de:+$'\n'}$comp_zsh_line" ;;
      ===SESS===) comp_zsh_b_sess+="${comp_zsh_b_sess:+$'\n'}$comp_zsh_line" ;;
    esac
  done <<<"$comp_zsh_b_out"

  if [[ $comp_zsh_b_rc -ne 0 ]]; then
    comp_zsh_b_report+=" [rc=$comp_zsh_b_rc]"
  else
    mapfile -t comp_zsh_got_opts <<<"$comp_zsh_b_opts"
    for comp_opt in "${comp_expected_install_opts[@]}"; do
      if ! grep -Fxq -- "$comp_opt" <<<"$comp_zsh_b_opts"; then
        comp_zsh_b_report+=" [missing $comp_opt]"
      fi
    done
    if grep -Fxq -- "--no-polkit-rule" <<<"$comp_zsh_b_opts"; then
      comp_zsh_b_report+=" [unexpected deprecated --no-polkit-rule]"
    fi
    if [[ ${#comp_zsh_got_opts[@]} -ne ${#comp_expected_install_opts[@]} ]]; then
      comp_zsh_b_report+=" [opt count: got ${#comp_zsh_got_opts[@]}, expected ${#comp_expected_install_opts[@]}]"
    fi

    mapfile -t comp_zsh_got_shell <<<"$comp_zsh_b_shell"
    for comp_val in zsh fish auto none remove; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_zsh_b_shell"; then
        comp_zsh_b_report+=" [--setup-shell missing $comp_val]"
      fi
    done
    if [[ ${#comp_zsh_got_shell[@]} -ne 5 ]]; then
      comp_zsh_b_report+=" [--setup-shell count=${#comp_zsh_got_shell[@]}]"
    fi

    mapfile -t comp_zsh_got_login <<<"$comp_zsh_b_login"
    for comp_val in password preset-user autologin; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_zsh_b_login"; then
        comp_zsh_b_report+=" [--login-mode missing $comp_val]"
      fi
    done
    if [[ ${#comp_zsh_got_login[@]} -ne 3 ]]; then
      comp_zsh_b_report+=" [--login-mode count=${#comp_zsh_got_login[@]}]"
    fi

    if [[ "$comp_zsh_b_delay" != "off" ]]; then
      comp_zsh_b_report+=" [--autostart-delay got '$comp_zsh_b_delay', expected 'off']"
    fi
    if [[ "$comp_zsh_b_cwin" != "default" ]]; then
      comp_zsh_b_report+=" [--crash-window got '$comp_zsh_b_cwin', expected 'default']"
    fi

    mapfile -t comp_zsh_got_journal <<<"$comp_zsh_b_journal"
    for comp_val in on off; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_zsh_b_journal"; then
        comp_zsh_b_report+=" [--session-journal missing $comp_val]"
      fi
    done
    if [[ ${#comp_zsh_got_journal[@]} -ne 2 ]]; then
      comp_zsh_b_report+=" [--session-journal count=${#comp_zsh_got_journal[@]}]"
    fi

    mapfile -t comp_zsh_got_diskpw <<<"$comp_zsh_b_diskpw"
    for comp_val in on off; do
      if ! grep -Fxq -- "$comp_val" <<<"$comp_zsh_b_diskpw"; then
        comp_zsh_b_report+=" [--disk-password missing $comp_val]"
      fi
    done
    if [[ ${#comp_zsh_got_diskpw[@]} -ne 2 ]]; then
      comp_zsh_b_report+=" [--disk-password count=${#comp_zsh_got_diskpw[@]}]"
    fi

    for comp_de in plasma gnome xfce lxqt lxde mate cinnamon budgie i3 myx11 mywl; do
      if ! grep -Fxq -- "$comp_de" <<<"$comp_zsh_b_de"; then
        comp_zsh_b_report+=" [--de missing $comp_de]"
      fi
    done
    if grep -Fxq -- "xfce.broken" <<<"$comp_zsh_b_de"; then
      comp_zsh_b_report+=" [--de offered xfce.broken]"
    fi
    comp_zsh_xfce_count="$(grep -Fxc -- "xfce" <<<"$comp_zsh_b_de" || true)"
    if [[ "$comp_zsh_xfce_count" != "1" ]]; then
      comp_zsh_b_report+=" [--de xfce count=$comp_zsh_xfce_count]"
    fi

    for comp_sess in sub local-wm.desktop openbox.desktop sway.desktop; do
      if ! grep -Fxq -- "$comp_sess" <<<"$comp_zsh_b_sess"; then
        comp_zsh_b_report+=" [--install-session missing $comp_sess]"
      fi
    done
    if grep -Fxq -- "notes.txt" <<<"$comp_zsh_b_sess"; then
      comp_zsh_b_report+=" [--install-session offered notes.txt]"
    fi
  fi

  : >"$comp_help_log"
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_cache_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f -c "$comp_zsh_load"'
      words=(lightxdm-install --); CURRENT=2; _lightxdm >/dev/null
      words=(lightxdm-install --login-mode ""); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_cache_rc=$?
  set -e
  if [[ $comp_zsh_cache_rc -ne 0 || "$comp_zsh_cache_out" != $'password\npreset-user\nautologin' || "$(<"$comp_help_log")" != "--help" ]]; then
    comp_zsh_b_report+=" [cache check: rc=$comp_zsh_cache_rc, out=$comp_zsh_cache_out, log=$(tr '\n' ';' <"$comp_help_log")]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_zsh_b_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi

  if [[ -z "$comp_zsh_b_report" ]]; then
    pass "zsh completion for lightxdm-install covers all ${#comp_expected_install_opts[@]} parse_install_args options, values, --de, sessions, and --help caching without sudo"
  else
    fail "zsh completion lightxdm-install:$comp_zsh_b_report"
  fi
else
  skip "zsh completion for lightxdm-install options, values, --de, sessions, and --help caching (zsh missing)"
fi

if comp_zsh_path="$(command -v zsh)"; then
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_user_out="$(
    cd "$comp_usess_dir/cwd" || exit 1
    export HOME="$comp_usess_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      COMP_USESS_DIR="$comp_usess_dir" COMP_SESS_DIR="$comp_dir/sess" \
      PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    unset SESSION_ROOT XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_XSESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    "$comp_zsh_path" -f -c "$comp_zsh_load"'
      export XDG_DATA_HOME="$COMP_USESS_DIR/xdg"
      print "===XDG_INST==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      print "===XDG_FROM==="
      words=(lightxdm-install --from-session ""); CURRENT=3; _lightxdm
      export SESSION_ROOT="$COMP_SESS_DIR"
      print "===ROOT==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      print "===ROOT_FROM==="
      words=(lightxdm-install --from-session ""); CURRENT=3; _lightxdm
      export USER_WAYLAND_SESSIONS_DIR="$COMP_USESS_DIR/custom_wl"
      print "===USER_WL_ROOT==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      print "===USER_WL_FROM==="
      words=(lightxdm-install --from-session ""); CURRENT=3; _lightxdm
      unset SESSION_ROOT
      print "===USER_WL_ALONE==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      unset USER_WAYLAND_SESSIONS_DIR
      export XDG_DATA_HOME="rel_xdg"
      print "===REL_XDG==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
      unset XDG_DATA_HOME
      export XSESSIONS_DIR="$COMP_SESS_DIR/usr/share/xsessions//"
      export USER_XSESSIONS_DIR="$COMP_SESS_DIR/usr/share/xsessions"
      export WAYLAND_SESSIONS_DIR="$COMP_SESS_DIR/usr/share/wayland-sessions"
      export USER_WAYLAND_SESSIONS_DIR="$COMP_SESS_DIR/usr/share/wayland-sessions/"
      print "===DEDUP==="
      words=(lightxdm-install --install-session ""); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_user_rc=$?
  set -e
  comp_zsh_user_report="$(comp_check_user_session_sections "$comp_zsh_user_rc" "$comp_zsh_user_out")"
  comp_usess_home_after="$(cd "$comp_usess_dir/home" && find . | LC_ALL=C sort)"
  if [[ "$comp_usess_home_after" != "$comp_usess_home_before" ]]; then
    comp_zsh_user_report+=" [HOME modified during zsh completion]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_zsh_user_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi
  if [[ -z "$comp_zsh_user_report" ]]; then
    pass "zsh completion for --install-session/--from-session scans user session dirs by XDG_DATA_HOME, HOME, and USER_* rules without sudo or HOME writes"
  else
    fail "zsh completion user session dirs:$comp_zsh_user_report"
  fi
else
  skip "zsh completion for --install-session/--from-session user session dirs (zsh missing)"
fi

# (c) Fish sibling files and zsh #compdef complete lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (<username> gives users).
if comp_fish_path="$(command -v fish)"; then
  comp_fish_c_report=""
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_uninst="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c 'set -p fish_complete_path "$COMP_FISH_DIR"; complete -C "lightxdm-uninstall --"'
  )"
  comp_fish_uninst_rc=$?
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_update="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c 'set -p fish_complete_path "$COMP_FISH_DIR"; complete -C "lightxdm-update --"'
  )"
  comp_fish_update_rc=$?
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_values="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" PATH="$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c 'set -p fish_complete_path "$COMP_FISH_DIR"; complete -C "lightxdm-update --dotfile-updates "'
  )"
  comp_fish_values_rc=$?
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_auto="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_GETENT_LOG="$comp_user_getent_log" COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      printf "===OPTS===\n"
      complete -C "lightxdm-autologin --"
      printf "===USER===\n"
      complete -C "lightxdm-autologin a"
    '
  )"
  comp_fish_auto_rc=$?
  # Bare-name sibling sourcing in an untrusted directory must never load lightxdm-install.fish from CWD.
  comp_fish_decoy_dir="$comp_dir/decoy_fish"
  rm -rf "$comp_fish_decoy_dir"
  mkdir -p "$comp_fish_decoy_dir"
  cp -- "$REPO_ROOT/completions/fish/lightxdm-uninstall.fish" "$comp_fish_decoy_dir/lightxdm-uninstall.fish"
  printf 'echo decoy >"%s/decoy-ran"\nfunction __lightxdm_complete; echo decoy; end\n' "$comp_fish_decoy_dir" >"$comp_fish_decoy_dir/lightxdm-install.fish"
  comp_fish_bare="$(
    cd "$comp_fish_decoy_dir" || exit 1
    export HOME="$comp_dir/home"
    "$comp_fish_path" --no-config -c 'source lightxdm-uninstall.fish; if functions -q __lightxdm_complete; echo defined; else; echo undefined; end'
  )"
  comp_fish_bare_rc=$?
  set -e

  comp_fish_uninst_clean="$(cut -f1 <<<"$comp_fish_uninst")"
  mapfile -t comp_fish_uninst_arr <<<"$comp_fish_uninst_clean"
  if [[ $comp_fish_uninst_rc -ne 0 || ${#comp_fish_uninst_arr[@]} -ne 4 ]]; then
    comp_fish_c_report+=" [uninstall rc=$comp_fish_uninst_rc out=$comp_fish_uninst]"
  else
    for comp_opt in --keyring-only --dry-run --json --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_fish_uninst_clean" || comp_fish_c_report+=" [uninstall missing $comp_opt]"
    done
  fi

  comp_fish_update_clean="$(cut -f1 <<<"$comp_fish_update")"
  mapfile -t comp_fish_update_arr <<<"$comp_fish_update_clean"
  if [[ $comp_fish_update_rc -ne 0 || ${#comp_fish_update_arr[@]} -ne 4 ]]; then
    comp_fish_c_report+=" [update rc=$comp_fish_update_rc out=$comp_fish_update]"
  else
    for comp_opt in --dry-run --non-interactive --dotfile-updates --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_fish_update_clean" || comp_fish_c_report+=" [update missing $comp_opt]"
    done
  fi
  if [[ $comp_fish_values_rc -ne 0 ||
    "$(cut -f1 <<<"$comp_fish_values" | LC_ALL=C sort)" != $'accept\ndiff\ndismiss\ninteractive' ]]; then
    comp_fish_c_report+=" [update --dotfile-updates rc=$comp_fish_values_rc out=$comp_fish_values]"
  fi

  comp_fish_auto_sec=""
  comp_fish_auto_opts=""
  comp_fish_auto_users=""
  while IFS= read -r comp_fish_line; do
    case "$comp_fish_line" in
      ===OPTS=== | ===USER===)
        comp_fish_auto_sec="$comp_fish_line"
        continue
        ;;
    esac
    comp_fish_word="${comp_fish_line%%$'\t'*}"
    [[ -n "$comp_fish_word" ]] || continue
    case "$comp_fish_auto_sec" in
      ===OPTS===) comp_fish_auto_opts+="${comp_fish_auto_opts:+$'\n'}$comp_fish_word" ;;
      ===USER===) comp_fish_auto_users+="${comp_fish_auto_users:+$'\n'}$comp_fish_word" ;;
    esac
  done <<<"$comp_fish_auto"
  mapfile -t comp_fish_auto_arr <<<"$comp_fish_auto_opts"
  if [[ $comp_fish_auto_rc -ne 0 || ${#comp_fish_auto_arr[@]} -ne 7 ]]; then
    comp_fish_c_report+=" [autologin rc=$comp_fish_auto_rc out=$comp_fish_auto]"
  else
    for comp_opt in --preset-user --picture --disable --require-password --status --json --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_fish_auto_opts" || comp_fish_c_report+=" [autologin missing $comp_opt]"
    done
    # The stub getent of block (d): alice is eligible, aroot has UID 0.
    if ! grep -Fxq -- "alice" <<<"$comp_fish_auto_users" || grep -Fxq -- "aroot" <<<"$comp_fish_auto_users"; then
      comp_fish_c_report+=" [autologin <username> failed: $comp_fish_auto_users]"
    fi
  fi

  if [[ $comp_fish_bare_rc -ne 0 || "$comp_fish_bare" != "undefined" || -e "$comp_fish_decoy_dir/decoy-ran" ]]; then
    comp_fish_c_report+=" [bare loader: rc=$comp_fish_bare_rc, out=$comp_fish_bare, decoy ran: $([[ -e "$comp_fish_decoy_dir/decoy-ran" ]] && echo yes || echo no)]"
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_fish_c_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi

  if [[ -z "$comp_fish_c_report" ]]; then
    pass "fish sibling completion files complete lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (including <username>) safely"
  else
    fail "fish sibling completion files:$comp_fish_c_report"
  fi
else
  skip "fish sibling completion files for lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (fish missing)"
fi

if comp_zsh_path="$(command -v zsh)"; then
  comp_zsh_c_report=""
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_c_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_GETENT_LOG="$comp_user_getent_log" COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f -c "$comp_zsh_load"'
      # Offers UID 0, like the real one: the rows below fail if _lightxdm calls it.
      _users() { compadd -- aroot }
      print "===UNINST==="
      words=(lightxdm-uninstall --); CURRENT=2; _lightxdm
      print "===UPDATE==="
      words=(lightxdm-update --); CURRENT=2; _lightxdm
      print "===VALUES==="
      words=(lightxdm-update --dotfile-updates ""); CURRENT=3; _lightxdm
      print "===AUTO==="
      words=(lightxdm-autologin --); CURRENT=2; _lightxdm
      print "===USER==="
      words=(lightxdm-autologin a); CURRENT=2; _lightxdm
      print "===OWNER==="
      words=(lightxdm-install --set-owner a); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_c_rc=$?
  set -e

  comp_zsh_c_sec=""
  comp_zsh_c_uninst=""
  comp_zsh_c_update=""
  comp_zsh_c_values=""
  comp_zsh_c_auto=""
  comp_zsh_c_user=""
  comp_zsh_c_owner=""
  while IFS= read -r comp_zsh_line; do
    case "$comp_zsh_line" in
      ===UNINST=== | ===UPDATE=== | ===VALUES=== | ===AUTO=== | ===USER=== | ===OWNER===)
        comp_zsh_c_sec="$comp_zsh_line"
        continue
        ;;
    esac
    [[ -n "$comp_zsh_line" ]] || continue
    case "$comp_zsh_c_sec" in
      ===UNINST===) comp_zsh_c_uninst+="${comp_zsh_c_uninst:+$'\n'}$comp_zsh_line" ;;
      ===UPDATE===) comp_zsh_c_update+="${comp_zsh_c_update:+$'\n'}$comp_zsh_line" ;;
      ===VALUES===) comp_zsh_c_values+="${comp_zsh_c_values:+$'\n'}$comp_zsh_line" ;;
      ===AUTO===) comp_zsh_c_auto+="${comp_zsh_c_auto:+$'\n'}$comp_zsh_line" ;;
      ===USER===) comp_zsh_c_user+="${comp_zsh_c_user:+$'\n'}$comp_zsh_line" ;;
      ===OWNER===) comp_zsh_c_owner+="${comp_zsh_c_owner:+$'\n'}$comp_zsh_line" ;;
    esac
  done <<<"$comp_zsh_c_out"

  if [[ $comp_zsh_c_rc -ne 0 ]]; then
    comp_zsh_c_report+=" [rc=$comp_zsh_c_rc]"
  else
    mapfile -t comp_zsh_uninst_arr <<<"$comp_zsh_c_uninst"
    if [[ ${#comp_zsh_uninst_arr[@]} -ne 4 ]]; then
      comp_zsh_c_report+=" [uninstall count=${#comp_zsh_uninst_arr[@]}]"
    fi
    for comp_opt in --keyring-only --dry-run --json --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_zsh_c_uninst" || comp_zsh_c_report+=" [uninstall missing $comp_opt]"
    done

    mapfile -t comp_zsh_update_arr <<<"$comp_zsh_c_update"
    if [[ ${#comp_zsh_update_arr[@]} -ne 4 ]]; then
      comp_zsh_c_report+=" [update count=${#comp_zsh_update_arr[@]}]"
    fi
    for comp_opt in --dry-run --non-interactive --dotfile-updates --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_zsh_c_update" || comp_zsh_c_report+=" [update missing $comp_opt]"
    done
    if [[ "$(LC_ALL=C sort <<<"$comp_zsh_c_values")" != $'accept\ndiff\ndismiss\ninteractive' ]]; then
      comp_zsh_c_report+=" [update --dotfile-updates got: $comp_zsh_c_values]"
    fi

    mapfile -t comp_zsh_auto_arr <<<"$comp_zsh_c_auto"
    if [[ ${#comp_zsh_auto_arr[@]} -ne 7 ]]; then
      comp_zsh_c_report+=" [autologin count=${#comp_zsh_auto_arr[@]}]"
    fi
    for comp_opt in --preset-user --picture --disable --require-password --status --json --help; do
      grep -Fxq -- "$comp_opt" <<<"$comp_zsh_c_auto" || comp_zsh_c_report+=" [autologin missing $comp_opt]"
    done

    if ! grep -Fxq -- "alice" <<<"$comp_zsh_c_user" || grep -Fxq -- "aroot" <<<"$comp_zsh_c_user"; then
      comp_zsh_c_report+=" [autologin <username> failed: $comp_zsh_c_user]"
    fi
    if ! grep -Fxq -- "alice" <<<"$comp_zsh_c_owner" || grep -Fxq -- "aroot" <<<"$comp_zsh_c_owner"; then
      comp_zsh_c_report+=" [--set-owner <user> failed: $comp_zsh_c_owner]"
    fi
  fi
  if [[ -s "$comp_sudo_log" ]]; then
    comp_zsh_c_report+=" [sudo invoked: $(<"$comp_sudo_log")]"
  fi

  if [[ -z "$comp_zsh_c_report" ]]; then
    pass "zsh completion covers lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (including <username> and --set-owner <user>)"
  else
    fail "zsh completion sibling commands:$comp_zsh_c_report"
  fi
else
  skip "zsh completion for lightxdm-uninstall, lightxdm-update, and lightxdm-autologin (zsh missing)"
fi

# (d) A decoy lightxdm-install on a relative PATH entry or typed path is never executed by fish or zsh.
if comp_fish_path="$(command -v fish)"; then
  rm -f "$comp_exec_dir/decoy-exec-ran"
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_decoy_out="$(
    cd "$comp_exec_dir" || exit 1
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_FISH_DIR="$REPO_ROOT/completions/fish"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      printf "path:%s\n" (complete -C "./lightxdm-install --" | string join " ")
      set -gx PATH . $PATH
      printf "relpath:%s\n" (complete -C "lightxdm-install --" | string join " ")
    '
  )"
  comp_fish_decoy_rc=$?
  set -e
  if [[ $comp_fish_decoy_rc -eq 0 && "$comp_fish_decoy_out" == $'path:\nrelpath:' && ! -e "$comp_exec_dir/decoy-exec-ran" ]]; then
    pass "fish completion never executes a decoy lightxdm-install via typed path or relative PATH entry"
  else
    fail "fish decoy launcher guard (rc=$comp_fish_decoy_rc, out=$comp_fish_decoy_out, decoy ran: $([[ -e "$comp_exec_dir/decoy-exec-ran" ]] && echo yes || echo no))"
  fi
else
  skip "fish completion never executes a decoy lightxdm-install on relative PATH (fish missing)"
fi

if comp_zsh_path="$(command -v zsh)"; then
  rm -f "$comp_exec_dir/decoy-exec-ran"
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_decoy_out="$(
    cd "$comp_exec_dir" || exit 1
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_ZSH_DIR="$REPO_ROOT/completions/zsh"
    "$comp_zsh_path" -f -c "$comp_zsh_load"'
      words=(./lightxdm-install --); CURRENT=2
      printf "path:%s\n" "$(_lightxdm)"
      PATH=.
      words=(lightxdm-install --); CURRENT=2
      printf "relpath:%s\n" "$(_lightxdm)"
    '
  )"
  comp_zsh_decoy_rc=$?
  set -e
  if [[ $comp_zsh_decoy_rc -eq 0 && "$comp_zsh_decoy_out" == $'path:\nrelpath:' && ! -e "$comp_exec_dir/decoy-exec-ran" ]]; then
    pass "zsh completion never executes a decoy lightxdm-install via typed path or relative PATH entry"
  else
    fail "zsh decoy launcher guard (rc=$comp_zsh_decoy_rc, out=$comp_zsh_decoy_out, decoy ran: $([[ -e "$comp_exec_dir/decoy-exec-ran" ]] && echo yes || echo no))"
  fi
else
  skip "zsh completion never executes a decoy lightxdm-install on relative PATH (zsh missing)"
fi

# (e) Mutation check: removing one option line from stub --help drops it from both fish and zsh.
if comp_fish_path="$(command -v fish)"; then
  comp_fish_e_report=""
  : >"$comp_help_log"
  set +e
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_drop_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=drop \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c 'set -p fish_complete_path "$COMP_FISH_DIR"; complete -C "lightxdm-install --"'
  )"
  comp_fish_drop_rc=$?
  # shellcheck disable=SC2016  # expand inside child fish
  comp_fish_add_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=add \
      COMP_FISH_DIR="$REPO_ROOT/completions/fish" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_fish_path" --no-config -c '
      set -p fish_complete_path "$COMP_FISH_DIR"
      printf "===OPT===\n"
      complete -C "lightxdm-install --synt"
      printf "===VAL===\n"
      complete -C "lightxdm-install --synthetic-flag "
    '
  )"
  comp_fish_add_rc=$?
  set -e
  comp_fish_drop_clean="$(cut -f1 <<<"$comp_fish_drop_out")"
  if [[ $comp_fish_drop_rc -ne 0 ]] || grep -Fxq -- "--setup-gpg" <<<"$comp_fish_drop_clean" ||
    ! grep -Fxq -- "--setup-shell" <<<"$comp_fish_drop_clean"; then
    comp_fish_e_report+=" [drop --setup-gpg rc=$comp_fish_drop_rc]"
  fi
  comp_fish_add_clean="$(cut -f1 <<<"$comp_fish_add_out")"
  if [[ $comp_fish_add_rc -ne 0 ]] || ! grep -Fxq -- "--synthetic-flag" <<<"$comp_fish_add_clean" ||
    ! grep -Fxq -- "alpha" <<<"$comp_fish_add_clean" || ! grep -Fxq -- "beta" <<<"$comp_fish_add_clean"; then
    comp_fish_e_report+=" [add --synthetic-flag rc=$comp_fish_add_rc out=$comp_fish_add_out]"
  fi
  if [[ -z "$comp_fish_e_report" ]]; then
    pass "fish completion tracks --help option removal and addition dynamically"
  else
    fail "fish completion --help mutation:$comp_fish_e_report"
  fi
else
  skip "fish completion tracks --help option removal and addition (fish missing)"
fi

if comp_zsh_path="$(command -v zsh)"; then
  comp_zsh_e_report=""
  : >"$comp_help_log"
  set +e
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_drop_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=drop \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f -c "$comp_zsh_load"'
      words=(lightxdm-install --); CURRENT=2; _lightxdm
    '
  )"
  comp_zsh_drop_rc=$?
  # shellcheck disable=SC2016  # expand inside child zsh
  comp_zsh_add_out="$(
    export HOME="$comp_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_HELP_LOG="$comp_help_log" COMP_REAL_BIN="$REPO_ROOT/bin" COMP_MUTATE_MODE=add \
      COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" \
      PATH="$comp_dir/mut_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f -c "$comp_zsh_load"'
      print "===OPT==="
      words=(lightxdm-install --); CURRENT=2; _lightxdm
      print "===VAL==="
      words=(lightxdm-install --synthetic-flag ""); CURRENT=3; _lightxdm
    '
  )"
  comp_zsh_add_rc=$?
  set -e
  if [[ $comp_zsh_drop_rc -ne 0 ]] || grep -Fxq -- "--setup-gpg" <<<"$comp_zsh_drop_out" ||
    ! grep -Fxq -- "--setup-shell" <<<"$comp_zsh_drop_out"; then
    comp_zsh_e_report+=" [drop --setup-gpg rc=$comp_zsh_drop_rc]"
  fi
  if [[ $comp_zsh_add_rc -ne 0 ]] || ! grep -Fxq -- "--synthetic-flag" <<<"$comp_zsh_add_out" ||
    ! grep -Fxq -- "alpha" <<<"$comp_zsh_add_out" || ! grep -Fxq -- "beta" <<<"$comp_zsh_add_out"; then
    comp_zsh_e_report+=" [add --synthetic-flag rc=$comp_zsh_add_rc out=$comp_zsh_add_out]"
  fi
  if [[ -z "$comp_zsh_e_report" ]]; then
    pass "zsh completion tracks --help option removal and addition dynamically"
  else
    fail "zsh completion --help mutation:$comp_zsh_e_report"
  fi
else
  skip "zsh completion tracks --help option removal and addition (zsh missing)"
fi

# (f) Fish and zsh user completion follow the bash account rules of block (d) on the same getent fixture. The
# completion files are copied with /etc/passwd pointed at a fixture, so the fallback never reads the host's accounts.
comp_acct_dir="$comp_dir/acct"
rm -rf "$comp_acct_dir"
mkdir -p "$comp_acct_dir/home" "$comp_acct_dir/fail_bin"
cp -R -- "$REPO_ROOT/completions" "$comp_acct_dir/completions"
# Fails after one line, with a message: neither may reach the user.
printf '#!/bin/sh\necho "rpart:x:1000:1000::/home/rp:/bin/bash"\necho "getent: failed" >&2\nexit 2\n' >"$comp_acct_dir/fail_bin/getent"
chmod 755 "$comp_acct_dir/fail_bin/getent"
# No newline at the end: the last line must still be read.
printf '%s\n%s\n%s\n%s\n%s\n%s' 'root:x:0:0::/root:/bin/bash' 'rtoor:x:00:0::/root:/bin/bash' \
  'rsvc:x:990:990::/:/usr/bin/nologin' 'rbad@realm:x:1003:1003::/home/rb:/bin/bash' 'rshort:x' \
  'rita:x:1000:1000:Rita, R:/home/rita:/bin/bash' >"$comp_acct_dir/passwd"
sed -i "s#/etc/passwd#$comp_acct_dir/passwd#g" \
  "$comp_acct_dir/completions/zsh/_lightxdm" "$comp_acct_dir/completions/fish/lightxdm-install.fish"
comp_acct_expected=$'===AUTO===\na.b-c_d\naIdris\nalice\n===PRESET===\na.b-c_d\naIdris\nalice\n===OWNER===\na.b-c_d\naIdris\nabad@realm\nafalse\nagit\nalice\nasvc'
comp_acct_expected+=$'\n===FAIL_AUTO===\nrita\n===FAIL_OWNER===\nrbad@realm\nrita\nrsvc'
comp_acct_expected+=$'\n===REL_AUTO===\nrita\n===REL_OWNER===\nrbad@realm\nrita\nrsvc\n===STATE==='
# shellcheck disable=SC2016  # expand inside child fish
comp_acct_fish='
  set -p fish_complete_path "$COMP_SRC/fish"
  set -l base $PATH
  set -l before
  set -l after
  set -l name
  set before (set -n)
  set -gx PATH $COMP_ACCT_BIN $base
  printf "===AUTO===\n"; complete -C "lightxdm-autologin a" | sort
  printf "===PRESET===\n"; complete -C "lightxdm-autologin --preset-user a" | sort
  printf "===OWNER===\n"; complete -C "lightxdm-install --set-owner a" | sort
  set -gx PATH $COMP_FAIL_BIN $base
  printf "===FAIL_AUTO===\n"; complete -C "lightxdm-autologin r" | sort
  printf "===FAIL_OWNER===\n"; complete -C "lightxdm-install --set-owner r" | sort
  set -gx PATH . $COMP_FAIL_BIN $base
  printf "===REL_AUTO===\n"; complete -C "lightxdm-autologin r" | sort
  printf "===REL_OWNER===\n"; complete -C "lightxdm-install --set-owner r" | sort
  printf "===STATE===\n"
  set after (set -n)
  for name in $after
    contains -- $name $before; or string match -q "__lightxdm_help_cache_*" $name; or echo $name
  end
'
# shellcheck disable=SC2016  # expand inside child zsh
comp_acct_zsh='
  fpath=("$COMP_SRC/zsh" $fpath)
  autoload -Uz _lightxdm
  # Like the real compadd: keep the words that start with PREFIX and fail when none is left.
  compadd() { shift; set -- "${(M@)@:#${PREFIX:-}*}"; (( $# )) && print -rl -- "$@" }
  # Like the real _wanted: it fills the array that its second word names.
  _wanted() { set -A "$2" -J -default-; shift 3; "$@" }
  base="$PATH"
  typeset -a before after
  words=(lightxdm-autologin a); CURRENT=2
  : "${commands[sh]}" "${functions[compadd]}"
  before=("${(f)$(typeset +m \*; setopt)}")
  PATH="$COMP_ACCT_BIN:$base"
  print "===AUTO==="; _lightxdm | sort
  _lightxdm >/dev/null
  words=(lightxdm-autologin --preset-user a); CURRENT=3
  print "===PRESET==="; _lightxdm | sort
  words=(lightxdm-install --set-owner a); CURRENT=3
  print "===OWNER==="; _lightxdm | sort
  PATH="$COMP_FAIL_BIN:$base"
  words=(lightxdm-autologin r); CURRENT=2
  print "===FAIL_AUTO==="; _lightxdm | sort
  words=(lightxdm-install --set-owner r); CURRENT=3
  print "===FAIL_OWNER==="; _lightxdm | sort
  # zsh resolves getent past a relative PATH entry by itself; the hash entry makes $commands name ./getent.
  PATH=".:$COMP_FAIL_BIN:$base"; hash getent=./getent
  words=(lightxdm-autologin r); CURRENT=2
  print "===REL_AUTO==="; _lightxdm | sort
  words=(lightxdm-install --set-owner r); CURRENT=3
  print "===REL_OWNER==="; _lightxdm | sort
  print "===STATE==="
  after=("${(f)$(typeset +m \*; setopt)}")
  after=("${(@)after:|before}")
  print -rl -- "${(@)after:#*_LIGHTXDM_HELP_CACHE}"
  # Status 0 without a match would stop zsh from trying its next completer.
  words=(lightxdm-autologin zz); CURRENT=2; PREFIX=zz
  if _lightxdm; then print "status 0 without a match"; fi
'
for comp_acct_sh in fish zsh; do
  comp_acct_name="$comp_acct_sh completion offers the same accounts as bash for [--preset-user] <username> and --set-owner, falls back without root, ignores relative getent, and leaves shell state alone"
  if ! comp_acct_path="$(command -v "$comp_acct_sh")"; then
    skip "$comp_acct_name ($comp_acct_sh missing)"
    continue
  fi
  comp_acct_args=(-f -c "$comp_acct_zsh")
  [[ "$comp_acct_sh" == zsh ]] || comp_acct_args=(--no-config -c "$comp_acct_fish")
  rm -f "$comp_user_decoy_dir/decoy-ran"
  set +e
  comp_acct_out="$(
    cd "$comp_user_decoy_dir" || exit 1
    export HOME="$comp_acct_dir/home" LIGHTXDM_DIR="$REPO_ROOT" COMP_SUDO_LOG="$comp_sudo_log" \
      COMP_GETENT_LOG="$comp_acct_dir/getent.log" COMP_SRC="$comp_acct_dir/completions" \
      COMP_ACCT_BIN="$comp_user_dir/bin" COMP_FAIL_BIN="$comp_acct_dir/fail_bin" LC_ALL=C \
      XDG_CONFIG_HOME="$comp_acct_dir/state/config" XDG_CACHE_HOME="$comp_acct_dir/state/cache" \
      XDG_DATA_HOME="$comp_acct_dir/state/data" PATH="$comp_acct_dir/fail_bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_acct_path" "${comp_acct_args[@]}" 2>"$comp_acct_dir/err"
  )"
  comp_acct_rc=$?
  set -e
  if [[ $comp_acct_rc -eq 0 && "$comp_acct_out" == "$comp_acct_expected" && ! -s "$comp_acct_dir/err" &&
    ! -e "$comp_user_decoy_dir/decoy-ran" && ! -s "$comp_sudo_log" && -z "$(ls -A "$comp_acct_dir/home")" ]]; then
    pass "$comp_acct_name"
  else
    fail "$comp_acct_name (rc=$comp_acct_rc, decoy ran: $([[ -e "$comp_user_decoy_dir/decoy-ran" ]] && echo yes || echo no), sudo=$(<"$comp_sudo_log"), home=$(ls -A "$comp_acct_dir/home"), err=$(<"$comp_acct_dir/err"), out=$comp_acct_out)"
  fi
done

# (g) Zsh completion in a real terminal: the stand-ins of the rows above cannot show how _files and the completion system
# treat what _lightxdm hands them.
comp_pty_name="zsh completion in a real terminal completes session names, files, and shortened paths without an error on the screen, and corrects words"
if ! comp_zsh_path="$(command -v zsh)"; then
  skip "$comp_pty_name (zsh missing)"
elif ! "$comp_zsh_path" -f -c 'zmodload zsh/zpty' 2>/dev/null; then
  skip "$comp_pty_name (zsh/zpty module missing)"
else
  comp_pty_dir="$comp_dir/pty"
  rm -rf "$comp_pty_dir"
  mkdir -p "$comp_pty_dir/home" "$comp_pty_dir/xsessions" "$comp_pty_dir/cwd/some/deep"
  : >"$comp_pty_dir/xsessions/mine-wm.desktop"
  : >"$comp_pty_dir/cwd/some/nested-wm.desktop"
  : >"$comp_pty_dir/cwd/some/notes.txt"
  : >"$comp_pty_dir/cwd/openbox.txt"
  : >"$comp_pty_dir/cwd/some/deep/inner-wm.desktop"
  cat >"$comp_pty_dir/rc.zsh" <<'EOF'
PROMPT="% " LISTMAX=999
setopt no_beep
fpath=("$COMP_ZSH_DIR" $fpath)
autoload -Uz compinit
compinit -D -u
show-line() { print -r -- "$BUFFER" >"$COMP_PTY_DIR/line"; BUFFER="" }
zle -N show-line
bindkey "^T" show-line
zle-line-init() { : >"$COMP_PTY_DIR/ready" }
zle -N zle-line-init
EOF
  # No fixed sleep decides a result: the shell says through two files that it reads keys and what TAB left on the line.
  cat >"$comp_pty_dir/drive.zsh" <<'EOF'
zmodload zsh/zpty
screen=""
await() {
  local buf="" deadline=$(( SECONDS + 120 ))
  until "$@"; do
    if (( SECONDS >= deadline )); then
      print -r -- "no answer: $*, screen: ${(V)screen}"
      exit 1
    fi
    # A full terminal buffer would stop the shell.
    while zpty -rt pty buf 2>/dev/null; do screen+="$buf"; done
    sleep 0.05
  done
}
enter() { rm -f "$COMP_PTY_DIR/ready"; zpty -w pty "$1"; await test -e "$COMP_PTY_DIR/ready" }
tab() {
  rm -f "$COMP_PTY_DIR/line"
  zpty -wn pty "lightxdm-install $1"$'\t\x14'
  await test -s "$COMP_PTY_DIR/line"
  print -r -- "$1 -> [${$(<"$COMP_PTY_DIR/line")#lightxdm-install }]"
}
screen_ended() { [[ "$screen" == *END-OF-SCREEN* ]] }
zpty pty "${(q)COMP_ZSH_PATH} -f -i"
enter '. "$COMP_PTY_DIR/rc.zsh"'
tab "--install-session open"
tab "--from-session mi"
tab "--install-session some/n"
tab "--from-session so/d/i"
enter "zstyle ':completion:*' completer _complete _approximate"
tab "--setup-gpx"
tab "--de plazma"
tab "--login-mode passwort"
tab "--from-session minr-wm"
tab "--from-session some/n"
tab "--set-owner alixe"
enter "zstyle ':completion:*' completer _complete; zstyle ':completion:*' matcher-list '' 'm:{a-zA-Z}={A-Za-z}'"
tab "--SETUP-G"
tab "--de PL"
tab "--login-mode PASS"
tab "--from-session MI"
tab "--set-owner ALI"
enter 'print END-OF-""SCREEN'
await screen_ended
[[ "$screen" != *"no matches found"* ]] || print -r -- "error on the screen: ${(V)screen}"
EOF
  comp_pty_want='--install-session open -> [--install-session openbox.desktop ]
--from-session mi -> [--from-session mine-wm.desktop ]
--install-session some/n -> [--install-session some/nested-wm.desktop ]
--from-session so/d/i -> [--from-session some/deep/inner-wm.desktop ]
--setup-gpx -> [--setup-gpg ]
--de plazma -> [--de plasma ]
--login-mode passwort -> [--login-mode password ]
--from-session minr-wm -> [--from-session mine-wm.desktop ]
--from-session some/n -> [--from-session some/nested-wm.desktop ]
--set-owner alixe -> [--set-owner alice ]
--SETUP-G -> [--setup-gpg ]
--de PL -> [--de plasma ]
--login-mode PASS -> [--login-mode password ]
--from-session MI -> [--from-session mine-wm.desktop ]
--set-owner ALI -> [--set-owner alice ]'
  set +e
  comp_pty_out="$(
    cd "$comp_pty_dir/cwd" || exit 1
    unset XSESSIONS_DIR WAYLAND_SESSIONS_DIR USER_WAYLAND_SESSIONS_DIR XDG_DATA_HOME
    export HOME="$comp_pty_dir/home" ZDOTDIR="$comp_pty_dir/home" TERM=dumb LC_ALL=C LIGHTXDM_DIR="$REPO_ROOT" \
      COMP_SUDO_LOG="$comp_sudo_log" COMP_ZSH_DIR="$REPO_ROOT/completions/zsh" COMP_ZSH_PATH="$comp_zsh_path" \
      COMP_PTY_DIR="$comp_pty_dir" SESSION_ROOT="$comp_dir/sess" USER_XSESSIONS_DIR="$comp_pty_dir/xsessions" \
      COMP_GETENT_LOG="$comp_user_getent_log" PATH="$comp_user_dir/bin:$comp_dir/bin:$REPO_ROOT/bin:$PATH"
    "$comp_zsh_path" -f "$comp_pty_dir/drive.zsh" </dev/null 2>&1
  )"
  comp_pty_rc=$?
  set -e
  if [[ $comp_pty_rc -eq 0 && "$comp_pty_out" == "$comp_pty_want" && ! -s "$comp_sudo_log" &&
    -z "$(ls -A "$comp_pty_dir/home")" ]]; then
    pass "$comp_pty_name"
  else
    fail "$comp_pty_name (rc=$comp_pty_rc, sudo=$(<"$comp_sudo_log"), home=$(ls -A "$comp_pty_dir/home"), out=$comp_pty_out)"
  fi
fi

# (h) The same steps in bash, zsh and fish with stand-in launchers: --help lines with a short and a long form, a --help that
# prints nothing or fails, session folders that hold a directory and the same name, accounts with and without getent, a
# typed path. In a step, NAME=value sets a variable and anything else is a command line. Nothing may stay behind in the
# user's shell or reach the terminal.
comp_step_dir="$comp_dir/steps"
rm -rf "$comp_step_dir"
mkdir -p "$comp_step_dir"/{bin,cwd,getent,x/lx-dir.desktop,wl,ux/lx-dir.desktop,uwl} \
  "$comp_step_dir/root/usr/share/xsessions" "$comp_step_dir/home/.config/lightxdm/.xinitrc-dir" \
  "$comp_step_dir/home/.local/share/xsessions"
touch "$comp_step_dir"/home/.config/lightxdm/{.xinitrc-kde,.xinitrc-own,.wayland-session-own} \
  "$comp_step_dir/root/usr/share/xsessions/lx-root.desktop" \
  "$comp_step_dir"/x/lx-{a,both}.desktop "$comp_step_dir"/wl/lx-{both,c}.desktop \
  "$comp_step_dir"/ux/lx-{both,d}.desktop "$comp_step_dir"/uwl/lx-{both,e}.desktop \
  "$comp_step_dir/home/.local/share/xsessions/lx-home.desktop"
printf '%s\n' 'rbad@realm:x:1003:1003::/home/rb:/bin/bash' 'rita:x:1000:1000::/home/rita:/bin/bash' \
  'rita:x:1001:1001::/home/rita2:/bin/bash' 'root:x:0:0::/root:/bin/bash' >"$comp_step_dir/passwd"
# PATH holds nothing else during the steps, so the stand-ins use only what sh has built in.
cat >"$comp_step_dir/bin/lightxdm-install" <<'EOF'
#!/bin/sh
[ "$COMP_HELP" != empty ] || exit 0
case "${0##*/}" in
  lightxdm-install)
    printf '%s\n' 'Usage: lightxdm-install [options]' '  --de <id>  configure this desktop: kde newde, or another' \
      '  -e, --example <one|two>  a value' '  --install-session <path>  a session' '  -p, --plain  no value' \
      '  --set-owner <user>  an account'
    ;;
  lightxdm-autologin) printf '%s\n' 'Usage: lightxdm-autologin <username>' '  <username>  the account' ;;
  lightxdm-update) printf '%s\n' 'Usage: lightxdm-update [options]' '  -q, --quiet  no value' ;;
esac
[ "$COMP_HELP" != broken ]
EOF
ln -s lightxdm-install "$comp_step_dir/bin/lightxdm-autologin"
ln -s lightxdm-install "$comp_step_dir/bin/lightxdm-update"
# shellcheck disable=SC2016  # expand inside the stand-in
printf '#!/bin/sh\nwhile read -r line; do echo "$line"; done <"%s"\n' "$comp_step_dir/passwd" >"$comp_step_dir/getent/getent"
chmod +x "$comp_step_dir/bin/lightxdm-install" "$comp_step_dir/getent/getent"
cp -R -- "$REPO_ROOT/completions" "$comp_step_dir/completions"
sed -i "s#/etc/passwd#$comp_step_dir/passwd#g" \
  "$comp_step_dir/completions/zsh/_lightxdm" "$comp_step_dir/completions/fish/lightxdm-install.fish"
comp_step_want='COMP_HELP=empty
lightxdm-install --pl -> []
COMP_HELP=broken
lightxdm-install --pl -> []
COMP_HELP=
@/bin/lightxdm-install --pl -> []
lightxdm-install --pl -> [--plain]
lightxdm-install  -> [--de --example --install-session --plain --set-owner]
lightxdm-install --example  -> [one two]
lightxdm-install --plain --s -> [--set-owner]
lightxdm-install --de  -> [kde newde own]
lightxdm-install --install-session lx- -> [lx-home.desktop]
SESSION_ROOT=@/root/
lightxdm-install --install-session lx- -> [lx-root.desktop]
SESSION_ROOT=
XSESSIONS_DIR=@/x//
lightxdm-install --install-session lx- -> [lx-a.desktop lx-both.desktop]
XSESSIONS_DIR=
WAYLAND_SESSIONS_DIR=@/wl//
lightxdm-install --install-session lx- -> [lx-both.desktop lx-c.desktop]
XSESSIONS_DIR=@/x/
USER_XSESSIONS_DIR=@/ux/
USER_WAYLAND_SESSIONS_DIR=@/uwl//
lightxdm-install --install-session  -> [lx-a.desktop lx-both.desktop lx-c.desktop lx-d.desktop lx-e.desktop]
XSESSIONS_DIR=/
WAYLAND_SESSIONS_DIR=/
USER_XSESSIONS_DIR=/
USER_WAYLAND_SESSIONS_DIR=/
lightxdm-install --install-session lx- -> []
PATH=@/getent:@/bin
lightxdm-install --set-owner ri -> [rita]
lightxdm-install --set-owner  -> [rbad@realm rita]
lightxdm-autologin r -> [rita]
lightxdm-update r -> []
PATH=@/../acct/fail_bin:@/bin
lightxdm-install --set-owner  -> [rbad@realm rita]
lightxdm-autologin r -> [rita]
PATH=@/bin
lightxdm-install --set-owner  -> [rbad@realm rita]
lightxdm-autologin r -> [rita]
lightxdm-update r -> []
left behind: []'
comp_step_want="${comp_step_want//@\//"$comp_step_dir/"}"
sed -n '/^left behind/!s/ -> .*//; /^left behind/!p' <<<"$comp_step_want" >"$comp_step_dir/steps"
# compgen -u lists the accounts of the host, so a function answers in its place.
cat >"$comp_step_dir/drive.bash" <<'EOF'
source "$COMP_SRC/bash/lightxdm-install"
complete -p lightxdm-install >/dev/null
compgen() { if [[ "$1" == -u ]]; then printf '%s\n' rbad@realm rita root; else builtin compgen "$@"; fi; }
COMPREPLY=() COMP_WORDS=() COMP_CWORD=0 step="" after=""
[[ x =~ x ]] # creates BASH_REMATCH
declare -A before=()
while IFS= read -r step; do before["$step"]=1; done < <(builtin compgen -v)
while IFS= read -r step; do
  if [[ "$step" == *=* ]]; then export "${step?}"; echo "$step"; continue; fi
  mapfile -t -d ' ' COMP_WORDS < <(printf '%s ' "$step")
  COMP_CWORD=$(( ${#COMP_WORDS[@]} - 1 ))
  _lightxdm_complete "${COMP_WORDS[0]}"
  echo "$step -> [${COMPREPLY[*]}]"
done <"$COMP_STEPS"
while IFS= read -r step; do
  [[ -n "${before["$step"]+x}" || "$step" == _LIGHTXDM_HELP_CACHE ]] || after+="$step "
done < <(builtin compgen -v)
echo "left behind: [$after]"
EOF
cat >"$comp_step_dir/drive.zsh" <<'EOF'
fpath=("$COMP_SRC/zsh" $fpath)
autoload -Uz _lightxdm
compadd() { shift; got+=("${(@M)@:#${words[-1]}*}") }
_wanted() { set -A "$2" -J -default-; shift 3; "$@" }
typeset -a before after got words
typeset step CURRENT
: "${commands[sh]}" "${functions[compadd]}"
before=("${(f)$(typeset +m \*)}")
while IFS= read -r step; do
  if [[ "$step" == *=* ]]; then export "$step"; print -r -- "$step"; continue; fi
  words=("${(@s: :)step}") CURRENT=${#words} got=()
  _lightxdm
  print -r -- "$step -> [${(j: :)got}]"
done <"$COMP_STEPS"
after=("${(f)$(typeset +m \*)}")
after=("${(@)after:|before}")
print -r -- "left behind: [${(@)after:#*_LIGHTXDM_HELP_CACHE}]"
EOF
# In fish a name without set -l stays inside the function, unless the user has a global variable of that name.
cat >"$comp_step_dir/drive.fish" <<'EOF'
set -p fish_complete_path "$COMP_SRC/fish"
set -l user_names (string match -rag -- '\b(?:set(?: -[al]+)*(?: --)?|for) ([a-z_]+)' <"$COMP_SRC/fish/lightxdm-install.fish")
test (count $user_names) -ge 40; or echo "found only $user_names"
for user_name in $user_names
    set -g $user_name mine
end
set -l step_line
set -l names_left
set -l names_before
set names_before (set -n)
while read step_line
    if string match -q -- '*=*' "$step_line"
        set -l step_pair (string split -m1 = -- "$step_line")
        set -gx $step_pair[1] $step_pair[2]
        echo "$step_line"
        continue
    end
    set -l step_got (complete -C "$step_line" | string replace -r '\t.*' '')
    echo "$step_line -> [$step_got]"
end <"$COMP_STEPS"
for user_name in (set -n)
    if contains -- $user_name $user_names
        test "$$user_name" = mine; or set -a names_left $user_name
    else if not contains -- $user_name $names_before; and not string match -qr '^__lightxdm_help_cache_' -- $user_name
        set -a names_left $user_name
    end
end
echo "left behind: [$names_left]"
EOF
for comp_step_sh in bash zsh fish; do
  comp_step_name="$comp_step_sh completion reads short and long --help forms, session folders, and accounts without getent, and leaves nothing behind in the shell"
  if ! comp_step_path="$(command -v "$comp_step_sh")"; then
    skip "$comp_step_name ($comp_step_sh missing)"
    continue
  fi
  case "$comp_step_sh" in
    bash) comp_step_args=(--norc --noprofile) ;;
    zsh) comp_step_args=(-f) ;;
    fish) comp_step_args=(--no-config) ;;
  esac
  set +e
  comp_step_out="$(
    cd "$comp_step_dir/cwd" || exit 1
    export COMP_HELP="" SESSION_ROOT="" XSESSIONS_DIR="" WAYLAND_SESSIONS_DIR="" USER_XSESSIONS_DIR="" \
      USER_WAYLAND_SESSIONS_DIR="" XDG_DATA_HOME="" HOME="$comp_step_dir/home" LC_ALL=C \
      XDG_CONFIG_HOME="$comp_step_dir/state" XDG_CACHE_HOME="$comp_step_dir/state" \
      COMP_SRC="$comp_step_dir/completions" COMP_STEPS="$comp_step_dir/steps" PATH="$comp_step_dir/bin"
    "$comp_step_path" "${comp_step_args[@]}" "$comp_step_dir/drive.$comp_step_sh" 2>&1
  )"
  comp_step_rc=$?
  set -e
  if [[ $comp_step_rc -eq 0 && "$comp_step_out" == "$comp_step_want" ]]; then
    pass "$comp_step_name"
  else
    fail "$comp_step_name (rc=$comp_step_rc): $(diff <(echo "$comp_step_want") <(echo "$comp_step_out") || true)"
  fi
done
