# Four ways to log in to Xfce on X11

How much memory is in use and how many processes are running at the login prompt and on the idle desktop? How much time passes from the start of the session launcher to a visible desktop? When the password is the last user action, how much time passes from pressing Enter to that same point?

Each login uses the same Arch Linux image, packages, virtual hardware and desktop. The login files and the processes that start the session differ.

| Configuration | What the user does | First program timed |
|---|---|---|
| `tty1` | Enter the name and password at the Arch login on TTY1, then type `startx` and press Enter | `/usr/bin/startx` |
| `lightxdm` | Enter the name and password on TTY1. The login file installed by lightXDM starts X | `/usr/bin/startx` |
| `ly` | Enter the password in Ly 1.4.1 on TTY1 | The X server or `/etc/ly/setup.sh`, whichever starts first |
| `sddm` | Enter the password in SDDM 0.21.0 | `/usr/share/sddm/scripts/Xsession` |

For `tty1`, `~/.xinitrc` sources the executable files matching `/etc/X11/xinit/xinitrc.d/?*.sh` and ends with `exec startxfce4`. lightXDM uses its Xfce login files and its [password login](../startx-autologin.md#keyring-unlock-trade-off), which asks for user name and password. Ly and SDDM keep their package settings and remember `tester` and the Xfce session. With `tty1` nothing starts GNOME Keyring. The other three start it at login.

## Repeat the comparison

Use a Linux host with read and write access to `/dev/kvm`. Run the commands from a Git checkout as a regular user. The host needs Bash, Python 3.9 or later, Git, `tar`, `ssh`, `qemu-system-x86_64` with PNG support and `qemu-img`. On Arch Linux the two QEMU packages are [`qemu-system-x86`](https://archlinux.org/packages/extra/x86_64/qemu-system-x86/) and [`qemu-img`](https://archlinux.org/packages/extra/x86_64/qemu-img/). CPU pinning also needs `taskset`. The virtual machine gets 4 GiB of memory and four virtual CPUs. The image, the package cache and the overlays took about 7 GiB of disk space here. Allow more for the Docker image and temporary writes. The guest needs network access to the Arch repositories during preparation.

Use the [QEMU login test](../development.md#qemu-login-test) to build a dedicated image. This step also runs the login test and needs Docker with permission to run a privileged container, `ssh-keygen` and `flock`. If you already have its Xfce image, set `vm` to that directory and leave out the last of the three commands. It must contain `root.img`, `vmlinuz`, `initramfs.img`, `id_vm` and `host_key.pub`. The last file pins the guest SSH host key.

```bash
vm="${XDG_CACHE_HOME:-$HOME/.cache}/lightxdm-measure-vm"
work="${XDG_CACHE_HOME:-$HOME/.cache}/lightxdm-measure"
LIGHTXDM_VM_DIR="$vm" bash tests/qemu-arch.sh --strict xfce
```

Use a new or empty work directory. Keep both directories in place. Rebuilding the image would replace the backing file of the overlays.

```bash
python3 -B tests/qemu/measure.py prepare "$vm" "$work" --rounds 10 --seed 220
python3 -B tests/qemu/measure.py validate "$work"
```

Preparation ends with `Prepared four images`. Both `validate` and `run` stop if the QEMU version differs from `environment.json`. Validation clears the old PNGs in `validation/` and runs each configuration once. Check the launcher, screen size, percentage of equal pixels and time from the client's first look to ready. Inspect the prompt, the desktop when the event reaches the host and the desktop 3 seconds later. Check that Xfce is selected and both desktop images show the wallpaper and both panels. These runs stay out of `runs.csv`.

```bash
python3 -B tests/qemu/measure.py run "$work" --rounds 10 --seed 220
python3 -B tests/qemu/measure.py summarize "$work/runs.csv"
```

The two 60-second waits alone take 80 minutes for 40 runs. Allow about two hours if each boot, login and shutdown together take a minute. Preparation, validation, load waits and repeats take additional time.

`prepare` saves paths, measurement settings and a plan in `settings.json`. The first `run` records the schedule it uses. It can set `--rounds`, `--seed`, `--max-load` and `--max-wait`. For pinning, give `--cpus LIST` to `prepare` so validation and every run use the same CPUs. The driver starts QEMU with `taskset -c`. If supplied to `run`, the list must match. A run needs a successful validation with the same measurement settings.

## What happens in the guest

`prepare` creates `base.qcow2` over `root.img`. In the guest it runs `pacman -Syu --noconfirm --ignore linux` with `ly`, `sddm`, `python` and every target from `bash install.sh --de xfce --list-packages`. It removes packages these and the base system do not need. With `kwallet-pam` installed, for example, Ly and SDDM would also start `ksecretd`. The guest boots the kernel supplied with the image. Preparation stops if the repositories supply a different version of Ly or SDDM.

The driver masks `serial-getty@ttyS0.service` so the serial console used for the boot log adds no second `agetty`. It also masks `man-db.timer`, `shadow.timer`, `archlinux-keyring-wkd-sync.timer`, `fstrim.timer` and the timers listed by `systemctl list-timers --all --plain --no-legend --full`. It installs the recorder and the XDG autostart entry, moves aside any existing `~/.config` for `tester`, shuts down and makes the base read-only.

Each configuration gets a separate overlay on that base. The lightXDM overlay uses the working tree and `install.sh --de xfce --no-packages --password-login`. It also gets `lib/start-guard.sh` where the package puts it, so that each login includes the script that [watches the start](../startx-autologin.md#when-the-desktop-did-not-come-up). The Ly overlay disables `getty@tty1.service` and enables `ly@tty1.service`. The SDDM overlay enables `sddm.service` and saves the user and session path in `/var/lib/sddm/state.conf`. The driver restarts each guest, logs in once to initialise Xfce and its caches, waits for the desktop, shuts down and makes the overlay read-only.

Each measurement boots with `-snapshot`. The driver waits for SSH and `systemctl is-system-running --wait`. The recorder starts as root through SSH. After 60 seconds it samples memory at the prompt. The host types through QMP. The guest waits up to 120 seconds from the last Enter for the ready event, waits another 60 seconds and samples memory again. The host allows the recorder 300 seconds in all. If it times out, the attempt fails. The host powers off the guest after each attempt.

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

| Time to ready (ms) | Start |
|---|---|
| `start_ms` | First matching launcher for that login after the last Enter |
| `password_ms` | Enter after the password. Includes authentication. Blank for `tty1` because the user still has to type `startx` |
| `xfce_ms` | First execution of `/usr/bin/startxfce4` after the last Enter. Ly uses `/usr/sbin/startxfce4` because Arch links `/usr/sbin` to `/usr/bin` |

Launcher times describe each login but cannot rank them because the clock starts at different stages. `startx` still has to write the X authority file and start the X server. Ly has already run `xauth` and SDDM already has an X server for its greeter. The clock leaves out what lightXDM's login file does before `startx`. Only `xfce_ms` covers the same stage in all four. Xfce starts its own `gpg-agent` within this stage in all four. Two parts of lightXDM also run in this stage: the script that watches the start, which wakes once a second, and an autostart entry that asks `gpgconf` whether the agent serves SSH keys. Here it does not, so the entry ends there. The run fails if the trace lacks the launcher or `startxfce4` between the last Enter and ready.

The client checks every 10 ms. **Ready** is the first check that finds the windows viewable, confirms the window manager and matches at least 98% of the sampled pixels at the reference screen size. The client reads each row with `XGetImage` once and reuses its buffer with `XGetSubImage` on later checks. It expects 24-bit colour in little-endian 32-bit pixels. All three colour channels must match. The padding byte does not count.

Xfce can start the client after the windows appear. If the very first check already meets every condition, the desktop was ready at that moment or earlier. The run counts, its reason says that its times are upper limits, and the summary gives the number of such runs. Repeating them instead would remove the fastest logins. Scheduling and X11 requests can delay a check.

The 98% threshold allows the panel clock to differ. Small icons and text may appear later. Changes between sampled rows can go undetected. The event says nothing about when the desktop responds to input or when other startup work ends.

### Memory and processes

Used memory is `MemTotal` minus `MemAvailable` from `/proc/meminfo`. This is a guest-wide figure and includes the measurement session. The kernel gives no per-slice breakdown of that difference.

The process count and proportional set size (PSS) totals exclude everything under `user-0.slice`, including the SSH recorder. The recorder reads `Pss:` in `/proc/*/smaps_rollup` once per user-space process. The total includes the login processes and X server. Their two subtotals use process names from `/proc/*/comm`. All memory columns use MiB.

| Subtotal | Names |
|---|---|
| `tty1` and `lightxdm` | `agetty`, `login`, `bash`, `startx`, `xinit` |
| `ly` | `ly-dm` |
| `sddm` | `sddm`, `sddm-helper`, `sddm-greeter`, `sddm-greeter-qt` (the first 15 bytes of `sddm-greeter-qt6`) |
| X server | `X`, `Xorg`, `Xorg.wrap` |

The Bash login shell stays running when the user types `startx`. lightXDM replaces it with `startx`.

SDDM's greeter also has its own user manager and D-Bus broker. These four processes count in the totals but not in the subtotal, because other sessions use the same names.

## Order, repeats and output

Each round shuffles the four configurations from the seed. With seed 220 and ten rounds, each configuration takes each of the four positions two or three times. Before each run the host waits for its one-minute load to fall below `--max-load` (default 2.0). After `--max-wait` minutes (default 30) it stops. Repeat the same `run` command to continue at the next position.

Each configuration runs until it completes `--rounds` logins (default 10) or uses twice that many attempts. Before each attempt the driver writes a `failed` row with reason `interrupted` to `runs.csv`. It replaces that row after saving the raw JSON.

| State | Statistics |
|---|---|
| `ok` | Completed. Every recorded value counts |
| `failed` | Incomplete. Only the individual rows show its values |

The recorder reads steal time from `/proc/stat` at each Enter and at ready. A percentage cutoff would drop different runs for different logins because the time from the last Enter to ready includes authentication for all except `tty1`.

`summarize` prints Markdown with the individual attempts and each measure's count, minimum, inclusive quartiles, median and maximum. The last column subtracts the `tty1` median where shown.

| `runs.csv` columns | What they record | Median − tty1 |
|---|---|---|
| `round`, `position`, `configuration`, `state`, `reason` | Attempt and outcome | — |
| `start_ms`, `password_ms` | Launcher and password times | — |
| `xfce_ms` | Xfce time | Yes |
| `prompt_*`, `desktop_*` | `used_mib`, `pss_mib`, `login_mib`, `x_mib`, `processes` at each sample | Yes |
| `steal_ms` | Increase in steal time across virtual CPUs from the last Enter to ready | — |
| `load_before`, `load_after` | Host one-minute load before and after the attempt | — |

- `raw/` holds the Enter timestamps, program starts between password and ready, and each process ID, name and PSS in KiB. Under `ready`, `first_ns`, `viewable_ns` and `ns` mark the end of the first check, the first check with viewable windows and the ready check. `equal_share` is the fraction of matching pixels and `look_ns` is the check's duration in nanoseconds. Failed attempts keep partial data when available.
- `packages.txt` lists every package in the guest with its version.
- `environment.json` gives login package versions, the lightXDM revision (`-dirty` for local changes to tracked files), QEMU version, virtual CPUs, memory, display and pinning. The host fields are CPU model, core count and memory size.

These measurements describe one computer, one virtual machine setup with a software-drawn display and one desktop. They cannot predict a login on a physical device, with another desktop or with different packages. The prompt and idle samples do not describe peak memory during login.

## Results

The 40 logins of 31 December 2026 used lightXDM at commit `d386338`, 26 commits after version 1.7.1. The virtual machine had 4 CPUs and 4 GiB of memory and was pinned to CPUs 0 to 3 of a computer with an Intel Core Ultra 9 386H and 31 GiB. Every login completed at the first attempt. No time is an upper limit. The host's one-minute load before an attempt stayed below 1.23.

Each cell gives the median of ten logins, with the smallest and the largest value in parentheses.

| Time (s) | `tty1` | `lightxdm` | `ly` | `sddm` |
|---|---:|---:|---:|---:|
| Password to ready | — | 2.04 (1.95–2.10) | 2.06 (1.89–2.22) | 1.37 (1.25–1.48) |
| Start of Xfce to ready | 1.40 (1.25–1.51) | 1.39 (1.30–1.45) | 1.40 (1.36–1.56) | 1.17 (1.10–1.27) |
| Launcher to ready, different starting points | 1.91 (1.79–2.06) | 1.93 (1.85–1.99) | 1.93 (1.78–2.07) | 1.18 (1.11–1.28) |

| At the prompt (MiB) | `tty1` | `lightxdm` | `ly` | `sddm` |
|---|---:|---:|---:|---:|
| Used memory | 303 (295–307) | 303 (295–308) | 308 (294–310) | 472 (457–475) |
| PSS of all processes | 33.2 (32.8–33.7) | 33.3 (33.1–33.8) | 35.3 (34.9–36.0) | 273.8 (268.0–274.9) |
| PSS of the login processes | 0.5 (0.5–0.6) | 0.5 (0.5–0.6) | 2.7 | 169.3 (163.7–170.7) |
| PSS of the X server | 0.0 | 0.0 | 0.0 | 62.6 (62.2–62.7) |
| Number of processes | 14 | 14 | 14 | 21 |

| On the idle desktop (MiB) | `tty1` | `lightxdm` | `ly` | `sddm` |
|---|---:|---:|---:|---:|
| Used memory | 526 (517–535) | 528 (521–538) | 530 (518–536) | 533 (526–537) |
| PSS of all processes | 306.1 (305.0–308.0) | 308.1 (307.6–310.3) | 309.3 (305.5–311.0) | 344.4 (343.3–346.4) |
| PSS of the login processes | 6.1 (6.0–6.1) | 4.9 (4.9–5.1) | 6.6 (6.5–6.7) | 22.1 (21.9–22.2) |
| PSS of the X server | 68.5 (68.3–68.5) | 68.4 (68.3–68.6) | 68.4 (64.7–68.6) | 66.1 (65.6–66.2) |
| Number of processes | 52 | 52 | 52 | 51 |

- **SDDM shows the desktop first.** After the password it needs about 0.7 s less than lightXDM and Ly. Its slowest login beat the fastest one of both. Most of the lead is the X server, which already runs for SDDM's greeter. lightXDM and Ly start it after the password. From the start of the X server it takes a median of 0.50 s until `~/.xinitrc` begins with lightXDM, and the same until `/etc/ly/setup.sh` begins with Ly. The rest arises after `startxfce4`: 0.22 s compared with lightXDM and 0.23 s compared with Ly. Its cause was not examined.
- **SDDM needs more memory at the prompt.** Used memory was 169 MiB higher than with lightXDM, and 7 more processes were running. The greeter ends at login. On the desktop SDDM's median was 5 MiB higher, a difference that ten logins cannot confirm. PSS, which also counts pages of program files that the kernel can drop, was 36 MiB higher there. The login processes account for 17 MiB of that and the window manager `xfwm4` for 19 MiB. The cause of the second part was not examined.
- **lightXDM and Ly show no clear difference in time.** Their medians differ by 16 ms, far less than the spread of either. Ten logins each cannot rule out a real difference of up to 0.11 s (Hodges-Lehmann interval at 95.7%: Ly 81 ms faster to 108 ms slower). Ly's login processes use about 2 MiB more PSS. The 5 MiB more of used memory at its prompt did not show in the earlier round described below.
- **lightXDM adds little to a TTY1 login by hand.** Its lines in the login file take a median of 0.01 s before `startx`, the start of the watching script included. Its `~/.xinitrc` takes 0.01 s and the short one of `tty1` 0.02 s. At the prompt both run the same 14 processes. On the idle desktop the watching script had ended in all ten logins. Used memory there was 528 MiB against 526, a difference that ten logins cannot confirm. PSS is 2.0 MiB higher. GNOME Keyring adds 3.5 MiB, and `startx` replaces the login shell, which saves 1.2 MiB. With `tty1` the user also has to type `startx`, which none of these times includes.
- **The time from the password to the desktop starts at Enter.** It leaves out the typing before. lightXDM's password login also asks for the user name, which Ly and SDDM remember. A [preset user](../startx-autologin.md#preset-user-type-only-your-password), which a first install sets up since version 1.9, saves that step in lightXDM. `tty1` has no such time, because the user still types `startx`. Ly also lets you choose a session at the prompt. The time from power-on to the prompt was not measured, and SDDM starts its X server and greeter there. Neither was a Wayland desktop, which does not use that X server.

Steal time between Enter and ready stayed at or below 50 ms in every login.

Compare the logins of one round with each other, not the seconds of two rounds. The [earlier round](https://github.com/eserlxl/lightXDM/tree/v1.7.1/docs/measurements) of 30 December 2026, 13 commits after version 1.7.0, gave the same memory: the medians of used memory differ by less than 4 MiB, those of PSS by less than 1 MiB. Every login was quicker then: Xfce needed 0.07 to 0.17 s less to be ready, also with `tty1`, which contains nothing of lightXDM. In the virtual machine only lightXDM and glibc had changed. The cause was not examined.

[`runs.csv`](runs.csv) lists every login. In a clone of the repository, `python3 -B tests/qemu/measure.py summarize docs/measurements/runs.csv` prints them with the quartiles. [`raw.tar.xz`](raw.tar.xz) holds the `raw/` files, and [`environment.json`](environment.json) and [`packages.txt`](packages.txt) name the versions.
