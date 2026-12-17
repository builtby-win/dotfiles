package main

import (
	"crypto/rand"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"

	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
)

type branchRow struct {
	Branch   ButBranch
	StackIdx int
	Assigned bool
}

type model struct {
	repo string

	status    ButStatus
	statusErr string
	prs       map[string][]PR
	prsErr    string
	worktrees []Worktree
	bindings  BindingsFile
	branches  []branchRow

	branchIdx        int
	selLine          int
	cursorOnBranch   bool
	leftScroll       int
	selectedName     string
	sessions         []SessionEntry
	sessionsByBranch map[string][]SessionEntry
	sessionIdx       int
	presence         []presenceLease
	focus            string
	lastPRFetch      time.Time

	width, height int
	ready         bool
	mode          string // normal | input | confirm | detail | help
	pendingG      bool
	message       string
	messageErr    bool
	refreshing    bool
	busy          bool
	lastUpdated   time.Time

	promptLabel   string
	promptValue   string
	promptCursor  int
	promptSubmit  func(string) tea.Cmd
	promptVimMode string
	promptPending string
	promptReg     string
	promptUndo    []promptSnapshot
	promptRedo    []promptSnapshot

	confirmText   string
	confirmAction func() tea.Cmd

	detailTitle  string
	detailLines  []string
	detailScroll int
}

type promptSnapshot struct {
	value  string
	cursor int
}

type tickMsg time.Time

type leftLine struct {
	plain      string
	styled     string
	selectable bool
	kind       string
	key        string
	branch     int
	branchName string
}

type loadedMsg struct {
	status           ButStatus
	statusErr        string
	prs              map[string][]PR
	prsErr           string
	prsFetched       bool
	worktrees        []Worktree
	bindings         BindingsFile
	sessionsByBranch map[string][]SessionEntry
	presence         []presenceLease
}

type actionDoneMsg struct {
	title   string
	output  string
	message string
	err     bool
	reload  bool
}

func newModel(repo string) model {
	return model{
		repo:             repo,
		prs:              map[string][]PR{},
		sessionsByBranch: map[string][]SessionEntry{},
		focus:            "branches",
		mode:             "normal",
		message:          "loading…",
		bindings:         loadBindings(),
		refreshing:       true,
		selLine:          -1,
	}
}

func tickCmd() tea.Cmd {
	return tea.Tick(5*time.Second, func(t time.Time) tea.Msg { return tickMsg(t) })
}

func findBranchRow(st ButStatus, name string) (ButBranch, bool) {
	for _, stack := range st.Stacks {
		for _, b := range stack.Branches {
			if b.Name == name {
				return b, true
			}
		}
	}
	return ButBranch{}, false
}

func loadCmd(repo string, fetchPRs bool, cachedPRs map[string][]PR) tea.Cmd {
	return func() tea.Msg {
		msg := loadedMsg{
			prs:              cachedPRs,
			bindings:         loadBindings(),
			sessionsByBranch: map[string][]SessionEntry{},
		}
		if msg.prs == nil {
			msg.prs = map[string][]PR{}
		}
		st, err := loadButStatus(repo)
		msg.status = st
		if err != nil {
			msg.statusErr = err.Error()
		}
		if fetchPRs {
			if prs, perr := loadPRs(repo); perr == nil {
				msg.prs = prs
				msg.prsFetched = true
			} else {
				msg.prsErr = perr.Error()
			}
		}
		msg.worktrees = loadWorktrees(repo)
		msg.presence = collectPresence(repo, msg.worktrees, nowMs())
		for _, stack := range st.Stacks {
			for _, b := range stack.Branches {
				msg.sessionsByBranch[b.Name] = combineSessions(repo, b.Name, reviewNumber(b.ReviewID), msg.bindings)
			}
		}
		return msg
	}
}

func actionCmd(repo, title, okMsg string, args ...string) tea.Cmd {
	return func() tea.Msg {
		out, err := runCmd(repo, args[0], args[1:]...)
		msg := actionDoneMsg{title: title, output: out, message: okMsg, reload: true}
		if err != nil {
			msg.err = true
			msg.message = okMsg + " — failed"
			if strings.TrimSpace(out) == "" {
				msg.output = err.Error()
			}
		}
		return msg
	}
}

func cleanupOutput(repo, name string, pr *PR, merged bool) []string {
	var outs []string
	for _, wt := range loadWorktrees(repo) {
		if wt.RefName != "refs/heads/"+name {
			continue
		}
		arg := wt.Name
		if arg == "" {
			arg = wt.Path
		}
		if arg == "" {
			continue
		}
		if wt.Path != "" {
			dirty, _ := runCmd(wt.Path, "git", "status", "--porcelain")
			if strings.TrimSpace(dirty) != "" {
				outs = append(outs, fmt.Sprintf("skip worktree %s: uncommitted changes", arg))
				continue
			}
		}
		out, err := runCmd(repo, "but", "-C", repo, "worktree", "remove", arg)
		outs = append(outs, fmt.Sprintf("$ but worktree remove %s\n%s", arg, strings.TrimSpace(out)))
		if err != nil {
			outs[len(outs)-1] += "\n" + err.Error()
		}
	}
	if merged {
		out, err := runCmd(repo, "but", "-C", repo, "pull")
		outs = append(outs, fmt.Sprintf("$ but -C %s pull\n%s", repo, strings.TrimSpace(out)))
		if err != nil {
			outs[len(outs)-1] += "\n" + err.Error()
		}
		if st, serr := loadButStatus(repo); serr == nil {
			if _, stillApplied := findBranchRow(st, name); stillApplied {
				out2, err2 := runCmd(repo, "but", "-C", repo, "unapply", name)
				outs = append(outs, fmt.Sprintf("$ but -C %s unapply %s\n%s", repo, name, strings.TrimSpace(out2)))
				if err2 != nil {
					outs[len(outs)-1] += "\n" + err2.Error()
				}
			}
		}
	} else {
		out, err := runCmd(repo, "but", "-C", repo, "unapply", name)
		outs = append(outs, fmt.Sprintf("$ but -C %s unapply %s\n%s", repo, name, strings.TrimSpace(out)))
		if err != nil {
			outs[len(outs)-1] += "\n" + err.Error()
		}
	}
	if n := archiveBranchBindings(repo, name, pr); n > 0 {
		outs = append(outs, fmt.Sprintf("archived %d session binding(s) for %s", n, name))
	}
	return outs
}

func cleanupCmd(repo, name string, pr *PR, merged bool) tea.Cmd {
	return func() tea.Msg {
		return actionDoneMsg{
			title: "cleanup " + name, output: strings.Join(cleanupOutput(repo, name, pr, merged), "\n\n"),
			message: "cleanup done: " + name, reload: true,
		}
	}
}

func mergePRAndCleanupCmd(repo, name string, pr *PR, number int) tea.Cmd {
	return func() tea.Msg {
		out, err := runCmd(repo, "gh", "pr", "merge", strconv.Itoa(number), "--squash", "--delete-branch")
		if err != nil {
			if strings.TrimSpace(out) == "" {
				out = err.Error()
			}
			return actionDoneMsg{title: fmt.Sprintf("gh pr merge #%d", number), output: out, message: fmt.Sprintf("merge PR #%d failed", number), err: true, reload: true}
		}
		outs := []string{fmt.Sprintf("$ gh pr merge %d --squash --delete-branch\n%s", number, strings.TrimSpace(out))}
		outs = append(outs, cleanupOutput(repo, name, pr, true)...)
		return actionDoneMsg{
			title: fmt.Sprintf("merge PR #%d", number), output: strings.Join(outs, "\n\n"),
			message: fmt.Sprintf("merged PR #%d and cleaned up %s", number, name), reload: true,
		}
	}
}

func mergeLocalAndCleanupCmd(repo, name string, pr *PR) tea.Cmd {
	return func() tea.Msg {
		out, err := runCmd(repo, "but", "-C", repo, "merge", name, "--yes")
		if err != nil {
			if strings.TrimSpace(out) == "" {
				out = err.Error()
			}
			return actionDoneMsg{title: "but merge " + name, output: out, message: "merge " + name + " failed", err: true, reload: true}
		}
		outs := []string{fmt.Sprintf("$ but -C %s merge %s --yes\n%s", repo, name, strings.TrimSpace(out))}
		outs = append(outs, cleanupOutput(repo, name, pr, true)...)
		return actionDoneMsg{
			title: "merge " + name, output: strings.Join(outs, "\n\n"),
			message: "merged and cleaned up " + name, reload: true,
		}
	}
}

func pruneMergedBranches(repo string) ([]string, int) {
	prs, err := loadPRs(repo)
	if err != nil {
		return nil, 0
	}
	st, err := loadButStatus(repo)
	if err != nil {
		return nil, 0
	}
	var outs []string
	cleaned := 0
	for _, stack := range st.Stacks {
		for _, b := range stack.Branches {
			pr := bestPR(prs, b.Name)
			if pr == nil || pr.State != "MERGED" {
				continue
			}
			outs = append(outs, cleanupOutput(repo, b.Name, pr, false)...)
			cleaned++
		}
	}
	return outs, cleaned
}

func (m model) Init() tea.Cmd {
	return tea.Batch(loadCmd(m.repo, true, nil), tickCmd())
}

func (m model) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	switch msg := msg.(type) {
	case tea.WindowSizeMsg:
		m.width, m.height = msg.Width, msg.Height
		m.ready = true
		if m.width >= minW && m.height >= minH && len(m.branches) > 0 {
			lines := m.buildLeftLines(max(1, m.leftPaneWidth()-2))
			if len(lines) > 0 {
				valid := m.selLine >= 0 && m.selLine < len(lines) && lines[m.selLine].selectable
				if !valid {
					target := -1
					for i, l := range lines {
						if l.selectable && l.kind == "branch" {
							target = i
							break
						}
					}
					if target < 0 {
						for i, l := range lines {
							if l.selectable {
								target = i
								break
							}
						}
					}
					if target >= 0 {
						m.setCursorLine(lines, target)
						m.leftScroll = max(0, target-3)
					}
				}
				m.ensureLeftCursorVisible(lines)
			}
		}
		return m, nil
	case tickMsg:
		cmds := []tea.Cmd{tickCmd()}
		if m.mode == "normal" && !m.refreshing && !m.busy {
			m.refreshing = true
			fetchPRs := m.lastPRFetch.IsZero() || time.Since(m.lastPRFetch) > 30*time.Second
			cmds = append(cmds, loadCmd(m.repo, fetchPRs, m.prs))
		}
		return m, tea.Batch(cmds...)
	case loadedMsg:
		return m.applyLoaded(msg), nil
	case actionDoneMsg:
		m.busy = false
		if msg.message != "" {
			m.message = msg.message
			m.messageErr = msg.err
		}
		if msg.output != "" {
			m.mode = "detail"
			m.detailTitle = msg.title
			m.detailLines = strings.Split(msg.output, "\n")
			m.detailScroll = 0
		}
		if msg.reload {
			m.refreshing = true
			return m, loadCmd(m.repo, true, nil)
		}
		return m, nil
	case tea.KeyMsg:
		return m.handleKey(msg)
	}
	return m, nil
}

