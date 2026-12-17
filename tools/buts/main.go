package main

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	tea "github.com/charmbracelet/bubbletea"
)

const usage = `buts — GitButler parallel-branch session TUI

Usage:
  buts                       open the TUI (default)
  buts tui [--repo DIR]      open the TUI for a repository
  buts hook                  agent-hooks stdin event (PostToolUse / SessionEnd)
  buts bind <branch> [--session ID] [--repo DIR]
  buts list [--json] [--all]
  buts archive [--apply] [--repo DIR]   archive bindings whose branch merged on GitHub
`

func main() {
	args := os.Args[1:]
	if len(args) == 0 || strings.HasPrefix(args[0], "-") {
		os.Exit(runTUI(args))
	}
	switch args[0] {
	case "tui":
		os.Exit(runTUI(args[1:]))
	case "hook":
		data, _ := io.ReadAll(os.Stdin)
		if len(data) == 0 {
			return
		}
		hookEvent(data)
	case "bind":
		os.Exit(cmdBind(args[1:]))
	case "list":
		os.Exit(cmdList(args[1:]))
	case "archive":
		os.Exit(cmdArchive(args[1:]))
	case "help", "-h", "--help":
		fmt.Print(usage)
	default:
		fmt.Fprintf(os.Stderr, "unknown command: %s\n\n%s", args[0], usage)
		os.Exit(2)
	}
}

func runTUI(args []string) int {
	cwd, _ := os.Getwd()
	for i := 0; i < len(args); i++ {
		if args[i] == "--repo" && i+1 < len(args) {
			cwd = args[i+1]
			i++
		}
	}
	repo := resolveRepo(cwd)
	if repo == "" {
		fmt.Fprintf(os.Stderr, "not a git repository: %s\n", cwd)
		return 1
	}
	m := newModel(repo)
	p := tea.NewProgram(m, tea.WithAltScreen())
	_, runErr := p.Run()
	removePresenceBeats()
	if runErr != nil {
		fmt.Fprintf(os.Stderr, "tui error: %v\n", runErr)
		return 1
	}
	return 0
}

func cmdBind(args []string) int {
	if len(args) == 0 {
		fmt.Fprintln(os.Stderr, "usage: buts bind <branch> [--session ID] [--repo DIR]")
		return 2
	}
	branch := args[0]
	sid := os.Getenv("CLAUDE_SESSION_ID")
	if sid == "" {
		sid = fmt.Sprintf("manual-%d", os.Getpid())
	}
	cwd, _ := os.Getwd()
	for i := 1; i < len(args); i++ {
		switch args[i] {
		case "--session":
			if i+1 < len(args) {
				sid = args[i+1]
				i++
			}
		case "--repo":
			if i+1 < len(args) {
				cwd = args[i+1]
				i++
			}
		}
	}
	repo := resolveRepo(cwd)
	if repo == "" {
		fmt.Fprintf(os.Stderr, "not a git repository: %s\n", cwd)
		return 1
	}
	upsertBinding(repo, branch, sid, cwd, "manual", "active")
	fmt.Printf("bound %s (%s) -> %s\n", branch, repo, sid)
	return 0
}

func cmdList(args []string) int {
	jsonOut, all := false, false
	for _, a := range args {
		switch a {
		case "--json":
			jsonOut = true
		case "--all":
			all = true
		}
	}
	bf := loadBindings()
	var list []Binding
	for _, b := range bf.Bindings {
		if b.Status == "archived" && !all {
			continue
		}
		list = append(list, b)
	}
	if jsonOut {
		if list == nil {
			list = []Binding{}
		}
		data, _ := json.MarshalIndent(list, "", "  ")
		fmt.Println(string(data))
		return 0
	}
	if len(list) == 0 {
		fmt.Println("no tracked GitButler session bindings")
		return 0
	}
	for _, b := range list {
		pr := ""
		if b.PRNumber != nil {
			pr = fmt.Sprintf(" PR #%d", *b.PRNumber)
		}
		fmt.Printf("%-8s %s:%s  session=%s%s\n", b.Status, filepath.Base(b.Repo), b.Branch, b.SessionID, pr)
	}
	return 0
}

func cmdArchive(args []string) int {
	apply := false
	cwd, _ := os.Getwd()
	for i := 0; i < len(args); i++ {
		switch args[i] {
		case "--apply":
			apply = true
		case "--repo":
			if i+1 < len(args) {
				cwd = args[i+1]
				i++
			}
		}
	}
	repo := resolveRepo(cwd)
	if repo == "" {
		fmt.Fprintf(os.Stderr, "not a git repository: %s\n", cwd)
		return 1
	}
	archiveMerged(repo, apply)
	return 0
}
