APP_NAME := FB2 to EPUB
BUILD    := build
APP      := $(BUILD)/$(APP_NAME).app
BIN_PATH  = $(shell swift build -c release --show-bin-path)

.PHONY: all app cli test check fixtures install release clean

all: test app

## Build the .app bundle into build/ (ad-hoc signed, hardened runtime, not sandboxed).
app:
	swift build -c release --product FB2ToEPUB
	rm -rf "$(APP)"
	mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	cp "$(BIN_PATH)/FB2ToEPUB" "$(APP)/Contents/MacOS/FB2ToEPUB"
	cp App/Info.plist "$(APP)/Contents/Info.plist"
	codesign --force --sign - --options runtime "$(APP)"
	@echo "Built $(APP)"

## Build the command-line converter.
cli:
	swift build -c release --product fb2epub
	@echo "$(BIN_PATH)/fb2epub"

test:
	swift test

## Convert every fixture and validate with epubcheck (brew install epubcheck).
check:
	scripts/epubcheck-fixtures.sh

fixtures:
	python3 -I scripts/make_fixtures.py

## Copy the app to /Applications (replaces an older copy).
install: app
	rm -rf "/Applications/$(APP_NAME).app"
	cp -R "$(APP)" /Applications/

## Developer ID–signed, notarized DMG in build/release/ (see scripts/release.sh for one-time setup).
## Dry run without Apple: SIGN_ID=- NOTARIZE=0 make release
release:
	scripts/release.sh

clean:
	rm -rf .build "$(BUILD)"
