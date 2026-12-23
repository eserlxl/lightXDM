# GPG Agent Integration

lightXDM initializes `gpg-agent` when your desktop session starts so it is ready for GPG signing, encryption, and optional SSH authentication.

## How It Works

When you log in, your session script (`~/.xinitrc` on X11 desktops, `~/.wayland-session` on Plasma, GNOME, and Budgie) sources a helper script that:

1. Checks `~/.gnupg/gpg-agent.conf` (`$GNUPGHOME/gpg-agent.conf` when `GNUPGHOME` is set) before starting the agent or opening the path. When the configuration is absent or resolves to a regular file, it starts `gpg-agent` via `gpg-connect-agent /bye`; if an existing path is not a regular file (such as a FIFO, directory, or broken symlink), it skips `gpg-agent` startup, configuration reading, and startup-tty refresh so a special file cannot block desktop startup.
2. Points `SSH_AUTH_SOCK` at the socket from `gpgconf --list-dirs agent-ssh-socket` when all three hold: a regular `~/.gnupg/gpg-agent.conf` (`$GNUPGHOME/gpg-agent.conf` when `GNUPGHOME` is set) has an `enable-ssh-support` line (with only optional surrounding whitespace), no `enable-ssh-support` line in the file has trailing text (such as a `# comment` or extra argument, which causes `gpg-agent` to reject the whole file), and the reported socket path exists as a socket. When `gpg-agent.conf` has a `--setup-gpg` block, `install.sh --doctor` and `install.sh --status` name a malformed `enable-ssh-support` line (and `--status --json` reports `ssh_support` as `false` whenever one is present).
3. Refreshes the agent's startup tty with `gpg-connect-agent updatestartuptty /bye` when step 1 ran `gpg-agent`.
4. If `SSH_AUTH_SOCK` is still empty, exports the first agent socket found: OpenSSH's `$XDG_RUNTIME_DIR/ssh-agent.socket` (`ssh-agent.socket`), then the GCR SSH agent's `$XDG_RUNTIME_DIR/gcr/ssh` (`gcr-ssh-agent.socket`), preserving any inherited `SSH_AUTH_SOCK` even when GPG setup was skipped.
5. On every desktop, `autostart/lightxdm-gpg-agent-tty.desktop` re-runs that refresh inside the session, so SSH passphrase prompts reach the desktop on Wayland, where the helper runs before the compositor starts. lightXDM installs the entry under an absolute `$XDG_CONFIG_HOME` and uses `~/.config` when the variable is unset, empty, or relative.
   The entry runs once at login and exits, so Plasma's System Settings Autostart page lists it as "Not running", which is expected. Run `bash install.sh --verify-session` (or `--verify-session --json`) inside the desktop session to check this automatically as the `GPG agent display` (`gpg_agent_display`) check: when `SSH_AUTH_SOCK` points at `gpgconf --list-dirs agent-ssh-socket`, it queries `gpg-agent` with `--no-autostart` (never starting the agent or prompting) and verifies that the startup environment matches the session's `WAYLAND_DISPLAY` (on Wayland) or `DISPLAY` (on X11, where the default screen number is ignored, so `:0` and `:0.0` match), skipping when another SSH agent (the line names both sockets) or none is active, `gpgconf`/`gpg-connect-agent` is missing, no display variable is set, or the agent is not running. To inspect the raw startup environment manually, `gpg-connect-agent --no-autostart 'GETINFO std_startup_env' /bye | tr '\0' '\n' | grep DISPLAY` prints data lines such as `D WAYLAND_DISPLAY=wayland-1` and, with Xwayland, `D DISPLAY=:0` on a Wayland session; the leading `D` marks a `gpg-connect-agent` data line. On X11 the session script's own refresh (step 3) already records `DISPLAY`, so this check confirms the autostart entry only on a Wayland session.

A custom compositor without XDG autostart support needs `gpg-connect-agent updatestartuptty /bye` in its own startup; otherwise `bash install.sh --verify-session` reports `GPG agent display: fail` with that fix and SSH passphrase prompts can target TTY1 instead of the desktop. To apply that fix (and any failing `Activation display` sync) for the current session only and recheck both checks in one step, run `bash install.sh --verify-session --sync-env` inside the desktop session (or add `--dry-run` to preview; refuses root, `--json`, and SSH sessions); future logins still need the command in the compositor's startup.

Run `bash install.sh --doctor` to check for a missing autostart entry or GPG helper for the installed desktop. If those files are all that need repair, `bash install.sh --fix` restores them individually and preserves edits to the launcher. Use `bash install.sh --fix --dry-run` to preview the repair.

Uninstall reads the recorded autostart paths and also checks the old `~/.config/autostart` location. Current installs save a custom `XDG_STATE_HOME` in `~/.lightxdm-state-home` so uninstall discovers the record automatically even after `sudo` clears the environment. For older installations without that file, pass the original absolute `XDG_STATE_HOME` through `sudo`, for example `sudo XDG_STATE_HOME="$XDG_STATE_HOME" bash uninstall.sh`.

These scripts do not enable a `pinentry-program` or desktop keyring integration by default; run `bash install.sh --setup-gpg auto` (with optional `--gpg-ssh`, `--gpg-replace-pinentry` and `--dry-run`) to configure them automatically, or edit `~/.gnupg/gpg-agent.conf` manually.

## Automated Setup (`--setup-gpg`)

