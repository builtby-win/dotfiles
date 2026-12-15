package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var protectedBranches = map[string]bool{
	"main": true, "master": true, "develop": true, "gitbutler/workspace": true,
}

func pathWithExtras() string {
	home, _ := os.UserHomeDir()
	return strings.Join([]string{
		filepath.Join(home, ".local/bin"),
		os.Getenv("PATH"),
		"/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
	}, ":")
}

func runCmd(dir string, name string, args ...string) (string, error) {
	cmd := exec.Command(name, args...)
	cmd.Dir = dir
	cmd.Env = append(os.Environ(), "PATH="+pathWithExtras())
	var out bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &out
	err := cmd.Run()
	return strings.TrimSpace(out.String()), err
}

func resolveRepo(cwd string) string {
	if cwd == "" {
		cwd, _ = os.Getwd()
	}
	if st, err := os.Stat(cwd); err != nil || !st.IsDir() {
		return ""
	}
	out, err := runCmd(cwd, "git", "rev-parse", "--path-format=absolute", "--git-common-dir")
	if err == nil && out != "" {
		common := strings.TrimSpace(strings.Split(out, "\n")[0])
		return filepath.Dir(common)
	}
	out, err = runCmd(cwd, "git", "rev-parse", "--show-toplevel")
	if err != nil {
		return ""
	}
	return strings.TrimSpace(strings.Split(out, "\n")[0])
}

type Binding struct {
	Repo       string `json:"repo"`
	Branch     string `json:"branch"`
	SessionID  string `json:"session_id"`
	Cwd        string `json:"cwd"`
	Agent      string `json:"agent"`
	Status     string `json:"status"`
	CreatedAt  int64  `json:"created_at"`
	UpdatedAt  int64  `json:"updated_at"`
	ArchivedAt *int64 `json:"archived_at"`
	PRNumber   *int   `json:"pr_number"`
	Task       string `json:"task,omitempty"`
	LogPath    string `json:"log_path,omitempty"`
	Launcher   string `json:"launcher,omitempty"`
	PaneID     string `json:"pane_id,omitempty"`
}

type BindingsFile struct {
	Version  int       `json:"version"`
	Bindings []Binding `json:"bindings"`
}

func stateDir() string {
	if xdg := os.Getenv("XDG_STATE_HOME"); xdg != "" {
		return filepath.Join(xdg, "but-sessions")
	}
	home, _ := os.UserHomeDir()
	return filepath.Join(home, ".local", "state", "but-sessions")
}

func bindingsPath() string { return filepath.Join(stateDir(), "bindings.json") }

func loadBindings() BindingsFile {
	bf := BindingsFile{Version: 1}
	data, err := os.ReadFile(bindingsPath())
	if err == nil {
		_ = json.Unmarshal(data, &bf)
	}
	if bf.Bindings == nil {
		bf.Bindings = []Binding{}
	}
	return bf
}

func saveBindings(bf BindingsFile) error {
	if err := os.MkdirAll(stateDir(), 0o755); err != nil {
		return err
	}
	data, err := json.MarshalIndent(bf, "", "  ")
	if err != nil {
		return err
	}
	tmp := bindingsPath() + ".tmp"
	if err := os.WriteFile(tmp, append(data, '\n'), 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, bindingsPath())
}

func updateBindingMeta(repo, branch, sessionID, task, logPath, launcher, paneID string) {
	bf := loadBindings()
	changed := false
	for i := range bf.Bindings {
		b := &bf.Bindings[i]
		if b.Repo == repo && b.Branch == branch && b.SessionID == sessionID {
			if task != "" {
				b.Task = task
				changed = true
			}
			if logPath != "" {
				b.LogPath = logPath
				changed = true
			}
			if launcher != "" {
				b.Launcher = launcher
				changed = true
			}
			if paneID != "" {
				b.PaneID = paneID
				changed = true
			}
		}
	}
	if changed {
		_ = saveBindings(bf)
	}
}

