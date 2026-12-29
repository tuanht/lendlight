#!/bin/sh
# Builds both apps for other people and packs each into a zip, in build/release/out. It publishes nothing.
# The apps are signed ad hoc: without a certificate, so macOS warns before the first start. The version is in project.yml.
set -eu
cd "$(dirname "$0")/.."

[ -z "$(git status --porcelain)" ] || echo "Warning: there are changes that aren't committed." >&2
version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"$/\1/p' project.yml)
[ -n "$version" ] || { echo "No MARKETING_VERSION in project.yml." >&2; exit 1; }
out=build/release/out
rm -rf "$out"
mkdir -p "$out"
scripts/generate.sh >/dev/null

build() {
    xcodebuild -quiet -scheme "$1" -configuration Release -destination 'generic/platform=macOS' \
        -derivedDataPath "build/release/$1" \
        CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
        CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO ENABLE_HARDENED_RUNTIME=YES \
        DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging \
        SWIFT_ACTIVE_COMPILATION_CONDITIONS=DISTRIBUTION clean build
}
build Sender & sender=$!
build Receiver & receiver=$!
failed=0
wait "$sender" || failed=1
wait "$receiver" || failed=1
[ "$failed" -eq 0 ] || { echo "A build failed." >&2; exit 1; }

# pack SCHEME APP ARCHITECTURES ZIP
pack() {
    app="build/release/$1/Build/Products/Release/$2.app"
    codesign --verify --deep --strict "$app"
    signature=$(codesign -dvv --entitlements - "$app" 2>&1)
    case "$signature" in *"Signature=adhoc"*) ;; *) echo "$2 isn't signed ad hoc." >&2; exit 1 ;; esac
    case "$signature" in *get-task-allow*) echo "$2 lets a debugger in." >&2; exit 1 ;; esac
    archs=$(lipo -archs "$app/Contents/MacOS/$2")
    [ "$archs" = "$3" ] || { echo "$2 is built for $archs, not for $3." >&2; exit 1; }
    found=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
    [ "$found" = "$version" ] || { echo "$2 has version $found, not $version." >&2; exit 1; }
    # Debug symbols hold the path of the build folder, and with it the name of whoever built it.
    if grep -rqF "$HOME" "$app"; then echo "$2 contains the path $HOME." >&2; exit 1; fi

    folder="build/release/$1/$2 $version"
    rm -rf "$folder"
    mkdir "$folder"
    ditto "$app" "$folder/$2.app"
    cp LICENSE THIRD_PARTY.md "$folder"
    ditto -c -k --keepParent "$folder" "$out/$4"
}
pack Sender "Lendlight" "arm64" "Lendlight-$version.zip"
pack Receiver "Lendlight Display" "x86_64 arm64" "Lendlight-Display-$version.zip"

(cd "$out" && shasum -a 256 ./*.zip | sed 's|\./||' > SHA256SUMS && cat SHA256SUMS)
echo "Version $version of commit $(git rev-parse --short HEAD) is in $out."
