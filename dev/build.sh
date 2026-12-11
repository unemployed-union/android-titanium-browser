#!/usr/bin/env bash
set +x
set -Eeuo pipefail
shopt -s nullglob
umask 077
export LC_ALL=C

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
source "$root/dev/versions.env"
if [[ -f $root/dev/yeongdu.env ]]; then
    source "$root/dev/yeongdu.env"
fi
source "$root/dev/sources.sh"
source "$root/dev/operations.sh"
TITANIUM_COMMIT=$(sed -n 's/^# Titanium \([0-9a-f]\{40\}\)$/\1/p' "$root/dev/versions.env")

usage() {
    cat <<'EOF'
Usage: ./dev.sh help
Backend-only commands include fetch, host-deps, prepare, toolchain, clean and verify.
  fetch      Check out the pinned Chromium source and apply Vanadium's main stack.
  host-deps  Install Arch Linux or Ubuntu host packages.
  prepare    Download dependencies, run hooks and apply the source layers.
  toolchain  Check the pinned host tools and ARM64 Android sysroot after prepare.
  build      Prepare sources and incrementally build the ARM64 APK (default).
  clean      Explicitly clean the development GN output.
  sign       Sign the last build using TITANIUM_KEYSTORE and TITANIUM_KEY_ALIAS.
  verify     Check the signed APK's certificate, package ID and native ABI.

TITANIUM_WORKSPACE defaults to .titanium-dev in this repository.
TITANIUM_PACKAGE_ID defaults to the package in args.gn.
TITANIUM_JOBS defaults to a CPU and available RAM based limit. TITANIUM_SYNC_JOBS defaults to 8.
Set TITANIUM_MIN_GIB to override the disk floor.
EOF
}

fail() {
    printf 'Error: %s\n' "$*" >&2
    exit 1
}

need_tools() {
    local tool
    for tool in "$@"; do
        command -v "$tool" >/dev/null || fail "Missing $tool. See docs/BUILD.md."
    done
}

install_host_deps() {
    bash "$root/dev/host-deps.sh"
    local ID
    # shellcheck source=/dev/null
    source /etc/os-release
    if [[ $ID == ubuntu ]]; then
        fetch_source
        "$src/build/install-build-deps.sh" --no-prompt
    fi
}

