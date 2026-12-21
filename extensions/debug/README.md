# debug

Debuggers for [flint](https://github.com/flint-editor/flint): Go with Delve, Python with debugpy, JavaScript and
TypeScript with js-debug, and C and C++ with lldb-dap. flint speaks the Debug Adapter Protocol to the adapters itself; this extension declares
them (`[debugger.TYPE]` in extension.ini) and prepares launches (feature `debug`, debug-resolve):

- **Go**: without `program`, the active file's package; `mode = test` for a `_test.go` file;
  `testAtCursor = yes` (the "Test at cursor" template) runs only the test the cursor is in
  (`-test.run ^TestXxx$`); outside a Go module it says so instead of launching. Delve listens on a
  port flint picks (`dap --listen=127.0.0.1:${port}`).
- **Python**: the project's `.venv` or `venv` interpreter when `python` is not set (debugpy must be
  installed there: **Debug: Install debugpy**), and the program in a terminal tab by default
  (`console = integratedTerminal`) so it can read input.
- **JavaScript and TypeScript** (`type = node`): Microsoft's js-debug as a DAP server, in
  `~/.local/share/flint-js-debug` (**Debug: Install js-debug**). The extension resolves `node` to
  js-debug's own `pwa-node`, which runs the program in a child session; without `program` the open
  file, the project as the folder, a `.ts` file through the project's `tsx` or `ts-node`, Node's
  internals skipped.
- **C and C++**: lldb-dap (`xcrun lldb-dap` on macOS); build with `-g -O0` first, for example with
  `before = build`.
- **Rust**: lldb-dap too, through cargo: before each launch the extension runs `cargo build` (mode
  `debug`; `bin = NAME` picks one of several binaries) or `cargo test --no-run` (mode `test`) in the
  open file's crate and starts the binary cargo made; **Test at cursor** runs the `#[test]` function the
  cursor is in (`tests::adds --exact`). A build error is shown as cargo's last lines. The extension needs
  to run `cargo` and the linker (`run` in extension.ini) and to write the project's `target/`.

Templates for `.flint/launch.ini` are in `debug/`. **Debug: Install Delve** proposes the
`go install` command in the terminal.

Install it from flint: the extensions button in the title bar, **Install from GitHub…**, then
`flint-editor/debug`. It needs flint 0.18 (protocol 1.1, feature `debug`) and the debuggers
themselves: `dlv`, `debugpy` in the Python you debug with, and `lldb-dap` (Xcode's command line
tools on macOS, LLVM's `lldb-dap` on Linux and Windows).

## The Debug Adapters page

With the flint in flint-personal (feature `dap-adapters`) the extension lists its adapters for the
Debug Adapters page: Delve, debugpy (asked of the project's interpreter), js-debug and lldb-dap,
with the version each says it is and the newer one mason-registry offers (the newest registry
release at least a week old, its SHA-256 checked; `registry.go`, `install.go` and
`servers_versions.go` are copies of the lsp extension's). The page's actions (`0 dap-action ACTION
ID`): **Off/On** (kept in `$FLINT_STATE/adapters-off`; a launch of an adapter that is off is refused
in `debug-resolve`, so not for C, which is not resolved), **Update/Install**: Delve with `go install`
into `$FLINT_STATE/adapters/bin` (extension.ini's `program` tries it before `dlv`), js-debug's release
unpacked into `$FLINT_STATE/adapters/js-debug` (where `args` start it; the copy the old **Debug:
Install js-debug** put in `~/.local/share/flint-js-debug` is taken over once, through `FLINT_HOME`),
debugpy with the project's pip (`--uploaded-prior-to` a week ago when pip has it). lldb-dap is shown
but comes with Xcode's command line tools. When flint agrees `lsp-processes`, each row names the
`[debugger.TYPE]`s the adapter serves. flint starts the adapters itself, so while a session runs one
the page shows it in use with its pid, memory and log (its error output, which flint keeps in
`$FLINT_STATE/logs/adapter-N.log`).

## Settings

None of its own: a launch configuration's attributes (`.flint/launch.ini`) choose the program,
arguments, environment and, for Python, the interpreter (`python = PATH`).

## Needs

Debug (the adapters run as you after flint's one approval per project), documents and project
read (Test at cursor reads the test file; the virtual environment and go.mod are looked up),
terminal (the install commands).

## Build and test

```sh
go test ./...           # the resolver
tests/run.sh [FLINT]     # headless, debugging for real (python3)
tests/check.sh          # the protocol's conformance checker
```

`tests/run.sh` builds the extension, lays it out as flint installs it and debugs for real: a Go
test at the cursor after a prelaunch build task, a Python program reading input in the terminal,
and a C program. Each workflow is skipped when its tool is missing (dlv or `FLINT_TEST_DLV`; a
python with debugpy in `FLINT_TEST_PYTHON`; cc and lldb-dap). A tag `vX.Y.Z` equal to `version` in
`extension.ini` builds Linux, macOS and Windows and publishes what Install from GitHub takes.
