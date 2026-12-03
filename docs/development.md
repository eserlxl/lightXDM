# Development

How the repository is laid out and how to check a change before sending it.

```sh
bash lint.sh               # ShellCheck, template history, Python syntax, and repo integrity checks
bash tests/run.sh          # behavior suite and Python unit tests (--strict also fails on skipped checks)
bash tests/docker-arch.sh  # package lists and real PAM checks in an Arch container (needs Docker)
bash tests/qemu-arch.sh    # real TTY1 password logins in QEMU VMs (needs Docker and KVM; slow)
```

Both `tests/docker-arch.sh` and `tests/qemu-arch.sh` accept `--strict` (or
`LIGHTXDM_STRICT_TESTS=1`) to exit 1 instead of 0 when a missing prerequisite causes a `SKIP`.

`install.sh` and `uninstall.sh` recognize a home file that an older lightXDM version installed by
its sha256 in `dotfiles/template-history.sha256`, which lists every version of every bundled
template, so the check also works in a copy without `.git`. After editing a template in
`dotfiles/`, regenerate the list through a temporary file, so a run that fails or refuses (as in a
shallow clone) leaves the list as it was:
`bash tests/template-history.sh > dotfiles/template-history.sha256.tmp && mv dotfiles/template-history.sha256.tmp dotfiles/template-history.sha256`;
`bash tests/template-history.sh --check` (run by `lint.sh` and `tests/run.sh`) fails until the list
matches the git history.

## Project Structure
```
lightXDM/
├── README.md
├── install.sh
├── lib/                     # modules install.sh sources (common.sh: log, script_cmd, doc_path, check_root)
├── enable-autologin.sh
├── uninstall.sh
├── lint.sh
├── alpm/
│   └── lightxdm-login-pacnew.hook  # packaged pacman hook: runs pam/login-pacnew-note.sh after util-linux updates
├── aur/
│   └── aurgen.install.yaml  # aurgen config of the lightxdm AUR package; aurgen generates the other aur/ files
├── bin/                     # lightxdm-install, -update, -uninstall, -autologin: the package's /usr/bin launchers
├── dotfiles/
│   ├── .gpg-agent-gnome
│   ├── lightxdm-gpg-agent-tty.desktop
│   ├── .wayland-session-plasma
│   ├── .wayland-session-gnome
│   ├── .wayland-session-budgie
│   ├── .xinitrc-xfce
│   ├── .xinitrc-lxqt
│   ├── .xinitrc-lxde
│   ├── .xinitrc-mate
│   ├── .xinitrc-cinnamon
│   ├── .xinitrc-i3
│   ├── .bash_profile
│   └── template-history.sha256  # sha256 of every template version; tests/template-history.sh regenerates it
├── pam/
│   ├── gnome-session-type.conf
│   └── login-pacnew-note.sh  # reminds to run lightxdm-update while /etc/pam.d/login.pacnew waits; reads only
├── polkit/
│   └── 49-nopasswd.rules  # last rule older versions installed; frozen: uninstall.sh pins its sha256 in LIGHTXDM_OLD_POLKIT_HASHES and the tests install it as the old rule, so an edit fails them
├── docs/
│   ├── development.md
│   ├── features.md
│   ├── gpg-agent.md
│   ├── installation.md
│   ├── kwallet-autounlock.md
│   ├── polkit-support.md
│   └── startx-autologin.md
├── tests/
│   ├── cases/             # behavior test groups by feature, sourced by run.sh in a fixed order
│   ├── check_repo_integrity.py  # verifies aurgen manifest, ALPM hook, frozen SHA-256 files, and -B Python hygiene
│   ├── docker-arch.sh     # real PAM checks in an Arch container (needs Docker)
│   ├── fixtures.sh        # shared counters, stubs and fixtures that run.sh sources before the cases
│   ├── qemu-arch.sh       # real TTY1 logins in QEMU VMs (needs Docker and KVM)
│   ├── qemu/
│   │   ├── build-image.sh  # builds the VM image in a privileged Arch container
│   │   └── vmtest.py       # boots one VM, installs, types the TTY1 login, checks the session
│   ├── render-xinitrc.sh  # renders a bundled X11 launcher from lib/x11-startup.sh
│   ├── run.sh             # behavior suite entry point and Python unit tests (--strict fails on skipped checks; --help)
│   ├── template-history.sh  # prints or --check-verifies dotfiles/template-history.sha256 from git history
│   ├── test_repo_checks.py  # unit tests for check_repo_integrity.py (run by tests/run.sh, or python3 -B -m unittest discover -s tests)
│   └── test_vmtest.py     # host-side unit tests for qemu/vmtest.py (run by tests/run.sh, or python3 -B -m unittest discover -s tests)
└── LICENSE
```

## install.sh modules

`install.sh` is moving into modules under `lib/`, one per feature area: common, json, checks,
desktops, getty, choices, login-mode, guided, paths, gpg, shell-hooks, dotfiles, pam, sessions,
preflight, status, repair and doctor. A module holds functions only, moved from `install.sh`
unchanged; `install.sh` keeps its settings, constants and `main` with its argument parser, and
loads each module with `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` where its functions
stood, so the modules load from beside `install.sh` in a checkout, a copied tree or
`/usr/share/lightxdm`, and a missing module stops `install.sh` with "No such file or directory".
`lint.sh` lists every module and also checks it through `install.sh` with `shellcheck -x -a`, which
follows those source lines; the package installs `lib/` to `/usr/share/lightxdm/lib`; a test that
runs a copy of `install.sh` copies `lib/` beside it, and a test that reads a moved function's text
reads its module. `uninstall.sh` stays one file for now.

