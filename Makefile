SHELL := /bin/bash
.DEFAULT_GOAL := debug

ARCH := $(shell uname -m)
DATA := .build/DerivedData
BUILD := xcodebuild -quiet -scheme Neko -derivedDataPath "$(DATA)" -disableAutomaticPackageResolution
LOCAL := $(BUILD) -destination "platform=macOS,arch=$(ARCH)" ONLY_ACTIVE_ARCH=YES -configuration Debug
PRODUCTS := $(DATA)/Build/Products
DIST ?= dist/Neko
ARCHIVE = $(DIST)/$(shell python3 -B scripts/updates.py archive-name)

.PHONY: debug run test release package feed test-updates test-pricing previews motion measure prices lint format check

debug:
	$(LOCAL) build

run: debug
	open "$(PRODUCTS)/Debug/Neko.app"

test:
	$(LOCAL) test

release:
	$(BUILD) -destination "generic/platform=macOS" -configuration Release ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" build

package: release
	python3 -B scripts/updates.py package "$(PRODUCTS)/Release/Neko.app" "$(DIST)"

feed:
	python3 -B scripts/updates.py feed "$(ARCHIVE)"

test-updates:
	python3 -B scripts/test_updates.py "$(ARCHIVE)"

previews: debug
	@out=$$(mktemp -d "$${TMPDIR%/}/Neko-Previews.XXXXXX") && \
		NEKO_PREVIEWS="$$out" "$(PRODUCTS)/Debug/Neko.app/Contents/MacOS/Neko" && \
		echo "$$out"

measure: debug
	@out=$$(mktemp -d "$${TMPDIR%/}/Neko-Measure.XXXXXX") && \
		NEKO_PREVIEWS="$$out" NEKO_MEASURE="$${NEKO_MEASURE:-compare}" "$(PRODUCTS)/Debug/Neko.app/Contents/MacOS/Neko" && \
		echo "$$out"

motion: debug
	@set -e; out=$$(mktemp -d "$${TMPDIR%/}/Neko-Motion.XXXXXX"); \
	for mode in standard reduced; do \
		NEKO_PREVIEWS="$$out" NEKO_MOTION="$$mode" "$(PRODUCTS)/Debug/Neko.app/Contents/MacOS/Neko"; \
	done; echo "$$out"

prices:
	@set -e; out=$$(mktemp -d "$${TMPDIR%/}/Neko-Prices.XXXXXX"); \
	trap 'rm -f "$$out/openai.md" "$$out/claude.md" "$$out/openrouter.json" "$$out/models-dev.json"; rmdir "$$out"' EXIT; \
	curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 45 --max-filesize 4000000 \
	    https://developers.openai.com/api/docs/pricing.md -o "$$out/openai.md"; \
	curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 45 --max-filesize 4000000 \
	    https://platform.claude.com/docs/en/about-claude/pricing.md -o "$$out/claude.md"; \
	curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 45 --max-filesize 16000000 \
	    https://openrouter.ai/api/v1/models -o "$$out/openrouter.json"; \
	curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 45 --max-filesize 16000000 \
	    https://models.dev/api.json -o "$$out/models-dev.json"; \
	TEST_RUNNER_NEKO_PRICE_TABLES="$$out" $(filter-out -quiet,$(LOCAL)) test -only-testing:NekoTests/OfficialPricingTests

lint:
	xcrun swift-format lint --strict --recursive App Core Tests

format:
	xcrun swift-format format --in-place --recursive App Core Tests

test-pricing:
	python3 -B scripts/pricing.py --check
	python3 -B scripts/test_pricing.py

check: lint test-pricing test package
	$(MAKE) test-updates
