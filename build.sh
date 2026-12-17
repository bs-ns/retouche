#!/bin/bash
# Builds Retouche.app in this folder.
#
#   ./build.sh               build for this Mac, ad hoc signature (local use)
#   ./build.sh --install     ...and copy it to /Applications
#
# Environment variables (release.sh sets them):
#   UNIVERSAL=1              one binary for Apple silicon and Intel
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)"
#                            sign with that certificate, hardened runtime and secure timestamp
#   VERSION=1.2              overrides CFBundleShortVersionString
#   BUILD_NUMBER=42          overrides CFBundleVersion
#
# Without SIGN_IDENTITY, the app is signed with the local "Retouche Dev" certificate if it
# exists (see make-dev-cert.sh), otherwise ad hoc.
set -euo pipefail
cd "$(dirname "$0")"

INSTALL=0
for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=1 ;;
        -h|--help) sed -n '2,16p' "$0"; exit 0 ;;
        *) echo "Unknown option: $arg (see ./build.sh --help)" >&2; exit 1 ;;
    esac
done

APP="Retouche.app"
ARCH_ARGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
    ARCH_ARGS=(--arch arm64 --arch x86_64)
    echo "==> Building (universal: arm64 + x86_64)"
else
    echo "==> Building (this Mac's architecture)"
fi

# ${ARCH_ARGS[@]+...} keeps macOS's bash 3.2 happy with an empty array under `set -u`.
if ! swift build -c release ${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"}; then
    if [[ "${UNIVERSAL:-0}" == "1" ]]; then
        echo "Universal build failed. To build for this Mac only: UNIVERSAL=0 $0" >&2
    fi
    exit 1
fi
BIN_DIR="$(swift build -c release ${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"} --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Empty .lproj folders tell macOS the app supports English and French,
# so standard menu items (Window, Services…) follow the system language too.
mkdir -p "$APP/Contents/Resources/en.lproj" "$APP/Contents/Resources/fr.lproj"
cp "$BIN_DIR/Retouche" "$APP/Contents/MacOS/Retouche"
cp Resources/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

PLIST="$APP/Contents/Info.plist"
if [[ -n "${VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
fi
if [[ -n "${BUILD_NUMBER:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$PLIST"
fi

echo "==> Signing"
DEV_IDENTITY="${DEV_IDENTITY:-Retouche Dev}"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    # Hardened runtime + secure timestamp: both are required for notarization.
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
elif security find-certificate -c "$DEV_IDENTITY" >/dev/null 2>&1; then
    # Stable local identity: macOS keeps the Screen Recording permission across rebuilds.
    codesign --force --sign "$DEV_IDENTITY" "$APP"
    echo "    signed with the local certificate \"$DEV_IDENTITY\""
else
    # Ad hoc signature: every build looks like a new app to macOS, so the
    # Screen Recording permission is lost at each rebuild. Run ./make-dev-cert.sh once.
    codesign --force --sign - "$APP"
    echo "    ad hoc signature (run ./make-dev-cert.sh once to keep permissions across builds)"
fi
codesign --verify --strict "$APP"

echo "==> OK: $(pwd)/$APP"
echo "    version $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")" \
     "($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")), architectures: $(lipo -archs "$APP/Contents/MacOS/Retouche")"

if [[ "$INSTALL" == "1" ]]; then
    rm -rf "/Applications/$APP"
    cp -R "$APP" /Applications/
    echo "==> Installed in /Applications"
fi
