# Four ways to log in to Xfce on X11

How much memory is in use and how many processes are running at the login prompt and on the idle desktop? How much time passes from the start of the session launcher to a visible desktop? When the password is the last user action, how much time passes from pressing Enter to that same point?

Each login uses the same Arch Linux image, packages, virtual hardware and desktop. The login files and the processes that start the session differ.

| Configuration | What the user does | First program timed |
|---|---|---|
| `tty1` | Enter the name and password at the Arch login on TTY1, then type `startx` and press Enter | `/usr/bin/startx` |
| `lightxdm` | Enter the name and password on TTY1. The login file installed by lightXDM starts X | `/usr/bin/startx` |
| `ly` | Enter the password in Ly 1.4.1 on TTY1 | The X server or `/etc/ly/setup.sh`, whichever starts first |
| `sddm` | Enter the password in SDDM 0.21.0 | `/usr/share/sddm/scripts/Xsession` |

For `tty1`, `~/.xinitrc` sources the executable files matching `/etc/X11/xinit/xinitrc.d/?*.sh` and ends with `exec startxfce4`. For `lightxdm`, the installer uses its Xfce login files and the default password login. Ly and SDDM keep their package settings and remember `tester` and the Xfce session. SDDM already has an X server running for its greeter.

## Repeat the comparison

