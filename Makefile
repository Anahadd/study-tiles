SHELL := /bin/zsh
export MACOSX_DEPLOYMENT_TARGET := 14.0
SWIFTC := xcrun swiftc -swift-version 5
SOURCES := Sources/main.swift Sources/Editor.swift Sources/Layout.swift Sources/Engine.swift
APP := .build/Study Tiles.app
BINARY := $(APP)/Contents/MacOS/StudyTiles

.PHONY: build test demo screenshots identity install
build:
	@mkdir -p "$(APP)/Contents/MacOS" "$(APP)/Contents/Resources"
	@cp Resources/Info.plist "$(APP)/Contents/"
	@cp Resources/Shortcuts.txt "$(APP)/Contents/Resources/"
	$(SWIFTC) $(SOURCES) -o "$(BINARY)"
	@./Scripts/sign.sh "$(CURDIR)/$(APP)"
	@codesign --verify --strict "$(APP)"

test:
	@mkdir -p .build
	$(SWIFTC) -D STUDIO_TESTS $(SOURCES) Tests/checks.swift -o .build/tests
	.build/tests --test
	.build/tests

demo: build
	open -n "$(APP)" --args --demo

screenshots:
	@mkdir -p .build docs/images
	$(SWIFTC) -D SCREENSHOTS $(SOURCES) Tests/Screenshots.swift -o .build/screenshots
	.build/screenshots

identity:
	./Scripts/create-local-identity.sh

install: build
	@./Scripts/install.sh "$(CURDIR)/$(APP)"
