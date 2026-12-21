package main

// Debug runs: flint asks for a run with the debug profile, and the extension starts one session for
// the selected tests with debug-start, within the run (flint lets a debug-profile run start one), of
// the Debug extension's debuggers (flint-editor/debug; extension.ini's [needs] debuggers): Delve
// (go) for Go, lldb-dap (c) for Rust, debugpy (python) for Python, js-debug (node) for JavaScript
// and TypeScript. Without the Debug extension the tests still run; flint says what to install to
// debug them.
// The program's output goes to the Debug Console; when the session ends its exit status becomes
// the tests' result.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"path/filepath"
	"strings"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

// errNothing: the adapter has nothing of the run's to debug (the next one may)
var errNothing = errors.New("nothing to debug")

// sessionEnded delivers a debug-ended event to the run waiting for it, or keeps it for the run
// that has not heard its session's id yet (on the handler's goroutine)
func (x *ext) sessionEnded(d flintext.DebugEnded) {
	x.mu.Lock()
	defer x.mu.Unlock()
	if ch := x.waiting[d.Session]; ch != nil {
		delete(x.waiting, d.Session)
		ch <- d
		return
	}
	if x.ended == nil {
		x.ended = map[int64]flintext.DebugEnded{}
	}
	x.ended[d.Session] = d
}

// debugSession starts a session for the run and waits for its end, or for the run's Cancel
// (then ok is false and the session is stopped; its debug-ended lands in the channel nobody reads)
func (x *ext) debugSession(r flintext.TestRun, name string, cfg flintext.DebugConfig) (flintext.DebugEnded, bool, error) {
	st := x.runState(r.Run)
	session, err := x.e.DebugStart(context.Background(), name, cfg)
	if err != nil {
		return flintext.DebugEnded{}, false, err
	}
	ch := make(chan flintext.DebugEnded, 1)
	x.mu.Lock()
	if d, done := x.ended[session]; done {
		delete(x.ended, session)
		x.mu.Unlock()
		return d, true, nil
	}
	if x.waiting == nil {
		x.waiting = map[int64]chan flintext.DebugEnded{}
	}
	x.waiting[session] = ch
	x.mu.Unlock()
	select {
	case d := <-ch:
		return d, true, nil
	case <-st.cancel:
		_ = x.e.DebugStop(context.Background(), session) // a session already over answers ok too
		return flintext.DebugEnded{}, false, nil
	}
}

// debugResults: the tests' result from the session's end
func debugResults(ids []string, d flintext.DebugEnded, ok bool) []flintext.TestResult {
	var rs []flintext.TestResult
	for _, id := range ids {
		r := flintext.TestResult{Item: id, Duration: flintext.NoDuration}
		switch {
		case !ok:
			continue // cancelled: the items go back to what they were
		case d.HasCode && d.Code == 0:
			r.State = flintext.TestPassed
		case d.HasCode:
			r.State = flintext.TestFailed
			r.Messages = []flintext.TestMessage{{Text: fmt.Sprintf("The tests exited with code %d (their output is in the Debug Console)", d.Code)}}
		default:
			r.State = flintext.TestErrored
			r.Messages = []flintext.TestMessage{{Text: "The debug session ended without the tests' exit status: the debugger may not have started. The Debug Console says why"}}
		}
		rs = append(rs, r)
	}
	return rs
}

func started(rep *flintext.TestReporter, ids []string) {
	for _, id := range ids {
		rep.Add(flintext.TestResult{Item: id, State: flintext.TestStarted, Duration: flintext.NoDuration})
	}
}

// ---- Go: Delve in test mode on one package

func (g *goAdapter) debug(x *ext, r flintext.TestRun, ids []string, rep *flintext.TestReporter) error {
	jobs := g.jobs(ids)
	var job *goJob
	for i := range jobs {
		if jobs[i].mod != nil {
			job = &jobs[i]
			break
		}
	}
	if job == nil {
		return errNothing
	}
	if len(job.pkgs) != 1 || strings.HasSuffix(job.pkgs[0], "...") {
		return fmt.Errorf("debugging takes one package: choose a package or its tests")
	}
	g.publish(*job, rep)
	dir := filepath.Join(job.mod.dir, filepath.FromSlash(strings.TrimPrefix(job.pkgs[0], "./")))
	var cfg flintext.DebugConfig
	cfg.Set("type", flintext.DebugStr("go"))
	cfg.Set("request", flintext.DebugStr("launch"))
	cfg.Set("mode", flintext.DebugStr("test"))
	cfg.Set("program", flintext.DebugStr(wire(dir)))
	cfg.Set("cwd", flintext.DebugStr(wire(dir)))
	args := []string{"-test.v"}
	switch {
	case job.bench != "":
		args = append(args, "-test.run", "^$", "-test.bench", job.bench)
	case job.pattern != "":
		args = append(args, "-test.run", job.pattern)
	}
	cfg.SetList("args", args)
	if len(jobs) > 1 {
		rep.Add(flintext.TestResult{Duration: flintext.NoDuration,
			Output: []byte("Debugging takes one package at a time: the first selected is debugged\n")})
	}
	if len(ids) == 0 {
		ids = []string{"go:" + filepath.ToSlash(strings.TrimPrefix(job.pkgs[0], "./"))}
	}
	started(rep, ids)
	rep.Flush()
	d, ok, err := x.debugSession(r, debugName(ids), cfg)
	if err != nil {
		return fmt.Errorf("debug: %v", err)
	}
	for _, res := range debugResults(ids, d, ok) {
		rep.Add(res)
	}
	return nil
}

