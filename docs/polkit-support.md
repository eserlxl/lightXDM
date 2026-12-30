# Polkit Integration for lightXDM

Polkit still handles [power actions](#-power-actions-use-systemds-defaults) without a display manager. [Check authorization](#-verifying-that-it-works) inside the desktop. With the AUR package use `lightxdm-install` instead of `bash install.sh`.

## • What is Polkit?

Polkit checks whether an application may perform a privileged action such as mounting a USB drive or rebooting. A desktop agent displays any password prompt.

## • Power actions use systemd's defaults

lightXDM installs no Polkit rule. By default, [systemd](https://github.com/systemd/systemd/blob/main/src/login/org.freedesktop.login1.policy) allows ordinary power-off, reboot, suspend and hibernate without authentication in an active local session, even with other sessions open. Inactive and remote sessions require administrator authorization. [UDisks](https://github.com/storaged-project/udisks/blob/master/data/org.freedesktop.UDisks2.policy.in) governs USB mounts.

### The rule older versions installed

Older releases installed `/etc/polkit-1/rules.d/49-nopasswd.rules`. The last rule granted power actions to active local `wheel` users on seat0. **The first 2025 rule allowed any `wheel` user every action under `org.freedesktop.udisks2.`, `org.freedesktop.login1.` and lowercase `org.freedesktop.upower.` without checking for an active session.** A later revision required administrator authentication.

`uninstall.sh` removes a recognized unmodified rule or restores the previous one from `49-nopasswd.rules.lightxdm.bak`. If a backup or absence marker exists, uninstall saves edits first. Without either record it keeps an unrecognized rule. The installer prints a compatibility notice for `--no-polkit-rule` and `--update` refuses it.

## • Manual Polkit Agent Startup

The [desktop table](features.md#multi-desktop-environment-support) names each agent. Every desktop except i3 starts its own. On XFCE an autostart entry of Arch's `xfce4-session` starts `polkit-gnome`. If you switch it off in Xfce's **Session and Startup** settings, no password dialog appears. i3 has no such entry, so its template starts the agent in `~/.xinitrc`.

```bash
if [ -x "${POLKIT_GNOME_AGENT:-/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1}" ]; then
  "${POLKIT_GNOME_AGENT:-/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1}" &
fi
```

X11 templates generated for [custom sessions](installation.md#custom-sessions) start `polkit-gnome` if installed. For a custom Wayland session, install an agent and start it from the compositor. On Sway with `polkit-gnome` add `exec /usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1` to the configuration.

## • Verifying That It Works

* Mount an ordinary USB drive from the file manager or with `udisksctl mount -b /dev/sdX1` using its partition name. Expect no password prompt.
* KDE shutdown and suspend should also work without a password.
* In Bash or zsh run `pkcheck --action-id org.freedesktop.login1.power-off --process $$`. In fish replace `$$` with `$fish_pid`. Expect exit `0`, normally with no output.
* `bash install.sh --verify-session` reports `Power-off` (`power_off` with `--json`) and skips the check without a session ID or `pkcheck`.

The [QEMU login test](development.md#qemu-login-test) (`bash tests/qemu-arch.sh`) tests Plasma and XFCE by default. Outside the `uwsm` test, it treats a `pkcheck` timeout as evidence that an agent is waiting for a password. It cannot verify that a dialog appeared.

## • Dependencies

The machine login owner's full install requests `polkit`, `udisks2`, `gvfs` and the [packages for your desktop](installation.md#dependencies). With `--no-packages`, install the common packages and the agent for your desktop yourself.

```sh
sudo pacman -S polkit udisks2 gvfs
sudo pacman -S polkit-kde-agent   # Plasma
sudo pacman -S lxqt-policykit     # LXQt
sudo pacman -S polkit-gnome       # XFCE and i3
```

## • Summary

| Feature        | Enabled By                          |
| -------------- | ----------------------------------- |
| USB mounting   | `udisks2` defaults                  |
| Reboot/Suspend/Hibernate | systemd's `login1` defaults |
| Brightness | lightXDM adds no rule |
| GUI prompt | [Your desktop's agent](features.md#multi-desktop-environment-support) |

**Keep the default rules unless you understand which additional privileges a change grants.** See the [ArchWiki on Polkit](https://wiki.archlinux.org/title/Polkit).
