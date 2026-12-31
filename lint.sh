#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# lint.sh: Run ShellCheck on all project shell scripts
set -e

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

scripts=(
  install.sh
  lib/common.sh
  lib/x11-startup.sh
  lib/status.sh
  lib/doctor.sh
  lib/repair.sh
  lib/shell-hooks.sh
  lib/gpg.sh
  lib/sessions.sh
  lib/login-programs.sh
  lib/checks.sh
  lib/preflight.sh
  lib/guided.sh
  lib/login-mode.sh
  lib/desktops.sh
  lib/paths.sh
  lib/display-managers.sh
  lib/owner.sh
  lib/verify-session.sh
  lib/pam.sh
  lib/choices.sh
  lib/package-changes.sh
  lib/dotfiles.sh
  lib/uninstall-home.sh
  lib/uninstall-pam.sh
  lib/uninstall-display-managers.sh
  lib/uninstall-preview.sh
  lib/tty1-login.sh
  lib/package-update.sh
  lib/login-check.sh
  lib/disk-initramfs.sh
  lib/disk-password.sh
  lib/start-locked.sh
  lib/start-guard.sh
  enable-autologin.sh
  uninstall.sh
  bin/lightxdm-install
  bin/lightxdm-update
  bin/lightxdm-uninstall
  bin/lightxdm-autologin
  completions/bash/lightxdm-install
  completions/bash/lightxdm-update
  completions/bash/lightxdm-uninstall
  completions/bash/lightxdm-autologin
  lint.sh
  tests/run.sh
  tests/fixtures.sh
  tests/cases/pam.sh
  tests/cases/uninstall.sh
  tests/cases/install-options.sh
  tests/cases/options-rollback.sh
  tests/cases/rollback-guards.sh
  tests/cases/sessions.sh
  tests/cases/templates-and-keyring.sh
  tests/cases/verify-session.sh
  tests/cases/packages.sh
  tests/cases/update-and-pam-only.sh
  tests/cases/state-and-owner.sh
  tests/cases/cli.sh
  tests/cases/status-and-previews.sh
  tests/cases/completions.sh
  tests/cases/preflight.sh
  tests/cases/diagnostics.sh
  tests/cases/diagnostics-paths.sh
  tests/cases/diagnostics-cases.sh
  tests/cases/json-contracts.sh
  tests/cases/home-files.sh
  tests/cases/login.sh
  tests/cases/start-guard.sh
  tests/cases/disk-initramfs.sh
  tests/render-xinitrc.sh
  tests/docker-arch.sh
  tests/gpg-isolation-check.sh
  tests/qemu-arch.sh
  tests/qemu/build-image.sh
  tests/template-history.sh
  pam/login-pacnew-note.sh
  initcpio/hooks/lightxdm
  initcpio/install/lightxdm
  dotfiles/.bash_profile
  dotfiles/.gpg-agent-gnome
  dotfiles/.wayland-session-budgie
  dotfiles/.wayland-session-gnome
  dotfiles/.wayland-session-plasma
  dotfiles/.xinitrc-cinnamon
  dotfiles/.xinitrc-i3
  dotfiles/.xinitrc-lxde
  dotfiles/.xinitrc-lxqt
  dotfiles/.xinitrc-mate
  dotfiles/.xinitrc-xfce
)

# Check the ~70,000 lines of behavior tests one file at a time; the largest (tests/cases/home-files.sh) is ~6,400 lines.
# Files run one after another. Every case file peaks at 0.25-4.3 GB, under the 6 GB per-file budget in
# docs/development.md. ShellCheck's peak also moves with the checkout path (the unsplit cli.sh once reached 14.9 GB in
# another checkout), so run lint.sh under a memory cap (docs/development.md) and never run several at once.
for script in "${scripts[@]}"; do
  if [ -f "$SCRIPT_DIR/$script" ]; then
    echo "Checking $script..."
    opts=()
    case "$script" in
      # Follow the sourced lib/ modules and report their warnings in this joint run.
      install.sh | uninstall.sh | enable-autologin.sh | tests/render-xinitrc.sh) opts=(-x -a) ;;
    esac
    shellcheck "${opts[@]}" "$SCRIPT_DIR/$script"
  else
    echo "Error: $SCRIPT_DIR/$script not found." >&2
    exit 1
  fi
  echo
done

echo "ShellCheck completed for all scripts."

