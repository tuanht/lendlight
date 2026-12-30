#!/bin/sh
# Fails if input is caught or played outside the files meant for it, or if a file that handles keys writes a log.
# It reads text only, so it also counts comments. It can't follow the code: a wrapper around an allowed call or around
# a log function, a type alias, another name for a function, or a name built from parts gets past it. So does a key that
# one of the files below hands to a file that may log.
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
# Other ways to read the keyboard.
only "A HID manager" 'IOHIDManagerCreate'
# A global monitor sees what goes to other apps. The one in Receiver/PictureBar.swift asks for mouse movement alone.
found=$(grep -rnE -- 'addGlobalMonitorForEvents' $folders) || [ $? -eq 1 ] || exit 2
report "A global event monitor, other than the one for the mouse's movement" "$(printf '%s\n' "$found" | awk -F: '
    !($1 == "Receiver/PictureBar.swift" && /addGlobalMonitorForEvents\(matching: [.]mouseMoved[)]/)')"
# Receiver/InputPlayer.swift is the one file that posts events, through its PlayerSystem.
only "An event posted outside Receiver/InputPlayer.swift" \
    '\.post[[:space:]]*\([[:space:]]*tap:|CGEventPost|postToPid|postToPSN|tapPostEvent|IOHIDPostEvent|CGPost(Keyboard|Mouse|ScrollWheel)Event' \
    Receiver/InputPlayer.swift
# The same call with `tap:` on the next line.
report "An event posted outside Receiver/InputPlayer.swift" "$(find $folders -type f -name '*.swift' -exec awk '
    FNR == 1 { opened = 0 }
    opened && /^[[:space:]]*tap:/ && FILENAME != "Receiver/InputPlayer.swift" { print FILENAME ":" FNR ":" $0 }
    { opened = /[.]post[[:space:]]*[(][[:space:]]*$/ }
' {} +)"

# No key is ever logged. These files see the keys. CaptureSystem.swift has the tap that InputCapture.swift uses.
# `log` and `logToSystem` are CableCore's own functions. A line that ends with "// input-test only" is let through.
logging='(^|[^[:alnum:]_])(print|debugPrint|dump|log|logToSystem|NSLog|NSLogv|os_log|os_signpost|printf|fputs|puts|syslog)[[:space:]]*\('
logging="$logging|Logger|[Ll]og(ger)?\.[[:alpha:]]+\(|standardOutput|standardError"
for file in CableCore/Sources/CableCore/InputEvent.swift CableCore/Sources/CableCore/KeyMap.swift \
    CableCore/Sources/CableCore/CapturedEvent.swift CableCore/Sources/CableCore/InputRouter.swift \
    CableCore/Sources/CableCore/InputControl.swift CableCore/Sources/CableCore/InputPlayback.swift \
    CableCore/Sources/CableCore/HeldInput.swift CableCore/Sources/CableCore/SealedInput.swift \
    CableCore/Sources/CableCore/InputLine.swift Shared/GestureEvent.swift \
    Sender/InputCapture.swift Sender/CaptureSystem.swift Receiver/InputPlayer.swift; do
    # A renamed file must not drop out of the check unnoticed.
    [ -f "$file" ] || { echo "The file $file is missing." >&2; failed=1; continue; }
    found=$(grep -HnE -- "$logging" "$file") || [ $? -eq 1 ] || exit 2
    report "A log call in a file that sees keys" "$(printf '%s\n' "$found" | awk '!/\/\/ input-test only[[:space:]]*$/')"
done

[ "$failed" -eq 0 ] && echo "Input check passed."
exit "$failed"
