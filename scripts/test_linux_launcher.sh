#!/bin/bash
# Copyright (C) 2026 ResonChat contributors.
# SPDX-License-Identifier: AGPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/../app"
launcher="$PWD/linux/packaging/resonchat-wrapper.sh"
cd build/linux/x64/release/bundle

# Check the whole release against the build container's ABI, including
# prebuilt FFI libraries that are not linked to the Flutter runner.
files=(./resonchat ./helpers/startup-error)
for lib in ./lib/*.so; do
  [[ $lib == ./lib/libdartjni.so ]] || files+=("$lib")
done
report=$(LC_ALL=C LD_LIBRARY_PATH="$PWD/lib" ldd -r "${files[@]}" 2>&1) || {
  echo "$report" >&2
  exit 1
}
if grep -E 'not found|undefined symbol:' <<< "$report"; then exit 1; fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
install -m 0755 "$launcher" "$tmp/AppRun"
cd "$tmp"
export PATH="$tmp:$PATH" LC_ALL=C DISPLAY=:99 XDG_CURRENT_DESKTOP=GNOME
unset WAYLAND_DISPLAY
cat > ldd <<'EOF'
#!/bin/bash
printf '%s\n' "$REPORT"
EOF
cat > zenity <<'EOF'
#!/bin/bash
tool=${0##*/}
echo "$tool" >> attempts
[[ " ${FAIL_TOOLS:-} " == *" $tool "* ]] && exit 1
printf '%s\n' "$@" > dialog
EOF
cat > resonchat <<'EOF'
#!/bin/bash
printf '%s\n' "$@" > started
EOF
chmod +x ldd zenity resonchat
ln -s /bin/true apt-get
mkdir helpers
for tool in kdialog xmessage notify-send helpers/startup-error; do
  ln -s "$tmp/zenity" "$tool"
done
check_failure() {
  local status=0
  : > attempts
  : > dialog
  REPORT="$1" ./AppRun 2>error || status=$?
  [[ $status == 127 && ! -f started ]]
  grep -Fq "$1" error
  local tried
  tried=$(paste -sd, attempts)
  [[ ${tried:-none} == "${2:-startup-error}" ]]
  if [[ ${3:-shown} == shown ]]; then grep -Fq "$1" dialog; else [[ ! -s dialog ]]; fi
}
check_failure 'libpulse-simple.so.0 => not found'
grep -Fq 'sudo apt install libpulse0' dialog
check_failure 'libgstapp-1.0.so.0 => not found'
grep -Fq 'sudo apt install libgstreamer-plugins-base1.0-0' dialog
check_failure 'libm.so.6: version GLIBC_2.43 not found (required by liblivekit_client_plugin.so)'
grep -Fq 'Upgrade your distribution' dialog
if grep -Fq 'apt install' dialog; then exit 1; fi
check_failure 'undefined symbol: g_once_init_enter_pointer (./resonchat)'
grep -Fq 'Upgrade your distribution' dialog
missing='libsecret-1.so.0 => not found'
XDG_CURRENT_DESKTOP=KDE:Plasma check_failure "$missing" kdialog
XDG_CURRENT_DESKTOP=LXQt FAIL_TOOLS=kdialog check_failure "$missing" kdialog,startup-error
check_failure 'libgtk-3.so.0 => not found' zenity
FAIL_TOOLS='startup-error zenity kdialog' check_failure "$missing" startup-error,zenity,kdialog,xmessage
DISPLAY='' WAYLAND_DISPLAY=wayland-0 FAIL_TOOLS='startup-error zenity kdialog' \
  check_failure "$missing" startup-error,zenity,kdialog unavailable
DISPLAY='' check_failure "$missing" none unavailable
REPORT='' ./AppRun 'argument with spaces'
grep -Fxq 'argument with spaces' started
