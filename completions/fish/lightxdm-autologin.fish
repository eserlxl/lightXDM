# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Load the shared function from beside this file only, never from the current directory.
if not functions -q __lightxdm_complete
    set -l _lightxdm_file (status filename)
    set -l _lightxdm_dir (status dirname)
    if string match -q -- '*/*' "$_lightxdm_file"; and test -n "$_lightxdm_dir"; and test "$_lightxdm_dir" != .; and test -f "$_lightxdm_dir/lightxdm-install.fish"
        source "$_lightxdm_dir/lightxdm-install.fish"
    end
end
complete -c lightxdm-autologin -f -a '(__lightxdm_complete)'
