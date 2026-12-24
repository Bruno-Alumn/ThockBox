# Releasing ThockBox

## Steps

1. Run `make bump TO=<version>` (`scripts/bump_version.sh`). It raises
   `CFBundleShortVersionString` and `CFBundleVersion` in
   `Resources/Info.plist` and renames `## Unreleased` in `CHANGELOG.md` to
   `## <version>`. The What's New window shows the section whose heading
   matches the version. It changes nothing, and says why, if the version
   isn't three numbers and higher than the current one, or the changelog
   has no Unreleased section with entries in it. Commit the two files in
   one PR and merge it. No new `## Unreleased` heading is left behind: the
   next change brings it.
2. Wait for the checks on that commit of `main` to pass on GitHub (a few
   minutes), then on an up-to-date `main` run `make release` (Developer ID
   signing and notarization; see below). This builds and signs
   the app, makes the disk image, updates `packaging/thockbox.rb`, and
   publishes `v<version>` on GitHub with that version's changelog section as
   the release notes.

   Before it builds or changes anything, it checks
   (`scripts/release_check.sh`) and stops with a list if any of these isn't
   so: the Developer ID is in the keychain; `CHANGELOG.md` has the version's
   section, and nothing is left under `## Unreleased`, which would ship
   without being listed; `Resources/Info.plist` has the version being
   released, and a build number higher than the last release's; the
   checkout is `main`, with nothing uncommitted or untracked
   (the cask aside), at the same commit as `main` on GitHub, so the commit
   the tag goes on is there (the tag is put on the commit that was built,
   even if `main` moves on while Apple notarizes); the checks on GitHub have
   passed for that commit; `v<version>` isn't
   published yet, and isn't a tag
   only this checkout has (GitHub makes the tag; don't tag by hand); Xcode
   is selected, not just the command line tools, which build an app without
   its Shortcuts actions; `gh` is signed in; and notarytool can sign in with
   its keychain profile.

   The build then stops if the Liquid Glass icon can't be compiled (it needs
   Xcode 26 or later), where `make bundle` alone would leave it out. It is
   always for both processors, Apple Silicon and Intel, whatever `ARCHS`
   is set to, and stops if the app it built isn't
   (`scripts/check_archs.sh`).
3. Land the cask's new version and checksum through a PR. With only those
   two lines changed its checks take a minute: the build, the tests and the
   launch checks are skipped (`scripts/ci_changes.sh`).
4. Copy `packaging/thockbox.rb` to `Casks/thockbox.rb` in
   `Bruno-Alumn/homebrew-thockbox`, then commit and push.
5. Check it: the downloaded disk image's sha256 matches the cask, and
   releases/latest lists `ThockBox-<version>.dmg`.

## Signing

Two identities can sign a release:

- **ThockBox Signing**, a self-signed certificate in the login keychain
  (`make signing-cert`). Releases up to 1.11.4 were signed with it
  (`SIGNING=thockbox`).
- **Developer ID Application: Bruno Cassina (22R95V8NA5)**
  (`SIGNING=developer-id`, the default since 1.11.5). These builds are also
  notarized by Apple and stapled, so macOS opens them without the "Open
  Anyway" step.

Whichever identity signs the build, it carries the same designated requirement
from `packaging/designated_requirement.txt`, and that requirement accepts
either one:

```
identifier "io.github.bruno-alumn.thockbox" and (
    certificate leaf = H"bf187bb3…"              ← ThockBox Signing
    or (anchor apple generic and … leaf[subject.OU] = "22R95V8NA5")  ← Developer ID
)
```

Two things depend on that requirement:

- **Permissions.** macOS keeps a granted permission (Accessibility, Location,
  Calendars) for any later build that meets the requirement recorded when it
  was granted.
- **Updates.** The in-app updater only installs a download that meets the
  running app's own requirement (`Updater.satisfiesOwnRequirement`).

