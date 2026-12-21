package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

func TestOffRefusesItsTypes(t *testing.T) {
	p := &pages{state: t.TempDir()}
	if p.offFor("go") != nil {
		t.Fatal("on by default")
	}
	if err := p.setOff("lldb-dap", true); err != nil {
		t.Fatal(err)
	}
	if a := p.offFor("rust"); a == nil || a.id != "lldb-dap" {
		t.Fatalf("%v", a)
	}
	if p.offFor("c") == nil || p.offFor("go") != nil {
		t.Fatal("only lldb-dap's types")
	}
	p.setOff("lldb-dap", false)
	if p.offFor("c") != nil {
		t.Fatal("on again")
	}
	d := &debug{pg: &pages{state: p.state}}
	d.pg.setOff("delve", true)
	if _, err := d.ResolveDebug(nil, rdReq("go")); err == nil || !strings.Contains(err.Error(), "Delve is turned off") {
		t.Fatalf("%v", err)
	}
}

func TestEncodeAdapterRows(t *testing.T) {
	got := string(encodeAdapterRows([]adapterRow{{state: "idle", id: "delve", langs: "Go", name: "dlv", version: "1.2.0"}}, false))
	if got != "1\nidle 5 2 3 5 0 0 0 0\ndelveGodlv1.2.0" {
		t.Fatalf("%q", got)
	}
}

func TestEncodeAdapterRowsWithTypes(t *testing.T) {
	got := string(encodeAdapterRows([]adapterRow{{state: "idle", id: "js-debug", name: "js-debug", types: "node pwa-node"}}, true))
	if got != "1\nidle 8 0 8 0 0 0 0 0 0 0 13\njs-debugjs-debugnode pwa-node" {
		t.Fatalf("%q", got)
	}
}

func targz(t *testing.T, files map[string]string) []byte {
	var b bytes.Buffer
	gz := gzip.NewWriter(&b)
	tw := tar.NewWriter(gz)
	for name, body := range files {
		tw.WriteHeader(&tar.Header{Name: name, Mode: 0644, Size: int64(len(body)), Typeflag: tar.TypeReg})
		tw.Write([]byte(body))
	}
	tw.Close()
	gz.Close()
	return b.Bytes()
}

func TestJSDebugInstallChecksTheDigestAndReplacesTheOld(t *testing.T) {
	archive := targz(t, map[string]string{"js-debug/src/dapDebugServer.js": "//"}) // the release has no package.json
	sum := sha256.Sum256(archive)
	digest := "sha256:" + hex.EncodeToString(sum[:])
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/repos/microsoft/vscode-js-debug/releases/tags/v1.151.0":
			json.NewEncoder(w).Encode(map[string]any{"assets": []map[string]any{{"name": "js-debug-dap-v1.151.0.tar.gz", "digest": digest}}})
		case "/microsoft/vscode-js-debug/releases/download/v1.151.0/js-debug-dap-v1.151.0.tar.gz":
			w.Write(archive)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()
	oldAPI, oldDL := githubAPI, githubDownload
	githubAPI, githubDownload = srv.URL, srv.URL
	defer func() { githubAPI, githubDownload = oldAPI, oldDL }()
	p := &pages{state: t.TempDir(), python: func() string { return "python3" }}
	os.MkdirAll(filepath.Join(p.jsDebugDir(), "js-debug"), 0755)
	os.WriteFile(filepath.Join(p.jsDebugDir(), "old-file"), []byte("x"), 0644)
	var pkg masonPackage
	json.Unmarshal([]byte(`{"name":"js-debug-adapter","source":{"id":"pkg:github/microsoft/vscode-js-debug@v1.151.0","asset":{"file":"js-debug-dap-{{version}}.tar.gz"}}}`), &pkg)
	pu, _ := parsePurl(pkg.Source.ID)
	if err := p.installJSDebug(&pkg, pu); err != nil {
		t.Fatal(err)
	}
	if exists(filepath.Join(p.jsDebugDir(), "old-file")) || !exists(filepath.Join(p.jsDebugDir(), "js-debug", "src", "dapDebugServer.js")) {
		t.Fatal("not replaced")
	}
	rows := p.rows()
	for _, r := range rows {
		if r.id == "js-debug" && r.version != "v1.151.0" {
			t.Fatalf("%+v", r)
		}
	}
	digest = "sha256:" + strings.Repeat("0", 64)
	if err := p.installJSDebug(&pkg, pu); err == nil || !strings.Contains(err.Error(), "SHA-256") {
		t.Fatalf("%v", err)
	}
}

