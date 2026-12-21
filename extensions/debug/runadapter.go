// Run without the debugger: `debug run-adapter` is a Debug Adapter of its own for a Go launch that
// flint starts with Run (noDebug). It builds the program with go and starts what it built, with no
// Delve: the program's output is the console's, Stop ends it, and it reports how it exited. flint
// speaks to it as to any adapter (extension.ini's go-run, which resolveGo turns a go launch
// without debugging into), so the Run tab, Rerun and Stop work as for any session.
package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
)

type runMsg struct {
	Seq       int             `json:"seq"`
	Type      string          `json:"type"`
	Command   string          `json:"command,omitempty"`
	Arguments json.RawMessage `json:"arguments,omitempty"`
}

type runLaunch struct {
	Program    string          `json:"program"`
	Mode       string          `json:"mode"`
	Args       []string        `json:"args"`
	Cwd        string          `json:"cwd"`
	DlvCwd     string          `json:"dlvCwd"`
	Env        map[string]any  `json:"env"`
	BuildFlags json.RawMessage `json:"buildFlags"`
}

type runAdapter struct {
	out   *bufio.Writer
	mu    sync.Mutex // the writer and seq
	seq   int
	state sync.Mutex // cmd, binary, stopped
	cmd   *exec.Cmd  // the build, then the program
	bin   string     // what the build made, removed when the program ended
	tmp   string
	l     runLaunch
	built bool
	stop  bool
	done  chan struct{} // closed when the program (or a failed build) is over
}

func (a *runAdapter) send(m map[string]any) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.seq++
	m["seq"] = a.seq
	body, _ := json.Marshal(m)
	fmt.Fprintf(a.out, "Content-Length: %d\r\n\r\n", len(body))
	a.out.Write(body)
	a.out.Flush()
}

func (a *runAdapter) respond(req runMsg, ok bool, message string, body any) {
	m := map[string]any{"type": "response", "request_seq": req.Seq, "command": req.Command, "success": ok}
	if message != "" {
		m["message"] = message
	}
	if body != nil {
		m["body"] = body
	}
	a.send(m)
}

func (a *runAdapter) event(name string, body any) {
	m := map[string]any{"type": "event", "event": name}
	if body != nil {
		m["body"] = body
	}
	a.send(m)
}

func (a *runAdapter) output(category, text string) {
	a.event("output", map[string]any{"category": category, "output": text})
}

// pump sends what the program (or the build) writes as it comes, whole lines where it can
func (a *runAdapter) pump(r io.Reader, category string, wg *sync.WaitGroup) {
	defer wg.Done()
	buf := make([]byte, 32*1024)
	for {
		n, err := r.Read(buf)
		if n > 0 {
			a.output(category, string(buf[:n]))
		}
		if err != nil {
			return
		}
	}
}

// runFlags: buildFlags as launch.ini gives them, a list or one string of words
func runFlags(raw json.RawMessage) []string {
	var list []string
	if json.Unmarshal(raw, &list) == nil {
		return list
	}
	var s string
	if json.Unmarshal(raw, &s) == nil {
		return strings.Fields(s)
	}
	return nil
}

// build makes the program in a folder of its own: go build (go test -c in test mode) from the
// module's folder, as Delve does; exec mode runs the program as it is
func (a *runAdapter) build() error {
	l := a.l
	program := filepath.FromSlash(l.Program)
	if l.Mode == "exec" {
		a.bin = program
		return nil
	}
	tmp, err := os.MkdirTemp("", "flint-run-")
	if err != nil {
		return err
	}
	a.tmp = tmp
	name := "program"
	if runtime.GOOS == "windows" {
		name += ".exe"
	}
	bin := filepath.Join(tmp, name)
	dir := program
	pkg := "."
	if strings.HasSuffix(program, ".go") {
		dir, pkg = filepath.Dir(program), program
	}
	args := []string{"build", "-o", bin}
	if l.Mode == "test" {
		args = []string{"test", "-c", "-o", bin}
	}
	args = append(append(args, runFlags(l.BuildFlags)...), pkg)
	cmd := exec.Command("go", args...)
	cmd.Dir = dir
	procGroup(cmd)
	stdout, _ := cmd.StdoutPipe()
	stderr, _ := cmd.StderrPipe()
	a.state.Lock()
	if a.stop {
		a.state.Unlock()
		return fmt.Errorf("stopped")
	}
	a.cmd = cmd
	a.state.Unlock()
	if err := cmd.Start(); err != nil {
		return fmt.Errorf("go could not start: %v", err)
	}
	var wg sync.WaitGroup
	wg.Add(2)
	go a.pump(stdout, "stderr", &wg)
	go a.pump(stderr, "stderr", &wg)
	wg.Wait()
	if err := cmd.Wait(); err != nil {
		return fmt.Errorf("the build failed")
	}
	a.bin = bin
	return nil
}

