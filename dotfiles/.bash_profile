# shellcheck shell=bash disable=SC1090
# ~/.bash_profile

[[ -n ${HOME:-} ]] || return 0
export PATH="$HOME/.local/bin${PATH+:$PATH}"

# print_shell_snippet embeds this function in the standalone zsh and fish hooks.
_lightxdm_record_attempt() (
    local root="${XDG_STATE_HOME:-}"
    if [[ "$root" != /* || "$root" == *$'\n'* || "$root/" == */../* ]]; then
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

    # The package keeps a record of the starts. After one that did not become a desktop its script says why and asks what
    # to do: 0 starts the desktop, 3 opens the shell, anything else goes on as if nobody had asked.
    local logins="$root/lightxdm/logins" guard=/usr/share/lightxdm/lib/start-guard.sh asked=1
    local empty="${XDG_RUNTIME_DIR:-}/lightxdm-empty"
    local -a starts=()
    [[ ! -f $logins ]] || mapfile -t starts 2>/dev/null <"$logins" || :
    if [[ -z ${LIGHTXDM_START_LOCKED:-} && ${#starts[@]} -gt 0 && ${starts[-1]} != "good "* && -x $guard ]]; then
        asked=0
        "$guard" ask "$logins" || asked=$?
        (( asked != 3 )) || return 1
    fi
    # Empty settings that an earlier login asked for are not for this start.
    (( asked == 0 )) || [[ ! -e $empty ]] || { "$guard" tidy "$logins" || rm -rf -- "$empty"; } 2>/dev/null

    # An opt-in keypress window opens the TTY1 shell for this login only. It waits before taking any
    # lock or recording an attempt, so a skipped launch leaves no trace. --start-locked sets
    # LIGHTXDM_START_LOCKED=1 to skip it because nobody sits at the keyboard to press a key.
    local delay_file="$HOME/.config/lightxdm/autostart-delay" delay="" saved=""
    if (( asked != 0 )) && [[ -z ${LIGHTXDM_START_LOCKED:-} && ( -e $delay_file || -L $delay_file ) ]]; then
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

    # The graphics driver can load later than TTY1 logs in, and a desktop started before it ends at once: wait up to
    # 5 s for it. A wait in vain lengthens the crash window by more than three starts spend on it, so a computer that
    # never gets the driver still pauses.
    for ((i = 0; i < 25; i++)); do
        [[ $(loginctl show-seat seat0 -p CanGraphical --value 2>/dev/null) == no ]] || break
        (( i )) || printf "%s\n" "TTY1 auto-start waits up to 5 s for a graphics device." >&2
        sleep 0.2
    done
    (( i < 25 )) || window=$((window + 25))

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
            # Somebody who answered the question knows of the starts before: the count begins anew.
            while IFS= read -r ts || [[ -n $ts ]]; do
                if (( asked != 0 )) && [[ -n $ts && ${#ts} -le 18 && $ts != *[!0123456789]* ]] &&
                    (( now - 10#$ts >= 0 && now - 10#$ts <= window )); then
                    recent+="$ts"$'\n'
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
            printf "%s\n" "TTY1 auto-start paused: the session was started 3 times within ${window}s; run 'rm ~/.config/lightxdm/no-autostart' to resume. Diagnose: $cmd --doctor; restore and resume: $cmd --recover; read the crash log: $cmd --session-log; resume without restoring dotfiles: $cmd --resume-autostart$note"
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
            # The desktop takes the place of the login shell, which is the parent of this function in zsh and fish.
            parent=$$
            [[ $- == *i* ]] || parent=$PPID
            [[ $file != "$persistent" || ! -x $guard ]] || setsid -f "$guard" watch "$logins" "$parent" </dev/null >/dev/null 2>&1
            return 0
        fi
        rm -f -- "$tmp"
    done
    printf "%s\n" "TTY1 auto-start skipped: could not record a launch attempt. Check $persistent and XDG_RUNTIME_DIR." >&2
    return 1
)

# Start the session only from an interactive tty1 login shell, if not already inside X or Wayland,
# before ~/.bashrc can replace the shell or export tty-only settings
if [[ $- == *i* && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && ! -e $HOME/.config/lightxdm/no-autostart ]]; then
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
    elif _lightxdm_record_attempt; then
        # An optional user-owned wrapper runs in front of the launcher and receives it as its last argument.
        _lightxdm_command=("$_lightxdm_launcher")
        _lightxdm_wrapper=$HOME/.config/lightxdm/session-wrapper
        if [[ -f $_lightxdm_wrapper && -x $_lightxdm_wrapper && -O $_lightxdm_wrapper && ! -L $_lightxdm_wrapper ]]; then
            _lightxdm_command=("$_lightxdm_wrapper" "$_lightxdm_launcher")
        elif [[ -e $_lightxdm_wrapper || -L $_lightxdm_wrapper ]]; then
            printf "%s\n" "TTY1 session wrapper ignored: $_lightxdm_wrapper must be a regular executable file you own." >&2
        fi
        # Somebody chose one start with empty settings after a start that failed.
        _lightxdm_empty=${XDG_RUNTIME_DIR:-}/lightxdm-empty/start
        [[ ! -f $_lightxdm_empty || ! -x $_lightxdm_empty || ! -O $_lightxdm_empty ]] ||
            _lightxdm_command=("$_lightxdm_empty" "${_lightxdm_command[@]}")
        if [[ -e $HOME/.config/lightxdm/return-to-shell ]]; then
            # Run the session as a child, so this login shell stays on TTY1 after the desktop exits.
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
    unset _lightxdm_launcher _lightxdm_wrapper _lightxdm_empty _lightxdm_command _lightxdm_cmd _lightxdm_note
elif [[ $- == *i* && -z ${DISPLAY:-} && -z ${WAYLAND_DISPLAY:-} && $(tty) == /dev/tty1 && -e $HOME/.config/lightxdm/no-autostart ]]; then
    _lightxdm_cmd="bash install.sh" _lightxdm_note=" (type install.sh commands in the lightXDM folder)"
    if command -v lightxdm-install >/dev/null 2>&1; then
        _lightxdm_cmd="lightxdm-install" _lightxdm_note=""
    fi
    printf "%s\n" "TTY1 auto-start is paused (~/.config/lightxdm/no-autostart). Diagnose: $_lightxdm_cmd --doctor; restore and resume: $_lightxdm_cmd --recover; read the crash log: $_lightxdm_cmd --session-log; resume without restoring dotfiles: $_lightxdm_cmd --resume-autostart$_lightxdm_note" >&2
    unset _lightxdm_cmd _lightxdm_note
fi
unset -f _lightxdm_record_attempt

# Load interactive shell config
[[ -f ~/.bashrc ]] && . ~/.bashrc
