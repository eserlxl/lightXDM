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

# Describe why the visible DM_STATE_FILE cannot be used for a display-manager handover: a real directory at the
# destination (which mv -Tf cannot replace and uninstall.sh refuses) or a readable regular record holding a unit
# uninstall.sh refuses. Writes the problem to $1 and the remedy to $2 when given, returning 0 when a blocker is found
# and 1 otherwise. Symlinks at the parent or leaf are skipped so existing leaf-symlink replacement semantics stay intact.
dm_record_handover_issue() {
  local issue_var="${1:-}" fix_var="${2:-}" dm_dir="." bad_unit=""
  [[ -z "$issue_var" ]] || printf -v "$issue_var" '%s' ""
  [[ -z "$fix_var" ]] || printf -v "$fix_var" '%s' ""
  if [[ "$DM_STATE_FILE" == */* ]]; then
    dm_dir="${DM_STATE_FILE%/*}"
    [[ -n "$dm_dir" ]] || dm_dir="/"
  fi
  [[ ! -L "$dm_dir" && ! -L "$DM_STATE_FILE" ]] || return 1
  if [[ -d "$DM_STATE_FILE" ]]; then
    [[ -z "$issue_var" ]] || printf -v "$issue_var" '%s is a directory, so lightXDM cannot save rollback records' "$DM_STATE_FILE"
    [[ -z "$fix_var" ]] || printf -v "$fix_var" 'move it aside with: sudo %s' "$(move_aside_cmd "$DM_STATE_FILE" .lightxdm-moved)"
    return 0
  fi
  if [[ -f "$DM_STATE_FILE" && -r "$DM_STATE_FILE" ]] &&
    bad_unit="$(first_invalid_dm_record_unit "$(<"$DM_STATE_FILE")")"; then
    [[ -z "$issue_var" ]] || printf -v "$issue_var" '%s records the invalid unit name %q, so uninstall.sh refuses the file' "$DM_STATE_FILE" "$bad_unit"
    [[ -z "$fix_var" ]] || printf -v "$fix_var" '%s' 'edit or remove that line with sudo'
    return 0
  fi
  return 1
}

# Refuse a display-manager handover while DM_STATE_FILE is a real directory or holds a unit uninstall.sh refuses and an
# enabled display manager would be disabled; --update disables no display manager.
check_dm_record_handover() {
  local dm_issue="" dm_fix=""
  [[ "${UPDATE_RUN:-0}" != 1 ]] || return 0
  if dm_record_handover_issue dm_issue dm_fix && [[ -n "$(detect_enabled_dms)" ]]; then
    log "$dm_issue${dm_fix:+ — $dm_fix}"
    return 1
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

# Record unit $1 as it is now, at the end and without an earlier line for it, because uninstall.sh starts with the last
# line: with the target $2 of its linked unit file, or by name alone when it has none, as its name is then enough for
# uninstall.sh to enable it. A target from an earlier handover may be gone. Publish the complete file before the disable
# so a failed write also preserves any earlier rollback entries.
record_disabled_unit() (
  local unit="$1" target="$2" record="$1" existing="" line kept=() content dir staged
  ensure_safe_state_dir "$DM_STATE_FILE" 1 || return 1
  [[ -z "$target" ]] || record+=$'\t'"$target"
  if ! sudo test -L "$DM_STATE_FILE" && sudo test -f "$DM_STATE_FILE"; then
    existing="$(sudo cat -- "$DM_STATE_FILE")" || return 1
    check_dm_record_units "$existing" || return 1
    while IFS= read -r line; do
      [[ -n "$line" && "${line%%$'\t'*}" != "$unit" ]] || continue
      kept+=("$line")
    done <<<"$existing"
  fi
  kept+=("$record")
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
  if [[ "${install_login:-}" == --password-login ]] ||
    { [[ "${install_login:-}" != --autologin ]] && ! check_active_autologin_dropin >/dev/null; }; then
    local LOGIN_PATH_STATE=live LOGIN_PATH_REASON="" auth_preview
    [[ "${2:-0}" != 1 ]] || inspect_login_pam_path 1
    case "$LOGIN_PATH_STATE" in
      live) require_login_pam_file && check_login_pam_auth 0 || return 1 ;;
      missing) printf 'PAM authentication: %s\n  missing (installation would stop)\n' "$LOGIN_FILE"; return 1 ;;
      invalid) log "ERROR: $LOGIN_PATH_REASON; lightXDM will not create it."; return 1 ;;
      needs-root) printf 'PAM authentication: %s\n  unknown (needs root)\n' "$LOGIN_FILE" ;;
      ok) auth_preview="$(check_login_pam_auth 1)" ||
        { printf 'PAM authentication: %s\n%s\n' "$LOGIN_FILE" "$auth_preview"; return 1; } ;;
    esac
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
  # Before the first boot nothing runs, and in a chroot is-active answers 0 for every unit.
  # shellcheck disable=SC2034  # install_main's local, read only in install.sh
  ! system_is_offline || display_manager_disabled=0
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

# Populate caller array $2 with readable, non-symlink config files for display manager $1 in precedence order.
# Returns 0 for known display managers (even when no files exist), 1 for unknown display managers.
_dm_config_files() {
  local LC_ALL=C
  local _dm_cf_dm="${1:-}" _dm_cf_dirs_raw="" _dm_cf_dir _dm_cf_entry _dm_cf_file
  local -a _dm_cf_dirs=()
  local -n _dm_cf_out="$2"
  _dm_cf_out=()
  case "$_dm_cf_dm" in
    sddm)
      _dm_cf_dirs_raw="${SDDM_CONF_DIRS:-/usr/lib/sddm/sddm.conf.d /etc/sddm.conf.d}"
      _dm_cf_file="${SDDM_CONF:-/etc/sddm.conf}"
      ;;
    lightdm)
      _dm_cf_dirs_raw="${LIGHTDM_CONF_DIRS:-/usr/share/lightdm/lightdm.conf.d /usr/local/share/lightdm/lightdm.conf.d /etc/xdg/lightdm/lightdm.conf.d /etc/lightdm/lightdm.conf.d}"
      _dm_cf_file="${LIGHTDM_CONF:-/etc/lightdm/lightdm.conf}"
      ;;
    gdm)
      _dm_cf_file="${GDM_CUSTOM_CONF:-/etc/gdm/custom.conf}"
      ;;
    lxdm)
      _dm_cf_file="${LXDM_CONF:-/etc/lxdm/lxdm.conf}"
      ;;
    *)
      return 1
      ;;
  esac
  if [[ -n "$_dm_cf_dirs_raw" ]]; then
    read -r -a _dm_cf_dirs <<<"$_dm_cf_dirs_raw"
    for _dm_cf_dir in "${_dm_cf_dirs[@]}"; do
      _dm_cf_dir="${_dm_cf_dir%/}"
      [[ -n "$_dm_cf_dir" ]] || _dm_cf_dir="/"
      [[ ! -L "$_dm_cf_dir" && -d "$_dm_cf_dir" && -r "$_dm_cf_dir" && -x "$_dm_cf_dir" ]] || continue
      for _dm_cf_entry in "$_dm_cf_dir"/*.conf; do
        [[ ! -L "$_dm_cf_entry" && -f "$_dm_cf_entry" && -r "$_dm_cf_entry" ]] || continue
        _dm_cf_out+=("$_dm_cf_entry")
      done
    done
  fi
  if [[ ! -L "$_dm_cf_file" && -f "$_dm_cf_file" && -r "$_dm_cf_file" ]]; then
    _dm_cf_out+=("$_dm_cf_file")
  fi
}

# Parse INI files after '--' (last value wins), assigning each matching '<var>=<section>:<key>'
# specification before '--' in the caller's scope.
_dm_read_ini_keys() {
  local LC_ALL=C
  local -a _ini_specs=()
  while [[ $# -gt 0 && "$1" != -- ]]; do
    _ini_specs+=("$1")
    shift
  done
  if [[ "${1:-}" == -- ]]; then
    shift
  fi
  [[ ${#_ini_specs[@]} -gt 0 && $# -gt 0 ]] || return 0

  local _ini_file _ini_line _ini_section _ini_key _ini_val _ini_spec _ini_target _ini_sk
  local _ini_section_re='^\[([^][]+)\]$'
  for _ini_file in "$@"; do
    _ini_section=""
    {
      while IFS= read -r _ini_line || [[ -n "$_ini_line" ]]; do
        _ini_line="${_ini_line%$'\r'}"
        _ini_line="${_ini_line#"${_ini_line%%[![:space:]]*}"}"
        _ini_line="${_ini_line%"${_ini_line##*[![:space:]]}"}"
        [[ -n "$_ini_line" && "$_ini_line" != \#* && "$_ini_line" != \;* ]] || continue
        if [[ "$_ini_line" == \[* ]]; then
          if [[ "$_ini_line" =~ $_ini_section_re ]]; then
            _ini_section="${BASH_REMATCH[1]}"
          else
            _ini_section=""
          fi
          continue
        fi
        [[ "$_ini_line" == *=* ]] || continue
        _ini_key="${_ini_line%%=*}"
        _ini_val="${_ini_line#*=}"
        _ini_key="${_ini_key%"${_ini_key##*[![:space:]]}"}"
        _ini_val="${_ini_val#"${_ini_val%%[![:space:]]*}"}"
        _ini_val="${_ini_val%"${_ini_val##*[![:space:]]}"}"
        for _ini_spec in "${_ini_specs[@]}"; do
          _ini_target="${_ini_spec%%=*}"
          _ini_sk="${_ini_spec#*=}"
          if [[ "$_ini_section:$_ini_key" == "$_ini_sk" ]]; then
            printf -v "$_ini_target" '%s' "$_ini_val"
          fi
        done
      done <"$_ini_file"
    } 2>/dev/null || true
  done
}

# Read the configured autologin user for display manager $1 into $2 (or stdout when omitted).
# Reads only regular, non-symlink, readable files at the known config paths without sudo.
# Returns 0 when a valid user is configured, 1 otherwise (leaving $2 empty).
dm_autologin_user() {
  local LC_ALL=C
  local dm="${1:-}" out_var="${2:-}" user="" seat0_user gdm_enable="" gdm_user=""
  [[ -z "$out_var" ]] || printf -v "$out_var" '%s' ""

  local -a files=()
  _dm_config_files "$dm" files || return 1
  [[ ${#files[@]} -gt 0 ]] || return 1

  case "$dm" in
    sddm)
      _dm_read_ini_keys "user=Autologin:User" -- "${files[@]}"
      ;;
    lightdm)
      _dm_read_ini_keys \
        "seat0_user=Seat:seat0:autologin-user" \
        "user=Seat:*:autologin-user" "user=SeatDefaults:autologin-user" \
        -- "${files[@]}"
      user="${seat0_user-$user}"
      ;;
    gdm)
      _dm_read_ini_keys "gdm_enable=daemon:AutomaticLoginEnable" "gdm_user=daemon:AutomaticLogin" -- "${files[@]}"
      if [[ "${gdm_enable,,}" == true || "$gdm_enable" == 1 ]]; then
        user="$gdm_user"
      else
        user=""
      fi
      ;;
    lxdm)
      _dm_read_ini_keys "user=base:autologin" -- "${files[@]}"
      ;;
  esac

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

# Read the configured default/autologin session for display manager $1 into $2 (or stdout when omitted),
# and the matched ready custom .desktop path into $3 when given (empty for built-in desktops).
# Reads only regular, non-symlink, readable config files without sudo, falling back to a regular,
# non-symlink, user-owned $HOME/.dmrc. Returns 0 when the session maps to a built-in desktop id or
# a ready custom session in _CUSTOM_SESSION_ENTRIES, 1 otherwise (leaving $2 and $3 empty).
dm_default_session() {
  local LC_ALL=C
  local _dm_dm="${1:-}" _dm_out_var="${2:-}" _dm_entry_var="${3:-}"
  local _dm_raw="" _dm_auto="" _dm_user="" _dm_seat0_auto _dm_seat0_user _dm_stem="" _dm_id="" _dm_entry=""
  [[ -z "$_dm_out_var" ]] || printf -v "$_dm_out_var" '%s' ""
  [[ -z "$_dm_entry_var" ]] || printf -v "$_dm_entry_var" '%s' ""

  local -a _dm_files=()
  case "$_dm_dm" in
    sddm)
      _dm_config_files "$_dm_dm" _dm_files || return 1
      if [[ ${#_dm_files[@]} -gt 0 ]]; then
        _dm_read_ini_keys "_dm_raw=Autologin:Session" -- "${_dm_files[@]}"
      fi
      ;;
    lightdm)
      _dm_config_files "$_dm_dm" _dm_files || return 1
      if [[ ${#_dm_files[@]} -gt 0 ]]; then
        _dm_read_ini_keys \
          "_dm_seat0_auto=Seat:seat0:autologin-session" \
          "_dm_seat0_user=Seat:seat0:user-session" \
          "_dm_auto=Seat:*:autologin-session" "_dm_auto=SeatDefaults:autologin-session" \
          "_dm_user=Seat:*:user-session" "_dm_user=SeatDefaults:user-session" \
          -- "${_dm_files[@]}"
        _dm_auto="${_dm_seat0_auto-$_dm_auto}"
        _dm_user="${_dm_seat0_user-$_dm_user}"
        # LightDM ignores autologin-session when no autologin-user is configured.
        if [[ -n "$_dm_auto" ]] && dm_autologin_user "$_dm_dm" >/dev/null; then
          _dm_raw="$_dm_auto"
        else
          _dm_raw="$_dm_user"
        fi
      fi
      ;;
    gdm | lxdm)
      # AccountsService files are root-only; contribute only through user-owned ~/.dmrc below.
      ;;
    *)
      return 1
      ;;
  esac

  if [[ -z "$_dm_raw" && -n "${HOME:-}" ]]; then
    local _dm_home="$HOME"
    while [[ "$_dm_home" == */ && "$_dm_home" != / ]]; do
      _dm_home="${_dm_home%/}"
    done
    local _dm_dmrc="${_dm_home%/}/.dmrc"
    if [[ ! -L "$_dm_dmrc" && -f "$_dm_dmrc" && -r "$_dm_dmrc" && -O "$_dm_dmrc" ]]; then
      _dm_read_ini_keys "_dm_raw=Desktop:Session" -- "$_dm_dmrc"
    fi
  fi

  # Accept only portable session names (spelled out so locale ranges never drift).
  if [[ -z "$_dm_raw" || "$_dm_raw" == -* || "$_dm_raw" == *[!abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]* ]]; then
    return 1
  fi
  _dm_stem="${_dm_raw%.desktop}"
  if [[ -z "$_dm_stem" || "$_dm_stem" == . || "$_dm_stem" == .. || "$_dm_stem" == -* ]]; then
    return 1
  fi

  case "$_dm_stem" in
    plasma | plasmax11 | plasmawayland) _dm_id="plasma" ;;
    gnome | gnome-xorg | gnome-wayland) _dm_id="gnome" ;;
    budgie | budgie-desktop) _dm_id="budgie" ;;
    xfce) _dm_id="xfce" ;;
    lxqt) _dm_id="lxqt" ;;
    lxde | LXDE) _dm_id="lxde" ;;
    mate) _dm_id="mate" ;;
    cinnamon | cinnamon2d) _dm_id="cinnamon" ;;
    i3 | i3-with-shmlog) _dm_id="i3" ;;
  esac

  if [[ -z "$_dm_id" ]] && declare -p _CUSTOM_SESSION_ENTRIES >/dev/null 2>&1 && [[ ${#_CUSTOM_SESSION_ENTRIES[@]} -gt 0 ]]; then
    local _dm_cand _dm_base
    for _dm_cand in "${_CUSTOM_SESSION_ENTRIES[@]}"; do
      _dm_base="${_dm_cand##*/}"
      if [[ "${_dm_base%.desktop}" == "$_dm_stem" ]]; then
        _dm_entry="$_dm_cand"
        _dm_id="$(suggest_custom_session_id "$_dm_cand")"
        break
      fi
    done
  fi

  [[ -n "$_dm_id" ]] || return 1

  if [[ -n "$_dm_out_var" ]]; then
    printf -v "$_dm_out_var" '%s' "$_dm_id"
  else
    printf '%s\n' "$_dm_id"
  fi
  if [[ -n "$_dm_entry_var" ]]; then
    printf -v "$_dm_entry_var" '%s' "$_dm_entry"
  fi
  return 0
}
