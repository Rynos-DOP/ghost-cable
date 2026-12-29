#!/bin/sh
set -eu

project=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ghost-cable-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
"$project/rust-build.sh" "$scratch"
trap 'exit 1' HUP INT TERM

/usr/bin/xcrun --sdk macosx clang -fobjc-arc -O2 -mmacosx-version-min=14.2 \
    -I "$project/src" "$project/tests/test.m" "$project/src/GCMicrophone.m" -framework CoreMedia -framework AVFAudio -framework AVFoundation -framework Cocoa -framework CoreAudio \
    -framework AudioToolbox "$scratch/libghost.a" "$project/vendor/libmp3lame.0.dylib" -Wl,-rpath,"$project/vendor" -framework Security -framework SystemConfiguration -o "$scratch/test"
for layout in interleaved planar; do
    "$scratch/test" "$scratch/$layout.wav" "$layout"
done

"$project/tests/export.sh"

/usr/bin/xcrun --sdk macosx clang -fobjc-arc -O2 -mmacosx-version-min=14.2 \
    "$project/tests/meeting.m" -framework CoreMedia -framework AVFAudio -framework AVFoundation -framework Cocoa -framework CoreAudio \
    -framework AudioToolbox "$scratch/libghost.a" "$project/vendor/libmp3lame.0.dylib" -Wl,-rpath,"$project/vendor" -framework Security -framework SystemConfiguration -o "$scratch/room"
"$scratch/room" "$scratch/room.wav"

rustc --edition=2021 --test "$project/src/audio.rs" -o "$scratch/core-tests" -C link-arg="$project/vendor/libmp3lame.0.dylib" -C link-arg="-Wl,-rpath,$project/vendor"
"$scratch/core-tests"
xcrun clang -O2 -fobjc-arc "$project/tests/auto.m" -framework Foundation "$scratch/libghost.a" "$project/vendor/libmp3lame.0.dylib" -Wl,-rpath,"$project/vendor" -framework Security -framework SystemConfiguration -o "$scratch/auto"
"$scratch/auto"
xcrun clang -O2 -fobjc-arc "$project/tests/conversation.m" -framework Foundation -framework NaturalLanguage -L"$project/vendor" -lsherpa-onnx-c-api -Wl,-rpath,"$project/vendor" -o "$scratch/conversation"
(cd "$project" && "$scratch/conversation")
xcrun clang -O2 -fobjc-arc "$project/tests/stereo.m" -framework Cocoa -framework AVFoundation -framework AVFAudio -o "$scratch/stereo"
"$scratch/stereo"
