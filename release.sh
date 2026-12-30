#!/bin/sh
# Publishes the version in Info.plist as a GitHub release. Installed copies
# update themselves from it.
#
#   ./release.sh notes.txt
#
# First raise CFBundleShortVersionString and CFBundleVersion in Info.plist,
# commit and push. Needs `gh`, a Developer ID certificate, the notarization
# variables build.sh describes, and scmd's Sparkle key in the keychain.
set -eu
notes=$(cat "${1:?Use: ./release.sh notes.txt}")
cd "$(dirname "$0")"
: "${APPLE_ID:?Set the notarization variables, see build.sh}"

version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
system=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
tag="v$version"
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first." >&2; exit 1; }
git fetch -q origin
[ "$(git rev-parse HEAD)" = "$(git rev-parse '@{upstream}')" ] || { echo "Push your commits first." >&2; exit 1; }
! gh release view "$tag" >/dev/null 2>&1 || { echo "$tag is already released." >&2; exit 1; }

swift test
./build.sh dmg
xcrun stapler validate -q dist/scmd.dmg

# Prints sparkle:edSignature="…" length="…"
signature=$(.build/artifacts/sparkle/Sparkle/bin/sign_update --account scmd dist/scmd.dmg)
url="$(gh repo view --json url --jq .url)/releases/download/$tag/scmd.dmg"
cat > dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>scmd</title>
    <item>
      <title>$version</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$system</sparkle:minimumSystemVersion>
      <description sparkle:format="plain-text"><![CDATA[$notes]]></description>
      <enclosure url="$url" type="application/octet-stream" $signature/>
    </item>
  </channel>
</rss>
XML
xmllint --noout dist/appcast.xml

# supercmd.sh/scmd-harness shows the prompt from the latest release.
dist/scmd.app/Contents/MacOS/scmd instructions > dist/prompt.txt

gh release create "$tag" dist/scmd.dmg dist/appcast.xml dist/prompt.txt --target "$(git rev-parse HEAD)" \
  --title "scmd $version" --notes "$notes"
