package main

// The sidebar (a picture view in the rail place): the Docker context in use and Colima's profiles in
// a card, then the five rows that open the pages, then the engine's version.

import (
	"fmt"
	"strings"

	"github.com/flint-editor/extension-protocol/go/flintext"
)

func (d *dockerExt) drawSidebar(u *ui, w, h float64) {
	u.p.Rect(0, 0, w, h, cPanel)
	x, cw := 8.0, w-16
	y := 6.0

	// the context card
	var cur dctx
	for _, c := range d.ctxs {
		if c.Current {
			cur = c
		}
	}
	cardH := 52.0
	if len(d.profiles) > 0 {
		cardH += 1 + float64(len(d.profiles))*30 + 4
	}
	u.rrect(x, y, cw, cardH, 8, cBorder)
	u.rrect(x+1, y+1, cw-2, cardH-2, 7, cBg)
	// the context: a click switches it
	if u.over(x+1, y+1, cw-40, 50) {
		u.rrect(x+1, y+1, cw-2, 50, 7, cHover)
	}
	dc := cOK
	if d.derr != "" {
		dc = cErr
	} else if !d.loaded {
		dc = cMuted
	}
	u.dot(x+12, y+16, dc)
	name := d.current
	if name == "" {
		name = "no context"
	}
	u.text(x+28, y+8, 18, flintext.Normal, cFg, name, cw-28-58)
	desc := cur.Description
	if desc == "" {
		desc = "Docker context"
	}
	if strings.HasPrefix(desc, "Current DOCKER_HOST") {
		desc = "DOCKER_HOST"
	}
	u.text(x+28, y+27, 16, flintext.Small, cMuted, desc, cw-28-58)
	u.icon("chev", x+cw-50, y+19, 14, cMuted)
	u.hit(x+1, y+1, cw-40, 50, "ctx")
	u.iconBtn(x+cw-32, y+12, "refresh", cMuted, "refresh")
	cy := y + 52
	if len(d.profiles) > 0 {
		u.hline(x+10, cy, cw-20)
		cy += 3
		for _, pr := range d.profiles {
			run := strings.EqualFold(pr.Status, "running")
			c := cMuted
			if run {
				c = cOK
			}
			u.dot(x+12, cy+11, c)
			label := "colima · " + strings.ToLower(pr.Status)
			if pr.Name != "default" {
				label = "colima " + pr.Name + " · " + strings.ToLower(pr.Status)
			}
			bl, act, icon := "Start", "colima:start:"+pr.Name, "play"
			if run {
				bl, act, icon = "Stop", "colima:stop:"+pr.Name, "stop"
			}
			bw := u.textW(flintext.Small, bl) + 30
			u.text(x+28, cy, 30, flintext.Small, cMuted, label, cw-28-bw-14)
			bx := x + cw - 10 - bw
			if u.over(bx, cy+4, bw, 22) {
				u.rrect(bx, cy+4, bw, 22, 5, cHover)
			}
			u.rrect(bx, cy+4, bw, 22, 5, cChip)
			u.icon(icon, bx+8, cy+10, 10, cFg)
			u.text(bx+22, cy+4, 22, flintext.Small, cFg, bl, 0)
			u.hit(bx, cy+4, bw, 22, act)
			cy += 30
		}
	}
	y += cardH + 10

	// the five rows
	running, paused := 0, 0
	for _, c := range d.conts {
		switch c.State {
		case "running":
			running++
		case "paused":
			paused++
		}
	}
	type row struct{ key, label, icon, badge string }
	rows := []row{
		{"containers", "Containers", "box", fmt.Sprintf("%d / %d", running, len(d.conts))},
		{"images", "Images", "layers", fmt.Sprint(len(d.imgs))},
		{"volumes", "Volumes", "db", fmt.Sprint(len(d.vols))},
		{"hub", "Docker Hub", "cloud", ""},
		{"log", "Command Log", "list", ""},
	}
	if !d.loaded {
		rows[0].badge, rows[1].badge, rows[2].badge = "", "", ""
	}
	for _, r := range rows {
		lit := d.page.view != 0 && d.pageName == r.key
		if lit {
			u.rrect(x, y, cw, 34, 7, cActiveB)
			u.rrect(x+1, y+1, cw-2, 32, 6, cPanel)
			u.rrect(x+1, y+1, cw-2, 32, 6, cActive)
		} else if u.over(x, y, cw, 34) {
			u.rrect(x, y, cw, 34, 7, cHover)
		}
		ic := cMuted
		if lit {
			ic = cAccent
		}
		u.icon(r.icon, x+10, y+8, 17, ic)
		bw := 0.0
		if r.badge != "" {
			bw = u.badge(x+cw-8, y, 34, r.badge) + 8
		}
		u.text(x+37, y, 34, flintext.Normal, cFg, r.label, cw-37-bw-8)
		u.hit(x, y, cw, 34, "page:"+r.key)
		y += 36
	}

	// the engine, at the bottom when there is room
	fy := h - 44
	if fy < y+8 {
		fy = y + 8
	}
	line1 := "Docker engine not reachable"
	c1 := cErr
	if d.engine != "" {
		line1, c1 = "Docker "+d.engine+" · engine reachable", cMuted
	} else if !d.loaded {
		line1, c1 = "Reading Docker…", cMuted
	}
	u.text(16, fy, 16, flintext.Small, c1, line1, w-24)
	sub := "refreshes every 4 s while shown"
	if d.derr != "" {
		sub = d.derr
	}
	u.text(16, fy+17, 16, flintext.Small, cDim, sub, w-24)
}
