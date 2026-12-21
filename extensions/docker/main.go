// The Docker extension for flint (flint-personal). A picture view in the panel bar under Git
// (place = rail) is the sidebar: the Docker context and Colima, then five rows. Each row opens its
// page in one editor tab the extension draws (section 12a): Containers (start, stop, exec, logs,
// delete; a container's environment, ports, mounts, logs and inspect), Images (architecture, age,
// size), Volumes, Docker Hub (official images, search, tags, pull) and the Command Log. Every
// docker and colima command the user causes is logged (cmdlog.go).
package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

type surface struct {
	view   flintext.View
	w, h   float64
	m      flintext.Metrics
	mx, my float64
	hits   []hit
	hover  string // the action under the pointer as last drawn
	dirty  bool
}

type dockerExt struct {
	ext *flintext.Ext
	log *cmdLog
	hub *hub

	mu sync.Mutex
	// what docker says
	ctxs     []dctx
	current  string
	conts    []container
	imgs     []image
	vols     []volume
	profiles []colimaProfile
	engine   string                // the server's version, "" when unreachable
	derr     string                // why docker is not reachable
	arch     map[string]string     // image id (12) -> os/arch
	insp     map[string]*inspected // container id -> its last inspect
	volx     map[string]volExtra
	volUsers map[string][]string
	volxAt   time.Time
	volxBusy bool
	loaded   bool

	// the sidebar and the page
	side        surface
	sideVisible bool
	page        surface
	pageName    string // containers images volumes hub log
	focus       string // the page's input with the keyboard
	inputs      map[string]string
	seg         map[string]string
	scroll      map[string]float64
	scrollMax   map[string]float64
	scrollBoxes []scrollBox
	selC        string // the container whose details show
	dtab        string // env ports mounts logs inspect
	reveal      map[string]bool
	collapsed   map[string]bool // Compose projects folded in the containers table
	clogs       map[string][]string
	cinspect    map[string][]string
	selHub      string
	hubList     []hubRepo
	hubQuery    string // the search shown, "" the official images
	hubErr      string
	hubBusy     bool
	hubTags     []hubTag
	hubTagsFor  string
	hubTagsErr  string
	logCache    []logEntry
	logSize     int64
	logMod      time.Time
	copyText    string
	note        string
	noteAt      time.Time

	quick   map[int64]func(ev flintext.QuickEvent)
	kick    chan struct{}
	drawReq chan struct{}
}

// scrollBox: a region of the page the wheel scrolls, as last drawn
type scrollBox struct {
	x, y, w, h float64
	key        string
}

func main() {
	d := &dockerExt{hub: newHub(), arch: map[string]string{}, insp: map[string]*inspected{},
		volx: map[string]volExtra{}, volUsers: map[string][]string{},
		pageName: "containers", inputs: map[string]string{}, dtab: "env",
		seg:    map[string]string{"c": "All", "i": "All", "v": "All", "hubsort": "Pulls", "log": "All"},
		scroll: map[string]float64{}, scrollMax: map[string]float64{}, reveal: map[string]bool{}, collapsed: map[string]bool{},
		clogs: map[string][]string{}, cinspect: map[string][]string{},
		quick: map[int64]func(flintext.QuickEvent){}, kick: make(chan struct{}, 1), drawReq: make(chan struct{}, 1)}
	d.side.m, d.page.m = flintext.DefaultMetrics, flintext.DefaultMetrics
	d.side.mx, d.side.my, d.page.mx, d.page.my = -1, -1, -1, -1
	flintext.RunWith([]string{flintext.FeatureViews, flintext.FeatureViewTree, flintext.FeatureViewLog,
		flintext.FeatureViewKeys, flintext.FeatureQuickInput, flintext.FeatureTerminals, flintext.FeatureURLs}, d)
}

func (d *dockerExt) Ready(ext *flintext.Ext, project string) {
	d.ext = ext
	d.log = newCmdLog(ext, d)
	go d.refresher()
	go d.drawer()
}

func (d *dockerExt) Event(ext *flintext.Ext, ev flintext.Event) {}

