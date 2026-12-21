// The Debug extension for flint: it declares Delve, debugpy, js-debug and lldb-dap as debuggers
// (extension.ini) and prepares Go, Python and Node launches before flint starts the adapter (feature
// debug, debug-resolve).
package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

type debug struct {
	project string
	pg      *pages // the Debug Adapters page (adapters.go)
}

func (d *debug) Ready(ext *flintext.Ext, project string) {
	d.project = project
	d.pg = &pages{ext: ext, state: os.Getenv("FLINT_STATE"), python: func() string { return d.python("") }}
	if d.pg.state != "" {
		d.pg.takeOverJSDebug() // before a node launch's adapter looks for it
	}
	d.pg.start()
}

func (d *debug) Run(ext *flintext.Ext, command string, doc flintext.Doc) {
	switch command {
	case "debug.install_delve":
		ext.Term("go install github.com/go-delve/delve/cmd/dlv@latest")
	case "debug.install_debugpy":
		ext.Term(d.python("") + " -m pip install debugpy")
	case "debug.install_js_debug":
		ext.Term(jsDebugInstall)
	}
}

func (d *debug) Event(ext *flintext.Ext, ev flintext.Event) {
	if d.pg != nil {
		d.pg.event(ev)
	}
}

// ResolveDebug fills in a Go, Python, Node or Rust configuration (C needs nothing).
func (d *debug) ResolveDebug(ext *flintext.Ext, req flintext.DebugResolveRequest) (flintext.DebugConfig, error) {
	if d.pg != nil {
		if a := d.pg.offFor(req.Type); a != nil {
			return nil, errors.New(a.title + " is turned off on the Debug Adapters page")
		}
	}
	switch req.Type {
	case "go":
		return d.resolveGo(ext, req)
	case "python":
		return d.resolvePython(req)
	case "node":
		return d.resolveNode(req)
	case "rust":
		return d.resolveRust(ext, req)
	}
	return nil, nil
}

// jsDebugInstall fetches js-debug's DAP server where extension.ini's node and pwa-node start it
// (the Debug Adapters page takes a copy there over into the state folder, where the manifest looks)
const jsDebugInstall = "mkdir -p ~/.local/share/flint-js-debug && curl -fsSL https://github.com/microsoft/vscode-js-debug/releases/download/v1.140.1/js-debug-dap-v1.140.1.tar.gz | tar xz -C ~/.local/share/flint-js-debug"

// resolveNode: js-debug's own type (pwa-node), the open file when there is no program, the project as
// the folder; a TypeScript file runs through the project's tsx (or ts-node) when it has one; the
// sources' maps and skipping Node's internals as VS Code does
func (d *debug) resolveNode(req flintext.DebugResolveRequest) (flintext.DebugConfig, error) {
	c := append(flintext.DebugConfig(nil), req.Config...)
	c.Set("type", flintext.DebugStr("pwa-node"))
	if req.Request == "launch" && c.String("program") == "" && c.String("runtimeExecutable") == "" {
		if req.Path == "" {
			return nil, errors.New("no program: open a JavaScript or TypeScript file or set program in launch.ini")
		}
		c.Set("program", flintext.DebugStr(wire(req.Path)))
	}
	if c.String("cwd") == "" && d.project != "" {
		c.Set("cwd", flintext.DebugStr(d.project))
	}
	program := c.String("program")
	if c.String("runtimeExecutable") == "" && (strings.HasSuffix(program, ".ts") || strings.HasSuffix(program, ".tsx") || strings.HasSuffix(program, ".mts")) {
		for _, runner := range []string{"tsx", "ts-node"} {
			bin := filepath.Join(d.project, "node_modules", ".bin", runner)
			if _, err := os.Stat(bin); err == nil {
				c.Set("runtimeExecutable", flintext.DebugStr(wire(bin)))
				break
			}
		}
	}
	if _, ok := c.Get("skipFiles"); !ok {
		c.SetList("skipFiles", []string{"<node_internals>/**"})
	}
	// Stop, and flint quitting, ask the program to end (SIGTERM) so its own shutdown runs: js-debug's
	// default kills it at once. flint kills what is left a few seconds later
	if req.Request == "launch" && c.String("killBehavior") == "" {
		c.Set("killBehavior", flintext.DebugStr("polite"))
	}
	if _, ok := c.Get("sourceMaps"); !ok {
		c.Set("sourceMaps", flintext.DebugBoolean(true))
	}
	return c, nil
}

