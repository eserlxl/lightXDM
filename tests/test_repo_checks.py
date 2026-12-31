#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
"""Unit tests for tests/check_repo_integrity.py."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

TESTS_DIR = Path(__file__).resolve().parent
REPO_ROOT = TESTS_DIR.parent
CHECK_SCRIPT = TESTS_DIR / "check_repo_integrity.py"

FROZEN_POLKIT_SHA256 = "5f0b2207f050dd9f56f748c54cb2956abbc894f5bb85aecc47cdbee230316b2a"

VALID_COMMON_SH = f"""\
#!/usr/bin/env bash
LIGHTXDM_OLD_POLKIT_HASHES=(
  {FROZEN_POLKIT_SHA256}
)
"""

BASE_YAML = """\
package:
  name: lightxdm
  source: release
  keep: [README.md, docs/, dotfiles/]
  post_package:
    - 'install -Dm644 -t "$pkgdir/usr/share/$pkgname" install.sh uninstall.sh enable-autologin.sh'
    - 'install -Dm644 -t "${pkgdir}/usr/share/doc/$pkgname" README.md LICENSE'

executables:
  source: bin
  destination: usr/bin

dotfiles:
  source: dotfiles
  destination: usr/share/$pkgname/dotfiles

pam:
  source: pam
  destination: usr/share/$pkgname/pam

initcpio:
  source: initcpio
  destination: usr/share/$pkgname/initcpio

lib:
  source: lib
  destination: usr/share/$pkgname/lib

alpm:
  source: alpm
  destination: usr/share/libalpm/hooks

docs:
  source: docs
  destination: usr/share/doc/$pkgname/docs
"""

CONDITIONAL_YAML_BLOCKS = {
    "man": "\nman:\n  source: man\n  destination: usr/share/man/man1\n",
    "completions/bash": (
        "\ncompletions_bash:\n  source: completions/bash\n"
        "  destination: usr/share/bash-completion/completions\n"
    ),
    "completions/zsh": (
        "\ncompletions_zsh:\n  source: completions/zsh\n"
        "  destination: usr/share/zsh/site-functions\n"
    ),
    "completions/fish": (
        "\ncompletions_fish:\n  source: completions/fish\n"
        "  destination: usr/share/fish/vendor_completions.d\n"
    ),
}

VALID_ALPM_HOOK = """\
# lightXDM test fixture ALPM hook
[Trigger]
Operation = Upgrade
Type = Path
Target = etc/pam.d/login

[Action]
Description = Checking for /etc/pam.d/login.pacnew (lightXDM)...
When = PostTransaction
Exec = /usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh
"""

VALID_UPDATE_HOOK = """\
[Trigger]
Operation = Install
Operation = Upgrade
Type = Package
Target = lightxdm

