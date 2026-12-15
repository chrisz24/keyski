# Keyski — SwiftPM build + hand-assembled .app bundle.
#
# Personal settings (your bundle id, signing keychain) go in local.mk, which is gitignored:
#   BUNDLE_ID := com.example.keyski
#   DIST_KEYCHAIN := $(HOME)/Library/Keychains/my-signing.keychain-db
-include local.mk

NAME        := Keyski
SPARKLE     := .build/artifacts/sparkle/Sparkle
BUNDLE_ID   ?= com.zikopoulos.keyski
VERSION     ?= $(shell cat VERSION 2>/dev/null || echo 0.0.0)
BUILD       := $(shell date +%Y%m%d%H%M)
COMMIT      := $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)$(shell git diff --quiet HEAD 2>/dev/null || echo -dirty)
CONFIG      := release

# Development builds are for this Mac only; `make release` builds for Apple silicon and Intel (ARCHS).
ARCHS       ?=
ARCH_FLAGS  := $(foreach a,$(ARCHS),--arch $(a))
BUILD_DIR    = $(shell swift build -c $(CONFIG) $(ARCH_FLAGS) --show-bin-path)
DIST        := dist
APP         := $(DIST)/$(NAME).app
CONTENTS    := $(APP)/Contents

# A stable signature matters: the Accessibility / Input Monitoring grants are tied to the app's signing
# identity, so an ad-hoc build (new signature every time) would lose the permission on every rebuild. Local builds use the
# "Apple Development" certificate in the login keychain (no extra password prompt). A build to hand
# to someone else comes from `make release` (Developer ID, below), into its own folder, so the
# installed dev build keeps its signature and its Accessibility grant.
DEV_CERT := $(shell security find-identity -v -p codesigning login.keychain 2>/dev/null | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)
ifneq ($(DEV_CERT),)
CODESIGN_IDENTITY ?= $(DEV_CERT)
else
CODESIGN_IDENTITY ?= -
endif

INSTALL_DIR ?= $(HOME)/Applications

# Development builds (app, install, selftest) include the test and debug modes: --selftest, --demo,
# --capture, --rules-file and the debug log. `make release` leaves them out (DEV_FLAGS empty).
DEV_FLAGS ?= -Xswiftc -DKEYSKI_DEV

# Developer ID signing (`make release`). By default the first "Developer ID Application" identity in
# your keychain search list is used. To sign from a keychain kept outside the search list, set
# DIST_KEYCHAIN to its path and DIST_PW to a file holding its password (see scripts/distribution-keychain.sh).
DIST_KEYCHAIN ?=
DIST_PW       ?=
RELEASE_DIR   := $(DIST)/release
RELEASE_APP   := $(RELEASE_DIR)/$(NAME).app
RELEASE_ZIP   := $(RELEASE_DIR)/$(NAME)-$(VERSION).zip
# Every release zip is also kept here (never cleaned by `make release`), so an older build can be put back.
ARCHIVE_DIR   := $(DIST)/archive
DEV_STRINGS   := --selftest|--demo|--capture|--rules-file|keyski-demo
export DIST_KEYCHAIN DIST_PW

.PHONY: all build bundle app run install test check verify selftest selftest-installed clean uninstall icon release notarize

all: app

build:
	swift build -c $(CONFIG) $(ARCH_FLAGS) --product $(NAME) -Xswiftc -warnings-as-errors $(DEV_FLAGS)

bundle: build
	@rm -rf "$(APP)"
	@mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	@cp "$(BUILD_DIR)/$(NAME)" "$(CONTENTS)/MacOS/$(NAME)"
	@sed -e 's/__NAME__/$(NAME)/g' -e 's/__BUNDLE_ID__/$(BUNDLE_ID)/g' \
	     -e 's/__VERSION__/$(VERSION)/g' -e 's/__BUILD__/$(BUILD)/g' -e 's/__COMMIT__/$(COMMIT)/g' \
	     Resources/Info.plist.in > "$(CONTENTS)/Info.plist"
	@printf 'APPL????' > "$(CONTENTS)/PkgInfo"
	@cp Resources/AppIcon.icns "$(CONTENTS)/Resources/AppIcon.icns"
	@mkdir -p "$(CONTENTS)/Frameworks"
	@ditto "$(SPARKLE)/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$(CONTENTS)/Frameworks/Sparkle.framework"
	@cp "$(SPARKLE)/LICENSE" "$(CONTENTS)/Resources/Sparkle-LICENSE.txt"

app: bundle
	@./scripts/sign-app.sh "$(APP)" --force $(if $(filter -,$(CODESIGN_IDENTITY)),,--options runtime) --timestamp=none --sign "$(CODESIGN_IDENTITY)"
	@echo "built $(APP) ($(VERSION), signed: $(CODESIGN_IDENTITY))"

