#!/usr/bin/env bash
# scripts/build_direct_dmg.sh
# Builds, Developer-ID signs, notarizes, staples, and optionally uploads VarCont-<version>.dmg to Cloudflare R2.
#
# Usage:
#   bash scripts/build_direct_dmg.sh                  # Build + Developer ID sign + Apple notarize + staple
#   UPLOAD_R2=1 bash scripts/build_direct_dmg.sh      # Same + upload to Cloudflare R2 (varcont-releases)
#   bash scripts/build_direct_dmg.sh --skip-notarize  # Local build + sign only (no Apple notarization)
#   bash scripts/build_direct_dmg.sh --unlimited      # Developer-ID signed & notarized unlimited DMG (no trial/license gate)
#   bash scripts/build_direct_dmg.sh --unlimited --sparkle # Same + embed Sparkle 2 framework & emit Sparkle .zip update archive

set -euo pipefail
export COPYFILE_DISABLE=1

SKIP_NOTARIZE=false
UNLIMITED_BUILD=false
SPARKLE_BUILD=false
for arg in "$@"; do
    case "$arg" in
        --skip-notarize) SKIP_NOTARIZE=true ;;
        --unlimited) UNLIMITED_BUILD=true ;;
        --sparkle) SPARKLE_BUILD=true ;;
        --help|-h)
            echo "Usage: [UPLOAD_R2=1] [APP_VERSION=1.0.0] [BUILD_NUMBER=1] $0 [--skip-notarize] [--unlimited] [--sparkle]"
            exit 0 ;;
        *) echo "ERROR: Unknown argument: $arg" >&2; exit 2 ;;
    esac
done

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

if [[ -f "$ROOT_DIR/deploy.env" ]]; then
    # shellcheck disable=SC1091
    source "$ROOT_DIR/deploy.env"
fi

APP_NAME="VarCont"
EXECUTABLE_NAME="VarContApp"
BUNDLE_ID="app.siliconsuite.varcont"
VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGNING_IDENTITY="${DEV_ID_SIGNING_IDENTITY:-Developer ID Application: Lale Taneri (UM63FN2P72)}"

# Support both ASC_API_* (VarCont deploy.env) and ASC_* (GhostTeX style)
KEY_PATH="${ASC_API_KEY_PATH:-${ASC_KEY_PATH:-}}"
KEY_ID="${ASC_API_KEY_ID:-${ASC_KEY_ID:-}}"
ISSUER_ID="${ASC_API_ISSUER_ID:-${ASC_ISSUER_ID:-}}"

if [[ "$UNLIMITED_BUILD" == true && "$SPARKLE_BUILD" == true ]]; then
    SWIFT_BUILD_DIR="$ROOT_DIR/.build-unlimited"
    BUILD_DIR="$ROOT_DIR/build-unlimited"
    DMG_NAME="$APP_NAME-$VERSION-Unlimited.dmg"
    UNLIMITED_SUFFIX="-Unlimited"
elif [[ "$UNLIMITED_BUILD" == true ]]; then
    SWIFT_BUILD_DIR="$ROOT_DIR/.build"
    BUILD_DIR="$ROOT_DIR/build-unlimited"
    DMG_NAME="$APP_NAME-$VERSION-Unlimited.dmg"
    UNLIMITED_SUFFIX="-Unlimited"
elif [[ "$SPARKLE_BUILD" == true ]]; then
    SWIFT_BUILD_DIR="$ROOT_DIR/.build-direct-sparkle"
    BUILD_DIR="$ROOT_DIR/build-direct"
    DMG_NAME="$APP_NAME-$VERSION.dmg"
    UNLIMITED_SUFFIX=""
else
    SWIFT_BUILD_DIR="$ROOT_DIR/.build-direct"
    BUILD_DIR="$ROOT_DIR/build-direct"
    DMG_NAME="$APP_NAME-$VERSION.dmg"
    UNLIMITED_SUFFIX=""
fi
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"
RES_DIR="$CONTENTS/Resources"
DMG_STAGING="$BUILD_DIR/dmg-staging"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SPARKLE_ZIP_PATH="$DIST_DIR/${APP_NAME}-${VERSION}-b${BUILD_NUMBER}${UNLIMITED_SUFFIX}.zip"