func (m model) applyLoaded(msg loadedMsg) model {
	var anchorKind, anchorKey, anchorBranch string
	if m.width > 0 {
		oldLines := m.buildLeftLines(max(1, m.leftPaneWidth()-2))
		if m.selLine >= 0 && m.selLine < len(oldLines) {
			a := oldLines[m.selLine]
			anchorKind, anchorKey, anchorBranch = a.kind, a.key, a.branchName
		}
	}

	m.status, m.statusErr = msg.status, msg.statusErr
	if msg.prsFetched {
		m.prs, m.prsErr = msg.prs, msg.prsErr
		m.lastPRFetch = time.Now()
	} else if m.prs == nil {
		m.prs = msg.prs
	}
	m.worktrees, m.bindings = msg.worktrees, msg.bindings
	m.presence = msg.presence
	m.sessionsByBranch = msg.sessionsByBranch
	if m.sessionsByBranch == nil {
		m.sessionsByBranch = map[string][]SessionEntry{}
	}

	prev := m.selectedName
	m.branches = nil
	for si, stack := range msg.status.Stacks {
		for _, b := range stack.Branches {
			m.branches = append(m.branches, branchRow{Branch: b, StackIdx: si, Assigned: len(stack.AssignedChanges) > 0})
		}
	}
	idx := -1
	if prev != "" {
		for i, br := range m.branches {
			if br.Branch.Name == prev {
				idx = i
				break
			}
		}
	}
	if idx >= 0 {
		m.branchIdx = idx
	} else if m.branchIdx >= len(m.branches) {
		m.branchIdx = max(0, len(m.branches)-1)
	}
	if len(m.branches) > 0 {
		m.selectedName = m.branches[m.branchIdx].Branch.Name
	} else {
		m.selectedName = ""
	}

	wasLoading := m.message == "loading…"
	m.refreshing = false
	m.lastUpdated = time.Now()
	if m.statusErr != "" {
		m.message, m.messageErr = m.statusErr, true
	} else if len(m.branches) == 0 {
		if wasLoading {
			m.message = "no applied branches in workspace"
		}
	} else if wasLoading {
		m.message, m.messageErr = "", false
	}

	// Restore cursor onto the same logical line, falling back to its branch
	// header, then to the first branch header. On first load this lands on the
	// first branch so PR status is immediately visible.
	if m.width > 0 {
		innerW := max(1, m.leftPaneWidth()-2)
		lines := m.buildLeftLines(innerW)
		target := -1
		if anchorKind != "" {
			for i, l := range lines {
				if l.selectable && l.kind == anchorKind && l.key == anchorKey {
					target = i
					break
				}
			}
		}
		if target < 0 && anchorBranch != "" {
			for i, l := range lines {
				if l.selectable && l.kind == "branch" && l.key == anchorBranch {
					target = i
					break
				}
			}
		}
		if target < 0 {
			for i, l := range lines {
				if l.selectable && l.kind == "branch" {
					target = i
					break
				}
			}
		}
		if target < 0 {
			for i, l := range lines {
				if l.selectable {
					target = i
					break
				}
			}
		}
		if target >= 0 {
			m.setCursorLine(lines, target)
			if anchorKind == "" {
				m.leftScroll = max(0, target-3)
			}
			m.ensureLeftCursorVisible(lines)
		} else {
			m.selLine = -1
			m.cursorOnBranch = false
			m.sessions = nil
			m.focus = "branches"
		}
	}
	m.clampSession()
	return m
}

func (m *model) clampSession() {
	if m.sessionIdx >= len(m.sessions) {
		m.sessionIdx = max(0, len(m.sessions)-1)
	}
	if m.sessionIdx < 0 {
		m.sessionIdx = 0
	}
}

const (
	minW        = 30
	minH        = 8
	narrowBelow = 90
)

func (m model) narrow() bool { return m.width > 0 && m.width < narrowBelow }

func (m model) leftPaneWidth() int {
	w := m.width
	if w <= 0 {
		return 60
	}
	if m.narrow() {
		return w
	}
	lw := w * 58 / 100
	if lw < 34 {
		lw = 34
	}
	if lw > w-36 {
		lw = w - 36
	}
	if lw < 20 {
		lw = w / 2
	}
	return lw
}

func (m model) bodyHeight() int {
	h := m.height - 3
	if h < 5 {
		h = 5
	}
	return h
}

func (m model) leftViewportHeight() int {
	return max(0, m.bodyHeight()-3)
}

func (m model) rightViewportHeight() int {
	return max(0, m.bodyHeight()-3)
}

func (m model) curBranch() (branchRow, bool) {
	if len(m.branches) == 0 || m.branchIdx < 0 || m.branchIdx >= len(m.branches) {
		return branchRow{}, false
	}
	return m.branches[m.branchIdx], true
}

func (m *model) confirmWith(text string, action func() tea.Cmd) {
	m.mode = "confirm"
	m.confirmText = text
	m.confirmAction = action
}

func (m model) handleKey(msg tea.KeyMsg) (tea.Model, tea.Cmd) {
	key := msg.String()
	switch m.mode {
	case "agentinput":
		return m.handleAgentPromptKey(msg)
	case "input":
		m.pendingG = false
		switch msg.Type {
		case tea.KeyRunes:
			m.promptValue += string(msg.Runes)
		case tea.KeySpace:
			m.promptValue += " "
		case tea.KeyCtrlU:
			m.promptValue = ""
		case tea.KeyBackspace:
			r := []rune(m.promptValue)
			if len(r) > 0 {
				m.promptValue = string(r[:len(r)-1])
			}
		case tea.KeyEsc:
			m.mode, m.message = "normal", "cancelled"
		case tea.KeyEnter:
			m.mode = "normal"
			if m.promptSubmit != nil {
				act := m.promptSubmit
				m.promptSubmit = nil
				val := strings.TrimSpace(m.promptValue)
				cmd := act(val)
				m.busy = true
				return m, cmd
			}
		}
		return m, nil
	case "confirm":
		m.pendingG = false
		switch key {
		case "y", "Y":
			act := m.confirmAction
			m.mode, m.confirmAction = "normal", nil
			if act != nil {
				m.busy = true
				return m, act()
			}
		case "n", "N", "esc", "ctrl+c":
			m.mode, m.confirmAction = "normal", nil
			m.message, m.messageErr = "cancelled", false
		}
		return m, nil
	case "detail", "help":
		if key != "g" {
			m.pendingG = false
		}
		switch key {
		case "q", "esc", "enter":
			m.pendingG = false
			m.mode = "normal"
		case "j", "down":
			m.detailScroll++
		case "k", "up":
			if m.detailScroll > 0 {
				m.detailScroll--
			}
		case " ", "pgdown":
			m.detailScroll += max(1, m.height-6)
		case "pgup":
			m.detailScroll = max(0, m.detailScroll-max(1, m.height-6))
		case "g":
			if m.pendingG {
				m.pendingG = false
				m.detailScroll = 0
			} else {
				m.pendingG = true
			}
		case "home":
			m.detailScroll = 0
		case "G", "end":
			m.detailScroll = 1 << 30
		}
		return m, nil
	}

	if key != "g" {
		m.pendingG = false
	}
	switch key {
	case "ctrl+c", "q":
		return m, tea.Quit
	case "up", "k":
		if m.focus == "sessions" {
			if m.sessionIdx > 0 {
				m.sessionIdx--
			}
			return m, nil
		}
		m.moveLeftCursor(-1)
	case "down", "j":
		if m.focus == "sessions" {
			if m.sessionIdx+1 < len(m.sessions) {
				m.sessionIdx++
			}
			return m, nil
		}
		m.moveLeftCursor(1)
	case "g":
		if m.pendingG {
			m.pendingG = false
			m.goTop()
			return m, nil
		}
		m.pendingG = true
		return m, nil
	case "G":
		m.goBottom()
		return m, nil
	case "pgup", "ctrl+u":
		if m.focus == "sessions" {
			m.sessionIdx = max(0, m.sessionIdx-max(1, m.rightViewportHeight()-2))
		} else {
			m.moveLeftCursor(-max(1, m.leftViewportHeight()-2))
		}
	case "pgdown", "ctrl+d":
		if m.focus == "sessions" {
			m.sessionIdx = min(max(0, len(m.sessions)-1), m.sessionIdx+max(1, m.rightViewportHeight()-2))
		} else {
			m.moveLeftCursor(max(1, m.leftViewportHeight()-2))
		}
	case "tab":
		if m.focus == "sessions" {
			m.focus = "branches"
		} else if len(m.sessions) > 0 {
			m.focus = "sessions"
			m.clampSession()
		}
	case "enter":
		if m.focus == "sessions" {
			return m.showSession()
		}
		if m.cursorOnBranch {
			return m.openPR()
		}
	case "h":
		m.focus = "branches"
	case "l":
		if len(m.sessions) > 0 {
			m.focus = "sessions"
			m.clampSession()
		}
	case "p":
		return m, m.pullLatest()
	case "P":
		if !m.cursorOnBranch {
			m.message, m.messageErr = "select a branch or commit line first", false
			return m, nil
		}
		return m.createPR()
	case "m":
		if !m.cursorOnBranch {
			m.message, m.messageErr = "select a branch or commit line first", false
			return m, nil
		}
		return m.mergePR()
	case "c":
		return m.commitAllPrompt()
	case "C":
		return m.agentCommit()
	case "A":
		return m.openAgentPrompt()
	case "R":
		return m, m.resolveConflicts()
	case "x":
		if !m.cursorOnBranch {
			m.message, m.messageErr = "select a branch or commit line first", false
			return m, nil
		}
		return m.cleanup()
	case "u":
		if !m.cursorOnBranch {
			m.message, m.messageErr = "select a branch or commit line first", false
			return m, nil
		}
		return m.unapply()
	case "a":
		if !m.cursorOnBranch {
			m.message, m.messageErr = "select a branch or commit line first", false
			return m, nil
		}
		return m.archiveSessions()
	case "s":
		return m.showSession()
	case "b":
		if !m.cursorOnBranch {
			m.message, m.messageErr = "select a branch or commit line first", false
			return m, nil
		}
		return m.bindSession()
	case "o":
		if !m.cursorOnBranch {
			m.message, m.messageErr = "select a branch or commit line first", false
			return m, nil
		}
		return m.openPR()
	case "r":
		m.refreshing = true
		m.message, m.messageErr = "refreshing…", false
		return m, loadCmd(m.repo, true, nil)
	case "?":
		m.mode = "help"
		m.detailTitle = "Help"
		m.detailLines = helpLines()
		m.detailScroll = 0
	}
	return m, nil
}

func (m *model) setCursorLine(lines []leftLine, idx int) {
	if idx < 0 || idx >= len(lines) {
		return
	}
	m.selLine = idx
	l := lines[idx]
	if l.branch >= 0 && l.branch < len(m.branches) {
		if m.branchIdx != l.branch {
			m.branchIdx = l.branch
			m.sessionIdx = 0
		}
		m.cursorOnBranch = true
		m.selectedName = m.branches[l.branch].Branch.Name
		m.sessions = m.sessionsByBranch[m.selectedName]
		m.clampSession()
		if m.focus == "sessions" && len(m.sessions) == 0 {
			m.focus = "branches"
		}
	} else {
		m.cursorOnBranch = false
	}
}

func (m *model) goTop() {
	if m.focus == "sessions" {
		m.sessionIdx = 0
		return
	}
	m.moveLeftToEdge(true)
}

func (m *model) goBottom() {
	if m.focus == "sessions" {
		m.sessionIdx = max(0, len(m.sessions)-1)
		return
	}
	m.moveLeftToEdge(false)
}

func (m *model) moveLeftToEdge(top bool) {
	if m.width <= 0 {
		return
	}
	lines := m.buildLeftLines(max(1, m.leftPaneWidth()-2))
	if len(lines) == 0 {
		return
	}
	idx := -1
	if top {
		for i, l := range lines {
			if l.selectable {
				idx = i
				break
			}
		}
	} else {
		for i := len(lines) - 1; i >= 0; i-- {
			if lines[i].selectable {
				idx = i
				break
			}
		}
	}
	if idx < 0 {
		return
	}
	m.setCursorLine(lines, idx)
	if top {
		m.leftScroll = 0
	} else {
		m.ensureLeftCursorVisible(lines)
	}
}

func (m *model) moveLeftCursor(delta int) {
	if m.width <= 0 {
		return
	}
	lines := m.buildLeftLines(max(1, m.leftPaneWidth()-2))
	if len(lines) == 0 {
		return
	}
	cur := m.selLine
	if cur < 0 || cur >= len(lines) || !lines[cur].selectable {
		cur = 0
		if !lines[cur].selectable {
			cur = nextSelectableLine(lines, cur, 1)
		}
		if cur < 0 {
			return
		}
	}
	step := 1
	if delta < 0 {
		step = -1
	}
	remaining := delta
	if remaining < 0 {
		remaining = -remaining
	}
	for remaining > 0 {
		next := nextSelectableLine(lines, cur, step)
		if next < 0 {
			break
		}
		cur = next
		remaining--
	}
	m.setCursorLine(lines, cur)
	m.ensureLeftCursorVisible(lines)
}

