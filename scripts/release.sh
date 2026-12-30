#!/bin/sh
# Builds both apps for other people, and packs each into a zip with the feed that its updater reads, in build/release/out.
# It publishes nothing. The version and the build number are in project.yml.
#
# release.sh --test-feed URL BUILD
# makes a pair for a test, in build/release/test, which looks for updates under URL. Never publish it.
set -eu
cd "$(dirname "$0")/.."
identity="Lendlight Releases" key_account=lendlight
repository=https://github.com/tuanht/lendlight

setting() { sed -n "s/^ *$1: *\"\(.*\)\"\$/\1/p"; }
version=$(setting MARKETING_VERSION < project.yml)
number=$(setting CURRENT_PROJECT_VERSION < project.yml)
key=$(setting UPDATE_KEY < project.yml)
[ -n "$version" ] || { echo "No MARKETING_VERSION in project.yml." >&2; exit 1; }
[ -n "$key" ] || { echo "No UPDATE_KEY in project.yml." >&2; exit 1; }

if [ "${1:-}" = --test-feed ]; then
    test_feed=${2:?needs the address of the folder with the feeds} number=${3:?needs a build number}
    version="$version.$number" out=build/release/test/$number
    downloads=$test_feed page=$test_feed
else
    [ $# -eq 0 ] || { echo "Unknown: $*" >&2; exit 1; }
    test_feed="" out=build/release/out
    downloads=$repository/releases/download/v$version page=$repository/releases/tag/v$version
    [ -z "$(git status --porcelain)" ] || echo "Warning: there are changes that aren't committed." >&2
    # Sparkle compares only this number.
    last=$(git describe --tags --abbrev=0 --match 'v*')
    before=$(git show "$last:project.yml" | setting CURRENT_PROJECT_VERSION)
    [ "$number" -gt "$before" ] ||
        { echo "CURRENT_PROJECT_VERSION is $number, and has to be higher than the $before of $last." >&2; exit 1; }
fi
rm -rf "$out"
mkdir -p "$out"
scripts/generate.sh >/dev/null

# build SCHEME FEED
build() {
    # The settings of project.yml stay unless this is a test.
    if [ -n "$test_feed" ]; then set -- "$1" "UPDATE_FEED=$test_feed/$2"; else set -- "$1"; fi
    scheme=$1
    shift
    xcodebuild -quiet -scheme "$scheme" -configuration Release -destination 'generic/platform=macOS' \
        -derivedDataPath "build/release/$scheme" CODE_SIGNING_ALLOWED=NO \
        MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$number" "$@" \
        DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging \
        SWIFT_ACTIVE_COMPILATION_CONDITIONS=DISTRIBUTION clean build
}
build Sender appcast-lendlight.xml & sender=$!
build Receiver appcast-lendlight-display.xml & receiver=$!
failed=0
wait "$sender" || failed=1
wait "$receiver" || failed=1
[ "$failed" -eq 0 ] || { echo "A build failed." >&2; exit 1; }

sparkle=build/release/Sender/SourcePackages/artifacts/sparkle/Sparkle
[ "$("$sparkle/bin/generate_keys" --account "$key_account" -p)" = "$key" ] ||
    { echo "UPDATE_KEY in project.yml doesn't fit the key in the Keychain." >&2; exit 1; }

# pack SCHEME APP ARCHITECTURES ZIP FEED MACOS
pack() {
    app="build/release/$1/Build/Products/Release/$2.app"
    if [ -n "$test_feed" ]; then
        # A test feed comes from a small server without encryption.
        plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$app/Contents/Info.plist"
    fi
    scripts/sign.sh "$app" "$identity"
    archs=$(lipo -archs "$app/Contents/MacOS/$2")
    [ "$archs" = "$3" ] || { echo "$2 is built for $archs, not for $3." >&2; exit 1; }
    value() { plutil -extract "$1" raw "$app/Contents/Info.plist"; }
    [ "$(value CFBundleShortVersionString) $(value CFBundleVersion)" = "$version $number" ] ||
        { echo "$2 has another version than $version ($number)." >&2; exit 1; }
    [ "$(value SUPublicEDKey)" = "$key" ] || { echo "$2 has another UPDATE_KEY." >&2; exit 1; }
    [ "$(value SUFeedURL)" = "${test_feed:-$repository/releases/latest/download}/$5" ] ||
        { echo "$2 looks for updates in $(value SUFeedURL)." >&2; exit 1; }
    # Debug symbols hold the path of the build folder, and with it the name of whoever built it.
    if grep -rqF "$HOME" "$app"; then echo "$2 contains the path $HOME." >&2; exit 1; fi

    folder="build/release/$1/$2 $version"
    rm -rf "$folder"
    mkdir "$folder"
    ditto "$app" "$folder/$2.app"
    cp LICENSE THIRD_PARTY.md "$folder"
    cp "$sparkle/LICENSE" "$folder/Sparkle-LICENSE.txt"
    ditto -c -k --keepParent "$folder" "$out/$4"

    # Prints sparkle:edSignature="…" length="…".
    signature=$("$sparkle/bin/sign_update" --account "$key_account" "$out/$4")
    case "$signature" in 'sparkle:edSignature="'*'" length="'*'"') ;; *) echo "Cannot sign $4." >&2; exit 1 ;; esac
    cat > "$out/$5" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>$2</title>
    <item>
      <title>$version</title>
      <link>$page</link>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$number</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$6</sparkle:minimumSystemVersion>
      <enclosure url="$downloads/$4" $signature type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
    xmllint --noout "$out/$5"
}
pack Sender "Lendlight" "arm64" "Lendlight-$version.zip" appcast-lendlight.xml 14.0
pack Receiver "Lendlight Display" "x86_64 arm64" "Lendlight-Display-$version.zip" appcast-lendlight-display.xml 13.0

(cd "$out" && shasum -a 256 ./*.zip | sed 's|\./||' > SHA256SUMS && cat SHA256SUMS)
echo "Version $version ($number) of commit $(git rev-parse --short HEAD) is in $out."
