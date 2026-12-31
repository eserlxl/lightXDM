#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
"""Real TTY1 login test for one desktop in a QEMU VM (driven by tests/qemu-arch.sh).

Usage: vmtest.py <desktop|from:to|desktop+autologin|desktop+loginmode|desktop+lightdm|desktop+relogin|desktop+recovery|desktop+fix|desktop+zsh|desktop+fish|desktop+gpg|desktop+custom|desktop+uwsm|desktop+multiuser|desktop+package> <repo> <vm-dir> <ssh-port|auto>
Boots <vm-dir>/root.img with -snapshot (the image stays unchanged), copies the repo's
working tree into the VM, runs install.sh --de <desktop> as user 'tester' (or <from> then
<to> when given <from>:<to>), reboots, types the login at the TTY1 getty through QMP, and
checks the desktop session twice (the second login proves PAM unlocks an existing keyring).
With +loginmode it boots with autologin, switches to password login and checks PAM keyring unlock, does the same
with a preset user, whose login needs only the password, then switches back to autologin and boots again.
With +fix it breaks the launcher, lightXDM's PAM lines and the display manager state after the first
login, repairs them with install.sh --fix and proves the repair with the second login.
With +zsh or +fish that shell is the user's login shell: install.sh --setup-shell auto adds the TTY1
hook to its startup file, and --setup-shell remove and uninstall.sh must leave the user's own line there.
With +gpg it installs with --setup-gpg auto --gpg-ssh --gpg-replace-pinentry, checks gpg-agent's SSH socket
and display inside both sessions, and takes the setup back with --setup-gpg remove.
With +custom (openbox on X11) or +uwsm (labwc through uwsm) it sets that session up with --install-session
instead of --de <desktop>, whose packages the image holds, logs in to it, and installs it once more over an
edited template before the second login.
With +multiuser it adds the account 'tester2', without sudo, which installs its own home files, logs in and
uninstalls again between two logins of 'tester', and must never change the shared login files.
With +package it copies <vm-dir>/lightxdm.pkg.tar.zst instead, installs it with pacman, sets up
with lightxdm-install, and after the two logins runs lightxdm-update, a third login,
sudo lightxdm-uninstall and pacman -R.
Writes <vm-dir>/run-<spec>/result: one PASS/FAIL line per check, then 'DONE pass=N fail=M'.
LIGHTXDM_VM_KEEP=1 leaves the VM running after the first login for debugging (ssh -p <port>
root@127.0.0.1 with <vm-dir>/id_vm and the port in driver.log). +recovery, +custom and +uwsm run all
their checks first. Every other mode skips the checks after that login (+multiuser those after tester2's
login), so such a run records a failing 'scenario finished' check. A later run
requesting the kept VM's port or sharing its run-<spec> directory records a failing check and stops
before touching the VM or its files.
"""
import errno
import fcntl
import json
import os
import shlex
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager
from types import SimpleNamespace

USER, PASSWORD = "tester", "lightxdm-test"  # throwaway account inside the disposable VM
# A second account, for as_user(). Qmp.type() can send only lower-case letters, digits and "-".
SECOND_USER, SECOND_PASSWORD = "tester2", "lightxdm-test2"

# desktop -> (session type, processes that must run, keyring checked over D-Bus)
DESKTOPS = {
    "plasma": ("wayland", ["kwin_wayland", "plasmashell"], "kwallet"),
    "gnome": ("wayland", ["gnome-shell"], "gnome"),
    "budgie": ("wayland", ["labwc", "budgie-panel"], "gnome"),
    "xfce": ("x11", ["xfce4-session", "xfwm4"], "gnome"),
    "lxqt": ("x11", ["lxqt-session", "lxqt-panel"], "gnome"),
    "lxde": ("x11", ["lxsession", "openbox", "lxpanel"], "gnome"),
    "mate": ("x11", ["mate-session", "marco", "mate-panel"], "gnome"),
    # cinnamon-session-binary shows as a truncated 15-character comm; check the shell instead.
    "cinnamon": ("x11", ["cinnamon"], "gnome"),
    "i3": ("x11", ["i3"], "gnome"),
}
VALID_MODES = ("", "autologin", "loginmode", "lightdm", "relogin", "recovery", "fix", "zsh", "fish", "gpg",
               "custom", "uwsm", "multiuser", "package")
# mode -> the custom session it installs: its id, then as in DESKTOPS.
CUSTOM_SESSIONS = {
    "custom": ("openbox", "x11", ["openbox"], "gnome"),
    "uwsm": ("labwc", "wayland", ["labwc"], "gnome"),
}
# The image holds the packages of several desktops, so LXQt would ask at the first login which window manager to use,
# with another one highlighted from run to run. The packages lightXDM installs for LXQt bring only openbox, which LXQt
# then takes without a question: save that choice beforehand.
LXQT_CONF = ".config/lxqt/session.conf"
LXQT_SEED = "[General]\nwindow_manager=openbox\n"
# getty@tty1 is active during the whole session, because login runs inside that unit, and also before agetty runs
# (Type=idle). Only agetty reads a typed user name.
LOGIN_PROMPT = "pgrep -x -t tty1 agetty"
# With a preset user agetty hands TTY1 over to login at once. login leaves the terminal when it starts the session, so one
# that runs there waits for a password.
PRESET_PROMPT = "pgrep -x -t tty1 login"
# After a wrong password login asks for the user name too. /dev/vcs1 holds the text on the screen of TTY1.
NAME_PROMPT = "tr -s ' ' < /dev/vcs1 | LC_ALL=C grep -aq ' login: $'"
RECOVERY_PROBE = "lightxdm-recovery-probe: the session launcher failed on purpose"
# The missing command makes --resume-autostart refuse this launcher on Wayland too, where a plain "exit 1" passes its
# check. The shell's own error names the path but never holds the whole probe line.
FAILING_LAUNCHER = f"""#!/bin/sh
echo '{RECOVERY_PROBE}' >&2
exec /nonexistent/lightxdm-recovery-probe
"""
# The image has no display manager, so a stand-in lxdm.service plays one.
STAND_IN_DM = ("printf '%s\\n' '[Unit]' 'Description=Stand-in display manager' '[Service]' "
               "'ExecStart=/usr/bin/sleep infinity' '[Install]' 'Alias=display-manager.service' "
               "> /etc/systemd/system/lxdm.service && systemctl daemon-reload && "
               "systemctl enable lxdm.service >/dev/null 2>&1")
# On GNOME the hand edit also removes lightXDM's session-type block.
STRIP_LIGHTXDM = ("sed -i -E -e '/pam_(gnome_keyring|kwallet5)[.]so/d' "
                  "-e '/lightXDM: GNOME on TTY1|pam_succeed_if[.]so quiet (tty|user)|gnome-session-type[.]conf/d' "
                  "/etc/pam.d/login")
# The mode's login shell -> its startup file and the user's own line there. The line keeps zsh's first-run wizard away,
# has to survive the lane, and its exported variable tells which shell started the session.
LOGIN_SHELLS = {
    "zsh": (".zprofile", "export LIGHTXDM_VM_LOGIN_SHELL=zsh\n"),
    "fish": (".config/fish/config.fish", "set -gx LIGHTXDM_VM_LOGIN_SHELL fish\n"),
}
# The +gpg lane: the user's own pinentry line, and the options that replace it.
GPG_CONF = ".gnupg/gpg-agent.conf"
GPG_SEED = "pinentry-program /usr/bin/pinentry-tty\n"
GPG_ARGS = "--setup-gpg auto --gpg-ssh --gpg-replace-pinentry"

DESKTOP = None
REPO = None
VM_DIR = None
PORT = None
FROM = None
TARGET = None
MODE = None
RUN = None
RESULT = None
QMP_SOCK = None
KNOWN_HOSTS = None
SESSION_TYPE = None
PROCS = None
KEYRING = None
INSTALLER = None
PACKAGE = None
results = []


def parse_spec(desktop):
    if not isinstance(desktop, str) or not desktop:
        raise ValueError(f"Invalid desktop spec: {desktop!r}")
    spec, sep, mode = desktop.partition("+")
    if sep == "+" and mode == "":
        raise ValueError(f"Invalid desktop spec (empty mode after '+'): {desktop!r}")
    if mode not in VALID_MODES:
        raise ValueError(f"Unknown mode {mode!r} in desktop spec {desktop!r}")
    if ":" in spec:
        parts = spec.split(":")
        if len(parts) != 2:
            raise ValueError(f"Invalid upgrade spec (expected <from>:<to>): {desktop!r}")
        from_de, target = parts
        if from_de not in DESKTOPS:
            raise ValueError(f"Unknown source desktop {from_de!r} in spec {desktop!r}")
    else:
        from_de, target = None, spec
    if target not in DESKTOPS:
        raise ValueError(f"Unknown target desktop {target!r} in spec {desktop!r}")
    return from_de, target, mode


def parse_args(argv=None):
    args = sys.argv[1:] if argv is None else list(argv)
    if len(args) != 4:
        raise ValueError(f"Expected 4 arguments (<spec> <repo> <vm-dir> <ssh-port|auto>), got {len(args)}")
    desktop, repo, vm_dir, raw_port = args
    from_de, target, mode = parse_spec(desktop)
    if not isinstance(repo, str) or not repo:
        raise ValueError(f"Invalid repo path: {repo!r}")
    if not isinstance(vm_dir, str) or not vm_dir:
        raise ValueError(f"Invalid vm-dir path: {vm_dir!r}")
    repo = os.path.realpath(repo)
    vm_dir = os.path.realpath(vm_dir)
    if vm_dir == repo:
        raise ValueError("vm-dir must differ from the checkout root")
    if raw_port == "auto":
        port = None
    elif isinstance(raw_port, str) and raw_port.strip().isdigit():
        port = int(raw_port)
    elif isinstance(raw_port, int) and not isinstance(raw_port, bool):
        port = raw_port
    else:
        raise ValueError(f"Invalid SSH port: {raw_port!r}")
    if port is not None and not (1 <= port <= 65535):
        raise ValueError(f"SSH port out of range (1-65535): {port}")
    return SimpleNamespace(
        desktop=desktop,
        repo=repo,
        vm_dir=vm_dir,
        port=port,
        from_de=from_de,
        target=target,
        mode=mode,
    )


def configure(args):
    global DESKTOP, REPO, VM_DIR, PORT, FROM, TARGET, MODE
    global RUN, RESULT, QMP_SOCK, KNOWN_HOSTS
    global SESSION_TYPE, PROCS, KEYRING, INSTALLER, PACKAGE, results

    from_de, target, mode = parse_spec(args.desktop)
    DESKTOP = args.desktop
    REPO = args.repo
    VM_DIR = args.vm_dir
    PORT = args.port
    FROM = getattr(args, "from_de", from_de)
    TARGET = getattr(args, "target", target)
    MODE = getattr(args, "mode", mode)
    RUN = os.path.join(VM_DIR, f"run-{DESKTOP.replace(':', '-').replace('+', '-')}")
    RESULT = os.path.join(RUN, "result")
    QMP_SOCK = os.path.join(RUN, "qmp.sock")
    KNOWN_HOSTS = os.path.join(RUN, "known_hosts")
    SESSION_TYPE, PROCS, KEYRING = DESKTOPS[TARGET]
    if MODE in CUSTOM_SESSIONS:
        # The desktop of the spec only picks the packages of the image there.
        TARGET, SESSION_TYPE, PROCS, KEYRING = CUSTOM_SESSIONS[MODE]
    # The package lane runs the installed lightxdm-* commands; every other lane the copied tree.
    INSTALLER = "lightxdm-install" if MODE == "package" else f"bash /home/{USER}/lightXDM/install.sh"
    PACKAGE = os.path.join(VM_DIR, "lightxdm.pkg.tar.zst")
    results = []


def log(msg):
    with open(os.path.join(RUN, "driver.log"), "a") as f:
        f.write(time.strftime("%H:%M:%S ") + msg + "\n")


def check(name, ok, detail=""):
    results.append(f"{'PASS' if ok else 'FAIL'}: {DESKTOP}: {name}" + (f" ({detail})" if detail and not ok else ""))
    log(results[-1])
    with open(RESULT, "w") as f:
        f.write("\n".join(results) + "\n")


def pin_host_key():
    # The image's host key was made at build time; pinning it means nothing else on the
    # loopback port can receive the working tree or root commands.
    with open(os.path.join(VM_DIR, "host_key.pub")) as f:
        key = " ".join(f.read().split()[:2])
    with open(KNOWN_HOSTS, "w") as f:
        f.write(f"[127.0.0.1]:{PORT} {key}\n")


