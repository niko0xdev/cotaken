#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST="$ROOT_DIR/Resources/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
DIST_DIR="$ROOT_DIR/dist"
STAGING_DIR="$DIST_DIR/staging"
FORCE_ADHOC=false
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
SIGN_IDENTITY="${SIGN_IDENTITY:-}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --adhoc)
            FORCE_ADHOC=true
            shift
            ;;
        --sign)
            SIGN_IDENTITY="${2:-}"
            shift 2
            ;;
        --notarize)
            NOTARY_PROFILE="${2:-}"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--sign IDENTITY] [--notarize KEYCHAIN_PROFILE] [--adhoc]" >&2
            exit 1
            ;;
    esac
done

if [[ "$FORCE_ADHOC" == false && -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' \
        | head -n 1 || true)"
fi

if [[ "$FORCE_ADHOC" == false && -z "$SIGN_IDENTITY" ]]; then
    echo "Error: No 'Developer ID Application' certificate found in Keychain." >&2
    echo "Pass --sign <identity> or --adhoc to build ad-hoc signed DMGs." >&2
    exit 1
fi

echo "==> Cotaken v$VERSION Dual-Arch DMG Release"
if [[ "$FORCE_ADHOC" == true ]]; then
    echo "==> Signing mode: ad-hoc"
else
    echo "==> Signing identity: $SIGN_IDENTITY"
fi

rm -rf "$DIST_DIR"
mkdir -p "$STAGING_DIR"

# Generate AppIcon.icns once and reuse for both architectures
SHARED_ICON="$STAGING_DIR/AppIcon.icns"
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

    let center = NSPoint(x: rect.midX, y: rect.midY)
    let colors: [(NSColor, CGFloat, CGFloat, CGFloat)] = [
        (NSColor.white.withAlphaComponent(0.92), 0.30, 140, 20),
        (NSColor(calibratedRed: 0.06, green: 0.64, blue: 0.50, alpha: 1.0), 0.22, 160, -20),
        (NSColor.white.withAlphaComponent(0.45), 0.14, 180, -60)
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

swift "$TMP_ICON_DIR/gen_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$SHARED_ICON"
rm -rf "$TMP_ICON_DIR"

codesign_with_retry() {
    local attempt=1
    local max_attempts=3
    while true; do
        if codesign "$@"; then
            return 0
        fi
        if [[ "$attempt" -ge "$max_attempts" ]]; then
            echo "Error: codesign failed after $max_attempts attempts." >&2
            return 1
        fi
        echo "    codesign attempt $attempt failed (likely transient timestamp hiccup); retrying in 2s..." >&2
        sleep 2
        attempt=$((attempt + 1))
    done
}

build_dmg() {
    local swift_arch="$1"
    local dist_arch="$2"
    local scratch="$ROOT_DIR/.build/release-$swift_arch"
    local dmg_root="$STAGING_DIR/$dist_arch"
    local app_dir="$dmg_root/Cotaken.app"
    local dmg_path="$DIST_DIR/Cotaken-$VERSION-$dist_arch.dmg"

    echo ""
    echo "==> Building release binary for $swift_arch ($dist_arch)..."
    cd "$ROOT_DIR"
    swift build -c release --arch "$swift_arch" --scratch-path "$scratch"
    local bin_dir
    bin_dir="$(swift build -c release --arch "$swift_arch" --scratch-path "$scratch" --show-bin-path)"
    local bin_path="$bin_dir/CotakenApp"

    if [[ ! -f "$bin_path" ]]; then
        echo "Error: Binary missing at $bin_path" >&2
        exit 1
    fi

    local detected_arch
    detected_arch="$(lipo -archs "$bin_path")"
    echo "    Verified binary arch: $detected_arch"
    if [[ "$detected_arch" != *"$swift_arch"* ]]; then
        echo "Error: Expected arch $swift_arch but got $detected_arch" >&2
        exit 1
    fi

    echo "==> Assembling $app_dir..."
    rm -rf "$dmg_root"
    mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
    cp "$bin_path" "$app_dir/Contents/MacOS/CotakenApp"
    chmod +x "$app_dir/Contents/MacOS/CotakenApp"
    cp "$PLIST" "$app_dir/Contents/Info.plist"
    cp "$SHARED_ICON" "$app_dir/Contents/Resources/AppIcon.icns"

    echo "==> Signing $app_dir..."
    if [[ "$FORCE_ADHOC" == true ]]; then
        codesign --force --deep --sign - "$app_dir"
    else
        codesign_with_retry --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app_dir"
    fi
    codesign --verify --deep --strict --verbose=2 "$app_dir"

    if [[ "$FORCE_ADHOC" == false && -n "$NOTARY_PROFILE" ]]; then
        local app_zip="$STAGING_DIR/Cotaken-$VERSION-$dist_arch-app.zip"
        echo "==> Notarizing $app_dir (profile: $NOTARY_PROFILE)..."
        ditto -c -k --keepParent "$app_dir" "$app_zip"
        xcrun notarytool submit "$app_zip" --keychain-profile "$NOTARY_PROFILE" --wait
        rm -f "$app_zip"
        xcrun stapler staple "$app_dir"
        xcrun stapler validate "$app_dir"
        spctl --assess --type execute --verbose=4 "$app_dir"
    fi

    ln -s /Applications "$dmg_root/Applications"

    echo "==> Creating $dmg_path..."
    rm -f "$dmg_path"
    hdiutil create \
        -volname "Cotaken $VERSION" \
        -srcfolder "$dmg_root" \
        -ov \
        -format UDZO \
        -imagekey zlib-level=9 \
        "$dmg_path"

    echo "==> Signing $dmg_path..."
    if [[ "$FORCE_ADHOC" == true ]]; then
        codesign --force --sign - "$dmg_path"
    else
        codesign_with_retry --force --timestamp --sign "$SIGN_IDENTITY" "$dmg_path"
    fi
    codesign --verify --verbose=2 "$dmg_path"

    if [[ "$FORCE_ADHOC" == false && -n "$NOTARY_PROFILE" ]]; then
        echo "==> Submitting $dmg_path for Apple notarization (profile: $NOTARY_PROFILE)..."
        xcrun notarytool submit "$dmg_path" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$dmg_path"
        xcrun stapler validate "$dmg_path"
        spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg_path"
    fi
}

build_dmg "arm64" "arm64"
build_dmg "x86_64" "amd64"

echo ""
echo "==> Generating SHA256SUMS.txt..."
cd "$DIST_DIR"
shasum -a 256 "Cotaken-$VERSION-arm64.dmg" "Cotaken-$VERSION-amd64.dmg" > SHA256SUMS.txt
rm -rf "$STAGING_DIR"

echo ""
echo "==> Release artifacts ready in $DIST_DIR:"
ls -lh "$DIST_DIR"
cat "$DIST_DIR/SHA256SUMS.txt"
