#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="MicMute"
BUNDLE_DIR="$SCRIPT_DIR/${APP_NAME}.app"
MACOS_DIR="$BUNDLE_DIR/Contents/MacOS"

INSTALL=false
RUN=false

for arg in "$@"; do
    case "$arg" in
        --install) INSTALL=true ;;
        --run) RUN=true ;;
        -h|--help)
            echo "Usage: ./build.sh [--install] [--run]"
            echo "  --install   Copy ${APP_NAME}.app to /Applications"
            echo "  --run       Launch ${APP_NAME}.app after building"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR"

echo "Compiling ${APP_NAME}..."
swiftc \
    -O \
    -framework AppKit \
    -framework CoreAudio \
    -framework AudioToolbox \
    "$SCRIPT_DIR/Sources/AudioController.swift" \
    "$SCRIPT_DIR/Sources/AppDelegate.swift" \
    "$SCRIPT_DIR/Sources/main.swift" \
    -o "$MACOS_DIR/$APP_NAME"

cat > "$BUNDLE_DIR/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MicMute</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.micmute</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MicMute</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "Ad-hoc signing ${APP_NAME}.app..."
codesign --force --deep --sign - "$BUNDLE_DIR"

echo "Built: $BUNDLE_DIR"

if $INSTALL; then
    echo "Installing to /Applications/${APP_NAME}.app..."
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$BUNDLE_DIR" "/Applications/${APP_NAME}.app"
    BUNDLE_DIR="/Applications/${APP_NAME}.app"
fi

if $RUN; then
    echo "Launching $BUNDLE_DIR..."
    open "$BUNDLE_DIR"
fi
