# lightXDM

[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPL--3.0--or--later-blue.svg)](LICENSE)
[![Platform: Arch Linux](https://img.shields.io/badge/platform-Arch%20Linux-1793d1.svg)](https://archlinux.org)

Display-manager-free TTY1 login: your desktop starts and its keyring unlocks. lightXDM is for minimalists, Arch Linux users, and those who prefer a TTY1 login over SDDM/LightDM: X11 desktops start with `startx`; KDE Plasma, GNOME, and Budgie start on Wayland. The installer sets up keyring unlock through PAM and turns off display managers. `uninstall.sh` reverts these configuration changes; the packages it installed stay.

## Contents

- [Quick start](#quick-start)
- [Install](#install)
- [Supported desktops](#supported-desktops)
- [Login modes](#login-modes)
- [Before you install](#before-you-install)
- [Uninstall](#uninstall)
- [Documentation](#documentation)
- [Development](#development)
- [License](#license)

## Quick start

```sh
git clone https://github.com/eserlxl/lightXDM.git
cd lightXDM
bash install.sh   # as your regular user, not root
```

Or install the [`lightxdm`](https://aur.archlinux.org/packages/lightxdm) AUR package, which adds the commands and sets nothing up by itself:

```sh
yay -S lightxdm    # or: paru -S lightxdm
lightxdm-install   # same options as install.sh; after a package update, run lightxdm-update
```

It asks for your sudo password up front (again only if the package download outlasts sudo's timeout).

Reboot (log out only works when no display manager was running), log in on TTY1, and your desktop starts automatically.

## Install

> **Upgrading an existing installation**
>
> If you set up lightXDM before it recorded a login owner, run `sudo lightxdm-install --set-owner <user>` once from that account. Replace `<user>` with its username.
> Until then, `lightxdm-update` refreshes only home files and leaves PAM unchanged. See the [upgrade instructions](docs/installation.md#upgrading-an-existing-installation).

You need Arch Linux (or a derivative) with systemd, and a user with working `sudo` (on Arch usually through the `wheel` group). Without options, the installer detects your desktop (or asks which one to install); for an interactive first-run walkthrough that checks readiness before asking for `sudo`, run `bash install.sh --guided` (or `lightxdm-install --guided`).

See [docs/cli-reference.md](docs/cli-reference.md) for the `install.sh` option reference (`bash install.sh --help` lists every option), and [docs/installation.md](docs/installation.md) for a full walkthrough of each step.

## Supported desktops

| Desktop | Starts with | Keyring unlocked by PAM | Polkit agent |
|---|---|---|---|
| KDE Plasma (`plasma`) | Wayland, through `~/.wayland-session` | KWallet | polkit-kde-agent |
| GNOME (`gnome`) | Wayland, through `~/.wayland-session`; **no screen lock without GDM** | GNOME Keyring | built into GNOME Shell |
| Budgie (`budgie`) | Wayland, through `~/.wayland-session` | GNOME Keyring | budgie-polkit-dialog |
| XFCE, i3 | `startx`, through `~/.xinitrc` | GNOME Keyring | polkit-gnome (started by the template) |
| LXDE (`lxde`) | `startx`, through `~/.xinitrc` | GNOME Keyring | lxpolkit (from lxsession) |
| MATE (`mate`) | `startx`, through `~/.xinitrc` | GNOME Keyring | mate-polkit |
| Cinnamon (`cinnamon`) | `startx`, through `~/.xinitrc` | GNOME Keyring | built into Cinnamon |
| LXQt (`lxqt`) | `startx`, through `~/.xinitrc` | GNOME Keyring | lxqt-policykit |
| Your own window manager | X11 or Wayland, with your template and `--no-packages` | GNOME Keyring by default, KWallet with `--keyring kwallet`, or none with `--no-keyring` | your choice |

Wayland desktops do not install `xorg-server` or `xorg-xinit`. See [GNOME session requirements](docs/installation.md#gnome-session-requirements) before choosing GNOME.

## Login modes

1. **Password login (default):** type your password on TTY1; the desktop starts and PAM unlocks your keyring with that password.
2. **Autologin:** `sudo bash enable-autologin.sh YOURUSER` (or `bash install.sh --no-keyring --autologin`, or `bash install.sh --login-mode autologin` on an existing install; `bash install.sh --login-mode password` switches back) logs you in without a password, so the keyring cannot unlock automatically (`bash enable-autologin.sh --status` or `--status --json` inspects saved autologin state without sudo). With the AUR package, `lightxdm-autologin` takes the same arguments as `enable-autologin.sh`: `sudo lightxdm-autologin YOURUSER`, `sudo lightxdm-autologin --disable`, and `lightxdm-autologin --status [--json]`. See [docs/startx-autologin.md](docs/startx-autologin.md).

## Before you install

**GNOME cannot lock the screen without GDM.** It shows “Screen Lock disabled — Screen Locking requires the GNOME display manager”. lightXDM disables GDM along with other display managers. **light-locker likewise locks only under LightDM**, which the TTY1 login replaces: on an X11 desktop lock with `xfce4-screensaver` (XFCE; also clear a `LockCommand` that runs light-locker), `mate-screensaver` (MATE) or `xscreensaver` instead, while Cinnamon's own `cinnamon-screensaver` already works; see [Screen locking with light-locker](docs/installation.md#screen-locking-with-light-locker).

> **Important:**
> - **Do NOT run `install.sh` as root or with `sudo`.** Run it as your regular user. The script will use `sudo` internally when needed.
> - Your user **must have working `sudo`** (on Arch usually through the `wheel` group). If `sudo -v` fails, the error messages explain how to add your user to the `wheel` group and enable its rule in `/etc/sudoers`.
> - If you run `sudo bash install.sh` or run as root, the script will exit with an error (only `--set-owner <user>` requires root, while `--set-owner <user> --dry-run`, `--help`, `--status`, `--list-sessions`, `--list-packages`, `--update --dry-run`, `--pam-only --dry-run`, `--recover --dry-run`, `--fix --dry-run`, `--login-mode <...> --dry-run`, `--dotfile-updates diff`, `--dotfile-updates <...> --dry-run`, `--setup-shell <...> --dry-run`, `--setup-gpg <...> --dry-run`, `--shell-snippet`, and `--dry-run` work without the root check; `--check-keyring` and `--verify-session` refuse root and must run in your desktop session, while `--preflight` and `--doctor` inspect your regular user's setup and must be run as your regular user; also run `--status`, `--update`, `--pam-only`, `--recover`, `--fix`, `--login-mode`, `--dotfile-updates`, `--setup-shell`, `--setup-gpg`, and `--dry-run` as your regular user for your own home directory).

What the installer changes outside your home, so nothing comes as a surprise:

- It **disables enabled display managers** (SDDM, LightDM, GDM, LXDM, `ly@tty1`, and whatever `display-manager.service` points to), so the next boot ends at a TTY1 login. `uninstall.sh` re-enables them. One whose unit file is linked in from outside systemd's unit directories (`systemctl link`, or `systemctl enable /path`) is recorded, disabled, and then linked back, so `uninstall.sh` restores it; if `systemctl link` cannot restore that link (for example, its target is itself a symlink or has a different unit name), the install and `--fix` stop before disabling it, and `--preflight`, `--doctor` and `--dry-run` report the link that blocks the handover. A `display-manager.service` that systemd starts at boot without an enabled display manager behind it (a non-empty unit file of its own, or a link to a file outside systemd's unit directories or to a unit inside them that is not masked, a mask for this boot only counting as unmasked), or a link that disabling its display manager would delete for good, one `uninstall.sh` could not link back (to a file outside systemd's unit directories other than its unit's own, or to a unit whose linked unit file `systemctl link` cannot restore, as its target is itself a link), stops the install and `--fix` before they change anything; both print a remedy: the command that moves it aside or, for a stock display manager masked for this boot only, the one that unmasks it. So does a linked unit file named `display-manager.service` itself (`systemctl enable /path/display-manager.service`), with the move: `graphical.target` starts it by that name, so linked back after the disable it would start again.
- It **appends keyring lines to `/etc/pam.d/login`** (backup at `/etc/pam.d/login.lightxdm.bak`) unless you pass `--no-keyring`. If a util-linux update leaves `/etc/pam.d/login.pacnew` and you take it over that file, run `lightxdm-update` afterwards (`bash install.sh --update` from a git clone) to bring the lines back (the AUR package's pacman hook reminds you).
- For **GNOME only**, it inserts a PAM block before the first session line in `/etc/pam.d/login`, using `/etc/lightxdm/gnome-session-type.conf` to register a Wayland session **only for the installing user on TTY1**, including with `--no-keyring` (if you merge `/etc/pam.d/login.pacnew`, run `lightxdm-update` to bring the block back too; the package's pacman hook reminds you). Installing another desktop or running `uninstall.sh` removes the block and config; `uninstall.sh --keyring-only` keeps them. See [why GNOME needs this](docs/installation.md#gnome-session-requirements).
- It installs no Polkit rule: systemd already allows power-off, reboot, suspend and hibernate in an active local session. Older versions installed `/etc/polkit-1/rules.d/49-nopasswd.rules`; `uninstall.sh` still removes it (or restores the rule it replaced), and `--no-polkit-rule` is accepted but no longer needed.

In your home it replaces `~/.bash_profile` and `~/.xinitrc` (or `~/.wayland-session` for Wayland sessions), keeping your copies as `*.lightxdm.bak`. A later `lightxdm-install` replaces them again and keeps your edits only as `*.lightxdm-edited` copies, while `lightxdm-update` leaves a file you edited alone and puts the new template beside it as `*.lightxdm-new`. Put shell settings in `~/.bashrc` (terminals and other logins read it, but on TTY1 the desktop starts before it, and bash stops reading `~/.profile` and `~/.bash_login` once `~/.bash_profile` exists) and session changes, including environment variables the desktop needs, in a template under `~/.config/lightxdm/` (`install.sh --init-template --de <id>`; X11 templates also source `~/.xprofile`). An executable `~/.wayland-session` takes precedence over `startx`; installing an X11 desktop moves it aside and removes it, and uninstall restores it. See [session backups](docs/installation.md#session-files-and-backups). If your desktop keeps crashing, TTY1 auto-start pauses itself; see [Recovery](docs/startx-autologin.md#recovery).

## Uninstall

**With the AUR package, run `sudo lightxdm-uninstall` first and `sudo pacman -R lightxdm` after it: removing the package alone leaves the setup in place.**

On an older installation without an owner record, `sudo lightxdm-uninstall` stops before changing anything and asks you to [set the login owner with `--set-owner`](docs/installation.md#upgrading-an-existing-installation).

Run `sudo bash uninstall.sh` (`sudo lightxdm-uninstall` with the package) from your user account to restore backups and remove lightXDM configuration (pass `--dry-run` first to preview what would change without modifying anything, or `--dry-run --json` for machine-readable JSON on stdout). Packages the installer installed are not removed. Neither is a `--setup-gpg` block in `gpg-agent.conf`: drop it first with `bash install.sh --setup-gpg remove` (`lightxdm-install --setup-gpg remove` with the package), without sudo.

lightXDM keeps user state in `~/.local/state/lightxdm` by default. An absolute `XDG_STATE_HOME` without newlines or `..` components selects `$XDG_STATE_HOME/lightxdm`. A relative value uses the default in every working directory. The installer saves a custom location in `~/.lightxdm-state-home` so uninstall can find the target user's records after `sudo` clears the environment. For an older installation, pass the original absolute value to the current uninstaller with `sudo XDG_STATE_HOME="$XDG_STATE_HOME" bash uninstall.sh` (or `sudo XDG_STATE_HOME="$XDG_STATE_HOME" lightxdm-uninstall`). Uninstall removes saved choices, dotfile hashes, launch counters and resolved shell hook records. It removes the state directory only if empty and keeps unresolved hook paths for a retry.

Display managers disabled by the installer are re-enabled for the next boot, using `/etc/lightxdm/disabled-display-managers`; the state file is then removed (they are tried newest first, and once one is re-enabled any other that fails is skipped with a warning, because only one display manager can be enabled; the same holds when `display-manager.service` already points at another enabled display manager, such as one you enabled yourself, or is a unit file of its own: a non-empty regular file, or a link to one outside systemd's unit directories (an empty file there is a mask and blocks the others without counting as a display manager); a template instance such as `ly@tty1` never takes `display-manager.service`, so it never counts as the display manager that blocks the others and is never skipped because of one; a display manager that was removed or masked since install is skipped with a warning; when a template instance fails, or when nothing but template instances can be re-enabled and `display-manager.service` points at no other enabled unit, the failed units stay recorded there and uninstall exits with an error). Other display managers are left unchanged. A `display-manager.service` you moved aside on the installer's advice stays at `display-manager.service.lightxdm-moved` (an earlier one moved there is kept as `display-manager.service.lightxdm-moved.~1~`): while nothing is at `display-manager.service` and no display manager it re-enables takes that place, the uninstall and its `--dry-run` name the command that moves it back. To use a different state path, set `DM_STATE_FILE` to the same path for both scripts (pass it through sudo when uninstalling). To keep everything else and remove only the keyring lines lightXDM added to `/etc/pam.d/login` (for example to switch to autologin), run `sudo bash uninstall.sh --keyring-only` (`--dry-run` and `--dry-run --json` work with it too).

## Documentation

User guides:

| Guide | What it covers |
|---|---|
| [Installation](docs/installation.md) | the AUR package, every installer step and option, login modes, uninstall details |
| [CLI reference](docs/cli-reference.md) | `install.sh` and `lightxdm-install` options |
| [Features](docs/features.md) | why lightXDM exists and what it sets up per desktop |
| [TTY1 auto-start and autologin](docs/startx-autologin.md) | how the desktop starts, autologin, zsh/fish, recovery |
| [KWallet auto-unlock](docs/kwallet-autounlock.md) | KWallet unlock through PAM on Plasma |
| [GPG agent](docs/gpg-agent.md) | `gpg-agent` startup and SSH support |
| [Polkit](docs/polkit-support.md) | agents, systemd's power defaults, and the rule older versions installed |

Maintainer docs:

| Guide | What it covers |
|---|---|
| [Development](docs/development.md) | project layout, lint and test commands, release steps |

## Development

```sh
bash lint.sh               # ShellCheck on every script
bash tests/run.sh          # behavior suite (--strict also fails on skipped checks)
bash tests/docker-arch.sh  # package lists and real PAM checks in an Arch container (needs Docker)
bash tests/qemu-arch.sh    # real TTY1 password logins in QEMU VMs (needs Docker and KVM; slow)
```

`lint.sh` and `tests/run.sh` must pass for every change; run the Docker and QEMU tests too before a release. [docs/development.md](docs/development.md) describes the QEMU test and the release steps.

## License

lightXDM is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version (GPL-3.0-or-later). See [LICENSE](LICENSE).
