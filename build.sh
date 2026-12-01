#!/bin/zsh
# Build a universal StudioDisplayHelper.app into ./build and zip it.
#   ./build.sh [version]         ad-hoc signature
#   SIGN="Apple Development" ./build.sh   sign with a keychain identity (keeps permissions between rebuilds)
set -e
cd "${0:A:h}"
VERSION=${1:-$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)}
VERSION=${VERSION:-0.0.0}
SRC=(main.swift displays.swift keyboard.swift audio.swift)
APP=build/StudioDisplayHelper.app
rm -rf build && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
for arch in arm64 x86_64; do
  swiftc -O -target $arch-apple-macos14.4 $SRC -o build/StudioDisplayHelper-$arch
done
lipo -create build/StudioDisplayHelper-* -output $APP/Contents/MacOS/StudioDisplayHelper
rm build/StudioDisplayHelper-*
sed "s/VERSION/$VERSION/g" Info.plist > $APP/Contents/Info.plist
cp AppIcon.icns $APP/Contents/Resources/
ID="-"
[[ -n "$SIGN" ]] && ID=$(security find-identity -v -p codesigning | awk -v s="$SIGN" 'index($0, s) {print $2; exit}')
codesign -s "${ID:--}" --force --timestamp=none $APP
(cd build && ditto -c -k --keepParent StudioDisplayHelper.app StudioDisplayHelper-$VERSION.zip)
echo "built build/StudioDisplayHelper-$VERSION.zip"