build_apk() {
    local jobs
    jobs=$(build_jobs)
    mkdir -p -- "$src/$output" "$artifacts"
    # Preserve the release args with the ARM64 target, selected package, and personal revision.
    sed -E 's/^target_cpu = "arm"$/target_cpu = "arm64"/' "$root/args.gn" |
        sed -E "s/^chrome_public_manifest_package = \".*\"$/chrome_public_manifest_package = \"$package_id\"/" \
        > "$src/$output/args.gn.tmp"
    if (( revision > 0 )); then
        printf '\next_version_enabled = true\next_version_increment = "%s"\n' "$revision" \
            >> "$src/$output/args.gn.tmp"
    fi
    grep -Fxq 'target_cpu = "arm64"' "$src/$output/args.gn.tmp"
    grep -Fxq "chrome_public_manifest_package = \"$package_id\"" "$src/$output/args.gn.tmp"
    if ! cmp -s "$src/$output/args.gn.tmp" "$src/$output/args.gn"; then
        touch "$src/$output/.titanium-gn-needed"
        mv -f -- "$src/$output/args.gn.tmp" "$src/$output/args.gn"
    else
        rm -- "$src/$output/args.gn.tmp"
    fi
    (
        cd "$src"
        if [[ ! -s $output/build.ninja || -f $output/.titanium-gn-needed ]]; then
            gn gen "$output"
            rm -f -- "$output/.titanium-gn-needed"
        fi
        autoninja -C "$output" -j "$jobs" chrome_public_apk
    )
    local -a apks=("$src/$output"/apks/Chrome*.apk)
    [[ ${#apks[@]} == 1 ]] || fail 'Expected exactly one Chrome APK in the development output.'
    android_tools
    verify_apk_contents "${apks[0]}"
    "$apksigner" verify --verbose --print-certs "${apks[0]}"
    cp -- "${apks[0]}" "$built_apk.tmp"
    mv -f -- "$built_apk.tmp" "$built_apk"
    sha256sum "$built_apk"
}

android_tools() {
    local tools_version
    tools_version=$(sed -n 's/^  public_android_sdk_build_tools_version = "\([^"]*\)"$/\1/p' \
        "$src/build/config/android/config.gni")
    [[ -n $tools_version ]] || fail 'Could not read the Chromium SDK build-tools version.'
    apksigner="$src/third_party/android_sdk/public/build-tools/$tools_version/apksigner"
    export JAVA_HOME="$src/third_party/jdk/current"
    export PATH="$JAVA_HOME/bin:$PATH"
    aapt="$(dirname -- "$apksigner")/aapt"
    [[ -x $aapt && -x $apksigner ]] || fail 'Pinned Android SDK build-tools were not found. Run prepare.'
}

verify_toolchain() (
    cd "$src"
    local llvm=third_party/llvm-build/Release+Asserts/bin
    local ndk=third_party/android_toolchain/ndk
    local sysroot="$ndk/toolchains/llvm/prebuilt/linux-x86_64/sysroot"
    printf 'Host: %s, %s\n' "$(uname -m)" "$(getconf GNU_LIBC_VERSION)"
    gn --version
    third_party/siso/cipd/siso version -online=false
    "$llvm/clang" --version
    "$llvm/ld.lld" --version
    android_tools
    "$JAVA_HOME/bin/java" -version
    "$aapt" version
    "$apksigner" version
    grep -m1 "^  'android_ndk_version':" DEPS
    # The pinned Chromium Android configuration defaults to API level 29.
    printf '#include <stdint.h>\nint64_t value;\n' |
        "$llvm/clang" --target=aarch64-linux-android29 --sysroot="$sysroot" -x c -fsyntax-only -
    [[ -d build/linux/debian_bullseye_amd64-sysroot ]] || fail 'Chromium Linux host sysroot was not found.'
    printf 'Pinned tools started and the ARM64 Android sysroot passed a header compile.\n'
)

verify_apk_contents() {
    local apk=$1 badging apk_package apk_version_name apk_version_code apk_label apk_label_ko
    badging=$("$aapt" dump badging "$apk")
    apk_package=$(sed -n "s|^package: name='\([^']*\)'.*|\1|p" <<< "$badging")
    apk_version_code=$(sed -n "s|^package:.* versionCode='\([^']*\)'.*|\1|p" <<< "$badging")
    apk_version_name=$(sed -n "s|^package:.* versionName='\([^']*\)'.*|\1|p" <<< "$badging")
    apk_label=$(sed -n "s|^application-label:'\([^']*\)'.*|\1|p" <<< "$badging")
    apk_label_ko=$(sed -n "s|^application-label-ko:'\([^']*\)'.*|\1|p" <<< "$badging")
    [[ $apk_package == "$package_id" ]] || fail "Unexpected APK package ID: $apk_package"
    [[ $apk_version_name == "$expected_version_name" ]] ||
        fail "Unexpected APK versionName: $apk_version_name (expected $expected_version_name)"
    [[ $apk_version_code =~ ^[0-9]+$ ]] || fail "Unexpected APK versionCode: $apk_version_code"
    python3 - "$apk" "$EXTENSION_SHA256" <<'PY'
import hashlib
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as apk:
    entries = apk.namelist()
    required = {"assets/extensions/bundled.json", "assets/extensions/titanium.crx"}
    if not required.issubset(entries):
        sys.exit("Titanium extension assets are missing from the APK")
    crx_digest = hashlib.sha256(apk.read("assets/extensions/titanium.crx")).hexdigest()
    if crx_digest != sys.argv[2]:
        sys.exit("Titanium CRX in the APK does not match the pinned release")
abis = {path.split("/")[1] for path in entries if path.startswith("lib/") and path.endswith(".so")}
if abis != {"arm64-v8a"}:
    sys.exit(f"Expected ARM64-only native libraries, got {sorted(abis)}")
print("APK contains ARM64 native libraries and Titanium extension assets.")
PY
    printf 'APK package: %s (versionName=%s, versionCode=%s)\n' \
        "$apk_package" "$apk_version_name" "$apk_version_code"
    if [[ -n $apk_label || -n $apk_label_ko ]]; then
        printf 'APK labels: default=%s, ko=%s\n' "${apk_label:-<unset>}" "${apk_label_ko:-<unset>}"
    fi
}

validate_keystore_path() {
    local candidate=$1 resolved
    resolved=$(realpath -e -- "$candidate") || fail 'Keystore does not exist.'
    [[ -f $resolved && $resolved != "$root/"* && $resolved != "$work/"* ]] ||
        fail 'Choose a regular keystore file outside the repository and build workspace.'
    printf '%s\n' "$resolved"
}

check_keystore() {
    local keystore keytool_bin
    [[ -n ${TITANIUM_KEYSTORE:-} ]] || fail 'Set TITANIUM_KEYSTORE to your PKCS12 or JKS keystore path.'
    keystore=$(validate_keystore_path "$TITANIUM_KEYSTORE")
    if [[ ${keystore,,} == *.bks ]]; then
        fail 'BKS keystores are not directly supported by apksigner. Preserve the original file and export a PKCS12 (.p12) copy from Morphe.'
    fi
    android_tools
    keytool_bin="$JAVA_HOME/bin/keytool"
    [[ -x $keytool_bin ]] || fail 'Pinned JDK keytool was not found.'
    local -a args=(-list -v -keystore "$keystore")
    if [[ -n ${TITANIUM_KEYSTORE_TYPE:-} ]]; then
        args+=(-storetype "$TITANIUM_KEYSTORE_TYPE")
    fi
    if [[ -n ${TITANIUM_KEY_ALIAS:-} ]]; then
        args+=(-alias "$TITANIUM_KEY_ALIAS")
    fi
    local pass_fd=""
    if [[ -n ${TITANIUM_STORE_PASS_FILE:-} ]]; then
        local pass_file
        pass_file=$(realpath -e -- "$TITANIUM_STORE_PASS_FILE") || fail 'TITANIUM_STORE_PASS_FILE does not exist.'
        [[ -f $pass_file && $pass_file != "$root/"* && $pass_file != "$work/"* ]] ||
            fail 'Keep password files outside the repository and build workspace.'
        args+=(-storepass:file "$pass_file")
    elif [[ -v TITANIUM_STORE_PASSWORD ]]; then
        args+=(-storepass:env TITANIUM_STORE_PASSWORD)
    fi
    local output_text
    output_text=$("$keytool_bin" "${args[@]}")
    if [[ -n ${TITANIUM_KEY_ALIAS:-} ]]; then
        grep -Fq 'Entry type: PrivateKeyEntry' <<< "$output_text" ||
            fail "Alias '$TITANIUM_KEY_ALIAS' is not a PrivateKeyEntry."
    fi
    printf 'Keystore: %s\n' "$keystore"
    grep -E '^(Keystore type:|Keystore provider:|Alias name:|Entry type:|Owner:|Valid from:|[[:space:]]*SHA256:)' <<< "$output_text"
}

sign_apk() {
    local keystore signing_dir
    require_current_build
    rm -f -- "$artifacts/signed-build"
    [[ -n ${TITANIUM_KEYSTORE:-} && -n ${TITANIUM_KEY_ALIAS:-} ]] ||
        fail 'Set TITANIUM_KEYSTORE and TITANIUM_KEY_ALIAS.'
    keystore=$(validate_keystore_path "$TITANIUM_KEYSTORE")
    if [[ ${keystore,,} == *.bks ]]; then
        fail 'BKS keystores are not directly supported by apksigner. Preserve the original file and export a PKCS12 (.p12) copy from Morphe.'
    fi
    android_tools
    verify_apk_contents "$built_apk"
    signing_dir=$(mktemp -d "$artifacts/signing.XXXXXX")
    (
        trap 'rm -rf -- "$signing_dir"' EXIT
        local -a extra_args=()
        if [[ -n ${TITANIUM_KEYSTORE_TYPE:-} ]]; then
            extra_args+=(--ks-type "$TITANIUM_KEYSTORE_TYPE")
        fi
        if [[ -n ${TITANIUM_STORE_PASS_FILE:-} ]]; then
            local sp_file
            sp_file=$(realpath -e -- "$TITANIUM_STORE_PASS_FILE") || fail 'TITANIUM_STORE_PASS_FILE does not exist.'
            [[ -f $sp_file && $sp_file != "$root/"* && $sp_file != "$work/"* ]] ||
                fail 'Keep password files outside the repository and build workspace.'
            extra_args+=(--ks-pass "file:$sp_file")
        elif [[ -v TITANIUM_STORE_PASSWORD ]]; then
            extra_args+=(--ks-pass env:TITANIUM_STORE_PASSWORD)
        fi
        if [[ -n ${TITANIUM_KEY_PASS_FILE:-} ]]; then
            local kp_file
            kp_file=$(realpath -e -- "$TITANIUM_KEY_PASS_FILE") || fail 'TITANIUM_KEY_PASS_FILE does not exist.'
            [[ -f $kp_file && $kp_file != "$root/"* && $kp_file != "$work/"* ]] ||
                fail 'Keep password files outside the repository and build workspace.'
            extra_args+=(--key-pass "file:$kp_file")
        elif [[ -v TITANIUM_KEY_PASSWORD ]]; then
            extra_args+=(--key-pass env:TITANIUM_KEY_PASSWORD)
        fi
        "$apksigner" sign --ks "$keystore" --ks-key-alias "$TITANIUM_KEY_ALIAS" \
            "${extra_args[@]}" --out "$signing_dir/signed.apk" "$built_apk"
        "$apksigner" verify --verbose --print-certs "$signing_dir/signed.apk"
        mv -f -- "$signing_dir/signed.apk" "$signed"
    )
    printf '%s\t%s\n' "$build_log" "$(apk_sha "$signed")" > "$artifacts/signed-build.tmp"
    mv -f -- "$artifacts/signed-build.tmp" "$artifacts/signed-build"
    printf 'Verified signed APK: %s\n' "$signed"
}

command_name=${1:-build}
option=${2:-}
option_value=${3:-}
case "$command_name" in
    -h|--help) usage; exit 0 ;;
    install|run)
        if (( $# > 1 )); then
            [[ $# == 3 && $option == --device && -n $option_value ]] || fail 'Use --device SERIAL.'
            TITANIUM_DEVICE=$option_value
        fi
        ;;
    update)
        [[ $# == 1 || ( $# == 2 && $option == --local ) ||
           ( $# == 3 && $option == --local && $option_value == --applied ) ||
           ( $# == 3 && $option == --against && -n $option_value ) ]] ||
            fail 'Use update [--local [--applied] | --against WORKSPACE].'
        ;;
    fetch|host-deps|setup|sync|patch|prepare|toolchain|build|rebuild|clean|check-key|sign|verify|status|errors)
        [[ $# -le 1 ]] || fail 'Unexpected command arguments.'
        ;;
    *) usage >&2; exit 2 ;;
esac

# Only the signer/key checker inherits signing passwords. Prompts stay outside build logs.
if [[ $command_name != sign && $command_name != run && $command_name != check-key ]]; then
    unset TITANIUM_STORE_PASSWORD TITANIUM_KEY_PASSWORD TITANIUM_STORE_PASS_FILE TITANIUM_KEY_PASS_FILE
fi
unset LOCAL_TEST_JKS STORE_TEST_JKS

need_tools git python3 flock realpath
if [[ -n ${TITANIUM_WORKSPACE:-} ]]; then
    work=$(realpath -m -- "$TITANIUM_WORKSPACE")
elif [[ -s $root/.titanium-dev/active-workspace ]]; then
    IFS= read -r active_ws < "$root/.titanium-dev/active-workspace" || true
    active_ws=${active_ws%$'\r'}
    if [[ -n $active_ws ]]; then
        if [[ $active_ws != /* ]]; then active_ws="$root/$active_ws"; fi
        work=$(realpath -m -- "$active_ws")
    else
        work=$(realpath -m -- "$root/.titanium-dev")
    fi
else
    work=$(realpath -m -- "$root/.titanium-dev")
fi
[[ $root != *[[:space:]]* && $work != *[[:space:]]* ]] ||
    fail 'Chromium and Titanium paths must be free of whitespace.'
if [[ $work == "$root" || $root == "$work/"* ]]; then
    fail 'Choose a dedicated workspace.'
fi
if [[ $work == "$root/"* ]]; then
    git -C "$root" check-ignore -q -- "$work/" || fail 'Choose a workspace ignored by Git.'
fi
[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || fail 'Use x86_64 Linux or WSL2.'
src="$work/src"
state="$work/state"
chromium_url=https://chromium.googlesource.com/chromium/src.git
v8="$src/v8"
search_engines="$src/third_party/search_engines_data/resources"
devtools="$src/third_party/devtools-frontend/src"
output=out/TitaniumDevARM64
default_package=${YEONGDU_PACKAGE_ID:-$(sed -n 's/^chrome_public_manifest_package = "\(.*\)"$/\1/p' "$root/args.gn")}
package_id=${TITANIUM_PACKAGE_ID:-$default_package}
[[ $package_id =~ ^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$ ]] ||
    fail 'Invalid Android package ID.'
project_name=${YEONGDU_PROJECT_NAME:-YeongduBrowser}
revision=${YEONGDU_REVISION:-0}
[[ $revision =~ ^(0|[1-9][0-9]*)$ ]] || fail 'YEONGDU_REVISION must be a nonnegative integer.'
artifacts="$work/artifacts/$package_id"
if (( revision > 0 )); then
    built_apk="$artifacts/${project_name}-${CHROMIUM_VERSION}-r${revision}-arm64.apk"
    signed="$artifacts/${project_name}-${CHROMIUM_VERSION}-r${revision}-arm64-signed.apk"
    expected_version_name="${CHROMIUM_VERSION}.${revision}"
else
    built_apk="$artifacts/${project_name}-${CHROMIUM_VERSION}-arm64.apk"
    signed="$artifacts/${project_name}-${CHROMIUM_VERSION}-arm64-signed.apk"
    expected_version_name="${CHROMIUM_VERSION}"
fi
case "$command_name" in
    status) show_status; exit ;;
    errors) show_errors; exit ;;
    update) check_update; exit ;;
    check-key) check_keystore; exit ;;
esac
mkdir -p -- "$state" "$work/logs"
exec 9>>"$work/build.lock"
flock -n 9 || fail "Another operation is running in $work."
case "$command_name" in
    sign) sign_apk; exit ;;
    install) install_apk; exit ;;
esac

log=$(mktemp "$work/logs/$command_name-$(date +%Y%m%d-%H%M%S)-XXXXXX")
printf 'Log: %s\n' "$log"
verify_candidate_target() {
    local plan_file
    plan_file=$(dirname -- "$work")/plan.json
    [[ -f $plan_file ]] || return 0
    local expected_checkout
    expected_checkout=$(realpath -m -- "$(dirname -- "$work")/checkout")
    if [[ $root != "$expected_checkout" ]]; then
        if ! git -C "$root" merge-base --is-ancestor "$TITANIUM_COMMIT" HEAD 2>/dev/null; then
            fail "Workspace $work belongs to candidate checkout $expected_checkout, not $root. Run cd \"$expected_checkout\" first."
        fi
    fi
    python3 - "$plan_file" "$TITANIUM_COMMIT" "$CHROMIUM_VERSION" "$CHROMIUM_COMMIT" \
        "$VANADIUM_TAG" "$VANADIUM_COMMIT" "$DEPOT_TOOLS_COMMIT" <<'PY' || exit 1
import json, sys
plan = json.loads(open(sys.argv[1], encoding="utf-8").read())
cand = plan.get("candidate", {})
pairs = [
    ("TITANIUM_COMMIT", sys.argv[2]),
    ("CHROMIUM_VERSION", sys.argv[3]),
    ("CHROMIUM_COMMIT", sys.argv[4]),
    ("VANADIUM_TAG", sys.argv[5]),
    ("VANADIUM_COMMIT", sys.argv[6]),
    ("DEPOT_TOOLS_COMMIT", sys.argv[7]),
]
mismatches = [
    f"{k}: dev/versions.env={actual!r} != plan.json={cand.get(k)!r}"
    for k, actual in pairs
    if cand.get(k) != actual
]
if mismatches:
    print("Error: Candidate version pin mismatch:", file=sys.stderr)
    for m in mismatches:
        print(f"  {m}", file=sys.stderr)
    sys.exit(1)
print(
    f"Verified candidate target: Chromium {cand['CHROMIUM_VERSION']} "
    f"({cand['CHROMIUM_COMMIT'][:12]}), Vanadium {cand['VANADIUM_TAG']}, "
    f"depot_tools {cand['DEPOT_TOOLS_COMMIT'][:12]}"
)
PY
}

run() {
    printf 'Titanium ARM64 development build (%s) at %s\n' "$command_name" "$work"
    case "$command_name" in
        toolchain)
            prepare_depot_tools
            verify_toolchain
            return
            ;;
        verify)
            require_current_signature
            android_tools
            verify_apk_contents "$signed"
            "$apksigner" verify --verbose --print-certs "$signed"
            return
            ;;
        clean)
            if [[ -f $src/$output/build.ninja ]]; then
                prepare_depot_tools
                touch "$src/$output/.titanium-gn-needed"
                (cd "$src"; gn clean "$output")
                touch "$src/$output/.titanium-gn-needed"
            fi
            return
            ;;
    esac

    local min_gib=${TITANIUM_MIN_GIB:-100}
    if [[ -f $state/titanium && -z ${TITANIUM_MIN_GIB:-} ]]; then min_gib=20; fi
    [[ $min_gib =~ ^(0|[1-9][0-9]*)$ ]] || fail 'TITANIUM_MIN_GIB must be a nonnegative integer.'
    check_space "$min_gib"
    if [[ $command_name == setup || $command_name == host-deps ]]; then
        install_host_deps
        if [[ $command_name == setup ]]; then
            if [[ ! -e $root/vanadium/.git ]]; then
                git -C "$root" submodule update --init vanadium
            fi
            check_head "$root/vanadium" "$VANADIUM_COMMIT"
            if ! git -C "$root/vanadium" show-ref --verify --quiet "refs/tags/$VANADIUM_TAG"; then
                git -C "$root/vanadium" fetch --depth=1 origin tag "$VANADIUM_TAG"
            fi
        fi
        return
    fi

    verify_candidate_target
    if [[ ! -e $root/vanadium/.git ]]; then
        fail 'Initialize the pinned Vanadium submodule with git submodule update --init vanadium.'
    fi
    check_head "$root/vanadium" "$VANADIUM_COMMIT"
    [[ $(git -C "$root/vanadium" rev-parse "refs/tags/$VANADIUM_TAG^{commit}") == "$VANADIUM_COMMIT" ]] ||
        fail "Fetch the pinned Vanadium tag $VANADIUM_TAG."
    local recipe
    recipe=$(recipe_digest)
    if [[ -f $state/recipe ]]; then
        [[ $(cat "$state/recipe") == "$recipe" ]] ||
            fail 'Upstream build inputs changed. Use a separate workspace for this revision.'
    fi
    case "$command_name" in
        fetch|sync|prepare)
            check_pending
            fetch_source
            [[ -f $state/recipe ]] || record recipe "$recipe"
            case "$command_name" in
                fetch) apply_vanadium ;;
                sync) sync_sources ;;
                prepare) prepare_sources ;;
            esac
            ;;
        *)
            [[ -f $state/recipe && -f $state/hooks && -s $work/inputs/titanium.crx &&
                -s $work/inputs/filter_lists_easylist.txt &&
                -s $work/inputs/filter_lists_easylist.txt.sha256 ]] || fail 'Run ./dev.sh sync first.'
            prepare_depot_tools
            prepare_patches
            if [[ $command_name == rebuild && -f $src/$output/build.ninja ]]; then
                touch "$src/$output/.titanium-gn-needed"
                (cd "$src"; gn clean "$output")
                touch "$src/$output/.titanium-gn-needed"
            fi
            if [[ $command_name != patch ]]; then build_apk; fi
            ;;
    esac
}

tracked_build=false
case "$command_name" in
    build|rebuild|run)
        tracked_build=true
        started=$(date +%s)
        build_record - running - -
        trap 'build_record "$(date +%s)" 130 - -; exit 130' INT
        trap 'build_record "$(date +%s)" 143 - -; exit 143' TERM
        ;;
esac

# The parent owns the lock and the build record. Signing runs outside tee.
set +e
(
    set -e
    unset TITANIUM_STORE_PASSWORD TITANIUM_KEY_PASSWORD TITANIUM_STORE_PASS_FILE TITANIUM_KEY_PASS_FILE
    trap 'printf "Stopped at line %s (exit %s)\n" "$LINENO" "$?" >&2' ERR
    run
) 2>&1 | tee -- "$log"
codes=("${PIPESTATUS[@]}")
set -e
result=${codes[0]}
if (( result == 0 )); then result=${codes[1]}; fi
if $tracked_build; then
    ended=$(date +%s)
    trap - INT TERM
    if (( result == 0 )); then
        digest=$(apk_sha "$built_apk") || result=$?
    fi
    if (( result == 0 )); then
        build_record "$ended" 0 "$built_apk" "$digest"
    else
        build_record "$ended" "$result" - -
    fi
    printf 'Build finished in %ss (exit %s).\n' "$((ended - started))" "$result"
    if [[ -t 2 && ${TITANIUM_NOTIFY:-1} == 1 ]]; then printf '\a' >&2; fi
fi
(( result == 0 )) || exit "$result"
if [[ $command_name == run ]]; then
    sign_apk
    install_apk
fi
