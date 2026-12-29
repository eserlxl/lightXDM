# Installation

What `install.sh` does, the three login modes, and uninstalling. [cli-reference.md](cli-reference.md) describes every option.

## Install from the AUR

```sh
yay -S lightxdm    # or: paru -S lightxdm
lightxdm-install   # as your regular user, not root
```

If your login shell is zsh or fish, run `lightxdm-install --setup-shell auto` before your next TTY1 login.

The [`lightxdm`](https://aur.archlinux.org/packages/lightxdm) package installs only the tool: the scripts and templates in `/usr/share/lightxdm`, the README and the license in `/usr/share/doc/lightxdm` and these guides in `/usr/share/doc/lightxdm/docs`, tab completion scripts for bash (`/usr/share/bash-completion/completions`), zsh (`/usr/share/zsh/site-functions/_lightxdm`), and fish (`/usr/share/fish/vendor_completions.d`), and four commands. Installing it sets nothing up; pacman prints a note that tells you to run `lightxdm-install`.

| Command | Runs |
|---------|------|
| `lightxdm-install [options]` | `install.sh` with the same options: every `bash install.sh` command in this guide works as `lightxdm-install` |
| `lightxdm-update [--dry-run] [--non-interactive] [--dotfile-updates <diff\|accept\|dismiss\|interactive>]` | `install.sh --update`: applies a newer lightXDM to your last finished install, leaving what you changed alone (`--dotfile-updates` runs after a successful update to inspect, adopt, or dismiss pending `*.lightxdm-new` updates without sudo; `interactive` cannot combine with `--non-interactive`) |
| `sudo lightxdm-uninstall [--keyring-only] [--dry-run [--json]]` | `uninstall.sh` (`--dry-run` previews changes without modifying anything and runs without sudo on readable files) |
| `sudo lightxdm-autologin <user>`, `sudo lightxdm-autologin --preset-user <user> [--picture <tux\|arch>]`, `sudo lightxdm-autologin --disable [--require-password]`, `lightxdm-autologin --status [--json]` | `enable-autologin.sh` |

With `bash-completion` installed (or after sourcing `/usr/share/bash-completion/completions/lightxdm-install` and its sibling loaders), in zsh (via `/usr/share/zsh/site-functions/_lightxdm` with `compinit`), and in fish (via `/usr/share/fish/vendor_completions.d/lightxdm-*.fish`), tab completion covers options and `<a|b|c>` value lists for all four `lightxdm-*` commands from each command's `--help` output (cached once per shell; the scripts run only `--help` and `getent passwd`, never `sudo`), built-in and `~/.config/lightxdm/` custom desktop IDs for `--de`, usernames for `<user>`/`<username>`, and folders and `.desktop` files plus `/usr/share/{xsessions,wayland-sessions}/*.desktop` and `${XDG_DATA_HOME:-~/.local/share}/{xsessions,wayland-sessions}/*.desktop` basenames for `--install-session` and `--from-session`. For username completion, all three shells offer only accounts the command accepts (non-zero UID, and for `lightxdm-autologin <username>` also excluding `*nologin`/`*false` shells and non-portable names). When `getent` itself fails, bash falls back to its own account list and drops only `root` (and, for `<username>`, non-portable names).

The login files in your home folder are copies, so a package update renews them too. A pacman hook (`/usr/share/libalpm/hooks/zzz-lightxdm-update.hook`) runs after all others. For every account that lightXDM is set up for, and with the rights of that account, it replaces `~/.bash_profile`, `~/.xinitrc` or `~/.wayland-session`, the GPG helper, its autostart entry and the TTY1 start block of zsh or fish when they are older and nobody edited them. For a [preset user](startx-autologin.md#preset-user-type-only-your-password), it renews `/etc/lightxdm/tty1-login` with the same picture. The new files count from the next login on. The last lines of pacman say what happened:

| Last line | What you do |
|-----------|-------------|
| none of lightXDM | nothing: no login file was older |
| `lightXDM: renewed the login files of alice.` | nothing |
| `lightXDM: some login files of alice stay as they are, ...` | run `lightxdm-update` as that account; `lightxdm-update --dry-run` first lists what it will do with each file. A file whose text you edited stays, and the new text waits beside it as `*.lightxdm-new`. An edited zsh or fish start block is replaced whole, so move your own lines out of it first. The line comes back when a later version changes that file again |
| `lightXDM: no account is recorded as the machine login owner, ...` or `... has a keyring line of an older lightXDM, ...` | run `lightxdm-update` in a terminal as the account that set lightXDM up. Without a recorded owner it [asks whether your account did](#upgrading-an-existing-installation). The checks at its end name the command for anything that is left |

The hook never changes PAM, installs no package and records no owner. When a release needs that, its notes say so, and the machine login owner runs `lightxdm-update`. The hook leaves these out without a line: a start script from your own template in `~/.config/lightxdm/`, a zsh or fish start file that is a symbolic link (the start block there [is yours](startx-autologin.md#zsh-and-fish-users); the release notes say when the block changes), and a home folder that is not mounted at that moment.

To renew the files only by hand, switch the hook off. Each account then runs `lightxdm-update` after a package update:

```sh
sudo mkdir -p /etc/pacman.d/hooks
sudo ln -s /dev/null /etc/pacman.d/hooks/zzz-lightxdm-update.hook
```

Before removing the package with `sudo pacman -R lightxdm`, run `sudo lightxdm-uninstall` from the machine login owner's account to restore shared login settings and remove that account's files, and run `lightxdm-uninstall` (without `sudo`) from any other configured account whose home configuration you want to remove. Removing the package alone leaves the setup in place, and reinstalling it brings `lightxdm-uninstall` back.

A util-linux update can leave `/etc/pam.d/login.pacnew`. From the machine login owner's account, preview the takeover with `lightxdm-install --pam-only --take-pacnew --dry-run`, then run it again without `--dry-run`. Both runs keep keyring unlock off if it was off, name the command to switch it on, leave the saved choices alone in that case and restore GNOME's session-type block where needed.

Without lightXDM's lines, `/etc/pam.d/login` must match the previously recorded packaged version or the original backup. The backup can already contain your own rules. If only the backup matches, lightXDM stops and names a rule whose module or include target is missing from the `.pacnew`, unless it puts that keyring module back. Other edits, a missing backup or an invalid `.pacnew` also stop the takeover with a diff or a reason. If you merge the files by hand (for example with `pacdiff`), keep your own rules and run the `--pam-only` command that the refusal names from the machine login owner's account afterwards to restore your configured PAM settings (keyring lines when enabled, and GNOME's session-type block). `lightxdm-update` does the same only if you took the `.pacnew` over unchanged. The package installs a pacman hook (`/usr/share/libalpm/hooks/lightxdm-login-pacnew.hook`) that prints this reminder after each such update while the `.pacnew` waits; it only reads and changes no file.

## Machine login ownership

### Upgrading an existing installation

From a git clone, run `git pull` in it and then `bash install.sh --update`; use `bash install.sh`, `bash uninstall.sh` and `bash enable-autologin.sh` wherever this section names `lightxdm-install`, `lightxdm-uninstall` and `lightxdm-autologin`.

Installations made before lightXDM tracked ownership still have no `/etc/lightxdm/owner-uid` after a package upgrade. lightXDM never guesses which account set it up because several accounts may use the same machine. Run `lightxdm-update` on a terminal from the account that did: it asks, and a yes records that account as the owner with `sudo` and updates the shared login settings as well. With any other answer it updates only your home files, and the next update asks again. The end of each package update reminds you until then.

Until an owner is recorded:

- `lightxdm-update` refreshes only your home files. It skips the PAM keyring lines, GNOME's PAM session-type block, and all other shared login settings, and warns when `/etc/pam.d/login` still has the GNOME Keyring line of an older version, which can accept a wrong password.
- `sudo lightxdm-uninstall` stops before changing anything and asks you to assign an owner with `--set-owner`.
- lightXDM refuses `--pam-only`, `--login-mode`, and requests to enable or disable autologin with standalone `lightxdm-autologin`.

You can also record the owner yourself, for example when the update runs without a terminal or with `--non-interactive` and so does not ask. Replace `<user>` with the username of the account that set up lightXDM. From that account, you can preview the change with the first command. Run the second command once per machine.

```sh
lightxdm-install --set-owner <user> --dry-run
sudo lightxdm-install --set-owner <user>
```

Once `/etc/lightxdm/owner-uid` exists, skip `--set-owner` during routine upgrades. To transfer ownership deliberately later, run the same `sudo` command with the new owner's username. The assignment changes only the UID. The new owner inherits the original PAM backup, the current autologin setting, and the display-manager rollback record. Select `--password-login` or `--no-keyring --autologin` during the new owner's install to set the login mode explicitly.

To go back to an older version, run `sudo lightxdm-uninstall` while the newer version is still installed. Then install the older version and run its `lightxdm-install`. An older `lightxdm-uninstall` does not know what a newer version added to `/etc/pam.d/login` and to the login file of your shell, and leaves it behind. If that has already happened, install the newer version again and run its `sudo lightxdm-uninstall`.

### Shared login settings

The first full install on a clean machine records the desktop account's numeric UID in the root-owned `/etc/lightxdm/owner-uid`. That account manages login PAM, the TTY1 getty and autologin, and the record of disabled display managers. `/etc/lightxdm/lock` keeps two commands from changing these settings at the same time; only that account and root can open it. Run `lightxdm-install --de <id> --dry-run` or `lightxdm-update --dry-run` to see who owns these settings and which changes your account would make.

If you reinstall Arch Linux and keep your home folder, the machine counts as clean when no shared lightXDM settings, records or backups remain. Run the full install again, because `lightxdm-update` does not reinstall missing desktop packages or disable display managers. `lightxdm-install --preflight` names the command with your saved choices. For a custom session, install its packages first.

From then on you type your password on TTY1 with the keymap of the text console. The end of the owner's install warns when that keymap does not fit the keyboard layout it finds for the desktop, and names the `localectl` command. It looks only where some desktops keep their layout, so no warning does not prove that the two fit.

Other accounts can configure an already installed desktop and update their home files. Their install and update skip packages and shared login settings. The end of the run says when their desktop will not start on TTY1, because auto-start is paused, lightXDM cannot tell what their login file starts, or [GNOME's login setting](#gnome-session-requirements) serves another account, and when nothing locks its screen. They can run `lightxdm-uninstall` without sudo to remove their own home configuration. The owner runs `sudo lightxdm-uninstall` to roll back the shared settings. A successful full cleanup releases the UID. A failed rollback keeps the UID for a retry. With an explicit `TARGET_HOME`, shared rollback requires that the target home belong to the owner. Direct root can perform that rollback on the owner's behalf.

Run `bash install.sh --preflight` from the account you plan to configure. If another account owns the login or an existing installation has no owner, the report explains that only your home files will change. It still identifies your enabled display manager, a matching autologin account and your current session. `--guided` puts a matching session first and skips the login and keyring step. An unsafe home or state directory still blocks setup.

Explicit PAM and login-mode changes require the owner, including `--pam-only`, `--login-mode`, and standalone `lightxdm-autologin`. GNOME's TTY1 session-type block applies to one account. Transfer ownership before setting up that block for another account.

## Quick Install (Arch Linux)
```sh
# Clone and run the installer as your regular user
cd ~
git clone https://github.com/eserlxl/lightXDM.git
cd lightXDM
bash install.sh
```

If your login shell is zsh or fish, run `bash install.sh --setup-shell auto` before your next TTY1 login.

You can also install inside `arch-chroot`, before the first boot of a new system: switch to your user first (`su - <user>`). lightXDM then checks the TTY1 login in the unit files on the disk, because systemd has not loaded them yet.

Other ways to start:

```sh
bash install.sh --guided                           # answer a few questions and see the plan first
bash install.sh --dry-run --de i3                  # preview an install without sudo or changes
bash install.sh --de i3                            # choose the desktop yourself
bash install.sh --no-keyring --autologin --de i3   # log in on TTY1 without a password (no keyring unlock)
bash install.sh --install-session sway             # set up a compositor or window manager that you installed
```

After the next login, check the result:

```sh
cd ~/lightXDM                      # the folder of the clone
bash install.sh --verify-session   # from a terminal inside the desktop
bash install.sh --doctor           # checks the whole setup and names the command that repairs each problem
```

### Options

[cli-reference.md](cli-reference.md) describes every option in full:

| You want to | Options |
|---|---|
| install a desktop, preview an install or run it unattended | [`--guided`, `--de`, `--dry-run`, `--list-packages`, `--no-packages`, `--non-interactive`](cli-reference.md#install-a-desktop) |
| choose who owns the machine login | [`--set-owner`](cli-reference.md#install-a-desktop) |
| choose keyring unlock, password login (with or without the user name) or autologin | [`--keyring`, `--no-keyring`, `--autologin`, `--password-login`, `--picture`, `--login-mode`](cli-reference.md#login-and-keyring) |
| put lightXDM's lines back into `/etc/pam.d/login`, or take over its `.pacnew` | [`--pam-only`, `--take-pacnew`](cli-reference.md#login-and-keyring) |
| set up a desktop that is not built in, or edit a session template | [`--list-sessions`, `--install-session`, `--init-template`, `--from-session`, `--wayland`, `--uwsm`](cli-reference.md#custom-sessions-and-templates) |
| check the setup, the keyring or the running session | [`--preflight`, `--status`, `--doctor`, `--check-keyring`, `--verify-session`, `--sync-env`, `--session-log`, `--json`](cli-reference.md#check-the-setup) |
| apply a newer lightXDM | [`--update`, `--dotfile-updates`](cli-reference.md#update) |
| repair broken files or lift a crash-loop pause | [`--fix`, `--recover`, `--resume-autostart`](cli-reference.md#repair) |
| start the desktop from zsh or fish, or change how TTY1 starts it | [`--setup-shell`, `--shell-snippet`, `--autostart-delay`, `--crash-window`, `--session-journal`](cli-reference.md#tty1-start-block-and-settings) |
| set up the passphrase prompt of `gpg-agent` | [`--setup-gpg`, `--gpg-ssh`, `--gpg-replace-pinentry`](cli-reference.md#gpg-agent) |

`bash install.sh --help`, `bash uninstall.sh --help` and `bash enable-autologin.sh --help` print a short list and change nothing. `bash enable-autologin.sh --status [--json]` and `bash uninstall.sh --dry-run [--json]` (also with `--keyring-only`) show the autologin state and what an uninstall would do, without changes.

## What the installer does

Plasma, GNOME, and Budgie start on Wayland through `~/.wayland-session`, which `.bash_profile` runs on TTY1 in place of `startx`. These desktops do not install `xorg-server` or `xorg-xinit`. XFCE, LXQt, LXDE, MATE, Cinnamon, and i3 start with `startx` through `~/.xinitrc`. Before choosing GNOME, read its [session requirements and screen-lock limitation](#gnome-session-requirements).

- **Detects your installed DE** (Plasma, GNOME, Budgie, XFCE, LXQt, LXDE, MATE, Cinnamon, or i3), or pass `--de <id>` (`plasma`, `gnome`, `budgie`, `xfce`, `lxqt`, `lxde`, `mate`, `cinnamon`, or `i3`) to configure a specific desktop explicitly. One detected desktop is configured automatically; two or more prompt you to choose (or pass `--de <id>` to select non-interactively).
- If no DE is found (and `--de` is not passed), it **prompts you to choose one** to install.
- Installs the minimal required packages for your chosen DE, including the correct polkit agent:
  - polkit-kde-agent for Plasma, lxqt-policykit for LXQt
  - polkit-gnome for XFCE and i3, whose templates start it
  - nothing extra for GNOME and Cinnamon (built into the shell), Budgie (budgie-polkit-dialog), LXDE (lxpolkit from lxsession) and MATE (mate-polkit), which start their own
- Keeps the X server when you remove the display manager you no longer use. SDDM, LightDM and LXDM bring `xorg-server` as a dependency, and `pacman -Rs` would remove it with them. The install and `--update` of an X11 desktop therefore mark it as explicitly installed. With `--no-packages`, which every custom session needs, run `sudo pacman -D --asexplicit xorg-server` yourself before you remove the display manager.
- Checks that the session's programs exist, after it installed packages and before it changes dotfiles, PAM or display managers. Adopting a waiting launcher with `--dotfile-updates` runs the same checks. It recognizes the last unindented `exec` command even when literal assignments precede it, as in `MOZ_ENABLE_WAYLAND=1 QT_QPA_PLATFORM="wayland" exec gnome-session`. It skips a line that assigns `PATH` because that changes where the shell looks for the program. A literal program name must resolve to an executable file. The check uses an absolute path directly and looks up a bare name on `PATH`, including `~/.local/bin`. X11 also requires `startx` and an X server (`xorg-server`'s, or the one a readable `~/.xserverrc` starts). An interpreter such as `bash` can take a readable script with mode `644` as an argument. For `plasma-dbus-run-session-if-needed` and `uwsm start`, the wrapped program is checked too when the target is explicit.
- Copies dotfiles to your home: `.bash_profile`, the session template as `~/.xinitrc` (X11 sessions) or `~/.wayland-session` (Wayland sessions, including custom compositors), the gpg-agent helper (`~/.gpg-agent-kwallet` for Plasma, `~/.gpg-agent-gnome` otherwise), and `~/.config/autostart/lightxdm-gpg-agent-tty.desktop`, which refreshes gpg-agent's display inside the session ([gpg-agent.md](gpg-agent.md)); `uninstall.sh` removes it like the other dotfiles.
- A symlinked home directory (`$HOME`, or the target home of `uninstall.sh`) is followed only when root alone controls it: the directory holding each symlink on the way, each directory a `..` on the way returns to, the directory above the real home, and every directory above those must be owned by root and not writable by group or others, and the real home must belong to the user. The install (also `--dry-run`), `--update`, `--recover`, `--resume-autostart`, `--fix`, `--install-session`, `--init-template`, `--dotfile-updates`, `--setup-shell`, `--setup-gpg`, `--autostart-delay`, `--crash-window`, `--session-journal`, and `uninstall.sh` then work on the real directory (`install.sh` also moves `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, `XDG_DATA_HOME`, and `GNUPGHOME` values under the link to it), and every other symlinked home is refused before `sudo` or any write, naming the directory or owner at fault. `--preflight` (as a blocker) and `--doctor` report it as `Home directory: FAIL`. Instead of fixing the link, you can point the home at the real directory: with the user logged out, run as root `usermod -d <real-home> <user>`.
- Appends PAM lines to `/etc/pam.d/login` (unless `--no-keyring` is passed; after a one-time backup at `/etc/pam.d/login.lightxdm.bak`; installing another desktop or choosing a different backend replaces the keyring lines lightXDM added for the previous one, and `uninstall.sh` removes the lines lightXDM added and restores the backup when nothing else changed, otherwise it keeps your other edits and leaves the backup for review) for keyring auto-unlock: KWallet (`pam_kwallet5.so`) for Plasma and custom sessions with `--keyring kwallet`, GNOME Keyring (`pam_gnome_keyring.so`) otherwise. These lines never change whether a login succeeds: the `auth` line runs the keyring module with `[default=ignore]`, so PAM ignores its answer. Releases up to v1.1.0 wrote `optional` there; installing again, `--update` and `--pam-only` replace that line, except with `--no-keyring`: then `sudo bash uninstall.sh --keyring-only` removes it.
- For the machine login owner's GNOME session, including a recognized custom Wayland variant, inserts a [session-type PAM block](#gnome-session-requirements) before the first session line, including with `--no-keyring`.
- Installs no Polkit rule: systemd already allows power-off, reboot, suspend, and hibernate in an active local session (`uninstall.sh` removes the `49-nopasswd.rules` older versions installed), while USB mounting uses `udisks2` defaults.
- Your desktop starts automatically after you log in on TTY1. If `getty@tty1.service` is persistently masked or disabled, an install that configures the shared login stops before making changes, including during `--dry-run`. The owner can run `sudo systemctl unmask getty@tty1.service` or `sudo systemctl enable getty@tty1.service` and retry. Home-only installs and `--update` leave the getty unchanged and continue.
- Before disabling a display manager for TTY1 password login, the installer and `--fix` check that `/etc/pam.d/login` has an active authentication rule independent of the keyring, even with `--no-keyring`. If the file is missing, empty or lacks that rule, the graphical login stays enabled. Your home files may already have changed. Restore the login file and repeat the command. A preview stops on the same problems and reports `unknown (needs root)` if it cannot read the file. This check is skipped when TTY1 autologin is already active or you pass `--autologin`.
- An install that configures the shared login disables enabled display managers (SDDM, LightDM, GDM, LXDM, `ly@tty1`, and whatever `display-manager.service` points to), so the next boot ends at a TTY1 login. `uninstall.sh` re-enables them. One whose unit file is linked in from outside systemd's unit directories (`systemctl link`, or `systemctl enable /path`) is recorded (unit name and external target), disabled, and then linked back, so `uninstall.sh` restores it; if linking it back fails, the installation stops and that record stays for the rollback. If `systemctl link` cannot restore that link (for example, its target is itself a symlink or has a different unit name), the install and `--fix` stop before disabling it, and `--preflight`, `--doctor` and `--dry-run` report the link that blocks the handover. A `display-manager.service` that systemd starts at boot without an enabled display manager behind it (a non-empty unit file of its own, or a link to a file outside systemd's unit directories or to a unit inside them that is not masked, a mask for this boot only counting as unmasked), or a link that disabling its display manager would delete for good, one `uninstall.sh` could not link back (to a file outside systemd's unit directories other than its unit's own, or to a unit whose linked unit file `systemctl link` cannot restore, as its target is itself a link), stops the install (before it asks for `sudo`) and `--fix` before they change anything; both print a remedy: the command that moves it aside or, for a stock display manager masked for this boot only, the one that unmasks it. So does a linked unit file named `display-manager.service` itself (`systemctl enable /path/display-manager.service`), with the move: `graphical.target` starts it by that name, so linked back after the disable it would start again. `--preflight`, `--doctor` and `--dry-run` report these as well, and `--update` is not affected.

### Custom sessions

Custom ids use `~/.config/lightxdm/.wayland-session-<id>` when present, otherwise `~/.config/lightxdm/.xinitrc-<id>` for X11. If both exist, the installer refuses before making changes and names both files; keep only the template you want. Custom ids must contain only lowercase ASCII letters, digits, `_` and `-`, with no leading hyphen. They require `--no-packages`: install the compositor or window manager and its dependencies yourself. PAM uses GNOME Keyring by default (also selectable with `--keyring gnome`), or choose `--keyring kwallet` for KWallet. Install the matching `gnome-keyring` or `kwallet-pam` package yourself; the installer warns if its PAM module is missing. Pass `--no-keyring` to skip keyring setup instead.

Before changing dotfiles, PAM or display managers, `install.sh` checks the syntax of a template for Bash or `sh` without executing it.

For example, create and edit a Sway template, then install it:

```sh
bash install.sh --init-template --wayland --de sway
# Edit ~/.config/lightxdm/.wayland-session-sway as needed.
bash install.sh --no-packages --de sway
# To unlock KWallet for KDE applications in this session (install kwallet-pam first):
bash install.sh --dry-run --no-packages --de sway --keyring kwallet
bash install.sh --no-packages --de sway --keyring kwallet
# Then let Sway run /usr/lib/pam_kwallet_init (see kwallet-autounlock.md), or the wallet stays locked.
```

`--wayland` is accepted only with `--init-template` and a custom id, or with `--install-session`. Plasma, GNOME, and Budgie already have Wayland templates; the six built-in X11 ids also refuse this flag. The generated file has mode `755`, loads `~/.config/environment.d` variables via systemd's `30-systemd-environment-d-generator` when available (without passing on `environment.d` values for `DISPLAY`, `XAUTHORITY` or `WAYLAND_DISPLAY`, keeping the TTY's display variables), exports `DESKTOP_SESSION=<id>`, `XDG_CURRENT_DESKTOP=<id>` and `XDG_SESSION_TYPE=wayland`, sources `~/.gpg-agent-gnome` when present, exports `XDG_CURRENT_DESKTOP`, `DESKTOP_SESSION`, `XDG_SESSION_TYPE` (and `SSH_AUTH_SOCK` when set) to the D-Bus and systemd user activation environment via `dbus-update-activation-environment --systemd` when available, and ends with `exec <id>` (with `--uwsm`, it omits the `environment.d` generator and activation-environment update because uwsm runs the compositor as a systemd user unit, and ends with `exec uwsm start -- <id>`). Existing `~/.config/lightxdm/.wayland-session-<id>` templates are user files that lightXDM never overwrites, so they only gain this display-variable guard and activation-environment block when removed and re-created with `--init-template` (or edited by hand). A compositor that does not run XDG autostart entries needs `gpg-connect-agent updatestartuptty /bye` in its own startup, or SSH passphrase prompts go to TTY1 ([gpg-agent.md](gpg-agent.md)). Edit the `exec` line if the executable differs from your id, for example `exec Hyprland` for a `hyprland` id. A missing plain command stops installation before configuration. For custom X11, use `--init-template --de dwm` and then `--no-packages --de dwm` instead.

### Session files and backups

The Wayland templates in `dotfiles/` are copied to `~/.wayland-session` and end with:

| Desktop | Template | Session command |
|---|---|---|
| Plasma | `.wayland-session-plasma` | `exec /usr/lib/plasma-dbus-run-session-if-needed /usr/bin/startplasma-wayland` |
| GNOME | `.wayland-session-gnome` | `exec /usr/bin/gnome-session` |
| Budgie | `.wayland-session-budgie` | `exec /usr/bin/startbudgielabwc` |

An executable `~/.wayland-session` takes precedence over `startx`. Installing an X11 desktop after a Wayland one moves that file aside like `~/.xinitrc`, preserving an original as `~/.wayland-session.lightxdm.bak` or saving later edits as `~/.wayland-session.lightxdm-edited*`, then removes `~/.wayland-session` so `startx` can run. This also applies to edited or foreign session files. `uninstall.sh` restores the original backup; saved edits remain available for review.

An `install.sh` run replaces a hand-edited `~/.bash_profile`, `~/.xinitrc` or `~/.wayland-session` and keeps your version only as `*.lightxdm-edited`, while [`--update`](cli-reference.md#update) leaves it in place. A script whose template you deleted is kept the same way, also by `--update`, `--init-template` and `uninstall.sh`. If neither the script nor the saved desktop's template sets `DESKTOP_SESSION`, `--update` compares everything from their last `exec` on. A difference there, or anywhere in a script without an `exec` line, gets a saved copy. A changed comment behind the command gets no copy when that line is the last one of both scripts and holds no quotes or backslashes. So keep your own settings elsewhere:

- **Shell settings** in `~/.bashrc`. Terminals and other logins read it, but on TTY1 the desktop starts before it. Bash stops reading `~/.profile` and `~/.bash_login` once `~/.bash_profile` exists.
- **Session changes**, including environment variables the desktop needs, in your template in `~/.config/lightxdm/` ([`--init-template`](cli-reference.md#custom-sessions-and-templates)), which every run uses instead of the bundled one. X11 templates also load `~/.config/environment.d` through systemd's `30-systemd-environment-d-generator` when available, before their session exports, and source `~/.xprofile` after it.

### What the display manager did

If a display manager started your desktop before, five things work differently now:

- **Choosing the desktop on the login screen:** TTY1 always starts the desktop you installed last. To change it, run `bash install.sh --de <id>`, or the `install:` command that `bash install.sh --list-sessions` prints for a [custom session](#custom-sessions). Add `--no-keyring` if you chose that, and log in again.
- **Language in GNOME:** GNOME's settings save the language of your account for the display manager. They change the system's language too only when the computer has a single account and it is an administrator. Otherwise put your language into `~/.config/locale.conf`, for example `LANG=tr_TR.UTF-8`, and log in again.
- **Switch User** in the desktop's menu or on the lock screen needs a display manager. The other account sets up its own desktop once with lightXDM. Then it logs in with Ctrl+Alt+F2 and types `startx`, or `~/.wayland-session` for Plasma and Budgie. Ctrl+Alt+F1 goes back to the first desktop. GNOME starts only on TTY1.
- **Commands that set up the screen**, such as `xrandr` lines in SDDM's `Xsetup` or LightDM's `display-setup-script`, belong in `~/.xprofile` for an X11 desktop.
- **Idle actions on Plasma:** use Plasma's own power settings and leave `IdleAction=` and `StopIdleSessionSec=` in `/etc/systemd/logind.conf` alone. systemd does not notice there that you use the keyboard and mouse, so it would suspend the computer or end your session while you work.

### Screen locking with light-locker

**light-locker locks the screen only under LightDM.** It needs the session LightDM registers (`XDG_SESSION_PATH`) and exits at session start without it, so it stops locking once the installer disables LightDM, and XFCE's lock action (`xflock4`) falls back to it. XFCE runs a lock command set in its session settings (`/general/LockCommand` in the `xfce4-session` channel) instead of any locker, so one that runs `light-locker-command --lock` leaves the lock broken even with `xfce4-screensaver` installed: clear it with `xfconf-query -c xfce4-session -p /general/LockCommand -r`. A keyboard shortcut bound to `light-locker-command` fails the same way; bind it to `xflock4` instead. On an X11 desktop with light-locker installed, `--preflight`, `--guided` and `--doctor` show a note and the install summary a warning (repeated on every `--update`, as GNOME's is) naming a locker that works without a display manager: `xfce4-screensaver` on XFCE (with such a lock command cleared), `mate-screensaver` on MATE, `xscreensaver` elsewhere. Cinnamon gets no note: the `cinnamon` package depends on its own `cinnamon-screensaver`, which already locks without a display manager. Wayland desktops use their own lockers.

### GNOME session requirements

**GNOME cannot lock the screen without GDM.** GNOME shows “Screen Lock disabled — Screen Locking requires the GNOME display manager”. lightXDM disables GDM, so choose GNOME only if you accept this limitation.

For the stock Wayland `gnome.desktop` that runs `gnome-session` without arguments, `--list-sessions` recommends `--de gnome`. Importing that entry with `--install-session` also uses the built-in launcher and implies `--no-packages`. `--init-template --from-session` selects the bundled GNOME template for the same entry. Passing a custom `--de` or `--uwsm` requests a custom launcher, as does selecting a backend with `--install-session --keyring`.

A Wayland variant such as GNOME Classic keeps its own command and arguments with either `--install-session` or `--init-template --from-session`. lightXDM recognizes a launcher that starts `gnome-session` or an imported entry whose first `DesktopNames` value is `GNOME` or `GNOME-Classic`. The new template exports all `DesktopNames` entries, joined with colons (`GNOME-Classic:GNOME`), so GNOME's own applications and portals also work in the variant; a template imported with only the first name keeps it until you edit it, or remove it and import again. A finished custom install records `gnome_session_type=1` alongside its desktop id in `install-choices`. Both `--update` and `--fix` can then use the requirement after the original desktop entry is gone. If an older GNOME import is missing its PAM block, the machine login owner can restore it with `bash install.sh --fix`.

GNOME Shell runs as a systemd user service and needs a logind session of type `wayland`. A getty login normally creates a `tty` session. For the machine login owner, the installer inserts the following block before the first session line in `/etc/pam.d/login`, with the owner's username in place of `<owner>`.

```text
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != <owner>
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=/etc/lightxdm/gnome-session-type.conf
```

The first two lines after the comment skip the environment setting for other TTYs or users. `/etc/lightxdm/gnome-session-type.conf` sets `XDG_SESSION_TYPE DEFAULT=wayland` for the owner's TTY1 login, including with `--no-keyring`. Other accounts can install their own launchers. Only the machine login owner can configure this PAM block. If you rename that account, run `bash install.sh --login-mode <password|preset-user|autologin>` again with the mode you use, and with `--no-keyring` for the first two if you chose that: it puts the new name into the block and into the TTY1 login.

For GNOME, the owner's `--update` leaves your edits to `/etc/lightxdm/gnome-session-type.conf` alone if the file is regular and readable. It replaces a symlink or a file only root can read and puts back a missing file. To replace your edits with the shipped settings, run `bash install.sh --pam-only --de gnome --no-keyring`. It first saves the edited file as `/etc/lightxdm/gnome-session-type.conf.lightxdm-edited`, keeping earlier copies as numbered backups.

When the owner installs or updates a desktop that does not need this registration, lightXDM removes the block and `/etc/lightxdm/gnome-session-type.conf`. It saves edits to a readable regular file in the same way before removing it. A full uninstall by the owner also removes both. `uninstall.sh --keyring-only` keeps both so GNOME can still start.

### Login Modes
1. **Default (Password Login + Keyring Auto-Unlock):** Type your password on TTY1; the desktop starts automatically and the keyring unlocks through PAM (KWallet on Plasma and custom sessions with `--keyring kwallet`, GNOME Keyring otherwise). If a fingerprint, security-key, or face-unlock PAM rule (`pam_fprintd.so`, `pam_u2f.so`, or `pam_howdy.so`) finishes TTY1 authentication before the keyring line runs, no password reaches the keyring and it stays locked (`--doctor` warns when it finds such a rule in `/etc/pam.d/login` or its included stacks)—skip the scan and type your password at TTY1, or unlock the keyring in the desktop. On install, `--pam-only`, `--login-mode password`, and `--fix` runs that configure PAM keyring unlock, `--dry-run` prints a note and a live run logs a `WARNING` when such a rule precedes the keyring line.
2. **Preset user (password login without the user name):** `bash install.sh --login-mode preset-user` on an existing setup shows Tux or the Arch Linux logo on TTY1 and asks only for your password. For a new install, choose it in `--guided` or pass `--password-login --picture <tux|arch>`. The keyring unlocks as in the default mode, and `bash install.sh --login-mode password` switches back. See [Preset user](startx-autologin.md#preset-user-type-only-your-password).
3. **Optional Autologin (`enable-autologin.sh`):** Run `sudo bash enable-autologin.sh YOURUSER` (`--disable` to revert; changes apply at the next login or reboot) to log in on TTY1 without a password; `bash enable-autologin.sh --status` (or `--status --json` for structured JSON on stdout) shows the current state without sudo. Because login happens without a password, PAM cannot unlock the keyring automatically—the keyring stays locked and asks for its password in the desktop unless its password is empty (`enable-autologin.sh` prints this warning when PAM keyring lines are configured). Pass `--no-keyring` to `install.sh` (combinable with `--de <id>` and `--no-packages`) to skip installing `gnome-keyring` / `kwallet-pam` and skip adding keyring lines to `/etc/pam.d/login`—recommended for autologin users who do not use a keyring and for window-manager setups without one. If keyring unlock is already set up, `bash install.sh --login-mode autologin` removes only lightXDM's PAM keyring lines and enables TTY1 autologin in one step (keeping dotfiles, display managers and, unless it names a former account, GNOME's session-type block untouched; `bash install.sh --login-mode password` switches back to password login with PAM keyring unlock). Manually, `sudo bash uninstall.sh --keyring-only` removes only the keyring lines lightXDM added to `/etc/pam.d/login` and leaves everything else in place. On a new install, `bash install.sh --no-keyring --autologin` skips the keyring setup and enables autologin in one run: it calls `enable-autologin.sh` for you after the rest of the install succeeds (`--autologin` refuses to run without `--no-keyring`).

After logging in, two read-only commands check the result from a terminal inside the desktop, without sudo:

- `bash install.sh --check-keyring gnome` reports whether the keyring is unlocked (exit code **0**), locked (**1**) or unavailable (**2**). Use `kwallet` on Plasma and custom sessions installed with `--keyring kwallet`, or `auto`.
- `bash install.sh --verify-session` checks the whole live session: the TTY and session type, the keyring, power-off without a password, and the display that `gpg-agent` and the systemd user services see. `--verify-session --sync-env` repairs the last two in the running session.

[Check the setup](cli-reference.md#check-the-setup) describes both in full.

## Uninstall

**With the AUR package, run `sudo lightxdm-uninstall` first and `sudo pacman -R lightxdm` after it: removing the package alone leaves the setup in place.**

On an older installation without an owner record, `sudo lightxdm-uninstall` stops before changing anything and asks you to [set the login owner with `--set-owner`](#upgrading-an-existing-installation).

Run `sudo bash uninstall.sh` (`sudo lightxdm-uninstall` with the package) from your user account to restore backups and remove lightXDM configuration (pass `--dry-run` first to preview what would change without modifying anything, or `--dry-run --json` for machine-readable JSON on stdout). Packages the installer installed are not removed. Neither is a `--setup-gpg` block in `gpg-agent.conf`: drop it first with `bash install.sh --setup-gpg remove` (`lightxdm-install --setup-gpg remove` with the package), without sudo.

lightXDM keeps user state in `~/.local/state/lightxdm` by default. An absolute `XDG_STATE_HOME` without newlines or `..` components selects `$XDG_STATE_HOME/lightxdm`, for the installer and for the TTY1 login hooks. A relative value uses the default in every working directory. Give the TTY1 login and the desktop the same value, before you install: one that only `~/.config/environment.d` sets reaches the desktop but not the TTY1 login hook, so a command in a desktop terminal and the same command at TTY1 would use different records. The line `XDG_STATE_HOME DEFAULT=@{HOME}/.state` in `/etc/security/pam_env.conf` reaches both, whatever the login shell is, for every account.

The installer saves a custom location in `~/.lightxdm-state-home` so uninstall can find the target user's records after `sudo` clears the environment. For an older installation without that file, pass the original absolute value to the current uninstaller with `sudo XDG_STATE_HOME="$XDG_STATE_HOME" bash uninstall.sh` (or `sudo XDG_STATE_HOME="$XDG_STATE_HOME" lightxdm-uninstall`). The preview and the live cleanup use the same records. Uninstall removes saved choices, pending install markers (`install-pending`), dotfile hashes, launch counters and resolved shell hook records, and no other file there. It removes the state directory only if empty and keeps unresolved hook paths for a retry.

For the TTY1 start block of zsh or fish, uninstall reads the hook record of the target user (with a custom state directory, the one in `~/.local/state/lightxdm` too) and also checks `~/.zprofile` and `~/.config/fish/config.fish`. It checks an in-home `$ZDOTDIR` or `$XDG_CONFIG_HOME` that is not in the record only when that variable reaches it (plain `sudo` drops them). It removes only lightXDM's block and keeps every line around it.

Display managers disabled by the installer are re-enabled for the next boot, using `/etc/lightxdm/disabled-display-managers`; the state file is then removed (they are tried newest first, and once one is re-enabled any other that fails is skipped with a warning, because only one display manager can be enabled; the same holds when `display-manager.service` already points at another enabled display manager, such as one you enabled yourself, or is a unit file of its own: a non-empty regular file, or a link to one outside systemd's unit directories (an empty file there is a mask and blocks the others without counting as a display manager); a template instance such as `ly@tty1` never takes `display-manager.service`, so it never counts as the display manager that blocks the others and is never skipped because of one; a display manager that was removed or masked since install is skipped with a warning; when a template instance fails, or when nothing but template instances can be re-enabled and `display-manager.service` points at no other enabled unit, the failed units stay recorded there and uninstall exits with an error). Other display managers are left unchanged. A `display-manager.service` you moved aside on the installer's advice stays at `display-manager.service.lightxdm-moved` (an earlier one moved there is kept as `display-manager.service.lightxdm-moved.~1~`): while nothing is at `display-manager.service` and no display manager it re-enables takes that place, the uninstall and its `--dry-run` name the command that moves it back. To use a different state path, set `DM_STATE_FILE` to the same path for both scripts (pass it through sudo when uninstalling). To keep everything else and remove only the keyring lines lightXDM added to `/etc/pam.d/login` (for example to switch to autologin), run `sudo bash uninstall.sh --keyring-only` (`--dry-run` and `--dry-run --json` work with it too).

In `/etc/lightxdm/disabled-display-managers`, each linked unit has one line containing its name, a tab, and its absolute target. Before restoring a missing link, `sudo bash uninstall.sh` verifies that the target is still a non-empty regular file outside systemd's unit directories, has the recorded unit name, and is not itself a symlink. It then enables the unit. If restoring the link or enabling the unit fails, uninstall exits with an error and keeps the full entry. Correct the reported problem and run the same command again. Older records containing only unit names still use the original enable-by-name behavior.

### What uninstall keeps

Uninstall keeps `/etc/lightxdm/tty1-login` and `/etc/lightxdm/tty1.issue` when a remaining TTY1 drop-in names the start script in `ExecStart=`. The dry run names the drop-in that uses it.

`uninstall.sh` leaves `~/.config/lightxdm` and every file inside it untouched (lightXDM always uses `$HOME/.config/lightxdm`, regardless of `XDG_CONFIG_HOME`; by contrast, `${XDG_CONFIG_HOME:-~/.config}/autostart/lightxdm-gpg-agent-tty.desktop` and lightXDM's managed block in `${XDG_CONFIG_HOME:-~/.config}/fish/config.fish` inside `$HOME` are removed). Uninstall only reads user session templates (`~/.config/lightxdm/.xinitrc-<id>` and `~/.config/lightxdm/.wayland-session-<id>`) to tell whether your installed launcher is unmodified. Because the directory holds user-authored settings and templates rather than generated state, it is kept across uninstalls—so any setting left there survives an uninstall and takes effect again if you reinstall lightXDM:

- `~/.config/lightxdm/autostart-delay` — TTY1 key-press escape delay (written by `install.sh --autostart-delay <1-30>` or created manually; cleared with `--autostart-delay off`).
- `~/.config/lightxdm/crash-window` — TTY1 crash-loop pause window in seconds (written by `install.sh --crash-window <30-300>` or created manually; cleared with `--crash-window default`, restoring the 30-second default).
- `~/.config/lightxdm/session-journal` — journal capture marker for `systemd-cat -t lightxdm` (created by `install.sh --session-journal on` or manually; cleared with `--session-journal off`).
- `~/.config/lightxdm/no-autostart` — TTY1 auto-start pause marker (created automatically by the Bash, zsh, and fish TTY1 hooks after three starts within the crash window (30 seconds by default, or `--crash-window`), or created manually; cleared by `--resume-autostart` / `--recover` / `--fix`).
- `~/.config/lightxdm/.xinitrc-<id>` and `~/.config/lightxdm/.wayland-session-<id>` — user session templates for custom desktops and overrides of built-in desktops (created by `--init-template` or `--install-session`, or created manually).
- `~/.config/lightxdm/return-to-shell` — user-created marker read by the TTY1 hooks so the login shell stays open after the desktop exits (never written by lightXDM).
- `~/.config/lightxdm/session-wrapper` — user-created executable wrapper read and run by the TTY1 hooks in front of the session launcher (never written by lightXDM).

Uninstall also keeps packages installed by `install.sh`, any `--setup-gpg` block and commented `# lightXDM replaced: ` lines in `${GNUPGHOME:-~/.gnupg}/gpg-agent.conf` (remove the block and restore replaced lines without `sudo` via `bash install.sh --setup-gpg remove`, or `lightxdm-install --setup-gpg remove` with the package, before uninstalling; replaced lines are restored when no other uncommented `pinentry-program` line remains outside the block), saved `*.lightxdm-edited*` backups of modified dotfiles and, under `/etc`, of the TTY1 drop-in, its start script and GNOME's settings file, any `/etc/pam.d/login.lightxdm.bak` retained for review when `/etc/pam.d/login` had other edits (compare the two, then remove it with `sudo rm /etc/pam.d/login.lightxdm.bak`: while it exists, a new install takes it for shared login settings of an unknown owner and skips the shared login setup, and the next uninstall stops), any `/etc/pam.d/login.lightxdm-pre-pacnew` rollback copy left by `--pam-only --take-pacnew` (a failed takeover leaves one only when restoring the login file failed or only the `.pacnew` removal was left) (remove it with `sudo rm /etc/pam.d/login.lightxdm-pre-pacnew` once the new login file works), any `display-manager.service.lightxdm-moved` moved aside on the installer's advice, and unresolved state records kept for retry.

To remove `~/.config/lightxdm` and all of its settings and templates after uninstalling, run as your regular user (without `sudo`):

```sh
rm -r ~/.config/lightxdm
```

Inspect `~/.config/lightxdm` first if you want to back up custom session templates or `session-wrapper`. To clear only the delay, crash-window, or journal setting while keeping the rest of `~/.config/lightxdm`, run `bash install.sh --autostart-delay off`, `bash install.sh --crash-window default`, or `bash install.sh --session-journal off` (`lightxdm-install` with the package), without `sudo`.
