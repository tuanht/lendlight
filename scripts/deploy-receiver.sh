#!/bin/sh
# Builds Lendlight Display and copies it to ~/Applications on the iMac.
# Needs DEVELOPMENT_TEAM and IMAC_HOST in .env, and Remote Login turned on at the iMac. SIGNING_IDENTITY is optional.
set -eu
cd "$(dirname "$0")/.."
. ./.env
: "${DEVELOPMENT_TEAM:?is missing in .env}" "${IMAC_HOST:?is missing in .env}"

app="build/Build/Products/Release/Lendlight Display.app"
# Without a space, because the name goes through a shell on the iMac.
new=Applications/lendlight-display-new

scripts/generate.sh
xcodebuild -quiet -scheme Receiver -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath build build

if [ -n "${SIGNING_IDENTITY:-}" ]; then scripts/sign.sh "$app" "$SIGNING_IDENTITY"; fi

# The iMac's firewall drops programs without a valid signature.
codesign --verify --deep --strict "$app"
archs=$(lipo -archs "$app/Contents/MacOS/Lendlight Display")
case " $archs " in
    *" x86_64 "*) ;;
    *) echo "The build is not for Intel, only for: $archs" >&2; exit 1 ;;
esac

# The brackets keep pgrep from finding the shell that runs it.
state=$(ssh "${IMAC_HOST}" 'if pgrep -f "[L]endlight Display.app/Contents/MacOS" >/dev/null; then echo running; else echo stopped; fi')
if [ "$state" != stopped ]; then
    echo "Lendlight Display is still running on the iMac. Quit it there first, then run this again." >&2
    exit 1
fi

# What an interrupted copy left behind would otherwise take the new one inside it.
ssh "${IMAC_HOST}" "mkdir -p Applications && rm -rf $new"
# Not scp: it follows the links inside Sparkle.framework, and that breaks the signature.
COPYFILE_DISABLE=1 tar -cf - -C "$app" . | ssh "${IMAC_HOST}" "mkdir $new && tar -xf - -C $new"
ssh "${IMAC_HOST}" "codesign --verify --deep --strict $new && rm -rf 'Applications/Lendlight Display.app' && mv $new 'Applications/Lendlight Display.app'"
echo "Copied to ~/Applications/Lendlight Display.app on the iMac."
