#!/bin/sh
set -eu

project=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/ghost-cable-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
trap 'exit 1' HUP INT TERM

/usr/bin/xcrun --sdk macosx clang -fobjc-arc -O2 -mmacosx-version-min=14.2 \
    -I "$project/src" "$project/tests/test.m" "$project/src/GCMicrophone.m" -framework CoreMedia -framework AVFAudio -framework AVFoundation -framework Cocoa -framework CoreAudio \
    -framework AudioToolbox -o "$scratch/test"
for layout in interleaved planar; do
    "$scratch/test" "$scratch/$layout.wav" "$layout"
done

"$project/tests/export.sh"

/usr/bin/xcrun --sdk macosx clang -fobjc-arc -O2 -mmacosx-version-min=14.2 \
    "$project/tests/meeting.m" -framework CoreMedia -framework AVFAudio -framework AVFoundation -framework Cocoa -framework CoreAudio \
    -framework AudioToolbox -o "$scratch/room"
"$scratch/room" "$scratch/room.wav"
