# Maintainer guide

Keep the Sparkle signing key in Keychain (account ghost-cable-updates). Back it up securely outside this repository. Losing it can prevent updates. A fork must use its own key, feed, activity endpoint and KV binding before distribution.

1. Increment CFBundleVersion, run ./distribution/setup.sh, ./build.sh, bash tests/test.sh and node distribution/test.mjs. Review and push the source.
2. Run these commands after any Developer ID signing and notarization.

    b=$(plutil -extract CFBundleVersion raw src/Info.plist)
    ditto -c -k --noextattr --noqtn --norsrc --keepParent "Ghost Cable.app" "GhostCable-$b.zip"
    ./distribution/feed.sh
    git tag "build-$b"
    git push origin "build-$b"
    gh release create "build-$b" "GhostCable-$b.zip" --verify-tag --title "Ghost Cable build $b" --generate-notes

3. Verify the public asset. From distribution, run wrangler pages deploy site --project-name ghost-cable --branch main. Check https://ghost-cable.pages.dev/appcast.xml and test from a previous build. Keep old releases available.

## Anonymous activity

Run ./distribution/count.sh with the authorized Wrangler account. KV entries expire 30 days after the most recent successful heartbeat. Counts are approximate. Updates may take time to propagate, offline users and opt-outs are missing, and reinstalling or using multiple Macs can create duplicate IDs. This anonymous endpoint cannot authenticate a person or prevent synthetic counts. There is no public endpoint for listing identifiers.

KV Free has an account-wide limit of 1,000 writes per day. Check Cloudflare usage and migrate before approaching that number. Do not use this counter for billing.
