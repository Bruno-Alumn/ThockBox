#!/bin/sh
# Check that a built program runs on exactly the processors it was built for:
#   scripts/check_archs.sh <program> <arch>...
#
# Run via `make bundle`. A release is built for Apple Silicon and Intel. A
# download that holds only one of them opens on that kind of Mac and is
# refused on the other, and nothing on the Mac that built it would show it.
set -eu

PROGRAM=$1
shift

have=$(lipo -archs "$PROGRAM" 2>/dev/null) || {
    echo "error: $PROGRAM isn't a program lipo can read" >&2
    exit 1
}
sorted() { printf '%s\n' "$@" | sort | tr '\n' ' ' | sed 's/ $//'; }
# shellcheck disable=SC2086
if [ "$(sorted $have)" != "$(sorted "$@")" ]; then
    echo "error: $PROGRAM is built for $have, not for $*" >&2
    exit 1
fi
echo "$PROGRAM: built for $have"
