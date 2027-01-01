#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# mkinitcpio busybox hook, drop-in, readiness checks, atomic install/rollback, removal, and refresh.
# shellcheck shell=bash source-path=SCRIPTDIR/../..
# shellcheck disable=SC2030,SC2031,SC2034,SC2153,SC2154

# ---------------------------------------------------------------------------
# 1. initcpio_hook_files and initcpio_hook_problem
# ---------------------------------------------------------------------------
disk_init_case="$TMP_DIR/disk_initramfs"
rm -rf -- "$disk_init_case"
mkdir -p "$disk_init_case/bin" "$disk_init_case/root/etc/mkinitcpio.conf.d" \
  "$disk_init_case/root/etc/mkinitcpio.d" "$disk_init_case/modules/$(uname -r)"

# The places of the three files, by default and below INITCPIO_ROOT.
di_files_ok=1
di_files_report=""
di_def_files="$(env -u INITCPIO_ROOT bash -c 'source "$1/lib/common.sh"; source "$1/lib/disk-initramfs.sh"; initcpio_hook_files f; printf "%s\n" "${f[@]}"' _ "$REPO_ROOT")"
di_def_want=$'/etc/initcpio/hooks/lightxdm\n/etc/initcpio/install/lightxdm\n/etc/mkinitcpio.conf.d/lightxdm.conf'
di_root_files="$(INITCPIO_ROOT="$disk_init_case/root" bash -c 'source "$1/lib/common.sh"; source "$1/lib/disk-initramfs.sh"; initcpio_hook_files f; printf "%s\n" "${f[@]}"' _ "$REPO_ROOT")"
di_root_want="$disk_init_case/root/etc/initcpio/hooks/lightxdm
$disk_init_case/root/etc/initcpio/install/lightxdm
$disk_init_case/root/etc/mkinitcpio.conf.d/lightxdm.conf"
if [[ "$di_def_files" != "$di_def_want" || "$di_root_files" != "$di_root_want" ]]; then
  di_files_ok=0
  di_files_report="def=[$di_def_files] root=[$di_root_files]"
fi
if [[ $di_files_ok -eq 1 ]]; then
  pass "initcpio_hook_files lists the three destination paths (default and INITCPIO_ROOT)"
else
  fail "initcpio_hook_files ($di_files_report)"
fi

# Source lib/disk-initramfs.sh into the harness (install.sh already provides lib/common.sh).
# shellcheck source=lib/disk-initramfs.sh disable=SC1091
source "$REPO_ROOT/lib/disk-initramfs.sh"

# Minimal PATH containing standard utilities plus stand-in mkinitcpio/lsinitcpio/keyctl so each
# missing-tool check can drop one binary without touching host tools.
di_prob_bin="$disk_init_case/prob_bin"
mkdir -p "$di_prob_bin"
for di_u in bash awk cat cmp cp env find grep ln mkdir mv rm rmdir sed sha256sum sort stat uname mktemp chmod; do
  if di_p="$(PATH="/usr/bin:/bin" command -v "$di_u" 2>/dev/null)"; then
    ln -sf "$di_p" "$di_prob_bin/$di_u"
  fi
done
for di_t in mkinitcpio lsinitcpio keyctl; do
  printf '#!/usr/bin/env bash\nexit 0\n' >"$di_prob_bin/$di_t"
  chmod +x "$di_prob_bin/$di_t"
done

di_setup_clean_machine() {
  local root="$1"
  rm -rf -- "$root"
  mkdir -p "$root/etc/mkinitcpio.conf.d" "$root/etc/mkinitcpio.d" "$root/modules/$(uname -r)"
  cat >"$root/etc/mkinitcpio.conf" <<'EOF'
MODULES=()
BINARIES=()
FILES=()
HOOKS=(base udev autodetect microcode modconf kms keyboard keymap consolefont block encrypt filesystems fsck)
EOF
  cat >"$root/etc/mkinitcpio.d/linux.preset" <<'EOF'
#ALL_config="/etc/mkinitcpio.conf"
ALL_kver="/boot/vmlinuz-linux"
PRESETS=('default' 'fallback')
default_image="/boot/initramfs-linux.img"
fallback_image="/boot/initramfs-linux-fallback.img"
EOF
  printf 'BOOT_IMAGE=/vmlinuz-linux cryptdevice=UUID=1111-2222:cryptroot root=/dev/mapper/cryptroot rw\n' >"$root/cmdline"
}

di_run_problem() {
  local root="$1" path_override="${2:-$di_prob_bin}"
  local kmod="${3:-$root/modules}" cmdl="${4:-$root/cmdline}"
  PATH="$path_override" INITCPIO_ROOT="$root" KERNEL_MODULES_DIR="$kmod" KERNEL_CMDLINE_FILE="$cmdl" \
    initcpio_hook_problem
}

di_prob_root="$disk_init_case/prob_root"
di_setup_clean_machine "$di_prob_root"
di_prob_ok=1
di_prob_report=""

# Clean machine passes silently and changes nothing.
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 0 || -n "$di_out" ]]; then
  di_prob_ok=0
  di_prob_report+=" [clean rc=$di_rc out=$di_out]"
fi

# Missing tools: mkinitcpio, lsinitcpio, keyctl one at a time.
for di_miss in mkinitcpio lsinitcpio keyctl; do
  di_tbin="$disk_init_case/miss_$di_miss"
  rm -rf -- "$di_tbin"
  cp -a "$di_prob_bin" "$di_tbin"
  rm -f "$di_tbin/$di_miss"
  set +e
  di_out="$(di_run_problem "$di_prob_root" "$di_tbin" 2>&1)"
  di_rc=$?
  set -e
  if [[ $di_rc -ne 1 || "$di_out" != *"$di_miss"* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
    di_prob_ok=0
    di_prob_report+=" [missing $di_miss rc=$di_rc out=$di_out]"
  fi
done

# Missing modules directory for running kernel.
set +e
di_out="$(di_run_problem "$di_prob_root" "$di_prob_bin" "$disk_init_case/empty_mods" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"$(uname -r)"* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [missing kmod rc=$di_rc out=$di_out]"
fi

# encrypt missing from HOOKS (plain and via drop-in overriding HOOKS).
di_setup_clean_machine "$di_prob_root"
printf 'HOOKS=(base systemd autodetect sd-encrypt filesystems)\n' >"$di_prob_root/etc/mkinitcpio.conf"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"encrypt"* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [no encrypt rc=$di_rc out=$di_out]"
fi

# Drop-in order: base lacks encrypt, 10-add.conf adds encrypt -> passes; 20-drop.conf removes encrypt -> fails.
printf 'HOOKS=(base udev block encrypt filesystems)\n' >"$di_prob_root/etc/mkinitcpio.conf.d/10-add.conf"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 0 || -n "$di_out" ]]; then
  di_prob_ok=0
  di_prob_report+=" [dropin adds encrypt rc=$di_rc out=$di_out]"
fi
printf 'HOOKS=(base udev block filesystems)\n' >"$di_prob_root/etc/mkinitcpio.conf.d/20-drop.conf"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"encrypt"* ]]; then
  di_prob_ok=0
  di_prob_report+=" [dropin drops encrypt rc=$di_rc out=$di_out]"
fi

# Network unlock hooks: netconf, dropbear, tinyssh, encryptssh.
for di_nh in netconf dropbear tinyssh encryptssh; do
  di_setup_clean_machine "$di_prob_root"
  printf 'HOOKS=(base udev %s block encrypt filesystems)\n' "$di_nh" >"$di_prob_root/etc/mkinitcpio.conf"
  set +e
  di_out="$(di_run_problem "$di_prob_root" 2>&1)"
  di_rc=$?
  set -e
  if [[ $di_rc -ne 1 || "$di_out" != *"$di_nh"* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
    di_prob_ok=0
    di_prob_report+=" [net hook $di_nh rc=$di_rc out=$di_out]"
  fi
done

# plymouth in HOOKS (including via drop-in).
di_setup_clean_machine "$di_prob_root"
printf 'HOOKS+=(plymouth)\n' >"$di_prob_root/etc/mkinitcpio.conf.d/50-plymouth.conf"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"plymouth"* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [plymouth rc=$di_rc out=$di_out]"
fi

# crypto_keyfile.bin in FILES.
di_setup_clean_machine "$di_prob_root"
printf 'FILES=(/crypto_keyfile.bin)\n' >>"$di_prob_root/etc/mkinitcpio.conf"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"crypto_keyfile.bin"* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [FILES keyfile rc=$di_rc out=$di_out]"
fi

# cryptkey= on kernel line.
di_setup_clean_machine "$di_prob_root"
printf 'cryptdevice=UUID=1111:cryptroot cryptkey=rootfs:/etc/key root=/dev/mapper/cryptroot\n' >"$di_prob_root/cmdline"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"cryptkey="* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [cryptkey rc=$di_rc out=$di_out]"
fi

# crypto= on kernel line (plain dm-crypt, not LUKS).
di_setup_clean_machine "$di_prob_root"
printf 'cryptdevice=/dev/sda2:cryptroot crypto=sha512:aes-xts-plain64:512:0: root=/dev/mapper/cryptroot\n' >"$di_prob_root/cmdline"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"crypto="* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [crypto rc=$di_rc out=$di_out]"
fi

# No cryptdevice= on kernel line (and substring foo=cryptdevice=bar must not count).
di_setup_clean_machine "$di_prob_root"
printf 'BOOT_IMAGE=/vmlinuz-linux root=/dev/sda2 foo=cryptdevice=bar rw\n' >"$di_prob_root/cmdline"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"cryptdevice="* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [no cryptdevice rc=$di_rc out=$di_out]"
fi

# Presets setting ALL_config=, default_config=, or <preset>_config=.
di_setup_clean_machine "$di_prob_root"
cat >"$di_prob_root/etc/mkinitcpio.d/linux.preset" <<'EOF'
ALL_config="/etc/mkinitcpio.conf"
ALL_kver="/boot/vmlinuz-linux"
PRESETS=('default')
default_image="/boot/initramfs-linux.img"
EOF
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"$di_prob_root/etc/mkinitcpio.d/linux.preset"* ||
  "$di_out" != *'ALL_config="/etc/mkinitcpio.conf"'* || "$di_out" != *"comment"* ||
  "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [ALL_config rc=$di_rc out=$di_out]"
fi

di_setup_clean_machine "$di_prob_root"
cat >"$di_prob_root/etc/mkinitcpio.d/linux.preset" <<'EOF'
PRESETS=('default' 'fallback')
default_config="/etc/mkinitcpio-default.conf"
default_image="/boot/initramfs-linux.img"
EOF
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"linux.preset"* ||
  "$di_out" != *'default_config="/etc/mkinitcpio-default.conf"'* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [default_config rc=$di_rc out=$di_out]"
fi

di_setup_clean_machine "$di_prob_root"
cat >"$di_prob_root/etc/mkinitcpio.d/linux-lts.preset" <<'EOF'
PRESETS=('default' 'custom')
default_image="/boot/initramfs-linux-lts.img"
custom_config="/etc/mkinitcpio-custom.conf"
custom_image="/boot/initramfs-linux-lts-custom.img"
EOF
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"linux-lts.preset"* ||
  "$di_out" != *'custom_config="/etc/mkinitcpio-custom.conf"'* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [custom_config rc=$di_rc out=$di_out]"
fi

# Without a preset mkinitcpio -P builds nothing.
di_setup_clean_machine "$di_prob_root"
rm -f -- "$di_prob_root/etc/mkinitcpio.d/linux.preset"
set +e
di_out="$(di_run_problem "$di_prob_root" 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 1 || "$di_out" != *"no preset in $di_prob_root/etc/mkinitcpio.d,"* || "$(wc -l <<<"$di_out")" -ne 1 ]]; then
  di_prob_ok=0
  di_prob_report+=" [no preset rc=$di_rc out=$di_out]"
fi

if [[ $di_prob_ok -eq 1 ]]; then
  pass "initcpio_hook_problem reports every blocking condition in one sentence and passes on a ready setup"
else
  fail "initcpio_hook_problem checks:$di_prob_report"
fi

# ---------------------------------------------------------------------------
# 2. The busybox ash hook (initcpio/hooks/lightxdm)
# ---------------------------------------------------------------------------
di_hook_case="$disk_init_case/hook_runtime"
mkdir -p "$di_hook_case/bin" "$di_hook_case/fs/dev/mapper"

# Patch /crypto_keyfile.bin and /dev/mapper/ into the test root and verify exact replacement counts.
di_hook_copy="$di_hook_case/lightxdm.hook"
sed -e "s|/crypto_keyfile.bin|$di_hook_case/fs/crypto_keyfile.bin|g" \
    -e "s|/dev/mapper/|$di_hook_case/fs/dev/mapper/|g" \
    "$REPO_ROOT/initcpio/hooks/lightxdm" >"$di_hook_copy"
di_patch_ok=1
if grep -Fq '/crypto_keyfile.bin' "$di_hook_copy" && ! grep -Fq "$di_hook_case/fs/crypto_keyfile.bin" "$di_hook_copy"; then
  di_patch_ok=0
fi
if [[ "$(grep -Fc "$di_hook_case/fs/crypto_keyfile.bin" "$di_hook_copy")" -ne 3 ||
  "$(grep -Fc "$di_hook_case/fs/dev/mapper/" "$di_hook_copy")" -ne 1 ]]; then
  di_patch_ok=0
fi

# Stand-ins for keyctl and plymouth; keyctl records argv, env check, and exact stdin bytes.
cat >"$di_hook_case/bin/keyctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$HOOK_KEYCTL_LOG"
if [[ "${HOOK_KEYCTL_FAIL:-0}" == 1 ]]; then
  exit 1
fi
if [[ "$1" == padd ]]; then
  cat >"$HOOK_KEYCTL_STDIN"
  echo "987654"
  exit 0
fi
exit 0
EOF
cat >"$di_hook_case/bin/plymouth" <<'EOF'
#!/usr/bin/env bash
[[ "${HOOK_PLYMOUTH_ACTIVE:-0}" == 1 && "${1:-}" == --ping ]]
EOF
chmod +x "$di_hook_case/bin/keyctl" "$di_hook_case/bin/plymouth"

di_ash_cmd=(bash)
if [[ -x /usr/lib/initcpio/busybox ]]; then
  di_ash_cmd=(/usr/lib/initcpio/busybox ash)
fi
di_ash_opts=()

di_run_hook() {
  local input="$1" cryptdev="$2" cryptkey_val="$3" crypto_val="$4" plymouth_on="$5" keyctl_fail="$6"
  rm -f "$di_hook_case/fs/crypto_keyfile.bin" "$di_hook_case/keyctl.log" "$di_hook_case/keyctl.stdin"
  # Copy existing pre-seeded files only if caller created them after reset; callers that pre-seed pass flag 7.
  if [[ "${7:-}" == keep_keyfile ]]; then
    printf 'existing' >"$di_hook_case/fs/crypto_keyfile.bin"
  fi
  # shellcheck disable=SC2016  # $1 expands inside the ash child
  HOOK_KEYCTL_LOG="$di_hook_case/keyctl.log" \
  HOOK_KEYCTL_STDIN="$di_hook_case/keyctl.stdin" \
  HOOK_PLYMOUTH_ACTIVE="$plymouth_on" \
  HOOK_KEYCTL_FAIL="$keyctl_fail" \
  PATH="$di_hook_case/bin:/usr/bin:/bin" \
  cryptdevice="$cryptdev" \
  cryptkey="$cryptkey_val" \
  crypto="$crypto_val" \
    "${di_ash_cmd[@]}" "${di_ash_opts[@]}" -c '. "$1"; run_hook' _ "$di_hook_copy" <<<"$input" >/dev/null 2>&1
}

di_hook_ok=$di_patch_ok
di_hook_report=""
if [[ $di_patch_ok -ne 1 ]]; then
  di_hook_report+=" [hook sed patch count mismatch]"
fi

# Positive passphrase cases: plain, options behind name, LVM on LUKS, spaces at both ends,
# backslashes, quotes, literal $HOME, and non-ASCII letters.
di_pw_cases=(
  "plain|UUID=1234:cryptroot|secret123"
  "colon|/dev/disk/by-path/pci-0000\:00\:1f.2-ata-1:cryptroot|colonpass"
  "options|UUID=1234:cryptroot:allow-discards,no-read-workqueue|optpass!"
  "lvm|PARTUUID=abcd:cryptlvm|lvmpass"
  "spaces|UUID=1234:cryptroot|  padded  pass  "
  "backslash|UUID=1234:cryptroot|a\\b\\\\c\\n"
  "quotes|UUID=1234:cryptroot|s\"q'b\`x"
  "dollar_home|UUID=1234:cryptroot|\$HOME/\$USER"
  "non_ascii|UUID=1234:cryptroot|şifre-üöç-日本語"
)
for di_case in "${di_pw_cases[@]}"; do
  IFS='|' read -r di_label di_cdev di_pw <<<"$di_case"
  set +e
  di_run_hook "$di_pw" "$di_cdev" "" "" 0 0
  di_rc=$?
  set -e
  di_kf="$di_hook_case/fs/crypto_keyfile.bin"
  di_ks="$di_hook_case/keyctl.stdin"
  di_kl="$di_hook_case/keyctl.log"
  di_mode="$(stat -c %a -- "$di_kf" 2>/dev/null || true)"
  di_kf_bytes="$(cat -- "$di_kf" 2>/dev/null && printf .)"
  di_ks_bytes="$(cat -- "$di_ks" 2>/dev/null && printf .)"
  if [[ $di_rc -ne 0 || "$di_mode" != 600 || "$di_kf_bytes" != "${di_pw}." ||
    "$di_ks_bytes" != "${di_pw}." || ! -f "$di_kl" ]] ||
    [[ "$(cat -- "$di_kl")" != $'padd user cryptsetup @u\ntimeout 987654 150' ]]; then
    di_hook_ok=0
    di_hook_report+=" [$di_label rc=$di_rc mode=$di_mode kf=$di_kf_bytes ks=$di_ks_bytes log=$(tr '\n' ';' <"$di_kl" 2>/dev/null)]"
  fi
done

# Empty line: writes no keyfile, invokes no keyctl, returns 0.
set +e
di_run_hook "" "UUID=1234:cryptroot" "" "" 0 0
di_rc=$?
set -e
if [[ $di_rc -ne 0 || -e "$di_hook_case/fs/crypto_keyfile.bin" || -e "$di_hook_case/keyctl.log" ]]; then
  di_hook_ok=0
  di_hook_report+=" [empty line rc=$di_rc]"
fi

# Step-aside cases: unset cryptdevice, cryptkey set, crypto set, existing /crypto_keyfile.bin,
# existing /dev/mapper/<name> (also behind a device with colons), rd.debug, and active plymouth.
for di_skip_case in no_cryptdevice cryptkey crypto existing_keyfile traced existing_mapper existing_mapper_colon plymouth; do
  rm -f "$di_hook_case/fs/dev/mapper/cryptroot" "$di_hook_case/fs/crypto_keyfile.bin" "$di_hook_case/keyctl.log"
  # mkinitcpio's init runs the hooks under "set -x" with rd.debug: then the passphrase must not reach this shell.
  di_ash_opts=()
  [[ "$di_skip_case" != traced ]] || di_ash_opts=(-x)
  set +e
  case "$di_skip_case" in
    no_cryptdevice) di_run_hook "pw" "" "" "" 0 0 ;;
    cryptkey) di_run_hook "pw" "UUID=1:cryptroot" "rootfs:/key" "" 0 0 ;;
    crypto) di_run_hook "pw" "/dev/sda2:cryptroot" "" "sha512:aes-xts-plain64:512:0:" 0 0 ;;
    existing_keyfile) di_run_hook "pw" "UUID=1:cryptroot" "" "" 0 0 keep_keyfile ;;
    traced) di_run_hook "pw" "UUID=1:cryptroot" "" "" 0 0 ;;
    existing_mapper)
      : >"$di_hook_case/fs/dev/mapper/cryptroot"
      di_run_hook "pw" "UUID=1:cryptroot:allow-discards" "" "" 0 0
      rm -f "$di_hook_case/fs/dev/mapper/cryptroot"
      ;;
    existing_mapper_colon)
      : >"$di_hook_case/fs/dev/mapper/cryptroot"
      di_run_hook "pw" "/dev/disk/by-path/pci-0000\:00\:1f.2-ata-1:cryptroot" "" "" 0 0
      ;;
    plymouth) di_run_hook "pw" "UUID=1:cryptroot" "" "" 1 0 ;;
  esac
  di_rc=$?
  set -e
  if [[ "$di_skip_case" == existing_keyfile ]]; then
    if [[ $di_rc -ne 0 || "$(cat -- "$di_hook_case/fs/crypto_keyfile.bin")" != existing || -e "$di_hook_case/keyctl.log" ]]; then
      di_hook_ok=0
      di_hook_report+=" [step-aside $di_skip_case rc=$di_rc]"
    fi
  else
    if [[ $di_rc -ne 0 || -e "$di_hook_case/fs/crypto_keyfile.bin" || -e "$di_hook_case/keyctl.log" ]]; then
      di_hook_ok=0
      di_hook_report+=" [step-aside $di_skip_case rc=$di_rc]"
    fi
  fi
done

# Failing keyctl: still writes /crypto_keyfile.bin (mode 600) and returns 0.
set +e
di_run_hook "fallback-pw" "UUID=1234:cryptroot" "" "" 0 1
di_rc=$?
set -e
if [[ $di_rc -ne 0 || "$(stat -c %a -- "$di_hook_case/fs/crypto_keyfile.bin" 2>/dev/null)" != 600 ||
  "$(cat -- "$di_hook_case/fs/crypto_keyfile.bin" 2>/dev/null)" != "fallback-pw" ||
  "$(cat -- "$di_hook_case/keyctl.log" 2>/dev/null)" != "padd user cryptsetup @u" ]]; then
  di_hook_ok=0
  di_hook_report+=" [failing keyctl rc=$di_rc]"
fi

if [[ $di_hook_ok -eq 1 ]]; then
  pass "initcpio/hooks/lightxdm handles passphrases, special characters, step-aside cases, and failing keyctl (${di_ash_cmd[*]})"
else
  fail "initcpio/hooks/lightxdm runtime checks:$di_hook_report"
fi

# ---------------------------------------------------------------------------
# 3. The drop-in (initcpio/lightxdm.conf)
# ---------------------------------------------------------------------------
di_drop_case="$disk_init_case/dropin"
mkdir -p "$di_drop_case/hooks" "$di_drop_case/install"
cp "$REPO_ROOT/initcpio/hooks/lightxdm" "$di_drop_case/hooks/lightxdm"
cp "$REPO_ROOT/initcpio/install/lightxdm" "$di_drop_case/install/lightxdm"

di_eval_dropin() {
  local hooks_init="$1" hooks_dir="$2" install_dir="${3:-}"
  _d_hooks="$hooks_dir" _d_install="$install_dir" PATH="${4:-$di_hook_case/bin:$PATH}" \
    "$BASH" -c "$hooks_init; source \"\$1\"; printf '%s ' \"\${HOOKS[@]}\"" _ "$REPO_ROOT/initcpio/lightxdm.conf"
}

di_drop_ok=1
di_drop_report=""
di_drop_cases=(
  "first|HOOKS=(encrypt filesystems)|$di_drop_case/hooks|$di_drop_case/install|lightxdm encrypt filesystems "
  "last|HOOKS=(base udev block encrypt)|$di_drop_case/hooks|$di_drop_case/install|base udev block lightxdm encrypt "
  "twice|HOOKS=(base encrypt udev encrypt)|$di_drop_case/hooks|$di_drop_case/install|base lightxdm encrypt udev encrypt "
  "missing|HOOKS=(base udev block filesystems)|$di_drop_case/hooks|$di_drop_case/install|base udev block filesystems "
  "already|HOOKS=(base lightxdm encrypt filesystems)|$di_drop_case/hooks|$di_drop_case/install|base lightxdm encrypt filesystems "
  "string|HOOKS='base udev encrypt filesystems'|$di_drop_case/hooks|$di_drop_case/install|base udev lightxdm encrypt filesystems "
  "no_hook_file|HOOKS=(base udev block encrypt filesystems)|$di_drop_case/empty_hooks|$di_drop_case/install|base udev block encrypt filesystems "
  "no_install_file|HOOKS=(base udev block encrypt filesystems)|$di_drop_case/hooks|$di_drop_case/empty_install|base udev block encrypt filesystems "
)
for di_dc in "${di_drop_cases[@]}"; do
  IFS='|' read -r di_dl di_init di_hd di_id di_want <<<"$di_dc"
  di_got="$(di_eval_dropin "$di_init" "$di_hd" "$di_id")"
  if [[ "$di_got" != "$di_want" ]]; then
    di_drop_ok=0
    di_drop_report+=" [$di_dl got='$di_got' want='$di_want']"
  fi