# A Developer ID build for other Macs: from a clean, committed tree, tested, universal (Apple silicon +
# Intel), hardened runtime, secure timestamp, zipped the way Gatekeeper accepts (no AppleDouble files) and
# archived. Not notarized — `make notarize` does that, on request. Tag the commit: git tag -a v$(VERSION).
release:
	@[ -z "$$(git status --porcelain -- . ':!*-council' ':!council-arbiter')" ] || { echo "commit your changes first: a release must be rebuildable from its commit"; exit 1; }
	@$(MAKE) --no-print-directory verify
	@$(MAKE) --no-print-directory bundle APP="$(RELEASE_APP)" DEV_FLAGS= ARCHS="arm64 x86_64"
	@id="$$(./scripts/distribution-keychain.sh identity)" || exit 1; \
	./scripts/sign-app.sh "$(RELEASE_APP)" --force --options runtime --timestamp $(if $(DIST_KEYCHAIN),--keychain "$(DIST_KEYCHAIN)") --sign "$$id" && \
	echo "signed $(RELEASE_APP) with '$$id'"
	@codesign --verify --deep --strict --verbose=1 "$(RELEASE_APP)" || { echo "signature check failed"; exit 1; }
	@rm -f "$(RELEASE_ZIP)"
	@ditto -c -k --norsrc --noextattr --keepParent "$(RELEASE_APP)" "$(RELEASE_ZIP)"
	@echo "zipped → $(RELEASE_ZIP)"
	@! strings "$(RELEASE_APP)/Contents/MacOS/$(NAME)" | grep -qE -- '$(DEV_STRINGS)' || { echo "release build still has dev modes"; rm -f "$(RELEASE_ZIP)"; exit 1; }
	@echo "  architectures: $$(lipo -archs "$(RELEASE_APP)/Contents/MacOS/$(NAME)")  commit: $$(git describe --tags --always)"
	@mkdir -p "$(ARCHIVE_DIR)" && cp "$(RELEASE_ZIP)" "$(ARCHIVE_DIR)/$(NAME)-$(VERSION)-$$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$(RELEASE_APP)/Contents/Info.plist").zip" && \
	echo "archived → $(ARCHIVE_DIR)/"
	@echo "next: make notarize NOTARY_PROFILE=notary before copying it to another Mac (Gatekeeper refuses it otherwise), then git tag -a v$(VERSION)"

# Sends the release zip to Apple and staples the ticket. Needs NOTARY_PROFILE (a notarytool keychain
# profile, e.g. `notary`). Uploads to Apple, so run it only when a release is really going out.
notarize:
	@[ -n "$(NOTARY_PROFILE)" ] || { echo "set NOTARY_PROFILE (e.g. NOTARY_PROFILE=notary)"; exit 1; }
	@[ -f "$(RELEASE_ZIP)" ] || { echo "no $(RELEASE_ZIP) — run 'make release' first"; exit 1; }
	xcrun notarytool submit "$(RELEASE_ZIP)" --keychain-profile "$(NOTARY_PROFILE)" --wait
	xcrun stapler staple "$(RELEASE_APP)"
	@rm -f "$(RELEASE_ZIP)"
	@ditto -c -k --norsrc --noextattr --keepParent "$(RELEASE_APP)" "$(RELEASE_ZIP)"
	@mkdir -p "$(ARCHIVE_DIR)" && cp "$(RELEASE_ZIP)" "$(ARCHIVE_DIR)/$(NAME)-$(VERSION)-$$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$(RELEASE_APP)/Contents/Info.plist")-notarized.zip"
	@spctl -a -vv "$(RELEASE_APP)" 2>&1 | sed 's/^/  /'

run: install
	@open "$(INSTALL_DIR)/$(NAME).app"

# Never install a build whose matching rules fail their tests. A running Keyski is restarted.
install: check app
	@running=0; pgrep -x $(NAME) >/dev/null && running=1; \
	pkill -x $(NAME) 2>/dev/null; \
	mkdir -p "$(INSTALL_DIR)" && rm -rf "$(INSTALL_DIR)/$(NAME).app" && cp -R "$(APP)" "$(INSTALL_DIR)/" && \
	echo "installed → $(INSTALL_DIR)/$(NAME).app" && \
	if [ $$running = 1 ]; then open -g "$(INSTALL_DIR)/$(NAME).app" && echo "restarted Keyski"; fi

test:
	@swift test

# The gate: warnings are errors, and every test passes.
check:
	@swift build --product Keyski -Xswiftc -warnings-as-errors $(DEV_FLAGS)
	@swift test -Xswiftc -warnings-as-errors

