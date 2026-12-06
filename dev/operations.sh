# shellcheck shell=bash
# Build records and device operations used under the development workspace lock.

build_jobs() {
    local cpus memory jobs
    cpus=$(nproc)
    memory=$(awk '/^MemAvailable:/ { print int($2 / 1048576) }' /proc/meminfo)
    jobs=${TITANIUM_JOBS:-}
    if [[ -z $jobs ]]; then
        # Leave 2 GiB available for the OS and reserve roughly 1.5 GiB per job.
        jobs=$(( (memory - 2) * 2 / 3 ))
        (( jobs >= 1 )) || jobs=1
        (( jobs <= cpus )) || jobs=$cpus
    fi
    [[ $jobs =~ ^[1-9][0-9]*$ ]] || fail 'TITANIUM_JOBS must be a positive integer.'
    printf 'Host: %s logical CPUs, %s GiB available RAM, %s build jobs\n' "$cpus" "$memory" "$jobs" >&2
    if (( memory < 4 || jobs > (memory - 2) * 2 / 3 )); then
        printf 'Available RAM is low for this job count. Reduce TITANIUM_JOBS if needed.\n' >&2
    fi
    printf '%s\n' "$jobs"
}

build_record() {
    # Use "-" for missing fields so Bash read preserves the column positions.
    local end=$1 code=$2 apk=$3 digest=$4 duration=-
    if [[ $end != - ]]; then duration=$((end - started)); fi
    printf 'started_epoch=%s\nended_epoch=%s\nduration_seconds=%s\nexit=%s\napk=%s\nsha256=%s\n' \
        "$started" "$end" "$duration" "$code" "$apk" "$digest" > "$log.result.tmp"
    mv -f -- "$log.result.tmp" "$log.result"
    record latest-build "$(printf '%s\t%s\t%s\t%s\t%s\t%s' "$started" "$end" "$code" "$log" "$apk" "$digest")"
}

load_build() {
    [[ -s $state/latest-build ]] || return 1
    IFS=$'\t' read -r started ended build_code build_log build_path build_digest < "$state/latest-build"
}

apk_sha() {
    sha256sum -- "$1" | cut -d' ' -f1
}

require_current_build() {
    load_build || fail 'Run ./dev.sh build to register a successful build.'
    [[ $build_code == 0 && $build_path == "$built_apk" && -f $built_apk ]] ||
        fail 'The latest build for this workspace did not produce the selected APK.'
    [[ $(apk_sha "$built_apk") == "$build_digest" ]] || fail 'The built APK changed. Run build again.'
}

require_current_signature() {
    local sign_log sign_digest
    require_current_build
    [[ -s $artifacts/signed-build && -f $signed ]] || fail 'Run ./dev.sh sign for this build.'
    IFS=$'\t' read -r sign_log sign_digest < "$artifacts/signed-build"
    [[ $sign_log == "$build_log" && $(apk_sha "$signed") == "$sign_digest" ]] ||
        fail 'The signed APK does not match the latest successful build. Run sign again.'
}

