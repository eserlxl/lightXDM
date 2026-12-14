#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/display-managers.sh: display-manager handover and rollback records

# Find unit $1's linked unit file: its entry in the first unit directory (/etc/systemd/system), which systemctl disable
# deletes along with the unit's other links, when that is a link whose target, read as systemd reads it (made absolute
# against the link's directory, the directories on its way resolved, its last component kept), lies outside the unit
# path (systemctl link, or systemctl enable /path). A unit whose first file lies further down the unit path (linked
# there by hand) keeps it through the disable, so the uninstall's enable finds it: it has none. Writes the link to $2
# and its target, made absolute, to $3, when given; returns 0 when systemctl link can put it back (the target is named
# after the unit and is not itself a link, as link refuses a linked unit file), 2 when it cannot, and 1 when the unit
# has no linked unit file. A template instance has none of its own: its disable keeps the template's file, which the
# uninstall's enable reuses.
# shortcut: an instance linked by hand with no template file in the unit path counts too; check for that file if such a
# layout turns up.
linked_unit_file() {
  local unit="$1" link_var="${2:-}" target_var="${3:-}" unit_dir unit_dirs=() link target resolved
  [[ "$unit" != *@?*.service ]] || return 1
  IFS=: read -r -a unit_dirs <<<"${SYSTEMD_UNIT_DIRS:-$SYSTEMD_DEFAULT_UNIT_DIRS}"
  link="${unit_dirs[0]}/$unit"
  [[ -L "$link" ]] || return 1
  IFS= read -r -d '' target < <(readlink -z -- "$link") || return 2
  [[ "$target" == /* ]] || target="${link%/*}/$target"
  IFS= read -r -d '' resolved < <(readlink -mz -- "${target%/*}/") || return 2
  resolved="${resolved%/}/${target##*/}"
  for unit_dir in "${unit_dirs[@]}"; do
    [[ "$resolved" != "$unit_dir"/* ]] || return 1
    # systemctl link refuses a path under the unit path, as a relative target joined to the link's directory always is:
    # such a target is given as systemd reads it.
    [[ "$target" != "$unit_dir"/* ]] || target="$resolved"
  done
  [[ -z "$link_var" ]] || printf -v "$link_var" '%s' "$link"
  [[ -z "$target_var" ]] || printf -v "$target_var" '%s' "$target"
  # The rollback record is one line per unit, with a tab before an optional absolute target.
  [[ "$target" == /* && "$target" != *[[:cntrl:]]* && "${target##*/}" == "$unit" &&
    -f "$target" && -s "$target" && ! -L "$target" ]] || return 2
}

# Only service names from the record are passed to systemctl. Keep this check in sync with load_dm_state_records in lib/uninstall-display-managers.sh.
valid_dm_unit() {
  local LC_ALL=C
  [[ "$1" == ?*.service && "$1" != -* && "$1" != *[!a-zA-Z0-9:_.@\\-]* ]]
}

recorded_dm_units() {
  local record unit
  while IFS= read -r record; do
    unit="${record%%$'\t'*}"
    if valid_dm_unit "$unit"; then
      printf '%s\n' "$unit"
    fi
  done <<<"$1"
}

# The first unit in record content $1 that fails valid_dm_unit, on which uninstall.sh refuses the whole record; returns
# 1 when there is none.
first_invalid_dm_record_unit() {
  local record unit
  while IFS= read -r record; do
    [[ -n "$record" ]] || continue
    unit="${record%%$'\t'*}"
    if ! valid_dm_unit "$unit"; then
      printf '%s\n' "$unit"
      return 0
    fi
  done <<<"$1"
  return 1
}

# Refuse a display-manager handover, before sudo and any disable, while record content $1 holds a unit uninstall.sh
# refuses (doctor's wording): the handover keeps that line, so uninstall.sh could restore none of the record.
check_dm_record_units() {
  local bad_unit bad_msg
  bad_unit="$(first_invalid_dm_record_unit "$1")" || return 0
  printf -v bad_msg '%s records the invalid unit name %q, so uninstall.sh refuses the file — edit or remove that line with sudo' "$DM_STATE_FILE" "$bad_unit"
  log "$bad_msg"
  return 1
}

