#!/bin/bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# tests/qemu/build-image.sh: run by tests/qemu-arch.sh inside a privileged archlinux container.
# Builds /out/root.img (ext4) plus kernel and initramfs for a direct-kernel QEMU boot, with the
# packages listed in /out/pkgs.txt and root's SSH key from /out/id_vm.pub.
# Writes /out/BUILD_DONE on success or /out/BUILD_FAILED on error.
set -euo pipefail

LIGHTXDM_CONTAINER_TOKEN="1"

check_confinement() {
  if [[ $# -ne 4 ]]; then
    echo "Error: check_confinement requires 4 arguments: <token> <marker1> <marker2> <mountinfo>" >&2
    return 1
  fi
  local token=$1 marker1=$2 marker2=$3 mountinfo=$4
  if [[ "$token" != "$LIGHTXDM_CONTAINER_TOKEN" ]]; then
    echo "Error: refusing build-image.sh execution outside the wrapper-launched container (missing or invalid LIGHTXDM_IN_CONTAINER token). Run 'bash tests/qemu-arch.sh' instead." >&2
    return 1
  fi
  if [[ ( -z "$marker1" || ! -e "$marker1" || -d "$marker1" ) && ( -z "$marker2" || ! -e "$marker2" || -d "$marker2" ) ]]; then
    echo "Error: refusing build-image.sh execution without a container runtime marker ($marker1 or $marker2). Run 'bash tests/qemu-arch.sh' instead." >&2
    return 1
  fi
  if [[ -z "$mountinfo" || ! -r "$mountinfo" || -d "$mountinfo" ]]; then
    echo "Error: refusing build-image.sh execution without a readable mountinfo file ($mountinfo). Run 'bash tests/qemu-arch.sh' instead." >&2
    return 1
  fi
  local IFS=$' \t\n'
  local f1 _f2 _f3 _f4 mountpoint _rest has_out_mount=0
  while read -r f1 _f2 _f3 _f4 mountpoint _rest || [[ -n "${f1:-}" ]]; do
    if [[ -n "${f1:-}" && "$f1" != \#* && "${mountpoint:-}" == "/out" ]]; then
      has_out_mount=1
      break
    fi
  done <"$mountinfo"
  if [[ $has_out_mount -ne 1 ]]; then
    echo "Error: refusing build-image.sh execution without /out mounted in $mountinfo. Run 'bash tests/qemu-arch.sh' instead." >&2
    return 1
  fi
  return 0
}

if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  return 0
fi

if [[ "${1:-}" == "--check-confinement" ]]; then
  if [[ $# -ne 5 ]]; then
    echo "Error: --check-confinement requires 4 arguments: <token> <marker1> <marker2> <mountinfo>" >&2
    exit 1
  fi
  if check_confinement "$2" "$3" "$4" "$5"; then
    exit 0
  fi
  exit 1
fi

for arg in "$@"; do
  if [[ "$arg" == "--check-confinement" ]]; then
    echo "Error: --check-confinement cannot be combined with other arguments" >&2
    exit 1
  fi
done

uid="${1:-}"
gid="${2:-}"
if [[ $# -ne 2 || ! "$uid" =~ ^[0-9]+$ || ! "$gid" =~ ^[0-9]+$ ]]; then
  echo "Error: refusing build-image.sh execution with missing or invalid numeric uid/gid arguments (expected: <uid> <gid> matching ^[0-9]+$)." >&2
  exit 1
fi

if ! check_confinement "${LIGHTXDM_IN_CONTAINER:-}" /.dockerenv /run/.containerenv /proc/self/mountinfo; then
  exit 1
fi

trap 'echo "rc=$?" > /out/BUILD_FAILED' ERR
pacman -Sy --noconfirm --needed arch-install-scripts e2fsprogs >/dev/null
root=/build/root
mkdir -p "$root"
# The container's pacman.conf has NoExtract rules (pacman.conf, mirrorlist, locales, man pages)
# that pacstrap would apply to the VM too; use a copy without them.
grep -v '^NoExtract' /etc/pacman.conf > /build/pacman.conf
mapfile -t pkgs < <(tr -s ' ' '\n' < /out/pkgs.txt | grep -v '^$')
# pacstrap mounts the kernel's only devtmpfs (the host's /dev) at $root/dev, so systemd's tmpfiles
# hook would re-group host device nodes with the image's gids; the VM's boot runs tmpfiles itself.
# HookDir is not prefixed with the -r root, so this container-side mask overrides the image's hook.
install -d /etc/pacman.d/hooks
ln -sf /dev/null /etc/pacman.d/hooks/21-systemd-tmpfiles.hook
pacstrap -C /build/pacman.conf -c -K "$root" base linux mkinitcpio openssh sudo "${pkgs[@]}"
# The hook was renamed before (30- became 21- in systemd 259-2), and a stale mask fails silently.
if grep -q "running '.*systemd-tmpfiles\.hook'" "$root/var/log/pacman.log"; then
  echo "Error: systemd's tmpfiles hook ran in the image root; update its mask in build-image.sh" >&2
  false
fi
cp /etc/pacman.d/mirrorlist "$root/etc/pacman.d/mirrorlist"
test -f "$root/etc/pacman.conf"

echo lightxdm-vm > "$root/etc/hostname"
echo '/dev/vda / ext4 rw,relatime 0 1' > "$root/etc/fstab"
cat > "$root/etc/systemd/network/20-wired.network" <<'EOF'
[Match]
Name=en*
[Network]
DHCP=yes
EOF
ln -sf /run/systemd/resolve/stub-resolv.conf "$root/etc/resolv.conf"
install -d -m700 "$root/root/.ssh"
# SSH is key-only: the test user's fixed password must work only at the TTY1 console.
printf '%s\n' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' > "$root/etc/ssh/sshd_config.d/10-lightxdm-test.conf"
install -m600 /out/id_vm.pub "$root/root/.ssh/authorized_keys"
# The test user runs install.sh, which calls sudo; inside this throwaway VM it needs no password.
echo '%wheel ALL=(ALL:ALL) NOPASSWD: ALL' > "$root/etc/sudoers.d/10-wheel"
chmod 440 "$root/etc/sudoers.d/10-wheel"
# shellcheck disable=SC2016  # the script expands inside the chroot
arch-chroot "$root" bash -euc '
  systemctl enable systemd-networkd systemd-resolved sshd
  # Host keys made now stay fixed in the image, so the harness can pin them.
  ssh-keygen -A
  useradd -m -G wheel -s /bin/bash tester
  echo "tester:lightxdm-test" | chpasswd
  kver=$(ls /usr/lib/modules)
  # No autodetect: the container would detect the build host, not the VM.
  mkinitcpio -k "$kver" -S autodetect -g /boot/initramfs-vm.img
'
cp "$root/etc/ssh/ssh_host_ed25519_key.pub" /out/host_key.pub
cp "$root/boot/vmlinuz-linux" /out/vmlinuz
cp "$root/boot/initramfs-vm.img" /out/initramfs.img
rm -f /out/root.img
mkfs.ext4 -q -L root -d "$root" /out/root.img 16G
chown "$uid:$gid" /out/root.img /out/vmlinuz /out/initramfs.img /out/host_key.pub
# The container's sandboxed download (DownloadUser = alpm) leaves 0700 download-* dirs owned by its
# alpm uid in the shared cache: drop them and give the cache back to the user as well.
rm -rf /var/cache/pacman/pkg/download-*
chown -R "$uid:$gid" /var/cache/pacman/pkg
echo rc=0 > /out/BUILD_DONE