def ssh_command(cmd):
    # -F /dev/null and IdentitiesOnly keep the host's ~/.ssh/config and agent keys out of VM logins.
    # Quote KNOWN_HOSTS so ssh reads a path with spaces as one file name, not several.
    return ["ssh", "-F", "/dev/null", "-o", "IdentitiesOnly=yes",
            "-i", os.path.join(VM_DIR, "id_vm"), "-p", str(PORT), "-o", "StrictHostKeyChecking=yes",
            "-o", f'UserKnownHostsFile="{KNOWN_HOSTS}"', "-o", "HostKeyAlgorithms=ssh-ed25519",
            "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=5", "root@127.0.0.1", cmd]


def ssh(cmd, timeout=600, stdin=None):
    p = subprocess.run(ssh_command(cmd), input=stdin, capture_output=True, timeout=timeout)
    return p.returncode, p.stdout.decode(errors="replace"), p.stderr.decode(errors="replace")


def copy_working_tree(exclude=None):
    """Stream tracked files and unignored untracked files into the guest."""
    files = subprocess.run(["git", "-C", REPO, "ls-files", "-z", "-co", "--exclude-standard"],
                           capture_output=True, check=True).stdout
    # A VM dir inside the checkout holds the image and keys. A VM dir outside matches no Git path.
    omitted = [os.fsencode(os.path.relpath(directory, REPO)) for directory in (VM_DIR, exclude) if directory]
    dest = f"/home/{USER}/lightXDM"
    unpack = f"mkdir -p {dest} && tar -xf - -C {dest} && chown -R {USER}: {dest}"
    with tempfile.TemporaryFile() as names:
        # A tracked file deleted but not staged is still listed, and tar cannot read it.
        for path in files.split(b"\0"):
            if (path and not any(path == name or path.startswith(name + b"/") for name in omitted)
                    and os.path.lexists(os.path.join(os.fsencode(REPO), path))):
                names.write(path + b"\0")
        names.seek(0)
        with subprocess.Popen(["tar", "-C", REPO, "-cf", "-", "--null", "-T", "-"], stdin=names,
                              stdout=subprocess.PIPE) as tar, \
                subprocess.Popen(ssh_command(unpack), stdin=tar.stdout, stdout=subprocess.DEVNULL,
                                 stderr=subprocess.PIPE) as remote:
            tar.stdout.close()  # Let tar see SIGPIPE if SSH stops reading.
            try:
                _, err = remote.communicate(timeout=600)
                tar.wait(timeout=600)
            except BaseException:
                remote.kill()
                tar.kill()
                raise
    detail = f"tar exited {tar.returncode}, ssh exited {remote.returncode}"
    return tar.returncode == remote.returncode == 0, f"{detail} {err.decode(errors='replace')}".rstrip()


def poll_ssh(cmd, limit, interval, *, expected_output=None):
    """Wait for a guest command to succeed with the requested output, if any."""
    end = time.monotonic() + limit
    while (remaining := end - time.monotonic()) > 0:
        try:
            rc, out, _ = ssh(cmd, timeout=min(15, remaining))
            ready = rc == 0 and (expected_output is None or out.strip() == expected_output)
        except subprocess.TimeoutExpired:
            ready = False
        if ready:
            return True
        remaining = end - time.monotonic()
        if remaining <= 0:
            break
        time.sleep(min(interval, remaining))
    return False


def wait_ssh(limit=300):
    return poll_ssh("true", limit, interval=3)


class Qmp:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        # A monitor that stops answering must raise into main's handler, not hang the run.
        self.s.settimeout(60)
        for _ in range(50):
            if os.path.exists(path):
                break
            time.sleep(0.2)
        self.s.connect(path)
        self.f = self.s.makefile("rwb")
        self.f.readline()
        self.checked_cmd("qmp_capabilities")

    def cmd(self, name, **args):
        self.f.write(json.dumps({"execute": name, "arguments": args}).encode() + b"\n")
        self.f.flush()
        while True:
            reply = json.loads(self.f.readline())
            if "return" in reply or "error" in reply:
                return reply

    def checked_cmd(self, name, **args):
        reply = self.cmd(name, **args)
        if "error" in reply:
            raise RuntimeError(f"QMP {name} failed: {reply['error']}")
        return reply

    def type(self, text):
        names = {"-": "minus", "\n": "ret", " ": "spc", "/": "slash"}
        for ch in text:
            self.checked_cmd("send-key", keys=[{"type": "qcode", "data": names.get(ch, ch)}])
            time.sleep(0.08)


def boot(port_lock, machine=None):
    if os.path.exists(QMP_SOCK):
        os.remove(QMP_SOCK)
    # Only the measurement driver supplies a qcow2 overlay. Always protect the original raw image.
    machine = machine or {}
    disk = machine.get("overlay")
    drive = (f"file={disk},if=virtio,format=qcow2" if disk else
             f"file={os.path.join(VM_DIR, 'root.img')},if=virtio,format=raw")
    args = ["qemu-system-x86_64", "-enable-kvm", "-cpu", "host",
            "-m", str(machine.get("memory_mib", 4096)), "-smp", str(machine.get("vcpus", 4)),
            "-kernel", os.path.join(VM_DIR, "vmlinuz"), "-initrd", os.path.join(VM_DIR, "initramfs.img"),
            "-append", "root=/dev/vda rw console=ttyS0",
            # -snapshot keeps guest writes in a temp file under TMPDIR, so root.img stays unchanged.
            "-drive", drive, *(["-snapshot"] if not disk or machine.get("snapshot", True) else []),
            # Standard VGA: the guest's bochs DRM driver gives KMS for Xorg and Wayland compositors.
            "-device", machine.get("display", "VGA,vgamem_mb=64"), "-display", "none",
            "-netdev", f"user,id=n0,hostfwd=tcp:127.0.0.1:{PORT}-:22", "-device", "virtio-net-pci,netdev=n0",
            "-qmp", f"unix:{QMP_SOCK},server=on,wait=off",
            "-serial", f"file:{os.path.join(RUN, 'serial.log')}"]
    if machine.get("cpus"):
        args = ["taskset", "-c", machine["cpus"], *args]
    with open(os.path.join(RUN, "qemu.log"), "w") as out:
        # QEMU keeps its reservation even if the driver exits during startup or leaves it running for debugging.
        return subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT,
                                pass_fds=(port_lock.fileno(),), start_new_session=True,
                                env={**os.environ, "TMPDIR": RUN})


def type_login(qmp, tag, *, preset=False, other=False):
    """Type USER's login at the prompt that waits on TTY1; return whether it was typed.

    preset says that TTY1 asks only for the preset user's password, and other that USER is another account.
    """
    time.sleep(3)
    if preset:
        qmp.checked_cmd("screendump", filename=os.path.join(RUN, f"{tag}-prompt.png"), format="png")
    if other:
        qmp.type("\n")
        if not poll_ssh(NAME_PROMPT, 30, interval=1):
            check(f"{tag}: Enter brings the user name prompt", False, "no user name prompt on tty1 within 30s")
            return False
    if other or not preset:
        qmp.type(USER + "\n")
        time.sleep(3)
    rc, start, _ = guest("date +%s", timeout=15)
    qmp.login_start = int(start) if rc == 0 and start.strip().isdecimal() else None
    qmp.type(PASSWORD + "\n")
    log(f"{tag}: typed the TTY1 login")
    return True


def reboot_and_login(qmp, tag, *, autologin=False, preset=False, other=False):
    try:
        rc, out, err = ssh("cat /proc/sys/kernel/random/boot_id", timeout=15)
        old_id = out.strip()
    except subprocess.TimeoutExpired:
        rc, old_id, err = -1, "", "ssh timed out"
    if rc != 0 or not old_id:
        check(f"{tag}: VM back after reboot", False, (err or out).strip() or "failed to read boot_id")
        return False

    try:
        ssh("systemctl reboot", timeout=20)
    except subprocess.TimeoutExpired:
        pass

    end = time.time() + 300
    ok = False
    detail = "timed out waiting for reboot"
    while time.time() < end:
        try:
            rc, out, err = ssh("cat /proc/sys/kernel/random/boot_id", timeout=15)
            new_id = out.strip()
            if rc == 0 and new_id and new_id != old_id:
                ok = True
                detail = ""
                break
            if rc == 0 and new_id == old_id:
                detail = "boot id did not change"
            elif rc == 0:
                detail = "empty boot id"
            else:
                detail = (err or out).strip() or f"ssh returned {rc}"
        except subprocess.TimeoutExpired:
            detail = "ssh timed out"
        time.sleep(3)

    check(f"{tag}: VM back after reboot", ok, detail)
    if not ok:
        return False

    getty_timeout = 120
    getty_end = time.monotonic() + getty_timeout
    if not poll_ssh("systemctl is-active getty@tty1", getty_timeout, interval=2, expected_output="active"):
        check(f"{tag}: TTY1 login is ready", False, f"getty@tty1 did not report active within {getty_timeout}s")
        return False
    if autologin:
        # The desktop may already be running when SSH comes back.
        rc, start, _ = guest("awk '/^btime / {print $2}' /proc/stat", timeout=15)
        qmp.login_start = int(start) if rc == 0 and start.strip().isdecimal() else None
        return True
    if not poll_ssh(PRESET_PROMPT if preset else LOGIN_PROMPT, getty_end - time.monotonic(), interval=1):
        check(f"{tag}: TTY1 login is ready", False,
              f"no {'login' if preset else 'agetty'} waits on tty1 within {getty_timeout}s")
        return False
    return type_login(qmp, tag, preset=preset, other=other)


def relogin(qmp, tag):
    logout_commands = {
        "plasma": "busctl --user call org.kde.Shutdown /Shutdown org.kde.Shutdown logout",
        "xfce": "busctl --user call org.xfce.SessionManager /org/xfce/SessionManager "
                "org.xfce.Session.Manager Logout bb false true",
        "gnome": "busctl --user call org.gnome.SessionManager /org/gnome/SessionManager "
                 "org.gnome.SessionManager Logout u 1",
    }
    desktop_logout = TARGET in logout_commands
    name = (f"{tag}: logged out through the desktop and the login prompt is back" if desktop_logout else
            f"{tag}: forced logout (loginctl terminate-user) and the login prompt is back")
    try:
        if desktop_logout:
            rc, out, err = user_bus(logout_commands[TARGET])
        else:
            rc, out, err = ssh(f"loginctl terminate-user {USER}", timeout=20)
    except subprocess.TimeoutExpired:
        check(name, False, "logout command timed out")
        return False
    if rc != 0:
        check(name, False, (out + err).strip() or f"logout command returned {rc}")
        return False

    display_server = {"plasma": "kwin_wayland", "gnome": "gnome-shell"}.get(
        TARGET, "Xorg" if SESSION_TYPE == "x11" else PROCS[0])
    display_command = ("pgrep -x Xorg" if display_server == "Xorg" else
                       f"pgrep -u {USER} -x {display_server}")
    end = time.monotonic() + 120
    ok = False
    display_state = "unknown"
    login_state = "unknown"
    while time.monotonic() < end:
        try:
            display_state = "unknown (ssh timed out)"
            rc, _, err = ssh(display_command, timeout=min(15, end - time.monotonic()))
            display_state = "running" if rc == 0 else "exited" if rc == 1 else f"unknown: {err.strip()} (rc={rc})"
            remaining = end - time.monotonic()
            if remaining <= 0:
                break
            login_state = "unknown (ssh timed out)"
            login_rc, _, err = ssh(PRESET_PROMPT, timeout=min(15, remaining))
            login_state = ("waiting" if login_rc == 0 else "not running" if login_rc == 1 else
                           f"unknown: {err.strip()} (rc={login_rc})")
            ok = rc == 1 and login_rc == 0
            if ok:
                break
        except subprocess.TimeoutExpired:
            pass
        time.sleep(min(1, max(0, end - time.monotonic())))

    try:
        _, left, _ = ssh(f"ps -u {USER} -o comm= | sort -u | tr '\\n' ' '", timeout=15)
        log(f"{tag}: still running after logout: {left.strip() or 'nothing'}")
    except subprocess.TimeoutExpired:
        log(f"{tag}: still running after logout: unavailable (ssh timed out)")
    check(name, ok, f"{display_server}: {display_state}; login on tty1: {login_state}")
    return ok and type_login(qmp, tag, preset=True)


