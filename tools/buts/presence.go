package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// Agent presence, mirroring GitButler's `but-agent-presence` layout:
//   <root>/leases/<session>.json  Lease
//   <root>/acks/<session>.json    Ack
//   <root>/apps/<pid>.json        AppBeat
// A running app acknowledges the leases of the projects it has open and keeps a beat of its own,
// so agents can tell it is there. `buts` plays that role for its repository.

const (
	presenceLeaseTTL   = 10 * 60 * 1000
	presenceActiveWin  = 45 * 1000
	presenceBeatStale  = 5 * 60 * 1000
	presenceAckRewrite = 10 * 1000
)

type presenceLease struct {
	Session   string `json:"session"`
	Agent     string `json:"agent"`
	Project   string `json:"project"`
	Cwd       string `json:"cwd"`
	Pid       *int   `json:"pid,omitempty"`
	Tty       string `json:"tty,omitempty"`
	StartedAt int64  `json:"started_at"`
	SeenAt    int64  `json:"seen_at"`

	root string // where this lease was read from
}

func (l presenceLease) active(now int64) bool {
	return now-l.SeenAt <= presenceActiveWin
}

type presenceAck struct {
	Session string `json:"session"`
	AppPid  int    `json:"app_pid"`
	At      int64  `json:"at"`
}

type presenceBeat struct {
	Pid       int      `json:"pid"`
	Projects  []string `json:"projects"`
	UpdatedAt int64    `json:"updated_at"`
}

// presenceRoots lists the presence directories this machine uses, dev and release alike.
func presenceRoots() []string {
	if dir := strings.TrimSpace(os.Getenv("BUT_AGENT_PRESENCE_DIR")); dir != "" {
		return []string{strings.TrimRight(dir, "/")}
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return nil
	}
	ids := []string{"com.gitbutler.app", "com.gitbutler.app.dev", "com.gitbutler.app.nightly"}
	var base []string
	switch runtime.GOOS {
	case "darwin":
		base = []string{filepath.Join(home, "Library/Application Support")}
	case "windows":
		base = []string{filepath.Join(home, "AppData/Roaming")}
	default:
		xdg := os.Getenv("XDG_DATA_HOME")
		if xdg == "" {
			xdg = filepath.Join(home, ".local/share")
		}
		base = []string{xdg}
	}
	var roots []string
	for _, b := range base {
		for _, id := range ids {
			roots = append(roots, filepath.Join(b, id, "agent-presence"))
		}
	}
	var existing []string
	for _, r := range roots {
		if st, err := os.Stat(r); err == nil && st.IsDir() {
			existing = append(existing, r)
		}
	}
	return existing
}

func canonicalPath(p string) string {
	if p == "" {
		return ""
	}
	if resolved, err := filepath.EvalSymlinks(p); err == nil {
		return resolved
	}
	return filepath.Clean(p)
}

func samePresencePath(a, b string) bool {
	return a != "" && b != "" && canonicalPath(a) == canonicalPath(b)
}

func pidAlive(pid int) bool {
	if pid <= 0 {
		return false
	}
	err := syscall.Kill(pid, 0)
	return err == nil || err == syscall.EPERM
}

func readJSONFile(path string, v any) bool {
	data, err := os.ReadFile(path)
	if err != nil {
		return false
	}
	return json.Unmarshal(data, v) == nil
}

func writeJSONFile(dir, name string, v any) error {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	data, err := json.Marshal(v)
	if err != nil {
		return err
	}
	tmp := filepath.Join(dir, fmt.Sprintf(".%s.%d.tmp", name, os.Getpid()))
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, filepath.Join(dir, name))
}

