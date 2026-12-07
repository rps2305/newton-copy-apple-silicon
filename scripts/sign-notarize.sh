#!/bin/bash
# Signs dist/NewtonBridge.app with the hardened runtime, builds the DMG, and (optionally) notarizes and staples it.
#
#   SIGN_IDENTITY="Developer ID Application: <name> (<TEAMID>)"   required; use "-" for an ad-hoc local test (cannot be notarized)
#   NOTARY_PROFILE=<name>   optional: a notarytool keychain profile created once with
#                           xcrun notarytool store-credentials <name> --apple-id <id> --team-id <TEAMID>   (it asks for an app-specific password)
#
# Nothing here chooses an identity for you and no credentials are stored by this script.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to the signing identity (or '-' for a local ad-hoc test)}"
APP=dist/NewtonBridge.app
[ -d "$APP" ] || { echo "Build first: ./scripts/make-app.sh"; exit 1; }

# Inside-out signing, no --deep: libraries first, then the app bundle.
# Hardened runtime enforces library validation (same Team ID for app and libusb). An ad-hoc signature has no Team ID, so the hardened
# runtime would make the app crash at launch ("different Team IDs"): ad-hoc builds are signed without it.
RT="--options runtime"; TS="--timestamp"
if [ "$SIGN_IDENTITY" = "-" ]; then RT=""; TS="--timestamp=none"; fi
for lib in "$APP"/Contents/Frameworks/*.dylib; do
  codesign --force $RT $TS --sign "$SIGN_IDENTITY" "$lib"
done
codesign --force $RT $TS --entitlements scripts/NewtonBridge.entitlements --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "Signed: $(codesign -dv "$APP" 2>&1 | grep -E 'Authority|Signature|flags' | tr '\n' ' ')"

if [ "$SIGN_IDENTITY" = "-" ]; then echo "Ad-hoc signature: local test only; Gatekeeper will still ask. Not notarizable."; exit 0; fi

./scripts/make-dmg.sh
DMG=dist/NewtonBridge.dmg
codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
if [ -n "${NOTARY_PROFILE:-}" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature -v "$DMG"
else
  echo "NOTARY_PROFILE not set: signed but NOT notarized."
fi
