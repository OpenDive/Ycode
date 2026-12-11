#!/bin/sh
# Step 2: install Ycode (docs/CI-LINUX.md §3.2).
#
# The simulator tree (ycode-simd, the shim, the host libraries, the shader
# translator, the guest tools) always comes from Ycode's aarch64 release
# tarball, which is made to run on plain distributions. The command-line
# tools that drive it (ycrun, ycode) come from the same tarball when they
# start on this runner; where they do not (the tarball's Foundation needs a
# newer C library and OpenSSL than Ubuntu 24.04 has), they are built from
# Ycode's source at the same version, once, and kept in the tools folder.
#
# Environment:
#   YCODE_CI_VERSION       Ycode release, e.g. 1.0.0-beta.7 (default: ycode/VERSION of the checkout the action came with)
#   YCODE_CI_YCODE_PATH    an unpacked Ycode release folder on this runner (no download)
#   YCODE_CI_TARBALL       a Ycode-<version>-aarch64.tar.xz on this runner (no download)
#   YCODE_CI_TARBALL_SHA256  its SHA-256 (else SHA256SUMS.txt next to it is used, if there)
#   YCODE_CI_RELEASE_BASE  where releases are downloaded from (default: the GitHub release of the version)
#   YCODE_CI_TOOLS_DIR     where the release is unpacked and the CLI build kept (default: $YCODE_DATA/ci-tools)
#   YCODE_CI_BUILD_CLI     auto (default) | always | never: build ycrun and ycode from source
#   YCODE_CI_SOURCE        a Ycode source checkout (default: the one the action came with)
#   YCODE_CI_JOBS          parallel jobs for that build (default: the CPU count)
set -eu
. "$(dirname "$0")/lib.sh"

ci_group "Install Ycode"
t0=$(date +%s)
data=${YCODE_DATA:?run check-host.sh first}
tools=${YCODE_CI_TOOLS_DIR:-$data/ci-tools}
mkdir -p "$tools"
tools=$(cd "$tools" && pwd)

version=${YCODE_CI_VERSION:-}
if [ -z "$version" ] && [ -f "$YCODE_CI_CHECKOUT/ycode/VERSION" ]; then
    version=$(tr -d ' \n' < "$YCODE_CI_CHECKOUT/ycode/VERSION")
fi

# 1. The release folder.
how=""
if [ -n "${YCODE_CI_YCODE_PATH:-}" ]; then
    tree=$(cd "$YCODE_CI_YCODE_PATH" && pwd)
    how="the folder given ($tree)"
else
    [ -n "$version" ] || ci_fail "No Ycode version: set version (YCODE_CI_VERSION), or ycode-path / ycode-tarball."
    top=Ycode-$version-aarch64
    tree=$tools/$top
    if [ -f "$tree/.ycode-ci-unpacked" ]; then
        how="release $version, unpacked earlier in $tools"
    else
        dl=$YCODE_CI_WORK/download
        rm -rf "$dl"
        mkdir -p "$dl"
        if [ -n "${YCODE_CI_TARBALL:-}" ]; then
            [ -f "$YCODE_CI_TARBALL" ] || ci_fail "ycode-tarball: $YCODE_CI_TARBALL does not exist"
            tarball=$YCODE_CI_TARBALL
            sums=$(dirname "$tarball")/SHA256SUMS.txt
            how="the tarball given"
        else
            base=${YCODE_CI_RELEASE_BASE:-https://github.com/MarcoDotIO/Ycode/releases/download/v$version}
            ci_log "downloading $top.tar.xz from $base"
            curl -fsSL --retry 3 -o "$dl/$top.tar.xz" "$base/$top.tar.xz" ||
                ci_fail "Could not download $base/$top.tar.xz. Is $version a Ycode release with an aarch64 tarball?"
            curl -fsSL --retry 3 -o "$dl/SHA256SUMS.txt" "$base/SHA256SUMS.txt" ||
                ci_fail "Could not download $base/SHA256SUMS.txt"
            tarball=$dl/$top.tar.xz
            sums=$dl/SHA256SUMS.txt
            how="release $version, downloaded"
        fi
        # The checksum: given, else the release's list.
        name=$(basename "$tarball")
        if [ -n "${YCODE_CI_TARBALL_SHA256:-}" ]; then
            printf '%s  %s\n' "$YCODE_CI_TARBALL_SHA256" "$tarball" | sha256sum -c - > /dev/null ||
                ci_fail "$name does not match the SHA-256 given"
            how="$how, SHA-256 checked"
        elif [ -f "$sums" ]; then
            line=$(grep -E "[[:space:]]\\*?$name\$" "$sums" || true)
            [ -n "$line" ] || ci_fail "$name is not listed in $sums"
            (cd "$(dirname "$tarball")" && printf '%s\n' "$line" | sha256sum -c - > /dev/null) ||
                ci_fail "$name does not match its SHA256SUMS.txt entry"
            how="$how, SHA-256 checked"
        else
            ci_warn "$name: no SHA-256 to check it against (give ycode-tarball-sha256, or put SHA256SUMS.txt next to it)"
        fi
        rm -rf "$tree" "$tools/.unpack"
        mkdir -p "$tools/.unpack"
        tar -xJf "$tarball" -C "$tools/.unpack"
        unpacked=$(find "$tools/.unpack" -mindepth 1 -maxdepth 1 -type d | head -n 1)
        [ -n "$unpacked" ] || ci_fail "$name holds no folder"
        mv "$unpacked" "$tree"
        rm -rf "$tools/.unpack" "$dl"
        : > "$tree/.ycode-ci-unpacked"
    fi
fi
ci_log "Ycode: $how"

# 2. The simulator tree must be there and start here.
sim=$tree/lib/ycode-sim
for f in bin/ycode-sim bin/ycode-simhost lib/ycode-sim/.build/release/ycode-simd lib/ycode-sim/scripts/ycode-sim.sh; do
    [ -x "$tree/$f" ] || ci_fail "The Ycode folder $tree has no $f: is it an aarch64 release of 1.0.0-beta.5 or later?"
done
[ -s "$sim/SimShim/out/guest-tests/stage7/ylaunch" ] ||
    ci_fail "The Ycode folder has no guest tools ($sim/SimShim/out/guest-tests/stage7/ylaunch): devices would boot but could not run apps or tests."
simd_version=$("$sim/.build/release/ycode-simd" --version 2>&1) ||
    ci_fail "ycode-simd from $tree does not start here: $simd_version"
ci_log "simulator: $simd_version"

# 3. ycrun and ycode: the release's, or built from source.
starts() { "$1" --version > /dev/null 2>&1; }
mode=${YCODE_CI_BUILD_CLI:-auto}
cli=$tree/bin
why=""
case $mode in
    always) why="build-cli is always" ;;
    never) ;;
    auto)
        for t in ycrun ycode; do
            if [ ! -x "$tree/bin/$t" ]; then
                why="the release has no $t"
            elif ! starts "$tree/bin/$t"; then
                why="the release's $t does not start on this runner ($("$tree/bin/$t" --version 2>&1 | head -n 1))"
            fi
        done
        ;;
    *) ci_fail "build-cli must be auto, always or never (not $mode)" ;;
