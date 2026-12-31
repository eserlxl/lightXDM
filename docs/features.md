# Features

## Purpose & Target Users

lightXDM starts a desktop at [TTY1 login](startx-autologin.md#how-it-works) on Arch Linux and compatible derivatives. [PAM](installation.md#keyring-unlock) can unlock your keyring with the login password.

It was written to replace the display manager, with less complexity and less memory use. The [article](article.md#motivation-and-design-philosophy) says how far it gets. It is meant for people who always start the same desktop on their own computer and want to be able to read what their login does.

## Why not SDDM/LightDM?

The README lists [what speaks for lightXDM](../README.md#why-lightxdm) and [when to keep your display manager](../README.md#when-to-keep-your-display-manager). TTY1 needs no graphical greeter. You can inspect the session commands in your home directory. The [VM comparison](measurements/README.md) measures memory and process counts before and after login. With Xfce on X11, lightXDM and Ly showed no clear difference in time and used about the same memory. SDDM used about 170 MiB more at the login prompt but showed the desktop 0.7 seconds sooner, mainly because its X server is already running. After login little of the memory difference was left.

You lose the session chooser and Switch User. [Other differences](installation.md#what-the-display-manager-did) include keyboard, language and power settings.

## Features

### Multi-Desktop Environment Support

The installer [detects desktops](installation.md#what-the-installer-does) or asks which to install, with ready sessions such as Sway in the list. Select one with `--de <id>`. Only the [machine login owner](installation.md#shared-login-settings) can install packages, set the login mode or configure PAM through lightXDM. Other accounts choose installed desktops. Automatic unlock requires a matching PAM backend.

Wayland runs `~/.wayland-session`. X11 uses `startx` and `~/.xinitrc`. **X11 setup [removes](installation.md#session-files-and-backups) `~/.wayland-session`.**

| Desktop and ID | Session | Last command | Keyring | Polkit agent |
|---|---|---|---|---|
| KDE Plasma (`plasma`) | Wayland | `exec /usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland` | KWallet | `polkit-kde-agent` |
| GNOME (`gnome`) | Wayland | `exec /usr/bin/gnome-session` | GNOME Keyring | GNOME Shell |
| Budgie (`budgie`) | Wayland | `exec /usr/bin/startbudgielabwc` | GNOME Keyring | `budgie-polkit-dialog` |
| XFCE (`xfce`) | X11 | `exec startxfce4` | GNOME Keyring | `polkit-gnome` |
| i3 (`i3`) | X11 | `exec i3` | GNOME Keyring | `polkit-gnome` via `~/.xinitrc` |
| LXDE (`lxde`) | X11 | `exec startlxde` | GNOME Keyring | `lxpolkit` from `lxsession` |
| MATE (`mate`) | X11 | `exec mate-session` | GNOME Keyring | `mate-polkit` |
| Cinnamon (`cinnamon`) | X11 | `exec cinnamon-session` | GNOME Keyring | Cinnamon |
| LXQt (`lxqt`) | X11 | `exec startlxqt` | GNOME Keyring | `lxqt-policykit` |
| [Custom](installation.md#custom-sessions) | X11 or Wayland | Your template's command | GNOME Keyring, KWallet or none | [`polkit-gnome` if installed on X11, your choice on Wayland](polkit-support.md#-manual-polkit-agent-startup) |

**[GNOME](installation.md#gnome-session-requirements) needs a TTY1 PAM block that serves only the machine login owner. GNOME cannot lock the screen without GDM.**

**light-locker locks only under LightDM.** [Choose another locker](installation.md#screen-locking-with-light-locker) and clear any XFCE lock command that still calls light-locker.

- **TTY1 update check.** After relevant package changes, [a pacman hook](installation.md#package-updates) warns the machine login owner about missing PAM includes or modules, an unusable login shell, or a desktop program that is missing or cannot open before the next login. For a program that cannot open it names the packages that do not fit together.

### Interactive Guided Setup

- **First-Run Wizard** ([`--guided`](cli-reference.md#install-a-desktop)) runs `--preflight` and shows the command and `--dry-run` preview before requesting `sudo`. Choices include `--uwsm`, `--setup-shell`, `--setup-gpg` and `--gpg-ssh` when available.

### Custom X11 & Wayland Sessions

[Custom installs](installation.md#custom-sessions), including [imports](cli-reference.md#custom-sessions-and-templates), skip package installation. Install the session programs, a [Polkit agent](polkit-support.md#-manual-polkit-agent-startup) and `gnome-keyring` or [`kwallet-pam` with session initialization](kwallet-autounlock.md) yourself. A custom session that starts Plasma defaults to KWallet. The others default to GNOME Keyring. Use `--no-keyring` to skip keyring setup.

### Display Manager Independence & Login Shells

The owner's install [disables selected display managers](installation.md#what-the-installer-does) and records them for uninstall. Ly can remain on other consoles. Setup stops if TTY1 cannot take over.

Bash reads `~/.bash_profile`. [zsh and fish](startx-autologin.md#zsh-and-fish-users) need separate start blocks. All four package commands support [completion](installation.md#install-from-the-aur).

### Safe Updates, Diagnostics & Recovery

The [package hook](installation.md#package-updates) renews older unedited bundled files. [Manual updates](cli-reference.md#update) offer new template text beside edited launchers and remember that text after dismissal. **[Reinstallation](installation.md#configuration-lifecycle) replaces launchers.** Unrecognized originals and distinct edits get backups. Recognized shipped copies can be removed without one.

- **One way back after a bad update.** [`--undo-update`](startx-autologin.md#take-the-packages-back) takes the packages of the repositories back to the versions of your last good login on TTY1, all in one pacman transaction or none.
- **A question instead of the same failure again.** When the desktop did not come up, the next login on TTY1 [says what is known](startx-autologin.md#when-the-desktop-did-not-come-up): programs that cannot open, an update that did not finish and the packages that changed since the last good login. Then you choose: start it, start it once with empty settings, take the packages back or open a shell. This needs the package.

By default, if the previous 30 seconds include three launches, the next login pauses startup and gives you a shell. See [Recovery](startx-autologin.md#recovery) for slow crashes and hangs. **With `return-to-shell`, a crash can expose an authenticated shell to anyone at the keyboard.**

### System Integration

- **Autologin supplies no password. A fingerprint can also leave the keyring locked.** [GNOME's PAM block](installation.md#gnome-session-requirements) applies even with `--no-keyring`.
- In preset-user and autologin modes, [`10-lightxdm-prompt.conf`](startx-autologin.md#immediate-tty1-prompt) switches `getty@tty1.service` to `Type=simple` so the prompt or desktop stands at once instead of waiting up to five seconds under `Type=idle`.
- In preset-user mode on an encrypted root disk, [`--disk-password on`](startx-autologin.md#one-password-for-the-disk-and-the-desktop) reuses the LUKS disk passphrase once at boot to log in and unlock your keyring when both passwords match, while still prompting after a logout and on other TTYs.
- From another login such as SSH, [`--start-locked`](startx-autologin.md#start-the-desktop-from-another-computer) starts Plasma on Wayland on TTY1 with KWallet unlocked and the screen locked, using temporary runtime files under `/run` without modifying `/etc`.
- [Polkit](polkit-support.md#-power-actions-use-systemds-defaults) uses system defaults for power actions and USB mounting.
- The [GPG helper](gpg-agent.md#how-it-works) selects `gpg-agent`'s SSH socket when `gpg-agent.conf` enables SSH support. Otherwise `gpg` starts the agent when it needs it. With the passphrase saved in the keyring, [your login password opens your keys too](gpg-agent.md#let-the-login-password-open-your-keys). [Pinentry setup](gpg-agent.md#automated-setup---setup-gpg) preserves existing `pinentry-program` settings outside its block by default.

### Feature Overview

| Task | Where to look |
|---|---|
| Choose a password login, preset user, one-password disk unlock, remote locked Plasma start or autologin | [Login modes](startx-autologin.md#keyring-unlock-trade-off), [disk password](startx-autologin.md#one-password-for-the-disk-and-the-desktop) and [remote start](startx-autologin.md#start-the-desktop-from-another-computer) |
| Set session variables with `environment.d` or change the startup command | [Session files and backups](installation.md#session-files-and-backups) |
| Check a machine before installation or a running session afterwards | [Setup checks](cli-reference.md#check-the-setup) |
| Review changed files before accepting an update | [Update and dotfile options](cli-reference.md#update) |
| Find a command or another guide | [Technical reference](README.md) |
