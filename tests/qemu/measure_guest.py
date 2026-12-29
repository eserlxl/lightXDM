#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
"""Parts of the Xfce login comparison that run inside the disposable Arch guest."""
import ctypes as C
import fcntl
import json
import os
import pwd
import select
import socket
import struct
import sys
import time
from contextlib import closing
from pathlib import Path

TRACE = Path("/sys/kernel/tracing")
SOCKET = "/run/measure-ready"
LEARN = Path("/run/measure-learn")
REFERENCE = Path("/var/lib/measure-reference.json")
MIN_MATCH = 0.98
EVENT = struct.Struct("llHHi")  # struct input_event on x86_64
EVIOCSCLOCKID = 0x400445A0
KEY_ENTER = 28


def ly_save_file(index, accounts, login_defs):
    # Ly 1.4.1 getAllUsernames: keep password database order, including root and systemd-homed users.
    bounds = {"UID_MIN": 1000, "UID_MAX": 60000}
    for line in login_defs.splitlines():
        fields = line.split()
        if len(fields) >= 2 and fields[0] in bounds:
            bounds[fields[0]] = int(fields[1])
    users = [p.pw_name for p in accounts
             if p.pw_uid == 0 or bounds["UID_MIN"] <= p.pw_uid <= bounds["UID_MAX"] or 60001 <= p.pw_uid <= 60513]
    # Ly writes the index in the login list but reads it back as an index in the saved list.
    return f"{users.index('tester')}\n" + "".join(f"{user}:{index if user == 'tester' else 0}\n" for user in users)


def save_ly():
    # Ly 1.4.1 main.zig: shell, xinitrc, then directory iteration order (no sort).
    sessions = ["shell", "xinitrc"]
    for path in ("/usr/share/wayland-sessions", "/usr/share/xsessions"):
        if os.path.isdir(path):
            sessions.extend(f"{path}/{name}" for name in os.listdir(path) if name.endswith(".desktop"))
    index = sessions.index("/usr/share/xsessions/xfce.desktop")
    contents = ly_save_file(index, pwd.getpwall(), Path("/etc/login.defs").read_text())
    Path("/etc/ly/save.txt").write_text(contents)
    print(index)


def check_ly_prompt(console):
    if len(console) < 4:
        raise RuntimeError("missing cursor position in /dev/vcsa1")
    rows, columns, x, y = console[:4]
    chars = console[4::2]  # Each character is followed by its display attributes.
    if not columns or len(chars) != rows * columns:
        raise RuntimeError("invalid Ly console in /dev/vcsa1")
    lines = [chars[i:i + columns] for i in range(0, len(chars), columns)]
    login = next((i for i, line in enumerate(lines) if b"login" in line and b"tester" in line), None)
    if login is None or not any(b"Xfce Session" in line for line in lines[:login]):
        raise RuntimeError("Ly did not select tester and Xfce Session")
    # Ignore the 'toggle password' key hint above the form.
    password = next((i for i in range(login + 1, rows) if b"password" in lines[i]), None)
    if password is None:
        raise RuntimeError("no Ly password label below the login field")
    label_end = lines[password].index(b"password") + len(b"password")
    if y != password or not label_end <= x < columns:
        raise RuntimeError(f"Ly password field does not have focus (cursor column {x}, row {y}, "
                           f"login row {login}, password row {password})")


def memory(proc=Path("/proc")):
    mem = {line.split(":")[0]: int(line.split()[1]) for line in (proc / "meminfo").read_text().splitlines()
           if line.startswith(("MemTotal:", "MemAvailable:"))}
    processes = []
    for task in proc.glob("[0-9]*"):
        try:
            if "user-0.slice" in (task / "cgroup").read_text().strip().split("/"):
                continue
            name = (task / "comm").read_text(errors="replace").rstrip("\n")
            with (task / "smaps_rollup").open() as rollup:
                for line in rollup:
                    if line.startswith("Pss:"):
                        processes.append([int(task.name), name, int(line.split()[1])])
                        break
        except (FileNotFoundError, ProcessLookupError):
            pass  # No address space (kernel thread), or task gone during the scan.
    return {"used_kib": mem["MemTotal"] - mem["MemAvailable"], "processes": processes}


