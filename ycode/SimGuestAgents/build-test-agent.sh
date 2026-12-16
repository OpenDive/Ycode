#!/bin/sh
# Builds Ycode's hosted-test agent, libYcodeTestAgent.dylib
# (Sources/YcodeTestAgent and Sources/CYcodeTestAgentLoader; specs/ide/testing.md
# "Ycode implementation"), for the iOS simulator platform. The agent links
# neither XCTest nor Testing; on the simulator it also carries Ycode's UI
# automation for UI test bundles (UIAutomation.swift).
#   out/iphonesimulator/libYcodeTestAgent.dylib
# ycodebuild finds it in iphonesimulator/ next to itself, or through
# YCODE_TEST_AGENT_IPHONESIMULATOR:
#   OUT=.build/debug SimGuestAgents/build-test-agent.sh      (from ycode/)
#
# macOS: Xcode's iOS simulator SDK (xcrun). Linux: the user's own SDK copy,
# as scripts/ycode-ios-build-linux uses it (never committed or shipped):
#   YCODE_USER_SDK   developer folder with Platforms/iPhoneSimulator.platform and
#                    Toolchains/XcodeDefault.xctoolchain (usr/lib/swift, usr/lib/clang)
#   YCODE_LD64       an upstream ld64.lld (default: the newest /usr/lib/llvm-*/bin/ld64.lld)
#   YCODE_SWIFT_BIN  the Swift toolchain's bin folder (default: swiftly's newest toolchain)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
src="$here/../Sources"
out="${OUT:-$here/out}/iphonesimulator"
target="${TARGET:-arm64-apple-ios17.0-simulator}"
mkdir -p "$out/obj-test-agent"
if [ "$(uname -s)" = "Darwin" ]; then
    CC="xcrun --sdk iphonesimulator clang"
    SWIFTC="xcrun --sdk iphonesimulator swiftc"
    SDKFLAGS=""
    CSDK=""
    LDFLAGS=""
else
    : "${YCODE_USER_SDK:?set YCODE_USER_SDK to your own copy of the iOS simulator SDK (see the header)}"
    sdks="$YCODE_USER_SDK/Platforms/iPhoneSimulator.platform/Developer/SDKs"
    sdk=$(ls -d "$sdks"/iPhoneSimulator[0-9]*.sdk 2>/dev/null | sort -V | tail -1)
    [ -n "$sdk" ] || sdk="$sdks/iPhoneSimulator.sdk"
    [ -d "$sdk" ] || { echo "no iPhoneSimulator SDK in $sdks" >&2; exit 2; }
    tc="$YCODE_USER_SDK/Toolchains/XcodeDefault.xctoolchain/usr/lib"
    rt=$(ls -1 "$tc"/clang/*/lib/darwin/libclang_rt.iossim.a 2>/dev/null | sort -V | tail -1)
    [ -f "$rt" ] || { echo "no libclang_rt.iossim.a in $tc/clang" >&2; exit 2; }
    ld=${YCODE_LD64:-$(ls -1 /usr/lib/llvm-*/bin/ld64.lld 2>/dev/null | sort -V | tail -1)}
    [ -x "$ld" ] || { echo "no ld64.lld (set YCODE_LD64)" >&2; exit 2; }
    bin=${YCODE_SWIFT_BIN:-$(ls -d "$HOME"/.local/share/swiftly/toolchains/*/usr/bin 2>/dev/null | sort -V | tail -1)}
    CC="$bin/clang"
    SWIFTC="$bin/swiftc"
    CSDK="-isysroot $sdk"
    SDKFLAGS="-sdk $sdk -resource-dir $tc/swift -module-cache-path $out/obj-test-agent/cache"
    LDFLAGS="-use-ld=lld -ld-path=$ld -Xlinker $rt"
fi
# shellcheck disable=SC2086
$CC -target "$target" $CSDK -O2 -Wall -Wextra -Werror \
    -I "$src/CYcodeTestAgentLoader/include" -c -o "$out/obj-test-agent/loader.o" "$src/CYcodeTestAgentLoader/loader.c"
# shellcheck disable=SC2086
$SWIFTC -target "$target" $SDKFLAGS -O -module-name YcodeTestAgent -parse-as-library -swift-version 5 \
    -emit-library -Xlinker -install_name -Xlinker @rpath/libYcodeTestAgent.dylib $LDFLAGS \
    -o "$out/libYcodeTestAgent.dylib" "$src"/YcodeTestAgent/*.swift "$out/obj-test-agent/loader.o"
rm -rf "$out/obj-test-agent"
echo "$out/libYcodeTestAgent.dylib: $(wc -c < "$out/libYcodeTestAgent.dylib" | tr -d ' ') bytes"
echo "SimGuestAgents/build-test-agent.sh: ok"
