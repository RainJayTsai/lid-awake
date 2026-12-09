#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"

APP=build/LidAwake.app
DEST="$HOME/Applications/LidAwake.app"
AGENT="$HOME/Library/LaunchAgents/local.lidawake.plist"

rm -rf build
mkdir -p "$APP/Contents/MacOS"
cp Info.plist "$APP/Contents/Info.plist"
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macos14 \
  Sources/LidAwake.swift -o "$APP/Contents/MacOS/LidAwake"
codesign --force --sign - "$APP"

[[ "${1:-}" == "install" ]] || { echo "built $APP"; exit 0; }

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
launchctl bootout "gui/$UID/local.lidawake" 2>/dev/null || true
rm -rf "$DEST"
cp -R "$APP" "$DEST"

cat > "$AGENT" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>local.lidawake</string>
    <key>ProgramArguments</key>
    <array>
        <string>$DEST/Contents/MacOS/LidAwake</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>ProcessType</key>
    <string>Interactive</string>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$UID" "$AGENT"
echo "installed $DEST and started it"
