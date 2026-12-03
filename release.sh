#!/bin/zsh
# Build a Developer ID signed, notarized and stapled "Super App.dmg", and publish it as a
# GitHub release (pass --no-publish to skip). Credentials come from .env.notary (gitignored;
# see .env.notary.example): DEV_ID, APPLE_API_KEY, APPLE_API_ISSUER.
set -euo pipefail
cd "${0:A:h}"

[[ -f .env.notary ]] && { set -a; . ./.env.notary; set +a; }
: "${DEV_ID:?set DEV_ID (Developer ID SHA-1) in .env.notary}"
: "${APPLE_API_KEY:?set APPLE_API_KEY in .env.notary}"
: "${APPLE_API_ISSUER:?set APPLE_API_ISSUER in .env.notary}"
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

if [[ "${1:-}" != "--no-publish" ]]; then
  echo "== GitHub release v$VERSION"
  NOTES="${RELEASE_NOTES:-Super App $VERSION. Signed with Developer ID and notarized by Apple.}"
  if gh release view "v$VERSION" >/dev/null 2>&1; then
    gh release upload "v$VERSION" "$DMG" --clobber
  else
    gh release create "v$VERSION" "$DMG" --title "Super App $VERSION" --notes "$NOTES"
  fi
fi