def recovery_checks(qmp):
    def wait_file(path, limit):
        end = time.monotonic() + limit
        detail = f"{path} did not appear within {limit}s"
        while time.monotonic() < end:
            try:
                rc, out, err = ssh(f"test -f {path}", timeout=min(15, end - time.monotonic()))
                if rc == 0:
                    return True, ""
                detail = (out + err).strip() or f"{path} is absent (rc={rc})"
            except subprocess.TimeoutExpired:
                detail = f"ssh timed out checking {path}"
            time.sleep(min(1, max(0, end - time.monotonic())))
        return False, f"after {limit}s: {detail}"

    def state(name):
        """Return the pause marker's state (present or absent) and the checksum of ~/name, each "" when unreadable."""
        _, out, _ = guest(f"if [ -e {marker} ]; then echo present; else echo absent; fi; "
                          f"sha256sum < /home/{USER}/{name}", timeout=60)
        paused, checksum = (out.split() + ["", ""])[:2]
        return paused, checksum

    marker = f"/home/{USER}/.config/lightxdm/no-autostart"
    launcher = ".wayland-session" if SESSION_TYPE == "wayland" else ".xinitrc"
    # An executable ~/.wayland-session starts before startx, so this one launcher breaks X11 desktops too.
    log("recovery: replacing the session launcher with an immediate failure")
    rc, out, err = guest(
        f"su - {USER} -s /bin/bash -c 'cat > ~/.wayland-session && chmod +x ~/.wayland-session && "
        "rm -f ~/recovery-shell-ok'",
        timeout=20, stdin=FAILING_LAUNCHER.encode())
    check("recovery: failing launcher installed as the user", rc == 0, (out + err).strip())
    if rc != 0:
        return
    rc, out, err = installer_as_user("--session-journal on")
    check("recovery: --session-journal on exits 0", rc == 0, f"rc={rc}, {(out + err).strip()}")
    if rc != 0 or not reboot_and_login(qmp, "recovery", autologin=True):
        return

    ok, detail = wait_file(marker, 120)
    check("recovery: crash loop pauses TTY1 auto-start", ok, detail)
    if not ok:
        return

    try:
        rc, out, err = ssh("systemctl is-active getty@tty1", timeout=15)
        ok = rc == 0 and out.strip() == "active"
        detail = (out + err).strip() or f"systemctl returned {rc}"
    except subprocess.TimeoutExpired:
        ok, detail = False, "ssh timed out checking getty@tty1"
    check("recovery: getty@tty1 remains active after the crash loop", ok, detail)
    if not ok:
        return

    qmp.type(f"touch /home/{USER}/recovery-shell-ok\n")
    log("recovery: typed the shell probe at the paused TTY1 shell")
    ok, detail = wait_file(f"/home/{USER}/recovery-shell-ok", 30)
    check("recovery: paused TTY1 shell executes a command typed through QMP", ok, detail)
    if not ok:
        return

    rc, out, err = installer_as_user("--doctor")
    log(f"recovery: --doctor: rc={rc}\n{out}{err}")
    summary = (out.strip().splitlines() or ["no output"])[-1]
    check("recovery: --doctor fails and names the auto-start pause",
          rc > 0 and "Auto-start pause" in out and summary.startswith("Doctor: FAIL"),
          f"rc={rc}, {summary}, {err.strip()}")
    unhealthy, failed, detail = doctor_failures()
    check("recovery: --doctor --json reports the auto-start pause as failed",
          unhealthy and "Auto-start pause" in failed, detail)
    sync_rc, _, sync_err = guest("journalctl --sync", timeout=60)
    rc, out, err = installer_as_user("--session-log")
    log(f"recovery: --session-log: rc={rc}\n{out}{err}")
    check("recovery: --session-log prints the crash line from the journal",
          sync_rc == rc == 0 and f"anchored on {marker}" in out and RECOVERY_PROBE in out,
          f"journalctl --sync rc={sync_rc}, rc={rc}, {(sync_err + out + err).strip()}")

    rc, out, err = installer_as_user("--resume-autostart")
    paused, _ = state(".wayland-session")
    check("recovery: --resume-autostart refuses the broken launcher and names --recover",
          rc > 0 and "--recover" in out + err and paused == "present",
          f"rc={rc}, pause marker {paused or 'unknown'}, {(out + err).strip()}")

    before = state(".wayland-session")
    rc, out, err = installer_as_user("--recover --dry-run")
    after = state(".wayland-session")
    check("recovery: --recover --dry-run changes nothing", rc == 0 and before[1] and after == before,
          f"rc={rc}, before {before}, after {after}, {(out + err).strip()}")

    rc, out, err = installer_as_user("--recover")
    log(f"recovery: --recover: rc={rc}\n{out}{err}")
    paused, _ = state(launcher)
    ok = rc == 0 and paused == "absent"
    check("recovery: --recover exits 0 and removes the auto-start pause", ok,
          f"rc={rc}, pause marker {paused or 'unknown'}, {(out + err).strip()}")
    if not ok:
        return
    left = f"/home/{USER}/.wayland-session"
    rc, out, err = guest(f"cmp /home/{USER}/lightXDM/dotfiles/{launcher}-{TARGET} /home/{USER}/{launcher}"
                         + (f" && if [ -e {left} ]; then echo {left} still exists; false; fi"
                            if SESSION_TYPE == "x11" else ""), timeout=60)
    check("recovery: --recover restored the active launcher", rc == 0, f"rc={rc}, {(out + err).strip()}")
    if rc != 0:
        return

    # --recover removed the marker, so pause again to give --resume-autostart something to remove.
    guest(f"su - {USER} -s /bin/bash -c ': > {marker}'", timeout=60)
    before = state(launcher)
    rc, out, err = installer_as_user("--resume-autostart --dry-run")
    after = state(launcher)
    check("recovery: --resume-autostart --dry-run changes nothing",
          rc == 0 and before[0] == "present" and before[1] and after == before,
          f"rc={rc}, before {before}, after {after}, {(out + err).strip()}")
    if after[0] != "present":
        return  # without the marker the live run has nothing to prove
    before = after  # the state directly before the live run, so a dry run that wrote stays one FAIL line
    rc, out, err = installer_as_user("--resume-autostart")
    after = state(launcher)
    ok = rc == 0 and "Removed auto-start pause marker" in out + err and bool(before[1]) and after == ("absent", before[1])
    check("recovery: --resume-autostart removes the auto-start pause", ok,
          f"rc={rc}, before {before}, after {after}, {(out + err).strip()}")
    if not ok:
        return
    qmp.type("exit\n")
    log("recovery: exited the TTY1 shell to restart autologin with the repaired launcher")
    session_checks("recovery", qmp, autologin=True)


def wait_proc(name, limit=240):
    return poll_ssh(f"pgrep -u {USER} -x {name}", limit, interval=5)


def user_bus(cmd):
    return ssh(f"sudo -u {USER} DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u {USER})/bus {cmd}")


def user_manager(args):
    try:
        return user_bus(f"systemctl --user {args}")
    except subprocess.TimeoutExpired:
        return -1, "", f"systemctl --user {args} timed out"


def process_environ(pid, timeout):
    _, out, _ = ssh(f"cat /proc/{pid}/environ", timeout=timeout)
    return dict(entry.split("=", 1) for entry in out.split("\0") if "=" in entry)


def run_in_session(cmd, timeout=600):
    """Run a shell command as USER with the environment of the TTY1 login session."""
    # Every variable comes from a process of the login session. The user manager holds its own copy, which
    # --verify-session compares with the session's: reading that copy here would hide a difference.
    try:
        _, out, _ = ssh(f"pgrep -o -u {USER} -t tty1", timeout=timeout)
        leader = out.strip()
        if not leader:
            return -1, "", f"no process of {USER} on tty1"
        _, out, _ = ssh(f"cat /proc/{leader}/comm /proc/{leader}/cgroup", timeout=timeout)
        name, _, cgroup = out.strip().partition("\n")
        env = process_environ(leader, timeout)
        session_id = env.get("XDG_SESSION_ID", "")
        _, session, _ = ssh(f"loginctl show-session {shlex.quote(session_id)} -p TTY -p Active", timeout=timeout)
        if not (cgroup.endswith(f"/session-{session_id}.scope")
                and {"TTY=tty1", "Active=yes"}.issubset(session.splitlines())):
            return -1, "", (f"{name} (pid {leader}) is not in the active tty1 login session: cgroup {cgroup!r}, "
                            f"XDG_SESSION_ID={session_id!r}, loginctl {session.split()}")
        source = f"{name} (pid {leader})"
        names = ["XDG_SESSION_ID", "XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS", "HOME", "USER", "LOGNAME", "PATH", "LANG"]
        passed = {var: env[var] for var in names if var in env}
        desktop_names = ["XDG_CURRENT_DESKTOP", "SSH_AUTH_SOCK"]
        if SESSION_TYPE == "wayland":
            # The leader starts before the compositor, so only the socket itself tells the display's name.
            runtime_dir = env.get("XDG_RUNTIME_DIR", "")
            _, out, _ = ssh(f"ls -1 -- {shlex.quote(runtime_dir)}", timeout=timeout)
            sockets = [entry for entry in out.splitlines() if entry.startswith("wayland-") and not entry.endswith(".lock")]
            if len(sockets) != 1:
                return -1, "", f"expected one Wayland socket in {runtime_dir!r}, found {sockets}"
            passed["WAYLAND_DISPLAY"] = sockets[0]
        else:
            # startx sets DISPLAY and XAUTHORITY, and ~/.xinitrc the rest, below the leader: read xinit's client.
            _, out, _ = ssh(f"pgrep -o -u {USER} -t tty1 -x xinit", timeout=timeout)
            _, out, _ = ssh(f"ps -o pid=,comm= --ppid {out.strip()}", timeout=timeout)
            children = [line.strip().partition(" ") for line in out.splitlines()]
            clients = [(pid, comm) for pid, _, comm in children if comm != "Xorg"]
            if len(clients) != 1:
                return -1, "", f"expected one client of {USER}'s xinit on tty1, found {clients}"
            env = process_environ(clients[0][0], timeout)
            source += f", X11 client {clients[0][1]} (pid {clients[0][0]})"
            desktop_names += ["DISPLAY", "XAUTHORITY"]
        passed.update((var, env[var]) for var in desktop_names if var in env)
        log(f"in-session command: environment from {source}")
        assignments = " ".join(f"{var}={shlex.quote(value)}" for var, value in passed.items())
        # Measured on plasma and xfce: polkit counts this user unit as part of the active TTY1 session, while the
        # same power-off check from an SSH shell needs authentication.
        # env -i drops the user manager's variables and SSH_*; bash -c keeps "a && b" out of the root shell.
        return ssh(f"sudo -u {USER} XDG_RUNTIME_DIR=/run/user/$(id -u {USER}) "
                   f"DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u {USER})/bus "
                   "systemd-run --user --wait --pipe --collect --expand-environment=no "
                   f"env -i {assignments} bash -c {shlex.quote(cmd)}", timeout=timeout)
    except subprocess.TimeoutExpired:
        return -1, "", f"timed out after {timeout}s"


def launcher_stdout():
    # The TTY1 login shell execs the session launcher (through systemd-cat when the session-journal
    # marker exists), so the user's oldest process on tty1 holds the session's stdout.
    _, out, err = ssh(f"pid=$(pgrep -o -u {USER} -t tty1) && readlink /proc/$pid/fd/1")
    return (out + err).strip()


def keyring_collection():
    return "kdewallet" if KEYRING == "kwallet" else "login"


def lock_keyring(tag):
    # A keyring daemon can outlive the logout, so lock the collection first: the relogin's unlock
    # check then proves that the relogin's own PAM stack unlocked it again.
    path = f"/org/freedesktop/secrets/collection/{keyring_collection()}"
    user_bus(f"busctl --user call org.freedesktop.secrets /org/freedesktop/secrets "
             f"org.freedesktop.Secret.Service Lock ao 1 {path}")
    _, out, err = user_bus(f"busctl --user get-property org.freedesktop.secrets {path} "
                           "org.freedesktop.Secret.Collection Locked")
    check(f"{tag}: keyring collection '{keyring_collection()}' is locked before logout", out.strip() == "b true",
          (out + err).strip())


