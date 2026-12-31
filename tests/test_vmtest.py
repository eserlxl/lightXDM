#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
"""Host-side unit tests for tests/qemu/vmtest.py and the functions of tests/docker-arch.sh."""

import errno
import hashlib
import io
import itertools
import json
import multiprocessing
import os
import re
import shlex
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from contextlib import contextmanager, redirect_stderr
from types import SimpleNamespace
from unittest import mock

TESTS_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(TESTS_DIR)
QEMU_DIR = os.path.join(TESTS_DIR, "qemu")

if QEMU_DIR not in sys.path:
    sys.path.insert(0, QEMU_DIR)

import vmtest  # noqa: E402


@contextmanager
def _stub_clock():
    """Advance monotonic time when the driver sleeps or an SSH stub consumes time."""
    clock = SimpleNamespace(now=0.0)

    def advance(seconds):
        clock.now += seconds

    with mock.patch("vmtest.time.monotonic", lambda: clock.now), mock.patch("vmtest.time.sleep", advance):
        yield clock


def _make_fake_qmp_socket(incoming_lines):
    """Return a mock socket whose makefile('rwb') feeds incoming_lines and records writes."""
    raw_in = io.BytesIO(b"".join(
        line.encode() + b"\n" if isinstance(line, str) else line for line in incoming_lines
    ))
    raw_out = io.BytesIO()

    class FakeStream:
        def readline(self):
            return raw_in.readline()

        def write(self, data):
            return raw_out.write(data)

        def flush(self):
            raw_out.flush()

    sock = mock.MagicMock()
    sock.makefile.return_value = FakeStream()
    return sock, raw_out


def _stub_host_ports(test):
    """Use real file locks in the fixture and a stub for the TCP bind. QMP uses local Unix sockets."""
    real_socket = socket.socket
    probe = mock.MagicMock()
    probe.__enter__.return_value = probe

    def make_socket(family=socket.AF_INET, *args, **kwargs):
        return probe if family == socket.AF_INET else real_socket(family, *args, **kwargs)

    for patch in (mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": test.tmpdir.name}),
                  mock.patch("vmtest.socket.socket", side_effect=make_socket)):
        patch.start()
        test.addCleanup(patch.stop)
    return probe


def _verify_session_report(desktop, session_type, keyring):
    """Return a passing --verify-session --json document; keyring is that check's status."""
    statuses = {"tty": "ok", "type": "ok", "keyring": keyring, "power_off": "ok",
                "gpg_agent_display": "skip", "activation_display": "ok"}
    return {
        "mode": "verify-session", "ok": True, "status": "pass", "failures": 0, "de": desktop,
        "session_id": "2", "session_id_source": "env",
        "session": {"tty": "tty1", "expected_tty": "tty1", "type": session_type, "logind_type": session_type,
                    "expected_type": session_type, "class": "user"},
        "checks": [{"name": name, "status": status, "detail": "", "fix": None} for name, status in statuses.items()],
    }


class _FakeSession:
    """Answer --verify-session in a session, and systemctl --user, for one desktop with a shared user manager."""

    def __init__(self, desktop, session_type, keyring):
        self.desktop, self.session_type, self.keyring = desktop, session_type, keyring
        self.var, self.value = ("WAYLAND_DISPLAY", "wayland-0") if session_type == "wayland" else ("DISPLAY", ":0")
        self.manager = {"HOME": "/home/tester", self.var: self.value}

    def user_manager(self, cmd):
        verb, *args = shlex.split(cmd.partition("systemctl --user ")[2])
        if verb == "show-environment" and not args:
            return (0, "".join(f"{var}={value}\n" for var, value in self.manager.items()), "")
        if verb == "unset-environment" and len(args) == 1:
            self.manager.pop(args[0], None)
        elif verb == "set-environment" and len(args) == 1:
            self.manager.update([args[0].split("=", 1)])
        else:
            raise AssertionError(f"unexpected user manager cmd: {cmd}")
        return (0, "", "")

    def run_in_session(self, cmd, timeout=600):
        if cmd == "printenv WAYLAND_DISPLAY" and self.session_type == "wayland":
            return (0, self.value + "\n", "")
        option = cmd.removeprefix(f"{vmtest.INSTALLER} --verify-session")
        in_sync = self.manager.get(self.var) == self.value
        repair = f"dbus-update-activation-environment --systemd {self.var}"
        if option == cmd:
            raise AssertionError(f"unexpected in-session cmd: {cmd}")
        if option == "":
            return (0 if in_sync else 1, f"Activation display: {'ok' if in_sync else 'fail'}\n", "")
        if option == " --json":
            report = _verify_session_report(self.desktop, self.session_type, self.keyring)
            if not in_sync:
                report.update(ok=False, status="fail", failures=1)
                report["checks"][-1]["status"] = "fail"
            return (0 if in_sync else 1, json.dumps(report), "")
        if option == " --sync-env --dry-run":
            return (0, "", "") if in_sync else (1, f"would run: {repair}\n", "")
        if option == " --sync-env":
            self.manager[self.var] = self.value
            return (0, "" if in_sync else f"synced: activation_display ({repair})\n", "")
        raise AssertionError(f"unexpected in-session cmd: {cmd}")


def _doctor_report(desktop):
    """Return a passing --doctor --json document with one warning."""
    return {
        "mode": "doctor", "healthy": True, "status": "warn", "issues": 0, "warnings": 1, "de": desktop,
        "summary": "Doctor: PASS (0 issue(s), 1 warning(s))",
        "checks": [{"name": "Autologin", "status": "ok", "detail": ""},
                   {"name": "Keymap", "status": "warn", "detail": "no console keymap"}],
    }


def _doctor_reply(cmd, desktop):
    """Answer the prose and the --json --doctor command as a healthy guest does."""
    prefix = f"su - {vmtest.USER} -s /bin/bash -c '{vmtest.INSTALLER} --doctor"
    report = _doctor_report(desktop)
    if cmd == f"{prefix}' 2>&1":
        return (0, f"Autologin: ok\nKeymap: WARN (no console keymap)\n{report['summary']}\n", "")
    if cmd == f"{prefix} --json'":
        return (0, json.dumps(report), "")
    raise AssertionError(f"unexpected --doctor cmd: {cmd}")


LOGIN_START = 1766500000
ONE_START = (0, f"{LOGIN_START}\n", "")  # the attempt counter after a healthy login
SHOW_SESSION = "loginctl show-session $s -p TTY -p Service -p Active"


def _session_replies(session):
    """Answer the guest commands of a passing session_checks() for a _FakeSession, wait_proc()'s pgrep left out."""
    wayland, plasma = session.session_type == "wayland", session.desktop == "plasma"
    backend, collection = ("kwallet", "kdewallet") if plasma else ("gnome", "login")
    return {
        SHOW_SESSION: (0, "TTY=tty1\nService=login\nActive=yes\n", ""),
        f"grep -x XDG_SESSION_TYPE={session.session_type}": (0, "", ""),
        "pgrep -x Xorg": (1, "", "") if wayland else (0, "99\n", ""),
        **({"gpg-connect-agent": (0, "D DISPLAY=:1\0\nD WAYLAND_DISPLAY=wayland-0\0\nOK\n", "")} if wayland else {}),
        **({"ksecretd --pam-login": (0, "42\n", "")} if plasma else {}),
        f"/org/freedesktop/secrets/collection/{collection} org.freedesktop.Secret.Collection Locked": (0, "b false\n", ""),
        f"--check-keyring {backend}": (0, f"collection '{collection}' is unlocked\n", ""),
        "pkcheck": (0, "rc=124\n", ""),
        "grep -E 'polkit|policykit|lxpolkit'": (0, "polkit-gnome-authentication-agent-1\n", ""),
        "systemctl --user": lambda cmd, stdin: session.user_manager(cmd),
        "--doctor": lambda cmd, stdin: _doctor_reply(cmd, session.desktop),
        "/lightxdm/startx-attempts": ONE_START,
    }


def _failed_doctor(desktop, *names):
    """Answer --doctor --json as a guest does on which the named checks fail."""
    report = _doctor_report(desktop)
    report.update(healthy=False, status="fail", issues=len(names), warnings=0,
                  summary=f"Doctor: FAIL ({len(names)} issue(s) found above)",
                  checks=[{"name": name, "status": "fail", "detail": ""} for name in names])
    return (1, json.dumps(report), "")


def _as_user(args):
    return f"su - tester -s /bin/bash -c 'bash /home/tester/lightXDM/install.sh {args}'"


class _LaneGuest:
    """Stand in for ssh in one lane.

    answers, then replies, map a substring of a command to its (rc, out, err), to an exception to raise, or to a
    callable that takes (cmd, stdin) and returns such a tuple; the first matching key wins.
    """

    def __init__(self, replies, answers=None):
        self.replies, self.answers, self.calls = replies, answers or {}, []

    def __call__(self, cmd, timeout=600, stdin=None):
        self.calls.append((cmd, stdin))
        for table in (self.answers, self.replies):
            for key, reply in table.items():
                if key in cmd:
                    if isinstance(reply, Exception):
                        raise reply
                    return reply(cmd, stdin) if callable(reply) else reply
        raise AssertionError(f"unexpected guest cmd: {cmd}")


def _change_answer(guest, key, change, *turns):
    """Let guest do what it does for a command with key, but pass its (rc, out, err) through change.

    turns counts the commands with key and names the changed ones; without turns all are.
    """
    calls = itertools.count(1)

    def answer(cmd, stdin):
        reply = next(reply for part, reply in guest.replies.items() if part in cmd)
        reply = reply(cmd, stdin) if callable(reply) else reply
        return change(*reply) if next(calls) in turns or not turns else reply

    guest.answers[key] = answer
    return guest


def _recovery_guest(answers=None):
    """Return the stand-in guest of recovery_checks(); answers replace single replies.

    Its attribute state holds what the replies share after the crash loop: the pause marker and each launcher's checksum.
    """
    marker = "/home/tester/.config/lightxdm/no-autostart"
    desktop = vmtest.TARGET
    launcher = ".wayland-session" if vmtest.SESSION_TYPE == "wayland" else ".xinitrc"
    state = {"marker": True, launcher: "template", ".wayland-session": "broken"}
    # The real --doctor also fails on the broken launcher itself, so a failing report alone proves nothing.
    launcher_fault = "Session command" if launcher == ".wayland-session" else "Wayland launcher shadow"

    def write_launcher(cmd, stdin):
        # On Wayland the real --resume-autostart refuses this launcher only for its missing command.
        for part in (vmtest.RECOVERY_PROBE.encode(), b"\nexec /nonexistent/"):
            if part not in (stdin or b""):
                raise AssertionError(f"the failing launcher lacks {part!r}: {stdin!r}")
        return (0, "", "")

    def read_state(cmd, stdin):
        checksum = state.get(cmd.rpartition("/")[2])
        return (0 if checksum else 1, ("present\n" if state["marker"] else "absent\n") +
                (f"{checksum}  -\n" if checksum else ""), "" if checksum else "No such file or directory\n")

    def recover(cmd, stdin):
        state.pop(".wayland-session", None)
        state.update({"marker": False, launcher: "template"})
        return (0, "", f"=> Removed auto-start pause marker {marker}\n=> Home recovery complete for {desktop}.\n")

    def compare_launcher(cmd, stdin):
        if state.get(launcher) != "template":
            return (1, "", "launchers differ\n")
        left = launcher == ".xinitrc" and ".wayland-session" in state and "if [ -e /home/tester/.wayland-session ]" in cmd
        return (1, "/home/tester/.wayland-session still exists\n", "") if left else (0, "", "")

    def pause(cmd, stdin):
        state["marker"] = True
        return (0, "", "")

    def resume(cmd, stdin):
        if state.get(".wayland-session") == "broken":
            return (1, "", "=> Active launcher fails its check — restore it: install.sh --recover\n")
        if not state["marker"]:
            return (0, "", f"=> TTY1 auto-start is not paused ({marker} not present).\n")
        state["marker"] = False
        return (0, "", f"=> Removed auto-start pause marker {marker}\n")

    guest = _LaneGuest({
        "cat > ~/.wayland-session": write_launcher,
        f"test -f {marker}": (0, "", ""),
        "systemctl is-active getty@tty1": (0, "active\n", ""),
        "test -f /home/tester/recovery-shell-ok": (0, "", ""),
        _as_user("--session-journal on"): (0, "", "=> Enabled TTY1 session journal.\n"),
        _as_user("--doctor"): (1, f"{launcher_fault}: FAIL (broken)\nAuto-start pause: FAIL (paused)\n"
                                  "Doctor: FAIL (2 issue(s) found above)\n", ""),
        _as_user("--doctor --json"): _failed_doctor(desktop, launcher_fault, "Auto-start pause"),
        "journalctl --sync": (0, "", ""),
        _as_user("--session-log"): (
            0, f"Session log: journalctl -t lightxdm (window A..B, anchored on {marker}, crash window 30s)\n"
               f"2026-12-23T12:00:00+00:00 vm lightxdm[812]: {vmtest.RECOVERY_PROBE}\n", ""),
        "sha256sum < /home/tester/": read_state,
        _as_user("--resume-autostart"): resume,
        _as_user("--resume-autostart --dry-run"): (0, f"Remove auto-start pause marker: {marker}\n", ""),
        _as_user("--recover"): recover,
        _as_user("--recover --dry-run"): (
            0, f"Recovering lightXDM home session for de={desktop} (dry run; no files changed)\n", ""),
        "cmp /home/tester/lightXDM/dotfiles/": compare_launcher,
        f"su - tester -s /bin/bash -c ': > {marker}'": pause,
    }, answers)
    guest.state = state
    return guest


PRESET_STATUS = (0, "disabled\npreset user tester (/x)\n", "")
# What a lane asks run_vm()'s guest about TTY1 after a first install and after an uninstall.
_TTY1_REPLIES = {
    "enable-autologin.sh --status": PRESET_STATUS,
    "lightxdm-autologin --status": PRESET_STATUS,
    "ls -d /etc/systemd/system/getty@tty1.service.d/": (0, "", ""),
}
# What every lane asks run_vm()'s guest around its two logins.
_LOGIN_REPLIES = {
    **_TTY1_REPLIES,
    "journalctl -b -q -t lightxdm -o cat | wc -l": (0, "1\n", ""),
    "journalctl -b -q -t lightxdm -o cat": (0, "", ""),
    ": > ~/.config/lightxdm/session-journal": (0, "", ""),
    "systemctl poweroff": (0, "", ""),
}


def _fix_guest(desktop, answers=None):
    """Return the stand-in guest of run_vm() with fix_checks() for desktop; answers replace single replies.

    Its attribute state holds what the state read prints, plus whether --fix recorded the display manager.
    """
    # vmtest.main() sets vmtest.TARGET only after this stand-in exists.
    launcher = ".wayland-session" if vmtest.DESKTOPS[desktop][0] == "wayland" else ".xinitrc"
    gnome = "1" if desktop == "gnome" else "0"
    state = {"launcher": "present", "pam": "2", "gnome": gnome, "dm": "not-found", "getty": "enabled",
             "sha256": "installed  -", "recorded": False}

    def break_setup(cmd, stdin):
        state["launcher"] = "absent"
        if vmtest.STRIP_LIGHTXDM in cmd:
            state.update(pam="0", gnome="0", sha256="stripped  -")
        if vmtest.STAND_IN_DM in cmd:
            state["dm"] = "enabled"
        return (0, "", "")

    def read_state(cmd, stdin):
        return (0, "".join(f"{key}={value}\n" for key, value in state.items() if f"echo {key}=" in cmd), "")

    def doctor(cmd, stdin):
        faults = (("Session launcher", state["launcher"] == "absent"), ("PAM keyring", state["pam"] == "0"),
                  ("Display managers", state["dm"] == "enabled"),
                  ("PAM GNOME session type", desktop == "gnome" and state["gnome"] == "0"))
        return _failed_doctor(desktop, *(name for name, found in faults if found))

    def fix(cmd, stdin):
        state.update(launcher="present", pam="2", gnome=gnome, dm="disabled", sha256="installed  -", recorded=True)
        return (0, "Session launcher: ok\nDoctor: PASS\n", "=> Home recovery complete.\n")

    guest = _LaneGuest({
        _as_user(f"--de {desktop}"): (0, "", ""),
        **_LOGIN_REPLIES,
        f"rm -f /home/tester/{launcher} && ": break_setup,
        "echo sha256=": read_state,
        _as_user("--doctor --json"): doctor,
        _as_user("--fix --dry-run"): (0, f"Fix plan for de={desktop} (dry run; no files changed):\n", ""),
        _as_user("--fix --non-interactive"): fix,
        f"cmp /home/tester/lightXDM/dotfiles/{launcher}-{desktop} /home/tester/{launcher} && "
        "grep -Fx lxdm.service /etc/lightxdm/disabled-display-managers":
            lambda cmd, stdin: (0, "lxdm.service\n", "") if state["launcher"] == "present" and state["recorded"]
            else (1, "", ""),
    }, answers)
    guest.state = state
    return guest


def _user_file_replies(path, state):
    """Answer the commands that seed and read ~/path; state["text"] holds the file."""
    def seed(cmd, stdin):
        state["text"] = stdin.decode()
        return (0, "", "")

    return {f"cat > ~/{path}'": seed, f"cat /home/tester/{path}": lambda cmd, stdin: (0, state["text"], "")}


def _shell_guest(shell, answers=None):
    """Return the stand-in guest of run_vm() for +zsh or +fish; answers replace single replies."""
    path = {"zsh": ".zprofile", "fish": ".config/fish/config.fish"}[shell]
    block = "# >>> lightXDM TTY1 auto-start >>>\nexec launcher\n# <<< lightXDM TTY1 auto-start <<<\n"
    state = {"shell": "/usr/bin/bash", "text": ""}

    def set_shell(cmd, stdin):
        state["shell"] = f"/usr/bin/{shell}"
        return (0, f"tester:x:1000:1000::/home/tester:{state['shell']}\n", "")

    def add_block(cmd, stdin):
        state["text"] += block
        return (0, "", "")

    def strip_block(cmd, stdin):
        state["text"] = state["text"].replace(block, "")
        return (0, "", "")

    # --doctor and --status answer from the login shell alone: the block has a check of its own.
    return _LaneGuest({
        f"test -x /usr/bin/{shell} && usermod -s /usr/bin/{shell} tester && getent passwd tester": set_shell,
        **_user_file_replies(path, state),
        _as_user("--de xfce --setup-shell auto"): add_block,
        _as_user("--de plasma --setup-shell auto"): add_block,
        _as_user("--setup-shell auto"): add_block,
        _as_user("--doctor"): lambda cmd, stdin: (
            0, f"Login shell auto-start: ok ({state['shell']} via ~/{path})\nDoctor: PASS\n", ""),
        _as_user("--status"): lambda cmd, stdin: (0, f"Login shell: {state['shell']} — managed (~/{path})\n", ""),
        "--setup-shell remove": strip_block,
        "uninstall.sh": strip_block,
        **_LOGIN_REPLIES,
    }, answers)


def _gpg_guest(desktop, answers=None):
    """Return the stand-in guest of run_vm() for desktop+gpg; answers replace single replies."""
    backend, pinentry = {"plasma": ("kwallet", "/usr/bin/pinentry-qt"),
                         "xfce": ("gnome", "/usr/bin/pinentry-gnome3")}[desktop]
    path = ".gnupg/gpg-agent.conf"
    options = f"--de {desktop} --setup-gpg auto --gpg-ssh --gpg-replace-pinentry"
    state = {"text": ""}

    def install(cmd, stdin):
        state["text"] = (f"# lightXDM replaced: {state['text']}# >>> lightXDM GPG setup >>>\npinentry-program {pinentry}\n"
                         "enable-ssh-support\n# <<< lightXDM GPG setup <<<\n")
        return (0, "", "")

    def restore(cmd, stdin):
        state["text"] = state["text"].partition("# >>> ")[0].removeprefix("# lightXDM replaced: ")
        return (0, "", "")

    return _LaneGuest({
        f"{pinentry} --version": (0, "pinentry (pinentry) 1.3.2\n", ""),
        **_user_file_replies(path, state),
        f"{options} --dry-run'": (
            0, f"GPG configuration ({backend}): would comment out 1 pinentry-program line(s) and add the managed block in "
               f"/home/tester/{path} ({pinentry}, SSH support)\n", ""),
        f"{options}'": install,
        "--setup-gpg remove": restore,
        **_LOGIN_REPLIES,
    }, answers)


def _custom_guest(mode, answers=None):
    """Return the stand-in guest of run_vm() for +custom or +uwsm; answers replace single replies.

    Its attribute state holds the text of the template and of the launcher, None while there is no such file.
    """
    # vmtest.main() sets vmtest.TARGET only after this stand-in exists.
    name, kind, launcher, entry, exec_line = {
        "custom": ("openbox", "x11", ".xinitrc", "/usr/share/xsessions/openbox.desktop", "exec /usr/bin/openbox-session"),
        "uwsm": ("labwc", "wayland", ".wayland-session", "/usr/share/wayland-sessions/labwc.desktop",
                 "exec uwsm start -- labwc"),
    }[mode]
    template_path = f"/home/tester/.config/lightxdm/{launcher}-{name}"
    launcher_path = f"/home/tester/{launcher}"
    choices_path = "/home/tester/.local/state/lightxdm/install-choices"
    state = {"template": None, "launcher": None}

    def files():
        return {template_path: state["template"], launcher_path: state["launcher"],
                choices_path: None if state["launcher"] is None else f"de={name}\nno_packages=1\n"}

    def checksums(cmd, stdin):
        lines = [f"sha256sum: {path}: No such file or directory\n" if text is None else
                 f"{hashlib.sha256(text.encode()).hexdigest()}  {path}\n"
                 for path, text in files().items() if path in cmd]
        return (0 if None not in files().values() else 1, "".join(lines), "")

    def read(cmd, stdin):
        text = files()[cmd.removeprefix("cat ")]
        return (1, "", "cat: No such file or directory\n") if text is None else (0, text, "")

    def edit(cmd, stdin):
        state["template"] = (state["template"] or "") + "# a line the user wrote\n"
        return checksums(cmd, stdin)

    def install(cmd, stdin):
        if state["template"] is None:
            state["template"] = f"#!/bin/bash\n# lightXDM source entry: {entry}\n\n{exec_line}\n"
            message = f"Created session template {template_path} from {entry}."
        elif "--uwsm" in cmd:
            return (1, "", f"=> --uwsm only shapes a new template, and {template_path} already exists; "
                           "rerun with --wayland instead of --uwsm to use it as it is\n")
        else:
            message = f"Using existing session template {template_path} (preserving customizations)."
        state["launcher"] = state["template"]
        return (0, "", f"=> {message}\n")

    guest = _LaneGuest({
        "--list-sessions'": (0, f"[x11] Xfce Session (/usr/share/xsessions/xfce.desktop) — ready\n"
                                f"[{kind}] {name} ({entry}) — ready\n", ""),
        "--list-sessions --json'": (0, json.dumps({"mode": "list-sessions", "sessions": [
            {"file": "/usr/share/xsessions/xfce.desktop", "ready": True, "suggested_id": "xfce-custom"},
            {"file": entry, "ready": True, "suggested_id": name}]}), ""),
        "--keyring gnome --dry-run'": (
            0, f"Session entry: {entry} (de={name}, mode={kind}, template=create {template_path})\n", ""),
        "--keyring gnome --non-interactive'": install,
        "echo '# a line the user wrote' >> ": edit,
        "sha256sum ": checksums,
        "cat /home/tester/": read,
        f"test ! -e {template_path}": lambda cmd, stdin: (0 if state["template"] is None else 1, "", ""),
        f"stat -c %a {launcher_path}": (0, "755\n", ""),
        f"cmp {template_path} {launcher_path}":
            lambda cmd, stdin: (0, "", "") if state["template"] == state["launcher"] else (1, "files differ\n", ""),
        "systemctl --user is-active graphical-session.target": (0, "active\n", ""),
        "journalctl -b _UID=": (0, "labwc: a line of the journal\n", ""),
        "systemctl poweroff": (0, "", ""),
        **_TTY1_REPLIES,
    }, answers)
    guest.state = state
    return guest


SHARED_FILES = {"/etc/pam.d/login": "login", "/etc/lightxdm/owner-uid": "1000", "/etc/lightxdm/pam-keyring": "gnome"}
SHARED_SUMS = "sha256sum " + " ".join(SHARED_FILES)


def _multiuser_guest(answers=None):
    """Return the stand-in guest of run_vm() for xfce+multiuser; answers replace single replies.

    Its attribute state holds what stands for the three shared files, and whether each account's install is in place.
    """
    state = {"shared": SHARED_FILES.copy(), "second": False, "owner": False}
    owner = "=> Machine login owner: UID 1000 (tester)."
    note = f"{owner} Shared login configuration is skipped for tester2 (UID 1001)."
    second = "su - tester2 -s /bin/bash -c 'bash /home/tester2/lightXDM/install.sh"

    def change(**changes):
        def reply(cmd, stdin):
            state.update(changes)
            return (0, "", "")
        return reply

    def uninstall_second(cmd, stdin):
        state["second"] = False
        return (0, "Home uninstall complete.\n",
                f"{owner} Skipping shared rollback for target UID 1001 (invoking UID 1001).\n")

    guest = _LaneGuest({
        _as_user("--de xfce"): change(owner=True),
        SHARED_SUMS: lambda cmd, stdin: (0, "".join(f"{hashlib.sha256(text.encode()).hexdigest()}  {path}\n"
                                                  for path, text in state["shared"].items()), ""),
        "useradd -m -s /bin/bash tester2 && chpasswd": (0, "", ""),
        "id -nG tester2": (0, "tester2\n", ""),
        "su - tester2 -s /bin/bash -c 'sudo -n true'": (1, "", "sudo: a password is required\n"),
        "su - tester -s /bin/bash -c 'sudo -n true'": (0, "", ""),
        "cp -a /home/tester/lightXDM /home/tester2/": (0, "", ""),
        f"{second} --no-packages --de xfce --non-interactive'": change(second=True),
        "test -f /home/tester2/.xinitrc && test -f /home/tester2/.local/state/lightxdm/install-choices":
            lambda cmd, stdin: (0 if state["second"] else 1, "", ""),
        f"{second} --pam-only --de xfce --non-interactive'": (
            1, "", f"{note} The requested login change requires the machine login owner.\n"),
        f"{second} --login-mode autologin --non-interactive'": (1, "", f"{note}\n"),
        "sudo bash uninstall.sh'": change(owner=False),
        "~/lightXDM/uninstall.sh'": uninstall_second,
        "test ! -e /home/tester2/.xinitrc && test ! -e /home/tester2/.local/state/lightxdm/install-choices":
            lambda cmd, stdin: (1 if state["second"] else 0, "", ""),
        "test ! -e /etc/lightxdm/owner-uid": lambda cmd, stdin: (1 if state["owner"] else 0, "", ""),
        "grep -cE 'pam_(gnome_keyring|kwallet5)[.]so' /etc/pam.d/login":
            lambda cmd, stdin: (0, "2\n", "") if state["owner"] else (1, "0\n", ""),
        "systemctl poweroff": (0, "", ""),
        **_TTY1_REPLIES,
    }, answers)
    guest.state = state
    return guest


def _lightdm_guest(answers=None, desktop="xfce"):
    """Return the stand-in guest of run_vm() for <desktop>+lightdm; answers replace single replies."""
    state = {"enabled": False, "recorded": False, "brought": False}
    # Only the install of an X11 desktop keeps the X server.
    kept = {"brought": False} if vmtest.DESKTOPS[desktop][0] == "x11" else {}

    def change(**changes):
        def reply(cmd, stdin):
            state.update(changes)
            return (0, "", "")
        return reply

    return _LaneGuest({
        "systemctl enable lightdm.service": change(enabled=True),
        "pacman -D --asdeps xorg-server": change(brought=True),
        "systemctl is-enabled lightdm.service":
            lambda cmd, stdin: (0, "enabled\n", "") if state["enabled"] else (1, "disabled\n", ""),
        _as_user(f"--de {desktop}"): change(enabled=False, recorded=True, **kept),
        "pacman -Rsp ":
            lambda cmd, stdin: (0, "lightdm-gtk-greeter\nlightdm\n" + "xorg-server\n" * state["brought"], ""),
        "sudo bash uninstall.sh'": change(enabled=True, recorded=False),
        "readlink -f /etc/systemd/system/display-manager.service": (0, "/etc/systemd/system/lightdm.service\n", ""),
        "grep -Fxq lightdm.service /etc/lightxdm/disabled-display-managers":
            lambda cmd, stdin: (0 if state["recorded"] else 1, "", ""),
        "test ! -e /etc/lightxdm/disabled-display-managers":
            lambda cmd, stdin: (1 if state["recorded"] else 0, "", ""),
        **_LOGIN_REPLIES,
    }, answers)


