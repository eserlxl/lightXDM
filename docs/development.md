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
├── lib/                     # modules sourced beside the scripts (common.sh, x11-startup.sh)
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
preflight, status, repair and doctor (plus `lib/x11-startup.sh`). `uninstall.sh` already sources
`lib/common.sh` and moves its target-home cleanup into `lib/uninstall-home.sh` while keeping PAM,
autologin, Polkit, display-manager rollback, preview collectors and `main` in `uninstall.sh`.

A module holds functions only, moved from its entry script unchanged; the entry script keeps its
settings, constants, shared arrays/preview globals and `main` (guarded by
`[[ "${BASH_SOURCE[0]}" == "$0" ]]` so tests and `uninstall_home` can source it), and loads each
module with `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` so modules resolve beside the script
in a checkout, a copied or symlinked tree, or `/usr/share/lightxdm`, stopping with "No such file or
directory" if one is missing.

### Packaging, lint and fixtures for the next two moves

The next two moves extract installer diagnostics (`lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh`)
and uninstall target-home cleanup (`lib/uninstall-home.sh`).

- **Package paths:** `aur/aurgen.install.yaml`'s `lib:` section (`source: lib`,
  `destination: usr/share/$pkgname/lib`, `permissions: read-only`) installs every tracked file under
  `lib/` as `0644` to `/usr/share/lightxdm/lib/status.sh`, `/usr/share/lightxdm/lib/doctor.sh`,
  `/usr/share/lightxdm/lib/repair.sh` and `/usr/share/lightxdm/lib/uninstall-home.sh`. Keeping
  `uninstall.sh`, `lib/common.sh` and `lib/uninstall-home.sh` world-readable is required because
  `uninstall_home` re-sources `uninstall.sh` after dropping root. If `check_launcher_paths` in
  `tests/check_repo_integrity.py` is extended beyond `lib/common.sh` to pin the new modules for
  `install.sh` and `uninstall.sh`, add matching stubs in `tests/test_repo_checks.py`
  (`_create_valid_fixture`).
- **Lint entries:** Add `lib/status.sh`, `lib/doctor.sh` and `lib/repair.sh` (move 1) and
  `lib/uninstall-home.sh` (move 2) individually to `scripts=()` in `lint.sh` (checked by its
  `git ls-files` completeness check). `lint.sh` checks each `lib/*.sh` standalone and also checks
  `install.sh`, `uninstall.sh`, `enable-autologin.sh` and `tests/render-xinitrc.sh` with
  `shellcheck -x -a` (following `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` via
  `source-path=SCRIPTDIR`). Cross-module caller outputs written only for outside readers (SC2034)
  and lowercase caller locals read across a module boundary (SC2154) must be preserved and annotated
  where standalone ShellCheck cannot see the caller. `tests/cases/sessions.sh` generates its
  `lint_py_fixture` stubs from `scripts=()` and greps `install.sh` and `lib/*.sh` so every guide
  reference keeps using `doc_path`.
- **Copied-tree and symlinked-tree fixtures:** Every temporary-tree test already copies or symlinks
  the whole `lib/` directory beside the scripts:
  - `tests/cases/sessions.sh`: `$xinit_installer` (`install.sh` + `lib/`), `$spaced_root`
    (`install.sh`, `uninstall.sh`, `enable-autologin.sh`, `dotfiles/`, `pam/`, `lib/`).
  - `tests/cases/diagnostics.sh`: `$doc_past_repo` (`install.sh`, `enable-autologin.sh`,
    `dotfiles/`, `lib/`).
  - `tests/cases/packages.sh`: `$qemu_fixture` (symlinks `install.sh` + `lib/`), `$past_repo`
    (`install.sh`, `uninstall.sh`, `enable-autologin.sh`, `dotfiles/`, `polkit/`, `lib/`).
  - `tests/cases/login.sh`: `$lm_case/sim` (`install.sh`, `lib/`, `pam/gnome-session-type.conf`,
    and `sed`-patched `uninstall.sh` and `enable-autologin.sh`; the `uninstall.sh` patch only runs
    `--keyring-only`).
  - `tests/cases/uninstall.sh`: `$tty1_bin` (`sed`-patched `enable-autologin.sh` + symlinked
    `lib/`), `$dm_blk_sim` (`sed`-patched `uninstall.sh` + symlinked `lib/`, `dotfiles/`,
    `enable-autologin.sh`).
  - Static checks kept on the entry scripts: `LIGHTXDM_KEYRING_LINES` stays in both `install.sh`
    and `uninstall.sh` (`tests/cases/sessions.sh`), and `LIGHTXDM_OLD_POLKIT_HASHES` stays in
    `uninstall.sh` (`tests/check_repo_integrity.py`).