done

# Without keyctl the hook could not be built in, and mkinitcpio would end with an error.
mkdir -p "$di_drop_case/no_keyctl"
di_got="$(di_eval_dropin 'HOOKS=(base encrypt)' "$di_drop_case/hooks" "$di_drop_case/install" "$di_drop_case/no_keyctl")"
if [[ "$di_got" != "base encrypt " ]]; then
  di_drop_ok=0
  di_drop_report+=" [no_keyctl got='$di_got']"
fi

# mkinitcpio joins its files with cat, also after a last line without a newline.
printf 'HOOKS=(base encrypt)' | cat - "$REPO_ROOT/initcpio/lightxdm.conf" >"$di_drop_case/joined"
di_got="$(_d_hooks="$di_drop_case/hooks" _d_install="$di_drop_case/install" PATH="$di_hook_case/bin:$PATH" bash -c '. "$1" && printf "%s " "${HOOKS[@]}"' _ "$di_drop_case/joined" 2>&1)" || true
if [[ "$di_got" != "base lightxdm encrypt " ]]; then
  di_drop_ok=0
  di_drop_report+=" [joined got='$di_got']"
fi

if [[ $di_drop_ok -eq 1 ]]; then
  pass "initcpio/lightxdm.conf inserts lightxdm before encrypt and stays inert without the hook file or keyctl"
else
  fail "initcpio/lightxdm.conf checks:$di_drop_report"
fi

# ---------------------------------------------------------------------------
# 4. install_initcpio_hook with stand-ins (success, no-op, failures, later drop-in, signals)
# ---------------------------------------------------------------------------
di_inst_case="$disk_init_case/install"
mkdir -p "$di_inst_case/bin"

# Stand-in mkinitcpio that actually evaluates MKINITCPIO_CONF + .d/*.conf for trial builds and
# writes the resulting hook list into the trial image, plus supports failure/signal hooks.
cat >"$di_inst_case/bin/mkinitcpio" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$STUB_MK_LOG"
is_all=0
gen_img=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -P) is_all=1 ;;
    -g) gen_img="$2"; shift ;;
  esac
  shift
done
if [[ $is_all -eq 1 ]]; then
  count_file="${STUB_MK_P_COUNT_FILE:-}"
  n=1
  if [[ -n "$count_file" ]]; then
    if [[ -f "$count_file" ]]; then n=$(( $(cat "$count_file") + 1 )); fi
    printf '%d\n' "$n" >"$count_file"
  fi
  if [[ -n "${STUB_MK_P_SIGNAL:-}" && "$n" == 1 ]]; then
    echo "$$" >"$STUB_MK_LOG.pid"
    kill "-$STUB_MK_P_SIGNAL" "$PPID"
    exec sleep "${STUB_MK_P_SLEEP:-30}"
  fi
  if [[ "${STUB_MK_P_FAIL_MODE:-none}" == "once" && "$n" == 1 ]]; then
    exit 1
  elif [[ "${STUB_MK_P_FAIL_MODE:-none}" == "always" ]]; then
    exit 1
  fi
  # Record whether lightxdm.conf existed when this -P ran.
  if [[ -n "${STUB_MK_P_STATE_LOG:-}" ]]; then
    if [[ -f "${MKINITCPIO_CONF}.d/lightxdm.conf" ]]; then
      printf 'P#%d:conf=present\n' "$n" >>"$STUB_MK_P_STATE_LOG"
    else
      printf 'P#%d:conf=absent\n' "$n" >>"$STUB_MK_P_STATE_LOG"
    fi
  fi
  exit 0
fi
if [[ -n "${STUB_MK_TRIAL_SIGNAL:-}" ]]; then
  kill "-$STUB_MK_TRIAL_SIGNAL" "$PPID"
  exec sleep 30
fi
if [[ "${STUB_MK_TRIAL_FAIL:-0}" == 1 ]]; then
  echo "stub trial build failed" >&2
  exit 1
fi
# Evaluate MKINITCPIO_CONF + MKINITCPIO_CONF.d/*.conf like real mkinitcpio.
HOOKS=()
_d_hooks="${MKINITCPIO_HOOKS:-}"
_d_install="${MKINITCPIO_INSTALL:-}"
# shellcheck disable=SC1090
. "$MKINITCPIO_CONF"
if [[ -d "${MKINITCPIO_CONF}.d" ]]; then
  while IFS= read -r -d '' f; do
    # shellcheck disable=SC1090
    [[ -r "${MKINITCPIO_CONF}.d/$f" ]] && . "${MKINITCPIO_CONF}.d/$f"
  done < <(LC_ALL=C.UTF-8 find "${MKINITCPIO_CONF}.d" -maxdepth 1 -xtype f -name '*.conf' -print0 | sed -z 's/.*\///' | LC_ALL=C.UTF-8 sort -zVu)
fi
{
  for h in "${HOOKS[@]}"; do
    printf 'hooks/%s\n' "$h"
    if [[ "$h" == lightxdm && "${STUB_OMIT_KEYCTL:-0}" != 1 ]]; then
      printf 'usr/bin/keyctl\n'
    fi
  done
} >"$gen_img"
EOF
cat >"$di_inst_case/bin/lsinitcpio" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${STUB_LS_SIGNAL:-}" ]]; then
  kill "-$STUB_LS_SIGNAL" "$PPID"
  exec sleep 30
fi
cat -- "$1"
EOF
chmod +x "$di_inst_case/bin/mkinitcpio" "$di_inst_case/bin/lsinitcpio"
cp "$di_prob_bin/keyctl" "$di_inst_case/bin/keyctl"

di_inst_ok=1
di_inst_report=""

di_new_inst_root() {
  local r="$1"
  rm -rf -- "$r"
  mkdir -p "$r/etc/mkinitcpio.conf.d" "$r/etc/mkinitcpio.d"
  printf 'HOOKS=(base udev block encrypt filesystems)\n' >"$r/etc/mkinitcpio.conf"
}

# (a) Success + mode 644 + idempotent second call (does nothing and says nothing).
di_r="$di_inst_case/r_ok"
di_new_inst_root "$di_r"
: >"$di_inst_case/ok.log"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_inst_case/ok.log" \
  INITCPIO_ROOT="$di_r" TMPDIR="$di_inst_case" install_initcpio_hook 2>&1)"
di_rc=$?
set -e
di_m1="$(stat -c %a -- "$di_r/etc/initcpio/hooks/lightxdm" 2>/dev/null || true)"
di_m2="$(stat -c %a -- "$di_r/etc/initcpio/install/lightxdm" 2>/dev/null || true)"
di_m3="$(stat -c %a -- "$di_r/etc/mkinitcpio.conf.d/lightxdm.conf" 2>/dev/null || true)"
if [[ $di_rc -ne 0 || "$di_m1:$di_m2:$di_m3" != "644:644:644" ]] ||
  ! cmp -s "$REPO_ROOT/initcpio/hooks/lightxdm" "$di_r/etc/initcpio/hooks/lightxdm" ||
  ! cmp -s "$REPO_ROOT/initcpio/install/lightxdm" "$di_r/etc/initcpio/install/lightxdm" ||
  ! cmp -s "$REPO_ROOT/initcpio/lightxdm.conf" "$di_r/etc/mkinitcpio.conf.d/lightxdm.conf" ||
  ! grep -Fq -- "-g " "$di_inst_case/ok.log" || ! grep -Fxq -- "-P" "$di_inst_case/ok.log"; then
  di_inst_ok=0
  di_inst_report+=" [success rc=$di_rc modes=$di_m1:$di_m2:$di_m3 log=$(cat "$di_inst_case/ok.log")]"
fi

# Second run when already current: does nothing and says nothing.
: >"$di_inst_case/noop.log"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_inst_case/noop.log" \
  INITCPIO_ROOT="$di_r" TMPDIR="$di_inst_case" install_initcpio_hook 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 0 || -n "$di_out" || -s "$di_inst_case/noop.log" ]]; then
  di_inst_ok=0
  di_inst_report+=" [noop rc=$di_rc out=$di_out log=$(cat "$di_inst_case/noop.log")]"
fi

# (b) Trial build fails: restores previous file content, removes newly created files, never runs -P.
di_r="$di_inst_case/r_trial_fail"
di_new_inst_root "$di_r"
mkdir -p "$di_r/etc/initcpio/hooks"
printf 'old-hook\n' >"$di_r/etc/initcpio/hooks/lightxdm"
: >"$di_inst_case/tf.log"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_inst_case/tf.log" STUB_MK_TRIAL_FAIL=1 \
  INITCPIO_ROOT="$di_r" TMPDIR="$di_inst_case" install_initcpio_hook 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -eq 0 || "$(cat "$di_r/etc/initcpio/hooks/lightxdm" 2>/dev/null)" != "old-hook" ||
  -e "$di_r/etc/initcpio/install/lightxdm" || -e "$di_r/etc/mkinitcpio.conf.d/lightxdm.conf" ||
  "$(grep -Fxc -- "-P" "$di_inst_case/tf.log" || true)" -ne 0 ]]; then
  di_inst_ok=0
  di_inst_report+=" [trial_fail rc=$di_rc log=$(cat "$di_inst_case/tf.log")]"
fi

# (c) Hook missing in trial image because a later-sorting drop-in resets HOOKS: trial image catches it and rolls back.
di_r="$di_inst_case/r_later_dropin"
di_new_inst_root "$di_r"
printf 'HOOKS=(base udev block encrypt filesystems)\n' >"$di_r/etc/mkinitcpio.conf.d/zz-reset.conf"
: >"$di_inst_case/ld.log"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_inst_case/ld.log" \
  INITCPIO_ROOT="$di_r" TMPDIR="$di_inst_case" install_initcpio_hook 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -eq 0 || "$di_out" != *"hooks/lightxdm"* ||
  -e "$di_r/etc/initcpio/hooks/lightxdm" || -e "$di_r/etc/initcpio/install/lightxdm" ||
  -e "$di_r/etc/mkinitcpio.conf.d/lightxdm.conf" ||
  "$(grep -Fxc -- "-P" "$di_inst_case/ld.log" || true)" -ne 0 ]]; then
  di_inst_ok=0
  di_inst_report+=" [later_dropin rc=$di_rc out=$di_out]"
fi

# Also catch usr/bin/keyctl missing in trial image.
di_r="$di_inst_case/r_no_keyctl"
di_new_inst_root "$di_r"
: >"$di_inst_case/nk.log"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_inst_case/nk.log" STUB_OMIT_KEYCTL=1 \
  INITCPIO_ROOT="$di_r" TMPDIR="$di_inst_case" install_initcpio_hook 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -eq 0 || "$di_out" != *"usr/bin/keyctl"* || -e "$di_r/etc/mkinitcpio.conf.d/lightxdm.conf" ||
  "$(grep -Fxc -- "-P" "$di_inst_case/nk.log" || true)" -ne 0 ]]; then
  di_inst_ok=0
  di_inst_report+=" [no_keyctl rc=$di_rc out=$di_out]"
fi

# (d) mkinitcpio -P fails once: restores files and runs mkinitcpio -P a second time with old files.
di_r="$di_inst_case/r_p_once"
di_new_inst_root "$di_r"
: >"$di_inst_case/p1.log"
: >"$di_inst_case/p1.state"
rm -f "$di_inst_case/p1.count"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_inst_case/p1.log" \
  STUB_MK_P_COUNT_FILE="$di_inst_case/p1.count" STUB_MK_P_FAIL_MODE=once \
  STUB_MK_P_STATE_LOG="$di_inst_case/p1.state" \
  INITCPIO_ROOT="$di_r" TMPDIR="$di_inst_case" install_initcpio_hook 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -eq 0 || "$(grep -Fxc -- "-P" "$di_inst_case/p1.log" || true)" -ne 2 ||
  "$(cat "$di_inst_case/p1.state" 2>/dev/null)" != "P#2:conf=absent" ||
  -e "$di_r/etc/mkinitcpio.conf.d/lightxdm.conf" || "$di_out" == *"Do not restart"* ]]; then
  di_inst_ok=0
  di_inst_report+=" [p_once rc=$di_rc log=$(cat "$di_inst_case/p1.log") state=$(cat "$di_inst_case/p1.state") out=$di_out]"
fi

# (e) mkinitcpio -P fails twice: last line warns not to restart before mkinitcpio -P ends without error.
di_r="$di_inst_case/r_p_twice"
di_new_inst_root "$di_r"
: >"$di_inst_case/p2.log"
rm -f "$di_inst_case/p2.count"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_inst_case/p2.log" \
  STUB_MK_P_COUNT_FILE="$di_inst_case/p2.count" STUB_MK_P_FAIL_MODE=always \
  INITCPIO_ROOT="$di_r" TMPDIR="$di_inst_case" install_initcpio_hook 2>&1)"
di_rc=$?
set -e
di_last_line="$(tail -n 1 <<<"$di_out")"
if [[ $di_rc -eq 0 || "$(grep -Fxc -- "-P" "$di_inst_case/p2.log" || true)" -ne 2 ||
  -e "$di_r/etc/mkinitcpio.conf.d/lightxdm.conf" ||
  "$di_last_line" != *"Do not restart"*"mkinitcpio -P"* ]]; then
  di_inst_ok=0
  di_inst_report+=" [p_twice rc=$di_rc last='$di_last_line']"
fi

if [[ $di_inst_ok -eq 1 ]]; then
  pass "install_initcpio_hook installs atomically, is idempotent, catches bad trial images, and rolls back on -P failure"
else
  fail "install_initcpio_hook checks:$di_inst_report"
fi

# (f) Signals HUP, INT, TERM across all three phases (trial build, lsinitcpio, mkinitcpio -P).
di_sig_ok=1
di_sig_report=""
for di_phase in trial lsinitcpio rebuild; do
  for di_sig in HUP INT TERM; do
    di_sr="$di_inst_case/sig_${di_phase}_${di_sig}"
    di_new_inst_root "$di_sr"
    mkdir -p "$di_sr/etc/initcpio/hooks"
    printf 'pre-existing\n' >"$di_sr/etc/initcpio/hooks/lightxdm"
    di_slog="$di_sr/mk.log"
    di_sstate="$di_sr/mk.state"
    di_scount="$di_sr/mk.count"
    : >"$di_slog"
    : >"$di_sstate"
    rm -f "$di_scount"
    di_senv=(
      "PATH=$di_inst_case/bin:$PATH"
      "STUB_MK_LOG=$di_slog"
      "STUB_MK_P_COUNT_FILE=$di_scount"
      "STUB_MK_P_STATE_LOG=$di_sstate"
      "INITCPIO_ROOT=$di_sr"
      "TMPDIR=$di_sr"
    )
    case "$di_phase" in
      trial) di_senv+=("STUB_MK_TRIAL_SIGNAL=$di_sig") ;;
      lsinitcpio) di_senv+=("STUB_LS_SIGNAL=$di_sig") ;;
      rebuild) di_senv+=("STUB_MK_P_SIGNAL=$di_sig") ;;
    esac
    # Reset HUP/INT/TERM to SIG_DFL in case the test harness runs under nohup or a non-interactive runner.
    set +e
    env --default-signal=HUP,INT,TERM "${di_senv[@]}" bash -c 'source "$1/lib/common.sh"; source "$1/lib/disk-initramfs.sh"; install_initcpio_hook' _ "$REPO_ROOT" >/dev/null 2>&1
    di_src=$?
    set -e
    di_p_runs="$(grep -Fxc -- "-P" "$di_slog" || true)"
    if [[ $di_src -eq 0 || "$(cat "$di_sr/etc/initcpio/hooks/lightxdm" 2>/dev/null)" != "pre-existing" ||
      -e "$di_sr/etc/initcpio/install/lightxdm" || -e "$di_sr/etc/mkinitcpio.conf.d/lightxdm.conf" ]]; then
      di_sig_ok=0
      di_sig_report+=" [$di_phase:$di_sig rc=$di_src files not restored]"
    elif [[ "$di_phase" == rebuild ]]; then
      if [[ "$di_p_runs" -ne 2 || "$(cat "$di_sstate" 2>/dev/null)" != "P#2:conf=absent" ]]; then
        di_sig_ok=0
        di_sig_report+=" [$di_phase:$di_sig expected rollback -P, runs=$di_p_runs state=$(cat "$di_sstate")]"
      fi
    else
      if [[ "$di_p_runs" -ne 0 ]]; then
        di_sig_ok=0
        di_sig_report+=" [$di_phase:$di_sig unexpected -P runs=$di_p_runs]"
      fi
    fi
  done
done
if [[ $di_sig_ok -eq 1 ]]; then
  pass "install_initcpio_hook rolls back cleanly on HUP, INT, and TERM in every phase"
else
  fail "install_initcpio_hook signal rollback:$di_sig_report"
fi

# ---------------------------------------------------------------------------
# 5. remove_initcpio_hook (no files, unedited, edited saved, failing build, no mkinitcpio)
# ---------------------------------------------------------------------------
di_rem_case="$disk_init_case/remove"
di_rem_ok=1
di_rem_report=""

# No files: does nothing, does not call mkinitcpio.
di_rr="$di_rem_case/r_empty"
di_new_inst_root "$di_rr"
: >"$di_rr/mk.log"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_rr/mk.log" INITCPIO_ROOT="$di_rr" remove_initcpio_hook 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 0 || -n "$di_out" || -s "$di_rr/mk.log" ]]; then
  di_rem_ok=0
  di_rem_report+=" [empty rc=$di_rc out=$di_out log=$(cat "$di_rr/mk.log")]"
fi

# Edited file saved as .lightxdm-edited, unedited files removed without backup, mkinitcpio -P runs.
di_rr="$di_rem_case/r_edited"
di_new_inst_root "$di_rr"
mkdir -p "$di_rr/etc/initcpio/hooks" "$di_rr/etc/initcpio/install"
cp "$REPO_ROOT/initcpio/hooks/lightxdm" "$di_rr/etc/initcpio/hooks/lightxdm"
printf '#!/bin/bash\n# user edit\nbuild() { add_binary keyctl; add_runscript; }\n' >"$di_rr/etc/initcpio/install/lightxdm"
cp "$REPO_ROOT/initcpio/lightxdm.conf" "$di_rr/etc/mkinitcpio.conf.d/lightxdm.conf"
: >"$di_rr/mk.log"
set +e
di_out="$(PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_rr/mk.log" INITCPIO_ROOT="$di_rr" remove_initcpio_hook 2>&1)"
di_rc=$?
set -e
if [[ $di_rc -ne 0 || -e "$di_rr/etc/initcpio/hooks/lightxdm" || -e "$di_rr/etc/initcpio/install/lightxdm" ||
  -e "$di_rr/etc/mkinitcpio.conf.d/lightxdm.conf" ||
  -e "$di_rr/etc/initcpio/hooks/lightxdm.lightxdm-edited" ||
  ! -f "$di_rr/etc/initcpio/install/lightxdm.lightxdm-edited" ||
  "$(cat "$di_rr/etc/initcpio/install/lightxdm.lightxdm-edited")" != *"# user edit"* ||
  "$(grep -Fxc -- "-P" "$di_rr/mk.log" || true)" -ne 1 ]]; then
  di_rem_ok=0
  di_rem_report+=" [edited rc=$di_rc out=$di_out log=$(cat "$di_rr/mk.log")]"
fi

# Without mkinitcpio another program builds the images. A failed rebuild leaves both scripts for the retry.
for di_label in fail_build no_mkinitcpio; do
  di_rr="$di_rem_case/r_$di_label"
  di_new_inst_root "$di_rr"
  mkdir -p "$di_rr/etc/initcpio/hooks" "$di_rr/etc/initcpio/install"
  cp "$REPO_ROOT/initcpio/hooks/lightxdm" "$di_rr/etc/initcpio/hooks/lightxdm"
  cp "$REPO_ROOT/initcpio/install/lightxdm" "$di_rr/etc/initcpio/install/lightxdm"
  cp "$REPO_ROOT/initcpio/lightxdm.conf" "$di_rr/etc/mkinitcpio.conf.d/lightxdm.conf"
  : >"$di_rr/mk.log"
  di_path="$disk_init_case/miss_mkinitcpio"
  if [[ "$di_label" == fail_build ]]; then
    di_path="$di_inst_case/bin:$PATH"
    INITCPIO_ROOT="$di_rr" initcpio_hook_files di_paths
    for di_file in "${di_paths[@]}"; do
      echo '# user edit' >>"$di_file"
    done
  fi
  set +e
  di_out="$(PATH="$di_path" STUB_MK_LOG="$di_rr/mk.log" STUB_MK_P_FAIL_MODE=always \
    INITCPIO_ROOT="$di_rr" remove_initcpio_hook 2>&1)"
  di_rc=$?
  set -e
  if [[ "$di_label" == fail_build ]]; then
    if [[ $di_rc -ne 1 || "$di_out" != *"Do not restart this computer before 'sudo mkinitcpio -P' ends without an error." ||
      -e "${di_paths[2]}" || ! -f "${di_paths[2]}.lightxdm-edited" || ! -f "${di_paths[0]}" || ! -f "${di_paths[1]}" ||
      -e "${di_paths[0]}.lightxdm-edited" || -e "${di_paths[1]}.lightxdm-edited" ]]; then
      di_rem_ok=0
      di_rem_report+=" [failed rebuild rc=$di_rc out=$di_out]"
    fi
    di_rc=0
    di_out="$(PATH="$di_path" STUB_MK_LOG="$di_rr/mk.log" INITCPIO_ROOT="$di_rr" remove_initcpio_hook 2>&1)" || di_rc=$?
    if [[ "$(<"$di_rr/mk.log")" != $'-P\n-P' ]]; then
      di_rem_ok=0
      di_rem_report+=" [retry log=$(cat "$di_rr/mk.log")]"
    fi
    for di_file in "${di_paths[@]}"; do
      if ! grep -Fxq '# user edit' "$di_file.lightxdm-edited" || [[ -e "$di_file.lightxdm-edited.~1~" ]]; then
        di_rem_ok=0
        di_rem_report+=" [edited copy of $di_file]"
      fi
    done
  elif [[ -n "$di_out" || -s "$di_rr/mk.log" ]]; then
    di_rem_ok=0
    di_rem_report+=" [no mkinitcpio out=$di_out]"
  fi
  if [[ $di_rc -ne 0 || -e "$di_rr/etc/mkinitcpio.conf.d/lightxdm.conf" ||
    -e "$di_rr/etc/initcpio/hooks/lightxdm" || -e "$di_rr/etc/initcpio/install/lightxdm" ]]; then
    di_rem_ok=0
    di_rem_report+=" [$di_label rc=$di_rc out=$di_out]"
  fi
done

if [[ $di_rem_ok -eq 1 ]]; then
  pass "remove_initcpio_hook retries a failed rebuild before removing both scripts and saves each edit once"
else
  fail "remove_initcpio_hook checks:$di_rem_report"
fi

di_sig_report=""
di_want="=> ERROR: lightXDM's initramfs hook is removed, but rebuilding the initramfs images failed.
=> ERROR: Do not restart this computer before 'sudo mkinitcpio -P' ends without an error."
for di_sig in HUP INT TERM; do
  di_rr="$di_rem_case/r_$di_sig"
  di_new_inst_root "$di_rr"
  cp -a "$REPO_ROOT/initcpio" "$di_rr/etc/"
  mv "$di_rr/etc/initcpio/lightxdm.conf" "$di_rr/etc/mkinitcpio.conf.d/"
  di_rc=0
  # shellcheck disable=SC2016  # The child checks its own traps.
  di_out="$(env --default-signal=HUP,INT,TERM PATH="$di_inst_case/bin:$PATH" INITCPIO_ROOT="$di_rr" \
    STUB_MK_LOG="$di_rr/mk.log" STUB_MK_P_SIGNAL="$di_sig" STUB_MK_P_SLEEP=2 bash -c '
      source "$1/lib/common.sh"
      source "$1/lib/disk-initramfs.sh"
      trap : HUP INT TERM EXIT
      before="$(trap -p)"
      rc=0
      remove_initcpio_hook || rc=$?
      [[ "$(trap -p)" == "$before" ]] || exit 99
      exit "$rc"
    ' _ "$REPO_ROOT" 2>&1)" || di_rc=$?
  if [[ $di_rc -ne 1 || "$di_out" != "$di_want" || "$(<"$di_rr/mk.log")" != -P ||
    -e "$di_rr/etc/mkinitcpio.conf.d/lightxdm.conf" || ! -f "$di_rr/etc/initcpio/hooks/lightxdm" ||
    ! -f "$di_rr/etc/initcpio/install/lightxdm" ]] || kill -0 "$(<"$di_rr/mk.log.pid")" 2>/dev/null; then
    di_sig_report+=" [$di_sig rc=$di_rc out=$di_out]"
  fi
