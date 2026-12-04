#!/usr/bin/env bash
set -euo pipefail

# Keep the official Linux host packages separate from Chromium's DEPS toolchains.
# shellcheck source=/dev/null
source /etc/os-release
privilege=()
if (( EUID != 0 )); then
    privilege=(sudo)
fi
case "$ID" in
    arch)
        packages=(
            base-devel python perl gperf nss alsa-lib glib2 gtk3 nspr freetype2
            cairo dbus xorg-server-xvfb xorg-xdpyinfo
            git curl ca-certificates file imagemagick librsvg python-pillow unzip zip xz zstd
        )
        if pacman -Q "${packages[@]}" >/dev/null 2>&1; then
            printf 'Arch host packages are installed.\n'
            exit 0
        fi
        command=(pacman -S --needed "${packages[@]}")
        ;;
    ubuntu)
        packages=(
            sudo ca-certificates lsb-release file git curl python3 python3-pillow
            imagemagick librsvg2-bin unzip zip xz-utils
        )
        "${privilege[@]}" apt-get update
        command=(apt-get install -y "${packages[@]}")
        ;;
    *)
        printf 'Unsupported build host: %s. See docs/BUILD.md.\n' "$PRETTY_NAME" >&2
        exit 1
        ;;
esac
exec "${privilege[@]}" "${command[@]}"