def stamp(ns):
    with open("/proc/stat") as stats:
        return {"ns": ns, "steal_ticks": int(stats.readline().split()[8])}


def keyboard():
    devices = []
    for device in Path("/dev/input").glob("event*"):
        keys = Path("/sys/class/input", device.name, "device/capabilities/key").read_text()
        if int(keys.split()[-1], 16) & (1 << KEY_ENTER):
            devices.append(device)
    if len(devices) != 1:
        raise RuntimeError(f"expected one keyboard with Enter, found {devices}")
    fd = devices[0].open("rb", buffering=0)
    fcntl.ioctl(fd, EVIOCSCLOCKID, struct.pack("i", time.CLOCK_MONOTONIC))
    return fd


def start_trace():
    (TRACE / "tracing_on").write_text("0")
    (TRACE / "current_tracer").write_text("nop")
    (TRACE / "trace_clock").write_text("mono")
    if "[mono]" not in (TRACE / "trace_clock").read_text():
        raise RuntimeError("trace_clock is not mono")
    (TRACE / "events/sched/sched_process_exec/enable").write_text("1")
    (TRACE / "trace").write_text("\n")
    (TRACE / "tracing_on").write_text("1")


def emit(**values):
    print(json.dumps(values), flush=True)


def record(expected, settle, limit):
    # One SSH session for both samples. No SSH commands between the prompt and the event.
    with keyboard() as keys, socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
        client.bind(SOCKET)
        os.chown(SOCKET, pwd.getpwnam("tester").pw_uid, -1)
        start_trace()
        time.sleep(settle)
        emit(prompt=memory(), hz=os.sysconf("SC_CLK_TCK"))
        enters = []
        ready = None
        deadline = time.monotonic() + limit  # Also bound the wait for the last Enter.
        while (remaining := deadline - time.monotonic()) > 0:
            readable, _, _ = select.select([keys, client], [], [], remaining)
            if keys in readable:
                for sec, usec, kind, code, value in EVENT.iter_unpack(keys.read(EVENT.size * 64)):
                    if (kind, code, value) == (1, KEY_ENTER, 1):
                        enters.append(stamp(sec * 10**9 + usec * 1000))
                        if len(enters) == expected:
                            deadline = enters[-1]["ns"] / 10**9 + limit
            if client in readable:
                ready = json.loads(client.recv(4096))
                if "error" not in ready:
                    emit(ready=ready)
                break
        (TRACE / "tracing_on").write_text("0")
        emit(enters=enters, trace=(TRACE / "trace").read_text(errors="replace"))
        if ready is None:
            raise RuntimeError(f"no desktop-ready event within {limit} s (check Xfce windows and reference pixels)")
        if "error" in ready:
            raise RuntimeError(ready["error"])
        origin = ready["ns"] / 10**9
        time.sleep(max(0, origin + 3 - time.monotonic()))
        emit(later_ns=time.monotonic_ns())
        time.sleep(max(0, origin + settle - time.monotonic()))
        emit(desktop=memory())


# Xlib uses unsigned long for windows, atoms and even 32-bit property items.
Int, Long, Window, Ptr = C.c_int, C.c_long, C.c_ulong, C.c_void_p


class XImage(C.Structure):
    # Only the prefix through bits_per_pixel. Xlib owns both the image and its data.
    _fields_ = [(name, Int) for name in ("width", "height", "xoffset", "format")] + [
        ("data", Ptr), ("byte_order", Int), ("bitmap_unit", Int), ("bitmap_bit_order", Int),
        ("bitmap_pad", Int), ("depth", Int), ("bytes_per_line", Int), ("bits_per_pixel", Int)]