A contributor without these certificates can still make builds that keep
their permissions from one build to the next: `make signing-cert`, then
`make bundle SIGNING=thockbox`. Their "ThockBox Signing" certificate isn't
the one the requirement names, so `scripts/sign_app.sh` signs such a build
with a requirement that accepts it as well: the one above, `or` their
certificate. That is only done for a self-signed certificate. A build signed
with anything Apple issued, a Developer ID included, has to meet the
requirement in `packaging/` as it is, or signing fails.

`scripts/sign_app.sh` signs with the hardened runtime and
`packaging/ThockBox.entitlements`, which lists the protected resources the
hardened runtime would otherwise block: Location (muting at places) and
Calendars (muting during meetings). If a feature starts using another
protected resource (microphone input, camera, contacts, Apple Events sent to
other apps), add its entitlement there or that feature silently stops working.

### Notarization

`make dmg SIGNING=developer-id` and `make release SIGNING=developer-id`
notarize twice with `scripts/notarize.sh`: first the app, so its ticket is
stapled to the copy inside the disk image, then the disk image. They use the
notarytool keychain profile `tuckaway-notary` (override with
`NOTARY_PROFILE=…`), which holds the Apple ID login for team 22R95V8NA5. To
set it up on another Mac:

```sh
xcrun notarytool store-credentials tuckaway-notary --apple-id <apple id> --team-id 22R95V8NA5
```

It prompts for an app-specific password. Never put that password in the repo
or in a command line.

A submission that isn't accepted stops the build. Read Apple's reason with
`xcrun notarytool log <submission id> --keychain-profile tuckaway-notary`.

### Moving from ThockBox Signing to Developer ID

Installed copies up to 1.11.3 have the old requirement, which names only the
ThockBox Signing certificate. Their updater would refuse a Developer ID build.
So the move takes two releases, in this order:

1. **Bridge release:** `make release`, signed with ThockBox Signing but
   carrying the combined requirement. Every installed copy accepts it (it's
   the same certificate), and from then on each copy runs with the combined
   requirement and can update to a Developer ID build.
2. **Developer ID releases,** from 1.11.5 on.

Done: 1.11.4 was the bridge release (2026-11-07) and 1.11.5 the first
Developer ID release (2026-11-08). Copies on 1.11.3 or older can't update to
1.11.5 by themselves (their updater refuses it) and need one manual download.

**One re-grant is unavoidable for older permissions.** macOS stores the
requirement in force *when a permission was granted*, and running a newer
build doesn't update it. A permission granted under 1.11.3 or earlier names
only the ThockBox Signing certificate, so the first Developer ID build loses
it. A permission granted under the bridge release or later carries over.
Tested in a VM (2026-11-07): Accessibility granted under 1.11.3 was lost on
the Developer ID build, and Calendars granted under the bridge build was
kept.

The updater handles this (`Updater.keepsGrant`). When an update is signed
with another certificate, and not one of the same Apple developer team (the
first Developer ID update, coming from ThockBox Signing), it resets the stale
Accessibility grant and opens Settings after relaunch, so ThockBox asks for
access cleanly rather than looking broken. This logic had to ship in the
bridge release, since the bridge's updater is the one that installs the first
Developer ID build. Location and Calendars simply ask again the next time
they're needed.

### Renewing the Developer ID

A Developer ID certificate lasts five years. The renewed one is another
certificate of the same team, which the requirement above goes by, so macOS
keeps every permission and the updater leaves the Accessibility grant alone.
Copies up to 2.0.1 compared certificates only: a copy that old asks for
Accessibility again when it installs the first build signed with a renewed
certificate, though macOS would have kept the grant. Builds already released
stay valid after their certificate expires, since they carry a timestamp.

Keep a backup of the ThockBox Signing certificate (Keychain Access → export).
Until every release is signed with the Developer ID, losing it would mean one
more round of re-granting for everyone.
