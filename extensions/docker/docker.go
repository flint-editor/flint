package main

// What the view lists, read from the docker and colima command lines' JSON.

import (
	"bufio"
	"bytes"
	"encoding/json"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"
)

type container struct {
	ID, Names, Image, State, Status, Ports, RunningFor, CreatedAt string
	Labels                                                        string
}

// label: one of the container's labels ("k=v,k=v"; a piece with no = belongs to the value before)
func (c container) label(key string) string {
	val, in := "", false
	for _, part := range strings.Split(c.Labels, ",") {
		k, v, ok := strings.Cut(part, "=")
		if !ok {
			if in {
				val += "," + part
			}
			continue
		}
		if in {
			return val
		}
		if k == key {
			val, in = v, true
		}
	}
	return val
}

// project: the Compose project the container belongs to, or ""
func (c container) project() string { return c.label("com.docker.compose.project") }

type image struct {
	ID, Repository, Tag, Size, CreatedSince, CreatedAt, Containers string
	Arch                                                           string // from docker image inspect
}

type volume struct {
	Name, Driver, Mountpoint, Labels string
}

type dctx struct {
	Name, Description, DockerEndpoint, Error string
	Current                                  bool
}

type colimaProfile struct {
	Name    string `json:"name"`
	Status  string `json:"status"`
	Arch    string `json:"arch"`
	CPUs    int    `json:"cpus"`
	Memory  int64  `json:"memory"`
	Disk    int64  `json:"disk"`
	Runtime string `json:"runtime"`
}

// jsonLines decodes one JSON object a line (docker's --format '{{json .}}', colima list --json)
func jsonLines[T any](b []byte) []T {
	var out []T
	sc := bufio.NewScanner(bytes.NewReader(b))
	sc.Buffer(make([]byte, 1<<20), 1<<24)
	for sc.Scan() {
		line := bytes.TrimSpace(sc.Bytes())
		if len(line) == 0 {
			continue
		}
		var v T
		if json.Unmarshal(line, &v) == nil {
			out = append(out, v)
		}
	}
	return out
}

func (d *dockerExt) contexts() ([]dctx, error) {
	b, err := d.run(true, "docker", "context", "ls", "--format", "{{json .}}")
	if err != nil {
		return nil, err
	}
	return jsonLines[dctx](b), nil
}

func (d *dockerExt) containers() ([]container, error) {
	b, err := d.run(true, "docker", "ps", "-a", "--no-trunc=false", "--format", "{{json .}}")
	if err != nil {
		return nil, err
	}
	cs := jsonLines[container](b)
	// running first, then by name
	sort.SliceStable(cs, func(i, j int) bool {
		ri, rj := cs[i].State == "running", cs[j].State == "running"
		if ri != rj {
			return ri
		}
		return cs[i].Names < cs[j].Names
	})
	return cs, nil
}

func (d *dockerExt) images() ([]image, error) {
	b, err := d.run(true, "docker", "images", "--format", "{{json .}}")
	if err != nil {
		return nil, err
	}
	ims := jsonLines[image](b)
	// the architecture is not in the list: one inspect for all of them, remembered by id
	var ask []string
	for _, im := range ims {
		if _, ok := d.arch[im.ID]; !ok {
			ask = append(ask, im.ID)
		}
	}
	if len(ask) > 0 {
		args := append([]string{"docker", "image", "inspect", "--format", "{{.Id}} {{.Os}}/{{.Architecture}}"}, ask...)
		if out, err := d.run(true, args...); err == nil {
			for _, line := range strings.Split(string(out), "\n") {
				id, arch, ok := strings.Cut(strings.TrimSpace(line), " ")
				if !ok {
					continue
				}
				id = strings.TrimPrefix(id, "sha256:")
				if len(id) > 12 {
					id = id[:12]
				}
				d.arch[id] = arch
			}
		}
	}
	for i := range ims {
		ims[i].Arch = d.arch[ims[i].ID]
	}
	return ims, nil
}

func (d *dockerExt) volumes() ([]volume, error) {
	b, err := d.run(true, "docker", "volume", "ls", "--format", "{{json .}}")
	if err != nil {
		return nil, err
	}
	vs := jsonLines[volume](b)
	// named volumes before anonymous ones (64 hex digits)
	sort.SliceStable(vs, func(i, j int) bool {
		ai, aj := isAnon(vs[i].Name), isAnon(vs[j].Name)
		if ai != aj {
			return aj
		}
		return vs[i].Name < vs[j].Name
	})
	return vs, nil
}

