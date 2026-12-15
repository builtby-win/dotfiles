package main

import (
	"strings"

	"github.com/charmbracelet/lipgloss"
	"github.com/mattn/go-runewidth"
)

var (
	colGreen   = lipgloss.AdaptiveColor{Light: "#1a7f37", Dark: "#5fd75f"}
	colRed     = lipgloss.AdaptiveColor{Light: "#cf222e", Dark: "#ff5f5f"}
	colYellow  = lipgloss.AdaptiveColor{Light: "#9a6700", Dark: "#f5d06c"}
	colCyan    = lipgloss.AdaptiveColor{Light: "#0550ae", Dark: "#5fd7ff"}
	colMagenta = lipgloss.AdaptiveColor{Light: "#8250df", Dark: "#d787ff"}
	colDim     = lipgloss.AdaptiveColor{Light: "#6e7781", Dark: "#6c6c6c"}
	colSelBg   = lipgloss.AdaptiveColor{Light: "#cfe3ff", Dark: "#264f78"}
)

var (
	stHeader   = lipgloss.NewStyle().Bold(true).Foreground(colCyan)
	stBold     = lipgloss.NewStyle().Bold(true)
	stDim      = lipgloss.NewStyle().Foreground(colDim)
	stGreen    = lipgloss.NewStyle().Foreground(colGreen)
	stRed      = lipgloss.NewStyle().Foreground(colRed)
	stYellow   = lipgloss.NewStyle().Foreground(colYellow)
	stMagenta  = lipgloss.NewStyle().Foreground(colMagenta)
	stCyan     = lipgloss.NewStyle().Foreground(colCyan)
	stSelected = lipgloss.NewStyle().Bold(true).Background(colSelBg)
	stPane     = lipgloss.NewStyle().Border(lipgloss.RoundedBorder()).BorderForeground(colDim)
	stTitle    = lipgloss.NewStyle().Bold(true).Foreground(colDim)
	stTitleHot = lipgloss.NewStyle().Bold(true).Foreground(colCyan)
	stRule     = lipgloss.NewStyle().Foreground(colDim)
	stKey      = lipgloss.NewStyle().Bold(true).Foreground(colCyan)
	stPill     = lipgloss.NewStyle().Padding(0, 1).Bold(true)
)

const (
	symOpen     = "●"
	symMerged   = "✓"
	symClosed   = "✗"
	symNone     = "○"
	symPending  = "◐"
	symDirty    = "●"
	symArrow    = "▸"
	symStack    = "▍"
	symBehind   = "↓"
	symConflict = "⚠"
)

// truncateANSI truncates a string containing ANSI SGR sequences to a visible width.
func truncateANSI(s string, width int) string {
	if width <= 0 {
		return ""
	}
	var b strings.Builder
	w := 0
	esc := 0 // 0 none, 1 saw ESC, 2 in CSI, 3 in OSC
	truncated := false
	for _, r := range s {
		switch esc {
		case 1:
			b.WriteRune(r)
			switch r {
			case '[':
				esc = 2
			case ']':
				esc = 3
			default:
				if r >= '@' && r <= '~' {
					esc = 0
				}
			}
			continue
		case 2:
			b.WriteRune(r)
			if r >= '@' && r <= '~' {
				esc = 0
			}
			continue
		case 3:
			b.WriteRune(r)
			if r == '\x07' || r == '\\' {
				esc = 0
			}
			continue
		}
		if r == '\x1b' {
			esc = 1
			b.WriteRune(r)
			continue
		}
		rw := runewidth.RuneWidth(r)
		if w+rw > width {
			truncated = true
			break
		}
		b.WriteRune(r)
		w += rw
	}
	if truncated && strings.Contains(s, "\x1b[") {
		b.WriteString("\x1b[0m")
	}
	return b.String()
}

func padRight(s string, width int) string {
	vis := lipgloss.Width(s)
	if vis >= width {
		return truncateANSI(s, width)
	}
	return s + strings.Repeat(" ", width-vis)
}