# Everything before a change goes in: the unit tests plus the end-to-end self-test.
verify: check selftest

# End-to-end check of the real event tap: posts synthetic key events through the system and checks what
# comes out. Needs Accessibility for whatever runs it (your terminal when run from a shell).
selftest: app
	@"$(APP)/Contents/MacOS/$(NAME)" --selftest

# The same check run as the installed app itself (a fresh instance via `open -n`), so it uses Keyski's own
# Accessibility grant rather than your terminal's. The report lands in dist/selftest-<time>.txt.
selftest-installed:
	@mkdir -p "$(DIST)"
	@f="$(CURDIR)/$(DIST)/selftest-$$(date +%s).txt"; \
	open -n "$(INSTALL_DIR)/$(NAME).app" --args --selftest --selftest-out "$$f"; \
	for i in $$(seq 1 30); do [ -s "$$f" ] && break; sleep 0.5; done; \
	[ -s "$$f" ] || { echo "no self-test report after 15 s"; exit 1; }; \
	cat "$$f"

icon:
	@swift scripts/make-icon.swift
	@iconutil -c icns Resources/AppIcon.iconset -o Resources/AppIcon.icns
	@echo "wrote Resources/AppIcon.icns"

# Keeps dist/archive (the release zips you'd roll back to).
clean:
	swift package clean
	@find "$(DIST)" -mindepth 1 -maxdepth 1 ! -name archive -exec rm -rf {} + 2>/dev/null || true

uninstall:
	-@pkill -x $(NAME) 2>/dev/null || true
	@rm -rf "$(INSTALL_DIR)/$(NAME).app"

# Generate the mirror's manifest from the final, stapled ZIP.
.PHONY: update-manifest
UPDATE_MANIFEST_TOOL ?= make_update_manifest.py
update-manifest:
	@xcrun stapler validate "$(RELEASE_APP)"
	@codesign --verify --deep --strict "$(RELEASE_APP)"
	@python3 -I "$(UPDATE_MANIFEST_TOOL)" --version "$(VERSION)" \
	    --build "$$(plutil -extract CFBundleVersion raw "$(RELEASE_APP)/Contents/Info.plist")" \
	    --min-os "$$(plutil -extract LSMinimumSystemVersion raw "$(RELEASE_APP)/Contents/Info.plist")" \
	    --changelog CHANGELOG.md --asset "$(RELEASE_ZIP):macos:sparkle" \
	    --sparkle-sign --sign-update "$(SPARKLE)/bin/sign_update" -o "$(RELEASE_DIR)/update.json"
	@swift scripts/verify-update.swift "$(RELEASE_DIR)"

# Package the existing signed build without rebuilding it or losing its stapled ticket.
DMGBUILD ?= dmgbuild
RELEASE_DMG := $(RELEASE_DIR)/$(NAME)-$(VERSION).dmg
.PHONY: dmg notarize-dmg
dmg:
	@xcrun stapler validate "$(RELEASE_APP)"
	@codesign --verify --deep --strict "$(RELEASE_APP)"
	@test "$$(plutil -extract CFBundleShortVersionString raw "$(RELEASE_APP)/Contents/Info.plist")" = "$(VERSION)"
	swift scripts/dmg-background.swift "$(DIST)/installer"
	"$(DMGBUILD)" -s scripts/dmg-settings.py -D app="$(RELEASE_APP)" -D background="$(DIST)/installer.png" "$(NAME)" "$(RELEASE_DMG)"
	@id="$$(./scripts/distribution-keychain.sh identity)" || exit 1; \
	codesign --force --timestamp $(if $(DIST_KEYCHAIN),--keychain "$(DIST_KEYCHAIN)") --sign "$$id" "$(RELEASE_DMG)"
	@codesign --verify --strict "$(RELEASE_DMG)"
	@hdiutil verify "$(RELEASE_DMG)"
	@cd "$(RELEASE_DIR)" && shasum -a 256 "$(NAME)-$(VERSION).dmg" > "$(NAME)-$(VERSION).dmg.sha256"

notarize-dmg:
	@test -n "$(NOTARY_PROFILE)"
	xcrun notarytool submit "$(RELEASE_DMG)" --keychain-profile "$(NOTARY_PROFILE)" --wait
	xcrun stapler staple "$(RELEASE_DMG)"
	xcrun stapler validate "$(RELEASE_DMG)"
	spctl -a -t open --context context:primary-signature -vv "$(RELEASE_DMG)"
	@cd "$(RELEASE_DIR)" && shasum -a 256 "$(NAME)-$(VERSION).dmg" > "$(NAME)-$(VERSION).dmg.sha256"