// ---- Rust: the test binary cargo builds, under lldb-dap

func (c *cargoAdapter) debug(x *ext, r flintext.TestRun, ids []string, rep *flintext.TestReporter) error {
	jobs := c.jobs(ids)
	if len(jobs) == 0 {
		return errNothing
	}
	j := jobs[0]
	c.publish(j, rep)
	// the test binary: cargo builds it and says where (its JSON messages)
	args := []string{"test", "--no-run", "--message-format=json", "-p", j.pkg.name}
	args = append(args, cargoTargetArgs(j.target)...)
	args = append(args, x.flags("cargo_flags")...)
	p, err := x.e.TestExec(r.Run, flintext.TestCommand{Program: "cargo", Dir: wire(j.pkg.dir), Args: args})
	if err != nil {
		return fmt.Errorf("cargo test --no-run: %v", err)
	}
	errText := make(chan []byte, 1)
	go func() { b, _ := io.ReadAll(p.Stderr); errText <- b }()
	out, _ := io.ReadAll(p.Stdout)
	stderr := <-errText
	if code := p.ExitCode(); code != 0 {
		return fmt.Errorf("cargo could not build the tests:\n%s", lastLines(string(stderr), 20))
	}
	exe := testExecutable(out, j.target)
	if exe == "" {
		return fmt.Errorf("cargo built no test binary for %s", j.target)
	}
	var cfg flintext.DebugConfig
	cfg.Set("type", flintext.DebugStr("c"))
	cfg.Set("request", flintext.DebugStr("launch"))
	cfg.Set("program", flintext.DebugStr(wire(exe)))
	cfg.Set("cwd", flintext.DebugStr(wire(j.pkg.dir)))
	targs := []string{"--nocapture", "--test-threads=1"}
	if len(j.tests) > 0 {
		targs = append(targs, "--exact", "--include-ignored")
		targs = append(targs, j.tests...)
	}
	cfg.SetList("args", targs)
	if len(jobs) > 1 {
		rep.Add(flintext.TestResult{Duration: flintext.NoDuration,
			Output: []byte("Debugging takes one target at a time: the first selected is debugged\n")})
	}
	if len(ids) == 0 {
		ids = []string{"cargo:" + j.pkg.name + ":" + j.target}
	}
	started(rep, ids)
	rep.Flush()
	d, ok, err := x.debugSession(r, debugName(ids), cfg)
	if err != nil {
		return fmt.Errorf("debug: %v", err)
	}
	for _, res := range debugResults(ids, d, ok) {
		rep.Add(res)
	}
	return nil
}

// cargoTargetArgs selects a target as cargo test does
func cargoTargetArgs(target string) []string {
	switch {
	case target == "lib":
		return []string{"--lib"}
	case target == "bin":
		return []string{"--bins"}
	case strings.HasPrefix(target, "tests/"):
		return []string{"--test", strings.TrimPrefix(target, "tests/")}
	}
	return nil
}

// testExecutable finds the target's test binary in cargo's JSON messages
func testExecutable(out []byte, target string) string {
	for _, line := range strings.Split(string(out), "\n") {
		var m struct {
			Reason     string `json:"reason"`
			Executable string `json:"executable"`
			Profile    struct {
				Test bool `json:"test"`
			} `json:"profile"`
			Target struct {
				Kind []string `json:"kind"`
				Name string   `json:"name"`
			} `json:"target"`
		}
		if json.Unmarshal([]byte(line), &m) != nil || m.Reason != "compiler-artifact" || m.Executable == "" || !m.Profile.Test {
			continue
		}
		kind := strings.Join(m.Target.Kind, " ")
		switch {
		case target == "lib" && (strings.Contains(kind, "lib")):
			return m.Executable
		case target == "bin" && kind == "bin":
			return m.Executable
		case strings.HasPrefix(target, "tests/") && kind == "test" && m.Target.Name == strings.TrimPrefix(target, "tests/"):
			return m.Executable
		}
	}
	return ""
}

func lastLines(s string, n int) string {
	lines := strings.Split(strings.TrimRight(s, "\n"), "\n")
	if len(lines) > n {
		lines = lines[len(lines)-n:]
	}
	return strings.Join(lines, "\n")
}

// debugName: the session's name, after what it debugs
func debugName(ids []string) string {
	id := ids[0]
	for _, sep := range []string{"/", ".", ":"} {
		if i := strings.LastIndex(id, sep); i >= 0 && i < len(id)-1 && sep != "/" {
			id = id[i+1:]
			break
		}
	}
	name := "Debug " + id
	if len(ids) > 1 {
		name += fmt.Sprintf(" and %d more", len(ids)-1)
	}
	if len(name) > 200 {
		name = name[:200]
	}
	return name
}
