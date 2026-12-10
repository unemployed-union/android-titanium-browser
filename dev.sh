#!/usr/bin/env bash
set +x
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
case "${1:-help}" in
    help|-h|--help)
        cat <<'EOF'
Usage: ./dev.sh COMMAND [OPTION]
  setup    Install host packages and initialize Vanadium if needed.
  sync     Fetch pinned Chromium and synchronize dependencies and hooks.
  patch    Apply the Titanium and personal source layers after sync.
  build      Incrementally build and verify the ARM64 APK.
  rebuild    Explicitly clean the development output and rebuild the ARM64 APK.
  check-key  Inspect a PKCS12/JKS keystore alias and SHA-256 fingerprint.
  sign       Re-sign the latest successful build with your personal key.
  install    Verify and update-install the signed APK [--device SERIAL].
  run        Build, sign and install in sequence [--device SERIAL].
  status     Show source, patch and latest build state.
  errors     Show bounded diagnostics from the latest build log.
  update     Check official Titanium updates [--check | --preview | --apply | --verify | --rollback].
             Use update --help for options, or update --local for the existing patch check.
  test-privacy   Serve the local storage test [--device SERIAL | --no-adb].
  test-download  Serve/run the download regression test [--device SERIAL | --auto].
  help           Show this help.

TITANIUM_JOBS sets the job count. TITANIUM_DEVICE selects the ADB serial.
TITANIUM_ADB selects adb or adb.exe. The default workspace is .titanium-dev.
Personal defaults (package ID, revision) live in dev/yeongdu.env.
See docs/BUILD.md for keystore, package ID, icon, and upstream review instructions.
EOF
        ;;
    test-privacy)
        shift
        exec python3 "$root/dev/privacy.py" "$@"
        ;;
    test-download)
        shift
        exec python3 "$root/dev/download_test.py" "$@"
        ;;
    update)
        case "${2:-}" in
            --local|--against) exec bash "$root/dev/build.sh" "$@" ;;
        esac
        shift
        unset TITANIUM_KEYSTORE TITANIUM_KEY_ALIAS TITANIUM_STORE_PASSWORD TITANIUM_KEY_PASSWORD
        unset TITANIUM_STORE_PASS_FILE TITANIUM_KEY_PASS_FILE LOCAL_TEST_JKS STORE_TEST_JKS
        exec python3 "$root/dev/update.py" "$@"
        ;;
    *)
        exec bash "$root/dev/build.sh" "$@"
        ;;
esac
