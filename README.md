<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/header-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="docs/header-light.svg">
  <img alt="Edt — Text editor for macOS, by unga" src="docs/header-light.svg">
</picture>

<h3 align="center">
A no-nonsense text|code editor for macOS.
</h3>

Edt is a native macOS text editor for plain text, code and Markdown, with
per-paragraph writing direction.

<p align="left">
  - No plugins<br>
  - No AI integration<br>
  - Supports RTL languages
</p>
<br>
<p align="center">
  <img src="docs/screenshot-both.png" width="932" alt="Edt in dark, showing Swift code, and in light, showing Markdown with English, right-to-left Hebrew and Arabic, and Python">
</p>

## Install

**[Download the latest release](https://github.com/davidunga/jot/releases/latest)** — unzip and drag to `/Applications`.

Or build from source:

```sh
make            # builds Edt.app
open Edt.app
```

Requires macOS 13+ and a Swift 6 toolchain (Xcode *or* just the Command Line
Tools — `xcode-select --install`). No dependencies; nothing is fetched at build
time.

```sh
make run        # build and launch
make install    # copy to /Applications
make test
make bench      # performance numbers
```

### Coming from Jot

Edt is Jot under a new name. Quit Jot, install Edt, and your settings and
unsaved tabs are there. Then move `Jot.app` to the Trash. The two share their
settings, so only one can run at a time. Going back, Jot will not reopen tabs
started in Edt; their text is in `~/Library/Application Support/Jot/Drafts`.

## License

MIT — see [LICENSE](LICENSE).