// resolveGo: the active file's package when there is no program, test mode for a _test.go file,
// "Test at cursor" (testAtCursor = yes) as -test.run ^TestXxx$, and a clear refusal outside a module.
func (d *debug) resolveGo(ext *flintext.Ext, req flintext.DebugResolveRequest) (flintext.DebugConfig, error) {
	c := append(flintext.DebugConfig(nil), req.Config...)
	program := c.String("program")
	if program == "" {
		switch {
		case req.Path != "":
			program = wire(filepath.Dir(req.Path))
		case d.project != "":
			program = d.project
		default:
			return nil, errors.New("no program: open a Go file or set program in launch.ini")
		}
		c.Set("program", flintext.DebugStr(program))
	}
	dir := program
	if strings.HasSuffix(program, ".go") {
		dir = filepath.Dir(program)
	}
	if req.Request == "launch" {
		mod := d.moduleDir(dir)
		if mod == "" {
			return nil, errors.New("no Go module (go.mod) in " + wire(dir) + " or above it")
		}
		// Delve builds in its own folder (the project's): a module below the project builds from it
		if c.String("dlvCwd") == "" {
			c.Set("dlvCwd", flintext.DebugStr(wire(mod)))
		}
		// a package to build: a folder without Go files (${fileDir} with launch.ini open, say) is
		// refused here with what to do, not by Delve's build error
		if m := c.String("mode"); (m == "" || m == "debug" || m == "test") && !strings.HasSuffix(program, ".go") {
			if files, _ := filepath.Glob(filepath.Join(filepath.FromSlash(dir), "*.go")); len(files) == 0 {
				return nil, errors.New("no Go files in " + wire(dir) + ": open a Go file of the package to debug, or set program in launch.ini")
			}
		}
	}
	if c.String("mode") == "" {
		mode := "debug"
		if strings.HasSuffix(req.Path, "_test.go") {
			mode = "test"
		}
		c.Set("mode", flintext.DebugStr(mode))
	}
	// Run (without the debugger) starts the program itself, with no Delve: the extension's own
	// adapter (go-run, runadapter.go) builds it with go and runs what it built. Delve is for Debug,
	// and for what only it can open (a core, a recording, a remote one)
	if m := c.String("mode"); req.NoDebug && req.Request == "launch" && (m == "debug" || m == "test" || m == "exec") {
		c.Set("type", flintext.DebugStr("go-run"))
	}
	if v, ok := c.Get("testAtCursor"); ok {
		c.Remove("testAtCursor")
		if (v.Kind == flintext.DebugString && (v.S == "yes" || v.S == "true")) || (v.Kind == flintext.DebugBool && v.B) {
			if req.Doc == 0 {
				return nil, errors.New("Test at cursor needs a Go test file open")
			}
			text, _, err := ext.TextContext(req.Context, req.Doc)
			if err != nil {
				return nil, err
			}
			name := testAt(string(text), req.At.Line)
			if name == "" {
				return nil, errors.New("the cursor is not in a test function (func TestXxx)")
			}
			c.Set("mode", flintext.DebugStr("test"))
			c.SetList("args", append(c.List("args"), "-test.run", "^"+name+"$"))
		}
	}
	return c, nil
}

var testFunc = regexp.MustCompile(`^func\s+(Test[A-Za-z0-9_]*)\s*\(`)

