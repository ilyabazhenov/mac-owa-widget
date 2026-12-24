APP_NAME    := OWAWidget
APP_PATH    := .build/$(APP_NAME).app
SRC_DIR     := OWAWidget
# Empty = host default (arm64 on Apple Silicon). Release packaging sets both macOS arches.
SWIFT_BUILD_ARGS ?=
# `-c release`: SwiftPM defaults to debug, which would ship every `#if DEBUG` block (cleartext
# /tmp logs with meeting titles, the Debug settings section) to users.
# --force-resolved-versions: a release builds exactly the dependency revisions committed in
# Package.resolved, never whatever a `from:` range would resolve to today.
RELEASE_SWIFT_BUILD_ARGS := -c release --arch arm64 --arch x86_64 --force-resolved-versions
INFO_PLIST  := $(SRC_DIR)/Info.plist
CODE_SIGN_IDENTITY ?= -
# Releases must be Developer ID signed: TCC and Keychain grants then survive Sparkle updates, and
# only such builds can be notarized. codesign matches the name by substring, so this picks the
# certificate from the login Keychain; pass its SHA-1 if several Developer ID certificates match.
RELEASE_SIGN_IDENTITY ?= Developer ID Application
# `make run` signs with Developer ID when the login Keychain has it: Keychain "Always Allow" and
# Calendar access then survive rebuilds, while an ad-hoc build asks again after every change
# (its requirement is the cdhash). Without the certificate it falls back to ad-hoc. Recursive
# `=`, so `security` runs only for `make run`. An explicit CODE_SIGN_IDENTITY wins.
DEV_SIGN_IDENTITY = $(shell security find-identity -v -p codesigning 2>/dev/null | grep -q '"$(RELEASE_SIGN_IDENTITY)' && echo '$(RELEASE_SIGN_IDENTITY)' || echo -)
RUN_SIGN_IDENTITY = $(if $(filter command line environment override,$(origin CODE_SIGN_IDENTITY)),$(CODE_SIGN_IDENTITY),$(DEV_SIGN_IDENTITY))
# secure: Apple's timestamp server, required by notarization. none: local builds only.
SIGN_TIMESTAMP ?= secure
APP_BUNDLE_ID_BASE := com.owawidget.MacOwaWidget
APP_BUNDLE_ID_DEV := $(APP_BUNDLE_ID_BASE).dev
APP_BUNDLE_ID ?= $(APP_BUNDLE_ID_BASE)
VERSION_FILE := VERSION
RELEASE_NOTES_FILE := RELEASE_NOTES.md
DIST_DIR := dist
WATCH_DEBOUNCE ?= 2

# Sparkle artifacts produced by `swift package resolve` for the SPM binaryTarget.
MCP_BRIDGE_PRODUCT := OWAWidgetMCPBridge
MCP_BRIDGE_NAME    := owawidget-mcp

SPARKLE_ARTIFACTS_DIR := .build/artifacts/sparkle/Sparkle
SPARKLE_FRAMEWORK     := $(SPARKLE_ARTIFACTS_DIR)/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework

.PHONY: build bundle release-bundle validate-release-notes test release-package run kill clean watch logs mockups help

## Validate latest release notes structure (RU/EN)
validate-release-notes:
	@./scripts/validate_release_notes.sh $(RELEASE_NOTES_FILE)

## Run the full unit-test suite (mandatory gate before release-package)
test:
	swift test $(SWIFT_BUILD_ARGS) 2>&1

## Compile Swift sources
build:
	swift build $(SWIFT_BUILD_ARGS) 2>&1