func endSessionBindings(sessionID string) {
	bf := loadBindings()
	changed := false
	now := time.Now().Unix()
	for i := range bf.Bindings {
		if bf.Bindings[i].SessionID == sessionID && bf.Bindings[i].Status == "active" {
			bf.Bindings[i].Status = "ended"
			bf.Bindings[i].UpdatedAt = now
			changed = true
		}
	}
	if changed {
		_ = saveBindings(bf)
	}
}

func upsertBinding(repo, branch, sessionID, cwd, agent, status string) {
	bf := loadBindings()
	now := time.Now().Unix()
	for i := range bf.Bindings {
		b := &bf.Bindings[i]
		if b.Repo == repo && b.Branch == branch && b.SessionID == sessionID {
			b.Cwd, b.Status, b.UpdatedAt = cwd, status, now
			_ = saveBindings(bf)
			return
		}
	}
	bf.Bindings = append(bf.Bindings, Binding{
		Repo: repo, Branch: branch, SessionID: sessionID, Cwd: cwd,
		Agent: agent, Status: status, CreatedAt: now, UpdatedAt: now,
	})
	_ = saveBindings(bf)
}

func archiveBranchBindings(repo, branch string, pr *PR) int {
	bf := loadBindings()
	now := time.Now().Unix()
	count := 0
	for i := range bf.Bindings {
		b := &bf.Bindings[i]
		if b.Repo == repo && b.Branch == branch && b.Status != "archived" {
			b.Status, b.ArchivedAt = "archived", &now
			if pr != nil {
				n := pr.Number
				b.PRNumber = &n
			}
			count++
		}
	}
	if count > 0 {
		_ = saveBindings(bf)
	}
	return count
}

// --- hook -----------------------------------------------------------------

type hookPayload struct {
	HookEventName  string          `json:"hook_event_name"`
	Event          string          `json:"event"`
	SessionID      string          `json:"session_id"`
	SessionIDCamel string          `json:"sessionId"`
	Cwd            string          `json:"cwd"`
	Agent          string          `json:"agent"`
	Harness        string          `json:"harness"`
	ToolInput      json.RawMessage `json:"tool_input"`
	Input          json.RawMessage `json:"input"`
}

func commandFromPayload(p hookPayload) string {
	var raw json.RawMessage
	if len(p.ToolInput) > 0 {
		raw = p.ToolInput
	} else {
		raw = p.Input
	}
	if len(raw) == 0 {
		return ""
	}
	var s string
	if json.Unmarshal(raw, &s) == nil {
		return s
	}
	var m map[string]any
	if json.Unmarshal(raw, &m) == nil {
		for _, k := range []string{"command", "cmd"} {
			if v, ok := m[k].(string); ok {
				return v
			}
		}
	}
	return ""
}

// shellSplit is a minimal POSIX-ish tokenizer handling single/double quotes.
func shellSplit(s string) []string {
	var toks []string
	var cur strings.Builder
	inSingle, inDouble, started := false, false, false
	for i := 0; i < len(s); i++ {
		ch := s[i]
		switch {
		case ch == '\'' && !inDouble:
			inSingle = !inSingle
			started = true
		case ch == '"' && !inSingle:
			inDouble = !inDouble
			started = true
		case ch == '\\' && !inSingle && i+1 < len(s):
			i++
			cur.WriteByte(s[i])
			started = true
		case (ch == ' ' || ch == '\t') && !inSingle && !inDouble:
			if started {
				toks = append(toks, cur.String())
				cur.Reset()
				started = false
			}
		default:
			cur.WriteByte(ch)
			started = true
		}
	}
	if started {
		toks = append(toks, cur.String())
	}
	return toks
}

