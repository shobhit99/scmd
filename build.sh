#!/bin/sh
# Builds scmd.app.
#
#   ./build.sh           dist/scmd.app for this Mac
#   ./build.sh install   and put it in /Applications, with `scmd` on the PATH
#   ./build.sh dmg       dist/scmd.dmg for sharing, for Apple silicon and Intel
#
# macOS ties permissions to the signature, so they only survive an update when
# the app is signed with a certificate. SCMD_SIGN_IDENTITY picks one; the
# default is the first one found.
#
# `dmg` is notarized when APPLE_ID, APP_SPECIFIC_PASSWORD and TEAM_ID are set.
# Otherwise macOS warns people who download it.
set -eu
cd "$(dirname "$0")"

mode=${1:-app}
case $mode in app | install | dmg) ;; *) echo "Use: ./build.sh [install | dmg]" >&2; exit 2 ;; esac

identity=${SCMD_SIGN_IDENTITY:-$(security find-identity -v -p codesigning |
  awk '/Developer ID Application|Apple Development/ { print $2; exit }')}
[ -n "$identity" ] || echo "No signing certificate found, so macOS will ask for permissions again after each update."

set -- -c release
timestamp=--timestamp=none
if [ "$mode" = dmg ]; then
  set -- "$@" --arch arm64 --arch x86_64
  [ -z "$identity" ] || timestamp=--timestamp
fi
swift build "$@"

app=dist/scmd.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp "$(swift build "$@" --show-bin-path)/scmd" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
cp AppIcon.icns "$app/Contents/Resources/"

sparkle="$app/Contents/Frameworks/Sparkle.framework"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$sparkle"
# Only sandboxed apps use these.
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"

sign() { codesign --force --options runtime "$timestamp" --sign "${identity:--}" "$@"; }
sign "$sparkle/Versions/B/Autoupdate"
sign "$sparkle/Versions/B/Updater.app"
sign "$sparkle"
sign --entitlements scmd.entitlements "$app"
codesign --verify --deep --strict "$app"
echo "Built $app"

case $mode in
install)
  bin=$(brew --prefix 2>/dev/null || echo /usr/local)/bin
  rm -rf /Applications/scmd.app
  cp -R "$app" /Applications/
  mkdir -p "$bin"
  ln -sf /Applications/scmd.app/Contents/MacOS/scmd "$bin/scmd"
  echo "Installed /Applications/scmd.app and $bin/scmd. Quit scmd if it is running, then open it again."
  ;;
dmg)
  staging=$(mktemp -d)
  trap 'rm -rf "$staging"' EXIT
  cp -R "$app" "$staging/"
  ln -s /Applications "$staging/Applications"
  hdiutil create -quiet -ov -volname scmd -srcfolder "$staging" -format ULMO dist/scmd.dmg
  [ -z "$identity" ] || codesign --sign "$identity" "$timestamp" dist/scmd.dmg
  if [ -n "${APPLE_ID:-}" ]; then
    xcrun notarytool submit dist/scmd.dmg --wait \
      --apple-id "$APPLE_ID" --password "$APP_SPECIFIC_PASSWORD" --team-id "$TEAM_ID"
    xcrun stapler staple dist/scmd.dmg
  else
    echo "Not notarized, so macOS will warn people who download it."
  fi
  echo "Built dist/scmd.dmg"
  ;;
esac
