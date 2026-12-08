#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
"""Validate lightXDM packaging manifests, frozen SHA-256 files, bytecode-free Python calls, and module docs."""

from __future__ import annotations

import argparse
from fnmatch import fnmatchcase
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import shlex
import subprocess
import sys

FROZEN_POLKIT_PATH = "polkit/49-nopasswd.rules"
FROZEN_POLKIT_SHA256 = "5f0b2207f050dd9f56f748c54cb2956abbc894f5bb85aecc47cdbee230316b2a"

FROZEN_LICENSE_PATH = "LICENSE"
FROZEN_LICENSE_SHA256 = "3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986"

MANDATORY_COPY_SOURCES = {
    "bin": "usr/bin",
    "dotfiles": "usr/share/$pkgname/dotfiles",
    "pam": "usr/share/$pkgname/pam",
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
MANDATORY_POST_PACKAGE_FILES = set(LAUNCHER_SCRIPTS.values()) | {"README.md"}
# aurgen's source filter drops hidden files and docs; package.keep must re-admit these paths.
# A trailing slash makes aurgen keep a directory prefix, so "docs" alone would keep nothing.
MANDATORY_KEEP_ENTRIES = ("README.md", "docs/", "dotfiles/")
ALPM_HOOK_SOURCE = "alpm/lightxdm-login-pacnew.hook"
ALPM_HOOK_DEST = "/usr/share/libalpm/hooks/lightxdm-login-pacnew.hook"
ALPM_HOOK_TRIGGER_EXPECTED = {
    "Operation": "Upgrade",
    "Type": "Path",
    "Target": "etc/pam.d/login",
}
ALPM_HOOK_ACTION_WHEN = "PostTransaction"
ALPM_HOOK_ACTION_KEYS = {"Description", "When", "Exec", "Depends"}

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
URL_SCHEME_RE = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*:")
LAUNCHER_TARGET_RE = re.compile(
    r'^[ \t]*(?:exec[ \t]+bash|source|\.)[ \t]+"\$\{LIGHTXDM_DIR:-(/[^}\n]+)\}/([^"\n]+)"', re.MULTILINE
)
# The two ways entry scripts load a module: beside the script, or from SCRIPT_DIR.
SOURCED_LIB_RE = re.compile(
    r'^[ \t]*(?:\.|source)[ \t]+"(?:\$\(dirname (?:-- )?"\$\{BASH_SOURCE\[0\]\}"\)|\$\{?SCRIPT_DIR\}?)/lib/([A-Za-z0-9_][A-Za-z0-9_./-]*\.sh)"'
)
MODULE_DOCS_PATH = "docs/development.md"
# lib/x11-startup.sh renders the bundled X11 launchers rather than holding functions extracted from
# install.sh, so the "Script modules" text describes it instead of a heading of its own.
MODULE_DOCS_NO_HEADING = {"x11-startup.sh"}
STRUCTURE_LIB_LINE_RE = re.compile(r"^\W*lib/\s+#(.*)$")
MODULE_NAME_RE = re.compile(r"[A-Za-z0-9_.-]+\.sh")
LINT_ENTRY_MODULE_RE = re.compile(r"`lib/([A-Za-z0-9_.-]+\.sh)`")
MODULE_HEADING_RE = re.compile(r"^### `lib/([A-Za-z0-9_.-]+\.sh)`")
HOOK_SECTION_RE = re.compile(r"^\[([^\[\]]+)\]$")
HOOK_KEY_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_-]*$")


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
                elif (items := _parse_flow_list(cleaned_val)) is not None:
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
) -> tuple[str, str | None, str | None, dict[str, str] | None]:
    """Validate aur/aurgen.install.yaml sections and return (pkgname, pam_source, pam_dest, installs)."""
    yaml_path = root / "aur" / "aurgen.install.yaml"
    if not yaml_path.is_file():
        errors.append("Missing packaging manifest: aur/aurgen.install.yaml")
        return "lightxdm", None, None, None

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
        return pkgname, None, None, None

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

    pam_fields = next((f for f in copy_sections.values() if f.get("source", "").rstrip("/") == "pam"), None)
    pam_source = pam_fields["source"].rstrip("/") if pam_fields else None
    pam_dest = pam_fields["destination"].rstrip("/") if pam_fields else None
    return pkgname, pam_source, pam_dest, installs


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
        for src in (script, *sourced_cache[script]):
            required[os.path.normpath(os.path.join(match.group(1), src))] = src

    for dest, src in required.items():
        if installs.get(dest) != src:
            errors.append(f"aur/aurgen.install.yaml missing runtime path: {dest} (from {src})")


