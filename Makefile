APP      := Edt.app
BINARY   := .build/release/Edt
CONTENTS := $(APP)/Contents
TESTBIN  := .build/tests/jot-tests

SOURCES  := $(wildcard Sources/JotKit/*.swift)
TESTS    := $(wildcard Tests/Runner/*.swift)

.PHONY: all app run debug test bench install clean

all: app

app:
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(CONTENTS)/MacOS $(CONTENTS)/Resources
	cp $(BINARY) $(CONTENTS)/MacOS/Edt
	cp Resources/Info.plist $(CONTENTS)/Info.plist
	cp Resources/Edt.icns $(CONTENTS)/Resources/
	codesign --force --sign - $(APP)
	@echo "Built $(APP)"

run: app
	open $(APP)

debug:
	swift build
	.build/debug/Edt

# The tests compile into the same module as the editor sources. That gives them
# access to its internals without widening the API, and avoids XCTest, which
# ships with Xcode rather than the Command Line Tools.
$(TESTBIN): $(SOURCES) $(TESTS)
	@mkdir -p .build/tests
	swiftc -O -swift-version 5 -o $(TESTBIN) $(SOURCES) $(TESTS) -framework AppKit

test: $(TESTBIN)
	@$(TESTBIN)

bench: $(TESTBIN)
	@$(TESTBIN) --bench-only

# The README's screenshots: the two windows, and one laid over the other (which
# needs Python with Pillow). Without --window, JotShot draws the content alone
# and needs no display session, which is useful over SSH.
shot:
	swift build -c release
	.build/release/JotShot docs/screenshot-dark.png --window --dark --size 560x470 \
		Samples/demo.swift Samples/sandwich.md
	.build/release/JotShot docs/screenshot-light.png --window --light --wrap --no-numbers --no-status \
		--select 1 --size 520x420 Samples/demo.swift Samples/sandwich.md
	python3 scripts/screenshot-both.py docs/screenshot-dark.png docs/screenshot-light.png docs/screenshot-both.png

# Replaces an earlier Edt, but never some other program of the same name. An
# installed Jot.app is left for its owner to remove.
install: app
	@if [ -e /Applications/$(APP) ] && [ "$$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' \
		/Applications/$(APP)/Contents/Info.plist 2>/dev/null)" != com.jot.editor ]; then \
		echo "/Applications/$(APP) is a different application; not replacing it." >&2; exit 1; fi
	rm -rf /Applications/$(APP)
	cp -R $(APP) /Applications/
	@echo "Installed to /Applications/$(APP)"
	@if [ -e /Applications/Jot.app ]; then \
		echo "Jot.app is still installed. Edt replaces it; quit it and move it to the Trash."; fi

clean:
	rm -rf .build $(APP) $(APP).zip