def _package_guest(desktop, answers=None):
    """Return the stand-in guest of run_vm() for +package. Answers replace single replies.

    Its state holds the PAM lines in place, whether the package is installed and whether a .pacnew merge is new.
    """
    gnome = desktop == "gnome"
    in_place = {"keyring_lines": "2", "gnome_blocks": "1" if gnome else "0"}
    state = {"installed": False, "older": False, "merged": False, **in_place}
    launcher = ".wayland-session" if vmtest.DESKTOPS[desktop][0] == "wayland" else ".xinitrc"
    session, choices = f"/home/tester/{launcher}", "/home/tester/.local/state/lightxdm/install-choices"
    template = f"/usr/share/lightxdm/dotfiles/{launcher}"

    def change(**changes):
        def reply(cmd, stdin):
            state.update(changes)
            return (0, "", "")
        return reply

    def install_package(cmd, stdin):
        if not state["installed"]:
            state["installed"] = True
            return (0, "==> If lightXDM is not set up on this computer yet, run as your regular user: lightxdm-install\n", "")
        out = ":: Running post-transaction hooks...\n(2/2) Checking the login files of lightXDM...\n"
        if state["older"]:
            state["older"] = False
            out += "lightXDM: renewed the login files of tester.\n"
        return (0, out, "")

    def update(cmd, stdin):
        if state["merged"]:
            state.update(in_place, merged=False)
            return (0, f"Updating with the saved choices: --de {desktop}\n"
                       "lightXDM's keyring lines are missing from /etc/pam.d/login\n", "")
        if state["keyring_lines"] == "0":
            return (0, f"/etc/pam.d/login, which has your own edits; pass --pam-only --de {desktop},\n" + (
                "GNOME session-type block is not in /etc/pam.d/login; pass --pam-only --de gnome --no-keyring\n"
                if gnome else ""), "")
        return (0, f"~/{launcher} has your own edits, so --update leaves it alone\n"
                   "Run sudo systemctl disable lxdm.service to disable it.\n", "")

    return _LaneGuest({
        "cat > /root/lightxdm.pkg.tar.zst": lambda cmd, stdin: (0 if stdin == b"fake-lightxdm-pkg" else 1, "", ""),
        "pacman -U --noconfirm /root/lightxdm.pkg.tar.zst": install_package,
        "'lightxdm-install --de ": (0, "installed\n", ""),
        f"stat -c %a {session}": (0, "755\n", ""),
        "# The package keeps a record of the starts": change(older=True),
        "cmp -s /home/tester/.bash_profile ": lambda cmd, stdin: (int(state["older"]), "", ""),
        "echo '# a line an older util-linux shipped'": change(merged=True),
        "pacman -Q util-linux | cut -d' ' -f2": (0, "2.40.2-1\n", ""),
        "cat > /root/util-linux.pkg.tar.zst": lambda cmd, stdin: (0 if stdin == b"fake-util-linux-pkg" else 1, "", ""),
        "cp /etc/pam.d/login /etc/pam.d/login.pacnew": (0, "login.pacnew is waiting; run lightxdm-update\n", ""),
        "pacman -U --noconfirm /root/util-linux.pkg.tar.zst": (
            0, ":: Running post-transaction hooks...\n(1/1) Note (lightXDM)...\n", ""),
        **_LOGIN_REPLIES,
        "# a line the user wrote": (0, "deadbeef  -\n", ""),
        f"sha256sum < {session}": (0, "deadbeef  -\n", ""),
        f"sha256sum < {choices}": (0, "c0ffee  -\n", ""),
        "'lightxdm-update'": update,
        f"cmp -s {session}.lightxdm-new {template}-{desktop}": (0, "", ""),
        "systemctl is-enabled lxdm.service": (0, "enabled\n", ""),
        "systemctl disable lxdm.service": (0, "", ""),
        "sed -i -E": change(keyring_lines="0", gnome_blocks="0"),
        "grep -cE ": lambda cmd, stdin: (1 if state["keyring_lines"] == "0" else 0, f"{state['keyring_lines']}\n", ""),
        "grep -c 'lightXDM: GNOME on TTY1'": lambda cmd, stdin: (
            1 if state["gnome_blocks"] == "0" else 0, f"{state['gnome_blocks']}\n", ""),
        f"'lightxdm-install --pam-only --de {desktop}'": change(**in_place),
        "test -s /etc/lightxdm/pam-login-base": (0, "", ""),
        "'sudo lightxdm-uninstall'": change(keyring_lines="0", gnome_blocks="0"),
        f"test ! -e {choices}": (0, "", ""),
        f"test ! -e {session}.lightxdm-new": (0, "", ""),
        "test ! -e /etc/lightxdm/pam-login-base": (0, "", ""),
        "pacman -R --noconfirm lightxdm": (
            0, "To remove lightXDM completely, run sudo lightxdm-uninstall first.\n", ""),
        "test ! -e /usr/share/lightxdm": (0, "", ""),
    }, answers)


def _package_only_check_names(session, gnome):
    """Names of the checks vmtest.main runs only in its MODE == "package" branches."""
    names = [
        "package copied into the VM",
        "pacman -U installs lightxdm and prints the post_install note",
        f"lightxdm-install made ~/{session} executable from the packaged template",
        "reinstalling lightxdm ends with the quiet login files hook",
        "reinstalling lightxdm renews an older ~/.bash_profile and names tester last",
        "util-linux package copied into the VM",
        "reinstalling util-linux runs the lightXDM hook, quiet without login.pacnew",
        "with /etc/pam.d/login.pacnew waiting, the hook reminds to run lightxdm-update",
        f"edited ~/{session} by hand and enabled a display manager again",
        f"lightxdm-update leaves the edited ~/{session} alone and puts the template beside it",
        "lightxdm-update leaves the re-enabled display manager enabled and names the command",
        "removed the stand-in display manager before the next login",
        "removing lightXDM's lines by hand leaves /etc/pam.d/login as util-linux ships it",
        "a simulated .pacnew merge left /etc/pam.d/login as util-linux ships it",
        "lightxdm-update reruns the saved choices",
        "lightxdm-update reports the keyring lines the merge removed",
        "lightxdm-update added the keyring lines back",
        "lightxdm-update recorded the version the .pacnew merge brought",
        "removing lightXDM's lines after the merge leaves the merged version",
        "lightxdm-install --pam-only puts lightXDM's PAM lines back and changes nothing else",
        "sudo lightxdm-uninstall exits 0",
        "lightxdm-uninstall left no keyring line in /etc/pam.d/login",
        "lightxdm-uninstall removed the saved install choices",
        f"lightxdm-uninstall removed ~/{session}.lightxdm-new",
        "lightxdm-uninstall removed the merge record and left /etc/pam.d/login as util-linux ships it",
        "pacman -R removes lightxdm and prints the pre_remove note",
        "pacman -R left no lightxdm files",
    ]
    for attempt in ("hand-edit", "hand-edit-after-merge"):
        names.append(f"{attempt}: lightxdm-update leaves out the keyring lines removed by hand and names --pam-only")
        if gnome:
            names.append(f"{attempt}: lightxdm-update leaves out the GNOME block removed by hand and names --pam-only")
    if gnome:
        names.append("lightxdm-update put the GNOME block back after the .pacnew merge")
    return names


