#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT_DIR/build/Cotaken.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
INSTALL=false
FORCE_ADHOC=false
ARCH=""
SIGN_IDENTITY="${SIGN_IDENTITY:-}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --install)
            INSTALL=true
            shift
            ;;
        --adhoc)
            FORCE_ADHOC=true
            shift
            ;;
        --arch)
            ARCH="${2:-}"
            shift 2
            ;;
        --sign)
            SIGN_IDENTITY="${2:-}"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--install] [--arch arm64|x86_64] [--sign IDENTITY] [--adhoc]" >&2
            exit 1
            ;;
    esac
done

# Auto-detect Developer ID Application certificate unless --adhoc is passed
if [[ "$FORCE_ADHOC" == false && -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' \
        | head -n 1 || true)"
fi

cd "$ROOT_DIR"

BUILD_ARGS=(-c release)
if [[ -n "$ARCH" ]]; then
    BUILD_ARGS+=(--arch "$ARCH" --scratch-path "$ROOT_DIR/.build/release-$ARCH")
    echo "Building CotakenApp (release, arch=$ARCH)..."
else
    echo "Building CotakenApp (release)..."
fi

swift build "${BUILD_ARGS[@]}"
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BIN_PATH="$BIN_DIR/CotakenApp"

if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Release binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/CotakenApp"
chmod +x "$MACOS_DIR/CotakenApp"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

if command -v iconutil >/dev/null 2>&1 && command -v swift >/dev/null 2>&1; then
    TMP_ICON_DIR="$(mktemp -d)"
    ICONSET_DIR="$TMP_ICON_DIR/AppIcon.iconset"
    mkdir -p "$ICONSET_DIR"

    cat > "$TMP_ICON_DIR/gen_icon.swift" << 'EOF'
import AppKit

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
    let size = NSSize(width: px, height: px)
    guard let rep = NSBitmapImageRep(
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
    ) else { continue }
    rep.size = size

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(origin: .zero, size: size)
    let inset = rect.insetBy(dx: CGFloat(px) * 0.08, dy: CGFloat(px) * 0.08)
    let radius = CGFloat(px) * 0.22
    let bgPath = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)

    let gradient = NSGradient(
        starting: NSColor(calibratedRed: 0.08, green: 0.08, blue: 0.08, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.16, green: 0.16, blue: 0.16, alpha: 1.0)
    )
    gradient?.draw(in: bgPath, angle: -45)

    // Draw concentric gauge arc representing multi-provider quota monitor
    let center = NSPoint(x: rect.midX, y: rect.midY)
    let colors: [(NSColor, CGFloat, CGFloat, CGFloat)] = [
        (NSColor.white.withAlphaComponent(0.92), 0.30, 140, 20),                               // Primary
        (NSColor(calibratedRed: 0.06, green: 0.64, blue: 0.50, alpha: 1.0), 0.22, 160, -20),  // Emerald
        (NSColor.white.withAlphaComponent(0.45), 0.14, 180, -60)                               // Subtle
    ]

    for (color, ratio, startAngle, endAngle) in colors {
        let r = CGFloat(px) * ratio
        let lw = max(1.5, CGFloat(px) * 0.052)

        let track = NSBezierPath()
        track.appendArc(withCenter: center, radius: r, startAngle: 0, endAngle: 360)
        track.lineWidth = lw
        NSColor.white.withAlphaComponent(0.12).setStroke()
        track.stroke()

        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: r, startAngle: startAngle, endAngle: endAngle, clockwise: true)
        arc.lineWidth = lw
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()
    }

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        let url = URL(fileURLWithPath: outDir).appendingPathComponent(filename)
        try? png.write(to: url)
    }
}
EOF

    if swift "$TMP_ICON_DIR/gen_icon.swift" "$ICONSET_DIR" && iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"; then
        echo "Generated AppIcon.icns"
    else
        echo "Warning: Skipping AppIcon.icns generation" >&2
    fi
    rm -rf "$TMP_ICON_DIR"
fi

if [[ "$FORCE_ADHOC" == false && -n "$SIGN_IDENTITY" ]]; then
    echo "Signing Cotaken.app with: $SIGN_IDENTITY"
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_DIR"
else
    echo "Signing Cotaken.app (ad-hoc)..."
    codesign --force --deep --sign - "$APP_DIR"
fi

echo "Bundle ready at: $APP_DIR"

if [[ "$INSTALL" == true ]]; then
    echo "Installing to /Applications/Cotaken.app..."
    rm -rf /Applications/Cotaken.app
    cp -R "$APP_DIR" /Applications/Cotaken.app
    echo "Installed! Launch with: open /Applications/Cotaken.app"
fi
