# Autologin on TTY1 with startx or Wayland

lightXDM provides a display-manager-free autologin experience by:
- Logging in to TTY1 (via systemd or getty autologin)
- Using `.bash_profile` to auto-launch the desktop only on TTY1: `~/.wayland-session` when it is executable (Plasma, GNOME, and Budgie on Wayland), otherwise `startx`

## How it works
- If you log in on TTY1 (an interactive login shell), `.bash_profile` runs `~/.wayland-session` or `startx` automatically (never from inside an X11 or Wayland session). Non-interactive login shells such as `su - user -c cmd` on TTY1 run their command and do not start a desktop.
- No graphical login screen, no display manager needed.
- You get a full desktop environment session with minimal RAM and boot time.

GNOME also needs the installer's [session-type PAM block](installation.md#gnome-session-requirements), which applies only to the machine login owner on TTY1, including with `--no-keyring`. GNOME cannot lock the screen without GDM.

## Keyring Unlock Trade-Off
- **Default mode (password login on TTY1):** You type your password on TTY1, your desktop starts automatically, and PAM unlocks your keyring (KWallet on Plasma, GNOME Keyring on the other supported desktops; a custom session uses GNOME Keyring unless you install it with `--keyring kwallet`, see [installation.md](installation.md)) using that password.
- **Autologin mode (`agetty --autologin`):** Login happens without a password, so the PAM keyring module cannot unlock your keyring automatically. The keyring stays locked and asks for its password in the desktop unless its password is empty (`enable-autologin.sh` prints a warning when PAM keyring unlock is configured).
- **Choosing autologin without keyring unlock:** on a new install, `bash install.sh --no-keyring --autologin` skips the keyring setup and enables autologin in the same run. On an existing default install, `bash install.sh --login-mode autologin` automates switching to passwordless TTY1 autologin without keyring PAM lines (and `bash install.sh --login-mode password` switches back to password login with PAM keyring unlock, both supporting `--dry-run`), or manually run `sudo bash uninstall.sh --keyring-only` (keeping GNOME's session-type block and config) followed by `sudo bash enable-autologin.sh YOURUSER`.
- **Preset user (planned, not implemented):** a mode that skips the `login:` prompt and asks only for your password keeps keyring unlock and console security while saving the user name at each boot. Its design is in [development.md](development.md#design-username-preset-tty1-login-planned).
- **systemd-homed accounts:** An account whose home directory is managed by `systemd-homed` (using LUKS or fscrypt storage) requires a password at login to unlock the home directory. Passwordless TTY1 autologin boots to a failed login because `pam_systemd_home` cannot activate an encrypted home without a password; keep password login on TTY1 for homed accounts so the password unlocks both the home directory and keyring. `enable-autologin.sh` and `install.sh --preflight` warn when the target account is managed by systemd-homed.

## zsh and fish users
The installer writes `~/.bash_profile` by default. Before you run `--setup-shell`, remove your own line that starts a compositor on TTY1 (`exec sway`, `exec uwsm start ...`), because it runs before lightXDM's block. With zsh, if `~/.zshenv` or `/etc/zsh/zshenv` sets `ZDOTDIR`, `export` it there and log in again first: otherwise lightXDM cannot see it and writes a `~/.zprofile` that zsh does not read. If your login shell is zsh or fish, either manage the fenced block automatically:
```sh
bash install.sh --setup-shell auto     # or pass zsh / fish explicitly (supports --dry-run and --recover)
bash install.sh --setup-shell remove   # strip lightXDM's managed zsh/fish blocks without uninstalling (supports --dry-run, no sudo)
```
or add the equivalent block yourself (`--setup-shell` honors in-home `$ZDOTDIR/.zprofile` and `$XDG_CONFIG_HOME/fish/config.fish` automatically, manages `# >>> lightXDM TTY1 auto-start >>>` .. `# <<< lightXDM TTY1 auto-start <<<` markers safely, replaces the block between them as a whole (keep your own lines outside it), records custom hook paths in `${XDG_STATE_HOME:-~/.local/state}/lightxdm/installed-shell-hooks`, and saves a custom state root in `~/.lightxdm-state-home`; standalone `--setup-shell remove` with optional `--dry-run` removes only lightXDM's managed blocks across default, in-home `$ZDOTDIR`/`$XDG_CONFIG_HOME`, and recorded paths without sudo, drops those paths from that record (with a custom `XDG_STATE_HOME`, from the one in `~/.local/state/lightxdm` too), and leaves surrounding lines and unmanaged triggers untouched; `uninstall.sh` locates that record from the custom root saved in `~/.lightxdm-state-home`—falling back to an absolute `XDG_STATE_HOME` without newlines or `..` components passed through `sudo` for older installations, or `~/.local/state/lightxdm/` by default—reads the default one too when the root is a custom one, and also checks `~/.zprofile` and `~/.config/fish/config.fish`, plus in-home `$ZDOTDIR`/`$XDG_CONFIG_HOME` paths only when those variables reach it (plain `sudo` drops them), to clean up only that fenced block). These snippets match `~/.bash_profile` in honoring `~/.config/lightxdm/no-autostart`, pausing TTY1 auto-start after 3 launches within 30 seconds (or the window set in `~/.config/lightxdm/crash-window`), wrapping launches in `systemd-cat -t lightxdm` when `~/.config/lightxdm/session-journal` exists, skipping auto-start for one boot when `lightxdm.autostart=0` is on the kernel command line, waiting for a key when `~/.config/lightxdm/autostart-delay` sets a delay, staying in the shell after the desktop exits when `~/.config/lightxdm/return-to-shell` exists, and running `~/.config/lightxdm/session-wrapper` in front of the session (`lightxdm-update`, `--setup-shell <zsh|fish|auto>`, and `--fix` upgrade an older managed block in place while leaving unmanaged custom hooks untouched).

You can also print either snippet directly to stdout without opening this file (for example under a package install with `lightxdm-install`):
```sh
bash install.sh --shell-snippet zsh >> ~/.zprofile
mkdir -p ~/.config/fish && bash install.sh --shell-snippet fish >> ~/.config/fish/config.fish
```
A block added this way is yours: `lightxdm-update`, `--setup-shell`, and `uninstall.sh` neither refresh nor remove it. After an update that changes the block, `--doctor` fails its `Login shell auto-start` check: delete the old block, then run `bash install.sh --setup-shell auto` or add the new one. Delete it by hand when you uninstall.

Your own lines may stand around the whole block, also ones that name `startx`, such as an alias or a function. In a file without the block, `--doctor` and `--setup-shell` call the TTY1 trigger ambiguous when they cannot tell whether your code starts the desktop: remove your own start block, or move a function that names `startx` to another file (`~/.zshrc`, or `~/.config/fish/functions/<name>.fish`), then run `bash install.sh --setup-shell auto`.

lightXDM never writes through a symlink. If `~/.zprofile`, `config.fish` or a folder above it is a link into a dotfiles folder, `--setup-shell` refuses it: add the block to the file behind the link with `--shell-snippet`, as above. `--status` and `--doctor` accept a start block there as your own, and `--fix` goes on to its other repairs.

zsh, in `~/.zprofile`:
```zsh
if [[ -o interactive && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && ! -e $HOME/.config/lightxdm/no-autostart ]]; then
  export PATH="$HOME/.local/bin:$PATH"
  _lightxdm_launcher=""
  if [[ -f $HOME/.wayland-session && -x $HOME/.wayland-session ]]; then
    _lightxdm_launcher="$HOME/.wayland-session"
  elif command -v startx >/dev/null 2>&1; then
    _lightxdm_launcher="startx"
  fi
  if [[ -z $_lightxdm_launcher ]]; then
    _lightxdm_cmd="bash install.sh" _lightxdm_note=" (type install.sh commands in the lightXDM folder)"
    if command -v lightxdm-install >/dev/null 2>&1; then
      _lightxdm_cmd="lightxdm-install" _lightxdm_note=""
    fi
    printf "%s\n" "TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $_lightxdm_cmd --doctor$_lightxdm_note" >&2
  elif XDG_STATE_HOME="${XDG_STATE_HOME:-}" XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-}" BASH_ENV= /bin/bash -c '_lightxdm_record_attempt() (
    local root="${XDG_STATE_HOME:-}"
    if [[ "$root" != /* || "$root" == *$'\''\n'\''* || "$root/" == */../* ]]; then
        root="${HOME%/}/.local/state"
    fi
    local persistent="$root/lightxdm/startx-attempts"
    local marker="$HOME/.config/lightxdm/no-autostart"
    local file dir parent mode now ts recent count=0 i tmp="" cmdline=""
    local locked_dir="" lock_fd lock_status
    local -a candidates=("$persistent") files=() histories=()
    [[ -z ${XDG_RUNTIME_DIR:-} ]] || candidates+=("${XDG_RUNTIME_DIR%/}/lightxdm-startx-attempts")

    # The kernel leaves dotted parameters such as systemd.* and rd.* to userspace. This one skips
    # auto-start for one boot without recording an attempt.
    { read -r cmdline </proc/cmdline; } 2>/dev/null || :
    if [[ " $cmdline " == *" lightxdm.autostart=0 "* ]]; then
        printf "%s\n" "TTY1 auto-start skipped for this boot: lightxdm.autostart=0 is on the kernel command line." >&2
        return 1
    fi

    # An opt-in keypress window opens the TTY1 shell for this login only. It waits before taking any
    # lock or recording an attempt, so a skipped launch leaves no trace.
    local delay_file="$HOME/.config/lightxdm/autostart-delay" delay="" saved=""
    if [[ -e $delay_file || -L $delay_file ]]; then
        if [[ ! -L $HOME/.config && ! -L ${delay_file%/*} ]]; then
            if [[ -f $delay_file && ! -L $delay_file ]]; then
                { IFS= read -r delay <"$delay_file"; } 2>/dev/null || :
            fi
            if [[ -n $delay && ${#delay} -le 2 && $delay != *[!0123456789]* ]] && (( 10#$delay >= 1 && 10#$delay <= 30 )); then
                # Ctrl-C, Ctrl-Z, Ctrl-\, Ctrl-S and Ctrl-Q count as keys here; none of them ends the login files or stops the output.
                saved=$(stty -g 2>/dev/null) && stty intr undef quit undef susp undef -ixon 2>/dev/null || :
                printf "Starting the desktop in %d s; press any key for a shell.\n" "$((10#$delay))"
                if read -rsn1 -t "$((10#$delay))"; then
                    # An arrow or function key sends several bytes; keep the rest off the command line.
                    while read -rsn1 -t 0.05; do :; done
                    [[ -z $saved ]] || stty "$saved" 2>/dev/null || :
                    printf "%s\n" "TTY1 auto-start skipped: key pressed." >&2
                    return 1
                fi
                [[ -z $saved ]] || stty "$saved" 2>/dev/null || :
            else
                printf "%s\n" "TTY1 auto-start delay ignored: $delay_file must be a regular file whose first line is 1 to 30 seconds." >&2
            fi
        else
            printf "%s\n" "TTY1 auto-start delay ignored: ~/.config or ~/.config/lightxdm is a symlink." >&2
        fi
    fi

    # Optional crash-loop window in seconds (30-300); defaults to 30 s when absent or ignored.
    local window=30 window_file="$HOME/.config/lightxdm/crash-window" window_raw=""
    if [[ -e $window_file || -L $window_file ]]; then
        if [[ ! -L $HOME/.config && ! -L ${window_file%/*} ]]; then
            if [[ -f $window_file && ! -L $window_file ]]; then
                { IFS= read -r window_raw <"$window_file"; } 2>/dev/null || :
            fi
            if [[ -n $window_raw && ${#window_raw} -le 3 && $window_raw != *[!0123456789]* ]] && (( 10#$window_raw >= 30 && 10#$window_raw <= 300 )); then
                window=$((10#$window_raw))
            else
                printf "%s\n" "TTY1 crash window ignored: $window_file must be a regular file whose first line is 30 to 300 seconds; using 30s." >&2
            fi
        else
            printf "%s\n" "TTY1 crash window ignored: ~/.config or ~/.config/lightxdm is a symlink; using 30s." >&2
        fi
    fi

    # Sample the clock after any keypress wait so the escape window consumes no launch history.
    printf -v now "%(%s)T" -1

    # Each counter keeps its own timestamps. Both count toward the limit when storage changes.
    for file in "${candidates[@]}"; do
        dir=${file%/*}
        [[ $dir == /* && ! -L $dir ]] || continue
        parent=$dir
        while [[ -n $parent && $parent != "${HOME%/}" ]]; do
            [[ ! -L $parent ]] || continue 2
            parent=${parent%/*}
        done
        if [[ $file == "$persistent" && ! -d $dir ]]; then
            mkdir -p -- "${dir%/*}" 2>/dev/null || continue
            # Another login may create the counter directory first.
            mkdir -m 700 -- "$dir" 2>/dev/null || [[ -d $dir && ! -L $dir ]] || continue
        fi
        [[ -d $dir && -O $dir && -x $dir ]] || continue
        mode=$(stat -c %a -- "$dir" 2>/dev/null) || continue
        (( (8#$mode & 022) == 0 )) || continue
        [[ $file == "$persistent" || $mode == 700 ]] || continue
        [[ ! -L $file ]] || continue
        # Lock the directory inode across the read and rename. The subshell releases both locks on return.
        if [[ ! $dir -ef $locked_dir ]]; then
            { exec {lock_fd}<"$dir"; } 2>/dev/null || continue
            lock_status=0
            flock -n -E 75 "$lock_fd" 2>/dev/null || lock_status=$?
            if (( lock_status == 75 )); then
                printf "%s\n" "TTY1 auto-start skipped: another login is recording a launch attempt." >&2
                return 1
            fi
            (( lock_status == 0 )) || continue
            locked_dir=$dir
        fi
        recent=""
        if [[ -e $file ]]; then
            [[ -f $file && -r $file ]] || continue
            while IFS= read -r ts || [[ -n $ts ]]; do
                if [[ -n $ts && ${#ts} -le 18 && $ts != *[!0123456789]* ]] &&
                    (( now - 10#$ts >= 0 && now - 10#$ts <= window )); then
                    recent+="$ts"$'\''\n'\''
                    if (( ++count >= 3 )); then break; fi
                fi
            done 2>/dev/null < "$file" || continue
        fi
        files+=("$file")
        histories+=("$recent")
    done

    [[ ! -e $marker ]] || return 1
    if (( count >= 3 )); then
        if [[ ! -L $HOME/.config && ! -L ${marker%/*} ]] && mkdir -p -- "${marker%/*}" 2>/dev/null &&
            tmp=$(mktemp -- "${marker%/*}/.no-autostart.XXXXXX" 2>/dev/null) &&
            mv -Tf -- "$tmp" "$marker" 2>/dev/null; then
            rm -f -- "${files[@]}" 2>/dev/null || :
            local cmd="bash install.sh" note=" (type install.sh commands in the lightXDM folder)"
            if command -v lightxdm-install >/dev/null 2>&1; then
                cmd="lightxdm-install" note=""
            fi
            printf "%s\n" "TTY1 auto-start paused: the session was started 3 times within ${window}s; run '\''rm ~/.config/lightxdm/no-autostart'\'' to resume. Diagnose: $cmd --doctor; restore and resume: $cmd --recover; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart$note"
        else
            [[ -z $tmp ]] || rm -f -- "$tmp"
            printf "%s\n" "TTY1 auto-start paused for this login after 3 starts within ${window}s. Could not create $marker." >&2
        fi
        return 1
    fi

    for i in "${!files[@]}"; do
        file=${files[i]}
        tmp=$(mktemp -- "${file%/*}/.startx-attempts.XXXXXX" 2>/dev/null) || continue
        if printf "%s%s\n" "${histories[i]}" "$now" 2>/dev/null >| "$tmp" &&
            mv -Tf -- "$tmp" "$file" 2>/dev/null; then
            return 0
        fi
        rm -f -- "$tmp"
    done
    printf "%s\n" "TTY1 auto-start skipped: could not record a launch attempt. Check $persistent and XDG_RUNTIME_DIR." >&2
    return 1
)
_lightxdm_record_attempt'; then
    _lightxdm_command=("$_lightxdm_launcher")
    _lightxdm_wrapper=$HOME/.config/lightxdm/session-wrapper
    if [[ -f $_lightxdm_wrapper && -x $_lightxdm_wrapper && -O $_lightxdm_wrapper && ! -L $_lightxdm_wrapper ]]; then
      _lightxdm_command=("$_lightxdm_wrapper" "$_lightxdm_launcher")
    elif [[ -e $_lightxdm_wrapper || -L $_lightxdm_wrapper ]]; then
      printf "%s\n" "TTY1 session wrapper ignored: $_lightxdm_wrapper must be a regular executable file you own." >&2
    fi
    if [[ -e $HOME/.config/lightxdm/return-to-shell ]]; then
      if [[ -e $HOME/.config/lightxdm/session-journal ]] && command -v systemd-cat >/dev/null 2>&1; then
        systemd-cat -t lightxdm "${_lightxdm_command[@]}"
      else
        "${_lightxdm_command[@]}"
      fi
      printf "Desktop session ended (status %d); this shell stays logged in on TTY1. Type exit to log out.\n" "$?"
    else
      if [[ -e $HOME/.config/lightxdm/session-journal ]] && command -v systemd-cat >/dev/null 2>&1; then
        exec systemd-cat -t lightxdm "${_lightxdm_command[@]}"
      fi
      exec "${_lightxdm_command[@]}"
    fi
  fi
  unset _lightxdm_launcher _lightxdm_wrapper _lightxdm_command _lightxdm_cmd _lightxdm_note
elif [[ -o interactive && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && -e $HOME/.config/lightxdm/no-autostart ]]; then
  _lightxdm_cmd="bash install.sh" _lightxdm_note=" (type install.sh commands in the lightXDM folder)"
  if command -v lightxdm-install >/dev/null 2>&1; then
    _lightxdm_cmd="lightxdm-install" _lightxdm_note=""
  fi
  printf "%s\n" "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart$_lightxdm_note" >&2
  unset _lightxdm_cmd _lightxdm_note
fi
```

fish, in `~/.config/fish/config.fish`:
```fish
if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and not test -e "$HOME/.config/lightxdm/no-autostart"
  set -gx PATH $HOME/.local/bin $PATH
  set -l _lightxdm_launcher ""
  if test -f "$HOME/.wayland-session"; and test -x "$HOME/.wayland-session"
    set _lightxdm_launcher "$HOME/.wayland-session"
  else if command -q startx
    set _lightxdm_launcher startx
  end
  if test -z "$_lightxdm_launcher"
    set -l _lightxdm_cmd "bash install.sh"
    set -l _lightxdm_note " (type install.sh commands in the lightXDM folder)"
    if command -q lightxdm-install
      set _lightxdm_cmd lightxdm-install
      set _lightxdm_note ""
    end
    printf "%s\n" "TTY1 auto-start found no launcher (~/.wayland-session not executable, startx not installed); run $_lightxdm_cmd --doctor$_lightxdm_note" >&2
  else if XDG_STATE_HOME="$XDG_STATE_HOME" XDG_RUNTIME_DIR="$XDG_RUNTIME_DIR" BASH_ENV= /bin/bash -c '_lightxdm_record_attempt() (
    local root="${XDG_STATE_HOME:-}"
    if [[ "$root" != /* || "$root" == *$'\''\\n'\''* || "$root/" == */../* ]]; then
        root="${HOME%/}/.local/state"
    fi
    local persistent="$root/lightxdm/startx-attempts"
    local marker="$HOME/.config/lightxdm/no-autostart"
    local file dir parent mode now ts recent count=0 i tmp="" cmdline=""
    local locked_dir="" lock_fd lock_status
    local -a candidates=("$persistent") files=() histories=()
    [[ -z ${XDG_RUNTIME_DIR:-} ]] || candidates+=("${XDG_RUNTIME_DIR%/}/lightxdm-startx-attempts")

    # The kernel leaves dotted parameters such as systemd.* and rd.* to userspace. This one skips
    # auto-start for one boot without recording an attempt.
    { read -r cmdline </proc/cmdline; } 2>/dev/null || :
    if [[ " $cmdline " == *" lightxdm.autostart=0 "* ]]; then
        printf "%s\\n" "TTY1 auto-start skipped for this boot: lightxdm.autostart=0 is on the kernel command line." >&2
        return 1
    fi

    # An opt-in keypress window opens the TTY1 shell for this login only. It waits before taking any
    # lock or recording an attempt, so a skipped launch leaves no trace.
    local delay_file="$HOME/.config/lightxdm/autostart-delay" delay="" saved=""
    if [[ -e $delay_file || -L $delay_file ]]; then
        if [[ ! -L $HOME/.config && ! -L ${delay_file%/*} ]]; then
            if [[ -f $delay_file && ! -L $delay_file ]]; then
                { IFS= read -r delay <"$delay_file"; } 2>/dev/null || :
            fi
            if [[ -n $delay && ${#delay} -le 2 && $delay != *[!0123456789]* ]] && (( 10#$delay >= 1 && 10#$delay <= 30 )); then
                # Ctrl-C, Ctrl-Z, Ctrl-\\, Ctrl-S and Ctrl-Q count as keys here; none of them ends the login files or stops the output.
                saved=$(stty -g 2>/dev/null) && stty intr undef quit undef susp undef -ixon 2>/dev/null || :
                printf "Starting the desktop in %d s; press any key for a shell.\\n" "$((10#$delay))"
                if read -rsn1 -t "$((10#$delay))"; then
                    # An arrow or function key sends several bytes; keep the rest off the command line.
                    while read -rsn1 -t 0.05; do :; done
                    [[ -z $saved ]] || stty "$saved" 2>/dev/null || :
                    printf "%s\\n" "TTY1 auto-start skipped: key pressed." >&2
                    return 1
                fi
                [[ -z $saved ]] || stty "$saved" 2>/dev/null || :
            else
                printf "%s\\n" "TTY1 auto-start delay ignored: $delay_file must be a regular file whose first line is 1 to 30 seconds." >&2
            fi
        else
            printf "%s\\n" "TTY1 auto-start delay ignored: ~/.config or ~/.config/lightxdm is a symlink." >&2
        fi
    fi

    # Optional crash-loop window in seconds (30-300); defaults to 30 s when absent or ignored.
    local window=30 window_file="$HOME/.config/lightxdm/crash-window" window_raw=""
    if [[ -e $window_file || -L $window_file ]]; then
        if [[ ! -L $HOME/.config && ! -L ${window_file%/*} ]]; then
            if [[ -f $window_file && ! -L $window_file ]]; then
                { IFS= read -r window_raw <"$window_file"; } 2>/dev/null || :
            fi
            if [[ -n $window_raw && ${#window_raw} -le 3 && $window_raw != *[!0123456789]* ]] && (( 10#$window_raw >= 30 && 10#$window_raw <= 300 )); then
                window=$((10#$window_raw))
            else
                printf "%s\\n" "TTY1 crash window ignored: $window_file must be a regular file whose first line is 30 to 300 seconds; using 30s." >&2
            fi
        else
            printf "%s\\n" "TTY1 crash window ignored: ~/.config or ~/.config/lightxdm is a symlink; using 30s." >&2
        fi
    fi

    # Sample the clock after any keypress wait so the escape window consumes no launch history.
    printf -v now "%(%s)T" -1

    # Each counter keeps its own timestamps. Both count toward the limit when storage changes.
    for file in "${candidates[@]}"; do
        dir=${file%/*}
        [[ $dir == /* && ! -L $dir ]] || continue
        parent=$dir
        while [[ -n $parent && $parent != "${HOME%/}" ]]; do
            [[ ! -L $parent ]] || continue 2
            parent=${parent%/*}
        done
        if [[ $file == "$persistent" && ! -d $dir ]]; then
            mkdir -p -- "${dir%/*}" 2>/dev/null || continue
            # Another login may create the counter directory first.
            mkdir -m 700 -- "$dir" 2>/dev/null || [[ -d $dir && ! -L $dir ]] || continue
        fi
        [[ -d $dir && -O $dir && -x $dir ]] || continue
        mode=$(stat -c %a -- "$dir" 2>/dev/null) || continue
        (( (8#$mode & 022) == 0 )) || continue
        [[ $file == "$persistent" || $mode == 700 ]] || continue
        [[ ! -L $file ]] || continue
        # Lock the directory inode across the read and rename. The subshell releases both locks on return.
        if [[ ! $dir -ef $locked_dir ]]; then
            { exec {lock_fd}<"$dir"; } 2>/dev/null || continue
            lock_status=0
            flock -n -E 75 "$lock_fd" 2>/dev/null || lock_status=$?
            if (( lock_status == 75 )); then
                printf "%s\\n" "TTY1 auto-start skipped: another login is recording a launch attempt." >&2
                return 1
            fi
            (( lock_status == 0 )) || continue
            locked_dir=$dir
        fi
        recent=""
        if [[ -e $file ]]; then
            [[ -f $file && -r $file ]] || continue
            while IFS= read -r ts || [[ -n $ts ]]; do
                if [[ -n $ts && ${#ts} -le 18 && $ts != *[!0123456789]* ]] &&
                    (( now - 10#$ts >= 0 && now - 10#$ts <= window )); then
                    recent+="$ts"$'\''\\n'\''
                    if (( ++count >= 3 )); then break; fi
                fi
            done 2>/dev/null < "$file" || continue
        fi
        files+=("$file")
        histories+=("$recent")
    done

    [[ ! -e $marker ]] || return 1
    if (( count >= 3 )); then
        if [[ ! -L $HOME/.config && ! -L ${marker%/*} ]] && mkdir -p -- "${marker%/*}" 2>/dev/null &&
            tmp=$(mktemp -- "${marker%/*}/.no-autostart.XXXXXX" 2>/dev/null) &&
            mv -Tf -- "$tmp" "$marker" 2>/dev/null; then
            rm -f -- "${files[@]}" 2>/dev/null || :
            local cmd="bash install.sh" note=" (type install.sh commands in the lightXDM folder)"
            if command -v lightxdm-install >/dev/null 2>&1; then
                cmd="lightxdm-install" note=""
            fi
            printf "%s\\n" "TTY1 auto-start paused: the session was started 3 times within ${window}s; run '\''rm ~/.config/lightxdm/no-autostart'\'' to resume. Diagnose: $cmd --doctor; restore and resume: $cmd --recover; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart$note"
        else
            [[ -z $tmp ]] || rm -f -- "$tmp"
            printf "%s\\n" "TTY1 auto-start paused for this login after 3 starts within ${window}s. Could not create $marker." >&2
        fi
        return 1
    fi

    for i in "${!files[@]}"; do
        file=${files[i]}
        tmp=$(mktemp -- "${file%/*}/.startx-attempts.XXXXXX" 2>/dev/null) || continue
        if printf "%s%s\\n" "${histories[i]}" "$now" 2>/dev/null >| "$tmp" &&
            mv -Tf -- "$tmp" "$file" 2>/dev/null; then
            return 0
        fi
        rm -f -- "$tmp"
    done
    printf "%s\\n" "TTY1 auto-start skipped: could not record a launch attempt. Check $persistent and XDG_RUNTIME_DIR." >&2
    return 1
)
_lightxdm_record_attempt'
    set -l _lightxdm_command $_lightxdm_launcher
    set -l _lightxdm_wrapper "$HOME/.config/lightxdm/session-wrapper"
    if test -f "$_lightxdm_wrapper"; and test -x "$_lightxdm_wrapper"; and test -O "$_lightxdm_wrapper"; and not test -L "$_lightxdm_wrapper"
      set _lightxdm_command $_lightxdm_wrapper $_lightxdm_launcher
    else if test -e "$_lightxdm_wrapper"; or test -L "$_lightxdm_wrapper"
      printf "%s\n" "TTY1 session wrapper ignored: $_lightxdm_wrapper must be a regular executable file you own." >&2
    end
    if test -e "$HOME/.config/lightxdm/return-to-shell"
      if test -e "$HOME/.config/lightxdm/session-journal"; and command -q systemd-cat
        systemd-cat -t lightxdm $_lightxdm_command
      else
        command $_lightxdm_command
      end
      printf "Desktop session ended (status %d); this shell stays logged in on TTY1. Type exit to log out.\n" $status
    else
      if test -e "$HOME/.config/lightxdm/session-journal"; and command -q systemd-cat
        exec systemd-cat -t lightxdm $_lightxdm_command
      end
      exec $_lightxdm_command
    end
  end
else if status is-login; and status is-interactive; and test -z "$DISPLAY"; and test -z "$WAYLAND_DISPLAY"; and test (tty) = /dev/tty1; and test -e "$HOME/.config/lightxdm/no-autostart"
  set -l _lightxdm_cmd "bash install.sh"
  set -l _lightxdm_note " (type install.sh commands in the lightXDM folder)"
  if command -q lightxdm-install
    set _lightxdm_cmd lightxdm-install
    set _lightxdm_note ""
  end
  printf "%s\n" "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart$_lightxdm_note" >&2
end
```

### Other login shells
lightXDM has no block for shells such as ksh, dash, or tcsh. Make Bash, zsh, or fish your login shell (`chsh -s /bin/bash`). To keep ksh or dash, let it hand TTY1 over to Bash, which reads the installed `~/.bash_profile`: add these lines to `~/.profile`.
```sh
# Hand an interactive login on TTY1 to Bash, unless a desktop already runs
case $- in
  *i*)
    if [ -z "${BASH_VERSION:-}${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && [ "$(tty)" = /dev/tty1 ]; then exec bash -l; fi
    ;;
esac
```
`--doctor` keeps its warning about the login shell, because it cannot see what that file does. With `/bin/sh` as the login shell the lines do nothing, because `/bin/sh` is Bash on Arch: use `chsh -s /bin/bash` instead.

## Setup
- The installer copies `.bash_profile` and `.xinitrc` (or `.wayland-session` for Plasma, GNOME, and Budgie) to your home. Installing an X11 desktop moves any `.wayland-session` aside and removes it so `startx` can run; uninstall restores the original backup. See [session files and backups](installation.md#session-files-and-backups).
- With the installed Bash profile, you can keep autologin enabled and temporarily skip the desktop using `~/.config/lightxdm/no-autostart` (see Recovery below).
- To enable TTY1 autologin, set up a systemd override for `agetty` on tty1 for your user:

### Example: Enable Autologin on TTY1 (systemd)

1. Create an override directory:
   ```sh
   sudo mkdir -p /etc/systemd/system/getty@tty1.service.d
   ```
2. Create the override file:
   ```sh
   sudo nano /etc/systemd/system/getty@tty1.service.d/lightxdm-autologin.conf
   ```
   Paste the following content (replace `YOURUSER` with your username):
   ```ini
   [Service]
   ExecStart=
   ExecStart=-/usr/bin/agetty --autologin YOURUSER --noclear %I $TERM
   ```
3. Reload systemd (takes effect at next login or reboot):
   ```sh
   sudo systemctl daemon-reload
   ```

**To disable autologin:**
Remove the override file and reload systemd (takes effect at next login or reboot):
```sh
sudo rm /etc/systemd/system/getty@tty1.service.d/lightxdm-autologin.conf
sudo systemctl daemon-reload
```

### Optional: Helper Script
You can use the provided `enable-autologin.sh` script to automate this setup (changes take effect at the next login or reboot). With the AUR package, `lightxdm-autologin` takes the same arguments as `enable-autologin.sh`, so the commands below become `sudo lightxdm-autologin YOURUSER`, `sudo lightxdm-autologin --disable`, and `lightxdm-autologin --status [--json]`. Run:
```sh
sudo bash enable-autologin.sh YOURUSER
```
This will create the override for you. `YOURUSER` must be the machine login owner, and only that account (or root itself) may turn autologin on or off with the script; `--status` is open to every account. A full install records the owner, and `sudo bash install.sh --set-owner <user>` changes it (see [Shared login settings](installation.md#shared-login-settings)). If `getty@tty1.service` is masked or disabled, the script changes nothing and asks you to run `systemctl unmask getty@tty1.service` or `systemctl enable getty@tty1.service`. If the target account is managed by `systemd-homed`, the script prints a warning to stderr that its home directory may not unlock without a password (autologin is still configured; it does not refuse). To remove autologin, run:
```sh
sudo bash enable-autologin.sh --disable
```
With `--require-password` (`sudo bash enable-autologin.sh --disable --require-password`), it reloads systemd and checks the loaded `getty@tty1.service` login command, failing when the reload fails, autologin still applies, or TTY1 password login cannot be verified; `install.sh --login-mode password` (and `--password-login`) runs it. To inspect the saved configuration without sudo, run:
```sh
bash enable-autologin.sh --status
bash enable-autologin.sh --status --json
```
This prints `enabled for <user> (<file>)` for the lightXDM drop-in (or an accepted legacy `override.conf`), otherwise `disabled`, or structured JSON (`"mode": "autologin-status"`, `"state": "enabled" | "disabled" | "unknown-needs-root"`, user/file details, `keyring_configured`, `dropin_files`, `warnings`, and `notes`) when `--json` is passed. It warns about other drop-ins that enable autologin or override it with a later `ExecStart=`, and, when autologin is enabled, about PAM keyring unlock lines and an unusable target account (missing from `getent passwd` with exit status `2`, mismatched passwd name, UID `0`, or a `*nologin`/`*false` shell; another `getent` error adds a `Note:` instead so an offline directory service is not reported as missing). It exits successfully without changing files or calling `systemctl`. The status describes the saved configuration; changes take effect at the next login or reboot.

## Recovery

Before starting the desktop, the Bash, zsh, and fish TTY1 hooks record the attempt by atomically renaming a temporary file to `${XDG_STATE_HOME:-~/.local/state}/lightxdm/startx-attempts`, falling back to `$XDG_RUNTIME_DIR/lightxdm-startx-attempts` if you own the runtime directory and its mode is `700`. If neither location can record the attempt, the hook prints a diagnostic and leaves you at the interactive TTY1 shell.

When a TTY1 login finds three attempts across both counters within the past 30 seconds (or the configured crash window in `~/.config/lightxdm/crash-window`, from 30 to 300 seconds), it pauses auto-start, creates `~/.config/lightxdm/no-autostart`, clears the counters, and prints how to resume. Run `bash install.sh --crash-window <seconds|default>` (`lightxdm-install` with the package; `30-300` writes `~/.config/lightxdm/crash-window` and `default` removes it, without `sudo`, standalone with optional `--dry-run` or combined with install / `--install-session`; see [cli-reference.md](cli-reference.md)) to raise the window when a desktop crashes more than 10 seconds after starting (so three starts no longer fit in 30 seconds). The Bash, zsh, and fish TTY1 hooks read only the first line of a regular, non-symlink file containing 30 to 300 under real `~/.config` and `~/.config/lightxdm` directories; anything else (including a file under a symlinked `~/.config` or `~/.config/lightxdm`) prints `TTY1 crash window ignored: ...` on stderr and falls back to 30 seconds. `install.sh --status` shows `Crash window: <n> s (<file>)` (or `ignored` / `unknown`, omitted when absent) and `Recent TTY1 launch attempts (<window>s): <n>` (`--status --json` adds `tty1.launch_attempt_window_seconds` and `tty1.recent_launch_attempts` while keeping `tty1.recent_launch_attempts_30s` at 30 seconds), and `--doctor` uses the configured window in its `Auto-start status` warning and adds a `Crash window` warning with a remedy when `~/.config/lightxdm/crash-window` is ignored. `install.sh --status` and `--doctor` combine recent timestamps from both `startx-attempts` and a safe mode-`700` `$XDG_RUNTIME_DIR/lightxdm-startx-attempts` counter (ignoring unsafe runtime directories or symlinks), and `--recover`, `--resume-autostart` and `--fix` clear both counters. `uninstall.sh` removes the persistent counter from the resolved state directory—the custom root saved in `~/.lightxdm-state-home`, an absolute `XDG_STATE_HOME` without newlines or `..` components passed through `sudo` (for older installations), or `~/.local/state/lightxdm` by default—and removes the state directory if empty (plus `~/.lightxdm-state-home` once cleanup succeeds).

You can also create the marker manually as your user from another TTY or SSH:
```sh
mkdir -p ~/.config/lightxdm
touch ~/.config/lightxdm/no-autostart
```
While the marker exists, the installed `.bash_profile` (and `zsh`/`fish` TTY1 snippets) skips the desktop launch and opens your interactive shell on the next TTY1 login. Other TTYs are unchanged, and no edit to `~/.bash_profile` is needed.

A session that hangs without crashing never reaches the three-start pause, and with autologin you may have no other TTY or SSH to create the marker from. For one boot, add `lightxdm.autostart=0` to the kernel command line in the boot loader (press `e` on the entry in systemd-boot or GRUB and append it to the kernel options). The Bash, zsh, and fish TTY1 hooks then print `TTY1 auto-start skipped for this boot: lightxdm.autostart=0 is on the kernel command line.`, record no launch attempt, and open your interactive shell. Only that exact word counts (`lightxdm.autostart=1` starts the desktop as usual), and the boot loader does not keep the edit, so the next normal boot starts the desktop again unless you create the marker first. If the word is saved in the boot loader entry, every boot skips the desktop: `install.sh --status` then shows `TTY1 auto-start: skipped for this boot (lightxdm.autostart=0 is on the kernel command line)` (`tty1.autostart_skipped_this_boot` in `--json`; an existing `no-autostart` marker is shown first), and `--doctor` adds an `Auto-start status` warning that tells you to boot without it; like every warning it leaves the exit status at 0.

To get a shell from the TTY1 keyboard at any boot, with no second TTY, SSH, or marker to remove later, run `bash install.sh --autostart-delay <seconds|off>` (`lightxdm-install` with the package; `1-30` sets `~/.config/lightxdm/autostart-delay` and `off` removes it, without `sudo`, standalone with optional `--dry-run` or combined with install / `--install-session`; see [cli-reference.md](cli-reference.md)). Or write a number of seconds from 1 to 30 to `~/.config/lightxdm/autostart-delay` manually:
```sh
mkdir -p ~/.config/lightxdm
echo 5 > ~/.config/lightxdm/autostart-delay
```
Each TTY1 login then prints `Starting the desktop in 5 s; press any key for a shell.` and waits, before it takes the counter lock or records a launch attempt. A key press prints `TTY1 auto-start skipped: key pressed.`, records no attempt, creates no marker, and opens your interactive shell for that login only; the next TTY1 login offers the window again. Without a key, the desktop starts when the wait ends. The Bash, zsh, and fish TTY1 hooks read only the first line of a regular, non-symlink file containing 1 to 30 under real `~/.config` and `~/.config/lightxdm` directories; anything else (including a file under a symlinked `~/.config` or `~/.config/lightxdm`) prints `TTY1 auto-start delay ignored: ...` on stderr and starts the desktop at once. The `no-autostart` marker and `lightxdm.autostart=0` are checked first, so either one skips the window. Because each start is recorded only after the wait, a delay over 10 seconds keeps three recorded starts from falling within the default 30-second window (raise `--crash-window` if you want the pause to still trigger, or use the key press as your way out of a crash loop). `install.sh --status` shows the setting as `Auto-start delay: 5 s (<file>)`, or `ignored` for a file the hooks would ignore (`tty1.autostart_delay_seconds` in `--json`, `null` when unset or ignored). When `~/.config` or `~/.config/lightxdm` is a symlink, which lightXDM skips, the row reads `Auto-start delay: unknown (...)` and the field is `null`. The hooks' warning scrolls away as soon as the desktop starts, so `--doctor` adds an `Auto-start delay` warning for a file they ignore, with a remedy for the cause: `bash install.sh --autostart-delay 5` (or `--autostart-delay off`) for a regular file whose first line is invalid, `chmod u+r -- <path>` for an unreadable regular file (with a `sudo chown` first when someone else owns it), `bash install.sh --autostart-delay off`, then `bash install.sh --autostart-delay 5` to replace a symlink, making a symlinked `~/.config` or `~/.config/lightxdm` a real directory, or moving a directory or other non-regular file aside. Like every warning it leaves the exit status at 0. Remove the file to start the desktop without waiting. A `~/.bash_profile`, `~/.zprofile` or `config.fish` with the start block of v1.1.0 or older reads neither this file nor `~/.config/lightxdm/crash-window`: `--autostart-delay` and `--crash-window` then set the value and print a note that names the commands for the current block (`--update`, then `--dotfile-updates accept` for a file with your own edits, or `--recover --de <id>` without saved install choices, where `<id>` is the installed desktop; for zsh and fish, remove the old block, then run `--setup-shell`).

To restore desktop auto-start at the next TTY1 login:
```sh
bash install.sh --resume-autostart    # checks the active launcher first, then clears the marker and attempt counters (optional --dry-run)
# Or remove the marker directly without checking the launcher:
rm ~/.config/lightxdm/no-autostart
```

To keep the session's output, run `bash install.sh --session-journal on` (`lightxdm-install` with the package; `on` creates and `off` removes `~/.config/lightxdm/session-journal` without `sudo`, standalone with optional `--dry-run` or combined with install / `--install-session`; see [cli-reference.md](cli-reference.md)), or create it manually with `mkdir -p ~/.config/lightxdm && touch ~/.config/lightxdm/session-journal`. From the next TTY1 login, the session's stdout and stderr go to the journal; read them with `bash install.sh --session-log` (`lightxdm-install --session-log`) or `journalctl -b -t lightxdm` (or `journalctl -b -1 -t lightxdm` after a reboot). This needs `systemd-cat` (part of systemd). Plasma and GNOME start most of their components as systemd user services, and uwsm runs a compositor as one (`--uwsm`); these log under their own names (`journalctl --user -b`, or `journalctl --user -b -1` after a reboot), so a crash that paused auto-start is there already, and `--doctor` names this journal in its pause advice and its recent-launch warning for such a session. The `lightxdm` identifier holds only what the session launcher itself prints, which on a working Plasma session can be nothing. Run `bash install.sh --session-journal off` (or remove the file) to send the output to the terminal again.

By default the TTY1 hooks replace the login shell with the desktop, so logging out of an autologin desktop makes getty log you in and start the desktop again at once, and quick logouts count toward the crash-loop pause. To get a console instead, create `~/.config/lightxdm/return-to-shell` with `mkdir -p ~/.config/lightxdm && touch ~/.config/lightxdm/return-to-shell`. From the next TTY1 login, the Bash, zsh, and fish hooks still record the launch attempt and still honor `session-journal`, but run the desktop as a child of the login shell. When the desktop exits they print `Desktop session ended (status N); this shell stays logged in on TTY1. Type exit to log out.` and continue with the rest of your shell startup (`~/.bashrc` for Bash). Type `exit` to log out; with autologin, getty then starts the desktop again. `install.sh --status` shows `Return to shell: enabled (<file> exists; ...)` while the marker exists (`tty1.return_to_shell` in `--json`), and `Return to shell: unknown (...)` with `null` in `--json` when a symlinked `~/.config` or `~/.config/lightxdm` is skipped. Remove the file to restore the default.

**Screen-lock risk:** the shell left on TTY1 is already logged in. With password login (no lightXDM autologin drop-in), a screen locker or compositor that crashes ends the desktop session and leaves that authenticated shell open to anyone at the keyboard, where the default setup would return to a password prompt. `--doctor` warns (`Return to shell`) when the marker exists and lightXDM's autologin drop-in is not enabled. Autologin opens a shell for anyone at TTY1 already, so the doctor stays quiet there.

To run the desktop through a command of your own (an SSH agent, `nice`, a logger) without editing the managed launcher, create an executable `~/.config/lightxdm/session-wrapper`. After recording the launch attempt, the Bash, zsh, and fish hooks run it in front of the launcher and pass the launcher (`$HOME/.wayland-session` or `startx`) as its last argument, so the wrapper must end by running `"$@"`, normally with `exec`. The launcher stays as installed, so `--update` keeps refreshing it instead of writing a `*.lightxdm-new` beside an edited copy. Session-journal capture wraps the wrapper (`systemd-cat -t lightxdm <wrapper> <launcher>`), and with `return-to-shell` the status line reports the wrapper's exit status. For example, one `ssh-agent` for the whole session:

```sh
mkdir -p ~/.config/lightxdm
printf '%s\n' '#!/bin/sh' 'exec ssh-agent "$@"' >~/.config/lightxdm/session-wrapper
chmod 755 ~/.config/lightxdm/session-wrapper
```

The session launchers point `SSH_AUTH_SOCK` at `gpg-agent` when `enable-ssh-support` is set (see [gpg-agent.md](gpg-agent.md)), which replaces this agent's socket.

The wrapper must leave the launcher in the login session. One that moves it into a scope or service of its own (`systemd-run --user --scope`) leaves an X11 desktop without keyboard and mouse: the X server asks logind for the session of its own process, finds none there, and cannot open the input devices. To cap the desktop's memory, limit your account's slice instead; it covers every login of that account and its user services:

```sh
sudo systemctl set-property user-$(id -u).slice MemoryMax=8G
```

The limit applies at once and stays after a reboot. To remove it later, run the next command; it also removes every other override you set on that slice with `systemctl set-property` or `systemctl edit`:

```sh
sudo systemctl revert user-$(id -u).slice
```

The hooks use the file only when it is a regular executable file you own and not a symlink. Anything else at that path is ignored with `TTY1 session wrapper ignored: <path> must be a regular executable file you own.` on stderr, and the desktop starts without it. Every start through the wrapper counts toward the crash-loop pause, so a wrapper that fails at once pauses auto-start after three starts within 30 seconds (or the `--crash-window` value); `--doctor` then names it in the `Auto-start pause` advice (`mv ~/.config/lightxdm/session-wrapper{,.off}`). `install.sh --status` shows `Session wrapper: <path>`, `Session wrapper: ignored (...)`, or `Session wrapper: none` (`tty1.session_wrapper` in `--json`: the path, `"ignored"`, or `"none"`). The stderr warning scrolls away as soon as the desktop starts, so `--doctor` adds a `Session wrapper` warning for a wrapper the hooks ignore, with a remedy for the cause: `chmod u+x -- <path>` for a file that is not executable (with a `sudo chown` first when someone else owns it), replacing the link with the file it points to for a symlink, or moving a directory or other non-regular file aside. Like every warning it leaves the exit status at 0, and the `Session wrapper` doctor row appears only when `~/.config` and `~/.config/lightxdm` are real, searchable directories. Remove the file to start the launcher directly again.

`uninstall.sh` keeps `~/.config/lightxdm` and every file inside it in place, so these settings (`no-autostart`, `autostart-delay`, `crash-window`, `session-journal`, `return-to-shell`, `session-wrapper`) and any user session templates survive an uninstall and take effect again on a reinstall; see [What uninstall keeps](installation.md#what-uninstall-keeps) for why they are kept and how to remove the directory.

### Automated Diagnostics and Repair

Instead of editing files by hand, run these workflows as your regular user (previewing changes with `--dry-run` on `--recover`, `--resume-autostart`, or `--fix`):

- **Diagnose without changing anything (`--doctor` / `--doctor --json`)**:
  ```sh
  bash install.sh --doctor
  bash install.sh --doctor --json
  ```
  Runs read-only without `sudo` and exits `0` when healthy or `1` when issues remain (`--json` emits structured JSON checks and counts on stdout). Checks the home directory (`Home directory` fails for an unset, missing or non-directory `$HOME`, or a symlinked one root alone does not control, as the installer refuses it), a state directory lightXDM cannot write (`Install choices` names the command that repairs it), the active TTY1 launcher (`~/.wayland-session` vs `startx`/`~/.xinitrc`), template and `~/.config/lightxdm` user-template syntax and commands (warning when a user template differs from the active launcher, and suggesting `*.broken` fallback for broken built-in user templates), Bash syntax of `~/.bash_profile` and `~/.gpg-agent-gnome`/`~/.gpg-agent-kwallet`, the syntax of the zsh or fish login file when that is your login shell and it is installed (you repair the line it names: `--recover` never touches that file; zsh reports no error for some unfinished constructs, such as a here-document without its end, so no message is no proof there), `bash`/`zsh`/`fish` login-shell hooks (including malformed markers, unsafe symlinks/permissions, and outdated managed blocks), `~/.config/lightxdm/no-autostart` (with log hints: `journalctl --user -b` for a Plasma, GNOME or uwsm session, `journalctl -b -t lightxdm` when capture is on, `~/.local/share/xorg/Xorg.0.log` on X11, `bash install.sh --session-log`—`lightxdm-install` with the package—when a log source applies, or `bash install.sh --session-journal on` to enable journal capture for next start), `startx-attempts` and a safe mode-`700` `$XDG_RUNTIME_DIR/lightxdm-startx-attempts` (a combined recent-launch warning, naming `journalctl --user -b` for the same sessions, `journalctl -b -t lightxdm`, `bash install.sh --session-journal on`, and `bash install.sh --session-log` when a log source applies), `*.lightxdm-new` update files, existing helper dotfiles/dotfile records/PAM backup integrity, PAM keyring/GNOME session-type rules (warning when GNOME's block is configured for another user, or when a current-user GNOME block is left on a non-GNOME desktop as `stale-non-gnome`, which `install.sh --status` also reports as `stale-non-gnome` in `--json`) and `.so` modules (including `.pacnew` state), `getty@tty1.service`, re-enabled display managers, TTY1 autologin conflicts and target-account validity (failing `Autologin` when the drop-in targets a missing, renamed, UID `0`, or non-interactive-shell account), and running kernel modules. A line in the display-manager record (`/etc/lightxdm/disabled-display-managers`) whose unit name `uninstall.sh` refuses fails the `Display managers` check, because `uninstall.sh` then refuses the whole file; `install.sh --status` names the same line in its `Disabled display managers` row (`invalid record (...)` when no valid unit is left), and `--status --json` reports it as `disabled_display_managers.invalid_unit` (`null` when every line is valid) while `state` and `units` still describe the valid lines.

- **Inspect the last TTY1 session log (`--session-log`)**:
  ```sh
  bash install.sh --session-log
  ```
  Runs read-only without `sudo`, writes nothing, refuses root and extra options, and exits `0` when it printed a log or `1` when no source applies, a path is unsafe (such as a symlinked, non-directory or unsearchable `~/.config` or `~/.config/lightxdm`, or a symlinked or non-regular Xorg log), or the log cannot be read (`journalctl` or `tail` missing, no or unreadable Xorg log, or the reader fails). Picks the source this setup writes to (`journalctl -t lightxdm` when `~/.config/lightxdm/session-journal` exists, `journalctl --user` for Plasma, GNOME, or `uwsm start`, or `${XDG_DATA_HOME:-~/.local/share}/xorg/Xorg.0.log` for X11 without capture) and prints one header line naming the source and window, followed by the log lines. With a regular, non-symlink `~/.config/lightxdm/no-autostart`, the journal sources print `mtime - crash_window - 5` to `mtime + 5` across reboots, while X11 prints `tail -n 50` of `Xorg.0.log`, preceded by `Xorg.0.log.old` when present and the marker predates `Xorg.0.log`. Without such a marker (missing, symlinked or a directory), it prints this boot's last 50 journal lines or `tail -n 50` of `Xorg.0.log`.

- **Restore home session dotfiles (`--recover`)**:
  ```sh
  bash install.sh --recover --dry-run
  bash install.sh --recover
  ```
  Runs without `sudo` using your saved `install-choices` (or `--de <id>`), optional `--dry-run`, and optional `--setup-shell <zsh|fish|auto>`. It validates template syntax and commands first (suggesting `mv ... *.broken` to fall back to the bundled template for broken built-in user templates), backs up your edited dotfiles as `*.lightxdm-edited*`, restores fresh home dotfiles (`~/.bash_profile`, `~/.xinitrc` or `~/.wayland-session`, GPG helper, autostart desktop entry), removes any X11-shadowing `~/.wayland-session` and stale `*.lightxdm-new` files, clears `~/.config/lightxdm/no-autostart`, `startx-attempts`, and any safe mode-`700` `$XDG_RUNTIME_DIR/lightxdm-startx-attempts` counter, and optionally updates managed `zsh`/`fish` hooks. Packages, `/etc/pam.d/login`, and systemd units stay untouched.

- **Check the active launcher and resume auto-start (`--resume-autostart`)**:
  ```sh
  bash install.sh --resume-autostart --dry-run
  bash install.sh --resume-autostart
  ```
  Runs without `sudo` (optional `--dry-run`) after you have fixed a hand-edited launcher yourself and do not want `--recover` to move it aside. It validates the saved desktop's active launcher (`~/.wayland-session` or `~/.xinitrc` — permissions, Wayland shadowing, Bash syntax, and session commands) first; if the launcher fails, it exits `1`, keeps `~/.config/lightxdm/no-autostart`, and points to `--recover`. When the launcher passes, it removes `~/.config/lightxdm/no-autostart` (refusing directory or symlinked markers and symlinked `~/.config`/`~/.config/lightxdm`) and clears both `startx-attempts` and safe mode-`700` `$XDG_RUNTIME_DIR/lightxdm-startx-attempts` without rewriting `~/.bash_profile`, `~/.xinitrc`/`~/.wayland-session`, or the GPG helpers. It prints a note if a usable `~/.config/lightxdm/session-wrapper` or `lightxdm.autostart=0` on the kernel command line is active, and prints `not paused` with exit `0` when no pause marker is present.

- **Repair home and system state (`--fix`)**:
  ```sh
  bash install.sh --fix --dry-run
  bash install.sh --fix
  ```
  Accepts `--dry-run`, `--non-interactive`, and `--de <id>`. It validates templates (suggesting `*.broken` fallback for broken built-in user templates), `~/.config*` directories, `installed-dotfiles`, and dotfile readability/type safety (plus inactive GPG helper syntax/symlink safety) first, preserves valid user-edited session dotfiles when only system state, a crash-loop pause (lifted as `--resume-autostart` does) or recent crash-loop counters (`startx-attempts` and a safe mode-`700` `$XDG_RUNTIME_DIR/lightxdm-startx-attempts`) need repair (delegating broken, missing, or shadowed launchers, broken helper/`~/.bash_profile` symlinks, and invalid Bash syntax in `~/.bash_profile` or the active GPG helper to home recovery), installs or refreshes outdated managed `zsh`/`fish` hooks (while refusing malformed markers, and symlinks to a file that starts nothing; a start block of your own behind a symlink stays as it is), uses `sudo` only when PAM or systemd/display-manager state requires inspection or repair (restoring missing, partial, or `.pacnew`-dropped PAM keyring and GNOME session-type rules and removing a `stale-non-gnome` current-user GNOME block left on a non-GNOME desktop, unmasking/enabling `getty@tty1.service`, and disabling re-enabled display managers), and finishes by re-running `--doctor`. See [cli-reference.md](cli-reference.md) for the full CLI reference.
