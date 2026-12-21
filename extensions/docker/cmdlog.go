package main

// The command log: every docker and colima command the extension runs, in the extension's own
// process or in a terminal tab, goes to $FLINT_STATE/commands.log and to the Docker Log panel view.

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

type cmdLog struct {
	mu   sync.Mutex
	path string
	ext  *flintext.Ext
	view flintext.View // the log view's instance, 0 before it opens
	held []flintext.LogLine
	d    *dockerExt
}

func newCmdLog(ext *flintext.Ext, d *dockerExt) *cmdLog {
	l := &cmdLog{ext: ext, d: d}
	if s := os.Getenv("FLINT_STATE"); s != "" {
		l.path = filepath.Join(s, "commands.log")
	}
	return l
}

func (l *cmdLog) setView(v flintext.View) {
	l.mu.Lock()
	l.view = v
	held := l.held
	l.held = nil
	l.mu.Unlock()
	// what was written before it opened, from the file (the last 500 lines)
	if b, err := os.ReadFile(l.path); err == nil {
		lines := strings.Split(strings.TrimRight(string(b), "\n"), "\n")
		if len(lines) > 500 {
			lines = lines[len(lines)-500:]
		}
		var out []flintext.LogLine
		for _, s := range lines {
			if s != "" {
				out = append(out, flintext.LogLine{Level: severityOf(s), Text: s})
			}
		}
		l.ext.PatchView(v, flintext.NewPatch().Clear().Log(out...))
		return
	}
	if len(held) > 0 {
		l.ext.PatchView(v, flintext.NewPatch().Log(held...))
	}
}

func severityOf(line string) string {
	switch {
	case strings.Contains(line, " FAIL "):
		return flintext.LogError
	case strings.Contains(line, " TERM "):
		return flintext.LogInfo
	}
	return flintext.LogInfo
}

// write appends one line: "2026-12-17 19:40:02  OK      120ms  [desktop-linux]  docker ps -a" (status
// OK, FAIL, or TERM for a command started in a terminal tab; the Docker context in brackets), then
// the error's first line indented.
func (l *cmdLog) write(argv []string, status string, took time.Duration, errText string) {
	ctx := "-"
	if l.d != nil {
		l.d.mu.Lock()
		if l.d.current != "" {
			ctx = l.d.current
		}
		l.d.page.dirty = true // the Command Log page shows it
		l.d.mu.Unlock()
		defer l.d.redraw()
	}
	line := fmt.Sprintf("%s  %-4s %7s  [%s]  %s", time.Now().Format("2006-01-02 15:04:05"), status,
		durText(took), ctx, shellJoin(argv))
	lines := []flintext.LogLine{{Level: severityOf(" " + status + " "), Text: line}}
	if errText != "" {
		first, _, _ := strings.Cut(strings.TrimSpace(errText), "\n")
		lines = append(lines, flintext.LogLine{Level: flintext.LogError, Text: "        " + first})
	}
	l.mu.Lock()
	if l.path != "" {
		if f, err := os.OpenFile(l.path, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644); err == nil {
			for _, x := range lines {
				f.WriteString(x.Text + "\n")
			}
			f.Close()
		}
	}
	v := l.view
	if v == 0 {
		l.held = append(l.held, lines...)
	}
	l.mu.Unlock()
	if v != 0 {
		l.ext.PatchView(v, flintext.NewPatch().Log(lines...))
	}
}

func durText(d time.Duration) string {
	if d <= 0 {
		return "-"
	}
	if d < time.Second {
		return fmt.Sprintf("%dms", d.Milliseconds())
	}
	return fmt.Sprintf("%.1fs", d.Seconds())
}

func shellJoin(argv []string) string {
	var b strings.Builder
	for i, a := range argv {
		if i > 0 {
			b.WriteByte(' ')
		}
		if a != "" && !strings.ContainsAny(a, " \t\"'$\\|&;<>()*?{}[]`!#~") {
			b.WriteString(a)
			continue
		}
		b.WriteByte('\'')
		b.WriteString(strings.ReplaceAll(a, "'", `'\''`))
		b.WriteByte('\'')
	}
	return b.String()
}

// run runs a program in the extension's process (sandboxed) and logs it; quiet ones (the refresh
// polls) are logged only when they fail, so the log is the commands that did something.
func (d *dockerExt) run(quiet bool, argv ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...)
	cmd.Env = d.env()
	var out, errb bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &errb
	start := time.Now()
	err := cmd.Run()
	took := time.Since(start)
	if err != nil {
		status := "FAIL"
		msg := strings.TrimSpace(errb.String())
		if msg == "" {
			msg = err.Error()
		}
		d.log.write(argv, status, took, msg)
		return out.Bytes(), fmt.Errorf("%s", msg)
	}
	if !quiet {
		d.log.write(argv, "OK", took, "")
	}
	return out.Bytes(), nil
}

// runBoth: as run, the program's standard output and error together (docker logs writes to both)
func (d *dockerExt) runBoth(quiet bool, argv ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, argv[0], argv[1:]...)
	cmd.Env = d.env()
	var out bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &out
	start := time.Now()
	err := cmd.Run()
	took := time.Since(start)
	if err != nil {
		d.log.write(argv, "FAIL", took, err.Error())
		return out.Bytes(), err
	}
	if !quiet {
		d.log.write(argv, "OK", took, "")
	}
	return out.Bytes(), nil
}

// env: the user's home for docker's config and Colima's profiles (the extension's HOME is its state
// folder), on the user's PATH
func (d *dockerExt) env() []string {
	env := os.Environ()
	home := os.Getenv("FLINT_HOME")
	if home == "" {
		return env
	}
	out := env[:0:0]
	for _, e := range env {
		if strings.HasPrefix(e, "HOME=") || strings.HasPrefix(e, "DOCKER_CONFIG=") {
			continue
		}
		out = append(out, e)
	}
	return append(out, "HOME="+home, "DOCKER_CONFIG="+filepath.Join(home, ".docker"))
}

// inTerminal runs a program in a terminal tab, as the user (exec, logs, pull, Colima), and logs it
func (d *dockerExt) inTerminal(label string, focus bool, argv ...string) {
	reveal := flintext.Reveal("show")
	if focus {
		reveal = "focus"
	}
	_, err := d.ext.OpenTerminal(flintext.TerminalSpec{Label: label, Detail: shellJoin(argv),
		Program: flintext.Program{Argv: argv}, Reveal: reveal})
	if err != nil {
		d.log.write(argv, "FAIL", 0, err.Error())
		return
	}
	d.log.write(argv, "TERM", 0, "")
}
