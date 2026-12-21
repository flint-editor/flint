package main

import (
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

func TestTestAt(t *testing.T) {
	src := "package x\n\nimport \"testing\"\n\nfunc TestAdd(t *testing.T) {\n\tif 1 != 1 {\n\t}\n}\n\nfunc helper() {\n}\n"
	for _, c := range []struct {
		line int
		want string
	}{{5, "TestAdd"}, {6, "TestAdd"}, {8, "TestAdd"}, {10, ""}, {11, ""}, {2, ""}} {
		if got := testAt(src, c.line); got != c.want {
			t.Errorf("line %d: %q, want %q", c.line, got, c.want)
		}
	}
}

func TestResolveGo(t *testing.T) {
	dir := t.TempDir()
	os.WriteFile(filepath.Join(dir, "go.mod"), []byte("module x\n"), 0o644)
	os.MkdirAll(filepath.Join(dir, "cmd", "app"), 0o755)
	os.WriteFile(filepath.Join(dir, "a_test.go"), []byte("package x\n"), 0o644)
	os.WriteFile(filepath.Join(dir, "cmd", "app", "main.go"), []byte("package main\n"), 0o644)
	os.MkdirAll(filepath.Join(dir, ".flint"), 0o755)
	d := &debug{project: filepath.ToSlash(dir)} // the paths as flint writes them (C:/... on Windows)
	var c flintext.DebugConfig
	c.Set("type", flintext.DebugStr("go"))
	out, err := d.resolveGo(nil, flintext.DebugResolveRequest{Type: "go", Request: "launch", Config: c,
		Path: filepath.ToSlash(filepath.Join(dir, "a_test.go"))})
	if err != nil || out.String("program") != filepath.ToSlash(dir) || out.String("mode") != "test" {
		t.Fatalf("%v %v", out, err)
	}
	// a package below the module's folder: go.mod is found above it
	out, err = d.resolveGo(nil, flintext.DebugResolveRequest{Type: "go", Request: "launch", Config: c,
		Path: filepath.ToSlash(filepath.Join(dir, "cmd", "app", "main.go"))})
	if err != nil || out.String("program") != filepath.ToSlash(filepath.Join(dir, "cmd", "app")) || out.String("mode") != "debug" {
		t.Fatalf("%v %v", out, err)
	}
	// ${fileDir} with launch.ini open: a folder without Go files is refused with what to do
	_, err = d.resolveGo(nil, flintext.DebugResolveRequest{Type: "go", Request: "launch", Config: c,
		Path: filepath.ToSlash(filepath.Join(dir, ".flint", "launch.ini"))})
	if err == nil || !strings.Contains(err.Error(), "no Go files in") {
		t.Fatalf("a folder without Go files: %v", err)
	}
	c.Set("program", flintext.DebugStr(t.TempDir()))
	if _, err := (&debug{}).resolveGo(nil, flintext.DebugResolveRequest{Type: "go", Request: "launch", Config: c}); err == nil {
		t.Fatal("outside a module")
	}
}

func TestResolvePython(t *testing.T) {
	dir := t.TempDir()
	py := filepath.Join(dir, ".venv", "bin", "python")
	if runtime.GOOS == "windows" {
		py = filepath.Join(dir, ".venv", "Scripts", "python.exe")
	}
	os.MkdirAll(filepath.Dir(py), 0o755)
	os.WriteFile(py, nil, 0o755)
	d := &debug{project: filepath.ToSlash(dir)}
	var c flintext.DebugConfig
	c.Set("type", flintext.DebugStr("python"))
	out, _ := d.resolvePython(flintext.DebugResolveRequest{Config: c})
	if out.String("python") != filepath.ToSlash(py) || out.String("console") != "integratedTerminal" {
		t.Fatalf("%v", out)
	}
	c.Set("console", flintext.DebugStr("internalConsole"))
	c.Set("python", flintext.DebugStr("/x/python"))
	if out, _ := d.resolvePython(flintext.DebugResolveRequest{Config: c}); out != nil {
		t.Fatalf("unchanged: %v", out)
	}
}

func TestRustTestAt(t *testing.T) {
	src := `pub fn add(a: i32, b: i32) -> i32 {
    a + b
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds() {
        assert_eq!(add(1, 2), 3);
    }

    mod inner {
        #[tokio::test]
        async fn deep() {
            let x = 1;
        }
    }

    fn helper() {}
}
`
	cases := map[int]string{1: "", 2: "", 11: "tests::adds", 12: "tests::adds", 18: "tests::inner::deep", 22: ""}
	for line, want := range cases {
		if got := rustTestAt(src, line); got != want {
			t.Errorf("line %d: %q, want %q", line, got, want)
		}
	}
}

func TestPickArtifact(t *testing.T) {
	mk := func(name, kind, src, exe string, test bool) cargoArtifact {
		var a cargoArtifact
		a.Reason, a.Executable, a.Profile.Test = "compiler-artifact", exe, test
		a.Target.Name, a.Target.Kind, a.Target.SrcPath = name, []string{kind}, src
		return a
	}
	arts := []cargoArtifact{
		mk("app", "bin", "/c/src/main.rs", "/c/target/debug/app", false),
		mk("tool", "bin", "/c/src/bin/tool.rs", "/c/target/debug/tool", false),
		mk("app", "lib", "/c/src/lib.rs", "/c/target/debug/deps/app-1", true),
		mk("it", "test", "/c/tests/it.rs", "/c/target/debug/deps/it-2", true),
	}
	for _, c := range []struct{ mode, bin, path, want string }{
		{"debug", "", "/c/src/main.rs", "/c/target/debug/app"},
		{"debug", "tool", "", "/c/target/debug/tool"},
		{"test", "", "/c/src/lib.rs", "/c/target/debug/deps/app-1"},
		{"test", "", "/c/tests/it.rs", "/c/target/debug/deps/it-2"},
		{"test", "", "/c/src/other.rs", "/c/target/debug/deps/app-1"},
	} {
		if got := pickArtifact(arts, c.mode, c.bin, c.path); got != c.want {
			t.Errorf("%+v: %q", c, got)
		}
	}
}