class ImportHygieneTests(unittest.TestCase):
    def test_import_has_no_side_effects_when_argv_has_no_test_args(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            env = {**os.environ, "PYTHONDONTWRITEBYTECODE": "1"}
            proc = subprocess.run(
                [
                    sys.executable,
                    "-B",
                    "-c",
                    (
                        "import sys; "
                        f"sys.path.insert(0, {QEMU_DIR!r}); "
                        "sys.argv = ['vmtest.py']; "
                        "import vmtest; "
                        "assert vmtest.DESKTOP is None and vmtest.results == []"
                    ),
                ],
                cwd=tmpdir,
                env=env,
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(proc.stdout, "")
            self.assertEqual(proc.stderr, "")
            self.assertEqual(os.listdir(tmpdir), [])

    def test_no_pycache_created_in_tests_tree(self):
        for root, dirs, files in os.walk(TESTS_DIR):
            self.assertNotIn("__pycache__", dirs, f"unexpected __pycache__ in {root}")
            for name in files:
                self.assertFalse(name.endswith(".pyc"), f"unexpected bytecode file {name} in {root}")


class SpecAndArgParsingTests(unittest.TestCase):
    def test_parse_spec_plain_desktops(self):
        for desktop in vmtest.DESKTOPS:
            with self.subTest(desktop=desktop):
                self.assertEqual(vmtest.parse_spec(desktop), (None, desktop, ""))

    def test_parse_spec_upgrade_and_modes(self):
        self.assertEqual(vmtest.parse_spec("xfce:plasma"), ("xfce", "plasma", ""))
        for mode in ("autologin", "loginmode", "lightdm", "relogin", "recovery", "fix", "zsh", "fish", "gpg", "custom",
                     "uwsm", "multiuser", "package"):
            with self.subTest(mode=mode):
                self.assertEqual(vmtest.parse_spec(f"plasma+{mode}"), (None, "plasma", mode))
                self.assertEqual(vmtest.parse_spec(f"xfce:plasma+{mode}"), ("xfce", "plasma", mode))

    def test_parse_spec_rejects_invalid_inputs(self):
        invalid = [
            "",
            None,
            123,
            "unknown",
            "unknown:plasma",
            "plasma:unknown",
            ":plasma",
            "plasma:",
            "plasma:xfce:i3",
            "plasma+",
            "plasma+bogus",
            "+autologin",
            "xfce+autologin+package",
            " plasma",
        ]
        for spec in invalid:
            with self.subTest(spec=spec):
                with self.assertRaises(ValueError):
                    vmtest.parse_spec(spec)

    def test_parse_args_valid_explicit_and_sys_argv(self):
        parsed = vmtest.parse_args(["xfce:plasma+package", "/repo", "/vm", "2231"])
        self.assertEqual(parsed.desktop, "xfce:plasma+package")
        self.assertEqual(parsed.repo, "/repo")
        self.assertEqual(parsed.vm_dir, "/vm")
        self.assertEqual(parsed.port, 2231)
        self.assertEqual((parsed.from_de, parsed.target, parsed.mode), ("xfce", "plasma", "package"))

        with mock.patch.object(sys, "argv", ["vmtest.py", "gnome+relogin", "/r", "/v", "65535"]):
            from_sys = vmtest.parse_args()
        self.assertEqual(from_sys.target, "gnome")
        self.assertEqual(from_sys.mode, "relogin")
        self.assertEqual(from_sys.port, 65535)

    def test_parse_args_rejects_bad_arity_paths_and_ports(self):
        bad_argvs = [
            [],
            ["plasma"],
            ["plasma", "/repo", "/vm"],
            ["plasma", "/repo", "/vm", "2231", "extra"],
            ["bogus", "/repo", "/vm", "2231"],
            ["plasma+nope", "/repo", "/vm", "2231"],
            ["plasma", "", "/vm", "2231"],
            ["plasma", "/repo", "", "2231"],
            ["plasma", "/repo", "/vm", "0"],
            ["plasma", "/repo", "/vm", "-22"],
            ["plasma", "/repo", "/vm", "65536"],
            ["plasma", "/repo", "/vm", "not-a-port"],
            ["plasma", "/repo", "/vm", "22_31"],
            ["plasma", "/repo", "/vm", ""],
            ["plasma", "/repo", "/vm", True],
        ]
        for argv in bad_argvs:
            with self.subTest(argv=argv):
                with self.assertRaises(ValueError):
                    vmtest.parse_args(argv)

    def test_configure_initializes_globals_paths_and_installer(self):
        args_pkg = vmtest.parse_args(["xfce:plasma+package", "/tmp/repo", "/tmp/vm", "2231"])
        vmtest.configure(args_pkg)
        self.assertEqual(vmtest.DESKTOP, "xfce:plasma+package")
        self.assertEqual(vmtest.FROM, "xfce")
        self.assertEqual(vmtest.TARGET, "plasma")
        self.assertEqual(vmtest.MODE, "package")
        self.assertEqual(vmtest.RUN, os.path.join("/tmp/vm", "run-xfce-plasma-package"))
        self.assertEqual(vmtest.RESULT, os.path.join(vmtest.RUN, "result"))
        self.assertEqual(vmtest.QMP_SOCK, os.path.join(vmtest.RUN, "qmp.sock"))
        self.assertEqual(vmtest.KNOWN_HOSTS, os.path.join(vmtest.RUN, "known_hosts"))
        self.assertEqual(vmtest.SESSION_TYPE, "wayland")
        self.assertEqual(vmtest.PROCS, ["kwin_wayland", "plasmashell"])
        self.assertEqual(vmtest.KEYRING, "kwallet")
        self.assertEqual(vmtest.INSTALLER, "lightxdm-install")
        self.assertEqual(vmtest.PACKAGE, os.path.join("/tmp/vm", "lightxdm.pkg.tar.zst"))
        self.assertEqual(vmtest.results, [])

        args_tree = vmtest.parse_args(["xfce+autologin", "/tmp/repo", "/tmp/vm", "2232"])
        vmtest.configure(args_tree)
        self.assertEqual(vmtest.RUN, os.path.join("/tmp/vm", "run-xfce-autologin"))
        self.assertEqual(vmtest.SESSION_TYPE, "x11")
        self.assertEqual(vmtest.KEYRING, "gnome")
        self.assertEqual(vmtest.INSTALLER, f"bash /home/{vmtest.USER}/lightXDM/install.sh")

    def test_custom_session_lane_takes_the_session_from_the_mode(self):
        for spec, session in (("plasma+custom", ("openbox", "x11", ["openbox"], "gnome")),
                              ("xfce+uwsm", ("labwc", "wayland", ["labwc"], "gnome"))):
            vmtest.configure(vmtest.parse_args([spec, "/tmp/repo", "/tmp/vm", "2232"]))
            self.assertEqual((vmtest.TARGET, vmtest.SESSION_TYPE, vmtest.PROCS, vmtest.KEYRING), session)


class RegistryParityTests(unittest.TestCase):
    def _parse_qemu_arch_case(self, func_name):
        with open(os.path.join(REPO_ROOT, "tests", "qemu-arch.sh"), encoding="utf-8") as f:
            content = f.read()
        match = re.search(rf"{func_name}\(\)\s*\{{.*?case\s+\"\$1\"\s+in\s+(.*?)\)\s*return 0 ;;", content, re.S)
        self.assertIsNotNone(match, f"Could not find {func_name}() in tests/qemu-arch.sh")
        return {item.strip() for item in match.group(1).split("|")}

    def test_desktops_and_modes_match_qemu_arch_sh(self):
        sh_desktops = self._parse_qemu_arch_case("is_desktop")
        sh_modes = self._parse_qemu_arch_case("is_mode")
        self.assertEqual(len(sh_desktops), 9)
        self.assertEqual(len(sh_modes), 13)
        self.assertEqual(set(vmtest.DESKTOPS.keys()), sh_desktops)
        self.assertEqual({m for m in vmtest.VALID_MODES if m}, sh_modes)

        for desktop, (session_type, procs, keyring) in vmtest.DESKTOPS.items():
            with self.subTest(desktop=desktop):
                self.assertIn(session_type, ("wayland", "x11"))
                self.assertTrue(procs and all(isinstance(p, str) and p for p in procs))
                self.assertIn(keyring, ("kwallet", "gnome"))

    def test_su_calls_name_bash_for_any_login_shell(self):
        with open(vmtest.__file__, encoding="utf-8") as f:
            text = f.read()
        self.assertEqual(re.findall(r"su - (?!\{\w+\} -s /bin/bash -c ).{0,30}", text), [])

    def test_keyring_collection(self):
        vmtest.configure(vmtest.parse_args(["plasma", "/r", "/v", "2231"]))
        self.assertEqual(vmtest.keyring_collection(), "kdewallet")
        for de in vmtest.DESKTOPS:
            if de == "plasma":
                continue
            with self.subTest(de=de):
                vmtest.configure(vmtest.parse_args([de, "/r", "/v", "2231"]))
                self.assertEqual(vmtest.keyring_collection(), "login")


class QmpTests(unittest.TestCase):
    def test_handshake_event_skipping_and_type_key_mappings(self):
        incoming = [
            json.dumps({"QMP": {"version": {"qemu": {"major": 9}}}}),
            json.dumps({"event": "NIC_RX_FILTER_CHANGED"}),
            json.dumps({"return": {}}),
            json.dumps({"event": "VSERPORT_CHANGE"}),
            json.dumps({"return": {}}),
            json.dumps({"error": {"class": "GenericError", "desc": "bad"}}),
        ]
        # Add enough return replies for type("a-b\nc d/1") -> 9 characters
        incoming.extend(json.dumps({"return": {}}) for _ in range(9))
        fake_sock, raw_out = _make_fake_qmp_socket(incoming)

        with mock.patch("vmtest.socket.socket", return_value=fake_sock) as sock_ctor, \
                mock.patch("vmtest.os.path.exists", side_effect=[False, True]), \
                mock.patch("vmtest.time.sleep") as sleep_mock:
            qmp = vmtest.Qmp("/tmp/fake-qmp.sock")
            reply_ok = qmp.cmd("query-status")
            reply_err = qmp.cmd("unknown-cmd")
            qmp.type("a-b\nc d/1")

        sock_ctor.assert_called_once_with(vmtest.socket.AF_UNIX)
        fake_sock.settimeout.assert_called_once_with(60)
        fake_sock.connect.assert_called_once_with("/tmp/fake-qmp.sock")
        self.assertEqual(reply_ok, {"return": {}})
        self.assertEqual(reply_err, {"error": {"class": "GenericError", "desc": "bad"}})

        sent = [json.loads(line) for line in raw_out.getvalue().decode().splitlines()]
        self.assertEqual(sent[0], {"execute": "qmp_capabilities", "arguments": {}})
        self.assertEqual(sent[1], {"execute": "query-status", "arguments": {}})
        self.assertEqual(sent[2], {"execute": "unknown-cmd", "arguments": {}})
        qcodes = [msg["arguments"]["keys"][0]["data"] for msg in sent[3:]]
        self.assertEqual(qcodes, ["a", "minus", "b", "ret", "c", "spc", "d", "slash", "1"])
        self.assertEqual(sleep_mock.call_args_list, [mock.call(0.2)] + [mock.call(0.08)] * 9)

    def test_rejected_input_and_screenshot_report_the_command_and_error(self):
        fake_sock, _ = _make_fake_qmp_socket([
            '{"QMP": {}}',
            '{"return": {}}',
            '{"error": {"class": "GenericError", "desc": "keyboard unavailable"}}',
            '{"error": {"class": "GenericError", "desc": "could not write image"}}',
        ])
        with mock.patch("vmtest.socket.socket", return_value=fake_sock), \
                mock.patch("vmtest.os.path.exists", return_value=True):
            qmp = vmtest.Qmp("/tmp/fake-qmp.sock")
            with self.assertRaisesRegex(RuntimeError, "send-key.*keyboard unavailable"):
                qmp.type("x")
            with self.assertRaisesRegex(RuntimeError, "screendump.*could not write image"):
                qmp.checked_cmd("screendump", filename="login1.png", format="png")


class HelpersAndMainBoundaryTests(unittest.TestCase):
    def setUp(self):
        self.tmpdir = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmpdir.cleanup)
        self.vm_dir = os.path.join(self.tmpdir.name, "vm")
        self.repo_dir = os.path.join(self.tmpdir.name, "repo")
        os.makedirs(self.vm_dir, exist_ok=True)
        os.makedirs(self.repo_dir, exist_ok=True)
        vmtest.configure(vmtest.parse_args(["xfce", self.repo_dir, self.vm_dir, "2231"]))
        os.makedirs(vmtest.RUN, exist_ok=True)
        self.port = "2231"
        self.port_probe = _stub_host_ports(self)

    def test_pin_host_key_strips_comment_and_pins_port(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKey root@archvm\n")
        vmtest.pin_host_key()
        with open(vmtest.KNOWN_HOSTS, encoding="utf-8") as f:
            self.assertEqual(f.read(), "[127.0.0.1]:2231 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKey\n")

    def test_check_formats_pass_and_fail_and_persists_logs(self):
        vmtest.check("booted", True, "ignored detail")
        vmtest.check("session failed", False, "timeout")
        vmtest.check("plain fail", False)

        expected = [
            "PASS: xfce: booted",
            "FAIL: xfce: session failed (timeout)",
            "FAIL: xfce: plain fail",
        ]
        self.assertEqual(vmtest.results, expected)
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read(), "\n".join(expected) + "\n")
        with open(os.path.join(vmtest.RUN, "driver.log"), encoding="utf-8") as f:
            log_text = f.read()
        for line in expected:
            self.assertIn(line, log_text)

    def test_ssh_passes_pinned_options_and_decodes_invalid_utf8(self):
        fake_proc = SimpleNamespace(returncode=0, stdout=b"ok-\xff\n", stderr=b"warn-\xfe")
        with mock.patch("vmtest.subprocess.run", return_value=fake_proc) as run_mock:
            rc, out, err = vmtest.ssh("echo hi", timeout=42, stdin=b"payload")

        self.assertEqual(rc, 0)
        self.assertEqual(out, "ok-\ufffd\n")
        self.assertEqual(err, "warn-\ufffd")
        cmd = run_mock.call_args[0][0]
        self.assertEqual(cmd[0], "ssh")
        self.assertEqual(cmd[1:3], ["-F", "/dev/null"])
        self.assertIn("IdentitiesOnly=yes", cmd)
        self.assertIn(os.path.join(self.vm_dir, "id_vm"), cmd)
        self.assertIn("2231", cmd)
        # ssh takes the first value it gets for an option, its keywords ignore case and -o may carry the value
        # attached: an earlier StrictHostKeyChecking=no or UserKnownHostsFile would win, so pin the only value.
        self.assertEqual([a for a in cmd if "stricthostkeychecking" in a.lower()], ["StrictHostKeyChecking=yes"])
        self.assertEqual([a for a in cmd if "userknownhostsfile" in a.lower()],
                         [f'UserKnownHostsFile="{vmtest.KNOWN_HOSTS}"'])
        self.assertEqual(run_mock.call_args.kwargs["timeout"], 42)
        self.assertEqual(run_mock.call_args.kwargs["input"], b"payload")

    def test_wait_ssh_retries_timeout_and_expires(self):
        with mock.patch(
            "vmtest.ssh",
            side_effect=[subprocess.TimeoutExpired("ssh", 15), (255, "", ""), (0, "", "")],
        ) as ssh_mock, _stub_clock() as clock:
            self.assertTrue(vmtest.wait_ssh(limit=30))
        self.assertEqual(ssh_mock.call_count, 3)
        self.assertEqual(clock.now, 6)

        with mock.patch("vmtest.ssh", return_value=(255, "", "")) as ssh_mock, _stub_clock() as clock:
            self.assertFalse(vmtest.wait_ssh(limit=1))
        ssh_mock.assert_called_once_with("true", timeout=1)
        self.assertEqual(clock.now, 1)

    def test_launcher_stdout_returns_stripped_combined_output(self):
        with mock.patch("vmtest.ssh", return_value=(0, "/dev/tty1\n", "")) as ssh_mock:
            self.assertEqual(vmtest.launcher_stdout(), "/dev/tty1")
        ssh_mock.assert_called_once_with(
            f"pid=$(pgrep -o -u {vmtest.USER} -t tty1) && readlink /proc/$pid/fd/1"
        )

    def test_main_cli_error_returns_nonzero_without_creating_run_dir(self):
        stderr = io.StringIO()
        with redirect_stderr(stderr):
            rc = vmtest.main(["invalid-de", self.repo_dir, self.vm_dir, "2231"])
        self.assertNotEqual(rc, 0)
        self.assertIn("Unknown target desktop", stderr.getvalue())
        self.assertFalse(os.path.exists(os.path.join(self.vm_dir, "run-invalid-de")))

        proc = subprocess.run(
            [sys.executable, "-B", os.path.join(QEMU_DIR, "vmtest.py"), "xfce", self.repo_dir, self.vm_dir, "0"],
            env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"},
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("SSH port out of range", proc.stderr)

    def test_main_rejects_the_checkout_as_vm_dir_before_writing(self):
        repo_link = os.path.join(self.tmpdir.name, "repo-link")
        os.symlink(self.repo_dir, repo_link)
        for repo, vm_dir in ((self.repo_dir, self.repo_dir), (self.repo_dir, repo_link), (repo_link, self.repo_dir)):
            with self.subTest(repo=repo, vm_dir=vm_dir), redirect_stderr(io.StringIO()) as err:
                self.assertEqual(vmtest.main(["xfce", repo, vm_dir, self.port]), 1)
                self.assertIn("vm-dir must differ from the checkout root", err.getvalue())
                self.assertEqual(os.listdir(self.repo_dir), [])

    def test_main_exception_writes_done_and_kills_unresponsive_qemu(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        fake_proc = mock.MagicMock(**{"poll.return_value": None})
        fake_proc.wait.side_effect = [subprocess.TimeoutExpired("qemu", 60), -signal.SIGKILL]

        with mock.patch("vmtest.boot", return_value=fake_proc), \
                mock.patch("vmtest.Qmp", side_effect=OSError("qmp connect failed")), \
                mock.patch("vmtest.ssh") as ssh_mock:
            rc = vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])

        self.assertEqual(rc, 0)
        ssh_mock.assert_not_called()
        fake_proc.terminate.assert_called_once_with()
        self.assertEqual(fake_proc.wait.call_args_list, [mock.call(timeout=60), mock.call()])
        fake_proc.kill.assert_called_once_with()
        with open(vmtest.RESULT, encoding="utf-8") as f:
            lines = f.read().splitlines()
        self.assertEqual(lines[0], "FAIL: xfce: driver ran without errors (OSError('qmp connect failed'))")
        self.assertEqual(lines[-1], "DONE pass=0 fail=1")

    def test_main_reports_a_qemu_that_exited_early_and_powers_nothing_off(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        hostfwd_error = ("qemu-system-x86_64: -netdev user,id=n0,hostfwd=tcp:127.0.0.1:2231-:22: "
                         "Could not set up host forwarding rule 'tcp:127.0.0.1:2231-:22'")
        # boot() writes qemu.log; without a readable one (the first case) the DONE line is still written.
        for qemu_log, detail in ((None, repr(FileNotFoundError(2, os.strerror(2)))),
                                 (hostfwd_error + "\n", hostfwd_error)):
            with self.subTest(qemu_log=qemu_log):
                exited_proc = mock.MagicMock(**{"poll.return_value": 1})

                def boot_and_exit(_port_lock):
                    if qemu_log is not None:
                        with open(os.path.join(vmtest.RUN, "qemu.log"), "w", encoding="utf-8") as f:
                            f.write(qemu_log)
                    return exited_proc

                with mock.patch("vmtest.boot", side_effect=boot_and_exit), \
                        mock.patch("vmtest.Qmp", side_effect=ConnectionRefusedError(111, "Connection refused")), \
                        mock.patch("vmtest.ssh") as ssh_mock:
                    rc = vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])

                self.assertEqual(rc, 0)
                ssh_mock.assert_not_called()
                exited_proc.wait.assert_not_called()
                exited_proc.kill.assert_not_called()
                with open(vmtest.RESULT, encoding="utf-8") as f:
                    self.assertEqual(f.read().splitlines(), [
                        "FAIL: xfce: driver ran without errors (ConnectionRefusedError(111, 'Connection refused'))",
                        f"FAIL: xfce: QEMU ran until the shutdown ({detail})",
                        "DONE pass=0 fail=2",
                    ])

    def test_main_sends_no_command_when_qemu_exited_and_another_vm_answers(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        with mock.patch("vmtest.boot", return_value=mock.Mock(**{"poll.return_value": 1})), mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=True), mock.patch("vmtest.copy_working_tree") as copy_mock, \
                mock.patch("vmtest.ssh") as ssh_mock:
            vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])
        self.assertEqual(vmtest.results[0], "FAIL: xfce: VM boots and answers SSH")
        copy_mock.assert_not_called()
        ssh_mock.assert_not_called()

    def test_main_writes_done_when_qemu_cannot_start(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        with mock.patch("vmtest.boot", side_effect=OSError("no qemu")):
            vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines(), [
                "FAIL: xfce: driver ran without errors (OSError('no qemu'))", "DONE pass=0 fail=1"])

    def test_main_stops_before_touching_a_vm_kept_on_its_port(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        kept_files = {name: f"the kept VM's {name}\n"
                      for name in ("qmp.sock", "qemu.log", "serial.log", "driver.log", "install.log", "login1.png",
                                   "known_hosts")}
        for name, text in kept_files.items():
            with open(os.path.join(vmtest.RUN, name), "w", encoding="utf-8") as f:
                f.write(text)
        self.port_probe.bind.side_effect = OSError(errno.EADDRINUSE, "Address already in use")
        with mock.patch("vmtest.boot", side_effect=AssertionError("boot() ran on a port in use")), \
                mock.patch("vmtest.ssh") as ssh_mock:
            rc = vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])

        self.assertEqual(rc, 0)
        ssh_mock.assert_not_called()
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines(), [
                f"FAIL: xfce: port {self.port} is in use (a VM kept with LIGHTXDM_VM_KEEP=1?)",
                "DONE pass=0 fail=1",
            ])
        for name, text in kept_files.items():
            with open(os.path.join(vmtest.RUN, name), encoding="utf-8") as f:
                self.assertEqual(f.read(), text, name)

    def test_main_stops_before_touching_a_vm_kept_for_its_spec_on_another_port(self):
        # The run gets a free port but shares run-xfce with the kept VM, whose QEMU takes the connect on qmp.sock,
        # or (queued=1) has its one-client QMP queue full: the alarm fails a probe that waits in that queue.
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        kept_files = {name: f"the kept VM's {name}\n"
                      for name in ("qemu.log", "serial.log", "driver.log", "install.log", "login1.png", "known_hosts")}
        for name, text in kept_files.items():
            with open(os.path.join(vmtest.RUN, name), "w", encoding="utf-8") as f:
                f.write(text)

        def waited(_signum, _frame):
            raise AssertionError("main waited in the kept VM's full QMP queue")

        old_alarm = signal.signal(signal.SIGALRM, waited)
        self.addCleanup(signal.signal, signal.SIGALRM, old_alarm)
        for queued in (0, 1):  # listen(0) queues one connection, so one waiting client fills the queue
            with self.subTest(queued=queued), socket.socket(socket.AF_UNIX) as kept_qmp, \
                    socket.socket(socket.AF_UNIX) as waiting:
                kept_qmp.bind(vmtest.QMP_SOCK)
                kept_qmp.listen(0)
                if queued:
                    waiting.connect(vmtest.QMP_SOCK)
                signal.alarm(10)
                try:
                    with mock.patch("vmtest.boot", side_effect=AssertionError("boot() ran beside a running VM")), \
                            mock.patch("vmtest.ssh") as ssh_mock:
                        rc = vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])
                finally:
                    signal.alarm(0)
                    os.remove(vmtest.QMP_SOCK)
                self.assertEqual(rc, 0)
                ssh_mock.assert_not_called()
                with open(vmtest.RESULT, encoding="utf-8") as f:
                    self.assertEqual(f.read().splitlines(), [
                        "FAIL: xfce: run-xfce belongs to a running VM (kept with LIGHTXDM_VM_KEEP=1?)",
                        "DONE pass=0 fail=1",
                    ])
                for name, text in kept_files.items():
                    with open(os.path.join(vmtest.RUN, name), encoding="utf-8") as f:
                        self.assertEqual(f.read(), text, name)

    def test_main_runs_on_a_port_an_earlier_vm_left_in_time_wait(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        with mock.patch("vmtest.boot", return_value=mock.MagicMock(**{"poll.return_value": None})), \
                mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=False), \
                mock.patch("vmtest.ssh"):
            vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])

        self.assertEqual(self.port_probe.method_calls[:2], [
            mock.call.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1),
            mock.call.bind(("127.0.0.1", int(self.port))),
        ])
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines(), ["FAIL: xfce: VM boots and answers SSH", "DONE pass=0 fail=1"])

    def test_auto_ports_stay_reserved_while_other_guests_boot(self):
        other_dir = os.path.join(self.tmpdir.name, "other-vm")
        os.mkdir(other_dir)
        for vm_dir in (self.vm_dir, other_dir):
            with open(os.path.join(vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
                f.write("ssh-ed25519 SAMEKEY\n")

        def bind(address):
            if address == ("127.0.0.1", 2231):  # a listener outside the harness
                raise OSError(errno.EADDRINUSE, "Address already in use")

        self.port_probe.bind.side_effect = bind
        proc = mock.Mock(**{"poll.return_value": None})

        def boot_with_peers(port_lock):
            lock_dir = os.path.dirname(port_lock.name)
            self.assertEqual(os.path.dirname(lock_dir), self.tmpdir.name)
            self.assertEqual(os.stat(lock_dir).st_mode & 0o777, 0o700)
            # No guest has bound the selected port yet. Start a sibling spec, then an independent wrapper's guest.
            for directory in (self.vm_dir, other_dir):
                with mock.patch("vmtest.boot", return_value=proc):
                    peer = multiprocessing.get_context("fork").Process(
                        target=vmtest.main, args=(["plasma+recovery", self.repo_dir, directory, "auto"],))
                    peer.start()
                    peer.join(timeout=5)
                    if peer.is_alive():
                        peer.kill()
                        peer.join()
                    self.assertEqual(peer.exitcode, 0)
            return proc

        with mock.patch("vmtest.boot", side_effect=boot_with_peers), mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=True), mock.patch("vmtest.recovery_checks"), \
                mock.patch("vmtest.copy_working_tree", return_value=(True, "")), \
                mock.patch("vmtest.ssh", return_value=(0, f"enabled for {vmtest.USER}", "")), \
                mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": "0"}):
            self.assertEqual(vmtest.main(["xfce+recovery", self.repo_dir, self.vm_dir, "auto"]), 0)

        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertRegex(f.read(), r"DONE pass=[1-9]\d* fail=0\n$")
        self.assertNotEqual(vmtest.PORT, 2231)
        for directory in (self.vm_dir, other_dir):
            run = os.path.join(directory, "run-plasma-recovery")
            with open(os.path.join(run, "result"), encoding="utf-8") as f:
                self.assertRegex(f.read(), r"DONE pass=[1-9]\d* fail=0\n$")
            with open(os.path.join(run, "known_hosts"), encoding="utf-8") as f:
                address, key = f.read().strip().split(" ", 1)
                self.assertNotIn(address, ("[127.0.0.1]:2231", f"[127.0.0.1]:{vmtest.PORT}"))
                self.assertEqual(key, "ssh-ed25519 SAMEKEY")
        with vmtest.reserve_port(vmtest.PORT) as (released, _lock):
            self.assertEqual(released, vmtest.PORT)

    def test_main_runs_beside_the_stale_qmp_sock_an_earlier_vm_left(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        with socket.socket(socket.AF_UNIX) as earlier_qmp:
            earlier_qmp.bind(vmtest.QMP_SOCK)  # closed without unlinking: the socket refuses every connect

        with mock.patch("vmtest.boot", return_value=mock.MagicMock(**{"poll.return_value": None})), \
                mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=False), \
                mock.patch("vmtest.ssh"):
            vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])

        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines(), ["FAIL: xfce: VM boots and answers SSH", "DONE pass=0 fail=1"])

    def test_main_copies_no_vm_dir_inside_the_checkout(self):
        # git lists the files of a VM dir inside the checkout that it does not ignore; the VM dir or the checkout
        # may be named through a symlink, and a sibling whose name starts like it is still copied. git also lists a
        # deleted file, and a VM dir that is a submodule by its bare name.
        vm_inside = os.path.join(self.repo_dir, "vm")
        vm_link = os.path.join(self.tmpdir.name, "vm-link")
        repo_link = os.path.join(self.tmpdir.name, "repo-link")
        os.makedirs(vm_inside)
        os.symlink(vm_inside, vm_link)
        os.symlink(self.repo_dir, repo_link)
        with open(os.path.join(vm_inside, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        # The tar stub sends its pipe identity ahead of the file list. SSH must read that same pipe.
        bin_dir = self._stub_bin({
            "git": r"printf '%s\0' install.sh gone.sh vm vm/root.img vm/id_vm vm/id_vm.pub "
                   "vm/host_key.pub vm/run-xfce/driver.log vmx/a.sh",
            "tar": 'readlink /proc/self/fd/1\ncat\nexit "$VMTEST_TAR_RC"',
            "ssh": '''[[ "${!#}" == *"tar -x"* ]] || exit 0
read -r pipe && [[ -p /dev/stdin && "$pipe" == "$(readlink /proc/self/fd/0)" ]] || exit 99
cat > "$VMTEST_RECEIVED"
exit "$VMTEST_SSH_RC"''',
        })
        for repo, vm_dir, tar_rc, ssh_rc in ((self.repo_dir, vm_inside, 0, 0), (self.repo_dir, vm_link, 2, 0),
                                             (repo_link, vm_inside, 0, 255)):
            with self.subTest(repo=repo, vm_dir=vm_dir, tar_rc=tar_rc, ssh_rc=ssh_rc):
                received = os.path.join(self.tmpdir.name, f"received-{tar_rc}-{ssh_rc}")
                env = {"PATH": f"{bin_dir}:{os.environ['PATH']}", "VMTEST_RECEIVED": received,
                       "VMTEST_TAR_RC": str(tar_rc), "VMTEST_SSH_RC": str(ssh_rc)}
                with mock.patch("vmtest.boot", return_value=mock.MagicMock(**{"poll.return_value": None})), \
                        mock.patch("vmtest.Qmp"), \
                        mock.patch("vmtest.wait_ssh", return_value=True), \
                        mock.patch("vmtest.os.path.lexists", side_effect=lambda path: not path.endswith(b"/gone.sh")), \
                        mock.patch("vmtest.install_as_user", return_value=False) as install, \
                        mock.patch.dict(os.environ, env):
                    vmtest.main(["xfce", repo, vm_dir, self.port])

                with open(received, "rb") as f:
                    self.assertEqual(f.read(), b"install.sh\0vmx/a.sh\0")
                copied = tar_rc == ssh_rc == 0
                self.assertEqual(install.called, copied)
                result = f"{'PASS' if copied else 'FAIL'}: xfce: working tree copied into the VM"
                if not copied:
                    result += f" (tar exited {tar_rc}, ssh exited {ssh_rc})"
                self.assertIn(result, vmtest.results)

    def test_main_starts_each_driver_log_fresh(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        for name in ("install.log", "install-xfce.log", "uninstall.log", "update-hand-edit.log", "login1.png",
                     "preset-user-prompt.png"):
            with open(os.path.join(vmtest.RUN, name), "w", encoding="utf-8") as f:
                f.write("old run\n")
        for _ in range(2):
            with mock.patch("vmtest.boot", return_value=mock.MagicMock(**{"poll.return_value": None})), \
                    mock.patch("vmtest.Qmp"), \
                    mock.patch("vmtest.wait_ssh", return_value=False), \
                    mock.patch("vmtest.ssh"):
                vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])

        with open(os.path.join(vmtest.RUN, "driver.log"), encoding="utf-8") as f:
            self.assertEqual([line.split(" ", 1)[1] for line in f.read().splitlines()],
                             ["FAIL: xfce: VM boots and answers SSH"])
        self.assertEqual(sorted(name for name in os.listdir(vmtest.RUN) if name.endswith((".log", ".png"))),
                         ["driver.log"])

    def test_main_turns_a_signal_into_a_failure_that_still_stops_qemu(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        # Under nohup SIGHUP starts ignored, in a background job SIGINT, and must stay ignored; no real signal
        # reaches this process.
        for sent, ignored in ((signal.SIGTERM, None), (signal.SIGTERM, signal.SIGHUP),
                              (signal.SIGTERM, signal.SIGINT), (signal.SIGINT, None)):
            with self.subTest(sent=sent, ignored=ignored):
                installed = {signal.SIGTERM: [], signal.SIGHUP: [], signal.SIGINT: []}
                fake_proc = mock.MagicMock(pid=9997, **{"poll.return_value": None})

                def signal_while_waiting(*_args, **_kwargs):
                    installed[sent][-1](int(sent), None)

                with mock.patch("vmtest.boot", return_value=fake_proc), \
                        mock.patch("vmtest.Qmp"), \
                        mock.patch("vmtest.wait_ssh", side_effect=signal_while_waiting), \
                        mock.patch("vmtest.ssh") as ssh_mock, \
                        mock.patch("vmtest.signal.getsignal",
                                   side_effect=lambda sig: signal.SIG_IGN if sig == ignored else signal.SIG_DFL), \
                        mock.patch("vmtest.signal.signal", side_effect=lambda sig, handler: installed[sig].append(handler)):
                    rc = vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])

                self.assertEqual(rc, 0)
                ssh_mock.assert_called_once_with("systemctl poweroff", timeout=20)
                fake_proc.wait.assert_called_once_with(timeout=60)
                with open(vmtest.RESULT, encoding="utf-8") as f:
                    self.assertEqual(f.read().splitlines(), [
                        f"FAIL: xfce: driver ran without errors (RuntimeError('stopped by signal {int(sent)}'))",
                        "DONE pass=0 fail=1",
                    ])
                # Installed before boot, ignored during the shutdown, then given back.
                self.assertEqual(installed, {
                    sig: [signal.SIG_IGN] * 2 if sig == ignored else [vmtest.stop, signal.SIG_IGN, signal.SIG_DFL]
                    for sig in installed})

    # A terminal sends Ctrl-C to its whole foreground process group; kill sends TERM or HUP to the harness
    # alone.
    SENDS = ((signal.SIGTERM, lambda proc: proc.send_signal(signal.SIGTERM)),
             (signal.SIGINT, lambda proc: os.killpg(proc.pid, signal.SIGINT)),
             (signal.SIGHUP, lambda proc: proc.send_signal(signal.SIGHUP)))
    QEMU_TOOL_STUBS = {
        "qemu-system-x86_64": "exit 0",
        "ssh": "exit 0",
        "git": "exit 1",  # only looked up: just a +package lane runs it
        "ssh-keygen": 'while [[ $# -gt 0 ]]; do [[ "$1" != -f ]] || touch "$2" "$2.pub"; shift; done',
    }
    # The real docker CLI hands INT, TERM and HUP to the container, whose PID 1 ignores them, so this run
    # survives them too and ends half a second after docker kill names its container (run-ended shows that
    # the harness waited for it). docker kill fails while the container does not exist yet; with
    # STUB_CREATE_LATE the run creates it only after such a failed kill, and with STUB_KILL_RC=1 the kill
    # stops it but still fails, as docker kill does on a container that is already stopping.
    DOCKER_KILL_STUB = """case "$1" in
  info) exit 0 ;;
  kill)
    [[ -e "$LIGHTXDM_VM_DIR/created" ]] || { : >"$LIGHTXDM_VM_DIR/kill-failed"; exit 1; }
    : >"$LIGHTXDM_VM_DIR/killed-$2"
    exit "${STUB_KILL_RC:-0}" ;;
  run)
    while [[ $# -gt 0 && "$1" != --name ]]; do shift; done
    trap : INT TERM HUP
    : >"$LIGHTXDM_VM_DIR/run-started"
    [[ -z "${STUB_CREATE_LATE:-}" ]] || until [[ -e "$LIGHTXDM_VM_DIR/kill-failed" ]]; do sleep 0.1; done
    : >"$LIGHTXDM_VM_DIR/created"
    until [[ -e "$LIGHTXDM_VM_DIR/killed-$2" ]]; do sleep 0.1; done
    sleep 0.5
    : >"$LIGHTXDM_VM_DIR/run-ended"
    exit 137 ;;
  *) exit 1 ;;
esac"""
    # Each case: name, sender, the stub file whose creation triggers the signal, stub settings. The container
    # runs (one case per signal), does not exist yet (an image pull, the CLI start-up), or refuses the kill:
    # the trap must retry docker kill while docker runs and stop once docker has ended.
    KILL_CASES = (*((sig.name, send, "created", {}) for sig, send in SENDS),
                  ("SIGTERM-before-create", SENDS[0][1], "run-started", {"STUB_CREATE_LATE": "1"}),
                  ("SIGTERM-kill-fails", SENDS[0][1], "created", {"STUB_KILL_RC": "1"}))

    def _stub_bin(self, stubs):
        bin_dir = os.path.join(self.tmpdir.name, "bin")
        os.makedirs(bin_dir)
        for name, body in stubs.items():
            with open(os.path.join(bin_dir, name), "w", encoding="utf-8") as f:
                f.write(f"#!/usr/bin/env bash\n{body}\n")
            os.chmod(os.path.join(bin_dir, name), 0o755)
        return bin_dir

    def _signal_harness(self, bin_dir, argv, vm_dir, marker, send, stub_env=None):
        """Run a harness with the stubs first in PATH, signal it once vm_dir/marker exists, return pid and rc."""
        os.makedirs(vm_dir)
        env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}", "LIGHTXDM_VM_DIR": vm_dir,
               "HOME": self.tmpdir.name, **(stub_env or {})}
        # A suite run as a background job inherits SIGINT ignored, one run under nohup SIGHUP ignored, and
        # bash cannot trap a signal ignored at its start.
        harness = subprocess.Popen(["bash", *argv], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.DEVNULL, start_new_session=True,
                                   preexec_fn=lambda: (signal.signal(signal.SIGINT, signal.SIG_DFL),
                                                       signal.signal(signal.SIGHUP, signal.SIG_DFL)))
        try:
            deadline = time.monotonic() + 60
            while not os.path.exists(os.path.join(vm_dir, marker)) and time.monotonic() < deadline:
                time.sleep(0.1)
            send(harness)
            return harness.pid, harness.wait(timeout=60)
        finally:
            try:  # a job outlives a harness without the trap
                os.killpg(harness.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            harness.wait()

    @unittest.skipUnless(os.access("/dev/kvm", os.R_OK | os.W_OK), "qemu-arch.sh needs /dev/kvm")
    def test_qemu_arch_forwards_sigterm_sigint_and_sighup_to_its_vm_jobs_and_waits_for_them(self):
        bin_dir = self._stub_bin({
            **self.QEMU_TOOL_STUBS,
            "docker": '[[ "$1" != run ]] || touch "$LIGHTXDM_VM_DIR/BUILD_DONE"',
            # The VM job (python3 -B vmtest.py <spec> <repo> <vm-dir> <port>) records the forwarded SIGTERM.
            "python3": 'trap \'echo stopped > "$5/job-stopped"; exit 0\' TERM; : > "$5/job-started"\n'
                       "while :; do sleep 0.1; done",
        })
        # The VM job ignores SIGINT as a background job, so only the harness can stop it.
        for sig, send in self.SENDS:
            with self.subTest(signal=sig.name):
                vm_dir = os.path.join(self.tmpdir.name, f"vm-{sig.name}")
                _, rc = self._signal_harness(bin_dir, [os.path.join(TESTS_DIR, "qemu-arch.sh"), "xfce"], vm_dir,
                                             "job-started", send)
                self.assertEqual(rc, 130)
                self.assertTrue(os.path.exists(os.path.join(vm_dir, "job-stopped")))

    @unittest.skipUnless(os.access("/dev/kvm", os.R_OK | os.W_OK), "qemu-arch.sh needs /dev/kvm")
    def test_qemu_arch_kills_its_image_build_on_sigint_sigterm_and_sighup(self):
        bin_dir = self._stub_bin({**self.QEMU_TOOL_STUBS, "docker": self.DOCKER_KILL_STUB,
                                  "python3": ': > "$5/job-started"'})
        for case, send, marker, stub_env in self.KILL_CASES:
            with self.subTest(case=case):
                vm_dir = os.path.join(self.tmpdir.name, f"vm-{case}")
                pid, rc = self._signal_harness(bin_dir, [os.path.join(TESTS_DIR, "qemu-arch.sh"), "xfce"], vm_dir,
                                               marker, send, stub_env)
                self.assertEqual(rc, 130)
                self.assertTrue(os.path.exists(os.path.join(vm_dir, f"killed-lightxdm-vm-build-{pid}")))
                self.assertTrue(os.path.exists(os.path.join(vm_dir, "run-ended")))
                self.assertFalse(os.path.exists(os.path.join(vm_dir, "job-started")))

    def test_docker_arch_kills_its_container_on_sigint_sigterm_and_sighup(self):
        bin_dir = self._stub_bin({"docker": self.DOCKER_KILL_STUB})
        # docker-arch.sh ignores LIGHTXDM_VM_DIR; only the stub writes there.
        for case, send, marker, stub_env in self.KILL_CASES:
            with self.subTest(case=case):
                vm_dir = os.path.join(self.tmpdir.name, f"vm-{case}")
                pid, rc = self._signal_harness(bin_dir, [os.path.join(TESTS_DIR, "docker-arch.sh")], vm_dir,
                                               marker, send, stub_env)
                self.assertEqual(rc, 130)
                self.assertTrue(os.path.exists(os.path.join(vm_dir, f"killed-lightxdm-docker-arch-{pid}")))
                self.assertTrue(os.path.exists(os.path.join(vm_dir, "run-ended")))

    def test_main_success_and_keep_mode_writes_done_line(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        fake_proc = mock.MagicMock(pid=9999, **{"poll.return_value": None})

        def fake_ssh(cmd, timeout=600, stdin=None):
            if "journalctl" in cmd:
                return (0, "", "")
            return PRESET_STATUS if cmd.endswith("enable-autologin.sh --status") else (0, "ok", "")

        with mock.patch("vmtest.boot", return_value=fake_proc), \
                mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=True), \
                mock.patch("vmtest.copy_working_tree", return_value=(True, "")), \
                mock.patch("vmtest.ssh", side_effect=fake_ssh), \
                mock.patch("vmtest.reboot_and_login", return_value=True), \
                mock.patch("vmtest.session_checks"), \
                mock.patch("vmtest.launcher_stdout", side_effect=["/dev/tty1", "socket:[123]"]), \
                mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": "0"}):
            rc = vmtest.main(["xfce", self.repo_dir, self.vm_dir, self.port])

        self.assertEqual(rc, 0)
        fake_proc.wait.assert_called_once_with(timeout=60)
        with open(vmtest.RESULT, encoding="utf-8") as f:
            lines = f.read().splitlines()
        self.assertEqual(lines[-1], "DONE pass=8 fail=0")

        kept_proc = mock.MagicMock(pid=9999, **{"poll.return_value": None})
        with mock.patch("vmtest.boot", return_value=kept_proc), \
                mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=True), \
                mock.patch("vmtest.copy_working_tree", return_value=(True, "")), \
                mock.patch("vmtest.ssh", return_value=(0, f"enabled for {vmtest.USER}", "")) as keep_ssh, \
                mock.patch("vmtest.recovery_checks"), \
                mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": "1"}):
            rc_keep = vmtest.main(["xfce+recovery", self.repo_dir, self.vm_dir, self.port])

        self.assertEqual(rc_keep, 0)
        self.assertNotIn("systemctl poweroff", [c.args[0] for c in keep_ssh.call_args_list])
        kept_proc.wait.assert_not_called()
        kept_proc.kill.assert_not_called()
        with open(vmtest.RESULT, encoding="utf-8") as f:
            kept_lines = f.read().splitlines()
        self.assertTrue(kept_lines[-1].endswith(" kept"))
        self.assertIn("fail=0 kept", kept_lines[-1])

    def test_main_aborts_early_when_wait_ssh_fails(self):
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        for spec in ("xfce", "xfce+package"):
            with self.subTest(spec=spec):
                fake_proc = mock.MagicMock(pid=9998, **{"poll.return_value": None})
                with mock.patch("vmtest.boot", return_value=fake_proc), \
                        mock.patch("vmtest.Qmp"), \
                        mock.patch("vmtest.wait_ssh", return_value=False), \
                        mock.patch("vmtest.subprocess.run") as run_mock, \
                        mock.patch("vmtest.ssh") as ssh_mock, \
                        mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": "0"}):
                    rc = vmtest.main([spec, self.repo_dir, self.vm_dir, self.port])

                self.assertEqual(rc, 0)
                run_mock.assert_not_called()
                ssh_mock.assert_called_once_with("systemctl poweroff", timeout=20)
                fake_proc.wait.assert_called_once_with(timeout=60)
                self.assertEqual(vmtest.results, [f"FAIL: {spec}: VM boots and answers SSH"])
                with open(vmtest.RESULT, encoding="utf-8") as f:
                    self.assertEqual(
                        f.read().splitlines(),
                        [f"FAIL: {spec}: VM boots and answers SSH", "DONE pass=0 fail=1"],
                    )


