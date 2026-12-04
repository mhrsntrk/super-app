#!/bin/zsh
# Build "Super App.app" and optionally install it to /Applications.
set -euo pipefail
cd "${0:A:h}"

# Signing identity from .env.notary (gitignored; see .env.notary.example). Use the same
# Developer ID as release.sh so dev and release builds share one Accessibility grant.
# Without it the app is signed ad-hoc (fine for CI and trying it out).
[[ -f .env.notary ]] && { set -a; . ./.env.notary; set +a; }
SIGN_ID="${SIGN_ID:--}"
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
  rm -rf /Applications/Swipes.app "/Applications/Super App.app"
  rm -rf "$HOME/Applications/Super App.app" "$HOME/Applications/Swipes.app"   # older installs lived here
  cp -R "$APP" /Applications/
  echo "Installed /Applications/Super App.app"
fi
