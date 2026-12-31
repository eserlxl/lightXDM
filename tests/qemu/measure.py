#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
"""Compare four password logins to Xfce on X11 in snapshots of one Arch guest."""
import argparse
import csv
import fcntl
import json
import math
import os
import random
import re
import shlex
import signal
import statistics
import subprocess
import sys
import threading
import time
from collections import Counter
from contextlib import closing, contextmanager
from pathlib import Path

import vmtest as vm
from measure_guest import LEARN, MIN_MATCH, REFERENCE

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[1]
GUEST = "/usr/local/bin/measure_guest.py"
CONFIGS = ("tty1", "lightxdm", "ly", "sddm")
ENTERS = {"tty1": 3, "lightxdm": 2, "ly": 1, "sddm": 1}
ATTEMPTS = 2
RULES = dict(enters=ENTERS, attempt_factor=ATTEMPTS, min_match=MIN_MATCH)
LAUNCHERS = {
    "tty1": ["/usr/bin/startx"],
    "lightxdm": ["/usr/bin/startx"],
    "ly": ["/usr/bin/X", "/usr/bin/Xorg", "/usr/lib/Xorg", "/etc/ly/setup.sh"],
    "sddm": ["/usr/share/sddm/scripts/Xsession"],
}
# Linux comm names, including the 15-byte prefix of sddm-greeter-qt6.
OWN = {
    "tty1": ["agetty", "login", "bash", "startx", "xinit"],
    "lightxdm": ["agetty", "login", "bash", "startx", "xinit"],
    "ly": ["ly-dm"],
    "sddm": ["sddm", "sddm-helper", "sddm-greeter", "sddm-greeter-qt"],
}
X_SERVER = ["X", "Xorg", "Xorg.wrap"]
TIMES = ["start_ms", "password_ms", "xfce_ms"]
MEMORY = ["used_mib", "pss_mib", "login_mib", "x_mib", "processes"]
SAMPLES = [f"{phase}_{key}" for phase in ("prompt", "desktop") for key in MEMORY]
VALUES = TIMES + SAMPLES + ["steal_ms", "load_before", "load_after"]
FIELDS = ["round", "position", "configuration", "state", "reason", *VALUES]
EXEC = re.compile(r"(\d+)\.(\d{1,9}):\s+sched_process_exec: filename=(.*?) pid=(\d+) old_pid=(\d+)")


def parse_trace(trace):
    starts = []
    for line in trace.splitlines():
        if "entries-in-buffer/entries-written:" in line:
            kept, written = line.split(":", 1)[1].split()[0].split("/")
            if kept != written:
                raise ValueError("exec trace wrapped")
        if "LOST " in line and " EVENTS" in line:
            raise ValueError("lost exec trace events")
        if "sched_process_exec:" in line:
            match = EXEC.search(line)
            if not match:
                raise ValueError(f"unrecognised exec event: {line}")
            sec, fraction, path, pid, old = match.groups()
            starts.append(dict(ns=int(sec + fraction.ljust(9, "0")), path=path, pid=int(pid), old_pid=int(old)))
    return sorted(starts, key=lambda event: event["ns"])


def timings(config, raw, settings):
    enters = raw["enters"]
    if len(enters) != ENTERS[config]:
        raise ValueError(f"expected {ENTERS[config]} Enter presses, saw {len(enters)}")
    password = enters[1 if config in ("tty1", "lightxdm") else 0]["ns"]
    begin, ready = enters[-1], raw["ready"]
    interval = ready["ns"] - begin["ns"]
    ticks = ready["steal_ticks"] - begin["steal_ticks"]
    if not 0 < interval <= settings["limit_s"] * 10**9 or ticks < 0:
        raise ValueError("invalid Enter to ready interval or steal counter")
    raw["exec"] = [e for e in parse_trace(raw["trace"]) if password <= e["ns"] <= ready["ns"]]
    del raw["trace"]

    def first(label, paths):
        for event in raw["exec"]:
            if event["ns"] >= begin["ns"] and event["path"] in paths:
                return event
        raise ValueError(f"no {label} in exec trace, expected " + " or ".join(paths))

    raw["launcher"] = first("launcher", settings["launchers"][config])
    # Ly uses Arch's /usr/sbin link to /usr/bin.
    xfce = first("startxfce4", ["/usr/bin/startxfce4", "/usr/sbin/startxfce4"])
    # Dropping a desktop that was ready before the client could look would remove the fastest logins.
    early = "ready at the first look, times are upper limits" if ready["first_ns"] == ready["ns"] else ""
    return dict(state="ok", reason=early, steal_ms=ticks * 1000 / raw["hz"],
                start_ms=(ready["ns"] - raw["launcher"]["ns"]) / 10**6,
                password_ms=None if config == "tty1" else interval / 10**6,
                xfce_ms=(ready["ns"] - xfce["ns"]) / 10**6)