func extractButBranches(command string) []string {
	if !strings.Contains(command, "but") {
		return nil
	}
	var out []string
	segments := regexp.MustCompile(`&&|\|\||;|\n`).Split(command, -1)
	for _, seg := range segments {
		toks := shellSplit(strings.TrimSpace(seg))
		idx := -1
		for i, t := range toks {
			if filepath.Base(t) == "but" {
				idx = i
				break
			}
		}
		if idx < 0 || idx+1 >= len(toks) {
			continue
		}
		a := toks[idx+1:]
		if len(a) >= 2 && a[0] == "-C" {
			a = a[2:]
		}
		if len(a) == 0 {
			continue
		}
		sub, rest := a[0], a[1:]
		var cand string
		switch sub {
		case "commit", "move", "pick":
			for i, t := range rest {
				if (t == "-b" || t == "--branch") && i+1 < len(rest) {
					cand = rest[i+1]
				} else if strings.HasPrefix(t, "--branch=") {
					cand = strings.TrimPrefix(t, "--branch=")
				}
				if cand != "" {
					out = append(out, cand)
					cand = ""
				}
			}
		case "branch", "worktree", "pr":
			if len(rest) >= 2 && rest[0] == "new" {
				for _, t := range rest[1:] {
					if !strings.HasPrefix(t, "-") {
						cand = t
						break
					}
				}
			}
		case "push":
			for _, t := range rest {
				if !strings.HasPrefix(t, "-") {
					cand = t
					break
				}
			}
		}
		if cand != "" {
			out = append(out, cand)
		}
	}
	seen := map[string]bool{}
	var uniq []string
	for _, b := range out {
		if b != "" && !protectedBranches[b] && !seen[b] {
			seen[b] = true
			uniq = append(uniq, b)
		}
	}
	return uniq
}

func hookEvent(data []byte) {
	var p hookPayload
	if err := json.Unmarshal(data, &p); err != nil {
		return
	}
	sid := p.SessionID
	if sid == "" {
		sid = p.SessionIDCamel
	}
	if sid == "" {
		return
	}
	ev := p.HookEventName
	if ev == "" {
		ev = p.Event
	}
	cwd := p.Cwd
	if cwd == "" {
		cwd, _ = os.Getwd()
	}
	if ev == "SessionEnd" {
		endSessionBindings(sid)
		return
	}
	repo := resolveRepo(cwd)
	if repo == "" {
		return
	}
	agent := p.Agent
	if agent == "" {
		agent = p.Harness
	}
	if agent == "" {
		agent = "unknown"
	}
	for _, branch := range extractButBranches(commandFromPayload(p)) {
		upsertBinding(repo, branch, sid, cwd, agent, "active")
	}
}

// --- but / gh / agentlog --------------------------------------------------

type FileChange struct {
	CLIID      string `json:"cliId"`
	FilePath   string `json:"filePath"`
	ChangeType string `json:"changeType"`
}

type Commit struct {
	CLIID      string `json:"cliId"`
	CommitID   string `json:"commitId"`
	Message    string `json:"message"`
	CreatedAt  string `json:"createdAt"`
	AuthorName string `json:"authorName"`
}

type CI struct {
	Status             string   `json:"status"`
	Conclusion         string   `json:"conclusion"`
	FailingCheckTitles []string `json:"failingCheckTitles"`
	PassingCheckTitles []string `json:"passingCheckTitles"`
	PendingCheckTitles []string `json:"pendingCheckTitles"`
}

type ButBranch struct {
	CLIID           string   `json:"cliId"`
	Name            string   `json:"name"`
	Commits         []Commit `json:"commits"`
	UpstreamCommits []Commit `json:"upstreamCommits"`
	BranchStatus    string   `json:"branchStatus"`
	ReviewID        string   `json:"reviewId"`
	CI              CI       `json:"ci"`
}

type Stack struct {
	CLIID           string       `json:"cliId"`
	AssignedChanges []FileChange `json:"assignedChanges"`
	Branches        []ButBranch  `json:"branches"`
}

type ButStatus struct {
	UncommittedChanges []FileChange `json:"uncommittedChanges"`
	ConflictedFiles    []string     `json:"conflictedFiles"`
	Stacks             []Stack      `json:"stacks"`
	UpstreamState      struct {
		Behind       int     `json:"behind"`
		LastFetched  string  `json:"lastFetched"`
		LatestCommit *Commit `json:"latestCommit"`
	} `json:"upstreamState"`
	MergeBase *Commit `json:"mergeBase"`
}

func loadButStatus(repo string) (ButStatus, error) {
	var st ButStatus
	out, err := runCmd(repo, "but", "-C", repo, "status", "--json")
	if err != nil {
		return st, fmt.Errorf("but status: %v", err)
	}
	if err := json.Unmarshal([]byte(out), &st); err != nil {
		return st, fmt.Errorf("but status json: %v", err)
	}
	return st, nil
}