func (d *dockerExt) Run(ext *flintext.Ext, command string, doc flintext.Doc) {
	switch command {
	case "docker.refresh":
		d.refreshNow()
	case "docker.switch_context":
		go d.pickContext()
	case "docker.search_hub":
		go d.openPage("hub")
	case "docker.show_log":
		go d.openPage("log")
	case "docker.open_log_file":
		if d.log.path != "" {
			go ext.Open(d.log.path, flintext.Pos{Line: 1, Col: 1})
		}
	case "docker.containers":
		go d.openPage("containers")
	case "docker.images":
		go d.openPage("images")
	case "docker.volumes":
		go d.openPage("volumes")
	}
}

// ---------------- views ----------------

func (d *dockerExt) ViewOpen(ext *flintext.Ext, open flintext.ViewOpen) {
	switch open.Name {
	case "log":
		go d.log.setView(open.View)
	case "docker":
		d.mu.Lock()
		d.side.view = open.View
		d.side.dirty = true
		d.mu.Unlock()
		d.refreshNow()
		d.redraw()
	}
}

func (d *dockerExt) ViewEvent(ext *flintext.Ext, view flintext.View, ev flintext.RetainedEvent) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if view == d.side.view && ev.Kind == "visible" {
		d.sideVisible = ev.On
		if ev.On {
			d.kickLocked()
		}
	}
}

// View: the sidebar's and the page's pointer, keys and sizes
func (d *dockerExt) View(ext *flintext.Ext, view flintext.View, ev flintext.ViewEvent) {
	d.mu.Lock()
	var s *surface
	isPage := false
	switch view {
	case d.side.view:
		s = &d.side
	case d.page.view:
		s, isPage = &d.page, true
	default:
		d.mu.Unlock()
		return
	}
	var act string
	switch ev.Kind {
	case "size":
		s.w, s.h = ev.Width, ev.Height
		s.dirty = true
	case "metrics":
		s.m = ev.Metrics
		s.dirty = true
	case "hover":
		s.mx, s.my = ev.X, ev.Y
		if h := findHit(s.hits, ev.X, ev.Y); h != s.hover {
			s.hover = h
			s.dirty = true
		}
	case "leave":
		s.mx, s.my = -1, -1
		if s.hover != "" {
			s.hover = ""
			s.dirty = true
		}
	case "click":
		act = findHit(s.hits, ev.X, ev.Y)
		if isPage && !strings.HasPrefix(act, "focus:") && !strings.HasPrefix(act, "clear:") {
			d.focus = ""
		}
		s.dirty = true
	case "wheel":
		if isPage {
			key := d.scrollKeyAt(ev.X, ev.Y)
			if key != "" {
				v := d.scroll[key] + ev.DY
				if v > d.scrollMax[key] {
					v = d.scrollMax[key]
				}
				if v < 0 {
					v = 0
				}
				d.scroll[key] = v
				s.dirty = true
			}
		}
	case "closed":
		if isPage {
			m := d.page.m
			d.page = surface{m: m, mx: -1, my: -1}
			d.focus = ""
			d.side.dirty = true
		}
	case "text", "paste":
		if isPage && d.focus != "" {
			t := strings.ReplaceAll(strings.ReplaceAll(ev.Text, "\n", " "), "\r", "")
			d.inputs[d.focus] += t
			d.resetScrollFor(d.focus)
			s.dirty = true
		}
	case "key":
		if isPage && d.focus != "" {
			switch ev.Key {
			case "Backspace":
				r := []rune(d.inputs[d.focus])
				if len(r) > 0 {
					d.inputs[d.focus] = string(r[:len(r)-1])
				}
				d.resetScrollFor(d.focus)
			case "Escape":
				if d.inputs[d.focus] != "" {
					d.inputs[d.focus] = ""
				} else {
					d.focus = ""
				}
			case "Return":
				if d.focus == "hub" {
					act = "hubsearch"
				}
			}
			s.dirty = true
		}
	}
	d.mu.Unlock()
	if act != "" {
		if isPage {
			go d.pageAction(act)
		} else {
			go d.sideAction(act)
		}
	}
	d.redraw()
}

func (d *dockerExt) scrollKeyAt(x, y float64) string {
	for i := len(d.scrollBoxes) - 1; i >= 0; i-- {
		b := d.scrollBoxes[i]
		if x >= b.x && x < b.x+b.w && y >= b.y && y < b.y+b.h {
			return b.key
		}
	}
	return ""
}

