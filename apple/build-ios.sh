#!/bin/sh
# Builds Inkwell for iOS, on a Mac with Xcode (the workflow uses GitHub's
# macOS runner).
#
#   apple/build-ios.sh OUT
#
# OUT gets Inkwell-iOS.tipa, for TrollStore or a jailbroken iPhone or iPad
# (iOS 14 or newer). It isn't signed by Apple: no Apple account is needed or
# used; it's signed with ldid, as TrollStore expects.

set -eu
out=${1:?usage: build-ios.sh OUT}
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
out=$(cd "$out" && pwd)

command -v xcodegen >/dev/null || brew install xcodegen >/dev/null
command -v ldid >/dev/null || brew install ldid >/dev/null
(cd "$here" && xcodegen generate --quiet)

build=$here/build
rm -rf "$build"
log=$build.log
xcodebuild -project "$here/Inkwell.xcodeproj" -scheme Inkwell -configuration Release -sdk iphoneos \
    -derivedDataPath "$build" CODE_SIGNING_ALLOWED=NO build >"$log" 2>&1 \
    || { grep -E "error:" "$log" | head -n 60; tail -n 40 "$log"; exit 1; }

app=$build/Build/Products/Release-iphoneos/Inkwell.app
[ -d "$app" ] || { echo "build-ios: the app wasn't built" >&2; exit 1; }

# No network code: nothing in the app links Apple's networking.
if nm -u "$app/Inkwell" 2>/dev/null | grep -E "_OBJC_CLASS_\\\$_(NSURLSession|NSURLConnection)|_nw_connection|_CFSocket" >/dev/null; then
    echo "build-ios: Inkwell has network code in it" >&2
    exit 1
fi

ldid -S "$app/Inkwell"
pay=$(mktemp -d)
mkdir "$pay/Payload"
cp -R "$app" "$pay/Payload/"
rm -f "$out/Inkwell-iOS.tipa"
(cd "$pay" && zip -qr "$out/Inkwell-iOS.tipa" Payload)
rm -rf "$pay"
(cd "$out" && shasum -a 256 Inkwell-iOS.tipa >Inkwell-iOS.tipa.sha256)
echo "build-ios: Inkwell for iOS in $out"