def session_checks(tag, qmp, *, autologin=False):
    def check_json_report(name):
        expected = {
            "tty": ("ok",), "type": ("ok",), "power_off": ("ok",), "activation_display": ("ok",),
            # An autologin install uses --no-keyring; without --gpg-ssh gpg-agent may not serve SSH in this session.
            "keyring": ("skip",) if autologin else ("ok",),
            "gpg_agent_display": ("ok",) if MODE == "gpg" else ("ok", "skip"),
            "session.tty": ("tty1",), "session.type": (SESSION_TYPE,), "session.expected_type": (SESSION_TYPE,),
            "ok is true": (True,), "status": ("pass",), "failures": (0,), "exit status": (0,),
        }
        rc, out, err = run_in_session(f"{INSTALLER} --verify-session --json")
        log(f"{name}: rc={rc}\n{out}{err}")
        try:
            report = json.loads(out)
            found = {item["name"]: item["status"] for item in report["checks"]}
            found.update({f"session.{key}": report["session"][key] for key in ("tty", "type", "expected_type")})
            found.update({"ok is true": report["ok"] is True, "status": report["status"],
                          "failures": report["failures"], "exit status": rc})
            mismatch = next((f"{key}: got {found.get(key)!r}, expected {' or '.join(map(repr, allowed))}"
                             for key, allowed in expected.items()
                             if (key == "failures" and type(found[key]) is not int) or found.get(key) not in allowed), "")
        except (ValueError, KeyError, TypeError) as exc:
            mismatch = f"rc={rc}, unusable report: {exc!r}; {(out + err).strip()}"
        check(name, not mismatch, mismatch)

    check(f"{tag}: {PROCS[0]} runs for {USER}", wait_proc(PROCS[0]))
    for proc in PROCS[1:]:
        check(f"{tag}: {proc} runs for {USER}", wait_proc(proc))
    if TARGET == "lxqt":
        # LXQt runs the window manager saved in its settings, which prepare_first_login() wrote if there were none.
        _, conf, _ = ssh(f"cat /home/{USER}/{LXQT_CONF}")
        saved = [line.split("=", 1)[1] for line in conf.splitlines() if line.startswith("window_manager=")]
        wm = os.path.basename(saved[-1].strip()) if saved else ""
        check(f"{tag}: LXQt window manager {wm or '(none saved)'} runs for {USER}", bool(wm) and wait_proc(wm),
              conf.strip())
    _, sessions, _ = ssh(f"for s in $(loginctl list-sessions --no-legend | awk '$3==\"{USER}\"{{print $1}}'); do "
                         "loginctl show-session $s -p TTY -p Service -p Active; echo; done")
    log(f"{tag}: sessions\n{sessions}")
    required = {"TTY=tty1", "Service=login", "Active=yes"}
    active_tty1 = any(required.issubset(session.splitlines()) for session in sessions.split("\n\n"))
    login_note = " without typing a password" if autologin else ""
    check(f"{tag}: {USER} has an active TTY1 login session{login_note}", active_tty1, sessions.strip())
    rc, _, _ = ssh(f"tr '\\0' '\\n' < /proc/$(pgrep -u {USER} -x {PROCS[-1]} | head -1)/environ"
                   f" | grep -x XDG_SESSION_TYPE={SESSION_TYPE}")
    check(f"{tag}: {PROCS[-1]} runs with XDG_SESSION_TYPE={SESSION_TYPE}", rc == 0)
    xorg_rc = ssh("pgrep -x Xorg")[0]
    if SESSION_TYPE == "wayland":
        # pgrep exits 1 when no Xorg process matches; any other status (such as ssh 255) is not proof of absence.
        check(f"{tag}: no Xorg server (Xwayland only)", xorg_rc == 1, f"rc={xorg_rc}")
        if MODE == "gpg":
            # The helper runs before the compositor; the autostart entry must refresh gpg-agent's
            # startup display from inside the session so SSH passphrase prompts reach the desktop.
            for _ in range(6):
                display_rc, display, _ = run_in_session("printenv WAYLAND_DISPLAY")
                display = display.strip()
                rc, env, _ = ssh(f"su - {USER} -s /bin/bash -c "
                                 "\"gpg-connect-agent --no-autostart 'GETINFO std_startup_env' /bye\"")
                entries = (line.removeprefix("D ") for line in env.replace("\0", "\n").splitlines())
                matches = display_rc == rc == 0 and display != "" and f"WAYLAND_DISPLAY={display}" in entries
                if matches:
                    break
                time.sleep(5)
            # gpg-connect-agent separates entries with NUL bytes; keep the failure detail text-only.
            check(f"{tag}: gpg-agent startup env has the session WAYLAND_DISPLAY", matches,
                  f"session {display!r}, " + env.replace("\0", " ").strip())
    else:
        check(f"{tag}: Xorg server runs", xorg_rc == 0, f"rc={xorg_rc}")
    time.sleep(15)
    if not autologin:
        if KEYRING == "kwallet":
            # KDE Frameworks 6.31+: PAM starts ksecretd --pam-login, which serves org.freedesktop.secrets.
            check(f"{tag}: ksecretd was started by PAM", ssh(f"pgrep -u {USER} -f 'ksecretd --pam-login'")[0] == 0)
        collection = keyring_collection()
        _, out, err = user_bus("busctl --user get-property org.freedesktop.secrets "
                               f"/org/freedesktop/secrets/collection/{collection} org.freedesktop.Secret.Collection Locked")
        check(f"{tag}: keyring collection '{collection}' is unlocked without a prompt", out.strip() == "b false",
              (out + err).strip())
        rc, out, err = user_bus(f"{INSTALLER} --check-keyring {'kwallet' if KEYRING == 'kwallet' else 'gnome'}")
        check(f"{tag}: --check-keyring reports collection '{collection}' as unlocked",
              rc == 0 and f"collection '{collection}' is unlocked" in out, (out + err).strip())
    if MODE != "uwsm":  # the template of a custom Wayland session starts no agent
        # Ask polkitd for an action that needs authentication on behalf of a session process: with an
        # agent registered for the session it opens a dialog and pkcheck waits (timeout -> 124); without
        # one polkitd answers at once "no agent is available" (exit 2). Shell-integrated agents
        # (GNOME Shell, Cinnamon) have no process of their own, so the process list only names extras.
        # Some sessions start their agent from autostart a little later (LXQt): retry for up to a minute.
        probe = ""
        for _ in range(6):
            _, probe, _ = ssh(f"timeout 8 pkcheck --action-id org.freedesktop.policykit.exec --process "
                              f"$(pgrep -u {USER} -x {PROCS[-1]} | head -1) --allow-user-interaction >/dev/null 2>&1; "
                              "echo rc=$?")
            if probe.strip() == "rc=124":
                break
            time.sleep(4)
        _, names, _ = ssh(f"ps -u {USER} -o comm= | grep -E 'polkit|policykit|lxpolkit' | sort -u | tr '\\n' ' '")
        agent = names.strip() or "built into the session"
        log(f"{tag}: polkit probe {probe.strip()}; agent processes: {agent}")
        check(f"{tag}: a polkit authentication agent answers in the session ({agent})", probe.strip() == "rc=124",
              probe.strip())
    tool = INSTALLER.rpartition("/")[2]  # lightxdm-install in the +package lane
    rc, out, err = run_in_session(f"{INSTALLER} --verify-session")
    check(f"{tag}: {tool} --verify-session exits 0", rc == 0, f"rc={rc}, {(out + err).strip()}")
    check_json_report(f"{tag}: --verify-session --json reports a passing {SESSION_TYPE} session on tty1")
    if tag == "login1":
        # Only the user manager loses the variable: the session keeps its display, as after a missed activation update.
        var = "WAYLAND_DISPLAY" if SESSION_TYPE == "wayland" else "DISPLAY"
        _, env, _ = user_manager("show-environment")
        saved = next((line.partition("=")[2] for line in env.splitlines() if line.startswith(f"{var}=")), "")
        _, _, unset_err = user_manager(f"unset-environment {var}")
        rc, out, err = run_in_session(f"{INSTALLER} --verify-session --sync-env --dry-run")
        env_rc, env, env_err = user_manager("show-environment")
        left = [line for line in env.splitlines() if line.startswith(f"{var}=")]
        check(f"{tag}: --verify-session --sync-env --dry-run names the repair and changes nothing",
              rc == 1 and "would run: dbus-update-activation-environment --systemd" in out and env_rc == 0 and not left,
              f"rc={rc}, user manager has {left}, {(unset_err + env_err + out + err).strip()}")
        rc, out, err = run_in_session(f"{INSTALLER} --verify-session --sync-env")
        synced = rc == 0 and "synced: activation_display" in out
        check(f"{tag}: --verify-session --sync-env repairs {var} in the user manager", synced,
              f"rc={rc}, {(out + err).strip()}")
        check_json_report(f"{tag}: --verify-session --json passes again after --sync-env")
        if not synced and saved:
            # Later checks need a clean session.
            user_manager(f"set-environment {var}={shlex.quote(saved)}")
    # --doctor reads the user's files and the system, not the desktop session, so a plain login shell is enough.
    rc, out, err = guest(f"su - {USER} -s /bin/bash -c '{INSTALLER} --doctor' 2>&1")
    log(f"{tag}: --doctor: rc={rc}\n{out}{err}")
    summary = ((out + err).strip().splitlines() or ["no output"])[-1]
    check(f"{tag}: {tool} --doctor reports Doctor: PASS", rc == 0 and summary.startswith("Doctor: PASS"),
          f"rc={rc}, {summary}")
    rc, out, err = guest(f"su - {USER} -s /bin/bash -c '{INSTALLER} --doctor --json'")
    try:
        report = json.loads(out)
        details = {"warn": [], "fail": []}
        for item in report["checks"]:
            if item["status"] in details:
                details[item["status"]].append(f"{item['name']}: {item['detail']}")
        for detail in details["warn"]:
            log(f"{tag}: --doctor warning: {detail}")
        healthy = (rc == 0 and report["healthy"] is True and type(report["issues"]) is int
                   and report["issues"] == 0 and report["de"] == TARGET and not details["fail"])
        reason = (f"rc={rc}, healthy={report['healthy']!r}, issues={report['issues']!r}, de={report['de']!r}, "
                  f"failed checks: {details['fail']}")
    except (ValueError, KeyError, TypeError) as exc:
        healthy, reason = False, f"rc={rc}, unusable report: {exc!r}; {(out + err).strip()}"
    check(f"{tag}: --doctor --json reports a healthy {TARGET} setup", healthy, reason)
    if MODE in LOGIN_SHELLS:
        login_shell_check(tag)
    if MODE == "gpg":
        gpg_session_checks(tag)
    # Autologin starts a desktop that crashes at once again, and only the last start is checked above. Every start keeps
    # the entries of the last 30 seconds and adds its own, so one line is right after an earlier login of the account
    # too: a reboot lies between them, or for +relogin the first login's fixed waits here (15 s, the 8 s polkit probe,
    # 2 s) and the typing of the second (6 s). The pause that ends +recovery's crash loop removes the file.
    rc, starts, err = guest(f"su - {USER} -s /bin/bash -c 'cat ~/.local/state/lightxdm/startx-attempts'", timeout=60)
    start = starts.removesuffix("\n")
    check(f"{tag}: the session started once", rc == 0 and start.isascii() and start.isdecimal() and len(start) <= 18
          and qmp.login_start is not None and int(start) >= qmp.login_start,
          f"rc={rc}, {' '.join((starts + err).split())}")
    time.sleep(2)
    qmp.checked_cmd("screendump", filename=os.path.join(RUN, f"{tag}.png"), format="png")


def guest(cmd, timeout=600, stdin=None):
    """Run a command as ssh() does, but report a timeout as a failed command."""
    try:
        return ssh(cmd, timeout=timeout, stdin=stdin)
    except subprocess.TimeoutExpired:
        return -1, "", f"timed out after {timeout}s"


def installer_as_user(args, timeout=120):
    # No 2>&1: log() in lib/common.sh writes to stderr, which must stay out of the --json reports.
    return guest(f"su - {USER} -s /bin/bash -c '{INSTALLER} {args}'", timeout=timeout)


@contextmanager
def as_user(user, password):
    """Let every helper act as another account inside the block: they read these three globals when they are called."""
    global USER, PASSWORD, INSTALLER
    owner = USER, PASSWORD, INSTALLER
    USER, PASSWORD, INSTALLER = user, password, INSTALLER.replace(f"/home/{USER}/", f"/home/{user}/")
    try:
        yield
    finally:
        USER, PASSWORD, INSTALLER = owner


def copy_tree_for(user):
    """Copy the working tree out of USER's home, which other accounts cannot read; return whether that worked."""
    rc, out, err = guest(f"cp -a /home/{USER}/lightXDM /home/{user}/ && chown -R {user}: /home/{user}/lightXDM")
    check(f"working tree copied for {user}", rc == 0, f"rc={rc}, {(out + err).strip()}")
    return rc == 0


