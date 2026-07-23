#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-0.1.0}"
PRODUCT="MemoryGuard"
APP_NAME="Memory Guard.app"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/$APP_NAME"
DMG_PATH="$DIST_DIR/MemoryGuard-$VERSION.dmg"
ZIP_PATH="$DIST_DIR/MemoryGuard-$VERSION-macOS.zip"
PKG_PATH="$DIST_DIR/MemoryGuard-$VERSION.pkg"
CHECKSUM_PATH="$DIST_DIR/MemoryGuard-$VERSION-SHA256SUMS.txt"
INSTALLER_DIR="$DIST_DIR/Memory Guard Installer"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
  echo "Version must look like 1.2.3 or 1.2.3-beta.1" >&2
  exit 2
fi

cd "$ROOT_DIR"
rm -rf "$APP_DIR" "$DMG_PATH" "$ZIP_PATH" "$PKG_PATH" "$CHECKSUM_PATH" "$INSTALLER_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

swift build -c release --product "$PRODUCT"
cp ".build/release/$PRODUCT" "$APP_DIR/Contents/MacOS/$PRODUCT"
sed "s/__VERSION__/$VERSION/g" packaging/Info.plist > "$APP_DIR/Contents/Info.plist"
chmod 755 "$APP_DIR/Contents/MacOS/$PRODUCT"

# Ad-hoc signing makes the local artifact structurally valid without claiming
# Apple Developer identity, notarization, or Gatekeeper distribution status.
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

# Build a real Installer package that places the app in /Applications.
pkgbuild --component "$APP_DIR" \
  --install-location /Applications \
  --identifier com.sooneocean.MemoryGuard \
  --version "$VERSION" \
  "$PKG_PATH" >/dev/null

ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"
mkdir -p "$INSTALLER_DIR"
cp "$PKG_PATH" "$INSTALLER_DIR/"
hdiutil create -volname "Memory Guard Installer $VERSION" -srcfolder "$INSTALLER_DIR" \
  -ov -format UDZO "$DMG_PATH" >/dev/null

(
  cd "$DIST_DIR"
  shasum -a 256 "$(basename "$PKG_PATH")" "$(basename "$DMG_PATH")" "$(basename "$ZIP_PATH")"
) > "$CHECKSUM_PATH"

echo "Created:"
echo "  $APP_DIR"
echo "  $ZIP_PATH"
echo "  $PKG_PATH"
echo "  $DMG_PATH"
echo "  $CHECKSUM_PATH"