// ViewCopy: Cmd+C in the page copies what its last copy button chose
func (d *dockerExt) ViewCopy(ext *flintext.Ext, view flintext.View, cut bool) (string, bool) {
	d.mu.Lock()
	defer d.mu.Unlock()
	if view != d.page.view || d.copyText == "" {
		return "", false
	}
	t := d.copyText
	d.noteLocked("Copied")
	return t, true
}

func (d *dockerExt) resetScrollFor(input string) {
	switch input {
	case "env":
		d.scroll["detail"] = 0
	default:
		d.scroll[input] = 0
	}
}

func (d *dockerExt) noteLocked(s string) {
	d.note, d.noteAt = s, time.Now()
	d.page.dirty = true
	go func() {
		time.Sleep(4100 * time.Millisecond)
		d.mu.Lock()
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
	}()
}

// ---------------- drawing ----------------

func (d *dockerExt) redraw() {
	select {
	case d.drawReq <- struct{}{}:
	default:
	}
}

// drawer: draws what changed, at most about 60 times a second
func (d *dockerExt) drawer() {
	for range d.drawReq {
		d.mu.Lock()
		var sideP, pageP *flintext.Picture
		sv, pv := d.side.view, d.page.view
		if sv != 0 && d.side.dirty && d.side.w > 0 {
			u := newUI(d.side.m, d.side.mx, d.side.my, "", nil)
			d.drawSidebar(u, d.side.w, d.side.h)
			d.side.hits, d.side.dirty = u.hits, false
			d.side.hover = findHit(u.hits, d.side.mx, d.side.my)
			sideP = u.p
		}
		if pv != 0 && d.page.dirty && d.page.w > 0 {
			u := newUI(d.page.m, d.page.mx, d.page.my, d.focus, d.inputs)
			d.scrollBoxes = d.scrollBoxes[:0]
			d.drawPage(u, d.page.w, d.page.h)
			d.page.hits, d.page.dirty = u.hits, false
			d.page.hover = findHit(u.hits, d.page.mx, d.page.my)
			pageP = u.p
		}
		var sideHits, pageHits []hit
		if sideP != nil {
			sideHits = d.side.hits
		}
		if pageP != nil {
			pageHits = d.page.hits
		}
		d.mu.Unlock()
		// no pause between pictures: each draw waits for flint's answer, which already keeps
		// them to about one a frame, so the wheel moves the page every frame
		if sideP != nil {
			if err := d.draw(sv, sideP, sideHits); err != nil {
				d.ext.Logf("draw sidebar: %v", err)
			}
		}
		if pageP != nil {
			if err := d.draw(pv, pageP, pageHits); err != nil {
				d.ext.Logf("draw page: %v", err)
			}
		}
	}
}

// draw sends a picture with a hand shape over each thing a click does something to (not the
// search boxes), so the pointer shows the hand there
func (d *dockerExt) draw(v flintext.View, p *flintext.Picture, hits []hit) error {
	body := append([]byte(nil), p.Bytes()...)
	for _, h := range hits {
		if strings.HasPrefix(h.act, "focus:") {
			continue
		}
		body = append(body, "hand "+num(h.x)+" "+num(h.y)+" "+num(h.w)+" "+num(h.h)+"\n"...)
	}
	_, err := d.ext.Request("draw", body, itoa(int64(v)), itoa(int64(len(body))))
	return err
}

func num(f float64) string { return strconv.FormatFloat(f, 'f', 2, 64) }

func (d *dockerExt) dirtyAll() {
	d.side.dirty = true
	d.page.dirty = true
}

// ---------------- the page tab ----------------

var pageTitles = map[string]string{"containers": "Containers", "images": "Images", "volumes": "Volumes",
	"hub": "Docker Hub", "log": "Command Log"}