def memory_values(sample, own, server):
    tasks = sample["processes"]

    def pss(names=None):
        return sum(kib for _, name, kib in tasks if names is None or name in names) / 1024

    return dict(used_mib=sample["used_kib"] / 1024, pss_mib=pss(), login_mib=pss(own),
                x_mib=pss(server), processes=len(tasks))


def write_json(path, data):
    temp = path.with_suffix(".tmp")
    temp.write_text(json.dumps(data, indent=2) + "\n")
    temp.replace(path)


def host(*args):
    return subprocess.check_output(args, text=True).strip()


def guest(command, data=None, timeout=120):
    rc, out, err = vm.guest(command, stdin=data, timeout=timeout)
    if rc:
        raise RuntimeError(f"{command} exited {rc}: {(out + err).strip()[-500:]}")
    return out.strip()


@contextmanager
def machine(work, settings, config, snapshot=False):
    with vm.reserve_port(None) as (vm.PORT, lock):
        if lock is None:
            raise RuntimeError("no free SSH port")
        vm.pin_host_key()
        disk = work / f"{config}.qcow2"
        proc = vm.boot(lock, dict(settings["machine"], overlay=str(disk), snapshot=snapshot))
        try:
            qmp = vm.Qmp(vm.QMP_SOCK)
            with closing(qmp.s), closing(qmp.f):
                if proc.poll() is not None or not vm.wait_ssh():
                    raise RuntimeError("guest did not answer SSH, see qemu.log and serial.log")
                try:
                    guest("systemctl is-system-running --wait")
                    yield qmp
                    if proc.poll() is not None:
                        raise RuntimeError("QEMU exited before poweroff")
                finally:
                    if proc.poll() is None:
                        vm.guest("systemctl poweroff", timeout=20)
                        if proc.wait(timeout=90):
                            raise RuntimeError("QEMU exited with an error at poweroff")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()


def qemu_version():
    return host("qemu-system-x86_64", "--version").split()[3]


def environment(settings):
    packages = guest("pacman -Q linux systemd xorg-server xorg-xinit xfce4-session xfce4-panel "
                     "xfdesktop xfwm4 xfconf xfce4-settings gnome-keyring ly sddm python libx11 pam util-linux")
    versions = dict(line.split() for line in packages.splitlines())
    for name, version in (("ly", "1.4.1"), ("sddm", "0.21.0")):
        if versions[name].rsplit("-", 1)[0].split(":")[-1] != version:
            raise RuntimeError(f"expected {name} {version}, found {versions[name]}")
    versions["lightXDM"] = host("git", "-C", REPO, "describe", "--tags", "--always", "--dirty")
    cores = set()
    for block in Path("/proc/cpuinfo").read_text().strip().split("\n\n"):
        cpu = dict(line.split(":", 1) for line in block.splitlines() if ":" in line)
        cpu = {k.strip(): v.strip() for k, v in cpu.items()}
        cores.add((cpu["physical id"], cpu["core id"]))
    kib = int(Path("/proc/meminfo").read_text().splitlines()[0].split()[1])
    return dict(guest=versions, qemu=qemu_version(), machine=settings["machine"],
                host=dict(cpu=cpu["model name"], cores=len(cores), memory_mib=kib / 1024))


