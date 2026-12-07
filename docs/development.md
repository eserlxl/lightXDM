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
├── lib/                     # modules sourced beside the scripts (common.sh, x11-startup.sh, status.sh, doctor.sh, repair.sh, shell-hooks.sh, gpg.sh, sessions.sh, checks.sh, preflight.sh, guided.sh, login-mode.sh, uninstall-home.sh)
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

## Script modules

`install.sh` is moving into modules under `lib/`, one per feature area: common, json, checks,
desktops, getty, choices, login-mode, guided, paths, gpg, shell-hooks, dotfiles, pam, sessions,
preflight, status, repair and doctor (plus `lib/x11-startup.sh`). `lib/common.sh`,
`lib/x11-startup.sh`, `lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh`, `lib/shell-hooks.sh`,
`lib/gpg.sh`, `lib/sessions.sh`, `lib/checks.sh`, `lib/preflight.sh`, `lib/guided.sh` and
`lib/login-mode.sh` are already extracted (completing the third extraction wave). The four
planned Wave 4 sections below (`lib/desktops.sh`, `lib/dotfiles.sh`, `lib/pam.sh` and
`lib/choices.sh`) document the next extraction wave before moving their functions out of
`install.sh`.
`uninstall.sh` sources `lib/common.sh` and `lib/uninstall-home.sh` (target-home cleanup) while
keeping PAM, autologin, Polkit, display-manager rollback, preview collectors and `main` in
`uninstall.sh`.

A module holds functions only, moved from its entry script unchanged; the entry script keeps its
settings, constants, shared arrays/preview globals and `main` (guarded by
`[[ "${BASH_SOURCE[0]}" == "$0" ]]` so tests and `uninstall_home` can source it), and loads each
module with `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` so modules resolve beside the script
in a checkout, a copied or symlinked tree, or `/usr/share/lightxdm`, stopping with "No such file or
directory" if one is missing.

### Packaging, lint and fixtures

Installer diagnostics (`lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh`), installer shell-hook
management (`lib/shell-hooks.sh`), installer GPG setup (`lib/gpg.sh`), installer session
discovery/templates (`lib/sessions.sh`), installer environment/target/Xauthority checks
(`lib/checks.sh`), installer pre-install readiness checks (`lib/preflight.sh`), installer guided
onboarding (`lib/guided.sh`), installer login-mode switching/path checks (`lib/login-mode.sh`) and
uninstall target-home cleanup (`lib/uninstall-home.sh`) are already extracted.

- **Package paths:** `aur/aurgen.install.yaml`'s `lib:` section (`source: lib`,
  `destination: usr/share/$pkgname/lib`, `permissions: read-only`) installs every tracked file under
  `lib/` as `0644` to `/usr/share/lightxdm/lib/<area>.sh`. Keeping `uninstall.sh`, `lib/common.sh`
  and `lib/uninstall-home.sh` world-readable is required because `uninstall_home` and root
  `preview_home_dotfiles` re-source `uninstall.sh` after dropping root. `check_launcher_paths` in
  `tests/check_repo_integrity.py` verifies all four `/usr/bin/lightxdm-*` launchers (`bin/`),
  resolves each launcher's entry script under `/usr/share/lightxdm/`, parses each entry script's
  `. .../lib/<area>.sh` (or `source`) lines, and verifies every launcher, entry script and sourced
  module is packaged at its expected runtime path. `check_alpm_hook` (via `_parse_alpm_hook` and
  `_validate_alpm_hook_sections`) verifies `alpm/lightxdm-login-pacnew.hook` is packaged to
  `/usr/share/libalpm/hooks/lightxdm-login-pacnew.hook`, validates its `[Trigger]`
  (`Operation = Upgrade`, `Type = Path`, `Target = etc/pam.d/login`) and `[Action]`
  (`When = PostTransaction`, `Exec =`) sections, and verifies the `Exec =` script target exists
  under `pam/` and is packaged under `/usr/share/lightxdm/pam/`.