def doctor_failures():
    """Return whether --doctor --json reports an unhealthy system, the names of its failed checks and a detail text."""
    rc, out, err = installer_as_user("--doctor --json")
    try:
        report = json.loads(out)
        failed = {item["name"] for item in report["checks"] if item["status"] == "fail"}
        return (rc > 0 and report["healthy"] is False and report["issues"] >= 1, failed,
                f"rc={rc}, healthy={report['healthy']!r}, issues={report['issues']!r}, failed checks: {sorted(failed)}")
    except (ValueError, KeyError, TypeError) as exc:
        return False, set(), f"rc={rc}, unusable report: {exc!r}; {(out + err).strip()}"


def install_as_user(args, log_name, timeout=1800):
    install_name = "lightxdm-install" if MODE == "package" else "install.sh"
    try:
        rc, out, err = ssh(f"su - {USER} -s /bin/bash -c '{INSTALLER} {args}' 2>&1", timeout=timeout)
    except subprocess.TimeoutExpired:
        rc, out, err = -1, "", f"timed out after {timeout}s"
    with open(os.path.join(RUN, log_name), "w") as f:
        f.write(out + err)
    check(f"{install_name} {args} exits 0", rc == 0, (out + err)[-400:].strip())
    return rc == 0


def preset_user_check(tag):
    """Check that TTY1 asks only for USER's password; return whether it does."""
    command = "lightxdm-autologin" if MODE == "package" else f"bash /home/{USER}/lightXDM/enable-autologin.sh"
    rc, out, err = ssh(f"{command} --status")
    lines = out.splitlines()
    # A warning, for example about a start script that is gone, stands below them.
    preset = rc == 0 and len(lines) == 2 and lines[0] == "disabled" and lines[1].startswith(f"preset user {USER} (")
    check(f"{tag}: enable-autologin.sh --status names {USER}", preset, (out + err).strip())
    return preset


def tty1_restored_check(command):
    """Check that nothing of the preset user is left on TTY1 after an uninstall."""
    # ls fails as soon as one of the names is missing, so what it lists decides.
    rc, out, err = ssh("ls -d /etc/systemd/system/getty@tty1.service.d/*lightxdm* /etc/lightxdm/tty1-login 2>/dev/null; true")
    check(f"{command} gave TTY1 its user name prompt back", rc == 0 and not out, (out + err).strip())


def uninstall_as_user():
    rc, out, err = guest(f"su - {USER} -s /bin/bash -c 'cd ~/lightXDM && sudo bash uninstall.sh' 2>&1")
    with open(os.path.join(RUN, "uninstall.log"), "w") as f:
        f.write(out + err)
    check("uninstall.sh exits 0", rc == 0, (out + err)[-400:].strip())
    tty1_restored_check("uninstall.sh")
    return rc == 0


def seed_user_file(path, text):
    """Write text to ~/path as the user; return whether that worked."""
    rc, out, err = guest(f"su - {USER} -s /bin/bash -c 'umask 077 && mkdir -p ~/{os.path.dirname(path)} && "
                         f"cat > ~/{path}'", timeout=60, stdin=text.encode())
    check(f"~/{path} seeded as the user", rc == 0, f"rc={rc}, {(out + err).strip()}")
    return rc == 0


def user_file(path):
    """Return the text of ~/path, or the error text, which equals no expected text."""
    rc, out, err = guest(f"cat /home/{USER}/{path}", timeout=60)
    return out if rc == 0 else f"rc={rc}, {out}{err}"


def prepare_first_login():
    """Save the window manager for an LXQt user without settings; return False only when that failed."""
    return (TARGET != "lxqt" or guest(f"test -e /home/{USER}/{LXQT_CONF}", timeout=60)[0] == 0
            or seed_user_file(LXQT_CONF, LXQT_SEED))


def prepare_login_shell():
    """Give the user the mode's login shell and a startup file with a line of their own; return whether that worked."""
    # usermod accepts a missing shell with a warning only.
    rc, out, err = guest(f"test -x /usr/bin/{MODE} && usermod -s /usr/bin/{MODE} {USER} && getent passwd {USER}",
                         timeout=60)
    ok = rc == 0 and out.strip().endswith(f":/usr/bin/{MODE}")
    check(f"{MODE} is the login shell of {USER}", ok, f"rc={rc}, {(out + err).strip()}")
    return ok and seed_user_file(*LOGIN_SHELLS[MODE])


def shell_hook_checks():
    """Check the block and both reports about it. Return the startup file with the verified block or an empty string."""
    path, seed = LOGIN_SHELLS[MODE]
    begin, end = "# >>> lightXDM TTY1 auto-start >>>\n", "# <<< lightXDM TTY1 auto-start <<<\n"
    text = user_file(path)
    written = text.startswith(seed + begin) and text.endswith(end) and text.count(begin) == 1
    check(f"--setup-shell auto wrote one block after the user's line in ~/{path}", written, repr(text))
    _, out, err = installer_as_user("--doctor")
    check(f"--doctor reports the {MODE} hook as ok",
          f"Login shell auto-start: ok (/usr/bin/{MODE} via ~/{path})" in out.splitlines(), (out + err).strip())
    _, out, err = installer_as_user("--status")
    check(f"--status reports the {MODE} hook as managed",
          any(line.startswith(f"Login shell: /usr/bin/{MODE} ") and line.endswith(f" managed (~/{path})")
              for line in out.splitlines()), (out + err).strip())
    return text if written else ""


def login_shell_check(tag):
    # The hook execs the launcher, so the user's oldest process on tty1 still has the variable the shell exported.
    rc, out, err = guest(f"tr '\\0' '\\n' < /proc/$(pgrep -o -u {USER} -t tty1)/environ | "
                         f"grep -Fx LIGHTXDM_VM_LOGIN_SHELL={MODE}", timeout=60)
    check(f"{tag}: {MODE} started the TTY1 session", rc == 0, f"rc={rc}, {(out + err).strip()}")


def shell_removal_checks(original):
    """Remove the hook, then lightXDM itself; the user's own line has to outlive both."""
    path, seed = LOGIN_SHELLS[MODE]
    install_as_user("--setup-shell remove", "setup-shell-remove.log", timeout=120)
    text = user_file(path)
    check(f"--setup-shell remove leaves only the user's line in ~/{path}", text == seed, repr(text))
    # uninstall.sh strips the block only where it finds one, so put it back first.
    if text != seed or not install_as_user("--setup-shell auto", "setup-shell-again.log", timeout=120):
        return
    text = user_file(path)
    check(f"--setup-shell auto restored the block in ~/{path}", text == original, repr(text))
    if text == original and uninstall_as_user():
        text = user_file(path)
        check(f"uninstall.sh leaves the user's line in ~/{path}", text == seed, repr(text))


def gpg_pinentry():
    return "/usr/bin/pinentry-qt" if KEYRING == "kwallet" else "/usr/bin/pinentry-gnome3"


def prepare_gpg():
    """Start the desktop's pinentry, seed gpg-agent.conf and dry-run the setup; return whether all of it passed."""
    pinentry = gpg_pinentry()
    # The pinentry package leaves its GNOME and Qt libraries optional, so only starting the program shows they are there.
    rc, out, err = guest(f"su - {USER} -s /bin/bash -c '{pinentry} --version'", timeout=60)
    check(f"{pinentry} starts as the user", rc == 0, f"rc={rc}, {(out + err).strip()}")
    if rc != 0 or not seed_user_file(GPG_CONF, GPG_SEED):
        return False
    rc, out, err = installer_as_user(f"--de {TARGET} {GPG_ARGS} --dry-run")
    planned = rc == 0 and (f"GPG configuration ({KEYRING}): would comment out 1 pinentry-program line(s) "
                           "and add the managed block") in out
    check("--setup-gpg auto --dry-run plans the pinentry replacement", planned, f"rc={rc}, {(out + err).strip()}")
    text = user_file(GPG_CONF)
    check(f"--setup-gpg auto --dry-run leaves ~/{GPG_CONF} unchanged", text == GPG_SEED, repr(text))
    return planned and text == GPG_SEED


def gpg_session_checks(tag):
    """Check that a desktop process uses gpg-agent's SSH socket and that the agent knows the session's display."""
    var = "WAYLAND_DISPLAY" if SESSION_TYPE == "wayland" else "DISPLAY"
    _, out, err = run_in_session("gpgconf --list-dirs agent-ssh-socket; echo \"${WAYLAND_DISPLAY:-$DISPLAY}\"; "
                                 "gpg-connect-agent --no-autostart 'GETINFO std_startup_env' /bye | tr '\\0' '\\n'")
    agent_socket, display, *startup_env = out.splitlines() + ["", ""]
    # Not xinit's client: XFCE or Plasma can replace the value for the programs they start.
    _, env, env_err = guest(f"tr '\\0' '\\n' < /proc/$(pgrep -u {USER} -x {PROCS[-1]} | head -1)/environ"
                            " | grep ^SSH_AUTH_SOCK=", timeout=60)
    used = env.strip().partition("=")[2]
    check(f"{tag}: {PROCS[-1]} has gpg-agent's SSH socket in SSH_AUTH_SOCK", used != "" and used == agent_socket,
          f"SSH_AUTH_SOCK={used!r}, agent socket {agent_socket!r}, {(env_err + err).strip()}")
    # gpg-agent sends every variable as a data line of its own.
    agent_display = next((line.partition("=")[2] for line in (entry.removeprefix("D ") for entry in startup_env)
                          if line.startswith(f"{var}=")), "")
    names = [agent_display, display]
    if SESSION_TYPE == "x11":
        names = [name.removesuffix(".0") for name in names]  # :0 and :0.0 name the same screen
    check(f"{tag}: gpg-agent's startup {var} names the session's display", names[0] != "" and names[0] == names[1],
          f"agent {agent_display!r}, session {display!r}, {err.strip()}")


def loginmode_checks(qmp):
    if not install_as_user(f"--login-mode password --non-interactive --de {TARGET}",
                           "login-mode-password.log", timeout=120):
        return

    rc, out, err = ssh(f"set -o pipefail; id -u {USER} | cmp - /etc/lightxdm/owner-uid")
    check(f"password: /etc/lightxdm/owner-uid matches the UID of {USER}", rc == 0, (out + err).strip())
    rc, out, err = ssh(f"bash /home/{USER}/lightXDM/enable-autologin.sh --status")
    disabled = rc == 0 and out.strip() == "disabled"
    check("password: enable-autologin.sh --status reports disabled", disabled, (out + err).strip())
    rc, out, err = ssh("systemctl show -p ExecStart --value getty@tty1.service")
    password_getty = rc == 0 and bool(out.strip()) and "--autologin" not in out
    check("password: loaded getty@tty1.service ExecStart has no --autologin", password_getty,
          (out + err).strip() or "empty ExecStart")

    if KEYRING == "kwallet":
        module, option = "pam_kwallet5.so", "force_run"
    else:
        module, option = "pam_gnome_keyring.so", "auto_start"
    rc, out, err = ssh("cat /etc/pam.d/login")
    required = {f"auth [default=ignore] {module}", f"session optional {module} {option}"}
    missing = required.difference(" ".join(line.split()) for line in out.splitlines())
    check(f"password: /etc/pam.d/login has the {module} auth and session lines", rc == 0 and not missing,
          err.strip() or "missing " + ", ".join(sorted(missing)))

    # Only type credentials once the switch and the loaded getty agree on password login.
    if not (disabled and password_getty) or not reboot_and_login(qmp, "password"):
        return
    session_checks("password", qmp)
    if not install_as_user(f"--login-mode preset-user --non-interactive --de {TARGET}",
                           "login-mode-preset-user.log", timeout=120):
        return
    if not preset_user_check("preset-user") or not reboot_and_login(qmp, "preset-user", preset=True):
        return
    session_checks("preset-user", qmp)
    if not install_as_user("--login-mode autologin --non-interactive", "login-mode-autologin.log", timeout=120):
        return
    if reboot_and_login(qmp, "autologin", autologin=True):
        session_checks("autologin", qmp, autologin=True)