# Refuse a display-manager handover while DM_STATE_FILE holds a unit uninstall.sh refuses and an enabled display
# manager would be disabled; --update disables no display manager.
check_dm_record_handover() {
  [[ "${UPDATE_RUN:-0}" != 1 ]] || return 0
  if [[ ! -L "${DM_STATE_FILE%/*}" && ! -L "$DM_STATE_FILE" &&
    -f "$DM_STATE_FILE" && -r "$DM_STATE_FILE" && -n "$(detect_enabled_dms)" ]]; then
    check_dm_record_units "$(<"$DM_STATE_FILE")" || return 1
  fi
}

# What disabling the enabled display managers among $2... deletes for good: each linked unit file that
# systemctl link cannot put back (linked_unit_file), written to $1 as 'disabling <unit> deletes <link> -> <target> for
# good, which systemctl link cannot restore', joined by '; '; empty when there is none.
display_manager_losses() {
  local losses_var="$1" lost_dm lost_link="" lost_target="" lost_rc lost=""
  shift
  for lost_dm in "$@"; do
    lost_rc=0
    linked_unit_file "$lost_dm.service" lost_link lost_target || lost_rc=$?
    if [[ $lost_rc -eq 2 && "$(systemctl is-enabled "$lost_dm.service" 2>/dev/null || true)" == enabled ]]; then
      lost+="${lost:+; }disabling $lost_dm.service deletes $lost_link -> $lost_target for good, which systemctl link cannot restore"
    fi
  done
  printf -v "$losses_var" '%s' "$lost"
}

check_display_manager_losses() {
  local dm_lost=""
  display_manager_losses dm_lost "$@"
  if [[ -n "$dm_lost" ]]; then
    log "Refusing display-manager handover: $dm_lost."
    return 1
  fi
}

# Upgrade a name-only record in place when disabling a linked unit. Publish the complete file
# before the disable so a failed write also preserves any earlier rollback entries.
record_disabled_unit() (
  local unit="$1" target="$2" record="$1" existing="" line found=0 kept=() content dir staged
  ensure_safe_state_dir "$DM_STATE_FILE" 1 || return 1
  [[ -z "$target" ]] || record+=$'\t'"$target"
  if ! sudo test -L "$DM_STATE_FILE" && sudo test -f "$DM_STATE_FILE"; then
    existing="$(sudo cat -- "$DM_STATE_FILE")" || return 1
    check_dm_record_units "$existing" || return 1
    while IFS= read -r line; do
      [[ -n "$line" ]] || continue
      if [[ "${line%%$'\t'*}" == "$unit" ]]; then
        found=1
        [[ -z "$target" ]] || line="$record"
      fi
      kept+=("$line")
    done <<<"$existing"
  fi
  [[ $found -eq 1 ]] || kept+=("$record")
  printf -v content '%s\n' "${kept[@]}"
  content="${content%$'\n'}"
  if [[ "$content" == "$existing" && -r "$DM_STATE_FILE" && "$(stat -c %a -- "$DM_STATE_FILE")" == 644 ]]; then
    return 0
  fi
  IFS= read -r -d '' dir < <(dirname -z -- "$DM_STATE_FILE") || return 1
  staged="$(sudo mktemp -- "$dir/.disabled-display-managers.XXXXXX")" || return 1
  trap 'sudo rm -f -- "$staged"' EXIT
  sudo install -Tm644 /dev/stdin "$staged" <<<"$content" || return 1
  sudo mv -Tf -- "$staged" "$DM_STATE_FILE" || return 1
  trap - EXIT
)

