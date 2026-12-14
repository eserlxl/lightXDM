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

You need Arch Linux (or a derivative) with systemd, and a user with working `sudo` (on Arch usually through the `wheel` group). Without options, the installer detects your desktop (or asks which one to install); for an interactive first-run walkthrough that checks readiness before asking for `sudo`, run `bash install.sh --guided` (or `lightxdm-install --guided`). The common options:

- `--guided` (optional `--dry-run`): run `--preflight` before `sudo`, interactively choose from detected desktops, discovered custom X11/Wayland `.desktop` sessions, or all 9 built-in desktops, choose keyring vs passwordless autologin, `--uwsm` for a custom Wayland session when uwsm is installed, and optional `--setup-shell` integration, preview the equivalent CLI command and `--dry-run` plan, and ask confirmation before applying changes
- `--de <id>`: configure this desktop (`plasma`, `gnome`, `budgie`, `xfce`, `lxqt`, `lxde`, `mate`, `cinnamon`, `i3`, or a custom id with `--no-packages`)
- `--status` (optional `--json`): inspect the current lightXDM configuration, login-shell hook state, dotfile state, PAM lines (including `stale-non-gnome` in `--json` when a current-user GNOME block remains on a non-GNOME desktop), disabled display managers, and TTY1 autologin state without sudo or changes (`--json` emits machine-readable JSON on stdout)
- `--list-sessions` (optional `--json`): scan installed X11 and Wayland freedesktop session entries across system `/usr/share` and user `~/.local/share` (`$XDG_DATA_HOME`) directories, check executable availability, and print ready `--init-template --from-session` and `--install-session` commands without sudo or changes (`--json` emits machine-readable JSON on stdout)
- `--preflight` (optional `--json`): check user/sudo, the home directory (an unset, missing or non-directory `$HOME`, or a symlinked one root alone does not control, is a blocker, as the installer refuses it), `pacman`/`systemctl` (plus a pacman lock or stale sync database), `getty@tty1.service`, enabled display managers, a systemd-homed account (warning for autologin), console keymap vs desktop layout, an ungenerated system locale, running kernel modules, NVIDIA modesetting for Wayland desktops, login shell (recommending `--setup-shell <zsh|fish>` alongside `--shell-snippet` when needed), existing setup, detected built-in desktops (with GNOME screen-lock notice), and ready custom sessions without sudo or changes, then print the next command (`--json` emits machine-readable JSON on stdout)
- `--doctor` (optional `--json`): verify the home directory (an unset, missing or non-directory `$HOME`, or a symlinked one root alone does not control, fails, as the installer refuses it), post-install session launchers, `~/.config/lightxdm` user templates (validating syntax/commands and warning when the launcher differs), Bash shell syntax (`~/.bash_profile` and GPG helpers), login-shell TTY1 hooks, PAM keyring/GNOME rules (warning if GNOME's block is for another user or left for the current user on a non-GNOME desktop as `stale-non-gnome`), the default keyring or wallet, `.pacnew` drift, paused-start log hints, console keymap vs desktop layout, an ungenerated system locale, running kernel modules, NVIDIA modesetting for Wayland, and systemd boot health without sudo or changes (`0` healthy, `1` issues found with recovery commands; `--json` emits machine-readable JSON on stdout)
- `--check-keyring <gnome|kwallet|auto>` (optional `--json`; `auto` picks the backend as `--setup-gpg auto` does and names it on stderr): report the existing keyring collection state from inside your desktop session without sudo or service activation (`0` unlocked, `1` locked, `2` unavailable; `--json` emits machine-readable JSON on stdout)
- `--verify-session` (optional `--json`): from inside your desktop session (without sudo), verify that the live logind session runs on `tty1`, that its session type (`wayland` or `x11`, or `WAYLAND_DISPLAY`/`DISPLAY` when logind reports a non-GNOME TTY1 session as `tty`) matches your saved template, that the auto-detected keyring collection is unlocked (skipped on `--no-keyring` installs or when PAM keyring unlock is not configured), that Polkit power-off authorization (`org.freedesktop.login1.power-off`) succeeds via `pkcheck` without a password, and that `gpg-agent`'s startup environment targets the session's `WAYLAND_DISPLAY` or `DISPLAY` when `SSH_AUTH_SOCK` points at `gpg-agent`'s SSH socket (using `--no-autostart`, skipped when `gpgconf`/`gpg-connect-agent` is missing, another SSH agent or none is active, no display is set, or `gpg-agent` is not running), and that `systemctl --user show-environment` has the session's `WAYLAND_DISPLAY` (taking precedence) or `DISPLAY` for portals and D-Bus-activated services (skipped when `systemctl` is missing, no display is set, or the user manager is unreachable; the fix is `dbus-update-activation-environment --systemd` from the compositor's startup), printing one `ok`/`fail`/`skip` line per check with a fix for each mismatch (`0` when nothing fails, `1` any mismatch; falls back to `loginctl show-session auto -p Id` when `XDG_SESSION_ID` is unset and skips logind and `pkcheck` checks with a note if neither resolves a session, and skips power-off if `pkcheck` is missing; `--json` emits machine-readable JSON on stdout)
- `--list-packages --de <id>`: print the packages it would install, change nothing
- `--dry-run --de <id>`: preview every change the install would make (dotfiles, packages, PAM, display managers), change nothing
- `--non-interactive --de <id>`: for unattended installs, fail instead of prompting for sudo
- `--no-packages`, `--no-keyring`: skip packages or PAM keyring setup
- `--no-keyring --autologin`: log in on TTY1 without a password, in the same run
- `--password-login`: remove lightXDM's TTY1 autologin override and check that TTY1 asks for a password before configuring PAM, in the same run (the guided setup passes it when you pick a password option)
- `--login-mode <password|autologin>` (optional `--dry-run`, `--non-interactive`, and with `password`: `--de <id>`, `--keyring <gnome|kwallet>`): switch an existing setup between password login with PAM keyring unlock and passwordless TTY1 autologin without touching dotfiles, packages, shell hooks, or display managers
- `--update`: apply a newer lightXDM to the last install with its saved choices, changing only what lightXDM installed and you left as it was (home files you edited stay, with the new template beside them as `*.lightxdm-new`; packages you removed stay removed and display managers you enabled again stay enabled; PAM lines you removed or commented out stay that way, also after a util-linux upgrade replaces the file without a `.pacnew`, as long as pacman's log reaches back to when lightXDM set them and the file is not touched after that upgrade; lines a `.pacnew` merge removed come back, so `uninstall.sh --keyring-only` is the way to drop them for good; autologin stays as it is)
- `--dotfile-updates <diff|accept|dismiss|interactive>` (optional `--dry-run`): inspect diffs (`diff`), safely adopt (`accept`, backing up edited dotfiles as `*.lightxdm-edited*`, setting each file's expected mode, and updating `installed-dotfiles`), interactively choose per file (`interactive`), or discard (`dismiss`) pending `*.lightxdm-new` files left by `--update` without sudo
- `--recover` (optional `--dry-run`, `--de <id>`, `--setup-shell <zsh|fish|auto>`): restore broken or paused home session dotfiles (`~/.bash_profile`, `~/.xinitrc` / `~/.wayland-session`, GPG helper) from validated templates without sudo or package/PAM/systemd changes, saving any edits as `*.lightxdm-edited*` and clearing `~/.config/lightxdm/no-autostart`
- `--fix` (optional `--dry-run`, `--non-interactive`, `--de <id>`): automatically diagnose and repair broken/paused home dotfiles, missing non-bash TTY1 shell hooks, missing/partial PAM keyring or GNOME session-type rules (and remove a `stale-non-gnome` current-user GNOME block left on a non-GNOME desktop), masked/disabled `getty@tty1.service`, and re-enabled display managers; preserves valid user-edited templates when only system state needs repair, uses `sudo` only when system changes or root PAM checks are required, and re-runs `--doctor` (`0` healthy, `1` remaining issues)
- `--setup-shell <zsh|fish|auto|remove>`: idempotently install, update, or remove the managed `# >>> lightXDM TTY1 auto-start >>>` block in `~/.zprofile` (`$ZDOTDIR/.zprofile` when inside `$HOME`) or `~/.config/fish/config.fish` (`$XDG_CONFIG_HOME/fish/config.fish` when inside `$HOME`), recording non-default paths in the user's lightXDM state file `installed-shell-hooks` (standalone with optional `--dry-run` without sudo; `zsh`/`fish`/`auto` may also combine with install or `--recover`; `remove` strips only lightXDM's fenced blocks across default, in-home `$ZDOTDIR`/`$XDG_CONFIG_HOME`, and recorded paths, drops those paths from the record, and leaves other lines and unmanaged triggers untouched). The [uninstall procedure](#uninstall) uses the target user's hook record.
- `--setup-gpg <gnome|kwallet|auto|remove>` (optional `--gpg-ssh`, `--dry-run`): configure or remove a fenced `# >>> lightXDM GPG setup >>>` block in `~/.gnupg/gpg-agent.conf` (`$GNUPGHOME/gpg-agent.conf` when inside `$HOME`) with `/usr/bin/pinentry-gnome3` or `/usr/bin/pinentry-qt` (plus `enable-ssh-support` with `--gpg-ssh`) and reload `gpg-agent` via `gpgconf --kill gpg-agent` without sudo (standalone, or combined with install); `gnome`, `kwallet` and `auto` leave `gpg-agent.conf` as it is, with no reload, when a `pinentry-program` line outside the block exists (`--gpg-ssh` then adds nothing)
- `--pam-only` (optional `--de <id>`): add only lightXDM's lines (for `--de <id>`, or the saved desktop) to `/etc/pam.d/login` (keyring unlock, and GNOME's session-type block), touching nothing else except recording that keyring in the saved choices when targeting the saved desktop
- `--init-template --de <id>`: create `~/.config/lightxdm/.xinitrc-<id>` (or `.wayland-session-<id>` for Plasma, GNOME, and Budgie) to edit first (no sudo)
- `--init-template --wayland --de sway`: create `~/.config/lightxdm/.wayland-session-sway` for a custom Wayland compositor; edit it, then install with `--no-packages --de sway`. `--wayland` requires `--init-template` or `--install-session` and a custom id; keep only one X11 or Wayland template per custom id.
- `--install-session <path>`: validate an installed X11/Wayland `.desktop` session entry, create `~/.config/lightxdm/` template if missing (preserving existing edits on rerun), and install with `--no-packages` in one command (auto-derives `--de <custom-id>` and infers Wayland under `wayland-sessions`; optional `--de <custom-id>`, `--wayland`, `--uwsm`, `--dry-run`, `--non-interactive`, `--keyring`, `--no-keyring`, `--autologin`, `--setup-shell`, `--setup-gpg`, `--gpg-ssh`)

`bash install.sh --help` lists every option. [docs/installation.md](docs/installation.md) explains each step and option in full.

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
