#!/bin/bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
# Shared by AppImage (AppRun) and the /usr/bin/resonchat package launcher.

set -eu
root=/usr/lib/resonchat
if [[ ${0##*/} == AppRun ]]; then
  root=$(dirname "$(readlink -f "$0")")
  export XDG_DATA_DIRS="$root/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
elif [[ -d /app/lib/resonchat ]]; then
  root=/app/lib/resonchat
fi
cd "$root"
libs="$root/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# Keep the host's library search path for the dialog itself.
show_error() {
  local message="ResonChat could not start."$'\n\n'"$1"
  printf '%s\n' "$message" >&2
  [[ -n ${DISPLAY:-} || -n ${WAYLAND_DISPLAY:-} ]] || return 0

  # A desktop name is only a preference. Mixed installations are common.
  local desktop=${XDG_CURRENT_DESKTOP:-${XDG_SESSION_DESKTOP:-${DESKTOP_SESSION:-}}}
  local helper=./helpers/startup-error tool
  local tools=("$helper" zenity kdialog)
  case ":${desktop,,}:" in
    *:kde:*|*:plasma*:*|*:lxqt:*|*:deepin:*|*:dde:*) tools=(kdialog "$helper" zenity) ;;
  esac
  [[ -n ${DISPLAY:-} ]] && tools+=(xmessage)
  for tool in "${tools[@]}"; do
    command -v "$tool" >/dev/null || continue
    case "$tool" in
      "$helper")
        [[ $1 == *libgtk-3.so* || $1 == *libgdk-3.so* ]] && continue
        "$helper" "$1" && return ;;
      kdialog) kdialog --title ResonChat --error "$message" && return ;;
      zenity) zenity --error --no-markup --title=ResonChat --width=540 --text="$message" && return ;;
      xmessage) xmessage -center -title ResonChat "$message" && return ;;
    esac
  done
  return 0
}

# ldd can exit successfully even when a dependency or version is missing.
# Include libraries loaded through Dart FFI, but not the optional JNI bridge.
if command -v ldd >/dev/null; then
  report=$(LC_ALL=C LD_LIBRARY_PATH="$libs" ldd -r ./resonchat \
    ./lib/libsqlcipher.so ./lib/libomemo_pq_frb.so ./lib/libvodozemac_bindings_dart.so 2>&1 || :)
  # Missing libraries can cause hundreds of secondary symbol errors.
  pattern='not found|No such file'
  if ! [[ $report =~ $pattern ]]; then pattern='undefined symbol:'; fi
  if [[ $report =~ $pattern ]]; then
    details=$(sed -nE "/$pattern/{s/^[[:space:]]*//;p;}" <<< "$report" | sort -u | head -12)
    if [[ $details == *"version "* || $details == *"undefined symbol:"* ]]; then
      hint='System libraries are incompatible. Upgrade your distribution or use a compatible ResonChat build. Do not replace system libraries manually.'
    else
      hint='Install the missing libraries with your system package manager.'
      if command -v apt-get >/dev/null; then
        packages=()
        [[ $details == *libgtk-3.so* || $details == *libgdk-3.so* ]] && packages+=(libgtk-3-0)
        [[ $details == *libsecret-1.so* ]] && packages+=(libsecret-1-0)
        [[ $details == *libgstreamer-1.0.so* || $details == *libgstbase-1.0.so* ]] && packages+=(libgstreamer1.0-0)
        [[ $details == *libgstapp-1.0.so* ]] && packages+=(libgstreamer-plugins-base1.0-0)
        [[ $details == *libpulse*.so* ]] && packages+=(libpulse0)
        [[ $details == *libgbm.so* ]] && packages+=(libgbm1)
        [[ $details == *libdrm.so* ]] && packages+=(libdrm2)
        [[ $details == *libepoxy.so* ]] && packages+=(libepoxy0)
        [[ $details == *libstdc++.so* ]] && packages+=(libstdc++6)
        if (( ${#packages[@]} )); then hint+=$'\n'"sudo apt install ${packages[*]}"; fi
      fi
    fi
    show_error "$details"$'\n\n'"$hint"
    exit 127
  fi
fi

export LD_LIBRARY_PATH="$libs"
exec "$root/resonchat" "$@"