### `lib/status.sh` (move 1: installer status inspection)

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
  `UPDATE_RESTORE_PAM="$pacnew_replaced"`.
- **Package & lint:** `/usr/share/lightxdm/lib/status.sh`; add `lib/status.sh` to `lint.sh`
  `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `inspect_dotfile_status` | `dotfile_status_line`, `show_install_status`, `run_doctor` | Writes caller-local `DOTFILE_STATUS_STATE`, `DOTFILE_STATUS_SYMLINK_TARGET`, `DOTFILE_STATUS_PENDING_UPDATE`, `DOTFILE_STATUS_BACKUP` |
| `dotfile_status_line` | `show_install_status`, `tests/cases/packages.sh` | Scopes `DOTFILE_STATUS_*` local |
| `gnome_pam_precedes_registration` | `inspect_gnome_pam_status` | None (uses `pam_rules_awk` from `lib/common.sh`) |
| `read_gnome_pam_session_type` | `inspect_gnome_pam_status` | Reads `GNOME_SESSION_TYPE_DEST` |
| `inspect_gnome_pam_status` | `show_install_status`, `run_doctor`, `inspect_fix_pam_state`, `configure_password_login` | Reads `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`; writes caller-local `GNOME_PAM_REQUIRED`, `GNOME_PAM_STATUS_ID`, `GNOME_PAM_STATUS_MSG` |
| `autologin_note_needs_root` | `show_install_status`, `run_doctor`, `configure_password_login` | Reads `AUTOLOGIN_DROPIN_DIR` |
| `shell_file_has_trigger` | `shell_hook_file_state`, `shell_has_tty1_hook` | Reads `SCRIPT_DIR` |
| `shell_hook_file_state` | `inspect_shell_hook_status`, `validate_setup_shell`, `apply_shell_hook` | None |
| `inspect_shell_hook_status` | `show_install_status`, `run_preflight_checks`, `run_guided_wizard`, `run_doctor`, `run_recover`, `run_fix`, `install_main` | Reads `HOME` (plus `ZDOTDIR`, `XDG_CONFIG_HOME` via path helpers); writes caller-local `SHELL_HOOK_STATUS_LOGIN_SHELL`, `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_PATH`, `SHELL_HOOK_STATUS_DISPLAY`, `SHELL_HOOK_STATUS_STATE`, `SHELL_HOOK_STATUS_TEXT` |
| `managed_shell_hook_is_current` | `run_preflight_checks`, `run_guided_wizard`, `run_doctor`, `run_recover`, `run_fix`, `refresh_managed_shell_hooks_on_update`, `install_main` | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` |
| `inspect_gpg_setup_status` | `show_install_status`, `run_doctor` | Reads `HOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`, `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN`; writes caller-local `GPG_SETUP_STATUS_*` (`PIN_OUTSIDE` and `PIN_OUTSIDE_OK` are read only by `run_doctor`, SC2034 standalone) |
| `show_install_status` | `install_main` (`--status [--json]`) | Reads `SCRIPT_DIR`, `HOME`, `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `DM_STATE_FILE`, `AUTOLOGIN_DROPIN_DIR`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`, `PATH_ISSUE_AT`; scopes `SHELL_HOOK_STATUS_*`, `GPG_SETUP_STATUS_*`, `SAVED_CHOICES_*`, `LOGIN_PATH_*`, `GNOME_PAM_*`, `DOTFILE_STATUS_*` local; sets subshell `UPDATE_RESTORE_PAM` |

### `lib/doctor.sh` (move 1: installer doctor reporting and check helpers)

- **Source point:** `install.sh`, where `run_doctor` stood — after `run_guided_wizard` and
  immediately before `lib/repair.sh` (`diag_record_check`, `diag_tty1_getty` and
  `print_diag_checks_json` move here from right after `_DIAG_CHECKS=()`; all top-level sourcing
  finishes before `main "$@"` invokes `run_preflight_checks`, `run_doctor` or `run_fix`).
