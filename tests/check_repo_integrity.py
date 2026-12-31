#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
"""Validate lightXDM packaging manifests, frozen SHA-256 files, bytecode-free Python calls, and module docs."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from fnmatch import fnmatchcase
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import shlex
import subprocess
import sys
from urllib.parse import unquote

FROZEN_POLKIT_PATH = "polkit/49-nopasswd.rules"
FROZEN_POLKIT_SHA256 = "5f0b2207f050dd9f56f748c54cb2956abbc894f5bb85aecc47cdbee230316b2a"

FROZEN_LICENSE_PATH = "LICENSE"
FROZEN_LICENSE_SHA256 = "3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986"

MANDATORY_COPY_SOURCES = {
    "bin": "usr/bin",
    "dotfiles": "usr/share/$pkgname/dotfiles",
    "pam": "usr/share/$pkgname/pam",
    "initcpio": "usr/share/$pkgname/initcpio",
    "lib": "usr/share/$pkgname/lib",
    "alpm": "usr/share/libalpm/hooks",
    "docs": "usr/share/doc/$pkgname/docs",
}
LAUNCHER_SCRIPTS = {
    "lightxdm-install": "install.sh",
    "lightxdm-update": "install.sh",
    "lightxdm-uninstall": "uninstall.sh",
    "lightxdm-autologin": "enable-autologin.sh",
}
MANDATORY_POST_PACKAGE_FILES = set(LAUNCHER_SCRIPTS.values()) | {"README.md", FROZEN_LICENSE_PATH}
# aurgen's source filter drops hidden files and docs; package.keep must re-admit these paths.
# A trailing slash makes aurgen keep a directory prefix, so "docs" alone would keep nothing.
MANDATORY_KEEP_ENTRIES = ("README.md", "docs/", "dotfiles/")


@dataclass(frozen=True)
class AlpmHook:
    source: str
    destination: str
    trigger: dict[str, tuple[str, ...]]
    when: str
    script_dir: str
    needs_targets: bool = False


ALPM_HOOKS = (
    AlpmHook(
        "alpm/lightxdm-login-pacnew.hook",
        "/usr/share/libalpm/hooks/lightxdm-login-pacnew.hook",
        {"Operation": ("Upgrade",), "Type": ("Path",), "Target": ("etc/pam.d/login",)},
        "PostTransaction",
        "pam",
    ),
    AlpmHook(
        "alpm/zzz-lightxdm-update.hook",
        "/usr/share/libalpm/hooks/zzz-lightxdm-update.hook",
        {"Operation": ("Install", "Upgrade"), "Type": ("Package",), "Target": ("lightxdm",)},
        "PostTransaction",
        "lib",
    ),
    AlpmHook(
        "alpm/zzzz-lightxdm-login-check.hook",
        "/usr/share/libalpm/hooks/zzzz-lightxdm-login-check.hook",
        {
            "Operation": ("Install", "Upgrade", "Remove"),
            "Type": ("Path",),
            "Target": (
                "usr/lib/security/*",
                "usr/lib/lib*.so.*",
                "usr/lib/pam.d/*",
                "etc/pam.d/*",
                "etc/shells",
                "usr/bin/?*",
                "!usr/bin/lightxdm-*",
                "usr/lib/Xorg",
                "usr/share/wayland-sessions/*",
                "usr/share/xsessions/*",
            ),
        },
        "PostTransaction",
        "lib",
        needs_targets=True,
    ),
)
ALPM_HOOK_ACTION_KEYS = {"Description", "When", "Exec", "Depends", "NeedsTargets"}

CONDITIONAL_MAPPINGS = {
    "man": "usr/share/man/man1",
    "completions/bash": "usr/share/bash-completion/completions",
    "completions/zsh": "usr/share/zsh/site-functions",
    "completions/fish": "usr/share/fish/vendor_completions.d",
}

SHELL_INTERPRETERS = {"sh", "/bin/sh", "/usr/bin/sh", "bash", "/bin/bash", "/usr/bin/bash"}
PYTHON_BIN_RE = re.compile(r"^python(?:3(?:\.\d+)?)?$")
SHELL_WORDS_TAKE_VALUE = {"-W", "-X", "-Q"}
ENV_OPTIONS_TAKE_VALUE = {"-u", "--unset", "-C", "--chdir", "-S", "--split-string", "-a", "--argv0"}
TOP_KEY_RE = re.compile(r"^([A-Za-z0-9_.-]+):\s*(?:#.*)?$")
CHILD_KEY_RE = re.compile(r"^([A-Za-z0-9_.-]+):\s*(.*)$")
LIST_ITEM_RE = re.compile(r"^-\s+(.*)$")
HEREDOC_RE = re.compile(r"(?<!<)<<(-?)\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\2")
MARKDOWN_LINK_RE = re.compile(r"\]\(([^)\s]+)")
MARKDOWN_IMAGE_RE = re.compile(r"!\[[^\]]*\]\(([^)\s]+)")
HTML_IMAGE_RE = re.compile(r"""<img\b[^>]*?\ssrc\s*=\s*["']([^"']+)["']""", re.IGNORECASE)
MARKDOWN_FENCE_RE = re.compile(
    r"^[ \t]*(`{3,}|~{3,})[^`\n]*\n.*?(?:^[ \t]*\1[`~]*[ \t]*$|\Z)",
    re.MULTILINE | re.DOTALL,
)
MARKDOWN_HEADING_RE = re.compile(r"^ {0,3}#{1,6}[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$", re.MULTILINE)
URL_SCHEME_RE = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*:")
LAUNCHER_TARGET_RE = re.compile(
    r'^[ \t]*(?:exec[ \t]+bash|source|\.)[ \t]+"\$\{LIGHTXDM_DIR:-(/[^}\n]+)\}/([^"\n]+)"', re.MULTILINE
)
# The two ways entry scripts load a module: beside the script, or from SCRIPT_DIR.
SOURCED_LIB_RE = re.compile(
    r'^[ \t]*(?:\.|source)[ \t]+"(?:\$\(dirname (?:-- )?"\$\{BASH_SOURCE\[0\]\}"\)|\$\{?SCRIPT_DIR\}?)/lib/([A-Za-z0-9_][A-Za-z0-9_./-]*\.sh)"'
)
# Unindented only: a source line inside a function or a condition may never run.
CASE_SOURCE_RE = re.compile(r"source[ \t]+(tests/cases/[^\s;]+\.sh)(?=[\s;]|$)")
# The script that the login files run themselves, by its path in the package.
LOGIN_SCRIPT_RE = re.compile(r"\bguard=(/usr/share/\S+\.sh)")
MODULE_DOCS_PATH = "docs/development.md"
# lib/x11-startup.sh renders the bundled X11 launchers rather than holding functions extracted from
# install.sh, so the "Script modules" text describes it instead of a heading of its own.
# agetty and pacman run tty1-login.sh, package-update.sh and login-check.sh as programs.
MODULE_DOCS_NO_HEADING = {"x11-startup.sh", "tty1-login.sh", "package-update.sh", "login-check.sh"}
STRUCTURE_LIB_LINE_RE = re.compile(r"^\W*lib/\s+#(.*)$")
MODULE_NAME_RE = re.compile(r"[A-Za-z0-9_.-]+\.sh")
DOCS_TREE_LINE_RE = re.compile(r"^[│ ]*[├└]── docs/(?:\s+#.*)?$")
DOCS_TREE_ENTRY_RE = re.compile(r"^│   [├└]── (.+?)(?:\s+#.*)?$")
# A literal guide name given to doc_path (lib/common.sh).
DOC_PATH_CALL_RE = re.compile(r"""(?<![\w${-])doc_path[ \t]+["']?([\w./-]+)(?=["')\s;]|$)""")
TREE_PREFIX_RE = re.compile(r"^[│├└─ ]*")
LINT_ENTRY_MODULE_RE = re.compile(r"`lib/([A-Za-z0-9_.-]+\.sh)`")
MODULE_HEADING_RE = re.compile(r"^### `lib/([A-Za-z0-9_.-]+\.sh)`")
SCRIPT_TABLE_HEADING_RE = re.compile(r"^#### Functions in `(install\.sh|uninstall\.sh)`")
PROD_ENTRY_SCRIPTS = ("install.sh", "uninstall.sh", "enable-autologin.sh")
PROD_MODULE_PATH_RE = re.compile(r"^(?:lib/[A-Za-z0-9_-][A-Za-z0-9_./-]*\.sh|bin/[A-Za-z0-9_-][A-Za-z0-9_./-]*)$")
ANY_HEADING_RE = re.compile(r"^#{1,6}\s")
DOC_DATED_OPEN_RE = re.compile(r"^<!-- dated-record\b.*-->$")
DOC_DATED_CLOSE = "<!-- /dated-record -->"
DOC_LINE_CITATION_RE = re.compile(
    r"`[A-Za-z0-9_./-]*:\d+(?:-\d+)?(?:,:?\d+(?:-\d+)?)*`"
    r"|(?<![\w/.-])(?:[\w.-]+/)*[\w.-]+\.(?:sh|py|md|tsv|fish):\d+"
)
DOC_ANCHOR_RE = re.compile(
    r"`([A-Za-z_][A-Za-z0-9_-]*)`\s+(?:\(`([A-Za-z0-9_./-]+)`[),;]|in\s+`([A-Za-z0-9_./-]+)`)"
)
# What a citation may name, by the suffix of the cited file.
DOC_ANCHOR_DEF_RES = {
    ".sh": re.compile(
        r"^[ \t]*([A-Za-z_][A-Za-z0-9_-]*)[ \t]*\(\)[ \t]*[{(]|^[ \t]*([A-Za-z_][A-Za-z0-9_]*)=", re.MULTILINE
    ),
    ".py": re.compile(
        r"^[ \t]*(?:async[ \t]+)?(?:def|class)[ \t]+([A-Za-z_][A-Za-z0-9_]*)"
        r"|^([A-Za-z_][A-Za-z0-9_]*)[ \t]*(?::[^=\n]+)?=(?!=)",
        re.MULTILINE,
    ),
}
FUNC_DEF_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)[ \t]*\(\)[ \t]*[{(](.*)$")
NESTED_FUNC_DEF_RE = re.compile(r"^[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*\(\)[ \t]*[{(](.*)$")
SHELL_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
SHELL_ASSIGN_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
CMD_PREFIX_KEYWORDS = {"!", "if", "elif", "while", "until", "then", "do", "else", "{", "time"}
BACKTICK_SPAN_RE = re.compile(r"`([^`]+)`")
NESTED_HELPERS_NOTE_RE = re.compile(r"\(with nested [^)]*\)")
INDIRECT_MARKER_RE = re.compile(r"\((?:[^()]*,\s*)?indirect(?:\b[^()]*)?\)")
TABLE_SEP_RE = re.compile(r"^\|(?:\s*:?-{3,}:?\s*\|)+\s*$")
HOOK_SECTION_RE = re.compile(r"^\[([^\[\]]+)\]$")
HOOK_KEY_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_-]*$")
ONLY_OPTIONS_CALL_RE = re.compile(r"\bonly_options_seen((?:[ \t]+--[A-Za-z0-9][A-Za-z0-9-]*)+)")
LONG_OPTION_RE = re.compile(r"--[A-Za-z0-9][A-Za-z0-9-]*")
COMBINE_CLAUSE = "cannot be combined with"
PAM_ONLY_BULLET = "- `--pam-only`"
DRY_RUN_BULLET = "- `--dry-run`"
DRY_RUN_PAIR_CLAUSE = "pair `--dry-run` with"
# Modes that accept --dry-run without an only_options_seen call, each pinned by a line of install.sh.
DRY_RUN_ANCHORED_MODES = {
    "--set-owner": "--set-owner takes only the account name and optional --dry-run.",
    "--guided": "--guided takes only optional --dry-run.",
    "--verify-session --sync-env": "$((1 + json_output + sync_env + dry_run))",
    "--install-session": 'elif [[ -n "$install_session" ]]; then',
}
# Modes that share one only_options_seen call, because they go together in one command.
JOINT_MODES = {"--autostart-delay", "--crash-window", "--session-journal"}
CLI_DOC_PATH = "docs/cli-reference.md"
FEATURES_DOC_PATH = "docs/features.md"
# Options every --guided text must name; the install.sh help entry may leave out GUIDED_HELP_EXEMPT.
GUIDED_KEY_OPTIONS = ("--preflight", "--uwsm", "--setup-shell", "--setup-gpg", "--gpg-ssh", "--dry-run")
GUIDED_HELP_EXEMPT = "--setup-shell"
ROOT_RULES_HEADING = "## Root and user rules"
ROOT_CLAUSE_SPLIT_RE = re.compile(r";|, while ")
ROOT_GUARD_LOG_RE = re.compile(r'^log "Do not run (--[A-Za-z0-9][A-Za-z0-9-]*(?:(?:, | or )--[A-Za-z0-9][A-Za-z0-9-]*)*)')
ROOT_REQUIRED, ROOT_EXEMPT, ROOT_REFUSING = "root-required", "root-exempt", "root-refusing"
# Per root rule: the doc forms (class, variant) it requires and the ones it forbids; variant "" is the
# plain mode, None forbids every variant.
ROOT_RULE_KINDS: dict[str, tuple[set[tuple[str, str]], set[tuple[str, str | None]]]] = {
    "regular-user": ({(ROOT_REFUSING, ""), (ROOT_EXEMPT, "--dry-run")}, {(ROOT_REQUIRED, None), (ROOT_EXEMPT, "")}),
    "root-refused": ({(ROOT_REFUSING, "")}, {(ROOT_REQUIRED, None), (ROOT_EXEMPT, None)}),
    "dotfile-updates": (
        {(ROOT_REFUSING, ""), (ROOT_EXEMPT, "diff"), (ROOT_EXEMPT, "--dry-run")},
        {(ROOT_REQUIRED, None), (ROOT_EXEMPT, "")},
    ),
    "root-required": (
        {(ROOT_REQUIRED, ""), (ROOT_EXEMPT, "--dry-run")},
        {(ROOT_REFUSING, None), (ROOT_EXEMPT, ""), (ROOT_REQUIRED, "--dry-run")},
    ),
    "guided": ({(ROOT_REFUSING, ""), (ROOT_REFUSING, "--dry-run")}, {(ROOT_REQUIRED, None), (ROOT_EXEMPT, None)}),
    "install": ({(ROOT_EXEMPT, "")}, {(ROOT_REQUIRED, None)}),
    "no-check": ({(ROOT_EXEMPT, "")}, {(ROOT_REQUIRED, None), (ROOT_REFUSING, None)}),
    "doctor": (set(), {(ROOT_REQUIRED, None)}),
}
# run_install_mode guards whose next line is `log "Do not run --<mode>[, --<mode>][ or --<mode>]`, and the rule each sets.
ROOT_GUARD_PATTERNS = {
    "if [[ $EUID -eq 0 && $dry_run -eq 0 ]]; then": "regular-user",
    "if [[ $EUID -eq 0 ]]; then": "root-refused",
    'if [[ -n "$dotfile_updates" && $EUID -eq 0 && $dry_run -eq 0 && "$dotfile_updates" != diff ]]; then': (
        "dotfile-updates"
    ),
}
# Rules pinned by an anchor: (function, consecutive guard line fragments in its body, {mode: rule}).
ROOT_RULE_ANCHORS: tuple[tuple[str, tuple[str, ...], dict[str, str]], ...] = (
    (
        "run_install_mode",
        ("if [[ $dry_run -eq 0 && ( $EUID -eq 0 || $shared_login -eq 1 ) ]]; then",),
        {"--update": "regular-user"},
    ),
    ("run_login_mode", ("if [[ $preview -eq 0 ]]; then", "check_root"), {"--login-mode": "regular-user"}),
    (
        "install_main",
        ("if [[ $sudo_ready -ne 1 && ( $shared_login -eq 1 || $EUID -eq 0 ) ]]; then",),
        {"--pam-only": "regular-user", "--install-session": "regular-user", "--dry-run": "install"},
    ),
    ("set_machine_owner", ("if [[ $EUID -ne 0 ]]; then",), {"--set-owner": "root-required"}),
    (
        "run_preflight_checks",
        ("if [[ $EUID -eq 0 ]]; then", '"User/sudo" "fail"'),
        {"--preflight": "root-refused"},
    ),
    ("run_guided_wizard", ("if ! run_preflight_checks; then",), {"--guided": "guided"}),
)
ROOT_CHECK_FREE_MODES = ("--help", "--status", "--list-sessions", "--list-packages", "--shell-snippet")


def _strip_yaml_comment(raw: str) -> str:
    """Strip an unquoted trailing YAML comment and surrounding matching quotes."""
    in_quote: str | None = None
    out: list[str] = []
    i = 0
    while i < len(raw):
        ch = raw[i]
        if in_quote is None:
            if ch in ("'", '"'):
                in_quote = ch
                out.append(ch)
            elif ch == "#" and (i == 0 or raw[i - 1].isspace()):
                break
            else:
                out.append(ch)
        else:
            out.append(ch)
            if ch == "\\" and in_quote == '"' and i + 1 < len(raw):
                i += 1
                out.append(raw[i])
            elif ch == in_quote:
                in_quote = None
        i += 1
    cleaned = "".join(out).strip()
    if len(cleaned) >= 2 and cleaned[0] == cleaned[-1] and cleaned[0] in ("'", '"'):
        return cleaned[1:-1]
    return cleaned


def parse_aurgen_yaml(yaml_path: Path) -> tuple[dict[str, dict[str, str]], dict[str, dict[str, list[str]]]]:
    """Parse scalar fields and flow or block lists by section and key."""
    sections: dict[str, dict[str, str]] = {}
    section_lists: dict[str, dict[str, list[str]]] = {}

    current_section: str | None = None
    section_child_indent: int | None = None
    active_list_key: str | None = None
    active_list_indent: int | None = None

    for raw_line in yaml_path.read_text(encoding="utf-8").splitlines():
        if not raw_line.strip() or raw_line.lstrip().startswith("#"):
            continue
        indent = len(raw_line) - len(raw_line.lstrip(" "))
        stripped = raw_line.strip()

        if indent == 0:
            match = TOP_KEY_RE.match(stripped)
            if match:
                current_section = match.group(1)
                sections.setdefault(current_section, {})
                section_lists.setdefault(current_section, {})
                section_child_indent = None
                active_list_key = None
                active_list_indent = None
            continue

        if current_section is None:
            continue

        if section_child_indent is None or indent < section_child_indent:
            section_child_indent = indent

        if active_list_key is not None and active_list_indent is not None and indent > active_list_indent:
            list_match = LIST_ITEM_RE.match(stripped)
            if list_match:
                section_lists[current_section][active_list_key].append(_strip_yaml_comment(list_match.group(1)))
                continue

        if indent == section_child_indent:
            active_list_key = None
            active_list_indent = None
            child_match = CHILD_KEY_RE.match(stripped)
            if child_match:
                key, val = child_match.group(1), child_match.group(2)
                cleaned_val = _strip_yaml_comment(val)
                if cleaned_val == "":
                    active_list_key = key
                    active_list_indent = indent
                    section_lists[current_section].setdefault(key, [])
                elif val.startswith("[") and (items := _parse_flow_list(cleaned_val)) is not None:
                    section_lists[current_section][key] = items
                else:
                    sections[current_section][key] = cleaned_val

    return sections, section_lists


def _parse_flow_list(raw: str) -> list[str] | None:
    """Parse a one-line YAML flow list like "[a, 'b', c/]"; return None if raw is not one."""
    text = raw.strip()
    if not (text.startswith("[") and text.endswith("]")):
        return None
    items: list[str] = []
    for part in text[1:-1].split(","):
        item = part.strip()
        if len(item) >= 2 and item[0] == item[-1] and item[0] in ("'", '"'):
            item = item[1:-1]
        if item:
            items.append(item)
    return items


def _extract_post_package_sources(commands: list[str]) -> list[str]:
    """Extract repo-relative source file operands from package.post_package install commands."""
    sources: list[str] = []
    for cmd in commands:
        try:
            tokens = shlex.split(cmd)
        except ValueError:
            tokens = cmd.split()
        if not tokens:
            continue
        i = 1 if tokens[0] == "install" else 0
        skip_next = False
        while i < len(tokens):
            tok = tokens[i]
            if skip_next:
                skip_next = False
                i += 1
                continue
            if tok in ("-t", "--target-directory", "-m", "-o", "-g"):
                skip_next = True
                i += 1
                continue
            if tok.startswith("-"):
                i += 1
                continue
            if tok.startswith("$pkgdir") or tok.startswith("${pkgdir}") or tok.startswith("/"):
                i += 1
                continue
            sources.append(tok)
            i += 1
    return sources


def _is_safe_rel_path(rel_path: str) -> bool:
    if not rel_path or rel_path.startswith("/"):
        return False
    parts = PurePosixPath(rel_path).parts
    return bool(parts) and all(part not in ("", ".", "..") for part in parts)


def _package_source_files(root: Path) -> set[Path]:
    """List tracked files still present in a checkout, or the files supplied in a release tree."""
    if (root / ".git").exists():
        tracked = subprocess.check_output(["git", "ls-files", "-z"], cwd=root)
        paths = (root / name for name in os.fsdecode(tracked).split("\0") if name)
    else:
        paths = root.rglob("*")
    return {path.relative_to(root) for path in paths if path.is_file()}


def check_aurgen_manifest(
    root: Path, errors: list[str]
) -> tuple[dict[str, str], dict[str, str] | None]:
    """Validate aur/aurgen.install.yaml and return the copy destinations and installed files."""
    yaml_path = root / "aur" / "aurgen.install.yaml"
    if not yaml_path.is_file():
        errors.append("Missing packaging manifest: aur/aurgen.install.yaml")
        return {}, None

    sections, section_lists = parse_aurgen_yaml(yaml_path)
    package_lists = section_lists.get("package", {})
    post_package = package_lists.get("post_package", [])
    pkgname = sections.get("package", {}).get("name", "lightxdm")

    # Copy sections are top-level sections defining BOTH source: and destination:.
    copy_sections: dict[str, dict[str, str]] = {
        name: fields
        for name, fields in sections.items()
        if "source" in fields and "destination" in fields
    }

    copy_rules: dict[str, tuple[str, list[str]]] = {}
    for sec_name, fields in copy_sections.items():
        src_rel = fields["source"].rstrip("/")
        dest_rel = fields["destination"].rstrip("/")
        if not _is_safe_rel_path(src_rel):
            errors.append(f"aur/aurgen.install.yaml section '{sec_name}' has invalid source path: {fields['source']!r}")
            continue
        if not dest_rel:
            errors.append(f"aur/aurgen.install.yaml section '{sec_name}' has empty destination")
            continue
        if not (root / src_rel).is_dir():
            errors.append(f"aur/aurgen.install.yaml section '{sec_name}' source directory missing: {src_rel}")
        if src_rel in copy_rules:
            errors.append(f"aur/aurgen.install.yaml has duplicate copy source: {src_rel}")
        if "exclude" in fields:
            errors.append(f"aur/aurgen.install.yaml section '{sec_name}' exclude is not a list: {fields['exclude']!r}")
        copy_rules[src_rel] = dest_rel, section_lists[sec_name].get("exclude", [])

    for req_src, expected_dest in MANDATORY_COPY_SOURCES.items():
        if req_src not in copy_rules:
            errors.append(f"aur/aurgen.install.yaml missing mandatory copy section for source: {req_src}")
        elif (actual_dest := copy_rules[req_src][0]) != expected_dest:
            errors.append(f"aur/aurgen.install.yaml maps '{req_src}' to '{actual_dest}', expected '{expected_dest}'")

    for opt_src, expected_dest in CONDITIONAL_MAPPINGS.items():
        if (root / opt_src).is_dir():
            if opt_src not in copy_rules:
                errors.append(
                    f"Optional directory '{opt_src}' exists on disk but has no copy section in aur/aurgen.install.yaml"
                )
            elif (actual_dest := copy_rules[opt_src][0]) != expected_dest:
                errors.append(
                    f"aur/aurgen.install.yaml maps '{opt_src}' to '{actual_dest}', expected '{expected_dest}'"
                )

    try:
        package_files = _package_source_files(root)
    except (OSError, subprocess.CalledProcessError) as exc:
        errors.append(f"Cannot list package source files: {exc}")
        return {}, None

    post_sources = _extract_post_package_sources(post_package)
    for req_file in sorted(MANDATORY_POST_PACKAGE_FILES):
        if req_file not in post_sources:
            errors.append(f"aur/aurgen.install.yaml package.post_package missing target: {req_file}")
    for src_file in post_sources:
        if Path(src_file) not in package_files:
            errors.append(f"aur/aurgen.install.yaml package.post_package references missing file: {src_file}")

    keep_entries = package_lists.get("keep")
    if keep_entries is None:
        keep_raw = sections.get("package", {}).get("keep")
        if keep_raw is not None:
            errors.append(f"aur/aurgen.install.yaml package.keep is not a list: {keep_raw!r}")
        else:
            errors.append(
                "aur/aurgen.install.yaml package.keep is missing; aurgen's source filter would drop "
                + ", ".join(MANDATORY_KEEP_ENTRIES)
            )
    else:
        for req_entry in MANDATORY_KEEP_ENTRIES:
            if req_entry not in keep_entries:
                errors.append(f"aur/aurgen.install.yaml package.keep missing entry: {req_entry}")

    installs = check_installed_paths(root, pkgname, package_files, copy_rules, post_package, errors)

    destinations = {
        src: "/" + dest.replace("${pkgname}", pkgname).replace("$pkgname", pkgname).strip("/")
        for src, (dest, _) in copy_rules.items()
    }
    return destinations, installs


def _extract_sourced_lib_modules(script_path: Path) -> list[str]:
    """Extract repo-relative lib/*.sh paths sourced by a shell entry script."""
    if not script_path.is_file():
        return []
    modules: list[str] = []
    seen: set[str] = set()
    lines = script_path.read_text(encoding="utf-8").splitlines()
    for _, logical_line in _logical_shell_lines(lines):
        match = SOURCED_LIB_RE.match(logical_line)
        if match:
            mod = match.group(1)
            raw_parts = mod.split("/")
            if not _is_safe_rel_path(mod) or any(part in ("", ".", "..") for part in raw_parts):
                continue
            rel = PurePosixPath("lib", mod).as_posix()
            if rel not in seen:
                seen.add(rel)
                modules.append(rel)
    return modules


def _matches_copy_exclude(rel: str, pattern: str) -> bool:
    """Match a copy-tree exclude pattern against a source-relative POSIX path."""
    dir_only = pattern.endswith("/")
    cleaned = pattern.removeprefix("./").rstrip("/")
    if not cleaned:
        return False
    if dir_only:
        return fnmatchcase(rel, f"{cleaned}/*")
    return fnmatchcase(rel, cleaned) or fnmatchcase(rel, f"{cleaned}/*")


def check_launcher_paths(root: Path, installs: dict[str, str], errors: list[str]) -> None:
    """Check each packaged launcher, its entry script, and sourced library modules."""
    required: dict[str, str] = {}
    sourced_cache: dict[str, list[str]] = {}
    for name, script in LAUNCHER_SCRIPTS.items():
        required[f"/usr/bin/{name}"] = f"bin/{name}"
        launcher = root / "bin" / name
        match = LAUNCHER_TARGET_RE.search(launcher.read_text(encoding="utf-8")) if launcher.is_file() else None
        if match is None or match.group(2) != script:
            errors.append(f"Cannot determine the runtime path for {script} from bin/{name}")
            continue
        if script not in sourced_cache:
            sourced_cache[script] = _extract_sourced_lib_modules(root / script)
        templates = ("lib/tty1-login.sh",) if script == "enable-autologin.sh" else ()
        for src in (script, *sourced_cache[script], *templates):
            required[os.path.normpath(os.path.join(match.group(1), src))] = src

    for dest, src in required.items():
        if installs.get(dest) != src:
            errors.append(f"aur/aurgen.install.yaml missing runtime path: {dest} (from {src})")


def _heading_anchors(text: str) -> set[str]:
    """Return the anchors GitHub gives the headings of a Markdown text, code fences left out."""
    anchors: set[str] = set()
    seen: dict[str, int] = {}
    for heading in MARKDOWN_HEADING_RE.findall(MARKDOWN_FENCE_RE.sub("", text)):
        # Link targets go with their syntax; backticks go with the other punctuation.
        shown = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading)
        anchor = re.sub(r"[^\w\- ]", "", shown.lower()).replace(" ", "-")
        repeat = seen.get(anchor, 0)
        seen[anchor] = repeat + 1
        anchors.add(f"{anchor}-{repeat}" if repeat else anchor)
    return anchors


def check_installed_paths(
    root: Path,
    pkgname: str,
    package_files: set[Path],
    copy_rules: dict[str, tuple[str, list[str]]],
    post_package: list[str],
    errors: list[str],
) -> dict[str, str]:
    """Verify packaged launcher paths, relative Markdown links and their anchors, returning installed path mappings."""

    def installed_path(dest_dir: str, rel: str) -> str:
        dest_dir = dest_dir.replace("${pkgname}", pkgname).replace("$pkgname", pkgname)
        return os.path.normpath(os.path.join("/", dest_dir, rel))

    # Installed path -> repo-relative source, as the PKGBUILD's copy_tree and post_package lay them out.
    installs: dict[str, str] = {}
    executables: set[str] = set()
    for src_rel, (dest_rel, excludes) in copy_rules.items():
        for path in package_files:
            if not path.is_relative_to(src_rel):
                continue
            rel = path.relative_to(src_rel).as_posix()
            # copy_tree excludes entries matching find -path "$abs_src/$exclude" or "$abs_src/$exclude/*".
            pattern = next((exclude for exclude in excludes if _matches_copy_exclude(rel, exclude)), None)
            if pattern is not None:
                # pam/*.sh are hook scripts: the ALPM hook check reports the ones a hook runs.
                folder = path.parts[0]
                if folder in ("dotfiles", "completions", "initcpio") or (folder == "pam" and path.suffix != ".sh"):
                    errors.append(
                        f"aur/aurgen.install.yaml leaves out {path.as_posix()}: exclude pattern {pattern!r} of {src_rel}"
                    )
                continue
            installs[installed_path(dest_rel, rel)] = path.as_posix()
    for cmd in post_package:
        try:
            tokens = shlex.split(cmd)
        except ValueError:
            continue
        # shortcut: only `install -t DIR` lines are mapped, the only form post_package uses.
        target_idx = next((i + 1 for i, tok in enumerate(tokens[:-1]) if tok in ("-t", "--target-directory")), None)
        if target_idx is None:
            continue
        if not tokens[target_idx].startswith(("$pkgdir/", "${pkgdir}/")):
            errors.append(f"aur/aurgen.install.yaml package.post_package target outside $pkgdir: {tokens[target_idx]}")
            continue
        target_dir = tokens[target_idx].removeprefix("${pkgdir}").removeprefix("$pkgdir")
        for src_file in _extract_post_package_sources([cmd]):
            path = Path(src_file)
            if path in package_files:
                installs[installed_path(target_dir, path.name)] = path.as_posix()
                if any(tok.startswith("-") and tok.endswith("m755") for tok in tokens):
                    executables.add(installed_path(target_dir, path.name))

    check_launcher_paths(root, installs, errors)
    profile = root / "dotfiles" / ".bash_profile"
    for script in LOGIN_SCRIPT_RE.findall(profile.read_text(encoding="utf-8")) if profile.is_file() else ():
        if script not in executables:
            errors.append(f"dotfiles/.bash_profile runs {script}, which aur/aurgen.install.yaml does not install as 0755")
    anchors = {
        inst: _heading_anchors((root / rel).read_text(encoding="utf-8"))
        for inst, rel in installs.items()
        if rel.endswith(".md")
    }
    for inst, rel in sorted(installs.items()):
        doc = root / rel
        if not rel.endswith(".md") or not doc.is_file():
            continue
        text = doc.read_text(encoding="utf-8")
        images = MARKDOWN_IMAGE_RE.findall(text) + HTML_IMAGE_RE.findall(text)
        for target in dict.fromkeys(MARKDOWN_LINK_RE.findall(text) + images):
            link_path, _, anchor = map(unquote, target.partition("#"))
            if link_path and (
                link_path.startswith("/") or URL_SCHEME_RE.match(link_path)
                or (not link_path.endswith(".md") and Path(link_path).name != FROZEN_LICENSE_PATH and target not in images)
            ):
                continue
            resolved = os.path.normpath(os.path.join(os.path.dirname(inst), link_path)) if link_path else inst
            if resolved not in installs:
                errors.append(f"{rel} links to {target}, but the package installs no {resolved}")
            elif anchor and resolved in anchors and anchor not in anchors[resolved]:
                errors.append(f"{rel} links to {target}, but {installs[resolved]} has no heading for #{anchor}")
    return installs


def _parse_alpm_hook(root: Path, source: str, errors: list[str]) -> dict[str, dict[str, list[str]]]:
    """Parse an ALPM .hook file into section -> key -> values and record syntax errors."""
    sections: dict[str, dict[str, list[str]]] = {}
    current_section: str | None = None
    active_fields: dict[str, list[str]] | None = None

    for line_no, raw_line in enumerate((root / source).read_text(encoding="utf-8").splitlines(), start=1):
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        sec_match = HOOK_SECTION_RE.match(stripped)
        if sec_match:
            sec_name = sec_match.group(1)
            current_section = sec_name
            if sec_name not in ("Trigger", "Action"):
                errors.append(f"{source}:{line_no}: unexpected section '[{sec_name}]'")
                active_fields = {}
            elif sec_name in sections:
                errors.append(f"{source}:{line_no}: duplicate [{sec_name}] section")
                active_fields = {}
            else:
                active_fields = {}
                sections[sec_name] = active_fields
            continue

        if "=" not in stripped and (stripped != "NeedsTargets" or current_section != "Action"):
            errors.append(f"{source}:{line_no}: malformed line: {stripped!r}")
            continue
        key, _, val = stripped.partition("=")
        key = key.strip()
        val = val.strip()
        if not HOOK_KEY_RE.match(key):
            errors.append(f"{source}:{line_no}: malformed key: {stripped!r}")
            continue
        if current_section is None or active_fields is None:
            errors.append(f"{source}:{line_no}: entry '{key}' appears outside any section")
            continue
        active_fields.setdefault(key, []).append(val)

    return sections


def _validate_alpm_hook_sections(
    hook: AlpmHook, sections: dict[str, dict[str, list[str]]], errors: list[str]
) -> str | None:
    """Validate [Trigger] and [Action] fields and return the [Action] Exec= value if present."""
    source = hook.source
    trigger = sections.get("Trigger")
    if trigger is None:
        errors.append(f"{source} missing [Trigger] section")
    else:
        for key in sorted(set(trigger) - set(hook.trigger)):
            errors.append(f"{source} [Trigger] has unexpected key '{key}'")
        for key, allowed in hook.trigger.items():
            values = trigger.get(key, [])
            if len(values) < len(allowed):
                for missing in sorted(set(allowed) - set(values)):
                    errors.append(f"{source} [Trigger] missing {key} = {missing}")
            if len(values) != len(set(values)) or (len(allowed) == 1 and len(values) > 1):
                errors.append(f"{source} [Trigger] has duplicate {key} entries: {values!r}")
            expected = " and ".join(map(repr, allowed))
            for value in values:
                if key == "Target" and value.startswith("/"):
                    errors.append(
                        f"{source} [Trigger] Target must not have a leading slash: "
                        f"got {value!r}, expected {expected}"
                    )
                elif value not in allowed:
                    errors.append(f"{source} [Trigger] {key} = {value!r}, expected {expected}")

    action = sections.get("Action")
    if action is None:
        errors.append(f"{source} missing [Action] section")
        return None

    for key in sorted(set(action) - ALPM_HOOK_ACTION_KEYS):
        errors.append(f"{source} [Action] has unexpected key '{key}'")

    if hook.needs_targets and "NeedsTargets" not in action:
        errors.append(f"{source} [Action] missing NeedsTargets")
    elif "NeedsTargets" in action and not hook.needs_targets:
        errors.append(f"{source} [Action] has unexpected key 'NeedsTargets'")

    when_values = action.get("When", [])
    if not when_values:
        errors.append(f"{source} [Action] missing When = {hook.when}")
    else:
        if len(when_values) > 1:
            errors.append(f"{source} [Action] has duplicate When entries: {when_values!r}")
        for value in when_values:
            if value != hook.when:
                errors.append(f"{source} [Action] When = {value!r}, expected {hook.when!r}")

    exec_values = action.get("Exec", [])
    if not exec_values:
        errors.append(f"{source} [Action] missing Exec = line")
        return None
    if len(exec_values) > 1:
        errors.append(f"{source} [Action] has duplicate Exec = lines")
    exec_value = exec_values[0]
    if not exec_value:
        errors.append(f"{source} [Action] Exec = is empty")
        return None
    return exec_value


def check_alpm_hook(
    root: Path,
    destinations: dict[str, str],
    installs: dict[str, str] | None,
    errors: list[str],
) -> None:
    """Verify every ALPM hook, its installation path and the script it runs."""
    known = {hook.source for hook in ALPM_HOOKS}
    for path in sorted((root / "alpm").rglob("*.hook")):
        if path.is_file() and path.relative_to(root).as_posix() not in known:
            errors.append(f"Unknown ALPM hook: {path.relative_to(root)}")

    for hook in ALPM_HOOKS:
        if not (root / hook.source).is_file():
            errors.append(f"Missing ALPM hook: {hook.source}")
            continue
        if installs is not None and installs.get(hook.destination) != hook.source:
            errors.append(
                f"aur/aurgen.install.yaml missing ALPM hook path: {hook.destination} (from {hook.source})"
            )
        sections = _parse_alpm_hook(root, hook.source, errors)
        exec_value = _validate_alpm_hook_sections(hook, sections, errors)
        if exec_value:
            _check_alpm_exec(root, hook, exec_value, destinations.get(hook.script_dir), installs, errors)


def _check_alpm_exec(
    root: Path,
    hook: AlpmHook,
    exec_value: str,
    destination: str | None,
    installs: dict[str, str] | None,
    errors: list[str],
) -> None:
    source = hook.source
    try:
        tokens = shlex.split(exec_value)
    except ValueError as exc:
        errors.append(f"{source} Exec = parse failure: {exc}")
        return
    if not tokens:
        errors.append(f"{source} Exec = is empty")
        return

    idx = 0
    if tokens[0] in ("env", "/usr/bin/env"):
        idx = 1
        while idx < len(tokens) and (tokens[idx].startswith("-") or "=" in tokens[idx]):
            idx += 1
    if idx < len(tokens) and tokens[idx] in SHELL_INTERPRETERS:
        idx += 1
    while idx < len(tokens) and tokens[idx].startswith("-"):
        idx += 1

    if idx >= len(tokens):
        errors.append(f"{source} Exec = missing script path: {exec_value}")
        return

    script_target = tokens[idx]
    expected_src: str | None = None
    if destination is not None:
        prefix = destination + "/"
        if not script_target.startswith(prefix):
            errors.append(
                f"{source} Exec = target '{script_target}' does not resolve inside "
                f"{hook.script_dir} destination '{destination}'"
            )
            return

        rel_script = script_target[len(prefix):]
        if not _is_safe_rel_path(rel_script) or not (root / hook.script_dir / rel_script).is_file():
            errors.append(
                f"{source} Exec = target '{script_target}' missing on disk at '{hook.script_dir}/{rel_script}'"
            )
            return
        expected_src = PurePosixPath(hook.script_dir, rel_script).as_posix()

    if installs is not None:
        if expected_src is not None:
            if installs.get(script_target) != expected_src:
                errors.append(
                    f"aur/aurgen.install.yaml missing ALPM hook Exec = target: {script_target} (from {expected_src})"
                )
        elif script_target not in installs:
            errors.append(f"aur/aurgen.install.yaml missing ALPM hook Exec = target: {script_target}")


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def check_frozen_checksums(root: Path, errors: list[str]) -> None:
    """Verify the frozen Polkit rule and LICENSE digests and the shared Polkit hash list."""
    polkit_file = root / FROZEN_POLKIT_PATH
    if not polkit_file.is_file():
        errors.append(f"Missing frozen file: {FROZEN_POLKIT_PATH}")
    else:
        actual = _sha256_file(polkit_file)
        if actual != FROZEN_POLKIT_SHA256:
            errors.append(
                f"Frozen file {FROZEN_POLKIT_PATH} SHA-256 mismatch: got {actual}, expected {FROZEN_POLKIT_SHA256}"
            )

    license_file = root / FROZEN_LICENSE_PATH
    if not license_file.is_file():
        errors.append(f"Missing frozen file: {FROZEN_LICENSE_PATH}")
    else:
        actual = _sha256_file(license_file)
        if actual != FROZEN_LICENSE_SHA256:
            errors.append(
                f"Frozen file {FROZEN_LICENSE_PATH} SHA-256 mismatch: got {actual}, expected {FROZEN_LICENSE_SHA256}"
            )

    common_file = root / "lib" / "common.sh"
    if not common_file.is_file():
        errors.append("Missing lib/common.sh for LIGHTXDM_OLD_POLKIT_HASHES verification")
    else:
        text = common_file.read_text(encoding="utf-8")
        match = re.search(r"LIGHTXDM_OLD_POLKIT_HASHES=\((.*?)\)", text, re.DOTALL)
        if not match:
            errors.append("lib/common.sh missing LIGHTXDM_OLD_POLKIT_HASHES=(...) array")
        else:
            hashes = re.findall(r"[0-9a-f]{64}", match.group(1))
            if FROZEN_POLKIT_SHA256 not in hashes:
                errors.append(
                    f"lib/common.sh LIGHTXDM_OLD_POLKIT_HASHES missing current frozen hash {FROZEN_POLKIT_SHA256}"
                )


def _strip_matching_quotes(tok: str) -> str:
    if len(tok) >= 2 and tok[0] == tok[-1] and tok[0] in ("'", '"'):
        return tok[1:-1]
    return tok


def _extract_subshells(text: str) -> list[str]:
    """Extract inner command strings from $(...) subshells respecting shell quoting."""
    subshells: list[str] = []
    in_quote: str | None = None
    i = 0
    n = len(text)
    while i < n:
        ch = text[i]
        if in_quote == "'":
            if ch == "'":
                in_quote = None
            i += 1
            continue
        if ch == "\\" and i + 1 < n:
            i += 2
            continue
        if in_quote == '"':
            if ch == '"':
                in_quote = None
                i += 1
                continue
        else:
            if ch in ("'", '"'):
                in_quote = ch
                i += 1
                continue
            # A comment starts only at a word start, so $#, ${#a[@]} and ${x#y} keep scanning.
            if ch == "#" and (i == 0 or text[i - 1] in " \t;&|()<>"):
                break
        if ch == "$" and i + 1 < n and text[i + 1] == "(":
            depth = 1
            j = i + 2
            sub_quote: str | None = None
            while j < n and depth > 0:
                c = text[j]
                if sub_quote == "'":
                    if c == "'":
                        sub_quote = None
                    j += 1
                    continue
                if c == "\\" and j + 1 < n:
                    j += 2
                    continue
                if c in ("'", '"'):
                    if sub_quote is None:
                        sub_quote = c
                    elif sub_quote == c:
                        sub_quote = None
                elif sub_quote is None:
                    if c == "$" and j + 1 < n and text[j + 1] == "(":
                        depth += 1
                        j += 2
                        continue
                    if c == "(":
                        depth += 1
                    elif c == ")":
                        depth -= 1
                        if depth == 0:
                            break
                j += 1
            if depth == 0:
                inner = text[i + 2:j]
                subshells.append(inner)
                subshells.extend(_extract_subshells(inner))
                i = j + 1
                continue
        i += 1
    return subshells


def _split_shell_statements(cmd_text: str) -> list[list[str]]:
    """Split a shell command line into per-simple-command token lists."""
    statements: list[list[str]] = []
    current_tokens: list[str] = []
    buf: list[str] = []
    in_quote: str | None = None
    i = 0
    n = len(cmd_text)

    def flush_tok() -> None:
        if buf:
            current_tokens.append("".join(buf))
            buf.clear()

    def flush_stmt() -> None:
        flush_tok()
        if current_tokens:
            statements.append(current_tokens.copy())
            current_tokens.clear()

    while i < n:
        ch = cmd_text[i]
        if in_quote == "'":
            buf.append(ch)
            if ch == "'":
                in_quote = None
            i += 1
            continue
        if in_quote == '"':
            buf.append(ch)
            if ch == "\\" and i + 1 < n:
                i += 1
                buf.append(cmd_text[i])
            elif ch == '"':
                in_quote = None
            i += 1
            continue

        if ch == "\\" and i + 1 < n:
            buf.append(ch)
            i += 1
            buf.append(cmd_text[i])
            i += 1
            continue
        if ch in ("'", '"'):
            in_quote = ch
            buf.append(ch)
            i += 1
            continue
        if ch == "#" and not buf:
            break
        if ch in (";", "|", "&", "\n", "(", ")"):
            flush_stmt()
            if i + 1 < n and cmd_text[i:i + 2] in ("&&", "||"):
                i += 2
            else:
                i += 1
            continue
        if ch.isspace():
            flush_tok()
            i += 1
            continue
        buf.append(ch)
        i += 1

    flush_stmt()
    return statements


def _is_bytecode_env_guard(tok: str) -> bool:
    """Return True if tok assigns PYTHONDONTWRITEBYTECODE=1 (with optional quotes)."""
    if "=" not in tok:
        return False
    key, val = tok.split("=", 1)
    return key == "PYTHONDONTWRITEBYTECODE" and _strip_matching_quotes(val) == "1"


def _check_statement_python_invocation(tokens: list[str]) -> str | None:
    """Return an error reason if tokens run a repo .py script or -m unittest without -B/PYTHONDONTWRITEBYTECODE=1."""
    idx = 0
    has_env_guard = False

    while idx < len(tokens):
        tok = tokens[idx]
        if tok in ("!", "if", "elif", "while", "until", "then", "do", "else", "{"):
            idx += 1
            continue
        if "=" in tok and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", tok):
            if _is_bytecode_env_guard(tok):
                has_env_guard = True
            idx += 1
            continue
        if tok == "env":
            idx += 1
            while idx < len(tokens):
                env_tok = _strip_matching_quotes(tokens[idx])
                if env_tok == "--":
                    idx += 1
                    break
                if env_tok in ("-", "-i", "--ignore-environment", "-uPYTHONDONTWRITEBYTECODE",
                               "--unset=PYTHONDONTWRITEBYTECODE"):
                    has_env_guard = False
                if env_tok in ENV_OPTIONS_TAKE_VALUE:
                    if (env_tok in ("-u", "--unset") and idx + 1 < len(tokens)
                            and _strip_matching_quotes(tokens[idx + 1]) == "PYTHONDONTWRITEBYTECODE"):
                        has_env_guard = False
                    idx += 2
                    continue
                if env_tok.startswith("-"):
                    idx += 1
                    continue
                if "=" in env_tok and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", env_tok):
                    if _is_bytecode_env_guard(env_tok):
                        has_env_guard = True
                    idx += 1
                    continue
                break
            continue
        if tok == "command":
            idx += 1
            while idx < len(tokens):
                cmd_opt = tokens[idx]
                if cmd_opt == "--":
                    idx += 1
                    break
                if cmd_opt.startswith("-") and len(cmd_opt) > 1:
                    if "v" in cmd_opt[1:] or "V" in cmd_opt[1:]:
                        return None
                    idx += 1
                    continue
                break
            continue
        break

    if idx >= len(tokens):
        return None

    cmd_name = _strip_matching_quotes(tokens[idx])
    if not PYTHON_BIN_RE.match(Path(cmd_name).name):
        return None

    has_b_flag = False
    i = idx + 1
    while i < len(tokens):
        raw_arg = tokens[i]
        arg = _strip_matching_quotes(raw_arg)
        if arg == "-":
            return None
        if arg.startswith("--"):
            i += 1
            continue
        if arg.startswith("-") and len(arg) > 1:
            if arg in SHELL_WORDS_TAKE_VALUE:
                i += 2
                continue
            if arg[:2] in SHELL_WORDS_TAKE_VALUE:
                i += 1
                continue
            flags = arg[1:]
            if "E" in flags or "I" in flags:
                has_env_guard = False
            if "B" in flags:
                has_b_flag = True
            if "c" in flags:
                return None
            if "m" in flags:
                mod_name = ""
                m_pos = flags.find("m")
                if m_pos + 1 < len(flags):
                    mod_name = flags[m_pos + 1:]
                elif i + 1 < len(tokens):
                    mod_name = _strip_matching_quotes(tokens[i + 1])
                if mod_name == "unittest" or mod_name.startswith("tests."):
                    if not (has_b_flag or has_env_guard):
                        return f"{cmd_name} -m {mod_name} invoked without -B or PYTHONDONTWRITEBYTECODE=1"
                return None
            i += 1
            continue

        # Positional script path
        if arg.endswith(".py"):
            if not (has_b_flag or has_env_guard):
                return f"{cmd_name} {raw_arg} invoked without -B or PYTHONDONTWRITEBYTECODE=1"
        return None

    return None


def _logical_shell_lines(lines: list[str]) -> list[tuple[int, str]]:
    """Join backslash-continued lines and skip verified heredoc bodies."""
    result: list[tuple[int, str]] = []
    pending_heredocs: list[tuple[str, bool]] = []
    i = 0
    total = len(lines)

    while i < total:
        line = lines[i]
        if pending_heredocs:
            tag, strip_tabs = pending_heredocs[0]
            candidate = line.lstrip("\t") if strip_tabs else line
            if candidate == tag:
                pending_heredocs.pop(0)
            i += 1
            continue

        start_line = i + 1
        combined = line
        while (len(combined) - len(combined.rstrip("\\"))) % 2 == 1 and i + 1 < total:
            i += 1
            combined = combined[:-1] + " " + lines[i].lstrip()

        stripped = combined.lstrip()
        if stripped and not stripped.startswith("#"):
            result.append((start_line, combined))
            for match in HEREDOC_RE.finditer(combined):
                strip_tabs = match.group(1) == "-"
                tag = match.group(3)
                # Confirm a matching closing delimiter exists later before entering heredoc mode.
                for lookahead in range(i + 1, total):
                    cand = lines[lookahead].lstrip("\t") if strip_tabs else lines[lookahead]
                    if cand == tag:
                        pending_heredocs.append((tag, strip_tabs))
                        break

        i += 1

    return result


def check_python_invocations(root: Path, errors: list[str]) -> None:
    """Verify shell runners invoke repo .py scripts and -m unittest with -B or PYTHONDONTWRITEBYTECODE=1."""
    targets = [
        root / "lint.sh",
        root / "tests" / "qemu-arch.sh",
        root / "tests" / "run.sh",
    ]
    seen_targets = set(targets)
    tests_dir = root / "tests"
    if tests_dir.is_dir():
        for extra_sh in sorted(tests_dir.rglob("*.sh")):
            if extra_sh not in seen_targets:
                targets.append(extra_sh)
                seen_targets.add(extra_sh)

    for path in targets:
        if not path.is_file():
            errors.append(f"Missing shell runner for Python -B check: {path.relative_to(root)}")
            continue
        lines = path.read_text(encoding="utf-8").splitlines()
        rel_path = path.relative_to(root)
        for line_no, logical_line in _logical_shell_lines(lines):
            snippets = [logical_line, *_extract_subshells(logical_line)]
            seen_reasons: set[str] = set()
            for snippet in snippets:
                for stmt_tokens in _split_shell_statements(snippet):
                    reason = _check_statement_python_invocation(stmt_tokens)
                    if reason and reason not in seen_reasons:
                        seen_reasons.add(reason)
                        errors.append(f"{rel_path}:{line_no}: {reason}")


def check_case_sources(root: Path, errors: list[str]) -> None:
    """Verify tests/run.sh sources every tests/cases/*.sh file and names no missing one."""
    run_sh = root / "tests" / "run.sh"
    if not run_sh.is_file():
        return  # check_python_invocations reports it.
    lines = run_sh.read_text(encoding="utf-8").splitlines()
    matches = (CASE_SOURCE_RE.match(logical_line) for _, logical_line in _logical_shell_lines(lines))
    sourced = {match.group(1) for match in matches if match}
    present = {path.relative_to(root).as_posix() for path in (root / "tests" / "cases").glob("*.sh")}
    for rel in sorted(present - sourced):
        errors.append(f"{rel} is not sourced by tests/run.sh")
    for rel in sorted(sourced - present):
        errors.append(f"tests/run.sh sources a missing file: {rel}")


def check_no_bytecode_artifacts(root: Path, errors: list[str]) -> None:
    """Assert zero __pycache__ directories or *.py[cod] files exist under repo root."""
    excluded_dirs = {".git", ".qb", ".planwright", "work", ".remember"}
    top_level_only = {"work", ".remember"}
    repo_root = root.resolve()
    for dirpath, dirnames, filenames in os.walk(root):
        is_root = Path(dirpath).resolve() == repo_root
        active_excluded = excluded_dirs if is_root else (excluded_dirs - top_level_only)
        dirnames[:] = [d for d in sorted(dirnames) if d not in active_excluded]
        for dname in dirnames:
            if dname == "__pycache__":
                rel = Path(dirpath, dname).relative_to(root)
                errors.append(f"Unexpected __pycache__ directory present: {rel}")
        for fname in sorted(filenames):
            if fname.endswith((".pyc", ".pyo", ".pyd")):
                rel = Path(dirpath, fname).relative_to(root)
                errors.append(f"Unexpected Python bytecode file present: {rel}")


def _extract_called_commands(logical_line: str) -> set[str]:
    """Extract shell command names invoked on a logical line, including inside subshells."""
    nested = NESTED_FUNC_DEF_RE.match(logical_line)
    if nested:
        logical_line = nested.group(1)
        if not logical_line.strip():
            return set()
    cmds: set[str] = set()
    for snippet in (logical_line, *_extract_subshells(logical_line)):
        for stmt in _split_shell_statements(snippet):
            idx = 0
            while idx < len(stmt):
                tok = stmt[idx]
                if tok in CMD_PREFIX_KEYWORDS or SHELL_ASSIGN_RE.match(tok):
                    idx += 1
                    continue
                break
            if idx < len(stmt) and SHELL_IDENT_RE.match(stmt[idx]):
                cmds.add(stmt[idx])
    return cmds


def _parse_shell_functions(script_path: Path) -> list[tuple[str, set[str]]]:
    """Parse top-level shell function definitions and the command names called in each body."""
    lines = script_path.read_text(encoding="utf-8").splitlines()
    logical = _logical_shell_lines(lines)
    defs: list[tuple[int, str, str]] = []
    for pos, (_, logical_line) in enumerate(logical):
        match = FUNC_DEF_RE.match(logical_line)
        if match:
            defs.append((pos, match.group(1), match.group(2)))
    parsed: list[tuple[str, set[str]]] = []
    for idx, (pos, name, rest) in enumerate(defs):
        end_pos = defs[idx + 1][0] if idx + 1 < len(defs) else len(logical)
        cmds = _extract_called_commands(rest) if rest.strip() else set()
        for _, body_line in logical[pos + 1 : end_pos]:
            cmds.update(_extract_called_commands(body_line))
        parsed.append((name, cmds))
    return parsed


def _build_entry_function_scopes(
    root: Path,
    entry_scripts: list[str],
    funcs_by_file: dict[str, list[str]],
) -> dict[str, tuple[set[str], dict[str, str]]]:
    """Map each entry script to its loaded file set and last-defined active function owners."""
    scopes: dict[str, tuple[set[str], dict[str, str]]] = {}
    for entry in entry_scripts:
        script_path = root / entry
        if not script_path.is_file():
            continue
        loaded = {entry}
        active_def: dict[str, str] = {}
        lines = script_path.read_text(encoding="utf-8").splitlines()
        for _, logical_line in _logical_shell_lines(lines):
            source_match = SOURCED_LIB_RE.match(logical_line)
            if source_match:
                mod = source_match.group(1)
                raw_parts = mod.split("/")
                if not _is_safe_rel_path(mod) or any(part in ("", ".", "..") for part in raw_parts):
                    continue
                mod_rel = PurePosixPath("lib", mod).as_posix()
                loaded.add(mod_rel)
                for fn in funcs_by_file.get(mod_rel, ()):
                    active_def[fn] = mod_rel
                continue
            func_match = FUNC_DEF_RE.match(logical_line)
            if func_match:
                active_def[func_match.group(1)] = entry
        scopes[entry] = (loaded, active_def)
    return scopes


def _caller_reaches_module_func(
    caller_rel: str,
    target_rel: str,
    func_name: str,
    defining_files: dict[str, set[str]],
    entry_scopes: dict[str, tuple[set[str], dict[str, str]]],
) -> bool:
    """Return True if calls to func_name from caller_rel can resolve to target_rel's definition."""
    if len(defining_files.get(func_name, ())) <= 1:
        return True
    matching_scopes = [active for loaded, active in entry_scopes.values() if caller_rel in loaded]
    if not matching_scopes:
        return caller_rel == target_rel
    return any(active.get(func_name) == target_rel for active in matching_scopes)


def _split_markdown_table_row(line: str) -> list[str]:
    """Split a Markdown table row into stripped cells, keeping escaped pipes intact."""
    return [cell.strip() for cell in re.split(r"(?<!\\)\|", line.strip().strip("|"))]


def _is_prod_module_path(path: str) -> bool:
    """Return True if path names a production entry script, lib/*.sh module, or bin/* executable."""
    return path in PROD_ENTRY_SCRIPTS or bool(PROD_MODULE_PATH_RE.match(path))


def _extract_leading_prod_module(group: str) -> str | None:
    """Return the leading backticked production path in a parenthesized group, if any."""
    inner = group.lstrip()
    if not inner.startswith("`"):
        return None
    end = inner.find("`", 1)
    if end == -1:
        return None
    candidate = inner[1:end]
    return candidate if _is_prod_module_path(candidate) else None


def _parse_callers_cell(
    cell: str,
    prod_files: list[str],
) -> tuple[set[str], set[str], set[str], set[str], set[tuple[str, str]]]:
    """Extract documented callers, indirect callers, file/glob callers, and (caller, module) pairs."""
    tokens: list[tuple[int, int, str]] = []
    paren_groups: dict[int, tuple[int, str]] = {}
    comma_positions: list[int] = []
    paren_depth = 0
    paren_start: int | None = None
    i = 0
    n = len(cell)
    while i < n:
        ch = cell[i]
        if ch == "`":
            end = cell.find("`", i + 1)
            if end == -1:
                break
            if paren_depth == 0:
                tokens.append((i, end + 1, cell[i + 1 : end]))
            i = end + 1
            continue
        if ch == "(":
            if paren_depth == 0:
                paren_start = i
            paren_depth += 1
        elif ch == ")" and paren_depth > 0:
            paren_depth -= 1
            if paren_depth == 0 and paren_start is not None:
                paren_groups[paren_start] = (i + 1, cell[paren_start + 1 : i])
                paren_start = None
        elif ch == "," and paren_depth == 0:
            comma_positions.append(i)
        i += 1

    doc_funcs: set[str] = set()
    indirect_funcs: set[str] = set()
    doc_file_pats: set[str] = set()
    indirect_file_pats: set[str] = set()
    doc_func_modules: set[tuple[str, str]] = set()
    for idx, (_, tok_end, tok) in enumerate(tokens):
        next_start = tokens[idx + 1][0] if idx + 1 < len(tokens) else n
        stop = next((pos for pos in comma_positions if tok_end <= pos < next_start), next_start)
        is_indirect = bool(INDIRECT_MARKER_RE.search(cell[tok_end:stop]))
        if "/" in tok or ".sh" in tok:
            if any(fnmatchcase(rel, tok) for rel in prod_files) or (
                not tok.startswith("tests/") and tok.startswith("lib/")
            ):
                doc_file_pats.add(tok)
                if is_indirect:
                    indirect_file_pats.add(tok)
        elif SHELL_IDENT_RE.match(tok):
            doc_funcs.add(tok)
            if is_indirect:
                indirect_funcs.add(tok)
            pos = tok_end
            while pos < stop and cell[pos].isspace():
                pos += 1
            if pos in paren_groups:
                paren_end, group = paren_groups[pos]
                if paren_end <= stop:
                    caller_mod = _extract_leading_prod_module(group)
                    if caller_mod is not None:
                        doc_func_modules.add((tok, caller_mod))
    return doc_funcs, indirect_funcs, doc_file_pats, indirect_file_pats, doc_func_modules


def _check_module_function_tables(
    root: Path,
    package_files: set[Path],
    modules: list[str],
    headings: set[str],
    module_tables: dict[str, list[tuple[int, str, str | None]]],
    errors: list[str],
) -> None:
    """Verify each ### `lib/<name>.sh` function table matches code definitions and production callers."""
    entry_scripts = [entry for entry in PROD_ENTRY_SCRIPTS if Path(entry) in package_files]
    prod_files = [*entry_scripts, *(f"lib/{name}" for name in modules)]
    bin_scripts = sorted(path.as_posix() for path in package_files if path.parts and path.parts[0] == "bin")
    funcs_by_file: dict[str, list[str]] = {}
    defining_files: dict[str, set[str]] = {}
    caller_commands: list[tuple[str, str, set[str]]] = []
    for rel in prod_files:
        parsed = _parse_shell_functions(root / rel)
        funcs_by_file[rel] = [fn for fn, _ in parsed]
        for fn, cmds in parsed:
            defining_files.setdefault(fn, set()).add(rel)
            caller_commands.append((rel, fn, cmds))
    module_defs: dict[str, set[str]] = {rel: set(fns) for rel, fns in funcs_by_file.items()}
    for rel in bin_scripts:
        module_defs[rel] = {fn for fn, _ in _parse_shell_functions(root / rel)}

    entry_scopes = _build_entry_function_scopes(root, entry_scripts, funcs_by_file)

    for name in modules:
        if name not in headings:
            continue
        mod_rel = f"lib/{name}"
        actual_funcs = funcs_by_file.get(mod_rel, [])
        actual_func_set = set(actual_funcs)
        seen_doc_funcs: set[str] = set()
        for line_no, col1, col2 in module_tables.get(name, ()):
            if col2 is None:
                errors.append(f"{MODULE_DOCS_PATH}:{line_no}: {mod_rel} table row is missing Callers column")
                continue
            fn_match = BACKTICK_SPAN_RE.search(col1)
            if fn_match is None or not SHELL_IDENT_RE.match(fn_match.group(1)):
                errors.append(
                    f"{MODULE_DOCS_PATH}:{line_no}: {mod_rel} table row has invalid function name {col1!r}"
                )
                continue
            fn = fn_match.group(1)
            if fn in seen_doc_funcs:
                errors.append(f"{MODULE_DOCS_PATH}:{line_no}: {mod_rel} table lists duplicate function '{fn}'")
                continue
            seen_doc_funcs.add(fn)
            if fn not in actual_func_set:
                errors.append(
                    f"{MODULE_DOCS_PATH}:{line_no}: {mod_rel} table lists '{fn}', which is not defined in {mod_rel}"
                )
                continue

            doc_funcs, indirect_funcs, doc_file_pats, indirect_file_pats, doc_func_modules = _parse_callers_cell(
                col2, prod_files
            )
            actual_callers = [
                (caller_rel, caller_fn)
                for caller_rel, caller_fn, cmds in caller_commands
                if not (caller_rel == mod_rel and caller_fn == fn)
                and fn in cmds
                and _caller_reaches_module_func(caller_rel, mod_rel, fn, defining_files, entry_scopes)
            ]
            missing = sorted({
                f"{caller_fn} ({caller_rel})"
                for caller_rel, caller_fn in actual_callers
                if caller_fn not in doc_funcs
                and not any(fnmatchcase(caller_rel, pat) for pat in doc_file_pats)
            })
            if missing:
                errors.append(
                    f"{MODULE_DOCS_PATH}:{line_no}: {mod_rel} function '{fn}' missing caller(s): {', '.join(missing)}"
                )
            actual_names = {caller_fn for _, caller_fn in actual_callers}
            actual_files = {caller_rel for caller_rel, _ in actual_callers}
            stale = sorted(
                (doc_funcs - actual_names - indirect_funcs)
                | {
                    f"{caller_fn} ({caller_mod})"
                    for caller_fn, caller_mod in doc_func_modules
                    if caller_fn in actual_names - indirect_funcs and (caller_mod, caller_fn) not in actual_callers
                }
                | {
                    pat
                    for pat in doc_file_pats - indirect_file_pats
                    if not any(fnmatchcase(rel, pat) for rel in actual_files)
                }
            )
            if stale:
                errors.append(
                    f"{MODULE_DOCS_PATH}:{line_no}: {mod_rel} function '{fn}' has stale caller(s): {', '.join(stale)}"
                )
            for caller_fn, caller_mod in sorted(doc_func_modules):
                if caller_fn not in module_defs.get(caller_mod, ()):
                    errors.append(
                        f"{MODULE_DOCS_PATH}:{line_no}: {mod_rel} function '{fn}' lists caller "
                        f"'{caller_fn}' in {caller_mod}, which does not define '{caller_fn}'"
                    )

        for fn in actual_funcs:
            if fn not in seen_doc_funcs:
                errors.append(f"{MODULE_DOCS_PATH} {mod_rel} table is missing function '{fn}'")

    for script in ("install.sh", "uninstall.sh"):
        if script not in module_tables:
            errors.append(f"{MODULE_DOCS_PATH} has no '#### Functions in `{script}`' section")
            continue
        # One row may name several functions; a nested helper is not defined at the top level.
        listed = {
            fn: line_no
            for line_no, col1, _ in module_tables[script]
            for fn in BACKTICK_SPAN_RE.findall(NESTED_HELPERS_NOTE_RE.sub("", col1))
        }
        for fn, line_no in listed.items():
            if fn not in funcs_by_file.get(script, ()):
                errors.append(f"{MODULE_DOCS_PATH}:{line_no}: {script} table lists '{fn}', which is not defined there")
        for fn in funcs_by_file.get(script, ()):
            if fn not in listed:
                errors.append(f"{MODULE_DOCS_PATH} {script} table is missing function '{fn}'")


def check_module_docs(root: Path, errors: list[str]) -> None:
    """Check docs/development.md module lists and each module section's function/caller table."""
    doc_path = root / MODULE_DOCS_PATH
    if not doc_path.is_file():
        errors.append(f"Missing module documentation: {MODULE_DOCS_PATH}")
        return
    try:
        package_files = _package_source_files(root)
    except (OSError, subprocess.CalledProcessError) as exc:
        errors.append(f"Cannot list lib modules: {exc}")
        return
    modules = sorted(path.name for path in package_files if path.parent == Path("lib") and path.suffix == ".sh")

    structure: set[str] | None = None
    lint_entries: set[str] | None = None
    headings: set[str] = set()
    module_tables: dict[str, list[tuple[int, str, str | None]]] = {}
    in_lint_bullet = False
    in_fence = False
    current_module: str | None = None
    in_func_table = False
    for line_no, line in enumerate(doc_path.read_text(encoding="utf-8").splitlines(), start=1):
        stripped = line.lstrip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            in_fence = not in_fence
            in_func_table = False
            continue
        if line.startswith("- **Lint entries:**"):
            in_lint_bullet = True
            lint_entries = set()
        elif in_lint_bullet and (not line.strip() or not line.startswith(" ")):
            in_lint_bullet = False
        if in_lint_bullet and lint_entries is not None:
            lint_entries.update(LINT_ENTRY_MODULE_RE.findall(line))
        match = STRUCTURE_LIB_LINE_RE.match(line)
        if match and structure is None:
            structure = set(MODULE_NAME_RE.findall(match.group(1)))
        if in_fence:
            continue
        match = MODULE_HEADING_RE.match(line)
        if match:
            current_module = match.group(1)
            headings.add(current_module)
            module_tables.setdefault(current_module, [])
            in_func_table = False
            continue
        match = SCRIPT_TABLE_HEADING_RE.match(line)
        if match:
            current_module = match.group(1)
            module_tables.setdefault(current_module, [])
            in_func_table = False
            continue
        if current_module is not None and ANY_HEADING_RE.match(line):
            current_module = None
            in_func_table = False
            continue
        if current_module is None:
            continue
        if not in_func_table:
            if line.startswith("|"):
                cells = _split_markdown_table_row(line)
                if len(cells) >= 2 and cells[0].lower() == "function":
                    in_func_table = True
            continue
        if TABLE_SEP_RE.match(line.strip()):
            continue
        if line.startswith("|"):
            cells = _split_markdown_table_row(line)
            module_tables[current_module].append((line_no, cells[0], cells[1] if len(cells) >= 2 else None))
        else:
            in_func_table = False

    if structure is None:
        errors.append(f"{MODULE_DOCS_PATH} Project Structure has no commented lib/ line")
    if lint_entries is None:
        errors.append(f"{MODULE_DOCS_PATH} has no '- **Lint entries:**' bullet")
    for name in modules:
        if structure is not None and name not in structure:
            errors.append(f"{MODULE_DOCS_PATH} Project Structure lib/ comment does not list {name}")
        if lint_entries is not None and name not in lint_entries:
            errors.append(f"{MODULE_DOCS_PATH} Lint entries bullet does not list lib/{name}")
        if name not in headings and name not in MODULE_DOCS_NO_HEADING:
            errors.append(f"{MODULE_DOCS_PATH} has no '### `lib/{name}`' section")
    # A mistyped or leftover name passes the loop above; planned "####" headings are not module lists.
    listed = (
        ("Project Structure lib/ comment", structure or set()),
        ("Lint entries bullet", lint_entries or set()),
        ("### lib/ heading", headings),
    )
    for label, names in listed:
        for name in sorted(names.difference(modules)):
            errors.append(f"{MODULE_DOCS_PATH} {label} names lib/{name}, which is not a tracked lib module")

    _check_module_function_tables(root, package_files, modules, headings, module_tables, errors)


def check_docs_tree(root: Path, errors: list[str]) -> None:
    """Check the Project Structure docs/ tree and the doc_path calls.

    The tree lists each top-level guide and each subdirectory containing Markdown.
    Each name an entry script or lib/*.sh gives doc_path must be a tracked top-level guide.
    """
    doc_path = root / MODULE_DOCS_PATH
    if not doc_path.is_file():
        return
    try:
        package_files = _package_source_files(root)
    except (OSError, subprocess.CalledProcessError) as exc:
        errors.append(f"Cannot list docs: {exc}")
        return
    tracked = {path.name for path in package_files if path.parent == Path("docs") and path.suffix == ".md"}

    for path in sorted(package_files):
        if str(path) not in PROD_ENTRY_SCRIPTS and not (path.parent == Path("lib") and path.suffix == ".sh"):
            continue
        lines = (root / path).read_text(encoding="utf-8", errors="replace").splitlines()
        named = {
            name for line in lines if not line.lstrip().startswith("#") for name in DOC_PATH_CALL_RE.findall(line)
        }
        for name in sorted(named - tracked):
            errors.append(f"{path} names docs/{name} through doc_path, which is not a tracked doc")

    listed: set[str] | None = None
    docs_level: int | None = None
    in_section = in_fence = False
    for line in doc_path.read_text(encoding="utf-8").splitlines():
        if not in_section:
            in_section = line.rstrip() == "## Project Structure"
            continue
        if line.lstrip().startswith(("```", "~~~")):
            if in_fence:
                break
            in_fence = True
            continue
        if not in_fence:
            continue
        if docs_level is None:
            if DOCS_TREE_LINE_RE.match(line):
                docs_level = TREE_PREFIX_RE.match(line).end()
                listed = set()
            continue
        # A line at the docs/ level or above ends the subtree; deeper levels are not docs/ entries.
        if TREE_PREFIX_RE.match(line).end() <= docs_level:
            break
        match = DOCS_TREE_ENTRY_RE.match(line)
        if match:
            listed.add(match.group(1))

    if listed is None:
        errors.append(f"{MODULE_DOCS_PATH} Project Structure has no docs/ tree")
        return
    # The tree shows subdirectories once. Installed links still check individual files inside them.
    expected = set()
    for path in package_files:
        if path.parts[0] == "docs" and path.suffix == ".md":
            expected.add(path.name if len(path.parts) == 2 else path.parts[1] + "/")
    for name in sorted(expected - listed):
        errors.append(f"{MODULE_DOCS_PATH} Project Structure docs/ tree does not list docs/{name}")
    for name in sorted(listed - expected):
        errors.append(f"{MODULE_DOCS_PATH} Project Structure docs/ tree names docs/{name}, which is not a tracked doc")


def _doc_bullet(lines: list[str], prefix: str, errors: list[str], rel: str = CLI_DOC_PATH) -> str | None:
    """Return the first list item of the doc rel starting with prefix, sub-items included, or record its absence."""
    for idx, line in enumerate(lines):
        if line.startswith(prefix):
            end = next((j for j in range(idx + 1, len(lines)) if lines[j] and lines[j][0] != " "), len(lines))
            return "\n".join(lines[idx:end])
    errors.append(f"{rel} has no bullet starting {prefix}")
    return None


def check_install_option_docs(root: Path, errors: list[str]) -> None:
    """Check docs/cli-reference.md's --pam-only and --dry-run bullets against install.sh.

    The --pam-only bullet must name exactly the options of install.sh's --pam-only refusal message,
    and that message must name no option its only_options_seen --pam-only call accepts. The --dry-run
    bullet must pair --dry-run with exactly the modes install.sh accepts it with: the first option of
    each only_options_seen call that allows --dry-run (each of JOINT_MODES in theirs), plus DRY_RUN_ANCHORED_MODES.
    """
    doc_path = root / CLI_DOC_PATH
    script_path = root / "install.sh"
    missing = False
    for rel, path in ((CLI_DOC_PATH, doc_path), ("install.sh", script_path)):
        if not path.is_file():
            errors.append(f"{rel} is missing")
            missing = True
    if missing:
        return
    doc_lines = doc_path.read_text(encoding="utf-8").splitlines()
    script = script_path.read_text(encoding="utf-8", errors="replace")
    script_lines = [line for _, line in _logical_shell_lines(script.splitlines())]

    calls: list[tuple[int, list[str]]] = []
    for idx, line in enumerate(script_lines):
        # Joined lines can hold more than one call.
        for options in ONLY_OPTIONS_CALL_RE.findall(line):
            calls.append((idx, options.split()))

    # (a) --pam-only: doc list == refusal list, and no refused option is allowlisted.
    pam_call = next(((idx, opts) for idx, opts in calls if opts[0] == "--pam-only"), None)
    refusal: set[str] | None = None
    if pam_call is None:
        errors.append("install.sh has no only_options_seen --pam-only call")
    else:
        call_idx, allowlist = pam_call
        log_line = next(
            (line for line in script_lines[call_idx + 1 :] if line.lstrip().startswith('refuse_options "--pam-only')), None
        )
        if log_line is None:
            errors.append(
                'install.sh has no refuse_options "--pam-only ..." refusal line after its only_options_seen --pam-only call'
            )
        elif COMBINE_CLAUSE not in log_line:
            errors.append(f'install.sh --pam-only refusal message has no "{COMBINE_CLAUSE}" clause')
        else:
            refusal = set(LONG_OPTION_RE.findall(log_line.split(COMBINE_CLAUSE, 1)[1]))
            for opt in sorted(refusal & set(allowlist)):
                errors.append(
                    f"install.sh --pam-only refusal message names {opt}, "
                    "which its only_options_seen --pam-only call accepts"
                )
    pam_bullet = _doc_bullet(doc_lines, PAM_ONLY_BULLET, errors)
    if pam_bullet is not None:
        if COMBINE_CLAUSE not in pam_bullet:
            errors.append(f'{CLI_DOC_PATH} --pam-only bullet has no "{COMBINE_CLAUSE}" clause')
        elif refusal is not None:
            clause = pam_bullet.split(COMBINE_CLAUSE, 1)[1].partition("\n")[0]
            documented = {span for span in BACKTICK_SPAN_RE.findall(clause) if span.startswith("--")}
            for opt in sorted(refusal - documented):
                errors.append(
                    f"{CLI_DOC_PATH} --pam-only bullet does not name {opt}, "
                    "which the install.sh --pam-only refusal message names"
                )
            for opt in sorted(documented - refusal):
                errors.append(
                    f"{CLI_DOC_PATH} --pam-only bullet names {opt}, "
                    "which the install.sh --pam-only refusal message does not"
                )

    # (b) --dry-run: the bullet's paired modes == the modes install.sh accepts with --dry-run.
    paired = set()
    for _, opts in calls:
        if "--dry-run" in opts[1:]:
            paired |= JOINT_MODES & set(opts) if opts[0] in JOINT_MODES else {opts[0]}
    for mode, anchor in DRY_RUN_ANCHORED_MODES.items():
        if anchor not in script:
            errors.append(f"install.sh has no `{anchor}` line for the {mode} --dry-run row")
        paired.add(mode)
    dry_bullet = _doc_bullet(doc_lines, DRY_RUN_BULLET, errors)
    if dry_bullet is None:
        return
    start = dry_bullet.find(DRY_RUN_PAIR_CLAUSE)
    end = dry_bullet.find(")", start)
    if start < 0 or end < 0:
        errors.append(f'{CLI_DOC_PATH} --dry-run bullet has no "{DRY_RUN_PAIR_CLAUSE} ...)" clause')
        return
    documented = {
        span
        for span in BACKTICK_SPAN_RE.findall(dry_bullet[start + len(DRY_RUN_PAIR_CLAUSE) : end])
        if span.startswith("--")
    }
    for mode in sorted(paired - documented):
        errors.append(
            f"{CLI_DOC_PATH} --dry-run bullet does not pair {mode}, which install.sh accepts with --dry-run"
        )
    for mode in sorted(documented - paired):
        errors.append(
            f"{CLI_DOC_PATH} --dry-run bullet pairs {mode}, which install.sh does not accept with --dry-run"
        )


def _help_entry(script_lines: list[str], head: str, errors: list[str]) -> str | None:
    """Return the install.sh help entry whose first line starts with head, up to the next '  --' line."""
    for idx, line in enumerate(script_lines):
        if line.startswith(head) and line[len(head) : len(head) + 1] in ("", " "):
            end = next(
                (j for j in range(idx + 1, len(script_lines)) if script_lines[j].startswith("  --")),
                len(script_lines),
            )
            return "\n".join(script_lines[idx:end])
    errors.append(f'install.sh has no "{head}" help entry')
    return None


def _clause(text: str, start: str, stop: str, label: str, errors: list[str]) -> str | None:
    """Return the text after the first start up to the next stop, or record its absence."""
    begin = text.find(start)
    end = text.find(stop, begin + len(start)) if begin >= 0 else -1
    if end < 0:
        errors.append(f'{label} has no "{start}...{stop}" clause')
        return None
    return text[begin + len(start) : end]


def check_cross_doc_option_lists(root: Path, errors: list[str]) -> None:
    """Check the --install-session and --guided option lists agree across install.sh and the docs.

    The options that the install.sh --install-session help entry and the docs/cli-reference.md bullet
    list after "optional " must be the same set. Every --guided text must name each of
    GUIDED_KEY_OPTIONS as a whole option, except GUIDED_HELP_EXEMPT in the install.sh help entry.
    """
    texts: dict[str, list[str]] = {}
    for rel in ("install.sh", CLI_DOC_PATH, FEATURES_DOC_PATH):
        path = root / rel
        if path.is_file():
            texts[rel] = path.read_text(encoding="utf-8", errors="replace").splitlines()
        else:
            errors.append(f"{rel} is missing, so its --install-session and --guided option lists cannot be checked")
    if len(texts) < 3:
        return
    script = texts["install.sh"]

    session_sets: dict[str, set[str]] = {}
    label = "the install.sh --install-session help entry"
    entry = _help_entry(script, "  --install-session <path>", errors)
    clause = None if entry is None else _clause(entry, "optional ", ")", label, errors)
    if clause is not None:
        session_sets[label] = set(LONG_OPTION_RE.findall(clause))
    label = f"the {CLI_DOC_PATH} --install-session bullet"
    bullet = _doc_bullet(texts[CLI_DOC_PATH], "- `--install-session", errors)
    clause = None if bullet is None else _clause(bullet, "optional ", ")", label, errors)
    if clause is not None:
        firsts = (LONG_OPTION_RE.search(span) for span in BACKTICK_SPAN_RE.findall(clause))
        session_sets[label] = {match.group(0) for match in firsts if match}
    if len(session_sets) == 2:
        for opt in sorted(set().union(*session_sets.values())):
            lacking = [label for label, opts in session_sets.items() if opt not in opts]
            if lacking:
                errors.append(f"--install-session option {opt} is missing from {', '.join(lacking)}")

    guided: list[tuple[str, str, tuple[str, ...]]] = []
    for rel, prefix, label in (
        (CLI_DOC_PATH, "- `--guided`", "--guided bullet"),
        (FEATURES_DOC_PATH, "- **First-Run Wizard", "First-Run Wizard bullet"),
    ):
        bullet = _doc_bullet(texts[rel], prefix, errors, rel)
        if bullet is not None:
            guided.append((f"{rel} {label}", bullet, GUIDED_KEY_OPTIONS))
    entry = _help_entry(script, "  --guided", errors)
    if entry is not None:
        help_keys = tuple(opt for opt in GUIDED_KEY_OPTIONS if opt != GUIDED_HELP_EXEMPT)
        guided.append(("install.sh --guided help entry", entry, help_keys))
    for label, text, required in guided:
        # LONG_OPTION_RE is greedy, so --setup-gpg-x does not count as --setup-gpg.
        named = set(LONG_OPTION_RE.findall(text))
        for opt in required:
            if opt not in named:
                errors.append(f"{label} does not name --guided key option {opt}")


def _has_guard(body: list[str], guard: tuple[str, ...]) -> bool:
    """Return True if consecutive body lines contain the guard fragments in order."""
    lines = [line.strip() for line in body]
    return any(
        all(part in lines[idx + k] for k, part in enumerate(guard)) for idx in range(len(lines) - len(guard) + 1)
    )


def check_root_rules_doc(root: Path, errors: list[str]) -> None:
    """Check the docs/cli-reference.md Root and user rules section against the root guards of each mode.

    The rules come from the run_install_mode guards in ROOT_GUARD_PATTERNS, ROOT_RULE_ANCHORS and
    ROOT_CHECK_FREE_MODES. The section is split into clauses at ";" and ", while "; a clause saying
    "requires root" is root-required, one saying "without the root check" root-exempt, any other
    root-refusing. Each backtick span starting with -- is a doc form of its first word, with the variant
    --dry-run or diff when that follows. Every rule's forms must match ROOT_RULE_KINDS, every doc mode
    must have a rule, and every root guard in run_install_mode must match a pattern or an anchor.
    """
    doc_path = root / CLI_DOC_PATH
    missing = False
    for rel, path in ((CLI_DOC_PATH, doc_path), ("install.sh", root / "install.sh")):
        if not path.is_file():
            errors.append(f"{rel} is missing, so the Root and user rules cannot be checked")
            missing = True
    if missing:
        return
    try:
        package_files = _package_source_files(root)
    except (OSError, subprocess.CalledProcessError) as exc:
        errors.append(f"Cannot list lib/*.sh for the Root and user rules: {exc}")
        return
    sources = ["install.sh"] + sorted(
        str(path) for path in package_files if path.parent == Path("lib") and path.suffix == ".sh"
    )
    defs: dict[str, list[tuple[str, list[str]]]] = {}
    for rel in sources:
        lines = (root / rel).read_text(encoding="utf-8", errors="replace").splitlines()
        for idx, line in enumerate(lines):
            match = FUNC_DEF_RE.match(line)
            if match:
                end = next((j for j in range(idx + 1, len(lines)) if lines[j].rstrip() == "}"), len(lines))
                defs.setdefault(match.group(1), []).append((rel, lines[idx + 1 : end]))
    bodies: dict[str, tuple[str, list[str]] | None] = {}
    for name in dict.fromkeys(("run_install_mode", *(anchor[0] for anchor in ROOT_RULE_ANCHORS))):
        found = defs.get(name, [])
        bodies[name] = found[0] if len(found) == 1 else None
        if len(found) != 1:
            errors.append(
                f"install.sh and lib/*.sh define {name} {len(found)} times, not once, so its root guard cannot be checked"
            )

    rules: dict[str, str] = dict.fromkeys(ROOT_CHECK_FREE_MODES, "no-check")
    rules["--doctor"] = "doctor"
    if bodies["run_install_mode"] is not None:
        rel, lines = bodies["run_install_mode"]
        anchored = {guard[0] for func, guard, _ in ROOT_RULE_ANCHORS if func == "run_install_mode"}
        for idx, line in enumerate(lines):
            text = line.strip()
            if "$EUID -eq 0" not in text or text.startswith("#"):
                continue
            log_match = ROOT_GUARD_LOG_RE.match(lines[idx + 1].strip()) if idx + 1 < len(lines) else None
            if text in ROOT_GUARD_PATTERNS and log_match:
                rules.update(dict.fromkeys(LONG_OPTION_RE.findall(log_match.group(1)), ROOT_GUARD_PATTERNS[text]))
            elif text not in anchored:
                errors.append(f"{rel} run_install_mode has a $EUID -eq 0 guard that matches no root rule: {text}")
    for func, guard, modes in ROOT_RULE_ANCHORS:
        rules.update(modes)
        if bodies[func] is not None and not _has_guard(bodies[func][1], guard):
            errors.append(
                f"{bodies[func][0]} {func} has no `{' ... '.join(guard)}` root guard for {', '.join(modes)}"
            )

    label = f"{CLI_DOC_PATH} Root and user rules"
    doc_lines = doc_path.read_text(encoding="utf-8").splitlines()
    if ROOT_RULES_HEADING not in doc_lines:
        errors.append(f"{CLI_DOC_PATH} has no {ROOT_RULES_HEADING} section")
        return
    start = doc_lines.index(ROOT_RULES_HEADING) + 1
    end = next((j for j in range(start, len(doc_lines)) if doc_lines[j].startswith("## ")), len(doc_lines))
    forms: dict[str, set[tuple[str, str]]] = {}
    for clause in ROOT_CLAUSE_SPLIT_RE.split(" ".join(doc_lines[start:end])):
        if "requires root" in clause:
            cls = ROOT_REQUIRED
        elif "without the root check" in clause:
            cls = ROOT_EXEMPT
        else:
            cls = ROOT_REFUSING
        for span in BACKTICK_SPAN_RE.findall(clause):
            if span.startswith("--"):
                mode, *rest = span.split()
                # The advice to run --status for one's own home says nothing about its root check.
                if mode in ROOT_CHECK_FREE_MODES and clause.lstrip().startswith("also run "):
                    continue
                rest = [tok.strip("[]") for tok in rest]
                variant = "--dry-run" if "--dry-run" in rest else "diff" if "diff" in rest else ""
                forms.setdefault(mode, set()).add((cls, variant))

    for mode, kind in sorted(rules.items()):
        named = forms.get(mode, set())
        required, forbidden = ROOT_RULE_KINDS[kind]
        if not named:
            errors.append(f"{label} does not name {mode}")
            continue
        for cls, variant in sorted(required - named):
            errors.append(f"{label} does not list `{f'{mode} {variant}'.rstrip()}` as {cls} ({kind} rule)")
        for cls, variant in sorted(named):
            if (cls, None) in forbidden or (cls, variant) in forbidden:
                errors.append(
                    f"{label} lists `{f'{mode} {variant}'.rstrip()}` as {cls}, which the {kind} rule of {mode} forbids"
                )
    for mode in sorted(forms.keys() - rules.keys()):
        errors.append(f"{label} names {mode}, which matches no root guard")


def check_doc_citations(root: Path, errors: list[str]) -> None:
    """Check docs/development.md cites code by `name` (`path`) anchors, not line numbers.

    Text between DOC_DATED_OPEN_RE and DOC_DATED_CLOSE lines is a dated record that keeps its
    line numbers. Everywhere else a `path:N` or bare `:N` citation is an error, and so is a
    `name` (`path`) or `name` in `path` anchor whose .sh or .py path is untracked or does not define
    `name`: a shell function or a `name=` at the start of a line (indented nested test helpers and
    caller-scoped outputs included), a Python def or class, or a top-level Python name.
    """
    doc_path = root / MODULE_DOCS_PATH
    if not doc_path.is_file():
        return
    try:
        tracked = {str(path) for path in _package_source_files(root)}
    except (OSError, subprocess.CalledProcessError) as exc:
        errors.append(f"Cannot list tracked files: {exc}")
        return

    live: list[str] = []
    dated_start: int | None = None
    for line_no, line in enumerate(doc_path.read_text(encoding="utf-8").splitlines(), start=1):
        if DOC_DATED_OPEN_RE.match(line):
            if dated_start is not None:
                errors.append(f"{MODULE_DOCS_PATH}:{line_no}: dated record opened inside the one at line {dated_start}")
            dated_start = line_no
            live.append("")
            continue
        if line.strip() == DOC_DATED_CLOSE:
            if dated_start is None:
                errors.append(f"{MODULE_DOCS_PATH}:{line_no}: {DOC_DATED_CLOSE} without an open dated record")
            dated_start = None
            live.append("")
            continue
        live.append("" if dated_start is not None else line)
        if dated_start is None:
            for match in DOC_LINE_CITATION_RE.finditer(line):
                errors.append(
                    f"{MODULE_DOCS_PATH}:{line_no}: line-number citation {match.group(0)} outside a dated "
                    "record; cite `name` (`path`) instead"
                )
    if dated_start is not None:
        errors.append(f"{MODULE_DOCS_PATH}:{dated_start}: dated record is never closed with {DOC_DATED_CLOSE}")

    text = "\n".join(live)
    defined: dict[str, set[str]] = {}
    for match in DOC_ANCHOR_RE.finditer(text):
        name, rel = match[1], match[2] or match[3]
        def_re = DOC_ANCHOR_DEF_RES.get(Path(rel).suffix)
        if def_re is None:
            continue
        line_no = text.count("\n", 0, match.start()) + 1
        if rel not in tracked:
            errors.append(f"{MODULE_DOCS_PATH}:{line_no}: anchor `{name}` (`{rel}`) names an untracked file")
            continue
        if rel not in defined:
            source = (root / rel).read_text(encoding="utf-8", errors="replace")
            defined[rel] = {m.group(1) or m.group(2) for m in def_re.finditer(source)}
        if name not in defined[rel]:
            errors.append(
                f"{MODULE_DOCS_PATH}:{line_no}: anchor `{name}` (`{rel}`) names no function, "
                f"class or assigned variable in {rel}"
            )


def check_repo_integrity(root: Path) -> list[str]:
    """Run all repository integrity checks against root and return a list of error strings."""
    errors: list[str] = []
    destinations, installs = check_aurgen_manifest(root, errors)
    check_alpm_hook(root, destinations, installs, errors)
    check_frozen_checksums(root, errors)
    check_python_invocations(root, errors)
    check_case_sources(root, errors)
    check_no_bytecode_artifacts(root, errors)
    check_module_docs(root, errors)
    check_docs_tree(root, errors)
    check_install_option_docs(root, errors)
    check_cross_doc_option_lists(root, errors)
    check_root_rules_doc(root, errors)
    check_doc_citations(root, errors)
    return errors


def main(argv: list[str] | None = None) -> int:
    """CLI entry point for repository integrity checks."""
    parser = argparse.ArgumentParser(
        description=(
            "Verify aurgen manifest, ALPM hooks, frozen SHA-256 checksums, -B Python hygiene, "
            "and the lib/ module docs and code citations in docs/development.md."
        )
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Repository root directory (defaults to parent of tests/).",
    )
    args = parser.parse_args(argv)
    root = args.root.resolve()
    errors = check_repo_integrity(root)
    if errors:
        for err in errors:
            print(f"Error: {err}", file=sys.stderr)
        return 1
    print("Repository integrity checks passed.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
