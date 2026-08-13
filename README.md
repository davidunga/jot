<h1 align="center">
  <img src="docs/icon.png" width="96" alt="Jot icon"><br>
  Jot
</h1>

<p align="center">
  A fast, lightweight text and code editor for macOS.<br>
  <sub><b>ἰῶτα</b> / <b>יוד</b> — <i>the smallest letter</i>.</sub>
</p>

<p align="center">
  <img src="docs/screenshot-both.png" alt="screenshots">
</p>

Native AppKit — no web view, no Electron. Syntax highlighting, tabs, and
right-to-left support that goes past "the text renders."

## Install

**[Download the latest release](https://github.com/davidunga/jot/releases/latest)** — unzip and drag to `/Applications`.

Or build from source:

```sh
make            # builds Jot.app
open Jot.app
```

Requires macOS 13+ and a Swift 6 toolchain (Xcode *or* just the Command Line
Tools — `xcode-select --install`). No dependencies; nothing is fetched at build
time.

```sh
make run        # build and launch
make install    # copy to /Applications
make test       # 65 tests
make bench      # performance numbers
```

Try it on the bundled samples:

```sh
open -a "$PWD/Jot.app" Samples/hebrew.md Samples/demo.swift Samples/bidi.js
```

---

## Speed

Two decisions do most of the work.

**Colours are temporary attributes.** Highlighting is written with
`NSLayoutManager.setTemporaryAttributes`, which never touches the text storage:
no attribute mutation, no edit notification, no relayout. Colouring a screen is
a draw-time concern only.

**Only the viewport is tokenized.** A hand-written scanner runs over the visible
lines plus a screen of margin. A per-line state cache (block comment depth,
open string) is carried forward so scrolling into the middle of a 60k-line file
resolves correctly without re-scanning it, and an edit invalidates only from the
edited line onward. The line index is spliced incrementally rather than rebuilt.

Measured on an M-series Mac, 2.37 MB / 60,001 lines of Swift (`make bench`):

| | |
|---|---|
| Highlight one viewport (60 lines) | **0.36 ms** |
| Line index maintenance, per keystroke | **0.12 ms** |
| Tokenizer throughput | **77 MB/s** |
| Line index, full rebuild | 3.2 ms |
| Cold jump to end of file | 26 ms |

A 60 fps frame is 16.7 ms, so a viewport re-highlight is about 2% of one.

Keyword lookup builds its comparison string on the stack, so identifiers of 15
bytes or fewer cost no heap allocation. The scanner works over UTF-16 code
units directly, which is what `NSTextStorage` ranges are addressed in — no
index conversion on the hot path.

---

## Editing

Tabs (⌘T new, ⌘W close, ⌘1–9, ⌃⇥), drag-and-drop to open, dirty markers,
Open Recent.

Find and replace (⌘F, ⌘G, ⇧⌘G), Go to Line (⌘L), toggle comment (⌘/), shift
left/right (⌘[ / ⌘]), duplicate line (⇧⌘D), delete line (⌃⇧K), move line
(⌥↑ / ⌥↓), auto-indent, bracket and quote auto-closing that knows not to fire
inside a word.

Soft wrap (⌥⌘W), line numbers, font size (⌘+ / ⌘- / ⌘0), light/dark themes that
follow the system by default (⌃⌘T to cycle).

CRLF and CR line endings are detected on open, normalized to LF in memory, and
written back in the original form.

21 languages: Swift, Python, JavaScript, TypeScript, JSON, Rust, Go, C, C++,
Objective-C, Java, Kotlin, Ruby, PHP, Shell, YAML, TOML, CSS, SQL, Lua, HTML/XML
and Markdown.

---

## Right-to-left

Most editors treat RTL as "the glyphs come out in the right order." That is the
part CoreText does for free. The parts that actually make an RTL file pleasant
to edit are the ones below.

**Direction is resolved per paragraph, not per file.** The Unicode
Bidirectional Algorithm's rule P2/P3 — first strong character wins — is applied
to each paragraph independently. In a Markdown file that mixes Hebrew prose with
English notes and a fenced code block, each block lands on its own side. In a
Swift file, code stays left-to-right while an Arabic comment on line 13 lays out
right-to-left, in place, without dragging the code with it.

Three modes, in the status bar or the **Text** menu: **Auto** (per paragraph),
**LTR**, **RTL** (⌃⌘← / ⌃⌘→).

**Only the gutter follows the document.** When the base direction is RTL the
line-number gutter moves to the side the text now starts from. The tab bar,
status bar and scroller stay left-to-right — the window does not rearrange
itself around whichever file happens to be open.

**RTL documents wrap to the window.** Right-alignment needs a right edge, and a
horizontally unbounded canvas has none. Paragraphs inside an otherwise-LTR file
are left alone — a Hebrew comment belongs beside its code, not flung to the far
margin.

**Invisible characters are drawn.** Bidi controls (LRM, RLM, ALM, the
embeddings, overrides and isolates) get a red tick where they sit; zero-width
joiners, ZWSP, BOM and non-breaking spaces get a fainter one. These are
zero-width by definition, so every other tool shows you nothing at all — which
is what makes them a good hiding place. `Samples/bidi.js` contains a
"trojan source" style RLO that makes a comment read as `admin only` while the
bytes say otherwise; Jot marks it.

**Controls can be inserted deliberately** — Text ▸ Insert Bidi Control — for the
cases where you need an explicit LRM or an isolate to make a mixed-direction
string behave.

**The font cascade keeps the grid.** SF Mono carries no Hebrew or Arabic glyphs,
and left alone CoreText substitutes a proportional face, which shreds the
column alignment the moment a file mixes scripts. Jot names monospaced
fallbacks that cover those scripts.

The status bar shows the direction of the paragraph the caret is in, so you can
always tell which way the line you are editing actually runs.

---

## Layout

```
Sources/JotKit/     the editor
  Lexer.swift           line-at-a-time tokenizer, three scan styles
  Highlighter.swift     state cache + temporary-attribute application
  LineIndex.swift       incremental line-start index
  BiDi.swift            direction resolution (rules P2/P3), control classification
  EditorPane.swift      one open document: text stack, direction, file I/O
  EditorLayoutManager   invisible-character marking
  Language*.swift       language definitions
Sources/Jot/        app entry point
Sources/JotShot/    headless PNG renderer (see `make shot`)
Tests/Runner/         tests + benchmark
```

### Testing without Xcode

XCTest ships with Xcode, not the Command Line Tools, so `make test` compiles the
test files together with the editor sources into a single module and runs the
result. Same-module compilation also gives the tests access to internals without
widening the public API.

The line-index splice is fuzzed against a full rebuild over 3,000 random edits;
the scanner is checked for termination against degenerate input in every
language; the bidi rules are checked at chunk boundaries and across surrogate
pairs.

### Seeing the UI headlessly

`make shot` renders a fully laid-out window to a PNG with no display session —
it produces the screenshots at the top of this page. Note that AppKit
deliberately ignores *temporary* attributes outside an on-screen context, so the
renderer copies them onto the text storage first, or the capture comes out
monochrome.

---

## Known limits

- No file tree or project drawer — files and folders open as tabs, one file each.
- No LSP, completion, or diagnostics.
- Syntax highlighting is regular, not a real parser: it is per-line and
  state-machine based, so constructs that need arbitrary lookahead (JSX,
  here-docs, nested template interpolation) are approximated.
- Per-paragraph direction resolution is skipped for documents over 2 MB, which
  fall back to a single base direction for the whole file.
- Tabs cannot be reordered by dragging.
- The app is signed ad-hoc, not notarized. On first launch macOS may need
  right-click ▸ Open, or `xattr -dr com.apple.quarantine Jot.app`.

## License

MIT — see [LICENSE](LICENSE).