install_apk() {
    require_current_signature
    android_tools
    verify_apk_contents "$signed"
    "$apksigner" verify --print-certs "$signed"
    local adb=${TITANIUM_ADB:-adb} serial=${TITANIUM_DEVICE:-${ANDROID_SERIAL:-}} devices path=$signed
    local -a connected=()
    if [[ -z ${TITANIUM_ADB:-} ]] && ! command -v adb >/dev/null; then
        if command -v adb.exe >/dev/null; then
            adb=adb.exe
        else
            adb="$src/third_party/android_sdk/public/platform-tools/adb"
        fi
    fi
    need_tools "$adb"
    if [[ -z $serial ]]; then
        devices=$("$adb" devices) || return
        mapfile -t connected < <(awk 'NR > 1 && $2 == "device" { print $1 }' <<< "$devices")
        (( ${#connected[@]} == 1 )) || fail 'Connect one authorized device or pass --device SERIAL.'
        serial=${connected[0]}
    fi
    [[ $("$adb" -s "$serial" get-state | tr -d '\r') == device ]] ||
        fail "ADB device $serial is unavailable or unauthorized."
    if [[ ${adb,,} == *.exe ]] && command -v wslpath >/dev/null; then
        path=$(wslpath -w "$signed")
    fi
    "$adb" -s "$serial" install -r "$path"
}

show_status() {
    local stage end_text duration lock_state=idle
    printf 'Project: %s (package=%s, revision=r%s, versionName=%s)\n' \
        "$project_name" "$package_id" "$revision" "$expected_version_name"
    printf 'Titanium pin: %s\nTitanium checkout: %s\nChromium pin: %s (%s)\nVanadium pin: %s (%s)\n' \
        "$TITANIUM_COMMIT" "$(head_at "$root")" "$CHROMIUM_VERSION" "$CHROMIUM_COMMIT" "$VANADIUM_TAG" "$VANADIUM_COMMIT"
    if [[ -e $src/.git ]]; then printf 'Chromium checkout: %s\n' "$(head_at "$src")"; fi
    if [[ -e $root/vanadium/.git ]]; then printf 'Vanadium checkout: %s\n' "$(head_at "$root/vanadium")"; fi
    for stage in vanadium synced subprojects hooks titanium personal pending; do
        if [[ -f $state/$stage ]]; then printf '%s: %s\n' "$stage" "$(cat "$state/$stage")"; fi
    done
    if [[ -f $work/build.lock ]] && ! flock -sn "$work/build.lock" true; then lock_state=active; fi
    printf 'Workspace: %s (%s)\n' "$work" "$lock_state"
    if ! load_build; then printf 'No managed build record yet.\n'; return; fi
    printf 'Started: %s\nLog: %s\n' "$(date -d "@$started" '+%F %T %Z')" "$build_log"
    if [[ $build_code == running ]]; then
        if [[ $lock_state == active ]]; then
            printf 'Latest build is running.\n'
            tail -n 200 "$build_log" | grep -aE '^\[[0-9]+/[0-9]+\]' | tail -n 1 || true
        else
            printf 'Latest build was interrupted before an exit code was recorded.\n'
        fi
        return
    fi
    end_text=$(date -d "@$ended" '+%F %T %Z')
    duration=$((ended - started))
    printf 'Ended: %s (%ss)\nExit: %s\nAPK: %s\n' "$end_text" "$duration" "$build_code" "$build_path"
}

show_errors() {
    load_build || fail 'No managed build log yet.'
    python3 "$root/dev/errors.py" "$build_log" "$build_code"
}

check_update() (
    local remote candidate=$work revision
    if [[ $option != --local ]]; then
        remote=$(git ls-remote --exit-code https://github.com/jqssun/android-titanium-browser.git refs/heads/main)
        remote=${remote%%$'\t'*}
        printf 'Upstream main: %s\n' "$remote"
    fi
    if [[ $option == --against ]]; then candidate=$(realpath -e -- "$option_value"); fi
    [[ -s $candidate/state/titanium ]] || fail 'Prepare a Titanium baseline with ./dev.sh sync and ./dev.sh patch first.'
    read -r revision _ < "$candidate/state/titanium"
    if [[ $option == --local && $option_value == --applied ]]; then
        local applied_digest applied_head
        [[ -f $candidate/state/recipe && -f $candidate/state/personal ]] ||
            fail 'Prepare the candidate workspace and apply its patches first.'
        [[ $(cat "$candidate/state/recipe") == "$(recipe_digest)" ]] ||
            fail 'Prepared Titanium recipe differs from the candidate checkout.'
        read -r applied_digest applied_head < "$candidate/state/personal"
        [[ $applied_digest == "$(personal_digest)" && $applied_head == "$(head_at "$candidate/src")" ]] ||
            fail 'Prepared personal source differs from the candidate checkout. Run ./dev.sh patch.'
    fi
    local scratch object_dir patch
    local -a patches=("$root"/patches/yeongdu/*.patch)
    scratch=$(mktemp -d)
    trap 'rm -rf -- "$scratch"' EXIT
    cd "$candidate/src" || exit
    check_repository "$PWD"
    object_dir=$(git rev-parse --path-format=absolute --git-path objects)
    mkdir "$scratch/objects"
    export GIT_INDEX_FILE="$scratch/index" GIT_OBJECT_DIRECTORY="$scratch/objects"
    export GIT_ALTERNATE_OBJECT_DIRECTORIES="$object_dir"
    git read-tree "$revision"
    for patch in "${patches[@]}"; do
        git mailinfo "$scratch/message" "$scratch/patch" < "$patch" >/dev/null
        printf 'Checking %s\n' "$(basename -- "$patch")"
        git apply --cached --whitespace=nowarn "$scratch/patch" ||
            fail "Conflict in $patch on $revision."
    done
    printf 'Patch check passed on Titanium baseline %s (%s patches).\n' "$revision" "${#patches[@]}"
    [[ $option != --local ]] || return 0
    if [[ $option == --against ]]; then
        [[ -f $candidate/state/titanium-origin && $(cat "$candidate/state/titanium-origin") == "$remote" ]] ||
            fail 'The candidate workspace is not recorded as the current upstream main revision.'
    elif [[ $remote != "$TITANIUM_COMMIT" ]]; then
        fail 'Upstream changed. Review the new pins in a separate checkout and use update --against WORKSPACE.'
    fi
)
