REPO_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)
GENERATED_DIR := $(REPO_ROOT)/ops/.generated
CONFIG ?= debug
CLI_BIN_DIR ?= $(HOME)/.local/bin
DONUT_ROOT ?= $(shell if [ -d "$(REPO_ROOT)/../donut/modules" ]; then cd "$(REPO_ROOT)/../donut" && pwd; elif [ -d "$(REPO_ROOT)/../../../donut/modules" ]; then cd "$(REPO_ROOT)/../../../donut" && pwd; fi)

.PHONY: lint test-core generate verify build-mac-clt build-mac build-ios build start stop clean install-cli clean-generated

lint:
	python3 "$(REPO_ROOT)/tools/lint/verify_architecture.py"

test-core:
	swift test --package-path "$(REPO_ROOT)/modules"

generate:
	@if [ -z "$(DONUT_ROOT)" ] || [ ! -f "$(DONUT_ROOT)/Package.swift" ]; then \
		echo "Error: Donut repository not found (set DONUT_ROOT=/path/to/donut)." >&2; \
		exit 1; \
	fi
	mkdir -p "$(GENERATED_DIR)"
	ln -sfn "$(DONUT_ROOT)" "$(GENERATED_DIR)/DonutPkg"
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

build:
	bash "$(REPO_ROOT)/ops/scripts/app-ctl.sh" build

start:
	bash "$(REPO_ROOT)/ops/scripts/app-ctl.sh" start

stop:
	bash "$(REPO_ROOT)/ops/scripts/app-ctl.sh" stop

clean:
	bash "$(REPO_ROOT)/ops/scripts/app-ctl.sh" clean

install-cli:
	bash "$(REPO_ROOT)/ops/scripts/install-cli.sh"

clean-generated:
	rm -rf "$(GENERATED_DIR)"