// openPage: the page tab on that page, opened or brought to the front
func (d *dockerExt) openPage(name string) {
	d.mu.Lock()
	d.pageName = name
	d.focus = ""
	if name == "hub" {
		d.focus = "hub"
	}
	v := d.page.view
	d.page.dirty = true
	d.side.dirty = true
	d.mu.Unlock()
	title := pageTitles[name]
	if v == 0 {
		nv, err := d.ext.OpenView(title)
		if err != nil {
			d.ext.Logf("open view: %v", err)
			return
		}
		d.mu.Lock()
		d.page.view = nv
		d.page.dirty = true
		d.mu.Unlock()
	} else {
		d.ext.Request("vtitle", nil, itoa(int64(v)), title)
		d.ext.Request("vfront", nil, itoa(int64(v)))
	}
	switch name {
	case "hub":
		d.mu.Lock()
		need := d.hubList == nil && !d.hubBusy
		d.mu.Unlock()
		if need {
			go d.loadHub("")
		}
	case "volumes":
		go d.loadVolExtras(false)
	}
	d.refreshNow()
	d.redraw()
}

// ---------------- refresh ----------------

func (d *dockerExt) refreshNow() {
	d.mu.Lock()
	d.kickLocked()
	d.mu.Unlock()
}

func (d *dockerExt) kickLocked() {
	select {
	case d.kick <- struct{}{}:
	default:
	}
}

// refresher: the lists every 4 s while the sidebar or the page shows, at once when kicked
func (d *dockerExt) refresher() {
	t := time.NewTicker(4 * time.Second)
	defer t.Stop()
	for {
		select {
		case <-d.kick:
		case <-t.C:
			d.mu.Lock()
			show := (d.sideVisible && d.side.view != 0) || d.page.view != 0
			d.mu.Unlock()
			if !show {
				continue
			}
		}
		d.refresh()
	}
}

func (d *dockerExt) refresh() {
	ctxs, _ := d.contexts()
	current := ""
	for _, c := range ctxs {
		if c.Current {
			current = c.Name
		}
	}
	conts, cErr := d.containers()
	var imgs []image
	var vols []volume
	engine := ""
	if cErr == nil {
		imgs, _ = d.images()
		vols, _ = d.volumes()
		d.mu.Lock()
		changed := current != d.current || d.engine == ""
		engine = d.engine
		d.mu.Unlock()
		if changed {
			if b, err := d.run(true, "docker", "version", "--format", "{{.Server.Version}}"); err == nil {
				engine = strings.TrimSpace(string(b))
			}
		}
	}
	profiles := d.colimaProfiles()
	d.mu.Lock()
	sel := d.selC
	d.mu.Unlock()
	var in *inspected
	if sel != "" && cErr == nil {
		in, _ = d.inspect(sel)
	}

	d.mu.Lock()
	if current != d.current {
		d.volx = map[string]volExtra{}
	}
	d.ctxs, d.current, d.conts, d.imgs, d.vols, d.profiles = ctxs, current, conts, imgs, vols, profiles
	d.engine = engine
	d.derr = ""
	if cErr != nil {
		d.derr = firstLine(cErr.Error())
		d.engine = ""
	}
	if in != nil {
		d.insp[sel] = in
	}
	d.loaded = true
	running := 0
	for _, c := range conts {
		if c.State == "running" {
			running++
		}
	}
	sv := d.side.view
	page := d.pageName
	pv := d.page.view
	d.dirtyAll()
	d.mu.Unlock()
	if sv != 0 {
		d.ext.PatchView(sv, flintext.NewPatch().Badge(running))
	}
	if pv != 0 && page == "volumes" {
		d.loadVolExtras(false)
	}
	d.redraw()
}

// ---------------- what the sidebar does ----------------

func (d *dockerExt) sideAction(act string) {
	switch {
	case strings.HasPrefix(act, "page:"):
		d.openPage(strings.TrimPrefix(act, "page:"))
	case act == "ctx":
		d.pickContext()
	case act == "refresh":
		d.refreshNow()
	case strings.HasPrefix(act, "colima:"):
		parts := strings.SplitN(act, ":", 3) // colima:start|stop:PROFILE
		args := []string{"colima", parts[1]}
		if len(parts) > 2 && parts[2] != "default" {
			args = append(args, "--profile", parts[2])
		}
		d.inTerminal(strings.Join(args, " "), false, args...)
	}
}

// ---------------- what the page does ----------------

