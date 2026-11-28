#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_DIR="$BUILD_DIR/TokenPulse.app"
STAGE_DIR="$BUILD_DIR/TokenPulse.app.staging.$$"
TMP_ICON_ROOT="$(mktemp -d)"

cleanup() {
    rm -rf "$TMP_ICON_ROOT" "$STAGE_DIR"
}
trap cleanup EXIT

CONTENTS_DIR="$STAGE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "[1/5] Building TokenPulse (Release)..."
cd "$ROOT_DIR"
swift build -c release

echo "[2/5] Staging TokenPulse.app bundle..."
mkdir -p "$BUILD_DIR" "$MACOS_DIR" "$RESOURCES_DIR"
cp "$ROOT_DIR/.build/release/TokenPulse" "$MACOS_DIR/TokenPulse"
chmod +x "$MACOS_DIR/TokenPulse"
if [ -d "$ROOT_DIR/Sources/TokenPulseApp/Resources/BrandIcons" ]; then
    cp -R "$ROOT_DIR/Sources/TokenPulseApp/Resources/BrandIcons" "$RESOURCES_DIR/BrandIcons"
fi

echo "[3/5] Generating Info.plist..."
cat > "$CONTENTS_DIR/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>TokenPulse</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.tokenpulse.menubar</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>TokenPulse</string>
    <key>CFBundleDisplayName</key>
    <string>TokenPulse</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.1.0</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "[4/5] Generating native macOS AppIcon.icns..."
ICONSET_DIR="$TMP_ICON_ROOT/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"
swift - "$ICONSET_DIR" <<'SWIFT'
import AppKit
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png")
]

for (px, filename) in sizes {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: s, height: s)
    let inset = s * 0.08
    let cardRect = rect.insetBy(dx: inset, dy: inset)
    let corner = s * 0.22
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: corner, yRadius: corner)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.14, green: 0.24, blue: 0.58, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.07, green: 0.11, blue: 0.25, alpha: 1.0)
    )!
    gradient.draw(in: bgPath, angle: -45)

    let center = NSPoint(x: s * 0.5, y: s * 0.48)
    let radius = s * 0.27
    let track = NSBezierPath()
    track.appendArc(withCenter: center, radius: radius, startAngle: -30, endAngle: 210, clockwise: false)
    track.lineWidth = s * 0.075
    track.lineCapStyle = .round
    NSColor.white.withAlphaComponent(0.18).setStroke()
    track.stroke()

    let progress = NSBezierPath()
    progress.appendArc(withCenter: center, radius: radius, startAngle: 210, endAngle: 25, clockwise: true)
    progress.lineWidth = s * 0.075
    progress.lineCapStyle = .round
    NSColor(calibratedRed: 0.22, green: 0.85, blue: 0.62, alpha: 1.0).setStroke()
    progress.stroke()

    let dotR = s * 0.07
    let dotRect = NSRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2)
    NSColor(calibratedRed: 0.35, green: 0.66, blue: 1.0, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: dotRect).fill()

    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: "\(outDir)/\(filename)"))
    }
}
SWIFT

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"

echo "[5/5] Ad-hoc signing and atomically publishing TokenPulse.app..."
codesign --force --deep --sign - "$STAGE_DIR"
codesign -v "$STAGE_DIR"

# Swap into place only after full build + signing verification succeeded
BACKUP_DIR="$BUILD_DIR/TokenPulse.app.prev.$$"
if [ -d "$APP_DIR" ]; then
    mv "$APP_DIR" "$BACKUP_DIR"
fi
mv "$STAGE_DIR" "$APP_DIR"
rm -rf "$BACKUP_DIR"

if [ -f "$ROOT_DIR/.build/release/tokenpulse-cli" ]; then
    cp "$ROOT_DIR/.build/release/tokenpulse-cli" "$BUILD_DIR/tokenpulse-cli"
    chmod +x "$BUILD_DIR/tokenpulse-cli"
fi

echo "Done! App bundle ready at: $APP_DIR"