Use a Linux host with read and write access to `/dev/kvm`. Run the commands from a Git checkout as a regular user. The host needs Bash, Python 3, Git, `tar`, `ssh`, `qemu-system-x86_64` with PNG support and `qemu-img`. On Arch Linux the two QEMU packages are [`qemu-system-x86`](https://archlinux.org/packages/extra/x86_64/qemu-system-x86/) and [`qemu-img`](https://archlinux.org/packages/extra/x86_64/qemu-img/). CPU pinning also needs `taskset`. Allow space for the image, its overlays and temporary writes. The guest needs network access to the Arch repositories during preparation.

Use the [QEMU login test](../development.md#qemu-login-test) to build a dedicated image. This step also runs the login test and needs Docker with permission to run a privileged container, `ssh-keygen` and `flock`. If you already have its Xfce image, set `vm` to that directory and skip the build. It must contain `root.img`, `vmlinuz`, `initramfs.img`, `id_vm` and `host_key.pub`. The last file pins the guest SSH host key.

```bash
vm="${XDG_CACHE_HOME:-$HOME/.cache}/lightxdm-measure-vm"
work="${XDG_CACHE_HOME:-$HOME/.cache}/lightxdm-measure"
LIGHTXDM_VM_DIR="$vm" bash tests/qemu-arch.sh --strict xfce
```

Use a new or empty work directory. Keep both directories in place. Rebuilding the image would replace the backing file of the overlays.

```bash
python3 -B tests/qemu/measure.py prepare "$vm" "$work" --rounds 10 --seed 37
python3 -B tests/qemu/measure.py validate "$work"
```

Preparation ends with `Prepared four images`. Validation runs each configuration once. Check the launcher path, screen size, percentage of equal pixels and time from the client's first look to the ready event. Look in `validation/` for the prompt, the desktop when the event reaches the host and the desktop 3 seconds later. Check that the selected session is Xfce. Compare the two desktop images. Both should show the wallpaper and both panels. These four runs stay out of `runs.csv`.

```bash
python3 -B tests/qemu/measure.py run "$work" --rounds 10 --seed 37
python3 -B tests/qemu/measure.py summarize "$work/runs.csv"
```

The two 60-second waits alone take 80 minutes for 40 runs. Allow about two hours if each boot, login and shutdown together take a minute. Preparation, validation, load waits and repeats take additional time.

`prepare` saves paths, measurement settings and a plan in `settings.json`. The first `run` records the schedule it uses. It can set `--rounds`, `--seed`, `--max-load` and `--max-wait`. For pinning, give `--cpus LIST` to `prepare` so validation and every run use the same CPUs. The driver starts QEMU with `taskset -c`. If supplied to `run`, the list must match. A run needs a successful validation with the same measurement settings.

## What happens in the guest

`prepare` creates `base.qcow2` over `root.img`. In the guest it runs `pacman -Syu --noconfirm --ignore linux` with `ly`, `sddm`, `python` and every target from `bash install.sh --de xfce --list-packages`. It then removes every package that these and the base system do not need, because packages of another desktop can change a login: with `kwallet-pam` installed, the PAM files of Ly and SDDM also start `ksecretd`. The guest boots the kernel supplied with the image. Preparation stops if the repositories supply a different version of Ly or SDDM. It masks `man-db.timer`, `shadow.timer`, `archlinux-keyring-wkd-sync.timer`, `fstrim.timer` and the timers listed by `systemctl list-timers --all --plain --no-legend --full`. It installs the recorder and the XDG autostart entry, moves aside any existing `~/.config` for `tester`, shuts down and makes the base read-only.

Each configuration gets a separate overlay on that base. The lightXDM overlay uses the working tree and `install.sh --de xfce --no-packages`. The Ly overlay disables `getty@tty1.service` and enables `ly@tty1.service`. The SDDM overlay enables `sddm.service` and saves the user and session path in `/var/lib/sddm/state.conf`. The driver restarts each guest, logs in once to let Xfce, the keyring and caches initialise, waits for the desktop, shuts down and makes the overlay read-only.

Each measurement boots with `-snapshot`. The driver waits for SSH and `systemctl is-system-running --wait`. The recorder starts as root through SSH. After 60 seconds it samples memory at the prompt. The host types through QMP. The guest waits up to 120 seconds from the last Enter for the ready event, waits another 60 seconds and samples memory again. The host collects the data and powers off the guest.

### How Ly remembers the login

Before the first login, `prepare` writes `/etc/ly/save.txt` in the format [Ly 1.4.1](https://github.com/fairyglade/ly/blob/v1.4.1/src/main.zig) uses for a new file. The first line is the zero-based index of `tester` in Ly's login list. One line per user follows in the same order, including `root`. The driver finds the index of `/usr/share/xsessions/xfce.desktop` in Ly's session order. In this example `tester` follows `root` and Xfce has index 8.

```text
1
root:0
tester:8
```

Ly rewrites the file at login. On the next boot it uses the saved index to look up the user in the file and puts the cursor in the password field. A shorter list can put the index out of range and leave the focus on the login field. The driver keeps Ly's own file and boots a snapshot to check the prompt again during `prepare`. At each Ly prompt it checks for `tester` and `Xfce Session` and reads the cursor position from `/dev/vcsa1`. Wrong focus stops the check before the host types the password.

### One reference desktop

The same X11 client starts through `/etc/xdg/autostart/measure.desktop` in all four sessions. It checks that an `Xfce4-panel` window and a screen-sized `Xfdesktop` window are viewable. The root window's `_NET_SUPPORTING_WM_CHECK` must point to a window that names itself through the same property.

The client records the reference only at the first `tty1` login. Once the windows are viewable, it waits 5 seconds. It then reads ten full-width rows of the root window once a second. Row 12 crosses the top panel and row `height - 24` crosses the lower panel. The other eight rows divide the screen height into ninths. The client skips a sample if at least 98% of the pixels across the eight middle rows are black. It saves the second of two consecutive samples that agree on at least 98% of all sampled pixels. It leaves the compositor settings alone.

The host saves the screen size and pixels as `reference.json` in the work directory. All four overlays use the same file at `/var/lib/measure-reference.json`. The host copies it into the other three overlays before their first login. If the reference never settles or any desktop fails to match it within the time limit, `prepare` fails.

### Where the clock starts and stops

All timestamps use the guest's `CLOCK_MONOTONIC`. The recorder sets `EVIOCSCLOCKID` on the keyboard's `/dev/input/event*` device and keeps only Enter presses. It records program starts with the tracefs event `sched:sched_process_exec` and `trace_clock` set to `mono`. The login files and launchers contain no timing code.

**Start to ready** begins at the first matching program path after the last Enter. A missing launcher fails the run. **Password to ready** begins at the Enter after the password and includes authentication and all intervening work. For `tty1`, typing `startx` is a separate user step. The password interval is blank.

The client checks every 10 ms. **Ready** is the first check that finds the windows viewable, confirms the window manager and matches at least 98% of the sampled pixels at the reference screen size. The client reads each row with `XGetImage` once and reuses its buffer with `XGetSubImage` on later checks. It expects 24-bit colour in little-endian 32-bit pixels. All three colour channels must match. The padding byte does not count.

Xfce can start the client after the windows appear. If the very first check already meets every condition, the run is `failed`. The client missed the event. Scheduling and X11 requests can delay a check.

The 98% threshold allows the panel clock to differ. Small icons and text may appear later. Changes between sampled rows can go undetected. The event says nothing about when the desktop responds to input or when other startup work ends.

### Memory and processes

Used memory is `MemTotal` minus `MemAvailable` from `/proc/meminfo`. This is a guest-wide figure and includes the measurement session. The kernel gives no per-slice breakdown of that difference.

The process count and proportional set size (PSS) totals exclude everything under `user-0.slice`, including the SSH recorder. The recorder reads `Pss:` in `/proc/*/smaps_rollup` once per user-space process. The total includes the login processes and X server. Their two subtotals use process names from `/proc/*/comm`. All memory columns use MiB.

| Subtotal | Names |
|---|---|
| `tty1` and `lightxdm` | `agetty`, `login`, `startx`, `xinit` |
| `ly` | `ly-dm` |
| `sddm` | `sddm`, `sddm-helper`, `sddm-greeter`, `sddm-greeter-qt` (the first 15 bytes of `sddm-greeter-qt6`) |
| X server | `X`, `Xorg`, `Xorg.wrap` |

## Order, repeats and output

Each round shuffles the four configurations from the seed. Before each run the host waits for its one-minute load to fall below `--max-load` (default 2.0). After `--max-wait` minutes (default 30) it stops. Repeat the same `run` command to continue at the next position.

The recorder reads steal time from `/proc/stat` at every Enter and at the ready event. The interval begins at the password Enter, or at the Enter after `startx` for `tty1`. A run is `noisy` when the increase exceeds 1% of the interval multiplied by the number of virtual CPUs. Equality counts as `quiet`. Further rounds include only configurations still short of the requested quiet count. Each configuration gets at most twice the requested number of attempts, including failures.

- `runs.csv` has one row per attempt, including its round, position, state, reason, both intervals in ms, both memory samples, process counts, steal time in ms and host load before and after.
- `raw/` holds one JSON file per attempt. It includes the Enter timestamps, program starts between password and ready, and each process ID, name and PSS in KiB. Under `ready`, `first_ns`, `viewable_ns` and `ns` give the times of the first check, the first check with viewable windows and the ready check. Each timestamp marks the end of a check. `equal_share` is the fraction of matching pixels at that check and `look_ns` is its duration in nanoseconds. A failed attempt keeps the data collected so far.
- `packages.txt` lists every package in the guest with its version.
- `environment.json` gives the versions of the packages that take part in a login, the lightXDM revision, QEMU version, virtual CPUs, memory, display and pinning. The host fields are CPU model, core count and memory size.
- `summarize` prints Markdown with counts, minimum, inclusive quartiles, median, maximum and individual values. Differences subtract the `tty1` median from each configuration's median. The two login intervals omit noisy runs. Memory, process counts, load and steal include them. Failed attempts appear in the individual rows and contribute to no statistic.

These measurements describe one computer, one virtual machine setup with a software-drawn display and one desktop. They cannot predict a login on a physical device, with another desktop or with different packages. The prompt and idle samples do not describe peak memory during login.

## Results

No rounds have been recorded with this method.
