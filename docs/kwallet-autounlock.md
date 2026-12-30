# KWallet Auto-Unlock via PAM

The [machine login owner](installation.md#shared-login-settings) configures `pam_kwallet5.so` for password login on TTY1. Enable KWallet. Make `kdewallet` the default, choose standard Blowfish encryption and use your login password. **[GnuPG wallets do not support PAM unlock](https://wiki.archlinux.org/title/KWallet).**

Plasma uses KWallet by default. For [custom sessions](installation.md#custom-sessions) install `kwallet-pam` yourself. With Sway installed, create the template if needed. Include `--keyring kwallet` in both preview and install. With the AUR package use `lightxdm-install` instead of `bash install.sh`.

```sh
bash install.sh --init-template --wayland --de sway
# Edit ~/.config/lightxdm/.wayland-session-sway as needed.
bash install.sh --dry-run --no-packages --de sway --keyring kwallet
bash install.sh --no-packages --de sway --keyring kwallet
```

The wallet opens after `/usr/lib/pam_kwallet_init` supplies the session environment. Plasma runs it through its user unit `plasma-kwallet-pam.service`. Start it yourself under Sway, window managers without autostart and `uwsm`, whose systemd autostart skips it.

- On Sway, if `~/.config/sway/config` is missing, run `install -Dm644 /etc/sway/config ~/.config/sway/config` first. Add `exec /usr/lib/pam_kwallet_init` to that file. On another compositor use its startup configuration.
- On X11 put `/usr/lib/pam_kwallet_init &` above the last `exec` in `~/.config/lightxdm/.xinitrc-<id>` and reinstall with `bash install.sh --no-packages --de <id> --keyring kwallet`.

**[`--keyring`](cli-reference.md#login-and-keyring) conflicts with built-in IDs, `--no-keyring` and `--init-template`.** Custom templates use [`~/.gpg-agent-gnome`](gpg-agent.md#for-xfce-and-other-non-plasma-environments) for either backend.

## How it works

The owner's install adds each missing rule separately under the [PAM backup and rollback rules](installation.md#keyring-unlock). A preview shows additions and any previous managed backend lines to remove.

```text
auth       [default=ignore]   pam_kwallet5.so
session    optional   pam_kwallet5.so force_run
```

**Without `force_run` the module skips startup when PAM sees a text session on TTY1. The wallet stays locked.** lightXDM keeps an existing `pam_kwallet5.so` session line. If `bash install.sh --doctor` warns, add `force_run` to that line yourself.

## Troubleshooting

- **`passwd` does not re-encrypt `kdewallet`.** Use **Change Password** in `kwalletmanager`. `bash install.sh --doctor` compares days in UTC. It warns if a Blowfish `kdewallet.kwl` was last written on an earlier day than the password change. A write on the same day or later hides the warning even if the old password still applies. A clean check cannot prove a match.
- Run `bash install.sh --verify-session` in the desktop. For `kwallet collection 'kdewallet' is unavailable` read the reason. In custom sessions with `PAM_KWALLET5_LOGIN` set, check `/usr/lib/pam_kwallet_init`. Otherwise check D-Bus and PAM first.
- If `pam_kwallet5.so` is missing, install `kwallet-pam` before relying on unlock.
- **Autologin supplies no password.** Unless its password is empty, KWallet stays locked and prompts later. See [switching modes and removing keyring rules](startx-autologin.md#keyring-unlock-trade-off).
- If you use a custom PAM stack, adjust the `pam_kwallet5.so` lines in `/etc/pam.d/login` accordingly.