func nextSelectableLine(lines []leftLine, from, step int) int {
	for i := from + step; i >= 0 && i < len(lines); i += step {
		if lines[i].selectable {
			return i
		}
	}
	return -1
}

func (m *model) ensureLeftCursorVisible(lines []leftLine) {
	port := m.leftViewportHeight()
	if port <= 0 || len(lines) == 0 {
		return
	}
	if m.selLine < 0 {
		m.selLine = 0
	}
	if m.selLine < m.leftScroll {
		m.leftScroll = m.selLine
	}
	if m.selLine >= m.leftScroll+port {
		m.leftScroll = m.selLine - port + 1
	}
	maxScroll := max(0, len(lines)-port)
	if m.leftScroll > maxScroll {
		m.leftScroll = maxScroll
	}
	if m.leftScroll < 0 {
		m.leftScroll = 0
	}
}

func (m model) createPR() (tea.Model, tea.Cmd) {
	br, ok := m.curBranch()
	if !ok {
		return m, nil
	}
	name := br.Branch.Name
	if pr := bestPR(m.prs, name); pr != nil {
		m.message, m.messageErr = fmt.Sprintf("%s already has PR #%d (%s)", name, pr.Number, strings.ToLower(pr.State)), false
		return m, nil
	}
	defaultTitle := ""
	if len(br.Branch.Commits) > 0 {
		defaultTitle = strings.SplitN(br.Branch.Commits[0].Message, "\n", 2)[0]
	}
	if defaultTitle == "" {
		seg := name
		if i := strings.LastIndex(seg, "/"); i >= 0 {
			seg = seg[i+1:]
		}
		defaultTitle = strings.ReplaceAll(strings.ReplaceAll(seg, "-", " "), "_", " ")
	}
	message := defaultTitle
	if len(br.Branch.Commits) > 1 {
		body := []string{"Commits:"}
		for i := len(br.Branch.Commits) - 1; i >= 0; i-- {
			body = append(body, "- "+strings.SplitN(br.Branch.Commits[i].Message, "\n", 2)[0])
		}
		message += "\n\n" + strings.Join(body, "\n")
	}
	repo := m.repo
	return m, actionCmd(repo, "but pr new "+name, "created PR for "+name, "but", "-C", repo, "pr", "new", name, "-m", message)
}

func (m model) mergePR() (tea.Model, tea.Cmd) {
	br, ok := m.curBranch()
	if !ok {
		return m, nil
	}
	name, pr, repo := br.Branch.Name, bestPR(m.prs, br.Branch.Name), m.repo
	if pr != nil && pr.State == "OPEN" {
		if strings.EqualFold(pr.Mergeable, "CONFLICTING") {
			m.message, m.messageErr = fmt.Sprintf("PR #%d has merge conflicts — press p to pull latest or R to resolve conflicts", pr.Number), false
			return m, nil
		}
		n := pr.Number
		m.confirmWith(
			fmt.Sprintf("Squash-merge PR #%d (%s), then clean up the merged branch? [y/N]", n, name),
			func() tea.Cmd {
				return mergePRAndCleanupCmd(repo, name, pr, n)
			},
		)
		return m, nil
	}
	if pr != nil && pr.State == "MERGED" {
		m.busy = true
		return m, cleanupCmd(repo, name, pr, true)
	}
	m.confirmWith(
		fmt.Sprintf("No PR. Merge %s directly onto target via `but merge`, then clean up? [y/N]", name),
		func() tea.Cmd {
			return mergeLocalAndCleanupCmd(repo, name, pr)
		},
	)
	return m, nil
}

func (m model) commitAllPrompt() (tea.Model, tea.Cmd) {
	if m.uncommittedCount() == 0 {
		m.message, m.messageErr = "no uncommitted changes to commit", false
		return m, nil
	}
	repo := m.repo
	branch := m.selectedName
	m.mode = "input"
	m.promptLabel = "commit message"
	m.promptValue = "wip: commit uncommitted changes"
	m.promptSubmit = func(msg string) tea.Cmd {
		if msg == "" {
			return func() tea.Msg { return actionDoneMsg{message: "cancelled"} }
		}
		args := []string{"but", "-C", repo, "commit"}
		if branch != "" {
			args = append(args, "-b", branch)
		}
		args = append(args, "-m", msg)
		return actionCmd(repo, "but commit", "committed uncommitted changes", args...)
	}
	return m, nil
}

func (m model) uncommittedCount() int {
	n := len(m.status.UncommittedChanges)
	for _, stack := range m.status.Stacks {
		n += len(stack.AssignedChanges)
	}
	return n
}

func (m model) agentCommit() (tea.Model, tea.Cmd) {
	if m.uncommittedCount() == 0 {
		m.message, m.messageErr = "no uncommitted changes — press A for auto flow, l to pull, R to resolve conflicts", false
		return m, nil
	}
	branch := m.selectedName
	return m, m.launchAgent(commitAgentPrompt(m.repo, branch), branch)
}

func (m model) selectedAgentBranch() string {
	branch := m.selectedName
	if m.focus == "sessions" {
		if s, ok := m.curSession(); ok && s.Binding != nil && s.Binding.Branch != "" {
			branch = s.Binding.Branch
		}
	}
	return branch
}

func (m model) openAgentPrompt() (tea.Model, tea.Cmd) {
	branch := m.selectedAgentBranch()
	m.mode = "agentinput"
	m.promptLabel = "agent prompt"
	m.promptValue = buildAgentPromptScaffold(m.repo, branch)
	m.promptCursor = len([]rune(m.promptValue))
	m.promptVimMode = "insert"
	m.promptPending = ""
	m.promptReg = ""
	m.promptUndo = []promptSnapshot{{value: m.promptValue, cursor: m.promptCursor}}
	m.promptRedo = nil
	m.promptSubmit = func(prompt string) tea.Cmd {
		if strings.TrimSpace(prompt) == "" {
			return func() tea.Msg { return actionDoneMsg{message: "cancelled"} }
		}
		return m.launchAgent(prompt, branch)
	}
	return m, nil
}

func (m *model) clampPromptCursor() {
	r := []rune(m.promptValue)
	if m.promptCursor < 0 {
		m.promptCursor = 0
	}
	if m.promptCursor > len(r) {
		m.promptCursor = len(r)
	}
}

func (m *model) insertPromptRunes(add []rune) {
	m.clampPromptCursor()
	r := []rune(m.promptValue)
	out := make([]rune, 0, len(r)+len(add))
	out = append(out, r[:m.promptCursor]...)
	out = append(out, add...)
	out = append(out, r[m.promptCursor:]...)
	m.promptValue = string(out)
	m.promptCursor += len(add)
}

func (m *model) deletePromptRunes(backspace bool) {
	m.clampPromptCursor()
	r := []rune(m.promptValue)
	if backspace {
		if m.promptCursor == 0 {
			return
		}
		m.promptCursor--
	} else if m.promptCursor >= len(r) {
		return
	}
	r = append(r[:m.promptCursor], r[m.promptCursor+1:]...)
	m.promptValue = string(r)
}

func (m model) promptLineBounds() (r []rune, start, end int) {
	r = []rune(m.promptValue)
	cur := m.promptCursor
	if cur < 0 {
		cur = 0
	}
	if cur > len(r) {
		cur = len(r)
	}
	start = cur
	for start > 0 && r[start-1] != '\n' {
		start--
	}
	end = cur
	for end < len(r) && r[end] != '\n' {
		end++
	}
	return r, start, end
}

func (m *model) movePromptLine(dir int) {
	r, start, end := m.promptLineBounds()
	col := m.promptCursor - start
	if dir < 0 {
		if start == 0 {
			return
		}
		prevEnd := start - 1
		prevStart := prevEnd
		for prevStart > 0 && r[prevStart-1] != '\n' {
			prevStart--
		}
		m.promptCursor = min(prevStart+col, prevEnd)
		return
	}
	if end >= len(r) {
		return
	}
	nextStart := end + 1
	nextEnd := nextStart
	for nextEnd < len(r) && r[nextEnd] != '\n' {
		nextEnd++
	}
	m.promptCursor = min(nextStart+col, nextEnd)
}

func (m *model) savePromptUndo() {
	m.promptUndo = append(m.promptUndo, promptSnapshot{value: m.promptValue, cursor: m.promptCursor})
	if len(m.promptUndo) > 200 {
		m.promptUndo = m.promptUndo[len(m.promptUndo)-200:]
	}
	m.promptRedo = nil
}

func (m *model) undoPrompt() {
	if len(m.promptUndo) == 0 {
		return
	}
	snap := m.promptUndo[len(m.promptUndo)-1]
	m.promptUndo = m.promptUndo[:len(m.promptUndo)-1]
	m.promptRedo = append(m.promptRedo, promptSnapshot{value: m.promptValue, cursor: m.promptCursor})
	m.promptValue, m.promptCursor = snap.value, snap.cursor
	m.promptVimMode = "normal"
	m.clampNormalCursor()
}

func (m *model) redoPrompt() {
	if len(m.promptRedo) == 0 {
		return
	}
	snap := m.promptRedo[len(m.promptRedo)-1]
	m.promptRedo = m.promptRedo[:len(m.promptRedo)-1]
	m.promptUndo = append(m.promptUndo, promptSnapshot{value: m.promptValue, cursor: m.promptCursor})
	m.promptValue, m.promptCursor = snap.value, snap.cursor
	m.promptVimMode = "normal"
	m.clampNormalCursor()
}

func (m *model) clampNormalCursor() {
	m.clampPromptCursor()
	_, start, end := m.promptLineBounds()
	if m.promptCursor < start {
		m.promptCursor = start
	}
	maxPos := end
	if end > start {
		maxPos = end - 1
	}
	if m.promptCursor > maxPos {
		m.promptCursor = maxPos
	}
}

func (m *model) enterPromptInsert(kind byte) {
	_, start, end := m.promptLineBounds()
	switch kind {
	case 'i':
	case 'a':
		if m.promptCursor < end {
			m.promptCursor++
		}
	case 'I':
		m.promptCursor = start
	case 'A':
		m.promptCursor = end
	case 'o':
		m.savePromptUndo()
		m.promptCursor = end
		m.insertPromptRunes([]rune{'\n'})
		m.promptVimMode = "insert"
		return
	case 'O':
		m.savePromptUndo()
		m.promptCursor = start
		m.insertPromptRunes([]rune{'\n'})
		m.promptCursor = start
		m.promptVimMode = "insert"
		return
	}
	m.savePromptUndo()
	m.promptVimMode = "insert"
}

func isPromptWordRune(r rune) bool {
	return r != ' ' && r != '\n' && r != '\t'
}

func (m *model) promptWordForward() {
	r := []rune(m.promptValue)
	cur := m.promptCursor
	if cur < 0 {
		cur = 0
	}
	n := len(r)
	if cur >= n {
		return
	}
	if isPromptWordRune(r[cur]) {
		for cur < n && isPromptWordRune(r[cur]) {
			cur++
		}
	}
	for cur < n && !isPromptWordRune(r[cur]) {
		cur++
	}
	m.promptCursor = cur
	m.clampNormalCursor()
}

func (m *model) promptWordBack() {
	r := []rune(m.promptValue)
	cur := m.promptCursor
	if cur > len(r) {
		cur = len(r)
	}
	if cur <= 0 {
		return
	}
	cur--
	for cur > 0 && !isPromptWordRune(r[cur]) {
		cur--
	}
	if isPromptWordRune(r[cur]) {
		for cur > 0 && isPromptWordRune(r[cur-1]) {
			cur--
		}
	}
	m.promptCursor = cur
}

func (m *model) deletePromptCharAtCursor() {
	r, _, end := m.promptLineBounds()
	if m.promptCursor >= end {
		return
	}
	m.savePromptUndo()
	cur := m.promptCursor
	out := make([]rune, 0, len(r)-1)
	out = append(out, r[:cur]...)
	out = append(out, r[cur+1:]...)
	m.promptValue = string(out)
	m.clampNormalCursor()
}

