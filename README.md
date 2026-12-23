<h1 align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/icon-dark.png">
    <img src="docs/icon.png" width="96" alt="Jot icon">
  </picture><br>
  Jot<br>
</h1>



<h3 align="center">
A lightweight editor for macOS.
</h3>

<hr>

<p align="center">
  - No plugins<br>
  - No AI integration<br>
  - Supports RTL languages
</p>
<br>
<p align="center">
  <img src="docs/screenshot-both.png" alt="screenshots">
</p>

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
make test       # 93 tests
make bench      # performance numbers
```

## License

MIT — see [LICENSE](LICENSE).
