#!/usr/bin/env bash
# Publish the signed assets together so the latest release always contains the feed.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=Neel-Sh/Thoughts
revision=$(git rev-parse HEAD)
[[ -z "$(git status --porcelain)" && "$revision" == "$(git ls-remote origin refs/heads/main | cut -f1)" ]] || {
  echo "Commit and push the release to main first." >&2
  exit 1
}
cd build/release
[[ "$revision" == "$(cat revision)" ]] || { echo "Rebuild from the pushed commit."; exit 1; }
info=export/Thoughts.app/Contents/Info.plist
version=$(plutil -extract CFBundleShortVersionString raw "$info")
build=$(plutil -extract CFBundleVersion raw "$info")
latest=$(gh release view -R "$repo" --json tagName --jq .tagName)
previous=1
if [[ "$latest" != v1.0 ]]; then
  gh release download "$latest" -R "$repo" -p appcast.xml -O previous.xml --clobber
  previous=$(xmllint --xpath 'string(/rss/channel/item[1]/*[local-name()="version"])' previous.xml)
fi
[[ "$previous" =~ ^[0-9]+$ && "$build" -gt "$previous" ]] || {
  echo "Increase the Mac build number beyond $previous." >&2
  exit 1
}
shasum -a 256 -c Thoughts.dmg.sha256
gh release create "v$version" -R "$repo" --target "$revision" --latest \
  --title "Thoughts $version for Mac" --notes-file "${1:?Pass an absolute path to the release notes}" \
  Thoughts.dmg Thoughts.dmg.sha256 appcast.xml