func (m *model) deletePromptCharBefore() {
	r, start, _ := m.promptLineBounds()
	if m.promptCursor <= start {
		return
	}
	m.savePromptUndo()
	cur := m.promptCursor
	out := make([]rune, 0, len(r)-1)
	out = append(out, r[:cur-1]...)
	out = append(out, r[cur:]...)
	m.promptValue = string(out)
	m.promptCursor--
	m.clampNormalCursor()
}

func (m *model) deletePromptToLineEnd() {
	r, _, end := m.promptLineBounds()
	if m.promptCursor >= end {
		return
	}
	m.savePromptUndo()
	out := make([]rune, 0, len(r)-(end-m.promptCursor))
	out = append(out, r[:m.promptCursor]...)
	out = append(out, r[end:]...)
	m.promptValue = string(out)
	m.clampNormalCursor()
}

func (m *model) changePromptToLineEnd() {
	_, _, end := m.promptLineBounds()
	if m.promptCursor < end {
		m.deletePromptToLineEnd()
	} else {
		m.savePromptUndo()
	}
	m.promptVimMode = "insert"
}

func (m *model) deletePromptLine() {
	r, start, end := m.promptLineBounds()
	m.savePromptUndo()
	var out []rune
	cursor := start
	switch {
	case end < len(r):
		out = append(out, r[:start]...)
		out = append(out, r[end+1:]...)
		cursor = start
	case start > 0:
		out = append(out, r[:start-1]...)
		out = append(out, r[end:]...)
		cursor = start - 1
	default:
		out = nil
		cursor = 0
	}
	m.promptValue = string(out)
	m.promptCursor = cursor
	m.clampNormalCursor()
}

func (m *model) yankPromptLine() {
	r, start, end := m.promptLineBounds()
	m.promptReg = string(r[start:end])
}

func (m *model) changePromptLine() {
	r, start, end := m.promptLineBounds()
	m.savePromptUndo()
	out := make([]rune, 0, len(r)-(end-start))
	out = append(out, r[:start]...)
	out = append(out, r[end:]...)
	m.promptValue = string(out)
	m.promptCursor = start
	m.promptVimMode = "insert"
}

func (m *model) pastePromptLine(below bool) {
	if m.promptReg == "" {
		return
	}
	m.savePromptUndo()
	r, start, end := m.promptLineBounds()
	reg := []rune(m.promptReg)
	var out []rune
	if below {
		if end < len(r) {
			idx := end + 1
			out = append(out, r[:idx]...)
			out = append(out, reg...)
			out = append(out, '\n')
			out = append(out, r[idx:]...)
			m.promptCursor = idx
		} else {
			idx := len(r)
			out = append(out, r...)
			out = append(out, '\n')
			out = append(out, reg...)
			m.promptCursor = idx + 1
		}
	} else {
		idx := start
		out = append(out, r[:idx]...)
		out = append(out, reg...)
		out = append(out, '\n')
		out = append(out, r[idx:]...)
		m.promptCursor = idx
	}
	m.promptValue = string(out)
	m.clampNormalCursor()
}

func (m model) handleAgentPromptKey(msg tea.KeyMsg) (tea.Model, tea.Cmd) {
	key := msg.String()
	submit := func() tea.Cmd {
		m.mode = "normal"
		if m.promptSubmit == nil {
			return nil
		}
		act := m.promptSubmit
		m.promptSubmit = nil
		val := strings.TrimSpace(m.promptValue)
		m.busy = true
		return act(val)
	}
	if key == "ctrl+c" {
		return m, tea.Quit
	}
	if key == "ctrl+s" || key == "alt+enter" {
		return m, submit()
	}
	if key == "ctrl+r" {
		m.redoPrompt()
		return m, nil
	}
	if m.promptVimMode == "insert" {
		switch msg.Type {
		case tea.KeyRunes:
			m.insertPromptRunes(msg.Runes)
		case tea.KeySpace:
			m.insertPromptRunes([]rune{' '})
		case tea.KeyEnter:
			m.insertPromptRunes([]rune{'\n'})
		case tea.KeyBackspace:
			m.deletePromptRunes(true)
		case tea.KeyDelete:
			m.deletePromptRunes(false)
		case tea.KeyLeft:
			m.promptCursor--
			m.clampPromptCursor()
		case tea.KeyRight:
			m.promptCursor++
			m.clampPromptCursor()
		case tea.KeyUp:
			m.movePromptLine(-1)
		case tea.KeyDown:
			m.movePromptLine(1)
		case tea.KeyHome:
			_, start, _ := m.promptLineBounds()
			m.promptCursor = start
		case tea.KeyEnd:
			_, _, end := m.promptLineBounds()
			m.promptCursor = end
		case tea.KeyEsc:
			m.promptVimMode = "normal"
			if m.promptCursor > 0 {
				m.promptCursor--
			}
			m.clampNormalCursor()
		}
		return m, nil
	}
	// Normal mode.
	if m.promptPending != "" {
		pending := m.promptPending
		m.promptPending = ""
		switch pending {
		case "g":
			if key == "g" {
				m.promptCursor = 0
				m.clampNormalCursor()
			}
		case "d":
			if key == "d" {
				m.deletePromptLine()
			}
		case "y":
			if key == "y" {
				m.yankPromptLine()
			}
		case "c":
			if key == "c" {
				m.changePromptLine()
			}
		}
		return m, nil
	}
	switch key {
	case "q":
		return m, tea.Quit
	case "esc":
		m.mode, m.promptSubmit = "normal", nil
		m.promptPending = ""
		m.message, m.messageErr = "cancelled", false
		return m, nil
	case "h", "left":
		_, start, _ := m.promptLineBounds()
		if m.promptCursor > start {
			m.promptCursor--
		}
	case "l", "right":
		m.promptCursor++
		m.clampNormalCursor()
	case "j", "down":
		m.movePromptLine(1)
		m.clampNormalCursor()
	case "k", "up":
		m.movePromptLine(-1)
		m.clampNormalCursor()
	case "0", "home":
		_, start, _ := m.promptLineBounds()
		m.promptCursor = start
	case "^":
		r, start, end := m.promptLineBounds()
		for start < end && (r[start] == ' ' || r[start] == '\t') {
			start++
		}
		m.promptCursor = start
	case "$", "end":
		_, _, end := m.promptLineBounds()
		m.promptCursor = end
		m.clampNormalCursor()
	case "G":
		m.promptCursor = len([]rune(m.promptValue))
		m.clampNormalCursor()
	case "w":
		m.promptWordForward()
	case "b":
		m.promptWordBack()
	case "g":
		m.promptPending = "g"
	case "d":
		m.promptPending = "d"
	case "y":
		m.promptPending = "y"
	case "c":
		m.promptPending = "c"
	case "i", "a", "I", "A", "o", "O":
		m.enterPromptInsert(key[0])
	case "x":
		m.deletePromptCharAtCursor()
	case "X":
		m.deletePromptCharBefore()
	case "D":
		m.deletePromptToLineEnd()
	case "C":
		m.changePromptToLineEnd()
	case "u":
		m.undoPrompt()
	case "p":
		m.pastePromptLine(true)
	case "P":
		m.pastePromptLine(false)
	}
	return m, nil
}

func (m model) resolveConflicts() tea.Cmd {
	branch := m.selectedAgentBranch()
	return m.launchAgent(buildResolveConflictsPrompt(m.repo, branch), branch)
}

func (m model) curSession() (SessionEntry, bool) {
	if len(m.sessions) == 0 {
		return SessionEntry{}, false
	}
	idx := min(max(0, m.sessionIdx), len(m.sessions)-1)
	return m.sessions[idx], true
}

func selectedBranchContext(branch string) string {
	if branch == "" {
		return "Branch anchor: no branch is selected; treat this as workspace-level work and choose branch placement yourself."
	}
	return fmt.Sprintf("Branch anchor: %q is selected in buts. Treat it as context, not a hard constraint: continue it when the task belongs there, create an independent branch when it is separate work, or stack above it when the change depends on its code.", branch)
}

func agentBranchPlacementRules(commitAll bool) string {
	ownership := "- Other agents may share this checkout. Inspect `but status -fv` and `but diff`; commit, amend, or discard only the files/hunks YOU changed. Never bare-commit or run `but discard @`.\n"
	if commitAll {
		ownership = "- The user explicitly invoked commit-all, so you are authorized to commit all currently uncommitted changes in this checkout. Inspect them first and do not sweep unrelated edits into the wrong branch/commit.\n"
	}
	return fmt.Sprintf(`GitButler contract (non-negotiable):
- Use the GitButler CLI (but) for every VCS write: commit, amend, branch, stack, move, pick, push, PR, pull, unapply. Never run git add/commit/checkout/push/reset/stash, and never "gh pr create".
%s- Decide branch placement from dependencies, not habit:
  * Fix or continuation of the selected branch -> commit on that branch ("but commit -b <branch> -m '<msg>' <ids>").
  * Independent work -> create/use its own parallel branch ("but commit -b <new-branch> ...").
  * Work that builds on another branch's code -> stack it above that branch ("but move <new-branch> --above <parent>" or "but branch new <new-branch> --above <parent>" before committing).
  * If the dependency is ambiguous or "but commit" rejects it, do not force or rewrite code; leave the change uncommitted and report the dependency/conflict.
- Group related changes into coherent commits and branches with conventional commit messages; never mix unrelated work into one commit.
- Verify final placement with "but status" and report each branch, its stack parent/children, commits, and PR state.
`, ownership)
}

func agentPRRule(allowPR bool) string {
	if !allowPR {
		return "- This launch is commit-only: do not push, open PRs, or merge unless the task text explicitly asks.\n"
	}
	return "- When the task is complete and checks pass, finish end-to-end: push and open/update PRs with \"but pr new <branch> -m '<title>'\" (for a stack, publish the top branch once with \"but pr new <top-branch> -t\"). \"but pr new\" pushes automatically; do not run a separate push first and never use \"gh pr create\". Do not merge unless the task explicitly asks.\n"
}

func buildResolveConflictsPrompt(repo, branch string) string {
	return fmt.Sprintf(`You are an autonomous coding agent launched from the buts GitButler TUI in %s.

%s

Task: resolve ALL GitButler merge conflicts in this workspace, starting with the selected branch if it has conflicts.

Steps:
1. Inspect the workspace with "but status" and "but status -fv"; identify every conflicted branch/commit and uncommitted conflicted file.
2. For each conflicted branch, oldest commit first: run "but resolve conflicts <branch>", apply a correct combined resolution with "but resolve apply <path>:<N>" (or edit files in resolve mode), and repeat until no conflicts remain. For uncommitted conflicted files, edit to the wanted contents (no conflict markers) and run "but resolve <path>".
3. Never use git add/commit/checkout --ours/--theirs or other git writes. Preserve the intent of both sides; never drop real work just to clear a conflict.
4. Run relevant checks after resolving. Push updated branches/PRs with "but pr new" when appropriate.

%s%sFinish by running "but status" and reporting each branch/commit you resolved and any remaining blocker.
`, repo, selectedBranchContext(branch), agentBranchPlacementRules(false), agentPRRule(true))
}

func buildAgentPromptScaffold(repo, branch string) string {
	return fmt.Sprintf(`You are an autonomous coding agent launched from the buts GitButler TUI in %s.

%s

%s%s
# Task
Automate the selected branch/workspace end-to-end: pull latest, resolve conflicts, commit/regroup relevant changes, create/update the PR, and merge it when the PR is open, mergeable, and checks pass. Merge with "gh pr merge <number> --squash --delete-branch", then run "but pull"; if anything is blocked, leave the branch clean and report exactly what remains.

# Additional instructions
`, repo, selectedBranchContext(branch), agentBranchPlacementRules(false), agentPRRule(true))
}

