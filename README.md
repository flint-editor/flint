# flint

A small, very fast code editor written in assembly, with a terminal, Git and an agents panel built in,
and native extensions. Runs on macOS (Apple silicon), Linux (x86-64, Wayland and X11) and Windows (x64).

[![ci](https://github.com/flint-editor/flint/actions/workflows/ci.yml/badge.svg)](https://github.com/flint-editor/flint/actions/workflows/ci.yml)
[![release](https://github.com/flint-editor/flint/actions/workflows/release.yml/badge.svg)](https://github.com/flint-editor/flint/actions/workflows/release.yml)
[![latest release](https://img.shields.io/github/v/release/flint-editor/flint?label=latest)](https://github.com/flint-editor/flint/releases/latest)
[![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

![flint, dark theme](docs/screenshots/hero.png)

- [Install](#install)
- [Features](#features)
- [Performance](#performance)
- [Screenshots](#screenshots)
- [Extensions](#extensions)
- [Build from source](#build-from-source)
- [Releases and CI](#releases-and-ci)

## Install

macOS (Apple silicon) or Linux (x86-64):

```sh
curl -fsSL https://github.com/flint-editor/flint/releases/latest/download/install.sh | sh
```

or with `wget`:

```sh
wget -qO- https://github.com/flint-editor/flint/releases/latest/download/install.sh | sh
```

Windows 10 (1809 or later) or Windows 11, in PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -Command "[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; & ([scriptblock]::Create((New-Object Net.WebClient).DownloadString('https://github.com/flint-editor/flint/releases/latest/download/install.ps1')))"
```

On macOS this puts `flint.app` in `/Applications` and a `flint` command in `~/.local/bin`; on Linux the
binary, a desktop entry and icons under `~/.local`. You can also download an archive from
[Releases](https://github.com/flint-editor/flint/releases/latest). Mac builds are ad-hoc signed, so the
first time you open an app from a downloaded `.dmg` or `.zip`, right-click it and choose **Open** (the
installer handles this for you). Windows SmartScreen may warn about an unknown publisher: choose
**More info → Run anyway**.

**Updates are automatic.** flint checks
[the latest release](https://github.com/flint-editor/flint/releases/latest) in the background (shortly
after it starts, then once a day, and on **Settings → Check now**), installs it and asks you to restart.
Every version tag (`vX.Y.Z`) publishes a release, and installs update to the latest one. To turn the checks off, set
`check = false` under `[updates]` in `~/.config/flint/config`.

## Features

- **Editing:** tabs, splits, multiple cursors, find and replace, find in files, fuzzy file finder,
  command palette, go to line, folding, bracket pairs, comment toggling, auto-indent, soft wrap, and an
  optional Vim mode (operators, text objects, counts, `.`, `:` commands).
- **Syntax highlighting for ~125 languages** from plain-text grammar files you can add to.
- **40 themes**, dark and light. A dark and a light theme follow the system's dark mode on macOS,
  Windows and Linux.
- **Built-in terminal:** 24-bit color, mouse, scrollback and full-screen programs; Cmd/Ctrl+click opens
  links and files. Opening another folder moves idle shells there.
- **Git:** changed lines in the gutter, status in tabs and the explorer, diffs, a graph of every branch's
  history, stage / commit / pull / push, and optional commit messages drafted by Claude, Codex or a local
  Ollama model.
- **Agents panel:** talk to any coding agent that speaks the Agent Client Protocol (Claude Code, Codex,
  OpenCode, …): Markdown replies, permission cards, comments from the editor, one diff of everything the
  agent changed, and MCP servers from your config. Sessions of agents you run in the terminal show up too.
- **Language features through extensions:** completion, hover, errors, signature help, go to definition,
  references, symbols, rename, code actions, formatting, inlay hints, code lens and semantic highlighting
  from the language servers you already have.
- **Debugging and testing:** a Debug Adapter Protocol client (Go with Delve, Python with debugpy,
  JavaScript/TypeScript, C/C++/Rust with lldb-dap) and a Testing view with results, diffs and coverage.
- **Remote hosts:** a window whose project, terminals, Git and extensions live on a Linux machine over
  SSH, in a Docker or Podman container, or in WSL.
- **Previews:** images (PNG, JPEG, GIF, BMP, ICO, QOI, PNM, TGA), Markdown with Mermaid diagrams, and
  Jupyter notebooks.
- **Opens from anywhere:** `flint file:42`, Finder and file managers, and `flint://file/PATH:LINE:COL`
  links from a browser or chat.
- **Native input:** every XKB layout, dead keys and Compose, IBus/Fcitx on Wayland and X11, and macOS
  input methods.
- **A readable config file** (`~/.config/flint/config`) and a Settings page, both applied while flint
  runs.
- **No telemetry.** The only network requests are update checks, the extensions index, and what you ask
  for.

The full manual is [docs/guide.md](docs/guide.md).

## Performance

flint is about 550,000 lines of x86-64 assembly (translated to AArch64 at build time on macOS), with no
runtime, toolkit or browser engine underneath. It talks to the window system directly and draws its
own text.

| On an Apple M3 Pro (macOS, 36 GB) | flint |
| --- | --- |
| Start to window on screen (median of 20, clean config) | 300 ms |
| Memory with a project open (RSS) | 87 MB |
| The whole app (`flint.app` binary) | 4.6 MB |
| Runtime dependencies | none: no Electron, no Node, no GC |

Inside the editor, from the performance workloads in [`tests/stress.py`](tests/stress.py) (part of
`tests/run.sh`, so every push runs them):

| Workload | Time |
| --- | --- |
| Quick open over 3,000 files | 48 ms |
| Replace across 20,000 lines | 31 ms |
| Undo / redo that replace | 29 ms / 31 ms |
| Soft-wrap a 100,000-character line | 27 ms |
| Scrollbar click in a 12-million-line file | 308 ms |
| Scrollbar drag through 600,000 lines | 441 ms |
| Open and close the palette and Settings | 38 ms (average of 100) |

Next to other editors (their figures are published by [px0.ai/benchmarks](https://px0.ai/benchmarks/),
measured on Linux, 8-core x86-64, 32 GB; not re-measured here, so compare orders of magnitude):

| Editor | Built on | Memory | Opens in |
| --- | --- | --- | --- |
| **flint** | assembly, one native binary | **87 MB** | **300 ms** |
| Vim | C, terminal | 10–15 MB | ~15 ms |
| Neovim | C + Lua, terminal | 10–20 MB | ~150 ms |
| Sublime Text | C++, native GUI | 100–250 MB | 250–500 ms |
| Zed | Rust, GPU UI | 200–450 MB | 300–600 ms |
| VS Code | Electron (Chromium + Node) | 1.1–1.4 GB | 3–5 s |

Measure it on your own machine with the scripts in [`tools/`](tools/startup-stats.md):

```sh
python3 tools/startup-stats-mac.py --binary /Applications/flint.app --runs 20 --warmups 3
python3 tools/startup-stats-x11.py --runs 20      # Linux, X11 or XWayland
py -3 tools/startup-stats-win.py --runs 20        # Windows
```

## Screenshots

| | |
| --- | --- |
| ![Light theme](docs/screenshots/hero-light.png) Light theme | ![Agents panel](docs/screenshots/agents.png) Agents panel |
| ![Terminal](docs/screenshots/terminal.png) Built-in terminal | ![Git](docs/screenshots/git.png) Git history and changes |
| ![Diff](docs/screenshots/diff.png) Diffs | ![Command palette](docs/screenshots/palette.png) Command palette |
| ![Quick open](docs/screenshots/quickopen.png) Fuzzy file finder | ![Search](docs/screenshots/search.png) Find in files |
| ![Settings](docs/screenshots/settings.png) Settings | ![Tokyo Night](docs/screenshots/theme-tokyo-night.png) Tokyo Night |
| ![Catppuccin Mocha](docs/screenshots/theme-catppuccin-mocha.png) Catppuccin Mocha | ![Gruvbox](docs/screenshots/theme-gruvbox-dark.png) Gruvbox |

[`tools/readme-shots.sh`](tools/readme-shots.sh) takes these headless from a fresh build.

## Extensions

Extensions are native programs (Go, Rust, C or C++) that flint starts and talks to over standard input
and output. Each one declares what it may do (read or change open files, read the project, use the
network, run named programs), flint shows that before installing it, and holds it to that. They live in
the [flint-editor](https://github.com/flint-editor) organization:

| Extension | What it adds |
| --- | --- |
| [flint-editor/lsp](https://github.com/flint-editor/lsp) | Completion, hover, errors, go to definition, references, rename and more from your language servers |
| [flint-editor/debug](https://github.com/flint-editor/debug) | Debuggers: Go (Delve), Python (debugpy), JavaScript/TypeScript, C/C++/Rust (lldb-dap) |
| [flint-editor/tests](https://github.com/flint-editor/tests) | Tests in the Testing view: run, debug, results, diffs and coverage |
| [flint-editor/jupyter](https://github.com/flint-editor/jupyter) | Opens, saves and runs `.ipynb` notebooks in your Python environments' kernels |
| [flint-editor/docker](https://github.com/flint-editor/docker) | Containers, images, volumes, Docker Hub and contexts (Colima too) in the panel bar |
| [flint-editor/flow-icons](https://github.com/flint-editor/flow-icons) | The Flow file icon theme |
| [flint-editor/material-icons](https://github.com/flint-editor/material-icons) | The Material file icon theme |

### Install an extension

1. Click the **extensions button** in the title bar (the puzzle piece).
2. **Browse** lists the extensions in the
   [flint-editor index](https://github.com/flint-editor/extensions). Type to filter, then click
   **Install** on a card.
3. Or choose **Install from GitHub…** and enter `owner/name` (for example `flint-editor/lsp`), the
   repository's URL, or `owner/name@1.2.3` for a specific version. flint downloads the release for your
   system, checks its checksums, shows what the extension may do, and installs it when you click **Add**.
4. To install something you are building, use the page's **Install** menu: **From a folder**,
   **Link a folder** (runs it from your folder; rebuild and **Restart**), or **From an archive** (a
   release `.tar.gz`).

The **Extensions** page turns each extension on or off, shows its settings, log, CPU and memory, offers
updates (flint checks for them with its own update check), and **Remove** deletes it. Installed
extensions live in `~/.config/flint/extensions/OWNER/NAME/` (`%APPDATA%\flint\extensions` on
Windows).

### Write your own

Start from the protocol and SDKs in
[flint-editor/extension-protocol](https://github.com/flint-editor/extension-protocol) (Go, Rust and C),
or run `flint new-extension DIR`, which starts one from
[template-rust](https://github.com/flint-editor/template-rust) or
[template-go](https://github.com/flint-editor/template-go) (also usable as GitHub templates: **Use this
template**). An extension is a folder with an `extension.ini`
manifest and a program for each target (`linux-x86_64`, `macos-arm64`, `windows-x64`). Its GitHub release
must carry `NAME-TARGET.tar.gz` for each target plus `sha256sums.txt`; every extension repository in the
org has a `release.yml` workflow that builds these when you push a `vX.Y.Z` tag. To list an extension
under **Browse**, add it to [flint-editor/extensions](https://github.com/flint-editor/extensions).

## Build from source

macOS needs the Xcode command line tools; Linux needs `binutils` (`as` and `ld`); Windows needs Python 3
and LLVM (`tools/setup-windows-llvm.ps1` fetches it).

```sh
./build.sh                           # build/flint (macOS: build/flint.app)
./build.sh release                   # optimized build
tests/run.sh                         # build the test binaries and run the editor tests
tools/install.sh                     # release build, installed to /Applications (macOS) or ~/.local
python tools/build-windows.py test   # Windows
```

## Releases and CI

| Workflow | When | What |
| --- | --- | --- |
| [`ci.yml`](.github/workflows/ci.yml) | pull requests | per system: build, then the test suites on that build (Linux X11 and Wayland, macOS, Windows); independent suites run in parallel. Only the systems a change reaches are tested ([`tools/ci-changes.py`](tools/ci-changes.py)): one system's own files test that system, shared code all three, docs none |
| [`release.yml`](.github/workflows/release.yml) | a pushed tag `vX.Y.Z` | builds the release archives for the three systems and publishes `vX.Y.Z` with `install.sh`, `install.ps1` and `SHA256SUMS` |
| [`pages.yml`](.github/workflows/pages.yml) | merges that change `site/` or the screenshots | the website at https://flint-editor.github.io/flint/ |

`main` is protected: changes land through pull requests, and a pull request merges only when the
Linux, macOS and Windows jobs of `ci.yml` have passed, so the release does not run the tests again.

To release, tag a commit on `main` and push the tag:

```sh
git tag v0.1.0 && git push origin v0.1.0
```

The tag is the version: the release stamps it into the builds, so `flint --version` and the updater
see it. A tag with a dash (`v0.1.0-rc1`) is published as a prerelease, which installs do not take.

## License

[MIT](LICENSE). The built-in fonts are under the [SIL Open Font License](assets/fonts/LICENSE-Iosevka.md).
