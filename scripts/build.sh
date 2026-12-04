#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="${STICKY_APP_NAME:-Sticky Boards}"
BUNDLE_ID="${STICKY_BUNDLE_ID:-io.github.stickyboards.app}"
VERSION="${STICKY_VERSION:-0.3.0-beta.1}"
BUILD_NUMBER="${STICKY_BUILD:-3}"
SIGN_IDENTITY="${STICKY_SIGN_IDENTITY:--}"

/usr/bin/swift build --package-path "$PROJECT_ROOT" -c release --product OutputSticky
BIN_DIR="$(/usr/bin/swift build --package-path "$PROJECT_ROOT" -c release --show-bin-path)"
STAGING_DIR="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/sticky-boards-build.XXXXXX")"
trap '/bin/rm -rf "$STAGING_DIR"' EXIT
APP_DIR="$STAGING_DIR/${APP_NAME}.app"
/bin/mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
/bin/cp "$BIN_DIR/OutputSticky" "$APP_DIR/Contents/MacOS/OutputSticky"
/usr/bin/python3 - "$APP_DIR" "$APP_NAME" "$BUNDLE_ID" "$VERSION" "$BUILD_NUMBER" <<'PY'
import plistlib, pathlib, sys
app = pathlib.Path(sys.argv[1])
app_name, bundle_id, version, build_number = sys.argv[2:6]
info = {
    'CFBundleName': app_name,
    'CFBundleDisplayName': app_name,
    'CFBundleIdentifier': bundle_id,
    'CFBundleExecutable': 'OutputSticky',
    'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': version,
    'CFBundleVersion': build_number,
    'CFBundleDevelopmentRegion': 'en',
    'CFBundleLocalizations': ['en', 'zh_CN'],
    'LSMinimumSystemVersion': '13.0',
    'LSUIElement': True,
    'NSHighResolutionCapable': True,
    'NSAppTransportSecurity': {'NSAllowsLocalNetworking': True},
    'NSCalendarsFullAccessUsageDescription': 'Optional calendar sync reads upcoming events, writes tasks to your selected macOS calendar.',
    'NSCalendarsUsageDescription': 'Optional calendar sync reads upcoming events, writes tasks to your selected macOS calendar.',
    'CFBundleIconFile': 'Sticky.icns'
}
with (app/'Contents/Info.plist').open('wb') as out:
    plistlib.dump(info, out)
PY
/usr/bin/swift "$PROJECT_ROOT/scripts/make-icon.swift" "$STAGING_DIR/Sticky.iconset"
/usr/bin/iconutil -c icns "$STAGING_DIR/Sticky.iconset" -o "$APP_DIR/Contents/Resources/Sticky.icns"
/bin/cp "$PROJECT_ROOT/Resources/MonetCliffWalk.jpg" "$APP_DIR/Contents/Resources/MonetCliffWalk.jpg"
/bin/cp "$PROJECT_ROOT/Resources/ArtworkCredits.md" "$APP_DIR/Contents/Resources/ArtworkCredits.md"
/usr/bin/xattr -dr com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true
/usr/bin/xattr -dr com.apple.ResourceFork "$APP_DIR" 2>/dev/null || true
/usr/bin/codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
/usr/bin/codesign --verify --strict "$APP_DIR"
/bin/mkdir -p "$PROJECT_ROOT/dist.noindex"
/bin/rm -rf "$PROJECT_ROOT/dist.noindex/${APP_NAME}.app"
/usr/bin/ditto --norsrc --noextattr "$APP_DIR" "$PROJECT_ROOT/dist.noindex/${APP_NAME}.app"
echo "Built: $PROJECT_ROOT/dist.noindex/${APP_NAME}.app"