echo "==> Checking Developer ID signing identity..."
if ! security find-identity -v -p codesigning | grep -Fq "$SIGNING_IDENTITY"; then
    echo "ERROR: Developer ID identity not found in Keychain: $SIGNING_IDENTITY" >&2
    exit 1
fi

if [[ "$UNLIMITED_BUILD" == true && "${UPLOAD_R2:-0}" == "1" ]]; then
    echo "ERROR: Refusing to upload an unlimited DMG to R2 (UPLOAD_R2=1 cannot be combined with --unlimited)." >&2
    exit 2
fi

if [[ "$SKIP_NOTARIZE" == true && "${UPLOAD_R2:-0}" == "1" ]]; then
    echo "ERROR: Refusing to upload an un-notarized DMG to R2 (UPLOAD_R2=1 cannot be combined with --skip-notarize)." >&2
    exit 2
fi

if [[ "$SKIP_NOTARIZE" != true ]]; then
    if [[ -z "$KEY_PATH" || ! -f "$KEY_PATH" || -z "$KEY_ID" || -z "$ISSUER_ID" ]]; then
        echo "ERROR: Missing notarization credentials (ASC_API_KEY_PATH, ASC_API_KEY_ID, ASC_API_ISSUER_ID)." >&2
        exit 1
    fi
fi

if [[ "$SPARKLE_BUILD" == true ]]; then
    SPARKLE_WORKER_URL="${SPARKLE_WORKER_URL:-}"
    SPARKLE_WORKER_URL="${SPARKLE_WORKER_URL%/}"
    SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}"
    SPARKLE_FRIENDS_TOKEN="${SPARKLE_FRIENDS_TOKEN:-}"
    if [[ -z "$SPARKLE_PUBLIC_ED_KEY" ]]; then
        echo "ERROR: Missing SPARKLE_PUBLIC_ED_KEY (set in deploy.env or environment) for --sparkle build." >&2
        exit 1
    fi
    if [[ -z "$SPARKLE_WORKER_URL" ]]; then
        echo "ERROR: Missing SPARKLE_WORKER_URL (set in deploy.env or environment) for --sparkle build." >&2
        exit 1
    fi
    if [[ "$UNLIMITED_BUILD" == true ]]; then
        if [[ -z "$SPARKLE_FRIENDS_TOKEN" ]]; then
            echo "ERROR: Missing SPARKLE_FRIENDS_TOKEN (set in deploy.env or environment) for --unlimited --sparkle build." >&2
            exit 1
        fi
        SPARKLE_FEED_URL="${SPARKLE_WORKER_URL}/friends/${SPARKLE_FRIENDS_TOKEN}/appcast.xml"
    else
        SPARKLE_FEED_URL="${SPARKLE_WORKER_URL}/public/appcast.xml"
    fi
fi

SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
if [[ "$UNLIMITED_BUILD" == true ]]; then
    echo "==> Building $EXECUTABLE_NAME UNLIMITED (sparkle=$SPARKLE_BUILD; no license/trial gate; macOS SDK $SDK_VERSION)..."
    if [[ "$SPARKLE_BUILD" == true ]]; then
        VARCONT_USE_SPARKLE=1 swift build -c release \
            --build-path "$SWIFT_BUILD_DIR" \
            --product "$EXECUTABLE_NAME"
    else
        swift build -c release \
            --build-path "$SWIFT_BUILD_DIR" \
            --product "$EXECUTABLE_NAME"
    fi
else
    echo "==> Building $EXECUTABLE_NAME with -DVARCONT_DIRECT_LICENSING (sparkle=$SPARKLE_BUILD; macOS SDK $SDK_VERSION)..."
    if [[ "$SPARKLE_BUILD" == true ]]; then
        VARCONT_USE_SPARKLE=1 swift build -c release \
            --build-path "$SWIFT_BUILD_DIR" \
            --product "$EXECUTABLE_NAME" \
            -Xswiftc -DVARCONT_DIRECT_LICENSING
    else
        swift build -c release \
            --build-path "$SWIFT_BUILD_DIR" \
            --product "$EXECUTABLE_NAME" \
            -Xswiftc -DVARCONT_DIRECT_LICENSING
    fi