def fix_checks():
    """Break the launcher, the PAM lines and the display manager state, repair them with --fix; return True on success."""
    launcher = ".wayland-session" if SESSION_TYPE == "wayland" else ".xinitrc"
    launcher_path = f"/home/{USER}/{launcher}"

    def state():
        _, out, _ = guest(
            f"echo launcher=$(if [ -e {launcher_path} ]; then echo present; else echo absent; fi); "
            "echo pam=$(grep -cE '^(auth +[[]default=ignore]|session +optional) +pam_(gnome_keyring|kwallet5)[.]so' /etc/pam.d/login); "
            "echo gnome=$(grep -c 'lightXDM: GNOME on TTY1' /etc/pam.d/login); "
            "echo dm=$(systemctl is-enabled lxdm.service); "
            "echo getty=$(systemctl is-enabled getty@tty1.service); "
            "echo sha256=$(sha256sum < /etc/pam.d/login)", timeout=60)
        return dict(line.split("=", 1) for line in out.splitlines() if "=" in line)

    rc, out, err = guest(f"rm -f {launcher_path} && {STRIP_LIGHTXDM} && {STAND_IN_DM}", timeout=60)
    broken = state()
    ok = rc == 0 and {"launcher": "absent", "pam": "0", "gnome": "0", "dm": "enabled"}.items() <= broken.items()
    check("fix: launcher, PAM lines and display manager are broken on purpose", ok,
          f"rc={rc}, {broken}, {(out + err).strip()}")
    if not ok:
        return False

    faults = {"Session launcher", "PAM keyring", "Display managers"}
    if TARGET == "gnome":
        faults.add("PAM GNOME session type")
    unhealthy, failed, detail = doctor_failures()
    ok = unhealthy and faults <= failed
    check("fix: --doctor --json names every fault", ok, f"missing {sorted(faults - failed)}; {detail}")
    if not ok:
        return False

    rc, out, err = installer_as_user("--fix --dry-run")
    after = state()
    ok = rc == 0 and f"Fix plan for de={TARGET}" in out and after == broken
    check("fix: --fix --dry-run prints the plan and changes nothing", ok,
          f"rc={rc}, before {broken}, after {after}, {(out + err).strip()}")
    if not ok:
        return False

    rc, out, err = installer_as_user("--fix --non-interactive", timeout=600)
    with open(os.path.join(RUN, "fix.log"), "w") as f:
        f.write(out + err)
    summary = (out.strip().splitlines() or ["no output"])[-1]
    ok = rc == 0 and summary.startswith("Doctor: PASS")
    check("fix: --fix --non-interactive ends with Doctor: PASS", ok, f"rc={rc}, {summary}, {err[-400:].strip()}")
    if not ok:
        return False

    # The stand-in unit stays, disabled: a recorded, disabled display manager is the normal state after lightXDM
    # takes over, and login2 checks it through --doctor.
    repaired = {"launcher": "present", "pam": "2", "gnome": "1" if TARGET == "gnome" else "0",
                "dm": "disabled", "getty": "enabled"}
    after = state()
    rc, out, err = guest(f"cmp /home/{USER}/lightXDM/dotfiles/{launcher}-{TARGET} {launcher_path} && "
                         "grep -Fx lxdm.service /etc/lightxdm/disabled-display-managers", timeout=60)
    ok = rc == 0 and repaired.items() <= after.items()
    check("fix: launcher, PAM lines and display manager are repaired", ok, f"rc={rc}, {after}, {(out + err).strip()}")
    return ok


def login_and_check(qmp, tag, *, other=False):
    """Reboot, log in where TTY1 names the preset user and run the session checks; return whether the login was typed.

    other says that USER is not that preset user.
    """
    if not reboot_and_login(qmp, tag, preset=True, other=other):
        return False
    session_checks(tag, qmp)
    return True


def custom_session_checks(qmp):
    """Set the mode's session up through --install-session, log in to it, and install again over an edited template."""
    uwsm = MODE == "uwsm"
    launcher = ".wayland-session" if SESSION_TYPE == "wayland" else ".xinitrc"
    entry = f"/usr/share/{'wayland-sessions' if SESSION_TYPE == 'wayland' else 'xsessions'}/{TARGET}.desktop"
    template, choices = f".config/lightxdm/{launcher}-{TARGET}", ".local/state/lightxdm/install-choices"
    template_path, launcher_path = f"/home/{USER}/{template}", f"/home/{USER}/{launcher}"
    args = f"--install-session {TARGET}{' --uwsm' if uwsm else ''} --keyring gnome"
    # --uwsm only shapes a new template; --wayland reuses it.
    reuse_args = args.replace("--uwsm", "--wayland")

    def starts_session(text):
        if uwsm:
            return f"exec uwsm start -- {TARGET}" in text.splitlines()
        return any(line.startswith("exec ") and "openbox-session" in line for line in text.splitlines())

    def login(tag):
        if not login_and_check(qmp, tag):
            return False
        if uwsm:
            active = poll_ssh(f"sudo -u {USER} DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$(id -u {USER})/bus "
                              "systemctl --user is-active graphical-session.target", 60, interval=2,
                              expected_output="active")
            check(f"{tag}: graphical-session.target is active", active, "not active within 60s; see driver.log")
            if not active:
                _, journal, err = guest(f"journalctl -b _UID=$(id -u {USER}) -o cat | tail -n 60", timeout=60)
                log(f"{tag}: the user's journal:\n{journal}{err}")
        return True

    rc, out, err = installer_as_user("--list-sessions")
    check(f"--list-sessions names {entry}", rc == 0 and f"({entry})" in out + err, f"rc={rc}, {(out + err).strip()}")
    rc, out, err = installer_as_user("--list-sessions --json")
    try:
        found = [session for session in json.loads(out)["sessions"] if session["file"] == entry]
        ready = rc == 0 and len(found) == 1 and found[0]["ready"] is True and found[0]["suggested_id"] == TARGET
        detail = f"rc={rc}, {found}"
    except (ValueError, KeyError, TypeError) as exc:
        ready, detail = False, f"rc={rc}, unusable report: {exc!r}; {(out + err).strip()}"
    check(f"--list-sessions --json reports {TARGET} as ready", ready, detail)

    # A missing file is an error line here, so the output is empty only when the guest did not answer.
    sums = f"sha256sum {template_path} {launcher_path} /home/{USER}/{choices} 2>&1"
    _, before, _ = guest(sums, timeout=60)
    rc, out, err = installer_as_user(f"{args} --dry-run")
    _, after, _ = guest(sums, timeout=60)
    absent, _, _ = guest(f"test ! -e {template_path}", timeout=60)
    check("--install-session --dry-run previews the new template and writes nothing",
          rc == 0 and "template=create" in out + err and before != "" and after == before and absent == 0,
          f"rc={rc}, before {before!r}, after {after!r}, {(out + err).strip()}")

    if not install_as_user(f"{args} --non-interactive", "install.log") or not preset_user_check("install.sh"):
        return
    text = user_file(template)
    check("the template names its session entry and starts the session",
          f"# lightXDM source entry: {entry}" in text.splitlines() and starts_session(text), repr(text))
    _, out, err = guest(f"stat -c %a {launcher_path}", timeout=60)
    check("the launcher has mode 755", out.strip() == "755", (out + err).strip())
    text = user_file(choices)
    check(f"install-choices records de={TARGET}", f"de={TARGET}" in text.splitlines(), repr(text))
    if not login("login1"):
        return

    edit_rc, edited, edit_err = guest(f"echo '# a line the user wrote' >> {template_path} && sha256sum {template_path}",
                                      timeout=60)
    rc, out, err = installer_as_user(f"{reuse_args} --non-interactive", timeout=600)
    _, after, _ = guest(f"sha256sum {template_path}", timeout=60)
    check("a second --install-session keeps the edited template",
          edit_rc == rc == 0 and "Using existing session template" in out + err and after == edited,
          f"rc={rc}, edited {edited!r}, after {after!r}, {(edit_err + out + err).strip()}")
    rc, out, err = guest(f"cmp {template_path} {launcher_path}", timeout=60)
    text = user_file(template)
    check("the launcher equals the template after the second install", rc == 0 and starts_session(text),
          f"rc={rc}, {(out + err).strip()}, template {text!r}")
    if uwsm:
        rc, out, err = installer_as_user(f"{args} --non-interactive", timeout=600)
        _, after, _ = guest(f"sha256sum {template_path}", timeout=60)
        check("--uwsm on an existing template is refused and changes nothing",
              rc > 0 and "--uwsm only shapes a new template" in out + err and edit_rc == 0 and after == edited,
              f"rc={rc}, edited {edited!r}, after {after!r}, {(out + err).strip()}")
    login("login2")


def multiuser_checks(qmp):
    """Let a second account without sudo install, log in and uninstall beside the machine login owner."""
    launcher = ".wayland-session" if SESSION_TYPE == "wayland" else ".xinitrc"
    home = f"/home/{SECOND_USER}"
    home_files = (f"{home}/{launcher}", f"{home}/.local/state/lightxdm/install-choices")

    def shared_files():
        return guest("sha256sum /etc/pam.d/login /etc/lightxdm/owner-uid /etc/lightxdm/pam-keyring", timeout=60)

    def shared_unchanged(step):
        rc, out, err = shared_files()
        check(f"{SECOND_USER}'s {step} leaves the shared login files unchanged", rc == 0 and out == shared,
              f"rc={rc}, before {shared!r}, after {out!r}, {err.strip()}")

    rc, shared, err = shared_files()
    check("the shared login files are recorded", rc == 0, f"rc={rc}, {(shared + err).strip()}")
    if rc != 0:
        return
    rc, out, err = guest(f"useradd -m -s /bin/bash {SECOND_USER} && chpasswd", timeout=60,
                         stdin=f"{SECOND_USER}:{SECOND_PASSWORD}\n".encode())
    check(f"{SECOND_USER} is created with a password", rc == 0, f"rc={rc}, {(out + err).strip()}")
    if rc != 0:
        return
    id_rc, groups, _ = guest(f"id -nG {SECOND_USER}", timeout=60)
    second_rc, _, err = guest(f"su - {SECOND_USER} -s /bin/bash -c 'sudo -n true'", timeout=60)
    # The owner's sudo has to work, or a broken sudo would pass for a missing right.
    owner_rc, _, owner_err = guest(f"su - {USER} -s /bin/bash -c 'sudo -n true'", timeout=60)
    check(f"{SECOND_USER} has neither wheel nor sudo rights",
          id_rc == 0 and "wheel" not in groups.split() and second_rc == 1 and owner_rc == 0,
          f"groups {groups.split()}, sudo -n true: {SECOND_USER} rc={second_rc}, {USER} rc={owner_rc}, "
          f"{(err + owner_err).strip()}")
    if not copy_tree_for(SECOND_USER):
        return

    with as_user(SECOND_USER, SECOND_PASSWORD):
        installed = install_as_user(f"--no-packages --de {TARGET} --non-interactive", f"install-{USER}.log")
        shared_unchanged("install")
        if not installed:
            return
        rc, out, err = guest(" && ".join(f"test -f {path}" for path in home_files), timeout=60)
        check(f"{USER}'s launcher and install-choices exist", rc == 0, f"rc={rc}, {(out + err).strip()}")
        for option, args, message in (
                ("--pam-only", f"--de {TARGET}", "requires the machine login owner."),
                ("--login-mode", "autologin", f"Shared login configuration is skipped for {USER} (UID ")):
            rc, out, err = installer_as_user(f"{option} {args} --non-interactive")
            check(f"{USER}'s {option} is refused with the owner message", rc > 0 and message in out + err,
                  f"rc={rc}, {(out + err).strip()}")
            shared_unchanged(option)
        if not prepare_first_login():
            return

    if not login_and_check(qmp, "login1"):
        return
    with as_user(SECOND_USER, SECOND_PASSWORD):
        if not login_and_check(qmp, "second-login1", other=True):
            return
        shared_unchanged("login")
        if os.environ.get("LIGHTXDM_VM_KEEP") == "1":
            check("scenario finished", False, "LIGHTXDM_VM_KEEP=1 left the VM running after second-login1")
            return
        rc, out, err = guest(f"su - {USER} -s /bin/bash -c 'bash ~/lightXDM/uninstall.sh'", timeout=600)
        check(f"{USER}'s uninstall.sh ends with Home uninstall complete",
              rc == 0 and "Home uninstall complete." in out + err, f"rc={rc}, {(out + err)[-400:].strip()}")
        rc, out, err = guest(" && ".join(f"test ! -e {path}" for path in home_files), timeout=60)
        check(f"{USER}'s uninstall.sh removes the launcher and install-choices", rc == 0,
              f"rc={rc}, {(out + err).strip()}")
        shared_unchanged("uninstall")

    if not login_and_check(qmp, "login2"):
        return
    uninstall_as_user()
    rc, out, err = guest("test ! -e /etc/lightxdm/owner-uid", timeout=60)
    check("uninstall.sh removed the owner record", rc == 0, f"rc={rc}, {(out + err).strip()}")
    _, out, err = guest("grep -cE 'pam_(gnome_keyring|kwallet5)[.]so' /etc/pam.d/login", timeout=60)
    check("uninstall.sh left no keyring line in /etc/pam.d/login", out.strip() == "0", (out + err).strip())


