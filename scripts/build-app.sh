#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MacDiskCleaner"
BUNDLE_ID="com.lyildiz.MacDiskCleaner"
BUILD_DIR="$PROJECT_DIR/.build/release"
APP_BUNDLE="$PROJECT_DIR/dist/$APP_NAME.app"
INSTALL_APP="/Applications/$APP_NAME.app"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
LAUNCH_AGENT_PLIST="$LAUNCH_AGENTS_DIR/${BUNDLE_ID}.plist"
# APP_VERSION and APP_BUILD can be set from outside (the release workflow does this).
APP_VERSION="${APP_VERSION:-1.2.0}"
APP_BUILD="${APP_BUILD:-2}"

# --bundle-only: only build dist/MacDiskCleaner.app (no install, no LaunchAgent).
# --universal:   build one app that runs on both Apple Silicon and Intel Macs.
BUNDLE_ONLY=false
UNIVERSAL=false
for arg in "$@"; do
    case "$arg" in
        --bundle-only) BUNDLE_ONLY=true ;;
        --universal) UNIVERSAL=true ;;
    esac
done

cd "$PROJECT_DIR"
if [ "$UNIVERSAL" = true ]; then
    swift build -c release --arch arm64 --arch x86_64
    BUILD_DIR="$PROJECT_DIR/.build/apple/Products/Release"
    [ -d "$BUILD_DIR" ] || BUILD_DIR="$PROJECT_DIR/.build/out/Products/Release"
else
    swift build -c release
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"
cp "$PROJECT_DIR/Assets/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Mac Disk Cleaner</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Mac Disk Cleaner</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

if [ "$BUNDLE_ONLY" = true ]; then
    echo "App bundle created at: $APP_BUNDLE"
    exit 0
fi

TARGET_EXEC="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
if [ -w "/Applications" ]; then
    rm -rf "$INSTALL_APP"
    cp -R "$APP_BUNDLE" "$INSTALL_APP"
    codesign --force --deep --sign - "$INSTALL_APP" >/dev/null 2>&1 || true
    TARGET_EXEC="$INSTALL_APP/Contents/MacOS/$APP_NAME"
    echo "Installed to: $INSTALL_APP"
fi

mkdir -p "$LAUNCH_AGENTS_DIR"
cat > "$LAUNCH_AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${BUNDLE_ID}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${TARGET_EXEC}</string>
        <string>--login-startup</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
EOF

echo "LaunchAgent registered at: $LAUNCH_AGENT_PLIST"
echo "App bundle created at: $APP_BUNDLE"
