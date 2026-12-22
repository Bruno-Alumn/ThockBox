#!/bin/sh
# Checks that a release can go through, before `make release` builds or
# changes anything. Each of these used to be found out late: after the build
# and two notarizations, or after the cask had been pointed at a disk image
# that was never published.
#
#   scripts/release_check.sh <version> <signing identity> <Developer ID>
#
# Lists everything that's in the way, not only the first thing.
set -eu

[ $# -eq 3 ] || { echo "usage: $0 <version> <signing identity> <Developer ID>" >&2; exit 2; }
version=$1
identity=$2
developer_id=$3
profile=${NOTARY_PROFILE:-tuckaway-notary}
tag="v$version"

problems=""
problem() {
    problems="$problems  - $*
"
}

# Only a Developer ID build opens without a warning, gets notarized, and is
# accepted as an update by the copies people have installed.
[ "$identity" = "$developer_id" ] ||
    problem "this Mac's keychain doesn't have \"$developer_id\", so the build would be signed with \"$identity\""

# The release notes and the What's New window are this version's section.
scripts/release_notes.sh "$version" >/dev/null 2>&1 ||
    problem "CHANGELOG.md has no \"## $version\" section"
# Entries still under "## Unreleased" would be in the app without being in
# its release notes or in What's New.
unreleased=$(awk '
    $0 == "## Unreleased" { inside = 1; next }
    inside && /^## / { exit }
    inside && NF { print }
' CHANGELOG.md 2>/dev/null || true)
[ -z "$unreleased" ] ||
    problem "CHANGELOG.md still has entries under \"## Unreleased\", which would ship unlisted: move them under \"## $version\""

# The app is built from Resources/Info.plist, whatever version make was
# given: the tag, the disk image's name and the cask have to say the same,
# or the updater refuses the download as not matching its release.
plist=Resources/Info.plist
built=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist" 2>/dev/null || true)
build=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist" 2>/dev/null || true)
[ "$built" = "$version" ] || problem "$plist says version \"$built\", not $version"

# The build is made from this folder, and the tag GitHub creates points at
# main on GitHub: they have to be the same commit, with nothing else lying
# around. The cask is the one file an earlier attempt leaves changed.
branch=$(git symbolic-ref --quiet --short HEAD || echo "a detached commit")
[ "$branch" = main ] || problem "this checkout is on $branch, not main"
changed=$(git status --porcelain -- . ':(exclude)packaging/thockbox.rb')
[ -z "$changed" ] || problem "files that aren't committed would be built in:
$(printf '%s\n' "$changed" | sed 's/^/      /')"
at_main=""
if git fetch --quiet origin main 2>/dev/null; then
    if [ "$(git rev-parse HEAD)" = "$(git rev-parse FETCH_HEAD)" ]; then
        at_main=1
    else
        problem "this checkout isn't at main on GitHub: pull, or push what's missing"
    fi
    # A tag that's already there means the version wasn't raised.
    if git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null 2>&1; then
        problem "$tag is already published: raise the version in Resources/Info.plist"
    elif git rev-parse --verify --quiet "refs/tags/$tag" >/dev/null; then
        # GitHub makes the tag when the release is published. gh refuses to
        # publish while this checkout has a tag of that name that GitHub
        # doesn't, and that's the very last step.
        problem "this checkout has a tag $tag that GitHub doesn't: delete it (git tag -d $tag)"
    fi
    # The build number goes up with every release (scripts/bump_version.sh
    # raises it with the version). The newest release before this one is
    # the highest version tag GitHub has; its Info.plist says what it had.
    last=$(git ls-remote --tags --refs origin 'refs/tags/v*' 2>/dev/null |
        awk '{ sub("refs/tags/v", "", $2); print $2 }' | grep -E '^[0-9]+(\.[0-9]+)*$' | grep -Fxv "$version" |
        sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
    if [ -n "$last" ] && git fetch --quiet origin "refs/tags/v$last" 2>/dev/null; then
        released=$(git show FETCH_HEAD:"$plist" 2>/dev/null | plutil -extract CFBundleVersion raw -o - - 2>/dev/null || true)
        if printf '%s\n%s\n' "$build" "$released" | grep -Evq '^[0-9]+$'; then
            # One of them isn't a whole number: nothing to compare.
            :
        elif [ "$build" -le "$released" ]; then
            problem "the build number (CFBundleVersion in $plist) is $build, and v$last had $released: raise it"
        fi
    fi
else
    problem "GitHub can't be reached to compare this checkout with main"
fi

# The command line tools alone compile, sign and notarize, so the build goes
# through without Xcode selected. But only Xcode has the tool that makes the
# Shortcuts actions, and scripts/build_intents_metadata.sh just notes that
# it left them out.
xcrun --find appintentsmetadataprocessor >/dev/null 2>&1 ||
    problem "Xcode isn't selected, so the app would have no Shortcuts actions (sudo xcode-select -s /Applications/Xcode.app)"

# The last two steps need these; without them the build would be thrown away.
if ! command -v gh >/dev/null 2>&1; then
    problem "gh isn't installed (brew install gh)"
elif ! gh auth token >/dev/null 2>&1; then
    problem "gh isn't signed in to GitHub (gh auth login)"
elif [ -n "$at_main" ]; then
    # What's released is this commit, so its checks on GitHub have to have
    # passed: the unit tests on another Mac, and the app built and launched
    # on the newest macOS. They start when the commit reaches main and take
    # a few minutes.
    commit=$(git rev-parse --short HEAD)
    if checks=$(gh api "repos/{owner}/{repo}/commits/$(git rev-parse HEAD)/check-runs" \
            --jq '.check_runs[] | "\(.status) \(.conclusion) \(.name)"' 2>/dev/null); then
        running=$(printf '%s\n' "$checks" | awk 'NF && $1 != "completed" {
            $1 = $2 = ""; sub(/^ +/, ""); printf "%s%s", sep, $0; sep = ", " }')
        failed=$(printf '%s\n' "$checks" | awk '$1 == "completed" && $2 !~ /^(success|skipped|neutral)$/ {
            how = $2; $1 = $2 = ""; sub(/^ +/, ""); printf "%s%s (%s)", sep, $0, how; sep = ", " }')
        if [ -z "$checks" ]; then
            problem "no checks have run on GitHub for $commit"
        elif [ -n "$failed" ]; then
            problem "the checks on GitHub didn't pass for $commit: $failed"
        elif [ -n "$running" ]; then
            problem "the checks on GitHub haven't finished for $commit: $running"
        fi
    else
        problem "GitHub didn't say whether the checks passed for $commit"
    fi
fi
xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1 ||
    problem "notarytool can't sign in with the keychain profile \"$profile\" (docs/RELEASING.md)"

if [ -n "$problems" ]; then
    echo "Not ready to release $version:" >&2
    printf '%s' "$problems" >&2
    exit 1
fi
echo "Ready to release $version from $(git rev-parse --short HEAD)."
