REPO_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)
GENERATED_DIR := $(REPO_ROOT)/ops/.generated
CONFIG ?= debug
CLI_BIN_DIR ?= $(HOME)/.local/bin

.PHONY: lint test-core generate verify build-mac-clt build-mac build-ios start install-cli clean-generated

lint:
	python3 "$(REPO_ROOT)/tools/lint/verify_architecture.py"

test-core:
	swift test --package-path "$(REPO_ROOT)/modules"

generate:
	mkdir -p "$(GENERATED_DIR)"
	swift "$(REPO_ROOT)/ops/release/FocalIcon.swift" "$(GENERATED_DIR)/Focal.xcassets"
	xcodegen generate --spec "$(REPO_ROOT)/ops/xcodegen/project.yml" --project "$(GENERATED_DIR)"

verify: lint test-core generate

build-mac-clt:
	bash "$(REPO_ROOT)/ops/release/build_mac_app_clt.sh" "$(CONFIG)"

build-mac: generate
	xcodebuild \
		-project "$(GENERATED_DIR)/Focal.xcodeproj" \
		-scheme FocalMac \
		-configuration Release \
		-destination 'platform=macOS' \
		-derivedDataPath "$(GENERATED_DIR)/DerivedData" \
		CODE_SIGNING_ALLOWED=NO \
		build

build-ios: generate
	xcodebuild \
		-project "$(GENERATED_DIR)/Focal.xcodeproj" \
		-scheme FocaliOS \
		-configuration Release \
		-destination 'generic/platform=iOS Simulator' \
		-derivedDataPath "$(GENERATED_DIR)/DerivedData" \
		CODE_SIGNING_ALLOWED=NO \
		build

start:
	bash "$(REPO_ROOT)/ops/release/focalstart"

install-cli:
	mkdir -p "$(CLI_BIN_DIR)"
	ln -sf "$(REPO_ROOT)/ops/release/focalstart" "$(CLI_BIN_DIR)/focalstart"
	@echo "Installed: $(CLI_BIN_DIR)/focalstart -> $(REPO_ROOT)/ops/release/focalstart"

clean-generated:
	rm -rf "$(GENERATED_DIR)"