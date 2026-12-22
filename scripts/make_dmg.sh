#!/bin/sh
# Build the release disk image: ThockBox.app next to a link to
# Applications, so it installs by dragging one onto the other.
# Run via: make dmg
set -eu

APP=$1
DMG=$2
SIGN=${3:--}

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$APP" "$stage/$(basename "$APP")"
ln -s /Applications "$stage/Applications"

rm -f "$DMG"
# hdiutil makes the image on every supported macOS. macOS 27 marks `hdiutil
# create` deprecated in favor of `diskutil image create` (which older
# versions lack), so that takes over once hdiutil no longer makes one. Its
# volume is always APFS, which every macOS that runs ThockBox opens.
if ! hdiutil create -volname ThockBox -srcfolder "$stage" -fs HFS+ -format UDZO -ov -quiet "$DMG"; then
    echo "note: hdiutil didn't make the disk image; making it with diskutil" >&2
    rm -f "$DMG"
    diskutil image create from --format UDZO --volumeName ThockBox "$stage" "$DMG" >/dev/null
fi
# Only a Developer ID signs the disk image (with the secure timestamp that
# notarization needs). Gatekeeper doesn't trust the self-signed "ThockBox
# Signing" certificate, and a disk image signed with it gets checked and
# blocked on open, an extra "Open Anyway" that an unsigned one doesn't need.
case "$SIGN" in
    "Developer ID Application:"*) codesign --timestamp --sign "$SIGN" "$DMG" ;;
esac
echo "$DMG"
