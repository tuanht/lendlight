#!/bin/sh
# sign.sh APP IDENTITY
# Signs an app and the parts of Sparkle in it with a certificate from the Keychain, from the inside out.
set -eu
app=$1 identity=$2
here=$(dirname "$0")
sparkle="$app/Contents/Frameworks/Sparkle.framework"

sign() { codesign --force --sign "$identity" --options runtime --timestamp=none "$@"; }
for part in XPCServices/Installer.xpc XPCServices/Downloader.xpc Autoupdate Updater.app; do
    sign "$sparkle/Versions/B/$part"
done
sign "$sparkle"
sign --entitlements "$here/release.entitlements" "$app"
"$here/check-signature.sh" "$app" "$identity"
