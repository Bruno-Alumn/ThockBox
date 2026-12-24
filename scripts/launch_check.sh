#!/bin/sh
# Launch the built app as a user would, interface and all, and fail if it
# runs away: high CPU or growing memory. The unit tests and `make bench`
# don't run the app's SwiftUI scene, so a scene update loop (#23: 94% CPU,
# 1.3 GB within minutes) got past both.
#
# Run via `make test`. It launches a copy with its own bundle ID, so the
# real app's settings, stats and Accessibility grant are never touched, and
# the copy doesn't check for updates or ask for Accessibility access.
#
# ARCH=x86_64 launches the app's Intel part on an Apple Silicon Mac, under
# Rosetta: the only run that part gets before it reaches an Intel Mac. It
# is skipped, saying so, where the app has no such part or Rosetta isn't
# installed.
set -eu

BUNDLE=$1
ARCH=${ARCH:-}
if [ -n "$ARCH" ]; then
    case " $(lipo -archs "$BUNDLE/Contents/MacOS/Thockbox") " in
        *" $ARCH "*) ;;
        *) echo "skipped: the app isn't built for $ARCH"; exit 0 ;;
    esac
    arch "-$ARCH" /usr/bin/true 2>/dev/null || { echo "skipped: this Mac can't run $ARCH programs"; exit 0; }
fi
ID=io.github.bruno-alumn.thockbox.healthcheck
# Shared CI machines are noisier (0.1-5.3% seen, vs ~1% on a Mac at
# rest), so CI measures longer with more headroom. Either still catches a
# runaway loop by a wide margin (#23 ran at 96%).
MAX_CPU=${MAX_CPU:-5}          # percent of one core, averaged over the window
# Translated code costs more: the Intel part ran at 4.7% where the app's own
# ran at 2.1%, on a busy Mac.
[ -n "$ARCH" ] && MAX_CPU=$((MAX_CPU * 2))
MEASURE_SECONDS=${MEASURE_SECONDS:-15}
MAX_RSS_MB=250   # resident size, ~85-120 MB today; most of it is shared system frameworks

work=$(mktemp -d)
pid=""
cleanup() {
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
    defaults delete "$ID" >/dev/null 2>&1 || true
    # defaults delete leaves an empty plist behind.
    rm -f "$HOME/Library/Preferences/$ID.plist"
    rm -rf "$work"
}
trap cleanup EXIT

cp -R "$BUNDLE" "$work/"
app="$work/$(basename "$BUNDLE")"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $ID" "$app/Contents/Info.plist"
codesign --force --sign - "$app" 2>/dev/null
defaults write "$ID" checkForUpdates -bool false

# arch replaces itself with the app, so the process measured is the app.
${ARCH:+arch "-$ARCH"} "$app/Contents/MacOS/Thockbox" --health-check >/dev/null 2>&1 &
pid=$!

cpu_seconds() {
    # ps cputime is [[dd-]hh:]mm:ss.cc
    ps -o time= -p "$pid" | awk -F'[:-]' '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; print s }'
}

sleep 8   # launch and settle: first-launch settings window, pack decoding
kill -0 "$pid" 2>/dev/null || { echo "FAIL: app exited during launch"; exit 1; }
# The first Intel program a Mac runs has Rosetta translate it and every
# system framework it loads, most of a minute on a CI runner: 8 seconds in,
# the app was still starting (20.7% CPU, 49 MB of growth while measured).
# So the Intel part is measured once it has been quiet for 5 seconds, or
# after 2 minutes. A loop that runs away never goes quiet, and fails below.
if [ -n "$ARCH" ]; then
    waited=0
    quiet=no
    while [ "$waited" -lt 120 ]; do
        cpu_before=$(cpu_seconds)
        rss_before=$(ps -o rss= -p "$pid")
        sleep 5
        waited=$((waited + 5))
        quiet=$(echo "$cpu_before $(cpu_seconds) $rss_before $(ps -o rss= -p "$pid") $MAX_CPU" |
            awk '{ print (($2 - $1) / 5 * 100 <= $5 / 2 && $4 - $3 < 5120) ? "yes" : "no" }')
        [ "$quiet" = yes ] && break
    done
    if [ "$quiet" = yes ]; then
        echo "the $ARCH part was quiet $((waited + 8)) s after launch"
    else
        echo "the $ARCH part was still busy $((waited + 8)) s after launch"
    fi
fi
start=$(cpu_seconds)
rss_start=$(ps -o rss= -p "$pid")
sleep "$MEASURE_SECONDS"
end=$(cpu_seconds)
rss_end=$(ps -o rss= -p "$pid")

cpu=$(echo "$start $end $MEASURE_SECONDS" | awk '{ printf "%.1f", ($2 - $1) / $3 * 100 }')
rss=$((rss_end / 1024))
growth=$(((rss_end - rss_start) / 1024))
echo "launched app${ARCH:+ ($ARCH)}: ${cpu}% CPU, ${rss} MB memory (${growth} MB growth over ${MEASURE_SECONDS} s)"

failed=0
awk "BEGIN { exit !($cpu > $MAX_CPU) }" && { echo "FAIL: CPU above ${MAX_CPU}%"; failed=1; }
[ "$rss" -gt "$MAX_RSS_MB" ] && { echo "FAIL: memory above ${MAX_RSS_MB} MB"; failed=1; }
[ "$growth" -gt 20 ] && { echo "FAIL: memory still growing"; failed=1; }
[ "$failed" -eq 0 ] && echo "OK"
exit "$failed"