func (d *dockerExt) pageAction(act string) {
	verb, arg, _ := strings.Cut(act, ":")
	d.mu.Lock()
	switch verb {
	case "focus":
		d.focus = arg
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		return
	case "clear":
		d.inputs[arg] = ""
		d.focus = arg
		d.resetScrollFor(arg)
		if arg == "hub" && d.hubQuery != "" {
			d.mu.Unlock()
			d.loadHub("")
			return
		}
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		return
	case "seg":
		k, v, _ := strings.Cut(arg, "=")
		d.seg[k] = v
		d.scroll[k] = 0
		if k == "hubsrc" {
			d.mu.Unlock()
			if v == "Official" {
				d.loadHub("")
			} else {
				d.mu.Lock()
				d.focus = "hub"
				d.page.dirty = true
				d.mu.Unlock()
				d.redraw()
			}
			return
		}
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		return
	case "sel":
		if d.selC == arg {
			d.selC = ""
		} else {
			d.selC = arg
			d.scroll["detail"] = 0
			d.inputs["env"] = ""
		}
		sel, tab := d.selC, d.dtab
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		if sel != "" {
			d.loadDetail(sel, tab, true)
		}
		return
	case "close":
		d.selC = ""
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		return
	case "dtab":
		d.dtab = arg
		d.scroll["detail"] = 0
		sel := d.selC
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		d.loadDetail(sel, arg, false)
		return
	case "reveal":
		d.reveal[arg] = !d.reveal[arg]
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		return
	case "copy":
		d.copyText = arg
		d.noteLocked("Press ⌘C to copy: " + clip(arg, 60))
		d.mu.Unlock()
		d.redraw()
		return
	case "hubsel":
		if d.selHub == arg {
			d.selHub = ""
		} else {
			d.selHub = arg
			d.scroll["tags"] = 0
			d.inputs["tags"] = ""
		}
		sel := d.selHub
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		if sel != "" {
			d.loadTags(sel)
		}
		return
	case "hubsearch":
		q := strings.TrimSpace(d.inputs["hub"])
		if q != "" {
			d.seg["hubsrc"] = "All"
		}
		d.mu.Unlock()
		d.loadHub(q)
		return
	case "hubclose":
		d.selHub = ""
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
		return
	}
	d.mu.Unlock()
	d.dockerAction(verb, arg)
}

func clip(s string, n int) string {
	r := []rune(s)
	if len(r) <= n {
		return s
	}
	return string(r[:n-1]) + "…"
}