class VmPhaseHelpersTests(unittest.TestCase):
    def setUp(self):
        self.tmpdir = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmpdir.cleanup)
        self.vm_dir = os.path.join(self.tmpdir.name, "vm")
        self.repo_dir = os.path.join(self.tmpdir.name, "repo")
        os.makedirs(self.vm_dir, exist_ok=True)
        os.makedirs(self.repo_dir, exist_ok=True)

    def _use_spec(self, spec):
        vmtest.configure(vmtest.parse_args([spec, self.repo_dir, self.vm_dir, "2231"]))
        os.makedirs(vmtest.RUN, exist_ok=True)

    def test_boot_removes_stale_qmp_socket_sets_tmpdir_and_inherits_the_port_lock(self):
        self._use_spec("xfce")
        with open(vmtest.QMP_SOCK, "w", encoding="utf-8") as f:
            f.write("stale")

        fake_proc = mock.MagicMock(pid=4321)
        with tempfile.TemporaryFile(dir=self.tmpdir.name) as port_lock, \
                mock.patch("vmtest.subprocess.Popen", return_value=fake_proc) as popen_mock:
            proc = vmtest.boot(port_lock)
            self.assertEqual(popen_mock.call_args.kwargs["pass_fds"], (port_lock.fileno(),))

        self.assertIs(proc, fake_proc)
        self.assertFalse(os.path.exists(vmtest.QMP_SOCK))
        args = popen_mock.call_args[0][0]
        self.assertEqual(args[0], "qemu-system-x86_64")
        self.assertIn("-snapshot", args)
        self.assertIn("user,id=n0,hostfwd=tcp:127.0.0.1:2231-:22", args)
        self.assertIn(f"unix:{vmtest.QMP_SOCK},server=on,wait=off", args)
        self.assertTrue(popen_mock.call_args.kwargs["start_new_session"])
        self.assertEqual(popen_mock.call_args.kwargs["env"]["TMPDIR"], vmtest.RUN)

    def test_reboot_and_login_handles_boot_id_failure_password_and_autologin(self):
        self._use_spec("xfce")
        qmp = mock.MagicMock()

        with mock.patch("vmtest.ssh", side_effect=subprocess.TimeoutExpired("ssh", 15)):
            self.assertFalse(vmtest.reboot_and_login(qmp, "login1"))
        self.assertEqual(vmtest.results[-1], "FAIL: xfce: login1: VM back after reboot (ssh timed out)")
        qmp.type.assert_not_called()

        self._use_spec("xfce")
        ssh_replies = [
            (0, "boot-1\n", ""),
            subprocess.TimeoutExpired("ssh", 20),  # systemctl reboot timeout is ignored
            (0, "boot-1\n", ""),
            subprocess.TimeoutExpired("ssh", 15),
            (0, "boot-2\n", ""),
            subprocess.TimeoutExpired("ssh", 15),
            (0, "inactive\n", ""),
            (255, "active\n", "connection closed"),
            (0, "active\n", ""),
            (1, "", ""),  # the unit is active before agetty runs
            (0, "812\n", ""),
            (0, "1766499999\n", ""),
        ]
        with mock.patch("vmtest.ssh", side_effect=ssh_replies) as ssh_mock, \
                mock.patch("vmtest.time.time", side_effect=[0.0, 1.0, 2.0, 3.0, 4.0]), \
                _stub_clock():
            self.assertTrue(vmtest.reboot_and_login(qmp, "login1"))
        self.assertEqual(ssh_mock.call_count, len(ssh_replies))
        self.assertEqual(ssh_mock.call_args.args, ("date +%s",))
        self.assertEqual(qmp.login_start, 1766499999)
        self.assertEqual(vmtest.results[-1], "PASS: xfce: login1: VM back after reboot")
        self.assertEqual(
            qmp.type.call_args_list,
            [mock.call(vmtest.USER + "\n"), mock.call(vmtest.PASSWORD + "\n")],
        )

        self._use_spec("xfce+autologin")
        qmp.reset_mock()
        with mock.patch(
            "vmtest.ssh",
            side_effect=[(0, "boot-2\n", ""), (0, "", ""), (0, "boot-3\n", ""), (0, "active\n", ""), ONE_START],
        ), mock.patch("vmtest.time.time", side_effect=[10.0, 11.0]), _stub_clock():
            self.assertTrue(vmtest.reboot_and_login(qmp, "login1", autologin=True))
        self.assertEqual(qmp.login_start, LOGIN_START)
        qmp.type.assert_not_called()

    def test_preset_user_login_types_only_the_password_once_login_runs(self):
        for prompt, typed in ((0, [mock.call(vmtest.PASSWORD + "\n")]), (1, [])):
            with self.subTest(prompt=prompt):
                self._use_spec("xfce+loginmode")
                boot_ids = iter(("before", "after"))
                qmp = mock.Mock()
                guest = _LaneGuest({
                    "/random/boot_id": lambda cmd, stdin: (0, next(boot_ids), ""),
                    "systemctl reboot": (0, "", ""),
                    "systemctl is-active getty@tty1": (0, "active\n", ""),
                    "pgrep -x -t tty1 login": (prompt, "", ""),
                    "date +%s": ONE_START,
                })
                with mock.patch("vmtest.ssh", guest), _stub_clock():
                    self.assertEqual(vmtest.reboot_and_login(qmp, "preset-user", preset=True), prompt == 0)
                self.assertEqual(qmp.type.call_args_list, typed)
                if prompt == 0:
                    qmp.checked_cmd.assert_called_once_with(
                        "screendump", filename=os.path.join(vmtest.RUN, "preset-user-prompt.png"), format="png")
                else:
                    self.assertEqual(
                        vmtest.results[-1],
                        "FAIL: xfce+loginmode: preset-user: TTY1 login is ready (no login waits on tty1 within 120s)")

    def test_another_account_reaches_the_user_name_prompt_with_enter(self):
        for name_prompt, typed in ((0, ["\n", vmtest.USER + "\n", vmtest.PASSWORD + "\n"]), (1, ["\n"])):
            with self.subTest(name_prompt=name_prompt):
                self._use_spec("xfce+multiuser")
                boot_ids = iter(("before", "after"))
                qmp = mock.Mock()
                guest = _LaneGuest({
                    "/random/boot_id": lambda cmd, stdin: (0, next(boot_ids), ""),
                    "systemctl reboot": (0, "", ""),
                    "systemctl is-active getty@tty1": (0, "active\n", ""),
                    "pgrep -x -t tty1 login": (0, "", ""),
                    vmtest.NAME_PROMPT: (name_prompt, "", ""),
                    "date +%s": ONE_START,
                })
                with mock.patch("vmtest.ssh", guest), _stub_clock():
                    self.assertEqual(vmtest.reboot_and_login(qmp, "second-login1", preset=True, other=True), name_prompt == 0)
                self.assertEqual([call.args[0] for call in qmp.type.call_args_list], typed)
                self.assertEqual(vmtest.results[1:], [] if name_prompt == 0 else [
                    "FAIL: xfce+multiuser: second-login1: Enter brings the user name prompt "
                    "(no user name prompt on tty1 within 30s)"])

    def test_the_user_name_prompt_is_the_last_text_on_the_screen(self):
        # /dev/vcs1 has no line ends, only the rows of the screen one after the other.
        for screen, found in (("Password:".ljust(80) + "Login incorrect".ljust(80) + "vm login:".ljust(240), True),
                              ("tester on vm".ljust(80) + "Password:".ljust(240), False),
                              ("vm login: tester".ljust(80) + "Password:".ljust(160), False)):
            with self.subTest(screen=screen.split()), tempfile.NamedTemporaryFile("w") as vcs:
                vcs.write(screen)
                vcs.flush()
                command = vmtest.NAME_PROMPT.replace("/dev/vcs1", vcs.name)
                self.assertNotEqual(command, vmtest.NAME_PROMPT)
                self.assertEqual(subprocess.run(["bash", "-c", command], check=False).returncode == 0, found)

    def test_each_file_left_on_tty1_after_an_uninstall_is_noticed(self):
        self._use_spec("xfce")
        with tempfile.TemporaryDirectory() as etc:
            def ssh(command, **_):
                done = subprocess.run(["bash", "-c", command.replace("/etc/", f"{etc}/")], check=False, capture_output=True, text=True)
                return done.returncode, done.stdout, done.stderr

            dropins = os.path.join(etc, "systemd/system/getty@tty1.service.d")
            os.makedirs(dropins)
            os.mkdir(os.path.join(etc, "lightxdm"))
            for left in (os.path.join(dropins, "lightxdm-autologin.conf"), os.path.join(dropins, "10-lightxdm-prompt.conf"),
                         os.path.join(etc, "lightxdm/tty1-login")):
                with self.subTest(left=os.path.basename(left)), mock.patch("vmtest.ssh", ssh):
                    vmtest.results.clear()
                    vmtest.tty1_restored_check("uninstall.sh")
                    with open(left, "w", encoding="utf-8"):
                        vmtest.tty1_restored_check("uninstall.sh")
                    os.unlink(left)
                    name = "xfce: uninstall.sh gave TTY1 its user name prompt back"
                    self.assertEqual(vmtest.results, [f"PASS: {name}", f"FAIL: {name} ({left})"])
        with mock.patch("vmtest.ssh", lambda *_, **__: (255, "", "connection closed\n")):
            vmtest.results.clear()
            vmtest.tty1_restored_check("uninstall.sh")
        self.assertEqual(vmtest.results, [f"FAIL: {name} (connection closed)"])

    def test_reboot_and_login_fails_without_a_new_boot_id(self):
        for reply, detail in (((0, "boot-1\n", ""), "boot id did not change"),
                              ((0, "\n", ""), "empty boot id"),
                              ((255, "boot-1\n", "connection closed\n"), "connection closed"),
                              ((255, "boot-2\n", "connection closed\n"), "connection closed")):
            with self.subTest(reply=reply):
                self._use_spec("xfce")
                qmp = mock.Mock()
                before = iter([(0, "boot-1\n", "")])
                # Any later command ends the test: the next wait would run on the real clock.
                guest = _LaneGuest({"/random/boot_id": lambda cmd, stdin: next(before, reply),
                                    "systemctl reboot": (0, "", "")})
                with mock.patch("vmtest.ssh", guest), mock.patch("vmtest.time.sleep"), \
                        mock.patch("vmtest.time.time", side_effect=range(0, 1000, 100)):
                    self.assertFalse(vmtest.reboot_and_login(qmp, "login1"))
                self.assertEqual(vmtest.results, [f"FAIL: xfce: login1: VM back after reboot ({detail})"])
                qmp.type.assert_not_called()

    def test_reboot_and_login_stops_when_tty1_getty_stays_inactive(self):
        for spec, autologin in (("xfce", False), ("xfce+autologin", True)):
            with self.subTest(spec=spec):
                self._use_spec(spec)
                qmp = mock.Mock()
                boot_ids = iter(("before", "after"))

                def guest_ssh(cmd, timeout=600):
                    if cmd == "cat /proc/sys/kernel/random/boot_id":
                        return (0, next(boot_ids), "")
                    if cmd == "systemctl reboot":
                        return (0, "", "")
                    self.assertEqual(cmd, "systemctl is-active getty@tty1")
                    clock.now += min(5, timeout)
                    return (3, "inactive\n", "")

                with _stub_clock() as clock, mock.patch("vmtest.ssh", side_effect=guest_ssh):
                    self.assertFalse(vmtest.reboot_and_login(qmp, "login1", autologin=autologin))
                qmp.type.assert_not_called()
                self.assertEqual(clock.now, 120)
                self.assertEqual(
                    vmtest.results[-1],
                    f"FAIL: {spec}: login1: TTY1 login is ready (getty@tty1 did not report active within 120s)",
                )

    def test_no_login_is_typed_while_getty_is_active_without_agetty(self):
        boot_ids = iter(("before", "after"))
        replies = {
            "/random/boot_id": lambda cmd, stdin: (0, next(boot_ids), ""),
            "systemctl is-active getty@tty1": (0, "active\n", ""),
            "pgrep -x -t tty1 agetty": (1, "", ""),
            "pgrep -x -t tty1 login": (1, "", ""),
            "pgrep -u tester -x kwin_wayland": (1, "", ""),
            "": (0, "", ""),
        }
        for login, fail in (
            (vmtest.reboot_and_login, "TTY1 login is ready (no agetty waits on tty1 within 120s)"),
            (vmtest.relogin, "logged out through the desktop and the login prompt is back "
                             "(kwin_wayland: exited; login on tty1: not running)"),
        ):
            with self.subTest(login=login.__name__):
                self._use_spec("plasma+relogin")
                qmp = mock.Mock()
                with mock.patch("vmtest.ssh", _LaneGuest(replies)), _stub_clock() as clock:
                    self.assertFalse(login(qmp, "relogin"))
                self.assertEqual(vmtest.results[-1], f"FAIL: plasma+relogin: relogin: {fail}")
                self.assertEqual(clock.now, 120)
                qmp.type.assert_not_called()

    def test_relogin_types_nothing_while_the_compositor_still_runs(self):
        self._use_spec("plasma+relogin")
        qmp = mock.Mock()
        guest = _LaneGuest({"pgrep -u tester -x kwin_wayland": (0, "99\n", ""),
                            "pgrep -x -t tty1 login": (0, "812\n", ""), "": (0, "", "")})
        with mock.patch("vmtest.ssh", guest), _stub_clock():
            self.assertFalse(vmtest.relogin(qmp, "relogin"))
        self.assertEqual(vmtest.results, ["FAIL: plasma+relogin: relogin: logged out through the desktop and the login "
                                          "prompt is back (kwin_wayland: running; login on tty1: waiting)"])
        qmp.type.assert_not_called()

    def test_relogin_uses_dbus_or_loginctl_and_checks_display_exit(self):
        self._use_spec("plasma+relogin")
        qmp = mock.MagicMock()
        seen_cmds = []

        def plasma_ssh(cmd, timeout=600, stdin=None):
            seen_cmds.append(cmd)
            if "org.kde.Shutdown" in cmd:
                return (0, "", "")
            if cmd == f"pgrep -u {vmtest.USER} -x kwin_wayland":
                return (1, "", "")
            if cmd == "pgrep -x -t tty1 login":
                return (0, "812\n", "")
            if "ps -u " in cmd:
                return (0, "gpg-agent\n", "")
            if cmd == "date +%s":
                return ONE_START
            raise AssertionError(f"unexpected ssh cmd: {cmd}")

        with mock.patch("vmtest.ssh", side_effect=plasma_ssh), \
                mock.patch("vmtest.time.monotonic", side_effect=[0.0, 1.0, 2.0, 3.0]), \
                mock.patch("vmtest.time.sleep"):
            self.assertTrue(vmtest.relogin(qmp, "relogin"))
        self.assertEqual(qmp.login_start, LOGIN_START)
        self.assertTrue(any("org.kde.Shutdown logout" in c for c in seen_cmds))
        self.assertEqual(vmtest.results[-1], "PASS: plasma+relogin: relogin: logged out through the desktop and the login prompt is back")
        self.assertEqual(qmp.type.call_args_list, [mock.call(vmtest.PASSWORD + "\n")])

        self._use_spec("i3+relogin")
        qmp.reset_mock()

        def i3_timeout_ssh(cmd, timeout=600, stdin=None):
            if cmd == f"loginctl terminate-user {vmtest.USER}":
                return (0, "", "")
            if cmd == "pgrep -x Xorg":
                return (0, "123\n", "")
            if cmd == "pgrep -x -t tty1 login":
                return (1, "", "")
            if "ps -u " in cmd:
                return (0, "Xorg\n", "")
            raise AssertionError(f"unexpected ssh cmd: {cmd}")

        with mock.patch("vmtest.ssh", side_effect=i3_timeout_ssh), \
                mock.patch("vmtest.time.monotonic", side_effect=[0.0, 1.0, 2.0, 3.0, 4.0, 150.0, 150.0]), \
                mock.patch("vmtest.time.sleep"):
            self.assertFalse(vmtest.relogin(qmp, "relogin"))
        self.assertIn("relogin: forced logout (loginctl terminate-user)", vmtest.results[-1])
        self.assertIn("Xorg: running; login on tty1: not running", vmtest.results[-1])
        qmp.type.assert_not_called()

        self._use_spec("i3+relogin")
        with mock.patch("vmtest.ssh", side_effect=subprocess.TimeoutExpired("ssh", 20)):
            self.assertFalse(vmtest.relogin(qmp, "relogin"))
        self.assertIn("logout command timed out", vmtest.results[-1])

    def _run_recovery(self, guest):
        """Run recovery_checks() on guest; return the stubs for qmp, reboot_and_login() and session_checks()."""
        def reboot(qmp, tag, *, autologin=False):
            guest.calls.append((tag, None))
            return True

        qmp = mock.MagicMock()
        with mock.patch("vmtest.ssh", guest), _stub_clock(), \
                mock.patch("vmtest.reboot_and_login", side_effect=reboot) as reboot_mock, \
                mock.patch("vmtest.session_checks") as session_mock:
            vmtest.recovery_checks(qmp)
        return qmp, reboot_mock, session_mock

    def test_recovery_checks_pauses_probes_shell_restores_and_runs_session_checks(self):
        for spec, template in (("gnome+recovery", ".wayland-session-gnome"), ("xfce+recovery", ".xinitrc-xfce")):
            with self.subTest(spec=spec):
                self._use_spec(spec)
                guest = _recovery_guest()
                qmp, reboot_mock, session_mock = self._run_recovery(guest)

                reboot_mock.assert_called_once_with(qmp, "recovery", autologin=True)
                self.assertEqual(
                    qmp.type.call_args_list,
                    [mock.call(f"touch /home/{vmtest.USER}/recovery-shell-ok\n"), mock.call("exit\n")],
                )
                session_mock.assert_called_once_with("recovery", qmp, autologin=True)
                self.assertEqual(len(vmtest.results), 14)
                self.assertTrue(all(r.startswith(f"PASS: {spec}: ") for r in vmtest.results), vmtest.results)
                # The journal must capture the crash itself, and be on disk before --session-log reads it.
                steps = [step for step, _ in guest.calls]
                self.assertEqual([step for step in steps if step in (
                    _as_user("--session-journal on"), "recovery", "journalctl --sync", _as_user("--session-log"))],
                    [_as_user("--session-journal on"), "recovery", "journalctl --sync", _as_user("--session-log")])
                self.assertEqual([step.count(f"/dotfiles/{template} ") for step in steps if step.startswith("cmp ")], [1])

        self._use_spec("gnome+recovery")
        qmp.reset_mock()
        with mock.patch("vmtest.ssh", return_value=(1, "", "perm denied")):
            vmtest.recovery_checks(qmp)
        self.assertEqual(vmtest.results, ["FAIL: gnome+recovery: recovery: failing launcher installed as the user (perm denied)"])
        qmp.type.assert_not_called()

    def _recovery_fail_path(self, guest, name, *, reached=True):
        """Expect the check called name to be the only failure on guest; reached tells whether session_checks() ran."""
        _, reboot_mock, session_mock = self._run_recovery(guest)
        fails = [r for r in vmtest.results if r.startswith("FAIL:")]
        self.assertEqual(len(fails), 1, fails)
        self.assertTrue(fails[0].startswith(f"FAIL: {vmtest.DESKTOP}: recovery: {name} ("), fails)
        self.assertEqual(session_mock.called, reached)
        return reboot_mock

    def test_recovery_fail_path_session_journal(self):
        self._use_spec("gnome+recovery")
        guest = _recovery_guest({
            _as_user("--session-journal on"): (1, "", "=> Failed creating the session journal file.\n")})
        self._recovery_fail_path(guest, "--session-journal on exits 0", reached=False).assert_not_called()

    def test_recovery_fail_path_doctor_healthy(self):
        self._use_spec("gnome+recovery")
        guest = _recovery_guest({_as_user("--doctor --json"): (0, json.dumps(_doctor_report("gnome")), "")})
        self._recovery_fail_path(guest, "--doctor --json reports the auto-start pause as failed")

    def test_recovery_fail_path_doctor_not_json(self):
        self._use_spec("gnome+recovery")
        guest = _recovery_guest({_as_user("--doctor --json"): (1, "not json\n", "")})
        self._recovery_fail_path(guest, "--doctor --json reports the auto-start pause as failed")

    def test_recovery_fail_path_session_log_without_the_probe(self):
        self._use_spec("gnome+recovery")
        guest = _recovery_guest({_as_user("--session-log"): (
            0, "Session log: journalctl -t lightxdm (window A..B, anchored on "
               "/home/tester/.config/lightxdm/no-autostart, crash window 30s)\n-- No entries --\n", "")})
        self._recovery_fail_path(guest, "--session-log prints the crash line from the journal")

    def test_recovery_fail_path_resume_accepts_the_broken_launcher(self):
        self._use_spec("gnome+recovery")
        key = _as_user("--resume-autostart")

        def accept(cmd, stdin):
            # The lane sends this command again after --recover; only the first answer is wrong.
            if sum(key in step for step, _ in guest.calls) > 1:
                return guest.replies[key](cmd, stdin)
            guest.state["marker"] = False
            return (0, "", "=> Removed auto-start pause marker\n")

        guest = _recovery_guest({key: accept})
        self._recovery_fail_path(guest, "--resume-autostart refuses the broken launcher and names --recover")

    def test_recovery_fail_path_dry_run_changes_the_launcher(self):
        self._use_spec("gnome+recovery")

        def write(cmd, stdin):
            guest.state[".wayland-session"] = "changed"
            return (0, "", "")

        guest = _recovery_guest({_as_user("--recover --dry-run"): write})
        self._recovery_fail_path(guest, "--recover --dry-run changes nothing")

    def test_recovery_fail_path_recover_exits_nonzero(self):
        self._use_spec("gnome+recovery")
        key = _as_user("--recover")

        def recover(cmd, stdin):
            guest.replies[key](cmd, stdin)
            return (1, "", "=> Failed\n")

        guest = _recovery_guest({key: recover})
        self._recovery_fail_path(guest, "--recover exits 0 and removes the auto-start pause", reached=False)

    def test_recovery_fail_path_recover_leaves_the_marker(self):
        self._use_spec("gnome+recovery")

        def recover(cmd, stdin):
            guest.state[".wayland-session"] = "template"
            return (0, "", "=> Home recovery complete for gnome.\n")

        guest = _recovery_guest({_as_user("--recover"): recover})
        self._recovery_fail_path(guest, "--recover exits 0 and removes the auto-start pause", reached=False)

    def test_recovery_fail_path_x11_wayland_session_left(self):
        self._use_spec("xfce+recovery")

        def recover(cmd, stdin):
            guest.state["marker"] = False
            return (0, "", "=> Home recovery complete for xfce.\n")

        guest = _recovery_guest({_as_user("--recover"): recover})
        self._recovery_fail_path(guest, "--recover restored the active launcher", reached=False)

    def test_recovery_fail_path_guest_command_times_out(self):
        self._use_spec("gnome+recovery")
        guest = _recovery_guest({_as_user("--session-log"): subprocess.TimeoutExpired("--session-log", 120)})
        self._recovery_fail_path(guest, "--session-log prints the crash line from the journal")

    def test_recovery_fail_path_doctor_json_misses_the_pause(self):
        self._use_spec("gnome+recovery")
        guest = _recovery_guest({_as_user("--doctor --json"): _failed_doctor("gnome", "Session command")})
        self._recovery_fail_path(guest, "--doctor --json reports the auto-start pause as failed")

    def test_recovery_fail_path_doctor_prose_misses_the_pause(self):
        self._use_spec("gnome+recovery")
        guest = _recovery_guest({_as_user("--doctor"): (
            1, "Session command: FAIL (broken)\nAuto-start status: ok (not paused)\n"
               "Doctor: FAIL (1 issue(s) found above)\n", "")})
        self._recovery_fail_path(guest, "--doctor fails and names the auto-start pause")

    def test_recovery_fail_path_resume_leaves_the_marker(self):
        self._use_spec("gnome+recovery")
        key = _as_user("--resume-autostart")

        def keep(cmd, stdin):
            # Only the call after --recover is wrong: it reports the removal and leaves the marker.
            if guest.state.get(".wayland-session") == "broken":
                return guest.replies[key](cmd, stdin)
            return (0, "", "=> Removed auto-start pause marker\n")

        guest = _recovery_guest({key: keep})
        self._recovery_fail_path(guest, "--resume-autostart removes the auto-start pause", reached=False)

    def test_recovery_fail_path_one_wrong_detail(self):
        # Each row gets one detail of one answer wrong; the check that reads it must be the only failure.
        marker = "/home/tester/.config/lightxdm/no-autostart"
        log = (f"Session log: journalctl -t lightxdm (window A..B, anchored on {marker}, crash window 30s)\n",
               f"2026-12-23T12:00:00+00:00 vm lightxdm[812]: {vmtest.RECOVERY_PROBE}\n")
        report = json.loads(_failed_doctor("gnome", "Session command", "Auto-start pause")[1])
        resume, pause = _as_user("--resume-autostart"), f"su - tester -s /bin/bash -c ': > {marker}'"

        def nth(key, turn, wrong):
            """Answer call number turn of key with wrong(guest); the stand-in answers the others."""
            def reply(cmd, stdin):
                if sum(key in step for step, _ in guest.calls) != turn:
                    return guest.replies[key](cmd, stdin)
                return wrong(guest)
            return reply

        def unpaused(reply):
            def wrong(guest):
                guest.state["marker"] = False
                return reply
            return wrong

        def launcher_gone(guest):
            del guest.state[".wayland-session"]
            return (1, "", "=> restore it: install.sh --recover\n")

        getty = "getty@tty1 remains active after the crash loop"
        doctor_prose = "--doctor fails and names the auto-start pause"
        doctor_json = "--doctor --json reports the auto-start pause as failed"
        session_log = "--session-log prints the crash line from the journal"
        refusal = "--resume-autostart refuses the broken launcher and names --recover"
        resume_dry = "--resume-autostart --dry-run changes nothing"
        resume_live = "--resume-autostart removes the auto-start pause"
        rows = (
            ("getty@tty1 is not active", "systemctl is-active getty@tty1", (0, "inactive\n", ""), getty, False),
            ("systemctl is-active exits 3", "systemctl is-active getty@tty1", (3, "active\n", ""), getty, False),
            ("--doctor exits 0", _as_user("--doctor"),
             (0, "Auto-start pause: FAIL (paused)\nDoctor: FAIL (1 issue(s) found above)\n", ""), doctor_prose, True),
            ("--doctor ends with PASS", _as_user("--doctor"),
             (1, "Auto-start pause: FAIL (paused)\nDoctor: PASS\n", ""), doctor_prose, True),
            ("--doctor --json exits 0", _as_user("--doctor --json"), (0, json.dumps(report), ""), doctor_json, True),
            ("--doctor --json says healthy", _as_user("--doctor --json"),
             (1, json.dumps(dict(report, healthy=True)), ""), doctor_json, True),
            ("--doctor --json counts no issue", _as_user("--doctor --json"),
             (1, json.dumps(dict(report, issues=0)), ""), doctor_json, True),
            ("journalctl --sync fails", "journalctl --sync", (1, "", "sync failed\n"), session_log, True),
            ("--session-log exits 1", _as_user("--session-log"), (1, "".join(log), ""), session_log, True),
            ("--session-log is not anchored on the marker", _as_user("--session-log"),
             (0, "Session log: journalctl -t lightxdm (this boot)\n" + log[1], ""), session_log, True),
            ("refusal exits 0", resume, nth(resume, 1, lambda guest: (0, "", "=> restore it: install.sh --recover\n")),
             refusal, True),
            ("refusal does not name --recover", resume,
             nth(resume, 1, lambda guest: (1, "", "=> Active launcher fails its check\n")), refusal, True),
            ("refusal removes the marker", resume,
             nth(resume, 1, unpaused((1, "", "=> restore it: install.sh --recover\n"))), refusal, True),
            ("no launcher before --recover --dry-run", resume, nth(resume, 1, launcher_gone),
             "--recover --dry-run changes nothing", True),
            ("--recover --dry-run exits 1", _as_user("--recover --dry-run"), (1, "", "=> failed\n"),
             "--recover --dry-run changes nothing", True),
            ("--resume-autostart --dry-run exits 1", _as_user("--resume-autostart --dry-run"), (1, "", "=> failed\n"),
             resume_dry, True),
            ("the second pause cannot be made", pause, (1, "", "Permission denied\n"), resume_dry, False),
            ("--resume-autostart exits 1", resume,
             nth(resume, 2, unpaused((1, "", "=> Removed auto-start pause marker\n"))), resume_live, False),
            ("--resume-autostart does not report the removal", resume, nth(resume, 2, unpaused((0, "", ""))),
             resume_live, False),
        )
        for what, key, answer, name, reached in rows:
            with self.subTest(what=what):
                self._use_spec("gnome+recovery")
                guest = _recovery_guest({key: answer})
                self._recovery_fail_path(guest, name, reached=reached)

    def test_recovery_fail_path_no_launcher_before_resume(self):
        self._use_spec("gnome+recovery")

        def pause(cmd, stdin):
            guest.state["marker"] = True
            del guest.state[".wayland-session"]
            return (0, "", "")

        guest = _recovery_guest({"su - tester -s /bin/bash -c ': > ": pause})
        self._run_recovery(guest)
        self.assertEqual([line.partition(" (")[0] for line in vmtest.results if line.startswith("FAIL:")], [
            "FAIL: gnome+recovery: recovery: --resume-autostart --dry-run changes nothing",
            "FAIL: gnome+recovery: recovery: --resume-autostart removes the auto-start pause"])

    def test_recovery_fail_path_resume_dry_run_changes_the_launcher(self):
        self._use_spec("gnome+recovery")

        def write(cmd, stdin):
            guest.state[".wayland-session"] = "changed"
            return (0, "", "")

        guest = _recovery_guest({_as_user("--resume-autostart --dry-run"): write})
        self._recovery_fail_path(guest, "--resume-autostart --dry-run changes nothing")

    def test_recovery_fail_path_resume_dry_run_removes_the_marker(self):
        self._use_spec("gnome+recovery")

        def resume(cmd, stdin):
            guest.state["marker"] = False
            return (0, "", "")

        guest = _recovery_guest({_as_user("--resume-autostart --dry-run"): resume})
        self._recovery_fail_path(guest, "--resume-autostart --dry-run changes nothing", reached=False)

    def test_wait_proc_user_bus_and_lock_keyring(self):
        self._use_spec("plasma+relogin")
        with mock.patch("vmtest.ssh", side_effect=[(1, "", ""), (0, "100\n", "")]), _stub_clock():
            self.assertTrue(vmtest.wait_proc("plasmashell", limit=20))

        with mock.patch("vmtest.ssh", return_value=(1, "", "")), _stub_clock():
            self.assertFalse(vmtest.wait_proc("plasmashell", limit=20))

        ssh_calls = []

        def fake_ssh(cmd, timeout=600, stdin=None):
            ssh_calls.append(cmd)
            if "get-property" in cmd:
                return (0, "b true\n", "")
            return (0, "", "")

        with mock.patch("vmtest.ssh", side_effect=fake_ssh):
            vmtest.lock_keyring("relogin")

        self.assertEqual(len(ssh_calls), 2)
        self.assertIn("Lock ao 1 /org/freedesktop/secrets/collection/kdewallet", ssh_calls[0])
        self.assertIn("sudo -u tester DBUS_SESSION_BUS_ADDRESS=", ssh_calls[0])
        self.assertEqual(
            vmtest.results[-1],
            "PASS: plasma+relogin: relogin: keyring collection 'kdewallet' is locked before logout",
        )
        with mock.patch("vmtest.ssh", return_value=(0, "b false\n", "")):
            vmtest.lock_keyring("relogin")
        self.assertEqual(
            vmtest.results[-1],
            "FAIL: plasma+relogin: relogin: keyring collection 'kdewallet' is locked before logout (b false)",
        )

    LEADER_ENV = {
        "XDG_SESSION_ID": "3", "XDG_RUNTIME_DIR": "/run/user/1000",
        "DBUS_SESSION_BUS_ADDRESS": "unix:path=/run/user/1000/bus", "HOME": "/home/tester", "USER": "tester",
        "LOGNAME": "tester", "PATH": "/usr/local/bin:/usr/bin", "LANG": "C.UTF-8",
    }
    CLIENT_ENV = {
        **LEADER_ENV, "XDG_CURRENT_DESKTOP": "XFCE", "SSH_AUTH_SOCK": "/run/user/1000/gnupg/S.gpg-agent.ssh",
        "DISPLAY": ":0", "XAUTHORITY": "/tmp/serverauth.x y",
    }

    def _run_in_session(self, spec, cmd="true", *, leader_env=LEADER_ENV, client_env=CLIENT_ENV, replies=()):
        """Return run_in_session()'s result and its ssh commands against a guest with a healthy TTY1 session."""
        self._use_spec(spec)
        guest = {
            "pgrep -o -u tester -t tty1": "700\n",
            "cat /proc/700/comm /proc/700/cgroup": "launcher\n0::/user.slice/user-1000.slice/session-3.scope\n",
            "cat /proc/700/environ": "".join(f"{name}={value}\0" for name, value in leader_env.items()),
            "loginctl show-session 3 -p TTY -p Active": "TTY=tty1\nActive=yes\n",
            "ls -1 -- /run/user/1000": "bus\nwayland-1\nwayland-1.lock\n",
            "pgrep -o -u tester -t tty1 -x xinit": "710\n",
            "ps -o pid=,comm= --ppid 710": "    711 Xorg\n    720 xfce4-session\n",
            "cat /proc/720/environ": "".join(f"{name}={value}\0" for name, value in client_env.items()),
            **dict(replies),
        }
        calls = []

        def session_ssh(cmd, timeout=600, stdin=None):
            calls.append(cmd)
            if cmd.startswith("sudo -u tester "):
                return (7, "out\n", "err\n")
            if cmd not in guest:
                raise AssertionError(f"unexpected run_in_session cmd: {cmd}")
            return (0 if guest[cmd] else 1, guest[cmd], "")

        with mock.patch("vmtest.ssh", side_effect=session_ssh):
            return vmtest.run_in_session(cmd), calls

    def _session_command(self, call):
        """Split the final ssh command into the variables given to env -i and the command after them."""
        words = shlex.split(call.split(" env -i ", 1)[1])
        command = words.index("bash")
        return dict(word.split("=", 1) for word in words[:command]), words[command:]

    def test_run_in_session_passes_the_login_session_environment(self):
        leader_env = {**self.LEADER_ENV, "XDG_CURRENT_DESKTOP": "KDE", "SSH_AUTH_SOCK": "/run/agent sock",
                      "DISPLAY": ":9", "XAUTHORITY": "/stale", "SSH_CONNECTION": "10.0.2.2 1 10.0.2.15 22",
                      "SSH_TTY": "/dev/pts/0"}
        result, calls = self._run_in_session("plasma", "id", leader_env=leader_env)
        self.assertEqual(result, (7, "out\n", "err\n"))
        self.assertTrue(calls[-1].startswith(
            "sudo -u tester XDG_RUNTIME_DIR=/run/user/$(id -u tester) "
            "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u tester)/bus "
            "systemd-run --user --wait --pipe --collect --expand-environment=no env -i "), calls[-1])
        self.assertNotIn("SSH_CONNECTION", calls[-1])
        self.assertNotIn("SSH_TTY", calls[-1])
        self.assertEqual(self._session_command(calls[-1]), (
            {**self.LEADER_ENV, "XDG_CURRENT_DESKTOP": "KDE", "SSH_AUTH_SOCK": "/run/agent sock",
             "WAYLAND_DISPLAY": "wayland-1"}, ["bash", "-c", "id"]))
        with open(os.path.join(vmtest.RUN, "driver.log"), encoding="utf-8") as f:
            self.assertIn("launcher (pid 700)", f.read())

    def test_run_in_session_keeps_a_compound_command_in_one_argument(self):
        _, calls = self._run_in_session("plasma", "echo 'a b' && id | cat; echo $$")
        self.assertEqual(self._session_command(calls[-1])[1], ["bash", "-c", "echo 'a b' && id | cat; echo $$"])

    def test_run_in_session_takes_the_wayland_display_from_the_socket(self):
        _, calls = self._run_in_session("plasma", leader_env={**self.LEADER_ENV, "WAYLAND_DISPLAY": "wayland-0"})
        self.assertEqual(self._session_command(calls[-1])[0]["WAYLAND_DISPLAY"], "wayland-1")
        for call in calls:
            self.assertNotIn("show-environment", call)
            self.assertNotIn("-x plasmashell", call)

    def test_run_in_session_needs_exactly_one_wayland_socket(self):
        for listing, found in (("bus\nwayland-0.lock\n", "[]"),
                               ("wayland-0\nwayland-1\n", "['wayland-0', 'wayland-1']")):
            with self.subTest(listing=listing):
                result, calls = self._run_in_session("plasma", replies={"ls -1 -- /run/user/1000": listing})
                self.assertEqual(result, (-1, "", f"expected one Wayland socket in '/run/user/1000', found {found}"))
                self.assertFalse(any(call.startswith("sudo") for call in calls), calls)

    def test_run_in_session_takes_x11_variables_from_the_xinit_client(self):
        leader_env = {**self.LEADER_ENV, "WAYLAND_DISPLAY": "wayland-0"}
        _, calls = self._run_in_session("xfce", leader_env=leader_env,
                                        client_env={**self.CLIENT_ENV, "WAYLAND_DISPLAY": "wayland-0"})
        self.assertEqual(self._session_command(calls[-1])[0], self.CLIENT_ENV)
        with open(os.path.join(vmtest.RUN, "driver.log"), encoding="utf-8") as f:
            self.assertIn("launcher (pid 700), X11 client xfce4-session (pid 720)", f.read())

    def test_run_in_session_needs_exactly_one_xinit_client(self):
        for children, found in (("    711 Xorg\n", "[]"), ("711 Xorg\n720 a\n721 b\n", "[('720', 'a'), ('721', 'b')]")):
            with self.subTest(children=children):
                result, calls = self._run_in_session("xfce", replies={"ps -o pid=,comm= --ppid 710": children})
                self.assertEqual(result, (-1, "", f"expected one client of tester's xinit on tty1, found {found}"))
                self.assertFalse(any(call.startswith("sudo") for call in calls), calls)

    def test_run_in_session_omits_variables_missing_at_their_source(self):
        # The leader has the two desktop variables that the X11 client lacks: they must not stand in.
        client_env = {name: value for name, value in self.CLIENT_ENV.items()
                      if name not in ("SSH_AUTH_SOCK", "XAUTHORITY")}
        leader_env = {name: value for name, value in self.LEADER_ENV.items() if name != "LANG"}
        _, calls = self._run_in_session("xfce", client_env=client_env, leader_env={
            **leader_env, "SSH_AUTH_SOCK": "/leader", "XAUTHORITY": "/leader"})
        self.assertEqual(self._session_command(calls[-1])[0],
                         {**leader_env, "XDG_CURRENT_DESKTOP": "XFCE", "DISPLAY": ":0"})

    def test_run_in_session_fails_without_a_process_on_tty1(self):
        result, calls = self._run_in_session("plasma", replies={"pgrep -o -u tester -t tty1": ""})
        self.assertEqual(result, (-1, "", "no process of tester on tty1"))
        self.assertEqual(len(calls), 1)

    def test_run_in_session_rejects_a_leader_outside_the_active_tty1_session(self):
        no_id = {name: value for name, value in self.LEADER_ENV.items() if name != "XDG_SESSION_ID"}
        manager = "/user.slice/user-1000.slice/user@1000.service/session.slice/a.service"
        session = "loginctl show-session 3 -p TTY -p Active"
        for case, leader_env, replies, cgroup in (
                ("user manager", self.LEADER_ENV,
                 {"cat /proc/700/comm /proc/700/cgroup": f"launcher\n0::{manager}\n"}, manager),
                ("no session id", no_id, {"loginctl show-session '' -p TTY -p Active": "TTY=tty1\nActive=yes\n"},
                 "session-3.scope"),
                ("other tty", self.LEADER_ENV, {session: "TTY=tty2\nActive=yes\n"}, "session-3.scope"),
                ("inactive", self.LEADER_ENV, {session: "TTY=tty1\nActive=no\n"}, "session-3.scope")):
            with self.subTest(case=case):
                (rc, out, err), calls = self._run_in_session("plasma", leader_env=leader_env, replies=replies)
                self.assertEqual((rc, out), (-1, ""))
                self.assertIn("launcher (pid 700) is not in the active tty1 login session", err)
                self.assertIn(cgroup, err)
                self.assertFalse(any(call.startswith("sudo") for call in calls), calls)

    def test_run_in_session_reports_a_timeout_at_any_step(self):
        self._use_spec("plasma")
        steps = [(0, "700\n", ""), (0, "launcher\n0::/session-3.scope\n", ""), (0, "XDG_SESSION_ID=3\0", ""),
                 (0, "TTY=tty1\nActive=yes\n", ""), (0, "wayland-1\n", "")]
        for done in (0, len(steps)):
            with self.subTest(done=done), \
                    mock.patch("vmtest.ssh", side_effect=[*steps[:done], subprocess.TimeoutExpired("ssh", 9)]) as ssh_mock:
                self.assertEqual(vmtest.run_in_session("true", timeout=9), (-1, "", "timed out after 9s"))
                self.assertEqual([call.kwargs["timeout"] for call in ssh_mock.call_args_list], [9] * (done + 1))

    def test_wait_proc_stops_at_its_deadline_when_ssh_hangs(self):
        self._use_spec("plasma")
        # The first deadline cuts short a retry sleep, the second a hung SSH attempt.
        for limit in (18.5, 22.5):
            with self.subTest(limit=limit):
                def hung_ssh(cmd, timeout=600):
                    self.assertEqual(cmd, f"pgrep -u {vmtest.USER} -x plasmashell")
                    self.assertGreater(timeout, 0)
                    self.assertLessEqual(timeout, limit - clock.now)
                    clock.now += timeout
                    raise subprocess.TimeoutExpired(cmd, timeout)

                with _stub_clock() as clock, mock.patch("vmtest.ssh", side_effect=hung_ssh):
                    self.assertFalse(vmtest.wait_proc("plasmashell", limit=limit))
                self.assertEqual(clock.now, limit)

    def test_session_checks_covers_wayland_and_lxqt(self):
        self._use_spec("plasma")
        qmp = mock.MagicMock(login_start=LOGIN_START)
        pkcheck_calls = 0
        session = _FakeSession("plasma", "wayland", "ok")

        def plasma_ssh(cmd, timeout=600, stdin=None):
            nonlocal pkcheck_calls
            if "loginctl list-sessions" in cmd:
                self.assertIn(SHOW_SESSION, cmd)
                return (0, "TTY=tty1\nService=login\nActive=yes\n", "")
            if "XDG_SESSION_TYPE=wayland" in cmd:
                return (0, "", "")
            if cmd == "pgrep -x Xorg":
                return (1, "", "")
            if "ksecretd --pam-login" in cmd:
                return (0, "42\n", "")
            if "/org/freedesktop/secrets/collection/kdewallet org.freedesktop.Secret.Collection Locked" in cmd:
                return (0, "b false\n", "")
            if "--check-keyring kwallet" in cmd:
                return (0, "collection 'kdewallet' is unlocked\n", "")
            if "pkcheck" in cmd:
                pkcheck_calls += 1
                return (0, "rc=124\n" if pkcheck_calls >= 2 else "rc=2\n", "")
            if "grep -E 'polkit|policykit|lxpolkit'" in cmd:
                return (0, "polkit-kde-authentication-agent-1\n", "")
            if "systemctl --user" in cmd:
                return session.user_manager(cmd)
            if "--doctor" in cmd:
                return _doctor_reply(cmd, "plasma")
            if "/lightxdm/startx-attempts" in cmd:
                return ONE_START
            raise AssertionError(f"unexpected plasma session_checks cmd: {cmd}")

        with mock.patch("vmtest.wait_proc", return_value=True), \
                mock.patch("vmtest.ssh", side_effect=plasma_ssh), \
                mock.patch("vmtest.run_in_session", side_effect=session.run_in_session), \
                mock.patch("vmtest.time.sleep"):
            vmtest.session_checks("login1", qmp)

        self.assertTrue(all(r.startswith("PASS: plasma: ") for r in vmtest.results), vmtest.results)
        self.assertEqual(len(vmtest.results), 17)
        qmp.checked_cmd.assert_called_once_with(
            "screendump", filename=os.path.join(vmtest.RUN, "login1.png"), format="png"
        )

        self._use_spec("lxqt")
        qmp.reset_mock()
        waited_procs = []
        session = _FakeSession("lxqt", "x11", "ok")

        def fake_wait_proc(name, limit=240):
            waited_procs.append(name)
            return True

        def lxqt_ssh(cmd, timeout=600, stdin=None):
            if "session.conf" in cmd:
                return (0, "[General]\nwindow_manager=/usr/bin/openbox\n", "")
            if "loginctl list-sessions" in cmd:
                self.assertIn(SHOW_SESSION, cmd)
                return (0, "TTY=tty1\nService=login\nActive=yes\n", "")
            if "XDG_SESSION_TYPE=x11" in cmd:
                return (0, "", "")
            if cmd == "pgrep -x Xorg":
                return (0, "99\n", "")
            if "/org/freedesktop/secrets/collection/login org.freedesktop.Secret.Collection Locked" in cmd:
                return (0, "b false\n", "")
            if "--check-keyring gnome" in cmd:
                return (0, "collection 'login' is unlocked\n", "")
            if "pkcheck" in cmd:
                return (0, "rc=124\n", "")
            if "grep -E 'polkit|policykit|lxpolkit'" in cmd:
                return (0, "lxqt-policykit-agent\n", "")
            if "systemctl --user" in cmd:
                return session.user_manager(cmd)
            if "--doctor" in cmd:
                return _doctor_reply(cmd, "lxqt")
            if "/lightxdm/startx-attempts" in cmd:
                return ONE_START
            raise AssertionError(f"unexpected lxqt cmd: {cmd}")

        with mock.patch("vmtest.wait_proc", side_effect=fake_wait_proc), \
                mock.patch("vmtest.ssh", side_effect=lxqt_ssh), \
                mock.patch("vmtest.run_in_session", side_effect=session.run_in_session), \
                mock.patch("vmtest.time.sleep"):
            vmtest.session_checks("login1", qmp)

        qmp.type.assert_not_called()
        self.assertEqual(waited_procs, ["lxqt-session", "lxqt-panel", "openbox"])
        self.assertTrue(all(r.startswith("PASS: lxqt: ") for r in vmtest.results), vmtest.results)

    def test_autologin_requires_an_active_tty1_login_in_one_session(self):
        self._use_spec("xfce+autologin")
        qmp = mock.Mock(login_start=LOGIN_START)
        session = _FakeSession("xfce", "x11", "skip")

        def autologin_ssh(cmd, timeout=600, stdin=None):
            if "Secret" in cmd or "--check-keyring" in cmd or "ksecretd" in cmd:
                raise AssertionError(f"autologin must skip keyring checks: {cmd}")
            if "loginctl list-sessions" in cmd:
                self.assertIn(SHOW_SESSION, cmd)
                return (0, sessions, "")
            if "XDG_SESSION_TYPE=x11" in cmd or cmd == "pgrep -x Xorg":
                return (0, "", "")
            if "pkcheck" in cmd:
                return (0, "rc=124\n", "")
            if "grep -E 'polkit|policykit|lxpolkit'" in cmd:
                return (0, "polkit-gnome-authentication-agent-1\n", "")
            if "systemctl --user" in cmd:
                return session.user_manager(cmd)
            if "--doctor" in cmd:
                return _doctor_reply(cmd, "xfce")
            if "/lightxdm/startx-attempts" in cmd:
                return ONE_START
            raise AssertionError(f"unexpected autologin cmd: {cmd}")

        with mock.patch("vmtest.wait_proc", return_value=True), \
                mock.patch("vmtest.ssh", side_effect=autologin_ssh), \
                mock.patch("vmtest.run_in_session", side_effect=session.run_in_session), \
                mock.patch("vmtest.time.sleep"):
            sessions = ("Active=yes\nTTY=pts/0\nService=sshd\n\n"
                        "Service=login\nActive=yes\nTTY=tty1\n\n"
                        "TTY=tty2\nService=login\nActive=no\n")
            vmtest.session_checks("login1", qmp, autologin=True)
            self.assertTrue(all(r.startswith("PASS: xfce+autologin: ") for r in vmtest.results), vmtest.results)
            self.assertEqual(len(vmtest.results), 14)

            sessions = "TTY=tty1\nService=login\nActive=no\n\nService=login\nActive=yes\n"
            vmtest.session_checks("login2", qmp, autologin=True)
        self.assertIn(f"FAIL: xfce+autologin: login2: {vmtest.USER} has an active TTY1 login session "
                      f"without typing a password ({sessions.strip()})", vmtest.results)
        self.assertEqual(sum("login2: " in r and "--verify-session" in r for r in vmtest.results), 2)

    def _xfce_login1_results(self, replies):
        """Return the --verify-session results of an XFCE login1 and its fake session; replies override commands."""
        self._use_spec("xfce")
        session = _FakeSession("xfce", "x11", "ok")

        def run_in_session(cmd):
            option = cmd.removeprefix(f"{vmtest.INSTALLER} --verify-session")
            return replies[option] if option in replies else session.run_in_session(cmd)

        def ssh(cmd, timeout=600, stdin=None):
            return session.user_manager(cmd) if "systemctl --user" in cmd else (0, "", "")

        with mock.patch("vmtest.wait_proc", return_value=True), mock.patch("vmtest.time.sleep"), \
                mock.patch("vmtest.ssh", side_effect=ssh), \
                mock.patch("vmtest.run_in_session", side_effect=run_in_session):
            vmtest.session_checks("login1", mock.Mock())
        results = [r for r in vmtest.results if "--verify-session" in r]
        self.assertEqual(len(results), 5)
        return results, session

    def test_session_checks_fails_on_a_wrong_verify_session_report(self):
        def report(**changes):
            document = _verify_session_report("xfce", "x11", "ok")
            for item in document["checks"]:
                item["status"] = changes.pop(item["name"], item["status"])
            document["session"].update(changes.pop("session", {}))
            return json.dumps({**document, **changes})

        for reply, detail in (
            ((0, "no json", ""), "rc=0, unusable report: JSONDecodeError("),
            ((-1, "", "no process of tester on tty1"), "; no process of tester on tty1)"),
            ((0, "[]", ""), "unusable report: TypeError("),
            ((0, "{}", ""), "unusable report: KeyError('checks')"),
            ((1, report(), ""), "(exit status: got 1, expected 0)"),
            ((0, report(ok=1), ""), "(ok is true: got False, expected True)"),
            ((0, report(status="fail"), ""), "(status: got 'fail', expected 'pass')"),
            ((0, report(failures=1), ""), "(failures: got 1, expected 0)"),
            ((0, report(failures=False), ""), "(failures: got False, expected 0)"),
            ((0, report(failures=0.0), ""), "(failures: got 0.0, expected 0)"),
            ((0, report(session={"tty": "tty2"}), ""), "(session.tty: got 'tty2', expected 'tty1')"),
            ((0, report(session={"type": "tty"}), ""), "(session.type: got 'tty', expected 'x11')"),
            ((0, report(session={"expected_type": None}), ""), "(session.expected_type: got None, expected 'x11')"),
            ((0, report(tty="skip"), ""), "(tty: got 'skip', expected 'ok')"),
            ((0, report(type="skip"), ""), "(type: got 'skip', expected 'ok')"),
            ((0, report(power_off="skip"), ""), "(power_off: got 'skip', expected 'ok')"),
            ((0, report(activation_display="skip"), ""), "(activation_display: got 'skip', expected 'ok')"),
            ((0, report(keyring="skip"), ""), "(keyring: got 'skip', expected 'ok')"),
            ((0, report(gpg_agent_display="fail"), ""), "(gpg_agent_display: got 'fail', expected 'ok' or 'skip')"),
        ):
            with self.subTest(detail=detail):
                results, _ = self._xfce_login1_results({" --json": reply})
                self.assertEqual([r[:4] for r in results], ["PASS", "FAIL", "PASS", "PASS", "FAIL"])
                self.assertIn(detail, results[1])

    def test_session_checks_fails_when_an_autologin_report_has_another_keyring_status(self):
        self._use_spec("xfce+autologin")
        for status in ("ok", "fail"):
            with self.subTest(status=status):
                vmtest.results.clear()
                session = _FakeSession("xfce", "x11", status)

                def ssh(cmd, timeout=600, stdin=None):
                    return session.user_manager(cmd) if "systemctl --user" in cmd else (0, "", "")

                with mock.patch("vmtest.wait_proc", return_value=True), mock.patch("vmtest.time.sleep"), \
                        mock.patch("vmtest.ssh", side_effect=ssh), \
                        mock.patch("vmtest.run_in_session", side_effect=session.run_in_session):
                    vmtest.session_checks("login2", mock.Mock(), autologin=True)
                report = [r for r in vmtest.results if "--verify-session --json" in r]
                self.assertEqual(len(report), 1)
                self.assertIn(f"(keyring: got {status!r}, expected 'skip')", report[0])

    def test_session_checks_names_the_installed_command_in_the_package_lane(self):
        for spec, tool in (("plasma", "install.sh"), ("plasma+package", "lightxdm-install")):
            with self.subTest(spec=spec):
                self._use_spec(spec)
                vmtest.results.clear()
                with mock.patch("vmtest.wait_proc", return_value=True), mock.patch("vmtest.time.sleep"), \
                        mock.patch("vmtest.ssh", return_value=(0, "", "")), \
                        mock.patch("vmtest.run_in_session", return_value=(0, "", "")) as run:
                    vmtest.session_checks("login3", mock.Mock())
                run.assert_any_call(f"{vmtest.INSTALLER} --verify-session")
                self.assertIn(f"PASS: {spec}: login3: {tool} --verify-session exits 0", vmtest.results)

    def test_session_checks_fails_on_wrong_sync_env_output_and_restores_the_display(self):
        repair = "dbus-update-activation-environment --systemd DISPLAY"
        for option, reply, failed in (
            ("", (1, "Power-off: fail\n", ""), [0]),
            (" --sync-env --dry-run", (0, f"would run: {repair}\n", ""), [2]),
            (" --sync-env --dry-run", (1, "", ""), [2]),
            # The fake manager keeps the variable unset, so the report after the failed sync fails as well.
            (" --sync-env", (1, f"synced: activation_display ({repair})\n", ""), [3, 4]),
            (" --sync-env", (0, "", ""), [3, 4]),
        ):
            with self.subTest(option=option, reply=reply):
                results, session = self._xfce_login1_results({option: reply})
                self.assertEqual([i for i, r in enumerate(results) if r.startswith("FAIL")], failed)
                self.assertEqual(session.manager["DISPLAY"], ":0")

    def test_session_checks_fails_when_the_dry_run_changes_the_user_manager(self):
        # The replies to show-environment, unset-environment and the show-environment after the dry run.
        shown = (0, "DISPLAY=:0\n", "")
        for after in (shown, subprocess.TimeoutExpired("show-environment", 600)):
            with self.subTest(after=after):
                with mock.patch.object(_FakeSession, "user_manager", side_effect=[shown, (0, "", ""), after]):
                    results, _ = self._xfce_login1_results({" --sync-env --dry-run": (
                        1, "would run: dbus-update-activation-environment --systemd DISPLAY\n", ""),
                        " --sync-env": (0, "synced: activation_display (...)\n", "")})
                self.assertEqual([r[:4] for r in results], ["PASS", "PASS", "FAIL", "PASS", "PASS"])

    def test_session_checks_fails_on_a_wrong_doctor_result(self):
        self._use_spec("xfce")
        prose, report = "Doctor: PASS\n\n", _doctor_report("xfce")
        failed = {"name": "PAM login", "status": "fail", "detail": "line missing"}

        def results(prose_reply, json_reply):
            def ssh(cmd, timeout=600, stdin=None):
                if "--doctor" not in cmd:
                    return (0, "", "")
                reply = json_reply if "--json" in cmd else prose_reply
                if reply is None:
                    raise subprocess.TimeoutExpired(cmd, timeout)
                return (*reply, "")

            vmtest.results.clear()
            with mock.patch("vmtest.wait_proc", return_value=True), mock.patch("vmtest.time.sleep"), \
                    mock.patch("vmtest.ssh", side_effect=ssh), \
                    mock.patch("vmtest.run_in_session", return_value=(0, "", "")):
                vmtest.session_checks("login2", mock.Mock())
            return [r for r in vmtest.results if "--doctor" in r]

        self.assertEqual([r[:4] for r in results((0, prose), (0, json.dumps(report)))], ["PASS", "PASS"])
        with open(os.path.join(vmtest.RUN, "driver.log"), encoding="utf-8") as f:
            self.assertIn("login2: --doctor warning: Keymap: no console keymap\n", f.read())
        for reply, detail in (
            ((1, prose), "(rc=1, Doctor: PASS)"),
            ((0, "Doctor: PASS\nDoctor: FAIL (1 issue(s) found above)\n"), "(rc=0, Doctor: FAIL (1 issue(s) found above))"),
            ((0, ""), "(rc=0, no output)"),
            (None, "(rc=-1, timed out after 600s)"),
        ):
            with self.subTest(prose=reply):
                prose_result, json_result = results(reply, (0, json.dumps(report)))
                self.assertEqual((prose_result[:4], json_result[:4]), ("FAIL", "PASS"))
                self.assertIn(detail, prose_result)
        for reply, detail in (
            ((1, json.dumps(report)), "(rc=1, healthy=True, issues=0, de='xfce', failed checks: [])"),
            ((0, json.dumps({**report, "healthy": 1})), "healthy=1,"),
            ((0, json.dumps({**report, "issues": 1})), "issues=1,"),
            ((0, json.dumps({**report, "issues": False})), "issues=False,"),
            ((0, json.dumps({**report, "issues": 0.0})), "issues=0.0,"),
            ((0, json.dumps({**report, "de": "lxqt"})), "de='lxqt',"),
            ((0, json.dumps({**report, "checks": [failed]})), "failed checks: ['PAM login: line missing']"),
            ((0, "no json"), "(rc=0, unusable report: JSONDecodeError("),
            ((0, "{}"), "unusable report: KeyError('checks')"),
            ((0, "[]"), "unusable report: TypeError("),
            (None, "; timed out after 600s)"),
        ):
            with self.subTest(json=reply):
                prose_result, json_result = results((0, prose), reply)
                self.assertEqual((prose_result[:4], json_result[:4]), ("PASS", "FAIL"))
                self.assertIn(detail, json_result)

    def _fail_path_run(self, tag, replies):
        """Return the FAIL results and ssh commands of session_checks() on a passing Plasma guest with replies changed."""
        self._use_spec("plasma")
        session = _FakeSession("plasma", "wayland", "ok")
        commands = []

        def run_in_session(cmd, timeout=600):
            option = cmd.removeprefix(f"{vmtest.INSTALLER} ")
            return replies[option] if option in replies else session.run_in_session(cmd)

        def plasma_ssh(cmd, timeout=600, stdin=None):
            commands.append(cmd)
            if "loginctl list-sessions" in cmd:
                self.assertIn(SHOW_SESSION, cmd)
                return (0, "TTY=tty1\nService=login\nActive=yes\n", "")
            if "XDG_SESSION_TYPE=wayland" in cmd or "ksecretd --pam-login" in cmd:
                return (0, "", "")
            if cmd == "pgrep -x Xorg":
                return (1, "", "")
            if "/org/freedesktop/secrets/collection/kdewallet org.freedesktop.Secret.Collection Locked" in cmd:
                return (0, "b false\n", "")
            if "--check-keyring kwallet" in cmd:
                return (0, "collection 'kdewallet' is unlocked\n", "")
            if "pkcheck" in cmd:
                return (0, "rc=124\n", "")
            if "grep -E 'polkit|policykit|lxpolkit'" in cmd:
                return (0, "polkit-kde-authentication-agent-1\n", "")
            if "systemctl --user" in cmd:
                return session.user_manager(cmd)
            if "--doctor" in cmd:
                passing = _doctor_reply(cmd, "plasma")
                return replies.get("--doctor --json" if "--json" in cmd else "--doctor", passing)
            if "/lightxdm/startx-attempts" in cmd:
                return ONE_START
            raise AssertionError(f"unexpected fail-path cmd: {cmd}")

        with mock.patch("vmtest.wait_proc", return_value=True), mock.patch("vmtest.time.sleep"), \
                mock.patch("vmtest.ssh", side_effect=plasma_ssh), \
                mock.patch("vmtest.run_in_session", side_effect=run_in_session):
            vmtest.session_checks(tag, mock.Mock(login_start=LOGIN_START), autologin=False)
        return [r for r in vmtest.results if r.startswith("FAIL:")], commands

    def test_session_checks_fail_path_verify_session_not_json(self):
        fails, _ = self._fail_path_run("login2", {"--verify-session --json": (0, "not json\n", "")})
        self.assertEqual(len(fails), 1, fails)
        self.assertRegex(fails[0], r"^FAIL: plasma: login2: --verify-session --json reports a passing wayland session "
                                   r"on tty1 \(rc=0, unusable report: JSONDecodeError\(.*; not json\)$")

    def test_session_checks_fail_path_verify_session_nonzero_exit(self):
        report = _verify_session_report("plasma", "wayland", "ok")
        fails, _ = self._fail_path_run("login2", {"--verify-session --json": (1, json.dumps(report), "")})
        self.assertEqual(fails, ["FAIL: plasma: login2: --verify-session --json reports a passing wayland session "
                                 "on tty1 (exit status: got 1, expected 0)"])

    def test_session_checks_fail_path_password_login_keyring_fail(self):
        report = _verify_session_report("plasma", "wayland", "fail")
        report.update(ok=False, status="fail", failures=1)
        fails, _ = self._fail_path_run("login2", {"--verify-session --json": (1, json.dumps(report), "")})
        self.assertEqual(fails, ["FAIL: plasma: login2: --verify-session --json reports a passing wayland session "
                                 "on tty1 (keyring: got 'fail', expected 'ok')"])

    def test_session_checks_fail_path_sync_env_failure_restores_display(self):
        output = ("sync failed: activation_display (dbus-update-activation-environment --systemd WAYLAND_DISPLAY; "
                  "exited 1)")
        fails, commands = self._fail_path_run("login1", {
            "--verify-session --sync-env": (1, f"{output}\n", ""),
            # The report after the sync passes here, so only the check of the sync itself can fail.
            "--verify-session --json": (0, json.dumps(_verify_session_report("plasma", "wayland", "ok")), ""),
        })
        self.assertEqual(fails, ["FAIL: plasma: login1: --verify-session --sync-env repairs WAYLAND_DISPLAY "
                                 f"in the user manager (rc=1, {output})"])
        self.assertEqual([cmd.partition("systemctl --user ")[2] for cmd in commands if "set-environment" in cmd],
                         ["unset-environment WAYLAND_DISPLAY", "set-environment WAYLAND_DISPLAY=wayland-0"])

    def test_session_checks_fail_path_doctor_issue(self):
        output = "PAM login: FAIL (line missing)\nDoctor: FAIL (1 issue(s) found above)\n"
        fails, _ = self._fail_path_run("login2", {"--doctor": (1, output, "")})
        self.assertEqual(fails, ["FAIL: plasma: login2: install.sh --doctor reports Doctor: PASS "
                                 "(rc=1, Doctor: FAIL (1 issue(s) found above))"])

    def test_session_checks_fail_path_doctor_json_fail_check(self):
        report = _doctor_report("plasma")
        report.update(healthy=False, status="fail", issues=1, warnings=0,
                      summary="Doctor: FAIL (1 issue(s) found above)", checks=[
                          {"name": "PAM login", "status": "fail", "detail": "line missing"}])
        fails, _ = self._fail_path_run("login2", {"--doctor --json": (1, json.dumps(report), "")})
        self.assertEqual(fails, ["FAIL: plasma: login2: --doctor --json reports a healthy plasma setup "
                                 "(rc=1, healthy=False, issues=1, de='plasma', failed checks: ['PAM login: line missing'])"])

    def _login2_fails(self, spec, answers=None, gpg_status="skip", agent=""):
        """Return the FAIL results of session_checks("login2") for a spec; answers replace single replies.

        gpg_status is gpg_agent_display in the --json report, agent the output of the in-session gpg-agent command.
        """
        self._use_spec(spec)
        session = _FakeSession(vmtest.TARGET, vmtest.SESSION_TYPE, "ok")

        def run_in_session(cmd, timeout=600):
            if "gpg-connect-agent" in cmd:
                return (0, agent, "")
            rc, out, err = session.run_in_session(cmd)
            return (rc, out.replace('"skip"', f'"{gpg_status}"'), err)  # no other check of this report is "skip"

        guest = _LaneGuest(_session_replies(session), answers)
        with mock.patch("vmtest.wait_proc", return_value=True), mock.patch("vmtest.time.sleep"), \
                mock.patch("vmtest.ssh", guest), \
                mock.patch("vmtest.run_in_session", side_effect=run_in_session):
            vmtest.session_checks("login2", mock.Mock(login_start=LOGIN_START))
        return [r for r in vmtest.results if not r.startswith("PASS:")]

    def test_session_checks_fail_path_one_wrong_answer(self):
        locked, backend = "org.freedesktop.Secret.Collection Locked", "--check-keyring"
        agent = "a polkit authentication agent answers in the session (polkit-gnome-authentication-agent-1)"
        for spec, key, reply, name in (
            ("xfce", "XDG_SESSION_TYPE=x11", (1, "", ""), "xfwm4 runs with XDG_SESSION_TYPE=x11"),
            ("xfce", "pgrep -x Xorg", (1, "", ""), "Xorg server runs"),
            ("xfce", "pgrep -x Xorg", (255, "", ""), "Xorg server runs"),
            ("xfce", locked, (0, "b true\n", ""), "keyring collection 'login' is unlocked without a prompt"),
            ("xfce", locked, (1, "", "Failed to get property\n"), "keyring collection 'login' is unlocked without a prompt"),
            ("xfce", backend, (1, "collection 'login' is unlocked\n", ""),
             "--check-keyring reports collection 'login' as unlocked"),
            ("xfce", backend, (0, "", ""), "--check-keyring reports collection 'login' as unlocked"),
            ("xfce", "pkcheck", (0, "rc=2\n", ""), agent),
            ("xfce", "pkcheck", (0, "rc=127\n", ""), agent),
            ("plasma", "pgrep -x Xorg", (0, "99\n", ""), "no Xorg server (Xwayland only)"),
            ("plasma", "pgrep -x Xorg", (255, "", ""), "no Xorg server (Xwayland only)"),
            ("plasma", "ksecretd --pam-login", (1, "", ""), "ksecretd was started by PAM"),
            ("lxqt", "/.config/lxqt/session.conf", (0, "[General]\n", ""),
             "LXQt window manager (none saved) runs for tester"),
        ):
            with self.subTest(spec=spec, key=key, reply=reply):
                fails = self._login2_fails(spec, {key: reply})
                self.assertEqual(len(fails), 1, fails)
                self.assertTrue(fails[0].startswith(f"FAIL: {spec}: login2: {name}"), fails)

    def test_session_checks_login_shell(self):
        name = "login2: zsh started the TTY1 session"
        key = ("tr '\\0' '\\n' < /proc/$(pgrep -o -u tester -t tty1)/environ | "
               "grep -Fx LIGHTXDM_VM_LOGIN_SHELL=zsh")
        self.assertEqual(self._login2_fails("xfce+zsh", {key: (0, "LIGHTXDM_VM_LOGIN_SHELL=zsh\n", "")}), [])
        self.assertIn(f"PASS: xfce+zsh: {name}", vmtest.results)
        self.assertEqual(self._login2_fails("xfce+zsh", {key: (1, "", "")}), [f"FAIL: xfce+zsh: {name} (rc=1, )"])

    def test_session_checks_needs_exactly_one_start_of_the_session(self):
        missing = "cat: /home/tester/.local/state/lightxdm/startx-attempts: No such file or directory"
        for reply, detail in (((0, "1766500000\n1766500002\n", ""), "rc=0, 1766500000 1766500002"),
                              ((0, "1700000000\n", ""), "rc=0, 1700000000"),
                              ((0, "invalid\n", ""), "rc=0, invalid"),
                              ((0, "", ""), "rc=0, "),
                              ((1, "1766500000\n", "cat: read error\n"), "rc=1, 1766500000 cat: read error"),
                              ((1, "", f"{missing}\n"), f"rc=1, {missing}")):
            with self.subTest(reply=reply):
                self.assertEqual(self._login2_fails("xfce", {"/lightxdm/startx-attempts": reply}),
                                 [f"FAIL: xfce: login2: the session started once ({detail})"])

    AGENT_SOCKET = "/run/user/1000/gnupg/S.gpg-agent.ssh"

    def _gpg_login2_fails(self, session=":0", agent=":0", used=AGENT_SOCKET, output=None, status="ok"):
        """Run login2 of xfce+gpg; session and agent are the two display names, used is xfwm4's SSH_AUTH_SOCK."""
        if output is None:
            output = (f"{self.AGENT_SOCKET}\n{session}\nD TERM=linux\n\nD DISPLAY={agent}\n\n"
                      "D XAUTHORITY=/home/tester/.Xauthority\n\nOK\n")
        key = "tr '\\0' '\\n' < /proc/$(pgrep -u tester -x xfwm4 | head -1)/environ | grep ^SSH_AUTH_SOCK="
        return self._login2_fails("xfce+gpg", {key: (0, f"SSH_AUTH_SOCK={used}\n", "")}, status, output)

    def test_session_checks_gpg_requires_agent_display(self):
        self.assertEqual(self._gpg_login2_fails(status="skip"), [
            "FAIL: xfce+gpg: login2: --verify-session --json reports a passing x11 session on tty1 "
            "(gpg_agent_display: got 'skip', expected 'ok')"])
        self.assertEqual(self._login2_fails("xfce"), [])

    def test_session_checks_gpg_waits_for_the_wayland_display(self):
        name = "plasma+gpg: login2: gpg-agent startup env has the session WAYLAND_DISPLAY"
        output = f"{self.AGENT_SOCKET}\nwayland-0\nD WAYLAND_DISPLAY=wayland-0\n\nOK\n"
        old, new = "D WAYLAND_DISPLAY=wayland-1\0\nOK\n", "D WAYLAND_DISPLAY=wayland-0\0\nOK\n"
        for replies, failed in (([new], 0), ([old, new], 0), (["DISPLAY=:1\n"] * 6, 1), ([old] * 6, 1)):
            with self.subTest(replies=replies):
                left = iter(replies)
                fails = self._login2_fails("plasma+gpg", {
                    "gpg-connect-agent": lambda cmd, stdin, left=left: (0, next(left), ""),
                    "grep ^SSH_AUTH_SOCK=": (0, f"SSH_AUTH_SOCK={self.AGENT_SOCKET}\n", ""),
                }, "ok", output)
                self.assertEqual([line.partition(" (")[0] for line in fails], [f"FAIL: {name}"] * failed)
                self.assertEqual(f"PASS: {name}" in vmtest.results, not failed)
                self.assertEqual(list(left), [])

    def test_session_checks_gpg_compares_socket_and_display(self):
        socket_check = "login2: xfwm4 has gpg-agent's SSH socket in SSH_AUTH_SOCK"
        display_check = "login2: gpg-agent's startup DISPLAY names the session's display"
        for session, agent in ((":0", ":0"), (":0", ":0.0"), (":0.0", ":0")):
            with self.subTest(session=session, agent=agent):
                self.assertEqual(self._gpg_login2_fails(session, agent), [])
                for name in (socket_check, display_check):
                    self.assertIn(f"PASS: xfce+gpg: {name}", vmtest.results)
        no_socket = "\n:0\nD DISPLAY=:0\n\nOK\n"
        for change, failed in (
            ({"used": "/home/tester/.ssh/agent/s.1"}, [socket_check]),
            ({"used": "", "output": no_socket}, [socket_check]),
            ({"agent": ":1"}, [display_check]),
            ({"agent": ":01"}, [display_check]),
            ({"session": "", "agent": ""}, [display_check]),
            ({"output": ""}, [socket_check, display_check]),
        ):
            with self.subTest(change=change):
                fails = self._gpg_login2_fails(**change)
                self.assertEqual([line.partition(" (")[0] for line in fails], [f"FAIL: xfce+gpg: {name}" for name in failed])

        # On Wayland the socket's whole name counts, and DISPLAY is Xwayland's.
        for agent, failed in (("wayland-1", 0), ("wayland-1.0", 1)):
            with self.subTest(agent=agent):
                self._use_spec("plasma+gpg")
                output = f"{self.AGENT_SOCKET}\nwayland-1\nD DISPLAY=:1\n\nD WAYLAND_DISPLAY={agent}\n\nOK\n"
                with mock.patch("vmtest.run_in_session", return_value=(0, output, "")), \
                        mock.patch("vmtest.ssh", return_value=(0, f"SSH_AUTH_SOCK={self.AGENT_SOCKET}\n", "")):
                    vmtest.gpg_session_checks("login2")
                self.assertEqual([r[:4] for r in vmtest.results], ["PASS", "FAIL" if failed else "PASS"])

    def _run_session_checks(self, session, tag):
        """Run the real session_checks(), wait_proc() included, on a passing guest for session; return that guest."""
        guest = _LaneGuest({**_session_replies(session), "pgrep -u ": (0, "100\n", "")})
        with mock.patch("vmtest.ssh", guest), _stub_clock(), \
                mock.patch("vmtest.run_in_session", side_effect=session.run_in_session):
            vmtest.session_checks(tag, mock.Mock(login_start=LOGIN_START))
        return guest

    def _assert_owner_not_named(self, guest):
        self.assertEqual([cmd for cmd, _ in guest.calls if re.search(r"\btester\b", cmd)], [])

    def test_second_user_reaches_guest_commands_and_typed_login(self):
        self._use_spec("xfce")
        boot_ids = iter(("before", "after"))
        guest = _LaneGuest({
            "/random/boot_id": lambda cmd, stdin: (0, next(boot_ids), ""),
            "systemctl is-active getty@tty1": (0, "active\n", ""),
            "readlink /proc/$pid/fd/1": (0, "/dev/tty1\n", ""),
            "": (0, "", ""),
        })
        qmp = mock.Mock()
        with mock.patch("vmtest.ssh", guest), _stub_clock(), \
                vmtest.as_user(vmtest.SECOND_USER, vmtest.SECOND_PASSWORD):
            self.assertTrue(vmtest.wait_proc("xfwm4"))
            vmtest.user_bus("true")
            self.assertEqual(vmtest.launcher_stdout(), "/dev/tty1")
            vmtest.installer_as_user("--status")
            self.assertTrue(vmtest.install_as_user("--de xfce", "install.log"))
            self.assertTrue(vmtest.reboot_and_login(qmp, "login1"))
        self.assertEqual(qmp.type.call_args_list, [mock.call("tester2\n"), mock.call("lightxdm-test2\n")])
        self.assertEqual([cmd for cmd, _ in guest.calls if "install.sh" in cmd], [
            "su - tester2 -s /bin/bash -c 'bash /home/tester2/lightXDM/install.sh --status'",
            "su - tester2 -s /bin/bash -c 'bash /home/tester2/lightXDM/install.sh --de xfce' 2>&1"])
        self._assert_owner_not_named(guest)

    def test_second_user_session_checks_never_name_the_owner(self):
        self._use_spec("plasma")
        with vmtest.as_user(vmtest.SECOND_USER, vmtest.SECOND_PASSWORD):
            guest = self._run_session_checks(_FakeSession("plasma", "wayland", "ok"), "login1")
        self.assertEqual([r for r in vmtest.results if not r.startswith("PASS:")], [])
        self.assertIn("PASS: plasma: login1: plasmashell runs for tester2", vmtest.results)
        self._assert_owner_not_named(guest)

    def test_second_user_ends_with_the_block(self):
        def current():
            return vmtest.USER, vmtest.PASSWORD, vmtest.INSTALLER

        self._use_spec("xfce")
        owner = ("tester", "lightxdm-test", "bash /home/tester/lightXDM/install.sh")
        second = ("tester2", "lightxdm-test2", "bash /home/tester2/lightXDM/install.sh")
        self.assertEqual(current(), owner)
        with vmtest.as_user(vmtest.SECOND_USER, vmtest.SECOND_PASSWORD):
            self.assertEqual(current(), second)
        self.assertEqual(current(), owner)
        with self.assertRaises(RuntimeError), vmtest.as_user(vmtest.SECOND_USER, vmtest.SECOND_PASSWORD):
            raise RuntimeError
        self.assertEqual(current(), owner)

    def test_second_user_tree_copy_reports_failure_and_timeout(self):
        key = "cp -a /home/tester/lightXDM /home/tester2/ && chown -R tester2: /home/tester2/lightXDM"
        name = "xfce: working tree copied for tester2"
        self._use_spec("xfce")
        with mock.patch("vmtest.ssh", _LaneGuest({key: (0, "", "")})):
            self.assertIs(vmtest.copy_tree_for(vmtest.SECOND_USER), True)
        self.assertEqual(vmtest.results, [f"PASS: {name}"])
        for reply, detail in (((1, "", "cp: No space left on device\n"), "rc=1, cp: No space left on device"),
                              (subprocess.TimeoutExpired("ssh", 600), "rc=-1, timed out after 600s")):
            vmtest.results.clear()
            with mock.patch("vmtest.ssh", _LaneGuest({key: reply})):
                self.assertIs(vmtest.copy_tree_for(vmtest.SECOND_USER), False)
            self.assertEqual(vmtest.results, [f"FAIL: {name} ({detail})"])

    def test_second_user_installer_timeout_is_a_failed_result(self):
        self._use_spec("xfce")
        guest = _LaneGuest({"/home/tester2/lightXDM/install.sh": subprocess.TimeoutExpired("ssh", 120)})
        with mock.patch("vmtest.ssh", guest), vmtest.as_user(vmtest.SECOND_USER, vmtest.SECOND_PASSWORD):
            rc, _, err = vmtest.installer_as_user("--status")
            self.assertEqual(rc, -1)
            self.assertIn("timed out after", err)
            self.assertIs(vmtest.install_as_user("--de xfce", "install.log", timeout=120), False)
        self.assertEqual(vmtest.results, ["FAIL: xfce: install.sh --de xfce exits 0 (timed out after 120s)"])

    def test_second_user_credentials_can_be_typed(self):
        for text in (vmtest.SECOND_USER, vmtest.SECOND_PASSWORD):
            self.assertRegex(text, r"\A[a-z0-9-]+\Z")
        self.assertNotEqual(vmtest.SECOND_USER, vmtest.USER)

    def test_custom_session_lane_skips_only_the_agent_probe_for_uwsm(self):
        self._use_spec("budgie+uwsm")
        guest = self._run_session_checks(_FakeSession("labwc", "wayland", "ok"), "login2")
        self.assertEqual([cmd for cmd, _ in guest.calls if "pkcheck" in cmd], [])
        self.assertEqual([r for r in vmtest.results if not r.startswith("PASS:")], [])
        without_probe = list(vmtest.results)
        vmtest.results.clear()
        with mock.patch("vmtest.MODE", ""):
            self._run_session_checks(_FakeSession("labwc", "wayland", "ok"), "login2")
        probe = "PASS: budgie+uwsm: login2: a polkit authentication agent answers in the session"
        self.assertEqual([r for r in vmtest.results if not r.startswith(probe)], without_probe)
        self.assertEqual(len(vmtest.results), len(without_probe) + 1)

        self._use_spec("xfce+custom")
        guest = self._run_session_checks(_FakeSession("openbox", "x11", "ok"), "login2")
        self.assertEqual(sum("pkcheck" in cmd for cmd, _ in guest.calls), 1)
        self.assertEqual([r for r in vmtest.results if not r.startswith("PASS:")], [])

    def test_loginmode_stops_when_the_password_switch_exits_nonzero(self):
        self._use_spec("xfce+loginmode")
        with mock.patch("vmtest.ssh", return_value=(1, "", "owner lock busy")) as ssh_mock:
            vmtest.loginmode_checks(mock.Mock())
        ssh_mock.assert_called_once()
        self.assertEqual(vmtest.results, [
            "FAIL: xfce+loginmode: install.sh --login-mode password --non-interactive --de xfce exits 0 (owner lock busy)",
        ])

    def test_loginmode_reports_failed_password_checks_before_typing_credentials(self):
        self._use_spec("plasma+loginmode")
        qmp = mock.MagicMock()
        getty = "/usr/bin/agetty --autologin tester tty1"
        replies = [
            (0, "", ""),  # the password switch reports success
            (1, "owner UID differs", ""),
            (0, "enabled for tester\n", ""),
            (0, getty + "\n", ""),
            (0, "auth [default=ignore] pam_kwallet5.so\n# session optional pam_kwallet5.so force_run\n", ""),
        ]
        with mock.patch("vmtest.ssh", side_effect=replies):
            vmtest.loginmode_checks(qmp)

        self.assertEqual([r for r in vmtest.results if r.startswith("FAIL")], [
            "FAIL: plasma+loginmode: password: /etc/lightxdm/owner-uid matches the UID of tester (owner UID differs)",
            "FAIL: plasma+loginmode: password: enable-autologin.sh --status reports disabled (enabled for tester)",
            f"FAIL: plasma+loginmode: password: loaded getty@tty1.service ExecStart has no --autologin ({getty})",
            "FAIL: plasma+loginmode: password: /etc/pam.d/login has the pam_kwallet5.so auth and session lines "
            "(missing session optional pam_kwallet5.so force_run)",
        ])
        qmp.type.assert_not_called()

    def test_loginmode_fail_path_one_wrong_answer(self):
        status, getty, pam = "enable-autologin.sh --status", "systemctl show -p ExecStart", "cat /etc/pam.d/login"
        lines = "auth [default=ignore] pam_gnome_keyring.so\nsession optional pam_gnome_keyring.so auto_start\n"
        replies = {"--login-mode password": (0, "", ""), "cmp - /etc/lightxdm/owner-uid": (0, "", ""),
                   status: (0, "disabled\n", ""), getty: (0, "/usr/bin/agetty tty1\n", ""), pam: (0, lines, "")}
        disabled = "enable-autologin.sh --status reports disabled"
        exec_start = "loaded getty@tty1.service ExecStart has no --autologin"
        pam_lines = "/etc/pam.d/login has the pam_gnome_keyring.so auth and session lines"
        for answers, names, login in (
            ({}, [], True),
            ({status: (1, "disabled\n", "")}, [disabled], False),
            ({status: (0, "enabled for tester\n", "")}, [disabled], False),
            ({getty: (1, "/usr/bin/agetty tty1\n", "")}, [exec_start], False),
            ({getty: (0, "\n", "")}, [exec_start], False),
            ({pam: (1, lines, "")}, [pam_lines], True),
        ):
            with self.subTest(answers=answers):
                self._use_spec("xfce+loginmode")
                with mock.patch("vmtest.ssh", _LaneGuest(replies, answers)), \
                        mock.patch("vmtest.reboot_and_login", return_value=False) as login_mock:
                    vmtest.loginmode_checks(mock.Mock())
                self.assertEqual([line.partition(" (")[0] for line in vmtest.results if line.startswith("FAIL:")],
                                 [f"FAIL: xfce+loginmode: password: {name}" for name in names])
                self.assertEqual(login_mock.called, login)

    def test_loginmode_boots_a_preset_user_only_when_the_status_names_it(self):
        lines = "auth [default=ignore] pam_gnome_keyring.so\nsession optional pam_gnome_keyring.so auto_start\n"
        for second, boots in (((0, "disabled\npreset user tester (/x)\n", ""), ["password", "preset-user"]),
                              ((0, "disabled\n", ""), ["password"]),
                              ((0, "disabled\npreset user other (/x)\n", ""), ["password"]),
                              ((1, "disabled\npreset user tester (/x)\n", ""), ["password"])):
            with self.subTest(second=second):
                self._use_spec("xfce+loginmode")
                status = iter([(0, "disabled\n", ""), second])
                guest = _LaneGuest({"--login-mode": (0, "", ""), "cmp - /etc/lightxdm/owner-uid": (0, "", ""),
                                    "enable-autologin.sh --status": lambda cmd, stdin: next(status),
                                    "systemctl show -p ExecStart": (0, "/usr/bin/agetty tty1\n", ""),
                                    "cat /etc/pam.d/login": (0, lines, "")})
                with mock.patch("vmtest.ssh", guest), mock.patch("vmtest.session_checks"), \
                        mock.patch("vmtest.reboot_and_login", side_effect=[True, False]) as login_mock:
                    vmtest.loginmode_checks(mock.Mock())
                self.assertEqual([call.args[1] for call in login_mock.call_args_list], boots)


