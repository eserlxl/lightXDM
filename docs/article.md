# lightXDM: A Display-Manager-Free Desktop Login Architecture for Arch Linux

With lightXDM, you type your password on TTY1, the first virtual console, and your desktop starts. The same password can unlock the keyring that holds your application secrets. Arch Linux supplies the login program, the session manager and the tools to start the display. lightXDM connects them through Pluggable Authentication Modules (PAM) and a start block in your login file. You choose the desktop once, when you set up the account.

## Motivation and design philosophy

lightXDM began in June 2025 with two goals: to get rid of the complexity that a display manager brings, and of the memory it uses. If one person always starts the same desktop on a computer, the console already has what a login needs. A program there checks the password, and the shell it opens can start the desktop.

During a normal login the first goal is largely met. In the [VM comparison](measurements/README.md) a plain console and lightXDM ran the same 14 processes at the login prompt, SDDM 21. With Bash as login shell, a login then passes through fewer than 300 lines of code in your home directory, which you can read and change. The optional picture before the password prompt adds a script of about 360 lines. The scripts behind all this are far larger. Setup, login modes, checks, repair, updates and removal come to more than 20,000 lines of code. None of them runs during a normal login.

The second goal is met only in part. In the same comparison lightXDM used 164 MiB less than SDDM at the prompt, but only 6 MiB less on the open desktop. Ly, a display manager for the text console, used about as little as lightXDM.

A simple login should also be easy to repair. Suppose your desktop closes as soon as you log in. You switch to TTY2 and find a login prompt. The same account and password should get you a shell there, even if every login on TTY1 starts the broken desktop. Where should those two logins take different paths?

The login shell already knows the account and terminal. If you usually type `startx` at the prompt, the shell's profile is a natural place to automate that command. [1, 2]

By the time the shell starts, two opportunities have passed. During authentication, a keyring module can use the password you typed. At session registration, the system can learn what kind of session to expect. That timing explains why lightXDM also edits the system login configuration. [3, 4, 5, 6]

The Bash installer can install desktop packages. It checks the selected launcher and copies it into your home directory. No lightXDM daemon waits for the next user. The [guides](README.md) cover setup and recovery.

## What a display manager does

A display manager can start a display server, present a greeter for choosing accounts and sessions, authenticate through PAM and launch the chosen session. Opening a PAM session with `pam_systemd` registers it with logind, the system service that tracks who is logged in and where. [3, 7]

On a shared computer, one person can leave applications running while another signs in. Some desktops also rely on the display manager for screen locking. [8, 9]

SDDM offers themes and can remember the last user and session. GDM manages local and remote displays for GNOME. GNOME Shell checks for GDM before enabling screen lock. LightDM supports interchangeable greeters, guest sessions and remote graphical login. [7, 9, 10, 11]

Ly puts a session chooser on the text console, with options including a shell. The greetd daemon works with a separate text or graphical greeter. It starts the requested program and brings the greeter back when that program exits. [12, 13]

lightXDM leaves the prompt to the console login. A display manager suits people who switch users, choose sessions at login or need a remote greeter. Keep GDM if you rely on GNOME's screen lock.

## Architecture

Solid blue boxes show the existing login path. Dashed orange boxes show what lightXDM supplies. The arrow to logind represents session registration.

![From getty through login and PAM to the shell. The TTY1 start block takes the X11 path through startx, xinit and .xinitrc or the Wayland path through .wayland-session and the compositor.](images/architecture.svg)

| Existing Linux mechanism | What lightXDM adds to it |
| --- | --- |
| systemd's `getty@.service` [14] | Checks TTY1 and can override its startup command. |
| `agetty` [15] | Sets arguments for a preset user or autologin. |
| `login` [4] | Can put a picture script before the password prompt. |
| PAM and `pam_systemd` with logind [3, 5] | Sets GNOME's session type before registration. |
| The login shell's profile [1] | Checks the terminal and recent starts. |
| `startx` and `xinit` [2, 16] | Supplies the desktop's `~/.xinitrc`. |
| Wayland compositors that start from a console [17] | Supplies `~/.wayland-session`. |
| `pam_gnome_keyring` and `pam_kwallet5` [6, 18] | Selects a module and adds missing login rules. |
| pacman hooks [19] | Renew eligible files and can flag a pending PAM update. |

