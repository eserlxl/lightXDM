# Development

How the repository is laid out and how to check a change before sending it.

```sh
bash lint.sh               # ShellCheck, template history, Python syntax, and repo integrity checks
bash tests/run.sh          # behavior suite and Python unit tests (--strict also fails on skipped checks)
bash tests/docker-arch.sh  # package lists, real PAM logins, --take-pacnew and a second user in an Arch container (needs Docker)
bash tests/qemu-arch.sh    # real TTY1 password logins in QEMU VMs (needs Docker and KVM; slow)
bash tests/gpg-isolation-check.sh  # the suite in bwrap; fails if a case reaches the host gpg-agent (before a release)
```

There is no hosted CI: `bash lint.sh` and `bash tests/run.sh --strict`, run on your own machine,
are the only gate, and both must pass for every change. Run `lint.sh` in the memory-capped scope
below and never run two at once; **Zero-skip test host.** lists what `--strict` needs.

Both `tests/docker-arch.sh` and `tests/qemu-arch.sh` accept `--strict` (or
`LIGHTXDM_STRICT_TESTS=1`) to exit 1 instead of 0 when a missing prerequisite causes a `SKIP`.

**Zero-skip test host.** `bash tests/run.sh --strict` (or `LIGHTXDM_STRICT_TESTS=1`) exits 1 on
any `SKIP`, and it passes with `SKIP=0` only on an Arch Linux host set up like this: run it as a
regular non-root user from a full git clone (a shallow clone skips the template-history and clone
checks; `git fetch --unshallow` fixes it); install `git`, `shellcheck`, `python`, `zsh`, `fish`,
`bubblewrap` and `tzdata`; enable `tr_TR.UTF-8 UTF-8` in `/etc/locale.gen` and run `locale-gen`;
allow unprivileged user namespaces (`unshare -r true` must succeed); keep `/dev/full`; and keep the
standard Arch layout (`/` not writable by the user, `/bin` a symlink to `usr/bin` owned by root,
`/root` not searchable and `/etc/shadow` not readable by the user). `lint.sh` runs `zsh -n` and
`fish --no-execute` on the completions only when those shells are installed and checks
`dotfiles/template-history.sha256` only in a full clone, so the same setup keeps those lint checks
from being skipped too.

**Memory-capped checks.** ShellCheck in `lint.sh` peaks at about 4.3 GB on the largest test file,
and the peak moves with the checkout path, so run the gate in a capped scope and never run two at
once: `systemd-run --user --scope -p MemoryMax=16G -p MemorySwapMax=0 bash lint.sh`. To measure each
file's peak (target: at most 6 GB per file), check one file at a time:

```sh
for f in tests/cases/*.sh tests/fixtures.sh tests/run.sh; do
  echo "=== $f"
  systemd-run --user --wait --pipe --same-dir -p MemoryMax=16G -p MemorySwapMax=0 \
    shellcheck "$PWD/$f" 2>&1 >/dev/null | sed -n '/Memory peak/p'
done
```

To check that a test refactor keeps every assertion, save the normalized `PASS:`/`SKIP:` rows of a
`bash tests/run.sh` log before the change and compare them with a run after it (the sed masks the
per-run `mktemp -d` paths):
`sed -nE '/^(PASS|SKIP): /{s#/[^[:space:]]*/tmp\.[A-Za-z0-9]{10}#<TMP>#g;p}' run.log | LC_ALL=C sort > after.sorted && diff before.sorted after.sorted`.

**Host gpg-agent isolation.** A temporary `HOME` still maps to the host's default gpg-agent socket,
so a case that reaches the host `gpgconf --kill gpg-agent` (`_reload_gpg_agent`, for example through
`--setup-gpg`) stops the developer's real agent and locks their signing keys. `tests/fixtures.sh`
puts `gpgconf` and `gpg-connect-agent` stubs in `$STUB_BIN`; a case whose `PATH` skips `$STUB_BIN`
but reaches `/usr/bin` calls `link_gpg_stubs "$bin"` before it runs anything that may reload the
agent. The last row of `tests/run.sh` compares the host socket (`host_gpg_agent_fingerprint`) at
the start and the end of the run and fails when it was recreated, which also happens when the agent
is restarted outside the suite during the run. To prevent that instead of noticing it, and to
name the case, run `bash tests/gpg-isolation-check.sh` before a release and after adding a case
with its own `PATH`: it runs the suite in bwrap with the host socket directory hidden and logging
stand-ins over the host `gpgconf` and `gpg-connect-agent`, and exits 1 with each agent-changing call
and the row before it (rows that need a root-owned `/` fail inside that sandbox; only its verdict
counts there).

**Suite size budget.** Keep every `tests/cases/*.sh` file at or under 6 GB ShellCheck peak, and
plan a split once a file passes about 4,500 lines. Split along a contiguous seam (whole cases with
their setup and readers): move the block byte-for-byte into a new file that starts with the
six-line header of the other case files, source it from `tests/run.sh` right next to its parent so
the run order is unchanged (`check_case_sources` (`tests/check_repo_integrity.py`) fails when a case
file has no unindented `source` line there), list it in `lint.sh` `scripts=()`, repoint the
`docs/development.md` anchors of moved functions in the same commit, and compare the normalized
`PASS:`/`SKIP:` rows before and after.

**JSON contract.** `json_contract_case` (`tests/cases/json-contracts.sh`) pins the eight `--json`
surfaces: one JSON object on stdout, its `mode`, its exit code, an empty stderr and the exact
top-level keys, in a clean and a degraded state each. A change to any `--json` key set updates
`json_contract_keys` and the `docs/cli-reference.md` [JSON output](cli-reference.md#json-output)
table in the same commit, and follows the additive-field policy stated there: add fields, never
rename or remove one outside a major release.

`install.sh` and `uninstall.sh` recognize a home file that an older lightXDM version installed by
its sha256 in `dotfiles/template-history.sha256`, which lists every version of every bundled
template, so the check also works in a copy without `.git`. After editing a template in
`dotfiles/`, regenerate the list through a temporary file, so a run that fails or refuses (as in a
shallow clone) leaves the list as it was:
`bash tests/template-history.sh > dotfiles/template-history.sha256.tmp && mv dotfiles/template-history.sha256.tmp dotfiles/template-history.sha256`;
`bash tests/template-history.sh --check` (run by `lint.sh` and `tests/run.sh`) fails until the list
matches the git history. When the edit changes `_lightxdm_record_attempt` in
`dotfiles/.bash_profile`, also refresh both the `zsh` and `fish` snippet fences in
`docs/startx-autologin.md` from `bash install.sh --shell-snippet zsh` and
`bash install.sh --shell-snippet fish` (`print_shell_snippet` in `lib/shell-hooks.sh` embeds that
function, and `tests/cases/cli.sh` checks both fences byte-for-byte).

## Adding an install option

When adding an option to `parse_install_args` in `install.sh`, add it to the `only_options_seen`
allowlist of any exclusive or standalone mode that should accept it (a new mode guarded by
`only_options_seen` is picked up automatically by regeneration), then regenerate the verdict
table in `tests/cases/cli-exclusive-mode-verdicts.tsv` with
`LIGHTXDM_REGEN_VERDICTS=1 bash tests/run.sh` (or run `exclusive_mode_verdicts_case` in
`tests/cases/cli.sh` alone with `LIGHTXDM_REGEN_VERDICTS=1`). Review the diff in
`tests/cases/cli-exclusive-mode-verdicts.tsv` — new rows should be refusals unless a mode is meant
to accept the option — and commit the updated table with the change; normal `bash tests/run.sh`
runs fail with `MISSING_FIXTURE_OPT` or `MISSING_FIXTURE_MODE` until the table covers every option
in `parse_install_args` and every `only_options_seen`-guarded mode.

For an option that manages a file under `~/.config/lightxdm`, define a `check_*_path` / `apply_*`
pair in `install.sh` over `_check_lightxdm_config_file_path` and `_write_lightxdm_config_file`
(with `lightxdm_config_file_path`), following `check_autostart_delay_path` /
`apply_autostart_delay`, `check_crash_window_path` / `apply_crash_window`, and
`check_session_journal_path` / `apply_session_journal`. Call `check_*_path` in `install_main`
before `plan_install_owner`, `dry_run` preview, and `sudo` on combined installs, and pass it as
the re-check callback to `_write_lightxdm_config_file` inside `apply_*`.

Hand-kept places to check when adding an install option:

- **`--pam-only` refusal text** — `pam_only` block in `run_install_mode` (`install.sh`): keep the
  hand-listed disallowed options in its `log` refusal message aligned with its `only_options_seen`
  allowlist. Pinned by `exclusive_mode_verdicts_case` (`tests/cases/cli.sh`),
  `autostart_delay_cli_case` (`tests/cases/home-files.sh`), and
  `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`).
- **`--list-packages` guards** — `list_only` block in `run_install_mode` (`install.sh`):
  the block ends its targeted guards with a catch-all
  `only_options_seen --list-packages --de --no-keyring --no-packages --no-polkit-rule --non-interactive`
  check, so a new option is refused automatically. Add a targeted guard before the catch-all only
  when the option needs its own verbatim message. Pinned by `autostart_delay_cli_case`
  (`tests/cases/home-files.sh`), `session_journal_exclusive_refusal_case`
  (`tests/cases/rollback-guards.sh`), `exclusive_mode_verdicts_case` and the `--list-packages` rows
  beside `lp_flag_err_msg` (`tests/cases/cli.sh`).
- **`apply_install` steps and `install_step` names** — `apply_install` (`install.sh`): set
  `install_step` (used by its `EXIT` trap on failure), call the live `apply_*` helper (as with
  `apply_autostart_delay`, `apply_crash_window`, and `apply_session_journal`), and append
  `install_step` to `completed_steps`. Combined live installs through `apply_install` are pinned
  by `autostart_delay_cli_case` (`tests/cases/home-files.sh`), `crash_window_cli_case`
  (`tests/cases/cli.sh`), and `session_journal_cli_case` (`tests/cases/cli.sh`).
- **Dry-run previews** — `dry_run` branch after `preview_install` in `install_main` (`install.sh`):
  call the option's `apply_*` helper in preview mode (`1`, alongside `apply_shell_hook`,
  `apply_gpg_setup`, `apply_autostart_delay`, `apply_crash_window`, and `apply_session_journal`),
  after validating its path via `check_*_path` ahead of `plan_install_owner`. Pinned by
  `autostart_delay_cli_case` (`tests/cases/home-files.sh`), `crash_window_cli_case`
  (`tests/cases/cli.sh`), and `session_journal_cli_case` (`tests/cases/cli.sh`).
- **Standalone mode blocks** — `de_specified` standalone blocks in `run_install_mode` (`install.sh`):
  for an option that runs without `--de`, add a block guarded by `only_options_seen`, a non-root
  `EUID` check when `dry_run` is `0`, and `check_home_dir_safe` before calling its `apply_*`
  helper (as with `apply_autostart_delay`, `apply_crash_window`, and `apply_session_journal`).
  Pinned by `exclusive_mode_verdicts_case` (`tests/cases/cli.sh`), `autostart_delay_cli_case`
  (`tests/cases/home-files.sh`), `crash_window_cli_case` (`tests/cases/cli.sh`),
  `session_journal_cli_case` (`tests/cases/cli.sh`), and `session_journal_exclusive_refusal_case`
  (`tests/cases/rollback-guards.sh`).
- **`--status` Reproduce builder** — `reproduce_args` / `reproduce_text` builder in
  `status_reproduce_args` (`lib/status.sh`): starting from `saved_install_args` (`lib/choices.sh`),
  append the option when live state is valid or managed and omit it when absent, invalid, or
  symlinked. Pinned by `status_autostart_delay_reproduce_case` (`tests/cases/diagnostics-cases.sh`),
  `status_session_journal_reproduce_case` (`tests/cases/diagnostics-cases.sh`), and
  `crash_window_cli_case` (`tests/cases/cli.sh`).
- **`--doctor` ignored-file rows** — `doctor_check_environment` (`lib/doctor.sh`): if the login
  hooks ignore an invalid, unreadable, symlinked, or non-regular `~/.config/lightxdm` file, add a
  `diag_record_check` `"warn"` row with fix advice (using a state helper like
  `autostart_delay_state` or `crash_window_state` in `lib/status.sh`). Pinned by
  `doctor_autostart_delay_remedy_case` and `status_autostart_delay_reproduce_case`
  (`tests/cases/diagnostics-cases.sh`).
- **Shell completion placeholder filter** — `re_enum` branch in `_lightxdm_complete`
  (`completions/bash/lightxdm-install`), `_lightxdm` (`completions/zsh/_lightxdm`), and
  `__lightxdm_complete` (`completions/fish/lightxdm-install.fish`): options and `<a|b>` values are
  parsed from `--help` automatically, and `raw_val` already filters `"seconds"` for
  `<seconds|...>`, so any new non-literal placeholder in `<placeholder|...>` must be filtered
  identically in all three `re_enum` blocks. Pinned by `autostart_delay_cli_case`
  (`tests/cases/home-files.sh`) and `crash_window_cli_case` (`tests/cases/cli.sh`).
- **Completion account filter** — `is_user_opt` / `is_user_pos` branch in `_lightxdm_complete`
  (`completions/bash/lightxdm-install`), `_lightxdm` (`completions/zsh/_lightxdm`), and
  `__lightxdm_complete` (`completions/fish/lightxdm-install.fish`): mirrors
  `autologin_account_problem` (`lib/common.sh`), `change_autologin`'s username check
  (`enable-autologin.sh`), and `set_machine_owner` (`lib/owner.sh`) — the first entry of a name
  counts, only numeric non-zero UIDs stay for `--set-owner <user>` and
  `lightxdm-autologin <username>`, and `<username>` also drops `*nologin`/`*false` shells and names
  outside the spelled-out portable charset. All three run `getent passwd` only from an absolute path.
  When it fails, bash uses `compgen -u` minus `root` (and minus names outside the charset for
  `<username>`), while zsh and fish apply the full rules to `/etc/passwd`. Zsh's `_users` and fish's
  `__fish_complete_users` are not used: both offer every account, and the fish helper runs `getent`
  from a relative `PATH` entry; a zsh `users` style therefore has no effect here. An option that
  `--help` lists with a `<user>` or `<username>` value joins `opt_user` on its own and gets only the
  UID rule; one that also needs the shell and charset rules must be added to the `is_user_pos` test
  in all three files. Pinned by the `"(d) User completion"`
  and `"(f) Fish and zsh user completion"` blocks in `tests/cases/completions.sh`.
- **`install-pending` no-write row** — `ro_cmds` in `install_pending_lifecycle_case`
  (`tests/cases/templates-and-keyring.sh`): add standalone and `--dry-run` invocations of the new option so
  `install_pending_lifecycle_case` pins that they never write `install-pending` (written only by
  `write_install_pending` in `apply_install`).
- **User docs** — `docs/cli-reference.md` and `docs/installation.md`: add an option bullet in
  `docs/cli-reference.md` ("CLI Reference") and a matching bullet under "What the installer does"
  in `docs/installation.md`, and keep every hand-copied option list aligned with its counterpart:
  the `--install-session` optional-flags line in `install.sh` `--help` ("Options" section) against
  the `--install-session` bullets in `docs/cli-reference.md` ("CLI Reference") and
  `docs/installation.md` ("What the installer does"); the `--dry-run` list under "What the
  installer does" in `docs/installation.md`; the `--pam-only` list under "What the installer does"
  in `docs/installation.md` against the `pam_only` refusal text in `run_install_mode`
  (`install.sh`); and the "Root and user rules" section of `docs/cli-reference.md`. The presence of
  an option's bullet in `docs/cli-reference.md` is pinned by the option-coverage block in
  `tests/cases/cli.sh`. `check_docs_tree` (`tests/check_repo_integrity.py`) pins the Project
  Structure `docs/` tree to the tracked `docs/*.md`. `check_install_option_docs`
  (`tests/check_repo_integrity.py`) pins the `--pam-only` list to the refusal message and allowlist
  in `run_install_mode` (`install.sh`), and the `--dry-run` paired-mode list to the
  `only_options_seen` calls that take `--dry-run` plus its table of other `--dry-run` modes.
  `check_cross_doc_option_lists` (`tests/check_repo_integrity.py`) keeps the `--install-session`
  optional flags equal across `install.sh --help`, `docs/cli-reference.md` and
  `docs/installation.md`, and the `--guided` key options present in `--help`, `docs/features.md`,
  `docs/cli-reference.md` and `docs/installation.md`. `check_root_rules_doc`
  (`tests/check_repo_integrity.py`) pins "Root and user rules" to the root guards; a new mode or
  guard that fits no row needs that function's table updated in the same commit. The `--dry-run`
  modifier list ("apply as usual") stays hand-maintained.

## Privilege boundaries

The rules the privilege audit checked, each with what pins it:

- **Shell scripts under sudo:** `machine_login_is_fresh` (`lib/owner.sh`) and
  `legacy_pam_backup_candidate` (`lib/pam.sh`) pass a single-quoted script to `sudo sh -c` and
  hand every value in as a positional argument; there is no other `sudo sh -c`, `sudo bash -c` or
  `eval` as root.
- **`authenticate_sudo` (`install.sh`):** it uses `sudo -n` under `--non-interactive` and runs no
  `sudo -v` after a failed stderr write, which covers `run_fix` (`lib/repair.sh`),
  `run_login_mode` (`lib/login-mode.sh`) and `claim_install_owner` (`lib/owner.sh`) (pinned by
  `auth_sudo_write_error_case` and `update_sudo_write_error_case` in `tests/cases/cli.sh`).
- **Refusals run no sudo:** an exclusive-mode refusal stops before any sudo call (pinned by
  `exclusive_mode_verdicts_case` (`tests/cases/cli.sh`)).
- **Repeated flags:** the six `argument_count` modes refuse a repeated flag on purpose (see
  "Untouched guards" below).
- **Root state files:** they are published by same-directory staging (`publish_pam_state_file`
  (`lib/pam.sh`), `write_machine_owner` (`lib/owner.sh`), `record_disabled_unit`
  (`lib/display-managers.sh`)).
- **VM directory:** it stays private (`prepare_vm_dir` (`tests/qemu-arch.sh`)); `pkgcache` inside
  it is 0777 by design (pinned by `test_qemu_image_cache` (`tests/cases/packages.sh`)).

## Project Structure
```
lightXDM/
├── README.md
├── install.sh
├── lib/                     # modules sourced beside the scripts (common.sh, x11-startup.sh, status.sh, doctor.sh, repair.sh, shell-hooks.sh, gpg.sh, sessions.sh, checks.sh, preflight.sh, guided.sh, login-mode.sh, desktops.sh, pam.sh, choices.sh, dotfiles.sh, paths.sh, display-managers.sh, owner.sh, verify-session.sh, uninstall-home.sh, uninstall-pam.sh, uninstall-display-managers.sh, uninstall-preview.sh)
├── enable-autologin.sh
├── uninstall.sh
├── lint.sh
├── alpm/
│   └── lightxdm-login-pacnew.hook  # packaged pacman hook: runs pam/login-pacnew-note.sh after util-linux updates
├── aur/
│   └── aurgen.install.yaml  # aurgen config of the lightxdm AUR package; aurgen generates the other aur/ files
├── bin/                     # lightxdm-install, -update, -uninstall, -autologin: the package's /usr/bin launchers
├── completions/
│   ├── bash/                # lightxdm-install, -update, -uninstall, -autologin: /usr/share/bash-completion/completions scripts derived from --help
│   ├── zsh/                 # _lightxdm: /usr/share/zsh/site-functions/_lightxdm completion derived from --help
│   └── fish/                # lightxdm-install.fish, -update.fish, -uninstall.fish, -autologin.fish: /usr/share/fish/vendor_completions.d scripts derived from --help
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
│   └── 49-nopasswd.rules  # last rule older versions installed, pinned in lib/common.sh by LIGHTXDM_OLD_POLKIT_HASHES and used by the tests
├── docs/
│   ├── cli-reference.md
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
│   ├── docker-arch.sh     # real PAM logins, --take-pacnew and a second user in an Arch container (needs Docker)
│   ├── gpg-isolation-check.sh  # runs the suite in bwrap; fails if a case reaches the host gpgconf or gpg-connect-agent
│   ├── fixtures.sh        # shared counters, stubs, fixtures, cross-suite case helpers and init_preflight_fixture, sourced by run.sh before the cases
│   ├── qemu-arch.sh       # real TTY1 logins in QEMU VMs (needs Docker and KVM)
│   ├── qemu/
│   │   ├── build-image.sh  # builds the VM image in a privileged Arch container
│   │   └── vmtest.py       # boots one VM, installs, types the TTY1 login, checks the session
│   ├── render-xinitrc.sh  # renders a bundled X11 launcher from lib/x11-startup.sh
│   ├── run.sh             # behavior suite entry point and Python unit tests (--strict fails on skipped checks; --help)
│   ├── template-history.sh  # prints or --check-verifies dotfiles/template-history.sha256 from git history
│   ├── test_repo_checks.py  # unit tests for check_repo_integrity.py (run by tests/run.sh, or python3 -B -m unittest discover -s tests)
│   └── test_vmtest.py     # host-side unit tests for qemu/vmtest.py and the functions of docker-arch.sh (run by tests/run.sh, or python3 -B -m unittest discover -s tests)
└── LICENSE
```

## Script modules

`install.sh` is moving into modules under `lib/`, one per feature area: common (which also holds
the JSON and TTY1 getty helpers), checks, desktops, choices, login-mode, guided, paths,
display-managers, owner, verify-session, gpg, shell-hooks, dotfiles, pam, sessions, preflight,
status, repair and doctor (plus `lib/x11-startup.sh`). `lib/common.sh`,
`lib/x11-startup.sh`, `lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh`, `lib/shell-hooks.sh`,
`lib/gpg.sh`, `lib/sessions.sh`, `lib/checks.sh`, `lib/preflight.sh`, `lib/guided.sh` and
`lib/login-mode.sh` are already extracted (completing the third extraction wave), and
`lib/desktops.sh`, `lib/pam.sh`, `lib/choices.sh` and `lib/dotfiles.sh` are extracted
(completing Wave 4). `lib/paths.sh`, `lib/display-managers.sh` and `lib/owner.sh` are extracted
(completing Wave 5's three seams), and `lib/verify-session.sh` plus `install.sh`'s
`resolve_install_desktop`, `print_install_summary`, `apply_install` and `run_install_mode` phases
(and option-allowlist helpers) are extracted (completing [Wave 6 (complete)](#wave-6-complete)).
The `install_main` option loop is extracted into `install.sh`'s own `parse_install_args`,
described under [Wave 5 (complete)](#wave-5-complete).
`uninstall.sh` sources `lib/common.sh`, `lib/uninstall-home.sh` (target-home cleanup),
`lib/uninstall-pam.sh` (login PAM rollback), `lib/uninstall-display-managers.sh`
(display-manager rollback) and `lib/uninstall-preview.sh` (dry-run preview collectors),
completing [Uninstall wave 2 (complete)](#uninstall-wave-2-complete), while keeping autologin
and Polkit rollback, the `DRY_*` preview globals/helpers, the `$EUID` helpers and `main` in `uninstall.sh`.

Apart from the shared settings in `lib/common.sh`, modules hold functions only. Each entry script keeps its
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
onboarding (`lib/guided.sh`), installer login-mode switching/path checks (`lib/login-mode.sh`),
installer desktop detection/selection menus/package management (`lib/desktops.sh`), installer
PAM keyring rules/backups/GNOME session-type configuration (`lib/pam.sh`), installer
install-choices persistence/`.pacnew` tracking/`--update` arguments (`lib/choices.sh`),
installer user state/dotfile preservation/installation/pending updates (`lib/dotfiles.sh`),
installer shared home/state path and permission guards (`lib/paths.sh`), installer
display-manager handover and rollback records (`lib/display-managers.sh`), installer desktop
account identity and machine login owner (`lib/owner.sh`), installer session and keyring
verification (`lib/verify-session.sh`), uninstall target-home cleanup
(`lib/uninstall-home.sh`), uninstall login PAM rollback (`lib/uninstall-pam.sh`), uninstall
display-manager rollback (`lib/uninstall-display-managers.sh`) and uninstall dry-run preview
collectors (`lib/uninstall-preview.sh`) are already extracted.

- **Package paths:** `aur/aurgen.install.yaml`'s `lib:` section (`source: lib`,
  `destination: usr/share/$pkgname/lib`, `permissions: read-only`) installs every tracked file under
  `lib/` as `0644` to `/usr/share/lightxdm/lib/<area>.sh`. Keeping `uninstall.sh`, `lib/common.sh`,
  `lib/uninstall-home.sh`, `lib/uninstall-pam.sh`, `lib/uninstall-display-managers.sh` and
  `lib/uninstall-preview.sh` world-readable is required because `uninstall_home` and root
  `preview_home_dotfiles` re-source `uninstall.sh` after dropping root. `check_launcher_paths` in
  `tests/check_repo_integrity.py` verifies all four `/usr/bin/lightxdm-*` launchers (`bin/`),
  resolves each launcher's entry script under `/usr/share/lightxdm/`, parses each entry script's
  `. .../lib/<area>.sh` (or `source`) lines, and verifies every launcher, entry script and sourced
  module is packaged at its expected runtime path. `check_alpm_hook` (via `_parse_alpm_hook` and
  `_validate_alpm_hook_sections`) verifies `alpm/lightxdm-login-pacnew.hook` is packaged to
  `/usr/share/libalpm/hooks/lightxdm-login-pacnew.hook`, validates its `[Trigger]`
  (`Operation = Upgrade`, `Type = Path`, `Target = etc/pam.d/login`) and `[Action]`
  (`When = PostTransaction`, `Exec =`) sections, and verifies the `Exec =` script target exists
  under `pam/` and is packaged under `/usr/share/lightxdm/pam/`. The `completions:` section
  (`source: completions/bash`, `destination: usr/share/bash-completion/completions`,
  `permissions: read-only`) installs the four `0644` bash completion files (`lightxdm-install`
  defines `_lightxdm_complete` from each command's cached `--help` output; the other three source it
  and register `complete -F`), `completions_zsh:` (`source: completions/zsh`,
  `destination: usr/share/zsh/site-functions`, `permissions: read-only`) installs `0644` `_lightxdm`
  (`#compdef` for all four launchers), and `completions_fish:` (`source: completions/fish`,
  `destination: usr/share/fish/vendor_completions.d`, `permissions: read-only`) installs the four
  `0644` `lightxdm-*.fish` files (`lightxdm-install.fish` defines `__lightxdm_complete`; the other
  three source it from `(status dirname)` and register `complete -c`), all verified by
  `CONDITIONAL_MAPPINGS` in `tests/check_repo_integrity.py`; bash completions are listed in `lint.sh`
  `scripts=()`, and `lint.sh` checks `completions/zsh` with `zsh -n` and `completions/fish` with
  `fish --no-execute` when those shells are installed.
- **Lint entries:** `lib/common.sh`, `lib/x11-startup.sh`, `lib/status.sh`, `lib/doctor.sh`,
  `lib/repair.sh`, `lib/shell-hooks.sh`, `lib/gpg.sh`, `lib/sessions.sh`, `lib/checks.sh`,
  `lib/preflight.sh`, `lib/guided.sh`, `lib/login-mode.sh`, `lib/desktops.sh`, `lib/pam.sh`,
  `lib/choices.sh`, `lib/dotfiles.sh`, `lib/paths.sh`, `lib/display-managers.sh`, `lib/owner.sh`,
  `lib/verify-session.sh`, `lib/uninstall-home.sh`, `lib/uninstall-pam.sh`,
  `lib/uninstall-display-managers.sh` and `lib/uninstall-preview.sh` are listed in `scripts=()` in
  `lint.sh` (checked
  by its `git ls-files` completeness check). `lint.sh` checks
  each `lib/*.sh` standalone and also checks `install.sh`, `uninstall.sh`, `enable-autologin.sh`
  and `tests/render-xinitrc.sh` with `shellcheck -x -a` (following
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` via `source-path=SCRIPTDIR`). Cross-module
  caller outputs written only for outside readers (SC2034) and lowercase caller locals or unquoted
  associative-array nameref keys read across a module boundary (SC2154) must be preserved and
  annotated where standalone ShellCheck cannot see the caller. `tests/cases/sessions.sh` generates
  its `lint_py_fixture` stubs from `scripts=()`, and `tests/cases/templates-and-keyring.sh` greps
  `install.sh` and `lib/*.sh` so every guide reference keeps using `doc_path`.
- **Copied-tree and symlinked-tree fixtures:** Every temporary-tree fixture that runs `install.sh`
  already copies or symlinks the whole `lib/` directory beside the scripts (so new `install.sh`
  modules are picked up automatically), while simulated-root `sed` fixtures for `uninstall.sh` and
  `enable-autologin.sh` patch or link only the `lib/` modules those scripts source (`lib/common.sh`,
  `lib/uninstall-home.sh`, `lib/uninstall-pam.sh`, `lib/uninstall-display-managers.sh` and
  `lib/uninstall-preview.sh`):
  - `tests/cases/sessions.sh`: `$xinit_installer` (`install.sh` + `lib/`).
  - `tests/cases/templates-and-keyring.sh`: `$spaced_root`
    (`install.sh`, `uninstall.sh`, `enable-autologin.sh`, `dotfiles/`, `pam/`, `lib/`),
    `autologin_require_password_case`'s `$root/sim` (`sed`-patched `enable-autologin.sh` + symlinked
    `lib/`), `autologin_identity_guards_case`'s `$root/sim` (`sed`-patched `enable-autologin.sh` and
    `lib/common.sh`).
  - `tests/cases/diagnostics-paths.sh`: `$doc_past_repo` (`install.sh`, `enable-autologin.sh`,
    `dotfiles/`, `lib/`).
  - `tests/cases/packages.sh`: `$qemu_fixture` (symlinks `install.sh` + `lib/`).
  - `tests/cases/state-and-owner.sh`: `$past_repo`
    (`install.sh`, `uninstall.sh`, `enable-autologin.sh`, `dotfiles/`, `polkit/`, `lib/`),
    `set_owner_cli_case`'s `$root/sim` (`sed`-patched `install.sh` and `lib/owner.sh` in a real
    `lib/` directory that symlinks every other `lib/*.sh`, patching `$EUID` only in those two files
    for `--set-owner`; its guard fails on every host unless `set_machine_owner()` is defined in one
    of them).
  - `tests/cases/login.sh`: `$lm_case/sim` (`install.sh`, `lib/`, `pam/gnome-session-type.conf`,
    and `sed`-patched `uninstall.sh` and `enable-autologin.sh`; the `uninstall.sh` patch only runs
    `--keyring-only`).
  - `tests/cases/uninstall.sh`: `$tty1_bin` (`sed`-patched `enable-autologin.sh` + symlinked
    `lib/`).
  - `tests/cases/options-rollback.sh`: `$dm_blk_sim` (`sed`-patched `uninstall.sh` + symlinked
    `lib/`, `dotfiles/`, `enable-autologin.sh`), `$hf_dir/unreadable_repo` (copied `uninstall.sh` +
    symlinked `lib/`, `dotfiles/`, `enable-autologin.sh`), `$unr_bak_sim`, `$upw_sim` and `$uos_sim`
    (`sed`-patched `uninstall.sh` and `lib/uninstall-home.sh` + symlinked `lib/common.sh`,
    `lib/uninstall-pam.sh`, `lib/uninstall-display-managers.sh`, `lib/uninstall-preview.sh`,
    `dotfiles/`, `enable-autologin.sh`), `$uop_sim`, `$uod_sim`, `$bth_sim` and `$uopm_sim`
    (`sed`-patched `uninstall.sh`, `lib/common.sh` and `lib/uninstall-home.sh` + symlinked
    `lib/uninstall-pam.sh`, `lib/uninstall-display-managers.sh`, `lib/uninstall-preview.sh`,
    `dotfiles/`, `enable-autologin.sh`). Case 56b checks from the text, on every host, that these seven provide
    exactly the modules `uninstall.sh` sources.
  - `tests/cases/sessions.sh` checks that `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`,
    `GNOME_PAM_TTY_GATE` and `GNOME_PAM_ENV_LINE` stay in both `install.sh` and `uninstall.sh`.
    `tests/check_repo_integrity.py` checks that `LIGHTXDM_OLD_POLKIT_HASHES` in `lib/common.sh`
    includes the frozen Polkit rule's SHA-256 digest.

### `lib/common.sh` (shared helpers across all entry scripts)

- **Source points:** `install.sh` (after top-level `readonly` constants), `uninstall.sh` (after
  `SCRIPT_DIR`) and `enable-autologin.sh` (after `SCRIPT_DIR`). `run_login_mode`
  (`lib/login-mode.sh`) sources `uninstall.sh` and `enable-autologin.sh` together in one privileged
  shell, so `lib/common.sh` can be sourced more than once in the same shell.
- **Shared settings & constants:** Declares `MACHINE_OWNER_FILE` (env-overridable,
  default `/etc/lightxdm/owner-uid`), `LIGHTXDM_OLD_POLKIT_HASHES` and `AUTOLOGIN_EXEC_RE` (systemd `ExecStart=` autologin regex) without
  `readonly` so re-sourcing `lib/common.sh` stays safe. Also reads `SCRIPT_DIR`, `LOGIN_FILE`,
  `EUID`, `SUDO_UID`, `SUDO_USER`, `PWD`, and test seam `LIGHTXDM_TRUSTED_ROOT`.
- **Package & lint:** `/usr/share/lightxdm/lib/common.sh` (world-readable `0644`, required when
  `uninstall.sh` re-sources it after dropping root); listed in `lint.sh` `scripts=()` and followed
  by `shellcheck -x -a` from `install.sh`, `uninstall.sh` and `enable-autologin.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `log` | `install.sh`, `main` (`uninstall.sh`), `lib/*` modules, `lib/common.sh` (`check_state_file_parents`, `lock_machine_owner`, `require_machine_owner`, `check_tty1_getty`, `check_root`) | None |
| `home_link_is_trusted` | `follow_home_link` and `home_link_refusal` (`lib/paths.sh`), `main` (`uninstall.sh`) | Reads `PWD`, `LIGHTXDM_TRUSTED_ROOT`; writes `HOME_LINK_REAL`, `HOME_LINK_ISSUE` |
| `is_past_lightxdm_template` | `preserve_dotfile`, `dotfile_match_state` and `dotfile_update_needs_preservation` (`lib/dotfiles.sh`), `shell_file_has_trigger` (`lib/status.sh`), `past_lightxdm_template_status` (`lib/uninstall-home.sh`) | Reads `SCRIPT_DIR` |
| `is_lightxdm_polkit_rule` | `machine_login_is_fresh` (`lib/owner.sh`), `polkit_rule_match_status` (`uninstall.sh`, called by `shared_login_state_present` and `plan_polkit_rollback`) | Reads `LIGHTXDM_OLD_POLKIT_HASHES` to identify regular, readable, non-symlink rules (returns `0` match, `1` non-match, `2` hashing failure) |
| `check_state_file_parents` | `ensure_safe_state_dir` (`lib/pam.sh`), `check_install_pam_state_target` (`lib/login-mode.sh`), `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`) | None (calls `log`) |
| `root_controls_owner_path` | `inspect_machine_owner`, `lock_machine_owner` | None |
| `inspect_machine_owner` | `lock_machine_owner`, `require_machine_owner` (`lib/common.sh`), `plan_install_owner` and `set_machine_owner` (`lib/owner.sh`), `status_reproduce_args` and `inspect_machine_owner_status` (`lib/status.sh`), `main` (`uninstall.sh`) | Reads `MACHINE_OWNER_FILE`; writes `MACHINE_OWNER_UID`, `OWNER_NOTE`; calls `root_controls_owner_path`, `script_cmd` |
| `login_actor_uid` | `plan_install_owner` (`lib/owner.sh`), `status_reproduce_args` and `inspect_machine_owner_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `main` (`uninstall.sh`), `change_autologin` (`enable-autologin.sh`) | Reads `EUID`, `SUDO_UID`, `SUDO_USER` |
| `lock_machine_owner` | `require_machine_owner` (`lib/common.sh`), `plan_install_owner`, `claim_install_owner` and `set_machine_owner` (`lib/owner.sh`), `main` (`uninstall.sh`) | Reads `MACHINE_OWNER_FILE`; writes caller-local `owner_lock_fd`; calls `root_controls_owner_path`, `inspect_machine_owner`, `log` |
| `machine_owner_matches` | `require_machine_owner` (`lib/common.sh`), `plan_install_owner` and `claim_install_owner` (`lib/owner.sh`), `status_reproduce_args` and `inspect_machine_owner_status` (`lib/status.sh`), `main` (`uninstall.sh`) | Reads `MACHINE_OWNER_UID` |
| `require_machine_owner` | `change_autologin` (`enable-autologin.sh`) | Reads `OWNER_NOTE`; calls `inspect_machine_owner`, `machine_owner_matches`, `lock_machine_owner`, `log` |
| `tty1_getty_ready` | `check_tty1_getty`, `diag_tty1_getty` (`lib/doctor.sh`), `run_preflight_checks` (`lib/preflight.sh`, home-only installs), `fix_inspect_systemd_state` and `fix_apply_system` (`lib/repair.sh`) | Writes caller variables named in `$1` and `$2` (`printf -v`) |
| `check_tty1_getty` | `preview_install` and `install_main` (`install.sh`), `fix_apply_system` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`), `change_autologin` (`enable-autologin.sh`) | None (calls `tty1_getty_ready`, `log`) |
| `is_legacy_autologin_override` | `machine_login_is_fresh` (`lib/owner.sh`), `configure_pam` (`lib/pam.sh`), `run_login_mode` and `configure_password_login` (`lib/login-mode.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `shared_login_state_present` (`uninstall.sh`), `show_status`, `disable_autologin` and `publish_autologin` (`enable-autologin.sh`) | None |
| `dropin_enables_autologin` | `configure_pam` (`lib/pam.sh`), `show_status` and `disable_autologin` (`enable-autologin.sh`) | Reads `AUTOLOGIN_EXEC_RE` (also read directly by `verify_tty1_login` and `show_status` in `enable-autologin.sh`) |
| `autologin_account_problem` | `check_autologin_account` (`lib/login-mode.sh`), `show_status` and `change_autologin` (`enable-autologin.sh`) | Writes caller variables named in `$2` and optional `$3` (`printf -v`) |
| `json_escape` | `json_str` | None |
| `json_str` | `json_str_or_null`, `json_string_array`, `print_json_string_array` (`install.sh`), `check_keyring_unlocked` and `run_verify_session` (`lib/verify-session.sh`), `status_print_json` and `status_collect_boot` (`lib/status.sh`), `print_diag_checks_json` and `run_doctor` (`lib/doctor.sh`), `list_desktop_sessions` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `append_dry_dotfile_json`, `append_dry_shell_hook_json` and `append_dry_state_file_json` (`uninstall.sh`), `preview_uninstall` (`lib/uninstall-preview.sh`), `show_status` (`enable-autologin.sh`) | None (calls `json_escape`) |
| `json_str_or_null` | `check_keyring_unlocked` and `run_verify_session` (`lib/verify-session.sh`), `status_print_json` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `list_desktop_sessions` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `append_dry_dotfile_json` (`uninstall.sh`), `preview_uninstall` (`lib/uninstall-preview.sh`), `show_status` (`enable-autologin.sh`) | None (calls `json_str`) |
| `json_string_array` | `print_json_string_array`, `print_json_string_array` override (`install.sh`), `status_print_json` (`lib/status.sh`) | None (calls `json_str`) |
| `print_json_string_array` | `preview_uninstall` (`lib/uninstall-preview.sh`), `show_status` (`enable-autologin.sh`) (`install.sh` overrides it with a keyed property printer) | None (calls `json_string_array`) |
| `script_cmd` | `inspect_machine_owner`, `preview_pam_only`, `print_install_summary`, `apply_install`, `run_install_mode`, `install_main` and `take_pacnew_exit` (`install.sh`), `run_verify_session` (`lib/verify-session.sh`), `set_machine_owner` (`lib/owner.sh`), `update_dotfile` (`lib/dotfiles.sh`), `configure_pam`, `check_active_autologin_dropin` and `configure_gnome_session_type` (`lib/pam.sh`), `record_and_disable_unit` (`lib/display-managers.sh`), `saved_install_de` and `saved_install_args` (`lib/choices.sh`), `inspect_gnome_pam_status` and `status_print_prose` (`lib/status.sh`), `run_session_log`, `doctor_check_boot` and `run_doctor` (`lib/doctor.sh`), `validate_repair_target_de`, `run_recover`, `run_resume_autostart` and `fix_inspect_home_paths` (`lib/repair.sh`), `list_desktop_sessions` and `init_xinitrc_template` (`lib/sessions.sh`), `check_xauthority` (`lib/checks.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `_login_mode_print_keyring_only_preview` and `run_login_mode` (`lib/login-mode.sh`), `main` (`uninstall.sh`), `show_status` (`enable-autologin.sh`) | Reads `SCRIPT_DIR` |
| `doc_path` | `run_verify_session` and `_verify_session_check_gpg` (`lib/verify-session.sh`), `print_install_summary` and `apply_install` (`install.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `light_locker_note` (`lib/checks.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | Reads `SCRIPT_DIR` |
| `check_root` | `claim_install_owner` (`lib/owner.sh`), `run_install_mode` and `install_main` (`install.sh`), `run_fix` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`) | Reads `EUID`; calls `log` |
| `pam_rules_awk` | `pam_has_keyring_rule`, `pam_auth_stack_problem`, `gnome_pam_precedes_registration` (`lib/status.sh`) | None |
| `pam_has_keyring_rule` | `saved_install_args` (`lib/choices.sh`), `pam_lines_to_add`, `configure_pam` and `keyring_unlock_removed` (`lib/pam.sh`), `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` (`lib/login-mode.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `warn_remaining_keyring_pam` (`lib/uninstall-pam.sh`), `inspect_login_keyring` (`enable-autologin.sh`) | None (calls `pam_rules_awk`) |
| `pam_auth_stack_problem` | `install_main` (`install.sh`), `check_login_pam_auth` and `login_pacnew_takeover_check` (`lib/pam.sh`), `validate_missing_login_pam_backup` (`lib/uninstall-pam.sh`) | None (calls `pam_rules_awk`) |
| `pacnew_rollback_copy_state` | `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `preview_uninstall` (`lib/uninstall-preview.sh`) | Reads `LOGIN_FILE`; prints `absent`, `regular`, `symlink`, `not-regular` or `unknown-needs-root` for `${LOGIN_FILE}.lightxdm-pre-pacnew` without sudo |
| `pacnew_rollback_prev_copies` | `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `preview_uninstall` (`lib/uninstall-preview.sh`) | Reads `LOGIN_FILE`; prints each `.lightxdm-pre-pacnew-prev.*` path beside it, one per line, and returns `0` when there is none |
| `publish_login_pam_file` | `install_main` and `take_pacnew_restore` (`install.sh`), `write_keyring_pam_lines` and `configure_gnome_session_type` (`lib/pam.sh`), `restore_login_pam_backup` and `restore_login_pam` (`lib/uninstall-pam.sh`) | Reads `LOGIN_FILE` |
| `valid_dm_unit` | `recorded_dm_units`, `first_invalid_dm_record_unit` and `record_and_disable_unit` (`lib/display-managers.sh`), `load_dm_state_records` (`lib/uninstall-display-managers.sh`) | None |

### `lib/status.sh` (extracted: installer status inspection)

- **Source point:** `install.sh`, where `inspect_dotfile_status`..`show_install_status` stood —
  after `print_json_string_array` (installer override kept in `install.sh`) and `_DIAG_CHECKS=()`,
  and before `detect_enabled_dms` (since moved to `lib/display-managers.sh`).
- **Entry-script settings & constants:** `SCRIPT_DIR`, `LOGIN_FILE`, `PAM_KEYRING_STATE`,
  `GNOME_SESSION_TYPE_DEST`, `DM_STATE_FILE`, `AUTOLOGIN_DROPIN_DIR`, `PAM_GNOME_KEYRING_AUTH`,
  `PAM_GNOME_KEYRING_SESSION`, `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `SHELL_HOOK_BEGIN`,
  `SHELL_HOOK_END`, `GPG_CONF_BEGIN`, `GPG_CONF_END`; env overrides `HOME`, `ZDOTDIR`,
  `XDG_CONFIG_HOME`, `GNUPGHOME`, `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN` (plus `KERNEL_CMDLINE_FILE`
  via `kernel_autostart_skipped` in `lib/dotfiles.sh`).
- **Preview outputs & privileges:** Read-only and never runs `sudo`. `show_install_status`
  delegates prose output to `status_print_prose` and `--json` output to `status_print_json` (via
  `json_str`/`json_str_or_null` in `lib/common.sh`), reports any
  readable `install-pending` marker (via `read_install_pending` in `lib/choices.sh`) as an
  `Unfinished install:` line in prose and `install_choices.pending` (`null` or
  `{"de", "update", "started"}`) in JSON, probes autologin by running
  `enable-autologin.sh --status` with `OVERRIDE_DIR` and `LOGIN_FILE`, and computes
  `reproduce_args` via `status_reproduce_args` by calling `saved_install_args 1` in a subshell with
  `UPDATE_RESTORE_PAM="$pacnew_replaced"` (and `shared_login=0` when `inspect_machine_owner` /
  `machine_owner_matches` does not match `login_actor_uid`).
- **Package & lint:** `/usr/share/lightxdm/lib/status.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `inspect_dotfile_status` | `dotfile_status_line`, `status_print_json`, `doctor_check_dotfiles` (`lib/doctor.sh`) | Writes caller-local `DOTFILE_STATUS_STATE`, `DOTFILE_STATUS_SYMLINK_TARGET`, `DOTFILE_STATUS_PENDING_UPDATE`, `DOTFILE_STATUS_BACKUP` |
| `dotfile_status_line` | `status_print_prose`, `tests/cases/update-and-pam-only.sh` | Scopes `DOTFILE_STATUS_*` local |
| `gnome_pam_precedes_registration` | `inspect_gnome_pam_status` | None (uses `pam_rules_awk` from `lib/common.sh`) |
| `read_gnome_pam_session_type` | `inspect_gnome_pam_status` | Reads `GNOME_SESSION_TYPE_DEST` |
| `inspect_gnome_pam_status` | `status_collect_pam`, `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `configure_password_login` (`lib/login-mode.sh`) | Reads `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`; writes caller-local `GNOME_PAM_REQUIRED`, `GNOME_PAM_STATUS_ID`, `GNOME_PAM_STATUS_MSG` |
| `autologin_note_needs_root` | `status_print_json`, `doctor_check_boot` (`lib/doctor.sh`), `configure_password_login` (`lib/login-mode.sh`) | Reads `AUTOLOGIN_DROPIN_DIR` |
| `shell_file_has_trigger` | `shell_hook_file_state`, `shell_has_tty1_hook` (`lib/shell-hooks.sh`) | Reads `SCRIPT_DIR` |
| `shell_hook_file_state` | `inspect_shell_hook_status`, `validate_setup_shell` and `apply_shell_hook` (`lib/shell-hooks.sh`) | None |
| `inspect_shell_hook_status` | `show_install_status`, `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `run_recover` and `fix_inspect_launch_triggers` (`lib/repair.sh`), `apply_install` (`install.sh`) | Reads `HOME` (plus `ZDOTDIR`, `XDG_CONFIG_HOME` via path helpers); writes caller-local `SHELL_HOOK_STATUS_LOGIN_SHELL`, `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_PATH`, `SHELL_HOOK_STATUS_DISPLAY`, `SHELL_HOOK_STATUS_STATE`, `SHELL_HOOK_STATUS_TEXT` |
| `managed_shell_hook_is_current` | `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `run_recover` and `fix_inspect_launch_triggers` (`lib/repair.sh`), `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`), `apply_install` (`install.sh`) | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` |
| `inspect_gpg_setup_status` | `show_install_status`, `doctor_check_dotfiles` (`lib/doctor.sh`) | Reads `HOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`, `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN`; writes caller-local `GPG_SETUP_STATUS_*` (`PIN_OUTSIDE` and `PIN_OUTSIDE_OK` are read only by `doctor_check_dotfiles`, SC2034 standalone) |
| `session_wrapper_state` | `status_collect_tty1`, `doctor_check_environment` and `doctor_check_autostart` (`lib/doctor.sh`), `run_resume_autostart` (`lib/repair.sh`) | Reads `HOME` |
| `autostart_delay_state` | `status_collect_tty1` (maps `none` to its empty "unset"), `doctor_check_environment` (`lib/doctor.sh`) | Reads `HOME` |
| `crash_window_state` | `status_collect_tty1` (maps `none` to its empty "unset"), `doctor_check_environment` (`lib/doctor.sh`) | Reads `HOME` |
| `inspect_machine_owner_status` | `show_install_status`, `run_doctor` (`lib/doctor.sh`) | Writes the caller's `MACHINE_OWNER_STATUS_STATE` (`assigned`, `unassigned`, `unknown-needs-root`, `unsafe-directory`, `unsafe-record` or `invalid-record`; the last three from the `OWNER_NOTE` wording) and `MACHINE_OWNER_STATUS_CALLER` (`owner`, `secondary` or `unknown`) beside `MACHINE_OWNER_UID` and `OWNER_NOTE`; calls `inspect_machine_owner`, `machine_owner_matches` and `login_actor_uid` (`lib/common.sh`) |
| `status_reproduce_args` | `show_install_status` | Reads `HOME` and `show_install_status` locals (`real_user`, `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_STATE`, `GPG_SETUP_STATUS_STATE`, `GPG_SETUP_STATUS_SSH`, `GPG_SETUP_STATUS_BACKEND`, `choices_kind`, `de`, `session_journal`, `autostart_delay`, `crash_window_setting`, `pacnew_replaced`, `autologin_out`); writes `show_install_status`'s `reproduce_text` and `reproduce_args`; sets subshell `UPDATE_RESTORE_PAM` (carries `SC2034`) and `shared_login=0` for non-owners; calls `inspect_machine_owner`, `login_actor_uid` and `machine_owner_matches` (`lib/common.sh`) and `saved_install_args` (`lib/choices.sh`) |
| `status_print_json` | `show_install_status` | Reads `HOME`, `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `DM_STATE_FILE`, `MACHINE_OWNER_FILE` and 56 `show_install_status` locals (shell-hook, GPG, choices/pending, template, tty1, dotfiles, PAM, boot, `reproduce_args`, and the machine-owner `MACHINE_OWNER_UID`, `OWNER_NOTE`, `MACHINE_OWNER_STATUS_STATE`, `MACHINE_OWNER_STATUS_CALLER`); prints `"mode": "status"` as the first key and a last `machine_owner` object (`file`, `state`, `uid` as a number or null, `caller`, `note`); prints `pam.pre_pacnew_backup` (`path`, `state`, `kept_previous`) from `pam_rollback_state` and `pam_rollback_prev`, and `disabled_display_managers.moved_unit` from `dm_moved_unit`; scopes `DOTFILE_STATUS_*` local; calls `autologin_note_needs_root`, `inspect_dotfile_status`, and `json_str`/`json_str_or_null`/`json_string_array` (`lib/common.sh`) |
| `status_print_prose` | `show_install_status` | Reads `HOME`, `PAM_KEYRING_STATE`, `LOGIN_FILE`, `DM_STATE_FILE`, `DISPLAY_MANAGER_LINK` and 44 `show_install_status` locals (shell-hook, GPG, choices/pending, template, tty1, dotfiles, PAM, boot, `reproduce_text`, and `OWNER_NOTE`, `MACHINE_OWNER_UID`, `MACHINE_OWNER_STATUS_CALLER`); prints `OWNER_NOTE` on its own line right before "PAM keyring record:", followed for a secondary caller by "Shared login changes (PAM, display managers, TTY1 autologin) require the machine login owner (UID n)."; after the PAM .pacnew lines prints the "PAM rollback copy" line for a present or uninspectable rollback copy and one "PAM earlier rollback copy" line per earlier copy, each with its `sudo rm --` (or, for a non-regular copy, `sudo mv -T --backup=numbered`) remedy; after the display-manager lines prints "Display manager moved aside" for `dm_moved_unit` with only a `sudo rm --` remedy, never an `mv` back over display-manager.service; calls `dotfile_status_line`, `script_cmd` (`lib/common.sh`) and `move_aside_cmd` (`lib/paths.sh`) |
| `status_collect_dotfiles` | `show_install_status` | Reads `HOME`, `SCRIPT_DIR` and `show_install_status` locals (`de`, `session_dotfile`, `session_source`); writes `show_install_status`'s `dotfile_targets` and `dotfile_sources`; calls `gpg_helper_file` and `gpg_autostart_file` (`lib/dotfiles.sh`) |
| `status_collect_template` | `show_install_status` | Reads `HOME` and `show_install_status`'s `de`; writes `show_install_status`'s `template`, `template_source`, `template_text`, `session_dotfile` and `session_source`; calls `xinitrc_template` (`lib/sessions.sh`); ends with `return 0` |
| `status_collect_boot` | `show_install_status` | Reads `DM_STATE_FILE`, `SCRIPT_DIR`, `AUTOLOGIN_DROPIN_DIR` and `LOGIN_FILE`; writes `show_install_status`'s `getty_state`, `dm_mode`, `dm_units`, `dm_unit_states`, `dm_list`, `dm_invalid_unit`, `dm_invalid_note`, `dm_invalid_json`, `dm_moved_unit` (`$DISPLAY_MANAGER_LINK.lightxdm-moved` when it is a non-empty regular file) and `autologin_out`; reads `DISPLAY_MANAGER_LINK`; calls `first_invalid_dm_record_unit` and `recorded_dm_units` (`lib/display-managers.sh`), `json_str` (`lib/common.sh`), `pam_path_needs_sudo` (`lib/pam.sh`) and `enable-autologin.sh --status` |
| `status_collect_tty1` | `show_install_status` | Reads `HOME` and `PATH_ISSUE_AT`; writes `show_install_status`'s `launcher_type`, `launcher_path`, `launcher`, `autostart_paused`, `session_journal`, `return_to_shell`, `session_wrapper`, `config_skipped_at`, `autostart_delay_file`, `autostart_delay`, `crash_window_file`, `crash_window_setting`, `crash_window`, `recent_count_30s`, `recent_count` and `kernel_skip`; calls `session_wrapper_state`, `autostart_delay_state` and `crash_window_state`, `session_command_exists` (`lib/sessions.sh`), `home_target_parent_is_safe` (`lib/paths.sh`), `crash_window_seconds`, `recent_launch_attempts_count` and `kernel_autostart_skipped` (`lib/dotfiles.sh`) |
| `status_collect_choices` | `show_install_status` | Reads `HOME` and `PATH_ISSUE_AT`; writes `show_install_status`'s `choices_file`, `de`, `no_packages`, `choices_kind`, `choices_state`, `pending_file`, `pending_present`, `pending_de`, `pending_update`, `pending_started` and `pending_started_text`; scopes `SAVED_CHOICES_*` and `INSTALL_PENDING_*` local (`SC2034`); calls `install_choices_file`, `read_install_choices`, `install_pending_file` and `read_install_pending` (`lib/choices.sh`), and `state_path_is_safe` and `check_dotfile_dir_writable` (`lib/paths.sh`) |
| `status_collect_pam` | `show_install_status` | Reads `PAM_KEYRING_STATE`, `LOGIN_FILE`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*` and `show_install_status` locals (`real_user`, `de`); writes `show_install_status`'s `pam_record_kind`, `pam_record_raw`, `pam_record_state`, `keyring_status_id`, `keyring_status`, `gnome_status_id`, `gnome_status`, `pacnew_waiting`, `pacnew_replaced`, `pam_rollback_state` and `pam_rollback_prev`; scopes `LOGIN_PATH_*` and `GNOME_PAM_*` local; calls `inspect_gnome_pam_status`, `pam_has_keyring_rule`, `pacnew_rollback_copy_state` and `pacnew_rollback_prev_copies` (`lib/common.sh`), `login_file_replaced_by_package` and `login_pacnew_logged` (`lib/choices.sh`), and `inspect_login_pam_path`, `pam_lines_to_add`, `pam_path_needs_sudo`, `read_pam_file` and `read_pam_state_file` (`lib/pam.sh`) |
| `show_install_status` | `run_install_mode` (`install.sh`, `--status [--json]` via `mode_cmd`), `install_main` (`install.sh`, indirect via `mode_cmd`) | Reads `SCRIPT_DIR`, `HOME`; scopes `SHELL_HOOK_STATUS_*`, `GPG_SETUP_STATUS_*` local; declares the shared outputs the helpers write; calls `desktop_user` (`lib/owner.sh`), `inspect_shell_hook_status`, `inspect_gpg_setup_status`, `status_collect_choices`, `status_collect_template`, `status_collect_tty1`, `status_collect_dotfiles`, `status_collect_pam`, `status_collect_boot`, `status_reproduce_args`, `inspect_machine_owner_status` (with `MACHINE_OWNER_UID`, `OWNER_NOTE` and `MACHINE_OWNER_STATUS_*` local), `status_print_json` and `status_print_prose` |

#### `show_install_status` split (complete)

Status: `status_reproduce_args` (`lib/status.sh`, called in `show_install_status`),
`status_print_json` (`lib/status.sh`, called in `show_install_status`), `status_print_prose`
(`lib/status.sh`, called in `show_install_status`), `status_collect_dotfiles`
(`lib/status.sh`, called in `show_install_status`), `status_collect_template`
(`lib/status.sh`, called in `show_install_status`), `status_collect_boot`
(`lib/status.sh`, called in `show_install_status`), `status_collect_tty1`
(`lib/status.sh`, called in `show_install_status`), `status_collect_choices`
(`lib/status.sh`, called in `show_install_status`) and `status_collect_pam`
(`lib/status.sh`, called in `show_install_status`) are extracted (Moves 1–9), so all nine helpers
are in place and the split is complete. Line counts below are from `lib/status.sh` after
Move 9 (where `inspect_dotfile_status`..`crash_window_state` come first, followed by
`status_reproduce_args`, `status_print_json`, `status_print_prose`, `status_collect_dotfiles`,
`status_collect_template`, `status_collect_boot`, `status_collect_tty1`, `status_collect_choices`,
`status_collect_pam`, and the 59-line `show_install_status`).

Splits `show_install_status` into nine named helper functions kept in `lib/status.sh` —
the extracted `status_reproduce_args` (the Reproduce builder), `status_print_json` (the JSON
printer) and `status_print_prose` (the prose printer), and six inline collectors (the extracted `status_collect_choices`,
the extracted `status_collect_template`, the extracted `status_collect_tty1`, the extracted `status_collect_dotfiles`, the extracted `status_collect_pam`,
and the extracted `status_collect_boot`, joining the two already-extracted prelude inspectors
`inspect_shell_hook_status` and `inspect_gpg_setup_status` for eight collector groups in total) —
defined right before `show_install_status` (after `crash_window_state`).
`show_install_status` keeps its prelude (17 lines covering `LC_ALL=C`, `json_mode`,
`real_user`, and the already-extracted `inspect_shell_hook_status` and `inspect_gpg_setup_status`
calls), the hoisted shared `local` declarations, the six bare collector calls plus
`status_reproduce_args` in their existing order, and the `json_mode` dispatch to
`status_print_json` / `status_print_prose`, shrinking `show_install_status` to 59
lines.

- **Why kept in `lib/status.sh`:** Follows the same dynamic-scope pattern as
  [`run_doctor` check groups (complete)](#run_doctor-check-groups-complete) and the named
  `install_main` phases in [Wave 6 (complete)](#wave-6-complete). Every collector populates shared
  locals declared in `show_install_status`, and `status_reproduce_args`, `status_print_json`, and
  `status_print_prose` read those locals without re-running probes or changing output. Keeping all
  nine functions inside `lib/status.sh` lets both standalone `shellcheck lib/status.sh` and
  `shellcheck -x -a install.sh` see every declaration, write, and read in one file with zero new
  suppressions, instead of dozens of standalone `SC2154`/`SC2034` directives in a second module. It
  also avoids adding a `lib/` file, a `lint.sh` `scripts=()` entry, or fixture updates
  (`lib/status.sh` holds zero `$EUID` comparisons and never runs `sudo`).
- **Why eight collector groups (two already extracted + six inline):** `show_install_status`
  collects eight status areas before building `reproduce_args` and printing:
  1. Shell hook (already extracted as `inspect_shell_hook_status` — stays in prelude).
  2. GPG agent setup (already extracted as `inspect_gpg_setup_status` — stays in prelude).
  3. Install choices & unfinished-install pending marker (61 lines ->
     `status_collect_choices`; folds the 17-line `install-pending` block into
     `status_collect_choices` alongside `install-choices` rather than adding a tenth
     `status_collect_pending` helper because `"pending"` is a field inside the `"install_choices"`
     JSON object in `status_print_json`, both sub-blocks read user state files via `lib/choices.sh`
     (`install_choices_file`/`read_install_choices` and
     `install_pending_file`/`read_install_pending`) with zero shared-local inputs, and keeping them
     together mirrors `status_collect_tty1`, `status_collect_pam`, and `status_collect_boot` while
     avoiding a tiny 17-line collector).
  4. Session template (25 lines -> `status_collect_template`).
  5. TTY1 launcher, config markers & launch attempts (48 lines -> `status_collect_tty1`;
     combines launcher, `~/.config/lightxdm/` markers/wrapper/delay/crash-window,
     and crash-window/recent launch attempts & kernel command-line skip,
     matching the `"tty1"` JSON object in `status_print_json`).
  6. Dotfile targets & sources (22 lines -> `status_collect_dotfiles`).
  7. PAM keyring, GNOME session type & `.pacnew` (75 lines -> `status_collect_pam`;
     combines keyring record, login PAM keyring & GNOME session type, and
     `.pacnew`, keeping `login_content` private and keeping the
     `.pacnew` dependency on `pam_record_kind` and `keyring_status_id` inside one collector,
     matching the `"pam"` JSON object in `status_print_json`).
  8. Boot: `getty@tty1.service`, disabled display managers & autologin (38 lines ->
     `status_collect_boot`; combines the 3-line `getty@tty1.service` probe, the 31-line
     disabled display-manager probe, and the 2-line `enable-autologin.sh --status` probe,
     mirroring `doctor_check_boot` in `lib/doctor.sh` rather than splitting out two
     2–3 line wrapper functions).
- **Per move (`check_module_docs`, `set -e` & byte-identity):** Define the extracted helper
  immediately before `show_install_status` (moving the block unchanged except for dropping `local`
  on shared outputs hoisted into `show_install_status`), hoist those shared outputs into
  `show_install_status` with their exact current initializers (so collectors that keep default
  values on fall-through branches, arrays like `dotfile_targets`/`dotfile_sources`, and constants
  like `autostart_delay_file`/`crash_window_file` keep identical state), and call the helper bare in
  `show_install_status`.
  - **`set -e` audit:** None of the collectors, `status_reproduce_args`, or `status_print_prose`
    uses early `return` or `exit`. Five of the six inline collectors, `status_reproduce_args`, and
    `status_print_prose` end on a `0`-status `if`/assignment/`||` guard. One trap requires an
    explicit `return 0`: in `status_collect_template`, the line
    (`[[ -f "$template" ]] && session_source="$template"`) is the last command inside the
    `if template="$(xinitrc_template "$de" 2>/dev/null)"` branch, so when `$template`
    is missing (`template_source="missing"`), that line exits `1`; Move 5 (extracted) ends
    `status_collect_template` with explicit `return 0` (matching the final `return 0` in
    `doctor_check_boot` (`lib/doctor.sh`)) so a bare call does not abort under `set -e`. In Move 2 (extracted), the
    `if [[ $json_mode -eq 1 ]]; then ... return 0; fi` wrapper stays in
    `show_install_status`, calling `status_print_json` (ending on
    `printf '}\n'`). In Move 3 (extracted), `status_print_prose` (ending on
    `if`/`else`/`fi`) is called bare.
  - **`check_module_docs` (`tests/check_repo_integrity.py`):** Every move must add a row for the
    new function to the `lib/status.sh` table above (caller: `show_install_status`) and update the
    Callers column in `lib/status.sh` and every other `lib/*.sh` table whose helper moves out of
    `show_install_status`.
  - **Byte-identity acceptance:** Every move is a pure structural refactor. Before and after each
    move, stdout, stderr, and exit code (`0`) on every existing `--status` and `--status --json`
    fixture must be byte-identical.
- **Expected lint suppressions:** **Zero new** standalone or `-x -a` suppressions while all nine
  functions stay in `lib/status.sh`. All five existing inline directives move intact with their lines (1 already moved with
  `status_reproduce_args` and 2 with `status_collect_choices`, 2 remaining in `show_install_status`):
  - `show_install_status` prelude (stays): 2 (`SC2034` on `GPG_SETUP_STATUS_*`
    doctor-only fields).
  - `status_collect_choices` (extracted): 2 (`SC2034` on `SAVED_CHOICES_*` and on
    `INSTALL_PENDING_*`).
  - `status_reproduce_args` (extracted): 1 (`SC2034` in `status_reproduce_args` on subshell `UPDATE_RESTORE_PAM="$pacnew_replaced"`).
  - `status_print_json` (extracted), `status_print_prose` (extracted), `status_collect_dotfiles` (extracted),
    `status_collect_template` (extracted), `status_collect_boot` (extracted), `status_collect_tty1` (extracted), `status_collect_pam` (extracted):
    0 existing directives.
- **Move order:** `status_reproduce_args` first, then the JSON printer, then the prose printer,
  then the six inline collectors (smallest and least-coupled collectors first; PAM last):
  1. `status_reproduce_args` (**extracted**, 56-line body, originally 57 lines of pre-Move-1
     `show_install_status`, called in `show_install_status`) — self-contained Reproduce builder; reads 13
     external locals; hoists 2 locals (`reproduce_text`, `reproduce_args`) into
     `show_install_status`; 5 private scratch locals; carries `SC2034` in `status_reproduce_args`.
  2. `status_print_json` (**extracted**, 178-line body, originally lines of
     pre-Move-2 `show_install_status`, called in `show_install_status`) — read-only JSON printer; 0 hoisted locals
     (`json_mode` dispatch and `return 0` stay in `show_install_status`); reads
     49 shared locals; 24 private scratch locals; 0 directives.
  3. `status_print_prose` (**extracted**, 109-line body, originally lines of
     pre-Move-3 `show_install_status`, called in `show_install_status`) — read-only prose printer; 0 hoisted locals;
     reads 38 shared locals; 3 private scratch locals; 0 directives.
  4. `status_collect_dotfiles` (**extracted**, 20-line body, originally 22 lines of
     pre-Move-4 `show_install_status`, called in `show_install_status`) — smallest inline collector; reads 3 shared
     locals (`de`, `session_dotfile`, `session_source`); hoists 2 arrays (`dotfile_targets`,
     `dotfile_sources`) into `show_install_status`; 1 private scratch local (`gpg_entry`); 0 directives.
  5. `status_collect_template` (**extracted**, 25-line body, originally 25 lines of
     pre-Move-5 `show_install_status`, called in `show_install_status`) — reads 1 shared local (`de`); hoists 5
     scalars (`template`, `template_source`, `template_text`, `session_dotfile`, `session_source`)
     into `show_install_status`; 0 private scratch locals; 0 directives; ends with explicit `return 0` for the `session_source` trap above.
  6. `status_collect_boot` (**extracted**, 35-line body, originally 38 lines of
     pre-Move-6 `show_install_status`, called in `show_install_status`) — reads 0 shared locals; hoists 9 locals
     (`getty_state`, `dm_mode`, `dm_units`, `dm_unit_states`, `dm_list`, `dm_invalid_unit`,
     `dm_invalid_note`, `dm_invalid_json`, `autologin_out`) into `show_install_status`; 3 private scratch locals; 0 directives.
  7. `status_collect_tty1` (**extracted**, 44-line body, originally 48 lines of
     pre-Move-7 `show_install_status`, called in `show_install_status`) — reads 0 shared locals; hoists 16 scalars
     (`launcher_type`, `launcher_path`, `launcher`, `autostart_paused`, `session_journal`,
     `return_to_shell`, `session_wrapper`, `config_skipped_at`, `autostart_delay_file`,
     `autostart_delay`, `crash_window_file`, `crash_window_setting`, `crash_window`,
     `recent_count_30s`, `recent_count`, `kernel_skip`) into `show_install_status`; 1 private scratch local
     (`config_parent_rc`); 0 directives.
  8. `status_collect_choices` (**extracted**, 59-line body, originally 61 lines of
     pre-Move-8 `show_install_status`, called in `show_install_status`) — reads 0 shared locals; hoists 11 scalars
     (`choices_file`, `de`, `no_packages`, `choices_kind`, `choices_state`, `pending_file`,
     `pending_present`, `pending_de`, `pending_update`, `pending_started`, `pending_started_text`)
     into `show_install_status`; 9 private scratch locals; carries both `SC2034` directives.
  9. `status_collect_pam` (**extracted**, 72-line body, originally 75 lines of
     pre-Move-9 `show_install_status`, called in `show_install_status`) — largest and most coupled collector; reads 2
     shared locals (`real_user`, `de`); hoists 9 scalars (`pam_record_kind`, `pam_record_raw`,
     `pam_record_state`, `keyring_status_id`, `keyring_status`, `gnome_status_id`, `gnome_status`,
     `pacnew_waiting`, `pacnew_replaced`) into `show_install_status`; keeps 11 private scratch locals (including
     `login_content`, `LOGIN_PATH_*` and `GNOME_PAM_*`); 0 directives.

Twelve blank separator lines and the closing brace divide `show_install_status` into these 13
contiguous slots (`status_reproduce_args` is now its own function, called in `show_install_status`
after the hoisted `reproduce_text` and `reproduce_args`; `inspect_machine_owner_status` is called after
its four hoisted locals; `status_print_json` is now its own function,
called inside the `json_mode` wrapper; `status_print_prose` is now its own function, called last;
`status_collect_dotfiles` is now its own function, called after the hoisted `dotfile_targets` and
`dotfile_sources`; `status_collect_template` is now its own function, called after its five hoisted
scalars; `status_collect_boot` is now its own function, called after its nine hoisted locals;
`status_collect_tty1` is now its own function, called after its sixteen hoisted scalars;
`status_collect_choices` is now its own function, called after its eleven hoisted scalars;
`status_collect_pam` is now its own function, called after its nine hoisted scalars):

| Block / function | Current location | Lines | Shared locals set / role | Disposition |
| --- | --- | --- | --- | --- |
| `show_install_status` prelude | `show_install_status` | 3 | `LC_ALL`, `json_mode` | Stays |
| Collector 1: Shell hook (`inspect_shell_hook_status`) | `show_install_status` | 5 | `real_user`, `SHELL_HOOK_STATUS_{LOGIN_SHELL,KIND,PATH,DISPLAY,STATE,TEXT}` | Already extracted; call stays |
| Collector 2: GPG setup (`inspect_gpg_setup_status`) | `show_install_status` | 7 | `GPG_SETUP_STATUS_{PATH,DISPLAY,STATE,PINENTRY,PINENTRY_OK,SSH,TEXT,BACKEND}` (plus 5 doctor-only scratch fields with `SC2034`) | Already extracted; call stays in `show_install_status` |
| Collector 3: `status_collect_choices` | `status_collect_choices` (called in `show_install_status`) | 59-line body | `install-choices`: `choices_file`, `de`, `no_packages`, `choices_kind`, `choices_state`; `install-pending`: `pending_file`, `pending_present`, `pending_de`, `pending_update`, `pending_started`, `pending_started_text` (with `SC2034`); all hoisted in `show_install_status` | Move 8 (extracted) |
| Collector 4: `status_collect_template` | `status_collect_template` (called in `show_install_status`) | 25-line body | `template`, `template_source`, `template_text`, `session_dotfile`, `session_source`; all hoisted in `show_install_status` | Move 5 (extracted; explicit `return 0`) |
| Collector 5: `status_collect_tty1` | `status_collect_tty1` (called in `show_install_status`) | 44-line body | Launcher: `launcher_type`, `launcher_path`, `launcher`; `~/.config/lightxdm/` markers/wrapper/delay/crash-window: `autostart_paused`, `session_journal`, `return_to_shell`, `session_wrapper`, `config_skipped_at`, `autostart_delay_file`, `autostart_delay`, `crash_window_file`, `crash_window_setting`; crash window, attempts & kernel skip: `crash_window`, `recent_count_30s`, `recent_count`, `kernel_skip`; all hoisted in `show_install_status` | Move 7 (extracted) |
| Collector 6: `status_collect_dotfiles` | `status_collect_dotfiles` (called in `show_install_status`) | 20-line body | `dotfile_targets` (array), `dotfile_sources` (array); both hoisted in `show_install_status` | Move 4 (extracted) |
| Collector 7: `status_collect_pam` | `status_collect_pam` (called in `show_install_status`) | 72-line body | Keyring record: `pam_record_kind`, `pam_record_raw`, `pam_record_state`; login PAM & GNOME: `keyring_status_id`, `keyring_status`, `gnome_status_id`, `gnome_status`; `.pacnew`: `pacnew_waiting`, `pacnew_replaced`; all hoisted in `show_install_status` | Move 9 (extracted) |
| Collector 8: `status_collect_boot` | `status_collect_boot` (called in `show_install_status`) | 35-line body | `getty@tty1.service`: `getty_state`; disabled DMs: `dm_mode`, `dm_units` (array), `dm_unit_states` (array), `dm_list` (array), `dm_invalid_unit`, `dm_invalid_note`, `dm_invalid_json`; autologin: `autologin_out`; all hoisted in `show_install_status` | Move 6 (extracted) |
| `status_reproduce_args` | `status_reproduce_args` (called in `show_install_status`) | 56-line body | `reproduce_text`, `reproduce_args` (array; hoisted in `show_install_status`) | Move 1 (extracted) |
| Machine login owner (`inspect_machine_owner_status`) | `show_install_status` | 2 | `MACHINE_OWNER_UID`, `OWNER_NOTE`, `MACHINE_OWNER_STATUS_STATE`, `MACHINE_OWNER_STATUS_CALLER`; read by `status_print_json` and `status_print_prose` | Stays |
| `status_print_json` | `status_print_json` (called in `show_install_status`) | 194 (192-line body) | Emits `--json` stdout (`if [[ $json_mode -eq 1 ]]` and `return 0` stay in `show_install_status`) | Move 2 (extracted) |
| `status_print_prose` | `status_print_prose` (called in `show_install_status`) | 134 (132-line body) | Emits prose stdout | Move 3 (extracted) |

#### `show_install_status` dynamic-scope contract

`show_install_status`, `status_reproduce_args`, `status_print_json`, `status_print_prose`,
`status_collect_dotfiles`, `status_collect_template`, `status_collect_boot`, `status_collect_tty1`,
`status_collect_choices`, and `status_collect_pam` together hold 133 `local` declarations across 132 unique variable names (`idx` is declared twice,
once in `status_print_json` and once in `status_print_prose`). Seventy-one of
those locals form the shared dynamic-scope contract (17 in `show_install_status`'s prelude,
2 hoisted into `show_install_status` in Move 1, 2 in Move 4, 5 in Move 5, 9 in Move 6, 16 in Move 7, 11 in Move 8 and
9 in Move 9). Every shared local has a single owning collector/prelude/builder; none of the
nine extracted functions declares any of these 71 variables `local`, and each declares only its own
private scratch locals (the remaining 62 declarations).

**Printer and Reproduce read sets (grouped by the collector or builder that sets them):**

- **`status_print_json` (body in `status_print_json`) reads 53 shared locals** (plus entry-script globals `HOME`,
  `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `DM_STATE_FILE`):
  - Collector 1 (`inspect_shell_hook_status`, 5): `SHELL_HOOK_STATUS_LOGIN_SHELL`,
    `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_PATH`, `SHELL_HOOK_STATUS_DISPLAY`,
    `SHELL_HOOK_STATUS_STATE`.
  - Collector 2 (`inspect_gpg_setup_status`, 6): `GPG_SETUP_STATUS_PATH`,
    `GPG_SETUP_STATUS_DISPLAY`, `GPG_SETUP_STATUS_STATE`, `GPG_SETUP_STATUS_PINENTRY`,
    `GPG_SETUP_STATUS_PINENTRY_OK`, `GPG_SETUP_STATUS_SSH`.
  - Collector 3 (`status_collect_choices`, 8): `choices_file`, `de`, `no_packages`,
    `choices_kind`, `pending_present`, `pending_de`, `pending_update`, `pending_started`.
  - Collector 4 (`status_collect_template`, 3): `template`, `template_source`,
    `session_dotfile`.
  - Collector 5 (`status_collect_tty1`, 12): `launcher_type`, `launcher_path`,
    `autostart_paused`, `session_journal`, `return_to_shell`, `session_wrapper`,
    `config_skipped_at`, `autostart_delay`, `crash_window`, `recent_count_30s`, `recent_count`,
    `kernel_skip`.
  - Collector 6 (`status_collect_dotfiles`, 2): `dotfile_targets`, `dotfile_sources`.
  - Collector 7 (`status_collect_pam`, 6): `pam_record_kind`, `pam_record_raw`,
    `keyring_status_id`, `gnome_status_id`, `pacnew_waiting`, `pacnew_replaced`.
  - Collector 8 (`status_collect_boot`, 6): `getty_state`, `dm_mode`, `dm_units`,
    `dm_unit_states`, `dm_invalid_json`, `autologin_out`.
  - `status_reproduce_args` (1): `reproduce_args`.
  - Machine login owner (`inspect_machine_owner_status`, 4): `MACHINE_OWNER_UID`, `OWNER_NOTE`,
    `MACHINE_OWNER_STATUS_STATE`, `MACHINE_OWNER_STATUS_CALLER` (plus the global `MACHINE_OWNER_FILE`).
- **`status_print_prose` (body in `status_print_prose`) reads 41 shared locals** (plus entry-script globals `HOME`,
  `PAM_KEYRING_STATE`, `LOGIN_FILE`, `DM_STATE_FILE`, and `SCRIPT_DIR` via `script_cmd`):
  - Collector 1 (`inspect_shell_hook_status`, 1): `SHELL_HOOK_STATUS_TEXT`.
  - Collector 2 (`inspect_gpg_setup_status`, 1): `GPG_SETUP_STATUS_TEXT`.
  - Collector 3 (`status_collect_choices`, 8): `choices_file`, `de`, `choices_state`,
    `pending_file`, `pending_present`, `pending_de`, `pending_update`, `pending_started_text`.
  - Collector 4 (`status_collect_template`, 1): `template_text`.
  - Collector 5 (`status_collect_tty1`, 13): `launcher`, `autostart_paused`,
    `session_journal`, `return_to_shell`, `session_wrapper`, `config_skipped_at`,
    `autostart_delay_file`, `autostart_delay`, `crash_window_file`, `crash_window_setting`,
    `crash_window`, `recent_count`, `kernel_skip`.
  - Collector 6 (`status_collect_dotfiles`, 2): `dotfile_targets`, `dotfile_sources`.
  - Collector 7 (`status_collect_pam`, 5): `pam_record_state`, `keyring_status`,
    `gnome_status`, `pacnew_waiting`, `pacnew_replaced`.
  - Collector 8 (`status_collect_boot`, 6): `getty_state`, `dm_mode`, `dm_list`,
    `dm_invalid_unit`, `dm_invalid_note`, `autologin_out`.
  - `status_reproduce_args` (1): `reproduce_text`.
  - Machine login owner (`inspect_machine_owner_status`, 3): `OWNER_NOTE`, `MACHINE_OWNER_UID`,
    `MACHINE_OWNER_STATUS_CALLER`.
- **`status_reproduce_args` reads 13 external shared locals** (plus `HOME`,
  and sets subshell `UPDATE_RESTORE_PAM` and `shared_login=0` in `status_reproduce_args`):
  - Collector 1 (3): `real_user`, `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_STATE`.
  - Collector 2 (3): `GPG_SETUP_STATUS_STATE`, `GPG_SETUP_STATUS_SSH`,
    `GPG_SETUP_STATUS_BACKEND`.
  - Collector 3 (`status_collect_choices`, 2): `de`, `choices_kind`.
  - Collector 5 (`status_collect_tty1`, 3): `session_journal`, `autostart_delay`,
    `crash_window_setting`.
  - Collector 7 (`status_collect_pam`, 1): `pacnew_replaced`.
  - Collector 8 (`status_collect_boot`, 1): `autologin_out`.

The union of both printers' read sets is 66 locals; together with the 5 non-printer shared locals
(`LC_ALL`, `json_mode`, `real_user`, `GPG_SETUP_STATUS_BACKEND`, `session_source`), they account
for all 71 shared locals below:

| Local | Current decl | Collector / writer | Reader(s) |
| --- | --- | --- | --- |
| `LC_ALL` | `show_install_status` (`LC_ALL=C`, stays) | `show_install_status` prelude | Inherited via dynamic scope by all collectors, `status_reproduce_args`, both printers and helpers |
| `json_mode` | `show_install_status` (stays) | `show_install_status` prelude | `show_install_status` dispatch (stays outside `status_print_json`) |
| `real_user` | `show_install_status` (stays) | `show_install_status` prelude | `show_install_status` prelude, `status_collect_pam`, `status_reproduce_args` |
| `SHELL_HOOK_STATUS_LOGIN_SHELL` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_shell_hook_status`) | `status_print_json` |
| `SHELL_HOOK_STATUS_KIND` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_shell_hook_status`) | `status_reproduce_args`, `status_print_json` |
| `SHELL_HOOK_STATUS_PATH` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_shell_hook_status`) | `status_print_json` |
| `SHELL_HOOK_STATUS_DISPLAY` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_shell_hook_status`) | `status_print_json` |
| `SHELL_HOOK_STATUS_STATE` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_shell_hook_status`) | `status_reproduce_args`, `status_print_json` |
| `SHELL_HOOK_STATUS_TEXT` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_shell_hook_status`) | `status_print_prose` |
| `GPG_SETUP_STATUS_PATH` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_gpg_setup_status`) | `status_print_json` |
| `GPG_SETUP_STATUS_DISPLAY` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_gpg_setup_status`) | `status_print_json` |
| `GPG_SETUP_STATUS_STATE` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_gpg_setup_status`) | `status_reproduce_args`, `status_print_json` |
| `GPG_SETUP_STATUS_PINENTRY` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_gpg_setup_status`) | `status_print_json` |
| `GPG_SETUP_STATUS_PINENTRY_OK` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_gpg_setup_status`) | `status_print_json` |
| `GPG_SETUP_STATUS_SSH` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_gpg_setup_status`) | `status_reproduce_args`, `status_print_json` |
| `GPG_SETUP_STATUS_TEXT` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_gpg_setup_status`) | `status_print_prose` |
| `GPG_SETUP_STATUS_BACKEND` | `show_install_status` (stays) | `show_install_status` prelude (`inspect_gpg_setup_status`) | `status_reproduce_args` |
| `choices_file` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_collect_choices`, `status_print_json`, `status_print_prose` |
| `de` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_collect_choices`, `status_collect_template`, `status_collect_dotfiles`, `status_collect_pam`, `status_reproduce_args`, `status_print_json`, `status_print_prose` |
| `no_packages` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_collect_choices`, `status_print_json` |
| `choices_kind` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_reproduce_args`, `status_print_json` |
| `choices_state` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_print_prose` |
| `pending_file` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_collect_choices`, `status_print_prose` |
| `pending_present` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_print_json`, `status_print_prose` |
| `pending_de` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_print_json`, `status_print_prose` |
| `pending_update` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_print_json`, `status_print_prose` |
| `pending_started` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_collect_choices`, `status_print_json` |
| `pending_started_text` | `show_install_status` (hoisted in Move 8) | `status_collect_choices` | `status_print_prose` |
| `template` | `show_install_status` (hoisted in Move 5) | `status_collect_template` | `status_collect_template`, `status_print_json` |
| `template_source` | `show_install_status` (hoisted in Move 5) | `status_collect_template` | `status_print_json` |
| `template_text` | `show_install_status` (hoisted in Move 5) | `status_collect_template` | `status_print_prose` |
| `session_dotfile` | `show_install_status` (hoisted in Move 5) | `status_collect_template` | `status_collect_dotfiles`, `status_print_json` |
| `session_source` | `show_install_status` (hoisted in Move 5) | `status_collect_template` | `status_collect_dotfiles` |
| `launcher_type` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_json` |
| `launcher_path` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_json` |
| `launcher` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_prose` |
| `autostart_paused` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_json`, `status_print_prose` |
| `session_journal` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_reproduce_args`, `status_print_json`, `status_print_prose` |
| `return_to_shell` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_json`, `status_print_prose` |
| `session_wrapper` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_json`, `status_print_prose` |
| `config_skipped_at` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_json`, `status_print_prose` |
| `autostart_delay_file` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_prose` |
| `autostart_delay` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_collect_tty1`, `status_reproduce_args`, `status_print_json`, `status_print_prose` |
| `crash_window_file` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_prose` |
| `crash_window_setting` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_collect_tty1`, `status_reproduce_args`, `status_print_prose` |
| `crash_window` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_collect_tty1`, `status_print_json`, `status_print_prose` |
| `recent_count_30s` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_collect_tty1`, `status_print_json` |
| `recent_count` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_json`, `status_print_prose` |
| `kernel_skip` | `show_install_status` (hoisted in Move 7) | `status_collect_tty1` | `status_print_json`, `status_print_prose` |
| `dotfile_targets` (array) | `show_install_status` (hoisted in Move 4) | `status_collect_dotfiles` | `status_print_json`, `status_print_prose` |
| `dotfile_sources` (array) | `show_install_status` (hoisted in Move 4) | `status_collect_dotfiles` | `status_print_json`, `status_print_prose` |
| `pam_record_kind` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_collect_pam`, `status_print_json` |
| `pam_record_raw` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_print_json` |
| `pam_record_state` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_print_prose` |
| `keyring_status_id` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_collect_pam`, `status_print_json` |
| `keyring_status` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_print_prose` |
| `gnome_status_id` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_print_json` |
| `gnome_status` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_print_prose` |
| `pacnew_waiting` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_collect_pam`, `status_print_json`, `status_print_prose` |
| `pacnew_replaced` | `show_install_status` (hoisted in Move 9) | `status_collect_pam` | `status_reproduce_args`, `status_print_json`, `status_print_prose` |
| `getty_state` | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_collect_boot`, `status_print_json`, `status_print_prose` |
| `dm_mode` | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_print_json`, `status_print_prose` |
| `dm_units` (array) | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_collect_boot`, `status_print_json` |
| `dm_unit_states` (array) | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_print_json` |
| `dm_list` (array) | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_print_prose` |
| `dm_invalid_unit` | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_collect_boot`, `status_print_prose` |
| `dm_invalid_note` | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_print_prose` |
| `dm_invalid_json` | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_print_json` |
| `autologin_out` | `show_install_status` (hoisted in Move 6) | `status_collect_boot` | `status_reproduce_args`, `status_print_json`, `status_print_prose` |
| `reproduce_text` | `show_install_status` (hoisted in Move 1) | `show_install_status`, `status_reproduce_args` | `status_print_prose` |
| `reproduce_args` (array) | `show_install_status` (hoisted in Move 1) | `show_install_status`, `status_reproduce_args` | `status_reproduce_args`, `status_print_json` |

- **Single-block scratch locals not hoisted to `show_install_status` (62 declarations):**
  - `show_install_status` prelude (5, staying in prelude for `inspect_gpg_setup_status`):
    `GPG_SETUP_STATUS_PIN_OUTSIDE`, `GPG_SETUP_STATUS_PIN_OVERRIDDEN`,
    `GPG_SETUP_STATUS_PIN_BARE`, `GPG_SETUP_STATUS_PIN_OUTSIDE_OK`, `GPG_SETUP_STATUS_SSH_BAD`
    (with `SC2034`).
  - `status_collect_choices` (9): `choices_parent_rc`, `SAVED_CHOICES_DE`,
    `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_KEYRING`,
    `SAVED_CHOICES_NO_KEYRING` (with `SC2034`), `INSTALL_PENDING_DE`,
    `INSTALL_PENDING_UPDATE`, `INSTALL_PENDING_STARTED` (with `SC2034`).
  - `status_collect_tty1` (1): `config_parent_rc`.
  - `status_collect_dotfiles` (1): `gpg_entry`.
  - `status_collect_pam` (11): `pam_record`, `login_content` (written and read
    only inside the PAM block), `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`, `missing_gnome`,
    `missing_kwallet`, `has_gnome_line`, `has_kwallet_line`, `GNOME_PAM_STATUS_ID`,
    `GNOME_PAM_STATUS_MSG`, `GNOME_PAM_REQUIRED`.
  - `status_collect_boot` (3): `dm_state_content`, `dm_unit`, `dm_state`.
  - `status_reproduce_args` (5): `reproduce_output`, `reproduce_arg`, `reproduce_line`,
    `reproduce_no_keyring`, `status_actor_uid` (inside subshell).
  - `status_print_json` (24): `no_pkg_json`, `autostart_json`, `journal_json`,
    `return_shell_json`, `pacnew_json`, `pacnew_replaced_json`,
    `kernel_skip_json`, `wrapper_json`, `delay_json`, `auto_state`,
    `auto_user`, `auto_file`, `auto_line`, `auto_warnings`, `auto_notes`,
    `note_item`, `reproduce_idx`, `pending_update_json`,
    `pending_started_json`, `idx`, `DOTFILE_STATUS_STATE`,
    `DOTFILE_STATUS_SYMLINK_TARGET`, `DOTFILE_STATUS_PENDING_UPDATE`, `DOTFILE_STATUS_BACKUP`.
  - `status_print_prose` (3): `pending_text`, `idx`,
    `pacnew_update_cmd`.

#### `show_install_status` follow-up items

<!-- dated-record: line numbers as of the commit that wrote it -->
This is a dated record: its line numbers are as of the commit that wrote it.

Ordered; one item per move. Line numbers in the remaining `[ ]` items below are from
`lib/status.sh` after Move 3 (completed `[x]` items keep their pre-move evidence
lines); re-check them before each later move (every earlier extraction inserts a function above
`show_install_status` and shrinks `show_install_status`).

```text
- [x] Extract status_reproduce_args inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the self-contained Reproduce command builder first (57 lines, 2 hoisted locals), isolating its subshell owner check and UPDATE_RESTORE_PAM/shared_login hand-off before splitting the printers.
  - Evidence: lib/status.sh:1009-1065 (57 lines, comment :1009-1017 + body :1018-1065) reads 13 external locals (`real_user`, `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_STATE`, `GPG_SETUP_STATUS_STATE`, `GPG_SETUP_STATUS_SSH`, `GPG_SETUP_STATUS_BACKEND`, `choices_kind`, `de`, `session_journal`, `autostart_delay`, `crash_window_setting`, `pacnew_replaced`, `autologin_out`) plus `HOME` (:1061), writes `reproduce_text` (:1018, :1064) and `reproduce_args` (:1019, :1034-:1062), keeps `reproduce_output`, `reproduce_arg`, `reproduce_line`, `reproduce_no_keyring` and subshell `status_actor_uid` private, and carries `SC2034` (:1024) on `UPDATE_RESTORE_PAM="$pacnew_replaced"`; extracted to `status_reproduce_args` at lib/status.sh:717-774, called at :1072.
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Hoist `local reproduce_text=""` and `local reproduce_args=()` into `show_install_status` right before the call; move lib/status.sh:1009-1065 into `status_reproduce_args` defined before `show_install_status` (dropping `reproduce_text=""` and `local reproduce_args=()` while keeping the leading comment, scratch locals and `SC2034` at :1024 intact); call `status_reproduce_args` bare in `show_install_status`. In docs/development.md, add a `status_reproduce_args` row to the `lib/status.sh` table (caller: `show_install_status`), replace `show_install_status` with `status_reproduce_args` on `inspect_machine_owner`, `login_actor_uid` and `machine_owner_matches` (`lib/common.sh`) and `saved_install_args` (`lib/choices.sh`), and mark this item done.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status` and `--status --json` cases, pinned by tests/cases/cli.sh (:171-1172, especially :243 fresh, :335 active GNOME, :424-475 `--no-keyring --autologin`, :477-701 `.pacnew` package-replaced, :939-1050 managed shell/GPG, :1052-1150 symlink/dir `session-journal`; :3165-3883 JSON `reproduce_args` at :3234, :3322; :7648-8067 `crash_window_cli_case`), tests/cases/diagnostics.sh (:8740-8957 `status_owner_reproduce_case`, :9753-10016 `status_autostart_delay_reproduce_case`, :10023-10243 `status_session_journal_reproduce_case`), and tests/cases/login.sh (:3805-3849 GPG pinentry override Reproduce); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract status_print_json inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the 178-line read-only JSON printer next with zero hoisted locals and zero inline ShellCheck directives, removing the largest output block from `show_install_status`.
  - Evidence: lib/status.sh:1074-1254 (body :1075-1252, 178 lines; `if [[ $json_mode -eq 1 ]]` at :1074 and `return 0` at :1253 stay in `show_install_status`) reads 49 shared locals (all listed in the dynamic-scope contract above) plus `HOME`, `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST` and `DM_STATE_FILE`, and keeps all 24 JSON/autologin/pending/dotfile scratch locals (`no_pkg_json`..`DOTFILE_STATUS_BACKUP`) private; zero directives; extracted to `status_print_json` at lib/status.sh:777-956 (body :778-955), called at :1257.
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; move lib/status.sh:1075-1252 unchanged into `status_print_json` defined before `show_install_status` (keeping `if [[ $json_mode -eq 1 ]]; then status_print_json; return 0; fi` in `show_install_status`). In docs/development.md, add a `status_print_json` row to the `lib/status.sh` table (caller: `show_install_status`), add `status_print_json` alongside `show_install_status` on `json_str` (`lib/common.sh`, still called in `show_install_status` for `dm_invalid_json` until Move 6), replace `show_install_status` with `status_print_json` on `json_str_or_null` (`lib/common.sh`) and `autologin_note_needs_root` and `inspect_dotfile_status` (`lib/status.sh`), and mark this item done.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status --json` (and `--json --status`) cases, pinned by tests/cases/cli.sh (:1175-1378 `status_install_pending_case`; :3165-3883 full JSON schema, minimal/rich/symlinked/kernel-skip/invalid-DM/unreadable-root/shell-hook cases; :424-783, :939-1150; :3885-4001 runtime launch attempts; :7648-8067 `crash_window_cli_case`), tests/cases/diagnostics.sh (:6585-6999 state-path JSON, :8740-8957 owner reproduce, :9753-10016 delay reproduce, :10023-10243 journal reproduce), tests/cases/sessions.sh (:1476-1770 delay, return-to-shell, session-wrapper JSON), tests/cases/home-files.sh (:4649-4871 invalid/missing/unsearchable PAM JSON), and tests/cases/login.sh (:3687-4014 GPG setup JSON); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract status_print_prose inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the 109-line read-only prose printer with zero hoisted locals and zero directives, separating all formatting from data collection before moving any collector.
  - Evidence: lib/status.sh:1261-1369 (109 lines) reads 38 shared locals (all listed in the dynamic-scope contract above) plus `HOME`, `PAM_KEYRING_STATE`, `LOGIN_FILE` and `DM_STATE_FILE` (and `SCRIPT_DIR` via `script_cmd`), keeps `pending_text` (:1263), `idx` (:1325) and `pacnew_update_cmd` (:1334) private, and ends on a `0`-status `if`/`else`/`fi` (:1365-1369); zero directives; extracted to `status_print_prose` at lib/status.sh:959-1069 (body :960-1068), called at :1374.
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; move lib/status.sh:1261-1369 unchanged into `status_print_prose` defined before `show_install_status` and call `status_print_prose` bare at the end of `show_install_status`. In docs/development.md, add a `status_print_prose` row to the `lib/status.sh` table (caller: `show_install_status`), replace `show_install_status` with `status_print_prose` on `dotfile_status_line` (`lib/status.sh`) and `script_cmd` (`lib/common.sh`), and mark this item done.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status` prose cases, pinned by tests/cases/cli.sh (:171-1172 full prose matrix including fresh, symlinked `~/.config`, active GNOME, `.pacnew` command wording, `--no-keyring`, GNOME other-user, unreadable PAM/state, shell hooks, GPG, session-journal; :1175-1378 `status_install_pending_case`; :3453-3569 marker/kernel-skip/invalid-DM prose; :3885-4001 runtime attempts prose; :7700-8119 `crash_window_cli_case`), tests/cases/diagnostics.sh (:5762, :5786, :6069 symlinked `HOME`/`XDG_STATE_HOME`; :6532-7066 state-path & bad-`de` prose; :8740-8957, :9753-10243 Reproduce prose), tests/cases/sessions.sh (:1476-1770 delay, return-to-shell, session-wrapper prose), tests/cases/home-files.sh (:245-302 shell hooks; :4649-4871 PAM prose), tests/cases/login.sh (:3687-4014 GPG prose), and tests/cases/packages.sh (:4050-4107 DM `not-found` prose; :4739-4778 launcher `--status`); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract status_collect_dotfiles inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the smallest inline collector first (22 lines, 2 hoisted array locals, 0 directives).
  - Evidence: lib/status.sh:1227-1248 (22 lines) reads `de`, `session_dotfile`, `session_source`, `HOME` and `SCRIPT_DIR`, builds `dotfile_targets` (:1227..:1246) and `dotfile_sources` (:1228..:1247) read by `status_print_json` and `status_print_prose`, keeps `gpg_entry` (:1244) private, and ends on a `0`-status `if`/`fi` (:1245-1248); zero directives.
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local dotfile_targets=("$HOME/.bash_profile")` and `local dotfile_sources=("$SCRIPT_DIR/dotfiles/.bash_profile")` into `show_install_status` (or declare empty arrays in `show_install_status` and initialize them at the top of `status_collect_dotfiles`); move lib/status.sh:1227-1248 into `status_collect_dotfiles` defined before `show_install_status` (keeping `gpg_entry` local); call `status_collect_dotfiles` bare in `show_install_status`. In docs/development.md, add a `status_collect_dotfiles` row to the `lib/status.sh` table (caller: `show_install_status`), replace `show_install_status` with `status_collect_dotfiles` on `gpg_autostart_file` and `gpg_helper_file` (`lib/dotfiles.sh`), and mark this item done.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status` and `--status --json` cases, pinned by the `Dotfiles:` / `"dotfiles"` assertions in tests/cases/cli.sh (:171-1172, :3165-3883, including both known `de` and no-`de` Wayland/X11 fallback plus GPG autostart entry) and tests/cases/packages.sh (:3462-3498, :4739-4778); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract status_collect_template inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the 25-line session-template collector (1 input `de`, 5 hoisted outputs, 0 directives) while explicitly guarding its :1170 `&&` tail under `set -e`.
  - Evidence: lib/status.sh:1152-1176 (25 lines) reads `de` and `HOME`, writes `template`, `template_source`, `template_text`, `session_dotfile` and `session_source` (:1152-1174), and ends its resolved-template branch on `[[ -f "$template" ]] && session_source="$template"` (:1170), which exits 1 when `$template` is missing (`template_source="missing"`); zero scratch locals and zero directives.
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local template="" template_source="" template_text="" session_dotfile="" session_source=""` into `show_install_status`; move lib/status.sh:1152-1176 (minus the hoisted `local` line) into `status_collect_template` defined before `show_install_status` and end `status_collect_template` with explicit `return 0` so a missing template at :1170 never aborts under `set -e`; call `status_collect_template` bare in `show_install_status`. In docs/development.md, add a `status_collect_template` row to the `lib/status.sh` table (caller: `show_install_status`), replace `show_install_status` with `status_collect_template` on `xinitrc_template` (`lib/sessions.sh`), and mark this item done.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status` and `--status --json` cases (user, bundled, missing, error and no-`de` templates), pinned by tests/cases/cli.sh (:171-1172, :3165-3883) and tests/cases/diagnostics.sh (:7023-7066 invalid saved `de=` omits `Session template:`); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract status_collect_boot inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the 38-line boot/systemd/display-manager/autologin collector (0 shared local inputs, 9 hoisted outputs, 0 directives), mirroring `doctor_check_boot`.
  - Evidence: lib/status.sh:1326-1363 (38 lines: `getty@tty1.service` :1326-1328, disabled display managers :1330-1360, autologin probe :1362-1363) reads `DM_STATE_FILE`, `AUTOLOGIN_DROPIN_DIR`, `LOGIN_FILE` and `SCRIPT_DIR`, writes `getty_state`, `dm_mode`, `dm_units`, `dm_unit_states`, `dm_list`, `dm_invalid_unit`, `dm_invalid_note`, `dm_invalid_json` and `autologin_out`, and keeps `dm_state_content`, `dm_unit` and `dm_state` private; zero directives.
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local getty_state=""`, `local dm_mode="none" dm_units=() dm_unit_states=() dm_list=()`, `local dm_invalid_unit="" dm_invalid_note="" dm_invalid_json="null"` and `local autologin_out=""` into `show_install_status`; move lib/status.sh:1326-1363 into `status_collect_boot` defined before `show_install_status` (keeping `dm_state_content`, `dm_unit` and `dm_state` local); call `status_collect_boot` bare in `show_install_status`. In docs/development.md, add a `status_collect_boot` row to the `lib/status.sh` table (caller: `show_install_status`), add `status_collect_boot` alongside `show_install_status` on `pam_path_needs_sudo` (`lib/pam.sh`, still called in `show_install_status` for `PAM_KEYRING_STATE` until Move 9), replace `show_install_status` with `status_collect_boot` on `json_str` (`lib/common.sh`) and `first_invalid_dm_record_unit` and `recorded_dm_units` (`lib/display-managers.sh`), and mark this item done.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status` and `--status --json` cases covering `getty@tty1.service` (enabled, masked, unknown), disabled display managers (none, recorded, re-enabled, symlink-ignored, unreadable, invalid record line) and autologin (enabled, disabled, warnings, unreadable drop-in/dir), pinned by tests/cases/cli.sh (:171-1172, :3165-3883, especially :3513-3569 invalid DM record and :3570-3711 unreadable root drop-ins) and tests/cases/packages.sh (:4050-4107 `not-found` DM unit); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract status_collect_tty1 inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the 48-line TTY1 launcher, `~/.config/lightxdm/` markers/wrapper/delay/crash-window and launch-attempts/kernel-skip collector (0 shared local inputs, 16 hoisted outputs, 0 directives), matching the `"tty1"` JSON object.
  - Evidence: lib/status.sh:1178-1225 (48 lines: launcher :1178-1187, markers/wrapper/delay/crash-window :1189-1214, crash-window/recent attempts & kernel skip :1216-1225) reads `HOME` and `PATH_ISSUE_AT`, writes `launcher_type`, `launcher_path`, `launcher`, `autostart_paused`, `session_journal`, `return_to_shell`, `session_wrapper`, `config_skipped_at`, `autostart_delay_file`, `autostart_delay`, `crash_window_file`, `crash_window_setting`, `crash_window`, `recent_count_30s`, `recent_count` and `kernel_skip`, and keeps `config_parent_rc` (:1191) private; zero directives.
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local launcher_type="none" launcher_path="" launcher="none (~/.wayland-session not executable and startx not on PATH)"`, `local autostart_paused=0 session_journal=0 return_to_shell=0 session_wrapper=none config_skipped_at=""`, `local autostart_delay_file="$HOME/.config/lightxdm/autostart-delay" autostart_delay=""`, `local crash_window_file="$HOME/.config/lightxdm/crash-window" crash_window_setting=""` and `local crash_window=30 recent_count_30s=0 recent_count=0 kernel_skip=0` into `show_install_status`; move lib/status.sh:1178-1225 into `status_collect_tty1` defined before `show_install_status` (keeping `local config_parent_rc=0`); call `status_collect_tty1` bare in `show_install_status`. In docs/development.md, add a `status_collect_tty1` row to the `lib/status.sh` table (caller: `show_install_status`), replace `show_install_status` with `status_collect_tty1` on `autostart_delay_state`, `crash_window_state` and `session_wrapper_state` (`lib/status.sh`), `home_target_parent_is_safe` (`lib/paths.sh`), `crash_window_seconds`, `kernel_autostart_skipped` and `recent_launch_attempts_count` (`lib/dotfiles.sh`) and `session_command_exists` (`lib/sessions.sh`), and mark this item done.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status` and `--status --json` cases covering Wayland/X11/none launchers, symlinked/non-dir `~/.config` and `~/.config/lightxdm`, `no-autostart`, `session-journal`, `return-to-shell`, `session-wrapper`, `autostart-delay`, `crash-window`, `lightxdm.autostart=0` and runtime launch attempts, pinned by tests/cases/cli.sh (:171-1172, :3165-4001, especially :247-275, :1052-1150, :3375-3512, :3885-4001; :7648-8067 `crash_window_cli_case`), tests/cases/sessions.sh (:1476-1770), and tests/cases/diagnostics.sh (:9753-10243); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract status_collect_choices inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the 61-line install-choices and unfinished-install pending collector (0 shared local inputs, 11 hoisted outputs, 2 existing `SC2034` directives), matching the `"install_choices"` JSON object.
  - Evidence: lib/status.sh:1090-1150 (61 lines: `install-choices` :1090-1132, `install-pending` :1134-1150) reads `HOME` and `PATH_ISSUE_AT`, writes `choices_file`, `de`, `no_packages`, `choices_kind`, `choices_state`, `pending_file`, `pending_present`, `pending_de`, `pending_update`, `pending_started` and `pending_started_text`, keeps `choices_parent_rc` (:1091), `SAVED_CHOICES_*` (:1093) and `INSTALL_PENDING_*` (:1136) private, and carries `SC2034` at :1092 (on `SAVED_CHOICES_*`) and :1135 (on `INSTALL_PENDING_*`).
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local choices_file="" de="" no_packages="" choices_kind="not-recorded" choices_state="not recorded"` and `local pending_file="" pending_present=0 pending_de="" pending_update="" pending_started="" pending_started_text=""` into `show_install_status`; move lib/status.sh:1090-1150 into `status_collect_choices` defined before `show_install_status` (dropping the two hoisted lines while keeping `choices_parent_rc`, `SAVED_CHOICES_*`, `INSTALL_PENDING_*` and `SC2034` at :1092 and :1135); call `status_collect_choices` bare in `show_install_status`. In docs/development.md, add a `status_collect_choices` row to the `lib/status.sh` table (caller: `show_install_status`), replace `show_install_status` with `status_collect_choices` on `install_choices_file`, `install_pending_file`, `read_install_choices` and `read_install_pending` (`lib/choices.sh`) and `check_dotfile_dir_writable` and `state_path_is_safe` (`lib/paths.sh`), and mark this item done.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status` and `--status --json` cases covering readable, `--no-packages`, missing-desktop, symlinked, non-directory, unsearchable, unreadable and unwritable `install-choices` paths plus readable, `--update`, timestamped, corrupt and symlinked `install-pending` markers, pinned by tests/cases/cli.sh (:171-1172, :1175-1378 `status_install_pending_case`, :3165-3883) and tests/cases/diagnostics.sh (:5762, :5786, :6069, :6532-7066); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract status_collect_pam inside lib/status.sh
  - Mode: code
  - Rationale: Extracts the largest and most coupled collector last (75 lines covering PAM keyring state record, login PAM keyring & GNOME session-type inspection, and `.pacnew` detection), finishing the `show_install_status` split while keeping `login_content`, `LOGIN_PATH_*` and `GNOME_PAM_*` private.
  - Evidence: lib/status.sh:1250-1324 (75 lines: keyring record :1250-1269, login PAM & GNOME :1271-1314, `.pacnew` :1316-1324) reads `real_user`, `de`, `PAM_KEYRING_STATE`, `LOGIN_FILE`, `PAM_GNOME_KEYRING_*` and `PAM_KWALLET_*`, writes `pam_record_kind`, `pam_record_raw`, `pam_record_state`, `keyring_status_id`, `keyring_status`, `gnome_status_id`, `gnome_status`, `pacnew_waiting` and `pacnew_replaced`, and keeps 11 scratch locals (`pam_record`, `login_content`, `LOGIN_PATH_*`, `missing_*`, `has_*`, `GNOME_PAM_*`) private; zero directives.
  - Surfaces: lib/status.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local pam_record_kind="none" pam_record_raw="" pam_record_state="none"`, `local keyring_status_id="none" keyring_status="none"`, `local gnome_status_id="not-configured" gnome_status="not configured"` and `local pacnew_waiting=0 pacnew_replaced=0` into `show_install_status`; move lib/status.sh:1250-1324 into `status_collect_pam` defined before `show_install_status` (keeping `local pam_record="" login_content=""`, `LOGIN_PATH_*`, `missing_*`, `has_*` and `GNOME_PAM_*` local); call `status_collect_pam` bare in `show_install_status`. In docs/development.md, add a `status_collect_pam` row to the `lib/status.sh` table (caller: `show_install_status`), replace `show_install_status` with `status_collect_pam` on `inspect_gnome_pam_status` (`lib/status.sh`), `pam_has_keyring_rule` (`lib/common.sh`), `login_file_replaced_by_package` and `login_pacnew_logged` (`lib/choices.sh`) and `inspect_login_pam_path`, `pam_lines_to_add`, `pam_path_needs_sudo`, `read_pam_file` and `read_pam_state_file` (`lib/pam.sh`), update the `show_install_status` table row, and mark the `show_install_status` split complete.
  - Acceptance: Byte-identical stdout, stderr and exit code 0 across all existing `--status` and `--status --json` cases covering PAM keyring records (none, gnome, kwallet, invalid, symlink-ignored, needs-root), login PAM status (both, gnome, kwallet, partial, none, missing, invalid, needs-root), GNOME session-type states (configured, other-user, stale-non-gnome, missing/needs-root) and `.pacnew` waiting/package-replaced detection, pinned by tests/cases/cli.sh (:171-1172, especially :277-783; :3165-3883, especially :3258-3374, :3570-3711) and tests/cases/home-files.sh (:4649-4871); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
```

<!-- /dated-record -->

### `lib/doctor.sh` (extracted: installer doctor reporting and check helpers)

- **Source point:** `install.sh`, where `run_doctor` stood — after `lib/guided.sh` and
  immediately before `lib/repair.sh` (`diag_record_check`, `diag_tty1_getty` and
  `print_diag_checks_json` move here from right after `_DIAG_CHECKS=()`; all top-level sourcing
  finishes before `main "$@"` invokes `run_preflight_checks`, `run_doctor` or `run_fix`).
- **Entry-script settings & shared diagnostic array:** `_DIAG_CHECKS=()` stays declared at top level
  in `install.sh` (right after `print_json_string_array`) because both `run_preflight_checks`
  (`lib/preflight.sh`) and `run_doctor` reset `_DIAG_CHECKS=()`, append flat `(name, status, detail)`
  triples through `diag_record_check` / `diag_tty1_getty` / `diag_system_locale` /
  `diag_kernel_modules` / `diag_nvidia_drm_modeset`, and pass `"${_DIAG_CHECKS[@]}"` to
  `print_diag_checks_json`. Also reads `SCRIPT_DIR`, `DM_STATE_FILE`, `LOGIN_FILE`,
  `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`,
  `GNOME_PAM_ENV_LINE`, `AUTOLOGIN_DROPIN_DIR`, `PAM_GNOME_KEYRING_*`,
  `PAM_KWALLET_*`, and env overrides `HOME`, `SESSION_ROOT`, `ZDOTDIR`, `XDG_CONFIG_HOME`,
  `XDG_DATA_HOME` (plus `XDG_STATE_HOME`, `XAUTHORITY_FILE`, `XAUTHORITY`, `KERNEL_MODULES_DIR`,
  `LOCALE_CONF`, `KBD_MODEL_MAP`, `VCONSOLE_CONF`, `NVIDIA_DRM_MODESET`, `PACMAN_LOG_FILE` via
  helpers in `install.sh` and `lib/checks.sh`, and `KERNEL_CMDLINE_FILE` via `kernel_autostart_skipped` in
  `lib/dotfiles.sh`).
- **Preview outputs & privileges:** Read-only and never runs `sudo`. Emits prose check lines and a
  `Doctor: PASS|FAIL ...` summary, or a `--json` report (`mode`, `healthy`, `status`, `issues`,
  `warnings`, `de`, `summary`, `checks`). Probes autologin via `enable-autologin.sh --status`.
- **Package & lint:** `/usr/share/lightxdm/lib/doctor.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `diag_record_check` | `diag_tty1_getty`, `diag_system_locale`, `diag_kernel_modules`, `diag_nvidia_drm_modeset`, `doctor_check_environment`, `doctor_check_autostart`, `doctor_check_boot`, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_choices`, `doctor_check_session`, `doctor_check_pam`, `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` | Appends `(name, status, detail)` to `_DIAG_CHECKS` in `--json` mode; when `run_doctor`'s `DIAG_OWNER_SCOPE` is set (a secondary user), first appends it to the detail and any prose override of a warn or fail row named `PAM *`, `Display managers` or `Autologin`, except `PAM rollback copy` and `PAM earlier rollback copy` (their `sudo rm`/`sudo mv` remedies are not gated by the owner check) |
| `diag_tty1_getty` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_boot` | None (uses `tty1_getty_ready` from `lib/common.sh` and `diag_record_check`) |
| `diag_system_locale` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` | None (uses `check_system_locale` from `lib/checks.sh` and `diag_record_check`) |
| `diag_kernel_modules` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` | None (uses `check_kernel_modules` from `lib/checks.sh` and `diag_record_check`) |
| `diag_nvidia_drm_modeset` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` | None (uses `nvidia_drm_modeset_is_off` from `lib/checks.sh` and `diag_record_check`) |
| `print_diag_checks_json` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` | None (uses `json_str` from `lib/common.sh`) |
| `doctor_check_environment` | `run_doctor` | Reads `HOME`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `home_wait`, `dm_wait`, `de`, `fix_de_arg`, `expected_mode`, `active_launcher`, `wl`, `xi`); updates `run_doctor`'s `warnings` and scratch `diag_msg` (warn-only; never touches `issues`); calls `diag_record_check`, `diag_system_locale`, `diag_kernel_modules`, `diag_nvidia_drm_modeset`, `session_wrapper_state`, `autostart_delay_state` and `crash_window_state` (`lib/status.sh`), `move_aside_cmd` and `perm_fix` (`lib/paths.sh`), and `check_console_keymap`, `is_wayland_target`, `is_x11_target` and `check_xauthority` (`lib/checks.sh`) |
| `session_log_source` | `doctor_check_autostart`, `run_session_log` | Reads `HOME`, `XDG_DATA_HOME`; writes caller-local `SESSION_LOG_KIND`, `SESSION_LOG_PATH` and `SESSION_LOG_USER_JOURNAL`; carries `SC2162`; calls `home_target_parent_is_safe` (`lib/paths.sh`) |
| `run_session_log` | `run_install_mode` (`install.sh`, `--session-log`) | Reads `HOME`, `XDG_DATA_HOME`, `PATH_ISSUE_AT`; scopes `SESSION_LOG_KIND`, `SESSION_LOG_PATH` and `SESSION_LOG_USER_JOURNAL` (`SC2034`) local; calls `check_home_dir_safe` and `home_target_parent_is_safe` (`lib/paths.sh`), `saved_install_de` (`lib/choices.sh`), `xinitrc_template` (`lib/sessions.sh`), `session_log_source`, `crash_window_seconds` (`lib/dotfiles.sh`), `script_cmd` and `log` (`lib/common.sh`), `journalctl` / `tail` |
| `doctor_check_autostart` | `run_doctor` | Reads `HOME`, `XDG_DATA_HOME`, `PERM_OWNER`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `home_wait`, `de`, `expected_mode`, `active_launcher`, `xi`); updates `run_doctor`'s `issues`, `warnings` and scratch `diag_msg`; scopes `SESSION_LOG_KIND`, `SESSION_LOG_PATH`, `SESSION_LOG_USER_JOURNAL`, `PAUSE_RESUME` and `PAUSE_FIRST` local; carries two `SC2088` directives; calls `session_log_source`, `diag_record_check`, `perm_fix` (`lib/paths.sh`), `pause_marker_remedy` (`lib/repair.sh`), `session_wrapper_state` (`lib/status.sh`), and `crash_window_seconds`, `recent_launch_attempts_count` and `kernel_autostart_skipped` (`lib/dotfiles.sh`) |
| `doctor_check_boot` | `run_doctor` | Reads `SCRIPT_DIR`, `DM_STATE_FILE`, `DISPLAY_MANAGER_LINK`, `AUTOLOGIN_DROPIN_DIR`, `LOGIN_FILE`, `HOME`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `home_wait`, `dm_unit_what`, `dm_unit_fix`, `dm_state_bad`, `dm_state_unreadable`, `enabled_dms`, `de`, `fix_de_arg`, `pam_expected`, `keyring_configured`); updates `run_doctor`'s `issues`, `warnings` and scratch `diag_msg`; keeps `auto_state` and `auto_needs_root` local; records "Display manager moved aside" as `info` for a non-empty regular `$DISPLAY_MANAGER_LINK.lightxdm-moved`, with only a `sudo rm --` remedy (never an `mv` back over display-manager.service); carries `SC2088`; ends with explicit `return 0`; calls `diag_tty1_getty`, `diag_record_check`, `linked_unit_file` (`lib/display-managers.sh`), `autologin_note_needs_root` (`lib/status.sh`) and `script_cmd` (`lib/common.sh`) |
| `keyring_predates_password_change` | `doctor_check_pam` | Reads `HOME`, `XDG_DATA_HOME`; writes caller variables named in `$3`, `$4` and `$5` (`printf -v`) |
| `doctor_check_login_hooks` | `run_doctor` | Reads `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `PERM_OWNER`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `recover_cmd`, `home_wait`, `dm_wait`, `de`, `fix_de_arg`, `installed_any`); updates `run_doctor`'s `issues`, `warnings` and scratch `diag_msg`; scopes `SHELL_HOOK_STATUS_*` local; carries three `SC2088` directives; calls `diag_record_check`, `perm_fix` (`lib/paths.sh`), `doc_path` (`lib/common.sh`), `inspect_shell_hook_status` and `managed_shell_hook_is_current` (`lib/status.sh`), and `validate_setup_shell` and `shell_has_tty1_hook` (`lib/shell-hooks.sh`) |
| `doctor_check_dotfiles` | `run_doctor` | Reads `HOME`, `SCRIPT_DIR`, `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `recover_cmd`, `refresh_cmd`, `home_wait`, `dm_wait`, `de`, `fix_de_arg`, `installed_any`, `template`, `active_launcher`); updates `run_doctor`'s `issues`, `warnings` and scratch `diag_msg`; scopes `DOTFILE_STATUS_*` and `GPG_SETUP_STATUS_*` local; carries five `SC2034` directives; calls `diag_record_check`, `gpg_autostart_file`, `dotfile_update_targets`, `gpg_helper_file` and `dotfile_record_file` (`lib/dotfiles.sh`), `home_target_parent_is_safe`, `check_dotfile_dir_writable`, `perm_fix` and `state_path_is_safe` (`lib/paths.sh`), `inspect_dotfile_status` and `inspect_gpg_setup_status` (`lib/status.sh`), and `symlinked_state_remedy` (`lib/choices.sh`) |
| `doctor_check_choices` | `run_doctor` | Reads `HOME`, `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `update_cmd`, `home_wait`, `dm_wait`); updates `run_doctor`'s `issues`, `warnings`, `diag_msg`, `de`, `saved_keyring`, `choices_no_keyring` and `installed_any`; scopes `SAVED_CHOICES_*` and `INSTALL_PENDING_*` local; carries two `SC2034` directives; calls `diag_record_check`, `install_choices_file`, `read_install_choices`, `symlinked_state_remedy`, `install_pending_file`, `read_install_pending`, `install_de_command` and `saved_install_command` (`lib/choices.sh`), and `state_path_is_safe`, `check_dotfile_dir_writable` and `perm_fix` (`lib/paths.sh`) |
| `doctor_check_session` | `run_doctor` | Reads `HOME`, `PERM_OWNER`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `recover_cmd`, `refresh_cmd`, `home_wait`, `dm_wait`, `de`, `installed_any`, `wl`, `xi`); updates `run_doctor`'s `issues`, `warnings`, `template`, `expected_mode`, `active_launcher` and scratch `diag_msg`; calls `diag_record_check`, `xinitrc_template`, `session_command_exists`, `is_builtin_de_id`, `check_template_syntax`, `check_template_not_self` and `check_session_commands` (`lib/sessions.sh`), `dotfile_unchanged` (`lib/dotfiles.sh`), and `perm_fix` and `move_aside_cmd` (`lib/paths.sh`) |
| `doctor_check_pam` | `run_doctor` | Reads `HOME`, `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`, `SESSION_ROOT`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `update_cmd`, `real_user`, `home_wait`, `dm_wait`, `de`, `saved_de`, `fix_de_arg`, `saved_keyring`, `choices_no_keyring`); updates `run_doctor`'s `issues`, `warnings`, `pam_expected`, `keyring_configured` and scratch `diag_msg`; scopes `LOGIN_PATH_*`, `GNOME_PAM_*` local; last records "PAM rollback copy" (`info` for a regular copy, `fail` for a symlink or non-regular one, `warn` when it cannot be inspected) and one `warn` "PAM earlier rollback copy" row per earlier copy; calls `diag_record_check`, `keyring_predates_password_change`, `pam_has_keyring_rule`, `pacnew_rollback_copy_state` and `pacnew_rollback_prev_copies` (`lib/common.sh`), `move_aside_cmd` (`lib/paths.sh`), `login_file_replaced_by_package` and `login_pacnew_logged` (`lib/choices.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), and `inspect_login_pam_path`, `read_pam_file`, `pam_passwordless_auth_before_keyring`, `read_pam_state_file`, `pam_path_needs_sudo`, `pam_lines_to_add`, `builtin_de_keyring_backend`, `pam_restore_hint`, `gnome_pam_restore_cmd` and `keyring_unlock_removed` (`lib/pam.sh`) |
| `run_doctor` | `run_install_mode` (`install.sh`, `--doctor [--json]`), `run_fix` (`lib/repair.sh`, passes `"" "$target_de"` for repair's selected desktop), `tests/cases/diagnostics.sh`, `tests/cases/diagnostics-cases.sh` | Resets and reads `_DIAG_CHECKS`; reads `HOME`, `DM_STATE_FILE` and `MACHINE_OWNER_FILE`; declares the locals the groups share; right before `doctor_check_pam` scopes `MACHINE_OWNER_UID`, `OWNER_NOTE`, `MACHINE_OWNER_STATUS_*` and `DIAG_OWNER_SCOPE` local, calls `inspect_machine_owner_status` (`lib/status.sh`) and records `Machine login owner` (info with `DIAG_OWNER_SCOPE` set for a secondary user; warn when unassigned while `machine_login_is_fresh 0` (`lib/owner.sh`) finds lightXDM state, or when the record needs root to inspect; fail for an unsafe directory or record or an invalid record; no row for the owner), with `sudo` remedies built from `install_cmd`; calls `login_actor_uid` (`lib/common.sh`); calls its prelude and summary helpers and `doctor_check_choices`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_boot` and `doctor_check_environment` (`doctor_check_choices` handles `Install choices` and `Install state`; `doctor_check_session` handles `Session template`, `Session launcher`, `Wayland launcher shadow`, `Wayland launcher`, `X11 starter`, `Session checks`, `Session syntax` and `Session command`; `doctor_check_login_hooks` handles `Shell syntax` and `Login shell auto-start`; `doctor_check_autostart` handles `Auto-start pause` and `Auto-start status`; `doctor_check_dotfiles` handles `Pending dotfile updates`, `Outdated dotfiles`, `GPG autostart directory`, `Helper dotfiles`, `Dotfile record` and `GPG agent setup`; `doctor_check_pam` handles `PAM keyring state`, `PAM .pacnew`, `PAM keyring`, `PAM foreign keyring`, `PAM keyring module`, `PAM password-less login`, `Default keyring`, `Keyring password`, `PAM GNOME session type`, `PAM backup` and `PAM login`; `doctor_check_boot` handles `getty@tty1.service`, `Display managers`, `systemd checks`, `Autologin` and `Return to shell`; `doctor_check_environment` handles the warn-only `Session wrapper`, `Auto-start delay`, `Crash window` and `lib/checks.sh` environment rows, checking wrapper and crash-window only below a real, searchable `~/.config/lightxdm` and also warning on a present `autostart-delay` under a symlinked `~/.config` or `~/.config/lightxdm`) |

#### `run_doctor` check groups (complete)

Status: `doctor_check_environment` (`lib/doctor.sh`, called in `run_doctor`),
`doctor_check_autostart` (`lib/doctor.sh`, called in `run_doctor`), `doctor_check_boot`
(`lib/doctor.sh`, called in `run_doctor`), `doctor_check_login_hooks`
(`lib/doctor.sh`, called in `run_doctor`), `doctor_check_dotfiles`
(`lib/doctor.sh`, called in `run_doctor`), `doctor_check_choices`
(`lib/doctor.sh`, called in `run_doctor`), `doctor_check_session`
(`lib/doctor.sh`, called in `run_doctor`) and `doctor_check_pam`
(`lib/doctor.sh`, called in `run_doctor`) are extracted (Moves 1–8), so all eight groups are in
place and the split is complete. Line counts below are from `lib/doctor.sh` after Move 8 (where
`diag_record_check`..`print_diag_checks_json` come first, followed by `doctor_check_environment`,
`session_log_source`, `run_session_log`, `doctor_check_autostart`, `doctor_check_boot`,
`keyring_predates_password_change`, `doctor_check_login_hooks`, `doctor_check_dotfiles`,
`doctor_check_choices`, `doctor_check_session`, `doctor_check_pam`, and the 145-line `run_doctor`).

Splits `run_doctor` into eight named check-group functions kept in `lib/doctor.sh`
(all extracted: `doctor_check_environment`,
`doctor_check_autostart`, `doctor_check_boot`, `doctor_check_login_hooks`, `doctor_check_dotfiles`,
`doctor_check_choices`, `doctor_check_session` and `doctor_check_pam`), defined right before `run_doctor` (after `print_diag_checks_json`). `run_doctor` keeps its prelude/home check/display-manager wait (69 lines),
target resolution (14 lines), the eight bare group calls in their existing order
(`doctor_check_choices` after its hoisted locals, `doctor_check_session` right after target
resolution, `doctor_check_login_hooks`,
`doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_pam` after its hoisted locals,
`doctor_check_boot`, `doctor_check_environment`), and the prose/JSON summary
(43 lines), shrinking `run_doctor` to 145 lines.

- **Why kept in `lib/doctor.sh`:** Follows the same dynamic-scope pattern as the named
  `install_main` phases in [Wave 6 (complete)](#wave-6-complete). Every check group reads and updates
  `run_doctor`'s shared locals (`json_mode`, `issues`, `warnings`, `diag_msg`, command/wait
  strings, and resolved install/session/PAM state). Keeping all eight functions inside
  `lib/doctor.sh` lets both standalone `shellcheck lib/doctor.sh` and `shellcheck -x -a install.sh`
  see every declaration, write, and read in one file with zero new suppressions, instead of dozens
  of standalone `SC2154`/`SC2034` directives in a second module. It also avoids adding a `lib/`
  file, a `lint.sh` `scripts=()` entry, or fixture updates (`lib/doctor.sh` holds zero `$EUID`
  comparisons and never runs `sudo`).
- **Per move (`check_module_docs` & `set -e`):** Define `doctor_check_<group>` immediately before
  `run_doctor` (moving the block unchanged except for dropping `local` on any shared outputs
  hoisted into `run_doctor`), hoist those shared outputs into `run_doctor`, and call
  `doctor_check_<group>` bare in `run_doctor`. None of the eight blocks uses early `return` or
  `exit`, and each ends on a `0`-status `if`/`case` (with `doctor_check_boot` ending on an explicit
  `return 0`), so bare calls behave identically under `set -e`
  (direct `source install.sh; run_doctor ...` tests in `tests/cases/diagnostics.sh` and `tests/cases/diagnostics-cases.sh`) and under
  `|| doctor_status=$?` (`install_main`, `run_fix`). Because `check_module_docs`
  (`tests/check_repo_integrity.py`) checks every top-level `lib/*.sh` function and its exact
  production callers, each move must add a `doctor_check_<group>` row to the `lib/doctor.sh` table
  above (caller: `run_doctor`) and update the Callers column in `lib/doctor.sh` and every other
  `lib/*.sh` table whose helper moves out of `run_doctor`.
- **Expected lint suppressions:** **Zero new** standalone or `-x -a` suppressions while all eight
  group functions stay in `lib/doctor.sh`. All 14 existing inline directives move intact with their
  lines (all 14 already moved with `doctor_check_autostart`, `doctor_check_boot`,
  `doctor_check_login_hooks`, `doctor_check_dotfiles` and `doctor_check_choices`, 0 remaining in
  `run_doctor`):
  - `doctor_check_choices` (extracted): 2 (`SC2034` on `SAVED_CHOICES_*` and on
    `INSTALL_PENDING_*`).
  - `doctor_check_login_hooks` (extracted): 3 (`SC2088`).
  - `doctor_check_autostart` (extracted): 3 (`SC2034` on `SESSION_LOG_*`; `SC2088` twice).
  - `doctor_check_dotfiles` (extracted): 5 (`SC2034` on `DOTFILE_STATUS_*` and
    on `GPG_SETUP_STATUS_*`).
  - `doctor_check_boot` (extracted): 1 (`SC2088`).
  - `doctor_check_environment` (extracted), `doctor_check_session` (extracted), `doctor_check_pam` (extracted):
    0 existing directives.
- **Move order:** Smallest, least-coupled groups first (all five zero-output, zero-hoist groups
  before the three state-producing groups); PAM last:
  1. `doctor_check_environment` (**extracted**, 98-line body, originally 82 lines of
     pre-Move-1 `run_doctor`, called in `run_doctor`) — warn-only (never touches `issues`), 0 downstream
     outputs, 0 hoisted locals, 0 existing directives.
  2. `doctor_check_autostart` (**extracted**, 78-line body, originally 75 lines of
     pre-Move-2 `run_doctor`, called in `run_doctor`) — smallest group by line count, 0 downstream outputs,
     0 hoisted locals, reads 7 shared locals (`json_mode`, `install_cmd`, `home_wait`, `de`,
     `expected_mode`, `active_launcher`, `xi`), 3 existing directives.
  3. `doctor_check_boot` (**extracted**, 146-line body plus explicit `return 0`,
     originally 138 lines of pre-Move-3 `run_doctor`, called in `run_doctor`) — 0 downstream outputs,
     0 hoisted locals, 1 directive (`auto_state` and `auto_needs_root` stay local inside it).
  4. `doctor_check_login_hooks` (**extracted**, 154-line body from pre-Move-4
     `run_doctor`, called in `run_doctor`) — 0 downstream outputs, 0 hoisted locals, 3 directives.
  5. `doctor_check_dotfiles` (**extracted**, 220-line body from pre-Move-5
     `run_doctor`, called in `run_doctor`) — largest zero-output group, 0 hoisted locals, 5 `SC2034`
     inspector directives.
  6. `doctor_check_choices` (**extracted**, 114-line body from pre-Move-6
     `run_doctor`, called in `run_doctor`) — first state-producing group; hoists 4 locals
     (`de`, `saved_keyring`, `choices_no_keyring`, `installed_any`) into `run_doctor`, 2
     directives.
  7. `doctor_check_session` (**extracted**, 209-line body from pre-Move-7
     `run_doctor`, called in `run_doctor`) — writes `template`, `expected_mode`,
     `active_launcher` (already declared in `run_doctor`) and hoists `wl`, `xi` into
     `run_doctor`, 0 directives.
  8. `doctor_check_pam` (**extracted**, 372-line body from pre-Move-8
     `run_doctor`, called in `run_doctor`) — largest and most coupled group (11 check names);
     reads 11 shared locals and hoists `pam_expected` and `keyring_configured` into
     `run_doctor`, 0 directives.

Nine blank separator lines divide `run_doctor` into these 11 contiguous slots
(`doctor_check_environment`, `doctor_check_autostart`, `doctor_check_boot`,
`doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_choices`,
`doctor_check_session` and `doctor_check_pam` are now their own functions, each called from its slot in `run_doctor`,
`doctor_check_choices` and `doctor_check_pam` after their hoisted locals; `session_log_source` and `run_session_log` form the new block before
`doctor_check_autostart`):

| Block / function | Current location | Lines | Check rows emitted | Disposition |
| --- | --- | --- | --- | --- |
| `run_doctor` prelude | `run_doctor` | 69 | `Home directory`; pre-probes DM wait/state for `doctor_check_boot` | Stays |
| `doctor_check_choices` | `doctor_check_choices` (called in `run_doctor`) | 114-line body | `Install choices`, `Install state` | Move 6 (extracted) |
| `run_doctor` target resolution | `run_doctor` | 14 | None; sets `saved_de`, `de` (`${2:-$de}`), `fix_de_arg`, `recover_cmd`, `refresh_cmd` and declares `template`, `expected_mode`, `active_launcher`, `wl`, `xi` | Stays in `run_doctor` |
| `doctor_check_session` | `doctor_check_session` (called in `run_doctor`) | 209-line body | `Session template`, `Session launcher`, `Wayland launcher shadow`, `Wayland launcher`, `X11 starter`, `Session checks`, `Session syntax`, `Session command` | Move 7 (extracted) |
| `doctor_check_login_hooks` | `doctor_check_login_hooks` (called in `run_doctor`) | 154-line body | `Shell syntax`, `Login shell auto-start` | Move 4 (extracted) |
| `doctor_check_autostart` | `doctor_check_autostart` (called in `run_doctor`) | 78-line body | `Auto-start pause`, `Auto-start status` | Move 2 (extracted) |
| `doctor_check_dotfiles` | `doctor_check_dotfiles` (called in `run_doctor`) | 220-line body | `Pending dotfile updates`, `Outdated dotfiles`, `GPG autostart directory`, `Helper dotfiles`, `Dotfile record`, `GPG agent setup` | Move 5 (extracted) |
| `run_doctor` machine login owner | `run_doctor` (in the `doctor_check_pam` slot, right before the call) | 42 | `Machine login owner`; sets `DIAG_OWNER_SCOPE`, which `diag_record_check` appends to the shared-state rows of `doctor_check_pam` and `doctor_check_boot` for a secondary user | Stays in `run_doctor` |
| `doctor_check_pam` | `doctor_check_pam` (called in `run_doctor`) | 401-line body | `PAM keyring state`, `PAM .pacnew`, `PAM keyring`, `PAM foreign keyring`, `PAM keyring module`, `PAM password-less login`, `Default keyring`, `Keyring password`, `PAM GNOME session type`, `PAM backup`, `PAM login`, `PAM rollback copy`, `PAM earlier rollback copy` | Move 8 (extracted) |
| `doctor_check_boot` | `doctor_check_boot` (called in `run_doctor`) | 157-line body (+ `return 0`) | `getty@tty1.service` (via `diag_tty1_getty`), `Display managers`, `systemd checks`, `Display manager moved aside`, `Autologin`, `Return to shell` | Move 3 (extracted) |
| `doctor_check_environment` | `doctor_check_environment` (called in `run_doctor`) | 98-line body | `Session wrapper`, `Auto-start delay`, `Crash window`, `Console keymap`, `System locale`, `Kernel modules`, `NVIDIA DRM modeset`, `Xauthority` | Move 1 (extracted) |
| `run_doctor` summary | `run_doctor` | 43 | None; formats prose summary or `--json` output and returns `[[ $issues -eq 0 ]]` | Stays in `run_doctor` |

#### `run_doctor` dynamic-scope contract

`run_doctor` declares all 31 shared locals below, in its prelude and target resolution or right
before the group call that needs them.
None of the eight `doctor_check_*` functions declares any of these variables `local`; each declares
only its own scratch locals (including the inspector output locals `SAVED_CHOICES_*`,
`INSTALL_PENDING_*`, `SHELL_HOOK_STATUS_*`, `SESSION_LOG_*`, `PAUSE_*`, `DOTFILE_STATUS_*`,
`GPG_SETUP_STATUS_*`, `LOGIN_PATH_*`, and `GNOME_PAM_*`).

| Local | Current decl | Writer(s) | Reader(s) |
| --- | --- | --- | --- |
| `json_mode` | `run_doctor` (stays) | `run_doctor` prelude | `run_doctor` prelude, all 8 check groups, `run_doctor` summary |
| `LC_ALL` | `run_doctor` (`LC_ALL=C`, stays) | `run_doctor` prelude | Inherited via dynamic scope by all 8 check groups and helpers (`doctor_check_login_hooks` also prefixes `LC_ALL=C` in `doctor_check_login_hooks`) |
| `issues` | `run_doctor` (stays) | `run_doctor` prelude, `doctor_check_choices`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_boot` (all groups except warn-only `doctor_check_environment`) | Same writers (`issues=$((issues + 1))`), `run_doctor` summary |
| `warnings` | `run_doctor` (stays) | `run_doctor` prelude, all 8 check groups | All 8 check groups (`warnings=$((warnings + 1))`), `run_doctor` summary |
| `diag_msg` | `run_doctor` (stays; scratch buffer) | `run_doctor` prelude, all 8 check groups | All 8 check groups (consumed immediately by `diag_record_check`; never passed across groups) |
| `install_cmd` | `run_doctor` (stays) | `run_doctor` prelude | `run_doctor` prelude, `run_doctor` target resolution, all 8 check groups (`doctor_check_choices`; `doctor_check_login_hooks`; `doctor_check_autostart`; `doctor_check_dotfiles`; `doctor_check_boot`) |
| `update_cmd` | `run_doctor` (stays) | `run_doctor` prelude | `doctor_check_choices`, `run_doctor` target resolution, `doctor_check_pam` |
| `recover_cmd` | `run_doctor` (stays) | `run_doctor` target resolution | `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_dotfiles` |
| `real_user` | `run_doctor` (stays) | `run_doctor` prelude | `doctor_check_pam` |
| `home_wait` | `run_doctor` (stays) | `run_doctor` prelude | `run_doctor` prelude, `run_doctor` target resolution, all 8 check groups (`doctor_check_choices`; `doctor_check_login_hooks`; `doctor_check_autostart`; `doctor_check_dotfiles`; `doctor_check_boot`) |
| `dm_wait` | `run_doctor` (stays) | `run_doctor` prelude | `run_doctor` target resolution, `doctor_check_choices`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_environment` |
| `dm_unit_what` | `run_doctor` (stays) | `run_doctor` prelude | `run_doctor` prelude, `doctor_check_boot` |
| `dm_unit_fix` | `run_doctor` (stays) | `run_doctor` prelude | `doctor_check_boot` |
| `enabled_dms` | `run_doctor` (stays, under `command -v systemctl`) | `run_doctor` prelude | `run_doctor` prelude, `doctor_check_boot` |
| `dm_state_unreadable` | `run_doctor` (stays, under `command -v systemctl`) | `run_doctor` prelude | `doctor_check_boot` |
| `dm_state_bad` | `run_doctor` (stays, under `command -v systemctl`) | `run_doctor` prelude | `doctor_check_boot` |
| `de` | `run_doctor` (hoisted in Move 6) | `run_doctor`, `doctor_check_choices`, `run_doctor` target resolution (`${2:-$de}`) | `doctor_check_choices`, `run_doctor` target resolution, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_boot`, `doctor_check_environment`, `run_doctor` summary |
| `saved_keyring` | `run_doctor` (hoisted in Move 6) | `run_doctor`, `doctor_check_choices` | `doctor_check_pam` |
| `choices_no_keyring` | `run_doctor` (hoisted in Move 6) | `run_doctor`, `doctor_check_choices` | `doctor_check_pam` |
| `installed_any` | `run_doctor` (hoisted in Move 6) | `run_doctor`, `doctor_check_choices` | `doctor_check_choices`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_dotfiles` |
| `saved_de` | `run_doctor` (stays) | `run_doctor` target resolution | `run_doctor` target resolution, `doctor_check_pam` |
| `fix_de_arg` | `run_doctor` (stays) | `run_doctor` target resolution | `run_doctor` target resolution, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_boot`, `doctor_check_environment` |
| `refresh_cmd` | `run_doctor` (stays) | `run_doctor` target resolution | `doctor_check_session`, `doctor_check_dotfiles` |
| `template` | `run_doctor` (stays) | `run_doctor` target resolution, `doctor_check_session` | `doctor_check_session`, `doctor_check_dotfiles` |
| `expected_mode` | `run_doctor` (stays) | `run_doctor` target resolution, `doctor_check_session` | `doctor_check_session`, `doctor_check_autostart`, `doctor_check_environment` |
| `active_launcher` | `run_doctor` (stays) | `run_doctor` target resolution, `doctor_check_session` | `doctor_check_session`, `doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_environment` |
| `wl` | `run_doctor` (hoisted in Move 7) | `run_doctor` target resolution (hoisted beside as `$HOME/.wayland-session`) | `doctor_check_session`, `doctor_check_environment` |
| `xi` | `run_doctor` (hoisted in Move 7) | `run_doctor` target resolution (hoisted beside as `$HOME/.xinitrc`) | `doctor_check_session`, `doctor_check_autostart`, `doctor_check_environment` |
| `pam_expected` | `run_doctor` (hoisted in Move 8) | `doctor_check_pam` | `doctor_check_pam`, `doctor_check_boot` |
| `keyring_configured` | `run_doctor` (hoisted in Move 8) | `doctor_check_pam` | `doctor_check_pam`, `doctor_check_boot` |
| `DIAG_OWNER_SCOPE` | `run_doctor` (beside the `Machine login owner` row, before `doctor_check_pam`) | `run_doctor` (set only for a secondary user) | `diag_record_check` for the `doctor_check_pam` and `doctor_check_boot` shared-state rows |

- **Single-group locals not hoisted to `run_doctor`:**
  - `builtin_backend` is written at the start of the PAM block and read only inside
    `doctor_check_pam`, so it stays `local` inside `doctor_check_pam`.
  - `auto_state` and `auto_needs_root` are written in the `Autologin` block
    and read only inside `doctor_check_boot` (including
    `Return to shell`), so both stay `local` inside `doctor_check_boot` (hoist them
    only if `Return to shell` is later split out of `doctor_check_boot`).
  - Prelude scratch locals (`home_reason`, `dm_unmask`, `dm_record_blocks`, `dm_unit`,
    `dm_state_content`, `dm_state_dir`, `dm_short`) and summary scratch locals (`summary_msg`,
    `healthy_bool`, `doc_status`) are never read by any check group and stay private to
    `run_doctor`.

#### `run_doctor` follow-up items

<!-- dated-record: line numbers as of the commit that wrote it -->
This is a dated record: its line numbers are as of the commit that wrote it.

Ordered; one item per move. Line numbers in the remaining `[ ]` items below are from
`lib/doctor.sh` after Move 6 (completed `[x]` items keep their pre-move evidence lines);
re-check them before each later move (every earlier extraction inserts a function above
`run_doctor` and shrinks `run_doctor`).

```text
- [x] Extract doctor_check_environment inside lib/doctor.sh
  - Mode: code
  - Rationale: Extracts the least-coupled, warn-only doctor check group first (zero downstream outputs, zero hoisted locals, zero ShellCheck directives, never touches `issues`).
  - Evidence: lib/doctor.sh:1396-1477 (82 lines) emits Session wrapper, Auto-start delay, Console keymap, System locale, Kernel modules, NVIDIA DRM modeset and Xauthority warnings; reads `json_mode`, `install_cmd`, `home_wait`, `dm_wait`, `de`, `fix_de_arg`, `expected_mode`, `active_launcher`, `wl`, `xi` and writes only `warnings` and scratch `diag_msg`; extracted to `doctor_check_environment` at lib/doctor.sh:59-142, called at :1483.
  - Surfaces: lib/doctor.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Move lib/doctor.sh:1396-1477 unchanged into `doctor_check_environment` defined right before `run_doctor` and call `doctor_check_environment` bare in `run_doctor` (no locals to hoist; zero ShellCheck suppressions). In docs/development.md, add a `doctor_check_environment` row to the `lib/doctor.sh` table (caller: `run_doctor`), add `doctor_check_environment` alongside `run_doctor` on `diag_record_check` (`lib/doctor.sh`), `move_aside_cmd` and `perm_fix` (`lib/paths.sh`) and `session_wrapper_state` (`lib/status.sh`), replace `run_doctor` with `doctor_check_environment` on `autostart_delay_state` (`lib/status.sh`) and all seven `lib/checks.sh` helpers (`check_console_keymap`, `check_system_locale`, `is_wayland_target`, `is_x11_target`, `check_kernel_modules`, `nvidia_drm_modeset_is_off`, `check_xauthority`), and mark this item done.
  - Acceptance: Session wrapper, Auto-start delay, Console keymap, System locale, Kernel modules, NVIDIA DRM modeset and Xauthority prose and `--json` rows in tests/cases/diagnostics.sh and tests/cases/home-files.sh pass unchanged; zero new ShellCheck suppressions; lint.sh (standalone lib/doctor.sh and `install.sh -x -a`) and check_repo_integrity.py (`check_module_docs`) pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract doctor_check_autostart inside lib/doctor.sh
  - Mode: code
  - Rationale: Extracts the smallest doctor check group (75 lines) with zero downstream outputs and zero hoisted locals.
  - Evidence: lib/doctor.sh:684-758 (75 lines) emits Auto-start pause and Auto-start status; reads `json_mode`, `de`, `expected_mode`, `active_launcher`, `wl`, `xi`, `install_cmd` and `home_wait`, writes only `issues`, `warnings` and scratch `diag_msg`, and carries existing directives `SC2162` (:695) and `SC2088` (:720, :734); extracted to `doctor_check_autostart` at lib/doctor.sh:146-222, called at :764.
  - Surfaces: lib/doctor.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers, move lib/doctor.sh:684-758 unchanged (keeping `SC2162` and both `SC2088` directives) into `doctor_check_autostart` defined before `run_doctor`, and call `doctor_check_autostart` bare in `run_doctor` (no locals to hoist). In docs/development.md, add a `doctor_check_autostart` row to the `lib/doctor.sh` table (caller: `run_doctor`), add `doctor_check_autostart` alongside `run_doctor` on `diag_record_check` (`lib/doctor.sh`) and `perm_fix` (`lib/paths.sh`), replace `run_doctor` with `doctor_check_autostart` on `kernel_autostart_skipped` and `recent_launch_attempts_count` (`lib/dotfiles.sh`), `pause_marker_remedy` (`lib/repair.sh`) and `session_wrapper_state` (`lib/status.sh`), and mark this item done.
  - Acceptance: Auto-start pause (bad `~/.config`, `~/.config/lightxdm`, `no-autostart`, session wrapper hint, Xorg/journal logs) and Auto-start status (`lightxdm.autostart=0`, recent launch attempts, not paused) rows in tests/cases/diagnostics.sh pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract doctor_check_boot inside lib/doctor.sh
  - Mode: code
  - Rationale: Extracts the getty, display-manager, systemd, autologin and return-to-shell checks (138 lines) with zero downstream outputs and zero hoisted locals.
  - Evidence: lib/doctor.sh:1347-1484 (138 lines) emits getty@tty1.service, Display managers, systemd checks, Autologin and Return to shell; reads `json_mode`, `install_cmd`, `home_wait`, `dm_unit_what`, `dm_unit_fix`, `dm_state_bad`, `dm_state_unreadable`, `enabled_dms`, `de`, `fix_de_arg`, `pam_expected`, `keyring_configured`; keeps `auto_state` (:1392) and `auto_needs_root` (:1393) local inside the group; carries `SC2088` (:1481); extracted to `doctor_check_boot` at lib/doctor.sh:226-366 (with explicit `return 0`), called at :1491.
  - Surfaces: lib/doctor.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers, move lib/doctor.sh:1347-1484 unchanged (keeping `SC2088` on Return to shell and `auto_state`/`auto_needs_root` local) into `doctor_check_boot` defined before `run_doctor` (ending with explicit `return 0`), and call `doctor_check_boot` bare in `run_doctor`. In docs/development.md, add a `doctor_check_boot` row to the `lib/doctor.sh` table (caller: `run_doctor`), add `doctor_check_boot` alongside `run_doctor` on `script_cmd` (`lib/common.sh`) and `diag_record_check` (`lib/doctor.sh`), replace `run_doctor` with `doctor_check_boot` on `diag_tty1_getty` (`lib/doctor.sh`), `linked_unit_file` (`lib/display-managers.sh`) and `autologin_note_needs_root` (`lib/status.sh`), and mark this item done.
  - Acceptance: getty@tty1.service, Display managers, systemd checks, Autologin (enabled, disabled, needs root, PAM keyring warning, systemd-homed hint) and Return to shell rows in tests/cases/diagnostics.sh and tests/cases/login.sh pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract doctor_check_login_hooks inside lib/doctor.sh
  - Mode: code
  - Rationale: Extracts helper Bash syntax and login-shell auto-start hook checks (154 lines) with zero downstream outputs and zero hoisted locals.
  - Evidence: lib/doctor.sh:889-1042 (154 lines) emits Shell syntax and Login shell auto-start; reads `json_mode`, `install_cmd`, `recover_cmd`, `home_wait`, `dm_wait`, `de`, `fix_de_arg`, `installed_any`, writes only `issues`, `warnings` and scratch `diag_msg`, and carries `SC2088` (:933, :1025, :1028); extracted to `doctor_check_login_hooks` at lib/doctor.sh:480-635, called at :1048.
  - Surfaces: lib/doctor.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers, move lib/doctor.sh:889-1042 unchanged (keeping all three `SC2088` directives and local `SHELL_HOOK_STATUS_*`) into `doctor_check_login_hooks` defined before `run_doctor`, and call `doctor_check_login_hooks` bare in `run_doctor`. In docs/development.md, add a `doctor_check_login_hooks` row to the `lib/doctor.sh` table (caller: `run_doctor`), add `doctor_check_login_hooks` alongside `run_doctor` on `diag_record_check` (`lib/doctor.sh`) and `perm_fix` (`lib/paths.sh`), replace `run_doctor` with `doctor_check_login_hooks` on `doc_path` (`lib/common.sh`), `shell_has_tty1_hook` and `validate_setup_shell` (`lib/shell-hooks.sh`), and `inspect_shell_hook_status` and `managed_shell_hook_is_current` (`lib/status.sh`), and mark this item done.
  - Acceptance: Shell syntax and Login shell auto-start rows (bash, zsh, fish, unknown, unsupported, refused-home, ambiguous, direct `run_doctor 0` stub test) in tests/cases/diagnostics.sh pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract doctor_check_dotfiles inside lib/doctor.sh
  - Mode: code
  - Rationale: Extracts the last zero-output group (220 lines covering pending updates, outdated dotfiles, helper dotfiles, dotfile record and GPG agent setup) with zero hoisted locals.
  - Evidence: lib/doctor.sh:1258-1477 (220 lines) emits Pending dotfile updates, Outdated dotfiles, GPG autostart directory, Helper dotfiles, Dotfile record and GPG agent setup; reads `json_mode`, `install_cmd`, `recover_cmd`, `refresh_cmd`, `home_wait`, `dm_wait`, `de`, `fix_de_arg`, `installed_any`, `template`, `active_launcher`, and carries five `SC2034` directives (:1283, :1285, :1423, :1425, :1427); extracted to `doctor_check_dotfiles` at lib/doctor.sh:845-1066, called at :1483.
  - Surfaces: lib/doctor.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers, move lib/doctor.sh:1258-1477 unchanged (keeping all five `SC2034` directives and local `DOTFILE_STATUS_*`/`GPG_SETUP_STATUS_*`) into `doctor_check_dotfiles` defined before `run_doctor`, and call `doctor_check_dotfiles` bare in `run_doctor`. In docs/development.md, add a `doctor_check_dotfiles` row to the `lib/doctor.sh` table (caller: `run_doctor`), add `doctor_check_dotfiles` alongside `run_doctor` on `symlinked_state_remedy` (`lib/choices.sh`), `diag_record_check` (`lib/doctor.sh`), and `check_dotfile_dir_writable`, `perm_fix` and `state_path_is_safe` (`lib/paths.sh`), replace `run_doctor` with `doctor_check_dotfiles` on `dotfile_record_file`, `dotfile_update_targets`, `gpg_autostart_file` and `gpg_helper_file` (`lib/dotfiles.sh`), `home_target_parent_is_safe` (`lib/paths.sh`), and `inspect_dotfile_status` and `inspect_gpg_setup_status` (`lib/status.sh`), and mark this item done.
  - Acceptance: Pending dotfile updates, Outdated dotfiles, GPG autostart directory, Helper dotfiles, Dotfile record and GPG agent setup rows in tests/cases/diagnostics.sh and tests/cases/home-files.sh pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract doctor_check_choices inside lib/doctor.sh
  - Mode: code
  - Rationale: Extracts the smallest state-producing group (115 lines), hoisting its four downstream outputs into `run_doctor` right before target resolution.
  - Evidence: lib/doctor.sh:1142-1256 (115 lines) emits Install choices and Install state; declares and writes `de` (:1142, :1149), `saved_keyring` (:1142, :1151), `choices_no_keyring` (:1142, :1152) and `installed_any` (:1213, :1216), and carries `SC2034` (:1143) on `SAVED_CHOICES_*` and (:1205) on `INSTALL_PENDING_*`; extracted to `doctor_check_choices` at lib/doctor.sh:1073-1188 (with `de`, `saved_keyring`, `choices_no_keyring` and `installed_any` hoisted at :1261), called at :1262.
  - Surfaces: lib/doctor.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local de="" saved_keyring="" choices_no_keyring=0 installed_any=0` into `run_doctor` right before the call; move lib/doctor.sh:1142-1256 into `doctor_check_choices` defined before `run_doctor` (dropping those four names from its `local` lines and keeping `SC2034` on `SAVED_CHOICES_*` and `INSTALL_PENDING_*`); call `doctor_check_choices` bare in `run_doctor` immediately before target resolution (:1264-1276). In docs/development.md, add a `doctor_check_choices` row to the `lib/doctor.sh` table (caller: `run_doctor`), add `doctor_check_choices` alongside `run_doctor` on `diag_record_check` (`lib/doctor.sh`) and `perm_fix` (`lib/paths.sh`), replace `run_doctor` with `doctor_check_choices` on `install_choices_file`, `install_pending_file`, `read_install_pending`, `install_de_command`, `saved_install_command`, `read_install_choices` and `symlinked_state_remedy` (`lib/choices.sh`) and `check_dotfile_dir_writable` and `state_path_is_safe` (`lib/paths.sh`), and mark this item done.
  - Acceptance: Install choices (readable, `--no-packages`, missing desktop, symlink/not-dir/not-regular/unreadable/unwritable state path) and Install state rows, plus downstream `de`, `saved_keyring`, `choices_no_keyring` and `installed_any` consumers across tests/cases/diagnostics.sh and tests/cases/cli.sh, pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract doctor_check_session inside lib/doctor.sh
  - Mode: code
  - Rationale: Extracts session template, launcher, syntax and command checks (210 lines), hoisting `wl` and `xi` beside `template`/`expected_mode`/`active_launcher` in `run_doctor`.
  - Evidence: lib/doctor.sh:1277-1486 (210 lines) emits Session template, Session launcher, Wayland launcher shadow, Wayland launcher, X11 starter, Session checks, Session syntax and Session command; writes `template` (:1278), `expected_mode` (:1281, :1284) and `active_launcher` (:1317..:1431) already declared at :1276, and declares `wl` and `xi` at :1298 (read later by `doctor_check_autostart` and `doctor_check_environment`); zero inline directives.
  - Surfaces: lib/doctor.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"` from :1298 to `run_doctor` target resolution beside `local template="" expected_mode="" active_launcher=""` (:1276); move lib/doctor.sh:1277-1486 (minus the hoisted `local wl=... xi=...` line) into `doctor_check_session` defined before `run_doctor`, and call `doctor_check_session` bare in `run_doctor`. In docs/development.md, add a `doctor_check_session` row to the `lib/doctor.sh` table (caller: `run_doctor`), add `doctor_check_session` alongside `run_doctor` on `diag_record_check` (`lib/doctor.sh`), replace `run_doctor` with `doctor_check_session` on `dotfile_unchanged` (`lib/dotfiles.sh`), `move_aside_cmd` and `perm_fix` (`lib/paths.sh`), and all six `lib/sessions.sh` helpers (`xinitrc_template`, `session_command_exists`, `is_builtin_de_id`, `check_template_syntax`, `check_template_not_self`, `check_session_commands`), and mark this item done.
  - Acceptance: All Wayland, X11, custom-template, shadow, missing-`startx`, unreadable/broken-symlink, syntax/command and user-template drift rows in tests/cases/diagnostics.sh and tests/cases/sessions.sh pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract doctor_check_pam inside lib/doctor.sh
  - Mode: code
  - Rationale: Extracts the largest and most coupled group (372 lines, 11 check names) last, finishing the `run_doctor` check-group split while hoisting only `pam_expected` and `keyring_configured`.
  - Evidence: lib/doctor.sh:1494-1865 (372 lines) emits PAM keyring state, PAM .pacnew, PAM keyring, PAM foreign keyring, PAM keyring module, PAM password-less login, Default keyring, Keyring password, PAM GNOME session type, PAM backup and PAM login; reads 11 shared locals (`json_mode`, `install_cmd`, `update_cmd`, `real_user`, `home_wait`, `dm_wait`, `de`, `saved_de`, `fix_de_arg`, `saved_keyring`, `choices_no_keyring`), writes `pam_expected` (:1505, :1507) and `keyring_configured` (:1620, :1626) read by `doctor_check_boot` (:561, :573), and keeps `builtin_backend` (:1494) local; zero inline directives.
  - Surfaces: lib/doctor.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local pam_expected="" keyring_configured=0` into `run_doctor` before the call; move lib/doctor.sh:1494-1865 into `doctor_check_pam` defined before `run_doctor` (dropping `pam_expected` and `keyring_configured` from :1494 while keeping `pam_record`, `pam_mismatch`, `builtin_backend`, `LOGIN_PATH_*` and `GNOME_PAM_*` local); call `doctor_check_pam` bare in `run_doctor`. In docs/development.md, add a `doctor_check_pam` row to the `lib/doctor.sh` table (caller: `run_doctor`), add `doctor_check_pam` alongside `run_doctor` on `diag_record_check` (`lib/doctor.sh`) and `pam_path_needs_sudo` (`lib/pam.sh`), replace `run_doctor` with `doctor_check_pam` on `pam_has_keyring_rule` (`lib/common.sh`), `login_file_replaced_by_package` and `login_pacnew_logged` (`lib/choices.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), and the nine `lib/pam.sh` helpers (`inspect_login_pam_path`, `read_pam_file`, `pam_passwordless_auth_before_keyring`, `read_pam_state_file`, `pam_lines_to_add`, `builtin_de_keyring_backend`, `pam_restore_hint`, `gnome_pam_restore_cmd`, `keyring_unlock_removed`), update the `run_doctor` table row and mark the `run_doctor` check-group split complete.
  - Acceptance: All PAM state, `.pacnew`, keyring, foreign keyring, missing `.so` module, password-less login, GNOME/KWallet default keyring, Keyring password, GNOME session-type, PAM backup and PAM login rows (plus `doctor_check_boot`'s autologin+PAM keyring warning) in tests/cases/diagnostics.sh and tests/cases/login.sh pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
```

<!-- /dated-record -->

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
  - `run_recover` never runs `sudo` (`run_install_mode` refuses `EUID -eq 0` on live runs). In preview
    (`$2 == 1`), it prints the dry-run header, `copy_dotfiles ... 1`, pending `.lightxdm-new`
    removals, pause-marker removal, attempt-counter clearing and `apply_shell_hook ... 1`.
  - `run_resume_autostart` (`lib/repair.sh`) never runs `sudo` (`run_install_mode` (`install.sh`)
    refuses `EUID -eq 0` on live runs). In preview (`$1 == 1`), it prints `TTY1 auto-start is not paused (...)`
    when no pause marker exists, or `Remove auto-start pause marker:`
    and the `Clear crash-loop attempt counter:` lines (printed by `clear_launch_attempt_counters`
    (`lib/repair.sh`)) from its `clear_launch_attempt_counters 1` call; it changes no dotfile.
  - `run_fix` preview (`$2 == 1`) never prompts for `sudo`: it prints `Nothing to fix ...` or
    `Fix plan for de=... (dry run; no files changed):` covering Xauthority, `run_recover ... 1` /
    `copy_gpg_dotfiles 1` / `apply_shell_hook ... 1`, `PAM probe:` or `configure_pam ... 1` /
    `configure_gnome_session_type ... 1 1`, `Systemd:`, `disable_display_managers 1` /
    `record_and_disable_unit ... 1` and `Display-manager state:`.
  - Live `run_fix` (`$2 == 0`) refuses root in `run_install_mode`, checks ownership via
    `plan_install_owner 0 0` (non-owners skip shared PAM/systemd/DM checks and writes), calls
    `check_root` and `authenticate_sudo "$non_interactive" "$real_user"` only when `need_sudo=1`
    (shared PAM/DM/getty work or probes, or `xauth_chown=1`), re-probes unreadable PAM/DM state
    with `sudo`, applies repairs, and finishes with `run_doctor "" "$target_de"` (`lib/doctor.sh`,
    also called on the live no-op path).
- **Package & lint:** `/usr/share/lightxdm/lib/repair.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `validate_repair_target_de` | `run_recover`, `run_resume_autostart`, `run_fix` | Reads `HOME`; scopes `INSTALL_PENDING_*` local (`SC2034` standalone) when no `--de` is passed and calls `read_install_pending`, `install_de_command` (`lib/choices.sh`) to log a note on a differing unfinished install; writes caller-local `REPAIR_TARGET_DE`, `REPAIR_TEMPLATE` |
| `pause_marker_remedy` | `check_pause_marker_removable`, `doctor_check_autostart` (`lib/doctor.sh`), `print_install_summary` (`install.sh`) | Reads `HOME`, `PERM_FIX` (leaves `PERM_OWNER` via `perm_fix`); writes caller-local `PAUSE_RESUME`, `PAUSE_FIRST` (`PAUSE_FIRST` read outside `lib/repair.sh`, SC2034 standalone) |
| `check_pause_marker_removable` | `run_recover`, `run_resume_autostart`, `fix_inspect_home_dotfiles` | Reads `HOME`; scopes `PAUSE_RESUME`, `PAUSE_FIRST` local |
| `clear_launch_attempt_counters` | `run_recover`, `run_resume_autostart`, `fix_apply_home`, `fix_print_plan` | Uses `user_state_file`, `runtime_attempts_file` (`lib/dotfiles.sh`) and `state_path_is_safe` (`lib/paths.sh`), reading `HOME`, `XDG_STATE_HOME`, `XDG_RUNTIME_DIR` |
| `run_recover` | `run_install_mode` (`install.sh`, `--recover`), `fix_apply_home`, `fix_print_plan`, `tests/cases/diagnostics.sh` | Reads `HOME`, `PATH_ISSUE_AT`; scopes `UPDATE_RUN=0` (for `copy_dotfile`), `REPAIR_*`, `SHELL_HOOK_STATUS_*` local |
| `active_launcher_fails` | `run_resume_autostart`, `fix_inspect_launch_triggers` | Reads `HOME`; calls `check_template_syntax`, `check_session_commands` (`lib/sessions.sh`) |
| `run_resume_autostart` | `run_install_mode` (`install.sh`, `--resume-autostart`) | Reads `HOME`, `XDG_STATE_HOME`, `XDG_RUNTIME_DIR`; scopes `REPAIR_TARGET_DE`, `REPAIR_TEMPLATE` local; never runs `sudo` |
| `inspect_fix_pam_state` | `run_fix` (`$1=1` read-only probe, `$1=0` `sudo` re-probe) | Reads `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`; scopes `LOGIN_PATH_*`, `GNOME_PAM_*` local; writes caller-local `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `FIX_NEED_PAM_PROBE` |
| `fix_collect_extra_dm_units` | `fix_inspect_systemd_state`, `run_fix` | Reads `run_fix`'s `enabled_dms`; appends to its `extra_dm_units`; calls `recorded_dm_units` (`lib/display-managers.sh`) |
| `fix_report_xauthority_advice` | `fix_apply_xauthority`, `fix_print_plan`, `run_fix` | Reads `run_fix`'s `xauth_has_unrepairable`; calls `check_xauthority` (`lib/checks.sh`); always returns 0 |
| `fix_inspect_xauthority` | `run_fix` | Reads `EUID` and `run_fix`'s `expected_mode`, `real_user`; writes its `xauth_*`, `need_xauth_fix` and `XAUTH_*`; calls `resolve_xauthority_file`, `inspect_xauthority_locks`, `xauthority_file_is_owned`, `xauthority_permissions_ok` and `xauthority_can_chown` (`lib/checks.sh`) |
| `fix_inspect_home_paths` | `run_fix` | Reads `HOME`, `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_ADVICE`, `PERM_FIX`; writes `run_fix`'s `gpg_entry`; calls `gpg_autostart_file`, `dotfile_record_file` (`lib/dotfiles.sh`), `perm_fix`, `home_target_parent_is_safe`, `state_path_is_safe`, `check_dotfile_dir_writable` (`lib/paths.sh`), `symlinked_state_remedy` (`lib/choices.sh`) and `script_cmd` (`lib/common.sh`) |
| `fix_inspect_launch_triggers` | `run_fix` | Reads `HOME` and `run_fix`'s `expected_mode`, `preview`; writes its `need_home_recover`, `need_shell_hook`; scopes `SHELL_HOOK_STATUS_*` local; calls `active_launcher_fails` (`lib/repair.sh`), `inspect_shell_hook_status`, `managed_shell_hook_is_current` (`lib/status.sh`), `shell_has_tty1_hook` and `validate_setup_shell` (`lib/shell-hooks.sh`) |
| `fix_inspect_home_dotfiles` | `run_fix` | Reads `HOME`, `PERM_OWNER`, `PERM_FIX` and `run_fix`'s `target_de`, `expected_mode`, `gpg_entry`, `need_home_recover`; writes its `need_home_recover`, `missing_gpg`, `need_clear_attempts`; calls `gpg_helper_file`, `recent_launch_attempts_count` (`lib/dotfiles.sh`), `check_dotfile_copyable`, `perm_fix` (`lib/paths.sh`) and `check_pause_marker_removable` (`lib/repair.sh`) |
| `fix_inspect_systemd_state` | `run_fix` | Reads `DM_STATE_FILE`; writes `run_fix`'s `need_getty_unmask`, `need_getty_enable`, `need_disable_dms`, `need_dm_state_probe`, `enabled_dms`, `extra_dm_units`; calls `tty1_getty_ready` (`lib/common.sh`), `detect_enabled_dms`, `check_dm_record_units`, `check_display_manager_losses` (`lib/display-managers.sh`), `_login_mode_check_state_target` (`lib/login-mode.sh`), `pam_path_needs_sudo` (`lib/pam.sh`) and `fix_collect_extra_dm_units` (`lib/repair.sh`) |
| `fix_apply_home` | `run_fix` | Reads `run_fix`'s `target_de`, `need_home_recover`, `need_shell_hook`, `missing_gpg`, `need_clear_attempts`; calls `run_recover`, `clear_launch_attempt_counters` (`lib/repair.sh`), `copy_gpg_dotfiles` (`lib/dotfiles.sh`), `apply_shell_hook` (`lib/shell-hooks.sh`) and `log` (`lib/common.sh`); never runs `sudo` |
| `fix_apply_xauthority` | `run_fix` | Reads `run_fix`'s `real_user`, `need_xauth_fix`, `xauth_*` and `XAUTH_LOCK_STAMPS`; `clear_xauthority_locks` rewrites its `XAUTH_*`; calls `clear_xauthority_locks`, `xauthority_can_chown`, `xauthority_file_is_owned`, `xauthority_permissions_ok` (`lib/checks.sh`) and `fix_report_xauthority_advice` (`lib/repair.sh`); returns the lock cleanup's status unless it is 0 or 2, and 1 when removing the broken link, `sudo chown` or `chmod` fails |
| `fix_apply_system` | `run_fix` | Reads `run_fix`'s `target_de`, `real_user`, `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `need_getty_unmask`, `need_getty_enable`, `need_disable_dms`, `enabled_dms`, `extra_dm_units`; writes its `need_getty_enable`; calls `configure_pam`, `configure_gnome_session_type` (`lib/pam.sh`), `tty1_getty_ready`, `check_tty1_getty` (`lib/common.sh`), `disable_display_managers` and `record_and_disable_unit` (`lib/display-managers.sh`); returns 1 when either PAM edit, the getty unmask or enable, the `check_tty1_getty` recheck or a display-manager disable fails, and when the unmasked getty is neither ready nor `disabled` |
| `fix_print_plan` | `run_fix` | Reads `LOGIN_FILE`, `DM_STATE_FILE` and 24 of `run_fix`'s locals (listed in the contract below); prints the plan, never runs `sudo`; calls `fix_report_xauthority_advice`, `run_recover`, `clear_launch_attempt_counters` (`lib/repair.sh`), `copy_gpg_dotfiles` (`lib/dotfiles.sh`), `apply_shell_hook` (`lib/shell-hooks.sh`), `configure_pam`, `configure_gnome_session_type` (`lib/pam.sh`), `disable_display_managers` and `record_and_disable_unit` (`lib/display-managers.sh`); returns 1 when the preview of the home recovery, the GPG dotfiles, the shell hook, either PAM edit, the enabled display managers or a recorded unit fails, and 0 otherwise (the status of `clear_launch_attempt_counters` is ignored) |
| `run_fix` | `run_install_mode` (`install.sh`, `--fix`) | Reads `DM_STATE_FILE`, `DESKTOP_USER`, `OWNER_NOTE`, and `main`'s `shared_login` (plus `plan_install_owner` locals); scopes `REPAIR_*`, `UPDATE_RUN=0`, `display_manager_disabled=0`, `FIX_*`, `XAUTH_*` local; calls `fix_collect_extra_dm_units`, `fix_report_xauthority_advice`, `fix_inspect_xauthority`, `fix_inspect_home_paths`, `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles`, `fix_inspect_systemd_state`, `fix_apply_home`, `fix_apply_xauthority`, `fix_apply_system`, `fix_print_plan` and `inspect_fix_pam_state` |

#### `run_fix` phases (complete)

Status: `fix_collect_extra_dm_units`, `fix_report_xauthority_advice`, `fix_inspect_xauthority`,
`fix_inspect_home_paths`, `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles`,
`fix_inspect_systemd_state`, `fix_apply_home`, `fix_apply_xauthority`, `fix_apply_system` and
`fix_print_plan` are in `lib/repair.sh`, called in `run_fix`.
All 11 moves are extracted. Line counts below are from `lib/repair.sh` after Move 11
(`run_fix` had 457 lines before the split), where
`validate_repair_target_de`..`inspect_fix_pam_state` come first, followed
by `fix_collect_extra_dm_units`, `fix_report_xauthority_advice`, `fix_inspect_xauthority`,
`fix_inspect_home_paths`, `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles`,
`fix_inspect_systemd_state`, `fix_apply_home`, `fix_apply_xauthority`, `fix_apply_system`,
`fix_print_plan` and the 91-line `run_fix`.

Splits `run_fix` into two deduplication helpers (`fix_collect_extra_dm_units` and
`fix_report_xauthority_advice`) and nine named phase functions — five read-only inspectors
(`fix_inspect_launch_triggers`, `fix_inspect_home_paths`, `fix_inspect_home_dotfiles`,
`fix_inspect_systemd_state`, `fix_inspect_xauthority`, joining the already-extracted PAM probe
`inspect_fix_pam_state`), the dry-run plan printer (`fix_print_plan`), and three live apply phases
(`fix_apply_xauthority`, `fix_apply_home`, `fix_apply_system`) — kept in `lib/repair.sh` right
before `run_fix` (after `inspect_fix_pam_state`). `run_fix` keeps its prelude
(16 lines), the hoisted shared `local` declarations, the five inspector calls plus the
existing `inspect_fix_pam_state` probe (3 lines), the `need_sudo` calculation
(6 lines), the `preview` wrapper around `fix_print_plan`, the live
no-op path (shrinking from 11 to 7 lines after Move 2), the `sudo` authentication and
re-probe (shrinking from 25 to 19 lines after Move 1), the three apply phase calls, and
the final `run_doctor` verification (4 lines), shrinking `run_fix` from 457 lines to
91 lines.

- **Why kept in `lib/repair.sh`:** Follows the same dynamic-scope pattern as
  [`run_doctor` check groups (complete)](#run_doctor-check-groups-complete),
  [`show_install_status` split (complete)](#show_install_status-split-complete) and the named
  `install_main` phases in [Wave 6 (complete)](#wave-6-complete). Every inspector populates shared
  locals declared in `run_fix`, and `need_sudo`, `fix_print_plan`, the live no-op and `sudo`
  re-probe blocks, and the three apply phases read those locals without re-running probes or
  changing behaviour. Keeping all 11 extracted functions inside `lib/repair.sh` lets both standalone
  `shellcheck lib/repair.sh` and `shellcheck -x -a install.sh` see every declaration, write, and
  read in one file with zero new suppressions, instead of dozens of standalone `SC2154`/`SC2034`
  directives in a second module. It also avoids adding a `lib/` file, a `lint.sh` `scripts=()`
  entry, or fixture updates.
- **Per move (`|| return $?`, `set -e`, reused locals & `check_module_docs`):** Define each helper
  or phase immediately before `run_fix` (moving the block unchanged except for dropping `local` on
  shared outputs hoisted into `run_fix`), hoist its shared outputs into `run_fix` with their exact
  current initializers, and call every phase as `phase || return $?`.
  - **`|| return $?` and `set -e` contract:** In production, `run_install_mode` (`install.sh`)
    invokes `run_fix "$de" "$dry_run" "$non_interactive" || mode_rc=$?`. Being on the left-hand side
    of `||` disables `set -e` for the entire dynamic extent of `run_fix` and every function it calls,
    so a bare phase call that returns non-zero would silently fall through into `sudo` or live
    repairs instead of stopping. Calling every phase as `phase || return $?` propagates any non-zero
    failure immediately (preserving `xauth_lock_rc` from `fix_apply_xauthority` as well as
    `return 1` exits), and also keeps `set -e` uniformly off inside every phase when direct-source
    tests call `run_fix` under `install.sh`'s top-level `set -e` (`run_fix_unowned_cmd`
    (`tests/cases/home-files.sh`)). Wrap `fix_print_plan` in
    `if [[ $preview -eq 1 ]]; then fix_print_plan || return $?; return 0; fi` (matching
    `status_print_json`) and keep `if [[ $shared_login -eq 1 ]]; then fix_inspect_systemd_state || return $?; fi`
    in `run_fix` (see lint suppressions below).
  - **Fall-through exit status & explicit `return 0`:** All five inspectors, `fix_apply_home`,
    `fix_apply_system` and `fix_collect_extra_dm_units` end on `0`-status `if`/`while` compounds,
    and `fix_print_plan` ends with `return 0`. One trap requires an explicit `return 0`:
    the last test of `fix_report_xauthority_advice` (`[[ -n "$xauth_advice" ]] && ...`) fails whenever
    `xauth_has_unrepairable=1` and `check_xauthority` leaves `xauth_advice` empty, so the function ends
    with an explicit `return 0`, pinned by the `xauth-advice-empty` row in `tests/cases/home-files.sh`.
    Its last call is the final statement of `fix_apply_xauthority`, so that `return 0` (matching the
    final `return 0` in `doctor_check_boot` (`lib/doctor.sh`)) guarantees a `0` exit
    on empty advice or `xauth_has_unrepairable=0` at all three call sites and on
    `fix_apply_xauthority`'s fall-through tail.
  - **Reused-name scratch locals:** Five non-shared scratch variables declared in one inspector were
    reused later in pre-split `run_fix` without a second `local`: `fix_dot` (declared in the home-dotfiles block, reused in the home apply block),
    `dm_unit` (declared in the systemd block, reused in the plan printer and the system apply block),
    `dm_state_content` (declared in the systemd block, reused in the sudo re-probe),
    and `getty_state`/`getty_detail` (declared in the systemd block, reused in the system apply block). Move 6 (`fix_inspect_home_dotfiles`)
    added `local fix_dot=""` ahead of its reuse (moved into `fix_apply_home` in Move 8),
    and Move 7 (`fix_inspect_systemd_state`) added the four re-scoped locals: `local dm_state_content=""` in `run_fix`'s
    sudo re-probe (stays in `run_fix`), `local dm_unit=""` for its plan-printer reuse (moved into
    `fix_print_plan` in Move 11) and its system-apply reuse (moved into `fix_apply_system` in Move 10), and
    `local getty_state="" getty_detail=""` for their reuse (moved into `fix_apply_system` in Move 10).
    Likewise, `wl` and `xi` are read only by `fix_inspect_home_dotfiles`, so
    Move 5 left their declaration in `run_fix` and Move 6 took it into `fix_inspect_home_dotfiles` as
    private scratch locals.
  - **`check_module_docs` (`tests/check_repo_integrity.py`):** Every move must add a row for the new
    helper or phase to the `lib/repair.sh` table above (caller: `run_fix`, plus later phase callers
    for the two dedupe helpers) and update the Callers column in `lib/repair.sh` and every other
    `lib/*.sh` table whose helper moves out of `run_fix`.
- **Expected lint suppressions:** **Zero new** standalone or `-x -a` suppressions while all 11
  functions stay in `lib/repair.sh`. Both existing inline directives stay in `run_fix`'s prelude:
  `SC2034` on `UPDATE_RUN`/`display_manager_disabled` and `SC2154` on
  `shared_login`. Keeping the `if [[ $shared_login -eq 1 ]]` guard in `run_fix` around
  `fix_inspect_systemd_state` (matching the other `shared_login` guards in `run_fix`) ensures `shared_login` is never
  referenced above the `SC2154` directive, where standalone `shellcheck lib/repair.sh` would otherwise emit a new
  `SC2154` warning. None of the 11 extracted blocks carries an existing directive.
- **Move order:** The two deduplication helpers first, then the five read-only inspectors (least
  coupled first, with `fix_inspect_systemd_state` last among the inspectors), then the three live
  apply phases, then `fix_print_plan` last (once every plan-producing local is already hoisted):
  1. `fix_collect_extra_dm_units` (**extracted**, 9-line body; originally an identical 8-line loop
     repeated in the systemd inspector and the sudo re-probe of pre-Move-1 `run_fix`; dedupe helper
     for the recorded display-manager unit scan, called in `fix_inspect_systemd_state` and `run_fix`, where
     each caller keeps its `-f && -r`/`cat` + `check_dm_record_units` or
     `sudo test -f`/`sudo cat || return 1` file read) — takes `dm_state_content` in `$1`,
     reads `enabled_dms`, appends to `extra_dm_units`, keeps `dm_unit`/`dm_short` local, hoists 0
     locals, ends on a `0`-status `while` loop.
  2. `fix_report_xauthority_advice` (**extracted**, 9-line body; originally three Xauthority advice
     blocks of 7, 5 and 5 lines in the preview, live no-op and live apply paths of pre-Move-2
     `run_fix`; dedupe helper, called in `fix_apply_xauthority`, `fix_print_plan` and `run_fix`) — takes
     `print` or `log` in `$1` (default `log`), reads `xauth_has_unrepairable`,
     calls `check_xauthority xauth_advice || true`, emits via `printf` or `log`, keeps
     `mode`/`xauth_advice` local, hoists 0 locals, and ends with an explicit `return 0`.
  3. `fix_inspect_xauthority` (**extracted**, 33-line body; originally the 36-line Xauthority block
     of `run_fix`, whose three `local` lines stay there) — smallest, never-failing inspector; reads
     `expected_mode`, `real_user` and `EUID`; outputs and hoists 10 locals (`xauth_file`,
     `xauth_rm_broken`, `xauth_chmod`, `xauth_chown`, `xauth_has_unrepairable`, `need_xauth_fix`,
     `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` — all four
     `XAUTH_*` arrays/scalars stay hoisted in `run_fix` because `clear_xauthority_locks` in
     `fix_apply_xauthority` writes them via `inspect_xauthority_locks` without declaring them
     `local`); 0 private scratch locals.
  4. `fix_inspect_home_paths` (**extracted**, 51-line body; originally the 51-line home-path block
     of `run_fix`) — reads 0 `run_fix` locals (only `HOME`, `PATH_ISSUE_AT`, `PERM_*`); outputs and
     hoists 1 local (`gpg_entry`); keeps 5 private scratch locals (`fix_dir`, `fix_msg`,
     `fix_record`, `fix_record_dir`, `fix_record_parent_rc`).
  5. `fix_inspect_launch_triggers` (**extracted**, 51-line body; originally the 54-line
     launch-trigger block of `run_fix`, whose two `local` lines stay there, `wl`/`xi` until
     Move 6) — reads `expected_mode` and `preview`; outputs and hoists 2 locals
     (`need_home_recover`, `need_shell_hook`); keeps 7 private scratch locals
     (`SHELL_HOOK_STATUS_*` and `trigger_rc`).
  6. `fix_inspect_home_dotfiles` (**extracted**, 54-line body; originally the 53-line home-dotfiles
     block of `run_fix`, plus the `wl`/`xi` line Move 5 left there) — reads `target_de`,
     `expected_mode`, `gpg_entry` and `need_home_recover`; updates `need_home_recover` (already
     hoisted in Move 5) and outputs/hoists 2 locals (`missing_gpg`, `need_clear_attempts`); keeps 7
     private scratch locals (`wl`, `xi`, `active_gpg_helper`, `inactive_gpg_helper`, `fix_dot`,
     `fix_launchers`, `fix_recent_attempts`) and added `local fix_dot=""` in `run_fix` before its
     reuse.
  7. `fix_inspect_systemd_state` (**extracted**, 34-line body; originally the 42-line systemd block
     of `run_fix`, ~35 lines after Move 1; the `if [[ $shared_login -eq 1 ]]` guard stays in
     `run_fix`) — reads 0 `run_fix` locals (uses `DM_STATE_FILE` and calls
     `fix_collect_extra_dm_units`); outputs and hoists 6 locals (`need_getty_unmask`,
     `need_getty_enable`, `need_disable_dms`, `need_dm_state_probe`, `enabled_dms`,
     `extra_dm_units`); keeps 3 private scratch locals (`dm_state_content`, `getty_state`,
     `getty_detail`) and re-scoped `dm_state_content`, `dm_unit`, `getty_state`, `getty_detail` as
     locals in `run_fix` where still used (plan printer, sudo re-probe and system apply blocks).
  8. `fix_apply_home` (**extracted**, 17-line body; originally the 16-line home apply block of
     `run_fix`) — smallest apply phase (no `sudo`); reads `target_de`,
     `need_home_recover`, `need_shell_hook`, `missing_gpg`, `need_clear_attempts` (and dynamic
     `UPDATE_RUN=0`); 0 downstream outputs, 0 hoisted locals; takes `fix_dot` private.
  9. `fix_apply_xauthority` (**extracted**, 23-line body; originally the 27-line Xauthority apply
     block of `run_fix`, 23 lines after Move 2) — reads `need_xauth_fix`,
     `xauth_file`, `XAUTH_LOCK_STAMPS`, `xauth_rm_broken`, `xauth_chmod`, `xauth_chown`,
     `real_user` and `xauth_has_unrepairable` (via `fix_report_xauthority_advice log`);
     `clear_xauthority_locks` transiently overwrites `run_fix`'s `XAUTH_LOCK_*`/`XAUTH_STALE_LOCKS`;
     0 downstream outputs, 0 hoisted locals; keeps `xauth_lock_rc` local and preserves its exit code
     via `fix_apply_xauthority || return $?`.
  10. `fix_apply_system` (**extracted**, 35-line body; originally the 33-line system apply block of
      `run_fix`, 35 lines after Move 7) — reads `target_de`, `real_user`,
      `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `need_getty_unmask`,
      `need_getty_enable`, `need_disable_dms`, `enabled_dms`, `extra_dm_units` (and dynamic
      `UPDATE_RUN=0`, `display_manager_disabled=0`); updates `need_getty_enable` (consumed)
      and `display_manager_disabled` (via `disable_display_managers`), 0 downstream outputs, 0
      hoisted locals; takes `getty_state`, `getty_detail` and `dm_unit` private.
  11. `fix_print_plan` (**extracted**, 59-line body; originally the 64-line body of the
      `if [[ $preview -eq 1 ]]` block of `run_fix`, 59 lines after Move 7; the wrapper stays in
      `run_fix`) — read-only dry-run plan printer reading 24 shared locals plus `LOGIN_FILE` and
      `DM_STATE_FILE` (and dynamic `UPDATE_RUN=0`, `display_manager_disabled=0`); 0 outputs, 0
      hoisted locals; keeps `q_locks` and takes `dm_unit` private.

Fourteen blank separator lines divide `run_fix` into these 15
contiguous slots (plus the two dedupe helpers factored out of the repeated display-manager scan and
Xauthority advice blocks):

| Block / function | Current location | Lines | Outputs written / locals hoisted | Disposition |
| --- | --- | --- | --- | --- |
| `fix_collect_extra_dm_units` | `fix_collect_extra_dm_units` (called in `fix_inspect_systemd_state` and `run_fix`) | 9-line body | Appends enabled recorded units to `extra_dm_units`; hoists 0 | Move 1 (extracted; dedupe helper) |
| `fix_report_xauthority_advice` | `fix_report_xauthority_advice` (called in `fix_apply_xauthority`, `fix_print_plan` and `run_fix`) | 9-line body | None (prints or logs `check_xauthority` advice; explicit `return 0`); hoists 0 | Move 2 (extracted; dedupe helper) |
| `run_fix` prelude | `run_fix` | 16 | Sets `LC_ALL`, `target_de`, `preview`, `non_interactive`, `UPDATE_RUN`, `display_manager_disabled`, `real_user`, `expected_mode` (carries `SC2034`, `SC2154`) | Stays |
| `fix_inspect_launch_triggers` | `fix_inspect_launch_triggers` (called in `run_fix`) | 51-line body | Outputs & hoists `need_home_recover`, `need_shell_hook` | Move 5 (extracted; `\|\| return $?`) |
| `fix_inspect_home_paths` | `fix_inspect_home_paths` (called in `run_fix`) | 51-line body | Outputs & hoists `gpg_entry` | Move 4 (extracted; `\|\| return $?`) |
| `fix_inspect_home_dotfiles` | `fix_inspect_home_dotfiles` (called in `run_fix`) | 54-line body | Updates `need_home_recover`; outputs & hoists `missing_gpg` (array), `need_clear_attempts` | Move 6 (extracted; `\|\| return $?`) |
| `run_fix` PAM probe | `run_fix` | 3 | Declares `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `FIX_NEED_PAM_PROBE`; calls `inspect_fix_pam_state 1` | Stays |
| `fix_inspect_systemd_state` | `fix_inspect_systemd_state` (called in `run_fix`) | 34-line body | Outputs & hoists `need_getty_unmask`, `need_getty_enable`, `need_disable_dms`, `need_dm_state_probe`, `enabled_dms` (array), `extra_dm_units` (array) | Move 7 (extracted; guarded by `shared_login -eq 1`, `\|\| return $?`) |
| `fix_inspect_xauthority` | `fix_inspect_xauthority` (called in `run_fix`) | 33-line body | Outputs & hoists `xauth_file`, `xauth_rm_broken`, `xauth_chmod`, `xauth_chown`, `xauth_has_unrepairable`, `need_xauth_fix`, `XAUTH_LOCK_STAMPS` (array), `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` (array) | Move 3 (extracted; `\|\| return $?`) |
| `run_fix` `need_sudo` | `run_fix` | 6 | Declares and sets `need_sudo` | Stays |
| `fix_print_plan` | `fix_print_plan` (called in `run_fix`) | 59-line body | None (dry-run stdout only; `if [[ $preview -eq 1 ]]` stays in `run_fix`); hoists 0 | Move 11 (extracted; `\|\| return $?`) |
| `run_fix` live no-op path | `run_fix` | 7 | Calls `fix_report_xauthority_advice log` and `run_doctor "" "$target_de"`; returns `$healthy_status` | Stays |
| `run_fix` sudo auth & re-probe | `run_fix` | 19 | Runs `check_root`, `authenticate_sudo`, `inspect_fix_pam_state 0`, and `sudo` DM-state re-probe (calling `fix_collect_extra_dm_units`); updates `FIX_*`, `extra_dm_units`, `need_disable_dms` | Stays |
| `fix_apply_xauthority` | `fix_apply_xauthority` (called in `run_fix`) | 23-line body | None downstream (`clear_xauthority_locks` writes `run_fix`'s `XAUTH_*`; ends on `fix_report_xauthority_advice log`); hoists 0 | Move 9 (extracted; `\|\| return $?`) |
| `fix_apply_home` | `fix_apply_home` (called in `run_fix`) | 17-line body | None (`run_recover`, `copy_gpg_dotfiles`, `clear_launch_attempt_counters`, `apply_shell_hook`); hoists 0 | Move 8 (extracted; `\|\| return $?`) |
| `fix_apply_system` | `fix_apply_system` (called in `run_fix`) | 35-line body | None downstream (updates `need_getty_enable` internally and `display_manager_disabled` via `disable_display_managers`); hoists 0 | Move 10 (extracted; `\|\| return $?`) |
| `run_fix` final `run_doctor` | `run_fix` | 4 | Calls `run_doctor "" "$target_de"` and returns `$doctor_status` | Stays in `run_fix` |

#### `run_fix` dynamic-scope contract

Before the split, `run_fix` held 69 `local` declarations across 66 unique variable names
(`dm_short` twice, `xauth_advice` three times). After Move 11 it holds 40 across 40.
Thirty-three of the original 66 names form the shared dynamic-scope contract (12 already declared in
`run_fix`'s staying blocks — 7 in the prelude, 4 in the PAM probe, 1 in `need_sudo` — plus 21
hoisted into `run_fix` across Moves 3–7). None of the 11 extracted functions declares any of these
33 variables `local`; each declares only its own private scratch locals (covering the remaining 33
unique names across 36 declarations). In addition, `run_fix` itself reads `main`'s `shared_login`
(in the prelude, the PAM probe, and the guard kept in `run_fix`) and passes `main`'s `plan_install_owner`
locals (`install_uid`, `claim_owner`, `claim_pending`, `owner_lock_fd`, `sudo_ready`) through
dynamic scope.

**`fix_print_plan` reads 24 shared locals** (plus `LOGIN_FILE`, `DM_STATE_FILE`, and
dynamically inherited `LC_ALL`, `UPDATE_RUN=0` and `display_manager_disabled=0`):
- Prelude (2): `target_de`, `real_user`.
- `fix_inspect_launch_triggers` (2): `need_home_recover`, `need_shell_hook`.
- `fix_inspect_home_dotfiles` (2): `missing_gpg`, `need_clear_attempts`.
- PAM probe (4): `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`,
  `FIX_NEED_PAM_PROBE`.
- `fix_inspect_systemd_state` (6): `need_getty_unmask`, `need_getty_enable`, `need_disable_dms`,
  `need_dm_state_probe`, `enabled_dms`, `extra_dm_units`.
- `fix_inspect_xauthority` (7): `xauth_file`, `xauth_rm_broken`, `xauth_chmod`, `xauth_chown`,
  `xauth_has_unrepairable` (direct and via `fix_report_xauthority_advice print`),
  `need_xauth_fix`, `XAUTH_STALE_LOCKS`.
- `run_fix` `need_sudo` (1): `need_sudo`.

| Local | Current decl | Writer(s) | Reader(s) |
| --- | --- | --- | --- |
| `LC_ALL` | `run_fix` (`LC_ALL=C`, stays) | `run_fix` prelude | Inherited via dynamic scope by all helpers, phases and subcommands (`fix_inspect_home_dotfiles` also prefixes `LC_ALL=C`) |
| `target_de` | `run_fix` (stays) | `run_fix` prelude | `run_fix` prelude, `fix_inspect_home_dotfiles`, PAM probe, `fix_print_plan`, no-op, sudo re-probe, `fix_apply_home`, `fix_apply_system`, final `run_doctor` |
| `preview` | `run_fix` (stays) | `run_fix` prelude | `run_fix` prelude, `fix_inspect_launch_triggers`, `run_fix` preview wrapper |
| `UPDATE_RUN` | `run_fix` (`UPDATE_RUN=0`, stays; `SC2034`) | `run_fix` prelude | Read via dynamic scope by `copy_gpg_dotfiles` / `copy_dotfile`, `disable_display_managers` and `record_and_disable_unit` (`fix_print_plan`, `fix_apply_home`, `fix_apply_system`) |
| `display_manager_disabled` | `run_fix` (`=0`, stays; `SC2034`) | `run_fix` prelude, `disable_display_managers` (`fix_print_plan`, `fix_apply_system`) | Scoped for `disable_display_managers` (`lib/display-managers.sh`) |
| `real_user` | `run_fix` (stays) | `run_fix` prelude | PAM probe, `fix_inspect_xauthority`, `fix_print_plan`, sudo re-probe, `fix_apply_xauthority`, `fix_apply_system` |
| `expected_mode` | `run_fix` (stays) | `run_fix` prelude | `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles`, `fix_inspect_xauthority` |
| `need_home_recover` | `run_fix` (hoisted in Move 5) | `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles` | `fix_inspect_home_dotfiles`, `fix_print_plan`, no-op, `fix_apply_home` |
| `need_shell_hook` | `run_fix` (hoisted in Move 5) | `fix_inspect_launch_triggers` | `fix_inspect_launch_triggers`, `fix_print_plan`, no-op, `fix_apply_home` |
| `gpg_entry` | `run_fix` (hoisted in Move 4) | `fix_inspect_home_paths` | `fix_inspect_home_paths`, `fix_inspect_home_dotfiles` |
| `missing_gpg` (array) | `run_fix` (hoisted in Move 6) | `fix_inspect_home_dotfiles` | `fix_print_plan`, no-op, `fix_apply_home` |
| `need_clear_attempts` | `run_fix` (hoisted in Move 6) | `fix_inspect_home_dotfiles` | `fix_print_plan`, no-op, `fix_apply_home` |
| `FIX_NEED_PAM_KEYRING` | `run_fix` (stays) | PAM probe (`inspect_fix_pam_state 1`), sudo re-probe (`inspect_fix_pam_state 0`) | `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `FIX_PAM_BACKEND` | `run_fix` (stays) | PAM probe (`inspect_fix_pam_state 1`), sudo re-probe (`inspect_fix_pam_state 0`) | `fix_print_plan`, `fix_apply_system` |
| `FIX_NEED_GNOME_PAM` | `run_fix` (stays) | PAM probe (`inspect_fix_pam_state 1`), sudo re-probe (`inspect_fix_pam_state 0`) | `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `FIX_NEED_PAM_PROBE` | `run_fix` (stays) | PAM probe (`inspect_fix_pam_state 1`), sudo re-probe (`inspect_fix_pam_state 0`) | `need_sudo`, `fix_print_plan`, sudo re-probe |
| `need_getty_unmask` | `run_fix` (hoisted in Move 7) | `fix_inspect_systemd_state` | `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `need_getty_enable` | `run_fix` (hoisted in Move 7) | `fix_inspect_systemd_state`, `fix_apply_system` | `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `need_disable_dms` | `run_fix` (hoisted in Move 7) | `fix_inspect_systemd_state`, sudo re-probe | `fix_inspect_systemd_state`, `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `need_dm_state_probe` | `run_fix` (hoisted in Move 7) | `fix_inspect_systemd_state` | `need_sudo`, `fix_print_plan`, sudo re-probe |
| `enabled_dms` (array) | `run_fix` (hoisted in Move 7) | `fix_inspect_systemd_state` | `fix_inspect_systemd_state`, `fix_collect_extra_dm_units`, `fix_print_plan`, `fix_apply_system` |
| `extra_dm_units` (array) | `run_fix` (hoisted in Move 7) | `fix_inspect_systemd_state`, `fix_collect_extra_dm_units` | `fix_inspect_systemd_state`, `fix_print_plan`, sudo re-probe, `fix_apply_system` |
| `xauth_file` | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` | `fix_inspect_xauthority`, `fix_print_plan`, `fix_apply_xauthority` |
| `xauth_rm_broken` | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` | `fix_inspect_xauthority`, `fix_print_plan`, `fix_apply_xauthority` |
| `xauth_chmod` | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` | `fix_inspect_xauthority`, `fix_print_plan`, `fix_apply_xauthority` |
| `xauth_chown` | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` | `fix_inspect_xauthority`, `need_sudo`, `fix_print_plan`, `fix_apply_xauthority` |
| `xauth_has_unrepairable` | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` | `fix_print_plan`, `fix_report_xauthority_advice` |
| `need_xauth_fix` | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` | `fix_print_plan`, no-op, `fix_apply_xauthority` |
| `XAUTH_LOCK_STAMPS` (array) | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` (`inspect_xauthority_locks`), `fix_apply_xauthority` (`clear_xauthority_locks`) | `fix_apply_xauthority` |
| `XAUTH_LOCK_ADVICE` | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` (`inspect_xauthority_locks`), `fix_apply_xauthority` (`clear_xauthority_locks`) | `fix_inspect_xauthority` (stays hoisted in `run_fix` so `clear_xauthority_locks` never leaks a global) |
| `XAUTH_LOCK_BUSY` | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` (`inspect_xauthority_locks`), `fix_apply_xauthority` (`clear_xauthority_locks`) | `fix_inspect_xauthority` (stays hoisted in `run_fix` so `clear_xauthority_locks` never leaks a global) |
| `XAUTH_STALE_LOCKS` (array) | `run_fix` (hoisted in Move 3) | `fix_inspect_xauthority` (`inspect_xauthority_locks`), `fix_apply_xauthority` (`clear_xauthority_locks`) | `fix_inspect_xauthority`, `fix_print_plan` |
| `need_sudo` | `run_fix` (stays) | `run_fix` `need_sudo` | `fix_print_plan`, no-op, sudo re-probe |

- **Single-phase / private scratch locals not hoisted to `run_fix` (33 unique names across 36
  existing declarations, plus re-scoped locals for reused names):**
  - `run_fix` staying blocks (6 existing + 1 re-scoped in Move 7): `non_interactive` (read
    only), `REPAIR_TARGET_DE`, `REPAIR_TEMPLATE`, `template` (read only),
    `healthy_status`, `doctor_status`, plus `dm_state_content`
    re-scoped inside the sudo re-probe in Move 7.
  - `fix_collect_extra_dm_units` (Move 1): `dm_state_content` (`$1`), `dm_unit`, `dm_short` (declared twice).
  - `fix_report_xauthority_advice` (Move 2): `mode` (`${1:-log}`), `xauth_advice` (declared three times).
  - `fix_inspect_xauthority` (Move 3): none.
  - `fix_inspect_home_paths` (Move 4, 5): `fix_dir`, `fix_msg`, `fix_record`,
    `fix_record_dir`, `fix_record_parent_rc`.
  - `fix_inspect_launch_triggers` (Move 5, 7): `SHELL_HOOK_STATUS_LOGIN_SHELL`,
    `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_PATH`, `SHELL_HOOK_STATUS_DISPLAY`,
    `SHELL_HOOK_STATUS_STATE`, `SHELL_HOOK_STATUS_TEXT`, `trigger_rc`.
  - `fix_inspect_home_dotfiles` (Move 6, 7): `wl`, `xi` (moved from the launch-trigger block), `active_gpg_helper`,
    `inactive_gpg_helper`, `fix_dot`, `fix_launchers`, `fix_recent_attempts`.
  - `fix_inspect_systemd_state` (Move 7, 3): `dm_state_content`, `getty_state`,
    `getty_detail`.
  - `fix_apply_home` (Move 8, 1 re-scoped): `fix_dot` (reused in the home apply block, re-scoped in Move 6 and
    moved here in Move 8).
  - `fix_apply_xauthority` (Move 9, 1): `xauth_lock_rc`.
  - `fix_apply_system` (Move 10, 3 re-scoped): `getty_state`, `getty_detail` (reused in the system apply block),
    `dm_unit` (reused in the system apply block) — all three re-scoped in Move 7 and moved here in Move 10.
  - `fix_print_plan` (Move 11, 1 existing + 1 re-scoped): `q_locks`, `dm_unit` (reused in the plan printer,
    re-scoped in Move 7 and moved here in Move 11).

#### `run_fix` follow-up items

<!-- dated-record: line numbers as of the commit that wrote it -->
This is a dated record: its line numbers are as of the commit that wrote it.

Ordered; one item per move. Line numbers below are from the 862-line `lib/repair.sh`; re-check them
with `rg -n` before implementing each move (every earlier extraction inserts a function above
`run_fix` and shrinks `run_fix`).

```text
- [x] Extract fix_collect_extra_dm_units helper inside lib/repair.sh
  - Mode: code
  - Rationale: Deduplicates the recorded display-manager unit scan loop repeated across `run_fix`'s read-only systemd inspection and post-sudo `DM_STATE_FILE` re-probe before extracting `fix_inspect_systemd_state`.
  - Evidence: lib/repair.sh:596-605 and :762-771 both read `DM_STATE_FILE` into `dm_state_content` and run the identical 8-line `while IFS= read -r dm_unit ... done < <(recorded_dm_units "$dm_state_content")` scan (:598-605 and :764-771) reading `enabled_dms` and appending enabled recorded units to `extra_dm_units`; `:596-597` also feeds `check_dm_record_units "$dm_state_content"` (:607) and pairs with `elif` (:609), while `:762-763` uses `sudo test -f` and `sudo cat || return 1`, so each caller keeps its file read and passes `"$dm_state_content"` as `$1`.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; define `fix_collect_extra_dm_units` before `run_fix` (after `inspect_fix_pam_state` at :403) taking `local dm_state_content="$1" dm_unit="" dm_short=""` and running the :598-605 `while` scan loop against `run_fix`'s `enabled_dms` and `extra_dm_units` (0 hoisted locals; ends on a `0`-status `while` loop); replace :598-605 and :764-771 in `run_fix` with `fix_collect_extra_dm_units "$dm_state_content"` (keeping `dm_unit` and `dm_state_content` on :589 for now because :732, :763 and :852 still use them). In docs/development.md, add a `fix_collect_extra_dm_units` row to the `lib/repair.sh` table (caller: `run_fix`), replace `run_fix` with `fix_collect_extra_dm_units` on `recorded_dm_units` (`lib/display-managers.sh`), and mark this item done.
  - Acceptance: Read-only and post-sudo recorded display-manager scanning (`--fix --dry-run` and live `--fix`), including re-enabled recorded units outside `DM_LIST` and unreadable `DM_STATE_FILE` parent directories, passes unchanged in tests/cases/home-files.sh (:3266-3355), tests/cases/diagnostics.sh (:3499-3522) and tests/cases/packages.sh (:3990-4247); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_report_xauthority_advice helper inside lib/repair.sh
  - Mode: code
  - Rationale: Deduplicates the three repeated Xauthority manual-action advice blocks (`printf` in preview, `log` in live no-op and live apply) and removes the exit-1 tail trap (`[[ -n "$xauth_advice" ]] && log ...`) before extracting `fix_apply_xauthority` and `fix_print_plan`.
  - Evidence: lib/repair.sh:694-700 (preview `printf`), :743-747 (live no-op `log`) and :802-806 (live apply `log`) repeat `if [[ $xauth_has_unrepairable -eq 1 ]]; then local xauth_advice=""; check_xauthority xauth_advice || true; ...; fi`; :746 and :805 exit 1 when `$xauth_advice` is empty, which would abort `fix_apply_xauthority || return $?` once :780-806 moves out.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; define `fix_report_xauthority_advice` before `run_fix` taking `local mode="${1:-log}" xauth_advice=""`, returning `0` early unless `xauth_has_unrepairable -eq 1`, running `check_xauthority xauth_advice || true`, emitting `printf 'Xauthority: manual action needed — %s\n' "$xauth_advice"` when `mode == print` or `log "Xauthority: manual action needed — $xauth_advice"` otherwise when `-n "$xauth_advice"`, and ending with an explicit `return 0` (0 hoisted locals); replace :694-700 with `fix_report_xauthority_advice print` and :743-747 and :802-806 with `fix_report_xauthority_advice log`. In docs/development.md, add a `fix_report_xauthority_advice` row to the `lib/repair.sh` table (caller: `run_fix`), replace `run_fix` with `fix_report_xauthority_advice` on `check_xauthority` (`lib/checks.sh`), and mark this item done.
  - Acceptance: All unrepairable Xauthority advice paths (preview `printf`, live no-op `log` and live repair `log`, including spaces, lock directories, directories, foreign-owner custom paths and symlinks) in tests/cases/home-files.sh (:4315-4489) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_inspect_xauthority inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts the smallest, never-failing read-only inspector first (36 lines, 0 private scratch locals, 0 directives, no reused-name local traps).
  - Evidence: lib/repair.sh:631-666 (36 lines) reads `expected_mode`, `real_user` and `EUID`, writes 10 shared locals (`xauth_file` :631, `xauth_rm_broken`/`xauth_chmod`/`xauth_chown`/`xauth_has_unrepairable`/`need_xauth_fix` :632, and `XAUTH_LOCK_STAMPS`/`XAUTH_LOCK_ADVICE`/`XAUTH_LOCK_BUSY`/`XAUTH_STALE_LOCKS` :633 — all four `XAUTH_*` must stay hoisted in `run_fix` because `clear_xauthority_locks` at :782 overwrites them via `inspect_xauthority_locks`), and ends on a `0`-status `if`/`fi` (:634-666); zero directives.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; keep `local xauth_file=""`, `local xauth_rm_broken=0 xauth_chmod=0 xauth_chown=0 xauth_has_unrepairable=0 need_xauth_fix=0` and `local XAUTH_LOCK_STAMPS=() XAUTH_LOCK_ADVICE="" XAUTH_LOCK_BUSY=0 XAUTH_STALE_LOCKS=()` hoisted in `run_fix`; move lib/repair.sh:634-666 unchanged into `fix_inspect_xauthority` defined before `run_fix`; call `fix_inspect_xauthority || return $?` in `run_fix`. In docs/development.md, add a `fix_inspect_xauthority` row to the `lib/repair.sh` table (caller: `run_fix`), add `fix_inspect_xauthority` alongside `run_fix` on `xauthority_can_chown`, `xauthority_file_is_owned` and `xauthority_permissions_ok` (`lib/checks.sh`, still called in live apply until Move 9), replace `run_fix` with `fix_inspect_xauthority` on `inspect_xauthority_locks` and `resolve_xauthority_file` (`lib/checks.sh`), and mark this item done.
  - Acceptance: All X11 and Wayland Xauthority inspection cases (broken symlinks, stale/busy/orphan locks, chmod, unowned chown via `run_fix_unowned_cmd`, unrepairable dirs/symlinks/non-regular locks, and Wayland no-op) in tests/cases/home-files.sh (:4061-4510) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_inspect_home_paths inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts the 51-line `~/.config`, GPG autostart parent and `installed-dotfiles` safety inspector with zero `run_fix`-local inputs and only one hoisted output (`gpg_entry`).
  - Evidence: lib/repair.sh:478-528 (51 lines) reads `HOME`, `PATH_ISSUE_AT` and `PERM_*` (0 `run_fix` locals), sets `gpg_entry` (:478-479, read downstream at :540 and :558), keeps `fix_dir`, `fix_msg`, `fix_record`, `fix_record_dir` and `fix_record_parent_rc` private, returns 1 on every unsafe/unsearchable/unreadable path, and ends on a `0`-status `if`/`elif`/`fi` (:506-528); zero directives.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local gpg_entry=""` into `run_fix`; move lib/repair.sh:478-528 into `fix_inspect_home_paths` defined before `run_fix` (dropping `gpg_entry` from :478 while keeping `fix_dir`, `fix_msg`, `fix_record`, `fix_record_dir` and `fix_record_parent_rc` local); call `fix_inspect_home_paths || return $?` in `run_fix`. In docs/development.md, add a `fix_inspect_home_paths` row to the `lib/repair.sh` table (caller: `run_fix`), add `fix_inspect_home_paths` alongside `run_fix` on `perm_fix` (`lib/paths.sh`, still called at :542 until Move 6), replace `run_fix` with `fix_inspect_home_paths` on `symlinked_state_remedy` (`lib/choices.sh`), `script_cmd` (`lib/common.sh`), `dotfile_record_file` and `gpg_autostart_file` (`lib/dotfiles.sh`), and `check_dotfile_dir_writable`, `home_target_parent_is_safe` and `state_path_is_safe` (`lib/paths.sh`), and mark this item done.
  - Acceptance: Unsafe/unsearchable `~/.config`, `~/.config/lightxdm`, autostart directory and symlinked/non-directory/unsearchable/unreadable `installed-dotfiles` refusals before sudo in tests/cases/home-files.sh (:3802-4010) and tests/cases/diagnostics.sh (:7171-7775, :8760-8915) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_inspect_launch_triggers inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts active-launcher, login-shell TTY1 hook and pause-marker detection (53 lines excluding `:424` `wl`/`xi`) with only two hoisted outputs (`need_home_recover`, `need_shell_hook`).
  - Evidence: lib/repair.sh:423-476 (54 lines; :424 `wl`/`xi` is read only at :536-537 and stays in `run_fix` until Move 6) reads `expected_mode`, `preview` and `HOME`, outputs `need_home_recover` (:423,:426,:436,:440,:447,:471) and `need_shell_hook` (:423,:458,:463), keeps `SHELL_HOOK_STATUS_*` (:428-429) and `trigger_rc` (:438) private, returns 1 on ambiguous/outside-home/invalid hooks, and ends on a `0`-status `if`/`fi` (:474-476); zero directives.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local need_home_recover=0 need_shell_hook=""` into `run_fix` (leaving `local wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"` from :424 in `run_fix` until Move 6); move lib/repair.sh:426-476 into `fix_inspect_launch_triggers` defined before `run_fix` (keeping `SHELL_HOOK_STATUS_*` and `trigger_rc` local); call `fix_inspect_launch_triggers || return $?` in `run_fix`. In docs/development.md, add a `fix_inspect_launch_triggers` row to the `lib/repair.sh` table (caller: `run_fix`), replace `run_fix` with `fix_inspect_launch_triggers` on `active_launcher_fails` (`lib/repair.sh`), `shell_has_tty1_hook` and `validate_setup_shell` (`lib/shell-hooks.sh`), and `inspect_shell_hook_status` and `managed_shell_hook_is_current` (`lib/status.sh`), and mark this item done.
  - Acceptance: Active launcher, bash/unknown/zsh/fish shell-hook detection (healthy, outdated, malformed, symlinked, outside-home, ambiguous), dangling vs active `no-autostart` pause marker and pre-sudo refusals in tests/cases/home-files.sh (:3075-3150, :3690-3756) and tests/cases/diagnostics.sh (:1772-1875) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_inspect_home_dotfiles inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts dotfile readability/syntax/missing-GPG inspection, pause-marker removability pre-check and launch-attempt counting (53 lines plus `:424` `wl`/`xi`), pulling `wl`/`xi` private out of `run_fix` and hoisting only `missing_gpg` and `need_clear_attempts`.
  - Evidence: lib/repair.sh:530-582 (53 lines) plus :424 (`wl`, `xi`, read only at :536-537) reads `target_de`, `expected_mode`, `gpg_entry` and `need_home_recover`, updates `need_home_recover` (:560,:569), outputs `missing_gpg` (:530,:563) and `need_clear_attempts` (:576,:580), keeps `wl`, `xi`, `active_gpg_helper`, `inactive_gpg_helper`, `fix_dot`, `fix_launchers` and `fix_recent_attempts` private, and ends on a `0`-status `if`/`fi` (:577-582); `fix_dot` from :536 is also reused as a loop variable at :811.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local missing_gpg=() need_clear_attempts=0` into `run_fix`; move `local wl="$HOME/.wayland-session" xi="$HOME/.xinitrc"` (:424) and lib/repair.sh:530-582 into `fix_inspect_home_dotfiles` defined before `run_fix` (dropping `missing_gpg=()` from :530 and `need_clear_attempts=0` from :576 while keeping `active_gpg_helper`, `inactive_gpg_helper`, `fix_dot`, `fix_launchers` and `fix_recent_attempts` local); add `local fix_dot=""` in `run_fix` ahead of :811 so `fix_dot` never becomes global before Move 8; call `fix_inspect_home_dotfiles || return $?` in `run_fix`. In docs/development.md, add a `fix_inspect_home_dotfiles` row to the `lib/repair.sh` table (caller: `run_fix`), replace `run_fix` with `fix_inspect_home_dotfiles` on `gpg_helper_file` and `recent_launch_attempts_count` (`lib/dotfiles.sh`), `check_dotfile_copyable` and `perm_fix` (`lib/paths.sh`), and `check_pause_marker_removable` (`lib/repair.sh`), and mark this item done.
  - Acceptance: Missing GPG helper/autostart files, broken helper/`.bash_profile` symlinks, syntax-broken active/inactive helpers, Wayland ignoring `~/.xinitrc`, non-removable pause markers and recent/runtime launch-attempt detection in tests/cases/home-files.sh (:3757-4060) and tests/cases/diagnostics.sh (:8760-8915, :9391-9511) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_inspect_systemd_state inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts the last read-only inspector (display-manager detection, `DM_STATE_FILE` pre-probe and `getty@tty1.service` inspection, ~35 lines post-Move-1) while keeping `shared_login` guarded in `run_fix` so standalone ShellCheck needs zero new `SC2154` suppressions.
  - Evidence: lib/repair.sh:588-629 (42 lines, ~35 after Move 1 replaces :598-605 with `fix_collect_extra_dm_units`) checks `shared_login -eq 1` and `systemctl`, outputs `need_getty_unmask`, `need_getty_enable`, `need_disable_dms`, `need_dm_state_probe` (:588), `enabled_dms` and `extra_dm_units` (:589), and keeps `dm_state_content`, `getty_state` and `getty_detail` private; :589's `dm_unit`/`dm_state_content` and :616's `getty_state`/`getty_detail` are also reused at :732, :763, :834 and :852.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; hoist `local need_getty_unmask=0 need_getty_enable=0 need_disable_dms=0 need_dm_state_probe=0` and `local enabled_dms=() extra_dm_units=()` into `run_fix`; move the body inside `shared_login -eq 1` (lib/repair.sh:590-629 wrapped in `if command -v systemctl >/dev/null 2>&1; then ... fi`, keeping `dm_state_content`, `getty_state` and `getty_detail` local) into `fix_inspect_systemd_state` defined before `run_fix`; call `if [[ $shared_login -eq 1 ]]; then fix_inspect_systemd_state || return $?; fi` in `run_fix` (keeping `shared_login` strictly below :415's `SC2154`); add `local dm_state_content=""` in `run_fix`'s sudo re-probe (:763), `local dm_unit=""` for :732 (until Move 11) and :852 (until Move 10), and `local getty_state="" getty_detail=""` for :834 (until Move 10). In docs/development.md, add a `fix_inspect_systemd_state` row to the `lib/repair.sh` table (caller: `run_fix`), add `fix_inspect_systemd_state` alongside `run_fix` on `tty1_getty_ready` (`lib/common.sh`, still called at :834 until Move 10), `check_display_manager_losses` (`lib/display-managers.sh`, also called at :773), `_login_mode_check_state_target` (`lib/login-mode.sh`, also called at :761) and `fix_collect_extra_dm_units` (`lib/repair.sh`, also called at :764), replace `run_fix` with `fix_inspect_systemd_state` on `check_dm_record_units` and `detect_enabled_dms` (`lib/display-managers.sh`) and `pam_path_needs_sudo` (`lib/pam.sh`), and mark this item done.
  - Acceptance: Enabled display managers, invalid/unreadable/directory `DM_STATE_FILE` paths, `need_dm_state_probe`, masked/disabled/missing `getty@tty1.service` and non-owner (`shared_login == 0`) skips in tests/cases/home-files.sh (:3151-3189, :3254-3385), tests/cases/diagnostics.sh (:3359-3540) and tests/cases/packages.sh (:3796-4247) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_apply_home inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts the smallest live apply phase first (16 lines, no `sudo`, 0 hoisted locals, 0 downstream outputs) and moves Move 6's temporary `fix_dot` local out of `run_fix`.
  - Evidence: lib/repair.sh:808-823 (16 lines) reads `need_home_recover`, `target_de`, `need_shell_hook`, `missing_gpg`, `need_clear_attempts` (and dynamic `UPDATE_RUN=0`), runs `run_recover` or restores `missing_gpg`, clears launch-attempt counters and applies the shell hook, keeps `fix_dot` private, and ends on a `0`-status `if`/`else`/`fi`; zero directives.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; move lib/repair.sh:808-823 (with `local fix_dot=""` from Move 6) into `fix_apply_home` defined before `run_fix` (0 hoisted locals); call `fix_apply_home || return $?` in `run_fix`. In docs/development.md, add a `fix_apply_home` row to the `lib/repair.sh` table (caller: `run_fix`), add `fix_apply_home` alongside `run_fix` on `copy_gpg_dotfiles` (`lib/dotfiles.sh`), `clear_launch_attempt_counters` and `run_recover` (`lib/repair.sh`), and `apply_shell_hook` (`lib/shell-hooks.sh`) (all four still called in `fix_print_plan` until Move 11), and mark this item done.
  - Acceptance: Live home recovery, individual GPG dotfile restoration preserving edited launchers, launch-attempt counter clearing and non-bash shell-hook updates in tests/cases/home-files.sh (:3104-3150, :3701-3800) and tests/cases/diagnostics.sh (:9391-9511) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_apply_xauthority inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts the live Xauthority lock-cleanup, broken-symlink removal, `sudo chown` and `chmod 600` phase (~23 lines post-Move-2, 0 hoisted locals, 0 downstream outputs) while preserving `xauth_lock_rc` propagation via `|| return $?`.
  - Evidence: lib/repair.sh:780-806 (27 lines; ~23 after Move 2 replaces :802-806 with `fix_report_xauthority_advice log`) reads `need_xauth_fix`, `xauth_file`, `XAUTH_LOCK_STAMPS`, `xauth_rm_broken`, `xauth_chmod`, `xauth_chown`, `real_user` and `xauth_has_unrepairable`, keeps `xauth_lock_rc` (:780) private, returns `"$xauth_lock_rc"` (:787) or `1` (:790,:795,:799) on failure, and ends on `fix_report_xauthority_advice log` (guaranteed exit `0`); zero directives.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; move lib/repair.sh:780-806 (post-Move-2) unchanged into `fix_apply_xauthority` defined before `run_fix` (keeping `local xauth_lock_rc=0`; 0 hoisted locals); call `fix_apply_xauthority || return $?` in `run_fix`. In docs/development.md, add a `fix_apply_xauthority` row to the `lib/repair.sh` table (caller: `run_fix`), add `fix_apply_xauthority` alongside `run_fix` on `fix_report_xauthority_advice` (`lib/repair.sh`), replace `run_fix` with `fix_apply_xauthority` on `clear_xauthority_locks`, `xauthority_can_chown`, `xauthority_file_is_owned` and `xauthority_permissions_ok` (`lib/checks.sh`), and mark this item done.
  - Acceptance: Live Xauthority lock clearing (stale, busy, changed-during-sudo, orphan), broken-symlink removal, `chmod 600`, unowned `sudo chown` (`run_fix_unowned_cmd`) and manual-action logging in tests/cases/home-files.sh (:4061-4510) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_apply_system inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts the live PAM, `getty@tty1.service` unmask/enable and display-manager disable phase (33 lines, 0 hoisted locals, 0 downstream outputs), pulling Move 7's temporary `getty_state`, `getty_detail` and live `dm_unit` locals out of `run_fix`.
  - Evidence: lib/repair.sh:825-857 (33 lines) reads `target_de`, `real_user`, `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `need_getty_unmask`, `need_getty_enable`, `need_disable_dms`, `enabled_dms`, `extra_dm_units` (and dynamic `UPDATE_RUN=0`, `display_manager_disabled=0`), updates `need_getty_enable=1` (:839, consumed at :842) and `display_manager_disabled` (via `disable_display_managers`), keeps `getty_state`, `getty_detail` and `dm_unit` private, and ends on a `0`-status `if`/`fi` (:846-857); zero directives.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; move lib/repair.sh:825-857 (with `local getty_state="" getty_detail="" dm_unit=""` from Move 7) into `fix_apply_system` defined before `run_fix` (0 hoisted locals); call `fix_apply_system || return $?` in `run_fix`. In docs/development.md, add a `fix_apply_system` row to the `lib/repair.sh` table (caller: `run_fix`), add `fix_apply_system` alongside `run_fix` on `disable_display_managers` and `record_and_disable_unit` (`lib/display-managers.sh`) and `configure_gnome_session_type` and `configure_pam` (`lib/pam.sh`) (all four still called in `fix_print_plan` until Move 11), replace `run_fix` with `fix_apply_system` on `check_tty1_getty` and `tty1_getty_ready` (`lib/common.sh`), and mark this item done.
  - Acceptance: Live PAM keyring/GNOME session-type fixes, password-less PAM warnings, `getty@tty1.service` unmask/enable/missing-unit handling and display-manager + recorded extra-unit disabling in tests/cases/home-files.sh (:3151-3253, :3266-3355, :3427-3689, :4517-4570), tests/cases/diagnostics.sh (:9740-10190) and tests/cases/packages.sh (:3990-4247) pass unchanged; zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract fix_print_plan inside lib/repair.sh
  - Mode: code
  - Rationale: Extracts the dry-run plan printer last (~58-line body post-Move-2, 0 hoisted locals, 0 outputs, reading all 24 plan locals), finishing the `run_fix` named-phase split and dropping Move 7's last temporary `dm_unit` local from `run_fix`.
  - Evidence: lib/repair.sh:675-740 (66 lines; 64-line body :676-739, ~58 after Move 2 replaces :694-700 with `fix_report_xauthority_advice print`; `if [[ $preview -eq 1 ]]` :675 and `fi` :740 stay in `run_fix`) reads 24 shared locals plus `LOGIN_FILE` and `DM_STATE_FILE`, keeps `q_locks` (:690) and `dm_unit` (:732) private, and ends with `return 0` (:739); zero directives.
  - Surfaces: lib/repair.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Re-check line numbers; move lib/repair.sh:676-739 (post-Move-2, with `local dm_unit=""` from Move 7 and `local q_locks=""` at :690) into `fix_print_plan` defined before `run_fix` (0 hoisted locals); keep `if [[ $preview -eq 1 ]]; then fix_print_plan || return $?; return 0; fi` in `run_fix`. In docs/development.md, add a `fix_print_plan` row to the `lib/repair.sh` table (caller: `run_fix`), add `fix_print_plan` alongside `run_fix` and `fix_apply_xauthority` on `fix_report_xauthority_advice` (`lib/repair.sh`), replace `run_fix` with `fix_print_plan` on `disable_display_managers` and `record_and_disable_unit` (`lib/display-managers.sh`), `copy_gpg_dotfiles` (`lib/dotfiles.sh`), `configure_gnome_session_type` and `configure_pam` (`lib/pam.sh`), `clear_launch_attempt_counters` and `run_recover` (`lib/repair.sh`), and `apply_shell_hook` (`lib/shell-hooks.sh`), update the `run_fix` table row, and mark the `run_fix` named-phase split complete.
  - Acceptance: Byte-identical stdout, stderr and exit codes across all `--fix --dry-run` healthy, Xauthority, home, GPG, launch-attempt, shell-hook, PAM/PAM-probe, getty, display-manager and DM-state-probe cases in tests/cases/home-files.sh (:3075-4570), tests/cases/diagnostics.sh (:1772-1875, :3359-3540, :9391-9511, :9740-10190, :11637-11945) and tests/cases/packages.sh (:3796-4247); zero new ShellCheck suppressions; lint.sh and check_repo_integrity.py pass.
  - Verification: bash tests/run.sh && bash lint.sh
```

<!-- /dated-record -->

### `lib/uninstall-home.sh` (extracted: uninstall target-home cleanup)

- **Source point:** `uninstall.sh`, after `lib/common.sh`, entry-script settings (`SCRIPT_DIR`,
  `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` hoisted above the source line, `DRY_*` preview globals),
  the preview collectors (`dry_action`, `dry_warn_err`, `dry_warn_out`, `dry_note`,
  `append_dry_dotfile_json`, `append_dry_shell_hook_json`, `append_dry_state_file_json`),
  and `path_needs_sudo`, and before the `lib/uninstall-pam.sh`,
  `lib/uninstall-display-managers.sh` and `lib/uninstall-preview.sh` source lines,
  `shared_login_state_present` and `main`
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
  `DRY_STATE_DIR_REMOVE` read by `preview_uninstall` in `lib/uninstall-preview.sh` carry `SC2034`
  standalone. On an early shared-rollback stop (`preview_dm_state_blocked`,
  `preview_pam_needs_review`, `preview_autologin_refused`), `preview_keep_home_state` in
  `lib/uninstall-preview.sh` still calls `resolve_uninstall_state_dir "$TARGET_HOME"` to set
  `DRY_STATE_DIR` and `DRY_STATE_DIR_STATUS=kept`.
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
| `files_match` | `matches_lightxdm_template`, `tests/cases/install-options.sh` | None |
| `normalize_home_path` | `target_home_is_safe`, `home_dir_is_safe`, `save_edited_dotfile`, `recorded_dotfile_sum`, `matches_lightxdm_template`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `main` (`uninstall.sh`) | None |
| `target_home_is_safe` | `home_dir_is_safe`, `recorded_dotfile_sum`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `tests/cases/state-and-owner.sh` | Reads `TARGET_HOME` |
| `home_dir_is_safe` | `home_parent_is_safe`, `matches_lightxdm_template`, `tests/cases/state-and-owner.sh` | Reads `TARGET_HOME`, `EUID` |
| `home_parent_is_safe` | `save_edited_dotfile`, `resolve_uninstall_dotfile`, `cleanup_shell_hooks`, `tests/cases/state-and-owner.sh` | None (via `home_dir_is_safe`) |
| `next_edited_dotfile_dest` | `save_edited_dotfile` | None |
| `save_edited_dotfile` | `cleanup_home_dotfiles`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`) and `main` (`uninstall.sh`, for `POLKIT_RULE`) | Reads `TARGET_HOME`; writes `DRY_LAST_EDITED_DEST`; calls `dry_action` |
| `recorded_dotfile_sum` | `matches_lightxdm_template`, `tests/cases/state-and-owner.sh` | Reads `TARGET_HOME`; scopes `state_dir`, `saved_state_home` local |
| `resolve_uninstall_dotfile` | `recorded_dotfile_sum`, `matches_lightxdm_template`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir` | Writes caller variable named in `$3` (`printf -v`); overrides `TARGET_HOME=/` for absolute paths |
| `past_lightxdm_template_status` | `matches_lightxdm_template`, `cleanup_home_dotfiles` | Uses `is_past_lightxdm_template` (`lib/common.sh`, reads `SCRIPT_DIR`) |
| `matches_lightxdm_template` | `cleanup_home_dotfiles`, `tests/cases/install-options.sh`, `tests/cases/state-and-owner.sh` | Reads `TARGET_HOME`, `SCRIPT_DIR` |
| `is_safe_rel_hook_path` | `cleanup_shell_hooks`, `cleanup_home_dotfiles` | None |
| `resolve_home_subpath` | `resolve_uninstall_state_dir`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `tests/cases/rollback-guards.sh` | None; rejects empty, relative, multiline (embedded newline before `IFS=/ read`), `..`, and out-of-home paths quietly without resolving symlinks |
| `resolve_uninstall_state_dir` | `recorded_dotfile_sum`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `preview_keep_home_state` (`lib/uninstall-preview.sh`) | Reads `XDG_STATE_HOME`; writes caller-local `state_dir`, `saved_state_home` |
| `dry_caller_is_unprivileged` | `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir` | Reads `DRY_CALLER_IS_ROOT`, `EUID` |
| `cleanup_shell_hooks` (with nested `_add_shell_hook_rel`) | `cleanup_home_dotfiles` | Reads `TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); writes caller-local `hook_record_status` and `DRY_NEEDS_ROOT`; calls `dry_action`, `dry_warn_err`, `append_dry_shell_hook_json`, `append_dry_state_file_json` |
| `cleanup_home_dotfiles` (with nested `_dotfile_compare_failed`, `_dotfile_needs_root`, `_dotfile_backup_compare_failed`) | `preview_home_dotfiles` (`1 --with-state`), `uninstall_home` (`0 --with-state`), `tests/cases/uninstall.sh`, `tests/cases/install-options.sh`, `tests/cases/options-rollback.sh`, `tests/cases/rollback-guards.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/home-files.sh` | Reads `TARGET_HOME`, `XDG_CONFIG_HOME`, `DRY_LAST_EDITED_DEST` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); writes `DRY_NEEDS_ROOT`, `DRY_LAST_EDITED_DEST`; scopes `state_dir`, `saved_state_home`, `hook_record_status` local; calls `dry_action`, `dry_warn_err`, `append_dry_dotfile_json`, `append_dry_state_file_json` |
| `cleanup_home_state_dir` | `cleanup_home_dotfiles` (`--with-state`), `tests/cases/options-rollback.sh`, `tests/cases/state-and-owner.sh` | Reads `TARGET_HOME` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); scopes `saved_state_home` local; writes `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_NEEDS_ROOT` (`SC2034` standalone); calls `dry_action`, `dry_warn_err`, `append_dry_state_file_json` |
| `write_dry_home_state` | `preview_home_dotfiles` (inside child shell), `tests/cases/rollback-guards.sh` | Reads `DRY_NEEDS_ROOT`, `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_ACTIONS`, `DRY_WARNINGS`, `DRY_NOTES`, `DRY_DOTFILE_JSON`, `DRY_SHELL_HOOK_JSON`, `DRY_STATE_FILE_JSON` (carries `SC2317,SC2329` standalone) |
| `read_dry_home_state` | `preview_home_dotfiles`, `tests/cases/rollback-guards.sh` | Writes caller-local `dry_home_state_complete` and `DRY_NEEDS_ROOT`, `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_ACTIONS`, `DRY_WARNINGS`, `DRY_NOTES`, `DRY_DOTFILE_JSON`, `DRY_SHELL_HOOK_JSON`, `DRY_STATE_FILE_JSON` |
| `run_in_target_home` | `uninstall_home`, `preview_home_dotfiles` | Reads caller-local `target_uid`, `target_gid` (`SC2154` standalone), `EUID`, `SCRIPT_DIR`, `PATH`, `TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME` |
| `uninstall_home` | `main` (`uninstall.sh`, non-owner and owner live paths), `tests/cases/install-options.sh`, `tests/cases/state-and-owner.sh` | Delegates to `run_in_target_home` (carries `SC2016`) |
| `preview_home_dotfiles` | `preview_uninstall` (`lib/uninstall-preview.sh`) | Reads `EUID`, `DRY_RUN_JSON`, caller-local `target_uid` (`SC2154` standalone); scopes `dry_home_state_complete` local; calls `cleanup_home_dotfiles`, `run_in_target_home`, `write_dry_home_state` (in child), `read_dry_home_state`, `dry_warn_err` (carries `SC2016`) |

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
  `lib/dotfiles.sh`).
- **Preview outputs & privileges:** Never runs `sudo` (`run_install_mode` refuses `EUID -eq 0` on live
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
| `shell_hook_record_file` | `record_shell_hook`, `record_shell_hook_or_warn`, `unrecord_shell_hooks`, `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` | None (via `user_state_file` in `lib/dotfiles.sh`, reading `XDG_STATE_HOME`, `HOME`) |
| `record_shell_hook` | `record_shell_hook_or_warn`, `tests/cases/state-and-owner.sh` | None (uses `state_path_is_safe` in `lib/paths.sh`, `remember_state_home`, `read_record_lines`, `ensure_user_state_dir` in `lib/dotfiles.sh`, `symlinked_state_remedy` in `lib/choices.sh`) |
| `record_shell_hook_or_warn` | `refresh_managed_shell_hooks_on_update`, `apply_shell_hook` | None (wraps `record_shell_hook`; on failure calls `shell_hook_record_file`, `check_dotfile_dir_writable` in `lib/paths.sh`, `log` in `lib/common.sh`) |
| `unrecord_shell_hooks` | `apply_shell_hook` (`remove`) | None (uses `state_path_is_safe` in `lib/paths.sh`) |
| `shell_has_tty1_hook` | `doctor_check_login_hooks` (`lib/doctor.sh`), `fix_inspect_launch_triggers` (`lib/repair.sh`) | Reads `HOME`; calls `shell_file_has_trigger` (`lib/status.sh`) |
| `print_shell_snippet` | `run_install_mode` (`install.sh`, `--shell-snippet`), `refresh_managed_shell_hooks_on_update`, `apply_shell_hook`, `shell_file_has_trigger` and `managed_shell_hook_is_current` (`lib/status.sh`) | Reads `SCRIPT_DIR` |
| `resolve_setup_shell` | `validate_setup_shell`, `apply_shell_hook`, `apply_install` (`install.sh`), `run_recover` (`lib/repair.sh`) | None (uses `desktop_user` in `lib/owner.sh`) |
| `check_shell_hook_path_safe` | `_validate_shell_hook_remove_candidates`, `validate_setup_shell`, `apply_shell_hook` | None (wraps `_check_home_relpath_safe` in `install.sh`, reading `HOME`) |
| `check_shell_hook_markers` | `_validate_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update`, `apply_shell_hook`, `shell_hook_file_state` (`lib/status.sh`) | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (wraps `_check_fenced_block_markers` in `install.sh`) |
| `_is_safe_shell_hook_relpath` | `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` | None |
| `_collect_shell_hook_remove_candidates` (with nested `_add_remove_hook_candidate`) | `validate_setup_shell`, `apply_shell_hook` (`remove`) | Reads `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`; writes caller-local `_SHELL_HOOK_REMOVE_RELS`, `_SHELL_HOOK_REMOVE_RECORD_FILE`, `_SHELL_HOOK_REMOVE_RECORD_PRESENT`; calls `symlinked_state_remedy` (`lib/choices.sh`) |
| `_validate_shell_hook_remove_candidates` | `validate_setup_shell`, `apply_shell_hook` (`remove`) | Reads `HOME`, caller-local `_SHELL_HOOK_REMOVE_*`; calls `pam_resolve_probe_dir` (`lib/pam.sh`), `check_dotfile_dir_writable` (`lib/paths.sh`) |
| `validate_setup_shell` | `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `install_main`, `doctor_check_login_hooks` (`lib/doctor.sh`), `run_recover` and `fix_inspect_launch_triggers` (`lib/repair.sh`), `tests/cases/diagnostics.sh` | Reads `HOME`; scopes `_SHELL_HOOK_REMOVE_*` local; calls `shell_hook_file_state` (`lib/status.sh`) |
| `_write_managed_shell_hook_block` | `refresh_managed_shell_hooks_on_update`, `apply_shell_hook` | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (wraps `_write_managed_fenced_block` in `install.sh`) |
| `_infer_managed_shell_hook_kind` | `refresh_managed_shell_hooks_on_update` | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` |
| `refresh_managed_shell_hooks_on_update` (with nested `_add_update_hook_candidate`) | `preview_install`, `apply_install` (`install.sh`, `--update`) | Reads `HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`; calls `desktop_user` (`lib/owner.sh`), `state_path_is_safe` (`lib/paths.sh`), `symlinked_state_remedy` (`lib/choices.sh`) and `managed_shell_hook_is_current` (`lib/status.sh`) |
| `apply_shell_hook` | `run_install_mode` (`install.sh`, standalone `--setup-shell`), `install_main` (`install.sh`, combined preview), `apply_install` (`install.sh`, combined live install), `run_recover`, `fix_apply_home` and `fix_print_plan` (`lib/repair.sh`), `tests/cases/state-and-owner.sh`, `tests/cases/login.sh` | Reads `HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`; scopes `_SHELL_HOOK_REMOVE_*` local; calls `shell_hook_file_state` (`lib/status.sh`) |

### `lib/gpg.sh` (extracted: GPG pinentry and agent configuration)

- **Source point:** `install.sh`, where `_gpg_conf_relpath`..`apply_gpg_setup` stood — immediately
  after `lib/shell-hooks.sh` and `GPG_CONF_BEGIN`/`GPG_CONF_END` (kept in `install.sh`), and before
  `lib/login-mode.sh`. The shared path and fenced-block helpers (`_normalize_abs_dir_path`,
  `_resolve_env_shell_hook_relpath`, `_check_home_relpath_safe`, `_check_fenced_block_markers`,
  `_write_managed_fenced_block`) stay in `install.sh` so `lib/gpg.sh`, `lib/shell-hooks.sh`,
  `lib/status.sh` and `gpg_autostart_file` share them without duplicating helpers across modules.
- **Entry-script settings & constants:** `GPG_CONF_BEGIN`, `GPG_CONF_END`, `LOGIN_FILE`,
  `PAM_KEYRING_STATE`, `HOME_LINK_SESSION_HOME`, `HOME_LINK_SESSION_GNUPGHOME` (set by
  `follow_home_link` in `lib/paths.sh`); env overrides `HOME`, `GNUPGHOME`, `PINENTRY_GNOME_BIN`,
  `PINENTRY_QT_BIN` (plus `XDG_STATE_HOME` via `read_install_choices` in `lib/choices.sh`).
- **Preview outputs & privileges:** Never runs `sudo` (`run_install_mode` refuses `EUID -eq 0` on live
  standalone `--setup-gpg`). `validate_setup_gpg` inspects the target `gpg-agent.conf` and populates
  the caller's associative array (`local -A gpg_edit=()` in `install_main`) via nameref before a
  combined install writes or invokes `sudo`, saving `checked_sum` for `apply_gpg_setup` to
  re-verify. In preview (`$2 == 1`), `apply_gpg_setup` prints planned `GPG configuration ...` lines
  without writing or reloading `gpg-agent`; live runs (`$2 == 0`) create `$GNUPGHOME` with mode
  `0700` when absent, atomically write `gpg-agent.conf` with mode `0600` (preserving reference mode
  on `--gpg-replace-pinentry` rewrites and partial block removal), and reload `gpg-agent` via
  `gpgconf --kill gpg-agent` under the session's original `HOME`/`GNUPGHOME`.
- **Package & lint:** `/usr/share/lightxdm/lib/gpg.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck handles two cross-module sites:
  - `resolve_setup_gpg` scopes `SAVED_CHOICES_*` local for `read_install_choices` (`lib/choices.sh`),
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
| `resolve_setup_gpg` | `validate_setup_gpg`, `run_verify_session` (`lib/verify-session.sh`), `run_install_mode` (`install.sh`, `--check-keyring auto`) | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`; scopes `SAVED_CHOICES_*` local for `read_install_choices` (`SAVED_CHOICES_DE`, `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_NO_KEYRING` unread in module, SC2034 standalone); calls `builtin_de_keyring_backend`, `read_pam_state_file` (`lib/pam.sh`), `read_install_choices` (`lib/choices.sh`), `detect_de` (`lib/desktops.sh`) and `pam_has_keyring_rule` (`lib/common.sh`) |
| `_reload_gpg_agent` | `apply_gpg_setup` | Reads `HOME`, `HOME_LINK_SESSION_HOME`, `GNUPGHOME`, `HOME_LINK_SESSION_GNUPGHOME` (restores session env locally for `gpgconf --kill gpg-agent`) |
| `_gpg_comment_out_pinentry` | `apply_gpg_setup` | Reads `GPG_CONF_BEGIN`, `GPG_CONF_END`; comments outside-block `pinentry-program` lines under `# lightXDM replaced: ` into a temp file and prints the count |
| `_gpg_restore_replaced_pinentry` | `apply_gpg_setup` | None (inspects a block-stripped temp file for `# lightXDM replaced: ` lines whose remainder matches `^[[:space:]]*pinentry-program[[:space:]]`, copies other prefixed lines through unchanged without counting them, and restores matching lines when no other uncommented `pinentry-program` line remains; a hand-written `# lightXDM replaced: ` line wrapping `pinentry-program` is still restored) |
| `validate_setup_gpg` | `run_install_mode` (`install.sh`, standalone `--setup-gpg`), `install_main` (`install.sh`, combined install), `run_guided_wizard` (`lib/guided.sh`, the optional GPG step) | Reads `HOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`; writes caller associative array via `local -n edit="$1"` (`["kind"]`, `["note"]`, `["backend"]` quoted for standalone SC2154; optional `$7` enables `kind=replace` on unmanaged files); calls `_check_home_relpath_safe`, `_check_fenced_block_markers` (`install.sh`) |
| `apply_gpg_setup` | `run_install_mode` (`install.sh`, standalone `--setup-gpg`), `install_main` (`install.sh`, combined dry-run preview), `apply_install` (`install.sh`, combined live install) | Reads `GPG_CONF_BEGIN`, `GPG_CONF_END` and caller associative array via `local -n gpg_plan="$1"`; calls `_check_home_relpath_safe`, `_write_managed_fenced_block` (`install.sh`), `_gpg_comment_out_pinentry`, `_gpg_restore_replaced_pinentry` |

### `lib/sessions.sh` (extracted: freedesktop session discovery, custom templates and launcher checks)

- **Source point:** `install.sh`, where `session_entry_source`..`check_session_commands` stood —
  right after `. ".../lib/paths.sh"` and `. "$(dirname "${BASH_SOURCE[0]}")/lib/x11-startup.sh"`,
  and immediately before `. "$(dirname "${BASH_SOURCE[0]}")/lib/dotfiles.sh"`. `xinitrc_template`..`list_desktop_sessions` move here
  from after `preserve_dotfile` (leaving `follow_home_link`, `home_link_refusal`,
  `check_home_dir_safe` and `check_user_template_dirs` above, now in `lib/paths.sh`), and
  `collect_ready_custom_sessions` moves here from before `read_desktop_keyboard_layout`. Keep
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/x11-startup.sh"` sourced directly in `install.sh` **before**
  `lib/sessions.sh` (not inside `lib/sessions.sh`): `init_xinitrc_template` calls `render_xinitrc`
  from `lib/x11-startup.sh`, `shellcheck -x -a install.sh` follows both in order, and
  `check_launcher_paths` in `tests/check_repo_integrity.py` verifies every `lib/*.sh` sourced by
  `install.sh`.
- **Entry-script settings & constants:** `SCRIPT_DIR`, `SESSION_SOURCE_PREFIX`; env overrides
  `HOME`, `PATH`, `SESSION_ROOT`, `XSESSIONS_DIR`, `WAYLAND_SESSIONS_DIR`, `USER_XSESSIONS_DIR`,
  `USER_WAYLAND_SESSIONS_DIR`, `XDG_DATA_HOME` (plus `XDG_STATE_HOME` via `read_install_choices` in
  `lib/choices.sh`), and caller-scoped `SESSION_PREVIEW_TEMPLATE` (set by `install_main` during
  `--install-session --dry-run`).
- **Preview outputs & privileges:** Read-only and never runs `sudo`, except `init_xinitrc_template`,
  which creates a mode-`0755` template in `~/.config/lightxdm/` (or a temporary `$dest_override`
  during `--install-session --dry-run`; `run_install_mode` refuses `EUID -eq 0` on `--init-template`).
  `write_user_template` stages the template as `.lightxdm-template.XXXXXX` beside it and publishes it
  with `mv -Tn`, so a killed writer leaves no partial template and an existing one is never replaced.
  `list_desktop_sessions` prints prose or a `--json` report (`mode`, `count`, `ready_count`,
  `directories`, `sessions`, `warnings`) using `json_str`/`json_str_or_null` (`lib/common.sh`) and
  `print_json_string_array` (`install.sh`).
- **environment.d boundary:** the launchers rendered by `render_xinitrc` (`lib/x11-startup.sh`) and
  the custom Wayland template save `IFS` in `_lightxdm_ifs` before the generator's `eval` and restore
  it right after `set +a`, so an `IFS` from environment.d never splits the launcher's own expansions.
  `ENVIRONMENT_D_GENERATOR` stays an overridable user-side seam: the launcher runs as the user, so the
  override grants nothing the user's environment does not already have, and the tests point it at
  stub generators.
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
| `xinitrc_template` | `run_verify_session` (`lib/verify-session.sh`), `copy_dotfiles`, `needs_gnome_session_type` (`lib/pam.sh`), `preview_install`, `is_wayland_target` and `is_x11_target` (`lib/checks.sh`), `run_login_mode` (`lib/login-mode.sh`), `install_main`, `status_collect_template` (`lib/status.sh`), `run_session_log` and `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh`, `tests/cases/diagnostics-paths.sh` | Reads `SESSION_PREVIEW_TEMPLATE`, `HOME`, `SCRIPT_DIR`; scopes `SAVED_CHOICES_*` local for `read_install_choices` (four unread in module, SC2034 standalone) |
| `desktop_action_group_declared` | `parse_desktop_session_entry` | None (carries `SC1003`) |
| `parse_desktop_session_entry` | `unwrap_uwsm_start_exec`, `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions`, `run_guided_wizard` (`lib/guided.sh`) | Writes caller-local `SESSION_ENTRY_NAME`, `SESSION_ENTRY_EXEC_LINE`, `SESSION_ENTRY_EXEC_CMD`, `SESSION_ENTRY_DESKTOP`, `SESSION_ENTRY_TRY_EXEC`, `SESSION_ENTRY_HIDDEN`, `SESSION_ENTRY_NO_DISPLAY`, `SESSION_ENTRY_ERROR` |
| `session_command_exists` | `missing_session_program`, `desktop_session_missing_reason`, `init_xinitrc_template`, `prepare_install_session`, `check_session_commands`, `run_guided_wizard` (`lib/guided.sh`), `status_collect_tty1` (`lib/status.sh`), `doctor_check_session` (`lib/doctor.sh`), `print_install_summary` (`install.sh`) | Reads `SESSION_ROOT`, `HOME`, `PATH` |
| `read_session_program` | `missing_session_program`, `unwrap_uwsm_start_exec`, `check_session_commands` | Writes caller variables via namerefs `program_word` (`$2`) and `program_args` (`$3`, carries `SC2034`, `SC2162`) |
| `missing_session_program` | `unwrap_uwsm_start_exec`, `desktop_session_missing_reason`, `prepare_install_session`, `check_session_commands` | None (via `read_session_program`, `session_command_exists`) |
| `lowercase_ascii` | `suggest_custom_session_id`, `tests/cases/uninstall.sh` | None |
| `builtin_de_ids` | `parse_install_args`, `run_install_mode` and `install_main` (`install.sh`), `run_login_mode` (`lib/login-mode.sh`), `tests/cases/templates-and-keyring.sh`, `tests/cases/completions.sh` | None |
| `is_builtin_de_id` | `builtin_session_entry_id`, `suggest_custom_session_id`, `init_xinitrc_template`, `check_reused_session_template`, `prepare_install_session`, `needs_gnome_session_type` (`lib/pam.sh`), `install_de_command`, `saved_install_command`, `save_install_choices` and `saved_install_args` (`lib/choices.sh`), `is_wayland_target` and `is_x11_target` (`lib/checks.sh`), `run_login_mode` (`lib/login-mode.sh`), `run_install_mode` and `install_main` (`install.sh`), `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `tests/cases/templates-and-keyring.sh` | None |
| `is_valid_de_id` | `init_xinitrc_template`, `prepare_install_session`, `needs_gnome_session_type` (`lib/pam.sh`), `read_install_choices`, `read_install_pending` (`lib/choices.sh`), `run_login_mode` (`lib/login-mode.sh`), `install_main`, `validate_repair_target_de` (`lib/repair.sh`) | None |
| `builtin_session_entry_id` | `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions` | Reads caller-local `SESSION_ENTRY_EXEC_LINE`, `SESSION_ENTRY_DESKTOP` |
| `suggest_custom_session_id` | `dm_default_session` (`lib/display-managers.sh`), `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions`, `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | None |
| `normalize_dir_path` | `resolve_user_xdg_data_dir`, `resolve_session_scan_dirs`, `session_entry_is_wayland`, `_login_mode_check_dropin_paths` (`lib/login-mode.sh`) | None |
| `resolve_user_xdg_data_dir` | `resolve_session_scan_dirs`, `session_entry_is_wayland` | Reads `XDG_DATA_HOME`, `HOME` |
| `resolve_session_scan_dirs` | `resolve_session_name_arg`, `unwrap_uwsm_start_exec`, `list_desktop_sessions`, `collect_ready_custom_sessions` (`tests/cases/login.sh` traces call count) | Reads `SESSION_ROOT`, `XSESSIONS_DIR`, `WAYLAND_SESSIONS_DIR`, `USER_XSESSIONS_DIR`, `USER_WAYLAND_SESSIONS_DIR` (and `XDG_DATA_HOME`/`HOME`); writes caller-local `_SESSION_XSESSIONS_DIR`, `_SESSION_WAYLAND_DIR`, `_SESSION_USER_XSESSIONS_DIR`, `_SESSION_USER_WAYLAND_DIR`, `_SESSION_SCAN_TYPES`, `_SESSION_SCAN_SCOPES`, `_SESSION_SCAN_DIRS` |
| `resolve_session_name_arg` | `run_install_mode` (`install.sh`, `--from-session`, `--install-session`) | Scopes `_SESSION_*` local; writes caller-local `RESOLVED_SESSION_ENTRY` (SC2034 standalone) |
| `unwrap_uwsm_start_exec` | `desktop_session_missing_reason`, `prepare_install_session`, `check_session_commands`, `needs_gnome_session_type` (`lib/pam.sh`) | Reads `SESSION_ROOT`; scopes `_SESSION_*`, `SESSION_ENTRY_*`, `action_args` (`SC2034`, `SC2162`) local; writes caller-local `_UWSM_WRAPPED_ENTRY`, `_UWSM_WRAPPED_TRY_EXEC`, `_UWSM_WRAPPED_CMD`, `_UWSM_WRAPPED_EXEC_LINE`, `_UWSM_WRAPPED_MISSING_CMD`, `_UWSM_WRAPPED_MISSING_REASON` |
| `desktop_session_missing_reason` | `list_desktop_sessions`, `collect_ready_custom_sessions` | Reads caller-local `SESSION_ENTRY_TRY_EXEC`, `SESSION_ENTRY_EXEC_CMD`, `SESSION_ENTRY_EXEC_LINE`; scopes `_UWSM_WRAPPED_*` local; writes caller-local `_SESSION_MISSING_CMD`, `_SESSION_MISSING_REASON`, `_SESSION_REUSE_WARNING`; calls `check_home_dir_safe`, `check_user_template_dirs` (`lib/paths.sh`) |
| `list_desktop_sessions` | `run_install_mode` (`install.sh`, `--list-sessions [--json]` via `mode_cmd`), `install_main` (`install.sh`, indirect via `mode_cmd`) | Reads `HOME` (plus session-dir overrides); scopes `_SESSION_*`, `SESSION_ENTRY_*` local; uses `script_cmd`, `json_str`, `json_str_or_null` (`lib/common.sh`) and `print_json_string_array` (`install.sh`) |
| `session_entry_source` | `init_xinitrc_template`, `check_session_template_source` | None |
| `write_user_template` | `init_xinitrc_template` | Calls `log` (`lib/common.sh`) |
| `init_xinitrc_template` | `run_install_mode` (`install.sh`, `--init-template` via `mode_cmd`), `install_main` (`install.sh`, `--install-session` preview and live, plus `--init-template` via `mode_cmd`) | Reads `HOME`, `SCRIPT_DIR`, `SESSION_SOURCE_PREFIX`; scopes `SESSION_ENTRY_*` local; calls `check_user_template_dirs` (`lib/paths.sh`) and `render_xinitrc` (`lib/x11-startup.sh`) |
| `session_entry_is_wayland` | `init_xinitrc_template`, `prepare_install_session`, `run_install_mode` (`install.sh`, `--init-template --from-session`) | Reads `SESSION_ROOT`, `WAYLAND_SESSIONS_DIR`, `USER_WAYLAND_SESSIONS_DIR`, `XSESSIONS_DIR` (and `XDG_DATA_HOME`/`HOME`) |
| `check_session_template_source` | `check_reused_session_template` | Reads `SESSION_SOURCE_PREFIX` |
| `check_reused_session_template` | `desktop_session_missing_reason`, `prepare_install_session` | None (orchestrates `check_template_syntax`, `check_template_not_self`, `check_session_commands`, `check_session_template_source`) |
| `prepare_install_session` | `run_install_mode` (`install.sh`, `--install-session`) | Reads `HOME`; scopes `SESSION_ENTRY_*`, `_UWSM_WRAPPED_*` local; writes caller-local `INSTALL_SESSION_DE`, `INSTALL_SESSION_WAYLAND`, `INSTALL_SESSION_DEST`, `INSTALL_SESSION_TEMPLATE_EXISTS`, `INSTALL_SESSION_GNOME_TEMPLATE` (SC2034 standalone); calls `check_user_template_dirs` (`lib/paths.sh`), `starts_gnome_session` (`lib/pam.sh`) |
| `check_template_syntax` | `check_reused_session_template`, `preview_install`, `run_dotfile_updates`, `install_main`, `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` and `active_launcher_fails` (`lib/repair.sh`), `tests/cases/uninstall.sh`, `tests/cases/login.sh` | None |
| `check_template_not_self` | `check_reused_session_template`, `preview_install`, `install_main`, `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `tests/cases/login.sh` | Reads `HOME` |
| `template_session_exec` | `check_session_commands`, `needs_gnome_session_type` (`lib/pam.sh`) | None |
| `check_session_commands` | `check_reused_session_template`, `preview_install`, `apply_install` (`install.sh`), `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` and `active_launcher_fails` (`lib/repair.sh`), `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh`, `tests/cases/home-files.sh`, `tests/cases/login.sh` | Scopes `_UWSM_WRAPPED_*` local |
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
  `clear_xauthority_locks`, which is called only by `fix_apply_xauthority` (`lib/repair.sh`), on live
  `--fix` after any `sudo` authentication, and removes stale `${file}-c`/`${file}-l` locks (via `xauth -f "$file" quit` or
  `rm -f` after re-checking stat fingerprints, returning `2` if a writer may be active).
  `read_desktop_keyboard_layout` skips `gsettings` when `EUID -eq 0`, and `check_xauthority` returns
  `0` immediately when `EUID -eq 0`.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/checks.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck passes with no new suppressions (keeps `# shellcheck disable=SC2034` on
  `read_desktop_keyboard_layout` for nameref `parsed_layout` and `# shellcheck disable=SC2016` on
  `check_xauthority` for the literal `'$USER'` fallback; all four `XAUTH_LOCK_STAMPS`,
  `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` variables written by
  `inspect_xauthority_locks` are read inside the module by `clear_xauthority_locks` and
  `check_xauthority`, as well as externally by `fix_inspect_xauthority`, `fix_apply_xauthority` and
  `fix_print_plan` in `lib/repair.sh`). Whole-`lib/` copy/symlink fixtures auto-include `lib/checks.sh`;
  `tests/cases/home-files.sh` overrides `xauthority_file_is_owned` after sourcing
  `install.sh` (unaffected); `set_owner_cli_case`'s
  `$root/sim` in `tests/cases/state-and-owner.sh` patches `$EUID` only in `install.sh` and `lib/owner.sh`
  for `--set-owner` and symlinks the other `lib/*.sh` (unaffected); `LIGHTXDM_KEYRING_LINES` stays
  in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `read_desktop_keyboard_layout` | `check_console_keymap` | Reads `EUID`, `HOME`, `XDG_CONFIG_HOME`, `X11_KEYBOARD_CONF`, `KXKB_CONF`, `GSETTINGS_BIN`, `XFCE_KEYBOARD_CONF`, `LXQT_KEYBOARD_CONF`, `SWAY_CONF`, `HYPRLAND_CONF`; writes caller variable via nameref `parsed_layout` (`$2`, carries `SC2034`) |
| `check_console_keymap` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` (`lib/doctor.sh`) | Reads `VCONSOLE_CONF`, `KBD_MODEL_MAP`; writes caller variable named in `$1` (`printf -v`) or stdout; calls `is_x11_target`, `read_desktop_keyboard_layout` |
| `check_system_locale` | `diag_system_locale` (`lib/doctor.sh`) | Reads `LOCALE_CONF`; writes caller variable named in `$1` (`printf -v`) or stdout |
| `is_wayland_target` | `resolve_wayland_target`, `doctor_check_environment` (`lib/doctor.sh`) | None (calls `is_builtin_de_id`, `xinitrc_template` in `lib/sessions.sh`) |
| `resolve_wayland_target` | `run_preflight_checks` (`lib/preflight.sh`) | Reads `HOME`; calls `is_wayland_target` |
| `is_x11_target` | `check_console_keymap`, `resolve_x11_target`, `light_locker_target`, `doctor_check_environment` (`lib/doctor.sh`) | None (calls `is_builtin_de_id`, `xinitrc_template` in `lib/sessions.sh`) |
| `resolve_x11_target` | `run_preflight_checks` (`lib/preflight.sh`) | Reads `HOME`; calls `is_x11_target` |
| `light_locker_target` | `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `print_install_summary` (`install.sh`) | None (calls `is_x11_target`) |
| `light_locker_note` | `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `print_install_summary` (`install.sh`) | Reads `LIGHT_LOCKER_BIN`; writes caller variable named in `$1` (`printf -v`); calls `doc_path` (`lib/common.sh`) |
| `check_kernel_modules` | `diag_kernel_modules` (`lib/doctor.sh`) | Reads `KERNEL_MODULES_DIR`; writes caller variable named in `$1` (`printf -v`) or stdout |
| `nvidia_drm_modeset_is_off` | `diag_nvidia_drm_modeset` (`lib/doctor.sh`) | Reads `NVIDIA_DRM_MODESET` |
| `resolve_xauthority_file` | `check_xauthority`, `fix_inspect_xauthority` (`lib/repair.sh`) | Reads `XAUTHORITY_FILE`, `XAUTHORITY`, `HOME`; writes caller variable named in `$1` (`printf -v`) |
| `xauthority_file_is_owned` | `check_xauthority`, `fix_inspect_xauthority`, `fix_apply_xauthority` (`lib/repair.sh`) (`tests/cases/home-files.sh` overrides after sourcing `install.sh`) | None |
| `xauthority_permissions_ok` | `check_xauthority`, `fix_inspect_xauthority`, `fix_apply_xauthority` (`lib/repair.sh`) | None |
| `xauthority_can_chown` | `check_xauthority`, `fix_inspect_xauthority`, `fix_apply_xauthority` (`lib/repair.sh`) | Reads `HOME` |
| `xauthority_lock_stat` | `inspect_xauthority_locks`, `clear_xauthority_locks` | None |
| `inspect_xauthority_locks` | `clear_xauthority_locks`, `check_xauthority`, `fix_inspect_xauthority` (`lib/repair.sh`) | Reads `EPOCHSECONDS`; writes caller-local `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS`; calls `xauthority_lock_stat` (`lib/checks.sh`), `move_aside_cmd` (`lib/paths.sh`) |
| `clear_xauthority_locks` | `fix_apply_xauthority` (`lib/repair.sh`) | Reads and writes caller-local `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` via `inspect_xauthority_locks`; calls `xauthority_lock_stat` |
| `check_xauthority` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` (`lib/doctor.sh`), `fix_report_xauthority_advice` (`lib/repair.sh`) | Reads `EUID`, `HOME` (plus `XAUTHORITY_FILE`/`XAUTHORITY` via `resolve_xauthority_file`); scopes `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` local; writes caller variable named in `$1` (`printf -v`) or stdout; calls `desktop_user` (`lib/owner.sh`), `move_aside_cmd` (`lib/paths.sh`) and `script_cmd` (`lib/common.sh`); carries `SC2016` |

### `lib/preflight.sh` (extracted: pre-install readiness checks)

- **Source point:** `install.sh`, where `run_preflight` and `run_preflight_checks` stood —
  right after `lib/checks.sh` and immediately before `lib/guided.sh` and `lib/doctor.sh`
  (between `_resolve_env_shell_hook_relpath` and `lib/doctor.sh`). All top-level
  sourcing finishes before `main "$@"` runs.
- **Entry-script settings, shared diagnostic array & caller-scoped arrays:** `_DIAG_CHECKS=()`
  stays declared at top level in `install.sh` (right after `print_json_string_array`), shared with
  `run_doctor` (`lib/doctor.sh`): `run_preflight_checks` resets `_DIAG_CHECKS=()`, appends triples
  through `diag_record_check`/`diag_tty1_getty`/`diag_system_locale`/`diag_kernel_modules`/`diag_nvidia_drm_modeset` (`lib/doctor.sh`), and passes
  `"${_DIAG_CHECKS[@]}"` to `print_diag_checks_json` (`lib/doctor.sh`). Reads `EUID`,
  `PACMAN_DB_DIR`, `WAYLAND_DISPLAY`, `DISPLAY`, `ZDOTDIR`, `XDG_CONFIG_HOME` (plus `HOME`,
  `XDG_STATE_HOME`, `DM_STATE_FILE` and check/DM-config env overrides via helpers in `install.sh`, `lib/paths.sh`,
  `lib/sessions.sh`, `lib/checks.sh` and `lib/display-managers.sh`). `run_preflight_checks` populates its caller's `detected_des` and
  `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}` arrays plus `_PREFLIGHT_DM_AUTOLOGIN_{DM,USER}`
  and `_PREFLIGHT_DM_SESSION_{DM,ID,ENTRY}`
  (scoped local in `run_preflight` for standalone `--preflight`, and in `run_guided_wizard` in
  `lib/guided.sh` so the guided menu reuses preflight discovery without re-scanning). It runs
  `collect_ready_custom_sessions` (`lib/sessions.sh`) before the enabled display-manager loop
  because `dm_default_session` (`lib/display-managers.sh`) reads `_CUSTOM_SESSION_ENTRIES` through
  dynamic scope to match ready custom `.desktop` sessions.
- Before checking the getty and display managers, `run_preflight_checks` calls
  `plan_install_owner 1 1` for a resolved regular user. It gives the preview its own
  `DESKTOP_USER`, empty `install_uid`, `shared_login`, `claim_owner`, `claim_pending`,
  `MACHINE_OWNER_UID` and `OWNER_NOTE`. This keeps the installer's cached plan intact
  and takes no lock. The owner and a possible first install keep the handover blockers
  and matching autologin command. With `shared_login=0`, getty failures become warnings
  and display-manager handover conflicts become informational. Discovery still fills
  the same JSON fields and guided menu variables. Home and state checks apply to both plans.
- **Preview outputs & privileges:** Read-only and never runs `sudo` (flags `EUID -eq 0` as a
  `User/sudo` blocker). Emits prose check lines plus `Next step:` and `Preflight: PASS|FAIL ...`,
  or a `--json` report (`mode`, `ready`, `status`, `blockers`, `warnings`, `detected_desktops`,
  `detected_custom_sessions`, `enabled_display_managers`, `display_manager_autologin`,
  `display_manager_session`, `next_step`, `summary`, `checks`) via
  `json_str`/`json_str_or_null` (`lib/common.sh`), `print_json_string_array` (`install.sh`) and
  `print_diag_checks_json` (`lib/doctor.sh`).
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/preflight.sh`; listed in `lint.sh`
  `scripts=()`. Standalone ShellCheck requires `SC2034` annotations on four `local` declarations in
  `run_preflight_checks`:
  - `SAVED_CHOICES_{NO_PACKAGES,PACKAGES,KEYRING}` (scoped for `read_install_choices` in
    `lib/choices.sh`; only `SAVED_CHOICES_DE` and `SAVED_CHOICES_NO_KEYRING` are read here).
  - `INSTALL_PENDING_STARTED` (scoped for `read_install_pending` in `lib/choices.sh`; only
    `INSTALL_PENDING_DE` and `INSTALL_PENDING_UPDATE` are read here).
  - `DESKTOP_USER`, `install_uid`, `claim_owner`, `claim_pending`, `MACHINE_OWNER_UID` and
    `OWNER_NOTE` (scoped for the ownership preview).
  - `SHELL_HOOK_STATUS_TEXT` (scoped for `inspect_shell_hook_status` in `lib/status.sh`).
  (`_DIAG_CHECKS` is both assigned and read in `run_preflight_checks`, `detected_des` is scoped in
  `run_preflight` and assigned/read in `run_preflight_checks`, and `_CUSTOM_SESSION_*` and
  `_PREFLIGHT_DM_*` carry a leading `_`, so standalone ShellCheck does not flag them.) Whole-`lib/` copy/symlink fixtures
  auto-include `lib/preflight.sh`; `set_owner_cli_case`'s `$root/sim` in `tests/cases/state-and-owner.sh`
  patches `$EUID` only in `install.sh` and `lib/owner.sh` for `--set-owner` and symlinks the other
  `lib/*.sh` (unaffected);
  `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `run_preflight` | `run_install_mode` (`install.sh`, `--preflight [--json]`) | Scopes `detected_des`, `_CUSTOM_SESSION_ENTRIES`, `_CUSTOM_SESSION_TYPES`, `_CUSTOM_SESSION_NAMES`, `_CUSTOM_SESSION_LABELS`, `_PREFLIGHT_DM_AUTOLOGIN_DM`, `_PREFLIGHT_DM_AUTOLOGIN_USER`, `_PREFLIGHT_DM_SESSION_DM`, `_PREFLIGHT_DM_SESSION_ID`, `_PREFLIGHT_DM_SESSION_ENTRY` local; delegates to `run_preflight_checks` |
| `run_preflight_checks` | `run_preflight`, `run_guided_wizard` (`lib/guided.sh`) | Resets and reads `_DIAG_CHECKS`; reads `EUID`, `PACMAN_DB_DIR`, `WAYLAND_DISPLAY`, `DISPLAY`, `ZDOTDIR`, `XDG_CONFIG_HOME`; writes caller-local `detected_des`, `_PREFLIGHT_DM_AUTOLOGIN_{DM,USER}`, `_PREFLIGHT_DM_SESSION_{DM,ID,ENTRY}` and (via `collect_ready_custom_sessions` in `lib/sessions.sh`, run before the enabled-DM loop because `dm_default_session` reads its results) `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`; scopes `SAVED_CHOICES_*` (`NO_PACKAGES`, `PACKAGES`, `KEYRING` unread, `SC2034` standalone), `INSTALL_PENDING_*` (`STARTED` unread, `SC2034` standalone) and `SHELL_HOOK_STATUS_*` (`TEXT` unread, `SC2034` standalone) local; calls `lib/common.sh`, `lib/doctor.sh`, `lib/status.sh`, `lib/shell-hooks.sh`, `lib/sessions.sh`, `lib/checks.sh`, `lib/desktops.sh` (`pacman_sync_db_stale`, `detect_de`), `lib/pam.sh` (`check_active_autologin_dropin`, `keyring_unlock_removed`), `lib/choices.sh` (`install_choices_file`, `read_install_choices`, `read_install_pending`, `install_de_command`, `saved_install_command`, `check_install_choices_path`), `lib/display-managers.sh` (`detect_enabled_dms`, `dm_autologin_user`, `dm_default_session`, `display_manager_losses`, `display_manager_unit_file`, `dm_record_handover_issue`), `lib/owner.sh` (`desktop_user`, `plan_install_owner`), `lib/paths.sh` (`check_home_dir_safe`, `state_path_is_safe`) and `install.sh` (`print_json_string_array`) |

### `lib/guided.sh` (extracted: interactive guided onboarding wizard)

- **Source point:** `install.sh`, where `run_guided_wizard` stood — right after
  `lib/preflight.sh` and immediately before `lib/doctor.sh` (completing the three consecutive
  Wave 3 modules placed between `_resolve_env_shell_hook_relpath` and `lib/doctor.sh`). All
  top-level sourcing finishes before `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** Reads `HOME`, `DESKTOP_USER` (set by
  `resolve_desktop_user` in `lib/owner.sh`), `OWNER_NOTE` (scoped local and set by
  `plan_install_owner 1 1`), `GPG_CONF_BEGIN`, `GPG_CONF_END`, and env overrides `GNUPGHOME`,
  `PINENTRY_QT_BIN` and `PINENTRY_GNOME_BIN` (for Step 4 GPG pinentry inspection). Scopes
  `detected_des`, `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`,
  `_PREFLIGHT_DM_AUTOLOGIN_{DM,USER}` and `_PREFLIGHT_DM_SESSION_{DM,ID,ENTRY}`
  local so `run_preflight_checks` (`lib/preflight.sh`) populates them for the Step 1 menu
  (promoting a matched current display-manager session to option 1 and labeling it with its display
  manager) and Step 2 autologin note,
  and scopes `SAVED_CHOICES_*`, `SESSION_ENTRY_*`, `shared_login`/`claim_owner`/`claim_pending`/
  `install_uid`/`OWNER_NOTE`, and `SHELL_HOOK_STATUS_*` local so helper calls stay isolated from
  `main`'s outer owner-plan locals before re-entering `main` (plus a local associative array
  `gpg_gate` populated via nameref by `validate_setup_gpg` in `lib/gpg.sh`).
- **Preview outputs & privileges:** Prompts interactively on stdin through preflight
  (`run_preflight_checks`), Step 1 desktop/custom-session choice (reordering a matched current
  display-manager session to the first option, plus GNOME screen-lock confirmation and
  optional `--uwsm` prompt), Step 2 owner-aware login/keyring mode selection (non-owners skip Step
  2), Step 3 optional zsh/fish `--setup-shell` choice, and Step 4 optional GPG passphrase/pinentry
  (`--setup-gpg` and `--gpg-ssh`) prompts when `gpg` is installed, `$GNUPGHOME` (or `~/.gnupg`)
  exists, `validate_setup_gpg` (`lib/gpg.sh`, called with replace detection enabled) reports
  `managed`, and any existing managed `gpg-agent.conf` block does not already target the chosen
  keyring backend (resolved via `builtin_de_keyring_backend` in `lib/pam.sh` for built-in
  desktops); when `validate_setup_gpg` reports `replace` (a valid `pinentry-program` line outside
  lightXDM's block), Step 4 is skipped with a one-line stdout note naming
  `--setup-gpg <backend> --gpg-replace-pinentry` and leaving `gpg-agent.conf` untouched. Never
  invokes `sudo` itself:
  builds `guided_args=()`,
  runs `main "${guided_args[@]}" --dry-run`, stops on `--guided --dry-run` (`$dry_run == 1`), and
  runs live `main "${guided_args[@]}"` only after explicit `y`/`yes` confirmation.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/guided.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck requires `SC2034` annotations on five `local` blocks in `run_guided_wizard`
  populated by cross-module helpers whose other fields are unread here:
  - `SAVED_CHOICES_{NO_PACKAGES,PACKAGES,KEYRING,NO_KEYRING}` (scoped for `read_install_choices` in
    `lib/choices.sh`; only `SAVED_CHOICES_DE` is read).
  - `INSTALL_PENDING_STARTED` (scoped for `read_install_pending` in `lib/choices.sh`; only
    `INSTALL_PENDING_DE` and `INSTALL_PENDING_UPDATE` are read).
  - `SESSION_ENTRY_{NAME,EXEC_LINE,DESKTOP,TRY_EXEC,HIDDEN,NO_DISPLAY,ERROR}` across the three
    `SESSION_ENTRY_*` local lines (scoped for `parse_desktop_session_entry` in `lib/sessions.sh`;
    only `SESSION_ENTRY_EXEC_CMD` is read).
  - `claim_owner`, `claim_pending`, `install_uid` (scoped for `plan_install_owner 1 1` in
    `lib/owner.sh`; only `shared_login` and `OWNER_NOTE` are read).
  - `SHELL_HOOK_STATUS_TEXT` (scoped for `inspect_shell_hook_status` in `lib/status.sh`).
  (`_CUSTOM_SESSION_LABELS` carries a leading `_` so standalone ShellCheck does not flag it.)
  Whole-`lib/` copy/symlink fixtures auto-include `lib/guided.sh`; `set_owner_cli_case`'s
  `$root/sim` in `tests/cases/state-and-owner.sh` patches `$EUID` only in `install.sh` and `lib/owner.sh`
  for `--set-owner` and symlinks the other `lib/*.sh` (unaffected); `LIGHTXDM_KEYRING_LINES` stays
  in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `run_guided_wizard` | `install_main` (`--guided [--dry-run]`) | Reads `HOME`, `DESKTOP_USER`, `GNUPGHOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`, `PINENTRY_QT_BIN`, `PINENTRY_GNOME_BIN`; scopes `detected_des`, `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`, `_PREFLIGHT_DM_AUTOLOGIN_{DM,USER}`, `_PREFLIGHT_DM_SESSION_{DM,ID,ENTRY}`, `SAVED_CHOICES_*` (four unread, `SC2034` standalone), `INSTALL_PENDING_*` (`STARTED` unread, `SC2034` standalone), `SESSION_ENTRY_*` (seven unread, `SC2034` standalone), `shared_login`, `claim_owner`, `claim_pending`, `install_uid`, `OWNER_NOTE` (three unread, `SC2034` standalone), and `SHELL_HOOK_STATUS_*` (`TEXT` unread, `SC2034` standalone) local; calls `run_preflight_checks` (`lib/preflight.sh`), `light_locker_target`, `light_locker_note` (`lib/checks.sh`), `session_command_exists`, `suggest_custom_session_id`, `parse_desktop_session_entry` (`lib/sessions.sh`), `inspect_shell_hook_status`, `managed_shell_hook_is_current` (`lib/status.sh`), `validate_setup_shell` (`lib/shell-hooks.sh`), `builtin_de_keyring_backend` (`lib/pam.sh`), `validate_setup_gpg` (`lib/gpg.sh`), `log`, `doc_path`, `script_cmd` (`lib/common.sh`), `read_install_choices`, `read_install_pending`, `install_de_command`, `saved_install_command` (`lib/choices.sh`), `resolve_desktop_user`, `plan_install_owner` (`lib/owner.sh`), and `main` (`install.sh`) |

### `lib/login-mode.sh` (extracted: login-mode switching and privileged system path checks)

- **Source point:** `install.sh`, where `_login_mode_has_custom_env`..`configure_password_login`
  stood — immediately after `lib/gpg.sh` and immediately before `main`, as the last module
  `install.sh` sources. `enable_autologin` moved in later (Wave 5), right after
  `_login_mode_sudo_script`, from between the `lib/display-managers.sh` source line and
  `preview_pam_only`. All top-level sourcing finishes before `main "$@"` runs.
- **Entry-script settings & caller variables:** Reads `SCRIPT_DIR`, `MACHINE_OWNER_FILE` and
  `MACHINE_OWNER_UID` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`,
  `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `DESKTOP_USER`, `OWNER_NOTE`,
  and env overrides `POLKIT_RULE`, `SYSTEMD_RUN_DIR` (plus `HOME`/`XDG_STATE_HOME` via
  `install_choices_file`, `read_install_choices` and `xinitrc_template`). Depends on `main`'s
  dynamic-scope locals: `shared_login` (read directly in `run_login_mode`, `SC2154` standalone),
  `owner_lock_fd` (passed as `<&"${owner_lock_fd:-0}"` in `_login_mode_sudo_script` so privileged
  child scripts inherit the machine-owner lock FD without triggering standalone `SC2154`), and
  `install_uid`/`claim_owner`/`claim_pending`/`sudo_ready` (updated by `plan_install_owner` in
  `run_login_mode`).
- **Preview outputs & privilege transition:**
  - For `--autologin`, `install_main` checks the desktop account after the initial ownership check
    and before previewing the install or requesting sudo, passing the expected owner UID to
    `check_autologin_account` (`MACHINE_OWNER_UID` for an established shared login, or `install_uid`
    for a fresh claim). `check_autologin_account` obtains the resolved passwd UID through
    `autologin_account_problem` and rejects a differing positive UID before sudo or writes. A
    full-install preview reports an unusable account with status 0. `--login-mode autologin` uses
    the same account check against `MACHINE_OWNER_UID` and retains status 1 on a failed lookup or
    UID mismatch even in preview. The privileged writer still checks the account, ownership and
    effective getty command independently.
  - Every explicit password switch requires a login PAM authentication rule independent of
    optional keyring hooks, even with `--no-keyring`. `check_install_login_paths` checks it before
    the full install writes anything to the home or installs packages. `configure_password_login`
    checks it before removing autologin on both paths. A preview reports an unusable stack
    with status 0 and leaves unreadable PAM files as unknown until a live run can use sudo.
  - In preview (`preview == 1`), `preview_install` (`--autologin`), `run_login_mode` and
    `configure_password_login` never run `sudo`:
    they check drop-in/state paths read-only (`use_sudo=0`, via `_login_mode_check_dropin_paths`
    and `check_password_login_paths`), `configure_password_login` enumerates the current drop-in
    file/symlink and accepted legacy override directly (retaining `enable-autologin.sh --status`
    for warnings and inaccessible paths via `is_legacy_autologin_override` in `lib/common.sh` and
    `autologin_note_needs_root` in `lib/status.sh`), `run_login_mode` / `configure_password_login`
    run `uninstall.sh --keyring-only --dry-run` (filtered by
    `_login_mode_print_keyring_only_preview`), and they call `configure_pam ... 1` /
    `configure_gnome_session_type ... 1`.
  - On live runs (`preview == 0`), `run_login_mode` enforces root refusal and machine ownership
    (`check_root`, `plan_install_owner 0 0`, requiring `shared_login -eq 1`), authenticates `sudo`
    with `authenticate_sudo`, re-checks target paths with `use_sudo=1`, and runs privileged helpers
    through `_login_mode_sudo_script` (forwarding custom env overrides when
    `_login_mode_has_custom_env` is true and inheriting `owner_lock_fd`):
    - `autologin`: sources `uninstall.sh` and `enable-autologin.sh` in one privileged shell to call
      `change_autologin "$real_user" --remove-keyring`, then calls `update_install_choices_keyring`.
    - `password` (and combined `--password-login` installs via `configure_password_login`): verifies
      PAM/GNOME/drop-in targets (plus `backup_login_pam_file --check`, `select_keyring_pam_rules`,
      `plan_keyring_pam_edits 0` and `check_login_pam_edit_dirs` when configuring keyring PAM),
      runs `enable-autologin.sh --disable --require-password`, and either removes keyring PAM lines
      (`_login_mode_keyring_only` when `--no-keyring`) or calls `configure_pam` (plus
      `configure_gnome_session_type` and `update_install_choices_keyring` in `run_login_mode`).
  - `check_install_login_paths`, `check_install_pam_state_target`, `check_login_pam_edit_dirs` and
    `check_install_directory` run after `sudo` authentication during live installs and password
    switches (`install_main`, `configure_password_login` and `configure_gnome_session_type --check`),
    while `_login_mode_check_state_target` is also called by `fix_inspect_systemd_state`
    (`lib/repair.sh`, `use_sudo=0` before `sudo`) and by `run_fix` (`use_sudo=1` after it).
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/login-mode.sh`; listed in `lint.sh`
  `scripts=()`. Standalone ShellCheck requires four annotations:
  - `# shellcheck disable=SC2154` on `[[ $shared_login -eq 1 ]]` in `run_login_mode` (`shared_login`
    is scoped in `main` and updated by `plan_install_owner`, matching `lib/repair.sh`).
  - `# shellcheck disable=SC2034` on the `SAVED_CHOICES_*` `local` declarations scoped for
    `read_install_choices` in `_resolve_password_keyring_backend` and `run_login_mode`
    (`SAVED_CHOICES_NO_PACKAGES` and `SAVED_CHOICES_PACKAGES` are unread in this module).
  - `# shellcheck disable=SC2034` on `local module auth_line session_line backend removals additions`
    in `check_install_login_paths` and `configure_password_login` (`module`, `auth_line`,
    `session_line`, `backend` are scoped for `select_keyring_pam_rules`/`plan_keyring_pam_edits` in
    `lib/pam.sh`; only `removals` and `additions` are read here).
  - `# shellcheck disable=SC2034` on
    `local GNOME_PAM_STATUS_ID="" GNOME_PAM_STATUS_MSG="" GNOME_PAM_REQUIRED=0` in
    `configure_password_login` (`GNOME_PAM_REQUIRED` is written by `inspect_gnome_pam_status` in
    `lib/status.sh` and unread here).
  (Keeps existing `# shellcheck disable=SC2016` on the privileged `bash -c` snippet in
  `run_login_mode`; `owner_lock_fd` uses `${owner_lock_fd:-0}` so standalone ShellCheck does not
  emit `SC2154`.) Whole-`lib/` copy/symlink fixtures (including `$lm_case/sim` in
  `tests/cases/login.sh` and `set_owner_cli_case`'s `$root/sim` in `tests/cases/state-and-owner.sh`, which
  patches `$EUID` only in `install.sh` and `lib/owner.sh` for `--set-owner`) auto-include
  `lib/login-mode.sh`;
  `tests/cases/login.sh` and `tests/cases/uninstall.sh` override `_login_mode_sudo_script` and
  `tests/cases/state-and-owner.sh` calls `check_install_login_paths` after sourcing `install.sh`
  (unaffected); `LIGHTXDM_KEYRING_LINES` remains in `install.sh` (and `uninstall.sh`).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_login_mode_has_custom_env` | `_login_mode_sudo_script` | Reads `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`, `SYSTEMD_RUN_DIR` |
| `_login_mode_print_keyring_only_preview` | `run_login_mode`, `configure_password_login` | Reads `LOGIN_FILE`; calls `script_cmd` (`lib/common.sh`) |
| `_login_mode_keyring_only` | `configure_password_login` | Reads `SCRIPT_DIR`; calls `_login_mode_sudo_script` |
| `_login_mode_sudo_script` | `_login_mode_keyring_only`, `run_login_mode`, `configure_password_login`, `enable_autologin` (`lib/login-mode.sh`) (`tests/cases/login.sh` and `tests/cases/uninstall.sh` override after sourcing `install.sh`) | Reads `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`, `SYSTEMD_RUN_DIR`, and `main`'s `owner_lock_fd` (via `${owner_lock_fd:-0}`); calls `_login_mode_has_custom_env` |
| `check_autologin_account` | `install_main` (`install.sh`), `run_login_mode` | None (takes target username and expected owner UID; calls `autologin_account_problem` and `log` in `lib/common.sh`) |
| `enable_autologin` | `apply_install` (`install.sh`), `tests/cases/uninstall.sh` (`tests/run.sh` and `tests/cases/update-and-pam-only.sh` override it after sourcing `install.sh`) | Reads `SCRIPT_DIR`; calls `_login_mode_sudo_script`, `log` (`lib/common.sh`) |
| `_lm_test_path` | `check_install_directory`, `check_login_pam_edit_dirs`, `_login_mode_check_dropin_paths`, `_login_mode_check_state_target`, `run_login_mode`, `check_install_pam_state_target` | None |
| `check_install_directory` | `check_login_pam_edit_dirs`, `_login_mode_check_dropin_paths`, `check_install_pam_state_target` | None (calls `_lm_test_path`, `log` in `lib/common.sh`) |
| `check_login_pam_edit_dirs` | `install_main` (`install.sh`), `check_install_login_paths`, `configure_password_login`, `configure_gnome_session_type` (`lib/pam.sh`) | Reads `LOGIN_FILE`; calls `_lm_test_path`, `check_install_directory` |
| `_login_mode_check_dropin_paths` | `preview_install` (`install.sh`), `run_login_mode`, `check_password_login_paths`, `check_install_login_paths` | Reads `AUTOLOGIN_DROPIN_DIR`; calls `normalize_dir_path` (`lib/sessions.sh`), `_lm_test_path`, `check_install_directory`, `log` (`lib/common.sh`) |
| `_login_mode_check_state_target` | `check_password_login_paths`, `fix_inspect_systemd_state` and `run_fix` (`lib/repair.sh`) | None (calls `_lm_test_path`, `log` in `lib/common.sh`) |
| `_resolve_password_keyring_backend` | `run_login_mode` (`lib/login-mode.sh`), `install_main` (`install.sh`, `--pam-only` and live install) | Reads `PAM_KEYRING_STATE`, `LOGIN_FILE`; scopes `SAVED_CHOICES_*` local (`NO_PACKAGES`, `PACKAGES` unread, `SC2034` standalone); calls `builtin_de_keyring_backend`, `read_pam_state_file`, `read_pam_file` (`lib/pam.sh`), `read_install_choices` (`lib/choices.sh`) and `pam_has_keyring_rule` (`lib/common.sh`) |
| `run_login_mode` | `run_install_mode` (`install.sh`, `--login-mode autologin\|password`) | Reads `SCRIPT_DIR`, `MACHINE_OWNER_FILE` and `MACHINE_OWNER_UID` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`, `DESKTOP_USER`, `OWNER_NOTE`, and `main`'s `shared_login` (`SC2154` standalone; plus `plan_install_owner` locals); scopes `SAVED_CHOICES_*` local (`NO_PACKAGES`, `PACKAGES` unread, `SC2034` standalone); carries `SC2016`; calls `lib/common.sh`, `lib/sessions.sh` (`xinitrc_template`, `builtin_de_ids`, `is_builtin_de_id`, `is_valid_de_id`), `lib/pam.sh` (`builtin_de_keyring_backend`, `needs_gnome_session_type`, `configure_gnome_session_type`), `lib/choices.sh` (`install_choices_file`, `check_install_choices_path`, `read_install_choices`, `update_install_choices_keyring`, `saved_install_de`), `lib/owner.sh` (`plan_install_owner`) and `install.sh` helpers (`authenticate_sudo`) |
| `check_password_login_paths` | `run_login_mode`, `check_install_login_paths`, `configure_password_login` | Reads `SCRIPT_DIR`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`; calls `_login_mode_check_dropin_paths`, `_login_mode_check_state_target`, `needs_gnome_session_type` (`lib/pam.sh`) |
| `check_install_login_paths` | `install_main` (`install.sh`), `tests/cases/state-and-owner.sh` | Reads `PAM_KEYRING_STATE`; scopes `module`, `auth_line`, `session_line`, `backend` (`SC2034` standalone), `removals`, `additions` local for `select_keyring_pam_rules`/`plan_keyring_pam_edits`; calls `_login_mode_check_dropin_paths`, `check_password_login_paths`, `check_install_pam_state_target`, `check_login_pam_edit_dirs`, and `require_login_pam_file`, `check_login_pam_auth`, `select_keyring_pam_rules`, `plan_keyring_pam_edits`, `backup_login_pam_file`, `configure_gnome_session_type` (`lib/pam.sh`) |
| `check_install_pam_state_target` | `install_main` (`install.sh`), `check_install_login_paths`, `configure_gnome_session_type` (`lib/pam.sh`) | None (calls `check_state_file_parents` in `lib/common.sh`, `check_install_directory`, `_lm_test_path`, `log`) |
| `configure_password_login` | `run_login_mode` (`lib/login-mode.sh`), `preview_install` and `apply_install` (`install.sh`, `--password-login`) | Reads `SCRIPT_DIR`, `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`, `GNOME_PAM_STATUS_ID`, `GNOME_PAM_STATUS_MSG`, `GNOME_PAM_REQUIRED` (`GNOME_PAM_REQUIRED` unread, `SC2034` standalone), `module`, `auth_line`, `session_line`, `backend` (`SC2034` standalone), `removals`, `additions` local; calls `is_legacy_autologin_override`, `log` (`lib/common.sh`), `autologin_note_needs_root`, `inspect_gnome_pam_status` (`lib/status.sh`), `check_password_login_paths`, `check_login_pam_edit_dirs`, `_login_mode_print_keyring_only_preview`, `_login_mode_sudo_script`, `_login_mode_keyring_only`, and `inspect_login_pam_path`, `configure_pam`, `require_login_pam_file`, `needs_gnome_session_type`, `check_login_pam_auth`, `ensure_safe_state_dir`, `read_pam_file`, `backup_login_pam_file`, `select_keyring_pam_rules`, `plan_keyring_pam_edits` (`lib/pam.sh`) |

### `lib/desktops.sh` (extracted: desktop detection, selection menus and package management)

- **Source point:** `install.sh`, where `check_package_dependencies`..`update_packages` stood —
  immediately after `. ".../lib/owner.sh"` (`check_keyring_unlocked` and `run_verify_session` are
  now in `lib/verify-session.sh`, and owner/identity helpers in `lib/owner.sh`) and immediately
  before `. ".../lib/paths.sh"` (shared home/state path and permission helpers). All top-level sourcing
  finishes before `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** References no `install.sh` top-level
  `readonly` constants directly; reads env override `PACMAN_DB_DIR` (default `/var/lib/pacman`, in
  `pacman_sync_db_stale`) and `UPDATE_RUN` (global set by `start_update_run` or `install_main`,
  read via `${UPDATE_RUN:-0}` in `install_packages`). Writes and reads global array
  `RECORDED_PACKAGES` (initialized in `apply_install`, populated by `install_packages` and
  `update_packages`, read in `update_packages` to preserve previously recorded keyring packages on
  `--no-keyring` updates, and passed by `apply_install` to `save_install_choices`).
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
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` as a module
  sourced by `install.sh`); listed in `lint.sh` `scripts=()` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck passes with no new suppressions and no
  existing inline directives (`RECORDED_PACKAGES` is both written and read inside the module,
  `targets` is both read and modified via nameref, and `UPDATE_RUN`/`PACMAN_DB_DIR` use default
  expansions). Whole-`lib/` copy/symlink fixtures auto-include `lib/desktops.sh`;
  `set_owner_cli_case`'s `$root/sim` in `tests/cases/state-and-owner.sh` patches `$EUID` only in
  `install.sh` and `lib/owner.sh` for `--set-owner` and symlinks the other `lib/*.sh`
  (unaffected); tests that source `install.sh` and call or override `detect_de`, `de_label`, `prompt_de_selection`,
  `prompt_detected_de_selection`, `list_packages`, `install_packages` and `update_package_plan`
  (in `tests/run.sh`, `tests/docker-arch.sh`, `tests/qemu-arch.sh`,
  `tests/cases/{cli,login,sessions,state-and-owner,templates-and-keyring,uninstall,update-and-pam-only}.sh`)
  work unchanged; `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `check_package_dependencies` | `detect_de`, `resolve_package_groups`, `install_packages`, `update_package_plan` | None |
| `detect_de` | `resolve_install_desktop` (`install.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `run_preflight_checks` (`lib/preflight.sh`), `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh` (`tests/run.sh`, `tests/cases/{sessions,uninstall}.sh` also override after sourcing `install.sh`) | None (calls `check_package_dependencies`) |
| `de_label` | `select_de_from_menu`, `tests/cases/templates-and-keyring.sh` | None |
| `select_de_from_menu` | `prompt_de_selection`, `prompt_detected_de_selection` | None (scopes `PS3` local; reads `REPLY`; calls `de_label` and `log` in `lib/common.sh`) |
| `prompt_de_selection` | `resolve_install_desktop` (`install.sh`), `tests/run.sh`, `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh` (`tests/run.sh` also overrides in `run_main_with_stubs`) | None (calls `select_de_from_menu` and `log` in `lib/common.sh`) |
| `prompt_detected_de_selection` | `resolve_install_desktop` (`install.sh`), `tests/cases/templates-and-keyring.sh` (`tests/run.sh` overrides in `run_main_with_stubs`) | None (calls `select_de_from_menu` and `log` in `lib/common.sh`) |
| `list_packages` | `install_packages`, `update_packages` (`lib/desktops.sh`), `preview_install` and `run_install_mode` (`install.sh`, `--list-packages`), `tests/run.sh`, `tests/qemu-arch.sh`, `tests/cases/cli.sh`, `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/update-and-pam-only.sh`, `tests/cases/state-and-owner.sh` | None (calls `log` in `lib/common.sh`) |
| `pacman_sync_db_stale` | `install_packages`, `update_packages`, `run_preflight_checks` (`lib/preflight.sh`) | Reads `PACMAN_DB_DIR` |
| `resolve_package_groups` | `install_packages`, `update_package_plan` | Reads and writes caller array via nameref `targets` (`$1`); calls `check_package_dependencies` |
| `install_packages` | `apply_install` (`install.sh`), `tests/run.sh`, `tests/docker-arch.sh`, `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/update-and-pam-only.sh`, `tests/cases/uninstall.sh` (`tests/run.sh`, `tests/cases/{login,sessions,uninstall}.sh` also override after sourcing `install.sh`) | Reads `UPDATE_RUN`; writes `RECORDED_PACKAGES`; calls `list_packages`, `update_packages`, `check_package_dependencies`, `resolve_package_groups`, `pacman_sync_db_stale`, `log` (`lib/common.sh`) |
| `update_package_plan` | `update_packages` (`lib/desktops.sh`), `preview_install` (`install.sh`), `tests/cases/state-and-owner.sh` | None directly (reads `HOME`/`XDG_STATE_HOME` via `install_choices_file`; calls `install_choices_file` and `install_choices_readable` in `lib/choices.sh`, `check_package_dependencies`, `resolve_package_groups`) |
| `update_packages` | `install_packages` | Reads and writes `RECORDED_PACKAGES`; calls `update_package_plan`, `list_packages`, `pacman_sync_db_stale`, `install_choices_file` and `install_choices_readable` (`lib/choices.sh`), `log` (`lib/common.sh`) |

### `lib/dotfiles.sh` (extracted: user state, dotfile preservation, installation and pending updates)

- **Source point:** `install.sh`, where three contiguous runs stood, replaced by a single
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/dotfiles.sh"` placed where Run 2 stood — immediately
  after `. "$(dirname "${BASH_SOURCE[0]}")/lib/sessions.sh"` and immediately before
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/pam.sh"`. The module holds the three runs in their
  original order:
  - **Run 1:** `save_edited_dotfile_copy` and `preserve_dotfile` (with their leading comments).
    Immediately above where Run 1 stood, `_path_parent_issue`..`check_dotfile_dir_writable`
    stood; they now live in `lib/paths.sh` because `lib/status.sh`, `lib/doctor.sh`,
    `lib/repair.sh`, `lib/shell-hooks.sh`, `lib/preflight.sh` and `lib/choices.sh` share those
    home/state path and permission guards.
  - **Stays between Run 1 and Run 2:** `follow_home_link`, `home_link_refusal`,
    `check_home_dir_safe` and `check_user_template_dirs` (shared home-directory safety and
    trusted-symlink helpers called by `install_main`, `lib/sessions.sh`, `lib/preflight.sh` and
    `lib/doctor.sh`, now in `lib/paths.sh` and replaced by `. ".../lib/paths.sh"`), followed by
    `. ".../lib/x11-startup.sh"` and `. ".../lib/sessions.sh"`.
  - **Run 2:** `user_state_file`..`copy_dotfiles` (with its leading comment).
  - **Stays between Run 2 and Run 3:** `. ".../lib/pam.sh"`; display-manager
    handover helpers (`linked_unit_file`..`disable_display_managers`, now in
    `lib/display-managers.sh` and replaced by `. ".../lib/display-managers.sh"`), the autologin
    wrapper (`enable_autologin`, now in `lib/login-mode.sh`) and preview helpers
    (`preview_pam_only`..`preview_install`, staying in `install.sh` for a later wave); `. ".../lib/choices.sh"` and `authenticate_sudo`;
    and entry-script
    shared helpers/constants (`print_json_string_array`, `_DIAG_CHECKS=()`, `detect_enabled_dms`
    (now in `lib/display-managers.sh`),
    `_normalize_abs_dir_path`, `_resolve_env_shell_hook_relpath`, `SHELL_HOOK_{BEGIN,END}`,
    `_check_home_relpath_safe`, `_check_fenced_block_markers`, `_write_managed_fenced_block`,
    `GPG_CONF_{BEGIN,END}`) alongside the Wave 1–3 module source lines (`lib/status.sh`,
    `lib/checks.sh`, `lib/preflight.sh`, `lib/guided.sh`, `lib/doctor.sh`, `lib/repair.sh`,
    `lib/shell-hooks.sh`, `lib/gpg.sh`, `lib/login-mode.sh`).
  - **Run 3:** `dotfile_update_needs_preservation`, `preserve_pending_dotfile` and `run_dotfile_updates` (with their leading comments), moved up from between
    `lib/login-mode.sh` and `main`. All top-level sourcing finishes before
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
  previews (`Would adopt ...` / `Would dismiss ...`), using `dotfile_update_needs_preservation` so
  both previews and live/interactive adoption (`preserve_pending_dotfile`) respect Wayland
  execute-bit removals (mode-only preservation) and recorded-hash mismatches before the historical
  template shortcut while preserving existing `*.lightxdm.bak` / `*.lightxdm.absent` markers and
  saving previous copies through `save_edited_dotfile_copy`. Live runs back up pre-existing files to
  `*.lightxdm.bak` / `*.lightxdm.absent` or post-install edits to `*.lightxdm-edited*`, install
  files with explicit modes (`install -TDm...` or `mktemp` + `mv -Tf`), record hashes in
  `installed-dotfiles` (calling `remember_state_home` for custom `XDG_STATE_HOME`; its
  `~/.lightxdm-state-home` stays `0600` as `mktemp` creates it), write pending
  `--update` copies to `*.lightxdm-new`, and validate template/Bash syntax before adopting updates.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/dotfiles.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths`, since it is
  sourced in `install.sh`); `lib/dotfiles.sh` is listed in `scripts=()` in `lint.sh` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck passes with no new suppressions and no
  existing inline directives (`UPDATE_RUN` and `XDG_*` use default expansions; `result` in
  `dotfile_update_targets` is modified via nameref without triggering `SC2034`). Whole-`lib/`
  copy/symlink fixtures auto-include `lib/dotfiles.sh`; `set_owner_cli_case`'s `$root/sim` in
  `tests/cases/state-and-owner.sh` patches `$EUID` only in `install.sh` and `lib/owner.sh` for
  `--set-owner` and symlinks the other `lib/*.sh` (unaffected, because `--set-owner` never calls
  `run_dotfile_updates`); tests that source
  `install.sh` and call or override `user_state_file`, `recorded_dotfile_sum`, `record_dotfile`,
  `dotfile_unchanged`, `copy_dotfile`, `copy_dotfiles` and `run_dotfile_updates` (in `tests/run.sh`,
  `tests/cases/{diagnostics,home-files,install-options,login,packages,sessions,state-and-owner,templates-and-keyring,uninstall,update-and-pam-only}.sh`)
  work unchanged; `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `save_edited_dotfile_copy` | `preserve_dotfile`, `preserve_pending_dotfile` | None directly (copies `$1` with mode and timestamps preserved to the next unused `*.lightxdm-edited*` path; calls `log` in `lib/common.sh`) |
| `preserve_dotfile` | `update_dotfile`, `copy_dotfile`, `copy_dotfiles` | None directly (calls `save_edited_dotfile_copy`, `recorded_dotfile_sum`, and `home_target_parent_is_safe`, `check_dotfile_copyable`, `_home_relpath` in `lib/paths.sh`, and `is_past_lightxdm_template`, `log` in `lib/common.sh`) |
| `user_state_file` | `recent_launch_attempts_count`, `dotfile_record_file`, `install_choices_file`, `install_pending_file` (`lib/choices.sh`), `clear_launch_attempt_counters` (`lib/repair.sh`), `shell_hook_record_file` (`lib/shell-hooks.sh`), `tests/cases/home-files.sh` | Reads `XDG_STATE_HOME`, `HOME` |
| `runtime_attempts_file` | `recent_launch_attempts_count`, `clear_launch_attempt_counters` (`lib/repair.sh`) | Reads `XDG_RUNTIME_DIR`, `HOME` |
| `crash_window_seconds` | `recent_launch_attempts_count`, `status_collect_tty1` (`lib/status.sh`), `run_session_log` and `doctor_check_autostart` (`lib/doctor.sh`) | Reads `HOME`; calls `home_target_parent_is_safe` (`lib/paths.sh`) |
| `recent_launch_attempts_count` | `status_collect_tty1` (`lib/status.sh`), `doctor_check_autostart` (`lib/doctor.sh`), `fix_inspect_home_dotfiles` (`lib/repair.sh`) | None directly (calls `crash_window_seconds`, `user_state_file`, `runtime_attempts_file`, and `state_path_is_safe` (`lib/paths.sh`)) |
| `kernel_autostart_skipped` | `status_collect_tty1` (`lib/status.sh`), `doctor_check_autostart` (`lib/doctor.sh`), `run_resume_autostart` (`lib/repair.sh`) | Reads `KERNEL_CMDLINE_FILE` (default `/proc/cmdline`) |
| `remember_state_home` | `record_dotfile`, `save_install_choices`, `write_install_pending` (`lib/choices.sh`), `record_shell_hook` (`lib/shell-hooks.sh`) | Reads `HOME`; calls `log` (`lib/common.sh`) |
| `ensure_user_state_dir` | `record_dotfile`, `save_install_choices`, `write_install_pending` (`lib/choices.sh`), `record_shell_hook` (`lib/shell-hooks.sh`) | None |
| `dotfile_record_file` | `recorded_dotfile_sum`, `record_dotfile`, `update_dotfile`, `copy_dotfile`, `run_dotfile_updates` (`lib/dotfiles.sh`), `preview_install` (`install.sh`), `doctor_check_dotfiles` (`lib/doctor.sh`), `fix_inspect_home_paths` (`lib/repair.sh`) | None (wraps `user_state_file`) |
| `recorded_dotfile_sum` | `preserve_dotfile`, `dotfile_installed_before`, `dotfile_match_state`, `dotfile_update_needs_preservation`, `tests/cases/update-and-pam-only.sh` | None directly (calls `dotfile_record_file`, and `_home_relpath`, `state_path_is_safe` in `lib/paths.sh`) |
| `read_record_lines` | `record_dotfile`, `record_shell_hook` (`lib/shell-hooks.sh`) | Writes caller array named in `$2` (`mapfile -t "$2"`) |
| `record_dotfile` | `update_dotfile`, `copy_dotfile`, `run_dotfile_updates`, `tests/cases/home-files.sh`, `tests/cases/state-and-owner.sh` | None directly (calls `dotfile_record_file`, `read_record_lines`, `ensure_user_state_dir`, `remember_state_home`, and `_home_relpath`, `state_path_is_safe` in `lib/paths.sh`) |
| `dotfile_installed_before` | `update_dotfile` | None directly (calls `recorded_dotfile_sum`, and `home_target_parent_is_safe` in `lib/paths.sh`) |
| `dotfile_match_state` | `dotfile_unchanged`, `inspect_dotfile_status` (`lib/status.sh`) | None directly (calls `recorded_dotfile_sum`, and `_home_relpath` in `lib/paths.sh`, and `is_past_lightxdm_template` in `lib/common.sh`) |
| `dotfile_unchanged` | `update_dotfile`, `doctor_check_session` (`lib/doctor.sh`), `tests/cases/diagnostics-paths.sh` | None directly (calls `dotfile_match_state`, and `home_target_parent_is_safe` in `lib/paths.sh`) |
| `update_dotfile` | `copy_dotfile` | None directly (calls `dotfile_installed_before`, `dotfile_unchanged`, `preserve_dotfile`, `record_dotfile`, `dotfile_record_file`, and `home_target_parent_is_safe`, `check_dotfile_copyable`, `check_dotfile_dir_writable` in `lib/paths.sh`, and `script_cmd`, `log` in `lib/common.sh`) |
| `copy_dotfile` | `copy_gpg_dotfiles`, `copy_dotfiles`, `tests/cases/diagnostics-paths.sh`, `tests/cases/update-and-pam-only.sh`, `tests/cases/state-and-owner.sh` | Reads `UPDATE_RUN`; calls `update_dotfile`, `preserve_dotfile`, `record_dotfile`, `dotfile_record_file`, and `home_target_parent_is_safe`, `check_dotfile_copyable` (`lib/paths.sh`), `log` (`lib/common.sh`) |
| `gpg_autostart_file` | `dotfile_update_targets`, `copy_dotfiles`, `run_dotfile_updates`, `status_collect_dotfiles` (`lib/status.sh`), `doctor_check_dotfiles` (`lib/doctor.sh`), `run_recover` and `fix_inspect_home_paths` (`lib/repair.sh`) | Reads `XDG_CONFIG_HOME`, `HOME`; calls `_normalize_abs_dir_path` (`install.sh`), `log` (`lib/common.sh`) |
| `dotfile_update_targets` | `run_dotfile_updates`, `doctor_check_dotfiles` (`lib/doctor.sh`), `run_recover` (`lib/repair.sh`) | Reads `XDG_CONFIG_HOME`; writes caller array via nameref `result` (`$1`); calls `gpg_autostart_file`, and `home_target_parent_is_safe` (`lib/paths.sh`) |
| `gpg_helper_file` | `copy_dotfiles`, `status_collect_dotfiles` (`lib/status.sh`), `doctor_check_dotfiles` (`lib/doctor.sh`), `fix_inspect_home_dotfiles` (`lib/repair.sh`) | Reads `HOME` |
| `copy_gpg_dotfiles` | `copy_dotfiles`, `fix_apply_home` and `fix_print_plan` (`lib/repair.sh`) | Reads `SCRIPT_DIR`; calls `copy_dotfile` |
| `copy_dotfiles` | `preview_install` and `apply_install` (`install.sh`), `run_recover` (`lib/repair.sh`), `tests/cases/install-options.sh`, `tests/cases/packages.sh`, `tests/cases/sessions.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh`, `tests/cases/update-and-pam-only.sh` (`tests/run.sh`, `tests/cases/{install-options,login,packages,sessions,templates-and-keyring,uninstall}.sh` also override after sourcing `install.sh`) | Reads `HOME`, `SCRIPT_DIR`, `UPDATE_RUN`; calls `gpg_autostart_file`, `gpg_helper_file`, `copy_dotfile`, `copy_gpg_dotfiles`, `preserve_dotfile`, `xinitrc_template` (`lib/sessions.sh`), `check_dotfile_copyable` (`lib/paths.sh`), `log` (`lib/common.sh`) |
| `dotfile_update_needs_preservation` | `preserve_pending_dotfile`, `run_dotfile_updates` | None directly (calls `recorded_dotfile_sum`, `_home_relpath` in `lib/paths.sh`, and `is_past_lightxdm_template` in `lib/common.sh`) |
| `preserve_pending_dotfile` | `run_dotfile_updates` | None directly (calls `dotfile_update_needs_preservation`, `save_edited_dotfile_copy`, `home_target_parent_is_safe` and `check_dotfile_copyable` in `lib/paths.sh`, and `log` in `lib/common.sh`) |
| `run_dotfile_updates` (with nested `_print_dotfile_update_diff`, `_adopt_dotfile_update`, `_dismiss_dotfile_update`) | `run_install_mode` (`install.sh`, `--dotfile-updates <action> [--dry-run]`), `install_main` (`install.sh`, `--update --dotfile-updates <action> [--dry-run]`), `tests/cases/install-options.sh`, `tests/cases/update-and-pam-only.sh` | Reads `HOME`, `EUID`; calls `gpg_autostart_file`, `dotfile_update_targets`, `dotfile_update_needs_preservation`, `preserve_pending_dotfile`, `dotfile_record_file`, `record_dotfile`, `check_template_syntax` (`lib/sessions.sh`), `home_target_parent_is_safe`, `state_path_is_safe`, `check_dotfile_copyable`, `check_dotfile_dir_writable` (`lib/paths.sh`), `log` (`lib/common.sh`) |

### `lib/pam.sh` (extracted: PAM keyring rules, backups and GNOME TTY1 session-type configuration)

- **Source point:** `install.sh`, where `pam_resolve_probe_dir`..`configure_gnome_session_type`
  stood — immediately after `. ".../lib/dotfiles.sh"` (where `copy_dotfiles` stood) and immediately before
  `linked_unit_file` (display-manager handover helpers, now in `lib/display-managers.sh` and
  replaced by `. ".../lib/display-managers.sh"`).
  `keyring_unlock_removed` moved in later (Wave 5), right after `configure_gnome_session_type`,
  from before `run_verify_session` (now in `lib/verify-session.sh`); `preview_pam_only` stays alongside `preview_install`. All top-level sourcing finishes before
  `main "$@"` runs.
- **Entry-script settings, constants & caller-scoped variables:** Reads `install.sh` top-level
  `readonly` constants (all kept in `install.sh`): `SCRIPT_DIR`, `LOGIN_FILE`,
  `GNOME_SESSION_TYPE_DEST`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `AUTOLOGIN_DROPIN_DIR`,
  `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`, `PAM_GNOME_KEYRING_SESSION`,
  `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, and `GNOME_PAM_ENV_LINE`
  (the last four kept in `install.sh` and `uninstall.sh` for the static drift check in
  `tests/cases/sessions.sh`). Reads env overrides `SESSION_ROOT`, `PAM_VENDOR_DIR`, `BASH`, `PATH` (plus
  `HOME`/`XDG_STATE_HOME` via `read_install_choices` and `xinitrc_template`). Reads cross-module
  globals and caller-scoped locals `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM`
  (written in `lib/choices.sh` or `install_main`), `PREVIEW_INSTALLS_PACKAGES` (scoped in
  `preview_install`), `installing_template` (scoped in `preview_install` and `install_main`), and
  `INSTALL_SESSION_GNOME_TEMPLATE` (scoped in `install_main` and set by `prepare_install_session`
  in `lib/sessions.sh`). Writes caller-scoped `LOGIN_PATH_STATE`/`LOGIN_PATH_REASON`
  (`inspect_login_pam_path`), `backend`/`module`/`auth_line`/`session_line`
  (`select_keyring_pam_rules`), and `removals`/`additions` (`plan_keyring_pam_edits`);
  `gnome_pam_restore_cmd` scopes `SAVED_CHOICES_*` local and `needs_gnome_session_type` reads
  `SAVED_CHOICES_DE` and `SAVED_CHOICES_GNOME_SESSION_TYPE` inside its subshell via
  `read_install_choices`.
- **Preview outputs & privilege transition:** Read-only helpers (`pam_resolve_probe_dir`,
  `pam_path_needs_sudo`, `pam_passwordless_auth_before_keyring`, `builtin_de_keyring_backend`,
  `pam_restore_hint`, `gnome_pam_restore_cmd`,
  `check_active_autologin_dropin`, `gnome_session_type_block`, `needs_gnome_session_type`,
  `starts_gnome_session`, `keyring_unlock_removed`) never run `sudo` (`check_active_autologin_dropin` runs
  `enable-autologin.sh --status` with `OVERRIDE_DIR="$AUTOLOGIN_DROPIN_DIR"` and `LOGIN_FILE`).
  Dual-mode helpers (`inspect_login_pam_path`, `read_pam_file`, `check_login_pam_auth`,
  `read_pam_state_file`, `read_pam_backup_file`, `legacy_pam_backup_candidate`, `pam_lines_to_add`,
  `pam_lines_to_remove`, `configure_pam`, `configure_gnome_session_type`) never invoke `sudo` when
  `preview == 1`, printing `PAM keyring: ...` / `GNOME session type: ...` plans (or
  `unknown (needs root)` / `missing (installation would stop)`). Live runs (`preview == 0`, plus
  `require_login_pam_file`, `backup_login_pam_file`, `ensure_safe_state_dir`, `publish_pam_state_file`,
  `adopt_legacy_pam_backup`, `write_keyring_pam_lines`, and `configure_gnome_session_type ... --check`)
  run after `sudo` authentication (`install_main`, `lib/login-mode.sh`, `lib/repair.sh`), probing
  root-only paths via `sudo`, creating or adopting `${LOGIN_FILE}.lightxdm.bak`, publishing edited
  `$LOGIN_FILE` via `publish_login_pam_file` (`lib/common.sh`), and installing `$PAM_KEYRING_STATE`
  / `$GNOME_SESSION_TYPE_DEST` (`publish_pam_state_file`).
- For `--take-pacnew`, `login_pacnew_takeover_check` compares the stripped login with the backup or
  recorded base. On success it prints the SHA-256 of the original snapshot (`login_tmp`) on live
  runs and nothing in preview. On refusal it prints a diff (status 1) or a reason (status 2).
  `install_main` then works in a private `mktemp -d` directory (`TAKE_PACNEW_TMP`) in this order:
  it saves each existing PAM record (`$PAM_KEYRING_STATE`, `$PAM_LOGIN_BASE_STATE`,
  `$GNOME_SESSION_TYPE_DEST`) with `read_pam_state_file` and refuses before any change if one
  cannot be read. It stages the rollback copy: after `sudo cp -p` it reads the staged copy with
  `read_pam_backup_file` and checks its SHA-256 against the snapshot checksum before replacing
  either the previous rollback or the active login, which detects edits captured by the copy but
  does not lock out other editors or detect edits made after the copy. An earlier rollback copy is
  kept aside as `.lightxdm-pre-pacnew-prev.*` before the staged copy is renamed over it. It then
  publishes the checked `.pacnew` copy, runs the post-write check, puts lightXDM's lines back,
  writes the records and the saved choices, and removes the `.pacnew` last. From the takeover on,
  `take_pacnew_exit` is the EXIT hook (HUP, INT and TERM exit through it): on a failure or signal
  after the rollback copy is in place, `take_pacnew_restore` puts the rollback copy back at
  `$LOGIN_FILE` (once the login was replaced), puts back or removes each record, and restores or
  removes the rollback copy, never touching the `.pacnew`; `take_pacnew_cleanup` then drops the
  kept-aside copy and the private directory. A failed login restore keeps this run's rollback copy,
  and `take_pacnew_keep_prev` keeps the kept-aside earlier copy in place and names it.
  Install-choices is user state and is not undone; a rerun takes the same `.pacnew` over again.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/pam.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` as a module
  sourced by `install.sh`); listed in `lint.sh` `scripts=()` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck requires one annotation added by the move:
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
  `tests/cases/state-and-owner.sh` patches `$EUID` only in `install.sh` and `lib/owner.sh` and symlinks
  the other `lib/*.sh` (unaffected);
  `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE` and
  `PAM_{KWALLET,GNOME_KEYRING}_{AUTH,SESSION}` stay `readonly` in `install.sh` (preserving
  `tests/cases/sessions.sh` Case 56's `sed` comparisons against `uninstall.sh`); tests that source `install.sh` and call or override `read_pam_file`,
  `read_pam_backup_file`, `legacy_pam_backup_candidate`, `pam_restore_hint`, `configure_pam`,
  `gnome_session_type_block` and `configure_gnome_session_type` (`tests/run.sh`,
  `tests/docker-arch.sh`,
  `tests/cases/{cli,home-files,install-options,login,options-rollback,packages,pam,rollback-guards,sessions,state-and-owner,templates-and-keyring,uninstall,update-and-pam-only}.sh`)
  work unchanged.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `pam_resolve_probe_dir` | `pam_path_needs_sudo`, `inspect_login_pam_path`, `_validate_shell_hook_remove_candidates` (`lib/shell-hooks.sh`) | None |
| `pam_path_needs_sudo` | `require_login_pam_file`, `read_pam_file`, `read_pam_state_file`, `read_pam_backup_file`, `backup_login_pam_file`, `legacy_pam_backup_candidate`, `pam_lines_to_remove`, `configure_gnome_session_type`, `keyring_unlock_removed`, `login_pacnew_takeover_check` (`lib/pam.sh`), `machine_login_is_fresh` (`lib/owner.sh`), `check_pacnew_rollback_copy` and `install_main` (`install.sh`), `disable_display_managers` (`lib/display-managers.sh`), `login_pacnew_logged` and `saved_install_args` (`lib/choices.sh`), `inspect_gnome_pam_status`, `status_collect_boot` and `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` and `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` and `fix_inspect_systemd_state` (`lib/repair.sh`) | None (calls `pam_resolve_probe_dir`) |
| `inspect_login_pam_path` | `require_login_pam_file`, `configure_pam`, `configure_gnome_session_type`, `login_pacnew_takeover_check`, `saved_install_args` (`lib/choices.sh`), `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; writes caller-local `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`; calls `pam_resolve_probe_dir` |
| `require_login_pam_file` | `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` local; calls `inspect_login_pam_path`, `pam_path_needs_sudo`, `log` (`lib/common.sh`) |
| `read_pam_file` | `install_main` (`install.sh`), `check_login_pam_auth`, `pam_passwordless_auth_before_keyring`, `legacy_pam_backup_candidate`, `pam_lines_to_add`, `pam_lines_to_remove`, `configure_pam`, `login_pacnew_takeover_check` (`lib/pam.sh`), `machine_login_is_fresh` (`lib/owner.sh`), `login_file_replaced_by_package`, `capture_replaced_login_sum` and `saved_install_args` (`lib/choices.sh`), `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `_resolve_password_keyring_backend` and `configure_password_login` (`lib/login-mode.sh`) (`tests/cases/pam.sh` overrides after sourcing `install.sh`) | Reads `LOGIN_FILE`, `PAM_PREVIEW_LOGIN_SRC`; calls `pam_path_needs_sudo` |
| `check_login_pam_auth` | `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; calls `read_pam_file`, `pam_auth_stack_problem` and `log` (`lib/common.sh`) |
| `pam_passwordless_auth_before_keyring` (with nested `_follow_pam_target`, `_walk_pam_auth`) | `configure_pam`, `doctor_check_pam` (`lib/doctor.sh`) | Reads `LOGIN_FILE`, `PAM_VENDOR_DIR`, `SESSION_ROOT`; calls `read_pam_file` |
| `read_pam_state_file` | `install_main` (`install.sh`), `configure_pam`, `login_pacnew_takeover_check`, `login_file_replaced_by_package` and `saved_install_args` (`lib/choices.sh`), `read_gnome_pam_session_type` and `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` (`lib/login-mode.sh`) | None (calls `pam_path_needs_sudo`) |
| `read_pam_backup_file` | `preview_pam_only`, `install_main` and `take_pacnew_restore` (`install.sh`), `backup_login_pam_file`, `pam_lines_to_remove`, `login_pacnew_takeover_check`, `login_file_replaced_by_package` (`lib/choices.sh`) (`tests/cases/pam.sh` overrides after sourcing `install.sh`) | None (calls `pam_path_needs_sudo`) |
| `backup_login_pam_file` | `install_main` (`install.sh`), `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; calls `legacy_pam_backup_candidate`, `pam_path_needs_sudo`, `read_pam_backup_file`, `log` (`lib/common.sh`) |
| `ensure_safe_state_dir` | `configure_pam`, `configure_gnome_session_type`, `publish_pam_state_file` (`lib/pam.sh`), `record_disabled_unit` and `disable_display_managers` (`lib/display-managers.sh`), `prepare_login_base_record` and `record_login_base` (`lib/choices.sh`), `configure_password_login` (`lib/login-mode.sh`) | None (calls `check_state_file_parents` in `lib/common.sh`) |
| `publish_pam_state_file` (subshell) | `take_pacnew_restore` (`install.sh`), `configure_pam`, `configure_gnome_session_type` (`lib/pam.sh`), `record_login_base` (`lib/choices.sh`) | None (calls `ensure_safe_state_dir`) |
| `legacy_pam_backup_candidate` | `backup_login_pam_file`, `adopt_legacy_pam_backup`, `pam_lines_to_remove`, `configure_pam`, `tests/cases/state-and-owner.sh` | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`; carries `SC2016`; calls `pam_path_needs_sudo`, `read_pam_file`, `log` (`lib/common.sh`); passes `-e` patterns (no process substitution) to `grep -Fxq` and fails (logs and returns 1) on status >1 |
| `adopt_legacy_pam_backup` | `configure_pam`, `configure_gnome_session_type` | Reads `LOGIN_FILE`; calls `legacy_pam_backup_candidate`, `log` (`lib/common.sh`) |
| `pam_lines_to_add` | `plan_keyring_pam_edits`, `configure_pam`, `saved_install_args` (`lib/choices.sh`), `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`) | Reads `LOGIN_FILE`; calls `read_pam_file`, `pam_has_keyring_rule` and `log` (`lib/common.sh`); builds `-e` exclusion patterns in bash (no process substitution), distinguishes `grep -Fvx` and `pam_has_keyring_rule` statuses 0/1 from operational failure (>1, logging and returning 1 without emitting partial lines) |
| `pam_lines_to_remove` | `plan_keyring_pam_edits` | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`, `UPDATE_RUN`; calls `pam_path_needs_sudo`, `legacy_pam_backup_candidate`, `read_pam_backup_file`, `read_pam_file`, `log` (`lib/common.sh`); distinguishes `grep -Fxq` statuses 0/1 from operational failure (>1, logging and returning 1 without emitting partial removals) for both `$LOGIN_FILE` and backup comparisons |
| `builtin_de_keyring_backend` | `pam_restore_hint`, `select_keyring_pam_rules` (`lib/pam.sh`), `apply_install` (`install.sh`), `saved_install_args` (`lib/choices.sh`), `doctor_check_pam` (`lib/doctor.sh`), `run_guided_wizard` (`lib/guided.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` and `run_login_mode` (`lib/login-mode.sh`) | None |
| `pam_restore_hint` | `configure_pam` (`lib/pam.sh`), `run_verify_session` (`lib/verify-session.sh`), `saved_install_args` (`lib/choices.sh`), `doctor_check_pam` (`lib/doctor.sh`), `tests/cases/install-options.sh` | Reads `GNOME_SESSION_TYPE_DEST`; calls `builtin_de_keyring_backend` |
| `gnome_pam_restore_cmd` | `run_verify_session` (`lib/verify-session.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`) | Scopes `SAVED_CHOICES_*` local for `read_install_choices` (`NO_PACKAGES`, `PACKAGES`, `KEYRING` unread in module, `SC2034` standalone); calls `keyring_unlock_removed`, `read_install_choices` (`lib/choices.sh`) |
| `pam_write_failed` | `install_main` (`install.sh`), `configure_pam`, `configure_gnome_session_type` | Reads `LOGIN_FILE`; calls `log` (`lib/common.sh`) |
| `write_keyring_pam_lines` | `configure_pam` | Reads `LOGIN_FILE`; carries `SC2024`; calls `publish_login_pam_file` (`lib/common.sh`) |
| `select_keyring_pam_rules` | `configure_pam`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`, `PAM_GNOME_KEYRING_SESSION`; writes caller-local `backend`, `module`, `auth_line`, `session_line`; calls `builtin_de_keyring_backend` |
| `plan_keyring_pam_edits` | `configure_pam`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads caller-local `module`, `auth_line`, `session_line`; clears caller-local `removals`, `additions` upfront and on failure; propagates nonzero from `pam_lines_to_remove` and `pam_lines_to_add` to preview and live callers |
| `configure_pam` | `preview_pam_only`, `preview_install`, `apply_install` and `install_main` (`install.sh`), `fix_apply_system` and `fix_print_plan` (`lib/repair.sh`), `configure_password_login` (`lib/login-mode.sh`), `tests/docker-arch.sh`, `tests/cases/home-files.sh`, `tests/cases/install-options.sh`, `tests/cases/packages.sh`, `tests/cases/pam.sh`, `tests/cases/sessions.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh`, `tests/cases/update-and-pam-only.sh` (`tests/run.sh`, `tests/cases/{install-options,login,sessions,uninstall}.sh` also override after sourcing `install.sh`) | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `AUTOLOGIN_DROPIN_DIR`, `SESSION_ROOT`, `PREVIEW_INSTALLS_PACKAGES`, `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`, `module`, `auth_line`, `session_line`, `backend`, `removals`, `additions` local; calls internal PAM helpers, `prepare_login_base_record` and `record_login_base` (`lib/choices.sh`), `dropin_enables_autologin`, `is_legacy_autologin_override`, `pam_has_keyring_rule`, `script_cmd`, `log` (`lib/common.sh`); preserves sudo-free `unknown (needs root)` previews for unreadable backups and fails on status >1 from deferred `--update` `pam_has_keyring_rule` probes |
| `check_active_autologin_dropin` | `configure_pam`, `run_preflight_checks` (`lib/preflight.sh`) | Reads `AUTOLOGIN_DROPIN_DIR`, `LOGIN_FILE`, `SCRIPT_DIR`, `BASH`; writes caller variable named in `$1` (`printf -v`) or stdout; calls `script_cmd` (`lib/common.sh`) |
| `gnome_session_type_block` | `configure_gnome_session_type`, `inspect_gnome_pam_status` (`lib/status.sh`), `tests/cases/packages.sh` | Reads `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE` |
| `needs_gnome_session_type` | `install_main` (`install.sh`), `configure_gnome_session_type` (`lib/pam.sh`), `run_verify_session` (`lib/verify-session.sh`), `save_install_choices` (`lib/choices.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), `run_login_mode`, `check_password_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads caller-scoped `installing_template`, `INSTALL_SESSION_GNOME_TEMPLATE`, `UPDATE_RUN`, and in its subshell `SAVED_CHOICES_DE`, `SAVED_CHOICES_GNOME_SESSION_TYPE`; scopes `_UWSM_WRAPPED_*` local; calls `starts_gnome_session`, `read_install_choices` (`lib/choices.sh`), `is_builtin_de_id`, `xinitrc_template`, `template_session_exec`, `unwrap_uwsm_start_exec` (`lib/sessions.sh`) |
| `starts_gnome_session` | `needs_gnome_session_type`, `prepare_install_session` (`lib/sessions.sh`) | None (carries `SC2162`) |
| `configure_gnome_session_type` (with nested `block_removed_by_user`, `block_edited_on_update`, `validate_gnome_block`) | `preview_pam_only`, `preview_install`, `apply_install` and `install_main` (`install.sh`), `fix_apply_system` and `fix_print_plan` (`lib/repair.sh`), `run_login_mode` and `check_install_login_paths` (`lib/login-mode.sh`), `tests/docker-arch.sh`, `tests/cases/cli.sh`, `tests/cases/home-files.sh`, `tests/cases/packages.sh`, `tests/cases/pam.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/update-and-pam-only.sh` (`tests/run.sh`, `tests/cases/{install-options,login,packages}.sh` also override after sourcing `install.sh`) | Reads `SCRIPT_DIR`, `LOGIN_FILE`, `GNOME_SESSION_TYPE_DEST`, `PAM_LOGIN_BASE_STATE`, `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` local; carries `SC2024`; calls internal PAM helpers, `prepare_login_base_record` and `record_login_base` (`lib/choices.sh`), `check_install_pam_state_target` and `check_login_pam_edit_dirs` (`lib/login-mode.sh`), `publish_login_pam_file`, `script_cmd`, `log` (`lib/common.sh`) |
| `keyring_unlock_removed` | `gnome_pam_restore_cmd` (`lib/pam.sh`), `run_verify_session` (`lib/verify-session.sh`), `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_pam` (`lib/doctor.sh`) | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`; calls `pam_path_needs_sudo`, `pam_has_keyring_rule` (`lib/common.sh`), requiring conclusive status 1 from `pam_has_keyring_rule` |
| `packaged_login_pam_sha256` | `login_pacnew_takeover_check`, `install_main` (`install.sh`), `tests/docker-arch.sh` | Reads `LOGIN_FILE`, `PACMAN_DB_DIR` (default `/var/lib/pacman`); sets `PACKAGED_LOGIN_SHA256`, `PACKAGED_LOGIN_MTREE` and `PACKAGED_LOGIN_REASON` (callers scope them); runs `pacman -Qqo`/`pacman -Q` and `gzip -dc` on the owning package's local `mtree`, no sudo |
| `login_pacnew_takeover_check` (with nested `print_checked_login_sum`) | `preview_pam_only` and `install_main` (`install.sh`), `tests/cases/pam.sh` | Reads `LOGIN_FILE`, `PAM_LOGIN_BASE_STATE`, `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`; scopes `PAM_PREVIEW_LOGIN_SRC`, `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` local; calls `pam_path_needs_sudo`, `inspect_login_pam_path`, `read_pam_file`, `read_pam_backup_file`, `read_pam_state_file`, `pam_auth_stack_problem` (`lib/common.sh`) |

### `lib/choices.sh` (extracted: install-choices persistence, .pacnew tracking and --update arguments)

- **Source point:** `install.sh`, where `install_choices_file`..`saved_install_de` stood —
  immediately after `preview_install` (staying in `install.sh` alongside `preview_pam_only`) and
  immediately before `authenticate_sudo`. `saved_install_args`, which stood after
  `authenticate_sudo`, moved into the module after `saved_install_de`. `authenticate_sudo` (with
  its conditional `sudo()` non-interactive wrapper) stays in `install.sh` because it is an
  entry-script privilege-elevation helper called across `claim_install_owner`, `install_main`,
  `run_fix` (`lib/repair.sh`) and `run_login_mode` (`lib/login-mode.sh`), unrelated to
  install-choices or `.pacnew`/`--update` state, and its `sudo()` redefinition in
  `--non-interactive` mode applies globally to all subsequent commands. All top-level sourcing
  finishes before `main "$@"` runs.
- **Entry-script settings, cross-module globals & caller-scoped variables:** Reads `install.sh`
  top-level `readonly` constants (all kept in `install.sh`): `LOGIN_FILE`, `PAM_KEYRING_STATE`,
  `PAM_LOGIN_BASE_STATE`, `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`,
  `PAM_GNOME_KEYRING_SESSION`. Reads env override `PACMAN_LOG_FILE` (defaulting via
  `pacman-conf LogFile`, else `/var/log/pacman.log`, in `login_pacnew_logged`), plus `HOME` and
  `XDG_STATE_HOME` via `user_state_file` (`lib/dotfiles.sh`). Reads `PATH_ISSUE_AT`,
  `PERM_OWNER` and `PERM_FIX` (set by `_path_parent_issue`/`perm_fix` in `lib/paths.sh`) in
  `check_install_choices_path`. Writes caller-scoped `SAVED_CHOICES_DE`,
  `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_KEYRING`,
  `SAVED_CHOICES_NO_KEYRING` and `SAVED_CHOICES_GNOME_SESSION_TYPE` in `read_install_choices`, and
  `INSTALL_PENDING_DE`, `INSTALL_PENDING_UPDATE` and `INSTALL_PENDING_STARTED` in
  `read_install_pending`.
  Writes and reads update-tracking globals `UPDATE_RUN`, `UPDATE_RESTORE_PAM` and
  `UPDATE_LOGIN_SUM` (also read in `install.sh`, `lib/desktops.sh`, `lib/pam.sh` and
  `lib/dotfiles.sh`, and set in a subshell by `status_reproduce_args` in `lib/status.sh`). Reads `main`'s
  dynamic-scope `shared_login` via `${shared_login:-1}` in `saved_install_args` (and
  `status_reproduce_args` and `saved_install_command` override `shared_login=0` in a subshell for
  choices-only output).
- **Preview outputs & privilege transition:** User-home choice helpers (`install_choices_file`,
  `install_pending_file`, `install_choices_readable`, `read_install_pending`, `install_de_command`,
  `saved_install_command`, `write_install_pending`, `read_install_choices`, `save_install_choices`,
  `update_install_choices_keyring`, `check_install_choices_path`, `saved_install_de`) never run
  `sudo`; `save_install_choices` writes `$XDG_STATE_HOME/lightxdm/install-choices` atomically
  (`mktemp` + `chmod 644` + `mv -Tf`) and calls `remember_state_home`, and `write_install_pending`
  writes `$XDG_STATE_HOME/lightxdm/install-pending` through the same atomic path as best-effort
  (logging `WARNING` and returning `0` on failure). Dual-mode `.pacnew` and
  `--update` helpers (`login_file_replaced_by_package`, `login_pacnew_logged`,
  `capture_replaced_login_sum`, `start_update_run`, `prepare_login_base_record`,
  `saved_install_args`) never run `sudo` when `preview == 1` (used by `--update --dry-run`,
  `status_reproduce_args`, `saved_install_command` and `doctor_check_pam`); `pacman_log_times` is pure stdin conversion. Live calls
  (`preview == 0`, plus `record_login_base`) run after `sudo` authentication (`install_main`,
  `configure_pam`, `configure_gnome_session_type`), using `sudo` only when `$LOGIN_FILE` or
  `$PAM_LOGIN_BASE_STATE` requires root (for `pacman -Qii`, `stat`, or
  `publish_pam_state_file "$PAM_LOGIN_BASE_STATE"` in `lib/pam.sh`).
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/choices.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` as a module
  sourced by `install.sh`); listed in `lint.sh` `scripts=()` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck requires `SC2034` annotations (no
  existing inline directives are carried):
  - `# shellcheck disable=SC2034` on `read_install_pending` and `read_install_choices` (placed
    above each function definition, not inside its `case` branches where ShellCheck rejects
    directives with `SC1124`) because `INSTALL_PENDING_*` and `SAVED_CHOICES_GNOME_SESSION_TYPE`
    are assigned here and read only outside `lib/choices.sh` (`install.sh`, `lib/status.sh`,
    `lib/doctor.sh`, `lib/repair.sh`, `lib/preflight.sh`, `lib/guided.sh`, and
    `needs_gnome_session_type` in `lib/pam.sh`); the other five `SAVED_CHOICES_*` outputs are read
    inside `lib/choices.sh`.
  - `# shellcheck disable=SC2034` on `local LOGIN_PATH_STATE="" LOGIN_PATH_REASON=""` in
    `saved_install_args` (scoped for `inspect_login_pam_path` in `lib/pam.sh`; only
    `LOGIN_PATH_STATE` is read here).
  (`UPDATE_RUN`, `UPDATE_RESTORE_PAM` and `UPDATE_LOGIN_SUM` are both written and read inside
  `lib/choices.sh`, and `shared_login` uses `${shared_login:-1}`, so standalone ShellCheck does not
  flag them.) Whole-`lib/` copy/symlink fixtures auto-include `lib/choices.sh`;
  `set_owner_cli_case`'s `$root/sim` in `tests/cases/state-and-owner.sh` patches `$EUID` only in
  `install.sh` and `lib/owner.sh` and symlinks the other `lib/*.sh` (unaffected); tests that source
  `install.sh` and call or override `read_install_choices`, `save_install_choices`, `update_install_choices_keyring`,
  `login_file_replaced_by_package`, `login_pacnew_logged`, `start_update_run`, `record_login_base`
  and `saved_install_args` (`tests/cases/{home-files,login,state-and-owner,update-and-pam-only}.sh`)
  work unchanged; `LIGHTXDM_KEYRING_LINES` stays in `install.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `install_choices_file` | `read_install_choices`, `save_install_choices`, `update_install_choices_keyring`, `saved_install_de`, `saved_install_args` (`lib/choices.sh`), `machine_login_is_fresh` (`lib/owner.sh`), `preview_install`, `run_install_mode` and `install_main` (`install.sh`), `update_package_plan` and `update_packages` (`lib/desktops.sh`), `status_collect_choices` (`lib/status.sh`), `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_choices` (`lib/doctor.sh`), `run_login_mode` (`lib/login-mode.sh`) | None directly (wraps `user_state_file` in `lib/dotfiles.sh`, reading `XDG_STATE_HOME`, `HOME`) |
| `install_pending_file` | `read_install_pending`, `write_install_pending` (`lib/choices.sh`), `apply_install` (`install.sh`), `status_collect_choices` (`lib/status.sh`), `doctor_check_choices` (`lib/doctor.sh`) | None directly (wraps `user_state_file` in `lib/dotfiles.sh`, reading `XDG_STATE_HOME`, `HOME`) |
| `install_choices_readable` | `read_install_pending`, `read_install_choices`, `update_package_plan` and `update_packages` (`lib/desktops.sh`) | None directly (calls `state_path_is_safe` in `lib/paths.sh`) |
| `read_install_pending` | `run_install_mode` (`install.sh`, `--update`), `status_collect_choices` (`lib/status.sh`), `doctor_check_choices` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | Writes caller-local `INSTALL_PENDING_DE`, `INSTALL_PENDING_UPDATE`, `INSTALL_PENDING_STARTED` (`SC2034` standalone on `read_install_pending`); calls `install_pending_file`, `install_choices_readable`, `is_valid_de_id` (`lib/sessions.sh`) |
| `install_de_command` | `saved_install_command` (`lib/choices.sh`), `run_install_mode` (`install.sh`, `--update`), `doctor_check_choices` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | None (prints `<cmd> --de <id>` for a built-in desktop or `<cmd> --no-packages --de <id>` otherwise; calls `is_builtin_de_id` in `lib/sessions.sh`) |
| `saved_install_command` | `run_install_mode` (`install.sh`, `--update`), `doctor_check_choices` (`lib/doctor.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | None directly (runs `shared_login=0 saved_install_args 1` in a subshell with stderr dropped, joins lines with `printf %q` after `<install_cmd>`, adds `--no-packages` for custom ids when absent via `is_builtin_de_id` in `lib/sessions.sh`, and falls back to `install_de_command`) |
| `write_install_pending` | `apply_install` (`install.sh`) | Best-effort (logs `WARNING` and returns `0` on failure); calls `install_pending_file`, `state_path_is_safe` (`lib/paths.sh`), `ensure_user_state_dir` and `remember_state_home` (`lib/dotfiles.sh`), `log` (`lib/common.sh`) |
| `read_install_choices` | `update_install_choices_keyring`, `check_install_choices_path`, `saved_install_de`, `saved_install_args` (`lib/choices.sh`), `run_verify_session` (`lib/verify-session.sh`), `apply_install` (`install.sh`), `gnome_pam_restore_cmd` and `needs_gnome_session_type` (`lib/pam.sh`), `status_collect_choices` (`lib/status.sh`), `doctor_check_choices` (`lib/doctor.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `xinitrc_template` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `_resolve_password_keyring_backend` and `run_login_mode` (`lib/login-mode.sh`), `tests/cases/state-and-owner.sh` | Writes caller-local `SAVED_CHOICES_DE`, `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_KEYRING`, `SAVED_CHOICES_NO_KEYRING`, `SAVED_CHOICES_GNOME_SESSION_TYPE` (`SAVED_CHOICES_GNOME_SESSION_TYPE` unread in module, `SC2034` standalone on `read_install_choices`); calls `install_choices_file`, `install_choices_readable`, `is_valid_de_id` (`lib/sessions.sh`); a `de=` value outside the desktop-id character set reads as no saved desktop |
| `save_install_choices` | `update_install_choices_keyring` (`lib/choices.sh`), `apply_install` (`install.sh`), `tests/cases/home-files.sh`, `tests/cases/update-and-pam-only.sh`, `tests/cases/state-and-owner.sh` (`tests/cases/login.sh` overrides after sourcing `install.sh`) | None directly (calls `install_choices_file`, and `state_path_is_safe` in `lib/paths.sh`, `ensure_user_state_dir` and `remember_state_home` in `lib/dotfiles.sh`, `is_builtin_de_id` in `lib/sessions.sh`, `needs_gnome_session_type` in `lib/pam.sh`, `log` in `lib/common.sh`) |
| `update_install_choices_keyring` | `install_main` (`install.sh`, `--pam-only`), `run_login_mode` (`lib/login-mode.sh`), `tests/cases/update-and-pam-only.sh` | Scopes `SAVED_CHOICES_*` local; calls `install_choices_file`, `read_install_choices`, `save_install_choices`, `log` (`lib/common.sh`) |
| `login_file_replaced_by_package` | `capture_replaced_login_sum`, `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `tests/cases/home-files.sh` | Reads `LOGIN_FILE`, `PAM_LOGIN_BASE_STATE`; calls `read_pam_file`, `read_pam_backup_file`, `read_pam_state_file` (`lib/pam.sh`) |
| `pacman_log_times` | `login_pacnew_logged` | None |
| `login_pacnew_logged` | `start_update_run`, `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `tests/cases/update-and-pam-only.sh` | Reads `LOGIN_FILE`, `PAM_LOGIN_BASE_STATE`, `PACMAN_LOG_FILE`; calls `pacman_log_times`, `pam_path_needs_sudo` (`lib/pam.sh`) |
| `capture_replaced_login_sum` | `start_update_run`, `prepare_login_base_record` | Reads `LOGIN_FILE`; writes `UPDATE_LOGIN_SUM`; calls `login_file_replaced_by_package`, `read_pam_file` (`lib/pam.sh`) |
| `start_update_run` | `install_main` (`install.sh`, `--update`), `tests/cases/update-and-pam-only.sh` (`tests/cases/login.sh` overrides after sourcing `install.sh`) | Writes `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM` (reads `UPDATE_LOGIN_SUM`); calls `capture_replaced_login_sum`, `login_pacnew_logged` |
| `prepare_login_base_record` | `configure_pam` and `configure_gnome_session_type` (`lib/pam.sh`) | Reads `UPDATE_RUN`, `UPDATE_LOGIN_SUM`, `PAM_LOGIN_BASE_STATE`; calls `capture_replaced_login_sum`, `ensure_safe_state_dir` (`lib/pam.sh`) |
| `record_login_base` | `install_main` (`install.sh`), `configure_pam` and `configure_gnome_session_type` (`lib/pam.sh`), `tests/cases/pam.sh`, `tests/cases/state-and-owner.sh` | Reads `UPDATE_LOGIN_SUM`, `PAM_LOGIN_BASE_STATE`; calls `ensure_safe_state_dir`, `publish_pam_state_file` (`lib/pam.sh`) |
| `symlinked_state_remedy` | `check_install_choices_path`, `doctor_check_dotfiles` and `doctor_check_choices` (`lib/doctor.sh`), `fix_inspect_home_paths` (`lib/repair.sh`), `record_shell_hook`, `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`) | Reads `XDG_STATE_HOME`, `HOME`, `PATH_ISSUE_AT`; prints the remedy for a symlinked state ancestor (repoint `XDG_STATE_HOME` when the link is `XDG_STATE_HOME` or above it on a path outside HOME, else make it a real directory) |
| `check_install_choices_path` | `saved_install_de`, `saved_install_args` (`lib/choices.sh`), `run_install_mode` and `install_main` (`install.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_login_mode` (`lib/login-mode.sh`) | Reads `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX` (and `SAVED_CHOICES_DE` in a subshell via `read_install_choices`); calls `read_install_choices` (`lib/choices.sh`), `state_path_is_safe`, `check_dotfile_dir_writable`, `perm_fix` (`lib/paths.sh`), `log` (`lib/common.sh`) |
| `saved_install_de` | `run_install_mode` (`install.sh`, `--update`, `--pam-only`), `run_session_log` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`) | Scopes `SAVED_CHOICES_*` local; calls `install_choices_file`, `read_install_choices`, `check_install_choices_path`, `script_cmd` and `log` (`lib/common.sh`) |
| `saved_install_args` | `saved_install_command` (`lib/choices.sh`), `install_main` (`install.sh`, `--update`), `status_reproduce_args` (`lib/status.sh`), `tests/cases/update-and-pam-only.sh`, `tests/cases/state-and-owner.sh` | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`, `PAM_GNOME_KEYRING_SESSION`, `UPDATE_RESTORE_PAM`, and `main`'s `shared_login` (via `${shared_login:-1}`, or subshell `shared_login=0` from `status_reproduce_args` and `saved_install_command`); scopes `SAVED_CHOICES_*` and `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` (`LOGIN_PATH_REASON` unread, `SC2034` standalone) local; calls `install_choices_file`, `read_install_choices`, `check_install_choices_path`, `is_builtin_de_id` (`lib/sessions.sh`), `read_pam_state_file`, `read_pam_file`, `inspect_login_pam_path`, `builtin_de_keyring_backend`, `pam_path_needs_sudo`, `pam_lines_to_add`, `pam_restore_hint` (`lib/pam.sh`), `pam_has_keyring_rule`, `script_cmd`, `log` (`lib/common.sh`) |

### `lib/paths.sh` (extracted: shared home/state path and permission guards)

- **Source point:** `install.sh`, where `_path_parent_issue`..`check_user_template_dirs` stood,
  replaced by `. "$(dirname "${BASH_SOURCE[0]}")/lib/paths.sh"` right after
  `. ".../lib/desktops.sh"` and right before `. ".../lib/x11-startup.sh"`. The module holds two
  runs in their original order:
  - **Run 1:** `_path_parent_issue`..`check_user_template_dirs` (with their leading comments), the
    home/state path and permission guards that `lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh`,
    `lib/shell-hooks.sh`, `lib/preflight.sh`, `lib/choices.sh`, `lib/dotfiles.sh` and
    `lib/sessions.sh` share.
  - **Run 2:** `move_aside_cmd` (with its leading comment), moved up from between
    `enable_autologin` and `display_manager_unit_file` (now in `lib/display-managers.sh`). It is a generic "move a path aside"
    printer, and four of its five callers are not display-manager code.
  All top-level sourcing finishes before `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** reads `HOME`, `XDG_STATE_HOME` and `EUID`.
  Writes the path-result globals `PATH_ISSUE_AT`, `PERM_FIX`, `PERM_OWNER` and `PERM_ADVICE`.
  `lib/choices.sh`, `lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh` and `lib/shell-hooks.sh`
  read them. `follow_home_link` rewrites `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`,
  `XDG_DATA_HOME` and `GNUPGHOME` (`printf -v`). It also writes `HOME_LINK_SESSION_HOME` and
  `HOME_LINK_SESSION_GNUPGHOME`, which `lib/gpg.sh` and `lib/verify-session.sh` read. It reads `HOME_LINK_REAL` and
  `HOME_LINK_ISSUE` from `home_link_is_trusted` (`lib/common.sh`).
- **Preview outputs & privileges:** never runs `sudo`. Every function only inspects paths or
  prints a remedy; `follow_home_link` changes shell variables only.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/paths.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` as a module
  sourced by `install.sh`); listed in `lint.sh` `scripts=()` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck requires two new `SC2034` annotations (no
  existing inline directives are carried), both because the variables are assigned here and read
  only in other modules:
  - `# shellcheck disable=SC2034` on `PATH_ISSUE_AT="$dir"` before `perm_fix u+rwx "$dir"` in
    `check_dotfile_dir_writable` (read by `lib/choices.sh`, `lib/status.sh`, `lib/doctor.sh`,
    `lib/repair.sh` and `lib/shell-hooks.sh`).
  - `# shellcheck disable=SC2034` on the `HOME_LINK_SESSION_HOME`/`HOME_LINK_SESSION_GNUPGHOME`
    assignment in `follow_home_link` (read by `lib/gpg.sh` and `lib/verify-session.sh`).
  Whole-`lib/` copy/symlink fixtures auto-include `lib/paths.sh`. `set_owner_cli_case`'s
  `$root/sim` in `tests/cases/state-and-owner.sh` patches `$EUID` only in `install.sh` and `lib/owner.sh`
  and symlinks the other `lib/*.sh`; it is unaffected: `--set-owner` returns before `install_main` calls `follow_home_link`, so
  `home_link_refusal`'s `$EUID -ne 0` never runs there (reaching it needs an untrusted home link,
  which that fixture does not build). Tests that source `install.sh` and call
  `check_home_dir_safe`, `check_dotfile_dir_writable`, `state_path_is_safe`,
  `home_target_parent_is_safe` or `_home_relpath`
  (`tests/cases/{cli,diagnostics,home-files,state-and-owner}.sh`) work unchanged.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_path_parent_issue` | `home_target_parent_is_safe`, `state_path_is_safe` | Reads `HOME`; writes `PATH_ISSUE_AT` |
| `home_target_parent_is_safe` | `preserve_dotfile`, `preserve_pending_dotfile`, `crash_window_seconds`, `dotfile_installed_before`, `dotfile_unchanged`, `update_dotfile`, `copy_dotfile`, `dotfile_update_targets`, `run_dotfile_updates` (`lib/dotfiles.sh`), `inspect_dotfile_status`, `status_collect_tty1` (`lib/status.sh`), `session_log_source`, `run_session_log` and `doctor_check_dotfiles` (`lib/doctor.sh`), `run_recover`, `fix_inspect_home_paths` (`lib/repair.sh`), `tests/cases/home-files.sh` | Reads `HOME` (scopes `HOME=/` for an absolute XDG autostart path outside `HOME`); calls `_path_parent_issue` |
| `state_path_is_safe` | `recent_launch_attempts_count`, `recorded_dotfile_sum`, `record_dotfile`, `run_dotfile_updates` (`lib/dotfiles.sh`), `install_choices_readable`, `write_install_pending`, `save_install_choices`, `check_install_choices_path` (`lib/choices.sh`), `apply_install` (`install.sh`), `record_shell_hook`, `unrecord_shell_hooks`, `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`), `status_collect_choices` (`lib/status.sh`), `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_dotfiles` and `doctor_check_choices` (`lib/doctor.sh`), `clear_launch_attempt_counters`, `fix_inspect_home_paths` (`lib/repair.sh`), `tests/cases/{diagnostics,home-files}.sh` | Reads `HOME` (scopes `HOME=/` for an absolute state path outside `HOME`); calls `_path_parent_issue` |
| `_home_relpath` | `preserve_dotfile`, `recorded_dotfile_sum`, `record_dotfile`, `dotfile_match_state`, `dotfile_update_needs_preservation` (`lib/dotfiles.sh`), `tests/cases/state-and-owner.sh` | Reads `HOME` |
| `check_dotfile_copyable` | `preserve_dotfile`, `preserve_pending_dotfile`, `update_dotfile`, `copy_dotfile`, `copy_dotfiles`, `run_dotfile_updates` (`lib/dotfiles.sh`), `fix_inspect_home_dotfiles` (`lib/repair.sh`) | Reads `PERM_OWNER`, `PERM_FIX`; calls `perm_fix`, `check_dotfile_dir_writable`, `log` (`lib/common.sh`) |
| `perm_fix` | `check_dotfile_copyable`, `check_dotfile_dir_writable`, `check_install_choices_path` (`lib/choices.sh`), `doctor_check_environment`, `doctor_check_autostart`, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_choices` and `doctor_check_session` (`lib/doctor.sh`), `pause_marker_remedy`, `fix_inspect_home_paths`, `fix_inspect_home_dotfiles` (`lib/repair.sh`) | Reads `HOME`; writes `PERM_FIX`, `PERM_OWNER`, `PERM_ADVICE`; calls `desktop_user` (`lib/owner.sh`) |
| `check_dotfile_dir_writable` | `check_dotfile_copyable`, `update_dotfile`, `run_dotfile_updates` (`lib/dotfiles.sh`), `check_install_choices_path` (`lib/choices.sh`), `record_shell_hook_or_warn`, `_collect_shell_hook_remove_candidates`, `_validate_shell_hook_remove_candidates` (`lib/shell-hooks.sh`), `status_collect_choices` (`lib/status.sh`), `doctor_check_dotfiles` and `doctor_check_choices` (`lib/doctor.sh`), `check_pause_marker_removable`, `run_resume_autostart`, `fix_inspect_home_paths` (`lib/repair.sh`), `tests/cases/diagnostics-paths.sh` | Reads `XDG_STATE_HOME`, `PERM_FIX`; writes `PATH_ISSUE_AT`, `PERM_ADVICE`; calls `perm_fix`, `log` (`lib/common.sh`) |
| `follow_home_link` | `check_home_dir_safe`, `install_main` (`install.sh`) | Reads `HOME`, `EUID`, `HOME_LINK_REAL`; writes `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, `XDG_DATA_HOME`, `GNUPGHOME`, `HOME_LINK_SESSION_HOME`, `HOME_LINK_SESSION_GNUPGHOME`; calls `home_link_is_trusted` (`lib/common.sh`) |
| `home_link_refusal` | `check_home_dir_safe` | Reads `HOME`, `EUID`, `HOME_LINK_REAL`, `HOME_LINK_ISSUE`; calls `home_link_is_trusted` (`lib/common.sh`), `desktop_user` (`lib/owner.sh`) |
| `check_home_dir_safe` | `check_user_template_dirs`, `run_install_mode` and `install_main` (`install.sh`), `desktop_session_missing_reason` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_session_log` and `run_doctor` (`lib/doctor.sh`), `tests/cases/{cli,diagnostics}.sh` | Reads `HOME`; calls `follow_home_link`, `home_link_refusal`, `log` (`lib/common.sh`) |
| `check_user_template_dirs` | `init_xinitrc_template`, `prepare_install_session`, `desktop_session_missing_reason` (`lib/sessions.sh`) | Reads `HOME`; calls `check_home_dir_safe`, `log` (`lib/common.sh`) |
| `move_aside_cmd` (Run 2) | `dm_record_handover_issue` and `display_manager_unit_file` (`lib/display-managers.sh`), `inspect_xauthority_locks`, `check_xauthority` (`lib/checks.sh`), `doctor_check_environment`, `doctor_check_session` and `doctor_check_pam` (`lib/doctor.sh`), `status_print_prose` (`lib/status.sh`), `validate_repair_target_de` (`lib/repair.sh`) | None |

### `lib/display-managers.sh` (extracted: display-manager handover and rollback records)

- **Source point:** `install.sh`, where `linked_unit_file` stood, replaced by
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/display-managers.sh"` right after `. ".../lib/pam.sh"`
  and right before `preview_pam_only`. The module holds three extracted runs in their original
  order, followed by the display-manager config readers:
  - **Run 1:** `linked_unit_file`..`record_and_disable_unit` (with their leading comments).
    `valid_dm_unit` has since moved to `lib/common.sh`.
  - **Run 2:** `display_manager_unit_file`..`disable_display_managers` (with their leading
    comments). `move_aside_cmd` had already moved to `lib/paths.sh`.
  - **Run 3:** `detect_enabled_dms` (with its leading comment), moved up from after
    `. ".../lib/status.sh"`. It is the read-only twin of `disable_display_managers`' enabled-unit
    scan, and only modules call it.
  - **Config readers:** `_dm_config_files`, `_dm_read_ini_keys`, `dm_autologin_user` and
    `dm_default_session` (added after `detect_enabled_dms` to read SDDM/LightDM/GDM/LXDM INI
    configs and user-owned `~/.dmrc` read-only for preflight autologin and default-session
    detection).
  - **Stray comment:** `enable_autologin` first stayed between Run 1 and Run 2 in `install.sh`,
    with the stray `# Disable any installed display managers` comment above it. Wave 5 moved it
    to `lib/login-mode.sh`, and the comment went back above `disable_display_managers`.
  All top-level sourcing finishes before `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** reads the `install.sh` constants
  `DM_LIST`, `DISPLAY_MANAGER_LINK`, `SYSTEMD_DEFAULT_UNIT_DIRS` and `DM_STATE_FILE`, and the env
  overrides `SYSTEMD_UNIT_DIRS`, `SDDM_CONF_DIRS`, `SDDM_CONF`, `LIGHTDM_CONF_DIRS`, `LIGHTDM_CONF`, `GDM_CUSTOM_CONF`,
  `LXDM_CONF` and `HOME` (for `dm_default_session`'s `~/.dmrc` fallback). Reads `UPDATE_RUN` via `${UPDATE_RUN:-0}`.
  `disable_display_managers` writes `install_main`'s `display_manager_disabled` through dynamic
  scope (tests set it at top level before calling), and `dm_default_session` reads its caller's
  `_CUSTOM_SESSION_ENTRIES` through dynamic scope to match ready custom `.desktop` sessions.
  `linked_unit_file`, `dm_record_handover_issue`, `display_manager_losses`, `display_manager_unit_file`, `_dm_read_ini_keys`,
  `dm_autologin_user` and `dm_default_session` write caller variables named in their arguments
  (`printf -v`), and `_dm_config_files` populates the caller array named in `$2` via `local -n`.
  `lib/uninstall-display-managers.sh`, sourced only by `uninstall.sh`, holds uninstall's display-manager rollback;
  both modules judge record units with `valid_dm_unit` (`lib/common.sh`). The module is sourced by `install.sh` only.
- **Preview outputs & privileges:** `linked_unit_file`, `recorded_dm_units`,
  `first_invalid_dm_record_unit`, `check_dm_record_units`, `dm_record_handover_issue`, `check_dm_record_handover`,
  `display_manager_losses`, `check_display_manager_losses`, `display_manager_unit_file`,
  `check_display_manager_unit_file`, `detect_enabled_dms`, `_dm_config_files`,
  `_dm_read_ini_keys`, `dm_autologin_user` and `dm_default_session` never run `sudo`. When `preview == 1`,
  `record_and_disable_unit` and `disable_display_managers` print the plan and run no `sudo`.
  `--update` disables nothing. The live path, after `install_main` or `run_fix` authenticates sudo,
  runs `sudo` for the `DM_STATE_FILE` record (`record_disabled_unit`), `systemctl disable` and
  `systemctl link`.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/display-managers.sh` (`0644`,
  auto-packaged by `aur/aurgen.install.yaml`'s `lib:` section and verified by
  `check_launcher_paths` as a module sourced by `install.sh`); listed in `lint.sh` `scripts=()`
  (checked standalone and via `shellcheck -x -a install.sh`). Standalone ShellCheck requires one
  new annotation (no existing inline directives are carried): `# shellcheck disable=SC2034` on the
  `display_manager_disabled=1` in the `recorded_dm_units` loop of `disable_display_managers`
  (`install_main`'s lowercase local, read only in `install.sh`; ShellCheck reports the variable
  once, so the earlier assignment needs none). The range holds no `$EUID` comparison, so
  `set_owner_cli_case` is unaffected, and whole-`lib/` copy/symlink fixtures auto-include the
  module. Tests that source `install.sh` and call or override `disable_display_managers`,
  `record_and_disable_unit`, `linked_unit_file` or `dm_default_session` work unchanged (`tests/run.sh`,
  `tests/cases/{cli,diagnostics,install-options,login,packages,sessions,state-and-owner,uninstall,update-and-pam-only}.sh`).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `linked_unit_file` | `display_manager_losses`, `record_and_disable_unit`, `display_manager_unit_file`, `doctor_check_boot` (`lib/doctor.sh`), `tests/cases/update-and-pam-only.sh` | Reads `SYSTEMD_UNIT_DIRS`, `SYSTEMD_DEFAULT_UNIT_DIRS`; writes caller variables named in `$2` and `$3` (`printf -v`) |
| `recorded_dm_units` | `disable_display_managers`, `status_collect_boot` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `fix_collect_extra_dm_units` (`lib/repair.sh`) | None (calls `valid_dm_unit` (`lib/common.sh`)) |
| `first_invalid_dm_record_unit` | `check_dm_record_units`, `dm_record_handover_issue`, `run_doctor` (`lib/doctor.sh`), `status_collect_boot` (`lib/status.sh`) | None; prints the first record unit that fails `valid_dm_unit` (on which `uninstall.sh` refuses the whole record) and returns 1 when there is none |
| `check_dm_record_units` | `record_disabled_unit`, `fix_inspect_systemd_state` (`lib/repair.sh`) | Reads `DM_STATE_FILE`; logs the doctor's invalid-unit remedy and returns 1, before any disable (and before sudo for `run_fix`), when the record content in `$1` holds such a unit; calls `first_invalid_dm_record_unit`, `log` (`lib/common.sh`) |
| `dm_record_handover_issue` | `check_dm_record_handover`, `run_preflight_checks` (`lib/preflight.sh`) | Reads `DM_STATE_FILE`; writes caller variables named in `$1` and `$2` (`printf -v`) and returns 0 when the visible, non-symlinked `DM_STATE_FILE` (under a non-symlinked parent) is a real directory or a readable regular record holding a unit `uninstall.sh` refuses, returning 1 otherwise; calls `move_aside_cmd` (`lib/paths.sh`), `first_invalid_dm_record_unit` |
| `check_dm_record_handover` | `preview_install` and `install_main` (`install.sh`) | Reads `UPDATE_RUN` (and `DM_STATE_FILE` via `dm_record_handover_issue`); skips under `--update` and when no display manager is enabled, and refuses a visible real directory or invalid-unit record before sudo; calls `dm_record_handover_issue`, `detect_enabled_dms`, `log` (`lib/common.sh`) |
| `display_manager_losses` | `check_display_manager_losses`, `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`) | Writes the caller variable named in `$1` (`printf -v`); calls `linked_unit_file` |
| `check_display_manager_losses` | `check_display_manager_unit_file`, `fix_inspect_systemd_state` and `run_fix` (`lib/repair.sh`) | None (calls `display_manager_losses`, `log` in `lib/common.sh`) |
| `record_disabled_unit` (subshell) | `record_and_disable_unit` | Reads `DM_STATE_FILE`; calls `ensure_safe_state_dir` (`lib/pam.sh`), `check_dm_record_units` |
| `record_and_disable_unit` | `disable_display_managers`, `fix_apply_system` and `fix_print_plan` (`lib/repair.sh`), `tests/cases/state-and-owner.sh` | Reads `UPDATE_RUN`, `DM_STATE_FILE`; calls `valid_dm_unit` (`lib/common.sh`), `linked_unit_file`, `display_manager_unit_file`, `record_disabled_unit`, `script_cmd` and `log` (`lib/common.sh`) |
| `display_manager_unit_file` | `check_display_manager_unit_file`, `record_and_disable_unit`, `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`) | Reads `DISPLAY_MANAGER_LINK`, `SYSTEMD_UNIT_DIRS`, `SYSTEMD_DEFAULT_UNIT_DIRS`; writes caller variables named in `$1`..`$4` (`printf -v`); calls `linked_unit_file`, `move_aside_cmd` (`lib/paths.sh`) |
| `check_display_manager_unit_file` | `preview_install` and `install_main` (`install.sh`), `run_fix` (`lib/repair.sh`) | Reads `UPDATE_RUN`, `DM_LIST`; calls `display_manager_unit_file`, `check_display_manager_losses`, `log` (`lib/common.sh`) |
| `disable_display_managers` | `preview_install` and `apply_install` (`install.sh`), `fix_apply_system` and `fix_print_plan` (`lib/repair.sh`), `tests/cases/{cli,sessions,state-and-owner,uninstall}.sh` (`tests/run.sh` and `tests/cases/{install-options,login,packages,sessions}.sh` also override it after sourcing `install.sh`) | Reads `DM_LIST`, `DISPLAY_MANAGER_LINK`, `DM_STATE_FILE`, `UPDATE_RUN`; writes `install_main`'s `display_manager_disabled`; calls `record_and_disable_unit`, `recorded_dm_units`, `ensure_safe_state_dir` and `pam_path_needs_sudo` (`lib/pam.sh`), `log` (`lib/common.sh`) |
| `detect_enabled_dms` (Run 3) | `check_dm_record_handover`, `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`), `fix_inspect_systemd_state` (`lib/repair.sh`) | Reads `DM_LIST`, `DISPLAY_MANAGER_LINK` |
| `_dm_config_files` | `dm_autologin_user`, `dm_default_session` | Reads `SDDM_CONF_DIRS`, `SDDM_CONF`, `LIGHTDM_CONF_DIRS`, `LIGHTDM_CONF`, `GDM_CUSTOM_CONF`, `LXDM_CONF`; fills the caller array named in `$2` with the readable, regular, non-symlink config files of display manager `$1` |
| `_dm_read_ini_keys` | `dm_autologin_user`, `dm_default_session` | Sets caller variables from `var=Section:key` specs read in order (last value wins) from the files after `--`, under `LC_ALL=C` |
| `dm_default_session` | `run_preflight_checks` (`lib/preflight.sh`), `tests/cases/preflight.sh` | Reads `SDDM_CONF_DIRS`, `SDDM_CONF`, `LIGHTDM_CONF_DIRS`, `LIGHTDM_CONF` (via `_dm_config_files` for SDDM/LightDM), `HOME` (for a regular, non-symlink, user-owned `~/.dmrc` fallback), and the caller's `_CUSTOM_SESSION_ENTRIES` via dynamic scope; for LightDM, uses `autologin-session=` only when non-empty and `dm_autologin_user` resolves a valid `autologin-user=`, otherwise `user-session=`; maps the default or autologin session to a built-in or ready custom id and `.desktop` entry path; writes caller variables named in `$2` (`printf -v`, or stdout when omitted) and `$3` (`printf -v`, when given); calls `_dm_config_files`, `_dm_read_ini_keys`, `dm_autologin_user` and `suggest_custom_session_id` (`lib/sessions.sh`) |
| `dm_autologin_user` | `run_preflight_checks` (`lib/preflight.sh`), `dm_default_session` (`lib/display-managers.sh`) | Reads `SDDM_CONF_DIRS`, `SDDM_CONF`, `LIGHTDM_CONF_DIRS`, `LIGHTDM_CONF`, `GDM_CUSTOM_CONF`, `LXDM_CONF` (via `_dm_config_files`); writes caller variable named in `$2` (`printf -v`) or stdout; calls `_dm_config_files`, `_dm_read_ini_keys` |

### `lib/owner.sh` (extracted: desktop account identity and machine login owner)

- **Source point:** `install.sh`, where `desktop_user` stood, replaced by
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/owner.sh"` right after `. ".../lib/verify-session.sh"`
  (where `check_keyring_unlocked` stood) and the top-level `DESKTOP_USER=""` (which stays in
  `install.sh` with its comment as entry-script state) and right before `. ".../lib/desktops.sh"`
  (`run_verify_session` is in `lib/verify-session.sh`, and `keyring_unlock_removed`, which stood
  between them, is in `lib/pam.sh`). The module holds one run: **Run 1** is `desktop_user`..`set_machine_owner` (with
  their leading comments). All top-level sourcing finishes before `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** reads `EUID`, `SUDO_USER`,
  `MACHINE_OWNER_FILE`, `MACHINE_OWNER_UID` and `OWNER_NOTE`, which `lib/common.sh` declares or
  writes. `machine_login_is_fresh` reads the `install.sh` constants `DM_STATE_FILE`,
  `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`,
  `AUTOLOGIN_DROPIN_DIR`, `LIGHTXDM_KEYRING_LINES` and `GNOME_PAM_MARKER`. It also checks
  `POLKIT_RULE` (default `/etc/polkit-1/rules.d/49-nopasswd.rules`, read with a local fallback as
  `lib/login-mode.sh` does) with `is_lightxdm_polkit_rule` from `lib/common.sh`. A historical rule, a `.lightxdm.bak` backup or a
  `.lightxdm.absent` marker requires explicit adoption with `--set-owner`. An unmarked foreign
  rule leaves the machine eligible for a first install. `plan_install_owner` and
  `claim_install_owner` read and write `main`'s locals `install_uid`, `shared_login`,
  `claim_owner`, `claim_pending` and `sudo_ready` through dynamic scope, as `lib/choices.sh`
  already reads `shared_login`. `claim_install_owner` also reads `install_main`'s
  `non_interactive`. `lock_machine_owner` (`lib/common.sh`) writes `main`'s `owner_lock_fd`.
  `resolve_desktop_user` writes `install_main`'s `local DESKTOP_USER` copy.
- **Preview outputs & privileges:** `desktop_user`, `resolve_desktop_user` and
  `plan_install_owner` never run `sudo`. `machine_login_is_fresh` runs `sudo test`/`cat`/`sh`
  only when `$1 == 1`. `claim_install_owner` may authenticate `sudo` (`authenticate_sudo`) to
  create the owner directory or read root-only login paths. `set_machine_owner` writes only as
  root and only when `preview == 0`. `write_machine_owner` runs its command prefix (`sudo` from
  `apply_install`, none from `set_machine_owner`).
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/owner.sh` (`0644`, auto-packaged by
  `aur/aurgen.install.yaml`'s `lib:` section and verified by `check_launcher_paths` as a module
  sourced by `install.sh`); listed in `lint.sh` `scripts=()` (checked standalone and via
  `shellcheck -x -a install.sh`). Standalone ShellCheck requires two new annotations (no existing
  inline directives are carried):
  - `# shellcheck disable=SC2154` before the first `authenticate_sudo "$non_interactive" ...` in
    `claim_install_owner` (`install_main`'s lowercase local; ShellCheck reports it once, so the
    second call needs none).
  - `# shellcheck disable=SC2034` on the `shared_login=1 claim_owner=1` after `fresh_rc -eq 0` in
    `claim_install_owner` (`main`'s locals, read outside the module; ShellCheck reports each
    variable once, so the other assignments in `plan_install_owner` and `claim_install_owner` need
    none).
  Whole-`lib/` copy/symlink fixtures auto-include `lib/owner.sh`. Tests that source `install.sh`
  and call `desktop_user` (in `tests/cases/install-options.sh`) work unchanged.
- **`set_owner_cli_case` dependency (`tests/cases/state-and-owner.sh`):** the case needs a root runner. It
  uses real root, else `unshare -r`, else a `$root/sim` copy. On the `--set-owner` path,
  `install_main` returns at `set_machine_owner` before any other `$EUID` check.
  `set_machine_owner` holds the only two comparisons the patch must reach (the root
  create-and-lock branch, and the "Run sudo ... --set-owner" refusal). Its `lib/common.sh` callees
  (`inspect_machine_owner`, `lock_machine_owner`, `script_cmd`, `log`) and `write_machine_owner`
  compare none. `desktop_user` (patched) and `home_link_refusal` (`lib/paths.sh`, unpatched)
  compare `$EUID` too, but `--set-owner` never reaches them. The copy sed-patches `$EUID -eq 0`→`-ge 0` and
  `$EUID -ne 0`→`-lt 0` in the files of its `sim_patched` list (`install.sh` and `lib/owner.sh`)
  and builds `$root/sim/lib` as a real directory holding the patched `lib/owner.sh` and symlinks to
  every other `lib/*.sh`. An unpatched `lib/owner.sh` would send the sim's root-mode cases down the
  non-root branch (rc 1), but only on a host that takes the sim branch (not root, no
  `unshare -r`); as root or with `unshare -r` the sim never runs. So the case first checks, on
  every host, that exactly one of `install.sh` and `lib/*.sh` defines `set_machine_owner()` and
  that this file is in `sim_patched`, and fails otherwise. A later move of `set_machine_owner`
  therefore fails everywhere until the sim patches its new file.
- **Why the whole run moved:** `set_machine_owner` shares `MACHINE_OWNER_*` state,
  `lock_machine_owner` and `write_machine_owner` with the plan/claim helpers, so leaving it (or
  `desktop_user`, which `--set-owner` never calls) in `install.sh` would split the owner area to
  suit a test and keep the fixture constraint invisible.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `desktop_user` | `resolve_desktop_user`, `perm_fix` and `home_link_refusal` (`lib/paths.sh`), `check_xauthority` (`lib/checks.sh`), `inspect_shell_hook_status` and `show_install_status` (`lib/status.sh`), `resolve_setup_shell` and `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`), `tests/cases/install-options.sh` | Reads `DESKTOP_USER`, `EUID`, `SUDO_USER` |
| `resolve_desktop_user` | `plan_install_owner`, `run_guided_wizard` (`lib/guided.sh`) | Reads `EUID`; writes `DESKTOP_USER` (`install_main`'s local copy); calls `desktop_user`, `log` (`lib/common.sh`) |
| `machine_login_is_fresh` | `plan_install_owner`, `claim_install_owner`, `run_doctor` (`lib/doctor.sh`) | Reads `DM_STATE_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`, `AUTOLOGIN_DROPIN_DIR`, `POLKIT_RULE`, `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`. Calls `install_choices_file` (`lib/choices.sh`), `pam_path_needs_sudo` and `read_pam_file` (`lib/pam.sh`), `is_legacy_autologin_override` and `is_lightxdm_polkit_rule` (`lib/common.sh`) |
| `plan_install_owner` | `run_install_mode` and `install_main` (`install.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `run_login_mode` (`lib/login-mode.sh`), `run_fix` (`lib/repair.sh`) | Reads `UPDATE_RUN`, `MACHINE_OWNER_UID`; reads and writes caller-local `install_uid`, `shared_login`, `claim_owner`, `claim_pending`; writes `OWNER_NOTE`; calls `resolve_desktop_user`, `machine_login_is_fresh`, `login_actor_uid`, `inspect_machine_owner`, `machine_owner_matches`, `lock_machine_owner` (`lib/common.sh`) |
| `claim_install_owner` | `install_main` (`install.sh`) | Reads `install_uid`, `non_interactive`, `DESKTOP_USER`, `MACHINE_OWNER_FILE`, `MACHINE_OWNER_UID`; reads and writes `claim_pending`, `sudo_ready`; writes `shared_login`, `claim_owner`, `OWNER_NOTE`; calls `machine_login_is_fresh`, `authenticate_sudo` (`install.sh`), `check_root`, `lock_machine_owner`, `machine_owner_matches` (`lib/common.sh`) |
| `write_machine_owner` (subshell) | `set_machine_owner`, `apply_install` (`install.sh`, with a `sudo` prefix) | Reads `MACHINE_OWNER_FILE` |
| `set_machine_owner` | `install_main` (`install.sh`, `--set-owner`, through `set_owner_cli_case` in `tests/cases/state-and-owner.sh`) | Reads `EUID`, `MACHINE_OWNER_FILE`, `MACHINE_OWNER_UID`, `OWNER_NOTE`; calls `getent passwd` (treating rc 2 as a missing account and any other non-zero exit as a verification failure before any write or `sudo`), `chmod` on the live root path (`a+rx` on the owner directory before the write, `a+r` on the record after it), `write_machine_owner`, `inspect_machine_owner`, `lock_machine_owner`, `script_cmd`, `log` (`lib/common.sh`) |

### Wave 5 (complete)

Wave 5 moves the three seams the Wave 4 sections reserve: the shared home/state path guards
(`paths`), owner/identity, and the display-manager handover. It also records where two stray
helpers go and decides how `install_main` parses its options. The `paths` seam is extracted as
`lib/paths.sh` (section above, which also took `move_aside_cmd`), and the display-manager handover
as `lib/display-managers.sh` (section above). The two stray helpers have moved:
`keyring_unlock_removed` to `lib/pam.sh` and `enable_autologin` to `lib/login-mode.sh` (sections
above). The owner/identity seam is extracted as `lib/owner.sh` (section above), in the same
commit as its `set_owner_cli_case` fixture change.
Function ranges are named by first..last function as they stand in `install.sh` today.

- **Rules carried from Waves 1–4:** each module holds functions only, moved unchanged. The one
  exception is the stray `# Disable any installed display managers` comment above
  `enable_autologin`, which went back above `disable_display_managers`. The module's
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` line goes where its first run stood. Top-level
  constants and state (`DM_LIST`, `DISPLAY_MANAGER_LINK`, `SYSTEMD_DEFAULT_UNIT_DIRS`,
  `DM_STATE_FILE`, the PAM constants, `LIGHTXDM_KEYRING_LINES` and `DESKTOP_USER=""` with its
  comment) stay in `install.sh`. All top-level sourcing still finishes before `main "$@"` runs.
- **Per extraction:** add the module to `lint.sh` `scripts=()`, the Project Structure `lib/`
  comment, the Packaging list and the Lint entries bullet. Then replace its "(planned)" subsection
  with a ``### `lib/<name>.sh` (extracted: ...)`` section in the Wave 4 format. `check_module_docs`
  (`tests/check_repo_integrity.py`) fails as soon as the file is tracked without them. Every
  whole-`lib/` copy/symlink fixture picks up the new module automatically. The one exception is
  `set_owner_cli_case` (see the `lib/owner.sh` section above).
- **Order:** `lib/paths.sh` and `lib/display-managers.sh` first, since neither holds a `$EUID`
  comparison on the `--set-owner` path. `lib/owner.sh` comes last, in the same commit as its
  fixture change.
- **Whole-file checks:** `install.sh` holds no `$EUID` comparison outside `install_main` any
  more: `desktop_user`'s and `set_machine_owner`'s (twice) moved to `lib/owner.sh`, and
  `home_link_refusal`'s to `lib/paths.sh`. The display-manager range (now
  `lib/display-managers.sh`) had none.

#### Stays in `install.sh` after Wave 5

| Function | Reason |
| --- | --- |
| `check_keyring_unlocked` | `--check-keyring` entry point, called only by `install_main` and `run_verify_session`. Stayed after Wave 5; extracted into `lib/verify-session.sh` in Wave 6 |
| `run_verify_session` | `--verify-session` entry point, called only by `install_main`. Stayed after Wave 5; extracted into `lib/verify-session.sh` in Wave 6 |
| `preview_pam_only` | Preview collector called only by `install_main` (reads `OWNER_NOTE` and its arguments). Previews stay with `main`, as in `uninstall.sh` |
| `preview_install` | Preview collector called only by `install_main`; reads `main`'s `shared_login` and scopes `installing_template` local for `needs_gnome_session_type` (`lib/pam.sh`) |
| `authenticate_sudo` | Entry-script privilege helper whose `sudo()` wrapper applies globally (see `lib/choices.sh` above) |
| `print_json_string_array` | Installer override of the `lib/common.sh` printer; it must stay defined after `lib/common.sh` is sourced |
| `_normalize_abs_dir_path` | Shared shell-hook/GPG path helper next to `SHELL_HOOK_{BEGIN,END}`, outside `lib/paths.sh` (callers: `_resolve_env_shell_hook_relpath`, `gpg_autostart_file` in `lib/dotfiles.sh`) |
| `_resolve_env_shell_hook_relpath` | Shared by `shell_hook_relpath` (`lib/shell-hooks.sh`) and `_gpg_conf_relpath` (`lib/gpg.sh`) |
| `_check_home_relpath_safe` | Shared by `check_shell_hook_path_safe` (`lib/shell-hooks.sh`), `validate_setup_gpg` and `apply_gpg_setup` (`lib/gpg.sh`) |
| `_check_fenced_block_markers` | Shared fenced-block reader for `lib/shell-hooks.sh`, `lib/gpg.sh` and `lib/status.sh` |
| `_write_managed_fenced_block` | Shared fenced-block writer for `lib/shell-hooks.sh` and `lib/gpg.sh` |
| `main` | Entry point; scopes the owner and lock locals the modules write through dynamic scope |
| `parse_install_args` | Option parser called only by `install_main`; sets its option locals through dynamic scope (see below) |
| `install_main` | Entry point; declares every option local and runs the modes |

#### `install_main` option parsing (extracted)

- **Layout:** `install_main` (`install.sh`) opens with 56 `local` lines (declaring 64
  variables): the 37 option variables `parse_install_args` sets directly, `seen_opts` (populated
  through `record_seen_opt`), `usage`, `argument_count=$#`, mode/install state, the five
  hoisted shell-hook summary locals, and the `run_install_mode` hand-off locals (including `mode_cmd`). It then calls `parse_install_args` (`install.sh`) as `parse_install_args "$@"`,
  which holds the `while [[ $# -gt 0 ]]; case "$1"` loop of 452 lines (including the `--help`
  heredoc) and calls `record_seen_opt "$opt"` after `esac`. Post-parse validation follows
  (`--set-owner` argument count, `--json` and `--gpg-ssh` pairings). After the parse,
  `install_main` reads no positional parameter.
- **Contract:** the 37 option locals, `seen_opts`, `usage` and `argument_count` stay declared in
  `install_main`. `parse_install_args` declares none of them `local` (only its scratch `opt`), so
  its assignments — and `record_seen_opt`'s appends to `seen_opts` — land in `install_main`'s
  locals through bash dynamic scope. This is the mechanism `plan_install_owner` uses for `main`'s
  `shared_login`, and `validate_setup_gpg` fills `install_main`'s `local -A gpg_edit` the same way
  (through a nameref to the caller's local). The post-parse validation stays in `install_main`,
  because it mixes `return` and `exit` and reads `argument_count`. Behaviour is unchanged: `shift`
  acts on the function's own copy of the arguments; `exit 0` (`--help`) and `exit 1` (errors)
  still end the script, since the call is no subshell; `$0` in `usage` is unchanged.
- **Reasons:** it gives `install_main` (originally roughly 1,420 lines before Wave 6's extractions)
  a named parse phase with one contract (arguments in, `install_main` locals set, exit on bad
  input). Tests can drive that phase by sourcing `install.sh` and calling it from a function that
  declares the locals. It stays in `install.sh` (no `lib/` module) because standalone ShellCheck of
  a module would see 37 assignments read only in `install.sh` (`SC2034` each) and `usage` unassigned
  (`SC2154`). Inside `install.sh` one file holds both sides, so it needed no new suppressions
  (`shellcheck -x -a install.sh` stays clean). It does not shrink `install.sh`; the size win of
  Wave 5 comes from the three modules above.
- **Fixtures:** the loop holds no `$EUID` comparison, and `set_owner_cli_case` patches by text
  wherever it sits in `install.sh`. Tests that run `install.sh` or `main` with arguments work
  unchanged.

### `lib/verify-session.sh` (extracted: session and keyring verification)

- **Source point:** `install.sh`, where `check_keyring_unlocked` stood, replaced by
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/verify-session.sh"` immediately after
  `. ".../lib/common.sh"` and right before `DESKTOP_USER=""` (with its comment) and
  `. ".../lib/owner.sh"`. The module holds two runs in their original order:
  - **Run 1:** `check_keyring_unlocked` (with its leading comment).
  - **Stays put between Run 1 and Run 2:** `DESKTOP_USER=""` with its comment and
    `. "$(dirname "${BASH_SOURCE[0]}")/lib/owner.sh"`.
  - **Run 2:** `run_verify_session` (with its leading comment), moved up from between
    `. ".../lib/owner.sh"` and `. ".../lib/desktops.sh"`.
  All top-level sourcing finishes before `main "$@"` invokes either function. Installer-only:
  `uninstall.sh` and `enable-autologin.sh` never source it.
- **Entry-script settings, globals & env vars:** `check_keyring_unlocked` reads or writes no
  globals. `_verify_session_gpg_query` reads `HOME`, `HOME_LINK_SESSION_HOME`, `GNUPGHOME` and
  `HOME_LINK_SESSION_GNUPGHOME` (set by `follow_home_link` in `lib/paths.sh`) so `gpgconf` and
  `gpg-connect-agent` query or refresh the session's original homedir under a trusted home link.
  `_verify_session_check_gpg` and `_verify_session_check_activation` are dynamic-scope helpers that
  populate `run_verify_session`'s `gpg_*` and `activation_*` locals (reading `SSH_AUTH_SOCK`,
  `WAYLAND_DISPLAY`, and `DISPLAY`).
  `run_verify_session` reads the `install.sh` `readonly` constant `LOGIN_FILE` and env
  vars `HOME`, `XDG_SESSION_ID`, `WAYLAND_DISPLAY`, `DISPLAY`, `XDG_CURRENT_DESKTOP`, `XAUTHORITY`,
  `SSH_AUTH_SOCK`, `SSH_CONNECTION`, `SSH_TTY`, and `PKCHECK_BIN`
  (default `pkcheck`, plus `GNUPGHOME`, `HOME_LINK_SESSION_HOME` and `HOME_LINK_SESSION_GNUPGHOME`
  via `_verify_session_gpg_query`). It scopes `SAVED_CHOICES_DE`, `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`,
  `SAVED_CHOICES_KEYRING` and `SAVED_CHOICES_NO_KEYRING` local for `read_install_choices`
  (`lib/choices.sh`), reading only `SAVED_CHOICES_DE` and `SAVED_CHOICES_NO_KEYRING`.
- **Outputs & privileges:** Without `--sync-env`, all functions in this module are read-only;
  neither mode ever runs `sudo` or writes files (`run_install_mode` refuses `EUID -eq 0` before calling
  them, and `run_verify_session` refuses `--sync-env` over SSH when `SSH_CONNECTION` or `SSH_TTY`
  is set). Each entry point emits prose or `--json` stdout (`--sync-env` refuses `--json`).
  `check_keyring_unlocked` queries the user D-Bus via `busctl --user --auto-start=no` (returning
  `0` unlocked, `1` locked, `2` unavailable); `run_verify_session` inspects `loginctl`,
  `check_keyring_unlocked`, `$pkcheck_bin`, `_verify_session_check_gpg`
  (`gpgconf`/`gpg-connect-agent` `gpg_agent_display`, via `_verify_session_gpg_query` with
  `--no-autostart`), and `_verify_session_check_activation` (`systemctl --user show-environment`
  `activation_display`, checking that `WAYLAND_DISPLAY` or `DISPLAY` matches the systemd user
  environment for portals and D-Bus-activated services). Under `--sync-env`, for whichever of those
  two checks failed, it runs `gpg-connect-agent --no-autostart updatestartuptty /bye` (via
  `_verify_session_gpg_query updatestartuptty`) and/or `dbus-update-activation-environment --systemd`
  with only non-empty variables from `WAYLAND_DISPLAY`/`XDG_CURRENT_DESKTOP` or
  `DISPLAY`/`XAUTHORITY` (or prints `would run: <command>` under `--dry-run`, or keeps the
  activation failure with a note if `dbus-update-activation-environment` is missing), re-runs only
  `_verify_session_check_gpg` and `_verify_session_check_activation`, and returns `0` pass or `1`
  failure from the rechecked results.
- **Package, lint & fixtures:** `/usr/share/lightxdm/lib/verify-session.sh` (`0644`, tracked as
  `100644`, auto-packaged by `aur/aurgen.install.yaml`'s `lib:` section and verified by
  `check_launcher_paths` as a module sourced by `install.sh`); listed in `lint.sh` `scripts=()`
  (checked standalone and via `shellcheck -x -a install.sh`). Standalone ShellCheck requires one
  new annotation (no existing inline directives are carried): `# shellcheck disable=SC2034` on
  `local SAVED_CHOICES_*` in `run_verify_session` (scoped for `read_install_choices` in
  `lib/choices.sh`; `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES` and
  `SAVED_CHOICES_KEYRING` are unread inside the module). Whole-`lib/` copy/symlink fixtures
  (`$xinit_installer` in `tests/cases/sessions.sh`; `$spaced_root` in
  `tests/cases/templates-and-keyring.sh`; `$doc_past_repo` in
  `tests/cases/diagnostics-paths.sh`; `$qemu_fixture` in `tests/cases/packages.sh`; `$past_repo` in
  `tests/cases/state-and-owner.sh`;
  `$lm_case/sim` in `tests/cases/login.sh`) auto-include `lib/verify-session.sh`.
  `set_owner_cli_case`'s `$root/sim` (`tests/cases/state-and-owner.sh`) symlinks every `lib/*.sh` other
  than `lib/owner.sh`, so it picks up `lib/verify-session.sh` automatically and is unaffected
  (neither function compares `$EUID`, and `--set-owner` never calls them). CLI tests in
  `tests/cases/verify-session.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/cli.sh`
  and `tests/qemu/vmtest.py` work unchanged, and
  `tests/cases/templates-and-keyring.sh`'s `doc_path` grep covers `lib/*.sh` automatically (`run_verify_session`
  uses `doc_path polkit-support.md` and `doc_path gpg-agent.md`).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `check_keyring_unlocked` | `run_verify_session`, `run_install_mode` (`install.sh`, `--check-keyring`), CLI tests in `tests/cases/templates-and-keyring.sh` and `tests/qemu/vmtest.py` | None (calls `json_str`, `json_str_or_null`, `log` in `lib/common.sh` and `busctl`) |
| `_verify_session_gpg_query` | `_verify_session_check_gpg`, `run_verify_session` | Reads `HOME`, `HOME_LINK_SESSION_HOME`, `GNUPGHOME`, `HOME_LINK_SESSION_GNUPGHOME` (restores session env locally for `gpgconf --list-dirs agent-ssh-socket`, `gpg-connect-agent --no-autostart 'GETINFO std_startup_env' /bye`, and `gpg-connect-agent --no-autostart updatestartuptty /bye`) |
| `_verify_session_same_display` | `_verify_session_check_gpg`, `_verify_session_check_activation` | None; compares its arguments only (a trailing `.0` screen number of `DISPLAY` is ignored) |
| `_verify_session_check_gpg` | `run_verify_session` | Reads `SSH_AUTH_SOCK`, `WAYLAND_DISPLAY`, `DISPLAY`; writes `run_verify_session` locals `gpg_status`, `gpg_detail`, `gpg_fix`; calls `_verify_session_gpg_query`, `_verify_session_same_display`, `doc_path` (`lib/common.sh`), `gpgconf`, `gpg-connect-agent` |
| `_verify_session_check_activation` | `run_verify_session` | Reads `WAYLAND_DISPLAY`, `DISPLAY`; writes `run_verify_session` locals `activation_status`, `activation_detail`, `activation_fix`, `activation_var`; calls `_verify_session_same_display`, `systemctl` |
| `run_verify_session` | `run_install_mode` (`install.sh`, `--verify-session`), CLI tests in `tests/cases/verify-session.sh`, `tests/cases/cli.sh` and `tests/cases/diagnostics-paths.sh` | Reads `LOGIN_FILE`, `HOME`, `XDG_SESSION_ID`, `WAYLAND_DISPLAY`, `DISPLAY`, `XDG_CURRENT_DESKTOP`, `XAUTHORITY`, `SSH_AUTH_SOCK`, `SSH_CONNECTION`, `SSH_TTY`, `PKCHECK_BIN`, `GNUPGHOME`, `HOME_LINK_SESSION_HOME`, `HOME_LINK_SESSION_GNUPGHOME` (the last three via `_verify_session_gpg_query`); scopes `SAVED_CHOICES_*` local (`NO_PACKAGES`, `PACKAGES`, `KEYRING` unread, `SC2034` standalone); calls `check_keyring_unlocked`, `_verify_session_gpg_query` (`updatestartuptty` with `--no-autostart` under `--sync-env`), `_verify_session_check_gpg`, `_verify_session_check_activation`, `log`, `script_cmd`, `doc_path`, `json_str`, `json_str_or_null` (`lib/common.sh`), `read_install_choices` (`lib/choices.sh`), `xinitrc_template` (`lib/sessions.sh`), `needs_gnome_session_type`, `gnome_pam_restore_cmd`, `keyring_unlock_removed`, `pam_restore_hint` (`lib/pam.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `loginctl`, `$pkcheck_bin`, `dbus-update-activation-environment` |

### Wave 6 (complete)

Status: all six moves are complete — `lib/verify-session.sh` (see
[`lib/verify-session.sh`](#libverify-sessionsh-extracted-session-and-keyring-verification) above),
`resolve_install_desktop` (`install.sh`), `print_install_summary` (`install.sh`),
`apply_install` (`install.sh`), the option-allowlist pre-move (`record_seen_opt`,
`only_options_seen`, `seen_opts` in `install_main`, guards in `run_install_mode`), and
`run_install_mode` (`install.sh`, dispatched in `install_main`).
The functions below sit in `install.sh` in this order: `record_seen_opt`, `only_options_seen`,
`parse_install_args`, `resolve_install_desktop`, `print_install_summary`, `apply_install`,
`run_install_mode`, and `install_main`.

Wave 6 extracts the session-verification seam that Wave 5 marked as a later candidate into
`lib/verify-session.sh` (extracted above), splits the originally 1,061-line `install_main` into
four named phases kept in `install.sh` (`resolve_install_desktop`, `print_install_summary`,
`apply_install` and `run_install_mode`, plus the option-allowlist helpers), and records
why the shared path and fenced-block helpers stay in `install.sh`.

- **Rules carried from Waves 1–5:** each `lib/` module holds functions only, moved unchanged, and
  its `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` line goes where its first run stood.
  Top-level constants and state (including `DESKTOP_USER=""` with its comment,
  `SHELL_HOOK_{BEGIN,END}`, `GPG_CONF_{BEGIN,END}`,
  `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, and `GNOME_PAM_ENV_LINE`)
  stay in `install.sh`. All top-level sourcing
  still finishes before `main "$@"` runs.
- **Per extraction (`lib/verify-session.sh`):** add `lib/verify-session.sh` to `lint.sh`
  `scripts=()`, the Project Structure `lib/` comment, the Packaging list and the Lint entries
  bullet, then replace its `(planned)` subsection with a ``### `lib/verify-session.sh` (extracted: ...)``
  section in the Wave 4–5 format (and update caller citations for `run_verify_session` in the
  `lib/common.sh`, `lib/gpg.sh`, `lib/sessions.sh`, `lib/pam.sh`, `lib/choices.sh` and
  `lib/owner.sh` sections). `check_module_docs` (`tests/check_repo_integrity.py`) rejects a
  `### lib/` heading for an untracked module and fails once the file is tracked if any of those
  lists miss it.
- **Whole-file `$EUID` check:** every remaining `$EUID` comparison in `install.sh` lies inside
  `run_install_mode` (fourteen) and `install_main` (one). Neither
  `lib/verify-session.sh`'s range, `resolve_install_desktop`, `print_install_summary`,
  `apply_install`, the fenced-block helpers, the `~/.config/lightxdm/` config helpers
  (`lightxdm_config_file_path`..`apply_session_journal`), nor the
  `record_seen_opt`/`only_options_seen` helpers compare `$EUID`.
  Keeping the four `install_main` phases in `install.sh` keeps all fifteen comparisons in
  `install.sh` so `set_owner_cli_case` (`tests/cases/state-and-owner.sh`) needs no fixture
  change.
- **Order:** (1) `lib/verify-session.sh` first (extracted) — removes ~340 lines from `install.sh`
  with zero `$EUID` or dynamic-scope risk before touching `install_main`. (2)
  `resolve_install_desktop` (extracted) — smallest `install_main` phase (52-line body
  moved unchanged from pre-Move-2 `install_main`, one caller-scoped variable `de`). (3)
  `print_install_summary` (extracted) — read-only tail phase (originally 76-line body
  moved unchanged from pre-Move-3 `install_main`, now 172 lines after adding
  `autostart_delay` summary output), leaving the live-apply block contiguous for step 4. (4)
  `apply_install` (extracted) — contiguous live-apply and `EXIT`-trap block
  (originally 153-line body moved from pre-Move-4 `install_main`, now 175 lines after adding
  `write_install_pending`, `apply_autostart_delay`, `apply_crash_window` and `apply_session_journal`,
  with the five shell-hook summary locals hoisted into `install_main`). (5)
  **Option-allowlist pre-move** (done, `record_seen_opt`, `only_options_seen`)
  — records each seen option once in `install_main`'s `seen_opts` array inside
  `parse_install_args` (`local opt="$1"`, `record_seen_opt "$opt"`)
  and replaced the 15 hand-kept exclusion lists (now 17 guards in `run_install_mode`
  with `--resume-autostart` and `--crash-window`) with
  `only_options_seen <allowed...>` in the same branch order with the same refusal messages
  (shrinking the mode block from 559 to 522 lines at the time of the move). (6) `run_install_mode`
  last (extracted, 607 lines moved from pre-Move-6 `install_main` [639 lines], 14
  `$EUID` checks, 0/1/2 return-code protocol with fail-closed `*)` guard and recursive `--update`/`--guided` hand-off in
  `install_main`).
- **Expected lint suppressions:**
  - `lib/verify-session.sh`: **one new** standalone suppression — `# shellcheck disable=SC2034` on
    `local SAVED_CHOICES_DE="" SAVED_CHOICES_NO_PACKAGES="" SAVED_CHOICES_PACKAGES="" SAVED_CHOICES_KEYRING="" SAVED_CHOICES_NO_KEYRING=""`
    in `run_verify_session` (moved from `install.sh` in Move 1; `SAVED_CHOICES_NO_PACKAGES`,
    `SAVED_CHOICES_PACKAGES` and `SAVED_CHOICES_KEYRING` are unread inside the module while
    `SAVED_CHOICES_DE` and `SAVED_CHOICES_NO_KEYRING` are read). Zero existing inline directives are
    carried; `shellcheck -x -a install.sh` stays clean.
  - Named phases and allowlist helpers in `install.sh`: **zero new** suppressions, because
    `shellcheck -x -a install.sh` sees `main`, `install_main`, the allowlist helpers and all five
    phase functions in one file. The five existing inline directives in `install_main`,
    `run_install_mode` and `apply_install` stay intact: `SC2034` on `local -A gpg_edit` (stays in
    `install_main`), `SC2034` on `local INSTALL_PENDING_*` (moved with
    `run_install_mode`), `SC2088` on `manual_start="~/.wayland-session"` (stays in
    `install_main`), `SC2154` on the `EXIT` trap (in `apply_install`), and `SC2088` on
    `shell_profile="~/.profile"` (in `apply_install`).

#### Named `install_main` phases (kept in `install.sh`)

- **Why kept in `install.sh`:** (1) All fifteen `$EUID` comparisons remaining in `install.sh`
  sit inside `run_install_mode` (fourteen) and
  `install_main` (the fifteenth in the live elevation check).
  `set_owner_cli_case` (`tests/cases/state-and-owner.sh`) patches `$EUID` by text only in
  `install.sh` and `lib/owner.sh` and symlinks every other `lib/*.sh`; keeping the phases in
  `install.sh` keeps every installer `$EUID` check in the patched files with no fixture change. (2)
  Under the same dynamic-scope contract as `parse_install_args` (`install.sh`, see
  [Wave 5 (complete)](#wave-5-complete)), all four phases and the allowlist helpers read and write
  `install_main`'s locals and `main`'s locals (
  `install_uid`, `shared_login`, `claim_owner`, `claim_pending`, `sudo_ready`). Keeping them in
  `install.sh` lets `shellcheck -x -a install.sh` see declarations and uses in one file with zero
  new suppressions, instead of dozens of standalone `SC2154`/`SC2034` directives in a `lib/`
  module. The allowlist helpers sit right before `parse_install_args` (`record_seen_opt`,
  `only_options_seen`) and the phases sit right after `parse_install_args`
  and before `install_main` (`resolve_install_desktop`, `print_install_summary`,
  `apply_install`, and `run_install_mode`).
- **Dynamic-scope contract:** `install_main` keeps declaring the option/mode locals
  (including `local -a seen_opts=()`), `real_user`,
  `template`/`is_wayland`/`session_dotfile`/`manual_start`, plus the phase hand-off
  locals: `login_shell=""`, `shell_profile=""`, `shell_hint=""`, `SHELL_HOOK_STATUS_STATE=""`,
  `SHELL_HOOK_STATUS_TEXT=""` (hoisted from pre-Move-4 `install_main` so `apply_install`'s
  writes survive to `print_install_summary`), `mode_rc=0`, `mode_dispatch=0`, `saved_args=()`,
  `update_dotfile_action=""`, and `mode_cmd=()` (for `run_install_mode`). None of the phase or allowlist
  functions declares any of those shared variables `local`; each declares only its own scratch
  locals.
- **Option allowlists pre-move (done, before `run_install_mode`):** seventeen mode guards now in
  `run_install_mode` (fifteen from pre-Move-5 `install_main`, plus `--resume-autostart` and
  `--crash-window`) previously
  repeated hand-kept exclusion lists of 10–32 variables, so every new option (most recently
  `-n "$autostart_delay" || -n "$session_journal"`) had to be pasted into all 15 lists by hand.
  Those 17 guards are now per-mode allowlists:
  - **Recording & helper contract:** `install_main` declares `local -a seen_opts=()` (keeping it local so recursive `install_main "${saved_args[@]}"` in `--update` starts with an
    empty array). `parse_install_args` captures `local opt="$1"` before
    `case "$1" in` and calls `record_seen_opt "$opt"` once right after `esac` — early-exit
    arms (`-h | --help`, `*`, missing or invalid option values, `--autologin`+`--password-login`)
    never reach it, every valid option arm is recorded automatically without per-arm boilerplate,
    and `record_seen_opt` deduplicates entries so repeated allowed flags (such as
    `--update --update --dry-run --dry-run --non-interactive --non-interactive` in
    `tests/cases/update-and-pam-only.sh`) keep passing. `record_seen_opt` and
    `only_options_seen` live outside `parse_install_args` (right before it in
    `install.sh`, zero `$EUID` checks, zero new ShellCheck suppressions) so the three `awk` scrapers
    for `parse_install_args()` in `tests/cases/cli.sh`, `tests/cases/completions.sh`,
    and `exclusive_mode_verdicts_case` (`tests/cases/cli.sh`) see the same `case_depth`
    and option arms. `only_options_seen <allowed...>` returns `0` iff every element of `seen_opts`
    matches one of its arguments.
  - **Allowlists (exact same branch order, exact same refusal messages):**
    - `--status`: `! only_options_seen --status --json`
    - `--list-sessions`: `! only_options_seen --list-sessions --json`
    - `--preflight`: `! only_options_seen --preflight --json`
    - `--doctor`: `! only_options_seen --doctor --json`
    - `--recover`: `! only_options_seen --recover --dry-run --de --setup-shell`
    - `--resume-autostart`: `! only_options_seen --resume-autostart --dry-run`
    - `--fix`: `! only_options_seen --fix --dry-run --non-interactive --de`
    - `--update`: `! only_options_seen --update --dry-run --non-interactive --dotfile-updates`
    - `--login-mode`: `! only_options_seen --login-mode --dry-run --non-interactive --de --keyring --no-keyring`
    - `--dotfile-updates`: `! only_options_seen --dotfile-updates --dry-run`
    - `--pam-only`: `! only_options_seen --pam-only --take-pacnew --de --dry-run --non-interactive --no-packages --no-keyring --keyring --no-polkit-rule`
    - `--init-template` (in `run_install_mode`): `! only_options_seen --init-template --de --wayland --uwsm --from-session`
    - standalone `--setup-shell` (in `run_install_mode`, `de_specified == 0`): `! only_options_seen --setup-shell --dry-run`
    - standalone `--setup-gpg` (in `run_install_mode`, `de_specified == 0`): `! only_options_seen --setup-gpg --gpg-ssh --gpg-replace-pinentry --dry-run`
    - standalone `--autostart-delay` (in `run_install_mode`, `de_specified == 0`): `! only_options_seen --autostart-delay --dry-run`
    - standalone `--crash-window` (in `run_install_mode`, `de_specified == 0`): `! only_options_seen --crash-window --dry-run`
    - standalone `--session-journal` (in `run_install_mode`, `de_specified == 0`): `! only_options_seen --session-journal --dry-run`
  - **Untouched guards:** the six `argument_count`-checked modes (`--set-owner` in
    `install_main`, `--shell-snippet`, `--check-keyring`, `--verify-session`,
    `--session-log`, `--guided` in `run_install_mode`) keep their `argument_count` guards — they
    already reject any new option automatically and reject duplicate allowed flags (pinned by
    `set_owner_cli_case` (`tests/cases/state-and-owner.sh`), `tests/cases/templates-and-keyring.sh`,
    `tests/cases/verify-session.sh` and
    the `--guided --guided` row (`tests/cases/login.sh`)). `--list-packages` (in `run_install_mode`) keeps its targeted guards
    so its per-option refusal messages stay verbatim and
    `--list-packages --no-packages --de dwm` (`tests/cases/templates-and-keyring.sh`) still reaches the
    built-in desktop check. A catch-all `only_options_seen` check after those targeted guards refuses
    every other option before the `--de` requirement, with `--no-packages`, `--no-polkit-rule` and
    `--non-interactive` accepted as no-ops. Post-parse and mode prerequisite checks (`--json`, `--gpg-ssh`,
    `--gpg-replace-pinentry` in `install_main`; `--sync-env` and
    `--take-pacnew` in `run_install_mode`) and per-mode value checks (`--setup-shell remove`
    in `--recover`, `--login-mode autologin` in `run_install_mode`, etc.) stay in place.
  - **Preserved-message contract (pinning refusal rows):** keeping the exact branch order and
    verbatim `log` strings preserves every test-pinned message and multi-mode precedence rule:
    - `--status` (`--status cannot be combined with any other option.`): `tests/cases/cli.sh`, `tests/cases/status-and-previews.sh`
       (including precedence over later modes);
      the `--uwsm --status` row (`tests/cases/home-files.sh`), `autostart_delay_cli_case`; `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`);
      `tests/cases/verify-session.sh`.
    - `--list-sessions` (`--list-sessions cannot be combined with any other option (except --json).`):
      `tests/cases/cli.sh` (including precedence);
      the `--uwsm --list-sessions` row (`tests/cases/home-files.sh`), `autostart_delay_cli_case`; `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`).
    - `--preflight` (`--preflight cannot be combined with any other option (except --json).`):
      `tests/cases/cli.sh` (including precedence);
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`).
    - `--doctor` (`--doctor cannot be combined with any other option (except --json).`):
      `tests/cases/cli.sh`; the `--uwsm --doctor` row (`tests/cases/home-files.sh`), `autostart_delay_cli_case`;
      `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`); `tests/cases/verify-session.sh`.
    - `--recover` (`--recover takes only optional --dry-run, --de <id>, and --setup-shell <zsh|fish|auto>.`):
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`).
    - `--resume-autostart` (`--resume-autostart takes only optional --dry-run.`):
      the `--list-packages --resume-autostart`, `--setup-shell zsh --resume-autostart`, `--setup-gpg gnome --resume-autostart`, `--autostart-delay off --resume-autostart`, `--session-journal on --resume-autostart`, `--crash-window default --resume-autostart` rows (`tests/cases/cli-exclusive-mode-verdicts.tsv`) (the `--resume-autostart --recover` row pins
      `--recover` precedence; the `--resume-autostart --update` and `--resume-autostart --fix` rows pin
      precedence over `--update` and `--fix`); root-refusal checks in `resume_autostart_case`
      (`tests/cases/diagnostics-paths.sh`, including its live refusal).
    - `--fix` (`--fix takes only optional --dry-run, --non-interactive, and --de <id>.`):
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`).
    - `--update` (`--update reuses the saved choices and takes only --dry-run, --non-interactive, and --dotfile-updates <diff|accept|dismiss|interactive>; ...`):
      the `--uwsm --update` row (`tests/cases/home-files.sh`), `autostart_delay_cli_case`; `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`);
      the `--de xfce` row (`tests/cases/packages.sh`) (plus a run with repeated allowed flags in `tests/cases/update-and-pam-only.sh`).
    - `--login-mode` (`--login-mode takes only optional --dry-run, --non-interactive, and (with password) ...`):
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`).
    - `--dotfile-updates` (`--dotfile-updates takes only optional --dry-run.`):
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`).
    - `--pam-only` (`--pam-only changes only $LOGIN_FILE and cannot be combined with ...`):
      the `--install-session sway --uwsm --pam-only` row (`tests/cases/home-files.sh`), `autostart_delay_cli_case`; `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`);
      `tests/cases/update-and-pam-only.sh`.
    - `--init-template` (`--init-template takes only --de <id> and optional --wayland, --uwsm and --from-session <path> ...`):
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`);
      `tests/cases/templates-and-keyring.sh`; `tests/cases/uninstall.sh`.
    - standalone `--setup-shell` (`Standalone --setup-shell takes only optional --dry-run ...`):
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`);
      the `--setup-shell zsh --crash-window default`, `--crash-window default --setup-shell zsh` rows (`tests/cases/cli-exclusive-mode-verdicts.tsv`) (precedence over `--autostart-delay`,
      `--crash-window` and `--session-journal`).
    - standalone `--setup-gpg` (`Standalone --setup-gpg takes only optional --gpg-ssh, --gpg-replace-pinentry and --dry-run ...`):
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`);
      the `--setup-gpg gnome --crash-window default`, `--crash-window default --setup-gpg gnome` rows (`tests/cases/cli-exclusive-mode-verdicts.tsv`) (precedence over `--autostart-delay`,
      `--crash-window` and `--session-journal`).
    - standalone `--autostart-delay` (`Standalone --autostart-delay takes only optional --dry-run ...`):
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`); `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`);
      the `--autostart-delay off --crash-window default`, `--crash-window default --autostart-delay off` rows (`tests/cases/cli-exclusive-mode-verdicts.tsv`) (precedence over `--crash-window` and
      `--session-journal`).
    - standalone `--crash-window` (`Standalone --crash-window takes only optional --dry-run ...`):
      the `--list-packages --crash-window default`, `--session-journal on --crash-window default`, `--crash-window default --list-packages`, `--crash-window default --session-journal on`, `--crash-window default --no-packages`, `--crash-window default --no-keyring`, `--crash-window default --no-polkit-rule`, `--crash-window default --password-login` rows (`tests/cases/cli-exclusive-mode-verdicts.tsv`) (the `--list-packages --crash-window default`, `--crash-window default --list-packages` rows pin
      precedence over `--list-packages` without `--de`, the `--session-journal on --crash-window default`, `--crash-window default --session-journal on` rows pin precedence over
      `--session-journal`, within the `--crash-window` matrix block); standalone CLI
      and root-refusal checks in `crash_window_cli_case` (`tests/cases/cli.sh`, including the root
      refusal).
    - standalone `--session-journal` (`Standalone --session-journal takes only optional --dry-run ...`):
      `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`) (its `--list-packages --session-journal on` row pins precedence over `--list-packages`
      without `--de`, while its `--list-packages --de i3 --session-journal on` row pins the `--de` case).
    - All-pairs and adjacent untouched-mode rows that also exercise branch precedence:
      `tests/cases/cli.sh` (all `parse_install_args` pairs for `--status`,
      `--list-sessions`, `--preflight`, `--doctor`, including `--gpg-ssh`,
      `--gpg-replace-pinentry` and `--shell-snippet`),
      `tests/cases/cli.sh` (`--list-packages` login flags),
      `autostart_delay_cli_case` (`tests/cases/home-files.sh`) (`--list-packages` + `--autostart-delay`), and
      `session_journal_exclusive_refusal_case` (`tests/cases/rollback-guards.sh`) (`--shell-snippet`,
      `--check-keyring`, `--verify-session`, `--guided`, `--list-packages`, `--set-owner`,
      `--json`).
- **`run_install_mode` (`install.sh`; extracted, dispatched in `install_main`, 607 lines from
  pre-Move-6 `install_main` [639 lines]):** holds the exclusive/standalone modes and
  option-combination checks, keeping exact branch order (from `if [[ $status_only -eq 1 ]]`
  through the `if [[ $list_only -eq 1 ]]` block, then `return 1`). Post-parse `--set-owner`, `--json`, `--gpg-ssh`,
  `--gpg-replace-pinentry` and `follow_home_link || true`
  stay in `install_main` right before it.
  - **Return-code protocol for "mode handled":** `install_main` calls
    `run_install_mode || mode_dispatch=$?` and dispatches on `mode_dispatch`:
    - `0` (**mode handled**): `install_main` returns `"$mode_rc"`. Each non-recursive
      exclusive or standalone mode handled directly inside `run_install_mode` (`--shell-snippet`,
      `--preflight`, `--doctor`, `--recover`,
      `--resume-autostart`, `--fix`, `--login-mode`,
      `--dotfile-updates`, standalone `--setup-shell`, standalone
      `--setup-gpg`, standalone `--autostart-delay`, standalone
      `--crash-window`, standalone `--session-journal`) records its exit
      code in `mode_rc` and returns `0`. Modes that already `exit` directly (usage errors,
      `--check-keyring`, `--verify-session`, `--session-log`,
      `--list-packages` in `run_install_mode`) keep `exit` unchanged. Using `mode_rc` instead of overloading
      `$?` with a magic sentinel avoids collisions with arbitrary mode exit codes (such as `2` from
      `--check-keyring` or `23` in `STUB_FAIL_STATUS` tests).
    - `1` (**not handled; continue with install**): matched explicitly by `1)`, the
      only dispatch result that continues into installation. No exclusive or standalone mode ran;
      option-combination checks in `run_install_mode`
      passed and fall-through setup branches (`--pam-only` and
      `--install-session` in `run_install_mode`) updated `install_main`'s locals (`de`, `de_specified`,
      `pam_only_saved`, `no_packages`, `install_session*`, `INSTALL_SESSION_GNOME_TEMPLATE`).
    - `2` (**errexit-sensitive dispatch hand-off for `mode_cmd`, `--guided`, and `--update`**):
      running `run_install_mode || mode_dispatch=$?` suppresses `set -e` across the entire dynamic
      call stack inside `run_install_mode` — and bash ignores `set -e` inside any compound command
      (including a subshell `( ... )`) executed in a context where `errexit` is already ignored,
      even if that subshell calls `set -e` explicitly (and even though `$-` still contains `e`).
      Keeping these modes inside `run_install_mode` would therefore silently drop `set -e` on:
      - `show_install_status [--json]` (`--status`), whose JSON path ends with
        `status_print_json; return 0` (in `show_install_status` (`lib/status.sh`)), and
        `list_desktop_sessions [--json]` (`--list-sessions`), which ends with `return 0` in JSON
        mode (in `list_desktop_sessions` (`lib/sessions.sh`)) or finishes `if [[ $found -eq 0 ]]` with status `0` when
        entries exist, causing failed stdout writes (e.g. `/dev/full`) to exit `0` with
        empty or partial output;
      - `init_xinitrc_template` (`--init-template`), which logs warnings (such as missing `uwsm`
        in `init_xinitrc_template` (`lib/sessions.sh`)) before writing the template file, so without `set -e` a
        failed stderr write creates the template before failing on the final `log`;
      - recursive installs in both the bare `install_main "${saved_args[@]}"` and the
        `--update --dotfile-updates` errexit-restoring subshell, as well as
        `run_guided_wizard` → `main "${guided_args[@]}"` (both the preview and the live call in `run_guided_wizard` (`lib/guided.sh`),
        tested by `guided_pkg_fail` in `tests/cases/login.sh`), where `errexit` must stay
        active so a failing live step in `apply_install` aborts immediately into `apply_install`'s
        `EXIT` trap instead of continuing past the failure, disarming the trap, reporting success,
        and (with `--dotfile-updates`) proceeding to `run_dotfile_updates` on a broken update.

      Instead, `install_main` declares `local -a mode_cmd=()` beside its other hand-off
      locals. After option and argument checks, `--status`,
      `--list-sessions`, and `--init-template` populate `mode_cmd`
      with the exact bare command they ran before the move (`show_install_status [--json]`,
      `list_desktop_sessions [--json]`,
      `init_xinitrc_template "$de" "$wayland" "$from_session" "" 0 "$uwsm"`) and
      `return 2`; the `--update` arm runs option/root validation, owner planning and the
      pending/choices checks, saves `update_dotfile_action="$dotfile_updates"` into
      `install_main`'s hand-off local, clears `dotfile_updates=""`, and returns `2`; `--guided`
      validates `argument_count` and returns `2`. In the `2)` branch of
      `case "$mode_dispatch"` in `install_main` (outside `||`, where `set -e` is
      active):
      - **`mode_cmd` hand-off:** before `--guided`, when `[[ ${#mode_cmd[@]} -gt 0 ]]`,
        runs `"${mode_cmd[@]}"` as a bare command outside any `||` so `set -e`
        stops immediately on write errors (and before `--init-template` writes a template after a
        failed log), then executes `return` (keeping the command's exit status so
        `--init-template` keeps exiting with `init_xinitrc_template`'s status).
      - `--guided` (`guided -eq 1`) runs `run_guided_wizard "$dry_run"`
        followed by `return`.
      - `--update` (`update -eq 1`) first runs the upfront `sudo` probe (`pam_path_needs_sudo` on
        `LOGIN_FILE`, its `.lightxdm.bak`, `PAM_KEYRING_STATE` and `PAM_LOGIN_BASE_STATE`, then
        `authenticate_sudo` and `sudo_ready=1`), `start_update_run "$dry_run" || return $?` (or
        `UPDATE_RUN=1` without a shared login), populates `install_main`'s `saved_args` from
        `saved_install_args` (`local saved_output` now in `install_main`) and logs
        `"Updating with the saved choices: ${saved_args[*]}"`, all under live `set -e`, so a failed
        stderr write aborts before `sudo -v` (pinned by `update_sudo_write_error_case` in
        `tests/cases/cli.sh`). It then runs both remaining paths outside `||`:
        - **Bare `install_main` path:** when `[[ -z "$update_dotfile_action" ]]`,
          calls `install_main "${saved_args[@]}"` followed by `return`.
        - **Subshell + `run_dotfile_updates` path:** declares
          `local update_status=0 update_had_errexit=0`, records whether `set -e` is
          active via `if [[ $- == *e* ]]`, disables `errexit` in the outer shell
          with `set +e`, runs the errexit-restoring subshell
          `( [[ $update_had_errexit -eq 0 ]] || set -e; install_main "${saved_args[@]}" )`,
          captures `update_status=$?`, restores `set -e`,
          returns `"$update_status"` if non-zero so `run_dotfile_updates` is skipped
          after a failed update, prints the dry-run dotfile-updates notice when `dry_run -eq 1`,
          declares `local dotfile_updates_status=0`, runs
          `run_dotfile_updates "$update_dotfile_action" "$dry_run" || dotfile_updates_status=$?`,
          and returns `"$dotfile_updates_status"`.
      - **Closed in `authenticate_sudo`:** `run_fix` (`lib/repair.sh`) and `run_login_mode`
        (`lib/login-mode.sh`) call `authenticate_sudo` under `run_install_mode`'s
        `|| mode_rc=$?`, where `set -e` is off; `authenticate_sudo` (`install.sh`) itself now
        exits 1 when its first `log` line fails, so no caller reaches `sudo -v` after a failed
        stderr write, whatever its errexit context (pinned by `auth_sudo_write_error_case` in
        `tests/cases/cli.sh`).
    - `*` (**unexpected dispatch result; fail closed**): the final `*)` arm logs
      `ERROR: Unexpected install-mode dispatch result: $mode_dispatch` and returns
      nonzero (`"$mode_dispatch"` when in `1..255`, otherwise `1`) before any
      installation-side validation, owner planning, elevation, preview, or apply step runs, so a
      future dispatcher error cannot turn a standalone command into an ordinary install (pinned by
      `install_mode_dispatch_guard_case` in `tests/cases/cli.sh`).
  - **Conversion rules inside `run_install_mode`:** because `set -e` is suppressed inside
    `run_install_mode`, bare commands that rely on `set -e` stopping mid-function on write errors
    (`show_install_status`, `list_desktop_sessions`,
    `init_xinitrc_template`) hand off via `mode_cmd` and `return 2` so `install_main` runs
    them bare outside `||`. Every other bare command before `return`/`exit` inside
    `run_install_mode` (`print_shell_snippet`, `list_packages`)
    captures or propagates its non-zero status explicitly (`|| mode_rc=$?` or `|| exit $?`). Likewise, the three `|| return 1` error exits
    (`plan_install_owner` in `--update`, `plan_install_owner` in `--pam-only`,
    and `validate_setup_gpg` in standalone `--setup-gpg`) use `|| { mode_rc=1; return 0; }`
    so they are not misread as "not handled" (`1`). Finally, `--shell-snippet` captures status into
    `mode_rc` and returns `0`, while the bare `return` statements (`mode_cmd`,
    `--guided`, and `--update` bare path) live in `install_main`'s `2)` branch.
- **`resolve_install_desktop` (`install.sh`; extracted, called in `install_main`):** holds the
  `if [[ -z "$de" ]]` auto-detection and interactive-menu block (`detect_de`, `prompt_de_selection`,
  `prompt_detected_de_selection`), moved unchanged (52-line body from pre-Move-2
  `install_main`), reading and writing `install_main`'s `local de` through dynamic scope
  with only its own scratch locals (`detected_output`, `detected_des`, `candidate`,
  `supported_des`, `menu_rc`). Keeps `exit 0` on menu Quit (`menu_rc == 2`) and `exit 1` on
  EOF/error; called as a bare command under `set -e`. Holds no `$EUID` comparison and
  adds zero ShellCheck suppressions.
- **`apply_install` (`install.sh`; extracted, called in `install_main`):** owns the complete
  live-apply and `EXIT`-trap lifecycle, holding the originally 153-line body moved from pre-Move-4
  `install_main` (now 175 lines, after adding `write_install_pending` and
  pending cleanup, `apply_autostart_delay`, `apply_crash_window`,
  and `apply_session_journal`) with only the five shell-hook summary
  locals (`login_shell`, `shell_profile`, `shell_hint`, `SHELL_HOOK_STATUS_STATE`,
  `SHELL_HOOK_STATUS_TEXT`) hoisted into `install_main` (leaving `resolved_setup_shell`,
  `shell_hook_configured`, `SHELL_HOOK_STATUS_{LOGIN_SHELL,KIND,PATH,DISPLAY}`, `main_*`, `saved_*`,
  `SAVED_CHOICES_*` and `pending_file` as `apply_install` scratch locals). Sets the globals
  `install_step=""`, `completed_steps=()` and `RECORDED_PACKAGES=()` (kept global, not `local`,
  because the `EXIT` trap runs after function locals are gone), arms `trap '...' EXIT`
  (carrying `SC2154`), runs every live step (pending marker, owner write,
  `install_packages`, `check_session_commands`, `copy_dotfiles`,
  `refresh_managed_shell_hooks_on_update`, `apply_shell_hook`, `apply_gpg_setup`,
  `apply_autostart_delay`, `apply_crash_window`, `apply_session_journal`,
  `inspect_shell_hook_status` and non-bash login-shell warnings carrying `SC2088`, the
  `shared_login == 1` PAM/GNOME/DM/autologin steps, `save_install_choices` and
  pending-file cleanup), and disarms the trap with `trap - EXIT`. Called
  as a bare command under `set -e` right before `print_install_summary` so every failing
  step aborts with its exact status into the `EXIT` trap (`tests/cases/uninstall.sh`,
  `tests/cases/login.sh`); holds no `$EUID` comparison and adds zero ShellCheck
  suppressions. Pre-trap template checks (declaring `template`, `is_wayland`,
  `session_dotfile`, `manual_start` with `SC2088`) stay in `install_main` right before
  `apply_install`.
- **`print_install_summary` (`install.sh`; extracted, called in `install_main`):** pure
  output-only final phase of `install_main`, holding the originally 76-line body moved unchanged
  from pre-Move-3 `install_main` (now 172 lines, after adding the
  `autostart_delay` summary block and the
  managed-Bash update launcher-selection check), reading `install_main`'s and
  `main`'s locals (`de`, `real_user`, `no_keyring`, `install_login`, `display_manager_disabled`,
  `shared_login`, `autostart_delay`, `session_dotfile`, `is_wayland`, `shell_profile`, `shell_hint`,
  `login_shell`, `manual_start`, `SHELL_HOOK_STATUS_STATE`, `SHELL_HOOK_STATUS_TEXT`) plus
  `UPDATE_RUN` and `SCRIPT_DIR` through dynamic scope with only its own scratch locals
  (`unlock_summary`, `test_summary`, `test_summary_after_then`, `summary_delay`,
  `summary_delay_file`, `summary_delay_line`, `PAUSE_RESUME`, `PAUSE_FIRST`, `pause_run`,
  `managed_bash_update`, `effective_launcher`, `wl_session`, `bash_profile`, `shipped_bash_profile`,
  `bash_profile_text`, `shipped_bash_profile_text`, `wl_reason`, `wl_update_note`, `wl_remedy`,
  `lock_note`). Reordering the `print_install_summary` lines (`unlock_summary`, `test_summary`,
  `test_summary_after_then`) past `save_install_choices` + `trap - EXIT` (in `apply_install`) has no side
  effects (those lines only read `display_manager_disabled`, `no_keyring`, `install_login` and
  `SCRIPT_DIR` via `script_cmd enable-autologin.sh`, none of which those `apply_install` lines modify). Handles
  the `shared_login == 0` short summary (`return 0` skipping the lock warnings), keeps `ambiguous`,
  paused `no-autostart` (via `pause_marker_remedy`), and non-bash missing-hook (`-n "$shell_profile"`)
  handling ahead of automatic-start promises, then — only when `UPDATE_RUN == 1` and the managed Bash
  hook is in use (`login_shell == *bash`, `SHELL_HOOK_STATUS_STATE == configured`, a regular
  non-symlink `~/.bash_profile` that contains the complete `$SCRIPT_DIR/dotfiles/.bash_profile` as
  one block, the containment rule `shell_file_has_trigger` uses, so lines added before or after it
  still count while an edit inside it keeps the plain wording) — predicts the
  effective TTY1 launcher with `[[ -f "$wl_session" && -x "$wl_session" ]]` and
  `session_command_exists startx` (`lib/sessions.sh`, matching `dotfiles/.bash_profile` and
  `lib/status.sh`) so shadowed X11 updates and disabled/missing/non-regular Wayland updates report
  the retained launcher, `startx` fallback, or absence of a launcher and its remedy at the end of
  the update phase (before any subsequent `--dotfile-updates` review), while custom/non-bash hooks
  and healthy or explicit runs retain their existing Wayland/X11 wording; finishes with the
  auto-start delay note and GNOME / `light-locker` screen-lock warnings. Called as a bare command under `set -e` right after `apply_install`;
  holds no `$EUID` comparison and adds zero ShellCheck suppressions.
- **What stays in `install_main` (447 lines):** local declarations (including `seen_opts`, shell-hook summary locals, and `run_install_mode`
  hand-off locals including `mode_cmd`), `parse_install_args "$@"`,
  post-parse validation and `follow_home_link || true`, `run_install_mode` dispatch
  and `mode_cmd` / recursive `--guided` / `--update` hand-off (failing closed on
  unexpected dispatch results), custom `--de`
  validation / home checks / `plan_install_owner` / `dry_run` preview / pre-sudo checks /
  `claim_install_owner` / `sudo` elevation (holding the fifteenth `$EUID` check), `resolve_install_desktop` (extracted), template & login-path checks + live
  `--pam-only` + live `--install-session` template creation + template syntax/self checks,
  `apply_install` (extracted), and `print_install_summary` (extracted).

#### Fenced-block helpers (stay in `install.sh`)

- **Current ranges & interleaving:** five internal `_`-prefixed helpers totaling 170 lines sit in
  two runs interleaved with module source lines and constants in `install.sh`:
  - **Run 1 (57 lines):** `_normalize_abs_dir_path`..`_resolve_env_shell_hook_relpath` (`install.sh`)
    (each with a leading comment). `_normalize_abs_dir_path` rejects relative paths,
    embedded newlines (before `IFS=/ read`), and `..` segments without resolving symlinks;
    `_resolve_env_shell_hook_relpath` falls back to the default for empty/relative overrides,
    enforces `$HOME` containment, prints accurate refusal diagnostics when `strict=1` (newlines vs.
    `..` vs. outside `$HOME`), and stays quiet when `strict=0`. Callers: `gpg_autostart_file`
    (`lib/dotfiles.sh`), `shell_hook_relpath` (`lib/shell-hooks.sh`) and `_gpg_conf_relpath`
    (`lib/gpg.sh`).
  - **Interleaved:** `. ".../lib/{checks,preflight,guided,doctor,repair}.sh"`
    and `SHELL_HOOK_BEGIN`/`SHELL_HOOK_END`.
  - **Run 2 (119 lines):** `_check_home_relpath_safe`..`_write_managed_fenced_block` (`install.sh`)
    (with a leading comment for `_write_managed_fenced_block`). Callers:
    `check_shell_hook_path_safe`, `check_shell_hook_markers` and `_write_managed_shell_hook_block`
    (`lib/shell-hooks.sh`), `validate_setup_gpg` and `apply_gpg_setup`
    (`lib/gpg.sh`), and `inspect_gpg_setup_status` (`lib/status.sh`).
  - **Followed by:** `. ".../lib/shell-hooks.sh"`,
    `GPG_CONF_BEGIN`/`GPG_CONF_END`, and `. ".../lib/{gpg,login-mode}.sh"`.
- **Decision: stay in `install.sh`.**
  - **Too small and split in purpose for a new module:** adding a 25th `lib/` module (with
    `lint.sh`, `docs/development.md` and `check_module_docs` bookkeeping) for 54 lines of marker
    helpers (`_check_fenced_block_markers`..`_write_managed_fenced_block`), 119 lines
    of Run 2, or 170 lines mixing `lib/dotfiles.sh`'s path normalizer (`_normalize_abs_dir_path`)
    into a fenced-block module buys little cohesion while `SHELL_HOOK_{BEGIN,END}` and
    `GPG_CONF_{BEGIN,END}` must stay in `install.sh` regardless.
  - **Poor fit for existing modules:** moving only the three path helpers
    (`_normalize_abs_dir_path`, `_resolve_env_shell_hook_relpath`, `_check_home_relpath_safe`) into
    `lib/paths.sh` splits the shell-hook/GPG helper set across two files and leaves 54 lines of
    marker helpers behind, whereas moving all five into `lib/paths.sh` mixes text-block editing
    into a path/permission-guard module. Moving them into `lib/shell-hooks.sh` or `lib/gpg.sh`
    would couple sibling feature modules (`lib/gpg.sh`, `lib/status.sh`, `lib/dotfiles.sh`) to each
    other, and moving them into `lib/common.sh` would load installer-only helpers into
    `uninstall.sh` and `enable-autologin.sh` (`cleanup_shell_hooks` (`lib/uninstall-home.sh`) uses its own `awk`
    marker logic).
  - **Harmless interleaving & future trigger:** because all top-level sourcing finishes before
    `main "$@"` runs, interleaving with the module source lines and marker constants has no runtime cost, and none of
    the five helpers compares `$EUID` or needs a ShellCheck suppression. Revisit only if a third
    installer feature later manages fenced blocks; both runs already accept markers as arguments
    and would move cleanly with zero new standalone suppressions.

#### Stays in `install.sh` after Wave 6

| Function | Reason |
| --- | --- |
| `check_pacnew_rollback_copy` | Shared `--take-pacnew` rollback-copy symlink/type check called by `preview_pam_only` (read-only) and `install_main` (with `sudo` probes) |
| `take_pacnew_restore` | `--take-pacnew` undo called by `take_pacnew_exit` and `install_main`'s post-write check: puts back the login file (stage 2), the PAM records and the earlier rollback copy; reads the `TAKE_PACNEW_*` globals |
| `take_pacnew_exit` | EXIT hook `install_main` sets for a live `--take-pacnew` run: undoes an unfinished takeover, cleans up and keeps the exit status |
| `take_pacnew_cleanup` | Removes the kept-aside earlier rollback copy and the private `TAKE_PACNEW_TMP` directory (callers: `take_pacnew_exit`, `install_main`) |
| `take_pacnew_keep_prev` | After a failed login restore, keeps the kept-aside earlier rollback copy, names it, and clears `TAKE_PACNEW_PREV` so `take_pacnew_cleanup` leaves it (callers: `take_pacnew_exit`, `install_main`) |
| `preview_pam_only` | Preview collector called only by `install_main` (reads `OWNER_NOTE` and its arguments). Previews stay with `main` |
| `preview_install` | Preview collector called only by `install_main`; reads `main`'s `shared_login` and scopes `installing_template` local for `needs_gnome_session_type` (`lib/pam.sh`) |
| `authenticate_sudo` | Entry-script privilege helper whose `sudo()` wrapper applies globally (see `lib/choices.sh` above) |
| `print_json_string_array` | Installer override of the `lib/common.sh` printer; must stay defined after `lib/common.sh` is sourced |
| `_normalize_abs_dir_path` | Shared path normalizer kept in `install.sh` (see Fenced-block helpers above; callers: `_resolve_env_shell_hook_relpath`, `gpg_autostart_file` in `lib/dotfiles.sh`) |
| `_resolve_env_shell_hook_relpath` | Shared env-override path helper kept in `install.sh` (callers: `lib/shell-hooks.sh`, `lib/gpg.sh`) |
| `_check_home_relpath_safe` | Shared home-relative path guard kept in `install.sh` (callers: `lib/shell-hooks.sh`, `lib/gpg.sh`) |
| `_check_fenced_block_markers` | Shared fenced-block marker validator kept in `install.sh` (callers: `lib/shell-hooks.sh`, `lib/gpg.sh`, `lib/status.sh`) |
| `_write_managed_fenced_block` | Shared fenced-block writer kept in `install.sh` (callers: `lib/shell-hooks.sh`, `lib/gpg.sh`) |
| `lightxdm_config_file_path` | Prints the trimmed `~/.config/lightxdm/<name>` path under `HOME` (callers: `_check_lightxdm_config_file_path`, `_write_lightxdm_config_file`, `apply_autostart_delay`, `apply_crash_window`, `apply_session_journal`) |
| `_check_lightxdm_config_file_path` | Shared `~/.config/lightxdm` path guard for `check_autostart_delay_path`, `check_crash_window_path`, `check_session_journal_path` and `_write_lightxdm_config_file` |
| `_write_lightxdm_config_file` | Creates `~/.config/lightxdm`, re-checks path safety via the caller's check function, and atomically writes `<name>` with mode `0644` (callers: `apply_autostart_delay`, `apply_crash_window`, `apply_session_journal`) |
| `check_autostart_delay_path` | Validates `--autostart-delay` values (`1-30` or `off`) and path safety (callers: `apply_autostart_delay`, `_write_lightxdm_config_file` indirect, `install_main`) |
| `check_crash_window_path` | Validates `--crash-window` values (`30-300` or `default`) and path safety (callers: `apply_crash_window`, `_write_lightxdm_config_file` indirect, `install_main`) |
| `check_session_journal_path` | Validates `--session-journal` values (`on` or `off`) and path safety (callers: `apply_session_journal`, `_write_lightxdm_config_file` indirect, `install_main`) |
| `apply_autostart_delay` | Atomically writes or removes `~/.config/lightxdm/autostart-delay` without `sudo` (callers: `run_install_mode`, `install_main`, `apply_install`) |
| `apply_crash_window` | Atomically writes or removes `~/.config/lightxdm/crash-window` without `sudo` (callers: `run_install_mode`, `install_main`, `apply_install`) |
| `apply_session_journal` | Atomically creates or removes `~/.config/lightxdm/session-journal` without `sudo` (callers: `run_install_mode`, `install_main`, `apply_install`) |
| `main` | Entry point; scopes the owner and lock locals the modules write through dynamic scope |
| `record_seen_opt` / `only_options_seen` | Dynamic-scope option-recording and allowlist helpers for `install_main`'s `seen_opts` array; kept beside `parse_install_args` with zero `$EUID` checks or new ShellCheck suppressions |
| `parse_install_args` | Option parser called only by `install_main`; sets its option locals and records `seen_opts` through dynamic scope |
| `resolve_install_desktop` | Desktop detection and menu phase (extracted); reads/writes `install_main`'s `de` through dynamic scope with only its own scratch locals |
| `print_install_summary` | Read-only completion summary and screen-lock warning phase (extracted); reads `install_main`'s and `main`'s locals through dynamic scope with only its own scratch locals |
| `apply_install` | Live-apply phase (extracted) owning the `EXIT` trap, `save_install_choices` and dynamic-scope writes to `install_main`'s shell-hook summary locals |
| `run_install_mode` | Exclusive-mode dispatcher and option-combination validator (extracted); holds 14 `$EUID` checks and reads/writes `install_main`'s and `main`'s locals through dynamic scope |
| `install_main` | Entry-point orchestrator; declares the shared locals, runs post-parse checks, `run_install_mode` dispatch (explicit `1)` continuation, `mode_cmd` and recursive `--guided`/`--update` outside `||`, and fail-closed `*)` guard), preview, elevation (`$EUID` in `install_main`), pre-apply checks and the remaining named phases |

#### Follow-up items

<!-- dated-record: line numbers as of the commit that wrote it -->
This is a dated record: its line numbers are as of the commit that wrote it.

Ordered; one item per move. All six Wave 6 items are complete (each `[x]` item keeps its pre-move
evidence lines).

```text
- [x] Extract lib/verify-session.sh from install.sh
  - Mode: code
  - Rationale: Removes the 340-line session/keyring verification seam (Wave 5's last candidate module) from install.sh before refactoring install_main, with zero $EUID or dynamic-scope coupling.
  - Evidence: install.sh:40-96 check_keyring_unlocked and :102-384 run_verify_session; DESKTOP_USER="" and lib/owner.sh sit between them at :98-100; docs/development.md "Wave 6 (planned)" specifies the seam.
  - Surfaces: install.sh, lint.sh, docs/development.md
  - New Surfaces: lib/verify-session.sh
  - Development: Move check_keyring_unlocked..run_verify_session (install.sh:40-96 and :102-384, unchanged with leading comments) into lib/verify-session.sh (mode 100644), adding `# shellcheck disable=SC2034` on `local SAVED_CHOICES_*` in run_verify_session (install.sh:110); replace install.sh:40 with `. "$(dirname "${BASH_SOURCE[0]}")/lib/verify-session.sh"` while keeping DESKTOP_USER="" and lib/owner.sh (:98-100) right below it; add lib/verify-session.sh to lint.sh scripts=(), docs/development.md Project Structure, Packaging, Lint entries, replace its Wave 6 planned subsection with "### `lib/verify-session.sh` (extracted: ...)", and update run_verify_session caller citations.
  - Acceptance: tests/cases/sessions.sh --check-keyring and --verify-session rows, tests/cases/cli.sh --json rows, tests/cases/packages.sh set_owner_cli_case, tests/cases/sessions.sh doc_path grep, lint.sh (standalone and -x -a), and check_repo_integrity.py (check_launcher_paths, check_module_docs) all pass.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract resolve_install_desktop inside install.sh
  - Mode: code
  - Rationale: Isolates desktop auto-detection and menu selection into a named phase inside install.sh with the smallest dynamic-scope surface (only `de`).
  - Evidence: install.sh:1458-1509 (pre-Move-1 :1795-1846) held `if [[ -z "$de" ]]` detection and `prompt_de_selection` / `prompt_detected_de_selection` menu handling; extracted to `resolve_install_desktop` at install.sh:740-793, called at :1515.
  - Surfaces: install.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Move the `if [[ -z "$de" ]]` block (install.sh:1458-1509) into `resolve_install_desktop` defined after `parse_install_args` and before `install_main`, reading and writing `install_main`'s `local de` through dynamic scope; call `resolve_install_desktop` directly in `install_main` under `set -e`; mark the phase extracted in Wave 6 docs.
  - Acceptance: All desktop-detection and menu tests in tests/cases/sessions.sh (single, none, multi, Quit rc 2, EOF rc 1) pass unchanged; zero new ShellCheck suppressions; install.sh passes shellcheck -x -a.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract print_install_summary inside install.sh
  - Mode: code
  - Rationale: Separates the read-only completion summary and screen-lock warnings from live installation writes, leaving the live-apply and EXIT-trap range contiguous for the next move.
  - Evidence: install.sh:1709-1725 built `unlock_summary`/`test_summary`/`test_summary_after_then` right before `save_install_choices` + `trap - EXIT` (:1727-1744), and :1745-1803 printed the summary and GNOME/light-locker warnings; extracted to `print_install_summary` at install.sh:797-875, called at :1808.
  - Surfaces: install.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Move install.sh:1709-1725 and :1745-1803 into `print_install_summary` defined beside `resolve_install_desktop`, reading `install_main`'s and `main`'s locals through dynamic scope, and call `print_install_summary` right after `trap - EXIT`; keep `:1727-1744` (`save_install_choices` and `trap - EXIT`) immediately after the live steps; mark the phase extracted in Wave 6 docs.
  - Acceptance: Summary output for non-owner (`shared_login == 0`), ambiguous shell hook, paused `no-autostart`, Wayland, X11, non-bash shell without hook, disabled display manager, `--autologin`, `--password-login`, and GNOME/light-locker warnings passes all existing tests unchanged; zero new ShellCheck suppressions.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract apply_install inside install.sh
  - Mode: code
  - Rationale: Encapsulates the contiguous live installation steps and the complete EXIT-trap lifecycle (arm through `save_install_choices` and disarm) in one named phase.
  - Evidence: install.sh:1655-1807 holds the contiguous EXIT trap setup, live steps, `save_install_choices` (:1790-1806), and `trap - EXIT` (:1807); `:1708-1710` declares the five shell-hook summary locals read by `print_install_summary`; extracted to `apply_install` at install.sh:879-1033, called at :1814.
  - Surfaces: install.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Hoist `login_shell=""`, `shell_profile=""`, `shell_hint=""`, `SHELL_HOOK_STATUS_STATE=""` and `SHELL_HOOK_STATUS_TEXT=""` into `install_main`'s locals; move the contiguous EXIT-trap + live-step + `save_install_choices` + `trap - EXIT` block into `apply_install` (keeping `install_step`, `completed_steps` and `RECORDED_PACKAGES` global, and carrying the existing `SC2154` trap and `SC2088` `~/.profile` directives); call `apply_install` as a bare command under `set -e` right before `print_install_summary`; mark the phase extracted in Wave 6 docs.
  - Acceptance: All `STUB_FAIL_STEP` / `EXIT`-trap tests in tests/cases/uninstall.sh, tests/cases/sessions.sh, tests/cases/options-rollback.sh and tests/cases/login.sh (guided_pkg_fail), plus non-bash shell-hook summary tests, pass unchanged; zero new ShellCheck suppressions.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Replace hand-kept exclusive-mode exclusion lists with option allowlists in install.sh
  - Mode: code
  - Rationale: Every new option currently has to be pasted by hand into 15 exclusive-mode exclusion lists across `install_main` (as `--autostart-delay` and `--session-journal` just did); switching those 15 guards to `only_options_seen <allowed...>` first shrinks the mode block and eliminates that per-option tax before `run_install_mode` moves it.
  - Evidence: pre-Move-5 install.sh:1392,1410,1439,1458,1477,1507,1532,1626,1657,1709,1733,1822,1844,1861,1877 each repeated 10–32-variable exclusion lists (replaced with `! only_options_seen ...` at `:1425,:1439,:1463,:1478,:1493,:1519,:1540,:1630,:1657,:1705,:1729,:1818,:1840,:1857,:1873`; helpers `record_seen_opt` `:584-592` and `only_options_seen` `:595-611`; `seen_opts` at `:1359`); `parse_install_args` spans install.sh:615-1011 (pre-Move-5 `:585-979`) and is scraped by tests/cases/cli.sh:6648-6713 and :6851-6884; refusal messages and precedence are pinned by tests/cases/home-files.sh:5950-5964, tests/cases/options-rollback.sh:6238-6261 (including :6259), tests/cases/cli.sh:1158,2625,3655,6608-6615,6768-6863, tests/cases/packages.sh:2643,2786,2793,2832,4275, tests/cases/sessions.sh:4290,5903-5904,6247,6668,6857, tests/cases/uninstall.sh:116, and the 720-row verdict matrix in tests/cases/cli.sh (`tests/cases/cli-exclusive-mode-verdicts.tsv`).
  - Surfaces: install.sh, tests/cases/cli.sh, docs/development.md
  - New Surfaces: tests/cases/cli-exclusive-mode-verdicts.tsv
  - Development: Declare `local -a seen_opts=()` in `install_main` (`:1359`); add dynamic-scope helpers `record_seen_opt` (`:584-592`) and `only_options_seen` (`:595-611`) in `install.sh` beside `parse_install_args` (outside `parse_install_args` so the `awk` scrapers in tests/cases/cli.sh:6648-6713 and :6851-6884 stay unaffected); in `parse_install_args` (`:615-1011`) capture `local opt="$1"` (`:617`) before `case "$1" in` and call `record_seen_opt "$opt"` (`:1009`) once after `esac` (deduplicating so repeated allowed flags like `--update --update --dry-run --dry-run` still pass); replace all 15 hand-kept exclusion lists with `! only_options_seen <allowed...>` (`:1425`, `:1439`, `:1463`, `:1478`, `:1493`, `:1519`, `:1540`, `:1630`, `:1657`, `:1705`, `:1729`, `:1818`, `:1840`, `:1857`, `:1873`) in the exact same branch order with the exact same refusal messages; keep the five `argument_count` guards (`--set-owner` `:1398`, `--shell-snippet` `:1453`, `--check-keyring` `:1579`, `--verify-session` `:1602`, `--guided` `:1620`) and `--list-packages`'s targeted guards (`:1914`, `:1919`, `:1924`) unchanged; add a table-driven regression check in tests/cases/cli.sh (`tests/cases/cli-exclusive-mode-verdicts.tsv`) exercising `only_options_seen`, confirming an unlisted option in `seen_opts` is refused, and re-running all 20 modes × 36 options against pre-change verdicts; mark this item done and refresh `run_install_mode`'s line range in docs/development.md.
  - Acceptance: Every existing exclusive-mode and standalone refusal row (tests/cases/home-files.sh:5950-5964, tests/cases/options-rollback.sh:6238-6261, tests/cases/cli.sh:1158,2625,3655,6608-6615,6768-6863, tests/cases/packages.sh:2643,2786,2793,2832,4275,6772,6775, tests/cases/sessions.sh:4206,4301,4576-4577,5900-5904,6247,6668,6857, tests/cases/login.sh:97, tests/cases/uninstall.sh:116), the 720-row exclusive-mode verdict matrix, and both `parse_install_args` `awk` scrapers pass unchanged; zero new ShellCheck suppressions; `install.sh` passes `shellcheck -x -a`.
  - Verification: bash tests/run.sh && bash lint.sh
- [x] Extract run_install_mode inside install.sh
  - Mode: code
  - Rationale: Isolates the exclusive-mode dispatcher and option-combination validation (639 lines after the allowlist pre-move) while keeping all 14 `$EUID` checks in install.sh (for `set_owner_cli_case`) and preserving `set -e` across recursive `--update` and `--guided` installs.
  - Evidence: install.sh:1574-2212 holds all exclusive and standalone modes (`--status`..`--list-packages`, including `--resume-autostart` `:1668-1682`, `--session-log` `:1845-1857`, and standalone `--setup-shell` `:2063-2077`, `--setup-gpg` `:2085-2100`, `--autostart-delay` `:2102-2116`, `--crash-window` `:2118-2132` and `--session-journal` `:2134-2148`), 14 `$EUID` checks (`:1658`, `:1674`, `:1695`, `:1715`, `:1720`, `:1793`, `:1824`, `:1850`, `:1986`, `:2069`, `:2091`, `:2108`, `:2124`, `:2140`), 3 `|| return 1` error exits (`:1719`, `:1960`, `:2096`), and recursive `--update` (`:1764,1774`) / `--guided` (`:1865`); extracted to `run_install_mode` at install.sh:1485-2091, dispatched in `install_main` at `:2186-2221`.
  - Surfaces: install.sh, docs/development.md
  - New Surfaces: (none)
  - Development: Declare `local mode_rc=0 mode_dispatch=0 saved_args=() update_dotfile_action=""` in `install_main`; move install.sh:1574-2212 into `run_install_mode` using the 0/1/2 return-code protocol (`0` = handled with status in `mode_rc` — covering `--status`, `--list-sessions`, `--shell-snippet`, `--preflight`, `--doctor`, `--recover`, `--resume-autostart`, `--fix`, `--login-mode`, `--dotfile-updates`, and standalone `--setup-shell`, `--setup-gpg`, `--autostart-delay`, `--crash-window`, `--session-journal`; `1` = not handled / continue to install; `2` = recursive `--update` — ending in `run_install_mode` after `log "Updating with the saved choices: ..."` (`:1760`) by setting `update_dotfile_action="$dotfile_updates"` (`:1761`) and clearing `dotfile_updates=""` (`:1762`), then running both the bare `install_main` path (`:1763-1766`) and the errexit-restoring subshell + `run_dotfile_updates` path (`:1761` `update_status=0`, `:1767-1786`) outside `||` in `install_main` — or `--guided` (`:1865-1866`) hand-off so `set -e` stays active); convert the three `|| return 1` exits (`:1719`, `:1960`, `:2096`) to `|| { mode_rc=1; return 0; }`, convert the bare `return` in `--shell-snippet` (`:1609`) to `return 0` (moving `:1765` and `:1866` into `install_main`'s `2)` branch), and add explicit status propagation on the bare mode calls (`show_install_status` `:1581,1583`, `list_desktop_sessions` `:1595,1597`, `print_shell_snippet` `:1608`, `start_update_run` `:1747`, `init_xinitrc_template` `:2003`, `list_packages` `:2203,2205`); add a regression check in `tests/cases/cli.sh` or `tests/cases/login.sh` if needed for any converted error path; mark Wave 6 complete in docs/development.md.
  - Acceptance: Every exclusive and standalone mode (including `--autostart-delay`, `--crash-window` and `--session-journal`), invalid option-combination error, recursive `--update` and `--guided` (`guided_pkg_fail` EXIT trap), and `set_owner_cli_case` passes unchanged; zero new ShellCheck suppressions; `install.sh` passes `shellcheck -x -a`.
  - Verification: bash tests/run.sh && bash lint.sh
```

<!-- /dated-record -->

### `lib/uninstall-display-managers.sh` (extracted: display-manager rollback)

- **Source point:** `uninstall.sh`, where `load_dm_state_records` stood: after
  `lib/uninstall-pam.sh` (`restore_login_pam_backup`) and before `lib/uninstall-preview.sh`. The module holds
  `load_dm_state_records`..`moved_display_manager_hint` with their leading comments, moved
  unchanged as the first step of [Uninstall wave 2 (complete)](#uninstall-wave-2-complete), plus
  `reenable_recorded_display_managers` (moved from `uninstall.sh` `main`).
  `load_dm_state_records` judges each record unit with `valid_dm_unit` (`lib/common.sh`);
  `lib/display-managers.sh` stays installer-only.
- **Entry-script settings & caller-scoped variables:** reads `DM_STATE_FILE`,
  `DISPLAY_MANAGER_LINK` and the env override `SYSTEMD_UNIT_DIRS`. `load_dm_state_records` writes
  its caller's `dm_units`, `dm_records` and `dm_state_issue` (locals of `main` and
  `preview_shared_uninstall`). `dm_block_fix` writes the caller's `dm_why`, `dm_fix`, `dm_target`
  and `dm_kept`. `reenable_recorded_display_managers` reads `main`'s `dm_units` and `dm_records`
  and writes `main`'s `re_enabled`, `failed` and `dm_dir`.
- **Preview outputs & privileges:** never runs `sudo` itself (`main` runs as root). In preview
  (`$2 == 1`) `restore_dm_link` only calls `dry_action`/`dry_warn_out` (`uninstall.sh`). The live
  path runs `systemctl link`, `remove_kept_dangling_alias` removes a dangling
  `display-manager.service`, and `reenable_recorded_display_managers` runs `systemctl enable` and
  removes or rewrites `DM_STATE_FILE`.
- **Package & lint:** `/usr/share/lightxdm/lib/uninstall-display-managers.sh` (world-readable
  `0644`, tracked as `100644`, because `run_in_target_home` re-sources `uninstall.sh` as the
  target user); listed in `lint.sh` `scripts=()` and followed by `shellcheck -x -a` from
  `uninstall.sh`. Standalone ShellCheck needs no `SC2034` directives
  (`reenable_recorded_display_managers` reads `dm_units`, `dm_records`, `dm_fix` and `dm_kept` in
  the same module, and both writes and reads `re_enabled`, `failed` and `dm_dir`).
- **Fixtures:** `$unr_bak_sim`, `$upw_sim`, `$uos_sim`, `$uop_sim`, `$uod_sim`, `$bth_sim` and
  `$uopm_sim` (`tests/cases/options-rollback.sh`) symlink the module into their `lib/`. A symlink
  is enough: the module holds no `$EUID` comparison, which Case 56b keeps true. `$dm_blk_sim`,
  `$hf_dir/unreadable_repo` and `$lm_case/sim` take the whole `lib/`, and `tests/cases/uninstall.sh`
  runs `uninstall.sh` from the repository.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `load_dm_state_records` | `read_dm_records`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`) | Reads `DM_STATE_FILE`; writes caller-local `dm_units`, `dm_records`, `dm_state_issue`; calls `valid_dm_unit` (`lib/common.sh`) |
| `read_dm_records` | `main` (`uninstall.sh`) | Scopes `dm_state_issue` local; fills `main`'s `dm_units`, `dm_records` through `load_dm_state_records` |
| `valid_dm_link_target` | `restore_dm_link` | None |
| `restore_dm_link` | `preview_shared_uninstall` (`lib/uninstall-preview.sh`, `$2=1`), `reenable_recorded_display_managers` (`$2=0`) | Reads `SYSTEMD_UNIT_DIRS`; calls `valid_dm_link_target`, `dry_action` and `dry_warn_out` (`uninstall.sh`) |
| `first_non_template_unit` | `moved_display_manager_hint`, `preview_shared_uninstall`, `reenable_recorded_display_managers` | None |
| `other_enabled_display_manager` | `preview_shared_uninstall`, `reenable_recorded_display_managers` | Reads `DISPLAY_MANAGER_LINK` |
| `dm_link_errno` | `remove_kept_dangling_alias`, `dm_block_fix` | Reads `DISPLAY_MANAGER_LINK` |
| `remove_kept_dangling_alias` | `reenable_recorded_display_managers` | Reads `DISPLAY_MANAGER_LINK`; calls `dm_link_errno` |
| `dm_block_fix` | `preview_shared_uninstall`, `reenable_recorded_display_managers` | Reads `DISPLAY_MANAGER_LINK`; writes caller-local `dm_why`, `dm_fix`, `dm_target`, `dm_kept`; calls `dm_link_errno` |
| `moved_display_manager_hint` | `preview_shared_uninstall`, `main` | Reads `DISPLAY_MANAGER_LINK`; calls `first_non_template_unit` |
| `reenable_recorded_display_managers` | `main` (`uninstall.sh`) | Reads `DM_STATE_FILE` and `main`'s `dm_units`, `dm_records`; writes `main`'s `re_enabled`, `failed`, `dm_dir`; calls `restore_dm_link`, `remove_kept_dangling_alias`, `first_non_template_unit`, `other_enabled_display_manager`, `dm_block_fix` |

### `lib/uninstall-pam.sh` (extracted: login PAM rollback)

- **Source point:** `uninstall.sh`, where `pam_matches_backup_stream` stood: right after the
  `lib/uninstall-home.sh` source line and before `lib/uninstall-display-managers.sh`. The module
  holds two runs in their original order, moved unchanged as the second step of
  [Uninstall wave 2 (complete)](#uninstall-wave-2-complete):
  - **Run 1:** `pam_matches_backup_stream`..`restore_login_pam_backup` (with their leading comments).
  - **Run 2:** `login_pam_backup`..`warn_remaining_keyring_pam` (with their leading comments), moved
    up from after `preview_uninstall`.
  `shared_login_state_present` stays in `uninstall.sh`, where it reads `GNOME_PAM_MARKER` and
  Polkit/autologin state for `main`'s owner probe.
- **Entry-script settings & caller-scoped variables:** reads `LOGIN_FILE`,
  `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`,
  `GNOME_SESSION_TYPE_DEST`, `PAM_LOGIN_BASE_STATE` and `PAM_KEYRING_STATE`. `plan_gnome_pam_removal` writes its caller's
  `gnome_pam_sed`, `gnome_config_in_use` and `gnome_pam_issue`; `plan_keyring_pam_removal` writes
  its caller's `keyring_pam_sed`, `keyring_hits` and `keyring_pam_issue`; `validate_missing_login_pam_backup`
  writes `pam_backup_issue`; `restore_login_pam_backup` (preview) writes `preview_uninstall`'s
  `pam_status` and `pam_keep_backup`. `enable-autologin.sh`'s `publish_autologin` calls
  `login_pam_backup`, `uninstall_login_pam` and `warn_remaining_keyring_pam` in the shell where
  `run_login_mode` sourced `uninstall.sh` first; the module's source line keeps them defined
  there.
- **Before restoring login**, `plan_pam_cleanup` checks `pam-keyring` for both full and
  `--keyring-only` rollback. Full rollback also checks `pam-login-base`. It checks the GNOME
  config only when `plan_gnome_pam_removal` finds no surviving reference. A directory at any
  planned removal path stops rollback with login and its backup intact. Symlinks can be
  unlinked even when they point to directories. The preview uses the same check, reports
  `pam.status` as `needs-review` for a confirmed directory and omits later actions.
  Inaccessible paths retain `unknown-needs-root`. Cases 56a and 64 in
  `tests/cases/options-rollback.sh` cover these decisions on an owned machine.
- **Preview outputs & privileges:** never runs `sudo`. `restore_login_pam_backup` with `$2 == 1`
  only records the plan (`dry_action`); live runs publish through `publish_login_pam_file`
  (`lib/common.sh`) and remove state files.
- **Package & lint:** `/usr/share/lightxdm/lib/uninstall-pam.sh` (world-readable `0644`, tracked
  as `100644`, because `run_in_target_home` re-sources `uninstall.sh` as the target user); listed
  in `lint.sh` `scripts=()` and followed by `shellcheck -x -a` from `uninstall.sh`. Standalone
  ShellCheck wants `SC2034` on `pam_status` and `pam_keep_backup` in `restore_login_pam_backup`
  and on `keyring_hits` in `plan_keyring_pam_removal` and `uninstall_login_pam` (read by
  `preview_uninstall` in `lib/uninstall-preview.sh`).
- **Fixtures:** `$unr_bak_sim`, `$upw_sim`, `$uos_sim`, `$uop_sim`, `$uod_sim`, `$bth_sim` and
  `$uopm_sim` (`tests/cases/options-rollback.sh`) symlink the module into their `lib/`. A symlink
  is enough: neither run holds a `$EUID` comparison, which Case 56b keeps true. `$dm_blk_sim`,
  `$hf_dir/unreadable_repo` and `$lm_case/sim` take the whole `lib/`; `$lm_case/sim` runs
  `uninstall.sh --keyring-only` and exercises this module through `lib/` copied whole.
  `tests/cases/packages.sh` and `tests/cases/sessions.sh` call `uninstall_login_pam` and
  `login_pam_backup` after `source "$1/uninstall.sh"` from the repository and work unchanged.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `pam_matches_backup_stream` | `restore_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | None (compares stdin with `$1`) |
| `plan_gnome_pam_removal` | `uninstall_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | Reads `LOGIN_FILE`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`; writes caller-local `gnome_pam_sed`, `gnome_config_in_use`, `gnome_pam_issue` |
| `plan_keyring_pam_removal` | `uninstall_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`; checks exact-line probes explicitly and writes caller-local `keyring_pam_sed`, `keyring_hits`, `keyring_pam_issue` |
| `validate_missing_login_pam_backup` | `restore_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | Reads `LOGIN_FILE`; writes caller-local `pam_backup_issue`; calls `pam_auth_stack_problem` (`lib/common.sh`) |
| `restore_login_pam_backup` | `restore_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`, `$2=1`) | Reads `LOGIN_FILE`, `GNOME_PAM_MARKER`; writes `preview_uninstall`'s `pam_status`, `pam_keep_backup` in preview; calls `dry_action` (`uninstall.sh`), `publish_login_pam_file` (`lib/common.sh`) |
| `login_pam_backup` | `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`), `tests/cases/sessions.sh` | Reads `LOGIN_FILE` |
| `restore_login_pam` (subshell) | `uninstall_login_pam` | Reads `LOGIN_FILE`; calls `validate_missing_login_pam_backup`, `restore_login_pam_backup`, `pam_matches_backup_stream`, `publish_login_pam_file` (`lib/common.sh`) |
| `plan_pam_cleanup` | `uninstall_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`, `$3=1`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | Reads `GNOME_SESSION_TYPE_DEST`, `PAM_LOGIN_BASE_STATE`, `PAM_KEYRING_STATE`. Sets caller-local `pam_cleanup_issue` on failure and `pam_cleanup_targets` on live success. Calls `path_needs_sudo` in preview. |
| `uninstall_login_pam` | `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`), `tests/cases/{packages,sessions}.sh` | Scopes `gnome_pam_sed`, `gnome_config_in_use`, `gnome_pam_issue`, `keyring_pam_sed`, `keyring_hits`, `keyring_pam_issue`, `pam_cleanup_targets`, `pam_cleanup_issue` locally. Calls `plan_gnome_pam_removal`, `plan_keyring_pam_removal`, `plan_pam_cleanup`, `restore_login_pam`. |
| `warn_remaining_keyring_pam` | `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`) | Reads `LOGIN_FILE`; calls `pam_has_keyring_rule` (`lib/common.sh`) |

### `lib/uninstall-preview.sh` (extracted: dry-run preview collectors)

- **Source point:** `uninstall.sh`, where `preview_keep_home_state` stood: right after the
  `lib/uninstall-display-managers.sh` source line and before `shared_login_state_present`. The
  module holds `preview_keep_home_state`..`preview_uninstall` with their leading comments, moved
  unchanged as the third and final step of
  [Uninstall wave 2 (complete)](#uninstall-wave-2-complete).
- **Entry-script settings & caller-scoped variables:** reads `LOGIN_FILE`,
  `GNOME_SESSION_TYPE_DEST`, `PAM_LOGIN_BASE_STATE`,
  `PAM_KEYRING_STATE`, `POLKIT_RULE`, `OVERRIDE_DIR`, `DM_STATE_FILE`, `DISPLAY_MANAGER_LINK`,
  `SCRIPT_DIR`, `TARGET_HOME`, `MACHINE_OWNER_UID`, `OWNER_NOTE`, `DRY_RUN_JSON` and
  `DRY_LAST_EDITED_DEST`, and resets and reads the `DRY_*` globals that `uninstall.sh` declares
  and `lib/uninstall-home.sh` fills. `preview_uninstall` reads `main`'s `shared_login` through
  dynamic scope and declares the `*_status`, `backup_file`, `keyring_only` and `preview_stopped`
  locals that the stop helpers and `preview_shared_uninstall` write.
- **Preview outputs & privileges:** read-only and never runs `sudo`. Prints the dry-run plan or
  the `--json` object through `json_str`, `json_str_or_null` and `print_json_string_array`
  (`lib/common.sh`). It calls the `$EUID` helpers `path_needs_sudo` and `autologin_hint_user`,
  which stay in `uninstall.sh`.
- **Package & lint:** `/usr/share/lightxdm/lib/uninstall-preview.sh` (world-readable `0644`,
  tracked as `100644`, because `run_in_target_home` re-sources `uninstall.sh` as the target user);
  listed in `lint.sh` `scripts=()` and followed by `shellcheck -x -a` from `uninstall.sh`.
  Standalone ShellCheck wants two annotations: `SC2034` on `saved_state_home` in
  `preview_keep_home_state` (scoped local for `resolve_uninstall_state_dir` in
  `lib/uninstall-home.sh`) and `SC2154` on `shared_login` in `preview_uninstall` (scoped in
  `uninstall.sh` `main`). The four `# shellcheck disable=SC2034` comments in
  `lib/uninstall-home.sh` and the two in `lib/uninstall-pam.sh` now name `lib/uninstall-preview.sh`
  (the two in `lib/uninstall-display-managers.sh` became unnecessary once
  `reenable_recorded_display_managers` moved into that module).
- **Fixtures:** `$unr_bak_sim`, `$upw_sim`, `$uos_sim`, `$uop_sim`, `$uod_sim`, `$bth_sim` and
  `$uopm_sim` (`tests/cases/options-rollback.sh`) symlink the module into their `lib/`. A symlink
  is enough: the module holds no `$EUID` comparison, which Case 56b keeps true. The simulated-root
  preview results of these sims (Cases 59, 60, 63 and 65) depend on `path_needs_sudo` and
  `autologin_hint_user` staying patched in `uninstall.sh`. `$dm_blk_sim`,
  `$hf_dir/unreadable_repo` and `$lm_case/sim` take the whole `lib/` and need no change.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `preview_keep_home_state` | `preview_owner_blocked`, `preview_dm_state_blocked`, `preview_pam_needs_review`, `preview_polkit_needs_review`, `preview_autologin_refused` | Reads `TARGET_HOME`; writes `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`; scopes `state_dir`, `saved_state_home` (`SC2034` standalone) local for `resolve_uninstall_state_dir` (`lib/uninstall-home.sh`) |
| `preview_owner_blocked` | `preview_uninstall` | Reads `MACHINE_OWNER_UID`, `keyring_only`; writes `preview_stopped`, the `*_status` locals (optional `$2` overrides `pam_status`, defaulting to `kept`, for an inconclusive unowned PAM probe) and `DRY_NEEDS_ROOT`; calls `preview_keep_home_state` and `dry_warn_err` (`uninstall.sh`) |
| `preview_dm_state_blocked` | `preview_shared_uninstall` | Reads `backup_file`; writes `preview_stopped`, the `*_status` locals and `pam_keep_backup`; calls `dry_warn_err` |
| `preview_pam_needs_review` | `preview_shared_uninstall` | Reads `keyring_only`, `backup_file`; writes `preview_stopped`, the `*_status` locals, `pam_keep_backup`, `gnome_hits`, `keyring_hits` and `pam_residual_warning`; calls `dry_warn_err` |
| `preview_polkit_needs_review` | `preview_shared_uninstall`, `preview_uninstall` | Reads `MACHINE_OWNER_UID`, `keyring_only`, `backup_file`; writes `preview_stopped`, the `*_status` locals (`polkit_status="needs-review"`), `pam_keep_backup` (when `$2=1`), `gnome_hits`, `keyring_hits`, `pam_residual_warning` and `DRY_NEEDS_ROOT`; calls `preview_keep_home_state` and `dry_warn_err` |
| `preview_autologin_refused` | `preview_shared_uninstall` | Writes `preview_stopped`, `autologin_status`, `polkit_status`, `dm_status`; calls `dry_warn_err` |
| `preview_shared_uninstall` | `preview_uninstall` | Reads `keyring_only`, `backup_file`, `override_dir`, the shared-state settings above and `DRY_LAST_EDITED_DEST`. Writes `preview_uninstall`'s status locals. Calls `path_needs_sudo`, `autologin_hint_user`, `plan_polkit_rollback` and the `dry_*` helpers (`uninstall.sh`), `save_edited_dotfile` (`lib/uninstall-home.sh`), the PAM and display-manager helpers (`lib/uninstall-pam.sh`, including `plan_keyring_pam_removal`, and `lib/uninstall-display-managers.sh`), `is_legacy_autologin_override` and `pam_has_keyring_rule` (`lib/common.sh`); checks the stream producer and `pam_matches_backup_stream` separately, routes PAM failures through `preview_pam_needs_review` and Polkit planning failures (selected metadata directories and comparison failures) through `preview_polkit_needs_review` before emitting actions, applies the classified `polkit_plan` result, and computes missing-login residual keyring state from the validated backup |
| `preview_uninstall` | `main` (`uninstall.sh`, `--dry-run [--json]`) | Reads `DRY_RUN_JSON`, `OWNER_NOTE`, `OVERRIDE_DIR`, `MACHINE_OWNER_UID`, `main`'s `shared_login` (`SC2154` standalone); resets and reads the `DRY_*` globals; calls `preview_shared_uninstall`, `preview_owner_blocked` (for owner-blocked and inconclusive unowned PAM probes, passing `needs-review` for PAM), `preview_polkit_needs_review` (for inconclusive unowned Polkit probes), `preview_home_dotfiles` (`lib/uninstall-home.sh`), `json_str`, `json_str_or_null`, `print_json_string_array`, `pacnew_rollback_copy_state` and `pacnew_rollback_prev_copies` (`lib/common.sh`), and suppresses ownership release when a shared status is unknown or `needs-review`; after the owner checks, `dry_note`s each kept `--take-pacnew` rollback copy (regular or symlink: `sudo rm --`; not regular: `sudo mv -T --backup=numbered`) and each earlier copy |

### Uninstall wave 2 (complete)

The second `uninstall.sh` wave (after `lib/uninstall-home.sh`) moves three seams into modules:
PAM rollback, display-manager rollback and the dry-run preview collectors. All three are now
extracted (see
[`lib/uninstall-display-managers.sh`](#libuninstall-display-managerssh-extracted-display-manager-rollback),
[`lib/uninstall-pam.sh`](#libuninstall-pamsh-extracted-login-pam-rollback) and
[`lib/uninstall-preview.sh`](#libuninstall-previewsh-extracted-dry-run-preview-collectors)).
The `uninstall-` prefix keeps the names apart from the installer's `lib/pam.sh` and
`lib/display-managers.sh`, which `uninstall.sh` never sources.

- **Rules carried from Waves 1–5:** each module holds functions only, moved unchanged. Its
  `. "$(dirname "${BASH_SOURCE[0]}")/lib/<area>.sh"` line goes where its first run stood. Settings
  and constants (`LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`,
  `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`, `DM_STATE_FILE`,
  `DISPLAY_MANAGER_LINK`, the PAM state paths, `POLKIT_RULE` and `OVERRIDE_DIR`) and the `DRY_*`
  preview globals stay in `uninstall.sh`. `lib/common.sh` holds `LIGHTXDM_OLD_POLKIT_HASHES` and `is_lightxdm_polkit_rule`
  so installation and rollback recognize the same historical rules. All top-level sourcing still
  finishes before `main "$@"` runs.
- **Per extraction:** the same checklist as Wave 5 (`lint.sh` `scripts=()`, the Project Structure
  `lib/` comment, the Packaging list, the Lint entries bullet, and a ``### `lib/<name>.sh`
  (extracted: ...)`` section replacing the "(planned)" subsection). Also update the
  `lib/uninstall-home.sh` section's source point and the "Copied-tree and symlinked-tree fixtures"
  bullet, which list the modules `uninstall.sh` sources (`lib/common.sh`, `lib/uninstall-home.sh`,
  `lib/uninstall-pam.sh`, `lib/uninstall-display-managers.sh` and `lib/uninstall-preview.sh`
  today).
  `check_launcher_paths` picks the new source line up from `uninstall.sh` and checks that the
  module is packaged; `aur/aurgen.install.yaml`'s `lib:` section packages it without an edit.
- **World-readable requirement:** `uninstall_home` and root `preview_home_dotfiles` re-source
  `uninstall.sh` inside `run_in_target_home` after `setpriv` drops to the target user, so every
  module that `uninstall.sh` sources is read as that user. Each new module must be world-readable
  like `uninstall.sh`, `lib/common.sh`, `lib/uninstall-home.sh`, `lib/uninstall-pam.sh`,
  `lib/uninstall-display-managers.sh` and `lib/uninstall-preview.sh`: tracked as mode `100644` and
  installed `0644` by the `lib:` section. Add it to the world-readable sentence in the Package
  paths bullet. An unreadable module makes the target user's `source` fail, so home cleanup fails
  after the shared rollback has already run. `run_login_mode` (`lib/login-mode.sh`) sources
  `uninstall.sh` and `enable-autologin.sh` in one privileged shell, so the module must also sit
  beside `uninstall.sh` there; it does in every layout, since `lib/` always ships beside the
  scripts.
- **`$EUID` helpers stay in `uninstall.sh`:** the selective-lib sims below `sed`-patch the
  `$EUID` comparisons in `uninstall.sh` (and in `lib/common.sh`/`lib/uninstall-home.sh` where
  they copy them). Outside `main`, `uninstall.sh` holds two such comparisons:
  `autologin_hint_user` (`[[ $EUID -eq 0 ]]`) and `path_needs_sudo` (`[[ $EUID -ne 0 ]]`). Both
  stay in `uninstall.sh` (table below), although `preview_shared_uninstall` is their main caller,
  so the patches keep reaching them. The three moved ranges hold no `EUID` reference today. A move
  of either helper, or a new `$EUID` comparison inside a module, would leave it unpatched: the
  `0 -ne 0` sims would see a non-root `path_needs_sudo` and report `unknown-needs-root` where they
  expect simulated root. The whole-`lib/` sims (`$dm_blk_sim`, `$lm_case/sim`) cannot patch a
  module at all.
- **Selective-lib sims:** a sim that builds its own `lib/` file by file lacks every module it
  does not list, and `uninstall.sh` then stops at the missing source line ("No such file or
  directory"). Two groups in `tests/cases/options-rollback.sh` do this:
  - **`0 -ne 0` group** (`sed 's/\$EUID -ne 0/0 -ne 0/g'` on `uninstall.sh` and
    `lib/uninstall-home.sh`, symlinked `lib/common.sh`, `lib/uninstall-pam.sh`,
    `lib/uninstall-display-managers.sh` and `lib/uninstall-preview.sh`):
    `$unr_bak_sim`, `$upw_sim` and `$uos_sim`. They run on every non-root host.
  - **`-ge 0`/`-lt 0` group** (`sed`-patched `uninstall.sh`, `lib/common.sh` and
    `lib/uninstall-home.sh`, symlinked `lib/uninstall-pam.sh`,
    `lib/uninstall-display-managers.sh` and `lib/uninstall-preview.sh`): `$uop_sim`, `$uod_sim`, `$bth_sim` and `$uopm_sim`. They run only
    on a non-root host without `unshare -r`, so a missing module there fails nowhere else.
  - **Whole-`lib/` sims, no change:** `$dm_blk_sim` and `$hf_dir/unreadable_repo` (symlinked
    `lib/`, `tests/cases/options-rollback.sh`) and `$lm_case/sim` (`cp -R` of `lib/`,
    `tests/cases/login.sh`, `sed`-patched `uninstall.sh` for `--keyring-only`) pick up a new
    module on their own, as do the copied trees `$spaced_root` (`tests/cases/templates-and-keyring.sh`) and
    `$past_repo` (`tests/cases/state-and-owner.sh`). No other test file builds an `uninstall.sh` tree
    with a partial `lib/`.
- **Guard (Case 56b, added with `lib/uninstall-display-managers.sh`):** a host-independent check
  beside the sims in `tests/cases/options-rollback.sh` that fails unless (1) the modules `uninstall.sh`
  sources are exactly the ones the seven selective-lib sims provide, (2) `autologin_hint_user()`
  and `path_needs_sudo()` are defined in `uninstall.sh`, and (3) no `uninstall.sh` module other
  than `lib/common.sh` and `lib/uninstall-home.sh` mentions `EUID`. It turns a forgotten sim link
  or a moved `$EUID` helper into a failure on every host, not only on hosts that take the sim
  branch. Mutation-check each part: drop a link, move a helper, add an `EUID` line to a module.
- **Order:** `lib/uninstall-display-managers.sh` first (one run, called only by `main` and
  `preview_shared_uninstall`), then `lib/uninstall-pam.sh` (two runs, also called from
  `enable-autologin.sh` and tests), then `lib/uninstall-preview.sh` (largest, and it touches the
  `SC2034` comments in `lib/uninstall-home.sh` and `lib/uninstall-pam.sh`). One module per commit,
  each with its sim links.

#### Stays in `uninstall.sh` after uninstall wave 2

| Function | Reason |
| --- | --- |
| `autologin_hint_user` | Holds `[[ $EUID -eq 0 ]]`, which the `-ge 0` sims patch in `uninstall.sh` only; also called by `main` and by `tests/cases/install-options.sh` after sourcing `uninstall.sh` |
| `dry_action` | Preview collector shared with `lib/uninstall-home.sh`; kept beside the `DRY_*` declarations it appends to |
| `dry_warn_err` | Same as `dry_action` |
| `dry_warn_out` | Same as `dry_action` |
| `dry_note` | Same as `dry_action` |
| `append_dry_dotfile_json` | Called only by `lib/uninstall-home.sh`; kept beside `DRY_DOTFILE_JSON` |
| `append_dry_shell_hook_json` | Called only by `lib/uninstall-home.sh`; kept beside `DRY_SHELL_HOOK_JSON` |
| `append_dry_state_file_json` | Called only by `lib/uninstall-home.sh`; kept beside `DRY_STATE_FILE_JSON` |
| `path_needs_sudo` | Holds `[[ $EUID -ne 0 ]]`, which every selective-lib sim patches in `uninstall.sh` only |
| `polkit_rule_match_status` | Classifies `POLKIT_RULE` with `is_lightxdm_polkit_rule` (`lib/common.sh`), preserving `0` match, `1` non-match/absent/symlink/non-regular, and `2` comparison failure |
| `plan_polkit_rollback` | Shared live/preview Polkit rollback classifier; calls `path_needs_sudo` in preview, rejects a real directory at the selected `.lightxdm.bak` or `.lightxdm.absent` path before classifying an action, and calls `polkit_rule_match_status`, setting caller-local `polkit_plan` and `polkit_issue` (returning `1` on a metadata directory or status `2`) |
| `check_login_pam_before_polkit_error` | Read-only PAM pre-check run before reporting a live Polkit planning failure, keeping PAM-before-Polkit error order consistent with preview without mutating PAM |
| `shared_login_state_present` | `main`'s owner probe checks PAM, autologin and Polkit state. Requires a successful read and `grep` status `1` on a present regular `LOGIN_FILE` (returning `2` with caller-local `unowned_probe_reason="pam"` on unreadable/failed PAM probes) and uses `polkit_rule_match_status` (returning `2` with `unowned_probe_reason="polkit"` on an inconclusive unmarked Polkit rule) separately from definite absence (`1`). |
| `main` | Entry point; holds the remaining `$EUID` comparisons, checks `plan_polkit_rollback` under the owner lock before PAM restoration on full rollback, distinguishes PAM and Polkit diagnoses on unowned probe status `2` (passing the probe issue and reason to `preview_uninstall`), applies the classified `polkit_plan`, and scopes the locals the modules read and write |

## Design: username-preset TTY1 login (planned)

Status: design only, nothing below is implemented. Re-check the cited code with `rg -n` before
implementing.

A preset-user login skips the `login:` prompt on TTY1 and asks only for the password of one fixed
account (the Arch Wiki's "prompt only the password for a default user" agetty setup). Unlike
`agetty --autologin`, `login` still receives the password, so PAM keyring unlock
(`pam_gnome_keyring`, `pam_kwallet5`), `pam_systemd_home` and console security work exactly as in
password login. The payoff is small (one word less to type per boot), but the cost stays bounded
because the mode is a variant of password login, not of autologin: every check that asks "is TTY1
passwordless?" keeps answering "no" without change. Conclusion: worth doing, in the three items at
the end of this section, with no install-time flag in the first cut.

### Mode name and entry points

- **User-facing mode:** `bash install.sh --login-mode preset-user`, the third value next to
  `password | autologin`. It runs the password branch of `run_login_mode`
  (`lib/login-mode.sh`; the autologin branch follows it), so the PAM keyring lines are
  installed or kept and `--de`, `--keyring` and `--no-keyring` keep their password-mode meaning.
  The user is always the desktop account `plan_install_owner` resolves (`DESKTOP_USER`), like
  autologin; there is no way to preset another account.
- **Privileged writer:** `sudo bash enable-autologin.sh --preset-user <username>`, mirroring
  `enable-autologin.sh <username>` for autologin. The drop-in write, owner checks and rollback
  already live in `change_autologin` (`enable-autologin.sh`) and `publish_autologin`
  (`enable-autologin.sh`); a second writer in `lib/login-mode.sh` would duplicate the
  staged-file and rollback logic in `finish_autologin_switch` (`enable-autologin.sh`).
- **Rejected:** a `--login-mode` value only (it would need its own writer), and an install-time
  `--preset-user` next to `--autologin | --password-login` (in `parse_install_args` (`install.sh`)). A fresh install
  is a password install; `--login-mode preset-user` after it is one command, and the install flag
  can follow once the mode has shipped.

### Drop-in format and path

`publish_autologin` gains a mode argument and writes, for `preset`:

```ini
[Service]
ExecStart=
ExecStart=-/usr/bin/agetty --skip-login -o '-p -- <user>' --noclear %I $TERM
```

next to today's autologin line (in `publish_autologin` (`enable-autologin.sh`)). `<user>` passes the same checks as
autologin in `change_autologin`: the portable passwd-name set, an
existing passwd entry, not UID 0, an interactive shell, and `require_machine_owner`.
The systemd-homed warning in `change_autologin` is skipped for presets, because the password unlocks
the home.

The file is lightXDM's existing drop-in, `$OVERRIDE_DIR/lightxdm-autologin.conf`
(`OVERRIDE_FILE` (`enable-autologin.sh`)), kept under its historical name. One path for both modes has three
gains:

- the modes exclude each other by construction: switching is one atomic rename of the staged file
  (in `publish_autologin` (`enable-autologin.sh`)), with no second lightXDM drop-in whose sort order could override the
  first;
- `disable_autologin` (`enable-autologin.sh`) already removes that file whatever it holds,
  so `--disable`, `--login-mode password` (through `configure_password_login`
  (`lib/login-mode.sh`)) and the full uninstall (`disable_autologin 0` in `main` (`uninstall.sh`))
  remove a preset with no change; the dry-run line in `preview_shared_uninstall`
  (`lib/uninstall-preview.sh`) says "Would disable TTY1 autologin" and needs only a wording branch;
- `validate_override_paths` (`enable-autologin.sh`), `_login_mode_check_dropin_paths`
  (`lib/login-mode.sh`) and the legacy `override.conf` cleanup apply unchanged.

The preset writer never takes `--remove-keyring` (in `publish_autologin` (`enable-autologin.sh`)): the keyring lines
stay installed, unlike the autologin switch and `uninstall.sh --keyring-only`.

### Verifier rules

`verify_tty1_login` (`enable-autologin.sh`) matches the single loaded `ExecStart` as
`systemctl show` prints it, which joins argv with spaces and drops the shell quotes, so the line
above reads `--skip-login -o -p -- alice --noclear tty1 $TERM`. Today it knows two shapes:
`pw_option` accepts `-o (-p )?-- \u` and `auto_option` requires `--autologin`.
The preset shape adds:

- `preset_args_re`: the base options `--(noclear|noreset|noissue|keep-baud)` in any position,
  exactly one `--skip-login` and exactly one `-o -p -- <name>`, in either order (lightXDM writes
  `--skip-login` first, the Arch Wiki writes `-o` first), then the same port, speed and `$TERM`
  tail as `pw_args_re`. `<name>` is `[^-[:space:]][^[:space:]]*`. It rejects `-n` (the
  short `--skip-login`), `\u`, `-f` anywhere in `-o`, `--login-program` and `--autologin`, so
  nothing passwordless or non-standard can pass as a preset.
- A third call form, `verify_tty1_login --preset <user>`, used by `publish_autologin` in place of
  `verify_tty1_login "$user"` (in `publish_autologin` (`enable-autologin.sh`)). It passes only on `preset_args_re` with
  `<name> == <user>`. Its errors name the found state: "still enables autologin for X", "presets X
  instead of Y", or "requests a password without presetting Y".
- The password form (no argument, from `--disable --require-password` in `disable_autologin` (`enable-autologin.sh`))
  also accepts `preset_args_re`, with a stderr note naming the preset user. The check exists to
  prove TTY1 is not passwordless before PAM keyring lines go in; a preset prompt still hands the
  password to PAM. Today a user's own Arch Wiki preset drop-in makes `--login-mode password` fail
  with "Cannot verify TTY1 password login".
- The autologin form (`<user>`) is unchanged and still rejects a preset line ("still requests a
  password").

`AUTOLOGIN_EXEC_RE` (`lib/common.sh`) stays as it is. A preset line has no `--autologin` or
`-a`, so it fails that regex, and every consumer that asks "is TTY1 passwordless?" keeps treating
it as password login, which is correct: `dropin_enables_autologin` (`lib/common.sh`), the
keyring warning in `configure_pam` (`lib/pam.sh`), `check_active_autologin_dropin`
(`lib/pam.sh`), the foreign-drop-in warnings in `show_status` (`enable-autologin.sh`) and
`disable_autologin`. A sibling constant `PRESET_USER_EXEC_RE` goes beside it in
`lib/common.sh` for the file form, quotes included (`--skip-login` plus
`-o[[:space:]]+'-p -- (name)'`), and only `show_status` reads it. No third return state is added to
`dropin_enables_autologin`.

### Status, doctor and reproduce args

- `show_status` (`enable-autologin.sh`): its per-file loop also tracks a
  `PRESET_USER_EXEC_RE` line in `lightxdm-autologin.conf` (a later plain `ExecStart=` resets it,
  as for autologin). The first text line stays `enabled for <user> (<file>)` or `disabled`, which
  these parsers read: `status_reproduce_args` (`lib/status.sh`) and `status_print_json`, `doctor_check_boot` (`lib/doctor.sh`),
  `configure_password_login` (`lib/login-mode.sh`), `check_active_autologin_dropin` (`lib/pam.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`) and `main` (`uninstall.sh`). A preset adds a second line
  `preset user <user> (<file>)`; autologin and preset never show together because they share the
  file. `--status --json` (also in `show_status`) keeps `"state"` as the autologin answer and adds
  `"preset_user": "<user>" | null`. Foreign preset drop-ins are not reported (they request a
  password).
- `install.sh --status` (`status_print_prose` (`lib/status.sh`) text, `status_print_json` JSON): the `TTY1 autologin:` row
  prints the second line through its existing indent; the JSON `"autologin"` object adds
  `"preset_user"`. The reproduce args (`status_reproduce_args` (`lib/status.sh`)) stay the password install command,
  which a preset install is, and a preset adds a separate hint line
  `bash install.sh --login-mode preset-user` (no install-time flag exists to append).
- `--doctor` (`doctor_check_boot` (`lib/doctor.sh`)): the `Autologin` row stays `ok`, reading
  `disabled (preset user <user>; password required)`. `auto_state` stays `disabled`, so the
  `Return to shell` warning (in `doctor_check_boot`) still fires, which is right because a preset
  shell is authenticated. The systemd-homed autologin hint (in `doctor_check_boot`) can name
  `--login-mode preset-user` beside `--login-mode password`.
- `configure_password_login` (`lib/login-mode.sh`) preview: with a preset on disk it prints
  `TTY1 preset user: remove (<file>)` for `--login-mode password`, not "already disabled".

### Risks to prove on a real VM

- With `--skip-login`, agetty reads no input and cannot detect the terminal settings; the agetty
  manual names 7-bit defaults for serial lines. The QEMU row must type a password with a non-ASCII
  character on the virtual console.
- After a wrong password, util-linux `login` may ask for the user name again, so the preset covers
  the first attempt only. Record the observed behaviour in `docs/startx-autologin.md`; it is a
  limit, not a security gap (every account still needs its password).

### Follow-up items

<!-- dated-record: line numbers as of the commit that wrote it -->
This is a dated record: its line numbers are as of the commit that wrote it.

Ordered; each depends on the one before it.

```text
- [ ] Add an enable-autologin.sh --preset-user writer, verifier and status field
  - Mode: code
  - Rationale: The writer, verifier and read-only status are the base every preset consumer reads; they share one drop-in path with autologin so the modes exclude each other and the existing removal covers presets.
  - Evidence: enable-autologin.sh:414 writes only the autologin line; enable-autologin.sh:100-101 accept only "-o (-p )?-- \u" or --autologin; enable-autologin.sh:168 show_status reports only autologin; lib/common.sh:286 has no preset form.
  - Surfaces: enable-autologin.sh, lib/common.sh, tests/cases/login.sh, tests/cases/uninstall.sh
  - New Surfaces: (none)
  - Development: Add --preset-user <username> to main/change_autologin (same name, UID, shell and owner checks; no homed warning; never --remove-keyring), a mode argument to publish_autologin writing "ExecStart=-/usr/bin/agetty --skip-login -o '-p -- <user>' --noclear %I $TERM", preset_args_re and "verify_tty1_login --preset <user>" per docs/development.md "Design: username-preset TTY1 login", acceptance of preset_args_re in the password form, PRESET_USER_EXEC_RE in lib/common.sh, the "preset user <user> (<file>)" status line and "preset_user" JSON field, and usage/help text.
  - Acceptance: tests/cases/login.sh rows: the writer's drop-in bytes; verifier passes the lightXDM and Arch Wiki orders and rejects -n, \u, -f, --login-program, a mismatched user and an autologin line; --disable --require-password accepts a preset with a note; --status and --status --json show the preset user; a preset-to-autologin switch and back rolls back on a failed verify. tests/cases/uninstall.sh: uninstall.sh removes a preset drop-in and --keyring-only keeps it. Each new row fails with its code change reverted.
  - Verification: bash tests/run.sh && bash lint.sh
- [ ] Add install.sh --login-mode preset-user
  - Mode: code
  - Rationale: The user-facing switch reuses the password branch so PAM keyring lines are installed or kept, and only the getty step differs.
  - Evidence: install.sh:1034 accepts only password | autologin; lib/login-mode.sh:533 always calls enable-autologin.sh --disable --require-password; lib/login-mode.sh:447 reads only the autologin status line.
  - Surfaces: install.sh, lib/login-mode.sh, tests/cases/login.sh, tests/qemu-arch.sh, docs/startx-autologin.md, docs/installation.md
  - New Surfaces: (none)
  - Development: Accept preset-user at install.sh:1034 with password's --de/--keyring/--no-keyring rules (install.sh:1388 stays autologin-only) and in usage/help (install.sh:760, :864); in run_login_mode/configure_password_login call "enable-autologin.sh --preset-user <DESKTOP_USER>" in place of --disable --require-password, and print the preset line in the dry-run preview; add a <desktop>+presetuser QEMU row that types only the password, checks keyring unlock, and types a non-ASCII password; document the mode and the wrong-password behaviour the VM shows.
  - Acceptance: tests/cases/login.sh rows for --login-mode preset-user from password and from autologin (PAM keyring lines present afterwards), --dry-run output, refusal of extra options, and --login-mode password removing a preset; rows fail with the change reverted; the QEMU row passes on one desktop.
  - Verification: bash tests/run.sh && bash lint.sh (maintainer: bash tests/qemu-arch.sh xfce+presetuser)
- [ ] Show the preset user in install.sh --status and --doctor
  - Mode: code
  - Rationale: Status and doctor must name the preset without turning it into an autologin state, so the return-to-shell warning and keyring checks stay right.
  - Evidence: lib/status.sh:971 and :1121 know only autologin; lib/doctor.sh:1287-1365 maps everything not "enabled for" to "disabled"; lib/doctor.sh:1326 offers only --login-mode password to homed users.
  - Surfaces: lib/status.sh, lib/doctor.sh, tests/cases/diagnostics.sh
  - New Surfaces: (none)
  - Development: Carry "preset_user" into the install.sh --status JSON autologin object and the text row, add the "bash install.sh --login-mode preset-user" hint beside the reproduce args, make the doctor Autologin row read "disabled (preset user <user>; password required)", and name --login-mode preset-user in the homed hint.
  - Acceptance: tests/cases/diagnostics.sh rows for text and JSON status, the doctor row with a preset drop-in, and the Return to shell warning still firing under a preset; each fails with its change reverted.
  - Verification: bash tests/run.sh && bash lint.sh
```

<!-- /dated-record -->

## QEMU login test

`bash tests/qemu-arch.sh [--strict] [--rebuild-image] [desktop | <from>:<to> | (<desktop>|<from>:<to>)+(autologin|loginmode|lightdm|relogin|recovery|fix|zsh|fish|gpg|custom|uwsm|multiuser|package) ...]` (default: `plasma xfce`) proves the whole path on a real system: it builds an Arch Linux VM image in Docker with the requested desktops' packages (rebuilt only when the package set, `tests/qemu/build-image.sh` or the harness SSH key `id_vm.pub` changes), boots one VM per desktop with KVM, runs `install.sh --de <desktop>` as a test user, reboots, types the password at the TTY1 login, and checks twice that the desktop session starts (Xorg or Wayland as expected) and that PAM unlocked the keyring without a prompt. The second login proves an existing keyring unlocks too. An argument `<from>:<to>` (optionally `+<mode>`, such as `xfce:plasma+package`) installs `<from>`, then `<to>` in the same VM and checks `<to>` (for example, `xfce:plasma` verifies that switching desktops swaps the keyring PAM lines cleanly). An argument `<desktop>+autologin` installs with `--no-keyring --autologin`, checks `enable-autologin.sh --status`, and boots twice without typing a password. An argument `<desktop>+loginmode` boots with autologin, uses `--login-mode password` to switch to password login, verifies the owner UID, getty configuration and PAM keyring unlock at login, then uses `--login-mode autologin` and boots without a password again. An argument `<desktop>+lightdm` (for example, `xfce+lightdm`) adds `lightdm` and `lightdm-gtk-greeter` to the image, enables LightDM before installation, checks that `install.sh` disables and records it, runs both password logins and keyring checks, then runs `uninstall.sh` and checks that LightDM is enabled again, the `display-manager.service` link points to `lightdm.service`, and the state file is removed. An argument `<desktop>+relogin` (or `<from>:<to>+relogin`) logs out through the desktop's session manager (Plasma, XFCE, GNOME; other desktops are logged out by force with `loginctl terminate-user`), waits until the login prompt is back while the user's other processes (for example the keyring daemon) may still run, logs in again in the same boot and repeats the session and keyring checks. An argument `<desktop>+recovery` installs with `--no-keyring --autologin`, makes the session crash immediately, and proves that auto-start pauses with `getty@tty1` still active, the paused TTY1 shell executes a command typed through QMP, `--doctor` (prose and `--json`) reports the pause as a failure, and `--session-log` prints the crash line from the real journal. Then `--resume-autostart` must refuse the broken launcher, `--recover --dry-run` and `--resume-autostart --dry-run` must change nothing, `--recover` must restore the launcher and end the pause, `--resume-autostart` must end a second pause, and ending that shell starts the desktop. An argument `<desktop>+fix` installs with a password login and, after the first login, breaks three things on purpose: it removes the launcher and lightXDM's PAM lines and enables a stand-in `lxdm.service`. `--doctor` must name each fault, `--fix --dry-run` must change nothing, `--fix --non-interactive` must end with `Doctor: PASS`, and the second login proves the keyring unlock; with `LIGHTXDM_VM_KEEP=1` the VM is kept before anything is broken. An argument `<desktop>+zsh` or `<desktop>+fish` adds that shell's package to the image, makes it the test user's login shell, gives its startup file (`~/.zprofile` or `~/.config/fish/config.fish`) a line of the user's own and installs with `--setup-shell auto`. It checks the block in that file and what `--doctor` and `--status` say about it, proves on both logins that TTY1 started the desktop through that shell's startup file, and checks that `--setup-shell remove` and, with the hook written again, `uninstall.sh` leave the user's own line. An argument `<desktop>+gpg` needs no extra package: it starts the desktop's pinentry with `--version`, checks that the `--setup-gpg` dry run plans the replacement of the user's `pinentry-program` line and writes nothing, and installs with `--setup-gpg auto --gpg-ssh --gpg-replace-pinentry`. Both logins then require `gpg_agent_display` to be `ok` in `--verify-session --json`, `SSH_AUTH_SOCK` of a desktop process to be the agent's socket and the agent's startup display to be the session's, and at the end `--setup-gpg remove` must restore the replaced line. No passphrase dialog is typed into. One VM directory holds one image, so switching between lanes with and without `+zsh` or `+fish` rebuilds it; a second `LIGHTXDM_VM_DIR` avoids that. An argument `<desktop>+custom` sets up a session lightXDM has no built-in template for, `openbox` on X11, as a fresh install through `install.sh --install-session` (the desktop of the spec only picks the packages of the image): `--list-sessions` must name its entry, the dry run must write nothing, both logins must reach the session with the keyring unlocked, and a second install between them must keep the line the user added to the template. An argument `<desktop>+uwsm` does the same on Wayland with `labwc` started through `uwsm`; `graphical-session.target` must be active after each login, a second `--uwsm` must be refused because the template exists, and no polkit agent is probed because that template starts none. A custom Wayland session without `--uwsm` has no VM lane; the stubbed cases cover it. An argument `<desktop>+multiuser` adds a second account, `tester2`, beside the machine login owner `tester`: `tester2` must have neither the `wheel` group nor sudo rights, installs its home files, is refused `--pam-only` and `--login-mode`, logs in between two logins of the owner and uninstalls again, and after each of its steps the checksums of `/etc/pam.d/login` and of the owner and keyring records in `/etc/lightxdm` must equal those from before; at the end the owner's `uninstall.sh` must remove the owner record and the keyring lines. With `LIGHTXDM_VM_KEEP=1` that VM is kept after the second account's login, and `gnome+multiuser` and `lxqt+multiuser` are not covered. An argument `<desktop>+package` tests the AUR package instead of the copied tree: it builds `lightxdm` from the tracked files (staged or not) with `aurgen --build-only local` in a temporary clone, so `aur/` stays untouched (it needs `aurgen` and `makepkg`), installs it with `pacman -U`, checks the post-install and post-upgrade notes, sets up with `lightxdm-install --de <desktop>`, runs both logins, then `lightxdm-update` and a third login, and ends with `sudo lightxdm-uninstall` and `pacman -R lightxdm`. VM disks are opened with `-snapshot`, so every run starts from the same clean image.

Every booted login also runs lightXDM's own diagnostics (`session_checks()` in `tests/qemu/vmtest.py`; `+package` runs them as `lightxdm-install`). `install.sh --verify-session` and `--verify-session --json` run through `run_in_session()` as a short-lived unit of the user's systemd manager (`systemd-run --user`) that is given the variables of the TTY1 desktop session; polkit counts such a unit as part of that session. `run_in_session()` takes those variables from the session's own processes and the Wayland socket, never from the user manager, whose own copy is one of the things `--verify-session` checks. The report must have `ok` true, TTY `tty1`, the expected session type, and the checks `power_off`, `activation_display` and `keyring` passing (`keyring` is `skip` with autologin). `install.sh --doctor` and `--doctor --json` run as the test user in a plain login shell and must report `healthy` true and `issues == 0`; warnings do not fail the run and go to `driver.log`. The first login after the install (`login1`; `+recovery` has none) also proves `--sync-env`: the test removes `WAYLAND_DISPLAY` or `DISPLAY` from the user manager, checks that `--verify-session --sync-env --dry-run` names the repair and changes nothing, and that the live `--verify-session --sync-env` restores the variable.

It needs Docker, `qemu-system-x86_64`, read/write access to `/dev/kvm`, `python3` and `ssh`, and prints `SKIP` when one is missing. Add `--strict` or set `LIGHTXDM_STRICT_TESTS=1` to exit 1 on a `SKIP`; the default is exit 0. The image is reused while the package set, `build-image.sh` and the harness SSH key `id_vm.pub` are unchanged (a missing `id_vm` or `id_vm.pub` makes a new key pair, so the next run rebuilds the image), and `--rebuild-image` forces a fresh image with current Arch packages. Images, the package cache and per-desktop logs and screenshots live in `${XDG_CACHE_HOME:-~/.cache}/lightxdm-vm` (`LIGHTXDM_VM_DIR`). That directory is created `0700`; an existing one is used only when it is yours and is empty or holds `.run.lock` from an earlier run, and is then made `0700`. `$HOME`, sticky directories such as `/tmp`, mount points and ancestors of the checkout are refused before anything is written. A cache from before `.run.lock` is refused too, until you keep it by creating that marker (`touch <dir>/.run.lock`) or move it aside. `LIGHTXDM_VM_JOBS` sets how many VMs run at once (4 GiB each, default 2), and `LIGHTXDM_VM_KEEP=1` leaves each VM running after its first login for debugging. The test copies the working tree, so uncommitted changes are tested as they are.

The full live matrix is these three commands:

```sh
bash tests/docker-arch.sh --strict
bash tests/qemu-arch.sh --strict plasma gnome xfce xfce+autologin
bash tests/qemu-arch.sh --strict plasma+recovery gnome+recovery xfce+recovery gnome+fix xfce+fix xfce+zsh plasma+fish plasma+gpg gnome+gpg xfce+gpg xfce+custom budgie+uwsm xfce+multiuser plasma+multiuser
```

The last one builds one image with the packages of all its lanes; it can be split over several runs, each with its own `LIGHTXDM_VM_DIR`. A run of `tests/qemu-arch.sh` without arguments covers only `plasma xfce`.

## Release

The git tag `vX.Y.Z` is the only version source (there is no VERSION file): a fix bumps the patch
number, a new feature the minor number, a breaking change the major number. Before tagging, run every
gate on the final tree: `bash lint.sh`, `bash tests/run.sh --strict`, `bash tests/gpg-isolation-check.sh`,
`bash tests/docker-arch.sh --strict`,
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