## QEMU login test

`bash tests/qemu-arch.sh [--strict] [--rebuild-image] [desktop | <from>:<to> | (<desktop>|<from>:<to>)+(autologin|loginmode|lightdm|relogin|recovery|package) ...]` (default: `plasma xfce`) proves the whole path on a real system: it builds an Arch Linux VM image in Docker with the requested desktops' packages (rebuilt only when the package set, `tests/qemu/build-image.sh` or the harness SSH key `id_vm.pub` changes), boots one VM per desktop with KVM, runs `install.sh --de <desktop>` as a test user, reboots, types the password at the TTY1 login, and checks twice that the desktop session starts (Xorg or Wayland as expected) and that PAM unlocked the keyring without a prompt. The second login proves an existing keyring unlocks too. An argument `<from>:<to>` (optionally `+<mode>`, such as `xfce:plasma+package`) installs `<from>`, then `<to>` in the same VM and checks `<to>` (for example, `xfce:plasma` verifies that switching desktops swaps the keyring PAM lines cleanly). An argument `<desktop>+autologin` installs with `--no-keyring --autologin`, checks `enable-autologin.sh --status`, and boots twice without typing a password. An argument `<desktop>+loginmode` boots with autologin, uses `--login-mode password` to switch to password login, verifies the owner UID, getty configuration and PAM keyring unlock at login, then uses `--login-mode autologin` and boots without a password again. An argument `<desktop>+lightdm` (for example, `xfce+lightdm`) adds `lightdm` and `lightdm-gtk-greeter` to the image, enables LightDM before installation, checks that `install.sh` disables and records it, runs both password logins and keyring checks, then runs `uninstall.sh` and checks that LightDM is enabled again, the `display-manager.service` link points to `lightdm.service`, and the state file is removed. An argument `<desktop>+relogin` (or `<from>:<to>+relogin`) logs out through the desktop's session manager (Plasma, XFCE, GNOME; other desktops are logged out by force with `loginctl terminate-user`), waits until the login prompt is back while the user's other processes (for example the keyring daemon) may still run, logs in again in the same boot and repeats the session and keyring checks. An argument `<desktop>+recovery` installs with `--no-keyring --autologin`, makes the session crash immediately, and proves that auto-start pauses with `getty@tty1` still active, the paused TTY1 shell executes a command typed through QMP, and repairing the launcher and ending that shell starts the desktop. An argument `<desktop>+package` tests the AUR package instead of the copied tree: it builds `lightxdm` from the tracked files (staged or not) with `aurgen --build-only local` in a temporary clone, so `aur/` stays untouched (it needs `aurgen` and `makepkg`), installs it with `pacman -U`, checks the post-install and post-upgrade notes, sets up with `lightxdm-install --de <desktop>`, runs both logins, then `lightxdm-update` and a third login, and ends with `sudo lightxdm-uninstall` and `pacman -R lightxdm`. VM disks are opened with `-snapshot`, so every run starts from the same clean image.

It needs Docker, `qemu-system-x86_64`, read/write access to `/dev/kvm`, `python3` and `ssh`, and prints `SKIP` when one is missing. Add `--strict` or set `LIGHTXDM_STRICT_TESTS=1` to exit 1 on a `SKIP`; the default is exit 0. The image is reused while the package set, `build-image.sh` and the harness SSH key `id_vm.pub` are unchanged (a missing `id_vm` or `id_vm.pub` makes a new key pair, so the next run rebuilds the image), and `--rebuild-image` forces a fresh image with current Arch packages. Images, the package cache and per-desktop logs and screenshots live in `${XDG_CACHE_HOME:-~/.cache}/lightxdm-vm` (`LIGHTXDM_VM_DIR`); `LIGHTXDM_VM_JOBS` sets how many VMs run at once (4 GiB each, default 2), and `LIGHTXDM_VM_KEEP=1` leaves each VM running after its first login for debugging. The test copies the working tree, so uncommitted changes are tested as they are.

## Release

The git tag `vX.Y.Z` is the only version source (there is no VERSION file): a fix bumps the patch
number, a new feature the minor number, a breaking change the major number. Before tagging, run every
gate on the final tree: `bash lint.sh`, `bash tests/run.sh --strict`, `bash tests/docker-arch.sh --strict`,
`bash tests/qemu-arch.sh --strict` with the login matrix the change needs (for example
`plasma gnome xfce xfce+autologin`), and `aurgen --build-only local`, which builds the package with
makepkg and checks it with namcap without installing it.

```sh
git tag -a vX.Y.Z -m "vX.Y.Z"
git push origin main vX.Y.Z
aurgen aur          # signed release tarball, GitHub release, PKGBUILD and .SRCINFO
aurgen aur-init     # first release only: sets up the local clone of the AUR repository
aurgen aur-deploy   # pushes PKGBUILD, .SRCINFO and lightxdm.install to the AUR
```

`aur/aurgen.install.yaml` decides the package layout (`bin/` to `/usr/bin`, the scripts, `lib/`, `dotfiles/` and
`pam/` to `/usr/share/lightxdm`, the README to `/usr/share/doc/lightxdm` and the guides to `/usr/share/doc/lightxdm/docs`), the signing key and the notes
pacman prints after install and upgrade and before removal. aurgen generates every other file in `aur/`,
and `aur/.gitignore` keeps them out of git.
