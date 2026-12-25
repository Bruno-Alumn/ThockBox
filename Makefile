APP := Thockbox
NAME := ThockBox
BUNDLE := dist/$(NAME).app
# The processors the app is built for. Both, so one download runs on Apple
# Silicon and on Intel Macs; `make run ARCHS=arm64` builds for one, in half
# the time. SwiftPM builds for two at once only with Xcode, so with just
# the command line tools it's this Mac's own. A release is always both.
UNIVERSAL := arm64 x86_64
ARCHS ?= $(if $(shell xcodebuild -version 2>/dev/null),$(UNIVERSAL),$(shell uname -m))
SWIFT_BUILD := swift build -c release $(foreach arch,$(ARCHS),--arch $(arch))
VERSION := $(shell /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
ZIP := dist/$(NAME)-$(VERSION).zip
DMG := dist/$(NAME)-$(VERSION).dmg
SDK_VERSION := $(shell xcrun --sdk macosx --show-sdk-version)
# How builds are signed (see docs/RELEASING.md):
#   SIGNING=developer-id  the maintainer's Developer ID (the default, and what
#                         releases use); `make dmg` and `make release` also
#                         notarize and staple
#   SIGNING=thockbox      the self-signed "ThockBox Signing" certificate
#                         (`make signing-cert`), ad-hoc ("-") if this Mac
#                         doesn't have it, where every rebuild needs a new grant
# Both carry packaging/designated_requirement.txt, so permissions and updates
# carry over from one to the other. A "ThockBox Signing" certificate made on
# another Mac isn't the maintainer's: its builds carry a requirement that
# accepts it too (scripts/sign_app.sh), and keep their grant between rebuilds.
SIGNING ?= developer-id
DEVELOPER_ID := Developer ID Application: Bruno Cassina (22R95V8NA5)
ifeq ($(SIGNING),developer-id)
# Ad-hoc where the identity isn't installed (CI, contributors' Macs).
CODESIGN_ID ?= $(if $(shell security find-identity -v -p codesigning 2>/dev/null | grep -F '"$(DEVELOPER_ID)"'),$(DEVELOPER_ID),-)
else
CODESIGN_ID ?= $(or $(shell security find-identity -p codesigning 2>/dev/null | awk -F'"' '/"ThockBox Signing"/ {split($$1, a, " "); print a[2]; exit}'),-)
endif

.PHONY: all build bundle zip dmg release cask bump signing-cert test bench sounds icon clean run

all: bundle

build:
	$(SWIFT_BUILD)

bundle: build
	rm -rf $(BUNDLE)
	mkdir -p $(BUNDLE)/Contents/MacOS $(BUNDLE)/Contents/Resources
	cp "$$($(SWIFT_BUILD) --show-bin-path)/$(APP)" $(BUNDLE)/Contents/MacOS/
	# Builds for one processor and for two can land in the same folder: make
	# sure this is the one asked for, not what an earlier build left there.
	scripts/check_archs.sh $(BUNDLE)/Contents/MacOS/$(APP) $(ARCHS)
	# Local symbols are only for debugging; dropping them halves the binary.
	strip -x $(BUNDLE)/Contents/MacOS/$(APP)
	# SwiftPM records the deployment target (13.0) as the SDK version, and
	# macOS gives an app the current design (Liquid Glass window controls,
	# title bars and controls) only when it was built against the macOS 26
	# SDK or later. Record the SDK it was really built with.
	xcrun vtool -set-build-version macos 13.0 $(SDK_VERSION) -replace \
		-output $(BUNDLE)/Contents/MacOS/$(APP) $(BUNDLE)/Contents/MacOS/$(APP)
	cp Resources/Info.plist $(BUNDLE)/Contents/
	cp Resources/Thockbox.sdef $(BUNDLE)/Contents/Resources/
	cp -R Resources/Sounds $(BUNDLE)/Contents/Resources/Sounds
	cp Resources/AppIcon.icns $(BUNDLE)/Contents/Resources/
	scripts/build_icon_assets.sh $(BUNDLE)
	cp CHANGELOG.md $(BUNDLE)/Contents/Resources/
	scripts/build_intents_metadata.sh $(BUNDLE)
	scripts/sign_app.sh $(BUNDLE) "$(CODESIGN_ID)"
	@du -sh $(BUNDLE)
	@if [ "$(CODESIGN_ID)" = "-" ]; then \
		echo "note: ad-hoc signed, so each rebuild needs the Accessibility grant again."; \
	fi

# One-time setup: a self-signed identity to sign builds with
# (SIGNING=thockbox), so that they keep their Accessibility grant.
signing-cert:
	scripts/make_signing_cert.sh

# Rebuild the sound catalog from upstream sources (requires uv + network).
sounds:
	uv run --with soundfile,numpy scripts/build_sounds.py

# Rebuild Resources/AppIcon.icns (and docs/logo.png) from the logo artwork.
# That's the icon for macOS 13 to 15; macOS 26 shows the Liquid Glass
# Resources/AppIcon.icon (edit it in Icon Composer).
icon:
	swift scripts/make_icon.swift art/logo-source.png Resources/AppIcon.icns docs/logo.png

# Unit tests, a headless audio smoke test that decodes and plays every pack,
# then a check that the launched app settles down (scripts/launch_check.sh),
# once more for its Intel part where this Mac can run it.
test: bundle
	swift test
	$(BUNDLE)/Contents/MacOS/$(APP) --test-audio
	scripts/launch_check.sh $(BUNDLE)
	ARCH=x86_64 scripts/launch_check.sh $(BUNDLE)

# Performance checks: CPU per key press and idle CPU (see scripts/bench).
bench:
	mkdir -p .build/bench
	swiftc -O -suppress-warnings -o .build/bench/thockbox-bench scripts/bench/main.swift \
		$(filter-out Sources/$(APP)/$(APP)App.swift,$(wildcard Sources/$(APP)/*.swift Sources/$(APP)/UI/*.swift))
	.build/bench/thockbox-bench Resources/Sounds

run: bundle
	open $(BUNDLE)

# A zip of the app that's ready to send or attach (keeps the signature).
zip: bundle
	rm -f $(ZIP)
	ditto -c -k --keepParent --sequesterRsrc $(BUNDLE) $(ZIP)
	@echo "$(ZIP)"

# The disk image people download: the app next to an Applications link.
dmg: bundle
	@if [ "$(CODESIGN_ID)" = "$(DEVELOPER_ID)" ]; then scripts/notarize.sh $(BUNDLE); fi
	scripts/make_dmg.sh $(BUNDLE) $(DMG) "$(CODESIGN_ID)"
	@if [ "$(CODESIGN_ID)" = "$(DEVELOPER_ID)" ]; then scripts/notarize.sh $(DMG); fi

# Step 1 of a release: raise the version and the build number, and name the
# changelog's Unreleased section after the version (make bump TO=2.1.0).
bump:
	scripts/bump_version.sh "$(TO)"

# Publish the disk image as GitHub release v<version>. GitHub adds the
# source archives itself. The app's updater installs from the newest
# release's ThockBox-<version>.dmg.
# The check runs before anything is built or changed (scripts/release_check.sh
# says what it wants); the rest are steps rather than prerequisites so that
# holds under `make -j` too.
# A release has to have the Liquid Glass icon: without an Xcode that can
# compile it, the build stops here instead of leaving it out with a note.
# The tag goes on the commit that was built: notarization can take a while,
# and left to itself GitHub tags whatever main has become by then.
release:
	scripts/release_check.sh $(VERSION) "$(CODESIGN_ID)" "$(DEVELOPER_ID)"
	REQUIRE_GLASS_ICON=1 $(MAKE) cask ARCHS="$(UNIVERSAL)"
	scripts/release_notes.sh $(VERSION) > dist/notes.md
	gh release create v$(VERSION) $(DMG) --title "ThockBox $(VERSION)" --notes-file dist/notes.md --target "$$(git rev-parse HEAD)"
	@echo "Now copy packaging/thockbox.rb to Casks/thockbox.rb in Bruno-Alumn/homebrew-thockbox."

# Point the Homebrew cask (packaging/thockbox.rb) at this version's disk image.
cask: dmg
	scripts/update_cask.sh $(VERSION) $(DMG)

clean:
	rm -rf .build dist/$(NAME).app dist/$(NAME)-*.zip dist/$(NAME)-*.dmg
