# shellcheck shell=bash
# Source stages for dev/build.sh.

# These commits describe local build inputs and stay inside the Chromium workspace.
source_git() {
    local directory=$1
    shift
    git -c user.name='Titanium Development' -c user.email=build@titanium.invalid \
        -c commit.gpgsign=false -C "$directory" "$@"
}

head_at() {
    git -C "$1" rev-parse --verify HEAD
}

record() {
    printf '%s\n' "$2" > "$state/$1.tmp"
    mv -f -- "$state/$1.tmp" "$state/$1"
}

check_head() {
    local dirty
    [[ $(head_at "$1") == "$2" ]] || fail "The checkout at $1 must be at $2."
    if ! git -C "$1" diff --cached --quiet --ignore-submodules=none; then
        git -C "$1" diff --cached --name-status --ignore-submodules=none | head -n 20 >&2
        fail "Staged edits in $1. Save your changes before continuing."
    fi
    dirty=$(git -C "$1" status --porcelain --untracked-files=no --ignore-submodules=all)
    if [[ -n $dirty ]]; then
        printf '%s\n' "$dirty" | head -n 20 >&2
        fail "Tracked edits in $1. Save your changes before continuing."
    fi
}

check_repository() {
    [[ $(git -C "$1" rev-parse --show-toplevel) == "$1" ]] ||
        fail "Expected a separate Git repository at $1."
}

check_pending() {
    [[ ! -f $state/pending ]] ||
        fail "An interrupted source stage needs recovery. See docs/BUILD.md and $state/pending."
}

abort_am_if_started() {
    local directory=$1
    local session
    session=$(git -C "$directory" rev-parse --path-format=absolute --git-path rebase-apply)
    if [[ -d $session ]]; then
        source_git "$directory" am --abort
    fi
}

check_space() {
    local minimum=$1 available
    available=$(df -Pk -- "$work" | awk 'NR == 2 { print $4 }')
    [[ $available =~ ^[0-9]+$ ]] || fail "Cannot read free space at $work."
    printf 'Disk space at %s: %s GiB free (minimum %s GiB)\n' "$work" "$((available / 1048576))" "$minimum"
    (( available >= minimum * 1048576 )) || fail 'Free disk space is below the configured minimum.'
}

fetch_source() {
    local version
    if [[ ! -e $src/.git ]]; then
        mkdir -p -- "$src"
        [[ -z $(find "$src" -mindepth 1 -maxdepth 1 -print -quit) ]] ||
            fail "$src is not empty. Choose an empty workspace or an exact Chromium checkout."
        git init "$src"
    fi
    check_repository "$src"
    if [[ -f $work/chromium-seed ]] && ! git -C "$src" show-ref --verify --quiet refs/seed/stable &&
        ! git -C "$src" cat-file -e "$CHROMIUM_COMMIT^{commit}" 2>/dev/null; then
        local seed_directory seed_commit
        IFS=$'\t' read -r seed_directory seed_commit < "$work/chromium-seed"
        if [[ $seed_commit =~ ^[a-f0-9]{40}$ && -d $seed_directory ]] &&
            git -C "$seed_directory" cat-file -e "$seed_commit^{commit}" 2>/dev/null; then
            git -C "$src" -c protocol.file.allow=always fetch --no-tags --depth=1 \
                "$seed_directory" "$seed_commit:refs/seed/stable"
        fi
    fi
    if ! git -C "$src" cat-file -e "$CHROMIUM_COMMIT^{commit}" 2>/dev/null; then
        git -C "$src" -c http.version=HTTP/1.1 fetch --no-tags --depth=1 "$chromium_url" \
            "refs/tags/$CHROMIUM_VERSION:refs/tags/$CHROMIUM_VERSION"
    fi
    if git -C "$src" show-ref --verify --quiet "refs/tags/$CHROMIUM_VERSION"; then
        [[ $(git -C "$src" rev-parse "refs/tags/$CHROMIUM_VERSION^{commit}") == "$CHROMIUM_COMMIT" ]] ||
            fail 'The local Chromium tag differs from dev/versions.env.'
    fi
    if ! head_at "$src" >/dev/null 2>&1; then
        git -C "$src" switch --detach "$CHROMIUM_COMMIT"
    elif ! git -C "$src" merge-base --is-ancestor "$CHROMIUM_COMMIT" HEAD 2>/dev/null &&
        [[ ! -f $state/vanadium && ! -f $state/titanium && ! -f $state/personal ]]; then
        git -C "$src" diff --cached --quiet --ignore-submodules=none ||
            fail "Staged edits in $src. Save your changes before switching Chromium commits."
        [[ -z $(git -C "$src" status --porcelain --untracked-files=no --ignore-submodules=all) ]] ||
            fail "Tracked edits in $src. Save your changes before switching Chromium commits."
        git -C "$src" switch --detach "$CHROMIUM_COMMIT"
    fi
    # Also set origin when adopting a checkout created with an explicit fetch URL.
    if ! git -C "$src" remote get-url origin >/dev/null 2>&1; then
        git -C "$src" remote add origin "$chromium_url"
    fi
    git -C "$src" merge-base --is-ancestor "$CHROMIUM_COMMIT" HEAD ||
        fail 'The local Chromium checkout does not descend from the pinned commit.'
    version=$(git -C "$src" show "$CHROMIUM_COMMIT:chrome/VERSION" | cut -d= -f2 | paste -sd.)
    [[ $version == "$CHROMIUM_VERSION" ]] || fail "chrome/VERSION contains $version."
    printf 'Chromium %s at %s\n' "$version" "$CHROMIUM_COMMIT"
}