// dockerAction: what a button on a container, image, volume or Hub image does
func (d *dockerExt) dockerAction(verb, arg string) {
	d.mu.Lock()
	var c container
	for _, x := range d.conts {
		if x.ID == arg {
			c = x
		}
	}
	d.mu.Unlock()
	name := c.Names
	if name == "" {
		name = arg
	}
	switch verb {
	case "start", "stop", "restart", "unpause":
		d.run(false, "docker", verb, name)
		d.mu.Lock()
		delete(d.insp, arg)
		d.mu.Unlock()
		d.refreshNow()
	case "exec":
		d.execShell(name)
	case "grp":
		d.mu.Lock()
		run := 0
		for _, c := range d.conts {
			if c.project() == arg && c.State == "running" {
				run++
			}
		}
		d.collapsed[arg] = !d.folded(arg, run)
		d.page.dirty = true
		d.mu.Unlock()
		d.redraw()
	case "gstart", "gstop", "grestart":
		d.composeRun(strings.TrimPrefix(verb, "g"), arg)
	case "glogs":
		d.inTerminal("logs "+arg, false, "docker", "compose", "-p", arg, "logs", "-f", "--tail", "200")
	case "gdelete":
		ids := d.projectIDs(arg)
		d.confirm(fmt.Sprintf("Delete Compose project %s?", arg),
			fmt.Sprintf("Stops and removes its %d containers and its networks (docker compose down); volumes stay.", len(ids)),
			func() {
				if _, err := d.run(false, "docker", "compose", "-p", arg, "down"); err != nil && len(ids) > 0 {
					d.run(false, append([]string{"docker", "rm", "-f"}, ids...)...)
				}
				d.mu.Lock()
				for _, id := range ids {
					if d.selC == id {
						d.selC = ""
					}
				}
				d.mu.Unlock()
				d.refreshNow()
			})
	case "logs", "follow":
		d.inTerminal("logs "+name, false, "docker", "logs", "-f", "--tail", "500", name)
	case "delete":
		running := c.State == "running" || c.State == "paused" || c.State == "restarting"
		what := "Delete container " + name + "?"
		if running {
			what = "Stop and delete container " + name + "?"
		}
		d.confirm(what, "Removed with its anonymous volumes; named volumes stay.", func() {
			args := []string{"docker", "rm", "-v"}
			if running {
				args = append(args, "-f")
			}
			d.run(false, append(args, name)...)
			d.mu.Lock()
			if d.selC == arg {
				d.selC = ""
			}
			d.mu.Unlock()
			d.refreshNow()
		})
	case "openfile":
		d.showInspect("container", name)
	case "url":
		d.ext.OpenURLContext(context.Background(), arg)
	case "run":
		d.inTerminal("run "+arg, true, "docker", "run", "-it", "--rm", arg)
	case "pull":
		d.inTerminal("pull "+arg, false, "docker", "pull", arg)
	case "rmi":
		d.confirm("Delete image "+arg+"?", "Containers made from it must be deleted first.", func() {
			d.run(false, "docker", "rmi", arg)
			d.refreshNow()
		})
	case "vrm":
		d.confirm("Delete volume "+shortName(arg)+"?", "Its data is deleted for good.", func() {
			d.run(false, "docker", "volume", "rm", arg)
			d.refreshNow()
			d.loadVolExtras(true)
		})
	case "vinspect":
		d.showInspect("volume", arg)
	case "prune":
		switch arg {
		case "containers":
			d.confirm("Remove all stopped containers?", "docker container prune", func() {
				d.run(false, "docker", "container", "prune", "-f")
				d.refreshNow()
			})
		case "images":
			d.confirm("Remove dangling images?", "docker image prune: images without a tag", func() {
				d.run(false, "docker", "image", "prune", "-f")
				d.refreshNow()
			})
		case "volumes":
			d.confirm("Remove unused volumes?", "docker volume prune: their data is deleted for good", func() {
				d.run(false, "docker", "volume", "prune", "-f")
				d.refreshNow()
				d.loadVolExtras(true)
			})
		}
	case "hubopen":
		u := "https://hub.docker.com/r/" + arg
		if !strings.Contains(arg, "/") {
			u = "https://hub.docker.com/_/" + arg
		}
		d.ext.OpenURLContext(context.Background(), u)
	case "logfile":
		if d.log.path != "" {
			d.ext.Open(d.log.path, flintext.Pos{Line: 1, Col: 1})
		}
	case "reload":
		d.mu.Lock()
		tab := d.dtab
		d.mu.Unlock()
		d.loadDetail(arg, tab, false)
	}
}

// loadDetail: what the container's chosen tab needs (logs and inspect are read when asked)
func (d *dockerExt) loadDetail(id, tab string, logged bool) {
	if id == "" {
		return
	}
	d.mu.Lock()
	var name string
	for _, c := range d.conts {
		if c.ID == id {
			name = c.Names
		}
	}
	d.mu.Unlock()
	if name == "" {
		name = id
	}
	if in, err := d.inspectAs(!logged, id); err == nil {
		d.mu.Lock()
		d.insp[id] = in
		d.page.dirty = true
		d.mu.Unlock()
	}
	switch tab {
	case "logs":
		b, err := d.runBoth(false, "docker", "logs", "--tail", "300", name)
		lines := splitLines(string(b))
		if err != nil && len(lines) == 0 {
			lines = []string{"(" + firstLine(err.Error()) + ")"}
		}
		d.mu.Lock()
		d.clogs[id] = lines
		d.scroll["detail"] = 1e9 // the newest lines show
		d.page.dirty = true
		d.mu.Unlock()
	case "inspect":
		b, err := d.run(false, "docker", "inspect", name)
		lines := splitLines(string(b))
		if err != nil {
			lines = []string{"(" + firstLine(err.Error()) + ")"}
		}
		d.mu.Lock()
		d.cinspect[id] = lines
		d.page.dirty = true
		d.mu.Unlock()
	}
	d.redraw()
}

// hasInspect: the container was inspected already (a tab change reads it again quietly)
func (d *dockerExt) hasInspect(id string) bool {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.insp[id] != nil
}