def stop(signum, _frame):
    # QEMU runs in its own session. Raise into the driver's shutdown handler.
    raise RuntimeError(f"stopped by signal {signum}")


@contextmanager
def reserve_port(requested):
    lock_dir = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", f"lightxdm-vm-{os.getuid()}")
    os.makedirs(lock_dir, mode=0o700, exist_ok=True)
    info = os.lstat(lock_dir)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
        raise PermissionError(f"Expected a private port lock directory owned by the current user: {lock_dir}")

    candidates = (requested,) if requested is not None else range(2231, 65536)
    for port in candidates:
        # Keep one lock per port through shutdown, including the gap between the probe and QEMU's bind.
        with open(os.path.join(lock_dir, f"{port}.lock"), "a") as lock:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                with socket.socket() as probe:
                    probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)  # like QEMU, allow TIME_WAIT
                    probe.bind(("127.0.0.1", port))
            except OSError as exc:
                if exc.errno in (errno.EWOULDBLOCK, errno.EADDRINUSE):
                    continue
                raise
            yield port, lock
            return
    yield None, None


def main(argv=None):
    global PORT
    try:
        args = parse_args(argv)
    except ValueError as exc:
        print(f"vmtest.py: {exc}", file=sys.stderr)
        return 1
    configure(args)
    os.makedirs(RUN, exist_ok=True)
    with reserve_port(args.port) as (port, port_lock):
        if port is None:
            detail = (f"port {args.port} is in use (a VM kept with LIGHTXDM_VM_KEEP=1?)"
                      if args.port is not None else "no free SSH port")
            with open(RESULT, "w") as f:
                f.write(f"FAIL: {DESKTOP}: {detail}\nDONE pass=0 fail=1\n")
            return 0
        PORT = port
        return run_vm(port_lock)


