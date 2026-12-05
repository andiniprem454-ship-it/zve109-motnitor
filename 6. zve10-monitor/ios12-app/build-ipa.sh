#!/usr/bin/env bash
set -euo pipefail

APP_NAME="ZVMonitorPlus"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$SCRIPT_DIR/build"
DIST_DIR="$SCRIPT_DIR/dist"
APP_BUNDLE="$BUILD_DIR/Payload/${APP_NAME}.app"

rm -rf "$BUILD_DIR" "$DIST_DIR"
mkdir -p "$APP_BUNDLE" "$DIST_DIR"

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
CC="$(xcrun --sdk iphoneos --find clang)"

echo "==> SDK: $SDK_PATH"
echo "==> CC:  $CC"

# Generate cinema monitor PNG icons using pure Python stdlib (no Pillow required)
python3 - "$APP_BUNDLE" << 'PYEOF'
import os, sys, struct, zlib

out_dir = sys.argv[1]

def write_png(path, width, height):
    rows = []
    cx, cy = width / 2.0, height / 2.0
    for y in range(height):
        row = bytearray([0])
        for x in range(width):
            r, g, b, a = 16, 18, 24, 255
            # Outer amber frame
            in_outer = (width * 0.14 <= x <= width * 0.86) and (height * 0.24 <= y <= height * 0.76)
            in_inner = (width * 0.20 <= x <= width * 0.80) and (height * 0.30 <= y <= height * 0.70)
            if in_outer and not in_inner:
                r, g, b = 245, 166, 35
            # Center lens ring
            dist = ((x - cx) ** 2 + (y - cy) ** 2) ** 0.5
            if width * 0.12 <= dist <= width * 0.175:
                r, g, b = 245, 247, 250
            # REC red dot top-right inside frame
            rec_dist = ((x - width * 0.73) ** 2 + (y - height * 0.36) ** 2) ** 0.5
            if rec_dist <= width * 0.045:
                r, g, b = 255, 59, 48
            row.extend((r, g, b, a))
        rows.append(bytes(row))

    raw = b"".join(rows)
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)

write_png(os.path.join(out_dir, "AppIcon60x60@2x.png"), 120, 120)
write_png(os.path.join(out_dir, "AppIcon76x76@1x.png"), 76, 76)
write_png(os.path.join(out_dir, "AppIcon76x76@2x.png"), 152, 152)
PYEOF

echo "==> Compiling arm64 iOS 12.0 binary..."
"$CC" \
  -arch arm64 \
  -isysroot "$SDK_PATH" \
  -miphoneos-version-min=12.0 \
  -fobjc-arc \
  -O2 \
  -Wall \
  -Werror=implicit-function-declaration \
  -Wl,-no_fixup_chains \
  -Wl,-no_adhoc_codesign \
  -framework UIKit \
  -framework Foundation \
  -framework CoreGraphics \
  -framework CoreImage \
  -framework QuartzCore \
  -framework MobileCoreServices \
  "$SCRIPT_DIR"/Sources/*.m \
  -o "$APP_BUNDLE/$APP_NAME"

cp "$SCRIPT_DIR/Resources/Info.plist" "$APP_BUNDLE/Info.plist"
printf "APPL????" > "$APP_BUNDLE/PkgInfo"

if command -v plutil >/dev/null 2>&1; then
  plutil -convert binary1 "$APP_BUNDLE/Info.plist"
fi

echo "==> Verifying binary architecture & minOS..."
file "$APP_BUNDLE/$APP_NAME"
otool -l "$APP_BUNDLE/$APP_NAME" | grep -A4 -E "LC_VERSION_MIN_IPHONEOS|LC_BUILD_VERSION" || true

# 1. Unsigned IPA (for Sideloadly / AltStore) - strip any residual signature
rm -rf "$APP_BUNDLE/_CodeSignature"
if command -v codesign >/dev/null 2>&1; then
  codesign --remove-signature "$APP_BUNDLE/$APP_NAME" 2>/dev/null || true
fi
(
  cd "$BUILD_DIR"
  zip -qry "$DIST_DIR/${APP_NAME}-iOS12-Unsigned.ipa" Payload
)

# 2. Ad-hoc signed IPA (for Jailbroken iPad Mini 2 via Filza + AppSync Unified)
if command -v codesign >/dev/null 2>&1; then
  codesign --force --sign - --timestamp=none "$APP_BUNDLE"
fi
(
  cd "$BUILD_DIR"
  zip -qry "$DIST_DIR/${APP_NAME}-iOS12-Jailbreak.ipa" Payload
)

ls -lh "$DIST_DIR"
echo "==> Selesai! IPA siap di: $DIST_DIR"