func commitAgentPrompt(repo, branch string) string {
	target := ""
	if branch != "" {
		target = fmt.Sprintf("\nSelected branch anchor: %q. If all of this belongs with that branch, commit there (but commit -b %s -m '<message>' <paths>). If not, create independent parallel branches, or stack a new branch above the selected branch when the change depends on its code.\n", branch, branch)
	}
	return fmt.Sprintf(`You were launched from the buts GitButler TUI in %s.

Task: commit ALL currently uncommitted changes in this checkout using the GitButler CLI (but), never plain git writes.
%s
Steps:
1. Read AGENTS.md if present. Inspect the workspace with "but status -fv" and "but diff".
2. Group related changes into coherent commits and branches; stack branches when one depends on another. Do not leave uncommitted changes behind, and do not use a branch/stack that would mix unrelated changes.
3. Do not push, open PRs, or merge unless the task text explicitly asks.
4. Finish by running "but status" and report the commit(s), branch(es), and stack placement you created.

%s
%s`, repo, target, agentBranchPlacementRules(true), agentPRRule(false))
}

func newAgentSessionID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("buts-%d", time.Now().UnixNano())
	}
	b[6] = (b[6] & 0x0f) | 0x40
	b[8] = (b[8] & 0x3f) | 0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:16])
}

type launchResult struct {
	Launcher string
	LogPath  string
	PaneID   string
	Warning  string
}

func agentHarness() string {
	if h := strings.TrimSpace(os.Getenv("BUTS_AGENT_HARNESS")); h != "" {
		return h
	}
	return "omp"
}

func agentLaunchMessage(verb, sid, branch string, res launchResult) string {
	short := sid
	if len(short) > 8 {
		short = short[:8]
	}
	target := branch
	if target == "" {
		target = "workspace"
	}
	msg := fmt.Sprintf("%s %s agent %s on %s", verb, agentHarness(), short, target)
	switch res.Launcher {
	case "rex":
		if res.PaneID != "" {
			msg += " in rex pane " + shortID(res.PaneID, 16)
		} else {
			msg += " in rex"
		}
	case "tmux":
		if res.PaneID != "" {
			msg += " in tmux pane " + res.PaneID
		} else {
			msg += " in tmux"
		}
	default:
		if res.LogPath != "" {
			msg += " (headless) · log " + res.LogPath
		}
	}
	if res.Warning != "" {
		msg += " (fallback: " + res.Warning + ")"
	}
	return msg
}

func startAgentAndBind(repo, sid, branch, task string) (launchResult, error) {
	res, err := launchAgentProcess(repo, sid, task, branch)
	if err != nil {
		return res, err
	}
	if branch != "" {
		upsertBinding(repo, branch, sid, repo, agentHarness(), "active")
		updateBindingMeta(repo, branch, sid, task, res.LogPath, res.Launcher, res.PaneID)
	}
	return res, nil
}

func (m model) launchAgent(task, branch string) tea.Cmd {
	repo := m.repo
	sid := newAgentSessionID()
	return func() tea.Msg {
		res, err := startAgentAndBind(repo, sid, branch, task)
		if err != nil {
			return actionDoneMsg{title: "agent launch", output: err.Error(), message: "agent launch failed", err: true}
		}
		return actionDoneMsg{message: agentLaunchMessage("launched", sid, branch, res), reload: true}
	}
}

func (m model) pullLatest() tea.Cmd {
	repo, branch := m.repo, m.selectedName
	return func() tea.Msg {
		out, err := runCmd(repo, "but", "-C", repo, "pull")
		if err != nil {
			return actionDoneMsg{title: "but pull", output: out, message: "pull failed", err: true, reload: true}
		}
		conflicts := strings.Contains(strings.ToLower(out), "conflict")
		if st, serr := loadButStatus(repo); serr == nil && len(st.ConflictedFiles) > 0 {
			conflicts = true
		}
		if !conflicts {
			outs := []string{out}
			cleanOut, cleaned := pruneMergedBranches(repo)
			outs = append(outs, cleanOut...)
			message := "pulled latest"
			if cleaned > 0 {
				message = fmt.Sprintf("pulled latest — cleaned up %d merged branch(es)", cleaned)
			}
			return actionDoneMsg{title: "but pull", output: strings.Join(outs, "\n\n"), message: message, reload: true}
		}
		sid := newAgentSessionID()
		res, lerr := startAgentAndBind(repo, sid, branch, buildResolveConflictsPrompt(repo, branch))
		if lerr != nil {
			return actionDoneMsg{title: "but pull", output: out, message: "pulled with conflicts — agent launch failed: " + lerr.Error(), err: true, reload: true}
		}
		return actionDoneMsg{title: "but pull", output: out, message: "pulled with conflicts — " + agentLaunchMessage("launched", sid, branch, res), reload: true}
	}
}

func launchAgentProcess(repo, sessionID, prompt, branch string) (launchResult, error) {
	mode := strings.ToLower(strings.TrimSpace(os.Getenv("BUTS_LAUNCHER")))
	if mode == "" {
		mode = "auto"
	}
	var warning string

	if mode == "auto" || mode == "rex" {
		block := os.Getenv("REX_BLOCK")
		if block != "" {
			if _, err := resolveExecutable("rex"); err == nil {
				paneID, lerr := launchAgentRex(repo, sessionID, prompt, branch, block)
				if lerr == nil {
					return launchResult{Launcher: "rex", PaneID: paneID}, nil
				}
				if mode == "rex" {
					return launchResult{}, lerr
				}
				warning = "rex: " + lerr.Error()
			} else if mode == "rex" {
				return launchResult{}, err
			}
		} else if mode == "rex" {
			return launchResult{}, fmt.Errorf("REX_BLOCK is not set")
		}
	}

	if mode == "auto" || mode == "tmux" {
		anchor := os.Getenv("TMUX_PANE")
		if anchor != "" {
			if _, err := resolveExecutable("tmux"); err == nil {
				paneID, lerr := launchAgentTmux(repo, sessionID, prompt, branch, anchor)
				if lerr == nil {
					return launchResult{Launcher: "tmux", PaneID: paneID}, nil
				}
				if mode == "tmux" {
					return launchResult{}, lerr
				}
				if warning == "" {
					warning = "tmux: " + lerr.Error()
				}
			} else if mode == "tmux" {
				return launchResult{}, err
			}
		} else if mode == "tmux" {
			return launchResult{}, fmt.Errorf("TMUX_PANE is not set")
		}
	}

	if mode == "auto" || mode == "headless" {
		logPath, err := startAgentHeadless(repo, sessionID, prompt)
		if err != nil {
			return launchResult{}, err
		}
		return launchResult{Launcher: "headless", LogPath: logPath, Warning: warning}, nil
	}
	return launchResult{}, fmt.Errorf("unknown BUTS_LAUNCHER %q (use auto, rex, tmux, headless)", mode)
}

func launchAgentRex(repo, sessionID, prompt, branch, block string) (string, error) {
	rexBin, err := resolveExecutable("rex")
	if err != nil {
		return "", err
	}
	agentHooks, err := resolveExecutable("agent-hooks")
	if err != nil {
		return "", err
	}
	label := "agent"
	if branch != "" {
		label = "agent " + branch
	}
	args := []string{
		"split", "-b", block, "--split=right", "--ratio", "45",
		"-c", repo, "--label", label, "--keep-open", "--json", "--",
		agentHooks, "start", "--harness", agentHarness(), "--yolo", prompt, "--", "--session-id=" + sessionID,
	}
	out, err := runCmd(repo, rexBin, args...)
	if err != nil {
		if msg := strings.TrimSpace(out); msg != "" {
			return "", fmt.Errorf("%w: %s", err, msg)
		}
		return "", err
	}
	var res struct {
		BlockIDs []string `json:"block_ids"`
	}
	if json.Unmarshal([]byte(strings.TrimSpace(out)), &res) == nil && len(res.BlockIDs) > 0 {
		return res.BlockIDs[0], nil
	}
	return "", nil
}

func launchAgentTmux(repo, sessionID, prompt, branch, anchor string) (string, error) {
	tmuxBin, err := resolveExecutable("tmux")
	if err != nil {
		return "", err
	}
	agentHooks, err := resolveExecutable("agent-hooks")
	if err != nil {
		return "", err
	}
	cmdArgs := []string{agentHooks, "start", "--harness", agentHarness(), "--yolo", prompt, "--", "--session-id=" + sessionID}
	args := []string{"split-window", "-h", "-p", "40", "-P", "-F", "#{pane_id}", "-c", repo, "-t", anchor, shellJoin(cmdArgs)}
	out, err := runCmd(repo, tmuxBin, args...)
	if err != nil {
		if msg := strings.TrimSpace(out); msg != "" {
			return "", fmt.Errorf("%w: %s", err, msg)
		}
		return "", err
	}
	return strings.TrimSpace(out), nil
}

func shellJoin(args []string) string {
	parts := make([]string, len(args))
	for i, a := range args {
		parts[i] = "'" + strings.ReplaceAll(a, "'", `'\''`) + "'"
	}
	return strings.Join(parts, " ")
}

func resolveExecutable(name string) (string, error) {
	for _, dir := range filepath.SplitList(pathWithExtras()) {
		if dir == "" {
			continue
		}
		p := filepath.Join(dir, name)
		if st, err := os.Stat(p); err == nil && !st.IsDir() && st.Mode()&0o111 != 0 {
			return p, nil
		}
	}
	return "", fmt.Errorf("%s not found in PATH", name)
}

func startAgentHeadless(repo, sessionID, prompt string) (string, error) {
	logDir := filepath.Join(stateDir(), "logs")
	if err := os.MkdirAll(logDir, 0o755); err != nil {
		return "", err
	}
	logPath := filepath.Join(logDir, "agent-"+sessionID+".log")
	logFile, err := os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o644)
	if err != nil {
		return "", err
	}
	fmt.Fprintf(logFile, "=== buts agent %s launched %s\nrepo: %s\nprompt:\n%s\n===\n", sessionID, time.Now().Format(time.RFC3339), repo, prompt)
	args := []string{"exec", "--harness", agentHarness(), "--yolo", prompt, "--", "--session-id=" + sessionID}
	bin, err := resolveExecutable("agent-hooks")
	if err != nil {
		logFile.Close()
		return "", err
	}
	cmd := exec.Command(bin, args...)
	cmd.Dir = repo
	cmd.Env = append(os.Environ(), "PATH="+pathWithExtras())
	cmd.Stdout, cmd.Stderr = logFile, logFile
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err := cmd.Start(); err != nil {
		logFile.Close()
		return "", err
	}
	go func() {
		werr := cmd.Wait()
		code := 0
		if werr != nil {
			if ee, ok := werr.(*exec.ExitError); ok {
				code = ee.ExitCode()
			} else {
				code = -1
			}
		}
		fmt.Fprintf(logFile, "\n=== buts agent %s finished %s exit=%d ===\n", sessionID, time.Now().Format(time.RFC3339), code)
		_ = logFile.Close()
		endSessionBindings(sessionID)
	}()
	return logPath, nil
}

func (m model) cleanup() (tea.Model, tea.Cmd) {
	br, ok := m.curBranch()
	if !ok {
		return m, nil
	}
	name, pr, repo := br.Branch.Name, bestPR(m.prs, br.Branch.Name), m.repo
	merged := pr != nil && pr.State == "MERGED"
	plan := "remove worktree, `but unapply`, archive sessions"
	if merged {
		plan = "remove worktree, `but pull`, archive sessions"
	}
	m.confirmWith(fmt.Sprintf("Cleanup %s? (%s) [y/N]", name, plan), func() tea.Cmd {
		return cleanupCmd(repo, name, pr, merged)
	})
	return m, nil
}

func (m model) unapply() (tea.Model, tea.Cmd) {
	br, ok := m.curBranch()
	if !ok {
		return m, nil
	}
	name, repo := br.Branch.Name, m.repo
	m.confirmWith(fmt.Sprintf("but unapply %s (removes its whole stack from workspace)? [y/N]", name), func() tea.Cmd {
		return actionCmd(repo, "but unapply "+name, "unapplied "+name, "but", "-C", repo, "unapply", name)
	})
	return m, nil
}