def check_installed_paths(
    root: Path,
    pkgname: str,
    package_files: set[Path],
    copy_rules: dict[str, tuple[str, list[str]]],
    post_package: list[str],
    errors: list[str],
) -> dict[str, str]:
    """Verify packaged launcher paths and relative Markdown links, returning installed path mappings."""

    def installed_path(dest_dir: str, rel: str) -> str:
        dest_dir = dest_dir.replace("${pkgname}", pkgname).replace("$pkgname", pkgname)
        return os.path.normpath(os.path.join("/", dest_dir, rel))

    # Installed path -> repo-relative source, as the PKGBUILD's copy_tree and post_package lay them out.
    installs: dict[str, str] = {}
    for src_rel, (dest_rel, excludes) in copy_rules.items():
        for path in package_files:
            if not path.is_relative_to(src_rel):
                continue
            rel = path.relative_to(src_rel).as_posix()
            # copy_tree excludes entries matching find -path "$abs_src/$exclude" or "$abs_src/$exclude/*".
            if any(_matches_copy_exclude(rel, pattern) for pattern in excludes):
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
        target_dir = tokens[target_idx].removeprefix("${pkgdir}").removeprefix("$pkgdir")
        for src_file in _extract_post_package_sources([cmd]):
            path = Path(src_file)
            if path in package_files:
                installs[installed_path(target_dir, path.name)] = path.as_posix()

    check_launcher_paths(root, installs, errors)
    for inst, rel in sorted(installs.items()):
        doc = root / rel
        if not rel.endswith(".md") or not doc.is_file():
            continue
        for target in dict.fromkeys(MARKDOWN_LINK_RE.findall(doc.read_text(encoding="utf-8"))):
            link_path = target.split("#", 1)[0]
            if not link_path.endswith(".md") or link_path.startswith("/") or URL_SCHEME_RE.match(link_path):
                continue
            resolved = os.path.normpath(os.path.join(os.path.dirname(inst), link_path))
            if resolved not in installs:
                errors.append(f"{rel} links to {target}, but the package installs no {resolved}")
    return installs


def _parse_alpm_hook(hook_path: Path, errors: list[str]) -> dict[str, dict[str, list[str]]]:
    """Parse an ALPM .hook file into section -> key -> values and record syntax errors."""
    sections: dict[str, dict[str, list[str]]] = {}
    current_section: str | None = None
    active_fields: dict[str, list[str]] | None = None

    for line_no, raw_line in enumerate(hook_path.read_text(encoding="utf-8").splitlines(), start=1):
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        sec_match = HOOK_SECTION_RE.match(stripped)
        if sec_match:
            sec_name = sec_match.group(1)
            current_section = sec_name
            if sec_name not in ("Trigger", "Action"):
                errors.append(f"{ALPM_HOOK_SOURCE}:{line_no}: unexpected section '[{sec_name}]'")
                active_fields = {}
            elif sec_name in sections:
                errors.append(f"{ALPM_HOOK_SOURCE}:{line_no}: duplicate [{sec_name}] section")
                active_fields = {}
            else:
                active_fields = {}
                sections[sec_name] = active_fields
            continue

        if "=" not in stripped:
            errors.append(f"{ALPM_HOOK_SOURCE}:{line_no}: malformed line: {stripped!r}")
            continue
        key, val = stripped.split("=", 1)
        key = key.strip()
        val = val.strip()
        if not HOOK_KEY_RE.match(key):
            errors.append(f"{ALPM_HOOK_SOURCE}:{line_no}: malformed key: {stripped!r}")
            continue
        if current_section is None or active_fields is None:
            errors.append(f"{ALPM_HOOK_SOURCE}:{line_no}: entry '{key}' appears outside any section")
            continue
        active_fields.setdefault(key, []).append(val)

    return sections