def sample_rows(height):
    # Through the top panel, across the wallpaper and through the lower panel.
    return [12, *(height * i // 9 for i in range(1, 9)), height - 24]


def equal_share(reference, pixels):
    if not reference or len(reference) != len(pixels) or len(pixels) % 4:
        raise ValueError("expected two equally sized samples of 32-bit pixels")
    if reference == pixels:
        return 1.0
    # Treat the whole buffer as one integer. Ignore the padding byte in each 0x00RRGGBB pixel.
    count = len(pixels) // 4
    rgb = int.from_bytes(b"\xff\xff\xff\x00" * count, "little")
    diff = (int.from_bytes(reference, "little") ^ int.from_bytes(pixels, "little")) & rgb
    # Adding 0x00ffffff sets bit 24 once per nonzero difference, with no carry into the next pixel.
    changed = ((diff + rgb) & ~rgb).bit_count()
    return (count - changed) / count


class Attributes(C.Structure):
    _fields_ = [(name, Int) for name in ("x", "y", "width", "height", "border", "depth")] + [
        ("visual", Ptr), ("root", Window), ("window_class", Int), ("bit_gravity", Int),
        ("win_gravity", Int), ("backing_store", Int), ("planes", Window), ("pixel", Window),
        ("save_under", Int), ("colormap", Window), ("installed", Int), ("map_state", Int),
        ("all_masks", Long), ("mask", Long), ("do_not_propagate", Long), ("override", Int), ("screen", Ptr)]


class Screen:
    def __init__(self):
        x = self.x = C.CDLL("libX11.so.6")
        x.XOpenDisplay.restype = Ptr
        self.display = Ptr(x.XOpenDisplay(None))
        if not self.display:
            raise RuntimeError("XOpenDisplay failed")
        # A window can disappear between XQueryTree and the next request.
        self.ignore_error = C.CFUNCTYPE(Int, Ptr, Ptr)(lambda display, event: 0)
        x.XSetErrorHandler.restype = Ptr
        self.previous_handler = Ptr(x.XSetErrorHandler(self.ignore_error))
        x.XDefaultRootWindow.restype = x.XInternAtom.restype = Window
        self.root = x.XDefaultRootWindow(self.display)
        self.check = x.XInternAtom(self.display, b"_NET_SUPPORTING_WM_CHECK", 0)
        x.XGetImage.restype = x.XGetSubImage.restype = C.POINTER(XImage)
        self.images = {}

    def close(self):
        for image in self.images.values():
            self.x.XDestroyImage(image)
        self.x.XCloseDisplay(self.display)
        self.x.XSetErrorHandler(self.previous_handler)

    def pixels(self, size):
        width, height = size
        rows = []
        for y in sample_rows(height):
            args = (self.display, Window(self.root), 0, y, width, 1, C.c_ulong(-1), 2)  # AllPlanes, ZPixmap
            if y not in self.images:
                image = self.x.XGetImage(*args)
                if not image:
                    raise RuntimeError(f"XGetImage failed at row {y}")
                self.images[y] = image
                info = image.contents
                if (info.depth, info.bits_per_pixel, info.byte_order) != (24, 32, 0):
                    raise RuntimeError("expected 24-bit colour in little-endian 32-bit pixels")
            else:
                image = self.images[y]
                if image.contents.width != width or not self.x.XGetSubImage(*args, image, 0, 0):
                    raise RuntimeError(f"XGetSubImage failed at row {y}")
            rows.append(C.string_at(image.contents.data, width * 4))
        return b"".join(rows)

    def property(self, window, atom, kind):
        actual, count, left, bits, data = Window(), Window(), Window(), Int(), Ptr()
        status = self.x.XGetWindowProperty(
            self.display, Window(window), Window(atom), Long(0), Long(256), 0, Window(kind),
            C.byref(actual), C.byref(bits), C.byref(count), C.byref(left), C.byref(data))
        try:
            if status or actual.value != kind or not count.value:
                return None
            if kind == 33 and bits.value == 32:  # XA_WINDOW
                return Window.from_address(data.value).value
            if kind == 31 and bits.value == 8:  # XA_STRING
                return C.string_at(data, count.value).rstrip(b"\0").partition(b"\0")[2]
        finally:
            self.x.XFree(data)

    def children(self, window):
        root, parent, ids, count = Window(), Window(), C.POINTER(Window)(), C.c_uint()
        if self.x.XQueryTree(self.display, Window(window), C.byref(root), C.byref(parent),
                             C.byref(ids), C.byref(count)):
            try:
                return ids[:count.value] if count.value else []
            finally:
                self.x.XFree(ids)
        return []

    def visible(self):
        wm = self.property(self.root, self.check, 33)
        if not wm or self.property(wm, self.check, 33) != wm:
            return None
        found = {"wm": wm}
        pending = [self.root]
        while pending:
            window = pending.pop()
            attr = Attributes()
            if not self.x.XGetWindowAttributes(self.display, Window(window), C.byref(attr)) or attr.map_state != 2:
                continue  # IsViewable requires all ancestors to be mapped too.
            size = [attr.width, attr.height]
            if window == self.root:
                found["screen"] = size
            else:
                name = self.property(window, 67, 31)  # XA_WM_CLASS
                if name == b"Xfce4-panel":
                    found["panel"] = window
                if name == b"Xfdesktop" and size == found["screen"]:
                    found["desktop"] = window
                if "panel" in found and "desktop" in found:
                    return found
            pending.extend(self.children(window))  # Include clients reparented into WM frames.
        return None


def learn_reference(screen, end):
    # Only on the first tty1 login, after the windows become viewable. Allow time for the initial paint.
    time.sleep(5)
    previous = None
    while time.monotonic() < end:
        if windows := screen.visible():
            size = windows["screen"]
            pixels = screen.pixels(size)
            # A stalled paint can leave both panels visible against black for several seconds.
            stride = size[0] * 4
            interior = pixels[stride:-stride]
            if equal_share(interior, bytes(len(interior))) >= MIN_MATCH:
                previous = None
            elif previous is not None and equal_share(previous, pixels) >= MIN_MATCH:
                LEARN.write_text(json.dumps(dict(screen=size, pixels=pixels.hex())))
                return size, pixels
            else:
                previous = pixels
        else:
            previous = None
        time.sleep(1)
    raise RuntimeError("Xfce desktop did not settle")


def observe(screen, period_ms, limit):
    end = time.monotonic() + limit
    size = reference = None
    if not LEARN.exists():
        saved = json.loads(REFERENCE.read_text())
        size, reference = saved["screen"], bytes.fromhex(saved["pixels"])
    first_ns = viewable_ns = None
    while time.monotonic() < end:
        start = time.monotonic_ns()
        windows = screen.visible()
        if windows and reference is None:
            size, reference = learn_reference(screen, end)
            continue
        share = 0.0
        if windows and windows["screen"] == size:
            share = equal_share(reference, screen.pixels(size))
        # Timestamp each look once, after both checks. A first-look match has first_ns == ns.
        now = time.monotonic_ns()
        if first_ns is None:
            first_ns = now
        if windows:
            if viewable_ns is None:
                viewable_ns = now
            if share >= MIN_MATCH:
                return dict(stamp(now), first_ns=first_ns, viewable_ns=viewable_ns, equal_share=share,
                            look_ns=now - start, **windows)
        time.sleep(max(0, period_ms / 1000 - (now - start) / 10**9))
    raise RuntimeError("Xfce windows and pixels did not match the reference")


def ready(period_ms, limit):
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as client:
        try:
            with closing(Screen()) as screen:
                event = observe(screen, period_ms, limit)
        except Exception as exc:
            event = dict(error=str(exc))
        client.sendto(json.dumps(event).encode(), SOCKET)


if __name__ == "__main__":
    if sys.argv[1] == "check-ly":
        check_ly_prompt(Path("/dev/vcsa1").read_bytes())
    else:
        {"save-ly": save_ly, "record": record, "ready": ready}[sys.argv[1]](*map(int, sys.argv[2:]))