type PR struct {
	Number      int    `json:"number"`
	HeadRefName string `json:"headRefName"`
	State       string `json:"state"`
	Title       string `json:"title"`
	URL         string `json:"url"`
	Mergeable   string `json:"mergeable"`
	HeadRefOid  string `json:"headRefOid"`
	IsDraft     bool   `json:"isDraft"`
	UpdatedAt   string `json:"updatedAt"`
}

func loadPRs(repo string) (map[string][]PR, error) {
	prs := map[string][]PR{}
	out, err := runCmd(repo, "gh", "pr", "list", "--state", "all", "--limit", "100",
		"--json", "number,headRefName,state,title,url,mergeable,headRefOid,isDraft,updatedAt")
	if err != nil {
		return prs, err
	}
	var list []PR
	if err := json.Unmarshal([]byte(out), &list); err != nil {
		return prs, err
	}
	for _, p := range list {
		prs[p.HeadRefName] = append(prs[p.HeadRefName], p)
	}
	return prs, nil
}

func bestPR(prs map[string][]PR, branch string) *PR {
	list := prs[branch]
	if len(list) == 0 {
		return nil
	}
	var best *PR
	for i := range list {
		p := &list[i]
		if best == nil || p.Number > best.Number {
			best = p
		}
	}
	for i := range list {
		p := &list[i]
		if p.State == "OPEN" {
			return p
		}
	}
	return best
}

func mergedPRForBranch(repo, branch, tip string) int {
	out, err := runCmd(repo, "gh", "pr", "list", "--head", branch, "--state", "all",
		"--json", "number,state,headRefOid")
	if err != nil {
		return 0
	}
	var list []struct {
		Number     int    `json:"number"`
		State      string `json:"state"`
		HeadRefOid string `json:"headRefOid"`
	}
	if json.Unmarshal([]byte(out), &list) != nil {
		return 0
	}
	for _, p := range list {
		if p.State == "OPEN" {
			return 0
		}
	}
	for _, p := range list {
		if p.State == "MERGED" && (tip == "" || p.HeadRefOid == tip) {
			return p.Number
		}
	}
	return 0
}

type Worktree struct {
	ID        *string `json:"id"`
	Name      string  `json:"name"`
	RefName   string  `json:"refName"`
	Path      string  `json:"path"`
	UpdatedAt *int64  `json:"updatedAtMs"`
	Archived  bool    `json:"-"`
}

func loadWorktrees(repo string) []Worktree {
	out, err := runCmd(repo, "but", "-C", repo, "worktree", "list", "--json")
	if err != nil {
		return nil
	}
	var data struct {
		Active   []Worktree `json:"active"`
		Archived []Worktree `json:"archived"`
	}
	_ = json.Unmarshal([]byte(out), &data)
	for i := range data.Archived {
		data.Archived[i].Archived = true
	}
	return append(data.Active, data.Archived...)
}

type AgentSessionTurn struct {
	TurnKey     string   `json:"turn_key"`
	TurnIndex   int      `json:"turn_index"`
	CapturedAt  string   `json:"captured_at"`
	Related     bool     `json:"related"`
	RecordCount int      `json:"record_count"`
	Previews    []string `json:"previews"`
}

type AgentSession struct {
	SessionKey       string             `json:"session_key"`
	Status           string             `json:"status"`
	UpdatedAt        string             `json:"updated_at"`
	LatestCapturedAt string             `json:"latest_captured_at"`
	TurnCount        int                `json:"turn_count"`
	RecordCount      int                `json:"record_count"`
	RelatedTurnCount int                `json:"related_turn_count"`
	Previews         []string           `json:"previews"`
	Turns            []AgentSessionTurn `json:"turns"`
}

func loadAgentlogSessions(repo, branch string, reviewNum int) []AgentSession {
	targets := [][2]string{{"branch", branch}}
	if reviewNum > 0 {
		targets = append(targets, [2]string{"review", strconv.Itoa(reviewNum)})
	}
	for _, t := range targets {
		out, err := runCmd(repo, "but", "-C", repo, "agentlog", "skim", t[0], t[1], "--json")
		if err != nil {
			continue
		}
		var rep struct {
			Sessions []AgentSession `json:"sessions"`
		}
		if json.Unmarshal([]byte(out), &rep) == nil && len(rep.Sessions) > 0 {
			return rep.Sessions
		}
	}
	return nil
}

