#!/bin/sh
# check-signature.sh APP IDENTITY
# Fails unless the app and all of Sparkle are signed with this certificate, and the app has the one entitlement it needs.
set -eu
app=$1 identity=$2
name=$(basename "$app" .app)
sparkle="$app/Contents/Frameworks/Sparkle.framework"

codesign --verify --deep --strict "$app"
for part in "$app" "$sparkle" "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" \
    "$sparkle/Versions/B/XPCServices/Installer.xpc" "$sparkle/Versions/B/XPCServices/Downloader.xpc"; do
    details=$(codesign -dvv "$part" 2>&1)
    signer=$(printf '%s\n' "$details" | sed -n 's/^Authority=//p' | head -n 1)
    [ "$signer" = "$identity" ] || { echo "$name: $(basename "$part") is signed by '$signer', not by '$identity'." >&2; exit 1; }
    printf '%s\n' "$details" | grep -q '^CodeDirectory.*flags=.*runtime' ||
        { echo "$name: $(basename "$part") has no hardened runtime." >&2; exit 1; }
done
found=$(codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - - 2>/dev/null) || found=none
[ "$found" = '{"com.apple.security.cs.disable-library-validation":true}' ] ||
    { echo "$name has other entitlements than it should: $found" >&2; exit 1; }
