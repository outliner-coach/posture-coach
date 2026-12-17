APP := build/PostureCoach.app
CONTENTS := $(APP)/Contents
FLAGS := -swift-version 5 -parse-as-library -target $(shell uname -m)-apple-macosx14.0
SOURCES := $(wildcard Sources/*.swift)
TESTS := $(wildcard Tests/*.swift)

.PHONY: build test verify icon
build: $(CONTENTS)/_CodeSignature/CodeResources

$(CONTENTS)/_CodeSignature/CodeResources: $(SOURCES) Info.plist build/PostureCoach.icns Makefile
	mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources
	swiftc $(FLAGS) -O $(SOURCES) -o $(CONTENTS)/MacOS/PostureCoach
	cp Info.plist $(CONTENTS)/
	cp build/PostureCoach.icns $(CONTENTS)/Resources/
	codesign --force --sign - $(APP)

icon: build/PostureCoach.icns

build/PostureCoach.icns: Tools/Icon.swift
	mkdir -p build/PostureCoach.iconset
	swift Tools/Icon.swift
	iconutil -c icns build/PostureCoach.iconset -o $@

test:
	mkdir -p build
	swiftc $(FLAGS) $(filter-out Sources/App.swift,$(SOURCES)) $(TESTS) -o build/PostureCoachTests
	build/PostureCoachTests

verify: build
	plutil -lint $(CONTENTS)/Info.plist
	codesign --verify --strict --verbose $(APP)

.PHONY: preview
preview: icon
	swiftc $(FLAGS) -D PREVIEW $(SOURCES) Tools/Preview.swift -o build/Preview
	build/Preview
