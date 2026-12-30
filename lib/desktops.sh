#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/desktops.sh: Desktop detection, selection menus and package management

# Print dependencies no installed package provides. pacman returns 0 when all are satisfied and 127 when any are missing.
check_package_dependencies() {
  pacman -T -- "$@" 2>/dev/null
}

# Detect the installed desktop environment
detect_de() {
  local pair missing="" rc=0 found=0
  local pairs=(
    plasma-desktop:plasma
    gnome-shell:gnome
    xfce4-session:xfce
    lxqt-session:lxqt
    lxde-common:lxde
    mate-session-manager:mate
    cinnamon:cinnamon
    budgie-desktop:budgie
    i3-wm:i3
  )
  missing="$(check_package_dependencies "${pairs[@]%%:*}")" || rc=$?
  # 0: all are there. 127 with names: the others are. Without names there is no pacman, and any other status comes from a
  # database that pacman cannot read: neither tells of a desktop.
  if [[ $rc -eq 0 || ( $rc -eq 127 && -n "$missing" ) ]]; then
    for pair in "${pairs[@]}"; do
      if [[ $'\n'"$missing"$'\n' != *$'\n'"${pair%%:*}"$'\n'* ]]; then
        echo "${pair#*:}"
        found=1
      fi
    done
  fi
  if [[ $found -eq 0 ]]; then
    echo "unknown"
  fi
}

# Map a desktop id to its menu label
de_label() {
  case "$1" in
    plasma) echo "KDE Plasma" ;;
    gnome) echo "GNOME" ;;
    budgie) echo "Budgie" ;;
    xfce) echo "XFCE" ;;
    lxqt) echo "LXQt" ;;
    lxde) echo "LXDE" ;;
    mate) echo "MATE" ;;
    cinnamon) echo "Cinnamon" ;;
    i3) echo "i3" ;;
    *) echo "$1" ;;
  esac
}

# Run an interactive select menu for the given desktop ids
select_de_from_menu() {
  local prompt="$1"
  shift
  local ids=("$@")
  local options=() id label PS3 opt i
  for id in "${ids[@]}"; do
    label="$(de_label "$id")"
    options+=("$label")
  done
  options+=("Quit")

  PS3="$prompt"
  select opt in "${options[@]}"; do
    case "$opt" in
      "Quit")
        return 2
        ;;
      "")
        log "Invalid option $REPLY"
        ;;
      *)
        # Map the chosen label, not REPLY: select also accepts " 1" or "+1".
        for i in "${!ids[@]}"; do
          if [[ "${options[i]}" == "$opt" ]]; then
            echo "${ids[i]}"
            return 0
          fi
        done
        return 1
        ;;
    esac
  done
  return 1
}

# Prompt user to select a DE
prompt_de_selection() {
  local _CUSTOM_SESSION_ENTRIES=() _CUSTOM_SESSION_TYPES=() _CUSTOM_SESSION_NAMES=() _CUSTOM_SESSION_LABELS=()
  local _CUSTOM_SESSION_NO_STARTX="" ready=""
  log "No supported desktop environment detected."
  collect_ready_custom_sessions
  if [[ ${#_CUSTOM_SESSION_LABELS[@]} -gt 0 ]]; then
    printf -v ready '%s, ' "${_CUSTOM_SESSION_LABELS[@]}"
    log "Ready custom session(s) found: ${ready%, }. To set one up instead, choose Quit and run: $(script_cmd install.sh) --guided (or --list-sessions)."
  fi
  select_de_from_menu "Please select a desktop environment to install: " \
    xfce lxqt lxde mate cinnamon i3 plasma gnome budgie
}

# Prompt user to select among multiple detected DEs
prompt_detected_de_selection() {
  log "Multiple supported desktop environments detected: $*"
  select_de_from_menu "Please select a desktop environment to configure: " "$@"
}

# Print required packages for a desktop environment, one per line
list_packages() {
  local de="${1:-}" no_keyring=0
  if [[ "${2:-}" == "1" || "${2:-}" == "--no-keyring" ]]; then
    no_keyring=1
  fi
  local pkgs=()
  local base_pkgs=(xorg-server xorg-xinit udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc)

  case "$de" in
    plasma)
      base_pkgs=(udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc)
      pkgs=(plasma-desktop konsole dolphin kwallet-pam polkit-kde-agent)
      ;;
    gnome)
      base_pkgs=(udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc)
      pkgs=(gnome-shell gnome-session gnome-control-center nautilus gnome-terminal gnome-keyring)
      ;;
    xfce)
      pkgs=(xfce4 xfce4-session xfce4-terminal gnome-keyring polkit-gnome)
      ;;
    lxqt)
      pkgs=(lxqt xdg-utils lxterminal gnome-keyring lxqt-policykit)
      ;;
    lxde)
      pkgs=(lxde-common lxsession lxpanel openbox pcmanfm lxterminal gnome-keyring)
      ;;
    mate)
      pkgs=(mate mate-terminal gnome-keyring)
      ;;
    cinnamon)
      pkgs=(cinnamon gnome-terminal gnome-keyring)
      ;;
    budgie)
      base_pkgs=(udisks2 polkit gvfs gvfs-mtp gvfs-gphoto2 gvfs-afc)
      pkgs=(budgie-desktop gnome-terminal gnome-keyring)
      ;;
    i3)
      pkgs=(i3 xterm dex gnome-keyring polkit-gnome)
      ;;
    *)
      log "Unsupported desktop environment: $de"
      return 1
      ;;
  esac

  if [[ $no_keyring -eq 1 ]]; then
    local pkg filtered_pkgs=()
    for pkg in "${pkgs[@]}"; do
      case "$pkg" in
        gnome-keyring | kwallet-pam) ;;
        *) filtered_pkgs+=("$pkg") ;;
      esac
    done
    pkgs=("${filtered_pkgs[@]}")
  fi

  printf '%s\n' "${base_pkgs[@]}" "${pkgs[@]}"
}