To configure keyring-backed GPG passphrase caching and optional SSH agent support in `${GNUPGHOME:-~/.gnupg}/gpg-agent.conf` without `sudo`:

```sh
bash install.sh --setup-gpg auto --dry-run                 # preview pinentry backend from your desktop/install choices
bash install.sh --setup-gpg auto                           # write fenced pinentry-program block and reload gpg-agent
bash install.sh --setup-gpg auto --gpg-ssh                 # also add enable-ssh-support inside the managed block
bash install.sh --setup-gpg auto --gpg-replace-pinentry    # comment out unmanaged pinentry-program lines and add the block
bash install.sh --setup-gpg remove                         # remove lightXDM's fenced block (restoring replaced lines when safe) and reload gpg-agent
```

- Pass `gnome` (`/usr/bin/pinentry-gnome3`), `kwallet` (`/usr/bin/pinentry-qt`), or `auto` (resolves from active `--keyring`/`--de`, saved `install-choices`, readable `/etc/lightxdm/pam-keyring`, readable `/etc/pam.d/login` `pam_kwallet5.so` / `pam_gnome_keyring.so` lines, or detected Plasma vs other desktops), or combine `--setup-gpg` with an install command (`--de <id>` or `--install-session <path>`).
- When `gpg-agent.conf` already has a `pinentry-program` line outside the lightXDM block, `gnome`, `kwallet` and `auto` leave the file as it is: they add no block, do not update a lightXDM block already there, and do not reload `gpg-agent`, and `--gpg-ssh` adds nothing (add `enable-ssh-support` yourself). Pass `--gpg-replace-pinentry` (with `gnome`, `kwallet`, or `auto`, optionally with `--gpg-ssh` and `--dry-run`) to comment out each outside `pinentry-program` line under `# lightXDM replaced: `, write or update the managed block while keeping the file mode, and reload `gpg-agent`; `--setup-gpg remove` later uncomments those exact `# lightXDM replaced: ` lines (even when the managed block was already removed) only when no other uncommented `pinentry-program` line remains outside the block, keeping the file mode and reloading `gpg-agent` (otherwise it leaves them commented and logs a note). A value-less `pinentry-program` line or an `enable-ssh-support` line with trailing text (such as a `# comment`) outside the block, both of which `gpg-agent` refuses, still stops with an error (`--dry-run` and `--gpg-replace-pinentry` included), leaving the file untouched until you fix or remove that line. Next to an outside `pinentry-program` line without `--gpg-replace-pinentry`, such a line inside the lightXDM block is only named (exit 0, file untouched, no reload): fix or remove it yourself. Otherwise they write or update the fenced block.
- Updates write atomically inside `# >>> lightXDM GPG setup >>>` .. `# <<< lightXDM GPG setup <<<` (`0700` directory creation, `0600` config permissions), validate regular executable `pinentry` and in-`$HOME` `$GNUPGHOME` paths before modifying files, surface state and broken markers/pinentry paths in `install.sh --status [--json]` and `--doctor [--json]`, and reload via `gpgconf --kill gpg-agent` (`remove` removes `gpg-agent.conf` when no other settings remain). `uninstall.sh` does not touch `gpg-agent.conf`, lightXDM's block included: drop the block first with `bash install.sh --setup-gpg remove` as your user, without sudo (`lightxdm-install --setup-gpg remove` with the package, before `pacman -R lightxdm`).

### For KDE Plasma

-   **`~/.gpg-agent-kwallet` Script**: Sourced by `~/.wayland-session` (from `.wayland-session-plasma`) to start `gpg-agent`, set `SSH_AUTH_SOCK` when `enable-ssh-support` is enabled, and refresh the agent's tty.

### For XFCE and other non-Plasma environments

-   **`~/.gpg-agent-gnome` Script**: Sourced by `~/.xinitrc` on X11 desktops or `~/.wayland-session` on GNOME and Budgie to start `gpg-agent`, set `SSH_AUTH_SOCK` when `enable-ssh-support` is enabled, and refresh the agent's tty.

## Configuration Notes

-   **Keyring-Backed Passphrase Caching (`pinentry-program`)**: Run `bash install.sh --setup-gpg auto` (or pass `gnome` / `kwallet`), or manually set `pinentry-program` in `~/.gnupg/gpg-agent.conf` to `/usr/bin/pinentry-gnome3` or `/usr/bin/pinentry-qt` and reload the agent with `gpgconf --kill gpg-agent`.
-   **Terminal Pinentry (`GPG_TTY`)**: Add `export GPG_TTY=$(tty)` to `~/.bashrc` so interactive terminal shells report the active tty to `gpg-agent`.
-   **SSH Agent Support (`SSH_AUTH_SOCK`)**: `enable-ssh-support` in a regular `gpg-agent.conf` gives `gpg-agent` priority. Otherwise (including when GPG setup is skipped for a non-regular `gpg-agent.conf`), the `.gpg-agent-*` scripts preserve an existing `SSH_AUTH_SOCK` (for example, from `~/.xprofile` or `xinitrc.d`) and, only when `SSH_AUTH_SOCK` is empty, fall back to `$XDG_RUNTIME_DIR/ssh-agent.socket` and then `$XDG_RUNTIME_DIR/gcr/ssh`, whichever socket exists first. With no socket, an unset `SSH_AUTH_SOCK` stays unset.