def keep_only(packages):
    # An image built for more desktops holds packages that change a login: with kwallet-pam installed, the PAM
    # files of Ly and SDDM also start ksecretd. Leave only what a new image for these packages would hold.
    guest(f"""set -e
pacman -D --asdeps $(pacman -Qqe) >/dev/null
for name in {shlex.join(packages)}; do
    pacman -D --asexplicit $(pacman -Qqg "$name" 2>/dev/null || echo "$name") >/dev/null
done
pacman -Qqd | pacman -Rnsu --noconfirm - >/dev/null""", timeout=600)


def configure_base(work, settings):
    guest("pacman -Syu --noconfirm --ignore linux " + shlex.join(settings["packages"]), timeout=1800)
    keep_only(["base", "linux", "mkinitcpio", "openssh", "sudo", *settings["packages"]])  # see build-image.sh
    (work / "packages.txt").write_text(guest("pacman -Q") + "\n")
    timers = {"man-db.timer", "shadow.timer", "archlinux-keyring-wkd-sync.timer", "fstrim.timer"}
    timers.update(word for word in guest("systemctl list-timers --all --plain --no-legend --full").split()
                  if word.endswith(".timer"))
    settings["timers"] = sorted(timers)
    guest("systemctl mask serial-getty@ttyS0.service " + shlex.join(settings["timers"]))
    guest("if test -d /home/tester/.config; then mv /home/tester/.config /home/tester/.config.before; fi")
    guest(f"cat > {GUEST}", (HERE / "measure_guest.py").read_bytes())
    entry = ("[Desktop Entry]\nType=Application\nName=Xfce login measurement\nOnlyShowIn=XFCE;\n"
             f"Exec=/usr/bin/python3 -B {GUEST} ready {settings['poll_ms']} {settings['limit_s']}\n")
    guest("install -d /etc/xdg/autostart && cat > /etc/xdg/autostart/measure.desktop", entry.encode())
    write_json(work / "environment.json", environment(settings))


def configure_login(work, config, settings):
    if config == "tty1":
        guest("su - tester -c 'cat > ~/.xinitrc'", b"""#!/bin/sh
for file in /etc/X11/xinit/xinitrc.d/?*.sh; do
    [ -x "$file" ] && . "$file"
done
exec startxfce4
""")
    elif config == "lightxdm":
        ok, detail = vm.copy_working_tree(exclude=work)
        if not ok:
            raise RuntimeError(detail)
        rc, out, err = vm.installer_as_user("--de xfce --no-packages --password-login", timeout=600)
        if rc:
            raise RuntimeError(f"install.sh exited {rc}: {(out + err)[-500:]}")
        # The login file runs the script that watches the start from the folder of the package.
        guest(f"install -Dm755 -t /usr/share/lightxdm/lib /home/{vm.USER}/lightXDM/lib/start-guard.sh")
    elif config == "ly":
        settings["ly_session_index"] = int(guest(f"python3 -B {GUEST} save-ly"))
        guest("systemctl disable getty@tty1.service && systemctl enable ly@tty1.service")
    elif config == "sddm":
        guest("install -d -o sddm -g sddm /var/lib/sddm && umask 077 && "
              "cat > /var/lib/sddm/state.conf && chown sddm:sddm /var/lib/sddm/state.conf",
              b"[Last]\nUser=tester\nSession=/usr/share/xsessions/xfce.desktop\n")
        guest("systemctl enable sddm.service")


def type_login(qmp, config):
    if config in ("tty1", "lightxdm"):
        qmp.type(vm.USER + "\n")
        time.sleep(3)
    qmp.type(vm.PASSWORD + "\n")
    if config == "tty1":
        time.sleep(3)
        qmp.type("startx\n")


def check_prompt(config):
    prompt = {"ly": "pgrep -x ly-dm && grep -aFq 'Xfce Session' /dev/vcs1",
              "sddm": "pgrep -x 'sddm-greeter.*'"}.get(config, vm.LOGIN_PROMPT)
    if not vm.poll_ssh(prompt, 60, 2):
        raise RuntimeError(f"no login prompt ({prompt})")
    if config == "ly":
        guest(f"python3 -B {GUEST} check-ly")


