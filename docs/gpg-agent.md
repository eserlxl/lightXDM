# GPG Agent Integration

`gpg` starts `gpg-agent` for signing and encryption when it needs it. You can also use it as your SSH agent. Only then does the desktop launcher start or refresh it. With the AUR package use `lightxdm-install` instead of `bash install.sh`.

## How It Works

Before desktop startup, `~/.xinitrc` on X11 or `~/.wayland-session` on Wayland sources a helper.

1. The helper looks in `${GNUPGHOME:-~/.gnupg}/gpg-agent.conf` for `enable-ssh-support` on a line by itself, apart from whitespace. Without it the helper runs no GPG program: `gpg` starts the agent on demand and tells it the terminal and display. **Trailing text on any `enable-ssh-support` line, even a comment, makes `gpg-agent` reject the file** and counts as no SSH support. For a managed block, `--doctor` and `--status` flag the line and `--status --json` reports `ssh_support` as `false`. A FIFO, directory, broken link or other non-regular path is never read so the login cannot hang on it.
2. With SSH support the helper sets `SSH_AUTH_SOCK` to the result of `gpgconf --list-dirs agent-ssh-socket` if that path is a socket. Arch's `gpg-agent-ssh.socket` normally provides it. If it is not there, for example because the unit is masked, the helper first starts the agent with `gpg-connect-agent /bye`.
3. `ssh` cannot tell the agent where to ask, so the helper then runs `gpg-connect-agent updatestartuptty /bye`, even if the start attempt failed. Both `gpg-connect-agent` calls have a ten-second timeout. Failure does not stop login.
4. If `SSH_AUTH_SOCK` is still empty, the helper looks for OpenSSH's `$XDG_RUNTIME_DIR/ssh-agent.socket`, then GCR's `$XDG_RUNTIME_DIR/gcr/ssh`. It exports the first socket it finds. Without a socket, an unset variable stays unset. This fallback also works without SSH support in `gpg-agent.conf`.
5. XFCE and GNOME need [extra steps to keep the chosen socket](#configuration-notes).
6. Desktops with XDG autostart run `autostart/lightxdm-gpg-agent-tty.desktop`. If `SSH_AUTH_SOCK` is `gpg-agent`'s socket, it repeats `gpg-connect-agent updatestartuptty /bye` without a timeout. Otherwise it leaves the agent alone. On Wayland the compositor starts after the helper, so this refresh gives the agent the display for SSH passphrase prompts.

The entry runs once and exits. Plasma's System Settings lists it as "Not running" afterwards. See [installed paths](installation.md#configuration-lifecycle) for its location.

In the desktop, the [GPG check in `bash install.sh --verify-session`](cli-reference.md#check-the-setup) compares displays only if the SSH socket matches, a display is set and the agent replies. A match cannot prove autostart ran. On X11 the first refresh can supply `DISPLAY`.

To inspect the agent, run `gpg-connect-agent --no-autostart 'GETINFO std_startup_env' /bye | tr '\0' '\n' | grep DISPLAY`. systemd's `gpg-agent.socket` can start it even then. The leading `D` marks a data line, for example `D WAYLAND_DISPLAY=wayland-1` and, with Xwayland, `D DISPLAY=:0`.

**If you use `gpg-agent` for SSH and the desktop or compositor skips XDG autostart, add `gpg-connect-agent updatestartuptty /bye` to its startup.** Otherwise SSH passphrase prompts can appear on TTY1. On X11 this matters only if you set `SSH_AUTH_SOCK` to the agent's socket yourself, without `enable-ssh-support`, because the helper does not refresh the agent then. For `GPG agent display: fail` or `Activation display: fail`, [`bash install.sh --verify-session --sync-env`](cli-reference.md#check-the-setup) repairs and rechecks the running session only.

`bash install.sh --doctor` checks for a missing autostart entry or GPG helper. `--fix` restores missing files individually if the launcher and the start block need no recovery. **A broken symlink can trigger full recovery and replace the launcher.** Preview with [`bash install.sh --fix --dry-run`](cli-reference.md#repair).

[Uninstall](installation.md#what-uninstall-keeps) checks both recorded and default autostart paths.

The helper leaves the choice of `pinentry-program` to you. A graphical pinentry can use the desktop keyring to cache passphrases.

## Automated Setup (`--setup-gpg`)

Choose one command. Run it as your regular user without `sudo`. Setup edits `gpg-agent.conf` under `GNUPGHOME` or `~/.gnupg`. Use an absolute directory inside your home without symlinks.

```sh
bash install.sh --setup-gpg auto --dry-run                 # preview the change
bash install.sh --setup-gpg auto                           # choose pinentry from the desktop or saved setup
bash install.sh --setup-gpg auto --gpg-ssh                 # also enable SSH support
bash install.sh --setup-gpg auto --gpg-replace-pinentry    # comment out existing pinentry-program lines
bash install.sh --setup-gpg remove                         # remove the managed block
```

Choose `gnome` for `/usr/bin/pinentry-gnome3` or `kwallet` for `/usr/bin/pinentry-qt`. Specify the backend explicitly during an install with `--no-keyring`. **A change triggers an attempt to stop the agent with `gpgconf --kill gpg-agent`. This can lock cached signing keys.**

Arch's `pinentry` lists some required libraries as optional dependencies. The GNOME program needs `gcr`. The Qt program needs `kguiaddons` and `kwindowsystem`. A keyring can pull them in. Without them, setup leaves `gpg-agent.conf` unchanged and prints the commands to finish. Standalone setup exits with status 1 and a desktop install continues.

**Check for an existing `pinentry-program`.** A valid line outside the block prevents changes and reload even with `--gpg-ssh`. Use `--gpg-replace-pinentry` to comment it out.

**A later `--setup-gpg` keeps SSH support**, also with another pinentry, and says so. To turn it off, run `--setup-gpg remove` and then `--setup-gpg` again without `--gpg-ssh`.

**After enabling SSH support, log out and log in again on TTY1.** The launcher can then select the GPG SSH socket. Run `bash install.sh --verify-session` in the desktop.

**Fix any `pinentry-program` without a value or `enable-ssh-support` with trailing text before setup.** Check `--status` or `--doctor` for broken markers or a missing pinentry. See [GPG options](cli-reference.md#gpg-agent) for validation, automatic selection and file permissions.

**Uninstall leaves `gpg-agent.conf` alone.** To drop the block, first run `bash install.sh --setup-gpg remove` or `lightxdm-install --setup-gpg remove` without `sudo`, before package removal. Even if the block is gone, removal restores `# lightXDM replaced: ` lines unless another uncommented `pinentry-program` remains outside the block. In that case it leaves them commented and prints a note.

### For KDE Plasma

`~/.wayland-session` sources `~/.gpg-agent-kwallet` on Plasma.

### For XFCE and other non-Plasma environments

The X11 launchers and the Wayland launchers for GNOME, Budgie and custom sessions source the same helper under the name `~/.gpg-agent-gnome`.

## Let the Login Password Open Your Keys

A key keeps its own passphrase, but you type it only once. The keyring can store it, and [your login password opens the keyring](startx-autologin.md#keyring-unlock-trade-off).

1. Set up the graphical prompt with `bash install.sh --setup-gpg auto`. Add `--gpg-ssh` for keys that you use with SSH.
2. Sign something in the desktop. The passphrase window has a box for saving in the password manager. Tick it and type the passphrase.
3. From the next login on, signing a commit or using the SSH key asks for nothing.

**Whoever sits at your open desktop can then sign and log in as you, so lock the screen when you leave.** Do not tick the box for a key that must ask every time.

To forget a passphrase, delete its `GnuPG:` entry in Seahorse or KWalletManager. The line `no-allow-external-cache` in `gpg-agent.conf` removes the box from every prompt. If the box is missing on Plasma, set `PINENTRY_KDE_USE_WALLET=1` in [`environment.d`](installation.md#session-files-and-backups) and log in again.

This needs the keyring lines of the default setup. After an autologin or with `--no-keyring` the keyring asks for its own password first.

## Configuration Notes

- For manual setup put `pinentry-program` with either path above in `${GNUPGHOME:-~/.gnupg}/gpg-agent.conf`. Run `gpgconf --kill gpg-agent` to apply it on restart.
- For terminal pinentry add `export GPG_TTY=$(tty)` to Bash's `~/.bashrc` or zsh's `~/.zshrc` (`$ZDOTDIR/.zshrc` if set). In fish's `config.fish` use `status is-interactive && set -gx GPG_TTY (tty)`.
- Set `GNUPGHOME` in [`environment.d`](installation.md#session-files-and-backups) for the desktop. If it is unset, the helper asks systemd's generator for this one value, for up to five seconds. `~/.bashrc` is too late on every desktop. Commands at TTY1 do not see `environment.d`. The line `GNUPGHOME DEFAULT=@{HOME}/.local/share/gnupg` in `/etc/security/pam_env.conf` reaches both, for every login shell and **every account**.
- A working GPG SSH socket takes precedence over an inherited `SSH_AUTH_SOCK`. Otherwise the helper preserves a socket from `~/.xprofile` or `xinitrc.d` before looking for `$XDG_RUNTIME_DIR/ssh-agent.socket` and `$XDG_RUNTIME_DIR/gcr/ssh`.
- XFCE starts a new SSH agent unless `SSH_AGENT_PID` names a running process. With a socket and no PID, the helper starts an idle process that ends with the session. It exports its PID and the socket, even if `~/.xprofile` set the socket without exporting it. When available, `dbus-update-activation-environment --systemd SSH_AUTH_SOCK` passes it to D-Bus. An existing PID stays unchanged. Without a socket XFCE starts its own agent.
- GNOME, including GNOME Classic, starts GCR's socket and can replace `SSH_AUTH_SOCK`. With another socket already selected, the helper exports it, runs `systemctl --user start gcr-ssh-agent.socket` and then `systemctl --user import-environment SSH_AUTH_SOCK`. Each call has five seconds and failure does not stop login. GNOME leaves the running socket alone. A masked unit stays masked. Without a selected socket, or with GCR's own, GNOME uses GCR as usual.
