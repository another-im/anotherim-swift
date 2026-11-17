#!/bin/bash
# mac-dmg.sh APP OUTDIR VERSION: notarise and staple APP (the Developer ID
# export of the Mac Catalyst archive), wrap it in a signed, notarised, stapled
# dmg named another-im-swift-VERSION-aarch64.dmg, and print its sha256.
# Notarised with an App Store Connect API key: ASC_KEY (the .p8), ASC_KEY_ID
# and ASC_ISSUER, defaulting to the team key used for 1.3.0. The dmg is
# signed by DEVID_IDENTITY, the Developer ID Application certificate's name.
set -euo pipefail
APP=$1; OUT=$2; VER=$3
ID=${DEVID_IDENTITY:-"Developer ID Application: Narayana OU (K78H7BT98L)"}
ASC_KEY=${ASC_KEY:-$HOME/private_keys/AuthKey_567C4ZF65F.p8}
ASC_KEY_ID=${ASC_KEY_ID:-567C4ZF65F}
ASC_ISSUER=${ASC_ISSUER:-fea6122d-dd0d-41dc-99fa-b1afd1c91334}
mkdir -p "$OUT"; cd "$OUT"
rm -rf "another.im Swift.app" dmg-src app.zip
ditto "$APP" "another.im Swift.app"
ditto -c -k --keepParent "another.im Swift.app" app.zip
xcrun notarytool submit app.zip --key "$ASC_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER" --wait | tee notary-app.txt
grep -q 'status: Accepted' notary-app.txt
xcrun stapler staple "another.im Swift.app"
spctl -a -vvv -t exec "another.im Swift.app"
mkdir dmg-src; ditto "another.im Swift.app" "dmg-src/another.im Swift.app"; ln -s /Applications dmg-src/Applications
DMG=another-im-swift-$VER-aarch64.dmg
hdiutil create -volname "another.im Swift" -srcfolder dmg-src -ov -format UDZO "$DMG" >/dev/null
codesign --force --timestamp --sign "$ID" "$DMG"
xcrun notarytool submit "$DMG" --key "$ASC_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER" --wait | tee notary-dmg.txt
grep -q 'status: Accepted' notary-dmg.txt
xcrun stapler staple "$DMG"
spctl -a -vvv -t open --context context:primary-signature "$DMG"
shasum -a 256 "$DMG" | tee SHA256SUMS
