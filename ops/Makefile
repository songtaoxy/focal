REPO_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)
GENERATED_DIR := $(REPO_ROOT)/ops/.generated

.PHONY: lint test-core generate verify clean-generated

lint:
	python3 "$(REPO_ROOT)/tools/lint/verify_architecture.py"

test-core:
	swift test --package-path "$(REPO_ROOT)/modules"

generate:
	mkdir -p "$(GENERATED_DIR)"
	xcodegen generate --spec "$(REPO_ROOT)/ops/xcodegen/project.yml" --project "$(GENERATED_DIR)"

verify: lint test-core generate

clean-generated:
	rm -rf "$(GENERATED_DIR)"
