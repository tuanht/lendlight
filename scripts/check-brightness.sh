#!/bin/sh
# Fails if the code reaches the screen's brightness anywhere but in the three places meant for it.
# It reads text only, so it also counts comments. It can't follow the code: a wrapper around a setter in
# one of them, a type alias, another name for a function, or a name built from parts gets past it.
set -eu
cd "$(dirname "$0")/.."

folders="Sender Receiver Shared CableCore/Sources"
for folder in $folders; do
    [ -d "$folder" ] || { echo "The folder $folder is missing." >&2; exit 1; }
done
failed=0

# only RULE PATTERN [ALLOWED_FILE [ANOTHER]]: PATTERN may be found in these files and nowhere else.
only() {
    found=$(grep -rnE -- "$2" $folders) || [ $? -eq 1 ] || exit 2
    found=$(printf '%s\n' "$found" | awk -F: -v allowed="${3-}" -v another="${4-}" '$0 != "" && $1 != allowed && $1 != another')
    if [ -n "$found" ]; then
        printf '%s:\n%s\n' "$1" "$found" >&2
        failed=1
    fi
}

# The one file that loads Apple's private functions.
only "DisplayServices outside Shared/PanelBrightness.swift" \
    'DisplayServices' Shared/PanelBrightness.swift
# The one file that may change the iMac's level or its automatic brightness. On the Mac, SenderBrightness.swift may set the
# level, and nothing may switch automatic brightness.
only "An automatic brightness setter outside Receiver/BrightnessControl.swift" \
    'PanelBrightness[[:space:]]*\.[[:space:]]*setAutomatic' Receiver/BrightnessControl.swift
only "A level setter outside Receiver/BrightnessControl.swift and Sender/SenderBrightness.swift" \
    'PanelBrightness[[:space:]]*\.[[:space:]]*setLevel' Receiver/BrightnessControl.swift Sender/SenderBrightness.swift
# Ways to reach a setter that the rule above would not see.
only "PanelBrightness.self" \
    'PanelBrightness[[:space:]]*\.[[:space:]]*self([^[:alnum:]_]|$)'
only "An extension of PanelBrightness outside its file" \
    'extension[[:space:]]+PanelBrightness' Shared/PanelBrightness.swift
# A setter call split over two lines.
split=$(find $folders -type f -name '*.swift' -exec awk '
    FNR == 1 { named = 0 }
    named && /^[[:space:]]*[.]?[[:space:]]*(setLevel|setAutomatic)/ && FILENAME != "Receiver/BrightnessControl.swift" &&
        !(FILENAME == "Sender/SenderBrightness.swift" && /setLevel/) {
        print FILENAME ":" FNR ":" $0
    }
    { named = /PanelBrightness[[:space:]]*[.]?[[:space:]]*$/ }
' {} +)
if [ -n "$split" ]; then
    printf 'A brightness setter outside the files meant for it:\n%s\n' "$split" >&2
    failed=1
fi
# Other ways to set a level. Lendlight never uses them.
only "A forbidden brightness function" \
    'IODisplaySetFloatParameter|CoreDisplay_Display_SetUserBrightness'

[ "$failed" -eq 0 ] && echo "Brightness check passed."
exit "$failed"