// testAt finds the test function the line (1-based) is in: the nearest func TestXxx( at or above it
func testAt(text string, line int) string {
	lines := strings.Split(text, "\n")
	if line > len(lines) {
		line = len(lines)
	}
	for i := line - 1; i >= 0; i-- {
		if m := testFunc.FindStringSubmatch(lines[i]); m != nil {
			return m[1]
		}
		if strings.HasPrefix(lines[i], "func ") {
			return ""
		}
	}
	return ""
}

// resolveRust: cargo builds the open file's crate (the project's without one) and the configuration
// runs what it made, under lldb-dap: mode = debug (the default; test for a file under tests/) runs
// cargo build and starts its binary (bin = NAME when the crate has several), mode = test runs cargo test
// --no-run and starts the test binary of the open file's target; "Test at cursor" (testAtCursor = yes)
// runs only the #[test] function the cursor is in. A program set in launch.ini is started as it is.
func (d *debug) resolveRust(ext *flintext.Ext, req flintext.DebugResolveRequest) (flintext.DebugConfig, error) {
	c := append(flintext.DebugConfig(nil), req.Config...)
	mode := c.String("mode")
	bin := c.String("bin")
	pkg := c.String("package")
	atCursor := false
	if v, ok := c.Get("testAtCursor"); ok {
		atCursor = (v.Kind == flintext.DebugString && (v.S == "yes" || v.S == "true")) || (v.Kind == flintext.DebugBool && v.B)
	}
	for _, k := range []string{"mode", "bin", "package", "testAtCursor"} {
		c.Remove(k)
	}
	if req.Request != "launch" {
		return c, nil
	}
	start := d.project
	if req.Path != "" {
		start = filepath.Dir(req.Path)
	}
	crate := d.upTo(start, "Cargo.toml")
	if crate == "" {
		return nil, errors.New("no Rust crate (Cargo.toml) in " + wire(start) + " or above it")
	}
	if c.String("cwd") == "" {
		c.Set("cwd", flintext.DebugStr(wire(crate)))
	}
	if _, ok := c.Get("sourceLanguages"); !ok {
		c.SetList("sourceLanguages", []string{"rust"})
	}
	if c.String("program") != "" {
		return c, nil
	}
	if mode == "" {
		mode = "debug"
		if strings.Contains(filepath.ToSlash(req.Path), "/tests/") || atCursor {
			mode = "test"
		}
	}
	if atCursor {
		mode = "test"
		if req.Doc == 0 {
			return nil, errors.New("Test at cursor needs a Rust file open")
		}
		text, _, err := ext.TextContext(req.Context, req.Doc)
		if err != nil {
			return nil, err
		}
		name := rustTestAt(string(text), req.At.Line)
		if name == "" {
			return nil, errors.New("the cursor is not in a #[test] function")
		}
		c.SetList("args", append([]string{name, "--exact", "--nocapture"}, c.List("args")...))
	}
	args := []string{"build", "--message-format=json-render-diagnostics"}
	if mode == "test" {
		args = []string{"test", "--no-run", "--message-format=json-render-diagnostics"}
	}
	if pkg != "" {
		args = append(args, "-p", pkg)
	}
	if bin != "" && mode != "test" {
		args = append(args, "--bin", bin)
	}
	arts, err := cargoArtifacts(crate, args)
	if err != nil {
		return nil, err
	}
	program := pickArtifact(arts, mode, bin, req.Path)
	if program == "" {
		if mode == "test" {
			return nil, errors.New("cargo made no test binary for " + wire(crate))
		}
		return nil, errors.New("cargo made no binary for " + wire(crate) + " (a library? use mode = test, or set program)")
	}
	c.Set("program", flintext.DebugStr(wire(program)))
	return c, nil
}

