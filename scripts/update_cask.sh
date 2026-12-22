#!/bin/sh
# Set the cask's version and sha256 from the release disk image.
# Run via: make cask (which builds the disk image first).
#
#   scripts/update_cask.sh <version> <disk image>
#
# The cask is left as it was unless both can be set: given a path with no
# disk image at it, this used to write an empty sha256 into it.
set -eu
[ $# -eq 2 ] || { echo "usage: $0 <version> <disk image>" >&2; exit 2; }
cask=packaging/thockbox.rb
version=$1
dmg=$2
stop() {
    echo "error: $*; $cask is unchanged" >&2
    exit 1
}

printf '%s\n' "$version" | grep -Eq '^[0-9]+(\.[0-9]+)*$' || stop "\"$version\" isn't a version"
# The cask downloads ThockBox-<version>.dmg from the release v<version>, so
# the checksum has to be that file's.
[ "$(basename "$dmg")" = "ThockBox-$version.dmg" ] || stop "$dmg isn't ThockBox-$version.dmg"
[ -s "$dmg" ] || stop "there's no disk image at $dmg"
# Not in a pipeline, where a failure of shasum would go unnoticed.
sum=$(shasum -a 256 "$dmg") || stop "shasum couldn't read $dmg"
sum=${sum%% *}
printf '%s\n' "$sum" | grep -Eq '^[0-9a-f]{64}$' || stop "\"$sum\" isn't a sha256"
[ "$(grep -c '^  version ".*"$' "$cask")" = 1 ] && [ "$(grep -c '^  sha256 ".*"$' "$cask")" = 1 ] ||
    stop "it doesn't have one version line and one sha256 line to set"

sed -i '' -e "s/^  version \".*\"/  version \"$version\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sum\"/" "$cask"
echo "$cask: version $version, sha256 $sum"