def _validate_alpm_hook_sections(sections: dict[str, dict[str, list[str]]], errors: list[str]) -> str | None:
    """Validate [Trigger] and [Action] fields and return the [Action] Exec= value if present."""
    trigger = sections.get("Trigger")
    if trigger is None:
        errors.append(f"{ALPM_HOOK_SOURCE} missing [Trigger] section")
    else:
        for key in sorted(set(trigger) - set(ALPM_HOOK_TRIGGER_EXPECTED)):
            errors.append(f"{ALPM_HOOK_SOURCE} [Trigger] has unexpected key '{key}'")
        for key, expected in ALPM_HOOK_TRIGGER_EXPECTED.items():
            values = trigger.get(key, [])
            if not values:
                errors.append(f"{ALPM_HOOK_SOURCE} [Trigger] missing {key} = {expected}")
                continue
            if len(values) > 1:
                errors.append(f"{ALPM_HOOK_SOURCE} [Trigger] has duplicate {key} entries: {values!r}")
            for value in values:
                if key == "Target" and value.startswith("/"):
                    errors.append(
                        f"{ALPM_HOOK_SOURCE} [Trigger] Target must not have a leading slash: "
                        f"got {value!r}, expected {expected!r}"
                    )
                elif value != expected:
                    errors.append(
                        f"{ALPM_HOOK_SOURCE} [Trigger] {key} = {value!r}, expected {expected!r}"
                    )

    action = sections.get("Action")
    if action is None:
        errors.append(f"{ALPM_HOOK_SOURCE} missing [Action] section")
        return None

    for key in sorted(set(action) - ALPM_HOOK_ACTION_KEYS):
        errors.append(f"{ALPM_HOOK_SOURCE} [Action] has unexpected key '{key}'")

    when_values = action.get("When", [])
    if not when_values:
        errors.append(f"{ALPM_HOOK_SOURCE} [Action] missing When = {ALPM_HOOK_ACTION_WHEN}")
    else:
        if len(when_values) > 1:
            errors.append(f"{ALPM_HOOK_SOURCE} [Action] has duplicate When entries: {when_values!r}")
        for value in when_values:
            if value != ALPM_HOOK_ACTION_WHEN:
                errors.append(
                    f"{ALPM_HOOK_SOURCE} [Action] When = {value!r}, expected {ALPM_HOOK_ACTION_WHEN!r}"
                )

    exec_values = action.get("Exec", [])
    if not exec_values:
        errors.append(f"{ALPM_HOOK_SOURCE} [Action] missing Exec = line")
        return None
    if len(exec_values) > 1:
        errors.append(f"{ALPM_HOOK_SOURCE} [Action] has duplicate Exec = lines")
    exec_value = exec_values[0]
    if not exec_value:
        errors.append(f"{ALPM_HOOK_SOURCE} [Action] Exec = is empty")
        return None
    return exec_value


