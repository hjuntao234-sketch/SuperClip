#!/bin/bash
# Local, dependency-free build. This script never installs or launches the app.
set -euo pipefail
cd "$(dirname "$0")"

usage() {
    printf '%s\n' 'Usage: ./build.sh [app|test|all]' \
        '  app    Build dist/超级剪贴板.app (default)' \
        '  test   Run isolated AppKit checks and create previews in .build/checks/' \
        '  all    Run the checks, then package the app'
}
action="${1:-app}"
case "$action" in
    app|test|all) ;;
    -h|--help|help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac

if [[ "$(uname -s)" != Darwin ]] || [[ "$(uname -m)" != arm64 ]]; then
    echo "Run this build on an Apple silicon Mac in a native arm64 terminal." >&2
    exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "Install Apple's command line tools with xcode-select --install." >&2
    exit 1
fi

mkdir -p .build/modules
compile() {
    xcrun swiftc -swift-version 5 -target arm64-apple-macos14.0 \
        -module-cache-path .build/modules -whole-module-optimization "$@"
}

run_checks() {
    printf '%s\n' 'Compiling isolated checks…'
    compile -D CLIP_TEST Sources/*.swift Tests/*.swift -o .build/verify
    codesign --force --sign - .build/verify
    (cd .build && ./verify)
}

build_app() {
    local bundle="dist/超级剪贴板.app"
    local contents="$bundle/Contents"
    printf '%s\n' 'Rendering the application icon…'
    compile -parse-as-library Sources/Artwork.swift Tools/MakeIcon.swift -o .build/make-icon
    .build/make-icon .build/SuperClip.iconset
    iconutil --convert icns .build/SuperClip.iconset --output .build/SuperClip.icns
    printf '%s\n' 'Compiling SuperClip…'
    compile -O Sources/*.swift -o .build/SuperClip
    plutil -lint Info.plist
    mkdir -p "$contents/MacOS" "$contents/Resources"
    cp Info.plist "$contents/Info.plist"
    cp .build/SuperClip.icns "$contents/Resources/"
    cp .build/SuperClip "$contents/MacOS/"
    cp LICENSE "$contents/Resources/"
    codesign --force --sign - "$bundle"
    codesign --verify --deep --strict --verbose=2 "$bundle"
    printf 'Built %s\n' "$bundle"
}

case "$action" in
    app) build_app ;;
    test) run_checks ;;
    all) run_checks; build_app ;;
esac
