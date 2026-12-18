#!/usr/bin/env bash
# Sign the final, stapled DMG. Changing even one byte invalidates the signature.
set -euo pipefail
cd "$(dirname "$0")/../build/release"
app=export/Thoughts.app
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
version=$(info CFBundleShortVersionString)
build=$(info CFBundleVersion)
minimum=$(info LSMinimumSystemVersion)
account=$(info CFBundleIdentifier)
bin=${SPARKLE_BIN:-../../build/sparkle/bin}
[[ "$version" =~ ^[0-9]+(\.[0-9]+)+$ && "$build" =~ ^[0-9]+$ ]]
[[ "$("$bin/generate_keys" --account "$account" -p)" == "$(info SUPublicEDKey)" ]] || {
  echo "Sparkle Keychain key does not match the app." >&2
  exit 1
}
xcrun stapler validate "$app"
xcrun stapler validate Thoughts.dmg
spctl --assess --type execute -vv "$app"
spctl --assess --type open --context context:primary-signature -vv Thoughts.dmg
sign() { "$bin/sign_update" --account "$account" "$@"; }
signature=$(sign -p Thoughts.dmg)
sign --verify Thoughts.dmg "$signature"
cat >appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Thoughts for Mac</title>
    <item>
      <title>Thoughts $version</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %T +0000')</pubDate>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/Neel-Sh/Thoughts/releases/download/v$version/Thoughts.dmg"
        length="$(stat -f %z Thoughts.dmg)" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
XML
sign appcast.xml
sign --verify appcast.xml
shasum -a 256 Thoughts.dmg >Thoughts.dmg.sha256
