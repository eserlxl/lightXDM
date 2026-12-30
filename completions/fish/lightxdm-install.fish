# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Fish completion for lightxdm-* commands, generated from their --help output.

function __lightxdm_complete
    set -l tokens (commandline -opc)
    test (count $tokens) -ge 1
    or return 0
    set -l -- cmd "$tokens[1]"
    set -l cword (count $tokens)
    set -l -- cur (commandline -ct)
    set -l -- prev "$tokens[-1]"

    # Run only one of the four launchers, found on PATH at an absolute path. Completion fires for a typed path
    # whose last part matches (./x/lightxdm-install) and command -s follows a relative PATH entry such as ".", so
    # either could run an untrusted file at TAB.
    switch "$cmd"
        case lightxdm-install lightxdm-update lightxdm-uninstall lightxdm-autologin
        case '*'
            return 0
    end
    set -l -- cmd_path (command -s -- "$cmd" 2>/dev/null)
    or return 0
    test (count $cmd_path) -eq 1
    or return 0
    string match -q -- '/*' "$cmd_path"
    or return 0

    set -l cache_key (string escape --style=var -- "$cmd_path")
    set -l cache_var "__lightxdm_help_cache_$cache_key"
    set -l help_lines
    if set -q $cache_var
        set -- help_lines $$cache_var
    else
        set -- help_lines (command $cmd_path --help 2>/dev/null)
        or return 0
        test (count $help_lines) -gt 0; and string length -q -- $help_lines
        or return 0
        set -g -- $cache_var $help_lines
    end

    set -l re_opt '^  (--[[:alnum:]][[:alnum:]-]*)(?:[[:space:]]+(.*))?$'
    set -l re_short_long '^  -[[:alnum:]],[[:space:]]+(--[[:alnum:]][[:alnum:]-]*)(?:[[:space:]]+(.*))?$'
    set -l re_enum '^<([^>|[:space:]]+(?:\|[^>|[:space:]]+)+)>'
    set -l re_user_arg '^<user(?:name)?>'
    set -l re_de_list '^<id>[[:space:]]+configure this desktop:[[:space:]]+([^,]+),'
    set -l re_usage_help '^Usage:.*--help([^[:alnum:]-]|$)'
    set -l re_pos_user '^  <username>[[:space:]]'

    set -l opts
    set -l opt_val_keys
    set -l opt_val_lists
    set -l opt_user
    set -l de_builtins ""
    set -l has_help 0
    set -l has_username_pos 0

    for line in $help_lines
        set -l opt ""
        set -l rest ""
        set -l m
        if set -- m (string match -r -- "$re_opt" "$line")
            set -- opt "$m[2]"
            if set -q m[3]
                set -- rest "$m[3]"
            end
        else if set -- m (string match -r -- "$re_short_long" "$line")
            set -- opt "$m[2]"
            if set -q m[3]
                set -- rest "$m[3]"
            end
        else if string match -rq -- "$re_pos_user" "$line"
            set has_username_pos 1
        end
        if string match -rq -- "$re_usage_help" "$line"
            set has_help 1
        end
        test -n "$opt"
        or continue
        if not contains -- "$opt" $opts
            set -a -- opts "$opt"
        end
        set -l em
        set -l dm
        if set -- em (string match -r -- "$re_enum" "$rest")
            # <seconds|off> in --help is a number placeholder, not a value.
            set -l filtered_vals
            for raw_val in (string split '|' -- "$em[2]")
                if test -n "$raw_val"; and test "$raw_val" != "seconds"
                    set -a -- filtered_vals "$raw_val"
                end
            end
            if test (count $filtered_vals) -gt 0
                set -l -- joined_vals (string join '|' -- $filtered_vals)
                set -l vidx
                if set vidx (contains -i -- "$opt" $opt_val_keys)
                    set -- opt_val_lists[$vidx] "$joined_vals"
                else
                    set -a -- opt_val_keys "$opt"
                    set -a -- opt_val_lists "$joined_vals"
                end
            end
        else if test "$opt" = --de; and set -- dm (string match -r -- "$re_de_list" "$rest")
            set -- de_builtins "$dm[2]"
        else if string match -rq -- "$re_user_arg" "$rest"
            if not contains -- "$opt" $opt_user
                set -a -- opt_user "$opt"
            end
        end
    end

    if test $has_help -eq 1; and not contains -- --help $opts
        set -a -- opts --help
    end

    if test "$prev" = --de; and contains -- --de $opts
        set -l de_cands
        if test -z "$de_builtins"
            set de_builtins "plasma gnome xfce lxqt lxde mate cinnamon budgie i3"
        end
        for id in (string match -ra -- '[^[:space:]]+' "$de_builtins")
            if not contains -- "$id" $de_cands
                set -a -- de_cands "$id"
            end
        end
        if set -q HOME; and test -n "$HOME"
            set -l -- home_trimmed (string replace -r '/+$' '' -- "$HOME")
            set -l -- cfg_dir "$home_trimmed/.config/lightxdm"
            if test -d "$cfg_dir"; and test -r "$cfg_dir"; and test -x "$cfg_dir"
                for f in "$cfg_dir"/.xinitrc-* "$cfg_dir"/.wayland-session-*
                    test -f "$f"
                    or continue
                    set -l -- base (string replace -r '^.*/' '' -- "$f")
                    set -l -- id (string replace -r '^(\.xinitrc-|\.wayland-session-)' '' -- "$base")
                    if string match -rq -- '^[abcdefghijklmnopqrstuvwxyz0123456789_][abcdefghijklmnopqrstuvwxyz0123456789_-]*$' "$id"; and not contains -- "$id" $de_cands
                        set -a -- de_cands "$id"
                    end
                end
            end
        end
        for id in $de_cands
            printf '%s\n' "$id"
        end
        return 0
    end

    if contains -- "$prev" --install-session --from-session; and contains -- "$prev" $opts
        set -l matches
        if functions -q __fish_complete_path
            for f in (__fish_complete_path "$cur")
                set -l -- clean (string replace -r '\t.*$' '' -- "$f")
                if string match -rq -- '(/|\.desktop)$' "$clean"; and not contains -- "$clean" $matches
                    set -a -- matches "$clean"
                end
            end
        end
        set -l session_root ""
        if set -q SESSION_ROOT; and test -n "$SESSION_ROOT"
            set -- session_root (string replace -r '/+$' '' -- "$SESSION_ROOT")
        end
        set -l -- xsessions_dir "$session_root/usr/share/xsessions"
        if set -q XSESSIONS_DIR; and test -n "$XSESSIONS_DIR"
            set -- xsessions_dir (string replace -r '/+$' '' -- "$XSESSIONS_DIR")
            if test -z "$xsessions_dir"
                set -- xsessions_dir /
            end
        end
        set -l -- wayland_dir "$session_root/usr/share/wayland-sessions"
        if set -q WAYLAND_SESSIONS_DIR; and test -n "$WAYLAND_SESSIONS_DIR"
            set -- wayland_dir (string replace -r '/+$' '' -- "$WAYLAND_SESSIONS_DIR")
            if test -z "$wayland_dir"
                set -- wayland_dir /
            end
        end
        set -l user_xsessions_dir ""
        if set -q USER_XSESSIONS_DIR; and test -n "$USER_XSESSIONS_DIR"
            set -- user_xsessions_dir (string replace -r '/+$' '' -- "$USER_XSESSIONS_DIR")
            if test -z "$user_xsessions_dir"
                set -- user_xsessions_dir /
            end
        end
        set -l user_wayland_dir ""
        if set -q USER_WAYLAND_SESSIONS_DIR; and test -n "$USER_WAYLAND_SESSIONS_DIR"
            set -- user_wayland_dir (string replace -r '/+$' '' -- "$USER_WAYLAND_SESSIONS_DIR")
            if test -z "$user_wayland_dir"
                set -- user_wayland_dir /
            end
        end
        set -l has_system_override 0
        if set -q SESSION_ROOT; and test -n "$SESSION_ROOT"
            set has_system_override 1
        else if set -q XSESSIONS_DIR; and test -n "$XSESSIONS_DIR"
            set has_system_override 1
        else if set -q WAYLAND_SESSIONS_DIR; and test -n "$WAYLAND_SESSIONS_DIR"
            set has_system_override 1
        end
        if test $has_system_override -eq 0
            set -l xdg_data_dir ""
            if set -q XDG_DATA_HOME; and test -n "$XDG_DATA_HOME"; and string match -q -- '/*' "$XDG_DATA_HOME"
                set -- xdg_data_dir (string replace -r '/+$' '' -- "$XDG_DATA_HOME")
                if test -z "$xdg_data_dir"
                    set -- xdg_data_dir /
                end
            else if set -q HOME; and test -n "$HOME"
                set -l -- home_trimmed (string replace -r '/+$' '' -- "$HOME")
                set -- xdg_data_dir "$home_trimmed/.local/share"
            end
            if test -n "$xdg_data_dir"
                set -l -- xdg_prefix "$xdg_data_dir"
                if test "$xdg_prefix" = /
                    set -- xdg_prefix ""
                end
                if test -z "$user_xsessions_dir"
                    set -- user_xsessions_dir "$xdg_prefix/xsessions"
                end
                if test -z "$user_wayland_dir"
                    set -- user_wayland_dir "$xdg_prefix/wayland-sessions"
                end
            end
        end
        if test -n "$user_xsessions_dir"; and test "$user_xsessions_dir" = "$xsessions_dir"
            set -- user_xsessions_dir ""
        end
        if test -n "$user_wayland_dir"; and test "$user_wayland_dir" = "$wayland_dir"
            set -- user_wayland_dir ""
        end
        for dir in "$xsessions_dir" "$wayland_dir" "$user_xsessions_dir" "$user_wayland_dir"
            test -n "$dir"; and test -d "$dir"; and test -r "$dir"; and test -x "$dir"
            or continue
            for f in "$dir"/*.desktop
                test -f "$f"
                or continue
                set -l -- base (string replace -r '^.*/' '' -- "$f")
                if not string match -q -- '.*' "$base"; and not contains -- "$base" $matches
                    set -a -- matches "$base"
                end
            end
        end
        for m in $matches
            printf '%s\n' "$m"
        end
        return 0
    end

    if test -n "$prev"
        set -l vidx
        if set vidx (contains -i -- "$prev" $opt_val_keys)
            for val in (string split '|' -- "$opt_val_lists[$vidx]")
                printf '%s\n' "$val"
            end
            return 0
        end
    end

    set -l is_user_opt 0
    set -l is_user_pos 0
    if test -n "$prev"; and contains -- "$prev" $opt_user
        set is_user_opt 1
        test "$prev" = --preset-user
        and set is_user_pos 1
    else if test $has_username_pos -eq 1; and test $cword -eq 1; and test -n "$cur"; and not string match -q -- '-*' "$cur"
        set is_user_pos 1
    end
    if test $is_user_opt -eq 1; or test $is_user_pos -eq 1
        # Same account rules as _lightxdm_complete (completions/bash/lightxdm-install). __fish_complete_users is
        # not called: it offers every account and runs getent from a relative PATH entry.
        set -l -- getent_path (command -s -- getent 2>/dev/null)
        set -l passwd_lines
        if string match -q -- '/*' "$getent_path"
            set -- passwd_lines (command $getent_path passwd 2>/dev/null)
            or set -- passwd_lines
        end
        if test (count $passwd_lines) -eq 0; and test -r /etc/passwd
            set -- passwd_lines (string match -- '*' </etc/passwd)
        end
        set -l user_seen
        for line in $passwd_lines
            set -l -- fields (string split ':' -- "$line")
            test -n "$fields[1]"; and not contains -- "$fields[1]" $user_seen
            or continue
            set -a -- user_seen "$fields[1]"
            string match -rq -- '^[0-9]+$' "$fields[3]"; and not string match -rq -- '^0+$' "$fields[3]"
            or continue
            if test $is_user_pos -eq 1
                string match -rq -- '(^|/)(nologin|false|git-shell)$' "$fields[7]"
                and continue
                string match -rq -- '^[abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-]+$' "$fields[1]"
                or continue
            end
            printf '%s\n' "$fields[1]"
        end
        return 0
    end

    for opt in $opts
        printf '%s\n' "$opt"
    end
end

complete -c lightxdm-install -f -a '(__lightxdm_complete)'
