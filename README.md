# lightXDM

[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPL--3.0--or--later-blue.svg)](LICENSE)
[![Platform: Arch Linux](https://img.shields.io/badge/platform-Arch%20Linux-1793d1.svg)](https://archlinux.org)

<p align="center">
  <img src="docs/images/tty1-arch.png" width="560" alt="Arch Linux logo, account name, host name and password prompt on TTY1">
</p>

*After the first install TTY1 looks like this and asks [only for your password](docs/startx-autologin.md#preset-user-type-only-your-password). You can choose Tux or a user name prompt instead, and [enlarge the console text](docs/startx-autologin.md#larger-text-on-the-console).*

lightXDM replaces the graphical display manager on Arch Linux with Bash scripts. You type one password on the first console, TTY1. It opens your desktop, your keyring and, if you set it up, your GPG and SSH keys. On an encrypted disk that password can be the disk passphrase, so you type it once after you switch the computer on.

## Contents

- [Why lightXDM](#why-lightxdm)
- [When to keep your display manager](#when-to-keep-your-display-manager)
- [Quick start](#quick-start)
- [Install](#install)
- [Supported desktops](#supported-desktops)
- [Login modes](#login-modes)
- [Before you install](#before-you-install)
- [Uninstall](#uninstall)
- [Documentation](#documentation)
- [Development](#development)
- [License](#license)

## Why lightXDM

- **One password.** PAM hands it to KWallet or GNOME Keyring. With [`--disk-password on`](docs/startx-autologin.md#one-password-for-the-disk-and-the-desktop) the passphrase of an encrypted disk opens the desktop and the keyring too, without a permanent autologin: after a logout TTY1 asks again. With [`--setup-gpg`](docs/gpg-agent.md#let-the-login-password-open-your-keys) the keyring opens your signing keys.
- **An update that would lock you out is named before you restart.** After a package transaction a [pacman hook](docs/installation.md#package-updates) checks what the next login needs: the PAM modules, your login shell, and whether the main programs of your desktop are there and can open. When only a part of an update has arrived, the message names the packages that do not fit together. It speaks up only when that login is certain to fail.
- **A desktop that did not come up says why.** The next login on TTY1 [shows what is known](docs/startx-autologin.md#when-the-desktop-did-not-come-up) before it tries again: the program that cannot open and the packages that changed since your last good login. One key takes them back together, another starts the desktop once with empty settings.
- **You can start it from afar.** After a restart, [`--start-locked`](docs/startx-autologin.md#start-the-desktop-from-another-computer) in an SSH login starts Plasma with KWallet open and the screen locked.
- **The prompt does not wait.** With a [preset user](docs/startx-autologin.md#preset-user-type-only-your-password) it stands as soon as the screen is ready, also while a slow service is still starting. With autologin the desktop starts then.
- **Nothing waits in memory.** No program of lightXDM runs at the prompt. With Xfce in a [virtual machine](docs/measurements/README.md) SDDM used about 170 MiB more there and Ly about the same as lightXDM.
- **You can read it and repair it.** Your desktop starts from short shell files in your home. After [three launches in 30 seconds](docs/startx-autologin.md#why-automatic-startup-pauses) you get a shell instead of a loop, and `--doctor` names a problem with the command that repairs it.

## When to keep your display manager

- You switch between users or choose the session at login.
- You use GNOME: it cannot lock the screen without GDM.
- You need an on-screen keyboard or another aid at the login screen.
- You want Xfce on the screen as soon as possible: SDDM showed it 0.7 seconds sooner in the same measurement, because its X server is already running. On the desktop itself the memory use is about the same.

## Quick start

Read [Before you install](#before-you-install). Choose one method. Use your regular account.

**[AUR package](https://aur.archlinux.org/packages/lightxdm)**

```sh
yay -S lightxdm    # or use paru -S lightxdm
lightxdm-install
```

**Git clone**

```sh
git clone https://github.com/eserlxl/lightXDM.git
cd lightXDM
bash install.sh
```

The installer takes the desktop it finds or lets you choose one, then asks for your password. Add `--dry-run` to see first what it would do.

**The first install changes TTY1 for everyone who uses this computer.** It shows your account name there and asks only for your password. Other accounts log in on Ctrl+Alt+F2. Add `--password-login` to keep the user name prompt.

For **zsh or fish**, remove conflicting start commands first. The installer adds a start block to your login file. If that file or a parent directory is linked, [add the snippet manually](docs/startx-autologin.md#zsh-and-fish-users).

Restart and type your password on TTY1. In a desktop terminal run `lightxdm-install --verify-session` or `bash install.sh --verify-session` in the folder of your Git clone. Look for `ok` on TTY, session type and any expected keyring unlock. `skip` means unverified.

**If no desktop starts**, log in on a free console (Ctrl+Alt+F2 or Ctrl+Alt+F3). Run `lightxdm-install --doctor` or return to your clone and run `bash install.sh --doctor` in that folder. See [Recovery](docs/startx-autologin.md#recovery).

## Install

**Requirements.** Use Arch Linux or a compatible derivative with systemd, pacman and Bash. On a clean machine the first account to set up lightXDM becomes the [machine login owner](docs/installation.md#shared-login-settings) and needs [`sudo`](docs/installation.md#dependencies). Only the owner sets login mode and PAM rules. Other accounts choose installed desktops without `sudo`. Unlock requires matching PAM rules.

**Guided setup.** `lightxdm-install --guided` or `bash install.sh --guided` [checks readiness and previews your choices](docs/cli-reference.md#install-a-desktop) before asking for `sudo`.

**Updates.** Move personal commands outside [zsh and fish markers](docs/startx-autologin.md#zsh-and-fish-users) **before updating or uninstalling**. Read release notes even if the [package hook](docs/installation.md#package-updates) is silent. Run `lightxdm-update` in accounts whose files it could not renew or whose homes were unavailable. The owner runs it for package or PAM changes. If the TTY1 login check warns after a package transaction, repair the named problem before logging out or restarting. If the desktop no longer works after a package update, [`lightxdm-install --undo-update`](docs/startx-autologin.md#take-the-packages-back) takes the packages back to your last good login. In a clone run `git pull` then [`bash install.sh --update`](docs/cli-reference.md#update). The update lists changes or prints `Nothing changed.` before the doctor checks.

## Supported desktops

| Desktop | Starts with | Keyring |
|---|---|---|
| KDE Plasma | Wayland via `~/.wayland-session` | KWallet |
| GNOME **(no screen lock without GDM)** | Wayland via `~/.wayland-session` | GNOME Keyring |
| Budgie | Wayland via `~/.wayland-session` | GNOME Keyring |
| XFCE, i3, LXDE, MATE, Cinnamon, LXQt | `startx` via `~/.xinitrc` | GNOME Keyring |
| [Custom session](docs/installation.md#custom-sessions) | X11 or Wayland (install dependencies yourself) | GNOME Keyring by default (KWallet for a Plasma session), KWallet or none |

See [desktop IDs, startup commands and Polkit agents](docs/features.md#multi-desktop-environment-support).

## Login modes

A first install sets up a preset user. A later install asks on a terminal before it changes a TTY1 that asks for a user name. An update never changes the mode.

- **[Preset user](docs/startx-autologin.md#preset-user-type-only-your-password)** shows everyone your account name under a picture. Enter only your password.
- **[Password login](docs/startx-autologin.md#keyring-unlock-trade-off)** asks for your user name and password (`--password-login`).
- **[One password for the disk and the desktop](docs/startx-autologin.md#one-password-for-the-disk-and-the-desktop)** lets a LUKS disk passphrase open the preset user's desktop and keyring once at boot when both passwords match (`--disk-password on`).
- **[Start the desktop from another computer](docs/startx-autologin.md#start-the-desktop-from-another-computer)** starts Plasma on Wayland on TTY1 over SSH with KWallet unlocked and the screen locked (`--start-locked`).
- **[Autologin](docs/startx-autologin.md#keyring-unlock-trade-off)** gives anyone at the keyboard access. PAM gets no password to unlock your keyring or encrypted `systemd-homed` home.

## Before you install

- **You will type your password at a text prompt.** Press Ctrl+Alt+F3 and [try it](docs/installation.md#try-a-text-login-first) before you install. The prompt uses the keymap of the console. It has no on-screen keyboard and no speech of its own.
- **GNOME cannot lock the screen without GDM.** On X11, [light-locker works only under LightDM](docs/installation.md#screen-locking-with-light-locker), so choose another locker and test it.
- **Installation replaces `~/.bash_profile` and the launcher.** [Unrecognized originals and distinct later edits](docs/installation.md#configuration-lifecycle) get separate backups. X11 setup removes `~/.wayland-session`.
- `~/.bash_profile` takes precedence over `~/.profile` and `~/.bash_login`. TTY1 starts the desktop before `~/.bashrc`. Put settings in a [session template](docs/installation.md#session-files-and-backups).
- Unless given `--no-keyring`, the owner's install backs up `/etc/pam.d/login` before adding [keyring rules](docs/installation.md#keyring-unlock). **Check local rules before accepting [`login.pacnew`](docs/installation.md#updating-the-pam-login-file).**
- [GNOME](docs/installation.md#gnome-session-requirements) needs a separate PAM block even with `--no-keyring`. It serves only the machine login owner on TTY1.
- [zsh and fish](docs/startx-autologin.md#zsh-and-fish-users) ignore `~/.bash_profile`. The installer adds a start block to their login file unless you pass `--setup-shell none` with `--de <id>`. **Read its warning if it cannot.**
- A fingerprint or security key can [bypass the password](docs/installation.md#keyring-unlock), leaving the keyring locked.
- The owner's install [disables selected display managers](docs/installation.md#what-the-installer-does) for the next boot. Ly can remain on TTY2. Logging out can return you to the running display manager.
- **Never run `lightxdm-install` or `install.sh` as root or with `sudo`** except for [`--set-owner <user>`](docs/cli-reference.md#root-and-user-rules). Setup requests `sudo` and can ask again.
- On older setups without an owner, [update in a terminal](docs/installation.md#upgrading-an-existing-installation) as the original account. Shared changes and rollback may require assigning an owner.
- lightXDM adds no Polkit rule. Check for [older broad permissions](docs/polkit-support.md#the-rule-older-versions-installed).
- Each desktop install copies a [GPG helper and autostart entry](docs/gpg-agent.md#how-it-works). With `enable-ssh-support` in `gpg-agent.conf` they select the agent's SSH socket and tell it the display. Otherwise they leave the agent alone.
- **Removing the package alone leaves the setup in place.** [Uninstall](#uninstall) keeps installed packages, custom templates and GPG settings.

## Uninstall

To remove the optional [GPG block](docs/gpg-agent.md#automated-setup---setup-gpg), first run `lightxdm-install --setup-gpg remove` or `bash install.sh --setup-gpg remove` per account without `sudo`.

**[Uninstall](docs/installation.md#uninstall) in every configured account before `sudo pacman -R lightxdm`.** Preview with `--dry-run`.

- All accounts except the owner's run `lightxdm-uninstall` or `bash uninstall.sh` in the clone without `sudo`.
- The machine login owner runs the same command in a terminal and types the `sudo` password. It also restores shared settings.

## Documentation

Read the [technical reference](docs/README.md) or the [architecture article](docs/article.md).

| User guide | What it covers |
|---|---|
| [Installation](docs/installation.md) | Packages, setup, backups, updates and uninstall |
| [CLI reference](docs/cli-reference.md) | Options, output and exit codes |
| [Features](docs/features.md) | Desktop commands, keyrings and Polkit agents |
| [TTY1 and autologin](docs/startx-autologin.md) | Login modes, shells, logs and recovery |
| [KWallet](docs/kwallet-autounlock.md) | Unlock on Plasma and custom desktops |
| [GPG agent](docs/gpg-agent.md) | Passphrase prompts, SSH and keys that open with your login |
| [Polkit](docs/polkit-support.md) | Authentication dialogs and power actions |

| Maintainer document | What it covers |
|---|---|
| [Development](docs/development.md) | Project layout, tests and releases |
| [VM comparison](docs/measurements/README.md) | Memory, process counts and time to a visible desktop beside TTY1, Ly and SDDM |

## Development

Run `bash lint.sh` in the [memory-capped scope](docs/development.md#development) and `bash tests/run.sh --strict` for every change. **Never run two copies of `lint.sh` at once.** Before tagging follow the [release checklist](docs/development.md#release), including `bash tests/docker-arch.sh --strict` and `bash tests/qemu-arch.sh --strict` with the required scenarios.

## License

You can redistribute and modify lightXDM under the [GNU General Public License, version 3 or later](LICENSE) (GPL-3.0-or-later).