## From the password to the desktop

### Before the shell starts

On TTY1, systemd starts `agetty` through `getty@tty1.service`. In the default mode, `agetty` collects the user name and passes it to `login`, which prompts for the password. The rules in `/etc/pam.d/login` and the files it includes govern authentication, account checks and opening the session. [4, 5, 14, 15]

Together, `pam_systemd` and logind provide a session identifier and a runtime directory, `XDG_RUNTIME_DIR`. The desktop has yet to start. The system can record a text session of type `tty` even if you spend the next hour in a graphical application. [3]

GNOME needs special handling, because its shell runs as a systemd user service and needs a login session that logind has registered as `wayland`. Before the first session rule, lightXDM inserts a block that checks the terminal and user. It applies only on TTY1 and to one login name, that of the machine login owner when it was written. This is the account responsible for shared settings. Here `pam_env.so` reads `/etc/lightxdm/gnome-session-type.conf`. This sets the default for `XDG_SESSION_TYPE` to `wayland` before `pam_systemd` runs, even with keyring unlock off. A later export cannot change the registration. For GNOME, `--verify-session` requires logind to report `wayland`. Without a session ID it skips this check. [3, 20]

### The decision in the login file

Bash reads `~/.bash_profile` at login. The supplied profile checks for an interactive shell on `/dev/tty1` with both `DISPLAY` and `WAYLAND_DISPLAY` empty. This happens before `~/.bashrc` can replace the shell. For zsh and fish, lightXDM offers equivalent start blocks. [1]

The marker `~/.config/lightxdm/no-autostart` pauses automatic startup. Otherwise the block prefers an executable `~/.wayland-session` and falls back to `startx` if available. That priority explains why an explicit X11 install removes the Wayland launcher.

With a launcher selected, `lightxdm.autostart=0` on the kernel command line skips the desktop for one boot. An optional delay lets a keypress skip it for one login. Neither escape counts as a launch.

The graphics driver may still be loading. While logind reports `CanGraphical` as `no` for `seat0`, the block waits up to five seconds. If the wait expires, it proceeds and looks back 25 seconds further when it counts recent starts. Otherwise repeated waits could hide a series of failed starts. [21]

The block checks timestamps in the account's state and runtime directories. By default, three previous attempts within 30 seconds make the next login stop at a shell and try to set the pause marker. Three quick logouts can therefore look like three crashes. A hung session never trips this check. If neither directory can record a new attempt, the shell stays open.

By default, `exec` replaces the shell with the launcher. When the session ends, the getty service can start another login. [1, 14]

### Where X11 and Wayland diverge

For X11, `startx` calls `xinit`, which starts the X server and its first client, normally `~/.xinitrc`. The XFCE template ends with `exec startxfce4`. If it started the desktop in the background and exited, `xinit` would see its first client finish and shut down the server. [2, 16]

On Wayland the compositor is the display server. Sway can start directly from a console. For GNOME, `~/.wayland-session` ends with `exec /usr/bin/gnome-session`. Plasma and Budgie have their own launchers. All three bypass `startx`. [17, 22]

### Which programs see the display

The launchers export `DESKTOP_SESSION`, `XDG_CURRENT_DESKTOP` and `XDG_SESSION_TYPE`. X11 scripts import `environment.d` settings through systemd's generator when available, preserving `DISPLAY` and `XAUTHORITY` from `startx`. They read `~/.xprofile` after the exports, so it can override them. [2, 23]

Programs started by D-Bus or the systemd user manager can inherit different variables from programs started in a terminal. The i3 template sends desktop variables to both services. On Wayland the GPG helper runs before the compositor. An autostart entry later tells the agent where to show passphrase prompts. [1, 23, 24, 25]

## Why the keyring needs a password

A fingerprint can get you into your account and leave your keyring locked. If authentication ends there, PAM has no password to pass on. With a matching password, the module can unlock the keyring without involving the shell. [5, 6, 18]

lightXDM selects KWallet for Plasma and GNOME Keyring for the other built-in desktops. Custom sessions can use either. The installer checks `/etc/pam.d/login` for two rules and adds whichever are missing. [6, 18]