func (m model) archiveSessions() (tea.Model, tea.Cmd) {
	br, ok := m.curBranch()
	if !ok {
		return m, nil
	}
	name := br.Branch.Name
	bf := loadBindings()
	n := 0
	for _, b := range bf.Bindings {
		if b.Repo == m.repo && b.Branch == name && b.Status != "archived" {
			n++
		}
	}
	if n == 0 {
		m.message, m.messageErr = "no unarchived session bindings for "+name+" (agentlog sessions are read-only)", false
		return m, nil
	}
	pr, repo := bestPR(m.prs, name), m.repo
	m.confirmWith(fmt.Sprintf("Archive %d session binding(s) for %s? [y/N]", n, name), func() tea.Cmd {
		return func() tea.Msg {
			k := archiveBranchBindings(repo, name, pr)
			return actionDoneMsg{message: fmt.Sprintf("archived %d session binding(s) for %s", k, name), reload: true}
		}
	})
	return m, nil
}

func (m model) bindSession() (tea.Model, tea.Cmd) {
	br, ok := m.curBranch()
	if !ok {
		return m, nil
	}
	name, repo := br.Branch.Name, m.repo
	m.mode = "input"
	m.promptLabel = "session id to bind"
	m.promptValue = ""
	m.promptSubmit = func(sid string) tea.Cmd {
		if sid == "" {
			return func() tea.Msg { return actionDoneMsg{message: "cancelled"} }
		}
		return func() tea.Msg {
			upsertBinding(repo, name, sid, repo, "manual", "active")
			return actionDoneMsg{message: fmt.Sprintf("bound %s -> %s", name, sid), reload: true}
		}
	}
	return m, nil
}

func (m model) showSession() (tea.Model, tea.Cmd) {
	if len(m.sessions) == 0 {
		m.message, m.messageErr = "no sessions to show", false
		return m, nil
	}
	idx := 0
	if m.focus == "sessions" {
		idx = m.sessionIdx
	}
	idx = min(max(idx, 0), len(m.sessions)-1)
	s := m.sessions[idx]
	if s.Source == "agentlog" {
		repo, key := m.repo, s.Key
		m.busy = true
		m.message, m.messageErr = "loading session "+key+"…", false
		return m, func() tea.Msg {
			out, err := runCmd(repo, "but", "-C", repo, "agentlog", "show", key, "--limit", "10")
			if err != nil && strings.TrimSpace(out) == "" {
				out = err.Error()
			}
			return actionDoneMsg{title: "session " + key, output: out, message: ""}
		}
	}
	data, _ := json.MarshalIndent(s.Binding, "", "  ")
	lines := strings.Split(string(data), "\n")
	if s.Binding != nil && s.Binding.LogPath != "" {
		lines = append(lines, "", "--- log tail ("+s.Binding.LogPath+") ---")
		if tail, err := readTail(s.Binding.LogPath, 32*1024); err == nil {
			if strings.TrimSpace(tail) == "" {
				lines = append(lines, "(empty)")
			} else {
				lines = append(lines, strings.Split(strings.TrimRight(tail, "\n"), "\n")...)
			}
		} else {
			lines = append(lines, "log unavailable: "+err.Error())
		}
	}
	m.mode = "detail"
	m.detailTitle = "session " + s.Key
	m.detailLines = lines
	m.detailScroll = 0
	return m, nil
}

func readTail(path string, maxBytes int64) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return "", err
	}
	start := st.Size() - maxBytes
	if start < 0 {
		start = 0
	}
	if _, err := f.Seek(start, io.SeekStart); err != nil {
		return "", err
	}
	data, err := io.ReadAll(f)
	if err != nil {
		return "", err
	}
	if start > 0 {
		return "…" + string(data), nil
	}
	return string(data), nil
}

func (m model) openPR() (tea.Model, tea.Cmd) {
	br, ok := m.curBranch()
	if !ok {
		return m, nil
	}
	pr := bestPR(m.prs, br.Branch.Name)
	if pr == nil || pr.URL == "" {
		m.message, m.messageErr = "no PR URL for this branch", false
		return m, nil
	}
	opener := "open"
	if runtime.GOOS == "linux" {
		opener = "xdg-open"
	}
	_ = exec.Command(opener, pr.URL).Start()
	m.message, m.messageErr = "opened "+pr.URL, false
	return m, nil
}

// --- view -----------------------------------------------------------------

type badge struct {
	sym, label string
	style      lipgloss.Style
}

func prBadge(pr *PR) badge {
	if pr == nil {
		return badge{symNone, "no PR", stDim}
	}
	switch pr.State {
	case "OPEN":
		if pr.IsDraft {
			return badge{symPending, fmt.Sprintf("#%d draft", pr.Number), stYellow}
		}
		return badge{symOpen, fmt.Sprintf("#%d open", pr.Number), stGreen}
	case "MERGED":
		return badge{symMerged, fmt.Sprintf("#%d merged", pr.Number), stMagenta}
	case "CLOSED":
		return badge{symClosed, fmt.Sprintf("#%d closed", pr.Number), stRed}
	}
	return badge{symNone, fmt.Sprintf("#%d %s", pr.Number, strings.ToLower(pr.State)), stDim}
}

func ciBadge(ci CI) badge {
	concl := strings.ToLower(ci.Conclusion)
	status := strings.ToLower(ci.Status)
	switch {
	case concl == "success":
		return badge{symMerged, "ci pass", stGreen}
	case concl == "failure" || concl == "timed_out" || concl == "cancelled":
		return badge{symClosed, "ci fail", stRed}
	case status == "pending" || status == "running" || status == "in_progress" || concl == "" && status != "" && status != "complete":
		return badge{symPending, "ci run", stYellow}
	case status == "":
		return badge{"·", "", stDim}
	}
	return badge{symPending, "ci " + status, stDim}
}

func (m model) View() string {
	if !m.ready {
		return "loading…"
	}
	if m.mode == "agentinput" {
		return m.viewAgentPrompt()
	}
	if m.mode == "detail" || m.mode == "help" {
		return m.viewOverlay()
	}
	return m.viewMain()
}

func wrapRunes(rs []rune, width int) [][]rune {
	if width < 1 {
		width = 1
	}
	if len(rs) == 0 {
		return [][]rune{{}}
	}
	var chunks [][]rune
	for len(rs) > width {
		chunks = append(chunks, rs[:width])
		rs = rs[width:]
	}
	return append(chunks, rs)
}

func (m model) viewAgentPrompt() string {
	w, h := m.width, m.height
	if w < minW || h < minH {
		return fmt.Sprintf("terminal too small (need >= %dx%d)", minW, minH)
	}
	r := []rune(m.promptValue)
	cur := m.promptCursor
	if cur < 0 {
		cur = 0
	}
	if cur > len(r) {
		cur = len(r)
	}
	wrapW := max(8, w-6)
	var lines []string
	cursorLine := 0
	lineStart := 0
	for lineStart <= len(r) {
		lineEnd := lineStart
		for lineEnd < len(r) && r[lineEnd] != '\n' {
			lineEnd++
		}
		lineRunes := append([]rune(nil), r[lineStart:lineEnd]...)
		insertPos := -1
		if cur >= lineStart && cur <= lineEnd {
			insertPos = cur - lineStart
			lineRunes = append(lineRunes, 0)
			copy(lineRunes[insertPos+1:], lineRunes[insertPos:])
			lineRunes[insertPos] = '█'
		}
		for ci, ch := range wrapRunes(lineRunes, wrapW) {
			if insertPos >= 0 && ci == insertPos/wrapW {
				cursorLine = len(lines)
			}
			lineText := string(ch)
			if strings.HasPrefix(lineText, "# ") {
				lineText = stCyan.Bold(true).Render(lineText)
			}
			lines = append(lines, lineText)
		}
		if lineEnd >= len(r) {
			break
		}
		lineStart = lineEnd + 1
	}
	paneH := max(3, h-2)
	visibleH := max(1, paneH-2)
	start := 0
	if cursorLine >= visibleH {
		start = cursorLine - visibleH + 1
	}
	if start >= len(lines) {
		start = max(0, len(lines)-1)
	}
	end := min(len(lines), start+visibleH)
	visible := lines[start:end]
	if len(visible) == 0 {
		visible = []string{"█"}
	}
	modeTag, modeStyle := "INSERT", stGreen.Bold(true)
	hints := joinHints(hint("esc", "normal"), hint("ctrl+s", "launch"), hint("ctrl+c", "quit"), stDim.Render("enter newline · arrows move"))
	if m.promptVimMode == "normal" {
		modeTag, modeStyle = "NORMAL", stYellow.Bold(true)
		hints = joinHints(hint("q", "quit"), hint("esc", "cancel"), hint("ctrl+s", "launch"), stDim.Render("i/a/o insert · hjkl/w/b move · x/dd/yy/p edit · u/^R undo"))
	}
	if m.promptPending != "" {
		hints = stYellow.Render(" "+m.promptPending+" … ") + stDim.Render("· ") + hints
	}
	header := stHeader.Render(" buts") +
		stDim.Render("  │  agent  │  ") + stBold.Render(baseName(m.repo)) +
		stDim.Render("  │  ") + modeStyle.Render(modeTag)
	pane := renderPane("Agent prompt · seeded markdown · ctrl+s launch", visible, w, paneH, true)
	footer := " " + hints
	return lipgloss.JoinVertical(lipgloss.Left, header, pane, truncateANSI(footer, w))
}

func (m model) viewHeader(w int) string {
	left := stHeader.Render(" buts") +
		stDim.Render("  │  ") + stBold.Render(baseName(m.repo)) +
		stDim.Render("  │  target ") + stCyan.Render("origin/main")
	if behind := m.status.UpstreamState.Behind; behind > 0 {
		left += " " + stYellow.Render(fmt.Sprintf("%s%d", symBehind, behind))
	}
	word := "branches"
	if len(m.branches) == 1 {
		word = "branch"
	}
	left += stDim.Render(fmt.Sprintf("  │  %d %s", len(m.branches), word))
	if n := len(m.presence); n > 0 {
		active := 0
		for _, l := range m.presence {
			if l.active(nowMs()) {
				active++
			}
		}
		label := fmt.Sprintf("%d live agent", n)
		if n != 1 {
			label = fmt.Sprintf("%d live agents", n)
		}
		if active > 0 {
			left += stDim.Render("  │  ") + stGreen.Render(symOpen+" "+label)
		} else {
			left += stDim.Render("  │  ") + stDim.Render(symNone+" "+label)
		}
	}
	right := ""
	switch {
	case m.busy:
		right = stYellow.Render(" ↻ running… ")
	case m.refreshing:
		right = stDim.Render(" ↻ refreshing… ")
	case !m.lastUpdated.IsZero():
		right = stGreen.Render(" ✓ ") + stDim.Render("updated "+m.lastUpdated.Format("15:04:05")+" ")
	}
	leftR := left
	rightR := right
	gap := w - lipgloss.Width(leftR) - lipgloss.Width(rightR)
	if gap < 1 {
		return truncateANSI(leftR, w)
	}
	return leftR + strings.Repeat(" ", gap) + rightR
}

func baseName(path string) string {
	if i := strings.LastIndex(path, "/"); i >= 0 && i+1 < len(path) {
		return path[i+1:]
	}
	return path
}

func hint(key, label string) string {
	return stKey.Render(key) + " " + stDim.Render(label)
}

func joinHints(parts ...string) string {
	return strings.Join(parts, stDim.Render(" · "))
}

func (m model) viewFooter(w int) string {
	var line1 string
	switch m.mode {
	case "input":
		line1 = stCyan.Render(" "+m.promptLabel+": ") + m.promptValue + "█"
	case "confirm":
		line1 = stYellow.Render(" " + m.confirmText)
	default:
		msg := m.message
		if msg == "" && !m.lastUpdated.IsZero() {
			open, merged, none := 0, 0, 0
			for _, br := range m.branches {
				pr := bestPR(m.prs, br.Branch.Name)
				switch {
				case pr == nil:
					none++
				case pr.State == "OPEN":
					open++
				case pr.State == "MERGED":
					merged++
				}
			}
			msg = fmt.Sprintf("%d open PR · %d merged · %d no PR", open, merged, none)
		}
		style := stDim
		if m.messageErr {
			style = stRed
		}
		line1 = style.Render(" " + msg)
	}
	var hints string
	switch m.mode {
	case "input":
		hints = "enter submit · esc cancel · ctrl+u clear"
	case "confirm":
		hints = "y confirm · n/esc cancel"
	default:
		switch {
		case w >= 100:
			hints = joinHints(hint("j/k", "move"), hint("h/l", "pane"), hint("A", "agent"), hint("p", "pull"), hint("P", "PR"), hint("m", "merge"), hint("R", "resolve"), hint("c", "commit"), hint("?", "help"), hint("q", "quit"))
		case w >= 70:
			hints = joinHints(hint("j/k", "move"), hint("h/l", "pane"), hint("A", "agent"), hint("p", "pull"), hint("P", "PR"), hint("m", "merge"), hint("?", "help"), hint("q", "quit"))
		default:
			hints = joinHints(hint("?", "help"), hint("q", "quit"))
		}
	}
	line2 := " " + hints
	return lipgloss.JoinVertical(lipgloss.Left, truncateANSI(line1, w), truncateANSI(line2, w))
}

