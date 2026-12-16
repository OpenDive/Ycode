#!/bin/sh
# Builds NetFetch.app (NetFetch/), the Network inspector's sample app, for the
# iOS simulator (docs/beta7/b7-netinspect.md). Runs on macOS only.
#   OUT=<dir> Samples/NetSamples/build.sh   ->  <dir>/NetFetch.app (default: NetSamples/out)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out="${OUT:-$here/out}"
[ "$(uname -s)" = "Darwin" ] || { echo "Samples/NetSamples/build.sh: needs macOS" >&2; exit 1; }
app="$out/NetFetch.app"
rm -rf "$app"
mkdir -p "$app"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios27.0-simulator -fobjc-arc -O2 -Wall -Wextra -Werror -Wno-deprecated-declarations \
    -framework UIKit -framework Foundation -framework Security -o "$app/NetFetch" "$here/NetFetch/main.m"
cp "$here/NetFetch/Info.plist" "$app/Info.plist"
echo "$app: $(wc -c < "$app/NetFetch" | tr -d ' ') bytes"
