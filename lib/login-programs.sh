#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/login-programs.sh: whether the programs of the next TTY1 login can open

# Print the path of program $1, a full path or a command name on the PATH of the login, when it is installed.
_login_program_path() {
  local path="$1"
  [[ "$path" == /* ]] || path="$(PATH="$HOME/.local/bin:$PATH" type -P -- "$path")" || return 1
  [[ -f "$path" && -x "$path" ]] && printf '%s\n' "$path"
}

# Print the paths of the programs that the login needs to become a desktop with start file $1, or with the one that the
# next login runs. Plugins are left out, because on a healthy desktop some of them fail the check of the loader.
login_core_programs() {
  local launcher root="${SESSION_ROOT:-}" shell cmd args path magic _SESSION_EXEC_LINE=""
  local -a programs=("$root"/usr/bin/{agetty,login})
  if shell="$(getent passwd "$(desktop_user)" 2>/dev/null)"; then
    shell="${shell##*:}"
    programs+=("${shell:-/bin/sh}")
  fi
  launcher="${1:-$(login_session_launcher)}" || launcher=""
  # When a start or login file brings its own libraries, the loader finds more there than here.
  if [[ -n "$launcher" ]] && ! grep -D skip -d skip -Eqs 'LD_(LIBRARY_PATH|PRELOAD)' -- "$launcher" "$root"/etc/{environment,profile} \
    "$root"/etc/profile.d/* "$HOME"/.{bash_profile,profile,zshenv,zprofile} "$HOME/.config/fish/config.fish"; then
    if [[ "${launcher##*/}" != @(.wayland-session|.wayland-session-*) ]]; then
      programs+=("$root/usr/bin/xinit")
      # ~/.xserverrc may start another server.
      [[ -f "$HOME/.xserverrc" && -r "$HOME/.xserverrc" ]] || programs+=("$root/usr/lib/Xorg")
    fi
    check_session_commands "$launcher" >/dev/null 2>&1 || :
    args="$_SESSION_EXEC_LINE"
    while read_session_program "$args" cmd args; do
      [[ "$cmd" != /* ]] || cmd="$root$cmd"
      if path="$(_login_program_path "$cmd")"; then
        # The start command of many desktops is a script.
        magic=""
        { IFS= read -r -N 2 magic <"$path"; } 2>/dev/null || :
        [[ "$magic" == '#!' ]] || programs+=("$path")
      fi
      case "${cmd##*/}" in
        plasma-dbus-run-session-if-needed) continue ;; # It runs its first argument.
        startplasma-wayland) programs+=(kwin_wayland plasmashell) ;;
        gnome-session) programs+=(gnome-shell) ;;
        startbudgielabwc) programs+=(labwc budgie-panel) ;;
        startxfce4) programs+=(xfce4-session xfwm4 xfdesktop xfce4-panel) ;;
        startlxqt) programs+=(lxqt-session lxqt-panel) ;;
        startlxde) programs+=(lxsession openbox lxpanel pcmanfm) ;;
        mate-session) programs+=(marco mate-panel caja) ;;
        cinnamon-session) programs+=(cinnamon) ;;
      esac
      break
    done
  fi
  for path in "${programs[@]}"; do
    _login_program_path "$path" || :
  done
}

# Print one line for each of these programs that cannot open: program, cause (library, version or symbol), library, what
# is missing in it and the file that asks for it, with tabs between and "-" for a field that the cause does not have.
login_program_faults() {
  local program out line kind library what by slow=0
  while IFS= read -r program; do
    # The login does not get the LD_LIBRARY_PATH of this shell. For a program that lacks something ldd ends with status 0
    # too, and any other status, the one of the time limit included, says nothing about the program.
    out="$(env -i PATH="$PATH" LC_ALL=C timeout -k 1 5 ldd -d -- "$program" 2>&1 </dev/null)" || {
      # On a network folder that does not answer each program would take as long.
      [[ $? -lt 124 ]] || ((++slow < 2)) || break
      continue
    }
    kind=""
    while IFS= read -r line; do
      # A lost library takes its versions and functions along, and a lost version its functions: name the first cause.
      case "$line" in
        $'\t'*' => not found')
          line="${line#$'\t'}"
          kind=library library="${line% => not found}" what="-" by="$program"
          break
          ;;
        "$program: "*": version \`"*"' not found (required by "*')')
          [[ "$kind" != version ]] || continue
          line="${line#"$program: "}"
          kind=version library="${line%%": version \`"*}" by="${line##*"' not found (required by "}"
          what="${line#*": version \`"}"
          what="${what%%"' not found (required by "*}" by="${by%)}"
          ;;
        'undefined symbol: '*$'\t('*')')
          [[ -z "$kind" ]] || continue
          line="${line#undefined symbol: }"
          kind=symbol library="-" what="${line%%[$',\t']*}" by="${line##*$'\t('}"
          by="${by%)}"
          ;;
      esac
    done <<<"$out"
    [[ -z "$kind" ]] || printf '%s\t%s\t%s\t%s\t%s\n' "$program" "$kind" "$library" "$what" "$by"
  done < <(login_core_programs "$@")
}

# Print the package that owns file $1, with its version. The pacman hook sets pam_probe_home and looks up nothing below
# it: no package owns a file there, and its server may not answer.
_login_file_package() {
  local owner
  [[ -z "${pam_probe_home:-}" || "$1" != "${pam_probe_home%/}"/* ]] || return 0
  owner="$(LC_ALL=C timeout -k 1 3 pacman -Qo -- "$1" 2>/dev/null)" || return 0
  [[ "$owner" != *" is owned by "* ]] || printf '%s\n' "${owner##* is owned by }"
}

# Read lines of login_program_faults and say in one sentence for each cause which programs it keeps from opening.
program_fault_texts() {
  local program kind library what by cause package text needs
  local -a causes=()
  local -A blocked=()
  while IFS=$'\t' read -r program kind library what by; do
    # Only for a function the file that asks for it tells something more.
    [[ "$kind" == symbol && "$by" != "$program" ]] || by=-
    cause="$kind"$'\t'"$library"$'\t'"$what"$'\t'"$by"
    [[ -n "${blocked[$cause]:-}" ]] || causes+=("$cause")
    package="$(_login_file_package "$program")"
    blocked[$cause]+="${blocked[$cause]:+, }${program##*/}${package:+ ($package)}"
  done
  for cause in "${causes[@]}"; do
    IFS=$'\t' read -r kind library what by <<<"$cause"
    text="${blocked[$cause]}" needs=needs
    [[ "$text" != *", "* ]] || text="${text%, *} and ${text##*, }" needs=need
    case "$kind" in
      library) text+=" $needs ${library##*/}, which is not installed." ;;
      version)
        package="$(_login_file_package "$library")"
        text+=" $needs $what of ${library##*/}, which ${package:-$library} does not have."
        ;;
      symbol)
        # The names of C++ functions can have hundreds of letters.
        [[ ${#what} -le 80 ]] || what="${what:0:80}..."
        if [[ "$by" == - ]]; then
          text+=" $needs the function $what, which no installed library has."
        else
          package="$(_login_file_package "$by")"
          text+=" cannot open: ${by##*/}${package:+ ($package)} needs the function $what, which no installed library has."
        fi
        ;;
    esac
    printf '%s\n' "$text"
  done
}

# Print a sentence for each cause that keeps programs of the login with start file $1, or with the next one, from opening.
login_program_problems() {
  login_program_faults "$@" | program_fault_texts
}