func (m model) viewMain() string {
	w, h := m.width, m.height
	if w < minW || h < minH {
		return fmt.Sprintf("terminal too small (need >= %dx%d)", minW, minH)
	}
	header := m.viewHeader(w)
	footer := m.viewFooter(w)
	bodyH := h - 3
	if m.narrow() {
		var pane string
		if m.focus == "sessions" {
			pane = m.viewRight(w, bodyH)
		} else {
			pane = m.viewLeft(w, bodyH)
		}
		return lipgloss.JoinVertical(lipgloss.Left, header, pane, footer)
	}
	lw := m.leftPaneWidth()
	rw := w - lw
	left := m.viewLeft(lw, bodyH)
	right := m.viewRight(rw, bodyH)
	body := lipgloss.JoinHorizontal(lipgloss.Top, left, right)
	return lipgloss.JoinVertical(lipgloss.Left, header, body, footer)
}

func renderPane(title string, lines []string, width, height int, focused bool) string {
	innerW, innerH := width-2, height-2
	content := make([]string, 0, innerH)
	titleStyle := stTitle
	if focused {
		titleStyle = stTitleHot
	}
	titleText := " " + truncateANSI(title, max(1, innerW-4)) + " "
	fill := max(0, innerW-lipgloss.Width(titleText))
	content = append(content, titleStyle.Render(titleText)+stRule.Render(strings.Repeat("─", fill)))
	for _, l := range lines {
		if len(content) >= innerH {
			break
		}
		content = append(content, padRight(l, innerW))
	}
	for len(content) < innerH {
		content = append(content, strings.Repeat(" ", innerW))
	}
	style := stPane
	if focused {
		style = stPane.BorderForeground(colCyan)
	}
	return style.Width(innerW).Height(innerH).Render(strings.Join(content, "\n"))
}

func shortID(id string, n int) string {
	if len(id) <= n {
		return id
	}
	return id[:n]
}

func firstLine(s string) string {
	return strings.SplitN(s, "\n", 2)[0]
}

func changeLetter(t string) (string, lipgloss.Style) {
	switch strings.ToLower(t) {
	case "added", "a", "new":
		return "A", stGreen
	case "deleted", "d", "removed":
		return "D", stRed
	case "renamed", "r":
		return "R", stYellow
	case "modified", "m", "updated":
		return "M", stYellow
	default:
		if t == "" {
			return "M", stYellow
		}
		return strings.ToUpper(t[:1]), stCyan
	}
}

func (m model) branchPRBadge(b ButBranch) badge {
	if pr := bestPR(m.prs, b.Name); pr != nil {
		return prBadge(pr)
	}
	if n := reviewNumber(b.ReviewID); n > 0 {
		return badge{symPending, fmt.Sprintf("#%d state?", n), stCyan}
	}
	return badge{symNone, "no PR", stDim}
}

// branchForWorktree names the branch whose linked worktree is `project`, or "" for the main checkout.
func (m model) branchForWorktree(project string) string {
	for _, wt := range m.worktrees {
		if wt.Path == "" || !samePresencePath(wt.Path, project) {
			continue
		}
		return strings.TrimPrefix(wt.RefName, "refs/heads/")
	}
	return ""
}

func (m model) presenceForBranch(branch string) []presenceLease {
	var out []presenceLease
	for _, l := range m.presence {
		if m.branchForWorktree(l.Project) == branch {
			out = append(out, l)
		}
	}
	return out
}

func (m model) agentBadge(branch string) (string, lipgloss.Style, bool) {
	sessions := m.sessionsByBranch[branch]
	if len(sessions) == 0 {
		return "", stDim, false
	}
	active := 0
	var names []string
	seen := map[string]bool{}
	unknownActive := 0
	for _, s := range sessions {
		isActive := s.Status == "active" || s.Status == "running" || s.Status == "recording" || s.Status == ""
		if isActive {
			active++
		}
		agent := s.Agent
		if agent == "" && s.Binding != nil {
			agent = s.Binding.Agent
		}
		if agent == "" || agent == "manual" || agent == "unknown" {
			if isActive {
				unknownActive++
			}
			continue
		}
		if !seen[agent] {
			seen[agent] = true
			names = append(names, agent)
		}
	}
	var label string
	if len(names) > 0 {
		label = strings.Join(names[:min(2, len(names))], ",")
		if len(names) > 2 {
			label += fmt.Sprintf("+%d", len(names)-2)
		}
		if len(sessions) > len(names) {
			label += fmt.Sprintf(" ×%d", len(sessions))
		}
	} else {
		n := max(active, 1)
		word := "agent"
		if len(sessions) > 1 || n > 1 || unknownActive > 1 {
			word = "agents"
		}
		if active == 0 {
			n = len(sessions)
		}
		label = fmt.Sprintf("%d %s", n, word)
	}
	presence := m.presenceForBranch(branch)
	now := nowMs()
	liveActive := 0
	for _, l := range presence {
		if l.active(now) {
			liveActive++
		}
		if l.Agent != "" && l.Agent != "unknown" && !seen[l.Agent] {
			seen[l.Agent] = true
			names = append(names, l.Agent)
		}
	}
	if len(presence) > 0 {
		if len(names) > 0 {
			label = strings.Join(names[:min(2, len(names))], ",")
			if len(names) > 2 {
				label += fmt.Sprintf("+%d", len(names)-2)
			}
			if total := len(sessions) + len(presence); total > len(names) {
				label += fmt.Sprintf(" ×%d", total)
			}
		}
		active += liveActive
	}
	style := stDim
	if active > 0 {
		style = stGreen
	}
	return "agents: " + label, style, true
}

func (m model) buildLeftLines(innerW int) []leftLine {
	var lines []leftLine
	add := func(l leftLine) {
		if l.styled == "" {
			l.styled = l.plain
		}
		lines = append(lines, l)
	}
	addFile := func(prefix string, f FileChange, indent string) {
		letter, style := changeLetter(f.ChangeType)
		id := shortID(f.CLIID, 2)
		plain := fmt.Sprintf("%s%s %s", indent, letter, f.FilePath)
		styled := stDim.Render(indent) + style.Render(letter) + " " + f.FilePath
		if id != "" {
			plain += "  " + id
			styled += "  " + stDim.Render(id)
		}
		add(leftLine{plain: plain, styled: styled, selectable: true, kind: "file", key: f.FilePath, branch: -1})
	}

	un := m.status.UncommittedChanges
	count := ""
	if len(un) > 0 {
		count = fmt.Sprintf("  %d", len(un))
	}
	add(leftLine{
		plain:      fmt.Sprintf("  %s @ uncommitted%s", symDirty, count),
		styled:     stDim.Render("  ") + stCyan.Render(symDirty) + " " + stBold.Render("@ uncommitted") + stDim.Render(count),
		selectable: true, kind: "uncommitted", key: "@", branch: -1,
	})
	for _, f := range un {
		addFile("", f, "    ")
	}

	branchRowIndex := func(name string) int {
		for i, br := range m.branches {
			if br.Branch.Name == name {
				return i
			}
		}
		return -1
	}

	for si, stack := range m.status.Stacks {
		add(leftLine{plain: "", styled: "", branch: -1})
		if len(stack.AssignedChanges) > 0 {
			add(leftLine{
				plain:      "  ◇ @ uncommitted (stack)",
				styled:     stDim.Render("  ") + stCyan.Render("◇") + " " + stBold.Render("@ uncommitted") + stDim.Render(" (stack)"),
				selectable: true, kind: "assigned", key: fmt.Sprintf("@%d", si), branch: -1,
			})
			for _, f := range stack.AssignedChanges {
				addFile("  ", f, "      ")
			}
		}
		for _, b := range stack.Branches {
			bIdx := branchRowIndex(b.Name)
			pb := m.branchPRBadge(b)
			cb := ciBadge(b.CI)
			agentLabel, agentStyle, hasAgents := m.agentBadge(b.Name)
			plain := fmt.Sprintf("  ◆ %s", b.Name)
			styled := stDim.Render("  ") + stCyan.Render("◆") + " " + stBold.Render(b.Name)
			plain += "  " + pb.sym + " " + pb.label
			styled += "  " + pb.style.Render(pb.sym+" "+pb.label)
			if cb.label != "" {
				plain += "  " + cb.sym + " " + cb.label
				styled += "  " + cb.style.Render(cb.sym+" "+cb.label)
			}
			if hasAgents {
				plain += "  " + agentLabel
				styled += "  " + agentStyle.Render(agentLabel)
			}
			if pr := bestPR(m.prs, b.Name); pr != nil && pr.Title != "" {
				title := firstLine(pr.Title)
				if lipgloss.Width(plain)+2+lipgloss.Width(title) <= innerW {
					plain += "  " + title
					styled += "  " + stDim.Render(title)
				}
			}
			add(leftLine{
				plain: plain, styled: styled, selectable: true,
				kind: "branch", key: b.Name, branch: bIdx, branchName: b.Name,
			})
			for _, c := range b.Commits {
				cid := shortID(c.CLIID, 3)
				if cid == "" {
					cid = shortID(c.CommitID, 7)
				}
				msg := firstLine(c.Message)
				plain := fmt.Sprintf("      ● %s  %s", cid, msg)
				styled := stDim.Render("      ") + stCyan.Render("●") + " " + stDim.Render(cid) + "  " + msg
				add(leftLine{
					plain: plain, styled: styled,
					selectable: true, kind: "commit", key: c.CommitID, branch: bIdx, branchName: b.Name,
				})
			}
			if len(b.Commits) == 0 {
				add(leftLine{
					plain: "      ○ no commits", styled: stDim.Render("      ○ no commits"),
					kind: "note", branch: bIdx, branchName: b.Name,
				})
			}
		}
	}
	if mb := m.status.MergeBase; mb != nil && mb.CommitID != "" {
		add(leftLine{plain: "", styled: "", branch: -1})
		sha := shortID(mb.CommitID, 7)
		date := ""
		if len(mb.CreatedAt) >= 10 {
			date = mb.CreatedAt[:10]
		}
		msg := firstLine(mb.Message)
		plain := fmt.Sprintf("  ┴ %s  common base", sha)
		styled := stDim.Render("  ┴ ") + stCyan.Render(sha) + stDim.Render("  common base")
		if date != "" {
			plain += "  " + date
			styled += "  " + stDim.Render(date)
		}
		if msg != "" {
			plain += "  " + msg
			styled += "  " + stDim.Render(msg)
		}
		add(leftLine{plain: plain, styled: styled, kind: "merge", branch: -1})
	}
	if len(m.status.Stacks) == 0 && len(m.branches) == 0 {
		if un == nil {
			un = []FileChange{}
		}
		if m.refreshing && m.lastUpdated.IsZero() {
			add(leftLine{plain: "  loading…", styled: stDim.Render("  loading…")})
		} else {
			add(leftLine{plain: "  ○ no applied branches", styled: stDim.Render("  ") + stDim.Render(symNone+" no applied branches")})
		}
	}
	_ = innerW
	return lines
}

