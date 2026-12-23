#!/bin/zsh
# Builds, signs, notarises and publishes a release on GitHub, entirely on this Mac.
#
# Run it from a clean, up-to-date checkout of main after bumping
# MARKETING_VERSION in project.yml (year.month.n). It uploads Hither.dmg,
# which the README and website link to as releases/latest/download/Hither.dmg,
# and Hither.zip, which Sparkle downloads for updates. The disk image is the
# standard kind, as Gloaming's and SpectraSpace's are: Hither on the left, an
# Applications shortcut on the right, an arrow between them.
#
# The app and its hither-bt helper are signed with the Developer ID
# certificate in the login Keychain and notarised by Apple, so they open
# without a Gatekeeper warning. Notarisation uses the App Store Connect API
# key in private_keys/ (git ignores that folder; same key as Gloaming).
#
# Automatic updates (Sparkle, as in Gloaming): the release also carries
# appcast.xml, which installed copies read from
# releases/latest/download/appcast.xml. The zip is signed for Sparkle with
# the EdDSA key in the login Keychain (generate_keys --account hither); its
# public half is SUPublicEDKey in project.yml. Keep a backup of that key:
# without it, installed copies can't be updated.
#
# Usage: scripts/release.sh ["What changed"]
#        scripts/release.sh --build-only     sign + notarise into scratch/release, no publish
set -euo pipefail
cd ${0:A:h:h}
REPO=wwarby/hither
TEAM=57KPKGV2SY
SIGNING_IDENTITY="Developer ID Application: William Warby ($TEAM)"
API_KEY_ID=H4THVVDRTA
API_ISSUER=69a6de6e-53e0-47e3-e053-5b8c7c11a4d1
API_KEY_PATH="$PWD/private_keys/AuthKey_$API_KEY_ID.p8"
VERSION=$(sed -nE 's/^ *MARKETING_VERSION: *"?([0-9.]+)"?.*/\1/p' project.yml | head -1)
TAG="v$VERSION"
BUILD_ONLY=0
NOTES=""
if [[ ${1:-} == --build-only ]]; then BUILD_ONLY=1; else NOTES=${1:-}; fi
OUT=$PWD/scratch/release

step() { print "\n==> $*" }
notarise() {  # file
  xcrun notarytool submit $1 --key $API_KEY_PATH --key-id $API_KEY_ID --issuer $API_ISSUER --wait \
    | tee $OUT/notary.log
  grep -q "status: Accepted" $OUT/notary.log
}

step "Preflight ($VERSION)"
[[ $VERSION =~ '^[0-9]{4}\.[0-9]{1,2}\.[0-9]+$' ]] || { echo "MARKETING_VERSION '$VERSION' isn't year.month.n" >&2; exit 1; }
grep -q SPARKLE_PUBLIC_KEY_PLACEHOLDER project.yml && { echo "Set SUPublicEDKey in project.yml first (generate_keys --account hither)." >&2; exit 1; }
if [[ $BUILD_ONLY == 0 ]]; then
  [[ -z $(git status --porcelain) ]] || { echo "Commit or stash your changes first." >&2; exit 1; }
  git fetch -q origin main
  [[ $(git rev-parse HEAD) == $(git rev-parse origin/main) ]] \
    || { echo "Check out main and pull, so the release is built from what's on GitHub." >&2; exit 1; }
  if gh release view $TAG --repo $REPO >/dev/null 2>&1; then
    echo "$TAG is already released. Bump MARKETING_VERSION in project.yml first." >&2; exit 1
  fi
fi
security find-identity -v -p codesigning | grep -q "$SIGNING_IDENTITY" \
  || { echo "The certificate \"$SIGNING_IDENTITY\" isn't in the Keychain." >&2; exit 1; }
[[ -f $API_KEY_PATH ]] || { echo "The notarisation key $API_KEY_PATH is missing." >&2; exit 1; }
FREE_GB=$(df -g /System/Volumes/Data | awk 'NR == 2 {print $4}')
(( FREE_GB >= 30 )) || { echo "Only ${FREE_GB} GB free; stopping (needs 30)." >&2; exit 1; }

# Fresh output folder each run; scripts/clean.sh removes it afterwards.
[[ -e $OUT ]] && { echo "$OUT exists from an earlier run; run scripts/clean.sh --apply first." >&2; exit 1; }
mkdir -p $OUT
# UTC timestamp: only ever goes up, unlike a commit count that squash-merging can shrink.
BUILD=$(date -u +%Y%m%d%H%M)

step "Translations"
scripts/translations.py check

step "Unit tests"
(cd Core && swift test --scratch-path $PWD/../scratch/core-build)

step "Archive $VERSION ($BUILD)"
xcodegen generate --quiet
xcodebuild -project Hither.xcodeproj -scheme Hither -configuration Release \
  -derivedDataPath scratch/DerivedData -archivePath $OUT/Hither.xcarchive \
  CURRENT_PROJECT_VERSION=$BUILD archive -quiet

step "Export with Developer ID"
cat > $OUT/ExportOptions.plist <<EOP
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>manual</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
</dict></plist>
EOP
xcodebuild -exportArchive -archivePath $OUT/Hither.xcarchive -exportPath $OUT/export \
  -exportOptionsPlist $OUT/ExportOptions.plist -quiet
