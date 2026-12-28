#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# tests/qemu-arch.sh: real TTY1 login tests in QEMU VMs (needs Docker, QEMU with KVM, python3, ssh)
set -euo pipefail
# A git hook or `git rebase --exec` exports GIT_DIR/GIT_INDEX_FILE; drop them so the package-build
# clone below never writes to the calling repository's config or index.
unset "${!GIT_@}"

REPO_ROOT="$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
VM_DIR="${LIGHTXDM_VM_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/lightxdm-vm}"
JOBS="${LIGHTXDM_VM_JOBS:-2}"

usage() {
  cat <<EOF
Usage: bash $0 [-h|--help] [--strict] [--rebuild-image] [desktop | <from>:<to> | (<desktop>|<from>:<to>)+(autologin|loginmode|lightdm|relogin|recovery|fix|zsh|fish|gpg|custom|uwsm|multiuser|package) ...]   (default: plasma xfce)

Builds an Arch Linux VM image in Docker (once per package set), then for each desktop boots a
VM, runs install.sh --de <desktop> as a test user, reboots, types the password at the TTY1
login and checks that the desktop session starts and PAM unlocks the keyring, twice.
An argument <from>:<to> (optionally +<mode>) installs <from>, then <to> in the same VM, and checks <to>.
An argument <desktop>+autologin installs with --no-keyring --autologin and boots without typing a password.
An argument <desktop>+loginmode boots with autologin, switches to password login with --login-mode, checks PAM keyring unlock, repeats that with a preset user (only the password is typed), then switches back and boots without a password.
An argument <desktop>+lightdm checks that install.sh disables LightDM and uninstall.sh restores it after both logins.
An argument <desktop>+relogin logs out and back in on TTY1 in the same boot instead of rebooting for the second login.
An argument <desktop>+recovery installs with autologin, makes the session crash at once, and checks that TTY1 auto-start pauses, the TTY1 shell works, --doctor and --session-log report the crash, and --recover and --resume-autostart bring the desktop back.
An argument <desktop>+fix breaks the launcher, the PAM lines and the display manager state after the first login, repairs them with install.sh --fix and checks the second login.
An argument <desktop>+zsh makes zsh the test user's login shell, installs with --setup-shell auto and checks that both logins start the desktop through ~/.zprofile and that --setup-shell remove and uninstall.sh leave the user's own line.
An argument <desktop>+fish does the same with fish and ~/.config/fish/config.fish.
An argument <desktop>+gpg installs with --setup-gpg auto --gpg-ssh --gpg-replace-pinentry, checks gpg-agent's SSH socket and display in both sessions and that --setup-gpg remove restores the user's line.
An argument <desktop>+custom sets up openbox (X11) with install.sh --install-session on the packages of <desktop>, checks both logins and that a second install in between keeps the user's edit of the template.
An argument <desktop>+uwsm does the same with labwc through uwsm on TTY1, and checks that graphical-session.target is active and that --uwsm on the existing template is refused.
An argument <desktop>+multiuser adds a second account without sudo, which installs, logs in and uninstalls between two logins of the machine login owner, and checks that the shared login files stay unchanged.
An argument <desktop>+package builds the lightxdm package from the tracked files with aurgen (in a temporary
clone, so aur/ stays untouched; needs aurgen and makepkg), installs it with pacman, sets up with
lightxdm-install, checks both logins, runs lightxdm-update and a third login, then sudo
lightxdm-uninstall and pacman -R.
Prints one PASS/FAIL line per check; exits 1 if any check fails, 0 with SKIP if a tool is missing.
--strict exits 1 on any SKIP (also enabled by LIGHTXDM_STRICT_TESTS=1).
--rebuild-image rebuilds the VM image even when the package set is unchanged, to test current Arch packages.

Environment:
  LIGHTXDM_VM_DIR   image, cache and logs (default: \${XDG_CACHE_HOME:-~/.cache}/lightxdm-vm), created 0700 when missing;
                    an existing directory is used only when it is yours and empty or holds .run.lock from an earlier run,
                    and is then made 0700; \$HOME, sticky directories such as /tmp, mount points and ancestors of the checkout are refused
  LIGHTXDM_VM_JOBS  VMs run at once, 4 GiB of memory each (default: 2)
  LIGHTXDM_VM_KEEP  set to 1 to leave each VM running for debugging after all checks in +recovery, +custom and +uwsm,
                    after tester2's login in +multiuser or after the first login in other modes
                    (stopping early fails the 'scenario finished' check)
EOF
}

