#!/bin/bash
# Check an exported TestFlight package before it is uploaded.
# Usage: verify-testflight.sh <ios|macos> <package> <version> <build> <team-id>
set -euo pipefail

PLATFORM="$1" PACKAGE="$2" VERSION="$3" BUILD="$4" TEAM="$5"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() {
  echo "::error::$1"
  exit 1
}

if [ "$PLATFORM" = ios ]; then
  unzip -q "$PACKAGE" -d "$WORK/package"
  EXPECTED_EXTENSIONS=2 APS=aps-environment
else
  pkgutil --expand-full "$PACKAGE" "$WORK/package"
  EXPECTED_EXTENSIONS=1 APS=com.apple.developer.aps-environment
fi
APP="$(find "$WORK/package" -maxdepth 4 -name '*.app' -print -quit)"
[ -n "$APP" ] || fail "$PACKAGE contains no app"

entitlement() {
  codesign -d --entitlements - --xml "$1" 2> /dev/null > "$WORK/entitlements.plist"
  /usr/libexec/PlistBuddy -c "Print :$2" "$WORK/entitlements.plist" 2> /dev/null || true
}

extensions=0
while IFS= read -r bundle; do
  name="$(basename "$bundle")"
  info="$bundle/Info.plist"
  [ -f "$info" ] || info="$bundle/Contents/Info.plist"
  codesign --verify --strict "$bundle" || fail "$name has an invalid signature"
  # Not `grep -q`: it exits at the match, codesign then dies of SIGPIPE, and pipefail reports a mismatch.
  codesign -dv "$bundle" 2>&1 | grep -x "TeamIdentifier=$TEAM" > /dev/null || fail "$name is not signed by $TEAM"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info")" = "$VERSION" ] \
    || fail "$name is not version $VERSION; synchronize MARKETING_VERSION with CHANGELOG.md"
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info")" = "$BUILD" ] || fail "$name is not build $BUILD"
  entitlement "$bundle" com.apple.security.application-groups | grep -q group.wtf.stump.jackfield.shared \
    || fail "$name lost its App Group"
  if [ "$PLATFORM" = macos ]; then
    [ "$(entitlement "$bundle" com.apple.security.app-sandbox)" = true ] || fail "$name is not sandboxed"
  fi
  case "$bundle" in *.appex) extensions=$((extensions + 1)) ;; esac
  echo "$name: $VERSION ($BUILD) OK"
done < <(find "$APP" \( -name '*.app' -o -name '*.appex' \))
[ "$extensions" -eq "$EXPECTED_EXTENSIONS" ] || fail "Expected $EXPECTED_EXTENSIONS extensions, found $extensions"

entitlement "$APP" com.apple.developer.icloud-container-identifiers | grep -q iCloud.wtf.stump.jackfield \
  || fail "The app lost its iCloud container"
[ "$(entitlement "$APP" "$APS")" = production ] || fail "The app does not use production push notifications"
