#!/usr/bin/env bash
set -euo pipefail

# Prefer full Xcode toolchain when installed (CommandLineTools lacks SwiftUIMacros for @State in macOS 27+ SDKs).
# When using standalone CommandLineTools without Xcode, pin to the macOS 26.5 SDK if available (override via SDKROOT).
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    CURRENT_DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
    if [ "${CURRENT_DEV_DIR}" = "/Library/Developer/CommandLineTools" ]; then
        echo "Using Xcode toolchain (/Applications/Xcode.app/Contents/Developer) for SwiftUI macro plugins..."
        export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    fi
elif [ -z "${SDKROOT:-}" ] && PINNED_SDK="$(xcrun --sdk macosx26.5 --show-sdk-path 2>/dev/null)"; then
    export SDKROOT="${PINNED_SDK}"
fi

APP_NAME="${APP_NAME:-clAIppy}"
DISPLAY_NAME="${DISPLAY_NAME:-cl(AI)ppy}"
BUNDLE_ID="${BUNDLE_ID:-com.yevvinogradov.claippy}"
VERSION="${VERSION:-1.2.0}"
BUILD_NUMBER="${BUILD_NUMBER:-3}"
ARCH="${ARCH:-$(uname -m)}"
ICON_SOURCE="${ICON_SOURCE:-Assets/AppIcon.png}"
DMG_NAME="${APP_NAME}.dmg"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "${WORK_DIR}"' EXIT

DMG_STAGING="${WORK_DIR}/dmg"
APP_BUNDLE="${DMG_STAGING}/${APP_NAME}.app"

echo "Building ${APP_NAME} (${VERSION}) in release mode for ${ARCH}..."
if [ "${ARCH}" = "universal" ]; then
    swift build -c release --arch arm64 --arch x86_64
    BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
else
    swift build -c release --arch "${ARCH}"
    BIN_DIR="$(swift build -c release --arch "${ARCH}" --show-bin-path)"
fi

BINARY_PATH="${BIN_DIR}/${APP_NAME}"
if [ ! -f "${BINARY_PATH}" ]; then
    echo "Error: Built binary not found at ${BINARY_PATH}" >&2
    exit 1
fi

echo "Creating ${APP_NAME}.app bundle..."
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${BINARY_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

ICON_PLIST_ENTRY=""
if [ -f "${ICON_SOURCE}" ]; then
    echo "Generating AppIcon.icns from ${ICON_SOURCE}..."
    ICONSET_DIR="${WORK_DIR}/AppIcon.iconset"
    mkdir -p "${ICONSET_DIR}"

    for size in 16 32 128 256 512; do
        sips -s format png -z "${size}" "${size}" "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_${size}x${size}.png" >/dev/null
        double=$((size * 2))
        sips -s format png -z "${double}" "${double}" "${ICON_SOURCE}" --out "${ICONSET_DIR}/icon_${size}x${size}@2x.png" >/dev/null
    done

    iconutil -c icns "${ICONSET_DIR}" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
    ICON_PLIST_ENTRY=$'    <key>CFBundleIconFile</key>\n    <string>AppIcon</string>'
fi

cat <<EOF > "${APP_BUNDLE}/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDisplayName</key>
    <string>${DISPLAY_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
${ICON_PLIST_ENTRY}
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>cl(AI)ppy uses your microphone locally for push-to-talk voice brain-dumps and reminder extraction.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>cl(AI)ppy transcribes voice brain-dumps on-device to organize thoughts and extract todos.</string>
    <key>NSRemindersUsageDescription</key>
    <string>cl(AI)ppy can optionally export your accepted todos to Apple Reminders when you click Send to Reminders.</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>cl(AI)ppy can optionally export your accepted todos to Apple Reminders when you click Send to Reminders.</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "${SIGN_IDENTITY}" ]; then
    DETECTED_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/clAIppy|Developer ID Application|Apple Development/ {print $2; exit}' || true)"
    if [ -n "${DETECTED_ID}" ]; then
        SIGN_IDENTITY="${DETECTED_ID}"
    else
        SIGN_IDENTITY="-"
    fi
fi

echo "Signing ${APP_NAME}.app with identity '${SIGN_IDENTITY}'..."
codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"

echo "Creating ${DMG_NAME}..."
ln -s /Applications "${DMG_STAGING}/Applications"
rm -f "${DMG_NAME}"
hdiutil create \
    -volname "${DISPLAY_NAME}" \
    -srcfolder "${DMG_STAGING}" \
    -ov \
    -format UDZO \
    "${DMG_NAME}"

echo "Done! Created ${DMG_NAME}."
echo "Tip: Drag ${APP_NAME}.app into Applications, then enable 'Launch at Login' from the popover."
