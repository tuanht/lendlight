#!/bin/sh
# Builds Lendlight Display Debug and copies it to ~/Applications on the iMac, next to the release, which it never touches.
# Needs DEVELOPMENT_TEAM and IMAC_HOST in .env, and Remote Login turned on at the iMac.
set -eu
cd "$(dirname "$0")/.."
. ./.env
: "${DEVELOPMENT_TEAM:?is missing in .env}" "${IMAC_HOST:?is missing in .env}"

app="build/Build/Products/Debug/Lendlight Display Debug.app"
# Without a space, because the name goes through a shell on the iMac.
new=Applications/lendlight-display-new

scripts/generate.sh
xcodebuild -quiet -scheme Receiver -configuration Debug -destination 'generic/platform=macOS' \
    -derivedDataPath build build

# The iMac's firewall drops programs without a valid signature.
codesign --verify --deep --strict "$app"
archs=$(lipo -archs "$app/Contents/MacOS/Lendlight Display Debug")
case " $archs " in
    *" x86_64 "*) ;;
    *) echo "The build is not for Intel, only for: $archs" >&2; exit 1 ;;
esac

# The brackets keep pgrep from finding the shell that runs it.
state=$(ssh "${IMAC_HOST}" 'if pgrep -f "Contents/MacOS/[L]endlight Display Debug" >/dev/null; then echo running; else echo stopped; fi')
if [ "$state" != stopped ]; then
    echo "Lendlight Display Debug is still running on the iMac. Quit it there first, then run this again." >&2
    exit 1
fi

# What an interrupted copy left behind would otherwise take the new one inside it.
ssh "${IMAC_HOST}" "mkdir -p Applications && rm -rf $new"
# Not scp: it follows the links inside Sparkle.framework, and that breaks the signature.
COPYFILE_DISABLE=1 tar -cf - -C "$app" . | ssh "${IMAC_HOST}" "mkdir $new && tar -xf - -C $new"
ssh "${IMAC_HOST}" "codesign --verify --deep --strict $new && rm -rf 'Applications/Lendlight Display Debug.app' && mv $new 'Applications/Lendlight Display Debug.app'"
echo "Copied to ~/Applications/Lendlight Display Debug.app on the iMac."
