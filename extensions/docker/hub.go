package main

// Docker Hub: the official images (library/*) by pulls, a search, and a repository's tags, from Hub's
// public v2 API (no account).

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"sync"
	"time"
)

type hubRepo struct {
	Name        string // "nginx", "bitnami/redis"
	Description string
	Stars       int
	Pulls       int64
	Official    bool
}

type hubTag struct {
	Name    string
	Size    int64
	Updated string
	Archs   []string
}

type hub struct {
	mu       sync.Mutex
	official []hubRepo
	total    int // how many official images Docker Hub has (it lists 100 without sign-in)
	fetched  time.Time
	client   *http.Client
}

func newHub() *hub { return &hub{client: &http.Client{Timeout: 15 * time.Second}} }

func (h *hub) get(u string, v any) error {
	req, _ := http.NewRequest("GET", u, nil)
	req.Header.Set("User-Agent", "flint-docker-extension")
	resp, err := h.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return fmt.Errorf("Docker Hub answered %s", resp.Status)
	}
	return json.NewDecoder(resp.Body).Decode(v)
}

// Official: every library/ repository (two pages of 100), most pulled first, kept an hour
func (h *hub) Official() ([]hubRepo, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.official != nil && time.Since(h.fetched) < time.Hour {
		return h.official, nil
	}
	var all []hubRepo
	next := "https://hub.docker.com/v2/repositories/library/?page_size=100"
	for page := 0; next != "" && page < 4; page++ {
		var r struct {
			Count   int
			Next    string
			Results []struct {
				Name        string
				Description string
				StarCount   int   `json:"star_count"`
				PullCount   int64 `json:"pull_count"`
			}
		}
		if err := h.get(next, &r); err != nil {
			if all == nil {
				return nil, err
			}
			break
		}
		for _, x := range r.Results {
			all = append(all, hubRepo{Name: x.Name, Description: x.Description, Stars: x.StarCount,
				Pulls: x.PullCount, Official: true})
		}
		next = r.Next
		if r.Count > h.total {
			h.total = r.Count
		}
	}
	sort.SliceStable(all, func(i, j int) bool { return all[i].Pulls > all[j].Pulls })
	h.official, h.fetched = all, time.Now()
	return all, nil
}

// Total: how many official images there are, as far as known
func (h *hub) Total() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.total
}

func (h *hub) Search(q string) ([]hubRepo, error) {
	var r struct {
		Results []struct {
			RepoName    string `json:"repo_name"`
			Description string `json:"short_description"`
			StarCount   int    `json:"star_count"`
			PullCount   int64  `json:"pull_count"`
			IsOfficial  bool   `json:"is_official"`
		}
	}
	u := "https://hub.docker.com/v2/search/repositories/?page_size=50&query=" + url.QueryEscape(q)
	if err := h.get(u, &r); err != nil {
		return nil, err
	}
	var out []hubRepo
	for _, x := range r.Results {
		out = append(out, hubRepo{Name: x.RepoName, Description: x.Description, Stars: x.StarCount,
			Pulls: x.PullCount, Official: x.IsOfficial})
	}
	// official ones first, then by pulls
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Official != out[j].Official {
			return out[i].Official
		}
		return out[i].Pulls > out[j].Pulls
	})
	return out, nil
}

func (h *hub) Tags(repo string) ([]hubTag, error) {
	ns, name, ok := strings.Cut(repo, "/")
	if !ok {
		ns, name = "library", repo
	}
	var r struct {
		Results []struct {
			Name        string
			FullSize    int64  `json:"full_size"`
			LastUpdated string `json:"last_updated"`
			Images      []struct{ Architecture, Variant string }
		}
	}
	u := fmt.Sprintf("https://hub.docker.com/v2/repositories/%s/%s/tags?page_size=30&ordering=last_updated",
		url.PathEscape(ns), url.PathEscape(name))
	if err := h.get(u, &r); err != nil {
		return nil, err
	}
	var out []hubTag
	for _, x := range r.Results {
		t := hubTag{Name: x.Name, Size: x.FullSize, Updated: x.LastUpdated}
		seen := map[string]bool{}
		for _, im := range x.Images {
			a := im.Architecture
			if a == "" || a == "unknown" || seen[a] {
				continue
			}
			seen[a] = true
			t.Archs = append(t.Archs, a)
		}
		out = append(out, t)
	}
	return out, nil
}

func countText(n int64) string {
	switch {
	case n >= 1e9:
		return fmt.Sprintf("%.1fB", float64(n)/1e9)
	case n >= 1e6:
		return fmt.Sprintf("%.1fM", float64(n)/1e6)
	case n >= 1e3:
		return fmt.Sprintf("%.1fK", float64(n)/1e3)
	}
	return fmt.Sprint(n)
}

func updatedAgo(s string) string {
	t, err := time.Parse(time.RFC3339Nano, s)
	if err != nil {
		return ""
	}
	return humanAgo(time.Since(t))
}