def login(qmp, config, settings, raw, shots=None):
    check_prompt(config)
    command = f"python3 -B {GUEST} record {ENTERS[config]} {settings['settle_s']} {settings['limit_s']}"
    with subprocess.Popen(vm.ssh_command(command), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, text=True) as recorder:
        deadline = threading.Timer(2 * settings["settle_s"] + settings["limit_s"] + 60, recorder.kill)
        deadline.start()
        try:
            for line in recorder.stdout:
                try:
                    message = json.loads(line)
                except ValueError:
                    raise RuntimeError((line + recorder.stdout.read()).strip()[-500:]) from None
                raw.update(message)
                for key, phase in (("prompt", "prompt"), ("ready", "ready"), ("later_ns", "later")):
                    if shots and key in message:
                        qmp.checked_cmd("screendump", filename=str(shots / f"{config}-{phase}.png"), format="png")
                if "prompt" in message:
                    type_login(qmp, config)
            if recorder.wait() or "desktop" not in raw:
                raise RuntimeError("recorder exited before completing both samples")
        finally:
            deadline.cancel()
            if recorder.poll() is None:
                recorder.kill()


def prepare(work, settings):
    original = Path(settings["vm_dir"]) / "root.img"
    base = work / "base.qcow2"
    reference = work / "reference.json"
    (work / "raw").mkdir()
    for config in ("base", *CONFIGS):
        print(f"Preparing {config}", flush=True)
        disk = work / f"{config}.qcow2"
        backing = original if config == "base" else base
        host("qemu-img", "create", "-f", "qcow2", "-F", "raw" if config == "base" else "qcow2",
             "-b", backing, disk)
        with machine(work, settings, config):
            if config == "base":
                configure_base(work, settings)
            else:
                configure_login(work, config, settings)
        if config != "base":
            with machine(work, settings, config) as qmp:
                if config == "tty1":
                    # The writable file in /run exists only for this boot.
                    guest(f"install -o tester -m 600 /dev/null {LEARN}")
                else:
                    guest(f"cat > {REFERENCE} && chmod 644 {REFERENCE}", reference.read_bytes())
                login(qmp, config, settings, {})
                if config == "tty1":
                    reference.write_text(guest(f"install -m 644 {LEARN} {REFERENCE} && cat {REFERENCE}"))
        disk.chmod(0o400)
        if config == "ly":
            # Check the prompt produced by Ly's own save.txt before accepting the overlay.
            with machine(work, settings, config, snapshot=True):
                check_prompt(config)
    settings["images"] = image_times(work, settings)
    write_json(work / "settings.json", settings)
    print("Prepared four images")


def image_times(work, settings):
    # Detect a rebuild between commands without scanning a 16 GiB disk before a timed run.
    paths = [Path(settings["vm_dir"]) / name for name in ("root.img", "vmlinuz", "initramfs.img")]
    paths.extend(work / f"{config}.qcow2" for config in ("base", *CONFIGS))
    return {path.name: path.stat().st_mtime_ns for path in paths}


def wait_load(max_load, max_wait):
    deadline = time.monotonic() + 60 * max_wait
    while (load := os.getloadavg()[0]) >= max_load:
        left = deadline - time.monotonic()
        if left <= 0:
            raise RuntimeError(f"one-minute load {load:.2f} still at or above {max_load} after {max_wait} min. "
                               "Repeat the run command to resume.")
        time.sleep(min(10, left))
    return load


def next_slot(rows, rounds, seed):
    """Replay the shuffled rounds, including a partially completed round, from the CSV prefix."""
    rng, completed, index = random.Random(seed), Counter(), 0
    for number in range(1, ATTEMPTS * rounds + 1):
        order = list(CONFIGS)
        rng.shuffle(order)
        remaining = [config for config in order if completed[config] < rounds]
        if not remaining:
            break
        for position, config in enumerate(remaining, 1):
            if index == len(rows):
                return number, position, config
            row = rows[index]
            if (row["round"], row["position"], row["configuration"]) != (number, position, config):
                raise ValueError(f"runs.csv row {index + 2} disagrees with the schedule")
            completed[config] += row["state"] == "ok"
            index += 1
    if index != len(rows):
        raise ValueError("runs.csv extends past the schedule")
    return None


