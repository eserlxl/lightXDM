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
allow unprivileged user namespaces (`unshare -r true` must succeed); keep `/dev/full`; give the user
read and write access to `/dev/kvm` (two Python unit tests skip without it); and keep the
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

The fixtures start with `umask 022` so a group-writable default does not change the permission checks.
To check that a test refactor keeps every assertion, save the normalized `PASS:`/`SKIP:` rows of a
`bash tests/run.sh` log before the change and compare them with a run after it (the sed masks the
per-run `mktemp -d` paths):
`LC_ALL=C sed -nE '/^(PASS|SKIP): /{s#/[^[:space:]]*/tmp\.[A-Za-z0-9]{10}#<TMP>#g;p}' run.log | LC_ALL=C sort > after.sorted && diff before.sorted after.sorted`.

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

`dotfiles/template-history.sha256` lists the checksums of every version of the home templates,
`lib/tty1-login.sh`, `pam/gnome-session-type.conf` and the three files below `initcpio/`. This lets lightXDM recognize
older copies even without `.git`.
After editing a template, regenerate the list through a temporary file, so a run that fails or refuses (as in a
shallow clone) leaves the list as it was:
`bash tests/template-history.sh > dotfiles/template-history.sha256.tmp && mv dotfiles/template-history.sha256.tmp dotfiles/template-history.sha256`;
`bash tests/template-history.sh --check` (run by `lint.sh` and `tests/run.sh`) fails until the list
matches the git history. When the edit changes `_lightxdm_record_attempt` in
`dotfiles/.bash_profile`, also refresh both the `zsh` and `fish` snippet fences in
`docs/startx-autologin.md` from `bash install.sh --shell-snippet zsh` and
`bash install.sh --shell-snippet fish` (`print_shell_snippet` in `lib/shell-hooks.sh` embeds that
function, and `tests/cases/cli.sh` checks both fences byte-for-byte). Take the change out again in
`tests/start-block-171.sed`: the tests make the older start blocks from this version's with it.

The `dotfiles/.xinitrc-*` launchers are rendered files. Change `render_xinitrc`
(`lib/x11-startup.sh`), then write each launcher with
`bash tests/render-xinitrc.sh <de> > dotfiles/.xinitrc-<de>` (`i3`, `xfce`, `mate`, `cinnamon`,
`lxde` and `lxqt`); `tests/cases/sessions.sh` compares every shipped launcher with its rendered text
byte for byte.

## Adding an install option

When adding an option to `parse_install_args` in `install.sh`, declare its variable on a `local` line
of `install_main` (see [Option parsing](#option-parsing)): without that line, an environment variable
of the same name becomes the option's value. Add the option to the `only_options_seen`
allowlist of any exclusive or standalone mode that should accept it (a new mode guarded by
`only_options_seen` is picked up automatically by regeneration), then regenerate the verdict
table in `tests/cases/cli-exclusive-mode-verdicts.tsv` with
`LIGHTXDM_REGEN_VERDICTS=1 bash tests/run.sh`, or run only the cli case file from the repository root:

```bash
LIGHTXDM_REGEN_VERDICTS=1 bash -c 'set -euo pipefail; source tests/fixtures.sh; source tests/cases/cli.sh; finish_harness'
```

Review the diff in `tests/cases/cli-exclusive-mode-verdicts.tsv` — new rows should be refusals unless
a mode is meant to accept the option — and commit the updated table with the change; normal
`bash tests/run.sh` runs fail with `MISSING_FIXTURE_OPT` or `MISSING_FIXTURE_MODE` until the table
covers every option in `parse_install_args` and every `only_options_seen`-guarded mode.

For an option that manages a file under `~/.config/lightxdm`, define a `check_*_path` / `apply_*`
pair in `install.sh` over `_check_lightxdm_config_file_path` and `_write_lightxdm_config_file`
(with `lightxdm_config_file_path`), following `check_autostart_delay_path` /
`apply_autostart_delay`, `check_crash_window_path` / `apply_crash_window`, and
`check_session_journal_path` / `apply_session_journal`. Call `check_*_path` in `check_home_settings`,
which runs before the first setting is written and before `plan_install_owner`, and pass it as
the re-check callback to `_write_lightxdm_config_file` inside `apply_*`.

Hand-kept places to check when adding an install option:

- **`--help` text and `usage` line** — `parse_install_args` and `install_main` (`install.sh`): add the
  option's line to the "Options" text that `--help` prints. The completion scripts and the
  `docs/cli-reference.md` coverage row take the option list from that text, and
  `tests/cases/completions.sh` fails with `missing --<option>` until the line is there. Add the
  option to the `usage` string, the first line of `--help`, too; `tests/cases/cli.sh` fails with
  `missing --<option>` until that text names every long option of the parser except the deprecated
  `--no-polkit-rule`.
- **`--pam-only` refusal text** — `pam_only` block in `run_install_mode` (`install.sh`): keep the
  hand-listed disallowed options in its `refuse_options` message aligned with its `only_options_seen`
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
  call the option's `apply_*` helper in preview mode (`1`, alongside `apply_shell_hook` and
  `apply_gpg_setup`; a file under `~/.config/lightxdm` belongs in `apply_home_settings`),
  after validating its path via `check_*_path` ahead of `plan_install_owner`. Pinned by
  `autostart_delay_cli_case` (`tests/cases/home-files.sh`), `crash_window_cli_case`
  (`tests/cases/cli.sh`), and `session_journal_cli_case` (`tests/cases/cli.sh`).
- **Standalone mode blocks** — `de_specified` standalone blocks in `run_install_mode` (`install.sh`):
  for an option that runs without `--de`, add a block guarded by `only_options_seen`, a non-root
  `EUID` check when `dry_run` is `0`, and `check_home_dir_safe` before calling its `apply_*`
  helper. `--autostart-delay`, `--crash-window` and `--session-journal` share one block, so they go
  together; another file under `~/.config/lightxdm` joins it.
  Pinned by `exclusive_mode_verdicts_case` (`tests/cases/cli.sh`), `autostart_delay_cli_case`
  (`tests/cases/home-files.sh`), `crash_window_cli_case` (`tests/cases/cli.sh`),
  `session_journal_cli_case` (`tests/cases/cli.sh`), and `session_journal_exclusive_refusal_case`
  (`tests/cases/rollback-guards.sh`).
- **`--status` Reproduce builder** — `reproduce_args` / `reproduce_text` builder in
  `status_reproduce_args` (`lib/status.sh`): starting from `saved_install_args` (`lib/choices.sh`),
  append the option when live state is valid or managed and omit it when absent, invalid, or
  symlinked. For a managed preset user, use `arch` when the picture cannot be determined. Pinned by
  `status_preset_reproduce_case` (`tests/cases/status-and-previews.sh`),
  `status_autostart_delay_reproduce_case` (`tests/cases/diagnostics-cases.sh`),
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
  `lightxdm-autologin [--preset-user] <username>`, and `<username>` mirrors `shell_cannot_log_in` in `lib/common.sh` and drops shells named `nologin`, `false` or `git-shell` and names
  outside the spelled-out portable charset. All three run `getent passwd` only from an absolute path.
  When it fails, bash uses `compgen -u` minus `root` (and minus names outside the charset for
  `<username>`), while zsh and fish apply the full rules to `/etc/passwd`. Zsh's `_users` and fish's
  `__fish_complete_users` are not used: both offer every account, and the fish helper runs `getent`
  from a relative `PATH` entry; a zsh `users` style therefore has no effect here. An option that
  `--help` lists with a `<user>` or `<username>` value joins `opt_user` on its own and gets only the
  UID rule; one that also needs the shell and charset rules sets `is_user_pos` too, as `--preset-user`
  does in all three files. Pinned by the `"(d) User completion"`
  and `"(f) Fish and zsh user completion"` blocks in `tests/cases/completions.sh`.
- **`install-pending` no-write row** — `ro_cmds` in `install_pending_lifecycle_case`
  (`tests/cases/templates-and-keyring.sh`): add standalone and `--dry-run` invocations of the new option so
  `install_pending_lifecycle_case` pins that they never write `install-pending` (written only by
  `write_install_pending` in `apply_install`).
- **User docs** — `docs/cli-reference.md` is the only guide that describes options in full: add the
  option's bullet to the section it belongs to, and its name to the table under "Options" in
  `docs/installation.md`, which only links there. The other guides keep a short summary and a link.
  Keep the hand-copied option lists of `docs/cli-reference.md` aligned with their counterparts: the
  optional flags in the `--install-session` bullet with that option's lines in `install.sh`
  `--help`; the paired modes in the `--dry-run` bullet; the list in the `--pam-only` bullet with the
  `pam_only` refusal text in `run_install_mode` (`install.sh`); and the "Root and user rules"
  section. The option-coverage blocks in `tests/cases/cli.sh` pin an option's bullet in
  `docs/cli-reference.md` and its name in `docs/installation.md`. `check_docs_tree`
  (`tests/check_repo_integrity.py`) checks each top-level Markdown file and each directory with
  Markdown under `docs/`. The tree and installed links include new, unignored guides before staging.
  Add them to the release along with the files that link to them. `doc_path` still requires a tracked
  top-level guide. `check_install_option_docs`
  (`tests/check_repo_integrity.py`) pins the `--pam-only` list to the refusal message and allowlist
  in `run_install_mode` (`install.sh`), and the `--dry-run` paired-mode list to the
  `only_options_seen` calls that take `--dry-run` plus its table of other `--dry-run` modes.
  `check_cross_doc_option_lists` (`tests/check_repo_integrity.py`) keeps the `--install-session`
  optional flags equal in `install.sh --help` and `docs/cli-reference.md`, and the `--guided` key
  options present in `--help`, `docs/features.md` and `docs/cli-reference.md`. `check_root_rules_doc`
  (`tests/check_repo_integrity.py`) pins "Root and user rules" to the root guards; a new mode or
  guard that fits no row needs that function's table updated in the same commit. The `--dry-run`
  modifier list ("apply as in the install") stays hand-maintained.

## Privilege boundaries

The rules the privilege audit checked, each with what pins it:

- **Shell scripts under sudo:** `machine_login_is_fresh` and `claim_install_owner` (`lib/owner.sh`),
  `legacy_pam_backup_candidate` (`lib/pam.sh`) and `_start_locked_sudo_script` (`lib/start-locked.sh`)
  pass a single-quoted script to `sudo sh -c` or `sudo bash -c` and hand every value in as a positional argument, and so do the callers of `_login_mode_sudo_script`
  (`lib/login-mode.sh`) that give it a `-c`; there is no other `sudo sh -c`, `sudo bash -c` or
  `eval` as root.
- **`authenticate_sudo` (`install.sh`):** it uses `sudo -n` under `--non-interactive` and runs no
  `sudo -v` after a failed stderr write, which covers `run_fix` (`lib/repair.sh`),
  `run_login_mode` (`lib/login-mode.sh`) and `claim_install_owner` (`lib/owner.sh`) (pinned by
  `auth_sudo_write_error_case` and `update_sudo_write_error_case` in `tests/cases/cli.sh`).
- **Refusals run no sudo:** an exclusive-mode refusal stops before any sudo call (pinned by
  `exclusive_mode_verdicts_case` (`tests/cases/cli.sh`)).
- **Repeated flags:** the six `argument_count` modes (`--set-owner`, `--shell-snippet`,
  `--check-keyring`, `--verify-session`, `--session-log` and `--guided`) refuse a repeated flag on
  purpose.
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
├── lib/                     # modules sourced beside the scripts (common.sh, x11-startup.sh, status.sh, doctor.sh, repair.sh, shell-hooks.sh, gpg.sh, sessions.sh, login-programs.sh, checks.sh, preflight.sh, guided.sh, login-mode.sh, desktops.sh, pam.sh, choices.sh, package-changes.sh, dotfiles.sh, paths.sh, display-managers.sh, owner.sh, verify-session.sh, uninstall-home.sh, uninstall-pam.sh, uninstall-display-managers.sh, uninstall-preview.sh, disk-initramfs.sh, disk-password.sh, start-locked.sh) and standalone scripts tty1-login.sh, package-update.sh, login-check.sh and start-guard.sh
├── enable-autologin.sh
├── uninstall.sh
├── lint.sh
├── alpm/
│   ├── lightxdm-login-pacnew.hook  # packaged pacman hook: runs pam/login-pacnew-note.sh after util-linux updates
│   ├── zzz-lightxdm-update.hook  # packaged pacman hook: runs lib/package-update.sh after lightxdm's own update
│   └── zzzz-lightxdm-login-check.hook  # checks the next TTY1 login after package changes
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
├── initcpio/
│   ├── hooks/lightxdm       # busybox ash runtime hook: asks for the LUKS passphrase before encrypt and stores it in root's user keyring
│   ├── install/lightxdm     # mkinitcpio build hook: adds keyctl and the runtime script
│   └── lightxdm.conf        # mkinitcpio.conf.d drop-in: inserts lightxdm before encrypt when the hook is present
├── polkit/
│   └── 49-nopasswd.rules  # last rule older versions installed, pinned in lib/common.sh by LIGHTXDM_OLD_POLKIT_HASHES and used by the tests
├── docs/
│   ├── README.md          # technical reference and guide index
│   ├── article.md         # how a TTY1 login starts the desktop
│   ├── cli-reference.md
│   ├── development.md
│   ├── features.md
│   ├── gpg-agent.md
│   ├── installation.md
│   ├── kwallet-autounlock.md
│   ├── measurements/      # method and results of the login comparison
│   ├── polkit-support.md
│   └── startx-autologin.md
├── tests/
│   ├── cases/             # behavior test groups by feature, sourced by run.sh in a fixed order
│   ├── check_repo_integrity.py  # verifies aurgen manifest, ALPM hooks, frozen SHA-256 files, and -B Python hygiene
│   ├── docker-arch.sh     # real PAM logins, --take-pacnew and a second user in an Arch container (needs Docker)
│   ├── gpg-isolation-check.sh  # runs the suite in bwrap; fails if a case reaches the host gpgconf or gpg-connect-agent
│   ├── fixtures.sh        # shared counters, stubs, fixtures, cross-suite case helpers and init_preflight_fixture, sourced by run.sh before the cases
│   ├── qemu-arch.sh       # real TTY1 logins in QEMU VMs (needs Docker and KVM)
│   ├── qemu/
│   │   ├── build-image.sh  # builds the VM image in a privileged Arch container
│   │   ├── measure.py      # prepares the four Xfce logins, runs the comparison and reports the samples
│   │   ├── measure_guest.py  # records Enter, program starts, the X11 windows and memory inside the guest
│   │   └── vmtest.py       # boots one VM, installs, types the TTY1 login, checks the session
│   ├── render-xinitrc.sh  # renders a bundled X11 launcher from lib/x11-startup.sh
│   ├── run.sh             # behavior suite entry point and Python unit tests (--strict fails on skipped checks; --help)
│   ├── start-block-171.sed  # turns this version's start block into the one of v1.7.1, for the tests of older files
│   ├── template-history.sh  # prints or --check-verifies dotfiles/template-history.sha256 from git history
│   ├── test_measure.py    # unit tests for the Xfce login comparison, without a VM
│   ├── test_repo_checks.py  # unit tests for check_repo_integrity.py (run by tests/run.sh, or python3 -B -m unittest discover -s tests)
│   └── test_vmtest.py     # host-side unit tests for qemu/vmtest.py and the functions of docker-arch.sh (run by tests/run.sh, or python3 -B -m unittest discover -s tests)
└── LICENSE
```

## Script modules

Most functions of `install.sh` and `uninstall.sh` live in modules under `lib/`, one per feature area;
`enable-autologin.sh` sources `lib/common.sh`, `lib/disk-initramfs.sh` and `lib/disk-password.sh`. The Project Structure `lib/` comment lists all
modules. Each module has a section below whose Function and Callers columns `check_module_docs`
(`tests/check_repo_integrity.py`) compares with the code; the two tables of the functions that stay in
`install.sh` and `uninstall.sh` it compares by name only. Only `lib/x11-startup.sh`, which renders
the bundled X11 launchers (`dotfiles/.xinitrc-*`), has no section of its own.

- **What a module holds:** functions only, apart from the shared settings in `lib/common.sh`.
- **What an entry script keeps:** its settings, constants, shared arrays, preview globals and `main`,
  guarded by `[[ "${BASH_SOURCE[0]}" == "$0" ]]` so tests and `uninstall_home` can source it.
  `install.sh` also keeps the `install_main` option loop (`parse_install_args`); see
  [What stays in `install.sh`](#what-stays-in-installsh). `uninstall.sh` also keeps the autologin and
  Polkit rollback, the `DRY_*` preview globals and helpers and the `$EUID` helpers; see
  [What stays in `uninstall.sh`](#what-stays-in-uninstallsh).
- **Loading:** `. "$SCRIPT_DIR/lib/<area>.sh"`, so modules resolve beside the script in a checkout, a copied or
  symlinked tree, or `/usr/share/lightxdm`. A missing module stops the script with "No such file or
  directory". All top-level sourcing finishes before `main "$@"` runs.

### Packaging, lint and fixtures

- **Adding a module:** source `lib/<name>.sh` from its entry script and add it to these places:
  - `scripts=()` in `lint.sh`, whose own tracked-file check fails without it;
  - the Project Structure `lib/` comment, the **Lint entries** bullet below and a
    ``### `lib/<name>.sh` `` section with a Function | Callers table: `check_module_docs`
    (`tests/check_repo_integrity.py`) fails while one of these three is missing, and also when one
    of them names a `lib/<name>.sh` that is not a tracked module. It reads the Lint entries names
    only in backticks, on the line that starts with that bullet's title and on its indented
    continuation lines.

  `check_launcher_paths` and the `lib:` section of `aur/aurgen.install.yaml` pick the module up
  without an edit. A module that `uninstall.sh` sources also needs:
  - a link in each of the seven selective `uninstall.sh` sims below and no mention of `EUID`, not
    even in a comment (Case 56b fails on either), because the sims patch `$EUID` only in
    `uninstall.sh`, `lib/common.sh` and `lib/uninstall-home.sh`;
  - mode `100644` in git, its name in the world-readable sentence of the **Package paths** bullet, and
    its name in the source point of the `lib/uninstall-home.sh` section.
- **Package paths:** `aur/aurgen.install.yaml`'s `lib:` section (`source: lib`,
  `destination: usr/share/$pkgname/lib`, `permissions: read-only`) installs every tracked file under
  `lib/` as `0644` to `/usr/share/lightxdm/lib/<area>.sh`. Only `lib/start-guard.sh` becomes `0755` afterwards, by a line
  of `post_package`, because the login files run it themselves. `uninstall.sh` and the modules it sources
  (`lib/common.sh`, `lib/disk-initramfs.sh`, `lib/disk-password.sh`, `lib/uninstall-home.sh`,
  `lib/uninstall-pam.sh`, `lib/uninstall-display-managers.sh` and `lib/uninstall-preview.sh`) must stay world-readable,
  tracked as `100644` and installed `0644`: `uninstall_home` and root `preview_home_dotfiles` re-source
  `uninstall.sh` inside `run_in_target_home` after `setpriv` drops to the target user, and an unreadable
  module makes home cleanup fail after the shared rollback has already run.
- **Path checks (`tests/check_repo_integrity.py`):** `check_launcher_paths` verifies that all four
  `/usr/bin/lightxdm-*` launchers (`bin/`), the entry script each one runs under
  `/usr/share/lightxdm/`, every `lib/` module those scripts source and the preset-user template
  `lib/tty1-login.sh` are packaged at their runtime paths. `check_installed_paths` checks relative
  links to Markdown pages, `LICENSE` and local images in the installed guides and README, and that the script which
  `dotfiles/.bash_profile` runs is installed as `0755`.
  `check_alpm_hook` verifies that each hook in `alpm/` is packaged to `/usr/share/libalpm/hooks/`, has the
  `[Trigger]` that its table names (`Operation`, `Type`, `Target`) and `When = PostTransaction`, and that its
  `Exec =` script exists and is packaged: under `pam/` for `lightxdm-login-pacnew.hook`, under `lib/` for
  the update and TTY1 login check hooks.
- **Package update (`lib/package-update.sh`):** `zzz-lightxdm-update.hook` runs it as root after pacman installed
  or updated the package. Its name sorts before the TTY1 login check. A `post_upgrade` note comes before the hooks.
  - The hook clears the environment, because pacman passes on that of its caller, `PATH` included.
  - Each account with a login shell runs `renew_after_package_update` (`lib/dotfiles.sh`) itself, through
    `setpriv`, in a session without a terminal, for at most a minute. Only the exit status comes back: 64, plus 1
    for renewed files, plus 2 for something left to the user; every other status counts as left. So no text from a
    home folder reaches root's terminal.
  - Nobody is asked, so a file in a home folder is renewed only when everything says that nobody changed it:
    `installed-dotfiles` has its checksum, `dotfiles/template-history.sha256` has it too, it is a plain file with one
    name and the installed mode, its start script is for the saved desktop, and no `*.lightxdm-new` waits beside it.
    The record alone is not enough: it also holds start scripts from the user's own template and files of a newer
    lightXDM. Homes from before 1.1.0 have no record, so their first renewal is the user's own.
  - A start block of zsh or fish is replaced only when it is one that a release wrote. Its checksum stands in
    `refresh_managed_shell_hooks_on_update`; `--update` replaces an edited block too.
  - `dotfile_template_seen` checks the recorded installed or offered text and any waiting copy for both update
    paths. Manual updates record new offers, so dismissing a waiting copy keeps the record of its text.
  - It does not see a change of the PAM lines, of `pam/gnome-session-type.conf` or of the packages of a desktop. A
    release with such a change says in its notes that the owner runs `lightxdm-update`. It names only two old states
    of the shared login: a keyring line of 1.1.0 and older, and traces of lightXDM without an owner record.
- **TTY1 login check (`lib/login-check.sh`).** `zzzz-lightxdm-login-check.hook` orders the check after renewal.
  Its path triggers cover Install, Upgrade and Remove because a removed file can disappear during an upgrade. lightXDM's
  own commands are left out, so an update of lightXDM alone ends with what the renewal hook leaves to the user.
  The script starts with the same clean environment as the renewal hook. It reads the owner UID and gives the passwd lookup
  and the lookup of the home folder three seconds each, and the whole check 20 seconds, so that a server that does not
  answer cannot hold pacman. It checks the system PAM stack and the owner's login shell, escaping diagnostic paths and
  account names.
  The hook has `NeedsTargets`: the script reads the changed files on standard input and passes on the names of the programs
  and session entries that are gone. The launcher check runs as the owner through `setsid`, `timeout` and `setpriv`, for
  at most ten seconds. A command without a path that it cannot find counts only when it is one of these names, because the
  login may have a `PATH` of its own. Status 64 says that a program is gone.
  After status 0 the output of the same child counts: the lines of `login_program_faults` (`lib/login-programs.sh`).
  Root never runs `ldd` on these programs. It takes at most 16 KiB and eight lines, drops each one with a field that
  holds anything but letters, digits or `/._+:@~$-`, and builds the sentences with `program_fault_texts`. Any other
  status, the one of the time limit included, says nothing.
  Like the renewal hook, the child uses `read_state_home` (`lib/dotfiles.sh`) to find the state directory. A damaged
  record rules out only the undo hint. The child prints `good-login` last if `last_good_login` (`lib/package-changes.sh`)
  finds one. Root checks for that word on the last line and adds the `--undo-update` hint. The script makes no changes and always exits 0.
  `tests/cases/packages.sh` supplies a PAM tree, security modules, a passwd entry and stand-ins for `setpriv` and `ldd`.
- **Completions:** three sections of `aur/aurgen.install.yaml` install them as `0644`, and
  `CONDITIONAL_MAPPINGS` in `tests/check_repo_integrity.py` pins their destinations:
  - `completions:` installs `completions/bash` to `/usr/share/bash-completion/completions`.
    `lightxdm-install` defines `_lightxdm_complete` from each command's cached `--help` output; the
    other three files source it and register `complete -F`. All four are listed in `lint.sh`
    `scripts=()`.
  - `completions_zsh:` installs `completions/zsh` to `/usr/share/zsh/site-functions`: one file,
    `_lightxdm` (`#compdef` for all four launchers). `lint.sh` checks it with `zsh -n` when zsh is
    installed.
  - `completions_fish:` installs `completions/fish` to `/usr/share/fish/vendor_completions.d`.
    `lightxdm-install.fish` defines `__lightxdm_complete`; the other three files source it from
    `(status dirname)` and register `complete -c`. `lint.sh` checks them with `fish --no-execute`
    when fish is installed.
- **Lint entries:** `lib/common.sh`, `lib/x11-startup.sh`, `lib/status.sh`, `lib/doctor.sh`,
  `lib/repair.sh`, `lib/shell-hooks.sh`, `lib/gpg.sh`, `lib/sessions.sh`, `lib/login-programs.sh`, `lib/checks.sh`,
  `lib/preflight.sh`, `lib/guided.sh`, `lib/login-mode.sh`, `lib/desktops.sh`, `lib/pam.sh`,
  `lib/choices.sh`, `lib/package-changes.sh`, `lib/dotfiles.sh`, `lib/paths.sh`, `lib/display-managers.sh`, `lib/owner.sh`,
  `lib/verify-session.sh`, `lib/uninstall-home.sh`, `lib/uninstall-pam.sh`,
  `lib/uninstall-display-managers.sh`, `lib/uninstall-preview.sh`, `lib/tty1-login.sh`, `lib/package-update.sh`,
  `lib/login-check.sh`, `lib/disk-initramfs.sh`, `lib/disk-password.sh`, `lib/start-locked.sh` and `lib/start-guard.sh` are listed in `scripts=()` in
  `lint.sh` (checked by its `git ls-files` completeness check, along with `initcpio/hooks/lightxdm`
  and `initcpio/install/lightxdm`). `lint.sh` checks
  each `lib/*.sh` standalone and also checks `install.sh`, `uninstall.sh`, `enable-autologin.sh`
  and `tests/render-xinitrc.sh` with `shellcheck -x -a` (following
  `. "$SCRIPT_DIR/lib/<area>.sh"` via `source-path=SCRIPTDIR`). Cross-module
  caller outputs written only for outside readers (SC2034) and lowercase caller locals or unquoted
  associative-array nameref keys read across a module boundary (SC2154) must be preserved and
  annotated where standalone ShellCheck cannot see the caller. `tests/cases/sessions.sh` generates
  its `lint_py_fixture` stubs from `scripts=()`, and `tests/cases/templates-and-keyring.sh` greps
  `install.sh` and `lib/*.sh` so every guide reference keeps using `doc_path`.
- **Copied-tree and symlinked-tree fixtures:** a temporary-tree fixture that runs `install.sh` gives
  it every `lib/*.sh`. A simulated-root fixture `sed`-patches the `$EUID` comparisons of the files it
  copies, so a comparison that moves to another file needs that file patched too.
  - **Whole `lib/`, copied or symlinked (a new module needs no edit):** `$tty1_bin`
    (`tests/fixtures.sh`), `$xinit_installer` (`tests/cases/sessions.sh`), `$spaced_root` and
    `autologin_require_password_case`'s `$root/sim` (`tests/cases/templates-and-keyring.sh`),
    `$doc_past_repo` (`tests/cases/diagnostics-paths.sh`), `$qemu_fixture` and `$qemu_stale_repo`
    (`tests/cases/packages.sh`), `$past_repo` (`tests/cases/state-and-owner.sh`),
    `pam_rollback_probe_failure_case`'s `$root/fake-root` (`tests/cases/rollback-guards.sh`),
    `$dm_blk_sim` and `$hf_dir/unreadable_repo` (`tests/cases/options-rollback.sh`), and
    `$lm_case/sim` (`tests/cases/login.sh`; its `uninstall.sh` patch only runs `--keyring-only`).
  - **`install.sh` sims with patched modules:** both link every `lib/*.sh` they do not patch.
    `set_owner_cli_case`'s `$root/sim` (`tests/cases/state-and-owner.sh`) patches `$EUID` only in
    `install.sh` and `lib/owner.sh`, for `--set-owner`; its guard fails on every host unless exactly
    one of `install.sh` and `lib/*.sh` defines `set_machine_owner()` and the sim patches that file.
    `login_mode_autologin_account_guards_case`'s `$root/sim`
    (`tests/cases/templates-and-keyring.sh`) patches `install.sh`, `lib/common.sh` and
    `lib/owner.sh`, and has no such guard.
  - **`enable-autologin.sh` sim:** `autologin_identity_guards_case`'s `$root/sim`
    (`tests/cases/templates-and-keyring.sh`) holds a patched `enable-autologin.sh`, a patched
    `lib/common.sh`, and symlinks to `lib/disk-initramfs.sh` and `lib/disk-password.sh`.
  - **Selective `uninstall.sh` sims (`tests/cases/options-rollback.sh`):** seven sims build `lib/` file by
    file from the modules that `uninstall.sh` sources; see
    [What stays in `uninstall.sh`](#what-stays-in-uninstallsh).
- **Shared constants:** `tests/cases/sessions.sh` checks that `LIGHTXDM_KEYRING_LINES`,
  `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE` and `GNOME_SESSION_TYPE_DEST` are
  identical in `install.sh` and `uninstall.sh`. `tests/check_repo_integrity.py` checks that
  `LIGHTXDM_OLD_POLKIT_HASHES` in `lib/common.sh` includes the frozen Polkit rule's SHA-256 digest.

### `lib/common.sh` (shared helpers across all entry scripts)

- **Source points:** `install.sh` (after top-level `readonly` constants), `uninstall.sh` (after
  `SCRIPT_DIR`) and `enable-autologin.sh` (after `SCRIPT_DIR`). `run_login_mode`
  (`lib/login-mode.sh`) sources `uninstall.sh` and `enable-autologin.sh` together in one privileged
  shell, so `lib/common.sh` can be sourced more than once in the same shell.
- **Shared settings & constants:** Declares `MACHINE_OWNER_FILE` (env-overridable,
  default `/etc/lightxdm/owner-uid`), `TTY1_CACHE_DIR`, `LIGHTXDM_OLD_POLKIT_HASHES` and `AUTOLOGIN_EXEC_RE` (systemd `ExecStart=` autologin regex) without
  `readonly` so re-sourcing `lib/common.sh` stays safe. Exports `SYSTEMD_OFFLINE=1` inside a chroot
  (`system_is_offline`), so that an ordinary user's `systemctl` reads the units of the disk too. Also reads `SCRIPT_DIR`, `LOGIN_FILE`,
  `EUID`, `SUDO_UID`, `SUDO_USER`, `PWD`, and test seam `LIGHTXDM_TRUSTED_ROOT`.
- **Package & lint:** `/usr/share/lightxdm/lib/common.sh` (world-readable `0644`, required when
  `uninstall.sh` re-sources it after dropping root); listed in `lint.sh` `scripts=()` and followed
  by `shellcheck -x -a` from `install.sh`, `uninstall.sh` and `enable-autologin.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `log` | `install.sh`, `main` (`uninstall.sh`), `lib/*` modules, `lib/common.sh` (`check_state_file_parents`, `lock_machine_owner`, `require_machine_owner`, `check_tty1_getty`, `check_root`, `restart_with_sudo`, `option_error`) | None |
| `update_note` | `apply_install` (`install.sh`), `keep_x_server` and `update_packages` (`lib/desktops.sh`), `update_dotfile` and `remove_pending_dotfile` (`lib/dotfiles.sh`), `ask_update_owner` (`lib/owner.sh`), `configure_pam` and `skip_keyring_pam` (`lib/pam.sh`), `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`) | Adds a line to `update_changes`, a local of `install_main`; in every other run nobody reads it |
| `system_is_offline` | Every script that sources the library, at once; `verify_tty1_login`, `disable_autologin` and `reload_autologin` (`enable-autologin.sh`), `disable_display_managers` (`lib/display-managers.sh`), `unusual_tty1_login` (`lib/login-mode.sh`), `check_kernel_modules` (`lib/checks.sh`), `disk_password_problem` (`lib/disk-password.sh`), `start_locked_problem` (`lib/start-locked.sh`) | Reads `SYSTEMD_RUN_DIR`; runs `findmnt` to compare its `/` with that of PID 1, because `arch-chroot` shares `/run` with the installation medium |
| `set_parent_dir` | `state_file_type_problem`, `inspect_login_keyring` (`enable-autologin.sh`), `pam_resolve_probe_dir`, `pam_path_needs_sudo`, `inspect_login_pam_path`, `read_pam_state_file` and `legacy_pam_backup_candidate` (`lib/pam.sh`), `machine_login_is_fresh` (`lib/owner.sh`), `login_pacnew_logged` (`lib/choices.sh`), `inspect_gnome_pam_status`, `status_collect_boot` and `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` and `run_doctor` (`lib/doctor.sh`) | Writes the caller variable named in `$1` (`printf -v`): the answer of `dirname` for `$2`, without starting a program |
| `home_link_is_trusted` | `follow_home_link` and `home_link_refusal` (`lib/paths.sh`), `main` (`uninstall.sh`) | Reads `PWD`, `LIGHTXDM_TRUSTED_ROOT`; writes `HOME_LINK_REAL`, `HOME_LINK_ISSUE` |
| `is_past_lightxdm_template` | `preserve_dotfile`, `holds_template_text`, `dotfile_match_state` and `dotfile_update_needs_preservation`, `package_update_renews` (`lib/dotfiles.sh`), `configure_gnome_session_type` (`lib/pam.sh`), `shell_file_has_trigger` (`lib/status.sh`), `matches_lightxdm_template` and `cleanup_home_dotfiles` (`lib/uninstall-home.sh`), `plan_pam_cleanup` (`lib/uninstall-pam.sh`) | Reads `SCRIPT_DIR` |
| `is_lightxdm_polkit_rule` | `machine_login_is_fresh` (`lib/owner.sh`), `polkit_rule_match_status` (`uninstall.sh`, called by `shared_login_state_present` and `plan_polkit_rollback`) | Reads `LIGHTXDM_OLD_POLKIT_HASHES` to identify regular, readable, non-symlink rules (returns `0` match, `1` non-match, `2` hashing failure) |
| `check_state_file_parents` | `ensure_safe_state_dir` (`lib/pam.sh`), `check_install_pam_state_target` (`lib/login-mode.sh`), `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`) | None (calls `log`) |
| `root_controls_owner_path` | `inspect_machine_owner`, `lock_machine_owner`, `pam_probe_path` (`lib/pam.sh`) | None |
| `inspect_machine_owner` | `lock_machine_owner`, `require_machine_owner` (`lib/common.sh`), `refresh_tty1_login` (`enable-autologin.sh`), `plan_install_owner`, `ask_update_owner`, `claim_install_owner` and `set_machine_owner` (`lib/owner.sh`), `inspect_machine_owner_status` (`lib/status.sh`), `main` (`uninstall.sh`), `lib/package-update.sh` (indirect, outside a function), `lib/login-check.sh` (indirect, outside a function) | Reads `MACHINE_OWNER_FILE`; writes `MACHINE_OWNER_UID`, `OWNER_NOTE`; calls `root_controls_owner_path`, `script_cmd`; with `--uid-only` skips the account name lookup |
| `login_actor_uid` | `plan_install_owner` (`lib/owner.sh`), `inspect_machine_owner_status` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `main` (`uninstall.sh`), `change_autologin` (`enable-autologin.sh`) | Reads `EUID`, `SUDO_UID`, `SUDO_USER` |
| `lock_machine_owner` | `require_machine_owner` (`lib/common.sh`), `plan_install_owner`, `claim_install_owner` and `set_machine_owner` (`lib/owner.sh`), `main` (`uninstall.sh`), `start_locked_root` (`lib/start-locked.sh`) | Reads `MACHINE_OWNER_FILE`; writes caller-local `owner_lock_fd`; creates the missing `lock` beside that file; calls `root_controls_owner_path`, `inspect_machine_owner`, `script_cmd`, `log` |
| `machine_owner_matches` | `require_machine_owner` (`lib/common.sh`), `refresh_tty1_login` (`enable-autologin.sh`), `plan_install_owner` and `claim_install_owner` (`lib/owner.sh`), `inspect_machine_owner_status` (`lib/status.sh`), `main` (`uninstall.sh`), `start_locked_root` (`lib/start-locked.sh`) | Reads `MACHINE_OWNER_UID` |
| `require_machine_owner` | `change_autologin` (`enable-autologin.sh`) | Reads `OWNER_NOTE`; calls `inspect_machine_owner`, `machine_owner_matches`, `lock_machine_owner`, `log`. With `--before-sudo` first it takes no lock and lets a record pass that only root can read |
| `tty1_getty_ready` | `check_tty1_getty`, `diag_tty1_getty` (`lib/doctor.sh`), `run_preflight_checks` (`lib/preflight.sh`, home-only installs), `fix_inspect_systemd_state` and `fix_apply_system` (`lib/repair.sh`), `start_locked_problem` (`lib/start-locked.sh`) | Writes caller variables named in `$1` and `$2` (`printf -v`) |
| `check_tty1_getty` | `preview_install` and `install_main` (`install.sh`), `fix_apply_system` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`), `change_autologin` (`enable-autologin.sh`) | None (calls `tty1_getty_ready`, `log`) |
| `is_legacy_autologin_override` | `machine_login_is_fresh` (`lib/owner.sh`), `configure_pam` (`lib/pam.sh`), `preview_autologin_dropins` and `preview_password_getty` (`lib/login-mode.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `shared_login_state_present` (`uninstall.sh`), `show_status`, `refresh_tty1_login`, `disable_autologin` and `publish_autologin` (`enable-autologin.sh`) | None |
| `tty1_prompt_dropin_text` | `is_lightxdm_prompt_dropin` (`lib/common.sh`), `refresh_tty1_login` and `publish_autologin` (`enable-autologin.sh`) | None (prints the exact `10-lightxdm-prompt.conf` drop-in text) |
| `is_lightxdm_prompt_dropin` | `preview_autologin_dropins` and `preview_password_getty` (`lib/login-mode.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `shared_login_state_present` (`uninstall.sh`), `refresh_tty1_login`, `disable_autologin` and `publish_autologin` (`enable-autologin.sh`) | None (calls `tty1_prompt_dropin_text`; matches a readable, regular, non-symlink file byte for byte) |
| `tty1_login_dropin` | `preview_tty1_picture`, `disable_autologin` and `publish_autologin` (`enable-autologin.sh`), `preview_password_getty` (`lib/login-mode.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`) | Reads `MACHINE_OWNER_FILE`, the drop-ins of the directory in `$1` and those of `getty@.service.d` beside it |
| `preview_tty1_picture` | `preview_install` (`install.sh`, `--autologin`), `run_login_mode` and `configure_password_login` (`lib/login-mode.sh`, previews) | Reads `MACHINE_OWNER_FILE` and `TTY1_CACHE_DIR` and passes the drop-in directory from `$1` to `tty1_login_dropin` |
| `dropin_preset_user` | `preview_password_getty` (`lib/login-mode.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `disk_password_problem` (`lib/disk-password.sh`), `show_status`, `disable_autologin` and `refresh_tty1_login` (`enable-autologin.sh`) | None |
| `dropin_enables_autologin` | `configure_pam` (`lib/pam.sh`), `show_status`, `refresh_tty1_login` and `disable_autologin` (`enable-autologin.sh`) | Reads `AUTOLOGIN_EXEC_RE` (also read directly by `verify_tty1_login` and `show_status` in `enable-autologin.sh`) |
| `autologin_account_problem` | `check_autologin_account` (`lib/login-mode.sh`), `show_status` and `change_autologin` (`enable-autologin.sh`) | Writes caller variables named in `$2` and optional `$3` (`printf -v`) |
| `json_escape` | `json_str`, `json_strs` | Writes caller-local `JSON_ESCAPED` |
| `json_str` | `json_str_or_null`, `json_string_array`, `print_json_string_array` (`install.sh`), `check_keyring_unlocked` and `run_verify_session` (`lib/verify-session.sh`), `status_print_json` and `status_collect_boot` (`lib/status.sh`), `list_desktop_sessions` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `show_status` (`enable-autologin.sh`) | None (calls `json_escape`) |
| `json_strs` | `json_printf`, `append_dry_dotfile_json`, `append_dry_shell_hook_json` and `append_dry_state_file_json` (`uninstall.sh`) | Writes caller-local array `JSON_STRS` (calls `json_escape`) |
| `json_printf` | `json_printf_or_null`, `status_print_json` (`lib/status.sh`), `print_diag_checks_json` and `run_doctor` (`lib/doctor.sh`), `run_preflight_checks` (`lib/preflight.sh`), `preview_uninstall` (`lib/uninstall-preview.sh`) | None (calls `json_strs`): starts no process, which `$(json_str ...)` does for every value |
| `json_printf_or_null` | `status_print_json` (`lib/status.sh`), `run_doctor` (`lib/doctor.sh`), `run_preflight_checks` (`lib/preflight.sh`), `preview_uninstall` (`lib/uninstall-preview.sh`) | None (calls `json_printf`; an empty value prints `null`) |
| `json_str_or_null` | `check_keyring_unlocked` and `run_verify_session` (`lib/verify-session.sh`), `status_print_json` (`lib/status.sh`), `list_desktop_sessions` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `show_status` (`enable-autologin.sh`) | None (calls `json_str`) |
| `json_string_array` | `print_json_string_array`, `print_json_string_array` override (`install.sh`), `status_print_json` (`lib/status.sh`) | None (calls `json_str`) |
| `print_json_string_array` | `preview_uninstall` (`lib/uninstall-preview.sh`), `show_status` (`enable-autologin.sh`) (`install.sh` overrides it with a keyed property printer) | None (calls `json_string_array`) |
| `packaged_cmd` | `script_cmd`, `restart_with_sudo`, `install_main` (`install.sh`), `main` (`uninstall.sh`), `show_help` (`enable-autologin.sh`), `status_print_prose` (`lib/status.sh`) | Reads `SCRIPT_DIR`; prints the command in `/usr/bin` that the package installs for a script, and fails for a checkout, for which these callers print a shorter text than `script_cmd` |
| `script_cmd` | `inspect_machine_owner`, `lock_machine_owner`, `option_error` (`lib/common.sh`), `preview_pam_only`, `login_file_lacks_setting`, `warn_gnome_needs_owner`, `print_install_summary`, `note_unasked_changes`, `apply_install`, `note_login_shell_start`, `run_install_mode`, `resolve_install_desktop`, `install_main` and `take_pacnew_exit` (`install.sh`), `run_verify_session` (`lib/verify-session.sh`), `note_fresh_machine_login`, `ask_update_owner` and `set_machine_owner` (`lib/owner.sh`), `update_dotfile` (`lib/dotfiles.sh`), `unseen_zdotdir_note` (`lib/shell-hooks.sh`), `apply_gpg_setup` (`lib/gpg.sh`), `warn_old_gnome_auth_line`, `configure_pam`, `check_active_autologin_dropin`, `configure_gnome_session_type` and `skip_keyring_pam` (`lib/pam.sh`), `record_and_disable_unit` (`lib/display-managers.sh`), `saved_install_de` and `saved_install_args` (`lib/choices.sh`), `run_undo_update` (`lib/package-changes.sh`), `start_locked_problem` (`lib/start-locked.sh`), `gnome_pam_transfer_steps`, `inspect_gnome_pam_status`, `shell_hook_link_remedy`, `own_start_block_note` and `status_print_prose` (`lib/status.sh`), `run_session_log`, `doctor_check_boot`, `keyring_off_remedy`, `run_doctor` and `check_after_update` (`lib/doctor.sh`), `validate_repair_target_de`, `run_recover`, `run_resume_autostart`, `fix_inspect_home_paths` and `fix_print_plan` (`lib/repair.sh`), `list_desktop_sessions` and `init_xinitrc_template` (`lib/sessions.sh`), `check_xauthority` (`lib/checks.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `_login_mode_print_keyring_only_preview` and `run_login_mode` (`lib/login-mode.sh`), `disk_password_problem` (`lib/disk-password.sh`), `main` (`uninstall.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `inspect_login_keyring`, `show_status` and `refresh_tty1_login` (`enable-autologin.sh`) | Reads `SCRIPT_DIR`; calls `packaged_cmd`. Every printed command goes through it: `script_cmd install.sh --update` is `lightxdm-update` in the package |
| `option_error` | `refuse_options` (`install.sh`), `main` (`uninstall.sh`), `main` and `change_autologin` (`enable-autologin.sh`) | None (calls `log`, `script_cmd`); prints the error and `See <command> --help` on one line and exits `1` |
| `doc_path` | `run_verify_session` and `_verify_session_check_gpg` (`lib/verify-session.sh`), `warn_screen_lock` and `note_login_shell_start` (`install.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `light_locker_note` (`lib/checks.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `_gpg_setup_done` (`lib/gpg.sh`) | Reads `SCRIPT_DIR` |
| `check_root` | `ask_update_owner` and `claim_install_owner` (`lib/owner.sh`), `run_install_mode` and `install_main` (`install.sh`), `run_fix` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`), `run_disk_password` (`lib/disk-password.sh`), `run_undo_update` (`lib/package-changes.sh`), `run_start_locked` (`lib/start-locked.sh`) | Reads `EUID`; calls `log` |
| `can_restart_with_sudo` | `change_autologin` (`enable-autologin.sh`), `main` (`uninstall.sh`) | Reads `SUDO_USER` and the export attribute of the variables that name another target: `sudo` would drop them, so a new one belongs in its list. The test fixtures export some of them, so a row that expects the restart unsets those |
| `restart_with_sudo` | `change_autologin` (`enable-autologin.sh`), `main` (`uninstall.sh`) | Reads `SCRIPT_DIR`; calls `packaged_cmd`, `log`; replaces the run by `sudo -- <script> <arguments>`. Its callers first refuse everything that they can refuse without root |
| `pam_rules_awk` | `pam_has_keyring_rule`, `pam_auth_stack_problem`, `gnome_pam_precedes_registration` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `walk_pam_login_rules` (`lib/pam.sh`) | None |
| `pam_has_keyring_rule` | `saved_install_args` (`lib/choices.sh`), `pam_lines_to_add`, `configure_pam`, `keyring_unlock_removed` and `skip_keyring_pam` (`lib/pam.sh`), `status_collect_pam` (`lib/status.sh`), `keyring_off_remedy` and `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` (`lib/login-mode.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `warn_remaining_keyring_pam` (`lib/uninstall-pam.sh`), `inspect_login_keyring` (`enable-autologin.sh`) | None (calls `pam_rules_awk`) |
| `shell_cannot_log_in` | `autologin_account_problem` | Matches the basename `nologin`, `false` or `git-shell`. The top-level loop in `lib/package-update.sh` uses it too |
| `state_file_type_problem` | `inspect_gnome_pam_status`, `status_collect_boot` and `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` and `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `load_dm_state_records` (`lib/uninstall-display-managers.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `plan_pam_cleanup` (`lib/uninstall-pam.sh`) | Prints the path and visible type error. Callers apply their own symlink rules |
| `pam_auth_stack_problem` | `install_main` (`install.sh`), `check_login_pam_auth` and `login_pacnew_takeover_check` (`lib/pam.sh`), `doctor_check_pam` (`lib/doctor.sh`), `run_preflight_checks` (`lib/preflight.sh`), `validate_missing_login_pam_backup` (`lib/uninstall-pam.sh`), `enable_disk_password_root` and `pam_key_login_problem` (`lib/disk-password.sh`), `start_locked_root` (`lib/start-locked.sh`) | None (calls `pam_rules_awk`; excludes the keyring and disk password lines from active auth rules) |
| `pacnew_rollback_copy_state` | `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `preview_uninstall` (`lib/uninstall-preview.sh`) | Reads `LOGIN_FILE`; prints `absent`, `regular`, `symlink`, `not-regular` or `unknown-needs-root` for `${LOGIN_FILE}.lightxdm-pre-pacnew` without sudo |
| `pacnew_rollback_prev_copies` | `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `preview_uninstall` (`lib/uninstall-preview.sh`) | Reads `LOGIN_FILE`; prints each `.lightxdm-pre-pacnew-prev.*` path beside it, one per line, and returns `0` when there is none |
| `publish_login_pam_file` | `install_main` and `take_pacnew_restore` (`install.sh`), `write_keyring_pam_lines` and `configure_gnome_session_type` (`lib/pam.sh`), `restore_login_pam_backup` and `restore_login_pam` (`lib/uninstall-pam.sh`), `edit_disk_password_pam_lines` and `enable_disk_password_root` (`lib/disk-password.sh`) | Reads `LOGIN_FILE` |
| `save_edited_system_file` | `publish_tty1_login` and `save_edited_autologin_dropin` (`enable-autologin.sh`), `configure_gnome_session_type` (`lib/pam.sh`), `uninstall_login_pam` (`lib/uninstall-pam.sh`), `_save_edited_initcpio_file` (`lib/disk-initramfs.sh`) | None |
| `valid_dm_unit` | `recorded_dm_units`, `first_invalid_dm_record_unit` and `record_and_disable_unit` (`lib/display-managers.sh`), `load_dm_state_records` (`lib/uninstall-display-managers.sh`) | None |
| `tty1_login_matches_template` | `disk_password_problem` (`lib/disk-password.sh`), `refresh_tty1_login` and `publish_tty1_login` (`enable-autologin.sh`) | Reads `TTY1_LOGIN`, `MACHINE_OWNER_FILE`, `SCRIPT_DIR` and `dotfiles/template-history.sha256`; matches the current template (printing `current`) or a version in the template history, allowing both shipped values of `picture=` |

### `lib/status.sh` (installer status inspection)

- **Source point:** `install.sh`, after `print_json_string_array` (installer override kept in
  `install.sh`) and `_DIAG_CHECKS=()`.
- **Entry-script settings & constants:** `SCRIPT_DIR`, `LOGIN_FILE`, `PAM_KEYRING_STATE`,
  `GNOME_SESSION_TYPE_DEST`, `DM_STATE_FILE`, `AUTOLOGIN_DROPIN_DIR`, `PAM_GNOME_KEYRING_AUTH`,
  `PAM_GNOME_KEYRING_SESSION`, `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `SHELL_HOOK_BEGIN`,
  `SHELL_HOOK_END`, `GPG_CONF_BEGIN`, `GPG_CONF_END`; env overrides `HOME`, `ZDOTDIR`,
  `XDG_CONFIG_HOME`, `GNUPGHOME`, `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN` (plus `KERNEL_CMDLINE_FILE`
  via `kernel_autostart_skipped` in `lib/dotfiles.sh`).
- **Preview outputs & privileges:** Read-only and never runs `sudo`. `show_install_status`
  delegates prose output to `status_print_prose` and `--json` output to `status_print_json` (via
  `json_printf`/`json_printf_or_null` in `lib/common.sh`), reports any
  readable `install-pending` marker (via `read_install_pending` in `lib/choices.sh`) as an
  `Unfinished install:` line in prose and `install_choices.pending` (`null` or
  `{"de", "update", "started"}`) in JSON, probes autologin by running
  `enable-autologin.sh --status` with `OVERRIDE_DIR` and `LOGIN_FILE`, and computes
  `reproduce_args` via `status_reproduce_args` by calling `saved_install_args 1` in a subshell with
  `UPDATE_RESTORE_PAM="$pacnew_replaced"` (and `shared_login=0` for callers without owner status).
- **Package & lint:** `/usr/share/lightxdm/lib/status.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `inspect_dotfile_status` | `dotfile_status_line`, `status_print_json`, `doctor_check_dotfiles` (`lib/doctor.sh`) | Writes caller-local `DOTFILE_STATUS_STATE`, `DOTFILE_STATUS_SYMLINK_TARGET`, `DOTFILE_STATUS_PENDING_UPDATE`, `DOTFILE_STATUS_BACKUP` |
| `dotfile_status_line` | `status_print_prose`, `tests/cases/update-and-pam-only.sh` | Scopes `DOTFILE_STATUS_*` local |
| `gnome_pam_precedes_registration` | `inspect_gnome_pam_status` | None (uses `pam_rules_awk` from `lib/common.sh`) |
| `read_gnome_pam_session_type` | `inspect_gnome_pam_status` | Reads `GNOME_SESSION_TYPE_DEST` |
| `gnome_pam_transfer_steps` | `inspect_gnome_pam_status`, `status_collect_pam`, `doctor_check_pam` (`lib/doctor.sh`) | Reads the caller's `MACHINE_OWNER_STATUS_CALLER` and `MACHINE_OWNER_UID`; for a secondary user prints that GNOME's block serves the owner alone and how to transfer the ownership (`--set-owner`, then `--pam-only` with that user's own desktop and `--no-keyring`), else nothing, so the callers keep their `--pam-only` remedy; calls `script_cmd` (`lib/common.sh`) and `gnome_pam_restore_cmd` (`lib/pam.sh`) |
| `inspect_gnome_pam_status` | `status_collect_pam`, `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `_login_mode_move_gnome_block` and `configure_password_login` (`lib/login-mode.sh`) | Reads `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`; writes caller-local `GNOME_PAM_REQUIRED`, `GNOME_PAM_STATUS_ID`, `GNOME_PAM_STATUS_MSG`; calls `gnome_pam_transfer_steps` for a block of another account |
| `autologin_note_needs_root` | `status_print_json`, `doctor_check_boot` (`lib/doctor.sh`), `preview_password_getty` (`lib/login-mode.sh`), `preview_start_locked` (`lib/start-locked.sh`) | Reads `AUTOLOGIN_DROPIN_DIR` |
| `shell_file_has_trigger` | `shell_hook_file_state`, `shell_has_tty1_hook` (`lib/shell-hooks.sh`) | Reads `SCRIPT_DIR`; in `.bash_profile`, `.zprofile` and `config.fish` it accepts this version's start block, taken from the shipped file or `print_shell_snippet`, or that of v1.0.0 to v1.1.0, of v1.2.0 to v1.6.2 or of v1.7.0 and v1.7.1, each pinned by its hash, with the user's own lines around it, whatever they name; runs `bash -n`, `zsh -f -n` or `fish --no-config -n` on the text before the block (for fish on the whole file too), and without that shell it knows only this version's block |
| `shell_hook_file_state` | `inspect_shell_hook_status`, `validate_setup_shell` and `apply_shell_hook` (`lib/shell-hooks.sh`) | None |
| `inspect_shell_hook_status` | `show_install_status`, `missing_hook_option`, `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `run_recover` and `fix_inspect_launch_triggers` (`lib/repair.sh`), `note_login_shell_start` and `login_file_lacks_setting` (`install.sh`), `start_locked_problem` (`lib/start-locked.sh`) | Reads `HOME` (plus `ZDOTDIR`, `XDG_CONFIG_HOME` via path helpers); writes caller-local `SHELL_HOOK_STATUS_LOGIN_SHELL`, `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_PATH`, `SHELL_HOOK_STATUS_DISPLAY`, `SHELL_HOOK_STATUS_STATE`, `SHELL_HOOK_STATUS_TEXT`; calls `shell_has_tty1_hook` (`lib/shell-hooks.sh`) for a login file behind a link: one that starts the desktop is `custom`, any other keeps `symlink` or `refused-symlink-dir` |
| `shell_hook_link_remedy` | `own_start_block_note`, `login_file_lacks_setting` and `note_login_shell_start` (`install.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `run_recover` and `fix_inspect_launch_triggers` (`lib/repair.sh`) | Reads `SHELL_HOOK_STATUS_KIND` and `SHELL_HOOK_STATUS_PATH`; prints how a zsh or fish login file behind a link gets the start block, and fails when no link stands in the path; calls `home_target_parent_is_safe` (`lib/paths.sh`) and `script_cmd` (`lib/common.sh`) |
| `own_start_block_note` | `note_login_shell_start` (`install.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `fix_inspect_launch_triggers` (`lib/repair.sh`) | Reads `SHELL_HOOK_STATUS_STATE`, `SHELL_HOOK_STATUS_KIND` and `SHELL_HOOK_STATUS_PATH`; prints what to do about a start block of the user's own that never runs `~/.wayland-session` for a Wayland desktop, or `startx`/`xinit` for an X11 one, and fails for every other login file, also where `ZDOTDIR` sends zsh to another one; calls `shell_hook_link_remedy`, `unseen_zdotdir_note` (`lib/shell-hooks.sh`) and `script_cmd` (`lib/common.sh`); carries one `SC2088` directive |
| `managed_shell_hook_is_current` | `missing_hook_option`, `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `run_recover` and `fix_inspect_launch_triggers` (`lib/repair.sh`), `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`), `note_login_shell_start` (`install.sh`) | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` |
| `missing_hook_option` | `status_reproduce_args`, `install_main` (`install.sh`), `run_recover` (`lib/repair.sh`), `run_doctor` (`lib/doctor.sh`), `note_fresh_machine_login` and `ask_update_owner` (`lib/owner.sh`), `run_preflight_checks` (`lib/preflight.sh`) | Scopes `SHELL_HOOK_STATUS_*` local; prints ` --setup-shell <zsh\|fish>` for a login file that lacks a current start block and can take one, else nothing; calls `inspect_shell_hook_status`, `managed_shell_hook_is_current`, and `unseen_zdotdir_note` and `validate_setup_shell` (`lib/shell-hooks.sh`) |
| `inspect_gpg_setup_status` | `show_install_status`, `doctor_check_dotfiles` (`lib/doctor.sh`) | Reads `HOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`, `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN`; writes caller-local `GPG_SETUP_STATUS_*` (`PIN_OUTSIDE` and `PIN_OUTSIDE_OK` are read only by `doctor_check_dotfiles`, SC2034 standalone) |
| `session_wrapper_state` | `status_collect_tty1`, `doctor_check_environment` and `doctor_check_autostart` (`lib/doctor.sh`), `run_resume_autostart` (`lib/repair.sh`) | Reads `HOME` |
| `autostart_delay_state` | `status_collect_tty1` (maps `none` to its empty "unset"), `doctor_check_environment` (`lib/doctor.sh`) | Reads `HOME` |
| `crash_window_state` | `status_collect_tty1` (maps `none` to its empty "unset"), `doctor_check_environment` (`lib/doctor.sh`) | Reads `HOME` |
| `inspect_machine_owner_status` | `show_install_status`, `run_doctor` (`lib/doctor.sh`) | Writes the caller's `MACHINE_OWNER_STATUS_STATE` (`assigned`, `unassigned`, `unknown-needs-root`, `unsafe-directory`, `unsafe-record` or `invalid-record`; the last three from the `OWNER_NOTE` wording) and `MACHINE_OWNER_STATUS_CALLER` (`owner`, `secondary` or `unknown`) beside `MACHINE_OWNER_UID` and `OWNER_NOTE`, which names the install command when a desktop is saved but no shared state is visible; calls `inspect_machine_owner`, `machine_owner_matches` and `login_actor_uid` (`lib/common.sh`) and `note_fresh_machine_login` (`lib/owner.sh`) |
| `status_reproduce_args` | `show_install_status` | Reads `HOME`, `MACHINE_OWNER_FILE` and `show_install_status` locals (`real_user`, `MACHINE_OWNER_STATUS_CALLER`, `SHELL_HOOK_STATUS_KIND`, `SHELL_HOOK_STATUS_STATE`, `GPG_SETUP_STATUS_STATE`, `GPG_SETUP_STATUS_SSH`, `GPG_SETUP_STATUS_BACKEND`, `choices_kind`, `de`, `session_journal`, `autostart_delay`, `crash_window_setting`, `pacnew_replaced`, `autologin_out`); writes `show_install_status`'s `reproduce_text` and `reproduce_args`; sets subshell `UPDATE_RESTORE_PAM` (carries `SC2034`) and `shared_login=0` for non-owners; calls `saved_install_args` (`lib/choices.sh`); for the owner's active preset user, adds `--password-login --picture <tux\|arch>` using the picture from `tty1-login`, with `arch` as the fallback, and `--password-login` alone while `unusual_tty1_login` (`lib/login-mode.sh`) finds nothing, because a new computer would get the picture |
| `status_print_json` | `show_install_status` | Reads `HOME`, `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `DM_STATE_FILE`, `MACHINE_OWNER_FILE` and `show_install_status` locals (shell-hook, GPG, choices/pending, template, tty1, dotfiles, PAM, boot, `reproduce_args`, and the machine-owner `MACHINE_OWNER_UID`, `OWNER_NOTE`, `MACHINE_OWNER_STATUS_STATE`, `MACHINE_OWNER_STATUS_CALLER`); prints `"mode": "status"` as the first key and a last `machine_owner` object (`file`, `state`, `uid` as a number or null, `caller`, `note`); prints `pam.pre_pacnew_backup` (`path`, `state`, `kept_previous`) from `pam_rollback_state` and `pam_rollback_prev`, and `disabled_display_managers.moved_unit` from `dm_moved_unit`; scopes `DOTFILE_STATUS_*` local; calls `autologin_note_needs_root`, `inspect_dotfile_status`, and `json_printf`/`json_printf_or_null`/`json_str`/`json_str_or_null`/`json_string_array` (`lib/common.sh`) |
| `status_print_prose` | `show_install_status` | Reads `HOME`, `PAM_KEYRING_STATE`, `LOGIN_FILE`, `DM_STATE_FILE`, `DISPLAY_MANAGER_LINK` and 45 `show_install_status` locals (shell-hook, GPG, choices/pending, template, tty1, dotfiles, PAM, boot, `reproduce_text`, and `OWNER_NOTE`, `MACHINE_OWNER_UID`, `MACHINE_OWNER_STATUS_CALLER`); prints one `Reproduce with:` command when arguments are available; prints `OWNER_NOTE` on its own line right before "PAM keyring record:", followed for a secondary caller by "Shared login changes (PAM, display managers, TTY1 autologin) require the machine login owner (UID n)."; the PAM .pacnew line names `--update`, and where that refuses (no saved desktop, or an unfinished install for another one; a secondary caller's own do not count, as the owner runs it) the `--pam-only` repair that `--doctor` names, and for a secondary caller starts the bracket with "for the machine login owner (UID n): "; after the PAM .pacnew lines prints the "PAM rollback copy" line for a present or uninspectable rollback copy and one "PAM earlier rollback copy" line per earlier copy, each with its `sudo rm --` (or, for a non-regular copy, `sudo mv -T --backup=numbered`) remedy; after the display-manager lines prints "Display manager moved aside" for `dm_moved_unit` with only a `sudo rm --` remedy, never an `mv` back over display-manager.service; calls `dotfile_status_line`, `script_cmd` (`lib/common.sh`), `validate_repair_target_de` (`lib/repair.sh`, as a probe in a subshell), `keyring_off_opt`, `pam_restore_hint` and `take_pacnew_preview_opts` (`lib/pam.sh`) and `move_aside_cmd` (`lib/paths.sh`) |
| `status_collect_dotfiles` | `show_install_status` | Reads `HOME`, `SCRIPT_DIR` and `show_install_status` locals (`de`, `session_dotfile`, `session_source`); writes `show_install_status`'s `dotfile_targets` and `dotfile_sources`; calls `gpg_helper_file` and `gpg_autostart_file` (`lib/dotfiles.sh`) |
| `status_collect_template` | `show_install_status` | Reads `HOME` and `show_install_status`'s `de`; writes `show_install_status`'s `template`, `template_source`, `template_text`, `session_dotfile` and `session_source`; calls `xinitrc_template` (`lib/sessions.sh`); ends with `return 0` |
| `status_collect_boot` | `show_install_status` | Reads `DM_STATE_FILE`, `SCRIPT_DIR`, `AUTOLOGIN_DROPIN_DIR` and `LOGIN_FILE`; writes `show_install_status`'s `getty_state`, `dm_mode`, `dm_units`, `dm_unit_states`, `dm_list`, `dm_invalid_unit`, `dm_invalid_note`, `dm_invalid_json`, `dm_moved_unit` (`$DISPLAY_MANAGER_LINK.lightxdm-moved` when it is a non-empty regular file) and `autologin_out`; reads `DISPLAY_MANAGER_LINK`; calls `first_invalid_dm_record_unit` and `recorded_dm_units` (`lib/display-managers.sh`), `json_str` (`lib/common.sh`), `pam_path_needs_sudo` (`lib/pam.sh`) and `enable-autologin.sh --status` |
| `status_collect_tty1` | `show_install_status` | Reads `HOME` and `PATH_ISSUE_AT`; writes `show_install_status`'s `launcher_type`, `launcher_path`, `launcher`, `autostart_paused`, `session_journal`, `return_to_shell`, `session_wrapper`, `config_skipped_at`, `autostart_delay_file`, `autostart_delay`, `crash_window_file`, `crash_window_setting`, `crash_window`, `recent_count_30s`, `recent_count` and `kernel_skip`; calls `session_wrapper_state`, `autostart_delay_state` and `crash_window_state`, `session_command_exists` (`lib/sessions.sh`), `home_target_parent_is_safe` (`lib/paths.sh`), `crash_window_seconds`, `recent_launch_attempts_count` and `kernel_autostart_skipped` (`lib/dotfiles.sh`) |
| `status_collect_choices` | `show_install_status` | Reads `HOME` and `PATH_ISSUE_AT`; writes `show_install_status`'s `choices_file`, `de`, `no_packages`, `choices_kind`, `choices_state`, `pending_file`, `pending_present`, `pending_de`, `pending_update`, `pending_started` and `pending_started_text`; scopes `SAVED_CHOICES_*` and `INSTALL_PENDING_*` local (`SC2034`); calls `install_choices_file`, `read_install_choices`, `install_pending_file` and `read_install_pending` (`lib/choices.sh`), and `state_path_is_safe` and `check_dotfile_dir_writable` (`lib/paths.sh`) |
| `status_collect_pam` | `show_install_status` | Reads `PAM_KEYRING_STATE`, `LOGIN_FILE`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*` and `show_install_status` locals (`real_user`, `de`, and through `gnome_pam_transfer_steps` `MACHINE_OWNER_UID` and `MACHINE_OWNER_STATUS_CALLER`); writes `show_install_status`'s `pam_record_kind`, `pam_record_raw`, `pam_record_state`, `keyring_status_id`, `keyring_status`, `gnome_status_id`, `gnome_status`, `pacnew_waiting`, `pacnew_replaced`, `pam_rollback_state` and `pam_rollback_prev`; scopes `LOGIN_PATH_*` and `GNOME_PAM_*` local; calls `inspect_gnome_pam_status`, `gnome_pam_transfer_steps` (for a missing GNOME block), `pam_has_keyring_rule`, `pacnew_rollback_copy_state` and `pacnew_rollback_prev_copies` (`lib/common.sh`), `login_file_replaced_by_package` and `login_pacnew_logged` (`lib/choices.sh`), and `inspect_login_pam_path`, `keyring_off_opt`, `pam_lines_to_add`, `pam_path_needs_sudo`, `read_pam_file` and `read_pam_state_file` (`lib/pam.sh`) |
| `show_install_status` | `run_install_mode` (`install.sh`, `--status [--json]` via `mode_cmd`), `install_main` (`install.sh`, indirect via `mode_cmd`) | Reads `SCRIPT_DIR`, `HOME`; scopes `SHELL_HOOK_STATUS_*`, `GPG_SETUP_STATUS_*` local; declares the shared outputs the helpers write; calls `desktop_user` (`lib/owner.sh`), `inspect_shell_hook_status`, `inspect_gpg_setup_status`, `status_collect_choices`, `status_collect_template`, `status_collect_tty1`, `status_collect_dotfiles`, `inspect_machine_owner_status` (with `MACHINE_OWNER_UID`, `OWNER_NOTE` and `MACHINE_OWNER_STATUS_*` local), `status_collect_pam`, `status_collect_boot`, `status_reproduce_args`, `status_print_json` and `status_print_prose` |

#### `show_install_status` dynamic-scope contract

`show_install_status` calls six collectors (`status_collect_*`), `status_reproduce_args` and one of
the printers `status_print_json` and `status_print_prose`. These nine helpers read and write its
locals through dynamic scope; the function table above says what each one reads and writes.

- **Declarations:** every shared local is declared `local` in `show_install_status`, before the call
  of the function that fills it, with the value it keeps when that function does not set it. No helper
  declares a shared local `local`; a helper declares only its own scratch locals. `local LC_ALL=C` in
  `show_install_status` reaches every collector, both printers and the functions they call.
- **One file:** the helpers stay in `lib/status.sh`, before `show_install_status`, so
  `shellcheck lib/status.sh` and `shellcheck -x -a install.sh` see every declaration, write and read
  of a shared local without `SC2154` or `SC2034` directives.
- **Call order:** each step may read what an earlier one set.
  1. `inspect_shell_hook_status` (takes `real_user`) and `inspect_gpg_setup_status`.
  2. `status_collect_choices` sets `de`.
  3. `status_collect_template` reads `de`; sets `session_dotfile` and `session_source`.
  4. `status_collect_tty1`.
  5. `status_collect_dotfiles` reads `de`, `session_dotfile` and `session_source`.
  6. `inspect_machine_owner_status`.
  7. `status_collect_pam` reads `real_user`, `de`, `MACHINE_OWNER_UID` and `MACHINE_OWNER_STATUS_CALLER`.
  8. `status_collect_boot`.
  9. `status_reproduce_args` reads the shell-hook and GPG states, `real_user`, `de`, `choices_kind`,
     `session_journal`, `autostart_delay`, `crash_window_setting`, `pacnew_replaced` and
     `autologin_out` along with `MACHINE_OWNER_STATUS_CALLER` from step 6.
  10. `status_print_json` or `status_print_prose`.
- **`set -e`:** the collectors, `status_reproduce_args` and the printers are called bare, so each
  must end with status 0, and none returns early or exits. `status_collect_template` ends with an
  explicit `return 0`, because its last test, `[[ -f "$template" ]] && session_source="$template"`,
  is false for a missing template.
- **JSON dispatch:** `if [[ $json_mode -eq 1 ]]; then status_print_json; return 0; fi` stays in
  `show_install_status`.
- **`.pacnew`:** its detection stays inside `status_collect_pam`, because it reads `pam_record_kind`
  and `keyring_status_id`; `login_content` stays private to that collector.
- **Scoped callee outputs:** some locals exist only so that a callee's outputs do not become globals.
  `show_install_status` declares `GPG_SETUP_STATUS_PIN_OUTSIDE`, `GPG_SETUP_STATUS_PIN_OVERRIDDEN`,
  `GPG_SETUP_STATUS_PIN_BARE`, `GPG_SETUP_STATUS_PIN_OUTSIDE_OK` and `GPG_SETUP_STATUS_SSH_BAD` for
  `inspect_gpg_setup_status` (`SC2034`; outside that function only `--doctor` reads them).
  `status_collect_choices` scopes `SAVED_CHOICES_*` and `INSTALL_PENDING_*`, `status_collect_pam`
  scopes `LOGIN_PATH_*` and `GNOME_PAM_*`, and `status_print_json` scopes `DOTFILE_STATUS_*`.

### `lib/doctor.sh` (installer doctor reporting and check helpers)

- **Source point:** `install.sh`, after `lib/guided.sh` and immediately before `lib/repair.sh`
  (all top-level sourcing finishes before `main "$@"` invokes `run_preflight_checks`, `run_doctor`
  or `run_fix`).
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
  `LOCALE_CONF`, `KBD_MODEL_MAP`, `KBD_KEYMAPS_DIR`, `VCONSOLE_CONF`, `NVIDIA_DRM_MODESET`, `PACMAN_LOG_FILE` via
  helpers in `install.sh` and `lib/checks.sh`, and `KERNEL_CMDLINE_FILE` via `kernel_autostart_skipped` in
  `lib/dotfiles.sh`).
- **Preview outputs & privileges:** Read-only and never runs `sudo`. Emits prose check lines and a
  `Doctor: PASS|FAIL ...` summary, or a `--json` report (`mode`, `healthy`, `status`, `issues`,
  `warnings`, `de`, `summary`, `checks`). Probes autologin via `enable-autologin.sh --status`.
- **Package & lint:** `/usr/share/lightxdm/lib/doctor.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `diag_record_check` | `diag_tty1_getty`, `diag_system_locale`, `diag_kernel_modules`, `diag_nvidia_drm_modeset`, `doctor_check_environment`, `doctor_check_autostart`, `doctor_check_boot`, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_choices`, `doctor_check_session`, `doctor_check_pam`, `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` | Appends `(name, status, detail)` to `_DIAG_CHECKS` in `--json` mode; when `run_doctor`'s `DIAG_OWNER_SCOPE` is set (a secondary user, an unusable owner record, or no recorded owner for shared state or a saved desktop), first appends it to the detail and any prose override of a warn or fail row named `PAM *`, `Display managers` or `Autologin`, except `PAM rollback copy` and `PAM earlier rollback copy` (their `sudo rm`/`sudo mv` remedies are not gated by the owner check) and a `PAM GNOME session type` row that names `--set-owner` (`gnome_pam_transfer_steps`); while `run_doctor`'s `DIAG_UNFINISHED_DE` is set, turns a detail's `--fix` into a plain install when `recover_cmd` names one (`--fix` stops where `--recover` does) and fills a detail's `--de <id>` with that desktop, a plain install through `install_de_command` (`lib/choices.sh`) and with `PENDING_OPTIONS_NOTE` behind it; prints only warn and fail rows as prose while `check_after_update`'s `DIAG_PROBLEMS_ONLY` is set |
| `diag_tty1_getty` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_boot` | None (uses `tty1_getty_ready` from `lib/common.sh` and `diag_record_check`) |
| `diag_system_locale` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` | None (uses `check_system_locale` from `lib/checks.sh` and `diag_record_check`) |
| `diag_kernel_modules` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` | None (uses `check_kernel_modules` from `lib/checks.sh` and `diag_record_check`) |
| `diag_nvidia_drm_modeset` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` | None (uses `nvidia_drm_modeset_is_off` from `lib/checks.sh` and `diag_record_check`) |
| `print_diag_checks_json` | `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` | None (uses `json_printf` from `lib/common.sh`) |
| `doctor_check_environment` | `run_doctor` | Reads `HOME`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `recover_cmd`, `home_wait`, `dm_wait`, `de`, `fix_de_arg`, `expected_mode`, `active_launcher`, `wl`, `xi`); updates `run_doctor`'s `warnings` and scratch `diag_msg` (warn or info only; never touches `issues`); calls `diag_record_check`, `diag_system_locale`, `diag_kernel_modules`, `diag_nvidia_drm_modeset`, `session_wrapper_state`, `autostart_delay_state` and `crash_window_state` (`lib/status.sh`), `move_aside_cmd` and `perm_fix` (`lib/paths.sh`), and `check_console_keymap`, `is_wayland_target`, `is_x11_target`, `check_xauthority`, `light_locker_target` and `light_locker_note` (`lib/checks.sh`) |
| `session_log_source` | `doctor_check_autostart`, `run_session_log` | Reads `HOME`, `XDG_DATA_HOME`; writes caller-local `SESSION_LOG_KIND`, `SESSION_LOG_PATH` and `SESSION_LOG_USER_JOURNAL`; carries `SC2162`; calls `home_target_parent_is_safe` (`lib/paths.sh`) and `template_session_exec` (`lib/sessions.sh`) |
| `pause_marker_has_timestamp` | `tty1_started_desktop`, `run_session_log`, `doctor_check_autostart` | A regular marker or a symlink whose target exists anchors the log on the marker’s own mtime |
| `tty1_started_desktop` | `doctor_check_autostart`, `run_session_log` | Reads `HOME`; writes caller-local `de`, `active_launcher` and `expected_mode` when `~/.wayland-session` or `~/.xinitrc` can start, or when `~/.wayland-session` was switched off after the pause; calls `start_script_de` (`lib/dotfiles.sh`) |
| `run_session_log` | `run_install_mode` (`install.sh`, `--session-log`) | Reads `HOME`, `XDG_DATA_HOME`, `PATH_ISSUE_AT`; scopes `SESSION_LOG_KIND`, `SESSION_LOG_PATH` and `SESSION_LOG_USER_JOURNAL` (`SC2034`) local; calls `check_home_dir_safe` and `home_target_parent_is_safe` (`lib/paths.sh`), `saved_install_de` (`lib/choices.sh`), `xinitrc_template` (`lib/sessions.sh`), `tty1_started_desktop`, `session_log_source`, `crash_window_seconds` (`lib/dotfiles.sh`), `script_cmd` and `log` (`lib/common.sh`), `journalctl` / `tail` |
| `doctor_check_autostart` | `run_doctor` | Reads `HOME`, `XDG_DATA_HOME`, `PERM_OWNER`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `home_wait`, `de`, `saved_de`, `expected_mode`, `active_launcher`, `xi`); updates `run_doctor`'s `issues`, `warnings` and scratch `diag_msg`; scopes `SESSION_LOG_KIND`, `SESSION_LOG_PATH`, `SESSION_LOG_USER_JOURNAL`, `PAUSE_RESUME` and `PAUSE_FIRST` local; carries two `SC2088` directives; calls `tty1_started_desktop`, `session_log_source`, `diag_record_check`, `perm_fix` and `move_aside_cmd` (`lib/paths.sh`), `pause_marker_remedy` (`lib/repair.sh`), `session_wrapper_state` (`lib/status.sh`), and `crash_window_seconds`, `recent_launch_attempts_count` and `kernel_autostart_skipped` (`lib/dotfiles.sh`) |
| `doctor_check_boot` | `run_doctor` | Reads `SCRIPT_DIR`, `DM_STATE_FILE`, `DISPLAY_MANAGER_LINK`, `AUTOLOGIN_DROPIN_DIR`, `LOGIN_FILE`, `HOME`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `recover_cmd`, `home_wait`, `dm_unit_what`, `dm_unit_fix`, `dm_state_bad`, `dm_state_unreadable`, `enabled_dms`, `de`, `installed_any`, `DIAG_OWNER_SCOPE`, `DIAG_UNFINISHED_DE`, `fix_de_arg`, `pam_expected`, `keyring_configured`); updates `run_doctor`'s `issues`, `warnings` and scratch `diag_msg`; keeps `auto_state` and `auto_needs_root` local; records "Display manager moved aside" as `info` for a non-empty regular `$DISPLAY_MANAGER_LINK.lightxdm-moved`, with only a `sudo rm --` remedy (never an `mv` back over display-manager.service); carries `SC2088`; ends with explicit `return 0`; calls `diag_tty1_getty`, `diag_record_check`, `linked_unit_file` (`lib/display-managers.sh`), `autologin_note_needs_root` (`lib/status.sh`) and `script_cmd` (`lib/common.sh`) |
| `keyring_predates_password_change` | `doctor_check_pam` | Reads `HOME`, `XDG_DATA_HOME`; writes caller variables named in `$3`, `$4` and `$5` (`printf -v`) |
| `doctor_check_login_hooks` | `run_doctor` | Reads `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `PERM_OWNER`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `recover_cmd`, `home_wait`, `dm_wait`, `de`, `expected_mode`, `fix_de_arg`, `installed_any`); updates `run_doctor`'s `issues`, `warnings` and scratch `diag_msg`; scopes `SHELL_HOOK_STATUS_*` local; carries three `SC2088` directives; calls `diag_record_check`, `perm_fix` (`lib/paths.sh`), `doc_path` (`lib/common.sh`), `inspect_shell_hook_status`, `managed_shell_hook_is_current`, `own_start_block_note` and `shell_hook_link_remedy` (`lib/status.sh`), and `validate_setup_shell`, `shell_has_tty1_hook` and `unseen_zdotdir_note` (`lib/shell-hooks.sh`); runs `zsh -f -n` or `fish --no-config -n` on the login file of the user's own zsh or fish, when that shell is installed, and joins its message to the one "Shell syntax" row |
| `doctor_check_dotfiles` | `run_doctor` | Reads `HOME`, `SCRIPT_DIR`, `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `recover_cmd`, `refresh_cmd`, `home_wait`, `dm_wait`, `de`, `fix_de_arg`, `installed_any`, `template`, `active_launcher`); updates `run_doctor`'s `issues`, `warnings` and scratch `diag_msg`; scopes `DOTFILE_STATUS_*` and `GPG_SETUP_STATUS_*` local; carries five `SC2034` directives; calls `diag_record_check`, `gpg_autostart_file`, `dotfile_update_targets`, `gpg_helper_file` and `dotfile_record_file` (`lib/dotfiles.sh`), `home_target_parent_is_safe`, `check_dotfile_dir_writable`, `perm_fix` and `state_path_is_safe` (`lib/paths.sh`), `inspect_dotfile_status` and `inspect_gpg_setup_status` (`lib/status.sh`), and `symlinked_state_remedy` (`lib/choices.sh`) |
| `doctor_check_choices` | `run_doctor` | Reads `HOME`, `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `update_cmd`, `home_wait`, `dm_wait`); updates `run_doctor`'s `issues`, `warnings`, `diag_msg`, `de`, `saved_keyring`, `choices_no_keyring`, `installed_any` and `DIAG_UNFINISHED_DE`; scopes `SAVED_CHOICES_*` and `INSTALL_PENDING_*` local; carries two `SC2034` directives; calls `diag_record_check`, `install_choices_file`, `read_install_choices`, `symlinked_state_remedy`, `install_pending_file`, `read_install_pending`, `install_de_command` and `saved_install_command` (`lib/choices.sh`), and `state_path_is_safe`, `check_dotfile_dir_writable` and `perm_fix` (`lib/paths.sh`) |
| `doctor_check_session` | `run_doctor` | Reads `HOME`, `PERM_OWNER`, `PERM_ADVICE`, and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `recover_cmd`, `refresh_cmd`, `home_wait`, `dm_wait`, `de`, `installed_any`, `wl`, `xi`); updates `run_doctor`'s `issues`, `warnings`, `template`, `expected_mode`, `active_launcher` and scratch `diag_msg`; calls `diag_record_check`, `xinitrc_template`, `session_command_exists`, `x_server_exists`, `is_builtin_de_id`, `check_template_syntax`, `check_template_not_self` and `check_session_commands` (`lib/sessions.sh`), `login_program_problems` (`lib/login-programs.sh`; its first sentence makes `Session checks` a failure), `last_good_login` and `package_changes_since` (`lib/package-changes.sh`; the row names `--undo-update` when a package changed since a good login), `validate_repair_target_de` (`lib/repair.sh`; a syntax error names `recover_cmd` only when `--recover` would not stop), `dotfile_unchanged` (`lib/dotfiles.sh`), and `perm_fix` and `move_aside_cmd` (`lib/paths.sh`) |
| `keyring_off_remedy` | `doctor_check_pam` | Reads `doctor_check_pam`'s `login_content` and `lines_no_keyring`; calls `pam_lines_to_remove` (`lib/pam.sh`), `pam_has_keyring_rule` and `script_cmd` (`lib/common.sh`) |
| `doctor_check_pam` | `run_doctor` | Reads `HOME`, `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`, `LIGHTXDM_KEYRING_LINES`, `SESSION_ROOT`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `MACHINE_OWNER_STATUS_CALLER` (a `secondary` caller's own `choices_no_keyring` does not judge lines that are there, nor does the saved one in an unfinished switch judged by its new desktop: `lines_no_keyring`; for a `secondary` caller the record alone names the expected lines, healthy lines of another keyring than its own desktop uses are an `info` row, its own keyring files are checked for the keyring the lines unlock, and `saved_keyring`, `home_wait`, `fix_de_arg` and `DIAG_UNFINISHED_DE` are scoped empty), and `run_doctor` locals (`json_mode`, `LC_ALL`, `install_cmd`, `update_cmd`, `real_user`, `home_wait`, `dm_wait`, `de`, `saved_de`, `DIAG_UNFINISHED_DE`, `fix_de_arg`, `saved_keyring`, `choices_no_keyring`); updates `run_doctor`'s `issues`, `warnings`, `pam_expected`, `keyring_configured` and scratch `diag_msg`; scopes `LOGIN_PATH_*`, `GNOME_PAM_*` local; fails "PAM login" for an empty file or a missing active authentication rule, a missing include or a module that cannot load and would refuse login; warns about the GNOME Keyring auth line of an older release beside any other keyring row; last records "PAM rollback copy" (`info` for a regular copy, `fail` for a symlink or non-regular one, `warn` when it cannot be inspected) and one `warn` "PAM earlier rollback copy" row per earlier copy; calls `diag_record_check`, `keyring_predates_password_change`, `pam_rules_awk`, `pam_has_keyring_rule`, `pam_auth_stack_problem`, `pacnew_rollback_copy_state` and `pacnew_rollback_prev_copies` (`lib/common.sh`), `move_aside_cmd` (`lib/paths.sh`), `login_file_replaced_by_package` and `login_pacnew_logged` (`lib/choices.sh`), `inspect_gnome_pam_status`, `gnome_pam_transfer_steps` (`lib/status.sh`), and `inspect_login_pam_path`, `read_pam_file`, `pam_passwordless_auth_before_keyring`, `read_pam_state_file`, `pam_path_needs_sudo`, `pam_lines_to_add`, `legacy_pam_backup_candidate`, `builtin_de_keyring_backend`, `pam_restore_hint`, `gnome_pam_restore_cmd`, `take_pacnew_preview_opts` and `keyring_unlock_removed` (`lib/pam.sh`), `keyring_off_remedy` |
| `run_doctor` | `run_install_mode` (`install.sh`, `--doctor [--json]`), `run_fix` and `fix_print_plan` (`lib/repair.sh`, passes `"" "$target_de"` for repair's selected desktop), `check_after_update`, `tests/cases/diagnostics.sh`, `tests/cases/diagnostics-cases.sh` | Resets and reads `_DIAG_CHECKS`; reads `HOME`, `DM_STATE_FILE` and `MACHINE_OWNER_FILE`; declares the locals the groups share; right before `doctor_check_pam` scopes `MACHINE_OWNER_UID`, `OWNER_NOTE`, `MACHINE_OWNER_STATUS_*` and `DIAG_OWNER_SCOPE` local, calls `inspect_machine_owner_status` (`lib/status.sh`) and records `Machine login owner` (info with `DIAG_OWNER_SCOPE` set for a secondary user; warn, also with it set, when no owner is recorded and either `machine_login_is_fresh 0` (`lib/owner.sh`) finds shared state or a desktop is saved; with it set too, warn when the record needs root to inspect and fail for an unsafe directory or record or an invalid record; no row for the owner), using `saved_install_command` (`lib/choices.sh`) for a saved desktop without visible shared state; calls `login_actor_uid` (`lib/common.sh`); calls its prelude and summary helpers and `doctor_check_choices`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_boot` and `doctor_check_environment` (check names per group: the table in [`run_doctor` check groups](#run_doctor-check-groups); `doctor_check_environment` is warn-only, checking wrapper and crash-window only below a real, searchable `~/.config/lightxdm` and also warning on a present `autostart-delay` under a symlinked `~/.config` or `~/.config/lightxdm`) |
| `check_after_update` | `install_main` (`install.sh`, at the end of a live `--update`) | Scopes `DIAG_PROBLEMS_ONLY` local; calls `run_doctor`, whose status it ignores, `script_cmd` and `log` (`lib/common.sh`). `UPDATE_RUN` stays 1: no check of `run_doctor` depends on it |

#### `run_doctor` check groups

`run_doctor` runs these blocks in this order. The order follows the writers and readers in the
contract below: `doctor_check_choices` sets `de`, `saved_keyring`, `choices_no_keyring` and
`installed_any` for the later groups, `doctor_check_session` sets `template`, `expected_mode` and
`active_launcher`, and `doctor_check_pam` sets `pam_expected` and `keyring_configured` for
`doctor_check_boot`.

| Block / function | Check rows emitted |
| --- | --- |
| `run_doctor` prelude | `Home directory`; probes the display-manager wait and state (`dm_wait`, `dm_unit_what`, `dm_unit_fix`, `enabled_dms`, `dm_state_bad`, `dm_state_unreadable`) for the later groups, mainly `doctor_check_boot` |
| `doctor_check_choices` | `Install choices`, `Install state` |
| `run_doctor` target resolution | None; sets `saved_de`, `de` (`${2:-$de}`), `fix_de_arg`, `recover_cmd`, `refresh_cmd` (both follow a `DIAG_UNFINISHED_DE` other than `saved_de`: a `validate_repair_target_de` probe in `lib/repair.sh` asks whether `--recover` stops for the desktop it would take, `de` before the unfinished one, and then they name that unfinished install, and with a saved desktop the later checks judge the unfinished one: `de` and `fix_de_arg` take it, `saved_de` and `saved_keyring` become empty; `doctor_check_login_hooks`, `doctor_check_boot`, `doctor_check_environment` and `diag_record_check` follow `recover_cmd` for `--fix`) and declares `template`, `expected_mode`, `active_launcher`, `wl`, `xi` |
| `doctor_check_session` | `Session template`, `Session launcher`, `Wayland launcher shadow`, `Wayland launcher`, `X11 starter`, `Session checks`, `Session syntax`, `Session command` |
| `doctor_check_login_hooks` | `Shell syntax`, `Login shell auto-start` |
| `doctor_check_autostart` | `Auto-start pause`, `Auto-start status` |
| `doctor_check_dotfiles` | `Pending dotfile updates`, `Outdated dotfiles`, `GPG autostart directory`, `Helper dotfiles`, `Dotfile record`, `GPG agent setup` (adds `--gpg-ssh` to `--setup-gpg auto` commands when `GPG_SETUP_STATUS_SSH` is true) |
| `run_doctor` machine login owner (right before the `doctor_check_pam` call) | `Machine login owner` sets `DIAG_OWNER_SCOPE` for the shared-state rows of `doctor_check_pam` and `doctor_check_boot`. With no owner record, it recommends `--set-owner` for shared state or a full install for a saved desktop alone. With neither, it stays silent. |
| `doctor_check_pam` | `PAM keyring state`, `PAM .pacnew`, `PAM keyring`, `PAM foreign keyring`, `PAM keyring module`, `PAM password-less login`, `Default keyring`, `Keyring password`, `PAM GNOME session type`, `PAM backup`, `PAM login`, `PAM rollback copy`, `PAM earlier rollback copy` |
| `doctor_check_boot` | `getty@tty1.service` (via `diag_tty1_getty`), `Display managers`, `systemd checks`, `Display manager moved aside`, `Autologin` (fails for an unusable autologin account or preset user, or a missing, broken or non-executable preset login script, and warns if the account lookup cannot be completed), `Return to shell` |
| `doctor_check_environment` | `Session wrapper`, `Auto-start delay`, `Crash window`, `Console keymap`, `System locale`, `Kernel modules`, `NVIDIA DRM modeset`, `Xauthority`, `Screen lock note` |
| `run_doctor` summary | None; formats prose summary or `--json` output and returns `[[ $issues -eq 0 ]]` |

- **Kept in `lib/doctor.sh`:** the `doctor_check_*` functions read and write `run_doctor`'s locals
  through dynamic scope. In a second module every shared name would need a standalone `SC2154` or
  `SC2034` directive.
- **Bare calls:** `run_doctor` calls the groups bare, so no `doctor_check_*` function may return early
  or `exit`, and each must end with status 0 (`doctor_check_boot` with an explicit `return 0`). Bare
  calls then behave the same under `set -e` (direct-source tests in `tests/cases/diagnostics.sh` and
  `tests/cases/diagnostics-cases.sh`) and with `set -e` off under `|| mode_rc=$?`
  (`run_install_mode` (`install.sh`)), `|| healthy_status=$?` / `|| doctor_status=$?` (`run_fix`
  (`lib/repair.sh`)) and `|| true` (`check_after_update`).
- **Module table:** `check_module_docs` (`tests/check_repo_integrity.py`) needs a row with the exact
  production callers for every top-level `lib/*.sh` function, so a new or renamed function also
  changes the Callers cells of the helpers it calls.

#### `run_doctor` dynamic-scope contract

`run_doctor` declares all shared locals below, in its prelude and target resolution or right
before the group call that needs them.
The `doctor_check_*` functions declare their own scratch locals (including the inspector output
locals `SAVED_CHOICES_*`, `INSTALL_PENDING_*`, `SHELL_HOOK_STATUS_*`, `SESSION_LOG_*`, `PAUSE_*`,
`DOTFILE_STATUS_*`, `GPG_SETUP_STATUS_*`, `LOGIN_PATH_*`, and `GNOME_PAM_*`). Two of them also work on
local copies of these variables, so the groups after them see the original values:
`doctor_check_autostart` sets `de`, `active_launcher` and `expected_mode` to what TTY1 starts, and
`doctor_check_pam` empties `saved_keyring`, `home_wait`, `fix_de_arg` and `DIAG_UNFINISHED_DE` for a
second account.

| Local | Declared in | Writer(s) | Reader(s) |
| --- | --- | --- | --- |
| `json_mode` | `run_doctor` | `run_doctor` prelude | `run_doctor` prelude, all 8 check groups, `run_doctor` summary |
| `LC_ALL` | `run_doctor` (`LC_ALL=C`) | `run_doctor` prelude | Inherited via dynamic scope by all 8 check groups and helpers (`doctor_check_login_hooks` also prefixes `LC_ALL=C` in `doctor_check_login_hooks`) |
| `issues` | `run_doctor` | `run_doctor` prelude, `doctor_check_choices`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_boot` (all groups except warn-only `doctor_check_environment`) | Same writers (`issues=$((issues + 1))`), `run_doctor` summary |
| `warnings` | `run_doctor` | `run_doctor` prelude, all 8 check groups | All 8 check groups (`warnings=$((warnings + 1))`), `run_doctor` summary |
| `diag_msg` | `run_doctor` (scratch buffer) | `run_doctor` prelude, all 8 check groups | All 8 check groups (consumed immediately by `diag_record_check`; never passed across groups) |
| `install_cmd` | `run_doctor` | `run_doctor` prelude | `run_doctor` prelude, `run_doctor` target resolution, all 8 check groups (`doctor_check_choices`; `doctor_check_login_hooks`; `doctor_check_autostart`; `doctor_check_dotfiles`; `doctor_check_boot`) |
| `update_cmd` | `run_doctor` | `run_doctor` prelude | `doctor_check_choices`, `run_doctor` target resolution, `doctor_check_pam` |
| `recover_cmd` | `run_doctor` | `run_doctor` target resolution | `diag_record_check`, `doctor_check_environment`, `doctor_check_boot`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_dotfiles` |
| `real_user` | `run_doctor` | `run_doctor` prelude | `doctor_check_pam` |
| `home_wait` | `run_doctor` | `run_doctor` prelude | `run_doctor` prelude, `run_doctor` target resolution, all 8 check groups (`doctor_check_choices`; `doctor_check_login_hooks`; `doctor_check_autostart`; `doctor_check_dotfiles`; `doctor_check_boot`) |
| `dm_wait` | `run_doctor` | `run_doctor` prelude | `run_doctor` target resolution, `doctor_check_choices`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_environment` |
| `dm_unit_what` | `run_doctor` | `run_doctor` prelude | `run_doctor` prelude, `doctor_check_boot` |
| `dm_unit_fix` | `run_doctor` | `run_doctor` prelude | `doctor_check_boot` |
| `enabled_dms` | `run_doctor` (under `command -v systemctl`) | `run_doctor` prelude | `run_doctor` prelude, `doctor_check_boot` |
| `dm_state_unreadable` | `run_doctor` (under `command -v systemctl`) | `run_doctor` prelude | `doctor_check_boot` |
| `dm_state_bad` | `run_doctor` (under `command -v systemctl`) | `run_doctor` prelude | `doctor_check_boot` |
| `de` | `run_doctor` | `run_doctor`, `doctor_check_choices`, `run_doctor` target resolution (`${2:-$de}`) | `doctor_check_choices`, `run_doctor` target resolution, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_boot`, `doctor_check_environment`, `run_doctor` summary |
| `saved_keyring` | `run_doctor` | `run_doctor`, `doctor_check_choices` | `doctor_check_pam` |
| `choices_no_keyring` | `run_doctor` | `run_doctor`, `doctor_check_choices` | `doctor_check_pam` |
| `installed_any` | `run_doctor` | `run_doctor`, `doctor_check_choices` | `doctor_check_choices`, `doctor_check_session`, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_boot` |
| `saved_de` | `run_doctor` | `run_doctor` target resolution | `run_doctor` target resolution, `doctor_check_autostart`, `doctor_check_pam` |
| `fix_de_arg` | `run_doctor` | `run_doctor` target resolution | `run_doctor` target resolution, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_pam`, `doctor_check_boot`, `doctor_check_environment` |
| `refresh_cmd` | `run_doctor` | `run_doctor` target resolution | `doctor_check_session`, `doctor_check_dotfiles` |
| `template` | `run_doctor` | `run_doctor` target resolution, `doctor_check_session` | `doctor_check_session`, `doctor_check_dotfiles` |
| `expected_mode` | `run_doctor` | `run_doctor` target resolution, `doctor_check_session` | `doctor_check_session`, `doctor_check_autostart`, `doctor_check_environment` |
| `active_launcher` | `run_doctor` | `run_doctor` target resolution, `doctor_check_session` | `doctor_check_session`, `doctor_check_autostart`, `doctor_check_dotfiles`, `doctor_check_environment` |
| `wl` | `run_doctor` | `run_doctor` target resolution (`$HOME/.wayland-session`) | `doctor_check_session`, `doctor_check_environment` |
| `xi` | `run_doctor` | `run_doctor` target resolution (`$HOME/.xinitrc`) | `doctor_check_session`, `doctor_check_autostart`, `doctor_check_environment` |
| `pam_expected` | `run_doctor` | `doctor_check_pam` | `doctor_check_pam`, `doctor_check_boot` |
| `keyring_configured` | `run_doctor` | `doctor_check_pam` | `doctor_check_pam`, `doctor_check_boot` |
| `DIAG_OWNER_SCOPE` | `run_doctor` (beside the `Machine login owner` row, before `doctor_check_pam`) | `run_doctor` (set for a secondary user, an unusable owner record, or no recorded owner for shared state or a saved desktop) | `diag_record_check` for the `doctor_check_pam` and `doctor_check_boot` shared-state rows, `doctor_check_boot` |
| `DIAG_UNFINISHED_DE` | `run_doctor` | `doctor_check_choices` (the desktop of an unfinished install, not of an unfinished `--update`), `run_doctor` target resolution (empties it when it is `saved_de`) | `diag_record_check`, `run_doctor` target resolution, `doctor_check_pam`, `doctor_check_boot` |

- **Locals that stay out of the contract:**
  - `builtin_backend` is written at the start of the PAM block and read only inside
    `doctor_check_pam`, so it stays `local` inside `doctor_check_pam`.
  - `auto_state` and `auto_needs_root` are written in the `Autologin` block
    and read only inside `doctor_check_boot` (including
    `Return to shell`), so both stay `local` inside `doctor_check_boot` (declare them
    in `run_doctor` only if `Return to shell` is ever split out of `doctor_check_boot`).
  - Prelude scratch locals (`home_reason`, `dm_unmask`, `dm_record_blocks`, `dm_unit`,
    `dm_state_content`, `dm_state_dir`, `dm_short`), owner-block locals (`owner_path`,
    `owner_fresh_rc`) and summary scratch locals (`summary_msg`, `healthy_bool`, `doc_status`,
    `json_out`) are never read by any check group and stay private to
    `run_doctor`.

### `lib/repair.sh` (installer recovery and repair)

- **Source point:** `install.sh`, immediately after `lib/doctor.sh` and before
  `SHELL_HOOK_BEGIN`/`SHELL_HOOK_END` (and `lib/shell-hooks.sh`).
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
    and the `Clear crash-loop attempt counter:` and `Forget the starts after the last good login:` lines from its
    `clear_autostart_pause 1` call; it changes no dotfile.
  - `run_fix` preview (`$2 == 1`) never prompts for `sudo`: it prints `Nothing to fix ...` or
    `Fix plan for de=... (dry run; no files changed):` covering Xauthority, `run_recover ... 1` /
    `copy_gpg_dotfiles 1` / `clear_autostart_pause 1` / `apply_shell_hook ... 1`, `PAM probe:` or
    `configure_pam ... 1` / `configure_gnome_session_type ... 1 1`, `Systemd:`,
    `disable_display_managers 1` / `record_and_disable_unit ... 1` and `Display-manager state:`.
  - Live `run_fix` (`$2 == 0`) refuses root in `run_install_mode`, checks ownership via
    `plan_install_owner 0 0` (non-owners skip shared PAM/systemd/DM checks and writes), calls
    `check_root` and `authenticate_sudo "$non_interactive" "$real_user"` only when `need_sudo=1`
    (shared PAM/DM/getty work or probes, or `xauth_chown=1`), re-probes unreadable PAM/DM state
    with `sudo`, applies repairs, and finishes with `run_doctor "" "$target_de"` (`lib/doctor.sh`,
    also called on the live no-op path).
- **Package & lint:** `/usr/share/lightxdm/lib/repair.sh`; listed in `lint.sh` `scripts=()`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `validate_repair_target_de` | `run_recover`, `run_resume_autostart`, `run_fix`, `run_doctor` and `doctor_check_session` (`lib/doctor.sh`, as a probe in a subshell), `status_print_prose` (`lib/status.sh`, likewise) | Reads `HOME`; scopes `INSTALL_PENDING_*` local (`SC2034` standalone) when no `--de` is passed and calls `read_install_pending`, `install_de_command` (`lib/choices.sh`) to log a note on a differing unfinished install, worded for the caller's flag; writes caller-local `REPAIR_TARGET_DE`, `REPAIR_TEMPLATE` |
| `pause_marker_remedy` | `check_pause_marker_removable`, `doctor_check_autostart` (`lib/doctor.sh`), `print_install_summary` (`install.sh`) | Reads `HOME`, `PERM_FIX` (leaves `PERM_OWNER` via `perm_fix`); writes caller-local `PAUSE_RESUME`, `PAUSE_FIRST` (`PAUSE_FIRST` read outside `lib/repair.sh`, SC2034 standalone) |
| `check_pause_marker_removable` | `run_recover`, `run_resume_autostart`, `fix_inspect_home_dotfiles` | Reads `HOME`; scopes `PAUSE_RESUME`, `PAUSE_FIRST` local |
| `clear_autostart_pause` | `run_recover`, `run_resume_autostart`, `fix_apply_home`, `fix_print_plan` | Reads `HOME`; removes the pause marker (unlinking a marker symlink), unless it lies in a symlinked config directory, and calls `clear_launch_attempt_counters`; rewrites no dotfile |
| `clear_launch_attempt_counters` | `clear_autostart_pause` | Also removes the starts after the last good login from `logins`. Uses `user_state_file`, `runtime_attempts_file` (`lib/dotfiles.sh`), `install_choices_readable` (`lib/choices.sh`) and `state_path_is_safe` (`lib/paths.sh`), reading `HOME`, `XDG_STATE_HOME`, `XDG_RUNTIME_DIR` |
| `run_recover` | `run_install_mode` (`install.sh`, `--recover`), `fix_apply_home`, `fix_print_plan`, `tests/cases/diagnostics.sh` | Reads `HOME`, `PATH_ISSUE_AT`; scopes `UPDATE_RUN=0` (for `copy_dotfile`), `REPAIR_*`, `SHELL_HOOK_STATUS_*` local; stops on a state directory it cannot write before it copies a dotfile |
| `active_launcher_fails` | `run_resume_autostart`, `fix_inspect_launch_triggers`, `start_locked_problem` (`lib/start-locked.sh`) | Reads `HOME`; calls `check_template_syntax`, `check_session_commands` (`lib/sessions.sh`) |
| `run_resume_autostart` | `run_install_mode` (`install.sh`, `--resume-autostart`) | Reads `HOME`, `XDG_STATE_HOME`, `XDG_RUNTIME_DIR`; scopes `REPAIR_TARGET_DE`, `REPAIR_TEMPLATE` local. Calls `move_aside_cmd` (`lib/paths.sh`) and never runs `sudo` |
| `inspect_fix_pam_state` | `run_fix` (`$1=1` read-only probe, `$1=0` `sudo` re-probe) | Reads `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`, `PAM_GNOME_KEYRING_*`, `PAM_KWALLET_*`; scopes `LOGIN_PATH_*`, `GNOME_PAM_*` local; writes caller-local `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `FIX_NEED_PAM_PROBE`; plans no keyring lines while `keyring_off_opt` (`lib/pam.sh`) prints the option |
| `fix_collect_extra_dm_units` | `fix_inspect_systemd_state`, `run_fix` | Reads `run_fix`'s `enabled_dms`; appends to its `extra_dm_units`; calls `recorded_dm_units` (`lib/display-managers.sh`) |
| `fix_report_xauthority_advice` | `fix_apply_xauthority`, `fix_print_plan`, `run_fix` | Reads `run_fix`'s `xauth_has_unrepairable`; calls `check_xauthority` (`lib/checks.sh`); always returns 0 |
| `fix_inspect_xauthority` | `run_fix` | Reads `EUID` and `run_fix`'s `expected_mode`, `real_user`; writes its `xauth_*`, `need_xauth_fix` and `XAUTH_*`; calls `resolve_xauthority_file`, `inspect_xauthority_locks`, `xauthority_file_is_owned`, `xauthority_permissions_ok` and `xauthority_can_chown` (`lib/checks.sh`) |
| `fix_inspect_home_paths` | `run_fix` | Reads `HOME`, `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_ADVICE`, `PERM_FIX`; writes `run_fix`'s `gpg_entry`; calls `gpg_autostart_file`, `dotfile_record_file` (`lib/dotfiles.sh`), `perm_fix`, `home_target_parent_is_safe`, `state_path_is_safe`, `check_dotfile_dir_writable` (`lib/paths.sh`), `symlinked_state_remedy` (`lib/choices.sh`) and `script_cmd` (`lib/common.sh`) |
| `fix_inspect_launch_triggers` | `run_fix` | Reads `HOME` and `run_fix`'s `target_de`, `expected_mode`, `preview`; writes its `need_home_recover`, `need_wayland_chmod`, `need_shell_hook`; scopes `SHELL_HOOK_STATUS_*` local; calls `active_launcher_fails` (`lib/repair.sh`), `inspect_shell_hook_status`, `managed_shell_hook_is_current`, `own_start_block_note`, `shell_hook_link_remedy` (`lib/status.sh`), `shell_has_tty1_hook` and `validate_setup_shell` (`lib/shell-hooks.sh`) |
| `fix_inspect_home_dotfiles` | `run_fix` | Reads `HOME`, `PERM_OWNER`, `PERM_FIX` and `run_fix`'s `target_de`, `expected_mode`, `gpg_entry`, `need_home_recover`; writes its `need_home_recover`, `missing_gpg`, `need_clear_attempts`; calls `gpg_helper_file`, `recent_launch_attempts_count` (`lib/dotfiles.sh`), `check_dotfile_copyable`, `perm_fix` (`lib/paths.sh`) and `check_pause_marker_removable` (`lib/repair.sh`) |
| `fix_inspect_systemd_state` | `run_fix` | Reads `DM_STATE_FILE`; writes `run_fix`'s `need_getty_unmask`, `need_getty_enable`, `need_disable_dms`, `need_dm_state_probe`, `enabled_dms`, `extra_dm_units`; calls `tty1_getty_ready` (`lib/common.sh`), `detect_enabled_dms`, `check_dm_record_units`, `check_display_manager_losses` (`lib/display-managers.sh`), `_login_mode_check_state_target` (`lib/login-mode.sh`), `pam_path_needs_sudo` (`lib/pam.sh`) and `fix_collect_extra_dm_units` (`lib/repair.sh`) |
| `fix_apply_home` | `run_fix` | Reads `run_fix`'s `target_de`, `need_home_recover`, `need_shell_hook`, `missing_gpg`, `need_clear_attempts`; calls `run_recover`, `clear_autostart_pause` (`lib/repair.sh`), `copy_gpg_dotfiles` (`lib/dotfiles.sh`), `apply_shell_hook` (`lib/shell-hooks.sh`) and `log` (`lib/common.sh`); never runs `sudo` |
| `fix_apply_xauthority` | `run_fix` | Reads `run_fix`'s `real_user`, `need_xauth_fix`, `xauth_*` and `XAUTH_LOCK_STAMPS`; `clear_xauthority_locks` rewrites its `XAUTH_*`; calls `clear_xauthority_locks`, `xauthority_can_chown`, `xauthority_file_is_owned`, `xauthority_permissions_ok` (`lib/checks.sh`) and `fix_report_xauthority_advice` (`lib/repair.sh`); returns the lock cleanup's status unless it is 0 or 2, and 1 when removing the broken link, `sudo chown` or `chmod` fails |
| `fix_apply_system` | `run_fix` | Reads `run_fix`'s `target_de`, `real_user`, `FIX_NEED_PAM_KEYRING`, `FIX_PAM_BACKEND`, `FIX_NEED_GNOME_PAM`, `need_getty_unmask`, `need_getty_enable`, `need_disable_dms`, `enabled_dms`, `extra_dm_units`; writes its `need_getty_enable`; calls `configure_pam`, `configure_gnome_session_type` (`lib/pam.sh`), `tty1_getty_ready`, `check_tty1_getty` (`lib/common.sh`), `disable_display_managers` and `record_and_disable_unit` (`lib/display-managers.sh`); returns 1 when either PAM edit, the getty unmask or enable, the `check_tty1_getty` recheck or a display-manager disable fails, and when the unmasked getty is neither ready nor `disabled` |
| `fix_has_repairs` | `run_fix`, `fix_print_plan` | True when the plan contains pending work, including a privileged probe |
| `fix_print_plan` | `run_fix` | Reads `LOGIN_FILE`, `DM_STATE_FILE` and the relevant `run_fix` locals (listed in the contract below); prints the plan, never runs `sudo`; calls `fix_report_xauthority_advice`, `run_recover`, `clear_autostart_pause` (`lib/repair.sh`), `copy_gpg_dotfiles` (`lib/dotfiles.sh`), `apply_shell_hook` (`lib/shell-hooks.sh`), `configure_pam`, `configure_gnome_session_type` (`lib/pam.sh`), `disable_display_managers` and `record_and_disable_unit` (`lib/display-managers.sh`); returns 1 when the preview of the home recovery, the GPG dotfiles, the shell hook, either PAM edit, the enabled display managers or a recorded unit fails, and otherwise returns the doctor status for an empty plan or 0 for a printed plan |
| `run_fix` | `run_install_mode` (`install.sh`, `--fix`) | Reads `DM_STATE_FILE`, `DESKTOP_USER`, `OWNER_NOTE`, and `main`'s `shared_login` (plus `plan_install_owner` locals); scopes `REPAIR_*`, `UPDATE_RUN=0`, `display_manager_disabled=0`, `FIX_*`, `XAUTH_*` local; calls `fix_collect_extra_dm_units`, `fix_report_xauthority_advice`, `fix_inspect_xauthority`, `fix_inspect_home_paths`, `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles`, `fix_inspect_systemd_state`, `fix_apply_home`, `fix_apply_xauthority`, `fix_apply_system`, `fix_print_plan`, `inspect_fix_pam_state`, and `install_choices_file` and `check_install_choices_path` (`lib/choices.sh`) |

#### `run_fix` phases

`run_fix` runs these steps in this order:

1. Prelude: `plan_install_owner`, `validate_repair_target_de` and, for the machine login owner,
   `check_display_manager_unit_file`.
2. `fix_inspect_launch_triggers`, `fix_inspect_home_paths`, `check_install_choices_path` (after the home paths, which name
   a fault of the state folder itself), `fix_inspect_home_dotfiles`.
3. Owner only: the PAM probe `inspect_fix_pam_state 1`, then `fix_inspect_systemd_state`.
4. `fix_inspect_xauthority`, then the `need_sudo` calculation.
5. Preview: `fix_print_plan` returns the plan status, or the read-only doctor status when there is no repair or advice to list.
6. With no live repairs: `fix_report_xauthority_advice log`, then return the status of `run_doctor`.
7. With `need_sudo=1`: `check_root`, `authenticate_sudo`, and the `sudo` re-probes of unreadable PAM
   state (`inspect_fix_pam_state 0`) and of `DM_STATE_FILE`.
8. `fix_apply_xauthority`, `fix_apply_home`, `fix_apply_system`.
9. Final `run_doctor`, whose status `run_fix` returns.

- **Kept in `lib/repair.sh`:** the `fix_*` functions share `run_fix`'s locals through dynamic scope,
  for the same reason as the [`run_doctor` check groups](#run_doctor-check-groups).
- **`phase || return $?`:** call every phase this way. `run_install_mode` (`install.sh`) runs
  `run_fix "$de" "$dry_run" "$non_interactive" || mode_rc=$?`, which turns `set -e` off for `run_fix`
  and everything it calls, so a bare phase that fails would fall through into `sudo` or live repairs.
  The form also passes on the lock status of `fix_apply_xauthority`, and it keeps `set -e` off inside
  the phases when a direct-source test calls `run_fix` bare (`run_fix_unowned_cmd`
  (`tests/cases/home-files.sh`)).
- **Guards that stay in `run_fix`:**
  `if [[ $preview -eq 1 ]]; then fix_print_plan || return $?; return 0; fi` and
  `if [[ $shared_login -eq 1 ]]; then fix_inspect_systemd_state || return $?; fi`. `run_fix`'s prelude
  holds the `SC2154` directive for `shared_login`. A reference above it, such as this guard inside
  `fix_inspect_systemd_state`, makes standalone `shellcheck lib/repair.sh` report a new `SC2154`. The
  `SC2034` directive for `UPDATE_RUN` and `display_manager_disabled` stays in the prelude too.
- **Final status:** a phase or helper that finds no failure must end with status 0.
  `fix_report_xauthority_advice` needs its explicit `return 0`: its last test
  `[[ -n "$xauth_advice" ]] && ...` fails when the advice is empty, and it is the last statement of
  `fix_apply_xauthority`, so `run_fix` would stop after the Xauthority phase. The
  `xauth-advice-empty` row in `tests/cases/home-files.sh` pins this. `fix_print_plan` also ends with
  `return 0`.
- **Helper arguments:** `fix_collect_extra_dm_units` takes the content of `DM_STATE_FILE` in `$1`, and
  each caller reads the file itself: `fix_inspect_systemd_state` with `-f && -r`, `cat` and
  `check_dm_record_units`, the re-probe in `run_fix` with `sudo test -f` and `sudo cat || return 1`.
  `fix_report_xauthority_advice` takes `print` or `log` in `$1` (default `log`).

#### `run_fix` dynamic-scope contract

`run_fix` declares all shared locals below, in its prelude or right before the step that first writes
them. None of the `fix_*` functions declares any of these variables `local`; each declares only its
own scratch locals. `run_fix` also reads `main`'s `shared_login` (prelude, PAM probe and the systemd
guard) and passes `main`'s `plan_install_owner` locals (`install_uid`, `claim_owner`,
`claim_pending`, `owner_lock_fd`, `sudo_ready`) on through dynamic scope.

- `UPDATE_RUN=0` and `display_manager_disabled=0` are declared for helpers that read or write them
  without declaring them: `plan_install_owner` and `check_display_manager_unit_file` in the prelude,
  and `copy_gpg_dotfiles` / `copy_dotfile`, `configure_pam`, `configure_gnome_session_type`,
  `disable_display_managers` and `record_and_disable_unit` in the phases.
- All four `XAUTH_*` variables stay declared in `run_fix`, because `clear_xauthority_locks` (called in
  `fix_apply_xauthority`) writes them through `inspect_xauthority_locks` without declaring them.
- Besides the locals that name it as a reader, `fix_print_plan` reads `LOGIN_FILE` and
  `DM_STATE_FILE`, and it inherits `LC_ALL`, `UPDATE_RUN` and `display_manager_disabled`.

| Local | Declared in | Writer(s) | Reader(s) |
| --- | --- | --- | --- |
| `LC_ALL` | `run_fix` (`LC_ALL=C`) | `run_fix` prelude | Inherited via dynamic scope by all helpers, phases and subcommands (`fix_inspect_home_dotfiles` also prefixes `LC_ALL=C`) |
| `target_de` | `run_fix` | `run_fix` prelude | `run_fix` prelude, `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles`, PAM probe, `fix_print_plan`, no-op, sudo re-probe, `fix_apply_home`, `fix_apply_system`, final `run_doctor` |
| `preview` | `run_fix` | `run_fix` prelude | `run_fix` prelude, `fix_inspect_launch_triggers`, `run_fix` preview wrapper |
| `UPDATE_RUN` | `run_fix` (`UPDATE_RUN=0`; `SC2034`) | `run_fix` prelude | Read via dynamic scope by `plan_install_owner` and `check_display_manager_unit_file` (`run_fix` prelude) and by `copy_gpg_dotfiles` / `copy_dotfile`, `configure_pam`, `configure_gnome_session_type`, `disable_display_managers` and `record_and_disable_unit` (`fix_print_plan`, `fix_apply_home`, `fix_apply_system`) |
| `display_manager_disabled` | `run_fix` (`=0`; `SC2034`) | `run_fix` prelude, `disable_display_managers` (`fix_print_plan`, `fix_apply_system`) | Scoped for `disable_display_managers` (`lib/display-managers.sh`) |
| `real_user` | `run_fix` | `run_fix` prelude | PAM probe, `fix_inspect_xauthority`, `fix_print_plan`, sudo re-probe, `fix_apply_xauthority`, `fix_apply_system` |
| `expected_mode` | `run_fix` | `run_fix` prelude | `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles`, `fix_inspect_xauthority` |
| `need_wayland_chmod` | `run_fix` | `fix_inspect_launch_triggers` | `fix_print_plan`, no-op, `fix_apply_home` |
| `need_home_recover` | `run_fix` | `fix_inspect_launch_triggers`, `fix_inspect_home_dotfiles` | `fix_inspect_home_dotfiles`, `fix_print_plan`, no-op, `fix_apply_home` |
| `need_shell_hook` | `run_fix` | `fix_inspect_launch_triggers` | `fix_inspect_launch_triggers`, `fix_print_plan`, no-op, `fix_apply_home` |
| `gpg_entry` | `run_fix` | `fix_inspect_home_paths` | `fix_inspect_home_paths`, `fix_inspect_home_dotfiles` |
| `missing_gpg` (array) | `run_fix` | `fix_inspect_home_dotfiles` | `fix_print_plan`, no-op, `fix_apply_home` |
| `need_clear_attempts` | `run_fix` | `fix_inspect_home_dotfiles` | `fix_print_plan`, no-op, `fix_apply_home` |
| `FIX_NEED_PAM_KEYRING` | `run_fix` | PAM probe (`inspect_fix_pam_state 1`), sudo re-probe (`inspect_fix_pam_state 0`) | `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `FIX_PAM_BACKEND` | `run_fix` | PAM probe (`inspect_fix_pam_state 1`), sudo re-probe (`inspect_fix_pam_state 0`) | `fix_print_plan`, `fix_apply_system` |
| `FIX_NEED_GNOME_PAM` | `run_fix` | PAM probe (`inspect_fix_pam_state 1`), sudo re-probe (`inspect_fix_pam_state 0`) | `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `FIX_NEED_PAM_PROBE` | `run_fix` | PAM probe (`inspect_fix_pam_state 1`), sudo re-probe (`inspect_fix_pam_state 0`) | `need_sudo`, `fix_print_plan`, sudo re-probe |
| `need_getty_unmask` | `run_fix` | `fix_inspect_systemd_state` | `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `need_getty_enable` | `run_fix` | `fix_inspect_systemd_state`, `fix_apply_system` | `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `need_disable_dms` | `run_fix` | `fix_inspect_systemd_state`, sudo re-probe | `fix_inspect_systemd_state`, `need_sudo`, `fix_print_plan`, `fix_apply_system` |
| `need_dm_state_probe` | `run_fix` | `fix_inspect_systemd_state` | `need_sudo`, `fix_print_plan`, sudo re-probe |
| `enabled_dms` (array) | `run_fix` | `fix_inspect_systemd_state` | `fix_inspect_systemd_state`, `fix_collect_extra_dm_units`, `fix_print_plan`, `fix_apply_system` |
| `extra_dm_units` (array) | `run_fix` | `fix_inspect_systemd_state`, `fix_collect_extra_dm_units` | `fix_inspect_systemd_state`, `fix_print_plan`, sudo re-probe, `fix_apply_system` |
| `xauth_file` | `run_fix` | `fix_inspect_xauthority` | `fix_inspect_xauthority`, `fix_print_plan`, `fix_apply_xauthority` |
| `xauth_rm_broken` | `run_fix` | `fix_inspect_xauthority` | `fix_inspect_xauthority`, `fix_print_plan`, `fix_apply_xauthority` |
| `xauth_chmod` | `run_fix` | `fix_inspect_xauthority` | `fix_inspect_xauthority`, `fix_print_plan`, `fix_apply_xauthority` |
| `xauth_chown` | `run_fix` | `fix_inspect_xauthority` | `fix_inspect_xauthority`, `need_sudo`, `fix_print_plan`, `fix_apply_xauthority` |
| `xauth_has_unrepairable` | `run_fix` | `fix_inspect_xauthority` | `fix_print_plan`, `fix_report_xauthority_advice` |
| `need_xauth_fix` | `run_fix` | `fix_inspect_xauthority` | `fix_print_plan`, no-op, `fix_apply_xauthority` |
| `XAUTH_LOCK_STAMPS` (array) | `run_fix` | `fix_inspect_xauthority` (`inspect_xauthority_locks`), `fix_apply_xauthority` (`clear_xauthority_locks`) | `fix_apply_xauthority` |
| `XAUTH_LOCK_ADVICE` | `run_fix` | `fix_inspect_xauthority` (`inspect_xauthority_locks`), `fix_apply_xauthority` (`clear_xauthority_locks`) | `fix_inspect_xauthority` (stays declared in `run_fix` so `clear_xauthority_locks` never leaks a global) |
| `XAUTH_LOCK_BUSY` | `run_fix` | `fix_inspect_xauthority` (`inspect_xauthority_locks`), `fix_apply_xauthority` (`clear_xauthority_locks`) | `fix_inspect_xauthority` (stays declared in `run_fix` so `clear_xauthority_locks` never leaks a global) |
| `XAUTH_STALE_LOCKS` (array) | `run_fix` | `fix_inspect_xauthority` (`inspect_xauthority_locks`), `fix_apply_xauthority` (`clear_xauthority_locks`) | `fix_inspect_xauthority`, `fix_print_plan` |
| `need_sudo` | `run_fix` | `run_fix` `need_sudo` | `fix_print_plan`, no-op, sudo re-probe |

### `lib/uninstall-home.sh` (uninstall target-home cleanup)

- **Source point:** `uninstall.sh`, after `lib/common.sh`, `lib/disk-initramfs.sh`, `lib/disk-password.sh`, entry-script settings (`SCRIPT_DIR`,
  `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` above the source line, `DRY_*` preview globals),
  the preview collectors (`dry_action`, `dry_warn_err`, `dry_warn_out`, `dry_note`,
  `append_dry_dotfile_json`, `append_dry_shell_hook_json`, `append_dry_state_file_json`),
  and `path_needs_sudo`, and before the `lib/uninstall-pam.sh`,
  `lib/uninstall-display-managers.sh` and `lib/uninstall-preview.sh` source lines,
  `shared_login_state_present` and `main`.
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
- **Start block left behind:** `cleanup_shell_hooks` returns 1 for every login file it leaves alone
  although the block's markers are in it (a linked file, a file below a linked folder, damaged
  markers) or cannot be ruled out (unreadable), recorded or not, so the owner record stays for a
  second run. It reads through a link but never writes through one. A link to another login file of
  its list does not count: that file's own turn removes the block or fails. A recorded link that
  leads to no block leaves the record, so the second run can finish.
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
| `matches_lightxdm_template` | `cleanup_home_dotfiles`, `tests/cases/install-options.sh`, `tests/cases/state-and-owner.sh` | Reads `TARGET_HOME`, `SCRIPT_DIR`; the recorded hash alone does not count for `~/.xinitrc` and `~/.wayland-session` |
| `is_safe_rel_hook_path` | `cleanup_shell_hooks`, `cleanup_home_dotfiles` | None |
| `resolve_home_subpath` | `resolve_uninstall_state_dir`, `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `tests/cases/rollback-guards.sh` | None; rejects empty, relative, multiline (embedded newline before `IFS=/ read`), `..`, and out-of-home paths quietly without resolving symlinks |
| `resolve_uninstall_state_dir` | `recorded_dotfile_sum`, `cleanup_home_dotfiles`, `cleanup_home_state_dir`, `preview_keep_home_state` (`lib/uninstall-preview.sh`), `root_finds_this_home` (`uninstall.sh`) | Reads `XDG_STATE_HOME`; writes caller-local `state_dir`, `saved_state_home` |
| `dry_caller_is_unprivileged` | `cleanup_shell_hooks`, `cleanup_home_dotfiles`, `cleanup_home_state_dir` | Reads `DRY_CALLER_IS_ROOT`, `EUID` |
| `cleanup_shell_hooks` (with nested `_add_shell_hook_rel`) | `cleanup_home_dotfiles` | Reads `TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); writes caller-local `hook_record_status` and `DRY_NEEDS_ROOT`; calls `dry_action`, `dry_warn_err`, `append_dry_shell_hook_json`, `append_dry_state_file_json` |
| `cleanup_home_dotfiles` (with nested `_dotfile_compare_failed`, `_dotfile_needs_root`, `_dotfile_backup_compare_failed`) | `preview_home_dotfiles` (`1 --with-state`), `uninstall_home` (`0 --with-state`), `tests/cases/uninstall.sh`, `tests/cases/install-options.sh`, `tests/cases/options-rollback.sh`, `tests/cases/rollback-guards.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/home-files.sh` | Reads `TARGET_HOME`, `XDG_CONFIG_HOME`, `DRY_LAST_EDITED_DEST` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); writes `DRY_NEEDS_ROOT`, `DRY_LAST_EDITED_DEST`; scopes `state_dir`, `saved_state_home`, `hook_record_status` local; calls `dry_action`, `dry_warn_err`, `append_dry_dotfile_json`, `append_dry_state_file_json` |
| `cleanup_home_state_dir` | `cleanup_home_dotfiles` (`--with-state`), `tests/cases/options-rollback.sh`, `tests/cases/state-and-owner.sh` | Reads `TARGET_HOME` (plus `DRY_CALLER_IS_ROOT`, `EUID` via `dry_caller_is_unprivileged`); scopes `saved_state_home` local; writes `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_NEEDS_ROOT` (`SC2034` standalone); calls `dry_action`, `dry_warn_err`, `append_dry_state_file_json` |
| `write_dry_home_state` | `preview_home_dotfiles` (inside child shell), `tests/cases/rollback-guards.sh` | Reads `DRY_NEEDS_ROOT`, `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_ACTIONS`, `DRY_WARNINGS`, `DRY_NOTES`, `DRY_DOTFILE_JSON`, `DRY_SHELL_HOOK_JSON`, `DRY_STATE_FILE_JSON` (carries `SC2317,SC2329` standalone) |
| `read_dry_home_state` | `preview_home_dotfiles`, `tests/cases/rollback-guards.sh` | Writes caller-local `dry_home_state_complete` and `DRY_NEEDS_ROOT`, `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`, `DRY_STATE_DIR_REMOVE`, `DRY_ACTIONS`, `DRY_WARNINGS`, `DRY_NOTES`, `DRY_DOTFILE_JSON`, `DRY_SHELL_HOOK_JSON`, `DRY_STATE_FILE_JSON` |
| `run_in_target_home` | `uninstall_home`, `preview_home_dotfiles` | Reads caller-local `target_uid`, `target_gid` (`SC2154` standalone), `EUID`, `SCRIPT_DIR`, `PATH`, `TARGET_HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME` |
| `uninstall_home` | `main` (`uninstall.sh`, non-owner and owner live paths), `tests/cases/install-options.sh`, `tests/cases/state-and-owner.sh` | Delegates to `run_in_target_home` (carries `SC2016`) |
| `preview_home_dotfiles` | `preview_uninstall` (`lib/uninstall-preview.sh`) | Reads `EUID`, `DRY_RUN_JSON`, caller-local `target_uid` (`SC2154` standalone); scopes `dry_home_state_complete` local; calls `cleanup_home_dotfiles`, `run_in_target_home`, `write_dry_home_state` (in child), `read_dry_home_state`, `dry_warn_err` (carries `SC2016`) |

### `lib/shell-hooks.sh` (non-bash TTY1 shell hooks and records)

- **Source point:** `install.sh`, right after `lib/repair.sh`, `SHELL_HOOK_BEGIN`/`SHELL_HOOK_END`
  (kept in `install.sh`), and the shared path/fenced-block helpers (`_check_home_relpath_safe`,
  `_check_fenced_block_markers`, `_write_managed_fenced_block`, kept in `install.sh` because
  `lib/gpg.sh` and `lib/status.sh` call them), and before `GPG_CONF_BEGIN`/`GPG_CONF_END` and
  `lib/gpg.sh`. `_normalize_abs_dir_path` and `_resolve_env_shell_hook_relpath` stay in `install.sh`
  because `gpg_autostart_file` and `_gpg_conf_relpath` share them. All top-level sourcing finishes
  before `main "$@"` runs.
- **Entry-script settings & constants:** `SCRIPT_DIR`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`; env
  overrides `HOME`, `ZDOTDIR`, `ZSHENV_FILE`, `XDG_CONFIG_HOME` (plus `XDG_STATE_HOME` via
  `user_state_file` in `lib/dotfiles.sh`).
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
| `unseen_zdotdir_note` | `apply_shell_hook`, `note_login_shell_start` (`install.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `show_install_status`, `own_start_block_note` and `missing_hook_option` (`lib/status.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_recover` (`lib/repair.sh`), `run_guided_wizard` (`lib/guided.sh`), `start_locked_problem` (`lib/start-locked.sh`) | Reads `HOME`, `ZDOTDIR`, `ZSHENV_FILE` |
| `shell_hook_record_file` | `record_shell_hook`, `record_shell_hook_or_warn`, `shell_hook_record_files`, `_read_shell_hook_record` | None (via `user_state_file` in `lib/dotfiles.sh`, reading `XDG_STATE_HOME`, `HOME`) |
| `shell_hook_record_files` | `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` | Reads `HOME`; writes the caller's array named in `$1` (nameref `_files`): the selected state folder's record and, when it is another file, the default folder's |
| `_read_shell_hook_record` | `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` | Reads `PATH_ISSUE_AT`; passes each path to the caller's nested function named in `$2`; calls `state_path_is_safe`, `check_dotfile_dir_writable` (`lib/paths.sh`), `symlinked_state_remedy` (`lib/choices.sh`), `log` (`lib/common.sh`) |
| `record_shell_hook` | `record_shell_hook_or_warn`, `tests/cases/state-and-owner.sh` | None (uses `state_path_is_safe` in `lib/paths.sh`, `remember_state_home`, `read_record_lines`, `ensure_user_state_dir` in `lib/dotfiles.sh`, `symlinked_state_remedy` in `lib/choices.sh`) |
| `record_shell_hook_or_warn` | `refresh_managed_shell_hooks_on_update`, `apply_shell_hook` | None (wraps `record_shell_hook`; on failure calls `shell_hook_record_file`, `check_dotfile_dir_writable` in `lib/paths.sh`, `log` in `lib/common.sh`) |
| `unrecord_shell_hooks` | `apply_shell_hook` (`remove`) | None (uses `state_path_is_safe` in `lib/paths.sh`) |
| `shell_has_tty1_hook` | `inspect_shell_hook_status` (`lib/status.sh`), `doctor_check_login_hooks` (`lib/doctor.sh`), `fix_inspect_launch_triggers` (`lib/repair.sh`), `login_file_lacks_setting` and `print_install_summary` (`install.sh`) | Reads `HOME`; calls `shell_file_has_trigger` (`lib/status.sh`) |
| `print_shell_snippet` | `run_install_mode` (`install.sh`, `--shell-snippet`), `print_managed_shell_hook`, `shell_file_has_trigger` (`lib/status.sh`) | Reads `SCRIPT_DIR` |
| `print_managed_shell_hook` | `refresh_managed_shell_hooks_on_update`, `apply_shell_hook`, `managed_shell_hook_is_current` (`lib/status.sh`) | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` |
| `resolve_setup_shell` | `validate_setup_shell`, `apply_shell_hook`, `apply_install` and `install_main` (`install.sh`), `run_recover` (`lib/repair.sh`) | None (uses `desktop_user` in `lib/owner.sh`) |
| `check_shell_hook_path_safe` | `_validate_shell_hook_remove_candidates`, `validate_setup_shell`, `apply_shell_hook` | None (wraps `_check_home_relpath_safe` in `install.sh`, reading `HOME`) |
| `check_shell_hook_markers` | `_validate_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update`, `apply_shell_hook`, `shell_hook_file_state` (`lib/status.sh`) | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (wraps `_check_fenced_block_markers` in `install.sh`) |
| `_is_safe_shell_hook_relpath` | `_read_shell_hook_record`, `_collect_shell_hook_remove_candidates`, `refresh_managed_shell_hooks_on_update` | None |
| `_collect_shell_hook_remove_candidates` (with nested `_add_remove_hook_candidate`) | `validate_setup_shell`, `apply_shell_hook` (`remove`) | Reads `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`; writes caller-local `_SHELL_HOOK_REMOVE_RELS`, `_SHELL_HOOK_REMOVE_RECORD_FILES` |
| `_validate_shell_hook_remove_candidates` | `validate_setup_shell`, `apply_shell_hook` (`remove`) | Reads `HOME`, caller-local `_SHELL_HOOK_REMOVE_*`; calls `pam_resolve_probe_dir` (`lib/pam.sh`), `check_dotfile_dir_writable` (`lib/paths.sh`) |
| `validate_setup_shell` | `run_preflight_checks` (`lib/preflight.sh`), `missing_hook_option` (`lib/status.sh`), `run_guided_wizard` (`lib/guided.sh`), `install_main`, `doctor_check_login_hooks` (`lib/doctor.sh`), `run_recover` and `fix_inspect_launch_triggers` (`lib/repair.sh`), `tests/cases/diagnostics.sh` | Reads `HOME`; scopes `_SHELL_HOOK_REMOVE_*` local; calls `shell_hook_file_state` (`lib/status.sh`) |
| `_write_managed_shell_hook_block` | `refresh_managed_shell_hooks_on_update`, `apply_shell_hook` | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` (wraps `_write_managed_fenced_block` in `install.sh`) |
| `_infer_managed_shell_hook_kind` | `refresh_managed_shell_hooks_on_update` | Reads `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END` |
| `refresh_managed_shell_hooks_on_update` (with nested `_add_update_hook_candidate`) | `preview_install`, `apply_install` (`install.sh`, `--update`), `tests/cases/home-files.sh`, `renew_after_package_update` (`lib/dotfiles.sh`) | Reads `HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`, `package_update_left`; writes the locals `package_update_due` and `package_update_left` of `renew_after_package_update`; calls `desktop_user` (`lib/owner.sh`) and `managed_shell_hook_is_current` (`lib/status.sh`) |
| `apply_shell_hook` | `run_install_mode` (`install.sh`, standalone `--setup-shell`), `install_main` (`install.sh`, combined preview), `apply_install` (`install.sh`, combined live install), `run_recover`, `fix_apply_home` and `fix_print_plan` (`lib/repair.sh`), `tests/cases/state-and-owner.sh`, `tests/cases/login.sh` | Reads `HOME`, `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`; scopes `_SHELL_HOOK_REMOVE_*` local; calls `shell_hook_file_state` (`lib/status.sh`) |

### `lib/gpg.sh` (GPG pinentry and agent configuration)

- **Source point:** `install.sh`, immediately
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
  the caller's associative array (`local -A gpg_edit` in `install_main`) via nameref before a
  combined install writes or invokes `sudo`, saving `checked_sum` for `apply_gpg_setup` to
  re-verify. In preview (`$2 == 1`), `apply_gpg_setup` prints planned `GPG configuration ...` lines
  without writing or reloading `gpg-agent`; live runs (`$2 == 0`) create `$GNUPGHOME` with mode
  `0700` when absent, atomically write `gpg-agent.conf` with mode `0600` (preserving reference mode
  on `--gpg-replace-pinentry` rewrites and partial block removal), and reload `gpg-agent` via
  `gpgconf --kill gpg-agent` under the session's original `HOME`/`GNUPGHOME`. A live run whose
  passphrase program lacks a library (`_gpg_pinentry_lacks`, asked after the packages) changes
  nothing and returns 3: the standalone command ends with 1, `apply_install` goes on.
- **Package & lint:** `/usr/share/lightxdm/lib/gpg.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck handles two cross-module sites:
  - `resolve_setup_gpg` scopes `SAVED_CHOICES_*` local for `read_install_choices` (`lib/choices.sh`),
    reading only `SAVED_CHOICES_DE` and `SAVED_CHOICES_KEYRING` here (`# shellcheck disable=SC2034` on the `local`
    declaration, matching `lib/status.sh` and `lib/doctor.sh`).
  - `validate_setup_gpg` quotes associative subscripts `["kind"]`, `["note"]`, `["backend"]` on
    its `local -n edit="$1"` nameref assignments so standalone ShellCheck does not emit `SC2154`
    without seeing `local -A gpg_edit` in `install_main`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_gpg_conf_relpath` | `validate_setup_gpg`, `inspect_gpg_setup_status` (`lib/status.sh`) | Reads `GNUPGHOME` (and `HOME` via `_resolve_env_shell_hook_relpath` in `install.sh`) |
| `_gpg_pinentry_bin` | `validate_setup_gpg`, `_gpg_pinentry_lacks` | Reads `PINENTRY_GNOME_BIN`, `PINENTRY_QT_BIN` |
| `_check_gpg_pinentry_bin` | `validate_setup_gpg`, `apply_gpg_setup` | None |
| `_gpg_pinentry_lacks` | `apply_gpg_setup`, `inspect_gpg_setup_status` (`lib/status.sh`), `doctor_check_dotfiles` (`lib/doctor.sh`), `run_guided_wizard` (`lib/guided.sh`) | None (gives `ldd` only the two programs of `_gpg_pinentry_bin`) |
| `resolve_setup_gpg` | `validate_setup_gpg`, `run_verify_session` (`lib/verify-session.sh`), `run_install_mode` (`install.sh`, `--check-keyring auto`) | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`; scopes `SAVED_CHOICES_*` local for `read_install_choices` (`SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_NO_KEYRING` unread in module, SC2034 standalone); calls `builtin_de_keyring_backend`, `read_pam_state_file` (`lib/pam.sh`), `read_install_choices` (`lib/choices.sh`), `detect_de` (`lib/desktops.sh`) and `pam_has_keyring_rule` (`lib/common.sh`) |
| `_gpg_setup_done` | `apply_gpg_setup` | Restarts the agent, logs `$1` and names the box that stores a passphrase; calls `_reload_gpg_agent`, `log` and `doc_path` |
| `_reload_gpg_agent` | `apply_gpg_setup`, `_gpg_setup_done` | Reads `HOME`, `HOME_LINK_SESSION_HOME`, `GNUPGHOME`, `HOME_LINK_SESSION_GNUPGHOME` (restores session env locally for `gpgconf --kill gpg-agent`) |
| `_gpg_comment_out_pinentry` | `apply_gpg_setup` | Reads `GPG_CONF_BEGIN`, `GPG_CONF_END`; comments outside-block `pinentry-program` lines under `# lightXDM replaced: ` into a temp file and prints the count |
| `_gpg_restore_replaced_pinentry` | `apply_gpg_setup` | None (inspects a block-stripped temp file for `# lightXDM replaced: ` lines whose remainder matches `^[[:space:]]*pinentry-program[[:space:]]`, copies other prefixed lines through unchanged without counting them, and restores matching lines when no other uncommented `pinentry-program` line remains; a hand-written `# lightXDM replaced: ` line wrapping `pinentry-program` is still restored) |
| `validate_setup_gpg` | `run_install_mode` (`install.sh`, standalone `--setup-gpg`), `install_main` (`install.sh`, combined install), `run_guided_wizard` (`lib/guided.sh`, the optional GPG step) | Reads `HOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`; writes caller associative array via `local -n edit="$1"` (`["kind"]`, `["note"]`, `["backend"]` quoted for standalone SC2154; optional `$7` enables `kind=replace` on unmanaged files); calls `_check_home_relpath_safe`, `_check_fenced_block_markers` (`install.sh`) |
| `apply_gpg_setup` | `run_install_mode` (`install.sh`, standalone `--setup-gpg`), `install_main` (`install.sh`, combined dry-run preview), `apply_install` (`install.sh`, combined live install) | Reads `GPG_CONF_BEGIN`, `GPG_CONF_END` and caller associative array via `local -n gpg_plan="$1"`; calls `_check_home_relpath_safe`, `_write_managed_fenced_block` (`install.sh`), `_gpg_comment_out_pinentry`, `_gpg_restore_replaced_pinentry` |

### `lib/sessions.sh` (freedesktop session discovery, custom templates and launcher checks)

- **Source point:** `install.sh`, right after `. ".../lib/paths.sh"` and `. "$SCRIPT_DIR/lib/x11-startup.sh"`,
  and immediately before `. "$SCRIPT_DIR/lib/login-programs.sh"`. Keep
  `. "$SCRIPT_DIR/lib/x11-startup.sh"` sourced directly in `install.sh` **before**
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
  Before it creates one for the saved desktop, it saves the installed script of a deleted template as `*.lightxdm-edited*`.
  `write_user_template` stages the template as `.lightxdm-template.XXXXXX` beside it and publishes it
  with `mv -Tn`, so a killed writer leaves no partial template and an existing one is never replaced.
  `list_desktop_sessions` prints prose or a `--json` report (`mode`, `count`, `ready_count`,
  `directories`, `sessions`, `warnings`) using `json_str`/`json_str_or_null` (`lib/common.sh`) and
  `print_json_string_array` (`install.sh`).
- **A Plasma login that was cut off:** Plasma's programs are units of the user's service manager, which lives as long as any
  login of the account. After `loginctl terminate-session` or a restart of `getty@tty1` they go on without a screen, and
  `startplasma-wayland` waits for units that are already active. So `dotfiles/.wayland-session-plasma` looks up which
  login started the running KWin (`XDG_SESSION_ID` in the environment of the process), and stops all of them when logind no
  longer has that login. Without an answer from logind it stops nothing, because the desktop may be in use on another
  console. The environment of the service manager would not do: each later start puts its own login there. The command names
  `plasma-*` too, because `systemctl stop` waits only for the units on its command line, and `startplasma-wayland` fails
  while stop jobs wait.
- **environment.d boundary:** the launchers rendered by `render_xinitrc` (`lib/x11-startup.sh`), the
  custom Wayland template and `dotfiles/.wayland-session-budgie` save `IFS` in `_lightxdm_ifs` before
  the generator's `eval` and restore it right after `set +a`, so an `IFS` from environment.d never
  splits the launcher's own expansions. Plasma and GNOME read environment.d themselves. The uwsm template needs no such step: its compositor is a systemd user unit and gets them from the user manager.
  `dotfiles/.gpg-agent-gnome` runs before all three do so. It takes `GNUPGHOME` alone from the generator, with the
  `eval` in a subshell and a limit of five seconds, and only while the variable is unset or empty.
  The `eval` runs no text from those files, because systemd's generator prints double-quoted values with
  `$`, backtick, `"` and `\` escaped.
  `ENVIRONMENT_D_GENERATOR` stays an overridable user-side seam: the launcher runs as the user, so the
  override grants nothing the user's environment does not already have, and the tests point it at
  stub generators.
- **Package & lint:** `/usr/share/lightxdm/lib/sessions.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck requires `SC2034` annotations on cross-module outputs read only in
  `install.sh`: `SAVED_CHOICES_{NO_PACKAGES,PACKAGES,KEYRING,NO_KEYRING}` in `xinitrc_template` and
  `init_template_command`, `RESOLVED_SESSION_ENTRY` in `resolve_session_name_arg`, and
  `INSTALL_SESSION_{DE,WAYLAND,DEST,TEMPLATE_EXISTS,GNOME_TEMPLATE}` in `prepare_install_session`
  (`_CUSTOM_SESSION_*` in `collect_ready_custom_sessions` carry a leading `_` so standalone
  ShellCheck does not flag them; existing inline directives in `desktop_action_group_declared`,
  `read_session_program` and `unwrap_uwsm_start_exec` are kept).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `xinitrc_template` | `run_verify_session` (`lib/verify-session.sh`), `copy_dotfiles`, `needs_gnome_session_type` (`lib/pam.sh`), `preview_install`, `is_wayland_target` and `is_x11_target` (`lib/checks.sh`), `run_login_mode` (`lib/login-mode.sh`), `install_main`, `status_collect_template` (`lib/status.sh`), `run_session_log` and `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh`, `tests/cases/diagnostics-paths.sh`, `renew_after_package_update` (`lib/dotfiles.sh`) | Reads `SESSION_PREVIEW_TEMPLATE`, `HOME`, `SCRIPT_DIR`; scopes `SAVED_CHOICES_*` local for `read_install_choices` (four unread in module, SC2034 standalone) |
| `desktop_action_group_declared` | `parse_desktop_session_entry` | None (carries `SC1003`) |
| `parse_desktop_session_entry` | `unwrap_uwsm_start_exec`, `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions`, `run_guided_wizard` (`lib/guided.sh`) | Writes caller-local `SESSION_ENTRY_NAME`, `SESSION_ENTRY_EXEC_LINE`, `SESSION_ENTRY_EXEC_CMD`, `SESSION_ENTRY_DESKTOP`, `SESSION_ENTRY_TRY_EXEC`, `SESSION_ENTRY_HIDDEN`, `SESSION_ENTRY_NO_DISPLAY`, `SESSION_ENTRY_ERROR` |
| `session_command_exists` | `x_server_exists`, `check_x11_startup_commands`, `missing_session_program`, `desktop_session_missing_reason`, `init_xinitrc_template`, `prepare_install_session`, `check_session_commands`, `run_guided_wizard` (`lib/guided.sh`), `status_collect_tty1` (`lib/status.sh`), `doctor_check_session` (`lib/doctor.sh`) | Reads `SESSION_ROOT`, `HOME`, `PATH` and `login_check_gone` of `check_login_session_programs`: with it, a command without a path counts as missing only when it is on that list |
| `check_x11_startup_commands` | `prepare_install_session`, `check_session_commands`, `run_preflight_checks` (`lib/preflight.sh`) | Checks for `startx` and calls `x_server_exists`. Logs the missing prerequisite |
| `x_server_exists` | `desktop_session_missing_reason`, `check_x11_startup_commands`, `doctor_check_session` (`lib/doctor.sh`) | Reads `HOME` (`~/.xserverrc`) |
| `read_session_program` | `missing_session_program`, `unwrap_uwsm_start_exec`, `check_session_commands`, `login_core_programs` (`lib/login-programs.sh`), `_start_locked_is_plasma_wayland` (`lib/start-locked.sh`) | Writes caller variables via namerefs `program_word` (`$2`) and `program_args` (`$3`, carries `SC2034`, `SC2162`) |
| `missing_session_program` | `unwrap_uwsm_start_exec`, `desktop_session_missing_reason`, `prepare_install_session`, `check_session_commands` | None (via `read_session_program`, `session_command_exists`) |
| `lowercase_ascii` | `suggest_custom_session_id`, `tests/cases/uninstall.sh` | None |
| `builtin_de_ids` | `parse_install_args`, `run_install_mode` and `install_main` (`install.sh`), `run_login_mode` (`lib/login-mode.sh`), `tests/cases/templates-and-keyring.sh`, `tests/cases/completions.sh` | None |
| `is_builtin_de_id` | `builtin_session_entry_id`, `suggest_custom_session_id`, `init_xinitrc_template`, `init_template_command`, `check_reused_session_template`, `prepare_install_session`, `needs_gnome_session_type` (`lib/pam.sh`), `keep_custom_x_server` (`lib/desktops.sh`), `install_de_command`, `saved_install_command`, `save_install_choices` and `saved_install_args` (`lib/choices.sh`), `is_wayland_target` and `is_x11_target` (`lib/checks.sh`), `run_login_mode` (`lib/login-mode.sh`), `run_install_mode`, `note_unasked_changes` and `install_main` (`install.sh`), `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `run_verify_session` (`lib/verify-session.sh`), `tests/cases/templates-and-keyring.sh` | None |
| `is_valid_de_id` | `init_xinitrc_template`, `prepare_install_session`, `needs_gnome_session_type` (`lib/pam.sh`), `read_install_choices`, `read_install_pending` (`lib/choices.sh`), `run_login_mode` (`lib/login-mode.sh`), `install_main`, `validate_repair_target_de` (`lib/repair.sh`) | None |
| `builtin_session_entry_id` | `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions` | Reads caller-local `SESSION_ENTRY_EXEC_LINE`, `SESSION_ENTRY_DESKTOP` |
| `session_file_keyring` | `install_main` (`install.sh`), `run_guided_wizard` (`lib/guided.sh`) | None |
| `suggest_custom_session_id` | `dm_default_session` (`lib/display-managers.sh`), `list_desktop_sessions`, `init_xinitrc_template`, `prepare_install_session`, `collect_ready_custom_sessions`, `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | None |
| `normalize_dir_path` | `resolve_user_xdg_data_dir`, `resolve_session_scan_dirs`, `session_entry_is_wayland`, `_login_mode_check_dropin_paths` (`lib/login-mode.sh`) | None |
| `resolve_user_xdg_data_dir` | `resolve_session_scan_dirs`, `session_entry_is_wayland` | Reads `XDG_DATA_HOME`, `HOME` |
| `resolve_session_scan_dirs` | `resolve_session_name_arg`, `unwrap_uwsm_start_exec`, `list_desktop_sessions`, `collect_ready_custom_sessions` (`tests/cases/login.sh` traces call count) | Reads `SESSION_ROOT`, `XSESSIONS_DIR`, `WAYLAND_SESSIONS_DIR`, `USER_XSESSIONS_DIR`, `USER_WAYLAND_SESSIONS_DIR` (and `XDG_DATA_HOME`/`HOME`); writes caller-local `_SESSION_XSESSIONS_DIR`, `_SESSION_WAYLAND_DIR`, `_SESSION_USER_XSESSIONS_DIR`, `_SESSION_USER_WAYLAND_DIR`, `_SESSION_SCAN_TYPES`, `_SESSION_SCAN_SCOPES`, `_SESSION_SCAN_DIRS` |
| `resolve_session_name_arg` | `run_install_mode` (`install.sh`, `--from-session`, `--install-session`), `init_template_command` | Scopes `_SESSION_*` local; writes caller-local `RESOLVED_SESSION_ENTRY` (SC2034 standalone) |
| `unwrap_uwsm_start_exec` | `desktop_session_missing_reason`, `prepare_install_session`, `check_session_commands`, `needs_gnome_session_type` (`lib/pam.sh`), `_start_locked_is_plasma_wayland` (`lib/start-locked.sh`) | Reads `SESSION_ROOT`; scopes `_SESSION_*`, `SESSION_ENTRY_*`, `action_args` (`SC2034`, `SC2162`) local; writes caller-local `_UWSM_WRAPPED_ENTRY`, `_UWSM_WRAPPED_TRY_EXEC`, `_UWSM_WRAPPED_CMD`, `_UWSM_WRAPPED_EXEC_LINE`, `_UWSM_WRAPPED_MISSING_CMD`, `_UWSM_WRAPPED_MISSING_REASON` |
| `desktop_session_missing_reason` | `list_desktop_sessions`, `collect_ready_custom_sessions` | Reads caller-local `SESSION_ENTRY_TRY_EXEC`, `SESSION_ENTRY_EXEC_CMD`, `SESSION_ENTRY_EXEC_LINE`; scopes `_UWSM_WRAPPED_*` local; writes caller-local `_SESSION_MISSING_CMD`, `_SESSION_MISSING_REASON`, `_SESSION_REUSE_WARNING`; calls `check_home_dir_safe`, `check_user_template_dirs` (`lib/paths.sh`) |
| `list_desktop_sessions` | `run_install_mode` (`install.sh`, `--list-sessions [--json]` via `mode_cmd`), `install_main` (`install.sh`, indirect via `mode_cmd`) | Reads `HOME` (plus session-dir overrides); scopes `_SESSION_*`, `SESSION_ENTRY_*` local; uses `script_cmd`, `json_str`, `json_str_or_null` (`lib/common.sh`) and `print_json_string_array` (`install.sh`) |
| `session_entry_source` | `init_xinitrc_template`, `check_session_template_source` | None |
| `write_user_template` | `init_xinitrc_template` | Calls `log` (`lib/common.sh`) |
| `init_xinitrc_template` | `run_install_mode` (`install.sh`, `--init-template` via `mode_cmd`), `install_main` (`install.sh`, `--install-session` preview and live, plus `--init-template` via `mode_cmd`) | Reads `HOME`, `SCRIPT_DIR`, `SESSION_SOURCE_PREFIX`; scopes `SESSION_ENTRY_*` local; calls `check_user_template_dirs` (`lib/paths.sh`), `render_xinitrc` (`lib/x11-startup.sh`), `saved_install_de`, `saved_install_command` and `install_de_command` (`lib/choices.sh`), and `is_last_start_script` and `save_edited_dotfile_copy` (`lib/dotfiles.sh`) |
| `session_entry_is_wayland` | `init_xinitrc_template`, `prepare_install_session`, `run_install_mode` (`install.sh`, `--init-template --from-session`), `init_template_command` | Reads `SESSION_ROOT`, `WAYLAND_SESSIONS_DIR`, `USER_WAYLAND_SESSIONS_DIR`, `XSESSIONS_DIR` (and `XDG_DATA_HOME`/`HOME`) |
| `init_template_command` | `install_main` (`install.sh`), `validate_repair_target_de` (`lib/repair.sh`), `doctor_check_session` (`lib/doctor.sh`), `run_login_mode` (`lib/login-mode.sh`) | Reads `HOME`; prints `<cmd> --init-template [--wayland] --de <id>`, with a note when no template name, session entry or recorded executable `~/.wayland-session` tells the session type, or `install -Dm755 -- <script> <template>` (`-Dm700` for a private script) when `~/.xinitrc`, `~/.wayland-session` or the update waiting beside one of them is the saved custom desktop's script (never `~/.xinitrc` for a Wayland one; its last `export DESKTOP_SESSION=` line names the id; under another name, or none, lightXDM wrote the file for this session type, no install for another custom desktop is unfinished and no template has its text any more; under another name the file must also be unedited); scopes `RESOLVED_SESSION_ENTRY`, `SAVED_CHOICES_*` and `INSTALL_PENDING_*` local (SC2034 standalone); calls `read_install_choices`, `read_install_pending` (`lib/choices.sh`), `recorded_dotfile_sum`, `holds_template_text` and `start_file_mode` (`lib/dotfiles.sh`) |
| `check_session_template_source` | `check_reused_session_template` | Reads `SESSION_SOURCE_PREFIX` |
| `check_reused_session_template` | `desktop_session_missing_reason`, `prepare_install_session` | None (orchestrates `check_template_syntax`, `check_template_not_self`, `check_session_commands`, `check_session_template_source`) |
| `prepare_install_session` | `run_install_mode` (`install.sh`, `--install-session`) | Reads `HOME`; scopes `SESSION_ENTRY_*`, `_UWSM_WRAPPED_*` local; writes caller-local `INSTALL_SESSION_DE`, `INSTALL_SESSION_WAYLAND`, `INSTALL_SESSION_DEST`, `INSTALL_SESSION_TEMPLATE_EXISTS`, `INSTALL_SESSION_GNOME_TEMPLATE` (SC2034 standalone); calls `check_user_template_dirs` (`lib/paths.sh`), `starts_gnome_session` (`lib/pam.sh`) |
| `check_template_syntax` | `login_session_launcher`, `check_reused_session_template`, `preview_install`, `run_dotfile_updates`, `install_main`, `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` and `active_launcher_fails` (`lib/repair.sh`), `start_locked_problem` (`lib/start-locked.sh`), `tests/cases/uninstall.sh`, `tests/cases/login.sh`, `renew_after_package_update` (`lib/dotfiles.sh`) | None |
| `check_template_not_self` | `check_reused_session_template`, `preview_install`, `install_main`, `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `tests/cases/login.sh` | Reads `HOME` |
| `template_session_exec` | `check_session_commands`, `needs_gnome_session_type` (`lib/pam.sh`), `session_log_source` (`lib/doctor.sh`), `_start_locked_is_plasma_wayland` (`lib/start-locked.sh`) | None |
| `check_session_command_present` | `check_session_commands`, `preview_install` and `install_main` (`install.sh`) | None (checks a readable script for a command and calls `log` if absent) |
| `check_session_commands` | `check_login_session_programs`, `login_core_programs` (`lib/login-programs.sh`), `check_reused_session_template`, `preview_install`, `apply_install` (`install.sh`), `run_dotfile_updates` (`lib/dotfiles.sh`, via `_adopt_dotfile_update`), `doctor_check_session` (`lib/doctor.sh`), `validate_repair_target_de` and `active_launcher_fails` (`lib/repair.sh`), `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh`, `tests/cases/home-files.sh`, `tests/cases/login.sh`, `renew_after_package_update` (`lib/dotfiles.sh`) | Uses the destination name in `$2` for a waiting launcher, otherwise the basename of `$1`. Uses `$3` for the missing-program status when supplied, otherwise 1. Scopes `_UWSM_WRAPPED_*` local. Writes the command line that starts the session, without a uwsm wrapper, to `_SESSION_EXEC_LINE`, which `login_core_programs` scopes |
| `login_session_launcher` | `check_login_session_programs`, `login_core_programs` (`lib/login-programs.sh`), `run_undo_update` (`lib/package-changes.sh`) | Reads `HOME`. Picks executable `~/.wayland-session` before `~/.xinitrc`. Rejects missing, unreadable or syntactically invalid files. Only `run_undo_update` passes `1` to ignore a pause. |
| `check_login_session_programs` | `lib/login-check.sh` (indirect, child) | Reads `HOME`; writes its arguments, the names that a pacman transaction took away, to the local `login_check_gone` for `session_command_exists` and `check_session_commands`; checks the file of `login_session_launcher` |
| `collect_ready_custom_sessions` | `run_preflight_checks` (`lib/preflight.sh`; arrays scoped in `run_preflight` in `lib/preflight.sh` and `run_guided_wizard` in `lib/guided.sh`), `select_de_from_menu` (`lib/desktops.sh`) | Reads `HOME`; scopes `_SESSION_*`, `SESSION_ENTRY_*` local; writes caller-local `_CUSTOM_SESSION_ENTRIES`, `_CUSTOM_SESSION_TYPES`, `_CUSTOM_SESSION_NAMES`, `_CUSTOM_SESSION_LABELS` and the string `_CUSTOM_SESSION_NO_STARTX` |

### `lib/login-programs.sh` (whether the programs of the next login can open)

- **Source point:** `install.sh`, right after `lib/sessions.sh`, whose readers it uses.
- **Environment:** `HOME`, `PATH`, `SESSION_ROOT`, and `pam_probe_home` of `lib/login-check.sh`.
- **Which programs:** only those without which the login does not become a desktop. On a healthy desktop some plugins fail
  the same test. A program that is not installed is left out, because people replace a window manager.
- **How the loader answers:** `ldd -d` ends with status 0 when something is missing, and a part of its answer goes to standard
  error. `-r` would also report functions that are bound later, whose programs start. A lost library takes its versions and
  functions along, so the order of the causes is library, version, function. A script, an unreadable file and a time limit of
  five seconds that ends give another status and no fault: a false alarm is worse than silence. After the second program that
  reaches the time limit no other is checked, because the question on TTY1 waits for this answer.
- **Privileges:** read-only, without `sudo`. For the hook the child with the rights of the owner runs `login_program_faults`.
- **Package & lint:** `/usr/share/lightxdm/lib/login-programs.sh`; listed in `lint.sh` `scripts=()`.
  `login_programs_case` (`tests/cases/packages.sh`) has a stand-in for `ldd` with the answers of the real one.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_login_program_path` | `login_core_programs` | Reads `HOME`, `PATH`; prints the path of an installed program |
| `login_core_programs` | `login_program_faults` | Reads `HOME`, `SESSION_ROOT`; scopes `_SESSION_EXEC_LINE` local, which `check_session_commands` (`lib/sessions.sh`) fills; prints one path per line for the start file in `$1`, or for the one of `login_session_launcher`; without those of the desktop when a start or login file sets `LD_LIBRARY_PATH` or `LD_PRELOAD`, because the loader then finds more in the login than in the check |
| `login_program_faults` | `login_program_problems`, `lib/login-check.sh` (indirect, child) | Prints program, kind (`library`, `version`, `symbol`), library, what is missing and the file that asks for it, with tabs between and `-` for a field without a value |
| `_login_file_package` | `program_fault_texts` | Reads `pam_probe_home`; prints the package and version of a file, nothing for a file that no package owns or that is below that home |
| `program_fault_texts` | `login_program_problems`, `lib/login-check.sh` (indirect, outside a function) | Reads the lines of `login_program_faults` from standard input; prints one sentence for each cause, with every program that it keeps from opening |
| `login_program_problems` | `doctor_check_session` (`lib/doctor.sh`), `run_undo_update` (`lib/package-changes.sh`), `ask_after_failed_start` (`lib/start-guard.sh`) | None; prints a sentence for each cause that keeps a program from opening |

### `lib/checks.sh` (environment, desktop-target and Xauthority checks)

- **Source point:** `install.sh`, immediately after `_resolve_env_shell_hook_relpath` (kept in `install.sh` alongside
  `_normalize_abs_dir_path` because `lib/shell-hooks.sh` and `lib/gpg.sh` share them) and before
  `lib/preflight.sh`, `lib/guided.sh`, and `lib/doctor.sh`. All top-level
  sourcing finishes before `main "$@"` runs.
- **Entry-script settings & constants:** References no `install.sh` top-level `readonly` constants
  directly; reads `EUID`, `EPOCHSECONDS`, and env overrides `HOME`, `XDG_CONFIG_HOME`,
  `X11_KEYBOARD_CONF`, `KXKB_CONF`, `GSETTINGS_BIN`, `XFCE_KEYBOARD_CONF`, `LXQT_KEYBOARD_CONF`,
  `SWAY_CONF`, `HYPRLAND_CONF`, `VCONSOLE_CONF`, `KBD_MODEL_MAP`, `KBD_KEYMAPS_DIR`, `LOCALE_CONF`,
  `LIGHT_LOCKER_BIN`, `KERNEL_MODULES_DIR`, `NVIDIA_DRM_MODESET`, `XAUTHORITY_FILE`, `XAUTHORITY`, `DISPLAY`, `WAYLAND_DISPLAY`.
- **Preview outputs & privileges:** Read-only and never runs `sudo`, except
  `clear_xauthority_locks`, which is called only by `fix_apply_xauthority` (`lib/repair.sh`), on live
  `--fix` after any `sudo` authentication, and removes stale `${file}-c`/`${file}-l` locks (via `xauth -f "$file" quit` or
  `rm -f` after re-checking stat fingerprints, returning `2` if a writer may be active).
  `read_desktop_keyboard_layout` skips `gsettings` when `EUID -eq 0`, and `check_xauthority` returns
  `0` immediately when `EUID -eq 0`.
- **Package & lint:** `/usr/share/lightxdm/lib/checks.sh`; listed in `lint.sh` `scripts=()`.
  Standalone ShellCheck passes with no new suppressions (keeps `# shellcheck disable=SC2034` on
  `read_desktop_keyboard_layout` for nameref `parsed_layout` and `# shellcheck disable=SC2016` on
  `check_xauthority` for the literal `'$USER'` fallback; all four `XAUTH_LOCK_STAMPS`,
  `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` variables written by
  `inspect_xauthority_locks` are read inside the module by `clear_xauthority_locks` and
  `check_xauthority`, as well as externally by `fix_inspect_xauthority`, `fix_apply_xauthority` and
  `fix_print_plan` in `lib/repair.sh`).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `read_desktop_keyboard_layout` | `check_console_keymap` | Reads `EUID`, `HOME`, `XDG_CONFIG_HOME`, `X11_KEYBOARD_CONF`, `KXKB_CONF`, `GSETTINGS_BIN`, `XFCE_KEYBOARD_CONF`, `LXQT_KEYBOARD_CONF`, `SWAY_CONF`, `HYPRLAND_CONF`; writes caller variable via nameref `parsed_layout` (`$2`, carries `SC2034`) |
| `check_console_keymap` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` (`lib/doctor.sh`), `print_install_summary` (`install.sh`) | Reads `VCONSOLE_CONF`, `KBD_MODEL_MAP`, `KBD_KEYMAPS_DIR`; writes caller variable named in `$1` (`printf -v`) or stdout; calls `is_x11_target`, `read_desktop_keyboard_layout` |
| `check_system_locale` | `diag_system_locale` (`lib/doctor.sh`) | Reads `LOCALE_CONF`; writes caller variable named in `$1` (`printf -v`) or stdout |
| `is_wayland_target` | `resolve_wayland_target`, `doctor_check_environment` (`lib/doctor.sh`) | None (calls `is_builtin_de_id`, `xinitrc_template` in `lib/sessions.sh`) |
| `resolve_wayland_target` | `run_preflight_checks` (`lib/preflight.sh`) | Reads `HOME`; calls `is_wayland_target` |
| `is_x11_target` | `check_console_keymap`, `resolve_x11_target`, `light_locker_target`, `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` (`lib/doctor.sh`) | None (calls `is_builtin_de_id`, `xinitrc_template` in `lib/sessions.sh`) |
| `resolve_x11_target` | `run_preflight_checks` (`lib/preflight.sh`) | Reads `HOME`; calls `is_x11_target` |
| `light_locker_target` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` (`lib/doctor.sh`), `run_guided_wizard` (`lib/guided.sh`), `warn_screen_lock` (`install.sh`) | None (calls `is_x11_target`) |
| `light_locker_note` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` (`lib/doctor.sh`), `run_guided_wizard` (`lib/guided.sh`), `warn_screen_lock` (`install.sh`) | Reads `LIGHT_LOCKER_BIN`; writes caller variable named in `$1` (`printf -v`); calls `doc_path` (`lib/common.sh`) |
| `check_kernel_modules` | `diag_kernel_modules` (`lib/doctor.sh`) | Reads `KERNEL_MODULES_DIR`, not before the first boot (`system_is_offline`); writes caller variable named in `$1` (`printf -v`) or stdout |
| `nvidia_drm_modeset_is_off` | `diag_nvidia_drm_modeset` (`lib/doctor.sh`) | Reads `NVIDIA_DRM_MODESET` |
| `resolve_xauthority_file` | `check_xauthority`, `fix_inspect_xauthority` (`lib/repair.sh`) | Reads `XAUTHORITY_FILE`, `XAUTHORITY`, `HOME`, `DISPLAY`, `WAYLAND_DISPLAY`; writes caller variable named in `$1` (`printf -v`) |
| `xauthority_file_is_owned` | `check_xauthority`, `fix_inspect_xauthority`, `fix_apply_xauthority` (`lib/repair.sh`) (`tests/cases/home-files.sh` overrides after sourcing `install.sh`) | None |
| `xauthority_permissions_ok` | `check_xauthority`, `fix_inspect_xauthority`, `fix_apply_xauthority` (`lib/repair.sh`) | None |
| `xauthority_can_chown` | `check_xauthority`, `fix_inspect_xauthority`, `fix_apply_xauthority` (`lib/repair.sh`) | Reads `HOME` |
| `xauthority_lock_stat` | `inspect_xauthority_locks`, `clear_xauthority_locks` | None |
| `inspect_xauthority_locks` | `clear_xauthority_locks`, `check_xauthority`, `fix_inspect_xauthority` (`lib/repair.sh`) | Reads `EPOCHSECONDS`; writes caller-local `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS`; calls `xauthority_lock_stat` (`lib/checks.sh`), `move_aside_cmd` (`lib/paths.sh`) |
| `clear_xauthority_locks` | `fix_apply_xauthority` (`lib/repair.sh`) | Reads and writes caller-local `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` via `inspect_xauthority_locks`; calls `xauthority_lock_stat` |
| `check_xauthority` | `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_environment` (`lib/doctor.sh`), `fix_report_xauthority_advice` (`lib/repair.sh`) | Reads `EUID`, `HOME` (plus `XAUTHORITY_FILE`/`XAUTHORITY`/`DISPLAY`/`WAYLAND_DISPLAY` via `resolve_xauthority_file`); scopes `XAUTH_LOCK_STAMPS`, `XAUTH_LOCK_ADVICE`, `XAUTH_LOCK_BUSY`, `XAUTH_STALE_LOCKS` local; writes caller variable named in `$1` (`printf -v`) or stdout; calls `desktop_user` (`lib/owner.sh`), `move_aside_cmd` (`lib/paths.sh`) and `script_cmd` (`lib/common.sh`); carries `SC2016` |

### `lib/preflight.sh` (pre-install readiness checks)

- **Source point:** `install.sh`, right after `lib/checks.sh` and immediately before `lib/guided.sh` and `lib/doctor.sh`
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
  and takes no lock. With `claim_owner=1` and a saved desktop, preflight suggests a full
  install with the saved options unless an unfinished switch takes precedence.
  The owner and a possible first install keep the handover blockers
  and matching autologin command. With `shared_login=0`, getty failures become warnings,
  display-manager handover conflicts become informational, and so does an active TTY1 autologin,
  whose row then names no command. Discovery still fills
  the same JSON fields and guided menu variables. Home and state checks apply to both plans.
- **Preview outputs & privileges:** Read-only and never runs `sudo` (flags `EUID -eq 0` as a
  `User/sudo` blocker). Emits prose check lines plus `Next step:` and `Preflight: PASS|FAIL ...`,
  or a `--json` report (`mode`, `ready`, `status`, `blockers`, `warnings`, `detected_desktops`,
  `detected_custom_sessions`, `enabled_display_managers`, `display_manager_autologin`,
  `display_manager_session`, `next_step`, `summary`, `checks`) via
  `json_printf`/`json_printf_or_null` (`lib/common.sh`), `print_json_string_array` (`install.sh`) and
  `print_diag_checks_json` (`lib/doctor.sh`).
- **Package & lint:** `/usr/share/lightxdm/lib/preflight.sh`; listed in `lint.sh`
  `scripts=()`. Standalone ShellCheck requires `SC2034` annotations on four `local` declarations in
  `run_preflight_checks`:
  - `SAVED_CHOICES_{NO_PACKAGES,PACKAGES,KEYRING}` (scoped for `read_install_choices` in
    `lib/choices.sh`; only `SAVED_CHOICES_DE` and `SAVED_CHOICES_NO_KEYRING` are read here).
  - `INSTALL_PENDING_STARTED` (scoped for `read_install_pending` in `lib/choices.sh`; only
    `INSTALL_PENDING_DE` and `INSTALL_PENDING_UPDATE` are read here).
  - `DESKTOP_USER`, `install_uid`, `claim_pending`, `MACHINE_OWNER_UID` and
    `OWNER_NOTE` (scoped for the ownership preview).
  - `SHELL_HOOK_STATUS_TEXT` (scoped for `inspect_shell_hook_status` in `lib/status.sh`).
  (`_DIAG_CHECKS` is both assigned and read in `run_preflight_checks`, `detected_des` is scoped in
  `run_preflight` and assigned/read in `run_preflight_checks`, and `_CUSTOM_SESSION_*` and
  `_PREFLIGHT_DM_*` carry a leading `_`, so standalone ShellCheck does not flag them.)

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `run_preflight` | `run_install_mode` (`install.sh`, `--preflight [--json]`) | Scopes `detected_des`, `_CUSTOM_SESSION_ENTRIES`, `_CUSTOM_SESSION_TYPES`, `_CUSTOM_SESSION_NAMES`, `_CUSTOM_SESSION_LABELS`, `_PREFLIGHT_DM_AUTOLOGIN_DM`, `_PREFLIGHT_DM_AUTOLOGIN_USER`, `_PREFLIGHT_DM_SESSION_DM`, `_PREFLIGHT_DM_SESSION_ID`, `_PREFLIGHT_DM_SESSION_ENTRY` local; delegates to `run_preflight_checks` |
| `run_preflight_checks` | `run_preflight`, `run_guided_wizard` (`lib/guided.sh`) | Resets and reads `_DIAG_CHECKS`; reads `EUID`, `PACMAN_DB_DIR`, `WAYLAND_DISPLAY`, `DISPLAY`, `ZDOTDIR`, `XDG_CONFIG_HOME`; writes caller-local `detected_des`, `_PREFLIGHT_DM_AUTOLOGIN_{DM,USER}`, `_PREFLIGHT_DM_SESSION_{DM,ID,ENTRY}` and (via `collect_ready_custom_sessions` in `lib/sessions.sh`, run before the enabled-DM loop because `dm_default_session` reads its results) `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`; scopes `_CUSTOM_SESSION_NO_STARTX`, `SAVED_CHOICES_*` (`NO_PACKAGES`, `PACKAGES`, `KEYRING` unread, `SC2034` standalone), `INSTALL_PENDING_*` (`STARTED` unread, `SC2034` standalone) and `SHELL_HOOK_STATUS_*` (`TEXT` unread, `SC2034` standalone) local; calls `lib/common.sh`, `lib/doctor.sh`, `lib/status.sh`, `lib/shell-hooks.sh`, `lib/sessions.sh`, `lib/checks.sh`, `lib/desktops.sh` (`pacman_sync_db_stale`, `detect_de`), `lib/pam.sh` (`check_active_autologin_dropin`, `keyring_unlock_removed`), `lib/choices.sh` (`install_choices_file`, `read_install_choices`, `read_install_pending`, `install_de_command`, `saved_install_command`, `check_install_choices_path`), `lib/display-managers.sh` (`detect_enabled_dms`, `dm_autologin_user`, `dm_default_session`, `display_manager_losses`, `display_manager_unit_file`, `dm_record_handover_issue`), `lib/owner.sh` (`desktop_user`, `plan_install_owner`), `lib/paths.sh` (`check_home_dir_safe`, `state_path_is_safe`) and `install.sh` (`print_json_string_array`) |

### `lib/guided.sh` (interactive guided onboarding wizard)

- **Source point:** `install.sh`, right after `lib/preflight.sh` and immediately before
  `lib/doctor.sh`. All top-level sourcing finishes before `main "$@"` runs.
- **Entry-script settings & caller-scoped variables:** Reads `HOME`, `DESKTOP_USER` (set by
  `resolve_desktop_user` in `lib/owner.sh`), `OWNER_NOTE` (scoped local and set by
  `plan_install_owner 1 1`), `GPG_CONF_BEGIN`, `GPG_CONF_END`, and env overrides `GNUPGHOME`,
  `PINENTRY_QT_BIN` and `PINENTRY_GNOME_BIN` (for Step 4 GPG pinentry inspection). Scopes
  `detected_des`, `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`,
  `_PREFLIGHT_DM_AUTOLOGIN_{DM,USER}` and `_PREFLIGHT_DM_SESSION_{DM,ID,ENTRY}`
  local so `run_preflight_checks` (`lib/preflight.sh`) populates them for the Step 1 menu, which
  `list_desktop_choices` (`lib/desktops.sh`) builds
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
  2), Step 3 optional zsh/fish `--setup-shell` choice (no passes `none`), and Step 4 optional GPG passphrase/pinentry
  (`--setup-gpg` and `--gpg-ssh`) prompts when `gpg` is installed, `$GNUPGHOME` (or `~/.gnupg`)
  exists, `validate_setup_gpg` (`lib/gpg.sh`, called with replace detection enabled) reports
  `managed`, and any existing managed `gpg-agent.conf` block does not already target the chosen
  keyring backend (resolved via `builtin_de_keyring_backend` in `lib/pam.sh` for built-in
  desktops and `session_file_keyring` in `lib/sessions.sh` for custom sessions). When `validate_setup_gpg` reports `replace` (a valid `pinentry-program` line outside
  lightXDM's block), Step 4 is skipped with a one-line stdout note naming
  `--setup-gpg <backend> --gpg-replace-pinentry` and leaving `gpg-agent.conf` untouched. Never
  invokes `sudo` itself:
  builds `guided_args=()`,
  runs `main "${guided_args[@]}" --dry-run`, stops on `--guided --dry-run` (`$dry_run == 1`), and
  runs live `main "${guided_args[@]}"` only after explicit `y`/`yes` confirmation.
- **Package & lint:** `/usr/share/lightxdm/lib/guided.sh`; listed in `lint.sh` `scripts=()`.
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

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `run_guided_wizard` | `install_main` (`--guided [--dry-run]`) | Reads `HOME`, `DESKTOP_USER`, `GNUPGHOME`, `GPG_CONF_BEGIN`, `GPG_CONF_END`, `PINENTRY_QT_BIN`, `PINENTRY_GNOME_BIN`; scopes `detected_des`, `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES,LABELS}`, `_PREFLIGHT_DM_AUTOLOGIN_{DM,USER}`, `_PREFLIGHT_DM_SESSION_{DM,ID,ENTRY}`, `SAVED_CHOICES_*` (four unread, `SC2034` standalone), `INSTALL_PENDING_*` (`STARTED` unread, `SC2034` standalone), `SESSION_ENTRY_*` (seven unread, `SC2034` standalone), `shared_login`, `claim_owner`, `claim_pending`, `install_uid`, `OWNER_NOTE` (three unread, `SC2034` standalone), and `SHELL_HOOK_STATUS_*` (`TEXT` unread, `SC2034` standalone) local; calls `run_preflight_checks` (`lib/preflight.sh`), `list_desktop_choices` (`lib/desktops.sh`), `light_locker_target`, `light_locker_note` (`lib/checks.sh`), `session_command_exists`, `suggest_custom_session_id`, `parse_desktop_session_entry`, `session_file_keyring` (`lib/sessions.sh`), `disk_password_problem`, `disk_password_is_on` (`lib/disk-password.sh`), `inspect_shell_hook_status`, `managed_shell_hook_is_current` (`lib/status.sh`), `validate_setup_shell`, `unseen_zdotdir_note` (`lib/shell-hooks.sh`), `builtin_de_keyring_backend` (`lib/pam.sh`), `validate_setup_gpg` (`lib/gpg.sh`), `log`, `doc_path`, `script_cmd` (`lib/common.sh`), `read_install_choices`, `read_install_pending`, `install_de_command`, `saved_install_command` (`lib/choices.sh`), `resolve_desktop_user`, `plan_install_owner` (`lib/owner.sh`), and `main` (`install.sh`) |

### `lib/login-mode.sh` (login-mode switching and privileged system path checks)

- **Variables shared with the caller:** `run_login_mode` reads `main`'s local `shared_login`, and its
  call of `plan_install_owner` writes `main`'s `install_uid`, `shared_login`, `claim_owner` and
  `claim_pending`. `_login_mode_sudo_script` gives `main`'s `owner_lock_fd` to the privileged child as
  standard input (`<&"${owner_lock_fd:-0}"`), so the child inherits the machine-owner lock.
- **Custom paths for a privileged child:** when `_login_mode_has_custom_env` finds a non-default value,
  `_login_mode_sudo_script` passes `MACHINE_OWNER_FILE`, `LOGIN_FILE`, `PAM_KEYRING_STATE`,
  `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR` (as `OVERRIDE_DIR`),
  `DM_STATE_FILE`, `POLKIT_RULE` and `SYSTEMD_RUN_DIR`. A new overridable path that such a child reads
  goes into both functions. The `uninstall.sh --keyring-only --dry-run` calls in `run_login_mode` and
  `configure_password_login` have their own `env` lists of these paths (without `SYSTEMD_RUN_DIR`).
- **Autologin account:** for `--autologin`, `install_main` calls `check_autologin_account` after the
  ownership check and before the preview or `sudo`, with `MACHINE_OWNER_UID` for an established owner
  or `install_uid` for a fresh claim. A full-install preview reports an unusable account with status 0;
  `--login-mode autologin` returns 1 on a failed lookup or a UID mismatch, in a preview too. The
  privileged writer checks the account again on its own.
- **TTY1 without a login option:** `install_main` calls `plan_tty1_login` once the ownership plan stands,
  and its local `tty1_plan` holds the answer. `picture`: this run sets the computer up, or repeats a first
  install that stopped (`first=1` in `install-pending`), and TTY1 has systemd's usual password login, also
  in the files that systemd has not read yet. An `ExecStart` from outside `/usr/lib/systemd/system` counts
  as the user's own command even if it asks for a user name and password. `own` keeps that login and
  `note_unasked_changes` gives the reason in `tty1_reason`. `ask`: a finished setup with the usual
  password login. Empty: an update, `--pam-only`, a login option, another owner, a TTY1 that asks for the
  password of this user already or a finished setup with any other login. `ask_tty1_login` turns `ask`
  into `picture` or nothing before the password is asked, and a claim that comes too late, to another
  account or another run of this one, empties the plan. Only `picture` changes anything: `apply_install`
  runs `enable-autologin.sh --preset-user` as a step of its own after the display managers, which leaves
  the PAM lines of `--no-keyring` and `configure_pam` as they are. A failure there undoes itself and only
  warns.
- **Login PAM authentication:** every password switch, also with `--no-keyring`, needs a login PAM stack
  that authenticates without the keyring hooks. `check_install_login_paths` checks it before the
  install writes to the home or installs packages, `configure_password_login` before it removes
  autologin. A preview reports an unusable stack with status 0 and leaves PAM files it cannot read as
  unknown.
- **Previews:** with `preview == 1`, `preview_install` (`--autologin`), `run_login_mode` and
  `configure_password_login` never run `sudo`: path checks use `use_sudo=0`, and the plan comes from
  `enable-autologin.sh --status`, `uninstall.sh --keyring-only --dry-run` and the preview modes of
  `configure_pam` and `configure_gnome_session_type`.
- **Live order:** `run_login_mode` calls `check_root` and `plan_install_owner 0 0`, needs
  `shared_login == 1`, then calls `authenticate_sudo` and checks the paths again with `use_sudo=1`.
  Its privileged scripts run only through `_login_mode_sudo_script`. A password switch checks paths and
  PAM first, then runs `enable-autologin.sh --disable --require-password` (`--preset-user <user>` for
  `--login-mode preset-user`), and changes the keyring PAM lines last. A switch to autologin gives GNOME's
  block to a renamed owner last: a switch that stops before autologin is on leaves the former login whole,
  and one that stops after it has to run again.
- **Only after `sudo` authentication:** `check_install_login_paths`, `check_install_pam_state_target`,
  `check_login_pam_edit_dirs` and `check_install_directory` call `sudo`. `_login_mode_check_state_target`
  takes `use_sudo` instead: 0 in `fix_inspect_systemd_state` (`lib/repair.sh`) before `sudo`, 1 in
  `run_fix` after it.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_login_mode_has_custom_env` | `_login_mode_sudo_script` | Reads `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`, `SYSTEMD_RUN_DIR` |
| `_login_mode_print_keyring_only_preview` | `run_login_mode`, `configure_password_login` | Reads `SCRIPT_DIR`, `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, and `POLKIT_RULE`. Runs `uninstall.sh --keyring-only --dry-run` and calls `script_cmd` (`lib/common.sh`). On failure, prints the command output to stderr and returns 1. |
| `_login_mode_keyring_only` | `configure_password_login` | Reads `SCRIPT_DIR`; calls `_login_mode_sudo_script` |
| `_login_mode_move_gnome_block` | `run_login_mode` (`autologin`, live and preview) | Reads `LOGIN_FILE`; scopes `SAVED_CHOICES_*` and `GNOME_PAM_*` local (only `SAVED_CHOICES_DE` and `GNOME_PAM_STATUS_ID` read, `SC2034` standalone); calls `read_install_choices` (`lib/choices.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), `needs_gnome_session_type`, `read_pam_file`, `pam_path_needs_sudo` and `configure_gnome_session_type` (`lib/pam.sh`) |
| `_login_mode_sudo_script` | `_login_mode_keyring_only`, `run_login_mode`, `configure_password_login`, `enable_autologin` (`lib/login-mode.sh`), `ask_update_owner` (`lib/owner.sh`), `apply_install` (`install.sh`, `--update` and the picture of a first install), `apply_disk_password` (`lib/disk-password.sh`) (`tests/cases/login.sh` and `tests/cases/uninstall.sh` override after sourcing `install.sh`) | Reads `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`, `DM_STATE_FILE`, `POLKIT_RULE`, `SYSTEMD_RUN_DIR`, `INITCPIO_ROOT`, `MKINITCPIO_*`, `KERNEL_MODULES_DIR`, `KERNEL_CMDLINE_FILE`, `SESSION_ROOT`, `PAM_VENDOR_DIR`, `DISK_PASSWORD_RESULT_FILE`, and `main`'s `owner_lock_fd` (via `${owner_lock_fd:-0}`); calls `_login_mode_has_custom_env` |
| `check_autologin_account` | `install_main` (`install.sh`), `run_login_mode` | None (takes target username and expected owner UID; calls `autologin_account_problem` and `log` in `lib/common.sh`) |
| `enable_autologin` | `apply_install` (`install.sh`), `tests/cases/uninstall.sh` (`tests/run.sh` and `tests/cases/update-and-pam-only.sh` override it after sourcing `install.sh`) | Reads `SCRIPT_DIR`; calls `_login_mode_sudo_script`, `log` (`lib/common.sh`) |
| `_lm_test_path` | `check_install_directory`, `check_login_pam_edit_dirs`, `_login_mode_check_dropin_paths`, `_login_mode_check_state_target`, `run_login_mode`, `check_install_pam_state_target` | None |
| `check_install_directory` | `check_login_pam_edit_dirs`, `_login_mode_check_dropin_paths`, `check_install_pam_state_target` | None (calls `_lm_test_path`, `log` in `lib/common.sh`) |
| `check_login_pam_edit_dirs` | `install_main` (`install.sh`), `check_install_login_paths`, `configure_password_login`, `configure_gnome_session_type` (`lib/pam.sh`) | Reads `LOGIN_FILE`; calls `_lm_test_path`, `check_install_directory` |
| `_login_mode_check_dropin_paths` | `preview_install` (`install.sh`), `run_login_mode`, `check_password_login_paths`, `check_install_login_paths` | Reads `AUTOLOGIN_DROPIN_DIR`; calls `normalize_dir_path` (`lib/sessions.sh`), `_lm_test_path`, `check_install_directory`, `log` (`lib/common.sh`) |
| `_login_mode_check_state_target` | `check_password_login_paths`, `fix_inspect_systemd_state` and `run_fix` (`lib/repair.sh`) | None (calls `_lm_test_path`, `log` in `lib/common.sh`) |
| `_resolve_password_keyring_backend` | `run_login_mode` (`lib/login-mode.sh`), `install_main` (`install.sh`, `--pam-only` and live install) | Reads `PAM_KEYRING_STATE`, `LOGIN_FILE`; scopes `SAVED_CHOICES_*` local (`NO_PACKAGES`, `PACKAGES` unread, `SC2034` standalone); calls `builtin_de_keyring_backend`, `read_pam_state_file`, `read_pam_file` (`lib/pam.sh`), `read_install_choices` (`lib/choices.sh`) and `pam_has_keyring_rule` (`lib/common.sh`) |
| `preview_autologin_dropins` | `preview_install` (`install.sh`, `--autologin`), `run_login_mode`, `preview_preset_user` (with the label of the preset user) | Reads `AUTOLOGIN_DROPIN_DIR`; calls `is_legacy_autologin_override` and `is_lightxdm_prompt_dropin` (`lib/common.sh`) |
| `run_login_mode` | `run_install_mode` (`install.sh`, `--login-mode password\|preset-user\|autologin`) | Reads `SCRIPT_DIR`, `MACHINE_OWNER_UID` (`lib/common.sh`), `PAM_KEYRING_STATE`, `AUTOLOGIN_DROPIN_DIR`, `DESKTOP_USER`, `OWNER_NOTE`, and `main`'s `shared_login` (`SC2154` standalone; plus `plan_install_owner` locals); scopes `SAVED_CHOICES_*` local (`NO_PACKAGES`, `PACKAGES` unread, `SC2034` standalone); carries `SC2016`; calls `_login_mode_print_keyring_only_preview`, `_login_mode_move_gnome_block`, `lib/common.sh`, `lib/sessions.sh` (`xinitrc_template`, `builtin_de_ids`, `is_builtin_de_id`, `is_valid_de_id`), `lib/pam.sh` (`builtin_de_keyring_backend`, `needs_gnome_session_type`, `configure_gnome_session_type`), `lib/choices.sh` (`install_choices_file`, `check_install_choices_path`, `read_install_choices`, `update_install_choices_keyring`, `saved_install_de`), `lib/owner.sh` (`plan_install_owner`) and `install.sh` helpers (`authenticate_sudo`) |
| `check_password_login_paths` | `run_login_mode`, `check_install_login_paths`, `configure_password_login` | Reads `SCRIPT_DIR`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`; calls `_login_mode_check_dropin_paths`, `_login_mode_check_state_target`, `needs_gnome_session_type` (`lib/pam.sh`) |
| `check_install_login_paths` | `install_main` (`install.sh`), `tests/cases/state-and-owner.sh` | Reads `PAM_KEYRING_STATE`; scopes `module`, `auth_line`, `session_line`, `backend` (`SC2034` standalone), `removals`, `additions` local for `select_keyring_pam_rules`/`plan_keyring_pam_edits`; calls `_login_mode_check_dropin_paths`, `check_password_login_paths`, `check_install_pam_state_target`, `check_login_pam_edit_dirs`, and `require_login_pam_file`, `check_login_pam_auth`, `select_keyring_pam_rules`, `plan_keyring_pam_edits`, `backup_login_pam_file`, `configure_gnome_session_type` (`lib/pam.sh`) |
| `check_install_pam_state_target` | `install_main` (`install.sh`), `check_install_login_paths`, `configure_gnome_session_type` (`lib/pam.sh`) | None (calls `check_state_file_parents` in `lib/common.sh`, `check_install_directory`, `_lm_test_path`, `log`) |
| `preview_password_getty` | `configure_password_login` (preview) | Reads `SCRIPT_DIR`, `LOGIN_FILE`, `AUTOLOGIN_DROPIN_DIR`; runs `enable-autologin.sh --status`, and `verify_tty1_login` (`enable-autologin.sh`) in a child shell unless systemd needs a reload; carries `SC2016`; calls `is_legacy_autologin_override`, `is_lightxdm_prompt_dropin`, `dropin_preset_user`, `tty1_login_dropin` (`lib/common.sh`), `autologin_note_needs_root` (`lib/status.sh`) |
| `ask_tty1_picture` | `run_login_mode` (`preset-user` without `--picture`, on a terminal) | Writes caller-local `picture`; calls `log` |
| `unusual_tty1_login` | `plan_tty1_login`, `status_reproduce_args` (`lib/status.sh`) | Reads `SCRIPT_DIR`, `AUTOLOGIN_DROPIN_DIR`, `LOGIN_FILE`, `SYSTEMD_UNIT_DIRS`, `SYSTEMD_DEFAULT_UNIT_DIRS`. Runs `verify_tty1_login` (`enable-autologin.sh`) in a child shell (`SC2016`) and checks the disk too when systemd needs a reload. Uses `system_is_offline` (`lib/common.sh`) and `show_tty1_unit_on_disk --source` (`enable-autologin.sh`) to find the file that sets the command |
| `plan_tty1_login` | `install_main` (`install.sh`) | Reads `UPDATE_RUN` and `install_main`'s `real_user`, `install_login`, `pam_only`, `shared_login`, `claim_owner`, `claim_pending`; writes its `tty1_plan` and `tty1_reason` (`SC2034`, `SC2154` standalone); calls `unusual_tty1_login` and `first_install_stopped` (`lib/choices.sh`) |
| `ask_tty1_login` | `install_main` (`install.sh`, live, before the password) | Reads `install_main`'s `real_user` and `non_interactive`; writes its `tty1_plan` (`SC2154` standalone) |
| `preview_preset_user` | `configure_password_login` (preview with a picture), `preview_install` (`install.sh`, first install) | Reads `MACHINE_OWNER_FILE` (`lib/common.sh`), `AUTOLOGIN_DROPIN_DIR`; calls `preview_autologin_dropins` |
| `configure_password_login` | `run_login_mode` (`lib/login-mode.sh`), `preview_install` and `apply_install` (`install.sh`, `--password-login`) | Reads `SCRIPT_DIR`, `MACHINE_OWNER_FILE` (`lib/common.sh`), `LOGIN_FILE`, `PAM_KEYRING_STATE`, `GNOME_SESSION_TYPE_DEST`, `AUTOLOGIN_DROPIN_DIR`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`, `GNOME_PAM_STATUS_ID`, `GNOME_PAM_STATUS_MSG`, `GNOME_PAM_REQUIRED` (`GNOME_PAM_REQUIRED` unread, `SC2034` standalone), `module`, `auth_line`, `session_line`, `backend` (`SC2034` standalone), `removals`, `additions` local; calls `log`, `preview_tty1_picture` (`lib/common.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), `preview_password_getty`, `preview_autologin_dropins`, `check_password_login_paths`, `check_login_pam_edit_dirs`, `_login_mode_print_keyring_only_preview`, `_login_mode_sudo_script`, `_login_mode_keyring_only`, and `inspect_login_pam_path`, `configure_pam`, `require_login_pam_file`, `needs_gnome_session_type`, `check_login_pam_auth`, `ensure_safe_state_dir`, `read_pam_file`, `backup_login_pam_file`, `select_keyring_pam_rules`, `plan_keyring_pam_edits` (`lib/pam.sh`) |

### `lib/desktops.sh` (desktop detection, selection menus and package management)

- **Variables:** `PACMAN_DB_DIR` (default `/var/lib/pacman`) overrides the database path in
  `pacman_sync_db_stale`; `UPDATE_RUN` is read as `${UPDATE_RUN:-0}`. `RECORDED_PACKAGES` is a global:
  `apply_install` initialises it and passes it to `save_install_choices`, `install_packages` and
  `update_packages` fill it, and `update_packages` keeps recorded keyring packages in it on a
  `--no-keyring` update.
- `resolve_package_groups` rewrites the caller's array named in `$1` through the nameref `targets`
  (callers pass `todo`, `group` and `added`). pacman counts a group as missing even when
  all its members are installed, so `preview_packages` asks for each such group once more.
- **Privileges:** only `install_packages` and `update_packages` (`sudo pacman -S --needed --noconfirm`)
  and `keep_x_server` (`sudo pacman -D --asexplicit`) run `sudo`, on live runs after `install_main`
  authenticated. All other functions are read-only. The menus return 2 on Quit and 1 on EOF or error.
- **One list of desktops:** `list_desktop_choices` builds the Step 1 menu of `run_guided_wizard` and the
  menu of the typed install. `select_de_from_menu` prints a desktop id, or for a ready session the
  options `--install-session <path>` and `--wayland`, one per line, which `install_main` runs itself with.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `check_package_dependencies` | `detect_de`, `missing_packages`, `resolve_package_groups`, `update_package_plan` | None |
| `detect_de` | `resolve_install_desktop` and `install_main` (`install.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `run_preflight_checks` (`lib/preflight.sh`), `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh` (`tests/run.sh`, `tests/cases/{sessions,uninstall}.sh` also override after sourcing `install.sh`) | None (calls `check_package_dependencies`) |
| `list_desktop_choices` | `select_de_from_menu`, `run_guided_wizard` (`lib/guided.sh`) | Reads caller-local `detected_des`, `_CUSTOM_SESSION_{ENTRIES,TYPES,NAMES}` and, in the guided setup, `_PREFLIGHT_DM_SESSION_{DM,ID,ENTRY}`; writes caller-local `builtin_ids`, `builtin_descs`, `menu_kinds`, `menu_values`, `menu_types`, `menu_labels` |
| `select_de_from_menu` | `prompt_de_selection`, `prompt_detected_de_selection` | None (scopes `PS3`, `_CUSTOM_SESSION_*` and the variables of `list_desktop_choices` local; reads `REPLY`; calls `list_desktop_choices`, `collect_ready_custom_sessions` (`lib/sessions.sh`) and `log` in `lib/common.sh`) |
| `prompt_de_selection` | `resolve_install_desktop` (`install.sh`), `tests/run.sh`, `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh` (`tests/run.sh` also overrides in `run_main_with_stubs`) | None (calls `select_de_from_menu` and `log` in `lib/common.sh`) |
| `prompt_detected_de_selection` | `resolve_install_desktop` (`install.sh`), `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh` (`tests/run.sh` overrides in `run_main_with_stubs`) | None (calls `select_de_from_menu` and `log` in `lib/common.sh`) |
| `list_packages` | `install_packages`, `preview_packages`, `update_packages` (`lib/desktops.sh`), `preview_install` and `run_install_mode` (`install.sh`, `--list-packages`), `tests/run.sh`, `tests/qemu-arch.sh`, `tests/cases/cli.sh`, `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/update-and-pam-only.sh`, `tests/cases/state-and-owner.sh` | None (calls `log` in `lib/common.sh`) |
| `pacman_sync_db_stale` | `install_packages`, `update_packages`, `run_preflight_checks` (`lib/preflight.sh`) | Reads `PACMAN_DB_DIR` |
| `missing_packages` | `install_packages`, `preview_packages` | Writes caller array via nameref `unsatisfied` (`$1`); calls `check_package_dependencies` |
| `resolve_package_groups` | `install_packages`, `preview_packages`, `update_package_plan` | Reads and writes caller array via nameref `targets` (`$1`); calls `check_package_dependencies` |
| `keep_x_server` | `install_packages`, `keep_custom_x_server`, `preview_install` (`install.sh`, preview) | Reads `shared_login` and `UPDATE_RUN`; calls `log` and `update_note` (`lib/common.sh`). An account other than the owner's gets the command, and only from an install |
| `keep_custom_x_server` | `preview_install` and `apply_install` (`install.sh`), where no package list is used | None (calls `keep_x_server` for a custom id with an X11 template, and `is_builtin_de_id` in `lib/sessions.sh`) |
| `preview_packages` | `preview_install` (`install.sh`) | None (calls `list_packages`, `missing_packages`, `resolve_package_groups`) |
| `install_packages` | `apply_install` (`install.sh`), `tests/run.sh`, `tests/docker-arch.sh`, `tests/cases/sessions.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/update-and-pam-only.sh`, `tests/cases/uninstall.sh` (`tests/run.sh`, `tests/cases/{login,sessions,uninstall}.sh` also override after sourcing `install.sh`) | Reads `UPDATE_RUN`; writes `RECORDED_PACKAGES`; calls `list_packages`, `keep_x_server`, `update_packages`, `missing_packages`, `resolve_package_groups`, `pacman_sync_db_stale`, `log` (`lib/common.sh`) |
| `update_package_plan` | `update_packages` (`lib/desktops.sh`), `preview_install` (`install.sh`), `tests/cases/state-and-owner.sh` | None directly (reads `HOME`/`XDG_STATE_HOME` via `install_choices_file`; calls `install_choices_file` and `install_choices_readable` in `lib/choices.sh`, `check_package_dependencies`, `resolve_package_groups`) |
| `update_packages` | `install_packages` | Reads and writes `RECORDED_PACKAGES`; calls `update_package_plan`, `list_packages`, `pacman_sync_db_stale`, `install_choices_file` and `install_choices_readable` (`lib/choices.sh`), `log` (`lib/common.sh`) |

### `lib/dotfiles.sh` (user state, dotfile preservation, installation and pending updates)

- **`UPDATE_RUN`:** a global that `start_update_run` or `install_main` sets. `run_recover` and `run_fix`
  (`lib/repair.sh`) scope `local UPDATE_RUN=0`, so recovery and repair overwrite files instead of
  writing `*.lightxdm-new`.
- **`package_update_left`:** a local of `renew_after_package_update`. While it is set, `copy_dotfile` renews only what
  `package_update_renews` allows, and writes no `*.lightxdm-new`.
- **Caller arrays:** `read_record_lines` fills the caller's array named in `$2` (`mapfile -t "$2"`), and
  `dotfile_update_targets` fills the caller's array named in `$1` (nameref `result`).
- **Privileges:** the module never runs `sudo`. `run_dotfile_updates` refuses `EUID` 0 for live actions
  other than `diff`.
- **Writes:** with `preview == 1` nothing is written. Live runs keep a pre-existing file that is no bundled template as
  `*.lightxdm.bak` or mark its absence with `*.lightxdm.absent`, save post-install edits as
  `*.lightxdm-edited*`, write pending `--update` copies to `*.lightxdm-new`, record hashes in
  `installed-dotfiles`, and check Bash syntax before adopting an update. Adoption also requires a command
  in `~/.xinitrc.lightxdm-new` and `~/.wayland-session.lightxdm-new` before previewing or preserving the current launcher.
  `~/.lightxdm-state-home` stays `0600` as `mktemp` creates it. An update writes a file only when its text or mode
  differs from the template, and the record only for a new checksum.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `save_edited_dotfile_copy` | `preserve_dotfile`, `save_edited_pending_dotfile`, `update_dotfile`, `preserve_pending_dotfile`, `init_xinitrc_template` (`lib/sessions.sh`) | None directly (copies `$1` with mode and timestamps preserved to the next unused `*.lightxdm-edited*` path, or only prints that path with `$2` = `1`; calls `log` in `lib/common.sh`) |
| `preserve_dotfile` | `update_dotfile`, `copy_dotfile`, `copy_dotfiles` | None directly (calls `save_edited_dotfile_copy`, `recorded_dotfile_sum`, `is_last_start_script`, and `home_target_parent_is_safe`, `check_dotfile_copyable`, `_home_relpath` in `lib/paths.sh`, and `is_past_lightxdm_template`, `log` in `lib/common.sh`) |
| `user_state_file` | `recent_launch_attempts_count`, `dotfile_record_file`, `install_choices_file`, `install_pending_file` (`lib/choices.sh`), `clear_launch_attempt_counters` (`lib/repair.sh`), `shell_hook_record_file` (`lib/shell-hooks.sh`), `last_good_login` (`lib/package-changes.sh`), `tests/cases/home-files.sh` | Reads `XDG_STATE_HOME`, `HOME` |
| `runtime_attempts_file` | `recent_launch_attempts_count`, `clear_launch_attempt_counters` (`lib/repair.sh`) | Reads `XDG_RUNTIME_DIR`, `HOME` |
| `crash_window_seconds` | `recent_launch_attempts_count`, `status_collect_tty1` (`lib/status.sh`), `run_session_log` and `doctor_check_autostart` (`lib/doctor.sh`) | Reads `HOME`; calls `home_target_parent_is_safe` (`lib/paths.sh`) |
| `recent_launch_attempts_count` | `status_collect_tty1` (`lib/status.sh`), `doctor_check_autostart` (`lib/doctor.sh`), `fix_inspect_home_dotfiles` (`lib/repair.sh`) | None directly (calls `crash_window_seconds`, `user_state_file`, `runtime_attempts_file`, and `state_path_is_safe` (`lib/paths.sh`)) |
| `kernel_autostart_skipped` | `status_collect_tty1` (`lib/status.sh`), `doctor_check_autostart` (`lib/doctor.sh`), `run_resume_autostart` (`lib/repair.sh`), `start_locked_problem` (`lib/start-locked.sh`) | Reads `KERNEL_CMDLINE_FILE` (default `/proc/cmdline`) |
| `remember_state_home` | `record_dotfile`, `save_install_choices`, `write_install_pending` (`lib/choices.sh`), `record_shell_hook` (`lib/shell-hooks.sh`) | Reads `HOME`; calls `log` (`lib/common.sh`) |
| `read_state_home` | `renew_after_package_update`, `lib/login-check.sh` (indirect, child) | Sets `XDG_STATE_HOME` from `$HOME/.lightxdm-state-home` when it is a regular file owned by the account. Ignores links and checks the saved path with `install_choices_file` (`lib/choices.sh`). |
| `ensure_user_state_dir` | `record_dotfile`, `save_install_choices`, `write_install_pending` (`lib/choices.sh`), `record_shell_hook` (`lib/shell-hooks.sh`) | None |
| `dotfile_record_file` | `recorded_dotfile_sum`, `record_dotfile`, `update_dotfile`, `copy_dotfile`, `run_dotfile_updates`, `renew_after_package_update` (`lib/dotfiles.sh`), `preview_install` (`install.sh`), `doctor_check_dotfiles` (`lib/doctor.sh`), `run_recover`, `fix_inspect_home_paths` (`lib/repair.sh`) | None (wraps `user_state_file`) |
| `recorded_dotfile_sum` | `record_dotfile`, `preserve_dotfile`, `dotfile_template_seen`, `is_last_start_script`, `dotfile_installed_before`, `dotfile_match_state`, `dotfile_update_needs_preservation`, `init_template_command` (`lib/sessions.sh`), `tests/cases/update-and-pam-only.sh` | None directly (calls `dotfile_record_file`, and `_home_relpath`, `state_path_is_safe` in `lib/paths.sh`) |
| `holds_template_text` | `is_last_start_script`, `save_edited_pending_dotfile`, `run_dotfile_updates`, `init_template_command` (`lib/sessions.sh`) | Reads `HOME`; calls `is_past_lightxdm_template` (`lib/common.sh`); 0 when the file `$1` equals a script that lightXDM ships or shipped for the home path `$2`, or a session template in `~/.config/lightxdm` |
| `start_script_de` | `is_last_start_script`, `init_template_command` (`lib/sessions.sh`), `tty1_started_desktop` (`lib/doctor.sh`), `package_update_renews` | None; prints the name in the last `export DESKTOP_SESSION=` line of `$1` |
| `is_last_start_script` | `preserve_dotfile`, `update_dotfile`, `dotfile_update_needs_preservation`, `init_xinitrc_template` (`lib/sessions.sh`) | Reads `HOME`; calls `recorded_dotfile_sum`, `holds_template_text`, `start_script_de`, `_home_relpath` (`lib/paths.sh`) and `saved_install_de` (`lib/choices.sh`). Returns 0 when `$1` is `~/.xinitrc` or `~/.wayland-session`, equals its record, no template and no saved copy (`*.lightxdm.bak`, `*.lightxdm-edited*`) holds its text, and the saved desktop (if any) has no matching template. Scripts match if they name the same desktop or if neither names one and all text after their last `exec` is the same. A trailing comment is ignored only when both texts are one line without quotes or backslashes |
| `read_record_lines` | `record_dotfile`, `record_shell_hook` (`lib/shell-hooks.sh`) | Writes caller array named in `$2` (`mapfile -t "$2"`) |
| `record_dotfile` | `update_dotfile`, `copy_dotfile`, `run_dotfile_updates`, `tests/cases/home-files.sh`, `tests/cases/state-and-owner.sh` | None directly (calls `dotfile_record_file`, `read_record_lines`, `ensure_user_state_dir`, `remember_state_home`, and `_home_relpath`, `state_path_is_safe` in `lib/paths.sh`) |
| `dotfile_installed_before` | `update_dotfile`, `package_update_renews` | None directly (calls `recorded_dotfile_sum`, and `home_target_parent_is_safe` in `lib/paths.sh`) |
| `dotfile_match_state` | `dotfile_unchanged`, `package_update_renews`, `inspect_dotfile_status` (`lib/status.sh`) | None directly (calls `recorded_dotfile_sum`, and `_home_relpath` in `lib/paths.sh`, and `is_past_lightxdm_template` in `lib/common.sh`) |
| `dotfile_unchanged` | `update_dotfile`, `doctor_check_session` (`lib/doctor.sh`), `tests/cases/diagnostics-paths.sh` | None directly (calls `dotfile_match_state`, and `home_target_parent_is_safe` in `lib/paths.sh`) |
| `write_dotfile` | `update_dotfile`, `copy_dotfile`, `run_dotfile_updates` | None directly (calls `log` in `lib/common.sh`); writes beside the target and renames, removes the `*.lightxdm.absent` marker named in `$4` when that fails |
| `save_edited_pending_dotfile` | `remove_pending_dotfile`, `update_dotfile`, `run_dotfile_updates` | None directly (calls `holds_template_text`, `save_edited_dotfile_copy`, and `log` in `lib/common.sh`, `check_dotfile_copyable`, `_home_relpath` in `lib/paths.sh`) |
| `remove_pending_dotfile` | `update_dotfile`, `copy_dotfile`, `copy_dotfiles`, `run_recover` (`lib/repair.sh`) | None directly (calls `save_edited_pending_dotfile`, and `log` in `lib/common.sh`) |
| `dotfile_template_seen` | `update_dotfile`, `package_update_renews` | None directly (calls `recorded_dotfile_sum`) |
| `update_dotfile` | `copy_dotfile` | None directly (calls `update_note` and `log` in `lib/common.sh`, `dotfile_template_seen`, `dotfile_installed_before`, `dotfile_unchanged`, `is_last_start_script`, `preserve_dotfile`, `save_edited_dotfile_copy`, `save_edited_pending_dotfile`, `remove_pending_dotfile`, `write_dotfile`, `record_dotfile`, `dotfile_record_file`, and `home_target_parent_is_safe`, `check_dotfile_copyable`, `check_dotfile_dir_writable` in `lib/paths.sh`) |
| `package_update_renews` | `copy_dotfile` | Reads `SCRIPT_DIR` and writes the locals `package_update_due` and `package_update_left` of `renew_after_package_update`. Calls `dotfile_installed_before`, `dotfile_match_state`, `dotfile_template_seen`, `start_script_de`, `home_target_parent_is_safe`, `_home_relpath` and `is_past_lightxdm_template`. |
| `renew_after_package_update` (with nested `_look_for_older_login_files`) | `lib/package-update.sh` (indirect, outside a function) | Reads `HOME` and scopes `UPDATE_RUN`, `package_update_due`, `package_update_left` local. Calls `read_state_home` and sets `XDG_CONFIG_HOME` from the install record. Exits with 64 to 67. Calls `copy_dotfiles`, `dotfile_record_file`, and `check_home_dir_safe` (`lib/paths.sh`), `install_choices_file`, `check_install_choices_path`, `install_pending_file`, `saved_install_de` (`lib/choices.sh`), `xinitrc_template`, `check_template_syntax`, `check_session_commands` (`lib/sessions.sh`), `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`) |
| `copy_dotfile` | `copy_gpg_dotfiles`, `copy_dotfiles`, `tests/cases/diagnostics-paths.sh`, `tests/cases/update-and-pam-only.sh`, `tests/cases/state-and-owner.sh` | Reads `UPDATE_RUN`, `package_update_left`; calls `package_update_renews`, `update_dotfile`, `preserve_dotfile`, `write_dotfile`, `remove_pending_dotfile`, `record_dotfile`, `dotfile_record_file`, and `home_target_parent_is_safe`, `check_dotfile_copyable` (`lib/paths.sh`), `log` (`lib/common.sh`) |
| `gpg_autostart_file` | `dotfile_update_targets`, `copy_dotfiles`, `run_dotfile_updates`, `status_collect_dotfiles` (`lib/status.sh`), `doctor_check_dotfiles` (`lib/doctor.sh`), `run_recover` and `fix_inspect_home_paths` (`lib/repair.sh`) | Reads `XDG_CONFIG_HOME`, `HOME`; calls `_normalize_abs_dir_path` (`install.sh`), `log` (`lib/common.sh`) |
| `dotfile_update_targets` | `run_dotfile_updates`, `doctor_check_dotfiles` (`lib/doctor.sh`), `run_recover` (`lib/repair.sh`) | Reads `XDG_CONFIG_HOME`; writes caller array via nameref `result` (`$1`); calls `gpg_autostart_file`, and `home_target_parent_is_safe` (`lib/paths.sh`) |
| `gpg_helper_file` | `copy_dotfiles`, `status_collect_dotfiles` (`lib/status.sh`), `doctor_check_dotfiles` (`lib/doctor.sh`), `run_recover` and `fix_inspect_home_dotfiles` (`lib/repair.sh`) | Reads `HOME` |
| `copy_gpg_dotfiles` | `copy_dotfiles`, `fix_apply_home` and `fix_print_plan` (`lib/repair.sh`) | Reads `SCRIPT_DIR`; calls `copy_dotfile` |
| `session_launcher_mode` | `copy_dotfiles`, `fix_apply_home` (`lib/repair.sh`) | Returns `755` for a bundled template or uses `start_file_mode` for a home template |
| `start_file_mode` | `session_launcher_mode`, `run_dotfile_updates`, `init_template_command` (`lib/sessions.sh`) | None directly; prints `700` when `stat` shows that `$1` gives group and others nothing, else `755` |
| `copy_dotfiles` | `preview_install` and `apply_install` (`install.sh`), `renew_after_package_update` (`lib/dotfiles.sh`), `run_recover` (`lib/repair.sh`), `tests/cases/install-options.sh`, `tests/cases/packages.sh`, `tests/cases/sessions.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh`, `tests/cases/update-and-pam-only.sh` (`tests/run.sh`, `tests/cases/{install-options,login,packages,sessions,templates-and-keyring,uninstall}.sh` also override after sourcing `install.sh`) | Reads `HOME`, `SCRIPT_DIR`, `UPDATE_RUN`; calls `gpg_autostart_file`, `gpg_helper_file`, `session_launcher_mode`, `copy_dotfile`, `copy_gpg_dotfiles`, `preserve_dotfile`, `remove_pending_dotfile`, `xinitrc_template` (`lib/sessions.sh`), `check_dotfile_copyable` (`lib/paths.sh`), `log` (`lib/common.sh`) |
| `dotfile_update_needs_preservation` | `preserve_pending_dotfile`, `run_dotfile_updates` | None directly (calls `recorded_dotfile_sum`, `is_last_start_script`, `_home_relpath` in `lib/paths.sh`, and `is_past_lightxdm_template` in `lib/common.sh`) |
| `preserve_pending_dotfile` | `run_dotfile_updates` | None directly (calls `dotfile_update_needs_preservation`, `save_edited_dotfile_copy`, `home_target_parent_is_safe` and `check_dotfile_copyable` in `lib/paths.sh`, and `log` in `lib/common.sh`) |
| `run_dotfile_updates` (with nested `_print_dotfile_update_diff`, `_adopt_dotfile_update`, `_dismiss_dotfile_update`) | `run_install_mode` (`install.sh`, `--dotfile-updates <action> [--dry-run]`), `install_main` (`install.sh`, `--update --dotfile-updates <action> [--dry-run]`), `tests/cases/home-files.sh`, `tests/cases/install-options.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/update-and-pam-only.sh` | Reads `HOME`, `EUID`; calls `gpg_autostart_file`, `dotfile_update_targets`, `start_file_mode`, `dotfile_update_needs_preservation`, `preserve_pending_dotfile`, `save_edited_pending_dotfile`, `write_dotfile`, `dotfile_record_file`, `holds_template_text`, `record_dotfile`, `check_template_syntax` and `check_session_commands` (`lib/sessions.sh`), `home_target_parent_is_safe`, `state_path_is_safe`, `_home_relpath`, `check_dotfile_copyable`, `check_dotfile_dir_writable` (`lib/paths.sh`), `log` (`lib/common.sh`) |

### `lib/pam.sh` (PAM keyring rules, backups and GNOME TTY1 session-type configuration)

- **Constants:** `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`,
  `PAM_GNOME_KEYRING_SESSION`, `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE` and
  `GNOME_PAM_ENV_LINE` stay `readonly` at top level in `install.sh`. `LIGHTXDM_KEYRING_LINES`, the three
  `GNOME_PAM_*` lines and `GNOME_SESSION_TYPE_DEST` must have identical `readonly NAME=` declarations in
  `install.sh` and `uninstall.sh`: `tests/cases/sessions.sh` Case 56 compares them with `sed`. The two auth
  lines use `[default=ignore]`: with `optional`, the keyring module's success would let a login in when no
  other rule decides. Every line a release ever wrote stays in `LIGHTXDM_KEYRING_LINES`, so an install
  replaces it and an uninstall removes it.
- **Environment overrides:** `SESSION_ROOT` and `PAM_VENDOR_DIR`.
- **Variables it reads:** the globals `UPDATE_RUN`, `UPDATE_RESTORE_PAM` and `UPDATE_LOGIN_SUM`, and the
  caller's locals `PREVIEW_INSTALLS_PACKAGES` (`preview_install`), `installing_template`
  (`preview_install`, `install_main`) and `INSTALL_SESSION_GNOME_TEMPLATE` (`install_main`; set by
  `prepare_install_session` in `lib/sessions.sh`).
- **Locals the caller declares first:** `LOGIN_PATH_STATE` and `LOGIN_PATH_REASON` for
  `inspect_login_pam_path`; `backend`, `module`, `auth_line` and `session_line` for
  `select_keyring_pam_rules`; `removals` and `additions` for `plan_keyring_pam_edits`; the
  `SAVED_CHOICES_*` set for `read_install_choices`.
- **Privileges:** with `preview == 1` no function invokes `sudo`; plans print `unknown (needs root)` or
  `missing (installation would stop)`. `require_login_pam_file`, `backup_login_pam_file`,
  `ensure_safe_state_dir`, `publish_pam_state_file`, `adopt_legacy_pam_backup`,
  `write_keyring_pam_lines` and `configure_gnome_session_type ... --check` run only after `sudo`
  authentication (`install_main`, `lib/login-mode.sh`, `lib/repair.sh`).
- For `--take-pacnew`, `login_pacnew_takeover_check` compares the stripped login with the backup or
  recorded base. For a backup match alone, it refuses an active module or include target missing
  from the `.pacnew`, except for the keyring module it will restore. On success it prints the SHA-256
  of the original snapshot (`login_tmp`) on live runs and nothing in preview. On refusal it prints
  a diff (status 1) or a reason (status 2).
  With neither `--keyring` nor `--no-keyring` typed, `install_main` runs it for the saved desktop as
  `--no-keyring` while keyring unlock is off (`keyring_off_opt`), before the path checks and in the
  preview too.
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
  `take_pacnew_exit` is the EXIT hook (HUP, INT and TERM exit through it, and it ignores them): on a
  failure or signal from the rename of the rollback copy until stage 3 (when the new login file stays
  in place even if `.pacnew` removal is interrupted), `take_pacnew_restore` puts the rollback copy
  back at `$LOGIN_FILE` (from the start of the replacement on), puts back or removes each record, and
  restores or removes the rollback copy, never touching the `.pacnew`; `take_pacnew_cleanup` then drops a
  staged copy (`TAKE_PACNEW_STAGED`), the kept-aside copy and the private directory. A failed login
  restore keeps this run's rollback copy, and `take_pacnew_keep_prev` keeps the kept-aside earlier copy
  in place and names it.
  Install-choices is user state and is not undone; a rerun takes the same `.pacnew` over again.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `pam_resolve_probe_dir` | `pam_path_needs_sudo`, `inspect_login_pam_path`, `_validate_shell_hook_remove_candidates` (`lib/shell-hooks.sh`), `machine_login_is_fresh` (`lib/owner.sh`) | None |
| `pam_path_needs_sudo` | `walk_pam_login_rules`, `pam_login_problems`, `pam_login_shell_problem`, `require_login_pam_file`, `read_pam_file`, `read_pam_state_file`, `read_pam_backup_file`, `backup_login_pam_file`, `legacy_pam_backup_candidate`, `pam_lines_to_remove`, `configure_gnome_session_type`, `keyring_record_absent`, `login_pacnew_takeover_check` (`lib/pam.sh`), `machine_login_is_fresh` (`lib/owner.sh`), `check_pacnew_rollback_copy` and `install_main` (`install.sh`), `disable_display_managers` (`lib/display-managers.sh`), `login_pacnew_logged` and `saved_install_args` (`lib/choices.sh`), `inspect_gnome_pam_status`, `status_collect_boot` and `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` and `run_doctor` (`lib/doctor.sh`), `inspect_fix_pam_state` and `fix_inspect_systemd_state` (`lib/repair.sh`), `_login_mode_move_gnome_block` (`lib/login-mode.sh`), `disk_password_state`, `pam_key_login_problem`, `preview_disable_disk_password` and `run_disk_password` (`lib/disk-password.sh`), `preview_start_locked` (`lib/start-locked.sh`) | None (calls `pam_resolve_probe_dir`) |
| `inspect_login_pam_path` | `require_login_pam_file`, `configure_pam`, `configure_gnome_session_type`, `login_pacnew_takeover_check`, `saved_install_args` (`lib/choices.sh`), `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `run_preflight_checks` (`lib/preflight.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `configure_password_login` (`lib/login-mode.sh`), `record_and_disable_unit` (`lib/display-managers.sh`) | Reads `LOGIN_FILE`; writes caller-local `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`; calls `pam_resolve_probe_dir` |
| `require_login_pam_file` | `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`), `record_and_disable_unit` (`lib/display-managers.sh`) | Reads `LOGIN_FILE`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` local; calls `inspect_login_pam_path`, `pam_path_needs_sudo`, `log` (`lib/common.sh`) |
| `read_pam_file` | `warn_gnome_needs_owner` and `install_main` (`install.sh`), `warn_old_gnome_auth_line`, `check_login_pam_auth`, `walk_pam_login_rules`, `legacy_pam_backup_candidate`, `pam_lines_to_add`, `pam_lines_to_remove`, `configure_pam`, `skip_keyring_pam`, `login_pacnew_takeover_check` (`lib/pam.sh`), `machine_login_is_fresh` (`lib/owner.sh`), `login_file_replaced_by_package`, `capture_replaced_login_sum` and `saved_install_args` (`lib/choices.sh`), `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `_resolve_password_keyring_backend`, `_login_mode_move_gnome_block` and `configure_password_login` (`lib/login-mode.sh`), `_disk_password_read_login` (`lib/disk-password.sh`) (`tests/cases/pam.sh` overrides after sourcing `install.sh`) | Reads `LOGIN_FILE`, `PAM_PREVIEW_LOGIN_SRC`; calls `pam_path_needs_sudo` |
| `old_gnome_auth_line` | `warn_old_gnome_auth_line`, `doctor_check_pam` (`lib/doctor.sh`), `lib/package-update.sh` (indirect, outside a function) | Reads `LIGHTXDM_KEYRING_LINES`, `PAM_GNOME_KEYRING_AUTH` |
| `warn_old_gnome_auth_line` | `preview_install` and `install_main` (`install.sh`) | Reads `LOGIN_FILE`; calls `old_gnome_auth_line`, `read_pam_file`, `script_cmd` and `log` (`lib/common.sh`) |
| `check_login_pam_auth` | `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`), `record_and_disable_unit` (`lib/display-managers.sh`) | Reads `LOGIN_FILE`; calls `read_pam_file`, `pam_auth_stack_problem` and `log` (`lib/common.sh`) |
| `walk_pam_login_rules` (with nested `_walk_pam_file`) | `pam_passwordless_auth_before_keyring`, `pam_certain_login_rules` | Reads `LOGIN_FILE`, `PAM_VENDOR_DIR`, `SESSION_ROOT`; follows includes in order, caps nesting at ten and emits NUL-separated file, type, control and module fields |
| `pam_control_action` | `pam_passwordless_auth_before_keyring`, `pam_login_problems`, `pam_login_shell_problem` | Writes the action of a PAM control for one return value into the caller variable named in `$1` |
| `pam_certain_login_rules` | `pam_login_problems`, `pam_login_shell_problem` | Passes on the rules of `walk_pam_login_rules` that every login reaches: an earlier rule of the same type can end the stack with its success or jump over some. It counts a jump over the flat list, so one over an included stack leaves out too few rules |
| `pam_passwordless_auth_before_keyring` | `configure_pam`, `doctor_check_pam` (`lib/doctor.sh`), `enable_disk_password_root` and `pam_key_login_problem` (`lib/disk-password.sh`), `start_locked_root` (`lib/start-locked.sh`) | Reads the auth rules through `walk_pam_login_rules` |
| `pam_probe_path` | `walk_pam_login_rules`, `pam_login_problems`, `pam_login_shell_problem` | For the hook, resolves links and checks system file ownership before reads, skipping paths in the owner's home |
| `pam_login_problems` | `lib/login-check.sh` (indirect, outside a function), `doctor_check_pam` (`lib/doctor.sh`) | Reads login rules and module dependencies; prints definite failures with escaped names |
| `pam_login_shell_problem` | `lib/login-check.sh` (indirect, outside a function), `doctor_check_login_hooks` (`lib/doctor.sh`) | Reads login rules and `/etc/shells`; prints definite failures with escaped names |
| `read_pam_state_file` | `install_main` (`install.sh`), `configure_pam`, `login_pacnew_takeover_check`, `login_file_replaced_by_package` and `saved_install_args` (`lib/choices.sh`), `read_gnome_pam_session_type` and `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` (`lib/login-mode.sh`) | None (calls `pam_path_needs_sudo`) |
| `read_pam_backup_file` | `preview_pam_only`, `install_main` and `take_pacnew_restore` (`install.sh`), `backup_login_pam_file`, `pam_lines_to_remove`, `login_pacnew_takeover_check`, `login_file_replaced_by_package` (`lib/choices.sh`) (`tests/cases/pam.sh` overrides after sourcing `install.sh`) | None (calls `pam_path_needs_sudo`) |
| `backup_login_pam_file` | `install_main` (`install.sh`), `configure_pam`, `configure_gnome_session_type`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; calls `legacy_pam_backup_candidate`, `pam_path_needs_sudo`, `read_pam_backup_file`, `log` (`lib/common.sh`) |
| `ensure_safe_state_dir` | `configure_pam`, `configure_gnome_session_type`, `publish_pam_state_file` (`lib/pam.sh`), `record_disabled_unit` and `disable_display_managers` (`lib/display-managers.sh`), `prepare_login_base_record` and `record_login_base` (`lib/choices.sh`), `configure_password_login` (`lib/login-mode.sh`) | None (calls `check_state_file_parents` in `lib/common.sh`) |
| `publish_pam_state_file` (subshell) | `take_pacnew_restore` (`install.sh`), `configure_pam`, `configure_gnome_session_type` (`lib/pam.sh`), `record_login_base` (`lib/choices.sh`) | None (calls `ensure_safe_state_dir`) |
| `legacy_pam_backup_candidate` | `backup_login_pam_file`, `adopt_legacy_pam_backup`, `pam_lines_to_remove`, `configure_pam`, `doctor_check_pam` (`lib/doctor.sh`), `tests/cases/state-and-owner.sh` | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`; carries `SC2016`; calls `pam_path_needs_sudo`, `read_pam_file`, `log` (`lib/common.sh`); passes `-e` patterns (no process substitution) to `grep -Fxq` and fails (logs and returns 1) on status >1 |
| `adopt_legacy_pam_backup` | `configure_pam`, `configure_gnome_session_type`, `apply_disk_password` (`lib/disk-password.sh`) | Reads `LOGIN_FILE`; calls `legacy_pam_backup_candidate`, `log` (`lib/common.sh`) |
| `pam_lines_to_add` | `plan_keyring_pam_edits`, `configure_pam`, `saved_install_args` (`lib/choices.sh`), `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `inspect_fix_pam_state` (`lib/repair.sh`) | Reads `LOGIN_FILE`; calls `read_pam_file`, `pam_has_keyring_rule` and `log` (`lib/common.sh`); builds `-e` exclusion patterns in bash (no process substitution), distinguishes `grep -Fvx` and `pam_has_keyring_rule` statuses 0/1 from operational failure (>1, logging and returning 1 without emitting partial lines) |
| `pam_lines_to_remove` | `plan_keyring_pam_edits`, `keyring_off_remedy` (`lib/doctor.sh`) | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`, `UPDATE_RUN`; calls `pam_path_needs_sudo`, `legacy_pam_backup_candidate`, `read_pam_backup_file`, `read_pam_file`, `log` (`lib/common.sh`); distinguishes `grep -Fxq` statuses 0/1 from operational failure (>1, logging and returning 1 without emitting partial removals) for both `$LOGIN_FILE` and backup comparisons |
| `builtin_de_keyring_backend` | `pam_restore_hint`, `select_keyring_pam_rules` (`lib/pam.sh`), `apply_install` (`install.sh`), `saved_install_args` (`lib/choices.sh`), `doctor_check_pam` (`lib/doctor.sh`), `run_guided_wizard` (`lib/guided.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `_resolve_password_keyring_backend` and `run_login_mode` (`lib/login-mode.sh`) | None |
| `pam_restore_hint` | `preview_pam_only`, `install_main` (`install.sh`), `configure_pam` (`lib/pam.sh`), `run_verify_session` (`lib/verify-session.sh`), `saved_install_args` (`lib/choices.sh`), `doctor_check_pam` (`lib/doctor.sh`), `status_print_prose` (`lib/status.sh`), `tests/cases/install-options.sh` | Reads `GNOME_SESSION_TYPE_DEST` and `MACHINE_OWNER_STATUS_CALLER` (a `secondary` caller gets what `gnome_pam_restore_cmd` prints); calls `builtin_de_keyring_backend` |
| `keyring_off_opt` | `gnome_pam_restore_cmd`, `take_pacnew_preview_opts`, `skip_keyring_pam`, `status_collect_pam` and `status_print_prose` (`lib/status.sh`), `inspect_fix_pam_state` (`lib/repair.sh`), `disk_password_problem` (`lib/disk-password.sh`), `install_main` (`install.sh`) | Scopes `SAVED_CHOICES_*` local for `read_install_choices` (`NO_PACKAGES`, `PACKAGES`, `KEYRING` unread in module, `SC2034` standalone); reads `MACHINE_OWNER_STATUS_CALLER` (for a `secondary` caller the saved choices do not count, and without a regular `LOGIN_FILE` the missing record decides); calls `keyring_unlock_removed`, `keyring_record_absent`, `read_install_choices` (`lib/choices.sh`) |
| `gnome_pam_restore_cmd` | `pam_restore_hint`, `run_verify_session` (`lib/verify-session.sh`), `gnome_pam_transfer_steps` and `inspect_gnome_pam_status` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`) | Reads `MACHINE_OWNER_STATUS_CALLER` (names no desktop for a `secondary` caller, as the owner runs the command and the owner's saved desktop decides); calls `keyring_off_opt` |
| `take_pacnew_preview_opts` | `status_print_prose` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`) | Reads `MACHINE_OWNER_STATUS_CALLER` (a `secondary` caller gets neither ` --de <id>` nor ` --no-keyring`); calls `keyring_off_opt`; both callers pass ` --de <id>` while no desktop is saved (`--doctor` also in an unfinished switch whose saved desktop is gone), with the desktop of an unfinished install when one is recorded |
| `pam_write_failed` | `install_main` (`install.sh`), `configure_pam`, `configure_gnome_session_type` | Reads `LOGIN_FILE`; calls `log` (`lib/common.sh`) |
| `write_keyring_pam_lines` | `configure_pam` | Reads `LOGIN_FILE`; carries `SC2024`; calls `publish_login_pam_file` (`lib/common.sh`) |
| `select_keyring_pam_rules` | `configure_pam`, `login_pacnew_takeover_check`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`, `PAM_GNOME_KEYRING_SESSION`; writes caller-local `backend`, `module`, `auth_line`, `session_line`; calls `builtin_de_keyring_backend` |
| `plan_keyring_pam_edits` | `configure_pam`, `check_install_login_paths` and `configure_password_login` (`lib/login-mode.sh`) | Reads caller-local `module`, `auth_line`, `session_line`; clears caller-local `removals`, `additions` upfront and on failure; propagates nonzero from `pam_lines_to_remove` and `pam_lines_to_add` to preview and live callers |
| `configure_pam` | `preview_pam_only`, `preview_install`, `apply_install` and `install_main` (`install.sh`), `fix_apply_system` and `fix_print_plan` (`lib/repair.sh`), `configure_password_login` (`lib/login-mode.sh`), `tests/docker-arch.sh`, `tests/cases/home-files.sh`, `tests/cases/install-options.sh`, `tests/cases/packages.sh`, `tests/cases/pam.sh`, `tests/cases/sessions.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/uninstall.sh`, `tests/cases/update-and-pam-only.sh` (`tests/run.sh`, `tests/cases/{install-options,login,sessions,uninstall}.sh` also override after sourcing `install.sh`) | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `AUTOLOGIN_DROPIN_DIR`, `SESSION_ROOT`, `PREVIEW_INSTALLS_PACKAGES`, `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM` and `install_main`'s `tty1_reason` (a verified local password command cancels the autologin warning); scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`, `module`, `auth_line`, `session_line`, `backend`, `removals`, `additions` local; writes `install_main`'s `autologin_active` when autologin is on; calls internal PAM helpers, `prepare_login_base_record` and `record_login_base` (`lib/choices.sh`), `dropin_enables_autologin`, `is_legacy_autologin_override`, `pam_has_keyring_rule`, `script_cmd`, `log` (`lib/common.sh`); preserves sudo-free `unknown (needs root)` previews for unreadable backups and fails on status >1 from deferred `--update` `pam_has_keyring_rule` probes |
| `check_active_autologin_dropin` | `configure_pam`, `run_preflight_checks` (`lib/preflight.sh`), `print_install_summary` and `note_unasked_changes` (`install.sh`), `record_and_disable_unit` (`lib/display-managers.sh`), `start_locked_problem` (`lib/start-locked.sh`) | Reads `AUTOLOGIN_DROPIN_DIR`, `LOGIN_FILE`, `SCRIPT_DIR`, `BASH`; writes caller variable named in `$1` (`printf -v`) or stdout; calls `script_cmd` (`lib/common.sh`) |
| `gnome_session_type_block` | `warn_gnome_needs_owner` (`install.sh`), `configure_gnome_session_type`, `inspect_gnome_pam_status` (`lib/status.sh`), `tests/cases/packages.sh` | Reads `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE` |
| `needs_gnome_session_type` | `warn_gnome_needs_owner` and `install_main` (`install.sh`), `configure_gnome_session_type` (`lib/pam.sh`), `run_verify_session` (`lib/verify-session.sh`), `save_install_choices` (`lib/choices.sh`), `inspect_gnome_pam_status` (`lib/status.sh`), `run_login_mode`, `_login_mode_move_gnome_block`, `check_password_login_paths` and `configure_password_login` (`lib/login-mode.sh`), `tests/cases/home-files.sh` | Reads caller-scoped `installing_template`, `INSTALL_SESSION_GNOME_TEMPLATE`, `UPDATE_RUN`, and in its subshell `SAVED_CHOICES_DE`, `SAVED_CHOICES_GNOME_SESSION_TYPE`; scopes `_UWSM_WRAPPED_*` local; calls `starts_gnome_session`, `read_install_choices` (`lib/choices.sh`), `is_builtin_de_id`, `xinitrc_template`, `template_session_exec`, `unwrap_uwsm_start_exec` (`lib/sessions.sh`) |
| `starts_gnome_session` | `needs_gnome_session_type`, `prepare_install_session` (`lib/sessions.sh`) | None (carries `SC2162`) |
| `configure_gnome_session_type` (with nested `block_removed_by_user`, `block_edited_on_update`, `validate_gnome_block`) | `preview_pam_only`, `preview_install`, `apply_install` and `install_main` (`install.sh`), `fix_apply_system` and `fix_print_plan` (`lib/repair.sh`), `run_login_mode`, `_login_mode_move_gnome_block` and `check_install_login_paths` (`lib/login-mode.sh`), `tests/docker-arch.sh`, `tests/cases/cli.sh`, `tests/cases/home-files.sh`, `tests/cases/packages.sh`, `tests/cases/pam.sh`, `tests/cases/state-and-owner.sh`, `tests/cases/templates-and-keyring.sh`, `tests/cases/update-and-pam-only.sh` (`tests/run.sh`, `tests/cases/{install-options,login,packages}.sh` also override after sourcing `install.sh`) | Reads `SCRIPT_DIR`, `LOGIN_FILE`, `GNOME_SESSION_TYPE_DEST`, `PAM_LOGIN_BASE_STATE`, `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM`; scopes `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` local; carries `SC2024`; calls internal PAM helpers, `prepare_login_base_record` and `record_login_base` (`lib/choices.sh`), `check_install_pam_state_target` and `check_login_pam_edit_dirs` (`lib/login-mode.sh`), `is_past_lightxdm_template`, `publish_login_pam_file`, `save_edited_system_file`, `script_cmd`, `log` (`lib/common.sh`). Saves the edited settings file before replacement or removal. An `--update` for a desktop that needs it keeps the edited file in place |
| `keyring_unlock_removed` | `keyring_off_opt` (`lib/pam.sh`), `run_verify_session` (`lib/verify-session.sh`), `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_pam` (`lib/doctor.sh`) | Reads `LOGIN_FILE`; calls `keyring_record_absent`, `pam_has_keyring_rule` (`lib/common.sh`), requiring conclusive status 1 from `pam_has_keyring_rule` |
| `keyring_record_absent` | `keyring_off_opt`, `keyring_unlock_removed` | Reads `PAM_KEYRING_STATE`; calls `pam_path_needs_sudo` |
| `skip_keyring_pam` | `preview_pam_only`, `preview_install`, `apply_install` and `install_main` (`install.sh`) | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE` and, through `read_pam_file`, `PAM_PREVIEW_LOGIN_SRC`; reads the caller's `install_login` (`enable-autologin.sh` names the lines that stay at the end of an `--autologin` run) and `UPDATE_RUN` (an `--update` leaves the record alone unless the saved choice is `--no-keyring`); a live run removes a record whose lines are gone with `sudo`, which `take_pacnew_restore` puts back; calls `keyring_off_opt`, `pam_has_keyring_rule`, `script_cmd` and `log` (`lib/common.sh`) |
| `packaged_login_pam_sha256` | `login_pacnew_takeover_check`, `install_main` (`install.sh`), `tests/docker-arch.sh` | Reads `LOGIN_FILE`, `PACMAN_DB_DIR` (default `/var/lib/pacman`); sets `PACKAGED_LOGIN_SHA256`, `PACKAGED_LOGIN_MTREE` and `PACKAGED_LOGIN_REASON` (callers scope them); runs `pacman -Qqo`/`pacman -Q` and `gzip -dc` on the owning package's local `mtree`, no sudo |
| `login_pacnew_takeover_check` (with nested `print_checked_login_sum`) | `preview_pam_only` and `install_main` (`install.sh`), `tests/cases/pam.sh` | Reads `LOGIN_FILE`, `PAM_LOGIN_BASE_STATE`, `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`; scopes `PAM_PREVIEW_LOGIN_SRC`, `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON`, `module`, `auth_line`, `session_line`, `backend` local; calls `select_keyring_pam_rules` unless keyring unlock is off, `pam_path_needs_sudo`, `inspect_login_pam_path`, `read_pam_file`, `read_pam_backup_file`, `read_pam_state_file`, `pam_auth_stack_problem` (`lib/common.sh`) |

### `lib/choices.sh` (install-choices persistence, .pacnew tracking and --update arguments)

- **`authenticate_sudo` stays in `install.sh`:** under `--non-interactive` it redefines `sudo()` for
  every later command, and `claim_install_owner`, `install_main`, `run_fix`, `run_login_mode` and
  `run_undo_update` call it.
- **Environment override:** `pacman_log_file` prints `PACMAN_LOG_FILE`, else `pacman-conf LogFile`,
  else `/var/log/pacman.log`.
- **Outputs into the caller's variables:** `read_install_choices` writes `SAVED_CHOICES_DE`,
  `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_KEYRING`,
  `SAVED_CHOICES_NO_KEYRING` and `SAVED_CHOICES_GNOME_SESSION_TYPE`; `read_install_pending` writes
  `INSTALL_PENDING_DE`, `INSTALL_PENDING_UPDATE` and `INSTALL_PENDING_STARTED`. Callers declare the ones
  they read as locals. The `SC2034` directives of both functions stand above the function definitions,
  because ShellCheck rejects a directive inside a `case` branch (`SC1124`).
- **Update state:** `UPDATE_RUN`, `UPDATE_RESTORE_PAM` and `UPDATE_LOGIN_SUM` are globals written here and
  read in `install.sh` and other modules. `status_reproduce_args` (`lib/status.sh`) sets
  `UPDATE_RESTORE_PAM` in a subshell; `preview_pam_only` and `install_main` scope `UPDATE_LOGIN_SUM` local
  for `--take-pacnew`.
- **`shared_login`:** `saved_install_args` reads `main`'s local as `${shared_login:-1}`.
  `saved_install_command`, and `status_reproduce_args` for an account that is not the machine owner,
  call it with `shared_login=0` in a subshell for choices-only output.
- **User-home helpers** (`install_choices_file`, `install_pending_file`, `install_choices_readable`,
  `read_install_pending`, `first_install_stopped`, `install_de_command`, `saved_install_command`, `write_install_pending`,
  `read_install_choices`, `save_install_choices`, `update_install_choices_keyring`,
  `check_install_choices_path`, `saved_install_de`) never run `sudo`. `save_install_choices` writes `install-choices` atomically
  (`mktemp`, `chmod 644`, `mv -Tf`) and calls `remember_state_home`. `write_install_pending` is
  best-effort: it logs a `WARNING` and returns 0 on failure.
- **`.pacnew` and `--update` helpers** (`login_file_replaced_by_package`, `login_pacnew_logged`,
  `capture_replaced_login_sum`, `start_update_run`, `prepare_login_base_record`, `saved_install_args`) run no
  `sudo` when `preview == 1`. Live calls and
  `record_login_base` run after `sudo` authentication and use `sudo` only where `$LOGIN_FILE` or
  `$PAM_LOGIN_BASE_STATE` needs root. `login_file_replaced_by_package` checks for lightXDM's lines
  before consulting pacman.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `install_choices_file` | `first_install_stopped`, `read_install_choices`, `save_install_choices`, `update_install_choices_keyring`, `saved_install_de`, `saved_install_args` (`lib/choices.sh`), `preview_install`, `run_install_mode` and `install_main` (`install.sh`), `update_package_plan` and `update_packages` (`lib/desktops.sh`), `status_collect_choices` (`lib/status.sh`), `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_choices` (`lib/doctor.sh`), `run_fix` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`), `read_state_home` and `renew_after_package_update` (`lib/dotfiles.sh`) | None directly (wraps `user_state_file` in `lib/dotfiles.sh`, reading `XDG_STATE_HOME`, `HOME`) |
| `install_pending_file` | `read_install_pending`, `first_install_stopped`, `write_install_pending` (`lib/choices.sh`), `apply_install` (`install.sh`), `status_collect_choices` (`lib/status.sh`), `doctor_check_choices` (`lib/doctor.sh`), `renew_after_package_update` (`lib/dotfiles.sh`) | None directly (wraps `user_state_file` in `lib/dotfiles.sh`, reading `XDG_STATE_HOME`, `HOME`) |
| `install_choices_readable` | `read_install_pending`, `first_install_stopped`, `read_install_choices`, `update_package_plan` and `update_packages` (`lib/desktops.sh`), `last_good_login` (`lib/package-changes.sh`), `clear_launch_attempt_counters` (`lib/repair.sh`) | None directly (calls `state_path_is_safe` in `lib/paths.sh`) |
| `read_install_pending` | `run_install_mode` (`install.sh`, `--update`), `init_template_command` (`lib/sessions.sh`), `status_collect_choices` (`lib/status.sh`), `doctor_check_choices` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | Writes caller-local `INSTALL_PENDING_DE`, `INSTALL_PENDING_UPDATE`, `INSTALL_PENDING_STARTED` (`SC2034` standalone on `read_install_pending`); calls `install_pending_file`, `install_choices_readable`, `is_valid_de_id` (`lib/sessions.sh`) |
| `install_de_command` | `saved_install_command` (`lib/choices.sh`), `run_install_mode` (`install.sh`, `--update`), `doctor_check_choices` and `diag_record_check` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `init_xinitrc_template` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | None (prints `<cmd> --de <id>` for a built-in desktop or `<cmd> --no-packages --de <id>` otherwise; calls `is_builtin_de_id` in `lib/sessions.sh`); messages about an unfinished install put the `PENDING_OPTIONS_NOTE` text of `install.sh` behind it |
| `saved_install_command` | `run_install_mode` (`install.sh`, `--update`), `note_fresh_machine_login` and `ask_update_owner` (`lib/owner.sh`), `doctor_check_choices` and `run_doctor` (`lib/doctor.sh`), `init_xinitrc_template` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`) | None directly (runs `shared_login=0 saved_install_args 1` in a subshell with stderr dropped, joins lines with `printf %q` after `<install_cmd>`, adds `--no-packages` for custom ids when absent via `is_builtin_de_id` in `lib/sessions.sh`, and falls back to `install_de_command`) |
| `first_install_stopped` | `write_install_pending`, `plan_tty1_login` (`lib/login-mode.sh`) | Reads `first=1` in `install-pending` unless `install-choices` is newer, indicating a finished install that left its marker behind. Calls `install_pending_file`, `install_choices_file` and `install_choices_readable` |
| `write_install_pending` | `apply_install` (`install.sh`) | Reads `main`'s `claim_owner` (`SC2154` standalone) for `first=1`; best-effort (logs `WARNING` and returns `0` on failure); calls `first_install_stopped`, `install_pending_file`, `state_path_is_safe` (`lib/paths.sh`), `ensure_user_state_dir` and `remember_state_home` (`lib/dotfiles.sh`), `log` (`lib/common.sh`) |
| `read_install_choices` | `update_install_choices_keyring`, `check_install_choices_path`, `saved_install_de`, `saved_install_args` (`lib/choices.sh`), `run_verify_session` (`lib/verify-session.sh`), `apply_install`, `note_unasked_changes` and `install_main` (`install.sh`), `keyring_off_opt` and `needs_gnome_session_type` (`lib/pam.sh`), `status_collect_choices` (`lib/status.sh`), `doctor_check_choices` (`lib/doctor.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `xinitrc_template` and `init_template_command` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `_resolve_password_keyring_backend`, `_login_mode_move_gnome_block` and `run_login_mode` (`lib/login-mode.sh`), `tests/cases/state-and-owner.sh` | Writes caller-local `SAVED_CHOICES_DE`, `SAVED_CHOICES_NO_PACKAGES`, `SAVED_CHOICES_PACKAGES`, `SAVED_CHOICES_KEYRING`, `SAVED_CHOICES_NO_KEYRING`, `SAVED_CHOICES_GNOME_SESSION_TYPE` (`SAVED_CHOICES_GNOME_SESSION_TYPE` unread in module, `SC2034` standalone on `read_install_choices`); calls `install_choices_file`, `install_choices_readable`, `is_valid_de_id` (`lib/sessions.sh`); a `de=` value outside the desktop-id character set reads as no saved desktop |
| `save_install_choices` | `update_install_choices_keyring` (`lib/choices.sh`), `apply_install` (`install.sh`), `tests/cases/home-files.sh`, `tests/cases/update-and-pam-only.sh`, `tests/cases/state-and-owner.sh` (`tests/cases/login.sh` overrides after sourcing `install.sh`) | None directly (calls `install_choices_file`, and `state_path_is_safe` in `lib/paths.sh`, `ensure_user_state_dir` and `remember_state_home` in `lib/dotfiles.sh`, `is_builtin_de_id` in `lib/sessions.sh`, `needs_gnome_session_type` in `lib/pam.sh`, `log` in `lib/common.sh`) |
| `update_install_choices_keyring` | `install_main` (`install.sh`, `--pam-only`), `run_login_mode` (`lib/login-mode.sh`), `tests/cases/update-and-pam-only.sh` | Scopes `SAVED_CHOICES_*` local; calls `install_choices_file`, `read_install_choices`, `save_install_choices`, `log` (`lib/common.sh`) |
| `login_file_replaced_by_package` | `capture_replaced_login_sum`, `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `tests/cases/home-files.sh` | Reads `LOGIN_FILE`, `PAM_LOGIN_BASE_STATE`; calls `read_pam_file`, `read_pam_backup_file`, `read_pam_state_file` (`lib/pam.sh`) |
| `pacman_log_file` | `login_pacnew_logged`, `package_changes_since`, `unfinished_update` and `run_undo_update` (`lib/package-changes.sh`) | Reads `PACMAN_LOG_FILE` |
| `pacman_log_times` | `login_pacnew_logged`, `package_changes_since` and `unfinished_update` (`lib/package-changes.sh`) | None |
| `login_pacnew_logged` | `start_update_run`, `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `tests/cases/update-and-pam-only.sh` | Reads `LOGIN_FILE`, `PAM_LOGIN_BASE_STATE`; calls `pacman_log_file`, `pacman_log_times`, `pam_path_needs_sudo` (`lib/pam.sh`) |
| `capture_replaced_login_sum` | `start_update_run`, `prepare_login_base_record` | Reads `LOGIN_FILE`; writes `UPDATE_LOGIN_SUM`; calls `login_file_replaced_by_package`, `read_pam_file` (`lib/pam.sh`) |
| `start_update_run` | `install_main` (`install.sh`, `--update`), `tests/cases/update-and-pam-only.sh` (`tests/cases/login.sh` overrides after sourcing `install.sh`) | Writes `UPDATE_RUN`, `UPDATE_RESTORE_PAM`, `UPDATE_LOGIN_SUM` (reads `UPDATE_LOGIN_SUM`); calls `capture_replaced_login_sum`, `login_pacnew_logged` |
| `prepare_login_base_record` | `configure_pam` and `configure_gnome_session_type` (`lib/pam.sh`) | Reads `UPDATE_RUN`, `UPDATE_LOGIN_SUM`, `PAM_LOGIN_BASE_STATE`; calls `capture_replaced_login_sum`, `ensure_safe_state_dir` (`lib/pam.sh`) |
| `record_login_base` | `install_main` (`install.sh`), `configure_pam` and `configure_gnome_session_type` (`lib/pam.sh`), `tests/cases/pam.sh`, `tests/cases/state-and-owner.sh` | Reads `UPDATE_LOGIN_SUM`, `PAM_LOGIN_BASE_STATE`; calls `ensure_safe_state_dir`, `publish_pam_state_file` (`lib/pam.sh`) |
| `symlinked_state_remedy` | `check_install_choices_path`, `doctor_check_dotfiles` and `doctor_check_choices` (`lib/doctor.sh`), `fix_inspect_home_paths` (`lib/repair.sh`), `record_shell_hook`, `_read_shell_hook_record` (`lib/shell-hooks.sh`) | Reads `XDG_STATE_HOME`, `HOME`, `PATH_ISSUE_AT`; prints the remedy for a symlinked state ancestor (repoint `XDG_STATE_HOME` when the link is `XDG_STATE_HOME` or above it on a path outside HOME, else make it a real directory) |
| `check_install_choices_path` | `saved_install_de`, `saved_install_args` (`lib/choices.sh`), `run_fix` (`lib/repair.sh`), `run_install_mode` and `install_main` (`install.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_login_mode` (`lib/login-mode.sh`), `renew_after_package_update` (`lib/dotfiles.sh`) | Reads `PATH_ISSUE_AT`, `PERM_OWNER`, `PERM_FIX` (and `SAVED_CHOICES_DE` in a subshell via `read_install_choices`); calls `read_install_choices` (`lib/choices.sh`), `state_path_is_safe`, `check_dotfile_dir_writable`, `perm_fix` (`lib/paths.sh`), `log` (`lib/common.sh`) |
| `saved_install_de` | `is_last_start_script`, `renew_after_package_update` (`lib/dotfiles.sh`), `init_xinitrc_template` (`lib/sessions.sh`), `run_install_mode` (`install.sh`, `--update`, `--pam-only`), `note_fresh_machine_login` and `ask_update_owner` (`lib/owner.sh`), `run_session_log` (`lib/doctor.sh`), `validate_repair_target_de` (`lib/repair.sh`), `run_login_mode` (`lib/login-mode.sh`), `start_locked_problem` (`lib/start-locked.sh`) | Scopes `SAVED_CHOICES_*` local; calls `install_choices_file`, `read_install_choices`, `check_install_choices_path`, `script_cmd` and `log` (`lib/common.sh`) |
| `saved_install_args` | `saved_install_command` (`lib/choices.sh`), `install_main` (`install.sh`, `--update`), `status_reproduce_args` (`lib/status.sh`), `tests/cases/update-and-pam-only.sh`, `tests/cases/state-and-owner.sh` | Reads `LOGIN_FILE`, `PAM_KEYRING_STATE`, `PAM_KWALLET_AUTH`, `PAM_KWALLET_SESSION`, `PAM_GNOME_KEYRING_AUTH`, `PAM_GNOME_KEYRING_SESSION`, `UPDATE_RESTORE_PAM`, and `main`'s `shared_login` (via `${shared_login:-1}`, or subshell `shared_login=0` from `status_reproduce_args` and `saved_install_command`); scopes `SAVED_CHOICES_*` and `LOGIN_PATH_STATE`, `LOGIN_PATH_REASON` (`LOGIN_PATH_REASON` unread, `SC2034` standalone) local; calls `install_choices_file`, `read_install_choices`, `check_install_choices_path`, `is_builtin_de_id` (`lib/sessions.sh`), `read_pam_state_file`, `read_pam_file`, `inspect_login_pam_path`, `builtin_de_keyring_backend`, `pam_path_needs_sudo`, `pam_lines_to_add`, `pam_restore_hint` (`lib/pam.sh`), `pam_has_keyring_rule`, `script_cmd`, `log` (`lib/common.sh`) |

### `lib/package-changes.sh` (package changes since the last good login and --undo-update)

- **Source point:** `install.sh`, after `lib/choices.sh`.
- **Record of the last good login:** the file `logins` in the state directory of the account. Its first line is
  `good <seconds since 1970> <boot id> <program> [<start file>]`. This module only reads it; `lib/start-guard.sh` writes it.
- **`package_changes_since`** needs no root and prints only its lines, `name<TAB>old<TAB>new<TAB>repo|foreign`,
  sorted by name, with `-` for "not installed". It returns 1 without a readable log, 2 when a time in the log
  or an answer of pacman cannot be read, and 3 when the log begins after that time, as it does after a rotation. One pass of `awk` picks the lines from the day before that time on, and
  only their stamps are converted.
- **`unfinished_update`** says nothing when it cannot tell: while a package manager runs, or when `hidepid` hides the
  processes of root.
- **Names and versions** come from a log, so only what looks like a name and a version of pacman gets through.
  They reach pacman as arguments behind `--`.
- **The cache comes first,** for packages of no repository as well: one that has left the repositories since then
  looks like one from the AUR. The name of a cached file also tells the architecture that the old version had. The
  address in the archive takes the one of today, so a package that changed it since then is not found there.
- **The archive is not asked first.** pacman downloads every file before it changes a package, so a file that is
  missing there stops the whole transaction. After a failure the changes are read again to tell whether pacman
  stopped halfway.
- After a successful transaction `pacman -Qql` lists the files of the restored packages. A `vmlinuz` or `*.ko` file
  under `/usr/lib/modules/<version>/` (including `.ko.zst`, `.ko.xz` and `.ko.gz`) or `/usr/src/<name>/dkms.conf`
  brings the restart reminder.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `last_good_login` | `run_undo_update`, `doctor_check_session` (`lib/doctor.sh`), `ask_after_failed_start` (`lib/start-guard.sh`), `lib/login-check.sh` (indirect, child) | None directly (calls `user_state_file` in `lib/dotfiles.sh` and `install_choices_readable` in `lib/choices.sh`) |
| `_cached_package` | `run_undo_update` | Reads caller-local `cache_dirs`; prints the file of a package version in them |
| `package_changes_since` | `run_undo_update`, `doctor_check_session` (`lib/doctor.sh`), `ask_after_failed_start` (`lib/start-guard.sh`), `tests/cases/update-and-pam-only.sh` | None directly (calls `pacman_log_file` and `pacman_log_times` in `lib/choices.sh`) |
| `unfinished_update` | `ask_after_failed_start` (`lib/start-guard.sh`), `tests/cases/start-guard.sh` | Reads `PACMAN_DB_DIR`; prints one line for a lock file that pacman left behind and one for a transaction that did not end, each with its command (calls `pacman_log_file` and `pacman_log_times` in `lib/choices.sh`) |
| `run_undo_update` | `run_install_mode` (`install.sh`, `--undo-update`) | Calls `last_good_login`, `package_changes_since`, `login_session_launcher` (`lib/sessions.sh`), `login_program_problems` (`lib/login-programs.sh`; a program that still cannot open makes the status 1), `pacman_log_file` (`lib/choices.sh`), `check_root`, `script_cmd` and `log` (`lib/common.sh`), `desktop_user` (`lib/owner.sh`) and `authenticate_sudo` (`install.sh`) |

### `lib/start-guard.sh` (the record of logins, and the question after a start that did not become a desktop)

- **Who runs it:** `_lightxdm_record_attempt` in `dotfiles/.bash_profile`, which the start blocks of zsh and fish embed, by
  its path in the package. No script sources it, and a clone has no such screen. `ask <file>` answers 0 to start the
  desktop and 3 for the shell; after any other status the login goes on as if nobody had asked. `watch <file> <pid>` runs in
  the background, with the process that the desktop replaces.
- **Record:** `logins` in the state directory. Its first line is the last good login, `good <seconds since 1970>
  <boot id> <program> <start file>`, with `-` in the place of the last two for a desktop without a known shell. lightXDM
  1.9.0 and earlier write no start file. Below it is a line for each start since then:
  `start <seconds> <boot id> [<seconds it lived>]`, or `empty <seconds> <boot id>` for one with empty settings that worked.
- **Limits:** a shell of the list in `watch_start` has to live for ten seconds, a desktop without one for 30, and the
  script ends after 90. Lifetimes come from `/proc/uptime`, because the network can set the clock by hours during a login.
  The 30 and the 90 count turns of the loop, because that time goes on while the computer sleeps.
  During `--start-locked` the watcher waits for the command to remove its runtime directory before recording success.
- **Which shell has to come:** none after a login that had none. Otherwise the one that belongs to the start command in the
  start file, because an update writes that file anew without changing the desktop. When the file names none of these
  commands, or several, the last good login's shell counts only if that login came from the same start file, and the file
  is no newer than it. A record without a start file counts as one from the same file.
- **It never holds up a login.** The watcher closes the lock of the login file that it inherits. Every surprise ends the
  script, and the desktop starts.
- **Empty settings:** `write_empty_start` writes `$XDG_RUNTIME_DIR/lightxdm-empty/start`. The start blocks put it before
  the start file when it is there. It removes itself first, so it serves one start. `dconf.service` and `xfconfd.service`
  belong to the service manager of the user and can outlive a login. They would show the user's own settings in that
  session and write its changes there, so the script names the two folders to the service manager and ends both. `tidy`
  undoes that after the desktop, and before the next start when the session was cut off.
- **The size of the console:** what leaves a text console at the top cannot be read any more, so `ask_after_failed_start`
  takes the longest of three lengths of `failure_text` that fits.
- **The key `b`:** pacman runs in the foreground with a terminal on which only Ctrl+C is a signal.
- **Package & lint:** `/usr/share/lightxdm/lib/start-guard.sh` (`aur/aurgen.install.yaml`, `0755`); listed in `lint.sh`
  `scripts=()`. Tested by `tests/cases/start-guard.sh`. `copy_without_host_cmdline` (`tests/fixtures.sh`) keeps the
  script of an installed package out of the other rows.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `replace_logins` | `watch_start`, `ask_after_failed_start` | Reads `logins` and `mine`, the last line that the caller knows; writes the caller's `lines`; replaces the file only while its last line is still that one |
| `desktop_runs` | `watch_start` | Reads `HOME`; with `return-to-shell` the login shell needs a child |
| `watch_start` | `lib/start-guard.sh` (outside a function) | Reads `HOME`, `UID`, `boot`, `empty`, `LIGHTXDM_START_LOCKED` and `START_LOCKED_RUN_DIR`. Writes `mine` |
| `write_empty_start` | `ask_after_failed_start` | Reads `XDG_RUNTIME_DIR`, `empty`, `logins` |
| `end_empty_start` | `ask_after_failed_start`, `lib/start-guard.sh` (outside a function) | Reads `empty`; ends each process whose environment names that folder |
| `failure_text` | `ask_after_failed_start` | Reads the caller's `problems`, `unfinished`, `since`, `told`, `changes` and `word` |
| `ask_after_failed_start` | `lib/start-guard.sh` (indirect, outside a function) | Reads `UID`, `BASH`, `XDG_RUNTIME_DIR`, `logins`, `boot`, `empty`; writes `saved` and `mine`; sources `install.sh` for `login_program_problems` (`lib/login-programs.sh`), `last_good_login`, `package_changes_since` and `unfinished_update` (`lib/package-changes.sh`) |

### `lib/paths.sh` (shared home/state path and permission guards)

- **Path results:** the module writes the globals `PATH_ISSUE_AT`, `PERM_FIX`, `PERM_OWNER` and
  `PERM_ADVICE`, which `lib/choices.sh`, `lib/status.sh`, `lib/doctor.sh`, `lib/repair.sh` and
  `lib/shell-hooks.sh` read.
- **`follow_home_link`** rewrites `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`,
  `XDG_DATA_HOME` and `GNUPGHOME`, and sets `HOME_LINK_SESSION_HOME` and `HOME_LINK_SESSION_GNUPGHOME`,
  which `lib/gpg.sh` and `lib/verify-session.sh` read. It reads `HOME_LINK_REAL` from
  `home_link_is_trusted` (`lib/common.sh`); `home_link_refusal` also reads `HOME_LINK_ISSUE`.
- **Privileges:** the module never runs `sudo`. Its functions inspect paths or print a remedy, and
  `follow_home_link` changes shell variables only.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_path_parent_issue` | `home_target_parent_is_safe`, `state_path_is_safe` | Reads `HOME`; writes `PATH_ISSUE_AT` |
| `home_target_parent_is_safe` | `preserve_dotfile`, `preserve_pending_dotfile`, `crash_window_seconds`, `dotfile_installed_before`, `dotfile_unchanged`, `update_dotfile`, `copy_dotfile`, `dotfile_update_targets`, `run_dotfile_updates`, `package_update_renews` (`lib/dotfiles.sh`), `shell_hook_link_remedy`, `inspect_dotfile_status`, `status_collect_tty1` (`lib/status.sh`), `session_log_source`, `run_session_log` and `doctor_check_dotfiles` (`lib/doctor.sh`), `run_recover`, `fix_inspect_home_paths` (`lib/repair.sh`), `tests/cases/home-files.sh` | Reads `HOME` (scopes `HOME=/` for an absolute XDG autostart path outside `HOME`); calls `_path_parent_issue` |
| `state_path_is_safe` | `recent_launch_attempts_count`, `recorded_dotfile_sum`, `record_dotfile`, `run_dotfile_updates` (`lib/dotfiles.sh`), `install_choices_readable`, `write_install_pending`, `save_install_choices`, `check_install_choices_path` (`lib/choices.sh`), `apply_install` (`install.sh`), `record_shell_hook`, `unrecord_shell_hooks`, `_read_shell_hook_record` (`lib/shell-hooks.sh`), `status_collect_choices` (`lib/status.sh`), `run_preflight_checks` (`lib/preflight.sh`), `doctor_check_dotfiles` and `doctor_check_choices` (`lib/doctor.sh`), `clear_launch_attempt_counters`, `fix_inspect_home_paths` (`lib/repair.sh`), `tests/cases/{diagnostics,home-files}.sh` | Reads `HOME` (scopes `HOME=/` for an absolute state path outside `HOME`); calls `_path_parent_issue` |
| `_home_relpath` | `preserve_dotfile`, `is_last_start_script`, `save_edited_pending_dotfile`, `recorded_dotfile_sum`, `record_dotfile`, `dotfile_match_state`, `dotfile_update_needs_preservation`, `run_dotfile_updates`, `package_update_renews` (`lib/dotfiles.sh`), `tests/cases/state-and-owner.sh` | Reads `HOME` |
| `check_dotfile_copyable` | `preserve_dotfile`, `save_edited_pending_dotfile`, `preserve_pending_dotfile`, `update_dotfile`, `copy_dotfile`, `copy_dotfiles`, `run_dotfile_updates` (`lib/dotfiles.sh`), `fix_inspect_home_dotfiles` (`lib/repair.sh`) | Reads `PERM_OWNER`, `PERM_FIX`; calls `perm_fix`, `check_dotfile_dir_writable`, `log` (`lib/common.sh`) |
| `perm_fix` | `check_dotfile_copyable`, `check_dotfile_dir_writable`, `check_install_choices_path` (`lib/choices.sh`), `doctor_check_environment`, `doctor_check_autostart`, `doctor_check_login_hooks`, `doctor_check_dotfiles`, `doctor_check_choices` and `doctor_check_session` (`lib/doctor.sh`), `pause_marker_remedy`, `fix_inspect_home_paths`, `fix_inspect_home_dotfiles` (`lib/repair.sh`) | Reads `HOME`; writes `PERM_FIX`, `PERM_OWNER`, `PERM_ADVICE`; calls `desktop_user` (`lib/owner.sh`) |
| `check_dotfile_dir_writable` | `check_dotfile_copyable`, `update_dotfile`, `run_dotfile_updates` (`lib/dotfiles.sh`), `check_install_choices_path` (`lib/choices.sh`), `record_shell_hook_or_warn`, `_read_shell_hook_record`, `_validate_shell_hook_remove_candidates` (`lib/shell-hooks.sh`), `status_collect_choices` (`lib/status.sh`), `doctor_check_dotfiles` and `doctor_check_choices` (`lib/doctor.sh`), `check_pause_marker_removable`, `run_recover`, `run_resume_autostart`, `fix_inspect_home_paths` (`lib/repair.sh`), `tests/cases/diagnostics-paths.sh` | Reads `XDG_STATE_HOME`, `PERM_FIX`; writes `PATH_ISSUE_AT`, `PERM_ADVICE`; calls `perm_fix`, `log` (`lib/common.sh`) |
| `follow_home_link` | `check_home_dir_safe`, `install_main` (`install.sh`) | Reads `HOME`, `EUID`, `HOME_LINK_REAL`; writes `HOME`, `ZDOTDIR`, `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, `XDG_DATA_HOME`, `GNUPGHOME`, `HOME_LINK_SESSION_HOME`, `HOME_LINK_SESSION_GNUPGHOME`; calls `home_link_is_trusted` (`lib/common.sh`) |
| `home_link_refusal` | `check_home_dir_safe` | Reads `HOME`, `EUID`, `HOME_LINK_REAL`, `HOME_LINK_ISSUE`; calls `home_link_is_trusted` (`lib/common.sh`), `desktop_user` (`lib/owner.sh`) |
| `check_home_dir_safe` | `check_user_template_dirs`, `run_install_mode` and `install_main` (`install.sh`), `desktop_session_missing_reason` (`lib/sessions.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_session_log` and `run_doctor` (`lib/doctor.sh`), `tests/cases/{cli,diagnostics}.sh`, `renew_after_package_update` (`lib/dotfiles.sh`) | Reads `HOME`; calls `follow_home_link`, `home_link_refusal`, `log` (`lib/common.sh`) |
| `check_user_template_dirs` | `init_xinitrc_template`, `prepare_install_session`, `desktop_session_missing_reason` (`lib/sessions.sh`) | Reads `HOME`; calls `check_home_dir_safe`, `log` (`lib/common.sh`) |
| `move_aside_cmd` | `dm_record_handover_issue` and `display_manager_unit_file` (`lib/display-managers.sh`), `inspect_xauthority_locks`, `check_xauthority` (`lib/checks.sh`), `doctor_check_environment`, `doctor_check_autostart`, `doctor_check_session` and `doctor_check_pam` (`lib/doctor.sh`), `status_print_prose` (`lib/status.sh`), `validate_repair_target_de` and `run_resume_autostart` (`lib/repair.sh`), `tests/cases/{diagnostics,diagnostics-paths}.sh` | None |

### `lib/display-managers.sh` (display-manager handover and rollback records)

- **Reads:** the `install.sh` constants `DM_LIST`, `DISPLAY_MANAGER_LINK`, `SYSTEMD_DEFAULT_UNIT_DIRS` and
  `DM_STATE_FILE`; the environment overrides `SYSTEMD_UNIT_DIRS`, `SDDM_CONF_DIRS`, `SDDM_CONF`,
  `LIGHTDM_CONF_DIRS`, `LIGHTDM_CONF`, `GDM_CUSTOM_CONF`, `LXDM_CONF` and `HOME` (for `~/.dmrc`); and
  `UPDATE_RUN` as `${UPDATE_RUN:-0}`.
- **Dynamic scope:** `disable_display_managers` sets its caller's `display_manager_disabled`
  (`install_main` and `run_fix` declare it local), and `dm_default_session` reads its caller's
  `_CUSTOM_SESSION_ENTRIES`.
- **Outputs named in arguments:** `linked_unit_file`, `dm_record_handover_issue`,
  `display_manager_losses`, `display_manager_unit_file`, `_dm_read_ini_keys`, `dm_autologin_user` and
  `dm_default_session` write caller variables with `printf -v`; `_dm_config_files` fills the caller's
  array named in `$2`.
- **Uninstall:** only `install.sh` sources this module. The rollback is in
  `lib/uninstall-display-managers.sh`, which only `uninstall.sh` sources; both modules judge record
  units with `valid_dm_unit` (`lib/common.sh`).
- **Never run `sudo`:** `linked_unit_file`, `recorded_dm_units`, `first_invalid_dm_record_unit`,
  `check_dm_record_units`, `dm_record_handover_issue`, `check_dm_record_handover`,
  `display_manager_losses`, `check_display_manager_losses`, `display_manager_unit_file`,
  `check_display_manager_unit_file`, `detect_enabled_dms`, `_dm_config_files`, `_dm_read_ini_keys`,
  `dm_autologin_user` and `dm_default_session`.
- **Disable:** with `preview == 1`, `record_and_disable_unit` and `disable_display_managers` print the
  plan and run no `sudo`. `--update` disables nothing. Before recording a unit for TTY1 password login,
  `record_and_disable_unit` checks the PAM file for an active authentication rule. After `install_main`
  or `run_fix` authenticates, the live run can use `sudo` to read that file and uses it for the
  `DM_STATE_FILE` record, `systemctl disable` and `systemctl link`.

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
| `record_and_disable_unit` | `disable_display_managers`, `fix_apply_system` and `fix_print_plan` (`lib/repair.sh`), `tests/cases/{state-and-owner,update-and-pam-only}.sh` | Reads `UPDATE_RUN`, `DM_STATE_FILE`, `install_login`, `LOGIN_FILE`. Scopes `LOGIN_PATH_STATE` and `LOGIN_PATH_REASON` locally. Calls `valid_dm_unit` (`lib/common.sh`), `linked_unit_file`, `display_manager_unit_file`, `check_active_autologin_dropin`, `inspect_login_pam_path`, `require_login_pam_file` and `check_login_pam_auth` (`lib/pam.sh`), `record_disabled_unit`, `script_cmd` and `log` (`lib/common.sh`) |
| `display_manager_unit_file` | `check_display_manager_unit_file`, `record_and_disable_unit`, `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`) | Reads `DISPLAY_MANAGER_LINK`, `SYSTEMD_UNIT_DIRS`, `SYSTEMD_DEFAULT_UNIT_DIRS`; writes caller variables named in `$1`..`$4` (`printf -v`); calls `linked_unit_file`, `move_aside_cmd` (`lib/paths.sh`) |
| `check_display_manager_unit_file` | `preview_install` and `install_main` (`install.sh`), `run_fix` (`lib/repair.sh`) | Reads `UPDATE_RUN`, `DM_LIST`; calls `display_manager_unit_file`, `check_display_manager_losses`, `log` (`lib/common.sh`) |
| `disable_display_managers` | `preview_install` and `apply_install` (`install.sh`), `fix_apply_system` and `fix_print_plan` (`lib/repair.sh`), `tests/cases/{cli,sessions,state-and-owner,uninstall}.sh` (`tests/run.sh` and `tests/cases/{install-options,login,packages,sessions}.sh` also override it after sourcing `install.sh`) | Reads `DM_LIST`, `DISPLAY_MANAGER_LINK`, `DM_STATE_FILE`, `UPDATE_RUN`; writes `install_main`'s `display_manager_disabled`; calls `record_and_disable_unit`, `recorded_dm_units`, `ensure_safe_state_dir` and `pam_path_needs_sudo` (`lib/pam.sh`), `log` (`lib/common.sh`) |
| `detect_enabled_dms` | `check_dm_record_handover`, `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`), `fix_inspect_systemd_state` (`lib/repair.sh`), `note_unasked_changes` (`install.sh`), `start_locked_problem` (`lib/start-locked.sh`) | Reads `DM_LIST`, `DISPLAY_MANAGER_LINK` |
| `_dm_config_files` | `dm_autologin_user`, `dm_default_session` | Reads `SDDM_CONF_DIRS`, `SDDM_CONF`, `LIGHTDM_CONF_DIRS`, `LIGHTDM_CONF`, `GDM_CUSTOM_CONF`, `LXDM_CONF`; fills the caller array named in `$2` with the readable, regular, non-symlink config files of display manager `$1` |
| `_dm_read_ini_keys` | `dm_autologin_user`, `dm_default_session` | Sets caller variables from `var=Section:key` specs read in order (last value wins) from the files after `--`, under `LC_ALL=C` |
| `dm_default_session` | `run_preflight_checks` (`lib/preflight.sh`), `tests/cases/preflight.sh` | Reads `SDDM_CONF_DIRS`, `SDDM_CONF`, `LIGHTDM_CONF_DIRS`, `LIGHTDM_CONF` (via `_dm_config_files` for SDDM/LightDM), `HOME` (for a regular, non-symlink, user-owned `~/.dmrc` fallback), and the caller's `_CUSTOM_SESSION_ENTRIES` via dynamic scope; for LightDM, uses `autologin-session=` only when non-empty and `dm_autologin_user` resolves a valid `autologin-user=`, otherwise `user-session=`; maps the default or autologin session to a built-in or ready custom id and `.desktop` entry path; writes caller variables named in `$2` (`printf -v`, or stdout when omitted) and `$3` (`printf -v`, when given); calls `_dm_config_files`, `_dm_read_ini_keys`, `dm_autologin_user` and `suggest_custom_session_id` (`lib/sessions.sh`) |
| `dm_autologin_user` | `run_preflight_checks` (`lib/preflight.sh`), `note_unasked_changes` (`install.sh`), `dm_default_session` (`lib/display-managers.sh`) | Reads `SDDM_CONF_DIRS`, `SDDM_CONF`, `LIGHTDM_CONF_DIRS`, `LIGHTDM_CONF`, `GDM_CUSTOM_CONF`, `LXDM_CONF` (via `_dm_config_files`); writes caller variable named in `$2` (`printf -v`) or stdout; calls `_dm_config_files`, `_dm_read_ini_keys` |

### `lib/owner.sh` (desktop account identity and machine login owner)

- **`DESKTOP_USER`:** the top-level `DESKTOP_USER=""` stays in `install.sh`, so it starts empty even if
  exported. `install_main` declares its own `local DESKTOP_USER`, which `resolve_desktop_user` writes.
- **Owner state:** the module reads `EUID`, `SUDO_USER`, `MACHINE_OWNER_FILE`, `MACHINE_OWNER_UID` and
  `OWNER_NOTE`; `lib/common.sh` declares or writes the last three.
- **Lock:** `lock_machine_owner` (`lib/common.sh`) locks the file `lock` beside the owner record, never the
  directory, because any account that can open a file can hold its lock. The file has mode 0600 and belongs to
  the machine login owner. `claim_install_owner` creates it, or replaces one that a stopped first install
  left, through `sudo`; `set_machine_owner` replaces it when it does not belong to the new owner or has another
  mode; a full uninstall removes it with the record. A lock file never changes its account, because an account
  that had it open could still hold its lock: a replacement is a new file, moved into place when it is complete.
- **Polkit rule:** `machine_login_is_fresh` checks `POLKIT_RULE` (default
  `/etc/polkit-1/rules.d/49-nopasswd.rules`) with `is_lightxdm_polkit_rule`. A historical lightXDM rule,
  a `.lightxdm.bak` backup or a `.lightxdm.absent` marker needs explicit adoption with `--set-owner`; an
  unmarked foreign rule leaves the machine eligible for a first install.
- **Dynamic scope:** `plan_install_owner` and `claim_install_owner` read and write `main`'s locals
  `install_uid`, `shared_login`, `claim_owner` and `claim_pending`; of the two, only
  `claim_install_owner` uses `sudo_ready`. `ask_update_owner` clears `install_uid`, so that `plan_install_owner`
  decides again, and sets `sudo_ready`. `claim_install_owner` reads `install_main`'s
  `non_interactive`, and `lock_machine_owner` (`lib/common.sh`) writes `main`'s `owner_lock_fd`.
- **Privileges:** `desktop_user`, `resolve_desktop_user` and `plan_install_owner` never run `sudo`.
  `machine_login_is_fresh` runs `sudo` only when `$1 == 1`. `claim_install_owner` may call
  `authenticate_sudo`. `ask_update_owner` runs `--set-owner` through `sudo` only after a yes on a terminal; an
  update never claims a machine without an owner by itself. `set_machine_owner` writes only as root and only when `preview == 0`.
  `write_machine_owner` runs with its caller's command prefix (`sudo` from `apply_install`, none from
  `set_machine_owner`).
- **`set_owner_cli_case` (`tests/cases/state-and-owner.sh`):** the case runs as real root, else under
  `unshare -r`, else from a `$root/sim` copy. The copy patches `$EUID -eq 0` and `$EUID -ne 0` with `sed`
  only in the files of the `sim_patched` list (`install.sh`, `lib/owner.sh`) and symlinks every other
  `lib/*.sh`. On the `--set-owner` path `install_main` returns at `set_machine_owner`, whose two
  comparisons are the only ones reached. On every host the case fails unless exactly one of `install.sh`
  and `lib/*.sh` defines `set_machine_owner()` and that file is in `sim_patched`. `home_link_refusal`
  (`lib/paths.sh`, not patched) compares `$EUID` too, so `--set-owner` must keep returning before it.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `desktop_user` | `resolve_desktop_user`, `perm_fix` and `home_link_refusal` (`lib/paths.sh`), `check_xauthority` (`lib/checks.sh`), `inspect_shell_hook_status` and `show_install_status` (`lib/status.sh`), `resolve_setup_shell` and `refresh_managed_shell_hooks_on_update` (`lib/shell-hooks.sh`), `run_preflight_checks` (`lib/preflight.sh`), `run_doctor` (`lib/doctor.sh`), `login_core_programs` (`lib/login-programs.sh`), `run_undo_update` (`lib/package-changes.sh`), `tests/cases/install-options.sh` | Reads `DESKTOP_USER`, `EUID`, `SUDO_USER` |
| `resolve_desktop_user` | `plan_install_owner`, `run_guided_wizard` (`lib/guided.sh`) | Reads `EUID`; writes `DESKTOP_USER` (`install_main`'s local copy); calls `desktop_user`, `log` (`lib/common.sh`) |
| `machine_login_is_fresh` | `note_fresh_machine_login`, `plan_install_owner`, `ask_update_owner`, `claim_install_owner`, `run_doctor` (`lib/doctor.sh`), `lib/package-update.sh` (indirect, outside a function), `tests/cases/uninstall.sh` | Reads `DM_STATE_FILE`, `PAM_KEYRING_STATE`, `PAM_LOGIN_BASE_STATE`, `GNOME_SESSION_TYPE_DEST`, `LOGIN_FILE`, `AUTOLOGIN_DROPIN_DIR`, `POLKIT_RULE`, `LIGHTXDM_KEYRING_LINES`, `GNOME_PAM_MARKER`. Calls `pam_path_needs_sudo` and `read_pam_file` (`lib/pam.sh`), `is_legacy_autologin_override` and `is_lightxdm_polkit_rule` (`lib/common.sh`) |
| `note_fresh_machine_login` | `plan_install_owner`, `inspect_machine_owner_status` (`lib/status.sh`) | Writes `OWNER_NOTE` when a desktop is saved but no shared state is visible; calls `machine_login_is_fresh`, `saved_install_de` and `saved_install_command` (`lib/choices.sh`), `script_cmd` (`lib/common.sh`) and `missing_hook_option` (`lib/status.sh`) |
| `plan_install_owner` | `run_install_mode` and `install_main` (`install.sh`), `ask_update_owner`, `run_preflight_checks` (`lib/preflight.sh`), `run_guided_wizard` (`lib/guided.sh`), `run_login_mode` (`lib/login-mode.sh`), `run_disk_password` (`lib/disk-password.sh`), `run_start_locked` (`lib/start-locked.sh`), `run_fix` (`lib/repair.sh`) | Reads `UPDATE_RUN`, `MACHINE_OWNER_UID`; reads and writes caller-local `install_uid`, `shared_login`, `claim_owner`, `claim_pending`; writes `OWNER_NOTE`; calls `resolve_desktop_user`, `machine_login_is_fresh`, `note_fresh_machine_login`, `login_actor_uid`, `inspect_machine_owner`, `machine_owner_matches`, `lock_machine_owner` (`lib/common.sh`) |
| `ask_update_owner` | `install_main` (`install.sh`, `--update`) | Reads `MACHINE_OWNER_UID`, `DESKTOP_USER`, `SCRIPT_DIR`, `dry_run`, `non_interactive`. Writes `install_uid`, `sudo_ready`, `OWNER_NOTE` (preview). Asks on the terminal and calls `machine_login_is_fresh`, `saved_install_de` and `saved_install_command` (`lib/choices.sh`), `missing_hook_option` (`lib/status.sh`), `script_cmd`, `check_root`, `log`, `inspect_machine_owner` (`lib/common.sh`), `authenticate_sudo` (`install.sh`), `_login_mode_sudo_script` (`lib/login-mode.sh`, `--set-owner`), `plan_install_owner` |
| `claim_install_owner` | `install_main` (`install.sh`) | Reads `install_uid`, `non_interactive`, `DESKTOP_USER`, `MACHINE_OWNER_FILE`, `MACHINE_OWNER_UID`; reads and writes `claim_pending`, `sudo_ready`; writes `shared_login`, `claim_owner`, `OWNER_NOTE`; calls `machine_login_is_fresh`, `authenticate_sudo` (`install.sh`), `check_root`, `inspect_machine_owner`, `lock_machine_owner`, `machine_owner_matches` (`lib/common.sh`) |
| `write_machine_owner` (subshell) | `set_machine_owner`, `apply_install` (`install.sh`, with a `sudo` prefix) | Reads `MACHINE_OWNER_FILE` |
| `set_machine_owner` | `install_main` (`install.sh`, `--set-owner`, through `set_owner_cli_case` in `tests/cases/state-and-owner.sh`) | Reads `EUID`, `MACHINE_OWNER_FILE`, `MACHINE_OWNER_UID`, `OWNER_NOTE`; calls `getent passwd` (treating rc 2 as a missing account and any other non-zero exit as a verification failure before any write or `sudo`), `chmod` on the live root path (`a+rx` on the owner directory before the write, `a+r` on the record after it), `chown` on a new lock file, `write_machine_owner`, `inspect_machine_owner`, `lock_machine_owner`, `script_cmd`, `log` (`lib/common.sh`) |

### `lib/verify-session.sh` (session and keyring verification)

- **Installer only:** `uninstall.sh` and `enable-autologin.sh` never source it.
- **Session homedir:** `_verify_session_gpg_query` reads `HOME`, `GNUPGHOME`, `HOME_LINK_SESSION_HOME` and
  `HOME_LINK_SESSION_GNUPGHOME` (set by `follow_home_link` in `lib/paths.sh`), so `gpgconf` and
  `gpg-connect-agent` address the session's original homedir under a trusted home link.
- **Dynamic scope:** `_verify_session_check_gpg` and `_verify_session_check_activation` write
  `run_verify_session`'s `gpg_*` and `activation_*` locals. `run_verify_session` scopes the
  `SAVED_CHOICES_*` locals for `read_install_choices`, and reads `LOGIN_FILE` and the environment
  override `PKCHECK_BIN` (default `pkcheck`).
- **Privileges:** neither entry point runs `sudo` or writes files, and `run_install_mode` refuses `EUID` 0
  before calling them. `--sync-env` is refused over SSH (`SSH_CONNECTION` or `SSH_TTY` set) and together
  with `--json`.
- **No service is started by a query:** `check_keyring_unlocked` asks the user bus with
  `busctl --user --auto-start=no call` (`busctl` ignores that option for `get-property`) and returns
  0 unlocked, 1 locked, 2 unavailable; `gpg-connect-agent` runs with `--no-autostart`.
- **`--sync-env`** repairs only what failed of the gpg-agent and activation checks:
  `gpg-connect-agent --no-autostart updatestartuptty /bye`, and
  `dbus-update-activation-environment --systemd` with the non-empty ones of
  `WAYLAND_DISPLAY`/`XDG_CURRENT_DESKTOP` or `DISPLAY`/`XAUTHORITY`. It then reruns only those two
  checks; the exit status (0 or 1) covers all checks of the run. With `--dry-run` it prints
  `would run: <command>` instead.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `check_keyring_unlocked` | `run_verify_session`, `run_install_mode` (`install.sh`, `--check-keyring`), CLI tests in `tests/cases/templates-and-keyring.sh` and `tests/qemu/vmtest.py` | None (calls `json_str`, `json_str_or_null`, `log` in `lib/common.sh` and `busctl`) |
| `_verify_session_gpg_query` | `_verify_session_check_gpg`, `run_verify_session` | Reads `HOME`, `HOME_LINK_SESSION_HOME`, `GNUPGHOME`, `HOME_LINK_SESSION_GNUPGHOME` (restores session env locally for `gpgconf --list-dirs agent-ssh-socket`, `gpg-connect-agent --no-autostart 'GETINFO std_startup_env' /bye`, and `gpg-connect-agent --no-autostart updatestartuptty /bye`) |
| `_verify_session_same_display` | `_verify_session_check_gpg`, `_verify_session_check_activation` | None; compares its arguments only (a trailing `.0` screen number of `DISPLAY` is ignored) |
| `_verify_session_check_gpg` | `run_verify_session` | Reads `SSH_AUTH_SOCK`, `WAYLAND_DISPLAY`, `DISPLAY`; writes `run_verify_session` locals `gpg_status`, `gpg_detail`, `gpg_fix`; calls `_verify_session_gpg_query`, `_verify_session_same_display`, `doc_path` (`lib/common.sh`), `gpgconf`, `gpg-connect-agent` |
| `_verify_session_check_activation` | `run_verify_session` | Reads `WAYLAND_DISPLAY`, `DISPLAY`; writes `run_verify_session` locals `activation_status`, `activation_detail`, `activation_fix`, `activation_var`; calls `_verify_session_same_display`, `systemctl` |
| `run_verify_session` | `run_install_mode` (`install.sh`, `--verify-session`), CLI tests in `tests/cases/verify-session.sh`, `tests/cases/cli.sh` and `tests/cases/diagnostics-paths.sh` | Reads `LOGIN_FILE`, `HOME`, `XDG_SESSION_ID`, `WAYLAND_DISPLAY`, `DISPLAY`, `XDG_CURRENT_DESKTOP`, `XAUTHORITY`, `SSH_AUTH_SOCK`, `SSH_CONNECTION`, `SSH_TTY`, `PKCHECK_BIN`, `GNUPGHOME`, `HOME_LINK_SESSION_HOME`, `HOME_LINK_SESSION_GNUPGHOME` (the last three via `_verify_session_gpg_query`); scopes `SAVED_CHOICES_*` local (`NO_PACKAGES`, `PACKAGES`, `KEYRING` unread, `SC2034` standalone); calls `check_keyring_unlocked`, `_verify_session_gpg_query` (`updatestartuptty` with `--no-autostart` under `--sync-env`), `_verify_session_check_gpg`, `_verify_session_check_activation`, `log`, `script_cmd`, `doc_path`, `json_str`, `json_str_or_null` (`lib/common.sh`), `read_install_choices` (`lib/choices.sh`), `xinitrc_template` (`lib/sessions.sh`), `needs_gnome_session_type`, `gnome_pam_restore_cmd`, `keyring_unlock_removed`, `pam_restore_hint` (`lib/pam.sh`), `resolve_setup_gpg` (`lib/gpg.sh`), `loginctl`, `$pkcheck_bin`, `dbus-update-activation-environment` |

### What stays in `install.sh`

- Top-level constants and state stay in `install.sh`, because a module holds functions only (see
  [Script modules](#script-modules)): `DM_LIST`, `DISPLAY_MANAGER_LINK`, `SYSTEMD_DEFAULT_UNIT_DIRS`,
  `DM_STATE_FILE`, the PAM constants, `LIGHTXDM_KEYRING_LINES`, the `GNOME_PAM_*` lines,
  `SHELL_HOOK_{BEGIN,END}`, `GPG_CONF_{BEGIN,END}` and `DESKTOP_USER=""`.
- A new module follows the "Adding a module" bullet in
  [Packaging, lint and fixtures](#packaging-lint-and-fixtures). Fixtures that copy or symlink the whole
  `lib/` directory pick it up by themselves. `set_owner_cli_case` does too, but it patches `$EUID` only in
  `install.sh` and `lib/owner.sh` (see that section above).

#### Option parsing

- **Option variables are `install_main` locals:** `install_main` declares every variable that
  `parse_install_args` assigns, plus `seen_opts`, `usage`, `help_cmd` and `argument_count`, as `local`.
  `parse_install_args` declares only its scratch `opt`, so its assignments and the appends of
  `record_seen_opt` land in `install_main`'s locals through dynamic scope. A new option needs its `local`
  line in `install_main`.
- **Same shell:** `parse_install_args` is not called in a subshell, so its `exit 0` (`--help`) and
  `exit 1` (errors) end the script. `shift` works on its own copy of the arguments; after the parse
  `install_main` uses them only to run itself again with a ready session chosen in the menu.
- **Checks after the parse stay in `install_main`:** the `--set-owner` argument count and the `--json`,
  `--gpg-ssh` and `--gpg-replace-pinentry` pairings mix `return` and `exit`, and the first one reads
  `argument_count`.
- **No `lib/` module:** standalone ShellCheck of a module would flag every option assignment (`SC2034`)
  and the unassigned `usage` (`SC2154`). Tests can drive the parse by sourcing `install.sh` and calling
  `parse_install_args` from a function that declares the locals.

#### `install_main` phases

- **Why the phases stay in `install.sh`:** `resolve_install_desktop`, `print_install_summary`,
  `apply_install`, `run_install_mode` and the helpers `record_seen_opt` and `only_options_seen` read
  and write locals of `install_main` and of `main` (`install_uid`, `shared_login`, `claim_owner`,
  `claim_pending`, `sudo_ready`) through dynamic scope. In one file `shellcheck -x -a install.sh`
  sees each declaration and its uses; in a `lib/` module they would need standalone
  `SC2154`/`SC2034` directives.
- **Shared variables:** `install_main` declares all of them: the option and mode locals, `seen_opts`,
  `real_user`, `template`, `is_wayland`, `session_dotfile`, `manual_start`, `login_shell`,
  `shell_profile`, `shell_hint`, `SHELL_HOOK_STATUS_PATH`, `SHELL_HOOK_STATUS_STATE`,
  `SHELL_HOOK_STATUS_TEXT`, `mode_rc`, `mode_dispatch`, `saved_args`, `update_dotfile_action` and
  `mode_cmd`. No phase or helper may declare one of them `local`; each declares only its own scratch
  variables.
  - `login_shell`, `shell_profile`, `shell_hint`, `SHELL_HOOK_STATUS_PATH`, `SHELL_HOOK_STATUS_STATE`
    and `SHELL_HOOK_STATUS_TEXT` belong to `install_main` because `note_login_shell_start` writes them and
    `print_install_summary` reads them.
  - `setup_shell` holds what `--setup-shell` said until `install_main` replaces `none` with nothing and nothing with what
    `missing_hook_option` finds, just before the preview. The preview and `apply_install` then treat both alike.
  - `install_step` and `completed_steps` are globals because the `EXIT` trap of `apply_install` runs
    after the locals are gone. `RECORDED_PACKAGES` is a global that `lib/desktops.sh` fills.
- **Recording options:** `parse_install_args` calls `record_seen_opt "$opt"` once after `esac`, so every
  option arm is recorded without its own line and an arm that exits early never is. A repeated option
  is stored once, so repeating an allowed flag stays allowed. `seen_opts` must stay a local of
  `install_main`: the recursive `install_main "${saved_args[@]}"` of `--update` starts with an empty
  list. `only_options_seen <allowed...>` returns `0` only if every recorded option is one of its
  arguments.
- **Helpers outside the parser:** `record_seen_opt` and `only_options_seen` stay outside
  `parse_install_args`. One `awk` reader, `install_option_specs` (`tests/fixtures.sh`), reads the body
  of `parse_install_args()` for its option arms; `tests/cases/cli.sh` and `tests/cases/completions.sh`
  take their option lists from it.
- **Modes guarded by argument count:** `--set-owner` (in `install_main`), `--shell-snippet`,
  `--check-keyring`, `--verify-session`, `--session-log` and `--guided` (in `run_install_mode`) compare
  `argument_count`, so they refuse every new option and a repeated flag without an edit.
  `--list-packages` first runs its targeted guards, whose messages are pinned, then a catch-all
  `only_options_seen` that accepts `--no-packages`, `--no-polkit-rule` and `--non-interactive` and
  ignores them.
- **Mode order and messages:** the first matching mode block in `run_install_mode` wins. The order of
  the blocks and the text of their refusal messages are pinned
  (`tests/cases/cli-exclusive-mode-verdicts.tsv`).
- **Return codes of `run_install_mode`:** `install_main` calls `run_install_mode || mode_dispatch=$?`
  and dispatches on the result:
  - `0`: a mode was handled; its exit status is in `mode_rc`.
  - `1`: no mode ran, so the install continues. The `--pam-only` and `--install-session` blocks may have
    set `de`, `de_specified`, `pam_only_saved`, `no_packages`, the `install_session*` variables and
    `INSTALL_SESSION_GNOME_TEMPLATE` on the way.
  - `2`: hand-off. `install_main` runs `mode_cmd`, `--guided` or `--update` itself (below).
  - any other value: `install_main` logs `Unexpected install-mode dispatch result` and returns non-zero
    before any install step (`install_mode_dispatch_guard_case` in `tests/cases/cli.sh`).
- **`set -e` is off inside `run_install_mode`:** the `||` in that call switches it off in everything the
  function calls, even in a subshell that runs `set -e` itself. So inside `run_install_mode`:
  - A command that must stop at its first failed write (`show_install_status`,
    `list_desktop_sessions`, `init_xinitrc_template`) goes into `mode_cmd`, followed by `return 2`.
  - Every other command takes its status explicitly: `|| mode_rc=$?` or `|| exit $?`.
  - An error exit is `|| { mode_rc=1; return 0; }`, never `|| return 1`: `1` means "continue with the
    install".
- **Hand-off in `install_main`:** the `2)` branch runs `"${mode_cmd[@]}"`, `run_guided_wizard "$dry_run"`
  and the `--update` install outside `||`, where `set -e` is on, so a failing step of `apply_install`
  reaches its `EXIT` trap.
  - For `--update`, `run_install_mode` only validates: it copies `dotfile_updates` into
    `update_dotfile_action`, clears `dotfile_updates` and returns `2`. `install_main` then runs the
    owner question (`ask_update_owner`), the `sudo` probe, `start_update_run`, `saved_install_args` and the
    `Updating with the saved choices` line, so a failed stderr write stops before `sudo -v`
    (`update_sudo_write_error_case` in `tests/cases/cli.sh`). A finished live update ends with
    `check_after_update` (`lib/doctor.sh`), which never changes its status.
  - With `--dotfile-updates` the recursive install runs in a subshell that turns `set -e` back on. A
    non-zero status returns before `run_dotfile_updates`.
- **`authenticate_sudo`** exits 1 when its first `log` line fails. `run_fix` (`lib/repair.sh`) and
  `run_login_mode` (`lib/login-mode.sh`) call it with `set -e` off and would otherwise reach `sudo -v`
  after a failed stderr write (`auth_sudo_write_error_case` in `tests/cases/cli.sh`).
- **`resolve_install_desktop`** exits `0` when the user quits the menu (`menu_rc` 2) and `1` on EOF, an
  error or in a preview that would have to ask. It is called bare under `set -e`, after every check that
  can stop the install without a password and before `sudo`. A desktop that it took without a question is
  in `found_de`; `install_main` detects again under the lock and stops if the answer is another one.
- **`apply_install`, then `print_install_summary`,** are called bare under `set -e`, so a failing step
  aborts with its own status. `apply_install` arms the `EXIT` trap and disarms it after
  `save_install_choices`.
- **Which launcher TTY1 starts:** `dotfiles/.bash_profile` and the zsh and fish blocks (`print_shell_snippet` in
  `lib/shell-hooks.sh`) start `~/.wayland-session` if it is a regular executable file (`-f` and `-x`), else `startx` if
  the command exists. `status_collect_tty1` (`lib/status.sh`) holds the same test. `tty1_started_desktop`
  (`lib/doctor.sh`) also asks for a regular `~/.xinitrc`, and `run_session_log` goes on with `startx` where there is none.
  Change them all together.
- **End of an update:** whatever changes something calls `update_note` (`lib/common.sh`), and `print_install_summary` prints
  the notes or `Nothing changed.` The PAM steps write some files in a subshell, which can leave no note, so `apply_install`
  compares inode and time of those files before and after. What the user has to know about the setup itself (which launcher
  TTY1 starts, a missing file, a pause) comes from the `--doctor` checks behind the list; do not repeat it in the summary.

#### Fenced-block helpers

`_normalize_abs_dir_path`, `_resolve_env_shell_hook_relpath`, `_check_home_relpath_safe`,
`_check_fenced_block_markers` and `_write_managed_fenced_block` stay in `install.sh`, as do the marker
constants `SHELL_HOOK_BEGIN`, `SHELL_HOOK_END`, `GPG_CONF_BEGIN` and `GPG_CONF_END`:

- not in `lib/common.sh`, which would load installer-only helpers into `uninstall.sh` and
  `enable-autologin.sh` (`cleanup_shell_hooks` (`lib/uninstall-home.sh`) has its own `awk` marker
  logic);
- not in `lib/shell-hooks.sh` or `lib/gpg.sh`, which would make `lib/gpg.sh`, `lib/status.sh` and
  `lib/dotfiles.sh` depend on a sibling feature module;
- not in `lib/paths.sh`, which guards paths and does not edit text blocks.

Give them a module only when a third installer feature manages a fenced block. Both marker helpers
already take the markers as arguments.

#### Functions in `install.sh`

| Function | Reason |
| --- | --- |
| `check_pacnew_rollback_copy` | Shared `--take-pacnew` rollback-copy symlink/type check called by `preview_pam_only` (read-only) and `install_main` (with `sudo` probes) |
| `take_pacnew_restore` | `--take-pacnew` undo called by `take_pacnew_exit` and `install_main`'s post-write check: puts back the login file (stage 2), the PAM records and the earlier rollback copy; reads the `TAKE_PACNEW_*` globals |
| `take_pacnew_exit` | EXIT hook `install_main` sets for a live `--take-pacnew` run: undoes an unfinished takeover, names the command to run again (with the run's own `--de`, and `--keyring` or `--no-keyring`, which `install_main` keeps in `TAKE_PACNEW_ARGS` through `pam_restore_hint`), cleans up and keeps the exit status |
| `take_pacnew_cleanup` | Removes a staged rollback copy (`TAKE_PACNEW_STAGED`), the kept-aside earlier one and the private `TAKE_PACNEW_TMP` directory (callers: `take_pacnew_exit`, `install_main`) |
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
| `check_autostart_delay_path` | Validates `--autostart-delay` values (`1-30` or `off`) and path safety (callers: `apply_autostart_delay`, `_write_lightxdm_config_file` indirect, `check_home_settings`) |
| `check_crash_window_path` | Validates `--crash-window` values (`30-300` or `default`) and path safety (callers: `apply_crash_window`, `_write_lightxdm_config_file` indirect, `check_home_settings`) |
| `check_session_journal_path` | Validates `--session-journal` values (`on` or `off`) and path safety (callers: `apply_session_journal`, `_write_lightxdm_config_file` indirect, `check_home_settings`) |
| `login_file_lacks_setting` | Succeeds and logs one note when the login file of bash, zsh or fish (one from v1.1.0, the zsh or fish block of its guide, or the user's own start) never names the given `~/.config/lightxdm/<name>` setting; a zsh or fish file that starts nothing gets none, and neither does a `~/.bash_profile` in a preview (callers: `apply_autostart_delay`, `apply_crash_window`, `apply_session_journal`, `print_install_summary`) |
| `apply_autostart_delay` | Atomically writes or removes `~/.config/lightxdm/autostart-delay` without `sudo` (callers: `apply_home_settings`, `apply_install`) |
| `apply_crash_window` | Atomically writes or removes `~/.config/lightxdm/crash-window` without `sudo` (callers: `apply_home_settings`, `apply_install`) |
| `apply_session_journal` | Atomically creates or removes `~/.config/lightxdm/session-journal` without `sudo` (callers: `apply_home_settings`, `apply_install`) |
| `check_home_settings` / `apply_home_settings` | Check, and write or preview, the settings given with `--autostart-delay`, `--crash-window` and `--session-journal`; read `install_main`'s locals of these names through dynamic scope (callers: `run_install_mode`, `install_main`) |
| `main` | Entry point; scopes the owner and lock locals the modules write through dynamic scope |
| `record_seen_opt` / `only_options_seen` | Dynamic-scope option-recording and allowlist helpers for `install_main`'s `seen_opts` array; kept beside `parse_install_args` with zero `$EUID` checks or new ShellCheck suppressions |
| `refuse_options` | Ends every refusal of the command line through `option_error` (`lib/common.sh`); reads `install_main`'s `help_cmd`, which names `lightxdm-update` when `--update` comes first |
| `parse_install_args` | Option parser called only by `install_main`; sets its option locals and records `seen_opts` through dynamic scope |
| `resolve_install_desktop` | Desktop detection and menu phase; reads/writes `install_main`'s `de` through dynamic scope with only its own scratch locals |
| `warn_screen_lock` | Screen-lock warning that both branches of `print_install_summary` print; reads `de` through dynamic scope |
| `warn_gnome_needs_owner` | Warning of a home-only `preview_install` and `print_install_summary` that GNOME will not start on TTY1 for this account; reads `de`, `real_user` and `installing_template` through dynamic scope |
| `print_install_summary` | Read-only completion phase: the changes of an update (`update_changes`), else the summary for the login owner (with the console-keymap warning) or for a home-only run; reads `install_main`'s and `main`'s locals through dynamic scope with only its own scratch locals |
| `note_login_shell_start` | Warning of `apply_install` and the preview in `install_main` that the login shell starts no desktop on TTY1; takes the session template and the shell whose block the run writes; writes `install_main`'s shell-hook summary locals through dynamic scope |
| `note_unasked_changes` | Notes of an install and its preview (caller: `install_main`): the end of a display manager's login without a password, and a saved choice that the command leaves out, including a saved keyring other than the one that `session_file_keyring` chose, and a login of the user's own on TTY1 that a first install leaves alone (`tty1_plan` `own`). It says nothing in an update; reads `install_main`'s and `main`'s locals through dynamic scope |
| `apply_install` | Live-apply phase owning the `EXIT` trap and `save_install_choices`; reads and writes `install_main`'s locals through dynamic scope |
| `run_install_mode` | Exclusive-mode dispatcher and option-combination validator; holds the `$EUID` checks of the exclusive and standalone modes and reads/writes `install_main`'s and `main`'s locals through dynamic scope |
| `install_main` | Entry-point orchestrator; declares the shared locals, runs post-parse checks, `run_install_mode` dispatch (explicit `1)` continuation, `mode_cmd` and recursive `--guided`/`--update` outside `\|\|`, and fail-closed `*)` guard), preview, elevation (`$EUID` in `install_main`), pre-apply checks and the remaining named phases |

### `lib/uninstall-display-managers.sh` (display-manager rollback)

- **Shared rules** (file mode, no `$EUID` comparison, test sims): see
  [What stays in `uninstall.sh`](#what-stays-in-uninstallsh).
- **Source point:** `uninstall.sh`, after `lib/uninstall-pam.sh` and before `lib/uninstall-preview.sh`.
- **Unit names:** `load_dm_state_records` judges each record unit with `valid_dm_unit`
  (`lib/common.sh`); `lib/display-managers.sh` is installer-only.
- **Settings and caller-scoped variables:** reads `DM_STATE_FILE`, `DISPLAY_MANAGER_LINK` and the env
  override `SYSTEMD_UNIT_DIRS`. `load_dm_state_records` writes its caller's `dm_units`, `dm_records`
  and `dm_state_issue`. `dm_block_fix` writes its caller's `dm_why`, `dm_fix`, `dm_target` and
  `dm_kept`. `reenable_recorded_display_managers` reads `main`'s `dm_units` and `dm_records` and
  writes `main`'s `re_enabled`, `failed` and `dm_dir`.
- **Preview and privileges:** never runs `sudo` (`main` runs as root). With `$2 == 1`
  `restore_dm_link` only calls `dry_action` and `dry_warn_out` (`uninstall.sh`). The live path runs
  `systemctl link` and `systemctl enable`, removes a dangling `display-manager.service`
  (`remove_kept_dangling_alias`), and removes or rewrites `DM_STATE_FILE`.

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

### `lib/uninstall-pam.sh` (login PAM rollback)

- **Shared rules** (file mode, no `$EUID` comparison, test sims): see
  [What stays in `uninstall.sh`](#what-stays-in-uninstallsh).
- **Source point:** `uninstall.sh`, right after `lib/uninstall-home.sh` and before
  `lib/uninstall-display-managers.sh`. `shared_login_state_present` stays in `uninstall.sh`: it also
  reads the Polkit and autologin state for `main`'s owner probe.
- **Settings and caller-scoped variables:** reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`,
  `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`, `GNOME_SESSION_TYPE_DEST`,
  `PAM_LOGIN_BASE_STATE` and `PAM_KEYRING_STATE`. `plan_gnome_pam_removal` writes its caller's
  `gnome_pam_sed`, `gnome_config_in_use` and `gnome_pam_issue`; `plan_keyring_pam_removal` writes its
  caller's `keyring_pam_sed`, `keyring_hits` and `keyring_pam_issue`;
  `validate_missing_login_pam_backup` writes `pam_backup_issue`; `restore_login_pam_backup` (preview)
  writes `preview_uninstall`'s `pam_status` and `pam_keep_backup`.
- **Use from `enable-autologin.sh`:** `publish_autologin` calls `login_pam_backup`,
  `unproven_keyring_lines_warning`, `uninstall_login_pam` and `warn_remaining_keyring_pam` in the shell where `run_login_mode` sourced
  `uninstall.sh` first. The module's source line in `uninstall.sh` is what defines them there.
- **Before restoring login,** `plan_pam_cleanup` checks `pam-keyring` for both full and
  `--keyring-only` rollback, `pam-login-base` for full rollback only, and the GNOME config only when
  `plan_gnome_pam_removal` finds no surviving reference. For a readable regular GNOME config outside
  the template history, both previews name the `.lightxdm-edited` copy. A failed save or a visible
  non-regular file at a removal or copy path stops rollback before it changes login or consumes its backup. Removing
  a symlink leaves its target alone. The preview reports `pam.status` as `needs-review` for a
  visible type error and omits later actions. An inaccessible config gets `unknown-needs-root`.
  See cases 56a and 64 in `tests/cases/options-rollback.sh` and the GNOME uninstall rows in
  `tests/cases/packages.sh`.
- **Preview and privileges:** never runs `sudo`. `restore_login_pam_backup` with `$2 == 1` only records
  the plan (`dry_action`); live runs publish through `publish_login_pam_file` (`lib/common.sh`) and
  remove state files.
- **Lint:** standalone ShellCheck wants `SC2034` on `pam_status` and `pam_keep_backup` in
  `restore_login_pam_backup` and on `keyring_hits` in `plan_keyring_pam_removal` and
  `uninstall_login_pam`.
- **Fixtures:** `tests/cases/packages.sh` and `tests/cases/sessions.sh` call `uninstall_login_pam` and
  `login_pam_backup` after `source "$1/uninstall.sh"` from the repository. `$lm_case/sim`
  (`tests/cases/login.sh`) runs `uninstall.sh --keyring-only` and exercises this module.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `pam_matches_backup_stream` | `restore_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | None (compares stdin with `$1`) |
| `plan_gnome_pam_removal` | `uninstall_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | Reads `LOGIN_FILE`, `GNOME_PAM_MARKER`, `GNOME_PAM_TTY_GATE`, `GNOME_PAM_ENV_LINE`; writes caller-local `gnome_pam_sed`, `gnome_config_in_use`, `gnome_pam_issue` |
| `plan_keyring_pam_removal` | `uninstall_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`; checks exact-line probes explicitly and writes caller-local `keyring_pam_sed`, `keyring_hits`, `keyring_pam_issue` |
| `validate_missing_login_pam_backup` | `restore_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | Reads `LOGIN_FILE`; writes caller-local `pam_backup_issue`; calls `pam_auth_stack_problem` (`lib/common.sh`) |
| `restore_login_pam_backup` | `restore_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`, `$2=1`) | Reads `LOGIN_FILE`, `GNOME_PAM_MARKER`; writes `preview_uninstall`'s `pam_status`, `pam_keep_backup` in preview; calls `dry_action` (`uninstall.sh`), `publish_login_pam_file` (`lib/common.sh`) |
| `login_pam_backup` | `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`), `tests/cases/sessions.sh` | Reads `LOGIN_FILE` |
| `restore_login_pam` (subshell) | `uninstall_login_pam` | Reads `LOGIN_FILE`; calls `validate_missing_login_pam_backup`, `restore_login_pam_backup`, `pam_matches_backup_stream`, `publish_login_pam_file` (`lib/common.sh`) |
| `plan_pam_cleanup` | `uninstall_login_pam`, `preview_shared_uninstall` (`lib/uninstall-preview.sh`, `$3=1`), `check_login_pam_before_polkit_error` (`uninstall.sh`) | Reads `GNOME_SESSION_TYPE_DEST`, `PAM_LOGIN_BASE_STATE`, `PAM_KEYRING_STATE`. Sets caller-local `gnome_edit_copy`, `pam_cleanup_issue` on failure and `pam_cleanup_targets` on live success. Calls `is_past_lightxdm_template` (`lib/common.sh`) and, in preview, `path_needs_sudo`. |
| `uninstall_login_pam` | `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`), `tests/cases/{packages,sessions}.sh` | Scopes `gnome_pam_sed`, `gnome_config_in_use`, `gnome_pam_issue`, `keyring_pam_sed`, `keyring_hits`, `keyring_pam_issue`, `pam_cleanup_targets`, `pam_cleanup_issue`, `gnome_edit_copy` locally. Calls `plan_gnome_pam_removal`, `plan_keyring_pam_removal`, `plan_pam_cleanup`, `save_edited_system_file` (`lib/common.sh`), `restore_login_pam`. |
| `unproven_keyring_lines_warning` | `main` (`uninstall.sh`, before `uninstall_login_pam` can remove a restored backup), `publish_autologin` (`enable-autologin.sh`, likewise), `preview_shared_uninstall` (`lib/uninstall-preview.sh`) | Reads `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`; replaces the `warn_remaining_keyring_pam` sentence where it prints |
| `kept_login_backup_hint` | `main` (`uninstall.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`) | Reads `LOGIN_FILE` |
| `warn_remaining_keyring_pam` | `main` (`uninstall.sh`), `publish_autologin` (`enable-autologin.sh`) | Reads `LOGIN_FILE`; calls `pam_has_keyring_rule` (`lib/common.sh`) |

### `lib/uninstall-preview.sh` (dry-run preview collectors)

- **Shared rules** (file mode, no `$EUID` comparison, test sims): see
  [What stays in `uninstall.sh`](#what-stays-in-uninstallsh).
- **Source point:** `uninstall.sh`, right after `lib/uninstall-display-managers.sh` and before
  `shared_login_state_present`.
- **Settings and caller-scoped variables:** reads `LOGIN_FILE`, `GNOME_SESSION_TYPE_DEST`,
  `PAM_LOGIN_BASE_STATE`, `PAM_KEYRING_STATE`, `POLKIT_RULE`, `OVERRIDE_DIR`, `DM_STATE_FILE`,
  `DISPLAY_MANAGER_LINK`, `SCRIPT_DIR`, `TARGET_HOME`, `MACHINE_OWNER_UID`, `OWNER_NOTE`,
  `DRY_RUN_JSON` and `DRY_LAST_EDITED_DEST`, and resets and reads the `DRY_*` globals that
  `uninstall.sh` declares and `lib/uninstall-home.sh` fills. `preview_uninstall` reads `main`'s
  `shared_login` through dynamic scope and declares the `*_status`, `backup_file`, `keyring_only` and
  `preview_stopped` locals that the stop helpers and `preview_shared_uninstall` write.
- **Preview and privileges:** read-only and never runs `sudo`. Prints the dry-run plan, or the `--json`
  object through `json_printf`, `json_printf_or_null` and `print_json_string_array` (`lib/common.sh`). It
  calls the `$EUID` helpers `path_needs_sudo` and `autologin_hint_user`, which stay in
  `uninstall.sh`; the simulated-root results of Cases 59, 60, 63 and 65
  (`tests/cases/options-rollback.sh`) depend on both being patched there.
- **Lint:** standalone ShellCheck wants `SC2034` on `saved_state_home` in `preview_keep_home_state`
  (scoped for `resolve_uninstall_state_dir` in `lib/uninstall-home.sh`) and `SC2154` on `shared_login`
  in `preview_uninstall` (scoped in `uninstall.sh` `main`).

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `preview_keep_home_state` | `preview_owner_blocked`, `preview_dm_state_blocked`, `preview_pam_needs_review`, `preview_polkit_needs_review`, `preview_autologin_refused` | Reads `TARGET_HOME`; writes `DRY_STATE_DIR`, `DRY_STATE_DIR_STATUS`; scopes `state_dir`, `saved_state_home` (`SC2034` standalone) local for `resolve_uninstall_state_dir` (`lib/uninstall-home.sh`) |
| `preview_owner_blocked` | `preview_uninstall` | Reads `MACHINE_OWNER_UID`, `keyring_only`; writes `preview_stopped`, the `*_status` locals (optional `$2` overrides `pam_status`, defaulting to `kept`, when root cannot check an unowned PAM file) and `DRY_NEEDS_ROOT`; calls `preview_keep_home_state` and `dry_warn_err` (`uninstall.sh`) |
| `preview_dm_state_blocked` | `preview_shared_uninstall` | Reads `backup_file`; writes `preview_stopped`, the `*_status` locals and `pam_keep_backup`; calls `dry_warn_err` |
| `preview_pam_needs_review` | `preview_shared_uninstall` | Reads `keyring_only`, `backup_file`; writes `preview_stopped`, the `*_status` locals, `pam_keep_backup`, `gnome_hits`, `keyring_hits` and `pam_residual_warning`; calls `dry_warn_err` |
| `preview_polkit_needs_review` | `preview_shared_uninstall`, `preview_uninstall` | Reads `MACHINE_OWNER_UID`, `keyring_only`, `backup_file`; writes `preview_stopped`, the `*_status` locals (`polkit_status="needs-review"`), `pam_keep_backup` (when `$2=1`), `gnome_hits`, `keyring_hits`, `pam_residual_warning` and `DRY_NEEDS_ROOT`; calls `preview_keep_home_state` and `dry_warn_err` |
| `preview_autologin_refused` | `preview_shared_uninstall` | Writes `preview_stopped`, `autologin_status`, `polkit_status`, `dm_status`; calls `dry_warn_err` |
| `preview_shared_uninstall` | `preview_uninstall` | Reads `keyring_only`, `backup_file`, `override_dir`, the shared-state settings above and `DRY_LAST_EDITED_DEST`. Writes `preview_uninstall`'s status locals. Calls `path_needs_sudo`, `autologin_hint_user`, `plan_polkit_rollback` and the `dry_*` helpers (`uninstall.sh`), `save_edited_dotfile` (`lib/uninstall-home.sh`), the PAM and display-manager helpers (`lib/uninstall-pam.sh`, including `plan_keyring_pam_removal`, and `lib/uninstall-display-managers.sh`), `is_legacy_autologin_override`, `is_lightxdm_prompt_dropin`, `tty1_login_dropin` and `pam_has_keyring_rule` (`lib/common.sh`); checks the stream producer and `pam_matches_backup_stream` separately, routes PAM failures through `preview_pam_needs_review` and Polkit planning failures (selected metadata directories and comparison failures) through `preview_polkit_needs_review` before emitting actions, applies the classified `polkit_plan` result, and computes missing-login residual keyring state from the validated backup |
| `preview_uninstall` | `main` (`uninstall.sh`, `--dry-run [--json]`) | Reads `DRY_RUN_JSON`, `OWNER_NOTE`, `OVERRIDE_DIR`, `MACHINE_OWNER_UID`, `main`'s `shared_login` (`SC2154` standalone); resets and reads the `DRY_*` globals; calls `preview_shared_uninstall`, `preview_owner_blocked` (for a missing or invalid owner with shared settings, or `needs-review` when root cannot check PAM), `preview_polkit_needs_review` (when root cannot check an unowned Polkit rule), `preview_home_dotfiles` (`lib/uninstall-home.sh`), `json_printf`, `json_printf_or_null`, `print_json_string_array`, `pacnew_rollback_copy_state` and `pacnew_rollback_prev_copies` (`lib/common.sh`), and suppresses ownership release when a shared status is unknown or `needs-review`; after the owner checks, `dry_note`s each kept `--take-pacnew` rollback copy (regular or symlink: `sudo rm --`; not regular: `sudo mv -T --backup=numbered`) and each earlier copy |

### `lib/disk-initramfs.sh` (busybox mkinitcpio hook for disk passphrase reuse)

- **Purpose:** Installs, renews, removes and checks the `mkinitcpio` runtime hook (`initcpio/hooks/lightxdm`), build hook (`initcpio/install/lightxdm`) and drop-in (`initcpio/lightxdm.conf`) that ask for the LUKS passphrase before `encrypt` and leave it in root's user keyring (key `cryptsetup`, 150 s) for the TTY1 login. The runtime hook steps aside without `cryptdevice` and with `cryptkey`, `crypto`, `/crypto_keyfile.bin`, an already opened mapper or a running `plymouth`. With `rd.debug` it steps aside too, because the shell then writes every command with its words to the console and into a log. It never puts the passphrase on a command line, in an environment variable or outside the RAM disk.
- **Settings & paths:** `INITCPIO_HOOK_SOURCES` lists the shipped files, `initcpio_hook_files` their places; the drop-in comes last because it turns the hook on. Tests point `INITCPIO_ROOT` at a folder that stands for `/`, `KERNEL_MODULES_DIR` and `KERNEL_CMDLINE_FILE` at stand-ins for `/usr/lib/modules` and `/proc/cmdline`.
- **Safe publication & rollback:** `_initcpio_publish` stages the new files beside the old ones with mode `0644`, keeps the old ones for a rollback by rename, builds a trial image (`mkinitcpio -k <running> --nopost -g <tmp>`) in a private `0700` folder and wants `hooks/lightxdm`, `hooks/encrypt` and `usr/bin/keyctl` in its `lsinitcpio` list before it runs `mkinitcpio -P`. After a failure or `HUP`/`INT`/`TERM` it puts the old files back and, when `mkinitcpio -P` had started, runs it once more; if that fails too, the last line says not to restart before `mkinitcpio -P` ends without an error. Both it and `remove_initcpio_hook` save an edited regular file as `<file>.lightxdm-edited` before they replace or remove it; a rollback leaves that copy. `remove_initcpio_hook` takes only the drop-in away before `mkinitcpio -P`. A failure or `HUP`/`INT`/`TERM` during the rebuild ends with an error that says not to restart, because `mkinitcpio` writes straight into the old image when the file system is nearly full, and it leaves the two scripts, which `disk_password_hook_present` finds when the command is repeated. After a success, or without `mkinitcpio`, they go too.
- **Package & lint:** `/usr/share/lightxdm/lib/disk-initramfs.sh` and `/usr/share/lightxdm/initcpio/` (`aur/aurgen.install.yaml`, no extra package dependency); listed in `lint.sh` `scripts=()` with `initcpio/hooks/lightxdm` and `initcpio/install/lightxdm`. Tested by `tests/cases/disk-initramfs.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `initcpio_hook_files` | `initcpio_hook_is_current`, `_initcpio_publish`, `remove_initcpio_hook`, `refresh_initcpio_hook`, `disk_password_hook_present`, `preview_disk_password` and `preview_disable_disk_password` (`lib/disk-password.sh`), `doctor_check_pam` (`lib/doctor.sh`), `machine_login_is_fresh` (`lib/owner.sh`), `preview_shared_uninstall` (`lib/uninstall-preview.sh`) | Reads `INITCPIO_ROOT`; fills the array that the caller names |
| `_initcpio_file_match` | `initcpio_hook_is_current`, `_save_edited_initcpio_file`, `refresh_initcpio_hook` | Reads `SCRIPT_DIR` and `dotfiles/template-history.sha256`; prints `current` or `past` for an unedited shipped file |
| `initcpio_hook_is_current` | `initcpio_hook_problem`, `install_initcpio_hook`, `enable_disk_password_root`, `preview_disk_password` and `run_disk_password` (`lib/disk-password.sh`) | Reads `INITCPIO_HOOK_SOURCES`; calls `_initcpio_file_match` |
| `_initcpio_mkinitcpio_cmd` | `_initcpio_publish`, `remove_initcpio_hook` | Reads `INITCPIO_ROOT`, and only then sets `MKINITCPIO_CONF`, `MKINITCPIO_PRESETS`, `MKINITCPIO_HOOKS` and `MKINITCPIO_INSTALL` for the command |
| `_initcpio_config` (subshell) | `initcpio_hook_problem`, `disk_password_problem` (`lib/disk-password.sh`) | Reads `INITCPIO_ROOT`; sources the configuration file `$1` and its drop-ins as `mkinitcpio` does and prints the entries of `HOOKS` and `FILES` |
| `initcpio_hook_problem` | `disk_password_problem` (`lib/disk-password.sh`), `tests/cases/disk-initramfs.sh` | Reads `INITCPIO_ROOT`, `KERNEL_MODULES_DIR`, `KERNEL_CMDLINE_FILE`. Checks the running kernel's modules only if `initcpio_hook_is_current` fails. |
| `_save_edited_initcpio_file` | `_initcpio_publish`, `remove_initcpio_hook`, `preview_disk_password` (`lib/disk-password.sh`) | Checks against `INITCPIO_HOOK_SOURCES` with `_initcpio_file_match`. Previews a copy or calls `log` and `save_edited_system_file` (`lib/common.sh`). |
| `_initcpio_publish` (subshell, with nested `_run_interruptible`, `_on_signal`, `_finish`) | `install_initcpio_hook`, `refresh_initcpio_hook` | Reads `SCRIPT_DIR`, `INITCPIO_HOOK_SOURCES`; calls `_save_edited_initcpio_file`, `_initcpio_mkinitcpio_cmd`, `log` (`lib/common.sh`) |
| `install_initcpio_hook` | `enable_disk_password_root` (`lib/disk-password.sh`), `tests/cases/disk-initramfs.sh` | Calls `initcpio_hook_is_current`, `_initcpio_publish` |
| `remove_initcpio_hook` (subshell, with nested `_remove_file`, `_rebuild_failed`) | `disable_disk_password` (`lib/disk-password.sh`), `tests/cases/disk-initramfs.sh` | Calls `_save_edited_initcpio_file`, `_initcpio_mkinitcpio_cmd` and `log` (`lib/common.sh`) |
| `refresh_initcpio_hook` (subshell) | `preview_install` and `apply_install` (`install.sh`, `--update`), `tests/cases/disk-initramfs.sh` | Calls `_initcpio_file_match`, `_initcpio_publish` |

### `lib/disk-password.sh` (one password for the disk and the desktop)

- **Source points:** `install.sh`, `enable-autologin.sh` and `uninstall.sh`, each after `lib/disk-initramfs.sh`. World-readable `0644`, no `readonly` declarations (safe to source twice in one shell), and no mention of `EUID` (required by Case 56b in `tests/cases/options-rollback.sh`).
- **State & PAM lines:** The two exact lines `PAM_DISK_PASSWORD_LOAD` and `PAM_DISK_PASSWORD_PURGE` (`LIGHTXDM_DISK_PASSWORD_LINES`, kept apart from `LIGHTXDM_KEYRING_LINES`) before the first auth rule of `/etc/pam.d/login` are the setting; nothing else records it. `lib/tty1-login.sh` runs `one_password` only when both are there, and its first prompt after a start leaves `used`, `other` or `none` in `DISK_PASSWORD_RESULT_FILE` (`/run/lightxdm-disk-password`, mode `0644`). While that file exists no prompt looks for a key, so a disk opened later cannot log anybody in. `--disk-password on` writes `wait` there before it changes the login file, unless the setting was on already and the file exists.
- **Order:** on and off both change the PAM lines first and the initramfs hook second. A change of the login mode takes the hook away last, after the drop-ins, because `mkinitcpio -P` can fail. When the hook cannot be installed, the lines go back; `--doctor` warns when hook files remain without the lines, including after a failed removal.
- **Package & lint:** `/usr/share/lightxdm/lib/disk-password.sh` (`aur/aurgen.install.yaml`, world-readable `0644`); listed in `lint.sh` `scripts=()`. Tested by `tests/cases/disk-initramfs.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `_disk_password_read_login` | `disk_password_is_on`, `disk_password_pam_present` | Reads `LOGIN_FILE`; calls `read_pam_file` (`lib/pam.sh`) when that module is loaded |
| `disk_password_is_on` | `disk_password_state`, `enable_disk_password_root`, `preview_disk_password`, `run_disk_password`, `preview_pam_only` and `install_main` (`install.sh`), `run_guided_wizard` (`lib/guided.sh`), `doctor_check_pam` (`lib/doctor.sh`) | Reads `PAM_DISK_PASSWORD_LOAD`, `PAM_DISK_PASSWORD_PURGE` |
| `disk_password_pam_present` | `remove_disk_password_lines`, `preview_disable_disk_password`, `run_disk_password`, `apply_disk_password`, `doctor_check_pam` (`lib/doctor.sh`), `disable_autologin` and `publish_autologin` (`enable-autologin.sh`), `main` (`uninstall.sh`) | Reads `PAM_DISK_PASSWORD_LOAD`, `PAM_DISK_PASSWORD_PURGE` |
| `disk_password_hook_present` | `disable_disk_password`, `preview_disable_disk_password`, `run_disk_password`, `apply_disk_password`, `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`), `disable_autologin` (`enable-autologin.sh`), `shared_login_state_present` and `main` (`uninstall.sh`) | Calls `initcpio_hook_files` (`lib/disk-initramfs.sh`) |
| `disk_password_state` | `status_collect_pam` (`lib/status.sh`) | Calls `disk_password_is_on`, `pam_path_needs_sudo` (`lib/pam.sh`); prints `on`, `off` or `unknown-needs-root` |
| `disk_password_result_word` | `status_collect_pam` (`lib/status.sh`), `doctor_check_pam` (`lib/doctor.sh`) | Reads `DISK_PASSWORD_RESULT_FILE`; prints `used`, `other` or `none` |
| `edit_disk_password_pam_lines` (subshell) | `enable_disk_password_root`, `remove_disk_password_lines`, `install_main` (`install.sh`, `--take-pacnew`) | Reads `LOGIN_FILE` and both lines; adds or removes them and publishes via `publish_login_pam_file edit` (`lib/common.sh`) |
| `enable_disk_password_root` (subshell, with nested `_dp_finish`) | `apply_disk_password` (indirect, via `_login_mode_sudo_script`) | Reads `LOGIN_FILE`; writes `wait` into `DISK_PASSWORD_RESULT_FILE`, makes the one-time backup, adds the lines, then calls `install_initcpio_hook` (`lib/disk-initramfs.sh`) for `busybox` if needed. Restores the login file after a failure |
| `disable_disk_password` | `apply_disk_password` (indirect, via `_login_mode_sudo_script`), `change_autologin` and `disable_autologin` (`enable-autologin.sh`), `main` (`uninstall.sh`) | Calls `remove_disk_password_lines`, then `remove_initcpio_hook` (`lib/disk-initramfs.sh`); says nothing when there is nothing to take away |
| `remove_disk_password_lines` | `disable_disk_password`, `publish_autologin` (`enable-autologin.sh`) | Reads `LOGIN_FILE`; calls `disk_password_pam_present`, `edit_disk_password_pam_lines`. `publish_autologin` runs it before `uninstall_login_pam` compares the login file with its backup |
| `drop_equal_login_backup` | `apply_disk_password` (indirect, via `_login_mode_sudo_script`) | Reads `LOGIN_FILE`; removes a backup that equals it, unless line `$1` (`GNOME_PAM_MARKER`, which only the main scripts define) is in it |
| `root_luks_device` | `disk_password_problem`, `_disk_password_notes`, `doctor_check_pam` (`lib/doctor.sh`) | Runs `findmnt` and `lsblk` for the device under an opened LUKS root |
| `disk_password_initramfs_kind` | `disk_password_problem`, `preview_disk_password`, `run_disk_password`, `apply_disk_password`, `doctor_check_pam` (`lib/doctor.sh`) | Asks `systemctl show -p InitRDTimestampMonotonic`; prints `systemd` or `busybox` |
| `pam_key_login_problem` | `disk_password_problem`, `start_locked_problem` (`lib/start-locked.sh`) | Shared checks for `--disk-password` and `--start-locked`: `keyctl`, `unix_chkpwd`, `pam_systemd_loadkey.so` (plus extra `"path pkg"` pairs), `/etc/passwd` account via `getent -s files`, `$LOGIN_FILE` presence/regularity/auth stack and no passwordless auth rule before the keyring lines |
| `disk_password_problem` | `preview_disk_password`, `run_disk_password`, `apply_disk_password`, `install_main` (`install.sh`), `run_guided_wizard` (`lib/guided.sh`), `doctor_check_pam` (`lib/doctor.sh`) | Prints why an account cannot have the setting: no running system, no preset-user mode with a current start script (skipped with `--will-be-preset`), `/` not on LUKS, `pam_key_login_problem`, or an initramfs that cannot do it. Uses `keyring_off_opt` (`lib/pam.sh`) in preset-user hints. |
| `preview_disable_disk_password` | `preview_disk_password`, `preview_install` (`install.sh`, `--autologin`), `run_login_mode` and `configure_password_login` (`lib/login-mode.sh`) | Reads `LOGIN_FILE`; calls `pam_path_needs_sudo` (`lib/pam.sh`), `initcpio_hook_files` (`lib/disk-initramfs.sh`) |
| `_disk_password_notes` | `preview_disk_password`, `run_disk_password`, `apply_disk_password` | Calls `root_luks_device`; prints when the setting takes effect and the `cryptsetup luksAddKey` command |
| `preview_disk_password` | `run_disk_password`, `install_main` (`install.sh`) | Calls `disk_password_problem`, `disk_password_initramfs_kind`, `initcpio_hook_is_current`, `initcpio_hook_files` and `_save_edited_initcpio_file` (`lib/disk-initramfs.sh`) |
| `run_disk_password` | `run_install_mode` (`install.sh`) | Reads `DESKTOP_USER`, `OWNER_NOTE`, `shared_login`; calls `check_root` (`lib/common.sh`), `plan_install_owner` (`lib/owner.sh`), `authenticate_sudo` (`install.sh`) and asks for no password when nothing would change |
| `apply_disk_password` | `run_disk_password`, `apply_install` (`install.sh`) | Reads `SCRIPT_DIR`; calls `adopt_legacy_pam_backup` (`lib/pam.sh`), `_login_mode_sudo_script` (`lib/login-mode.sh`) |

### `lib/start-locked.sh` (start a locked Plasma desktop on TTY1 from another login)

- **Source point:** `install.sh`, right after `lib/disk-password.sh`. Never sourced by `uninstall.sh` or `enable-autologin.sh` (its files live only under `/run`).
- **Runtime files & lock:** Writes only temporary root-owned `0644` files under `START_LOCKED_RUN_DIR` (`/run/lightxdm/start-locked`: `kscreenlockerrc` with `LockOnStart[$i]=true` and `login` with the two `lightxdm-start` PAM lines and `PAM_START_LOCKED_NO_KEYS` ahead of `$LOGIN_FILE`) and `${SYSTEMD_RUN_DIR:-/run/systemd/system}/getty@tty1.service.d/zz-lightxdm-start-locked.conf` (`KeyringMode=shared`, `BindReadOnlyPaths`, `XDG_CONFIG_DIRS`, `LIGHTXDM_START_LOCKED=1`, `agetty --skip-login ... -o '-p -- <user>'`). While `start_locked_root` runs, it holds `flock -xn` on the drop-in itself so `start_locked_dropin_leftover` (`doctor_check_boot` in `lib/doctor.sh`) warns only when a killed run left the drop-in behind.
- **The keyboard of TTY1:** the shell of the account reads its login files before the desktop starts, and Ctrl+C or Ctrl+\ at the computer would stop them and leave that shell open. So a `required` line of the login copy runs `kbd_mode -f -d` as root when the session opens, before the shell starts. The desktop takes the keyboard over through logind, and systemd resets its mode before each prompt (`TTYReset=yes` in `getty@.service`).
- **Checked again as root:** the password prompt can stand for a long time. `start_locked_root` takes the machine-owner lock and refuses when the login has another owner by then, when somebody has logged in on TTY1, because restarting `getty@tty1` would end that session, or when a desktop of the account runs on another console, because it would answer in the place of the new one.
- **Password handling & signals:** `run_start_locked` refuses a non-terminal, authenticates `sudo` upfront (`authenticate_sudo`), prompts without echo, checks the password via `/usr/bin/unix_chkpwd <account> nonull`, pipes it only on stdin to `_start_locked_sudo_script` (never argv, env or file), clears `pw` immediately and forwards `HUP`/`INT`/`TERM` to the privileged child while waiting for cleanup. `start_locked_root` feeds stdin straight to `keyctl padd user lightxdm-start @u` (20 s timeout). The kernel lets only a process that reaches a key through its session keyring give it a time limit or purge it, and that keyring is still the one of the user there, so `_sl_with_root_keyring` runs these commands under `keyctl session -` with a link to root's keyring. `start_locked_root` traps `EXIT`/`HUP`/`INT`/`TERM` to remove the files, purge the key, reload systemd, end any unlocked TTY1 session (`loginctl terminate-session`) with the parts of its desktop, which the service manager of the account would keep while the SSH login lasts (`graphical-session.target`), and restart `getty@tty1`.
- **Package & lint:** `/usr/share/lightxdm/lib/start-locked.sh` (`aur/aurgen.install.yaml`, `0644`); listed in `lint.sh` `scripts=()`. Tested by `tests/cases/disk-initramfs.sh` and `tests/cases/sessions.sh`.

| Function | Callers | Globals read / written |
| --- | --- | --- |
| `start_locked_dropin_path` | `start_locked_dropin_leftover`, `preview_start_locked`, `start_locked_root`, `doctor_check_boot` (`lib/doctor.sh`) | Reads `SYSTEMD_RUN_DIR`; prints the runtime `zz-lightxdm-start-locked.conf` path |
| `start_locked_dropin_leftover` | `doctor_check_boot` (`lib/doctor.sh`) | Calls `start_locked_dropin_path`; returns 0 only when the drop-in exists and no active run holds `flock` on it |
| `_start_locked_now_ms` | `start_locked_root` | Reads `EPOCHREALTIME`; writes milliseconds into the caller variable named in `$1` |
| `_start_locked_is_plasma_wayland` | `start_locked_problem` | Calls `template_session_exec`, `read_session_program` and `unwrap_uwsm_start_exec` (`lib/sessions.sh`) to verify `~/.wayland-session` runs `startplasma-wayland` |
| `_start_locked_tty1_session` | `start_locked_problem`, `start_locked_root` | Calls `loginctl list-sessions` and `loginctl show-session` to report the active non-closing `tty1` session |
| `_start_locked_user_busctl` | `_start_locked_name_owned`, `_start_locked_screen_is_locked`, `start_locked_root` | Runs `busctl --user` as the target UID/GID (via `setpriv` when `$EUID == 0`), with `--auto-start=no`: a question to a desktop that is not there yet must not start another program that owns its name |
| `_start_locked_name_owned` | `start_locked_problem`, `start_locked_root` | Calls `_start_locked_user_busctl` for `org.freedesktop.DBus NameHasOwner` with the name in `$3`, by default `org.kde.plasmashell` |
| `_start_locked_screen_is_locked` | `start_locked_root` | Calls `_start_locked_user_busctl` for `org.freedesktop.ScreenSaver GetActive`, and for `Lock` when the answer is "not locked" |
| `start_locked_problem` | `run_start_locked` | Reads `HOME`, `LOGIN_FILE`; checks launcher, start block (it has to `exec` the start file, else an open shell waits behind the locked desktop), pause, kernel cmdline, `return-to-shell`, autologin, offline, enabled DMs, TTY1 sessions, parts of an older desktop (`org.kde.plasmashell`, `org.kde.KWin`), active `getty@tty1.service`, non-symlink `$LOGIN_FILE`, and `pam_key_login_problem` (`lib/disk-password.sh`) |
| `preview_start_locked` | `run_start_locked` | Reads `LOGIN_FILE`, `AUTOLOGIN_DROPIN_DIR`, `SCRIPT_DIR`, `START_LOCKED_RUN_DIR`; prints the `--dry-run` plan and `unknown (needs root ...)` notes |
| `_start_locked_sudo_script` | `run_start_locked` | Reads `SCRIPT_DIR` and override env vars; invokes `start_locked_root` under `sudo` with a single-quoted `-c` script and stdin preserved; closes `owner_lock_fd` first, because root takes that lock itself |
| `start_locked_root` (with nested `_sl_with_root_keyring`, `_sl_run_interruptible`, `_sl_cleanup_runtime`, `_sl_finish`) | `_start_locked_sudo_script` (indirect, via `sudo`) | Reads `LOGIN_FILE`, `START_LOCKED_RUN_DIR`, `SYSTEMD_RUN_DIR`, `PAM_START_LOCKED_LOAD`, `PAM_START_LOCKED_PURGE`, `PAM_START_LOCKED_NO_KEYS`, `START_LOCKED_LOGIN_TIMEOUT`, `START_LOCKED_LOCK_TIMEOUT`, `START_LOCKED_POLL_INTERVAL`; creates runtime files, loads key from stdin, restarts `getty@tty1`, waits for `plasmashell` and lock, and cleans up on every exit |
| `run_start_locked` | `run_install_mode` (`install.sh`) | Reads `DESKTOP_USER`, `OWNER_NOTE`, `shared_login`, `SESSION_ROOT`; checks owner, terminal, `sudo`, reads and verifies password via `unix_chkpwd`, pipes it to `_start_locked_sudo_script` and forwards signals |

### What stays in `uninstall.sh`

The `uninstall-` prefix keeps the rollback modules apart from the installer's `lib/pam.sh` and
`lib/display-managers.sh`, which `uninstall.sh` never sources.

- **Settings and state:** `LOGIN_FILE`, `LIGHTXDM_KEYRING_LINES`, the `GNOME_PAM_*` constants,
  `DM_STATE_FILE`, `DISPLAY_MANAGER_LINK`, the PAM state paths, `POLKIT_RULE`, `OVERRIDE_DIR` and the
  `DRY_*` preview globals stay in `uninstall.sh`. `lib/common.sh` holds `LIGHTXDM_OLD_POLKIT_HASHES`
  and `is_lightxdm_polkit_rule`, so that install and rollback recognize the same historical rules.
- **File mode:** every module that `uninstall.sh` sources stays world-readable. The "Package paths" bullet in
  [Packaging, lint and fixtures](#packaging-lint-and-fixtures) says why.
- **Beside the script:** `run_login_mode` (`lib/login-mode.sh`) sources `uninstall.sh` and
  `enable-autologin.sh` in one privileged shell, so the modules must sit beside `uninstall.sh` there
  too.
- **`$EUID` helpers:** `autologin_hint_user` (`[[ $EUID -eq 0 ]]`) and `path_needs_sudo`
  (`[[ $EUID -ne 0 ]]`) stay in `uninstall.sh`, and no module that it sources, other than
  `lib/common.sh` and `lib/uninstall-home.sh`, may hold an `$EUID` comparison. The sims below patch
  `$EUID` by text in those files only: with a moved helper the `0 -ne 0` sims would report
  `unknown-needs-root` where they expect simulated root. The sims that take the whole `lib/` cannot
  patch a module at all.
- **Selective-lib sims:** seven sims in `tests/cases/options-rollback.sh` build their `lib/` file by
  file and must provide every module that `uninstall.sh` sources, or it stops at the missing source
  line. They symlink each module that they do not patch.
  - `$unr_bak_sim`, `$upw_sim` and `$uos_sim` use `sed` to turn `$EUID -ne 0` into `0 -ne 0` in
    `uninstall.sh` and `lib/uninstall-home.sh`. They run on every non-root host.
  - `$uop_sim`, `$uod_sim`, `$bth_sim` and `$uopm_sim` turn `-eq 0` into `-ge 0` and `-ne 0` into
    `-lt 0` in `uninstall.sh`, `lib/common.sh` and `lib/uninstall-home.sh`. They run only on a
    non-root host without `unshare -r`.
- **Guard (Case 56b, `tests/cases/options-rollback.sh`):** fails on every host unless the seven sims
  provide exactly the modules that `uninstall.sh` sources, `autologin_hint_user()` and
  `path_needs_sudo()` are defined in `uninstall.sh`, and no sourced module other than `lib/common.sh`
  and `lib/uninstall-home.sh` mentions `EUID`. When you change the guard, mutation-check each part:
  drop a link, move a helper, add an `EUID` line to a module.
- **A new module that `uninstall.sh` sources:** the "Adding a module" bullet in
  [Packaging, lint and fixtures](#packaging-lint-and-fixtures) lists every place to edit.

#### Functions in `uninstall.sh`

| Function | Reason |
| --- | --- |
| `autologin_hint_user` | Holds `[[ $EUID -eq 0 ]]`, which the `-ge 0` sims patch in `uninstall.sh` only; also called by `main` and by `tests/cases/install-options.sh` after sourcing `uninstall.sh` |
| `root_finds_this_home` | Used only by `main` before `restart_with_sudo`: whether the root run would work on the same home and state folder |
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
| `main` | Entry point; holds the remaining `$EUID` comparisons, checks `plan_polkit_rollback` under the owner lock before PAM restoration on full rollback, refuses what it can without root before `restart_with_sudo` (`before_sudo`), stops before home cleanup on confirmed shared settings without a valid owner (`shared_login_state_present` returns `0`), allows home cleanup on `1` or on `2` without root, reports the PAM or Polkit issue on `2` as root, passes the same decision to `preview_uninstall`, applies the classified `polkit_plan`, and scopes the locals the modules read and write |

## Preset user: the TTY1 login that asks only for a password

`install.sh --login-mode preset-user` is a variant of password login, not of autologin
([what the user sees](startx-autologin.md#preset-user-type-only-your-password)). Every check that asks
whether TTY1 logs in without a password keeps answering no, and the PAM keyring lines stay unless `--no-keyring` is given.

- **Drop-ins for both modes:** `publish_autologin` (`enable-autologin.sh`) writes either mode's command to
  `lightxdm-autologin.conf` and also writes `10-lightxdm-prompt.conf` (`Type=simple`, `udevadm settle`, and
  `SetShowStatus` via `busctl`) with the same snapshot and rollback. They exclude each other, and `--disable`,
  `--login-mode password` and a full uninstall remove `lightxdm-autologin.conf` and lightXDM's unmodified
  `10-lightxdm-prompt.conf` (`is_lightxdm_prompt_dropin` in `lib/common.sh`), then restore systemd's status display
  once via `busctl` unless `system_is_offline`. Any `10-lightxdm-prompt.conf` that is a symlink (such as `-> /dev/null`)
  or holds different text is left untouched everywhere; `--update` and the package hook add a missing copy
  for either mode through `refresh_tty1_login` (with a one-line stderr note for a user copy in the preview).
  A legacy `override.conf` requires a recorded owner for this addition. A prompt alone does not block a first
  install, but `shared_login_state_present` still recognizes it for uninstall. The command of a preset user is
  `agetty --skip-login --login-program /etc/lightxdm/tty1-login -o '-- <user>' --noclear --issue-file /etc/lightxdm/tty1.issue %I $TERM`.
  `dropin_preset_user` (`lib/common.sh`) reads the account back from exactly this form, and from the one of
  v1.4.0, which had no `--login-program`. Before replacing or removing `lightxdm-autologin.conf`, `publish_autologin`
  and `disable_autologin` call `save_edited_autologin_dropin` to save a regular file that differs
  from all three shipped forms. The rollback still restores the original drop-ins from their snapshots.
- **The start script:** agetty ends the issue with a line break, so a picture file alone leaves the password prompt
  at the left edge. `publish_tty1_login` therefore installs `lib/tty1-login.sh` with the chosen picture beside the
  owner record. It draws the picture for the size of the screen, puts the cursor where the prompt belongs and
  replaces itself with `/usr/bin/login`. It never reads input, and has no `set -e`, because nothing in it may keep `login` from starting.
  The row `the start script of a preset user` in `tests/cases/login.sh` runs it on pseudo terminals of several sizes.
- **The smooth picture:** `smooth` draws the same picture again from outlines, with `gawk`, and `dd` writes it to
  `/dev/fb0` over the lines of the blocks. `tee` keeps the finished frame in `/var/cache/lightxdm` for the next prompt.
  Its name records the picture, the screen and the start script (inode and time), so an update of the script or another
  screen draws anew and removes the older frame. A frame of the wrong size is never used, and a full disk costs only
  the cache. This runs in the background: `login` starts at once and
  turns the echo off. It draws only while TTY1 is the console on the screen (`/sys/class/tty/tty0/active`), because the
  framebuffer is shared by all text consoles and an idle TTY1 starts over every minute. The blocks stay without a
  framebuffer of 32 bits a pixel, on a rotated console, when its size does not match the rows and columns of the
  console, and when `gawk` fails or needs more than 3 seconds. The console
  does not know about these pixels, so a switch to another console and back shows the blocks until the next start.
- **When the script is installed and removed:** TTY1 can start it at any time, so it is complete before the drop-in names it. Leaving the
  mode and a rollback remove it only after systemd has reloaded, and after the check of the loaded command where
  there is one. A copy, because the drop-in must not depend on a checkout in a home directory. The owner's `--update`
  renews only an unedited older copy and keeps its picture. `refresh_tty1_login` (`enable-autologin.sh`) checks without
  `sudo` first, then checks again under the owner lock. `publish_tty1_login` saves an edited script before replacing it
  and refuses to install a script without the final `exec /usr/bin/login "$@"`. The update leaves the
  drop-in, the getty and `tty1.issue` alone, and a failure is only a warning, because the old copy still works.
- **The user's own picture** is `tty1.issue`. While it exists, agetty shows it and the script draws nothing. v1.4.0 wrote
  its picture there; `remove_old_issue` knows it by its checksum and removes it. On leaving the mode,
  `disable_autologin` and `publish_autologin` pass the result of `tty1_login_dropin` to `remove_tty1_picture`.
  They remove the cache with the start script and keep it when a surviving TTY1 drop-in names the script. The
  login-mode and uninstall previews use the same check.
- **The check of the loaded command:** `verify_tty1_login --preset <user>` needs
  `--skip-login`, one `-o -- <user>` (or `-o -p -- <user>`) and otherwise only harmless options. It refuses `-f`,
  `\u`, `--autologin`, the short `-n` and every `--login-program` except lightXDM's own start script while it is an executable
  regular file. The password form accepts a preset user too and
  names the account; the autologin form says that TTY1 still requests a password.
- **Before the first boot** (inside `arch-chroot`, or without a running systemd) no unit is loaded. Every login mode is
  then written to the disk, and `show_tty1_unit_on_disk` answers in place of `systemctl show`: it reads the unit and its
  drop-ins from the folders of `SYSTEMD_UNIT_DIRS` in the order in which systemd does, so the same rules hold there.
- **On a fresh install** `plan_tty1_login` (`lib/login-mode.sh`) selects the Arch Linux logo only for systemd's
  usual login. `show_tty1_unit_on_disk --source` names the file that sets the effective `ExecStart`.
  `--password-login --picture <tux|arch>` names the picture.
- **Checked by hand in a VM** (systemd 263, util-linux 2.42), beside the `+loginmode` test: after a wrong or empty
  password `login` asks for the user name and the password, and the owner or another account can log in there;
  after a logout the picture and the password prompt are back; another account can log in on TTY2 meanwhile;
  `--login-mode password` removes both files. `login` ends after `LOGIN_TIMEOUT` seconds, which `pam_faillock`
  does not count as a failed login. Checked only on a pseudo terminal: a password with letters outside ASCII, and
  that the password prompt still comes without the picture file.
- **An idle screen starts over every minute**, because `login` ends and systemd restarts the getty. `--login-pause`
  does not help: agetty ignores it together with `--skip-login`.
- **The picture in the README** (`docs/images/tty1-arch.png`) shows the output of the start
  script for 56 rows and 180 columns with the font `latarcyrheb-sun32`, and over it the smooth picture for 2880x1800 pixels. Replace it when the logo changes. The
  VM tests save the real screen before each login as `<login>-prompt.png`.

## QEMU login test

`bash tests/qemu-arch.sh [--strict] [--rebuild-image] [desktop | <from>:<to> | (<desktop>|<from>:<to>)+(autologin|loginmode|lightdm|relogin|recovery|fix|zsh|fish|gpg|custom|uwsm|multiuser|package) ...]` (default: `plasma xfce`) proves the whole path on a real system: it builds an Arch Linux VM image in Docker with the requested desktops' packages (rebuilt only when the package set, `tests/qemu/build-image.sh` or the harness SSH key `id_vm.pub` changes), boots one VM per desktop with KVM, runs `install.sh --de <desktop>` as a test user, checks that this first install made TTY1 ask only for the password of that user, reboots, saves the screen as `<login>-prompt.png`, types the password at the TTY1 login, and checks twice that the desktop session starts (Xorg or Wayland as expected) and that PAM unlocked the keyring without a prompt. The second login proves an existing keyring unlocks too. An argument `<from>:<to>` (optionally `+<mode>`, such as `xfce:plasma+package`) installs `<from>`, then `<to>` in the same VM and checks `<to>` (for example, `xfce:plasma` verifies that switching desktops swaps the keyring PAM lines cleanly). An argument `<desktop>+autologin` installs with `--no-keyring --autologin`, checks `enable-autologin.sh --status`, and boots twice without typing a password. An argument `<desktop>+loginmode` boots with autologin, uses `--login-mode password` to switch to password login, verifies the owner UID, getty configuration and PAM keyring unlock at login, repeats the login and the keyring check with `--login-mode preset-user`, then uses `--login-mode autologin` and boots without a password again. An argument `<desktop>+lightdm` (for example, `xfce+lightdm`) adds `lightdm` and `lightdm-gtk-greeter` to the image, enables LightDM before installation, checks that `install.sh` disables and records it, runs both password logins and keyring checks, then runs `uninstall.sh` and checks that LightDM is enabled again, the `display-manager.service` link points to `lightdm.service`, and the state file is removed. After every `uninstall.sh` and `lightxdm-uninstall` no file of the preset user may be left for TTY1. An argument `<desktop>+relogin` (or `<from>:<to>+relogin`) logs out through the desktop's session manager (Plasma, XFCE, GNOME; other desktops are logged out by force with `loginctl terminate-user`), waits until a new `login` asks on TTY1 while the user's other processes (for example the keyring daemon) may still run, logs in again in the same boot and repeats the session and keyring checks. An argument `<desktop>+recovery` installs with `--no-keyring --autologin`, makes the session crash immediately, and proves that auto-start pauses with `getty@tty1` still active, the paused TTY1 shell executes a command typed through QMP, `--doctor` (prose and `--json`) reports the pause as a failure, and `--session-log` prints the crash line from the real journal. Then `--resume-autostart` must refuse the broken launcher, `--recover --dry-run` and `--resume-autostart --dry-run` must change nothing, `--recover` must restore the launcher and end the pause, `--resume-autostart` must end a second pause, and ending that shell starts the desktop. An argument `<desktop>+fix` installs and, after the first login, breaks three things on purpose: it removes the launcher and lightXDM's PAM lines and enables a stand-in `lxdm.service`. `--doctor` must name each fault, `--fix --dry-run` must change nothing, `--fix --non-interactive` must end with `Doctor: PASS`, and the second login proves the keyring unlock; with `LIGHTXDM_VM_KEEP=1` the VM is kept before anything is broken. An argument `<desktop>+zsh` or `<desktop>+fish` adds that shell's package to the image, makes it the test user's login shell, gives its startup file (`~/.zprofile` or `~/.config/fish/config.fish`) a line of the user's own and installs with `--setup-shell auto`. It checks the block in that file and what `--doctor` and `--status` say about it, proves on both logins that TTY1 started the desktop through that shell's startup file, and checks that `--setup-shell remove` and, with the hook written again, `uninstall.sh` leave the user's own line. An argument `<desktop>+gpg` needs no extra package: it starts the desktop's pinentry with `--version`, checks that the `--setup-gpg` dry run plans the replacement of the user's `pinentry-program` line and writes nothing, and installs with `--setup-gpg auto --gpg-ssh --gpg-replace-pinentry`. Both logins then require `gpg_agent_display` to be `ok` in `--verify-session --json`, `SSH_AUTH_SOCK` of a desktop process to be the agent's socket and the agent's startup display to be the session's, and at the end `--setup-gpg remove` must restore the replaced line. No passphrase dialog is typed into. One VM directory holds one image, so switching between lanes with and without `+zsh` or `+fish` rebuilds it; a second `LIGHTXDM_VM_DIR` avoids that. An argument `<desktop>+custom` sets up a session lightXDM has no built-in template for, `openbox` on X11, as a fresh install through `install.sh --install-session` (the desktop of the spec only picks the packages of the image; `<from>:<to>+custom` installs `<from>` first and then switches): `--list-sessions` must name its entry, the dry run must write nothing, both logins must reach the session with the keyring unlocked, and a second install between them must keep the line the user added to the template. An argument `<desktop>+uwsm` does the same on Wayland with `labwc` started through `uwsm`; `graphical-session.target` must be active after each login, a second `--uwsm` must be refused because the template exists, and no polkit agent is probed because that template starts none. A custom Wayland session without `--uwsm` has no VM lane; the stubbed cases cover it. An argument `<desktop>+multiuser` adds a second account, `tester2`, beside the machine login owner `tester`: `tester2` must have neither the `wheel` group nor sudo rights, installs its home files, is refused `--pam-only` and `--login-mode`, logs in between two logins of the owner (an empty password for the owner brings the user name prompt) and uninstalls again, and after each of its steps the checksums of `/etc/pam.d/login` and of the owner and keyring records in `/etc/lightxdm` must equal those from before; at the end the owner's `uninstall.sh` must remove the owner record and the keyring lines. With `LIGHTXDM_VM_KEEP=1` that VM is kept after the second account's login, and `gnome+multiuser` and `lxqt+multiuser` are not covered. An argument `<desktop>+package` tests the AUR package instead of the copied tree: it builds `lightxdm` from the tracked files (staged or not) with `aurgen --build-only local` in a temporary clone, so `aur/` stays untouched (it needs `aurgen` and `makepkg`), installs it with `pacman -U`, checks the post-install note, sets up with `lightxdm-install --de <desktop>`, checks that installing the package again stays quiet and that it renews an older `~/.bash_profile`, runs both logins, then `lightxdm-update` and a third login, and ends with `sudo lightxdm-uninstall` and `pacman -R lightxdm`. VM disks are opened with `-snapshot`, so every run starts from the same clean image.

Every booted login also runs lightXDM's own diagnostics (`session_checks()` in `tests/qemu/vmtest.py`; `+package` runs them as `lightxdm-install`). `install.sh --verify-session` and `--verify-session --json` run through `run_in_session()` as a short-lived unit of the user's systemd manager (`systemd-run --user`) that is given the variables of the TTY1 desktop session; polkit counts such a unit as part of that session. `run_in_session()` takes those variables from the session's own processes and the Wayland socket, never from the user manager, whose own copy is one of the things `--verify-session` checks. The report must have `ok` true, TTY `tty1`, the expected session type, and the checks `power_off`, `activation_display` and `keyring` passing (`keyring` is `skip` with autologin). `install.sh --doctor` and `--doctor --json` run as the test user in a plain login shell and must report `healthy` true and `issues == 0`; warnings do not fail the run and go to `driver.log`. The first login after the install (`login1`; `+recovery` has none) also proves `--sync-env`: the test removes `WAYLAND_DISPLAY` or `DISPLAY` from the user manager, checks that `--verify-session --sync-env --dry-run` names the repair and changes nothing, and that the live `--verify-session --sync-env` restores the variable.

It needs Docker, `qemu-system-x86_64`, read/write access to `/dev/kvm`, Python 3.9 or later, `ssh`, `ssh-keygen`, `git`, `tar` and `flock`, and prints `SKIP` when one is missing. Add `--strict` or set `LIGHTXDM_STRICT_TESTS=1` to exit 1 on a `SKIP`; the default is exit 0. The image is reused while the package set, `build-image.sh` and the harness SSH key `id_vm.pub` are unchanged (a missing `id_vm` or `id_vm.pub` makes a new key pair, so the next run rebuilds the image), and `--rebuild-image` forces a fresh image with current Arch packages. Images, the package cache and per-desktop logs and screenshots live in `${XDG_CACHE_HOME:-~/.cache}/lightxdm-vm` (`LIGHTXDM_VM_DIR`). That directory is created `0700`; an existing one is used only when it is yours and is empty or holds `.run.lock` from an earlier run, and is then made `0700`. `$HOME`, sticky directories such as `/tmp`, mount points and ancestors of the checkout are refused before anything is written. A cache from before `.run.lock` is refused too, until you keep it by creating that marker (`touch <dir>/.run.lock`) or move it aside. Before a VM boots, the test deletes every `*.log` and `*.png` in its `run-*` folder there. `LIGHTXDM_VM_JOBS` sets how many VMs run at once (4 GiB each, default 2), and `LIGHTXDM_VM_KEEP=1` leaves each VM running for debugging after all checks in `+recovery`, `+custom` and `+uwsm`, after `tester2`'s login in `+multiuser` or after the first login in other modes (stopping early fails the `scenario finished` check). Run the test from a Git checkout so the VM driver can use `git ls-files` to include tracked files with your local edits and any untracked files that Git does not ignore.

The full live matrix is these four commands:

```sh
bash tests/docker-arch.sh --strict
bash tests/qemu-arch.sh --strict plasma gnome xfce xfce+autologin
bash tests/qemu-arch.sh --strict plasma+recovery gnome+recovery xfce+recovery gnome+fix xfce+fix xfce+zsh plasma+fish plasma+gpg gnome+gpg xfce+gpg xfce+custom budgie+uwsm xfce+multiuser plasma+multiuser
bash tests/qemu-arch.sh --strict i3:xfce+loginmode xfce+lightdm plasma+relogin plasma+package
```

Each of the last two builds one image with the packages of all its lanes and can be split over several runs, each with its own `LIGHTXDM_VM_DIR`. `+package` also needs `aurgen` and `makepkg`. A run of `tests/qemu-arch.sh` without arguments covers only `plasma xfce`.

### Measuring Xfce logins

The Xfce login comparison uses an image built with `bash tests/qemu-arch.sh --strict xfce`.
Keep that image and its keys while the overlays refer to it. See
[the measurement guide](measurements/README.md) for the method and the commands in order.
`tests/qemu/measure.py` imports the VM driver for boot, SSH and QMP. It prepares the overlays, validates each
login with three screenshots, runs the shuffled rounds and prints Markdown from the CSV.
`tests/qemu/measure_guest.py` runs in the guest. An XDG autostart entry starts its X11 client in each session.

Run `python3 -B tests/qemu/measure.py --help` for the four commands. The tests in `tests/test_measure.py`
use sample traces and run without a VM. Run them with
`python3 -B -m unittest discover -s tests -p test_measure.py`. The Python discovery step in `tests/run.sh`
also runs them.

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

`aur/aurgen.install.yaml` decides the package layout (`bin/` to `/usr/bin`, the scripts, `lib/`, `dotfiles/`,
`pam/` and `initcpio/` to `/usr/share/lightxdm`, `README.md` and `LICENSE` to `/usr/share/doc/lightxdm` and the guides to
`/usr/share/doc/lightxdm/docs`), the signing key and the notes pacman prints after the first install
and before removal. aurgen generates every other file in `aur/`, and `aur/.gitignore` keeps them out of git.