class MainModeOrchestrationTests(unittest.TestCase):
    def setUp(self):
        self.tmpdir = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmpdir.cleanup)
        self.vm_dir = os.path.join(self.tmpdir.name, "vm")
        self.repo_dir = os.path.join(self.tmpdir.name, "repo")
        os.makedirs(self.vm_dir, exist_ok=True)
        os.makedirs(self.repo_dir, exist_ok=True)
        with open(os.path.join(self.vm_dir, "host_key.pub"), "w", encoding="utf-8") as f:
            f.write("ssh-ed25519 AAAATESTKEY\n")
        self.port = "2231"
        _stub_host_ports(self)

    def _run_lane(self, spec, guest, keep="0", stdout=("/dev/tty1", "socket:[1]"), boots=True, copied=True):
        """Run vmtest.main() for spec on guest; return the ordered steps (commands and login tags) and the FAIL results.

        guest.logins lists the logins and session checks, each with its tag and the account it was for. keep is
        LIGHTXDM_VM_KEEP: only "1" may leave the VM running. guest.autologin lists the autologin flag of each entry of
        guest.logins, guest.prompts what TTY1 asked at each login, and stdout is where the launcher writes after each
        login. boots and copied tell whether SSH answers and whether the working tree arrives.
        """
        guest.logins, guest.autologin, guest.prompts = [], [], []

        def login(qmp, tag, *, autologin=False, preset=False, other=False):
            guest.calls.append((tag, None))
            guest.logins.append(("login", tag, vmtest.USER, vmtest.PASSWORD))
            guest.autologin.append(autologin)
            guest.prompts.append("nothing" if autologin else "the password of another account" if preset and other else
                                 "the password" if preset else "user name and password")
            return True

        def session_checks(tag, qmp, *, autologin=False):
            guest.logins.append(("checks", tag, vmtest.USER, vmtest.PASSWORD))
            guest.autologin.append(autologin)

        with mock.patch("vmtest.boot", return_value=mock.Mock(**{"poll.return_value": None})), \
                mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=boots), \
                mock.patch("vmtest.copy_working_tree", return_value=(copied, "")), \
                mock.patch("vmtest.ssh", guest), \
                mock.patch("vmtest.reboot_and_login", side_effect=login), \
                mock.patch("vmtest.session_checks", side_effect=session_checks), \
                mock.patch("vmtest.launcher_stdout", side_effect=stdout), \
                _stub_clock(), \
                mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": keep}):
            self.assertEqual(vmtest.main([spec, self.repo_dir, self.vm_dir, self.port]), 0)
        steps = [step for step, _ in guest.calls]
        self.assertEqual("systemctl poweroff" in steps, keep != "1", steps)
        return steps, [r for r in vmtest.results if r.startswith("FAIL:")]

    def test_main_lane_checks_both_logins(self):
        def guest(answers=None):
            return _LaneGuest({_as_user(args): (0, "", ""), **_LOGIN_REPLIES, "enable-autologin.sh --status": status},
                              answers)

        for spec, args, autologin, status, prompt in (
                ("xfce", "--de xfce", False, PRESET_STATUS, "the password"),
                ("xfce+autologin", "--no-keyring --autologin --de xfce", True, (0, "enabled for tester\n", ""), "nothing")):
            with self.subTest(spec=spec):
                lane = guest()
                self.assertEqual(self._run_lane(spec, lane)[1], [])
                self.assertEqual([entry[:2] for entry in lane.logins], [
                    ("login", "login1"), ("checks", "login1"), ("login", "login2"), ("checks", "login2")])
                self.assertEqual(lane.autologin, [autologin] * 4)
                self.assertEqual(lane.prompts, [prompt] * 2)
        healthy = ("/dev/tty1", "socket:[1]")
        for answers, stdout, name in (
            ({"enable-autologin.sh --status": (0, "disabled\n", "")}, healthy,
             "enable-autologin.sh --status reports enabled for tester"),
            ({"enable-autologin.sh --status": (1, "enabled for tester\n", "")}, healthy,
             "enable-autologin.sh --status reports enabled for tester"),
            ({"-t lightxdm -o cat": (0, "a line\n", "")}, healthy, "login1: default session has no lightxdm journal entries"),
            ({}, ("socket:[1]", "socket:[1]"), "login1: the default session launcher writes to /dev/tty1"),
            ({"/session-journal'": (1, "", "Permission denied\n")}, healthy, "session-journal marker created as the user"),
            ({}, ("/dev/tty1", "/dev/tty1"), "login2: with session-journal the session launcher writes to a journal stream"),
        ):
            with self.subTest(name=name):
                _, fails = self._run_lane("xfce+autologin", guest(answers), stdout=stdout)
                self.assertEqual([line.partition(" (")[0] for line in fails], [f"FAIL: xfce+autologin: {name}"])

    def test_main_fix_mode_repairs_drift_between_the_two_logins(self):
        for desktop, launcher in (("gnome", ".wayland-session"), ("xfce", ".xinitrc")):
            with self.subTest(desktop=desktop):
                steps, fails = self._run_lane(f"{desktop}+fix", _fix_guest(desktop))
                self.assertEqual(fails, [])
                with open(os.path.join(vmtest.RUN, "fix.log")) as f:
                    self.assertEqual(f.read(), "Session launcher: ok\nDoctor: PASS\n=> Home recovery complete.\n")
                left_out = ("echo sha256=", "cmp /home/", "journalctl ", "/session-journal", "systemctl poweroff")
                self.assertEqual([step for step in steps if not any(part in step for part in left_out)], [
                    _as_user(f"--de {desktop}") + " 2>&1", "bash /home/tester/lightXDM/enable-autologin.sh --status",
                    "login1",
                    f"rm -f /home/tester/{launcher} && {vmtest.STRIP_LIGHTXDM} && {vmtest.STAND_IN_DM}",
                    _as_user("--doctor --json"), _as_user("--fix --dry-run"), _as_user("--fix --non-interactive"),
                    "login2",
                ])

    def _fix_fail_path(self, guest, name):
        """Expect the check called name to be the only failure of gnome+fix, and no login on the broken system."""
        steps, fails = self._run_lane("gnome+fix", guest)
        self.assertEqual(len(fails), 1, fails)
        self.assertTrue(fails[0].startswith(f"FAIL: gnome+fix: fix: {name} ("), fails)
        self.assertNotIn("login2", steps)

    def test_fix_fail_path_drift_not_in_place(self):
        guest = _fix_guest("gnome", {"rm -f /home/tester/.wayland-session && ": (0, "", "")})
        self._fix_fail_path(guest, "launcher, PAM lines and display manager are broken on purpose")

    def test_fix_fail_path_doctor_misses_a_fault(self):
        guest = _fix_guest("gnome", {_as_user("--doctor --json"): _failed_doctor("gnome", "PAM keyring")})
        self._fix_fail_path(guest, "--doctor --json names every fault")

    def test_fix_fail_path_doctor_misses_one_fault(self):
        faults = ("Session launcher", "PAM keyring", "Display managers", "PAM GNOME session type")
        for missed in faults:
            with self.subTest(missed=missed):
                guest = _fix_guest("gnome", {_as_user("--doctor --json"): _failed_doctor(
                    "gnome", *(name for name in faults if name != missed))})
                self._fix_fail_path(guest, "--doctor --json names every fault")

    def test_fix_fail_path_one_wrong_detail(self):
        # Each row gets one detail of one answer wrong; the check that reads it must be the only failure.
        break_key = "rm -f /home/tester/.wayland-session && "
        dry, fix = _as_user("--fix --dry-run"), _as_user("--fix --non-interactive")
        report = _failed_doctor("gnome", "Session launcher", "PAM keyring", "Display managers",
                                "PAM GNOME session type")

        def applied(key, reply):
            """Let the stand-in do what the command does, then answer with reply."""
            def wrong(cmd, stdin):
                guest.replies[key](cmd, stdin)
                return reply
            return wrong

        rows = (
            ("the break command exits 1", break_key, applied(break_key, (1, "", "sed: failed\n")),
             "launcher, PAM lines and display manager are broken on purpose"),
            ("--doctor --json exits 0", _as_user("--doctor --json"), (0, report[1], ""),
             "--doctor --json names every fault"),
            ("--fix --dry-run exits 1", dry, (1, "Fix plan for de=gnome (dry run; no files changed):\n", ""),
             "--fix --dry-run prints the plan and changes nothing"),
            ("--fix --dry-run prints no plan", dry, (0, "", ""), "--fix --dry-run prints the plan and changes nothing"),
            ("--fix exits 1 after Doctor: PASS", fix, applied(fix, (1, "Doctor: PASS\n", "")),
             "--fix --non-interactive ends with Doctor: PASS"),
            ("--fix exits 0 after Doctor: FAIL", fix, applied(fix, (0, "Doctor: FAIL (1 issue(s) found above)\n", "")),
             "--fix --non-interactive ends with Doctor: PASS"),
        )
        for what, key, answer, name in rows:
            with self.subTest(what=what):
                guest = _fix_guest("gnome", {key: answer})
                self._fix_fail_path(guest, name)

    def test_fix_fail_path_dry_run_changes_a_file(self):
        key = _as_user("--fix --dry-run")

        def write(cmd, stdin):
            guest.state["sha256"] = "changed  -"
            return guest.replies[key]

        guest = _fix_guest("gnome", {key: write})
        self._fix_fail_path(guest, "--fix --dry-run prints the plan and changes nothing")

    def test_fix_fail_path_fix_exits_nonzero(self):
        guest = _fix_guest("gnome", {
            _as_user("--fix --non-interactive"): (1, "Doctor: FAIL (1 issue(s) found above)\n", "")})
        self._fix_fail_path(guest, "--fix --non-interactive ends with Doctor: PASS")

    def test_fix_fail_path_repair_is_incomplete(self):
        key = _as_user("--fix --non-interactive")
        for left in ({"launcher": "absent"}, {"pam": "1"}, {"gnome": "0"}, {"dm": "enabled"}, {"getty": "disabled"},
                     {"recorded": False}):
            with self.subTest(left=left):
                def fix(cmd, stdin, left=left):
                    reply = guest.replies[key](cmd, stdin)
                    guest.state.update(left)
                    return reply

                guest = _fix_guest("gnome", {key: fix})
                self._fix_fail_path(guest, "launcher, PAM lines and display manager are repaired")

    def _assert_order(self, steps, markers):
        """Expect each marker in one step, in this order; a step counts for the first marker it holds, or not at all."""
        found = [next((marker for marker in markers if marker in step), None) for step in steps]
        self.assertEqual([marker for marker in found if marker], markers)

    def _shell_lane(self, spec, shell, path, seed):
        guest = _shell_guest(shell)
        steps, fails = self._run_lane(spec, guest)
        self.assertEqual(fails, [])
        self._assert_order(steps, ["usermod -s", f"cat > ~/{path}", "--setup-shell auto", "login1", "login2",
                                   "--setup-shell remove", "--setup-shell auto", "uninstall.sh"])
        self.assertIn(seed, [stdin for _, stdin in guest.calls])

    def test_main_lane_zsh(self):
        self._shell_lane("xfce+zsh", "zsh", ".zprofile", b"export LIGHTXDM_VM_LOGIN_SHELL=zsh\n")
        _, fails = self._run_lane("xfce+zsh", _shell_guest("zsh", {
            "uninstall.sh": subprocess.TimeoutExpired("ssh", 600)}))
        self.assertEqual(fails, ["FAIL: xfce+zsh: uninstall.sh exits 0 (timed out after 600s)"])

    def test_main_lane_fish(self):
        self._shell_lane("plasma+fish", "fish", ".config/fish/config.fish", b"set -gx LIGHTXDM_VM_LOGIN_SHELL fish\n")

    def test_main_lane_gpg(self):
        for desktop, pinentry in (("plasma", "/usr/bin/pinentry-qt"), ("xfce", "/usr/bin/pinentry-gnome3")):
            with self.subTest(desktop=desktop):
                guest = _gpg_guest(desktop)
                steps, fails = self._run_lane(f"{desktop}+gpg", guest)
                self.assertEqual(fails, [])
                self._assert_order(steps, [
                    f"{pinentry} --version", "cat > ~/.gnupg/gpg-agent.conf", "--gpg-replace-pinentry --dry-run'",
                    "--gpg-replace-pinentry'", "login1", "login2", "--setup-gpg remove"])
                self.assertIn(b"pinentry-program /usr/bin/pinentry-tty\n", [stdin for _, stdin in guest.calls])

    def _lane_fail_path(self, spec, guest, name, absent=None):
        """Expect the check called name to be the lane's only failure and no step to hold absent; return that failure."""
        steps, fails = self._run_lane(spec, guest)
        self.assertEqual(len(fails), 1, fails)
        self.assertTrue(fails[0].startswith(f"FAIL: {spec}: {name} ("), fails)
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertRegex(f.read().splitlines()[-1], r"^DONE pass=[0-9]+ fail=1$")
        if absent:
            self.assertEqual([step for step in steps if absent in step], [])
        return fails[0]

    def _assert_every_check_can_fail(self, spec, make_guest, others=None):
        """Expect every check that passes in the healthy run of spec to fail in some run with one wrong answer.

        make_guest(answers) returns the lane's stand-in guest. Each of its replies in turn becomes a failed command;
        others maps a check that needs another wrong answer to the arguments of its run: the guest's answers, or what
        else _run_lane() takes.
        """
        self.assertEqual(self._run_lane(spec, make_guest())[1], [])
        passed = [line.removeprefix("PASS: ") for line in vmtest.results]
        runs = [{"answers": {key: (1, "", "")}} for key in make_guest().replies]
        runs += [run for name, run in {
            "VM boots and answers SSH": {"boots": False},
            "working tree copied into the VM": {"copied": False},
            "login1: the default session launcher writes to /dev/tty1": {"stdout": ("socket:[1]", "socket:[1]")},
            "login2: with session-journal the session launcher writes to a journal stream":
                {"stdout": ("/dev/tty1", "/dev/tty1")},
            **(others or {}),
        }.items() if f"{spec}: {name}" in passed]
        failed = set()
        for run in runs:
            fails = self._run_lane(spec, make_guest(run.pop("answers", None)), **run)[1]
            failed.update(name for name in passed for line in fails if f"{line} (".startswith(f"FAIL: {name} ("))
        self.assertEqual([name for name in passed if name not in failed], [], "checks that no wrong answer fails")

    def test_every_check_of_a_lane_can_fail(self):
        self._seed_packages()

        def recovery(answers=None):
            # _recovery_guest() reads the target and the session type, which vmtest.main() sets later.
            vmtest.configure(vmtest.parse_args(["gnome+recovery", self.repo_dir, self.vm_dir, self.port]))
            guest = _recovery_guest(answers)
            guest.replies.update({_as_user("--no-keyring --autologin --de gnome"): (0, "", ""),
                                  "enable-autologin.sh --status": (0, "enabled for tester\n", ""),
                                  "systemctl poweroff": (0, "", "")})
            return guest

        # Only the first read answers: that one records the files, and the lane stops when it fails.
        shared = iter([_multiuser_guest()(SHARED_SUMS)])
        for spec, make_guest, *others in (
            ("gnome+package", lambda answers=None: _package_guest("gnome", answers)),
            ("xfce+lightdm", _lightdm_guest),
            ("gnome+recovery", recovery),
            ("xfce+custom", lambda answers=None: _custom_guest("custom", answers)),
            ("budgie+uwsm", lambda answers=None: _custom_guest("uwsm", answers)),
            ("xfce+multiuser", _multiuser_guest, {
                # The same wrong answer fails this check after every later step.
                "tester2's install leaves the shared login files unchanged":
                    {"answers": {SHARED_SUMS: lambda cmd, stdin: next(shared, (1, "", ""))}},
            }),
        ):
            with self.subTest(spec=spec):
                self._assert_every_check_can_fail(spec, make_guest, *others)

    def test_lane_checks_fail_path_one_wrong_detail(self):
        # One detail of an answer is wrong; the check that reads it must be the only one to fail (a failed edit of the
        # template fails both checks that compare with it).
        self._seed_packages()

        def failed(_rc, out, err):
            return (1, out, err)

        def accepted(_rc, out, err):
            return (0, out, err)

        def says(out):
            return lambda *_: (0, out, "")

        def without(text):
            return lambda rc, out, err: (rc, out.replace(text, ""), err.replace(text, ""))

        def session(**changes):
            def change(rc, out, err):
                report = json.loads(out)
                report["sessions"][-1].update(changes)
                return (rc, json.dumps(report), err)
            return change

        def listed_twice(rc, out, err):
            report = json.loads(out)
            return (rc, json.dumps({"sessions": report["sessions"] * 2}), err)

        guests = {"gnome+package": lambda: _package_guest("gnome"), "xfce+custom": lambda: _custom_guest("custom"),
                  "budgie+uwsm": lambda: _custom_guest("uwsm"), "xfce+multiuser": _multiuser_guest,
                  "xfce+lightdm": _lightdm_guest}

        package, util_linux = (f"pacman -U --noconfirm /root/{name}.pkg.tar.zst" for name in ("lightxdm", "util-linux"))
        # The turns of lightxdm-update: the user's changes, the hand edit, the merge, the hand edit after it. The PAM
        # greps follow the last three, then --pam-only; the first sum of the session file is the hand edit's own.
        update, pam_only = "'lightxdm-update'", "'lightxdm-install --pam-only --de gnome'"
        lines, blocks = "grep -cE ", "grep -c 'lightXDM: GNOME on TTY1'"
        session_sum = "sha256sum < /home/tester/.wayland-session"
        choices_sum = "sha256sum < /home/tester/.local/state/lightxdm/install-choices"
        post_install = "pacman -U installs lightxdm and prints the post_install note"
        current = "reinstalling lightxdm ends with the quiet login files hook"
        renewed = "reinstalling lightxdm renews an older ~/.bash_profile and names tester last"
        hook = "(2/2) Checking the login files of lightXDM...\n"
        quiet_hook = "reinstalling util-linux runs the lightXDM hook, quiet without login.pacnew"
        reminder = "with /etc/pam.d/login.pacnew waiting, the hook reminds to run lightxdm-update"
        own_edits = "lightxdm-update leaves the edited ~/.wayland-session alone and puts the template beside it"
        own_dm = "lightxdm-update leaves the re-enabled display manager enabled and names the command"
        no_lines = "hand-edit: lightxdm-update leaves out the keyring lines removed by hand and names --pam-only"
        no_block = "hand-edit: lightxdm-update leaves out the GNOME block removed by hand and names --pam-only"
        put_back = "lightxdm-install --pam-only puts lightXDM's PAM lines back and changes nothing else"
        rerun = "lightxdm-update reruns the saved choices"
        removal = "pacman -R removes lightxdm and prints the pre_remove note"

        template = "/home/tester/.config/lightxdm/.xinitrc-openbox"
        source = "# lightXDM source entry: /usr/share/xsessions/openbox.desktop\n"
        install, sums = "--keyring gnome --non-interactive'", "sha256sum /home/tester/"
        listed = "--list-sessions names /usr/share/xsessions/openbox.desktop"
        ready = "--list-sessions --json reports openbox as ready"
        preview = "--install-session --dry-run previews the new template and writes nothing"
        starts = "the template names its session entry and starts the session"
        kept = "a second --install-session keeps the edited template"
        equal = "the launcher equals the template after the second install"
        refused = "--uwsm on an existing template is refused and changes nothing"

        no_rights = "tester2 has neither wheel nor sudo rights"
        uninstalled = "tester2's uninstall.sh ends with Home uninstall complete"
        for spec, key, change, turns, *names in (
            ("gnome+package", package, failed, [1], post_install),
            ("gnome+package", package, without("run as your regular user: lightxdm-install"), [1], post_install),
            ("gnome+package", package, failed, [2], current),
            ("gnome+package", package, without(hook), [2], current),
            ("gnome+package", package, says(hook + "another hook\n"), [2], current),
            ("gnome+package", package, says("lightXDM: unexpected renewal\n" + hook), [2], current),
            ("gnome+package", package, says("==> Run lightxdm-update\n" + hook), [2], current),
            ("gnome+package", "# The package keeps a record of the starts", failed, [], renewed),
            ("gnome+package", package, failed, [3], renewed),
            ("gnome+package", package, without(hook), [3], renewed),
            ("gnome+package", package, without("of tester"), [3], renewed),
            ("gnome+package", package, lambda rc, out, err: (rc, out + "another hook\n", err), [3], renewed),
            ("gnome+package", "cmp -s /home/tester/.bash_profile ", accepted, [1], renewed),
            ("gnome+package", "cmp -s /home/tester/.bash_profile ", failed, [2], renewed),
            ("gnome+package", util_linux, failed, [1], quiet_hook),
            ("gnome+package", util_linux, without("(lightXDM)"), [1], quiet_hook),
            ("gnome+package", util_linux, says("(lightXDM)\nlogin.pacnew is waiting; run lightxdm-update\n"), [1], quiet_hook),
            ("gnome+package", util_linux, without("login.pacnew is waiting"), [2], reminder),
            ("gnome+package", util_linux, without("run lightxdm-update"), [2], reminder),
            ("gnome+package", update, failed, [1], own_edits),
            ("gnome+package", update, without("has your own edits, so --update leaves it alone"), [1], own_edits),
            ("gnome+package", session_sum, says("changed  -\n"), [2], own_edits),
            ("gnome+package", "cmp -s /home/tester/.wayland-session.lightxdm-new ", failed, [], own_edits),
            ("gnome+package", update, without("sudo systemctl disable lxdm.service"), [1], own_dm),
            ("gnome+package", "systemctl is-enabled lxdm.service", says("disabled\n"), [], own_dm),
            ("gnome+package", update, failed, [2], no_lines),
            ("gnome+package", update, without("which has your own edits"), [2], no_lines),
            ("gnome+package", update, without("--pam-only --de gnome,"), [2], no_lines),
            ("gnome+package", lines, says("2\n"), [1], no_lines),
            ("gnome+package", update, without("GNOME session-type block is not in"), [2], no_block),
            ("gnome+package", update, without("--pam-only --de gnome --no-keyring"), [2], no_block),
            ("gnome+package", blocks, says("1\n"), [1], no_block),
            ("gnome+package", update, failed, [3], rerun),
            ("gnome+package", update, without("Updating with the saved choices: --de gnome"), [3], rerun),
            ("gnome+package", pam_only, failed, [], put_back),
            ("gnome+package", lines, says("1\n"), [4], put_back),
            ("gnome+package", blocks, says("0\n"), [4], put_back),
            ("gnome+package", choices_sum, says("changed  -\n"), [2], put_back),
            ("gnome+package", choices_sum, failed, [1], put_back),
            ("gnome+package", choices_sum, failed, [2], put_back),
            ("gnome+package", choices_sum, lambda *_: (1, "", "No such file or directory\n"), [], put_back),
            ("gnome+package", session_sum, says("changed  -\n"), [3], put_back),
            ("gnome+package", "pacman -R ", failed, [], removal),
            ("gnome+package", "pacman -R ", without("run sudo lightxdm-uninstall"), [], removal),
            ("xfce+lightdm", "pacman -Rsp ", says("lightdm-gtk-greeter\nlightdm\nxorg-server\n"), [],
             "removing LightDM would leave xorg-server installed"),
            ("xfce+custom", "--list-sessions'", failed, [], listed),
            ("xfce+custom", "--list-sessions --json'", failed, [], ready),
            ("xfce+custom", "--list-sessions --json'", session(ready=False), [], ready),
            ("xfce+custom", "--list-sessions --json'", session(suggested_id="openbox-2"), [], ready),
            ("xfce+custom", "--list-sessions --json'", listed_twice, [], ready),
            ("xfce+custom", "--keyring gnome --dry-run'", failed, [], preview),
            ("xfce+custom", "--keyring gnome --dry-run'", without("template=create"), [], preview),
            ("xfce+custom", sums, says(""), [1, 2], preview),
            ("xfce+custom", sums, says("changed\n"), [2], preview),
            ("xfce+custom", f"test ! -e {template}", failed, [], preview),
            ("xfce+custom", f"cat {template}", without(source), [1], starts),
            ("xfce+custom", f"cat {template}", says(f"{source}exec /usr/bin/xterm\n"), [1], starts),
            ("xfce+custom", f"cat {template}", says(f"{source}# exec /usr/bin/openbox-session\n"), [1], starts),
            ("xfce+custom", install, failed, [2], kept),
            ("xfce+custom", install, without("Using existing session template"), [2], kept),
            ("xfce+custom", f"cmp {template} ", failed, [], equal),
            ("xfce+custom", f"cat {template}", says(source), [2], equal),
            ("budgie+uwsm", f"--uwsm {install}", accepted, [2], refused),
            ("budgie+uwsm", f"--uwsm {install}", without("--uwsm only shapes a new template"), [2], refused),
            ("budgie+uwsm", sums, says("changed\n"), [5], refused),
            ("budgie+uwsm", "echo '# a line the user wrote' >> ", failed, [], kept, refused),
            ("xfce+multiuser", SHARED_SUMS, failed, [2],
             "tester2's install leaves the shared login files unchanged"),
            ("xfce+multiuser", "id -nG tester2", failed, [], no_rights),
            ("xfce+multiuser", "id -nG tester2", says("tester2 wheel\n"), [], no_rights),
            ("xfce+multiuser", "su - tester2 -s /bin/bash -c 'sudo -n true'", accepted, [], no_rights),
            ("xfce+multiuser", "su - tester -s /bin/bash -c 'sudo -n true'", failed, [], no_rights),
            ("xfce+multiuser", "--pam-only --de xfce --non-interactive'", accepted, [],
             "tester2's --pam-only is refused with the owner message"),
            ("xfce+multiuser", "~/lightXDM/uninstall.sh'", failed, [], uninstalled),
            ("xfce+multiuser", "~/lightXDM/uninstall.sh'", without("Home uninstall complete."), [], uninstalled),
        ):
            with self.subTest(spec=spec, key=key, change=change.__qualname__.split(".")[-1], turns=turns, names=names):
                _, fails = self._run_lane(spec, _change_answer(guests[spec](), key, change, *turns))
                self.assertEqual([line.partition(" (")[0] for line in fails], [f"FAIL: {spec}: {name}" for name in names])

    def test_lane_checks_reject_wrong_guest_answers(self):
        seed = "export LIGHTXDM_VM_LOGIN_SHELL=zsh\n"
        block = "# >>> lightXDM TTY1 auto-start >>>\nexec launcher\n# <<< lightXDM TTY1 auto-start <<<\n"
        hook = "--setup-shell auto wrote one block after the user's line in ~/.zprofile"
        plan = "--setup-gpg auto --dry-run plans the pinentry replacement"
        planned = ("GPG configuration (gnome): would comment out 1 pinentry-program line(s) and add the managed block in "
                   "/home/tester/.gnupg/gpg-agent.conf (/usr/bin/pinentry-gnome3, SSH support)\n")
        for spec, answers, name in (
            ("xfce+zsh", {"getent passwd tester": (0, "tester:x:1000:1000::/home/tester:/usr/bin/bash\n", "")},
             "zsh is the login shell of tester"),
            ("xfce+zsh", {"getent passwd tester": (1, "tester:x:1000:1000::/home/tester:/usr/bin/zsh\n", "")},
             "zsh is the login shell of tester"),
            ("xfce+zsh", {"cat > ~/.zprofile'": (1, "", "Permission denied\n")}, "~/.zprofile seeded as the user"),
            ("xfce+zsh", {"cat /home/tester/.zprofile": (0, seed + "echo between\n" + block, "")}, hook),
            ("xfce+zsh", {"cat /home/tester/.zprofile": (0, seed + block + block, "")}, hook),
            ("xfce+zsh", {"cat /home/tester/.zprofile": (0, seed + block + "echo later\n", "")}, hook),
            ("xfce+zsh", {_as_user("--doctor"): (0, "Login shell auto-start: FAIL (zsh hook missing)\nDoctor: FAIL\n", "")},
             "--doctor reports the zsh hook as ok"),
            ("xfce+zsh", {_as_user("--status"): (0, "Login shell: /usr/bin/zsh — missing TTY1 trigger (~/.zprofile)\n", "")},
             "--status reports the zsh hook as managed"),
            ("xfce+zsh", {_as_user("--status"): (0, "Login shell: /usr/bin/bash — managed (~/.zprofile)\n", "")},
             "--status reports the zsh hook as managed"),
            ("xfce+gpg", {"--gpg-replace-pinentry --dry-run'": (0, "GPG configuration (gnome): existing unmanaged "
                                                                   "pinentry-program found (leaving untouched)\n", "")}, plan),
            ("xfce+gpg", {"--gpg-replace-pinentry --dry-run'": (1, planned, "")}, plan),
            ("xfce+gpg", {"--gpg-replace-pinentry'": (0, "", "")},
             "~/.gnupg/gpg-agent.conf holds the replaced line and the managed block"),
        ):
            with self.subTest(name=name, answers=answers):
                guest = _shell_guest("zsh", answers) if spec == "xfce+zsh" else _gpg_guest("xfce", answers)
                self._lane_fail_path(spec, guest, name)
        # An uninstall.sh that empties the startup file: only the check after it may fail.
        guest = _shell_guest("zsh")
        write = guest.replies["cat > ~/.zprofile'"]
        guest.answers = {"uninstall.sh": lambda cmd, stdin: write(cmd, b"")}
        self._lane_fail_path("xfce+zsh", guest, "uninstall.sh leaves the user's line in ~/.zprofile")
        # An uninstall.sh that leaves lightXDM's block behind.
        self._lane_fail_path("xfce+zsh", _shell_guest("zsh", {"uninstall.sh": (0, "", "")}),
                             "uninstall.sh leaves the user's line in ~/.zprofile")

    def test_main_lane_fail_path_usermod(self):
        guest = _shell_guest("zsh", {"usermod -s": (1, "", "usermod: cannot lock /etc/passwd\n")})
        self._lane_fail_path("xfce+zsh", guest, "zsh is the login shell of tester", absent="install.sh")

    def test_main_lane_fail_path_install(self):
        guest = _shell_guest("fish", {"--setup-shell auto": (1, "no hook written\n", "")})
        self._lane_fail_path("plasma+fish", guest, "install.sh --de plasma --setup-shell auto exits 0", absent="login1")

    def test_main_lane_fail_path_hook_missing(self):
        guest = _shell_guest("zsh", {"--setup-shell auto": (0, "", "")})
        self._lane_fail_path("xfce+zsh", guest, "--setup-shell auto wrote one block after the user's line in ~/.zprofile",
                             absent="login1")
        guest = _shell_guest("zsh", {_as_user("--setup-shell auto"): (0, "", "")})
        self._lane_fail_path("xfce+zsh", guest, "--setup-shell auto restored the block in ~/.zprofile",
                             absent="uninstall.sh")

    def test_main_lane_fail_path_shell_remove(self):
        guest = _shell_guest("fish", {"--setup-shell remove": (0, "", "")})
        self._lane_fail_path("plasma+fish", guest,
                             "--setup-shell remove leaves only the user's line in ~/.config/fish/config.fish")

    def test_main_lane_fail_path_timeout(self):
        guest = _shell_guest("zsh", {"uninstall.sh": subprocess.TimeoutExpired("ssh", 600)})
        self.assertIn("timed out after", self._lane_fail_path("xfce+zsh", guest, "uninstall.sh exits 0"))

    def test_main_lane_fail_path_pinentry(self):
        guest = _gpg_guest("plasma", {"pinentry-qt --version": (
            127, "", "/usr/bin/pinentry-qt: error while loading shared libraries: libQt6Widgets.so.6\n")})
        self._lane_fail_path("plasma+gpg", guest, "/usr/bin/pinentry-qt starts as the user", absent="install.sh")

    def test_main_lane_fail_path_dry_run_writes(self):
        guest = _gpg_guest("xfce", {"cat /home/tester/.gnupg/gpg-agent.conf": (
            0, "pinentry-program /usr/bin/pinentry-tty\nenable-ssh-support\n", "")})
        # The dry run is an install.sh command too; the quote ends the real install's options.
        self._lane_fail_path("xfce+gpg", guest, "--setup-gpg auto --dry-run leaves ~/.gnupg/gpg-agent.conf unchanged",
                             absent="--gpg-replace-pinentry'")

    def test_main_lane_fail_path_gpg_remove(self):
        guest = _gpg_guest("xfce", {"--setup-gpg remove": (0, "", "")})
        self._lane_fail_path("xfce+gpg", guest, "--setup-gpg remove restores the user's line in ~/.gnupg/gpg-agent.conf")

    def test_a_lane_stops_when_the_first_install_shows_no_picture(self):
        # Its logins would wait for a prompt that never comes.
        for spec, make_guest in (("xfce+lightdm", _lightdm_guest), ("xfce+multiuser", _multiuser_guest),
                                 ("xfce+custom", lambda answers: _custom_guest("custom", answers))):
            for status in ((0, "disabled\n", ""), (0, "disabled\npreset user other (/x)\n", ""),
                           (0, "enabled for tester\npreset user tester (/x)\n", ""),
                           (0, "disabled\npreset user tester (/x)\nWarning: no start script\n", ""),
                           (1, "disabled\npreset user tester (/x)\n", "")):
                with self.subTest(spec=spec, status=status):
                    guest = make_guest({"enable-autologin.sh --status": status})
                    self._lane_fail_path(spec, guest, "install.sh: enable-autologin.sh --status names tester")
                    self.assertEqual(guest.logins, [])

    def _custom_session_order(self, spec, args, reuse_args, *refused):
        """Expect the lane to pass, and its installer commands and logins to be these, in this order."""
        guest = _custom_guest(spec.partition("+")[2])
        steps, fails = self._run_lane(spec, guest)
        self.assertEqual(fails, [])
        self.assertEqual(guest.prompts, ["the password"] * 2)
        self.assertEqual([step for step in steps if "install.sh" in step or step in ("login1", "login2")], [
            _as_user("--list-sessions"), _as_user("--list-sessions --json"), _as_user(f"{args} --dry-run"),
            _as_user(f"{args} --non-interactive") + " 2>&1", "login1",
            _as_user(f"{reuse_args} --non-interactive"), *refused, "login2"])

    def test_custom_session_lane_order_openbox(self):
        args = "--install-session openbox --keyring gnome"
        self._custom_session_order("xfce+custom", args, args)

    def test_custom_session_lane_order_uwsm(self):
        args = "--install-session labwc --uwsm --keyring gnome"
        self._custom_session_order("budgie+uwsm", args, "--install-session labwc --wayland --keyring gnome",
                                   _as_user(f"{args} --non-interactive"))
        for tag in ("login1", "login2"):
            self.assertIn(f"PASS: budgie+uwsm: {tag}: graphical-session.target is active", vmtest.results)

    def test_multiuser_lane_order(self):
        guest = _multiuser_guest()
        steps, fails = self._run_lane("xfce+multiuser", guest)
        self.assertEqual(fails, [])
        self.assertEqual(guest.logins, [(kind, tag, user, password) for tag, user, password in (
            ("login1", "tester", "lightxdm-test"), ("second-login1", "tester2", "lightxdm-test2"),
            ("login2", "tester", "lightxdm-test")) for kind in ("login", "checks")])
        self.assertEqual(guest.prompts, ["the password", "the password of another account", "the password"])
        self.assertIn(b"tester2:lightxdm-test2\n", [stdin for _, stdin in guest.calls])
        self._assert_order(steps, [
            _as_user("--de xfce"), "useradd ", "cp -a /home/tester/lightXDM", "--no-packages ", "--pam-only ",
            "--login-mode ", "second-login1", "~/lightXDM/uninstall.sh'", "login2", "sudo bash uninstall.sh'"])

        guest = _multiuser_guest()
        _, fails = self._run_lane("xfce+multiuser", guest, keep="1")
        self.assertEqual(fails, ["FAIL: xfce+multiuser: scenario finished "
                                 "(LIGHTXDM_VM_KEEP=1 left the VM running after second-login1)"])
        self.assertEqual(guest.logins[-1][:3], ("checks", "second-login1", "tester2"))

    def test_multiuser_lane_runs_the_second_user_without_root(self):
        steps, _ = self._run_lane("xfce+multiuser", _multiuser_guest())
        installer = [step for step in steps if "install.sh" in step]
        second = [step for step in installer if step.startswith("su - tester2 -s /bin/bash -c 'bash ")]
        self.assertEqual(len(second), 4)
        for step in second:
            self.assertRegex(step, r" -c 'bash (/home/tester2|~)/lightXDM/(un)?install[.]sh")
            self.assertNotIn("sudo", step)
        self.assertEqual([step for step in installer if step not in second], [
            _as_user("--de xfce") + " 2>&1",
            "su - tester -s /bin/bash -c 'cd ~/lightXDM && sudo bash uninstall.sh' 2>&1"])
        group_change = r"usermod|gpasswd|groupmems|wheel|useradd .*(-G|--groups)"
        self.assertEqual([step for step in steps if re.search(group_change, step)], [])

    def test_lane_fail_path_entry_not_listed(self):
        guest = _custom_guest("custom", {"--list-sessions'": (
            0, "[x11] Xfce Session (/usr/share/xsessions/xfce.desktop) — ready\n", "")})
        self._lane_fail_path("xfce+custom", guest, "--list-sessions names /usr/share/xsessions/openbox.desktop")

    def test_lane_fail_path_dry_run_writes_the_template(self):
        def write(cmd, stdin):
            guest.replies["--keyring gnome --non-interactive'"](cmd, stdin)
            guest.state["launcher"] = None
            return guest.replies["--keyring gnome --dry-run'"]

        guest = _custom_guest("custom", {"--keyring gnome --dry-run'": write})
        self._lane_fail_path("xfce+custom", guest,
                             "--install-session --dry-run previews the new template and writes nothing")

    def test_lane_fail_path_template_overwritten(self):
        key = "--keyring gnome --non-interactive'"

        def overwrite(cmd, stdin):
            if guest.state["template"] is not None:
                guest.state["template"] = guest.state["launcher"]
            return guest.replies[key](cmd, stdin)

        guest = _custom_guest("custom", {key: overwrite})
        self._lane_fail_path("xfce+custom", guest, "a second --install-session keeps the edited template")

    def test_lane_fail_path_second_uwsm_install_accepted(self):
        key = "--uwsm --keyring gnome --non-interactive'"

        def accept(cmd, stdin):
            if guest.state["template"] is None:
                return guest.replies["--keyring gnome --non-interactive'"](cmd, stdin)
            return (0, "", "=> Using existing session template (preserving customizations).\n")

        guest = _custom_guest("uwsm", {key: accept})
        self._lane_fail_path("budgie+uwsm", guest, "--uwsm on an existing template is refused and changes nothing")

    def test_lane_fail_path_graphical_session_inactive(self):
        guest = _custom_guest("uwsm", {"is-active graphical-session.target": (3, "inactive\n", "")})
        steps, fails = self._run_lane("budgie+uwsm", guest)
        self.assertEqual([line.partition(" (")[0] for line in fails], [
            f"FAIL: budgie+uwsm: {tag}: graphical-session.target is active" for tag in ("login1", "login2")])
        self.assertEqual(sum("journalctl -b _UID=" in step for step in steps), 2)

    def test_lane_fail_path_shared_file_changed(self):
        key = "--pam-only --de xfce --non-interactive'"

        def write(cmd, stdin):
            guest.state["shared"]["/etc/lightxdm/pam-keyring"] = "changed"
            return next(reply for part, reply in guest.replies.items() if part.endswith(key))

        guest = _multiuser_guest({key: write})
        _, fails = self._run_lane("xfce+multiuser", guest)
        self.assertEqual([line.partition(" (")[0] for line in fails], [
            f"FAIL: xfce+multiuser: tester2's {step} leaves the shared login files unchanged"
            for step in ("--pam-only", "--login-mode", "login", "uninstall")])

    def test_lane_fail_path_refusal_without_the_owner_message(self):
        guest = _multiuser_guest({"--pam-only --de xfce --non-interactive'": (1, "", "=> Failed\n")})
        self._lane_fail_path("xfce+multiuser", guest, "tester2's --pam-only is refused with the owner message")

    def test_lane_fail_path_tree_copy_fails(self):
        guest = _multiuser_guest({"cp -a /home/tester/lightXDM": (1, "", "cp: No space left on device\n")})
        self._lane_fail_path("xfce+multiuser", guest, "working tree copied for tester2",
                             absent="/home/tester2/lightXDM/install.sh")
        self.assertEqual(guest.logins, [])

    def test_lane_fail_path_second_install_times_out(self):
        guest = _multiuser_guest({"--no-packages --de xfce --non-interactive'": subprocess.TimeoutExpired("ssh", 1800)})
        line = self._lane_fail_path("xfce+multiuser", guest,
                                    "install.sh --no-packages --de xfce --non-interactive exits 0")
        self.assertIn("timed out after", line)

    def test_lxqt_window_manager_is_saved_once_before_the_first_login(self):
        def run(spec, present=1, written=0):
            """Return the writes of LXQt's settings, as account and text, and the login tags in order, then the failures."""
            seed = "cat > ~/.config/lxqt/session.conf'"
            guest = _LaneGuest({"/.config/lxqt/session.conf": (present, "", ""), **_TTY1_REPLIES, "": (0, "", "")},
                               {seed: (written, "", "")})
            _, fails = self._run_lane(spec, guest)
            tags = [tag for kind, tag, _, _ in guest.logins if kind == "login"]
            return [(step.split()[2], stdin) if seed in step else step for step, stdin in guest.calls
                    if seed in step or step in tags], fails

        owner, second = (("tester", b"[General]\nwindow_manager=openbox\n"),
                         ("tester2", b"[General]\nwindow_manager=openbox\n"))
        for spec, steps in (("lxqt", [owner, "login1", "login2"]), ("xfce:lxqt", [owner, "login1", "login2"]),
                            ("lxqt:xfce", ["login1", "login2"]), ("xfce", ["login1", "login2"])):
            with self.subTest(spec=spec):
                self.assertEqual(run(spec), (steps, []))
        # The stand-in answers too little for these lanes to pass; only the order counts.
        self.assertEqual(run("lxqt+recovery")[0][:2], [owner, "recovery"])
        self.assertEqual(run("lxqt+multiuser")[0], [owner, second, "login1", "second-login1", "login2"])
        self.assertEqual(run("lxqt", present=0), (["login1", "login2"], []))  # the user's own settings stay
        self.assertEqual(run("lxqt", written=1), ([owner], [
            "FAIL: lxqt: ~/.config/lxqt/session.conf seeded as the user (rc=1, )"]))

    def test_main_from_upgrade_early_abort_and_target_install(self):
        fake_proc = mock.MagicMock(pid=5001, **{"poll.return_value": None})
        cmds_abort = []

        def abort_ssh(cmd, timeout=600, stdin=None):
            cmds_abort.append(cmd)
            if "install.sh --de xfce" in cmd:
                return (1, "xfce install failed", "")
            return (0, "", "")

        with mock.patch("vmtest.boot", return_value=fake_proc), \
                mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=True), \
                mock.patch("vmtest.copy_working_tree", return_value=(True, "")), \
                mock.patch("vmtest.ssh", side_effect=abort_ssh), \
                mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": "0"}):
            rc = vmtest.main(["xfce:plasma", self.repo_dir, self.vm_dir, self.port])

        self.assertEqual(rc, 0)
        self.assertFalse(any("install.sh --de plasma" in c for c in cmds_abort))
        self.assertIn("FAIL: xfce:plasma: install.sh --de xfce exits 0 (xfce install failed)", vmtest.results)
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines()[-1], "DONE pass=2 fail=1")

        source_log = os.path.join(vmtest.RUN, "install-xfce.log")
        os.remove(source_log)
        cmds_ok = []

        def ok_ssh(cmd, timeout=600, stdin=None):
            cmds_ok.append(cmd)
            if "journalctl" in cmd:
                return (0, "", "")
            return PRESET_STATUS if cmd.endswith("enable-autologin.sh --status") else (0, "ok", "")

        kept_proc = mock.MagicMock(pid=5001, **{"poll.return_value": None})
        with mock.patch("vmtest.boot", return_value=kept_proc), \
                mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=True), \
                mock.patch("vmtest.copy_working_tree", return_value=(True, "")), \
                mock.patch("vmtest.ssh", side_effect=ok_ssh), \
                mock.patch("vmtest.reboot_and_login", return_value=True), \
                mock.patch("vmtest.session_checks"), \
                mock.patch("vmtest.launcher_stdout", return_value="/dev/tty1"), \
                mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": "1"}):
            rc_ok = vmtest.main(["xfce:plasma", self.repo_dir, self.vm_dir, self.port])

        self.assertEqual(rc_ok, 0)
        self.assertNotIn("systemctl poweroff", cmds_ok)
        kept_proc.wait.assert_not_called()
        kept_proc.kill.assert_not_called()
        self.assertTrue(any("install.sh --de xfce" in c for c in cmds_ok))
        self.assertTrue(any("install.sh --de plasma" in c for c in cmds_ok))
        with open(source_log, encoding="utf-8") as f:
            self.assertEqual(f.read(), "ok")
        self.assertTrue(os.path.isfile(os.path.join(vmtest.RUN, "install.log")))
        # A kept run skips every check after login1, so it must not read as a pass.
        self.assertIn("FAIL: xfce:plasma: scenario finished (LIGHTXDM_VM_KEEP=1 left the VM running after login1)",
                      vmtest.results)
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines()[-1], "DONE pass=7 fail=1 kept")

    def test_main_loginmode_boots_with_autologin_password_preset_user_then_autologin(self):
        installer = "su - tester -s /bin/bash -c 'bash /home/tester/lightXDM/install.sh "
        for desktop, module, option, collection in (
            ("xfce", "pam_gnome_keyring.so", "auto_start", "login"),
            ("plasma", "pam_kwallet5.so", "force_run", "kdewallet"),
        ):
            with self.subTest(desktop=desktop):
                steps = []
                boot_id = 0
                qmp = mock.Mock()
                qmp.type.side_effect = steps.append
                session = _FakeSession(desktop, "x11" if desktop == "xfce" else "wayland", "skip")

                def guest_ssh(cmd, **kwargs):
                    nonlocal boot_id
                    if "--doctor" in cmd:
                        return _doctor_reply(cmd, desktop)
                    if cmd.startswith(installer):
                        steps.append(cmd)
                    elif cmd == "cat /proc/sys/kernel/random/boot_id":
                        return (0, str(boot_id), "")
                    elif cmd == "systemctl reboot":
                        steps.append("reboot")
                        boot_id += 1
                        session.keyring = "ok" if boot_id in (2, 3) else "skip"  # only a typed password unlocks it
                    elif cmd == "systemctl is-active getty@tty1":
                        return (0, "active\n", "")
                    elif cmd in ("date +%s", "awk '/^btime / {print $2}' /proc/stat"):
                        return ONE_START
                    elif cmd == "bash /home/tester/lightXDM/enable-autologin.sh --status":
                        steps.append("autologin status")
                        return (0, ("enabled for tester\n", "disabled\n", "disabled\npreset user tester (/x)\n")[boot_id], "")
                    elif cmd == "set -o pipefail; id -u tester | cmp - /etc/lightxdm/owner-uid":
                        steps.append("owner UID")
                    elif cmd == "systemctl show -p ExecStart --value getty@tty1.service":
                        steps.append("getty ExecStart")
                        return (0, "{ path=/usr/bin/agetty ; argv[]=/usr/bin/agetty tty1 ; }\n", "")
                    elif cmd == "cat /etc/pam.d/login":
                        steps.append("PAM lines")
                        return (0, f"auth\t[default=ignore] {module}\nsession  optional {module} {option}\n", "")
                    elif "loginctl list-sessions" in cmd:
                        self.assertIn(SHOW_SESSION, cmd)
                        steps.append("TTY1 session")
                        return (0, "TTY=tty1\nService=login\nActive=yes\n", "")
                    elif cmd == "pgrep -x Xorg":
                        return (0 if desktop == "xfce" else 1, "", "")
                    elif f"/org/freedesktop/secrets/collection/{collection} org.freedesktop.Secret.Collection Locked" in cmd:
                        steps.append("keyring unlock")
                        return (0, "b false\n", "")
                    elif "--check-keyring" in cmd:
                        return (0, f"collection '{collection}' is unlocked\n", "")
                    elif "pkcheck" in cmd:
                        return (0, "rc=124\n", "")
                    elif "systemctl --user" in cmd:
                        return session.user_manager(cmd)
                    elif "/lightxdm/startx-attempts" in cmd:
                        return ONE_START
                    return (0, "", "")

                with mock.patch("vmtest.boot", return_value=mock.Mock(**{"poll.return_value": None})), \
                        mock.patch("vmtest.Qmp", return_value=qmp), \
                        mock.patch("vmtest.wait_ssh", return_value=True), \
                        mock.patch("vmtest.copy_working_tree", return_value=(True, "")), \
                        mock.patch("vmtest.ssh", side_effect=guest_ssh), \
                        mock.patch("vmtest.run_in_session", side_effect=session.run_in_session), \
                        mock.patch("vmtest.wait_proc", return_value=True), \
                        mock.patch("vmtest.launcher_stdout", return_value="/dev/tty1"), \
                        _stub_clock(), \
                        mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": "0"}):
                    rc = vmtest.main([f"{desktop}+loginmode", self.repo_dir, self.vm_dir, self.port])

                self.assertEqual(rc, 0)
                self.assertTrue(all(r.startswith("PASS:") for r in vmtest.results), vmtest.results)
                self.assertEqual(steps, [
                    f"{installer}--no-keyring --autologin --de {desktop}' 2>&1",
                    "autologin status", "reboot", "TTY1 session",
                    f"{installer}--login-mode password --non-interactive --de {desktop}' 2>&1",
                    "owner UID", "autologin status", "getty ExecStart", "PAM lines",
                    "reboot", vmtest.USER + "\n", vmtest.PASSWORD + "\n", "TTY1 session", "keyring unlock",
                    f"{installer}--login-mode preset-user --non-interactive --de {desktop}' 2>&1",
                    "autologin status", "reboot", vmtest.PASSWORD + "\n", "TTY1 session", "keyring unlock",
                    f"{installer}--login-mode autologin --non-interactive' 2>&1",
                    "reboot", "TTY1 session",
                ])

    def test_main_lightdm_and_relogin_modes(self):
        fake_proc = mock.MagicMock(pid=5002, **{"poll.return_value": None})
        steps, fails = self._run_lane("xfce+lightdm", _lightdm_guest())
        self.assertEqual(fails, [])
        self.assertIn("systemctl enable lightdm.service", steps)
        self._assert_order(steps, ["pacman -D --asdeps xorg-server", "--de xfce", "pacman -Rsp ", "login1"])
        self.assertTrue(any("uninstall.sh" in step for step in steps))
        self.assertTrue(os.path.isfile(os.path.join(vmtest.RUN, "uninstall.log")))
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines()[-1], "DONE pass=18 fail=0")
        steps, fails = self._run_lane("plasma+lightdm", _lightdm_guest(desktop="plasma"))
        self.assertEqual(fails, [])
        # A Wayland desktop does not need the X server that LightDM brought.
        self.assertFalse([step for step in steps if "xorg-server" in step or "pacman -Rsp" in step])

        call_order = []
        relogin_ssh_cmds = []

        def relogin_ssh(cmd, timeout=600, stdin=None):
            relogin_ssh_cmds.append(cmd)
            return PRESET_STATUS if cmd.endswith("enable-autologin.sh --status") else (0, "", "")

        with mock.patch("vmtest.boot", return_value=fake_proc), \
                mock.patch("vmtest.Qmp"), \
                mock.patch("vmtest.wait_ssh", return_value=True), \
                mock.patch("vmtest.copy_working_tree", return_value=(True, "")), \
                mock.patch("vmtest.ssh", side_effect=relogin_ssh), \
                mock.patch("vmtest.reboot_and_login", return_value=True), \
                mock.patch("vmtest.launcher_stdout", return_value="/dev/tty1"), \
                mock.patch("vmtest.lock_keyring", side_effect=lambda tag: call_order.append(("lock", tag))), \
                mock.patch("vmtest.relogin", side_effect=lambda qmp, tag: call_order.append(("relogin", tag)) or True), \
                mock.patch("vmtest.session_checks", side_effect=lambda tag, qmp, **kw: call_order.append(("session", tag))), \
                mock.patch.dict(os.environ, {"LIGHTXDM_VM_KEEP": "0"}):
            rc_relogin = vmtest.main(["xfce+relogin", self.repo_dir, self.vm_dir, self.port])

        self.assertEqual(rc_relogin, 0)
        self.assertEqual(
            call_order,
            [("session", "login1"), ("lock", "relogin"), ("relogin", "relogin"), ("session", "relogin")],
        )
        self.assertFalse(any("session-journal" in c for c in relogin_ssh_cmds))
        with open(vmtest.RESULT, encoding="utf-8") as f:
            self.assertEqual(f.read().splitlines()[-1], "DONE pass=6 fail=0")

    def _seed_packages(self):
        """Put the two packages the +package lane copies into the VM where it reads them."""
        pkgcache = os.path.join(self.vm_dir, "pkgcache")
        os.makedirs(pkgcache, exist_ok=True)
        with open(os.path.join(self.vm_dir, "lightxdm.pkg.tar.zst"), "wb") as f:
            f.write(b"fake-lightxdm-pkg")
        with open(os.path.join(pkgcache, "util-linux-2.40.2-1-x86_64.pkg.tar.zst"), "wb") as f:
            f.write(b"fake-util-linux-pkg")

    def test_package_reinstalls_before_login(self):
        self._seed_packages()
        package = "pacman -U --noconfirm /root/lightxdm.pkg.tar.zst"
        for desktop in ("xfce", "gnome"):
            with self.subTest(desktop=desktop):
                steps, fails = self._run_lane(f"{desktop}+package", _package_guest(desktop))
                self.assertEqual(fails, [])
                compare = "cmp -s /home/tester/.bash_profile "
                record = ".local/state/lightxdm/installed-dotfiles"
                self._assert_order(steps, [
                    package, f"lightxdm-install --de {desktop}", package, record, compare, package, compare, "login1", record,
                ])

    def test_main_package_mode_exercises_install_pacnew_update_and_uninstall(self):
        self._seed_packages()
        guest = _package_guest("gnome")
        self._run_lane("gnome+package", guest)
        self.assertEqual([entry[:2] for entry in guest.logins[-2:]], [("login", "login3"), ("checks", "login3")])
        self.assertEqual(guest.prompts, ["the password"] * 3)
        for log_name in ("install.log", "update-user-changes.log", "update-hand-edit.log", "update.log", "pam-only.log", "uninstall.log"):
            self.assertTrue(os.path.isfile(os.path.join(vmtest.RUN, log_name)), log_name)
        with open(vmtest.RESULT, encoding="utf-8") as f:
            lines = f.read().splitlines()
        self.assertEqual(lines[-1], "DONE pass=40 fail=0", "\n".join(lines))
        for name in _package_only_check_names(".wayland-session", gnome=True):
            self.assertIn(f"PASS: gnome+package: {name}", lines)

    def test_main_upgrade_package_mode(self):
        self._seed_packages()
        cmds_abort, _ = self._run_lane("xfce:plasma+package", _package_guest("plasma", {
            "'lightxdm-install --de xfce'": (1, "xfce pkg install failed", "")}))
        self.assertFalse(any("~/lightXDM" in c or "/lightXDM/" in c or "install.sh" in c for c in cmds_abort))
        self.assertFalse(any("lightxdm-install --de plasma" in c for c in cmds_abort))
        self.assertIn(
            "FAIL: xfce:plasma+package: lightxdm-install --de xfce exits 0 (xfce pkg install failed)",
            vmtest.results,
        )

        source_log = os.path.join(vmtest.RUN, "install-xfce.log")
        os.remove(source_log)
        cmds_ok, _ = self._run_lane("xfce:plasma+package", _package_guest("plasma"))
        self.assertFalse(any("~/lightXDM" in c or "/lightXDM/" in c or "install.sh" in c for c in cmds_ok))
        self.assertIn("su - tester -s /bin/bash -c 'lightxdm-install --de xfce' 2>&1", cmds_ok)
        self.assertIn("su - tester -s /bin/bash -c 'lightxdm-install --de plasma' 2>&1", cmds_ok)
        self.assertIn("PASS: xfce:plasma+package: lightxdm-install --de xfce exits 0", vmtest.results)
        self.assertIn("PASS: xfce:plasma+package: lightxdm-install --de plasma exits 0", vmtest.results)
        with open(source_log, encoding="utf-8") as f:
            self.assertEqual(f.read(), "installed\n")
        self.assertTrue(os.path.isfile(os.path.join(vmtest.RUN, "install.log")))
        with open(vmtest.RESULT, encoding="utf-8") as f:
            lines = f.read().splitlines()
        self.assertEqual(lines[-1], "DONE pass=38 fail=0", "\n".join(lines))
        for name in _package_only_check_names(".wayland-session", gnome=False):
            self.assertIn(f"PASS: xfce:plasma+package: {name}", lines)