def write_csv(path, rows):
    # Replace the short file atomically, including on a stop part way through a round.
    temp = path.with_suffix(".tmp")
    with temp.open("w", newline="") as stream:
        writer = csv.DictWriter(stream, FIELDS)
        writer.writeheader()
        writer.writerows(rows)
    temp.replace(path)


def read_csv(path):
    with path.open(newline="") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames != FIELDS:
            raise ValueError("unexpected runs.csv header")
        rows = list(reader)
    for row in rows:
        if (None in row or None in row.values() or row["configuration"] not in CONFIGS
                or row["state"] not in ("ok", "failed")):
            raise ValueError("invalid runs.csv row")
        for key in ["round", "position", *VALUES]:
            convert = int if key in ("round", "position") or key.endswith("_processes") else float
            row[key] = convert(row[key]) if row[key] else None
    return rows


def attempt(work, settings, row, shots=None):
    config = row["configuration"]
    name = f"validate-{config}" if shots else f"{row['round']}-{row['position']}-{config}"
    raw = {}
    print(f"Measuring {name}", file=sys.stderr, flush=True)
    try:
        with machine(work, settings, config, snapshot=True) as qmp:
            login(qmp, config, settings, raw, shots)
        row.update(timings(config, raw, settings))
    except Exception as exc:
        row.update(state="failed", reason=" ".join(str(exc).split()) or type(exc).__name__)
        print(f"{name} failed: {row['reason']}", file=sys.stderr)
    finally:
        row["load_after"] = os.getloadavg()[0]
        for phase in ("prompt", "desktop"):
            if phase in raw:
                values = memory_values(raw[phase], settings["own"][config], settings["x_server"])
                row.update({f"{phase}_{key}": value for key, value in values.items()})
        write_json(work / "raw" / f"{name}.json", dict(raw, row=row))
    return raw


def validate(work, settings):
    shots = work / "validation"
    shots.mkdir(exist_ok=True)
    marker = shots / "settings.json"
    marker.unlink(missing_ok=True)
    for path in shots.glob("*.png"):
        path.unlink()
    print("| Configuration | State | Launcher | Screen | Equal pixels (%) | First look to ready (ms) | "
          "Start to ready (ms) | Password to ready (ms) | Xfce to ready (ms) | Reason |")
    print("|---|---|---|---|---:|---:|---:|---:|---:|---|")
    passed = True
    for config in CONFIGS:
        row = dict(configuration=config, load_before=os.getloadavg()[0])
        data = attempt(work, settings, row, shots)
        ready = data.get("ready")
        size = " × ".join(map(str, ready["screen"])) if ready else None
        percent = ready["equal_share"] * 100 if ready else None
        delay = (ready["ns"] - ready["first_ns"]) / 10**6 if ready else None
        print(table_row([config, row["state"], data.get("launcher", {}).get("path"), size, percent, delay,
                         *(row.get(key) for key in TIMES), row["reason"]]), flush=True)
        passed &= row["state"] == "ok"
    if not passed:
        raise RuntimeError("validation failed, see raw/validate-*.json")
    write_json(marker, validation_settings(settings))
    print("\nInspect the three PNGs per configuration in validation/.")


def validation_settings(settings):
    # The first run can set the order and the load gate. Only validate can certify a measurement setup.
    return {key: value for key, value in settings.items() if key != "schedule"}


def run(work, settings, args):
    path = work / "runs.csv"
    marker = work / "validation/settings.json"
    if not marker.is_file() or json.loads(marker.read_text()) != validation_settings(settings):
        raise RuntimeError("run validate successfully with these settings first")
    if args.cpus is not None and args.cpus != settings["machine"]["cpus"]:
        raise ValueError("CPU pinning differs from validation. Use prepare --cpus LIST and validate first.")
    plan = settings.get("schedule", settings["plan"])
    requested = {k: getattr(args, k) if getattr(args, k) is not None else v for k, v in plan.items()}
    if path.exists() and requested != plan:
        raise ValueError("cannot change the schedule when resuming runs.csv")
    if settings.get("schedule") != requested:
        settings["schedule"] = plan = requested
        write_json(work / "settings.json", settings)
    rows = read_csv(path) if path.exists() else []
    while slot := next_slot(rows, plan["rounds"], plan["seed"]):
        number, position, config = slot
        rows.append(dict(round=number, position=position, configuration=config, state="failed",
                         reason="interrupted", load_before=wait_load(plan["max_load"], plan["max_wait"])))
        write_csv(path, rows)
        row = rows[-1].copy()
        attempt(work, settings, row)
        rows[-1] = row
        write_csv(path, rows)
        print(f"{number} {position} {config} {row['state']}", flush=True)
    counts = Counter(r["configuration"] for r in rows if r["state"] == "ok")
    if any(counts[c] < plan["rounds"] for c in CONFIGS):
        raise RuntimeError("attempt limit reached before all configurations met the target")