func isAnon(name string) bool {
	if len(name) != 64 {
		return false
	}
	for _, c := range name {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f') {
			return false
		}
	}
	return true
}

func (d *dockerExt) colimaProfiles() []colimaProfile {
	b, err := d.run(true, "colima", "list", "--json")
	if err != nil {
		return nil
	}
	return jsonLines[colimaProfile](b)
}

// inspect: a container's environment, ports and mounts
type inspected struct {
	Config struct {
		Env []string
	}
	NetworkSettings struct {
		Ports map[string][]struct{ HostIp, HostPort string }
	}
	HostConfig struct {
		PortBindings  map[string][]struct{ HostIp, HostPort string }
		RestartPolicy struct{ Name string }
	}
	Image    string // sha256:...
	Platform string
	Mounts   []struct {
		Type, Name, Source, Destination, Mode string
		RW                                    bool
	}
	State struct {
		StartedAt string
	}
}

func (d *dockerExt) inspect(id string) (*inspected, error) { return d.inspectAs(true, id) }

// inspectAs: inspect, logged unless quiet (the refresh's own reads are quiet)
func (d *dockerExt) inspectAs(quiet bool, id string) (*inspected, error) {
	b, err := d.run(quiet, "docker", "container", "inspect", id)
	if err != nil {
		return nil, err
	}
	var v []inspected
	if err := json.Unmarshal(b, &v); err != nil || len(v) == 0 {
		return nil, fmt.Errorf("docker inspect: no data")
	}
	return &v[0], nil
}

// "2026-12-13 10:23:59 +0530 IST" -> "4 days ago"-ish, docker's own when it gives one
func ago(createdAt, since string) string {
	if since != "" {
		return since
	}
	t, err := time.Parse("2006-01-02 15:04:05 -0700 MST", createdAt)
	if err != nil {
		return createdAt
	}
	return humanAgo(time.Since(t))
}

func humanAgo(d time.Duration) string {
	switch {
	case d < time.Minute:
		return "just now"
	case d < time.Hour:
		return fmt.Sprintf("%d minutes ago", int(d.Minutes()))
	case d < 48*time.Hour:
		return fmt.Sprintf("%d hours ago", int(d.Hours()))
	case d < 60*24*time.Hour:
		return fmt.Sprintf("%d days ago", int(d.Hours()/24))
	case d < 730*24*time.Hour:
		return fmt.Sprintf("%d months ago", int(d.Hours()/24/30))
	}
	return fmt.Sprintf("%d years ago", int(d.Hours()/24/365))
}

func bytesText(n int64) string {
	const k = 1024
	switch {
	case n >= k*k*k:
		return fmt.Sprintf("%.1f GB", float64(n)/(k*k*k))
	case n >= k*k:
		return fmt.Sprintf("%.0f MB", float64(n)/(k*k))
	case n >= k:
		return fmt.Sprintf("%.0f KB", float64(n)/k)
	}
	return fmt.Sprintf("%d B", n)
}

// short ports: "0.0.0.0:8080->80/tcp, :::8080->80/tcp" -> "8080→80"
func shortPorts(p string) string {
	if p == "" {
		return ""
	}
	seen := map[string]bool{}
	var out []string
	for _, part := range strings.Split(p, ",") {
		part = strings.TrimSpace(part)
		host, cont, ok := strings.Cut(part, "->")
		var s string
		if ok {
			if i := strings.LastIndex(host, ":"); i >= 0 {
				host = host[i+1:]
			}
			s = host + "→" + strings.TrimSuffix(cont, "/tcp")
		} else {
			s = strings.TrimSuffix(part, "/tcp")
		}
		if !seen[s] {
			seen[s] = true
			out = append(out, s)
		}
	}
	return strings.Join(out, ", ")
}

// volExtra: what docker volume ls leaves out: the size and links (docker system df -v), when it was
// made (docker volume inspect)
type volExtra struct {
	Size, Links, Created string
}

