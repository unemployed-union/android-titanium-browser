#!/usr/bin/env bash
set +x
set -euo pipefail

# Generate YeongduBrowser Android icon resources from res/yeongdu/ into a
# Chromium checkout (chrome/android/java/res_titanium_base).
#
# When no custom source files exist in res/yeongdu/, this script exits 0
# without modifying Chromium's Titanium-generated icons so builds remain valid
# until the final icon design is supplied.

if (( $# != 1 )); then
    printf 'Usage: %s <chromium-src-dir>\n' "$0" >&2
    exit 2
fi

src=$(realpath -e -- "$1")
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
repo_root=$(cd -- "$script_dir/../.." && pwd -P)
res_base="$src/chrome/android/java/res_titanium_base"
upstream_icon_sh="$repo_root/res/icon.sh"

[[ -d $res_base ]] || {
    printf 'Error: %s not found.\n' "$res_base" >&2
    exit 1
}

render_source() {
    local source_file=$1 size=$2 out_png=$3
    case "${source_file,,}" in
        *.svg)
            command -v rsvg-convert >/dev/null || {
                printf 'Error: rsvg-convert is required for SVG icons.\n' >&2
                exit 1
            }
            rsvg-convert -w "$size" -h "$size" -o "$out_png" "$source_file"
            ;;
        *.png|*.webp)
            command -v convert >/dev/null || {
                printf 'Error: ImageMagick convert is required for raster icons.\n' >&2
                exit 1
            }
            convert "$source_file" -background none -gravity center -resize "${size}x${size}" \
                -extent "${size}x${size}" "PNG32:$out_png"
            ;;
        *)
            printf 'Error: Unsupported icon format: %s\n' "$source_file" >&2
            exit 1
            ;;
    esac
}

pick_first() {
    local candidate
    for candidate in "$@"; do
        if [[ -f $candidate ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    return 1
}

master=$(pick_first "$script_dir/icon.svg" "$script_dir/icon.png" || true)
fg=$(pick_first "$script_dir/foreground.svg" "$script_dir/foreground.png" || true)
bg=$(pick_first "$script_dir/background.svg" "$script_dir/background.png" || true)
mono=$(pick_first "$script_dir/themed_app_icon.xml" || true)
notif=$(pick_first "$script_dir/ic_chrome.xml" || true)

applied=0

declare -A app_sizes=(
    [mdpi]=48
    [hdpi]=72
    [xhdpi]=96
    [xxhdpi]=144
    [xxxhdpi]=192
)
declare -A layered_sizes=(
    [mdpi]=108
    [hdpi]=162
    [xhdpi]=216
    [xxhdpi]=324
    [xxxhdpi]=432
)

if [[ -n $master || -n $fg || -n $bg ]]; then
    for density in mdpi hdpi xhdpi xxhdpi xxxhdpi; do
        dir="$res_base/mipmap-$density"
        mkdir -p -- "$dir"
        if [[ -n $master ]]; then
            render_source "$master" "${app_sizes[$density]}" "$dir/app_icon.png"
        fi
        fg_src=${fg:-$master}
        if [[ -n $fg_src ]]; then
            render_source "$fg_src" "${layered_sizes[$density]}" "$dir/layered_app_icon.png"
        fi
        bg_src=${bg:-$master}
        if [[ -n $bg_src ]]; then
            render_source "$bg_src" "${layered_sizes[$density]}" "$dir/layered_app_icon_background.png"
        fi
    done
    applied=1
    printf 'Generated YeongduBrowser mipmap icons into %s\n' "$res_base"
fi

if [[ -n $mono ]]; then
    install -D -m 644 -- "$mono" "$res_base/drawable/themed_app_icon.xml"
    applied=1
    printf 'Installed YeongduBrowser monochrome icon: %s\n' "$res_base/drawable/themed_app_icon.xml"
fi

if [[ -n $notif ]]; then
    notif_target=$(pick_first \
        "$src/components/browser_ui/styles/android/java/res/drawable/ic_chrome.xml" \
        "$src/chrome/android/java/res/drawable/ic_chrome.xml" || true)
    if [[ -n $notif_target ]]; then
        install -m 644 -- "$notif" "$notif_target"
        applied=1
        printf 'Installed YeongduBrowser notification icon: %s\n' "$notif_target"
    else
        printf 'Warning: Notification icon target ic_chrome.xml not found; skipped.\n' >&2
    fi
fi

if (( applied == 0 )); then
    printf 'No custom icons in %s; keeping Titanium baseline icons (upstream generator: %s).\n' \
        "$script_dir" "$upstream_icon_sh"
fi