// start runs what was built: in cwd (the program's folder without one, as Delve), with env over
// flint's own, its output the console's; when it ends: exited, terminated
func (a *runAdapter) start() {
	l := a.l
	cmd := exec.Command(a.bin, l.Args...)
	cmd.Dir = filepath.FromSlash(l.Cwd)
	if cmd.Dir == "" {
		cmd.Dir = filepath.FromSlash(l.Program)
		if strings.HasSuffix(cmd.Dir, ".go") || l.Mode == "exec" {
			cmd.Dir = filepath.Dir(cmd.Dir)
		}
	}
	cmd.Env = os.Environ()
	for k, v := range l.Env {
		cmd.Env = append(cmd.Env, k+"="+fmt.Sprint(v))
	}
	procGroup(cmd)
	stdout, _ := cmd.StdoutPipe()
	stderr, _ := cmd.StderrPipe()
	a.state.Lock()
	if a.stop {
		a.state.Unlock()
		a.over(0)
		return
	}
	a.cmd = cmd
	a.state.Unlock()
	if err := cmd.Start(); err != nil {
		a.output("stderr", "The program could not start: "+err.Error()+"\n")
		a.over(1)
		return
	}
	a.event("process", map[string]any{"name": l.Program, "systemProcessId": cmd.Process.Pid, "isLocalProcess": true, "startMethod": "launch"})
	go func() {
		var wg sync.WaitGroup
		wg.Add(2)
		go a.pump(stdout, "stdout", &wg)
		go a.pump(stderr, "stderr", &wg)
		wg.Wait()
		code := 0
		if err := cmd.Wait(); err != nil {
			code = 1
			if e, ok := err.(*exec.ExitError); ok {
				code = e.ExitCode()
				if code < 0 { // ended by a signal
					code = 1
				}
			}
		}
		a.over(code)
	}()
}

// over: the program is over (or never ran): what the build made goes, flint hears how it ended
func (a *runAdapter) over(code int) {
	if a.tmp != "" {
		os.RemoveAll(a.tmp)
	}
	a.event("exited", map[string]any{"exitCode": code})
	a.event("terminated", nil)
	close(a.done)
}

// halt ends the build or the program: asked to end (Stop's first step), or killed with what it started
func (a *runAdapter) halt(kill bool) {
	a.state.Lock()
	a.stop = true
	cmd := a.cmd
	a.state.Unlock()
	if cmd != nil && cmd.Process != nil {
		procEnd(cmd, kill)
	}
}

func runAdapterMain() {
	a := &runAdapter{out: bufio.NewWriter(os.Stdout), done: make(chan struct{})}
	in := bufio.NewReader(os.Stdin)
	for {
		length := 0
		for {
			line, err := in.ReadString('\n')
			if err != nil {
				a.halt(true) // flint is gone: so is the program
				return
			}
			line = strings.TrimSpace(line)
			if line == "" {
				break
			}
			if v, ok := strings.CutPrefix(line, "Content-Length:"); ok {
				length, _ = strconv.Atoi(strings.TrimSpace(v))
			}
		}
		body := make([]byte, length)
		if _, err := io.ReadFull(in, body); err != nil {
			a.halt(true)
			return
		}
		var req runMsg
		if json.Unmarshal(body, &req) != nil || req.Type != "request" {
			continue
		}
		switch req.Command {
		case "initialize":
			a.respond(req, true, "", map[string]any{"supportsConfigurationDoneRequest": true, "supportsTerminateRequest": true})
		case "launch":
			json.Unmarshal(req.Arguments, &a.l)
			go func(req runMsg) { // the build, while Stop can still be heard
				if err := a.build(); err != nil {
					a.respond(req, false, err.Error(), nil)
					a.over(1)
					return
				}
				a.state.Lock()
				a.built = true
				a.state.Unlock()
				a.event("initialized", nil)
				a.respond(req, true, "", nil)
			}(req)
		case "configurationDone":
			a.respond(req, true, "", nil)
			a.start()
		case "terminate":
			a.respond(req, true, "", nil)
			a.halt(false)
		case "disconnect":
			a.halt(true)
			a.respond(req, true, "", nil)
			a.state.Lock()
			built := a.built
			a.state.Unlock()
			if built {
				<-a.done
			}
			return
		case "threads":
			a.respond(req, true, "", map[string]any{"threads": []any{}})
		case "setBreakpoints", "setFunctionBreakpoints", "setExceptionBreakpoints":
			a.respond(req, true, "", map[string]any{"breakpoints": []any{}})
		default:
			a.respond(req, true, "", nil)
		}
	}
}
