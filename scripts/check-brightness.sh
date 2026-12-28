#!/bin/sh
# Fails if the code reaches the screen's brightness anywhere but in the two places meant for it.
# It reads text only, so it also counts comments, and a renamed or indirect call can get past it.
set -eu
cd "$(dirname "$0")/.."

folders="Sender Receiver Shared CableCore/Sources"
for folder in $folders; do
    [ -d "$folder" ] || { echo "The folder $folder is missing." >&2; exit 1; }
done
failed=0

# only RULE PATTERN [ALLOWED_FILE]: PATTERN may be found in ALLOWED_FILE and nowhere else.
only() {
    found=$(grep -rnE -- "$2" $folders) || [ $? -eq 1 ] || exit 2
    found=$(printf '%s\n' "$found" | awk -F: -v allowed="${3-}" '$0 != "" && $1 != allowed')
    if [ -n "$found" ]; then
        printf '%s:\n%s\n' "$1" "$found" >&2
        failed=1
    fi
}

# The one file that loads Apple's private functions.
only "DisplayServices outside Shared/PanelBrightness.swift" \
    'DisplayServices' Shared/PanelBrightness.swift
# The one file that may change the iMac's level or its automatic brightness.
only "A brightness setter outside Receiver/BrightnessControl.swift" \
    'PanelBrightness[[:space:]]*\.[[:space:]]*(setLevel|setAutomatic)' Receiver/BrightnessControl.swift
# Other ways to set a level. Lendlight never uses them.
only "A forbidden brightness function" \
    'IODisplaySetFloatParameter|CoreDisplay_Display_SetUserBrightness'

[ "$failed" -eq 0 ] && echo "Brightness check passed."
exit "$failed"
