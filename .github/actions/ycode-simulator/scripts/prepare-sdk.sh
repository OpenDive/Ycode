#!/bin/sh
# Step 4: the user's SDK and the build tools (docs/CI-LINUX.md §3.4).
#
# Building an iOS app on Linux uses the user's own copy of Xcode's
# simulator platform and toolchain resources (`YCODE_USER_SDK`), which
# neither Ycode nor this action ships, downloads or caches. The tests also
# load XCTest from it. Ycode's recipe is ycode/scripts/ycode-ios-build-linux.
#
# Environment:
#   YCODE_USER_SDK     a developer folder with Platforms/<Platform>Simulator.platform and
#                      Toolchains/XcodeDefault.xctoolchain/usr/lib/{swift,clang} (required)
#   YCODE_CI_PLATFORM  iOS (default), watchOS, tvOS or visionOS
#   YCODE_LD64         an upstream ld64.lld (default: the newest /usr/lib/llvm-*/bin/ld64.lld;
#                      on GitHub's hosted runners lld-18 is installed when none is there)
#   YCODE_SWIFT_BIN    the Swift toolchain's bin folder (default: swiftly's newest, else the swift on PATH)
set -eu
. "$(dirname "$0")/lib.sh"

ci_group "Check the SDK and the build tools"
sdk=${YCODE_USER_SDK:-}
[ -n "$sdk" ] || ci_fail "No SDK: set sdk-path (YCODE_USER_SDK) to a folder on this runner with your own copy of Xcode's Platforms/iPhoneSimulator.platform and Toolchains/XcodeDefault.xctoolchain (docs/CI-LINUX.md §3.4)."
[ -d "$sdk" ] || ci_fail "sdk-path $sdk does not exist on this runner."
sdk=$(cd "$sdk" && pwd)
case ${YCODE_CI_PLATFORM:-iOS} in
    iOS) plat=iPhoneSimulator ;;
    watchOS) plat=WatchSimulator ;;
    tvOS) plat=AppleTVSimulator ;;
    visionOS) plat=XRSimulator ;;
    *) ci_fail "platform must be iOS, watchOS, tvOS or visionOS" ;;
esac
[ -d "$sdk/Platforms/$plat.platform" ] || ci_fail "sdk-path has no Platforms/$plat.platform."
tc=$sdk/Toolchains/XcodeDefault.xctoolchain
[ -d "$tc/usr/lib/swift" ] || ci_fail "sdk-path has no Toolchains/XcodeDefault.xctoolchain/usr/lib/swift."
ls "$tc"/usr/lib/clang/*/lib/darwin/libclang_rt.*sim.a > /dev/null 2>&1 ||
    ci_fail "sdk-path has no Toolchains/XcodeDefault.xctoolchain/usr/lib/clang/<version>/lib/darwin/libclang_rt.*sim.a."
sdkver=$(ls -d "$sdk/Platforms/$plat.platform/Developer/SDKs/"*.sdk 2> /dev/null | sed 's|.*/||' | sort -V | tail -n 1)
ci_log "SDK: $plat.platform ($sdkver)"

# The linker: swift.org's lld refuses Apple targets; LLVM's own ld64.lld does not.
ld64=${YCODE_LD64:-$(ls -1 /usr/lib/llvm-*/bin/ld64.lld 2> /dev/null | sort -V | tail -n 1)}
if [ ! -x "${ld64:-/nonexistent}" ] && ci_github_hosted && sudo -n true 2> /dev/null; then
    ci_log "installing lld-18 (LLVM's ld64.lld)"
    sudo apt-get install -y -qq lld-18 > /dev/null
    ld64=/usr/lib/llvm-18/bin/ld64.lld
fi
[ -x "${ld64:-/nonexistent}" ] || ci_fail "No ld64.lld: install LLVM's lld (apt-get install lld-18), or set YCODE_LD64."

# Swift: the toolchain's real bin folder (not swiftly's proxy).
swiftbin=${YCODE_SWIFT_BIN:-$(ls -d "$HOME"/.local/share/swiftly/toolchains/*/usr/bin 2> /dev/null | sort -V | tail -n 1)}
if [ -z "$swiftbin" ] && command -v swift > /dev/null 2>&1; then
    swiftbin=$(dirname "$(readlink -f "$(command -v swift)")")
fi
[ -x "${swiftbin:-/nonexistent}/swiftc" ] || ci_fail "No Swift toolchain: install Swift 6.4 (install-swift), or set YCODE_SWIFT_BIN."

ci_set YCODE_USER_SDK "$sdk"
ci_set YCODE_LD64 "$ld64"
ci_set YCODE_SWIFT_BIN "$swiftbin"
ci_log "linker: $ld64; Swift: $("$swiftbin/swiftc" --version 2>&1 | head -n 1)"
ci_endgroup
ci_summary "| SDK | $plat ${sdkver%.sdk} (the user's copy on the runner), LLVM ld64.lld |"