## Assemble .app bundle from compiled binary (native arch by default)
bundle: build
	@set -e; \
	BIN_DIR="$$(swift build $(SWIFT_BUILD_ARGS) --show-bin-path)"; \
	BINARY="$$BIN_DIR/$(APP_NAME)"; \
	RESOURCE_BUNDLE="$$BIN_DIR/$(APP_NAME)_$(APP_NAME).bundle"; \
	mkdir -p $(APP_PATH)/Contents/MacOS; \
	mkdir -p $(APP_PATH)/Contents/Resources; \
	mkdir -p $(APP_PATH)/Contents/Frameworks; \
	rm -rf "$(APP_PATH)/$(APP_NAME)_$(APP_NAME).bundle"; \
	cp "$$BINARY" "$(APP_PATH)/Contents/MacOS/$(APP_NAME)"; \
	cp $(INFO_PLIST) $(APP_PATH)/Contents/; \
	VERSION=$$(tr -d '[:space:]' < "$(VERSION_FILE)"); \
	[ -n "$$VERSION" ] || (echo "$(VERSION_FILE) is empty" && exit 1); \
	BUILD_NUMBER=$$(git rev-list --count HEAD 2>/dev/null || echo "1"); \
	case "$$BUILD_NUMBER" in \
	  ''|*[!0-9]*) BUILD_NUMBER=1 ;; \
	esac; \
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $$VERSION" "$(APP_PATH)/Contents/Info.plist" >/dev/null 2>&1 || \
	  /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $$VERSION" "$(APP_PATH)/Contents/Info.plist"; \
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $$BUILD_NUMBER" "$(APP_PATH)/Contents/Info.plist" >/dev/null 2>&1 || \
	  /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $$BUILD_NUMBER" "$(APP_PATH)/Contents/Info.plist"; \
	/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(APP_BUNDLE_ID)" "$(APP_PATH)/Contents/Info.plist"; \
	if [ "$(APP_BUNDLE_ID)" = "$(APP_BUNDLE_ID_DEV)" ]; then \
	  /usr/libexec/PlistBuddy -c "Set :CFBundleURLTypes:0:CFBundleURLSchemes:0 owawidget-dev" "$(APP_PATH)/Contents/Info.plist"; \
	fi; \
	if [ -d "$$RESOURCE_BUNDLE" ]; then cp -R "$$RESOURCE_BUNDLE" $(APP_PATH)/Contents/Resources/; fi
	@if [ -d "$(SRC_DIR)/Resources" ]; then cp -R $(SRC_DIR)/Resources/*.lproj $(APP_PATH)/Contents/Resources/; fi
	@if [ -f "$(SRC_DIR)/Resources/AppIcon.icns" ]; then cp "$(SRC_DIR)/Resources/AppIcon.icns" "$(APP_PATH)/Contents/Resources/AppIcon.icns"; fi
	@cp $(SRC_DIR)/Resources/MailEditor.html $(SRC_DIR)/Resources/MailEditor-Licenses.txt $(APP_PATH)/Contents/Resources/
	@printf 'APPL????' > $(APP_PATH)/Contents/PkgInfo
	@# Embed Sparkle.framework so the auto-updater works at runtime.
	@if [ ! -d "$(SPARKLE_FRAMEWORK)" ]; then \
	  echo "Sparkle.framework not found at $(SPARKLE_FRAMEWORK)."; \
	  echo "Run 'swift package resolve' once to download Sparkle's binary artifact."; \
	  exit 1; \
	fi
	@rm -rf "$(APP_PATH)/Contents/Frameworks/Sparkle.framework"
	@ditto "$(SPARKLE_FRAMEWORK)" "$(APP_PATH)/Contents/Frameworks/Sparkle.framework"
	@# MCP bridge: the stdio binary MCP clients launch. It only relays to the app's Unix
	@# socket; scripts/sign_app.sh signs it without entitlements (no network, no TCC).
	@# rm first, never overwrite in place: MCP clients keep the bridge running across rebuilds,
	@# and rewriting the file under a live process makes the kernel reject its next code page
	@# (cs_mtime != mtime) and SIGKILL it. A fresh inode leaves the running copy intact.
	@mkdir -p "$(APP_PATH)/Contents/Helpers"
	@rm -f "$(APP_PATH)/Contents/Helpers/$(MCP_BRIDGE_NAME)"
	@cp "$$(swift build $(SWIFT_BUILD_ARGS) --show-bin-path)/$(MCP_BRIDGE_PRODUCT)" "$(APP_PATH)/Contents/Helpers/$(MCP_BRIDGE_NAME)"
	@# Signing (identity, entitlements, nested Sparkle helpers) lives in one script
	@# shared with scripts/test_update_locally.sh; see the rationale there.
	bash scripts/sign_app.sh "$(APP_PATH)" "$(CODE_SIGN_IDENTITY)" "$(SIGN_TIMESTAMP)"
	@echo "✓ Bundle ready: $(APP_PATH)"

## Release .app bundle: universal binary (Apple Silicon + Intel)
release-bundle:
	@$(MAKE) bundle SWIFT_BUILD_ARGS="$(RELEASE_SWIFT_BUILD_ARGS)" CODE_SIGN_IDENTITY="$(RELEASE_SIGN_IDENTITY)" SIGN_TIMESTAMP=secure
	@codesign -dvv "$(APP_PATH)" 2>&1 | grep -q '^Authority=Developer ID Application:' || \
	  (echo "Release bundle is not Developer ID signed (RELEASE_SIGN_IDENTITY=$(RELEASE_SIGN_IDENTITY))." >&2 && exit 1)
	@lipo -info "$(APP_PATH)/Contents/MacOS/$(APP_NAME)" | grep -q 'x86_64' || \
	  (echo "Release binary missing x86_64 (Intel). Check SWIFT_BUILD_ARGS." >&2 && exit 1)
	@lipo -info "$(APP_PATH)/Contents/MacOS/$(APP_NAME)" | grep -q 'arm64' || \
	  (echo "Release binary missing arm64 (Apple Silicon). Check SWIFT_BUILD_ARGS." >&2 && exit 1)
	@lipo -info "$(APP_PATH)/Contents/Helpers/$(MCP_BRIDGE_NAME)" | grep -q 'x86_64' || \
	  (echo "MCP bridge missing x86_64 (Intel). Check SWIFT_BUILD_ARGS." >&2 && exit 1)
	@lipo -info "$(APP_PATH)/Contents/Helpers/$(MCP_BRIDGE_NAME)" | grep -q 'arm64' || \
	  (echo "MCP bridge missing arm64 (Apple Silicon). Check SWIFT_BUILD_ARGS." >&2 && exit 1)
	@echo "✓ Universal binary: $$(lipo -info "$(APP_PATH)/Contents/MacOS/$(APP_NAME)" | sed 's/.*: //')"

## Build .app and package release zip + appcast.xml.
## Internally delegates to scripts/package_release.sh which:
##   1) builds the Developer ID signed bundle (re-invokes this Makefile's release-bundle target),
##   2) notarizes and staples it, then creates the versioned zip,
##   3) EdDSA-signs it via Sparkle's sign_update,
##   4) emits dist/appcast.xml with the resulting signature/length.
release-package: validate-release-notes test
	@test -f $(VERSION_FILE) || (echo "Missing $(VERSION_FILE)" && exit 1)
	@test -f $(RELEASE_NOTES_FILE) || (echo "Missing $(RELEASE_NOTES_FILE)" && exit 1)
	@bash scripts/package_release.sh

## Kill running instance
kill:
	@-pkill -x $(APP_NAME) 2>/dev/null; true

## Build, bundle and launch
run: kill
	@$(MAKE) bundle APP_BUNDLE_ID="$(APP_BUNDLE_ID_DEV)" CODE_SIGN_IDENTITY="$(RUN_SIGN_IDENTITY)" SIGN_TIMESTAMP=none
	open $(APP_PATH)

## Clean build artifacts
clean:
	swift package clean
	rm -rf $(APP_PATH)

## Auto-rebuild on .swift file changes (requires: brew install fswatch)
watch: run
	@which fswatch > /dev/null 2>&1 || (echo "Install: brew install fswatch" && exit 1)
	@echo "Watching $(SRC_DIR)/ for changes... (Ctrl+C to stop)"
	@set -u; \
	cleanup() { $(MAKE) --no-print-directory kill >/dev/null 2>&1 || true; }; \
	trap 'cleanup; exit 0' INT TERM; \
	trap cleanup EXIT; \
	fswatch -o \
	        --event Updated \
	        --event Created \
	        --event Removed \
	        --event Renamed \
	        -e ".*\.o$$" \
	        -e ".*\.d$$" \
	        -e ".*\.swp$$" \
	        $(SRC_DIR)/ | while IFS= read -r _; do \
	    while IFS= read -r -t $(WATCH_DEBOUNCE) _; do :; done; \
	    echo "\n──── change detected → rebuilding ────"; \
	    if $(MAKE) --no-print-directory run APP_BUNDLE_ID="$(APP_BUNDLE_ID_DEV)"; then \
	        echo "✓ Rebuild succeeded. Watching for next change..."; \
	    else \
	        echo "✗ Rebuild failed. Fix the error and save again to retry."; \
	    fi; \
	done

## Show recent diagnostic logs
logs:
	/usr/bin/log show --info --style compact --last 20m --predicate 'subsystem == "com.owawidget" && (category == "CalendarService" || category == "OWACalendarProvider" || category == "OWAClient")'

## Render README / landing mockups (docs/mockups → docs/images)
mockups:
	@./scripts/render_mockups.sh

help:
	@echo "make build   — compile Swift sources"
	@echo "make release-package — universal (arm64+x86_64) zip + appcast from VERSION"
	@echo "make run     — build, bundle and launch"
	@echo "make watch   — auto-rebuild on file changes"
	@echo "make logs    — show recent diagnostic logs"
	@echo "make mockups — render README screenshots from docs/mockups"
	@echo "make clean   — remove build artifacts"
	@echo "make kill    — stop running instance"
	@echo "Local dev bundle id: $(APP_BUNDLE_ID_DEV)"
	@echo "Release bundle id: $(APP_BUNDLE_ID_BASE)"
	@echo "make run signs with Developer ID when the Keychain has it, otherwise ad-hoc"
	@echo "make run CODE_SIGN_IDENTITY=- — force ad-hoc signing"