done
if [[ -z "$di_sig_report" ]]; then
  pass "remove_initcpio_hook stops the rebuild, warns and keeps the scripts and caller's traps on HUP, INT and TERM"
else
  fail "remove_initcpio_hook signals:$di_sig_report"
fi

# ---------------------------------------------------------------------------
# 6. refresh_initcpio_hook [--preview]
# ---------------------------------------------------------------------------
di_ref_case="$disk_init_case/refresh"
di_ref_repo="$di_ref_case/repo"
mkdir -p "$di_ref_repo/dotfiles" "$di_ref_repo/initcpio/hooks" "$di_ref_repo/initcpio/install"
cp "$REPO_ROOT/dotfiles/template-history.sha256" "$di_ref_repo/dotfiles/template-history.sha256"
cp "$REPO_ROOT/initcpio/hooks/lightxdm" "$di_ref_repo/initcpio/hooks/lightxdm"
cp "$REPO_ROOT/initcpio/install/lightxdm" "$di_ref_repo/initcpio/install/lightxdm"
cp "$REPO_ROOT/initcpio/lightxdm.conf" "$di_ref_repo/initcpio/lightxdm.conf"

# Create a synthetic older shipped version of hooks/lightxdm and register its checksum in the copy's history.
printf '#!/usr/bin/ash\n# older shipped hook\nrun_hook() { return 0; }\n' >"$di_ref_case/old_hook"
di_old_sum="$(sha256sum <"$di_ref_case/old_hook")"
printf '%s  initcpio/hooks/lightxdm\n' "${di_old_sum%% *}" >>"$di_ref_repo/dotfiles/template-history.sha256"

di_ref_ok=1
di_ref_report=""

# Mixed state: hooks/lightxdm is an unedited older version, install/lightxdm is current, lightxdm.conf is edited.
di_fr="$di_ref_case/root"
di_new_inst_root "$di_fr"
mkdir -p "$di_fr/etc/initcpio/hooks" "$di_fr/etc/initcpio/install"
cp "$di_ref_case/old_hook" "$di_fr/etc/initcpio/hooks/lightxdm"
cp "$REPO_ROOT/initcpio/install/lightxdm" "$di_fr/etc/initcpio/install/lightxdm"
{ cat "$REPO_ROOT/initcpio/lightxdm.conf"; printf '# user customization\n'; } >"$di_fr/etc/mkinitcpio.conf.d/lightxdm.conf"
: >"$di_ref_case/mk.log"

set +e
di_prev_out="$(SCRIPT_DIR="$di_ref_repo" PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_ref_case/mk.log" \
  INITCPIO_ROOT="$di_fr" refresh_initcpio_hook --preview 2>"$di_ref_case/prev.err")"
di_prev_rc=$?
set -e
di_prev_err="$(cat "$di_ref_case/prev.err")"
if [[ $di_prev_rc -ne 0 || "$di_prev_out" != *"$di_fr/etc/initcpio/hooks/lightxdm"* ||
  "$di_prev_err" != *"$di_fr/etc/mkinitcpio.conf.d/lightxdm.conf"* ||
  "$(wc -l <<<"$di_prev_err")" -ne 1 || -s "$di_ref_case/mk.log" ]] ||
  ! cmp -s "$di_ref_case/old_hook" "$di_fr/etc/initcpio/hooks/lightxdm"; then
  di_ref_ok=0
  di_ref_report+=" [preview rc=$di_prev_rc out=$di_prev_out err=$di_prev_err]"
fi

set +e
di_live_out="$(SCRIPT_DIR="$di_ref_repo" PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_ref_case/mk.log" \
  INITCPIO_ROOT="$di_fr" TMPDIR="$di_ref_case" refresh_initcpio_hook 2>"$di_ref_case/live.err")"
di_live_rc=$?
set -e
di_live_err="$(cat "$di_ref_case/live.err")"
if [[ $di_live_rc -ne 0 || "$di_live_out" != *"$di_fr/etc/initcpio/hooks/lightxdm"* ||
  "$di_live_err" == *"own edits"* ]] ||
  ! cmp -s "$REPO_ROOT/initcpio/hooks/lightxdm" "$di_fr/etc/initcpio/hooks/lightxdm" ||
  ! grep -Fq '# user customization' "$di_fr/etc/mkinitcpio.conf.d/lightxdm.conf" ||
  ! grep -Fxq -- "-P" "$di_ref_case/mk.log"; then
  di_ref_ok=0
  di_ref_report+=" [live rc=$di_live_rc out=$di_live_out err=$di_live_err]"
fi

# After renewal, preview stdout is empty (only edited file stays noted on stderr) and no rebuild happens.
: >"$di_ref_case/mk2.log"
set +e
di_after_out="$(SCRIPT_DIR="$di_ref_repo" PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_ref_case/mk2.log" \
  INITCPIO_ROOT="$di_fr" refresh_initcpio_hook --preview 2>"$di_ref_case/after.err")"
di_after_rc=$?
set -e
if [[ $di_after_rc -ne 0 || -n "$di_after_out" || -s "$di_ref_case/mk2.log" ||
  "$(cat "$di_ref_case/after.err")" != *"$di_fr/etc/mkinitcpio.conf.d/lightxdm.conf"* ]]; then
  di_ref_ok=0
  di_ref_report+=" [after rc=$di_after_rc out=$di_after_out err=$(cat "$di_ref_case/after.err")]"
fi

# A symlinked copy is your own: the preview names it, and the renewal leaves it and the images alone.
cp "$di_ref_case/old_hook" "$di_ref_case/linked_hook"
ln -sf "$di_ref_case/linked_hook" "$di_fr/etc/initcpio/hooks/lightxdm"
set +e
SCRIPT_DIR="$di_ref_repo" PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_ref_case/mk2.log" \
  INITCPIO_ROOT="$di_fr" refresh_initcpio_hook --preview >"$di_ref_case/link.out" 2>"$di_ref_case/link.err" &&
  SCRIPT_DIR="$di_ref_repo" PATH="$di_inst_case/bin:$PATH" STUB_MK_LOG="$di_ref_case/mk2.log" \
    INITCPIO_ROOT="$di_fr" TMPDIR="$di_ref_case" refresh_initcpio_hook >>"$di_ref_case/link.out" 2>&1
di_rc=$?
set -e
if [[ $di_rc -ne 0 || -s "$di_ref_case/link.out" || -s "$di_ref_case/mk2.log" || ! -L "$di_fr/etc/initcpio/hooks/lightxdm" ]] ||
  ! grep -Fxq "$di_fr/etc/initcpio/hooks/lightxdm is a symlink, so --update leaves it alone." "$di_ref_case/link.err" ||
  ! cmp -s "$di_ref_case/old_hook" "$di_ref_case/linked_hook"; then
  di_ref_ok=0
  di_ref_report+=" [symlink rc=$di_rc out=$(cat "$di_ref_case/link.out") err=$(cat "$di_ref_case/link.err")]"
fi

if [[ $di_ref_ok -eq 1 ]]; then
  pass "refresh_initcpio_hook previews and renews unedited older files while leaving edited and symlinked files alone"
else
  fail "refresh_initcpio_hook checks:$di_ref_report"
fi

# ===========================================================================
# 7. lib/tty1-login.sh one_password with stand-ins for keyctl & unix_chkpwd
# ===========================================================================
dp_tty1_login_case() (
  local root="$TMP_DIR/dp_tty1_login"
  rm -rf -- "$root"
  mkdir -p "$root/etc/pam.d" "$root/etc/lightxdm" "$root/run" "$root/bin"
  local script="$root/etc/lightxdm/tty1-login"
  local login_pam="$root/etc/pam.d/login"
  local res_file="$root/run/lightxdm-disk-password"
  local keyctl_log="$root/keyctl.log" chk_log="$root/chk.log" login_log="$root/login.log"

  # Patch hardcoded system paths inside a copy of lib/tty1-login.sh (leaving the repo file untouched).
  # Keep /usr/bin/keyctl intact inside the PAM purge line pattern that disk_password_on matches.
  sed \
    -e "s|/etc/pam.d/login|$login_pam|g" \
    -e "s|/run/lightxdm-disk-password|$res_file|g" \
    -e "/pam_exec\.so/!s|/usr/bin/keyctl|$root/bin/keyctl|g" \
    -e "s|/usr/bin/unix_chkpwd|$root/bin/unix_chkpwd|g" \
    -e "s|/usr/bin/login|$root/bin/login|g" \
    "$REPO_ROOT/lib/tty1-login.sh" >"$script"
  chmod 755 "$script"

  cat >"$root/bin/stty" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == size ]]; then
  echo "24 80"
  exit 0
fi
exit 0
EOF
  cat >"$root/bin/keyctl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$DP_KEYCTL_LOG"
case "${1:-}" in
  search)
    [[ "${DP_KEY_PRESENT:-1}" == 1 ]] || exit 1
    echo 424242
    ;;
  pipe)
    if [[ -n "${DP_KEY_WORDS_HEX:-}" ]]; then
      printf '%b' "$DP_KEY_WORDS_HEX"
    else
      printf '%s\0' "${DP_KEY_PASS:-secret-pass}"
    fi
    ;;
  unlink)
    if [[ "${3:-}" == "@u" && "${DP_UNLINK_U_FAIL:-0}" == 1 ]]; then
      exit 1
    fi
    exit 0
    ;;
esac
EOF
  cat >"$root/bin/unix_chkpwd" <<'EOF'
#!/usr/bin/env bash
# Read NUL-terminated password from stdin without logging the password itself.
pw=""
IFS= read -r -d '' pw || true
printf 'user=%s args=%s\n' "${1:-}" "$*" >>"$DP_CHK_LOG"
[[ "$pw" == "${DP_GOOD_PASS:-secret-pass}" ]]
EOF
  cat >"$root/bin/login" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$DP_LOGIN_LOG"
