# lightXDM

[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPL--3.0--or--later-blue.svg)](LICENSE)
[![Platform: Arch Linux](https://img.shields.io/badge/platform-Arch%20Linux-1793d1.svg)](https://archlinux.org)

<img src="docs/images/tty1-arch.png" width="560" alt="TTY1 with the Arch Linux logo, the account and host name, and a password prompt in the middle of the screen">

*Optional: TTY1 shows this picture, sized for your screen, and asks only for your password (`bash install.sh --login-mode preset-user`; add `--picture tux` for Tux instead). If the text is too small, [choose a larger console font](docs/startx-autologin.md#larger-text-on-the-console).*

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
lightxdm-install   # same options as install.sh
```

A later package update renews the login files that nobody edited. Its last line names `lightxdm-update` when something is left for you.

The install asks for your sudo password up front (again only if the package download outlasts sudo's timeout).

If your login shell is zsh or fish, also run `bash install.sh --setup-shell auto` (or `lightxdm-install --setup-shell auto`). Without it, the login on TTY1 ends at a shell prompt.

Reboot (log out only works when no display manager was running), log in on TTY1, and your desktop starts automatically. In the desktop, check the new login: run `bash install.sh --verify-session` in the folder of your Git clone, or `lightxdm-install --verify-session` in any folder. If no desktop starts, log in on another console (Ctrl+Alt+F2), run `bash install.sh --doctor` in that folder (or `lightxdm-install --doctor` in any), and see [Recovery](docs/startx-autologin.md#recovery).

## Install

> **Upgrading an existing installation**
>
> A package update renews the login files that nobody edited, and its last line tells you when more is needed. Then run `lightxdm-update` from the account that set up lightXDM (in a git clone, every time: `git pull`, then `bash install.sh --update`). An older installation has no record of that account (`/etc/lightxdm/owner-uid`), so the update asks whether it is yours.
> Until an owner is recorded, `lightxdm-update` refreshes only home files and leaves PAM unchanged. See the [upgrade instructions](docs/installation.md#upgrading-an-existing-installation).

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
2. **Preset user:** `bash install.sh --login-mode preset-user` on an existing install shows Tux or the Arch Linux logo on TTY1 and asks only for your password, not for your user name; the keyring still unlocks. `--guided` offers it for a new install. `bash install.sh --login-mode password` switches back. See [Preset user](docs/startx-autologin.md#preset-user-type-only-your-password).
3. **Autologin:** `sudo bash enable-autologin.sh YOURUSER` (or `bash install.sh --no-keyring --autologin`, or `bash install.sh --login-mode autologin` on an existing install; `bash install.sh --login-mode password` switches back) logs you in without a password, so the keyring cannot unlock automatically (`bash enable-autologin.sh --status` or `--status --json` inspects saved autologin state without sudo). With the AUR package, `lightxdm-autologin` takes the same arguments as `enable-autologin.sh`: `sudo lightxdm-autologin YOURUSER`, `sudo lightxdm-autologin --disable`, and `lightxdm-autologin --status [--json]`. See [docs/startx-autologin.md](docs/startx-autologin.md).

## Before you install

**GNOME cannot lock the screen without GDM.** It shows “Screen Lock disabled — Screen Locking requires the GNOME display manager”. lightXDM disables GDM along with other display managers. **light-locker likewise locks only under LightDM**, which the TTY1 login replaces: on an X11 desktop lock with `xfce4-screensaver` (XFCE; also clear a `LockCommand` that runs light-locker), `mate-screensaver` (MATE) or `xscreensaver` instead, while Cinnamon's own `cinnamon-screensaver` already works; see [Screen locking with light-locker](docs/installation.md#screen-locking-with-light-locker).

> **Important:**
> - **Do NOT run `install.sh` (`lightxdm-install`) as root or with `sudo`, except for `--set-owner <user>`.** Run normal installs and updates as your regular user; the script will use `sudo` internally when needed.
> - Your user **must have working `sudo`** (on Arch usually through the `wheel` group). If `sudo -v` fails, the error messages explain how to add your user to the `wheel` group and enable its rule in `/etc/sudoers`.
> - Only `--set-owner <user>` requires root (`sudo`); if you run `sudo bash install.sh` or run as root for other actions, the script will exit with an error. See [root and user rules](docs/cli-reference.md#root-and-user-rules).

What the installer changes outside your home, so nothing comes as a surprise:

- It **disables enabled display managers** (SDDM, LightDM, GDM, LXDM, `ly@tty1`, and whatever `display-manager.service` points to), so the next boot ends at a TTY1 login. `uninstall.sh` re-enables them. See [What the installer does](docs/installation.md#what-the-installer-does) for linked-unit and `display-manager.service` handover details.
- It **appends keyring lines to `/etc/pam.d/login`** (backup at `/etc/pam.d/login.lightxdm.bak`) unless you pass `--no-keyring`. If a util-linux update leaves `/etc/pam.d/login.pacnew` and `/etc/pam.d/login` has no edits outside lightXDM's lines, the machine login owner can preview and take it over with `lightxdm-install --pam-only --take-pacnew --dry-run` and `lightxdm-install --pam-only --take-pacnew` (`bash install.sh --pam-only --take-pacnew` from a git clone; keyring unlock stays off when it was switched off); otherwise merge it by hand (for example with `pacdiff`) and run the `--pam-only` command that the preview names as the machine login owner afterwards to restore your configured PAM settings (the AUR package's pacman hook reminds you).
- For **GNOME only**, it inserts a PAM block before the first session line in `/etc/pam.d/login`, using `/etc/lightxdm/gnome-session-type.conf` to register a Wayland session **only for the machine login owner on TTY1**, including with `--no-keyring` (if an update leaves `/etc/pam.d/login.pacnew`, the takeover and the `--pam-only` command from the bullet above bring the block back too; the package's pacman hook reminds you). Installing another desktop or running `uninstall.sh` removes the block and config; `uninstall.sh --keyring-only` keeps them. See [why GNOME needs this](docs/installation.md#gnome-session-requirements).
- It installs no Polkit rule: systemd already allows power-off, reboot, suspend and hibernate in an active local session. Older versions installed `/etc/polkit-1/rules.d/49-nopasswd.rules`; `uninstall.sh` still removes it (or restores the rule it replaced), and `--no-polkit-rule` is accepted but no longer needed.

In your home it replaces `~/.bash_profile` and `~/.xinitrc` (or `~/.wayland-session` for Wayland sessions), keeping your copies as `*.lightxdm.bak`. A later `lightxdm-install` replaces them again and keeps your edits only as `*.lightxdm-edited` copies, while `lightxdm-update` leaves a file you edited alone and puts the new template beside it as `*.lightxdm-new`. Put shell settings in `~/.bashrc` (terminals and other logins read it, but on TTY1 the desktop starts before it, and bash stops reading `~/.profile` and `~/.bash_login` once `~/.bash_profile` exists) and session changes, including environment variables the desktop needs, in a template under `~/.config/lightxdm/` (`install.sh --init-template --de <id>`; X11 templates also source `~/.xprofile`). An executable `~/.wayland-session` takes precedence over `startx`; installing an X11 desktop moves it aside and removes it, and uninstall restores it. See [session backups](docs/installation.md#session-files-and-backups). If your desktop keeps crashing, TTY1 auto-start pauses itself; see [Recovery](docs/startx-autologin.md#recovery).

## Uninstall

**With the AUR package, run `sudo lightxdm-uninstall` first and `sudo pacman -R lightxdm` after it: removing the package alone leaves the setup in place.**

On an older installation without an owner record, `sudo lightxdm-uninstall` stops before changing anything and asks you to [set the login owner with `--set-owner`](docs/installation.md#upgrading-an-existing-installation).

Run `sudo bash uninstall.sh` (`sudo lightxdm-uninstall` with the package) from your user account to restore backups and remove lightXDM configuration (pass `--dry-run` first to preview what would change without modifying anything, or `--dry-run --json` for machine-readable JSON on stdout). Packages the installer installed are not removed. Neither is a `--setup-gpg` block in `gpg-agent.conf`: drop it first with `bash install.sh --setup-gpg remove` (`lightxdm-install --setup-gpg remove` with the package), without sudo.

Display managers disabled by the installer are re-enabled for the next boot. Other display managers are left unchanged. See [Uninstall in the installation guide](docs/installation.md#uninstall) for state-home rules, display-manager re-enable ordering, moved `display-manager.service` recovery, and `DM_STATE_FILE`.

To keep everything else and remove only the keyring lines lightXDM added to `/etc/pam.d/login` (for example to switch to autologin), run `sudo bash uninstall.sh --keyring-only` (`--dry-run` and `--dry-run --json` work with it too).

## Documentation

User guides:

| Guide | What it covers |
|---|---|
| [Installation](docs/installation.md) | the AUR package, every installer step, login modes, uninstall details |
| [CLI reference](docs/cli-reference.md) | every `install.sh` and `lightxdm-install` option in full |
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
bash tests/docker-arch.sh  # package lists, real PAM logins, --take-pacnew and a second user in an Arch container (needs Docker)
bash tests/qemu-arch.sh    # real TTY1 password logins in QEMU VMs (needs Docker and KVM; slow)
```

`bash lint.sh` and `bash tests/run.sh --strict` must pass for every change. There is no hosted CI, so these local runs are the only gate; `lint.sh` is memory-heavy, so never run two at once. Run the Docker and QEMU tests too before a release. [docs/development.md](docs/development.md) describes the QEMU test and the release steps.

## License

lightXDM is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version (GPL-3.0-or-later). See [LICENSE](LICENSE).
