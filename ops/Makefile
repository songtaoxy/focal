REPO_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)
GENERATED_DIR := $(REPO_ROOT)/ops/.generated
CONFIG ?= debug
CLI_BIN_DIR ?= $(HOME)/.local/bin
DONUT_ROOT ?= $(shell if [ -d "$(REPO_ROOT)/../donut/modules" ]; then cd "$(REPO_ROOT)/../donut" && pwd; elif [ -d "$(REPO_ROOT)/../../../donut/modules" ]; then cd "$(REPO_ROOT)/../../../donut" && pwd; fi)
MTABLE_ROOT ?= $(shell if [ -f "$(REPO_ROOT)/../mtable/Package.swift" ]; then cd "$(REPO_ROOT)/../mtable" && pwd; elif [ -f "$(REPO_ROOT)/../../../mtable/Package.swift" ]; then cd "$(REPO_ROOT)/../../../mtable" && pwd; fi)
VELLUM_ROOT ?= $(shell if [ -f "$(REPO_ROOT)/../vellum/Package.swift" ]; then cd "$(REPO_ROOT)/../vellum" && pwd; elif [ -f "$(REPO_ROOT)/../../../vellum/Package.swift" ]; then cd "$(REPO_ROOT)/../../../vellum" && pwd; fi)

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
	@if [ -z "$(MTABLE_ROOT)" ] || [ ! -f "$(MTABLE_ROOT)/Package.swift" ]; then \
		echo "Error: MTable repository not found (set MTABLE_ROOT=/path/to/mtable)." >&2; \
		exit 1; \
	fi
	@if [ -z "$(VELLUM_ROOT)" ] || [ ! -f "$(VELLUM_ROOT)/Package.swift" ]; then \
		echo "Error: Vellum repository not found (set VELLUM_ROOT=/path/to/vellum)." >&2; \
		exit 1; \
	fi
	mkdir -p "$(GENERATED_DIR)"
	ln -sfn "$(DONUT_ROOT)" "$(GENERATED_DIR)/DonutPkg"
	ln -sfn "$(MTABLE_ROOT)" "$(GENERATED_DIR)/MTablePkg"
	ln -sfn "$(VELLUM_ROOT)" "$(GENERATED_DIR)/VellumPkg"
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