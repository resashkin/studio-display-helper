#!/bin/zsh
# Local dev loop: build signed with your Apple Development identity (so macOS keeps the
# Accessibility / System Audio Recording grants), install to /Applications and restart.
set -e
cd "${0:A:h}"
SIGN="Apple Development" ./build.sh "${1:-dev}"
pkill -x StudioDisplayHelper 2>/dev/null && sleep 1 || true
rm -rf /Applications/StudioDisplayHelper.app
cp -R build/StudioDisplayHelper.app /Applications/
open /Applications/StudioDisplayHelper.app
echo deployed