if command -v git >/dev/null 2>&1 && [[ -e "$SCRIPT_DIR/.git" ]] && git -C "$SCRIPT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  missing_scripts=()
  while IFS= read -r -d '' tracked_file; do
    [[ -z "$tracked_file" || "$tracked_file" == *.desktop ]] && continue
    listed=0
    for script in "${scripts[@]}"; do
      if [[ "$script" == "$tracked_file" ]]; then
        listed=1
        break
      fi
    done
    if [[ "$listed" -eq 0 ]]; then
      missing_scripts+=("$tracked_file")
    fi
  done < <(git -C "$SCRIPT_DIR" ls-files -z -- '*.sh' 'dotfiles/.*' 'bin/*' 'completions/bash/*' 'initcpio/hooks/*' 'initcpio/install/*')
  if [[ ${#missing_scripts[@]} -gt 0 ]]; then
    echo "Error: lint.sh scripts=() misses tracked shell/dotfile files: ${missing_scripts[*]}" >&2
    exit 1
  fi
  echo "Tracked shell script and template list is complete."
else
  echo "Skipping git tracked-script completeness check (not a git checkout)."
fi

zsh_completions=()
if [[ -d "$SCRIPT_DIR/completions/zsh" ]]; then
  while IFS= read -r -d '' zsh_file; do
    zsh_completions+=("$zsh_file")
  done < <(find "$SCRIPT_DIR/completions/zsh" -type f -print0 | LC_ALL=C sort -z)
fi

if [[ ${#zsh_completions[@]} -gt 0 ]]; then
  if command -v zsh >/dev/null 2>&1; then
    for zsh_file in "${zsh_completions[@]}"; do
      echo "Checking ${zsh_file#"$SCRIPT_DIR"/}..."
      zsh -n "$zsh_file"
    done
    echo "Zsh syntax check completed for ${#zsh_completions[@]} file(s)."
  else
    echo "Skipping zsh completion syntax check (zsh not installed)."
  fi
fi

fish_completions=()
if [[ -d "$SCRIPT_DIR/completions/fish" ]]; then
  while IFS= read -r -d '' fish_file; do
    fish_completions+=("$fish_file")
  done < <(find "$SCRIPT_DIR/completions/fish" -type f -name '*.fish' -print0 | LC_ALL=C sort -z)
fi

if [[ ${#fish_completions[@]} -gt 0 ]]; then
  if command -v fish >/dev/null 2>&1; then
    for fish_file in "${fish_completions[@]}"; do
      echo "Checking ${fish_file#"$SCRIPT_DIR"/}..."
      fish --no-execute "$fish_file"
    done
    echo "Fish syntax check completed for ${#fish_completions[@]} file(s)."
  else
    echo "Skipping fish completion syntax check (fish not installed)."
  fi
fi

bash "$SCRIPT_DIR/tests/template-history.sh" --check

py_files=()
if [[ -d "$SCRIPT_DIR/tests" ]]; then
  while IFS= read -r -d '' py_file; do
    py_files+=("$py_file")
  done < <(find "$SCRIPT_DIR/tests" \( -name '.git' -o -name '.qb' -o -name '.planwright' \) -prune -o -type f -name '*.py' -print0 | LC_ALL=C sort -z)
fi

if [[ ${#py_files[@]} -gt 0 ]]; then
  if ! command -v python3 >/dev/null 2>&1; then
    echo "Error: python3 not found for Python static checks." >&2
    exit 1
  fi
  py_compile_dir="$(mktemp -d)"
  trap 'rm -rf -- "$py_compile_dir"' EXIT
  PYTHONDONTWRITEBYTECODE=1 python3 -B - "$py_compile_dir" "$SCRIPT_DIR" "${py_files[@]}" <<'PY'
import os
import py_compile
import sys

compile_dir = sys.argv[1]
repo_root = sys.argv[2]
for idx, path in enumerate(sys.argv[3:]):
    rel_path = os.path.relpath(path, repo_root)
    print(f"Checking {rel_path}...")
    try:
        cfile = os.path.join(compile_dir, f"mod_{idx}.pyc")
        py_compile.compile(path, cfile=cfile, doraise=True)
    except (OSError, SyntaxError, ValueError, py_compile.PyCompileError) as exc:
        print(f"Error checking {rel_path}: {exc}", file=sys.stderr)
        sys.exit(1)
PY
  rm -rf -- "$py_compile_dir"
  trap - EXIT
  echo "Python bytecode check completed for ${#py_files[@]} file(s)."
fi

PYTHONDONTWRITEBYTECODE=1 python3 -B "$SCRIPT_DIR/tests/check_repo_integrity.py"
