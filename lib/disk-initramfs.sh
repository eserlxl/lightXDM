#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lib/disk-initramfs.sh: mkinitcpio busybox hook for keeping the disk passphrase for TTY1 login

# The shipped files, in the order of their installation: the drop-in comes last, because it turns the hook on.
INITCPIO_HOOK_SOURCES=(initcpio/hooks/lightxdm initcpio/install/lightxdm initcpio/lightxdm.conf)

# Fill the array named $1 with the places of these files. Tests point INITCPIO_ROOT elsewhere.
initcpio_hook_files() {
  # shellcheck disable=SC2178  # A name reference, not a string.
  local -n _hook_files="$1"
  local root="${INITCPIO_ROOT:-}"
  _hook_files=("$root/etc/initcpio/hooks/lightxdm" "$root/etc/initcpio/install/lightxdm" "$root/etc/mkinitcpio.conf.d/lightxdm.conf")
}

# Return 0 and print "current" when installed file $1 matches shipped $2, "past" when it matches
# an older shipped version in template-history.sha256, or return 1 when it is missing or edited.
_initcpio_file_match() {
  local dest="$1" rel="$2" src_root hash
  src_root="${SCRIPT_DIR:-$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
  [[ -f "$dest" && ! -L "$dest" && -r "$dest" ]] || return 1
  if cmp -s -- "$src_root/$rel" "$dest"; then
    echo current
    return 0
  fi
  hash="$({ sha256sum <"$dest"; } 2>/dev/null)" || return 1
  [[ -n "$hash" ]] || return 1
  if grep -Fqx -- "${hash%% *}  $rel" "$src_root/dotfiles/template-history.sha256" 2>/dev/null; then
    echo past
    return 0
  fi
  return 1
}

# Return 0 when all three files are installed as shipped.
initcpio_hook_is_current() {
  local files=() i
  initcpio_hook_files files
  for i in "${!files[@]}"; do
    [[ "$(_initcpio_file_match "${files[i]}" "${INITCPIO_HOOK_SOURCES[i]}")" == current ]] || return 1
  done
}

# Print the mkinitcpio command as NUL-delimited words, for tests with the folders below INITCPIO_ROOT.
_initcpio_mkinitcpio_cmd() {
  local root="${INITCPIO_ROOT:-}"
  [[ -z "$root" ]] || printf '%s\0' env "MKINITCPIO_CONF=$root/etc/mkinitcpio.conf" "MKINITCPIO_PRESETS=$root/etc/mkinitcpio.d" \
    "MKINITCPIO_HOOKS=$root/etc/initcpio/hooks:/usr/lib/initcpio/hooks" \
    "MKINITCPIO_INSTALL=$root/etc/initcpio/install:/usr/lib/initcpio/install"
  printf 'mkinitcpio\0'
}

# Print the entries of HOOKS as "H:<name>" and of FILES as "F:<path>", the way mkinitcpio reads them from its
# configuration $1 and the drop-ins of that file. Return 1 when one of them fails.
_initcpio_config() (
  set +e
  conf_file="$1"
  confd_dir="$1.d"
  HOOKS=()
  FILES=()
  _d_hooks="${INITCPIO_ROOT:-}/etc/initcpio/hooks:/usr/lib/initcpio/hooks"
  _d_install="${INITCPIO_ROOT:-}/etc/initcpio/install:/usr/lib/initcpio/install"
  # shellcheck disable=SC1090
  . "$conf_file" >/dev/null 2>&1 || exit 1
  if [[ -d "$confd_dir" ]]; then
    while IFS= read -r -d '' dropin_name; do
      if [[ -r "$confd_dir/$dropin_name" ]]; then
        # shellcheck disable=SC1090
        . "$confd_dir/$dropin_name" >/dev/null 2>&1 || exit 1
      fi
    done < <(LC_ALL=C.UTF-8 find "$confd_dir" -maxdepth 1 -xtype f -name '*.conf' -print0 2>/dev/null | sed -z 's/.*\///' | LC_ALL=C.UTF-8 sort -zVu)
  fi
  if [[ -n "${HOOKS+x}" ]]; then
    [[ "${HOOKS@a}" == *a* ]] || IFS=' ' read -r -a HOOKS <<<"$HOOKS"
    for item in "${HOOKS[@]}"; do
      printf 'H:%s\n' "$item"
    done
  fi
  if [[ -n "${FILES+x}" ]]; then
    [[ "${FILES@a}" == *a* ]] || IFS=' ' read -r -a FILES <<<"$FILES"
    for item in "${FILES[@]}"; do
      printf 'F:%s\n' "$item"
    done
  fi
)

