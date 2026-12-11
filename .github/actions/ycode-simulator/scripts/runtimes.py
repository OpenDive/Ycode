"""Finds a simulator runtime for the ycode-simulator action (docs/CI-LINUX.md §3.3).

usage: python3 -I runtimes.py <platform> <wanted version or build, or ""> <RuntimeRoot or folder>...

Each argument after the first two is a RuntimeRoot, a folder holding one
(`<folder>/RuntimeRoot`, Ycode's layout), or a folder of such folders
(`$YCODE_DATA/runtimes`). A runtime is known by its
`System/Library/CoreServices/SystemVersion.plist`. The wanted value is a
build (24A94401), a version (27.1, or 27 for the newest 27.x), or empty for
the newest. Prints `<RuntimeRoot>\t<platform>\t<version>\t<build>` for the
choice and exits 0, or prints the runtimes it saw on standard error and
exits 1.
"""

import os
import plistlib
import re
import sys

PLATFORMS = {
    "ios": "iOS", "iphone os": "iOS", "iphoneos": "iOS",
    "watchos": "watchOS", "watch os": "watchOS",
    "tvos": "tvOS", "apple tv os": "tvOS", "appletvos": "tvOS",
    "visionos": "visionOS", "xros": "visionOS",
}


def platform_name(name):
    return PLATFORMS.get(name.strip().lower(), name.strip())


def read(root):
    path = os.path.join(root, "System/Library/CoreServices/SystemVersion.plist")
    try:
        with open(path, "rb") as f:
            info = plistlib.load(f)
    except (OSError, plistlib.InvalidFileException, ValueError):
        return None
    if not os.path.exists(os.path.join(root, "sbin/launchd_sim")):
        return None
    return (os.path.abspath(root), platform_name(str(info.get("ProductName", ""))),
            str(info.get("ProductVersion", "")), str(info.get("ProductBuildVersion", "")))


def candidates(paths):
    seen = []
    for p in paths:
        for root in (p, os.path.join(p, "RuntimeRoot")):
            r = read(root)
            if r:
                seen.append(r)
                break
        else:
            try:
                names = sorted(os.listdir(p))
            except OSError:
                continue
            for n in names:
                if n.startswith("."):
                    continue
                r = read(os.path.join(p, n, "RuntimeRoot"))
                if r:
                    seen.append(r)
    return seen


def version_key(v):
    return [int(x) if x.isdigit() else 0 for x in v.split(".")]


def build_key(b):
    return [int(x) if x.isdigit() else x for x in re.findall(r"\d+|\D+", b)]


def main(argv):
    if len(argv) < 3:
        print(__doc__.strip(), file=sys.stderr)
        return 64
    platform, wanted, paths = platform_name(argv[0]), argv[1].strip(), argv[2:]
    seen = candidates(paths)
    fits = [r for r in seen if r[1].lower() == platform.lower()]
    if wanted:
        if re.fullmatch(r"\d+[A-Z]\d+[a-z]?", wanted):
            fits = [r for r in fits if r[3] == wanted]
        else:
            fits = [r for r in fits if r[2] == wanted or r[2].startswith(wanted + ".")]
    if not fits:
        print(f"no {platform} runtime{' ' + wanted if wanted else ''} in: {', '.join(paths) or '(nothing given)'}", file=sys.stderr)
        for r in seen:
            print(f"  seen: {r[1]} {r[2]} ({r[3]}) at {r[0]}", file=sys.stderr)
        return 1
    best = max(fits, key=lambda r: (version_key(r[2]), build_key(r[3])))
    print("\t".join(best))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