# Record a display manager before disabling it
record_and_disable_unit() {
  local unit="$1" unit_link="" unit_linked="" linked_rc=0
  valid_dm_unit "$unit" || { log "ERROR: Invalid display manager unit name: $unit"; return 1; }
  linked_unit_file "$unit" unit_link unit_linked || linked_rc=$?
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    # --update never undoes the user's choice: a display manager enabled again stays enabled.
    if [[ "${2:-0}" == 1 ]]; then
      printf 'Display manager: %s (stays enabled: --update)\n' "$unit"
    else
      # The command that turns the unit off, as the install would: the move of a display-manager.service link this
      # disable would delete for good or that is display-manager.service itself (the install stops on both); else the
      # disable, followed by the link-back of the unit's linked unit file when systemctl link can put it back.
      # Uninstall can re-enable the unit only if the install or --fix recorded it.
      local dm_off="run: sudo systemctl disable $unit" dm_fix="" dm_why=""
      if display_manager_unit_file "" dm_fix dm_why && [[ "$dm_why" == "disabling $unit "* ]]; then
        dm_why="disabling $unit would delete its link for good"
        [[ "$unit" != display-manager.service || $linked_rc -ne 0 ]] ||
          dm_why='graphical.target starts it by that name, so a disable and link-back would start it again'
        dm_off="move display-manager.service aside ($dm_why): ${dm_fix#move it aside with: }"
      elif [[ $linked_rc -eq 0 ]]; then
        printf -v dm_off 'run: sudo systemctl disable %s && sudo systemctl link -- %q' "$unit" "$unit_linked"
      elif [[ $linked_rc -eq 2 ]]; then
        dm_off="first point $unit_link directly at a regular unit file named $unit. systemctl link cannot restore $unit_link -> $unit_linked"
      fi
      log "$unit is enabled, so --update leaves it alone; while it is enabled, its login screen takes the display at boot instead of lightXDM's TTY1 login. To use lightXDM's login again, $dm_off"
    fi
    return 0
  fi
  if [[ $linked_rc -eq 2 ]]; then
    log "Refusing to disable $unit because systemctl link cannot restore $unit_link -> $unit_linked."
    return 1
  fi
  if [[ "${2:-0}" == 1 ]]; then
    if [[ $linked_rc -eq 0 ]]; then
      printf 'Display manager: %s (its linked unit file is linked back after the disable: sudo systemctl link -- %q)\n' "$unit" "$unit_linked"
    else
      printf 'Display manager: %s\n' "$unit"
    fi
    return 0
  fi
  record_disabled_unit "$unit" "$unit_linked" || return 1
  sudo systemctl disable "$unit" || return
  # The disable deleted the unit's link to its linked unit file in /etc/systemd/system too: linked back, uninstall.sh's
  # systemctl enable restores the unit.
  if [[ $linked_rc -eq 0 ]] && ! sudo systemctl link -- "$unit_linked"; then
    log "ERROR: Could not link $unit_linked back for $unit. Run sudo $(script_cmd uninstall.sh) to retry using $DM_STATE_FILE."
    return 1
  fi
  return 0
}

