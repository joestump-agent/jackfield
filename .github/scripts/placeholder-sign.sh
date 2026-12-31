#!/bin/bash
# Give an unsigned iOS archive the entitlements the TestFlight export signs with.
# Usage: placeholder-sign.sh <app> <team-id>, from the repository root.
#
# Signing an iOS archive normally needs a development profile, and so a device registered with the team. The archive is
# built unsigned instead; this adds an ad hoc signature carrying each target's entitlements, and
# `xcodebuild -exportArchive` replaces it with the App Store signature.
set -euo pipefail

APP="$1"
TEAM="$2"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

entitlements_for() {
  case "$1" in
    wtf.stump.jackfield) echo openclient-llm/Resources/openclient-llm.entitlements ;;
    wtf.stump.jackfield.ios-widgets) echo WidgetsExtension-iOS/Resources/WidgetsExtension.entitlements ;;
    wtf.stump.jackfield.share-extension) echo ShareExtension/Resources/ShareExtension.entitlements ;;
    *)
      echo "::error::No entitlements are mapped for $1" >&2
      return 1
      ;;
  esac
}

sign_bundle() {
  local id source
  id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Info.plist")"
  source="$(entitlements_for "$id")"
  sed -e "s/\$(TeamIdentifierPrefix)/$TEAM./g" -e "s/\$(AppIdentifierPrefix)/$TEAM./g" \
    -e "s/\$(CFBundleIdentifier)/$id/g" "$source" > "$WORK/entitlements.plist"
  # shellcheck disable=SC2016
  if grep -F '$(' "$WORK/entitlements.plist"; then
    echo "::error::$source uses a build setting this script does not expand" >&2
    return 1
  fi
  codesign --force --sign - --entitlements "$WORK/entitlements.plist" --generate-entitlement-der "$1"
}

# Nested code is signed before the bundle that contains it.
while IFS= read -r nested; do
  codesign --force --sign - "$nested"
done < <(find "$APP" -depth \( -name '*.framework' -o -name '*.dylib' \))
for extension in "$APP"/PlugIns/*.appex; do
  sign_bundle "$extension"
done
sign_bundle "$APP"
codesign --verify --deep --strict "$APP"
