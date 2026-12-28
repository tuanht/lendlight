#!/bin/sh
# Fails if input is caught or played outside the files meant for it, or if a file that handles keys writes a log.
# It reads text only, so it also counts comments, and an indirect call can get past it.
set -eu
cd "$(dirname "$0")/.."

folders="Sender Receiver Shared CableCore/Sources"
for folder in $folders; do
    [ -d "$folder" ] || { echo "The folder $folder is missing." >&2; exit 1; }
done
failed=0

report() {
    if [ -n "$2" ]; then
        printf '%s:\n%s\n' "$1" "$2" >&2
        failed=1
    fi
}

# only RULE PATTERN ALLOWED_FILE...: PATTERN may be found in the allowed files and nowhere else.
only() {
    rule=$1
    found=$(grep -rnE -- "$2" $folders) || [ $? -eq 1 ] || exit 2
    shift 2
    for allowed in "$@"; do
        found=$(printf '%s\n' "$found" | awk -F: -v allowed="$allowed" '$1 != allowed')
    done
    report "$rule" "$found"
}

# Where event taps are made:
# - Sender/BrightnessKeys.swift: the tap for the brightness keys.
# - Sender/CaptureSystem.swift: the taps behind Sender/InputCapture.swift, apart so that a test can stand in for them.
only "An event tap outside the files that may catch input" \
    'tapCreate|CGEventTapCreate' \
    Sender/BrightnessKeys.swift Sender/CaptureSystem.swift
# Receiver/InputPlayer.swift is the one file that posts events, through its PlayerSystem.
only "An event posted outside Receiver/InputPlayer.swift" \
    '\.post\([[:space:]]*tap:|CGEventPost|postToPid|postToPSN|tapPostEvent' \
    Receiver/InputPlayer.swift

# No key is ever logged. These files see the keys. CaptureSystem.swift has the tap that InputCapture.swift uses.
# `log` is CableCore's own function. A line marked "// input-test only" is let through.
logging='(^|[^[:alnum:]_])(print|debugPrint|dump|log|NSLog|NSLogv|os_log|os_signpost|printf|fputs|puts|syslog)[[:space:]]*\('
logging="$logging|Logger|[Ll]og(ger)?\.[[:alpha:]]+\(|standardOutput|standardError"
for file in CableCore/Sources/CableCore/InputEvent.swift CableCore/Sources/CableCore/KeyMap.swift \
    Sender/InputCapture.swift Sender/CaptureSystem.swift Receiver/InputPlayer.swift; do
    # A renamed file must not drop out of the check unnoticed.
    [ -f "$file" ] || { echo "The file $file is missing." >&2; failed=1; continue; }
    found=$(grep -HnE -- "$logging" "$file") || [ $? -eq 1 ] || exit 2
    report "A log call in a file that sees keys" "$(printf '%s\n' "$found" | awk '!index($0, "// input-test only")')"
done

[ "$failed" -eq 0 ] && echo "Input check passed."
exit "$failed"