is_desktop() {
  case "$1" in
    plasma | gnome | budgie | xfce | lxqt | lxde | mate | cinnamon | i3) return 0 ;;
    *) return 1 ;;
  esac
}

is_mode() {
  case "$1" in
    autologin | loginmode | lightdm | relogin | recovery | fix | zsh | fish | gpg | custom | uwsm | multiuser | package) return 0 ;;
    *) return 1 ;;
  esac
}

is_target_spec() {
  case "$1" in
    *:*:*) return 1 ;;
    *:*) is_desktop "${1%%:*}" && is_desktop "${1#*:}" ;;
    *) is_desktop "$1" ;;
  esac
}

cached_boot_files_ready() {
  local file
  for file in "$VM_DIR"/{root.img,vmlinuz,initramfs.img,host_key.pub}; do
    [[ -f "$file" && -r "$file" && -s "$file" ]] || return 1
  done
}

# Decide whether VM_DIR may hold this run before anything is written to it or deleted from it: the run writes
# .run.lock, keys and images there and removes fixed names, so only a new or empty directory of the user's, or
# one an earlier run left (.run.lock), is used, and it is made private.
prepare_vm_dir() {
  local home="" reason="" first="" status=0 mode
  [[ -z "${HOME:-}" ]] || home="$(realpath -m -- "$HOME")"
  if [[ "$REPO_ROOT/" == "${VM_DIR%/}/"* ]]; then
    reason="it holds the checkout"
  elif [[ -n "$home" && "$home/" == "${VM_DIR%/}/"* ]]; then
    reason="it is \$HOME or holds it"
  elif [[ -k "$VM_DIR" ]]; then
    reason="it has the sticky bit"
  elif mountpoint -q -- "$VM_DIR"; then
    reason="it is a mount point"
  else
    # shellcheck disable=SC2174  # Only VM_DIR itself is made private; missing parents keep the default mode.
    [[ -e "$VM_DIR" ]] || mkdir -p -m 0700 -- "$VM_DIR"
    if [[ ! -d "$VM_DIR" || ! -O "$VM_DIR" ]]; then
      reason="it is not a directory you own"
    elif [[ ! -f "$VM_DIR/.run.lock" || -L "$VM_DIR/.run.lock" || ! -O "$VM_DIR/.run.lock" ]]; then
      # A find error (an unreadable directory) counts as not empty.
      first="$(find "$VM_DIR" -mindepth 1 -maxdepth 1 -print -quit)" || status=$?
      [[ $status -eq 0 && -z "$first" ]] || reason="it is not empty and holds no .run.lock of an earlier run"
    fi
  fi
  if [[ -n "$reason" ]]; then
    printf 'FAIL: LIGHTXDM_VM_DIR %q: %s; pick an empty or new directory for LIGHTXDM_VM_DIR\n' "$VM_DIR" "$reason" >&2
    exit 1
  fi
  mode="$(stat -c %a -- "$VM_DIR")"
  # A directory made below a setgid parent is 2700, and chmod 0700 keeps a directory's setgid bit.
  if (((8#$mode & 8#777) != 8#700)); then
    chmod 0700 -- "$VM_DIR"
    printf 'VM directory %q was mode %s; made it 700\n' "$VM_DIR" "$mode"
  fi
  return 0
}

strict=0
rebuild_image=0
if [[ "${LIGHTXDM_STRICT_TESTS:-0}" == "1" ]]; then
  strict=1
fi
desktops=()
for arg in "$@"; do
  if [[ "$arg" == "--strict" ]]; then
    strict=1
    continue
  fi
  if [[ "$arg" == "--rebuild-image" ]]; then
    rebuild_image=1
    continue
  fi
  for desktop in "${desktops[@]}"; do
    if [[ "$arg" == "$desktop" ]]; then
      echo "Duplicate desktop: $arg" >&2; usage >&2; exit 1
    fi
  done
  case "$arg" in
    -h | --help) usage; exit 0 ;;
    *+*)
      if is_target_spec "${arg%%+*}" && is_mode "${arg#*+}"; then
        desktops+=("$arg")
      else
        echo "Unknown desktop: $arg" >&2; usage >&2; exit 1
      fi
      ;;
    *)
      if is_target_spec "$arg"; then
        desktops+=("$arg")
      else
        echo "Unknown desktop: $arg" >&2; usage >&2; exit 1
      fi
      ;;
  esac