func TestJSDebugIsTakenOverOnce(t *testing.T) {
	home := t.TempDir()
	t.Setenv("FLINT_HOME", home)
	old := filepath.Join(home, ".local", "share", "flint-js-debug", "js-debug", "src")
	os.MkdirAll(old, 0755)
	os.WriteFile(filepath.Join(old, "dapDebugServer.js"), []byte("//"), 0644)
	p := &pages{state: t.TempDir()}
	p.takeOverJSDebug()
	if !exists(filepath.Join(p.jsDebugDir(), "js-debug", "src", "dapDebugServer.js")) {
		t.Fatal("not copied")
	}
	// a link to it is followed
	home2 := t.TempDir()
	t.Setenv("FLINT_HOME", home2)
	share := filepath.Join(home2, ".local", "share", "flint-js-debug")
	os.MkdirAll(share, 0755)
	os.Symlink(filepath.Dir(old), filepath.Join(share, "js-debug"))
	q := &pages{state: t.TempDir()}
	q.takeOverJSDebug()
	if !exists(filepath.Join(q.jsDebugDir(), "js-debug", "src", "dapDebugServer.js")) {
		t.Fatal("a link was not followed")
	}
}

func TestCatalogNamesTheInstallableAdapters(t *testing.T) {
	p := &pages{state: t.TempDir(), reg: &registry{}}
	var pkgs []masonPackage
	json.Unmarshal([]byte(`[{"name":"delve","categories":["DAP"],"source":{"id":"pkg:golang/github.com/go-delve/delve@v1.27.2#cmd/dlv"}},
	 {"name":"debugpy","categories":["DAP"],"source":{"id":"pkg:pypi/debugpy@1.8.22"}}]`), &pkgs)
	p.reg.set(pkgs, time.Now())
	cat := string(p.catalog([]adapterRow{{id: "delve", version: "1.22.0"}, {id: "debugpy"}}))
	if !strings.HasPrefix(cat, "2 14\nmason-registryinstalled 5 0 2 ") || !strings.Contains(cat, "available 7 0 6 ") {
		t.Fatalf("%q", cat)
	}
	if a := p.adapterFor("js-debug-adapter"); a == nil || a.id != "js-debug" {
		t.Fatal("a catalog name names its adapter")
	}
}

func rdReq(typ string) flintext.DebugResolveRequest { return flintext.DebugResolveRequest{Type: typ} }

func TestInstalledDelveMarker(t *testing.T) {
	p := &pages{state: t.TempDir()}
	os.MkdirAll(p.binDir(), 0700)
	dlv := filepath.Join(p.binDir(), "dlv")
	os.WriteFile(dlv, []byte("x"), 0700)
	if v := p.installedDelve(dlv); v != "" {
		t.Fatalf("no marker yet: %q", v)
	}
	os.WriteFile(p.delveMarker(), []byte("v1.27.2\n"), 0600)
	if v := p.installedDelve(dlv); v != "v1.27.2" {
		t.Fatalf("%q", v)
	}
	if v := p.installedDelve("/usr/local/bin/dlv"); v != "" {
		t.Fatalf("another dlv: %q", v)
	}
	later := time.Now().Add(time.Hour)
	os.Chtimes(dlv, later, later) // replaced since: the marker no longer speaks for it
	if v := p.installedDelve(dlv); v != "" {
		t.Fatalf("stale marker: %q", v)
	}
}
