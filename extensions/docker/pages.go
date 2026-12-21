package main

// The page tab's five pages, drawn whole each frame from what the extension last read.

import (
	"fmt"
	"os"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

const (
	pad    = 24.0
	rowH   = 40.0
	headH  = 32.0
	btnBox = 28.0
)

func (d *dockerExt) drawPage(u *ui, w, h float64) {
	u.p.Rect(0, 0, w, h, cBg)
	switch d.pageName {
	case "images":
		d.drawImages(u, w, h)
	case "volumes":
		d.drawVolumes(u, w, h)
	case "hub":
		d.drawHub(u, w, h)
	case "log":
		d.drawLog(u, w, h)
	default:
		d.drawContainers(u, w, h)
	}
	if d.note != "" && time.Since(d.noteAt) < 4*time.Second {
		tw := u.textW(flintext.Small, d.note) + 28
		if tw > w-40 {
			tw = w - 40
		}
		x, y := (w-tw)/2, h-52
		u.rrect(x, y, tw, 32, 8, cBorder)
		u.rrect(x+1, y+1, tw-2, 30, 7, cPanel)
		u.text(x+14, y, 32, flintext.Small, cFg, d.note, tw-28)
	}
}

// ---------------- shared pieces ----------------

type hitem struct {
	w    float64
	draw func(x, y float64)
}

func searchItem(u *ui, id, ph string, w float64) hitem {
	return hitem{w, func(x, y float64) { u.searchbox(x, y, w, id, ph) }}
}

func segItem(u *ui, key string, items []string, on string) hitem {
	return hitem{u.segW(items), func(x, y float64) { u.segmented(x, y, items, on, "seg:"+key+"=") }}
}

func btnItem(u *ui, icon, label, act string, primary, danger bool) hitem {
	return hitem{u.tbtnW(icon, label), func(x, y float64) { u.tbtn(x, y, icon, label, primary, danger, act) }}
}

// header: the page's title and summary at the left, its controls at the right (or under them when
// the page is narrow); returns the y under it
func (d *dockerExt) header(u *ui, x0, w float64, title, sub string, items []hitem) float64 {
	u.text(x0+pad, 14, 28, flintext.Large, cFg, title, w-2*pad)
	u.text(x0+pad, 44, 16, flintext.Small, cMuted, sub, w-2*pad)
	total := 0.0
	for i, it := range items {
		if i > 0 {
			total += 8
		}
		total += it.w
	}
	left := u.textW(flintext.Large, title)
	if sw := u.textW(flintext.Small, sub); sw > left {
		left = sw
	}
	y := 72.0
	var x float64
	if total > 0 && x0+w-pad-total >= x0+pad+left+24 {
		x = x0 + w - pad - total
		y = 22
	} else {
		x = x0 + pad
	}
	for _, it := range items {
		if x+it.w > x0+w-pad && x > x0+pad { // wrap once more
			x = x0 + pad
			y += 38
		}
		it.draw(x, y)
		x += it.w + 8
	}
	if total == 0 {
		return 72
	}
	if y == 22 {
		return 72
	}
	return y + 30 + 14
}

type col struct {
	title string
	w     float64 // 0: takes what is left
	right bool
}

// cols: the columns' x and width in [x, x+w), the flexible one taking the rest
func layoutCols(cols []col, x, w float64) (xs, ws []float64) {
	fixed, flex := 0.0, 0
	for _, c := range cols {
		if c.w == 0 {
			flex++
		}
		fixed += c.w
	}
	rest := w - fixed
	if rest < 60 {
		rest = 60
	}
	cx := x
	for _, c := range cols {
		cw := c.w
		if cw == 0 {
			cw = rest / float64(flex)
		}
		xs, ws = append(xs, cx), append(ws, cw)
		cx += cw
	}
	return
}

func (d *dockerExt) tableHead(u *ui, cols []col, xs, ws []float64, x, y, w float64) {
	for i, c := range cols {
		if c.title == "" {
			continue
		}
		if c.right {
			u.textR(xs[i]+ws[i]-10, y, headH, flintext.Small, cMuted, c.title)
		} else {
			u.text(xs[i]+10, y, headH, flintext.Small, cMuted, c.title, ws[i]-14)
		}
	}
	u.hline(x, y+headH-1, w)
}

// scrolled: the region's scroll, kept within its content; the wheel scrolls it
func (d *dockerExt) scrolled(key string, x, y, w, h, contentH float64) float64 {
	max := contentH - h
	if max < 0 {
		max = 0
	}
	d.scrollMax[key] = max
	if d.scroll[key] > max {
		d.scroll[key] = max
	}
	d.scrollBoxes = append(d.scrollBoxes, scrollBox{x, y, w, h, key})
	return d.scroll[key]
}

func scrollbar(u *ui, x, y, h, contentH, off float64) {
	if contentH <= h || h <= 0 {
		return
	}
	th := h * h / contentH
	if th < 24 {
		th = 24
	}
	ty := y + (h-th)*off/(contentH-h)
	u.rrect(x, ty, 4, th, 2, cChip)
}

func (d *dockerExt) emptyText(u *ui, x, y, w float64, s string) {
	u.text(x+pad, y+12, 24, flintext.Normal, cMuted, s, w-2*pad)
}

func hostArch() string {
	if runtime.GOARCH == "amd64" {
		return "amd64"
	}
	return "arm64"
}

// ---------------- Containers ----------------

var portRe = regexp.MustCompile(`(?:[0-9.:\[\]]*:)?(\d+)->(\d+)/(\w+)`)

type portLink struct{ host, cont string }

func containerPorts(p string) (links []portLink, plain []string) {
	seen := map[string]bool{}
	for _, part := range strings.Split(p, ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		if m := portRe.FindStringSubmatch(part); m != nil {
			key := m[1] + ">" + m[2]
			if !seen[key] {
				seen[key] = true
				links = append(links, portLink{m[1], m[2]})
			}
		} else if !seen[part] {
			seen[part] = true
			plain = append(plain, strings.TrimSuffix(part, "/tcp"))
		}
	}
	return
}

func (d *dockerExt) filteredContainers() []container {
	q := lower(d.inputs["c"])
	var out []container
	for _, c := range d.conts {
		switch d.seg["c"] {
		case "Running":
			if c.State != "running" {
				continue
			}
		case "Stopped":
			if c.State == "running" || c.State == "paused" {
				continue
			}
		}
		if q != "" && !strings.Contains(lower(c.Names+" "+c.Image+" "+c.project()), q) {
			continue
		}
		out = append(out, c)
	}
	return out
}

func (d *dockerExt) drawContainers(u *ui, w, h float64) {
	var sel *container
	for i := range d.conts {
		if d.conts[i].ID == d.selC {
			sel = &d.conts[i]
		}
	}
	dw := 0.0
	if sel != nil {
		dw = 420
		if w < 1100 {
			dw = w * 0.42
		}
		if dw < 340 {
			dw = 340
		}
		if w-dw < 420 {
			dw = w // too narrow for both: the details alone
		}
	}
	tw := w - dw
	if tw > 0 {
		running, paused, stopped := 0, 0, 0
		for _, c := range d.conts {
			switch c.State {
			case "running":
				running++
			case "paused":
				paused++
			default:
				stopped++
			}
		}
		sub := fmt.Sprintf("%d running · %d paused · %d stopped · context %s", running, paused, stopped, d.current)
		if d.derr != "" {
			sub = "Docker is not reachable: " + d.derr
		}
		y := d.header(u, 0, tw, "Containers", sub, []hitem{
			searchItem(u, "c", "Filter containers", 190),
			segItem(u, "c", []string{"All", "Running", "Stopped"}, d.seg["c"]),
			btnItem(u, "trash", "Prune stopped", "prune:containers", false, false),
		})
		d.containerTable(u, 14, y, tw-28, h-y)
	}
	if sel != nil {
		d.containerDetail(u, w-dw, 0, dw, h, *sel)
	}
}

func (d *dockerExt) containerTable(u *ui, x, y, w, h float64) {
	cols := []col{{"", 28, false}, {"NAME", 200, false}, {"IMAGE", 0, false}, {"PORTS", 170, false},
		{"STATUS", 170, false}, {"", 4*btnBox + 8, true}}
	if w < 760 {
		cols = append(cols[:4], cols[5]) // no status
	}
	if w < 600 {
		cols = append(cols[:3], cols[4]) // no ports either
	}
	idx := map[string]int{}
	for i, c := range cols {
		idx[c.title] = i
	}
	xs, ws := layoutCols(cols, x, w)
	d.tableHead(u, cols, xs, ws, x, y, w)
	list := d.filteredContainers()
	rows := d.containerRows(list)
	by := y + headH
	bh := h - headH - 8
	if len(list) == 0 {
		msg := "No containers"
		if d.inputs["c"] != "" || d.seg["c"] != "All" {
			msg = "No containers match"
		} else if !d.loaded {
			msg = "Reading containers…"
		}
		d.emptyText(u, x-pad+10, by, w, msg)
		return
	}
	off := d.scrolled("c", x, by, w, bh, float64(len(rows))*rowH)
	u.clip(x, by, w, bh)
	first := int(off / rowH)
	for i := first; i < len(rows); i++ {
		ry := by + float64(i)*rowH - off
		if ry > by+bh {
			break
		}
		r := rows[i]
		if r.c == nil {
			d.projectRow(u, r, x, ry, w, xs, ws, idx)
			continue
		}
		c := *r.c
		selRow := c.ID == d.selC
		if selRow {
			u.p.Rect(x, ry, w, rowH, cActive)
			u.p.Rect(x, ry, 2, rowH, cAccent)
		} else if u.over(x, ry, w, rowH) {
			u.p.Rect(x, ry, w, rowH, cHover)
		}
		u.hline(x, ry+rowH-1, w)
		u.hit(x, ry, w, rowH, "sel:"+c.ID)
		ind := 0.0
		if r.group != "" {
			ind = 22 // under its project
			u.p.Rect(xs[0]+10+ind-13, ry, 1, rowH, cBorder)
		}
		dc := cMuted
		switch c.State {
		case "running":
			dc = cOK
		case "paused", "restarting":
			dc = cWarn
		}
		u.dot(xs[0]+10+ind, ry+16, dc)
		nc := cFg
		if c.State == "exited" || c.State == "created" || c.State == "dead" {
			nc = cMuted
		}
		name := c.Names
		if r.group != "" {
			// a Compose container by its service, as Compose lists it
			if sv := c.label("com.docker.compose.service"); sv != "" {
				name = sv
				if n := c.label("com.docker.compose.container-number"); n != "" && n != "1" {
					name += "-" + n
				}
			}
		}
		u.text(xs[1]+10+ind, ry, rowH, flintext.Normal, nc, name, ws[1]-14-ind)
		u.text(xs[2]+10, ry, rowH, flintext.Small, cMuted, c.Image, ws[2]-14)
		if i, ok := idx["PORTS"]; ok {
			links, plain := containerPorts(c.Ports)
			px := xs[i] + 10
			maxx := xs[i] + ws[i] - 6
			if len(links) == 0 && len(plain) == 0 {
				u.text(px, ry, rowH, flintext.Small, cDim, "—", 0)
			}
			for k, l := range links {
				s := l.host + "→" + l.cont
				sw := u.textW(flintext.Small, s)
				if px+sw > maxx {
					u.chip(px, ry+10, fmt.Sprintf("+%d", len(links)-k), cMuted)
					break
				}
				u.text(px, ry, rowH, flintext.Small, cAccent, s, 0)
				u.hit(px, ry+10, sw, 20, "url:http://localhost:"+l.host)
				px += sw + 12
			}
			if len(links) == 0 && len(plain) > 0 {
				u.text(px, ry, rowH, flintext.Small, cMuted, strings.Join(plain, ", "), maxx-px)
			}
		}
		if i, ok := idx["STATUS"]; ok {
			u.text(xs[i]+10, ry, rowH, flintext.Small, cMuted, c.Status, ws[i]-14)
		}
		// the buttons, right to left
		bx := x + w - 4 - btnBox
		bY := ry + (rowH-btnBox)/2
		u.iconBtn(bx, bY, "trash", cErr, "delete:"+c.ID)
		bx -= btnBox
		switch c.State {
		case "running":
			u.iconBtn(bx, bY, "logs", cMuted, "logs:"+c.ID)
			u.iconBtn(bx-btnBox, bY, "term", cMuted, "exec:"+c.ID)
			u.iconBtn(bx-2*btnBox, bY, "stop", cMuted, "stop:"+c.ID)
		case "paused":
			u.iconBtn(bx, bY, "logs", cMuted, "logs:"+c.ID)
			u.iconBtn(bx-btnBox, bY, "stop", cMuted, "stop:"+c.ID)
			u.iconBtn(bx-2*btnBox, bY, "play", cMuted, "unpause:"+c.ID)
		default:
			u.iconBtn(bx, bY, "logs", cMuted, "logs:"+c.ID)
			u.iconBtn(bx-btnBox, bY, "restart", cMuted, "restart:"+c.ID)
			u.iconBtn(bx-2*btnBox, bY, "play", cMuted, "start:"+c.ID)
		}
	}
	u.unclip()
	scrollbar(u, x+w-5, by, bh, float64(len(rows))*rowH, off)
}

// crow: a line of the containers table, a Compose project's (c nil) or a container's
type crow struct {
	group      string // the project, for a project's line and for its containers
	c          *container
	n, running int // a project's containers, and how many run
	ports      []string
}

// containerRows: Compose projects as one line each, their containers under them unless folded,
// and the other containers on their own; running first, then by name
func (d *dockerExt) containerRows(list []container) []crow {
	type item struct {
		name    string
		run     bool
		group   string
		members []*container
		single  *container
	}
	groups := map[string]*item{}
	var items []*item
	for i := range list {
		c := &list[i]
		if p := c.project(); p != "" {
			g := groups[p]
			if g == nil {
				g = &item{name: p, group: p}
				groups[p] = g
				items = append(items, g)
			}
			g.members = append(g.members, c)
			if c.State == "running" {
				g.run = true
			}
			continue
		}
		items = append(items, &item{name: c.Names, run: c.State == "running", single: c})
	}
	sort.SliceStable(items, func(i, j int) bool {
		if items[i].run != items[j].run {
			return items[i].run
		}
		return items[i].name < items[j].name
	})
	var rows []crow
	for _, it := range items {
		if it.single != nil {
			rows = append(rows, crow{c: it.single})
			continue
		}
		r := crow{group: it.group, n: len(it.members)}
		for _, c := range it.members {
			if c.State == "running" {
				r.running++
			}
			links, _ := containerPorts(c.Ports)
			for _, l := range links {
				r.ports = append(r.ports, l.host)
			}
		}
		rows = append(rows, r)
		if !d.folded(it.group, r.running) {
			sort.SliceStable(it.members, func(i, j int) bool { return it.members[i].Names < it.members[j].Names })
			for _, c := range it.members {
				rows = append(rows, crow{group: it.group, c: c})
			}
		}
	}
	return rows
}

// projectRow: a Compose project's line: fold, name, how many run, and the whole project's buttons
func (d *dockerExt) projectRow(u *ui, r crow, x, ry, w float64, xs, ws []float64, idx map[string]int) {
	if u.over(x, ry, w, rowH) {
		u.p.Rect(x, ry, w, rowH, cHover)
	}
	u.hline(x, ry+rowH-1, w)
	u.hit(x, ry, w, rowH, "grp:"+r.group)
	chev := "chev"
	if d.folded(r.group, r.running) {
		chev = "chevr"
	}
	u.icon(chev, xs[0]+3, ry+(rowH-14)/2, 14, cMuted)
	u.icon("layers", xs[1]+10, ry+(rowH-16)/2, 16, cAccent)
	u.text(xs[1]+34, ry, rowH, flintext.Normal, cFg, r.group, ws[1]-38)
	u.text(xs[2]+10, ry, rowH, flintext.Small, cMuted, fmt.Sprintf("Compose · %d containers", r.n), ws[2]-14)
	if i, ok := idx["PORTS"]; ok && len(r.ports) > 0 {
		u.text(xs[i]+10, ry, rowH, flintext.Small, cMuted, strings.Join(r.ports, ", "), ws[i]-14)
	}
	if i, ok := idx["STATUS"]; ok {
		st, sc := "Exited", cMuted
		switch {
		case r.running == r.n:
			st, sc = fmt.Sprintf("Running (%d/%d)", r.running, r.n), cOK
		case r.running > 0:
			st, sc = fmt.Sprintf("Running (%d/%d)", r.running, r.n), cWarn
		}
		u.text(xs[i]+10, ry, rowH, flintext.Small, sc, st, ws[i]-14)
	}
	bx := x + w - 4 - btnBox
	bY := ry + (rowH-btnBox)/2
	u.iconBtn(bx, bY, "trash", cErr, "gdelete:"+r.group)
	bx -= btnBox
	u.iconBtn(bx, bY, "logs", cMuted, "glogs:"+r.group)
	u.iconBtn(bx-btnBox, bY, "restart", cMuted, "grestart:"+r.group)
	if r.running > 0 {
		u.iconBtn(bx-2*btnBox, bY, "stop", cMuted, "gstop:"+r.group)
	} else {
		u.iconBtn(bx-2*btnBox, bY, "play", cMuted, "gstart:"+r.group)
	}
}

var secretKey = regexp.MustCompile(`(?i)(pass|secret|token|apikey|api_key|_key$|^key$|dsn|credential|private|auth)`)
var urlPass = regexp.MustCompile(`(://[^:/@\s]+:)([^@\s]+)(@)`)

func (d *dockerExt) containerDetail(u *ui, x, y, w, h float64, c container) {
	u.p.Rect(x, y, w, h, cShade)
	u.vline(x, y, h)
	in := d.insp[c.ID]
	px := x + 16
	pw := w - 32
	// title
	dc := cMuted
	switch c.State {
	case "running":
		dc = cOK
	case "paused", "restarting":
		dc = cWarn
	}
	u.dot(px, y+24, dc)
	nw := u.text(px+16, y+14, 28, flintext.Large, cFg, c.Names, pw-16-120)
	u.chip(px+16+nw+10, y+18, c.State, dc)
	u.iconBtn(x+w-16-btnBox, y+14, "x", cMuted, "close:")
	// facts
	arch := ""
	if in != nil {
		id := strings.TrimPrefix(in.Image, "sha256:")
		if len(id) > 12 {
			id = id[:12]
		}
		arch = d.arch[id]
	}
	line1 := c.Image
	if arch != "" {
		line1 += " · " + arch
	}
	short := c.ID
	if len(short) > 12 {
		short = short[:12]
	}
	line2 := "id " + short + " · " + strings.ToLower(c.Status)
	if in != nil && in.HostConfig.RestartPolicy.Name != "" && in.HostConfig.RestartPolicy.Name != "no" {
		line2 += " · restart " + in.HostConfig.RestartPolicy.Name
	}
	u.text(px, y+48, 18, flintext.Small, cMuted, line1, pw)
	u.text(px, y+66, 18, flintext.Small, cMuted, line2, pw)
	// buttons, wrapping
	by := y + 94.0
	bx := px
	type b struct {
		icon, label, act string
		primary, danger  bool
	}
	var bs []b
	switch c.State {
	case "running":
		bs = []b{{"term", "Exec", "exec:" + c.ID, true, false}, {"logs", "Logs", "logs:" + c.ID, false, false},
			{"restart", "Restart", "restart:" + c.ID, false, false}, {"stop", "Stop", "stop:" + c.ID, false, false}}
	case "paused":
		bs = []b{{"play", "Resume", "unpause:" + c.ID, true, false}, {"logs", "Logs", "logs:" + c.ID, false, false},
			{"stop", "Stop", "stop:" + c.ID, false, false}}
	default:
		bs = []b{{"play", "Start", "start:" + c.ID, true, false}, {"logs", "Logs", "logs:" + c.ID, false, false},
			{"restart", "Restart", "restart:" + c.ID, false, false}}
	}
	bs = append(bs, b{"trash", "Delete", "delete:" + c.ID, false, true})
	for _, bt := range bs {
		bw := u.tbtnW(bt.icon, bt.label)
		if bx+bw > px+pw && bx > px {
			bx = px
			by += 36
		}
		u.tbtn(bx, by, bt.icon, bt.label, bt.primary, bt.danger, bt.act)
		bx += bw + 6
	}
	// tabs
	ty := by + 44
	nEnv, nPorts, nMounts := "", "", ""
	var ports []portMap
	if in != nil {
		ports = portList(in)
		nEnv, nPorts, nMounts = fmt.Sprint(len(in.Config.Env)), fmt.Sprint(len(ports)), fmt.Sprint(len(in.Mounts))
	}
	tabs := []struct{ key, label, n string }{{"env", "Environment", nEnv}, {"ports", "Ports", nPorts},
		{"mounts", "Mounts", nMounts}, {"logs", "Logs", ""}, {"inspect", "Inspect", ""}}
	tx := x + 8
	for _, t := range tabs {
		lw := u.textW(flintext.Small, t.label) + 20
		if t.n != "" {
			lw += u.textW(flintext.Small, " "+t.n)
		}
		if tx+lw > x+w-8 {
			break
		}
		on := d.dtab == t.key
		if !on && u.over(tx, ty, lw, 36) {
			u.rrect(tx, ty+4, lw, 28, 5, cHover)
		}
		c1 := cMuted
		if on {
			c1 = cFg
			u.p.Rect(tx, ty+34, lw, 2, cAccent)
		}
		tw := u.text(tx+10, ty, 36, flintext.Small, c1, t.label, 0)
		if t.n != "" {
			u.text(tx+10+tw, ty, 36, flintext.Small, cDim, " "+t.n, 0)
		}
		u.hit(tx, ty, lw, 36, "dtab:"+t.key)
		tx += lw + 2
	}
	u.hline(x+1, ty+36, w-1)
	cy := ty + 37
	foot := 30.0
	ch := h - cy - foot
	note := "Read from docker inspect: no shell is started in the container."
	switch d.dtab {
	case "ports":
		d.detailPorts(u, x, cy, w, ch, ports)
	case "mounts":
		d.detailMounts(u, x, cy, w, ch, in)
	case "logs":
		note = "docker logs --tail 300 · Follow opens a terminal tab"
		d.detailLines(u, x, cy, w, ch, d.clogs[c.ID], c.ID, []hitem{
			btnItem(u, "refresh", "Refresh", "reload:"+c.ID, false, false),
			btnItem(u, "term", "Follow in terminal", "follow:"+c.ID, false, false)})
	case "inspect":
		note = "docker inspect " + c.Names
		d.detailLines(u, x, cy, w, ch, d.cinspect[c.ID], c.ID, []hitem{
			btnItem(u, "refresh", "Refresh", "reload:"+c.ID, false, false),
			btnItem(u, "ext", "Open as file", "openfile:"+c.ID, false, false)})
	default:
		d.detailEnv(u, x, cy, w, ch, in)
	}
	u.hline(x+1, h-foot, w-1)
	u.text(px, h-foot, foot, flintext.Small, cDim, note, pw)
}

func (d *dockerExt) detailEnv(u *ui, x, y, w, h float64, in *inspected) {
	if in == nil {
		u.text(x+16, y+12, 24, flintext.Small, cMuted, "Reading…", 0)
		return
	}
	env := append([]string(nil), in.Config.Env...)
	sort.Strings(env)
	all := strings.Join(env, "\n")
	u.searchbox(x+16, y+10, w-32-btnBox-6, "env", "Filter variables")
	u.iconBtn(x+w-16-btnBox, y+11, "copy", cMuted, "copy:"+all)
	q := lower(d.inputs["env"])
	var rows []string
	for _, e := range env {
		if q == "" || strings.Contains(lower(e), q) {
			rows = append(rows, e)
		}
	}
	ly := y + 50
	lh := h - 50
	const rh = 34.0
	off := d.scrolled("detail", x, ly, w, lh, float64(len(rows))*rh)
	u.clip(x, ly, w, lh)
	keyW := (w - 32) * 0.36
	if keyW > 170 {
		keyW = 170
	}
	for i := int(off / rh); i < len(rows); i++ {
		ry := ly + float64(i)*rh - off
		if ry > ly+lh {
			break
		}
		k, v, _ := strings.Cut(rows[i], "=")
		secret := secretKey.MatchString(k)
		shown := v
		masked := false
		if secret && !d.reveal[k] {
			shown, masked = strings.Repeat("•", min(16, max(6, len([]rune(v))))), true
		} else if !d.reveal[k] && urlPass.MatchString(v) {
			shown, masked = urlPass.ReplaceAllString(v, "${1}••••••${3}"), true
		}
		if u.over(x, ry, w, rh) {
			u.p.Rect(x+1, ry, w-1, rh, cHover)
		}
		u.hline(x+16, ry+rh-1, w-32)
		u.text(x+16, ry, rh, flintext.Small, cAccent, k, keyW-8)
		btns := 1.0
		if secret || masked || d.reveal[k] {
			btns = 2
		}
		u.text(x+16+keyW, ry, rh, flintext.Small, cFg, shown, w-32-keyW-btns*btnBox-4)
		bx := x + w - 12 - btnBox
		u.iconBtn(bx, ry+3, "copy", cMuted, "copy:"+v)
		if btns == 2 {
			icon := "eye"
			if d.reveal[k] {
				icon = "eyeoff"
			}
			u.iconBtn(bx-btnBox, ry+3, icon, cMuted, "reveal:"+k)
		}
	}
	if len(rows) == 0 {
		u.text(x+16, ly+8, 24, flintext.Small, cMuted, "No variables", 0)
	}
	u.unclip()
	scrollbar(u, x+w-6, ly, lh, float64(len(rows))*rh, off)
}

func (d *dockerExt) detailPorts(u *ui, x, y, w, h float64, ports []portMap) {
	ly := y + 6
	if len(ports) == 0 {
		u.text(x+16, ly+8, 24, flintext.Small, cMuted, "No ports", 0)
		return
	}
	for _, p := range ports {
		if ly > y+h-rowH {
			break
		}
		if p.HostPort == "" {
			u.icon("cloud", x+16, ly+13, 14, cMuted)
			u.text(x+38, ly, rowH, flintext.Normal, cMuted, p.Container, 0)
			u.text(x+38+u.textW(flintext.Normal, p.Container)+12, ly, rowH, flintext.Small, cDim, "not published", 0)
		} else {
			host := p.HostIP
			if host == "" || host == "0.0.0.0" || host == "::" {
				host = "localhost"
			}
			url := "http://" + host + ":" + p.HostPort
			u.icon("cloud", x+16, ly+13, 14, cAccent)
			tw := u.text(x+38, ly, rowH, flintext.Normal, cAccent, host+":"+p.HostPort, 0)
			u.text(x+38+tw+12, ly, rowH, flintext.Small, cMuted, "→ "+p.Container, 0)
			u.iconBtn(x+w-16-btnBox, ly+6, "ext", cMuted, "url:"+url)
			u.iconBtn(x+w-16-2*btnBox, ly+6, "copy", cMuted, "copy:"+url)
		}
		u.hline(x+16, ly+rowH-1, w-32)
		ly += rowH
	}
}

func (d *dockerExt) detailMounts(u *ui, x, y, w, h float64, in *inspected) {
	ly := y + 6
	if in == nil || len(in.Mounts) == 0 {
		u.text(x+16, ly+8, 24, flintext.Small, cMuted, "No mounts", 0)
		return
	}
	home := os.Getenv("FLINT_HOME")
	const rh = 52.0
	for _, m := range in.Mounts {
		if ly > y+h-rh {
			break
		}
		src := m.Source
		if m.Type == "volume" && m.Name != "" {
			src = shortName(m.Name)
		}
		src = strings.TrimPrefix(src, "/host_mnt")
		if home != "" && strings.HasPrefix(src, home) {
			src = "~" + src[len(home):]
		}
		mode := "ro"
		if m.RW {
			mode = "rw"
		}
		icon := "folder"
		if m.Type == "volume" {
			icon = "db"
		}
		u.icon(icon, x+16, ly+9, 14, cMuted)
		u.text(x+38, ly+4, 22, flintext.Normal, cFg, m.Destination, w-38-16-40)
		u.chip(x+w-16-u.textW(flintext.Small, mode)-14, ly+5, mode, cMuted)
		u.text(x+38, ly+26, 20, flintext.Small, cMuted, "← "+src+" · "+m.Type, w-38-16)
		u.hline(x+16, ly+rh-1, w-32)
		ly += rh
	}
}

func (d *dockerExt) detailLines(u *ui, x, y, w, h float64, lines []string, id string, items []hitem) {
	bx := x + 16
	for _, it := range items {
		it.draw(bx, y+10)
		bx += it.w + 6
	}
	ly := y + 50
	lh := h - 54
	if lines == nil {
		u.text(x+16, ly+4, 24, flintext.Small, cMuted, "Reading…", 0)
		return
	}
	m := u.metric(flintext.Mono)
	rh := m.LineHeight
	if rh <= 0 {
		rh = 18
	}
	off := d.scrolled("detail", x, ly, w, lh, float64(len(lines))*rh+8)
	u.rrect(x+12, ly-4, w-24, lh+8, 6, cChip)
	u.clip(x+12, ly-4, w-24, lh+8)
	for i := int(off / rh); i < len(lines); i++ {
		ry := ly + float64(i)*rh - off
		if ry > ly+lh {
			break
		}
		c := cFg
		l := lower(lines[i])
		if strings.Contains(l, "error") || strings.Contains(l, "fatal") || strings.Contains(l, "panic") {
			c = cErr
		} else if strings.Contains(l, "warn") {
			c = cWarn
		}
		u.text(x+20, ry, rh, flintext.Mono, c, lines[i], w-44)
	}
	if len(lines) == 0 {
		u.text(x+20, ly, rh, flintext.Small, cMuted, "(nothing)", 0)
	}
	u.unclip()
	scrollbar(u, x+w-18, ly, lh, float64(len(lines))*rh+8, off)
}

// ---------------- Images ----------------

func imageRef(im image) string {
	if im.Repository == "<none>" {
		return im.ID
	}
	return im.Repository + ":" + im.Tag
}

func (d *dockerExt) imageUsers(im image) int {
	if n, err := strconv.Atoi(im.Containers); err == nil {
		return n
	}
	n := 0
	for _, c := range d.conts {
		if c.Image == imageRef(im) || (im.Tag == "latest" && c.Image == im.Repository) || strings.HasPrefix(c.Image, im.ID) {
			n++
		}
	}
	return n
}

func (d *dockerExt) drawImages(u *ui, w, h float64) {
	var total float64
	seen := map[string]bool{}
	unused, dangling := 0, 0
	for _, im := range d.imgs {
		if !seen[im.ID] {
			seen[im.ID] = true
			total += parseSize(im.Size)
		}
		if im.Repository == "<none>" {
			dangling++
		}
		if d.imageUsers(im) == 0 {
			unused++
		}
	}
	sub := fmt.Sprintf("%d images · %s in all (layers shared between them count once each) · %d unused · %d dangling", len(d.imgs), sizeText(total), unused, dangling)
	y := d.header(u, 0, w, "Images", sub, []hitem{
		searchItem(u, "i", "Filter by repository or tag", 230),
		segItem(u, "i", []string{"All", "In use", "Unused", "Dangling"}, d.seg["i"]),
		btnItem(u, "trash", "Prune dangling", "prune:images", false, false),
	})
	q := lower(d.inputs["i"])
	var list []image
	for _, im := range d.imgs {
		used := d.imageUsers(im)
		switch d.seg["i"] {
		case "In use":
			if used == 0 {
				continue
			}
		case "Unused":
			if used != 0 {
				continue
			}
		case "Dangling":
			if im.Repository != "<none>" {
				continue
			}
		}
		if q != "" && !strings.Contains(lower(im.Repository+":"+im.Tag+" "+im.ID), q) {
			continue
		}
		list = append(list, im)
	}
	x, tw := 14.0, w-28
	cols := []col{{"REPOSITORY", 0, false}, {"TAG", 150, false}, {"IMAGE ID", 120, false}, {"ARCH", 200, false},
		{"CREATED", 130, false}, {"SIZE", 90, true}, {"USED BY", 120, false}, {"", 3*btnBox + 8, true}}
	drop := func(name string) {
		for i, c := range cols {
			if c.title == name {
				cols = append(cols[:i], cols[i+1:]...)
				return
			}
		}
	}
	if tw < 1100 {
		drop("IMAGE ID")
	}
	if tw < 960 {
		drop("USED BY")
	}
	if tw < 820 {
		drop("CREATED")
	}
	if tw < 680 {
		drop("ARCH")
	}
	idx := map[string]int{}
	for i, c := range cols {
		idx[c.title] = i
	}
	xs, ws := layoutCols(cols, x, tw)
	d.tableHead(u, cols, xs, ws, x, y, tw)
	by, bh := y+headH, h-y-headH-8
	if len(list) == 0 {
		msg := "No images"
		if q != "" || d.seg["i"] != "All" {
			msg = "No images match"
		}
		d.emptyText(u, x-pad+10, by, tw, msg)
		return
	}
	off := d.scrolled("i", x, by, tw, bh, float64(len(list))*rowH)
	u.clip(x, by, tw, bh)
	host := hostArch()
	for i := int(off / rowH); i < len(list); i++ {
		ry := by + float64(i)*rowH - off
		if ry > by+bh {
			break
		}
		im := list[i]
		none := im.Repository == "<none>"
		if u.over(x, ry, tw, rowH) {
			u.p.Rect(x, ry, tw, rowH, cHover)
		}
		u.hline(x, ry+rowH-1, tw)
		rc := cFg
		if none {
			rc = cDim
		}
		u.icon("layers", xs[0]+10, ry+12, 15, cMuted)
		u.text(xs[0]+33, ry, rowH, flintext.Normal, rc, shortRepo(im.Repository), ws[0]-38)
		tagC := cAccent
		if none {
			tagC = cDim
		}
		u.chip(xs[1]+10, ry+10, u.fit(flintext.Small, im.Tag, ws[1]-34), tagC)
		if i2, ok := idx["IMAGE ID"]; ok {
			u.text(xs[i2]+10, ry, rowH, flintext.Small, cMuted, im.ID, ws[i2]-14)
		}
		if i2, ok := idx["ARCH"]; ok && im.Arch != "" {
			ac := cMuted
			emulated := !strings.HasSuffix(im.Arch, "/"+host) && !strings.Contains(im.Arch, "/"+host+"/")
			if emulated {
				ac = cWarn
			}
			cw := u.chip(xs[i2]+10, ry+10, im.Arch, ac)
			if emulated && ws[i2] > cw+90 {
				u.text(xs[i2]+10+cw+8, ry, rowH, flintext.Small, cWarn, "emulated", 0)
			}
		}
		if i2, ok := idx["CREATED"]; ok {
			u.text(xs[i2]+10, ry, rowH, flintext.Small, cMuted, ago(im.CreatedAt, im.CreatedSince), ws[i2]-14)
		}
		if i2, ok := idx["SIZE"]; ok {
			u.textR(xs[i2]+ws[i2]-10, ry, rowH, flintext.Normal, cFg, im.Size)
		}
		if i2, ok := idx["USED BY"]; ok {
			n := d.imageUsers(im)
			if n == 0 {
				u.text(xs[i2]+10, ry, rowH, flintext.Small, cDim, "unused", 0)
			} else {
				s := fmt.Sprintf("%d container", n)
				if n > 1 {
					s += "s"
				}
				u.text(xs[i2]+10, ry, rowH, flintext.Small, cFg, s, 0)
			}
		}
		ref := imageRef(im)
		bx := x + tw - 4 - btnBox
		bY := ry + (rowH-btnBox)/2
		u.iconBtn(bx, bY, "trash", cErr, "rmi:"+ref)
		if !none {
			u.iconBtn(bx-btnBox, bY, "down", cMuted, "pull:"+ref)
			u.iconBtn(bx-2*btnBox, bY, "play", cMuted, "run:"+ref)
		}
	}
	u.unclip()
	scrollbar(u, x+tw-5, by, bh, float64(len(list))*rowH, off)
}

// ---------------- Volumes ----------------

func (d *dockerExt) volUsed(v volume) []string {
	if us := d.volUsers[v.Name]; len(us) > 0 {
		return us
	}
	if e, ok := d.volx[v.Name]; ok {
		if n, err := strconv.Atoi(e.Links); err == nil && n > 0 {
			return []string{fmt.Sprintf("%d container", n)}
		}
	}
	return nil
}

func (d *dockerExt) drawVolumes(u *ui, w, h float64) {
	var total float64
	unused, anon := 0, 0
	for _, v := range d.vols {
		total += parseSize(d.volx[v.Name].Size)
		if len(d.volUsed(v)) == 0 {
			unused++
			if isAnon(v.Name) {
				anon++
			}
		}
	}
	sizeT := sizeText(total)
	if len(d.volx) == 0 {
		sizeT = "measuring…"
	}
	sub := fmt.Sprintf("%d volumes · %s · %d unused (%d anonymous)", len(d.vols), sizeT, unused, anon)
	y := d.header(u, 0, w, "Volumes", sub, []hitem{
		searchItem(u, "v", "Filter volumes", 200),
		segItem(u, "v", []string{"All", "In use", "Unused"}, d.seg["v"]),
		btnItem(u, "trash", "Prune unused", "prune:volumes", false, false),
	})
	// the warning
	u.rrect(pad, y, w-2*pad, 38, 8, flintext.Color("#e2c47e55"))
	u.rrect(pad+1, y+1, w-2*pad-2, 36, 7, cBg)
	u.rrect(pad+1, y+1, w-2*pad-2, 36, 7, flintext.Color("#e2c47e14"))
	u.icon("warn", pad+14, y+11, 16, cWarn)
	u.text(pad+40, y, 38, flintext.Small, cWarn, "Deleting a volume deletes its data. flint asks before each delete and logs the command.", w-2*pad-54)
	y += 50
	q := lower(d.inputs["v"])
	var list []volume
	for _, v := range d.vols {
		used := len(d.volUsed(v)) > 0
		switch d.seg["v"] {
		case "In use":
			if !used {
				continue
			}
		case "Unused":
			if used {
				continue
			}
		}
		if q != "" && !strings.Contains(lower(v.Name), q) {
			continue
		}
		list = append(list, v)
	}
	x, tw := 14.0, w-28
	cols := []col{{"NAME", 0, false}, {"DRIVER", 100, false}, {"USED BY", 220, false}, {"SIZE", 100, true},
		{"CREATED", 150, false}, {"", 2*btnBox + 8, true}}
	if tw < 800 {
		cols = append(cols[:4], cols[5])
	}
	if tw < 640 {
		cols = append(cols[:1], cols[2:]...)
	}
	idx := map[string]int{}
	for i, c := range cols {
		idx[c.title] = i
	}
	xs, ws := layoutCols(cols, x, tw)
	d.tableHead(u, cols, xs, ws, x, y, tw)
	by, bh := y+headH, h-y-headH-8
	if len(list) == 0 {
		d.emptyText(u, x-pad+10, by, tw, "No volumes")
		return
	}
	off := d.scrolled("v", x, by, tw, bh, float64(len(list))*rowH)
	u.clip(x, by, tw, bh)
	for i := int(off / rowH); i < len(list); i++ {
		ry := by + float64(i)*rowH - off
		if ry > by+bh {
			break
		}
		v := list[i]
		anonV := isAnon(v.Name)
		if u.over(x, ry, tw, rowH) {
			u.p.Rect(x, ry, tw, rowH, cHover)
		}
		u.hline(x, ry+rowH-1, tw)
		u.icon("db", xs[0]+10, ry+12, 15, cMuted)
		if anonV {
			nw := u.text(xs[0]+33, ry, rowH, flintext.Normal, cMuted, shortName(v.Name), ws[0]-38)
			if ws[0] > nw+130 {
				u.chip(xs[0]+33+nw+8, ry+10, "anonymous", cDim)
			}
		} else {
			u.text(xs[0]+33, ry, rowH, flintext.Normal, cFg, v.Name, ws[0]-38)
		}
		if i2, ok := idx["DRIVER"]; ok {
			u.text(xs[i2]+10, ry, rowH, flintext.Small, cMuted, v.Driver, ws[i2]-14)
		}
		if i2, ok := idx["USED BY"]; ok {
			us := d.volUsed(v)
			if len(us) == 0 {
				u.text(xs[i2]+10, ry, rowH, flintext.Small, cDim, "unused", 0)
			} else {
				u.icon("box", xs[i2]+10, ry+13, 14, cMuted)
				u.text(xs[i2]+30, ry, rowH, flintext.Small, cFg, strings.Join(us, ", "), ws[i2]-34)
			}
		}
		e := d.volx[v.Name]
		if i2, ok := idx["SIZE"]; ok {
			s := e.Size
			if s == "" {
				s = "—"
			}
			u.textR(xs[i2]+ws[i2]-10, ry, rowH, flintext.Normal, cFg, s)
		}
		if i2, ok := idx["CREATED"]; ok {
			u.text(xs[i2]+10, ry, rowH, flintext.Small, cMuted, e.Created, ws[i2]-14)
		}
		bx := x + tw - 4 - btnBox
		bY := ry + (rowH-btnBox)/2
		u.iconBtn(bx, bY, "trash", cErr, "vrm:"+v.Name)
		u.iconBtn(bx-btnBox, bY, "eye", cMuted, "vinspect:"+v.Name)
	}
	u.unclip()
	scrollbar(u, x+tw-5, by, bh, float64(len(list))*rowH, off)
}

// ---------------- Docker Hub ----------------

// wrap: s in at most n lines of maxw
func (u *ui) wrap(size, s string, maxw float64, n int) []string {
	adv := u.metric(size).Advance
	if adv <= 0 {
		return nil
	}
	per := int(maxw / adv)
	if per < 4 {
		return nil
	}
	var lines []string
	cur := ""
	for _, word := range strings.Fields(s) {
		if cur == "" {
			cur = word
		} else if len([]rune(cur))+1+len([]rune(word)) <= per {
			cur += " " + word
		} else {
			lines = append(lines, cur)
			cur = word
		}
		if len(lines) == n {
			break
		}
	}
	if len(lines) < n && cur != "" {
		lines = append(lines, cur)
	}
	if len(lines) == n && strings.Join(lines, " ") != strings.Join(strings.Fields(s), " ") {
		r := []rune(lines[n-1])
		if len(r) >= per {
			r = r[:per-1]
		}
		lines[n-1] = strings.TrimRight(string(r), " .,;:") + "…"
	}
	for i := range lines {
		lines[i] = u.fit(size, lines[i], maxw)
	}
	return lines
}

func (d *dockerExt) hubSorted() []hubRepo {
	list := append([]hubRepo(nil), d.hubList...)
	switch d.seg["hubsort"] {
	case "Stars":
		sort.SliceStable(list, func(i, j int) bool { return list[i].Stars > list[j].Stars })
	case "Name":
		sort.SliceStable(list, func(i, j int) bool { return list[i].Name < list[j].Name })
	default:
		sort.SliceStable(list, func(i, j int) bool { return list[i].Pulls > list[j].Pulls })
	}
	return list
}

func (d *dockerExt) drawHub(u *ui, w, h float64) {
	dw := 0.0
	if d.selHub != "" {
		dw = 480
		if w < 1100 {
			dw = w * 0.44
		}
		if dw < 360 {
			dw = 360
		}
		if w-dw < 360 {
			dw = w
		}
	}
	aw := w - dw
	if aw > 0 {
		src := d.seg["hubsrc"]
		if src == "" {
			src = "Official"
		}
		sub := fmt.Sprintf("%d official images, most pulled first · public registry, no sign-in", len(d.hubList))
		if t := d.hub.Total(); t > len(d.hubList) && len(d.hubList) > 0 {
			sub = fmt.Sprintf("%d of %d official images (Docker Hub lists %d without sign-in; search finds the rest) · most pulled first", len(d.hubList), t, len(d.hubList))
		}
		if d.hubQuery != "" {
			sub = fmt.Sprintf("%d results for “%s” · official images first", len(d.hubList), d.hubQuery)
		}
		if d.hubBusy {
			sub = "Asking Docker Hub…"
		}
		y := d.header(u, 0, aw, "Docker Hub", sub, []hitem{
			segItem(u, "hubsrc", []string{"Official", "All"}, src),
			segItem(u, "hubsort", []string{"Pulls", "Stars", "Name"}, d.seg["hubsort"]),
		})
		sw := aw - 2*pad
		if sw > 640 {
			sw = 640
		}
		u.searchbox(pad, y, sw, "hub", "Search Docker Hub (e.g. postgres, bitnami/redis) and press Return")
		y += 46
		gx, gw := pad, aw-2*pad
		gh := h - y - 8
		if d.hubErr != "" && len(d.hubList) == 0 {
			u.text(gx, y+8, 24, flintext.Normal, cErr, d.hubErr, gw)
		} else if len(d.hubList) == 0 && !d.hubBusy {
			msg := "Nothing found"
			if src == "All" && d.hubQuery == "" {
				msg = "Type a name above and press Return to search all of Docker Hub"
			}
			u.text(gx, y+8, 24, flintext.Normal, cMuted, msg, gw)
		}
		list := d.hubSorted()
		colsN := int((gw + 12) / (300 + 12))
		if colsN < 1 {
			colsN = 1
		}
		cw := (gw - 12*float64(colsN-1)) / float64(colsN)
		const ch, gap = 112.0, 12.0
		rows := (len(list) + colsN - 1) / colsN
		off := d.scrolled("hub", gx, y, gw, gh, float64(rows)*(ch+gap))
		u.clip(gx-2, y, gw+4, gh)
		for i, r := range list {
			row, colI := i/colsN, i%colsN
			cy := y + float64(row)*(ch+gap) - off
			if cy+ch < y {
				continue
			}
			if cy > y+gh {
				break
			}
			cx := gx + float64(colI)*(cw+gap)
			sel := r.Name == d.selHub
			bd, bg := cBorder, cPanel
			if sel {
				bd, bg = cActiveB, cActive
			}
			u.rrect(cx, cy, cw, ch, 9, bd)
			u.rrect(cx+1, cy+1, cw-2, ch-2, 8, cBg)
			u.rrect(cx+1, cy+1, cw-2, ch-2, 8, bg)
			if !sel && u.over(cx, cy, cw, ch) {
				u.rrect(cx+1, cy+1, cw-2, ch-2, 8, cHover)
			}
			u.hit(cx, cy, cw, ch, "hubsel:"+r.Name)
			u.icon("layers", cx+14, cy+14, 16, cAccent)
			chipW := 0.0
			if r.Official {
				chipW = u.textW(flintext.Small, "official") + 14 + 8
			}
			nw := u.text(cx+38, cy+12, 20, flintext.Normal, cFg, r.Name, cw-38-chipW-btnBox-20)
			if r.Official {
				u.chip(cx+38+nw+8, cy+12, "official", cWarn)
			}
			u.iconBtn(cx+cw-10-btnBox, cy+8, "down", cMuted, "pull:"+r.Name)
			for k, line := range u.wrap(flintext.Small, r.Description, cw-28, 2) {
				u.text(cx+14, cy+40+float64(k)*17, 17, flintext.Small, cMuted, line, 0)
			}
			u.icon("star", cx+14, cy+ch-26, 12, cWarn)
			sx := cx + 30 + u.text(cx+30, cy+ch-30, 20, flintext.Small, cMuted, countText(int64(r.Stars)), 0) + 16
			u.icon("down", sx, cy+ch-26, 12, cMuted)
			u.text(sx+16, cy+ch-30, 20, flintext.Small, cMuted, countText(r.Pulls)+" pulls", 0)
		}
		u.unclip()
		scrollbar(u, gx+gw-3, y, gh, float64(rows)*(ch+gap), off)
	}
	if d.selHub != "" {
		d.hubDetail(u, w-dw, 0, dw, h)
	}
}

func (d *dockerExt) hubDetail(u *ui, x, y, w, h float64) {
	u.p.Rect(x, y, w, h, cShade)
	u.vline(x, y, h)
	var r hubRepo
	for _, x := range d.hubList {
		if x.Name == d.selHub {
			r = x
		}
	}
	if r.Name == "" {
		r.Name = d.selHub
	}
	px, pw := x+16, w-32
	u.icon("layers", px, y+20, 18, cAccent)
	nw := u.text(px+28, y+14, 28, flintext.Large, cFg, r.Name, pw-28-120)
	if r.Official {
		u.chip(px+28+nw+10, y+18, "official", cWarn)
	}
	u.iconBtn(x+w-16-btnBox, y+14, "x", cMuted, "hubclose:")
	u.iconBtn(x+w-16-2*btnBox, y+14, "ext", cMuted, "hubopen:"+r.Name)
	ly := y + 50
	for _, line := range u.wrap(flintext.Small, r.Description, pw, 3) {
		u.text(px, ly, 17, flintext.Small, cMuted, line, 0)
		ly += 17
	}
	u.icon("star", px, ly+5, 12, cWarn)
	sx := px + 16 + u.text(px+16, ly+2, 18, flintext.Small, cMuted, countText(int64(r.Stars)), 0) + 14
	u.icon("down", sx, ly+5, 12, cMuted)
	u.text(sx+16, ly+2, 18, flintext.Small, cMuted, countText(r.Pulls)+" pulls", pw-(sx+16-px))
	ly += 28
	cmd := "docker pull " + r.Name + ":latest"
	u.rrect(px, ly, pw, 34, 6, cBorder)
	u.rrect(px+1, ly+1, pw-2, 32, 5, cBg)
	u.text(px+10, ly, 34, flintext.Mono, cDim, "$", 0)
	u.text(px+26, ly, 34, flintext.Mono, cFg, cmd, pw-26-btnBox-10)
	u.iconBtn(px+pw-4-btnBox, ly+3, "copy", cMuted, "copy:"+cmd)
	ly += 44
	bw := u.tbtn(px, ly, "down", "Pull latest", true, false, "pull:"+r.Name+":latest")
	u.tbtn(px+bw+6, ly, "play", "Run in a terminal", false, false, "run:"+r.Name)
	ly += 46
	u.text(px, ly, 30, flintext.Small, cMuted, "TAGS", 0)
	fw := 200.0
	if fw > pw-60 {
		fw = pw - 60
	}
	u.searchbox(x+w-16-fw, ly, fw, "tags", "Filter tags")
	ly += 40
	if d.hubTagsFor != r.Name || d.hubTags == nil {
		msg := "Reading tags…"
		if d.hubTagsErr != "" {
			msg = d.hubTagsErr
		}
		u.text(px, ly, 24, flintext.Small, cMuted, msg, pw)
		return
	}
	q := lower(d.inputs["tags"])
	var tags []hubTag
	for _, t := range d.hubTags {
		if q == "" || strings.Contains(lower(t.Name), q) {
			tags = append(tags, t)
		}
	}
	tx, tw := x+6, w-12
	cols := []col{{"TAG", 150, false}, {"ARCH", 0, false}, {"SIZE", 76, true}, {"UPDATED", 112, false}, {"", btnBox + 8, true}}
	if tw < 440 {
		cols = append(cols[:3], cols[4])
	}
	xs, ws := layoutCols(cols, tx, tw)
	d.tableHead(u, cols, xs, ws, tx, ly, tw)
	by := ly + headH
	bh := h - by - 8
	off := d.scrolled("tags", tx, by, tw, bh, float64(len(tags))*rowH)
	u.clip(tx, by, tw, bh)
	host := hostArch()
	for i := int(off / rowH); i < len(tags); i++ {
		ry := by + float64(i)*rowH - off
		if ry > by+bh {
			break
		}
		t := tags[i]
		if u.over(tx, ry, tw, rowH) {
			u.p.Rect(tx, ry, tw, rowH, cHover)
		}
		u.hline(tx, ry+rowH-1, tw)
		u.text(xs[0]+10, ry, rowH, flintext.Normal, cAccent, t.Name, ws[0]-14)
		ax := xs[1] + 10
		archs := append([]string(nil), t.Archs...)
		sort.SliceStable(archs, func(i, j int) bool { return archs[i] == host && archs[j] != host })
		for k, a := range archs {
			c := cMuted
			if a == host {
				c = cOK
			}
			aw := u.textW(flintext.Small, a) + 14
			rest := len(archs) - k
			if ax+aw > xs[1]+ws[1]-34 && rest > 1 {
				u.chip(ax, ry+10, fmt.Sprintf("+%d", rest), cMuted)
				break
			}
			u.chip(ax, ry+10, a, c)
			ax += aw + 4
		}
		u.textR(xs[2]+ws[2]-10, ry, rowH, flintext.Small, cMuted, bytesText(t.Size))
		if len(cols) == 5 {
			u.text(xs[3]+10, ry, rowH, flintext.Small, cMuted, updatedAgo(t.Updated), ws[3]-14)
		}
		u.iconBtn(tx+tw-4-btnBox, ry+6, "down", cMuted, "pull:"+r.Name+":"+t.Name)
	}
	u.unclip()
	scrollbar(u, tx+tw-5, by, bh, float64(len(tags))*rowH, off)
}

// ---------------- Command Log ----------------

type logEntry struct {
	when, status, took, ctx, cmd, err string
	today                             bool
}

var logRe = regexp.MustCompile(`^(\d{4}-\d\d-\d\d) (\d\d:\d\d:\d\d)  (\S+)\s+(\S+)  (?:\[([^\]]*)\]  )?(.*)$`)

// logEntries: the log file's last 64 kB, newest first, read again when the file changes
func (d *dockerExt) logEntries() []logEntry {
	if d.log == nil || d.log.path == "" {
		return nil
	}
	st, err := os.Stat(d.log.path)
	if err != nil {
		return nil
	}
	if st.Size() == d.logSize && st.ModTime().Equal(d.logMod) {
		return d.logCache
	}
	f, err := os.Open(d.log.path)
	if err != nil {
		return nil
	}
	defer f.Close()
	const tail = 64 << 10
	start := st.Size() - tail
	if start < 0 {
		start = 0
	}
	buf := make([]byte, st.Size()-start)
	f.ReadAt(buf, start)
	lines := strings.Split(string(buf), "\n")
	if start > 0 && len(lines) > 0 {
		lines = lines[1:]
	}
	today := time.Now().Format("2006-01-02")
	var out []logEntry
	for _, l := range lines {
		if strings.HasPrefix(l, "        ") && len(out) > 0 {
			out[len(out)-1].err = strings.TrimSpace(l)
			continue
		}
		m := logRe.FindStringSubmatch(l)
		if m == nil {
			continue
		}
		when := m[2]
		if m[1] != today {
			when = m[1][5:] + " " + m[2][:5]
		}
		out = append(out, logEntry{when: when, status: m[3], took: m[4], ctx: m[5], cmd: m[6], today: m[1] == today})
	}
	for i, j := 0, len(out)-1; i < j; i, j = i+1, j-1 {
		out[i], out[j] = out[j], out[i]
	}
	d.logCache, d.logSize, d.logMod = out, st.Size(), st.ModTime()
	return out
}

func (d *dockerExt) drawLog(u *ui, w, h float64) {
	all := d.logEntries()
	todayN, failN := 0, 0
	for _, e := range all {
		if e.today {
			todayN++
			if e.status == "FAIL" {
				failN++
			}
		}
	}
	y := d.header(u, 0, w, "Command Log", "every docker and colima command you caused · TERM: started in a terminal tab · the 4 s refresh's reads are not listed",
		[]hitem{
			searchItem(u, "log", "Filter commands", 200),
			segItem(u, "log", []string{"All", "OK", "Failed", "Terminal"}, d.seg["log"]),
			btnItem(u, "ext", "Open log file", "logfile:", false, false),
		})
	path := d.log.path
	if home := os.Getenv("FLINT_HOME"); home != "" && strings.HasPrefix(path, home) {
		path = "~" + path[len(home):]
	}
	u.icon("file", pad, y+3, 13, cMuted)
	u.text(pad+20, y, 20, flintext.Small, cMuted, fmt.Sprintf("%s · today %d commands · %d failed", path, todayN, failN), w-2*pad-20)
	y += 30
	q := lower(d.inputs["log"])
	var list []logEntry
	for _, e := range all {
		switch d.seg["log"] {
		case "OK":
			if e.status != "OK" {
				continue
			}
		case "Failed":
			if e.status != "FAIL" {
				continue
			}
		case "Terminal":
			if e.status != "TERM" {
				continue
			}
		}
		if q != "" && !strings.Contains(lower(e.cmd+" "+e.ctx+" "+e.err), q) {
			continue
		}
		list = append(list, e)
	}
	bx, bw := pad, w-2*pad
	boxH := h - y - 16
	u.rrect(bx, y, bw, boxH, 8, cBorder)
	u.rrect(bx+1, y+1, bw-2, boxH-2, 7, cBg)
	cols := []col{{"TIME", 100, false}, {"STATUS", 76, false}, {"TOOK", 76, true}, {"COMMAND", 0, false},
		{"CONTEXT", 140, false}, {"", btnBox + 8, true}}
	if bw < 700 {
		cols = append(cols[:4], cols[5])
	}
	xs, ws := layoutCols(cols, bx+1, bw-2)
	u.p.Rect(bx+1, y+1, bw-2, headH-1, cShade)
	d.tableHead(u, cols, xs, ws, bx+1, y, bw-2)
	by := y + headH
	bh := boxH - headH - 2
	if len(list) == 0 {
		u.text(bx+16, by+10, 24, flintext.Small, cMuted, "No commands yet", 0)
		return
	}
	heights := make([]float64, len(list))
	total := 0.0
	for i, e := range list {
		heights[i] = 38
		if e.err != "" {
			heights[i] += 22
		}
		total += heights[i]
	}
	off := d.scrolled("log", bx, by, bw, bh, total)
	u.clip(bx+1, by, bw-2, bh)
	ry := by - off
	for i, e := range list {
		rh := heights[i]
		if ry+rh < by {
			ry += rh
			continue
		}
		if ry > by+bh {
			break
		}
		if e.status == "FAIL" {
			u.p.Rect(bx+1, ry, bw-2, rh, cDanger)
		} else if u.over(bx, ry, bw, rh) {
			u.p.Rect(bx+1, ry, bw-2, rh, cHover)
		}
		u.hline(bx+1, ry+rh-1, bw-2)
		u.text(xs[0]+10, ry, 38, flintext.Small, cMuted, e.when, ws[0]-12)
		sc := cOK
		switch e.status {
		case "FAIL":
			sc = cErr
		case "TERM":
			sc = cAccent
		}
		u.chip(xs[1]+10, ry+9, e.status, sc)
		took := e.took
		if took == "-" {
			took = "—"
		}
		u.textR(xs[2]+ws[2]-10, ry, 38, flintext.Small, cMuted, took)
		dw := u.text(xs[3]+10, ry, 38, flintext.Normal, cDim, "$ ", 0)
		u.text(xs[3]+10+dw, ry, 38, flintext.Normal, cFg, e.cmd, ws[3]-dw-14)
		if len(cols) == 6 {
			u.text(xs[4]+10, ry, 38, flintext.Small, cDim, e.ctx, ws[4]-14)
		}
		u.iconBtn(bx+bw-6-btnBox, ry+5, "copy", cMuted, "copy:"+e.cmd)
		if e.err != "" {
			u.text(xs[3]+10, ry+34, 20, flintext.Small, cErr, e.err, bx+bw-xs[3]-30)
		}
		ry += rh
	}
	u.unclip()
	scrollbar(u, bx+bw-6, by, bh, total, off)
}

// folded: a project the user folded stays folded, one opened stays open; untouched, a project
// with nothing running starts folded
func (d *dockerExt) folded(project string, running int) bool {
	if v, ok := d.collapsed[project]; ok {
		return v
	}
	return running == 0
}
