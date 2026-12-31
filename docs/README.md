# lightXDM technical reference

Start with [Quick start](../README.md#quick-start), read [why lightXDM exists](article.md#motivation-and-design-philosophy) or [follow a password from the console to the desktop](article.md#from-the-password-to-the-desktop).

For the AUR package substitute `lightxdm-install` for `bash install.sh`. Run clone commands from the repository root. See [all four package commands](installation.md#install-from-the-aur).

## Find a task

| Task | Read |
|---|---|
| Choose a desktop | [Desktop IDs, commands, keyrings and Polkit agents](features.md#multi-desktop-environment-support) |
| Check screen locking | [GNOME without GDM](installation.md#gnome-session-requirements) and [light-locker without LightDM](installation.md#screen-locking-with-light-locker) |
| Check requirements and install | [Dependencies](installation.md#dependencies), [text login](installation.md#try-a-text-login-first), [AUR](installation.md#install-from-the-aur) or [Git clone](installation.md#quick-install-arch-linux) |
| Set up another account | [Machine login owner and shared settings](installation.md#shared-login-settings) |
| Choose how to log in | [Login modes](startx-autologin.md#keyring-unlock-trade-off), [preset user and picture](startx-autologin.md#preset-user-type-only-your-password) and [one password for the disk and the desktop](startx-autologin.md#one-password-for-the-disk-and-the-desktop) |
| Start the desktop over SSH after a restart | [Start the desktop from another computer](startx-autologin.md#start-the-desktop-from-another-computer) |
| Set up the login shell | [Bash](startx-autologin.md#how-it-works), [zsh and fish](startx-autologin.md#zsh-and-fish-users) or [other shells](startx-autologin.md#other-login-shells) |
| Change a launcher or set session variables | [Session files and backups](installation.md#session-files-and-backups) |
| Import a session or create a template | [Custom sessions](installation.md#custom-sessions) and [import options](cli-reference.md#custom-sessions-and-templates) |
| See what changes and what survives an update | [Configuration lifecycle](installation.md#configuration-lifecycle) |
| Check the first login | [Verify the desktop session](installation.md#check-the-login) |
| Diagnose a locked keyring | [PAM and passwords](installation.md#keyring-unlock) and [KWallet troubleshooting](kwallet-autounlock.md#troubleshooting) |
| Set up GPG and SSH | [Agent startup](gpg-agent.md#how-it-works) and [pinentry setup](gpg-agent.md#automated-setup---setup-gpg) |
| Check password prompts and power actions | [Polkit agents](polkit-support.md#-manual-polkit-agent-startup) and [power policy](polkit-support.md#-power-actions-use-systemds-defaults) |
| Upgrade an older installation | [Assign the machine login owner and migrate old settings](installation.md#upgrading-an-existing-installation) |
| Update the installed files | [Package and Git updates](installation.md#package-updates) and [review pending changes](cli-reference.md#update) |
| Find out why the desktop did not come up | [What the next login says](startx-autologin.md#when-the-desktop-did-not-come-up) and [what a message after an update means](installation.md#package-updates) |
| Undo a package update that broke the desktop | [Take the packages back](startx-autologin.md#take-the-packages-back) |
| Handle `/etc/pam.d/login.pacnew` | [Compare, take over or merge the login file](installation.md#updating-the-pam-login-file) |
| Get a shell when the desktop fails | [Recovery](startx-autologin.md#recovery), [skip the desktop](startx-autologin.md#skip-the-desktop) and [read the log](startx-autologin.md#record-the-session-log) |
| Repair the setup or clear a pause | [Repair commands](startx-autologin.md#automated-diagnostics-and-repair) and [resume startup](startx-autologin.md#resume-automatic-startup) |
| Remove lightXDM | [Uninstall in each account](installation.md#uninstall) and [what stays](installation.md#what-uninstall-keeps) |
| Look up an option or exit code | [CLI reference](cli-reference.md), [root and user rules](cli-reference.md#root-and-user-rules) and [JSON output](cli-reference.md#json-output) |

## User guides

- [Installation](installation.md)
- [CLI reference](cli-reference.md)
- [Features](features.md)
- [TTY1 auto-start and autologin](startx-autologin.md)
- [KWallet auto-unlock](kwallet-autounlock.md)
- [GPG agent](gpg-agent.md)
- [Polkit](polkit-support.md)

## Maintainer guide

[Development](development.md) covers [project structure](development.md#project-structure), [script modules](development.md#script-modules), [checks](development.md#development), [QEMU logins](development.md#qemu-login-test) and [releases](development.md#release). See [VM comparison](measurements/README.md) for memory, process counts and time to a visible desktop.