EOF
  chmod +x "$root/bin"/*

  local pam_on pam_off pam_partial
  pam_on=$'#%PAM-1.0\n-auth      [default=ignore] pam_systemd_loadkey.so\n-auth      [default=ignore] pam_exec.so quiet type=auth /usr/bin/keyctl purge -s user cryptsetup\nauth       requisite    pam_nologin.so\nauth       include      system-local-login\n'
  pam_off=$'#%PAM-1.0\nauth       requisite    pam_nologin.so\nauth       include      system-local-login\n'
  pam_partial=$'#%PAM-1.0\n-auth      [default=ignore] pam_systemd_loadkey.so\nauth       requisite    pam_nologin.so\nauth       include      system-local-login\n'

  run_tty1() {
    : >"$keyctl_log"
    : >"$chk_log"
    : >"$login_log"
    PATH="$root/bin:$PATH" DP_KEYCTL_LOG="$keyctl_log" DP_CHK_LOG="$chk_log" DP_LOGIN_LOG="$login_log" \
      "$@" bash "$script" -- alice
  }

  local out="" mode=""

  # (a) Right passphrase -> used (mode 644), unlinks @u (not @s), prints open message, does not draw, execs login.
  printf '%s' "$pam_on" >"$login_pam"
  rm -f -- "$res_file" "$root/etc/lightxdm/tty1.issue"
  out="$(run_tty1 env DP_KEY_PRESENT=1 DP_KEY_PASS=mySecret123 DP_GOOD_PASS=mySecret123)"
  mode="$(stat -c %a -- "$res_file" 2>/dev/null || true)"
  if [[ "$out" != *"The disk passphrase opens the desktop of alice ..."* || "$out" == *"alice on "* ||
    "$(cat "$res_file" 2>/dev/null)" != "used" || "$mode" != "644" ||
    "$(cat "$login_log")" != "-- alice" ]] ||
    ! grep -Fxq -- "unlink 424242 @u" "$keyctl_log" ||
    grep -Fxq -- "unlink 424242 @s" "$keyctl_log" ||
    grep -Fq -- "mySecret123" "$keyctl_log" "$chk_log" "$login_log" "$res_file"; then
    echo "right passphrase failed: mode=$mode res=$(cat "$res_file" 2>/dev/null) kc=$(tr '\n' ';' <"$keyctl_log") out=$out"
    return 1
  fi

  # (b) A later prompt of the same start never looks for a passphrase, not even for a right one that root has typed for
  #     another disk. The same holds in the start in which --disk-password was turned on (word "wait").
  local word=""
  for word in used wait; do
    printf '%s\n' "$word" >"$res_file"
    out="$(run_tty1 env DP_KEY_PRESENT=1 DP_KEY_PASS=mySecret123 DP_GOOD_PASS=mySecret123)"
    if [[ "$(cat "$res_file")" != "$word" || "$out" != *"alice on "* || "$out" == *"The disk passphrase opens"* ||
      -s "$keyctl_log" || -s "$chk_log" ]]; then
      echo "later prompt ($word) looked for a passphrase: res=$(cat "$res_file") kc=$(tr '\n' ';' <"$keyctl_log") out=$out"
      return 1
    fi
  done

  # (c) Another (wrong) passphrase -> other (mode 644), leaves neither keyring, draws picture, execs login.
  rm -f -- "$res_file"
  out="$(run_tty1 env DP_KEY_PRESENT=1 DP_KEY_PASS=wrongPass DP_GOOD_PASS=mySecret123)"
  mode="$(stat -c %a -- "$res_file" 2>/dev/null || true)"
  if [[ "$out" == *"The disk passphrase opens"* || "$out" != *"alice on "* ||
    "$(cat "$res_file" 2>/dev/null)" != "other" || "$mode" != "644" ||
    "$(cat "$login_log")" != "-- alice" ]] ||
    ! grep -Fxq -- "unlink 424242 @s" "$keyctl_log" ||
    ! grep -Fxq -- "unlink 424242 @u" "$keyctl_log"; then
    echo "wrong passphrase failed: mode=$mode res=$(cat "$res_file" 2>/dev/null) kc=$(tr '\n' ';' <"$keyctl_log")"
    return 1
  fi

  # (d) No passphrase arrived -> none (mode 644), draws picture, execs login.
  rm -f -- "$res_file"
  out="$(run_tty1 env DP_KEY_PRESENT=0)"
  mode="$(stat -c %a -- "$res_file" 2>/dev/null || true)"
  if [[ "$out" == *"The disk passphrase opens"* || "$out" != *"alice on "* ||
    "$(cat "$res_file" 2>/dev/null)" != "none" || "$mode" != "644" || -s "$chk_log" ]]; then
    echo "no passphrase failed: mode=$mode res=$(cat "$res_file" 2>/dev/null)"
    return 1
  fi

  # (e) Several NUL-separated passphrases with last one right -> used.
  rm -f -- "$res_file"
  out="$(run_tty1 env DP_KEY_PRESENT=1 DP_KEY_WORDS_HEX='first\000second\000mySecret123\000' DP_GOOD_PASS=mySecret123)"
  if [[ "$out" != *"The disk passphrase opens the desktop of alice ..."* ||
    "$(cat "$res_file" 2>/dev/null)" != "used" ]] ||
    ! grep -Fxq -- "unlink 424242 @u" "$keyctl_log"; then
    echo "multi-passphrase failed: res=$(cat "$res_file" 2>/dev/null) out=$out"
    return 1
  fi

  # (f) Failing unlink @u -> unlinks @s, leaves none, falls back to prompt.
  rm -f -- "$res_file"
  out="$(run_tty1 env DP_KEY_PRESENT=1 DP_KEY_PASS=mySecret123 DP_GOOD_PASS=mySecret123 DP_UNLINK_U_FAIL=1)"
  if [[ "$out" == *"The disk passphrase opens"* || "$out" != *"alice on "* ||
    "$(cat "$res_file" 2>/dev/null)" != "none" ]] ||
    ! grep -Fxq -- "unlink 424242 @u" "$keyctl_log" ||
    ! grep -Fxq -- "unlink 424242 @s" "$keyctl_log"; then
    echo "failing unlink @u failed: res=$(cat "$res_file" 2>/dev/null) kc=$(tr '\n' ';' <"$keyctl_log")"
    return 1
  fi

  # (g) User picture (tty1.issue): right passphrase opens; wrong passphrase skips draw and leaves other.
  printf 'my custom banner\n' >"$root/etc/lightxdm/tty1.issue"
  rm -f -- "$res_file"
  out="$(run_tty1 env DP_KEY_PRESENT=1 DP_KEY_PASS=mySecret123 DP_GOOD_PASS=mySecret123)"
  if [[ "$out" != *"The disk passphrase opens the desktop of alice ..."* || "$(cat "$res_file")" != "used" ]]; then
    echo "user picture + right passphrase failed: res=$(cat "$res_file") out=$out"
    return 1
  fi
  rm -f -- "$res_file"
  out="$(run_tty1 env DP_KEY_PRESENT=1 DP_KEY_PASS=wrongPass DP_GOOD_PASS=mySecret123)"
  if [[ -n "$out" || "$(cat "$res_file")" != "other" || "$(cat "$login_log")" != "-- alice" ]]; then
    echo "user picture + wrong passphrase failed: res=$(cat "$res_file") out=$out"
    return 1
  fi
  rm -f -- "$root/etc/lightxdm/tty1.issue"

  # (h) Setting off (absent or partial PAM lines) -> never calls keyctl/unix_chkpwd, writes no result file.
  local pam_variant
  for pam_variant in off partial; do
    if [[ "$pam_variant" == off ]]; then
      printf '%s' "$pam_off" >"$login_pam"
    else
      printf '%s' "$pam_partial" >"$login_pam"
    fi
    rm -f -- "$res_file"
    out="$(run_tty1 env DP_KEY_PRESENT=1 DP_KEY_PASS=mySecret123 DP_GOOD_PASS=mySecret123)"
    if [[ -s "$keyctl_log" || -s "$chk_log" || -e "$res_file" || "$out" != *"alice on "* ||
      "$(cat "$login_log")" != "-- alice" ]]; then
      echo "setting $pam_variant touched keyctl/result: kc=$(cat "$keyctl_log") chk=$(cat "$chk_log")"
      return 1
    fi
  done
)
if dp_tty_out="$(dp_tty1_login_case 2>&1)"; then
  pass "lib/tty1-login.sh one_password handles right/wrong/none/multi passphrases, failing unlink, tty1.issue, off state and /run/lightxdm-disk-password (mode 644)"
else
  fail "lib/tty1-login.sh one_password: $dp_tty_out"
fi
rm -rf "$TMP_DIR/dp_tty1_login"

# Helper to invoke disk-password / PAM functions in a clean sub-process so readonly LOGIN_FILE
# from fixtures.sh never collides with per-test LOGIN_FILE overrides.
dp_pam_cmd() {
  local login_file="$1" fn="$2"
  shift 2
  env LOGIN_FILE="$login_file" DISK_PASSWORD_RESULT_FILE="${login_file%/*}/../disk-password.word" bash -c '
    source "$1/lib/common.sh"
    source "$1/lib/pam.sh"
    source "$1/lib/disk-initramfs.sh"
    source "$1/lib/disk-password.sh"
    "$2" "${@:3}"
  ' _ "$REPO_ROOT" "$fn" "$@"
}

# ===========================================================================
# 8. PAM insertion above pam_nologin, stack/login-check checkers & keyring isolation
# ===========================================================================
dp_pam_shapes_case() (
  local root="$TMP_DIR/dp_pam_shapes"
  rm -rf -- "$root"
  mkdir -p "$root/etc/pam.d" "$root/etc/lightxdm" "$root/home" "$root/state" "$root/sess/usr/lib/security" "$root/sess/usr/lib/pam.d"
  local f="$root/etc/pam.d/login"
  local orig="$root/orig"
  local shape="" line="" load_ln="" purge_ln="" nologin_ln=""

  # Check insertion above pam_nologin.so in all 4 PAM shapes + byte-for-byte removal.
  for shape in stock gnome keyring comments continued; do
    case "$shape" in
      stock)
        printf '%s\n' '#%PAM-1.0' '' 'auth       required     pam_securetty.so' \
          'auth       requisite    pam_nologin.so' 'auth       include      system-local-login' \
          'account    include      system-local-login' 'session    include      system-local-login' >"$orig"
        ;;
      gnome)
        printf '%s\n' '#%PAM-1.0' 'auth       required     pam_securetty.so' \
          'auth       requisite    pam_nologin.so' 'auth       include      system-local-login' \
          "$GNOME_PAM_MARKER" "$GNOME_PAM_TTY_GATE" \
          'session    [success=1 default=ignore] pam_succeed_if.so quiet user != testuser' \
          "session    optional   pam_env.so readenv=0 user_readenv=0 conffile=$root/etc/lightxdm/gnome-session-type.conf" \
          'session    include      system-local-login' >"$orig"
        ;;
      keyring)
        printf '%s\n' '#%PAM-1.0' 'auth       required     pam_securetty.so' \
          'auth       requisite    pam_nologin.so' 'auth       include      system-local-login' \
          'session    include      system-local-login' \
          'auth       [default=ignore]   pam_gnome_keyring.so' \
          'session    optional   pam_gnome_keyring.so auto_start' >"$orig"
        ;;
      comments)
        printf '%s\n' '#%PAM-1.0' '# local login configuration' \
          'auth       requisite    pam_nologin.so' 'auth       include      system-local-login' >"$orig"
        ;;
      continued)
        printf '%s\n' '#%PAM-1.0' "auth\\" '  requisite pam_nologin.so' 'auth       include      system-local-login' >"$orig"
        ;;
    esac
    cp "$orig" "$f"
    dp_pam_cmd "$f" edit_disk_password_pam_lines add || { echo "$shape: add failed"; return 1; }
    load_ln="$(grep -Fxn -- "$PAM_DISK_PASSWORD_LOAD" "$f" | cut -d: -f1)"
    purge_ln="$(grep -Fxn -- "$PAM_DISK_PASSWORD_PURGE" "$f" | cut -d: -f1)"
    nologin_ln="$(grep -Fn -- "pam_nologin.so" "$f" | cut -d: -f1)"
    if [[ -z "$load_ln" || -z "$purge_ln" || -z "$nologin_ln" ]] ||
      (( load_ln >= nologin_ln || purge_ln != load_ln + 1 )); then
      echo "$shape: wrong placement (load=$load_ln purge=$purge_ln nologin=$nologin_ln): $(cat "$f")"
      return 1
    fi
    if [[ "$shape" == comments ]] && [[ "$(sed -n '1,2p' "$f")" != $'#%PAM-1.0\n# local login configuration' ]]; then
      echo "comments: comments were not kept before disk-password lines"
      return 1
    fi
    # With only one of the two lines there, adding completes the pair and leaves no second copy.
    cp "$f" "$root/both"
    for line in "$PAM_DISK_PASSWORD_LOAD" "$PAM_DISK_PASSWORD_PURGE"; do
      grep -Fxv -- "$line" "$root/both" >"$f"
      if ! dp_pam_cmd "$f" edit_disk_password_pam_lines add || ! cmp -s "$root/both" "$f"; then
        echo "$shape: one line alone was not completed: $(cat "$f")"
        return 1
      fi
    done
    dp_pam_cmd "$f" edit_disk_password_pam_lines remove || { echo "$shape: remove failed"; return 1; }
    cmp -s "$orig" "$f" || { echo "$shape: remove did not restore byte-for-byte"; return 1; }
  done

  # pam_auth_stack_problem: disk-password-only stack is rejected; arbitrary pam_exec.so rule still counts.
  local prob=""
  prob="$(printf '%s\n%s\n' "$PAM_DISK_PASSWORD_LOAD" "$PAM_DISK_PASSWORD_PURGE" | pam_auth_stack_problem)"
  [[ "$prob" == "missing an active authentication rule" ]] || { echo "disk-password-only prob=[$prob]"; return 1; }
  prob="$(printf 'auth required pam_exec.so /usr/local/bin/custom-auth\n' | pam_auth_stack_problem)"
  [[ -z "$prob" ]] || { echo "custom pam_exec rejected: [$prob]"; return 1; }

  # pam_login_problems stays silent on both disk-password lines even when their modules are missing.
  printf '%s\n' '#%PAM-1.0' "$PAM_DISK_PASSWORD_LOAD" "$PAM_DISK_PASSWORD_PURGE" \
    'auth       requisite    pam_nologin.so' 'auth       required     pam_unix.so' >"$f"
  touch "$root/sess/usr/lib/security/pam_nologin.so" "$root/sess/usr/lib/security/pam_unix.so"
  # Intentionally do NOT create pam_systemd_loadkey.so or pam_exec.so!
  local lp_out=""
  lp_out="$(env LOGIN_FILE="$f" SESSION_ROOT="$root/sess" PAM_VENDOR_DIR="$root/sess/usr/lib/pam.d" \
    bash -c 'source "$1/lib/common.sh"; source "$1/lib/pam.sh"; pam_login_problems' _ "$REPO_ROOT" 2>&1)"
  [[ -z "$lp_out" ]] || { echo "pam_login_problems was not silent with missing disk-password modules: [$lp_out]"; return 1; }

  # --pam-only, --no-keyring, keyring switch (gnome->kwallet), and uninstall.sh --keyring-only leave lines alone.
  local owner_file="$root/etc/lightxdm/owner-uid"
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$owner_file"
  touch "$root/sess/usr/lib/security/pam_gnome_keyring.so" "$root/sess/usr/lib/security/pam_kwallet5.so"
  printf '%s\n' '#%PAM-1.0' 'auth       requisite    pam_nologin.so' 'auth       include      system-local-login' 'session    include      system-local-login' >"$f"
  printf 'auth required pam_unix.so\n' >"$root/sess/usr/lib/pam.d/system-local-login"
  cp "$f" "$f.lightxdm.bak"
  dp_pam_cmd "$f" edit_disk_password_pam_lines add || return 1
  mkdir -p "$root/bin"
  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
[[ "${1:-}" == -n ]] && shift
[[ "${1:-}" == -v ]] && exit 0
exec "$@"
EOF
  chmod +x "$root/bin/sudo"
  local -a env_iso=(
    PATH="$root/bin:$STUB_BIN:$PATH" USER=testuser STUB_ID_USER=testuser
    HOME="$root/home" XDG_STATE_HOME="$root/state" LOGIN_FILE="$f"
    MACHINE_OWNER_FILE="$owner_file"
    PAM_KEYRING_STATE="$root/etc/lightxdm/pam-keyring"
    PAM_LOGIN_BASE_STATE="$root/etc/lightxdm/pam-login-base"
    GNOME_SESSION_TYPE_DEST="$root/etc/lightxdm/gnome-session-type.conf"
    AUTOLOGIN_DROPIN_DIR="$root/etc/getty@tty1.service.d"
    OVERRIDE_DIR="$root/etc/getty@tty1.service.d"
    DM_STATE_FILE="$root/etc/lightxdm/disabled-display-managers"
    POLKIT_RULE="$root/etc/49-nopasswd.rules"
    SESSION_ROOT="$root/sess" PAM_VENDOR_DIR="$root/sess/usr/lib/pam.d"
  )
  env "${env_iso[@]}" bash "$REPO_ROOT/install.sh" --pam-only --de xfce >/dev/null 2>&1 || { echo "pam-only xfce failed"; return 1; }
  dp_pam_cmd "$f" disk_password_is_on 1 || { echo "pam-only xfce dropped disk-password lines"; return 1; }
  env "${env_iso[@]}" bash "$REPO_ROOT/install.sh" --pam-only --de xfce --no-keyring >/dev/null 2>&1 || { echo "pam-only no-keyring failed"; return 1; }
  dp_pam_cmd "$f" disk_password_is_on 1 || { echo "pam-only no-keyring dropped disk-password lines"; return 1; }
  env "${env_iso[@]}" bash "$REPO_ROOT/install.sh" --pam-only --de plasma >/dev/null 2>&1 || { echo "pam-only plasma switch failed"; return 1; }
  dp_pam_cmd "$f" disk_password_is_on 1 || { echo "keyring switch dropped disk-password lines"; return 1; }
  # Run uninstall_login_pam 1 (--keyring-only) in a clean child process to verify it removes keyring lines only.
  env "${env_iso[@]}" bash -c 'source "$1/uninstall.sh"; uninstall_login_pam 1 "$2"' _ "$REPO_ROOT" "$f.lightxdm.bak" \
    >/dev/null 2>&1 || { echo "uninstall --keyring-only failed"; return 1; }
  dp_pam_cmd "$f" disk_password_is_on 1 || { echo "uninstall --keyring-only dropped disk-password lines"; return 1; }
  ! pam_has_keyring_rule <"$f" || { echo "uninstall --keyring-only left keyring lines"; return 1; }
)
if dp_pam_out="$(dp_pam_shapes_case 2>&1)"; then
  pass "disk-password PAM lines insert above pam_nologin in all 4 shapes, pass pam_auth_stack_problem/pam_login_problems, and survive keyring operations"
else
  fail "disk-password PAM shapes & isolation: $dp_pam_out"
fi
rm -rf "$TMP_DIR/dp_pam_shapes"

# ===========================================================================
# Shared fixture builder for --disk-password CLI, refusals, switch-offs,
# uninstall, --take-pacnew, --status, --doctor, --guided and --update.
# ===========================================================================
dp_build_env() {
  local root="$1" kind="${2:-systemd}"
  rm -rf -- "$root"
  mkdir -p "$root/home" "$root/state/lightxdm" "$root/etc/pam.d" "$root/etc/lightxdm" \
    "$root/etc/getty@tty1.service.d" "$root/etc/mkinitcpio.conf.d" "$root/etc/mkinitcpio.d" \
    "$root/etc/initcpio/hooks" "$root/etc/initcpio/install" "$root/run/systemd/system" \
    "$root/sess/usr/bin" "$root/sess/usr/lib/security" "$root/sess/usr/lib/pam.d" \
    "$root/kmods/$(uname -r)" "$root/bin" "$root/pacdb/local" "$root/pacdb/sync"
  : >"$root/pacdb/sync/core.db"
  printf "PRESETS=('default')\ndefault_image=/boot/initramfs-linux.img\n" >"$root/etc/mkinitcpio.d/linux.preset"

  local uid="$((EUID == 0 ? 1000 : EUID))"
  printf '%s\n' "$uid" >"$root/etc/lightxdm/owner-uid"
  chmod 755 "$root/etc/lightxdm"
  chmod 644 "$root/etc/lightxdm/owner-uid"

  # Stock PAM login stack with pam_nologin.so and system-local-login.
  printf '%s\n' '#%PAM-1.0' '' \
    'auth       required     pam_securetty.so' \
    'auth       requisite    pam_nologin.so' \
    'auth       include      system-local-login' \
    'account    include      system-local-login' \
    'session    include      system-local-login' \
    'password   include      system-local-login' >"$root/etc/pam.d/login"
  printf 'auth required pam_unix.so\n' >"$root/sess/usr/lib/pam.d/system-local-login"
  touch "$root/sess/usr/lib/security/"{pam_unix.so,pam_nologin.so,pam_securetty.so,pam_gnome_keyring.so,pam_kwallet5.so,pam_systemd_loadkey.so}
  printf '#!/usr/bin/env bash\nexit 0\n' >"$root/sess/usr/bin/keyctl"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$root/sess/usr/bin/unix_chkpwd"
  chmod +x "$root/sess/usr/bin/keyctl" "$root/sess/usr/bin/unix_chkpwd"

  # Preset-user drop-in + current unedited tty1-login.
  cp "$REPO_ROOT/lib/tty1-login.sh" "$root/etc/lightxdm/tty1-login"
  chmod 755 "$root/etc/lightxdm/tty1-login"
  # shellcheck disable=SC2016  # literal $TERM in systemd unit
  printf "[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --skip-login --login-program %s -o '-- testuser' --noclear --issue-file %s %%I \$TERM\n" \
    "$root/etc/lightxdm/tty1-login" "$root/etc/lightxdm/tty1.issue" \
    >"$root/etc/getty@tty1.service.d/lightxdm-autologin.conf"
  tty1_prompt_dropin_text >"$root/etc/getty@tty1.service.d/10-lightxdm-prompt.conf"

  # mkinitcpio & cmdline setup.
  if [[ "$kind" == busybox ]]; then
    printf 'HOOKS=(base udev autodetect modconf kms keyboard keymap consolefont block encrypt filesystems fsck)\n' \
      >"$root/etc/mkinitcpio.conf"
    printf 'root=/dev/mapper/cryptroot cryptdevice=UUID=1111-2222:cryptroot rw\n' >"$root/cmdline"
  elif [[ "$kind" == systemd ]]; then
    printf 'HOOKS=(base systemd autodetect modconf kms keyboard sd-vconsole block sd-encrypt filesystems fsck)\n' \
      >"$root/etc/mkinitcpio.conf"
    printf 'rd.luks.name=1111-2222=cryptroot root=/dev/mapper/cryptroot rw\n' >"$root/cmdline"
  else
    # dracut: no mkinitcpio.conf at all.
    printf 'rd.luks.uuid=1111-2222 root=/dev/mapper/cryptroot rw\n' >"$root/cmdline"
  fi

  # Stand-ins: findmnt, lsblk, systemctl, sudo, keyctl, mkinitcpio, lsinitcpio, getent.
  cat >"$root/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "-nro SOURCE /" ]]; then
  printf '%s\n' "${DP_FINDMNT_SRC:-/dev/mapper/cryptroot[/@]}"
  exit 0
fi
# system_is_offline check compares / of PID 1 with current process.
echo "0:30 /"
EOF
  cat >"$root/bin/lsblk" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${DP_LSBLK_OUT+x}" ]]; then
  printf '%s\n' "$DP_LSBLK_OUT"
  exit 0
fi
printf 'crypt /dev/mapper/cryptroot\npart /dev/nvme0n1p2\ndisk /dev/nvme0n1\n'
EOF
  cat >"$root/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "show -p InitRDTimestampMonotonic" ]]; then
  [[ "${DP_INITRD_FAIL:-0}" != 1 ]] || exit 1
  printf 'InitRDTimestampMonotonic=%s\n' "${DP_INITRD_MONO:-123456}"
  exit 0
fi
if [[ "${1:-}" == is-enabled && "${2:-}" == getty@tty1.service ]]; then
  echo enabled
  exit 0
fi
if [[ "${1:-}" == show && "$*" == *"getty@tty1.service"* ]]; then
  if [[ "$*" == *"NeedDaemonReload"* ]]; then
    echo "NeedDaemonReload=no"
    exit 0
  fi
  # Delegate to disk unit inspection so verify_tty1_login sees the drop-in we wrote.
  # shellcheck disable=SC2016
  bash -c 'source "$1/enable-autologin.sh" && show_tty1_unit_on_disk' _ "$DP_REPO_ROOT"
  exit $?
fi
if [[ "${1:-}" == daemon-reload ]]; then
  [[ "${STUB_RELOAD_FAIL:-0}" != 1 ]] || exit 1
  exit 0
fi
exit 0
EOF
  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${DP_SUDO_LOG:-/dev/null}"
if [[ "${1:-}" == -n ]]; then
  shift
fi
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
exec "$@"
EOF
  cat >"$root/bin/getent" <<EOF
#!/usr/bin/env bash
# "-s files" asks for /etc/passwd alone, where an account of systemd-homed or of a directory service is not.
if [[ "\${1:-}" == -s ]]; then
  [[ "\${DP_NO_LOCAL_ACCOUNT:-0}" != 1 ]] || exit 2
  shift 2
fi
if [[ "\${1:-}" == passwd && ( "\${2:-}" == testuser || "\${2:-}" == "$uid" ) ]]; then
  printf 'testuser:x:%s:%s::%s:/usr/bin/bash\n' "$uid" "$uid" "$root/home"
  exit 0
fi
exit 2
EOF
  printf '#!/usr/bin/env bash\nexit 0\n' >"$root/bin/keyctl"
  cp "$di_inst_case/bin/mkinitcpio" "$root/bin/mkinitcpio"
  cp "$di_inst_case/bin/lsinitcpio" "$root/bin/lsinitcpio"
  chmod +x "$root/bin"/*
}

dp_env_args() {
  local root="$1" mono="${2:-123456}"
  printf '%s\0' \
    "PATH=$root/bin:$STUB_BIN:$PATH" \
    "USER=testuser" \
    "STUB_ID_USER=testuser" \
    "DP_REPO_ROOT=$REPO_ROOT" \
    "DP_INITRD_MONO=$mono" \
    "DP_SUDO_LOG=$root/sudo.log" \
    "STUB_MK_LOG=$root/mk.log" \
    "HOME=$root/home" \
    "XDG_STATE_HOME=$root/state" \
    "XDG_CONFIG_HOME=$root/home/.config" \
    "LOGIN_FILE=$root/etc/pam.d/login" \
    "MACHINE_OWNER_FILE=$root/etc/lightxdm/owner-uid" \
    "PAM_KEYRING_STATE=$root/etc/lightxdm/pam-keyring" \
    "PAM_LOGIN_BASE_STATE=$root/etc/lightxdm/pam-login-base" \
    "GNOME_SESSION_TYPE_DEST=$root/etc/lightxdm/gnome-session-type.conf" \
    "AUTOLOGIN_DROPIN_DIR=$root/etc/getty@tty1.service.d" \
    "OVERRIDE_DIR=$root/etc/getty@tty1.service.d" \
    "DM_STATE_FILE=$root/etc/lightxdm/disabled-display-managers" \
    "DISPLAY_MANAGER_LINK=$root/etc/display-manager.service" \
    "POLKIT_RULE=$root/etc/49-nopasswd.rules" \
    "SYSTEMD_RUN_DIR=$root/run/systemd/system" \
    "INITCPIO_ROOT=$root" \
    "KERNEL_MODULES_DIR=$root/kmods" \
    "KERNEL_CMDLINE_FILE=$root/cmdline" \
    "SESSION_ROOT=$root/sess" \
    "PAM_VENDOR_DIR=$root/sess/usr/lib/pam.d" \
    "DISK_PASSWORD_RESULT_FILE=$root/run/lightxdm-disk-password" \
    "PACMAN_DB_DIR=$root/pacdb"
}

# Helper repo copy $1 where install.sh runs as the normal user while enable-autologin.sh
# bypasses only its root EUID gate under the sudo stand-in.
dp_sim_install() {
  rm -rf -- "$1"
  mkdir -p "$1"
  ln -s "$REPO_ROOT"/{install.sh,uninstall.sh,lib,dotfiles,initcpio,pam,polkit} "$1/"
  # shellcheck disable=SC2016
  sed -e 's/\$EUID -ne 0/0 -ne 0/g' "$REPO_ROOT/enable-autologin.sh" >"$1/enable-autologin.sh"
}

# ===========================================================================
# 9. Every refusal of --disk-password on (and root/option guards)
# ===========================================================================
dp_refusals_case() (
  local root="$TMP_DIR/dp_refusals"
  local -a base_env=()
  local out="" rc=0

  run_refusal() {
    local label="$1" expect="$2"
    shift 2
    : >"$root/sudo.log"
    rc=0
    out="$(env "${base_env[@]}" "$@" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || -s "$root/sudo.log" || "$out" != *"$expect"* ]]; then
      echo "$label: rc=$rc sudo=$(cat "$root/sudo.log") expect=[$expect] out=[$out]"
      return 1
    fi
  }

  dp_build_env "$root" systemd
  mapfile -d '' -t base_env < <(dp_env_args "$root" 123456)

  # Bad option values.
  run_refusal bad-value "Invalid value for --disk-password" bash "$REPO_ROOT/install.sh" --disk-password maybe || return 1
  run_refusal missing-value "Missing argument for --disk-password" bash "$REPO_ROOT/install.sh" --disk-password || return 1

  # Invalid option combinations.
  run_refusal combo-autologin "--disk-password on cannot be combined with --autologin" \
    bash "$REPO_ROOT/install.sh" --de xfce --no-packages --no-keyring --autologin --disk-password on || return 1
  run_refusal combo-pw-no-pic "--disk-password on with --password-login requires --picture" \
    bash "$REPO_ROOT/install.sh" --de xfce --no-packages --password-login --disk-password on || return 1
  run_refusal combo-pam-only "--pam-only changes only" \
    bash "$REPO_ROOT/install.sh" --pam-only --de xfce --disk-password on || return 1
  run_refusal combo-list-pkgs "--list-packages cannot be combined with --disk-password" \
    bash "$REPO_ROOT/install.sh" --list-packages --de xfce --disk-password on || return 1
  run_refusal combo-login-mode "--login-mode takes only" \
    bash "$REPO_ROOT/install.sh" --login-mode preset-user --disk-password on || return 1

  # Simulated root refuses live --disk-password on/off, allows --dry-run.
  local sim_root="$root/sim_root"
  mkdir -p "$sim_root"
  # shellcheck disable=SC2016
  sed 's/\$EUID -eq 0/0 -eq 0/g' "$REPO_ROOT/install.sh" >"$sim_root/install.sh"
  ln -s "$REPO_ROOT/lib" "$sim_root/lib"
  ln -s "$REPO_ROOT/dotfiles" "$sim_root/dotfiles"
  ln -s "$REPO_ROOT/enable-autologin.sh" "$sim_root/enable-autologin.sh"
  ln -s "$REPO_ROOT/uninstall.sh" "$sim_root/uninstall.sh"
  run_refusal root-on "Do not run --disk-password as root" bash "$sim_root/install.sh" --disk-password on || return 1
  run_refusal root-off "Do not run --disk-password as root" bash "$sim_root/install.sh" --disk-password off || return 1
  rc=0
  out="$(env "${base_env[@]}" bash "$sim_root/install.sh" --disk-password on --dry-run 2>&1)" || rc=$?
  [[ $rc -eq 0 && "$out" == *"would turn on"* ]] || { echo "root dry-run failed: rc=$rc out=$out"; return 1; }

  # Non-owner & unassigned owner.
  printf '99999\n' >"$root/etc/lightxdm/owner-uid"
  run_refusal non-owner "requires the machine login owner" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  rm -f -- "$root/etc/lightxdm/owner-uid"
  run_refusal unassigned-owner "--set-owner <user>" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$root/etc/lightxdm/owner-uid"

  # Offline system.
  run_refusal offline "after the first restart" env SYSTEMD_RUN_DIR="$root/no-systemd" bash "$REPO_ROOT/install.sh" --disk-password on || return 1

  # Not preset-user (plain password, autologin, preset-user for another user).
  mv "$root/etc/getty@tty1.service.d/lightxdm-autologin.conf" "$root/saved-dropin"
  local preset="$CMD_INSTALL --login-mode preset-user"
  run_refusal plain-password "$preset --no-keyring" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  # shellcheck disable=SC2016
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$root/etc/getty@tty1.service.d/lightxdm-autologin.conf"
  echo gnome >"$root/etc/lightxdm/pam-keyring"
  run_refusal autologin-mode "$preset" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  [[ "$out" == *"$preset" ]] || { echo "keyring on: $out"; return 1; }
  rm "$root/etc/lightxdm/pam-keyring"
  sed 's/testuser/otheruser/' "$root/saved-dropin" >"$root/etc/getty@tty1.service.d/lightxdm-autologin.conf"
  run_refusal other-preset-user "--login-mode preset-user" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  mv "$root/saved-dropin" "$root/etc/getty@tty1.service.d/lightxdm-autologin.conf"

  # Missing, edited and outdated tty1-login.
  mv "$root/etc/lightxdm/tty1-login" "$root/saved-tty1"
  run_refusal missing-tty1 "$preset --no-keyring" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  cp "$root/saved-tty1" "$root/etc/lightxdm/tty1-login"
  printf '\n# user edit\n' >>"$root/etc/lightxdm/tty1-login"
  run_refusal edited-tty1 "has your own edits, so --disk-password cannot rely on it; replace it with: $preset --no-keyring" \
    bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  # Synthetic older version matching template-history.sha256 in a copied repo.
  local old_repo="$root/old_repo"
  mkdir -p "$old_repo/dotfiles" "$old_repo/lib"
  cp "$REPO_ROOT/dotfiles/template-history.sha256" "$old_repo/dotfiles/template-history.sha256"
  cp "$REPO_ROOT/lib/tty1-login.sh" "$old_repo/lib/tty1-login.sh"
  printf '#!/bin/bash -p\npicture=arch\nexec /usr/bin/login "$@"\n' >"$root/etc/lightxdm/tty1-login"
  chmod 755 "$root/etc/lightxdm/tty1-login"
  local old_tty_sum
  old_tty_sum="$(sha256sum <"$root/etc/lightxdm/tty1-login")"
  printf '%s  lib/tty1-login.sh\n' "${old_tty_sum%% *}" >>"$old_repo/dotfiles/template-history.sha256"
  # Verify disk_password_problem directly against the repo copy with historical hash.
  local old_prob="" old_rc=0
  old_prob="$(
    env "${base_env[@]}" SCRIPT_DIR="$old_repo" bash -c '
      source "$1/install.sh"
      SCRIPT_DIR="$2"
      disk_password_problem testuser
    ' _ "$REPO_ROOT" "$old_repo" 2>&1
  )" || old_rc=$?
  if [[ $old_rc -ne 1 || "$old_prob" != *"older lightXDM"* || "$old_prob" != *"install.sh --update"* ]]; then
    echo "outdated tty1-login failed: rc=$old_rc prob=[$old_prob]"
    return 1
  fi
  mv "$root/saved-tty1" "$root/etc/lightxdm/tty1-login"

  # / not on crypt device.
  run_refusal not-crypt "not on an encrypted (crypt) device" \
    env DP_LSBLK_OUT=$'part /dev/sda2\ndisk /dev/sda' bash "$REPO_ROOT/install.sh" --disk-password on || return 1

  # Missing keyctl, unix_chkpwd, pam_systemd_loadkey.so.
  mv "$root/sess/usr/bin/keyctl" "$root/saved-keyctl"
  run_refusal missing-keyctl "keyutils" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  mv "$root/saved-keyctl" "$root/sess/usr/bin/keyctl"

  mv "$root/sess/usr/bin/unix_chkpwd" "$root/saved-chkpwd"
  run_refusal missing-chkpwd "unix_chkpwd" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  mv "$root/saved-chkpwd" "$root/sess/usr/bin/unix_chkpwd"

  mv "$root/sess/usr/lib/security/pam_systemd_loadkey.so" "$root/saved-loadkey"
  run_refusal missing-loadkey "pam_systemd_loadkey.so" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  mv "$root/saved-loadkey" "$root/sess/usr/lib/security/pam_systemd_loadkey.so"

  # Passwordless auth before keyring (and without keyring lines).
  printf 'auth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$root/sess/usr/lib/pam.d/system-local-login"
  run_refusal pwless-no-kr "passwordless rule" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  printf 'auth       [default=ignore]   pam_gnome_keyring.so\n' >>"$root/etc/pam.d/login"
  run_refusal pwless-with-kr "passwordless rule" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  sed -i '/pam_gnome_keyring\.so/d' "$root/etc/pam.d/login"
  printf 'auth required pam_unix.so\n' >"$root/sess/usr/lib/pam.d/system-local-login"

  # An account that is not in /etc/passwd (systemd-homed, LDAP).
  run_refusal not-local "systemd-homed" env DP_NO_LOCAL_ACCOUNT=1 bash "$REPO_ROOT/install.sh" --disk-password on || return 1

  # InitRDTimestampMonotonic query failure.
  run_refusal initrd-fail "InitRDTimestampMonotonic" env DP_INITRD_FAIL=1 bash "$REPO_ROOT/install.sh" --disk-password on || return 1

  # Systemd mkinitcpio with sd-network, sd-tinyssh, sd-dropbear.
  local net_hook
  for net_hook in sd-network sd-tinyssh sd-dropbear; do
    printf 'HOOKS=(base systemd autodetect block %s sd-encrypt filesystems)\n' "$net_hook" >"$root/etc/mkinitcpio.conf"
    run_refusal "net-$net_hook" "$net_hook" bash "$REPO_ROOT/install.sh" --disk-password on || return 1
  done

  # Busybox initramfs with initcpio_hook_problem (e.g. plymouth).
  printf 'HOOKS=(base udev block plymouth encrypt filesystems)\n' >"$root/etc/mkinitcpio.conf"
  printf 'cryptdevice=UUID=1111:cryptroot root=/dev/mapper/cryptroot\n' >"$root/cmdline"
  run_refusal busybox-plymouth "plymouth" env DP_INITRD_MONO=0 bash "$REPO_ROOT/install.sh" --disk-password on || return 1
)
if dp_ref_out="$(dp_refusals_case 2>&1)"; then
  pass "install.sh --disk-password refuses every unmet prerequisite and invalid invocation without sudo"
else
  fail "install.sh --disk-password refusals: $dp_ref_out"
fi
rm -rf "$TMP_DIR/dp_refusals"

# ===========================================================================
# 10. On & off (preview & live, twice in a row) for systemd, dracut & busybox
#     + rollback when hook install fails after PAM lines were written
# ===========================================================================
dp_on_off_rollback_case() (
  local root="$TMP_DIR/dp_on_off"
  local -a base_env=()
  local out="" rc=0 orig=""

  # (a) Systemd initrd (mkinitcpio sd-encrypt): preview, live x2, off preview, off live x2.
  dp_build_env "$root" systemd
  mapfile -d '' -t base_env < <(dp_env_args "$root" 123456)
  cp "$root/etc/pam.d/login" "$root/orig-login"

  : >"$root/sudo.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on --dry-run 2>&1)" || { echo "sd on dry-run rc=$? out=$out"; return 1; }
  if [[ -s "$root/sudo.log" || "$out" != *"would turn on"* || "$out" != *"sudo cryptsetup luksAddKey /dev/nvme0n1p2"* ||
    "$out" != *"next start"* ]] || ! cmp -s "$root/orig-login" "$root/etc/pam.d/login"; then
    echo "sd on dry-run mismatch: sudo=$(cat "$root/sudo.log") out=$out"
    return 1
  fi

  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on --non-interactive 2>&1)" || { echo "sd on live rc=$? out=$out"; return 1; }
  if [[ "$out" != *"Added the disk password lines to "* || "$out" != *"sudo cryptsetup luksAddKey /dev/nvme0n1p2"* ||
    ! -f "$root/etc/pam.d/login.lightxdm.bak" || -e "$root/etc/initcpio/hooks/lightxdm" ||
    "$(cat "$root/run/lightxdm-disk-password")" != wait ]] ||
    ! dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1; then
    echo "sd on live failed: out=$out"
    return 1
  fi
  # Second live on -> idempotent, no duplicate lines, no sudo.
  : >"$root/sudo.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || { echo "sd on live #2 rc=$? out=$out"; return 1; }
  if [[ -s "$root/sudo.log" || "$out" != *"already on"* || "$(grep -Fxc -- "$PAM_DISK_PASSWORD_LOAD" "$root/etc/pam.d/login")" -ne 1 ]]; then
    echo "sd on live #2 failed: sudo=$(cat "$root/sudo.log") out=$out"
    return 1
  fi
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on --dry-run 2>&1)" || return 1
  [[ "$out" == *"already on"* ]] || { echo "sd on dry-run #2 failed: out=$out"; return 1; }

  # Off preview, live x2, preview #2.
  : >"$root/sudo.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off --dry-run 2>&1)" || return 1
  [[ ! -s "$root/sudo.log" && "$out" == *"would turn off"* ]] || { echo "sd off dry-run failed: out=$out"; return 1; }
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off --non-interactive 2>&1)" || return 1
  if [[ "$out" != *"Turned off the disk password (removed its lines from $root/etc/pam.d/login)."* ||
    "$out" == *"initramfs"* || -e "$root/etc/pam.d/login.lightxdm.bak" ]] ||
    ! cmp -s "$root/orig-login" "$root/etc/pam.d/login"; then
    echo "sd off live failed: out=$out"
    return 1
  fi
  : >"$root/sudo.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off 2>&1)" || return 1
  [[ ! -s "$root/sudo.log" && "$out" == *"already off"* ]] || { echo "sd off live #2 failed: out=$out"; return 1; }
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off --dry-run 2>&1)" || return 1
  [[ "$out" == *"already off"* ]] || { echo "sd off dry-run #2 failed: out=$out"; return 1; }

  # A backup that differs from the login file stays, because somebody changed the file in between.
  env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on >/dev/null 2>&1 || { echo "sd on before an own edit failed"; return 1; }
  echo '# own line' >>"$root/etc/pam.d/login"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off 2>&1)" || { echo "sd off after an own edit failed: $out"; return 1; }
  cmp -s "$root/orig-login" "$root/etc/pam.d/login.lightxdm.bak" || { echo "sd off after an own edit took the backup away: $out"; return 1; }
  rm -- "$root/etc/pam.d/login.lightxdm.bak"

  # A backup with GNOME's block stays although it equals the login file: it says that the block was there first.
  # What the first prompt of this start left tells nothing about a setting that was turned on after it.
  printf '%s\n' "$GNOME_PAM_MARKER" >>"$root/etc/pam.d/login"
  echo other >"$root/run/lightxdm-disk-password"
  env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on >/dev/null 2>&1 || { echo "sd on with a GNOME line failed"; return 1; }
  [[ "$(<"$root/run/lightxdm-disk-password")" == wait ]] || { echo "on kept the word of the first prompt"; return 1; }
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off 2>&1)" || { echo "sd off with a GNOME line failed: $out"; return 1; }
  cmp -s "$root/etc/pam.d/login" "$root/etc/pam.d/login.lightxdm.bak" || { echo "sd off with a GNOME line: no equal backup: $out"; return 1; }

  # (b) Dracut (no mkinitcpio.conf, InitRDTimestampMonotonic > 0) succeeds with PAM lines only.
  dp_build_env "$root" dracut
  mapfile -d '' -t base_env < <(dp_env_args "$root" 98765)
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || { echo "dracut on failed: out=$out"; return 1; }
  if ! dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1 || [[ -e "$root/etc/initcpio/hooks/lightxdm" ]]; then
    echo "dracut state wrong: out=$out"
    return 1
  fi

  # (c) Busybox (encrypt): on preview, live x2, off preview, live x2.
  dp_build_env "$root" busybox
  mapfile -d '' -t base_env < <(dp_env_args "$root" 0)
  cp "$root/etc/pam.d/login" "$root/orig-login"
  : >"$root/mk.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on --dry-run 2>&1)" || { echo "bb on dry-run failed: out=$out"; return 1; }
  [[ "$out" == *"install the initramfs hook for encrypt"* && ! -s "$root/mk.log" && ! -e "$root/etc/initcpio/hooks/lightxdm" ]] || { echo "bb on dry-run mismatch: out=$out"; return 1; }

  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || { echo "bb on live failed: out=$out"; return 1; }
  if ! dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1 ||
    [[ ! -f "$root/etc/initcpio/hooks/lightxdm" || ! -f "$root/etc/initcpio/install/lightxdm" ||
      ! -f "$root/etc/mkinitcpio.conf.d/lightxdm.conf" ]] ||
    [[ "$(grep -Fxc -- "-P" "$root/mk.log" || true)" -ne 1 ]]; then
    echo "bb on live failed: out=$out mk=$(cat "$root/mk.log")"
    return 1
  fi
  # Second live on -> idempotent, no sudo and no second mkinitcpio -P!
  : >"$root/sudo.log"
  : >"$root/mk.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || return 1
  if [[ -s "$root/sudo.log" || "$out" != *"already on"* || -s "$root/mk.log" ]]; then
    echo "bb on live #2 rebuilt or changed: sudo=$(cat "$root/sudo.log") out=$out mk=$(cat "$root/mk.log")"
    return 1
  fi

  # After a kernel update the old modules are gone, but putting the login lines back needs no new image.
  rmdir "$root/kmods/$(uname -r)"
  cp "$root/orig-login" "$root/etc/pam.d/login"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || { echo "bb PAM only: $out"; return 1; }
  if [[ -s "$root/mk.log" ]] || ! dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1; then
    echo "bb PAM only rebuilt or missed the lines: $out"
    return 1
  fi
  mkdir "$root/kmods/$(uname -r)"

  local files=() i file
  INITCPIO_ROOT="$root" initcpio_hook_files files
  for i in "${!files[@]}"; do
    echo "# user edit $i" >>"${files[i]}"
    cp "${files[i]}" "$root/edit-$i"
  done
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on --dry-run 2>&1)" || return 1
  for i in "${!files[@]}"; do
    file="${files[i]}"
    if [[ "$out" != *"Save edited $file to $file.lightxdm-edited"* || -e "$file.lightxdm-edited" ||
      -s "$root/mk.log" ]] || ! cmp -s "$root/edit-$i" "$file"; then
      echo "bb preview of edits to $file: $out"
      return 1
    fi
  done
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || return 1
  for i in "${!files[@]}"; do
    file="${files[i]}"
    if [[ "$out" != *"Saving edited $file to $file.lightxdm-edited"* ]] || ! cmp -s "$root/edit-$i" "$file.lightxdm-edited" ||
      ! cmp -s "$REPO_ROOT/${INITCPIO_HOOK_SOURCES[i]}" "$file"; then
      echo "bb saved edits to $file: $out"
      return 1
    fi
  done

  # With the lines in place "on" only brings a lost hook back. The word of this start stays, and a missing one is written.
  local word=""
  for word in used wait; do
    rm -f -- "$root/etc/initcpio/hooks/lightxdm" "$root/run/lightxdm-disk-password"
    [[ $word == wait ]] || echo "$word" >"$root/run/lightxdm-disk-password"
    out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || { echo "bb on without a hook file failed: $out"; return 1; }
    if [[ ! -f "$root/etc/initcpio/hooks/lightxdm" || "$(cat "$root/run/lightxdm-disk-password")" != "$word" ]]; then
      echo "bb on without a hook file: word=$(cat "$root/run/lightxdm-disk-password"), expected $word: $out"
      return 1
    fi
  done

  # Off preview, live x2 (verify PAM lines removed before hook & mkinitcpio -P runs once).
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off --dry-run 2>&1)" || return 1
  [[ "$out" == *"remove its two lines from "* && "$out" == *"remove the initramfs hook ("* ]] || { echo "bb off dry-run: out=$out"; return 1; }
  : >"$root/mk.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off 2>&1)" || return 1
  if dp_pam_cmd "$root/etc/pam.d/login" disk_password_pam_present 1 ||
    [[ -e "$root/etc/initcpio/hooks/lightxdm" || -e "$root/etc/mkinitcpio.conf.d/lightxdm.conf" ]] ||
    [[ "$(grep -Fxc -- "-P" "$root/mk.log" || true)" -ne 1 ]] ||
    ! cmp -s "$root/orig-login" "$root/etc/pam.d/login"; then
    echo "bb off live failed: out=$out mk=$(cat "$root/mk.log")"
    return 1
  fi
  : >"$root/mk.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off 2>&1)" || return 1
  [[ "$out" == *"already off"* && ! -s "$root/mk.log" ]] || { echo "bb off live #2 failed: out=$out"; return 1; }

  # (d) Failure AFTER PAM lines were written: trial initramfs build fails -> PAM lines AND new backup rolled back.
  rm -f -- "$root/etc/pam.d/login.lightxdm.bak"
  rc=0
  out="$(env "${base_env[@]}" STUB_MK_TRIAL_FAIL=1 bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || rc=$?
  if [[ $rc -eq 0 || -e "$root/etc/pam.d/login.lightxdm.bak" || -e "$root/etc/initcpio/hooks/lightxdm" ]] ||
    ! cmp -s "$root/orig-login" "$root/etc/pam.d/login"; then
    echo "rollback without pre-existing backup failed: rc=$rc bak=$(test -e "$root/etc/pam.d/login.lightxdm.bak" && echo yes || echo no) out=$out"
    return 1
  fi

  # With a pre-existing backup, failure rolls back PAM lines and keeps the pre-existing backup intact.
  printf 'pre-existing backup\n' >"$root/etc/pam.d/login.lightxdm.bak"
  rm -f -- "$root/p.count"
  rc=0
  out="$(env "${base_env[@]}" STUB_MK_P_COUNT_FILE="$root/p.count" STUB_MK_P_FAIL_MODE=once bash "$REPO_ROOT/install.sh" --disk-password on 2>&1)" || rc=$?
  if [[ $rc -eq 0 || "$(cat "$root/etc/pam.d/login.lightxdm.bak")" != "pre-existing backup" ||
    -e "$root/etc/initcpio/hooks/lightxdm" ]] ||
    ! cmp -s "$root/orig-login" "$root/etc/pam.d/login"; then
    echo "rollback with pre-existing backup failed: rc=$rc out=$out"
    return 1
  fi

  # (e) The PAM lines are gone, but the next off still has to rebuild. The unrelated login backup stays.
  env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on >/dev/null 2>&1 || { echo "bb on before a failing off"; return 1; }
  : >"$root/mk.log"
  rc=0
  out="$(env "${base_env[@]}" STUB_MK_P_FAIL_MODE=always bash "$REPO_ROOT/install.sh" --disk-password off 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Do not restart this computer before 'sudo mkinitcpio -P' ends without an error."* ||
    "$out" == *"Removed the lightXDM initramfs hook."* || -e "$root/etc/mkinitcpio.conf.d/lightxdm.conf" ||
    "$(cat "$root/etc/pam.d/login.lightxdm.bak")" != "pre-existing backup" ]] ||
    ! cmp -s "$root/orig-login" "$root/etc/pam.d/login"; then
    echo "off with a failing rebuild: rc=$rc out=$out"
    return 1
  fi
  local preview
  preview="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off --dry-run 2>&1)" || return 1
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password off 2>&1)" || { echo "off after a failing rebuild: out=$out"; return 1; }
  if [[ "$preview" != *"rebuild the initramfs images"* || "$out" != *"Removed the lightXDM initramfs hook."* ||
    "$(<"$root/mk.log")" != $'-P\n-P' || -e "$root/etc/initcpio/hooks/lightxdm" || -e "$root/etc/initcpio/install/lightxdm" ||
    "$(<"$root/etc/pam.d/login.lightxdm.bak")" != "pre-existing backup" ]]; then
    echo "off retry: mk=$(cat "$root/mk.log") preview=$preview out=$out"
    return 1
  fi
)
if dp_oo_out="$(dp_on_off_rollback_case 2>&1)"; then
  pass "install.sh --disk-password on/off works twice (systemd, dracut, busybox), rolls back PAM on hook failure and retries a failed rebuild"
else
  fail "install.sh --disk-password on/off/rollback: $dp_oo_out"
fi
rm -rf "$TMP_DIR/dp_on_off"

# A first install that names no login sets the preset-user mode up itself, which --disk-password on needs.
dp_first_install_case() (
  local root="$TMP_DIR/dp_first" out="" rc=0 way=""
  local -a base_env=()
  dp_build_env "$root" systemd
  mapfile -d '' -t base_env < <(dp_env_args "$root" 123456)
  rm -- "$root/etc/lightxdm/tty1-login" "$root/etc/getty@tty1.service.d/"*.conf
  dp_sim_install "$root/sim_inst"
  # A setup that asks for a user name keeps doing so, so there the option has nothing to work with.
  out="$(env "${base_env[@]}" bash "$root/sim_inst/install.sh" --de xfce --no-packages --disk-password on --dry-run 2>&1)" || rc=$?
  [[ $rc -eq 1 && "$out" == *"--disk-password needs the preset-user mode for "* && "$out" != *"would turn on"* ]] ||
    { echo "finished setup: rc=$rc out=$out"; return 1; }
  # After reinstalling with the old home, the first install stopped after it recorded the owner.
  printf 'de=xfce\nno_packages=1\n' >"$root/state/lightxdm/install-choices"
  printf 'de=xfce\nupdate=0\nfirst=1\n' >"$root/state/lightxdm/install-pending"
  out="$(env "${base_env[@]}" bash "$root/sim_inst/install.sh" --de xfce --no-packages --disk-password on --dry-run 2>&1)" ||
    { echo "stopped with old choices: $out"; return 1; }
  [[ "$out" == *"picture arch"*"Disk password: would turn on"* ]] || { echo "retry: $out"; return 1; }
  rm -- "$root/state/lightxdm/install-choices" "$root/state/lightxdm/install-pending" "$root/etc/lightxdm/owner-uid"
  for way in --dry-run --non-interactive; do
    rc=0
    out="$(env "${base_env[@]}" bash "$root/sim_inst/install.sh" --de xfce --no-packages --disk-password on "$way" 2>&1)" || rc=$?
    [[ $rc -eq 0 ]] || { echo "$way: rc=$rc out=$out"; return 1; }
    if [[ "$way" == --dry-run ]]; then
      [[ "$out" == *"picture arch"*"Disk password: would turn on"* ]] || { echo "$way: out=$out"; return 1; }
    elif ! dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1 || [[ ! -x "$root/etc/lightxdm/tty1-login" ]]; then
      echo "$way: out=$out"
      return 1
    fi
  done
)
if dp_first_out="$(dp_first_install_case 2>&1)"; then
  pass "a first install accepts --disk-password on even on a retry with old choices, and a later install does not"
else
  fail "a first install.sh --disk-password on: $dp_first_out"
fi
rm -rf "$TMP_DIR/dp_first"

# ===========================================================================
# 11. Every way that turns --disk-password off (+ previews, preset-user keeps it,
#     full uninstall byte-for-byte with and without keyring lines)
# ===========================================================================
dp_turnoff_ways_case() (
  local root="$TMP_DIR/dp_turnoff"
  local -a base_env=()
  local out="" way="" rc=0 retry_report=""

  setup_busybox_on() {
    local with_keyring="${1:-1}"
    dp_build_env "$root" busybox
    mapfile -d '' -t base_env < <(dp_env_args "$root" 0)
    cp "$root/etc/pam.d/login" "$root/packaged-login"
    # Saved choices for xfce so --login-mode password knows the desktop.
    if [[ "$with_keyring" == 1 ]]; then
      printf 'de=xfce\nno_packages=1\nno_keyring=0\n' >"$root/state/lightxdm/install-choices"
      cp "$root/packaged-login" "$root/etc/pam.d/login.lightxdm.bak"
      printf '%s\n%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$root/etc/pam.d/login"
      printf 'gnome\n' >"$root/etc/lightxdm/pam-keyring"
    else
      printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$root/state/lightxdm/install-choices"
    fi
    env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on >/dev/null 2>&1 || return 1
    dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1 || return 1
    [[ -f "$root/etc/initcpio/hooks/lightxdm" ]] || return 1

    dp_sim_install "$root/sim_inst"
  }

  # (a) Repeating --login-mode preset-user --picture tux KEEPS disk-password ON!
  setup_busybox_on 1 || { echo "setup preset repeat failed"; return 1; }
  out="$(env "${base_env[@]}" bash "$root/sim_inst/install.sh" --login-mode preset-user --picture tux 2>&1)" || { echo "preset-user tux failed: $out"; return 1; }
  if ! dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1 || [[ ! -f "$root/etc/initcpio/hooks/lightxdm" ]]; then
    echo "repeating --login-mode preset-user --picture tux dropped disk-password: out=$out"
    return 1
  fi
  # Its preview does not say so either, with and without keyring lines.
  for way in 1 0; do
    setup_busybox_on "$way" || { echo "setup preset preview failed"; return 1; }
    out="$(env "${base_env[@]}" bash "$root/sim_inst/install.sh" --login-mode preset-user --picture tux --dry-run 2>&1)" ||
      { echo "preset-user preview keyring=$way failed: $out"; return 1; }
    [[ "$out" != *"turn off the disk password"* && "$out" != *"Disk password: would turn off"* && "$out" != *"initramfs hook"* ]] ||
      { echo "preset-user preview keyring=$way ends the disk password: $out"; return 1; }
  done

  # Without the keyring lines the login file still has the two lines, so it does not become the backup again.
  setup_busybox_on 1 || { echo "setup preset preview without keyring failed"; return 1; }
  out="$(env "${base_env[@]}" bash "$root/sim_inst/install.sh" --de xfce --no-packages --password-login --picture tux --no-keyring --dry-run 2>&1)" ||
    { echo "preset-user preview --no-keyring failed: $out"; return 1; }
  [[ "$out" == *"Would remove 2 lightXDM PAM line(s) from $root/etc/pam.d/login"* && "$out" != *"from backup"* ]] ||
    { echo "preset-user preview --no-keyring counts the disk password's lines out: $out"; return 1; }

  # (b) --login-mode password, --login-mode autologin, --password-login (no picture), --autologin: preview + live.
  for way in lm-password lm-autologin inst-pw inst-auto; do
    setup_busybox_on 1 || { echo "setup $way failed"; return 1; }
    local -a cmd_args=()
    case "$way" in
      lm-password) cmd_args=(--login-mode password) ;;
      lm-autologin) cmd_args=(--login-mode autologin) ;;
      inst-pw) cmd_args=(--de xfce --no-packages --password-login) ;;
      inst-auto) cmd_args=(--de xfce --no-packages --no-keyring --autologin) ;;
    esac
    out="$(env "${base_env[@]}" bash "$root/sim_inst/install.sh" "${cmd_args[@]}" --dry-run 2>&1)" || { echo "$way preview rc=$? out=$out"; return 1; }
    if [[ "$out" != *"Disk password: would turn off"* ||
      ( "$way" == lm-autologin && "$out" != *"Would restore $root/etc/pam.d/login from backup"* ) ]] ||
      ! dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1 || [[ ! -f "$root/etc/initcpio/hooks/lightxdm" ]]; then
      echo "$way preview missed disk-password or mutated state: out=$out"
      return 1
    fi
    # The login switch stands even when the rebuild after it fails.
    rc=0
    out="$(env "${base_env[@]}" STUB_MK_P_FAIL_MODE=always bash "$root/sim_inst/install.sh" "${cmd_args[@]}" 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"Turned off the disk password (removed its lines from "* ||
      "$out" != *"Do not restart this computer before 'sudo mkinitcpio -P' ends without an error."* ]]; then
      echo "$way with a failing rebuild: rc=$rc out=$out"
      return 1
    fi
    if [[ "$way" == lm-autologin ]] &&
      { ! grep -Fq -- "--autologin testuser" "$root/etc/getty@tty1.service.d/lightxdm-autologin.conf" ||
        ! cmp -s "$root/packaged-login" "$root/etc/pam.d/login"; }; then
      echo "autologin rolled back after a failing rebuild: out=$out"
      return 1
    fi
    : >"$root/mk.log"
    out="$(env "${base_env[@]}" bash "$root/sim_inst/install.sh" "${cmd_args[@]}" 2>&1)" || { echo "$way retry rc=$? out=$out"; return 1; }
    if [[ "$(<"$root/mk.log")" != -P || "$out" != *"Removed the lightXDM initramfs hook."* ]]; then
      retry_report+=" [$way retry mk=$(cat "$root/mk.log")]"
    fi
    if dp_pam_cmd "$root/etc/pam.d/login" disk_password_pam_present 1 ||
      [[ -e "$root/etc/initcpio/hooks/lightxdm" || -e "$root/etc/initcpio/install/lightxdm" || -e "$root/etc/mkinitcpio.conf.d/lightxdm.conf" ]]; then
      echo "$way live did not turn off disk-password: out=$out"
      return 1
    fi
    # Nothing of lightXDM is left in the login file, so the packaged one is back and its backup gone.
    if [[ "$way" == lm-autologin ]] &&
      { [[ -e "$root/etc/pam.d/login.lightxdm.bak" ]] || ! cmp -s "$root/packaged-login" "$root/etc/pam.d/login"; }; then
      echo "$way left its backup or lines: out=$out"
      return 1
    fi
  done

  # A switch that fails gives the lines back, also when nobody kept a backup of the login file.
  setup_busybox_on 1 || { echo "setup failing switch failed"; return 1; }
  rm -- "$root/etc/pam.d/login.lightxdm.bak"
  cp "$root/etc/pam.d/login" "$root/login-on"
  rc=0
  out="$(env "${base_env[@]}" STUB_RELOAD_FAIL=1 bash "$root/sim_inst/install.sh" --login-mode autologin 2>&1)" || rc=$?
  if [[ $rc -eq 0 || "$out" != *"Could not reload the TTY1 login configuration."* || ! -f "$root/etc/initcpio/hooks/lightxdm" ]] ||
    ! cmp -s "$root/login-on" "$root/etc/pam.d/login"; then
    echo "failed switch without a backup: rc=$rc out=$out"
    return 1
  fi

  # (c) enable-autologin.sh --disable (via simulated root) turns it off and says so.
  setup_busybox_on 1 || { echo "setup disable failed"; return 1; }
  local sim_ea="$root/sim_ea"
  mkdir -p "$sim_ea/lib"
  # shellcheck disable=SC2016
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' "$REPO_ROOT/enable-autologin.sh" >"$sim_ea/enable-autologin.sh"
  # shellcheck disable=SC2016
  sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' "$REPO_ROOT/lib/common.sh" >"$sim_ea/lib/common.sh"
  ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$sim_ea/lib/disk-initramfs.sh"
  ln -s "$REPO_ROOT/lib/disk-password.sh" "$sim_ea/lib/disk-password.sh"
  rc=0
  out="$(env "${base_env[@]}" STUB_MK_P_FAIL_MODE=always bash "$sim_ea/enable-autologin.sh" --disable 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Turned off the disk password (removed its lines from "* ||
    "$out" != *"Do not restart this computer before 'sudo mkinitcpio -P' ends without an error."* ]] ||
    dp_pam_cmd "$root/etc/pam.d/login" disk_password_pam_present 1; then
    echo "ea --disable with a failing rebuild: rc=$rc out=$out"
    return 1
  fi
  : >"$root/mk.log"
  out="$(env "${base_env[@]}" bash "$sim_ea/enable-autologin.sh" --disable 2>&1)" || { echo "ea --disable failed: $out"; return 1; }
  if [[ "$(<"$root/mk.log")" != -P || -e "$root/etc/initcpio/hooks/lightxdm" ]]; then
    retry_report+=" [--disable retry mk=$(cat "$root/mk.log")]"
  fi

  # (d) Full uninstall preview + live: byte-for-byte back to packaged file, WITH and WITHOUT keyring lines!
  local kr_mode
  for kr_mode in 1 0; do
    setup_busybox_on "$kr_mode" || { echo "setup uninstall kr=$kr_mode failed"; return 1; }
    # Preview predicts disk-password removal AND restore-from-backup.
    out="$(env "${base_env[@]}" TARGET_HOME="$root/home" bash "$REPO_ROOT/uninstall.sh" --dry-run 2>&1)" || { echo "uninstall preview kr=$kr_mode failed: $out"; return 1; }
    if [[ "$out" != *"Would turn off the disk password:"* ||
      "$out" != *"Would remove lightXDM initramfs hook"* ||
      "$out" != *"Would restore $root/etc/pam.d/login from backup"* ]]; then
      echo "uninstall preview kr=$kr_mode mismatch: out=$out"
      return 1
    fi
    # Live full uninstall (simulated root so we never need real root).
    local sim_un="$root/sim_un_$kr_mode"
    mkdir -p "$sim_un/lib"
    # shellcheck disable=SC2016
    sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' "$REPO_ROOT/uninstall.sh" >"$sim_un/uninstall.sh"
    # shellcheck disable=SC2016
    sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' "$REPO_ROOT/lib/common.sh" >"$sim_un/lib/common.sh"
    ln -s "$REPO_ROOT/lib/uninstall-home.sh" "$sim_un/lib/uninstall-home.sh"
    ln -s "$REPO_ROOT/lib/disk-initramfs.sh" "$sim_un/lib/disk-initramfs.sh"
    ln -s "$REPO_ROOT/lib/disk-password.sh" "$sim_un/lib/disk-password.sh"
    ln -s "$REPO_ROOT/lib/uninstall-pam.sh" "$sim_un/lib/uninstall-pam.sh"
    ln -s "$REPO_ROOT/lib/uninstall-display-managers.sh" "$sim_un/lib/uninstall-display-managers.sh"
    ln -s "$REPO_ROOT/lib/uninstall-preview.sh" "$sim_un/lib/uninstall-preview.sh"
    ln -s "$REPO_ROOT/dotfiles" "$sim_un/dotfiles"
    # Also patch enable-autologin.sh beside sim_un/uninstall.sh.
    # shellcheck disable=SC2016
    sed -e 's/\$EUID -eq 0/\$EUID -ge 0/g' -e 's/\$EUID -ne 0/\$EUID -lt 0/g' "$REPO_ROOT/enable-autologin.sh" >"$sim_un/enable-autologin.sh"
    if [[ $kr_mode -eq 0 ]]; then
      # A failing rebuild stops the uninstaller with an error, and its next run does the rest.
      rc=0
      out="$(env "${base_env[@]}" TARGET_HOME="$root/home" STUB_MK_P_FAIL_MODE=always bash "$sim_un/uninstall.sh" 2>&1)" || rc=$?
      if [[ $rc -ne 1 || "$out" != *"Do not restart this computer before 'sudo mkinitcpio -P' ends without an error."* ||
        "$out" == *"Uninstall complete."* || ! -f "$root/etc/lightxdm/owner-uid" || ! -f "$root/state/lightxdm/install-choices" ]]; then
        echo "uninstall with a failing rebuild: rc=$rc out=$out"
        return 1
      fi
    fi
    : >"$root/mk.log"
    out="$(env "${base_env[@]}" TARGET_HOME="$root/home" bash "$sim_un/uninstall.sh" 2>&1)" || { echo "uninstall live kr=$kr_mode rc=$? out=$out"; return 1; }
    if [[ "$(<"$root/mk.log")" != -P || -e "$root/etc/lightxdm/owner-uid" || "$out" != *"Uninstall complete."* ]]; then
      retry_report+=" [uninstall kr=$kr_mode mk=$(cat "$root/mk.log") out=$out]"
    fi
    if [[ ( $kr_mode -eq 1 && "$out" != *"Turned off the disk password (removed its lines from "* ) ||
      -e "$root/etc/pam.d/login.lightxdm.bak" || -e "$root/etc/initcpio/hooks/lightxdm" ||
      -e "$root/etc/mkinitcpio.conf.d/lightxdm.conf" ]] ||
      ! cmp -s "$root/packaged-login" "$root/etc/pam.d/login"; then
      echo "uninstall live kr=$kr_mode did not restore byte-for-byte: bak=$(test -e "$root/etc/pam.d/login.lightxdm.bak" && echo yes || echo no) out=$out"
      return 1
    fi
  done
  [[ -z "$retry_report" ]] || { echo "$retry_report"; return 1; }
)
if dp_off_out="$(dp_turnoff_ways_case 2>&1)"; then
  pass "login switches, --disable and full uninstall retry failed rebuilds and preset-user keeps the disk password"
else
  fail "disk-password turn-off & uninstall: $dp_off_out"
fi
rm -rf "$TMP_DIR/dp_turnoff"

# ===========================================================================
# 12. --take-pacnew and login_file_replaced_by_package
# ===========================================================================
dp_pacnew_case() (
  local root="$TMP_DIR/dp_pacnew"
  local -a base_env=()
  local out="" rc=0 kr_flag=""

  dp_build_env "$root" systemd
  mapfile -d '' -t base_env < <(dp_env_args "$root" 123456)
  cp "$root/etc/pam.d/login" "$root/etc/pam.d/login.lightxdm.bak"
  printf 'de=xfce\nno_packages=1\nno_keyring=0\n' >"$root/state/lightxdm/install-choices"

  # Build a new packaged .pacnew and matching mtree entry in our local pacman db.
  printf '%s\n' '#%PAM-1.0' '# packaged update' \
    'auth       required     pam_securetty.so' \
    'auth       requisite    pam_nologin.so' \
    'auth       include      system-local-login' \
    'account    include      system-local-login' \
    'session    include      system-local-login' \
    'password   include      system-local-login' >"$root/pacnew-src"
  local pacnew_sum=""
  pacnew_sum="$(sha256sum <"$root/pacnew-src")"
  pacnew_sum="${pacnew_sum%% *}"
  mkdir -p "$root/pacdb/local/util-linux-2.42-1"
  printf '#mtree\n./%s type=file sha256digest=%s\n' "${root#/}/etc/pam.d/login" "$pacnew_sum" | gzip -c >"$root/pacdb/local/util-linux-2.42-1/mtree"
  cat >"$root/bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -Qqo) echo "util-linux" ;;
  -Q) echo "util-linux 2.42-1" ;;
  -Qii) echo "Backup Files    : $LOGIN_FILE [unmodified]" ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$root/bin/pacman"

  # login_file_replaced_by_package sees a lightXDM line in disk-password lines (returns 1 when present, 0 when gone).
  dp_pam_cmd "$root/etc/pam.d/login" edit_disk_password_pam_lines add || return 1
  rc=0
  env "${base_env[@]}" bash -c 'source "$1/install.sh" && login_file_replaced_by_package 1' _ "$REPO_ROOT" || rc=$?
  [[ $rc -eq 1 ]] || { echo "login_file_replaced_by_package ignored disk-password lines (rc=$rc)"; return 1; }
  cp "$root/pacnew-src" "$root/etc/pam.d/login"
  rc=0
  env "${base_env[@]}" bash -c 'source "$1/install.sh" && login_file_replaced_by_package 1' _ "$REPO_ROOT" || rc=$?
  [[ $rc -eq 0 ]] || { echo "login_file_replaced_by_package failed on replaced file (rc=$rc)"; return 1; }

  # --pam-only --take-pacnew (preview + live, both WITH keyring and WITH --no-keyring).
  for kr_flag in "" "--no-keyring"; do
    cp "$root/etc/pam.d/login.lightxdm.bak" "$root/etc/pam.d/login"
    rm -f -- "$root/etc/pam.d/login.lightxdm-pre-pacnew" "$root/etc/lightxdm/pam-login-base" "$root/etc/lightxdm/pam-keyring"
    if [[ -z "$kr_flag" ]]; then
      printf '%s\n%s\n' "$PAM_GNOME_KEYRING_AUTH" "$PAM_GNOME_KEYRING_SESSION" >>"$root/etc/pam.d/login"
      printf 'gnome\n' >"$root/etc/lightxdm/pam-keyring"
    fi
    dp_pam_cmd "$root/etc/pam.d/login" edit_disk_password_pam_lines add || return 1
    cp "$root/pacnew-src" "$root/etc/pam.d/login.pacnew"

    out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --pam-only --take-pacnew --de xfce ${kr_flag:+"$kr_flag"} --dry-run 2>&1)" || { echo "take-pacnew preview ($kr_flag) failed: $out"; return 1; }
    if [[ "$out" != *"Would replace $root/etc/pam.d/login with $root/etc/pam.d/login.pacnew"* ||
      "$out" != *"Disk password: would put its two lines back into "* ]]; then
      echo "take-pacnew preview ($kr_flag) mismatch: out=$out"
      return 1
    fi

    out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --pam-only --take-pacnew --de xfce ${kr_flag:+"$kr_flag"} 2>&1)" || { echo "take-pacnew live ($kr_flag) failed: $out"; return 1; }
    if [[ -e "$root/etc/pam.d/login.pacnew" ]] ||
      ! grep -Fq '# packaged update' "$root/etc/pam.d/login" ||
      ! dp_pam_cmd "$root/etc/pam.d/login" disk_password_is_on 1 ||
      [[ "$(cat "$root/etc/lightxdm/pam-login-base" 2>/dev/null)" != "$pacnew_sum" ]]; then
      echo "take-pacnew live ($kr_flag) did not restore disk-password lines: out=$out file=$(cat "$root/etc/pam.d/login")"
      return 1
    fi
    local load_ln nologin_ln
    load_ln="$(grep -Fxn -- "$PAM_DISK_PASSWORD_LOAD" "$root/etc/pam.d/login" | cut -d: -f1)"
    nologin_ln="$(grep -Fn -- "pam_nologin.so" "$root/etc/pam.d/login" | cut -d: -f1)"
    (( load_ln < nologin_ln )) || { echo "take-pacnew placed disk-password below pam_nologin"; return 1; }
  done

  # Edited disk-password line is refused by login_pacnew_takeover_check (rc=1).
  cp "$root/etc/pam.d/login.lightxdm.bak" "$root/etc/pam.d/login"
  dp_pam_cmd "$root/etc/pam.d/login" edit_disk_password_pam_lines add || return 1
  sed -i 's/pam_systemd_loadkey\.so/pam_systemd_loadkey.so debug/' "$root/etc/pam.d/login"
  cp "$root/pacnew-src" "$root/etc/pam.d/login.pacnew"
  rc=0
  env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --pam-only --take-pacnew --de xfce --dry-run >/dev/null 2>&1 || rc=$?
  [[ $rc -eq 1 ]] || { echo "edited disk-password line was not refused by --take-pacnew (rc=$rc)"; return 1; }
)
if dp_pac_out="$(dp_pacnew_case 2>&1)"; then
  pass "--take-pacnew recognizes and restores disk-password PAM lines and login_file_replaced_by_package detects them"
else
  fail "disk-password --take-pacnew: $dp_pac_out"
fi
rm -rf "$TMP_DIR/dp_pacnew"

# ===========================================================================
# 13. --status (text & JSON) and --doctor (text & JSON) for each word & hook drift
# ===========================================================================
dp_status_doctor_case() (
  local root="$TMP_DIR/dp_stat_doc"
  local -a base_env=()
  local st_txt="" st_json="" doc_txt="" doc_json="" doc_rc=0

  dp_build_env "$root" systemd
  mapfile -d '' -t base_env < <(dp_env_args "$root" 123456)
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$root/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$root/home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$root/home/.xinitrc"
  cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$root/home/.gpg-agent-gnome"
  chmod 744 "$root/home/.gpg-agent-gnome"
  mkdir -p "$root/home/.config/autostart"
  cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$root/home/.config/autostart/lightxdm-gpg-agent-tty.desktop"
  dp_pam_cmd "$root/etc/pam.d/login" edit_disk_password_pam_lines add || return 1

  check_pair() {
    local word="$1" want_doc_status="$2" want_doc_substr="$3"
    if [[ "$word" == missing ]]; then
      rm -f -- "$root/run/lightxdm-disk-password"
    else
      printf '%s\n' "$word" >"$root/run/lightxdm-disk-password"
    fi
    st_txt="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --status 2>&1)" || return 1
    st_json="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --status --json 2>"$root/st.err")" || return 1
    [[ ! -s "$root/st.err" ]] || { echo "$word status stderr: $(cat "$root/st.err")"; return 1; }
    doc_rc=0
    doc_txt="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || doc_rc=$?
    doc_json="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor --json 2>"$root/doc.err")" || true
    [[ ! -s "$root/doc.err" ]] || { echo "$word doctor stderr: $(cat "$root/doc.err")"; return 1; }

    ST_JSON="$st_json" DOC_JSON="$doc_json" WANT_WORD="$word" WANT_STATUS="$want_doc_status" WANT_SUB="$want_doc_substr" \
      PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY' || return 1
import json, os
st = json.loads(os.environ["ST_JSON"])
doc = json.loads(os.environ["DOC_JSON"])
w = os.environ["WANT_WORD"]
want_last = None if w in ("missing", "wait") else w
dp = st["disk_password"]
assert dp["state"] == "on", dp
assert dp["last_boot"] == want_last, dp
assert dp["initramfs_hook"] is False, dp
assert "--disk-password" in st["install_choices"]["reproduce_args"], st["install_choices"]["reproduce_args"]
checks = [c for c in doc["checks"] if c["name"] == "Disk password"]
assert len(checks) == 1, checks
assert checks[0]["status"] == os.environ["WANT_STATUS"], checks[0]
assert os.environ["WANT_SUB"] in checks[0]["detail"], checks[0]
PY
    if [[ "$st_txt" != *"Disk password: on"* || "$doc_txt" != *"$want_doc_substr"* ]]; then
      echo "$word prose mismatch: st=[$st_txt] doc=[$doc_txt]"
      return 1
    fi
  }

  check_pair used ok "last boot: used" || return 1
  check_pair other warn "sudo cryptsetup luksAddKey /dev/nvme0n1p2" || return 1
  check_pair none warn "no disk passphrase arrived" || return 1
  check_pair missing info "waits for a restart" || return 1
  check_pair wait info "waits for a restart" || return 1
  [[ "$st_txt" == *"Disk password: on (waits for a restart)"* ]] || { echo "status after turning it on: $st_txt"; return 1; }

  # What the next start needs has gone since: that counts more than the word of the last start.
  mv -- "$root/sess/usr/bin/keyctl" "$root/saved-keyctl"
  check_pair used warn "the next start will not use it: --disk-password needs /usr/bin/keyctl" || return 1
  mv -- "$root/saved-keyctl" "$root/sess/usr/bin/keyctl"

  # A waiting login.pacnew has no lightXDM lines, also when the login file holds only these two.
  touch "$root/etc/pam.d/login.pacnew"
  doc_txt="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || true
  [[ "$doc_txt" == *"$root/etc/pam.d/login.pacnew waiting"* ]] || { echo "doctor missed login.pacnew: $doc_txt"; return 1; }
  rm -- "$root/etc/pam.d/login.pacnew"

  # Hook files present although PAM lines were removed (e.g. by a package update or merge).
  dp_pam_cmd "$root/etc/pam.d/login" edit_disk_password_pam_lines remove || return 1
  cp "$REPO_ROOT/initcpio/hooks/lightxdm" "$root/etc/initcpio/hooks/lightxdm"
  rm -f -- "$root/run/lightxdm-disk-password"
  st_json="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --status --json)" || return 1
  doc_json="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor --json)" || true
  ST_JSON="$st_json" DOC_JSON="$doc_json" PYTHONDONTWRITEBYTECODE=1 python3 -B - <<'PY' || return 1
import json, os
st = json.loads(os.environ["ST_JSON"])
doc = json.loads(os.environ["DOC_JSON"])
assert st["disk_password"]["state"] == "off", st["disk_password"]
assert st["disk_password"]["initramfs_hook"] is True, st["disk_password"]
checks = [c for c in doc["checks"] if c["name"] == "Disk password"]
assert len(checks) == 1 and checks[0]["status"] == "warn" and "initramfs hook files are present" in checks[0]["detail"], checks
PY

  # A hook file that is gone, and the command that --doctor names for it.
  dp_build_env "$root" busybox
  mapfile -d '' -t base_env < <(dp_env_args "$root" 0)
  env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on >/dev/null 2>&1 || { echo "bb on failed"; return 1; }
  rmdir "$root/kmods/$(uname -r)"
  echo used >"$root/run/lightxdm-disk-password"
  doc_txt="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || true
  [[ "$doc_txt" == *"Disk password: ok (enabled (last boot: used))"* ]] || { echo "doctor after kernel update: $doc_txt"; return 1; }
  mkdir "$root/kmods/$(uname -r)"
  rm -- "$root/etc/initcpio/install/lightxdm"
  doc_txt="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || true
  if [[ "$doc_txt" != *"the next start will not use it: $root/etc/initcpio/install/lightxdm is missing; put it back with: "*" --disk-password on"* ]]; then
    echo "doctor missed the hook file: $doc_txt"
    return 1
  fi
  if ! env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --disk-password on >/dev/null 2>&1 ||
    ! cmp -s "$REPO_ROOT/initcpio/install/lightxdm" "$root/etc/initcpio/install/lightxdm"; then
    echo "on did not put the hook file back"
    return 1
  fi
)
if dp_sd_out="$(dp_status_doctor_case 2>&1)"; then
  pass "--status and --doctor (text & JSON) report used, other (with luksAddKey), none, a setting that waits, a missing requirement, and hook-without-PAM drift"
else
  fail "--status/--doctor disk-password: $dp_sd_out"
fi
rm -rf "$TMP_DIR/dp_stat_doc"

# ===========================================================================
# 14. --guided (preset-user question, default to the current setting) and --update (refresh_initcpio_hook)
# ===========================================================================
dp_guided_update_case() (
  local root="$TMP_DIR/dp_guided_upd"
  local -a base_env=()
  local out=""

  dp_build_env "$root" systemd
  mapfile -d '' -t base_env < <(dp_env_args "$root" 123456)
  # Make xfce the first detected desktop.
  : >"$root/locale.conf"
  base_env+=("LOCALE_CONF=$root/locale.conf" "NVIDIA_DRM_MODESET=/nonexistent" "STUB_PACMAN_MISSING=plasma-desktop gnome-shell")

  # (a) While off, Enter and n omit the option.
  local reply
  for reply in "" n; do
    out="$(printf '1\n\n%s\n' "$reply" | env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || { echo "$out"; return 1; }
    [[ "$out" == *"Reuse the disk passphrase"*"[y/N]:"*"Equivalent command: $CMD_INSTALL --de xfce --password-login --picture arch"$'\n'* ]] ||
      { echo "guided off ($reply): $out"; return 1; }
  done

  # (b) Eligible machine + preset-user + 'y' adds --disk-password on and previews it.
  out="$(printf '1\n1\ny\n' | env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || { echo "guided yes failed: $out"; return 1; }
  if [[ "$out" != *"Reuse the disk passphrase"* || "$out" != *"Disk password: would turn on"* ]] ||
    ! grep -F -- "Equivalent command:" <<<"$out" | grep -Fq -- "--disk-password on"; then
    echo "guided yes mismatch: out=$out"
    return 1
  fi

  # While on, Enter and y keep it. A confirmed no removes both PAM lines.
  dp_pam_cmd "$root/etc/pam.d/login" edit_disk_password_pam_lines add || return 1
  for reply in "" y; do
    out="$(printf '1\n1\n%s\n' "$reply" | env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || { echo "$out"; return 1; }
    [[ "$out" == *"Reuse the disk passphrase"*"already on"*" [Y/n]:"*"--picture arch --disk-password on"$'\n'*"Disk password: already on"* ]] ||
      { echo "guided on ($reply): $out"; return 1; }
  done
  dp_sim_install "$root/sim_inst"
  out="$(printf '1\n1\nn\ny\n' | env "${base_env[@]}" bash "$root/sim_inst/install.sh" --guided 2>&1)" || { echo "$out"; return 1; }
  if [[ "$out" != *"Equivalent command:"*"--picture arch --disk-password off"$'\n'*"Disk password: would turn off"*"Running:"*"--picture arch --disk-password off"$'\n'* ]] ||
    dp_pam_cmd "$root/etc/pam.d/login" disk_password_pam_present 1; then
    echo "guided no while on: $out"
    return 1
  fi

  # (c) Ineligible machine (/ not on crypt) + preset-user -> never asks the disk-password question.
  out="$(printf '1\n1\n' | env "${base_env[@]}" DP_LSBLK_OUT=$'part /dev/sda2\ndisk /dev/sda' bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || { echo "guided ineligible failed: $out"; return 1; }
  if [[ "$out" == *"Reuse the disk passphrase"* ]]; then
    echo "guided asked disk-password on non-crypt disk: out=$out"
    return 1
  fi

  # (d) Eligible machine + user name and password (choice 3) -> never asks the disk-password question.
  out="$(printf '1\n3\n' | env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --guided --dry-run 2>&1)" || { echo "guided plain-pw failed: $out"; return 1; }
  if [[ "$out" == *"Reuse the disk passphrase"* ]]; then
    echo "guided asked disk-password in plain password mode: out=$out"
    return 1
  fi

  # (e) --update renews an older unedited busybox hook file via refresh_initcpio_hook with update_note,
  #     and does not invoke refresh_initcpio_hook under sudo once current.
  dp_build_env "$root" busybox
  mapfile -d '' -t base_env < <(dp_env_args "$root" 0)
  printf 'de=xfce\nno_packages=1\nno_keyring=1\n' >"$root/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$root/home/.bash_profile"
  cp "$REPO_ROOT/dotfiles/.xinitrc-xfce" "$root/home/.xinitrc"
  cp "$REPO_ROOT/dotfiles/.gpg-agent-gnome" "$root/home/.gpg-agent-gnome"
  chmod 744 "$root/home/.gpg-agent-gnome"
  mkdir -p "$root/home/.config/autostart"
  cp "$REPO_ROOT/dotfiles/lightxdm-gpg-agent-tty.desktop" "$root/home/.config/autostart/lightxdm-gpg-agent-tty.desktop"

  # Build a copied repo tree with a synthetic older shipped hook registered in template-history.sha256.
  local upd_repo="$root/upd_repo"
  mkdir -p "$upd_repo"
  cp -a "$REPO_ROOT/install.sh" "$REPO_ROOT/uninstall.sh" "$REPO_ROOT/enable-autologin.sh" \
    "$REPO_ROOT/lib" "$REPO_ROOT/dotfiles" "$REPO_ROOT/initcpio" "$REPO_ROOT/pam" "$upd_repo/"
  printf '#!/usr/bin/ash\n# older shipped hook for update\nrun_hook() { return 0; }\n' >"$root/etc/initcpio/hooks/lightxdm"
  cp "$REPO_ROOT/initcpio/install/lightxdm" "$root/etc/initcpio/install/lightxdm"
  cp "$REPO_ROOT/initcpio/lightxdm.conf" "$root/etc/mkinitcpio.conf.d/lightxdm.conf"
  local old_hsum
  old_hsum="$(sha256sum <"$root/etc/initcpio/hooks/lightxdm")"
  printf '%s  initcpio/hooks/lightxdm\n' "${old_hsum%% *}" >>"$upd_repo/dotfiles/template-history.sha256"

  : >"$root/sudo.log"
  : >"$root/mk.log"
  out="$(env "${base_env[@]}" bash "$upd_repo/install.sh" --update --dry-run 2>&1)" || { echo "update preview failed: $out"; return 1; }
  if [[ -s "$root/sudo.log" || -s "$root/mk.log" || "$out" != *"Initramfs hook: renew $root/etc/initcpio/hooks/lightxdm"* ]]; then
    echo "update preview mismatch: sudo=$(cat "$root/sudo.log") out=$out"
    return 1
  fi

  : >"$root/sudo.log"
  : >"$root/mk.log"
  out="$(env "${base_env[@]}" bash "$upd_repo/install.sh" --update 2>&1)" || { echo "update live failed: $out"; return 1; }
  if [[ "$out" != *"- Renewed the lightXDM initramfs hook"* ]] ||
    ! cmp -s "$upd_repo/initcpio/hooks/lightxdm" "$root/etc/initcpio/hooks/lightxdm" ||
    ! grep -Fxq -- "-P" "$root/mk.log"; then
    echo "update live did not renew hook: out=$out mk=$(cat "$root/mk.log")"
    return 1
  fi

  # Second --update prints "Nothing changed." and does not run refresh_initcpio_hook under sudo.
  : >"$root/sudo.log"
  : >"$root/mk.log"
  out="$(env "${base_env[@]}" bash "$upd_repo/install.sh" --update 2>&1)" || { echo "update #2 failed: $out"; return 1; }
  if [[ "$out" != *"Nothing changed."* || -s "$root/mk.log" || "$(cat "$root/sudo.log")" == *refresh_initcpio_hook* ]]; then
    echo "update #2 re-ran hook renewal: out=$out sudo=$(cat "$root/sudo.log")"
    return 1
  fi
)
if dp_gu_out="$(dp_guided_update_case 2>&1)"; then
  pass "--guided defaults to current disk password reuse and turns it off on n, and --update renews older initramfs hook files"
else
  fail "--guided/--update disk-password: $dp_gu_out"
fi
rm -rf "$TMP_DIR/dp_guided_upd"

# ===========================================================================
# 14. --start-locked: remote locked Plasma start on TTY1
# ===========================================================================
sl_build_env() {
  local root="$1" uid="$((EUID == 0 ? 1000 : EUID))" gid=""
  gid="$(id -g 2>/dev/null || echo "$uid")"
  rm -rf -- "$root"
  mkdir -p "$root/home/.config/lightxdm" "$root/state/lightxdm" "$root/bin" \
    "$root/etc/pam.d" "$root/etc/lightxdm" "$root/etc/getty@tty1.service.d" \
    "$root/etc/systemd/system" "$root/run/systemd/system" "$root/run/lightxdm" \
    "$root/sess/usr/bin" "$root/sess/usr/lib/security" "$root/sess/usr/lib/pam.d" \
    "$root/sl_state" "$root/snapshot"
  chmod 755 "$root/etc/lightxdm" "$root/etc/pam.d" "$root/etc/getty@tty1.service.d" \
    "$root/run/systemd/system" "$root/run/lightxdm"

  printf '%s\n' "$uid" >"$root/etc/lightxdm/owner-uid"
  chmod 644 "$root/etc/lightxdm/owner-uid"
  : >"$root/etc/lightxdm/lock"
  chmod 600 "$root/etc/lightxdm/lock"
  printf 'de=plasma\nno_packages=1\nno_keyring=0\n' >"$root/state/lightxdm/install-choices"
  cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$root/home/.wayland-session"
  chmod 755 "$root/home/.wayland-session"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$root/home/.bash_profile"
  : >"$root/cmdline"

  printf '#%%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\nauth       [default=ignore]   pam_kwallet5.so\nsession    optional   pam_kwallet5.so force_run\n' >"$root/etc/pam.d/login"
  chmod 644 "$root/etc/pam.d/login"
  printf 'auth required pam_unix.so\n' >"$root/sess/usr/lib/pam.d/system-local-login"
  touch "$root/sess/usr/lib/security/"{pam_systemd_loadkey.so,pam_kwallet5.so,pam_unix.so}
  printf '#!/usr/bin/env bash\nexit 0\n' >"$root/sess/usr/bin/startplasma-wayland"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$root/sess/usr/lib/plasma-dbus-run-session-if-needed"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$root/sess/usr/lib/kscreenlocker_greet"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$root/sess/usr/bin/keyctl"
  chmod +x "$root/sess/usr/bin/startplasma-wayland" "$root/sess/usr/lib/plasma-dbus-run-session-if-needed" \
    "$root/sess/usr/lib/kscreenlocker_greet" "$root/sess/usr/bin/keyctl"

  printf 's3cr3t!pass' >"$root/sl_state/expect-pw"
  chmod 600 "$root/sl_state/expect-pw"

  # unix_chkpwd stand-in: verifies <expected_pw>\0 on stdin; records argv+env (never stdin).
  cat >"$root/sess/usr/bin/unix_chkpwd" <<'EOF'
#!/usr/bin/env bash
{
  printf 'CMD=unix_chkpwd ARGV=%s\n' "$*"
  env
} >>"$SL_AUDIT_LOG"
printf 'unix_chkpwd %s\n' "$*" >>"$SL_STEPS_LOG"
case "${SL_MODE:-}" in
  came-in) printf '9 1001 otheruser tty\n' >"$SL_STATE_DIR/tty1-session" ;;
  new-owner) echo 4242 >"$MACHINE_OWNER_FILE" ;;
  elsewhere) : >"$SL_STATE_DIR/desktop-elsewhere" ;;
esac
PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import os, sys
got = sys.stdin.buffer.read()
with open(os.path.join(os.environ["SL_STATE_DIR"], "expect-pw"), "rb") as f:
    want = f.read() + b"\x00"
sys.exit(0 if got == want else 7)
'
EOF
  chmod +x "$root/sess/usr/bin/unix_chkpwd"

  cat >"$root/bin/sudo" <<'EOF'
#!/usr/bin/env bash
{
  printf 'CMD=sudo ARGV=%s\n' "$*"
  env
} >>"$SL_AUDIT_LOG"
printf 'sudo %s\n' "$*" >>"$SL_SUDO_LOG"
printf 'sudo %s\n' "$*" >>"$SL_STEPS_LOG"
if [[ "${1:-}" == -v ]]; then
  exit 0
fi
# The command gets no other open file.
exec python3 -B -c 'import os, sys; os.closerange(3, 1024); os.execvp(sys.argv[1], sys.argv[1:])' "$@"
EOF

  cat >"$root/bin/keyctl" <<'EOF'
#!/usr/bin/env bash
{
  printf 'CMD=keyctl ARGV=%s\n' "$*"
  env
} >>"$SL_AUDIT_LOG"
printf 'keyctl %s\n' "$*" >>"$SL_STEPS_LOG"
case "${1:-}" in
  padd)
    PYTHONDONTWRITEBYTECODE=1 python3 -B -c '
import os, sys
got = sys.stdin.buffer.read()
with open(os.path.join(os.environ["SL_STATE_DIR"], "expect-pw"), "rb") as f:
    want = f.read()
sys.exit(0 if got == want else 1)
' || exit 1
    printf '4242\n' >"$SL_STATE_DIR/key-active"
    printf '4242\n'
    if [[ "${SL_SIGNAL_PHASE:-}" == key ]]; then
      : >"$SL_STATE_DIR/phase-ready"
      sleep 0.5
    fi
    ;;
  session)
    # sudo keeps the user's session keyring, so root starts with one that does not lead to its own keys.
    echo "Joined session keyring: 7"
    SL_SESSION_KEYRING="$(mktemp -- "$SL_STATE_DIR/session.XXXXXX")" exec "${@:3}"
    ;;
  link)
    [[ "$*" == "link @u @s" && -n "${SL_SESSION_KEYRING:-}" ]] || exit 1
    echo @u >"$SL_SESSION_KEYRING"
    ;;
  timeout)
    [[ -s "${SL_SESSION_KEYRING:-}" ]] || { echo "keyctl_set_timeout: Permission denied" >&2; exit 1; }
    ;;
  purge)
    # Like the real one, this ends with status 0 when it reaches no key.
    [[ ! -s "${SL_SESSION_KEYRING:-}" ]] || rm -f -- "$SL_STATE_DIR/key-active"
    ;;
  *)
    exit 1
    ;;
esac
EOF

  cat >"$root/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
{
  printf 'CMD=systemctl ARGV=%s\n' "$*"
  env
} >>"$SL_AUDIT_LOG"
case "${1:-}" in
  is-active)
    if [[ "${2:-}" == getty@tty1.service ]]; then
      echo "${SL_GETTY_ACTIVE:-active}"
      [[ "${SL_GETTY_ACTIVE:-active}" == active ]]
      exit $?
    fi
    echo inactive
    exit 3
    ;;
  is-enabled)
    if [[ "${2:-}" == getty@tty1.service ]]; then
      echo "${SL_GETTY_ENABLED:-enabled}"
      [[ "${SL_GETTY_ENABLED:-enabled}" == enabled ]]
      exit $?
    fi
    if [[ "${2:-}" == sddm.service && "${SL_DM_ENABLED:-0}" == 1 ]]; then
      echo enabled
      exit 0
    fi
    echo disabled
    exit 1
    ;;
  list-unit-files)
    if [[ "${SL_DM_ENABLED:-0}" == 1 ]]; then
      printf 'UNIT FILE STATE\nsddm.service enabled\n'
    else
      printf 'UNIT FILE STATE\n'
    fi
    exit 0
    ;;
  daemon-reload)
    printf 'systemctl daemon-reload\n' >>"$SL_STEPS_LOG"
    # Until now each command of the unit binds the login copy, and systemd starts none without it.
    [[ -e "$START_LOCKED_RUN_DIR/login" ]] || printf 'the login copy was gone before the reload\n' >>"$SL_STEPS_LOG"
    exit 0
    ;;
  restart)
    printf 'systemctl restart %s\n' "${2:-}" >>"$SL_STEPS_LOG"
    if [[ "${2:-}" == getty@tty1 && ! -e "$SL_STATE_DIR/first-restart-done" ]]; then
      : >"$SL_STATE_DIR/first-restart-done"
      ! flock -n -- "${MACHINE_OWNER_FILE%/*}/lock" true || printf 'the owner lock was free\n' >>"$SL_STEPS_LOG"
      # Snapshot live runtime files and permissions while active.
      if [[ -d "$START_LOCKED_RUN_DIR" ]]; then
        cp -a -- "$START_LOCKED_RUN_DIR" "$SL_SNAPSHOT_DIR/start-locked"
        stat -c '%a' -- "${START_LOCKED_RUN_DIR%/*}" >"$SL_SNAPSHOT_DIR/mode-run-parent"
        stat -c '%a' -- "$START_LOCKED_RUN_DIR" >"$SL_SNAPSHOT_DIR/mode-run-dir"
        stat -c '%a' -- "$START_LOCKED_RUN_DIR/kscreenlockerrc" >"$SL_SNAPSHOT_DIR/mode-kscreenlockerrc"
        stat -c '%a' -- "$START_LOCKED_RUN_DIR/login" >"$SL_SNAPSHOT_DIR/mode-login"
      fi
      if [[ -f "$SYSTEMD_RUN_DIR/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ]]; then
        cp -a -- "$SYSTEMD_RUN_DIR/getty@tty1.service.d/zz-lightxdm-start-locked.conf" "$SL_SNAPSHOT_DIR/dropin.conf"
        stat -c '%a' -- "$SYSTEMD_RUN_DIR/getty@tty1.service.d" >"$SL_SNAPSHOT_DIR/mode-dropin-dir"
        stat -c '%a' -- "$SYSTEMD_RUN_DIR/getty@tty1.service.d/zz-lightxdm-start-locked.conf" >"$SL_SNAPSHOT_DIR/mode-dropin"
      fi
      if [[ "${SL_SIGNAL_PHASE:-}" == restart ]]; then
        : >"$SL_STATE_DIR/phase-ready"
        exec sleep 5
      fi
      case "${SL_MODE:-ok}" in
        ok | no-lock | sig-wait-lock | own-config)
          printf '42 %s testuser tty\n' "${SL_UID:-1000}" >"$SL_STATE_DIR/tty1-session"
          ;;
      esac
    fi
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
EOF

  cat >"$root/bin/loginctl" <<'EOF'
#!/usr/bin/env bash
{
  printf 'CMD=loginctl ARGV=%s\n' "$*"
  env
} >>"$SL_AUDIT_LOG"
case "${1:-}" in
  list-sessions)
    [[ "${SL_LOGINCTL_FAIL:-0}" != 1 ]] || exit 1
    if [[ -n "${SL_INITIAL_SESSION:-}" ]]; then
      printf '%s\n' "$SL_INITIAL_SESSION"
    elif [[ -f "$SL_STATE_DIR/tty1-session" ]]; then
      cat -- "$SL_STATE_DIR/tty1-session"
    fi
    exit 0
    ;;
  show-session)
    local_sid="${2:-}"
    line=""
    if [[ -n "${SL_INITIAL_SESSION:-}" ]]; then
      line="$SL_INITIAL_SESSION"
    elif [[ -f "$SL_STATE_DIR/tty1-session" ]]; then
      line="$(<"$SL_STATE_DIR/tty1-session")"
    fi
    if [[ -n "$line" ]]; then
      read -r s _ u t <<<"$line"
      if [[ "$s" == "$local_sid" ]]; then
        printf 'TTY=tty1\nState=active\nType=%s\nName=%s\n' "${t:-tty}" "$u"
        exit 0
      fi
    fi
    exit 1
    ;;
  terminate-session)
    printf 'loginctl terminate-session %s\n' "${2:-}" >>"$SL_STEPS_LOG"
    rm -f -- "$SL_STATE_DIR/tty1-session"
    exit 0
    ;;
  *)
    exit 0
    ;;
esac
EOF

  cat >"$root/bin/busctl" <<'EOF'
#!/usr/bin/env bash
{
  printf 'CMD=busctl ARGV=%s\n' "$*"
  env
} >>"$SL_AUDIT_LOG"
if [[ "$*" == *"StopUnit ss graphical-session.target replace" ]]; then
  printf 'busctl StopUnit graphical-session.target\n' >>"$SL_STEPS_LOG"
  exit 0
elif [[ "$*" == *"NameHasOwner s org.kde.KWin"* ]]; then
  [[ "${SL_INITIAL_KWIN:-0}" == 1 ]] && echo "b true" || echo "b false"
  exit 0
elif [[ "$*" == *"NameHasOwner s org.freedesktop.ScreenSaver"* ]]; then
  [[ "${SL_INITIAL_LOCKER:-0}" == 1 ]] && echo "b true" || echo "b false"
  exit 0
elif [[ "$*" == *"NameHasOwner s org.kde.plasmashell"* ]]; then
  printf 'busctl NameHasOwner org.kde.plasmashell\n' >>"$SL_STEPS_LOG"
  if [[ "${SL_INITIAL_PLASMA:-0}" == 1 || -e "$SL_STATE_DIR/desktop-elsewhere" ]]; then
    echo "b true"
    exit 0
  fi
  # The refusals ask as well, before anything was written.
  if [[ "${SL_SIGNAL_PHASE:-}" == wait-login && -e "$SYSTEMD_RUN_DIR/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ]]; then
    : >"$SL_STATE_DIR/phase-ready"
    echo "b false"
    exit 0
  fi
  if [[ -f "$SL_STATE_DIR/tty1-session" && "${SL_MODE:-ok}" != no-login ]]; then
    echo "b true"
    exit 0
  fi
  echo "b false"
  exit 0
elif [[ "$*" == *"org.freedesktop.ScreenSaver Lock" ]]; then
  printf 'busctl ScreenSaver Lock\n' >>"$SL_STEPS_LOG"
  [[ "${SL_MODE:-ok}" != own-config ]] || : >"$SL_STATE_DIR/lock-asked"
  exit 0
elif [[ "$*" == *" --auto-start=no "*"org.freedesktop.ScreenSaver GetActive"* ]]; then
  printf 'busctl ScreenSaver GetActive\n' >>"$SL_STEPS_LOG"
  if [[ "${SL_SIGNAL_PHASE:-}" == wait-lock ]]; then
    : >"$SL_STATE_DIR/phase-ready"
    echo "b false"
    exit 0
  fi
  if [[ "${SL_MODE:-ok}" == ok || -e "$SL_STATE_DIR/lock-asked" ]]; then
    echo "b true"
    exit 0
  fi
  echo "b false"
  exit 0
fi
exit 1
EOF

  cat >"$root/bin/stat" <<'EOF'
#!/usr/bin/env bash
if [[ $# -eq 4 && "$1 $2 $3" == "-c %u %a --" &&
  ( "$4" == "${MACHINE_OWNER_FILE:-}" || "$4" == "${MACHINE_OWNER_FILE%/*}" ) ]]; then
  printf '0 '
  command -p stat -c %a -- "$4"
else
  command -p stat "$@"
fi
EOF
  cat >"$root/bin/findmnt" <<'EOF'
#!/usr/bin/env bash
echo "0:30 /"
EOF
  cat >"$root/bin/id" <<EOF
#!/usr/bin/env bash
case "\${1:-}" in
  -un) echo testuser ;;
  -gn) echo users ;;
  -nG) echo "users wheel" ;;
  -g) echo "$gid" ;;
  *) echo "$uid" ;;
esac
EOF
  cat >"$root/bin/getent" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == -s ]]; then
  [[ "\${SL_NO_LOCAL_ACCOUNT:-0}" != 1 ]] || exit 2
  shift 2
fi
if [[ "\${1:-}" == passwd && ( "\${2:-}" == testuser || "\${2:-}" == "$uid" ) ]]; then
  printf 'testuser:x:%s:%s::%s:%s\n' "$uid" "$gid" "$root/home" "\${SL_SHELL:-/usr/bin/bash}"
  exit 0
fi
exit 2
EOF
  chmod +x "$root/bin"/*
}

sl_env_args() {
  local root="$1" uid="$((EUID == 0 ? 1000 : EUID))"
  printf '%s\0' \
    "PATH=$root/bin:$STUB_BIN:$PATH" \
    "HOME=$root/home" \
    "XDG_STATE_HOME=$root/state" \
    "XDG_CONFIG_HOME=$root/home/.config" \
    "XDG_RUNTIME_DIR=$root/run/user-$uid" \
    "USER=testuser" \
    "SL_UID=$uid" \
    "SL_AUDIT_LOG=$root/audit.log" \
    "SL_SUDO_LOG=$root/sudo.log" \
    "SL_STEPS_LOG=$root/steps.log" \
    "SL_STATE_DIR=$root/sl_state" \
    "SL_SNAPSHOT_DIR=$root/snapshot" \
    "MACHINE_OWNER_FILE=$root/etc/lightxdm/owner-uid" \
    "LOGIN_FILE=$root/etc/pam.d/login" \
    "AUTOLOGIN_DROPIN_DIR=$root/etc/getty@tty1.service.d" \
    "OVERRIDE_DIR=$root/etc/getty@tty1.service.d" \
    "DISPLAY_MANAGER_LINK=$root/etc/systemd/system/display-manager.service" \
    "DM_STATE_FILE=$root/etc/lightxdm/disabled-display-managers" \
    "GNOME_SESSION_TYPE_DEST=$root/etc/lightxdm/gnome-session-type.conf" \
    "PAM_KEYRING_STATE=$root/etc/lightxdm/pam-keyring" \
    "PAM_LOGIN_BASE_STATE=$root/etc/lightxdm/pam-login-base" \
    "SYSTEMD_RUN_DIR=$root/run/systemd/system" \
    "START_LOCKED_RUN_DIR=$root/run/lightxdm/start-locked" \
    "SESSION_ROOT=$root/sess" \
    "PAM_VENDOR_DIR=$root/sess/usr/lib/pam.d" \
    "KERNEL_CMDLINE_FILE=$root/cmdline" \
    "START_LOCKED_LOGIN_TIMEOUT=1" \
    "START_LOCKED_LOCK_TIMEOUT=1" \
    "START_LOCKED_POLL_INTERVAL=0.05"
}

# Run a command with stdin attached to a real pty, feed password when prompted, optionally signal on phase-ready.
sl_run_pty() {
  local pw="$1" sig_name="${2:-}" phase_file="${3:-}"
  shift 3
  PYTHONDONTWRITEBYTECODE=1 python3 -B - "$pw" "$sig_name" "$phase_file" "$@" <<'PY'
import errno, os, pty, select, signal, subprocess, sys, time

pw, sig_name, phase_file = sys.argv[1], sys.argv[2], sys.argv[3]
cmd = sys.argv[4:]
master, slave = pty.openpty()
def _reset_signals():
    for s in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(s, signal.SIG_DFL)

proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave, close_fds=True, preexec_fn=_reset_signals)
os.close(slave)

buf = bytearray()
sent_pw = False
sent_sig = False
deadline = time.monotonic() + 20.0
while time.monotonic() < deadline:
    r, _, _ = select.select([master], [], [], 0.03)
    if r:
        try:
            chunk = os.read(master, 4096)
        except OSError as exc:
            if exc.errno == errno.EIO:
                break
            raise
        if not chunk:
            break
        buf.extend(chunk)
        if not sent_pw and b"Password for testuser" in buf:
            os.write(master, (pw + "\n").encode())
            sent_pw = True
    if sig_name and not sent_sig and phase_file and os.path.exists(phase_file):
        os.kill(proc.pid, getattr(signal, sig_name))
        sent_sig = True
    if proc.poll() is not None:
        # Drain remaining output.
        while True:
            r, _, _ = select.select([master], [], [], 0.02)
            if not r:
                break
            try:
                chunk = os.read(master, 4096)
            except OSError:
                break
            if not chunk:
                break
            buf.extend(chunk)
        break
os.close(master)
rc = proc.wait(timeout=10)
sys.stdout.buffer.write(buf)
sys.exit(rc)
PY
}

# 14a. Every refusal + --dry-run (including unreadable root-only paths).
sl_refusals_dryrun_case() (
  local root="$TMP_DIR/sl_refusals"
  local -a base_env=()
  local out="" rc=0 orig_login="" part=""

  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  orig_login="$(cat -- "$root/etc/pam.d/login")"

  run_refusal() {
    local label="$1" expect="$2"
    shift 2
    : >"$root/sudo.log"
    : >"$root/steps.log"
    rc=0
    out="$(env "${base_env[@]}" "$@" </dev/null 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"$expect"* || -s "$root/sudo.log" ||
      -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ||
      -e "$root/run/lightxdm/start-locked" ]]; then
      echo "$label failed: rc=$rc expect=[$expect] sudo=[$(cat "$root/sudo.log")] out=[$out]"
      return 1
    fi
  }

  # Invalid option combinations.
  run_refusal extra-de "takes only optional --dry-run" bash "$REPO_ROOT/install.sh" --start-locked --de plasma || return 1
  run_refusal extra-ni "takes only optional --dry-run" bash "$REPO_ROOT/install.sh" --start-locked --non-interactive || return 1

  # Non-owner and unassigned owner.
  printf '%s\n' "$((EUID + 2000))" >"$root/etc/lightxdm/owner-uid"
  run_refusal non-owner "requires the machine login owner" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  rm -f -- "$root/etc/lightxdm/owner-uid"
  run_refusal unassigned "--set-owner <user>" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  printf '%s\n' "$((EUID == 0 ? 1000 : EUID))" >"$root/etc/lightxdm/owner-uid"

  # Start file missing (non-plasma vs plasma saved), non-Plasma Wayland (GNOME), fails checks (not exec, syntax, missing binary).
  rm -f -- "$root/home/.wayland-session"
  printf 'de=xfce\n' >"$root/state/lightxdm/install-choices"
  run_refusal missing-nonplasma "only supports Plasma on Wayland" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  printf 'de=plasma\n' >"$root/state/lightxdm/install-choices"
  run_refusal missing-plasma "--recover" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  cp "$REPO_ROOT/dotfiles/.wayland-session-gnome" "$root/home/.wayland-session"
  chmod 755 "$root/home/.wayland-session"
  run_refusal gnome-launcher "only supports Plasma on Wayland" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$root/home/.wayland-session"
  chmod 644 "$root/home/.wayland-session"
  run_refusal non-exec-launcher "--recover" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  chmod 755 "$root/home/.wayland-session"
  printf '#!/bin/bash\nif then\n' >"$root/home/.wayland-session"
  run_refusal bad-syntax-launcher "--recover" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  cp "$REPO_ROOT/dotfiles/.wayland-session-plasma" "$root/home/.wayland-session"
  chmod 755 "$root/home/.wayland-session"
  mv "$root/sess/usr/bin/startplasma-wayland" "$root/saved-spw"
  run_refusal missing-spw "--recover" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  mv "$root/saved-spw" "$root/sess/usr/bin/startplasma-wayland"

  # A login file without a start block would leave a shell on TTY1, and one that only calls the start file a shell behind it.
  echo '# mine' >"$root/home/.bash_profile"
  run_refusal no-start-block "cannot see that the login shell of testuser starts the desktop on TTY1" \
    bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  # shellcheck disable=SC2016,SC2088  # the text of a login file
  for part in '~/.wayland-session' 'exec startx' '~/.wayland-session # no exec ~/.wayland-session'; do
    printf 'if [[ $(tty) == /dev/tty1 ]]; then\n  %s\nfi\n' "$part" >"$root/home/.bash_profile"
    run_refusal "block: $part" "Your start block in ~/.bash_profile does not run 'exec ~/.wayland-session'" \
      bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  done
  # shellcheck disable=SC2016  # the text of a login file
  printf 'if [[ $(tty) == /dev/tty1 ]]; then\n  exec ~/.wayland-session\nfi\n' >"$root/home/.bash_profile"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --start-locked --dry-run </dev/null 2>&1)" ||
    { echo "a start block of the user's own with exec: $out"; return 1; }
  # shellcheck disable=SC2016  # the text of a login file
  echo 'ZDOTDIR=$HOME/.config/zsh' >"$root/home/.zshenv"
  run_refusal zdotdir "sets ZDOTDIR, so zsh reads another .zprofile" \
    env SL_SHELL=/usr/bin/zsh ZSHENV_FILE="$root/etc/zshenv" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  rm -f -- "$root/home/.zshenv"
  cp "$REPO_ROOT/dotfiles/.bash_profile" "$root/home/.bash_profile"

  # Paused autostart, kernel cmdline, return-to-shell.
  : >"$root/home/.config/lightxdm/no-autostart"
  run_refusal paused "--resume-autostart" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  rm -f -- "$root/home/.config/lightxdm/no-autostart"

  printf 'root=/dev/sda2 lightxdm.autostart=0 quiet\n' >"$root/cmdline"
  run_refusal cmdline "lightxdm.autostart=0" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  : >"$root/cmdline"

  : >"$root/home/.config/lightxdm/return-to-shell"
  run_refusal return-to-shell "return-to-shell" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  rm -f -- "$root/home/.config/lightxdm/return-to-shell"

  # Autologin enabled, display manager enabled, offline, getty@tty1 inactive.
  # shellcheck disable=SC2016
  printf '[Service]\nExecStart=\nExecStart=-/usr/bin/agetty --autologin testuser --noclear %%I $TERM\n' \
    >"$root/etc/getty@tty1.service.d/lightxdm-autologin.conf"
  run_refusal autologin "--login-mode password" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  rm -f -- "$root/etc/getty@tty1.service.d/lightxdm-autologin.conf"

  run_refusal dm-enabled "Display manager enabled (sddm)" env SL_DM_ENABLED=1 bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  run_refusal offline "booted system" env SYSTEMD_RUN_DIR="$root/no-systemd" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  run_refusal getty-inactive "getty@tty1.service is not running" env SL_GETTY_ACTIVE=inactive bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  run_refusal getty-masked "unmask" env SL_GETTY_ACTIVE=inactive SL_GETTY_ENABLED=masked bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1

  # Somebody logged in on TTY1: other user, owner text shell, owner's desktop ("already runs").
  run_refusal other-on-tty1 "otheruser is already logged in on TTY1" \
    env SL_INITIAL_SESSION="9 1001 otheruser tty" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  run_refusal owner-shell-tty1 "testuser is already logged in on TTY1" \
    env SL_INITIAL_SESSION="9 1000 testuser tty" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  run_refusal owner-desktop-tty1 "already runs" \
    env SL_INITIAL_SESSION="9 1000 testuser tty" SL_INITIAL_PLASMA=1 bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  # Nobody there, but the panel or the compositor of a crashed desktop still answers on the user's bus.
  for part in SL_INITIAL_PLASMA SL_INITIAL_KWIN SL_INITIAL_LOCKER; do
    run_refusal "left-$part" "systemctl --user stop graphical-session.target" \
      env "$part=1" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  done

  # Missing keyctl, unix_chkpwd, pam_systemd_loadkey.so, kscreenlocker_greet.
  mv "$root/sess/usr/bin/keyctl" "$root/saved-bin"
  run_refusal miss-keyctl "keyutils" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  mv "$root/saved-bin" "$root/sess/usr/bin/keyctl"

  mv "$root/sess/usr/bin/unix_chkpwd" "$root/saved-bin"
  run_refusal miss-chkpwd "unix_chkpwd" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  mv "$root/saved-bin" "$root/sess/usr/bin/unix_chkpwd"

  mv "$root/sess/usr/lib/security/pam_systemd_loadkey.so" "$root/saved-bin"
  run_refusal miss-loadkey "pam_systemd_loadkey.so" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  mv "$root/saved-bin" "$root/sess/usr/lib/security/pam_systemd_loadkey.so"

  mv "$root/sess/usr/lib/kscreenlocker_greet" "$root/saved-bin"
  run_refusal miss-locker "kscreenlocker" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  mv "$root/saved-bin" "$root/sess/usr/lib/kscreenlocker_greet"

  # Account not in /etc/passwd.
  run_refusal not-local "systemd-homed" env SL_NO_LOCAL_ACCOUNT=1 bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1

  # Login file problems: empty, passwordless rule before keyring, symlink, directory.
  : >"$root/etc/pam.d/login"
  run_refusal empty-login "is empty" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  printf '%s\n' "$orig_login" >"$root/etc/pam.d/login"

  printf 'auth sufficient pam_fprintd.so\nauth required pam_unix.so\n' >"$root/sess/usr/lib/pam.d/system-local-login"
  run_refusal pwless-login "passwordless rule" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  printf 'auth required pam_unix.so\n' >"$root/sess/usr/lib/pam.d/system-local-login"

  mv "$root/etc/pam.d/login" "$root/saved-login"
  ln -s "$root/saved-login" "$root/etc/pam.d/login"
  run_refusal symlink-login "not a regular file" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  rm -f -- "$root/etc/pam.d/login"
  mkdir "$root/etc/pam.d/login"
  run_refusal dir-login "not a regular file" bash "$REPO_ROOT/install.sh" --start-locked --dry-run || return 1
  rmdir "$root/etc/pam.d/login"
  mv "$root/saved-login" "$root/etc/pam.d/login"

  # Live run without a terminal is refused without calling sudo.
  run_refusal no-tty "interactive terminal" bash "$REPO_ROOT/install.sh" --start-locked || return 1

  # --dry-run succeeds without password or sudo, and reports unreadable root-only paths as unknown.
  : >"$root/sudo.log"
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --start-locked --dry-run </dev/null 2>&1)" || { echo "dry-run failed: $out"; return 1; }
  if [[ -s "$root/sudo.log" || "$out" != *"Start locked (dry run"* ||
    "$out" != *"LockOnStart[\$i]=true"* || "$out" != *"LIGHTXDM_START_LOCKED=1"* ||
    -e "$root/run/lightxdm/start-locked" || -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ]]; then
    echo "dry-run mismatch: sudo=[$(cat "$root/sudo.log")] out=[$out]"
    return 1
  fi
  if [[ $EUID -ne 0 ]]; then
    chmod 000 "$root/etc/pam.d/login" "$root/etc/getty@tty1.service.d"
    : >"$root/sudo.log"
    rc=0
    out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --start-locked --dry-run </dev/null 2>&1)" || rc=$?
    chmod 644 "$root/etc/pam.d/login"
    chmod 755 "$root/etc/getty@tty1.service.d"
    if [[ $rc -ne 0 || -s "$root/sudo.log" ||
      "$out" != *"PAM login ($root/etc/pam.d/login): unknown (needs root"* ||
      "$out" != *"TTY1 autologin overrides: unknown (needs root"* ]]; then
      echo "dry-run unreadable failed: rc=$rc sudo=[$(cat "$root/sudo.log")] out=[$out]"
      return 1
    fi
  fi
)
if sl_ref_out="$(sl_refusals_dryrun_case 2>&1)"; then
  pass "install.sh --start-locked refuses every unmet prerequisite without sudo and previews cleanly with --dry-run (including unknown root-only paths)"
else
  fail "install.sh --start-locked refusals/dry-run: $sl_ref_out"
fi
rm -rf "$TMP_DIR/sl_refusals"

# 14b. Wrong password, full happy path (files, modes, step order, password only on stdin), login timeout, lock timeout.
sl_lifecycle_case() (
  local root="$TMP_DIR/sl_lifecycle"
  local -a base_env=()
  local out="" rc=0 secret="s3cr3t!pass"

  # (a) Wrong password: says so, changes nothing, exits 1, secret never appears in logs or pty output.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  : >"$root/audit.log"
  : >"$root/steps.log"
  rc=0
  out="$(sl_run_pty "wrong-pw-999" "" "" env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"Wrong password for testuser"* || "$out" == *"wrong-pw-999"* ||
    -e "$root/run/lightxdm/start-locked" || -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ]] ||
    grep -Fq "wrong-pw-999" "$root/audit.log" || grep -Eq '^(keyctl|systemctl restart)' "$root/steps.log"; then
    echo "wrong password failed: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
    return 1
  fi

  # Somebody logs in on TTY1 while the password prompt stands: that session stays.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  : >"$root/steps.log"
  rc=0
  out="$(sl_run_pty "$secret" "" "" env "${base_env[@]}" SL_MODE=came-in bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"otheruser has logged in on TTY1 in the meantime"* || -e "$root/run/lightxdm/start-locked" ||
    -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ]] ||
    grep -Eq '^(keyctl|systemctl|loginctl terminate)' "$root/steps.log"; then
    echo "login in the meantime failed: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
    return 1
  fi

  # In that time the login gets another owner, or the desktop starts on another console.
  local change="" expect=""
  for change in "new-owner|Machine login owner: UID 4242. Nothing was changed." \
    "elsewhere|The desktop of testuser has started on another console in the meantime; nothing was changed."; do
    expect="${change#*|}" change="${change%%|*}"
    sl_build_env "$root"
    mapfile -d '' -t base_env < <(sl_env_args "$root")
    : >"$root/steps.log"
    rc=0
    out="$(sl_run_pty "$secret" "" "" env "${base_env[@]}" SL_MODE="$change" bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
    if [[ $rc -ne 1 || "$out" != *"$expect"* || -e "$root/run/lightxdm/start-locked" ]] ||
      grep -Eq '^(keyctl|systemctl|loginctl terminate)' "$root/steps.log"; then
      echo "$change in the meantime failed: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
      return 1
    fi
  done

  # (b) Full happy path: exact file contents, permissions, step order, password only on stdin, clean removal.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  cp "$root/etc/pam.d/login" "$root/orig-login"
  : >"$root/audit.log"
  : >"$root/steps.log"
  rc=0
  out="$(sl_run_pty "$secret" "" "" env "${base_env[@]}" SL_MODE=ok bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -ne 0 ]]; then
    echo "happy path failed: rc=$rc out=[$out] steps=[$(cat "$root/steps.log")]"
    return 1
  fi
  if [[ "$out" != *"The desktop of testuser runs on TTY1 and is locked."* ||
    "$out" != *"Unlock it at the screen or with a remote desktop program."* ||
    "$out" == *"$secret"* ]]; then
    echo "happy path output mismatch or secret leaked: out=[$out]"
    return 1
  fi
  if grep -Fq "$secret" "$root/audit.log" || grep -Fq "$secret" "$root/steps.log"; then
    echo "secret appeared in stand-in argv or environment!"
    return 1
  fi
  # Runtime files and key must be gone; /etc/pam.d/login unchanged.
  if [[ -e "$root/run/lightxdm/start-locked" ||
    -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ||
    -e "$root/sl_state/key-active" ]] || ! cmp -s "$root/orig-login" "$root/etc/pam.d/login"; then
    echo "happy path left runtime files or changed login file"
    return 1
  fi
  # Verify exact contents and permissions captured while active.
  local exp_ksl=$'[Daemon]\nLockOnStart[$i]=true'
  local exp_login
  exp_login="$(printf '%s\n' \
    '-auth      [default=ignore] pam_systemd_loadkey.so keyname=lightxdm-start' \
    '-auth      [default=ignore] pam_exec.so quiet type=auth /usr/bin/keyctl purge -s user lightxdm-start' \
    'session    required    pam_exec.so quiet type=open_session /usr/bin/kbd_mode -f -d -C /dev/tty1'; cat "$root/orig-login")"
  local exp_dropin
  exp_dropin="$(cat <<EOF
[Service]
KeyringMode=shared
BindReadOnlyPaths=-$root/run/lightxdm/start-locked/login:$root/etc/pam.d/login
Environment=XDG_CONFIG_DIRS=$root/run/lightxdm/start-locked:/etc/xdg
Environment=LIGHTXDM_START_LOCKED=1
ExecStart=
ExecStart=-/usr/bin/agetty --skip-login --noclear --noissue -o '-p -- testuser' %I \$TERM
EOF
)"
  if [[ "$(cat "$root/snapshot/start-locked/kscreenlockerrc")" != "$exp_ksl" ||
    "$(cat "$root/snapshot/start-locked/login")" != "$exp_login" ||
    "$(cat "$root/snapshot/dropin.conf")" != "$exp_dropin" ||
    "$(cat "$root/snapshot/mode-run-parent")" != 755 ||
    "$(cat "$root/snapshot/mode-run-dir")" != 755 ||
    "$(cat "$root/snapshot/mode-dropin-dir")" != 755 ||
    "$(cat "$root/snapshot/mode-kscreenlockerrc")" != 644 ||
    "$(cat "$root/snapshot/mode-login")" != 644 ||
    "$(cat "$root/snapshot/mode-dropin")" != 644 ]]; then
    echo "snapshot mismatch: modes=$(cat "$root/snapshot"/mode-*) dropin=[$(cat "$root/snapshot/dropin.conf")]"
    return 1
  fi
  # Verify exact order of steps and no session termination or second getty restart.
  local steps=""
  steps="$(cat "$root/steps.log")"
  if [[ "$steps" != *"sudo -v"*"unix_chkpwd testuser nonull"*"keyctl padd user lightxdm-start @u"*"keyctl timeout 4242 20"*"systemctl daemon-reload"*"systemctl restart getty@tty1"*"busctl NameHasOwner org.kde.plasmashell"*"busctl ScreenSaver GetActive"*"keyctl purge -s user lightxdm-start"*"systemctl daemon-reload"* ]] ||
    [[ "$(grep -Fxc 'systemctl restart getty@tty1' "$root/steps.log")" -ne 1 ]] ||
    grep -Fq -e 'loginctl terminate-session' -e 'login copy was gone' -e 'owner lock was free' "$root/steps.log"; then
    echo "happy path step order mismatch: steps=[$steps]"
    return 1
  fi

  # (c) No login within timeout: cleans up, purges key, reloads systemd, restarts getty@tty1, says nothing runs.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  : >"$root/steps.log"
  rc=0
  out="$(sl_run_pty "$secret" "" "" env "${base_env[@]}" SL_MODE=no-login bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"nothing runs"* ||
    -e "$root/run/lightxdm/start-locked" || -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ||
    -e "$root/sl_state/key-active" ||
    "$(grep -Fxc 'systemctl restart getty@tty1' "$root/steps.log")" -ne 2 ||
    "$(grep -Fxc 'systemctl daemon-reload' "$root/steps.log")" -ne 2 ]]; then
    echo "no-login timeout failed: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
    return 1
  fi

  # A desktop that did not see LockOnStart gets locked on request, before its panel is looked for.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  : >"$root/steps.log"
  rc=0
  out="$(sl_run_pty "$secret" "" "" env "${base_env[@]}" SL_MODE=own-config bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"runs on TTY1 and is locked."* ||
    "$(cat "$root/steps.log")" != *"restart getty@tty1"*"ScreenSaver Lock"*"NameHasOwner org.kde.plasmashell"* ||
    "$(grep -Fxc 'busctl ScreenSaver Lock' "$root/steps.log")" -ne 1 ]] ||
    grep -Fq 'loginctl terminate-session' "$root/steps.log"; then
    echo "lock on request failed: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
    return 1
  fi

  # (d) Desktop runs but does not report lock within timeout: terminates session, cleans up, restarts getty@tty1.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  : >"$root/steps.log"
  rc=0
  out="$(sl_run_pty "$secret" "" "" env "${base_env[@]}" SL_MODE=no-lock bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -ne 1 || "$out" != *"did not say within"*"that it is locked"* ||
    -e "$root/run/lightxdm/start-locked" || -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ||
    -e "$root/sl_state/key-active" ||
    "$(grep -Fxc 'loginctl terminate-session 42' "$root/steps.log")" -ne 1 ||
    "$(grep -Fxc 'busctl StopUnit graphical-session.target' "$root/steps.log")" -ne 1 ||
    "$(grep -Fxc 'systemctl restart getty@tty1' "$root/steps.log")" -ne 2 ]]; then
    echo "no-lock timeout failed: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
    return 1
  fi
)
if sl_lc_out="$(sl_lifecycle_case 2>&1)"; then
  pass "install.sh --start-locked verifies wrong password, exact files/modes/step order/stdin-only secret on success, and cleans up on login/lock timeouts"
else
  fail "install.sh --start-locked lifecycle: $sl_lc_out"
fi
rm -rf "$TMP_DIR/sl_lifecycle"

# 14c. SIGHUP and SIGTERM in every phase + recovery after a killed run + --doctor leftover warning.
sl_signals_and_recovery_case() (
  local root="$TMP_DIR/sl_signals"
  local -a base_env=()
  local out="" rc=0 sig="" phase="" mode="" secret="s3cr3t!pass"

  for sig in SIGHUP SIGTERM; do
    for phase in restart wait-login wait-lock; do
      sl_build_env "$root"
      mapfile -d '' -t base_env < <(sl_env_args "$root")
      : >"$root/steps.log"
      mode="no-login"
      [[ "$phase" != wait-lock ]] || mode="sig-wait-lock"
      rc=0
      out="$(sl_run_pty "$secret" "$sig" "$root/sl_state/phase-ready" env "${base_env[@]}" SL_MODE="$mode" SL_SIGNAL_PHASE="$phase" \
        START_LOCKED_LOGIN_TIMEOUT=10 START_LOCKED_LOCK_TIMEOUT=10 \
        bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
      if [[ $rc -eq 0 ||
        -e "$root/run/lightxdm/start-locked" ||
        -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ||
        -e "$root/sl_state/key-active" ||
        "$(grep -Fxc 'systemctl daemon-reload' "$root/steps.log")" -lt 2 ||
        "$(grep -Fxc 'systemctl restart getty@tty1' "$root/steps.log")" -lt 2 ]]; then
        echo "$sig/$phase cleanup failed: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
        return 1
      fi
      if [[ "$phase" == wait-lock ]] && ! grep -Fxq 'loginctl terminate-session 42' "$root/steps.log"; then
        echo "$sig/$phase did not terminate unlocked session 42: steps=[$(cat "$root/steps.log")]"
        return 1
      fi
    done
  done

  # A signal while the password goes into the keyring: it does not stay there, and TTY1 was not touched.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  : >"$root/steps.log"
  rc=0
  out="$(sl_run_pty "$secret" SIGHUP "$root/sl_state/phase-ready" env "${base_env[@]}" SL_SIGNAL_PHASE=key \
    bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -eq 0 || ! -e "$root/sl_state/phase-ready" || -e "$root/sl_state/key-active" ||
    -e "$root/run/lightxdm/start-locked" ||
    -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ]] ||
    grep -Fq 'systemctl restart' "$root/steps.log"; then
    echo "SIGHUP/key: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
    return 1
  fi

  # The connection is gone, and the message about the failed start brings SIGHUP just as the EXIT trap begins.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  : >"$root/steps.log"
  cat >"$root/hup-in-exit-trap" <<'EOF'
if [[ "${BASH_EXECUTION_STRING:-}" == *start_locked_root* ]]; then
  set -T
  trap '[[ "${FUNCNAME[0]:-}" != _sl_finish || -n "${sent:-}" ]] || { sent=1; kill -HUP $$; }' DEBUG
fi
EOF
  rc=0
  out="$(sl_run_pty "$secret" "" "" env "${base_env[@]}" SL_MODE=no-login START_LOCKED_LOGIN_TIMEOUT=1 BASH_ENV="$root/hup-in-exit-trap" \
    bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -ne 129 || -e "$root/sl_state/key-active" || -e "$root/run/lightxdm/start-locked" ||
    -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ||
    "$(grep -Fxc 'systemctl restart getty@tty1' "$root/steps.log")" -ne 2 ]]; then
    echo "SIGHUP/exit trap: rc=$rc steps=[$(cat "$root/steps.log")] out=[$out]"
    return 1
  fi

  # Stale files from a killed run: --doctor warns only when drop-in exists and is unlocked; second run cleans up.
  sl_build_env "$root"
  mapfile -d '' -t base_env < <(sl_env_args "$root")
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || true
  if [[ "$out" == *"Start locked"* ]]; then
    echo "doctor emitted Start locked without drop-in: $out"
    return 1
  fi
  mkdir -p "$root/run/lightxdm/start-locked" "$root/run/systemd/system/getty@tty1.service.d"
  printf '[Service]\n# stale\n' >"$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf"
  printf 'stale\n' >"$root/run/lightxdm/start-locked/kscreenlockerrc"
  # Unlocked leftover -> doctor warns with one line.
  out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || true
  if [[ "$(grep -c 'Start locked' <<<"$out")" -ne 1 || "$out" != *"zz-lightxdm-start-locked.conf"* ||
    "$out" != *"systemctl daemon-reload"* ]]; then
    echo "doctor missed leftover drop-in: $out"
    return 1
  fi
  # Held lock (active run) -> doctor stays quiet.
  (
    exec {fd}<"$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf"
    flock -xn "$fd"
    out="$(env "${base_env[@]}" bash "$REPO_ROOT/install.sh" --doctor 2>&1)" || true
    [[ "$out" != *"Start locked"* ]] || { echo "doctor warned while lock held: $out"; exit 1; }
  ) || return 1
  # Second run after a killed run succeeds and removes everything cleanly.
  : >"$root/steps.log"
  rc=0
  out="$(sl_run_pty "$secret" "" "" env "${base_env[@]}" SL_MODE=ok bash "$REPO_ROOT/install.sh" --start-locked 2>&1)" || rc=$?
  if [[ $rc -ne 0 || "$out" != *"The desktop of testuser runs on TTY1 and is locked."* ||
    -e "$root/run/lightxdm/start-locked" ||
    -e "$root/run/systemd/system/getty@tty1.service.d/zz-lightxdm-start-locked.conf" ]]; then
    echo "second run after killed run failed: rc=$rc out=[$out]"
    return 1
  fi
)
if sl_sig_out="$(sl_signals_and_recovery_case 2>&1)"; then
  pass "install.sh --start-locked cleans up on SIGHUP/SIGTERM in every phase, recovers after a killed run, and --doctor warns only on an unlocked leftover drop-in"
else
  fail "install.sh --start-locked signals/recovery: $sl_sig_out"
fi
rm -rf "$TMP_DIR/sl_signals"
