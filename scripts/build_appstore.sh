#!/usr/bin/env bash
# scripts/build_appstore.sh
# Builds, signs, packages, validates, and uploads VarCont for the Mac App Store / TestFlight.
# Usage:
#   bash scripts/build_appstore.sh --build-only     # Build + sign + verify local .pkg (no network)
#   bash scripts/build_appstore.sh --validate-only  # Build + validate against App Store Connect (no upload)
#   bash scripts/build_appstore.sh                  # Full build + App Store Connect validation & upload

set -euo pipefail
export COPYFILE_DISABLE=1

BUILD_ONLY=false
VALIDATE_ONLY=false
for arg in "$@"; do
    case "$arg" in
        --build-only) BUILD_ONLY=true ;;
        --validate-only) VALIDATE_ONLY=true ;;
        --help|-h)
            echo "Usage: $0 [--build-only | --validate-only]"
            exit 0 ;;
        *) echo "ERROR: Unknown argument: $arg" >&2; exit 2 ;;
    esac
done

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="VarCont"
EXECUTABLE_NAME="VarContApp"
BUNDLE_ID="app.siliconsuite.varcont"
TEAM_ID="UM63FN2P72"
VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER_FILE="$ROOT_DIR/.build_number"
if [[ -z "${BUILD_NUMBER:-}" ]]; then
    if [[ -f "$BUILD_NUMBER_FILE" ]]; then
        BUILD_NUMBER="$(tr -d '[:space:]' < "$BUILD_NUMBER_FILE")"
    else
        BUILD_NUMBER="1"
    fi
fi

# Exact June-2027 certificate SHA-1 hashes matching VarCont.provisionprofile
APP_CERT="${APP_SIGNING_IDENTITY:-E75FF0856E04CC4DD5816E5FDB73821018FB2A01}"
INSTALLER_CERT="${INSTALLER_SIGNING_IDENTITY:-412663F38C19F068156D8877FD1D2E681B10E934}"
PROVISION_PROFILE="${PROVISION_PROFILE:-$ROOT_DIR/VarCont.provisionprofile}"
ENTITLEMENTS="$ROOT_DIR/VarCont.entitlements"

BUILD_DIR="$ROOT_DIR/build-mas"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

if [[ "$BUILD_ONLY" != true && -f "$ROOT_DIR/deploy.env" ]]; then
    # shellcheck disable=SC1091
    source "$ROOT_DIR/deploy.env"
fi

if [[ ! -f "$PROVISION_PROFILE" ]]; then
    echo "ERROR: Provisioning profile not found at $PROVISION_PROFILE" >&2
    exit 1
fi
if [[ ! -f "$ENTITLEMENTS" ]]; then
    echo "ERROR: Entitlements file not found at $ENTITLEMENTS" >&2
    exit 1
fi

echo "==> Checking Keychain signing identities..."
if ! security find-identity -v -p codesigning | grep -Fiq "$APP_CERT"; then
    echo "ERROR: App distribution certificate $APP_CERT not found in Keychain." >&2
    exit 1
fi
if ! security find-identity -v -p basic | grep -Fiq "$INSTALLER_CERT"; then
    echo "ERROR: Installer distribution certificate $INSTALLER_CERT not found in Keychain." >&2
    exit 1
fi

# Query active Xcode & macOS SDK metadata required by App Store Connect (ITMS-90725 / ITMS-90534)
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
SDK_BUILD="$(xcrun --sdk macosx --show-sdk-build-version)"
SDK_NAME="macosx${SDK_VERSION}"
OS_BUILD="$(sw_vers -buildVersion)"
XCODE_VER_RAW="$(xcodebuild -version | awk '/^Xcode /{print $2}')"
XCODE_BUILD="$(xcodebuild -version | awk '/^Build version /{print $3}')"
# Format DTXcode as 4 digits (e.g., 27.2 -> 2720, 16.4 -> 1640)
DT_XCODE="$(python3 - "$XCODE_VER_RAW" <<'PY'
import sys
parts = (sys.argv[1].split(".") + ["0", "0"])[:3]
print(f"{int(parts[0]):02d}{int(parts[1])}{int(parts[2])}")
PY
)"

echo "==> Building $EXECUTABLE_NAME (release, macOS SDK $SDK_VERSION / $SDK_BUILD)..."
swift build -c release --product "$EXECUTABLE_NAME"
BIN_PATH="$(swift build -c release --show-bin-path)/$EXECUTABLE_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "ERROR: Compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling Mac App Store bundle $APP_BUNDLE (v$VERSION build $BUILD_NUMBER)..."
rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR" "$DIST_DIR"

# Stamp active Xcode SDK version into LC_BUILD_VERSION so App Store Connect ITMS-90725 passes
vtool -set-build-version macos 14.0 "$SDK_VERSION" -replace -output "$MACOS_DIR/$EXECUTABLE_NAME" "$BIN_PATH"
chmod +x "$MACOS_DIR/$EXECUTABLE_NAME"

# Embed Mac App Store provisioning profile
cp "$PROVISION_PROFILE" "$CONTENTS/embedded.provisionprofile"
xattr -cr "$CONTENTS/embedded.provisionprofile"

