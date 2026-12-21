#!/bin/bash
# Launcher for Claude Desktop (unofficial Arch package).
#
# Electron runs under X11 unless told otherwise, which on Wayland means
# XWayland and a blurry window on scaled screens. On a Wayland session this
# adds --ozone-platform=wayland, unless you chose a platform yourself.
#
# Your own extra flags go in ~/.config/claude-desktop-flags.conf
# (one or more per line, '#' starts a comment). This file is only read.
set -euo pipefail

app=/usr/lib/claude-desktop/claude-desktop
conf="${XDG_CONFIG_HOME:-${HOME:-}/.config}/claude-desktop-flags.conf"

user_flags=()
if [[ -r $conf ]]; then
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%%#*}
    [[ -n ${line//[[:space:]]/} ]] || continue
    read -r -a words <<<"$line"
    user_flags+=("${words[@]}")
  done <"$conf"
fi

wayland=()
if [[ -n ${WAYLAND_DISPLAY:-} || ${XDG_SESSION_TYPE:-} == wayland ]]; then
  wayland=(--ozone-platform=wayland)
  for f in "${user_flags[@]}" "$@"; do
    case $f in
      --ozone-platform=* | --ozone-platform-hint=*) wayland=() ;;
    esac
  done
fi

exec "$app" "${wayland[@]}" "${user_flags[@]}" "$@"