done
[[ ${#desktops[@]} -gt 0 ]] || desktops=(plasma xfce)
if [[ ! "$JOBS" =~ ^[1-9][0-9]*$ ]]; then
  echo "LIGHTXDM_VM_JOBS must be a positive integer" >&2
  exit 1
fi
VM_DIR="$(realpath -m -- "$VM_DIR")"
if [[ "$VM_DIR" == "$REPO_ROOT" ]]; then
  echo "LIGHTXDM_VM_DIR must differ from the checkout root" >&2
  exit 1
fi

for tool in docker qemu-system-x86_64 python3 ssh ssh-keygen git tar flock; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "SKIP: $tool is unavailable"
    exit "$strict"
  fi
done
package_lane=0
[[ " ${desktops[*]} " != *"+package "* ]] || package_lane=1
if [[ $package_lane -eq 1 ]]; then
  for tool in aurgen makepkg; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      echo "SKIP: $tool is unavailable (needed for +package)"
      exit "$strict"
    fi
  done
fi
if ! docker info >/dev/null 2>&1; then
  echo "SKIP: docker is unavailable"
  exit "$strict"
fi
if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
  echo "SKIP: /dev/kvm is not accessible"
  exit "$strict"
fi

prepare_vm_dir
# Keep the lock through the last result read. All wrappers for this directory open the same inode.
exec {vm_lock}>>"$VM_DIR/.run.lock"
if ! flock -n "$vm_lock"; then
  echo "FAIL: VM directory is in use: $VM_DIR" >&2
  exit 1
fi
mkdir -p "$VM_DIR/pkgcache"
# pacman inside the container downloads as its own unprivileged user.
chmod 0777 "$VM_DIR/pkgcache"
[[ -f "$VM_DIR/id_vm" && -f "$VM_DIR/id_vm.pub" ]] || { rm -f -- "$VM_DIR/id_vm" "$VM_DIR/id_vm.pub"; ssh-keygen -q -t ed25519 -N '' -f "$VM_DIR/id_vm"; }

# The image holds every requested desktop's packages, as install.sh lists them.
pkgs="$(
  # shellcheck source=install.sh disable=SC1091
  source "$REPO_ROOT/install.sh"
  for de in "${desktops[@]}"; do
    case "${de#*+}" in
      lightdm) printf '%s\n' lightdm lightdm-gtk-greeter ;;
      zsh | fish) printf '%s\n' "${de#*+}" ;;
      custom) printf '%s\n' openbox xorg-server xorg-xinit gnome-keyring polkit-gnome ;;
      uwsm) printf '%s\n' labwc uwsm gnome-keyring ;;
    esac
    de="${de%+*}"
    for part in ${de/:/ }; do list_packages "$part"; done
  done | sort -u | tr '\n' ' '
)"
# root.img holds id_vm.pub as root's authorized_keys, so a new key needs a new image.
stamp="$(printf '%s\n' "$pkgs" | cat - "$REPO_ROOT/tests/qemu/build-image.sh" "$VM_DIR/id_vm.pub" | sha256sum | cut -d' ' -f1)"
if [[ $rebuild_image -eq 1 || "$(cat "$VM_DIR/image.stamp" 2>/dev/null || true)" != "$stamp" ]] || ! cached_boot_files_ready; then
  echo "Building the VM image for: ${desktops[*]} (a few minutes; packages are cached in $VM_DIR/pkgcache)"
  printf '%s\n' "$pkgs" >"$VM_DIR/pkgs.txt"
  cp "$REPO_ROOT/tests/qemu/build-image.sh" "$VM_DIR/build-image.sh"
  rm -f "$VM_DIR/BUILD_DONE" "$VM_DIR/BUILD_FAILED" "$VM_DIR/image.stamp"
  # docker kill stops the build: a foreground docker run hands Ctrl-C to the container's PID 1, which
  # ignores it, and bash would run the trap only after the build; a trapped signal ends wait at once.
  # docker kill fails while the container does not exist yet (an image pull, the CLI start-up), so the
  # trap retries it while the docker job runs (jobs -pr: $! is unset under set -u before the job starts).
  # The trap's bare wait returns 0 (errexit applies in the trap, and wait "$!" would return the killed
  # docker's 137, ending the script before exit 130).
  # Known limit: a killed build leaves what a failed one does (alpm-owned download-* directories,
  # root-owned partial image files); the next successful build cleans the cache, and with image.stamp removed
  # above a partial image is never reused.
  build_name="lightxdm-vm-build-$$"
  trap 'until docker kill "$build_name" >/dev/null 2>&1 || [[ -z "$(jobs -pr)" ]]; do sleep 1; done; wait; exit 130' INT TERM HUP
  docker run --pull=always --rm --name "$build_name" --privileged -e LIGHTXDM_IN_CONTAINER=1 -v "$VM_DIR:/out" -v "$VM_DIR/pkgcache:/var/cache/pacman/pkg" \
    archlinux:latest bash /out/build-image.sh "$(id -u)" "$(id -g)" >"$VM_DIR/build.log" 2>&1 &
  if ! wait $! || [[ ! -f "$VM_DIR/BUILD_DONE" ]]; then
    echo "FAIL: VM image build failed (see $VM_DIR/build.log)"
    exit 1
  fi
  trap - INT TERM HUP
  printf '%s\n' "$stamp" >"$VM_DIR/image.stamp"