# Reuse existing AppIcon.icns if built, otherwise generate via build_app.sh's CoreGraphics pipeline
if [[ -f "$ROOT_DIR/build/VarCont.app/Contents/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/build/VarCont.app/Contents/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
else
    bash "$ROOT_DIR/scripts/build_app.sh" >/dev/null
    cp "$ROOT_DIR/build/VarCont.app/Contents/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>BuildMachineOSBuild</key>
    <string>$OS_BUILD</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$EXECUTABLE_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>DTCompiler</key>
    <string>com.apple.compilers.llvm.clang.1_0</string>
    <key>DTPlatformBuild</key>
    <string>$SDK_BUILD</string>
    <key>DTPlatformName</key>
    <string>macosx</string>
    <key>DTPlatformVersion</key>
    <string>$SDK_VERSION</string>
    <key>DTSDKBuild</key>
    <string>$SDK_BUILD</string>
    <key>DTSDKName</key>
    <string>$SDK_NAME</string>
    <key>DTXcode</key>
    <string>$DT_XCODE</string>
    <key>DTXcodeBuild</key>
    <string>$XCODE_BUILD</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.education</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Oguz Umut Salman. All rights reserved.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>VarCont Project</string>
            <key>CFBundleTypeRole</key>
            <string>Editor</string>
            <key>LSHandlerRank</key>
            <string>Owner</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>org.cnrs.varcont.project</string>
            </array>
        </dict>
    </array>
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>org.cnrs.varcont.project</string>
            <key>UTTypeDescription</key>
            <string>VarCont Simulation Project</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
            </array>
            <key>UTTypeTagSpecification</key>
            <dict>
                <key>public.filename-extension</key>
                <array>
                    <string>vc</string>
                </array>
            </dict>
        </dict>
    </array>
</dict>
</plist>
EOF

# Clean extended attributes & AppleDouble files, fix permissions
xattr -cr "$APP_BUNDLE"
find "$APP_BUNDLE" -name "._*" -type f -delete
find "$APP_BUNDLE" -type f -exec chmod a+r {} \;
find "$APP_BUNDLE" -type d -exec chmod a+rx {} \;
chmod a+rx "$MACOS_DIR/$EXECUTABLE_NAME"

echo "==> Signing app bundle with Mac App Store Distribution certificate..."
codesign --force --options runtime --timestamp \
    --sign "$APP_CERT" \
    --entitlements "$ENTITLEMENTS" \
    "$APP_BUNDLE"

echo "==> Verifying code signature, SDK version & entitlements..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
SIG_INFO="$(codesign -d --verbose=4 "$APP_BUNDLE" 2>&1)"
grep -Fq "TeamIdentifier=$TEAM_ID" <<< "$SIG_INFO" || { echo "ERROR: Wrong TeamIdentifier" >&2; exit 1; }
grep -Fq "Timestamp=" <<< "$SIG_INFO" || { echo "ERROR: Missing secure timestamp" >&2; exit 1; }
otool -l "$MACOS_DIR/$EXECUTABLE_NAME" | grep -A 6 "LC_BUILD_VERSION" | grep -Fq "sdk $SDK_VERSION" \
    || { echo "ERROR: Binary LC_BUILD_VERSION sdk does not match $SDK_VERSION" >&2; exit 1; }

PKG_PATH="$DIST_DIR/$APP_NAME-$VERSION-$BUILD_NUMBER-AppStore.pkg"
rm -f "$PKG_PATH"

echo "==> Building signed Mac App Store installer package: $PKG_PATH"
productbuild --component "$APP_BUNDLE" /Applications \
    --sign "$INSTALLER_CERT" \
    "$PKG_PATH"

echo "==> Verifying installer package signature..."
pkgutil --check-signature "$PKG_PATH"

if [[ "$BUILD_ONLY" == true ]]; then
    echo ""
    echo "==> Build-only Mac App Store package verified cleanly!"
    echo "    App: $APP_BUNDLE (LC_BUILD_VERSION sdk=$SDK_VERSION)"
    echo "    PKG: $PKG_PATH"
    exit 0
fi

ASC_API_KEY_PATH="${ASC_API_KEY_PATH:-${ASC_KEY_PATH:-}}"
ASC_API_KEY_ID="${ASC_API_KEY_ID:-${ASC_KEY_ID:-}}"
ASC_API_ISSUER_ID="${ASC_API_ISSUER_ID:-${ASC_ISSUER_ID:-}}"

if [[ -z "$ASC_API_KEY_PATH" || -z "$ASC_API_KEY_ID" || -z "$ASC_API_ISSUER_ID" ]]; then
    echo "ERROR: ASC_API_KEY_PATH, ASC_API_KEY_ID, and ASC_API_ISSUER_ID must be set (see deploy.env)." >&2
    exit 2
fi
if [[ ! -f "$ASC_API_KEY_PATH" ]]; then
    echo "ERROR: App Store Connect API key not found at $ASC_API_KEY_PATH" >&2
    exit 2
fi

echo "==> Validating package with App Store Connect API ($ASC_API_KEY_ID)..."
xcrun altool --validate-app --type macos \
    --file "$PKG_PATH" \
    --apiKey "$ASC_API_KEY_ID" \
    --apiIssuer "$ASC_API_ISSUER_ID" \
    --p8-file-path "$ASC_API_KEY_PATH"

if [[ "$VALIDATE_ONLY" == true ]]; then
    echo ""
    echo "==> Validation passed cleanly (no upload performed)."
    exit 0
fi

echo "==> Uploading package to App Store Connect / TestFlight..."
xcrun altool --upload-app --type macos \
    --file "$PKG_PATH" \
    --apiKey "$ASC_API_KEY_ID" \
    --apiIssuer "$ASC_API_ISSUER_ID" \
    --p8-file-path "$ASC_API_KEY_PATH"

NEW_BUILD=$((BUILD_NUMBER + 1))
printf '%s\n' "$NEW_BUILD" > "$BUILD_NUMBER_FILE"
echo ""
echo "==> Upload submitted! Next build number saved to .build_number ($NEW_BUILD)."
echo "    Check App Store Connect -> VarCont -> TestFlight for processing status."
