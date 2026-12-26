# KWallet Auto-Unlock via PAM

lightXDM uses pam_kwallet5 to automatically unlock your KDE Wallet (KWallet) at login, even without a display manager.

Plasma uses KWallet automatically. For a custom X11 or Wayland session with KDE applications, install `kwallet-pam` yourself, create and edit the session template, then choose KWallet during installation:

```sh
bash install.sh --init-template --wayland --de sway
# Edit ~/.config/lightxdm/.wayland-session-sway as needed.
bash install.sh --dry-run --no-packages --de sway --keyring kwallet
bash install.sh --no-packages --de sway --keyring kwallet
```

The wallet opens only after `/usr/lib/pam_kwallet_init` (from `kwallet-pam`) has run inside the session. Plasma and other desktops that run XDG autostart entries start it. Sway and most compositors and window managers do not, and systemd's autostart (used by `uwsm`) skips it, so start it yourself:

- Sway: add `exec /usr/lib/pam_kwallet_init` to `~/.config/sway/config` (without one, copy `/etc/sway/config` there first). Other compositors: run the same command from their startup configuration.
- X11: add `/usr/lib/pam_kwallet_init &` above the last `exec` line of your `~/.config/lightxdm/.xinitrc-<id>`, then install the session again with `bash install.sh --no-packages --de <id> --keyring kwallet`.

Custom sessions still require `--no-packages` and default to GNOME Keyring when `--keyring` is omitted; `--keyring gnome` selects that default explicitly. `--keyring` is refused for built-in desktop ids and together with `--no-keyring` or `--init-template`, before privilege checks or changes. Custom templates keep sourcing `~/.gpg-agent-gnome`; its shared helper supports either backend.

## How it works
- The installer creates a one-time backup of `/etc/pam.d/login` at `/etc/pam.d/login.lightxdm.bak`. `uninstall.sh` removes only the lines lightXDM added; it restores the backup when nothing else changed, and otherwise keeps your other edits and leaves the backup for review.
- It appends two PAM lines (`auth       [default=ignore]   pam_kwallet5.so` and `session    optional   pam_kwallet5.so force_run`) to `/etc/pam.d/login` if `pam_kwallet5.so` is not already configured.
- Switching a custom session from GNOME Keyring to KWallet removes only the GNOME Keyring lines lightXDM added. The preview shows the same removals and KWallet additions; uninstall handles these lines as usual.
- The `force_run` option ensures KWallet unlock runs even if no display manager is present. A `pam_kwallet5.so` session line that was already there is kept as it is: without `force_run` KWallet stays locked after a TTY1 login, `bash install.sh --doctor` warns, and you add the word to that line yourself.
- When you type your password to log in on TTY1, your wallet is unlocked for Plasma or the custom session using KWallet, as soon as the session has run `/usr/lib/pam_kwallet_init`.

## Troubleshooting
- Make sure your wallet password matches your login password. Because lightXDM adds only PAM `auth` and `session` lines, changing your account password with `passwd` does not re-encrypt `kdewallet`; `bash install.sh --doctor` warns when a Blowfish-encrypted `kdewallet.kwl` was last written before your last password change, and you can resync it with `kwalletmanager`'s Change Password. The check compares dates only: a wallet you opened with the old password after the change and that a program has written to since keeps the old password but no longer warns, so a clean `--doctor` does not prove the two passwords match.
- If `bash install.sh --verify-session` reports `Keyring: fail (kwallet collection 'kdewallet' is unavailable` in a custom session, the session most likely did not run `/usr/lib/pam_kwallet_init` (see above). The reason stands after `unavailable:`; a failed D-Bus query gives the same result.
- If the installer warns that `pam_kwallet5.so` is missing, install `kwallet-pam` before relying on automatic unlock.
- If you enable passwordless autologin (`enable-autologin.sh`), PAM does not receive a login password, so KWallet will stay locked and ask for its password in the desktop unless its password is empty; to switch an existing install cleanly to autologin without keyring PAM lines, run `bash install.sh --login-mode autologin` (or `bash install.sh --login-mode password` to switch back, or manually `sudo bash uninstall.sh --keyring-only`).
- If you use a custom PAM stack, adjust the `pam_kwallet5.so` lines in `/etc/pam.d/login` accordingly.
