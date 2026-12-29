#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
"""Host-only checks for the Xfce login comparison."""
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent / "qemu"))
import measure as m
import measure_guest as guest


TRACE = """# tracer: nop
# entries-in-buffer/entries-written: 3/3   #P:4
         login-283     [002] ...1.    70.020001: sched_process_exec: filename=/usr/bin/login pid=283 old_pid=283
          bash-312     [001] ...1.    71.123456: sched_process_exec: filename=/usr/bin/startx pid=312 old_pid=312
          task-410     [003] ...1.    71.142000123: sched_process_exec: filename=/a b/app pid=410 old_pid=412
"""
SETTINGS = dict(launchers=m.LAUNCHERS, limit_s=120, machine=dict(vcpus=4, cpus=None))


def event(second, path):
    return f"    bash-312 [002] ...1.  {second}: sched_process_exec: filename={path} pid=312 old_pid=312\n"


def sample(config, trace):
    presses = {"tty1": [65, 70, 71], "lightxdm": [65, 70], "ly": [70], "sddm": [70]}
    ready = dict(first_ns=71_900_000_000, viewable_ns=71_900_000_000, ns=72_000_000_000,
                 equal_share=.98, screen=[1280, 800], steal_ticks=10)
    return dict(trace=trace, hz=100, ready=ready,
                enters=[dict(ns=s * 10**9, steal_ticks=s - 65) for s in presses[config]])


class LyTests(unittest.TestCase):
    def test_save_file(self):
        root = mock.Mock(pw_name="root", pw_uid=0)
        service = mock.Mock(pw_name="sddm", pw_uid=988)
        tester = mock.Mock(pw_name="tester", pw_uid=1000)
        other = mock.Mock(pw_name="other", pw_uid=2000)
        homed = mock.Mock(pw_name="mobile", pw_uid=60001)
        accounts = [root, service, tester]
        self.assertEqual(guest.ly_save_file(8, accounts, ""), "1\nroot:0\ntester:8\n")
        sessions = [["wayland.desktop"], ["one.desktop", "two.desktop", "xfce.desktop", "a.desktop"]]
        with mock.patch.object(guest.pwd, "getpwall", return_value=accounts), \
                mock.patch.object(guest.os.path, "isdir", return_value=True), \
                mock.patch.object(guest.os, "listdir", side_effect=sessions), \
                mock.patch.object(guest, "Path") as path, mock.patch("sys.stdout", io.StringIO()):
            path.return_value.read_text.return_value = ""
            guest.save_ly()
            path.assert_called_with("/etc/ly/save.txt")
            path.return_value.write_text.assert_called_once_with("1\nroot:0\ntester:5\n")
        accounts = [root, other, service, tester, homed]
        self.assertEqual(guest.ly_save_file(5, accounts, "UID_MIN 1000\nUID_MAX 2000\n"),
                         "2\nroot:0\nother:0\ntester:5\nmobile:0\n")
        self.assertEqual(guest.ly_save_file(5, accounts, "UID_MAX 1999\n"),
                         "1\nroot:0\ntester:5\nmobile:0\n")

    def test_password_focus(self):
        lines = [b"toggle password", b"x11       Xfce Session", b"login     tester", b"password"]
        cells = b"".join(line.ljust(32) for line in lines)
        body = b"".join(bytes([char, 7]) for char in cells)
        guest.check_ly_prompt(bytes([4, 32, 10, 3]) + body)
        for x, y in [(10, 2), (10, 0), (1, 3)]:
            with self.subTest(x=x, y=y), self.assertRaisesRegex(RuntimeError, "password.*focus"):
                guest.check_ly_prompt(bytes([4, 32, x, y]) + body)
        with self.assertRaisesRegex(RuntimeError, "tester"):
            guest.check_ly_prompt(bytes([4, 32, 10, 3]) + body.replace(b"t\x07", b"z\x07"))