# Return 0 if the newest sync database in PACMAN_DB_DIR is older than 7 days
pacman_sync_db_stale() {
  local pacman_db_dir="${1:-${PACMAN_DB_DIR:-/var/lib/pacman}}"
  local -a sync_dbs=()
  local db_f newest_mtime=0 db_mtime=0 now=0
  for db_f in "$pacman_db_dir/sync/"*.db; do
    [[ -f "$db_f" ]] && sync_dbs+=("$db_f")
  done
  [[ ${#sync_dbs[@]} -gt 0 ]] || return 1
  for db_f in "${sync_dbs[@]}"; do
    db_mtime="$(stat -c %Y "$db_f" 2>/dev/null || echo 0)"
    (( db_mtime > newest_mtime )) && newest_mtime="$db_mtime"
  done
  now="$(date +%s 2>/dev/null || echo 0)"
  if (( now > 0 && newest_mtime > 0 && now - newest_mtime > 604800 )); then
    return 0
  fi
  return 1
}

# Expand unsatisfied targets in the caller's array. A group can include members satisfied by an
# installed provider (i3lock-color for i3lock). Keep the original targets if either query fails.
resolve_package_groups() {
  local -n targets="$1"
  local resolved_out resolved_pkgs=() deptest_out deptest_status=0
  if [[ ${#targets[@]} -gt 0 ]] &&
    resolved_out="$(pacman -Sp -dd --needed --noconfirm --print-format %n -- "${targets[@]}" 2>/dev/null)"; then
    mapfile -t resolved_pkgs < <(printf '%s' "$resolved_out")
    deptest_out="$(check_package_dependencies "${resolved_pkgs[@]}")" || deptest_status=$?
    case $deptest_status in
      0) targets=() ;;
      127) mapfile -t targets <<<"$deptest_out" ;;
    esac
  fi
}

# Keep the X server that the package list $1 needs. SDDM, LightDM and LXDM bring it as a dependency, and pacman -Rs
# would take it away with the display manager that lightXDM has turned off. $2=1 only prints what would happen.
keep_x_server() {
  local preview="${2:-0}" x_server=""
  if grep -qx 'xorg-server' <<<"$1"; then
    x_server="$(pacman -Qdq -- xorg-server 2>/dev/null)" || :  # the installed name: xorg-server or its provider
  fi
  [[ -n "$x_server" ]] || return 0
  if [[ "$preview" -eq 1 ]]; then
    printf 'Would mark %s as explicitly installed, so that it stays when you remove an unused display manager\n' "$x_server"
    return 0
  fi
  log "Marking $x_server as explicitly installed, so that it stays when you remove an unused display manager."
  if sudo pacman -D --asexplicit -- "$x_server"; then
    update_note "Marked $x_server as explicitly installed"
  else
    log "WARNING: Could not mark $x_server. Run this before you remove a display manager: sudo pacman -D --asexplicit $x_server"
  fi
}

# Install required packages
install_packages() {
  local de="${1:-}" pkg_output pkgs=()
  pkg_output="$(list_packages "$@")" || exit 1
  mapfile -t pkgs <<<"$pkg_output"
  keep_x_server "$pkg_output"
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    update_packages "$de" "${pkgs[@]}"
    return
  fi

  log "Installing required packages for $de..."
  # --needed skips only same-name packages; one an installed provider satisfies (budgie-desktop-git
  # for budgie-desktop) would make the --noconfirm transaction fail on the conflict. A failed
  # deptest falls back to the full list.
  local todo=() deptest_out deptest_status=0
  deptest_out="$(check_package_dependencies "${pkgs[@]}")" || deptest_status=$?
  case $deptest_status in
    0) ;;
    127) mapfile -t todo <<<"$deptest_out" ;;
    *) todo=("${pkgs[@]}") ;;
  esac
  resolve_package_groups todo
  if [[ ${#todo[@]} -gt 0 ]]; then
    sudo pacman -S --needed --noconfirm "${todo[@]}" || {
      local pacman_status=$?
      if pacman_sync_db_stale; then
        log "sync database is older than 7 days — run sudo pacman -Syu, then re-run"
      fi
      return "$pacman_status"
    }
  fi
  RECORDED_PACKAGES=("${pkgs[@]}")
}

# Print "install <pkg>" for unsatisfied packages from newly listed targets, including group members.
# Print "missing <pkg>" for previously listed targets left uninstalled. With no saved list, only
# report missing targets.
update_package_plan() {
  local choices_file recorded_line="" pkg deptest_out deptest_status=0
  local -a recorded=() unsatisfied=() added=()
  choices_file="$(install_choices_file)"
  if install_choices_readable "$choices_file"; then
    recorded_line="$(sed -n 's/^packages=//p' "$choices_file" 2>/dev/null | tail -n 1)"
  fi
  read -r -a recorded <<<"$recorded_line"
  deptest_out="$(check_package_dependencies "$@")" || deptest_status=$?
  mapfile -t unsatisfied <<<"$deptest_out"
  for pkg in "$@"; do
    if [[ -n "$recorded_line" && " ${recorded[*]} " != *" $pkg "* ]]; then
      if [[ $deptest_status -ne 0 && ( $deptest_status -ne 127 || " ${unsatisfied[*]} " == *" $pkg "* ) ]]; then
        added+=("$pkg")
      fi
    elif [[ " ${unsatisfied[*]} " == *" $pkg "* ]] && ! pacman -Qg -- "$pkg" >/dev/null 2>&1; then
      printf 'missing %s\n' "$pkg"
    fi
  done
  resolve_package_groups added
  for pkg in "${added[@]}"; do
    # A member of a new group may itself be a previously listed package the user removed.
    if [[ " ${recorded[*]} " != *" $pkg "* ]]; then
      printf 'install %s\n' "$pkg"
    fi
  done
}

# --update installs only the packages this lightXDM version adds and never reinstalls one the user
# removed; it says which ones it leaves out and how to install them.
update_packages() {
  local de="$1" what pkg
  shift
  local -a added=() missing=()
  while read -r what pkg; do
    case "$what" in
      install) added+=("$pkg") ;;
      missing) missing+=("$pkg") ;;
    esac
  done < <(update_package_plan "$@")
  if [[ ${#missing[@]} -gt 0 ]]; then
    log "Not installed, so --update leaves them out: ${missing[*]} (lightXDM lists them for $de). Install them again with: sudo pacman -S --needed ${missing[*]}"
  fi
  if [[ ${#added[@]} -gt 0 ]]; then
    log "Installing the packages this lightXDM version adds for $de: ${added[*]}"
    sudo pacman -S --needed --noconfirm "${added[@]}" || {
      local pacman_status=$?
      if pacman_sync_db_stale; then
        log "sync database is older than 7 days — run sudo pacman -Syu, then re-run"
      fi
      return "$pacman_status"
    }
    update_note "Installed packages: ${added[*]}"
  else
    log "No new packages for $de."
  fi
  RECORDED_PACKAGES=("$@")
  local choices_file recorded_line="" full_pkg
  local -a recorded=() full_pkgs=()
  choices_file="$(install_choices_file)"
  if install_choices_readable "$choices_file"; then
    recorded_line="$(sed -n 's/^packages=//p' "$choices_file" 2>/dev/null | tail -n 1)"
  fi
  if [[ -n "$recorded_line" ]]; then
    read -r -a recorded <<<"$recorded_line"
    mapfile -t full_pkgs < <(list_packages "$de" 2>/dev/null || true)
    for full_pkg in "${full_pkgs[@]}"; do
      case "$full_pkg" in
        gnome-keyring | kwallet-pam)
          if [[ " ${recorded[*]} " == *" $full_pkg "* && " ${RECORDED_PACKAGES[*]} " != *" $full_pkg "* ]]; then
            RECORDED_PACKAGES+=("$full_pkg")
          fi
          ;;
      esac
    done
  fi
}