prepare_depot_tools() {
    local depot="$work/depot_tools"
    if [[ ! -e $depot/.git ]]; then
        mkdir -p -- "$depot"
        [[ -z $(find "$depot" -mindepth 1 -maxdepth 1 -print -quit) ]] ||
            fail "$depot is not an empty checkout."
        git init "$depot"
    fi
    check_repository "$depot"
    if ! git -C "$depot" cat-file -e "$DEPOT_TOOLS_COMMIT^{commit}" 2>/dev/null; then
        git -C "$depot" -c http.version=HTTP/1.1 fetch --no-tags --depth=1 \
            https://chromium.googlesource.com/chromium/tools/depot_tools.git "$DEPOT_TOOLS_COMMIT"
    fi
    if ! head_at "$depot" >/dev/null 2>&1; then
        git -C "$depot" switch --detach "$DEPOT_TOOLS_COMMIT"
    elif [[ $(head_at "$depot") != "$DEPOT_TOOLS_COMMIT" ]]; then
        git -C "$depot" diff --cached --quiet --ignore-submodules=none ||
            fail "Staged edits in $depot. Save your changes before switching depot_tools."
        [[ -z $(git -C "$depot" status --porcelain --untracked-files=no --ignore-submodules=all) ]] ||
            fail "Tracked edits in $depot. Save your changes before switching depot_tools."
        git -C "$depot" switch --detach "$DEPOT_TOOLS_COMMIT"
    fi
    check_head "$depot" "$DEPOT_TOOLS_COMMIT"
    export PATH="$depot:$PATH" DEPOT_TOOLS_UPDATE=0
    if [[ ! -s $depot/python3_bin_reldir.txt ]]; then
        # gclient can start through vpython without bootstrapping the Python used by gn.
        "$depot/ensure_bootstrap"
        [[ -s $depot/python3_bin_reldir.txt ]] || fail 'depot_tools Python bootstrap did not complete.'
    fi
}

