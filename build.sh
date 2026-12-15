#!/bin/bash
# Builds T1Driver.app. Pass --install to copy it to ~/Applications and (re)launch it.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/T1Driver.app
BUNDLE_ID=local.T1Driver

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
for arch in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" Sources/*.swift -o "build/T1Driver-$arch"
done
lipo -create build/T1Driver-arm64 build/T1Driver-x86_64 -output "$APP/Contents/MacOS/T1Driver"
rm build/T1Driver-arm64 build/T1Driver-x86_64

# Ad-hoc signature with a requirement that only checks the bundle ID, so the
# Input Monitoring and Accessibility permissions survive rebuilds.
codesign --force --sign - --identifier "$BUNDLE_ID" \
    --requirements "=designated => identifier \"$BUNDLE_ID\"" "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    DEST="$HOME/Applications/T1Driver.app"
    pkill -x T1Driver 2>/dev/null && sleep 1 || true
    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    open "$DEST"
    echo "Installed and launched $DEST"
fi
