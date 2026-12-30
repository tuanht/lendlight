#!/bin/sh
# Builds the apps for other people, and packs each into a zip with the feed that its updater reads, in build/release/out.
# It publishes nothing. The versions and the build numbers are in project.yml. An app whose build number is still the one of
# the last release isn't built: its zip and its feed come from there, because the apps look only into the latest release.
#
# release.sh --test-feed URL BUILD
# makes a pair for a test, in build/release/test, which looks for updates under URL. Never publish it.
set -eu
cd "$(dirname "$0")/.."
identity="Lendlight Releases" key_account=lendlight
repository=https://github.com/tuanht/lendlight

setting() { sed -n "s/^ *$1: *\"\(.*\)\"\$/\1/p"; }
key=$(setting UPDATE_KEY < project.yml)
[ -n "$key" ] || { echo "No UPDATE_KEY in project.yml." >&2; exit 1; }
fail() { echo "$*" >&2; exit 1; }

if [ "${1:-}" = --test-feed ]; then
    test_feed=${2:?needs the address of the folder with the feeds} number=${3:?needs a build number}
    version="$(setting LENDLIGHT_VERSION < project.yml).$number" out=build/release/test/$number
    downloads=$test_feed page=$test_feed
    builds_sender=yes builds_receiver=yes sender_number=$number receiver_number=$number
else
    [ $# -eq 0 ] || fail "Unknown: $*"
    test_feed="" out=build/release/out version=""
    [ -z "$(git status --porcelain)" ] || echo "Warning: there are changes that aren't committed." >&2
    last=$(git describe --tags --abbrev=0 --match 'v*')

    # decide NAME PREFIX FOLDER: sets is_new, app_version and app_number, and the version of the release.
    decide() {
        app_version=$(setting "$2_VERSION" < project.yml) app_number=$(setting "$2_BUILD" < project.yml)
        [ -n "$app_version" ] && [ -n "$app_number" ] || fail "No $2_VERSION or $2_BUILD in project.yml."
        old=$(git show "$last:project.yml")
        before=$(echo "$old" | setting "$2_BUILD") before_version=$(echo "$old" | setting "$2_VERSION")
        # Until 0.9.0, both apps had the same numbers.
        [ -n "$before" ] || before=$(echo "$old" | setting CURRENT_PROJECT_VERSION)
        [ -n "$before_version" ] || before_version=$(echo "$old" | setting MARKETING_VERSION)
        [ "$app_number" -ge "$before" ] || fail "$2_BUILD is $app_number, lower than the $before of $last."
        if [ "$app_number" -eq "$before" ]; then
            is_new=no
            [ "$app_version" = "$before_version" ] || fail "$2_VERSION has changed since $last, but $2_BUILD hasn't. Raise it by one."
            # The tag of a release is the version of the apps that were new in it.
            git diff --quiet "v$app_version" HEAD -- "$3" Shared CableCore/Sources ||
                echo "Warning: $1 stays at $app_version, but its code has changed since then. Raise $2_BUILD to release that." >&2
        else
            is_new=yes
            [ "$app_version" != "$before_version" ] || fail "$2_BUILD has changed since $last, but $2_VERSION hasn't."
            [ -z "$version" ] || [ "$version" = "$app_version" ] ||
                fail "Both apps are new, so they need the same version, not $version and $app_version."
            version=$app_version
        fi
    }
    decide "Lendlight" LENDLIGHT Sender
    builds_sender=$is_new sender_version=$app_version sender_number=$app_number
    decide "Lendlight Display" DISPLAY Receiver
    builds_receiver=$is_new receiver_version=$app_version receiver_number=$app_number
    [ -n "$version" ] || fail "Nothing is new since $last. Raise LENDLIGHT_BUILD or DISPLAY_BUILD in project.yml, and the version."
    ! git rev-parse -q --verify "refs/tags/v$version" >/dev/null || fail "There is a tag v$version already."
    downloads=$repository/releases/download/v$version page=$repository/releases/tag/v$version
fi
rm -rf "$out"
mkdir -p "$out"
scripts/generate.sh >/dev/null

# build SCHEME FEED NUMBER
build() {
    number=$3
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
sender="" receiver="" failed=0
if [ "$builds_sender" = yes ]; then build Sender appcast-lendlight.xml "$sender_number" & sender=$!; fi
if [ "$builds_receiver" = yes ]; then build Receiver appcast-lendlight-display.xml "$receiver_number" & receiver=$!; fi
[ -z "$sender" ] || wait "$sender" || failed=1
[ -z "$receiver" ] || wait "$receiver" || failed=1
[ "$failed" -eq 0 ] || fail "A build failed."

if [ "$builds_sender" = yes ]; then built=Sender; else built=Receiver; fi
sparkle=build/release/$built/SourcePackages/artifacts/sparkle/Sparkle
[ "$("$sparkle/bin/generate_keys" --account "$key_account" -p)" = "$key" ] ||
    { echo "UPDATE_KEY in project.yml doesn't fit the key in the Keychain." >&2; exit 1; }

# pack SCHEME APP ARCHITECTURES ZIP FEED MACOS NUMBER
pack() {
    number=$7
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
# keep APP VERSION NUMBER ZIP FEED: takes over what the last release has, byte for byte. The feed goes on naming the release
# that the zip was made for.
keep() {
    for file in "$4" "$5"; do
        curl -fsSL -o "$out/$file" "$repository/releases/download/$last/$file" ||
            fail "$last has no $file. Raise the build number of $1, so that this release brings it."
    done
    item() { xmllint --xpath "string(//item/$1)" "$out/$feed"; }
    feed=$5
    [ "$(item '*[local-name()="shortVersionString"]') $(item '*[local-name()="version"]')" = "$2 $3" ] ||
        fail "The feed of $1 in $last has another version than $2 ($3)."
    [ "$(item 'enclosure/@url')" = "$repository/releases/download/v$2/$4" ] || fail "The feed of $1 in $last names another zip."
    "$sparkle/bin/sign_update" --account "$key_account" --verify "$out/$4" "$(item 'enclosure/@*[local-name()="edSignature"]')" ||
        fail "The signature of $4 in $last is wrong."
}

if [ "$builds_sender" = yes ]; then
    pack Sender "Lendlight" "arm64" "Lendlight-$version.zip" appcast-lendlight.xml 14.0 "$sender_number"
else
    keep "Lendlight" "$sender_version" "$sender_number" "Lendlight-$sender_version.zip" appcast-lendlight.xml
fi
if [ "$builds_receiver" = yes ]; then
    pack Receiver "Lendlight Display" "x86_64 arm64" "Lendlight-Display-$version.zip" appcast-lendlight-display.xml 13.0 \
        "$receiver_number"
else
    keep "Lendlight Display" "$receiver_version" "$receiver_number" "Lendlight-Display-$receiver_version.zip" \
        appcast-lendlight-display.xml
fi

(cd "$out" && shasum -a 256 ./*.zip | sed 's|\./||' > SHA256SUMS && cat SHA256SUMS)
if [ "$builds_sender" = no ]; then echo "Lendlight stays at $sender_version."; fi
if [ "$builds_receiver" = no ]; then echo "Lendlight Display stays at $receiver_version."; fi
echo "Version $version of commit $(git rev-parse --short HEAD) is in $out."