The `auth` line uses `[default=ignore]`. PAM runs the module and ignores its answer, even success. GNOME Keyring can unlock during authentication or save the password for session startup. The module can report success for saving a password it has yet to check. With `optional`, that success could decide the result if all other authentication rules left it undecided. [5, 6]

The `session` line uses `optional` so a keyring failure need not prevent login. GNOME Keyring's `auto_start` lets the module start its daemon. KWallet's `force_run` lets the session hook start its service even on a text console. The service waits for `/usr/lib/pam_kwallet_init` to send the desktop environment before opening the wallet. Custom sessions may need to start this helper themselves. [6, 18, 26, 31]

Autologin supplies no password. The keyring can prompt later. An encrypted home managed by systemd-homed may need the password before the shell can start. lightXDM adds no password-change rule, so changing the account password can leave the keyring using the old one. The [KWallet guide](kwallet-autounlock.md) covers this case. [27]

## Login modes and the picture on TTY1

The default prompt asks for a user name and password. Keyring unlock is optional. A preset user saves typing the name. Autologin skips both prompts. Both alternatives write their command to the same `getty@tty1` drop-in (`lightxdm-autologin.conf`) and add `10-lightxdm-prompt.conf` so TTY1 starts immediately under `Type=simple` instead of waiting for `Type=idle`. For a preset user, `agetty --skip-login` passes the name to the login program, which still asks for the password. For autologin, `agetty --autologin` requests a login that skips authentication. Switching with `--login-mode autologin` also removes lightXDM's keyring rules. The standalone `lightxdm-autologin` leaves PAM alone. [4, 15]

For a preset user, `/etc/lightxdm/tty1-login` draws Tux or the Arch Linux logo with console characters. On a suitable framebuffer it draws a smoother copy over them in the background and keeps it for later prompts. A small screen can get text alone. A local `/etc/lightxdm/tty1.issue` takes precedence. The script ends with `exec /usr/bin/login "$@"`. The program that draws the picture never asks for a password. The [TTY1 guide](startx-autologin.md) describes the choices.

## Who owns the configuration

### One machine, several home directories

A second account can choose i3 while the first runs Plasma. Both logins use the same PAM file. If its only keyring rules are for KWallet, the second user's password cannot unlock GNOME Keyring through PAM.

On a clean machine the first full install records the desktop account's numeric user ID in `/etc/lightxdm/owner-uid`. This machine login owner manages shared settings. Other accounts can set up their own login files for installed desktops. An older setup without an owner record requires an explicit decision before an update can change shared settings.

The owner's commands lock the shared settings before changing them. Before disabling a display manager for password login, lightXDM checks the TTY1 boot configuration and looks for a PAM authentication rule independent of the keyring. It records the keyring backend and the display managers it disables.

### When a copy becomes an edit

By default, lightXDM stores each account's records in `~/.local/state/lightxdm`. The desktop, package choices and keyring settings go into `install-choices`. The file `installed-dotfiles` holds a SHA-256 checksum per path. A manual `lightxdm-update` first checks for a match with the current template. Otherwise it compares the file with the recorded checksum. Only when that record is missing does it consult the history of shipped templates. A Wayland launcher must also be executable.

Suppose you restore yesterday's launcher after an upgrade. It may match a released version exactly. Its checksum still differs from the last one lightXDM wrote for you. The update leaves your version in use. A replacement appears beside it, as `*.lightxdm-new`, once a later release changes the template. A previously installed file you deleted stays deleted. There is an exception for zsh and fish. A manual update replaces a managed start block as a whole, including edits inside its markers.

The AUR package updates templates under `/usr/share/lightxdm`. What about the copies in people's homes? Version 1.7.0 added a pacman hook that runs after installation or upgrade. It uses `setpriv` so each eligible account renews its own files. The process has no terminal. Only the exit status comes back. An old copy must match both the account's checksum and a shipped template. It needs the expected permissions, one hard link, the same desktop and no pending replacement. Shell blocks have their own list of known checksums. [19, 28]

