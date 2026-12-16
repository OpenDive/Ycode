#!/bin/sh
# Builds Ycode's UI agent, libYcodeUIAgent.dylib (uiagent/; docs/beta7/b7-simagent.md
# §3), for the iOS simulator platform. Runs on macOS only (the iOS simulator
# SDK's public headers and stubs). ycode-simd stages it into each device and
# inserts it into the apps it launches; it answers `ycrun ui` and the MCP
# simulator tools with the app's accessibility elements.
#   out/libYcodeUIAgent.dylib
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out="${OUT:-$here/out}"
[ "$(uname -s)" = "Darwin" ] || { echo "SimGuestAgents/build-uiagent.sh: needs macOS" >&2; exit 1; }
mkdir -p "$out"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios27.0-simulator -fobjc-arc -O2 -Wall -Wextra -Werror \
    -dynamiclib -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics -framework UserNotifications \
    -install_name @rpath/libYcodeUIAgent.dylib -o "$out/libYcodeUIAgent.dylib" "$here/uiagent/YcodeUIAgent.m"
echo "$out/libYcodeUIAgent.dylib: $(wc -c < "$out/libYcodeUIAgent.dylib" | tr -d ' ') bytes"
echo "SimGuestAgents/build-uiagent.sh: ok"