class PixelTests(unittest.TestCase):
    def test_equal(self):
        pixels = b"\xaa\xbb\xcc\x00" * 100
        self.assertEqual(guest.equal_share(pixels, pixels), 1.0)
        self.assertEqual(guest.equal_share(pixels, b"\xaa\xbb\xcc\xff" * 100), 1.0)

    def test_at_threshold(self):
        # One channel or all three, each changed pixel counts once.
        changed = b"\x01\x00\x00\x00" + b"\xff\xff\xff\x00"
        self.assertEqual(guest.equal_share(bytes(400), changed + bytes(392)), .98)

    def test_below_threshold(self):
        pixels = bytes(979 * 4) + b"\x00\x00\x01\x00" * 21
        self.assertEqual(guest.equal_share(bytes(4000), pixels), .979)

    def test_different_lengths(self):
        for a, b in [(4, 8), (8, 4), (0, 0), (7, 7)]:
            with self.subTest(a=a, b=b), self.assertRaises(ValueError):
                guest.equal_share(bytes(a), bytes(b))

    def test_reuse_rows(self):
        screen = guest.Screen.__new__(guest.Screen)
        screen.x, screen.root, screen.display, screen.images = mock.Mock(), 1, None, {}
        screen.previous_handler = None
        data = guest.C.create_string_buffer(b"\x01\x02\x03\x00" * 1280)
        images = [guest.C.pointer(guest.XImage(width=1280, depth=24, bits_per_pixel=32,
                                              data=guest.C.addressof(data))) for _ in range(10)]
        screen.x.XGetImage.side_effect = images
        self.assertEqual(screen.pixels([1280, 800]), data.raw[:-1] * 10)
        rows = [call.args[3] for call in screen.x.XGetImage.call_args_list]
        self.assertEqual(rows, [12, 88, 177, 266, 355, 444, 533, 622, 711, 776])
        data[0] = 7
        self.assertEqual(screen.pixels([1280, 800]), data.raw[:-1] * 10)
        self.assertEqual([call.args[8] for call in screen.x.XGetSubImage.call_args_list], images)
        screen.close()
        self.assertEqual(screen.x.XDestroyImage.call_args_list, [mock.call(image) for image in images])


class TimingTests(unittest.TestCase):
    def test_trace(self):
        self.assertEqual(m.parse_trace(TRACE), [
            dict(ns=70_020_001_000, path="/usr/bin/login", pid=283, old_pid=283),
            dict(ns=71_123_456_000, path="/usr/bin/startx", pid=312, old_pid=312),
            dict(ns=71_142_000_123, path="/a b/app", pid=410, old_pid=412)])
        for broken in (TRACE.replace("3/3", "3/5"), TRACE.replace("filename=", "file=")):
            with self.assertRaises(ValueError):
                m.parse_trace(broken)

    def test_launchers(self):
        # Earlier lookalikes, including the X server for the SDDM greeter, must have no effect.
        for config, first, second in (
                ("tty1", "/usr/bin/startx", "/usr/bin/X"),
                ("lightxdm", "/usr/bin/startx", "/usr/bin/X"),
                ("ly", "/usr/bin/X", "/etc/ly/setup.sh"),
                ("ly", "/etc/ly/setup.sh", "/usr/bin/X"),
                ("sddm", "/usr/share/sddm/scripts/Xsession", "/usr/bin/startxfce4")):
            with self.subTest(config=config, first=first):
                trace = (event("69.999999", first) + event("70.200000", "/usr/bin/Xsetup") +
                         event("70.800000", "/other/startx") + event("71.100000", "/usr/bin/bash") +
                         event("71.250000", first) + event("71.450000", second) + event("72.000001", first))
                raw = sample(config, trace)
                times = m.timings(config, raw, SETTINGS)
                self.assertEqual(times["start_ms"], 750)
                self.assertEqual(times["password_ms"], None if config == "tty1" else 2000)
                self.assertEqual([e["path"] for e in raw["exec"]],
                                 ["/usr/bin/Xsetup", "/other/startx", "/usr/bin/bash", first, second])
                self.assertEqual(times["steal_ms"], 40 if config == "tty1" else 50)

    def test_missing_launcher(self):
        for config in m.CONFIGS:
            with self.subTest(config=config), self.assertRaisesRegex(ValueError, "no launcher"):
                m.timings(config, sample(config, event("71.500000", "/usr/bin/startxfce4")), SETTINGS)
        with self.assertRaisesRegex(ValueError, "no launcher"):
            m.timings("tty1", sample("tty1", event("70.900000", "/usr/bin/startx")), SETTINGS)
        with self.assertRaisesRegex(ValueError, "Enter"):
            m.timings("lightxdm", sample("ly", TRACE), SETTINGS)

    def test_noise_threshold(self):
        self.assertFalse(m.is_noisy(4, 100, 1_000_000_000, 4))
        self.assertTrue(m.is_noisy(5, 100, 1_000_000_000, 4))
        self.assertFalse(m.is_noisy(5, 250, 1_000_000_000, 4))
        self.assertEqual(m.timings("tty1", sample("tty1", TRACE), SETTINGS)["state"], "quiet")
        self.assertEqual(m.timings("lightxdm", sample("lightxdm", TRACE), SETTINGS)["state"], "quiet")
        noisy = sample("tty1", TRACE)
        noisy["ready"]["steal_ticks"] += 1
        self.assertEqual(m.timings("tty1", noisy, SETTINGS)["state"], "noisy")

    def test_ready_requires_viewable_panel_screen_sized_desktop_and_live_wm(self):
        screen = guest.Screen.__new__(guest.Screen)
        screen.root, screen.check, screen.x, screen.display = 1, 99, mock.Mock(), None
        screen.children = lambda wid: {1: [10, 20], 10: [11]}.get(wid, [])
        props = {1: 8, 8: 8, 11: b"Xfce4-panel", 20: b"Xfdesktop"}
        screen.property = lambda wid, atom, kind: props.get(wid)
        sizes = {1: (800, 600, 2), 10: (800, 40, 2), 11: (800, 40, 2), 20: (800, 600, 2)}

        def attributes(display, window, pointer):
            attr = guest.C.cast(pointer, guest.C.POINTER(guest.Attributes)).contents
            attr.width, attr.height, attr.map_state = sizes[window.value]
            return 1

        screen.x.XGetWindowAttributes.side_effect = attributes
        self.assertEqual(screen.visible(), dict(wm=8, screen=[800, 600], panel=11, desktop=20))
        for change in ({20: (799, 600, 2)}, {11: (800, 40, 1)}, {20: (800, 600, 0)}):
            with mock.patch.dict(sizes, change):
                self.assertIsNone(screen.visible())
        with mock.patch.dict(props, {8: 7}):
            self.assertIsNone(screen.visible())