# A non-empty regular file at display-manager.service (a copied sddm.service, a hand-written kiosk unit) is a unit
# of its own that graphical.target starts at boot next to TTY1, as uninstall.sh reads it; no display manager can be
# disabled to stop it. An empty one is systemd's mask. A link there counts as well when systemd starts its target and
# that target is not enabled: disable_display_managers disables only an enabled target (whose systemctl disable
# removes every link that resolves to its name), as uninstall.sh's systemctl enable cannot recreate a link that no
# [Install] section names. That enable links back only the unit's own file in the unit path, so an enabled target counts
# as well when the disable would delete a link it could not restore: the link points out of the unit path to a file
# that is not the own file of the unit it resolves to (-ef, as uninstall.sh tests it), where the enable links the unit's
# own file instead, or nothing; or the unit's own file is a linked unit file (systemctl link, or systemctl enable /path)
# that systemctl link cannot put back once the disable deletes it (linked_unit_file). One it can put back is no stop:
# record_and_disable_unit links it back right after the disable, so the enable finds it; but display-manager.service
# itself counts as well, with its own reason: graphical.target wants that name, so linked back it would start again.
# systemd reads the link by its own target, made absolute, with the directories on its way resolved (links followed) and
# its last component kept. Inside the unit path that target is an alias, resolved by its name there: a plain .service
# name (systemd rejects a template or instance as this alias) that is not masked. A runtime mask ('masked-runtime') is
# gone at the next boot: when the unit's file declares Alias=display-manager.service (and is no linked unit file
# systemctl link cannot put back), unmasking it makes the unit enabled, which the install disables and uninstall.sh
# restores, so that is the remedy; every other target is moved aside. Outside the unit path, the link is a linked unit
# file that systemd loads as display-manager.service itself, whatever the target is named and however a unit of that
# name is masked. Writes what is there to $1, the remedy to $2, why disabling display managers does not settle it to $3
# and the unit that remedy unmasks to $4 (left as it is for a move), when given, for the messages.
display_manager_unit_file() {
  local out_var="${1:-}" fix_var="${2:-}" why_var="${3:-}" unmask_var="${4:-}" unit_target unit_final unit_name unit_dir
  local unit_dirs=() unit_file="" unit_state="" unit_linked="" in_path=0 relink=0 handover=0 linked_rc=0
  # Moved aside to a sibling with no unit suffix, which systemd ignores: systemctl disable and mask cannot change a unit
  # file there, and a link moved aside keeps its target on record for moving it back (uninstall.sh names that move).
  # systemd ignores the numbered .lightxdm-moved.~N~ backups too.
  [[ -z "$fix_var" ]] || printf -v "$fix_var" 'move it aside with: sudo %s && sudo systemctl daemon-reload' \
    "$(move_aside_cmd "$DISPLAY_MANAGER_LINK" .lightxdm-moved)"
  [[ -z "$why_var" ]] || printf -v "$why_var" 'disabling display managers cannot stop it'
  if [[ ! -L "$DISPLAY_MANAGER_LINK" ]]; then
    [[ -f "$DISPLAY_MANAGER_LINK" && -s "$DISPLAY_MANAGER_LINK" ]] || return 1
    [[ -z "$out_var" ]] || printf -v "$out_var" '%s is a unit file of its own that graphical.target starts at boot next to TTY1' "$DISPLAY_MANAGER_LINK"
    return 0
  fi
  unit_target="$(readlink -- "$DISPLAY_MANAGER_LINK" 2>/dev/null)" || return 1
  [[ "$unit_target" == /* ]] || unit_target="${DISPLAY_MANAGER_LINK%/*}/$unit_target"
  # A target right under / has an empty parent, which readlink fails on with no output: '/<name>' then.
  unit_target="$(readlink -m -- "${unit_target%/*}")/${unit_target##*/}"
  unit_final="$(readlink -f -- "$DISPLAY_MANAGER_LINK" 2>/dev/null || true)"
  IFS=: read -r -a unit_dirs <<<"${SYSTEMD_UNIT_DIRS:-$SYSTEMD_DEFAULT_UNIT_DIRS}"
  for unit_dir in "${unit_dirs[@]}"; do
    [[ "$unit_target" != "$unit_dir"/* ]] || in_path=1
  done
  # The unit: in the unit path, the alias's, by its target's name; out of it, the one systemctl is-enabled is asked
  # about below and disable_display_managers disables, by the name the link fully resolves to.
  unit_name="${unit_target##*/}"
  [[ $in_path -eq 1 ]] || unit_name="${unit_final##*/}"
  for unit_dir in "${unit_dirs[@]}"; do
    # -f and -s follow a link of that name out of the unit path, as systemd does; the first one is the unit's file.
    [[ -n "$unit_file" || ! -f "$unit_dir/$unit_name" || ! -s "$unit_dir/$unit_name" ]] || unit_file="$unit_dir/$unit_name"
  done
  linked_unit_file "$unit_name" "" unit_linked || linked_rc=$?
  [[ $linked_rc -ne 2 ]] || relink=1
  [[ "$unit_name" != display-manager.service ]] || relink=1
  if [[ $in_path -eq 0 ]]; then
    [[ -f "$DISPLAY_MANAGER_LINK" && -s "$DISPLAY_MANAGER_LINK" ]] || return 1
    [[ "$DISPLAY_MANAGER_LINK" -ef "$unit_file" ]] || relink=1
  else
    [[ -n "$unit_file" && "$unit_name" == *.service && "$unit_name" != *@* ]] || return 1
    unit_state="$(systemctl is-enabled "$unit_name" 2>/dev/null || true)"
    [[ "$unit_state" != masked ]] || return 1
  fi
  # An enabled target is disable_display_managers' to disable, by the name it and detect_enabled_dms test (1), and so is
  # one masked for this boot only once unmasked (2), when uninstall.sh can link it back.
  if [[ "$(systemctl is-enabled "${unit_final##*/}" 2>/dev/null || true)" == enabled ]]; then
    handover=1
  elif [[ "$unit_state" == masked-runtime ]] &&
    grep -Eq -- '^[[:space:]]*Alias[[:space:]]*=(.*[[:space:]])?display-manager\.service([[:space:]]|$)' "$unit_file" 2>/dev/null; then
    handover=2
  fi
  if [[ $handover -ne 0 && $relink -eq 1 ]]; then
    # Worded by what systemd starts: in the unit path, the unit's linked file, which systemctl link cannot put back.
    [[ $in_path -eq 0 ]] || printf -v unit_target '%s, whose unit file %s links to %s' "$unit_name" "$unit_file" "$unit_linked"
    [[ -z "$out_var" ]] || printf -v "$out_var" "%s links to %s, a unit file outside systemd's unit directories that graphical.target starts at boot next to TTY1" \
      "$DISPLAY_MANAGER_LINK" "$unit_target"
    [[ -z "$why_var" ]] || printf -v "$why_var" 'disabling %s would delete that link, and uninstall.sh could not link it back' "$unit_name"
    [[ -z "$why_var" || "$unit_name" != display-manager.service ]] ||
      printf -v "$why_var" 'disabling display-manager.service cannot hand the display over: graphical.target wants that name, so linked back it would start again'
    return 0
  fi
  [[ $handover -ne 1 ]] || return 1
  if [[ $handover -eq 2 ]]; then
    [[ -z "$out_var" ]] || printf -v "$out_var" '%s links to %s, which is masked for this boot only and starts again at the next boot' \
      "$DISPLAY_MANAGER_LINK" "$unit_name"
    [[ -z "$fix_var" ]] || printf -v "$fix_var" 'unmask it with: sudo systemctl unmask --runtime %q (or reboot without systemd.mask=%s)' \
      "$unit_name" "$unit_name"
    [[ -z "$unmask_var" ]] || printf -v "$unmask_var" '%s' "$unit_name"
    return 0
  fi
  [[ -z "$out_var" ]] || printf -v "$out_var" '%s links to %s, which is not enabled as a display manager but which graphical.target still starts at boot next to TTY1' \
    "$DISPLAY_MANAGER_LINK" "$unit_target"
  return 0
}

# Stop the install, its --dry-run and --fix before any change while that unit file or link is there; --update disables
# no display manager.
check_display_manager_unit_file() {
  local dm_unit_what="" dm_unit_fix="" dm_unit_why=""
  [[ "${UPDATE_RUN:-0}" != 1 ]] || return 0
  if display_manager_unit_file dm_unit_what dm_unit_fix dm_unit_why; then
    log "$dm_unit_what; $dm_unit_why."
    log "Re-run the installer once you $dm_unit_fix"
    return 1
  fi
  check_display_manager_losses "${DM_LIST[@]}"
}

# Disable any installed display managers
disable_display_managers() {
  local preview="${1:-0}"
  if [[ $preview -eq 0 && "${UPDATE_RUN:-0}" != 1 ]]; then
    log "Disabling any installed display managers..."
    ensure_safe_state_dir "$DM_STATE_FILE" 1 || return 1
  fi
  local dm dm_unit recorded_units unit_files
  local disabled_dms=()
  unit_files="$(systemctl list-unit-files || true)"
  for dm in "${DM_LIST[@]}"; do
    if [[ -n "$unit_files" ]] && grep -E -- "^[[:space:]]*${dm}\.service([[:space:]]|$)" <<<"$unit_files" >/dev/null; then
      if [[ "$(systemctl is-enabled "${dm}.service" 2>/dev/null || true)" == "enabled" ]]; then
        record_and_disable_unit "${dm}.service" "$preview" || return
        disabled_dms+=("$dm")
      fi
    fi
  done
  if [[ -L "$DISPLAY_MANAGER_LINK" ]] && dm_unit="$(readlink -f "$DISPLAY_MANAGER_LINK")"; then
    dm_unit="${dm_unit##*/}"
    dm="${dm_unit%.service}"
    if [[ " ${disabled_dms[*]} " != *" $dm "* ]] && [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
      record_and_disable_unit "$dm_unit" "$preview" || return
      disabled_dms+=("$dm")
    fi
  fi
  if [[ " ${disabled_dms[*]} " != *" ly@tty1 "* ]] && [[ "$(systemctl is-enabled ly@tty1.service 2>/dev/null || true)" == "enabled" ]]; then
    record_and_disable_unit "ly@tty1.service" "$preview" || return
    disabled_dms+=("ly@tty1")
  fi
  if [[ $preview -eq 1 ]]; then
    if [[ ${#disabled_dms[@]} -eq 0 ]]; then
      printf 'Display managers: none enabled\n'
    fi
    if [[ "${UPDATE_RUN:-0}" != 1 ]]; then
      printf 'Display-manager state file: %s\n' "$DM_STATE_FILE"
      if [[ -e "$DM_STATE_FILE" && ! -r "$DM_STATE_FILE" ]] ||
        { [[ ! -L "$(dirname -- "$DM_STATE_FILE")" && ! -L "$DM_STATE_FILE" ]] && pam_path_needs_sudo "$DM_STATE_FILE" 1; }; then
        printf '  existing records: unknown (needs root)\n'
      fi
    fi
    return 0
  fi
  # --update disabled nothing (record_and_disable_unit printed each enabled unit instead).
  if [[ "${UPDATE_RUN:-0}" == 1 ]]; then
    return 0
  fi
  if [[ ${#disabled_dms[@]} -gt 0 ]]; then
    display_manager_disabled=1
    log "Disabled display manager(s): ${disabled_dms[*]}"
    log "Your current session will not be interrupted."
  else
    log "No enabled display managers found."
  fi
  recorded_units=""
  if ! sudo test -L "$DM_STATE_FILE" && sudo test -f "$DM_STATE_FILE"; then
    recorded_units="$(sudo cat -- "$DM_STATE_FILE" 2>/dev/null)" || recorded_units=""
  fi
  while IFS= read -r dm_unit || [[ -n "$dm_unit" ]]; do
    if [[ -n "$dm_unit" ]] && systemctl is-active --quiet "$dm_unit"; then
      # shellcheck disable=SC2034  # install_main's local, read only in install.sh
      display_manager_disabled=1
      break
    fi
  done < <(recorded_dm_units "$recorded_units")
}

# Emit enabled display manager ids checked via systemctl (one per line).
detect_enabled_dms() {
  local dm dm_unit unit_files="" enabled_dms=()
  unit_files="$(systemctl list-unit-files 2>/dev/null || true)"
  for dm in "${DM_LIST[@]}"; do
    if [[ -n "$unit_files" ]] && grep -E -- "^[[:space:]]*${dm}\.service([[:space:]]|$)" <<<"$unit_files" >/dev/null; then
      if [[ "$(systemctl is-enabled "${dm}.service" 2>/dev/null || true)" == "enabled" ]]; then
        enabled_dms+=("$dm")
      fi
    fi
  done
  if [[ -L "$DISPLAY_MANAGER_LINK" ]] && dm_unit="$(readlink -f "$DISPLAY_MANAGER_LINK" 2>/dev/null || true)"; then
    dm_unit="${dm_unit##*/}"
    dm="${dm_unit%.service}"
    if [[ -n "$dm_unit" && " ${enabled_dms[*]} " != *" $dm "* ]] && [[ "$(systemctl is-enabled "$dm_unit" 2>/dev/null || true)" == "enabled" ]]; then
      enabled_dms+=("$dm")
    fi
  fi
  if [[ " ${enabled_dms[*]} " != *" ly@tty1 "* ]] && [[ "$(systemctl is-enabled ly@tty1.service 2>/dev/null || true)" == "enabled" ]]; then
    enabled_dms+=("ly@tty1")
  fi
  if [[ ${#enabled_dms[@]} -gt 0 ]]; then
    printf '%s\n' "${enabled_dms[@]}"
  fi
}

# Read the configured autologin user for display manager $1 into $2 (or stdout when omitted).
# Reads only regular, non-symlink, readable files at the known config paths without sudo.
# Returns 0 when a valid user is configured, 1 otherwise (leaving $2 empty).
dm_autologin_user() {
  local LC_ALL=C
  local dm="${1:-}" out_var="${2:-}" user="" conf_dir conf_file
  [[ -z "$out_var" ]] || printf -v "$out_var" '%s' ""

  local -a files=()
  case "$dm" in
    sddm)
      local -a conf_dirs=()
      read -r -a conf_dirs <<<"${SDDM_CONF_DIRS:-/usr/lib/sddm/sddm.conf.d /etc/sddm.conf.d}"
      for conf_dir in "${conf_dirs[@]}"; do
        conf_dir="${conf_dir%/}"
        [[ -n "$conf_dir" ]] || conf_dir="/"
        [[ ! -L "$conf_dir" && -d "$conf_dir" && -r "$conf_dir" && -x "$conf_dir" ]] || continue
        for conf_file in "$conf_dir"/*.conf; do
          [[ ! -L "$conf_file" && -f "$conf_file" && -r "$conf_file" ]] || continue
          files+=("$conf_file")
        done
      done
      conf_file="${SDDM_CONF:-/etc/sddm.conf}"
      if [[ ! -L "$conf_file" && -f "$conf_file" && -r "$conf_file" ]]; then
        files+=("$conf_file")
      fi
      ;;
    lightdm)
      conf_file="${LIGHTDM_CONF:-/etc/lightdm/lightdm.conf}"
      if [[ ! -L "$conf_file" && -f "$conf_file" && -r "$conf_file" ]]; then
        files+=("$conf_file")
      fi
      ;;
    gdm)
      conf_file="${GDM_CUSTOM_CONF:-/etc/gdm/custom.conf}"
      if [[ ! -L "$conf_file" && -f "$conf_file" && -r "$conf_file" ]]; then
        files+=("$conf_file")
      fi
      ;;
    lxdm)
      conf_file="${LXDM_CONF:-/etc/lxdm/lxdm.conf}"
      if [[ ! -L "$conf_file" && -f "$conf_file" && -r "$conf_file" ]]; then
        files+=("$conf_file")
      fi
      ;;
    *)
      return 1
      ;;
  esac

  [[ ${#files[@]} -gt 0 ]] || return 1

  local file line section key val gdm_enable="" gdm_user=""
  local section_re='^\[([^][]+)\]$'
  for file in "${files[@]}"; do
    section=""
    {
      while IFS= read -r line || [[ -n "$line" ]]; do
        line="${line%$'\r'}"
        line="${line#"${line%%[![:space:]]*}"}"
        line="${line%"${line##*[![:space:]]}"}"
        [[ -n "$line" && "$line" != \#* && "$line" != \;* ]] || continue
        if [[ "$line" == \[* ]]; then
          if [[ "$line" =~ $section_re ]]; then
            section="${BASH_REMATCH[1]}"
          else
            section=""
          fi
          continue
        fi
        [[ "$line" == *=* ]] || continue
        key="${line%%=*}"
        val="${line#*=}"
        key="${key%"${key##*[![:space:]]}"}"
        val="${val#"${val%%[![:space:]]*}"}"
        val="${val%"${val##*[![:space:]]}"}"
        case "$dm:$section:$key" in
          sddm:Autologin:User) user="$val" ;;
          lightdm:"Seat:*":autologin-user | lightdm:SeatDefaults:autologin-user) user="$val" ;;
          gdm:daemon:AutomaticLoginEnable) gdm_enable="${val,,}" ;;
          gdm:daemon:AutomaticLogin) gdm_user="$val" ;;
          lxdm:base:autologin) user="$val" ;;
        esac
      done <"$file"
    } 2>/dev/null || true
  done

  if [[ "$dm" == gdm ]]; then
    if [[ "$gdm_enable" == true ]]; then
      user="$gdm_user"
    else
      user=""
    fi
  fi

  # Allow only portable passwd usernames (spelled out so locale ranges never drift).
  if [[ -z "$user" || "$user" == -* || "$user" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    return 1
  fi

  if [[ -n "$out_var" ]]; then
    printf -v "$out_var" '%s' "$user"
  else
    printf '%s\n' "$user"
  fi
  return 0
}