def run_vm(port_lock):
    # A running QEMU takes the connect on qmp.sock, or answers EAGAIN while its one-client QMP queue is full (a
    # blocking connect would wait there forever). A stale socket refuses the connect and an absent one is not found;
    # any other error leaves the run to report what fails, as before.
    try:
        with socket.socket(socket.AF_UNIX) as probe:
            probe.setblocking(False)
            probe.connect(QMP_SOCK)
        served = True
    except OSError as exc:
        served = isinstance(exc, BlockingIOError)
    if served:
        with open(RESULT, "w") as f:
            f.write(f"FAIL: {DESKTOP}: {os.path.basename(RUN)} belongs to a running VM "
                    "(kept with LIGHTXDM_VM_KEEP=1?)\nDONE pass=0 fail=1\n")
        return 0
    # A machine that does not boot must not leave the logs and pictures of the run before.
    for name in os.listdir(RUN):
        if name.endswith((".log", ".png")):
            os.remove(os.path.join(RUN, name))
    with open(RESULT, "w"), open(os.path.join(RUN, "driver.log"), "w"):
        pass
    pin_host_key()
    proc = None
    qmp = None
    kept = False
    saved = {sig: signal.getsignal(sig) for sig in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT)}
    for sig, old in saved.items():
        if old is not signal.SIG_IGN:  # a run under nohup keeps ignoring SIGHUP, one in the background SIGINT
            signal.signal(sig, stop)
    try:
        proc = boot(port_lock)
        qmp = Qmp(QMP_SOCK)
        booted = proc.poll() is None and wait_ssh()
        check("VM boots and answers SSH", booted)
        if not booted:
            return 0
        if MODE == "package":
            with open(PACKAGE, "rb") as f:
                rc, _, err = ssh("cat > /root/lightxdm.pkg.tar.zst", stdin=f.read())
            check("package copied into the VM", rc == 0, err)
            install_package = "pacman -U --noconfirm /root/lightxdm.pkg.tar.zst 2>&1"
            rc, out, err = ssh(install_package, timeout=600)
            check("pacman -U installs lightxdm and prints the post_install note",
                  rc == 0 and "run as your regular user: lightxdm-install" in out, out[-400:])
        else:
            copied, detail = copy_working_tree()
            check("working tree copied into the VM", copied, detail)
            if not copied:
                return 0
        if MODE == "lightdm":
            rc, out, err = ssh("systemctl enable lightdm.service")
            check("lightdm.service enabled before install", rc == 0, (out + err).strip())
            if SESSION_TYPE == "x11":
                # As on a machine where only LightDM brought the X server.
                rc, out, err = ssh("pacman -D --asdeps xorg-server")
                check("xorg-server is only a dependency before install", rc == 0, (out + err).strip())
        if MODE in LOGIN_SHELLS and not prepare_login_shell():
            return 0
        if MODE == "gpg" and not prepare_gpg():
            return 0
        if FROM and not install_as_user(f"--de {FROM}", f"install-{FROM}.log"):
            return 0
        autologin = MODE in ("autologin", "loginmode", "recovery")
        install_args = f"--no-keyring --autologin --de {TARGET}" if autologin else f"--de {TARGET}"
        if MODE in LOGIN_SHELLS:
            install_args += " --setup-shell auto"
        if MODE == "gpg":
            install_args += f" {GPG_ARGS}"
        if MODE not in CUSTOM_SESSIONS and not install_as_user(install_args, "install.log"):
            return 0
        if not autologin and MODE not in CUSTOM_SESSIONS and not preset_user_check("install.sh"):
            return 0  # every login below would wait for the wrong prompt
        if MODE in LOGIN_SHELLS and not (hook_file := shell_hook_checks()):
            return 0  # without the hook both logins would only wait for their timeouts
        if MODE == "gpg":
            text = user_file(GPG_CONF)
            check(f"~/{GPG_CONF} holds the replaced line and the managed block",
                  text == (f"# lightXDM replaced: {GPG_SEED}# >>> lightXDM GPG setup >>>\n"
                           f"pinentry-program {gpg_pinentry()}\nenable-ssh-support\n"
                           "# <<< lightXDM GPG setup <<<\n"), repr(text))
        if MODE == "package":
            # The package ships the templates without the executable bit; the installer sets it.
            launcher = ".wayland-session" if SESSION_TYPE == "wayland" else ".xinitrc"
            _, out, err = ssh(f"stat -c %a /home/{USER}/{launcher}")
            check(f"lightxdm-install made ~/{launcher} executable from the packaged template",
                  out.strip() == "755", (out + err).strip())
            hook = "Checking the login files of lightXDM..."
            rc, out, err = ssh(install_package, timeout=600)
            check("reinstalling lightxdm ends with the quiet login files hook",
                  rc == 0 and out.rstrip().endswith(hook) and "lightXDM:" not in out and "lightxdm-update" not in out,
                  (out + err)[-400:])

            # Only a text in template-history.sha256 is renewed, such as the profile of v1.7.1.
            with open(os.path.join(os.path.dirname(__file__), "..", "start-block-171.sed"), encoding="utf-8") as f:
                older = shlex.quote(f.read())
            compare = f"cmp -s /home/{USER}/.bash_profile /usr/share/lightxdm/dotfiles/.bash_profile"
            seed = (f"sed -i {older} .bash_profile && "
                    'sed -i "s|^.*  \\.bash_profile$|$(sha256sum .bash_profile)|" .local/state/lightxdm/installed-dotfiles')
            old_rc, _, old_err = ssh(f"su - {USER} -s /bin/bash -c {shlex.quote(seed)}")
            before, _, _ = ssh(compare)
            rc, out, err = ssh(install_package, timeout=600)
            after, _, _ = ssh(compare)
            renewed = f"lightXDM: renewed the login files of {USER}."
            check(f"reinstalling lightxdm renews an older ~/.bash_profile and names {USER} last",
                  old_rc == rc == after == 0 and before == 1 and out.rstrip().endswith(f"{hook}\n{renewed}"),
                  f"setup={old_rc}, pacman={rc}, cmp={before}/{after}, {old_err}{(out + err)[-400:]}")
            # The package's pacman hook speaks up after a util-linux transaction only while login.pacnew waits.
            _, version, _ = ssh("pacman -Q util-linux | cut -d' ' -f2")
            with open(os.path.join(VM_DIR, "pkgcache", f"util-linux-{version.strip()}-x86_64.pkg.tar.zst"), "rb") as f:
                rc, _, err = ssh("cat > /root/util-linux.pkg.tar.zst", stdin=f.read())
            check("util-linux package copied into the VM", rc == 0, err)
            rc, out, err = ssh("pacman -U --noconfirm /root/util-linux.pkg.tar.zst 2>&1", timeout=600)
            check("reinstalling util-linux runs the lightXDM hook, quiet without login.pacnew",
                  rc == 0 and "(lightXDM)" in out and "login.pacnew is waiting" not in out, out[-400:])
            _, out, err = ssh("cp /etc/pam.d/login /etc/pam.d/login.pacnew && "
                              "pacman -U --noconfirm /root/util-linux.pkg.tar.zst 2>&1; rm -f /etc/pam.d/login.pacnew",
                              timeout=600)
            check("with /etc/pam.d/login.pacnew waiting, the hook reminds to run lightxdm-update",
                  "login.pacnew is waiting" in out and "run lightxdm-update" in out, out[-400:])
        if MODE == "lightdm":
            _, out, err = ssh("systemctl is-enabled lightdm.service")
            check("install.sh disabled lightdm.service", out.strip() == "disabled", (out + err).strip())
            rc, _, err = ssh("grep -Fxq lightdm.service /etc/lightxdm/disabled-display-managers")
            check("install.sh recorded lightdm.service", rc == 0, err.strip())
            if SESSION_TYPE == "x11":
                _, out, err = ssh("pacman -Rsp --print-format %n lightdm-gtk-greeter lightdm")
                check("removing LightDM would leave xorg-server installed",
                      "lightdm" in out.split() and "xorg-server" not in out.split(), (out + err).strip())
        if autologin:
            rc, out, err = ssh(f"bash /home/{USER}/lightXDM/enable-autologin.sh --status")
            check(f"enable-autologin.sh --status reports enabled for {USER}",
                  rc == 0 and out.startswith(f"enabled for {USER}"), (out + err).strip())
        if not prepare_first_login():
            return 0
        lane_checks = {"recovery": recovery_checks, "custom": custom_session_checks,
                       "uwsm": custom_session_checks, "multiuser": multiuser_checks}.get(MODE)
        if lane_checks:
            lane_checks(qmp)
            if os.environ.get("LIGHTXDM_VM_KEEP") == "1":
                kept = True
                log(f"LIGHTXDM_VM_KEEP=1: VM left running (qemu pid {proc.pid}, SSH port {PORT})")
            return 0
        login1_ok = reboot_and_login(qmp, "login1", autologin=autologin, preset=not autologin)
        if login1_ok:
            session_checks("login1", qmp, autologin=autologin)
            rc, out, err = ssh("journalctl -b -q -t lightxdm -o cat")
            check("login1: default session has no lightxdm journal entries", rc == 0 and not out.strip(),
                  (out + err).strip())
            stdout = launcher_stdout()
            check("login1: the default session launcher writes to /dev/tty1", stdout == "/dev/tty1", stdout)
        if os.environ.get("LIGHTXDM_VM_KEEP") == "1":
            kept = True
            log(f"LIGHTXDM_VM_KEEP=1: VM left running (qemu pid {proc.pid}, SSH port {PORT})")
            check("scenario finished", False, "LIGHTXDM_VM_KEEP=1 left the VM running after login1")
            return 0
        if MODE == "loginmode" and login1_ok:
            loginmode_checks(qmp)
        elif MODE == "relogin":
            if login1_ok:
                lock_keyring("relogin")
            if login1_ok and relogin(qmp, "relogin"):
                session_checks("relogin", qmp)
        elif login1_ok and (MODE != "fix" or fix_checks()):
            rc, out, err = ssh(f"su - {USER} -s /bin/bash -c 'mkdir -p ~/.config/lightxdm && "
                               ": > ~/.config/lightxdm/session-journal'")
            check("session-journal marker created as the user", rc == 0, (out + err).strip())
            if reboot_and_login(qmp, "login2", autologin=autologin, preset=not autologin):
                session_checks("login2", qmp, autologin=autologin)
                # A quiet session (Plasma logs through systemd user units) prints nothing to the launcher,
                # so check where the launcher writes rather than whether it wrote anything.
                stdout = launcher_stdout()
                _, lines, _ = ssh("journalctl -b -q -t lightxdm -o cat | wc -l")
                check("login2: with session-journal the session launcher writes to a journal stream",
                      stdout.startswith("socket:"), f"stdout={stdout}, lightxdm journal lines={lines.strip()}")
        if MODE in LOGIN_SHELLS and login1_ok:
            shell_removal_checks(hook_file)
        if MODE == "gpg" and login1_ok:
            install_as_user("--setup-gpg remove", "setup-gpg-remove.log", timeout=120)
            text = user_file(GPG_CONF)
            check(f"--setup-gpg remove restores the user's line in ~/{GPG_CONF}", text == GPG_SEED, repr(text))
        if MODE == "lightdm":
            uninstall_as_user()
            _, out, err = ssh("systemctl is-enabled lightdm.service")
            check("uninstall.sh re-enabled lightdm.service", out.strip() == "enabled", (out + err).strip())
            _, out, err = ssh("readlink -f /etc/systemd/system/display-manager.service")
            check("display-manager.service points to lightdm.service", out.strip().endswith("/lightdm.service"),
                  (out + err).strip())
            rc, _, err = ssh("test ! -e /etc/lightxdm/disabled-display-managers")
            check("uninstall.sh removed the display-manager state file", rc == 0, err.strip())
        if MODE == "package" and login1_ok:
            # lightxdm-update leaves what the user changed: an edited session file stays (a template that this home has
            # not seen goes beside it as *.lightxdm-new) and a display manager enabled again stays enabled.
            session = ".wayland-session" if SESSION_TYPE == "wayland" else ".xinitrc"
            session_path = f"/home/{USER}/{session}"
            template = f"/usr/share/lightxdm/dotfiles/{session}-{TARGET}"
            seed = (f"echo '# a line of an older template' >> {session} && "
                    f'sed -i "s|^.*  \\{session}$|$(sha256sum {session})|" .local/state/lightxdm/installed-dotfiles && '
                    f"echo '# a line the user wrote' >> {session}")
            rc, before, err = ssh(f"su - {USER} -s /bin/bash -c {shlex.quote(seed)} && {STAND_IN_DM} && "
                                  f"sha256sum < {session_path}")
            session_sum = before.strip()
            check(f"edited ~/{session} by hand and enabled a display manager again", rc == 0, (before + err).strip())
            rc, out, err = ssh(f"su - {USER} -s /bin/bash -c 'lightxdm-update' 2>&1", timeout=1800)
            with open(os.path.join(RUN, "update-user-changes.log"), "w") as f:
                f.write(out + err)
            _, after, _ = ssh(f"sha256sum < {session_path}")
            rc_new, _, _ = ssh(f"cmp -s {session_path}.lightxdm-new {template}")
            check(f"lightxdm-update leaves the edited ~/{session} alone and puts the template beside it",
                  rc == 0 and after.strip() == session_sum and rc_new == 0
                  and "has your own edits, so --update leaves it alone" in out, out[-400:])
            _, enabled, _ = ssh("systemctl is-enabled lxdm.service")
            check("lightxdm-update leaves the re-enabled display manager enabled and names the command",
                  enabled.strip() == "enabled" and "sudo systemctl disable lxdm.service" in out, out[-400:])
            rc, out, err = ssh("systemctl disable lxdm.service && rm -f /etc/systemd/system/lxdm.service && "
                               "systemctl daemon-reload")
            check("removed the stand-in display manager before the next login", rc == 0, (out + err).strip())
            # Removing only lightXDM's lines by hand brings back the file util-linux ships, which pacman calls
            # unmodified, just as after a .pacnew merge; --update must still leave the user's removal alone.
            login_stock = "LC_ALL=C pacman -Qii util-linux | grep -F '/etc/pam.d/login [unmodified]'"
            rc, out, err = ssh(f"{STRIP_LIGHTXDM} && {login_stock}")
            check("removing lightXDM's lines by hand leaves /etc/pam.d/login as util-linux ships it", rc == 0,
                  (out + err).strip())
            for attempt in ("hand-edit", "hand-edit-after-merge"):
                rc, out, err = ssh(f"su - {USER} -s /bin/bash -c 'lightxdm-update' 2>&1", timeout=1800)
                with open(os.path.join(RUN, f"update-{attempt}.log"), "w") as f:
                    f.write(out + err)
                _, lines, _ = ssh("grep -cE 'pam_(gnome_keyring|kwallet5)[.]so' /etc/pam.d/login")
                check(f"{attempt}: lightxdm-update leaves out the keyring lines removed by hand and names --pam-only",
                      rc == 0 and "which has your own edits" in out and lines.strip() == "0"
                      and f"--pam-only --de {TARGET}," in out, out[-400:])
                if TARGET == "gnome":
                    _, blocks, _ = ssh("grep -c 'lightXDM: GNOME on TTY1' /etc/pam.d/login")
                    check(f"{attempt}: lightxdm-update leaves out the GNOME block removed by hand and names --pam-only",
                          "GNOME session-type block is not in" in out and blocks.strip() == "0"
                          and "--pam-only --de gnome --no-keyring" in out, out[-400:])
                if attempt == "hand-edit-after-merge":
                    # The command the note names puts lightXDM's PAM lines back and changes nothing else.
                    choices = f"/home/{USER}/.local/state/lightxdm/install-choices"
                    before_rc, choices_before, _ = ssh(f"sha256sum < {choices}")
                    rc, out, err = ssh(f"su - {USER} -s /bin/bash -c "
                                       f"'lightxdm-install --pam-only --de {TARGET}' 2>&1", timeout=600)
                    with open(os.path.join(RUN, "pam-only.log"), "w") as f:
                        f.write(out + err)
                    _, lines, _ = ssh("grep -cE '^(auth +[[]default=ignore]|session +optional) +pam_(gnome_keyring|kwallet5)[.]so' /etc/pam.d/login")
                    _, blocks, _ = ssh("grep -c 'lightXDM: GNOME on TTY1' /etc/pam.d/login")
                    after_rc, choices_after, _ = ssh(f"sha256sum < {choices}")
                    _, session_now, _ = ssh(f"sha256sum < {session_path}")
                    check("lightxdm-install --pam-only puts lightXDM's PAM lines back and changes nothing else",
                          rc == 0 and lines.strip() == "2" and blocks.strip() == ("1" if TARGET == "gnome" else "0")
                          and before_rc == after_rc == 0 and choices_after == choices_before
                          and session_now.strip() == session_sum,
                          out[-400:])
                    break
                # A pacdiff merge that takes util-linux's login.pacnew drops every lightXDM line and writes the file
                # (here, touch), and the version it brings differs from lightXDM's backup (here, a backup taken from
                # an older util-linux). The upgrade that wrote that .pacnew logged the .pacnew and then the upgrade
                # after the backup was made (here, both a second after the echo moves the backup's ctime, so the
                # file's write lies in the minute before them, as an upgrade's own write would); without the .pacnew
                # line --update reads a silent upgrade instead.
                rc, out, err = ssh("echo '# a line an older util-linux shipped' >> /etc/pam.d/login.lightxdm.bak && "
                                   "touch /etc/pam.d/login && "
                                   "stamp=\"[$(date -d @$(( $(stat -c %Z /etc/pam.d/login.lightxdm.bak) + 1 )) +%FT%T%z)]\""
                                   " && version=\"$(pacman -Q util-linux | cut -d' ' -f2)\" && printf '%s [ALPM] %s\\n'"
                                   " \"$stamp\" 'warning: /etc/pam.d/login installed as /etc/pam.d/login.pacnew'"
                                   " \"$stamp\" \"upgraded util-linux ($version -> $version)\""
                                   f" >> /var/log/pacman.log && {login_stock}")
                check("a simulated .pacnew merge left /etc/pam.d/login as util-linux ships it", rc == 0,
                      (out + err).strip())
                rc, out, err = ssh(f"su - {USER} -s /bin/bash -c 'lightxdm-update' 2>&1", timeout=1800)
                with open(os.path.join(RUN, "update.log"), "w") as f:
                    f.write(out + err)
                check("lightxdm-update reruns the saved choices",
                      rc == 0 and f"Updating with the saved choices: --de {TARGET}" in out, out[-400:])
                check("lightxdm-update reports the keyring lines the merge removed", "keyring lines are missing" in out,
                      out[-400:])
                _, out, err = ssh("grep -cE '^(auth +[[]default=ignore]|session +optional) +pam_(gnome_keyring|kwallet5)[.]so' /etc/pam.d/login")
                check("lightxdm-update added the keyring lines back", out.strip() == "2", (out + err).strip())
                if TARGET == "gnome":
                    _, out, err = ssh("grep -c 'lightXDM: GNOME on TTY1' /etc/pam.d/login")
                    check("lightxdm-update put the GNOME block back after the .pacnew merge", out.strip() == "1",
                          (out + err).strip())
                rc, out, err = ssh("test -s /etc/lightxdm/pam-login-base")
                check("lightxdm-update recorded the version the .pacnew merge brought", rc == 0, (out + err).strip())
                # Removing lightXDM's lines by hand after the merge brings back the merged version: still the user's.
                rc, out, err = ssh(f"{STRIP_LIGHTXDM} && {login_stock}")
                check("removing lightXDM's lines after the merge leaves the merged version", rc == 0,
                      (out + err).strip())
            if reboot_and_login(qmp, "login3", preset=True):
                session_checks("login3", qmp)
            rc, out, err = ssh(f"su - {USER} -s /bin/bash -c 'sudo lightxdm-uninstall' 2>&1", timeout=600)
            with open(os.path.join(RUN, "uninstall.log"), "w") as f:
                f.write(out + err)
            check("sudo lightxdm-uninstall exits 0", rc == 0, out[-400:])
            tty1_restored_check("lightxdm-uninstall")
            _, out, err = ssh("grep -cE 'pam_(gnome_keyring|kwallet5)[.]so' /etc/pam.d/login")
            check("lightxdm-uninstall left no keyring line in /etc/pam.d/login", out.strip() == "0",
                  (out + err).strip())
            rc, _, err = ssh(f"test ! -e /home/{USER}/.local/state/lightxdm/install-choices")
            check("lightxdm-uninstall removed the saved install choices", rc == 0, err.strip())
            rc, _, err = ssh(f"test ! -e {session_path}.lightxdm-new")
            check(f"lightxdm-uninstall removed ~/{session}.lightxdm-new", rc == 0, err.strip())
            # The merged version stays: uninstall never puts the older backup back over it.
            rc, out, err = ssh(f"test ! -e /etc/lightxdm/pam-login-base && {login_stock}")
            check("lightxdm-uninstall removed the merge record and left /etc/pam.d/login as util-linux ships it",
                  rc == 0, (out + err).strip())
            rc, out, err = ssh("pacman -R --noconfirm lightxdm 2>&1", timeout=600)
            check("pacman -R removes lightxdm and prints the pre_remove note",
                  rc == 0 and "run sudo lightxdm-uninstall" in out, out[-400:])
            rc, _, err = ssh("test ! -e /usr/share/lightxdm && test ! -e /usr/bin/lightxdm-install")
            check("pacman -R left no lightxdm files", rc == 0, err.strip())
    except Exception as exc:  # report and shut down, never hang the harness
        check("driver ran without errors", False, repr(exc))
    finally:
        for sig in saved:  # a second signal must not cut the shutdown short
            signal.signal(sig, signal.SIG_IGN)
        if proc is not None and not kept:
            if proc.poll() is not None:
                # QEMU has exited (the port was taken after the check above, a crash): a poweroff would reach
                # whatever answers on the port now, such as a VM kept there.
                try:
                    with open(os.path.join(RUN, "qemu.log"), errors="replace") as f:
                        tail = f.read().strip()[-400:]
                except OSError as exc:
                    tail = repr(exc)
                check("QEMU ran until the shutdown", False, tail)
            else:
                try:
                    if qmp is None:
                        # Startup may have lost the port to an unrelated listener before QMP became ready.
                        proc.terminate()
                    else:
                        ssh("systemctl poweroff", timeout=20)
                except Exception:
                    pass
                try:
                    proc.wait(timeout=60)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
        passed = sum(r.startswith("PASS") for r in results)
        failed = sum(r.startswith("FAIL") for r in results)
        with open(RESULT, "a") as f:
            f.write(f"DONE pass={passed} fail={failed}" + (" kept" if kept else "") + "\n")
        for sig, old in saved.items():
            signal.signal(sig, old)
    return 0


if __name__ == "__main__":
    sys.exit(main())