- **Lint entries:** `lib/common.sh`, `lib/x11-startup.sh`, `lib/status.sh`, `lib/doctor.sh`,
  `lib/repair.sh`, `lib/shell-hooks.sh`, `lib/gpg.sh`, `lib/sessions.sh`, `lib/checks.sh`,
  `lib/preflight.sh`, `lib/guided.sh`, `lib/login-mode.sh` and `lib/uninstall-home.sh` are listed
  in `scripts=()` in `lint.sh` (checked
  by its `git ls-files` completeness check). `lint.sh` checks
  each `lib/*.sh` standalone and also checks `install.sh`, `uninstall.sh`, `enable-autologin.sh`
  and `tests/render-xinitrc.sh` with `shellcheck -x -a` (following
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` via `source-path=SCRIPTDIR`). Cross-module
  caller outputs written only for outside readers (SC2034) and lowercase caller locals or unquoted
  associative-array nameref keys read across a module boundary (SC2154) must be preserved and
  annotated where standalone ShellCheck cannot see the caller. `tests/cases/sessions.sh` generates
  its `lint_py_fixture` stubs from `scripts=()` and greps `install.sh` and `lib/*.sh` so every guide
  reference keeps using `doc_path`.
- **Copied-tree and symlinked-tree fixtures:** Every temporary-tree fixture that runs `install.sh`
  already copies or symlinks the whole `lib/` directory beside the scripts (so new `install.sh`
  modules are picked up automatically), while simulated-root `sed` fixtures for `uninstall.sh` and
  `enable-autologin.sh` patch only the `lib/` modules those scripts source (`lib/common.sh` and
  `lib/uninstall-home.sh`):
  - `tests/cases/sessions.sh`: `$xinit_installer` (`install.sh` + `lib/`), `$spaced_root`
    (`install.sh`, `uninstall.sh`, `enable-autologin.sh`, `dotfiles/`, `pam/`, `lib/`),
    `autologin_require_password_case`'s `$root/sim` (`sed`-patched `enable-autologin.sh` + symlinked
    `lib/`), `autologin_identity_guards_case`'s `$root/sim` (`sed`-patched `enable-autologin.sh` and
    `lib/common.sh`).
  - `tests/cases/diagnostics.sh`: `$doc_past_repo` (`install.sh`, `enable-autologin.sh`,
    `dotfiles/`, `lib/`).
  - `tests/cases/packages.sh`: `$qemu_fixture` (symlinks `install.sh` + `lib/`), `$past_repo`
    (`install.sh`, `uninstall.sh`, `enable-autologin.sh`, `dotfiles/`, `polkit/`, `lib/`),
    `set_owner_cli_case`'s `$root/sim` (`sed`-patched `install.sh` + symlinked `lib/`, patching
    `$EUID` only in `install.sh` for `--set-owner`).
  - `tests/cases/login.sh`: `$lm_case/sim` (`install.sh`, `lib/`, `pam/gnome-session-type.conf`,
    and `sed`-patched `uninstall.sh` and `enable-autologin.sh`; the `uninstall.sh` patch only runs
    `--keyring-only`).
  - `tests/cases/uninstall.sh`: `$tty1_bin` (`sed`-patched `enable-autologin.sh` + symlinked
    `lib/`).
  - `tests/cases/options-rollback.sh`: `$dm_blk_sim` (`sed`-patched `uninstall.sh` + symlinked
    `lib/`, `dotfiles/`, `enable-autologin.sh`), `$hf_dir/unreadable_repo` (copied `uninstall.sh` +
    symlinked `lib/`, `dotfiles/`, `enable-autologin.sh`), `$unr_bak_sim`, `$upw_sim` and `$uos_sim`
    (`sed`-patched `uninstall.sh` and `lib/uninstall-home.sh` + symlinked `lib/common.sh`,
    `dotfiles/`, `enable-autologin.sh`), `$uop_sim`, `$uod_sim`, `$bth_sim` and `$uopm_sim`
    (`sed`-patched `uninstall.sh`, `lib/common.sh` and `lib/uninstall-home.sh` + symlinked
    `dotfiles/`, `enable-autologin.sh`).
  - Static checks kept on the entry scripts: `LIGHTXDM_KEYRING_LINES` stays in both `install.sh`
    and `uninstall.sh` (`tests/cases/sessions.sh`), and `LIGHTXDM_OLD_POLKIT_HASHES` stays in
    `uninstall.sh` (`tests/check_repo_integrity.py`).

### `lib/common.sh` (shared helpers across all entry scripts)

- **Source points:** `install.sh` (after top-level `readonly` constants), `uninstall.sh` (after
  `SCRIPT_DIR`) and `enable-autologin.sh` (after `SCRIPT_DIR`). `run_login_mode`
  (`lib/login-mode.sh`) sources `uninstall.sh` and `enable-autologin.sh` together in one privileged
  shell, so `lib/common.sh` can be sourced more than once in the same shell.
- **Shared settings & constants:** Declares `MACHINE_OWNER_FILE` (env-overridable default
  `/etc/lightxdm/owner-uid`) and `AUTOLOGIN_EXEC_RE` (systemd `ExecStart=` autologin regex) without
  `readonly` so re-sourcing `lib/common.sh` stays safe. Also reads `SCRIPT_DIR`, `LOGIN_FILE`,
  `EUID`, `SUDO_UID`, `SUDO_USER`, `PWD`, and test seam `LIGHTXDM_TRUSTED_ROOT`.
- **Package & lint:** `/usr/share/lightxdm/lib/common.sh` (world-readable `0644`, required when
  `uninstall.sh` re-sources it after dropping root); listed in `lint.sh` `scripts=()` and followed
  by `shellcheck -x -a` from `install.sh`, `uninstall.sh` and `enable-autologin.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `log` | `install.sh`, `lib/*` modules, `lib/common.sh` (`check_state_file_parents`, `lock_machine_owner`, `require_machine_owner`, `check_tty1_getty`, `check_root`) | None |
| `home_link_is_trusted` | `follow_home_link` and `home_link_refusal` (`install.sh`), `main` (`uninstall.sh`) | Reads `PWD`, `LIGHTXDM_TRUSTED_ROOT`; writes `HOME_LINK_REAL`, `HOME_LINK_ISSUE` |
| `is_past_lightxdm_template` | `preserve_dotfile` and `dotfile_match_state` (`install.sh`), `shell_file_has_trigger` (`lib/status.sh`), `past_lightxdm_template_status` (`lib/uninstall-home.sh`) | Reads `SCRIPT_DIR` |
| `check_state_file_parents` | `ensure_safe_state_dir` (`install.sh`), `check_install_pam_state_target` (`lib/login-mode.sh`), `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`) | None (calls `log`) |
| `root_controls_owner_path` | `inspect_machine_owner`, `lock_machine_owner` | None |
| `inspect_machine_owner` | `lock_machine_owner`, `require_machine_owner`, `plan_install_owner` and `set_machine_owner` (`install.sh`), `show_install_status` (`lib/status.sh`), `main` (`uninstall.sh`) | Reads `MACHINE_OWNER_FILE`; writes `MACHINE_OWNER_UID`, `OWNER_NOTE`; calls `root_controls_owner_path`, `script_cmd` |
| `login_actor_uid` | `plan_install_owner` (`install.sh`), `show_install_status` (`lib/status.sh`), `main` (`uninstall.sh`), `change_autologin` (`enable-autologin.sh`) | Reads `EUID`, `SUDO_UID`, `SUDO_USER` |
| `lock_machine_owner` | `require_machine_owner`, `plan_install_owner`, `claim_install_owner` and `set_machine_owner` (`install.sh`), `main` (`uninstall.sh`) | Reads `MACHINE_OWNER_FILE`; writes caller-local `owner_lock_fd`; calls `root_controls_owner_path`, `inspect_machine_owner`, `log` |
| `machine_owner_matches` | `require_machine_owner`, `plan_install_owner` and `claim_install_owner` (`install.sh`), `show_install_status` (`lib/status.sh`), `main` (`uninstall.sh`) | Reads `MACHINE_OWNER_UID` |
| `require_machine_owner` | `change_autologin` (`enable-autologin.sh`) | Reads `OWNER_NOTE`; calls `inspect_machine_owner`, `machine_owner_matches`, `lock_machine_owner`, `log` |
| `tty1_getty_ready` | `check_tty1_getty`, `diag_tty1_getty` (`lib/doctor.sh`), `run_fix` (`lib/repair.sh`) | Writes caller variables named in `$1` and `$2` (`printf -v`) |
| `check_tty1_getty` | `preview_install` and `install_main` (`install.sh`), `run_fix` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`), `change_autologin` (`enable-autologin.sh`) | None (calls `tty1_getty_ready`, `log`) |
| `is_legacy_autologin_override` | `machine_login_is_fresh` and `configure_pam` (`install.sh`), `run_login_mode` and `configure_password_login` (`lib/login-mode.sh`), `preview_shared_uninstall` and `shared_login_state_present` (`uninstall.sh`), `show_status`, `disable_autologin` and `publish_autologin` (`enable-autologin.sh`) | None |
| `dropin_enables_autologin` | `configure_pam` (`install.sh`), `show_status` and `disable_autologin` (`enable-autologin.sh`) | Reads `AUTOLOGIN_EXEC_RE` (also read directly by `verify_tty1_login` and `show_status` in `enable-autologin.sh`) |
| `json_escape` | `json_str` | None |
| `json_str` | `json_str_or_null`, `json_string_array`, `install.sh`, `lib/status.sh`, `lib/doctor.sh`, `lib/sessions.sh`, `lib/preflight.sh`, `uninstall.sh`, `enable-autologin.sh` | None (calls `json_escape`) |
| `json_str_or_null` | `install.sh`, `lib/status.sh`, `lib/doctor.sh`, `lib/sessions.sh`, `lib/preflight.sh`, `uninstall.sh`, `enable-autologin.sh` | None (calls `json_str`) |
| `json_string_array` | `print_json_string_array`, `print_json_string_array` override (`install.sh`) | None (calls `json_str`) |
| `print_json_string_array` | `preview_uninstall` (`uninstall.sh`), `show_status` (`enable-autologin.sh`) (`install.sh` overrides it with a keyed property printer) | None (calls `json_string_array`) |
| `script_cmd` | `inspect_machine_owner`, `install.sh`, `lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh`, `lib/sessions.sh`, `lib/checks.sh`, `lib/preflight.sh`, `lib/guided.sh`, `lib/login-mode.sh`, `uninstall.sh` | Reads `SCRIPT_DIR` |
| `doc_path` | `run_verify_session` and `install_main` (`install.sh`), `run_doctor` (`lib/doctor.sh`), `light_locker_note` (`lib/checks.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | Reads `SCRIPT_DIR` |
| `check_root` | `claim_install_owner` and `install_main` (`install.sh`), `run_fix` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`) | Reads `EUID`; calls `log` |
| `pam_rules_awk` | `pam_has_keyring_rule`, `pam_auth_stack_problem`, `gnome_pam_precedes_registration` (`lib/status.sh`) | None |
| `pam_has_keyring_rule` | `keyring_unlock_removed`, `pam_lines_to_add`, `configure_pam` and `saved_install_args` (`install.sh`), `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` (`lib/login-mode.sh`), `preview_shared_uninstall` and `warn_remaining_keyring_pam` (`uninstall.sh`), `inspect_login_keyring` (`enable-autologin.sh`) | None (calls `pam_rules_awk`) |
| `pam_auth_stack_problem` | `check_login_pam_auth` (`install.sh`), `validate_missing_login_pam_backup` (`uninstall.sh`) | None (calls `pam_rules_awk`) |
| `publish_login_pam_file` | `write_keyring_pam_lines` and `configure_gnome_session_type` (`install.sh`), `restore_login_pam_backup` and `restore_login_pam` (`uninstall.sh`) | Reads `LOGIN_FILE` |

### `lib/status.sh` (extracted: installer status inspection)

- **Source point:** `install.sh`, where `inspect_dotfile_status`..`show_install_status` stood —
  after `print_json_string_array` (installer override kept in `install.sh`) and `_DIAG_CHECKS=()`,
  and before `detect_enabled_dms`.
- **Entry-script settings & constants:** `SCRIPT_DIR`, `LOGIN_FILE`, `PAM_KEYRING_STATE`,
  `GNOME_SESSION_TYPE_DEST`, `DM_STATE_FILE`, `AUTOLOGIN_DROPIN_DIR`, `PAM_GNOME_KEYRING_AUTH`,
  `PAM_GNOME_KEYRING_SESSION`, `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `SHELL_HOOK_BEGIN`,
  `SHELL_HOOK_END`, `GPG_CONF_BEGIN`, `GPG_CONF_END`; env overrides `HOME`, `ZDOTDIR`,
  `XDG_CONFIG_HOME`, `GNUPGHOME`, `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN`.
- **Preview outputs & privileges:** Read-only and never runs `sudo`. `show_install_status` prints
  prose or a `--json` object via `json_str`/`json_str_or_null` (`lib/common.sh`), probes autologin
  by running `enable-autologin.sh --status` with `OVERRIDE_DIR` and `LOGIN_FILE`, and computes
  `reproduce_args` by calling `saved_install_args 1` in a subshell with
  `UPDATE_RESTORE_PAM="$pacnew_replaced"` (and `shared_login=0` when `inspect_machine_owner` /
  `machine_owner_matches` does not match `login_actor_uid`).
- **Package & lint:** `/usr/share/lightxdm/lib/status.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `inspect_dotfile_status` | `dotfile_status_line`, `show_install_status`, `run_doctor` (`lib/doctor.sh`) | Writes caller-local `DOTFILE_STATUS_STATE`, `DOTFILE_STATUS_SYMLINK_TARGET`, `DOTFILE_STATUS_PENDING_UPDATE`, `DOTFILE_STATUS_BACKUP` |
| `dotfile_status_line` | `show_install_status`, `tests/cases/packages.sh` | Scopes `DOTFILE_STATUS_*` local |
| `gnome_pam_precedes_registration` | `inspect_gnome_pam_status` | None (uses `pam_rules_awk` from `lib/common.sh`) |
| `read_gnome_pam_session_type` | `inspect_gnome_pam_status` | Reads `GNOME_SESSION_TYPE_DEST` |
| `inspect_gnome_pam_status` | `show_install_status`, `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `configure_password_login` (`lib/login-mode.sh`) | Reads `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`; writes caller-local `GNOME_PAM_REQUIRED`, `GNOME_PAM_STATUS_ID`, `GNOME_PAM_STATUS_MSG` |
| `autologin_note_needs_root` | `show_install_status`, `run_doctor` (`lib/doctor.sh`), `configure_password_login` (`lib/login-mode.sh`) | Reads `AUTOLOGIN_DROPIN_DIR` |
| `shell_file_has_trigger` | `shell_hook_file_state`, `shell_has_tty1_hook` (`lib/shell-hooks.sh`) | Reads `SCRIPT_DIR` |
| `shell_hook_file_state` | `inspect_shell_hook_status`, `validate_setup_shell` and `apply_shell_hook` (`lib/shell-hooks.sh`) | None |
| `inspect_shell_hook_status` | `show_install_status`, `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `run_doctor` (`lib/doctor.sh`), `run_recover` and `run_fix` (`lib/repair.sh`), `install_main` | Reads `HOME` (plus `ZDOTDIR`, `XDG_CONFIG_HOME` via path helpers); writes caller-local `SHELL_HOOK_STATUS_LOGIN_SHELL`, `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_PATH`, `SHELL_HOOK_STATUS_DISPLAY`, `SHELL_HOOK_STATUS_STATE`, `SHELL_HOOK_STATUS_TEXT` |
| `managed_shell_hook_is_current` | `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `run_doctor` (`lib/doctor.sh`), `run_recover` and `run_fix` (`lib/repair.sh`), `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`), `install_main` | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` |
| `inspect_gpg_setup_status` | `show_install_status`, `run_doctor` (`lib/doctor.sh`) | Reads `HOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`, `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN`; writes caller-local `GPG_SETUP_STATUS_*` (`PIN_OUTSIDE` and `PIN_OUTSIDE_OK` are read only by `run_doctor`, SC2034 standalone) |
| `show_install_status` | `install_main` (`--status [--json]`) | Reads `SCRIPT_DIR`, `HOME`, `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `DM_STATE_FILE`, `AUTOLOGIN_DROPIN_DIR`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`, `PATH_ISSUE_AT`; scopes `SHELL_HOOK_STATUS_*`, `GPG_SETUP_STATUS_*`, `SAVED_CHOICES_*`, `LOGIN_PATH_*`, `GNOME_PAM_*`, `DOTFILE_STATUS_*` local; sets subshell `UPDATE_RESTORE_PAM` (and `shared_login=0` for non-owners) |

### `lib/doctor.sh` (extracted: installer doctor reporting and check helpers)

- **Source point:** `install.sh`, where `run_doctor` stood — after `lib/guided.sh` and
  immediately before `lib/repair.sh` (`diag_record_check`, `diag_tty1_getty` and
  `print_diag_checks_json` move here from right after `_DIAG_CHECKS=()`; all top-level sourcing
  finishes before `main "$@"` invokes `run_preflight_checks`, `run_doctor` or `run_fix`).
- **Entry-script settings & shared diagnostic array:** `_DIAG_CHECKS=()` stays declared at top level
  in `install.sh` (right after `print_json_string_array`) because both `run_preflight_checks`
  (`lib/preflight.sh`) and `run_doctor` reset `_DIAG_CHECKS=()`, append flat `(name, status, detail)`
  triples through `diag_record_check` / `diag_tty1_getty`, and pass `"${_DIAG_CHECKS[@]}"` to
  `print_diag_checks_json`. Also reads `SCRIPT_DIR`, `DM_STATE_FILE`, `LOGIN_FILE`,
  `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `PAM_GNOME_KEYRING_*`,
  `PAM_KWALLET_*`, and env overrides `HOME`, `SESSION_ROOT`, `ZDOTDIR`, `XDG_CONFIG_HOME`,
  `XDG_DATA_HOME` (plus `XDG_STATE_HOME`, `XAUTHORITY_FILE`, `XAUTHORITY`, `KERNEL_MODULES_DIR`,
  `LOCALE_CONF`, `KBD_MODEL_MAP`, `VCONSOLE_CONF`, `NVIDIA_DRM_MODESET`, `PACMAN_LOG_FILE` via
  helpers in `install.sh` and `lib/checks.sh`).
- **Preview outputs & privileges:** Read-only and never runs `sudo`. Emits prose check lines and a
  `Doctor: PASS|FAIL ...` summary, or a `--json` report (`mode`, `healthy`, `status`, `issues`,
  `warnings`, `de`, `summary`, `checks`). Probes autologin via `enable-autologin.sh --status`.
- **Package & lint:** `/usr/share/lightxdm/lib/doctor.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `diag_record_check` | `diag_tty1_getty`, `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` | Appends `(name, status, detail)` to `_DIAG_CHECKS` in `--json` mode |
| `diag_tty1_getty` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` | None (uses `tty1_getty_ready` from `lib/common.sh` and `diag_record_check`) |
| `print_diag_checks_json` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` | None (uses `json_str` from `lib/common.sh`) |
| `run_doctor` | `install_main` (`--doctor [--json]`), `run_fix` (`lib/repair.sh`, passes `"" "$target_de"` for repair's selected desktop), `tests/cases/diagnostics.sh` | Resets and reads `_DIAG_CHECKS`; reads entry-script PAM/DM/getty settings and `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `PERM_ADVICE`; scopes `SAVED_CHOICES_*`, `SHELL_HOOK_STATUS_*`, `PAUSE_RESUME`, `PAUSE_FIRST`, `DOTFILE_STATUS_*`, `GPG_SETUP_STATUS_*`, `LOGIN_PATH_*`, `GNOME_PAM_*` local; calls `pause_marker_remedy` (`lib/repair.sh`) and `lib/status.sh` inspectors |

### `lib/repair.sh` (extracted: installer recovery and repair)

- **Source point:** `install.sh`, where `validate_repair_target_de`..`run_fix` stood — immediately
  after `lib/doctor.sh` and before `SHELL_HOOK_BEGIN`/`SHELL_HOOK_END` (and `lib/shell-hooks.sh`).
- **Entry-script settings & caller variables:** Reads `HOME`, `DM_STATE_FILE`, `LOGIN_FILE`,
  `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`,
  `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `DESKTOP_USER` and `OWNER_NOTE`. `run_fix` depends on
  `main`'s dynamic-scope locals (`shared_login`, `install_uid`, `claim_owner`, `claim_pending`,
  `owner_lock_fd`, `sudo_ready`) updated by `plan_install_owner`; `shared_login` is read directly in
  `run_fix` (SC2154 standalone). `run_recover` and `run_fix` set `local UPDATE_RUN=0` for
  `copy_dotfiles` / `copy_dotfile` (and `run_fix` sets `local display_manager_disabled=0` for
  `disable_display_managers`, SC2034 standalone).
- **Preview outputs & privilege transition:**
  - `run_recover` never runs `sudo` (`install_main` refuses `EUID -eq 0` on live runs). In preview
    (`$2 == 1`), it prints the dry-run header, `copy_dotfiles ... 1`, pending `.lightxdm-new`
    removals, pause-marker removal, attempt-counter clearing and `apply_shell_hook ... 1`.
  - `run_fix` preview (`$2 == 1`) never prompts for `sudo`: it prints `Nothing to fix ...` or
    `Fix plan for de=... (dry run; no files changed):` covering Xauthority, `run_recover ... 1` /
    `copy_gpg_dotfiles 1` / `apply_shell_hook ... 1`, `PAM probe:` or `configure_pam ... 1` /
    `configure_gnome_session_type ... 1 1`, `Systemd:`, `disable_display_managers 1` /
    `record_and_disable_unit ... 1` and `Display-manager state:`.
  - Live `run_fix` (`$2 == 0`) refuses root in `install_main`, checks ownership via
    `plan_install_owner 0 0` (non-owners skip shared PAM/systemd/DM checks and writes), calls
    `check_root` and `authenticate_sudo "$non_interactive" "$real_user"` only when `need_sudo=1`
    (shared PAM/DM/getty work or probes, or `xauth_chown=1`), re-probes unreadable PAM/DM state
    with `sudo`, applies repairs, and finishes with `run_doctor "" "$target_de"` (`lib/doctor.sh`,
    also called on the live no-op path).
- **Package & lint:** `/usr/share/lightxdm/lib/repair.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `validate_repair_target_de` | `run_recover`, `run_fix` | Reads `HOME`; writes caller-local `REPAIR_TARGET_DE`, `REPAIR_TEMPLATE` |
| `pause_marker_remedy` | `check_pause_marker_removable`, `run_doctor` (`lib/doctor.sh`), `install_main` | Reads `HOME`, `PERM_FIX` (leaves `PERM_OWNER` via `perm_fix`); writes caller-local `PAUSE_RESUME`, `PAUSE_FIRST` (`PAUSE_FIRST` read outside `lib/repair.sh`, SC2034 standalone) |
| `check_pause_marker_removable` | `run_recover`, `run_fix` | Reads `HOME`; scopes `PAUSE_RESUME`, `PAUSE_FIRST` local |
| `clear_launch_attempt_counters` | `run_recover`, `run_fix` | Uses `user_state_file`, `state_path_is_safe`, `runtime_attempts_file` (`install.sh`, reading `HOME`, `XDG_STATE_HOME`, `XDG_RUNTIME_DIR`) |
| `run_recover` | `install_main` (`--recover`), `run_fix`, `tests/cases/diagnostics.sh` | Reads `HOME`, `PATH_ISSUE_AT`; scopes `UPDATE_RUN=0` (for `copy_dotfile`), `REPAIR_*`, `SHELL_HOOK_STATUS_*` local |
| `inspect_fix_pam_state` | `run_fix` (`$1=1` read-only probe, `$1=0` `sudo` re-probe) | Reads `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`; scopes `LOGIN_PATH_*`, `GNOME_PAM_*` local; writes caller-local `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `FIX_NEED_PAM_PROBE` |
| `run_fix` | `install_main` (`--fix`) | Reads `HOME`, `DM_STATE_FILE`, `LOGIN_FILE`, `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `DESKTOP_USER`, `OWNER_NOTE`, and `main`'s `shared_login` (plus `plan_install_owner` locals); scopes `REPAIR_*`, `UPDATE_RUN=0`, `display_manager_disabled=0`, `SHELL_HOOK_STATUS_*`, `FIX_*`, `XAUTH_*` local |

### `lib/uninstall-home.sh` (extracted: uninstall target-home cleanup)

- **Source point:** `uninstall.sh`, after `lib/common.sh`, entry-script settings (`SCRIPT_DIR`,
  `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` hoisted above the source line, `DRY_*` preview globals),
  the preview collectors (`dry_action`, `dry_warn_err`, `dry_warn_out`, `dry_note`,
  `append_dry_dotfile_json`, `append_dry_shell_hook_json`, `append_dry_state_file_json`),
  `path_needs_sudo` and `is_lightxdm_polkit_rule`, and before `pam_matches_backup_stream`,
  `preview_keep_home_state`, `preview_shared_uninstall`, `preview_uninstall` and `main`
  (`files_match` moves here from above `path_needs_sudo`, and `uninstall_home` moves here from
  before `shared_login_state_present`).
- **Entry-script settings & preview outputs:** Reads `SCRIPT_DIR`, `SHELL_HOOK_BEGIN`,
  `SHELL_HOOK_END`, `DRY_RUN_JSON`, `DRY_CALLER_IS_ROOT` and target-user env (`TARGET_HOME`,
  `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, `PATH`). Keeping `DRY_*` declarations and
  `append_dry_*` in `uninstall.sh` keeps preview state initialized in `uninstall.sh`. On
  `--dry-run [--json]`, `preview_uninstall` calls `preview_home_dotfiles`, which runs
  `cleanup_home_dotfiles 1 --with-state` in-process when `(( EUID != 0 ))` (non-root runs and
  simulated-root `sed` fixtures) or inside `run_in_target_home` as `target_uid:target_gid` with
  `DRY_CALLER_IS_ROOT=1` when `EUID -eq 0`. In the root preview path, the child serializes the
  collected `DRY_*` scalars and arrays (`DRY_NEEDS_ROOT`, `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`,
  `DRY_STATE_DIR_REMOVE`, `DRY_ACTIONS`, `DRY_WARNINGS`, `DRY_NOTES`, `DRY_DOTFILE_JSON`,
  `DRY_SHELL_HOOK_JSON`, `DRY_STATE_FILE_JSON`) over a NUL-delimited unlinked temp-file FD via
  `write_dry_home_state` (`SC2317,SC2329` standalone because it runs only inside the child script),
  and the parent merges them back via `read_dry_home_state` (verifying `dry_home_state_complete`).
  `dry_caller_is_unprivileged` checks `DRY_CALLER_IS_ROOT` and `EUID` so a root dry run that dropped
  privileges reports `unknown-access-failed` instead of `unknown-needs-root` / `DRY_NEEDS_ROOT=true`.
  Direct writes to `DRY_NEEDS_ROOT`, `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`,
  `DRY_STATE_DIR_REMOVE` read by `uninstall.sh` carry `SC2034` standalone. On an early
  shared-rollback stop (`preview_dm_state_blocked`, `preview_pam_needs_review`,
  `preview_autologin_refused`), `preview_keep_home_state` in `uninstall.sh` still calls
  `resolve_uninstall_state_dir "$TARGET_HOME"` to set `DRY_STATE_DIR` and
  `DRY_STATE_DIR_STATUS=kept`.
- **Privilege transition:** `run_in_target_home` reads `target_uid` and `target_gid` from `main`
  (and direct unit-test callers; `SC2154` standalone, as does `preview_home_dotfiles` for
  `target_uid`). When `EUID -eq 0`, it drops privileges with
  `setpriv --reuid "$target_uid" --regid "$target_gid" --init-groups --reset-env --` (non-root
  runs omit `setpriv`), passes only `PATH`, `HOME="$TARGET_HOME"`, `TARGET_HOME`, `ZDOTDIR`,
  `XDG_CONFIG_HOME` and `XDG_STATE_HOME` through `env`, and runs `bash -ec "$script" bash "$SCRIPT_DIR/uninstall.sh" "$@"`.
  Both `uninstall_home` (live `cleanup_home_dotfiles 0 --with-state`) and root
  `preview_home_dotfiles` (dry-run `cleanup_home_dotfiles 1 --with-state` + `write_dry_home_state`)
  delegate to `run_in_target_home` (carrying `SC2016` on their single-quoted child scripts) and
  must keep sourcing `"$SCRIPT_DIR/uninstall.sh"` (not `lib/uninstall-home.sh` directly) so the
  target-user shell loads `SCRIPT_DIR`, `lib/common.sh`, `SHELL_HOOK_*`, `DRY_*`, `dry_*` and
  `lib/uninstall-home.sh` without running `main`.
- **Package & lint:** `/usr/share/lightxdm/lib/uninstall-home.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `files_match` | `matches_lightxdm_template`, `tests/cases/options-rollback.sh` | None |
| `normalize_home_path` | `target_home_is_safe`, `home_dir_is_safe`, `save_edited_dotfile`, `recorded_dotfile_sum`, `matches_lightxdm_template`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `main` (`uninstall.sh`) | None |
| `target_home_is_safe` | `home_dir_is_safe`, `recorded_dotfile_sum`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `tests/cases/packages.sh` | Reads `TARGET_HOME` |
| `home_dir_is_safe` | `home_parent_is_safe`, `matches_lightxdm_template`, `tests/cases/packages.sh` | Reads `TARGET_HOME`, `EUID` |
| `home_parent_is_safe` | `save_edited_dotfile`, `resolve_uninstall_dotfile`, `cleanup_shell_hooks`, `tests/cases/packages.sh` | None (via `home_dir_is_safe`) |
| `next_edited_dotfile_dest` | `save_edited_dotfile` | None |
| `save_edited_dotfile` | `cleanup_home_dotfiles`, `preview_shared_uninstall` and `main` (`uninstall.sh`, for `POLKIT_RULE`) | Reads `TARGET_HOME`; writes `DRY_LAST_EDITED_DEST`; calls `dry_action` |
| `recorded_dotfile_sum` | `matches_lightxdm_template`, `tests/cases/packages.sh` | Reads `TARGET_HOME`; scopes `state_dir`, `saved_state_home` local |
| `resolve_uninstall_dotfile` | `recorded_dotfile_sum`, `matches_lightxdm_template`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir` | Writes caller variable named in `$3` (`printf -v`); overrides `TARGET_HOME=/` for absolute paths |
| `past_lightxdm_template_status` | `matches_lightxdm_template`, `cleanup_home_dotfiles` | Uses `is_past_lightxdm_template` (`lib/common.sh`, reads `SCRIPT_DIR`) |
| `matches_lightxdm_template` | `cleanup_home_dotfiles`, `tests/cases/options-rollback.sh`, `tests/cases/packages.sh` | Reads `TARGET_HOME`, `SCRIPT_DIR` |
| `is_safe_rel_hook_path` | `cleanup_shell_hooks`, `cleanup_home_dotfiles` | None |
| `resolve_home_subpath` | `resolve_uninstall_state_dir`, `cleanup_shell_hooks`, `cleanup_home_dotfiles` | None |
| `resolve_uninstall_state_dir` | `recorded_dotfile_sum`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `preview_keep_home_state` (`uninstall.sh`) | Reads `XDG_STATE_HOME`; writes caller-local `state_dir`, `saved_state_home` |
| `dry_caller_is_unprivileged` | `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir` | Reads `DRY_CALLER_IS_ROOT`, `EUID` |
| `cleanup_shell_hooks` (with nested `_add_shell_hook_rel`) | `cleanup_home_dotfiles` | Reads `TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); writes caller-local `hook_record_status` and `DRY_NEEDS_ROOT`; calls `dry_action`, `dry_warn_err`, `append_dry_shell_hook_json`, `append_dry_state_file_json` |
| `cleanup_home_dotfiles` (with nested `_dotfile_compare_failed`, `_dotfile_needs_root`, `_dotfile_backup_compare_failed`) | `preview_home_dotfiles` (`1 --with-state`), `uninstall_home` (`0 --with-state`), `tests/cases/uninstall.sh`, `tests/cases/packages.sh`, `tests/cases/options-rollback.sh`, `tests/cases/home-files.sh` | Reads `TARGET_HOME`, `XDG_CONFIG_HOME`, `DRY_LAST_EDITED_DEST` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); writes `DRY_NEEDS_ROOT`, `DRY_LAST_EDITED_DEST`; scopes `state_dir`, `saved_state_home`, `hook_record_status` local; calls `dry_action`, `dry_warn_err`, `append_dry_dotfile_json`, `append_dry_state_file_json` |
| `cleanup_home_state_dir` | `cleanup_home_dotfiles` (`--with-state`), `tests/cases/packages.sh`, `tests/cases/options-rollback.sh` | Reads `TARGET_HOME` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); scopes `saved_state_home` local; writes `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_NEEDS_ROOT` (`SC2034` standalone); calls `dry_action`, `dry_warn_err`, `append_dry_state_file_json` |
| `write_dry_home_state` | `preview_home_dotfiles` (inside child shell), `tests/cases/options-rollback.sh` | Reads `DRY_NEEDS_ROOT`, `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_ACTIONS`, `DRY_WARNINGS`, `DRY_NOTES`, `DRY_DOTFILE_JSON`, `DRY_SHELL_HOOK_JSON`, `DRY_STATE_FILE_JSON` (carries `SC2317,SC2329` standalone) |
| `read_dry_home_state` | `preview_home_dotfiles`, `tests/cases/options-rollback.sh` | Writes caller-local `dry_home_state_complete` and `DRY_NEEDS_ROOT`, `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_ACTIONS`, `DRY_WARNINGS`, `DRY_NOTES`, `DRY_DOTFILE_JSON`, `DRY_SHELL_HOOK_JSON`, `DRY_STATE_FILE_JSON` |
| `run_in_target_home` | `uninstall_home`, `preview_home_dotfiles` | Reads caller-local `target_uid`, `target_gid` (`SC2154` standalone), `EUID`, `SCRIPT_DIR`, `PATH`, `TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME` |
| `uninstall_home` | `main` (`uninstall.sh`, non-owner and owner live paths), `tests/cases/packages.sh`, `tests/cases/options-rollback.sh` | Delegates to `run_in_target_home` (carries `SC2016`) |
| `preview_home_dotfiles` | `preview_uninstall` (`uninstall.sh`) | Reads `EUID`, `DRY_RUN_JSON`, caller-local `target_uid` (`SC2154` standalone); scopes `dry_home_state_complete` local; calls `cleanup_home_dotfiles`, `run_in_target_home`, `write_dry_home_state` (in child), `read_dry_home_state`, `dry_warn_err` (carries `SC2016`) |

### `lib/shell-hooks.sh` (extracted: non-bash TTY1 shell hooks and records)

- **Source point:** `install.sh`, right after `lib/repair.sh`, `SHELL_HOOK_BEGIN`/`SHELL_HOOK_END`
  (kept in `install.sh`), and the shared path/fenced-block helpers (`_check_home_relpath_safe`,
  `_check_fenced_block_markers`, `_write_managed_fenced_block`, kept in `install.sh` because
  `lib/gpg.sh` and `lib/status.sh` call them), and before `GPG_CONF_BEGIN`/`GPG_CONF_END` and
  `lib/gpg.sh`. `shell_hook_relpath`..`shell_has_tty1_hook` move here from after
  `_resolve_env_shell_hook_relpath` (`_normalize_abs_dir_path` and `_resolve_env_shell_hook_relpath`
  stay in `install.sh` because `gpg_autostart_file` and `_gpg_conf_relpath` share them), alongside
  `print_shell_snippet`..`apply_shell_hook`. All top-level sourcing finishes before `main "$@"`
  runs.
- **Entry-script settings & constants:** `SCRIPT_DIR`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`; env
  overrides `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME` (plus `XDG_STATE_HOME` via `user_state_file` in
  `install.sh`).
- **Preview outputs & privileges:** Never runs `sudo` (`install_main` refuses `EUID -eq 0` on live
  standalone `--setup-shell`). `print_shell_snippet` is read-only and extracts
  `_lightxdm_record_attempt` from `$SCRIPT_DIR/dotfiles/.bash_profile`. `apply_shell_hook` and
  `refresh_managed_shell_hooks_on_update` print planned hook/record actions when `$preview == 1`
  without writing; live runs (`0`) atomically replace or remove managed blocks (`mktemp` + `mv -Tf`)
  and update `installed-shell-hooks` (calling `remember_state_home` for custom `XDG_STATE_HOME`).
- **Package & lint:** `/usr/share/lightxdm/lib/shell-hooks.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck passes with no new suppressions (keeps `# shellcheck disable=SC2088` on
  `shell_hook_display_path`; `_SHELL_HOOK_REMOVE_*` are both written and read inside the module).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `shell_hook_relpath` | `shell_hook_display_path`, `shell_has_tty1_hook`, `_collect_shell_hook_remove_candidates`, `validate_setup_shell`, `refresh_managed_shell_hooks_on_update`, `apply_shell_hook`, `inspect_shell_hook_status` (`lib/status.sh`) | Reads `ZDOTDIR`, `XDG_CONFIG_HOME` (and `HOME` via `_resolve_env_shell_hook_relpath` in `install.sh`) |
| `shell_hook_display_path` | `inspect_shell_hook_status` (`lib/status.sh`) | None (via `shell_hook_relpath`; carries `SC2088`) |
| `shell_hook_record_file` | `record_shell_hook`, `record_shell_hook_or_warn`, `unrecord_shell_hooks`, `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` | None (via `user_state_file` in `install.sh`, reading `XDG_STATE_HOME`, `HOME`) |
| `record_shell_hook` | `record_shell_hook_or_warn`, `tests/cases/packages.sh` | None (uses `remember_state_home`, `state_path_is_safe`, `read_record_lines`, `ensure_user_state_dir` in `install.sh`) |
| `record_shell_hook_or_warn` | `refresh_managed_shell_hooks_on_update`, `apply_shell_hook` | None (wraps `record_shell_hook`) |
| `unrecord_shell_hooks` | `apply_shell_hook` (`remove`) | None (uses `state_path_is_safe` in `install.sh`) |
| `shell_has_tty1_hook` | `run_doctor` (`lib/doctor.sh`), `run_fix` (`lib/repair.sh`) | Reads `HOME`; calls `shell_file_has_trigger` (`lib/status.sh`) |
| `print_shell_snippet` | `install_main` (`--shell-snippet`), `refresh_managed_shell_hooks_on_update`, `apply_shell_hook`, `shell_file_has_trigger` and `managed_shell_hook_is_current` (`lib/status.sh`) | Reads `SCRIPT_DIR` |
| `resolve_setup_shell` | `validate_setup_shell`, `apply_shell_hook`, `install_main`, `run_recover` (`lib/repair.sh`) | None (uses `desktop_user` in `install.sh`) |
| `check_shell_hook_path_safe` | `_validate_shell_hook_remove_candidates`, `validate_setup_shell`, `apply_shell_hook` | None (wraps `_check_home_relpath_safe` in `install.sh`, reading `HOME`) |
| `check_shell_hook_markers` | `_validate_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update`, `apply_shell_hook`, `shell_hook_file_state` (`lib/status.sh`) | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (wraps `_check_fenced_block_markers` in `install.sh`) |
| `_is_safe_shell_hook_relpath` | `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` | None |
| `_collect_shell_hook_remove_candidates` (with nested `_add_remove_hook_candidate`) | `validate_setup_shell`, `apply_shell_hook` (`remove`) | Reads `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`; writes caller-local `_SHELL_HOOK_REMOVE_RELS`, `_SHELL_HOOK_REMOVE_RECORD_FILE`, `_SHELL_HOOK_REMOVE_RECORD_PRESENT` |
| `_validate_shell_hook_remove_candidates` | `validate_setup_shell`, `apply_shell_hook` (`remove`) | Reads `HOME`, caller-local `_SHELL_HOOK_REMOVE_*`; calls `pam_resolve_probe_dir` (`install.sh`) |
| `validate_setup_shell` | `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `install_main`, `run_doctor` (`lib/doctor.sh`), `run_recover` and `run_fix` (`lib/repair.sh`), `tests/cases/diagnostics.sh` | Reads `HOME`; scopes `_SHELL_HOOK_REMOVE_*` local; calls `shell_hook_file_state` (`lib/status.sh`) |
| `_write_managed_shell_hook_block` | `refresh_managed_shell_hooks_on_update`, `apply_shell_hook` | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (wraps `_write_managed_fenced_block` in `install.sh`) |
| `_infer_managed_shell_hook_kind` | `refresh_managed_shell_hooks_on_update` | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` |
| `refresh_managed_shell_hooks_on_update` (with nested `_add_update_hook_candidate`) | `preview_install`, `install_main` (`--update`) | Reads `HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`; calls `desktop_user`, `state_path_is_safe` (`install.sh`) and `managed_shell_hook_is_current` (`lib/status.sh`) |
| `apply_shell_hook` | `install_main` (standalone `--setup-shell`, combined preview and live install), `run_recover` and `run_fix` (`lib/repair.sh`), `tests/cases/packages.sh`, `tests/cases/login.sh` | Reads `HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`; scopes `_SHELL_HOOK_REMOVE_*` local; calls `shell_hook_file_state` (`lib/status.sh`) |

### `lib/gpg.sh` (extracted: GPG pinentry and agent configuration)

- **Source point:** `install.sh`, where `_gpg_conf_relpath`..`apply_gpg_setup` stood — immediately
  after `lib/shell-hooks.sh` and `GPG_CONF_BEGIN`/`GPG_CONF_END` (kept in `install.sh`), and before
  `lib/login-mode.sh`. The shared path and fenced-block helpers (`_normalize_abs_dir_path`,
  `_resolve_env_shell_hook_relpath`, `_check_home_relpath_safe`, `_check_fenced_block_markers`,
  `_write_managed_fenced_block`) stay in `install.sh` so `lib/gpg.sh`, `lib/shell-hooks.sh`,
  `lib/status.sh` and `gpg_autostart_file` share them without duplicating helpers across modules.
- **Entry-script settings & constants:** `GPG_CONF_BEGIN`, `GPG_CONF_END`, `LOGIN_FILE`,
  `PAM_KEYRING_STATE`, `HOME_LINK_SESSION_HOME`, `HOME_LINK_SESSION_GNUPGHOME` (set by
  `follow_home_link` in `install.sh`); env overrides `HOME`, `GNUPGHOME`, `PINENTRY_GNOME_BIN`,
  `PINENTRY_QT_BIN` (plus `XDG_STATE_HOME` via `read_install_choices` in `install.sh`).
- **Preview outputs & privileges:** Never runs `sudo` (`install_main` refuses `EUID -eq 0` on live
  standalone `--setup-gpg`). `validate_setup_gpg` inspects the target `gpg-agent.conf` and populates
  the caller's associative array (`local -A gpg_edit=()` in `install_main`) via nameref before a
  combined install writes or invokes `sudo`, saving `checked_sum` for `apply_gpg_setup` to
  re-verify. In preview (`$2 == 1`), `apply_gpg_setup` prints planned `GPG configuration ...` lines
  without writing or reloading `gpg-agent`; live runs (`$2 == 0`) create `$GNUPGHOME` with mode
  `0700` when absent, atomically write `gpg-agent.conf` with mode `0600` (preserving reference mode
  on partial block removal), and reload `gpg-agent` via `gpgconf --kill gpg-agent` under the
  session's original `HOME`/`GNUPGHOME`.
- **Package & lint:** `/usr/share/lightxdm/lib/gpg.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck handles two cross-module sites:
  - `resolve_setup_gpg` scopes `SAVED_CHOICES_*` local for `read_install_choices` (`install.sh`),
    reading only `SAVED_CHOICES_KEYRING` here (`# shellcheck disable=SC2034` on the `local`
    declaration, matching `lib/status.sh` and `lib/doctor.sh`).
  - `validate_setup_gpg` quotes associative subscripts `["kind"]`, `["note"]`, `["backend"]` on
    its `local -n edit="$1"` nameref assignments so standalone ShellCheck does not emit `SC2154`
    without seeing `local -A gpg_edit` in `install_main`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_gpg_conf_relpath` | `validate_setup_gpg`, `inspect_gpg_setup_status` (`lib/status.sh`) | Reads `GNUPGHOME` (and `HOME` via `_resolve_env_shell_hook_relpath` in `install.sh`) |
| `_gpg_pinentry_bin` | `validate_setup_gpg` | Reads `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN` |
| `_check_gpg_pinentry_bin` | `validate_setup_gpg`, `apply_gpg_setup` | None |
| `resolve_setup_gpg` | `validate_setup_gpg`, `run_verify_session`, `install_main` (`--check-keyring auto`) | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`; scopes `SAVED_CHOICES_*` local for `read_install_choices` (`SAVED_CHOICES_DE`, `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_NO_KEYRING` unread in module, SC2034 standalone); calls `builtin_de_keyring_backend`, `read_install_choices`, `read_pam_state_file`, `detect_de` (`install.sh`) and `pam_has_keyring_rule` (`lib/common.sh`) |
| `_reload_gpg_agent` | `apply_gpg_setup` | Reads `HOME`, `HOME_LINK_SESSION_HOME`, `GNUPGHOME`, `HOME_LINK_SESSION_GNUPGHOME` (restores session env locally for `gpgconf --kill gpg-agent`) |
| `validate_setup_gpg` | `install_main` (standalone `--setup-gpg` and combined install) | Reads `HOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`; writes caller associative array via `local -n edit="$1"` (`["kind"]`, `["note"]`, `["backend"]` quoted for standalone SC2154); calls `_check_home_relpath_safe`, `_check_fenced_block_markers` (`install.sh`) |
| `apply_gpg_setup` | `install_main` (standalone `--setup-gpg`, combined dry-run preview and live install) | Reads `GPG_CONF_BEGIN`, `GPG_CONF_END` and caller associative array via `local -n gpg_plan="$1"`; calls `_check_home_relpath_safe`, `_write_managed_fenced_block` (`install.sh`) |

### `lib/sessions.sh` (extracted: freedesktop session discovery, custom templates and launcher checks)

- **Source point:** `install.sh`, where `session_entry_source`..`check_session_commands` stood —
  right after `check_user_template_dirs` and `. "$(dirname "${BASH_SOURCE[0]}")/lib/x11-startup.sh"`,
  and immediately before `user_state_file`. `xinitrc_template`..`list_desktop_sessions` move here
  from after `preserve_dotfile` (leaving `follow_home_link`, `home_link_refusal`,
  `check_home_dir_safe` and `check_user_template_dirs` in `install.sh` above), and
  `collect_ready_custom_sessions` moves here from before `read_desktop_keyboard_layout`. Keep
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/x11-startup.sh"` sourced directly in `install.sh` **before**
  `lib/sessions.sh` (not inside `lib/sessions.sh`): `init_xinitrc_template` calls `render_xinitrc`
  from `lib/x11-startup.sh`, `shellcheck -x -a install.sh` follows both in order, and
  `check_launcher_paths` in `tests/check_repo_integrity.py` verifies every `lib/*.sh` sourced by
  `install.sh`.
- **Entry-script settings & constants:** `SCRIPT_DIR`, `SESSION_SOURCE_PREFIX`; env overrides
  `HOME`, `PATH`, `SESSION_ROOT`, `XSESSIONS_DIR`, `WAYLAND_SESSIONS_DIR`, `USER_XSESSIONS_DIR`,
  `USER_WAYLAND_SESSIONS_DIR`, `XDG_DATA_HOME` (plus `XDG_STATE_HOME` via `read_install_choices` in
  `install.sh`), and caller-scoped `SESSION_PREVIEW_TEMPLATE` (set by `install_main` during
  `--install-session --dry-run`).
- **Preview outputs & privileges:** Read-only and never runs `sudo`, except `init_xinitrc_template`,
  which creates a mode-`0755` template in `~/.config/lightxdm/` (or a temporary `$dest_override`
  during `--install-session --dry-run`; `install_main` refuses `EUID -eq 0` on `--init-template`).
  `list_desktop_sessions` prints prose or a `--json` report (`mode`, `count`, `ready_count`,
  `directories`, `sessions`, `warnings`) using `json_str`/`json_str_or_null` (`lib/common.sh`) and
  `print_json_string_array` (`install.sh`).
- **Package & lint:** `/usr/share/lightxdm/lib/sessions.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck requires `SC2034` annotations on cross-module outputs read only in
  `install.sh`: `SAVED_CHOICES_{NO_PACKAGES,PACKAGES,KEYRING,NO_KEYRING}` in `xinitrc_template`,
  `RESOLVED_SESSION_ENTRY` in `resolve_session_name_arg`, and
  `INSTALL_SESSION_{DE,WAYLAND,DEST,TEMPLATE_EXISTS,GNOME_TEMPLATE}` in `prepare_install_session`
  (`_CUSTOM_SESSION_*` in `collect_ready_custom_sessions` carry a leading `_` so standalone
  ShellCheck does not flag them; existing inline directives in `desktop_action_group_declared`,
  `read_session_program` and `unwrap_uwsm_start_exec` are kept).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `xinitrc_template` | `run_verify_session`, `copy_dotfiles`, `needs_gnome_session_type`, `preview_install`, `is_wayland_target` and `is_x11_target` (`lib/checks.sh`), `run_login_mode` (`lib/login-mode.sh`), `install_main`, `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `tests/cases/sessions.sh`, `tests/cases/uninstall.sh`, `tests/cases/diagnostics.sh` | Reads `SESSION_PREVIEW_TEMPLATE`, `HOME`, `SCRIPT_DIR`; scopes `SAVED_CHOICES_*` local for `read_install_choices` (four unread in module, SC2034 standalone) |
| `desktop_action_group_declared` | `parse_desktop_session_entry` | None (carries `SC1003`) |
| `parse_desktop_session_entry` | `unwrap_uwsm_start_exec`, `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions`, `run_guided_wizard` (`lib/guided.sh`) | Writes caller-local `SESSION_ENTRY_NAME`, `SESSION_ENTRY_EXEC_LINE`, `SESSION_ENTRY_EXEC_CMD`, `SESSION_ENTRY_DESKTOP`, `SESSION_ENTRY_TRY_EXEC`, `SESSION_ENTRY_HIDDEN`, `SESSION_ENTRY_NO_DISPLAY`, `SESSION_ENTRY_ERROR` |
| `session_command_exists` | `missing_session_program`, `desktop_session_missing_reason`, `init_xinitrc_template`, `prepare_install_session`, `check_session_commands`, `run_guided_wizard` (`lib/guided.sh`), `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`) | Reads `SESSION_ROOT`, `HOME`, `PATH` |
| `read_session_program` | `missing_session_program`, `unwrap_uwsm_start_exec`, `check_session_commands` | Writes caller variables via namerefs `program_word` (`$2`) and `program_args` (`$3`, carries `SC2034`, `SC2162`) |
| `missing_session_program` | `unwrap_uwsm_start_exec`, `desktop_session_missing_reason`, `prepare_install_session`, `check_session_commands` | None (via `read_session_program`, `session_command_exists`) |
| `lowercase_ascii` | `suggest_custom_session_id`, `tests/cases/uninstall.sh` | None |
| `is_builtin_de_id` | `builtin_session_entry_id`, `suggest_custom_session_id`, `check_reused_session_template`, `needs_gnome_session_type`, `save_install_choices`, `saved_install_args`, `is_wayland_target` and `is_x11_target` (`lib/checks.sh`), `install_main`, `run_doctor` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`) | None |
| `builtin_session_entry_id` | `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions` | Reads caller-local `SESSION_ENTRY_EXEC_LINE`, `SESSION_ENTRY_DESKTOP` |
| `suggest_custom_session_id` | `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions`, `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | None |
| `normalize_dir_path` | `resolve_user_xdg_data_dir`, `resolve_session_scan_dirs`, `session_entry_is_wayland`, `_login_mode_check_dropin_paths` (`lib/login-mode.sh`) | None |
| `resolve_user_xdg_data_dir` | `resolve_session_scan_dirs`, `session_entry_is_wayland` | Reads `XDG_DATA_HOME`, `HOME` |
| `resolve_session_scan_dirs` | `resolve_session_name_arg`, `unwrap_uwsm_start_exec`, `list_desktop_sessions`, `collect_ready_custom_sessions` (`tests/cases/login.sh` traces call count) | Reads `SESSION_ROOT`, `XSESSIONS_DIR`, `WAYLAND_SESSIONS_DIR`, `USER_XSESSIONS_DIR`, `USER_WAYLAND_SESSIONS_DIR` (and `XDG_DATA_HOME`/`HOME`); writes caller-local `_SESSION_XSESSIONS_DIR`, `_SESSION_WAYLAND_DIR`, `_SESSION_USER_XSESSIONS_DIR`, `_SESSION_USER_WAYLAND_DIR`, `_SESSION_SCAN_TYPES`, `_SESSION_SCAN_SCOPES`, `_SESSION_SCAN_DIRS` |
| `resolve_session_name_arg` | `install_main` (`--from-session`, `--install-session`) | Scopes `_SESSION_*` local; writes caller-local `RESOLVED_SESSION_ENTRY` (SC2034 standalone) |
| `unwrap_uwsm_start_exec` | `desktop_session_missing_reason`, `prepare_install_session`, `check_session_commands`, `needs_gnome_session_type` (`install.sh`) | Reads `SESSION_ROOT`; scopes `_SESSION_*`, `SESSION_ENTRY_*`, `action_args` (`SC2034`, `SC2162`) local; writes caller-local `_UWSM_WRAPPED_ENTRY`, `_UWSM_WRAPPED_TRY_EXEC`, `_UWSM_WRAPPED_CMD`, `_UWSM_WRAPPED_EXEC_LINE`, `_UWSM_WRAPPED_MISSING_CMD`, `_UWSM_WRAPPED_MISSING_REASON` |
| `desktop_session_missing_reason` | `list_desktop_sessions`, `collect_ready_custom_sessions` | Reads caller-local `SESSION_ENTRY_TRY_EXEC`, `SESSION_ENTRY_EXEC_CMD`, `SESSION_ENTRY_EXEC_LINE`; scopes `_UWSM_WRAPPED_*` local; writes caller-local `_SESSION_MISSING_CMD`, `_SESSION_MISSING_REASON`, `_SESSION_REUSE_WARNING`; calls `check_home_dir_safe`, `check_user_template_dirs` (`install.sh`) |
| `list_desktop_sessions` | `install_main` (`--list-sessions [--json]`) | Reads `HOME` (plus session-dir overrides); scopes `_SESSION_*`, `SESSION_ENTRY_*` local; uses `script_cmd`, `json_str`, `json_str_or_null` (`lib/common.sh`) and `print_json_string_array` (`install.sh`) |
| `session_entry_source` | `init_xinitrc_template`, `check_session_template_source` | None |
| `init_xinitrc_template` | `install_main` (`--init-template`, `--install-session` preview and live) | Reads `HOME`, `SCRIPT_DIR`, `SESSION_SOURCE_PREFIX`; scopes `SESSION_ENTRY_*` local; calls `check_user_template_dirs` (`install.sh`) and `render_xinitrc` (`lib/x11-startup.sh`) |
| `session_entry_is_wayland` | `init_xinitrc_template`, `prepare_install_session`, `install_main` (`--init-template --from-session`) | Reads `SESSION_ROOT`, `WAYLAND_SESSIONS_DIR`, `USER_WAYLAND_SESSIONS_DIR`, `XSESSIONS_DIR` (and `XDG_DATA_HOME`/`HOME`) |
| `check_session_template_source` | `check_reused_session_template` | Reads `SESSION_SOURCE_PREFIX` |
| `check_reused_session_template` | `desktop_session_missing_reason`, `prepare_install_session` | None (orchestrates `check_template_syntax`, `check_template_not_self`, `check_session_commands`, `check_session_template_source`) |
| `prepare_install_session` | `install_main` (`--install-session`) | Reads `HOME`; scopes `SESSION_ENTRY_*`, `_UWSM_WRAPPED_*` local; writes caller-local `INSTALL_SESSION_DE`, `INSTALL_SESSION_WAYLAND`, `INSTALL_SESSION_DEST`, `INSTALL_SESSION_TEMPLATE_EXISTS`, `INSTALL_SESSION_GNOME_TEMPLATE` (SC2034 standalone); calls `check_user_template_dirs`, `starts_gnome_session` (`install.sh`) |
| `check_template_syntax` | `check_reused_session_template`, `preview_install`, `run_dotfile_updates`, `install_main`, `run_doctor` (`lib/doctor.sh`), `validate_repair_target_de` and `run_fix` (`lib/repair.sh`), `tests/cases/uninstall.sh`, `tests/cases/login.sh` | None |
| `check_template_not_self` | `check_reused_session_template`, `preview_install`, `install_main`, `run_doctor` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `tests/cases/login.sh` | Reads `HOME` |
| `template_session_exec` | `check_session_commands`, `needs_gnome_session_type` (`install.sh`) | None |
| `check_session_commands` | `check_reused_session_template`, `preview_install`, `install_main`, `run_doctor` (`lib/doctor.sh`), `validate_repair_target_de` and `run_fix` (`lib/repair.sh`), `tests/cases/sessions.sh`, `tests/cases/uninstall.sh`, `tests/cases/home-files.sh`, `tests/cases/login.sh` | Scopes `_UWSM_WRAPPED_*` local |
| `collect_ready_custom_sessions` | `run_preflight_checks` (`lib/preflight.sh`; arrays scoped in `run_preflight` in `lib/preflight.sh` and `run_guided_wizard` in `lib/guided.sh`) | Reads `HOME`; scopes `_SESSION_*`, `SESSION_ENTRY_*` local; writes caller-local `_CUSTOM_SESSION_ENTRIES`, `_CUSTOM_SESSION_TYPES`, `_CUSTOM_SESSION_NAMES`, `_CUSTOM_SESSION_LABELS` |

### `lib/checks.sh` (extracted: environment, desktop-target and Xauthority checks)

- **Source point:** `install.sh`, where `read_desktop_keyboard_layout`..`check_xauthority` stood —
  immediately after `_resolve_env_shell_hook_relpath` (kept in `install.sh` alongside
  `_normalize_abs_dir_path` because `lib/shell-hooks.sh` and `lib/gpg.sh` share them) and before
  `lib/preflight.sh`, `lib/guided.sh`, and `lib/doctor.sh`. All top-level
  sourcing finishes before `main "$@"` runs.
- **Entry-script settings & constants:** References no `install.sh` top-level `readonly` constants
  directly; reads `EUID`, `EPOCHSECONDS`, and env overrides `HOME`, `XDG_CONFIG_HOME`,
  `X11_KEYBOARD_CONF`, `KXKB_CONF`, `GSETTINGS_BIN`, `XFCE_KEYBOARD_CONF`, `LXQT_KEYBOARD_CONF`,
  `SWAY_CONF`, `HYPRLAND_CONF`, `VCONSOLE_CONF`, `KBD_MODEL_MAP`, `LOCALE_CONF`,
  `LIGHT_LOCKER_BIN`, `KERNEL_MODULES_DIR`, `NVIDIA_DRM_MODESET`, `XAUTHORITY_FILE`, `XAUTHORITY`.
- **Preview outputs & privileges:** Read-only and never runs `sudo`, except
  `clear_xauthority_locks`, which is called only on live `run_fix` (`lib/repair.sh`) after `sudo`
  authentication and removes stale `${file}-c`/`${file}-l` locks (via `xauth -f "$file" quit` or
  `rm -f` after re-checking stat fingerprints, returning `2` if a writer may be active).
  `read_desktop_keyboard_layout` skips `gsettings` when `EUID -eq 0`, and `check_xauthority` returns
  `0` immediately when `EUID -eq 0`.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/checks.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck passes with no new suppressions (keeps `# shellcheck disable=SC2034` on
  `read_desktop_keyboard_layout` for nameref `parsed_layout` and `# shellcheck disable=SC2016` on
  `check_xauthority` for the literal `'$USER'` fallback; all four `XAUTH_LOCK_STAMPS`,
  `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` variables written by
  `inspect_xauthority_locks` are read inside the module by `clear_xauthority_locks` and
  `check_xauthority`, as well as externally by `run_fix` in `lib/repair.sh`). Whole-`lib/`
  copy/symlink fixtures auto-include `lib/checks.sh`; `tests/cases/home-files.sh` overrides
  `xauthority_file_is_owned` after sourcing `install.sh` (unaffected); `set_owner_cli_case`'s
  `$root/sim` in `tests/cases/packages.sh` patches `$EUID` only in `install.sh` for `--set-owner`
  and symlinks `lib/` (unaffected); `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `read_desktop_keyboard_layout` | `check_console_keymap` | Reads `EUID`, `HOME`, `XDG_CONFIG_HOME`, `X11_KEYBOARD_CONF`, `KXKB_CONF`, `GSETTINGS_BIN`, `XFCE_KEYBOARD_CONF`, `LXQT_KEYBOARD_CONF`, `SWAY_CONF`, `HYPRLAND_CONF`; writes caller variable via nameref `parsed_layout` (`$2`, carries `SC2034`) |
| `check_console_keymap` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`) | Reads `VCONSOLE_CONF`, `KBD_MODEL_MAP`; writes caller variable named in `$1` (`printf -v`) or stdout; calls `is_x11_target`, `read_desktop_keyboard_layout` |
| `check_system_locale` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`) | Reads `LOCALE_CONF`; writes caller variable named in `$1` (`printf -v`) or stdout |
| `is_wayland_target` | `resolve_wayland_target`, `run_doctor` (`lib/doctor.sh`) | None (calls `is_builtin_de_id`, `xinitrc_template` in `lib/sessions.sh`) |
| `resolve_wayland_target` | `run_preflight_checks` (`lib/preflight.sh`) | Reads `HOME`; calls `is_wayland_target` |
| `is_x11_target` | `check_console_keymap`, `resolve_x11_target`, `light_locker_target`, `run_doctor` (`lib/doctor.sh`) | None (calls `is_builtin_de_id`, `xinitrc_template` in `lib/sessions.sh`) |
| `resolve_x11_target` | `run_preflight_checks` (`lib/preflight.sh`) | Reads `HOME`; calls `is_x11_target` |
| `light_locker_target` | `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `install_main` (`install.sh`) | None (calls `is_x11_target`) |
| `light_locker_note` | `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `install_main` (`install.sh`) | Reads `LIGHT_LOCKER_BIN`; writes caller variable named in `$1` (`printf -v`); calls `doc_path` (`lib/common.sh`) |
| `check_kernel_modules` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`) | Reads `KERNEL_MODULES_DIR`; writes caller variable named in `$1` (`printf -v`) or stdout |
| `nvidia_drm_modeset_is_off` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`) | Reads `NVIDIA_DRM_MODESET` |
| `resolve_xauthority_file` | `check_xauthority`, `run_fix` (`lib/repair.sh`) | Reads `XAUTHORITY_FILE`, `XAUTHORITY`, `HOME`; writes caller variable named in `$1` (`printf -v`) |
| `xauthority_file_is_owned` | `check_xauthority`, `run_fix` (`lib/repair.sh`) (`tests/cases/home-files.sh` overrides after sourcing `install.sh`) | None |
| `xauthority_permissions_ok` | `check_xauthority`, `run_fix` (`lib/repair.sh`) | None |
| `xauthority_can_chown` | `check_xauthority`, `run_fix` (`lib/repair.sh`) | Reads `HOME` |
| `xauthority_lock_stat` | `inspect_xauthority_locks`, `clear_xauthority_locks` | None |
| `inspect_xauthority_locks` | `clear_xauthority_locks`, `check_xauthority`, `run_fix` (`lib/repair.sh`) | Reads `EPOCHSECONDS`; writes caller-local `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS`; calls `xauthority_lock_stat`, `move_aside_cmd` (`install.sh`) |
| `clear_xauthority_locks` | `run_fix` (`lib/repair.sh`) | Reads and writes caller-local `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` via `inspect_xauthority_locks`; calls `xauthority_lock_stat` |
| `check_xauthority` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`), `run_fix` (`lib/repair.sh`) | Reads `EUID`, `HOME` (plus `XAUTHORITY_FILE`/`XAUTHORITY` via `resolve_xauthority_file`); scopes `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` local; writes caller variable named in `$1` (`printf -v`) or stdout; calls `desktop_user`, `move_aside_cmd` (`install.sh`) and `script_cmd` (`lib/common.sh`); carries `SC2016` |

### `lib/preflight.sh` (extracted: pre-install readiness checks)

- **Source point:** `install.sh`, where `run_preflight` and `run_preflight_checks` stood —
  right after `lib/checks.sh` and immediately before `lib/guided.sh` and `lib/doctor.sh`
  (between `_resolve_env_shell_hook_relpath` and `lib/doctor.sh`). All top-level
  sourcing finishes before `main "$@"` runs.
- **Entry-script settings, shared diagnostic array & caller-scoped arrays:** `_DIAG_CHECKS=()`
  stays declared at top level in `install.sh` (right after `print_json_string_array`), shared with
  `run_doctor` (`lib/doctor.sh`): `run_preflight_checks` resets `_DIAG_CHECKS=()`, appends triples
  through `diag_record_check`/`diag_tty1_getty` (`lib/doctor.sh`), and passes
  `"${_DIAG_CHECKS[@]}"` to `print_diag_checks_json` (`lib/doctor.sh`). Reads `EUID`,
  `PACMAN_DB_DIR`, `WAYLAND_DISPLAY`, `DISPLAY`, `ZDOTDIR`, `XDG_CONFIG_HOME` (plus `HOME`,
  `XDG_STATE_HOME` and check env overrides via helpers in `install.sh`, `lib/sessions.sh` and
  `lib/checks.sh`). `run_preflight_checks` populates its caller's `detected_des` and
  `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}` arrays (scoped local in `run_preflight` for
  standalone `--preflight`, and in `run_guided_wizard` in `lib/guided.sh` so the guided
  menu reuses preflight discovery without re-scanning).
- **Preview outputs & privileges:** Read-only and never runs `sudo` (flags `EUID -eq 0` as a
  `User/sudo` blocker). Emits prose check lines plus `Next step:` and `Preflight: PASS|FAIL ...`,
  or a `--json` report (`mode`, `ready`, `status`, `blockers`, `warnings`, `detected_desktops`,
  `detected_custom_sessions`, `enabled_display_managers`, `next_step`, `summary`, `checks`) via
  `json_str`/`json_str_or_null` (`lib/common.sh`), `print_json_string_array` (`install.sh`) and
  `print_diag_checks_json` (`lib/doctor.sh`).
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/preflight.sh`; listed in `lint.sh`
  `scripts=()`. Standalone ShellCheck requires `SC2034` annotations on two `local` declarations in
  `run_preflight_checks`:
  - `SAVED_CHOICES_{NO_PACKAGES,PACKAGES,KEYRING}` (scoped for `read_install_choices` in
    `install.sh`; only `SAVED_CHOICES_DE` and `SAVED_CHOICES_NO_KEYRING` are read here).
  - `SHELL_HOOK_STATUS_TEXT` (scoped for `inspect_shell_hook_status` in `lib/status.sh`).
  (`_DIAG_CHECKS` is both assigned and read in `run_preflight_checks`, `detected_des` is scoped in
  `run_preflight` and assigned/read in `run_preflight_checks`, and `_CUSTOM_SESSION_*` carry a
  leading `_`, so standalone ShellCheck does not flag them.) Whole-`lib/` copy/symlink fixtures
  auto-include `lib/preflight.sh`; `set_owner_cli_case`'s `$root/sim` in `tests/cases/packages.sh`
  patches `$EUID` only in `install.sh` for `--set-owner` and symlinks `lib/` (unaffected);
  `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `run_preflight` | `install_main` (`--preflight [--json]`) | Scopes `detected_des`, `_CUSTOM_SESSION_ENTRIES`, `_CUSTOM_SESSION_TYPES`, `_CUSTOM_SESSION_NAMES`, `_CUSTOM_SESSION_LABELS` local; delegates to `run_preflight_checks` |
| `run_preflight_checks` | `run_preflight`, `run_guided_wizard` (`lib/guided.sh`) | Resets and reads `_DIAG_CHECKS`; reads `EUID`, `PACMAN_DB_DIR`, `WAYLAND_DISPLAY`, `DISPLAY`, `ZDOTDIR`, `XDG_CONFIG_HOME`; writes caller-local `detected_des` and (via `collect_ready_custom_sessions` in `lib/sessions.sh`) `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`; scopes `SAVED_CHOICES_*` (`NO_PACKAGES`, `PACKAGES`, `KEYRING` unread, `SC2034` standalone) and `SHELL_HOOK_STATUS_*` (`TEXT` unread, `SC2034` standalone) local; calls `lib/common.sh`, `lib/doctor.sh`, `lib/status.sh`, `lib/shell-hooks.sh`, `lib/sessions.sh`, `lib/checks.sh` and `install.sh` helpers (`desktop_user`, `check_home_dir_safe`, `pacman_sync_db_stale`, `install_choices_file`, `state_path_is_safe`, `read_install_choices`, `check_active_autologin_dropin`, `keyring_unlock_removed`, `detect_enabled_dms`, `display_manager_losses`, `display_manager_unit_file`, `detect_de`, `print_json_string_array`) |

### `lib/guided.sh` (extracted: interactive guided onboarding wizard)

- **Source point:** `install.sh`, where `run_guided_wizard` stood — right after
  `lib/preflight.sh` and immediately before `lib/doctor.sh` (completing the three consecutive
  Wave 3 modules placed between `_resolve_env_shell_hook_relpath` and `lib/doctor.sh`). All
  top-level sourcing finishes before `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** Reads `HOME`, `DESKTOP_USER` (set by
  `resolve_desktop_user` in `install.sh`) and `OWNER_NOTE` (scoped local and set by
  `plan_install_owner 1 1`). Scopes `detected_des` and `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`
  local so `run_preflight_checks` (`lib/preflight.sh`) populates them for the Step 1 menu,
  and scopes `SAVED_CHOICES_*`, `SESSION_ENTRY_*`, `shared_login`/`claim_owner`/`claim_pending`/
  `install_uid`/`OWNER_NOTE`, and `SHELL_HOOK_STATUS_*` local so helper calls stay isolated from
  `main`'s outer owner-plan locals before re-entering `main`.
- **Preview outputs & privileges:** Prompts interactively on stdin through preflight
  (`run_preflight_checks`), desktop/custom-session choice (plus GNOME screen-lock confirmation and
  optional `--uwsm` prompt), owner-aware login/keyring mode selection (non-owners skip Step 2), and
  optional zsh/fish `--setup-shell` choice. Never invokes `sudo` itself: builds `guided_args=()`,
  runs `main "${guided_args[@]}" --dry-run`, stops on `--guided --dry-run` (`$dry_run == 1`), and
  runs live `main "${guided_args[@]}"` only after explicit `y`/`yes` confirmation.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/guided.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck requires `SC2034` annotations on four `local` blocks in `run_guided_wizard`
  populated by cross-module helpers whose other fields are unread here:
  - `SAVED_CHOICES_{NO_PACKAGES,PACKAGES,KEYRING,NO_KEYRING}` (scoped for `read_install_choices` in
    `install.sh`; only `SAVED_CHOICES_DE` is read).
  - `SESSION_ENTRY_{NAME,EXEC_LINE,DESKTOP,TRY_EXEC,HIDDEN,NO_DISPLAY,ERROR}` across the three
    `SESSION_ENTRY_*` local lines (scoped for `parse_desktop_session_entry` in `lib/sessions.sh`;
    only `SESSION_ENTRY_EXEC_CMD` is read).
  - `claim_owner`, `claim_pending`, `install_uid` (scoped for `plan_install_owner 1 1` in
    `install.sh`; only `shared_login` and `OWNER_NOTE` are read).
  - `SHELL_HOOK_STATUS_TEXT` (scoped for `inspect_shell_hook_status` in `lib/status.sh`).
  (`_CUSTOM_SESSION_LABELS` carries a leading `_` so standalone ShellCheck does not flag it.)
  Whole-`lib/` copy/symlink fixtures auto-include `lib/guided.sh`; `set_owner_cli_case`'s
  `$root/sim` in `tests/cases/packages.sh` patches `$EUID` only in `install.sh` for `--set-owner`
  and symlinks `lib/` (unaffected); `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `run_guided_wizard` | `install_main` (`--guided [--dry-run]`) | Reads `HOME`, `DESKTOP_USER`; scopes `detected_des`, `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`, `SAVED_CHOICES_*` (four unread, `SC2034` standalone), `SESSION_ENTRY_*` (seven unread, `SC2034` standalone), `shared_login`, `claim_owner`, `claim_pending`, `install_uid`, `OWNER_NOTE` (three unread, `SC2034` standalone), and `SHELL_HOOK_STATUS_*` (`TEXT` unread, `SC2034` standalone) local; calls `run_preflight_checks` (`lib/preflight.sh`), `light_locker_target`, `light_locker_note` (`lib/checks.sh`), `session_command_exists`, `suggest_custom_session_id`, `parse_desktop_session_entry` (`lib/sessions.sh`), `inspect_shell_hook_status`, `managed_shell_hook_is_current` (`lib/status.sh`), `validate_setup_shell` (`lib/shell-hooks.sh`), `log`, `doc_path`, `script_cmd` (`lib/common.sh`), and `resolve_desktop_user`, `read_install_choices`, `plan_install_owner`, `main` (`install.sh`) |

### `lib/login-mode.sh` (extracted: login-mode switching and privileged system path checks)

- **Source point:** `install.sh`, where `_login_mode_has_custom_env`..`configure_password_login`
  stood — immediately after `lib/gpg.sh` and immediately before `run_dotfile_updates`. All
  top-level sourcing finishes before `main "$@"` runs.
- **Entry-script settings & caller variables:** Reads `SCRIPT_DIR`, `MACHINE_OWNER_FILE`
  (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`,
  `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `DESKTOP_USER`, `OWNER_NOTE`,
  and env overrides `POLKIT_RULE`, `SYSTEMD_RUN_DIR` (plus `HOME`/`XDG_STATE_HOME` via
  `install_choices_file`, `read_install_choices` and `xinitrc_template`). Depends on `main`'s
  dynamic-scope locals: `shared_login` (read directly in `run_login_mode`, `SC2154` standalone),
  `owner_lock_fd` (passed as `<&"${owner_lock_fd:-0}"` in `_login_mode_sudo_script` so privileged
  child scripts inherit the machine-owner lock FD without triggering standalone `SC2154`), and
  `install_uid`/`claim_owner`/`claim_pending`/`sudo_ready` (updated by `plan_install_owner` in
  `run_login_mode`).
- **Preview outputs & privilege transition:**
  - In preview (`preview == 1`), `run_login_mode` and `configure_password_login` never run `sudo`:
    they check drop-in/state paths read-only (`use_sudo=0`), run `uninstall.sh --keyring-only --dry-run`
    (filtered by `_login_mode_print_keyring_only_preview`) and `enable-autologin.sh --status`
    (interpreting warnings/notes via `is_legacy_autologin_override` in `lib/common.sh` and
    `autologin_note_needs_root` in `lib/status.sh`), and call `configure_pam ... 1` /
    `configure_gnome_session_type ... 1`.
  - On live runs (`preview == 0`), `run_login_mode` enforces root refusal and machine ownership
    (`check_root`, `plan_install_owner 0 0`, requiring `shared_login -eq 1`), authenticates `sudo`
    with `authenticate_sudo`, re-checks target paths with `use_sudo=1`, and runs privileged helpers
    through `_login_mode_sudo_script` (forwarding custom env overrides when
    `_login_mode_has_custom_env` is true and inheriting `owner_lock_fd`):
    - `autologin`: sources `uninstall.sh` and `enable-autologin.sh` in one privileged shell to call
      `change_autologin "$real_user" --remove-keyring`, then calls `update_install_choices_keyring`.
    - `password` (and combined `--password-login` installs via `configure_password_login`): verifies
      PAM/GNOME/drop-in targets, runs `enable-autologin.sh --disable --require-password`, and either
      removes keyring PAM lines (`_login_mode_keyring_only` when `--no-keyring`) or calls
      `configure_pam` (plus `configure_gnome_session_type` and `update_install_choices_keyring` in
      `run_login_mode`).
  - `check_install_login_paths`, `check_install_pam_state_target`, `check_login_pam_edit_dirs` and
    `check_install_directory` run after `sudo` authentication during live installs (`install_main`
    and `configure_gnome_session_type --check`), while `_login_mode_check_state_target` is also
    called by `run_fix` (`lib/repair.sh`, `use_sudo=0` before `sudo` and `use_sudo=1` after).
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/login-mode.sh`; listed in `lint.sh`
  `scripts=()`. Standalone ShellCheck requires four annotations:
  - `# shellcheck disable=SC2154` on `[[ $shared_login -eq 1 ]]` in `run_login_mode` (`shared_login`
    is scoped in `main` and updated by `plan_install_owner`, matching `lib/repair.sh`).
  - `# shellcheck disable=SC2034` on the `SAVED_CHOICES_*` `local` declarations scoped for
    `read_install_choices` in `_resolve_password_keyring_backend` and `run_login_mode`
    (`SAVED_CHOICES_NO_PACKAGES` and `SAVED_CHOICES_PACKAGES` are unread in this module).
  - `# shellcheck disable=SC2034` on `local module auth_line session_line backend removals additions`
    in `check_install_login_paths` (`module`, `auth_line`, `session_line`, `backend` are scoped for
    `select_keyring_pam_rules`/`plan_keyring_pam_edits` in `install.sh`; only `removals` and
    `additions` are read here).
  - `# shellcheck disable=SC2034` on
    `local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0` in
    `configure_password_login` (`GNOME_PAM_REQUIRED` is written by `inspect_gnome_pam_status` in
    `lib/status.sh` and unread here).
  (Keeps existing `# shellcheck disable=SC2016` on the privileged `bash -c` snippet in
  `run_login_mode`; `owner_lock_fd` uses `${owner_lock_fd:-0}` so standalone ShellCheck does not
  emit `SC2154`.) Whole-`lib/` copy/symlink fixtures (including `$lm_case/sim` in
  `tests/cases/login.sh` and `set_owner_cli_case`'s `$root/sim` in `tests/cases/packages.sh`, which
  patches `$EUID` only in `install.sh` for `--set-owner`) auto-include `lib/login-mode.sh`;
  `tests/cases/login.sh` and `tests/cases/uninstall.sh` override `_login_mode_sudo_script` and
  `tests/cases/packages.sh` calls `check_install_login_paths` after sourcing `install.sh`
  (unaffected); `LIGHTXDM_KEYRING_LINES` remains in `install.sh` (and `uninstall.sh`).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_login_mode_has_custom_env` | `_login_mode_sudo_script` | Reads `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`, `SYSTEMD_RUN_DIR` |
| `_login_mode_print_keyring_only_preview` | `run_login_mode`, `configure_password_login` | Reads `LOGIN_FILE`; calls `script_cmd` (`lib/common.sh`) |
| `_login_mode_keyring_only` | `configure_password_login` | Reads `SCRIPT_DIR`; calls `_login_mode_sudo_script` |
| `_login_mode_sudo_script` | `_login_mode_keyring_only`, `run_login_mode`, `configure_password_login`, `enable_autologin` (`install.sh`) (`tests/cases/login.sh` and `tests/cases/uninstall.sh` override after sourcing `install.sh`) | Reads `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`, `SYSTEMD_RUN_DIR`, and `main`'s `owner_lock_fd` (via `${owner_lock_fd:-0}`); calls `_login_mode_has_custom_env` |
| `_lm_test_path` | `check_install_directory`, `check_login_pam_edit_dirs`, `_login_mode_check_dropin_paths`, `_login_mode_check_state_target`, `run_login_mode`, `check_install_pam_state_target` | None |
| `check_install_directory` | `check_login_pam_edit_dirs`, `_login_mode_check_dropin_paths`, `check_install_pam_state_target` | None (calls `_lm_test_path`, `log` in `lib/common.sh`) |
| `check_login_pam_edit_dirs` | `check_install_login_paths`, `configure_gnome_session_type` (`install.sh`) | Reads `LOGIN_FILE`; calls `_lm_test_path`, `check_install_directory` |
| `_login_mode_check_dropin_paths` | `run_login_mode`, `check_password_login_paths`, `check_install_login_paths` | Reads `AUTOLOGIN_DROPIN_DIR`; calls `normalize_dir_path` (`lib/sessions.sh`), `_lm_test_path`, `check_install_directory`, `log` (`lib/common.sh`) |
| `_login_mode_check_state_target` | `check_password_login_paths`, `run_fix` (`lib/repair.sh`) | None (calls `_lm_test_path`, `log` in `lib/common.sh`) |
| `_resolve_password_keyring_backend` | `run_login_mode`, `install_main` (`install.sh`, `--pam-only` and live install) | Reads `PAM_KEYRING_STATE`, `LOGIN_FILE`; scopes `SAVED_CHOICES_*` local (`NO_PACKAGES`, `PACKAGES` unread, `SC2034` standalone); calls `builtin_de_keyring_backend`, `read_install_choices`, `read_pam_state_file`, `read_pam_file` (`install.sh`) and `pam_has_keyring_rule` (`lib/common.sh`) |
| `run_login_mode` | `install_main` (`--login-mode autologin\|password`) | Reads `SCRIPT_DIR`, `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`, `DESKTOP_USER`, `OWNER_NOTE`, and `main`'s `shared_login` (`SC2154` standalone; plus `plan_install_owner` locals); scopes `SAVED_CHOICES_*` local (`NO_PACKAGES`, `PACKAGES` unread, `SC2034` standalone); carries `SC2016`; calls `lib/common.sh`, `lib/sessions.sh` (`xinitrc_template`) and `install.sh` helpers (`plan_install_owner`, `install_choices_file`, `check_install_choices_path`, `authenticate_sudo`, `read_install_choices`, `update_install_choices_keyring`, `saved_install_de`, `builtin_de_keyring_backend`, `needs_gnome_session_type`, `configure_gnome_session_type`) |
| `check_password_login_paths` | `run_login_mode`, `check_install_login_paths`, `configure_password_login` | Reads `SCRIPT_DIR`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`; calls `_login_mode_check_dropin_paths`, `_login_mode_check_state_target`, `needs_gnome_session_type` (`install.sh`) |
| `check_install_login_paths` | `install_main` (`install.sh`), `tests/cases/packages.sh` | Reads `PAM_KEYRING_STATE`; scopes `module`, `auth_line`, `session_line`, `backend` (`SC2034` standalone), `removals`, `additions` local for `select_keyring_pam_rules`/`plan_keyring_pam_edits`; calls `_login_mode_check_dropin_paths`, `check_password_login_paths`, `check_install_pam_state_target`, `check_login_pam_edit_dirs`, and `require_login_pam_file`, `check_login_pam_auth`, `select_keyring_pam_rules`, `plan_keyring_pam_edits`, `backup_login_pam_file`, `configure_gnome_session_type` (`install.sh`) |
| `check_install_pam_state_target` | `check_install_login_paths`, `configure_gnome_session_type` (`install.sh`) | None (calls `check_state_file_parents` in `lib/common.sh`, `check_install_directory`, `_lm_test_path`, `log`) |
| `configure_password_login` | `run_login_mode`, `preview_install` and `install_main` (`install.sh`, `--password-login`) | Reads `SCRIPT_DIR`, `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`, `GNOME_PAM_STATUS_ID`, `GNOME_PAM_STATUS_MSG`, `GNOME_PAM_REQUIRED` (`GNOME_PAM_REQUIRED` unread, `SC2034` standalone) local; calls `is_legacy_autologin_override`, `log` (`lib/common.sh`), `autologin_note_needs_root`, `inspect_gnome_pam_status` (`lib/status.sh`), `check_password_login_paths`, `_login_mode_print_keyring_only_preview`, `_login_mode_sudo_script`, `_login_mode_keyring_only`, and `inspect_login_pam_path`, `configure_pam`, `require_login_pam_file`, `needs_gnome_session_type`, `check_login_pam_auth`, `ensure_safe_state_dir`, `read_pam_file` (`install.sh`) |

### `lib/desktops.sh` (planned: desktop detection, selection menus and package management)

- **Source point:** `install.sh`, replacing the single contiguous run
  `check_package_dependencies`..`update_packages` (`install.sh` lines 608–912; leading comment at
  line 607) with `. "$(dirname "${BASH_SOURCE[0]}")/lib/desktops.sh"` immediately after
  `run_verify_session` (lines 324–605, which stays in `install.sh` with `check_keyring_unlocked`,
  owner/identity helpers and `keyring_unlock_removed`) and immediately before `_path_parent_issue`
  (lines 918–1096, shared home/state path and permission helpers staying in `install.sh` for the
  future `paths` area). Nothing stays in `install.sh` inside this run; all top-level sourcing
  finishes before `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** References no `install.sh` top-level
  `readonly` constants directly; reads env override `PACMAN_DB_DIR` (default `/var/lib/pacman`, in
  `pacman_sync_db_stale`) and `UPDATE_RUN` (global set by `start_update_run` or `install_main`,
  read via `${UPDATE_RUN:-0}` in `install_packages`). Writes and reads global array
  `RECORDED_PACKAGES` (initialized in `install_main`, populated by `install_packages` and
  `update_packages`, read in `update_packages` to preserve previously recorded keyring packages on
  `--no-keyring` updates, and passed by `install_main` to `save_install_choices`).
  `resolve_package_groups` mutates the caller's package array in place via `local -n targets="$1"`
  (`todo` in `install_packages`, `added` in `update_package_plan`).
- **Preview outputs & privileges:** `check_package_dependencies`, `detect_de`, `de_label`,
  `list_packages`, `pacman_sync_db_stale`, `resolve_package_groups` and `update_package_plan` are
  read-only and never run `sudo` (`update_package_plan` feeds `preview_install`'s `--update --dry-run`
  package plan). `select_de_from_menu`, `prompt_de_selection` and `prompt_detected_de_selection`
  prompt interactively on stdin (`select`, returning `2` on Quit and `1` on EOF/error) without
  `sudo`. `install_packages` and `update_packages` run only on live installs/updates after
  `install_main` authenticates `sudo`, running `sudo pacman -S --needed --noconfirm` for
  unsatisfied targets and logging a stale-database hint via `pacman_sync_db_stale` on failure.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/desktops.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` once sourced in
  `install.sh`); add `lib/desktops.sh` to `scripts=()` in `lint.sh` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck passes with no new suppressions and no
  existing inline directives (`RECORDED_PACKAGES` is both written and read inside the module,
  `targets` is both read and modified via nameref, and `UPDATE_RUN`/`PACMAN_DB_DIR` use default
  expansions). Whole-`lib/` copy/symlink fixtures auto-include `lib/desktops.sh`;
  `set_owner_cli_case`'s `$root/sim` in `tests/cases/packages.sh` patches `$EUID` only in
  `install.sh` for `--set-owner` and symlinks `lib/` (unaffected); tests that source `install.sh`
  and call or override `detect_de`, `de_label`, `prompt_de_selection`,
  `prompt_detected_de_selection`, `list_packages`, `install_packages` and `update_package_plan`
  (`tests/run.sh`, `tests/docker-arch.sh`, `tests/qemu-arch.sh`,
  `tests/cases/{cli,login,packages,sessions,uninstall}.sh`) work unchanged;
  `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `check_package_dependencies` | `detect_de`, `resolve_package_groups`, `install_packages`, `update_package_plan` | None |
| `detect_de` | `install_main` (`install.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `run_preflight_checks` (`lib/preflight.sh`), `tests/cases/sessions.sh`, `tests/cases/uninstall.sh` (`tests/run.sh`, `tests/cases/{sessions,uninstall}.sh` also override after sourcing `install.sh`) | None (calls `check_package_dependencies`) |
| `de_label` | `select_de_from_menu`, `tests/cases/sessions.sh` | None |
| `select_de_from_menu` | `prompt_de_selection`, `prompt_detected_de_selection` | None (scopes `PS3` local; reads `REPLY`; calls `de_label` and `log` in `lib/common.sh`) |
| `prompt_de_selection` | `install_main` (`install.sh`), `tests/run.sh`, `tests/cases/sessions.sh`, `tests/cases/uninstall.sh` (`tests/run.sh` also overrides in `run_main_with_stubs`) | None (calls `select_de_from_menu` and `log` in `lib/common.sh`) |
| `prompt_detected_de_selection` | `install_main` (`install.sh`), `tests/cases/sessions.sh` (`tests/run.sh` overrides in `run_main_with_stubs`) | None (calls `select_de_from_menu` and `log` in `lib/common.sh`) |
| `list_packages` | `install_packages`, `update_packages`, `preview_install` and `install_main` (`install.sh`, `--list-packages`), `tests/run.sh`, `tests/qemu-arch.sh`, `tests/cases/cli.sh`, `tests/cases/packages.sh`, `tests/cases/sessions.sh` | None (calls `log` in `lib/common.sh`) |
| `pacman_sync_db_stale` | `install_packages`, `update_packages`, `run_preflight_checks` (`lib/preflight.sh`) | Reads `PACMAN_DB_DIR` |
| `resolve_package_groups` | `install_packages`, `update_package_plan` | Reads and writes caller array via nameref `targets` (`$1`); calls `check_package_dependencies` |
| `install_packages` | `install_main` (`install.sh`), `tests/run.sh`, `tests/docker-arch.sh`, `tests/cases/packages.sh`, `tests/cases/sessions.sh`, `tests/cases/uninstall.sh` (`tests/run.sh`, `tests/cases/{login,sessions,uninstall}.sh` also override after sourcing `install.sh`) | Reads `UPDATE_RUN`; writes `RECORDED_PACKAGES`; calls `list_packages`, `update_packages`, `check_package_dependencies`, `resolve_package_groups`, `pacman_sync_db_stale`, `log` (`lib/common.sh`) |
| `update_package_plan` | `update_packages`, `preview_install` (`install.sh`), `tests/cases/packages.sh` | None directly (reads `HOME`/`XDG_STATE_HOME` via `install_choices_file`; calls `install_choices_file` and `install_choices_readable` in `install.sh` / planned `lib/choices.sh`, `check_package_dependencies`, `resolve_package_groups`) |
| `update_packages` | `install_packages` | Reads and writes `RECORDED_PACKAGES`; calls `update_package_plan`, `list_packages`, `pacman_sync_db_stale`, `install_choices_file` and `install_choices_readable` (`install.sh`, planned `lib/choices.sh`), `log` (`lib/common.sh`) |

### `lib/dotfiles.sh` (planned: user state, dotfile preservation, installation and pending updates)

- **Source point:** `install.sh`, replacing three contiguous runs with a single
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/dotfiles.sh"` placed where Run 2 stands — immediately
  after `. "$(dirname "${BASH_SOURCE[0]}")/lib/sessions.sh"` and immediately before
  `pam_resolve_probe_dir` (planned `lib/pam.sh`):
  - **Run 1:** `preserve_dotfile` (`install.sh` lines 1099–1166; leading comment at line 1098).
    Immediately above Run 1, `_path_parent_issue`..`check_dotfile_dir_writable` (lines 918–1096)
    stay in `install.sh` because `lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh`,
    `lib/shell-hooks.sh`, `lib/preflight.sh` and planned `lib/choices.sh` share those home/state
    path and permission guards (future `paths` area).
  - **Stays between Run 1 and Run 2:** `follow_home_link`, `home_link_refusal`,
    `check_home_dir_safe` and `check_user_template_dirs` (`install.sh` lines 1173–1246) stay in
    `install.sh` because they are shared home-directory safety and trusted-symlink helpers called
    by `install_main`, `lib/sessions.sh`, `lib/preflight.sh` and `lib/doctor.sh` (future `paths`
    area), followed by `. ".../lib/x11-startup.sh"` (line 1248) and `. ".../lib/sessions.sh"`
    (line 1249).
  - **Run 2:** `user_state_file`..`copy_dotfiles` (`install.sh` lines 1252–1653; leading comment at
    line 1251).
  - **Stays between Run 2 and Run 3:** planned `lib/pam.sh`
    (`pam_resolve_probe_dir`..`configure_gnome_session_type`, lines 1656–2542); display-manager
    handover, autologin wrapper and preview helpers (`linked_unit_file`..`disable_display_managers`,
    lines 2555–2884, and `preview_pam_only`..`preview_install`, lines 2887–2971, staying in
    `install.sh` for a later wave); planned `lib/choices.sh`
    (`install_choices_file`..`saved_install_de`, lines 2973–3242, and `saved_install_args`,
    lines 3265–3377) with `authenticate_sudo` (lines 3245–3260) between them; and entry-script
    shared helpers/constants (`print_json_string_array`, `_DIAG_CHECKS=()`, `detect_enabled_dms`,
    `_normalize_abs_dir_path`, `_resolve_env_shell_hook_relpath`, `SHELL_HOOK_{BEGIN,END}`,
    `_check_home_relpath_safe`, `_check_fenced_block_markers`, `_write_managed_fenced_block`,
    `GPG_CONF_{BEGIN,END}`) alongside the Wave 1–3 module source lines (`lib/status.sh`,
    `lib/checks.sh`, `lib/preflight.sh`, `lib/guided.sh`, `lib/doctor.sh`, `lib/repair.sh`,
    `lib/shell-hooks.sh`, `lib/gpg.sh`, `lib/login-mode.sh`).
  - **Run 3:** `run_dotfile_updates` (`install.sh` lines 3607–3833; leading comment at line 3606),
    moving up from between `lib/login-mode.sh` and `main`. All top-level sourcing finishes before
    `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** Reads `SCRIPT_DIR`, `EUID`, and env
  overrides `HOME`, `XDG_STATE_HOME`, `XDG_RUNTIME_DIR`, `XDG_CONFIG_HOME`. Reads `UPDATE_RUN`
  (global set by `start_update_run` or `install_main`, and scoped local `UPDATE_RUN=0` by
  `run_recover` and `run_fix` in `lib/repair.sh` so recovery/repair overwrites instead of writing
  `*.lightxdm-new`). `read_record_lines` populates the caller's array named in `$2` via
  `mapfile -t "$2"` (`lines` in `record_dotfile` and `record_shell_hook` in `lib/shell-hooks.sh`);
  `dotfile_update_targets` populates the caller's array via `local -n result="$1"` (`targets` in
  `run_dotfile_updates`, `lib/doctor.sh` and `lib/repair.sh`).
- **Preview outputs & privileges:** Never runs `sudo` (`run_dotfile_updates` refuses `EUID -eq 0`
  on live non-`diff` actions). In preview (`preview == 1`), `copy_dotfiles`, `copy_gpg_dotfiles`,
  `copy_dotfile` and `update_dotfile` validate parent safety and writability without writing and
  print planned `Dotfile:` / `Remove dotfile (preserving existing content):` lines;
  `run_dotfile_updates` supports read-only `diff` and dry-run `accept`/`dismiss`/`interactive`
  previews (`Would adopt ...` / `Would dismiss ...`). Live runs back up pre-existing files to
  `*.lightxdm.bak` / `*.lightxdm.absent` or post-install edits to `*.lightxdm-edited*`, install
  files with explicit modes (`install -TDm...` or `mktemp` + `mv -Tf`), record hashes in
  `installed-dotfiles` (calling `remember_state_home` for custom `XDG_STATE_HOME`), write pending
  `--update` copies to `*.lightxdm-new`, and validate template/Bash syntax before adopting updates.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/dotfiles.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` once sourced in
  `install.sh`); add `lib/dotfiles.sh` to `scripts=()` in `lint.sh` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck passes with no new suppressions and no
  existing inline directives (`UPDATE_RUN` and `XDG_*` use default expansions; `result` in
  `dotfile_update_targets` is modified via nameref without triggering `SC2034`). Whole-`lib/`
  copy/symlink fixtures auto-include `lib/dotfiles.sh`; `set_owner_cli_case`'s `$root/sim` in
  `tests/cases/packages.sh` patches `$EUID` only in `install.sh` for `--set-owner` and symlinks
  `lib/` (unaffected, because `--set-owner` never calls `run_dotfile_updates`); tests that source
  `install.sh` and call or override `user_state_file`, `recorded_dotfile_sum`, `record_dotfile`,
  `dotfile_unchanged`, `copy_dotfile`, `copy_dotfiles` and `run_dotfile_updates` (`tests/run.sh`,
  `tests/cases/{diagnostics,home-files,login,options-rollback,packages,sessions,uninstall}.sh`) work
  unchanged; `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `preserve_dotfile` | `update_dotfile`, `copy_dotfile`, `copy_dotfiles`, `run_dotfile_updates` | None directly (calls `recorded_dotfile_sum`, `home_target_parent_is_safe`, `check_dotfile_copyable` and `_home_relpath` in `install.sh`, and `is_past_lightxdm_template`, `log` in `lib/common.sh`) |
| `user_state_file` | `recent_launch_attempts_count`, `dotfile_record_file`, `install_choices_file` (`install.sh`, planned `lib/choices.sh`), `clear_launch_attempt_counters` (`lib/repair.sh`), `shell_hook_record_file` (`lib/shell-hooks.sh`), `tests/cases/home-files.sh` | Reads `XDG_STATE_HOME`, `HOME` |
| `runtime_attempts_file` | `recent_launch_attempts_count`, `clear_launch_attempt_counters` (`lib/repair.sh`) | Reads `XDG_RUNTIME_DIR`, `HOME` |
| `recent_launch_attempts_count` | `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `run_fix` (`lib/repair.sh`) | None directly (calls `user_state_file`, `runtime_attempts_file`, and `state_path_is_safe` in `install.sh`) |
| `remember_state_home` | `record_dotfile`, `save_install_choices` (`install.sh`, planned `lib/choices.sh`), `record_shell_hook` (`lib/shell-hooks.sh`) | Reads `HOME`; calls `log` (`lib/common.sh`) |
| `ensure_user_state_dir` | `record_dotfile`, `save_install_choices` (`install.sh`, planned `lib/choices.sh`), `record_shell_hook` (`lib/shell-hooks.sh`) | None |
| `dotfile_record_file` | `recorded_dotfile_sum`, `record_dotfile`, `update_dotfile`, `copy_dotfile`, `run_dotfile_updates`, `preview_install` (`install.sh`), `run_doctor` (`lib/doctor.sh`), `run_fix` (`lib/repair.sh`) | None (wraps `user_state_file`) |
| `recorded_dotfile_sum` | `preserve_dotfile`, `dotfile_installed_before`, `dotfile_match_state`, `tests/cases/packages.sh` | None directly (calls `dotfile_record_file`, and `_home_relpath`, `state_path_is_safe` in `install.sh`) |
| `read_record_lines` | `record_dotfile`, `record_shell_hook` (`lib/shell-hooks.sh`) | Writes caller array named in `$2` (`mapfile -t "$2"`) |
| `record_dotfile` | `update_dotfile`, `copy_dotfile`, `run_dotfile_updates`, `tests/cases/home-files.sh`, `tests/cases/packages.sh` | None directly (calls `dotfile_record_file`, `read_record_lines`, `ensure_user_state_dir`, `remember_state_home`, and `_home_relpath`, `state_path_is_safe` in `install.sh`) |
| `dotfile_installed_before` | `update_dotfile` | None directly (calls `recorded_dotfile_sum`, and `home_target_parent_is_safe` in `install.sh`) |
| `dotfile_match_state` | `dotfile_unchanged`, `inspect_dotfile_status` (`lib/status.sh`) | None directly (calls `recorded_dotfile_sum`, `_home_relpath` in `install.sh`, and `is_past_lightxdm_template` in `lib/common.sh`) |
| `dotfile_unchanged` | `update_dotfile`, `run_doctor` (`lib/doctor.sh`), `tests/cases/diagnostics.sh` | None directly (calls `dotfile_match_state`, and `home_target_parent_is_safe` in `install.sh`) |
| `update_dotfile` | `copy_dotfile` | None directly (calls `dotfile_installed_before`, `dotfile_unchanged`, `preserve_dotfile`, `record_dotfile`, `dotfile_record_file`, `home_target_parent_is_safe`, `check_dotfile_copyable`, `check_dotfile_dir_writable` in `install.sh`, and `script_cmd`, `log` in `lib/common.sh`) |
| `copy_dotfile` | `copy_gpg_dotfiles`, `copy_dotfiles`, `tests/cases/diagnostics.sh`, `tests/cases/packages.sh` | Reads `UPDATE_RUN`; calls `update_dotfile`, `preserve_dotfile`, `record_dotfile`, `dotfile_record_file`, `home_target_parent_is_safe`, `check_dotfile_copyable` (`install.sh`), `log` (`lib/common.sh`) |
| `gpg_autostart_file` | `dotfile_update_targets`, `copy_dotfiles`, `run_dotfile_updates`, `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `run_recover` and `run_fix` (`lib/repair.sh`) | Reads `XDG_CONFIG_HOME`, `HOME`; calls `_normalize_abs_dir_path` (`install.sh`), `log` (`lib/common.sh`) |
| `dotfile_update_targets` | `run_dotfile_updates`, `run_doctor` (`lib/doctor.sh`), `run_recover` (`lib/repair.sh`) | Reads `XDG_CONFIG_HOME`; writes caller array via nameref `result` (`$1`); calls `gpg_autostart_file`, `home_target_parent_is_safe` (`install.sh`) |
| `gpg_helper_file` | `copy_dotfiles`, `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `run_fix` (`lib/repair.sh`) | Reads `HOME` |
| `copy_gpg_dotfiles` | `copy_dotfiles`, `run_fix` (`lib/repair.sh`) | Reads `SCRIPT_DIR`; calls `copy_dotfile` |
| `copy_dotfiles` | `preview_install` and `install_main` (`install.sh`), `run_recover` (`lib/repair.sh`), `tests/cases/options-rollback.sh`, `tests/cases/packages.sh`, `tests/cases/sessions.sh`, `tests/cases/uninstall.sh` (`tests/run.sh`, `tests/cases/{login,options-rollback,packages,sessions,uninstall}.sh` also override after sourcing `install.sh`) | Reads `HOME`, `SCRIPT_DIR`, `UPDATE_RUN`; calls `gpg_autostart_file`, `gpg_helper_file`, `copy_dotfile`, `copy_gpg_dotfiles`, `preserve_dotfile`, `xinitrc_template` (`lib/sessions.sh`), `check_dotfile_copyable` (`install.sh`), `log` (`lib/common.sh`) |
| `run_dotfile_updates` (with nested `_print_dotfile_update_diff`, `_adopt_dotfile_update`, `_dismiss_dotfile_update`) | `install_main` (`install.sh`, `--dotfile-updates <action> [--dry-run]`), `tests/cases/options-rollback.sh` | Reads `HOME`, `EUID`; calls `gpg_autostart_file`, `dotfile_update_targets`, `preserve_dotfile`, `dotfile_record_file`, `record_dotfile`, `check_template_syntax` (`lib/sessions.sh`), `home_target_parent_is_safe`, `state_path_is_safe`, `check_dotfile_copyable`, `check_dotfile_dir_writable` (`install.sh`), `log` (`lib/common.sh`) |

### `lib/pam.sh` (planned: PAM keyring rules, backups and GNOME TTY1 session-type configuration)

- **Source point:** `install.sh`, replacing the single contiguous run
  `pam_resolve_probe_dir`..`configure_gnome_session_type` (`install.sh` lines 1656–2542; leading
  comment at line 1655) with `. "$(dirname "${BASH_SOURCE[0]}")/lib/pam.sh"` immediately after
  planned `lib/dotfiles.sh` (`copy_dotfiles`) and immediately before `linked_unit_file` (lines
  2555–2884, display-manager handover helpers staying in `install.sh` for a later wave). Nothing
  stays in `install.sh` inside this run (`keyring_unlock_removed` at lines 317–321 stays alongside
  `run_verify_session`, and `preview_pam_only` at lines 2887–2897 stays alongside `preview_install`,
  keeping `lib/pam.sh` a single contiguous run). All top-level sourcing finishes before `main "$@"`
  runs.
- **Entry-script settings, constants & caller-scoped variables:** Reads `install.sh` top-level
  `readonly` constants (all kept in `install.sh`): `SCRIPT_DIR`, `LOGIN_FILE`,
  `GNOME_SESSION_TYPE_DEST`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `AUTOLOGIN_DROPIN_DIR`,
  `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`, `PAM_GNOME_KEYRING_SESSION`,
  and `LIGHTXDM_KEYRING_LINES` (kept in `install.sh` and `uninstall.sh` for the static drift check
  in `tests/cases/sessions.sh`). Reads env overrides `SESSION_ROOT`, `BASH`, `PATH` (plus
  `HOME`/`XDG_STATE_HOME` via `read_install_choices` and `xinitrc_template`). Reads cross-module
  globals and caller-scoped locals `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM`
  (written in planned `lib/choices.sh` or `install_main`), `PREVIEW_INSTALLS_PACKAGES` (scoped in
  `preview_install`), `installing_template` (scoped in `preview_install` and `install_main`), and
  `INSTALL_SESSION_GNOME_TEMPLATE` (scoped in `install_main` and set by `prepare_install_session`
  in `lib/sessions.sh`). Writes caller-scoped `LOGIN_PATH_STATE`/`LOGIN_PATH_REASON`
  (`inspect_login_pam_path`), `backend`/`module`/`auth_line`/`session_line`
  (`select_keyring_pam_rules`), and `removals`/`additions` (`plan_keyring_pam_edits`);
  `gnome_pam_restore_cmd` scopes `SAVED_CHOICES_*` local and `needs_gnome_session_type` reads
  `SAVED_CHOICES_DE` and `SAVED_CHOICES_GNOME_SESSION_TYPE` inside its subshell via
  `read_install_choices`.
- **Preview outputs & privilege transition:** Read-only helpers (`pam_resolve_probe_dir`,
  `pam_path_needs_sudo`, `builtin_de_keyring_backend`, `pam_restore_hint`, `gnome_pam_restore_cmd`,
  `check_active_autologin_dropin`, `gnome_session_type_block`, `needs_gnome_session_type`,
  `starts_gnome_session`) never run `sudo` (`check_active_autologin_dropin` runs
  `enable-autologin.sh --status` with `OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR"` and `LOGIN_FILE`).
  Dual-mode helpers (`inspect_login_pam_path`, `read_pam_file`, `check_login_pam_auth`,
  `read_pam_state_file`, `read_pam_backup_file`, `legacy_pam_backup_candidate`, `pam_lines_to_add`,
  `pam_lines_to_remove`, `configure_pam`, `configure_gnome_session_type`) never invoke `sudo` when
  `preview == 1`, printing `PAM keyring: ...` / `GNOME session type: ...` plans (or
  `unknown (needs root)` / `missing (installation would stop)`). Live runs (`preview == 0`, plus
  `require_login_pam_file`, `backup_login_pam_file`, `ensure_safe_state_dir`,
  `adopt_legacy_pam_backup`, `write_keyring_pam_lines`, and `configure_gnome_session_type ... --check`)
  run after `sudo` authentication (`install_main`, `lib/login-mode.sh`, `lib/repair.sh`), probing
  root-only paths via `sudo`, creating or adopting `${LOGIN_FILE}.lightxdm.bak`, publishing edited
  `$LOGIN_FILE` via `publish_login_pam_file` (`lib/common.sh`), and installing `$PAM_KEYRING_STATE`
  / `$GNOME_SESSION_TYPE_DEST` (`sudo install -TDm644`).
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/pam.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` once sourced in
  `install.sh`); add `lib/pam.sh` to `scripts=()` in `lint.sh` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck requires one new annotation:
  - `# shellcheck disable=SC2034` on the `local SAVED_CHOICES_*` declaration in
    `gnome_pam_restore_cmd` (`SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES` and
    `SAVED_CHOICES_KEYRING` are unread in this module; `SAVED_CHOICES_DE` is read in
    `needs_gnome_session_type` and `SAVED_CHOICES_NO_KEYRING` is read in `gnome_pam_restore_cmd`).
  (Preserves existing inline directives: `SC2016` in `legacy_pam_backup_candidate`, `SC2024` in
  `write_keyring_pam_lines`, `SC2162` in `starts_gnome_session`, and `SC2024` on both `sudo cat`
  redirects in `configure_gnome_session_type`; `LOGIN_PATH_*` and `select_keyring_pam_rules` /
  `plan_keyring_pam_edits` variables are both written and read inside `lib/pam.sh`, and
  `installing_template`/`INSTALL_SESSION_GNOME_TEMPLATE`/`PREVIEW_INSTALLS_PACKAGES`/`UPDATE_*` use
  default expansions so standalone ShellCheck does not flag them.) Whole-`lib/` copy/symlink
  fixtures auto-include `lib/pam.sh`; `set_owner_cli_case`'s `$root/sim` in
  `tests/cases/packages.sh` patches `$EUID` only in `install.sh` and symlinks `lib/` (unaffected);
  `LIGHTXDM_KEYRING_LINES` and `PAM_{KWALLET,GNOME_KEYRING}_{AUTH,SESSION}` stay `readonly` in
  `install.sh` (preserving `tests/cases/sessions.sh` Case 56's `sed` comparison against
  `uninstall.sh`); tests that source `install.sh` and call or override `read_pam_file`,
  `read_pam_backup_file`, `legacy_pam_backup_candidate`, `pam_restore_hint`, `configure_pam`,
  `gnome_session_type_block` and `configure_gnome_session_type` (`tests/run.sh`,
  `tests/docker-arch.sh`,
  `tests/cases/{cli,home-files,login,options-rollback,packages,pam,sessions,uninstall}.sh`) work
  unchanged.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `pam_resolve_probe_dir` | `pam_path_needs_sudo`, `inspect_login_pam_path`, `_validate_shell_hook_remove_candidates` (`lib/shell-hooks.sh`) | None |
| `pam_path_needs_sudo` | `require_login_pam_file`, `read_pam_file`, `read_pam_state_file`, `read_pam_backup_file`, `backup_login_pam_file`, `legacy_pam_backup_candidate`, `pam_lines_to_remove`, `configure_gnome_session_type`, `machine_login_is_fresh`, `keyring_unlock_removed`, `disable_display_managers` and `install_main` (`install.sh`), `login_pacnew_logged` and `saved_install_args` (`install.sh`, planned `lib/choices.sh`), `inspect_gnome_pam_status` and `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` and `run_fix` (`lib/repair.sh`) | None (calls `pam_resolve_probe_dir`) |
| `inspect_login_pam_path` | `require_login_pam_file`, `configure_pam`, `configure_gnome_session_type`, `saved_install_args` (`install.sh`, planned `lib/choices.sh`), `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; writes caller-local `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`; calls `pam_resolve_probe_dir` |
| `require_login_pam_file` | `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` local; calls `inspect_login_pam_path`, `pam_path_needs_sudo`, `log` (`lib/common.sh`) |
| `read_pam_file` | `check_login_pam_auth`, `legacy_pam_backup_candidate`, `pam_lines_to_add`, `pam_lines_to_remove`, `configure_pam`, `machine_login_is_fresh` (`install.sh`), `login_file_replaced_by_package`, `capture_replaced_login_sum` and `saved_install_args` (`install.sh`, planned `lib/choices.sh`), `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `_resolve_password_keyring_backend` and `configure_password_login` (`lib/login-mode.sh`) (`tests/cases/pam.sh` overrides after sourcing `install.sh`) | None (calls `pam_path_needs_sudo`) |
| `check_login_pam_auth` | `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; calls `read_pam_file`, `pam_auth_stack_problem` and `log` (`lib/common.sh`) |
| `read_pam_state_file` | `configure_pam`, `login_file_replaced_by_package` and `saved_install_args` (`install.sh`, planned `lib/choices.sh`), `read_gnome_pam_session_type` and `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` (`lib/login-mode.sh`) | None (calls `pam_path_needs_sudo`) |
| `read_pam_backup_file` | `backup_login_pam_file`, `pam_lines_to_remove`, `login_file_replaced_by_package` (`install.sh`, planned `lib/choices.sh`) (`tests/cases/pam.sh` overrides after sourcing `install.sh`) | None (calls `pam_path_needs_sudo`) |
| `backup_login_pam_file` | `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; calls `legacy_pam_backup_candidate`, `pam_path_needs_sudo`, `read_pam_backup_file`, `log` (`lib/common.sh`) |
| `ensure_safe_state_dir` | `configure_pam`, `configure_gnome_session_type`, `record_disabled_unit` and `disable_display_managers` (`install.sh`), `prepare_login_base_record` and `record_login_base` (`install.sh`, planned `lib/choices.sh`), `configure_password_login` (`lib/login-mode.sh`) | None (calls `check_state_file_parents` in `lib/common.sh`) |
| `legacy_pam_backup_candidate` | `backup_login_pam_file`, `adopt_legacy_pam_backup`, `pam_lines_to_remove`, `configure_pam`, `tests/cases/packages.sh` | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`; carries `SC2016`; calls `pam_path_needs_sudo`, `read_pam_file` |
| `adopt_legacy_pam_backup` | `configure_pam`, `configure_gnome_session_type` | Reads `LOGIN_FILE`; calls `legacy_pam_backup_candidate`, `log` (`lib/common.sh`) |
| `pam_lines_to_add` | `plan_keyring_pam_edits`, `configure_pam`, `saved_install_args` (`install.sh`, planned `lib/choices.sh`), `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`) | Reads `LOGIN_FILE`; calls `read_pam_file`, `pam_has_keyring_rule` (`lib/common.sh`) |
| `pam_lines_to_remove` | `plan_keyring_pam_edits` | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`, `UPDATE_RUN`; calls `pam_path_needs_sudo`, `legacy_pam_backup_candidate`, `read_pam_backup_file`, `read_pam_file`, `log` (`lib/common.sh`) |
| `builtin_de_keyring_backend` | `pam_restore_hint`, `select_keyring_pam_rules`, `install_main` (`install.sh`), `saved_install_args` (`install.sh`, planned `lib/choices.sh`), `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` and `run_login_mode` (`lib/login-mode.sh`) | None |
| `pam_restore_hint` | `configure_pam`, `run_verify_session` (`install.sh`), `saved_install_args` (`install.sh`, planned `lib/choices.sh`), `run_doctor` (`lib/doctor.sh`), `tests/cases/options-rollback.sh` | Reads `GNOME_SESSION_TYPE_DEST`; calls `builtin_de_keyring_backend` |
| `gnome_pam_restore_cmd` | `run_verify_session` (`install.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`) | Scopes `SAVED_CHOICES_*` local for `read_install_choices` (`NO_PACKAGES`, `PACKAGES`, `KEYRING` unread in module, `SC2034` standalone); calls `read_install_choices` (`install.sh`, planned `lib/choices.sh`), `keyring_unlock_removed` (`install.sh`) |
| `pam_write_failed` | `configure_pam`, `configure_gnome_session_type` | Reads `LOGIN_FILE`; calls `log` (`lib/common.sh`) |
| `write_keyring_pam_lines` | `configure_pam` | Reads `LOGIN_FILE`; carries `SC2024`; calls `publish_login_pam_file` (`lib/common.sh`) |
| `select_keyring_pam_rules` | `configure_pam`, `check_install_login_paths` (`lib/login-mode.sh`) | Reads `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`, `PAM_GNOME_KEYRING_SESSION`; writes caller-local `backend`, `module`, `auth_line`, `session_line`; calls `builtin_de_keyring_backend` |
| `plan_keyring_pam_edits` | `configure_pam`, `check_install_login_paths` (`lib/login-mode.sh`) | Reads caller-local `module`, `auth_line`, `session_line`; writes caller-local `removals`, `additions`; calls `pam_lines_to_remove`, `pam_lines_to_add` |
| `configure_pam` | `preview_pam_only`, `preview_install` and `install_main` (`install.sh`), `run_fix` (`lib/repair.sh`), `configure_password_login` (`lib/login-mode.sh`), `tests/docker-arch.sh`, `tests/cases/home-files.sh`, `tests/cases/options-rollback.sh`, `tests/cases/packages.sh`, `tests/cases/pam.sh`, `tests/cases/sessions.sh`, `tests/cases/uninstall.sh` (`tests/run.sh`, `tests/cases/{login,options-rollback,sessions,uninstall}.sh` also override after sourcing `install.sh`) | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `AUTOLOGIN_DROPIN_DIR`, `SESSION_ROOT`, `PREVIEW_INSTALLS_PACKAGES`, `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`, `module`, `auth_line`, `session_line`, `backend`, `removals`, `additions` local; calls internal PAM helpers, `prepare_login_base_record` and `record_login_base` (`install.sh`, planned `lib/choices.sh`), `dropin_enables_autologin`, `is_legacy_autologin_override`, `pam_has_keyring_rule`, `script_cmd`, `log` (`lib/common.sh`) |
| `check_active_autologin_dropin` | `configure_pam`, `run_preflight_checks` (`lib/preflight.sh`) | Reads `AUTOLOGIN_DROPIN_DIR`, `LOGIN_FILE`, `SCRIPT_DIR`, `BASH`; writes caller variable named in `$1` (`printf -v`) or stdout; calls `script_cmd` (`lib/common.sh`) |
| `gnome_session_type_block` | `configure_gnome_session_type`, `inspect_gnome_pam_status` (`lib/status.sh`), `tests/cases/packages.sh` | Reads `GNOME_SESSION_TYPE_DEST` |
| `needs_gnome_session_type` | `configure_gnome_session_type`, `run_verify_session` (`install.sh`), `save_install_choices` (`install.sh`, planned `lib/choices.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), `run_login_mode`, `check_password_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads caller-scoped `installing_template`, `INSTALL_SESSION_GNOME_TEMPLATE`, `UPDATE_RUN`, and in its subshell `SAVED_CHOICES_DE`, `SAVED_CHOICES_GNOME_SESSION_TYPE`; scopes `_UWSM_WRAPPED_*` local; calls `starts_gnome_session`, `read_install_choices` (`install.sh`, planned `lib/choices.sh`), `is_builtin_de_id`, `xinitrc_template`, `template_session_exec`, `unwrap_uwsm_start_exec` (`lib/sessions.sh`) |
| `starts_gnome_session` | `needs_gnome_session_type`, `prepare_install_session` (`lib/sessions.sh`) | None (carries `SC2162`) |
| `configure_gnome_session_type` (with nested `block_removed_by_user`, `block_edited_on_update`, `validate_gnome_block`) | `preview_pam_only`, `preview_install` and `install_main` (`install.sh`), `run_fix` (`lib/repair.sh`), `run_login_mode` and `check_install_login_paths` (`lib/login-mode.sh`), `tests/docker-arch.sh`, `tests/cases/cli.sh`, `tests/cases/home-files.sh`, `tests/cases/packages.sh`, `tests/cases/sessions.sh` (`tests/run.sh`, `tests/cases/{login,options-rollback,packages}.sh` also override after sourcing `install.sh`) | Reads `SCRIPT_DIR`, `LOGIN_FILE`, `GNOME_SESSION_TYPE_DEST`, `PAM_LOGIN_BASE_STATE`, `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` local; carries `SC2024`; calls internal PAM helpers, `prepare_login_base_record` and `record_login_base` (`install.sh`, planned `lib/choices.sh`), `check_install_pam_state_target` and `check_login_pam_edit_dirs` (`lib/login-mode.sh`), `publish_login_pam_file`, `script_cmd`, `log` (`lib/common.sh`) |

### `lib/choices.sh` (planned: install-choices persistence, .pacnew tracking and --update arguments)

- **Source point:** `install.sh`, replacing two contiguous runs with a single
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/choices.sh"` placed where Run 1 stands — immediately
  after `preview_install` (lines 2900–2971, staying in `install.sh` alongside `preview_pam_only`)
  and immediately before `authenticate_sudo`:
  - **Run 1:** `install_choices_file`..`saved_install_de` (`install.sh` lines 2973–3242; leading
    comment at line 2972).
  - **Stays between Run 1 and Run 2:** `authenticate_sudo` (`install.sh` lines 3245–3260; leading
    comment at line 3244, with its conditional `sudo()` non-interactive wrapper at line 3249) stays
    in `install.sh` because it is an entry-script privilege-elevation helper called across
    `claim_install_owner`, `install_main`, `run_fix` (`lib/repair.sh`) and `run_login_mode`
    (`lib/login-mode.sh`), unrelated to install-choices or `.pacnew`/`--update` state, and its
    `sudo()` redefinition in `--non-interactive` mode applies globally to all subsequent commands.
  - **Run 2:** `saved_install_args` (`install.sh` lines 3265–3377; leading comment at lines
    3262–3264), moving up across `authenticate_sudo` from immediately before
    `print_json_string_array` (lines 3380–3385, installer override kept in `install.sh`),
    `_DIAG_CHECKS=()` (line 3387) and `lib/status.sh` (line 3389). All top-level sourcing finishes
    before `main "$@"` runs.
- **Entry-script settings, cross-module globals & caller-scoped variables:** Reads `install.sh`
  top-level `readonly` constants (all kept in `install.sh`): `LOGIN_FILE`, `PAM_KEYRING_STATE`,
  `PAM_LOGIN_BASE_STATE`, `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`,
  `PAM_GNOME_KEYRING_SESSION`. Reads env override `PACMAN_LOG_FILE` (defaulting via
  `pacman-conf LogFile`, else `/var/log/pacman.log`, in `login_pacnew_logged`), plus `HOME` and
  `XDG_STATE_HOME` via `user_state_file` (planned `lib/dotfiles.sh`). Reads `PATH_ISSUE_AT`,
  `PERM_OWNER` and `PERM_FIX` (set by `_path_parent_issue`/`perm_fix` in `install.sh`) in
  `check_install_choices_path`. Writes caller-scoped `SAVED_CHOICES_DE`,
  `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_KEYRING`,
  `SAVED_CHOICES_NO_KEYRING` and `SAVED_CHOICES_GNOME_SESSION_TYPE` in `read_install_choices`.
  Writes and reads update-tracking globals `UPDATE_RUN`, `UPDATE_RESTORE_PAM` and
  `UPDATE_LOGIN_SUM` (also read in `install.sh`, planned `lib/desktops.sh`, `lib/dotfiles.sh` and
  `lib/pam.sh`, and set in a subshell by `show_install_status` in `lib/status.sh`). Reads `main`'s
  dynamic-scope `shared_login` via `${shared_login:-1}` in `saved_install_args` (and
  `show_install_status` overrides `shared_login=0` in a subshell for non-owners).
- **Preview outputs & privilege transition:** User-home choice helpers (`install_choices_file`,
  `install_choices_readable`, `read_install_choices`, `save_install_choices`,
  `update_install_choices_keyring`, `check_install_choices_path`, `saved_install_de`) never run
  `sudo`; `save_install_choices` writes `$XDG_STATE_HOME/lightxdm/install-choices` atomically
  (`mktemp` + `chmod 644` + `mv -Tf`) and calls `remember_state_home`. Dual-mode `.pacnew` and
  `--update` helpers (`login_file_replaced_by_package`, `login_pacnew_logged`,
  `capture_replaced_login_sum`, `start_update_run`, `prepare_login_base_record`,
  `saved_install_args`) never run `sudo` when `preview == 1` (used by `--update --dry-run`,
  `show_install_status` and `run_doctor`); `pacman_log_times` is pure stdin conversion. Live calls
  (`preview == 0`, plus `record_login_base`) run after `sudo` authentication (`install_main`,
  `configure_pam`, `configure_gnome_session_type`), using `sudo` only when `$LOGIN_FILE` or
  `$PAM_LOGIN_BASE_STATE` requires root (for `pacman -Qii`, `stat`, or
  `sudo install -TDm644 /dev/stdin "$PAM_LOGIN_BASE_STATE"`).
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/choices.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` once sourced in
  `install.sh`); add `lib/choices.sh` to `scripts=()` in `lint.sh` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck requires two new `SC2034` annotations (no
  existing inline directives are carried):
  - `# shellcheck disable=SC2034` on `read_install_choices` (placed above the function definition,
    not inside its `case` branches where ShellCheck rejects directives with `SC1124`) because
    `SAVED_CHOICES_GNOME_SESSION_TYPE` is assigned here and read only outside `lib/choices.sh` (by
    `needs_gnome_session_type` in planned `lib/pam.sh`); the other five `SAVED_CHOICES_*` outputs
    are read inside `lib/choices.sh`.
  - `# shellcheck disable=SC2034` on `local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""` in
    `saved_install_args` (scoped for `inspect_login_pam_path` in planned `lib/pam.sh`; only
    `LOGIN_PATH_STATE` is read here).
  (`UPDATE_RUN`, `UPDATE_RESTORE_PAM` and `UPDATE_LOGIN_SUM` are both written and read inside
  `lib/choices.sh`, and `shared_login` uses `${shared_login:-1}`, so standalone ShellCheck does not
  flag them.) Whole-`lib/` copy/symlink fixtures auto-include `lib/choices.sh`;
  `set_owner_cli_case`'s `$root/sim` in `tests/cases/packages.sh` patches `$EUID` only in
  `install.sh` and symlinks `lib/` (unaffected); tests that source `install.sh` and call or
  override `read_install_choices`, `save_install_choices`, `update_install_choices_keyring`,
  `login_file_replaced_by_package`, `login_pacnew_logged`, `start_update_run`, `record_login_base`
  and `saved_install_args` (`tests/cases/{home-files,login,packages}.sh`) work unchanged;
  `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `install_choices_file` | `read_install_choices`, `save_install_choices`, `update_install_choices_keyring`, `saved_install_de`, `saved_install_args`, `machine_login_is_fresh`, `preview_install` and `install_main` (`install.sh`), `update_package_plan` and `update_packages` (`install.sh`, planned `lib/desktops.sh`), `show_install_status` (`lib/status.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`), `run_login_mode` (`lib/login-mode.sh`) | None directly (wraps `user_state_file` in `install.sh` / planned `lib/dotfiles.sh`, reading `XDG_STATE_HOME`, `HOME`) |
| `install_choices_readable` | `read_install_choices`, `update_package_plan` and `update_packages` (`install.sh`, planned `lib/desktops.sh`) | None directly (calls `state_path_is_safe` in `install.sh`) |
| `read_install_choices` | `update_install_choices_keyring`, `check_install_choices_path`, `saved_install_de`, `saved_install_args`, `run_verify_session` and `install_main` (`install.sh`), `gnome_pam_restore_cmd` and `needs_gnome_session_type` (`install.sh`, planned `lib/pam.sh`), `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `xinitrc_template` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `_resolve_password_keyring_backend` and `run_login_mode` (`lib/login-mode.sh`), `tests/cases/packages.sh` | Writes caller-local `SAVED_CHOICES_DE`, `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_KEYRING`, `SAVED_CHOICES_NO_KEYRING`, `SAVED_CHOICES_GNOME_SESSION_TYPE` (`SAVED_CHOICES_GNOME_SESSION_TYPE` unread in module, `SC2034` standalone on `read_install_choices`); calls `install_choices_file`, `install_choices_readable` |
| `save_install_choices` | `update_install_choices_keyring`, `install_main` (`install.sh`), `tests/cases/home-files.sh`, `tests/cases/packages.sh` (`tests/cases/login.sh` overrides after sourcing `install.sh`) | None directly (calls `install_choices_file`, `state_path_is_safe` in `install.sh`, `ensure_user_state_dir` and `remember_state_home` in `install.sh` / planned `lib/dotfiles.sh`, `is_builtin_de_id` in `lib/sessions.sh`, `needs_gnome_session_type` in `install.sh` / planned `lib/pam.sh`, `log` in `lib/common.sh`) |
| `update_install_choices_keyring` | `install_main` (`install.sh`, `--pam-only`), `run_login_mode` (`lib/login-mode.sh`), `tests/cases/packages.sh` | Scopes `SAVED_CHOICES_*` local; calls `install_choices_file`, `read_install_choices`, `save_install_choices`, `log` (`lib/common.sh`) |
| `login_file_replaced_by_package` | `capture_replaced_login_sum`, `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `tests/cases/home-files.sh` | Reads `LOGIN_FILE`, `PAM_LOGIN_BASE_STATE`; calls `read_pam_file`, `read_pam_backup_file`, `read_pam_state_file` (`install.sh`, planned `lib/pam.sh`) |
| `pacman_log_times` | `login_pacnew_logged` | None |
| `login_pacnew_logged` | `start_update_run`, `show_install_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `tests/cases/packages.sh` | Reads `LOGIN_FILE`, `PAM_LOGIN_BASE_STATE`, `PACMAN_LOG_FILE`; calls `pacman_log_times`, `pam_path_needs_sudo` (`install.sh`, planned `lib/pam.sh`) |
| `capture_replaced_login_sum` | `start_update_run`, `prepare_login_base_record` | Reads `LOGIN_FILE`; writes `UPDATE_LOGIN_SUM`; calls `login_file_replaced_by_package`, `read_pam_file` (`install.sh`, planned `lib/pam.sh`) |
| `start_update_run` | `install_main` (`install.sh`, `--update`), `tests/cases/packages.sh` (`tests/cases/login.sh` overrides after sourcing `install.sh`) | Writes `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM` (reads `UPDATE_LOGIN_SUM`); calls `capture_replaced_login_sum`, `login_pacnew_logged` |
| `prepare_login_base_record` | `configure_pam` and `configure_gnome_session_type` (`install.sh`, planned `lib/pam.sh`) | Reads `UPDATE_RUN`, `UPDATE_LOGIN_SUM`, `PAM_LOGIN_BASE_STATE`; calls `capture_replaced_login_sum`, `ensure_safe_state_dir` (`install.sh`, planned `lib/pam.sh`) |
| `record_login_base` | `configure_pam` and `configure_gnome_session_type` (`install.sh`, planned `lib/pam.sh`), `tests/cases/packages.sh` | Reads `UPDATE_LOGIN_SUM`, `PAM_LOGIN_BASE_STATE`; calls `ensure_safe_state_dir` (`install.sh`, planned `lib/pam.sh`) |
| `check_install_choices_path` | `saved_install_de`, `saved_install_args`, `install_main` (`install.sh`), `run_login_mode` (`lib/login-mode.sh`) | Reads `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX` (and `SAVED_CHOICES_DE` in a subshell via `read_install_choices`); calls `read_install_choices`, `state_path_is_safe`, `check_dotfile_dir_writable`, `perm_fix` (`install.sh`), `log` (`lib/common.sh`) |
| `saved_install_de` | `install_main` (`install.sh`, `--update`, `--pam-only`), `validate_repair_target_de` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`) | Scopes `SAVED_CHOICES_*` local; calls `install_choices_file`, `read_install_choices`, `check_install_choices_path`, `script_cmd` and `log` (`lib/common.sh`) |
| `saved_install_args` | `install_main` (`install.sh`, `--update`), `show_install_status` (`lib/status.sh`), `tests/cases/packages.sh` | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`, `PAM_GNOME_KEYRING_SESSION`, `UPDATE_RESTORE_PAM`, and `main`'s `shared_login` (via `${shared_login:-1}`, or subshell `shared_login=0` from `show_install_status`); scopes `SAVED_CHOICES_*` and `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` (`LOGIN_PATH_REASON` unread, `SC2034` standalone) local; calls `install_choices_file`, `read_install_choices`, `check_install_choices_path`, `is_builtin_de_id` (`lib/sessions.sh`), `read_pam_state_file`, `read_pam_file`, `inspect_login_pam_path`, `builtin_de_keyring_backend`, `pam_path_needs_sudo`, `pam_lines_to_add`, `pam_restore_hint` (`install.sh`, planned `lib/pam.sh`), `pam_has_keyring_rule`, `script_cmd`, `log` (`lib/common.sh`) |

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
