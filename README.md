# lightXDM

[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPL--3.0--or--later-blue.svg)](LICENSE)
[![Platform: Arch Linux](https://img.shields.io/badge/platform-Arch%20Linux-1793d1.svg)](https://archlinux.org)

<img src="docs/images/tty1-arch.png" width="560" alt="Arch Linux logo, account name, host name and password prompt on TTY1">

*With a [preset user](docs/startx-autologin.md#preset-user-type-only-your-password), TTY1 shows the Arch Linux logo or Tux and asks only for your password. You can [enlarge the console text](docs/startx-autologin.md#larger-text-on-the-console).*

lightXDM replaces the graphical display manager on Arch Linux with Bash scripts. At TTY1 login, PAM can unlock your keyring with your password. Your login shell starts the desktop.

Its goals are a simpler login and less memory use than with a display manager. With Xfce in a [virtual machine](docs/measurements/README.md), SDDM used 164 MiB more at the login prompt and 6 MiB more on the desktop, but showed the desktop half a second sooner. lightXDM suits a computer where one person always starts the same desktop. Keep your display manager if you switch users or choose a session at login.

- Detect or install a desktop.
- Preview the changes with `--guided --dry-run`.
- Import a custom X11 or Wayland session from a `.desktop` file.
- Choose password login, a preset user or autologin.
- By default, get a shell after [three launches in the previous 30 seconds](docs/startx-autologin.md#why-automatic-startup-pauses).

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

For **zsh or fish**, remove conflicting start commands first. The installer adds a start block to your login file. If that file or a parent directory is linked, [add the snippet manually](docs/startx-autologin.md#zsh-and-fish-users).

Restart and log in on TTY1. In a desktop terminal run `lightxdm-install --verify-session` or `bash install.sh --verify-session` in the folder of your Git clone. Look for `ok` on TTY, session type and any expected keyring unlock. `skip` means unverified.

**If no desktop starts**, log in on a free console (Ctrl+Alt+F2 or Ctrl+Alt+F3). Run `lightxdm-install --doctor` or return to your clone and run `bash install.sh --doctor` in that folder. See [Recovery](docs/startx-autologin.md#recovery).

## Install

**Requirements.** Use Arch Linux or a compatible derivative with systemd, pacman and Bash. On a clean machine the first account to set up lightXDM becomes the [machine login owner](docs/installation.md#shared-login-settings) and needs [`sudo`](docs/installation.md#dependencies). Only the owner sets login mode and PAM rules. Other accounts choose installed desktops without `sudo`. Unlock requires matching PAM rules.

**Guided setup.** `lightxdm-install --guided` or `bash install.sh --guided` [checks readiness and previews your choices](docs/cli-reference.md#install-a-desktop) before asking for `sudo`.

**Updates.** Move personal commands outside [zsh and fish markers](docs/startx-autologin.md#zsh-and-fish-users) **before updating or uninstalling**. Read release notes even if the [package hook](docs/installation.md#package-updates) is silent. Run `lightxdm-update` in accounts whose files it could not renew or whose homes were unavailable. The owner runs it for package or PAM changes. If the TTY1 login check warns after a package transaction, repair the named problem before logging out or restarting. In a clone run `git pull` then [`bash install.sh --update`](docs/cli-reference.md#update). The update lists changes or prints `Nothing changed.` before the doctor checks.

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

- **[Password login](docs/startx-autologin.md#keyring-unlock-trade-off)** is the default on first install. Enter your user name and password.
- **[Preset user](docs/startx-autologin.md#preset-user-type-only-your-password)** shows everyone your account name. Enter only your password.
- **[One password for the disk and the desktop](docs/startx-autologin.md#one-password-for-the-disk-and-the-desktop)** lets a LUKS disk passphrase open the preset user's desktop and keyring once at boot when both passwords match (`--disk-password on`).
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
