#!/bin/sh
# Generates Lendlight.xcodeproj from project.yml.
set -eu
cd "$(dirname "$0")/.."

# .env is optional: unsigned builds, as in CI, need no team.
if [ -f .env ]; then
    . ./.env
fi
# XcodeGen leaves ${DEVELOPMENT_TEAM} as written unless the variable exists.
export DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"

xcodegen generate