// loadVolExtras: the volumes' sizes, links, ages and users, at most every 30 s unless forced
func (d *dockerExt) loadVolExtras(force bool) {
	d.mu.Lock()
	fresh := !force && time.Since(d.volxAt) < 30*time.Second && len(d.volx) > 0
	if fresh || d.volxBusy {
		d.mu.Unlock()
		return
	}
	d.volxBusy = true
	names := make([]string, 0, len(d.vols))
	for _, v := range d.vols {
		names = append(names, v.Name)
	}
	d.mu.Unlock()
	defer func() {
		d.mu.Lock()
		d.volxBusy = false
		d.mu.Unlock()
	}()
	ex := map[string]volExtra{}
	if b, err := d.run(true, "docker", "system", "df", "-v", "--format", "{{json .}}"); err == nil {
		var df struct {
			Volumes []struct{ Name, Links, Size string }
		}
		if json.Unmarshal(bytes.TrimSpace(b), &df) == nil {
			for _, v := range df.Volumes {
				ex[v.Name] = volExtra{Size: v.Size, Links: v.Links}
			}
		}
	}
	if len(names) > 0 {
		args := append([]string{"docker", "volume", "inspect", "--format", "{{.Name}}\t{{.CreatedAt}}"}, names...)
		if b, err := d.run(true, args...); err == nil {
			for _, line := range strings.Split(string(b), "\n") {
				n, at, ok := strings.Cut(strings.TrimSpace(line), "\t")
				if !ok {
					continue
				}
				e := ex[n]
				if t, err := time.Parse(time.RFC3339, at); err == nil {
					e.Created = humanAgo(time.Since(t))
				}
				ex[n] = e
			}
		}
	}
	users := map[string][]string{}
	if b, err := d.run(true, "docker", "ps", "-a", "--no-trunc", "--format", "{{.Names}}\t{{.Mounts}}"); err == nil {
		for _, line := range strings.Split(string(b), "\n") {
			n, mounts, ok := strings.Cut(strings.TrimSpace(line), "\t")
			if !ok || mounts == "" {
				continue
			}
			for _, m := range strings.Split(mounts, ",") {
				m = strings.TrimSpace(m)
				if m != "" && !strings.HasPrefix(m, "/") {
					users[m] = append(users[m], n)
				}
			}
		}
	}
	d.mu.Lock()
	d.volx, d.volUsers, d.volxAt = ex, users, time.Now()
	d.page.dirty = true
	d.mu.Unlock()
	d.redraw()
}

// parseSize: docker's "272MB", "1.12GB", "15.8kB" in bytes
func parseSize(s string) float64 {
	s = strings.TrimSpace(s)
	units := []struct {
		suf string
		mul float64
	}{{"TB", 1e12}, {"GB", 1e9}, {"MB", 1e6}, {"kB", 1e3}, {"KB", 1e3}, {"B", 1}}
	for _, u := range units {
		if strings.HasSuffix(s, u.suf) {
			v, err := strconv.ParseFloat(strings.TrimSpace(strings.TrimSuffix(s, u.suf)), 64)
			if err != nil {
				return 0
			}
			return v * u.mul
		}
	}
	return 0
}

func sizeText(b float64) string {
	switch {
	case b >= 1e9:
		return fmt.Sprintf("%.1f GB", b/1e9)
	case b >= 1e6:
		return fmt.Sprintf("%.0f MB", b/1e6)
	case b >= 1e3:
		return fmt.Sprintf("%.0f kB", b/1e3)
	}
	return fmt.Sprintf("%.0f B", b)
}

type portMap struct{ Container, HostIP, HostPort string }

// portList: a container's ports from its inspect, one entry per published port (IPv4 and IPv6
// bindings of one port are one), unpublished ones without a host port
func portList(in *inspected) []portMap {
	src := in.NetworkSettings.Ports
	if len(src) == 0 {
		src = in.HostConfig.PortBindings
	}
	var out []portMap
	seen := map[string]bool{}
	for cport, binds := range src {
		if len(binds) == 0 {
			out = append(out, portMap{Container: cport})
			continue
		}
		for _, b := range binds {
			key := cport + b.HostPort
			if seen[key] {
				continue
			}
			seen[key] = true
			out = append(out, portMap{Container: cport, HostIP: b.HostIp, HostPort: b.HostPort})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Container < out[j].Container })
	return out
}

// shortRepo: a repository without its registry host ("ghcr.io/github/x" -> "github/x"), a long path
// to its last two parts
func shortRepo(r string) string {
	parts := strings.Split(r, "/")
	if len(parts) > 1 && strings.ContainsAny(parts[0], ".:") {
		parts = parts[1:]
	}
	if len(parts) > 2 {
		parts = parts[len(parts)-2:]
	}
	return strings.Join(parts, "/")
}