func splitLines(s string) []string {
	s = strings.ReplaceAll(s, "\r", "")
	s = strings.TrimRight(s, "\n")
	if s == "" {
		return nil
	}
	lines := strings.Split(s, "\n")
	for i, l := range lines {
		lines[i] = stripANSI(strings.ReplaceAll(l, "\t", "    "))
	}
	return lines
}

func stripANSI(s string) string {
	if !strings.Contains(s, "\x1b") {
		return s
	}
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		if s[i] == 0x1b && i+1 < len(s) && s[i+1] == '[' {
			j := i + 2
			for j < len(s) && !(s[j] >= '@' && s[j] <= '~') {
				j++
			}
			i = j
			continue
		}
		b.WriteByte(s[i])
	}
	return b.String()
}

func (d *dockerExt) loadHub(q string) {
	d.mu.Lock()
	d.hubBusy = true
	d.hubQuery = q
	d.scroll["hub"] = 0
	d.page.dirty = true
	d.mu.Unlock()
	d.redraw()
	var list []hubRepo
	var err error
	if q == "" {
		list, err = d.hub.Official()
	} else {
		list, err = d.hub.Search(q)
	}
	d.mu.Lock()
	d.hubBusy = false
	if d.hubQuery == q {
		d.hubList = list
		if list == nil {
			d.hubList = []hubRepo{}
		}
		d.hubErr = errText(err)
	}
	d.page.dirty = true
	d.mu.Unlock()
	d.redraw()
}

func (d *dockerExt) loadTags(repo string) {
	d.mu.Lock()
	d.hubTags, d.hubTagsFor, d.hubTagsErr = nil, repo, ""
	d.mu.Unlock()
	tags, err := d.hub.Tags(repo)
	d.mu.Lock()
	if d.hubTagsFor == repo {
		d.hubTags = tags
		if tags == nil {
			d.hubTags = []hubTag{}
		}
		d.hubTagsErr = errText(err)
	}
	d.page.dirty = true
	d.mu.Unlock()
	d.redraw()
}

func errText(err error) string {
	if err == nil {
		return ""
	}
	return err.Error()
}

// useContext: docker context use NAME. The extension may not write ~/.docker (its sandbox reads the
// home folder only), so when that fails it runs in a terminal tab as the user.
func (d *dockerExt) useContext(name string) {
	if _, err := d.run(false, "docker", "context", "use", name); err != nil {
		d.inTerminal("docker context use "+name, false, "docker", "context", "use", name)
		time.Sleep(1500 * time.Millisecond)
	}
	d.mu.Lock()
	d.arch = map[string]string{}
	d.insp = map[string]*inspected{}
	d.selC = ""
	d.engine = ""
	d.mu.Unlock()
	d.refreshNow()
}

func (d *dockerExt) pickContext() {
	d.mu.Lock()
	ctxs := append([]dctx(nil), d.ctxs...)
	d.mu.Unlock()
	if len(ctxs) == 0 {
		var err error
		if ctxs, err = d.contexts(); err != nil {
			return
		}
	}
	var items []*flintext.QuickItem
	for _, c := range ctxs {
		it := flintext.NewQuickItem(c.Name, c.Name).Desc(endpointText(c.DockerEndpoint)).Detail(c.Description)
		if c.Current {
			it.Icon("check", "success")
		} else {
			it.Icon("server", "")
		}
		items = append(items, it)
	}
	d.openQuick(flintext.QuickPick("Switch Docker Context").Items(items...), func(ev flintext.QuickEvent) {
		if ev.Kind == "accept" && len(ev.IDs) > 0 {
			go d.useContext(ev.IDs[0])
		}
	})
}

func (d *dockerExt) confirm(title, detail string, yes func()) {
	d.openQuick(flintext.QuickPick(title).Items(
		flintext.NewQuickItem("yes", "Delete").Icon("trash", "error").Detail(detail),
		flintext.NewQuickItem("no", "Cancel")), func(ev flintext.QuickEvent) {
		if ev.Kind == "accept" && len(ev.IDs) > 0 && ev.IDs[0] == "yes" {
			go yes()
		}
	})
}

func (d *dockerExt) openQuick(s *flintext.QuickStep, on func(flintext.QuickEvent)) {
	q, err := d.ext.Quick(s)
	if err != nil {
		return
	}
	d.mu.Lock()
	d.quick[q] = on
	d.mu.Unlock()
}