func (m model) viewLeft(width, height int) string {
	innerW := width - 2
	lines := m.buildLeftLines(innerW)
	port := max(1, height-3)
	scroll := m.leftScroll
	maxScroll := max(0, len(lines)-port)
	if scroll > maxScroll {
		scroll = maxScroll
	}
	if scroll < 0 {
		scroll = 0
	}
	end := min(len(lines), scroll+port)
	rendered := make([]string, 0, port)
	for i := scroll; i < end; i++ {
		l := lines[i]
		if i == m.selLine && l.selectable && m.focus == "branches" {
			rendered = append(rendered, stSelected.Render(padRight(l.plain, innerW)))
		} else {
			rendered = append(rendered, padRight(l.styled, innerW))
		}
	}
	title := "Workspace"
	if n := len(m.status.UncommittedChanges); n > 0 {
		title = fmt.Sprintf("Workspace  %d uncommitted", n)
	}
	if scroll > 0 {
		title += " ↑"
	}
	if end < len(lines) {
		title += " ↓"
	}
	return renderPane(title, rendered, width, height, m.focus == "branches")
}

func (m model) viewRight(width, height int) string {
	innerW := width - 3
	var lines []string
	br, ok := m.curBranch()
	if !ok {
		text := "No branch selected."
		if m.refreshing && m.lastUpdated.IsZero() {
			text = "loading…"
		}
		lines = append(lines, stDim.Render(text))
		return renderPane("Details", lines, width, height, m.focus == "sessions")
	}
	name := br.Branch.Name
	pr := bestPR(m.prs, name)
	ci := br.Branch.CI

	lines = append(lines, stTitleHot.Render(truncateANSI(name, innerW)))
	if pr != nil {
		pb := prBadge(pr)
		lines = append(lines, fmt.Sprintf("%s  %s", pb.style.Render(pb.sym+" "+pb.label), stBold.Render(pr.Title)))
		if pr.URL != "" {
			lines = append(lines, stDim.Render(truncateANSI("  "+pr.URL, innerW)))
		}
	} else if n := reviewNumber(br.Branch.ReviewID); n > 0 {
		lines = append(lines, stCyan.Render(fmt.Sprintf("%s #%d  PR state unavailable (gh fetch failed)", symPending, n)))
	} else {
		lines = append(lines, stDim.Render(symNone+" no PR yet — press P to create"))
	}

	// badges row
	cb := ciBadge(ci)
	badges := cb.style.Render(cb.sym + " " + cb.label)
	if cb.label == "" {
		badges = stDim.Render("· ci none")
	}
	if ci.Conclusion == "failure" && len(ci.FailingCheckTitles) > 0 {
		badges += stRed.Render(" (" + ci.FailingCheckTitles[0] + ")")
	}
	if pr != nil {
		switch strings.ToUpper(pr.Mergeable) {
		case "MERGEABLE":
			badges += "  " + stGreen.Render(symMerged+" mergeable")
		case "CONFLICTING":
			badges += "  " + stRed.Render(symConflict+" conflicts")
		case "UNKNOWN":
			badges += "  " + stDim.Render(symPending+" merge: unknown")
		}
	}
	if br.Assigned {
		badges += "  " + stYellow.Render(symDirty+" uncommitted")
	} else {
		badges += "  " + stGreen.Render(symMerged+" clean")
	}
	lines = append(lines, badges)
	lines = append(lines, "")

	// Contextual actions.
	action := func(k, label string) string { return stKey.Render(k) + " " + stDim.Render(label) }
	var actions []string
	switch {
	case pr == nil:
		actions = append(actions, action("P", "create PR"))
	case pr.State == "OPEN":
		actions = append(actions, action("m", "merge"), action("o", "open"))
	case pr.State == "MERGED":
		actions = append(actions, action("x", "cleanup"))
	}
	actions = append(actions, action("p", "pull"), action("A", "agent"), action("R", "resolve"))
	lines = append(lines, stTitle.Render("Actions"))
	row, rowW := "  ", 2
	for _, a := range actions {
		aw := lipgloss.Width(a)
		sep, sepW := "", 0
		if rowW > 2 {
			sep, sepW = "   ", 3
		}
		if rowW > 2 && rowW+sepW+aw > innerW {
			lines = append(lines, row)
			row, rowW = "  ", 2
			sep, sepW = "", 0
		}
		row += sep + a
		rowW += sepW + aw
	}
	if rowW > 2 {
		lines = append(lines, row)
	}
	lines = append(lines, "")

	// live agent presence (leases written by agents through `but`)
	lines = append(lines, stTitle.Render(fmt.Sprintf("Live agents (%d)", len(m.presence))))
	if len(m.presence) == 0 {
		lines = append(lines, stDim.Render("  "+symNone+" none — agents show up when they run `but` in this repo"))
	}
	now := nowMs()
	for _, l := range m.presence {
		active := l.active(now)
		sym, style := symNone, stDim
		if active {
			sym, style = symOpen, stGreen
		}
		target := "workspace"
		if wt := m.branchForWorktree(l.Project); wt != "" {
			target = wt
		}
		state := "idle"
		if active {
			state = "active"
		}
		head := fmt.Sprintf("%s · %s · %s %s", l.Agent, target, state, formatAgo(now-l.SeenAt))
		lines = append(lines, style.Render(sym+" ")+"  "+truncateANSI(head, max(1, innerW-4)))
		where := l.Tty
		if where == "" {
			where = l.Session
		}
		if where != "" {
			lines = append(lines, stDim.Render(truncateANSI("      "+where, innerW)))
		}
	}
	lines = append(lines, "")

	// agent sessions
	focusHint := ""
	if len(m.sessions) > 0 {
		focusHint = "  [l/Tab to focus]"
	}
	lines = append(lines, stTitle.Render(fmt.Sprintf("Agent sessions (%d)", len(m.sessions)))+stDim.Render(focusHint))
	if len(m.sessions) == 0 {
		lines = append(lines, stDim.Render("  "+symNone+" none — but agentlog skim / buts bind"))
	}
	for i, s := range m.sessions {
		selected := m.focus == "sessions" && i == m.sessionIdx
		sym, style := symPending, stDim
		switch s.Status {
		case "active":
			sym, style = symOpen, stGreen
		case "ended", "archived":
			sym, style = symNone, stDim
		default:
			sym, style = symOpen, stCyan
		}
		var body string
		if s.Source == "agentlog" {
			body = fmt.Sprintf("%s  %s  %dt/%dr  %s", s.Key, s.Status, s.Turns, s.Records, s.Updated)
		} else {
			agent := s.Agent
			if agent == "" && s.Binding != nil {
				agent = s.Binding.Agent
			}
			if s.Binding != nil && s.Binding.Launcher != "" {
				agent += "/" + s.Binding.Launcher
			}
			body = fmt.Sprintf("%s  %s (%s)  %s", s.Key, s.Status, agent, s.Updated)
		}
		if selected {
			lines = append(lines, stSelected.Render(padRight(symArrow+" "+body, innerW)))
		} else {
			lines = append(lines, style.Render(sym+" ")+"  "+padRight(body, innerW-4))
		}
		if s.Binding != nil && s.Binding.Task != "" {
			task := strings.ReplaceAll(strings.ReplaceAll(s.Binding.Task, "\n", " "), "\t", " ")
			lines = append(lines, stDim.Render(truncateANSI("      task: "+task, innerW)))
		}
		for _, pv := range s.Previews {
			pv = strings.ReplaceAll(pv, "\n", " ")
			lines = append(lines, stDim.Render(truncateANSI("      "+pv, innerW)))
			break
		}
	}
	if len(m.sessions) > 0 {
		lines = append(lines, "")
		lines = append(lines, stKey.Render("s")+stDim.Render(" detail   ")+stKey.Render("a")+stDim.Render(" archive   ")+stKey.Render("b")+stDim.Render(" bind"))
	}
	for i := range lines {
		lines[i] = " " + lines[i]
	}
	return renderPane("Details", lines, width, height, m.focus == "sessions")
}

func helpLines() []string {
	return []string{
		"Navigation",
		"  j/k, arrows     move selection through files, branches, and commits",
		"                  (or sessions after l/Tab); branch actions need a branch/commit line",
		"  h / l           focus workspace / sessions pane (or Tab to toggle)",
		"  PgUp/PgDn, ^U/^D scroll one page",
		"  gg / G          jump to top / bottom (workspace or sessions list)",
		"  Enter           sessions: show session detail; workspace: open selected PR in browser",
		"  r               refresh workspace + PR state (PRs auto-refresh every 30s, rest every 5s)",
		"",
		"Commit and agents",
		"  c               commit all uncommitted changes (prompts for message; targets selected branch)",
		"  C               launch an omp agent via agent-hooks to commit all uncommitted changes;",
		"                  opens in a Rex split (tmux split fallback), else headless;",
		"                  agent groups changes into branches/stacks and binds its but branches",
		"  A               open a multiline vim-style agent prompt seeded with markdown (branch anchor,",
		"                  GitButler contract, PR rules, default auto task); starts in INSERT, esc enters NORMAL",
		"                  for hjkl/w/b/0/$/gg/G/i/a/o/x/dd/yy/p/u; ctrl+s/alt+enter launches, q quits in NORMAL",
		"                  BUTS_LAUNCHER=auto|rex|tmux|headless; BUTS_AGENT_HARNESS=omp (default)",
		"                  Enter on a session shows binding JSON plus log tail (headless launches)",
		"",
		"PRs and cleanup",
		"  p               pull latest (but pull); auto-resolves conflicts and cleans up merged branches",
		"  P               create PR for selected branch automatically (but pr new; auto title/body)",
		"  R               launch an agent to resolve all GitButler conflicts (but resolve loop)",
		"  m               merge PR (gh pr merge --squash --delete-branch) then auto-cleanup the branch;",
		"                  if no PR exists, offers direct `but merge <branch> --yes` then cleanup",
		"  x               cleanup: remove clean worktree, then `but pull` if PR merged",
		"                  else `but unapply`, and archive session bindings",
		"  u               unapply selected branch stack",
		"  o               open PR URL in browser",
		"",
		"Sessions and live agents",
		"  s               show selected/current session detail (but agentlog show)",
		"  a               archive session bindings for selected branch",
		"  b               manually bind a session id to selected branch",
		"  Live agents show `but` presence leases for this repo and its worktrees; buts",
		"  acknowledges them and keeps its own app beat, so `but agent status` sees it.",
		"",
		"Workspace graph",
		"  ╭┄ @ [uncommitted]   uncommitted files (A/M/D/R letter + path)",
		"  ╭┄ id [branch]       parallel branch with PR state, CI, agents, PR title",
		"  ●   id message       commit on the branch",
		"  ┴ sha (common base)  merge base row",
		"",
		"Symbols",
		"  ● open PR / active agent / commit           ✓ merged / CI pass / clean",
		"  ○ no PR / ended agent                      ✗ closed PR / CI fail",
		"  ◐ draft PR / CI pending / unknown          ⚠ merge conflict",
		"  ▸ selected row   ↑/↓ more lines off-screen  ↓N commits behind origin/main",
		"",
		"q / Ctrl-C  quit",
	}
}

func (m model) viewOverlay() string {
	w, h := m.width, m.height
	if w < minW || h < minH {
		return fmt.Sprintf("terminal too small (need >= %dx%d)", minW, minH)
	}
	title := m.detailTitle
	lines := m.detailLines
	if m.mode == "help" {
		title = "Help"
		lines = helpLines()
	}
	innerW, innerH := w-4, h-4
	bodyH := innerH - 3 // title, blank, footer
	if bodyH < 1 {
		bodyH = 1
	}
	maxScroll := max(0, len(lines)-bodyH)
	scroll := m.detailScroll
	if scroll > maxScroll {
		scroll = maxScroll
	}
	if scroll < 0 {
		scroll = 0
	}
	end := min(len(lines), scroll+bodyH)
	content := []string{stHeader.Render(truncateANSI(title, innerW)), ""}
	for _, l := range lines[scroll:end] {
		content = append(content, padRight(truncateANSI(l, innerW), innerW))
	}
	footer := fmt.Sprintf("lines %d-%d of %d · j/k scroll · gg/G top/bottom · q/esc close", scroll+1, end, len(lines))
	content = append(content, stDim.Render(truncateANSI(footer, innerW)))
	for len(content) < innerH {
		content = append(content, "")
	}
	box := stPane.BorderForeground(colCyan).Width(innerW).Height(innerH).Render(strings.Join(content, "\n"))
	return box
}