func presenceFileName(session string) string {
	bytes := []byte(session)
	var stem []byte
	for _, b := range bytes {
		if len(stem) >= 64 {
			break
		}
		safe := (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9') || b == '-' || b == '_'
		if safe {
			stem = append(stem, b)
		} else {
			stem = append(stem, '-')
		}
	}
	if len(stem) == 0 {
		stem = []byte("_")
	}
	// Match the Rust side's FNV-1a 64 name so acks land on the file `but` looks for.
	var hash uint64 = 0xcbf29ce484222325
	for _, b := range bytes {
		hash ^= uint64(b)
		hash *= 0x100000001b3
	}
	return fmt.Sprintf("%s-%016x.json", stem, hash)
}

// collectPresence reads the live leases in the repository's scope, acknowledges them for this
// buts process, and refreshes its app beat. It returns the leases freshest first.
func collectPresence(repo string, worktrees []Worktree, now int64) []presenceLease {
	roots := presenceRoots()
	if len(roots) == 0 {
		return nil
	}
	scope := []string{repo}
	for _, wt := range worktrees {
		if wt.Path != "" {
			scope = append(scope, wt.Path)
		}
	}
	inScope := func(project string) bool {
		for _, s := range scope {
			if samePresencePath(project, s) {
				return true
			}
		}
		return false
	}
	var scoped []presenceLease
	activeRoots := map[string]bool{}
	for _, root := range roots {
		appsDir := filepath.Join(root, "apps")
		if beats, err := os.ReadDir(appsDir); err == nil {
			for _, b := range beats {
				if b.IsDir() || !strings.HasSuffix(b.Name(), ".json") || strings.HasPrefix(b.Name(), ".") {
					continue
				}
				var beat presenceBeat
				path := filepath.Join(appsDir, b.Name())
				if readJSONFile(path, &beat) && !pidAlive(beat.Pid) {
					_ = os.Remove(path)
				}
			}
		}
		leasesDir := filepath.Join(root, "leases")
		entries, err := os.ReadDir(leasesDir)
		if err != nil {
			continue
		}
		for _, entry := range entries {
			if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".json") || strings.HasPrefix(entry.Name(), ".") {
				continue
			}
			var lease presenceLease
			if !readJSONFile(filepath.Join(leasesDir, entry.Name()), &lease) {
				continue
			}
			if lease.Session == "" || lease.Project == "" {
				continue
			}
			if now-lease.SeenAt > presenceLeaseTTL {
				continue
			}
			if lease.Pid != nil && !pidAlive(*lease.Pid) {
				continue
			}
			if !inScope(lease.Project) {
				continue
			}
			lease.root = root
			scoped = append(scoped, lease)
			activeRoots[root] = true
		}
	}
	pid := os.Getpid()
	for root := range activeRoots {
		beat := presenceBeat{Pid: pid, Projects: []string{repo}, UpdatedAt: now}
		_ = writeJSONFile(filepath.Join(root, "apps"), jsonBeatName(pid), beat)
		for _, lease := range scoped {
			if lease.root != root {
				continue
			}
			name := presenceFileName(lease.Session)
			ackPath := filepath.Join(root, "acks", name)
			var existing presenceAck
			if readJSONFile(ackPath, &existing) && existing.AppPid == pid && now-existing.At < presenceAckRewrite {
				continue
			}
			_ = writeJSONFile(filepath.Join(root, "acks"), name, presenceAck{Session: lease.Session, AppPid: pid, At: now})
		}
	}
	sort.SliceStable(scoped, func(i, j int) bool {
		if scoped[i].SeenAt != scoped[j].SeenAt {
			return scoped[i].SeenAt > scoped[j].SeenAt
		}
		return scoped[i].Session < scoped[j].Session
	})
	// Deduplicate by session across channel roots.
	seen := map[string]bool{}
	out := scoped[:0]
	for _, l := range scoped {
		if seen[l.Session] {
			continue
		}
		seen[l.Session] = true
		out = append(out, l)
	}
	return out
}

func jsonBeatName(pid int) string {
	return strconv.Itoa(pid) + ".json"
}

// removePresenceBeats clears this buts process's app beat on exit.
func removePresenceBeats() {
	pid := os.Getpid()
	name := jsonBeatName(pid)
	for _, root := range presenceRoots() {
		_ = os.Remove(filepath.Join(root, "apps", name))
	}
}

func formatAgo(ageMs int64) string {
	age := ageMs
	if age < 0 {
		age = 0
	}
	switch {
	case age < 1000:
		return "just now"
	case age < 60_000:
		return strconv.FormatInt(age/1000, 10) + "s ago"
	case age < 3_600_000:
		return strconv.FormatInt(age/60_000, 10) + "m ago"
	case age < 86_400_000:
		return strconv.FormatInt(age/3_600_000, 10) + "h ago"
	default:
		return strconv.FormatInt(age/86_400_000, 10) + "d ago"
	}
}

func nowMs() int64 { return time.Now().UnixMilli() }