- **Entry-script settings & shared diagnostic array:** `_DIAG_CHECKS=()` stays declared at top level
  in `install.sh` (right after `print_json_string_array`) because both `run_preflight_checks` (in
  `install.sh`) and `run_doctor` reset `_DIAG_CHECKS=()`, append flat `(name, status, detail)`
  triples through `diag_record_check` / `diag_tty1_getty`, and pass `"${_DIAG_CHECKS[@]}"` to
  `print_diag_checks_json`. Also reads `SCRIPT_DIR`, `DM_STATE_FILE`, `LOGIN_FILE`,
  `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `PAM_GNOME_KEYRING_*`,
  `PAM_KWALLET_*`, and env overrides `HOME`, `SESSION_ROOT`, `ZDOTDIR`, `XDG_CONFIG_HOME`,
  `XDG_DATA_HOME` (plus `XDG_STATE_HOME`, `XAUTHORITY_FILE`, `XAUTHORITY`, `KERNEL_MODULES_DIR`,
  `LOCALE_CONF`, `KBD_MODEL_MAP`, `VCONSOLE_CONF`, `NVIDIA_DRM_MODESET`, `PACMAN_LOG_FILE` via
  check helpers in `install.sh`).
- **Preview outputs & privileges:** Read-only and never runs `sudo`. Emits prose check lines and a
  `Doctor: PASS|FAIL ...` summary, or a `--json` report (`mode`, `healthy`, `status`, `issues`,
  `warnings`, `de`, `summary`, `checks`). Probes autologin via `enable-autologin.sh --status`.
- **Package & lint:** `/usr/share/lightxdm/lib/doctor.sh`; add `lib/doctor.sh` to `lint.sh`
  `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `diag_record_check` | `diag_tty1_getty`, `run_preflight_checks`, `run_doctor` | Appends `(name, status, detail)` to `_DIAG_CHECKS` in `--json` mode |