The hook can renew the preset user's unedited picture script outside that lock. PAM and ownership stay unchanged. A second hook flags `/etc/pam.d/login.pacnew` only if the keyring record or GNOME session configuration exists. The owner's manual update respects package removals and re-enabled display managers. It uses backups, the packaged file and pacman history to distinguish lost PAM rules from deliberate removals. The [installation guide](installation.md#updating-the-pam-login-file) explains how this can go wrong.

### What can be undone

An explicit install backs up an unfamiliar login file as `*.lightxdm.bak` or records its absence with `*.lightxdm.absent`. It can replace a recognized shipped copy without a backup. Distinct later edits go to `*.lightxdm-edited`. Writing beside the destination and renaming protects the previous file if writing fails.

When enabling autologin, lightXDM saves the affected files and checks the effective getty command. If verification fails, it tries to restore the previous configuration. A full install can stop with changes in place. It reports the failed step and leaves an `install-pending` marker when possible.

Uninstall restores home backups, saves edited launchers and removes managed files. It deletes managed zsh and fish blocks, including edits inside them. The owner's uninstall also removes identifiable PAM additions and tries to re-enable recorded display managers. If unrelated PAM edits remain, it keeps them and retains the backup for review. Packages and user templates stay. Removing the package alone leaves the [configuration](installation.md#uninstall) behind.

## Testing

The behavior suite uses temporary homes and substitutes for system commands. It checks which launcher ran, which files survived a failure and whether a preview wrote anything. The 21 case files in `tests/run.sh` each cover a group of checks.

The Arch container test resolves desktop package lists and tries correct and incorrect passwords through PAM. It opens and closes sessions, varies the account and terminal for the GNOME rules, replaces a packaged login file and checks that uninstall restores the original.

The QEMU test types credentials on TTY1 in a booted guest. It checks the active login, desktop processes, display type and the keyring's `Locked` property over D-Bus. A repeat login tests an existing keyring. A recovery scenario breaks the launcher and types a command at the resulting shell. The [development guide](development.md) describes the scenarios.

## Resource use

The [VM comparison](measurements/README.md) covers a TTY1 login with manual `startx`, lightXDM, Ly and SDDM. It measures memory and process counts after 60 seconds at the prompt and 60 seconds after Xfce is ready. The clock stops when the Xfce windows are visible and sampled pixels match a reference picture. Each figure below is the median of ten logins.

From the password to the desktop, SDDM needed 1.24 seconds, lightXDM 1.76 and Ly 1.79. SDDM is ahead mainly because its X server already runs for the greeter. The other two start X after the password, which takes almost 0.4 seconds. Xfce itself also came up 0.13 seconds sooner under SDDM. The cause was not examined. Between lightXDM and Ly the ten logins show no clear difference. lightXDM's lines in the login file and its `~/.xinitrc` took 0.03 seconds. The clock starts at the Enter after the password. It leaves out the user name, which lightXDM's default prompt asks for and Ly and SDDM remember.

At the login prompt, 307 MiB of memory were in use with lightXDM, 305 with Ly, 304 with plain TTY1 and 471 with SDDM. SDDM's greeter ends at login. On the idle desktop the four medians lie between 522 and 535 MiB, with SDDM 6 MiB above lightXDM. So lightXDM saves memory while the computer waits for a login. It hardly saves any afterwards, and it is not the fastest way to the desktop. These figures come from one virtual machine with a software-drawn display. Other hardware and desktops will give others.

## Known limitations

lightXDM targets Arch Linux and compatible derivatives with Bash, pacman, systemd and the Arch login files. The console keymap at the password prompt may differ from the desktop layout. The prompt has no on-screen keyboard and speaks only after you set up a console screen reader. Shells other than Bash, zsh and fish need their own integration. [29]

There is one machine login owner and one automatic desktop per account on TTY1. lightXDM offers no greeter, graphical user switching or remote login screen. Ly can still occupy another console. Only the owner's TTY1 login gets the GNOME session-type rule. Keyring rules can affect other console logins. [12]

lightXDM does not apply a greeter's language selection or run its display setup scripts. Plasma can start while logind still sees a text session. lightXDM does not relay desktop activity to logind for idle policies. [3, 21]

GNOME cannot lock the screen without GDM. On X11, light-locker depends on LightDM. Removing the display manager can therefore leave a working desktop without a working lock. [9, 30]

Autologin gives anyone at the keyboard access to the account. Even if the desktop never opens, repeated failures can leave that person at a shell. With password login, the optional `return-to-shell` setting leaves an authenticated shell on TTY1 after a desktop crash or logout.

Custom sessions need their programs installed separately. The importer accepts a subset of desktop entry commands and refuses field codes and backslash escapes. A custom Wayland session may also need its own Polkit agent and autostart handling. The [Polkit](polkit-support.md) and [GPG agent](gpg-agent.md) guides explain what the supplied launchers arrange.

Automatic updates depend on the account's files being accessible. A home directory mounted only at login can miss a package update without any warning.

## Conclusion

lightXDM set out to make the login less complex and to save memory. No program of its own waits for the next login, and the files that start the desktop are short enough to read. The memory saved beside SDDM matters mostly until the desktop opens.

Consider the broken desktop again. If TTY2 has a getty, PAM can check your password on either console. The login file starts graphics only on TTY1, so TTY2 gives you a shell to repair it. That division of work suits a machine where the same login usually leads to the same desktop.

## References

1. bash(1) <https://man.archlinux.org/man/bash.1.en>
2. startx(1) <https://man.archlinux.org/man/startx.1.en>
3. pam_systemd(8) <https://man.archlinux.org/man/pam_systemd.8.en>
4. login(1) <https://man.archlinux.org/man/login.1.en>
5. pam.d(5) <https://man.archlinux.org/man/pam.d.5.en>
6. GNOME Keyring, PAM module <https://raw.githubusercontent.com/GNOME/gnome-keyring/master/pam/gkr-pam-module.c>
7. LightDM Display Manager <https://github.com/ubuntu/lightdm>
8. GNOME Help, Log out, power off or switch users <https://help.gnome.org/gnome-help/shell-exit.html>
9. GNOME Shell, loginManager.js <https://raw.githubusercontent.com/GNOME/gnome-shell/main/js/misc/loginManager.js>
10. sddm.conf(5) <https://man.archlinux.org/man/sddm.conf.5.en>
11. GDM, GNOME Display Manager <https://github.com/GNOME/gdm>
12. Ly, project README <https://github.com/fairyglade/ly>
13. greetd(1) <https://man.archlinux.org/man/greetd.1.en>
14. systemd, getty service template <https://raw.githubusercontent.com/systemd/systemd/main/units/getty@.service.in>
15. agetty(8) <https://man.archlinux.org/man/agetty.8.en>
16. xinit(1) <https://man.archlinux.org/man/xinit.1.en>
17. sway(1) <https://man.archlinux.org/man/sway.1.en>
18. KDE, KWallet PAM module <https://raw.githubusercontent.com/KDE/kwallet-pam/master/pam_kwallet.c>
19. alpm-hooks(5) <https://man.archlinux.org/man/alpm-hooks.5.en>
20. pam_env(8) <https://man.archlinux.org/man/pam_env.8.en>
21. org.freedesktop.login1(5) <https://man.archlinux.org/man/org.freedesktop.login1.5.en>
22. Wayland Architecture <https://wayland.freedesktop.org/architecture.html>
23. environment.d(5) <https://man.archlinux.org/man/environment.d.5.en>
24. dbus-update-activation-environment(1) <https://man.archlinux.org/man/dbus-update-activation-environment.1.en>
25. gpg-agent(1) <https://man.archlinux.org/man/gpg-agent.1.en>
26. KDE, pam_kwallet_init <https://raw.githubusercontent.com/KDE/kwallet-pam/master/pam_kwallet_init>
27. pam_systemd_home(8) <https://man.archlinux.org/man/pam_systemd_home.8.en>
28. setpriv(1) <https://man.archlinux.org/man/setpriv.1.en>
29. vconsole.conf(5) <https://man.archlinux.org/man/vconsole.conf.5.en>
30. light-locker, project README <https://github.com/the-cavalry/light-locker>
31. KDE, KWallet service startup <https://raw.githubusercontent.com/KDE/kwallet/master/src/runtime/ksecretd/main.cpp>