type cargoArtifact struct {
	Reason     string `json:"reason"`
	Executable string `json:"executable"`
	Profile    struct {
		Test bool `json:"test"`
	} `json:"profile"`
	Target struct {
		Name    string   `json:"name"`
		Kind    []string `json:"kind"`
		SrcPath string   `json:"src_path"`
	} `json:"target"`
}

// cargoArtifacts runs cargo in the crate and returns what it made; a failed build is refused with
// cargo's last lines
func cargoArtifacts(crate string, args []string) ([]cargoArtifact, error) {
	cmd := exec.Command("cargo", args...)
	cmd.Dir = crate
	var out, errb bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &errb
	if err := cmd.Run(); err != nil {
		msg := strings.TrimSpace(errb.String())
		if lines := strings.Split(msg, "\n"); len(lines) > 12 {
			msg = strings.Join(lines[len(lines)-12:], "\n")
		}
		if msg == "" {
			msg = err.Error()
		}
		return nil, errors.New("cargo " + args[0] + " failed: " + msg)
	}
	var arts []cargoArtifact
	sc := bufio.NewScanner(&out)
	sc.Buffer(make([]byte, 1<<20), 1<<24)
	for sc.Scan() {
		var a cargoArtifact
		if json.Unmarshal(sc.Bytes(), &a) == nil && a.Reason == "compiler-artifact" && a.Executable != "" {
			arts = append(arts, a)
		}
	}
	return arts, nil
}

// pickArtifact: for debug the binary (bin's, else the only or first one); for test the test binary of
// the open file's target (tests/NAME.rs's, else the crate's library or binary unit tests)
func pickArtifact(arts []cargoArtifact, mode, bin, path string) string {
	has := func(a cargoArtifact, kind string) bool {
		for _, k := range a.Target.Kind {
			if k == kind {
				return true
			}
		}
		return false
	}
	if mode != "test" {
		for _, a := range arts {
			if has(a, "bin") && !a.Profile.Test && (bin == "" || a.Target.Name == bin) {
				return a.Executable
			}
		}
		return ""
	}
	var tests []cargoArtifact
	for _, a := range arts {
		if a.Profile.Test {
			tests = append(tests, a)
		}
	}
	if path != "" {
		for _, a := range tests {
			if filepath.Clean(a.Target.SrcPath) == filepath.Clean(path) {
				return a.Executable
			}
		}
	}
	for _, kind := range []string{"lib", "bin"} {
		for _, a := range tests {
			if has(a, kind) {
				return a.Executable
			}
		}
	}
	if len(tests) > 0 {
		return tests[0].Executable
	}
	return ""
}

var rustFn = regexp.MustCompile(`^\s*(?:pub(?:\([^)]*\))?\s+)?(?:async\s+)?fn\s+([A-Za-z_][A-Za-z0-9_]*)`)
var rustMod = regexp.MustCompile(`^\s*(?:pub(?:\([^)]*\))?\s+)?mod\s+([A-Za-z_][A-Za-z0-9_]*)\s*\{`)
var rustTestAttr = regexp.MustCompile(`^\s*#\[(?:[A-Za-z0-9_]+::)*test\b`)

