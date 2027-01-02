.DEFAULT_GOAL := help

# Configuration
PROJECT ?= Tidemark.xcodeproj
SCHEME ?= Tidemark
APP_NAME ?= Tidemark
CONFIGURATION ?= Debug
DESTINATION ?= platform=macOS
KIT_PATH ?= Packages/TidemarkKit
INSTALL_DIR ?= /Applications
INSTALL_SIGNING_IDENTITY ?= Developer ID Application
APP_PATH = $(shell xcodebuild -quiet -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIGURATION) -destination "$(DESTINATION)" -showBuildSettings -json | /usr/bin/python3 -c 'import json, sys; data = json.load(sys.stdin); item = next(entry for entry in data if entry.get("target") == "$(APP_NAME)"); settings = item["buildSettings"]; print(settings["TARGET_BUILD_DIR"] + "/" + settings["FULL_PRODUCT_NAME"])')

# Build and Run
.PHONY: build
build: ## Build the app
	@echo "Building $(SCHEME)..."
	@set -o pipefail; NSUnbufferedIO=YES xcodebuild -quiet -project $(PROJECT) -scheme $(SCHEME) -configuration $(CONFIGURATION) -destination "$(DESTINATION)" -allowProvisioningUpdates build 2>&1 | xcbeautify --disable-logging
	@echo "Build completed."

.PHONY: build-kit
build-kit: ## Build the TidemarkKit package on its own
	swift build --package-path $(KIT_PATH)

.PHONY: run
run: build ## Build, then relaunch the app
	@$(MAKE) --no-print-directory launch

.PHONY: launch
launch: ## Relaunch the last built app, without building
	@app_path="$(APP_PATH)"; \
	[ -d "$$app_path" ] || { echo "No built app at $$app_path. Run make run first."; exit 1; }; \
	newer=$$(find Sources $(KIT_PATH)/Sources -name '*.swift' -newer "$$app_path/Contents/MacOS" | head -3); \
	[ -z "$$newer" ] || echo "Warning: sources are newer than the built app, e.g. $$newer"; \
	pkill -f "$$app_path/Contents/MacOS/" && sleep 1; \
	open -n "$$app_path"

.PHONY: install
install: override CONFIGURATION := Release
install: build ## Build the Release app, install it in /Applications, and launch it
	@set -eu; \
	app_path="$(APP_PATH)"; destination="$(INSTALL_DIR)/$(APP_NAME).app"; \
	staging=$$(mktemp -d "$(INSTALL_DIR)/.tidemark-install.XXXXXX"); \
	trap 'status=$$?; if [ "$$status" -ne 0 ] && [ -e "$$staging/previous.app" ]; then echo "Previous app retained at $$staging/previous.app" >&2; else rm -rf "$$staging"; fi' EXIT; \
	ditto "$$app_path" "$$staging/$(APP_NAME).app"; \
	codesign --force --sign "$(INSTALL_SIGNING_IDENTITY)" --options runtime --timestamp=none "$$staging/$(APP_NAME).app"; \
	codesign --verify --deep --strict "$$staging/$(APP_NAME).app"; \
	if [ -e "$$destination" ]; then \
		requirement=$$(codesign -d -r- "$$destination" 2>&1 | sed -n 's/^designated => //p'); \
		[ -n "$$requirement" ] || { echo "Cannot determine installed app's signing identity."; exit 1; }; \
		codesign --verify -R="$$requirement" "$$staging/$(APP_NAME).app" || { echo "Signing identity changed; refusing to replace the installed app."; exit 1; }; \
		pkill -fx "$$destination/Contents/MacOS/$(APP_NAME)" || true; \
		count=0; while pgrep -fx "$$destination/Contents/MacOS/$(APP_NAME)" >/dev/null; do \
			[ "$$count" -lt 15 ] || { echo "Installed app did not quit."; exit 1; }; \
			sleep 1; count=$$((count + 1)); \
		done; \
		mv "$$destination" "$$staging/previous.app"; \
	fi; \
	if ! mv "$$staging/$(APP_NAME).app" "$$destination"; then \
		[ ! -e "$$staging/previous.app" ] || mv "$$staging/previous.app" "$$destination"; \
		exit 1; \
	fi; \
	open "$$destination"

.PHONY: test
test: ## Run the engine and data package tests
	swift test --package-path $(KIT_PATH)

.PHONY: serve-dashboard
serve-dashboard: ## Serve the password-protected web dashboard
	node Server/tidemark.mjs

.PHONY: test-dashboard
test-dashboard: ## Test the dashboard server on a temporary loopback port
	node --test Server/test.mjs

# Release
.PHONY: dmg
dmg: ## Build a signed, notarized DMG with the Xcode account (VERSION=x.y.z optional)
	@scripts/build-dmg.sh

.PHONY: release
release: RELEASE_COMMIT := $(shell git rev-parse HEAD)
release: ## Build the DMG and publish it as GitHub release vVERSION (VERSION=x.y.z required, NOTES=file optional)
	@[ -n "$(VERSION)" ] || { echo "Usage: make release VERSION=x.y.z [NOTES=file]"; exit 1; }
	@[ -n "$$NOTARY_PROFILE" ] || { echo "Set NOTARY_PROFILE to a notarytool keychain profile so the DMG is notarized."; exit 1; }
	@[ -z "$(NOTES)" ] || [ -f "$(NOTES)" ] || { echo "No notes file at $(NOTES)."; exit 1; }
	@git merge-base --is-ancestor $(RELEASE_COMMIT) origin/main || { echo "Push $(RELEASE_COMMIT) to origin/main first; the release tag must match the build."; exit 1; }
	@VERSION=$(VERSION) scripts/build-dmg.sh
	gh release create "v$(VERSION)" build/release/Tidemark-$(VERSION).dmg build/release/Tidemark-$(VERSION).dmg.sha256 \
		--title "Tidemark $(VERSION)" --target $(RELEASE_COMMIT) $(if $(NOTES),--notes-file "$(NOTES)",--generate-notes)

# Maintenance
.PHONY: clean
clean: ## Clean the Xcode build products and local build artifacts
	xcodebuild clean -project $(PROJECT) -scheme $(SCHEME)
	rm -rf "$(CURDIR)/.build" "$(KIT_PATH)/.build"

.PHONY: format
format: ## Format Swift sources in place
	swift format -r -p -i .

.PHONY: lint
lint: ## Check Swift formatting
	swift format lint -r -p .

.PHONY: build-server
build-server: ## Write buildServer.json for SourceKit-LSP editors
	xcode-build-server config -project $(PROJECT) -scheme $(SCHEME)

# Help
.PHONY: help
help: ## List the available targets
	@awk 'BEGIN { FS = ":.*## " } /^[a-zA-Z0-9_.-]+:.*## / { printf "  %-16s %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