type SessionEntry struct {
	Key      string
	Source   string // "agentlog" | "binding"
	Status   string
	Turns    int
	Records  int
	Related  int
	Updated  string
	Previews []string
	Agent    string
	Binding  *Binding
}

func reviewNumber(reviewID string) int {
	if strings.HasPrefix(reviewID, "(#") && strings.HasSuffix(reviewID, ")") {
		if n, err := strconv.Atoi(reviewID[2 : len(reviewID)-1]); err == nil {
			return n
		}
	}
	return 0
}

func fmtEpoch(ts int64) string {
	if ts == 0 {
		return "-"
	}
	return time.Unix(ts, 0).Format("01-02 15:04")
}

func fmtISO(v string) string {
	if len(v) >= 16 {
		return strings.ReplaceAll(v[:16], "T", " ")
	}
	if v == "" {
		return "-"
	}
	return v
}

func combineSessions(repo, branch string, reviewNum int, bf BindingsFile) []SessionEntry {
	var entries []SessionEntry
	seen := map[string]int{}
	for _, s := range loadAgentlogSessions(repo, branch, reviewNum) {
		upd := s.UpdatedAt
		if upd == "" {
			upd = s.LatestCapturedAt
		}
		key := s.SessionKey
		if key == "" {
			key = "?"
		}
		seen[key] = len(entries)
		entries = append(entries, SessionEntry{
			Key: key, Source: "agentlog", Status: s.Status,
			Turns: s.TurnCount, Records: s.RecordCount, Related: s.RelatedTurnCount,
			Updated: fmtISO(upd), Previews: s.Previews,
		})
	}
	for i := range bf.Bindings {
		b := &bf.Bindings[i]
		if b.Repo != repo || b.Branch != branch {
			continue
		}
		if idx, ok := seen[b.SessionID]; ok {
			entries[idx].Binding = b
			entries[idx].Agent = b.Agent
			continue
		}
		entries = append(entries, SessionEntry{
			Key: b.SessionID, Source: "binding", Status: b.Status,
			Updated: fmtEpoch(b.UpdatedAt), Agent: b.Agent, Binding: b,
		})
	}
	return entries
}

func branchTip(st ButStatus, branch string) string {
	for _, stack := range st.Stacks {
		for _, b := range stack.Branches {
			if b.Name == branch && len(b.Commits) > 0 {
				return b.Commits[0].CommitID
			}
		}
	}
	return ""
}

func archiveMerged(repo string, apply bool) {
	bf := loadBindings()
	st, _ := loadButStatus(repo)
	now := time.Now().Unix()
	changed := false
	for i := range bf.Bindings {
		e := &bf.Bindings[i]
		if e.Status == "archived" || e.Repo != repo {
			continue
		}
		if _, err := os.Stat(e.Repo); err != nil {
			continue
		}
		applied, assigned, tip := false, false, branchTip(st, e.Branch)
		for _, stack := range st.Stacks {
			for _, b := range stack.Branches {
				if b.Name == e.Branch {
					applied = true
					assigned = len(stack.AssignedChanges) > 0
				}
			}
		}
		if assigned {
			fmt.Printf("skip %s:%s: uncommitted changes assigned to stack\n", filepath.Base(repo), e.Branch)
			continue
		}
		pr := mergedPRForBranch(repo, e.Branch, tip)
		if pr == 0 {
			continue
		}
		verb := "would archive"
		if apply {
			verb = "archive"
		}
		fmt.Printf("%s %s:%s (session=%s, PR #%d)\n", verb, filepath.Base(repo), e.Branch, e.SessionID, pr)
		if apply {
			if applied {
				_, _ = runCmd(repo, "but", "-C", repo, "unapply", e.Branch)
			}
			e.Status, e.ArchivedAt = "archived", &now
			n := pr
			e.PRNumber = &n
			changed = true
		}
	}
	if changed {
		_ = saveBindings(bf)
	}
}
