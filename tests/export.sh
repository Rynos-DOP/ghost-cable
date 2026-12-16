#!/bin/sh
set -eu
project=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ghost-cable-export.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
"$project/rust-build.sh" "$scratch"
/usr/bin/xcrun --sdk macosx clang -fobjc-arc -O2 -mmacosx-version-min=14.2 -I "$project/src" \
    "$project/tests/export.m" "$project/src/Export.m" -framework Cocoa "$scratch/libghost.a" "$project/vendor/libmp3lame.0.dylib" -Wl,-rpath,"$project/vendor" -framework Security -framework SystemConfiguration \
    -framework AudioToolbox -o "$scratch/test"
"$scratch/test" "$scratch"