fi

if [[ "$SPARKLE_BUILD" == true ]]; then
    BIN_PATH="$(VARCONT_USE_SPARKLE=1 swift build -c release --build-path "$SWIFT_BUILD_DIR" --show-bin-path)/$EXECUTABLE_NAME"
else
    BIN_PATH="$(swift build -c release --build-path "$SWIFT_BUILD_DIR" --show-bin-path)/$EXECUTABLE_NAME"
fi
if [[ ! -f "$BIN_PATH" ]]; then
    echo "ERROR: Compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling direct distribution bundle $APP_BUNDLE (v$VERSION build $BUILD_NUMBER)..."
rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR" "$DIST_DIR" "$DMG_STAGING"

cp "$BIN_PATH" "$MACOS_DIR/$EXECUTABLE_NAME"
chmod +x "$MACOS_DIR/$EXECUTABLE_NAME"

if [[ "$SPARKLE_BUILD" == true ]]; then
    SPARKLE_FW="$SWIFT_BUILD_DIR/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
    if [[ ! -d "$SPARKLE_FW" ]]; then
        SPARKLE_FW="$(find "$SWIFT_BUILD_DIR/artifacts" -name Sparkle.framework -type d | head -n 1 || true)"
    fi
    if [[ -z "$SPARKLE_FW" || ! -d "$SPARKLE_FW" ]]; then
        echo "ERROR: Sparkle.framework not found under $SWIFT_BUILD_DIR/artifacts" >&2
        exit 1
    fi
    mkdir -p "$FRAMEWORKS_DIR"
    ditto "$SPARKLE_FW" "$FRAMEWORKS_DIR/Sparkle.framework"

    if ! otool -L "$MACOS_DIR/$EXECUTABLE_NAME" | grep -Fq "@rpath/Sparkle.framework"; then
        echo "ERROR: $EXECUTABLE_NAME does not link @rpath/Sparkle.framework" >&2
        exit 1
    fi
    if ! otool -l "$MACOS_DIR/$EXECUTABLE_NAME" | grep -Fq "@executable_path/../Frameworks"; then
        echo "ERROR: $EXECUTABLE_NAME LC_RPATH missing @executable_path/../Frameworks" >&2
        exit 1
    fi
fi

