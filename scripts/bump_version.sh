#!/bin/sh
# Step 1 of a release (docs/RELEASING.md): raise the version and the build
# number in Resources/Info.plist, and name CHANGELOG.md's "## Unreleased"
# section after the version. Commit the two files through a PR.
#
#   scripts/bump_version.sh <version>      (make bump TO=<version>)
#
# It used to be done by hand, and each slip was found late or not at all: a
# build number left as it was, a heading that didn't match the version (then
# What's New shows nothing), a version lower than the one people have (then
# nobody is offered the update).
#
# Everything is checked first, and nothing is changed unless all of it holds.
set -eu

[ $# -eq 1 ] || { echo "usage: $0 <version>" >&2; exit 2; }
new=$1
plist=Resources/Info.plist
changelog=CHANGELOG.md

problems=""
problem() {
    problems="$problems  - $*
"
}
stop_if_problems() {
    [ -z "$problems" ] && return
    echo "Nothing was changed:" >&2
    printf '%s' "$problems" >&2
    exit 1
}

# Three numbers, as every release has had: the updater and What's New both
# compare them number by number.
is_version() {
    printf '%s\n' "$1" | grep -Eq '^(0|[1-9][0-9]*)(\.(0|[1-9][0-9]*)){2}$'
}

for file in "$plist" "$changelog"; do
    if [ ! -f "$file" ]; then
        problem "there's no $file here: run this from the top of the repository"
    elif [ ! -w "$file" ]; then
        problem "$file can't be written"
    fi
done
is_version "$new" || problem "\"$new\" isn't a version like 2.1.0"
stop_if_problems

current=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist" 2>/dev/null) ||
    problem "$plist has no CFBundleShortVersionString"
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist" 2>/dev/null) ||
    problem "$plist has no CFBundleVersion"
stop_if_problems

if ! is_version "$current"; then
    problem "the current version, \"$current\", isn't one like 2.1.0, so there's no saying $new is higher"
elif ! printf '%s %s\n' "$new" "$current" | awk '{
        split($1, a, "."); split($2, b, ".")
        for (i = 1; i <= 3; i++) if (a[i] + 0 != b[i] + 0) exit !(a[i] + 0 > b[i] + 0)
        exit 1
    }'; then
    problem "$new isn't higher than the current version, $current"
fi
printf '%s\n' "$build" | grep -Eq '^[0-9]+$' ||
    problem "the build number (CFBundleVersion) is \"$build\", not a whole number"

# The section to name: there, once, with something in it.
case $(grep -c '^## Unreleased$' "$changelog" || true) in
    1)
        entries=$(awk '
            $0 == "## Unreleased" { inside = 1; next }
            inside && /^## / { exit }
            inside && NF { print }
        ' "$changelog")
        [ -n "$entries" ] || problem "$changelog has nothing under \"## Unreleased\": there's nothing to release"
        ;;
    0) problem "$changelog has no \"## Unreleased\" section to name $new" ;;
    *) problem "$changelog has more than one \"## Unreleased\" section" ;;
esac
! grep -Fxq "## $new" "$changelog" || problem "$changelog already has a \"## $new\" section"
stop_if_problems

# Both files are written out in full beside the real ones and read back
# before either is replaced.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
next_build=$((build + 1))

awk -v version="$new" -v build="$next_build" '
    function set(value) { if (sub(/<string>[^<]*<\/string>/, "<string>" value "</string>")) changed++ }
    after == "version" { set(version) }
    after == "build" { set(build) }
    { after = "" }
    /<key>CFBundleShortVersionString<\/key>/ { after = "version" }
    /<key>CFBundleVersion<\/key>/ { after = "build" }
    { print }
    END { exit changed != 2 }
' "$plist" > "$work/Info.plist" ||
    problem "$plist isn't laid out as expected: a <key> line, then its <string> line"
if [ -z "$problems" ]; then
    plutil -lint "$work/Info.plist" >/dev/null 2>&1 &&
        [ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$work/Info.plist")" = "$new" ] &&
        [ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$work/Info.plist")" = "$next_build" ] ||
        problem "$plist didn't read back as version $new, build $next_build"
fi
awk -v heading="## $new" '$0 == "## Unreleased" { print heading; next } { print }' "$changelog" > "$work/CHANGELOG.md"
[ "$(awk -v heading="## $new" '
        $0 == heading { inside = 1; next }
        inside && /^## / { exit }
        inside && NF { print }
    ' "$work/CHANGELOG.md")" = "$entries" ] ||
    problem "$changelog's \"## $new\" section didn't read back with the entries of \"## Unreleased\""
stop_if_problems

# Written into the files as they are, so they keep their permissions (a
# file moved into place would be private to this user, and Info.plist is
# copied into the app as it is). If the second can't be written, the first
# is put back.
cp "$plist" "$work/Info.plist.before"
cat "$work/Info.plist" > "$plist"
if ! cat "$work/CHANGELOG.md" > "$changelog"; then
    cat "$work/Info.plist.before" > "$plist"
    echo "Nothing was changed: $changelog can't be written" >&2
    exit 1
fi

echo "$plist: version $current → $new, build $build → $next_build"
echo "$changelog: \"## Unreleased\" is now \"## $new\""
echo "Next: commit both through a PR, merge it, then make release (docs/RELEASING.md)."