class DockerArchHelperTests(unittest.TestCase):
    """The functions tests/docker-arch.sh defines before it needs a container."""

    def setUp(self):
        tmpdir = tempfile.TemporaryDirectory()
        self.addCleanup(tmpdir.cleanup)
        self.dir = tmpdir.name

    def call(self, code, *args):
        """Source docker-arch.sh, run code with args as its positional parameters and return its stdout."""
        proc = subprocess.run(
            ["bash", "-c", f'set -euo pipefail; script=$1; shift; source "$script"; {code}', "bash",
             os.path.join(TESTS_DIR, "docker-arch.sh"), *args],
            stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30,
            env={**os.environ, "PATH": f"{self.dir}:{os.environ['PATH']}"})
        self.assertEqual((proc.returncode, proc.stderr), (0, ""), proc.stdout)
        return proc.stdout

    def test_run_as_passes_arguments_output_and_status(self):
        su = os.path.join(self.dir, "su")
        with open(su, "w", encoding="utf-8") as f:
            f.write("#!/usr/bin/env bash\nprintf 'su %s %s %s\\n' \"$1\" \"$2\" \"$3\"\nexec bash -c \"$4\"\n")
        os.chmod(su, 0o755)
        # The second, successful command must not keep the status of the first.
        out = self.call('run_as tester bash -c "$@"; printf "%s\\nrc=%s\\n" "$run_out" "$run_rc"; '
                        'run_as tester true; printf "%s\\nrc=%s\\n" "$run_out" "$run_rc"',
                        "printf '<%s>' \"$@\"; echo; echo to-stderr >&2; exit 3", "x", "a b", '$HOME;"q"', "")
        self.assertEqual(out, 'su - tester -c\n<a b><$HOME;"q"><>\nto-stderr\nrc=3\nsu - tester -c\nrc=0\n')

    def write(self, name, text):
        path = os.path.join(self.dir, name)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        return path

    def test_file_state_notices_every_kind_of_change(self):
        tree = os.path.join(self.dir, "tree")
        os.makedirs(os.path.join(tree, "sub"))
        path, link = self.write("tree/sub/file", "one\n"), os.path.join(tree, "link")
        os.chmod(path, 0o644)
        os.symlink("sub/file", link)

        def relink(target):
            os.unlink(link)
            os.symlink(target, link)

        before = self.call('file_state "$@"', tree)
        added = os.path.join(tree, "sub", "new file")
        for name, change, undo in (
                ("content of the same length", lambda: self.write("tree/sub/file", "two\n"),
                 lambda: self.write("tree/sub/file", "one\n")),
                ("mode", lambda: os.chmod(path, 0o600), lambda: os.chmod(path, 0o644)),
                ("new file", lambda: self.write("tree/sub/new file", ""), lambda: os.unlink(added)),
                ("link target", lambda: relink("sub/other"), lambda: relink("sub/file"))):
            with self.subTest(change=name):
                change()
                self.assertNotEqual(self.call('file_state "$@"', tree), before)
                undo()
                self.assertEqual(self.call('file_state "$@"', tree), before)

    def test_takeover_problem_names_each_unfinished_step(self):
        stock = "#%PAM-1.0\nauth       include      system-local-login\nsession    include      system-local-login\n"
        auth = "auth       [default=ignore]   pam_gnome_keyring.so\n"
        session = "session    optional   pam_gnome_keyring.so auto_start\n"
        block = ("# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)\n"
                 "session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1\n"
                 "session    [success=1 default=ignore] pam_succeed_if.so quiet user != tester\n"
                 "session    optional   pam_env.so readenv=0 user_readenv=0 "
                 "conffile=/etc/lightxdm/gnome-session-type.conf\n")
        older = stock + "# a line an older util-linux shipped\n" + auth + block + session
        packaged = hashlib.sha256(stock.encode()).hexdigest()
        complete = {"login": stock + auth + block + session, "login.lightxdm-pre-pacnew": older, "before": older,
                    "base": packaged + "\n"}
        login, base = os.path.join(self.dir, "login"), os.path.join(self.dir, "base")
        for name, change, problem in (
                ("complete", {}, ""),
                ("content not swapped", {"login": older},
                 f"{login} without lightXDM's lines is not the packaged file\n"),
                ("a user's own line", {"login": complete["login"] + "# mine\n"},
                 f"{login} without lightXDM's lines is not the packaged file\n"),
                ("no auth keyring line", {"login": stock + block + session},
                 f"{login} lacks the keyring lines or the GNOME block\n"),
                ("no session keyring line", {"login": stock + auth + block},
                 f"{login} lacks the keyring lines or the GNOME block\n"),
                ("no GNOME block", {"login": stock + auth + session},
                 f"{login} lacks the keyring lines or the GNOME block\n"),
                ("wrong pre-pacnew copy", {"login.lightxdm-pre-pacnew": stock},
                 f"{login}.lightxdm-pre-pacnew is not the file from before the run\n"),
                ("missing pre-pacnew copy", {"login.lightxdm-pre-pacnew": None},
                 f"{login}.lightxdm-pre-pacnew is not the file from before the run\n"),
                (".pacnew left", {"login.pacnew": stock}, f"{login}.pacnew is still there\n"),
                ("missing base record", {"base": None}, f"{base} does not record the packaged sha256\n"),
                ("older base record", {"base": "0" * 64 + "\n"}, f"{base} does not record the packaged sha256\n")):
            with self.subTest(case=name):
                for file, text in {**complete, "login.pacnew": None, **change}.items():
                    if text is not None:
                        self.write(file, text)
                    elif os.path.exists(os.path.join(self.dir, file)):
                        os.unlink(os.path.join(self.dir, file))
                self.assertEqual(self.call('takeover_problem "$@"', login, packaged,
                                           os.path.join(self.dir, "before"), base), problem)

    def test_refused_as_non_owner_needs_the_owner_message(self):
        note = "Machine login owner: UID 1000 (tester). Shared login configuration is skipped for {} (UID 1001).\n"
        for name, out, rc, verdict in (
                ("the note with exit 1", note.format("other"), "1", "refused\n"),
                ("the note with exit 0", note.format("other"), "0", "not refused\n"),
                ("a missing sudo right", "sudo: a password is required\n", "1", "not refused\n"),
                ("the note for another user", note.format("another"), "1", "not refused\n")):
            with self.subTest(case=name):
                self.assertEqual(self.call('run_out=$1 run_rc=$2; refused_as_non_owner other && echo refused || '
                                           'echo "not refused"', out, rc), verdict)


if __name__ == "__main__":
    unittest.main()