| `diag_tty1_getty` | `run_preflight_checks`, `run_doctor` | None (uses `tty1_getty_ready` from `lib/common.sh` and `diag_record_check`) |
| `print_diag_checks_json` | `run_preflight_checks`, `run_doctor` | None (uses `json_str` from `lib/common.sh`) |
| `run_doctor` | `install_main` (`--doctor [--json]`), `run_fix` (passes `"" "$target_de"` for repair's selected desktop), `tests/cases/diagnostics.sh` | Resets and reads `_DIAG_CHECKS`; reads entry-script PAM/DM/getty settings and `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `PERM_ADVICE`; scopes `SAVED_CHOICES_*`, `SHELL_HOOK_STATUS_*`, `PAUSE_RESUME`, `PAUSE_FIRST`, `DOTFILE_STATUS_*`, `GPG_SETUP_STATUS_*`, `LOGIN_PATH_*`, `GNOME_PAM_*` local; calls `pause_marker_remedy` (`lib/repair.sh`) and `lib/status.sh` inspectors |

### `lib/repair.sh` (move 1: installer recovery and repair)

- **Source point:** `install.sh`, where `validate_repair_target_de`..`run_fix` stood — immediately
  after `lib/doctor.sh` and before `print_shell_snippet` (and `SHELL_HOOK_BEGIN`/`SHELL_HOOK_END`).
- **Entry-script settings & caller variables:** Reads `HOME`, `DM_STATE_FILE`, `LOGIN_FILE`,
  `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`,
  `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `DESKTOP_USER` and `OWNER_NOTE`. `run_fix` depends on
  `main`'s dynamic-scope locals (`shared_login`, `install_uid`, `claim_owner`, `owner_lock_fd`,
  `sudo_ready`) updated by `plan_install_owner`; `shared_login` is read directly in `run_fix`
  (SC2154 standalone). `run_recover` and `run_fix` set `local UPDATE_RUN=0` for `copy_dotfiles` /
  `copy_dotfile` (and `run_fix` sets `local display_manager_disabled=0` for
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
- **Package & lint:** `/usr/share/lightxdm/lib/repair.sh`; add `lib/repair.sh` to `lint.sh`
  `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `validate_repair_target_de` | `run_recover`, `run_fix` | Reads `HOME`; writes caller-local `REPAIR_TARGET_DE`, `REPAIR_TEMPLATE` |
| `pause_marker_remedy` | `check_pause_marker_removable`, `run_doctor`, `install_main` | Reads `HOME`, `PERM_FIX` (leaves `PERM_OWNER` via `perm_fix`); writes caller-local `PAUSE_RESUME`, `PAUSE_FIRST` (`PAUSE_FIRST` read outside `lib/repair.sh`, SC2034 standalone) |
| `check_pause_marker_removable` | `run_recover`, `run_fix` | Reads `HOME`; scopes `PAUSE_RESUME`, `PAUSE_FIRST` local |
| `run_recover` | `install_main` (`--recover`), `run_fix`, `tests/cases/diagnostics.sh` | Reads `HOME`, `PATH_ISSUE_AT`; scopes `UPDATE_RUN=0` (for `copy_dotfile`), `REPAIR_*`, `SHELL_HOOK_STATUS_*` local |
| `inspect_fix_pam_state` | `run_fix` (`$1=1` read-only probe, `$1=0` `sudo` re-probe) | Reads `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`; scopes `LOGIN_PATH_*`, `GNOME_PAM_*` local; writes caller-local `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `FIX_NEED_PAM_PROBE` |
| `run_fix` | `install_main` (`--fix`) | Reads `HOME`, `DM_STATE_FILE`, `LOGIN_FILE`, `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `DESKTOP_USER`, `OWNER_NOTE`, and `main`'s `shared_login` (plus `plan_install_owner` locals); scopes `REPAIR_*`, `UPDATE_RUN=0`, `display_manager_disabled=0`, `SHELL_HOOK_STATUS_*`, `FIX_*`, `XAUTH_*` local |

### `lib/uninstall-home.sh` (move 2: uninstall target-home cleanup)

- **Source point:** `uninstall.sh`, after `lib/common.sh`, entry-script settings (`SCRIPT_DIR`,
  `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` hoisted above the source line, `DRY_*` preview globals),
  the preview collectors (`dry_action`, `dry_warn_err`, `dry_warn_out`, `dry_note`,
  `append_dry_dotfile_json`, `append_dry_shell_hook_json`, `append_dry_state_file_json`),
  `path_needs_sudo` and `is_lightxdm_polkit_rule`, and before `pam_matches_backup_stream`,
  `preview_keep_home_state`, `preview_shared_uninstall`, `preview_uninstall` and `main`
  (`files_match` moves here from above `path_needs_sudo`, and `uninstall_home` moves here from
  before `shared_login_state_present`).
- **Entry-script settings & preview outputs:** Reads `SCRIPT_DIR`, `SHELL_HOOK_BEGIN`,
  `SHELL_HOOK_END` and target-user env (`TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`,
  `XDG_STATE_HOME`, `PATH`). Keeping `DRY_*` and `append_dry_*` in `uninstall.sh` keeps all
  `DRY_*_JSON` reads/writes in `uninstall.sh`. On `--dry-run [--json]`, `preview_uninstall` calls
  `cleanup_home_dotfiles 1 --with-state`, which emits no writes and feeds `dry_action`,
  `dry_warn_err`, `append_dry_dotfile_json`, `append_dry_shell_hook_json`,
  `append_dry_state_file_json` and `DRY_NEEDS_ROOT`, `DRY_LAST_EDITED_DEST`, `DRY_STATE_DIR`,
  `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE` (direct assignments read only by `uninstall.sh`
  need SC2034 handling standalone). On an early shared-rollback stop (`preview_dm_state_blocked`,
  `preview_pam_needs_review`, `preview_autologin_refused`), `preview_keep_home_state` in
  `uninstall.sh` still calls `resolve_uninstall_state_dir "$TARGET_HOME"` to set `DRY_STATE_DIR`
  and `DRY_STATE_DIR_STATUS=kept`.
- **Privilege transition:** `uninstall_home` reads `target_uid` and `target_gid` from `main` (and
  direct unit-test callers; SC2154 standalone). When `EUID -eq 0`, it drops privileges with
  `setpriv --reuid "$target_uid" --regid "$target_gid" --init-groups --reset-env --` (non-root
  runs omit `setpriv`), passes only `PATH`, `HOME="$TARGET_HOME"`, `TARGET_HOME`, `ZDOTDIR`,
  `XDG_CONFIG_HOME` and `XDG_STATE_HOME` through `env`, and executes
  `bash -ec 'source "$1"; cleanup_home_dotfiles 0 --with-state' bash "$SCRIPT_DIR/uninstall.sh"`.
  It must keep sourcing `"$SCRIPT_DIR/uninstall.sh"` (not `lib/uninstall-home.sh` directly) so the
  target-user shell loads `SCRIPT_DIR`, `lib/common.sh`, `SHELL_HOOK_*`, `DRY_*`, `dry_*` and
  `lib/uninstall-home.sh` without running `main`.
- **Package & lint:** `/usr/share/lightxdm/lib/uninstall-home.sh`; add `lib/uninstall-home.sh` to
  `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `files_match` | `matches_lightxdm_template`, `tests/cases/uninstall.sh` | None |
| `normalize_home_path` | `target_home_is_safe`, `home_dir_is_safe`, `save_edited_dotfile`, `recorded_dotfile_sum`, `matches_lightxdm_template`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `main` (`uninstall.sh`) | None |
| `target_home_is_safe` | `home_dir_is_safe`, `recorded_dotfile_sum`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `tests/cases/packages.sh` | Reads `TARGET_HOME` |
| `home_dir_is_safe` | `home_parent_is_safe`, `matches_lightxdm_template`, `tests/cases/packages.sh` | Reads `TARGET_HOME`, `EUID` |
| `home_parent_is_safe` | `save_edited_dotfile`, `resolve_uninstall_dotfile`, `cleanup_shell_hooks`, `tests/cases/packages.sh` | None (via `home_dir_is_safe`) |
| `next_edited_dotfile_dest` | `save_edited_dotfile` | None |
| `save_edited_dotfile` | `cleanup_home_dotfiles`, `preview_shared_uninstall` and `main` (`uninstall.sh`, for `POLKIT_RULE`) | Reads `TARGET_HOME`; writes `DRY_LAST_EDITED_DEST`; calls `dry_action` |
| `recorded_dotfile_sum` | `matches_lightxdm_template`, `tests/cases/packages.sh` | Reads `TARGET_HOME`; scopes `state_dir`, `saved_state_home` local |
| `resolve_uninstall_dotfile` | `recorded_dotfile_sum`, `matches_lightxdm_template`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir` | Writes caller variable named in `$3` (`printf -v`); overrides `TARGET_HOME=/` for absolute paths |
| `past_lightxdm_template_status` | `matches_lightxdm_template`, `cleanup_home_dotfiles` | Uses `is_past_lightxdm_template` (`lib/common.sh`, reads `SCRIPT_DIR`) |
| `matches_lightxdm_template` | `cleanup_home_dotfiles`, `tests/cases/uninstall.sh`, `tests/cases/packages.sh` | Reads `TARGET_HOME`, `SCRIPT_DIR` |
| `is_safe_rel_hook_path` | `cleanup_shell_hooks`, `cleanup_home_dotfiles` | None |
| `resolve_home_subpath` | `resolve_uninstall_state_dir`, `cleanup_shell_hooks`, `cleanup_home_dotfiles` | None |
| `resolve_uninstall_state_dir` | `recorded_dotfile_sum`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `preview_keep_home_state` (`uninstall.sh`) | Reads `XDG_STATE_HOME`; writes caller-local `state_dir`, `saved_state_home` |
| `cleanup_shell_hooks` (with nested `_add_shell_hook_rel`) | `cleanup_home_dotfiles` | Reads `TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`, `EUID`; writes caller-local `hook_record_status` and `DRY_NEEDS_ROOT`; calls `dry_action`, `dry_warn_err`, `append_dry_shell_hook_json`, `append_dry_state_file_json` |
| `cleanup_home_dotfiles` (with nested `_dotfile_compare_failed`) | `preview_uninstall` (`1 --with-state`), `uninstall_home` (`0 --with-state`), `tests/cases/uninstall.sh`, `tests/cases/packages.sh` | Reads `TARGET_HOME`, `XDG_CONFIG_HOME`, `DRY_LAST_EDITED_DEST`; writes `DRY_NEEDS_ROOT`, `DRY_LAST_EDITED_DEST`; scopes `state_dir`, `saved_state_home`, `hook_record_status` local; calls `dry_action`, `dry_warn_err`, `append_dry_dotfile_json`, `append_dry_state_file_json` |
| `cleanup_home_state_dir` | `cleanup_home_dotfiles` (`--with-state`), `tests/cases/packages.sh` | Reads `TARGET_HOME`; scopes `saved_state_home` local; writes `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_NEEDS_ROOT`; calls `dry_action`, `dry_warn_err`, `append_dry_state_file_json` |
| `uninstall_home` | `main` (`uninstall.sh`, non-owner and owner live paths), `tests/cases/uninstall.sh`, `tests/cases/packages.sh` | Reads caller-local `target_uid`, `target_gid` (SC2154 standalone), `EUID`, `SCRIPT_DIR`, `PATH`, `TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME` |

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
