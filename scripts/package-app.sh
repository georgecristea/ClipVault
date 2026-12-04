#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ClipVault"
APP_DIR="$ROOT_DIR/dist/$APP_NAME.app"
BUILD_ARTIFACT_DIR="$ROOT_DIR/builds/latest"
BUILD_ARTIFACT_ZIP="$BUILD_ARTIFACT_DIR/$APP_NAME.app.zip"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"

# Ask SwiftPM where it put the binary: the universal output folder differs between
# toolchains, and a hard-coded path can silently pick up a stale build.
if swift build -c release --arch arm64 --arch x86_64; then
    BINARY_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$APP_NAME"
else
    echo "Universal build failed; falling back to host-architecture release build." >&2
    swift build -c release
    BINARY_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
fi

if [[ ! -f "$BINARY_PATH" ]]; then
    echo "Could not find built binary at $BINARY_PATH" >&2
    exit 1
fi

if [[ "$APP_DIR" != "$ROOT_DIR/dist/$APP_NAME.app" ]]; then
    echo "Refusing to package unexpected app path: $APP_DIR" >&2
    exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BINARY_PATH" "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"
chmod +x "$MACOS_DIR/$APP_NAME"

# App icon: prefer a prebuilt .icns; otherwise build it from the SVG if tooling is present.
ICON_SRC="$ROOT_DIR/Packaging/ClipVault.icns"
if [[ ! -f "$ICON_SRC" && -f "$ROOT_DIR/Packaging/AppIcon.svg" ]] \
    && command -v rsvg-convert >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
    ICONSET="$(mktemp -d)/ClipVault.iconset"; mkdir -p "$ICONSET"
    for spec in 16:16x16 32:16x16@2x 32:32x32 64:32x32@2x 128:128x128 256:128x128@2x 256:256x256 512:256x256@2x 512:512x512 1024:512x512@2x; do
        px="${spec%%:*}"; name="${spec##*:}"
        rsvg-convert -w "$px" -h "$px" "$ROOT_DIR/Packaging/AppIcon.svg" -o "$ICONSET/icon_$name.png"
    done
    iconutil -c icns "$ICONSET" -o "$ICON_SRC"
fi
if [[ -f "$ICON_SRC" ]]; then
    cp "$ICON_SRC" "$RESOURCES_DIR/ClipVault.icns"
fi

# Sparkle (self-updates) lives in Contents/Frameworks. Its XPC services are only needed by sandboxed
# apps, and Sparkle's documentation allows removing them otherwise.
if [[ -d "$(dirname "$BINARY_PATH")/Sparkle.framework" ]]; then
    mkdir -p "$CONTENTS_DIR/Frameworks"
    ditto "$(dirname "$BINARY_PATH")/Sparkle.framework" "$CONTENTS_DIR/Frameworks/Sparkle.framework"
    rm -rf "$CONTENTS_DIR/Frameworks/Sparkle.framework/Versions/B/XPCServices" \
        "$CONTENTS_DIR/Frameworks/Sparkle.framework/XPCServices"
    if ! otool -l "$MACOS_DIR/$APP_NAME" | grep -q "@executable_path/../Frameworks"; then
        install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/$APP_NAME"
    fi
fi

# Base signature. Honors CODE_SIGN_IDENTITY (set by notarize.sh for a Developer ID build).
# Otherwise prefers the local self-signed "Local Code Signing" certificate (run
# ./scripts/setup-signing.sh once to create it): it never changes, so the Accessibility grant
# ClipVault needs to paste survives rebuilds. Then an Apple Development cert, then ad-hoc.
if command -v codesign >/dev/null 2>&1; then
    SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-}"
    # Developer ID first: the one identity that is the same on every Mac and in every release,
    # so local and released builds share their permission grants.
    if [[ -z "$SIGN_IDENTITY" ]]; then
        SIGN_IDENTITY="$(
            security find-identity -v -p codesigning |
                sed -n 's/.*"\(Developer ID Application:.*\)".*/\1/p' |
                head -n 1
        )"
    fi
    LOCAL_SIGN_NAME="${LOCAL_SIGN_NAME:-Local Code Signing}"
    if [[ -z "$SIGN_IDENTITY" ]] && security find-certificate -c "$LOCAL_SIGN_NAME" >/dev/null 2>&1; then
        SIGN_IDENTITY="$LOCAL_SIGN_NAME"
    fi
    if [[ -z "$SIGN_IDENTITY" ]] && command -v security >/dev/null 2>&1; then
        SIGN_IDENTITY="$(
            security find-identity -v -p codesigning |
                sed -n 's/.*"\(Apple Development:.*\)".*/\1/p' |
                head -n 1
        )"
    fi
    SIGN_IDENTITY="${SIGN_IDENTITY:--}"
    if [[ "$SIGN_IDENTITY" == "-" ]]; then
        echo "WARNING: no signing certificate found, signing ad-hoc. macOS will drop the" >&2
        echo "Accessibility grant on every rebuild. Run ./scripts/setup-signing.sh once." >&2
    fi
    echo "Signing with: $SIGN_IDENTITY"
    "$ROOT_DIR/scripts/sign-app.sh" "$APP_DIR" "$SIGN_IDENTITY" "$ROOT_DIR/Packaging/ClipVault.entitlements"
fi

mkdir -p "$BUILD_ARTIFACT_DIR"
rm -f "$BUILD_ARTIFACT_ZIP"
(
    cd "$ROOT_DIR/dist"
    zip -qry -X "$BUILD_ARTIFACT_ZIP" "$APP_NAME.app"
)

echo "Packaged $APP_DIR"
echo "Wrote $BUILD_ARTIFACT_ZIP"
