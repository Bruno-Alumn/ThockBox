#!/bin/sh
# Says whether a change needs the Mac jobs: the build, the tests and the
# launch checks.
#
#   scripts/ci_changes.sh <base> <head>
#
# Prints "code=true" or "code=false", the way $GITHUB_OUTPUT takes it.
#
# After every release a pull request points the cask at the new disk image:
# two lines of packaging/thockbox.rb, its version and its checksum. Nothing
# is built from that file and no test reads those two lines, and the Mac
# jobs took the better part of an hour to say so, most of it waiting for a
# runner. That change, and only that one, goes without them. Whatever this
# can't make out runs everything.
set -eu

[ $# -eq 2 ] || { echo "usage: $0 <base> <head>" >&2; exit 2; }
base=$1
head=$2
cask=packaging/thockbox.rb

everything() {
    echo "code=true"
    exit 0
}

# A new branch has no commit before it (GitHub gives zeros for one), and a
# commit this clone doesn't have can't be compared.
git cat-file -e "$base^{commit}" 2>/dev/null || everything
git cat-file -e "$head^{commit}" 2>/dev/null || everything
# What the change brings, not what main gained since it branched off.
from=$(git merge-base "$base" "$head" 2>/dev/null) || everything
files=$(git diff --name-only "$from" "$head" 2>/dev/null) || everything
[ "$files" = "$cask" ] || everything
# The cask's other lines say where the download is and what installing it
# does: those are worth a look by everything.
other=$(git diff -U0 "$from" "$head" -- "$cask" | grep -E '^[+-]' | grep -Ev '^(\+\+\+|---) ' |
    grep -Ev '^[+-]  (version "[0-9]+(\.[0-9]+)*"|sha256 "[0-9a-f]{64}")$' || true)
[ -z "$other" ] || everything
echo "code=false"