# Print one sentence and return 1 when the mkinitcpio hook cannot work on this machine, else 0.
# Runs without root and modifies nothing.
initcpio_hook_problem() {
  local conf_file="${INITCPIO_ROOT:-}/etc/mkinitcpio.conf"
  local confd_dir="${conf_file}.d"
  local presets_dir="${INITCPIO_ROOT:-}/etc/mkinitcpio.d"
  local modules_dir="${KERNEL_MODULES_DIR:-/usr/lib/modules}"
  local cmdline_file="${KERNEL_CMDLINE_FILE:-/proc/cmdline}"

  local tool missing_tools=()
  for tool in mkinitcpio lsinitcpio keyctl; do
    command -v "$tool" >/dev/null 2>&1 || missing_tools+=("$tool")
  done
  if (( ${#missing_tools[@]} > 0 )); then
    local joined
    printf -v joined '%s, ' "${missing_tools[@]}"
    printf 'Required tool missing for the mkinitcpio hook: %s.\n' "${joined%, }"
    return 1
  fi

  if ! initcpio_hook_is_current; then
    local kver
    kver="$(uname -r 2>/dev/null || true)"
    if [[ -z "$kver" || ! -d "$modules_dir/$kver" ]]; then
      printf 'Kernel modules directory %s/%s for the running kernel is missing (restart after a kernel update before building an initramfs).\n' \
        "$modules_dir" "${kver:-unknown}"
      return 1
    fi
  fi

  if [[ ! -f "$conf_file" || ! -r "$conf_file" ]]; then
    printf 'Cannot read mkinitcpio configuration %s.\n' "$conf_file"
    return 1
  fi

  local cfg_out=""
  if ! cfg_out="$(_initcpio_config "$conf_file")"; then
    printf 'Could not evaluate mkinitcpio configuration %s.\n' "$conf_file"
    return 1
  fi

  local line has_encrypt=0 net_hook="" has_plymouth=0 has_keyfile=0
  while IFS= read -r line; do
    case "$line" in
      H:encrypt) has_encrypt=1 ;;
      H:netconf | H:dropbear | H:tinyssh | H:encryptssh)
        [[ -n "$net_hook" ]] || net_hook="${line#H:}"
        ;;
      H:plymouth) has_plymouth=1 ;;
      F:/crypto_keyfile.bin | F:crypto_keyfile.bin | F:*/crypto_keyfile.bin) has_keyfile=1 ;;
    esac
  done <<<"$cfg_out"

  if (( ! has_encrypt )); then
    printf 'HOOKS in %s does not include encrypt, so the busybox initramfs hook does not apply.\n' "$conf_file"
    return 1
  fi
  if [[ -n "$net_hook" ]]; then
    printf 'HOOKS includes %s, which unlocks the disk over the network where nobody sits at TTY1.\n' "$net_hook"
    return 1
  fi
  if (( has_plymouth )); then
    printf 'HOOKS includes plymouth, which asks for the disk passphrase itself while the lightXDM hook steps aside.\n'
    return 1
  fi
  if (( has_keyfile )); then
    printf 'FILES in %s includes crypto_keyfile.bin, so the disk opens without a typed passphrase.\n' "$conf_file"
    return 1
  fi

  if [[ ! -f "$cmdline_file" || ! -r "$cmdline_file" ]]; then
    printf 'Cannot read kernel command line %s.\n' "$cmdline_file"
    return 1
  fi
  local cmdline="" tok has_cryptdevice=0 has_cryptkey=0 has_crypto=0
  local -a tokens=()
  { read -r cmdline <"$cmdline_file"; } 2>/dev/null || :
  IFS=$' \t' read -r -a tokens <<<"$cmdline"
  for tok in "${tokens[@]}"; do
    case "$tok" in
      cryptkey=*) has_cryptkey=1 ;;
      crypto=*) has_crypto=1 ;;
      cryptdevice=?*) has_cryptdevice=1 ;;
    esac
  done
  if (( has_cryptkey )); then
    printf 'The kernel command line sets cryptkey=, so the disk opens without a typed passphrase.\n'
    return 1
  fi
  if (( has_crypto )); then
    printf 'The kernel command line sets crypto= for a plain dm-crypt mapping rather than LUKS.\n'
    return 1
  fi
  if (( ! has_cryptdevice )); then
    printf 'The kernel command line has no cryptdevice= parameter for an encrypted root disk.\n'
    return 1
  fi

  local preset has_preset=0
  if [[ -d "$presets_dir" ]]; then
    local preset_info bad_var bad_val bad_line LC_ALL=C
    for preset in "$presets_dir"/*.preset; do
      [[ -f "$preset" && -r "$preset" ]] || continue
      has_preset=1
      preset_info="$(
        set +e
        while IFS= read -r var; do
          [[ "$var" != *_config ]] || unset "$var" 2>/dev/null || true
        done < <(compgen -v)
        unset ALL_config PRESETS
        # shellcheck disable=SC1090
        . "$preset" >/dev/null 2>&1 || exit 0
        if [[ -n "${ALL_config:-}" ]]; then
          printf 'ALL_config\t%s\n' "$ALL_config"
          exit 0
        fi
        if [[ -n "${PRESETS+x}" ]]; then
          for p in "${PRESETS[@]}"; do
            var="${p}_config"
            if [[ -n "${!var:-}" ]]; then
              printf '%s\t%s\n' "$var" "${!var}"
              exit 0
            fi
          done
        else
          while IFS= read -r var; do
            if [[ "$var" == *_config && -n "${!var:-}" ]]; then
              printf '%s\t%s\n' "$var" "${!var}"
              exit 0
            fi
          done < <(compgen -v | LC_ALL=C sort)
        fi
      )"
      if [[ -n "$preset_info" ]]; then
        IFS=$'\t' read -r bad_var bad_val <<<"$preset_info"
        bad_line="$(awk -v v="$bad_var" '$0 ~ "^[[:space:]]*" v "[[:space:]]*=" { sub(/^[[:space:]]+/, ""); line = $0 } END { print line }' "$preset")"
        [[ -n "$bad_line" ]] || bad_line="${bad_var}=\"${bad_val}\""
        if [[ "$bad_val" == "$conf_file" || "$bad_val" == "/etc/mkinitcpio.conf" ]]; then
          printf 'Preset %s sets %s, so mkinitcpio ignores %s (comment that line out to keep the same image with drop-ins enabled).\n' \
            "$preset" "$bad_line" "$confd_dir"
        else
          printf 'Preset %s sets %s, so mkinitcpio ignores %s.\n' "$preset" "$bad_line" "$confd_dir"
        fi
        return 1
      fi
    done
  fi
  if (( ! has_preset )); then
    printf 'There is no preset in %s, so mkinitcpio -P builds no image and could not bring the hook into yours.\n' "$presets_dir"
    return 1
  fi
}

# Save edits to file $1 before replacing or removing hook file number $2. With $3 = 1 only preview the copy.
_save_edited_initcpio_file() {
  local file="$1" i="$2"
  [[ -f "$file" && ! -L "$file" ]] || return 0
  _initcpio_file_match "$file" "${INITCPIO_HOOK_SOURCES[i]}" >/dev/null && return 0
  if [[ "${3:-0}" == 1 ]]; then
    printf '  Save edited %s to %s.lightxdm-edited\n' "$file" "$file"
  else
    log "Saving edited $file to $file.lightxdm-edited"
    save_edited_system_file "$file"
  fi
}

# Atomically install or renew the indices passed as arguments (subset of 0 1 2), verify a trial
# initramfs image for the running kernel, then run mkinitcpio -P. Rolls back on any error or signal.
_initcpio_publish() (
  local src_root="${SCRIPT_DIR:-$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}" all_dests=()
  initcpio_hook_files all_dests
  local -a indices=("$@") dests=() srcs=() created_dirs=() snapshots=() staged=() mk_cmd=()
  local idx dir cur part saved tmp trial_dir="" trial_img="" kver="" placed=0 started_rebuild=0 _child_pid=""

  mapfile -d '' -t mk_cmd < <(_initcpio_mkinitcpio_cmd)

  for idx in "${indices[@]}"; do
    srcs+=("$src_root/${INITCPIO_HOOK_SOURCES[idx]}")
    dests+=("${all_dests[idx]}")
  done

  for idx in "${!srcs[@]}"; do
    if [[ ! -f "${srcs[idx]}" || ! -r "${srcs[idx]}" ]]; then
      log "ERROR: Missing source file ${srcs[idx]}."
      return 1
    fi
    if [[ -d "${dests[idx]}" && ! -L "${dests[idx]}" ]]; then
      log "ERROR: ${dests[idx]} is a directory; expected a file."
      return 1
    fi
  done

  _run_interruptible() {
    "$@" &
    _child_pid=$!
    local wait_rc=0
    wait "$_child_pid" || wait_rc=$?
    _child_pid=""
    return "$wait_rc"
  }

  # shellcheck disable=SC2329  # invoked by signal traps
  _on_signal() {
    trap '' HUP INT TERM
    if [[ -n "$_child_pid" ]]; then
      kill -TERM "$_child_pid" 2>/dev/null || true
      wait "$_child_pid" 2>/dev/null || true
      _child_pid=""
    fi
    exit "$1"
  }

  # shellcheck disable=SC2329  # invoked by EXIT trap
  _finish() {
    local rc="$1" i file old_file restored=1
    trap '' HUP INT TERM
    set +e
    if [[ -n "$_child_pid" ]]; then
      kill -TERM "$_child_pid" 2>/dev/null || true
      wait "$_child_pid" 2>/dev/null || true
      _child_pid=""
    fi
    for file in "${staged[@]}"; do
      [[ -z "$file" || ! -e "$file" ]] || rm -f -- "$file" || true
    done
    [[ -z "$trial_dir" || ! -d "$trial_dir" ]] || rm -rf -- "$trial_dir" || true
    if [[ $rc -ne 0 ]]; then
      for ((i = ${#snapshots[@]} - 1; i >= 0; i--)); do
        file="${dests[i]}"
        old_file="${snapshots[i]}"
        if (( i < placed )); then
          if [[ -z "$old_file" ]]; then
            if [[ -e "$file" || -L "$file" ]]; then
              rm -f -- "$file" || {
                log "ERROR: Initramfs rollback failed removing $file."
                restored=0
              }
            fi
          elif [[ ! "$file" -ef "$old_file" && ! ( -L "$file" && -L "$old_file" ) ]]; then
            mv -Tf -- "$old_file" "$file" || {
              log "ERROR: Initramfs rollback failed restoring $file (original is at $old_file)."
              restored=0
            }
          fi
        fi
        [[ -z "$old_file" || ( ! -e "$old_file" && ! -L "$old_file" ) ]] || rm -f -- "$old_file" || true
      done
      for ((i = ${#created_dirs[@]} - 1; i >= 0; i--)); do
        [[ ! -d "${created_dirs[i]}" ]] || rmdir -- "${created_dirs[i]}" 2>/dev/null || true
      done
      if (( started_rebuild )); then
        if (( restored )); then
          if ! "${mk_cmd[@]}" -P; then
            log "ERROR: Rebuilding initramfs images with the previous files failed."
            log "ERROR: Do not restart this computer before 'mkinitcpio -P' ends without an error."
          fi
        else
          log "ERROR: Do not restart this computer before 'mkinitcpio -P' ends without an error."
        fi
      fi
    else
      for old_file in "${snapshots[@]}"; do
        [[ -z "$old_file" || ( ! -e "$old_file" && ! -L "$old_file" ) ]] || rm -f -- "$old_file" || true
      done
    fi
  }

  umask 022
  trap '_finish "$?"' EXIT
  trap '_on_signal 129' HUP
  trap '_on_signal 130' INT
  trap '_on_signal 143' TERM

  # Create any missing destination parent directories and remember them for rollback.
  for idx in "${!dests[@]}"; do
    dir="${dests[idx]%/*}"
    local -a to_create=()
    cur="$dir"
    while [[ -n "$cur" && "$cur" != "/" && ! -d "$cur" ]]; do
      if [[ -e "$cur" || -L "$cur" ]]; then
        log "ERROR: $cur exists and is not a directory."
        return 1
      fi
      to_create=("$cur" "${to_create[@]}")
      cur="${cur%/*}"
    done
    for part in "${to_create[@]}"; do
      mkdir -m 755 -- "$part" || return 1
      created_dirs+=("$part")
    done
  done

  # Snapshot existing files beside their destinations so rollback can restore by rename.
  for idx in "${!dests[@]}"; do
    if [[ -e "${dests[idx]}" || -L "${dests[idx]}" ]]; then
      _save_edited_initcpio_file "${dests[idx]}" "${indices[idx]}" || return 1
      dir="${dests[idx]%/*}"
      saved="$(mktemp -- "$dir/.lightxdm-rollback.XXXXXX")" || return 1
      snapshots+=("$saved")
      ln -fPT -- "${dests[idx]}" "$saved" 2>/dev/null || cp -aT -- "${dests[idx]}" "$saved" || return 1
    else
      snapshots+=("")
    fi
  done

  # Stage new files beside the old ones with mode 644 before renaming any destination.
  for idx in "${!dests[@]}"; do
    dir="${dests[idx]%/*}"
    tmp="$(mktemp -- "$dir/.lightxdm-stage.XXXXXX")" || return 1
    staged+=("$tmp")
    cat -- "${srcs[idx]}" >"$tmp" || return 1
    chmod 644 -- "$tmp" || return 1
  done

  # Rename hooks and install scripts before the drop-in.
  for idx in "${!dests[@]}"; do
    placed=$((idx + 1))
    mv -Tf -- "${staged[idx]}" "${dests[idx]}" || return 1
    staged[idx]=""
  done

  # Build a trial image for the running kernel into a private temporary folder before touching /boot.
  kver="$(uname -r 2>/dev/null || true)"
  if [[ -z "$kver" ]]; then
    log "ERROR: Cannot determine the running kernel version."
    return 1
  fi
  trial_dir="$(umask 077 && mktemp -d)" || return 1
  trial_img="$trial_dir/initramfs.img"
  log "Trying the hook in an initramfs image that is thrown away..."
  if ! _run_interruptible "${mk_cmd[@]}" -k "$kver" --nopost -g "$trial_img" >"$trial_dir/build.log" 2>&1; then
    [[ ! -s "$trial_dir/build.log" ]] || cat -- "$trial_dir/build.log" >&2
    log "ERROR: Trial initramfs build failed; leaving existing images unchanged."
    return 1
  fi
  if ! _run_interruptible lsinitcpio "$trial_img" >"$trial_dir/list.txt" 2>"$trial_dir/ls.err"; then
    [[ ! -s "$trial_dir/ls.err" ]] || cat -- "$trial_dir/ls.err" >&2
    log "ERROR: lsinitcpio could not inspect the trial initramfs image."
    return 1
  fi
  local entry missing_entries=()
  for entry in hooks/lightxdm hooks/encrypt usr/bin/keyctl; do
    if ! grep -Eq "^/?${entry}$" "$trial_dir/list.txt"; then
      missing_entries+=("$entry")
    fi
  done
  if (( ${#missing_entries[@]} > 0 )); then
    log "ERROR: Trial initramfs image is missing required entries: ${missing_entries[*]}."
    return 1
  fi

  # Mark before starting so a signal during mkinitcpio -P triggers a rebuild with the old files.
  started_rebuild=1
  if ! _run_interruptible "${mk_cmd[@]}" -P; then
    log "ERROR: mkinitcpio -P failed; restoring previous files and rebuilding."
    return 1
  fi
)

# Install the hook as root and rebuild the images. Does nothing when it is there as shipped.
install_initcpio_hook() {
  initcpio_hook_is_current || _initcpio_publish 0 1 2
}

# Remove the mkinitcpio hook and drop-in (root), saving edited files as <file>.lightxdm-edited.
# Return 1 after a failed or interrupted mkinitcpio -P: on a full /boot it writes over the image in place, and a cut one
# starts nothing. The hook and its install script stay then, so that the repeated command finds the work unfinished.
remove_initcpio_hook() (
  local files=() mk_cmd=() child_pid=""
  initcpio_hook_files files

  _remove_file() {
    [[ -e "${files[$1]}" || -L "${files[$1]}" ]] || return 0
    _save_edited_initcpio_file "${files[$1]}" "$1" && rm -f -- "${files[$1]}"
  }

  _rebuild_failed() {
    trap '' HUP INT TERM
    if [[ -n "$child_pid" ]]; then
      kill -TERM "$child_pid" 2>/dev/null || true
      wait "$child_pid" 2>/dev/null || true
    fi
    log "ERROR: lightXDM's initramfs hook is removed, but rebuilding the initramfs images failed."
    log "ERROR: Do not restart this computer before 'sudo mkinitcpio -P' ends without an error."
    exit 1
  }

  # The drop-in turns the hook on.
  if [[ -e "${files[2]}" || -L "${files[2]}" ]]; then
    _remove_file 2 || return 1
  elif [[ ! -e "${files[0]}" && ! -L "${files[0]}" && ! -e "${files[1]}" && ! -L "${files[1]}" ]]; then
    return 0
  fi

  # Without mkinitcpio another program builds the images, and it never read these files.
  if command -v mkinitcpio >/dev/null 2>&1; then
    mapfile -d '' -t mk_cmd < <(_initcpio_mkinitcpio_cmd)
    trap _rebuild_failed HUP INT TERM
    "${mk_cmd[@]}" -P &
    child_pid=$!
    wait "$child_pid" || { child_pid=""; _rebuild_failed; }
    trap - HUP INT TERM
  fi
  _remove_file 0 && _remove_file 1
)

# For --update, as root: renew the files that an older lightXDM installed. With --preview only say so, on stdout, and
# name on stderr the files with your own edits, which stay.
refresh_initcpio_hook() (
  local preview=0
  [[ "${1:-}" != --preview ]] || preview=1
  local dests=()
  initcpio_hook_files dests
  local i match to_renew=() renew_paths=()
  for i in 0 1 2; do
    if [[ -L "${dests[i]}" ]]; then
      [[ $preview -eq 0 ]] || echo "${dests[i]} is a symlink, so --update leaves it alone." >&2
      continue
    fi
    [[ -f "${dests[i]}" && -r "${dests[i]}" ]] || continue
    if ! match="$(_initcpio_file_match "${dests[i]}" "${INITCPIO_HOOK_SOURCES[i]}")"; then
      [[ $preview -eq 0 ]] || echo "${dests[i]} has your own edits, so --update leaves it alone." >&2
      continue
    fi
    if [[ "$match" != current ]]; then
      to_renew+=("$i")
      renew_paths+=("${dests[i]}")
    fi
  done
  (( ${#to_renew[@]} > 0 )) || return 0
  if (( preview )); then
    echo "Initramfs hook: renew ${renew_paths[*]}"
    return 0
  fi
  _initcpio_publish "${to_renew[@]}" || return 1
  echo "Renewed the lightXDM initramfs hook (${renew_paths[*]})."
)
