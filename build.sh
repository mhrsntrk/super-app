#!/bin/zsh
# Build "Super App.app" and optionally install it to ~/Applications.
set -euo pipefail
cd "${0:A:h}"

# Developer ID (same as release.sh) so dev and release builds share one designated
# requirement and one Accessibility grant.
# Override with SIGN_ID=- for ad-hoc.
SIGN_ID="${SIGN_ID:-804BEAED84E62E3830887FA312E8323C926BC283}"   # Developer ID, same as releases
APP="build/Super App.app"

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns Resources/MenuIcon*.png "$APP/Contents/Resources/"
swiftc -O \
  -import-objc-header Sources/MultitouchSupport.h \
  -F /System/Library/PrivateFrameworks -framework MultitouchSupport \
  Sources/*.swift -o "$APP/Contents/MacOS/SuperApp"
codesign --force --options runtime --sign "$SIGN_ID" "$APP"

if [[ "${1:-}" == "install" ]]; then
  pkill -x SuperApp 2>/dev/null || true
  pkill -x Swipes 2>/dev/null || true
  rm -rf ~/Applications/Swipes.app "$HOME/Applications/Super App.app"
  mkdir -p ~/Applications
  cp -R "$APP" ~/Applications/
  echo "Installed ~/Applications/Super App.app"
fi
