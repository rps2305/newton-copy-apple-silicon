#!/bin/bash
# Packs dist/NewtonBridge.app into dist/NewtonBridge.dmg (unsigned/ad-hoc; notarization needs an Apple Developer ID).
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d dist/NewtonBridge.app ] || ./scripts/make-app.sh
STAGE=$(mktemp -d)
cp -R dist/NewtonBridge.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f dist/NewtonBridge.dmg
hdiutil create -volname "NewtonBridge" -srcfolder "$STAGE" -ov -format UDZO dist/NewtonBridge.dmg >/dev/null
rm -rf "$STAGE"
echo "Built dist/NewtonBridge.dmg ($(du -h dist/NewtonBridge.dmg | cut -f1))"
echo "Not notarized: on first start use right-click > Open. The GPL adapter firmware is NOT included."
