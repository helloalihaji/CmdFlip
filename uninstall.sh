#!/bin/zsh
set -euo pipefail

APP_NAME="CmdFlip"
BUNDLE_ID="com.alireza.cmdflip"
INSTALL_APP="$HOME/Applications/$APP_NAME.app"
PLIST_PATH="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"
USER_UID="$(id -u)"

launchctl bootout "gui/$USER_UID/$BUNDLE_ID" 2>/dev/null || true
rm -f "$PLIST_PATH"
rm -rf "$INSTALL_APP"

echo "Uninstalled $APP_NAME."
