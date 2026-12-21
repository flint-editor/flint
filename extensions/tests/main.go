// tests: Go and Rust tests in flint's Testing view (protocol 1.1, feature tests). The project's Go
// modules (go.mod) and Cargo packages (Cargo.toml) are the roots; their packages and test targets
// are listed when expanded, found by reading the sources (go/parser, a scan for #[test]); a run asks
// flint to start `go test -json` or `cargo test` as the user (test-exec) and turns their output into
// results, failure messages with expected and actual values, and coverage.
// Protocol: https://github.com/flint-editor/extension-protocol/blob/main/v1/v1.md
package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

// adapter is one kind of project: its roots, their children, and runs of its items.
type adapter interface {
	// roots are the adapter's top items in the project (all lazy)
	roots(project string) []flintext.TestItem
	// owns tells whether an id is the adapter's
	owns(id string) bool
	// resolve lists an item's children
	resolve(id string) ([]flintext.TestItem, error)
	// run runs the items (none: all of the adapter's) and reports them; it returns when done
	run(x *ext, r flintext.TestRun, ids []string, rep *flintext.TestReporter) error
	// debug debugs the items in one session of the extension's debugger; it returns when the
	// session ended (or the run was cancelled)
	debug(x *ext, r flintext.TestRun, ids []string, rep *flintext.TestReporter) error
	// refresh: a file was saved: the ids of resolved items whose children may have changed
	refresh(path string) []string
}

type ext struct {
	e        *flintext.Ext
	project  string
	settings flintext.Settings
	adapters []adapter
	mu       sync.Mutex
	runs     map[int64]*runState
	paths    map[flintext.Doc]string // open documents' files
	// debug sessions: runs waiting for their session's end, and ends no run waits for yet
	waiting map[int64]chan flintext.DebugEnded
	ended   map[int64]flintext.DebugEnded
}

type runState struct {
	mu        sync.Mutex
	cancelled bool
	cancel    chan struct{} // closed by the user's Cancel
}

func main() {
	x := &ext{runs: map[int64]*runState{}}
	x.adapters = []adapter{newGoAdapter(), newCargoAdapter(), newPyAdapter(), newJSAdapter()}
	if err := flintext.RunWith([]string{flintext.FeatureTests, flintext.FeatureDebug}, x); err != nil && err.Error() != "EOF" {
		fmt.Fprintln(os.Stderr, "tests:", err)
	}
}

func (x *ext) Ready(e *flintext.Ext, project string) {
	x.e = e
	x.project = project
}

func (x *ext) Run(e *flintext.Ext, command string, doc flintext.Doc) {}

func (x *ext) Event(e *flintext.Ext, ev flintext.Event) {
	if x.settings.Update(ev) {
		return
	}
	if d, ok := flintext.ParseDebugEnded(ev); ok {
		x.sessionEnded(d)
		return
	}
	if ev.Name == "saved" {
		// a saved test file: the items it may change are listed again
		d, ok := flintext.ParseDoc(ev)
		if !ok {
			return
		}
		path := x.docPath(d)
		if path == "" {
			return
		}
		for _, a := range x.adapters {
			for _, id := range a.refresh(path) {
				if items, err := a.resolve(id); err == nil {
					e.SetTestItems(id, items, true)
				}
			}
		}
	}
	if ev.Name == "opened" {
		if o, ok := flintext.ParseOpened(ev); ok {
			x.mu.Lock()
			if x.paths == nil {
				x.paths = map[flintext.Doc]string{}
			}
			x.paths[o.Doc] = o.Path
			x.mu.Unlock()
		}
	}
}

func (x *ext) docPath(d flintext.Doc) string {
	x.mu.Lock()
	defer x.mu.Unlock()
	return x.paths[d]
}

// ResolveTests: the roots, or an item's children
func (x *ext) ResolveTests(e *flintext.Ext, parent string) ([]flintext.TestItem, error) {
	if parent == "" {
		var items []flintext.TestItem
		if x.project == "" {
			return nil, nil
		}
		for _, a := range x.adapters {
			items = append(items, a.roots(x.project)...)
		}
		return items, nil
	}
	for _, a := range x.adapters {
		if a.owns(parent) {
			return a.resolve(parent)
		}
	}
	return nil, &flintext.Error{Code: "refused", Text: "unknown item"}
}

// RunTests starts the run on a goroutine: each adapter runs its share of the items in turn
func (x *ext) RunTests(e *flintext.Ext, r flintext.TestRun) error {
	if r.Profile == "debug" && !e.Has(flintext.FeatureDebug) {
		return &flintext.Error{Code: "refused", Text: "debugging tests needs a flint with the debugger"}
	}
	st := &runState{cancel: make(chan struct{})}
	x.mu.Lock()
	x.runs[r.Run] = st
	x.mu.Unlock()
	go func() {
		rep := flintext.NewTestReporter(e, r.Run)
		for _, a := range x.adapters {
			var ids []string
			for _, id := range r.Items {
				if a.owns(id) {
					ids = append(ids, id)
				}
			}
			if len(r.Items) > 0 && len(ids) == 0 {
				continue
			}
			if st.isCancelled() {
				break
			}
			run := a.run
			if r.Profile == "debug" {
				run = a.debug
			}
			err := run(x, r, ids, rep)
			if errors.Is(err, errNothing) {
				continue
			}
			if err != nil {
				rep.Add(flintext.TestResult{State: flintext.TestErrored, Duration: flintext.NoDuration,
					Messages: []flintext.TestMessage{{Text: err.Error()}}})
			}
			if r.Profile == "debug" {
				break // one session a run: the first adapter with items
			}
		}
		rep.Close()
		e.EndTestRun(r.Run)
		x.mu.Lock()
		delete(x.runs, r.Run)
		x.mu.Unlock()
	}()
	return nil
}

// CancelTests: flint stops the run's processes itself; the adapters see the run cancelled and stop
func (x *ext) CancelTests(e *flintext.Ext, run int64) {
	x.mu.Lock()
	st := x.runs[run]
	x.mu.Unlock()
	if st != nil {
		st.mu.Lock()
		if !st.cancelled {
			st.cancelled = true
			close(st.cancel)
		}
		st.mu.Unlock()
	}
}

func (s *runState) isCancelled() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.cancelled
}

func (x *ext) runState(run int64) *runState {
	x.mu.Lock()
	defer x.mu.Unlock()
	if s := x.runs[run]; s != nil {
		return s
	}
	return &runState{cancel: make(chan struct{})}
}

// flags is a setting's words
func (x *ext) flags(key string) []string {
	return strings.Fields(x.settings.String(key, ""))
}

// wire is a path as flint writes and expects it: forward slashes on Windows too (C:/w/a/a_test.go).
// Every path the extension sends goes through it (items, messages, coverage, commands, debug
// configurations); the paths flint sends are used as given, and the paths kept inside are the
// system's (filepath's).
func wire(p string) string {
	return filepath.ToSlash(p)
}

// walk lists the folders under root holding a file named name, not going into skipped folders,
// in sorted order, at most limit
func walk(root, name string, limit int) []string {
	var out []string
	filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if d.IsDir() {
			b := d.Name()
			if p != root && (strings.HasPrefix(b, ".") || b == "vendor" || b == "node_modules" || b == "target" || b == "testdata") {
				return filepath.SkipDir
			}
			return nil
		}
		if d.Name() == name && len(out) < limit {
			out = append(out, filepath.Dir(p))
		}
		return nil
	})
	sort.Strings(out)
	return out
}