apply_vanadium() {
    local patch_copy count
    [[ ! -f $state/vanadium ]] || return 0
    check_head "$src" "$CHROMIUM_COMMIT"
    patch_copy=$(mktemp -d "$work/vanadium-patches.XXXXXX")
    (
        trap 'rm -rf -- "$patch_copy"' EXIT
        git -C "$root/vanadium" archive "$VANADIUM_COMMIT" patches | tar -x -C "$patch_copy"
        cd "$patch_copy/patches" || exit
        # Same exclusions and substitutions as the Titanium release build.
        rm -f -- *trichrome-{apk-build-targets,browser-apk-targets}.patch \
            *{detailed,supported}-language*.patch *javascript-optimizer-{site-setting,settings-UI}.patch \
            *component-updates.patch \
            *{pdf,PDF,for-content-public,toolbar-button,configs-from-config-app,config-app-parsing,new-tab-card,predictive-back}*.patch
        sed -i -e 's/VANADIUM/TITANIUM/g' -e 's/Vanadium/Titanium/g' \
            -e 's/vanadium/titanium/g' -- ./*.patch
        set -- "$PWD"/*.patch
        count=$#
        record pending "Vanadium: $CHROMIUM_COMMIT"
        if ! source_git "$src" am --whitespace=nowarn --keep-non-patch "$@"; then
            abort_am_if_started "$src"
            rm -- "$state/pending"
            fail 'Vanadium patch stack failed; see the first failing patch above.'
        fi
        [[ $(git -C "$src" rev-list --count "$CHROMIUM_COMMIT..HEAD") == "$count" ]] ||
            fail 'Unexpected Vanadium commit count.'
        printf 'Applied %s Chromium-level Vanadium patches.\n' "$count"
        record vanadium "$(head_at "$src")"
        rm -- "$state/pending"
    )
}

configure_gclient() {
    python3 - "$root/.gclient" "$work/.gclient.tmp" <<'PY'
import pathlib
import pprint
import runpy
import sys

upstream = runpy.run_path(sys.argv[1])
assert [hook["name"] for hook in upstream["hooks"]] == [
    "fetch_filter_lists", "apply_subprojects_patches", "fetch_titanium_extension"
], "Review the release hooks before updating the development build."
config = {name: upstream[name] for name in ("solutions", "target_os")}
pathlib.Path(sys.argv[2]).write_text(
    "".join(f"{key} = {pprint.pformat(value)}\n" for key, value in config.items())
)
PY
    mv -f -- "$work/.gclient.tmp" "$work/.gclient"
}

prepare_inputs() {
    local -a filter_urls
    local inputs="$work/inputs" filter=filter_lists_easylist.txt
    mkdir -p -- "$inputs"
    if [[ ! -s $inputs/titanium.crx ]]; then
        curl --fail --location --retry 3 --connect-timeout 20 "$EXTENSION_URL" \
            --output "$inputs/titanium.crx.tmp"
        (cd "$inputs" || exit; printf '%s  titanium.crx.tmp\n' "$EXTENSION_SHA256" | sha256sum -c -)
        mv -f -- "$inputs/titanium.crx.tmp" "$inputs/titanium.crx"
    fi
    (cd "$inputs" || exit; printf '%s  titanium.crx\n' "$EXTENSION_SHA256" | sha256sum -c -)
    if [[ ! -f $inputs/$filter.sha256 ]]; then
        if [[ ! -s $inputs/$filter ]]; then
            mapfile -t filter_urls < <(python3 -c \
                'import runpy,sys; a=runpy.run_path(sys.argv[1])["hooks"][0]["action"]; print(*a[a.index("--urls")+1:], sep="\n")' \
                "$root/.gclient")
            [[ ${#filter_urls[@]} == 3 ]] || fail 'Could not read the release filter list URLs.'
            python3 "$root/vanadium/tools/filter_lists/filter_list_download.py" \
                --output "$inputs/$filter.tmp" --urls "${filter_urls[@]}"
            mv -f -- "$inputs/$filter.tmp" "$inputs/$filter"
        fi
        (cd "$inputs" || exit; sha256sum "$filter") > "$inputs/$filter.sha256.tmp"
        mv -f -- "$inputs/$filter.sha256.tmp" "$inputs/$filter.sha256"
    fi
    (cd "$inputs" || exit; sha256sum -c "$filter.sha256")
}

prepare_dependencies() {
    if [[ ! -f $state/synced ]]; then
        local index jobs=${TITANIUM_SYNC_JOBS:-8}
        [[ $jobs =~ ^[1-9][0-9]*$ ]] || fail 'TITANIUM_SYNC_JOBS must be a positive integer.'
        check_head "$src" "$(cat "$state/vanadium")"
        printf 'Syncing Chromium DEPS with %s parallel Git jobs.\n' "$jobs"
        configure_gclient
        (
            cd "$work" || exit
            # Limit concurrent clones and use the same transport as the source fetch.
            index=${GIT_CONFIG_COUNT:-0}
            export "GIT_CONFIG_KEY_$index=http.version" "GIT_CONFIG_VALUE_$index=HTTP/1.1"
            export GIT_CONFIG_COUNT=$((index + 1))
            gclient sync --jobs "$jobs" --no-history --nohooks
        )
        record synced "$(head_at "$src")"
    fi
}

run_chromium_hooks() {
    if [[ ! -f $state/hooks ]]; then
        check_head "$src" "$(cat "$state/vanadium")"
        printf 'Running Chromium DEPS hooks.\n'
        (cd "$work" || exit; gclient runhooks)
        record hooks "$(head_at "$src")"
    fi
}

apply_vanadium_subprojects() {
    local v8_base search_base
    local -a search_patches=("$root"/vanadium/subprojects_patches/third_party/search_engines_data/resources/*.patch)
    [[ ! -f $state/subprojects ]] || return 0
    check_repository "$v8"
    check_repository "$search_engines"
    v8_base=$(head_at "$v8")
    search_base=$(head_at "$search_engines")
    [[ $v8_base == "$(git -C "$src" rev-parse HEAD:v8)" &&
        $search_base == "$(git -C "$src" rev-parse HEAD:third_party/search_engines_data/resources)" ]] ||
        fail 'Vanadium subprojects do not match the Chromium DEPS checkout.'
    check_head "$v8" "$v8_base"
    check_head "$search_engines" "$search_base"
    record pending "Vanadium subprojects: $v8_base $search_base"
    env GIT_CONFIG_COUNT=3 \
        GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0='Titanium Development' \
        GIT_CONFIG_KEY_1=user.email GIT_CONFIG_VALUE_1=build@titanium.invalid \
        GIT_CONFIG_KEY_2=commit.gpgsign GIT_CONFIG_VALUE_2=false \
        python3 "$root/vanadium/tools/common/apply_subprojects_patches.py" \
            --base_patch_dir "$root/vanadium/subprojects_patches" --src_dir "$src"
    git -C "$v8" merge-base --is-ancestor "$v8_base" HEAD
    git -C "$search_engines" merge-base --is-ancestor "$search_base" HEAD
    [[ $(head_at "$v8") != "$v8_base" ]] &&
        [[ $(git -C "$search_engines" rev-list --count "$search_base..HEAD") == "${#search_patches[@]}" ]] ||
        fail 'The expected Vanadium subproject commits were not applied.'
    record subprojects "$(head_at "$v8") $(head_at "$search_engines")"
    rm -- "$state/pending"
}

verify_titanium_files() {
    local count
    count=$(grep -Fo 'android:extractNativeLibs="false"' "$src/chrome/android/java/AndroidManifest.xml" | wc -l)
    [[ $count == 1 ]] || fail 'Expected exactly one Titanium manifest change.'
    grep -Fq '//titanium/dist:extension_assets' "$src/chrome/android/BUILD.gn"
    grep -Fq 'StageBundledExtensions(base_path_id_, base_path_, prefs);' \
        "$src/chrome/browser/extensions/external_pref_loader.cc"
    grep -Fq '<meta name="viewport" content="width=device-width">' \
        "$devtools/front_end/entrypoint_template.html"
    cmp "$root/extensions/stage_bundled_extensions.inc" "$src/titanium/dist/stage_bundled_extensions.inc"
    cmp "$work/inputs/titanium.crx" "$src/titanium/dist/titanium.crx"
    cmp "$work/inputs/filter_lists_easylist.txt" "$src/titanium/android_config/filter_lists/filter_lists_easylist.txt"
}

apply_titanium() {
    local assets devtools_base
    [[ ! -f $state/titanium ]] || return 0
    need_tools convert identify rsvg-convert
    check_head "$src" "$(cat "$state/vanadium")"
    check_repository "$devtools"
    devtools_base=$(head_at "$devtools")
    [[ $devtools_base == "$(git -C "$src" rev-parse HEAD:third_party/devtools-frontend/src)" ]] ||
        fail 'DevTools does not match the Chromium DEPS checkout.'
    check_head "$devtools" "$devtools_base"
    [[ ! -e $src/titanium/dist ]] || fail 'Found titanium/dist before the Titanium stage.'
    assets=$(mktemp -d "$work/assets.XXXXXX")
    (
        trap 'rm -rf -- "$assets"' EXIT
        # patch.sh reads assets through SCRIPT_DIR. Stage them outside the release tree.
        ln -s "$root/res" "$assets/res"
        mkdir "$assets/extensions"
        ln -s "$root/extensions/stage_bundled_extensions.inc" "$assets/extensions/"
        python3 "$root/extensions/bundle.py" "$assets/extensions/dist" titanium \
            "$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).as_uri())' "$work/inputs/titanium.crx")"
        record pending "Titanium: $(head_at "$src") $devtools_base"
        install -D "$work/inputs/filter_lists_easylist.txt" \
            "$src/titanium/android_config/filter_lists/filter_lists_easylist.txt"
        (
            # The unchanged release scripts are maintained by upstream.
            # shellcheck source=/dev/null
            source "$root/common.sh"
            cd "$src" || exit
            export VERSION=$CHROMIUM_VERSION SCRIPT_DIR=$assets
            # shellcheck source=/dev/null
            source "$root/patch.sh"
            [[ $PATCHED == 1 ]]
        )
        verify_titanium_files
        git -C "$src" diff --name-only --ignore-submodules=all -z |
            git -C "$src" add --pathspec-from-file=- --pathspec-file-nul
        git -C "$src" add -f -- titanium/dist titanium/android_config/filter_lists/filter_lists_easylist.txt \
            chrome/android/java/res_titanium_base/drawable/themed_app_icon.xml
        source_git "$src" commit -m "Apply Titanium release overlay"
        git -C "$devtools" add -u
        source_git "$devtools" commit -m "Apply Titanium DevTools layout overlay"
        record titanium "$(head_at "$src") $(head_at "$devtools")"
        rm -- "$state/pending"
    )
}

personal_digest() {
    local -a patches=("$root"/patches/yeongdu/*.patch)
    local -a icon_inputs=()
    local icon_file
    for icon_file in icon.svg icon.png foreground.svg foreground.png background.svg background.png themed_app_icon.xml ic_chrome.xml; do
        if [[ -f $root/res/yeongdu/$icon_file ]]; then
            icon_inputs+=("$root/res/yeongdu/$icon_file")
        fi
    done
    {
        for patch in "${patches[@]}"; do sha256sum "$patch"; done
        for icon_file in "${icon_inputs[@]}"; do sha256sum "$icon_file"; done
    } | sha256sum | cut -d' ' -f1
}

apply_personal() {
    local base=$1 digest previous_digest previous_head
    local -a patches=("$root"/patches/yeongdu/*.patch)
    digest=$(personal_digest)
    previous_head=$base
    if [[ -f $state/personal ]]; then
        read -r previous_digest previous_head < "$state/personal"
    fi
    check_head "$src" "$previous_head"
    [[ $digest != "${previous_digest:-}" ]] || return 0
    record pending "Personal: $previous_head"
    git -C "$src" switch --detach "$base"
    if (( ${#patches[@]} )) && ! source_git "$src" am --whitespace=nowarn --keep-non-patch "${patches[@]}"; then
        abort_am_if_started "$src"
        git -C "$src" switch --detach "$previous_head"
        rm -- "$state/pending"
        fail 'Personal patch failed. Check the conflict or regenerate it with git format-patch.'
    fi
    if [[ -x $root/res/yeongdu/generate-icons.sh ]]; then
        if ! bash "$root/res/yeongdu/generate-icons.sh" "$src"; then
            git -C "$src" reset --hard "$base"
            git -C "$src" switch --detach "$previous_head"
            rm -- "$state/pending"
            fail 'Personal icon generation failed.'
        fi
        if [[ -n $(git -C "$src" status --porcelain --untracked-files=no --ignore-submodules=all) ]]; then
            git -C "$src" diff --name-only --ignore-submodules=all -z |
                git -C "$src" add --pathspec-from-file=- --pathspec-file-nul
            source_git "$src" commit -m "Apply YeongduBrowser personal icon resources"
        fi
    fi
    record personal "$digest $(head_at "$src")"
    rm -- "$state/pending"
}

sync_sources() {
    check_pending
    apply_vanadium
    prepare_depot_tools
    prepare_dependencies
    prepare_inputs
    apply_vanadium_subprojects
    run_chromium_hooks
}

prepare_patches() {
    local titanium_head devtools_head v8_head search_head
    check_pending
    [[ -f $state/hooks && -f $state/subprojects && -f $state/synced ]] ||
        fail 'Run ./dev.sh sync before applying patches.'
    prepare_inputs
    apply_titanium
    read -r titanium_head devtools_head < "$state/titanium"
    read -r v8_head search_head < "$state/subprojects"
    check_head "$devtools" "$devtools_head"
    check_head "$v8" "$v8_head"
    check_head "$search_engines" "$search_head"
    git -C "$src" merge-base --is-ancestor "$(cat "$state/vanadium")" "$titanium_head"
    record titanium-origin "$TITANIUM_COMMIT"
    apply_personal "$titanium_head"
    git -C "$src" merge-base --is-ancestor "$titanium_head" HEAD
    printf 'Verified Vanadium %s, Titanium %s and personal stack %s\n' \
        "$(cat "$state/vanadium")" "$titanium_head" "$(head_at "$src")"
}

prepare_sources() {
    sync_sources
    prepare_patches
}

recipe_digest() (
    cd "$root" || exit
    sha256sum .gclient build.sh common.sh patch.sh dev/versions.env \
        extensions/{bundle.py,BUILD.gn,stage_bundled_extensions.inc} res/{icon.sh,icon.svg,drawable/themed_app_icon.xml} |
        sha256sum | cut -d' ' -f1
)