APP=$OUT/export/Hither.app
codesign --verify --deep --strict --verbose=2 $APP
for bin in $APP/Contents/MacOS/Hither $APP/Contents/MacOS/hither-bt; do
  info=$(codesign -dv $bin 2>&1)
  [[ $info == *'(runtime)'* ]] || { echo "hardened runtime missing on $bin" >&2; exit 1; }
  [[ $info == *"TeamIdentifier=$TEAM"* ]] || { echo "wrong team on $bin" >&2; exit 1; }
done
plutil -extract LSUIElement raw $APP/Contents/Info.plist | grep -q true || { echo "LSUIElement missing" >&2; exit 1; }

step "Notarise and staple the app"
ditto -c -k --keepParent $APP $OUT/Hither-notarise.zip
notarise $OUT/Hither-notarise.zip
xcrun stapler staple $APP
spctl --assess --type execute --verbose $APP

step "Zip the stapled app (for Sparkle updates)"
ditto -c -k --sequesterRsrc --keepParent $APP $OUT/Hither.zip

step "Disk image (for downloads)"
# Drag to Applications, like Gloaming's and SpectraSpace's: a styled Finder
# window with a HiDPI background (the Studio wash and a blue arrow), set up by
# Finder itself on a writable image, then compressed. Keep WINDOW, APP_AT and
# APPS_AT in step with scripts/make-dmg-background.py.
WINDOW=(660 400); APP_AT=(180 180); APPS_AT=(480 180); ICON_SIZE=128
TITLE_BAR=32   # Finder's bounds include the title bar; the background fills what's below it.
DMG_SRC=$OUT/dmg
mkdir -p $DMG_SRC/.background
ditto $APP $DMG_SRC/Hither.app
ln -s /Applications $DMG_SRC/Applications
tiffutil -cathidpicheck scripts/dmg/background.png scripts/dmg/background@2x.png -out $DMG_SRC/.background/background.tiff
hdiutil create -volname Hither -srcfolder $DMG_SRC -fs HFS+ -format UDRW -ov $OUT/Hither-rw.dmg -quiet
DMG_MOUNT=$(hdiutil attach -readwrite -noverify -noautoopen $OUT/Hither-rw.dmg | sed -nE 's#^/dev/[^[:space:]]+[[:space:]]+Apple_HFS[[:space:]]+(.*)$#\1#p' | head -1)
[[ -d $DMG_MOUNT ]] || { echo "couldn't mount the writable disk image" >&2; exit 1; }
DMG_VOLUME=${DMG_MOUNT:t}
# Finder lays out the window and writes .DS_Store. The first run asks for
# permission to control Finder; allow it.
osascript <<OSA
tell application "Finder"
  tell disk "$DMG_VOLUME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    -- The path bar follows the user's global Finder setting unless turned off per window.
    set pathbar visible of container window to false
    try
      set sidebar width of container window to 0
    end try
    set the bounds of container window to {200, 120, $((200 + WINDOW[1])), $((120 + WINDOW[2] + TITLE_BAR))}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to $ICON_SIZE
    set text size of opts to 13
    set background picture of opts to file ".background:background.tiff"
    set position of item "Hither.app" of container window to {${APP_AT[1]}, ${APP_AT[2]}}
    set position of item "Applications" of container window to {${APPS_AT[1]}, ${APPS_AT[2]}}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA
SetFile -a V $DMG_MOUNT/.background 2>/dev/null || chflags hidden $DMG_MOUNT/.background
sync
hdiutil detach $DMG_MOUNT -quiet || { sleep 2; hdiutil detach $DMG_MOUNT -force -quiet; }
hdiutil convert $OUT/Hither-rw.dmg -format UDZO -imagekey zlib-level=9 -ov -o $OUT/Hither.dmg -quiet
rm -f $OUT/Hither-rw.dmg
codesign --sign "$SIGNING_IDENTITY" --timestamp $OUT/Hither.dmg
notarise $OUT/Hither.dmg
xcrun stapler staple $OUT/Hither.dmg
spctl --assess --type open --context context:primary-signature --verbose $OUT/Hither.dmg

step "Sign the update and write appcast.xml"
SPARKLE_BIN=$PWD/scratch/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin
SIG_ATTRS=$($SPARKLE_BIN/sign_update --account hither $OUT/Hither.zip)
[[ $SIG_ATTRS == *'sparkle:edSignature='* ]] || { echo "sign_update failed: $SIG_ATTRS" >&2; exit 1; }
NOTES_HTML=$(print -r -- "${NOTES:-Hither $VERSION}" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
PUB_DATE=$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')
cat > $OUT/appcast.xml <<APPCAST
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Hither</title>
    <link>https://github.com/$REPO</link>
    <item>
      <title>$VERSION</title>
      <pubDate>$PUB_DATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<p>$NOTES_HTML</p>]]></description>
      <enclosure url="https://github.com/$REPO/releases/download/$TAG/Hither.zip" type="application/octet-stream" $SIG_ATTRS/>
    </item>
  </channel>
</rss>
APPCAST
xmllint --noout $OUT/appcast.xml

if [[ $BUILD_ONLY == 1 ]]; then
  print "\nBuilt $OUT/Hither.dmg and $OUT/Hither.zip (not published)"
  exit 0
fi

step "Publish $TAG"
if [[ -n $NOTES ]]; then NOTE_ARGS=(--notes "$NOTES"); else NOTE_ARGS=(--generate-notes); fi
gh release create $TAG --repo $REPO --target $(git rev-parse HEAD) \
  --title "Hither $VERSION" $NOTE_ARGS $OUT/Hither.dmg $OUT/Hither.zip $OUT/appcast.xml
print "\nReleased $TAG: https://github.com/$REPO/releases/tag/$TAG"
