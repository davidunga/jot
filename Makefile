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

# Renders the UI to a PNG without a display session — useful over SSH, and the
# only way to eyeball the editor when screen recording is not permitted. These
# are the README's screenshots; docs/screenshot-both.png is the two of them
# side by side, rebuilt with:
#   python3 -c "from PIL import Image; \
#     d=Image.open('docs/screenshot-dark.png'); l=Image.open('docs/screenshot-light.png'); \
#     f=lambda i:i.resize((880,round(i.height*880/i.width))); d,l=f(d),f(l); \
#     o=Image.new('RGBA',(880*2+24,d.height),(0,0,0,0)); o.paste(d,(0,0)); o.paste(l,(904,0)); \
#     o.save('docs/screenshot-both.png')"
shot:
	swift build -c release
	.build/release/JotShot docs/screenshot-dark.png  --dark  --size 640x420 Samples/demo.swift Samples/sandwich.md
	.build/release/JotShot docs/screenshot-light.png --light --wrap --select 1 --size 640x420 Samples/demo.swift Samples/sandwich.md
	@echo "Wrote docs/screenshot-{dark,light}.png"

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