def row(slot, state="quiet", value=1.0):
    number, position, config = slot
    result = dict.fromkeys(m.FIELDS)
    result.update(round=number, position=position, configuration=config, state=state, reason="",
                  start_ms=value, prompt_pss_mib=value, desktop_processes=13, load_before=1.25)
    return result


class RunTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.work = Path(folder.name)
        self.csv = self.work / "runs.csv"
        self.args = m.arguments(["run", str(self.work), "--seed", "37", "--rounds", "1"])
        self.settings = dict(SETTINGS, plan=dict(rounds=1, seed=37, max_load=2.0, max_wait=0))

    def test_learn_then_observe(self):
        learn, reference = self.work / "learn", self.work / "reference.json"
        learn.touch()
        screen = mock.Mock()
        windows = dict(screen=[100, 800], wm=1, panel=2, desktop=3)
        settled = b"\x11\x22\x33\x00" * 1000
        with mock.patch.multiple(guest, LEARN=learn, REFERENCE=reference), \
                mock.patch.object(guest, "stamp", side_effect=lambda ns: dict(ns=ns)), \
                mock.patch.object(guest, "time") as clock:
            clock.monotonic.return_value = 0
            clock.monotonic_ns.return_value = 0
            panels = settled[:400] + bytes(3200) + settled[-400:]
            screen.visible.side_effect = [None, windows, windows, windows, windows, windows, windows]
            screen.pixels.side_effect = [panels, panels, settled, settled, settled]
            guest.observe(screen, 10, 120)
            self.assertEqual(json.loads(learn.read_text()), dict(screen=[100, 800], pixels=settled.hex()))
            self.assertIn(mock.call(5), clock.sleep.call_args_list)
            learn.rename(reference)

            # The windows can be viewable before the wallpaper appears, or disappear between looks.
            screen.visible.side_effect = [None, windows, None, windows, windows]
            screen.pixels.side_effect = [bytes(84) + settled[84:], bytes(80) + settled[80:], settled]
            clock.monotonic_ns.side_effect = range(5, 55, 5)
            self.assertEqual(guest.observe(screen, 10, 120),
                             dict(windows, first_ns=10, viewable_ns=20, ns=40, look_ns=5, equal_share=.98))

    def test_wrong_desktop_cannot_teach_a_new_reference(self):
        reference = self.work / "reference.json"
        original = json.dumps(dict(screen=[100, 800], pixels="11223300" * 1000))
        reference.write_text(original)
        screen = mock.Mock()
        screen.visible.return_value = dict(screen=[100, 800])
        screen.pixels.return_value = bytes(4000)
        with mock.patch.multiple(guest, LEARN=self.work / "learn", REFERENCE=reference), \
                mock.patch.object(guest, "time") as clock:
            clock.monotonic.side_effect = [0, 1, 2, 120]
            clock.monotonic_ns.return_value = 0
            with self.assertRaisesRegex(RuntimeError, "reference"):
                guest.observe(screen, 10, 120)
        self.assertEqual(reference.read_text(), original)

    def test_first_look_fails(self):
        (self.work / "raw").mkdir()
        reference = self.work / "reference.json"
        reference.write_text(json.dumps(dict(screen=[100, 800], pixels=bytes(4000).hex())))
        screen = mock.Mock()
        screen.visible.return_value = dict(screen=[100, 800])
        screen.pixels.return_value = bytes(4000)
        with mock.patch.multiple(guest, LEARN=self.work / "learn", REFERENCE=reference), \
                mock.patch.object(guest.time, "monotonic_ns", return_value=72_000_000_000), \
                mock.patch.object(guest, "stamp", side_effect=lambda ns: dict(ns=ns, steal_ticks=10)):
            ready = guest.observe(screen, 10, 120)
        self.assertEqual(ready["ns"], ready["first_ns"])
        self.assertEqual(screen.visible.call_count, 1)
        result = row((1, 1, "tty1"))

        def login(qmp, config, settings, raw, shots):
            raw.update(sample(config, TRACE), ready=ready)

        with mock.patch.object(m, "machine"), mock.patch.object(m, "login", side_effect=login), \
                mock.patch.object(m.os, "getloadavg", return_value=(1.0,)), mock.patch("sys.stderr", io.StringIO()):
            m.attempt(self.work, self.settings, result)
        self.assertEqual(result["state"], "failed")
        self.assertIn("before the client could see it", result["reason"])
        self.assertEqual(json.loads((self.work / "raw/1-1-tty1.json").read_text())["ready"], ready)

    def test_prepare_shares_one_reference_and_rechecks_ly(self):
        reference = '{"screen": [100, 800], "pixels": "11223300"}'
        calls = []

        def exchange(command, data=None):
            if data is not None:
                calls.append(data)
            return reference if f"cat {m.REFERENCE}" in command else ""

        with mock.patch.object(m, "machine") as machine, mock.patch.object(m, "configure_base"), \
                mock.patch.object(m, "configure_login"), mock.patch.object(m, "image_times", return_value={}), \
                mock.patch.object(m, "host", side_effect=lambda *args: args[-1].touch()), \
                mock.patch.object(m, "guest", side_effect=exchange), mock.patch.object(m, "login") as login, \
                mock.patch.object(m, "check_prompt") as check, mock.patch("sys.stdout", io.StringIO()):
            login.side_effect = lambda qmp, config, settings, raw: calls.append(config)
            m.prepare(self.work, dict(self.settings, vm_dir="images"))
        self.assertEqual((self.work / "reference.json").read_text(), reference)
        self.assertEqual(calls, ["tty1", reference.encode(), "lightxdm", reference.encode(), "ly",
                                 reference.encode(), "sddm"])
        self.assertIn(mock.call(self.work, mock.ANY, "ly", snapshot=True), machine.call_args_list)
        check.assert_called_once_with("ly")

    def test_validation_table(self):
        def record(work, settings, result, shots):
            result.update(state="quiet", reason="")
            return sample(result["configuration"], TRACE)

        with mock.patch.object(m, "attempt", side_effect=record), mock.patch("sys.stdout", io.StringIO()) as output, \
                mock.patch.object(m.os, "getloadavg", return_value=(1.0,)):
            m.validate(self.work, self.settings)
        self.assertEqual(output.getvalue().count("| 1280 × 800 | 98.000 | 100.000 |"), 4)

    def test_seed(self):
        rows = []
        for number, names in enumerate([["lightxdm", "sddm", "ly", "tty1"],
                                        ["sddm", "tty1", "lightxdm", "ly"]], 1):
            for position, name in enumerate(names, 1):
                slot = m.next_slot(rows, 2, 37)
                self.assertEqual(slot, (number, position, name))
                rows.append(row(slot))
        self.assertIsNone(m.next_slot(rows, 2, 37))
        with self.assertRaises(ValueError):
            m.next_slot(rows, 2, 17)

    def test_retries_and_cap(self):
        rows = []
        for state in ["quiet", "failed", "noisy", "quiet"]:
            rows.append(row(m.next_slot(rows, 1, 37), state))
        self.assertEqual(m.next_slot(rows, 1, 37), (2, 1, "sddm"))
        rows.append(row((2, 1, "sddm"), "noisy"))
        self.assertEqual(m.next_slot(rows, 1, 37), (2, 2, "ly"))
        rows.append(row((2, 2, "ly")))
        self.assertIsNone(m.next_slot(rows, 1, 37))

    def test_validation_gate(self):
        with self.assertRaisesRegex(RuntimeError, "validate"):
            m.run(self.work, self.settings, self.args)
        (self.work / "validation").mkdir()
        m.write_json(self.work / "validation/settings.json", dict(self.settings, limit_s=2))
        with self.assertRaisesRegex(RuntimeError, "validate"):
            m.run(self.work, self.settings, self.args)
        m.write_json(self.work / "validation/settings.json", self.settings)
        self.args.cpus = "1-4"
        with self.assertRaisesRegex(ValueError, "pinning"):
            m.run(self.work, self.settings, self.args)

    def test_overlay_boot(self):
        with mock.patch.multiple(m.vm, RUN=str(self.work), VM_DIR="images", PORT=2244,
                                 QMP_SOCK=str(self.work / "qmp.sock")), \
                mock.patch.object(m.vm.subprocess, "Popen") as launch:
            for snapshot in (False, True):
                m.vm.boot(mock.Mock(), dict(overlay="ly.qcow2", cpus="1-4", snapshot=snapshot))
                args = launch.call_args.args[0]
                self.assertEqual(args[:4], ["taskset", "-c", "1-4", "qemu-system-x86_64"])
                self.assertEqual(args[args.index("-drive") + 1], "file=ly.qcow2,if=virtio,format=qcow2")
                self.assertEqual("-snapshot" in args, snapshot)
            m.vm.boot(mock.Mock(), dict(snapshot=False))
            self.assertIn("-snapshot", launch.call_args.args[0])

    def test_resume(self):
        (self.work / "validation").mkdir()
        m.write_json(self.work / "validation/settings.json", self.settings)
        seen = []

        def record(work, settings, result):
            seen.append(result["configuration"])
            result.update(state="quiet", reason="")

        with mock.patch.object(m, "attempt", side_effect=record), mock.patch("sys.stdout", io.StringIO()), \
                mock.patch.object(m.os, "getloadavg", side_effect=[(1,), (2,), (1,), (1,), (1,), (1,)]):
            with self.assertRaisesRegex(RuntimeError, "load"):
                m.run(self.work, self.settings, self.args)
            self.assertEqual(len(m.read_csv(self.csv)), 1)
            m.run(self.work, self.settings, self.args)
            self.assertEqual(seen, ["lightxdm", "sddm", "ly", "tty1"])
            self.args.seed = 0
            with self.assertRaisesRegex(ValueError, "schedule"):
                m.run(self.work, self.settings, self.args)

    def test_validation_exchange(self):
        expected = {"tty1": ["tester\n", "lightxdm-test\n", "startx\n"],
                    "lightxdm": ["tester\n", "lightxdm-test\n"], "ly": ["lightxdm-test\n"],
                    "sddm": ["lightxdm-test\n"]}
        for config, keys in expected.items():
            with self.subTest(config=config), mock.patch.object(m.vm, "poll_ssh", return_value=True), \
                    mock.patch.object(m, "guest") as command, \
                    mock.patch.object(m.vm, "ssh_command", return_value=["stub"]), \
                    mock.patch.object(m.subprocess, "Popen") as popen, mock.patch.object(m.time, "sleep"):
                qmp, raw = mock.Mock(), {}
                recorder = popen.return_value.__enter__.return_value
                recorder.stdout = [json.dumps({key: value}) for key, value in
                                   dict(prompt={}, ready={}, enters=[], trace=TRACE, later_ns=1, desktop={}).items()]
                recorder.wait.return_value = 0
                m.login(qmp, config, dict(SETTINGS, settle_s=60), raw, self.work)
                if config == "ly":
                    command.assert_called_once_with(f"python3 -B {m.GUEST} check-ly")
                self.assertEqual(raw["trace"], TRACE)
                self.assertEqual(qmp.type.call_args_list, [mock.call(text) for text in keys])
                self.assertEqual(qmp.checked_cmd.call_args_list, [
                    mock.call("screendump", filename=str(self.work / f"{config}-{phase}.png"), format="png")
                    for phase in ("prompt", "ready", "later")])

    def test_failure_keeps_partial_sample(self):
        (self.work / "raw").mkdir()
        result = row((1, 2, "ly"))

        def partial(qmp, config, settings, raw, shots):
            raw["prompt"] = dict(used_kib=2048, processes=[[11, "ly-dm", 1024]])
            raise RuntimeError("ready timed out")

        with mock.patch.object(m, "machine"), mock.patch.object(m, "login", side_effect=partial), \
                mock.patch.object(m.os, "getloadavg", return_value=(1.0,)), mock.patch("sys.stderr", io.StringIO()):
            m.attempt(self.work, dict(SETTINGS, own=m.OWN, x_server=m.X_SERVER), result)
        self.assertEqual((result["state"], result["reason"]), ("failed", "ready timed out"))
        self.assertEqual(result["prompt_login_mib"], 1)
        self.assertEqual(json.loads((self.work / "raw/1-2-ly.json").read_text())["row"], result)

    def test_csv(self):
        rows = [row((1, 1, "tty1")), row((1, 2, "ly"), "failed")]
        rows[1]["reason"] = 'unexpected "line", with | and\na newline'
        m.write_csv(self.csv, rows)
        self.assertEqual(m.read_csv(self.csv), rows)
        self.assertIn("round,position,configuration,state,reason,start_ms,password_ms,", self.csv.read_text())

    def test_memory(self):
        (self.work / "meminfo").write_text("MemTotal: 8192 kB\nMemAvailable: 1024 kB\n")
        for pid, name, kib, group in [(1, "sddm", 128, "system.slice"), (2, "Xorg", 256, "system.slice"),
                                      (3, "bash", 512, "user-0.slice"), (4, "bash", 640, "user-1000.slice")]:
            process = self.work / str(pid)
            process.mkdir()
            (process / "comm").write_text(name + "\n")
            (process / "cgroup").write_text(f"0::/user.slice/{group}/session-{pid}.scope\n")
            (process / "smaps_rollup").write_text(f"Pss: {kib} kB\nPss_Anon: 1 kB\n")
        sample_data = guest.memory(self.work)
        self.assertEqual(m.memory_values(sample_data, m.OWN["sddm"], m.X_SERVER),
                         dict(used_mib=7, pss_mib=1, login_mib=.125, x_mib=.25, processes=3))


class ReportTests(unittest.TestCase):
    def test_quartiles(self):
        self.assertEqual(m.distribution([8, 2, 4, 1]), [1, 1.75, 3, 5, 8])
        self.assertEqual(m.distribution([7]), [7] * 5)
        self.assertEqual(m.distribution([]), [None] * 5)

    def test_markdown(self):
        rows = [row((1, 1, "tty1"), value=2.0), row((1, 2, "ly"), value=5.0),
                row((2, 3, "ly"), "noisy", 9.0), row((3, 4, "ly"), "failed", 77.0)]
        report = m.summarize(rows)
        self.assertIn("3 runs (1 quiet, 1 noisy, 1 failed)", report)
        self.assertIn("| start_ms | 1 | 5.000 | 5.000 | 5.000 | 5.000 | 5.000 | 3.000 |", report)
        self.assertIn("| prompt_pss_mib | 2 | 5.000 | 6.000 | 7.000 | 8.000 | 9.000 | 5.000 |", report)
        self.assertIn("| 2 | 3 | noisy | 9.000 | — |", report)
        self.assertIn("| 3 | 4 | failed |", report)
        self.assertIn("`startx`", report)
        self.assertIn("X server", report)


if __name__ == "__main__":
    unittest.main()
