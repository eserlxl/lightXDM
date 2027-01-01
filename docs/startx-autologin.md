# Autologin on TTY1 with startx or Wayland

Logging in on TTY1 starts your desktop. [Autologin](#setup) also skips the password prompt. Keep password login if you need PAM to unlock a keyring or an encrypted home.

With the AUR package use `lightxdm-install` instead of `bash install.sh` and `lightxdm-autologin` instead of `bash enable-autologin.sh`.

## How it works

The installed `~/.bash_profile` starts the desktop only on an interactive TTY1 login with neither `DISPLAY` nor `WAYLAND_DISPLAY` set. It runs an executable `~/.wayland-session` first, otherwise `startx`. A non-interactive login such as `su - user -c cmd` runs its command without starting the desktop. See [session files and backups](installation.md#session-files-and-backups) to change the launcher.

GNOME also needs the installer's [session-type PAM block](installation.md#gnome-session-requirements), which applies only to the machine login owner on TTY1, including with `--no-keyring`. GNOME cannot lock the screen without GDM.

## Keyring Unlock Trade-Off

For a new setup run `bash install.sh --guided` or `lightxdm-install --guided`. The machine login owner can switch modes without changing session dotfiles, packages or display managers. Preview with `--dry-run`. Run these commands from your clone. With the package substitute `lightxdm-install` for `bash install.sh`.

| Mode | What you type on TTY1 | Switch an existing setup |
|---|---|---|
| [Preset user](#preset-user-type-only-your-password) (first install) | Password only (or [reuse the disk passphrase](#one-password-for-the-disk-and-the-desktop)) | `bash install.sh --login-mode preset-user` |
| Password login | User name and password | `bash install.sh --login-mode password` |
| [Autologin](#setup) | Nothing | `bash install.sh --login-mode autologin` |

Password and preset user modes require a saved desktop or `--de <id>`. Both enable [PAM unlock](installation.md#keyring-unlock). Adding `--no-keyring` removes lightXDM's keyring lines. **A fingerprint, security key or face scan can leave the keyring locked.** Type your password or unlock it in the desktop.

For a matching desktop, `--login-mode` records `no_keyring=1` in `install-choices` for autologin or `--no-keyring` and `no_keyring=0` for unlock. Autologin retains a known custom backend.

**Changing your account password can leave the keyring locked with your old password.** For GNOME Keyring, open `seahorse` (install it if missing), right-click **Login**, choose **Change Password** and enter the old password and then the new one. For [KWallet](kwallet-autounlock.md#troubleshooting), use `kwalletmanager`.

**Autologin gives anyone at the keyboard access to your account.** It supplies no password, so PAM cannot unlock your keyring. Unless its password is empty, the keyring stays locked and prompts in the desktop. `enable-autologin.sh` warns if keyring lines are configured.

**Keep password login for encrypted `systemd-homed` accounts.** With LUKS or fscrypt, `pam_systemd_home` needs the password to unlock the home directory. Autologin fails. Both `enable-autologin.sh` and `install.sh --preflight` warn about accounts managed by `systemd-homed`.

For a new install use `bash install.sh --no-keyring --autologin`. The installer refuses `--autologin` alone. **Existing keyring lines stay active.** After setting up login and disabling display managers, the installer calls `enable-autologin.sh` before saving choices. **If setup fails late, autologin may already be enabled. Check `bash enable-autologin.sh --status` before rebooting.**

On an existing setup, `--login-mode autologin` removes proven keyring additions and the backend record. It keeps GNOME's settings and updates a former owner's name when needed. [Check for remaining lines](installation.md#uninstall). Alternatively run `bash uninstall.sh --keyring-only` then `bash enable-autologin.sh YOURUSER`. Use `--password-login` to restore the prompt during installation. A plain reinstall can leave autologin active.

## Preset user: type only your password

TTY1 displays Tux or the Arch Linux logo and asks only for your password. The system's `login` program reads it.

If TTY1 uses systemd's usual password login, **the first install sets this up with the Arch Linux logo for everyone who uses the computer**, unless you give it a login option. `--password-login` keeps the user name prompt and `--password-login --picture tux` shows Tux.

- It keeps a login command of your own on TTY1 and says why. This includes an `ExecStart` set outside `/usr/lib/systemd/system`, even when it runs `agetty` and asks for a user name and password.
- If the picture cannot be set up, it warns and goes on with the user name prompt.
- A later install without a login option asks on a terminal about the picture only if TTY1 uses systemd's usual password login. Enter means yes. Without a terminal, or with `--non-interactive`, TTY1 stays as it is.
- `lightxdm-update` never changes the mode.

On an existing installation, use `bash install.sh --login-mode preset-user` or choose the picture explicitly.

```sh
bash install.sh --login-mode preset-user --picture arch   # add --dry-run to see the changes first
bash install.sh --login-mode preset-user --picture tux    # or Tux
bash install.sh --login-mode password                     # back to user name and password
```

Only a live interactive switch asks which picture to show. Without `--picture` a preview or unattended run uses the Arch Linux logo.

- **Only the machine login owner can be the preset user.** `bash enable-autologin.sh --preset-user YOURUSER` changes only TTY1 and leaves keyring rules in place. After renaming the account, repeat `bash install.sh --login-mode preset-user` under the new name, adding `--no-keyring` if you chose that. Until then, `--doctor` fails the `Autologin` check.
- **After a wrong password** `login` asks for the user name too, as on every console. Type your user name and your password. Enter alone counts as a wrong password. On a standard Arch Linux system three wrong passwords lock the account for ten minutes (`man faillock`).
- **After a minute without a login** (`LOGIN_TIMEOUT` in `/etc/login.defs`) the screen starts over. That does not count as a wrong password, but what you had typed is gone. It repeats until someone logs in, and systemd writes a few lines to the journal each time.
- **Another account** can use a free console (Ctrl+Alt+F2 or Ctrl+Alt+F3). For automatic startup on TTY1, press Enter to reach the user name prompt. This counts as a failed attempt for the preset user. See [Switch User](installation.md#what-the-display-manager-did) for two desktops.
- **The screen names your account** to everyone who can see it. Use password login if you do not want that.
- `/etc/lightxdm/tty1-login` centers the largest picture that fits above the prompt. Both pictures need at least 25 rows. Below 30 rows the screen scrolls when you type a second user name. Tux needs 32 columns and Arch needs 36. Smaller consoles get text only. The script draws console blocks first and, where possible, a smooth picture right after them. It keeps that picture in `/var/cache/lightxdm`, so only the first prompt after an update or on another screen needs up to a second. You can type meanwhile, and you can delete the folder at any time. The blocks can return for up to a minute after switching consoles. The system's `login` reads the password.
- A package update or the owner's `--update` renews a recognized older script and keeps the chosen picture. An edited script stays in place. When it recognizes the drop-in and picture, `--update` prints the command for the current version. Switching the preset user on again saves an edited script as `/etc/lightxdm/tty1-login.lightxdm-edited` first.
- **For your own picture**, put text in `/etc/lightxdm/tty1.issue`. See `man agetty` for color and system information escapes. The password line starts at the left edge. Updates and re-enabling the mode keep the file. **Leaving the mode removes it, `/etc/lightxdm/tty1-login` and `/var/cache/lightxdm`** unless another drop-in for TTY1, or one for every console in `/etc/systemd/system/getty@.service.d`, names the script on a non-comment line. In that case all three stay and lightXDM names the drop-in.
- If you upgraded from 1.4.0, switching the mode on again replaces that version's picture unless you edited it.
- A preset user and autologin both write their login command to `/etc/systemd/system/getty@tty1.service.d/lightxdm-autologin.conf`, so switching one on switches the other off. In either mode, lightXDM also writes `/etc/systemd/system/getty@tty1.service.d/10-lightxdm-prompt.conf` so TTY1 starts at once instead of waiting up to five seconds under systemd's default `Type=idle` (see [Immediate TTY1 prompt](#immediate-tty1-prompt)). lightXDM checks the command systemd loaded or, [before first boot](installation.md#quick-install-arch-linux), the command on disk. If it differs from the expected command, lightXDM tries to restore the old one.

### Immediate TTY1 prompt

The stock `getty@.service` uses `Type=idle`, so systemd can hold the TTY1 prompt back for up to five seconds while other services finish starting. In preset-user and autologin modes — never in plain password mode, where the distribution's unit stays untouched — lightXDM writes `/etc/systemd/system/getty@tty1.service.d/10-lightxdm-prompt.conf`:

- Sets `Type=simple` so the prompt (or autologin desktop) comes up at once.
- Runs `udevadm settle --timeout=5` in `ExecStartPre` so a graphics driver that is still loading does not take the picture away.
- Holds systemd's start and stop status lines back on the console with `busctl ... SetShowStatus s no` while the login or desktop owns TTY1, and restores them with `SetShowStatus s ""` in `ExecStopPost`.

Its early name lets any later drop-in of your own (`99-x.conf`, `override.conf`) take precedence. Leaving preset-user or autologin mode (`--disable`, `--login-mode password` or full uninstall) removes lightXDM's unmodified `10-lightxdm-prompt.conf` and restores systemd's status display once directly (skipped when no systemd is running, as in `arch-chroot`). An existing preset-user or autologin setup gets the file from the [package update hook](installation.md#package-updates), or from `bash install.sh --update` in a checkout. For an old `override.conf`, both require a recorded [machine login owner](installation.md#shared-login-settings) before adding the file.

**To switch this drop-in off**, mask it with a symlink to `/dev/null` and reload systemd:

```sh
sudo mkdir -p /etc/systemd/system/getty@tty1.service.d
sudo ln -sf /dev/null /etc/systemd/system/getty@tty1.service.d/10-lightxdm-prompt.conf
sudo systemctl daemon-reload
```

Any `10-lightxdm-prompt.conf` that is a symlink or has text different from what lightXDM writes is treated as your own: lightXDM never overwrites or removes it, and `--update` notes that it leaves it alone.

### Larger text on the console

For a larger console font, use `latarcyrheb-sun32` from the `kbd` package. It doubles the size of the standard font and includes the characters the pictures need. Set the line `FONT=latarcyrheb-sun32` in `/etc/vconsole.conf` as root (add it if there is none), then run `sudo mkinitcpio -P` to use the font from the start of the boot.

After the next restart the font changes on every text console, including the disk password prompt. `setfont latarcyrheb-sun32`, typed on a text console, shows the font at once and only until the restart. The picture adapts to the new number of rows by itself.

Tux is the Linux mascot by Larry Ewing. The Arch Linux name and logo are trademarks. lightXDM is an independent project without affiliation or endorsement by Arch Linux.

## One password for the disk and the desktop

**Think before turning this on.** After you type the disk passphrase at boot, the desktop opens by itself even if you walked away while the computer started. **Do not use it on a computer whose disk is unlocked over the network** (SSH in the initramfs would open a desktop on TTY1 where nobody sits; lightXDM refuses network-unlock hooks). **It does nothing when a TPM or keyfile opens the disk**, because no passphrase is typed.

When your root filesystem sits on an encrypted LUKS disk and your disk passphrase is the same as your account password, lightXDM can reuse that one passphrase to open your desktop and unlock its keyring on TTY1:

```sh
bash install.sh --disk-password on      # add --dry-run to preview first; package: lightxdm-install
```

**How it works.** At boot, `systemd-cryptsetup` (under `sd-encrypt` or `dracut`) leaves the typed passphrase in root's user keyring (`cryptsetup`) for 150 seconds; on a busybox `mkinitcpio` setup using the `encrypt` hook, lightXDM installs a small initramfs hook that does the same. On the first TTY1 prompt in [preset-user mode](#preset-user-type-only-your-password), `/etc/lightxdm/tty1-login` checks that passphrase once against your account. When it matches, `/etc/pam.d/login` authenticates with it through `pam_systemd_loadkey.so` and immediately purges the key, so PAM unlocks your keyring as if you had typed the password.

- **Both passwords must be the same.** To let your account password open the encrypted disk as well, add it to a LUKS keyslot with the command printed at the end of `--disk-password on`: `sudo cryptsetup luksAddKey <LUKS-device>`.
- **Your signing keys too.** The keyring that opens here can also hold the passphrases of your GPG and SSH keys, so the one password covers them as well: [Let the login password open your keys](gpg-agent.md#let-the-login-password-open-your-keys).
- **Several encrypted disks.** The passphrase typed last counts. Give all of them the same passphrase, or open the others with a key file. A disk that you open after the login prompt has appeared never logs anybody in.
- **What stays the same.** After a logout, TTY1 asks for your password again (even within the 150-second window). Other consoles (Ctrl+Alt+F2, Ctrl+Alt+F3) always ask for user name and password. Repeating `--login-mode preset-user --picture tux`, `--pam-only`, `--no-keyring`, switching keyring backends and `uninstall.sh --keyring-only` leave this setting on.
- **Prerequisites.** It requires the machine login owner, a booted system (after the first restart), preset-user mode with lightXDM's unedited current `/etc/lightxdm/tty1-login`, `/` on a `crypt` device, `keyctl` (`keyutils`), `unix_chkpwd` (`pam`) and `pam_systemd_loadkey.so` (`systemd`), no passwordless authentication rule before the keyring lines and no `systemd-homed` account. With `encrypt` it also needs a preset in `/etc/mkinitcpio.d`. `--guided` asks about reuse only with a picture and when every requirement passes. Enter keeps the current setting (`[y/N]` when off, `[Y/n]` when on). Answer `n` to turn it off.
- **Rebuilding the images.** With `encrypt`, `--disk-password on` runs `mkinitcpio -P` only when it has to install or replace hook files. It saves each edited file as `<file>.lightxdm-edited` first. If a kernel update removed the modules of the running kernel, restart before rebuilding. With all three files current you can restore the login lines before restarting.
- **Status and diagnostics.** The first TTY1 prompt after boot records one word in `/run/lightxdm-disk-password` (mode `644`): `used`, `other` (a passphrase arrived that did not match your account password) or `none` (no passphrase arrived). Later prompts of the same boot leave the file alone. `--status` shows the setting and that word; `--doctor` warns on `other` (with the `cryptsetup luksAddKey` command), on `none`, when a requirement has gone missing since, and when the initramfs hook files exist without the PAM lines. After you turn the setting on, the file holds `wait` until the next start, and both reports say that it waits for a restart. **With the kernel option `rd.debug` the hook of lightXDM steps aside**, because that log would contain the passphrase: `encrypt` asks as usual and TTY1 asks for your password.
- **Turning it off:** run `bash install.sh --disk-password off` (or `lightxdm-install --disk-password off`). Switching to plain password login (`--login-mode password`, `--password-login` without `--picture`), autologin (`--login-mode autologin`, `--autologin`), `enable-autologin.sh --disable` or a full uninstall also turns it off. If the rebuild fails or you interrupt it, **do not restart until `sudo mkinitcpio -P` succeeds**. Fix the cause (for example, free space on `/boot`) and repeat the command you ran. The drop-in is gone, but the two hook scripts stay until the rebuild succeeds, so the command tries again.

## Start the desktop from another computer

After a restart from afar nobody types the password on TTY1, so a program that needs your desktop or your open wallet does not come up. This command, typed in an SSH login, starts Plasma there with KWallet open and the screen locked:

```sh
bash install.sh --start-locked      # add --dry-run to preview first; package: lightxdm-install
```

It asks for your account password, `sudo` may ask for it before that, and it ends when the screen is locked: 2 to 4 seconds later in a virtual machine. Whoever sits at the computer sees the prompt, a black screen and then the lock screen. In pictures taken every 50 ms the open desktop never appeared. When the SSH connection breaks after the password, the start goes on to its end or is taken back.

- **What it does not do.** It opens no way into the computer: SSH and a remote desktop server are yours to set up. It knows only Plasma on Wayland, because that desktop can lock itself at its start. Without a connected monitor the remote desktop server of Plasma showed no picture in a trial.
- **What is needed.** You are the machine login owner, have a terminal (`ssh -t` when you give the command to `ssh`), and TTY1 asks for a password and has nobody logged in. The automatic start is not paused, and [`return-to-shell`](#return-to-the-login-shell) is off, because it would leave an open shell on TTY1 after the desktop. A start block of your own runs the start file with `exec`, as lightXDM's own does: without it an open shell waits behind the locked desktop. The command names whatever else is missing before it asks for the password. When a desktop of yours or parts of a crashed one still run, it names the command that ends them.
- **Who can read the password.** Whoever controls `root` on that computer, while you type it and for up to 20 seconds in the kernel's keyring of `root`. It never goes to a file or a command line, and to a log only when `sudo` records what it reads (`log_input` or `log_stdin`, off by default).
- **How the lock is made sure.** Nothing below `/etc` changes. For this one start a file below `/run` tells `getty@tty1` to use a copy of `/etc/pam.d/login` that takes the password from that keyring and removes it there at once, a line in that copy turns the keyboard of TTY1 off until the desktop has taken it over, so that nobody can stop your login files with Ctrl+C and get an open shell, and a setting that no personal one overrides (`LockOnStart[$i]=true`) makes Plasma lock itself. Plasma does not see that setting when your login files set `XDG_CONFIG_DIRS`; the command then asks it for the lock as soon as it answers. The command waits up to 30 seconds for the desktop and up to 20 seconds for its answer that it is locked, then removes these files. The [key-press window](#wait-for-a-key-on-tty1) is skipped.
- **When something fails.** A desktop that does not say that it is locked is ended, and the normal prompt comes back. The same prompt comes back when there was no login, for example because your account needs a second factor. If the command itself was killed, `--doctor` names the files that it left. The next login on TTY1 asks for your password in that case too, and the next `--start-locked` replaces them. If no desktop came up either, TTY1 takes no key until you restart the computer or, over SSH, `getty@tty1`.

## zsh and fish users

**zsh and fish do not read `~/.bash_profile`.** Without a start block you get a shell prompt on TTY1. Use `~/.zprofile` (`$ZDOTDIR/.zprofile` if set) or `~/.config/fish/config.fish` (`$XDG_CONFIG_HOME/fish/config.fish` if set). For managed blocks, keep these paths inside `$HOME` without `..` components.

Remove your own desktop start line first. lightXDM adds no block beside your own `exec startx`, which never starts a Wayland desktop. A line such as `exec sway` or `exec uwsm start ...` runs before lightXDM's block.

If `~/.zshenv` or `/etc/zsh/zshenv` sets `ZDOTDIR`, `--status`, `--doctor` and `--preflight` report it when the variable is missing from the environment. Export it there and log in again so setup finds the right file.

**An install adds the block itself** to the login file of your zsh or fish login shell, and so does `--recover`. They leave alone a file with a start line of your own or incomplete markers, one that you cannot write, one outside `$HOME` and one that is linked or lies below a linked directory. They then say what to do unless your own line starts the desktop. **For a link use the manual snippet below.** `--setup-shell none` with `--de <id>` or `--install-session <path>` leaves the file as it is. `lightxdm-update` renews a block but adds none. To change only the block, use these commands (`lightxdm-install` in the package).

```sh
bash install.sh --setup-shell auto     # or pass zsh / fish explicitly (supports --dry-run and --recover)
bash install.sh --setup-shell remove   # strip lightXDM's managed zsh/fish blocks without uninstalling (supports --dry-run, no sudo)
```

**Keep personal lines outside `# >>> lightXDM TTY1 auto-start >>>` and `# <<< lightXDM TTY1 auto-start <<<`.** `lightxdm-update` or `bash install.sh --update` replaces the entire marked block, including your edits. An install, `--setup-shell`, `--recover` and `--fix` can also replace it. [Uninstall](installation.md#uninstall) removes it and keeps surrounding lines.

A manual update checks default, configured and recorded paths and preserves file permissions. It warns and continues past unwritable files, links and incomplete markers. The preview shows skipped files. The [package hook](installation.md#package-updates) renews only recognized older blocks.

These blocks use the same [pause, delay, journal and wrapper settings](#recovery) as the Bash login file.

To add a manual block, run the matching command **once** from Bash in the clone. With the package substitute `lightxdm-install`. **Check the destination and make sure any existing text ends with a newline.**
```sh
bash install.sh --shell-snippet zsh >> "${ZDOTDIR:-$HOME}/.zprofile"
mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/fish" && bash install.sh --shell-snippet fish >> "${XDG_CONFIG_HOME:-$HOME/.config}/fish/config.fish"
```

You maintain a block added with `--shell-snippet`. `lightxdm-update`, `--setup-shell` and `uninstall.sh` leave it alone. [Refresh older blocks](#updating-an-old-start-block) to use new settings. Remove manual blocks yourself on uninstall.

An alias or function naming `startx` can stay outside a working block. Without one, `--doctor` and `--setup-shell` may report an ambiguous trigger. Remove your start command or move the function to `~/.zshrc` or `~/.config/fish/functions/<name>.fish` before adding the block.

An install, `--recover` and `--setup-shell` write to no linked path. Edit the file behind the link. `--status` and `--doctor` accept a working block there as your own. `--fix` handles the current login shell and requires real `~/.config` and `~/.config/lightxdm` directories. For a linked `~/.bash_profile` merge `~/.bash_profile.lightxdm-new` by hand.

The zsh block belongs in `~/.zprofile` or `$ZDOTDIR/.zprofile`.
```zsh
if [[ -o interactive && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && ! -e $HOME/.config/lightxdm/no-autostart ]]; then
  export PATH="$HOME/.local/bin:$PATH"
  _lightxdm_launcher=""
  if [[ -f $HOME/.wayland-session && -x $HOME/.wayland-session ]]; then
    _lightxdm_launcher="$HOME/.wayland-session"
  elif command -v startx >/dev/null 2>&1; then
    _lightxdm_launcher="startx"
  fi
  if [[ -z $_lightxdm_launcher ]]; then
    _lightxdm_cmd="bash install.sh" _lightxdm_note=" (type install.sh commands in the lightXDM folder)"
    if command -v lightxdm-install >/dev/null 2>&1; then
      _lightxdm_cmd="lightxdm-install" _lightxdm_note=""
    fi
    printf "%s\n" "TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $_lightxdm_cmd --doctor$_lightxdm_note" >&2
  elif XDG_STATE_HOME="${XDG_STATE_HOME:-}" XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" BASH_ENV= /bin/bash -c '_lightxdm_record_attempt() (
    local root="${XDG_STATE_HOME:-}"
    if [[ "$root" != /* || "$root" == *$'\''\n'\''* || "$root/" == */../* ]]; then
        root="${HOME%/}/.local/state"
    fi
    local persistent="$root/lightxdm/startx-attempts"
    local marker="$HOME/.config/lightxdm/no-autostart"
    local file dir parent mode now ts recent count=0 i tmp="" cmdline=""
    local locked_dir="" lock_fd lock_status
    local -a candidates=("$persistent") files=() histories=()
    [[ -z ${XDG_RUNTIME_DIR:-} ]] || candidates+=("${XDG_RUNTIME_DIR%/}/lightxdm-startx-attempts")

    # The kernel leaves dotted parameters such as systemd.* and rd.* to userspace. This one skips
    # auto-start for one boot without recording an attempt.
    { read -r cmdline </proc/cmdline; } 2>/dev/null || :
    if [[ " $cmdline " == *" lightxdm.autostart=0 "* ]]; then
        printf "%s\n" "TTY1 auto-start skipped for this boot: lightxdm.autostart=0 is on the kernel command line." >&2
        return 1
    fi

    # The package keeps a record of the starts. After one that did not become a desktop its script says why and asks what
    # to do: 0 starts the desktop, 3 opens the shell, anything else goes on as if nobody had asked.
    local logins="$root/lightxdm/logins" guard=/usr/share/lightxdm/lib/start-guard.sh asked=1
    local empty="${XDG_RUNTIME_DIR:-}/lightxdm-empty"
    local -a starts=()
    [[ ! -f $logins ]] || mapfile -t starts 2>/dev/null <"$logins" || :
    if [[ -z ${LIGHTXDM_START_LOCKED:-} && ${#starts[@]} -gt 0 && ${starts[-1]} != "good "* && -x $guard ]]; then
        asked=0
        "$guard" ask "$logins" || asked=$?
        (( asked != 3 )) || return 1
    fi
    # Empty settings that an earlier login asked for are not for this start.
    (( asked == 0 )) || [[ ! -e $empty ]] || { "$guard" tidy "$logins" || rm -rf -- "$empty"; } 2>/dev/null

    # An opt-in keypress window opens the TTY1 shell for this login only. It waits before taking any
    # lock or recording an attempt, so a skipped launch leaves no trace. --start-locked sets
    # LIGHTXDM_START_LOCKED=1 to skip it because nobody sits at the keyboard to press a key.
    local delay_file="$HOME/.config/lightxdm/autostart-delay" delay="" saved=""
    if (( asked != 0 )) && [[ -z ${LIGHTXDM_START_LOCKED:-} && ( -e $delay_file || -L $delay_file ) ]]; then
        if [[ ! -L $HOME/.config && ! -L ${delay_file%/*} ]]; then
            if [[ -f $delay_file && ! -L $delay_file ]]; then
                { IFS= read -r delay <"$delay_file"; } 2>/dev/null || :
            fi
            if [[ -n $delay && ${#delay} -le 2 && $delay != *[!0123456789]* ]] && (( 10#$delay >= 1 && 10#$delay <= 30 )); then
                # Ctrl-C, Ctrl-Z, Ctrl-\, Ctrl-S and Ctrl-Q count as keys here; none of them ends the login files or stops the output.
                saved=$(stty -g 2>/dev/null) && stty intr undef quit undef susp undef -ixon 2>/dev/null || :
                printf "Starting the desktop in %d s; press any key for a shell.\n" "$((10#$delay))"
                if read -rsn1 -t "$((10#$delay))"; then
                    # An arrow or function key sends several bytes; keep the rest off the command line.
                    while read -rsn1 -t 0.05; do :; done
                    [[ -z $saved ]] || stty "$saved" 2>/dev/null || :
                    printf "%s\n" "TTY1 auto-start skipped: key pressed." >&2
                    return 1
                fi
                [[ -z $saved ]] || stty "$saved" 2>/dev/null || :
            else
                printf "%s\n" "TTY1 auto-start delay ignored: $delay_file must be a regular file whose first line is 1 to 30 seconds." >&2
            fi
        else
            printf "%s\n" "TTY1 auto-start delay ignored: ~/.config or ~/.config/lightxdm is a symlink." >&2
        fi
    fi

    # Optional crash-loop window in seconds (30-300); defaults to 30 s when absent or ignored.
    local window=30 window_file="$HOME/.config/lightxdm/crash-window" window_raw=""
    if [[ -e $window_file || -L $window_file ]]; then
        if [[ ! -L $HOME/.config && ! -L ${window_file%/*} ]]; then
            if [[ -f $window_file && ! -L $window_file ]]; then
                { IFS= read -r window_raw <"$window_file"; } 2>/dev/null || :
            fi
            if [[ -n $window_raw && ${#window_raw} -le 3 && $window_raw != *[!0123456789]* ]] && (( 10#$window_raw >= 30 && 10#$window_raw <= 300 )); then
                window=$((10#$window_raw))
            else
                printf "%s\n" "TTY1 crash window ignored: $window_file must be a regular file whose first line is 30 to 300 seconds; using 30s." >&2
            fi
        else
            printf "%s\n" "TTY1 crash window ignored: ~/.config or ~/.config/lightxdm is a symlink; using 30s." >&2
        fi
    fi

    # The graphics driver can load later than TTY1 logs in, and a desktop started before it ends at once: wait up to
    # 5 s for it. A wait in vain lengthens the crash window by more than three starts spend on it, so a computer that
    # never gets the driver still pauses.
    for ((i = 0; i < 25; i++)); do
        [[ $(loginctl show-seat seat0 -p CanGraphical --value 2>/dev/null) == no ]] || break
        (( i )) || printf "%s\n" "TTY1 auto-start waits up to 5 s for a graphics device." >&2
        sleep 0.2
    done
    (( i < 25 )) || window=$((window + 25))

    # Sample the clock after any keypress wait so the escape window consumes no launch history.
    printf -v now "%(%s)T" -1

    # Each counter keeps its own timestamps. Both count toward the limit when storage changes.
    for file in "${candidates[@]}"; do
        dir=${file%/*}
        [[ $dir == /* && ! -L $dir ]] || continue
        parent=$dir
        while [[ -n $parent && $parent != "${HOME%/}" ]]; do
            [[ ! -L $parent ]] || continue 2
            parent=${parent%/*}
        done
        if [[ $file == "$persistent" && ! -d $dir ]]; then
            mkdir -p -- "${dir%/*}" 2>/dev/null || continue
            # Another login may create the counter directory first.
            mkdir -m 700 -- "$dir" 2>/dev/null || [[ -d $dir && ! -L $dir ]] || continue
        fi
        [[ -d $dir && -O $dir && -x $dir ]] || continue
        mode=$(stat -c %a -- "$dir" 2>/dev/null) || continue
        (( (8#$mode & 022) == 0 )) || continue
        [[ $file == "$persistent" || $mode == 700 ]] || continue
        [[ ! -L $file ]] || continue
        # Lock the directory inode across the read and rename. The subshell releases both locks on return.
        if [[ ! $dir -ef $locked_dir ]]; then
            { exec {lock_fd}<"$dir"; } 2>/dev/null || continue
            lock_status=0
            flock -n -E 75 "$lock_fd" 2>/dev/null || lock_status=$?
            if (( lock_status == 75 )); then
                printf "%s\n" "TTY1 auto-start skipped: another login is recording a launch attempt." >&2
                return 1
            fi
            (( lock_status == 0 )) || continue
            locked_dir=$dir
        fi
        recent=""
        if [[ -e $file ]]; then
            [[ -f $file && -r $file ]] || continue
            # Somebody who answered the question knows of the starts before: the count begins anew.
            while IFS= read -r ts || [[ -n $ts ]]; do
                if (( asked != 0 )) && [[ -n $ts && ${#ts} -le 18 && $ts != *[!0123456789]* ]] &&
                    (( now - 10#$ts >= 0 && now - 10#$ts <= window )); then
                    recent+="$ts"$'\''\n'\''
                    if (( ++count >= 3 )); then break; fi
                fi
            done 2>/dev/null < "$file" || continue
        fi
        files+=("$file")
        histories+=("$recent")
    done

    [[ ! -e $marker ]] || return 1
    if (( count >= 3 )); then
        if [[ ! -L $HOME/.config && ! -L ${marker%/*} ]] && mkdir -p -- "${marker%/*}" 2>/dev/null &&
            tmp=$(mktemp -- "${marker%/*}/.no-autostart.XXXXXX" 2>/dev/null) &&
            mv -Tf -- "$tmp" "$marker" 2>/dev/null; then
            rm -f -- "${files[@]}" 2>/dev/null || :
            local cmd="bash install.sh" note=" (type install.sh commands in the lightXDM folder)"
            if command -v lightxdm-install >/dev/null 2>&1; then
                cmd="lightxdm-install" note=""
            fi
            printf "%s\n" "TTY1 auto-start paused: the session was started 3 times within ${window}s; run '\''rm ~/.config/lightxdm/no-autostart'\'' to resume. Diagnose: $cmd --doctor; restore and resume: $cmd --recover; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart$note"
        else
            [[ -z $tmp ]] || rm -f -- "$tmp"
            printf "%s\n" "TTY1 auto-start paused for this login after 3 starts within ${window}s. Could not create $marker." >&2
        fi
        return 1
    fi

    for i in "${!files[@]}"; do
        file=${files[i]}
        tmp=$(mktemp -- "${file%/*}/.startx-attempts.XXXXXX" 2>/dev/null) || continue
        if printf "%s%s\n" "${histories[i]}" "$now" 2>/dev/null >| "$tmp" &&
            mv -Tf -- "$tmp" "$file" 2>/dev/null; then
            # The desktop takes the place of the login shell, which is the parent of this function in zsh and fish.
            parent=$$
            [[ $- == *i* ]] || parent=$PPID
            [[ $file != "$persistent" || ! -x $guard ]] || setsid -f "$guard" watch "$logins" "$parent" </dev/null >/dev/null 2>&1
            return 0
        fi
        rm -f -- "$tmp"
    done
    printf "%s\n" "TTY1 auto-start skipped: could not record a launch attempt. Check $persistent and XDG_RUNTIME_DIR." >&2
    return 1
)
_lightxdm_record_attempt'; then
    _lightxdm_command=("$_lightxdm_launcher")
    _lightxdm_wrapper=$HOME/.config/lightxdm/session-wrapper
    if [[ -f $_lightxdm_wrapper && -x $_lightxdm_wrapper && -O $_lightxdm_wrapper && ! -L $_lightxdm_wrapper ]]; then
      _lightxdm_command=("$_lightxdm_wrapper" "$_lightxdm_launcher")
    elif [[ -e $_lightxdm_wrapper || -L $_lightxdm_wrapper ]]; then
      printf "%s\n" "TTY1 session wrapper ignored: $_lightxdm_wrapper must be a regular executable file you own." >&2
    fi
    _lightxdm_empty=${XDG_RUNTIME_DIR:-}/lightxdm-empty/start
    [[ ! -f $_lightxdm_empty || ! -x $_lightxdm_empty || ! -O $_lightxdm_empty ]] ||
      _lightxdm_command=("$_lightxdm_empty" "${_lightxdm_command[@]}")
    if [[ -e $HOME/.config/lightxdm/return-to-shell ]]; then
      if [[ -e $HOME/.config/lightxdm/session-journal ]] && command -v systemd-cat >/dev/null 2>&1; then
        systemd-cat -t lightxdm "${_lightxdm_command[@]}"
      else
        "${_lightxdm_command[@]}"
      fi
      printf "Desktop session ended (status %d); this shell stays logged in on TTY1. Type exit to log out.\n" "$?"
    else
      if [[ -e $HOME/.config/lightxdm/session-journal ]] && command -v systemd-cat >/dev/null 2>&1; then
        exec systemd-cat -t lightxdm "${_lightxdm_command[@]}"
      fi
      exec "${_lightxdm_command[@]}"
    fi
  fi
  unset _lightxdm_launcher _lightxdm_wrapper _lightxdm_empty _lightxdm_command _lightxdm_cmd _lightxdm_note
elif [[ -o interactive && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && -e $HOME/.config/lightxdm/no-autostart ]]; then
  _lightxdm_cmd="bash install.sh" _lightxdm_note=" (type install.sh commands in the lightXDM folder)"
  if command -v lightxdm-install >/dev/null 2>&1; then
    _lightxdm_cmd="lightxdm-install" _lightxdm_note=""
  fi
  printf "%s\n" "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart$_lightxdm_note" >&2
  unset _lightxdm_cmd _lightxdm_note
fi
```

The fish block belongs in `~/.config/fish/config.fish` or `$XDG_CONFIG_HOME/fish/config.fish`.
```fish
if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and not test -e "$HOME/.config/lightxdm/no-autostart"
  set -gx PATH $HOME/.local/bin $PATH
  set -l _lightxdm_launcher ""
  if test -f "$HOME/.wayland-session"; and test -x "$HOME/.wayland-session"
    set _lightxdm_launcher "$HOME/.wayland-session"
  else if command -q startx
    set _lightxdm_launcher startx
  end
  if test -z "$_lightxdm_launcher"
    set -l _lightxdm_cmd "bash install.sh"
    set -l _lightxdm_note " (type install.sh commands in the lightXDM folder)"
    if command -q lightxdm-install
      set _lightxdm_cmd lightxdm-install
      set _lightxdm_note ""
    end
    printf "%s\n" "TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $_lightxdm_cmd --doctor$_lightxdm_note" >&2
  else if XDG_STATE_HOME="$XDG_STATE_HOME" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" BASH_ENV= /bin/bash -c '_lightxdm_record_attempt() (
    local root="${XDG_STATE_HOME:-}"
    if [[ "$root" != /* || "$root" == *$'\''\\n'\''* || "$root/" == */../* ]]; then
        root="${HOME%/}/.local/state"
    fi
    local persistent="$root/lightxdm/startx-attempts"
    local marker="$HOME/.config/lightxdm/no-autostart"
    local file dir parent mode now ts recent count=0 i tmp="" cmdline=""
    local locked_dir="" lock_fd lock_status
    local -a candidates=("$persistent") files=() histories=()
    [[ -z ${XDG_RUNTIME_DIR:-} ]] || candidates+=("${XDG_RUNTIME_DIR%/}/lightxdm-startx-attempts")

    # The kernel leaves dotted parameters such as systemd.* and rd.* to userspace. This one skips
    # auto-start for one boot without recording an attempt.
    { read -r cmdline </proc/cmdline; } 2>/dev/null || :
    if [[ " $cmdline " == *" lightxdm.autostart=0 "* ]]; then
        printf "%s\\n" "TTY1 auto-start skipped for this boot: lightxdm.autostart=0 is on the kernel command line." >&2
        return 1
    fi

    # The package keeps a record of the starts. After one that did not become a desktop its script says why and asks what
    # to do: 0 starts the desktop, 3 opens the shell, anything else goes on as if nobody had asked.
    local logins="$root/lightxdm/logins" guard=/usr/share/lightxdm/lib/start-guard.sh asked=1
    local empty="${XDG_RUNTIME_DIR:-}/lightxdm-empty"
    local -a starts=()
    [[ ! -f $logins ]] || mapfile -t starts 2>/dev/null <"$logins" || :
    if [[ -z ${LIGHTXDM_START_LOCKED:-} && ${#starts[@]} -gt 0 && ${starts[-1]} != "good "* && -x $guard ]]; then
        asked=0
        "$guard" ask "$logins" || asked=$?
        (( asked != 3 )) || return 1
    fi
    # Empty settings that an earlier login asked for are not for this start.
    (( asked == 0 )) || [[ ! -e $empty ]] || { "$guard" tidy "$logins" || rm -rf -- "$empty"; } 2>/dev/null

    # An opt-in keypress window opens the TTY1 shell for this login only. It waits before taking any
    # lock or recording an attempt, so a skipped launch leaves no trace. --start-locked sets
    # LIGHTXDM_START_LOCKED=1 to skip it because nobody sits at the keyboard to press a key.
    local delay_file="$HOME/.config/lightxdm/autostart-delay" delay="" saved=""
    if (( asked != 0 )) && [[ -z ${LIGHTXDM_START_LOCKED:-} && ( -e $delay_file || -L $delay_file ) ]]; then
        if [[ ! -L $HOME/.config && ! -L ${delay_file%/*} ]]; then
            if [[ -f $delay_file && ! -L $delay_file ]]; then
                { IFS= read -r delay <"$delay_file"; } 2>/dev/null || :
            fi
            if [[ -n $delay && ${#delay} -le 2 && $delay != *[!0123456789]* ]] && (( 10#$delay >= 1 && 10#$delay <= 30 )); then
                # Ctrl-C, Ctrl-Z, Ctrl-\\, Ctrl-S and Ctrl-Q count as keys here; none of them ends the login files or stops the output.
                saved=$(stty -g 2>/dev/null) && stty intr undef quit undef susp undef -ixon 2>/dev/null || :
                printf "Starting the desktop in %d s; press any key for a shell.\\n" "$((10#$delay))"
                if read -rsn1 -t "$((10#$delay))"; then
                    # An arrow or function key sends several bytes; keep the rest off the command line.
                    while read -rsn1 -t 0.05; do :; done
                    [[ -z $saved ]] || stty "$saved" 2>/dev/null || :
                    printf "%s\\n" "TTY1 auto-start skipped: key pressed." >&2
                    return 1
                fi
                [[ -z $saved ]] || stty "$saved" 2>/dev/null || :
            else
                printf "%s\\n" "TTY1 auto-start delay ignored: $delay_file must be a regular file whose first line is 1 to 30 seconds." >&2
            fi
        else
            printf "%s\\n" "TTY1 auto-start delay ignored: ~/.config or ~/.config/lightxdm is a symlink." >&2
        fi
    fi

    # Optional crash-loop window in seconds (30-300); defaults to 30 s when absent or ignored.
    local window=30 window_file="$HOME/.config/lightxdm/crash-window" window_raw=""
    if [[ -e $window_file || -L $window_file ]]; then
        if [[ ! -L $HOME/.config && ! -L ${window_file%/*} ]]; then
            if [[ -f $window_file && ! -L $window_file ]]; then
                { IFS= read -r window_raw <"$window_file"; } 2>/dev/null || :
            fi
            if [[ -n $window_raw && ${#window_raw} -le 3 && $window_raw != *[!0123456789]* ]] && (( 10#$window_raw >= 30 && 10#$window_raw <= 300 )); then
                window=$((10#$window_raw))
            else
                printf "%s\\n" "TTY1 crash window ignored: $window_file must be a regular file whose first line is 30 to 300 seconds; using 30s." >&2
            fi
        else
            printf "%s\\n" "TTY1 crash window ignored: ~/.config or ~/.config/lightxdm is a symlink; using 30s." >&2
        fi
    fi

    # The graphics driver can load later than TTY1 logs in, and a desktop started before it ends at once: wait up to
    # 5 s for it. A wait in vain lengthens the crash window by more than three starts spend on it, so a computer that
    # never gets the driver still pauses.
    for ((i = 0; i < 25; i++)); do
        [[ $(loginctl show-seat seat0 -p CanGraphical --value 2>/dev/null) == no ]] || break
        (( i )) || printf "%s\\n" "TTY1 auto-start waits up to 5 s for a graphics device." >&2
        sleep 0.2
    done
    (( i < 25 )) || window=$((window + 25))

    # Sample the clock after any keypress wait so the escape window consumes no launch history.
    printf -v now "%(%s)T" -1

    # Each counter keeps its own timestamps. Both count toward the limit when storage changes.
    for file in "${candidates[@]}"; do
        dir=${file%/*}
        [[ $dir == /* && ! -L $dir ]] || continue
        parent=$dir
        while [[ -n $parent && $parent != "${HOME%/}" ]]; do
            [[ ! -L $parent ]] || continue 2
            parent=${parent%/*}
        done
        if [[ $file == "$persistent" && ! -d $dir ]]; then
            mkdir -p -- "${dir%/*}" 2>/dev/null || continue
            # Another login may create the counter directory first.
            mkdir -m 700 -- "$dir" 2>/dev/null || [[ -d $dir && ! -L $dir ]] || continue
        fi
        [[ -d $dir && -O $dir && -x $dir ]] || continue
        mode=$(stat -c %a -- "$dir" 2>/dev/null) || continue
        (( (8#$mode & 022) == 0 )) || continue
        [[ $file == "$persistent" || $mode == 700 ]] || continue
        [[ ! -L $file ]] || continue
        # Lock the directory inode across the read and rename. The subshell releases both locks on return.
        if [[ ! $dir -ef $locked_dir ]]; then
            { exec {lock_fd}<"$dir"; } 2>/dev/null || continue
            lock_status=0
            flock -n -E 75 "$lock_fd" 2>/dev/null || lock_status=$?
            if (( lock_status == 75 )); then
                printf "%s\\n" "TTY1 auto-start skipped: another login is recording a launch attempt." >&2
                return 1
            fi
            (( lock_status == 0 )) || continue
            locked_dir=$dir
        fi
        recent=""
        if [[ -e $file ]]; then
            [[ -f $file && -r $file ]] || continue
            # Somebody who answered the question knows of the starts before: the count begins anew.
            while IFS= read -r ts || [[ -n $ts ]]; do
                if (( asked != 0 )) && [[ -n $ts && ${#ts} -le 18 && $ts != *[!0123456789]* ]] &&
                    (( now - 10#$ts >= 0 && now - 10#$ts <= window )); then
                    recent+="$ts"$'\''\\n'\''
                    if (( ++count >= 3 )); then break; fi
                fi
            done 2>/dev/null < "$file" || continue
        fi
        files+=("$file")
        histories+=("$recent")
    done

    [[ ! -e $marker ]] || return 1
    if (( count >= 3 )); then
        if [[ ! -L $HOME/.config && ! -L ${marker%/*} ]] && mkdir -p -- "${marker%/*}" 2>/dev/null &&
            tmp=$(mktemp -- "${marker%/*}/.no-autostart.XXXXXX" 2>/dev/null) &&
            mv -Tf -- "$tmp" "$marker" 2>/dev/null; then
            rm -f -- "${files[@]}" 2>/dev/null || :
            local cmd="bash install.sh" note=" (type install.sh commands in the lightXDM folder)"
            if command -v lightxdm-install >/dev/null 2>&1; then
                cmd="lightxdm-install" note=""
            fi
            printf "%s\\n" "TTY1 auto-start paused: the session was started 3 times within ${window}s; run '\''rm ~/.config/lightxdm/no-autostart'\'' to resume. Diagnose: $cmd --doctor; restore and resume: $cmd --recover; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart$note"
        else
            [[ -z $tmp ]] || rm -f -- "$tmp"
            printf "%s\\n" "TTY1 auto-start paused for this login after 3 starts within ${window}s. Could not create $marker." >&2
        fi
        return 1
    fi

    for i in "${!files[@]}"; do
        file=${files[i]}
        tmp=$(mktemp -- "${file%/*}/.startx-attempts.XXXXXX" 2>/dev/null) || continue
        if printf "%s%s\\n" "${histories[i]}" "$now" 2>/dev/null >| "$tmp" &&
            mv -Tf -- "$tmp" "$file" 2>/dev/null; then
            # The desktop takes the place of the login shell, which is the parent of this function in zsh and fish.
            parent=$$
            [[ $- == *i* ]] || parent=$PPID
            [[ $file != "$persistent" || ! -x $guard ]] || setsid -f "$guard" watch "$logins" "$parent" </dev/null >/dev/null 2>&1
            return 0
        fi
        rm -f -- "$tmp"
    done
    printf "%s\\n" "TTY1 auto-start skipped: could not record a launch attempt. Check $persistent and XDG_RUNTIME_DIR." >&2
    return 1
)
_lightxdm_record_attempt'
    set -l _lightxdm_command $_lightxdm_launcher
    set -l _lightxdm_wrapper "$HOME/.config/lightxdm/session-wrapper"
    if test -f "$_lightxdm_wrapper"; and test -x "$_lightxdm_wrapper"; and test -O "$_lightxdm_wrapper"; and not test -L "$_lightxdm_wrapper"
      set _lightxdm_command $_lightxdm_wrapper $_lightxdm_launcher
    else if test -e "$_lightxdm_wrapper"; or test -L "$_lightxdm_wrapper"
      printf "%s\n" "TTY1 session wrapper ignored: $_lightxdm_wrapper must be a regular executable file you own." >&2
    end
    set -l _lightxdm_empty "$XDG_RUNTIME_DIR/lightxdm-empty/start"
    if test -f "$_lightxdm_empty"; and test -x "$_lightxdm_empty"; and test -O "$_lightxdm_empty"
      set _lightxdm_command $_lightxdm_empty $_lightxdm_command
    end
    if test -e "$HOME/.config/lightxdm/return-to-shell"
      if test -e "$HOME/.config/lightxdm/session-journal"; and command -q systemd-cat
        systemd-cat -t lightxdm $_lightxdm_command
      else
        command $_lightxdm_command
      end
      printf "Desktop session ended (status %d); this shell stays logged in on TTY1. Type exit to log out.\n" $status
    else
      if test -e "$HOME/.config/lightxdm/session-journal"; and command -q systemd-cat
        exec systemd-cat -t lightxdm $_lightxdm_command
      end
      exec $_lightxdm_command
    end
  end
else if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and test -e "$HOME/.config/lightxdm/no-autostart"
  set -l _lightxdm_cmd "bash install.sh"
  set -l _lightxdm_note " (type install.sh commands in the lightXDM folder)"
  if command -q lightxdm-install
    set _lightxdm_cmd lightxdm-install
    set _lightxdm_note ""
  end
  printf "%s\n" "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart$_lightxdm_note" >&2
end
```

### Other login shells
lightXDM has no block for ksh, dash or tcsh. Choose Bash, zsh or fish as your login shell (`chsh -s /bin/bash` for Bash). To keep ksh or dash, add these lines to `~/.profile` to hand TTY1 to Bash and its installed `~/.bash_profile`.
```sh
# Hand an interactive login on TTY1 to Bash, unless a desktop already runs
case $- in
  *i*)
    if [ -z "${BASH_VERSION:-}${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && [ "$(tty)" = /dev/tty1 ]; then exec bash -l; fi
    ;;
esac
```
`--doctor` still warns because it cannot see what this file does. On Arch, `/bin/sh` is Bash, so the lines have no effect there. Use `chsh -s /bin/bash` instead.

## Setup

Read the [keyring and encrypted home warnings](#keyring-unlock-trade-off) before enabling autologin. To keep autologin and skip starting the desktop, [pause automatic startup](#recovery).

The [helper script](#optional-helper-script) writes a systemd override for `agetty` on TTY1. You can also create it by hand.

### Example: Enable Autologin on TTY1 (systemd)

1. Create the override directory.
   ```sh
   sudo mkdir -p /etc/systemd/system/getty@tty1.service.d
   ```
2. Open the override file.
   ```sh
   sudo nano /etc/systemd/system/getty@tty1.service.d/lightxdm-autologin.conf
   ```
   Replace `YOURUSER` with your login name and enter these lines.
   ```ini
   [Service]
   ExecStart=
   ExecStart=-/usr/bin/agetty --autologin YOURUSER --noclear %I $TERM
   ```
3. Reload systemd for the next login or reboot.
   ```sh
   sudo systemctl daemon-reload
   ```

**Removing this override alone does not rule out other autologin settings.** To undo the manual change, remove this file and reload systemd.
```sh
sudo rm /etc/systemd/system/getty@tty1.service.d/lightxdm-autologin.conf
sudo systemctl daemon-reload
```

To remove lightXDM's override and a recognized legacy `override.conf` and verify password login, run `bash enable-autologin.sh --disable --require-password`.

### Optional: Helper Script

`enable-autologin.sh` changes TTY1 at the next login or reboot. It leaves keyring rules and saved choices alone. The [package command](installation.md#install-from-the-aur) accepts the same arguments. Use `lightxdm-autologin YOURUSER`, `lightxdm-autologin --disable` or `lightxdm-autologin --status [--json]`. In a terminal a change [asks for the `sudo` password](cli-reference.md#root-and-user-rules). In a script, start it with `sudo`.

In a clone, replace `YOURUSER` with the machine login owner's name.

```sh
bash enable-autologin.sh YOURUSER
```

The helper saves an edited regular `lightxdm-autologin.conf` as `lightxdm-autologin.conf.lightxdm-edited` before replacement or removal. Backup failure leaves the file intact. **A symlink can be removed or replaced without that backup.** It also writes `/etc/systemd/system/getty@tty1.service.d/10-lightxdm-prompt.conf` for autologin and preset-user modes (unless a symlink or a file with different text is already there) and removes only its own exact copy on `--disable`, restoring systemd's status display when systemd is running. The helper refuses a linked override directory. Only the [machine login owner](installation.md#shared-login-settings) or root can change the login. Transfer ownership with `sudo bash install.sh --set-owner <user>`.

When enabling autologin or a preset user, a persistent mask or disabled `getty@tty1.service` stops setup. Follow the advice to run `sudo systemctl unmask getty@tty1.service` or `sudo systemctl enable getty@tty1.service`. **For `systemd-homed` the helper warns on standard error but still enables autologin. An encrypted home may stay locked.**

To turn off autologin or a preset user, run the following command.

```sh
bash enable-autologin.sh --disable
```

Add `--require-password` to reload and verify the active `getty@tty1.service` command. The helper fails if the reload fails, autologin remains or it cannot verify password login. [Before first boot](installation.md#quick-install-arch-linux) it checks unit files on disk. `--login-mode password` and `--password-login` without a picture use this check. With `--picture` the installer uses `--preset-user` and checks that login instead.

Any account can inspect the saved configuration without `sudo`.

```sh
bash enable-autologin.sh --status
bash enable-autologin.sh --status --json
```

`enabled for <user> (<file>)` covers only lightXDM's drop-in or a recognized legacy `override.conf`. Otherwise the helper prints `disabled`. A preset user adds `preset user <user> (<file>)`. Check notes for unreadable files. [JSON output](cli-reference.md#json-output) distinguishes `unknown-needs-root` from `disabled`.

**Read warnings even if the result is `disabled`.** Another drop-in can enable autologin or override the login with a later `ExecStart=`. The helper also warns about PAM unlock with autologin and a missing, broken or unusable preset user script.

For either account the helper warns if `getent passwd` returns status `2`, a different name, UID `0` or a shell named `nologin`, `false` or `git-shell`. Other lookup errors give notes. Status changes nothing and never calls `systemctl`.

## Recovery

If no desktop starts, switch to a console with a login prompt. Try Ctrl+Alt+F2, or Ctrl+Alt+F3 if Ly occupies TTY2. Log in and run `lightxdm-install --doctor` or `bash install.sh --doctor` in your clone. Check [logs and repairs](#automated-diagnostics-and-repair) before resuming.

You can end a desktop that hangs from there without a restart: `loginctl` lists the logins, and `loginctl terminate-session <number>` ends the one on `tty1`. Programs that Plasma leaves running after that would block its next start on TTY1, so that start ends them first.

### When the desktop did not come up

With the package, the next login on TTY1 says what is known about the last start. It asks before it starts the desktop again:

```
  The desktop ended 2 s after its start at 14:02.

  These programs cannot open:
    kwin_wayland (kwin 6.8.4-3) and plasmashell (plasma-workspace 6.8.4-1) need Qt_6.12 of libQt6Qml.so.6, which qt6-declarative 6.11.1-1 does not have.

  Packages changed since the last good login (2026-12-30 09:12): 148
    linux 6.17.1.arch1-1 -> 6.17.2.arch1-1
    ...
    ... and 142 more

  Enter  start the desktop
  e      start it once with empty settings; your own stay as they are
  b      take the packages back to the versions of the last good login
  s      open a shell
  w      it did work: start the desktop, and count that start as a good login
```

The first line can also say that the desktop never became ready, or that the computer went down before it was ready. The screen names an update that pacman did not finish. It lists at most four causes and six changed packages, those of the kernel, the graphics and the desktop first. On a console with few lines it shortens these lists, so that nothing scrolls away. The packages changed since the last good login. That does not make them the cause.

- **Enter** starts the desktop as usual.
- **e** starts it once with empty folders below `$XDG_RUNTIME_DIR` in the place of `~/.config` and `~/.cache`. Your own settings and your wallet stay where they are. The services that keep the settings of GNOME, Xfce and others start anew for that session. What you set there is gone when it ends, and a program that it leaves running ends too. Those services are the same for all logins of the account, so do not change settings in another one meanwhile. If this start works, the next login says so: look for the fault in your own settings.
- **b** is there when a package of a repository changed. It runs [`--undo-update`](#take-the-packages-back) and then asks again.
- **s** or Ctrl+C opens a shell. The next login asks again.
- **w** is for a desktop that worked although lightXDM could not see it, for example because you use another panel. It counts as good from then on.

**What counts as a good login.** The panel or shell of Plasma, GNOME, Cinnamon, Budgie, Xfce, LXQt, LXDE or MATE has run for ten seconds. A desktop without one of them, such as i3 or Sway, has to run for 30 seconds. That is enough when the last good login had none either. Otherwise the panel of the desktop that your start file names has to come, because a desktop that lost its panel would count as good. If the file names no such desktop, 30 seconds are enough when the file is newer than the last good login or you switched between `~/.wayland-session` and `~/.xinitrc`. With `--start-locked` the screen lock must also be confirmed. If you log out sooner, the next login asks too. A normal shutdown while the desktop is there is no failure.

**What is written down.** The file `logins` in the [state directory](installation.md#uninstall) holds the last good login in its first line and the starts since then below it. A small script watches each start until it counts as good, for 90 seconds at most. After that nothing stays in memory.

**With autologin** the desktop starts by itself after 20 seconds without a key, and any other key stops that. After three failed starts in a row it waits for a key. It also waits when the computer was restarted since the failed start, because the desktop may have frozen it. **So an unattended computer that loses power in the first seconds of a start waits for a key.**

A [pause](#why-automatic-startup-pauses) and `lightxdm.autostart=0` come first, and then nothing is asked. An answer takes the place of the [wait for a key](#wait-for-a-key-on-tty1), and the count of starts that leads to a pause begins anew. `--start-locked` never asks. `--recover`, `--fix` and `--resume-autostart` forget the failed starts when they lift a pause, and keep the last good login.

**A clone has no such screen and records no logins.** The start blocks look for the script only where the package installs it, in `/usr/share/lightxdm/lib/start-guard.sh`.

### Why automatic startup pauses

Before starting the desktop, the Bash, zsh and fish blocks record an attempt in `startx-attempts` in the [state directory](installation.md#uninstall), normally `~/.local/state/lightxdm`. They rename a temporary file into place. If necessary they can use `$XDG_RUNTIME_DIR/lightxdm-startx-attempts` when you own that directory and its mode is `700`. **If neither location works, you get a diagnostic and an interactive shell on TTY1.** A busy counter lock also skips startup for that login.

While `loginctl show-seat seat0 -p CanGraphical --value` says `no`, the start block prints `TTY1 auto-start waits up to 5 s for a graphics device.` It checks the counters after waiting. After the full five seconds it adds 25 seconds to the window for that check. It can still try the desktop without a graphics device.

**The fourth attempt pauses if the previous three starts are still in the window.** The block counts starts across both files in the past 30 seconds by default. It creates `~/.config/lightxdm/no-autostart`, clears the counters and prints how to resume. If it cannot create the marker, it skips the desktop for that login and keeps the counters. Starts before an answer to [the question after a failed start](#when-the-desktop-did-not-come-up) do not count.

Use [`bash install.sh --crash-window <seconds|default>`](cli-reference.md#tty1-start-block-and-settings) or `lightxdm-install --crash-window <seconds|default>` to allow for slower crashes. For example, with starts at 0, 11 and 22 seconds, a check at 33 seconds sees only two starts in the default window.

The start block reads the first line of `~/.config/lightxdm/crash-window`. Use 30 to 300 seconds in a regular file under real `~/.config` and `~/.config/lightxdm` directories. A link, unsafe path or invalid value gives `TTY1 crash window ignored: ...` on standard error and restores the 30-second default.

`--status` and `--doctor` count recent attempts in both files, ignoring unsafe runtime directories and links. `--recover` clears both counters and forgets the starts after the [last good login](#when-the-desktop-did-not-come-up). `--resume-autostart` does so only with a pause. `--fix` does so during recovery or when a pause or recent starts need clearing.

- `--status` shows `Recent TTY1 launch attempts (<window>s): <n>` for a nonzero count. A configured window shows `Crash window: <n> s (<file>)`, `ignored` or `unknown`.
- `--status --json` reports `tty1.launch_attempt_window_seconds` and `tty1.recent_launch_attempts`. The field `tty1.recent_launch_attempts_30s` always covers 30 seconds.
- `--doctor` uses the configured window in its `Auto-start status` warning. It adds a `Crash window` warning with a remedy for an ignored file. A symlinked `~/.config` or `~/.config/lightxdm` causes an `Auto-start pause` failure.

[Uninstall](installation.md#uninstall) removes the persistent counter, the record of logins, the state directory if empty and `~/.lightxdm-state-home` once cleanup succeeds.

### Skip the desktop

From another TTY or SSH, create the pause marker as your regular user.

```sh
mkdir -p ~/.config/lightxdm
touch ~/.config/lightxdm/no-autostart
```
While the marker exists, the installed `.bash_profile` (and `zsh`/`fish` TTY1 snippets) skips the desktop launch and opens your interactive shell on the next TTY1 login. Other TTYs are unchanged, and no edit to `~/.bash_profile` is needed.

**A session that hangs without exiting never triggers the crash pause.** With the package, restart the computer: if the desktop never became ready, the next login [asks before it starts it again](#when-the-desktop-did-not-come-up) and waits for a key, with autologin too. A desktop that hangs later counts as a good login, and a clone never asks. With autologin you may then have no other TTY or SSH access. To skip the desktop for one boot, press `e` on the boot entry in systemd-boot or GRUB. Append `lightxdm.autostart=0` to the kernel options.

The hooks print `TTY1 auto-start skipped for this boot: lightxdm.autostart=0 is on the kernel command line.` and open an interactive shell without recording an attempt. Only that exact option works. With `lightxdm.autostart=1` the desktop starts as usual. The boot loader discards the temporary edit. Create the marker to keep the pause for the next boot.

**A saved `lightxdm.autostart=0` skips the desktop on every boot.** `--status` shows `TTY1 auto-start: skipped for this boot (lightxdm.autostart=0 is on the kernel command line)` or lists the `no-autostart` marker first. In JSON look for `tty1.autostart_skipped_this_boot`. A pause or configuration path failure takes priority over the `Auto-start status` boot warning in `--doctor`. A warning alone leaves exit status `0`.

### Wait for a key on TTY1

For a chance to open a shell at every login, set a delay of 1 to 30 seconds with [`bash install.sh --autostart-delay <seconds|off>`](cli-reference.md#tty1-start-block-and-settings) or `lightxdm-install` with the package. This needs no other console, SSH access or marker. You can also set the delay by hand.

```sh
mkdir -p ~/.config/lightxdm
echo 5 > ~/.config/lightxdm/autostart-delay
```
Each TTY1 login then prints `Starting the desktop in 5 s; press any key for a shell.` before taking the counter lock. Press a key to see `TTY1 auto-start skipped: key pressed.` and open a shell for that login. No attempt or marker is recorded. Otherwise the desktop starts when the wait ends.

Use a regular `autostart-delay` file under real `~/.config` and `~/.config/lightxdm` directories. The first line must contain 1 to 30. A link, unsafe path or invalid value gives `TTY1 auto-start delay ignored: ...` on standard error and skips the wait. `no-autostart` and `lightxdm.autostart=0` take priority.

**A delay over 10 seconds can prevent the crash pause.** The next check may no longer see all three previous starts. Increase [`--crash-window`](#why-automatic-startup-pauses) or press a key to break the loop.

`install.sh --status` shows the setting as `Auto-start delay: 5 s (<file>)`, or `ignored` for a file the hooks would ignore (`tty1.autostart_delay_seconds` in `--json`, `null` when unset or ignored). When `~/.config` or `~/.config/lightxdm` is a symlink, which lightXDM skips, the row reads `Auto-start delay: unknown (...)` and the field is `null`.

The startup warning can scroll away. Run `bash install.sh --doctor` for the `Auto-start delay` warning and remedy. A warning alone leaves exit status `0`. A linked configuration directory also causes an `Auto-start pause` failure.

- For an invalid first line, run `bash install.sh --autostart-delay 5` or turn the delay off with `bash install.sh --autostart-delay off`.
- For an unreadable regular file, use `chmod u+r -- <path>`. Correct the owner with `sudo chown` first if needed.
- To replace a symlink, run `bash install.sh --autostart-delay off` and then `bash install.sh --autostart-delay 5`.
- Use real directories for `~/.config` and `~/.config/lightxdm`. Move a directory or other non-regular file at the delay path aside.

Remove the delay file to start the desktop without waiting.

### Resume automatic startup

After fixing the cause, [check the saved desktop, template and launcher](cli-reference.md#repair) without rewriting login files. `--resume-autostart` never runs the launcher. Without a pause it leaves counters alone. `--resume-autostart`, `--fix` and `--recover` unlink a live symlink used as a pause marker and leave its target in place. Manual removal bypasses the checks.

```sh
bash install.sh --resume-autostart    # add --dry-run for a preview
# Or remove the marker directly without checking the launcher:
rm ~/.config/lightxdm/no-autostart
```

### Take the packages back

Use this when the desktop worked, packages changed, and now it does not start or does not work. Log in on another console as the user of the desktop.

```sh
lightxdm-install --undo-update --dry-run    # in a clone: bash install.sh --undo-update --dry-run
lightxdm-install --undo-update
```

The package records each login on TTY1 that [becomes a working desktop](#when-the-desktop-did-not-come-up). A clone alone does not, and then the command has no state to go back to. It [compares the packages with that time](cli-reference.md#update) and gives pacman the old versions of all that changed. pacman shows its table and asks before it changes anything. Old versions that are no longer in the package cache need a network connection.

It does not cover:

- packages that are in no repository, such as those from the AUR, unless pacman's package cache still has the old file. They stay as they are, and the output names their old version. Build that one again if the desktop needs it.
- packages installed since then. They stay.
- configuration files, your own files and changes that pacman's log does not show.

If the command tells you to restart, do so before starting the desktop. The running kernel or a loaded driver can still be the newer version.

The command checks the desktop programs even when automatic startup is paused. If a program still cannot open, it says which one and why and exits `1`. The pause stays in place.

The next `sudo pacman -Syu` brings the newer versions again. Wait with it until the fault is repaired. To keep one package back and update the rest, use pacman's own setting: `IgnorePkg = <package>` in `/etc/pacman.conf`.

### Record the session log

Run `bash install.sh --session-log` or `lightxdm-install --session-log` as your regular user. The header names the source and time window, which can include several starts. Existing `~/.config` and `~/.config/lightxdm` must be real, searchable directories. [Exit 1](cli-reference.md#check-the-setup) means no usable source or a read failure.

- With capture enabled it reads your entries under `journalctl -t lightxdm`. Otherwise it uses `journalctl --user` for Plasma, GNOME and `uwsm start`, or `${XDG_DATA_HOME:-~/.local/share}/xorg/Xorg.0.log` for X11.
- A regular `no-autostart` file or a symlink with an existing target sets the journal window from the marker’s own modification time minus the crash window and another 30 seconds through five seconds after it, even across boots. With a directory, dangling link or missing marker, you get the last 50 journal lines of this boot or the current Xorg log alone.
- For X11 the command reads the last 50 lines of `Xorg.0.log`, which must be a readable regular file. If the marker predates the log, a readable `Xorg.0.log.old` adds up to 50 earlier lines. It refuses symlinked logs.

To capture the next start, run [`bash install.sh --session-journal on`](cli-reference.md#tty1-start-block-and-settings) or `lightxdm-install --session-journal on`. You can also run `mkdir -p ~/.config/lightxdm && touch ~/.config/lightxdm/session-journal`. When available, `systemd-cat` sends the launcher's standard output and errors to the journal.

- Read captured output with `journalctl -b -t lightxdm` or `journalctl -b -1 -t lightxdm` after a reboot.
- For Plasma, GNOME or `--uwsm` also check `journalctl --user -b` or `journalctl --user -b -1` after a reboot. Most Plasma and GNOME components and uwsm compositors log as systemd user services even without capture. `--doctor` names this journal for pauses or recent launches. The `lightxdm` tag covers only the launcher, which can be silent on Plasma.

Run `bash install.sh --session-journal off` or remove the marker to send output back to the terminal.

### Return to the login shell

The TTY1 hooks normally replace the login shell with the desktop. With autologin, getty logs you back in as soon as you log out, so the desktop starts again. Quick logouts count toward the crash-loop pause.

To keep the shell open, run `mkdir -p ~/.config/lightxdm && touch ~/.config/lightxdm/return-to-shell`. From the next TTY1 login the hooks run the desktop as a child of the shell. They still record the attempt and honor `session-journal`.

When the desktop exits, the hooks print `Desktop session ended (status N); this shell stays logged in on TTY1. Type exit to log out.` and continue shell startup (`~/.bashrc` for Bash). Type `exit` to log out. Autologin then starts the desktop again.

`--status` shows `Return to shell: enabled (<file> exists; ...)` when the marker exists (`tty1.return_to_shell` in JSON). With a symlinked `~/.config` or `~/.config/lightxdm` it shows `Return to shell: unknown (...)` and JSON reports `null`. Remove the marker to restore the default.

**Anyone at the keyboard can use the authenticated shell after logout or a crash.** A failed locker can also leave the desktop unlocked. `--doctor` warns about `Return to shell` only when it finds autologin disabled in readable settings. If it cannot read them, check the marker yourself.

### Run a session wrapper

To start an SSH agent, `nice` or a logger without editing the launcher, create an executable `~/.config/lightxdm/session-wrapper`. The hooks record the launch attempt and pass the launcher (`$HOME/.wayland-session` or `startx`) as the last argument. End the wrapper by running `"$@"`, normally with `exec`.

An unedited launcher still gets refreshed by `--update`. With journal capture the command is `systemd-cat -t lightxdm <wrapper> <launcher>`. With `return-to-shell` the status line reports the wrapper's exit status. This example starts one `ssh-agent` for the whole session.

```sh
mkdir -p ~/.config/lightxdm
printf '%s\n' '#!/bin/sh' 'exec ssh-agent "$@"' >~/.config/lightxdm/session-wrapper
chmod 755 ~/.config/lightxdm/session-wrapper
```

A [working GPG SSH socket](gpg-agent.md#how-it-works) can replace the wrapper's socket when `enable-ssh-support` is valid.

**Leave the launcher in the login session.** A wrapper that moves it into a separate scope or service (`systemd-run --user --scope`) leaves X11 without keyboard and mouse. The X server cannot find its login session through logind to open the devices. To cap memory, limit your account's slice. This affects every login and user service for that account.

```sh
sudo systemctl set-property user-$(id -u).slice MemoryMax=8G
```

The limit applies immediately and survives a reboot. **The command below removes every other override on that slice from `systemctl set-property` or `systemctl edit` too.**

```sh
sudo systemctl revert user-$(id -u).slice
```

The wrapper must be a regular executable file you own. The hooks skip symlinks. For an invalid wrapper they print `TTY1 session wrapper ignored: <path> must be a regular executable file you own.` on standard error and start the desktop directly.

Every launch through a wrapper counts. A failing wrapper can trigger the [crash pause](#why-automatic-startup-pauses). The `Auto-start pause` advice from `--doctor` names the command to move it to `session-wrapper.off` and keep any earlier copy under a numbered name.

- `--status` shows `Session wrapper: <path>`, `Session wrapper: ignored (...)` or `Session wrapper: none`. The JSON field `tty1.session_wrapper` holds the path, `"ignored"` or `"none"`. With a symlinked `~/.config` or `~/.config/lightxdm` the status is `Session wrapper: unknown (...)` and the JSON field is `null`.
- `--doctor` reports `Session wrapper` only for an ignored wrapper under real, searchable `~/.config` and `~/.config/lightxdm` directories. A warning alone leaves exit status 0. Confirm a valid wrapper with `--status`.
- For a missing execute bit use `chmod u+x -- <path>`. Correct the owner with `sudo chown` first if needed. Replace a symlink with its target file or move a directory or other non-regular file aside.

Remove the wrapper to start the launcher directly again.

**[Uninstall keeps these settings and your session templates](installation.md#what-uninstall-keeps).** They take effect again if you reinstall lightXDM.

### Updating an old start block

From 1.1.0 or older, update the login file before relying on `--autostart-delay` or `--crash-window`. With zsh or fish this also applies to `--session-journal`. An old start block ignores these settings even if the command saves them. The command prints a note when it detects this.

- For Bash, run `bash install.sh --update` and then `bash install.sh --dotfile-updates interactive`. [Review the changes](cli-reference.md#update) and accept only `~/.bash_profile` if appropriate. Choose `skip` to leave other updates waiting. For a linked profile, merge it by hand and choose `dismiss`. **`--dotfile-updates accept` would adopt every waiting file.**
- Without saved install choices, run `bash install.sh --recover --de <id>` with the installed desktop's ID.
- For managed zsh or fish blocks run `bash install.sh --setup-shell auto`. Replace manual blocks with [current `--shell-snippet` output](#zsh-and-fish-users) in the file behind any link. On an unlinked path you can remove the manual block and switch to managed setup.

### Automated Diagnostics and Repair

Run these commands as your regular user. For `--recover` or `--fix` you need a saved desktop or `--de <id>` and a usable template. See [diagnostics](cli-reference.md#check-the-setup) and [repair options](cli-reference.md#repair) for limits and exit codes.

| Command | What it does |
|---|---|
| `bash install.sh --doctor` | Check login files, PAM, keyring and next boot without changes. Follow any suggested remedies. |
| `bash install.sh --session-log` | Read [relevant journal or Xorg lines](#record-the-session-log). |
| `bash install.sh --resume-autostart` | Check the saved template and launcher, then lift a pause without rewriting files. |
| `bash install.sh --recover` | **Replace** home session files under the [backup rules](installation.md#configuration-lifecycle). No `sudo` or shared changes. |
| `bash install.sh --fix` | Preview with `--dry-run`. Repairs home files and, for the owner, shared settings. **Full recovery can replace a working launcher.** Runs `--doctor` afterwards. |

`--resume-autostart`, `--recover` and `--fix` take `--dry-run` to show first what they would change.