// rustTestAt finds the #[test] function the line (1-based) is in, as the test harness names it: its
// enclosing inline modules and its name ("tests::adds")
func rustTestAt(text string, line int) string {
	lines := strings.Split(text, "\n")
	if line > len(lines) {
		line = len(lines)
	}
	fnLine := -1
	for i := line - 1; i >= 0; i-- {
		if m := rustFn.FindStringSubmatch(lines[i]); m != nil {
			for j := i - 1; j >= 0; j-- {
				t := strings.TrimSpace(lines[j])
				if rustTestAttr.MatchString(lines[j]) {
					fnLine = i
					break
				}
				if !strings.HasPrefix(t, "#[") && !strings.HasPrefix(t, "//") && t != "" {
					break
				}
			}
			break
		}
	}
	if fnLine < 0 {
		return ""
	}
	name := rustFn.FindStringSubmatch(lines[fnLine])[1]
	// the inline modules around it: those opened above it whose braces are still open there
	type mod struct {
		name  string
		depth int
	}
	var stack []mod
	depth := 0
	for i := 0; i < fnLine; i++ {
		if m := rustMod.FindStringSubmatch(lines[i]); m != nil {
			stack = append(stack, mod{m[1], depth})
		}
		code := lines[i]
		if k := strings.Index(code, "//"); k >= 0 {
			code = code[:k]
		}
		depth += strings.Count(code, "{") - strings.Count(code, "}")
		for len(stack) > 0 && depth <= stack[len(stack)-1].depth {
			stack = stack[:len(stack)-1]
		}
	}
	parts := make([]string, 0, len(stack)+1)
	for _, m := range stack {
		parts = append(parts, m.name)
	}
	return strings.Join(append(parts, name), "::")
}

// upTo: the folder of FILE in dir or a folder above it ("" without one), up to the project's root
func (d *debug) upTo(dir, file string) string {
	dir = filepath.Clean(dir)
	project := ""
	if d.project != "" {
		project = filepath.Clean(d.project)
	}
	for {
		if _, err := os.Stat(filepath.Join(dir, file)); err == nil {
			return dir
		}
		up := filepath.Dir(dir)
		if up == dir || (project != "" && !strings.HasPrefix(up, project)) {
			return ""
		}
		dir = up
	}
}

// moduleDir: the folder of the go.mod in dir or a folder above it ("" without one), up to the
// project's root (both cleaned: flint's C:/w/app is C:\w\app like the folders filepath.Dir gives
// on Windows)
func (d *debug) moduleDir(dir string) string {
	dir = filepath.Clean(dir)
	project := ""
	if d.project != "" {
		project = filepath.Clean(d.project)
	}
	for {
		if _, err := os.Stat(filepath.Join(dir, "go.mod")); err == nil {
			return dir
		}
		up := filepath.Dir(dir)
		if up == dir || (project != "" && !strings.HasPrefix(up, project)) {
			return ""
		}
		dir = up
	}
}

// resolvePython: the project's virtual environment when python is not set, and the program in the
// terminal (it reads input there) when console is not set
func (d *debug) resolvePython(req flintext.DebugResolveRequest) (flintext.DebugConfig, error) {
	c := append(flintext.DebugConfig(nil), req.Config...)
	changed := false
	if c.String("python") == "" {
		if p := d.python(""); p != "python3" {
			c.Set("python", flintext.DebugStr(p))
			changed = true
		}
	}
	if _, ok := c.Get("console"); !ok {
		c.Set("console", flintext.DebugStr("integratedTerminal"))
		changed = true
	}
	if !changed {
		return nil, nil
	}
	return c, nil
}

// python: the project's .venv or venv interpreter, else python3
func (d *debug) python(fallback string) string {
	if d.project != "" {
		rel := filepath.Join("bin", "python")
		if runtime.GOOS == "windows" {
			rel = filepath.Join("Scripts", "python.exe")
		}
		for _, env := range []string{".venv", "venv"} {
			p := filepath.Join(d.project, env, rel)
			if _, err := os.Stat(p); err == nil {
				return wire(p)
			}
		}
	}
	if fallback != "" {
		return fallback
	}
	return "python3"
}

// wire is a path as flint writes and expects it: forward slashes on Windows too (C:/w/app). The
// paths the extension puts in a configuration go through it; the paths flint sends are used as given.
func wire(p string) string {
	return filepath.ToSlash(p)
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "run-adapter" { // Run without the debugger (runadapter.go)
		runAdapterMain()
		return
	}
	features := []string{flintext.FeatureDebug, featureDapAdapters, featureLspProcesses, flintext.FeatureProgress}
	if err := flintext.RunWith(features, &debug{}); err != nil {
		os.Exit(1)
	}
}
