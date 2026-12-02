#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2025-2026 Eser KUBALI
# SPDX-License-Identifier: GPL-3.0-or-later
# Render one bundled launcher, e.g. bash tests/render-xinitrc.sh xfce > dotfiles/.xinitrc-xfce
# shellcheck source-path=SCRIPTDIR
set -euo pipefail

. "$(dirname "${BASH_SOURCE[0]}")/../lib/x11-startup.sh"

if [[ $# -eq 1 ]]; then
  case "$1" in
    i3 | xfce | mate | cinnamon | lxde | lxqt) render_xinitrc "$1"; exit ;;
  esac
fi
echo 'Usage: bash tests/render-xinitrc.sh <i3|xfce|mate|cinnamon|lxde|lxqt>' >&2
exit 1
