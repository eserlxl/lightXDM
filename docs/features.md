# Features

Why lightXDM exists and what it sets up for each desktop.

## Purpose & Target Users
- **Minimal RAM/boot time**: No display manager, no bloat, just your DE.
- **Session auto-start, with Keyring auto-unlock or optional Autologin**: Choose between password login on TTY1 with automatic keyring unlock via PAM (default) or passwordless TTY1 autologin via `enable-autologin.sh` across KDE Plasma, GNOME, and Budgie (Wayland), plus XFCE, LXQt, LXDE, MATE, Cinnamon, and i3 (X11).
- **Full Polkit & PAM integration**: the right polkit agent for each desktop, `udisks2` defaults for USB mounting, systemd's defaults for passwordless power actions, and PAM keyring unlock.
- **Systemd compatible**: Works on Arch Linux and derivatives.

**Target users:**
- Minimalists
- Arch Linux users
- Display manager haters
- Tinkerers who want full control

## Why not SDDM/LightDM?
- No extra daemons or RAM usage
- Faster boot (no DM startup delay)
- Simpler troubleshooting (session config in dotfiles; system changes include `/etc/pam.d/login`, GNOME's `/etc/lightxdm/gnome-session-type.conf`, and systemd units)
- No graphical login: boots to TTY1, and your DE auto-starts after login—no need to run `startx` manually

## Features

lightXDM supports built-in and custom X11/Wayland desktop sessions, non-bash login shells, safe package updates, and built-in recovery diagnostics:

### Multi-Desktop Environment Support
- **Automatic Detection:** The installer detects if Plasma, GNOME, Budgie, XFCE, LXQt, LXDE, MATE, Cinnamon, or i3 is already installed.
- **User Choice:** If no DE is found, the installer prompts you to select and install one of Plasma, GNOME, Budgie, XFCE, LXQt, LXDE, MATE, Cinnamon, or i3.
- **Minimal Install:** Only the essential packages for your chosen DE are installed, including the polkit agent each desktop needs: polkit-kde-agent for Plasma, lxqt-policykit for LXQt, polkit-gnome for XFCE and i3 (their templates start it); GNOME Shell and Cinnamon have one built in, and Budgie (budgie-polkit-dialog), LXDE (lxpolkit) and MATE (mate-polkit) start their own, keeping the system lightweight.
- **Dotfiles:** `.bash_profile` and the session template for your DE (`~/.xinitrc` for X11, or `~/.wayland-session` for Plasma, GNOME, and Budgie) are copied for session start on TTY1. Installing an X11 desktop moves any `~/.wayland-session` aside and removes it so `startx` can run; see [session files and backups](installation.md#session-files-and-backups).
- **Wayland packages:** Plasma, GNOME, and Budgie do not install `xorg-server` or `xorg-xinit`.

### Interactive Guided Setup
- **First-Run Wizard (`--guided [--dry-run]`):** Runs `--preflight` before asking for `sudo`, lets you pick from detected built-in desktops, ready custom X11/Wayland `.desktop` sessions, or all 9 built-in desktops (re-confirming GNOME's screen-lock limitation), chooses password+keyring (including GNOME Keyring or KWallet for custom sessions) vs `--no-keyring` vs `--no-keyring --autologin`, offers `--uwsm` for a custom Wayland session when uwsm is installed, offers missing zsh/fish `--setup-shell` integration, prints the exact reproducible non-guided CLI command plus live `--dry-run` preview, and waits for explicit confirmation before modifying anything.

### Custom X11 & Wayland Sessions
- **Session Discovery:** `--list-sessions [--json]` inspects installed X11 and Wayland `.desktop` session entries across system (`/usr/share`) and user (`~/.local/share` / `$XDG_DATA_HOME`) directories safely on the host, reporting validation details alongside ready `init:` (`--init-template`) and `install:` (`--install-session` / built-in `--de`) commands.
- **Editable Templates:** `--init-template [--wayland] [--uwsm] [--from-session <path>] [--de <custom-id>]` creates `~/.config/lightxdm/.xinitrc-<id>` (or `.wayland-session-<id>` when `--wayland` is passed or `--from-session` names a `wayland-sessions/` entry; `--from-session` derives `<custom-id>` from the `.desktop` filename unless `--de` is given) for manual customization before installing with `--no-packages --de <custom-id>`.
- **One-Command Session Provisioning:** `--install-session <path>` validates `TryExec`/`Exec` before privilege checks or home writes, infers Wayland mode when `--wayland` is set or `<path>` resides under `wayland-sessions/`, derives `--de <custom-id>` from the `.desktop` filename unless overridden, creates missing custom templates (preserving existing user templates on rerun), and installs with `--no-packages`.
- **Keyring Selection:** Custom sessions default to GNOME Keyring (`--keyring gnome`), or use `--keyring kwallet` or `--no-keyring`.

### Display Manager Independence & Login Shells
- **No Display Manager Needed:** The script disables enabled display managers (SDDM, LightDM, GDM, LXDM, `ly@tty1`, and whatever unit `display-manager.service` points to) to ensure a pure TTY workflow (`startx`, or a Wayland session for Plasma, GNOME, and Budgie); `ly` on other TTYs is left alone unless `display-manager.service` points to it. `lightxdm-update` never disables one you enabled again; it names it and the command that disables it. A `display-manager.service` that systemd starts at boot without an enabled display manager behind it (a non-empty unit file of its own, or a link to a file outside systemd's unit directories or to a unit inside them that is not masked, a mask for this boot only counting as unmasked) stops the install and `--fix` before they change anything; both print a remedy: the command that moves it aside or, for a stock display manager masked for this boot only, the one that unmasks it.
- **GNOME limitation:** GNOME cannot lock the screen without GDM. See [GNOME session requirements](installation.md#gnome-session-requirements) before choosing it.
- **Auto-Start on TTY1:** After login on TTY1, your desktop environment starts automatically—no need to run `startx` manually. Optional passwordless autologin is available via `enable-autologin.sh` (with `--status [--json]` for human or machine-readable status inspection, and the trade-off that the keyring cannot unlock automatically unless its password is empty), and `install.sh --login-mode <password|autologin>` switches an existing setup between password+PAM keyring unlock and autologin in one command without touching dotfiles, packages, or display managers.
- **Bash, Zsh, and Fish Hooks:** Bash works directly via `~/.bash_profile`. For `zsh` or `fish`, `--setup-shell <zsh|fish|auto|remove>` idempotently writes a managed `# >>> lightXDM TTY1 auto-start >>>` block in `~/.zprofile` (or `$ZDOTDIR/.zprofile` inside `$HOME`) or `~/.config/fish/config.fish` (or `$XDG_CONFIG_HOME/fish/config.fish` inside `$HOME`), recording non-default paths in `installed-shell-hooks` so `uninstall.sh` cleanly removes the block (it reads that record only from `~/.local/state/lightxdm`, so with a custom `XDG_STATE_HOME` run `--setup-shell remove` before uninstalling), while `remove` (standalone with optional `--dry-run`) strips only that fenced block across default, in-home, and recorded paths (deleting files that held nothing else and updating `installed-shell-hooks`); `--shell-snippet <zsh|fish>` prints the snippet for manual setup.

### Safe Updates, Diagnostics & Recovery
- **Safe Updates (`--update` / `lightxdm-update` and `--dotfile-updates`):** Re-applies newer lightXDM versions using your saved `install-choices` and `/etc/lightxdm/pam-keyring`. Home files you edited stay intact with updated templates written beside them as `*.lightxdm-new` (inspect, adopt with backup/permission/hash preservation, dismiss, or step through them interactively with `--dotfile-updates <diff|accept|dismiss|interactive>`), outdated managed `zsh`/`fish` TTY1 shell-hook blocks are refreshed in place (including custom paths in `installed-shell-hooks`) while unmanaged shell configs stay untouched, removed packages and re-enabled display managers stay as you left them (with commands printed if you want to re-sync), and PAM lines dropped by an `/etc/pam.d/login.pacnew` merge are restored without overriding edits you made in `/etc/pam.d/login`.
- **Read-Only Checks (`--preflight [--json]`, `--status [--json]`, `--doctor [--json]`, `--list-sessions [--json]`, `--check-keyring <gnome|kwallet|auto> [--json]`, `--verify-session [--json]`):** Inspect host readiness (user/sudo, the home directory (an unset, missing or non-directory `$HOME`, or a symlinked one root alone does not control, is a `--preflight` blocker and a `--doctor` failure, as the installer refuses it), `getty@tty1.service`, display managers, pacman lock and sync database age, console keymap vs desktop layout, system locale, running kernel modules, NVIDIA modesetting for Wayland, systemd-homed accounts, the default keyring or wallet (`--doctor`), login shell/`--setup-shell` hook advice, existing setup, detected built-in desktops with GNOME screen-lock notes, and ready custom `.desktop` sessions), current installation state, active launcher, template and `~/.config/lightxdm` user-template syntax and commands (warning when a user template differs from the active launcher, or suggesting `.broken` fallback for broken built-in user templates), Bash syntax of `~/.bash_profile` and GPG helpers, shell hooks, managed `--setup-gpg` pinentry/SSH state, `no-autostart` (with paused-start log hints), `startx-attempts`, `*.lightxdm-new` files, PAM keyring/GNOME rules (with `--doctor` warning if GNOME's block targets another user or remains for the current user on a non-GNOME desktop, and `--status` reporting `stale-non-gnome` in `--json`) and `.so` modules, `getty@tty1.service`, re-enabled display managers, TTY1 autologin conflicts, console keymap vs desktop layout, installed X11/Wayland session entries, active desktop keyring unlock state, and live desktop session health (TTY1, session type, keyring unlock with `--no-keyring`/unconfigured-PAM skips, and `pkcheck` power-off authorization) without `sudo` (each supports `--json` for structured stdout output, alongside `uninstall.sh --dry-run [--json]` for rollback previews).
- **Automated Recovery (`--recover` and `--fix`):** `--recover` restores broken or paused home dotfiles without `sudo` (backing up edits to `*.lightxdm-edited*` and clearing `no-autostart`/`startx-attempts`) without touching packages, PAM, or systemd; `--fix` repairs broken home dotfiles, missing managed shell hooks, PAM rules (including removing a `stale-non-gnome` current-user GNOME block left on a non-GNOME desktop), `getty@tty1.service`, and re-enabled display managers (preserving valid user templates and calling `sudo` only when system state requires inspection or repair) before re-running `--doctor`.
- **Crash-Loop Pause & Session Journal:** If TTY1 desktop launch occurs three times within 30 seconds, `.bash_profile` (and the `zsh`/`fish` TTY1 snippets installed by `--setup-shell` / `--shell-snippet`) pauses auto-start via `~/.config/lightxdm/no-autostart` and opens an interactive shell; creating `~/.config/lightxdm/session-journal` sends launcher stdout/stderr to the systemd journal (`journalctl -b -t lightxdm`). See [startx-autologin.md](startx-autologin.md#recovery).

### System Integration
- **Polkit & PAM:** Power actions use systemd's own Polkit defaults (lightXDM installs no rule) and USB mounting uses `udisks2` defaults; the installer appends PAM lines to `/etc/pam.d/login` (with a one-time backup `/etc/pam.d/login.lightxdm.bak`; `uninstall.sh` removes only the lines lightXDM added and keeps the backup for review if you changed anything else, and `--dry-run [--json]` previews every rollback action without root) for keyring auto-unlock (`pam_kwallet5.so` on Plasma and `--keyring kwallet` custom sessions, `pam_gnome_keyring.so` elsewhere).
- **GNOME session type:** A separate PAM block in `/etc/pam.d/login` reads `/etc/lightxdm/gnome-session-type.conf` to register a Wayland login only for the installing user on TTY1, including with `--no-keyring`. Installing another desktop or uninstalling removes it and the config; `--keyring-only` keeps them. See [the block and its purpose](installation.md#gnome-session-requirements).
- **GPG Agent Integration**: Starts `gpg-agent` at session startup, points `SSH_AUTH_SOCK` at it when `enable-ssh-support` is set in `~/.gnupg/gpg-agent.conf`, and refreshes its startup tty; `install.sh --setup-gpg <gnome|kwallet|auto|remove> [--gpg-ssh] [--dry-run]` automates fenced keyring-backed `pinentry-program` and optional SSH-agent configuration plus `gpgconf --kill gpg-agent` reloads; `gnome`, `kwallet` and `auto` leave `gpg-agent.conf` as it is, with no reload, when a `pinentry-program` line outside the block exists (`--gpg-ssh` then adds nothing; see [gpg-agent.md](gpg-agent.md)).
- **Documentation:** See [installation.md](installation.md) for full CLI and option details, [startx-autologin.md](startx-autologin.md) for TTY1 auto-start, autologin, `zsh`/`fish`, and recovery, [kwallet-autounlock.md](kwallet-autounlock.md) for KWallet unlock, [polkit-support.md](polkit-support.md) for Polkit integration, [gpg-agent.md](gpg-agent.md) for GPG/SSH setup, and [development.md](development.md) for tests and packaging.

### Feature Overview

| Feature                        | Status                                      |
|--------------------------------|-----------------------------------------------------------|
| Plasma support                 | auto-detect/install, Wayland via `~/.wayland-session`, KWallet, polkit-kde-agent, dotfiles |
| GNOME support                  | auto-detect/install, Wayland via `~/.wayland-session`, GNOME Keyring, TTY1 session-type PAM block; no screen lock without GDM |
| Budgie support                 | auto-detect/install, Wayland via `~/.wayland-session`, GNOME Keyring, dotfiles |
| XFCE support                   | auto-detect/install, GNOME Keyring, polkit-gnome (started by `.xinitrc`), dotfiles |
| LXQt support                   | auto-detect/install, GNOME Keyring, lxqt-policykit, dotfiles   |
| LXDE support                   | auto-detect/install, GNOME Keyring, lxpolkit (lxsession), dotfiles |
| MATE support                   | auto-detect/install, GNOME Keyring, mate-polkit, dotfiles |
| Cinnamon support               | auto-detect/install, GNOME Keyring, built-in polkit agent, dotfiles |
| i3 support                     | auto-detect/install, GNOME Keyring, polkit-gnome (started by `.xinitrc`), dotfiles |
| Custom X11 & Wayland sessions  | `--list-sessions [--json]`, `--init-template [--wayland [--uwsm]] [--from-session]`, `--install-session <path>`, `--keyring <gnome|kwallet>` |
| No DE installed                | Prompts user, installs selected DE                                |
| Display manager free           | disables SDDM, LightDM, GDM, LXDM, ly@tty1 and the display-manager.service unit; a display-manager.service that systemd starts at boot without an enabled display manager behind it (a non-empty unit file of its own, or a link to a file outside systemd's unit directories or to an unmasked unit inside them, a mask for this boot only counting as unmasked) stops the install and `--fix`, which print a remedy (moving it aside, or unmasking a stock display manager masked for this boot only) |
| Auto-start & optional autologin| TTY1 auto-start via `.bash_profile` (`~/.xinitrc` or `~/.wayland-session`), optional `zsh`/`fish` hooks (`--setup-shell`, `--shell-snippet`), optional autologin via `enable-autologin.sh` (`--status [--json]`) |
| Safe updates                   | `--update` (`lightxdm-update`) keeps edited dotfiles (`*.lightxdm-new`), preserves user package/DM/PAM choices, restores `.pacnew`-dropped PAM lines |
| Diagnostics & recovery         | `--preflight [--json]`, `--status [--json]`, `--doctor [--json]`, `--recover`, `--fix`, automatic crash-loop pause (`no-autostart`), `session-journal` |
| Polkit integration             | systemd's defaults for power actions, `udisks2` defaults for USB, correct agent for each DE |
| PAM integration                | appends `pam_kwallet5.so` (Plasma) or `pam_gnome_keyring.so` to `/etc/pam.d/login` with one-time backup; custom sessions choose with `--keyring gnome` (default) or `--keyring kwallet` |
| GPG Agent Integration          | starts `gpg-agent`, sets `SSH_AUTH_SOCK` when `enable-ssh-support` is set, refreshes tty via `~/.gpg-agent-*`, and automates pinentry/SSH config via `--setup-gpg` |
| Documentation                  | `README.md`, [installation.md](installation.md), [startx-autologin.md](startx-autologin.md), [kwallet-autounlock.md](kwallet-autounlock.md), [polkit-support.md](polkit-support.md), [gpg-agent.md](gpg-agent.md), [development.md](development.md) |

---
See `docs/` for technical details and customization tips.
