#!/bin/bash
# Sign only the final, verified DMG. Publish that exact file before publishing the feed.
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }
[[ $# -ge 1 && $# -le 2 && $(basename "$1") == CatViewer-macOS-Universal.dmg ]] || fail "Usage: $0 CatViewer-macOS-Universal.dmg [release-notes.md]"
: "${SPARKLE_BIN:?Set SPARKLE_BIN to the bin directory from the Sparkle release}"
root=$(cd "$(dirname "$0")/.." && pwd -P)
dmg=$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")
id=org.ehviewer.macos
tools="$SPARKLE_BIN"
work=$(mktemp -d "$root/.appcast.XXXXXX")
volume="$work/volume"
feed="$work/appcast.xml"
source "$root/Scripts/attach-image.sh"
modern=false
if diskutil image create blank --help 2>&1 | grep 'volumeName' >/dev/null; then modern=true; fi
unmount() {
    if $modern; then diskutil eject "$volume" >/dev/null
    else hdiutil detach -quiet "$volume"; fi
}
cleanup() {
    if mount | grep -F " on $volume (" >/dev/null; then unmount; fi
    rm -f "$feed"
    rmdir "$work/volume" 2>/dev/null || true
    rmdir "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if $modern; then
    volume=$(attach_image --readOnly "$dmg")
else
    hdiutil attach -quiet -readonly -nobrowse -mountpoint "$volume" "$dmg"
fi
app="$volume/CatViewer.app"
codesign --verify --deep --strict "$app"
info() { plutil -extract "$1" raw "$app/Contents/Info.plist"; }
[[ $(info CFBundleIdentifier) == "$id" ]] || fail "Unexpected application"
[[ $(info SUPublicEDKey) == "$("$tools/generate_keys" --account "$id" -p)" ]] || fail "Wrong signing key"
version=$(info CFBundleShortVersionString)
build=$(info CFBundleVersion)
minimum=$(info LSMinimumSystemVersion)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[0-9]+$ && $minimum =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || fail "Invalid version"
unmount

# Embed the same release text used for GitHub. The notes are covered by the feed signature.
notes=${2:-"$root/../docs/releases/$version.md"}
[[ -f "$notes" && -s "$notes" ]] && grep -q '[^[:space:]]' "$notes" || fail "Missing release notes for $version: $notes"
description=$(sed -e 's/\&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' "$notes")

sign() { "$tools/sign_update" --account "$id" "$@"; }
signature=$(sign -p "$dmg")
sign --verify "$dmg" "$signature"
cat > "$feed" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>CatViewer for macOS</title>
    <sparkle:bundleIdentifier>$id</sparkle:bundleIdentifier>
    <item>
      <title>CatViewer $version</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown">$description</description>
      <enclosure url="https://github.com/uncat2310/CatViewer/releases/download/v$version/$(basename "$dmg")"
                 length="$(stat -f%z "$dmg")" type="application/octet-stream" sparkle:edSignature="$signature"/>
    </item>
  </channel>
</rss>
EOF
/usr/bin/xmllint --noout "$feed"
sign "$feed"
sign --verify "$feed"
mv "$feed" "$root/appcast.xml"