def distribution(values):
    if not values:
        return [None] * 5
    q1, median, q3 = statistics.quantiles(values, n=4, method="inclusive") if len(values) > 1 else values * 3
    return [min(values), q1, median, q3, max(values)]


def table_row(cells):
    def cell(value):
        if value is None:
            return "—"
        if isinstance(value, float):
            return f"{value:.3f}"
        return str(value).replace("|", r"\|").replace("\n", " ")
    return "| " + " | ".join(map(cell, cells)) + " |"


def summarize(rows, plan=None):
    lines = ["# Xfce on X11", "",
             "There is no password time for `tty1` because the user also types `startx`.",
             "Launcher times cannot rank the logins because `startx` must still write the X authority file and "
             "start the X server, Ly has already run `xauth`, SDDM already runs X and the timer excludes what "
             "lightXDM's login file does before `startx`.", "Only completed runs count in the statistics.", ""]
    if plan:
        lines += [f"The target is {plan['rounds']} completed runs per configuration with seed {plan['seed']}.", ""]
    baseline = {}
    for config in CONFIGS:
        group = [r for r in rows if r["configuration"] == config]
        ok = [r for r in group if r["state"] == "ok"]
        early = sum(bool(r["reason"]) for r in ok)
        limits = f" Ready at the first look: {early}. Their times are upper limits." if early else ""
        lines += [f"## `{config}`", "", f"{len(group)} runs ({len(ok)} ok, {len(group) - len(ok)} failed).{limits}", "",
                  "| Measure | n | Min | Q1 | Median | Q3 | Max | Median − tty1 |",
                  "|---|---:|---:|---:|---:|---:|---:|---:|"]
        for key in VALUES:
            values = [r[key] for r in ok if r[key] is not None]
            stats = distribution(values)
            diff = None
            if config == "tty1" and (key == "xfce_ms" or key in SAMPLES):
                baseline[key] = stats[2]
            elif stats[2] is not None and baseline.get(key) is not None:
                diff = stats[2] - baseline[key]
            lines.append(table_row([key, len(values), *stats, diff]))
        lines += ["", "### Individual values", "",
                  "| Round | Position | State | Start to ready (ms) | Password to ready (ms) | Xfce to ready (ms) | "
                  "Steal (ms) | Load before | Load after | Reason |",
                  "|---:|---:|---|---:|---:|---:|---:|---:|---:|---|"]
        for r in group:
            lines.append(table_row([r[k] for k in ("round", "position", "state", *TIMES, "steal_ms",
                                                    "load_before", "load_after", "reason")]))
        lines += ["", "| Round | Position | Sample | Used (MiB) | PSS (MiB) | Login (MiB) | X (MiB) | Processes |",
                  "|---:|---:|---|---:|---:|---:|---:|---:|"]
        for r in group:
            for phase in ("prompt", "desktop"):
                lines.append(table_row([r["round"], r["position"], phase, *(r[f"{phase}_{k}"] for k in MEMORY)]))
        lines.append("")
    return "\n".join(lines)


