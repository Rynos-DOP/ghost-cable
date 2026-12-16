#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
project=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
"$project/rust-build.sh" "$out"
xcrun clang -fobjc-arc -O2 -mmacosx-version-min=14.2 "$here/benchmark.m" "$project/src/Export.m" -I "$project/tests" -I "$project/src" -framework CoreMedia -framework AVFAudio -framework AVFoundation -framework Cocoa -framework CoreAudio -framework AudioToolbox "$out/libghost.a" "$project/vendor/libmp3lame.0.dylib" -Wl,-rpath,"$project/vendor" -framework Security -framework SystemConfiguration -o "$out/bench"