fi
if [[ $package_lane -eq 1 ]]; then
  # Build like a release does, from the tracked files (staged or not), in a temporary clone so
  # aurgen's generated files never replace the checkout's aur/ ones.
  echo "Building the lightxdm package (log: $VM_DIR/package-build.log)"
  pkg_clone="$(mktemp -d)"
  trap 'rm -rf -- "$pkg_clone"' EXIT
  rm -f -- "$VM_DIR/lightxdm.pkg.tar.zst"
  if ! {
    git clone --quiet --shared --origin origin "$REPO_ROOT" "$pkg_clone/lightXDM" &&
      git -C "$pkg_clone/lightXDM" remote set-url origin "$(git -C "$REPO_ROOT" remote get-url origin)" &&
      git -C "$REPO_ROOT" diff HEAD --binary --no-ext-diff --no-textconv --no-color --default-prefix --unified=3 |
        git -C "$pkg_clone/lightXDM" apply --index --allow-empty --whitespace=nowarn &&
      (cd "$pkg_clone/lightXDM" && aurgen --build-only local </dev/null) &&
      cp -- "$pkg_clone"/lightXDM/aur/lightxdm-*-any.pkg.tar.zst "$VM_DIR/lightxdm.pkg.tar.zst"
  } >"$VM_DIR/package-build.log" 2>&1; then
    echo "FAIL: lightxdm package build failed (see $VM_DIR/package-build.log)"
    exit 1
  fi
  rm -rf -- "$pkg_clone"
fi

# Background jobs start with SIGINT ignored, so forward an interrupt to the VM jobs and wait for
# them to stop QEMU. errexit applies inside the trap: without '|| true' a failed kill skips the wait.
trap 'kill $(jobs -p) 2>/dev/null || true; wait; exit 130' INT TERM HUP
running=0
for de in "${desktops[@]}"; do
  if [[ $running -ge $JOBS ]]; then
    wait -n || true
    running=$((running - 1))
  fi
  run_dir="$VM_DIR/run-${de//[:+]/-}"
  mkdir -p "$run_dir"
  rm -f -- "$run_dir/result"
  echo "Testing $de (log: $run_dir/driver.log)"
  PYTHONDONTWRITEBYTECODE=1 python3 -B "$REPO_ROOT/tests/qemu/vmtest.py" "$de" "$REPO_ROOT" "$VM_DIR" auto >"$run_dir/vmtest.out" 2>&1 &
  running=$((running + 1))
done
wait || true

failures=0
for de in "${desktops[@]}"; do
  run_dir="$VM_DIR/run-${de//[:+]/-}"
  result="$run_dir/result"
  if [[ -f "$result" ]] && grep -q '^DONE' "$result"; then
    grep -E '^(PASS|FAIL)' "$result" || true
    if grep -q '^FAIL' "$result"; then
      failures=$((failures + 1))
    elif ! grep -Eq '^DONE pass=[1-9][0-9]* fail=0( kept)?$' "$result"; then
      # A FAIL line can get lost (a full disk), but the DONE line still counts it.
      echo "FAIL: $de: the VM test lost a FAIL line or passed no check (see $run_dir/vmtest.out)"
      failures=$((failures + 1))
    fi
  else
    echo "FAIL: $de: the VM test did not finish (see $run_dir/vmtest.out)"
    failures=$((failures + 1))
  fi
done
echo "SUMMARY: ${#desktops[@]} desktop(s), $failures with failures"
[[ $failures -eq 0 ]]
