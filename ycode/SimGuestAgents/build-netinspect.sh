#!/bin/sh
# Builds the Network inspector's in-app agent, libYcodeNetInspect.dylib
# (netinspect/; docs/beta7/b7-netinspect.md), for the iOS simulator platform.
# Runs on macOS only (the iOS simulator SDK's public headers and stubs).
#   out/libYcodeNetInspect.dylib
# Copy it into the guest-tools directory on the simulator host (next to
# libYcodeEnvironmentOverrides.dylib); ycode-simd inserts it into apps it
# launches (NetInspectStaging.swift) unless the device's capture is off.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
out="${OUT:-$here/out}"
[ "$(uname -s)" = "Darwin" ] || { echo "SimGuestAgents/build-netinspect.sh: needs macOS" >&2; exit 1; }
mkdir -p "$out"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios27.0-simulator -fobjc-arc -O2 -Wall -Wextra -Werror \
    -dynamiclib -framework Foundation -install_name @rpath/libYcodeNetInspect.dylib \
    -o "$out/libYcodeNetInspect.dylib" "$here/netinspect/YcodeNetInspect.m"
echo "$out/libYcodeNetInspect.dylib: $(wc -c < "$out/libYcodeNetInspect.dylib" | tr -d ' ') bytes"
echo "SimGuestAgents/build-netinspect.sh: ok"