[Action]
Description = Checking the login files of lightXDM...
When = PostTransaction
Exec = /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/bin /usr/bin/bash /usr/share/lightxdm/lib/package-update.sh
"""

VALID_LOGIN_CHECK_HOOK = """\
[Trigger]
Operation = Install
Operation = Upgrade
Operation = Remove
Type = Path
Target = usr/lib/security/*
Target = usr/lib/lib*.so.*
Target = usr/lib/pam.d/*
Target = etc/pam.d/*
Target = etc/shells
Target = usr/bin/?*
Target = !usr/bin/lightxdm-*
Target = usr/lib/Xorg
Target = usr/share/wayland-sessions/*
Target = usr/share/xsessions/*

[Action]
When = PostTransaction
NeedsTargets
Exec = /usr/bin/env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/bin /usr/bin/bash /usr/share/lightxdm/lib/login-check.sh
"""

# The fixture docs/ tree; every fixture docs/development.md lists it.
FIXTURE_DOCS_TREE = """\
├── docs/
│   ├── cli-reference.md
│   ├── features.md
│   ├── installation.md
│   └── development.md
"""

# The function tables of the fixture's install.sh and uninstall.sh, which check_module_docs compares by name.
FIXTURE_SCRIPT_TABLES = """
#### Functions in `install.sh`

| Function | Reason |
| --- | --- |
| `run_install_mode` / `usage` | None |
| `run_login_mode` | None |
| `set_machine_owner` | None |
| `run_preflight_checks` | None |
| `run_guided_wizard` | None |
| `install_main` | None |

#### Functions in `uninstall.sh`
"""
VALID_MODULE_DOCS = (
    """\
# Development

## Project Structure
```
lightXDM/
├── lib/                     # modules sourced beside the scripts (common.sh, status.sh), tty1-login.sh, package-update.sh and login-check.sh
"""
    + FIXTURE_DOCS_TREE
    + """\
```

- **Lint entries:** `lib/tty1-login.sh`, `lib/package-update.sh`, `lib/login-check.sh`, `lib/common.sh` and `lib/status.sh` are listed
  in `scripts=()` in `lint.sh`; `lint.sh` checks each `lib/*.sh` standalone.

### `lib/common.sh` (shared helpers)

### `lib/status.sh` (extracted: installer status inspection)
"""
    + FIXTURE_SCRIPT_TABLES
)
# The fixture install_main holding its check_root_rules_doc anchor; tests with their own install_main drop it.
FIXTURE_INSTALL_MAIN = """\
install_main() {
  if [[ $sudo_ready -ne 1 && ( $shared_login -eq 1 || $EUID -eq 0 ) ]]; then
    check_root
  fi
}
"""
# The install.sh lines check_install_option_docs, check_cross_doc_option_lists and check_root_rules_doc read,
# and the docs bullets that match them.
INSTALL_SH_OPTION_LINES = (
    """\
run_install_mode() {
  if ! only_options_seen --update --dry-run; then
    return 1
  fi
  if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then
    log "Do not run --recover as root or with sudo; run it as the user who logs in."
  fi
  if [[ -n "$dotfile_updates" && $EUID -eq 0 && $dry_run -eq 0 && "$dotfile_updates" != diff ]]; then
    log "Do not run --dotfile-updates $dotfile_updates as root or with sudo; run it as the user who logs in."
  fi
  if [[ $dry_run -eq 0 && ( $EUID -eq 0 || $shared_login -eq 1 ) ]]; then
    check_root || exit $?
  fi
  if [[ $EUID -eq 0 ]]; then
    log "Do not run --session-log as root or with sudo; run it as the user who logs in."
  fi
  if ! only_options_seen --pam-only --de --dry-run; then
    refuse_options "--pam-only changes only $LOGIN_FILE and cannot be combined with --autologin or --install-session."
  fi
  log "--set-owner takes only the account name and optional --dry-run."
  log "--guided takes only optional --dry-run."
  if [[ $argument_count -ne $((1 + json_output + sync_env + dry_run)) ]]; then
    return 1
  elif [[ -n "$install_session" ]]; then
    return 0
  fi
}
usage() {
  cat <<'EOF'
  --install-session <path> validate a custom .desktop entry and run the custom install
                    (optional --de <custom-id>, --wayland)
  --guided          first-run wizard: runs --preflight, offers --uwsm, --setup-gpg and --gpg-ssh,
                    and prints a --dry-run preview
EOF
}
run_login_mode() {
  if [[ $preview -eq 0 ]]; then
    check_root || return $?
  fi
}
set_machine_owner() {
  if [[ $EUID -ne 0 ]]; then
    return 1
  fi
}
run_preflight_checks() {
  if [[ $EUID -eq 0 ]]; then
    diag_record_check "$json_mode" "User/sudo" "fail" "running as root"
  fi
}
run_guided_wizard() {
  if ! run_preflight_checks; then
    return 1
  fi
}
"""
    + FIXTURE_INSTALL_MAIN
)
VALID_CLI_DOC = """\
# CLI Reference

- `--guided` (optional `--dry-run`): run `--preflight` and ask before applying changes
  - It offers `--uwsm`, `--setup-shell`, `--setup-gpg` and `--gpg-ssh`.
- `--dry-run` (with `--de <id>`): preview the install
  - Standalone `--dry-run` requires `--de` (or pair `--dry-run` with `--set-owner`, `--guided`, \
`--install-session`, `--update`, `--pam-only`, or `--verify-session --sync-env`).
- `--pam-only` (optional `--de <id>`): add only the login lines
  - `--pam-only` cannot be combined with `--autologin` or `--install-session`.
  - Without `--de` it uses the saved desktop.
- `--install-session <path>` (optional `--de <custom-id>`, `--wayland`): install a custom session

## Root and user rules

Run as root, the script exits with an error (only `--set-owner <user>` requires root, while \
`--set-owner <user> --dry-run`, `--help`, `--status`, `--list-sessions`, `--list-packages`, `--shell-snippet`, \
`--update --dry-run`, `--pam-only --dry-run`, `--recover --dry-run`, `--login-mode <...> --dry-run`, \
`--dotfile-updates diff`, `--dotfile-updates <...> --dry-run`, `--install-session <path> --dry-run` and \
`--dry-run` work without the root check; `--session-log` refuses root; `--preflight` and `--doctor` must be run \
as your regular user; `--guided` and `--guided --dry-run` stop at the preflight `User/sudo` blocker; also run \
`--status`, `--update`, `--pam-only`, `--recover`, `--login-mode`, `--dotfile-updates`, `--install-session` and `--dry-run` \
as your regular user).
"""
VALID_FEATURES_DOC = """\
# Features

- **First-Run Wizard (`--guided`):** Runs `--preflight`, offers `--uwsm`, `--setup-shell`, `--setup-gpg` and \
`--gpg-ssh`, and prints a `--dry-run` preview.
"""
# The fixture doc for tests that add docs/guide.md, so its docs/ tree stays complete.
MODULE_DOCS_WITH_GUIDE = VALID_MODULE_DOCS.replace(
    "│   └── development.md\n", "│   ├── development.md\n│   └── guide.md\n"
)


def _create_valid_fixture(root: Path) -> None:
    """Populate a minimal valid repository tree under root."""
    for rel_dir in ("aur", "bin", "dotfiles", "pam", "initcpio", "lib", "alpm", "docs", "polkit", "tests"):
        (root / rel_dir).mkdir(parents=True, exist_ok=True)

    for launcher in ("lightxdm-install", "lightxdm-update", "lightxdm-uninstall", "lightxdm-autologin"):
        shutil.copyfile(REPO_ROOT / "bin" / launcher, root / "bin" / launcher)
    (root / "aur" / "aurgen.install.yaml").write_text(BASE_YAML, encoding="utf-8")
    (root / "lib" / "common.sh").write_text(VALID_COMMON_SH, encoding="utf-8")
    (root / "lib" / "status.sh").write_text("#!/usr/bin/env bash\n", encoding="utf-8")
    (root / "lib" / "tty1-login.sh").touch()
    (root / "lib" / "package-update.sh").touch()
    (root / "lib" / "login-check.sh").touch()
    (root / "install.sh").write_text(
        '#!/usr/bin/env bash\n'
        '. "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"\n'
        '. "$(dirname "${BASH_SOURCE[0]}")/lib/status.sh"\n' + INSTALL_SH_OPTION_LINES,
        encoding="utf-8",
    )
    (root / "docs" / "installation.md").write_text("# Installation\n", encoding="utf-8")
    (root / "docs" / "cli-reference.md").write_text(VALID_CLI_DOC, encoding="utf-8")
    (root / "docs" / "features.md").write_text(VALID_FEATURES_DOC, encoding="utf-8")
    (root / "enable-autologin.sh").write_text(
        '#!/usr/bin/env bash\n'
        'SCRIPT_DIR="$(CDPATH=\'\' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"\n'
        '. "$SCRIPT_DIR/lib/common.sh"\n',
        encoding="utf-8",
    )
    (root / "README.md").write_text("# lightXDM\n", encoding="utf-8")
    (root / "docs" / "development.md").write_text(VALID_MODULE_DOCS, encoding="utf-8")
    (root / "uninstall.sh").write_text(
        '#!/usr/bin/env bash\n'
        '. "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"\n',
        encoding="utf-8",
    )
    (root / "pam" / "login-pacnew-note.sh").write_text("#!/usr/bin/env sh\n", encoding="utf-8")
    (root / "alpm" / "lightxdm-login-pacnew.hook").write_text(VALID_ALPM_HOOK, encoding="utf-8")
    (root / "alpm" / "zzz-lightxdm-update.hook").write_text(VALID_UPDATE_HOOK, encoding="utf-8")
    (root / "alpm" / "zzzz-lightxdm-login-check.hook").write_text(VALID_LOGIN_CHECK_HOOK, encoding="utf-8")

    shutil.copyfile(REPO_ROOT / "polkit" / "49-nopasswd.rules", root / "polkit" / "49-nopasswd.rules")
    shutil.copyfile(REPO_ROOT / "LICENSE", root / "LICENSE")

    (root / "lint.sh").write_text(
        '#!/usr/bin/env bash\nPYTHONDONTWRITEBYTECODE=1 python3 -B "$SCRIPT_DIR/tests/check_repo_integrity.py"\n',
        encoding="utf-8",
    )
    (root / "tests" / "qemu-arch.sh").write_text(
        '#!/usr/bin/env bash\nPYTHONDONTWRITEBYTECODE=1 python3 -B "$REPO_ROOT/tests/qemu/vmtest.py"\n',
        encoding="utf-8",
    )
    (root / "tests" / "run.sh").write_text(
        "#!/usr/bin/env bash\n"
        "cat >\"$tmp/python3\" <<'EOF'\n"
        "#!/usr/bin/env bash\n"
        "exit 1\n"
        "EOF\n"
        "python3 - <<'PY'\n"
        "print('tests/foo.py')\n"
        "PY\n"
        "python3 -c 'print(123)'\n"
        "py_vm_output=\"$(PYTHONDONTWRITEBYTECODE=1 python3 -B -m unittest discover -s \"$REPO_ROOT/tests\" -p \"test_*.py\" 2>&1)\"\n",
        encoding="utf-8",
    )


def _write_lib_module(root: Path, name: str) -> None:
    """Create lib/<name> and list it in each module list of the fixture's docs/development.md."""
    (root / "lib" / name).write_text("#!/usr/bin/env bash\n", encoding="utf-8")
    doc = root / "docs" / "development.md"
    text = doc.read_text(encoding="utf-8")
    text = text.replace("(common.sh, ", f"(common.sh, {name}, ", 1)
    text = text.replace("- **Lint entries:** ", f"- **Lint entries:** `lib/{name}`, ", 1)
    doc.write_text(f"{text}\n### `lib/{name}`\n", encoding="utf-8")


def _fixture_env(root: Path) -> dict[str, str]:
    return {
        "HOME": str(root),
        "PATH": os.environ["PATH"],
        "GIT_CONFIG_NOSYSTEM": "1",
        "PYTHONDONTWRITEBYTECODE": "1",
    }


def _init_fixture_git(root: Path) -> None:
    for args in (
        ("init", "--quiet"),
        ("config", "user.name", "Test"),
        ("config", "user.email", "test@example.com"),
        ("add", "--intent-to-add", "--", "."),
    ):
        subprocess.run(["git", *args], cwd=root, env=_fixture_env(root), check=True)


def _run_integrity(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, "-B", str(CHECK_SCRIPT), "--root", str(root)],
        env=_fixture_env(root),
        capture_output=True,
        text=True,
        check=False,
    )


class RepoIntegrityTests(unittest.TestCase):
    def test_valid_fixture_passes_without_optional_dirs(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            proc = _run_integrity(root)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("Repository integrity checks passed.", proc.stdout)
            pycache_dirs = [p for p in root.rglob("__pycache__")]
            self.assertEqual(pycache_dirs, [])

    def test_missing_aurgen_source_directory_fails(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            shutil.rmtree(root / "docs")
            proc = _run_integrity(root)
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("source directory missing: docs", proc.stderr)

    def test_missing_post_package_target_fails(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            (root / "enable-autologin.sh").unlink()
            proc = _run_integrity(root)
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("enable-autologin.sh", proc.stderr)

    def test_missing_checked_file_is_named(self):
        cross_doc = "{} is missing, so its --install-session and --guided option lists cannot be checked"
        root_rules = "{} is missing, so the Root and user rules cannot be checked"
        cases = {
            "aur/aurgen.install.yaml": ("Missing packaging manifest: {}",),
            "alpm/lightxdm-login-pacnew.hook": ("Missing ALPM hook: {}",),
            "alpm/zzz-lightxdm-update.hook": ("Missing ALPM hook: {}",),
            "alpm/zzzz-lightxdm-login-check.hook": ("Missing ALPM hook: {}",),
            "lib/login-check.sh": (
                "alpm/zzzz-lightxdm-login-check.hook Exec = target '/usr/share/lightxdm/lib/login-check.sh' "
                "missing on disk at '{}'",
            ),
            "lib/package-update.sh": (
                "alpm/zzz-lightxdm-update.hook Exec = target '/usr/share/lightxdm/lib/package-update.sh' "
                "missing on disk at '{}'",
            ),
            "polkit/49-nopasswd.rules": ("Missing frozen file: {}",),
            "LICENSE": ("Missing frozen file: {}",),
            "lib/common.sh": ("Missing {} for LIGHTXDM_OLD_POLKIT_HASHES verification",),
            "lint.sh": ("Missing shell runner for Python -B check: {}",),
            "install.sh": ("{} is missing", cross_doc, root_rules),
            "docs/cli-reference.md": ("{} is missing", cross_doc, root_rules),
            "docs/features.md": (cross_doc,),
        }
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            for rel, messages in cases.items():
                with self.subTest(missing=rel):
                    content = (root / rel).read_bytes()
                    (root / rel).unlink()
                    proc = _run_integrity(root)
                    (root / rel).write_bytes(content)
                    self.assertEqual(proc.returncode, 1, proc.stderr)
                    # Whole lines: one message is the start of another.
                    for message in messages:
                        self.assertIn(f"Error: {message.format(rel)}", proc.stderr.splitlines())

    @unittest.skipUnless(shutil.which("git"), "git required for checkout fixture")
    def test_failing_git_is_reported_by_each_check_that_lists_files(self):
        with tempfile.TemporaryDirectory() as tmpdir, tempfile.TemporaryDirectory() as stub_dir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            _init_fixture_git(root)
            stub = Path(stub_dir) / "git"
            stub.write_text("#!/bin/sh\nexit 1\n", encoding="utf-8")
            stub.chmod(0o755)
            with mock.patch.dict(os.environ, {"PATH": f"{stub_dir}{os.pathsep}{os.environ['PATH']}"}):
                proc = _run_integrity(root)
            self.assertEqual(proc.returncode, 1, proc.stderr)
            for label in (
                "package source files",
                "lib modules",
                "docs",
                "lib/*.sh for the Root and user rules",
                "tracked files",
            ):
                with self.subTest(label=label):
                    self.assertIn(f"Error: Cannot list {label}: ", proc.stderr)

    def test_broken_manifest_entries_fail(self):
        manifest = "aur/aurgen.install.yaml"
        lib_section = "lib:\n  source: lib\n  destination: usr/share/$pkgname/lib\n"
        self._assert_install_option_cases(
            {
                f"{manifest} section 'lib' has invalid source path: '../lib'": (
                    manifest,
                    "  source: lib\n",
                    "  source: ../lib\n",
                ),
                f"{manifest} section 'executables' has empty destination": (
                    manifest,
                    "  destination: usr/bin\n",
                    "  destination: /\n",
                ),
                f"{manifest} has duplicate copy source: lib": (
                    manifest,
                    lib_section,
                    f"{lib_section}\nsecond_{lib_section}",
                ),
                f"{manifest} section 'lib' exclude is not a list: 'notes.txt'": (
                    manifest,
                    lib_section,
                    f"{lib_section}  exclude: notes.txt\n",
                ),
                f"{manifest} package.post_package missing target: enable-autologin.sh": (
                    manifest,
                    " enable-autologin.sh'",
                    "'",
                ),
                f"{manifest} package.post_package missing target: LICENSE": (manifest, " LICENSE'", "'"),
                f"{manifest} package.post_package target outside $pkgdir: /usr/share/$pkgname": (
                    manifest, '"$pkgdir/usr/share/$pkgname"', '"/usr/share/$pkgname"',
                ),
                f"{manifest} package.post_package target outside $pkgdir: $pkgdirusr/share/$pkgname": (
                    manifest, '"$pkgdir/usr/share/$pkgname"', '"$pkgdirusr/share/$pkgname"',
                ),
                # Without a pam section the hook's script path is looked up as it stands.
                f"{manifest} missing ALPM hook Exec = target: /usr/share/lightxdm/pam/login-pacnew-note.sh\n": (
                    manifest,
                    "pam:\n  source: pam\n  destination: usr/share/$pkgname/pam\n",
                    "",
                ),
            }
        )

    def test_runtime_scripts_must_be_installed_where_launchers_look(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            launcher = root / "bin" / "lightxdm-install"
            launcher_text = launcher.read_text(encoding="utf-8")
            launcher.write_text(launcher_text.replace("LIGHTXDM_DIR:-", "OTHER_DIR:-"), encoding="utf-8")
            unreadable = _run_integrity(root)
            self.assertNotEqual(unreadable.returncode, 0)
            self.assertIn("Cannot determine the runtime path for install.sh from bin/lightxdm-install", unreadable.stderr)
            launcher.write_text(launcher_text, encoding="utf-8")

            yaml_path = root / "aur" / "aurgen.install.yaml"
            moved = BASE_YAML.replace('"$pkgdir/usr/share/$pkgname"', '"$pkgdir/usr/share/doc/$pkgname"')
            yaml_path.write_text(moved, encoding="utf-8")
            proc = _run_integrity(root)
            self.assertNotEqual(proc.returncode, 0)
            for script in ("install.sh", "uninstall.sh", "enable-autologin.sh"):
                self.assertIn(f"missing runtime path: /usr/share/lightxdm/{script}", proc.stderr)

            for launcher in (root / "bin").iterdir():
                content = launcher.read_text(encoding="utf-8")
                launcher.write_text(content.replace("/usr/share/lightxdm", "/usr/share/doc/lightxdm"), encoding="utf-8")
            misplaced_lib = _run_integrity(root)
            self.assertNotEqual(misplaced_lib.returncode, 0)
            self.assertIn("missing runtime path: /usr/share/doc/lightxdm/lib/common.sh", misplaced_lib.stderr)
            self.assertIn("missing runtime path: /usr/share/doc/lightxdm/lib/status.sh", misplaced_lib.stderr)

            yaml_path.write_text(
                moved.replace("usr/share/$pkgname/lib", "usr/share/doc/$pkgname/lib"), encoding="utf-8"
            )
            relocated = _run_integrity(root)
            self.assertNotEqual(relocated.returncode, 0)
            self.assertNotIn("missing runtime path:", relocated.stderr)
            self.assertIn(
                "maps 'lib' to 'usr/share/doc/$pkgname/lib', expected 'usr/share/$pkgname/lib'",
                relocated.stderr,
            )

    def test_runtime_library_requires_its_mapping_and_file(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            yaml_path = root / "aur" / "aurgen.install.yaml"
            lib_section = "lib:\n  source: lib\n  destination: usr/share/$pkgname/lib\n"
            yaml_path.write_text(BASE_YAML.replace(lib_section, ""), encoding="utf-8")
            unmapped = _run_integrity(root)
            self.assertNotEqual(unmapped.returncode, 0)
            self.assertIn("missing mandatory copy section for source: lib", unmapped.stderr)
            self.assertIn("missing runtime path: /usr/share/lightxdm/lib/common.sh", unmapped.stderr)
            self.assertIn("missing runtime path: /usr/share/lightxdm/lib/status.sh", unmapped.stderr)

            yaml_path.write_text(BASE_YAML, encoding="utf-8")
            (root / "lib" / "common.sh").unlink()
            missing = _run_integrity(root)
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("missing runtime path: /usr/share/lightxdm/lib/common.sh", missing.stderr)

            (root / "lib" / "common.sh").write_text(VALID_COMMON_SH, encoding="utf-8")
            (root / "lib" / "status.sh").unlink()
            missing_area = _run_integrity(root)
            self.assertNotEqual(missing_area.returncode, 0)
            self.assertIn("missing runtime path: /usr/share/lightxdm/lib/status.sh", missing_area.stderr)

    def test_sourced_lib_modules_checked_dynamically_for_all_entry_scripts(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)

            # uninstall.sh sourcing a new module via . "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"
            uninstall = root / "uninstall.sh"
            uninstall.write_text(
                uninstall.read_text(encoding="utf-8")
                + '. "$(dirname "${BASH_SOURCE[0]}")/lib/uninstall-home.sh"\n',
                encoding="utf-8",
            )
            missing_uninstall = _run_integrity(root)
            self.assertNotEqual(missing_uninstall.returncode, 0)
            self.assertIn(
                "missing runtime path: /usr/share/lightxdm/lib/uninstall-home.sh (from lib/uninstall-home.sh)",
                missing_uninstall.stderr,
            )
            _write_lib_module(root, "uninstall-home.sh")
            self.assertEqual(_run_integrity(root).returncode, 0)

            # install.sh sourcing via `source` with `dirname --` and compound statements
            install = root / "install.sh"
            install.write_text(
                install.read_text(encoding="utf-8")
                + 'source "$(dirname -- "${BASH_SOURCE[0]}")/lib/doctor.sh"\n'
                + '. "$(dirname "${BASH_SOURCE[0]}")/lib/repair.sh"\n',
                encoding="utf-8",
            )
            missing_install = _run_integrity(root)
            self.assertNotEqual(missing_install.returncode, 0)
            self.assertIn(
                "missing runtime path: /usr/share/lightxdm/lib/doctor.sh (from lib/doctor.sh)",
                missing_install.stderr,
            )
            self.assertIn(
                "missing runtime path: /usr/share/lightxdm/lib/repair.sh (from lib/repair.sh)",
                missing_install.stderr,
            )
            _write_lib_module(root, "doctor.sh")
            _write_lib_module(root, "repair.sh")
            self.assertEqual(_run_integrity(root).returncode, 0)

            # enable-autologin.sh sourcing via `${SCRIPT_DIR}/lib/<area>.sh`
            autologin = root / "enable-autologin.sh"
            autologin.write_text(
                autologin.read_text(encoding="utf-8") + 'source "${SCRIPT_DIR}/lib/autologin-extra.sh"\n',
                encoding="utf-8",
            )
            missing_auto = _run_integrity(root)
            self.assertNotEqual(missing_auto.returncode, 0)
            self.assertIn(
                "missing runtime path: /usr/share/lightxdm/lib/autologin-extra.sh (from lib/autologin-extra.sh)",
                missing_auto.stderr,
            )
            _write_lib_module(root, "autologin-extra.sh")
            self.assertEqual(_run_integrity(root).returncode, 0)

            # Comments, heredocs, and quoted strings must not trigger false positives.
            install.write_text(
                install.read_text(encoding="utf-8")
                + '# . "$(dirname "${BASH_SOURCE[0]}")/lib/phantom-comment.sh"\n'
                + 'echo ok # . "$(dirname "${BASH_SOURCE[0]}")/lib/phantom-inline.sh"\n'
                + "echo '. \"$(dirname \"${BASH_SOURCE[0]}\")/lib/phantom-quoted.sh\"'\n"
                + "cat <<'EOF'\n"
                + '. "$(dirname "${BASH_SOURCE[0]}")/lib/phantom-heredoc.sh"\n'
                + "EOF\n",
                encoding="utf-8",
            )
            clean = _run_integrity(root)
            self.assertEqual(clean.returncode, 0, clean.stderr)

    def test_script_of_the_login_files_is_installed_executable(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            _write_lib_module(root, "start-guard.sh")
            (root / "dotfiles" / ".bash_profile").write_text(
                "local guard=/usr/share/lightxdm/lib/start-guard.sh asked=1\n", encoding="utf-8"
            )
            yaml_path = root / "aur" / "aurgen.install.yaml"
            line = """    - 'install -Dm{} -t "$pkgdir/usr/share/$pkgname/lib" lib/start-guard.sh'\n"""
            # The copy rule of lib/ alone installs it as 0644.
            for mode, passes in (("755", True), ("644", False), (None, False)):
                with self.subTest(mode=mode):
                    extra = line.format(mode) if mode else ""
                    yaml_path.write_text(BASE_YAML.replace("\nexecutables:", extra + "\nexecutables:"), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertEqual(proc.returncode == 0, passes, proc.stderr)
                    if not passes:
                        self.assertIn(
                            "runs /usr/share/lightxdm/lib/start-guard.sh, which aur/aurgen.install.yaml does not "
                            "install as 0755",
                            proc.stderr,
                        )

    def test_excluding_sourced_lib_module_in_copy_rules_fails(self):
        lib_block = "lib:\n  source: lib\n  destination: usr/share/$pkgname/lib\n"
        self.assertIn(lib_block, BASE_YAML)
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            yaml_path = root / "aur" / "aurgen.install.yaml"

            for exclude in ("  exclude: [status.sh]\n", "  exclude:\n    - status.sh\n"):
                with self.subTest(exclude=exclude):
                    yaml_path.write_text(BASE_YAML.replace(lib_block, lib_block + exclude), encoding="utf-8")
                    excluded = _run_integrity(root)
                    self.assertNotEqual(excluded.returncode, 0)
                    self.assertIn(
                        "missing runtime path: /usr/share/lightxdm/lib/status.sh (from lib/status.sh)",
                        excluded.stderr,
                    )
                    self.assertNotIn("lib/common.sh", excluded.stderr)

            yaml_path.write_text(
                BASE_YAML.replace(lib_block, lib_block + "  exclude: [tty1-login.sh]\n"), encoding="utf-8"
            )
            preset = _run_integrity(root)
            self.assertNotEqual(preset.returncode, 0)
            self.assertIn("missing runtime path: /usr/share/lightxdm/lib/tty1-login.sh", preset.stderr)

            yaml_path.write_text(
                BASE_YAML.replace(lib_block, lib_block + '  exclude: ["*.sh"]\n'),
                encoding="utf-8",
            )
            glob_excluded = _run_integrity(root)
            self.assertNotEqual(glob_excluded.returncode, 0)
            self.assertIn("missing runtime path: /usr/share/lightxdm/lib/common.sh", glob_excluded.stderr)
            self.assertIn("missing runtime path: /usr/share/lightxdm/lib/status.sh", glob_excluded.stderr)

            # Excluding a subdirectory that contains a sourced module also fails.
            (root / "lib" / "nested").mkdir()
            (root / "lib" / "nested" / "area.sh").write_text("#!/usr/bin/env bash\n", encoding="utf-8")
            uninstall = root / "uninstall.sh"
            uninstall.write_text(
                uninstall.read_text(encoding="utf-8")
                + '. "$(dirname "${BASH_SOURCE[0]}")/lib/nested/area.sh"\n',
                encoding="utf-8",
            )
            yaml_path.write_text(
                BASE_YAML.replace(lib_block, lib_block + "  exclude: [nested]\n"),
                encoding="utf-8",
            )
            nested_excluded = _run_integrity(root)
            self.assertNotEqual(nested_excluded.returncode, 0)
            self.assertIn(
                "missing runtime path: /usr/share/lightxdm/lib/nested/area.sh (from lib/nested/area.sh)",
                nested_excluded.stderr,
            )

            # Excluding an unsourced library file does not fail launcher path checks.
            _write_lib_module(root, "unused.sh")
            yaml_path.write_text(
                BASE_YAML.replace(lib_block, lib_block + "  exclude: [unused.sh]\n"),
                encoding="utf-8",
            )
            unsourced_ok = _run_integrity(root)
            self.assertEqual(unsourced_ok.returncode, 0, unsourced_ok.stderr)

    @unittest.skipUnless(shutil.which("git"), "git required for checkout fixture")
    def test_untracked_sourced_lib_module_fails_in_git_checkout(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            _init_fixture_git(root)

            uninstall = root / "uninstall.sh"
            uninstall.write_text(
                uninstall.read_text(encoding="utf-8")
                + '. "$(dirname "${BASH_SOURCE[0]}")/lib/uninstall-home.sh"\n',
                encoding="utf-8",
            )
            _write_lib_module(root, "uninstall-home.sh")
            untracked = _run_integrity(root)
            self.assertNotEqual(untracked.returncode, 0)
            self.assertIn(
                "missing runtime path: /usr/share/lightxdm/lib/uninstall-home.sh (from lib/uninstall-home.sh)",
                untracked.stderr,
            )

            subprocess.run(
                ["git", "add", "--intent-to-add", "--", "lib/uninstall-home.sh"],
                cwd=root,
                env=_fixture_env(root),
                check=True,
            )
            tracked = _run_integrity(root)
            self.assertEqual(tracked.returncode, 0, tracked.stderr)

    def test_package_keep_list_must_keep_readme_docs_and_dotfiles(self):
        full_keep = "  keep: [README.md, docs/, dotfiles/]\n"
        self.assertIn(full_keep, BASE_YAML)
        cases = {
            "README.md": "  keep: [docs/, dotfiles/]\n",
            "docs/": "  keep: [README.md, dotfiles/]\n",
            "dotfiles/": "  keep: [README.md, docs/]\n",
        }
        for dropped, keep_line in cases.items():
            with self.subTest(dropped=dropped):
                with tempfile.TemporaryDirectory() as tmpdir:
                    root = Path(tmpdir)
                    _create_valid_fixture(root)
                    yaml_path = root / "aur" / "aurgen.install.yaml"
                    yaml_path.write_text(BASE_YAML.replace(full_keep, keep_line), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertIn(f"package.keep missing entry: {dropped}", proc.stderr)

        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            yaml_path = root / "aur" / "aurgen.install.yaml"

            # aurgen keeps a directory only through a trailing-slash prefix entry.
            yaml_path.write_text(
                BASE_YAML.replace(full_keep, "  keep: [README.md, docs, dotfiles/]\n"), encoding="utf-8"
            )
            no_slash = _run_integrity(root)
            self.assertNotEqual(no_slash.returncode, 0)
            self.assertIn("package.keep missing entry: docs/", no_slash.stderr)

            yaml_path.write_text(BASE_YAML.replace(full_keep, ""), encoding="utf-8")
            missing = _run_integrity(root)
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("package.keep is missing", missing.stderr)

            for value in ("README.md", '"[README.md, docs/, dotfiles/]"'):
                yaml_path.write_text(BASE_YAML.replace(full_keep, f"  keep: {value}\n"), encoding="utf-8")
                scalar = _run_integrity(root)
                self.assertNotEqual(scalar.returncode, 0)
                self.assertIn("package.keep is not a list: " + repr(value.strip('"')), scalar.stderr)

            block_keep = "  keep:\n    - README.md\n    - 'docs/'\n    - dotfiles/\n"
            yaml_path.write_text(BASE_YAML.replace(full_keep, block_keep), encoding="utf-8")
            block = _run_integrity(root)
            self.assertEqual(block.returncode, 0, block.stderr)

            yaml_path.write_text(
                BASE_YAML.replace(full_keep, "  keep:\n    - README.md\n    - docs/\n"), encoding="utf-8"
            )
            block_short = _run_integrity(root)
            self.assertNotEqual(block_short.returncode, 0)
            self.assertIn("package.keep missing entry: dotfiles/", block_short.stderr)

            yaml_path.write_text(BASE_YAML, encoding="utf-8")
            full = _run_integrity(root)
            self.assertEqual(full.returncode, 0, full.stderr)

    def test_conditional_optional_dirs_fail_when_unmapped_and_pass_when_mapped(self):
        for rel_dir, yaml_block in CONDITIONAL_YAML_BLOCKS.items():
            with self.subTest(optional_dir=rel_dir):
                with tempfile.TemporaryDirectory() as tmpdir:
                    root = Path(tmpdir)
                    _create_valid_fixture(root)
                    (root / rel_dir).mkdir(parents=True, exist_ok=True)

                    unmapped = _run_integrity(root)
                    self.assertNotEqual(unmapped.returncode, 0)
                    self.assertIn(rel_dir, unmapped.stderr)

                    yaml_path = root / "aur" / "aurgen.install.yaml"
                    yaml_path.write_text(BASE_YAML + yaml_block, encoding="utf-8")
                    mapped = _run_integrity(root)
                    self.assertEqual(mapped.returncode, 0, mapped.stderr)

        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            for rel_dir in CONDITIONAL_YAML_BLOCKS:
                (root / rel_dir).mkdir(parents=True, exist_ok=True)
            full_yaml = BASE_YAML + "".join(CONDITIONAL_YAML_BLOCKS.values())
            wrong_yaml = full_yaml.replace("usr/share/man/man1", "usr/share/wrong/man1")
            (root / "aur" / "aurgen.install.yaml").write_text(wrong_yaml, encoding="utf-8")
            wrong = _run_integrity(root)
            self.assertNotEqual(wrong.returncode, 0)
            self.assertIn("usr/share/man/man1", wrong.stderr)

            (root / "aur" / "aurgen.install.yaml").write_text(full_yaml, encoding="utf-8")
            all_mapped = _run_integrity(root)
            self.assertEqual(all_mapped.returncode, 0, all_mapped.stderr)

    def test_mandatory_copy_sections_must_keep_their_destinations(self):
        # pacman never runs a hook outside usr/share/libalpm/hooks; install.sh reads $SCRIPT_DIR/dotfiles.
        cases = {
            "alpm": ("usr/share/libalpm/hooks", "usr/share/$pkgname/hooks"),
            "dotfiles": ("usr/share/$pkgname/dotfiles", "usr/share/$pkgname/templates"),
            "bin": ("usr/bin", "usr/local/bin"),
            "pam": ("usr/share/$pkgname/pam", "usr/lib/$pkgname/pam"),
            "initcpio": ("usr/share/$pkgname/initcpio", "usr/lib/$pkgname/initcpio"),
            "lib": ("usr/share/$pkgname/lib", "usr/lib/$pkgname/lib"),
            "docs": ("usr/share/doc/$pkgname/docs", "usr/share/doc/$pkgname"),
        }
        for src, (old, new) in cases.items():
            with self.subTest(source=src):
                section = f"  source: {src}\n  destination: {old}\n"
                self.assertEqual(BASE_YAML.count(section), 1)
                with tempfile.TemporaryDirectory() as tmpdir:
                    root = Path(tmpdir)
                    _create_valid_fixture(root)
                    (root / "aur" / "aurgen.install.yaml").write_text(
                        BASE_YAML.replace(f"destination: {old}", f"destination: {new}"), encoding="utf-8"
                    )
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertIn(f"maps '{src}' to '{new}', expected '{old}'", proc.stderr)

                    (root / "aur" / "aurgen.install.yaml").write_text(BASE_YAML.replace(section, ""), encoding="utf-8")
                    dropped = _run_integrity(root)
                    self.assertNotEqual(dropped.returncode, 0)
                    self.assertIn(f"missing mandatory copy section for source: {src}", dropped.stderr)

    def test_installed_markdown_links_resolve_in_the_package_layout(self):
        docs_dest = "  destination: usr/share/doc/$pkgname/docs\n"
        self.assertIn(docs_dest, BASE_YAML)
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            (root / "README.md").write_text(
                "# lightXDM\nSee [the guide](docs/guide.md#setup), the [LICENSE](LICENSE) and "
                "[upstream notes](https://example.org/notes.md).\n## Uninstall\n"
                '<img src="docs/images/tty1-arch.png" width="560">\n![Login](docs/images/tty1%20login.png)\n',
                encoding="utf-8",
            )
            (root / "docs" / "images").mkdir()
            (root / "docs" / "images" / "tty1-arch.png").touch()
            (root / "docs" / "images" / "tty1 login.png").touch()
            (root / "docs" / "guide.md").write_text(
                "## Setup\nRead [the README](../README.md#uninstall) before [the end](guide.md#r%C3%A9sum%C3%A9).\n## Résumé\n",
                encoding="utf-8",
            )
            (root / "docs" / "development.md").write_text(MODULE_DOCS_WITH_GUIDE, encoding="utf-8")
            proc_ok = _run_integrity(root)
            self.assertEqual(proc_ok.returncode, 0, proc_ok.stderr)

            # Guides copied beside README.md break README's docs/ links and the guides' ../README.md links.
            yaml_path = root / "aur" / "aurgen.install.yaml"
            yaml_path.write_text(
                BASE_YAML.replace(docs_dest, "  destination: usr/share/doc/$pkgname\n"), encoding="utf-8"
            )
            proc_flat = _run_integrity(root)
            self.assertNotEqual(proc_flat.returncode, 0)
            self.assertIn(
                "README.md links to docs/guide.md#setup, but the package installs no "
                "/usr/share/doc/lightxdm/docs/guide.md",
                proc_flat.stderr,
            )
            self.assertIn(
                "docs/guide.md links to ../README.md#uninstall, but the package installs no /usr/share/doc/README.md",
                proc_flat.stderr,
            )
            self.assertNotIn("links to guide.md", proc_flat.stderr)

            moved_license = BASE_YAML.replace("README.md LICENSE'", "README.md'").replace(
                "enable-autologin.sh'", "enable-autologin.sh LICENSE'"
            )
            yaml_path.write_text(moved_license, encoding="utf-8")
            no_license = _run_integrity(root)
            self.assertNotEqual(no_license.returncode, 0)
            self.assertIn(
                "README.md links to LICENSE, but the package installs no /usr/share/doc/lightxdm/LICENSE",
                no_license.stderr,
            )

            yaml_path.write_text(BASE_YAML + "  exclude: [images/]\n", encoding="utf-8")
            no_image = _run_integrity(root)
            self.assertNotEqual(no_image.returncode, 0)
            self.assertIn("README.md links to docs/images/tty1-arch.png", no_image.stderr)

            yaml_path.write_text(BASE_YAML, encoding="utf-8")
            (root / "docs" / "guide.md").write_text("See [the missing page](missing.md).\n", encoding="utf-8")
            proc_missing = _run_integrity(root)
            self.assertNotEqual(proc_missing.returncode, 0)
            self.assertIn("docs/guide.md links to missing.md", proc_missing.stderr)

    def test_markdown_link_anchors_name_a_heading(self):
        gone = "README.md links to docs/guide.md#setup, but docs/guide.md has no heading for #setup"
        cases = {
            "heading": ("## Setup\n", None),
            "renamed heading": ("## Preparation\n", gone),
            "same-page link": ("## Setup\nSee [above](#setup).\n", None),
            "bad same-page link": (
                "## Setup\nSee [below](#missing).\n",
                "docs/guide.md links to #missing, but docs/guide.md has no heading for #missing",
            ),
            "repeated heading": ("## Setup\n## Setup\n### Setup\nSee [b](#setup-1) and [c](#setup-2).\n", None),
            "more repeats than headings": (
                "## Setup\n## Setup\nSee [c](#setup-2).\n",
                "docs/guide.md links to #setup-2, but docs/guide.md has no heading for #setup-2",
            ),
            "backticks, a link and punctuation": (
                "## Setup ##\n## The `run_fix --now` step, see [Notes](https://example.org/a)\n"
                "See [the step](#the-run_fix---now-step-see-notes).\n",
                None,
            ),
            "comment in a code fence": ("```sh\n# Setup\n```\n", gone),
            "shorter fence inside a fence": ("````\n```\n# Setup\n```\n````\n", gone),
            "heading after a code fence": ("```\ntext\n```\n## Setup\n", None),
        }
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            (root / "README.md").write_text("# lightXDM\nSee [the guide](docs/guide.md#setup).\n", encoding="utf-8")
            (root / "docs" / "development.md").write_text(MODULE_DOCS_WITH_GUIDE, encoding="utf-8")
            for case, (guide, expected) in cases.items():
                with self.subTest(case=case):
                    (root / "docs" / "guide.md").write_text(guide, encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertEqual(proc.returncode, 0 if expected is None else 1, proc.stderr)
                    self.assertEqual(proc.stderr, "" if expected is None else f"Error: {expected}\n")

    @unittest.skipUnless(shutil.which("git"), "git required for checkout fixture")
    def test_ignored_markdown_is_neither_checked_nor_installed(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            (root / ".gitignore").write_text("/docs/drafts/\n", encoding="utf-8")
            guide = root / "docs" / "guide.md"
            guide.write_text("See [the README](../README.md).\n", encoding="utf-8")
            (root / "docs" / "development.md").write_text(MODULE_DOCS_WITH_GUIDE, encoding="utf-8")
            _init_fixture_git(root)

            drafts = root / "docs" / "drafts"
            drafts.mkdir()
            (drafts / "local.md").write_text("See [missing notes](missing.md).\n", encoding="utf-8")
            clean = _run_integrity(root)
            self.assertEqual(clean.returncode, 0, clean.stderr)

            guide.write_text("See [the draft](drafts/local.md).\n", encoding="utf-8")
            broken = _run_integrity(root)
            self.assertNotEqual(broken.returncode, 0)
            self.assertIn("docs/guide.md links to drafts/local.md", broken.stderr)

            yaml = BASE_YAML.replace(" README.md ", " README.md docs/drafts/local.md ")
            (root / "aur" / "aurgen.install.yaml").write_text(yaml, encoding="utf-8")
            guide.write_text("See [the draft](../local.md).\n", encoding="utf-8")
            explicit_install = _run_integrity(root)
            self.assertNotEqual(explicit_install.returncode, 0)
            self.assertIn("post_package references missing file: docs/drafts/local.md", explicit_install.stderr)
            self.assertIn("docs/guide.md links to ../local.md", explicit_install.stderr)

    def test_copy_exclusions_remove_markdown_from_the_release_layout(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            drafts = root / "docs" / "drafts"
            drafts.mkdir()
            (drafts / "local.md").write_text("See [missing notes](missing.md).\n", encoding="utf-8")
            (root / "docs" / "guide.md").write_text("See [the draft](drafts/local.md).\n", encoding="utf-8")
            for exclude in ("  exclude: [drafts]\n", "  exclude:\n    - drafts\n"):
                with self.subTest(exclude=exclude):
                    (root / "aur" / "aurgen.install.yaml").write_text(BASE_YAML + exclude, encoding="utf-8")
                    broken = _run_integrity(root)
                    self.assertNotEqual(broken.returncode, 0)
                    self.assertIn("docs/guide.md links to drafts/local.md", broken.stderr)
                    self.assertNotIn("docs/drafts/local.md links to missing.md", broken.stderr)

    def test_excluding_launcher_binary_in_copy_rules_fails(self):
        exec_block = "executables:\n  source: bin\n  destination: usr/bin\n"
        self.assertIn(exec_block, BASE_YAML)
        launchers = ("lightxdm-install", "lightxdm-update", "lightxdm-uninstall", "lightxdm-autologin")
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            yaml_path = root / "aur" / "aurgen.install.yaml"

            for launcher in launchers:
                for exclude in (f"  exclude: [{launcher}]\n", f"  exclude:\n    - {launcher}\n"):
                    with self.subTest(launcher=launcher, exclude=exclude):
                        yaml_path.write_text(
                            BASE_YAML.replace(exec_block, exec_block + exclude), encoding="utf-8"
                        )
                        excluded = _run_integrity(root)
                        self.assertNotEqual(excluded.returncode, 0)
                        self.assertIn(
                            f"missing runtime path: /usr/bin/{launcher} (from bin/{launcher})",
                            excluded.stderr,
                        )
                        for other in launchers:
                            if other != launcher:
                                self.assertNotIn(f"/usr/bin/{other}", excluded.stderr)

            yaml_path.write_text(
                BASE_YAML.replace(exec_block, exec_block + '  exclude: ["lightxdm-*"]\n'),
                encoding="utf-8",
            )
            glob_excluded = _run_integrity(root)
            self.assertNotEqual(glob_excluded.returncode, 0)
            for launcher in launchers:
                self.assertIn(f"missing runtime path: /usr/bin/{launcher} (from bin/{launcher})", glob_excluded.stderr)

            # Excluding an unrelated file under bin/ keeps all packaged launchers valid.
            (root / "bin" / "unused-helper").write_text("#!/bin/sh\n", encoding="utf-8")
            yaml_path.write_text(
                BASE_YAML.replace(exec_block, exec_block + "  exclude: [unused-helper]\n"),
                encoding="utf-8",
            )
            unrelated_ok = _run_integrity(root)
            self.assertEqual(unrelated_ok.returncode, 0, unrelated_ok.stderr)

    def test_excluding_alpm_hook_or_script_in_copy_rules_fails(self):
        alpm_block = "alpm:\n  source: alpm\n  destination: usr/share/libalpm/hooks\n"
        pam_block = "pam:\n  source: pam\n  destination: usr/share/$pkgname/pam\n"
        self.assertIn(alpm_block, BASE_YAML)
        self.assertIn(pam_block, BASE_YAML)
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            yaml_path = root / "aur" / "aurgen.install.yaml"

            for exclude in (
                "  exclude: [lightxdm-login-pacnew.hook]\n",
                "  exclude:\n    - lightxdm-login-pacnew.hook\n",
                '  exclude: ["*.hook"]\n',
            ):
                with self.subTest(alpm_exclude=exclude):
                    yaml_path.write_text(BASE_YAML.replace(alpm_block, alpm_block + exclude), encoding="utf-8")
                    excluded_hook = _run_integrity(root)
                    self.assertNotEqual(excluded_hook.returncode, 0)
                    self.assertIn(
                        "missing ALPM hook path: /usr/share/libalpm/hooks/lightxdm-login-pacnew.hook "
                        "(from alpm/lightxdm-login-pacnew.hook)",
                        excluded_hook.stderr,
                    )

            (root / "alpm" / "unused.txt").write_text("# unused\n", encoding="utf-8")
            yaml_path.write_text(
                BASE_YAML.replace(alpm_block, alpm_block + "  exclude: [unused.txt]\n"),
                encoding="utf-8",
            )
            alpm_unrelated_ok = _run_integrity(root)
            self.assertEqual(alpm_unrelated_ok.returncode, 0, alpm_unrelated_ok.stderr)

            for exclude in (
                "  exclude: [login-pacnew-note.sh]\n",
                "  exclude:\n    - login-pacnew-note.sh\n",
                '  exclude: ["*.sh"]\n',
            ):
                with self.subTest(pam_exclude=exclude):
                    yaml_path.write_text(BASE_YAML.replace(pam_block, pam_block + exclude), encoding="utf-8")
                    excluded_script = _run_integrity(root)
                    self.assertNotEqual(excluded_script.returncode, 0)
                    self.assertIn(
                        "missing ALPM hook Exec = target: /usr/share/lightxdm/pam/login-pacnew-note.sh "
                        "(from pam/login-pacnew-note.sh)",
                        excluded_script.stderr,
                    )

            (root / "pam" / "unused.sh").write_text("#!/usr/bin/env sh\n", encoding="utf-8")
            yaml_path.write_text(
                BASE_YAML.replace(pam_block, pam_block + "  exclude: [unused.sh]\n"),
                encoding="utf-8",
            )
            pam_unrelated_ok = _run_integrity(root)
            self.assertEqual(pam_unrelated_ok.returncode, 0, pam_unrelated_ok.stderr)

    def test_excluding_template_pam_file_or_completion_in_copy_rules_fails(self):
        yaml_text = BASE_YAML
        for shell, destination in (
            ("bash", "bash-completion/completions"),
            ("zsh", "zsh/site-functions"),
            ("fish", "fish/vendor_completions.d"),
        ):
            yaml_text += f"\ncompletions_{shell}:\n  source: completions/{shell}\n  destination: usr/share/{destination}\n"
        cases = (
            ("dotfiles", ".xinitrc-xfce", ".xinitrc-xfce"),
            ("pam", "gnome-session-type.conf", "gnome-session-type.conf"),
            ("initcpio", "lightxdm.conf", "lightxdm.conf"),
            ("completions/bash", "lightxdm-install", "lightxdm-install"),
            ("completions/zsh", "_lightxdm", "_lightxdm"),
            ("completions/fish", "lightxdm-install.fish", "*.fish"),
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            yaml_path = root / "aur" / "aurgen.install.yaml"
            for source, name, _ in cases:
                (root / source).mkdir(parents=True, exist_ok=True)
                (root / source / name).touch()

            for source, name, pattern in cases:
                rule = f"  source: {source}\n"
                self.assertIn(rule, yaml_text)
                with self.subTest(source=source):
                    yaml_path.write_text(
                        yaml_text.replace(rule, f'{rule}  exclude: ["{pattern}"]\n'), encoding="utf-8"
                    )
                    excluded = _run_integrity(root)
                    self.assertNotEqual(excluded.returncode, 0)
                    self.assertIn(
                        f"leaves out {source}/{name}: exclude pattern '{pattern}' of {source}", excluded.stderr
                    )

            yaml_path.write_text(
                yaml_text.replace("  source: dotfiles\n", "  source: dotfiles\n  exclude: [no-such-file]\n"),
                encoding="utf-8",
            )
            unmatched_ok = _run_integrity(root)
            self.assertEqual(unmatched_ok.returncode, 0, unmatched_ok.stderr)

    def test_lib_hooks_and_scripts_must_be_packaged(self):
        cases = (
            ("usr/share/libalpm/hooks", "zzz-lightxdm-update.hook", "path", "alpm"),
            ("usr/share/$pkgname/lib", "package-update.sh", "Exec = target", "lib"),
            ("usr/share/libalpm/hooks", "zzzz-lightxdm-login-check.hook", "path", "alpm"),
            ("usr/share/$pkgname/lib", "login-check.sh", "Exec = target", "lib"),
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            for dest, name, label, src in cases:
                with self.subTest(excluded=name):
                    line = f"  destination: {dest}\n"
                    yaml = BASE_YAML.replace(line, line + f"  exclude: [{name}]\n")
                    (root / "aur" / "aurgen.install.yaml").write_text(yaml, encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertEqual(proc.returncode, 1, proc.stderr)
                    self.assertIn(
                        f"missing ALPM hook {label}: /{dest.replace('$pkgname', 'lightxdm')}/{name} (from {src}/{name})",
                        proc.stderr,
                    )

    def test_unknown_alpm_hook_fails_even_when_excluded(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            (root / "alpm" / "extra.hook").write_text(VALID_UPDATE_HOOK, encoding="utf-8")
            for exclude in ("", "  exclude: [extra.hook]\n"):
                with self.subTest(exclude=exclude):
                    line = "  destination: usr/share/libalpm/hooks\n"
                    (root / "aur" / "aurgen.install.yaml").write_text(
                        BASE_YAML.replace(line, line + exclude), encoding="utf-8"
                    )
                    proc = _run_integrity(root)
                    self.assertEqual(proc.returncode, 1, proc.stderr)
                    self.assertIn("Unknown ALPM hook: alpm/extra.hook", proc.stderr)

    def test_update_hook_sections_and_exec(self):
        cases = (
            ("Operation = Install\n", "", "[Trigger] missing Operation = Install"),
            ("Operation = Upgrade\n", "", "[Trigger] missing Operation = Upgrade"),
            ("Operation = Install", "Operation = Remove", "[Trigger] Operation = 'Remove'"),
            ("Operation = Upgrade", "Operation = Install", "[Trigger] has duplicate Operation entries"),
            ("Operation = Install", "Operation = Install\nOperation = Install", "[Trigger] has duplicate Operation entries"),
            ("Type = Package", "Type = Path", "[Trigger] Type = 'Path', expected 'Package'"),
            ("Type = Package", "Type = Package\nDepends = bash", "[Trigger] has unexpected key 'Depends'"),
            ("Target = lightxdm", "Target = other", "[Trigger] Target = 'other', expected 'lightxdm'"),
            ("Target = lightxdm", "Target = /lightxdm", "[Trigger] Target must not have a leading slash"),
            ("PostTransaction", "PreTransaction", "[Action] When = 'PreTransaction', expected 'PostTransaction'"),
            ("lib/package-update.sh", "pam/login-pacnew-note.sh", "does not resolve inside lib destination"),
            ("lib/package-update.sh", "lib/missing.sh", "missing on disk at 'lib/missing.sh'"),
        )
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            hook = root / "alpm" / "zzz-lightxdm-update.hook"
            for old, new, error in cases:
                with self.subTest(old=old, new=new):
                    hook.write_text(VALID_UPDATE_HOOK.replace(old, new), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertEqual(proc.returncode, 1, proc.stderr)
                    self.assertIn(f"alpm/{hook.name} ", proc.stderr)
                    self.assertIn(error, proc.stderr)

            operations = "Operation = Install\nOperation = Upgrade"
            hook.write_text(
                VALID_UPDATE_HOOK.replace(operations, "Operation = Upgrade\nOperation = Install"), encoding="utf-8"
            )
            proc = _run_integrity(root)
            self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_login_check_hook_needs_remove_and_all_paths(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            hook = root / "alpm" / "zzzz-lightxdm-login-check.hook"
            lines = VALID_LOGIN_CHECK_HOOK.splitlines(keepends=True)
            for line in lines:
                if not line.startswith(("Operation = Remove", "Target = ")):
                    continue
                with self.subTest(line=line.strip()):
                    hook.write_text(VALID_LOGIN_CHECK_HOOK.replace(line, ""), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertEqual(proc.returncode, 1, proc.stderr)
                    self.assertIn(f"alpm/{hook.name} [Trigger] missing {line.strip()}", proc.stderr)

    def test_only_the_login_check_hook_takes_the_targets(self):
        for name, text, problem in (
            ("zzzz-lightxdm-login-check", VALID_LOGIN_CHECK_HOOK.replace("NeedsTargets\n", ""), "missing NeedsTargets"),
            ("zzz-lightxdm-update", VALID_UPDATE_HOOK + "NeedsTargets\n", "has unexpected key 'NeedsTargets'"),
        ):
            with self.subTest(hook=name), tempfile.TemporaryDirectory() as tmpdir:
                root = Path(tmpdir)
                _create_valid_fixture(root)
                (root / "alpm" / f"{name}.hook").write_text(text, encoding="utf-8")
                proc = _run_integrity(root)
                self.assertEqual(proc.returncode, 1, proc.stderr)
                self.assertIn(f"alpm/{name}.hook [Action] {problem}", proc.stderr)

    def test_broken_alpm_hook_exec_fails(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            hook_path = root / "alpm" / "lightxdm-login-pacnew.hook"
            hook_path.write_text(
                VALID_ALPM_HOOK.replace(
                    "/usr/share/lightxdm/pam/login-pacnew-note.sh",
                    "/usr/share/lightxdm/other/login-pacnew-note.sh",
                ),
                encoding="utf-8",
            )
            proc = _run_integrity(root)
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("pam destination", proc.stderr)

            hook_path.write_text(
                VALID_ALPM_HOOK.replace(
                    "/usr/share/lightxdm/pam/login-pacnew-note.sh",
                    "/usr/share/lightxdm/pam/missing.sh",
                ),
                encoding="utf-8",
            )
            proc_missing = _run_integrity(root)
            self.assertNotEqual(proc_missing.returncode, 0)
            self.assertIn("missing on disk", proc_missing.stderr)

    def test_alpm_hook_trigger_and_action_sections_validated(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            hook_path = root / "alpm" / "lightxdm-login-pacnew.hook"

            valid_variants = {
                "compact_without_description": (
                    "[Trigger]\n"
                    "Operation=Upgrade\n"
                    "Type=Path\n"
                    "Target=etc/pam.d/login\n"
                    "[Action]\n"
                    "When=PostTransaction\n"
                    "Exec=/usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh\n"
                ),
                "action_before_trigger": (
                    "[Action]\n"
                    "When = PostTransaction\n"
                    "Exec = /usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh\n\n"
                    "[Trigger]\n"
                    "Operation = Upgrade\n"
                    "Type = Path\n"
                    "Target = etc/pam.d/login\n"
                ),
            }
            for name, content in valid_variants.items():
                with self.subTest(valid_variant=name):
                    hook_path.write_text(content, encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertEqual(proc.returncode, 0, proc.stderr)

            invalid_cases = {
                "missing_trigger_section": (
                    "[Action]\n"
                    "When = PostTransaction\n"
                    "Exec = /usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh\n",
                    "missing [Trigger] section",
                ),
                "missing_action_section": (
                    "[Trigger]\nOperation = Upgrade\nType = Path\nTarget = etc/pam.d/login\n",
                    "missing [Action] section",
                ),
                "wrong_operation": (
                    VALID_ALPM_HOOK.replace("Operation = Upgrade", "Operation = Install"),
                    "[Trigger] Operation = 'Install', expected 'Upgrade'",
                ),
                "missing_operation": (
                    VALID_ALPM_HOOK.replace("Operation = Upgrade\n", ""),
                    "[Trigger] missing Operation = Upgrade",
                ),
                "wrong_type": (
                    VALID_ALPM_HOOK.replace("Type = Path", "Type = Package"),
                    "[Trigger] Type = 'Package', expected 'Path'",
                ),
                "missing_type": (
                    VALID_ALPM_HOOK.replace("Type = Path\n", ""),
                    "[Trigger] missing Type = Path",
                ),
                "leading_slash_target": (
                    VALID_ALPM_HOOK.replace("Target = etc/pam.d/login", "Target = /etc/pam.d/login"),
                    "Target must not have a leading slash",
                ),
                "wrong_target": (
                    VALID_ALPM_HOOK.replace("Target = etc/pam.d/login", "Target = etc/pam.d/other"),
                    "[Trigger] Target = 'etc/pam.d/other', expected 'etc/pam.d/login'",
                ),
                "missing_target": (
                    VALID_ALPM_HOOK.replace("Target = etc/pam.d/login\n", ""),
                    "[Trigger] missing Target = etc/pam.d/login",
                ),
                "wrong_when": (
                    VALID_ALPM_HOOK.replace("When = PostTransaction", "When = PreTransaction"),
                    "[Action] When = 'PreTransaction', expected 'PostTransaction'",
                ),
                "missing_when": (
                    VALID_ALPM_HOOK.replace("When = PostTransaction\n", ""),
                    "[Action] missing When = PostTransaction",
                ),
                "missing_exec": (
                    VALID_ALPM_HOOK.replace(
                        "Exec = /usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh\n", ""
                    ),
                    "[Action] missing Exec = line",
                ),
                "exec_in_trigger_section": (
                    "[Trigger]\n"
                    "Operation = Upgrade\n"
                    "Type = Path\n"
                    "Target = etc/pam.d/login\n"
                    "Exec = /usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh\n"
                    "[Action]\n"
                    "When = PostTransaction\n",
                    "[Action] missing Exec = line",
                ),
                "unexpected_section": (
                    VALID_ALPM_HOOK.replace("[Trigger]", "[Triggers]"),
                    "unexpected section '[Triggers]'",
                ),
                "duplicate_trigger_section": (
                    VALID_ALPM_HOOK + "\n[Trigger]\nOperation = Upgrade\nType = Path\nTarget = etc/pam.d/login\n",
                    "duplicate [Trigger] section",
                ),
                "duplicate_action_section": (
                    VALID_ALPM_HOOK
                    + "\n[Action]\nWhen = PostTransaction\n"
                    "Exec = /usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh\n",
                    "duplicate [Action] section",
                ),
                "entry_outside_section": (
                    "Operation = Upgrade\n" + VALID_ALPM_HOOK,
                    "appears outside any section",
                ),
                "malformed_line": (
                    VALID_ALPM_HOOK.replace("[Trigger]", "[Trigger"),
                    "malformed line",
                ),
                "duplicate_target_entry": (
                    VALID_ALPM_HOOK.replace(
                        "Target = etc/pam.d/login",
                        "Target = etc/pam.d/login\nTarget = etc/pam.d/other",
                    ),
                    "[Trigger] has duplicate Target entries",
                ),
                "duplicate_when_entry": (
                    VALID_ALPM_HOOK.replace(
                        "When = PostTransaction",
                        "When = PostTransaction\nWhen = PreTransaction",
                    ),
                    "[Action] has duplicate When entries",
                ),
                "duplicate_exec_entry": (
                    VALID_ALPM_HOOK
                    + "Exec = /usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh\n",
                    "[Action] has duplicate Exec = lines",
                ),
                "malformed_key": (
                    VALID_ALPM_HOOK.replace("Type = Path", "Type = Path\nOld Type = Path"),
                    "malformed key: 'Old Type = Path'",
                ),
                "unexpected_trigger_key": (
                    VALID_ALPM_HOOK.replace("Type = Path", "Type = Path\nDepends = pam"),
                    "[Trigger] has unexpected key 'Depends'",
                ),
                "unexpected_action_key": (
                    VALID_ALPM_HOOK + "AbortOnFail = yes\n",
                    "[Action] has unexpected key 'AbortOnFail'",
                ),
                "empty_exec": (
                    VALID_ALPM_HOOK.replace("/usr/bin/sh /usr/share/lightxdm/pam/login-pacnew-note.sh", ""),
                    "[Action] Exec = is empty",
                ),
                "unclosed_quote_in_exec": (
                    VALID_ALPM_HOOK.replace("/usr/bin/sh /usr", "/usr/bin/sh '/usr"),
                    "Exec = parse failure: ",
                ),
                "exec_without_script": (
                    VALID_ALPM_HOOK.replace(" /usr/share/lightxdm/pam/login-pacnew-note.sh", ""),
                    "Exec = missing script path: /usr/bin/sh",
                ),
            }
            for name, (content, expected_error) in invalid_cases.items():
                with self.subTest(invalid_case=name):
                    hook_path.write_text(content, encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0, f"{name} unexpectedly passed")
                    self.assertIn(expected_error, proc.stderr)

    def test_altered_frozen_files_or_shared_polkit_hash_fail(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            polkit_path = root / "polkit" / "49-nopasswd.rules"
            original_polkit = polkit_path.read_bytes()
            polkit_path.write_bytes(original_polkit + b"\n// drift\n")
            proc_polkit = _run_integrity(root)
            self.assertNotEqual(proc_polkit.returncode, 0)
            self.assertIn("polkit/49-nopasswd.rules", proc_polkit.stderr)

            polkit_path.write_bytes(original_polkit)
            license_path = root / "LICENSE"
            original_license = license_path.read_bytes()
            license_path.write_bytes(original_license + b"drift")
            proc_license = _run_integrity(root)
            self.assertNotEqual(proc_license.returncode, 0)
            self.assertIn("LICENSE", proc_license.stderr)

            license_path.write_bytes(original_license)
            (root / "lib" / "common.sh").write_text("LIGHTXDM_OLD_POLKIT_HASHES=()\n", encoding="utf-8")
            proc_common = _run_integrity(root)
            self.assertNotEqual(proc_common.returncode, 0)
            self.assertIn("lib/common.sh LIGHTXDM_OLD_POLKIT_HASHES missing current frozen hash", proc_common.stderr)

            (root / "lib" / "common.sh").write_text("#!/usr/bin/env bash\n", encoding="utf-8")
            proc_no_array = _run_integrity(root)
            self.assertNotEqual(proc_no_array.returncode, 0)
            self.assertIn("lib/common.sh missing LIGHTXDM_OLD_POLKIT_HASHES=(...) array", proc_no_array.stderr)

    def test_unflagged_python_invocations_fail(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            qemu_sh = root / "tests" / "qemu-arch.sh"
            qemu_sh.write_text(
                '#!/usr/bin/env bash\npython3 "$REPO_ROOT/tests/qemu/vmtest.py"\n',
                encoding="utf-8",
            )
            proc_qemu = _run_integrity(root)
            self.assertNotEqual(proc_qemu.returncode, 0)
            self.assertIn("tests/qemu-arch.sh", proc_qemu.stderr)
            self.assertIn("vmtest.py", proc_qemu.stderr)

        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            run_sh = root / "tests" / "run.sh"
            run_sh.write_text(
                '#!/usr/bin/env bash\npython3 -m unittest discover -s "$REPO_ROOT/tests"\n',
                encoding="utf-8",
            )
            proc_unit = _run_integrity(root)
            self.assertNotEqual(proc_unit.returncode, 0)
            self.assertIn("tests/run.sh", proc_unit.stderr)
            self.assertIn("unittest", proc_unit.stderr)

        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            cases_dir = root / "tests" / "cases"
            cases_dir.mkdir(parents=True, exist_ok=True)
            (cases_dir / "bad.sh").write_text(
                "#!/usr/bin/env bash\npython3 tests/helper.py\n",
                encoding="utf-8",
            )
            # Sourced, so that only the invocation check names the file.
            (root / "tests" / "run.sh").write_text(
                "#!/usr/bin/env bash\nsource tests/cases/bad.sh\n", encoding="utf-8"
            )
            proc_cases = _run_integrity(root)
            self.assertNotEqual(proc_cases.returncode, 0)
            self.assertIn("tests/cases/bad.sh", proc_cases.stderr)

    def test_run_sh_sources_every_case_file(self):
        unsourced = "Error: tests/cases/one.sh is not sourced by tests/run.sh\n"
        missing = "Error: tests/run.sh sources a missing file: tests/cases/two.sh\n"
        cases = {
            "sourced": ("source tests/cases/one.sh\n", ""),
            "unsourced": ("", unsourced),
            "commented": ("# source tests/cases/one.sh\n", unsourced),
            "in a heredoc": ("cat <<'EOF'\nsource tests/cases/one.sh\nEOF\n", unsourced),
            "in a condition": ("if false; then\n  source tests/cases/one.sh\nfi\n", unsourced),
            "missing file": ("source tests/cases/one.sh\nsource tests/cases/two.sh\n", missing),
            "other suffix": ("source tests/cases/one.sh.bak\n", unsourced),
        }
        for name, (run_lines, stderr) in cases.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as tmpdir:
                root = Path(tmpdir)
                _create_valid_fixture(root)
                (root / "tests" / "cases").mkdir()
                (root / "tests" / "cases" / "one.sh").write_text("#!/usr/bin/env bash\n", encoding="utf-8")
                (root / "tests" / "run.sh").write_text(f"#!/usr/bin/env bash\n{run_lines}", encoding="utf-8")
                proc = _run_integrity(root)
                self.assertEqual(proc.stderr, stderr)
                self.assertEqual(proc.returncode, 1 if stderr else 0)

    def test_wrapper_path_option_and_subshell_python_invocations(self):
        bad_lines = [
            "env -u SUDO_USER python3 tests/helper.py",
            "PYTHONDONTWRITEBYTECODE=1 python3 -I -m unittest discover -s tests",
            "PYTHONDONTWRITEBYTECODE=1 python3 -E tests/helper.py",
            "PYTHONDONTWRITEBYTECODE=1 env -u PYTHONDONTWRITEBYTECODE python3 tests/helper.py",
            "PYTHONDONTWRITEBYTECODE=1 env --unset=PYTHONDONTWRITEBYTECODE python3 tests/helper.py",
            "PYTHONDONTWRITEBYTECODE=1 env -i python3 tests/helper.py",
            "command -p python3 tests/helper.py",
            "/usr/bin/python3 -m unittest discover -s tests",
            "python3 -Ximporttime tests/helper.py",
            "python3 -WBytecode tests/helper.py",
            "python3 -Wdefault:compile tests/helper.py",
            '[[ $# -gt 0 ]] && out="$(python3 tests/helper.py)"',
        ]
        for line in bad_lines:
            with self.subTest(bad_line=line):
                with tempfile.TemporaryDirectory() as tmpdir:
                    root = Path(tmpdir)
                    _create_valid_fixture(root)
                    (root / "tests" / "run.sh").write_text(f"#!/usr/bin/env bash\n{line}\n", encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0, proc.stdout)
                    self.assertIn("tests/run.sh:2:", proc.stderr)

        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            (root / "tests" / "run.sh").write_text(
                "#!/usr/bin/env bash\nout=$(python3 tests/helper.py)\n",
                encoding="utf-8",
            )
            proc_sub = _run_integrity(root)
            self.assertNotEqual(proc_sub.returncode, 0)
            err_lines = [ln for ln in proc_sub.stderr.splitlines() if "tests/run.sh:2:" in ln]
            self.assertEqual(len(err_lines), 1, proc_sub.stderr)

        good_lines = [
            'PYTHONDONTWRITEBYTECODE="1" python3 tests/helper.py',
            "PYTHONDONTWRITEBYTECODE=1 python3 -IB -m unittest discover -s tests",
            "PYTHONDONTWRITEBYTECODE=1 env -u SUDO_USER python3 tests/helper.py",
            "env -u SUDO_USER PYTHONDONTWRITEBYTECODE=1 python3 tests/helper.py",
            "command -p -v python3",
            "command -pv python3",
            'echo ok # out="$(python3 tests/helper.py)"',
        ]
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            (root / "tests" / "run.sh").write_text(
                "#!/usr/bin/env bash\n" + "\n".join(good_lines) + "\n",
                encoding="utf-8",
            )
            proc_good = _run_integrity(root)
            self.assertEqual(proc_good.returncode, 0, proc_good.stderr)

    def test_optional_tests_shell_scripts_are_scanned_for_python_invocations(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            docker_sh = root / "tests" / "docker-arch.sh"
            docker_sh.write_text("#!/usr/bin/env bash\npython3 tests/helper.py\n", encoding="utf-8")
            proc_bad = _run_integrity(root)
            self.assertNotEqual(proc_bad.returncode, 0)
            self.assertIn("tests/docker-arch.sh:2:", proc_bad.stderr)

            docker_sh.write_text("#!/usr/bin/env bash\nPYTHONDONTWRITEBYTECODE=1 python3 -B tests/helper.py\n", encoding="utf-8")
            proc_ok = _run_integrity(root)
            self.assertEqual(proc_ok.returncode, 0, proc_ok.stderr)

    def test_module_docs_list_every_lib_module(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            complete = _run_integrity(root)
            self.assertEqual(complete.returncode, 0, complete.stderr)

            (root / "lib" / "x.sh").write_text("#!/usr/bin/env bash\n", encoding="utf-8")
            undocumented = _run_integrity(root)
            self.assertNotEqual(undocumented.returncode, 0)
            self.assertIn("docs/development.md Project Structure lib/ comment does not list x.sh", undocumented.stderr)
            self.assertIn("docs/development.md Lint entries bullet does not list lib/x.sh", undocumented.stderr)
            self.assertIn("docs/development.md has no '### `lib/x.sh`' section", undocumented.stderr)
            (root / "lib" / "x.sh").unlink()

            doc = root / "docs" / "development.md"
            dropped = {
                "Project Structure lib/ comment does not list status.sh": ("common.sh, status.sh)", "common.sh)"),
                "Lint entries bullet does not list lib/status.sh": (
                    "`lib/common.sh` and `lib/status.sh` are listed",
                    "`lib/common.sh` is listed",
                ),
                "has no '### `lib/status.sh`' section": ("### `lib/status.sh`", "### lib status"),
                "Project Structure has no commented lib/ line": ("# modules sourced", "modules sourced"),
                "has no '- **Lint entries:**' bullet": ("- **Lint entries:**", "- Lint entries:"),
            }
            for expected, (old, new) in dropped.items():
                with self.subTest(expected=expected):
                    self.assertIn(old, VALID_MODULE_DOCS)
                    doc.write_text(VALID_MODULE_DOCS.replace(old, new), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertIn(f"docs/development.md {expected}", proc.stderr)
                    self.assertEqual(proc.stderr.count("docs/development.md"), 1, proc.stderr)

            # A name that matches no tracked module (mistyped or left over) fails in each list.
            ghost_heading = "\n### `lib/ghost.sh` (extracted: nothing)\n"
            ghosts = {
                "Project Structure lib/ comment": ("common.sh, status.sh)", "common.sh, status.sh, ghost.sh)"),
                "Lint entries bullet": (
                    "`lib/common.sh` and `lib/status.sh` are listed",
                    "`lib/common.sh`, `lib/status.sh` and `lib/ghost.sh` are listed",
                ),
                "### lib/ heading": (VALID_MODULE_DOCS, VALID_MODULE_DOCS + ghost_heading),
            }
            for label, (old, new) in ghosts.items():
                with self.subTest(ghost=label):
                    self.assertIn(old, VALID_MODULE_DOCS)
                    doc.write_text(VALID_MODULE_DOCS.replace(old, new), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertIn(
                        f"docs/development.md {label} names lib/ghost.sh, which is not a tracked lib module",
                        proc.stderr,
                    )
                    self.assertEqual(proc.stderr.count("docs/development.md"), 1, proc.stderr)

            with self.subTest(ghost="planned #### heading"):
                doc.write_text(VALID_MODULE_DOCS + "\n#### `lib/ghost.sh` (planned: nothing yet)\n", encoding="utf-8")
                planned = _run_integrity(root)
                self.assertEqual(planned.returncode, 0, planned.stderr)

            # A module named after the Lint entries bullet does not count as a lint entry.
            doc.write_text(
                VALID_MODULE_DOCS.replace(
                    "  in `scripts=()`", "\nSee `lib/status.sh`.\n  in `scripts=()`"
                ).replace("`lib/common.sh` and `lib/status.sh` are listed", "`lib/common.sh` is listed"),
                encoding="utf-8",
            )
            outside_bullet = _run_integrity(root)
            self.assertNotEqual(outside_bullet.returncode, 0)
            self.assertIn("Lint entries bullet does not list lib/status.sh", outside_bullet.stderr)

            doc.unlink()
            missing = _run_integrity(root)
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("Missing module documentation: docs/development.md", missing.stderr)

    def test_module_docs_function_and_caller_tables(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)

            (root / "lib" / "common.sh").write_text(
                VALID_COMMON_SH
                + "helper_a() {\n"
                "  echo ok\n"
                "}\n"
                "sub_helper() (\n"
                "  helper_a\n"
                ")\n"
                "one_line_helper() { helper_a; }\n"
                "shared_printer() {\n"
                "  echo base\n"
                "}\n",
                encoding="utf-8",
            )
            (root / "lib" / "status.sh").write_text(
                "#!/usr/bin/env bash\n"
                "dup_helper() {\n"
                "  echo install\n"
                "}\n"
                "show_status_view() {\n"
                "  _nested_fn() { echo nested; }\n"
                "  _nested_fn\n"
                "  dup_helper\n"
                "  sub_helper\n"
                "  shared_printer\n"
                "}\n"
                "indirect_target() {\n"
                "  echo dynamic\n"
                "}\n",
                encoding="utf-8",
            )
            (root / "lib" / "uninst.sh").write_text(
                "#!/usr/bin/env bash\n"
                "dup_helper() {\n"
                "  echo uninstall\n"
                "}\n"
                "uninst_run() {\n"
                "  dup_helper\n"
                "}\n",
                encoding="utf-8",
            )
            (root / "install.sh").write_text(
                '#!/usr/bin/env bash\n'
                '. "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"\n'
                '. "$(dirname "${BASH_SOURCE[0]}")/lib/status.sh"\n'
                "shared_printer() {\n"
                "  echo override\n"
                "}\n"
                "main() { install_main; }\n"
                "install_main() {\n"
                "  if [[ $sudo_ready -ne 1 && ( $shared_login -eq 1 || $EUID -eq 0 ) ]]; then\n"
                "    check_root\n"
                "  fi\n"
                "  # comment mentioning one_line_helper\n"
                "  cat <<'EOF'\n"
                "one_line_helper\n"
                "EOF\n"
                "  show_status_view\n"
                '  local fn=indirect_target; "$fn"\n'
                "}\n" + INSTALL_SH_OPTION_LINES.replace(FIXTURE_INSTALL_MAIN, ""),
                encoding="utf-8",
            )
            (root / "uninstall.sh").write_text(
                '#!/usr/bin/env bash\n'
                '. "$(dirname "${BASH_SOURCE[0]}")/lib/common.sh"\n'
                '. "$(dirname "${BASH_SOURCE[0]}")/lib/uninst.sh"\n'
                "main() {\n"
                "  shared_printer\n"
                "  uninst_run\n"
                "}\n",
                encoding="utf-8",
            )
            (root / "enable-autologin.sh").write_text(
                '#!/usr/bin/env bash\n'
                'SCRIPT_DIR="$(CDPATH=\'\' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"\n'
                '. "$SCRIPT_DIR/lib/common.sh"\n'
                "change_autologin() {\n"
                "  one_line_helper\n"
                "}\n",
                encoding="utf-8",
            )

            valid_doc = (
                """\
# Development

## Project Structure
```
lightXDM/
├── lib/                     # modules sourced (common.sh, status.sh, uninst.sh), tty1-login.sh, package-update.sh and login-check.sh
"""
                + FIXTURE_DOCS_TREE
                + """\
```

- **Lint entries:** `lib/tty1-login.sh`, `lib/package-update.sh`, `lib/login-check.sh`, `lib/common.sh`, `lib/status.sh`
  and `lib/uninst.sh` are listed
  in `scripts=()` in `lint.sh`; `lint.sh` checks each `lib/*.sh` standalone.

### `lib/common.sh` (shared helpers)

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `helper_a` | `sub_helper`, `one_line_helper` | None |
| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |
| `one_line_helper` | `change_autologin` (`enable-autologin.sh`), `tests/cases/cli.sh` | None |
| `shared_printer` | `main` (`uninstall.sh`) (`install.sh` overrides it) | None |

### `lib/status.sh` (extracted: installer status inspection)

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `dup_helper` | `show_status_view` | None |
| `show_status_view` (with nested `_nested_fn`) | `install_main` (`install.sh`, `--status`) | None |
| `indirect_target` | `install_main` (indirect) | None |

### `lib/uninst.sh` (extracted: uninstall helpers)

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `dup_helper` | `uninst_run` | None |
| `uninst_run` | `main` (`uninstall.sh`) | None |
"""
                + FIXTURE_SCRIPT_TABLES.replace("| `install_main` |", "| `main` / `shared_printer` |\n| `install_main` |")
                + """
| Function | Reason |
| --- | --- |
| `main` | None |
"""
            )
            doc = root / "docs" / "development.md"
            doc.write_text(valid_doc, encoding="utf-8")
            ok = _run_integrity(root)
            self.assertEqual(ok.returncode, 0, ok.stderr)

            # Rows that name no function or have no second column fail.
            helper_row = "| `helper_a` | `sub_helper`, `one_line_helper` | None |\n"
            for bad_row, expected in (
                ("| `helper_a` |\n", "lib/common.sh table row is missing Callers column"),
                (
                    helper_row.replace("`helper_a`", "`helper-a`"),
                    "lib/common.sh table row has invalid function name '`helper-a`'",
                ),
            ):
                with self.subTest(bad_row=bad_row):
                    self.assertIn(helper_row, valid_doc)
                    doc.write_text(valid_doc.replace(helper_row, bad_row), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertIn(expected, proc.stderr)

            # Missing row in table fails.
            with self.subTest(case="missing_row"):
                doc.write_text(
                    valid_doc.replace("| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |\n", ""),
                    encoding="utf-8",
                )
                proc = _run_integrity(root)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("lib/common.sh table is missing function 'sub_helper'", proc.stderr)

            # Extra row for a non-existent function fails.
            with self.subTest(case="extra_row"):
                doc.write_text(
                    valid_doc.replace(
                        "| `uninst_run` | `main` (`uninstall.sh`) | None |\n",
                        "| `uninst_run` | `main` (`uninstall.sh`) | None |\n| `ghost_fn` | `main` | None |\n",
                    ),
                    encoding="utf-8",
                )
                proc = _run_integrity(root)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("lib/uninst.sh table lists 'ghost_fn', which is not defined in lib/uninst.sh", proc.stderr)

            # Duplicate row for the same function fails.
            with self.subTest(case="duplicate_row"):
                dup_row = "| `uninst_run` | `main` (`uninstall.sh`) | None |\n"
                doc.write_text(valid_doc.replace(dup_row, dup_row + dup_row), encoding="utf-8")
                proc = _run_integrity(root)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("lib/uninst.sh table lists duplicate function 'uninst_run'", proc.stderr)

            # The install.sh and uninstall.sh tables are compared by name, every name of a shared row included.
            for case, old, new, expected in (
                (
                    "script_missing_row",
                    "| `run_login_mode` | None |\n",
                    "",
                    "docs/development.md install.sh table is missing function 'run_login_mode'",
                ),
                (
                    "script_missing_name",
                    "| `run_install_mode` / `usage` |",
                    "| `run_install_mode` |",
                    "docs/development.md install.sh table is missing function 'usage'",
                ),
                (
                    "script_extra_row",
                    "| `main` | None |\n",
                    "| `main` | None |\n| `gone_main` | None |\n",
                    "uninstall.sh table lists 'gone_main', which is not defined there",
                ),
                (
                    "script_extra_name_beside_nested_note",
                    "| `main` | None |\n",
                    "| `main` (with nested `_x`) / `gone_main` (with nested `_y`) | None |\n",
                    "uninstall.sh table lists 'gone_main', which is not defined there",
                ),
                (
                    "script_table_gone",
                    "#### Functions in `uninstall.sh`",
                    "#### The rest of `uninstall.sh`",
                    "docs/development.md has no '#### Functions in `uninstall.sh`' section",
                ),
            ):
                with self.subTest(case=case):
                    self.assertEqual(valid_doc.count(old), 1)
                    doc.write_text(valid_doc.replace(old, new), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertIn(expected, proc.stderr)
                    self.assertEqual(proc.stderr.count("docs/development.md"), 1, proc.stderr)

            # Both tables accept the note about nested helpers that the module tables use.
            for script, row in (("install.sh", "| `run_login_mode` | None |"), ("uninstall.sh", "| `main` | None |")):
                with self.subTest(case="script_nested_note", script=script):
                    self.assertEqual(valid_doc.count(row), 1)
                    noted = row.replace("` |", "` (with nested `_x`, `_y`) |")
                    doc.write_text(valid_doc.replace(row, noted), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertEqual(proc.returncode, 0, proc.stderr)

            # Missing caller fails (even when parenthesized file qualifier stays behind).
            with self.subTest(case="missing_caller"):
                doc.write_text(
                    valid_doc.replace(
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`install.sh`, `--status`) | None |",
                        "| `show_status_view` (with nested `_nested_fn`) | (`install.sh`, `--status`) | None |",
                    ),
                    encoding="utf-8",
                )
                proc = _run_integrity(root)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn(
                    "lib/status.sh function 'show_status_view' missing caller(s): install_main (install.sh)",
                    proc.stderr,
                )

            # Stale caller fails.
            with self.subTest(case="stale_caller"):
                doc.write_text(
                    valid_doc.replace(
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |",
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`), `install_main` (`install.sh`) | None |",
                    ),
                    encoding="utf-8",
                )
                proc = _run_integrity(root)
                self.assertNotEqual(proc.returncode, 0)
                self.assertIn("lib/common.sh function 'sub_helper' has stale caller(s): install_main", proc.stderr)

            # Indirect call requires explicit (indirect) marker, and does not hide sibling stale callers.
            with self.subTest(case="indirect_marker"):
                doc.write_text(
                    valid_doc.replace(
                        "| `indirect_target` | `install_main` (indirect) | None |",
                        "| `indirect_target` | `install_main` | None |",
                    ),
                    encoding="utf-8",
                )
                unmarked = _run_integrity(root)
                self.assertNotEqual(unmarked.returncode, 0)
                self.assertIn("lib/status.sh function 'indirect_target' has stale caller(s): install_main", unmarked.stderr)

                doc.write_text(
                    valid_doc.replace(
                        "| `indirect_target` | `install_main` (indirect) | None |",
                        "| `indirect_target` | `install_main` (`install.sh`, indirect) | None |",
                    ),
                    encoding="utf-8",
                )
                qualified = _run_integrity(root)
                self.assertEqual(qualified.returncode, 0, qualified.stderr)

                doc.write_text(
                    valid_doc.replace(
                        "| `indirect_target` | `install_main` (indirect) | None |",
                        "| `indirect_target` | `install_main` (indirect), `uninst_run` (`lib/uninst.sh`) | None |",
                    ),
                    encoding="utf-8",
                )
                with_stale_sibling = _run_integrity(root)
                self.assertNotEqual(with_stale_sibling.returncode, 0)
                self.assertIn(
                    "lib/status.sh function 'indirect_target' has stale caller(s): uninst_run",
                    with_stale_sibling.stderr,
                )
                self.assertNotIn("install_main", with_stale_sibling.stderr)

            # File-level caller patterns cover functions in matching files and fail when stale or incomplete.
            with self.subTest(case="file_pattern_callers"):
                doc.write_text(
                    valid_doc.replace(
                        "| `helper_a` | `sub_helper`, `one_line_helper` | None |",
                        "| `helper_a` | `lib/*` modules | None |",
                    ),
                    encoding="utf-8",
                )
                glob_ok = _run_integrity(root)
                self.assertEqual(glob_ok.returncode, 0, glob_ok.stderr)

                doc.write_text(
                    valid_doc.replace(
                        "| `helper_a` | `sub_helper`, `one_line_helper` | None |",
                        "| `helper_a` | `lib/*` modules, `enable-autologin.sh` | None |",
                    ),
                    encoding="utf-8",
                )
                stale_file = _run_integrity(root)
                self.assertNotEqual(stale_file.returncode, 0)
                self.assertIn("lib/common.sh function 'helper_a' has stale caller(s): enable-autologin.sh", stale_file.stderr)

            # Parenthesized caller module qualifiers verify the named module defines the caller.
            with self.subTest(case="caller_module_wrong"):
                wrong_cases = (
                    (
                        "| `uninst_run` | `main` (`uninstall.sh`) | None |",
                        "| `uninst_run` | `main` (`install.sh`) | None |",
                        "lib/uninst.sh function 'uninst_run' has stale caller(s): main (install.sh)",
                    ),
                    (
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |",
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/common.sh`) | None |",
                        "lib/common.sh function 'sub_helper' lists caller 'show_status_view' in lib/common.sh, which does not define 'show_status_view'",
                    ),
                    (
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`install.sh`, `--status`) | None |",
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`lib/status.sh`, `--status`) | None |",
                        "lib/status.sh function 'show_status_view' lists caller 'install_main' in lib/status.sh, which does not define 'install_main'",
                    ),
                    (
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |",
                        "| `sub_helper` (subshell) | `show_status_view` (`bin/lightxdm-install`) | None |",
                        "lib/common.sh function 'sub_helper' lists caller 'show_status_view' in bin/lightxdm-install, which does not define 'show_status_view'",
                    ),
                    (
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |",
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/missing.sh`) | None |",
                        "lib/common.sh function 'sub_helper' lists caller 'show_status_view' in lib/missing.sh, which does not define 'show_status_view'",
                    ),
                    (
                        "| `shared_printer` | `main` (`uninstall.sh`) (`install.sh` overrides it) | None |",
                        "| `shared_printer` | `main` (`lib/status.sh`) (`install.sh` overrides it) | None |",
                        "lib/common.sh function 'shared_printer' lists caller 'main' in lib/status.sh, which does not define 'main'",
                    ),
                )
                for old, new, expected in wrong_cases:
                    with self.subTest(row=new):
                        self.assertIn(old, valid_doc)
                        doc.write_text(valid_doc.replace(old, new), encoding="utf-8")
                        proc = _run_integrity(root)
                        self.assertNotEqual(proc.returncode, 0)
                        self.assertIn(expected, proc.stderr)

            with self.subTest(case="caller_module_valid_forms"):
                valid_cases = (
                    (
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |",
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |",
                    ),
                    (
                        "| `shared_printer` | `main` (`uninstall.sh`) (`install.sh` overrides it) | None |",
                        "| `shared_printer` | `main` (`uninstall.sh`) (`install.sh` overrides it with a keyed property printer) | None |",
                    ),
                    (
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`install.sh`, `--status`) | None |",
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`install.sh`, `--status`) | None |",
                    ),
                    (
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`install.sh`, `--status`) | None |",
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`--status`) | None |",
                    ),
                    (
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`install.sh`, `--status`) | None |",
                        "| `show_status_view` (with nested `_nested_fn`) | `install_main` (`--status`, `lib/common.sh`) | None |",
                    ),
                    (
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |",
                        "| `sub_helper` (subshell) | `show_status_view` (called during status inspection) | None |",
                    ),
                    (
                        "| `sub_helper` (subshell) | `show_status_view` (`lib/status.sh`) | None |",
                        "| `sub_helper` (subshell) | `show_status_view` (invoked via `install.sh`) | None |",
                    ),
                )
                for old, new in valid_cases:
                    with self.subTest(row=new):
                        self.assertIn(old, valid_doc)
                        doc.write_text(valid_doc.replace(old, new), encoding="utf-8")
                        proc = _run_integrity(root)
                        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_docs_tree_lists_every_tracked_doc(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            valid = _run_integrity(root)
            self.assertEqual(valid.returncode, 0, valid.stderr)

            extra = root / "docs" / "extra.md"
            extra.write_text("# Extra\n", encoding="utf-8")
            unlisted = _run_integrity(root)
            self.assertNotEqual(unlisted.returncode, 0)
            self.assertIn("docs/development.md Project Structure docs/ tree does not list docs/extra.md", unlisted.stderr)
            extra.unlink()

            entry = "│   └── development.md\n"
            doc = root / "docs" / "development.md"
            cases = {
                "docs/ tree does not list docs/development.md": (entry, ""),
                "docs/ tree names docs/ghost.md, which is not a tracked doc": (
                    entry,
                    "│   ├── development.md\n│   └── ghost.md\n",
                ),
                "has no docs/ tree": (FIXTURE_DOCS_TREE, ""),
            }
            for expected, (old, new) in cases.items():
                with self.subTest(expected=expected):
                    self.assertIn(old, VALID_MODULE_DOCS)
                    doc.write_text(VALID_MODULE_DOCS.replace(old, new), encoding="utf-8")
                    proc = _run_integrity(root)
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertIn(f"docs/development.md Project Structure {expected}", proc.stderr)

    def test_docs_tree_lists_directories_with_markdown(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            folder = root / "docs" / "measurements"
            folder.mkdir()
            guide = folder / "README.md"
            guide.write_text("# Measurements\n", encoding="utf-8")
            unlisted = _run_integrity(root)
            self.assertNotEqual(unlisted.returncode, 0)
            self.assertIn("docs/ tree does not list docs/measurements/", unlisted.stderr)

            doc = root / "docs" / "development.md"
            entry = "│   └── development.md\n"
            doc.write_text(VALID_MODULE_DOCS.replace(entry, "│   ├── measurements/\n" + entry), encoding="utf-8")
            listed = _run_integrity(root)
            self.assertEqual(listed.returncode, 0, listed.stderr)

            guide.unlink()
            missing = _run_integrity(root)
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("docs/ tree names docs/measurements/, which is not a tracked doc", missing.stderr)

    def test_doc_path_calls_name_a_tracked_doc(self):
        call = 'printf "see %s\\n" "$(doc_path {})"\n'
        cases = {
            "tracked guide": (call.format("installation.md"), False),
            "missing guide": (call.format("ghost.md"), True),
            "missing guide in quotes": (call.format('"ghost.md"'), True),
            "comment": ("# doc_path ghost.md\n", False),
            "name built at run time": (call.format('"ghost-$x.md"') + call.format('"$1"'), False),
        }
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            for rel in ("install.sh", "uninstall.sh", "lib/status.sh"):
                script = root / rel
                text = script.read_text(encoding="utf-8")
                for case, (line, fails) in cases.items():
                    with self.subTest(script=rel, case=case):
                        script.write_text(text + line, encoding="utf-8")
                        proc = _run_integrity(root)
                        expected = f"Error: {rel} names docs/ghost.md through doc_path, which is not a tracked doc\n"
                        self.assertEqual(proc.stderr, expected if fails else "")
                script.write_text(text, encoding="utf-8")

    def _assert_install_option_cases(self, cases: dict[str, tuple[str, str, str]]) -> None:
        """Apply each (file, old, new) edit to a fresh valid fixture and expect its error message."""
        for expected, (rel, old, new) in cases.items():
            with tempfile.TemporaryDirectory() as tmpdir:
                root = Path(tmpdir)
                _create_valid_fixture(root)
                path = root / rel
                text = path.read_text(encoding="utf-8")
                self.assertIn(old, text, expected)
                path.write_text(text.replace(old, new, 1), encoding="utf-8")
                proc = _run_integrity(root)
                self.assertNotEqual(proc.returncode, 0, expected)
                self.assertIn(expected, proc.stderr)

    def test_wrapped_option_calls_read_like_one_line(self):
        pam_call = 'only_options_seen --pam-only --de --dry-run; then\n    refuse_options "--pam-only changes only $LOGIN_FILE and '
        wrapped_pam_call = pam_call.replace(" --dry-run", " \\\n      --dry-run")
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            script = root / "install.sh"
            text = script.read_text(encoding="utf-8")
            for old, new in (
                ("only_options_seen --update --dry-run", "only_options_seen --update \\\n    --dry-run"),
                (pam_call, wrapped_pam_call),
                ("--autologin or --install-session.", "--autologin \\\nor --install-session."),
            ):
                self.assertIn(old, text)
                text = text.replace(old, new, 1)
            script.write_text(text, encoding="utf-8")
            proc = _run_integrity(root)
            self.assertEqual(proc.returncode, 0, proc.stderr)

        self._assert_install_option_cases(
            {
                "install.sh --pam-only refusal message names --dry-run, which its only_options_seen --pam-only call "
                "accepts": (
                    "install.sh",
                    f"{pam_call}cannot be combined with ",
                    f"{wrapped_pam_call}cannot be combined with --dry-run, ",
                ),
                "docs/cli-reference.md --dry-run bullet does not pair --newmode, which install.sh accepts with "
                "--dry-run": (
                    "install.sh",
                    "run_install_mode() {\n",
                    "run_install_mode() {\n  only_options_seen --status --json || \\\n"
                    "    only_options_seen --newmode \\\n    --dry-run\n",
                ),
            }
        )

    def test_pam_only_doc_matches_refusal_message(self):
        bullet = "--pam-only bullet"
        refusal = "cannot be combined with --autologin or"
        self._assert_install_option_cases(
            {
                f"docs/cli-reference.md {bullet} does not name --autologin, which the install.sh --pam-only "
                "refusal message names": ("docs/cli-reference.md", "`--autologin` or ", ""),
                f"docs/cli-reference.md {bullet} names --gpg-ssh, which the install.sh --pam-only refusal "
                "message does not": ("docs/cli-reference.md", "`--autologin` or", "`--autologin`, `--gpg-ssh` or"),
                "install.sh --pam-only refusal message names --de, which its only_options_seen --pam-only call "
                "accepts": ("install.sh", refusal, "cannot be combined with --autologin, --de or"),
                # A text the check starts from is gone.
                "install.sh has no only_options_seen --pam-only call": (
                    "install.sh",
                    "only_options_seen --pam-only",
                    "other_options_seen --pam-only",
                ),
                'install.sh has no refuse_options "--pam-only ..." refusal line after its only_options_seen --pam-only call': (
                    "install.sh",
                    'refuse_options "--pam-only changes',
                    'refuse_options "This changes',
                ),
                'install.sh --pam-only refusal message has no "cannot be combined with" clause': (
                    "install.sh",
                    refusal,
                    "excludes --autologin or",
                ),
                "docs/cli-reference.md has no bullet starting - `--pam-only`": (
                    "docs/cli-reference.md",
                    "- `--pam-only`",
                    "- Use `--pam-only`",
                ),
                f'docs/cli-reference.md {bullet} has no "cannot be combined with" clause': (
                    "docs/cli-reference.md",
                    "cannot be combined with `--autologin`",
                    "excludes `--autologin`",
                ),
            }
        )

    def test_dry_run_doc_lists_every_paired_mode(self):
        self._assert_install_option_cases(
            {
                "docs/cli-reference.md --dry-run bullet does not pair --guided, which install.sh accepts with "
                "--dry-run": ("docs/cli-reference.md", "`--guided`, ", ""),
                "docs/cli-reference.md --dry-run bullet pairs --doctor, which install.sh does not accept with "
                "--dry-run": ("docs/cli-reference.md", "`--update`, ", "`--update`, `--doctor`, "),
                "docs/cli-reference.md --dry-run bullet pairs --update, which install.sh does not accept with "
                "--dry-run": ("install.sh", "only_options_seen --update --dry-run;", "only_options_seen --update;"),
                "docs/cli-reference.md --dry-run bullet does not pair --newmode, which install.sh accepts with "
                "--dry-run": (
                    "install.sh",
                    "run_install_mode() {\n",
                    "run_install_mode() {\n  only_options_seen --newmode --dry-run\n",
                ),
                "install.sh has no `elif [[ -n \"$install_session\" ]]; then` line for the --install-session "
                "--dry-run row": ("install.sh", 'elif [[ -n "$install_session" ]]; then', "else"),
                'docs/cli-reference.md --dry-run bullet has no "pair `--dry-run` with ...)" clause': (
                    "docs/cli-reference.md",
                    "(or pair `--dry-run` with",
                    "(or use `--dry-run` with",
                ),
            }
        )

    def test_install_session_flags_match_across_texts(self):
        help_entry = "the install.sh --install-session help entry"
        cli = "the docs/cli-reference.md --install-session bullet"
        self._assert_install_option_cases(
            {
                f"--install-session option --wayland is missing from {help_entry}": (
                    "install.sh",
                    "<custom-id>, --wayland)",
                    "<custom-id>)",
                ),
                f"--install-session option --de is missing from {cli}": (
                    "docs/cli-reference.md",
                    "`--de <custom-id>`, ",
                    "",
                ),
                f"--install-session option --uwsm is missing from {help_entry}": (
                    "docs/cli-reference.md",
                    "`--de <custom-id>`, `--wayland`)",
                    "`--de <custom-id>`, `--wayland`, `--uwsm`)",
                ),
                'install.sh has no "  --install-session <path>" help entry': (
                    "install.sh",
                    "  --install-session <path> validate",
                    "  --install-session FILE validate",
                ),
                f'{help_entry} has no "optional ...)" clause': ("install.sh", "(optional --de", "(with --de"),
            }
        )

    def test_guided_key_options_match_across_texts(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            # The valid fixture's help entry leaves out --setup-shell and still passes.
            help_entry = INSTALL_SH_OPTION_LINES.split("  --guided", 1)[1].split("EOF", 1)[0]
            self.assertNotIn("--setup-shell", help_entry)
            valid = _run_integrity(root)
            self.assertEqual(valid.returncode, 0, valid.stderr)

        cli = "docs/cli-reference.md --guided bullet"
        features = "docs/features.md First-Run Wizard bullet"
        help_entry = "install.sh --guided help entry"
        self._assert_install_option_cases(
            {
                f"{cli} does not name --guided key option --preflight": (
                    "docs/cli-reference.md",
                    "run `--preflight` and ",
                    "",
                ),
                f"{features} does not name --guided key option --uwsm": ("docs/features.md", "`--uwsm`, ", ""),
                f"{cli} does not name --guided key option --setup-shell": (
                    "docs/cli-reference.md",
                    "`--setup-shell`, ",
                    "",
                ),
                # A longer option that starts with a key option does not name it.
                f"{cli} does not name --guided key option --setup-gpg": (
                    "docs/cli-reference.md",
                    "`--setup-gpg` and",
                    "`--setup-gpg-key` and",
                ),
                f"{features} does not name --guided key option --gpg-ssh": ("docs/features.md", " and `--gpg-ssh`", ""),
                f"{cli} does not name --guided key option --dry-run": (
                    "docs/cli-reference.md",
                    "- `--guided` (optional `--dry-run`)",
                    "- `--guided`",
                ),
                f"{help_entry} does not name --guided key option --preflight": ("install.sh", "runs --preflight, ", ""),
                f"{help_entry} does not name --guided key option --uwsm": ("install.sh", "offers --uwsm, ", "offers "),
                f"{help_entry} does not name --guided key option --setup-gpg": (
                    "install.sh",
                    "--setup-gpg and --gpg-ssh",
                    "--gpg-ssh",
                ),
                f"{help_entry} does not name --guided key option --gpg-ssh": ("install.sh", " and --gpg-ssh,", ","),
                f"{help_entry} does not name --guided key option --dry-run": (
                    "install.sh",
                    "prints a --dry-run preview",
                    "prints a preview",
                ),
            }
        )

    def test_root_rules_doc_matches_root_guards(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            valid = _run_integrity(root)
            self.assertEqual(valid.returncode, 0, valid.stderr)

        rules = "docs/cli-reference.md Root and user rules"
        self._assert_install_option_cases(
            {
                # The row-1 guard loses its --dry-run exemption, so the doc's `--recover --dry-run` is stale.
                f"{rules} lists `--recover --dry-run` as root-exempt, which the root-refused rule of --recover "
                "forbids": ("install.sh", "if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then", "if [[ $EUID -eq 0 ]]; then"),
                f"{rules} does not name --newmode": (
                    "install.sh",
                    "run_install_mode() {\n",
                    'run_install_mode() {\n  if [[ $EUID -eq 0 ]]; then\n    log "Do not run --newmode as root."\n  fi\n',
                ),
                "install.sh run_install_mode has a $EUID -eq 0 guard that matches no root rule: "
                "if [[ $EUID -eq 0 && $x -eq 1 ]]; then": (
                    "install.sh",
                    "run_install_mode() {\n",
                    "run_install_mode() {\n  if [[ $EUID -eq 0 && $x -eq 1 ]]; then\n    return 1\n  fi\n",
                ),
                "install.sh run_guided_wizard has no `if ! run_preflight_checks; then` root guard for --guided": (
                    "install.sh",
                    "if ! run_preflight_checks; then",
                    "if ! true; then",
                ),
                f"{rules} does not name --list-packages": ("docs/cli-reference.md", "`--list-packages`, ", ""),
                f"{rules} does not name --status": ("docs/cli-reference.md", "`--help`, `--status`, ", "`--help`, "),
                f"{rules} lists `--list-packages` as root-refusing, which the no-check rule of --list-packages forbids": (
                    "docs/cli-reference.md", "`--session-log` refuses root", "`--session-log` and `--list-packages` refuse root",
                ),
                f"{rules} lists `--session-log` as root-exempt, which the root-refused rule of --session-log "
                "forbids": (
                    "docs/cli-reference.md",
                    "work without the root check; `--session-log` refuses root;",
                    "and `--session-log` work without the root check;",
                ),
                f"{rules} names --recover, which matches no root guard": (
                    "install.sh",
                    "  if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then\n"
                    '    log "Do not run --recover as root or with sudo; run it as the user who logs in."\n  fi\n',
                    "",
                ),
                f"{rules} does not list `--recover --dry-run` as root-exempt (regular-user rule)": (
                    "docs/cli-reference.md",
                    "`--recover --dry-run`, ",
                    "",
                ),
                "docs/cli-reference.md has no ## Root and user rules section": (
                    "docs/cli-reference.md",
                    "## Root and user rules",
                    "## Root rules",
                ),
                "install.sh and lib/*.sh define run_login_mode 0 times, not once": (
                    "install.sh",
                    "run_login_mode() {",
                    "login_mode() {",
                ),
            }
        )

    def test_doc_citations_use_function_anchors_outside_dated_records(self):
        dated = "<!-- dated-record: line numbers as of the commit that wrote it -->\n{}\n<!-- /dated-record -->\n"
        cases = {
            "valid anchors": ("`helper_a` (`install.sh`) and `HELPER_SETTING` (`install.sh`).", None),
            "missing function": (
                "`gone_helper` (`install.sh`).",
                "anchor `gone_helper` (`install.sh`) names no function",
            ),
            "function in another file": (
                "`helper_a` (`uninstall.sh`).",
                "anchor `helper_a` (`uninstall.sh`) names no function",
            ),
            "valid citations with in": (
                "`helper_a` in `install.sh`, `py_helper` in\n`tests/helper.py`, `PyCase` (`tests/helper.py`), "
                "`test_row` in `tests/helper.py`, `PY_LIMIT` in `tests/helper.py` and `any_key` in `README.md`.",
                None,
            ),
            "renamed function cited with in": (
                "`gone_helper` in\n`install.sh`.",
                "anchor `gone_helper` (`install.sh`) names no function",
            ),
            "renamed Python function": (
                "`gone_helper` in `tests/helper.py`.",
                "anchor `gone_helper` (`tests/helper.py`) names no function",
            ),
            "Python local variable": (
                "`local_name` (`tests/helper.py`).",
                "anchor `local_name` (`tests/helper.py`) names no function",
            ),
            "file moved away": (
                "`helper_a` (`lib/moved.sh`).",
                "anchor `helper_a` (`lib/moved.sh`) names an untracked file",
            ),
            "stray path citation": (
                "See `lib/common.sh:5`.",
                "line-number citation `lib/common.sh:5` outside a dated record",
            ),
            "stray bare citation": ("See `:5-7`.", "line-number citation `:5-7` outside a dated record"),
            "citations inside a dated record": (dated.format("See `lib/common.sh:5` and `:6`."), None),
            "unclosed dated record": (
                "<!-- dated-record: line numbers as of the commit that wrote it -->\nSee `:5`.",
                "dated record is never closed",
            ),
            "dated record inside another": (
                dated.format("<!-- dated-record: a second one -->"),
                "dated record opened inside the one at line ",
            ),
            "close without a dated record": (
                "<!-- /dated-record -->",
                "<!-- /dated-record --> without an open dated record",
            ),
        }
        for label, (snippet, expected) in cases.items():
            with self.subTest(label):
                with tempfile.TemporaryDirectory() as tmpdir:
                    root = Path(tmpdir)
                    _create_valid_fixture(root)
                    install = root / "install.sh"
                    install.write_text(
                        install.read_text(encoding="utf-8") + "HELPER_SETTING=1\nhelper_a() {\n  :\n}\n",
                        encoding="utf-8",
                    )
                    (root / "tests" / "helper.py").write_text(
                        "PY_LIMIT: int = 1\n\n\n"
                        "def py_helper():\n    local_name = PY_LIMIT\n    return local_name\n\n\n"
                        "class PyCase:\n    def test_row(self):\n        pass\n",
                        encoding="utf-8",
                    )
                    doc = root / "docs" / "development.md"
                    valid_doc = VALID_MODULE_DOCS.replace("| `install_main` |", "| `helper_a` |\n| `install_main` |")
                    doc.write_text(valid_doc + f"\n{snippet}\n", encoding="utf-8")
                    proc = _run_integrity(root)
                    if expected is None:
                        self.assertEqual(proc.returncode, 0, proc.stderr)
                    else:
                        self.assertNotEqual(proc.returncode, 0)
                        self.assertIn(expected, proc.stderr)

    @unittest.skipUnless(shutil.which("git"), "git required for checkout fixture")
    def test_bytecode_artifacts_fail_unless_excluded(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            _init_fixture_git(root)
            (root / ".git" / "__pycache__").mkdir(parents=True)
            (root / ".planwright" / "__pycache__").mkdir(parents=True)
            (root / ".qb" / "__pycache__").mkdir(parents=True)
            proc_clean = _run_integrity(root)
            self.assertEqual(proc_clean.returncode, 0, proc_clean.stderr)

            bad_cache = root / "tests" / "__pycache__"
            bad_cache.mkdir(parents=True)
            proc_empty = _run_integrity(root)
            self.assertNotEqual(proc_empty.returncode, 0)
            self.assertIn("Unexpected __pycache__ directory present: tests/__pycache__", proc_empty.stderr)

            (bad_cache / "stale.pyc").write_bytes(b"pyc")
            proc_dirty = _run_integrity(root)
            self.assertNotEqual(proc_dirty.returncode, 0)
            self.assertIn("__pycache__", proc_dirty.stderr)
            self.assertIn(".pyc", proc_dirty.stderr)

    def test_bytecode_artifacts_ignored_local_dirs_pass(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            (root / "work" / "__pycache__").mkdir(parents=True)
            (root / ".remember" / "__pycache__").mkdir(parents=True)
            proc_clean = _run_integrity(root)
            self.assertEqual(proc_clean.returncode, 0, proc_clean.stderr)

            bad_cache = root / "tests" / "__pycache__"
            bad_cache.mkdir(parents=True)
            (bad_cache / "stale.pyc").write_bytes(b"pyc")
            proc_dirty = _run_integrity(root)
            self.assertNotEqual(proc_dirty.returncode, 0)
            self.assertIn("__pycache__", proc_dirty.stderr)
            self.assertIn(".pyc", proc_dirty.stderr)

        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            _create_valid_fixture(root)
            deep_cache = root / "tests" / "work" / "__pycache__"
            deep_cache.mkdir(parents=True)
            (deep_cache / "stale.pyc").write_bytes(b"pyc")
            proc_deep = _run_integrity(root)
            self.assertNotEqual(proc_deep.returncode, 0)
            self.assertIn("__pycache__", proc_deep.stderr)
            self.assertIn(".pyc", proc_deep.stderr)


if __name__ == "__main__":
    unittest.main()