def check_alpm_hook(
    root: Path,
    pkgname: str,
    pam_source: str | None,
    pam_dest: str | None,
    installs: dict[str, str] | None,
    errors: list[str],
) -> None:
    """Verify alpm/lightxdm-login-pacnew.hook sections, packaging, and Exec= script target."""
    hook_path = root / ALPM_HOOK_SOURCE
    if not hook_path.is_file():
        errors.append(f"Missing ALPM hook: {ALPM_HOOK_SOURCE}")
        return

    if installs is not None and installs.get(ALPM_HOOK_DEST) != ALPM_HOOK_SOURCE:
        errors.append(
            f"aur/aurgen.install.yaml missing ALPM hook path: {ALPM_HOOK_DEST} (from {ALPM_HOOK_SOURCE})"
        )

    sections = _parse_alpm_hook(hook_path, errors)
    exec_value = _validate_alpm_hook_sections(sections, errors)
    if not exec_value:
        return

    try:
        tokens = shlex.split(exec_value)
    except ValueError as exc:
        errors.append(f"{ALPM_HOOK_SOURCE} Exec = parse failure: {exc}")
        return
    if not tokens:
        errors.append(f"{ALPM_HOOK_SOURCE} Exec = is empty")
        return

    idx = 0
    if tokens[0] in SHELL_INTERPRETERS:
        idx = 1
    elif tokens[0] in ("env", "/usr/bin/env") and len(tokens) >= 2 and Path(tokens[1]).name in ("sh", "bash"):
        idx = 2
    while idx < len(tokens) and tokens[idx].startswith("-"):
        idx += 1

    if idx >= len(tokens):
        errors.append(f"{ALPM_HOOK_SOURCE} Exec = missing script path: {exec_value}")
        return

    script_target = tokens[idx]
    expected_src: str | None = None
    if pam_source is not None and pam_dest is not None:
        expanded_pam_dest = pam_dest.replace("${pkgname}", pkgname).replace("$pkgname", pkgname)
        pam_dest_abs = "/" + expanded_pam_dest.strip("/")
        prefix = pam_dest_abs + "/"
        if not script_target.startswith(prefix):
            errors.append(
                f"{ALPM_HOOK_SOURCE} Exec = target '{script_target}' does not resolve inside pam destination '{pam_dest_abs}'"
            )
            return

        rel_script = script_target[len(prefix):]
        if not _is_safe_rel_path(rel_script) or not (root / pam_source / rel_script).is_file():
            errors.append(
                f"{ALPM_HOOK_SOURCE} Exec = target '{script_target}' missing on disk at '{pam_source}/{rel_script}'"
            )
            return
        expected_src = PurePosixPath(pam_source, rel_script).as_posix()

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
    """Verify frozen polkit rule and LICENSE SHA-256 digests and uninstall.sh polkit hash list."""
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

    uninstall_file = root / "uninstall.sh"
    if not uninstall_file.is_file():
        errors.append("Missing uninstall.sh for LIGHTXDM_OLD_POLKIT_HASHES verification")
    else:
        text = uninstall_file.read_text(encoding="utf-8")
        match = re.search(r"LIGHTXDM_OLD_POLKIT_HASHES=\((.*?)\)", text, re.DOTALL)
        if not match:
            errors.append("uninstall.sh missing LIGHTXDM_OLD_POLKIT_HASHES=(...) array")
        else:
            hashes = re.findall(r"[0-9a-f]{64}", match.group(1))
            if FROZEN_POLKIT_SHA256 not in hashes:
                errors.append(
                    f"uninstall.sh LIGHTXDM_OLD_POLKIT_HASHES missing current frozen hash {FROZEN_POLKIT_SHA256}"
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
                env_tok = tokens[idx]
                if env_tok == "--":
                    idx += 1
                    break
                if env_tok in ENV_OPTIONS_TAKE_VALUE:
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


def check_module_docs(root: Path, errors: list[str]) -> None:
    """Check that docs/development.md names every tracked lib/*.sh module, and no other, in each module list."""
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
    in_lint_bullet = False
    for line in doc_path.read_text(encoding="utf-8").splitlines():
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
        match = MODULE_HEADING_RE.match(line)
        if match:
            headings.add(match.group(1))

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


def check_repo_integrity(root: Path) -> list[str]:
    """Run all repository integrity checks against root and return a list of error strings."""
    errors: list[str] = []
    pkgname, pam_source, pam_dest, installs = check_aurgen_manifest(root, errors)
    check_alpm_hook(root, pkgname, pam_source, pam_dest, installs, errors)
    check_frozen_checksums(root, errors)
    check_python_invocations(root, errors)
    check_no_bytecode_artifacts(root, errors)
    check_module_docs(root, errors)
    return errors


def main(argv: list[str] | None = None) -> int:
    """CLI entry point for repository integrity checks."""
    parser = argparse.ArgumentParser(
        description=(
            "Verify aurgen manifest, ALPM hook path, frozen SHA-256 checksums, -B Python hygiene, "
            "and the lib/ module lists in docs/development.md."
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
