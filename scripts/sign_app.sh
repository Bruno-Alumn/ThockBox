#!/bin/sh
# Sign ThockBox.app for release, or ad-hoc for a local build.
#
#   scripts/sign_app.sh <app> <identity>
#
# Every release carries the designated requirement in
# packaging/designated_requirement.txt, which accepts both the old
# "ThockBox Signing" certificate and the maintainer's Developer ID. macOS
# keeps the Accessibility and other grants for any build that meets the
# running app's requirement, and the updater only installs such builds, so
# this one requirement is what lets releases move between the two
# identities without anyone losing a permission. See docs/RELEASING.md.
#
# A build signed with a self-signed certificate of your own (`make
# signing-cert` on a Mac that isn't the maintainer's) can't meet that
# requirement, which names the maintainer's certificates. It gets one that
# accepts your certificate as well, so the grant carries over from one of
# your builds to the next. Nothing Apple issued is treated that way: a
# Developer ID build meets the requirement in packaging/ or isn't signed.
#
# Developer ID builds also get a secure timestamp, which notarization needs.
# All builds use the hardened runtime with packaging/ThockBox.entitlements.
set -eu

APP=$1
IDENTITY=$2
ROOT=$(cd "$(dirname "$0")/.." && pwd)
ENTITLEMENTS="$ROOT/packaging/ThockBox.entitlements"
REQUIREMENT=$(cat "$ROOT/packaging/designated_requirement.txt")

if [ "$IDENTITY" = "-" ]; then
    codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign - "$APP"
    exit 0
fi

case "$IDENTITY" in
    "Developer ID Application:"*) TIMESTAMP=--timestamp ;;
    *) TIMESTAMP= ;;
esac

# The app has no nested code (frameworks, helpers or plug-ins); if it ever
# does, sign those first, from the inside out.
sign() {
    codesign --force --options runtime --entitlements "$ENTITLEMENTS" $TIMESTAMP \
        -r="designated => $1" --sign "$IDENTITY" "$APP"
}
meets() {
    codesign --verify -R="$1" "$APP" 2>/dev/null
}

sign "$REQUIREMENT"
if ! meets "$REQUIREMENT"; then
    # Signed, but not by a certificate the requirement names. Only a
    # self-signed certificate may go on from here: one Apple issued (a
    # Developer ID, by name or by hash, of this team or another) has to
    # meet the requirement as it is.
    if [ -n "$TIMESTAMP" ] || meets "anchor apple generic"; then
        echo "error: $APP doesn't meet packaging/designated_requirement.txt" >&2
        exit 1
    fi
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    codesign -d --extract-certificates="$work/certificate" "$APP" 2>/dev/null
    leaf=$(shasum -a 1 "$work/certificate0") || exit 1
    leaf=${leaf%% *}
    identifier=$(codesign -d --verbose "$APP" 2>&1 | sed -n 's/^Identifier=//p')
    printf '%s\n' "$leaf" | grep -Eq '^[0-9a-f]{40}$' && [ -n "$identifier" ] || {
        echo "error: couldn't read the certificate $APP was signed with" >&2
        exit 1
    }
    # Releases still meet it, so this build updates to one like any other.
    OWN="($REQUIREMENT) or (identifier \"$identifier\" and certificate leaf = H\"$leaf\")"
    sign "$OWN"
    if ! meets "$OWN"; then
        echo "error: $APP doesn't meet a requirement naming the certificate it was signed with" >&2
        exit 1
    fi
    echo "note: signed with your own certificate, so the Accessibility grant carries over from one of your builds to the next." >&2
fi
codesign --verify --strict "$APP"
