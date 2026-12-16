#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(plutil -extract CFBundleVersion raw src/Info.plist)
version=$(plutil -extract CFBundleShortVersionString raw src/Info.plist)
archive="${1:-GhostCable-$build.zip}"
test "$(basename "$archive")" = "GhostCable-$build.zip"
test "$(.deps/bin/generate_keys --account ghost-cable-updates -p)" = "$(plutil -extract SUPublicEDKey raw src/Info.plist)"
signature=$(.deps/bin/sign_update --account ghost-cable-updates "$archive")
sig=$(echo "$signature" | cut -d '"' -f2)
.deps/bin/sign_update --account ghost-cable-updates --verify "$archive" "$sig"
mkdir -p distribution/site
cp distribution/activity.mjs distribution/site/_worker.js
echo '/ https://github.com/Rynos-DOP/ghost-cable/releases/latest 302' > distribution/site/_redirects
echo '{"version":1,"include":["/active"],"exclude":[]}' > distribution/site/_routes.json
cat >distribution/site/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel><title>Ghost Cable</title>
<item><title>Ghost Cable $version · Build $build</title>
<sparkle:version>$build</sparkle:version>
<sparkle:shortVersionString>$version ($build)</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>14.2</sparkle:minimumSystemVersion>
<enclosure url="https://github.com/Rynos-DOP/ghost-cable/releases/download/build-$build/GhostCable-$build.zip" $signature type="application/zip"/>
</item></channel></rss>
XML