def arguments(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    prep = commands.add_parser("prepare", help="create and warm four overlays in a new work directory")
    prep.add_argument("vm_dir", type=Path, metavar="VM-DIR", help="image and keys from tests/qemu-arch.sh")
    check = commands.add_parser("validate", help="measure each overlay once and take three PNGs per login")
    batch = commands.add_parser("run", help="start or resume shuffled rounds after validation")
    report = commands.add_parser("summarize", help="print Markdown statistics and individual runs")
    report.add_argument("csv", type=Path, metavar="RUNS.CSV")
    for command in (prep, check, batch):
        command.add_argument("work_dir", type=Path, metavar="WORK-DIR")
    for command in (prep, batch):
        command.add_argument("--cpus", metavar="LIST", help="taskset CPU list, set at prepare and checked at run")
        command.add_argument("--rounds", type=int, help="completed runs per configuration (default 10)")
        command.add_argument("--seed", type=int, help="seed for the order within rounds (default 0)")
        command.add_argument("--max-load", type=float, help="wait for host load below this value (default 2.0)")
        command.add_argument("--max-wait", type=float, help="minutes to wait for load per run (default 30)")
    prep.set_defaults(rounds=10, seed=0, max_load=2.0, max_wait=30)
    args = parser.parse_args(argv)
    if args.command in ("prepare", "run"):
        for key in ("rounds", "max_load", "max_wait"):
            value = getattr(args, key)
            if value is not None and (not math.isfinite(value) or value < 0 or (value == 0 and key != "max_wait")):
                parser.error(f"invalid --{key.replace('_', '-')}")
        if args.cpus is not None and not re.fullmatch(r"\d+(?:-\d+)?(?:,\d+(?:-\d+)?)*", args.cpus):
            parser.error("expected a CPU list such as 0-3,6")
    return args


def initial_settings(work, args):
    vm_dir = args.vm_dir.resolve()
    for name in ("root.img", "vmlinuz", "initramfs.img", "id_vm", "host_key.pub"):
        if not (vm_dir / name).is_file():
            raise ValueError(f"missing {name} in VM-DIR")
    packages = host("bash", REPO / "install.sh", "--de", "xfce", "--list-packages").split()
    return dict(vm_dir=str(vm_dir), work_dir=str(work), repo=str(REPO),
                packages=["ly", "sddm", "python", *packages], settle_s=60, limit_s=120, poll_ms=10,
                launchers=LAUNCHERS, own=OWN, x_server=X_SERVER, rules=RULES,
                machine=dict(vcpus=4, memory_mib=4096, display="VGA,vgamem_mb=64", cpus=args.cpus),
                plan=dict(rounds=args.rounds, seed=args.seed, max_load=args.max_load, max_wait=args.max_wait))


def main(argv=None):
    args = arguments(argv)
    if args.command == "summarize":
        settings_file = args.csv.with_name("settings.json")
        plan = json.loads(settings_file.read_text()).get("schedule") if settings_file.exists() else None
        print(summarize(read_csv(args.csv), plan))
        return
    work = args.work_dir.resolve()
    if args.command == "prepare":
        settings = initial_settings(work, args)
        work.mkdir(mode=0o700, parents=True, exist_ok=True)
        if any(work.iterdir()):
            raise ValueError("prepare needs a new or empty work directory")
    else:
        settings = json.loads((work / "settings.json").read_text())
        if settings["work_dir"] != str(work):
            raise ValueError("work directory differs from settings.json")
    vm.configure(vm.parse_args(["xfce", settings["repo"], settings["vm_dir"], "auto"]))
    vm.RUN, vm.QMP_SOCK, vm.KNOWN_HOSTS = str(work), str(work / "qmp.sock"), str(work / "known_hosts")
    # The image builder also takes this lock. A rebuild would replace the backing file of every overlay.
    with (Path(vm.VM_DIR) / ".run.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.command == "prepare":
            prepare(work, settings)
        elif settings["rules"] != RULES or settings["images"] != image_times(work, settings):
            raise ValueError("measurement rules or images changed since prepare")
        elif qemu_version() != json.loads((work / "environment.json").read_text())["qemu"]:
            raise ValueError("QEMU version changed since prepare")
        elif args.command == "validate":
            validate(work, settings)
        else:
            run(work, settings, args)


if __name__ == "__main__":
    for sig in (signal.SIGTERM, signal.SIGHUP):
        if signal.getsignal(sig) != signal.SIG_IGN:
            signal.signal(sig, signal.default_int_handler)
    try:
        main()
    except KeyboardInterrupt:
        sys.exit("measure.py: interrupted")
    except (OSError, RuntimeError, ValueError, subprocess.SubprocessError) as error:
        sys.exit(f"measure.py: {error}")
