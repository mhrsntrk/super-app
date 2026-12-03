#!/bin/zsh
# Build a Developer ID signed, notarized and stapled "Super App.dmg" for other Macs.
# Credentials: the same App Store Connect API key as Velum (APPLE_API_KEY, APPLE_API_ISSUER),
# read from ~/Developer/velum/apps/desktop/.env.notary unless already in the environment.
set -euo pipefail
cd "${0:A:h}"

if [[ -z "${APPLE_API_KEY:-}" ]]; then
  set -a; . ~/Developer/velum/apps/desktop/.env.notary; set +a
fi
# Two Developer ID certs share one name, so pin the newer one by SHA-1.
DEV_ID="${DEV_ID:-804BEAED84E62E3830887FA312E8323C926BC283}"
KEY="$HOME/.appstoreconnect/private_keys/AuthKey_${APPLE_API_KEY}.p8"
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
APP="build/Super App.app"
DMG="releases/Super-App-${VERSION}.dmg"; mkdir -p releases

notarize() {
  xcrun notarytool submit "$1" --key "$KEY" --key-id "$APPLE_API_KEY" --issuer "$APPLE_API_ISSUER" --wait --timeout 30m
}

echo "== build and sign (Developer ID, hardened runtime, timestamp)"
SIGN_ID="$DEV_ID" ./build.sh >/dev/null
codesign --force --options runtime --timestamp --sign "$DEV_ID" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "== notarize app"
ditto -c -k --keepParent "$APP" build/SuperApp-notarize.zip
notarize build/SuperApp-notarize.zip
xcrun stapler staple "$APP"
rm build/SuperApp-notarize.zip

echo "== dmg (custom install window)"
swift tools/make-dmg-background.swift . "$VERSION" >/dev/null
[[ -x build/.venv/bin/dmgbuild ]] || { python3 -m venv build/.venv && build/.venv/bin/pip install -q dmgbuild; }
rm -f "$DMG"
build/.venv/bin/dmgbuild -s tools/dmg-settings.py -D app="$APP" -D background=Resources/dmg-background.tiff "Super App" "$DMG"
codesign --force --timestamp --sign "$DEV_ID" "$DMG"

echo "== notarize dmg"
notarize "$DMG"
xcrun stapler staple "$DMG"

echo "== verify"
spctl -a -vvv -t exec "$APP"
spctl -a -vvv -t install "$DMG"
xcrun stapler validate "$DMG"
ls -l "$DMG"
