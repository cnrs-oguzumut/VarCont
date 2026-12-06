#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/VarCont.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

echo "==> Building VarContApp in release mode (Apple Accelerate + Swift 6)..."
cd "$ROOT_DIR"
swift build -c release --product VarContApp

BIN_PATH="$(swift build -c release --show-bin-path)/VarContApp"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/VarContApp"
chmod +x "$MACOS_DIR/VarContApp"

# Generate bespoke vector-crisp macOS app icon (.icns) using Swift + CoreGraphics + iconutil
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT'
import Foundation
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments[1]
let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

for (name, px) in sizes {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { continue }

    let cg = ctx.cgContext
    let pad = s * 0.08
    let bgRect = CGRect(x: pad, y: pad, width: s - 2 * pad, height: s - 2 * pad)
    let corner = s * 0.20

    // Deep scientific midnight gradient rounded square
    let bgPath = CGPath(roundedRect: bgRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()
    let cs = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(srgbRed: 0.07, green: 0.13, blue: 0.25, alpha: 1.0),
        CGColor(srgbRed: 0.04, green: 0.07, blue: 0.14, alpha: 1.0)
    ] as CFArray
    if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0, 1]) {
        cg.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])
    }

    // Subtle scientific grid
    cg.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.07))
    cg.setLineWidth(max(1.0, s * 0.008))
    for i in 1..<5 {
        let p = pad + bgRect.width * CGFloat(i) / 5.0
        cg.move(to: CGPoint(x: p, y: pad))
        cg.addLine(to: CGPoint(x: p, y: s - pad))
        cg.move(to: CGPoint(x: pad, y: p))
        cg.addLine(to: CGPoint(x: s - pad, y: p))
    }
    cg.strokePath()

    // Trivial branch horizontal line
    let cy = s * 0.34
    cg.setStrokeColor(CGColor(srgbRed: 0.65, green: 0.72, blue: 0.85, alpha: 0.75))
    cg.setLineWidth(max(1.5, s * 0.024))
    cg.move(to: CGPoint(x: s * 0.18, y: cy))
    cg.addLine(to: CGPoint(x: s * 0.82, y: cy))
    cg.strokePath()

    // Primary pitchfork/snaking bifurcation curve (bright cyan-blue)
    cg.setStrokeColor(CGColor(srgbRed: 0.24, green: 0.74, blue: 0.98, alpha: 1.0))
    cg.setLineWidth(max(2.0, s * 0.042))
    cg.setLineCap(.round)
    cg.move(to: CGPoint(x: s * 0.34, y: cy))
    cg.addCurve(
        to: CGPoint(x: s * 0.76, y: s * 0.76),
        control1: CGPoint(x: s * 0.18, y: s * 0.54),
        control2: CGPoint(x: s * 0.45, y: s * 0.82)
    )
    cg.strokePath()

    // Secondary bifurcation branch (warm amber-coral)
    cg.setStrokeColor(CGColor(srgbRed: 0.98, green: 0.56, blue: 0.22, alpha: 1.0))
    cg.setLineWidth(max(1.8, s * 0.034))
    cg.move(to: CGPoint(x: s * 0.52, y: s * 0.66))
    cg.addCurve(
        to: CGPoint(x: s * 0.82, y: s * 0.52),
        control1: CGPoint(x: s * 0.64, y: s * 0.64),
        control2: CGPoint(x: s * 0.75, y: s * 0.60)
    )
    cg.strokePath()

    // Glowing bifurcation node markers
    let r1 = s * 0.048
    cg.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    cg.fillEllipse(in: CGRect(x: s * 0.34 - r1, y: cy - r1, width: 2 * r1, height: 2 * r1))

    let r2 = s * 0.052
    cg.setFillColor(CGColor(srgbRed: 0.98, green: 0.72, blue: 0.16, alpha: 1))
    cg.fillEllipse(in: CGRect(x: s * 0.52 - r2, y: s * 0.66 - r2, width: 2 * r2, height: 2 * r2))
    cg.restoreGState()

    // Subtle specular border
    cg.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.16))
    cg.setLineWidth(max(1.0, s * 0.012))
    cg.addPath(bgPath)
    cg.strokePath()

    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>VarContApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>org.cnrs.varcont</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>VarCont</string>
    <key>CFBundleDisplayName</key>
    <string>VarCont</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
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
PLIST

echo "==> Ad-hoc codesigning $APP_BUNDLE for Apple Silicon..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "==> Done! Launch with: open \"$APP_BUNDLE\""
