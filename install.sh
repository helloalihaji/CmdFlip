#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
APP_NAME="CmdFlip"
BUNDLE_ID="com.alireza.cmdflip"
BUILD_APP="$SCRIPT_DIR/build/$APP_NAME.app"
INSTALL_DIR="$HOME/Applications"
INSTALL_APP="$INSTALL_DIR/$APP_NAME.app"
LAUNCH_AGENTS_DIR="$HOME/Library/LaunchAgents"
PLIST_PATH="$LAUNCH_AGENTS_DIR/$BUNDLE_ID.plist"
USER_UID="$(id -u)"

if [[ ! -d "$SCRIPT_DIR/node_modules/cuelume" ]]; then
    (cd "$SCRIPT_DIR" && npm install cuelume)
fi
node "$SCRIPT_DIR/scripts/render-cuelume.mjs"

rm -rf "$BUILD_APP"
mkdir -p "$BUILD_APP/Contents/MacOS" "$BUILD_APP/Contents/Resources/Sounds"

swiftc \
    -O \
    -swift-version 6 \
    -parse-as-library \
    -framework AVFAudio \
    -framework AppKit \
    -framework ApplicationServices \
    -framework Carbon \
    -framework CoreGraphics \
    -framework QuartzCore \
    "$SCRIPT_DIR/Sources/"*.swift \
    -o "$BUILD_APP/Contents/MacOS/$APP_NAME"

cp "$SCRIPT_DIR/Resources/Info.plist" "$BUILD_APP/Contents/Info.plist"
cp "$SCRIPT_DIR/Resources/Sounds/"*.wav "$BUILD_APP/Contents/Resources/Sounds/"
codesign --force --deep --identifier "$BUNDLE_ID" --sign - "$BUILD_APP"

mkdir -p "$INSTALL_DIR" "$LAUNCH_AGENTS_DIR"
launchctl bootout "gui/$USER_UID/$BUNDLE_ID" 2>/dev/null || true

rm -rf "$INSTALL_APP"
cp -R "$BUILD_APP" "$INSTALL_APP"
tccutil reset Accessibility "$BUNDLE_ID" 2>/dev/null || true

cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>$BUNDLE_ID</string>
    <key>ProgramArguments</key>
    <array>
        <string>$INSTALL_APP/Contents/MacOS/$APP_NAME</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
PLIST

launchctl bootstrap "gui/$USER_UID" "$PLIST_PATH"
launchctl kickstart -k "gui/$USER_UID/$BUNDLE_ID"

echo "Installed and started $APP_NAME ($BUNDLE_ID) with Cuelume interaction sounds."
