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
    # diskutil copies the folder into a scratch image and ejects that. On a
    # busy Mac macOS can refuse the eject ("error code 156", or
    # "OSStatus error 16", which is EBUSY: busy both), and
    # diskutil then gives up an image it had all but made. Nothing is wrong
    # with the app or with this script, so the image is made again a little
    # later, twice at most. An eject still refused then, and anything else
    # that goes wrong, fails as it did, with diskutil's own exit status and
    # nothing left where the image was to be.
    tries=0
    while :; do
        rm -f "$DMG"
        tries=$((tries + 1))
        rc=0
        said=$(diskutil image create from --format UDZO --volumeName ThockBox "$stage" "$DMG" 2>&1 >/dev/null) || rc=$?
        if [ "$rc" -eq 0 ]; then
            [ -z "$said" ] || printf '%s\n' "$said" >&2
            break
        fi
        printf '%s\n' "$said" >&2
        rm -f "$DMG"
        printf '%s\n' "$said" | grep -Eq 'Disk image operation failed with error code 156$|\(OSStatus error 16\.\)$' || exit "$rc"
        [ "$tries" -lt 3 ] || exit "$rc"
        echo "note: macOS wouldn't eject the scratch disk image; making the image again" >&2
        sleep $((tries * 5))
    done
fi
# Only a Developer ID signs the disk image (with the secure timestamp that
# notarization needs). Gatekeeper doesn't trust the self-signed "ThockBox
# Signing" certificate, and a disk image signed with it gets checked and
# blocked on open, an extra "Open Anyway" that an unsigned one doesn't need.
case "$SIGN" in
    "Developer ID Application:"*) codesign --timestamp --sign "$SIGN" "$DMG" ;;
esac
echo "$DMG"
