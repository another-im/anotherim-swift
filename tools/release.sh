#!/bin/bash
# release.sh VERSION: the whole release from this checkout at HEAD, as
# project.yml's MARKETING_VERSION / CURRENT_PROJECT_VERSION have it:
#   1. iOS archive (gmake archive) -> App Store Connect (TestFlight);
#   2. Mac Catalyst archive -> App Store Connect (the Mac App Store build);
#   3. the same archive exported for Developer ID -> tools/mac-dmg.sh ->
#      a notarised, stapled dmg and SHA256SUMS in $OUT (default ~/sign/swift-VERSION).
# Needs: an App Store Connect API key with the App Manager or Admin role
# (ASC_KEY = the .p8 file, ASC_KEY_ID, ASC_ISSUER), a "Developer ID
# Application" certificate in the login keychain (DEVID_IDENTITY), and two
# Mac Catalyst Developer ID provisioning profiles installed (type
# MAC_CATALYST_APP_DIRECT, for im.narayana.anotherim.ios and
# im.narayana.anotherim.ios.NotificationService): DEVID_APP_PROFILE and
# DEVID_NSE_PROFILE, their UUIDs or names. SKIP_IOS=1 / SKIP_MAC=1 /
# SKIP_DMG=1 leave a step out. Logs go to build/release-*.log.
set -uo pipefail
VER=${1:?usage: tools/release.sh VERSION}
cd "$(dirname "$0")/.." || exit 1
TEAM_ID=${TEAM_ID:-K78H7BT98L}
ASC_KEY=${ASC_KEY:-$HOME/private_keys/AuthKey_567C4ZF65F.p8}
ASC_KEY_ID=${ASC_KEY_ID:-567C4ZF65F}
ASC_ISSUER=${ASC_ISSUER:-fea6122d-dd0d-41dc-99fa-b1afd1c91334}
DEVID_APP_PROFILE=${DEVID_APP_PROFILE:-57f2bdd4-f470-4b66-b7a7-5103a8e1d033}
DEVID_NSE_PROFILE=${DEVID_NSE_PROFILE:-64c194a4-4e12-4c1c-8d85-065c89528445}
OUT=${OUT:-$HOME/sign/swift-$VER}
export ASC_KEY ASC_KEY_ID ASC_ISSUER
K=(-allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER")
step() { echo "== $1: $2"; [ "$2" = 0 ] || FAILED=1; }
FAILED=0
mkdir -p build
cat > build/ExportOptions-asc.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>upload</string>
	<key>signingStyle</key><string>automatic</string>
	<key>teamID</key><string>$TEAM_ID</string>
	<key>uploadSymbols</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
cat > build/ExportOptions-devid.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>method</key><string>developer-id</string>
	<key>signingStyle</key><string>manual</string>
	<key>teamID</key><string>$TEAM_ID</string>
	<key>signingCertificate</key><string>Developer ID Application</string>
	<key>provisioningProfiles</key><dict>
		<key>im.narayana.anotherim.ios</key><string>$DEVID_APP_PROFILE</string>
		<key>im.narayana.anotherim.ios.NotificationService</key><string>$DEVID_NSE_PROFILE</string>
	</dict>
</dict></plist>
PLIST
if [ -z "${SKIP_IOS:-}" ]; then
	rm -rf build/AnotherIM.xcarchive build/export
	nice -n 5 gmake archive > build/release-ios-archive.log 2>&1; step ios-archive $?
	/usr/libexec/PlistBuddy -c 'Print ApplicationProperties:CFBundleShortVersionString' -c 'Print ApplicationProperties:CFBundleVersion' build/AnotherIM.xcarchive/Info.plist
	xcodebuild -exportArchive -archivePath build/AnotherIM.xcarchive -exportPath build/export -exportOptionsPlist build/ExportOptions-asc.plist "${K[@]}" > build/release-ios-upload.log 2>&1; step ios-upload $?
	grep -E 'Upload succeeded|EXPORT FAILED|error:' build/release-ios-upload.log | head -4
fi
if [ -z "${SKIP_MAC:-}" ] || [ -z "${SKIP_DMG:-}" ]; then
	gmake project > /dev/null 2>&1; rm -rf build/AnotherIM-mac.xcarchive build/export-mac build/export-mac-asc
	nice -n 5 xcodebuild -project AnotherIM.xcodeproj -scheme AnotherIM -configuration Release -destination 'generic/platform=macOS,variant=Mac Catalyst' -derivedDataPath build/DerivedData-rel -archivePath build/AnotherIM-mac.xcarchive "${K[@]}" archive > build/release-mac-archive.log 2>&1; step mac-archive $?
	grep -E 'error:' build/release-mac-archive.log | sort -u | head -3
fi
if [ -z "${SKIP_MAC:-}" ]; then
	xcodebuild -exportArchive -archivePath build/AnotherIM-mac.xcarchive -exportPath build/export-mac-asc -exportOptionsPlist build/ExportOptions-asc.plist "${K[@]}" > build/release-mac-upload.log 2>&1; step mac-appstore-upload $?
	grep -E 'Upload succeeded|EXPORT FAILED|error:' build/release-mac-upload.log | head -4
fi
if [ -z "${SKIP_DMG:-}" ]; then
	xcodebuild -exportArchive -archivePath build/AnotherIM-mac.xcarchive -exportPath build/export-mac -exportOptionsPlist build/ExportOptions-devid.plist > build/release-mac-devid.log 2>&1; step mac-devid-export $?
	rm -rf "$OUT"; tools/mac-dmg.sh "$PWD/build/export-mac/AnotherIM.app" "$OUT" "$VER" > build/release-mac-dmg.log 2>&1; step dmg $?
	grep -E 'status: |source=' build/release-mac-dmg.log | head -4; tail -1 build/release-mac-dmg.log
fi
exit $FAILED
