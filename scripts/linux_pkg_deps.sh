# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Manual runtime Depends / Requires — only what packaging tools cannot infer.
# Sourced by build_deb_rpm.sh — do not execute directly.
#
# Linked .so dependencies (libgtk-3-0, libsecret-1-0, …) are left to:
#   Debian: dpkg-shlibdeps
#   RPM:    rpmbuild AutoReq (with private Flutter libs excluded from the scan)
#
# Command-line tools and dynamically loaded GStreamer elements are invisible
# to ELF scanners. audioplayers uses playbin (base), audiopanorama,
# autoaudiosink and the MP4 demuxer (good). Native voice notes use AAC (libav).
# Voice capture and mute detection prefer pw-record/wpctl, then parecord/pactl.
# Both paths encode with ffmpeg. open_filex needs xdg-open.

DEBIAN_RUNTIME=(
  gstreamer1.0-plugins-base
  gstreamer1.0-plugins-good
  gstreamer1.0-libav
  'pipewire-bin | pulseaudio-utils'
  'wireplumber | pulseaudio-utils'
  ffmpeg       # /usr/bin/ffmpeg
  xdg-utils    # /usr/bin/xdg-open
)

# ffmpeg-free is in Fedora; rpmfusion's ffmpeg also satisfies the binary.
# Fedora: pw-* live in pipewire-utils; wpctl in wireplumber.
RPM_RUNTIME=(
  gstreamer1-plugins-base
  gstreamer1-plugins-good
  gstreamer1-plugin-libav
  '((pipewire-utils and wireplumber) or pulseaudio-utils)'
  '(ffmpeg-free or ffmpeg)'
  xdg-utils
)

# Soft deps: a Secret Service provider for flutter_secure_storage / libsecret
# (libsecret itself comes from shlibdeps / AutoReq). Colour emoji font matches
# Gajim (Recommends, not Depends) so Linux FontLoader can find NotoColorEmoji.
DEBIAN_RECOMMENDS=(
  gnome-keyring
  fonts-noto-color-emoji
)

RPM_RECOMMENDS=(
  gnome-keyring
  google-noto-color-emoji-fonts
)

debian_runtime_csv() {
  local IFS=', '
  echo "${DEBIAN_RUNTIME[*]}"
}

debian_recommends_csv() {
  local IFS=', '
  echo "${DEBIAN_RECOMMENDS[*]}"
}

# Linked libraries come from AutoReq.
rpm_manual_requires_lines() {
  local p
  for p in "${RPM_RUNTIME[@]}"; do
    printf 'Requires: %s\n' "$p"
  done
  for p in "${RPM_RECOMMENDS[@]}"; do
    printf 'Recommends: %s\n' "$p"
  done
}
