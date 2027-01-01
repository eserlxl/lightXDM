# Installation

Choose the [AUR package](#install-from-the-aur) or a [Git clone](#quick-install-arch-linux). For an existing setup, see [updates](#package-updates) or [upgrading an older installation](#upgrading-an-existing-installation).

## Dependencies

Use Arch Linux or a derivative with Bash, systemd and `pacman`. The AUR package depends on `bash` and `sudo`. You also need `git` to clone the repository.

**Never run `install.sh` or `lightxdm-install` as root or with `sudo`, except to assign the owner with `--set-owner <user>`.** A normal install or update as root stops with an error. See [Root and user rules](cli-reference.md#root-and-user-rules).

The account that sets up the machine login needs working `sudo`. The installer finds or asks for the desktop first, then calls `sudo -v` and uses `sudo` for system changes. You may be asked again if the credentials expire during setup. If the check fails, the installer explains how to join `wheel` if needed and enable its rule in `/etc/sudoers`. [Other accounts](#shared-login-settings) can set up their own home files without `sudo`.

Run `lightxdm-install --list-packages --de <id>` or `bash install.sh --list-packages --de <id>` to print the packages and groups for one built-in desktop. The installer checks for installed providers and resolves groups before requesting packages.

- All nine desktops request `udisks2`, `polkit`, `gvfs`, `gvfs-mtp`, `gvfs-gphoto2` and `gvfs-afc`.
- Only the six X11 desktops request `xorg-server` and `xorg-xinit`.
- `--no-keyring` omits the last column from the request. Another package may still depend on it.

| Desktop ID | Additional packages and groups | Keyring package |
|---|---|---|
| `plasma` | `plasma-desktop` `konsole` `dolphin` `polkit-kde-agent` | `kwallet-pam` |
| `gnome` | `gnome-shell` `gnome-session` `gnome-control-center` `nautilus` `gnome-terminal` | `gnome-keyring` |
| `budgie` | `budgie-desktop` `gnome-terminal` | `gnome-keyring` |
| `xfce` | `xfce4` `xfce4-session` `xfce4-terminal` `polkit-gnome` | `gnome-keyring` |
| `lxqt` | `lxqt` `xdg-utils` `lxterminal` `lxqt-policykit` | `gnome-keyring` |
| `lxde` | `lxde-common` `lxsession` `lxpanel` `openbox` `pcmanfm` `lxterminal` | `gnome-keyring` |
| `mate` | `mate` `mate-terminal` | `gnome-keyring` |
| `cinnamon` | `cinnamon` `gnome-terminal` | `gnome-keyring` |
| `i3` | `i3` `xterm` `dex` `polkit-gnome` | `gnome-keyring` |

With `--no-packages`, install the desktop, its dependencies and any keyring or [Polkit agent](polkit-support.md#-manual-polkit-agent-startup) yourself. [Custom sessions](#custom-sessions) imply this option, because lightXDM has no package list for them. The installer still [checks the session commands](#what-the-installer-does) and configures the login.

**Keep the X server when removing a display manager.** SDDM, LightDM and LXDM can bring in `xorg-server` as a dependency, so `pacman -Rs` can remove it too. When managing packages for a built-in X11 desktop, the owner's install or update marks the server or its provider as explicitly installed. The same happens for a custom X11 session. In an account other than the owner's, the install of a custom X11 session only names the command. For a built-in desktop with `--no-packages`, run `sudo pacman -D --asexplicit xorg-server` yourself before removing the display manager if you use that server.

Optional packages include `uwsm` for [starting a Wayland compositor as a user service](cli-reference.md#custom-sessions-and-templates), `pinentry` and its [backend libraries](gpg-agent.md#automated-setup---setup-gpg) for graphical GPG prompts, and `bash-completion` for Bash completion. Check [screen locking](#screen-locking-with-light-locker) before leaving LightDM.

## Try a text login first

lightXDM asks for your password on a text console. Before you install, press Ctrl+Alt+F3 and log in there with your user name and password. Type `exit` and return to your desktop with Ctrl+Alt+F1, F2 or F7, depending on your display manager. If this login fails, the one on TTY1 will fail too. In `arch-chroot` you can try it only after the first start of the new system.

- **Your password is refused.** The console has its own keymap. Set the line `KEYMAP=` in `/etc/vconsole.conf` as root and restart. For German or French choose `de-latin1` or `fr-latin1`, because `de` and `fr` have no keys for letters such as `ü` and `é`. `--preflight` and the owner's install warn when the keymap differs from the keyboard layout they find for the desktop. They read only some desktop settings, so try the login even without a warning. If you type a disk password on a text screen at startup, that prompt can take over the new keymap when the boot image is rebuilt.
- **The number pad types no digits.** Switch on Num Lock or use the digits in the top row. A display manager may switch it on for you, the console does not.
- **The keyboard does not respond.** The console has no on-screen keyboard. A Bluetooth keyboard has to connect by itself after a restart. Test that too and keep a wired one at hand.
- **The screen stays dark.** Try the monitor that you will use at login, for example with the laptop closed in its dock. If only the built-in screen shows the prompt, open the laptop to log in.
- **You use a screen reader or a Braille display.** The console is silent until you set up [`espeakup` or `brltty`](https://wiki.archlinux.org/title/Install_Arch_Linux_with_accessibility_options). If the text login does not work for you, keep your display manager.

## Install from the AUR

```sh
yay -S lightxdm    # or: paru -S lightxdm
lightxdm-install   # as your regular user, not root
```

For zsh or fish, remove conflicting start commands first. The installer adds the start block to your login file unless the file or a parent is a symlink. For links [add the start block manually](startx-autologin.md#zsh-and-fish-users).

For [guided setup](cli-reference.md#install-a-desktop) use `lightxdm-install --guided` instead. If TTY1 uses systemd's usual password login, **the first install changes TTY1 for everyone who uses this computer**. It [shows your account name](startx-autologin.md#preset-user-type-only-your-password) and asks only for your password. Restart and [check the login](#check-the-login).

The [package](https://aur.archlinux.org/packages/lightxdm) installs scripts and templates in `/usr/share/lightxdm`, the README and license in `/usr/share/doc/lightxdm` and guides in `/usr/share/doc/lightxdm/docs`. Pacman tells you to run `lightxdm-install` as your regular user if lightXDM is not already set up. Its [update hook](#package-updates) can renew existing files.

**[Uninstall in every configured account](#uninstall) before `sudo pacman -R lightxdm`.** Removing the package alone leaves the setup in place.

| Command | Runs |
|---------|------|
| `lightxdm-install [options]` | `install.sh` with the same options as `bash install.sh` |
| `lightxdm-update [--dry-run] [--non-interactive] [--dotfile-updates <diff\|accept\|dismiss\|interactive>]` | `install.sh --update` with the [saved install choices](cli-reference.md#update) |
| `lightxdm-uninstall [--keyring-only] [--dry-run [--json]]` | `uninstall.sh` with the same options. It [asks for the `sudo` password](cli-reference.md#root-and-user-rules) where it needs root. A preview needs no `sudo` for readable files. |
| `lightxdm-autologin <user>`, `lightxdm-autologin --preset-user <user> [--picture <tux\|arch>]`, `lightxdm-autologin --disable [--require-password]`, `lightxdm-autologin --status [--json]` | `enable-autologin.sh`. A change asks for the `sudo` password. |

For Bash, install `bash-completion` or source `/usr/share/bash-completion/completions/lightxdm-install` and the other three loaders there. Zsh uses `/usr/share/zsh/site-functions/_lightxdm` with `compinit`. Fish uses `/usr/share/fish/vendor_completions.d/lightxdm-*.fish`.

All three complete options and `<a|b|c>` values for all four commands from `--help`, cached once per shell. They offer built-in and `~/.config/lightxdm/` desktop IDs for `--de`. For `--install-session` and `--from-session` they offer directories, `.desktop` files and names from the [system and user session directories](cli-reference.md#custom-sessions-and-templates).

Completion never runs `sudo`. It suggests accounts with a nonzero UID from `getent passwd`. For `lightxdm-autologin <username>` and `--preset-user` it also filters out shells named `nologin`, `false` or `git-shell` and non-portable names. If the lookup fails, Bash uses its own list and filters out only `root` and, for those two forms, non-portable names. **A suggested account can still fail the machine login owner check.**

### Package updates

On install and upgrade, pacman runs `/usr/share/libalpm/hooks/zzz-lightxdm-update.hook` late in the transaction. It checks the accounts listed by `getent passwd` plus the machine login owner, excluding root and shells named `nologin`, `false` or `git-shell`. Each account has a minute to renew its [login files](#configuration-lifecycle) with its own permissions.

The account must own and be able to read `install-choices`. The hook renews a file only if the recorded checksum matches an older bundled template, the desktop and mode match, the file has one link, no `*.lightxdm-new` waits and the session checks pass. It recognizes older zsh and fish blocks by checksum. It also renews a recognized older [preset user script](startx-autologin.md#preset-user-type-only-your-password) and keeps the picture.

Read all messages. Check the release notes even if the hook is silent. The hook never changes PAM, installs packages or records an owner. For those changes the machine login owner runs `lightxdm-update`.

| Message or part of a message | What to do |
|---|---|
| `renewed the login files of` or `renewed the TTY1 start script.` | Use the new files at the next login. |
| `some login files of` | As each named user, run `lightxdm-update --dry-run`. Finish any interrupted install, restore missing custom templates and check the [zsh or fish block](startx-autologin.md#zsh-and-fish-users) before running `lightxdm-update`. |
| `added` a file `10-lightxdm-prompt.conf` | Nothing: [TTY1 comes up sooner](startx-autologin.md#immediate-tty1-prompt) from the next start on. |
| `could not renew the files of the TTY1 login` | Run `lightxdm-update` as the machine login owner. |
| `no account is recorded as the machine login owner` or `has a keyring line of an older lightXDM` | From an older installation, [run the update in a terminal](#upgrading-an-existing-installation) as the account that set up lightXDM. **The old keyring line can accept a wrong password when no other rule decides.** |

The hook can time out or skip files. It silently skips launchers from your own templates, linked zsh or fish login files and unmounted homes. Run `lightxdm-update` when the home is available. [Maintain a start block behind a link yourself](startx-autologin.md#zsh-and-fish-users) when the release notes announce a change. A later template change can bring back the reminder for an edited file.

The [package hook](development.md#packaging-lint-and-fixtures) reads only the renewal process's exit code. Codes `64`, `65`, `66` and `67` mean no action, renewed, attention needed, or both renewal and attention needed. Other codes also prompt a reminder.

**Move personal commands outside [zsh and fish markers](startx-autologin.md#zsh-and-fish-users) before any manual update.** In a clone run `git pull` then `bash install.sh --update`. Add `--dry-run` to preview. [Review waiting templates](cli-reference.md#update) and read the final checks even on success.

To update only by hand, disable the renewal hook with the following commands. Each account then runs `lightxdm-update` after a package update.

```sh
sudo mkdir -p /etc/pacman.d/hooks
sudo ln -s /dev/null /etc/pacman.d/hooks/zzz-lightxdm-update.hook
```

After the renewal hook, `zzzz-lightxdm-login-check.hook` checks the machine login owner's next TTY1 login when a package transaction changes PAM, shared libraries, programs or session files. An update of lightXDM alone does not start it. If it says **the next login on TTY1 would fail**, repair the listed problem before logging out or restarting. The message names a missing PAM include, a required PAM module that cannot load, an unusable login shell, a launcher with a missing program, or a program that is there but cannot open. Run `lightxdm-install --doctor` as the owner to see which desktop program is missing.

A program cannot open when a library, or a version or function in it, is missing. This can happen when a mirror has only a part of an update. The message names the program with its package and what it lacks. When the library is there without that version, it names the package of the library too:

```
lightXDM: the next login on TTY1 would fail. Repair this before you log out or restart:
  kwin_wayland (kwin 6.8.4-3) needs Qt_6.12 of libQt6Qml.so.6, which qt6-declarative 6.11.1-1 does not have.
```

Here `kwin` needs a newer `qt6-declarative` than the installed one. Stay logged in and do one of these:

- Finish the update with `sudo pacman -Syu`. If the message comes again, the mirror may still not have all of it: put another one first in `/etc/pacman.d/mirrorlist` and run `sudo pacman -Syyu`.
- Go back to the earlier packages with [`lightxdm-install --undo-update`](startx-autologin.md#take-the-packages-back). Both hooks read `~/.lightxdm-state-home` as the account to find its custom state directory. When the login check finds a good login, the last line of the message names this command. Otherwise, use `sudo pacman -U /var/cache/pacman/pkg/<file>` with all packages of that update in one command, if they are still in the cache.
- Build a program again that you built yourself or installed from the AUR.

The check asks the dynamic loader about `agetty`, `login`, your login shell, the command in the launcher and the main programs of that desktop, such as the window manager and the panel. For an X11 launcher it also asks about `xinit` and the X server, unless `~/.xserverrc` chooses the server. It starts none of them and does not check plugins. `lightxdm-install --doctor` runs the same check and names the first of these programs. When a package changed since the last good login, it names `--undo-update` too.

The check is read-only and prints no diagnostic when it finds no problem. It needs the owner record and the account. PAM and the login shell are checked even when the home directory does not answer. A paused, unreadable or invalid launcher gives no desktop diagnostic. When the check of the programs takes longer than ten seconds, it says nothing about them. A program is missing when its full path is gone, or when the transaction removed a command that is now neither on the system path nor in the owner's `~/.local/bin`. These commands disable the check independently.

```sh
sudo mkdir -p /etc/pacman.d/hooks
sudo ln -s /dev/null /etc/pacman.d/hooks/zzzz-lightxdm-login-check.hook
```

**When the desktop no longer works after a package update**, `lightxdm-install --undo-update` takes the packages of the repositories back to the versions of your last good login on TTY1, all in one pacman transaction. Look at the list with `--dry-run` first. [Take the packages back](startx-autologin.md#take-the-packages-back) says when it helps and what it leaves alone. The next `sudo pacman -Syu` brings the newer versions again. To keep a single package back, add it to `IgnorePkg` in `/etc/pacman.conf` instead.

### Updating the PAM login file

A util-linux update can leave `/etc/pam.d/login.pacnew`. The package hook `/usr/share/libalpm/hooks/lightxdm-login-pacnew.hook` prints a reminder if `/etc/lightxdm/pam-keyring` or `/etc/lightxdm/gnome-session-type.conf` also exists, or if the login file holds the lines of [`--disk-password on`](startx-autologin.md#one-password-for-the-disk-and-the-desktop). It changes nothing.

**Compare `/etc/pam.d/login` with `/etc/pam.d/login.pacnew` yourself.** Preview as the machine login owner. Without a saved desktop add `--de <id>`. To keep unlock off add `--no-keyring`, especially if the desktop differs from the saved one. In a clone substitute `bash install.sh` for `lightxdm-install`.

```sh
lightxdm-install --pam-only --take-pacnew --dry-run
```

The preview checks these conditions. It can refuse takeover if it cannot read a file.

- The original `/etc/pam.d/login.lightxdm.bak` must exist. After removing lightXDM's exact keyring lines and complete four-line GNOME blocks, the current file must match that backup or the packaged checksum recorded in `/etc/lightxdm/pam-login-base`.
- The `.pacnew` must be a regular file, not a symlink. It needs an active authentication rule and the owning package's `sha256digest` from pacman's local `mtree` database.
- **The original backup may already contain local rules.** When only the backup matches, lightXDM checks module names and include targets, except the keyring module it will restore. **You can lose changes to rule order, controls, module paths and options even if the check succeeds.**

A successful preview shows the planned replacement and PAM changes. If the eligibility check fails, lightXDM suggests a manual merge. Any diff compares the backup with the current file stripped of lightXDM's lines.

To accept the packaged file after a successful preview, **repeat the same command, removing only `--dry-run`**. Do not edit the file during takeover. Changes after the rollback copy can be overwritten.

Takeover restores GNOME's block when needed. For a matching saved desktop it keeps unlock off if you saved `--no-keyring` or have neither rules nor a backend record. Saved choices then stay unchanged. **To keep unlock off, skip the printed command to enable it.** An explicit custom `--keyring` enables unlock.

**Rollback.** lightXDM stages a copy of the active file, verifies its checksum against the initial read and saves it as `/etc/pam.d/login.lightxdm-pre-pacnew` with the original mode and owner. A mismatch stops the takeover before replacing the login file or an earlier rollback copy.

- Failure of the authentication check after replacement triggers a restore. On a later failure or interruption, lightXDM also tries to restore `pam-keyring`, `pam-login-base`, `gnome-session-type.conf` and the previous rollback copy. **Check warnings. Saved keyring choices are not rolled back.**
- If restoring the login file fails, the command stops and names the `.pacnew`, the rollback copy and any earlier copy at `/etc/pam.d/.lightxdm-pre-pacnew-prev.XXXXXX`. The PAM records stay as the run left them.
- If only deletion of the `.pacnew` fails, the new login file and the `.pacnew` both stay.

**If the preview refuses takeover or you need local changes**, merge by hand with `pacdiff` or another tool. Keep your rules. Then as owner run `lightxdm-install --pam-only --de <id>`. Add `--keyring gnome` or `--keyring kwallet` for a custom backend, or `--no-keyring` to keep unlock off.

If you accepted the packaged file unchanged by hand, run `lightxdm-update` or `bash install.sh --update` as the owner. After either kind of merge, check the result with `lightxdm-install --doctor` or `bash install.sh --doctor`. **If the merge dropped the two lines of [`--disk-password on`](startx-autologin.md#one-password-for-the-disk-and-the-desktop), turn it on again yourself.** Nothing else records that setting, so no report can miss it.

Updates normally preserve removed or commented lines. They recognize a replacement if the file has no line of lightXDM, pacman sees an unmodified file, its checksum differs from the backup and recorded base, and the package log allows for a merge. Restoration records the new base. Restoring keyring lines requires a matching backend record and unlock enabled.

The check uses pacman's log (`${PACMAN_LOG_FILE:-$(pacman-conf LogFile)}`) and the file's change time. It looks for a `.pacnew` entry since the last setup. If the log covers that period but shows none, a package transaction close to the file change suggests an ordinary upgrade.

**Check for mistakes in either direction.** A `.pacnew` already waiting at installation predates that period. A util-linux transaction logged within a minute after your merge, or a later release replacing the unchanged file before `--update`, can then make the merge look like a deliberate removal. Use the suggested `--pam-only` command. If you removed rules after merging, an update can put them back. A later `chmod`, `chown`, ACL change or backup restore can have the same effect. Use [`--keyring-only`](#uninstall) to remove managed keyring lines and their record.

## Machine login ownership

### Upgrading an existing installation

If `/etc/lightxdm/owner-uid` is missing, run `lightxdm-update` in a terminal as the account that set up lightXDM. In a clone, run `git pull` and then `bash install.sh --update`. A package upgrade alone cannot identify the owner. The question requires saved choices and no unfinished switch to another desktop.

Confirm only if this account set up the login. The update accepts `y`, `Y`, `yes` and `YES`. It records the machine login owner with `sudo` and updates the shared settings. Any other answer leaves the question for the next update. A preview, `--non-interactive` or redirecting input or standard error skips the question.

Until an owner is recorded, the following restrictions apply.

- `lightxdm-update` refreshes only your home files. It skips PAM and other shared settings and warns about an old GNOME Keyring line that can accept a wrong password.
- **If `lightxdm-uninstall` finds shared login settings, it stops before changing anything.** Use `--set-owner` first. Without root, if it finds none or cannot tell, it removes only your home configuration without asking for `sudo`.
- lightXDM refuses `--pam-only`, `--login-mode`, and requests to enable or disable autologin with standalone `lightxdm-autologin`.

You can also assign the owner explicitly. From the account that set up lightXDM, replace `<user>` with its login name and preview first. In a clone substitute `bash install.sh` for `lightxdm-install`.

```sh
lightxdm-install --set-owner <user> --dry-run
sudo lightxdm-install --set-owner <user>
```

Once recorded, the owner stays in place through routine upgrades. To transfer ownership, run the same `sudo` command with the new owner's login name. The command also makes `/etc/lightxdm` and the record readable to all users and repairs the lock if needed. This restores access after an older install with a strict `umask`.

The new owner inherits the original PAM backup, the current login on TTY1 and the display manager records. Choose `--password-login` or `--no-keyring --autologin` during the new owner's install to set the login mode explicitly.

**For 1.1.0 and older**, also make these checks.

- Check both old `optional` keyring `auth` rules. **The GNOME Keyring rule can accept a wrong password if no other rule decides.** The owner's install, `--update` or `--pam-only` can replace a rule for the chosen backend if the backup proves lightXDM added it.
- With unlock turned off, remove lightXDM's lines with `bash uninstall.sh --keyring-only` or `lightxdm-uninstall --keyring-only`.
- **Run `--doctor` and inspect `/etc/pam.d/login` yourself.** Only the old GNOME rule gets a diagnostic. Replace any remaining old lightXDM `auth` rule you need with `auth       [default=ignore]   pam_gnome_keyring.so` or `auth       [default=ignore]   pam_kwallet5.so`.
- Refresh the [TTY1 start block](startx-autologin.md#updating-an-old-start-block), [custom Wayland templates](#session-files-and-backups) and [imports with several desktop names](#gnome-session-requirements).

From an older GNOME import without its PAM block, run `bash install.sh --fix` as the machine login owner to restore the [GNOME session type](#gnome-session-requirements).

From an older installation with a custom state directory but no `~/.lightxdm-state-home`, [pass the original directory to uninstall](#uninstall).

To downgrade, [uninstall in every account](#uninstall) while the newer version is installed. Then install the older version and run its `lightxdm-install`. **An older uninstaller leaves behind changes it does not recognize** in `/etc/pam.d/login` and your shell's login file. If this happens, reinstall the newer version and run its uninstaller.

### Shared login settings

The first full install on a clean machine records the desktop account's UID in the root-owned `/etc/lightxdm/owner-uid`. This machine login owner manages PAM, TTY1 login and display managers. The owner's commands use `/etc/lightxdm/lock` to prevent concurrent changes. Only the owner and root can open it. The package hook can renew the preset user script outside this lock. Preview ownership and changes with `lightxdm-install --de <id> --dry-run` or `lightxdm-update --dry-run`.

If you reinstall Arch Linux and keep your home folder, the machine counts as clean when no shared lightXDM settings, records or backups remain. A leftover `10-lightxdm-prompt.conf` alone does not prevent a first install. Run the full install again, because `lightxdm-update` does not reinstall missing desktop packages or disable display managers. `lightxdm-install --preflight` names the command with your saved choices. For a custom session, install its packages first.

Other accounts can set up installed desktops and update home files. They skip packages and shared settings. Automatic unlock requires matching PAM rules. The summary warns about a pause, an unclear launcher or [GNOME's block](#gnome-session-requirements) serving another account. **Test your locker.** Setup warns about GNOME and [light-locker](#screen-locking-with-light-locker) only.

A successful [full uninstall](#uninstall) releases the UID. A failed rollback keeps it for a retry. With an explicit `TARGET_HOME`, shared rollback requires a home belonging to the owner. Root can perform that rollback on the owner's behalf.

Run `bash install.sh --preflight` in the target account. It identifies the enabled display manager, matching autologin account and current session. If another account owns the login or an older setup lacks an owner, only home files change. Then `--guided` skips login and keyring choices. It lists a matching session first. Unsafe home or state directories block setup. For a home-only X11 install, have `startx` and an X server available before running the suggested command.

Explicit PAM and login-mode changes require the owner, including `--pam-only`, `--login-mode`, and standalone `lightxdm-autologin`. GNOME's TTY1 session-type block applies to one account. Transfer ownership before setting up that block for another account.

## Quick Install (Arch Linux)

```sh
# Clone and run the installer as your regular user
cd ~
git clone https://github.com/eserlxl/lightXDM.git
cd lightXDM
bash install.sh
```

For zsh or fish, remove conflicting start commands first. The installer adds the start block to your login file unless the file or a parent is a symlink. For links [add the start block manually](startx-autologin.md#zsh-and-fish-users).

Inside `arch-chroot` before the first boot of a new system, switch to your user first with `su - <user>`. lightXDM checks the TTY1 login in the unit files on disk because systemd has not loaded them yet.

Without options the installer detects your desktop or asks which to install, and only then for your password. To choose a different setup, use **one** of these commands in place of `bash install.sh`. [Guided setup](cli-reference.md#install-a-desktop) runs `--preflight` before asking for `sudo`.

```sh
bash install.sh --guided                           # answer a few questions and see the plan first
bash install.sh --dry-run                          # preview the install without sudo or changes
bash install.sh --de i3                            # choose the desktop yourself
bash install.sh --no-keyring --autologin --de i3   # log in on TTY1 without a password (no keyring unlock)
bash install.sh --install-session sway             # requires an installed sway.desktop entry
```

### Check the login

Restart and log in on TTY1. Logging out is enough only if no display manager was running.

After the next login, run `lightxdm-install --verify-session` in a desktop terminal. For a clone use these commands.

```sh
cd ~/lightXDM                      # the folder of the clone
bash install.sh --verify-session
```

Check TTY, session type, keyring, power-off authorization and displays for GPG and user services. **`skip` means unverified even on exit 0.** For display mismatches add [`--sync-env`](cli-reference.md#check-the-setup) to repair the running session.

If the desktop fails, log in on a free console (Ctrl+Alt+F2 or Ctrl+Alt+F3). **Even after a successful login**, run `lightxdm-install --doctor` or `bash install.sh --doctor` in the clone to check login files, PAM and the next boot. See [Recovery](startx-autologin.md#recovery).

### Options

The [CLI reference](cli-reference.md) describes each option in full.

| You want to | Options |
|---|---|
| install a desktop, preview an install or run it unattended | [`--guided`, `--de`, `--dry-run`, `--list-packages`, `--no-packages`, `--non-interactive`](cli-reference.md#install-a-desktop) |
| choose who owns the machine login | [`--set-owner`](cli-reference.md#install-a-desktop) |
| choose keyring unlock, password login (with or without the user name), disk password reuse, remote locked Plasma start or autologin | [`--keyring`, `--no-keyring`, `--autologin`, `--password-login`, `--picture`, `--disk-password`, `--start-locked`, `--login-mode`](cli-reference.md#login-and-keyring) |
| put lightXDM's lines back into `/etc/pam.d/login`, or take over its `.pacnew` | [`--pam-only`, `--take-pacnew`](cli-reference.md#login-and-keyring) |
| set up a desktop that is not built in, or edit a session template | [`--list-sessions`, `--install-session`, `--init-template`, `--from-session`, `--wayland`, `--uwsm`](cli-reference.md#custom-sessions-and-templates) |
| check the setup, the keyring or the running session | [`--preflight`, `--status`, `--doctor`, `--check-keyring`, `--verify-session`, `--sync-env`, `--session-log`, `--json`](cli-reference.md#check-the-setup) |
| apply a newer lightXDM | [`--update`, `--dotfile-updates`](cli-reference.md#update) |
| take the packages back after an update that broke the desktop | [`--undo-update`](cli-reference.md#update) |
| repair broken files or lift a crash-loop pause | [`--fix`, `--recover`, `--resume-autostart`](cli-reference.md#repair) |
| start the desktop from zsh or fish, or change how TTY1 starts it | [`--setup-shell`, `--shell-snippet`, `--autostart-delay`, `--crash-window`, `--session-journal`](cli-reference.md#tty1-start-block-and-settings) |
| set up the passphrase prompt of `gpg-agent` | [`--setup-gpg`, `--gpg-ssh`, `--gpg-replace-pinentry`](cli-reference.md#gpg-agent) |

`bash install.sh --help`, `bash uninstall.sh --help` and `bash enable-autologin.sh --help` print a short list and change nothing. `bash enable-autologin.sh --status [--json]` and `bash uninstall.sh --dry-run [--json]` (also with `--keyring-only`) show the autologin state and what an uninstall would do, without changes.

## What the installer does

The installer detects built-in desktops by their installed packages. With one match it selects that desktop. With several matches it asks which to configure. With none it asks which to install. Both questions also offer ready sessions of other window managers, such as Sway. They come before the password, and `q` stops with nothing changed. Pass `--de <id>` to choose a [supported desktop](features.md#multi-desktop-environment-support) yourself.

Before choosing GNOME, read its [session requirements](#gnome-session-requirements). **GNOME cannot lock the screen without GDM.** On X11, [light-locker works only under LightDM](#screen-locking-with-light-locker).

For the machine login owner, a full install requests the [desktop packages](#dependencies) unless you pass `--no-packages`. Packages that are installed already stay as they are, and `--dry-run` names the missing ones. It then checks the launcher, copies the [login files](#configuration-lifecycle), adds the [start block](startx-autologin.md#zsh-and-fish-users) for a zsh or fish login shell, configures [PAM](#keyring-unlock) and hands the next boot to TTY1. If TTY1 uses systemd's usual password login, the first install also makes it [show the Arch Linux logo and ask only for the password](startx-autologin.md#preset-user-type-only-your-password) of this account. Other accounts log in on Ctrl+Alt+F2.

**Changes made without asking.** An install and its preview say when a display manager logs you in without a password today, because TTY1 will ask for it. They also say when the command leaves out an option that your last install of the same desktop saved, and name the option that keeps it. The first install says when it leaves a login of your own on TTY1 as it is.

**Launcher checks.** Before copying login files or changing PAM or display managers, the installer checks the launcher. Adopting a waiting launcher runs the same checks. The syntax check runs before the package step. It reads a launcher without a `#!` line as Bash and skips one that names another interpreter than `sh` or Bash. The program check runs after the package step. It looks up a literal executable by absolute path or on `PATH`, including `~/.local/bin`.

It reads the last recognizable unindented `exec`, including after literal assignments such as `MOZ_ENABLE_WAYLAND=1 QT_QPA_PLATFORM="wayland" exec gnome-session`. It skips lines assigning `PATH` and checks explicit targets of `plasma-dbus-run-session-if-needed` and `uwsm start`. **Check script arguments yourself.** Finding `bash` does not prove its script exists. An interpreter can run a readable script with mode `644`. **X11 requires `startx` and an X server.** Even an empty readable `~/.xserverrc` passes the server check. Check that yours starts a server.

**Home directory.** The real home must belong to the user. lightXDM follows a symlinked home only when root alone controls the path. Root must own the directory holding each link, each directory reached through `..`, the parent of the real home and all their ancestors. None may be writable by group or others.

This applies to install (including `--dry-run`), `--update`, `--undo-update`, `--recover`, `--resume-autostart`, `--fix`, `--install-session`, `--init-template`, `--dotfile-updates`, `--setup-shell`, `--setup-gpg`, `--autostart-delay`, `--crash-window`, `--session-journal` and `uninstall.sh`. They work in the real directory. It also maps `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, `XDG_DATA_HOME` and `GNUPGHOME` paths under the link to that directory.

An unsafe link stops setup before `sudo` or any write. The error names the directory or owner at fault. `--preflight` treats it as a blocker and `--doctor` reports `Home directory: FAIL`. To use the real directory directly, log the user out and run `usermod -d <real-home> <user>` as root.

The installer adds no Polkit rule. See [power actions and rules left by older versions](polkit-support.md#-power-actions-use-systemds-defaults).

**TTY1 and display managers.** If `getty@tty1.service` is persistently masked or disabled, setup of the shared login stops before any changes, even with `--dry-run`. The owner can run `sudo systemctl unmask getty@tty1.service` or `sudo systemctl enable getty@tty1.service` and retry. Home-only installs and `--update` leave the getty alone and continue.

Before disabling a display manager for TTY1 password login, the installer and `--fix` require an active authentication rule in `/etc/pam.d/login` independent of the keyring, even with `--no-keyring`. If the file is missing, empty or lacks that rule, the graphical login stays enabled. **Your home files may already have changed.** Run `--preflight` to check the login stack before shared setup. Restore the login file and repeat the command. A preview stops on the same problems and reports `unknown (needs root)` for an unreadable file. It skips the check for autologin unless you request `--password-login`.

The owner's install checks SDDM, LightDM, GDM, LXDM, `ly@tty1` and the target of `display-manager.service`. It disables enabled units for the next boot and records them for [uninstall](#uninstall). Other Ly instances stay unless the alias points there.

For a unit linked from outside systemd's unit directories with `systemctl link` or `systemctl enable /path`, lightXDM records the unit name and external target, disables the unit and links the file back. If linking fails, the install stops and keeps the record for rollback. If `systemctl link` cannot restore the link because its target is itself a link or has a different unit name, the install and `--fix` stop before disabling the manager.

The install and `--fix` also stop before changes if `display-manager.service` would still start at boot or disabling the manager would destroy a link that uninstall cannot restore. The install checks this before asking for `sudo`.

- A non-empty unit file of its own, a link to an external unit or a link to an unmasked internal unit can start at boot without an enabled manager behind it. A mask for this boot only counts as unmasked.
- A link to an external file other than the unit's own, or to a linked unit whose target is another link, cannot be restored.
- A linked unit named `display-manager.service` itself would start again through `graphical.target` as soon as it was linked back.

Follow the printed command to move the file aside or unmask a stock display manager masked only for this boot. `--preflight`, `--doctor` and `--dry-run` also report these problems.

**An update leaves a display manager you enabled again running.** It names the `sudo systemctl disable` command and, for an external unit, the `sudo systemctl link` command to restore the link. Correct an unsuitable link first or follow the advice to move `display-manager.service` aside. Only managers recorded by an install or `--fix` are candidates for [rollback](#uninstall).

### Custom sessions

Install the session programs and dependencies first. Choose the keyring before installing. **Setup warns about a missing PAM module but can finish without working unlock.** With the package substitute `lightxdm-install` for `bash install.sh`.

- For GNOME Keyring, install `gnome-keyring`. Add `--keyring gnome` if your session starts Plasma.
- For KWallet, install `kwallet-pam`. Add `--keyring kwallet` unless your session starts Plasma. **KWallet stays locked until the session runs `/usr/lib/pam_kwallet_init`.** Follow the [Sway or X11 example](kwallet-autounlock.md).
- To skip keyring setup, add `--no-keyring`. **[Existing keyring lines can remain active](#keyring-unlock).**

**Install from a session entry.** Run `bash install.sh --list-sessions`. For a ready entry, use its `install:` command, for example `bash install.sh --install-session sway` for an installed `sway.desktop`. It implies `--no-packages`. A compatible existing template takes precedence over the entry. To edit first, use its `init:` command, then install the edited template as below. See [import rules](cli-reference.md#custom-sessions-and-templates) for naming conflicts and `--uwsm`.

For your own template, choose an ID made of lowercase ASCII letters, digits, `_` and `-` with no leading hyphen. Keep only one of `~/.config/lightxdm/.wayland-session-<id>` and `~/.config/lightxdm/.xinitrc-<id>`. If both exist, setup stops before making changes and names both files.

**Or create a template by hand.** For Sway, create the Wayland template, edit it and run the install command once with your keyring choice.

```sh
bash install.sh --init-template --wayland --de sway
# Edit ~/.config/lightxdm/.wayland-session-sway as needed.
bash install.sh --de sway
```

For X11, run `bash install.sh --init-template --de dwm`, edit the template, then run `bash install.sh --de dwm`. Both imply `--no-packages`. All nine built-in IDs already have a session type and refuse `--init-template --wayland`. See [launcher checks](#what-the-installer-does) before installing.

**Repeat a non-default `--keyring` choice on every full reinstall.** Custom sessions that start Plasma default to KWallet. Other custom sessions default to GNOME Keyring. Repeat `--no-keyring` if you chose it. For routine upgrades use [`--update`](cli-reference.md#update).

A new custom Wayland template has mode `755`. It sets `DESKTOP_SESSION` and `XDG_CURRENT_DESKTOP` to the ID, sets `XDG_SESSION_TYPE=wayland` and sources `~/.gpg-agent-gnome` if present. The default command is `exec <id>`. Edit it if needed, for example `exec Hyprland` for `hyprland`. Imports use `Exec` with its arguments and any `DesktopNames` from the entry.

Normally the template reads [session variables](#session-files-and-backups) and uses `dbus-update-activation-environment --systemd` when available to pass those three variables and any `SSH_AUTH_SOCK` to D-Bus and systemd user services. `--uwsm` skips both steps and prefixes the ID or imported command and arguments with `exec uwsm start --`. An imported `uwsm start` also skips both steps.

**If you use `gpg-agent` for SSH and your compositor skips XDG autostart, add `gpg-connect-agent updatestartuptty /bye` to its startup.** Without [this refresh](gpg-agent.md#how-it-works), SSH passphrase prompts can appear on TTY1. Also arrange [Polkit agent startup](polkit-support.md#-manual-polkit-agent-startup).

### Configuration lifecycle

| When | What changes |
|---|---|
| First install | The installer copies `~/.bash_profile`, a [session launcher](#session-files-and-backups) (`~/.xinitrc` or `~/.wayland-session`) and the [GPG helper](gpg-agent.md#how-it-works). The GPG autostart entry goes under an absolute `XDG_CONFIG_HOME` or defaults to `~/.config/autostart/lightxdm-gpg-agent-tty.desktop`. |
| Before replacement | lightXDM saves the first unfamiliar original as `*.lightxdm.bak` or marks absence with `*.lightxdm.absent`. It can replace or remove recognized shipped copies without a backup. |
| During setup | `install-pending` records the desktop, update flag, start time and whether this is the first install, if writable. `installed-dotfiles` records paths and checksums. `installed-shell-hooks` records non-default zsh and fish paths. |
| After setup | `install-choices` in the [state directory](#uninstall) records the desktop, package and keyring choices and any package list. A successful run tries to clear `install-pending`. |
| Each start on TTY1 | `startx-attempts` counts the starts for the [crash pause](startx-autologin.md#why-automatic-startup-pauses). With the package, `logins` records the [last good login](startx-autologin.md#when-the-desktop-did-not-come-up) and the starts since then. Both are in the state directory. |
| Shared login | The [machine login owner](#shared-login-settings) controls PAM, TTY1 and display managers. Under `/etc/lightxdm`, `owner-uid` identifies that account, `pam-keyring` records the backend, `pam-login-base` identifies the packaged login file and `disabled-display-managers` records what to restore. Preset-user and autologin modes also write `/etc/systemd/system/getty@tty1.service.d/lightxdm-autologin.conf` and `10-lightxdm-prompt.conf`. With [`--disk-password on`](startx-autologin.md#one-password-for-the-disk-and-the-desktop), lightXDM adds two lines at the top of `auth` in `/etc/pam.d/login`, writes `/etc/initcpio/hooks/lightxdm`, `/etc/initcpio/install/lightxdm` and `/etc/mkinitcpio.conf.d/lightxdm.conf` on busybox `encrypt` systems, and records the first prompt's outcome in `/run/lightxdm-disk-password`. Before replacing any of the three hook files it saves edits as `<file>.lightxdm-edited`. |
| Repeat install or recovery | **The installer replaces edited login files.** It saves distinct later edits as `*.lightxdm-edited`, then numbered copies. |
| [Package update](#package-updates) | The hook renews older unedited copies of bundled templates and unedited managed shell blocks. It skips launchers made from your templates. |
| [Manual update](cli-reference.md#update) | `--update` renews unchanged copies whose text or mode differs from the current template, including copies from your templates. Beside edited files it offers `*.lightxdm-new` for template text it has yet to install or offer. It **replaces entire [managed shell blocks](startx-autologin.md#zsh-and-fish-users)** when they differ from the current blocks. |
| [Uninstall](#uninstall) | The uninstaller restores available originals, removes files lightXDM added and [keeps your templates, settings and saved edits](#what-uninstall-keeps). |

**How `--update` recognizes edits.** It compares a file with the current template, then its recorded checksum, or older bundled templates if no checksum was recorded. Reverting a recorded launcher to a different older version or removing execute permission from `~/.wayland-session` counts as an edit. Files known to have been installed and then removed stay out. The update prints a command to restore a removed file. It can still create a file that was never installed.

A changed user template replaces an unchanged launcher. Edits and symlinks stay. Compare waiting copies with the printed `diff -u` command. For links to current text, `--update` removes an obsolete waiting copy unless the link points to it. It warns if an executable `~/.wayland-session` hides X11 or an edited Bash start line blocks startup.

**Keep track of edits to waiting files.** Before replacing or removing one, an install, update, recovery or repair saves your changes as `<file>.lightxdm-new.lightxdm-edited`, then `.1`, `.2` and so on. Uninstall leaves edited waiting files in place. See [review and adoption](cli-reference.md#update).

### Session files and backups

On TTY1, an executable `~/.wayland-session` takes precedence over `startx`. See the [desktop table](features.md#multi-desktop-environment-support) for the last command of each template.

**X11 setup removes `~/.wayland-session` so `startx` can run.** This includes edited files and files from other software. [Backup rules](#configuration-lifecycle) apply. Uninstall restores `~/.wayland-session.lightxdm.bak` if available and keeps `~/.wayland-session.lightxdm-edited*` copies.

Keep your own settings outside files that a [repeat install replaces](#configuration-lifecycle).

- Put shell settings in `~/.bashrc`. Terminals and other Bash logins read it, but on TTY1 the desktop starts first. Once `~/.bash_profile` exists, Bash skips `~/.bash_login` and `~/.profile`.
- Edit your session template in `~/.config/lightxdm/` for desktop settings. It overrides the bundled one and lightXDM never overwrites it. For a new built-in override or custom X11 template use `bash install.sh --init-template --de <id>`. For [custom Wayland](#custom-sessions) add `--wayland` or repeat the original import. Reinstall with your package and keyring choices.
- X11, Budgie and custom Wayland templates without uwsm load `~/.config/environment.d`, or `environment.d` below an absolute `XDG_CONFIG_HOME`, through systemd's `30-systemd-environment-d-generator` when available. They preserve `DISPLAY`, `XAUTHORITY`, `WAYLAND_DISPLAY` and `IFS`, then set the session variables. X11 launchers also source `~/.xprofile`, which can override them.

For custom Wayland templates from **1.1.0 and older**, add display-variable checks and the activation update yourself or save your edits, move the template aside and recreate it as above. Reapply edits and reinstall.

**Restore missing custom templates before `--update`.** Keep your own backup. If a launcher is the last recorded copy of a deleted template, installation, `--update` and uninstall save it as `*.lightxdm-edited*` before replacement or removal. Recreating the saved desktop's template with `--init-template` saves it too. A backup or another template with that text suffices.

If neither launcher nor saved template sets `DESKTOP_SESSION`, the check compares the text from the last `exec` onward, or the whole script without `exec`. A different command gets a saved copy. A trailing comment alone does not when both commands are unquoted final lines without backslashes.

### What the display manager did

Moving from a display manager changes five parts of the login.

- **Choosing a desktop.** TTY1 has no session chooser. To switch, run `bash install.sh --de <id>` or follow the [custom session steps](#custom-sessions) and log in again. Repeat your keyring choice. An executable `~/.wayland-session` takes precedence over `startx`.
- **Language in GNOME.** GNOME's settings save the language of your account for the display manager. They change the system's language too only when the computer has a single account and it is an administrator. Otherwise put your language into `~/.config/locale.conf`, for example `LANG=tr_TR.UTF-8`, and log in again.
- **Switch User** needs a display manager. Have the second account set up its desktop first. Log in on a free console (Ctrl+Alt+F2 or Ctrl+Alt+F3) and type `startx` for X11 or `~/.wayland-session` for Plasma, Budgie or a custom Wayland session. Ctrl+Alt+F1 returns to TTY1. GNOME requires TTY1.
- **Commands that set up the screen**, such as `xrandr` lines in SDDM's `Xsetup` or LightDM's `display-setup-script`, belong in `~/.xprofile` for an X11 desktop.
- **Idle actions on Plasma.** Use Plasma's own power settings and leave `IdleAction=` and `StopIdleSessionSec=` in `/etc/systemd/logind.conf` alone. systemd does not notice there that you use the keyboard and mouse, so it would suspend the computer or end your session while you work.

### Screen locking with light-locker

**light-locker locks the screen only under LightDM.** It needs the session LightDM registers (`XDG_SESSION_PATH`). Without it, light-locker exits when the desktop starts. XFCE's lock action (`xflock4`) can fall back to it.

On X11, use `xfce4-screensaver` on XFCE, `mate-screensaver` on MATE or `xscreensaver` elsewhere. Cinnamon already depends on `cinnamon-screensaver`. On XFCE a `/general/LockCommand` that runs `light-locker-command --lock` still overrides the new locker. Clear it with `xfconf-query -c xfce4-session -p /general/LockCommand -r`. Rebind any shortcut for `light-locker-command` to `xflock4`.

When light-locker is installed, `--preflight`, `--guided` and `--doctor` show a note for X11 desktops other than Cinnamon. The install summary and each update also warn. Wayland sessions need their own lockers. See the GNOME limitation below.

### GNOME session requirements

**GNOME cannot lock the screen without GDM.** GNOME shows “Screen Lock disabled — Screen Locking requires the GNOME display manager”. lightXDM disables GDM, so choose GNOME only if you accept this limitation.

For the stock Wayland `gnome.desktop`, use `--de gnome`. [Import options](cli-reference.md#custom-sessions-and-templates) explain when the entry selects the built-in desktop and when it creates a custom launcher.

A Wayland variant such as GNOME Classic keeps its own command and arguments with either `--install-session` or `--init-template --from-session`. lightXDM recognizes a launcher that starts `gnome-session` or an imported entry whose first `DesktopNames` value is `GNOME` or `GNOME-Classic`. The template exports all names joined with colons (`GNOME-Classic:GNOME`) so GNOME's own applications and portals work in the variant.

For entries with several desktop names imported by **1.1.0 and older**, edit the template to include all names or save your changes, move it aside and import again. Reinstall the session to use the new file.

A finished custom install that needs the GNOME block records `gnome_session_type=1` alongside its desktop ID in `install-choices`. Both `--update` and `--fix` can then use the requirement after the original desktop entry is gone.

GNOME Shell runs as a systemd user service and needs a logind session of type `wayland`. A getty login normally creates a `tty` session. For the machine login owner, the installer inserts the following block before the first session line in `/etc/pam.d/login`, with the owner's username in place of `<owner>`.

```text
# lightXDM: GNOME on TTY1 needs a wayland session type (uninstall.sh removes this)
session    [success=2 default=ignore] pam_succeed_if.so quiet tty notin tty1:/dev/tty1
session    [success=1 default=ignore] pam_succeed_if.so quiet user != <owner>
session    optional   pam_env.so readenv=0 user_readenv=0 conffile=/etc/lightxdm/gnome-session-type.conf
```

The first two rules skip the environment setting for other TTYs or users. `/etc/lightxdm/gnome-session-type.conf` sets `XDG_SESSION_TYPE DEFAULT=wayland` for the owner's TTY1 login, including with `--no-keyring`. Other accounts can install their own launchers. Only the machine login owner can configure this PAM block.

If you rename that account, run `bash install.sh --login-mode <password|preset-user|autologin>` again with the mode you use, and with `--no-keyring` for the first two if you chose that. It puts the new name into the block and into the TTY1 login.

When the owner's `--update` preserves an edited or deliberately removed PAM block, it skips repairs to `/etc/lightxdm/gnome-session-type.conf`. Otherwise it keeps edits to a readable regular file, replaces a symlink or root-only file and restores missing settings. **Repair a damaged PAM block first or remove only its lightXDM lines by hand.** For built-in GNOME, `bash install.sh --pam-only --de gnome --no-keyring` then restores the block and shipped settings. It saves readable edits as `/etc/lightxdm/gnome-session-type.conf.lightxdm-edited`, then numbered copies.

Switching to a desktop that needs no block removes the block and settings, saving readable edits first. A full owner uninstall stops for a damaged block. Otherwise it removes the managed block and keeps the settings file if a surviving rule uses it. `uninstall.sh --keyring-only` keeps both.

Before removing an edited regular settings file, the full uninstall saves it as `/etc/lightxdm/gnome-session-type.conf.lightxdm-edited`. A different earlier copy gets a number. **If saving fails, uninstall stops before changing the login file or its backup.** A symlink is removed without copying its target.

### Login Modes

The first install sets up a preset user with the Arch Linux logo if TTY1 uses systemd's usual password login. The owner can choose another login with `--guided`, `--password-login` or `--no-keyring --autologin`. Read [login modes and switching commands](startx-autologin.md#keyring-unlock-trade-off) first. **Without a password PAM cannot unlock the keyring or an encrypted `systemd-homed` home.**

### Keyring unlock

Before editing `/etc/pam.d/login`, lightXDM saves a one-time backup at `/etc/pam.d/login.lightxdm.bak`. It appends the missing `auth` and `session` lines for `pam_kwallet5.so` on Plasma, for a [custom session that starts Plasma](cli-reference.md#login-and-keyring) unless you choose `--keyring gnome`, and for custom sessions with `--keyring kwallet`, or `pam_gnome_keyring.so` elsewhere. The `auth` line uses `[default=ignore]` so the keyring cannot decide whether the login succeeds.

`--no-keyring` adds no keyring lines. [GNOME's session-type block](#gnome-session-requirements) still applies. Switching backends replaces only exact lines the backup shows lightXDM added. [Updates](cli-reference.md#update) refresh old lines of the selected backend only.

**Skipping keyring setup alone leaves existing lines active, even with `--autologin`.** To remove lightXDM's lines, use [`--keyring-only`](#uninstall), install with `--password-login --no-keyring` or switch an existing setup with [`--login-mode autologin`](startx-autologin.md#keyring-unlock-trade-off).

**A fingerprint, security key or face scan can leave the keyring locked.** A `pam_fprintd.so`, `pam_u2f.so` or `pam_howdy.so` rule can finish authentication before the keyring sees the password. Skip the scan and type the password on TTY1, or unlock the keyring in the desktop.

`--doctor` checks `/etc/pam.d/login` and included stacks for these rules. When configuring PAM unlock, an install, `--pam-only`, `--login-mode password` or `--fix` prints a note in a preview and a warning in a live run.

In a desktop terminal run `bash install.sh --check-keyring auto` without `sudo`. See [backend selection and exit codes](cli-reference.md#check-the-setup), [password changes](startx-autologin.md#keyring-unlock-trade-off) and [KWallet startup](kwallet-autounlock.md).

On uninstall, lightXDM removes only the PAM lines it can identify as its own. It restores the backup when nothing else changed. Otherwise it keeps your other edits and [leaves the backup for review](#what-uninstall-keeps).

## Uninstall

**Uninstall in every configured account before `sudo pacman -R lightxdm`.** Removing the package alone leaves the setup in place. If you already removed it, reinstall it to get `lightxdm-uninstall` back.

From an older installation without an owner record, [set the machine login owner](#upgrading-an-existing-installation) first. **If it finds shared settings without a valid owner, `lightxdm-uninstall` stops before it changes anything.** A preview shows the same decision. Without root it can miss settings that only root can read, such as an old Polkit rule.

**Move personal lines outside [zsh and fish markers](startx-autologin.md#zsh-and-fish-users).** The owner's uninstall saves [edited GNOME settings](#gnome-session-requirements) before removing them. Uninstall keeps packages and GPG settings. To remove the [GPG block](gpg-agent.md#automated-setup---setup-gpg), first run `lightxdm-install --setup-gpg remove` or `bash install.sh --setup-gpg remove` per account without `sudo`.

Add `--dry-run` to an uninstall command to preview it or `--dry-run --json` for [JSON on standard output](cli-reference.md#json-output).

1. In each account other than the machine login owner's, run `lightxdm-uninstall` or `bash uninstall.sh` without `sudo` to restore that user's home files.
2. As the machine login owner, run `lightxdm-uninstall` or `bash uninstall.sh` in a terminal. It asks for the `sudo` password. In a script, start it with `sudo`. This also rolls back shared settings, including turning off [`--disk-password`](startx-autologin.md#one-password-for-the-disk-and-the-desktop) (removing its PAM lines before comparing `/etc/pam.d/login` with its backup and removing any initramfs hook), both PAM records and any [old Polkit rule](polkit-support.md#the-rule-older-versions-installed). If the initramfs rebuild fails or is interrupted, the owner record stays. **Do not restart until `sudo mkinitcpio -P` succeeds.** Fix the cause and repeat the uninstall to retry the rebuild and finish cleanup.
3. Check warnings and retry any failed rollback. With the AUR package you can now run `sudo pacman -R lightxdm`.

**To remove keyring unlock separately**, run `bash uninstall.sh --keyring-only` or `lightxdm-uninstall --keyring-only` as the owner. It removes proven additions and `/etc/lightxdm/pam-keyring`. Restoring the original consumes its backup. **Check warnings for lines left active.** GNOME's block and settings, disk password PAM lines, `pam-login-base`, TTY1 login mode, Polkit, home files and display managers stay in place.

lightXDM keeps user state in `~/.local/state/lightxdm` by default. An absolute `XDG_STATE_HOME` without newlines or `..` components selects `$XDG_STATE_HOME/lightxdm`, for the installer and for the TTY1 login hooks. A relative value uses the default in every working directory. **Set the same value for TTY1 and the desktop before installing.** A value that only `~/.config/environment.d` sets reaches the desktop but not the TTY1 login hook, so a command in a desktop terminal and the same command at TTY1 would use different records. The line `XDG_STATE_HOME DEFAULT=@{HOME}/.state` in `/etc/security/pam_env.conf` reaches both, whatever the login shell is, for **every account**.

The installer records a custom state directory in `~/.lightxdm-state-home` so uninstall can find it after `sudo` clears the environment. Preview and cleanup use the same records. Uninstall removes saved choices, `install-pending`, dotfile hashes, the persistent launch counter, the record of logins and resolved shell hook records. It leaves the runtime counter, removes the state directory only if empty and keeps unresolved paths for a retry.

From an older installation without `~/.lightxdm-state-home`, pass the original absolute directory with `sudo XDG_STATE_HOME="$XDG_STATE_HOME" bash uninstall.sh` or `sudo XDG_STATE_HOME="$XDG_STATE_HOME" lightxdm-uninstall`.

For zsh and fish, uninstall checks the user's hook record (also in `~/.local/state/lightxdm` with custom state), `~/.zprofile` and `~/.config/fish/config.fish`. It checks unrecorded in-home `ZDOTDIR` or `XDG_CONFIG_HOME` paths only if those variables reach it. Plain `sudo` drops them. It removes the whole marked block and keeps surrounding lines. Remove [manual snippets](startx-autologin.md#zsh-and-fish-users) yourself.

Uninstall tries to re-enable the display managers in `/etc/lightxdm/disabled-display-managers` for the next boot, newest first. It leaves other managers alone and removes the record after a successful rollback. To override that path, use the same `DM_STATE_FILE` for both scripts and pass it through `sudo` when uninstalling.

- For a record containing only a unit name, uninstall skips a removed or masked manager with a warning. Once another manager has the `display-manager.service` alias, it can also skip a manager that fails to enable. A separate non-empty alias file or link to an external one can occupy the alias. An empty file masks it without counting as a manager.
- A template instance such as `ly@tty1` never takes that alias. It never blocks or gets skipped because of another manager.
- If an instance fails, or only instances could be enabled and the alias points to no other enabled unit, failed units stay recorded and uninstall exits with an error.
- A file moved aside on the installer's advice stays at `display-manager.service.lightxdm-moved`. An earlier copy becomes `display-manager.service.lightxdm-moved.~1~`. If nothing occupies `display-manager.service` and no re-enabled manager takes it, both the preview and uninstall print the command to move it back.

In `/etc/lightxdm/disabled-display-managers`, each linked unit has one line containing its name, a tab, and its absolute target. Before restoring a missing link, `uninstall.sh` verifies that the target is still a non-empty regular file outside systemd's unit directories, has the recorded unit name, and is not itself a symlink. It then enables the unit. If restoring the link or enabling the unit fails, uninstall exits with an error and keeps the full entry. Correct the reported problem and run the same command again. Older records containing only unit names still use the original enable-by-name behavior.

### What uninstall keeps

Uninstall keeps `/etc/lightxdm/tty1-login`, `/etc/lightxdm/tty1.issue` and `/var/cache/lightxdm` when another drop-in for TTY1, or one for every console in `/etc/systemd/system/getty@.service.d`, still references the start script. The preview names the drop-in.

`uninstall.sh` leaves `~/.config/lightxdm` and its contents alone, regardless of `XDG_CONFIG_HOME`. It reads templates to identify edited launchers. It checks recorded [GPG autostart](gpg-agent.md#how-it-works) paths and `~/.config/autostart` for cleanup, including with a custom state directory.

**These files take effect again if you reinstall lightXDM.** They all live in `~/.config/lightxdm/`.

- [`autostart-delay`](startx-autologin.md#wait-for-a-key-on-tty1), [`crash-window`](startx-autologin.md#why-automatic-startup-pauses), [`session-journal`](startx-autologin.md#record-the-session-log) and the [`no-autostart` pause marker](startx-autologin.md#skip-the-desktop).
- [`.xinitrc-<id>` and `.wayland-session-<id>`](#custom-sessions), including your overrides for built-in desktops.
- Your [`return-to-shell` marker](startx-autologin.md#return-to-the-login-shell) and [`session-wrapper`](startx-autologin.md#run-a-session-wrapper). **A crash can leave a logged-in shell open to anyone at the keyboard.**

Uninstall also keeps the following files and packages.

- All packages installed by `install.sh`.
- The [GPG setup block and commented pinentry lines](gpg-agent.md#automated-setup---setup-gpg) in `gpg-agent.conf`.
- Existing `*.lightxdm-edited*` copies of home files, the TTY1 drop-in, its start script, GNOME's settings file and any edited initramfs hook files, plus any symlinked or user-edited `/etc/systemd/system/getty@tty1.service.d/10-lightxdm-prompt.conf`.
- `/etc/pam.d/login.lightxdm.bak` if `/etc/pam.d/login` had other edits. **While the backup exists, a new install treats it as shared settings without an owner and skips shared setup. The next uninstall stops.** Compare the files before removing the backup with `sudo rm -- /etc/pam.d/login.lightxdm.bak`.
- `/etc/pam.d/login.lightxdm-pre-pacnew` after `--pam-only --take-pacnew`. A failed takeover can leave this copy if the restore failed or only removal of the `.pacnew` remained. Remove it with `sudo rm -- /etc/pam.d/login.lightxdm-pre-pacnew` only once the new login file works.
- `display-manager.service.lightxdm-moved` and unresolved state records needed for another attempt.

**Inspect `~/.config/lightxdm` and back up any templates or wrapper you need before deleting the directory.** To erase all its contents after uninstalling, run this command as your regular user without `sudo`.

```sh
rm -r ~/.config/lightxdm
```

To clear individual settings instead, run `bash install.sh --autostart-delay off`, `bash install.sh --crash-window default` or `bash install.sh --session-journal off` without `sudo`. With the package use `lightxdm-install` before removing it.
