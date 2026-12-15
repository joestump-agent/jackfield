#!/bin/sh
# Applies local signing settings to a throwaway checkout so a Debug build can run on a real device.
# Usage: scripts/local-signing.sh <checkout> [entitlements-dir]
# Changes only <checkout>/openclient-llm.xcodeproj/project.pbxproj. Never commit or stash the result.
set -eu

CHECKOUT="${1:?usage: local-signing.sh <checkout> [entitlements-dir]}"
ENTITLEMENTS="${2:-/tmp/jackfield-local-signing}"
PROJECT="$CHECKOUT/openclient-llm.xcodeproj/project.pbxproj"
TEAM="${JACKFIELD_TEAM:-2DH5LH8YX8}"
BUNDLE_ID="$(sed -n 's/^[[:space:]]*PRODUCT_BUNDLE_IDENTIFIER = "\([^"]*\)";/\1/p' "$PROJECT" | sort -u | grep -vE '\.(test|macos-widgets|ios-widgets|share-extension)$' | head -1)"
[ -n "$BUNDLE_ID" ] || { echo "could not find the app bundle identifier in the project" >&2; exit 1; }

[ -f "$PROJECT" ] || { echo "no project at $PROJECT" >&2; exit 1; }
mkdir -p "$ENTITLEMENTS"

cat > "$ENTITLEMENTS/ios.entitlements" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>keychain-access-groups</key>
	<array>
		<string>$TEAM.$BUNDLE_ID</string>
	</array>
</dict>
</plist>
EOF

cat > "$ENTITLEMENTS/macos.entitlements" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.app-sandbox</key>
	<true/>
	<key>com.apple.security.device.audio-input</key>
	<true/>
	<key>com.apple.security.files.downloads.read-write</key>
	<true/>
	<key>com.apple.security.files.user-selected.read-write</key>
	<true/>
	<key>com.apple.security.network.client</key>
	<true/>
	<key>com.apple.security.personal-information.addressbook</key>
	<true/>
	<key>com.apple.security.personal-information.calendars</key>
	<true/>
	<key>keychain-access-groups</key>
	<array>
		<string>$TEAM.$BUNDLE_ID</string>
	</array>
</dict>
</plist>
EOF

cat > "$ENTITLEMENTS/widgets-macos.entitlements" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.app-sandbox</key>
	<true/>
</dict>
</plist>
EOF

perl -pi -e '
  s/DEVELOPMENT_TEAM = "";/DEVELOPMENT_TEAM = '"$TEAM"';/g;
  s#CODE_SIGN_ENTITLEMENTS = "?openclient-llm/Resources/openclient-llm\.entitlements"?;#CODE_SIGN_ENTITLEMENTS = "'"$ENTITLEMENTS"'/ios.entitlements";#;
  s#CODE_SIGN_ENTITLEMENTS = "?openclient-llm-macOS/Resources/openclient-llm-macOS\.entitlements"?;#CODE_SIGN_ENTITLEMENTS = "'"$ENTITLEMENTS"'/macos.entitlements";#;
  s#CODE_SIGN_ENTITLEMENTS = "?WidgetsExtension-macOS/Resources/WidgetsExtension-macOS\.entitlements"?;#CODE_SIGN_ENTITLEMENTS = "'"$ENTITLEMENTS"'/widgets-macos.entitlements";#;
  s#CODE_SIGN_ENTITLEMENTS = "?WidgetsExtension-iOS/Resources/WidgetsExtension\.entitlements"?;#CODE_SIGN_ENTITLEMENTS = "";#;
  s#CODE_SIGN_ENTITLEMENTS = "?ShareExtension/Resources/ShareExtension\.entitlements"?;#CODE_SIGN_ENTITLEMENTS = "";#;
' "$PROJECT"

echo "team $TEAM, bundle $BUNDLE_ID, entitlements in $ENTITLEMENTS"
grep -nE "CODE_SIGN_ENTITLEMENTS = |DEVELOPMENT_TEAM = " "$PROJECT" | awk -F'\t' '{print $NF}' | sort | uniq -c