esac
if [ -n "$why" ]; then
    src=${YCODE_CI_SOURCE:-$YCODE_CI_CHECKOUT}
    [ -f "$src/ycode/Package.swift" ] || ci_fail "$why, and there is no Ycode source to build them from (set YCODE_CI_SOURCE to a Ycode checkout of $version)."
    command -v swift > /dev/null 2>&1 || ci_fail "$why; building them needs Swift 6.4 on PATH (the action's install-swift does this on GitHub's runners)."
    srcver=$(tr -d ' \n' < "$src/ycode/VERSION")
    [ -z "$version" ] || [ "$srcver" = "$version" ] ||
        ci_warn "The Ycode source is $srcver and the simulator tree $version: use the same version for both."
    out=$tools/cli-$srcver
    if [ "$mode" != always ] && starts "$out/bin/ycrun" && starts "$out/bin/ycode"; then
        ci_log "ycrun and ycode: built earlier ($out)"
    else
        ci_log "$why: building ycrun and ycode $srcver from source (once; kept in $out)"
        b0=$(date +%s)
        jobs=${YCODE_CI_JOBS:-$(nproc)}
        scratch=$tools/cli-build
        for p in ycrun ycode; do
            (cd "$src/ycode" && swift build -c release --static-swift-stdlib -j "$jobs" --scratch-path "$scratch" --product "$p") ||
                ci_fail "Building $p from $src failed (see above)."
        done
        bindir=$(cd "$src/ycode" && swift build -c release --static-swift-stdlib --scratch-path "$scratch" --show-bin-path)
        rm -rf "$out"
        mkdir -p "$out/bin"
        cp "$bindir/ycrun" "$bindir/ycode" "$out/bin/"
        # The build folder is several GB; only the two programs are kept.
        rm -rf "$scratch"
        ci_log "built in $(ci_duration "$b0")"
    fi
    cli=$out/bin
fi
starts "$cli/ycrun" || ci_fail "ycrun ($cli/ycrun) does not start: $("$cli/ycrun" --version 2>&1 | head -n 2)"
starts "$cli/ycode" || ci_fail "ycode ($cli/ycode) does not start: $("$cli/ycode" --version 2>&1 | head -n 2)"

# 4. One folder on PATH with every tool the later steps call.
bin=$YCODE_CI_WORK/bin
rm -rf "$bin"
mkdir -p "$bin"
ln -s "$cli/ycrun" "$bin/ycrun"
ln -s "$cli/ycode" "$bin/ycode"
for t in ycode-simhost ycode-sim ycode-swb ycodebuild ycode-sim-viewer; do
    [ -x "$tree/bin/$t" ] && ln -s "$tree/bin/$t" "$bin/$t"
done
ios_build=$tree/scripts/ycode-ios-build-linux
[ -x "$ios_build" ] || ios_build=${YCODE_CI_SOURCE:-$YCODE_CI_CHECKOUT}/ycode/scripts/ycode-ios-build-linux
ci_path "$bin"

ci_set YCODE_CI_VERSION "${version:-$("$bin/ycrun" --version 2>&1 | awk '{print $NF}')}"
ci_set YCODE_CI_TREE "$tree"
ci_set YCODE_CI_SIM_TREE "$sim"
ci_set YCRUN "$bin/ycrun"
ci_set YCODE "$bin/ycode"
[ -x "$tree/bin/ycode-swb" ] && ci_set YCODE_SWB "$tree/bin/ycode-swb"
ci_set YCODE_CI_IOS_BUILD "$ios_build"
ci_log "ycrun: $("$bin/ycrun" --version 2>&1 | head -n 1) ($cli)"
ci_endgroup
cli_note="the release's"
[ "$cli" = "$tree/bin" ] || cli_note="built from source"
ci_summary "| Ycode | $how; ycrun and ycode $cli_note; $(ci_duration "$t0") |"