if [[ -f "$ROOT_DIR/build/VarCont.app/Contents/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/build/VarCont.app/Contents/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
else
    bash "$ROOT_DIR/scripts/build_app.sh" >/dev/null
    cp "$ROOT_DIR/build/VarCont.app/Contents/Resources/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
  "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>VarCont — PDE Bifurcation Lab</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.education</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
PLIST_SPARKLE_PLACEHOLDER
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
PLIST

if [[ "$SPARKLE_BUILD" == true ]]; then
    python3 - "$CONTENTS/Info.plist" "$SPARKLE_FEED_URL" "$SPARKLE_PUBLIC_ED_KEY" <<'PY'
import html
import sys
plist_path, feed_url, ed_key = sys.argv[1:4]
with open(plist_path, "r", encoding="utf-8") as f:
    text = f.read()
sparkle_xml = (
    f"    <key>SUFeedURL</key>\n"
    f"    <string>{html.escape(feed_url)}</string>\n"
    f"    <key>SUPublicEDKey</key>\n"
    f"    <string>{html.escape(ed_key)}</string>\n"
    f"    <key>SUEnableAutomaticChecks</key>\n"
    f"    <true/>\n"
    f"    <key>SUScheduledCheckInterval</key>\n"
    f"    <integer>86400</integer>\n"
    f"    <key>SUAllowsAutomaticUpdates</key>\n"
    f"    <false/>"
)
text = text.replace("PLIST_SPARKLE_PLACEHOLDER", sparkle_xml)
with open(plist_path, "w", encoding="utf-8") as f:
    f.write(text)
PY
else
    python3 - "$CONTENTS/Info.plist" <<'PY'
import sys
plist_path = sys.argv[1]
with open(plist_path, "r", encoding="utf-8") as f:
    text = f.read()
text = text.replace("PLIST_SPARKLE_PLACEHOLDER\n", "")
with open(plist_path, "w", encoding="utf-8") as f:
    f.write(text)
PY
fi

xattr -cr "$APP_BUNDLE"

echo "==> Signing $APP_BUNDLE with Developer ID + Hardened Runtime..."
if [[ "$SPARKLE_BUILD" == true ]]; then
    SPARKLE_VER="$FRAMEWORKS_DIR/Sparkle.framework/Versions/Current"
    if [[ ! -d "$SPARKLE_VER" ]]; then
        SPARKLE_VER="$FRAMEWORKS_DIR/Sparkle.framework/Versions/B"
    fi
    for xpc in "$SPARKLE_VER/XPCServices/"*.xpc; do
        [[ -d "$xpc" ]] && codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$xpc"
    done
    if [[ -f "$SPARKLE_VER/Autoupdate" ]]; then
        codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$SPARKLE_VER/Autoupdate"
    fi
    if [[ -d "$SPARKLE_VER/Updater.app" ]]; then
        codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$SPARKLE_VER/Updater.app"
    fi
    codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$FRAMEWORKS_DIR/Sparkle.framework"
fi

codesign --force --options runtime --timestamp \
    --sign "$SIGNING_IDENTITY" \
    "$MACOS_DIR/$EXECUTABLE_NAME"

codesign --force --options runtime --timestamp \
    --sign "$SIGNING_IDENTITY" \
    "$APP_BUNDLE"

echo "==> Verifying app signature..."
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

if [[ "$SKIP_NOTARIZE" != true ]]; then
    APP_ZIP="$BUILD_DIR/$APP_NAME-notarize.zip"
    echo "==> Archiving and notarizing $APP_NAME.app directly..."
    rm -f "$APP_ZIP"
    ditto -c -k --keepParent "$APP_BUNDLE" "$APP_ZIP"
    xcrun notarytool submit "$APP_ZIP" \
        --key "$KEY_PATH" \
        --key-id "$KEY_ID" \
        --issuer "$ISSUER_ID" \
        --wait
    rm -f "$APP_ZIP"

    echo "==> Stapling and validating $APP_NAME.app..."
    xcrun stapler staple "$APP_BUNDLE"
    xcrun stapler validate "$APP_BUNDLE"
fi

if [[ "$SPARKLE_BUILD" == true ]]; then
    echo "==> Creating Sparkle update archive $SPARKLE_ZIP_PATH..."
    rm -f "$SPARKLE_ZIP_PATH"
    ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$SPARKLE_ZIP_PATH"
fi

echo "==> Creating DMG $DMG_PATH..."
rm -f "$DMG_PATH"
ditto "$APP_BUNDLE" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"
xattr -cr "$DMG_STAGING"

hdiutil create \
    -fs HFS+ \
    -volname "$APP_NAME" \
    -srcfolder "$DMG_STAGING" \
    -ov -format UDZO \
    "$DMG_PATH"

echo "==> Signing DMG with Developer ID..."
codesign --force --timestamp --sign "$SIGNING_IDENTITY" "$DMG_PATH"
codesign --verify --verbose=2 "$DMG_PATH"

if [[ "$SKIP_NOTARIZE" != true ]]; then
    echo "==> Submitting $DMG_NAME to Apple Notary Service..."
    xcrun notarytool submit "$DMG_PATH" \
        --key "$KEY_PATH" \
        --key-id "$KEY_ID" \
        --issuer "$ISSUER_ID" \
        --wait

    echo "==> Stapling and validating notarization ticket..."
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
    spctl -a -t open --context context:primary-signature -v "$DMG_PATH"
else
    echo "==> Skipping notarization (--skip-notarize)."
fi

if [[ "${UPLOAD_R2:-0}" == "1" ]]; then
    echo "==> Uploading $DMG_NAME to Cloudflare R2 bucket varcont-releases..."
    (
        cd "$ROOT_DIR/cloudflare-license-worker"
        npx --yes wrangler r2 object put "varcont-releases/$DMG_NAME" \
            --file "$DMG_PATH" \
            --remote \
            --content-type "application/x-apple-diskimage"
    )
    echo "==> Uploaded varcont-releases/$DMG_NAME successfully."
fi

echo "==> Done: $DMG_PATH ($(du -h "$DMG_PATH" | awk '{print $1}'))"
