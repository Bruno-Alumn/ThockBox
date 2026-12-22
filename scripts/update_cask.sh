#!/bin/sh
# Set the cask's version and sha256 from the release disk image.
# Run via: make cask (which builds the disk image first).
set -eu
cask=packaging/thockbox.rb
version=$1
dmg=$2
sum=$(shasum -a 256 "$dmg" | cut -d' ' -f1)
sed -i '' -e "s/^  version \".*\"/  version \"$version\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sum\"/" "$cask"
echo "$cask: version $version, sha256 $sum"