func (d *dockerExt) QuickEvent(ext *flintext.Ext, ev flintext.QuickEvent) {
	d.mu.Lock()
	on := d.quick[ev.Q]
	if ev.Kind == "accept" || ev.Kind == "hide" {
		delete(d.quick, ev.Q)
	}
	d.mu.Unlock()
	if on == nil {
		return
	}
	if ev.Kind == "accept" {
		go ext.QuickClose(ev.Q)
	}
	on(ev)
}

// showInspect: docker inspect in a file of the state folder, opened in a tab
func (d *dockerExt) showInspect(kind, name string) {
	b, err := d.run(false, "docker", kind, "inspect", name)
	if err != nil {
		return
	}
	dir := os.Getenv("FLINT_STATE")
	if dir == "" {
		return
	}
	path := filepath.Join(dir, "inspect", kind+"-"+strings.ReplaceAll(name, "/", "_")+".json")
	os.MkdirAll(filepath.Dir(path), 0o755)
	if os.WriteFile(path, b, 0o644) == nil {
		d.ext.Open(path, flintext.Pos{Line: 1, Col: 1})
	}
}

func firstLine(s string) string {
	s, _, _ = strings.Cut(strings.TrimSpace(s), "\n")
	return s
}

func endpointText(e string) string {
	e = strings.TrimPrefix(e, "unix://")
	if home := os.Getenv("FLINT_HOME"); home != "" && strings.HasPrefix(e, home) {
		e = "~" + e[len(home):]
	}
	return e
}

func shortName(n string) string {
	if isAnon(n) {
		return n[:12] + "…"
	}
	return n
}

func itoa(n int64) string { return strconv.FormatInt(n, 10) }

// execShell opens a shell in the container in a terminal tab: bash, else sh. An image with no
// shell at all (distroless, scratch) gets `docker debug` where Docker Desktop has it, else a note.
func (d *dockerExt) execShell(name string) {
	ob, err := d.runBoth(true, "docker", "exec", name, "sh", "-c", "command -v bash || command -v sh")
	out := string(ob)
	shell := strings.TrimSpace(out)
	if i := strings.LastIndexByte(shell, '\n'); i >= 0 {
		shell = shell[i+1:]
	}
	if err == nil && strings.HasPrefix(shell, "/") {
		d.inTerminal("exec "+name, true, "docker", "exec", "-it", name, shell)
		return
	}
	low := strings.ToLower(out)
	switch {
	case strings.Contains(low, "is not running") || strings.Contains(low, "is paused"):
		d.note2(name + " is not running: start it first")
	case strings.Contains(low, "executable file not found") || strings.Contains(low, "no such file"):
		if _, derr := d.runBoth(true, "docker", "debug", "--help"); derr == nil {
			d.inTerminal("debug "+name, true, "docker", "debug", name)
			d.note2(name + " has no shell of its own: opened docker debug instead")
		} else {
			d.note2(name + " has no shell (a distroless or scratch image), so exec can't open one; try Logs or Inspect")
		}
	default:
		msg := strings.TrimSpace(out)
		if msg == "" && err != nil {
			msg = err.Error()
		}
		d.note2("exec " + name + ": " + clip(msg, 140))
	}
}

func (d *dockerExt) note2(s string) {
	d.mu.Lock()
	d.noteLocked(s)
	d.mu.Unlock()
	d.redraw()
}

// projectIDs: the containers of a Compose project
func (d *dockerExt) projectIDs(project string) []string {
	d.mu.Lock()
	defer d.mu.Unlock()
	var ids []string
	for _, c := range d.conts {
		if c.project() == project {
			ids = append(ids, c.ID)
		}
	}
	return ids
}

// composeRun starts, stops or restarts a whole Compose project: docker compose by the project's
// name (no compose file needed), else docker on each of its containers
func (d *dockerExt) composeRun(verb, project string) {
	if _, err := d.run(false, "docker", "compose", "-p", project, verb); err != nil {
		if ids := d.projectIDs(project); len(ids) > 0 {
			d.run(false, append([]string{"docker", verb}, ids...)...)
		}
	}
	d.mu.Lock()
	d.insp = map[string]*inspected{}
	d.mu.Unlock()
	d.refreshNow()
}
